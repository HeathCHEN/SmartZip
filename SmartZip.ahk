;@Ahk2Exe-SetName         SmartZip
;@Ahk2Exe-SetDescription  7-zip的功能扩展
;@Ahk2Exe-SetCopyright    Copyright (c) since 2022
;@Ahk2Exe-SetCompanyName  viv
;@Ahk2Exe-SetOrigFilename SmartZip.exe
;@Ahk2Exe-SetMainIcon     ico.ico
;@Ahk2Exe-SetFileVersion 4.10.27.0
;@Ahk2Exe-SetProductVersion 4.10.27
;@Ahk2Exe-ExeName SmartZip.exe
buildVersion := 38
MainVersion := "4.10.27"
;Msgbox FormatTime(A_Now, "yyyy/M/d H:m:s")
buileTime := "2026/12/08 03:00:00"
app := "SmartZip"
#SingleInstance off
#NoTrayIcon
#Include ui\SettingsPanel.ahk
#Include ui\ArchivePreview.ahk
#Include NetworkCopy.ahk
#Include PasswordVault.ahk
#Include ProbeCache.ahk

ini.Init(A_ScriptDir "\" app ".ini")
ini.WithWriteLock(IniCreate)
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
    currentLog := ""
    logMax := 100
    logStamp := ""
    liveOwners := Map()
    vaultProtected := false
    vaultCredential := 0

    __New(sevenZipDir)
    {
        this.now := A_TickCount
        this.exitCode := -1
        this.setShow := false
        this.settingsPanel := ""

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
        this.commandOptions := { args: [], values: Map(), renames: Map(), excludes: [] }

        ;内部参数：并行解压时由主进程传给后台工作进程，普通用户无需关心
        this.worker := false
        this.resultPath := ""
        this.commandReportPath := ""
        this.childReportPath := ""
        this.defaultDirOverride := ""
        this.queuedTaskId := ""
        i := argsArr.Length
        while i >= 1
        {
            v := argsArr[i]
            if v = "--sz-worker"
                this.worker := true, argsArr.RemoveAt(i)
            else if SubStr(v, 1, 12) = "--sz-result="
                this.resultPath := SubStr(v, 13), argsArr.RemoveAt(i)
            else if SubStr(v, 1, 12) = "--sz-report="
                this.childReportPath := SubStr(v, 13), argsArr.RemoveAt(i)
            else if SubStr(v, 1, 17) = "--sz-default-dir="
                this.defaultDirOverride := SubStr(v, 18), argsArr.RemoveAt(i)
            else if v ~= "^--sz-task=[0-9A-Fa-f-]{36}$"
                this.queuedTaskId := SubStr(v, 11), argsArr.RemoveAt(i)
            else if RegExMatch(v, "^--sz-code-page=(\d+)$", &page)
                this.codePage := " -mcp=" page[1], argsArr.RemoveAt(i)
            i--
        }
        if !argsArr.Length
            ExitApp(2)

        interactiveCodePage := argsArr[1] = "xc"
        if interactiveCodePage
            argsArr.RemoveAt(1)
        if !argsArr.Length
            ExitApp(2)

        if RegExMatch(argsArr[1], "^(?:[xoa]|copy|preview)$")
            this.to := argsArr[1], argsArr.RemoveAt(1)	;根据第一个传入参数决定动作
        else
            this.to := "x"

        try
        {
            this.ParseCommandOptions(argsArr)
            if this.to = "copy" && !this.commandOptions.values.Has("to")
                throw ValueError("copy 需要 --to=目标文件夹。")
            if this.commandOptions.values.Has("layout") && this.commandOptions.values.Has("folder")
                throw ValueError("--layout 与 --folder 任选其一。")
            if this.commandOptions.values.Has("folder-name") && (this.commandOptions.values.Has("layout") || this.commandOptions.values.Has("folder"))
                throw ValueError("--folder-name 已指定结果文件夹名称。")
        }
        catch as err
        {
            try FileAppend("SmartZip: " err.Message "`n", "**", "UTF-8-RAW")
            ExitApp(2)
        }
        if this.commandOptions.values.Has("code-page")
            this.codePage := " -mcp=" this.commandOptions.values["code-page"]
        else if interactiveCodePage
            SetCodePage()

        argsArr := this.JoinSplitPaths(argsArr)
        this.arr := []
        for i in argsArr
        {
            if FileExist(i)
                loop files RTrim(i, "\"), "DF"
                    this.arr.Push(A_LoopFileFullPath)
            else if this.commandReportPath || this.childReportPath || this.to = "copy"
            {
                try FileAppend("SmartZip: 输入路径不存在：" i "`n", "**", "UTF-8-RAW")
                ExitApp(2)
            }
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
        this.logMax := Max(1, Integer(ini.logMax || 100))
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
        this.passProbe := 1
        this.passProbeThreads := 0
        this.passDictFile := ""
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

        this.vaultProtected := PasswordVault.HasSection(ReadTextFileAuto(ini.path))
        this.vaultCredential := 0
        this.vaultPrompted := false
        this.cmdLog := ini.cmdLog && !this.vaultProtected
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
            ini.ReadLoop("codepage", customPages := [])
            result := SmartZipWindowConnection.Prompt("codepage", "options", customPages*)
            if !result.Has(2) || result[1] != "ok"
                return
            if result[2] != ""
                this.codePage := " -mcp=" result[2]
            result.RemoveAt(1, 2)
            for i, value in result
                if ini.Read(i, "", "codepage") != value
                    ini.Write(value, i, "codepage")
            loop
            {
                index := result.Length + A_Index
                if !ini.Read(index, "", "codepage")
                    break
                ini.Delete("codepage", index)
            }
        }
    }

    ;兼容未加引号的命令行：把被空格拆开的路径重新拼成一个存在的路径。
    JoinSplitPaths(args)
    {
        if args.Length < 2
            return args
        joined := []
        i := 1
        while i <= args.Length
        {
            value := args[i]
            if !FileExist(value)
            {
                combined := value
                j := i
                while j < args.Length
                {
                    j++
                    combined .= " " args[j]
                    if FileExist(combined)
                    {
                        value := combined
                        i := j
                        break
                    }
                }
            }
            joined.Push(value)
            i++
        }
        return joined
    }

    ParseCommandOptions(args)
    {
        static extraction := Map("nested", "off|single|top|all", "folder", "on|off", "notify", "on|off",
            "open-folder", "on|off", "mojibake", "on|off", "source", "keep|delete|delete-if-password",
            "copy-source", "keep|delete", "fallback", "none|bsdtar|winrar|both", "rules", "on|off",
            "layout", "smart|archive-name|archive-file-name|direct", "folder-name", "", "output", "", "result", "",
            "copy-to", "", "code-page", "", "as-ext", "", "rename-ext", "", "exclude-ext", "", "exclude-name", "", "parallel", "")
        static compression := Map("format", "zip|7z", "level", "", "output", "", "name", "", "result", "")
        static copying := Map("to", "", "result", "")
        static extension := "[a-zA-Z0-9_+\-]{1,24}"
        allowed := this.to = "x" ? extraction : this.to = "a" ? compression : this.to = "copy" ? copying
            : this.to = "preview" ? Map("code-page", "") : Map()
        options := this.commandOptions
        while args.Length && SubStr(args[1], 1, 2) = "--"
        {
            arg := args.RemoveAt(1)
            if arg = "--"
                return
            if !RegExMatch(arg, '^--([a-z-]+)=([^"\x00-\x1F]+)$', &m) || !allowed.Has(m[1])
                throw ValueError("无效的命令参数：" arg)
            key := m[1], value := m[2], choices := allowed[key]
            if choices
            {
                value := StrLower(value)
                if !InStr("|" choices "|", "|" value "|") || InStr(value, "|")
                    throw ValueError("--" key " 可选值：" choices)
            }
            switch key
            {
                case "output", "copy-to", "to":
                    special := (key = "copy-to" && value = "off") || (key = "output" && this.to = "x" && value = "source")
                    if !special && !this.IsTaskPath(value)
                        throw ValueError("--" key " 需要绝对文件夹路径。")
                    if !special && key = "output" && !DirExist(value)
                        throw ValueError("输出文件夹不存在：" value)
                case "folder-name", "name":
                    if !this.ValidOutputName(value)
                        throw ValueError("--" key " 需要有效的单个文件名或文件夹名。")
                case "result":
                    SplitPath(value, , &parent, &ext)
                    if !this.IsTaskPath(value) || ext != "json" || !DirExist(parent) || FileExist(value)
                        throw ValueError("--result 需要尚不存在的 .json 绝对路径，且父目录须已存在。")
                    this.commandReportPath := value
                    continue
                case "code-page":
                    if !(value ~= "^[1-9]\d{0,4}$") || value > 65535 || !DllCall("IsValidCodePage", "UInt", Integer(value), "Int")
                        throw ValueError("--code-page 需要有效的代码页编号，例如 936。")
                case "as-ext", "exclude-ext":
                    value := StrLower(LTrim(value, "."))
                    if !(value ~= (key = "as-ext" ? "^" extension "(?:\." extension ")?$" : "^" extension "$"))
                        throw ValueError("无效的扩展名：" value)
                    if key = "exclude-ext"
                        options.excludes.Push('"-x!*.' value '"')
                case "rename-ext":
                    if !RegExMatch(value, "^\.?" "(" extension "):\.?(" extension ")$", &rule)
                        throw ValueError("--rename-ext 用法：旧后缀:新后缀。")
                    options.renames[StrLower(rule[1])] := StrLower(rule[2])
                case "exclude-name":
                    if value ~= '[*?<>:/\\|]'
                        throw ValueError("--exclude-name 需要文件名中的普通文字。")
                    options.excludes.Push('"-x!*' value '*"')
                case "level":
                    if !(value ~= "^[0-9]$")
                        throw ValueError("--level 需要 0 到 9 的整数。")
                case "parallel":
                    if !(value ~= "^\d{1,2}$") || value > 64
                        throw ValueError("--parallel 需要 0 到 64 的整数。")
            }
            options.values[key] := value
            options.args.Push("--" key "=" value)
        }
        for arg in args
            if arg ~= "^--[a-z-]+=" && !FileExist(arg)
                throw ValueError("选项应写在文件路径之前：" arg)
    }

    ValidOutputName(name)
    {
        return !(name ~= 'i)[<>:"/\\|?*]|[ .]$|^(?:con|prn|aux|nul|conin\$|conout\$|com[0-9¹²³]|lpt[0-9¹²³])\s*(?:\.|$)')
    }

    Exec()
    {
        if this.to = "preview"
        {
            ArchivePreview(this).Show()
            return
        }

        ;每次执行前重置结果，允许设置界面拖入文件后重复使用同一个实例
        this.failures := []
        this.skips := []
        this.outputs := []
        this.usedPasses := []
        this.resultPasswords := Map()
        this.taskPassword := ""
        this.copied := Map()
        this.copiedTo := Map()
        this.copySkipped := Map()
        this.deletedAfterCopy := Map()
        this.archiveCopyDecision := ""
        this.successCount := 0
        this.extractedFolder := ""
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
        this.completedEntry := ""
        this.commandTasks := []
        reportsResult := this.commandReportPath || this.childReportPath
        notify := this.commandOptions.values.Get("notify", reportsResult ? "off" : "")

        if !(this.to = "x" && this.muilt && !this.worker)
            this.BeginLog()

        executionError := ""
        try
        {
            if this.to = "x"
            {
                this.parallel := Max(0, Integer(ini.parallel || 0))
                this.passProbe := ini.passProbe = "" ? 1 : Integer(ini.passProbe)
                this.passProbeThreads := Max(0, Integer(ini.passProbeThreads || 0))
                this.passDictFile := RelativePath(ini.passDictFile || "")
                this.resultNotify := ini.resultNotify = "" ? 1 : Integer(ini.resultNotify)
            }
            switch this.to
            {
                case "x":
                    if this.muilt && !this.worker
                        this.SpawnIndependent()
                    else
                        this.Unzip()
                case "o": this.OpenZip()
                case "a": this.CreateZip()
                case "copy": this.CopyCommand()
                default:this.Unzip()
            }
        }
        catch as err
        {
            ToolTip()
            this.PassGuiClose()
            this.AddFailure("", "程序异常：" err.Message)
            executionError := err.Message
        }
        finally
            this.FinishTask()
        commandExit := reportsResult ? this.WriteCommandReport() : 0
        if this.to = "copy" && !this.commandReportPath && (!this.completedEntry || this.completedEntry.result != "成功")
            commandExit := 1
        if executionError && !this.worker && notify != "off"
            MsgBox("处理任务时发生异常：`n`n" executionError, app " - 任务失败", "IconX")

        ;结果已经写回磁盘，主动让资源管理器刷新目标文件夹，免得用户还要手动 F5
        if !this.multiSpawned
        {
            if this.to = "a"
                this.RefreshExplorer(A_WorkingDir)
            else if this.defaultDir
                this.RefreshExplorer(this.defaultDir)
        }

        ;解压结束后统一给一个结果通知，包含最终走到哪一步
        if !this.worker && this.to = "x" && !this.multiSpawned && !executionError && notify != "off"
        {
            if this.resultNotify
                this.ShowResultNotify()
            else if this.failures.Length
                this.ShowFailures()
            else if this.skips.Length && !this.successCount
                this.ShowSkipsOnly()
        }

        ;按设置打开产物所在的文件夹：
        ;复制成功时打开复制去向，否则打开解压去向
        if !this.worker && this.to = "x" && this.openFolderAfter && this.successCount > 0
        {
            openDir := this.extractedFolder ? this.extractedFolder : this.defaultDir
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

        if this.vaultProtected && this.settingsLoaded
        {
            this.vaultCredential := 0
            this.password := []
            if this.dynamicPassSort || this.autoAddPass
                this.dynamicPassArr := [], this.passwordMap := Map(), this.loadedPasswordValues := Map()
        }

        if this.cmdHide && !this.guiShow && !this.worker && !this.multiSpawned && notify != "off"
        {
            ToolTip("处理完成")
            Sleep(2000)
            ToolTip()
        }
        if !this.setShow
            ExitApp(commandExit)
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
                this.index := A_Index

            this.temp := tmpDir := "C:\SZ_" A_Now "_" DllCall("GetCurrentProcessId") "_" A_TickCount
            count := 0

            this.currentSize := FileGetSize(i)
            hideBool := this.currentSize / 1024 / 1024 < this.hideRunSize

            part := this.IsPart(i)
            if this.partSkip && !part
            {
                this.AddSkip(i, "不是第一卷分卷，已跳过")
                this.AddStep("跳过: 不是第一卷分卷")
                continue
            }

            if this.muilt && !this.guiShow && !hideBool
                this.Gui()

            if this.addDir2Pass
                SplitPath(i, , &dir), this.password.Push(RegExReplace(dir, ".+\\"))
            this.failReason := ""
            this.lastErrorLine := ""
            this.MarkStage("解压")
            aliasPath := ""
            extractedPassword := ""
            try
            {
                if !loopPath && (asExt := this.commandOptions.values.Get("as-ext", ""))
                {
                    if part != -1
                        throw ValueError("指定后缀适用于单卷压缩包。请保留分卷的文件名并从第一卷解压。")
                    aliasPath := this.CreateArchiveAlias(i, asExt)
                }
                zipx(aliasPath ? aliasPath : i, i)
            }
            finally
            {
                if aliasPath
                {
                    SplitPath(aliasPath, , &aliasFolder)
                    try FileDelete(aliasPath)
                    try DirDelete(aliasFolder)
                }
                if this.addDir2Pass
                    this.password.Pop()
            }

            if !DirExist(tmpDir)	;密码错误以及未输入正确密码
            {
                if this.failReason
                    this.AddFailure(i, this.failReason)
                else
                    this.AddFailure(i, "未能解压出任何文件（可能是密码错误、格式不支持或压缩包已损坏）")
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
            if !count
            {
                this.AddFailure(i, this.failReason ? this.failReason : "解压完成但没有得到任何文件")
                this.RecycleItem(tmpDir, A_LineNumber, true)
                continue
            }

            this.AddStep("输出: " this.FileCount(tmpDir) " 个文件 / " this.DirSize(tmpDir) " 字节")

            if !loopPath && this.outputLayout = "direct"
            {
                MoveDirectOutputs(i, tmpDir)
                this.CopyOutputs()
                continue
            }

            notDir := 0
            loop files tmpDir "\*.*", "FR"
            {
                if !DirExist(A_LoopFileFullPath)
                    notDir++ , souceFile2 := A_LoopFileFullPath
                if notDir = 2
                    break
            }

            archiveFolder := ""
            if !loopPath && (this.outputLayout != "smart" || this.outputFolderName)
            {
                archiveFolder := this.CreateArchiveOutputFolder(i, A_WorkingDir, this.outputLayout, this.outputFolderName)
                if !archiveFolder
                {
                    this.AddFailure(i, "无法创建同名文件夹：" A_WorkingDir)
                    continue
                }
            }

            singleItem := this.IsSingleOutput(count, notDir)
            if singleItem
            {
                ; 单个文件夹包含单个文件时，沿用智能解压的单文件产物。
                source := notDir = count ? souceFile2 : souceFile
                isDir := DirExist(source)
                SplitPath(source, &name, , &ext)
                dest := (archiveFolder ? archiveFolder : A_WorkingDir) "\" name
            }
            else
            {
                source := tmpDir
                isDir := true
                SplitPath(i, , , , &nameNoExt)
                dest := archiveFolder ? archiveFolder : A_WorkingDir "\" nameNoExt
            }

            outFile := this.MoveItem(source, dest, isDir, A_LineNumber, archiveFolder && !singleItem)
            if outFile = source
            {
                ; 只移除空目录，保留已经移动的产物。
                if archiveFolder
                    try DirDelete(archiveFolder)
                this.exitCode := -1
                this.AddFailure(i, "无法把解压结果移动到目标文件夹（可能权限不足、路径过长或目标被占用）")
                continue
            }

            this.AddStep("移动: " outFile)
            this.AddOutput(archiveFolder ? archiveFolder : outFile)
            if extractedPassword != ""
                this.taskPassword := extractedPassword
            if this.resultNotify && !this.worker && !this.vaultProtected && extractedPassword != ""
                this.resultPasswords[extractedPassword] := true
            if !loopPath
            {
                this.successCount++
                this.extractedFolder := archiveFolder
            }
            if singleItem
                this.RecycleItem(tmpDir, A_LineNumber, true)

            if !isDir
            {
                if this.nesting
                    UnZipNesting(outFile, ext)
            }
            else if this.nestingMuilt
                loop files outFile "\*.*", "F"
                    UnZipNesting(A_LoopFileFullPath, A_LoopFileExt)
            if !loopPath
                this.CopyOutputs()
        }

        if loopPath
            return

        if !this.worker || this.vaultProtected
            this.MaintainPasswords()
        if !this.worker
        {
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


        MoveDirectOutputs(archive, tempFolder)
        {
            items := [], moved := []
            loop files tempFolder "\*.*", "DF"
                items.Push(A_LoopFileFullPath)
            for source in items
            {
                SplitPath(source, &name)
                destination := this.MoveDirectItem(source, RTrim(this.defaultDir, "\") "\" name)
                if destination = source
                {
                    this.AddFailure(archive, "无法移动解压结果：" name)
                    continue
                }
                this.AddStep("移动: " destination)
                this.AddOutput(destination)
                moved.Push(destination)
            }
            try DirDelete(tempFolder)
            if moved.Length
                this.successCount++
            for path in moved
            {
                if DirExist(path)
                {
                    if items.Length = 1 && this.nestingMuilt
                        loop files path "\*.*", "F"
                            UnZipNesting(A_LoopFileFullPath, A_LoopFileExt)
                }
                else if (items.Length = 1 ? this.nesting : this.nestingMuilt)
                {
                    SplitPath(path, , , &ext)
                    UnZipNesting(path, ext)
                }
            }
        }

        ;执行解压
        zipx(path, originalPath)
        {
            this.PassGuiClose()
            this.AddStep("7-Zip 探测: " path)
            if this.logLevel
                this.log .= '`n#####`n' path '`n'

            pass := ""
            matchedPassword := ""
            this.continue := false
            this.error := false

            for i in this.password
            {
                if A_Index = 1
                {
                    this.isFile := this.isCmdReturn := false
                    this.needPass := 4
                    cmdArgs := '"' this.7z '" l -slt -bsp1  "' path '"'
                    if this.cmdLog
                        this.testLog .= '`n#####`n' cmdArgs '`n'
                    this.RunCmd(cmdArgs, , CheckEncrypted)

                    switch this.needPass
                    {
                        case 0: break
                        case 1:
                            this.EnsureTaskPasswordLibrary()
                            continue
                        case 2:
                        {
                            this.EnsureTaskPasswordLibrary()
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
                                    cmdArgs := '"' this.7z '" l -slt -bsp1 -p"' n '" "' path '"'
                                    this.RunCmd(cmdArgs, , CheckEncrypted)
                                    if this.cmdLog
                                        this.testLog .= '`n#####`n' cmdArgs '`n'
                                    if this.needPass = 1
                                    {
                                        this.error := 0
                                        matchedPassword := this.AddPass(n, loopPath != "")
                                        this.taskPassword := matchedPassword
                                        pass := ' -p"' matchedPassword '"'
                                        this.AddStep("密码匹配: 第 " idx " / " total " 个（7-Zip）")
                                        this.PassGuiClose()
                                        break 2
                                    }
                                }
                            }
                            this.PassGuiClose()
                        }
                        case 3:
                            if this.TryWinRAR(path, tmpDir, pass, &extractedPassword)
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

                ;并发试密码：同时跑多个 7z，命中或包异常时立即结束其余进程
                probe := this.FindPasswordParallel(path, this.password)

                if probe.continue
                {
                    this.continue := true
                    if this.TryWinRAR(path, tmpDir, pass, &extractedPassword)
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

                this.error := !probe.password
                if probe.password
                {
                    matchedPassword := this.AddPass(probe.password, loopPath != "")
                    this.taskPassword := matchedPassword
                    pass := ' -p"' matchedPassword '"'
                    this.AddStep("密码匹配: 7-Zip")
                }
                else if probe.reason
                    this.SetFail(probe.reason)
                break
            }

            if this.error && !this.failReason
                this.failReason := (this.needPass = 2) ? "压缩包已加密，但没有可用密码" : "密码错误或压缩包已损坏"

            if !this.needPass || !this.error	;密码正确或无需密码
            {
                this.Run7z(hideBool, 'x', path, '" -aou -o' tmpDir pass this.excludeArgs this.codePage, hideBool || this.guiShow, () => IsSuccess(), A_LineNumber)

                if IsSuccess()
                {
                    extractedPassword := matchedPassword
                    if part != -1
                        return
                    if loopPath
                        this.RecycleItem(path, A_LineNumber, true)
                    else
                        this.ScheduleSourceDelete(originalPath, pass, part, loopPath)
                }
                else if this.TryWinRAR(path, tmpDir, pass, &extractedPassword)
                {
                    FallbackSuccess()
                    return
                }
            } else
            {
                this.tryPasssword := ""
                if this.autoAddPass || (this.resultNotify && !this.worker)
                    SetTimer(TrackPass, 10)
                try this.Run7z(false, 'x', path, '" -aou -o' tmpDir this.excludeArgs this.codePage, , () => IsSuccess(), A_LineNumber)
                finally
                    SetTimer(TrackPass, 0), ToolTip()

                if this.autoAddPass && this.tryPasssword && this.exitCode != 255
                {
                    this.error := true
                    this.AddStep("验证手动输入的密码")
                    this.CheckCMD(, '"' this.7z '" t -bsp1 "' path '" -p"' this.tryPasssword '"')
                    if !this.error
                        matchedPassword := this.AddPass(this.tryPasssword, loopPath != "")
                }
                else if this.exitCode = 0
                    matchedPassword := this.tryPasssword

                success := IsSuccess()
                if success
                {
                    extractedPassword := matchedPassword
                    if matchedPassword != ""
                        this.taskPassword := matchedPassword
                }
                if success && part = -1
                {
                    if loopPath
                        this.RecycleItem(path, A_LineNumber, true)
                    else if this.delSource || this.delWhenHasPass
                        this.ScheduleSourceDelete(originalPath, "manual", part, loopPath)	;密码错误需手动输入密码
                }
                else if !success && this.TryWinRAR(path, tmpDir, pass, &extractedPassword)
                {
                    FallbackSuccess()
                    return
                }
            }

            FallbackSuccess()
            {
                if this.needPass = 0
                    extractedPassword := ""
                if extractedPassword != ""
                    this.taskPassword := extractedPassword
                if part != -1
                    return
                if loopPath
                    this.RecycleItem(path, A_LineNumber, true)
                else
                    this.ScheduleSourceDelete(originalPath, pass, part, loopPath)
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

                    if this.autoAddPass && this.tryPasssword && !this.vaultProtected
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
            rules := this.outputRules

            if (isDir := DirExist(path)) && this.fileSystemObject.GetFolder(path).Size = 0	;空文件夹
                return this.RecycleItem(path, A_LineNumber)

            SplitPath(path, &name, &dir)

            for i in rules.deleteExp
                if name ~= i
                {
                    this.AddStep("删除: " path "（匹配 deleteExp）")
                    return this.RecycleItem(path, A_LineNumber)
                }

            name := this.RenameOutputName(name, isDir, this.renameExtMap, rules, () => this.IsArchiveFile(path))

            if path != dir "\" name
            {
                this.MarkStage("改名")
                this.AddStep("renameExt: " path " -> " dir "\" name)
                this.MoveItem(path, dir "\" name, isDir, A_LineNumber)
            }
        }

    }

    CreateArchiveAlias(path, ext)
    {
        SplitPath(path, , , &originalExt, &nameNoExt)
        if ext = originalExt
            return ""
        folder := A_Temp "\SmartZip-archive-" DllCall("GetCurrentProcessId", "UInt") "-" A_TickCount
        if !DllCall("CreateDirectoryW", "Str", folder, "Ptr", 0, "Int")
            throw OSError()
        aliasPath := folder "\" nameNoExt "." ext
        try
        {
            if !this.CreateHardLink(aliasPath, path)
                FileCopy(path, aliasPath)
            this.AddStep("按后缀 ." ext " 读取: " path)
            return aliasPath
        }
        catch
        {
            try FileDelete(aliasPath)
            try DirDelete(folder)
            throw
        }
    }

    MojibakeExePath()
    {
        v := RelativePath(ini.mojibakeExe)
        ; 旧版 ini 可能把中文名存成了 ?，这种情况回退到默认路径
        if InStr(v, "?", , SubStr(v, 1, 4) = "\\?\" ? 5 : 1)
            v := RelativePath(ini.map.mojibakeExe[1])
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
        this.extractToSameNameFolder := ini.extractToSameNameFolder = "1"
        this.succesSpercent := ini.successPercent
        this.autoRemovePass := ini.autoRemovePass
        this.passProbe := ini.passProbe = "" ? 1 : Integer(ini.passProbe)
        this.passProbeThreads := Max(0, Integer(ini.passProbeThreads || 0))
        this.passDictFile := RelativePath(ini.passDictFile || "")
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

        options := this.commandOptions
        values := options.values
        this.outputRules := { renameName: Map(), renameExp: Map(), deleteExp: [] }
        this.renameExtMap := Map()
        useRules := values.Get("rules", "on") = "on"
        if useRules
        {
            ini.ReadLoop("renameExt", this.renameExtMap, , true)
            ini.ReadLoop("renameName", this.outputRules.renameName, , true)
            ini.ReadLoop("renameExp", this.outputRules.renameExp, , true)
            ini.ReadLoop("deleteExp", this.outputRules.deleteExp)
        }
        for from, to in options.renames
            this.renameExtMap[from] := to
        if values.Has("nested")
        {
            nested := values["nested"]
            this.nesting := nested = "single" || nested = "all"
            this.nestingMuilt := nested = "top" || nested = "all"
        }
        if values.Has("source")
        {
            this.delSource := values["source"] = "delete"
            this.delWhenHasPass := values["source"] = "delete-if-password"
        }
        if values.Has("copy-to")
        {
            this.copyTo := values["copy-to"] != "off"
            this.copyToDir := this.copyTo ? values["copy-to"] : ""
        }
        if values.Has("fallback")
        {
            fallback := values["fallback"]
            this.bsdtarFallback := fallback = "bsdtar" || fallback = "both"
            this.winrarFallback := fallback = "winrar" || fallback = "both"
        }
        if values.Has("parallel")
            this.parallel := Integer(values["parallel"])
        for key, prop in Map("folder", "extractToSameNameFolder", "notify", "resultNotify", "open-folder", "openFolderAfter",
            "mojibake", "mojibakeFix", "copy-source", "delAfterCopy")
            if values.Has(key)
                this.%prop% := values[key] = (key = "copy-source" ? "delete" : "on")
        if (this.commandReportPath || this.childReportPath) && !values.Has("notify")
            this.resultNotify := false
        this.outputLayout := values.Get("layout", this.extractToSameNameFolder ? "archive-name" : "smart")
        this.outputFolderName := values.Get("folder-name", "")

        targetDir := values.Get("output", ini.targetDir)
        if values.Has("output") && targetDir = "source"
            targetDir := this.defaultDir
        if targetDir
            targetDir := targetDir ~= "i)^[a-z]:\\$" ? targetDir : RTrim(targetDir, "\")

        this.addDir2Pass := ini.Read("addDir2Pass", , "set")

        if values.Has("output") && !DirExist(targetDir)
            throw Error("输出文件夹不可用：" targetDir)
        if targetDir && DirExist(targetDir)
            SetWorkingDir(this.defaultDir := targetDir)

        text := ReadTextFileAuto(ini.path)
        if PasswordVault.HasSection(text)
            this.vaultProtected := true, this.cmdLog := false
        this.password := ["", "", this.FormatPassword(A_Clipboard)]

        this.excludeArgs := this.ExcludeArguments(useRules, options.excludes)

        if this.dynamicPassSort || this.autoAddPass
        {
            this.dynamicPassArr := []
            this.passwordMap := Map()
            this.loadedPasswordValues := Map()
        }
        if !this.vaultProtected
            this.LoadTaskPasswords(ParsePasswordLibrary(text))

        this.fileSystemObject := ComObject("Scripting.FileSystemObject")
        this.FindWinRAR()
        this.settingsLoaded := true
    }

    LoadTaskPasswords(info)
    {
        this.password[2] := info.lastPass
        for i, password in info.values
        {
            this.password.Push(password)
            if this.dynamicPassSort || this.autoAddPass
            {
                this.passwordMap[password] := i
                this.loadedPasswordValues[password] := true
                this.dynamicPassArr.Push([password, info.counts[i]])
            }
        }
    }

    EnsureTaskPasswordLibrary()
    {
        if !this.vaultProtected || this.vaultPrompted
            return
        this.vaultPrompted := true
        try vault := PasswordVault.Read()
        catch as err
        {
            MsgBox(err.Message, "SmartZip - 密码库", "Icon!")
            return
        }
        if !vault
            return

        try info := PasswordVault.WithSessionUnlock(vault, () => this.UnlockTaskPasswordLibrary(vault))
        catch as err
        {
            MsgBox(err.Message, "SmartZip - 密码库", "Icon!")
            return
        }
        if !info
            return
        if this.addDir2Pass
            folderCandidate := this.password.Pop()
        this.LoadTaskPasswords(info)
        if IsSet(folderCandidate)
            this.password.Push(folderCandidate)
    }

    UnlockTaskPasswordLibrary(vault)
    {
        credential := PasswordVault.Remembered(vault)
        prompt := "解锁后，SmartZip 会尝试密码库中的记录。取消可跳过密码库。"
        loop
        {
            if !credential
            {
                input := SmartZipWindowConnection.Prompt("password", "prompt", "SmartZip - 解锁密码库", prompt)
                if !input.Has(2) || input[1] != "ok"
                    return 0
            }
            try
            {
                if !credential
                {
                    credential := PasswordVault.Derive(input[2], vault.salt)
                }
                info := ParsePasswordLibrary(PasswordVault.Open(vault, credential))
                break
            }
            catch as err
            {
                credential := 0
                prompt := err.Message "`n请重试，或取消以跳过密码库。"
            }
            finally
                input := ""
        }
        this.vaultCredential := credential
        if vault.mode = "restart"
            PasswordVault.Cache(credential, true)
        return info
    }

    MaintainPasswords()
    {
        if this.vaultProtected && !this.vaultCredential
            return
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

        if this.vaultProtected && !this.vaultCredential
            return pass

        if this.worker && !this.vaultProtected
            this.usedPasses.Push(pass)

        add := false
        if this.dynamicPassSort || this.autoAddPass
        {
            if this.passwordMap.Has(pass)
                this.dynamicPassArr[this.passwordMap[pass]][2]++
            else if this.password[3] != pass
            {
                this.dynamicPassArr.Push([pass, 1]), this.passwordMap[pass] := this.dynamicPassArr.Length
                add := this.autoAddPass
            }
        }
        if this.vaultProtected || (!this.worker && (add || this.password[2] != pass))
        {
            ini.WithWriteLock(() => this.SaveUsedPassword(pass, add))
            this.password[2] := pass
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
        ini.WithWriteLock(ObjBindMethod(this, "StoreSortedPasswords"))
    }

    SaveUsedPassword(password, add)
    {
        vault := PasswordVault.Read()
        if vault && !PasswordVault.Matches(vault, this.vaultCredential) || !vault && this.vaultProtected
            return
        if !vault && ini.lastPass != password
            ini.Write(password, "lastPass", "temp")
        if !vault && !add
            return
        if !PasswordIsSane(password) || InStr(password, "`r") || InStr(password, "`n")
            return
        info := ReadPasswordSection(ini.path, this.vaultCredential)
        changed := vault && info.lastPass != password
        if changed
            info.lastPass := password
        if add || (vault && this.dynamicPassSort)
        {
            found := false
            for index, value in info.values
                if value == password
                {
                    found := true
                    if vault && this.dynamicPassSort
                        info.counts[index]++, changed := true
                    break
                }
            if add && !found && info.values.Length < 2000
            {
                info.values.Push(password)
                info.counts.Push(vault && this.dynamicPassSort ? 1 : 0)
                found := changed := true
            }
            if found
                this.loadedPasswordValues[password] := true
        }
        if changed
            WritePasswordLibrary(ini.path, info, this.vaultCredential)
    }

    StoreSortedPasswords()
    {
        vault := PasswordVault.Read()
        if vault && !PasswordVault.Matches(vault, this.vaultCredential) || !vault && this.vaultProtected
            return
        info := ReadPasswordSection(ini.path, this.vaultCredential)
        current := Map(), seen := Map()
        for i, value in info.values
            current[value] := info.counts[i]

        values := [], counts := []
        for entry in this.dynamicPassArr
        {
            value := entry[1]
            ; A password removed by a settings window during extraction stays removed.
            if !PasswordIsSane(value) || (this.loadedPasswordValues.Has(value) && !current.Has(value))
                continue
            values.Push(value)
            counts.Push(Max(entry[2], current.Get(value, 0)))
            seen[value] := true
        }
        for i, value in info.values
        {
            ; Keep passwords added elsewhere since this extraction started.
            if !this.loadedPasswordValues.Has(value) && !seen.Has(value)
            {
                values.Push(value)
                counts.Push(info.counts[i])
            }
        }
        ; Give already saved passwords priority if concurrent additions fill the library.
        index := values.Length
        while values.Length > 2000 && index > 0
        {
            if !current.Has(values[index])
            {
                values.RemoveAt(index)
                counts.RemoveAt(index)
            }
            index--
        }
        info.values := values
        info.counts := counts
        WritePasswordLibrary(ini.path, info, this.vaultCredential)
        for value in values
            if seen.Has(value)
                this.loadedPasswordValues[value] := true
    }

    BuildPasswordRuntimeList()
    {
        newPassword := ["", this.password[2], this.FormatPassword(A_Clipboard)]
        seen := Map()
        for p in newPassword
            if p
                seen[p] := true
        for p in this.dynamicPassArr
            if p[1] && !seen.Has(p[1])
                newPassword.Push(p[1]), seen[p[1]] := true
        this.password := newPassword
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

    ; ===== 并发试密码 =====
    ; 7-Zip 没有一次试多个密码的接口，所以并发就是同时开多个 7z 进程，
    ; 每个进程试一个候选；命中或发现压缩包异常时立刻结束其余进程。
    PasswordProbeLimit()
    {
        ;worker 或多选并行的子进程已经在跑多个包，再叠加并发会开出一堆 7z，直接退回串行
        if this.worker || this.queuedTaskId
            return 1
        if !this.passProbe
            return 1
        if this.passProbeThreads > 0
            return Min(this.passProbeThreads, 16)
        cores := 1
        envCores := EnvGet("NUMBER_OF_PROCESSORS")
        if IsInteger(envCores)
            cores := Integer(envCores)
        cores := cores <= 2 ? cores : cores - 1
        return Min(Max(1, cores), 8)
    }

    StartPasswordProbe(cmdLine, outPath)
    {
        static P8 := (A_PtrSize = 8)
        sa := Buffer(P8 ? 24 : 12, 0)
        NumPut("UInt", P8 ? 24 : 12, sa, 0)
        NumPut("Int", 1, sa, P8 ? 16 : 8)
        hOut := DllCall("CreateFileW", "Str", outPath, "UInt", 0x40000000, "UInt", 3
            , "Ptr", sa.Ptr, "UInt", 2, "UInt", 0x80, "Ptr", 0, "Ptr")
        if (hOut = 0 || hOut = -1)
            throw OSError("无法创建密码探测临时文件")

        si := Buffer(P8 ? 104 : 68, 0)
        NumPut("UInt", P8 ? 104 : 68, si, 0)
        NumPut("UInt", 0x100, si, P8 ? 60 : 44)
        NumPut("Ptr", hOut, si, P8 ? 88 : 60)
        NumPut("Ptr", hOut, si, P8 ? 96 : 64)
        pi := Buffer(P8 ? 24 : 16, 0)
        ok := DllCall("CreateProcessW", "Ptr", 0, "Str", cmdLine, "Ptr", 0, "Ptr", 0, "Int", 1
            , "UInt", 0x08000000 | DllCall("GetPriorityClass", "Ptr", -1, "UInt")
            , "Ptr", 0, "Ptr", 0, "Ptr", si.Ptr, "Ptr", pi.Ptr, "Int")
        DllCall("CloseHandle", "Ptr", hOut)
        if !ok
            throw OSError("无法启动 7-Zip 密码测试进程")

        job := { pid: NumGet(pi, P8 ? 16 : 8, "UInt"), hProcess: NumGet(pi, 0, "Ptr")
            , hThread: NumGet(pi, P8 ? 8 : 4, "Ptr"), code: "", pass: "", out: "" }
        if !job.hProcess
        {
            if job.hThread
                DllCall("CloseHandle", "Ptr", job.hThread)
            throw OSError("无法启动 7-Zip 密码测试进程")
        }
        return job
    }

    PasswordProbeFinished(job)
    {
        if !job.hProcess
            return true
        if DllCall("WaitForSingleObject", "Ptr", job.hProcess, "UInt", 0, "UInt") != 0
            return false
        code := 0
        DllCall("GetExitCodeProcess", "Ptr", job.hProcess, "UIntP", &code, "Int")
        DllCall("CloseHandle", "Ptr", job.hProcess)
        DllCall("CloseHandle", "Ptr", job.hThread)
        job.hProcess := 0, job.hThread := 0, job.code := code
        return true
    }

    StopPasswordProbe(job)
    {
        if !job.hProcess
            return
        DllCall("TerminateProcess", "Ptr", job.hProcess, "UInt", 1, "Int")
        DllCall("WaitForSingleObject", "Ptr", job.hProcess, "UInt", 3000, "UInt")
        DllCall("CloseHandle", "Ptr", job.hProcess)
        DllCall("CloseHandle", "Ptr", job.hThread)
        job.hProcess := 0, job.hThread := 0
    }

    ; 失败输出归类：优先判定密码错误，其次才是分卷缺失/包损坏。
    DescribePasswordProbe(text, result)
    {
        if InStr(text, "Wrong password?")
        {
            if !result.reason
                result.reason := "密码错误或压缩包已加密"
            return
        }
        if InStr(text, "Unexpected end of archive")
        {
            result.continue := true
            if !result.reason
                result.reason := "压缩包不完整：缺少后续分卷（.z02/.z03…）或文件未下载完整"
            return
        }
        if InStr(text, "Cannot open the file as archive")
        {
            result.continue := true
            if !result.reason
                result.reason := "无法读取压缩包（不是压缩包、格式不支持或文件已损坏）"
            return
        }
        if InStr(text, "Data Error") || InStr(text, "CRC Failed")
        {
            if !result.reason
                result.reason := "压缩包数据损坏（CRC 校验失败）"
        }
    }

    ; 字典文件编码：优先 BOM，其次按样本判断 UTF-8，最后回退系统 ANSI。
    DictionaryEncoding(path)
    {
        try f := FileOpen(path, "r")
        catch
            return "CP0"
        head := Buffer(3, 0)
        got := f.RawRead(head, head.Size)
        f.Close()
        if (got >= 3 && NumGet(head, 0, "UChar") = 0xEF && NumGet(head, 1, "UChar") = 0xBB && NumGet(head, 2, "UChar") = 0xBF)
            return "UTF-8"
        if (got >= 2 && ((NumGet(head, 0, "UChar") = 0xFF && NumGet(head, 1, "UChar") = 0xFE)
            || (NumGet(head, 0, "UChar") = 0xFE && NumGet(head, 1, "UChar") = 0xFF)))
            return "UTF-16"

        try f := FileOpen(path, "r")
        catch
            return "CP0"
        sample := Buffer(4096, 0)
        n := f.RawRead(sample, sample.Size)
        f.Close()
        if (n >= 4 && NumGet(sample, 1, "UChar") = 0 && NumGet(sample, 3, "UChar") = 0 && NumGet(sample, 0, "UChar") != 0)
            return "UTF-16"
        if (n > 3)
        {
            text := StrGet(sample, n - 3, "UTF-8")
            if !InStr(text, Chr(0xFFFD))
                return "UTF-8"
        }
        return "CP0"
    }

    ; 数一下字典有多少行，最多数到 limit（进度和布隆容量够用就行）。
    CountDictLines(path, limit, encoding := "CP0")
    {
        if (encoding = "UTF-16")
        {
            try f := FileOpen(path, "r", "UTF-16")
            catch
                return 0
            count := 0
            try
            {
                loop
                {
                    if (f.AtEOF || count >= limit)
                        break
                    f.ReadLine()
                    count++
                }
            }
            finally
                f.Close()
            return count
        }
        try f := FileOpen(path, "r")
        catch
            return 0
        count := 0, lastByte := 0
        buf := Buffer(1 << 20, 0)
        try
        {
            loop
            {
                n := f.RawRead(buf, buf.Size)
                if !n
                    break
                lastByte := NumGet(buf, n - 1, "UChar")
                chunk := StrGet(buf, n, "CP0")
                count += StrLen(chunk) - StrLen(StrReplace(chunk, "`n", ""))
                if (count >= limit)
                    return limit
            }
        }
        finally
            f.Close()
        if (lastByte && lastByte != 0x0A)
            count++
        return count
    }

    ; 返回 { password, continue, reason }。worker 或单核时并发数为 1，等价于原来的串行行为。
    FindPasswordParallel(path, candidates, engine := "7-Zip")
    {
        result := { password: "", continue: false, reason: "" }
        list := [], seen := Map()
        for p in candidates
        {
            if IsObject(p) || p = "" || seen.Has(p)
                continue
            seen[p] := true
            list.Push(p)
        }
        ;字典文件：每行一个密码，密码库试完后再试
        dictFile := this.passDictFile
        if dictFile && !FileExist(dictFile)
            dictFile := ""
        dict := 0, dictTotal := 0
        dictMax := 2000000
        if dictFile
        {
            try
            {
                enc := this.DictionaryEncoding(dictFile)
                dict := { file: FileOpen(dictFile, "r", enc), limit: dictMax, read: 0 }
                dictTotal := this.CountDictLines(dictFile, dictMax, enc)
            }
            catch
                dict := 0, dictTotal := 0
        }
        if (dictTotal >= dictMax)
            this.AddStep("字典文件超过 " dictMax " 条，只取前 " dictMax " 条")

        total := list.Length + dictTotal
        if !total
        {
            if dict
                try dict.file.Close()
            return result
        }

        ;续跑记录：跳过这个压缩包上已经试过且失败的候选
        cache := "", skipped := 0
        try cache := ProbeCache.Open(ProbeCache.ArchiveKey(path), total)
        catch
            cache := ""

        pairs := []
        for p in list
        {
            hash := ProbeCache.Hash64(p)
            if cache && ProbeCache.Has(cache, hash)
                skipped++
            else
                pairs.Push({ pass: p, hash: hash })
        }
        if skipped
            this.AddStep("密码续跑: 跳过 " skipped " 个试过的密码")

        ;按需取下一个候选，避免把大字典整个读进内存
        NextCandidate(&pass, &hash)
        {
            loop
            {
                if pairs.Length
                {
                    entry := pairs.RemoveAt(1)
                    pass := entry.pass, hash := entry.hash
                    return true
                }
                if !dict
                    return false
                if (dict.read >= dict.limit)
                    break
                line := dict.file.ReadLine()
                if (line = "" && dict.file.AtEOF)
                    break
                dict.read++
                if line = ""
                    continue
                h := ProbeCache.Hash64(line)
                if cache && ProbeCache.Has(cache, h)
                {
                    skipped++
                    continue
                }
                pass := line, hash := h
                return true
            }
            try dict.file.Close()
            dict := 0
            return false
        }

        limit := Min(this.PasswordProbeLimit(), total)
        this.PassGuiShow(engine, total)
        if skipped && this.passGui
            this.passGui.txt.Value := "共 " total " 个候选密码（已跳过 " skipped " 个试过的）"

        outDir := A_Temp "\SmartZip-pass-" DllCall("GetCurrentProcessId", "UInt") "-" A_TickCount
        try DirCreate(outDir)
        catch
            outDir := ""

        jobs := [], done := 0, lastGui := 0, found := "", fallback := false, exhausted := false, seq := 0
        pending := 0, lastFlush := A_TickCount
        try
        {
            while ((jobs.Length || !exhausted) && !found && !result.continue)
            {
                while (jobs.Length < limit && !exhausted)
                {
                    if !NextCandidate(&pass, &hash)
                    {
                        exhausted := true
                        break
                    }
                    cmd := '"' this.7z '" t -bsp1 "' path '" -p"' pass '"'
                    if this.cmdLog
                        this.testLog .= '`n#####`n' cmd '`n'
                    seq++
                    out := outDir ? outDir "\" seq ".txt" : ""
                    job := this.StartPasswordProbe(cmd, out)
                    job.pass := pass, job.hash := hash, job.out := out
                    jobs.Push(job)
                }

                if !jobs.Length
                    break

                Sleep(10)

                i := 1
                while i <= jobs.Length
                {
                    job := jobs[i]
                    if !this.PasswordProbeFinished(job)
                    {
                        i++
                        continue
                    }
                    text := ""
                    if job.out
                    {
                        try text := FileRead(job.out, "CP0")
                        try FileDelete(job.out)
                    }
                    jobs.RemoveAt(i)
                    done++
                    ;退出码 0 表示测试通过；1 是"有警告"，只要 7-Zip 明确说 Everything is Ok 也算密码正确。
                    if job.code = 0 || (job.code = 1 && InStr(text, "Everything is Ok"))
                    {
                        found := job.pass
                        if this.cmdLog
                            this.testLog .= "匹配: " job.pass '`n'
                        break
                    }
                    this.DescribePasswordProbe(text, result)
                    if this.cmdLog
                        this.testLog .= "[" job.code "] 未匹配`n"
                    if cache
                    {
                        ProbeCache.Add(cache, job.hash)
                        pending++
                        if (pending >= 200) || (A_TickCount - lastFlush > 3000)
                        {
                            ProbeCache.Flush(cache)
                            pending := 0, lastFlush := A_TickCount
                        }
                    }
                }

                if this.passGui && (A_TickCount - lastGui > 120)
                {
                    lastGui := A_TickCount
                    effective := Max(1, total - skipped)
                    this.passGui.txt.Value := "已完成 " done " / " effective "（" (limit = 1 ? "逐个" : "并发 " limit) (skipped ? "，跳过 " skipped : "") "，引擎：" engine "）"
                    this.passGui.bar.Value := Round(done / effective * 100)
                }
            }
        }
        catch as err
        {
            fallback := true
            this.Loging("并发试密码失败，改为逐个测试：" err.Message, A_LineNumber)
        }
        finally
        {
            for job in jobs
            {
                this.StopPasswordProbe(job)
                if job.out
                    try FileDelete(job.out)
            }
            if dict
                try dict.file.Close()
            if outDir
                try DirDelete(outDir, 1)
            if cache
            {
                if found || result.continue
                    ProbeCache.Delete(cache)
                else
                    ProbeCache.Flush(cache)
            }
            this.PassGuiClose()
        }

        if fallback
            return this.FindPasswordSerial(path, list)
        if !found && !result.reason
            result.reason := "密码错误或压缩包已加密"
        result.password := found
        return result
    }

    ; 并发不可用时的兜底：复用原来的逐个 CheckCMD 路径。
    FindPasswordSerial(path, list)
    {
        result := { password: "", continue: false, reason: "" }
        for entry in list
        {
            p := IsObject(entry) ? entry.pass : entry
            this.CheckCMD(, '"' this.7z '" t -bsp1 "' path '" -p"' p '"')
            if this.continue
            {
                result.continue := true
                return result
            }
            if !this.error
            {
                result.password := p
                return result
            }
        }
        if this.failReason
            result.reason := this.failReason
        return result
    }

    TryUnRAR(path, tmpDir, passPwd, pwds, &extractedPassword)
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
            this.AddStep("密码匹配: 第 " pwdIdx " / " totalPwd " 个（UnRAR）")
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
                extractedPassword := found
                if this.resultNotify && !this.worker && this.needPass = 3
                {
                    cmd := 'cmd /d /c ""' this.unrarExe '" p -inul -p- "' linkPath '" "' first '" >NUL 2>NUL"'
                    try
                        if RunWait(cmd, dir, "Hide") = 0
                            extractedPassword := ""
                }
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

    TryWinRAR(path, tmpDir, pass, &extractedPassword)
    {
        if this.TryBsdtar(path, tmpDir, pass, &extractedPassword)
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
        if rule := this.FindExtensionRename(name, this.renameExtMap)
        {
            targetExt := StrLower(rule.target)
            nameNoExt := SubStr(name, 1, -rule.length)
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

        this.EnsureTaskPasswordLibrary()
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
                if this.TryUnRAR(path, tmpDir, passPwd, pwds, &extractedPassword)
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
                    this.AddStep("密码匹配: 第 " pwdIdx " / " totalPwd " 个（WinRAR）")
                    if pwd && pwd != passPwd
                        this.AddPass(pwd, false)
                    try DirDelete(linkDir, 1)
                    this.PassGuiClose()
                    this.exitCode := 0
                    this.failReason := ""
                    extractedPassword := pwd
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

    TryBsdtar(path, tmpDir, pass, &extractedPassword)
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
        this.EnsureTaskPasswordLibrary()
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
            this.AddStep("密码匹配: 第 " foundIdx " / " pwds.Length " 个（bsdtar）")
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
            extractedPassword := found
            if this.resultNotify && !this.worker && this.needPass = 3
            {
                ; 7-Zip 无法探测时，确认 bsdtar 测试的条目确实需要密码。
                cmd := 'cmd /d /c ""' this.bsdtarExe '" -xOf "' path '" "' first '" <NUL >NUL 2>NUL"'
                try
                    if RunWait(cmd, , "Hide") = 0
                        extractedPassword := ""
            }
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

    CheckForUpdates()
    {
        scriptPath := A_ScriptDir "\Update.ps1"
        if !FileExist(scriptPath)
            throw Error("未找到 Update.ps1。")
        if UpdateLockActive()
            throw Error("SmartZip 正在更新，请稍候。")

        ps := A_WinDir "\System32\WindowsPowerShell\v1.0\powershell.exe"
        if !FileExist(ps)
            ps := "powershell.exe"
        resultFile := A_Temp "\SmartZip_update_" DllCall("GetCurrentProcessId") ".txt"
        try FileDelete(resultFile)

        cmd := '"' ps '" -NoProfile -ExecutionPolicy Bypass -File "' scriptPath '" -Check -Repo "HeathCHEN/SmartZip" -CurrentVersion "' MainVersion '" -ResultFile "' resultFile '"'
        pid := 0
        try
        {
            Run(cmd, A_ScriptDir, "Hide", &pid)
            ProcessWaitClose(pid, 45)
            if ProcessExist(pid)
            {
                try ProcessClose(pid)
                throw Error("检查更新超时。")
            }
            if !FileExist(resultFile)
                throw Error("未收到版本检查结果。")
            text := FileRead(resultFile, "UTF-8")
        }
        finally
            try FileDelete(resultFile)

        status := "", latest := "", url := "", message := ""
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
            else if key = "MESSAGE"
                message := value
        }

        if status = "latest" && latest
            return {version: latest, url: ""}
        if status != "update"
            throw Error(message ? message : "未收到有效的版本检查结果。")
        if !latest
            throw Error("发布页缺少版本号。")
        if !url
            throw Error("版本 " latest " 缺少可下载的更新包。")
        return {version: latest, url: url}
    }

    InstallUpdate(release)
    {
        if UpdateLockActive()
            throw Error("SmartZip 正在更新，请稍候。")
        scriptPath := A_ScriptDir "\Update.ps1"
        if !FileExist(scriptPath)
            throw Error("未找到 Update.ps1。")
        ps := A_WinDir "\System32\WindowsPowerShell\v1.0\powershell.exe"
        if !FileExist(ps)
            ps := "powershell.exe"
        upCmd := '"' ps '" -NoProfile -ExecutionPolicy Bypass -File "' scriptPath '" -Url "' release.url '" -Version "' release.version '" -InstallDir "' A_ScriptDir '" -WaitPid ' DllCall("GetCurrentProcessId")
        lockFile := UpdateLockPath()
        try FileDelete(UpdateFailedPath())
        try FileDelete(lockFile)
        try FileAppend("pid=0`nversion=" release.version "`n", lockFile, "UTF-8")
        pid := 0
        try Run(upCmd, A_ScriptDir, "", &pid)
        catch
        {
            try FileDelete(lockFile)
            throw
        }
        if pid
        {
            try FileDelete(lockFile)
            try FileAppend("pid=" pid "`nversion=" release.version "`n", lockFile, "UTF-8")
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

        if this.resultPasswords.Count
        {
            msg .= "`n解压使用的密码：`n"
            for password in this.resultPasswords
                msg .= "  " password "`n"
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
                    msg .= "……另有 " (outputs.Length - 10) " 项，可在任务列表中查看`n"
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

        msg .= "`n详细步骤见“任务”页。"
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
        archiveLike := this.to = "copy" ? [] : this.ArchiveLikeOutputs(pending)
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

    CopyCommand()
    {
        this.copyTo := true
        this.copyToDir := this.commandOptions.values["to"]
        this.copyCancelCleanup := ini.copyCancelCleanup = "" ? 1 : Integer(ini.copyCancelCleanup)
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

    WriteCommandReport()
    {
        if !this.commandTasks.Length
        {
            if this.completedEntry
            {
                localOutputs := [], copies := []
                if this.to != "copy"
                    for path in this.outputs
                        if FileExist(path)
                            localOutputs.Push(path)
                for source, target in this.copiedTo
                    if FileExist(target)
                        copies.Push('{"source":' this.JsonString(source) ',"path":' this.JsonString(target) '}')
                this.commandTasks.Push(this.CommandTask(this.completedEntry, this.failures, this.skips, localOutputs, copies))
            }
            else
                this.commandTasks.Push(this.CommandTask({ result: "失败", sources: this.arr, outputs: [] }, this.failures))
        }

        items := [], ok := 0, partial := 0, uniqueStatus := this.commandTasks[1].status
        for task in this.commandTasks
        {
            items.Push(task.json)
            ok += task.status = "ok"
            partial += task.status = "partial"
            if task.status != uniqueStatus
                uniqueStatus := "failed"
        }
        status := ok = items.Length ? "ok" : ok || partial ? "partial" : uniqueStatus
        report := this.childReportPath ? items[1]
            : '{"version":1,"command":' this.JsonString(this.to) ',"status":' this.JsonString(status) ',"tasks":' this.JsonArray(items) '}'
        path := this.childReportPath ? this.childReportPath : this.commandReportPath
        temp := path ".tmp." DllCall("GetCurrentProcessId", "UInt")
        try
        {
            out := FileOpen(temp, "w", "UTF-8-RAW")
            try out.Write(report "`n")
            finally out.Close()
            FileMove(temp, path, 0)
        }
        catch as err
        {
            try FileAppend("SmartZip: 无法写入任务结果：" err.Message "`n", "**", "UTF-8-RAW")
            return 3
        }
        finally
            if FileExist(temp)
                try FileDelete(temp)
        return status = "ok" ? 0 : 1
    }

    CommandTask(entry, errors := [], skips := [], localOutputs := [], copies := [])
    {
        static statusNames := Map("成功", "ok", "部分成功", "partial", "跳过", "skipped", "已取消", "cancelled")
        status := statusNames.Get(entry.result, "failed")
        json := '{"status":' this.JsonString(status) ',"sources":' this.JsonArray(entry.sources, true)
            . ',"outputs":' this.JsonArray(entry.outputs, true) ',"localOutputs":' this.JsonArray(localOutputs, true)
            . ',"copies":' this.JsonArray(copies) ',"errors":' this.JsonIssues(errors) ',"skips":' this.JsonIssues(skips) '}'
        return { status: status, json: json }
    }

    JsonIssues(issues)
    {
        items := []
        for issue in issues
            items.Push('{"path":' this.JsonString(issue.file) ',"message":' this.JsonString(issue.reason) '}')
        return this.JsonArray(items)
    }

    JsonArray(values, quote := false)
    {
        text := ""
        for i, value in values
            text .= (i > 1 ? "," : "") (quote ? this.JsonString(value) : value)
        return "[" text "]"
    }

    JsonString(value)
    {
        if value = ""
            return '""'
        escaped := StrReplace(StrReplace(value, '\', '\\'), '"', '\"')
        text := '"'
        for char in StrSplit(escaped)
            text .= Ord(char) < 32 ? Format("\u{:04X}", Ord(char)) : char
        return text '"'
    }

    ;多选时不再由一个父进程汇总，而是每个压缩包一个独立进程
    SpawnIndependent()
    {
        if !this.settingsLoaded
            this.LoadUnzipSettings()

        this.multiSpawned := true
        jobs := [], reportedJobs := []
        for file in this.arr
        {
            job := this.NewTask("x", [file], "排队中")
            work := { entry: job, pid: 0, report: "" }
            if this.commandReportPath
            {
                work.report := A_Temp "\SmartZip-report-" job.id ".json"
                reportedJobs.Push(work)
            }
            if this.partSkip && !this.IsPart(file)
            {
                job.result := "跳过"
                job.steps.Push("跳过: 不是第一卷分卷")
                try this.CommitTask(job)
                continue
            }
            try this.WriteLiveTask(job)
            jobs.Push(work)
        }

        maxParallel := this.parallel > 0 ? Min(this.parallel, jobs.Length) : jobs.Length
        next := 1
        active := 0
        while (next <= jobs.Length || active > 0)
        {
            while (active < maxParallel && next <= jobs.Length)
            {
                job := jobs[next]
                try
                {
                    job.pid := this.StartTask(job.entry, job.entry.id, job.report)
                    active++
                }
                catch as err
                {
                    job.entry.result := "失败"
                    job.entry.steps.Push("无法启动任务: " err.Message)
                    try this.CommitTask(job.entry)
                }
                next++
            }

            for job in jobs
            {
                if job.pid && !ProcessExist(job.pid)
                {
                    ; 子进程在接手前退出时，排队记录仍属于当前调度进程。
                    try this.WithTaskLogLock(() => this.RecoverTask(job.entry.id, job.entry.owner))
                    job.pid := 0
                    active--
                }
            }

            Sleep(100)
        }
        for job in reportedJobs
        {
            try
            {
                if FileExist(job.report)
                {
                    json := Trim(FileRead(job.report, "UTF-8"), "`r`n")
                    if RegExMatch(json, '^\{"status":"(ok|partial|failed|skipped|cancelled)",', &field)
                    {
                        this.commandTasks.Push({ status: field[1], json: json })
                        continue
                    }
                }
            }
            finally
                if FileExist(job.report)
                    try FileDelete(job.report)
            issue := { file: job.entry.file, reason: job.entry.result = "跳过" ? "不是第一卷分卷" : "解压进程未返回结果" }
            this.commandTasks.Push(job.entry.result = "跳过" ? this.CommandTask(job.entry, [], [issue]) : this.CommandTask(job.entry, [issue]))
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
                this.CheckCMD("openZip", '"' this.7z '" l ' path)
            }

            if !this.error
            {
                Run('"' this.7zFM '"' path, , , &pid)
                this.Loging("打开 <--> " path, A_LineNumber)
            }
        }

        if this.muilt || this.error
        {
            args := ini.openAdd
            zipName := this.muilt ? StrReplace(RegExReplace(A_WorkingDir, ".+\\"), ":") : DirExist(this.arr[1]) ? RegExReplace(this.arr[1], ".+\\") : nameNoExt
            ext := RegExReplace(args, '(.+?)".*', "$1")
            this.CompressTo(this.AUO(zipName, ext), ext, args this.TaskPaths(this.arr))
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
        values := this.commandOptions.values
        sourceDir := A_WorkingDir
        if values.Has("output")
            SetWorkingDir(values["output"])
        customName := values.Get("name", "")
        if customName && count = this.arr.Length && count > 1
            throw ValueError("指定压缩包名称时，请单独压缩每个文件夹。")
        if values.Has("format")
            args := "." values["format"] '" -t' values["format"]
        if values.Has("level")
            args .= " -mx=" values["level"]
        ext := RegExReplace(args, '(.+?)".*', "$1")

        if count = this.arr.Length	;全是文件夹,单独添加
        {
            for i in this.arr
            {
                if this.wasCancelled
                    break
                hideBool := IsHide(i)
                if count > 1 && !hideBool && !this.guiShow
                    this.Gui
                zipName := this.AUO(customName ? customName : RegExReplace(i, ".*\\"), ext)
                this.temp := zipName ext
                this.index := A_Index
                this.CompressTo(zipName, ext, args ' "' i '\*"', hideBool, hideBool || count > 1)

            }
            return

        } else if this.arr.Length = 1	;单个文件
            this.CompressTo(this.AUO(customName ? customName : nameNoExt, ext), ext, args this.TaskPaths(this.arr), hideBool, hideBool)
        else	;文件文件夹混合
            this.CompressTo(this.AUO(customName ? customName : RegExReplace(sourceDir, ".+\\"), ext), ext, args this.TaskPaths(this.arr), hideBool, hideBool)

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

    CompressTo(base, ext, args, isConsole := false, hide := false)
    {
        this.Run7z(isConsole, "a", base, args, hide, , A_LineNumber)
        path := base ext
        if this.exitCode = 255
            this.wasCancelled := true
        else if this.exitCode <= 1 && FileExist(path)
        {
            this.AddOutput(path)
            if this.exitCode
                this.AddFailure(path, "压缩完成，但 7-Zip 报告有文件未能完整添加")
        }
        else
            this.AddFailure(path, "未能创建压缩包（7-Zip 退出码 " this.exitCode "）")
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
            this.wasCancelled := true
            if ProcessExist(this.pid)
                ProcessClose(this.pid), ProcessWaitClose(this.pid)
            if this.HasOwnProp("temp")
                this.RecycleItem(this.temp, A_LineNumber, true)
            if !this.setShow
                ExitApp(this.commandReportPath || this.childReportPath ? 1 : 255)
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
            this.exitCode := RunWait('"' (is7z ? this.7z : this.7zG) '" ' xa ' "' path args, , hide ? "hide" : "")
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

    CreateArchiveOutputFolder(archive, root, layout, customName)
    {
        name := this.ArchiveOutputFolderName(archive, layout, customName)
        return this.CreateNumberedFolder(RTrim(root, "\") "\" name)
    }

    ArchiveOutputFolderName(archive, layout, customName := "")
    {
        SplitPath(archive, &archiveName)
        name := customName || layout = "archive-file-name" ? (customName ? customName : archiveName)
            : RTrim(RegExReplace(archiveName, "i)\.(?:tar\.(?:gz|bz2|xz|zst|lzma)|(?:zip|7z|rar)\.\d+|part\d+\.rar|[^.]+)$"), " .")
        return name ? name : archiveName
    }

    IsSingleOutput(topLevelCount, fileCount) => topLevelCount = 1 || fileCount = 1

    ExcludeArguments(useRules, extra := [])
    {
        excludeExt := [], excludeName := [], args := ""
        if useRules
        {
            ini.ReadLoop("excludeExt", excludeExt)
            ini.ReadLoop("excludeName", excludeName)
        }
        for pattern in excludeExt
            args .= ' -x!*.' pattern
        for pattern in excludeName
            args .= ' -x!*' pattern '*'
        for exclude in extra
            args .= " " exclude
        return args ? args " -r" : ""
    }

    FindExtensionRename(name, extensions)
    {
        match := 0
        for from, target in extensions
        {
            suffix := "." from
            length := StrLen(suffix)
            if (!match || length > match.length) && SubStr(name, -length) = suffix
                match := { length: length, target: target }
        }
        return match
    }

    RenameOutputName(name, isDir, extensions, rules, isArchive)
    {
        if !isDir && (rule := this.FindExtensionRename(name, extensions))
            && (!this.IsArchiveExt(rule.target) || isArchive.Call())
            name := SubStr(name, 1, -rule.length) "." rule.target
        for needle, replaceText in rules.renameName
            if InStr(name, needle)
                name := StrReplace(name, needle, replaceText)
        for needle, replaceText in rules.renameExp
            if name ~= needle
                name := RegExReplace(name, needle, replaceText)
        return name
    }

    CreateNumberedFolder(base)
    {
        ; 直接创建目录，避免并行解压的同名结果写到一起。
        loop
        {
            path := A_Index = 1 ? base : base "_" (A_Index - 1)
            if DllCall("CreateDirectoryW", "Str", path, "Ptr", 0, "Int")
                return path
            if A_LastError != 183 && A_LastError != 80
                return ""
        }
    }

    MoveDirectItem(source, destination)
    {
        if DirExist(source)
        {
            reserved := this.CreateNumberedFolder(destination)
            if !reserved
                return source
            moved := this.MoveItem(source, reserved, true, A_LineNumber, true)
            if moved = source
                try DirDelete(reserved)
            return moved
        }
        loop
        {
            target := this.PathDupl(destination)
            try
            {
                FileMove(source, target, 0)
                return target
            }
            catch
                if !FileExist(target)
                    return source
        }
    }

    MoveItem(souce, dest, isdir, lineNum, reservedDirectory := false)
    {
        try
        {
            oPath := reservedDirectory ? dest : this.PathDupl(dest, isdir)
            if isdir
            {
                code := RunWait('robocopy "' souce '" "' oPath '" /E /MOVE /R:1 /W:1 /NFL /NDL /NJH /NJS', , "Hide")
                if code >= 8
                    return souce
            }
            else
                FileMove(souce, oPath, 1)
            this.Loging(souce " <--> " oPath, lineNum, 2)
            return oPath
        } catch
            return souce
    }

    AUO(name, ext)
    {
        path := this.PathDupl(A_WorkingDir "\" name ext, 0)
        return ext ? SubStr(path, 1, StrLen(path) - StrLen(ext)) : path
    }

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

    ; ===== 任务记录 =====
    NewTask(action, sources, result)
    {
        guid := Buffer(16)
        if DllCall("ole32\CoCreateGuid", "Ptr", guid, "Int")
            throw Error("无法生成任务编号")
        id := Buffer(78)
        DllCall("ole32\StringFromGUID2", "Ptr", guid, "Ptr", id, "Int", 39)

        pid := DllCall("GetCurrentProcessId", "UInt")
        DllCall("GetSystemTimePreciseAsFileTime", "Int64*", &order := 0)
        return { id: SubStr(StrGet(id, "UTF-16"), 2, 36), owner: pid, token: this.TaskProcessToken(pid),
            time: FormatTime(A_Now, "yyyy-MM-dd HH:mm:ss"), file: sources[1], action: action,
            codePage: SubStr(this.codePage, 7), options: this.commandOptions.args, sources: sources, outputs: [], result: result,
            order: order, files: 0, size: 0, steps: [], passwordUsed: false, password: "", passwordMode: "" }
    }

    TaskProcessToken(pid)
    {
        process := DllCall("OpenProcess", "UInt", 0x101000, "Int", false, "UInt", pid, "Ptr")
        if !process
            return 0
        try
        {
            if DllCall("WaitForSingleObject", "Ptr", process, "UInt", 0, "UInt") != 258
                return 0
            times := Buffer(32)
            if DllCall("GetProcessTimes", "Ptr", process, "Ptr", times, "Ptr", times.Ptr + 8,
                "Ptr", times.Ptr + 16, "Ptr", times.Ptr + 24)
                return NumGet(times, 0, "Int64")
            return 0
        }
        finally
            DllCall("CloseHandle", "Ptr", process)
    }

    TaskPath(id) => A_ScriptDir "\SmartZip.task." id

    TaskPaths(paths)
    {
        args := ""
        for path in paths
            args .= ' "' RegExReplace(path, '\\+$', '$0$0') '"'
        return args
    }

    StartTask(entry, queuedId := "", childReport := "")
    {
        exe := A_IsCompiled ? '"' A_ScriptFullPath '"' : '"' A_AhkPath '" "' A_ScriptFullPath '"'
        args := entry.action (entry.options.Length ? this.TaskPaths(entry.options) " --" : "") this.TaskPaths(entry.sources)
        if entry.codePage
            args := "--sz-code-page=" entry.codePage " " args
        if queuedId
            args := "--sz-task=" queuedId " " args
        if childReport
            args := this.TaskPaths(["--sz-report=" childReport]) " " args
        Run(exe " " args, A_ScriptDir, , &pid)
        return pid
    }

    BeginLog()
    {
        entry := this.NewTask(this.to, this.arr, "进行中")
        try this.WithTaskLogLock(() => this.ClaimTask(entry))
        this.currentLog := entry
        if !this.HasOwnProp("taskExit")
        {
            this.taskExit := ObjBindMethod(this, "TaskOnExit")
            OnExit(this.taskExit)
        }
    }

    ClaimTask(entry)
    {
        if this.queuedTaskId
        {
            previous := this.ReadLiveTask(this.TaskPath(this.queuedTaskId))
            if previous && previous.result = "排队中" && previous.file = entry.file
                entry.id := previous.id, entry.time := previous.time
        }
        this.WriteLiveTask(entry)
    }

    WriteLiveTask(entry)
    {
        ReplaceUtf8TextFile(this.TaskPath(entry.id), this.LogToText(entry))
    }

    ReadLiveTask(path)
    {
        try return this.ParseLogBlock(FileRead(path, "UTF-8"))
        return ""
    }

    AddStep(value)
    {
        entry := this.currentLog
        if !entry
            return
        value := SubStr(value, 1, 2000)
        if entry.steps.Length && entry.steps[entry.steps.Length] = value
            return
        entry.steps.Push(value)
        path := this.TaskPath(entry.id)
        if FileExist(path)
            try FileAppend("`n" this.FormatTaskStep(entry, value), path, "UTF-8")
    }

    PreviewRulesKey()
    {
        parts := []
        for key in ["extractToSameNameFolder", "nesting", "nestingMuilt"]
            parts.Push(ini.%key%)
        for section in ["excludeExt", "excludeName", "renameExt", "renameName", "renameExp", "deleteExp"]
        {
            loop 200
            {
                value := ini.Read(A_Index, "", section)
                if value = ""
                    break
                parts.Push(value)
            }
        }
        key := ""
        for part in parts
            key .= part "|"
        crc := DllCall("ntdll\RtlComputeCrc32", "UInt", 0, "Str", key, "UInt", StrLen(key) * 2, "UInt")
        return Format("{:08X}", crc & 0xFFFFFFFF)
    }

    RecordTaskResult(entry)
    {
        if !ini.previewCache || entry.action != "x" || (entry.result != "成功" && entry.result != "部分成功")
            return
        if entry.sources.Length > 1 || !entry.outputs.Length
            return
        source := entry.sources.Length ? entry.sources[1] : entry.file
        if !FileExist(source)
            return
        hash := PreviewFileHash(source)
        if !hash
            return
        entries := [], truncated := false
        for out in entry.outputs
        {
            if DirExist(out)
            {
                SplitPath(out, &name)
                entries.Push("D" Chr(9) CacheEncode(name))
                prefix := StrLen(out) + 2
                loop files out "\*.*", "FR"
                {
                    relative := SubStr(A_LoopFileFullPath, prefix)
                    entries.Push("F" Chr(9) CacheEncode(name "\" relative) Chr(9) A_LoopFileSize)
                    if entries.Length >= 4000
                    {
                        truncated := true
                        break 2
                    }
                }
            }
            else if FileExist(out)
            {
                SplitPath(out, &name)
                entries.Push("F" Chr(9) CacheEncode(name) Chr(9) FileGetSize(out))
            }
        }
        if !entries.Length
            return
        file := PreviewCacheFile(source, "result", hash)
        if !file
            return
        nl := Chr(10)
        text := "r1" nl "path=" CacheEncode(source) nl "hash=" hash nl "task=" entry.id
            . nl "time=" entry.time nl "rules=" this.PreviewRulesKey() nl "truncated=" (truncated ? 1 : 0) nl
        for item in entries
            text .= item nl
        try
        {
            dir := PreviewCacheDir()
            if !DirExist(dir)
                DirCreate(dir)
            tmp := file ".tmp." DllCall("GetCurrentProcessId", "UInt")
            try
            {
                f := FileOpen(tmp, "w", "UTF-8")
                try f.Write(text)
                finally f.Close()
                FileMove(tmp, file, 1)
            }
            finally
                if FileExist(tmp)
                    try FileDelete(tmp)
            PreviewCacheTrim()
        }
        catch
        {
        }
    }

    RecordTaskPassword(entry)
    {
        password := this.taskPassword
        if !password
            for value in this.resultPasswords
            {
                password := value
                break
            }
        if !password
            return
        entry.passwordUsed := true
        if !this.vaultProtected || !this.vaultCredential
            return
        try
        {
            sealed := this.SealTaskPassword(password)
            if sealed && sealed.data
            {
                entry.password := sealed.data
                entry.passwordMode := sealed.mode
            }
        }
    }

    SealTaskPassword(password)
    {
        vault := PasswordVault.Read()
        block := PasswordVault.Seal(password, this.vaultCredential, vault.mode)
        data := ""
        for line in StrSplit(block, Chr(10), Chr(13))
            if RegExMatch(line, "^data\d+=(.*)$", &field)
                data .= field[1]
        return { data: data, mode: vault.mode }
    }

    RevealTaskPassword(entry, masterPassword)
    {
        if !entry.password
            throw Error("此任务没有记录可显示的解压密码。")
        block := "[passwordVault]" Chr(13) Chr(10) "version=1" Chr(13) Chr(10) "mode=" (entry.passwordMode || "ask") Chr(13) Chr(10) "data1=" entry.password Chr(13) Chr(10)
        vault := PasswordVault.Parse(block)
        credential := PasswordVault.Unlock(vault, masterPassword)
        return PasswordVault.Open(vault, credential)
    }

    FinishTask(result := "")
    {
        if !(entry := this.currentLog)
            return
        ; 复制可能删除本地副本，优先保留仍存在的复制目标。
        for path in this.outputs
        {
            if this.copiedTo.Has(path) && FileExist(this.copiedTo[path])
                entry.outputs.Push(this.copiedTo[path])
            else if this.to != "copy" && FileExist(path)
                entry.outputs.Push(path)
        }

        if result
            entry.result := result
        else if this.wasCancelled || this.copyWasCancelled || (this.exitCode = 255 && !this.successCount)
            entry.result := "已取消"
        else if this.failures.Length || this.copyFailed
            entry.result := entry.outputs.Length ? "部分成功" : "失败"
        else if this.skips.Length
            entry.result := "跳过"
        else if this.copyWasSkipped || this.mojibakeSkippedCopy
            entry.result := "部分成功"
        else
            entry.result := "成功"

        this.RecordTaskPassword(entry)
        this.RecordTaskResult(entry)
        this.currentLog := ""
        this.completedEntry := entry
        try this.CommitTask(entry)
    }

    TaskOnExit(reason, code)
    {
        if !this.currentLog
            return
        try
        {
            this.FinishTask(code = 255 || this.wasCancelled ? "已取消" : "已中断")
            if this.commandReportPath || this.childReportPath
                this.WriteCommandReport()
        }
    }

    WithTaskLogLock(action)
    {
        ; 读入再裁剪日志与并行进程追加使用同一个锁。
        dir := StrLower(A_ScriptDir)
        key := DllCall("ntdll\RtlComputeCrc32", "UInt", 0, "Str", dir, "UInt", StrLen(dir) * 2, "UInt")
        mutex := DllCall("CreateMutexW", "Ptr", 0, "Int", false, "Str", "Local\SmartZip.Tasks." key, "Ptr")
        if !mutex
            throw OSError()
        wasCritical := A_IsCritical
        Critical("On")
        acquired := false
        try
        {
            state := DllCall("WaitForSingleObject", "Ptr", mutex, "UInt", 3000, "UInt")
            acquired := state = 0 || state = 0x80
            if !acquired
                throw Error("任务记录暂时无法访问，请稍后重试。")
            return action.Call()
        }
        finally
        {
            if acquired
                DllCall("ReleaseMutex", "Ptr", mutex)
            DllCall("CloseHandle", "Ptr", mutex)
            Critical(wasCritical)
        }
    }

    CommitTask(entry)
    {
        this.WithTaskLogLock(() => this.StoreTask(entry))
    }

    StoreTask(entry)
    {
        static divider := "`n===== SmartZip log =====`n"
        path := A_ScriptDir "\SmartZip.log"
        history := this.ReadLogBlocks()
        block := this.LogToText(entry)
        history.Push(block)
        limit := Max(1, Integer(ini.Read("logMax", "100", "set") || 100))
        if history.Length > limit
        {
            text := ""
            loop limit
                text .= history[history.Length - limit + A_Index] divider
            ReplaceUtf8TextFile(path, text)
        }
        else
            FileAppend(block divider, path, "UTF-8")
        try FileDelete(this.TaskPath(entry.id))
    }

    RecoverTask(id, expectedOwner)
    {
        entry := this.ReadLiveTask(this.TaskPath(id))
        if entry && entry.owner = expectedOwner && entry.result = "排队中"
        {
            entry.result := "已中断"
            entry.steps.Push("启动进程在接手任务前退出。")
            this.StoreTask(entry)
        }
    }

    ReadTaskRows()
    {
        stamp := this.GetTaskStamp()
        rows := this.WithTaskLogLock(ObjBindMethod(this, "LoadTaskRows"))
        this.logStamp := stamp
        return rows
    }

    LoadTaskRows()
    {
        history := this.ReadLogHistory()
        completed := Map()
        for entry in history
            if entry.id
                completed[entry.id] := true
        live := Map(), owners := Map(), order := "", this.liveOwners := Map()
        loop files A_ScriptDir "\SmartZip.task.*"
        {
            if !RegExMatch(A_LoopFileName, "^SmartZip\.task\.([0-9A-Fa-f-]{36})$", &name)
                continue
            entry := this.ReadLiveTask(A_LoopFileFullPath)
            if !entry || entry.id != name[1] || !entry.owner
                continue
            if !owners.Has(entry.owner)
                owners[entry.owner] := this.TaskProcessToken(entry.owner)
            if completed.Has(entry.id)
            {
                try FileDelete(A_LoopFileFullPath)
            }
            else if owners[entry.owner] != entry.token
            {
                entry.result := "已中断"
                entry.steps.Push("任务进程已退出。")
                this.StoreTask(entry)
                history.Push(entry)
            }
            else
            {
                this.liveOwners[entry.owner] := entry.token
                key := (entry.result = "排队中" ? "1" : "0") "|" entry.order "|" entry.id
                order .= key "`n"
                live[key] := entry
            }
        }

        rows := []
        for key in StrSplit(Sort(RTrim(order, "`n")), "`n")
            if live.Has(key)
                rows.Push(live[key])
        loop Min(history.Length, this.logMax)
            rows.Push(history[history.Length - A_Index + 1])
        return rows
    }

    TaskFileStamp(path)
    {
        data := Buffer(36)
        if DllCall("GetFileAttributesExW", "Str", path, "Int", 0, "Ptr", data)
            return NumGet(data, 20, "UInt64") ":" NumGet(data, 28, "UInt") ":" NumGet(data, 32, "UInt")
        return ""
    }

    GetTaskStamp()
    {
        stamp := this.TaskFileStamp(A_ScriptDir "\SmartZip.log")
        loop files A_ScriptDir "\SmartZip.task.*"
            if A_LoopFileName ~= "^SmartZip\.task\.[0-9A-Fa-f-]{36}$"
                stamp .= "|" A_LoopFileName ":" this.TaskFileStamp(A_LoopFileFullPath)
        return stamp
    }

    RefreshLog()
    {
        if !this.settingsPanel
            return
        changed := this.GetTaskStamp() != this.logStamp
        if !changed
            for pid, token in this.liveOwners
                if this.TaskProcessToken(pid) != token
                {
                    changed := true
                    break
                }
        if changed
            try this.settingsPanel.RenderLog()
    }

    ReadLogHistory()
    {
        rows := [], occurrences := Map()
        for block in this.ReadLogBlocks()
        {
            entry := this.ParseLogBlock(block)
            if !entry
                continue
            if !entry.id
            {
                key := entry.time "|" entry.file "|"
                occurrences[key] := (occurrences.Has(key) ? occurrences[key] : 0) + 1
                entry.key := "legacy|" key occurrences[key]
            }
            else
                entry.key := entry.id
            rows.Push(entry)
        }
        return rows
    }

    ReadLogBlocks()
    {
        rows := []
        path := A_ScriptDir "\SmartZip.log"
        if FileExist(path)
            for block in StrSplit(FileRead(path, "UTF-8"), "`n===== SmartZip log =====")
                if Trim(block, "`r`n `t")
                    rows.Push(Trim(block, "`r`n"))
        return rows
    }

    ClearLog()
    {
        this.WithTaskLogLock(() => ReplaceUtf8TextFile(A_ScriptDir "\SmartZip.log", ""))
        this.settingsPanel.RenderLog()
    }

    TaskAction(entry)
    {
        switch entry.action
        {
            case "x": return "解压"
            case "a": return "压缩"
            case "o": return "用 7-Zip 打开"
            case "copy": return "复制"
            default: return "日志"
        }
    }

    CanRetryTask(entry)
    {
        return entry.sources.Length && (entry.result = "失败" || entry.result = "部分成功"
            || entry.result = "已取消" || entry.result = "已中断")
    }

    IsTaskPath(path) => path ~= 'i)^(?:[a-z]:\\|\\\\)[^"`r`n]*$'

    FormatLogDetail(entry)
    {
        s := "时间: " entry.time "`n操作: " this.TaskAction(entry) "`n状态: " (entry.result ? entry.result : "成功")
        if (entry.password || entry.passwordUsed)
            s .= "`n密码: ***"
        for option in entry.options
            s .= "`n参数: " option
        for path in entry.sources.Length ? entry.sources : [entry.file]
            s .= "`n输入: " path
        for path in entry.outputs
            s .= "`n产物: " path
        if entry.files
            s .= "`n输出: " entry.files " 个文件 / " this.FormatSize(entry.size) "（" entry.size " 字节）"
        if entry.steps.Length
        {
            SplitPath(entry.file, , &baseDir)
            s .= "`n`n处理步骤（" entry.steps.Length " 项）"
            for i, step in entry.steps
            {
                value := RegExReplace(this.ShortenStep(step, baseDir), "^\d\d:\d\d(?::\d\d)? ", "")
                s .= "`n" i ". " StrReplace(value, "`n", "`n    ")
            }
        }
        return s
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

    FormatTaskStep(entry, step)
    {
        SplitPath(entry.file, , &baseDir)
        step := RegExReplace(step, "^\d\d:\d\d(?::\d\d)? ", "")
        step := StrReplace(step, "`r`n", "`n")
        return "  - " StrReplace(this.ShortenStep(step, baseDir), "`n", "`n    ")
    }

    ; 保留原来的文本块格式，任务字段放在步骤之前。
    LogToText(entry)
    {
        text := "[" entry.time "] " entry.file "`n"
        text .= "  结果: " (entry.result ? entry.result : "成功") "`n"
        if entry.id
        {
            text .= "  任务: " entry.id " " entry.action "`n"
            if entry.result = "进行中" || entry.result = "排队中"
                text .= "  进程: " entry.owner " " entry.token "`n  顺序: " entry.order "`n"
            if entry.codePage
                text .= "  代码页: " entry.codePage "`n"
            if entry.passwordUsed
                text .= "  密码使用: 1`n"
            if entry.password
                text .= "  密码: " entry.password "`n"
            if entry.passwordMode
                text .= "  密码模式: " entry.passwordMode "`n"
            for option in entry.options
                text .= "  参数: " option "`n"
            for path in entry.sources
                text .= "  输入: " path "`n"
            for path in entry.outputs
                text .= "  产物: " path "`n"
        }
        if entry.files
            text .= "  输出: " entry.files " 个文件 / " entry.size " 字节`n"
        for step in entry.steps
            text .= this.FormatTaskStep(entry, step) "`n"
        return RTrim(text, "`r`n")
    }

    ParseLogBlock(block)
    {
        block := Trim(block, "`r`n `t")
        if !block
            return ""
        lines := StrSplit(block, "`n", "`r")
        entry := { time: "-", file: "（无法解析的记录）", result: "", action: "", id: "", key: "",
            codePage: "", owner: 0, token: 0, order: 0, files: 0, size: 0, options: [], sources: [], outputs: [], steps: [],
            passwordUsed: false, password: "", passwordMode: "" }
        if RegExMatch(lines[1], "^\[(\d{4}-\d\d-\d\d \d\d:\d\d:\d\d)\]\s*(.*)$", &m)
        {
            entry.time := m[1], entry.file := m[2]
            for i, line in lines
            {
                if (i = 1)
                    continue
                if entry.steps.Length && RegExMatch(line, "^    (.*)$", &field)
                    entry.steps[entry.steps.Length] .= "`n" field[1]
                else if RegExMatch(line, "^  - ?(.*)$", &field)
                    entry.steps.Push(field[1])
                else if RegExMatch(line, "^\s*结果[:：]\s*(.*)$", &field)
                    entry.result := field[1]
                else if RegExMatch(line, "^\s*输出[:：]\s*(\d+)\s*个文件\s*/\s*(\d+)\s*字节", &field)
                    entry.files := Integer(field[1]), entry.size := Integer(field[2])
                else if RegExMatch(line, "^  任务: ([0-9A-Fa-f-]{36}) ([xao]|copy)$", &field)
                    entry.key := entry.id := field[1], entry.action := field[2]
                else if entry.id && RegExMatch(line, "^  进程: (\d+) (\d+)$", &field)
                    entry.owner := Integer(field[1]), entry.token := Integer(field[2])
                else if entry.id && RegExMatch(line, "^  顺序: (\d+)$", &field)
                    entry.order := Integer(field[1])
                else if entry.id && RegExMatch(line, "^  代码页: (\d+)$", &field)
                    entry.codePage := field[1]
                else if entry.id && RegExMatch(line, '^  参数: (--[a-z-]+=[^"\x00-\x1F]+)$', &field)
                    entry.options.Push(field[1])
                else if entry.id && RegExMatch(line, "^  (输入|产物): (.*)$", &field) && this.IsTaskPath(field[2])
                    (field[1] = "输入" ? entry.sources : entry.outputs).Push(field[2])
                else if entry.id && RegExMatch(line, "^  密码使用: 1$")
                    entry.passwordUsed := true
                else if entry.id && RegExMatch(line, "^  密码: ([A-Za-z0-9+/=]+)$", &field)
                    entry.password := field[1]
                else if entry.id && RegExMatch(line, "^  密码模式: (ask|restart)$", &field)
                    entry.passwordMode := field[1]
                else if Trim(line)
                    entry.steps.Push(Trim(line))
            }
            if !entry.id && this.IsTaskPath(entry.file)
                this.ReadLegacyTask(entry)
        }
        else
            entry.steps.Push(block)
        return entry
    }

    ReadLegacyTask(entry)
    {
        entry.action := "x"
        entry.sources.Push(entry.file)
        SplitPath(entry.file, , &dir)
        ; 旧日志只知道步骤中的路径，若日志记有复制清理，则只采用移动结果。
        moved := [], copied := [], copyCancelled := false
        for step in entry.steps
        {
            if InStr(step, "复制已取消:") = 1
                copyCancelled := true
            if !RegExMatch(step, "^(移动|复制): ([^\r\n]+)$", &m)
                continue
            path := InStr(m[2], "…\") = 1 ? dir SubStr(m[2], 2) : m[2]
            if this.IsTaskPath(path)
                (m[1] = "复制" ? copied : moved).Push(path)
        }
        entry.outputs := !copyCancelled && copied.Length ? copied : moved
    }

    ; 关闭0/删除1/重命名2/命令行错误3/命令行正确4/其他5
    Loging(log, lineNum, level := 5)
    {
        if this.vaultProtected && (level = 3 || level = 4)
            log := "压缩工具命令已执行"
        if this.currentLog
            this.AddStep(RegExReplace(log, 'i)(?:^|\h)-p(?:"[^"\r\n]*"|[^\s"]*)', " -p***"))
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


class ini
{
    static map := {
            zipDir: ["", "set"],
            icon: ["", "set"],
            targetDir: ["", "set"],
            extractToSameNameFolder: [0, "set"],
            delSource: [0, "set"],
            delWhenHasPass: [0, "set"],
            successPercent: [0, "set"],
            logLevel: [0, "set"],
            nesting: [0, "set"],
            nestingMuilt: [0, "set"],
            hideRunSize: [10, "set"],
            cmdLog: [0, "set"],
            dynamicPassSort: [1, "set"],
            passProbe: [1, "set"],
            passProbeThreads: [0, "set"],
            passDictFile: ["", "set"],
            test: [0, "set"],
            partSkip: [0, "set"],
            autoRemovePass: [0, "set"],
            autoAddPass: [0, "set"],
            resultNotify: [1, "set"],
            compactSettings: [0, "set"],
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
            previewCache: [1, "set"],
            previewCacheMaxMB: [200, "set"],
            previewCacheMaxDays: [30, "set"],
            previewCacheMaxFiles: [200, "set"],
            mojibakeFix: [1, "set"],
            mojibakeExe: ["%SmartZipDir%\日文乱码处理软件.exe", "set"],
            openZipName: ["", "menu"],
            unZipName: ["", "menu"],
            previewName: ["解压前预览", "menu"],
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

    static mojibakeExe => this.Read("mojibakeExe", , "set") || this.map.mojibakeExe[1]

    static Read(Key, default := "", section := "") => IniRead(this.path, section, key, default)

    static setWrite(key, value := "") => this.Write(value, key, this.map.%key%[2])

    static Write(value := "", Key := "", section := "")
        {
            static sectionSave := section
            if section
                sectionSave := section
            this.WithWriteLock(() => IniWrite(value, this.path, sectionSave, key))
        }

    static Delete(section, key)
        {
            this.WithWriteLock(() => IniDelete(this.path, section, key))
        }

    static WithWriteLock(action)
    {
        path := StrLower(this.path)
        key := DllCall("ntdll\RtlComputeCrc32", "UInt", 0, "Str", path, "UInt", StrLen(path) * 2, "UInt")
        mutex := DllCall("CreateMutexW", "Ptr", 0, "Int", false, "Str", "Local\SmartZip.Config." key, "Ptr")
        if !mutex
            throw OSError()
        wasCritical := A_IsCritical
        Critical("On")
        acquired := false
        try
        {
            state := DllCall("WaitForSingleObject", "Ptr", mutex, "UInt", 3000, "UInt")
            acquired := state = 0 || state = 0x80
            if !acquired
                throw Error("配置文件暂时无法访问，请稍后重试。")
            return action.Call()
        }
        finally
        {
            if acquired
                DllCall("ReleaseMutex", "Ptr", mutex)
            DllCall("CloseHandle", "Ptr", mutex)
            Critical(wasCritical)
        }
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

PreviewFileHash(path)
{
    if !path || !FileExist(path)
        return ""
    hProv := 0
    if !DllCall("advapi32\CryptAcquireContextW", "Ptr*", &hProv, "Ptr", 0, "Ptr", 0, "UInt", 24, "UInt", 0xF0000000)
        return ""
    try
    {
        hHash := 0
        if !DllCall("advapi32\CryptCreateHash", "Ptr", hProv, "UInt", 0x800C, "Ptr", 0, "UInt", 0, "Ptr*", &hHash)
            return ""
        try
        {
            try
            {
                f := FileOpen(path, "r")
                try
                {
                    buf := Buffer(1048576)
                    while (read := f.RawRead(buf, buf.Size)) > 0
                        if !DllCall("advapi32\CryptHashData", "Ptr", hHash, "Ptr", buf, "UInt", read, "UInt", 0)
                            return ""
                }
                finally f.Close()
            }
            catch
                return ""
            hashBuf := Buffer(32, 0)
            hashLen := 32
            if !DllCall("advapi32\CryptGetHashParam", "Ptr", hHash, "UInt", 2, "Ptr", hashBuf, "UInt*", &hashLen, "UInt", 0)
                return ""
            hex := ""
            loop hashLen
                hex .= Format("{:02X}", NumGet(hashBuf, A_Index - 1, "UChar"))
            return hex
        }
        finally DllCall("advapi32\CryptDestroyHash", "Ptr", hHash)
    }
    finally DllCall("advapi32\CryptReleaseContext", "Ptr", hProv, "UInt", 0)
}

PreviewCacheFile(path, keyExtra := "", hash := "")
{
    if !path || !FileExist(path)
        return ""
    if hash = ""
        hash := PreviewFileHash(path)
    if !hash
        return ""
    key := StrLower(path) "|" hash "|" keyExtra
    crc := DllCall("ntdll\RtlComputeCrc32", "UInt", 0, "Str", key, "UInt", StrLen(key) * 2, "UInt")
    return PreviewCacheDir() "\preview_" Format("{:08X}", crc & 0xFFFFFFFF) ".cache"
}

PreviewCacheDir()
{
    base := EnvGet("LOCALAPPDATA")
    if !base
        base := A_AppData
    return base "\SmartZip\PreviewCache"
}

PreviewCacheTrim()
{
    dir := PreviewCacheDir()
    if !DirExist(dir)
        return
    maxMB := Integer(ini.Read("previewCacheMaxMB", "200", "set") || 200)
    maxDays := Integer(ini.Read("previewCacheMaxDays", "30", "set") || 30)
    maxFiles := Integer(ini.Read("previewCacheMaxFiles", "200", "set") || 200)
    arr := []
    loop files dir "\preview_*.cache"
        arr.Push({ path: A_LoopFilePath, time: FileGetTime(A_LoopFilePath, "M"), size: FileGetSize(A_LoopFilePath) })
    loop arr.Length - 1
    {
        i := A_Index
        while (i >= 1 && StrCompare(arr[i].time, arr[i + 1].time) < 0)
        {
            tmp := arr[i], arr[i] := arr[i + 1], arr[i + 1] := tmp
            i--
        }
    }
    total := 0, kept := 0
    for item in arr
    {
        expired := maxDays > 0 && DateDiff("D", item.time, A_Now) > maxDays
        tooMany := maxFiles > 0 && kept >= maxFiles
        tooLarge := maxMB > 0 && total + item.size > maxMB * 1024 * 1024
        if (expired || tooMany || tooLarge)
        {
            try FileDelete(item.path)
        }
        else
            total += item.size, kept++
    }
}

PreviewCacheClear()
{
    dir := PreviewCacheDir()
    if !DirExist(dir)
        return 0
    count := 0
    loop files dir "\preview_*.cache"
    {
        try
        {
            FileDelete(A_LoopFilePath)
            count++
        }
    }
    return count
}

CacheEncode(value) => StrReplace(StrReplace(StrReplace(StrReplace(value, "%", "%25"), "`t", "%09"), "`r", "%0D"), "`n", "%0A")

CacheDecode(value) => StrReplace(StrReplace(StrReplace(StrReplace(value, "%0A", "`n"), "%0D", "`r"), "%09", "`t"), "%25", "%")

CleanOldBackups()
{
    for prefix in ["backup_update_", "backup_before_"]
    {
        arr := []
        loop files A_ScriptDir "\\" prefix "*", "D"
            arr.Push({ path: A_LoopFilePath, time: FileGetTime(A_LoopFilePath, "M") })
        if (arr.Length <= 3)
            continue
        loop arr.Length - 1
        {
            i := A_Index
            while (i >= 1 && StrCompare(arr[i].time, arr[i + 1].time) < 0)
            {
                tmp := arr[i], arr[i] := arr[i + 1], arr[i + 1] := tmp
                i--
            }
        }
        for i, item in arr
            if (i > 3)
                try DirDelete(item.path, 1)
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
    if RegExMatch(text, "pid=(\d+)", &m)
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
    if RegExMatch(p, "[\x00-\x08\x0A-\x1F]")
        return false
    for marker in ["锟斤拷", "烫烫烫", "屯屯屯", "ï»¿", "â€", "Ã¤", "Ã©"]
        if InStr(p, marker)
            return false
    if RegExMatch(p, "^\?+$")
        return false
    return true
}

; 分类通过同一份 INI 中的密码编号关联，读取后按密码值关联，便于重新排序。
ReadPasswordSection(path, credential := 0)
{
    return ParsePasswordLibrary(ReadTextFileAuto(path), credential)
}

ParsePasswordLibrary(text, credential := 0)
{
    static maxPasswords := 2000
    res := { values: [], counts: [], categories: Map(), memberships: Map(), lastCategoryId: 0, lastPass: "", changed: false, total: 0 }
    vault := PasswordVault.Parse(text)
    if vault
        text := PasswordVault.Open(vault, credential)

    section := ""
    kept := []
    seen := Map()
    oldCounts := Map()
    oldMemberships := Map()
    for line in StrSplit(text, "`n", "`r")
    {
        if RegExMatch(line, "^\s*\[(.*?)\]\s*$", &m)
        {
            section := Trim(m[1])
            continue
        }
        if section = "temp" && RegExMatch(line, "i)^\s*lastPass\s*=(.*)$", &m)
            res.lastPass := m[1]
        if section != "password" && section != "passwordSort" && section != "passwordCategories" && section != "passwordCategory"
            continue
        if section = "passwordCategories" && RegExMatch(line, "i)^\s*lastId\s*=\s*(\d+)\s*$", &m)
        {
            res.lastCategoryId := Max(res.lastCategoryId, Integer(m[1]))
            continue
        }
        if !RegExMatch(line, "^\s*(\d+)\s*=(.*)$", &m)
            continue
        index := Integer(m[1])
        if section = "passwordSort"
        {
            oldCounts[index] := IsNumber(m[2]) ? Number(m[2]) : 0
            continue
        }
        if section = "passwordCategories"
        {
            if index > 0 && Trim(m[2]) != ""
            {
                res.categories[index] := m[2]
                res.lastCategoryId := Max(res.lastCategoryId, index)
            }
            continue
        }
        if section = "passwordCategory"
        {
            if IsInteger(m[2])
                oldMemberships[index] := Integer(m[2])
            continue
        }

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
        kept.Push([index, p])
    }

    for i, item in kept
    {
        if item[1] != i
            res.changed := true
        res.values.Push(item[2])
        res.counts.Push(oldCounts.Get(item[1], 0))
        category := oldMemberships.Get(item[1], 0)
        if res.categories.Has(category)
            res.memberships[item[2]] := category
    }
    if res.values.Length != res.total
        res.changed := true
    return res
}

;启动时修复密码库：先备份原 ini，再重写 password/passwordSort
RepairPasswordDatabase()
{
    ini.WithWriteLock(RepairPasswordDatabaseLocked)
}

RepairPasswordDatabaseLocked()
{
    path := ini.path
    if !FileExist(path)
        return
    text := ReadTextFileAuto(path)
    if PasswordVault.HasSection(text)
        return
    info := ParsePasswordLibrary(text)
    if !info.changed
        return

    backup := path ".passwordbak_" FormatTime(A_Now, "yyyyMMdd_HHmmss")
    try FileCopy(path, backup, 0)
    catch
        return

    WritePasswordLibrary(path, info)
}

WritePasswordLibrary(path, info, credential := 0, protection := unset)
{
    ; Publish the entries, counts and assignments together, keeping the other INI sections intact.
    original := ReadTextFileAuto(path, &encoding)
    if original = "" && FileExist(path) && FileGetSize(path) > 3
        throw Error("无法读取配置文件，请稍后重试。")
    vault := PasswordVault.Parse(original)
    if vault && !PasswordVault.Matches(vault, credential)
        throw Error("密码库保护已更改，请重新解锁。")
    mode := IsSet(protection) ? protection : vault ? vault.mode : ""
    text := "", keep := true, section := "", hasTemp := false
    for line in StrSplit(original, "`n", "`r")
    {
        if RegExMatch(line, "^\s*\[(.*?)\]\s*$", &m)
        {
            section := Trim(m[1])
            keep := !RegExMatch(section, "i)^password(?:Sort|Category|Categories|Vault)?$")
            if section = "temp" && !hasTemp
            {
                hasTemp := true
                text .= line "`r`n"
                if !mode && info.lastPass != ""
                    text .= "lastPass=" info.lastPass "`r`n"
                continue
            }
        }
        if keep && !(section = "temp" && RegExMatch(line, "i)^\s*lastPass\s*="))
            text .= line "`r`n"
    }
    if !mode && !hasTemp && info.lastPass != ""
        text .= "[temp]`r`nlastPass=" info.lastPass "`r`n"
    passwords := "[password]`r`n", counts := "[passwordSort]`r`n"
    categories := "[passwordCategories]`r`nlastId=" info.lastCategoryId "`r`n", memberships := "[passwordCategory]`r`n"
    for id, name in info.categories
        categories .= id "=" name "`r`n"
    for i, value in info.values
    {
        if i > 2000
            break
        passwords .= i "=" value "`r`n"
        counts .= i "=" info.counts[i] "`r`n"
        if info.memberships.Has(value)
            memberships .= i "=" info.memberships[value] "`r`n"
    }
    library := passwords "`r`n" counts "`r`n" categories "`r`n" memberships
    if mode
        library := PasswordVault.Seal(library "`r`n[temp]`r`nlastPass=" info.lastPass "`r`n", credential, mode)
    text := RTrim(text, "`r`n") "`r`n`r`n" library
    if encoding = "CP0"
    {
        encoded := Buffer(StrPut(text, "CP0"))
        StrPut(text, encoded, "CP0")
        if !(StrGet(encoded, "CP0") == text)
            encoding := "UTF-16"
    }
    ReplaceTextFile(path, text, encoding)
}

ReplaceUtf8TextFile(path, contents) => ReplaceTextFile(path, contents)

ReplaceTextFile(path, contents, encoding := "UTF-8")
{
    tmp := path ".tmp." DllCall("GetCurrentProcessId", "UInt")
    try
    {
        f := FileOpen(tmp, "w", encoding)
        try f.Write(contents)
        finally f.Close()
        FileMove(tmp, path, 1)
    }
    finally
        if FileExist(tmp)
            try FileDelete(tmp)
}

;导入文本/旧 ini 时自动识别 UTF-8（含 BOM）和 ANSI/UTF-16
ReadTextFileAuto(path, &encoding := "")
{
    encoding := "CP0"
    if !FileExist(path)
        return ""

    try
    {
        f := FileOpen(path, "r")
        b := Buffer(3, 0)
        f.Pos := 0
        f.RawRead(b, 3)
        f.Close()
    }
    catch
        return ""

    b0 := NumGet(b, 0, "UChar")
    b1 := NumGet(b, 1, "UChar")
    b2 := NumGet(b, 2, "UChar")
    if (b0 = 0xEF && b1 = 0xBB && b2 = 0xBF)
    {
        encoding := "UTF-8"
        return FileRead(path, "UTF-8")
    }
    if (b0 = 0xFF && b1 = 0xFE) || (b0 = 0xFE && b1 = 0xFF)
    {
        encoding := "UTF-16"
        return FileRead(path)
    }

    try u := FileRead(path, "UTF-8")
    if (u != "" && !InStr(u, Chr(0xFFFD)) && RegExMatch(u, "[^\x00-\x7F]"))
    {
        encoding := "UTF-8-RAW"
        return u
    }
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
        ini.setWrite("passProbe", 1)
        ini.setWrite("passProbeThreads", 0)
        ini.setWrite("passDictFile")
        ini.setWrite("autoRemovePass", 0)
        ini.setWrite("targetDir")
        ini.setWrite("test", 0)
        ini.setWrite("successPercent", 90)
        ini.setWrite("logLevel", 0)
        ini.setWrite("cmdLog", 0)
        ini.setWrite("hideRunSize", ini.map.hideRunSize[1])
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
        ini.setWrite("previewCache", 1)
        ini.setWrite("previewCacheMaxMB", 200)
        ini.setWrite("previewCacheMaxDays", 30)
        ini.setWrite("previewCacheMaxFiles", 200)
        ini.setWrite("mojibakeFix", 1)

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

        ini.Write("666666<--->", 1, "renameName")

        ini.Write("^[ 	]+<--->", 1, "renameExp")
        ini.Write("[ 	]+$<--->", 2)

        ini.Write(, 1, "excludeExt")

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
        if ini.Read("previewCache", , "set") = ""
            ini.setWrite("previewCache", 1)
        if ini.Read("previewCacheMaxMB", , "set") = ""
            ini.setWrite("previewCacheMaxMB", 200)
        if ini.Read("previewCacheMaxDays", , "set") = ""
            ini.setWrite("previewCacheMaxDays", 30)
        if ini.Read("previewCacheMaxFiles", , "set") = ""
            ini.setWrite("previewCacheMaxFiles", 200)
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
        mi := ini.Read("mojibakeExe", , "set")
        mi2 := ToSmartZipPath(mi)
        ; 旧配置可能把随包程序名存成了问号或 Unicode 替换字符。
        if RegExMatch(mi2, "i)^%SmartZipDir%\\([^\\]+)\.exe$", &toolName)
            && (InStr(toolName[1], "?") || (InStr(toolName[1], "��") && !FileExist(RelativePath(mi2))))
            ini.setWrite("mojibakeExe")
        else if mi2 != mi
            ini.setWrite("mojibakeExe", mi2)
    }

    EnsureIniCoreDefaults()

    if !iniExist || version != buildVersion
        ini.setWrite("version", buildVersion)
}

EnsureIniCoreDefaults()
{
    ; 旧版或下载版 ini 可能只有 [set]，为缺失的列表填入默认规则。
    for section, defaults in Map("ext", ["zip", "rar", "7z", "001", "cab", "bz2", "gz", "gzip", "tar"],
        "extExp", ["^\d+$", "zi", "7", "z"], "extForOpen", ["iso", "apk", "wim", "exe"],
        "excludeName", [".DS_Store", "__MACOSX", "Thumbs.db"],
        "renameExt", ["mp+3<--->mp3", "MOV.bz2<--->zip", "MOV<--->zip", "pdf<--->rar", "7zz<--->7z",
            "jpg<--->rar", "png<--->rar", "r32<--->rar", "txt<--->rar", "gif<--->rar", "mp4<--->zip"])
    {
        ; A blank first entry is kept when a user explicitly clears the list.
        try IniRead(ini.path, section, 1)
        catch
        {
            for i, value in defaults
                ini.Write(value, i, section)
        }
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
