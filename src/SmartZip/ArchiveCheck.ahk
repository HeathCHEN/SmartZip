; SmartZip 流程分区（ArchiveCheck.ahk）：由 SmartZip.ahk 的 class SmartZip 通过 #Include 组成。

    ; ===== 检查压缩包（右键「检查压缩包」/ 命令行 t）=====
    CheckArchives()
    {
        if !this.settingsLoaded
            this.LoadUnzipSettings()
        this.MarkStage("检查")
        this.checkResults := []
        this.checkCancelled := false
        this.checkTotalBytes := 0

        targets := [], seen := Map()
        for file in this.arr
        {
            vol := ArchiveDetect.Volumes(file)
            first := vol.first
            key := StrLower(first)
            if seen.Has(key)
                continue
            seen[key] := true
            targets.Push({ path: first, selected: file, vol: vol })
            this.checkTotalBytes += this.ArchiveSetSize(vol)
        }
        if !targets.Length
        {
            this.AddFailure("", "没有可检查的压缩包")
            return
        }

        this.CheckProgressShow(this.checkTotalBytes, targets.Length)
        try
        {
            for index, item in targets
            {
                if this.checkCancelled
                {
                    this.wasCancelled := true
                    break
                }
                this.CheckProgressNext(index, targets.Length, item.path)
                this.AddStep("检查: " item.path)
                checkStage := this.StageBegin("检查: " this.BaseName(item.path), "group")
                result := this.CheckArchiveItem(item)
                this.StageEnd(checkStage, result.ok ? "ok" : (this.checkCancelled ? "cancel" : "fail"), result.reason)
                if this.checkCancelled
                {
                    this.wasCancelled := true
                    break
                }
                this.checkResults.Push(result)
                if result.ok
                {
                    this.successCount++
                    this.AddStep(result.volumes > 1 ? "分卷齐全，检查通过: " result.volumes " 卷" : "检查通过")
                    if result.warning
                        this.AddStep("警告: " result.warning)
                }
                else
                    this.AddFailure(item.path, result.reason)
            }
        }
        finally
            this.CheckProgressClose()
    }

    CheckArchiveItem(item)
    {
        pre := ArchiveDetect.PrepareVerify(this, item.path)
        result := pre.result
        if pre.stop
        {
            if pre.stop = "first-missing"
                this.AddStep("缺少: " result.reason)
            else if pre.stop = "missing"
                this.AddStep("缺少分卷: " ArchiveDetect.JoinNames(pre.vol.missing))
            else
                this.AddStep(result.reason)
            return result
        }

        infoStage := this.StageBegin("读取目录与校验")
        info := ArchiveDetect.TestIntegrity(this, item.path, pre.vol)
        this.StageEnd(infoStage, info.ok ? "ok" : (this.checkCancelled ? "cancel" : "fail"),
            info.ok ? "校验通过" : (info.encrypted ? "加密包无可用密码" : "校验未通过"))
        if this.checkCancelled
        {
            result.reason := "检查已取消"
            return result
        }
        result := ArchiveDetect.ApplyVerifyInfo(this, result, pre.vol, info)
        if !result.ok
            this.AddStep("检查失败: " result.reason)
        return result
    }

    RunArchiveTest(path, password)
    {
        this.testOutput := ""
        ;即使密码为空也要显式传 -p，避免 7z 进入交互式密码提示。
        cmd := QuoteArg(this.7z) " t -bsp1 " QuoteArg("-p" password) " " QuoteArg(path)
        this.AddStep("7-Zip 测试: " (password != "" ? "使用密码库中的密码" : "无密码"))
        this.RunCmd(cmd, "CP0", (num, line) => this.CollectTestLine(line))
        return this.AnalyzeTestOutput(this.testOutput, this.cmdExitCode)
    }

    CollectTestLine(line)
    {
        this.testOutput .= line "`n"
        if RegExMatch(line, "^\s*(\d+)%", &m)
            this.CheckProgressSet(Integer(m[1]))
        if GetKeyState("Escape", "P")
            this.checkCancelled := true
        if this.checkCancelled && this.CMDPID
            try ProcessClose(this.CMDPID)
        return ""
    }

    AnalyzeTestOutput(text, code)
    {
        info := { ok: false, code: code, encrypted: false, incomplete: false, corrupt: false,
            invalid: false, warning: "", detail: "", missing: [] }
        for line in StrSplit(text, "`n", "`r")
        {
            if RegExMatch(line, "Missing volume\s*:\s*(.+?)\s*$", &m)
            {
                name := Trim(m[1])
                if name && !ArchiveDetect.HasName(info.missing, name)
                    info.missing.Push(name)
                info.incomplete := true
            }
            if InStr(line, "Unexpected end of archive")
                info.incomplete := true
            if InStr(line, "Can not open encrypted archive") || InStr(line, "Wrong password")
                info.encrypted := true
            if InStr(line, "CRC Failed") || InStr(line, "Data Error") || InStr(line, "Headers Error")
            {
                info.corrupt := true
                if !info.detail
                    info.detail := Trim(line)
            }
            if InStr(line, "Can not open the file as archive") || InStr(line, "Cannot open the file as archive") || InStr(line, "Can't open as archive")
                info.invalid := true
            if InStr(line, "There are data after the end")
                info.warning := "压缩包末尾有多余数据"
            if InStr(line, "Unsupported Method")
                info.warning := "包含无法校验的压缩方式"
        }
        info.ok := (code = 0) && !info.encrypted && !info.incomplete && !info.corrupt && !info.invalid
        if !info.ok && (code = 1) && !info.encrypted && !info.incomplete && !info.corrupt && !info.invalid
        {
            info.ok := true
            if !info.warning
                info.warning := "7-Zip 报告 1 个警告"
        }
        return info
    }

    CheckProgressShow(totalBytes, totalFiles)
    {
        this.checkGui := ""
        if this.SilentMode() || totalBytes < 10485760
            return
        g := Gui("+AlwaysOnTop -MinimizeBox", "SmartZip - 正在检查压缩包")
        g.SetFont("s10")
        title := g.AddText(PopupStyle.TextOptions("w520"), "正在检查压缩包的完整性和分卷")
        info := g.AddText(PopupStyle.TextOptions("w520"), "共 " totalFiles " 项 / " this.FormatSize(totalBytes))
        cur := g.AddText(PopupStyle.TextOptions("w520"), "正在准备…")
        bar := g.AddProgress("w520 h16 Range0-100")
        cancel := g.AddButton("w100", "取消")
        cancel.OnEvent("Click", (*) => this.CancelCheck())
        g.OnEvent("Close", (*) => this.CancelCheck())
        PopupStyle.Apply(g)
        g.Show("w560 h190 Center")
        this.checkGui := { gui: g, title: title, info: info, cur: cur, bar: bar }
    }

    CancelCheck()
    {
        this.checkCancelled := true
        if this.CMDPID
            try ProcessClose(this.CMDPID)
    }

    CheckProgressNext(index, total, path)
    {
        if !this.checkGui
            return
        this.checkGui.info.Value := "第 " index " / " total " 项"
        this.checkGui.cur.Value := "正在检查：" this.BaseName(path)
        this.checkGui.bar.Value := 0
    }

    CheckProgressSet(pct)
    {
        if this.checkGui
            this.checkGui.bar.Value := Min(100, Max(0, pct))
    }

    CheckProgressClose()
    {
        if !this.checkGui
            return
        PopupStyle.Forget(this.checkGui.gui)
        try this.checkGui.gui.Destroy()
        this.checkGui := ""
    }

