;@Ahk2Exe-SetName         SmartZip
;@Ahk2Exe-SetDescription  7-zip的功能扩展
;@Ahk2Exe-SetCopyright    Copyright (c) since 2022
;@Ahk2Exe-SetCompanyName  viv
;@Ahk2Exe-SetOrigFilename SmartZip.exe
;@Ahk2Exe-SetMainIcon     ico.ico
;@Ahk2Exe-SetFileVersion 4.2.0.0
;@Ahk2Exe-SetProductVersion 4.10.4
;@Ahk2Exe-ExeName SmartZip.exe
buildVersion := 29
MainVersion := "4.10.4"
;Msgbox FormatTime(A_Now, "yyyy/M/d H:m:s")
buileTime := "2026/12/04 20:10:00"
app := "SmartZip"
#SingleInstance off
#NoTrayIcon

ini.Init(A_ScriptDir "\" app ".ini")
IniCreate
CleanOldBackups()
RepairPasswordDatabase()
zip := SmartZip(RelativePath(ini.zipDir))

;https://www.iconfont.cn/collections/detail?spm=a313x.7781069.0.da5a778a4&cid=24599
icon := FileExist(icon := RelativePath(ini.icon)) ? icon : ""

if icon
    TraySetIcon(icon)

if UpdateLockActive()
{
    MsgBox("SmartZip 正在更新，请稍候。`n`n更新完成后会自动打开新版本。", app " - 正在更新", "Iconi")
    ExitApp
}

if A_Args.Length
    zip.Init(A_Args).Exec()
else
    Setting

class SmartZip
{
    __New(sevenZipDir)
    {
        this.now := A_TickCount
        this.exitCode := -1
        this.setShow := false

        sevenZipDir := sevenZipDir ~= "i)^[a-z]:\\$" ? sevenZipDir : RTrim(sevenZipDir, "\")

        if !DirExist(sevenZipDir)
            return MsgBox("7-zip 文件夹不存在,请设置其路径")

        this.7z := sevenZipDir "\7z.exe"
        this.7zG := sevenZipDir "\7zG.exe"
        this.7zFM := sevenZipDir "\7zFM.exe"

        if !FileExist(this.7z) || !FileExist(this.7zG) || !FileExist(this.7zFM)
            return MsgBox("7-zip 文件夹中必需包含 7z.exe,7zG.exe,7zFM.exe`n请检测文件夹是否设置正确")
    }

    Init(argsArr)
    {
        this.codePage := ""

        ;内部参数：并行解压时由主进程传给后台工作进程，普通用户无需关心
        this.worker := false
        this.resultPath := ""
        this.defaultDirOverride := ""
        i := argsArr.Length
        while i >= 1
        {
            v := argsArr[i]
            if v = "--sz-worker"
                this.worker := true, argsArr.RemoveAt(i)
            else if SubStr(v, 1, 12) = "--sz-result="
                this.resultPath := SubStr(v, 13), argsArr.RemoveAt(i)
            else if SubStr(v, 1, 17) = "--sz-default-dir="
                this.defaultDirOverride := SubStr(v, 18), argsArr.RemoveAt(i)
            i--
        }
        if !argsArr.Length
            ExitApp(2)

        if argsArr[1] = "xc"
            SetCodePage(), argsArr.RemoveAt(1)

        if RegExMatch(argsArr[1], "^[xoa]$")
            this.to := argsArr[1], argsArr.RemoveAt(1)	;根据第一个传入参数决定动作
        else
            this.to := "x"

        this.arr := []
        for i in argsArr
        {
            if FileExist(i)
                loop files RTrim(i, "\"), "DF"
                    this.arr.Push(A_LoopFileFullPath)
        }

        if !this.arr.Length
            ExitApp(2)
        this.isRunning := true
        this.muilt := this.arr.Length > 1	;多文件

        SplitPath(this.arr[1], , &dir)
        SetWorkingDir(this.defaultDir := dir)
        if this.defaultDirOverride && DirExist(this.defaultDirOverride)
            SetWorkingDir(this.defaultDir := this.defaultDirOverride)

        this.continue := this.guiShow := this.cmdHide := false
        this.pid := this.log := this.testLog := ''
        this.passGui := ""
        this.copied := Map()
        this.copiedTo := Map()
        this.copySkipped := Map()
        this.deletedAfterCopy := Map()
        this.archiveCopyDecision := ""
        this.logs := []
        this.logMax := 100
        this.currentLog := ""
        this.logList := ""
        this.logDetail := ""
        this.logDetailGroup := ""
        this.logDetailShown := false
        this.logSearch := ""
        this.logView := []
        this.logSel := ""
        this.logFile := A_ScriptDir "\SmartZip.log"
        this.LoadLog()
        this.exitCode := -1

        this.settingsLoaded := false
        this.outputs := []
        this.failures := []
        this.skips := []
        this.usedPasses := []
        this.successCount := 0
        this.failReason := ""
        this.lastErrorLine := ""
        this.error := false
        this.notLoopPass := ""
        this.parallel := 1
        this.copyTo := 0
        this.copyToDir := ""
        this.delAfterCopy := 0
        this.copyCancelCleanup := 1
        this.copyCleanupText := ""
        this.deletedAfterCopy := Map()
        this.resultNotify := 1
        this.openFolderAfter := 0
        this.mojibakeSkippedCopy := false
        this.stageList := []
        this.copySucceeded := false
        this.copyFailed := false
        this.copyWasCancelled := false
        this.copyWasSkipped := false
        this.wasCancelled := false
        this.cascadeTitle := ""
        this.cascadeBefore := []
        this.cascadeTries := 0
        this.winrarFallback := 1
        this.winrarDir := ""
        this.winrarExe := ""
        this.unrarExe := ""
        this.bsdtarFallback := 1
        this.bsdtarExe := ""
        this.mojibakeFix := 1
        this.mojibakeExe := ""

        this.ext := Map()
        this.extExp := []
        ;renameExt 在“用 7-Zip 打开”(o) 里也会用到，这里先读，避免没走解压流程时取不到
        this.renameExtMap := Map()

        ini.ReadLoop("ext", this.ext, true)
        ini.ReadLoop("extExp", this.extExp)
        ini.ReadLoop("renameExt", this.renameExtMap, , true)

        this.logLevel := ini.logLevel

        this.cmdLog := ini.cmdLog
        this.hideRunSize := ini.hideRunSize

        if this.logLevel || this.cmdLog
            OnExit(ExitLog)

        return this

        ExitLog(*)
        {
            if this.log
                FileAppend(this.log "`n", A_ScriptDir "\log.txt", "UTF-8")
            if this.testLog
                FileAppend(this.testLog "`n", A_ScriptDir "\cmdLog.txt", "UTF-8")
        }

        SetCodePage()
        {
            ini.ReadLoop("codepage", cpCustomArr := [])
            arr := ["简体中文（GBK）", "繁体中文（大五码）", "日文（Shift_JIS）", "韩文（EUC-KR）", "UTF-8 Unicode"]
            for i in cpCustomArr
                arr.Push(i)
            cpArr2 := [936, 950, 932, 949, 65001]

            cpG := gui("+AlwaysOnTop +ToolWindow", "请选择或输入你需要的代码页")
            cpG.AddText()
            cpG.SetFont(, "Segoe UI")
            cpG.AddLink("", '<a href="https://docs.microsoft.com/zh-cn/windows/win32/intl/code-page-identifiers">其他代码页</a>')
            v := cpG.AddComboBox("", arr)
            v.ToolTip := "如需添加其他常用代码页,请参考上方链接`n输入 数字(标识符) 点击右边的 添加`n删除只能移除添加的项目"
            cpG.AddButton("yp", "添加").OnEvent("Click", Add)
            cpG.AddButton("yp", "删除").OnEvent("Click", Delete)
            cpG.AddText()
            cpG.AddButton("", "确定").OnEvent("Click", DetectCp)
            cpG.OnEvent("Escape", Close)
            cpG.OnEvent("Close", Close)
            cpG.Show()
            OnMessage(0x200, WM_MOUSEMOVE)
            WinWaitClose(cpg.Hwnd)

            Close(*) => (OnMessage(0x200, WM_MOUSEMOVE, 0), cpg.Destroy())

            Add(*)
            {
                if !(text := v.Text) || !IsNumber(text)
                    return
                for i in arr
                    if i = text
                        return
                cpCustomArr.Push(text), arr.push(Text), v.Delete(), v.Add(arr)
            }

            Delete(*)
            {
                if v.Value < 6 || !(text := v.Text) || !IsNumber(text)
                    return
                cpCustomArr.RemoveAt(v.Value - 5), arr.RemoveAt(v.Value), arr.Text := "", v.Delete(), v.Add(arr)

            }

            DetectCp(*)
            {
                if IsNumber(text := v.Text)
                    this.codePage := " -mcp=" text
                else
                {
                    for i in arr
                    {
                        if text = i
                        {
                            this.codePage := " -mcp=" cpArr2[A_Index]
                            break
                        }
                    }
                }

                for i in cpCustomArr
                {
                    if ini.Read(A_Index, , "codepage") != i
                        ini.Write(i, A_Index, "codepage")
                }
                loop
                {
                    if !(vaf := ini.Read(cpCustomArr.Length + A_Index, , "codepage"))
                        break
                    ini.Delete("codepage", cpCustomArr.Length + A_Index)
                }

                Close
            }

        }
    }

    Exec()
    {
        ;每次执行前重置结果，允许设置界面拖入文件后重复使用同一个实例
        this.failures := []
        this.skips := []
        this.outputs := []
        this.usedPasses := []
        this.copied := Map()
        this.copiedTo := Map()
        this.copySkipped := Map()
        this.deletedAfterCopy := Map()
        this.archiveCopyDecision := ""
        this.successCount := 0
        this.failReason := ""
        this.lastErrorLine := ""
        this.exitCode := -1
        this.stageList := []
        this.copySucceeded := false
        this.copyFailed := false
        this.copyWasCancelled := false
        this.copyWasSkipped := false
        this.copyCleanupText := ""
        this.mojibakeSkippedCopy := false
        this.multiSpawned := false
        this.wasCancelled := false

        if this.to = "x"
        {
            this.parallel := Max(0, Integer(ini.parallel || 0))
            this.copyTo := Integer(ini.copyTo || 0)
            this.copyToDir := RelativePath(ini.copyToDir || "")
            this.delAfterCopy := ini.delAfterCopy = "" ? 0 : Integer(ini.delAfterCopy)
            this.copyCancelCleanup := ini.copyCancelCleanup = "" ? 1 : Integer(ini.copyCancelCleanup)
            this.resultNotify := ini.resultNotify = "" ? 1 : Integer(ini.resultNotify)
            this.openFolderAfter := ini.openFolderAfter = "" ? 0 : Integer(ini.openFolderAfter)
        }

        try
        {
            switch this.to
            {
                case "x":
                    if this.muilt && !this.worker
                        this.SpawnIndependent()
                    else
                        this.Unzip()
                case "o": this.OpenZip()
                case "a": this.CreateZip()
                default:this.Unzip()
            }
        }
        catch as err
        {
            ToolTip()
            this.PassGuiClose()
            this.AddFailure("", "程序异常：" err.Message)
            if !this.worker
                MsgBox("智能解压时发生异常：`n`n" err.Message, app " - 智能解压", "IconX")
        }

        ;结果已经写回磁盘，主动让资源管理器刷新目标文件夹，免得用户还要手动 F5
        if !this.multiSpawned
        {
            if this.to = "a"
                this.RefreshExplorer(A_WorkingDir)
            else if this.defaultDir
                this.RefreshExplorer(this.defaultDir)
        }

        ;解压结束后统一给一个结果通知，包含最终走到哪一步
        if !this.worker && this.to = "x" && this.resultNotify && !this.multiSpawned
            this.ShowResultNotify()

        ;按设置打开产物所在的文件夹：
        ;有复制目标（且复制成功）就打开复制到的地方，否则打开压缩包所在文件夹
        if !this.worker && this.to = "x" && this.openFolderAfter && this.successCount > 0
        {
            openDir := this.defaultDir
            if this.copyTo && this.copyToDir && this.copiedTo.Count && !this.copyFailed && !this.copyWasCancelled && !this.copyWasSkipped
            {
                destList := []
                for src, copied in this.copiedTo
                    destList.Push(copied)
                if (destList.Length = 1)
                    openDir := destList[1]
                else
                    openDir := this.copyToDir
            }
            ;复制结果是单个文件时，打开它所在的文件夹
            if openDir && !DirExist(openDir) && FileExist(openDir)
            {
                SplitPath(openDir, , &openParent)
                openDir := openParent
            }
            if openDir && DirExist(openDir)
                try Run('explorer.exe "' openDir '"')
        }

        this.isRunning := false
        if this.worker
            this.WriteResult()

        if this.cmdHide && !this.guiShow && !this.worker && !this.multiSpawned
        {
            ToolTip("处理完成")
            Sleep(2000)
            ToolTip()
        }
        if !this.setShow
            ExitApp
    }

    ScheduleSourceDelete(path, pass, part, isNested)
    {
        if isNested || part != -1
            return
        if this.delSource || (pass && this.delWhenHasPass)
            this.pendingDeleteSources.Push(path)
    }

    Unzip(loopPath := "")
    {
        if !loopPath
        {
            this.pendingDeleteSources := []
            if !this.settingsLoaded
                this.LoadUnzipSettings()
            arr := this.arr
        } else
        {
            arr := [loopPath]
            SplitPath(loopPath, , &dir)
            SetWorkingDir(dir)
        }

        for i in arr
        {
            if !loopPath && A_WorkingDir != this.defaultDir
                SetWorkingDir(this.defaultDir)
            if !loopPath
            {
                this.index := A_Index
                this.BeginLog(i)
            }

            this.temp := tmpDir := "C:\SZ_" A_Now "_" DllCall("GetCurrentProcessId") "_" A_TickCount

            this.currentSize := FileGetSize(i)
            hideBool := this.currentSize / 1024 / 1024 < this.hideRunSize

            part := this.IsPart(i)
            if this.partSkip && !part
            {
                this.AddSkip(i, "不是第一卷分卷，已跳过")
                this.AddStep("跳过: 不是第一卷分卷")
                if !loopPath
                    this.EndLog("跳过")
                continue
            }

            if this.muilt && !this.guiShow && !hideBool
                this.Gui()

            if this.addDir2Pass
                SplitPath(i, , &dir), this.password.Push(RegExReplace(dir, ".+\\"))
            this.failReason := ""
            this.lastErrorLine := ""
            this.MarkStage("解压")
            zipx(i)
            if this.addDir2Pass
                this.password.RemoveAt(this.password.Length)

            if !DirExist(tmpDir)	;密码错误以及未输入正确密码
            {
                if this.failReason
                    this.AddFailure(i, this.failReason)
                else
                    this.AddFailure(i, "未能解压出任何文件（可能是密码错误、格式不支持或压缩包已损坏）")
                if !loopPath
                    this.EndLog("失败")
                continue
            }

            loop files tmpDir "\*.*", "RDF"
                AfterUnzip(A_LoopFileFullPath)

            loop files tmpDir "\*.*", "DF"
            {
                count := A_Index, souceFile := A_LoopFileFullPath
                if A_Index > 2
                    break
            }

            ;解压后没有文件
            if !IsSet(count)
            {
                this.AddFailure(i, this.failReason ? this.failReason : "解压完成但没有得到任何文件")
                this.RecycleItem(tmpDir, A_LineNumber, true)
                if !loopPath
                    this.EndLog("失败")
                continue
            }

            this.AddStep("输出: " this.FileCount(tmpDir) " 个文件 / " this.DirSize(tmpDir) " 字节")

            notDir := 0
            loop files tmpDir "\*.*", "FR"
            {
                if !DirExist(A_LoopFileFullPath)
                    notDir++ , souceFile2 := A_LoopFileFullPath
                if notDir = 2
                    break
            }

            if count = 1 || notDir = 1	;只有一个文件或文件夹
            {
                if notDir = count	;单个文件夹包含单个文件
                    souceFile := souceFile2

                isDir := DirExist(souceFile)
                SplitPath(souceFile, &name, , &ext)

                outFile := this.MoveItem(souceFile, A_WorkingDir "\" name, isDir, A_LineNumber)

                if InStr(outFile, tmpDir)
                {
                    this.AddFailure(i, "无法把解压结果移动到目标文件夹（可能权限不足、路径过长或目标被占用）")
                    if !loopPath
                        this.EndLog("失败")
                    continue
                }

                this.AddStep("移动: " outFile)
                this.AddOutput(outFile)
                if !loopPath
                    this.successCount++

                this.RecycleItem(tmpDir, A_LineNumber, true)

                if !this.nesting && !this.nestingMuilt
                {
                    if !loopPath
                    {
                        this.CopyOutputs()
                        this.EndLog("成功")
                    }
                    continue
                }

                if !isDir
                {
                    if this.nesting
                        UnZipNesting(outFile, ext)
                } else if this.nestingMuilt
                    loop files outFile "\*.*", "F"
                        UnZipNesting(A_LoopFileFullPath, A_LoopFileExt)
                if !loopPath
                {
                    this.CopyOutputs()
                    this.EndLog("成功")
                }

            } else	;多个文件
            {
                SplitPath(i, , , , &nameNoEXT)
                outFile := this.MoveItem(tmpDir, A_WorkingDir "\" nameNoEXT, 1, A_LineNumber)

                if InStr(outFile, tmpDir)
                {
                    this.AddFailure(i, "无法把解压结果移动到目标文件夹（可能权限不足、路径过长或目标被占用）")
                    if !loopPath
                        this.EndLog("失败")
                    continue
                }

                this.AddStep("移动: " outFile)
                this.AddOutput(outFile)
                if !loopPath
                    this.successCount++

                if this.nestingMuilt
                    loop files outFile "\*.*", "F"
                        UnZipNesting(A_LoopFileFullPath, A_LoopFileExt)
                if !loopPath
                {
                    this.CopyOutputs()
                    this.EndLog("成功")
                }
            }
        }

        if loopPath
            return

        if !this.worker
        {
            this.MaintainPasswords()
            if !this.MaybeFixMojibake()
                this.CopyOutputs()
        }

        ;只有整次处理没有任何错误、跳过、取消或复制问题时，才删除源文件
        if !this.worker && this.pendingDeleteSources.Length
        {
            clean := !this.failures.Length && !this.skips.Length && !this.copyFailed && !this.copyWasCancelled && !this.copyWasSkipped && !this.mojibakeSkippedCopy && !this.wasCancelled
            if clean
            {
                for src in this.pendingDeleteSources
                    if FileExist(src)
                        this.RecycleItem(src, A_LineNumber)
            }
            this.pendingDeleteSources := []
        }

        if !this.worker && !this.resultNotify
        {
            if this.failures.Length
                this.ShowFailures()
            else if this.skips.Length && !this.successCount
                this.ShowSkipsOnly()
        }

        ;执行解压
        zipx(path)
        {
            this.PassGuiClose()
            this.AddStep("7-Zip 探测: " path)
            if this.logLevel
                this.log .= '`n#####`n' path '`n'

            pass := ""
            this.continue := false
            this.error := false

            for i in this.password
            {
                if A_Index = 1
                {
                    this.isFile := this.isCmdReturn := false
                    this.needPass := 4
                    cmdArgs := this.7z ' l -slt -bsp1  "' path '"'
                    if this.cmdLog
                        this.testLog .= '`n#####`n' cmdArgs '`n'
                    this.RunCmd(cmdArgs, , CheckEncrypted)

                    switch this.needPass
                    {
                        case 0: break
                        case 1: continue
                        case 2:
                        {
                            total := 0
                            for n in this.password
                                if n
                                    total += 1
                            this.PassGuiShow("7-Zip", total)
                            idx := 0
                            for n in this.password
                            {
                                if n
                                {
                                    idx += 1
                                    this.PassGuiUpdate(idx, total, "7-Zip")
                                    this.isFile := this.isCmdReturn := false
                                    this.needPass := 5
                                    cmdArgs := this.7z ' l -slt -bsp1 -p"' n '" "' path '"'
                                    this.RunCmd(cmdArgs, , CheckEncrypted)
                                    if this.cmdLog
                                        this.testLog .= '`n#####`n' cmdArgs '`n'
                                    if this.needPass = 1
                                    {
                                        this.error := 0
                                        pass := ' -p"' this.AddPass(n, loopPath != "") '"'
                                        this.AddStep("密码: " n "（第 " idx " / " total " 个，引擎 7-Zip）")
                                        this.PassGuiClose()
                                        break 2
                                    }
                                }
                            }
                            this.PassGuiClose()
                        }
                        case 3:
                            if this.TryWinRAR(path, tmpDir, pass)
                            {
                                FallbackSuccess()
                                return
                            }
                            if this.IsMp4File(path)
                                this.failReason := "这是 MP4 视频，不是压缩包（文件后缀可能被改错）"
                            else if !this.failReason
                                this.failReason := "无法读取压缩包（不是压缩包、格式不支持或文件已损坏）"
                            return
                    }
                    ;无需密码时不再逐个测试密码库
                    if this.needPass = 0
                        break
                }

                this.CheckCMD(, this.7z ' t -bsp1 "' path '" -p"' i '"')

                if this.continue
                {
                    if this.TryWinRAR(path, tmpDir, pass)
                    {
                        FallbackSuccess()
                        return
                    }
                    if this.IsMp4File(path)
                        this.failReason := "这是 MP4 视频，不是压缩包（文件后缀可能被改错）"
                    else if !this.failReason
                        this.failReason := "无法读取压缩包（不是压缩包、格式不支持或文件已损坏）"
                    return
                }

                if !this.error
                {
                    if i
                    {
                        pass := ' -p"' this.AddPass(i, loopPath != "") '"'
                        this.AddStep("密码: " i "（引擎 7-Zip）")
                    }
                    break
                }
            }

            if this.error && !this.failReason
                this.failReason := (this.needPass = 2) ? "压缩包已加密，但没有可用密码" : "密码错误或压缩包已损坏"

            if !this.needPass || !this.error	;密码正确或无需密码
            {
                this.Run7z(hideBool, 'x', path, '" -aou -o' tmpDir pass this.excludeArgs this.codePage, hideBool || this.guiShow, () => IsSuccess(), A_LineNumber)

                if IsSuccess()
                {
                    if part != -1
                        return
                    if loopPath
                        this.RecycleItem(path, A_LineNumber, true)
                    else
                        this.ScheduleSourceDelete(path, pass, part, loopPath)
                }
                else if this.TryWinRAR(path, tmpDir, pass)
                {
                    FallbackSuccess()
                    return
                }
            } else
            {
                this.tryPasssword := ""
                if this.autoAddPass
                    SetTimer(TrackPass, 10)
                this.Run7z(false, 'x', path, '" -aou -o' tmpDir this.excludeArgs this.codePage, , () => IsSuccess(), A_LineNumber)
                SetTimer(TrackPass, 0), ToolTip()

                if this.tryPasssword && this.exitCode != 255
                {
                    this.error := true
                    this.AddStep("密码(手动输入): " this.tryPasssword)
                    this.CheckCMD(, this.7z ' t -bsp1 "' path '" -p"' this.tryPasssword '"')
                    if !this.error
                        this.AddPass(this.tryPasssword, loopPath != "")
                }

                success := IsSuccess()
                if success && part = -1
                {
                    if loopPath
                        this.RecycleItem(path, A_LineNumber, true)
                    else if this.delSource || this.delWhenHasPass
                        this.ScheduleSourceDelete(path, "manual", part, loopPath)	;密码错误需手动输入密码
                }
                else if !success && this.TryWinRAR(path, tmpDir, pass)
                {
                    FallbackSuccess()
                    return
                }
            }

            FallbackSuccess()
            {
                if part != -1
                    return
                if loopPath
                    this.RecycleItem(path, A_LineNumber, true)
                else
                    this.ScheduleSourceDelete(path, pass, part, loopPath)
            }

            TrackPass()
            {
                title := "ahk_pid " this.pid
                if WinExist(title) && WinActive(title)
                {
                    try
                        if InStr(ControlGetText("Button1", title), "&S")
                        {
                            if !ControlGetChecked("Button1", title)
                                return (this.tryPasssword := "", ToolTip())
                        } else if !ControlGetText("Static14", title)
                            return (SetTimer(TrackPass, 0), ToolTip())

                    try
                        if (str := ControlGetText("Edit1", title))
                            this.tryPasssword := str

                    try
                        if ControlGetText("Static14", title)
                            this.tryPasssword := ""

                    if this.tryPasssword
                        ToolTip "当前密码 : " this.tryPasssword
                } else
                    ToolTip()
            }

            CheckEncrypted(LineNum, Line)
            {
                if this.isCmdReturn
                    return

                if this.cmdLog
                    this.testLog .= "[" LineNum "] " line '`n'

                if !this.isFile && InStr(Line, "Attributes = A") || Line ~= "CRC = [A-Z0-9]+"
                    this.isFile := true
                else if this.isFile && InStr(Line, "Attributes = D") || Line ~= "CRC = *?$"
                    this.isFile := false
                else if InStr(Line, "Encrypted = -")
                    this.needPass := 0

                else if InStr(Line, "Encrypted = +") || InStr(Line, "Wrong password?")
                    LogAndReturn(1, A_LineNumber)
                else if InStr(Line, "Enter password (will not be echoed):")
                    LogAndReturn(2, A_LineNumber)
                else if this.needPass = 5 && InStr(Line, "Errors: 1")
                    LogAndReturn(2, A_LineNumber)
                else if InStr(Line, "Unexpected end of archive")
                {
                    this.SetFail("压缩包不完整：缺少后续分卷（.z02/.z03…）或文件未下载完整")
                    this.continue := true, LogAndReturn(3, A_LineNumber)
                }
                else if InStr(Line, "Errors: 1") || InStr(Line, "Cannot open the file as archive")
                {
                    this.SetFail("无法读取压缩包（不是压缩包、格式不支持或文件已损坏）")
                    this.continue := true, LogAndReturn(3, A_LineNumber)
                }

                if InStr(Line, "Data Error") || InStr(Line, "CRC Failed")
                    this.SetFail("压缩包数据损坏（CRC 校验失败）")
                if InStr(Line, "ERROR")
                    this.lastErrorLine := Trim(Line)

                LogAndReturn(num := "", logLineNum := "")
                {
                    this.isCmdReturn := true
                    this.needPass := num
                    ProcessClose(this.CMDPID), ProcessWaitClose(this.CMDPID)
                    this.CMDPID := 0
                    this.Loging(cmdArgs '`n[' LineNum '] ' line, logLineNum, this.needPass > 2 ? 3 : 4)
                }
            }

            IsSuccess()
            {
                if !this.exitCode
                    return true

                if !DirExist(tmpDir)
                {
                    if !this.failReason
                        this.failReason := this.ExitReason(this.exitCode)
                    return false
                }

                if this.exitCode != 255
                {
                    folderSize := this.fileSystemObject.GetFolder(tmpDir).Size
                    this.Loging("文件大小: " this.currentSize " 临时文件夹大小: " folderSize, A_LineNumber)

                    if folderSize >= this.currentSize
                        return true
                    else if folderSize / this.currentSize * 100 > this.succesSpercent
                        return true
                }

                if !this.failReason
                    this.failReason := this.ExitReason(this.exitCode)
                this.RecycleItem(tmpDir, A_LineNumber, true)
                return false
            }
        }

        ;解压嵌套
        UnZipNesting(path, ext)
        {
            if !this.IsArchiveExt(ext) || !this.IsArchiveFile(path) || !(part := this.IsPart(path))
                return
            this.MarkStage("嵌套解压")
            this.AddStep("嵌套: " path)

            timeSave := FileGetTime(path), sizeSave := FileGetSize(path)
            this.exitCode := -1
            this.Unzip(path)
            this.Loging("解压嵌套 <--> " path, A_LineNumber)

            if !this.exitCode && part = -1 && FileExist(path) && FileGetTime(path) = timeSave && FileGetSize(path) = sizeSave	;!exitCode &&
                this.RecycleItem(path, A_LineNumber)
        }

        ; 解压后处理
        AfterUnzip(path)
        {
            static isRead := false, obj := { rename: { ext: Map(), name: Map(), exp: Map() },
                deleteExp: [] }

            if !isRead
            {
                ini.ReadLoop("renameExt", obj.rename.ext, , true)
                ini.ReadLoop("renameName", obj.rename.name, , true)
                ini.ReadLoop("renameExp", obj.rename.exp, , true)
                ini.ReadLoop("deleteExp", obj.deleteExp)

                isRead := true
            }

            if (isDir := DirExist(path)) && this.fileSystemObject.GetFolder(path).Size = 0	;空文件夹
                return this.RecycleItem(path, A_LineNumber)

            SplitPath(path, &name, &dir, &ext, &nameNoExt)

            for i in obj.deleteExp
                if name ~= i
                {
                    this.AddStep("删除: " path "（匹配 deleteExp）")
                    return this.RecycleItem(path, A_LineNumber)
                }

            for ori, out in obj.rename.ext
            {
                if !isDir && ext = ori
                {
                    if this.IsArchiveExt(out) && !this.IsArchiveFile(path)
                        continue
                    name := nameNoExt '.' out
                    break
                }
            }

            for needle, replaceText in obj.rename.name
                if InStr(name, needle)
                    name := StrReplace(name, needle, replaceText)

            for needle, replaceText in obj.rename.exp
                if name ~= needle
                    name := RegExReplace(name, needle, replaceText)

            if path != dir "\" name
            {
                this.MarkStage("改名")
                this.AddStep("renameExt: " path " -> " dir "\" name)
                this.MoveItem(path, dir "\" name, isDir, A_LineNumber)
            }
        }

    }

    MojibakeExePath()
    {
        v := RelativePath(ini.mojibakeExe || "")
        ; 旧版 ini 可能把中文名存成了 ?，这种情况回退到默认路径
        if !v || InStr(v, "?")
            v := A_ScriptDir "\日文乱码处理软件.exe"
        if DirExist(v)
            v := RTrim(v, "\") "\日文乱码处理软件.exe"
        return v
    }

    LoadUnzipSettings()
    {
        this.autoAddPass := ini.autoAddPass
        this.dynamicPassSort := ini.dynamicPassSort
        this.test := ini.test
        this.partSkip := ini.partSkip
        this.delSource := ini.delSource
        this.delWhenHasPass := ini.delWhenHasPass
        this.nesting := ini.nesting
        this.nestingMuilt := ini.nestingMuilt
        this.succesSpercent := ini.successPercent
        this.autoRemovePass := ini.autoRemovePass
        this.parallel := Max(0, Integer(ini.parallel || 0))
        this.copyTo := Integer(ini.copyTo || 0)
        this.copyToDir := RelativePath(ini.copyToDir || "")
        this.delAfterCopy := ini.delAfterCopy = "" ? 0 : Integer(ini.delAfterCopy)
        this.copyCancelCleanup := ini.copyCancelCleanup = "" ? 1 : Integer(ini.copyCancelCleanup)
        this.resultNotify := ini.resultNotify = "" ? 1 : Integer(ini.resultNotify)
        this.openFolderAfter := ini.openFolderAfter = "" ? 0 : Integer(ini.openFolderAfter)
        this.winrarFallback := ini.winrarFallback = "" ? 1 : Integer(ini.winrarFallback)
        this.winrarDir := RelativePath(ini.winrarDir || "")
        this.bsdtarFallback := ini.bsdtarFallback = "" ? 1 : Integer(ini.bsdtarFallback)
        this.bsdtarExe := RelativePath(ini.bsdtarExe || "")
        if DirExist(this.bsdtarExe)
            this.bsdtarExe := this.bsdtarExe "\tar.exe"
        ; 没设置或指向的文件不存在时，优先用随包带的 tar.exe
        if !this.bsdtarExe || !FileExist(this.bsdtarExe)
            if FileExist(A_ScriptDir "\tar.exe")
                this.bsdtarExe := A_ScriptDir "\tar.exe"
        if !this.bsdtarExe || !FileExist(this.bsdtarExe)
            this.bsdtarExe := A_WinDir "\System32\tar.exe"
        this.logMax := Max(1, Integer(ini.logMax || 100))
        this.mojibakeFix := ini.mojibakeFix = "" ? 1 : Integer(ini.mojibakeFix)
        this.mojibakeExe := this.MojibakeExePath()

        this.renameExtMap := Map()
        ini.ReadLoop("renameExt", this.renameExtMap, , true)

        targetDir := ini.targetDir
        if targetDir
            targetDir := targetDir ~= "i)^[a-z]:\\$" ? targetDir : RTrim(targetDir, "\")

        this.addDir2Pass := ini.Read("addDir2Pass", , "set")

        if targetDir && DirExist(targetDir)
            SetWorkingDir(this.defaultDir := targetDir)

        this.password := ["", ini.lastPass, this.FormatPassword(A_Clipboard)]
        pinfo := ReadPasswordSection(ini.path)
        for i, p in pinfo.values
            this.password.Push(p)

        excludeExt := []
        ini.ReadLoop("excludeExt", excludeExt)
        excludeName := []
        ini.ReadLoop("excludeName", excludeName)
        this.excludeArgs := ""
        if excludeExt.Length || excludeName.Length
        {
            for i in excludeExt
                this.excludeArgs .= ' -x!*.' i
            for i in excludeName
                this.excludeArgs .= ' -x!*' i '*'
        }
        if this.excludeArgs
            this.excludeArgs .= " -r"

        if this.dynamicPassSort || this.autoAddPass
        {
            this.dynamicPassArr := []
            this.passwordMap := Map()

            for i, p in pinfo.values
            {
                if this.passwordMap.Has(p)
                    continue
                this.passwordMap[p] := i
                this.dynamicPassArr.Push([p, pinfo.counts.Has(i) ? pinfo.counts[i] : 0])
            }
        }

        this.fileSystemObject := ComObject("Scripting.FileSystemObject")
        this.FindWinRAR()
        this.settingsLoaded := true
    }

    MaintainPasswords()
    {
        if this.autoRemovePass && (this.dynamicPassSort || this.autoAddPass)
        {
            if this.dynamicPassSort
                this.PasswordSort()

            if this.dynamicPassArr.Length > this.autoRemovePass
            {
                this.dynamicPassArr.RemoveAt(this.autoRemovePass + 1, this.dynamicPassArr.Length - this.autoRemovePass)
                this.WritePasswordSections()
                this.BuildPasswordRuntimeList()
            }
        } else if this.dynamicPassSort
            this.PasswordSort()
    }

    AddPass(pass, isNested := false)
    {
        if !pass
            return

        if !isNested
            this.notLoopPass := pass
        else if pass = this.notLoopPass
            return pass

        if !this.worker && ini.lastPass != pass
            ini.Write(pass, "lastPass", "temp")

        if this.worker
            this.usedPasses.Push(pass)

        if this.dynamicPassSort || this.autoAddPass
        {
            if !this.passwordMap.Has(pass) && this.password.Length > 2 && this.password[3] = pass
                return pass

            if !this.passwordMap.Has(pass)
            {
                this.dynamicPassArr.Push([pass, 1]), this.passwordMap[pass] := this.dynamicPassArr.Length
                if this.autoAddPass && !this.worker
                    ini.Write(pass, this.passwordMap.Count, "password")
            } else
                this.dynamicPassArr[this.passwordMap[pass]][2]++
        }
        return pass
    }

    IsPart(path)
    {
        SplitPath(path, &name)

        if name ~= "i)\.part\d\.rar$"
        {
            if InStr(name, ".part1.rar")
                return 1
            this.Loging("可能是分卷包  <--> " path, A_LineNumber, 5)
            return 0
        } else if name ~= "\..+\.\d+$"
        {
            if name ~= "\..+.0+1"
                return 1
            this.Loging("可能是分卷包  <--> " path, A_LineNumber, 5)
            return 0
        } else if name ~= "i)\.z\d+(_.*)?$"
        {
            if name ~= "i)\.z0*1(_.*)?$"
                return 1
            this.Loging("可能是分卷包  <--> " path, A_LineNumber, 5)
            return 0
        }
        return -1
    }

    PasswordSort()
    {
        old := []
        for p in this.dynamicPassArr
            old.Push([p[1], p[2]])

        if this.dynamicPassArr.Length > 1
            this.dynamicPassArr := this.MergeSortPassword(this.dynamicPassArr)

        changed := false
        if old.Length != this.dynamicPassArr.Length
            changed := true
        else
        {
            for i, p in this.dynamicPassArr
            {
                if old[i][1] != p[1] || old[i][2] != p[2]
                {
                    changed := true
                    break
                }
            }
        }

        if changed
            this.WritePasswordSections()

        this.BuildPasswordRuntimeList()
    }

    MergeSortPassword(arr)
    {
        if arr.Length <= 1
            return arr

        mid := arr.Length // 2
        left := [], right := []
        for i, p in arr
            if i <= mid
                left.Push(p)
            else
                right.Push(p)

        left := this.MergeSortPassword(left)
        right := this.MergeSortPassword(right)

        out := []
        i := 1, j := 1
        while i <= left.Length && j <= right.Length
        {
            if left[i][2] >= right[j][2]
            {
                out.Push(left[i])
                i += 1
            }
            else
            {
                out.Push(right[j])
                j += 1
            }
        }
        while i <= left.Length
        {
            out.Push(left[i])
            i += 1
        }
        while j <= right.Length
        {
            out.Push(right[j])
            j += 1
        }
        return out
    }

    WritePasswordSections()
    {
        try IniDelete(ini.path, "password")
        try IniDelete(ini.path, "passwordSort")
        for i, p in this.dynamicPassArr
        {
            IniWrite(p[1], ini.path, "password", i)
            IniWrite(p[2], ini.path, "passwordSort", i)
        }
    }

    BuildPasswordRuntimeList()
    {
        newPassword := ["", ini.lastPass, this.FormatPassword(A_Clipboard)]
        seen := Map()
        for p in newPassword
            if p
                seen[p] := true
        for p in this.dynamicPassArr
            if p[1] && !seen.Has(p[1])
                newPassword.Push(p[1]), seen[p[1]] := true
        this.password := newPassword
    }

    PasswordClear(index, delete := false)
    {
        if delete
            ini.Delete("password", index), ini.Delete("passwordSort", index)
        else
            ini.Write(, index, "password"), ini.Write(, index, "passwordSort")
    }

    FormatPassword(str) => StrLen(str) < 100 ? Trim(RegExReplace(str, "(\R*)")) : ""

    FindWinRAR()
    {
        this.winrarExe := ""
        this.unrarExe := ""
        if !this.winrarFallback
            return

        dirs := []
        if this.winrarDir
            dirs.Push(this.winrarDir)
        dirs.Push(A_ScriptDir "\WinRAR")

        for key in ["HKLM\SOFTWARE\WinRAR", "HKLM\SOFTWARE\WOW6432Node\WinRAR", "HKCU\SOFTWARE\WinRAR"]
        {
            exe := ""
            try exe := RegRead(key, "exe64")
            if !exe
                try exe := RegRead(key, "exe32")
            if exe
                dirs.Push(exe)
        }

        for base in [EnvGet("ProgramFiles"), EnvGet("ProgramFiles(x86)")]
            if base
                dirs.Push(base "\WinRAR")

        for p in dirs
        {
            if DirExist(p)
            {
                if FileExist(p "\WinRAR.exe")
                    this.winrarExe := p "\WinRAR.exe"
                if FileExist(p "\UnRAR.exe")
                    this.unrarExe := p "\UnRAR.exe"
            } else if FileExist(p)
            {
                SplitPath(p, &fileName, &d)
                if fileName = "UnRAR.exe"
                {
                    this.unrarExe := p
                    if FileExist(d "\WinRAR.exe")
                        this.winrarExe := d "\WinRAR.exe"
                } else if fileName = "WinRAR.exe"
                {
                    this.winrarExe := p
                    if FileExist(d "\UnRAR.exe")
                        this.unrarExe := d "\UnRAR.exe"
                }
            }
            if this.winrarExe || this.unrarExe
                break
        }
    }

    IsArchiveExt(ext)
    {
        ext := StrLower(ext)
        if this.ext.Has(ext)
            return true
        for k in ["rar", "zip", "7z", "tar", "gz", "bz2", "xz", "cab", "iso"]
            if ext = k
                return true
        return false
    }

    FileCount(dir)
    {
        n := 0
        loop files dir "\*.*", "RF"
            n++
        return n
    }

    IsArchiveFile(path)
    {
        try
        {
            f := FileOpen(path, "r")
            if !f
                return false
            magic := f.ReadUInt()
            ;只接受 ZIP 本地头/EOCD/ZIP64 结构；PK 07 08 是 data descriptor，不是合法起点
            if (magic = 0x04034B50 || magic = 0x06054B50 || magic = 0x06064B50 || magic = 0x07064B50)
                return true
            if magic = 0x21726152
                return true
            if magic = 0xAFBC7A37
            {
                if f.ReadUShort() = 0x1C27
                    return true
            }
            if magic = 0x4643534D
                return true
            if magic = 0x587A37FD
                return true
            if (magic & 0xFFFF) = 0x8B1F
                return true
            if (magic & 0xFFFFFF) = 0x685A42
                return true

            try
            {
                f.Seek(257)
                if f.Read(5) = "ustar"
                    return true
                f.Seek(32769)
                if f.Read(5) = "CD001"
                    return true
            }

            ;MP4+ZIP 复合文件：ZIP 尾部 EOCD 可能不在文件最后，往前找 64KB
            size := f.Length
            tailLen := size < 65557 ? size : 65557
            if tailLen >= 22
            {
                f.Seek(size - tailLen)
                buf := Buffer(tailLen)
                f.RawRead(buf, tailLen)
                loop tailLen - 3
                {
                    o := A_Index - 1
                    if (NumGet(buf, o, "UChar") = 0x50
                        && NumGet(buf, o + 1, "UChar") = 0x4B
                        && NumGet(buf, o + 2, "UChar") = 0x05
                        && NumGet(buf, o + 3, "UChar") = 0x06)
                    {
                        nTotal := NumGet(buf, o + 10, "UShort")
                        cdSize := NumGet(buf, o + 12, "UInt")
                        cdOff := NumGet(buf, o + 16, "UInt")
                        if (nTotal > 0 && cdSize > 0 && cdOff + cdSize <= size)
                            return true
                    }
                }
            }
            return false
        }
        catch
            return false
        finally
        {
            try f.Close()
        }
    }

    IsMp4File(path)
    {
        try
        {
            f := FileOpen(path, "r")
            if !f
                return false
            f.Seek(4)
            return f.Read(4) = "ftyp"
        }
        catch
            return false
        finally
        {
            try f.Close()
        }
    }


    DirSize(dir)
    {
        total := 0
        loop files dir "\*.*", "RDF"
            total += A_LoopFileSize
        return total
    }

    WaitForDirStable(dir, timeoutSec, firstFileTimeout := 60)
    {
        start := A_TickCount
        lastSize := -1
        stable := 0
        while (A_TickCount - start) < (timeoutSec * 1000)
        {
            if this.DirSize(dir) = 0 && (A_TickCount - start) > (firstFileTimeout * 1000)
                return false

            size := this.DirSize(dir)
            if size > 0 && size = lastSize
                stable++
            else
                stable := 0

            if stable >= 10
                return true

            lastSize := size
            Sleep(200)
        }
        return this.DirSize(dir) > 0
    }

    CreateHardLink(link, target)
    {
        try
            return DllCall("CreateHardLinkW", "Str", link, "Str", target, "Ptr", 0)
        catch
            return false
    }

    ; 试密码时的小进度窗：让用户看到正在试第几个
    PassGuiShow(engine, total)
    {
        if this.worker || total < 2
            return
        this.PassGuiClose()
        g := Gui("+AlwaysOnTop -MinimizeBox", "SmartZip - 正在试密码")
        g.SetFont("s10")
        g.AddText("w430", "解压引擎：" engine)
        txt := g.AddText("w430", "共 " total " 个候选密码")
        bar := g.AddProgress("w430 h16 Range0-100")
        g.Show("w460 h140")
        this.passGui := { gui: g, txt: txt, bar: bar }
    }

    PassGuiUpdate(idx, total, engine)
    {
        if !this.passGui
            return
        this.passGui.txt.Value := "正在试第 " idx " / " total " 个密码（引擎：" engine "）"
        this.passGui.bar.Value := Round((idx - 1) / Max(1, total) * 100)
        Sleep(40)
    }

    PassGuiClose()
    {
        if !this.HasOwnProp("passGui") || !this.passGui
            return
        try this.passGui.gui.Destroy()
        this.passGui := ""
    }

    TryUnRAR(path, tmpDir, passPwd, pwds)
    {
        SplitPath(path, &name, &dir, &ext, &nameNoExt)
        linkDir := A_Temp "\SmartZip_unrar_" A_TickCount "_" A_Index
        try DirCreate(linkDir)
        catch
            return false
        linkPath := linkDir "\" nameNoExt ".rar"
        if !this.CreateHardLink(linkPath, path)
        {
            try FileCopy(path, linkPath, 0)
            catch
            {
                try DirDelete(linkDir, 1)
                return false
            }
        }

        ;取第一个文件名，用 UnRAR p 只解出这一个文件验密码，避免每个密码都整包解压
        lines := []
        try this.RunCmd('"' this.unrarExe '" lb "' linkPath '"', "CP0", (n, line) => lines.Push(line))
        first := ""
        for line in lines
        {
            if Trim(line)
            {
                first := Trim(line)
                break
            }
        }
        if !first
        {
            try DirDelete(linkDir, 1)
            return false
        }

        totalPwd := pwds.Length
        this.AddStep("UnRAR: 尝试 " totalPwd " 个候选密码（rar）")
        this.PassGuiShow("UnRAR", totalPwd)

        found := ""
        pwdIdx := 0
        for pwd in pwds
        {
            pwdIdx += 1
            this.PassGuiUpdate(pwdIdx, totalPwd, "UnRAR")
            cmd := 'cmd /c ""' this.unrarExe '" p -inul -p"' pwd '" "' linkPath '" "' first '" >NUL 2>NUL"'
            code := RunWait(cmd, dir, "Hide")
            if (code = 0)
            {
                found := pwd
                break
            }
        }

        if found != ""
        {
            this.AddStep("密码: " found "（第 " pwdIdx " / " totalPwd " 个，引擎 UnRAR）")
            if found != passPwd
                this.AddPass(found, false)

            try DirDelete(tmpDir, 1)
            try DirCreate(tmpDir)
            pid := 0
            try Run('"' this.unrarExe '" x -o+ -y -p"' found '" "' linkPath '" "' tmpDir '\"', dir, "Hide", &pid)
            if pid
            {
                try ProcessWaitClose(pid, 1800)
                if ProcessExist(pid)
                    try ProcessClose(pid)
            }
            if this.DirSize(tmpDir) > 0
            {
                try DirDelete(linkDir, 1)
                this.PassGuiClose()
                this.exitCode := 0
                this.failReason := ""
                return true
            }
        }

        this.PassGuiClose()
        try DirDelete(linkDir, 1)
        try DirDelete(tmpDir, 1)
        return false
    }

    TryWinRAR(path, tmpDir, pass)
    {
        if this.TryBsdtar(path, tmpDir, pass)
            return true
        if !this.winrarFallback
            return false
        if DirExist(path)
            return false
        if this.IsMp4File(path) && !this.IsArchiveFile(path)
            return false
        if !this.winrarExe && !this.unrarExe
        {
            this.failReason := (this.failReason ? this.failReason "；" : "") "未找到 WinRAR/UnRAR，无法尝试 fallback"
            return false
        }

        SplitPath(path, &name, &dir, &ext, &nameNoExt)
        targetExt := ""
        for k, v in this.renameExtMap
        {
            if (k = ext)
            {
                targetExt := StrLower(v)
                break
            }
        }
        if !targetExt
        {
            ;7-Zip 失败后，源后缀本身是压缩包就强制再试 WinRAR/UnRAR；
            ;不按文件头拦截，否则 WinRAR 能开的 ZIP 会被误跳过。
            if this.IsArchiveExt(ext)
                targetExt := StrLower(ext)
            else
                return false
        }
        if !this.IsArchiveExt(targetExt)
            return false

        candidates := [targetExt]
        for v in ["zip", "rar"]
        {
            if this.IsArchiveExt(v) && v != StrLower(ext)
            {
                exists := false
                for c in candidates
                    if c = v
                        exists := true
                if !exists
                    candidates.Push(v)
            }
        }

        passPwd := ""
        if RegExMatch(pass, '-p"(.*)"', &m)
            passPwd := m[1]

        pwds := []
        seen := Map()
        if passPwd
        {
            seen[passPwd] := true
            pwds.Push(passPwd)
        }
        for p in this.password
        {
            if p && !seen.Has(p)
            {
                seen[p] := true
                pwds.Push(p)
            }
        }
        if !pwds.Length
        {
            this.failReason := (this.failReason ? this.failReason "；" : "") "没有可用密码"
            return false
        }

        tried := ""
        for candidate in candidates
        {
            if candidate = "zip" && !this.winrarExe
                continue
            if candidate = "rar" && !this.winrarExe && !this.unrarExe
                continue
            if candidate = "rar" && this.unrarExe
            {
                if this.TryUnRAR(path, tmpDir, passPwd, pwds)
                    return true
                tried .= (tried ? "/" : "") "rar(" pwds.Length ")"
                try DirDelete(tmpDir, 1)
                continue
            }

            linkDir := A_Temp "\SmartZip_winrar_" A_TickCount "_" A_Index
            try
                DirCreate(linkDir)
            catch
                continue

            linkPath := linkDir "\" nameNoExt "." candidate
            if !this.CreateHardLink(linkPath, path)
            {
                try
                    FileCopy(path, linkPath, 0)
                catch
                {
                    try DirDelete(linkDir, 1)
                    continue
                }
            }

            isUnrar := (candidate = "rar" && this.unrarExe)
            baseCmd := ""
            if isUnrar
                baseCmd := '"' this.unrarExe '" x -o+ -y'
            else if this.winrarExe
                baseCmd := '"' this.winrarExe '" x -o+ -y'
            else
            {
                try DirDelete(linkDir, 1)
                continue
            }

            totalPwd := pwds.Length
            this.AddStep("WinRAR: 尝试 " totalPwd " 个候选密码（" candidate "）")
            this.PassGuiShow("WinRAR", totalPwd)
            pwdIdx := 0
            for pwd in pwds
            {
                pwdIdx += 1
                this.PassGuiUpdate(pwdIdx, totalPwd, "WinRAR")
                try DirDelete(tmpDir, 1)
                try DirCreate(tmpDir)

                cmd := baseCmd
                if pwd
                    cmd .= ' -p"' pwd '"'
                cmd .= ' "' linkPath '" "' tmpDir '\"'

                pid := 0
                try
                    Run(cmd, dir, "Hide", &pid)
                catch
                    pid := 0

                if pid
                {
                    if isUnrar
                    {
                        start := A_TickCount
                        while (A_TickCount - start) < 10000
                        {
                            if this.DirSize(tmpDir) > 0
                                break
                            if !ProcessExist(pid)
                                break
                            Sleep(200)
                        }
                        if this.DirSize(tmpDir) = 0 && !ProcessExist(pid)
                        {
                            try DirDelete(tmpDir, 1)
                            continue
                        }
                    }

                    try ProcessWaitClose(pid, 1800)
                    if ProcessExist(pid)
                        try ProcessClose(pid)
                }

                if this.DirSize(tmpDir) > 0
                {
                    this.AddStep("密码: " (pwd ? pwd : "（无密码）") "（第 " pwdIdx " / " totalPwd " 个，引擎 WinRAR）")
                    if pwd && pwd != passPwd
                        this.AddPass(pwd, false)
                    try DirDelete(linkDir, 1)
                    this.PassGuiClose()
                    this.exitCode := 0
                    this.failReason := ""
                    return true
                }
            }
            this.PassGuiClose()

            try DirDelete(linkDir, 1)
            tried .= (tried ? "/" : "") candidate "(" pwds.Length ")"
            try DirDelete(tmpDir, 1)
        }

        this.failReason := (this.failReason ? this.failReason "；" : "") "已尝试 WinRAR 解压 " (tried ? tried : "（无可用目标后缀）") "，仍失败"
        return false
    }

    TryBsdtar(path, tmpDir, pass)
    {
        if !this.bsdtarFallback || !this.bsdtarExe || !FileExist(this.bsdtarExe)
            return false
        if DirExist(path)
            return false
        ;纯 MP4 视频跳过；MP4+ZIP 复合文件仍可用 bsdtar 试密码
        if this.IsMp4File(path) && !this.IsArchiveFile(path)
            return false
        ;RAR 的加密 libarchive 解不了，直接交给 UnRAR/WinRAR，避免用 bsdtar 白试一遍密码
        SplitPath(path, , , &ext)
        if StrLower(ext) = "rar"
            return false

        lines := []
        try
            this.RunCmd('"' this.bsdtarExe '" -tvf "' path '"', "CP0", (num, line) => lines.Push(line))
        catch
            return false

        total := 0
        first := ""
        for line in lines
        {
            if !line
                continue
            if RegExMatch(line, "^\S+\s+\S+\s+\S+\s+\S+\s+(\d+)\s+.*?\s+\d{2}:\d{2}\s+(.*)$", &m)
            {
                size := Integer(m[1])
                name := m[2]
                if SubStr(name, -1) = "/"
                    continue
                total += size
                if !first
                    first := name
            }
        }
        if !first
            return false

        pwds := []
        seen := Map()
        addPwd(p)
        {
            if p && !seen.Has(p)
            {
                seen[p] := true
                pwds.Push(p)
            }
        }
        passPwd := ""
        if RegExMatch(pass, '-p"(.*)"', &m)
            passPwd := m[1]
        addPwd(passPwd)
        if ini.lastPass
            addPwd(ini.lastPass)
        for p in this.password
            addPwd(p)
        if !pwds.Length
            return false

        try DirCreate(tmpDir)

        pg := Gui("+AlwaysOnTop", "SmartZip - bsdtar")
        pg.SetFont("s10")
        eng := pg.AddText("w460", "解压引擎：bsdtar / libarchive（" this.bsdtarExe "）")
        txt := pg.AddText("w460", "正在准备测试密码...")
        bar := pg.AddProgress("w460 h20 Range0-100")
        btn := pg.AddButton("w100", "取消")
        cancelled := false
        btn.OnEvent("Click", (*) => cancelled := true)
        pg.Show("w500 h160")

        found := ""
        foundIdx := 0
        for idx, pwd in pwds
        {
            if cancelled
                break
            txt.Value := "正在试第 " idx " / " pwds.Length " 个密码（引擎：bsdtar）"
            bar.Value := Round((idx - 1) / pwds.Length * 100)
            Sleep(30)
            cmd := 'cmd /c ""' this.bsdtarExe '" --passphrase "' pwd '" -xOf "' path '" "' first '" >NUL 2>NUL"'
            code := RunWait(cmd, , "Hide")
            if (code = 0)
            {
                found := pwd
                foundIdx := idx
                break
            }
        }

        if found && !cancelled
        {
            txt.Value := "已命中第 " foundIdx " / " pwds.Length " 个密码（引擎：bsdtar）"
            this.AddStep("bsdtar: 密码 " found "；命中 " foundIdx "/" pwds.Length)
            bar.Value := 100
            Sleep(200)
        }

        if !found || cancelled
        {
            this.AddStep("ERROR: bsdtar 未识别密码")
            try pg.Destroy()
            if !this.failReason
                this.failReason := "bsdtar 无法识别密码"
            return false
        }

        txt.Value := "正在用 bsdtar 解压...（引擎：bsdtar / libarchive）"
        this.AddStep("bsdtar: 解压 -> " tmpDir)
        pid := 0
        try
            Run('"' this.bsdtarExe '" --passphrase "' found '" -xf "' path '" -C "' tmpDir '"', , "Hide", &pid)
        catch
            pid := 0
        if !pid
        {
            try pg.Destroy()
            return false
        }

        while ProcessExist(pid)
        {
            if cancelled
            {
                try ProcessClose(pid)
                break
            }
            size := this.DirSize(tmpDir)
            pct := total ? Min(99, Round(size / total * 100)) : 0
            bar.Value := pct
            Sleep(200)
        }
        if !cancelled
            try ProcessWaitClose(pid, 1800)
        try pg.Destroy()

        if this.DirSize(tmpDir) > 0 && !cancelled
        {
            if found != passPwd
                this.AddPass(found, false)
            this.exitCode := 0
            this.failReason := ""
            return true
        }

        if !this.failReason
            this.failReason := "bsdtar 解压失败"
        return false
    }

    IsGarbledName(name)
    {
        if InStr(name, "�")
            return true
        static markers := ["縺", "繧", "譁", "荳", "繝", "譛", "譌", "隲", "陋", "髫", "銇", "銈", "銉", "锛", "鈥", "Ã", "Â", "â€"]
        for m in markers
            if InStr(name, m)
                return true
        return false
    }

    HasMojibake()
    {
        for out in this.outputs
        {
            if !FileExist(out)
                continue
            SplitPath(out, &name)
            if this.IsGarbledName(name)
                return true
            if DirExist(out)
            {
                loop files out "\*.*", "RDF"
                {
                    if this.IsGarbledName(A_LoopFileName)
                        return true
                }
            }
        }
        return false
    }

    MaybeFixMojibake()
    {
        if this.worker || !this.mojibakeFix
            return false
        if !this.HasMojibake()
            return false
        this.mojibakeSkippedCopy := true

        if !this.mojibakeExe || !FileExist(this.mojibakeExe)
        {
            this.AddFailure("", "检测到解压结果疑似乱码，但未找到日文乱码处理软件：" (this.mojibakeExe ? this.mojibakeExe : "(未设置)"))
            return true
        }

        target := this.outputs.Length ? this.outputs[1] : A_WorkingDir
        if !FileExist(target)
            target := A_WorkingDir

        try
            Run('"' this.mojibakeExe '" "' target '"', A_WorkingDir)
        catch as err
        {
            this.AddFailure("", "调用日文乱码处理软件失败：" err.Message)
            return true
        }

        ToolTip("检测到解压结果文件名可能乱码，已调用日文乱码处理软件；本次自动复制已跳过")
        SetTimer(() => ToolTip(), -5000)
        return true
    }

    SetFail(reason)
    {
        if !this.failReason
            this.failReason := reason
    }

    ExitReason(code)
    {
        switch code
        {
            case 1: return "解压完成但有警告（部分文件可能未解压）"
            case 2: return "解压失败（压缩包损坏、密码错误或磁盘空间不足）"
            case 7: return "解压失败（命令行参数错误）"
            case 8: return "解压失败（内存不足）"
            case 255: return "已取消解压或密码输入"
            default: return "解压失败（7-Zip 退出码 " code "）"
        }
    }

    AddFailure(file, reason)
    {
        this.AddStep("ERROR: " reason)
        if !file && !reason
            return
        for f in this.failures
            if (f.file = file) && (f.reason = reason)
                return
        this.failures.Push({ file: file, reason: reason })
    }

    AddSkip(file, reason)
    {
        for s in this.skips
            if s.file = file
                return
        this.skips.Push({ file: file, reason: reason })
    }

    AddOutput(path)
    {
        if !path || !FileExist(path)
            return

        for out in this.outputs
        {
            if out = path
                return
            if DirExist(out) && InStr(path "\", out "\") = 1
                return
        }

        if DirExist(path)
        {
            kept := []
            for out in this.outputs
                if !(InStr(out "\", path "\") = 1)
                    kept.Push(out)
            this.outputs := kept
        }

        this.outputs.Push(path)
    }

    ShowFailures()
    {
        if !this.failures.Length
            return

        msg := "以下项目未能成功处理：`n`n"
        n := 0
        for f in this.failures
        {
            n++
            if n > 20
            {
                msg .= "……另有 " (this.failures.Length - 20) " 项`n"
                break
            }
            reason := f.reason ? f.reason : "未知原因"
            msg .= n ". " (f.file ? f.file : "(未知文件)") "`n    原因：" reason "`n`n"
        }
        if this.skips.Length
            msg .= "`n另有 " this.skips.Length " 项不是第一卷分卷，已跳过。`n"

        this.MsgBoxCascade(msg, app " - 智能解压", "Icon!")
    }

    ShowSkipsOnly()
    {
        if !this.skips.Length
            return

        msg := "未解压任何文件。`n`n以下项目被跳过（不是第一卷分卷）：`n"
        n := 0
        for s in this.skips
        {
            n++
            if n > 10
            {
                msg .= "`n……另有 " (this.skips.Length - 10) " 项"
                break
            }
            msg .= n ". " s.file "`n"
        }
        msg .= "`n`n如果这不是你想要的，请同时选择第一卷（如 .zip/.z01/.part1.rar）。"
        this.MsgBoxCascade(msg, app " - 智能解压", "Icon!")
    }

    MarkStage(name)
    {
        for s in this.stageList
            if s = name
                return
        this.stageList.Push(name)
    }

    CheckForUpdates(manual := false)
    {
        if !A_IsCompiled
        {
            if manual
                MsgBox("自动更新只对编译版 SmartZip.exe 有效。", app " - 检查更新", "Iconi")
            return
        }
        scriptPath := A_ScriptDir "\Update.ps1"
        if !FileExist(scriptPath)
        {
            if manual
                MsgBox("未找到 Update.ps1，无法检查更新。", app " - 检查更新", "Icon!")
            return
        }
        if UpdateLockActive()
        {
            if manual
                MsgBox("SmartZip 正在更新，请稍候。", app " - 正在更新", "Iconi")
            return
        }

        ps := A_WinDir "\System32\WindowsPowerShell\v1.0\powershell.exe"
        if !FileExist(ps)
            ps := "powershell.exe"
        current := MainVersion
        resultFile := A_Temp "\SmartZip_update_" DllCall("GetCurrentProcessId") ".txt"
        try FileDelete(resultFile)

        cmd := '"' ps '" -NoProfile -ExecutionPolicy Bypass -File "' scriptPath '" -Check -Repo "HeathCHEN/SmartZip" -CurrentVersion "' current '" -ResultFile "' resultFile '"'
        pid := 0
        try Run(cmd, A_ScriptDir, "Hide", &pid)
        catch as err
        {
            if manual
                MsgBox("检查更新失败：`n`n" err.Message, app " - 检查更新", "IconX")
            return
        }
        if pid
        {
            try ProcessWaitClose(pid, 25)
            if ProcessExist(pid)
                try ProcessClose(pid)
        }
        if !FileExist(resultFile)
        {
            if manual
                MsgBox("检查更新失败：没有获取到结果文件。", app " - 检查更新", "IconX")
            return
        }

        status := "", latest := "", url := "", assetName := "", message := ""
        try text := FileRead(resultFile, "UTF-8")
        catch
            text := ""
        try FileDelete(resultFile)
        for line in StrSplit(text, "`n", "`r")
        {
            p := InStr(line, "=")
            if !p
                continue
            key := SubStr(line, 1, p - 1), value := SubStr(line, p + 1)
            if key = "STATUS"
                status := value
            else if key = "VERSION"
                latest := value
            else if key = "URL"
                url := value
            else if key = "NAME"
                assetName := value
            else if key = "MESSAGE"
                message := value
        }

        if status = "latest"
        {
            if manual
                MsgBox("当前已是最新版本：" current, app " - 检查更新", "Iconi")
            return
        }
        if status != "update"
        {
            if manual
                MsgBox("检查更新失败：" (message ? message : "未知错误"), app " - 检查更新", "Icon!")
            return
        }
        if !url
        {
            if manual
                MsgBox("发现新版本 " latest "，但发布页没有可下载的 zip。", app " - 检查更新", "Icon!")
            return
        }

        if !manual && FileExist(UpdateFailedPath())
        {
            failedVer := ""
            try failedVer := Trim(FileRead(UpdateFailedPath(), "UTF-8"))
            if failedVer = latest
                return
        }

        if MsgBox("发现新版本：" latest "`n当前版本：" current "`n`n是否下载并自动安装？`n`n安装完成后会自动重启 SmartZip。", app " - 自动更新", "Icon! YN") = "No"
            return

        upCmd := '"' ps '" -NoProfile -ExecutionPolicy Bypass -File "' scriptPath '" -Url "' url '" -Version "' latest '" -InstallDir "' A_ScriptDir '" -WaitPid ' DllCall("GetCurrentProcessId")
        lockFile := UpdateLockPath()
        try FileDelete(UpdateFailedPath())
        try FileDelete(lockFile)
        try FileAppend("pid=0`nversion=" latest "`n", lockFile, "UTF-8")
        pid := 0
        try Run(upCmd, A_ScriptDir, "", &pid)
        catch as err
        {
            try FileDelete(lockFile)
            MsgBox("启动自动更新失败：`n`n" err.Message, app " - 自动更新", "IconX")
            return
        }
        if pid
        {
            try FileDelete(lockFile)
            try FileAppend("pid=" pid "`nversion=" latest "`n", lockFile, "UTF-8")
        }
        ExitApp(0)
    }

    ;结果通知：用“经过哪些阶段、最后成功/失败”的自然语言概括
    ;同时有多个进程弹同一种提示框时，把新弹出的按已有窗口数量错开位置，避免全部叠在一起
    MsgBoxCascade(text, title, options := "")
    {
        this.cascadeTitle := title
        this.cascadeBefore := WinGetList(title)
        this.cascadeTries := 0
        SetTimer(ObjBindMethod(this, "CascadeMove"), 100)
        res := MsgBox(text, title, options)
        SetTimer(ObjBindMethod(this, "CascadeMove"), 0)
        return res
    }

    CascadeMove()
    {
        this.cascadeTries := this.cascadeTries + 1
        if (this.cascadeTries > 30)
        {
            SetTimer(ObjBindMethod(this, "CascadeMove"), 0)
            return
        }

        title := this.cascadeTitle
        open := WinGetList(title)
        if !open.Length
            return

        target := 0
        for hwnd in open
        {
            seen := false
            for old in this.cascadeBefore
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

        SetTimer(ObjBindMethod(this, "CascadeMove"), 0)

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

    ShowResultNotify()
    {
        success := this.successCount
        failed := this.failures.Length
        skipped := this.skips.Length

        status := "成功"
        if this.wasCancelled || this.copyWasCancelled
            status := "已取消"
        else if failed && success
            status := "部分成功"
        else if failed
            status := "失败"
        else if skipped && !success
            status := "已跳过"

        msg := "最终结果：" status "`n"

        stageText := ""
        if this.stageList.Length
        {
            stageText := "经过"
            for i, s in this.stageList
                stageText .= (i > 1 ? "、" : "") s
            stageText .= "后，"
        }

        resultText := ""
        if this.copyFailed
            resultText := "复制文件到指定位置失败"
        else if this.copyWasCancelled
            resultText := "复制文件到指定位置已取消"
        else if this.copySucceeded
        {
            resultText := "复制文件到指定位置成功"
            if failed
                resultText .= "，但另有 " failed " 项处理失败"
        }
        else if this.copyWasSkipped
            resultText := "复制到指定文件夹已跳过（结果中仍有压缩包）"
        else if this.wasCancelled
            resultText := "处理已取消"
        else if failed && success
            resultText := "处理部分成功"
        else if failed
            resultText := "处理失败"
        else if skipped && !success
            resultText := "处理已跳过"
        else if this.copyTo && this.mojibakeSkippedCopy
            resultText := "处理成功，但复制未执行（检测到乱码，已调用日文乱码处理软件）"
        else if this.copyTo
            resultText := "处理成功，但复制未执行"
        else
            resultText := "处理成功"

        msg .= stageText resultText "。`n"

        ;最初处理的是哪个压缩包
        inputCount := this.HasOwnProp("arr") ? this.arr.Length : 0
        if inputCount
        {
            msg .= "`n原始文件：`n"
            n := 0
            for f in this.arr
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

        ;最终产物，以及复制后去了哪里
        outputs := []
        for out in this.outputs
            if FileExist(out) || this.deletedAfterCopy.Has(out)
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
                    msg .= "……另有 " (outputs.Length - 10) " 项，见日志页`n"
                    break
                }
                msg .= "  " out
                if this.deletedAfterCopy.Has(out)
                    msg .= "（" this.deletedAfterCopy[out] "，已删除）"
                else if DirExist(out)
                    msg .= "（文件夹）"
                else
                    msg .= "（" this.FormatSize(FileGetSize(out)) "）"
                if this.copiedTo.Has(out)
                    msg .= "`n   已复制到：" this.copiedTo[out]
                else if this.copySkipped.Has(out)
                    msg .= "`n   未复制：结果仍是压缩包"
                else if this.copyWasCancelled
                    msg .= "`n   未复制：复制已取消"
                else if this.copyTo && !this.copySucceeded && !this.copyWasSkipped
                    msg .= "`n   未复制"
                msg .= "`n"
            }
        }
        else
            msg .= "`n最终产物：无（未解出文件或已被删除）`n"

        msg .= "`n成功 " success " 项 / 失败 " failed " 项 / 跳过 " skipped " 项`n"
        if this.copyWasCancelled && this.copyCleanupText
            msg .= this.copyCleanupText "`n"
        if this.copyWasSkipped && (this.copySucceeded || this.copyFailed || this.copyWasCancelled)
            msg .= "备注：部分结果因仍含压缩包未复制`n"

        if failed
        {
            msg .= "`n失败原因：`n"
            n := 0
            for f in this.failures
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
            for s in this.skips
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

        msg .= "`n详细步骤见“日志”页。"
        this.MsgBoxCascade(msg, app " - 解压结果通知", failed || this.wasCancelled ? "Icon!" : "Iconi")
    }

    ;找出仍然残留的压缩包结果（目录会递归检查），用于复制前确认
    CollectArchiveOutputs(items)
    {
        found := []
        for src in items
        {
            if DirExist(src)
            {
                try
                {
                    loop files src "\*.*", "RF"
                    {
                        SplitPath(A_LoopFileFullPath, , , &ext)
                        if this.IsArchiveExt(ext) && this.IsArchiveFile(A_LoopFileFullPath)
                            found.Push(A_LoopFileFullPath)
                    }
                }
            }
            else
            {
                SplitPath(src, , , &ext)
                if this.IsArchiveExt(ext) && this.IsArchiveFile(src)
                    found.Push(src)
            }
        }
        return found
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

    ;用户选择不复制压缩包时，标记“本身就是压缩包”或“目录里含压缩包”的结果项
    MarkArchiveSourcesSkipped(items, archives)
    {
        archiveSet := Map()
        for a in archives
            archiveSet[a] := true
        for src in items
        {
            if DirExist(src)
            {
                prefix := RTrim(src, "\") "\"
                for a in archives
                {
                    if InStr(a, prefix) = 1
                    {
                        this.copySkipped[src] := true
                        break
                    }
                }
            }
            else if archiveSet.Has(src)
                this.copySkipped[src] := true
        }
    }

    CopyOutputs()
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

        ; 只有顶层结果全都像压缩包，或只有一个顶层结果且它是压缩包时，才确认
        archiveLike := this.ArchiveLikeOutputs(pending)
        needsConfirm := archiveLike.Length && (archiveLike.Length = pending.Length || pending.Length = 1)
        if needsConfirm
        {
            if this.archiveCopyDecision = ""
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
        for src in pending
        {
            if DirExist(src)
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

        this.copyCancelled := false
        ui := this.CopyGuiShow(destRoot, totalFiles, totalBytes)
        startTick := A_TickCount
        stat := { files: 0, bytes: 0, lastTick: 0 }
        failCount := 0
        cancelled := false
        startedDests := Map()	;本次写入过的顶层目标，取消时整棵删除，避免目标端留下半套结果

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
                dest := this.PathDupl(destRoot sep name, DirExist(src))
                okCopy := false
                try
                {
                    if DirExist(src)
                    {
                        base := RTrim(src, "\")
                        DirCreate(dest)
                        startedDests[dest] := true
                        loop files, base "\*.*", "RDF"
                        {
                            if this.copyCancelled
                                break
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
                        SplitPath(dest, , &tDir)
                        if !DirExist(tDir)
                            DirCreate(tDir)
                        startedDests[dest] := true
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
                    try
                        ui.cur.Value := "正在清理已复制到目的地的文件…"
                    try
                        ui.bar.Value := 0
                    this.CleanupCopiedDests(startedDests, destRootCreated ? destRoot : "", ui)
                }
            }
        }
        finally
        {
            try ui.gui.Destroy()
        }

        elapsed := Round((A_TickCount - startTick) / 1000, 1)
        if cancelled
        {
            ;取消的日志和目的地清理已在上面的 try 里完成
        }
        else if failCount
        {
            this.copyFailed := true
            this.AddStep("复制结束: " stat.files " 个文件 / " this.SizeText(stat.bytes) "，失败 " failCount " 项，用时 " elapsed " 秒")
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

        ;复制成功后按设置删除解压产物；源压缩包不动
        if this.delAfterCopy && !cancelled && !failCount && !this.copyWasSkipped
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
                    this.deletedAfterCopy[src] := info
            }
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

        try DllCall("Shell32\SHChangeNotify", "Int", 0x00001000, "UInt", 0x0005, "Str", dir, "Ptr", 0)	;SHCNE_UPDATEDIR + SHCNF_PATHW
        SplitPath(dir, , &parent)
        if parent
            try DllCall("Shell32\SHChangeNotify", "Int", 0x00001000, "UInt", 0x0005, "Str", parent, "Ptr", 0)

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
        g := Gui("+AlwaysOnTop -MinimizeBox", "SmartZip - 正在复制")
        g.SetFont("s10")
        g.AddText("w460", "复制到：" dest)
        info := g.AddText("w460", totalFiles " 个文件 / " this.SizeText(totalBytes))
        cur := g.AddText("w460", "正在准备…")
        bar := g.AddProgress("w460 h16 Range0-100")
        g.AddButton("w100", "取消").OnEvent("Click", (*) => this.copyCancelled := true)
        g.OnEvent("Close", (*) => this.copyCancelled := true)
        g.Show("w500 h170 Center NoActivate")
        return { gui: g, info: info, cur: cur, bar: bar }
    }

    CopyGuiUpdate(ui, files, totalFiles, bytes, totalBytes, name)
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
        ui.cur.Value := "正在复制：" (StrLen(name) > 56 ? "…" SubStr(name, -55) : name)
        Sleep(1)
    }

    WriteResult()
    {
        if !this.resultPath
            return

        try
        {
            out := FileOpen(this.resultPath, "w", "UTF-8")
        }
        catch
        {
            return
        }
        if !out
            return

        hasProblem := this.failures.Length || ((this.successCount = 0) && (this.skips.Length = 0))
        out.WriteLine("RESULT=" (hasProblem ? "fail" : "ok"))
        out.WriteLine("SUCCESS=" this.successCount)

        for f in this.failures
            out.WriteLine("FAIL=" f.file "|" f.reason)
        for s in this.skips
            out.WriteLine("SKIP=" s.file "|" s.reason)
        for o in this.outputs
            out.WriteLine("OUTPUT=" o)

        stages := ""
        for s in this.stageList
            stages .= (stages ? "|" : "") s
        out.WriteLine("STAGES=" stages)

        seen := Map()
        for p in this.usedPasses
        {
            if !seen.Has(p)
            {
                seen[p] := true
                out.WriteLine("PASS=" p)
            }
        }

        out.Close()
    }

    ;多选时不再由一个父进程汇总，而是每个压缩包一个独立进程
    SpawnIndependent()
    {
        if !this.settingsLoaded
            this.LoadUnzipSettings()

        this.multiSpawned := true
        jobs := []
        for i, file in this.arr
        {
            if this.partSkip && !this.IsPart(file)
                continue
            jobs.Push({ file: file, pid: 0 })
        }
        if !jobs.Length
            return

        maxParallel := this.parallel > 0 ? Min(this.parallel, jobs.Length) : jobs.Length
        next := 1
        active := 0
        exe := A_IsCompiled ? '"' A_ScriptFullPath '"' : '"' A_AhkPath '" "' A_ScriptFullPath '"'
        workDir := this.defaultDir ? this.defaultDir : A_ScriptDir

        while (next <= jobs.Length || active > 0)
        {
            while (active < maxParallel && next <= jobs.Length)
            {
                job := jobs[next]
                cmd := exe ' x "' job.file '"'
                try
                {
                    pid := 0
                    Run(cmd, workDir, , &pid)
                    if pid
                    {
                        job.pid := pid
                        active++
                    }
                }
                catch
                {
                }
                next++
            }

            for job in jobs
            {
                if job.pid && !ProcessExist(job.pid)
                {
                    job.pid := 0
                    active--
                }
            }

            Sleep(100)
        }
    }

    UnzipParallel()
    {
        if this.worker
            return
        if !this.settingsLoaded
            this.LoadUnzipSettings()

        resultDir := A_Temp "\SmartZip_" DllCall("GetCurrentProcessId") "_" A_TickCount
        try
        {
            DirCreate(resultDir)
        }
        catch as err
        {
            MsgBox("无法创建临时文件夹：`n`n" resultDir "`n`n" err.Message, app " - 智能解压", "IconX")
            return
        }

        jobs := []
        for i, file in this.arr
        {
            if this.partSkip && !this.IsPart(file)
            {
                this.AddSkip(file, "不是第一卷分卷，已跳过")
                continue
            }
            jobs.Push({ file: file, pid: 0, result: resultDir "\" (jobs.Length + 1) ".txt", state: "等待", res: 0 })
        }

        if !jobs.Length
        {
            try
                DirDelete(resultDir, 1)
            if this.skips.Length && !this.resultNotify
                this.ShowSkipsOnly()
            return
        }

        maxParallel := this.parallel > 0 ? Min(this.parallel, jobs.Length) : jobs.Length
        next := 1
        active := 0
        completed := 0
        cancelled := false

        while (next <= jobs.Length || active > 0)
        {
            while (active < maxParallel && next <= jobs.Length)
            {
                job := jobs[next]
                pid := this.RunWorker(job.file, job.result)
                if pid
                {
                    job.pid := pid
                    job.state := "解压中"
                    active++
                }
                else
                {
                    this.AddFailure(job.file, "无法启动后台解压进程")
                    job.state := "失败"
                    completed++
                }
                next++
            }

            for job in jobs
            {
                if job.pid && !ProcessExist(job.pid)
                {
                    job.pid := 0
                    active--
                    completed++
                    res := this.ReadWorkerResult(job.result, job.file)
                    job.res := res
                    job.state := res.ok ? "完成" : "失败"

                    for f in res.fails
                        this.AddFailure(f.file, f.reason)
                    for s in res.skips
                        this.AddSkip(s.file, s.reason)
                    for o in res.outputs
                        this.AddOutput(o)
                    this.successCount += res.success
                    if this.copyTo
                        this.CopyOutputs()

                    if !res.ok && !res.fails.Length
                        this.AddFailure(job.file, "后台解压进程返回失败，但未提供原因")
                    else if res.ok && (res.success = 0) && !res.skips.Length && !res.fails.Length
                        this.AddFailure(job.file, "解压进程结束，但没有得到任何文件")
                }
            }

            ToolTip("智能解压（并行 " maxParallel "）：完成 " completed "/" jobs.Length "`n按 Esc 取消")

            if GetKeyState("Escape", "P")
            {
                cancelled := true
                break
            }
            Sleep(100)
        }

        if cancelled
        {
            for job in jobs
                if job.pid
                    try ProcessClose(job.pid)
            Sleep(300)
            ToolTip()
            try
                DirDelete(resultDir, 1)
            if this.resultNotify
                this.wasCancelled := true
            else
                MsgBox("已取消智能解压", app " - 智能解压", "Icon!")
            return
        }

        ToolTip()

        for job in jobs
        {
            if !job.res
                continue
            for p in job.res.passes
                this.AddPass(p)
            for s in job.res.stages
                this.MarkStage(s)
        }

        this.MaintainPasswords()
        if !this.MaybeFixMojibake()
            this.CopyOutputs()
        try
            DirDelete(resultDir, 1)

        if !this.resultNotify
        {
            if this.failures.Length
                this.ShowFailures()
            else if this.skips.Length && !this.successCount
                this.ShowSkipsOnly()
        }
    }

    RunWorker(file, resultPath)
    {
        if A_IsCompiled
            exe := '"' A_ScriptFullPath '"'
        else
            exe := '"' A_AhkPath '" "' A_ScriptFullPath '"'

        dirArg := this.defaultDir
        if SubStr(dirArg, -1) = "\"
            dirArg .= "\"

        cmd := exe ' --sz-worker --sz-result="' resultPath '" --sz-default-dir="' dirArg '" x "' file '"'
        try
        {
            Run(cmd, this.defaultDir, , &pid)
            return pid
        }
        catch
        {
            return 0
        }
    }

    ReadWorkerResult(path, file)
    {
        res := { ok: false, fails: [], skips: [], outputs: [], passes: [], success: 0, stages: [] }

        loop 10
        {
            if FileExist(path)
                break
            Sleep(50)
        }

        if !FileExist(path)
        {
            res.fails.Push({ file: file, reason: "后台解压进程未返回结果（可能已异常退出）" })
            return res
        }

        try
        {
            text := FileRead(path, "UTF-8")
        }
        catch
        {
            res.fails.Push({ file: file, reason: "无法读取后台解压进程的结果" })
            return res
        }

        for line in StrSplit(text, "`n", "`r")
        {
            if !line
                continue

            if SubStr(line, 1, 7) = "RESULT="
                res.ok := SubStr(line, 8) = "ok"
            else if SubStr(line, 1, 5) = "FAIL="
            {
                v := SubStr(line, 6)
                p := InStr(v, "|")
                if p
                    res.fails.Push({ file: SubStr(v, 1, p - 1), reason: SubStr(v, p + 1) })
                else
                    res.fails.Push({ file: file, reason: v })
            }
            else if SubStr(line, 1, 5) = "SKIP="
            {
                v := SubStr(line, 6)
                p := InStr(v, "|")
                if p
                    res.skips.Push({ file: SubStr(v, 1, p - 1), reason: SubStr(v, p + 1) })
                else
                    res.skips.Push({ file: file, reason: v })
            }
            else if SubStr(line, 1, 7) = "OUTPUT="
                res.outputs.Push(SubStr(line, 8))
            else if SubStr(line, 1, 5) = "PASS="
                res.passes.Push(SubStr(line, 6))
            else if SubStr(line, 1, 7) = "STAGES="
            {
                for s in StrSplit(SubStr(line, 8), "|")
                    if s
                        res.stages.Push(s)
            }
            else if SubStr(line, 1, 8) = "SUCCESS="
                res.success := Integer(SubStr(line, 9) || 0)
        }

        return res
    }

    OpenZip()
    {
        SplitPath(this.arr[1], , &dir, &ext, &nameNoExt)

        if !this.muilt
        {
            extForOpen := Map()
            ini.ReadLoop("extForOpen", extForOpen, true)

            path := ' "' this.arr[1] '" '

            If DirExist(this.arr[1])
                this.error := true
            else if (this.IsArchive(ext) || extForOpen.Has(ext))
                this.error := false
            else
            {
                if this.logLevel
                    this.log .= '`n#####`n' this.arr[1] '`n'
                this.CheckCMD("openZip", this.7z ' l ' path)
            }

            if !this.error
            {
                Run(this.7zFM path, , , &pid)
                this.Loging("打开 <--> " path, A_LineNumber)
            }
        }

        if this.muilt || this.error
        {
            args := ini.openAdd
            path := ""
            for i in this.arr
                path .= ' "' i '" '
            zipName := this.muilt ? StrReplace(RegExReplace(A_WorkingDir, ".+\\"), ":") : DirExist(this.arr[1]) ? RegExReplace(this.arr[1], ".+\\") : nameNoExt
            ext := RegExReplace(args, '(.+?)".*', "$1")
            this.Run7z(, 'a', this.AUO(zipName, ext), args path, , , A_LineNumber)
        }
    }

    CreateZip()
    {
        SplitPath(this.arr[1], , , , &nameNoExt)

        count := 0
        for i in this.arr
            if DirExist(i)
                count++
        hideBool := IsHide()

        args := ini.add
        ext := RegExReplace(args, '(.+?)".*', "$1")

        if count = this.arr.Length	;全是文件夹,单独添加
        {
            for i in this.arr
            {
                hideBool := IsHide(i)
                if count > 1 && !hideBool && !this.guiShow
                    this.Gui
                zipName := this.AUO(RegExReplace(i, ".*\\"), ext)
                this.temp := zipName ext
                this.index := A_Index
                this.Run7z(hideBool, 'a', zipName, args ' "' i '\*"', hideBool || count > 1, , A_LineNumber)

            }
            return

        } else if this.arr.Length = 1	;单个文件
            this.Run7z(hideBool, 'a', this.AUO(nameNoExt, ext), args ' "' this.arr[1] '"', hideBool, , A_LineNumber)
        else	;文件文件夹混合
        {
            for i in this.arr
                path .= ' "' i '" '
            this.Run7z(hideBool, 'a', this.AUO(RegExReplace(A_WorkingDir, ".+\\"), ext), args path, hideBool, , A_LineNumber)
        }

        IsHide(dir := "")
        {
            countSzie := 0
            if dir
            {
                loop files dir "\*.*", "RDF"
                    if (countSzie += A_LoopFileSizeMB) > this.hideRunSize
                        return false
                return true
            }

            for i in this.arr
            {
                if DirExist(i)
                {
                    loop files i "\*.*", "RDF"
                        if (countSzie += A_LoopFileSizeMB) > this.hideRunSize
                            return false
                } else
                    countSzie += FileGetSize(i, "M")
                if countSzie > this.hideRunSize
                    return false
            }
            return true
        }
    }

    Gui()
    {
        this.guiShow := true
        DetectHiddenWindows(1)

        g := Gui("+LastFound")
        DllCall("RegisterShellHookWindow", "UInt", WinExist())
        msgNum := DllCall("RegisterWindowMessage", "Str", "SHELLHOOK")
        OnMessage(msgNum, ShellMessage)

        g.SetFont(, "Segoe UI")
        g.BackColor := "FFFFFF"

        已用时间1 := g.Add("text", "w100"), 已用时间2 := leftVaule()
        总大小1 := rightTitle(), 总大小2 := rightVaule()

        剩余时间1 := leftTitle(), 剩余时间2 := leftVaule()
        速度1 := rightTitle(), 速度2 := rightVaule()

        文件1 := leftTitle(), 文件2 := leftVaule()
        已处理1 := rightTitle(), 已处理2 := rightVaule()

        leftTitle(), 文件3 := leftVaule()
        压缩后大小1 := rightTitle(), 压缩后大小2 := rightVaule()

        总进度1 := leftTitle(), 总进度2 := leftVaule()
        压缩率1 := rightTitle(), 压缩率2 := rightVaule()

        g.Add("text", "h1 w1")

        处理1 := g.Add("text", "xs w500")
        if this.to = "x"
            处理2 := g.Add("text", "w500")
        处理3 := g.Add("text", "w500")
        进度 := g.Add("Progress", "w500 h20")

        leftTitle() => g.Add("text", "xs w100")
        leftVaule() => g.Add("text", "yp w100 x120 Right")
        rightTitle() => g.Add("text", "yp w100 x300")
        rightVaule() => g.Add("text", "yp w100 x420 Right")

        g.Add("text")

        g.AddButton("w100 x10", "显示原始界面").OnEvent("Click", ButtonShowHide)
        暂停 := g.AddButton("x300 w100 yp")
        暂停.OnEvent("Click", ButtonPause)
        取消 := g.AddButton("w100 yp")
        取消.OnEvent("Click", ButtonCance)

        g.OnEvent("Close", Close)
        g.OnEvent("Escape", Close)

        sub() => "ahk_pid " this.pid
        g.Show("AutoSize")

        Close(*)
        {
            if ProcessExist(this.pid)
                ProcessClose(this.pid), ProcessWaitClose(this.pid)
            if this.HasOwnProp("temp")
                this.RecycleItem(this.temp, A_LineNumber, true)
            if !this.setShow
                ExitApp(255)
            OnMessage(msgNum, ShellMessage, 0), g.Destroy()
        }

        ButtonShowHide(GuiCtrlObj, *)
        {
            DetectHiddenWindows(0)
            if !ProcessExist(this.pid)
                return

            if WinExist(sub())
                WinHide(sub()), GuiCtrlObj.Text := "显示原始界面"
            else
                WinShow(sub()), WinActivate(sub()), GuiCtrlObj.Text := "隐藏原始界面"
        }

        ButtonPause(GuiCtrlObj, Info)
        {
            DetectHiddenWindows(1)
            if !WinExist(sub())
                return

            textSave := GuiCtrlObj.Text
            ControlClick("Button2", sub())
            ShellMessage
            while WinExist(sub()) && GuiCtrlObj.Text = textSave
                ControlClick("Button2", sub()), Sleep(500), ShellMessage()
        }

        ButtonCance(GuiCtrlObj, Info)
        {
            DetectHiddenWindows(1)
            if !WinExist(sub())
                return
            ControlClick("Button3", sub())
            ShellMessage
            while WinExist(sub()) && !InStr(WinGetText(sub()), "否(&N)")
                ControlClick("Button3", sub()), Sleep(500)

            WinWaitActive(sub())
            WinWaitClose
            num := 0
            loop 5
                if !WinExist(sub())
                    num++

            if num = 5
                Close
        }

        DetectError()
        {
            DetectHiddenWindows(0)
            if WinExist(sub())
                return
            else
                WinShow(sub())
        }

        ShellMessage(wParam := 6, *)
        {
            ListLines(0)
            DetectHiddenWindows(1)
            static timeSave := A_TickCount

            if !this.isRunning
                Close()

            if A_TickCount - timeSave < 50 || wParam != 6 || !WinExist(sub())
                return

            IsChanged(总进度1, "总进度:")
            , IsChanged(总进度2, this.index "\" this.arr.Length)
            try
            {
                if g.Title != WinGetTitle(sub())
                    g.Title := WinGetTitle(sub())

                arr := StrSplit(WinGetText(sub()), "`n")
                for i in arr
                {
                    if InStr(i, "您真的要取消吗")
                        return
                    arr[A_Index] := SubStr(i, 1, -1)
                }

                IsChanged(进度, RegExReplace(g.Title, "(.+ )?(\d+)%.+", "$2"))
                , IsChanged(暂停, arr[2], 1)
                , IsChanged(取消, arr[3], 1)

                , IsChanged(已用时间1, arr[4])
                , IsChanged(剩余时间1, arr[5])
                , IsChanged(文件1, arr[6])

                ; IsChanged(发生错误, arr[7])

                IsChanged(总大小1, arr[8])
                , IsChanged(速度1, arr[9])
                , IsChanged(已处理1, arr[10])
                , IsChanged(压缩后大小1, arr[11])
                , IsChanged(压缩率1, arr[12])

                , IsChanged(已用时间2, arr[13])
                , IsChanged(剩余时间2, arr[14])
                , IsChanged(文件2, arr[15])

                index := 16

                if this.to = "a"
                    IsChanged(文件3, arr[index++ ])

                if IsNumber(arr[index++ ])	;发生错误
                    DetectError()	; IsChanged(发生错误2, arr[index -1])
                else
                    index--

                IsChanged(总大小2, arr[index++ ])	;16
                , IsChanged(速度2, arr[index++ ])	;17
                , IsChanged(已处理2, arr[index++ ])	;18
                , IsChanged(压缩后大小2, arr[index++ ])	;19
                , IsChanged(压缩率2, arr[index++ ])	;20

                , IsChanged(处理1, arr[index++ ])	;21

                index++
                if this.to = "x"
                    IsChanged(处理2, arr[index - 1])	;22

                IsChanged(处理3, arr[index])	;23
            }
            timeSave := A_TickCount
            ListLines(1)
            IsChanged(obj, value, text := 0)
            {
                if !text
                {
                    if obj.Value != value
                        obj.Value := value
                } else if obj.Text != value
                    obj.Text := value
            }
        }
    }

    Run7z(is7z := false, xa := "x", path := "", args := "", hide := false, log := true, linenum := "")
    {
        this.pid := ""
        this.cmdHide := false
        if !is7z
            SetTimer(WinGetPID, 10)
        else if !this.guiShow
            this.cmdHide := true
        ;解压引擎直接写进 7zG 窗口标题，不再单独弹一个悬浮提示
        if !is7z
            SetTimer(EngineTitle, 10)
        try
            this.exitCode := RunWait((is7z ? this.7z : this.7zG) ' ' xa ' "' path args, , hide ? "hide" : "")
        finally
        {
            if !is7z
                SetTimer(EngineTitle, 0)
        }

        SetTimer(WinGetPID, 0)
        if log
            this.Loging('[' this.exitCode '] ' (xa = 'x' ? "解压" : "压缩") " <--> " path, linenum)

        WinGetPID()
        {
            DetectHiddenWindows(1)
            static winmgmts := ComObjGet("winmgmts:")

            WinWait("ahk_exe 7zG.exe", , 3)
            winmgmts.ExecQuery('Select * from Win32_Process where Name="7zG.exe" and CommandLine like "%' StrReplace(path, "\", "\\") '%"')._NewEnum()(&proc)
            if (this.pid := IsSet(proc) ? proc.ProcessID : "")
            {
                if this.to = "x" && this.excludeArgs
                {

                    while (!GetSize())
                    {
                        if A_TickCount - this.now > 1000
                            break
                    }
                    if RegExMatch(GetSize(), "(.+) MB$", &size)
                        this.currentSize := size[1] * 1024 * 1024
                }
                SetTimer(WinGetPID, 0)
            }

            GetSize()
            {
                size := ""
                try
                    size := ControlGetText("Static15", "ahk_pid " this.pid)
                return size
            }
        }

        EngineTitle()
        {
            if !this.pid
                return
            DetectHiddenWindows(1)
            try
            {
                if !(hwnd := WinExist("ahk_pid " this.pid))
                    return
                suffix := " · 7-Zip（7zG）"
                title := WinGetTitle(hwnd)
                if !InStr(title, suffix)
                    WinSetTitle(title suffix, hwnd)
            }
        }
    }

    RecycleItem(souce, lineNum, delete := false)
    {
        try
        {
            if delete
                DirExist(souce) ? DirDelete(souce, 1) : FileDelete(souce)
            else
                FileRecycle(souce)
            this.Loging(souce, lineNum, 1)
        }
    }

    MoveItem(souce, dest, isdir, lineNum)
    {
        try
        {
            oPath := this.PathDupl(dest, isdir)
            if isdir
                RunWait('robocopy "' souce '" "' oPath '" /E /MOVE /R:1 /W:1 /NFL /NDL /NJH /NJS', , "Hide")
            else
                FileMove(souce, oPath, 1)
            this.Loging(souce " <--> " oPath, lineNum, 2)
            return oPath
        } catch
            return souce
    }

    AUO(name, ext) => StrReplace(this.PathDupl(A_WorkingDir "\" name ext, 0), ext)

    PathDupl(path, isdir := 0)
    {
        if FileExist(path)	;目标文件重复
        {
            SplitPath(path, , &dir, &ext, &nameNoExt)

            if isdir && ext	;文件夹包含.被识别为文件  示例 " D:\1.2"
                nameNoExt := RegExReplace(path, ".*\\")

            ext := (isdir || !ext) ? "" : "." ext	;目标为文件夹 或 目标为文件但无 ext 时 ext 为空
            while FileExist(path)
                path := dir '\' nameNoExt '_' A_Index ext
        }

        return path
    }

    IsArchive(ext)
    {
        ext := StrLower(ext)

        if !ext
            return true

        for k, v in this.renameExtMap
            if (StrLower(k) = ext) && this.IsArchiveExt(v)
                return true

        if this.ext.Has("zip")
            return true

        for i, n in this.ext
            if InStr(n, ext)
                return true

        for i in this.extExp
            if ext ~= "i)" i
                return true

        return false
    }

    ;https://www.autohotkey.com/boards/viewtopic.php?t=93944
    RunCmd(CmdLine, Codepage := "CP0", fn := "") {
        DllCall("CreatePipe", "PtrP", &hPipeR := 0, "PtrP", &hPipeW := 0, "Ptr", 0, "Int", 0)
        , DllCall("SetHandleInformation", "Ptr", hPipeW, "Int", 1, "Int", 1)
        , DllCall("SetNamedPipeHandleState", "Ptr", hPipeR, "UIntP", &PIPE_NOWAIT := 1, "Ptr", 0, "Ptr", 0)

        , P8 := (A_PtrSize = 8)
        , SI := Buffer(P8 ? 104 : 68, 0)	; STARTUPINFO structure
        , NumPut("UInt", P8 ? 104 : 68, SI)	; size of STARTUPINFO
        , NumPut("UInt", STARTF_USESTDHANDLES := 0x100, SI, P8 ? 60 : 44)	; dwFlags
        , NumPut("Ptr", hPipeW, SI, P8 ? 88 : 60)	; hStdOutput
        , NumPut("Ptr", hPipeW, SI, P8 ? 96 : 64)	; hStdError
        , PI := Buffer(P8 ? 24 : 16)	; PROCESS_INFORMATION structure

        If !DllCall("CreateProcess", "Ptr", 0, "Str", CmdLine, "Ptr", 0, "Int", 0, "Int", True, "Int", 0x08000000 | DllCall("GetPriorityClass", "Ptr", -1, "UInt"), "Int", 0
            , "Ptr", 0, "Ptr", SI.ptr, "Ptr", PI.ptr)
            Return Format("{1:}", "", -1, DllCall("CloseHandle", "Ptr", hPipeW), DllCall("CloseHandle", "Ptr", hPipeR))

        DllCall("CloseHandle", "Ptr", hPipeW)
        , this.CMDPID := NumGet(PI, P8 ? 16 : 8, "UInt")
        , File := FileOpen(hPipeR, "h", Codepage)
        , LineNum := 1, sOutput := ""

        While (this.CMDPID + DllCall("Sleep", "Int", 0)) && DllCall("PeekNamedPipe", "Ptr", hPipeR, "Ptr", 0, "Int", 0, "Ptr", 0, "Ptr", 0, "Ptr", 0)
            While this.CMDPID && !File.AtEOF
                Line := File.ReadLine(), sOutput .= fn ? Fn.Call(LineNum++ , Line) : this.CheckCMD(LineNum++ , Line)

        this.CMDPID := 0
        , hProcess := NumGet(PI, 0, "Ptr")
        , hThread := NumGet(PI, A_PtrSize, "Ptr")

        , DllCall("CloseHandle", "Ptr", hProcess)
        , DllCall("CloseHandle", "Ptr", hThread)
        , DllCall("CloseHandle", "Ptr", hPipeR)

        Return sOutput
    }

    CheckCMD(what := "unZip", line := "")
    {
        static check, checkSave := "", whatSave := what, cmdArgs

        if Type(what) = "String"
        {
            if !checkSave
            {
                ; checkSave := { error: Map(), errorExp: Map(), errorrContinueExp: Map(), success: Map(), successExp: Map() }
                checkSave := { error: Map(), errorExp: Map(), success: Map(), successExp: Map() }
                ini.ReadLoop(what "CheckError", checkSave.error, , true)
                ini.ReadLoop(what "CheckErrorExp", checkSave.errorExp, , true)
                ; ini.ReadLoop(what "CheckErrorContinueExp", checkSave.errorrContinueExp, , true)
                ini.ReadLoop(what "CheckSuccess", checkSave.success, , true)
                ini.ReadLoop(what "CheckSuccessExp", checkSave.successExp, , true)
            }
            check := {}
            for i in checkSave.OwnProps()
                check.%i% := checkSave.%i%.Clone()

            this.isCmdReturn := false
            this.error := true
            cmdArgs := line
            if this.cmdLog
                this.testLog .= '`n#####`n' cmdArgs '`n'

            this.RunCmd(cmdArgs)

        } else if line
        {
            if this.isCmdReturn
                return

            if this.cmdLog
                this.testLog .= "[" what "] " line '`n'

            if what = "unZip"
            {
                if InStr(line, "Cannot open the file as archive") || InStr(line, "Unexpected end of archive")
                    this.SetFail("无法读取压缩包（不是压缩包、格式不支持或文件已损坏）")
                else if InStr(line, "Wrong password?")
                    this.SetFail("密码错误或压缩包已加密")
                else if InStr(line, "Data Error") || InStr(line, "CRC Failed")
                    this.SetFail("压缩包数据损坏（CRC 校验失败）")
                if InStr(line, "ERROR")
                    this.lastErrorLine := Trim(line)
            }

            ; for i in check.errorrContinueExp
            ;     if line ~= i && --check.errorrContinueExp[i] < 1
            ;         return (this.continue := true, LogAndReturn(1, A_LineNumber))

            for i in check.error
                if InStr(line, i) && --check.error[i] < 1
                    return LogAndReturn(2, A_LineNumber)

            for i in check.errorExp
                if line ~= i && --check.errorExp[i] < 1
                    return LogAndReturn(3, A_LineNumber)

            for i in check.success
                if InStr(line, i) && --check.success[i] < 1
                    return LogAndReturn(4, A_LineNumber)

            for i in check.successExp
                if line ~= i && --check.successExp[i] < 1
                    return LogAndReturn(5, A_LineNumber)

            if whatSave = "unZip" && (line ~= "^ +[1-9]+%") && !(line ~= "^ +[1-9]+%.+Open$" || line ~= "^ +[1-9]+%$")
                return LogAndReturn(6, A_LineNumber)

            LogAndReturn(num, lineNum)
            {
                this.isCmdReturn := true
                ProcessClose(this.CMDPID), ProcessWaitClose(this.CMDPID)
                this.CMDPID := 0
                if num < 4
                    this.error := 1
                else
                    this.error := 0
                this.Loging(cmdArgs "`n[" what '] ' line, lineNum, this.error ? 3 : 4)
            }
        }
    }

    ; ===== 日志系统 =====
    EnsureLogState()
    {
        if !this.HasOwnProp("logs")
            this.logs := []
        if !this.HasOwnProp("logMax")
            this.logMax := 100
        if !this.HasOwnProp("currentLog")
            this.currentLog := ""
        if !this.HasOwnProp("logList")
            this.logList := ""
        if !this.HasOwnProp("logDetail")
            this.logDetail := ""
        if !this.HasOwnProp("logDetailGroup")
            this.logDetailGroup := ""
        if !this.HasOwnProp("logDetailShown")
            this.logDetailShown := false
        if !this.HasOwnProp("logSearch")
            this.logSearch := ""
        if !this.HasOwnProp("logView")
            this.logView := []
        if !this.HasOwnProp("logSel")
            this.logSel := ""
        if !this.HasOwnProp("logStamp")
            this.logStamp := ""
        if !this.HasOwnProp("liveStamp")
            this.liveStamp := ""
    }

    AddLog(entry)
    {
        this.EnsureLogState()
        if !entry || !entry.file
            return
        e := this.NewLogEntry(entry.time, entry.file, entry.result, entry.files, entry.size, entry.steps ? entry.steps.Clone() : [])
        this.logs.Push(e)
        trimmed := false
        while this.logs.Length > this.logMax
            this.logs.RemoveAt(1), trimmed := true
        this.RenderLog()
        if trimmed
            this.SaveLog()          ; 超限才整份重写
        else
            this.AppendLog(e)
        this.logStamp := this.GetLogFileStamp()
    }

    ; 追加一条：并行解压时多个进程同时写，追加不会互相覆盖
    AppendLog(entry)
    {
        try
            FileAppend(this.LogToText(entry) "`n===== SmartZip log =====`n", A_ScriptDir "\SmartZip.log", "UTF-8")
    }

    NewLogEntry(time, file, result := "", files := 0, size := 0, steps := [])
    {
        return { time: time, file: file, result: result, files: files, size: size, steps: steps }
    }

    ; 日志文件的“大小+修改时间”，用来判断别的进程是否写了新记录
    GetLogFileStamp()
    {
        f := A_ScriptDir "\SmartZip.log"
        if !FileExist(f)
            return ""
        return FileGetSize(f) "|" FileGetTime(f, "M")
    }

    ; 外部进程（另一次解压）写日志或进行中的状态变化后，把已打开的界面刷新出来
    RefreshLog()
    {
        this.EnsureLogState()
        if !this.logList
            return
        if (this.GetLogFileStamp() != this.logStamp)
        {
            this.LoadLog()
            this.RenderLog()
            this.liveStamp := this.GetLiveStamp()
            return
        }
        live := this.GetLiveStamp()
        if (live != this.liveStamp)
        {
            this.liveStamp := live
            this.RenderLog()
        }
    }

    ; 正在解压的任务写在自己的 SmartZip.run.<pid> 里，别的进程只读不写
    RunFilePath()
    {
        return A_ScriptDir "\SmartZip.run." DllCall("GetCurrentProcessId")
    }

    GetLiveStamp()
    {
        s := ""
        loop files, A_ScriptDir "\SmartZip.run.*"
            s .= A_LoopFileName ":" A_LoopFileSize ":" A_LoopFileTimeModified "|"
        return s
    }

    ; 读取所有活着的“进行中”任务（进程已退出/残留的文件顺手清掉）
    ReadLiveLogs()
    {
        arr := []
        loop files, A_ScriptDir "\SmartZip.run.*"
        {
            name := A_LoopFileName
            pid := Integer(SubStr(name, InStr(name, ".run.") + 5))
            if !pid
                continue
            if !ProcessExist(pid)
            {
                try FileDelete(A_LoopFilePath)
                continue
            }
            try
                text := FileRead(A_LoopFilePath, "UTF-8")
            catch
                continue
            lines := StrSplit(Trim(text, "`r`n"), "`n", "`r")
            if !lines.Length
                continue
            head := StrSplit(lines[1], "`t")
            if (head.Length < 2)
                continue
            steps := []
            for i, line in lines
                if (i > 1 && Trim(line))
                    steps.Push(line)
            arr.Push(this.NewLogEntry(head[1], head[2], "进行中", 0, 0, steps))
        }
        ; 新的排在前面
        loop arr.Length - 1
        {
            i := A_Index
            while (i >= 1 && StrCompare(arr[i].time, arr[i + 1].time) < 0)
            {
                tmp := arr[i], arr[i] := arr[i + 1], arr[i + 1] := tmp
                i--
            }
        }
        return arr
    }

    BeginLog(file)
    {
        this.EnsureLogState()
        if this.currentLog
            return
        this.currentLog := { time: FormatTime(A_Now, "yyyy-MM-dd HH:mm:ss"), file: file, steps: [], result: "", files: 0, size: 0 }
        try
            FileDelete(this.RunFilePath())
        try
            FileAppend(this.currentLog.time "`t" file "`n", this.RunFilePath(), "UTF-8")
    }

    AddStep(text)
    {
        this.EnsureLogState()
        if !this.currentLog
            return
        text := SubStr(text, 1, 2000)
        if this.currentLog.steps.Length && this.currentLog.steps[this.currentLog.steps.Length] = text
            return
        this.currentLog.steps.Push(text)
        try
            FileAppend(StrReplace(StrReplace(text, "`r`n", "`n"), "`n", " / ") "`n", this.RunFilePath(), "UTF-8")
    }

    EndLog(result := "")
    {
        this.EnsureLogState()
        if !this.currentLog
            return
        this.currentLog.result := result
        try
            FileDelete(this.RunFilePath())
        this.AddLog(this.currentLog)
        this.currentLog := ""
    }

    RenderLog()
    {
        this.EnsureLogState()
        if !this.logList
            return

        ; 搜索：空格分隔的多个关键词需全部命中（不区分大小写）
        terms := []
        for term in StrSplit(this.logSearch ? Trim(StrReplace(this.logSearch.Value, "　", " ")) : "", " ")
            if term
                terms.Push(term)

        this.logView := []
        rowOf := Map()
        for entry in this.ReadLiveLogs()
        {
            if !this.LogMatch(entry, terms)
                continue
            this.logView.Push(entry)
            rowOf[this.LogKey(entry)] := this.logView.Length
        }
        loop this.logs.Length
        {
            entry := this.logs[this.logs.Length - A_Index + 1]
            if !this.LogMatch(entry, terms)
                continue
            this.logView.Push(entry)
            rowOf[this.LogKey(entry)] := this.logView.Length
        }

        this.logList.Opt("-Redraw")
        this.logList.Delete()
        for entry in this.logView
            this.logList.Add("", entry.time, entry.file, entry.result ? entry.result : "成功")
        this.logList.ModifyCol(1, 150)
        this.logList.ModifyCol(2, 750)
        this.logList.ModifyCol(3, 70)
        this.logList.Opt("+Redraw")

        row := this.logSel && rowOf.Has(this.logSel) ? rowOf[this.logSel] : 0
        if row
        {
            this.logList.Modify(row, "Select Vis")
            this.ShowLogDetail(this.logView[row])
        }
        else
        {
            this.logSel := ""
            this.ShowLogDetail("")
        }
    }

    LogKey(entry)
    {
        return entry.time "|" entry.file
    }

    LogMatch(entry, terms)
    {
        if !terms.Length
            return true
        hay := entry.time " " entry.file
        for term in terms
            if !InStr(hay, term)
                return false
        return true
    }

    ShowLogSelection()
    {
        this.EnsureLogState()
        row := this.logList ? this.logList.GetNext(0) : 0
        if (row < 1 || row > this.logView.Length)
        {
            this.logSel := ""
            this.ShowLogDetail("")
            return
        }
        this.logSel := this.LogKey(this.logView[row])
        this.ShowLogDetail(this.logView[row])
    }

    ; 未选中时列表占满；选中后收起列表、展开下方明细
    ToggleLogDetail(show)
    {
        this.EnsureLogState()
        if !this.logList || !this.logDetailGroup || show = this.logDetailShown
            return
        this.logDetailShown := show
        this.logDetailGroup.Visible := show
        this.logDetail.Visible := show
        this.logList.Move(, , , show ? 220 : 548)
    }

    ShowLogDetail(entry)
    {
        if !this.logDetail
            return
        this.ToggleLogDetail(entry ? true : false)
        if !entry
            return
        s := "时间: " entry.time "`n文件: " entry.file "`n结果: " (entry.result ? entry.result : "成功")
        if entry.files
            s .= "`n输出: " entry.files " 个文件 / " this.FormatSize(entry.size) "（" entry.size " 字节）"
        if entry.steps.Length
        {
            baseDir := ""
            SplitPath(entry.file, , &baseDir)
            s .= "`n`n处理步骤（" entry.steps.Length " 项）:"
            for i, step in entry.steps
            {
                text := RegExReplace(this.ShortenStep(step, baseDir), "^\d\d:\d\d(?::\d\d)? ", "")
                s .= "`n" i ". " StrReplace(text, "`n", "`n    ")
            }
        }
        this.logDetail.Value := s
    }

    FormatSize(n)
    {
        if n < 1024
            return n " 字节"
        for unit in ["KB", "MB", "GB", "TB"]
        {
            n /= 1024
            if n < 1024
                return Format("{:.2f}", n) " " unit
        }
        return Format("{:.2f}", n) " TB"
    }

    ; 反复出现的长路径缩成 …\  / <tmp>\，只留文件名，便于阅读
    ShortenStep(text, base)
    {
        if base
            text := StrReplace(text, base "\", "…\")
        text := RegExReplace(text, "[A-Za-z]:.SZ_\d+_\d+_\d+", "<tmp>")
        if this.HasOwnProp("7z") && this.7z
            text := StrReplace(text, this.7z, "7z.exe")
        if this.HasOwnProp("winrarExe") && this.winrarExe
            text := StrReplace(text, this.winrarExe, "WinRAR.exe")
        if this.HasOwnProp("bsdtarExe") && this.bsdtarExe
            text := StrReplace(text, this.bsdtarExe, "tar.exe")
        return text
    }

    ; 一条日志 = 一行；文本块用于 SmartZip.log 的可读存档
    LogToText(entry)
    {
        baseDir := ""
        SplitPath(entry.file, , &baseDir)
        text := "[" entry.time "] " entry.file "`n"
        text .= "  结果: " (entry.result ? entry.result : "成功") "`n"
        if entry.files
            text .= "  输出: " entry.files " 个文件 / " entry.size " 字节`n"
        for step in entry.steps
        {
            step := RegExReplace(step, "^\d\d:\d\d(?::\d\d)? ", "")
            step := StrReplace(step, "`r`n", "`n")
            text .= "  - " StrReplace(this.ShortenStep(step, baseDir), "`n", "`n    ") "`n"
        }
        return RTrim(text, "`r`n")
    }

    ParseLogBlock(block)
    {
        block := Trim(block, "`r`n `t")
        if !block
            return ""
        lines := StrSplit(block, "`n", "`r")
        time := "", file := "", result := "", files := 0, size := 0, steps := []
        if RegExMatch(lines[1], "^\[(\d{4}-\d\d-\d\d \d\d:\d\d:\d\d)\]\s*(.*)$", &m)
        {
            time := m[1]
            file := m[2]
            for i, line in lines
            {
                if (i = 1)
                    continue
                if RegExMatch(line, "^\s*结果[:：]\s*(.*)$", &m2)
                    result := m2[1]
                else if RegExMatch(line, "^\s*输出[:：]\s*(\d+)\s*个文件\s*/\s*(\d+)\s*字节", &m3)
                    files := Integer(m3[1]), size := Integer(m3[2])
                else if steps.Length && RegExMatch(line, "^    (.*)$", &m5)
                    steps[steps.Length] .= "`n" m5[1]
                else if RegExMatch(line, "^\s*-\s?(.*)$", &m4)
                    steps.Push(m4[1])
                else if Trim(line)
                    steps.Push(Trim(line))
            }
        }
        else
        {
            ; 旧格式或人工改坏的行：保留原文，不丢信息
            file := "（无法解析的记录）"
            steps.Push(block)
        }
        return this.NewLogEntry(time ? time : "-", file ? file : "-", result, files, size, steps)
    }

    SaveLog()
    {
        this.EnsureLogState()
        try
        {
            s := ""
            for entry in this.logs
                s .= this.LogToText(entry) "`n===== SmartZip log =====`n"
            f := FileOpen(A_ScriptDir "\SmartZip.log", "w", "UTF-8")
            if f
            {
                f.Write(s)
                f.Close()
            }
            this.logStamp := this.GetLogFileStamp()
        }
        catch
        {
        }
    }

    LoadLog()
    {
        this.EnsureLogState()
        this.logs := []
        this.logStamp := this.GetLogFileStamp()
        if !FileExist(A_ScriptDir "\SmartZip.log")
            return
        try
        {
            text := FileRead(A_ScriptDir "\SmartZip.log", "UTF-8")
            for block in StrSplit(text, "===== SmartZip log =====")
            {
                entry := this.ParseLogBlock(block)
                if entry
                    this.logs.Push(entry)
            }
            while this.logs.Length > this.logMax
                this.logs.RemoveAt(1)
        }
    }

    ClearLog()
    {
        this.EnsureLogState()
        this.logs := []
        this.logSel := ""
        this.RenderLog()
        this.SaveLog()
    }

    ; 关闭0/删除1/重命名2/命令行错误3/命令行正确4/其他5
    Loging(log, lineNum, level := 5)
    {
        if this.currentLog
            this.AddStep(log)
        if !this.logLevel || level > this.logLevel
            return

        switch level
        {
            case 5: msg := "其他"
            case 4: msg := "命令行正确"
            case 3: msg := "命令行错误"
            case 2: msg := "重命名"
            case 1: msg := "删除"
        }

        this.log .= Format("[{1}] [{2}] [{3}ms] [{4}]`n{5}", msg, lineNum, A_TickCount - this.now, FormatTime(A_Now, "yyyy/M/d H:m:s"), log) '`n'
        this.now := A_TickCount
    }
}

Setting()
{
    static hwnd := ""

    keyPathForAll := "HKCU\SOFTWARE\Classes\AllFilesystemObjects\shell"
    keyPathForFile := "HKCU\SOFTWARE\Classes\*\shell"
    sendToDir := A_StartMenu "/../SendTo/"
    openZipLnk := sendToDir ini.openZipName ".lnk"
    unZipNameLnk := sendToDir ini.unZipName ".lnk"
    addZipNameLnk := sendToDir ini.addZipName ".lnk"
    unZipCPNameLnk := sendToDir ini.unZipCPName ".lnk"
    panelNameLnk := sendToDir ini.panelName ".lnk"

    if zip.setShow
        return WinActivate(app " ahk_class AutoHotkeyGUI")

    if WinExist(app " ahk_class AutoHotkeyGUI")
        WinActivate(), ExitApp(0)

    if WinExist(hwnd)
        return WinActivate()

    zip.setShow := true
    set := Gui(, app)
    set.isChange := false
    set.SetFont("s11", "Segoe UI")

    var := { password: [],
        ext: [],
        extExp: [],
        extForOpen: [],
        renameExt: [],
        renameName: [],
        renameExp: [],
        excludeExt: [],
        excludeName: [],
        deleteExp: [] }
    pinfo := ReadPasswordSection(ini.path)
    for i, p in pinfo.values
        var.password.Push(p)
    passwordMap := Map()
    for i, p in var.password
        passwordMap[p] := pinfo.counts.Has(i) ? pinfo.counts[i] : 0
    ini.ReadLoop("ext", var.ext)
    ini.ReadLoop("extExp", var.extExp)
    ini.ReadLoop("extForOpen", var.extForOpen)
    ini.ReadLoop("renameExt", var.renameExt)
    ini.ReadLoop("renameName", var.renameName)
    ini.ReadLoop("renameExp", var.renameExp)
    ini.ReadLoop("excludeExt", var.excludeExt)
    ini.ReadLoop("excludeName", var.excludeName)
    ini.ReadLoop("deleteExp", var.deleteExp)

    Tab := set.AddTab3(, ["主要", "处理", "其他", "自定义", "关联", "日志", "关于"])
    Tab.OnEvent("Change", TabChange)

    lineGeneration
    GuiEdit("zipDir", "7-zip路径", ini.zipDir, "%SmartZipDir% 为相对路径`n其代表 SmartZip 所在文件夹,不包括最后的 \", "Section")
    GuiEdit("targetDir", "解压路径", ini.targetDir, "为空时默认为当前文件夹")
    lineGeneration("xs")
    GuiCheckBox("copyTo", ini.copyTo, "解压后复制到文件夹", "智能解压成功后，把解压得到的文件/文件夹复制到指定文件夹（源文件保留）", "xs")
    GuiCheckBox("delAfterCopy", ini.delAfterCopy, "复制完成后删除解压产物", "仅在复制成功后删除本次解压得到的文件/文件夹；源压缩包不受影响", "x350 yp")
    GuiCheckBox("copyCancelCleanup", ini.copyCancelCleanup, "取消复制时清理目的地", "复制中途点取消时，把本次已经复制到目标文件夹的文件/文件夹删掉，不在目标端留下半套结果`n若覆盖过原有同名文件，原文件无法恢复", "xs")
    set.AddText("xs", "复制到")
    copyDirEdit := set.AddEdit("vcopyToDir yp x150 w300 -Multi")
    copyDirEdit.Value := ini.copyToDir
    copyDirEdit.ToolTip := "复制目标文件夹，不存在时会自动创建`n%SmartZipDir% 为 SmartZip 所在文件夹"
    set.AddButton("w50 yp", "选择").OnEvent("Click", (*) => (p := FileSelect("D1", , app), p ? copyDirEdit.Value := p : ""))
    pwdList := GuiComboBox("密码列表", var.password)
    pwdList.OnEvent("Change",(ctrl,info)=> ctrl.ToolTip := passwordMap.Has(ctrl.Text) ? "当前密码使用次数 : " passwordMap[ctrl.Text] : "密码列表")

    lineGeneration("xs")
    GuiCheckBox("nesting", ini.nesting, "解压嵌套压缩包", "解压成功删除源文件,只针对单文件")
    GuiCheckBox("nestingMuilt", ini.nestingMuilt, "解压嵌套文件夹", "只检查第一层文件夹,解压成功删除源文件", "x+170 yp")
    GuiCheckBox("delSource", ini.delSource, "解压后删除源文件", "仅在整个处理流程没有失败、跳过、取消或复制问题时删除")
    GuiCheckBox("delWhenHasPass", ini.delWhenHasPass, "仅删除包含密码的源文件", "不需要选中 解压后删除源文件；有错误、跳过或复制问题时保留源文件", "yp x+90")

    GuiCheckBox("autoAddPass", ini.autoAddPass, "自动添加密码", "在7-Zip输入密码框选中显示密码保存")
    GuiCheckBox("resultNotify", ini.resultNotify, "解压结果通知", "解压结束或失败后弹框显示最终结果和处理过程`n失败详情会合并到这个弹框里", "x+190 yp")
    GuiCheckBox("dynamicPassSort", ini.dynamicPassSort, "密码动态排序", "把使用次数最多的排在前面")
    GuiCheckBox("openFolderAfter", ini.openFolderAfter, "解压完打开所在文件夹", "整次解压成功后，用资源管理器打开产物所在的文件夹：`n启用了「复制到文件夹」且复制成功时，打开复制到的位置（单个结果打开该文件夹，多个结果打开复制根目录）；否则打开压缩包所在文件夹（勾选「解压路径」时打开那个路径）", "x+190 yp")
    GuiUpDownEdit("autoRemovePass", "删除非常用密码", ini.autoRemovePass, , "为0时禁用`n密码总数超过值的部分会被删除`n需要启用上面两项任意一项", "xs", 150)
    pwdImportBtn := set.AddButton("xs", "从文本文件中导入密码")
    pwdImportBtn.OnEvent("Click", pwdImport)
    pwdImportBtn.ToolTip := "也可导入旧版本ini密码"

    Tab.UseTab(2)
    lineGeneration("Section")
    GuiComboBox("排除后缀名", var.excludeExt, "不解压后缀名为此的文件")
    GuiComboBox("排除文件名", var.excludeName, "不解压文件名包含此的文件")
    GuiComboBox("删除正则", var.deleteExp, "在解压后删除符合的文件")
    lineGeneration("xs")
    GuiComboBox("改名后缀名", var.renameExt, "示例:mp+3<--->mp3,将后缀名为mp+3的替换为mp3")
    GuiComboBox("改名文件名", var.renameName, "示例6666<--->将文件名6666的部分替换为空")
    GuiComboBox("改名正则", var.renameExp, "示例:^[ 	]+<--->,将文件名前面的空格替换为空")
    set.AddText()
    set.AddText("xs", "改名部分必需包含 <---> `n符号前面是搜索词,后面是替换词")

    lineGeneration("xs")
    GuiCheckBox("mojibakeFix", ini.mojibakeFix, "解压后检测乱码并调用日文乱码处理", "检测到解压结果文件名明显乱码时，自动打开日文乱码处理软件", "Section")
    set.AddText("xs", "乱码处理软件")
    mojibakeEdit := set.AddEdit("vmojibakeExe yp x150 w220 -Multi")
    mojibakeEdit.Value := ini.mojibakeExe ? ini.mojibakeExe : "%SmartZipDir%\日文乱码处理软件.exe"
    mojibakeEdit.ToolTip := "默认 %SmartZipDir%\日文乱码处理软件.exe；可填 exe 或文件夹"
    set.AddButton("w50 yp", "选exe").OnEvent("Click", (*) => (p := FileSelect("1", , app, "*.exe"), p ? mojibakeEdit.Value := ToSmartZipPath(p) : ""))
    set.AddButton("w50 yp", "选目录").OnEvent("Click", (*) => (p := FileSelect("D1", , app), p ? mojibakeEdit.Value := ToSmartZipPath(p) : ""))

    lineGeneration("xs")
    GuiCheckBox("bsdtarFallback", ini.bsdtarFallback, "7-Zip 失败时尝试 bsdtar/libarchive", "使用 Windows 自带 tar.exe/libarchive 处理 7-Zip 打不开的 ZIP；支持密码列表", "Section")
    GuiCheckBox("winrarFallback", ini.winrarFallback, "7-Zip 失败时尝试 WinRAR", "7-Zip 和 bsdtar 都打不开时，按 renameExt 目标后缀并尝试 .zip/.rar 调用 WinRAR/UnRAR；需要已安装 WinRAR", "x450 yp")
    set.AddText("xs", "bsdtar路径")
    bsdtarEdit := set.AddEdit("vbsdtarExe yp x150 w220 -Multi")
    bsdtarEdit.Value := ini.bsdtarExe
    bsdtarEdit.ToolTip := "默认用随包自带的 tar.exe（%SmartZipDir%\tar.exe）；清空或文件缺失时先用随包的，再回退系统 System32\tar.exe"
    set.AddButton("w50 yp", "选exe").OnEvent("Click", (*) => (p := FileSelect("1", , app, "*.exe"), p ? bsdtarEdit.Value := p : ""))
    set.AddText("x450 yp", "WinRAR路径")
    winrarEdit := set.AddEdit("vwinrarDir yp x550 w220 -Multi")
    winrarEdit.Value := ini.winrarDir
    winrarEdit.ToolTip := "可填 WinRAR 文件夹或 WinRAR.exe 完整路径`n留空自动检测注册表/Program Files；支持 %SmartZipDir% 相对路径"
    set.AddButton("w60 yp", "选exe").OnEvent("Click", (*) => (p := FileSelect("1", , app, "WinRAR.exe"), p ? winrarEdit.Value := p : ""))
    set.AddButton("w60 yp", "选目录").OnEvent("Click", (*) => (p := FileSelect("D1", , app), p ? winrarEdit.Value := p : ""))

    Tab.UseTab(3)
    lineGeneration()
    GuiCheckBox("partSkip", ini.partSkip, "跳过分卷压缩包", "第一卷会被解压,其他的跳过`n分卷不会自动删除", "Section")
    lineGeneration("xs")
    GuiUpDownEdit("successPercent", "判断解压成功百分比", ini.successPercent, 100, "部分文件可能解压后大小会小于源文件`n只要解压到一定百分比就判断解压成功", "xs")
    set.AddText("xs")
    lineGeneration("xs")
    set.AddButton("yp x400", "更多设置").OnEvent("Click", (*) => Run(A_ScriptDir "\SmartZip.ini"))

    lineGeneration("xs")
    set.Add("GroupBox", "x20 y360 w1000 h190", "调试与运行")
    GuiCheckBox("cmdLog", ini.cmdLog, "启用调试日志（命令行）", "写入 log.txt 的命令行明细；与上方用户日志独立", "x40 y390")
    set.AddText("x520 y392", "调试等级")
    logLevelEdit := set.AddEdit("vlogLevel Number x660 y388 w60 h23", ini.logLevel)
    set.AddUpDown("+0x80 Range0-5 h20", ini.logLevel)
    logLevelEdit.ToolTip := "关闭0/删除1/重命名2/命令行错误3/命令行正确4/其他5"

    set.AddText("x40 y437", "隐藏运行MB")
    hideRunSizeEdit := set.AddEdit("vhideRunSize Number x180 y433 w60 h23", ini.hideRunSize)
    set.AddUpDown("+0x80 Range0-3600 h20", ini.hideRunSize)
    hideRunSizeEdit.ToolTip := "源文件大小小于此值的隐藏运行"

    set.AddText("x520 y437", "同时解压数")
    parallelEdit := set.AddEdit("vparallel Number x660 y433 w60 h23", ini.parallel)
    set.AddUpDown("+0x80 Range0-64 h20", ini.parallel)
    parallelEdit.ToolTip := "0=全部同时（不排队）`n大于0时限制同时启动的独立进程数；建议 2-4"

    GuiCheckBox("test", ini.test, "启用测试中的功能", "当前没有测试中功能", "x40 y482")
    if FileExist(A_ScriptDir "\log.txt")
        set.AddButton("x40 y515", "查看调试日志").OnEvent("Click", (*) => Run(A_ScriptDir "\log.txt"))
    if FileExist(A_ScriptDir "\cmdLog.txt")
        set.AddButton("yp x+10", "查看命令行日志").OnEvent("Click", (*) => Run(A_ScriptDir "\cmdLog.txt"))

    Tab.UseTab(4)
    lineGeneration
    GuiEdit("icon", "图标路径", ini.icon, "为空则无图标, %SmartZipDir% 为相对路径", "Section")
    GuiEdit2("openAdd", "openZip参数", ini.openAdd, "当打开非压缩包会弹出新建压缩包的窗口,此为其参数")
    GuiEdit2("add", "addZip参数", ini.add, "压缩时的默认参数,两项都不能修改文件名`nzip为其后缀名可修改,不要移除引号")
    GuiEdit2("openZipName", "openZip名称", ini.openZipName)
    GuiEdit2("unZipName", "unZip名称", ini.unZipName)
    GuiEdit2("addZipName", "addZip名称", ini.addZipName)
    GuiEdit2("unZipCPName", "unZipCP名称", ini.unZipCPName)
    GuiEdit2("panelName", "控制面板名称", ini.panelName)

    Tab.UseTab(5)
    lineGeneration
    GuiComboBox("格式", var.ext, "此格式会被当作压缩包打开或解压", "Section")
    GuiComboBox("格式正则", var.extExp, "此格式会尝试解压,`n举例: ^\d+$  代表后缀名由纯数字组成")
    GuiComboBox("打开格式", var.extForOpen, "此格式会当作压缩包打开")
    lineGeneration("xs")
    set.Add("GroupBox", "Section  w200 h260", "右键菜单").GetPos(&x, &y, &w, &h)
    x1 := set.AddCheckbox("xs+10 ys+20 r1.5 Checked" IsContextMenuVisible("openZip"), ini.openZipName)
    o1 := set.AddCheckbox("r1.5 Checked" IsContextMenuVisible("unZip"), ini.unZipName)
    a1 := set.AddCheckbox("r1.5 Checked" IsContextMenuVisible("addZip"), ini.addZipName)
    xc1 := set.AddCheckbox("r1.5 Checked" IsContextMenuVisible("unZipCP"), ini.unZipCPName)
    p1 := set.AddCheckbox("r1.5 Checked" IsContextMenuVisible("SmartZipPanel"), ini.panelName)
    set.AddButton(" y+10", "注册").OnEvent("Click", (*) => ContextMenu(x1.Value, o1.Value, a1.Value, xc1.Value, p1.Value))
    set.Add("GroupBox", " Section  w200 h260 x" x + w + 30 ' y' y, "发送到菜单")
    x2 := set.AddCheckbox("xs+10 ys+20 r1.5 Checked" IsSendToVisible(openZipLnk, "o"), ini.openZipName)
    o2 := set.AddCheckbox("r1.5 Checked" IsSendToVisible(unZipNameLnk, "x"), ini.unZipName)
    a2 := set.AddCheckbox("r1.5 Checked" IsSendToVisible(addZipNameLnk, "a"), ini.addZipName)
    xc2 := set.AddCheckbox("r1.5 Checked" IsSendToVisible(unZipCPNameLnk, "xc"), ini.unZipCPName)
    p2 := set.AddCheckbox("r1.5 Checked" IsSendToVisible(panelNameLnk, ""), ini.panelName)
    sendToBtn := set.AddButton(" y+10", "注册")
    sendToBtn.OnEvent("Click", (*) => SendTo(x2.Value, o2.Value, a2.Value, xc2.Value, p2.Value))
    sendToBtn.ToolTip := "如要修改菜单名称请在修改前先卸载(取消所有选中注册)`n否则可能出现多个菜单"

    Tab.UseTab(7)
    set.AddText()
    set.AddText("", app " " MainVersion)
    lineGeneration
    set.AddText("", "修改时间 " buileTime)
    lineGeneration
    GuiCheckBox("autoUpdate", ini.autoUpdate, "启动时自动检查更新", "从 GitHub Releases 检查新版本；下载后自动安装并重启", "Section")
    set.AddButton("xs y+10", "检查更新").OnEvent("Click", (*) => zip.CheckForUpdates(true))
    set.AddButton("yp x+80", "打开更新说明").OnEvent("Click", (*) => (f := A_ScriptDir "\更新说明.txt", FileExist(f) ? Run(f) : MsgBox("未找到更新说明文件：`n`n" f, app " - 更新说明", "Icon!")))
    set.AddText("x28 y+30", "相关链接")
    set.AddLink("x28 y+8", '<a id="GitHub" href="https://github.com/HeathCHEN/SmartZip">GitHub</a>')

    Tab.UseTab(6)
    logMaxEdit := GuiNum("logMax", "保留条数", ini.logMax, 9999, "超过条数时删除最旧记录；默认 100", 20, 72)
    set.AddText("x390 y72", "搜索")
    zip.logSearch := set.AddEdit("vlogSearch x440 y68 w270", "")
    zip.logSearch.ToolTip := "按路径或文件名筛选，不区分大小写`n多个关键词用空格分隔，需全部命中"
    zip.logSearch.OnEvent("Change", (*) => zip.RenderLog())
    set.AddButton("x724 y68 w80", "清除筛选").OnEvent("Click", (*) => (zip.logSearch.Value := "", zip.RenderLog()))
    set.AddButton("x812 y68 w90", "清空日志").OnEvent("Click", (*) => zip.ClearLog())
    set.AddButton("x910 y68 w110", "打开日志文件").OnEvent("Click", (*) => Run(A_ScriptDir "\SmartZip.log"))
    zip.logList := set.AddListView("x20 y108 w1000 h548 -Multi Grid", ["时间", "文件", "结果"])
    zip.logList.ToolTip := "点击一行展开明细；可用上方搜索框按路径/文件名筛选"
    zip.logList.OnEvent("ItemSelect", (*) => zip.ShowLogSelection())
    zip.logDetailGroup := set.Add("GroupBox", "x20 y344 w1000 h300", "明细")
    zip.logDetail := set.AddEdit("x32 y370 w976 h264 ReadOnly +VScroll", "")
    zip.logDetailGroup.Visible := false
    zip.logDetail.Visible := false

    zip.LoadLog()
    zip.RenderLog()
    SetTimer(() => zip.RefreshLog(), 1000)

    Tab.UseTab()
    ; 底部按钮统一右对齐
    set.AddButton("x756 w60", "取消").OnEvent("Click", Close)
    reloadBtn := set.AddButton("yp x+8 w60", "重载")
    reloadBtn.OnEvent("Click", (*) => Reload())
    reloadBtn.ToolTip := "重载应用以查看修改,`n导入密码需新增一个密码或重载才能在列表中显示(不影响保存)`n修改菜单名称需要重载才能在关联时修改"
    set.AddButton("yp x+8 w60", "应用").OnEvent("Click", Apply)
    set.AddButton("yp x+8 w60 default", "确定").OnEvent("Click", Apply)
    SB := set.AddStatusBar("", "拖入文件触发智能解压")
    set.Show()
    if ini.autoUpdate
        SetTimer(() => zip.CheckForUpdates(false), -2000)
    hwnd := set.Hwnd
    set.OnEvent("Close", Close)
    set.OnEvent("Escape", Close)
    set.OnEvent("DropFiles", CallX)
    OnMessage(0x200, WM_MOUSEMOVE)

    Close(*)
    {
        if zip.HasOwnProp("temp")
            zip.RecycleItem(zip.temp, A_LineNumber, true)
        ExitApp(0)
    }

    CallX(GuiObj, GuiCtrlObj, FileArray, X, Y)
    {
        set.Opt("+OwnDialogs")
        if !zip.HasProp("7z")
            return SB.Text := "设置未完成,请设置完成后重启应用再尝试"

        if zip.HasProp("isRunning") && zip.isRunning
            return SB.Text := "正在处理中,请等待结束后再拖入"
        SB.Text := "处理中..."
        zip.Init(FileArray).Exec()
        SB.Text := "处理完成"
    }

    Apply(GuiCtrlObj, Info)
    {
        zip.logMax := Max(1, Integer(logMaxEdit.Value))
        v := set.Submit(false)
        for i, n in v.OwnProps()
            if ini.%i% != n
                ini.setWrite(i, n)

        for section in var.OwnProps()
        {
            loop
            {
                if !ini.Read(A_Index, , section)
                    break
                if A_Index > var.%section%.Length
                    ini.Delete(section, A_Index)
            }
            for n in var.%section%
                if ini.Read(A_Index, "", section) != n
                    ini.Write(n, A_Index, section)
        }

        for i in var.password
        {
            if passwordMap.Has(i)
            {
                if passwordMap[i] != ini.Read(A_Index, , "passwordSort")
                    ini.Write(passwordMap[i], A_Index, "passwordSort")
            } else
                ini.Write(0, A_Index, "passwordSort")
        }

        loop
        {
            if IsNumber(ini.Read(var.password.Length + A_Index, , "passwordSort"))
                ini.Delete("passwordSort", var.password.Length + A_Index)
            else
                break
        }

        set.isChange := true
        if GuiCtrlObj.Text = "确定"
            ExitApp
    }

    pwdImport(*)
    {
        set.Opt("+OwnDialogs")
        MsgBox("每行一个密码,自动识别 UTF-8/ANSI/UTF-16`n`n为防止编码错误,第一行不导入`n`n请在第一行写入中文测试文字,`n`n接下来请选择保存密码的文件或旧版本ini")
        path := FileSelect("1", , app, "*.txt;*.ini")

        if path
        {
            SplitPath(path, , , &ext)
            text := ReadTextFileAuto(path)
            if ext = "ini"
                arr := ParseIniPasswordValues(text)
            else
            {
                arr := StrSplit(text, ["`n", "`r`n"])
                if !arr.Length
                    return
                if MsgBox("文件第一行的内容为此吗?`n`n" arr[1] "`n`n乱码点否退出导入,确定点是继续导入", app, "YN") = "No"
                    return
                arr.RemoveAt(1)
            }

            ;导入时也修复乱码/去重/丢弃明显损坏的条目
            clean := []
            seenImport := Map()
            for i in arr
            {
                p := RepairMojibakeText(Trim(i, "`r`n"))
                if PasswordIsSane(p) && !seenImport.Has(p)
                {
                    seenImport[p] := true
                    clean.Push(p)
                }
            }
            arr := clean

            lengthSave := var.password.Length
            for i in arr
            {
                if !i
                    continue
                if var.password.Length >= 2000
                    break
                isdp := false
                for n in var.password
                {
                    if i = n
                    {
                        isdp := true
                        break
                    }
                }
                if !isdp
                    var.password.Push(i)
            }

            pwdList.Delete(), pwdList.Add(var.password)
            MsgBox("共导入" var.password.Length - lengthSave " 项,点击应用或确定以保存密码")
        }

    }

    TabChange(Ctrl, Info)
    {
        if set.isChange && Ctrl.Value = 5
        {
            if x1.Text != ini.openZipName
                x1.Text := x2.Text := ini.openZipName
            if o1.Text != ini.unZipName
                o1.Text := o2.Text := ini.unZipName
            if a1.Text != ini.addZipName
                a1.Text := a2.Text := ini.addZipName
            if xc1.Text != ini.unZipCPName
                xc1.Text := xc2.Text := ini.unZipCPName
            set.isChange := false
        }
    }

    GuiEdit(var, title, text := "", tips := "", opt := "xs")
    {
        set.AddText(opt, title)
        v := set.AddEdit("v" var " yp x150 w260")
        v.Value := text
        set.AddButton("w50 yp", "载入").OnEvent("Click", PathLoader)
        v.ToolTip := tips ? tips : title
        PathLoader(*)
        {
            isIcon := title = "图标路径"
            path := FileSelect(isIcon ? 1 : "D1", , app, isIcon ? "*.ico;*.exe" : "")
            if path
                v.Value := path
        }
    }

    GuiEdit2(var, title, text := "", tips := "", opt := "xs")
    {
        set.AddText(opt, title)
        v := set.AddEdit("v" var " yp x150 w260")
        v.Value := text
        v.ToolTip := tips ? tips : title
    }

    GuiCheckBox(var, checkeditem, title, tips := "", opt := "xs")
    {
        v := set.AddCheckbox(opt " r1.5 Checked" checkeditem " v" var, title)
        v.ToolTip := tips ? tips : title
        return v
    }

    GuiUpDownEdit(var, title, choose, rangeMax := 3600, tips := "", opt := "", editX := 250)
    {
        set.AddText(opt ? opt : "xs", title)
        v := set.AddEdit("v" var " Number yp w80 x" editX)
        set.AddUpDown("+0x80 Range0-" rangeMax, choose)
        v.ToolTip := tips ? tips : title
        return v
    }

    GuiNum(var, title, choose, rangeMax, tips, x, y := 0)
    {
        set.AddText("x" x (y ? " y" y : " yp"), title)
        v := set.AddEdit("v" var " Number x" (x + 140) (y ? " y" (y - 4) : " yp") " w60", choose)
        set.AddUpDown("+0x80 Range0-" rangeMax, choose)
        v.ToolTip := tips
        return v
    }

    GuiComboBox(title, arr, tips := "", opt := "xs")
    {
        set.AddText(opt, title)
        v := set.AddComboBox("AltSubmit yp x150  w220", arr)
        set.AddButton("w40 yp", "增加").OnEvent("Click", ArrAdd)
        set.AddButton("w40 yp", "删除").OnEvent("Click", (*) => v.Text ? (arr.RemoveAt(v.Value), v.Delete(v.Value), v.Text := "") : "")
        v.ToolTip := tips ? tips : title
        return v

        ArrAdd(*)
        {
            If !v.Text
                return
            for i in arr
                if i = v.Text
                    return
            arr.push(v.Text), v.Delete(), v.Add(arr)
        }
    }

    IsSendToVisible(lnk, to)
    {
        if !FileExist(lnk)
            return false
        try
            FileGetShortcut(lnk, &target, , &args)
        catch
            return false
        return target = A_ScriptFullPath && args = to
    }
    ;参数顺序与界面一致：openZip=用7-Zip打开, unZip=智能解压, addZip=压缩, unZipCP=手动指定代码页解压, panel=控制面板
    SendTo(openZip, unZip, addZip, unZipCP, panel)
    {
        set.Opt("+OwnDialogs")

        if openZip
            CreateLnk(openZipLnk, "o")
        else
            try FileDelete(openZipLnk)
        if unZip
            CreateLnk(unZipNameLnk, "x")
        else
            try FileDelete(unZipNameLnk)
        if addZip
            CreateLnk(addZipNameLnk, "a")
        else
            try FileDelete(addZipNameLnk)

        if unZipCP
            CreateLnk(unZipCPNameLnk, "xc")
        else
            try FileDelete(unZipCPNameLnk)

        if panel
            CreateLnk(panelNameLnk, "")
        else
            try FileDelete(panelNameLnk)

        if openZip || unZip || addZip || unZipCP || panel
            MsgBox("已注册发送到菜单")
        else
            MsgBox("已删除发送到菜单")

        CreateLnk(lnk, to)
        {
            if !IsSendToVisible(lnk, to)
            {
                try
                    FileDelete(lnk)
                FileCreateShortcut(A_ScriptFullPath, lnk, , to)
            }
        }
    }

    IsContextMenuVisible(what)
    {
        if what = "UnZip" || what = "unZipCP"
            return InStr(RegRead(keyPathForFile "\" what "\command", , ""), A_ScriptDir "\Contextmenu") ? true : false
        else if what = "SmartZipPanel"
            return InStr(RegRead(keyPathForAll "\" what "\command", , ""), A_ScriptFullPath) ? true : false
        else
            return InStr(RegRead(keyPathForAll "\" what "\command", , ""), A_ScriptDir "\Contextmenu") ? true : false
    }
    ContextMenu(openZip, unZip, addZip, unZipCP, panel)
    {
        set.Opt("+OwnDialogs")

        if openZip || unZip || addZip || unZipCP || panel
        {
            menuPath := A_ScriptDir "\Contextmenu"
            if FileExist(menuPath ".ahk")
                menuPath := '"' A_AhkPath '" "' menuPath '.ahk" '
            else if FileExist(menuPath ".exe")
                menuPath := '"' menuPath '.exe" '
            else
                MsgBox("右键菜单所需要文件不存在"), ExitApp(1)
            icon := FileExist(icon := RelativePath(ini.icon)) ? icon : ""
        }

        if unZip
        {
            RegWrite(icon, "REG_SZ", keyPathForFile "\UnZip", "Icon")
            RegWrite(ini.unZipName, "REG_SZ", keyPathForFile "\UnZip")
            RegWrite(menuPath "x", "REG_SZ", keyPathForFile "\UnZip\command")
        } else
            try RegDeleteKey(keyPathForFile "\UnZip")

        if openZip
        {
            RegWrite(icon, "REG_SZ", keyPathForAll "\OpenZip", "Icon")
            RegWrite(ini.openZipName, "REG_SZ", keyPathForAll "\OpenZip")
            RegWrite(menuPath "o", "REG_SZ", keyPathForAll "\OpenZip\command")
        } else
            try RegDeleteKey(keyPathForAll "\OpenZip")

        if addZip
        {
            RegWrite(icon, "REG_SZ", keyPathForAll "\AddZip", "Icon")
            RegWrite(ini.addZipName, "REG_SZ", keyPathForAll "\AddZip")
            RegWrite(menuPath "a", "REG_SZ", keyPathForAll "\AddZip\command")
        } else
            try RegDeleteKey(keyPathForAll "\AddZip")

        if unZipCP
        {
            RegWrite(icon, "REG_SZ", keyPathForFile "\unZipCP", "Icon")
            RegWrite(ini.unZipCPName, "REG_SZ", "HKCU\SOFTWARE\Classes\*\shell\unZipCP")
            RegWrite(menuPath "xc", "REG_SZ", "HKCU\SOFTWARE\Classes\*\shell\unZipCP\command")
        } else
            try RegDeleteKey("HKCU\SOFTWARE\Classes\*\shell\unZipCP")

        if panel
        {
            RegWrite(icon, "REG_SZ", keyPathForAll "\SmartZipPanel", "Icon")
            RegWrite(ini.panelName, "REG_SZ", keyPathForAll "\SmartZipPanel")
            RegWrite('"' A_ScriptFullPath '"', "REG_SZ", keyPathForAll "\SmartZipPanel\command")
        } else
            try RegDeleteKey(keyPathForAll "\SmartZipPanel")

        if openZip || unZip || addZip || unZipCP || panel
            MsgBox("已注册右键")
        else
            MsgBox("已删除右键")
    }

    lineGeneration(opt := "") => set.AddText(opt " h1 BackgroundD8D8D8 w400")
}

WM_MOUSEMOVE(wParam, lParam, msg, Hwnd)
{
    ListLines(0)
    static PrevHwnd := 0
    if (Hwnd != PrevHwnd)
    {
        static PrevHwnd := 0
        static HoverControl := 0
        currControl := GuiCtrlFromHwnd(Hwnd)
        if (Hwnd != PrevHwnd)
        {
            Text := "", ToolTip()
            if CurrControl
            {
                if !CurrControl.HasProp("ToolTip")
                    return
                SetTimer(CheckHoverControl, 50)
                SetTimer(DisplayToolTip, -700)
            }
            PrevHwnd := Hwnd
        }
        return
        CheckHoverControl() => hwnd != prevHwnd ? (SetTimer(DisplayToolTip, 0), SetTimer(CheckHoverControl, 0)) : ""
        DisplayToolTip() => (ToolTip(CurrControl.ToolTip), SetTimer(CheckHoverControl, 0))
    }
    ListLines(1)
}

class ini
{
    static map := {
            zipDir: ["", "set"],
            icon: ["", "set"],
            targetDir: ["", "set"],
            delSource: [0, "set"],
            delWhenHasPass: [0, "set"],
            successPercent: [0, "set"],
            logLevel: [0, "set"],
            nesting: [0, "set"],
            nestingMuilt: [0, "set"],
            hideRunSize: [0x7FFFFFFFFFFFFFFF, "set"],
            cmdLog: [0, "set"],
            dynamicPassSort: [1, "set"],
            test: [0, "set"],
            partSkip: [0, "set"],
            autoRemovePass: [0, "set"],
            autoAddPass: [0, "set"],
            resultNotify: [1, "set"],
            openFolderAfter: [0, "set"],
            autoUpdate: [1, "set"],
            parallel: [0, "set"],
            copyTo: [0, "set"],
            copyToDir: ["", "set"],
            delAfterCopy: [0, "set"],
            copyCancelCleanup: [1, "set"],
            winrarFallback: [1, "set"],
            winrarDir: ["", "set"],
            bsdtarFallback: [1, "set"],
            bsdtarExe: ["%SmartZipDir%\tar.exe", "set"],
            logMax: [100, "set"],
            mojibakeFix: [1, "set"],
            mojibakeExe: ["%SmartZipDir%\日文乱码处理软件.exe", "set"],
            openZipName: ["", "menu"],
            unZipName: ["", "menu"],
            unZipCPName: ["", "menu"],
            panelName: ["打开SmartZip控制面板", "menu"],
            addZipName: ["", "menu"],
            add: ["", "7z"],
            openAdd: ["", "7z"],
            lastPass: ["", "temp"],
            version: [0, "temp"],
        }

    static __Get(Key, Params)
        {
            if this.map.HasProp(key)
                return this.Read(key, this.map.%key%[1], this.map.%key%[2])
        }

    static Init(path) => this.path := path

    static Read(Key, default := "", section := "") => IniRead(this.path, section, key, default)

    static setWrite(key, value := "") => this.Write(value, key, this.map.%key%[2])

    static Write(value := "", Key := "", section := "")
        {
            static sectionSave := section
            if section
                sectionSave := section
            IniWrite(value, this.path, sectionSave, key)
        }

    static Delete(section, key)
        {
            IniDelete(this.path, section, key)
        }

    static ReadLoop(Section, arrMap, lower := false, twoVar := false)
    {
        loop
        {
            if !(var := this.Read(A_Index, , Section))
                break

            if lower
                var := StrLower(var)

            if Type(arrMap) = "Array"
                arrMap.Push(var)
            else if Type(arrMap) = "Map"
            {
                if twoVar
                    arrMap[RegExReplace(var, "<--->.*")] := RegExReplace(var, ".+<--->")
                else
                    arrMap[var] := true
            }
        }
        if Type(arrMap) = "Array"
        {
            loop
            {
                if arrMap.Length < A_Index
                    break

                var := arrMap[A_Index]
                temp := []
                for i in arrMap
                    if var = i
                        temp.Push(A_Index)

                temp.RemoveAt(1)
                loop temp.Length
                    arrMap.RemoveAt(temp[temp.Length - A_Index + 1])
            }
        }
    }
}

RelativePath(str) => StrReplace(str, "%SmartZipDir%", A_ScriptDir)

ToSmartZipPath(str)
{
    if str && InStr(str, A_ScriptDir) = 1
        return "%SmartZipDir%" SubStr(str, StrLen(A_ScriptDir) + 1)
    return str
}

CleanOldBackups()
{
    for prefix in ["backup_update_", "backup_before_"]
    {
        arr := []
        loop files A_ScriptDir "\\" prefix "*", "D"
            arr.Push(A_LoopFilePath)
        if (arr.Length <= 3)
            continue
        loop arr.Length - 1
        {
            i := A_Index
            while (i >= 1 && StrCompare(arr[i], arr[i + 1]) < 0)
            {
                tmp := arr[i], arr[i] := arr[i + 1], arr[i + 1] := tmp
                i--
            }
        }
        for i, path in arr
            if (i > 3)
                try DirDelete(path, 1)
    }
}

UpdateLockPath() => A_ScriptDir "\\.smartzip_updating"
UpdateFailedPath() => A_ScriptDir "\\.smartzip_update_failed"

UpdateLockActive()
{
    path := UpdateLockPath()
    if !FileExist(path)
        return false
    text := ""
    try text := FileRead(path, "UTF-8")
    pid := 0
    if RegExMatch(text, "pid=(\\d+)", &m)
        pid := Integer(m[1])
    if pid {
        if ProcessExist(pid)
            return true
        try FileDelete(path)
        return false
    }
    try
    {
        if DateDiff("S", FileGetTime(path, "M"), A_Now) > 120
        {
            FileDelete(path)
            return false
        }
    }
    return true
}

;密码库安全读取/修复：避免大量乱码密码拖死排序和界面
IsLikelyMojibake(s)
{
    for m in ["锟斤拷", "烫烫烫", "屯屯屯", "ï»¿", "â€"]
        if InStr(s, m)
            return true
    n := 0
    for m in ["Ã", "Â", "æ", "ç", "è", "é", "å", "ä", "ã"]
        if InStr(s, m)
            n++
    return n >= 2
}

RepairMojibakeText(s)
{
    if !s || StrLen(s) > 256 || !RegExMatch(s, "[^\x00-\x7F]")
        return s
    if !IsLikelyMojibake(s)
        return s
    cur := s
    loop 2
    {
        fixed := ""
        ;只按系统 ANSI（中文 GBK）反推，避免把正常中文/日文误转成问号
        for cp in ["CP936"]
        {
            try
            {
                size := StrLen(cur) * 4 + 32
                buf := Buffer(size, 0)
                StrPut(cur, buf, size, cp)
                cand := StrGet(buf, "UTF-8")
            }
            catch
                continue
            if cand && cand != cur && !InStr(cand, Chr(0xFFFD)) && !RegExMatch(cand, "[\x00-\x08\x0B\x0C\x0E-\x1F]")
            {
                fixed := cand
                break
            }
        }
        if !fixed
            break
        cur := fixed
    }
    return cur
}

PasswordIsSane(p)
{
    if !p || Trim(p) = ""
        return false
    if StrLen(p) > 256
        return false
    if InStr(p, Chr(0xFFFD))
        return false
    if RegExMatch(p, "[\x00-\x08\x0B\x0C\x0E-\x1F]")
        return false
    for marker in ["锟斤拷", "烫烫烫", "屯屯屯", "ï»¿", "â€", "Ã¤", "Ã©"]
        if InStr(p, marker)
            return false
    if RegExMatch(p, "^\?+$")
        return false
    return true
}

;按 [password]/[passwordSort] 一次性读取，限制数量并修复乱码
ReadPasswordSection(path)
{
    static maxPasswords := 2000
    res := { values: [], counts: Map(), changed: false, total: 0 }
    if !FileExist(path)
        return res

    ;按 ini 实际编码读取，不能把 GBK 文件当 UTF-8 解析，否则中文密码会坏
    text := ReadTextFileAuto(path)
    if !text
        return res

    section := ""
    kept := []
    seen := Map()
    oldCounts := Map()
    for line in StrSplit(text, "`n", "`r")
    {
        if RegExMatch(line, "^\s*\[(.*?)\]\s*$", &m)
        {
            section := Trim(m[1])
            continue
        }
        if section = "passwordSort" && RegExMatch(line, "^\s*(\d+)\s*=(.*)$", &m)
        {
            oldCounts[Integer(m[1])] := m[2]
            continue
        }
        if section != "password" || !RegExMatch(line, "^\s*(\d+)\s*=(.*)$", &m)
            continue

        res.total++
        raw := m[2]
        p := RepairMojibakeText(raw)
        if p != raw
            res.changed := true

        if !PasswordIsSane(p) || seen.Has(p) || kept.Length >= maxPasswords
        {
            res.changed := true
            continue
        }
        seen[p] := true
        kept.Push([Integer(m[1]), p])
    }

    for i, item in kept
    {
        if item[1] != i
            res.changed := true
        res.values.Push(item[2])
        res.counts[i] := oldCounts.Has(item[1]) ? oldCounts[item[1]] : 0
    }
    if res.values.Length != res.total
        res.changed := true
    return res
}

;启动时修复密码库：先备份原 ini，再重写 password/passwordSort
RepairPasswordDatabase()
{
    path := ini.path
    if !FileExist(path)
        return

    info := ReadPasswordSection(path)
    if !info.changed
        return

    backup := path ".passwordbak_" FormatTime(A_Now, "yyyyMMdd_HHmmss")
    try FileCopy(path, backup, 0)
    catch
        return

    try IniDelete(path, "password")
    try IniDelete(path, "passwordSort")
    for i, p in info.values
        IniWrite(p, path, "password", i)
    for i, c in info.counts
        IniWrite(c, path, "passwordSort", i)
}

;导入文本/旧 ini 时自动识别 UTF-8（含 BOM）和 ANSI/UTF-16
ReadTextFileAuto(path)
{
    if !FileExist(path)
        return ""

    try
    {
        f := FileOpen(path, "r")
        b := Buffer(3, 0)
        f.RawRead(b, 3)
        f.Close()
    }
    catch
        return ""

    b0 := NumGet(b, 0, "UChar")
    b1 := NumGet(b, 1, "UChar")
    b2 := NumGet(b, 2, "UChar")
    if (b0 = 0xEF && b1 = 0xBB && b2 = 0xBF)
        return FileRead(path, "UTF-8")
    if (b0 = 0xFF && b1 = 0xFE) || (b0 = 0xFE && b1 = 0xFF)
        return FileRead(path)

    try u := FileRead(path, "UTF-8")
    if (u != "" && !InStr(u, Chr(0xFFFD)) && RegExMatch(u, "[^\x00-\x7F]"))
        return u
    return FileRead(path, "CP0")
}

ParseIniPasswordValues(text)
{
    arr := []
    section := ""
    for line in StrSplit(text, "`n", "`r")
    {
        if RegExMatch(line, "^\s*\[(.*?)\]\s*$", &m)
        {
            section := Trim(m[1])
            continue
        }
        if section = "password" && RegExMatch(line, "^\s*\d+\s*=(.*)$", &m)
            arr.Push(m[1])
    }
    return arr
}

IniCreate()
{
    iniExist := FileExist(ini.path)
    version := ini.version
    VersionsCompare(num) => !iniExist || version < num

    if !iniExist
    {
        ini.setWrite("zipDir", "%SmartZipDir%\7-zip")
        ini.setWrite("icon", A_IsCompiled ? "%SmartZipDir%\SmartZip.exe" : "%SmartZipDir%\ico.ico")
        ini.setWrite("nesting", 1)
        ini.setWrite("nestingMuilt", 0)
        ini.setWrite("partSkip", 1)
        ini.setWrite("delSource", 0)
        ini.setWrite("delWhenHasPass", 0)
        ini.setWrite("autoAddPass", 0)
        ini.setWrite("resultNotify", 1)
        ini.setWrite("openFolderAfter", 0)
        ini.setWrite("autoUpdate", 1)
        ini.setWrite("dynamicPassSort", 1)
        ini.setWrite("autoRemovePass", 0)
        ini.setWrite("targetDir")
        ini.setWrite("test", 0)
        ini.setWrite("successPercent", 90)
        ini.setWrite("logLevel", 0)
        ini.setWrite("cmdLog", 0)
        ini.setWrite("hideRunSize", 10)
        ini.setWrite("parallel", 0)
        ini.setWrite("copyTo", 0)
        ini.setWrite("copyToDir")
        ini.setWrite("delAfterCopy", 0)
        ini.setWrite("copyCancelCleanup", 1)
        ini.setWrite("winrarFallback", 1)
        ini.setWrite("winrarDir")
        ini.setWrite("bsdtarFallback", 1)
        ini.setWrite("bsdtarExe", "%SmartZipDir%\tar.exe")
        ini.setWrite("logMax", 100)
        ini.setWrite("mojibakeFix", 1)
        ini.setWrite("mojibakeExe", "%SmartZipDir%\日文乱码处理软件.exe")

        ini.Write(0, "addDir2Pass", "set")

        ini.Write(, 1, "password")

        ini.setWrite("openZipName", "用7-Zip打开")
        ini.setWrite("unZipName", "智能解压")
        ini.setWrite("unZipCPName", "手动指定代码页解压")
        ini.setWrite("panelName", "打开SmartZip控制面板")
        ini.setWrite("addZipName", "压缩")

        ini.Write("zip", 1, "ext")
        ini.Write("rar", 2)
        ini.Write("7z", 3)
        ini.Write("001", 4)
        ini.Write("cab", 5)
        ini.Write("bz2", 6)
        ini.Write("gz", 7)
        ini.Write("gzip", 8)
        ini.Write("tar", 9)

        ini.Write("^\d+$", 1, "extExp")
        ini.Write("zi", 2)
        ini.Write("7", 3)
        ini.Write("z", 4)

        ini.Write("iso", 1, "extForOpen")
        ini.Write("apk", 2)
        ini.Write("wim", 3)
        ini.Write("exe", 4)

        ini.Write("mp+3<--->mp3", 1, "renameExt")

        ini.Write("666666<--->", 1, "renameName")

        ini.Write("^[ 	]+<--->", 1, "renameExp")
        ini.Write("[ 	]+$<--->", 2)

        ini.Write(, 1, "excludeExt")

        ini.Write(, 1, "excludeName")

        ini.Write(, 1, "deleteExp")

        ini.setWrite("openAdd", '.zip" -tzip -mx=0 -aou -ad')
        ini.setWrite("add", '.zip"')

        ini.Write("Wrong password<--->1", 1, "unZipCheckError")
        ini.Write("Cannot open encrypted archive<--->1", 2)
        ini.Write("No files to process<--->1", 3)
        ini.Write("ERROR:<--->10", 4)

        ini.Write(, 1, "unZipCheckErrorExp")

        ; ini.Write("Errors: 1<--->1", 1, "unZipCheckErrorContinueExP")
        ; ini.Write("Data Error :<--->1", 2)
        ; ini.Write("Cannot open the file as archive<--->1", 3)

        ini.Write("Everything is Ok<--->1", 1, "unZipCheckSuccess")

        ini.Write(, 1, "unZipCheckSuccessExp")

        ini.Write("Errors: 1<--->1", 1, "openZipCheckError")
        ini.Write("ERROR:<--->1", 2)

        ini.Write(, 1, "openZipCheckErrorExp")

        ini.Write("Enter password (will not be echoed):<--->1", 1, "openZipCheckSuccess")	;需要输入密码则可能是压缩文件

        ini.Write("\d*-\d*-\d* *\d*:\d*:\d* *\d* *\d* *(\d*) files(, (\d*) folders)?<--->1", 1, "openZipCheckSuccessExp")	;多少个文件多少个文件夹则可能是压缩文件
    }

    if iniExist
    {
        if ini.Read("resultNotify", , "set") = ""
            ini.setWrite("resultNotify", 1)
        if ini.Read("openFolderAfter", , "set") = ""
            ini.setWrite("openFolderAfter", 0)
        if ini.Read("autoUpdate", , "set") = ""
            ini.setWrite("autoUpdate", 1)
        if ini.Read("parallel", , "set") = ""
            ini.setWrite("parallel", 0)
        if ini.Read("copyTo", , "set") = ""
            ini.setWrite("copyTo", 0)
        if ini.Read("copyToDir", , "set") = ""
            ini.setWrite("copyToDir")
        if ini.Read("delAfterCopy", , "set") = ""
            ini.setWrite("delAfterCopy", 0)
        if ini.Read("copyCancelCleanup", , "set") = ""
            ini.setWrite("copyCancelCleanup", 1)
        if ini.Read("winrarFallback", , "set") = ""
            ini.setWrite("winrarFallback", 1)
        if ini.Read("winrarDir", , "set") = ""
            ini.setWrite("winrarDir")
        if ini.Read("bsdtarFallback", , "set") = ""
            ini.setWrite("bsdtarFallback", 1)
        if ini.Read("bsdtarExe", , "set") = ""
            ini.setWrite("bsdtarExe", "%SmartZipDir%\tar.exe")
        if ini.Read("logMax", , "set") = ""
            ini.setWrite("logMax", 100)
        if ini.Read("mojibakeFix", , "set") = ""
            ini.setWrite("mojibakeFix", 1)
        if ini.Read("openZipName", , "menu") = ""
            ini.setWrite("openZipName", "用7-Zip打开")
        if ini.Read("unZipName", , "menu") = ""
            ini.setWrite("unZipName", "智能解压")
        if ini.Read("unZipCPName", , "menu") = ""
            ini.setWrite("unZipCPName", "手动指定代码页解压")
        if ini.Read("addZipName", , "menu") = ""
            ini.setWrite("addZipName", "压缩")
        if ini.Read("panelName", , "menu") = ""
            ini.setWrite("panelName", "打开SmartZip控制面板")
        if ini.Read("mojibakeExe", , "set") = ""
            ini.setWrite("mojibakeExe", "%SmartZipDir%\日文乱码处理软件.exe")
        mi := ini.Read("mojibakeExe", , "set")
        if mi
        {
            mi2 := ToSmartZipPath(mi)
            if mi2 != mi
                ini.setWrite("mojibakeExe", mi2)
        }
    }

    EnsureIniCoreDefaults()

    if !iniExist || version != buildVersion
        ini.setWrite("version", buildVersion)
}

EnsureIniCoreDefaults()
{
    ;旧版/下载版 ini 可能只有 [set]，缺少扩展名和命令行判断规则，补齐但不覆盖已有配置
    if ini.Read(1, , "ext") = ""
    {
        exts := ["zip", "rar", "7z", "001", "cab", "bz2", "gz", "gzip", "tar"]
        for i, e in exts
            ini.Write(e, i, "ext")
    }
    if ini.Read(1, , "extExp") = ""
    {
        for i, e in ["^\d+$", "zi", "7", "z"]
            ini.Write(e, i, "extExp")
    }
    if ini.Read(1, , "extForOpen") = ""
    {
        for i, e in ["iso", "apk", "wim", "exe"]
            ini.Write(e, i, "extForOpen")
    }
    if ini.Read(1, , "unZipCheckError") = ""
    {
        for i, e in ["Wrong password<--->1", "Cannot open encrypted archive<--->1", "No files to process<--->1", "ERROR:<--->10"]
            ini.Write(e, i, "unZipCheckError")
    }
    if ini.Read(1, , "unZipCheckSuccess") = ""
        ini.Write("Everything is Ok<--->1", 1, "unZipCheckSuccess")
    if ini.Read(1, , "openZipCheckError") = ""
    {
        ini.Write("Errors: 1<--->1", 1, "openZipCheckError")
        ini.Write("ERROR:<--->1", 2, "openZipCheckError")
    }
    if ini.Read("add", , "7z") = ""
        ini.Write('.zip"', "add", "7z")
    if ini.Read("openAdd", , "7z") = ""
        ini.Write('.zip" -tzip -mx=0 -aou -ad', "openAdd", "7z")

    if ini.Read(1, , "openZipCheckSuccess") = ""
    {
        ini.Write("Enter password (will not be echoed):<--->1", 1, "openZipCheckSuccess")
        ini.Write("\d*-\d*-\d* *\d*:\d*:\d* *\d* *\d* *(\d*) files(, (\d*) folders)?<--->1", 2, "openZipCheckSuccess")
    }
}