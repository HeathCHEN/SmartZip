; SmartZip 流程分区（Copy.ahk）：由 SmartZip.ahk 的 class SmartZip 通过 #Include 组成。

    ; 下载监视需要在复制开始前先弹「解压完成」、复制结束后再单独弹「复制完成」；
    ; 这里用包装器在复制核心前后触发通知，普通解压和未开启复制时不做任何事。
    CopyOutputs()
    {
        if this.watchNotifyItem && this.copyTo && WatchShowChain()
            this.WatchChainPublish("copying")
        this.NotifyWatchCopyStage("before")
        this.CopyOutputsCore()
        this.NotifyWatchCopyStage("after")
    }

    NotifyWatchCopyStage(phase)
    {
        if !this.watchNotifyItem || !this.copyTo
            return
        if phase = "before"
        {
            if this.watchNotifyExtract
                return
            this.watchNotifyExtract := true
            this.watchCopyFailureStart := this.failures.Length
            WatchService.NotifyWatchExtractStage(this.watchNotifyItem, this)
            ; 让系统先接收并展示「解压完成」通知，再开始复制，避免复制瞬间完成时
            ; 紧随其后的「复制完成」通知把前一条顶掉（尤其是跳过复制/空目标等快速路径）。
            Sleep(250)
            return
        }
        if this.watchNotifyCopy
            return
        this.watchNotifyCopy := true
        WatchService.NotifyWatchCopyStage(this.watchNotifyItem, this, this.watchCopyFailureStart)
    }

    CopyOutputsCore()
    {
        if this.worker || !this.copyTo || this.copyWasCancelled
            return

        if !this.copyToDir
        {
            if this.outputs.Length
            {
                this.copyFailed := true
                this.AddFailure("", "已启用复制到文件夹，但目标文件夹为空")
            }
            return
        }

        destRoot := this.copyToDir
        if !(destRoot ~= "i)^[a-z]:\\$")
            destRoot := RTrim(destRoot, "\")

        sep := SubStr(destRoot, -1) = "\" ? "" : "\"

        ; 先收集待复制项（跳过位于目标内部的、已复制过的、已确认不复制压缩包的）
        pending := []
        for src in this.outputs
        {
            if !FileExist(src) || this.copied.Has(src) || this.copySkipped.Has(src)
                continue
            srcPrefix := RTrim(src, "\") "\"
            if DirExist(src) && InStr(RTrim(destRoot, "\") "\", srcPrefix) = 1
            {
                this.AddFailure(src, "复制目标文件夹位于源文件夹内部，已跳过复制")
                continue
            }
            pending.Push(src)
        }
        if !pending.Length
            return

        ; 本地复制也不能跟随符号链接/联接点，否则可能把目标外的文件复制出去。
        filtered := []
        for src in pending
        {
            if InStr(FileGetAttrib(src), "L")
            {
                this.copyFailed := true
                this.AddFailure(src, "复制源包含重解析点，已跳过")
            }
            else
                filtered.Push(src)
        }
        pending := filtered
        if !pending.Length
            return

        ; 只有顶层结果全都像压缩包，或只有一个顶层结果且它是压缩包时，才确认
        archiveLike := this.to = "copy" ? [] : this.ArchiveLikeOutputs(pending)
        needsConfirm := archiveLike.Length && (archiveLike.Length = pending.Length || pending.Length = 1)
        if needsConfirm
        {
            if this.archiveCopyDecision = ""
            {
                if this.SilentMode()
                {
                    ; 静默/自动化/下载监视不能停在模态确认框：按“不复制压缩包”处理并记录原因。
                    this.archiveCopyDecision := "no"
                    this.AddStep("复制确认: 静默模式，结果仍以压缩包为主，已跳过复制")
                }
                else
                {
                    msg := "解压结果看起来仍然是压缩包：`n`n"
                    n := 0
                    for a in archiveLike
                    {
                        n++
                        if n > 5
                        {
                            msg .= "……另有 " (archiveLike.Length - 5) " 个`n"
                            break
                        }
                        msg .= "  " a "`n"
                    }
                    msg .= "`n可能还有内容没有解压。是否仍要复制到：`n" destRoot "`n`n选择“否”将跳过这些结果（其他已经解好的结果仍会复制）。"
                    if MsgBox(msg, app " - 复制确认", "Icon! YN Default2") = "No"
                    {
                        this.archiveCopyDecision := "no"
                        this.AddStep("复制确认: 结果仍以压缩包为主，用户选择不复制")
                    }
                    else
                    {
                        this.archiveCopyDecision := "yes"
                        this.AddStep("复制确认: 结果仍以压缩包为主，用户选择继续复制")
                    }
                }
            }
            if this.archiveCopyDecision = "no"
            {
                this.copyWasSkipped := true
                for a in archiveLike
                    this.copySkipped[a] := true
                kept := []
                for src in pending
                    if !this.copySkipped.Has(src)
                        kept.Push(src)
                pending := kept
                if !pending.Length
                    return
            }
        }

        destRootCreated := !DirExist(destRoot)
        if !DirExist(destRoot)
        {
            try
            {
                DirCreate(destRoot)
            }
            catch as err
            {
                this.copyFailed := true
                this.AddStep("复制失败: 无法创建 " destRoot)
                this.AddFailure(destRoot, "无法创建复制目标文件夹：" err.Message)
                return
            }
        }
        if !DirExist(destRoot)
        {
            this.copyFailed := true
            this.AddFailure(destRoot, "复制目标文件夹不存在或无法创建")
            return
        }

        ; 统计总量，进度条按字节走
        totalFiles := 0, totalBytes := 0
        sourceDirs := Map()
        for src in pending
        {
            sourceDirs[src] := !!DirExist(src)
            if sourceDirs[src]
            {
                totalFiles += this.FileCount(src)
                totalBytes += this.DirSize(src)
            }
            else
            {
                totalFiles += 1
                totalBytes += FileGetSize(src)
            }
        }

        this.AddStep("开始复制: " destRoot "（" totalFiles " 个文件 / " this.SizeText(totalBytes) "）")

        copyStage := this.StageBegin("复制到目标", "group")
        this.copyCancelled := false
        ui := this.CopyGuiShow(destRoot, totalFiles, totalBytes)
        startTick := A_TickCount
        stat := { files: 0, bytes: 0, lastTick: 0 }
        failCount := 0
        cancelled := false
        startedDests := Map()	;本次写入过的顶层目标，取消时整棵删除，避免目标端留下半套结果
        networkDest := NetworkCopy.IsRemote(destRoot)

        try
        {
            for src in pending
            {
                if this.copyCancelled
                {
                    cancelled := true
                    break
                }
                SplitPath(src, &name)
                if !name
                    continue
                isDir := sourceDirs[src]
                useNetworkCopy := networkDest || NetworkCopy.IsRemote(src)
                dest := destRoot sep name
                okCopy := false
                try
                {
                    if !useNetworkCopy
                    {
                        dest := this.ReserveLocalCopyTarget(dest, isDir)
                        startedDests[dest] := true
                    }
                    if useNetworkCopy
                    {
                        transfer := NetworkCopy(this, src, isDir, destRoot sep, ui, stat, totalFiles, totalBytes)
                        dest := transfer.Run(dest, startedDests)
                    }
                    else if isDir
                    {
                        base := RTrim(src, "\")
                        loop files, base "\*.*", "RDF"
                        {
                            if this.copyCancelled
                                break
                            if InStr(A_LoopFileAttrib, "L")
                            {
                                failCount += 1
                                this.AddFailure(A_LoopFileFullPath, "复制时跳过重解析点")
                                continue
                            }
                            from := RTrim(A_LoopFilePath, "\")
                            rel := LTrim(SubStr(from, StrLen(base) + 1), "\")
                            target := dest (rel ? "\" rel : "")
                            if DirExist(from)
                                DirCreate(target)
                            else
                            {
                                SplitPath(target, , &tDir)
                                if !DirExist(tDir)
                                    DirCreate(tDir)
                                this.CopyOneFile(from, target, stat, ui, totalFiles, totalBytes, rel)
                                if this.copyCancelled
                                    break
                                stat.files := stat.files + 1
                                if (A_TickCount - stat.lastTick > 80)
                                {
                                    stat.lastTick := A_TickCount
                                    this.CopyGuiUpdate(ui, stat.files, totalFiles, stat.bytes, totalBytes, rel)
                                }
                            }
                        }
                    }
                    else
                    {
                        this.CopyOneFile(src, dest, stat, ui, totalFiles, totalBytes, name)
                        if !this.copyCancelled
                        {
                            stat.files := stat.files + 1
                            this.CopyGuiUpdate(ui, stat.files, totalFiles, stat.bytes, totalBytes, name)
                        }
                    }
                    if this.copyCancelled
                        cancelled := true
                    else
                    {
                        okCopy := true
                        this.AddStep("复制: " dest)
                    }
                }
                catch as err
                {
                    failCount += 1
                    this.AddStep("复制失败: " dest "（" err.Message "）")
                    this.AddFailure(src, "复制到指定文件夹失败：" err.Message)
                }
                this.copied[src] := true
                if okCopy
                    this.copiedTo[src] := dest
                if cancelled || this.copyCancelled
                {
                    cancelled := true
                    break
                }
            }

            ;取消时：先把本次已写到目标端的文件/文件夹清掉，再退出，避免目标端留下半套结果
            if cancelled
            {
                this.copyWasCancelled := true
                this.AddStep("复制已取消: 已复制 " stat.files " / " totalFiles " 个文件（" this.SizeText(stat.bytes) "）")
                if this.copyCancelCleanup
                {
                    if IsObject(ui)
                    {
                        try
                            ui.cur.Value := "正在清理已复制到目的地的文件…"
                        try
                            ui.bar.Value := 0
                    }
                    this.CleanupCopiedDests(startedDests, destRootCreated ? destRoot : "", ui)
                }
            }
        }
        finally
        {
            if IsObject(ui)
            {
                PopupStyle.Forget(ui.gui)
                try ui.gui.Destroy()
            }
        }

        elapsed := Round((A_TickCount - startTick) / 1000, 1)
        if cancelled
        {
            ;取消的日志和目的地清理已在上面的 try 里完成
        }
        else if failCount || this.copyFailed
        {
            this.copyFailed := true
            this.AddStep("复制结束: " stat.files " 个文件 / " this.SizeText(stat.bytes) "，失败 " Max(1, failCount) " 项，用时 " elapsed " 秒")
        }
        else
        {
            this.copySucceeded := true
            this.AddStep("复制完成: " stat.files " 个文件 / " this.SizeText(stat.bytes) "，用时 " elapsed " 秒")
        }

        ;刷新复制目标文件夹（以及本次复制过去的顶层文件夹），目标端新内容立刻可见；
        ;取消清理后目标目录可能已经被删掉，那就刷新它的上级
        if DirExist(destRoot)
            this.RefreshExplorer(destRoot)
        else
        {
            SplitPath(destRoot, , &destParent)
            if destParent
                this.RefreshExplorer(destParent)
        }

        ;复制成功后按设置删除解压产物；源压缩包不动。只有本次复制确实成功且没有失败/取消/跳过时才删。
        if this.delAfterCopy && this.copySucceeded && !this.copyFailed && !cancelled && !failCount && !this.copyWasCancelled && !this.copyWasSkipped
        {
            for src, dest in this.copiedTo
            {
                if !FileExist(src)
                    continue
                info := DirExist(src) ? "文件夹" : this.FormatSize(FileGetSize(src))
                this.AddStep("复制后删除: " src)
                this.RecycleItem(src, A_LineNumber, true)
                if FileExist(src)
                    this.AddFailure(src, "复制后删除解压产物失败")
                else
                {
                    this.deletedAfterCopy[src] := info
                    ShellNotifyDeleted(src)
                }
            }
        }
        this.StageEnd(copyStage, cancelled || this.copyWasCancelled ? "cancel" : (failCount || this.copyFailed ? "fail" : "ok"),
            stat.files " / " totalFiles " 个文件")
    }

    CopyCommand()
    {
        this.copyTo := true
        this.copyToDir := this.commandOptions.values["to"]
        this.copyCancelCleanup := IniIntDefault("copyCancelCleanup", 1)
        for path in this.arr
        {
            SplitPath(path, &name)
            if name
                this.AddOutput(path)
            else
                this.AddFailure(path, "请指定要复制的文件或文件夹。")
        }
        this.CopyOutputs()
    }

    ReserveLocalCopyTarget(base, isDir)
    {
        if isDir
        {
            path := this.CreateNumberedFolder(base)
            if !path
                throw Error("无法创建复制目标文件夹")
            return path
        }
        loop
        {
            path := this.PathDupl(base)
            handle := DllCall("CreateFileW", "Str", path, "UInt", 0x40000000, "UInt", 7,
                "Ptr", 0, "UInt", 1, "UInt", 0x80, "Ptr", 0, "Ptr")
            if handle != -1
            {
                DllCall("CloseHandle", "Ptr", handle)
                return path
            }
            if A_LastError != 80 && A_LastError != 183
                throw OSError()
        }
    }

    ;复制单个文件；1MB 以上的文件自己分块复制，源和目标的句柄都允许共享删除，
    ;这样复制期间用户仍然可以删除或改名源文件夹，取消时也能一块（4MB）之内停下来。
    CopyOneFile(from, target, stat, ui, totalFiles, totalBytes, label)
    {
        size := FileGetSize(from)
        if (size < 1048576)
        {
            FileCopy(from, target, 1)
            stat.bytes := stat.bytes + size
            return
        }

        hIn := DllCall("CreateFileW", "Str", from, "UInt", 0x80000000, "UInt", 7, "Ptr", 0, "UInt", 3, "UInt", 0x80, "Ptr", 0, "Ptr")
        if (hIn = -1 || hIn = 0)
            throw Error("无法打开源文件")
        hOut := 0
        try
        {
            hOut := DllCall("CreateFileW", "Str", target, "UInt", 0x40000000, "UInt", 7, "Ptr", 0, "UInt", 2, "UInt", 0x80, "Ptr", 0, "Ptr")
            if (hOut = -1 || hOut = 0)
                throw Error("无法创建目标文件")
            buf := Buffer(4194304)
            copied := 0
            while (copied < size)
            {
                if this.copyCancelled
                    break
                want := Min(4194304, size - copied)
                read := 0
                if !DllCall("ReadFile", "Ptr", hIn, "Ptr", buf, "UInt", want, "UIntP", &read, "Ptr", 0)
                    throw Error("读取源文件失败")
                if !read
                    break
                written := 0
                if !DllCall("WriteFile", "Ptr", hOut, "Ptr", buf, "UInt", read, "UIntP", &written, "Ptr", 0)
                    throw Error("写入目标文件失败")
                copied += written
                stat.bytes := stat.bytes + written
                if (A_TickCount - stat.lastTick > 80)
                {
                    stat.lastTick := A_TickCount
                    this.CopyGuiUpdate(ui, stat.files + 1, totalFiles, stat.bytes, totalBytes, label)
                }
            }
            if !this.copyCancelled && copied < size
                throw Error("复制中断，剩余 " (size - copied) " 字节")
        }
        finally
        {
            if (hOut > 0)
                DllCall("CloseHandle", "Ptr", hOut)
            if (hIn > 0)
                DllCall("CloseHandle", "Ptr", hIn)
        }
    }

    ;通知资源管理器刷新指定文件夹（以及它的上级），避免解压/复制完成后窗口里还是旧内容
    RefreshExplorer(dir)
    {
        if !dir
            return
        isRoot := RegExMatch(dir, "i)^[a-z]:\\$")
        if !isRoot && SubStr(dir, -1) = "\"
            dir := RTrim(dir, "\")
        if !DirExist(dir)
            return

        try DllCall("Shell32\SHChangeNotify", "Int", 0x00001000, "UInt", 0x1005, "Str", dir, "Ptr", 0)	;SHCNE_UPDATEDIR + SHCNF_PATHW | SHCNF_FLUSH
        SplitPath(dir, , &parent)
        if parent
            try DllCall("Shell32\SHChangeNotify", "Int", 0x00001000, "UInt", 0x1005, "Str", parent, "Ptr", 0)	;SHCNE_UPDATEDIR + SHCNF_PATHW | SHCNF_FLUSH

        ;只发送系统目录变更通知，让资源管理器自己异步更新；
        ;不再强制调用打开窗口的 Refresh()，避免正在重排的窗口被清空
    }

    ;取消复制后回滚目标端：只删本次写入过的顶层目标；目标根目录若是本次新建且已空，也一并删除
    CleanupCopiedDests(dests, destRoot, ui)
    {
        files := 0, bytes := 0, failed := 0
        for dest in dests
        {
            try
            {
                if DirExist(dest)
                {
                    loop files, dest "\*.*", "RF"
                        files += 1, bytes += A_LoopFileSize
                    DirDelete(dest, 1)
                }
                else if FileExist(dest)
                {
                    files += 1
                    bytes += FileGetSize(dest)
                    FileDelete(dest)
                }
            }
            catch
                failed += 1
        }
        if destRoot && DirExist(destRoot)
        {
            try
            {
                if !DirExist(destRoot "\*")
                    DirDelete(destRoot)
            }
        }
        this.copyCleanupText := "已清理目的地：删除 " files " 个文件（" this.SizeText(bytes) "）"
        if failed
            this.copyCleanupText := this.copyCleanupText "，" failed " 项未能删除"
        this.AddStep(this.copyCleanupText)
        try
        {
            if IsObject(ui) && ui.HasProp("cur")
                ui.cur.Value := this.copyCleanupText
        }
    }

    SizeText(bytes)
    {
        if (bytes >= 1073741824)
            return Round(bytes / 1073741824, 1) " GB"
        if (bytes >= 1048576)
            return Round(bytes / 1048576, 1) " MB"
        if (bytes >= 1024)
            return Round(bytes / 1024, 1) " KB"
        return bytes " 字节"
    }

    CopyGuiShow(dest, totalFiles, totalBytes)
    {
        if this.SilentMode()
            return 0
        g := Gui("+AlwaysOnTop -MinimizeBox", "SmartZip - 正在复制")
        g.SetFont("s10")
        g.AddText(PopupStyle.TextOptions("w460"), "复制到：" dest)
        info := g.AddText(PopupStyle.TextOptions("w460"), totalFiles " 个文件 / " this.SizeText(totalBytes))
        cur := g.AddText(PopupStyle.TextOptions("w460"), "正在准备…")
        bar := g.AddProgress("w460 h16 Range0-100")
        g.AddButton("w100", "取消").OnEvent("Click", (*) => this.copyCancelled := true)
        g.OnEvent("Close", (*) => this.copyCancelled := true)
        PopupStyle.Apply(g)
        g.Show("w500 h170 Center NoActivate")
        return { gui: g, info: info, cur: cur, bar: bar }
    }

    CopyGuiUpdate(ui, files, totalFiles, bytes, totalBytes, name, phase := "正在复制")
    {
        if !ui
            return
        pct := 0
        if (totalBytes > 0)
            pct := Round(bytes / totalBytes * 100)
        else if (totalFiles > 0)
            pct := Round(files / totalFiles * 100)
        ui.bar.Value := Min(100, Max(0, pct))
        ui.info.Value := files " / " totalFiles " 个文件 · " this.SizeText(bytes) " / " this.SizeText(totalBytes)
        ui.cur.Value := phase "：" (StrLen(name) > 56 ? "…" SubStr(name, -55) : name)
        Sleep(1)
    }

    ;判断一个顶层结果是否“看起来仍然全是压缩包”
    IsArchiveLikeItem(src)
    {
        if DirExist(src)
        {
            found := false
            try
            {
                loop files src "\*.*", "RF"
                {
                    found := true
                    SplitPath(A_LoopFileFullPath, , , &ext)
                    if !(this.IsArchiveExt(ext) && this.IsArchiveFile(A_LoopFileFullPath))
                        return false
                }
            }
            return found
        }

        SplitPath(src, , , &ext)
        return this.IsArchiveExt(ext) && this.IsArchiveFile(src)
    }

    ArchiveLikeOutputs(items)
    {
        found := []
        for src in items
            if this.IsArchiveLikeItem(src)
                found.Push(src)
        return found
    }

