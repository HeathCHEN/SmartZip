; SmartZip 共享通知/弹窗：消息框级联、结果/检查/跳过/分卷摘要弹窗。
; 只依赖任务格式化与调用方传入的 zip 状态，不依赖具体 tab；CLI/解压流程/设置页共用。

class Notify
{
    ; 与原 SmartZip.MsgBoxCascade 相同：显示消息框期间把新弹窗按已有窗口数量错开。
    static MsgBox(zip, text, title, options := "")
    {
        state := NotifyCascade(title, WinGetList(title))
        state.Start()
        res := MsgBox(text, title, options)
        state.Stop()
        return res
    }

    static ShowFailures(zip)
    {
        if !zip.failures.Length
            return

        msg := "以下项目未能成功处理：`n`n"
        n := 0
        for f in zip.failures
        {
            n++
            if n > 20
            {
                msg .= "……另有 " (zip.failures.Length - 20) " 项`n"
                break
            }
            reason := f.reason ? f.reason : "未知原因"
            msg .= n ". " (f.file ? f.file : "(未知文件)") "`n    原因：" reason "`n`n"
        }
        if zip.skips.Length
            msg .= "`n另有 " zip.skips.Length " 项不是第一卷分卷，已跳过。`n"

        Notify.MsgBox(zip, msg, app " - 智能解压", "Icon!")
    }

    static ShowSkipsOnly(zip)
    {
        if !zip.skips.Length
            return

        msg := "未解压任何文件。`n`n以下项目被跳过（不是第一卷分卷）：`n"
        n := 0
        for s in zip.skips
        {
            n++
            if n > 10
            {
                msg .= "`n……另有 " (zip.skips.Length - 10) " 项"
                break
            }
            msg .= n ". " s.file "`n"
        }
        msg .= "`n`n如果这不是你想要的，请同时选择第一卷（如 .zip/.z01/.part1.rar）。"
        Notify.MsgBox(zip, msg, app " - 智能解压", "Icon!")
    }

    static ShowCheckNotify(zip)
    {
        if !zip.checkResults.Length
            return
        okCount := 0, failCount := 0
        for result in zip.checkResults
            if result.ok
                okCount++
            else
                failCount++
        msg := "检查完成：" okCount " 个正常"
        if failCount
            msg .= "，" failCount " 个失败"
        msg .= "。`n"

        shown := 0
        for result in zip.checkResults
        {
            if !result.ok
                continue
            shown++
            if shown > 12
            {
                msg .= "`n……另有 " (okCount - 12) " 个正常"
                break
            }
            msg .= "`n正常：" result.name
            if result.volumes > 1
                msg .= "（" result.volumes " 卷）"
            if result.warning
                msg .= "（" result.warning "）"
        }

        shown := 0
        for result in zip.checkResults
        {
            if result.ok
                continue
            shown++
            if shown > 12
            {
                msg .= "`n`n……另有 " (failCount - 12) " 个失败"
                break
            }
            msg .= "`n失败：" result.name "`n    " result.reason
        }
        Notify.MsgBox(zip, msg, app " - 检查压缩包", failCount ? "Icon!" : "Iconi")
    }

    ; 分卷/缺卷问题合并成一次提示：不同包、不同问题都放在同一个窗口，
    ; 绝不按卷逐个弹。命令行/后台任务不弹窗，问题会写进任务步骤。
    static ShowVolumeNotices(zip, notices)
    {
        if !notices.Length || zip.SilentMode()
            return
        text := ""
        for item in notices
            text .= (text ? "`n`n" : "") item
        MsgBox(text, "SmartZip - 分卷检查", "Iconi")
    }

    static ShowResultNotify(zip)
    {
        success := zip.successCount
        failed := zip.failures.Length
        skipped := zip.skips.Length

        status := "成功"
        if zip.wasCancelled || zip.copyWasCancelled
            status := "已取消"
        else if failed && success
            status := "部分成功"
        else if failed
            status := "失败"
        else if skipped && !success
            status := "已跳过"

        msg := "最终结果：" status "`n"

        stageText := ""
        if zip.stageList.Length
        {
            stageText := "经过"
            for i, s in zip.stageList
                stageText .= (i > 1 ? "、" : "") s
            stageText .= "后，"
        }

        resultText := ""
        if zip.copyFailed
            resultText := "复制文件到指定位置失败"
        else if zip.copyWasCancelled
            resultText := "复制文件到指定位置已取消"
        else if zip.copySucceeded
        {
            resultText := "复制文件到指定位置成功"
            if failed
                resultText .= "，但另有 " failed " 项处理失败"
        }
        else if zip.copyWasSkipped
            resultText := "复制到指定文件夹已跳过（结果中仍有压缩包）"
        else if zip.wasCancelled
            resultText := "处理已取消"
        else if failed && success
            resultText := "处理部分成功"
        else if failed
            resultText := "处理失败"
        else if skipped && !success
            resultText := "处理已跳过"
        else if zip.emptyExtraction && !zip.outputs.Length
            resultText := zip.copyTo ? "处理成功（压缩包为空或只包含空文件夹，没有可复制的文件）" : "处理成功（压缩包为空或只包含空文件夹）"
        else if zip.copyTo && zip.mojibakeSkippedCopy
            resultText := "处理成功，但复制未执行（检测到乱码，已调用日文乱码处理软件）"
        else if zip.copyTo
            resultText := "处理成功，但复制未执行"
        else
            resultText := "处理成功"

        msg .= stageText resultText "。`n"

        ;最初处理的是哪个压缩包
        inputCount := zip.HasOwnProp("arr") ? zip.arr.Length : 0
        if inputCount
        {
            msg .= "`n原始文件：`n"
            n := 0
            for f in zip.arr
            {
                n++
                if n > 5
                {
                    msg .= "……另有 " (inputCount - 5) " 个`n"
                    break
                }
                msg .= "  " f "`n"
            }
        }

        if zip.HasOwnProp("embeddedInfo") && zip.embeddedInfo
            msg .= "`n内嵌压缩包：" zip.embeddedInfo.format "，偏移 " zip.embeddedInfo.offset "（从 0 起算）`n"

        if zip.resultPasswords.Count
        {
            msg .= "`n解压使用的密码：`n"
            for password in zip.resultPasswords
                msg .= "  " password "`n"
        }

        ;最终产物，以及复制后去了哪里
        outputs := []
        for out in zip.outputs
            if FileExist(out) || zip.deletedAfterCopy.Has(out)
                outputs.Push(out)
        if outputs.Length
        {
            msg .= "`n最终产物：`n"
            n := 0
            for out in outputs
            {
                n++
                if n > 10
                {
                    msg .= "……另有 " (outputs.Length - 10) " 项，可在任务列表中查看`n"
                    break
                }
                msg .= "  " out
                if zip.deletedAfterCopy.Has(out)
                    msg .= "（" zip.deletedAfterCopy[out] "，已删除）"
                else if DirExist(out)
                    msg .= "（文件夹）"
                else
                    msg .= "（" TaskLog.FormatSize(FileGetSize(out)) "）"
                if zip.copiedTo.Has(out)
                    msg .= "`n   已复制到：" zip.copiedTo[out]
                else if zip.copySkipped.Has(out)
                    msg .= "`n   未复制：结果仍是压缩包"
                else if zip.copyWasCancelled
                    msg .= "`n   未复制：复制已取消"
                else if zip.copyTo && !zip.copySucceeded && !zip.copyWasSkipped
                    msg .= "`n   未复制"
                msg .= "`n"
            }
        }
        else
            msg .= "`n最终产物：无" ((zip.emptyExtraction && !zip.outputs.Length) ? "（压缩包为空或只包含空文件夹）" : "（未解出文件或已被删除）") "`n"

        msg .= "`n成功 " success " 项 / 失败 " failed " 项 / 跳过 " skipped " 项`n"
        if zip.copyWasCancelled && zip.copyCleanupText
            msg .= zip.copyCleanupText "`n"
        if zip.copyWasSkipped && (zip.copySucceeded || zip.copyFailed || zip.copyWasCancelled)
            msg .= "备注：部分结果因仍含压缩包未复制`n"

        if failed
        {
            msg .= "`n失败原因：`n"
            n := 0
            for f in zip.failures
            {
                n++
                if n > 5
                {
                    msg .= "……另有 " (failed - 5) " 项`n"
                    break
                }
                msg .= n ". " (f.file ? f.file : "(未知文件)") "`n   " (f.reason ? f.reason : "未知原因") "`n"
            }
        }

        if skipped
        {
            msg .= "`n跳过项：`n"
            n := 0
            for s in zip.skips
            {
                n++
                if n > 5
                {
                    msg .= "……另有 " (skipped - 5) " 项`n"
                    break
                }
                msg .= n ". " (s.file ? s.file : "(未知文件)") "`n"
            }
        }

        msg .= "`n详细步骤见“任务”页。"
        Notify.MsgBox(zip, msg, app " - 解压结果通知", failed || zip.wasCancelled ? "Icon!" : "Iconi")
    }
}

class NotifyCascade
{
    __New(title, before)
    {
        this.title := title
        this.before := before
        this.tries := 0
        this.timer := ObjBindMethod(this, "Move")
    }

    Start() => SetTimer(this.timer, 100)

    Stop() => SetTimer(this.timer, 0)

    Move()
    {
        this.tries := this.tries + 1
        if (this.tries > 30)
        {
            this.Stop()
            return
        }

        title := this.title
        open := WinGetList(title)
        if !open.Length
            return

        target := 0
        for hwnd in open
        {
            seen := false
            for old in this.before
                if (old = hwnd)
                {
                    seen := true
                    break
                }
            if !seen
            {
                target := hwnd
                break
            }
        }
        if !target
            return

        this.Stop()

        ;在窗口所在显示器的工作区里居中，再按已有窗口数量向右下错开；
        ;全程用 Win32 的物理像素，避免高 DPI 下 AHK 坐标换算把偏移缩小
        n := Mod(Max(0, open.Length - 1), 6)
        try
        {
            hMon := DllCall("MonitorFromWindow", "Ptr", target, "UInt", 2, "Ptr")
            mi := Buffer(40, 0)
            NumPut("UInt", 40, mi, 0)
            if !DllCall("GetMonitorInfoW", "Ptr", hMon, "Ptr", mi)
                return
            wl := NumGet(mi, 20, "Int"), wt := NumGet(mi, 24, "Int")
            wr := NumGet(mi, 28, "Int"), wb := NumGet(mi, 32, "Int")

            rc := Buffer(16, 0)
            if !DllCall("GetWindowRect", "Ptr", target, "Ptr", rc)
                return
            x := NumGet(rc, 0, "Int"), y := NumGet(rc, 4, "Int")
            w := NumGet(rc, 8, "Int") - x, h := NumGet(rc, 12, "Int") - y

            bx := wl + Round(((wr - wl) - w) / 2)
            by := wt + Round(((wb - wt) - h) / 2)
            nx := Max(wl + 8, Min(bx + n * 56, wr - w - 8))
            ny := Max(wt + 8, Min(by + n * 64, wb - h - 8))
            DllCall("SetWindowPos", "Ptr", target, "Ptr", 0, "Int", nx, "Int", ny, "Int", 0, "Int", 0, "UInt", 0x0001 | 0x0004 | 0x0010)
        }
    }
}
