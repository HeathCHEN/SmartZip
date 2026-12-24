;@Ahk2Exe-SetName         SmartZip
;@Ahk2Exe-SetDescription  7-zip的功能扩展
;@Ahk2Exe-SetCopyright    Copyright (c) since 2022
;@Ahk2Exe-SetCompanyName  viv
;@Ahk2Exe-SetOrigFilename SmartZip.exe
;@Ahk2Exe-SetMainIcon     ico.ico
;@Ahk2Exe-SetFileVersion 4.15.0.0
;@Ahk2Exe-SetProductVersion 4.15.0
;@Ahk2Exe-ExeName SmartZip.exe
buildVersion := 117
MainVersion := "4.15-candidate69"
;Msgbox FormatTime(A_Now, "yyyy/M/d H:m:s")
buileTime := "2026/12/25 03:30:00"
app := "SmartZip"
#SingleInstance off
#NoTrayIcon
#Include ui\SettingsPanel.ahk
#Include ui\ArchivePreview.ahk
#Include ui\PopupStyle.ahk
#Include ui\Localization.ahk
#Include ui\LocalizationStrings.ahk
#Include NetworkCopy.ahk
#Include PasswordVault.ahk
#Include ProbeCache.ahk
#Include EmbeddedArchive.ahk
#Include ArchiveDetect.ahk

; 外部密码库可能在 UNC/映射网络盘上。父进程没法给 FileRead 加超时，这里提供一个
; 只读探测子进程：父进程限时等待，超时就结束子进程，避免界面卡在 SMB 超时。
; 子进程只把“可读/不存在/为空/读取失败”写到临时状态文件，不传回任何密码内容。
if A_Args.Length && A_Args[1] = "--sz-vault-probe"
{
    probePath := "", probeOut := ""
    for arg in A_Args
    {
        if SubStr(arg, 1, 16) = "--sz-vault-path="
            probePath := SubStr(arg, 17)
        else if SubStr(arg, 1, 21) = "--sz-vault-probe-out="
            probeOut := SubStr(arg, 22)
    }
    probeStatus := "unreadable"
    try
    {
        if !probePath || !FileExist(probePath)
            probeStatus := "missing"
        else
        {
            probeText := ReadTextFileAuto(probePath)
            if Trim(probeText, " `t`r`n") != ""
                probeStatus := "ok"
            else if probeText != "" || FileGetSize(probePath) = 0
                probeStatus := "empty"
            else
                probeStatus := "unreadable"
        }
    }
    if probeOut
        try FileAppend(probeStatus, probeOut, "UTF-8")
    ExitApp(probeStatus = "ok" ? 0 : 1)
}

ini.Init(A_ScriptDir "\" app ".ini")
ini.WithWriteLock(IniCreate)
CleanOldBackups()
CleanupStaleTempDirs()
RepairPasswordDatabase()

;目录监视：由设置页或登录启动项拉起同一个程序，进入后台后不再打开设置窗口
if A_Args.Length && A_Args[1] = "--watch"
{
    if !UpdateLockActive()
        WatchService.Run()
    ExitApp(0)
}

;环境/版本信息：纯无头输出 JSON，不构造界面对象，不读取/输出密码库或敏感配置值。
if A_Args.Length && A_Args[1] = "info"
    ExitApp(CliInfo(A_Args))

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
    pausedTasks := Map()
    vaultProtected := false
    vaultCredential := 0
    vaultLockedIssue := false
    cmdExitCode := -1
    checkGui := ""
    checkResults := []
    checkCancelled := false
    testOutput := ""
    prepGui := ""
    prepText := ""
    extractSucceeded := false
    emptyExtraction := false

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

        ;兼容模式：用户配置的是官方 7-Zip（版本号不带 ZS，没有 zstd/brotli/lz4），
        ;而程序目录里带着内置的 7-Zip ZS 时，自动改用内置版本，免得没改设置就解不了新格式。
        this.zsCompatible := false
        if !InStr(ZipVersionString(this.7z), "ZS")
        {
            bundledDir := A_ScriptDir "\7-zip"
            if FileExist(bundledDir "\7z.exe") && FileExist(bundledDir "\7zG.exe") && FileExist(bundledDir "\7zFM.exe")
            {
                if InStr(ZipVersionString(bundledDir "\7z.exe"), "ZS")
                {
                    this.7z := bundledDir "\7z.exe"
                    this.7zG := bundledDir "\7zG.exe"
                    this.7zFM := bundledDir "\7zFM.exe"
                    this.zsCompatible := true
                }
            }
        }
    }

    Init(argsArr)
    {
        this.codePage := ""
        this.commandOptions := { args: [], values: Map(), renames: Map(), excludes: [] }

        ;内部参数：并行解压时由主进程传给后台工作进程，普通用户无需关心
        this.worker := false
        ; 下载监视按右键「智能解压」流程执行：展示流程模式仍走交互 UI，静默模式由 --notify=off 统一静默。
        this.watchVaultPrompt := false
        ; 下载监视分阶段通知：解压完成/复制完成分别触发时使用的当前监视项与一次性标记。
        this.watchNotifyItem := 0
        this.watchNotifyExtract := false
        this.watchNotifyCopy := false
        this.watchCopyFailureStart := 0
        ; 下载监视把源文件临时改名（xxx.解压中）时，用原路径生成正确的输出名/后缀/冲突编号。
        this.sourceAliasPath := ""
        ; 下载监视嵌套解压：当前活跃层的 .解压中 占用、别名映射和链路/进度（item 318）。
        this.watchChainLayers := []
        this.watchChainStack := []
        this.watchActiveLayer := 0
        this.watchAliasPaths := Map()
        this.watchSourcePath := ""
        this.resultPath := ""
        this.commandReportPath := ""
        this.childReportPath := ""
        this.defaultDirOverride := ""
        this.queuedTaskId := ""
        ;右键菜单/父进程传进来的单调时钟起点（QPC），只在同一台机器本次启动内有效
        this.handoffStart := 0
        ;同一次显式多选/拖入/多路径提交的批次编号，由父进程生成
        this.batchId := ""
        ;内部诊断：只输出分卷归组计划，不解压、不弹窗（自动化测试用）
        this.volumePlanOnly := false
        this.volumePlanOut := ""
        this.forceHeadless := false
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
            else if RegExMatch(v, "^--sz-start=(\d{1,19})$", &handoff)
                this.handoffStart := Integer(handoff[1]), argsArr.RemoveAt(i)
            else if RegExMatch(v, "^--sz-batch=([0-9A-Fa-f-]{36})$", &batch)
                this.batchId := batch[1], argsArr.RemoveAt(i)
            else if v = "--sz-plan"
                this.volumePlanOnly := true, argsArr.RemoveAt(i)
            else if SubStr(v, 1, 14) = "--sz-plan-out="
                this.volumePlanOut := SubStr(v, 15), argsArr.RemoveAt(i)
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

        if RegExMatch(argsArr[1], "^(?:[xoa]|copy|preview|t|xto|xhere|plan|list|detect)$")
            this.to := argsArr[1], argsArr.RemoveAt(1)	;根据第一个传入参数决定动作
        else
            this.to := "x"

        ;plan/list/detect 是纯无头只读命令：任何情况下都不弹密码库解锁/提示/确认窗。
        if this.to = "plan" || this.to = "list" || this.to = "info" || this.to = "detect"
            this.forceHeadless := true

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
            {
                loop files RTrim(i, "\"), "DF"
                    this.arr.Push(A_LoopFileFullPath)
            }
            else if (this.commandReportPath || this.childReportPath || this.to = "copy" || this.to = "plan" || this.to = "list" || this.to = "detect")
            {
                FileAppend("SmartZip: 输入路径不存在：" i "`n", "**", "UTF-8-RAW")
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

        ;右键「解压到…」先让用户选目标文件夹；「解压到当前位置」直接解到原包旁边
        if this.to = "xto"
        {
            folder := DirSelect(this.defaultDir, 0, "选择解压到的文件夹")
            if !folder
                ExitApp(0)
            this.commandOptions.values["output"] := folder
            this.commandOptions.args.Push("--output=" folder)
            this.to := "x"
        }
        else if this.to = "xhere"
        {
            this.commandOptions.values["output"] := "source"
            this.commandOptions.values["layout"] := "direct"
            this.commandOptions.args.Push("--output=source", "--layout=direct")
            this.to := "x"
        }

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
        this.timeline := []
        this.stageStack := []
        this.stageSeq := 0
        this.taskFinishing := false

        this.settingsLoaded := false
        this.outputs := []
        this.failures := []
        this.skips := []
        this.pendingDeleteSources := []
        this.deletedSources := []
        this.sourceDeleteFailures := []
        this.usedPasses := []
        this.successCount := 0
        this.failReason := ""
        this.lastErrorLine := ""
        this.error := false
        this.passwordCountsDirty := false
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
        this.watchNotifyExtract := false
        this.watchNotifyCopy := false
        this.watchCopyFailureStart := 0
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
        ;开启时按文件内容识别伪装后缀的压缩包；关闭时不扫描内容，也不把普通文件交给解压器隐式嗅探。
        this.embeddedAuto := 1
        this.detectedArchiveFormat := ""
        this.backendUnavailable := false
        this.bsdtarFallback := 1
        this.bsdtarExe := ""
        this.mojibakeFix := 1
        this.mojibakeExe := ""

        this.ext := Map()
        this.extExp := []
        ;renameExt 在“用 7-Zip 打开”(o) 里也会用到，这里先读，避免没走解压流程时取不到
        this.renameExtMap := Map()

        ini.ReadLoop("ext", this.ext, true)
        ; 旧配置的 [ext] 可能只有早期默认项；运行时按内置已知扩展名补全，保证
        ; 关闭「自动识别后缀伪装」后仍处理 tgz/tbz2/jar 等历史格式。只影响本次
        ; 运行，不改用户 ini，也不做内容嗅探。
        for builtinExt in BuiltinArchiveExtensions()
            if !this.ext.Has(builtinExt)
                this.ext[builtinExt] := true
        ini.ReadLoop("extExp", this.extExp)
        ini.ReadLoop("renameExt", this.renameExtMap, , true)

        this.logLevel := ini.logLevel

        this.vaultProtected := PasswordVault.HasSection(PasswordVault.SourceText())
        this.vaultCredential := 0
        this.vaultPrompted := false
        this.cmdLog := ini.cmdLog && !this.vaultProtected
        this.hideRunSize := ini.hideRunSize

        if this.logLevel || this.cmdLog
            OnExit(ExitLog)

        return this

        ExitLog(*)
        {
            ; 只有开启密码库保护时才脱敏；未开启保护时日志保留明文（保护开启时 cmdLog 已禁用）。
            protected := this.IsVaultProtectedNow()
            if this.log
                FileAppend((protected ? RedactSecrets(this.log) : this.log) "`n", A_ScriptDir "\log.txt", "UTF-8")
            if this.testLog
                FileAppend((protected ? RedactSecrets(this.testLog) : this.testLog) "`n", A_ScriptDir "\cmdLog.txt", "UTF-8")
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
            "copy-to", "", "code-page", "", "as-ext", "", "rename-ext", "", "exclude-ext", "", "exclude-name", "", "parallel", "", "precheck", "on|off", "password", "")
        static compression := Map("format", "zip|7z|tar", "level", "", "output", "", "name", "", "result", "",
            "password", "", "volume", "", "solid", "on|off", "method", "lzma2|zstd|brotli|lz4|lz5",
            "threads", "", "delete-source", "on|off", "encrypt-header", "on|off", "exclude-ext", "", "exclude-name", "")
        static copying := Map("to", "", "result", "")
        static extension := "[a-zA-Z0-9_+\-]{1,24}"
        allowed := (this.to = "x" || this.to = "xto" || this.to = "xhere") ? extraction : this.to = "a" ? compression : this.to = "copy" ? copying
            : this.to = "preview" ? Map("code-page", "")
            : this.to = "t" ? Map("result", "", "notify", "on|off", "password", "")
            : this.to = "plan" ? Map("result", "")
            : this.to = "list" ? Map("result", "", "code-page", "", "password", "", "limit", "")
            : this.to = "detect" ? Map("result", "", "code-page", "", "password", "", "verify", "on|off",
                "encoding", "on|off", "precheck", "on|off", "precheck-dir", "", "deep", "on|off")
            : Map()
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
                case "precheck-dir":
                    if !this.IsTaskPath(value) || !DirExist(value)
                        throw ValueError("--precheck-dir 需要已存在的绝对文件夹路径。")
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
                case "parallel", "threads":
                    if !(value ~= "^\d{1,2}$") || value > 64
                        throw ValueError("--" key " 需要 0 到 64 的整数。")
                case "limit":
                    if !(value ~= "^\d{1,7}$") || value > 1000000
                        throw ValueError("--limit 需要 0 到 1000000 的整数（0 表示不限制）。")
                case "volume":
                    value := StrLower(value)
                    if !(value ~= "^\d{1,6}[bkmg]?$")
                        throw ValueError("--volume 需要类似 100m、1g 的大小（可用 b/k/m/g 结尾）。")
            }
            options.values[key] := value
            ; 压缩密码不能进入通用参数存档/任务重试参数，改由任务密码记录机制保存与脱敏。
            if key != "password"
                options.args.Push("--" key "=" value)
        }
        for arg in args
            if arg ~= "^--[a-z-]+=" && !FileExist(arg)
                throw ValueError("选项应写在文件路径之前：" arg)
    }

    ; worker / --result / 子进程报告 / --notify=off 都属于无人值守静默模式：
    ; 不弹窗、不显示独立进度窗，只写日志与结果 JSON。
    SilentMode()
    {
        return this.forceHeadless || this.worker || this.commandReportPath || this.childReportPath
            || this.commandOptions.values.Get("notify", "") = "off"
    }

    ValidOutputName(name)
    {
        return !(name ~= 'i)[<>:"/\\|?*]|[ .]$|^(?:con|prn|aux|nul|conin\$|conout\$|com[0-9¹²³]|lpt[0-9¹²³])\s*(?:\.|$)')
    }

    Exec()
    {
        ;内部诊断入口：只把“选中文件 → 分卷组”的归一结果写出来，供无头回归测试断言。
        if this.volumePlanOnly
        {
            this.WriteVolumePlan()
            return
        }

        ;公开无头只读命令：plan / list 不创建任务日志、不弹任何界面。
        if this.to = "plan"
            ExitApp(this.WriteVolumePlan())
        if this.to = "list"
        {
            listExit := 1
            try listExit := this.ListArchives()
            catch as err
            {
                try FileAppend("SmartZip: " err.Message "`n", "**", "UTF-8-RAW")
                listExit := 1
            }
            ExitApp(listExit)
        }
        if this.to = "detect"
        {
            detectExit := 1
            try detectExit := this.DetectArchives()
            catch as err
            {
                try FileAppend("SmartZip: " err.Message "`n", "**", "UTF-8-RAW")
                detectExit := 1
            }
            ExitApp(detectExit)
        }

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
        this.passwordCountsDirty := false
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
        this.embeddedInfo := ""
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
        this.extractSucceeded := false
        this.emptyExtraction := false
        this.vaultLockedIssue := false
        this.pendingDeleteSources := []
        this.deletedSources := []
        this.sourceDeleteFailures := []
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
                case "t": this.CheckArchives()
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
        {
            this.ClosePrepStatus()
            this.FinishTask()
        }
        commandExit := reportsResult ? this.WriteCommandReport() : 0
        if this.to = "copy" && !this.commandReportPath && (!this.completedEntry || this.completedEntry.result != "成功")
            commandExit := 1
        if this.to = "t" && !reportsResult && (this.failures.Length || this.wasCancelled)
            commandExit := 1
        if executionError && !this.SilentMode()
            MsgBox("处理任务时发生异常：`n`n" executionError, app " - 任务失败", "IconX")

        ;结果已经写回磁盘，主动让资源管理器刷新目标文件夹，免得用户还要手动 F5
        if !this.multiSpawned
        {
            if this.to = "a"
                this.RefreshExplorer(A_WorkingDir)
            else if this.defaultDir
                this.RefreshExplorer(this.defaultDir)
        }

        ;检查压缩包结束后单独汇总，完整/缺失分卷/损坏分别列出
        if this.to = "t" && !executionError && !this.SilentMode() && !this.wasCancelled
            this.ShowCheckNotify()

        ;解压结束后统一给一个结果通知，包含最终走到哪一步
        if this.to = "x" && !this.multiSpawned && !executionError && !this.SilentMode()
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
        if !this.SilentMode() && this.to = "x" && this.openFolderAfter && this.successCount > 0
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

        if this.cmdHide && !this.guiShow && !this.multiSpawned && !this.SilentMode()
        {
            ToolTip("处理完成")
            Sleep(2000)
            ToolTip()
        }
        if !this.setShow
            ExitApp(commandExit)
    }

    ;解压临时目录放在当前用户的 %TEMP% 下，并先建一个随机父目录，
    ;让 7-Zip 创建的子目录继承“仅当前用户可访问”的 ACL，避免 C:\SZ_ 的跨用户读写问题。
    CreateExtractionTempRoot()
    {
        base := RTrim(A_Temp, "\")
        if !base
            return ""
        loop 20
        {
            root := base "\SmartZip-" A_TickCount "-" Random(100000, 999999)
            try DirCreate(root)
            catch
                continue
            if DirExist(root)
                return root
        }
        return ""
    }

    ;解压前预检：只处理 20 MB 以上的外层包，避免小文件多一次 7-Zip 调用。
    PrecheckExtraction(path)
    {
        target := A_WorkingDir
        if SubStr(target, 1, 2) = "\\"	;UNC 路径无法查询剩余空间
            return true
        pre := ArchiveDetect.SpaceSummary(this, path, target)
        if !pre.checked
            return true
        this.AddStep("预检: 解压后约 " this.SizeText(pre.needBytes) "，目标盘剩余 " this.SizeText(pre.targetFreeBytes) "，临时盘剩余 " this.SizeText(pre.tempFreeBytes))
        if pre.conflicts
            this.AddStep("预检: " pre.conflicts " 个同名项已存在，将自动编号")
        if pre.enough
            return true
        msg := "预计解压后约 " this.SizeText(pre.needBytes) "。`n`n目标盘剩余空间: " this.SizeText(pre.targetFreeBytes)
            . "`n临时盘剩余空间: " this.SizeText(pre.tempFreeBytes)
        if pre.conflicts
            msg .= "`n`n另有 " pre.conflicts " 个同名项，继续时会自动编号。"
        if this.SilentMode() || !this.resultNotify
        {
            this.AddFailure(path, "磁盘空间不足：" msg)
            return false
        }
        if MsgBox(msg "`n`n仍要继续解压吗？", "SmartZip - 磁盘空间不足", "Icon! YN Default2") = "No"
        {
            this.AddSkip(path, "磁盘空间不足，已取消")
            return false
        }
        return true
    }
    PrecheckScan(acc, line)
    {
        ; 7z 对 .7z.001 这类 split 包会先列出外层容器（把内层 .7z 当成一个条目，
        ; 带 Size = 整个 split 大小），再在 ---------- 之后列出内层真实条目。
        ; 只统计分隔线之后的条目，避免把同一份数据算两遍（600MB 被报成 1.2GB）。
        if line = "----------"
        {
            acc.inEntries := true
            return ""
        }
        if !acc.HasProp("inEntries") || !acc.inEntries
            return ""
        if RegExMatch(line, "^Size = (\d+)$", &m)
            acc.size += Integer(m[1])
        else if RegExMatch(line, "^Path = (.+)$", &p)
        {
            name := StrSplit(p[1], "\")[1]
            if name != ""
                acc.names[name] := true
        }
        return ""
    }

    ScheduleSourceDelete(path, pass, part, isNested)
    {
        if isNested || part != -1
            return
        if this.delSource || (pass && this.delWhenHasPass)
        {
            if !path
                return
            ; 按完整路径去重；不同目录的同名文件是不同的源文件，各自入队、各自删除。
            key := StrLower(path)
            for old in this.pendingDeleteSources
                if StrLower(old) = key
                    return
            this.pendingDeleteSources.Push(path)
        }
    }

    Unzip(loopPath := "", nestingDepth := 0)
    {
        if !loopPath
        {
            this.pendingDeleteSources := []
            if !this.settingsLoaded
                this.LoadUnzipSettings()
            arr := this.arr
            if this.zsCompatible
                this.AddStep("兼容模式: 配置的 7-Zip 不支持 zstd，已改用内置 7-Zip ZS")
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

            tmpRoot := this.CreateExtractionTempRoot()
            if !tmpRoot
            {
                this.AddFailure(i, "无法创建临时解压目录")
                continue
            }
            this.temp := tmpRoot
            tmpDir := tmpRoot "\x"
            try
            {
            count := 0

            ; 单文件入口也要做分卷归一：选中后卷时自动从第一卷解压；缺主卷/缺卷直接
            ; 明确失败。不能把后卷当独立压缩包硬解，否则 7z 要么报不是压缩包，要么只
            ; 看到后段内容（磁盘空间估算也会随选中卷不同而不同）。
            part := this.IsPart(i)
            if part = 0
            {
                vol := ArchiveDetect.Volumes(i)
                reason := ""
                if !vol.firstExists
                {
                    reason := "分卷不齐全，停止解压：找不到第一卷（" this.BaseName(i) " 是后续分卷）：" vol.first
                    if vol.missing.Length
                        reason .= "`n缺少分卷：" this.JoinFileNames(vol.missing, 8)
                }
                else if vol.missing.Length
                    reason := "分卷不齐全，停止解压：分卷不连续，缺少：" this.JoinFileNames(vol.missing, 8)
                else if vol.zero.Length
                    reason := "分卷不齐全，停止解压：分卷为空，可能未下载完整：" this.JoinFileNames(vol.zero, 8)
                if reason
                {
                    this.AddFailure(i, reason)
                    this.AddStep("失败: " reason)
                    if !loopPath
                        this.ShowVolumeNotices([reason])
                    continue
                }
                note := "选中的是后续分卷，已自动归一到第一卷：" this.BaseName(vol.first)
                this.AddStep(note)
                if !loopPath
                    this.ShowVolumeNotices([note])
                i := vol.first
                ; 任务记录/结果报告也写归一到的主卷，而不是用户点中的后卷。
                if !loopPath
                    this.arr[A_Index] := vol.first
                part := 1
            }
            ; 分卷不齐全时立即停止：不再扫描内嵌/列目录/试密码/递归解压，
            ; 也不把分卷当损坏包处理。外层不是分卷时仍按正常流程先解开外层。
            splitState := this.InspectSplitVolume(i)
            if splitState.isVolume && !splitState.complete
            {
                reason := splitState.reason
                this.AddFailure(i, reason)
                if !loopPath && !this.SilentMode()
                    this.ShowVolumeNotices([reason])
                continue
            }
            ; 下载监视会把源文件临时改名为“原名.解压中”：磁盘读取仍用带后缀的实际路径，
            ; 但输出文件夹名、扩展名识别和冲突命名必须按去掉后缀的原文件名计算。
            displayI := this.DisplayArchivePath(i)

            this.currentSize := FileGetSize(i)
            hideBool := this.currentSize / 1024 / 1024 < this.hideRunSize
            ; 大文件在识别/预检/扫描阶段先给一个可见状态，避免几十秒看起来像没启动。
            ; 只给 GUI 单文件入口显示，命令行/后台任务和小文件保持安静。
            prepShown := !loopPath && !this.muilt && !this.cmdHide && !this.guiShow && !this.SilentMode()
                && !hideBool && this.to = "x" && this.currentSize >= 64 * 1024 * 1024
            if prepShown
                this.ShowPrepStatus("正在识别压缩包…")

            ; 关闭「自动识别后缀伪装的压缩包」时：不扫描内容，也不把非压缩后缀的普通文件
            ; 交给解压器隐式嗅探；已知压缩后缀、分卷和 --as-ext 手动指定继续可用。
            if !loopPath && !this.embeddedAuto && part = -1 && !DirExist(i)
                && !this.commandOptions.values.Has("as-ext")
            {
                SplitPath(displayI, , , &inputExt)
                if !this.IsArchiveExt(inputExt)
                {
                    this.AddFailure(i, "不是压缩包，或后缀不在压缩包扩展名列表里（「自动识别后缀伪装的压缩包」已关闭，可用 --as-ext 手动指定后缀）")
                    this.AddStep("未识别为压缩包: 已关闭内容识别，后缀 " (inputExt ? "." inputExt : "（无）") " 不在压缩包扩展名列表")
                    continue
                }
            }

            if !loopPath && this.extractPrecheck && this.currentSize >= 20 * 1024 * 1024
            {
                if prepShown
                    this.SetPrepStatus("正在预检压缩包（空间与同名项）…")
                precheckStage := this.StageBegin("预检")
                precheckOK := this.PrecheckExtraction(i)
                this.StageEnd(precheckStage, precheckOK ? "ok" : (this.wasCancelled ? "cancel" : "fail"))
                if !precheckOK
                    continue
            }

            if this.muilt && !this.guiShow && !hideBool
                this.Gui()

            if this.addDir2Pass
                SplitPath(i, , &dir), this.password.Push(RegExReplace(dir, ".+\\"))
            this.failReason := ""
            this.lastErrorLine := ""
            this.extractSucceeded := false
            this.MarkStage("解压")
            aliasPath := ""
            extractedPassword := ""
            this.embeddedInfo := ""
            this.embeddedProbe := ""
            this.detectedArchiveFormat := ""
            this.backendUnavailable := false
            scanCancelled := false
            try
            {
                if !loopPath && (asExt := this.commandOptions.values.Get("as-ext", ""))
                {
                    if part != -1
                        throw ValueError("指定后缀适用于单卷压缩包。请保留分卷的文件名并从第一卷解压。")
                    aliasPath := this.CreateArchiveAlias(i, asExt)
                }
                else
                {
                    if this.embeddedAuto
                    {
                        if prepShown
                            this.SetPrepStatus("正在扫描压缩包结构，大文件可能需要几十秒…")
                        scanStage := this.StageBegin("格式识别与内嵌扫描")
                        probe := this.ProbeEmbeddedArchive(i, part)
                        if IsObject(probe) && probe.cancelled
                            scanCancelled := true
                        else if IsObject(probe)
                        {
                            if probe.found
                            {
                                this.embeddedInfo := probe
                                ; 非零偏移、或 ZIP 的 EOCD 之后还跟着数据时，切出真实包区间；
                                ; 偏移 0 且正好到文件结尾（只是后缀被改）则直接交给 7-Zip。
                                ; endKnown=false（例如 RAR5 -hp）不切“假 end”，直接把原文件交给后端。
                                endKnown := !probe.HasOwnProp("endKnown") || probe.endKnown
                                if ((probe.offset > 0 || probe.end < FileGetSize(i)) && endKnown)
                                    aliasPath := this.CreateEmbeddedSlice(i, probe, tmpRoot)
                                if (aliasPath = "" && this.wasCancelled)
                                    scanCancelled := true
                            }
                        }
                        else
                            this.ReportNativeArchiveOffset(i)
                        scanDetail := (IsObject(probe) && probe.found) ? "识别到内嵌压缩包 " probe.format : "按后缀识别"
                        this.StageEnd(scanStage, scanCancelled ? "cancel" : "ok", scanDetail)
                    }
                    else if !loopPath
                    {
                        scanStage := this.StageBegin("格式识别与内嵌扫描")
                        this.ReportNativeArchiveOffset(i)
                        this.StageEnd(scanStage, "ok", "内容识别已关闭，按后缀识别")
                    }
                }
                if !scanCancelled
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

            ; 取消在扫描/切片阶段就中断，不再进入解压或失败分类。
            if scanCancelled
            {
                this.AddSkip(i, "内嵌压缩包扫描已取消")
                continue
            }

            ; 只有确实没有解出文件时才按内嵌失败归类。回退引擎成功时 failReason 可能残留，
            ; 不能把成功任务误标成损坏。解压引擎本身成功时（例如空压缩包只有空文件夹），
            ; 结果为空是正常成功，不能当成损坏/失败。
            if !this.extractSucceeded && (!DirExist(tmpDir) || (this.failReason && this.FileCount(tmpDir) = 0))
                this.ClassifyEmbeddedFailure()

            if !DirExist(tmpDir)	;密码错误以及未输入正确密码
            {
                if this.extractSucceeded
                {
                    this.AddEmptyExtractionSuccess(tmpDir, 0, loopPath != "")
                    continue
                }
                if this.failReason
                    this.AddFailure(i, this.failReason)
                else
                    this.AddFailure(i, "未能解压出任何文件（可能是密码错误、格式不支持或压缩包已损坏）")
                continue
            }

            outputStage := this.StageBegin("输出整理")
            failBefore := this.failures.Length
            loop files tmpDir "\*.*", "RDF"
                AfterUnzip(A_LoopFileFullPath)
            this.CleanEmptyFolders(tmpDir)

            loop files tmpDir "\*.*", "DF"
            {
                count := A_Index, souceFile := A_LoopFileFullPath
                if A_Index > 2
                    break
            }

            ;解压后没有文件
            if !count
            {
                if this.extractSucceeded
                {
                    this.AddEmptyExtractionSuccess(tmpDir, outputStage, loopPath != "")
                    continue
                }
                this.AddFailure(i, this.failReason ? this.failReason : "解压完成但没有得到任何文件")
                this.RecycleItem(tmpDir, A_LineNumber, true)
                this.StageEnd(outputStage, "fail", "没有可整理的产物")
                continue
            }

            this.AddStep("输出: " this.FileCount(tmpDir) " 个文件 / " this.DirSize(tmpDir) " 字节")

            if !loopPath && this.outputLayout = "direct"
            {
                MoveDirectOutputs(i, tmpDir)
                this.StageEnd(outputStage, this.failures.Length > failBefore ? "fail" : "ok", "直接解压到目标位置")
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
                archiveFolder := this.CreateArchiveOutputFolder(displayI, A_WorkingDir, this.outputLayout, this.outputFolderName)
                if !archiveFolder
                {
                    this.AddFailure(i, "无法创建同名文件夹：" A_WorkingDir)
                    this.StageEnd(outputStage, "fail", "无法创建同名文件夹")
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
                SplitPath(displayI, , , , &nameNoExt)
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
                this.StageEnd(outputStage, "fail", "移动产物失败")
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
            this.StageEnd(outputStage, this.failures.Length > failBefore ? "fail" : "ok",
                "产物: " this.BaseName(archiveFolder ? archiveFolder : outFile))

            if !isDir
            {
                if this.nesting
                    UnZipNesting(outFile, ext, nestingDepth + 1)
            }
            else if this.nestingMuilt
                loop files outFile "\*.*", "F"
                    UnZipNesting(A_LoopFileFullPath, A_LoopFileExt, nestingDepth + 1)
            if !loopPath
                this.CopyOutputs()
            }
            finally
            {
                if tmpRoot
                    try DirDelete(tmpRoot, 1)
            }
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
                    this.DeleteSourceAfterExtract(src, A_LineNumber)
            }
            else
            {
                for src in this.pendingDeleteSources
                    this.AddStep("未删除源文件（本次处理存在失败/跳过/复制问题）: " WatchStripInProgressSuffix(src))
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
                            UnZipNesting(A_LoopFileFullPath, A_LoopFileExt, nestingDepth + 1)
                }
                else if (items.Length = 1 ? this.nesting : this.nestingMuilt)
                {
                    SplitPath(path, , , &ext)
                    UnZipNesting(path, ext, nestingDepth + 1)
                }
            }
        }

        ;执行解压
        zipx(path, originalPath)
        {
            this.unsafeArchive := false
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
                    cmdArgs := QuoteArg(this.7z) " l -slt -bsp1 " QuoteArg(path)
                    if this.cmdLog
                        this.testLog .= '`n#####`n' cmdArgs '`n'
                    listStage := this.StageBegin("列目录与加密检测")
                    this.RunCmd(cmdArgs, , CheckEncrypted)
                    ; gzip/bzip2/xz/tar 等单流格式没有逐条目 Encrypted 标记；列表正常
                    ; 结束时 needPass 仍为 4 说明没看到任何加密信号，按未加密处理，
                    ; 否则会把 tgz 误当加密包去试密码并报“密码错误或压缩包已损坏”。
                    if this.needPass = 4
                        this.needPass := 0
                    this.StageEnd(listStage, "ok", this.needPass = 0 ? "未加密" : (this.needPass = 3 ? "无法读取" : "需要密码"))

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
                            autoStage := this.StageBegin("自动尝试密码")
                            try
                            {
                                for n in this.password
                                {
                                    if n
                                    {
                                        idx += 1
                                        this.PassGuiUpdate(idx, total, "7-Zip")
                                        this.isFile := this.isCmdReturn := false
                                        this.needPass := 5
                                        cmdArgs := QuoteArg(this.7z) " l -slt -bsp1 " QuoteArg("-p" n) " " QuoteArg(path)
                                        this.RunCmd(cmdArgs, , CheckEncrypted)
                                        if this.cmdLog
                                            this.testLog .= '`n#####`n' cmdArgs '`n'
                                        if this.needPass = 1
                                        {
                                            this.error := 0
                                            matchedPassword := this.AddPass(n, loopPath != "")
                                            this.taskPassword := matchedPassword
                                            pass := " " QuoteArg("-p" matchedPassword)
                                            this.AddStep("密码匹配: 第 " idx " / " total " 个（7-Zip）")
                                            this.PassGuiClose()
                                            break 2
                                        }
                                    }
                                }
                            }
                            finally
                                this.StageEnd(autoStage, matchedPassword != "" ? "ok" : "fail",
                                    "尝试 " idx " / " total " 个密码")
                            this.PassGuiClose()
                        }
                        case 3:
                            if this.TryFallback(path, tmpDir, pass, &extractedPassword, matchedPassword)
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

                ; 并发试密码：同时跑多个 7z，命中或包异常时立即结束其余进程
                candidates := this.PasswordCandidateCount()
                candidateNote := this.externalVaultIssue ? "（外部密码库候选缺失）" : ""
                this.AddStep("密码候选: " candidates " 个" candidateNote)
                probeStage := this.StageBegin("自动尝试密码")
                probe := this.FindPasswordParallel(path, this.password)
                this.StageEnd(probeStage, probe.password ? "ok" : (probe.continue ? "fail" : "fail"),
                    probe.password ? "找到可用密码" : (probe.reason ? probe.reason : "没有可用密码"))

                if probe.continue
                {
                    this.continue := true
                    if this.TryFallback(path, tmpDir, pass, &extractedPassword, matchedPassword)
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
                    pass := " " QuoteArg("-p" matchedPassword)
                    this.AddStep("密码匹配: 7-Zip")
                }
                else if probe.reason
                    this.SetFail(this.vaultLockedIssue ? "密码库已锁定，无可用密码"
                        : this.externalVaultIssue ? "外部密码库读取失败；" probe.reason
                        : probe.reason)
                break
            }

            if this.error && !this.failReason
            {
                if this.vaultLockedIssue
                    this.failReason := "密码库已锁定，无可用密码"
                else if this.externalVaultIssue
                    this.failReason := "压缩包已加密，但外部密码库读取失败，密码库候选没有参与尝试"
                else
                    this.failReason := (this.needPass = 2) ? "压缩包已加密，但没有可用密码" : "密码错误或压缩包已损坏"
            }

            if !this.needPass || !this.error	;密码正确或无需密码
            {
                this.Run7z(hideBool, 'x', path, '-aou -o' QuoteArg(tmpDir) pass this.excludeArgs this.codePage, hideBool || this.guiShow, () => IsSuccess(), A_LineNumber)

                if IsSuccess()
                {
                    this.extractSucceeded := true
                    extractedPassword := matchedPassword
                    if part != -1
                        return
                    if loopPath
                        this.WatchRecycleNestedSource(path, A_LineNumber)
                    else
                        this.ScheduleSourceDelete(originalPath, pass, part, loopPath)
                }
                else if this.TryFallback(path, tmpDir, pass, &extractedPassword, matchedPassword)
                {
                    FallbackSuccess()
                    return
                }
            } else
            {
                ;命令行/后台任务不能弹 7zG 的密码输入框，否则会无限等待。
                silentMode := this.SilentMode()
                if silentMode
                {
                    if !this.failReason
                        this.failReason := this.vaultLockedIssue ? "密码库已锁定，无可用密码"
                            : this.externalVaultIssue ? "压缩包已加密，外部密码库读取失败，无法自动尝试密码库"
                            : "压缩包已加密，密码库中没有可用密码"
                    return
                }
                this.tryPasssword := ""
                if this.autoAddPass || (this.resultNotify && !this.worker)
                    SetTimer(TrackPass, 50)
                this.manualPasswordPending := true
                try this.Run7z(false, 'x', path, '-aou -o' QuoteArg(tmpDir) this.excludeArgs this.codePage, , () => IsSuccess(), A_LineNumber)
                finally
                {
                    SetTimer(TrackPass, 0), ToolTip()
                    this.FinishManualPasswordStages()
                    try this.DeleteProp("manualPasswordPending")
                }

                if this.autoAddPass && this.tryPasssword && this.exitCode != 255
                {
                    this.error := true
                    this.AddStep("验证手动输入的密码")
                    this.CheckCMD(, QuoteArg(this.7z) " t -bsp1 " QuoteArg(path) " " QuoteArg("-p" this.tryPasssword))
                    if !this.error
                        matchedPassword := this.AddPass(this.tryPasssword, loopPath != "")
                }
                else if this.exitCode = 0
                    matchedPassword := this.tryPasssword

                success := IsSuccess()
                if success
                {
                    this.extractSucceeded := true
                    extractedPassword := matchedPassword
                    if matchedPassword != ""
                        this.taskPassword := matchedPassword
                }
                if success && part = -1
                {
                    if loopPath
                        this.WatchRecycleNestedSource(path, A_LineNumber)
                    else if this.delSource || this.delWhenHasPass
                        this.ScheduleSourceDelete(originalPath, "manual", part, loopPath)	;密码错误需手动输入密码
                }
                else if !success && this.TryFallback(path, tmpDir, pass, &extractedPassword, matchedPassword)
                {
                    FallbackSuccess()
                    return
                }
            }

            FallbackSuccess()
            {
                this.extractSucceeded := true
                if this.needPass = 0
                    extractedPassword := ""
                if extractedPassword != ""
                    this.taskPassword := extractedPassword
                if part != -1
                    return
                if loopPath
                    this.WatchRecycleNestedSource(path, A_LineNumber)
                else
                    this.ScheduleSourceDelete(originalPath, pass, part, loopPath)
            }

            TrackPass()
            {
                ; 7zG 的密码框是独立窗口（与进度窗同进程、不同 HWND），不能只看标题；
                ; 这里按“窗口里有没有密码输入框”判断，避免依赖界面语言。
                prompt := this.PasswordPromptWindow(this.Manual7zGPid())
                this.TrackManualPasswordStage(prompt ? true : false)
                if !prompt
                {
                    ToolTip()
                    return
                }
                try
                    this.tryPasssword := ControlGetText("Edit1", prompt)
                if this.autoAddPass && this.tryPasssword && !this.vaultProtected
                    ToolTip "当前密码 : " this.tryPasssword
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

                ;密码错误绝不能被当成命中：7-Zip ZS 会先把这行 ERROR 写进管道，
                ;19.00 则先写 stdout 的 Errors: 1；按行判定时两种顺序都要走同一个分支。
                else if InStr(Line, "Wrong password?")
                    LogAndReturn(2, A_LineNumber)
                else if InStr(Line, "Encrypted = +")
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
        UnZipNesting(path, ext, depth := 1)
        {
            ; 压缩包后缀或内容识别到压缩包都继续解（改扩展名/内嵌偏移 0 的包也按智能解压流程续解）；
            ; 关闭内容识别时仍只按压缩后缀续解。
            if (!this.IsArchiveExt(ext) && !this.embeddedAuto)
                return
            if !this.IsArchiveExt(ext) && !this.IsArchiveFile(path)
                return

            ; 分卷成员先做完整性判定：不齐全立即停止，不再继续扫描内嵌/列目录/试密码/递归；
            ; 齐全时从第一卷正常续解（同一组内多卷出现在同一目录时只续解一次）。
            splitState := this.InspectSplitVolume(path)
            if splitState.isVolume
            {
                if !splitState.complete
                {
                    this.AddFailure(path, splitState.reason)
                    return
                }
                entry := splitState.first ? splitState.first : path
                if !this.IsArchiveFile(entry)
                    return
                if !this.HasOwnProp("nestedVolumeDone")
                    this.nestedVolumeDone := Map()
                volKey := StrLower(entry)
                if this.nestedVolumeDone.Has(volKey)
                    return
                this.nestedVolumeDone[volKey] := true
                if StrLower(entry) != StrLower(path)
                    this.AddStep("分卷齐全，从第一卷继续嵌套解压: " this.BaseName(entry))
                path := entry
                SplitPath(path, , , &ext)
                part := this.IsPart(path)
                if part = -1
                    part := 1
            }
            else
            {
                if !this.IsArchiveFile(path)
                    return
                part := this.IsPart(path)
                if !part
                    return
            }
            maxDepth := 8
            if depth > maxDepth
            {
                reason := "嵌套层数超过上限（" maxDepth " 层），未继续解压：" this.BaseName(path)
                this.AddStep("嵌套超过上限: " path)
                this.AddFailure(path, reason)
                return
            }
            this.MarkStage("嵌套解压")
            this.AddStep("嵌套: " path)

            nestingStage := this.StageBegin("嵌套解压", "group")
            timeSave := FileGetTime(path), sizeSave := FileGetSize(path)
            this.exitCode := -1
            ; 仅下载监视自动解压时：当前嵌套层也临时改名为“原名.解压中”（单卷才改名），
            ; 无论成功/失败/取消/跳过都由 finally 恢复原名，再沿用既有中间层删除逻辑。
            layer := this.WatchLayerEnter(path, depth, part)
            extractPath := layer && layer.marked ? layer.marked : path
            restoredPath := path
            try
            {
                this.Unzip(extractPath, depth)
            }
            finally
            {
                if layer
                {
                    restoredLayer := this.WatchLayerLeave(layer)
                    if restoredLayer
                        restoredPath := restoredLayer
                }
            }
            this.Loging("解压嵌套 <--> " path, A_LineNumber)
            this.StageEnd(nestingStage, !this.exitCode ? "ok" : (this.wasCancelled ? "cancel" : "fail"),
                this.BaseName(path))

            if !this.exitCode && part = -1 && FileExist(restoredPath) && FileGetTime(restoredPath) = timeSave && FileGetSize(restoredPath) = sizeSave	;!exitCode &&
                this.RecycleItem(restoredPath, A_LineNumber)
        }

        ; 解压后处理
        AfterUnzip(path)
        {
            rules := this.outputRules
            isDir := DirExist(path)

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

    ; 底向上清理解压结果中的空目录。不能用 FSO Folder.Size = 0 判断：
    ; 只含 0 字节文件的目录 Size 也是 0，会被误删；这里按目录项是否为空判断。
    CleanEmptyFolders(dir)
    {
        loop files dir "\*.*", "D"
        {
            sub := A_LoopFileFullPath
            if !DirExist(sub)
                continue
            this.CleanEmptyFolders(sub)
            if DirExist(sub) && this.DirIsEmpty(sub)
                this.RecycleItem(sub, A_LineNumber)
        }
    }

    DirIsEmpty(dir)
    {
        try
        {
            loop files dir "\*.*", "DF"
                return false
            return true
        }
        catch
            return false
    }

    ; 解压引擎已明确成功（7-Zip 退出码 0 / 回退引擎成功），但结果没有文件；
    ; 空压缩包或只含空文件夹属于正常结果，不能记为失败。
    AddEmptyExtractionSuccess(tmpDir, outputStage, isNested := false)
    {
        if !outputStage
            outputStage := this.StageBegin("输出整理")
        this.AddStep("解压完成: 压缩包为空或只包含空文件夹（没有文件）")
        if !isNested
        {
            this.successCount++
            this.emptyExtraction := true
            this.extractedFolder := ""
        }
        this.exitCode := 0
        if tmpDir && DirExist(tmpDir)
            this.RecycleItem(tmpDir, A_LineNumber, true)
        this.StageEnd(outputStage, "ok", "压缩包为空或只包含空文件夹")
    }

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
                if name && !this.HasFileName(info.missing, name)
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

    HasFileName(names, name)
    {
        for value in names
            if StrLower(value) = StrLower(name)
                return true
        return false
    }

    JoinFileNames(names, limit := 5)
    {
        text := ""
        for index, name in names
        {
            if index > limit
            {
                text .= " 等 " names.Length " 个"
                break
            }
            text .= (text ? "、" : "") name
        }
        return text
    }

    BaseName(path)
    {
        SplitPath(path, &name)
        return name
    }

    ArchiveSetSize(vol)
    {
        total := 0
        for path in vol.volumes
            try total += FileGetSize(path)
        return total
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

    ShowCheckNotify()
    {
        if !this.checkResults.Length
            return
        okCount := 0, failCount := 0
        for result in this.checkResults
            if result.ok
                okCount++
            else
                failCount++
        msg := "检查完成：" okCount " 个正常"
        if failCount
            msg .= "，" failCount " 个失败"
        msg .= "。`n"

        shown := 0
        for result in this.checkResults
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
        for result in this.checkResults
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
        this.MsgBoxCascade(msg, app " - 检查压缩包", failCount ? "Icon!" : "Iconi")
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

    ; 内嵌/伪装压缩包探测（仅在「自动识别后缀伪装的压缩包」开启时进入）。
    ; 不看后缀名单：先用 NativeAtZero 确认“整个文件就是压缩包”的 0 偏移快路径，
    ; 其余（任意后缀、无后缀、非零偏移、尾部带数据、已知后缀但内容不同）都走内容扫描。
    ; 返回 "" 表示走原生 7-Zip 路径。
    ProbeEmbeddedArchive(path, part := -1)
    {
        if DirExist(path) || !this.embeddedAuto
            return ""
        ; 分卷包按原文件名交给 7-Zip 直读，扫描单卷拿不到完整结束位置。
        if part != -1
            return ""
        ; 下载监视的 .解压中 占用后缀只是磁盘改名，后缀判断仍按去掉后缀的原文件名。
        SplitPath(this.DisplayArchivePath(path), , , &ext)
        ext := StrLower(ext)
        probeInfo := ArchiveDetect.ProbeForExtraction(this, path, part, ext)
        if probeInfo.HasOwnProp("detectedFormat") && probeInfo.detectedFormat != ""
            this.detectedArchiveFormat := probeInfo.detectedFormat
        if probeInfo.HasOwnProp("skip") && probeInfo.skip
            return ""
        result := probeInfo.result
        if result.cancelled
        {
            this.wasCancelled := true
            return { cancelled: true }
        }
        if (result.failure = "error")
        {
            ; 读取文件本身失败（权限/IO）：保留原始错误，交给后端/后续错误路径判断。
            this.AddStep("内嵌压缩包扫描失败: " result.error)
            this.embeddedProbe := result
            return result
        }
        this.embeddedProbe := result
        if result.found
        {
            this.detectedArchiveFormat := result.format
            endKnown := !result.HasOwnProp("endKnown") || result.endKnown
            if endKnown
                this.AddStep("内嵌压缩包: " result.format " 偏移 " result.offset "（从 0 起算，结束 " result.end
                    . "，有效候选 " result.candidates " 个，取文件顺序第一个）")
            else
                this.AddStep("内嵌压缩包: " result.format " 偏移 " result.offset "（从 0 起算，结束位置未确认，不切片）")
            if this.currentLog
                this.currentLog.embedded := { format: result.format, offset: result.offset, end: result.end
                    , endKnown: endKnown, candidates: result.candidates, damaged: result.damaged, failure: result.failure }
        }
        else if (result.failure = "damaged")
        {
            if (result.HasOwnProp("encrypted") && result.encrypted)
                this.AddStep("内嵌 RAR5 加密头: 偏移 " result.offset "（0 起算），无法确认结束位置，不切片")
            else
                this.AddStep("内嵌压缩包扫描: 结构损坏或截断（可疑候选 " result.format " 偏移 " result.offset "，0 起算）")
        }
        return result
    }
    ; 首选后端失败、按内容识别确认过 RAR 时返回 "RAR4"/"RAR5"，否则返回 ""。
    ; 只有结构确认通过的 RAR 才算，避免把普通文件误送给 WinRAR/UnRAR。
    DetectedRarFormat()
    {
        if (this.HasOwnProp("detectedArchiveFormat") && this.detectedArchiveFormat ~= "^RAR")
            return this.detectedArchiveFormat
        if (this.HasOwnProp("embeddedInfo") && IsObject(this.embeddedInfo) && this.embeddedInfo
            && this.embeddedInfo.HasOwnProp("format") && this.embeddedInfo.format ~= "^RAR")
            return this.embeddedInfo.format
        return ""
    }

    ; 进入回退时判断是否加密头：内嵌探测结果优先，原生文件再直接看 RAR5 头。
    ; 不能只依赖 embeddedInfo：原生 .rar 走 0 偏移快路径时不会生成 embeddedInfo，
    ; 否则 -hp 包会在回退里先跑交互式目录探测而挂住。
    ArchiveHeaderEncrypted(path)
    {
        if this.HasOwnProp("embeddedInfo") && IsObject(this.embeddedInfo) && this.embeddedInfo
            && this.embeddedInfo.HasOwnProp("encrypted") && this.embeddedInfo.encrypted
            return true
        return EmbeddedArchive.Rar5HeaderEncrypted(path)
    }

    EmbeddedScanCancelled()
    {
        return this.wasCancelled || this.checkCancelled
    }

    ; 原生可读的压缩包也报告 0 起点；不做扫描、不切片，行为与旧版一致。
    ReportNativeArchiveOffset(path)
    {
        SplitPath(path, , , &ext)
        if (ext = "")
            return
        this.AddStep("压缩包: ." StrLower(ext) " 偏移 0（从 0 起算）")
    }

    ; 解压失败时补充分类：无候选 / 结构损坏或截断 / 缺密码。
    ; 只有真正失败时才写入报告，避免“非压缩后缀但 7-Zip 仍能读”的成功任务被误标成失败。
    ClassifyEmbeddedFailure()
    {
        ; 已识别但备用后端（WinRAR/UnRAR）不可用时，失败原因必须保留，
        ; 不能被改写成“结构损坏或截断”。
        if this.HasOwnProp("backendUnavailable") && this.backendUnavailable
            return
        if !this.HasOwnProp("embeddedProbe") || !IsObject(this.embeddedProbe)
            return
        ; 完整包解压成功后的权限/磁盘/移动/写入错误必须原样保留，不能被改写成探测失败。
        if (this.failReason && this.LooksLikeBackendFailure(this.failReason))
            return
        probe := this.embeddedProbe
        if (probe.HasOwnProp("failure") && probe.failure = "error")
            return
        if probe.found
        {
            if RegExMatch(this.failReason, "密码|加密")
            {
                probe.failure := "no-password"
                this.failReason := "内嵌压缩包已加密，但没有可用密码"
            }
            else
            {
                probe.failure := "damaged"
                this.failReason := "内嵌压缩包结构损坏或截断（无法解压）"
            }
            if this.currentLog
                this.currentLog.embedded.failure := probe.failure
            this.AddStep("内嵌压缩包解压失败: " (probe.failure = "no-password" ? "缺少密码" : "结构损坏或截断"))
            return
        }

        if (probe.failure != "damaged")
            probe.failure := "no-candidate"
        if (probe.HasOwnProp("encrypted") && probe.encrypted)
        {
            ; 内嵌偏移的 -hp 无法确认结束位置，所以不切片；但 7-Zip 仍可能直接读到包。
            ; 只要后端明确是缺密码，就按“需要密码”归类，不要覆盖成结构损坏。
            if RegExMatch(this.failReason, "密码|加密")
            {
                probe.failure := "no-password"
                this.failReason := "内嵌压缩包已加密，但没有可用密码"
                if this.currentLog
                    this.currentLog.embedded := { format: probe.format, offset: probe.offset, end: 0
                        , candidates: 0, damaged: probe.damaged, failure: probe.failure }
                this.AddStep("内嵌 RAR5 加密头: 缺少密码")
                return
            }
            this.failReason := "RAR5 加密头已识别，但无法确认结束位置（不切片）"
        }
        else
            this.failReason := probe.failure = "damaged" ? "内嵌压缩包结构损坏或截断" : "未发现可用的内嵌压缩包（无候选）"
        if (this.currentLog && probe.failure = "damaged")
            this.currentLog.embedded := { format: probe.format, offset: probe.offset, end: 0
                , candidates: 0, damaged: probe.damaged, failure: probe.failure }
        this.AddStep("内嵌压缩包扫描: " (probe.failure = "damaged" ? "结构损坏或截断" : "无候选"))
    }

    ; 这些是解压后端/文件系统的真实错误，优先于“内嵌探测失败”的通用文案。
    LooksLikeBackendFailure(reason)
    {
        return reason ~= "i)拒绝访问|权限|访问被拒绝|磁盘|空间不足|空间不够|无法移动|移动失败|被占用|路径过长|写入失败|读取失败|无法创建|no space|access is denied|permission denied|disk full|not enough space|cannot create"
    }

    ; 把内嵌区间切到临时目录，交给现有 zipx()/7-Zip 解压与密码流程。
    CreateEmbeddedSlice(path, info, destDir)
    {
        folder := destDir "\embedded"
        if !DirExist(folder)
            DirCreate(folder)
        ; 固定用 ASCII 文件名：输出名仍取原文件，切片名不需要保留原文件名，
        ; 也能避免保留字、超长文件名等额外问题。
        dest := folder "\slice." info.ext
        if !EmbeddedArchive.Slice(path, info.offset, info.end, dest, ObjBindMethod(this, "EmbeddedScanCancelled"))
        {
            try FileDelete(dest)
            if this.EmbeddedScanCancelled()
            {
                this.wasCancelled := true
                return ""
            }
            ; 保留底层错误信息（权限/磁盘/路径），不要盖成“内嵌包损坏”。
            errText := EmbeddedArchive.LastSliceError
            throw Error("无法写出内嵌压缩包切片：" (errText ? errText : dest))
        }
        this.AddStep("内嵌切片: " dest "（" (info.end - info.offset) " 字节）")
        return dest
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
        settingsStage := this.StageBegin("读取配置")
        this.autoAddPass := ini.autoAddPass
        this.dynamicPassSort := ini.dynamicPassSort
        this.test := ini.test
        this.partSkip := ini.partSkip
        this.delSource := ini.delSource
        this.delWhenHasPass := ini.delWhenHasPass
        this.nesting := ini.nesting
        this.nestingMuilt := ini.nestingMuilt
        this.extractToSameNameFolder := ini.extractToSameNameFolder = "1"
        this.extractPrecheck := ini.extractPrecheck = "" ? 1 : Integer(ini.extractPrecheck)
        ; 旧配置没有这个字段时按开启处理（延续已交付的自动识别行为）。
        this.embeddedAuto := ini.embeddedAuto = "" ? 1 : Integer(ini.embeddedAuto)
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
            "mojibake", "mojibakeFix", "copy-source", "delAfterCopy", "precheck", "extractPrecheck")
            if values.Has(key)
                this.%prop% := values[key] = (key = "copy-source" ? "delete" : "on")
        if (this.commandReportPath || this.childReportPath) && !values.Has("notify")
            this.resultNotify := false
        this.outputLayout := values.Get("layout", this.extractToSameNameFolder ? "archive-name" : "smart")
        this.outputFolderName := values.Get("folder-name", "")

        if values.Has("output")
            targetDir := values["output"]
        else
            targetDir := RelativePath(ini.targetDir)
        if values.Has("output") && targetDir = "source"
            targetDir := this.defaultDir
        if targetDir
            targetDir := targetDir ~= "i)^[a-z]:\\$" ? targetDir : RTrim(targetDir, "\")

        this.addDir2Pass := ini.Read("addDir2Pass", , "set")

        if values.Has("output") && !DirExist(targetDir)
            throw Error("输出文件夹不可用：" targetDir)
        if targetDir && DirExist(targetDir)
            SetWorkingDir(this.defaultDir := targetDir)

        if PasswordVault.HasSection(PasswordVault.SourceText())
            this.vaultProtected := true, this.cmdLog := false
        this.password := ["", "", this.FormatPassword(A_Clipboard)]
        ; 命令行 --password 只用于本次任务，优先于密码库候选尝试；不写入任务参数/重试参数。
        if this.commandOptions.values.Has("password") && this.commandOptions.values["password"] != ""
            this.password[1] := this.commandOptions.values["password"]
        ; 外部密码库诊断：每个任务只提示一次，避免每个文件/回退引擎重复刷屏。
        this.externalVaultNoted := false
        this.externalVaultIssue := false
        this.vaultLockedIssue := false

        this.excludeArgs := this.ExcludeArguments(useRules, options.excludes)

        if this.dynamicPassSort || this.autoAddPass
        {
            this.dynamicPassArr := []
            this.passwordMap := Map()
            this.loadedPasswordValues := Map()
            this.passwordCountsDirty := false
        }
        if !this.vaultProtected
            this.LoadTaskPasswords(ReadPasswordSection(ini.path))

        this.fileSystemObject := ComObject("Scripting.FileSystemObject")
        this.FindWinRAR()
        this.settingsLoaded := true
        this.StageEnd(settingsStage, "ok")
    }

    ; 解压前预览只读密码库，不走完整解压任务初始化。预览进程原先从不调用
    ; LoadUnzipSettings()，this.password 不存在，导致 LibraryPasswords() 永远为空。
    ; 这里补齐读取密码库所需的最小状态，并按现有排序（使用次数）生成候选。
    PreparePreviewPasswordLibrary()
    {
        if this.HasOwnProp("password")
            return
        if PasswordVault.HasSection(PasswordVault.SourceText())
            this.vaultProtected := true, this.cmdLog := false
        clip := ""
        try clip := this.FormatPassword(A_Clipboard)
        this.password := ["", "", clip]
        this.dynamicPassSort := false
        this.autoAddPass := false
        this.autoRemovePass := 0
        this.addDir2Pass := false
        this.dynamicPassArr := []
        this.passwordMap := Map()
        this.loadedPasswordValues := Map()
        this.passwordCountsDirty := false
        this.externalVaultNoted := false
        this.externalVaultIssue := false
        this.vaultLockedIssue := false
        this.vaultPrompted := false
        if !this.vaultProtected
            this.LoadTaskPasswords(ReadPasswordSection(ini.path))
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
        this.NotePasswordLibrary(info)
    }

    ; 外部密码库读不到时，不能静默退化成“只有上次密码/剪贴板”。这里把状态写进
    ; 任务日志；交互模式再给一个非阻塞提示（设置窗口走 notice，否则 4 秒 ToolTip）。
    NotePasswordLibrary(info)
    {
        if !info || !info.HasProp("status") || info.status = "not-configured"
            return
        if this.externalVaultNoted
            return
        ; 多文件父进程没有自己的任务记录，通知留给各子任务，避免重复提示。
        if (!this.currentLog && this.to = "x" && this.muilt && !this.worker)
            return
        this.externalVaultNoted := true
        if info.status = "ok" && info.values.Length > 0
        {
            this.AddStep("密码库: 读取成功，候选 " info.values.Length " 条（第 " info.attempts " 次尝试）")
            return
        }
        this.externalVaultIssue := true
        if info.status = "ok"
            msg := "密码库可读但没有有效密码行，本次候选仅上次密码与剪贴板"
        else if info.status = "empty"
            msg := "密码库为空（文件存在但没有密码行），本次候选仅上次密码与剪贴板"
        else if info.status = "timeout"
            msg := "密码库读取超时（网络共享无响应），已跳过一次尝试；本次候选仅上次密码与剪贴板"
        else if info.status = "missing"
            msg := "密码库读取失败（文件不存在或网络共享不可达），已跳过一次尝试；本次候选仅上次密码与剪贴板"
        else
            msg := "密码库读取失败（文件无法读取），已跳过一次尝试；本次候选仅上次密码与剪贴板"
        this.AddStep(msg)
        if this.settingsPanel
        {
            try this.settingsPanel.Send("notice", msg)
        }
        else if !this.SilentMode()
        {
            ToolTip(msg)
            SetTimer(() => ToolTip(), -4000)
        }
    }

    PasswordCandidateCount()
    {
        seen := Map(), n := 0
        for p in this.password
            if p && !seen.Has(p)
                seen[p] := true, n++
        return n
    }

    EnsureTaskPasswordLibrary()
    {
        ; 外部密码库每次需要试密码时都重新读取，任务进行中由其他软件追加的密码也能用上。
        if PasswordVault.IsExternal() && !this.vaultProtected
            this.RefreshExternalPasswords()
        if !this.vaultProtected || this.vaultPrompted
            return
        this.vaultPrompted := true
        ; 命令行/静默模式（--notify=off/--result/worker/下载监视静默后台）不弹解锁窗口；
        ; 交互模式与下载监视「展示解压流程」模式按现有交互流程提示解锁密码库。
        interactiveVault := !this.SilentMode() || this.watchVaultPrompt
        try vault := PasswordVault.Read()
        catch as err
        {
            if !interactiveVault
            {
                this.vaultLockedIssue := true
                this.AddStep("密码库已锁定，无可用密码")
                return
            }
            MsgBox(err.Message, "SmartZip - 密码库", "Icon!")
            return
        }
        if !vault
            return

        info := 0
        if !interactiveVault
        {
            ; 静默模式不能弹解锁窗口：只复用本次 Windows 登录期间已记住的解锁凭据，
            ; 没有解锁就跳过密码库并在结果中明确说明“密码库已锁定”。
            credential := PasswordVault.Remembered(vault)
            if credential
            {
                try
                {
                    info := ParsePasswordLibrary(PasswordVault.Open(vault, credential))
                    this.vaultCredential := credential
                }
                catch
                {
                    this.vaultCredential := 0
                    info := 0
                }
            }
            if !info
            {
                this.vaultLockedIssue := true
                this.AddStep("密码库已锁定，无可用密码")
                return
            }
        }
        else
        {
            try info := PasswordVault.WithSessionUnlock(vault, () => this.UnlockTaskPasswordLibrary(vault))
            catch as err
            {
                MsgBox(err.Message, "SmartZip - 密码库", "Icon!")
                return
            }
        }
        if !info
            return
        if this.addDir2Pass
            folderCandidate := this.password.Pop()
        this.LoadTaskPasswords(info)
        if IsSet(folderCandidate)
            this.password.Push(folderCandidate)
    }

    RefreshExternalPasswords()
    {
        info := ReadExternalPasswordLibrary()
        this.NotePasswordLibrary(info)
        seen := Map()
        for value in this.password
            if value
                seen[value] := true
        for i, value in info.values
        {
            if seen.Has(value)
                continue
            ; addDir2Pass 时最后一项是当前压缩包所在文件夹名，新密码插在它前面。
            position := (this.addDir2Pass && this.password.Length) ? this.password.Length : this.password.Length + 1
            this.password.InsertAt(position, value)
            seen[value] := true
            if this.dynamicPassSort || this.autoAddPass
            {
                this.passwordMap[value] := this.dynamicPassArr.Length + 1
                this.loadedPasswordValues[value] := true
                this.dynamicPassArr.Push([value, info.counts[i]])
            }
        }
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

        add := false, countsDirty := false
        if this.dynamicPassSort || this.autoAddPass
        {
            if this.passwordMap.Has(pass)
            {
                this.dynamicPassArr[this.passwordMap[pass]][2]++
                ; 命中密码库里的密码时使用次数会变，即使顺序没变也要写回。
                countsDirty := true
            }
            else if this.autoAddPass && this.password[3] != pass
            {
                this.dynamicPassArr.Push([pass, 1]), this.passwordMap[pass] := this.dynamicPassArr.Length
                add := true
                countsDirty := true
            }
        }
        if countsDirty
            this.passwordCountsDirty := true
        if this.vaultProtected || (!this.worker && (add || this.password[2] != pass))
        {
            ini.WithWriteLock(() => this.SaveUsedPassword(pass, add))
            this.password[2] := pass
        }
        return pass
    }

    IsPart(path)
    {
        ; 分卷识别统一走 ArchiveVolumes，覆盖老式 RAR(.rar/.r00)、partN(.part01.rar)、
        ; rar5、7z 多卷(.7z.001)、zip 分卷(.zip/.z01) 和通用 .NNN 编号卷。
        ; 返回 1=第一卷，0=后续卷，-1=不是分卷（单卷）。
        vol := ArchiveDetect.Volumes(path)
        if vol.kind = "single"
            return -1
        if vol.isFirst
            return 1
        this.Loging("可能是分卷包  <--> " path, A_LineNumber, 5)
        return 0
    }

    ; 判断文件是否属于分卷压缩包，以及整组分卷是否齐全。
    ; 文件名识别（ArchiveVolumes）+ 内容识别（EmbeddedArchive）合并：
    ; - 只拿到分卷之一（如单独 .zip 末卷、只有 .7z.001/.part01.rar、只有 .z01）时
    ;   complete=false 并给出明确的“分卷不齐全，停止解压”原因；
    ; - 同组分卷齐全时 complete=true，first 指向应从哪一卷开始解压；
    ; - 普通单卷压缩包/普通文件 isVolume=false，行为保持原样。
    InspectSplitVolume(path)
    {
        return ArchiveDetect.InspectSplit(path, this)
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

        ; 使用次数变了但排序没变时也要写回，否则密码库里的使用次数永远停在旧值。
        if changed || this.passwordCountsDirty
        {
            this.WritePasswordSections()
            this.passwordCountsDirty := false
        }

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
        trackCount := this.dynamicPassSort && (vault || PasswordVault.IsExternal())
        changed := vault && info.lastPass != password
        if changed
            info.lastPass := password
        if add || trackCount
        {
            found := false
            for index, value in info.values
                if value == password
                {
                    found := true
                    if trackCount
                        info.counts[index]++, changed := true
                    break
                }
            if add && !found && info.values.Length < 2000
            {
                info.values.Push(password)
                info.counts.Push(trackCount ? 1 : 0)
                found := changed := true
            }
            if found
                this.loadedPasswordValues[password] := true
        }
        if changed
            this.WritePasswordLibrarySafe(info)
    }

    ; 外部密码库可能位于网络盘，写入失败不应让已经完成的解压任务失败。
    WritePasswordLibrarySafe(info)
    {
        try WritePasswordLibrary(ini.path, info, this.vaultCredential)
        catch as err
        {
            if !PasswordVault.IsExternal()
                throw
            this.Loging("密码库写入失败：" err.Message, A_LineNumber, 3)
        }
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
            ; 关闭「自动保存解压成功的密码」时不把非密码库条目写回/新增进库。
            if !this.autoAddPass && !current.Has(value)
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
        this.WritePasswordLibrarySafe(info)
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
        ;rar/zip/7z 等是 7-Zip 的标准格式；tgz/tbz2/jar 等历史格式和 zst/br/lz4
        ;等 7-Zip ZS 格式不能只靠 ini 里的 [ext] 规则，否则旧配置关闭内容识别后
        ;会把它们当普通文件。
        for k in BuiltinArchiveExtensions()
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
        return ArchiveDetect.MagicFormat(path) != ""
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
        if this.SilentMode() || total < 2
            return
        this.PassGuiClose()
        g := Gui("+AlwaysOnTop -MinimizeBox", "SmartZip - 正在试密码")
        g.SetFont("s10")
        g.AddText(PopupStyle.TextOptions("w430"), "解压引擎：" engine)
        txt := g.AddText(PopupStyle.TextOptions("w430"), "共 " total " 个候选密码")
        bar := g.AddProgress("w430 h16 Range0-100")
        PopupStyle.Apply(g)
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
        PopupStyle.Forget(this.passGui.gui)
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

    ; 非交互、有超时的进程输出采集：UnRAR 在加密头包上会等密码输入，
    ; 列表探测必须加 -p- 并用超时兜底，绝不能无限等待 stdin。
    RunBounded(cmdLine, timeoutMs)
    {
        out := A_Temp "\SmartZip-probe-" DllCall("GetCurrentProcessId", "UInt") "-" A_TickCount "-" Random(1000, 9999) ".txt"
        text := "", code := -1, timedOut := false, job := 0
        try
        {
            job := this.StartPasswordProbe(cmdLine, out)
            job.out := out
            start := A_TickCount
            while !this.PasswordProbeFinished(job)
            {
                if (A_TickCount - start > timeoutMs)
                {
                    timedOut := true
                    break
                }
                Sleep(10)
            }
            if !timedOut
                code := job.code
        }
        catch
            timedOut := false
        finally
        {
            if IsObject(job) && job.hProcess
                this.StopPasswordProbe(job)
            try text := FileRead(out, "CP0")
            catch
                text := ""
            try FileDelete(out)
        }
        return { text: text, code: code, timedOut: timedOut }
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
    ; 候选顺序固定：先把密码库候选（上次密码/剪贴板/库内条目/当前文件夹名）按顺序全部试完，
    ; 只有全部不命中时才开始读字典；字典按文件顺序尝试，不参与使用次数排序。
    ; 续跑缓存只用于跳过字典里试过且失败的候选，绝不会跳过密码库候选。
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

        ;续跑记录：只记录并跳过字典里已经试过且失败的候选；密码库候选永远全部先试。
        cache := "", skipped := 0
        try cache := ProbeCache.Open(ProbeCache.ArchiveKey(path), total)
        catch
            cache := ""

        vaultQueue := []
        for p in list
            vaultQueue.Push({ pass: p, hash: ProbeCache.Hash64(p) })

        ;按需取下一行字典密码，避免把大字典整个读进内存
        NextDictionaryCandidate(&pass, &hash)
        {
            loop
            {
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

        jobs := [], done := 0, lastGui := 0, found := "", fallback := false, dictDone := !dict, seq := 0
        pending := 0, lastFlush := A_TickCount
        try
        {
            while ((jobs.Length || vaultQueue.Length || !dictDone) && !found && !result.continue)
            {
                ; 密码库阶段：先把密码库候选按顺序全部放入（可并发），此时绝不启动字典。
                while (jobs.Length < limit && vaultQueue.Length)
                {
                    entry := vaultQueue.RemoveAt(1)
                    seq++
                    cmd := QuoteArg(this.7z) " t -bsp1 " QuoteArg(path) " " QuoteArg("-p" entry.pass)
                    if this.cmdLog
                        this.testLog .= '`n#####`n' cmd '`n'
                    out := outDir ? outDir "\" seq ".txt" : ""
                    job := this.StartPasswordProbe(cmd, out)
                    job.pass := entry.pass, job.hash := entry.hash, job.out := out, job.isDict := false
                    jobs.Push(job)
                }
                ; 只有密码库候选已全部试完、且没有任何密码库探测还在跑时，才进入字典阶段。
                if !jobs.Length && !vaultQueue.Length && !dictDone
                {
                    while (jobs.Length < limit && !dictDone)
                    {
                        if !NextDictionaryCandidate(&pass, &hash)
                        {
                            dictDone := true
                            break
                        }
                        seq++
                        cmd := QuoteArg(this.7z) " t -bsp1 " QuoteArg(path) " " QuoteArg("-p" pass)
                        if this.cmdLog
                            this.testLog .= '`n#####`n' cmd '`n'
                        out := outDir ? outDir "\" seq ".txt" : ""
                        job := this.StartPasswordProbe(cmd, out)
                        job.pass := pass, job.hash := hash, job.out := out, job.isDict := true
                        jobs.Push(job)
                    }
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
                    if cache && job.isDict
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

        if skipped
            this.AddStep("密码续跑: 跳过 " skipped " 个试过的密码")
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
            this.CheckCMD(, QuoteArg(this.7z) " t -bsp1 " QuoteArg(path) " " QuoteArg("-p" p))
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

    ; headerEncrypted=true 用于已确认“头加密(-hp)”的 RAR：这种包在给密码之前
    ; 连目录都列不出来，所以跳过 lb/lt，直接按候选密码解压到临时目录验证。
    TryUnRAR(path, tmpDir, passPwd, pwds, &extractedPassword, headerEncrypted := false)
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

        first := ""
        directMode := headerEncrypted
        if !directMode
        {
            ;取第一个文件名，用 UnRAR p 只解出这一个文件验密码，避免每个密码都整包解压。
            ;-p- 明确禁止 UnRAR 交互式询问密码，RunBounded 再给 15 秒兜底。
            listing := this.RunBounded(QuoteArg(this.unrarExe) " lb -p- " QuoteArg(linkPath), 15000)
            if listing.timedOut || listing.code != 0
            {
                ; 加密头包（-hp）在给密码前无法列目录：不要就此放弃，改成按密码直接解压验证。
                if listing.timedOut || InStr(listing.text, "password") || InStr(listing.text, "encrypted")
                    directMode := true
                if directMode
                    this.AddStep("UnRAR: 无法非交互列目录" (listing.timedOut ? "（超时）" : "") "，改为按候选密码直接解压验证")
                else
                {
                    try DirDelete(linkDir, 1)
                    return false
                }
            }
            else
            {
                for line in StrSplit(listing.text, "`n", "`r")
                {
                    if Trim(line)
                    {
                        first := Trim(line)
                        break
                    }
                }
                if !first || SubStr(first, 1, 1) = "-"
                {
                    try DirDelete(linkDir, 1)
                    return false
                }
            }

            ;RAR 也可能带符号链接/硬链接；解压前先看 unrar lt 的 Type（同样非交互+超时）。
            if !directMode
            {
                linkListing := this.RunBounded(QuoteArg(this.unrarExe) " lt -p- " QuoteArg(linkPath), 15000)
                for line in StrSplit(linkListing.text, "`n", "`r")
                {
                    if RegExMatch(line, "i)^\s*Type:\s*(?:Symbolic|Hard)\s+Link") || InStr(line, "Symbolic Link")
                    {
                        this.unsafeArchive := true
                        this.failReason := "UnRAR 压缩包含链接条目，已跳过"
                        try DirDelete(linkDir, 1)
                        return false
                    }
                }
            }
        }

        totalPwd := pwds.Length
        this.AddStep("UnRAR: 尝试 " totalPwd " 个候选密码（rar）")
        this.PassGuiShow("UnRAR", totalPwd)

        found := ""
        pwdIdx := 0
        if directMode
            this.AddStep("UnRAR: 加密头无法列目录，按候选密码直接解压验证")
        for pwd in pwds
        {
            pwdIdx += 1
            this.PassGuiUpdate(pwdIdx, totalPwd, "UnRAR")
            if directMode
            {
                try DirDelete(tmpDir, 1)
                try DirCreate(tmpDir)
                ; 密码来自不可信压缩包/密码库，不能拼进 cmd.exe；RunQuiet 直接 CreateProcess。
                cmd := QuoteArg(this.unrarExe) " x -o+ -y " QuoteArg("-p" pwd) " " QuoteArg(linkPath) " " QuoteArg(tmpDir)
                this.RunQuiet(cmd)
                if this.DirSize(tmpDir) > 0
                {
                    found := pwd
                    break
                }
                continue
            }
            ; 条目名和密码都可能来自不可信压缩包/密码库，绝不能拼进 cmd.exe；直接启动 UnRAR。
            cmd := QuoteArg(this.unrarExe) " p -inul " QuoteArg("-p" pwd) " " QuoteArg(linkPath) " " QuoteArg(first)
            code := this.RunQuiet(cmd)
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

            if !directMode
            {
                try DirDelete(tmpDir, 1)
                try DirCreate(tmpDir)
                pid := 0
                try Run(QuoteArg(this.unrarExe) " x -o+ -y " QuoteArg("-p" found) " " QuoteArg(linkPath) " " QuoteArg(tmpDir), dir, "Hide", &pid)
                if pid
                    this.AssignPidToKillJob(pid)
                if pid
                {
                    try ProcessWaitClose(pid, 1800)
                    if ProcessExist(pid)
                        try ProcessClose(pid)
                }
            }
            if DirExist(tmpDir)
            {
                loop files tmpDir "\*.*", "RDF"
                {
                    if InStr(A_LoopFileAttrib, "L")
                    {
                        this.unsafeArchive := true
                        this.failReason := "UnRAR 解压出链接条目，已拒绝"
                        try DirDelete(tmpDir, 1)
                        return false
                    }
                }
            }
            if this.DirSize(tmpDir) > 0
            {
                extractedPassword := found
                if this.resultNotify && !this.worker && this.needPass = 3 && first != ""
                {
                    cmd := QuoteArg(this.unrarExe) " p -inul " QuoteArg("-p-") " " QuoteArg(linkPath) " " QuoteArg(first)
                    try
                        if this.RunQuiet(cmd) = 0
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

    ; 备用工具（WinRAR/UnRAR/bsdtar）统一记一个阶段，成功/失败都带真实结束时间
    TryFallback(path, tmpDir, pass, &extractedPassword, knownPassword := "")
    {
        stage := this.StageBegin("备用工具回退")
        try
        {
            ok := this.TryWinRAR(path, tmpDir, pass, &extractedPassword, knownPassword)
            this.StageEnd(stage, ok ? "ok" : "fail", ok ? "备用工具解出文件" : "备用工具未能解出")
            return ok
        }
        catch as err
        {
            this.StageEnd(stage, "fail", err.Message)
            throw
        }
    }

    TryWinRAR(path, tmpDir, pass, &extractedPassword, knownPassword := "")
    {
        passPwd := knownPassword
        if passPwd = "" && RegExMatch(pass, '-p"((?:[^"\\]|\\.)*)"', &m)
            passPwd := m[1]
        ; 内容识别已确认是 RAR 时，必须按 RAR 交给 WinRAR/UnRAR；
        ; 不能再按源后缀/renameExt 选择目标，否则伪装后缀的 RAR 会被直接跳过。
        detectedRar := this.DetectedRarFormat()
        ; 加密头也按内容识别：原生 .rar 走 0 偏移快路径时没有内嵌探测结果，
        ; 只依赖 embeddedInfo 会漏掉 -hp，随后在回退里跑交互式目录探测而挂住。
        headerEncrypted := detectedRar != "" && this.ArchiveHeaderEncrypted(path)
        ; RAR（尤其 -hp 加密头）libarchive 无解，不能先让 bsdtar 白试一遍密码。
        if !detectedRar && this.TryBsdtar(path, tmpDir, pass, &extractedPassword, passPwd)
            return true
        if detectedRar
            this.AddStep("已识别为 " detectedRar "，切换到 WinRAR/UnRAR 解压")
        ;bsdtar 已发现链接条目时不要再交给 WinRAR/UnRAR，避免换一个引擎写出临时目录。
        if this.HasOwnProp("unsafeArchive") && this.unsafeArchive
            return false
        if !this.winrarFallback
        {
            if detectedRar
            {
                this.backendUnavailable := true
                this.failReason := (this.failReason ? this.failReason "；" : "") "已识别为 " detectedRar "，但「用 WinRAR 或 UnRAR 重试解压」未启用"
            }
            return false
        }
        if DirExist(path)
            return false
        if !detectedRar && this.IsMp4File(path) && !this.IsArchiveFile(path)
            return false
        if !this.winrarExe && !this.unrarExe
        {
            if detectedRar
                this.backendUnavailable := true
            this.failReason := (this.failReason ? this.failReason "；" : "") (detectedRar ? "已识别为 " detectedRar "，但" : "") "未找到 WinRAR/UnRAR，无法尝试 fallback（可在「备用工具」页指定 WinRAR 安装位置）"
            return false
        }

        SplitPath(path, &name, &dir, &ext, &nameNoExt)
        targetExt := ""
        if detectedRar
            targetExt := "rar"
        else if rule := this.FindExtensionRename(name, this.renameExtMap)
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
        if !detectedRar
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
            ; 原生 .rar 头加密 RAR5 在快路径没有 embeddedInfo，上一级可能留下 7-Zip 的
            ; “无法读取压缩包”通用文案；这里必须改成明确的“需要密码”，不能误导成损坏。
            if headerEncrypted
                this.failReason := "已识别为 " detectedRar " 加密头，但没有可用密码"
            else
                this.failReason := (this.failReason ? this.failReason "；" : "") "没有可用密码"
            return false
        }

        tried := ""
        for candidate in candidates
        {
            if this.HasOwnProp("unsafeArchive") && this.unsafeArchive
                return false
            if candidate = "zip" && !this.winrarExe
                continue
            if candidate = "rar" && !this.winrarExe && !this.unrarExe
                continue
            if candidate = "rar" && this.unrarExe
            {
                ; -hp 加密头在给密码前无法列目录：交给不依赖列表的直接解压验证。
                if this.TryUnRAR(path, tmpDir, passPwd, pwds, &extractedPassword, headerEncrypted)
                    return true
                tried .= (tried ? "/" : "") "UnRAR rar(" pwds.Length ")"
                try DirDelete(tmpDir, 1)
                ; UnRAR 失败时如果还有 WinRAR，继续用它试（WinRAR -p 能处理 -hp 加密头）。
                if !this.winrarExe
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

            ;上一个分支已单独试过 UnRAR；这里统一用 WinRAR.exe 解压。
            if !this.winrarExe
            {
                try DirDelete(linkDir, 1)
                continue
            }
            baseCmd := '"' this.winrarExe '" x -o+ -y'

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
                    cmd .= " " QuoteArg("-p" pwd)
                cmd .= " " QuoteArg(linkPath) " " QuoteArg(tmpDir)

                pid := 0
                try
                    Run(cmd, dir, "Hide", &pid)
                catch
                    pid := 0

                if pid
                    this.AssignPidToKillJob(pid)
                if pid
                {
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
            tried .= (tried ? "/" : "") "WinRAR " candidate "(" pwds.Length ")"
            try DirDelete(tmpDir, 1)
        }

        ; 加密头是内容识别确认过的事实：这里直接给准确结论，不保留 7-Zip 的通用失败前缀。
        if headerEncrypted
            this.failReason := "已识别为 " detectedRar " 加密头，密码错误或没有可用密码（已尝试 " pwds.Length " 个）"
        else
            this.failReason := (this.failReason ? this.failReason "；" : "") "已尝试 WinRAR 解压 " (tried ? tried : "（无可用目标后缀）") "，仍失败"
        return false
    }

    TryBsdtar(path, tmpDir, pass, &extractedPassword, knownPassword := "")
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
            this.RunCmd(QuoteArg(this.bsdtarExe) " -tvf " QuoteArg(path), "CP0", (num, line) => lines.Push(line))
        catch
            return false

        total := 0
        first := ""
        for line in lines
        {
            if !line
                continue
            ;bsdtar 会还原符号链接/硬链接，后续条目可以借链接写出临时目录；直接拒绝。
            mode := SubStr(line, 1, 1)
            if (mode = "l" || mode = "h")
            {
                this.unsafeArchive := true
                this.failReason := "bsdtar 压缩包含链接条目，已跳过（防止写出临时目录）"
                return false
            }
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
        if !first || SubStr(first, 1, 1) = "-"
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
        passPwd := knownPassword
        if passPwd = "" && RegExMatch(pass, '-p"((?:[^"\\]|\\.)*)"', &m)
            passPwd := m[1]
        addPwd(passPwd)
        this.EnsureTaskPasswordLibrary()
        for p in this.password
            addPwd(p)
        if !pwds.Length
            return false

        try DirCreate(tmpDir)

        pg := "", txt := "", bar := ""
        cancelled := false
        if !this.SilentMode()
        {
            pg := Gui("+AlwaysOnTop", "SmartZip - bsdtar")
            pg.SetFont("s10")
            eng := pg.AddText(PopupStyle.TextOptions("w460"), "解压引擎：bsdtar / libarchive（" this.bsdtarExe "）")
            txt := pg.AddText(PopupStyle.TextOptions("w460"), "正在准备测试密码...")
            bar := pg.AddProgress("w460 h20 Range0-100")
            btn := pg.AddButton("w100", "取消")
            btn.OnEvent("Click", (*) => cancelled := true)
            PopupStyle.Apply(pg)
            pg.Show("w500 h160")
        }

        found := ""
        foundIdx := 0
        for idx, pwd in pwds
        {
            if cancelled
                break
            if pg
            {
                txt.Value := "正在试第 " idx " / " pwds.Length " 个密码（引擎：bsdtar）"
                bar.Value := Round((idx - 1) / pwds.Length * 100)
                Sleep(30)
            }
            ; 条目名/密码不经过 cmd.exe，避免引号和 & 被解释成命令。
            cmd := QuoteArg(this.bsdtarExe) " --passphrase " QuoteArg(pwd) " -xOf " QuoteArg(path) " " QuoteArg(first)
            code := this.RunQuiet(cmd)
            if (code = 0)
            {
                found := pwd
                foundIdx := idx
                break
            }
        }

        if found && !cancelled
        {
            if pg
            {
                txt.Value := "已命中第 " foundIdx " / " pwds.Length " 个密码（引擎：bsdtar）"
                bar.Value := 100
                Sleep(200)
            }
            this.AddStep("密码匹配: 第 " foundIdx " / " pwds.Length " 个（bsdtar）")
        }

        if !found || cancelled
        {
            this.AddStep("ERROR: bsdtar 未识别密码")
            if pg
            {
                PopupStyle.Forget(pg)
                try pg.Destroy()
            }
            if !this.failReason
                this.failReason := "bsdtar 无法识别密码"
            return false
        }

        if pg
            txt.Value := "正在用 bsdtar 解压...（引擎：bsdtar / libarchive）"
        this.AddStep("bsdtar: 解压 -> " tmpDir)
        pid := 0
        try
            Run(QuoteArg(this.bsdtarExe) " --passphrase " QuoteArg(found) " -xf " QuoteArg(path) " -C " QuoteArg(tmpDir), , "Hide", &pid)
        catch
            pid := 0
        if pid
            this.AssignPidToKillJob(pid)
        if !pid
        {
            if pg
            {
                PopupStyle.Forget(pg)
                try pg.Destroy()
            }
            return false
        }

        while ProcessExist(pid)
        {
            WatchService.PumpNotify()
            if cancelled
            {
                try ProcessClose(pid)
                break
            }
            if pg
            {
                size := this.DirSize(tmpDir)
                pct := total ? Min(99, Round(size / total * 100)) : 0
                bar.Value := pct
            }
            Sleep(200)
        }
        if !cancelled
            try ProcessWaitClose(pid, 1800)
        if pg
        {
            PopupStyle.Forget(pg)
            try pg.Destroy()
        }

        ;双保险：即使 bsdtar 版本没有在列表里暴露链接，也不接受解压出的 reparse point。
        if !cancelled && DirExist(tmpDir)
        {
            loop files tmpDir "\*.*", "RDF"
            {
                if InStr(A_LoopFileAttrib, "L")
                {
                    this.unsafeArchive := true
                    this.failReason := "bsdtar 解压出链接条目，已拒绝"
                    try DirDelete(tmpDir, 1)
                    return false
                }
            }
        }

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
                cmd := QuoteArg(this.bsdtarExe) " -xOf " QuoteArg(path) " " QuoteArg(first)
                try
                    if this.RunQuiet(cmd) = 0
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
        ; GBK 把无法映射的字节写成私用区字符，正常文件名几乎不会出现
        loop parse name
            if (code := Ord(A_LoopField)) >= 0xE000 && code <= 0xF8FF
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

        ; 先尝试直接把乱码文件名还原成原始名称，还原彻底成功就不再打开外部工具
        plan := this.BuildMojibakePlan()
        if plan.Length && this.ConfirmMojibake(plan)
        {
            applied := this.ApplyMojibakePlan(plan)
            if applied && !this.HasMojibake()
            {
                this.AddStep("自动还原乱码文件名: " applied " 项")
                if !this.SilentMode()
                {
                    ToolTip("检测到文件名乱码，已自动还原 " applied " 项")
                    SetTimer(() => ToolTip(), -5000)
                }
                return false
            }
        }

        ; 无法自动判断、用户选择手动或仍有残留时，沿用打开修复工具的流程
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
            Run('"' this.mojibakeExe '" "' target '"', A_WorkingDir, this.SilentMode() ? "Hide" : "")
        catch as err
        {
            this.AddFailure("", "调用日文乱码处理软件失败：" err.Message)
            return true
        }

        if !this.SilentMode()
        {
            ToolTip("检测到解压结果文件名可能乱码，已调用日文乱码处理软件；本次自动复制已跳过")
            SetTimer(() => ToolTip(), -5000)
        }
        return true
    }

    ; 乱码名的还原思路与“日文乱码处理软件”一致：把当前名称按当时用错的代码页编回字节，
    ; 再按候选代码页解码。只有往返完全一致、字符也像正常文件名时才采纳。
    ConvertFileName(text, fromCP, toCP)
    {
        length := StrPut(text, "CP" fromCP)
        if (length <= 1)
            return ""
        buf := Buffer(length, 0)
        written := StrPut(text, buf, "CP" fromCP)
        return StrGet(buf, written - 1, "CP" toCP)
    }

    FileNameCharWeight(code)
    {
        if (code >= 0x20 && code <= 0x7E)
            return 1
        if (code >= 0x3040 && code <= 0x30FF)
            return 3
        if (code >= 0x4E00 && code <= 0x9FFF)
            return 2
        if (code >= 0xFF61 && code <= 0xFF9F)
            return 1
        if (code >= 0xAC00 && code <= 0xD7AF)
            return 1
        if (code >= 0x3000 && code <= 0x303F)
            return 1
        if (code >= 0xFF01 && code <= 0xFF60)
            return 1
        return -1
    }

    IsPlausibleFileName(text)
    {
        if text = "" || StrLen(text) > 200
            return false
        loop parse text
            if this.FileNameCharWeight(Ord(A_LoopField)) < 0
                return false
        return true
    }

    FileNameScore(text)
    {
        score := 0
        loop parse text
            score += this.FileNameCharWeight(Ord(A_LoopField))
        return score
    }

    RepairMojibakeName(name)
    {
        if !this.IsGarbledName(name)
            return ""
        ; 能触发检测的乱码几乎都来自“UTF-8 字节被别的代码页解码”，
        ; 所以只尝试还原成 UTF-8；还原不回来说明字节已经丢失，交给外部工具
        static sources := [932, 936, 1252, 950, 437, 850, 1251, 874, 949]
        best := "", bestScore := -1
        seen := Map()
        for fromCP in sources
        {
            converted := this.ConvertFileName(name, fromCP, 65001)
            if converted = "" || converted = name || seen.Has(converted)
                continue
            if !this.IsPlausibleFileName(converted)
                continue
            if this.ConvertFileName(converted, 65001, fromCP) != name
                continue
            seen[converted] := true
            score := this.FileNameScore(converted)
            if (score > bestScore)
            {
                best := converted
                bestScore := score
            }
        }
        return best
    }

    BuildMojibakePlan()
    {
        paths := [], seen := Map()
        for out in this.outputs
            if FileExist(out)
                this.CollectMojibakePaths(out, &paths, &seen)

        plan := []
        for path in paths
        {
            SplitPath(path, &name, &dir)
            newName := this.RepairMojibakeName(name)
            if newName = ""
                continue
            plan.Push({ old: path, new: dir "\" newName, depth: this.PathDepth(path) })
        }

        ; 先改深层、再改父目录，避免子项路径失效
        loop plan.Length - 1
        {
            item := plan[A_Index + 1]
            j := A_Index
            while (j >= 1 && plan[j].depth < item.depth)
            {
                plan[j + 1] := plan[j]
                j--
            }
            plan[j + 1] := item
        }
        return plan
    }

    CollectMojibakePaths(root, &paths, &seen)
    {
        if seen.Has(root)
            return
        seen[root] := true
        SplitPath(root, &name)
        if this.IsGarbledName(name)
            paths.Push(root)
        if !DirExist(root)
            return
        loop files root "\*.*", "RDF"
        {
            path := A_LoopFileFullPath
            if seen.Has(path)
                continue
            seen[path] := true
            SplitPath(path, &name)
            if this.IsGarbledName(name)
                paths.Push(path)
        }
    }

    PathDepth(path)
    {
        depth := 0
        loop parse path, "\\"
            depth++
        return depth
    }

    ConfirmMojibake(plan)
    {
        ; 命令行/后台调用时不再弹窗，直接按推算结果重命名
        if this.SilentMode()
            return true

        msg := "检测到解压结果中有疑似乱码的文件名，可以按下面的结果重命名：`n`n"
        n := 0
        for item in plan
        {
            n++
            if (n > 10)
            {
                msg .= "……另有 " (plan.Length - 10) " 项`n"
                break
            }
            SplitPath(item.old, &oldName)
            SplitPath(item.new, &newName)
            msg .= oldName "  →  " newName "`n"
        }
        msg .= "`n是否立即重命名？`n选择“否”将打开日文乱码处理软件手动处理，并跳过本次自动复制。"
        return this.MsgBoxCascade(msg, app " - 乱码文件名", "YesNo Icon?") = "Yes"
    }

    ApplyMojibakePlan(plan)
    {
        applied := 0
        renamed := Map()
        for item in plan
        {
            if !FileExist(item.old)
                continue
            if FileExist(item.new)
            {
                this.AddStep("跳过重命名（目标已存在）: " item.new)
                continue
            }
            try
            {
                ; AHK 的 FileMove 只处理文件，目录要用 DirMove
                if DirExist(item.old)
                    DirMove(item.old, item.new, false)
                else
                    FileMove(item.old, item.new, false)
                if FileExist(item.new)
                {
                    renamed[item.old] := item.new
                    applied++
                    this.AddStep("重命名: " item.old " -> " item.new)
                }
            }
        }
        if applied
            for index, out in this.outputs
                if renamed.Has(out)
                    this.outputs[index] := renamed[out]
        return applied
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

        path := WatchNormalizePath(path)
        key := WatchPathKey(path)
        for out in this.outputs
        {
            outKey := WatchPathKey(out)
            if outKey = key
                return
            if DirExist(out) && WatchPathIsUnder(key, outKey)
                return
        }

        if DirExist(path)
        {
            kept := []
            for out in this.outputs
                if !WatchPathIsUnder(WatchPathKey(out), key)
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

        status := "", latest := "", url := "", digest := "", message := ""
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
            else if key = "DIGEST"
                digest := value
            else if key = "MESSAGE"
                message := value
        }

        if status = "latest" && latest
            return {version: latest, url: "", digest: ""}
        if status != "update"
            throw Error(message ? message : "未收到有效的版本检查结果。")
        if !latest
            throw Error("发布页缺少版本号。")
        if !url
            throw Error("版本 " latest " 缺少可下载的更新包。")
        if !digest
            throw Error("发布页未提供更新包 SHA-256 校验值，已中止自动更新。请稍后重试或手动下载。")
        return {version: latest, url: url, digest: digest}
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
        upCmd := '"' ps '" -NoProfile -ExecutionPolicy Bypass -File "' scriptPath '" -Url "' release.url '" -Version "' release.version '" -Digest "' release.digest '" -InstallDir "' A_ScriptDir '" -WaitPid ' DllCall("GetCurrentProcessId")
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
        else if this.emptyExtraction && !this.outputs.Length
            resultText := this.copyTo ? "处理成功（压缩包为空或只包含空文件夹，没有可复制的文件）" : "处理成功（压缩包为空或只包含空文件夹）"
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

        if this.HasOwnProp("embeddedInfo") && this.embeddedInfo
            msg .= "`n内嵌压缩包：" this.embeddedInfo.format "，偏移 " this.embeddedInfo.offset "（从 0 起算）`n"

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
            msg .= "`n最终产物：无" ((this.emptyExtraction && !this.outputs.Length) ? "（压缩包为空或只包含空文件夹）" : "（未解出文件或已被删除）") "`n"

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
        embedded := ""
        if entry.HasOwnProp("embedded") && entry.embedded
        {
            info := entry.embedded
            endKnown := !info.HasOwnProp("endKnown") || info.endKnown
            endJson := endKnown ? info.end : "null"
            embedded := ',"embedded":{"format":' this.JsonString(info.format)
                . ',"offset":' info.offset ',"offsetBase":0'
                . ',"end":' endJson ',"endKnown":' (endKnown ? "true" : "false")
                . ',"candidates":' info.candidates
                . ',"damaged":' info.damaged ',"failure":' this.JsonString(info.failure) '}'
        }
        checks := ""
        if this.to = "t" && this.HasOwnProp("checkResults") && this.checkResults.Length
        {
            checkItems := []
            for item in this.checkResults
                checkItems.Push('{"path":' this.JsonString(item.path)
                    . ',"name":' this.JsonString(item.name)
                    . ',"ok":' (item.ok ? "true" : "false")
                    . ',"reason":' this.JsonString(item.reason)
                    . ',"warning":' this.JsonString(item.warning)
                    . ',"volumes":' item.volumes
                    . ',"size":' item.size '}')
            checks := ',"checks":' this.JsonArray(checkItems)
        }
        json := '{"status":' this.JsonString(status) ',"sources":' this.JsonArray(entry.sources, true)
            . ',"outputs":' this.JsonArray(entry.outputs, true) ',"localOutputs":' this.JsonArray(localOutputs, true)
            . ',"copies":' this.JsonArray(copies) ',"errors":' this.JsonIssues(errors) ',"skips":' this.JsonIssues(skips) embedded checks '}'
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

    ; 把本次选中的路径按“同一个压缩包的分卷组”归一：同一个包只保留第一卷，
    ; 不同包各自成组。选中顺序任意（Ctrl 乱序点选）不影响结果。
    BuildVolumeGroups()
    {
        return ArchiveDetect.BuildVolumeGroups(this.arr)
    }
    ;内部诊断：输出归一计划（JSON），供自动化测试断言“30 卷只出 1 个任务”。
    WriteVolumePlan()
    {
        groups := this.BuildVolumeGroups()
        items := []
        spawnable := 0, blocked := 0
        for group in groups
        {
            if group.firstExists
                spawnable++
            else
                blocked++
            items.Push('{"first":' this.JsonString(group.first)
                . ',"firstExists":' (group.firstExists ? "true" : "false")
                . ',"kind":' this.JsonString(group.kind)
                . ',"selectedCount":' group.selected.Length
                . ',"volumeCount":' group.volumes.Length
                . ',"isFirstSelected":' (group.isFirstSelected ? "true" : "false")
                . ',"missing":' this.JsonArray(group.missing, true)
                . ',"zero":' this.JsonArray(group.zero, true)
                . ',"setBytes":' this.ArchiveSetSize({ volumes: group.volumes })
                . ',"expectedTasks":' (group.firstExists ? 1 : 0) '}')
        }
        text := '{"selected":' this.arr.Length ',"groups":' groups.Length
            . ',"expectedTasks":' spawnable ',"blockedGroups":' blocked
            . ',"items":' this.JsonArray(items) '}'
        if this.volumePlanOut
        {
            try FileDelete(this.volumePlanOut)
            try FileAppend(text, this.volumePlanOut, "UTF-8")
        }
        if this.commandReportPath
        {
            writeCode := this.WriteJsonResultFile(this.commandReportPath, text)
            if writeCode
                return writeCode
        }
        try FileAppend(text "`n", "*", "UTF-8")
        return 0
    }

    WriteJsonResultFile(path, text)
    {
        temp := path ".tmp." DllCall("GetCurrentProcessId", "UInt")
        try
        {
            out := FileOpen(temp, "w", "UTF-8-RAW")
            try out.Write(text "`n")
            finally out.Close()
            FileMove(temp, path, 0)
            return 0
        }
        catch as err
        {
            try FileAppend("SmartZip: 无法写入结果文件：" err.Message "`n", "**", "UTF-8-RAW")
            return 3
        }
        finally
        {
            if FileExist(temp)
                try FileDelete(temp)
        }
    }

    ; 公开无头命令 list：复用 ArchivePreview 的目录解析（含复合 ZIP 尾部目录与中文乱码重试），
    ; 不弹预览窗口、不写预览缓存/任务日志，只输出 JSON（stdout，且可同时写 --result）。
    ListArchives()
    {
        if !this.settingsLoaded
            this.LoadUnzipSettings()
        this.EnsureTaskPasswordLibrary()
        limit := 0
        if this.commandOptions.values.Has("limit")
            limit := Integer(this.commandOptions.values["limit"])
        tasks := [], okCount := 0, partialCount := 0, uniqueStatus := "", seenTargets := Map()
        for path in this.arr
        {
            vol := ArchiveDetect.Volumes(path)
            target := vol.first ? vol.first : path
            seenKey := StrLower(target)
            if seenTargets.Has(seenKey)
                continue
            seenTargets[seenKey] := true
            issues := [], listing := 0, reason := ""
            if !vol.firstExists
            {
                reason := vol.missing.Length ? ("缺少分卷：" this.JoinFileNames(vol.missing)) : ("找不到第一卷或文件不存在：" this.BaseName(target))
                issues.Push({ file: path, reason: reason })
            }
            else if vol.missing.Length
            {
                reason := "缺少分卷：" this.JoinFileNames(vol.missing)
                issues.Push({ file: target, reason: reason })
            }
            else if vol.zero.Length
            {
                reason := "分卷为空（可能还没下载完整）：" this.JoinFileNames(vol.zero)
                issues.Push({ file: target, reason: reason })
            }
            else
            {
                read := ArchiveDetect.ReadListing(this, target, false)
                listing := read.listing
                lastError := read.error
                if !listing
                {
                    reason := lastError != "" ? lastError : "无法读取压缩包目录"
                    issues.Push({ file: target, reason: reason })
                }
                else if !listing.readable
                {
                    reason := listing.locked
                        ? (this.vaultLockedIssue ? "密码库已锁定，无可用密码" : "压缩包已加密，需要密码（可用 --password=... 或密码库）")
                        : "无法读取压缩包目录（不是压缩包、格式不支持或文件已损坏）"
                    issues.Push({ file: target, reason: reason })
                    listing := 0
                }
                else if listing.locked
                {
                    reason := this.vaultLockedIssue ? "密码库已锁定，无可用密码" : "压缩包已加密，需要密码（可用 --password=... 或密码库）"
                    issues.Push({ file: target, reason: reason })
                    listing := 0
                }
            }
            status := "failed"
            if listing
            {
                status := listing.incomplete ? "partial" : "ok"
                if listing.incomplete
                    issues.Push({ file: target, reason: "压缩包不完整，以下目录可能缺项" })
            }
            taskJson := '{"status":' this.JsonString(status)
                . ',"sources":' this.JsonArray([path], true)
                . ',"outputs":[],"localOutputs":[],"copies":[]'
                . ',"errors":' this.JsonIssues(issues) ',"skips":[]'
            if listing
                taskJson .= ',"listing":' this.BuildListingJson(target, listing, limit)
            taskJson .= "}"
            tasks.Push(taskJson)
            okCount += status = "ok"
            partialCount += status = "partial"
            if uniqueStatus = ""
                uniqueStatus := status
            else if uniqueStatus != status
                uniqueStatus := "failed"
        }
        status := okCount = tasks.Length ? "ok" : (okCount || partialCount ? "partial" : uniqueStatus)
        report := '{"version":1,"command":"list","status":' this.JsonString(status) ',"tasks":' this.JsonArray(tasks) '}'
        try FileAppend(report "`n", "*", "UTF-8")
        if this.commandReportPath
        {
            writeCode := this.WriteJsonResultFile(this.commandReportPath, report)
            if writeCode
                return writeCode
        }
        return status = "ok" ? 0 : 1
    }

    ; 公共无头只读命令：detect 对每个输入路径输出真实格式/分卷组完整性/内嵌隐藏压缩包，
    ; 可选 --verify / --encoding / --precheck / --deep 复用既有检测与校验实现。
    ; 不弹窗、不写任务日志、不保存密码。
    DetectArchives()
    {
        if !this.settingsLoaded
            this.LoadUnzipSettings()
        this.EnsureTaskPasswordLibrary()
        values := this.commandOptions.values
        opts := { verify: values.Get("verify", "off") = "on",
            encoding: values.Get("encoding", "off") = "on",
            precheck: values.Get("precheck", "off") = "on",
            precheckDir: values.Get("precheck-dir", ""),
            deep: values.Get("deep", "off") = "on",
            codePage: values.Get("code-page", "") }
        items := [], okCount := 0, partialCount := 0, uniqueStatus := ""
        for path in this.arr
        {
            item := ArchiveDetect.Detect(path, this, opts)
            items.Push(this.BuildDetectItemJson(item))
            status := item.status
            okCount += status = "ok"
            partialCount += status = "partial"
            if uniqueStatus = ""
                uniqueStatus := status
            else if uniqueStatus != status
                uniqueStatus := "failed"
        }
        status := okCount = items.Length ? "ok" : (okCount || partialCount ? "partial" : uniqueStatus)
        report := '{"version":1,"command":"detect","status":' this.JsonString(status)
            . ',"items":' this.JsonArray(items) '}'
        try FileAppend(report "`n", "*", "UTF-8")
        if this.commandReportPath
        {
            writeCode := this.WriteJsonResultFile(this.commandReportPath, report)
            if writeCode
                return writeCode
        }
        return status = "ok" ? 0 : 1
    }

    BuildDetectItemJson(item)
    {
        split := item.split
        embedded := item.embedded
        errors := []
        for issue in item.errors
            errors.Push('{"path":' this.JsonString(issue.path) ',"message":' this.JsonString(issue.message) '}')
        json := '{"status":' this.JsonString(item.status)
            . ',"path":' this.JsonString(item.path)
            . ',"name":' this.JsonString(item.name)
            . ',"exists":' (item.exists ? "true" : "false")
            . ',"isDirectory":' (item.isDirectory ? "true" : "false")
            . ',"size":' item.size
            . ',"mtime":' this.JsonString(item.mtime)
            . ',"extension":' this.JsonString(item.extension)
            . ',"extensionLooksArchive":' (item.extensionLooksArchive ? "true" : "false")
            . ',"extensionMismatch":' (item.extensionMismatch ? "true" : "false")
            . ',"renamed":' (item.renamed ? "true" : "false")
            . ',"fakeExtension":' (item.fakeExtension ? "true" : "false")
            . ',"isArchive":' (item.isArchive ? "true" : "false")
            . ',"format":' this.JsonString(item.format)
            . ',"split":{"isVolume":' (split.isVolume ? "true" : "false")
            . ',"complete":' (split.completeKnown ? (split.complete ? "true" : "false") : "null")
            . ',"kind":' this.JsonString(split.kind)
            . ',"first":' this.JsonString(split.first)
            . ',"firstExists":' (split.firstExists ? "true" : "false")
            . ',"presentVolumes":' split.presentVolumes
            . ',"expectedVolumes":' (split.expectedKnown ? split.expectedVolumes : "null")
            . ',"missing":' this.JsonArray(split.missing, true)
            . ',"zero":' this.JsonArray(split.zero, true)
            . ',"reason":' this.JsonString(split.reason)
            . ',"contentFormat":' this.JsonString(split.contentFormat)
            . ',"headerEncrypted":' (split.headerEncrypted ? "true" : "false")
            . ',"needsMoreVolumes":' (split.needsMoreVolumes ? "true" : "false")
            . '}'
            . ',"embedded":{"found":' (embedded.found ? "true" : "false")
            . ',"format":' this.JsonString(embedded.format)
            . ',"offset":' embedded.offset
            . ',"end":' (embedded.endKnown ? embedded.end : "null")
            . ',"endKnown":' (embedded.endKnown ? "true" : "false")
            . ',"encrypted":' (embedded.encrypted ? "true" : "false")
            . ',"candidates":' embedded.candidates
            . ',"damaged":' embedded.damaged
            . ',"failure":' this.JsonString(embedded.failure)
            . ',"reason":' this.JsonString(embedded.reason)
            . '}'
        if IsObject(item.verify)
            json .= ',"verify":' this.BuildDetectVerifyJson(item.verify)
        if IsObject(item.encoding)
            json .= ',"encoding":' this.BuildDetectEncodingJson(item.encoding)
        if IsObject(item.nested)
            json .= ',"nested":' this.BuildDetectNestedJson(item.nested)
        if IsObject(item.precheck)
            json .= ',"precheck":' this.BuildDetectPrecheckJson(item.precheck)
        json .= ',"reason":' this.JsonString(item.reason) ',"errors":' this.JsonArray(errors) '}'
        return json
    }

    BuildDetectVerifyJson(v)
    {
        return '{"checked":true,"ok":' (v.ok ? "true" : "false")
            . ',"reason":' this.JsonString(v.reason)
            . ',"warning":' this.JsonString(v.warning)
            . ',"encrypted":' (v.HasOwnProp("encrypted") && v.encrypted ? "true" : "false")
            . ',"corrupt":' (v.HasOwnProp("corrupt") && v.corrupt ? "true" : "false")
            . ',"invalid":' (v.HasOwnProp("invalid") && v.invalid ? "true" : "false")
            . ',"incomplete":' (v.HasOwnProp("incomplete") && v.incomplete ? "true" : "false")
            . ',"missing":' this.JsonArray(v.HasOwnProp("missing") ? v.missing : [], true)
            . ',"volumes":' v.volumes
            . ',"size":' v.size
            . ',"code":' (v.HasOwnProp("code") ? v.code : -1) '}'
    }

    BuildDetectEncodingJson(e)
    {
        return '{"checked":true,"readable":' (e.readable ? "true" : "false")
            . ',"locked":' (e.locked ? "true" : "false")
            . ',"encrypted":' (e.encrypted ? "true" : "false")
            . ',"incomplete":' (e.incomplete ? "true" : "false")
            . ',"garbled":' (e.garbled ? "true" : "false")
            . ',"codePage":' this.JsonString(e.codePage)
            . ',"detectedCodePage":' this.JsonString(e.detectedCodePage)
            . ',"recommendedCodePage":' this.JsonString(e.recommendedCodePage)
            . ',"entries":' e.entries
            . ',"reason":' this.JsonString(e.reason) '}'
    }

    BuildDetectNestedJson(n)
    {
        entries := []
        for entry in n.entries
            entries.Push('{"path":' this.JsonString(entry.path)
                . ',"name":' this.JsonString(entry.name)
                . ',"extension":' this.JsonString(entry.extension)
                . ',"size":' entry.size
                . ',"encrypted":' (entry.encrypted ? "true" : "false")
                . ',"formatHint":' this.JsonString(entry.formatHint) '}')
        return '{"checked":true,"readable":' (n.readable ? "true" : "false")
            . ',"count":' n.count
            . ',"truncated":' (n.truncated ? "true" : "false")
            . ',"entries":' this.JsonArray(entries)
            . ',"reason":' this.JsonString(n.reason) '}'
    }

    BuildDetectPrecheckJson(p)
    {
        return '{"checked":' (p.checked ? "true" : "false")
            . ',"enough":' (p.enough ? "true" : "false")
            . ',"needBytes":' p.needBytes
            . ',"conflicts":' p.conflicts
            . ',"targetDir":' this.JsonString(p.targetDir)
            . ',"targetFreeBytes":' p.targetFreeBytes
            . ',"tempDir":' this.JsonString(p.tempDir)
            . ',"tempFreeBytes":' p.tempFreeBytes
            . ',"reason":' this.JsonString(p.reason) '}'
    }

    ListingFolderCount(node)
    {
        count := 0
        if !node || !node.HasProp("items")
            return 0
        for item in node.items
            if item.folder
                count += 1 + this.ListingFolderCount(item)
        return count
    }

    BuildListingJson(target, listing, limit := 0)
    {
        entries := [], returned := 0, truncated := false
        for entry in listing.entries
        {
            if limit > 0 && returned >= limit
            {
                truncated := true
                break
            }
            entryTime := entry.HasOwnProp("time") ? entry.time : ""
            entrySize := entry.HasOwnProp("size") && entry.size > 0 ? entry.size : 0
            entries.Push('{"path":' this.JsonString(entry.path)
                . ',"folder":' (entry.folder ? "true" : "false")
                . ',"size":' entrySize
                . ',"time":' this.JsonString(entryTime)
                . ',"encrypted":' (entry.HasOwnProp("encrypted") && entry.encrypted ? "true" : "false") '}')
            returned += 1
        }
        return '{"archive":' this.JsonString(target)
            . ',"readable":' (listing.readable ? "true" : "false")
            . ',"encrypted":' (listing.encrypted ? "true" : "false")
            . ',"locked":' (listing.locked ? "true" : "false")
            . ',"incomplete":' (listing.incomplete ? "true" : "false")
            . ',"files":' listing.root.files
            . ',"folders":' this.ListingFolderCount(listing.root)
            . ',"bytes":' listing.root.bytes
            . ',"totalEntries":' listing.entries.Length
            . ',"returnedEntries":' returned
            . ',"truncated":' (truncated ? "true" : "false")
            . ',"entries":' this.JsonArray(entries) '}'
    }

    ; 分卷/缺卷问题合并成一次提示：不同包、不同问题都放在同一个窗口，
    ; 绝不按卷逐个弹。命令行/后台任务不弹窗，问题会写进任务步骤。
    ShowVolumeNotices(notices)
    {
        if !notices.Length || this.SilentMode()
            return
        text := ""
        for item in notices
            text .= (text ? "`n`n" : "") item
        MsgBox(text, "SmartZip - 分卷检查", "Iconi")
    }

    ;多选时按“压缩包”而不是按“文件”启动独立进程：一组分卷只解一次，
    ;不同压缩包各一个任务。这样 30 个分卷不会再变成 30 个窗口/30 次预检。
    SpawnIndependent()
    {
        if !this.settingsLoaded
            this.LoadUnzipSettings()

        this.multiSpawned := true
        groups := this.BuildVolumeGroups()
        notices := [], jobs := [], reportedJobs := []
        ; 同一次提交（显式多选/拖入/多路径）共用一个批次和同一个时间轴起点；
        ; 由入口（Contextmenu）传进来的批次优先，没有则在本进程生成。不靠进程 ID
        ; 或时间接近去猜：只有 batch 字段相同的任务才会画在同一条时间轴上。
        batch := this.batchId ? this.batchId : this.NewGuid()
        batchStart := this.TaskSubmitted()
        for group in groups
        {
            first := group.first
            problem := ""
            ; 第一卷不存在、缺中间卷或空卷时，7-Zip 都不可能解出完整内容；
            ; 直接给出一次明确失败，不再启动子进程空跑。
            if !group.firstExists
            {
                problem := "找不到第一卷：" first
                if group.missing.Length
                    problem .= "`n缺少分卷：" this.JoinFileNames(group.missing, 8)
            }
            else if group.missing.Length
                problem := "分卷不连续，缺少：" this.JoinFileNames(group.missing, 8)
            else if group.zero.Length
                problem := "分卷为空，可能未下载完整：" this.JoinFileNames(group.zero, 8)

            if problem
                notices.Push(problem)
            else if !group.isFirstSelected
                notices.Push("选中的是后续分卷，已自动归一到第一卷：" this.BaseName(first))

            job := this.NewTask("x", [first], "排队中")
            job.controllable := true
            job.batch := batch
            job.start := batchStart
            job.submitted := batchStart
            job.volumeKind := group.kind
            job.volumeCount := group.volumes.Length
            work := { entry: job, pid: 0, report: "" }
            ; 一组分卷只归一到一个任务；有明确问题时不再启动 7-Zip 空跑。
            if problem
            {
                job.result := "失败"
                job.volumeProblem := problem
                job.steps.Push(problem)
                try this.CommitTask(job)
                ; 命令行/自动化也要能从 --result 看到“为什么没解”，不能只留一个空失败。
                if this.commandReportPath
                    this.commandTasks.Push(this.CommandTask(job, [{ file: first, reason: problem }]))
                continue
            }
            if this.commandReportPath
            {
                work.report := A_Temp "\SmartZip-report-" job.id ".json"
                reportedJobs.Push(work)
            }
            if !group.isFirstSelected
                job.steps.Push("已选后卷，自动从第一卷解压：" this.BaseName(first))
            try this.WriteLiveTask(job)
            jobs.Push(work)
        }

        ; 合并提示放在启动任何解压进程之前，用户只看到一次确认/告知。
        this.ShowVolumeNotices(notices)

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
            reason := "解压进程未返回结果"
            if job.entry.result = "跳过"
                reason := "不是第一卷分卷"
            else if job.entry.HasProp("volumeProblem") && job.entry.volumeProblem
                reason := job.entry.volumeProblem
            issue := { file: job.entry.file, reason: reason }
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
            if !this.SilentMode()
                MsgBox("无法创建临时文件夹：`n`n" resultDir "`n`n" err.Message, app " - 智能解压", "IconX")
            else
                this.AddFailure("", "无法创建临时文件夹：" err.Message)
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

            if !this.SilentMode()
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
            else if !this.SilentMode()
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

        values := this.commandOptions.values
        sourceDir := A_WorkingDir
        if values.Has("output")
            SetWorkingDir(values["output"])
        customName := values.Get("name", "")
        if customName && count = this.arr.Length && count > 1
            throw ValueError("指定压缩包名称时，请单独压缩每个文件夹。")

        format := StrLower(values.Get("format", ini.compressFormat || "zip"))
        if !InStr("|zip|7z|tar|", "|" format "|")
            throw ValueError("--format 支持 zip、7z 或 tar。")
        args := this.CompressionArguments(format, values)
        ; 开启密码库保护时，先把本任务使用的 CLI/设置密码纳入任务密码记录：
        ; 交互模式可解锁密码库后 sealed 保存；静默模式只复用已记住凭据，绝不弹窗。
        if this.vaultProtected && values.Get("password", ini.compressPassword || "") != ""
        {
            if this.SilentMode()
            {
                ; 静默模式只复用已记住凭据来 sealed 保存任务密码，不能弹解锁窗口。
                vault := 0
                try vault := PasswordVault.Read()
                catch
                    vault := 0
                if vault
                {
                    credential := PasswordVault.Remembered(vault)
                    if credential
                    {
                        try
                        {
                            PasswordVault.Open(vault, credential)
                            this.vaultCredential := credential
                        }
                        catch
                            this.vaultCredential := 0
                    }
                }
            }
            else
            {
                vault := 0
                try vault := PasswordVault.Read()
                catch as err
                    MsgBox(err.Message, "SmartZip - 密码库", "Icon!")
                if IsObject(vault) && vault
                {
                    try PasswordVault.WithSessionUnlock(vault, () => this.UnlockTaskPasswordLibrary(vault))
                    catch as err
                        MsgBox(err.Message, "SmartZip - 密码库", "Icon!")
                }
            }
        }
        ext := "." format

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
                this.CompressTo(zipName, ext, args " " QuoteArg(RTrim(i, "\") "\*"), hideBool, hideBool || count > 1)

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

    ;根据设置和命令行参数生成 7-Zip 的压缩参数（不含输入路径）。
    CompressionArguments(format, values)
    {
        password := values.Get("password", ini.compressPassword || "")
        if format = "tar" && password != ""
            throw ValueError("tar 格式不支持密码，请改用 zip 或 7z。")
        if password != ""
            this.taskPassword := password

        args := " -t" format
        level := values.Get("level", ini.compressLevel)
        if level != ""
        {
            if !(level ~= "^[0-9]$")
                throw ValueError("压缩级别需要 0 到 9 的整数。")
            args .= " -mx=" level
        }
        if password != ""
        {
            args .= " " QuoteArg("-p" password)
            if format = "zip"
                args .= " -mem=AES256"
        }
        if format = "7z"
        {
            encryptHeader := values.Get("encrypt-header", ini.compressHeader ? "on" : "off")
            if password != "" && encryptHeader = "on"
                args .= " -mhe=on"
            method := StrLower(values.Get("method", ini.compressMethod || "lzma2"))
            if !(method ~= "^[a-z0-9]+$")
                throw ValueError("压缩方法只能包含字母和数字。")
            if method != "lzma2"
                args .= " -m0=" method
            solid := values.Get("solid", ini.compressSolid ? "on" : "off")
            args .= solid = "on" ? " -ms=on" : " -ms=off"
        }
        threads := Integer(values.Get("threads", ini.compressThreads || 0))
        if threads > 0
            args .= " -mmt=" threads
        volume := StrLower(values.Get("volume", ini.compressVolume || ""))
        if volume != ""
        {
            if !(volume ~= "^\d{1,6}[bkmg]?$")
                throw ValueError("分卷大小需要类似 100m、1g 的格式。")
            args .= " -v" volume
        }
        patterns := []
        ini.ReadLoop("compressExclude", patterns)
        for pattern in patterns
            if pattern != ""
                args .= " " QuoteArg("-x!" pattern)
        ;命令行 --exclude-ext / --exclude-name 已经在解析时转成了带引号的 -x! 参数
        for exclude in this.commandOptions.excludes
            args .= " " exclude
        if values.Get("delete-source", ini.compressDeleteSource ? "on" : "off") = "on"
            args .= " -sdel"
        return args
    }

    CompressTo(base, ext, args, isConsole := false, hide := false)
    {
        ;args 形如 -tzip ...；扩展名由这里拼接，路径统一交给 QuoteArg。
        archive := base ext
        tail := args
        if SubStr(tail, 1, StrLen(ext) + 1) = ext '"'
            tail := SubStr(tail, StrLen(ext) + 2)
        this.Run7z(isConsole, "a", archive, tail, hide, , A_LineNumber)
        path := archive
        if this.exitCode = 255
            this.wasCancelled := true
        else if this.exitCode <= 1 && (FileExist(path) || FileExist(path ".001"))
        {
            if FileExist(path)
                this.AddOutput(path)
            else
                ;分卷压缩只把第一卷作为产物，后续卷交给解压时自动识别。
                this.AddOutput(path ".001")
            if this.exitCode
                this.AddFailure(path, "压缩完成，但 7-Zip 报告有文件未能完整添加")
        }
        else
            this.AddFailure(path, "未能创建压缩包（7-Zip 退出码 " this.exitCode "）")
    }

    ; 大文件识别/预检/扫描阶段的早期可见状态。NoActivate 避免抢焦点，
    ; 扫描结束或进入 7zG 前由 ClosePrepStatus() 关闭。
    ShowPrepStatus(text)
    {
        if this.prepGui
        {
            this.SetPrepStatus(text)
            return
        }
        try
        {
            g := Gui("+AlwaysOnTop -MinimizeBox -MaximizeBox", "SmartZip - 正在准备")
            g.SetFont("s10")
            this.prepText := g.AddText(PopupStyle.TextOptions("w460"), text)
            this.prepGui := g
            PopupStyle.Apply(g)
            g.Show("AutoSize Center NoActivate")
            Sleep(50)
        }
        catch
        {
            this.prepGui := ""
            this.prepText := ""
        }
    }

    SetPrepStatus(text)
    {
        if !this.prepGui
            return
        try
        {
            this.prepText.Value := text
            Sleep(20)
        }
    }

    ClosePrepStatus()
    {
        if !this.prepGui
            return
        PopupStyle.Forget(this.prepGui)
        try this.prepGui.Destroy()
        this.prepGui := ""
        this.prepText := ""
    }

    ; 7zG 的进度/密码窗口真正可见后再收起准备状态，避免中间出现一段空白。
    ClosePrepWhen7zGVisible()
    {
        if !this.prepGui
            return
        hwnd := WinExist("ahk_exe 7zG.exe")
        if hwnd && DllCall("IsWindowVisible", "Ptr", hwnd)
            this.ClosePrepStatus()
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
        runStage := this.StageBegin(xa = "x" ? "实际解压" : "压缩", "group")
        if this.HasOwnProp("manualPasswordPending") && this.manualPasswordPending
        {
            this.DeleteProp("manualPasswordPending")
            this.BeginManualPasswordStages()
        }
        this.pid := ""
        this.cmdHide := false
        ; 静默模式没有地方处理 7zG 的弹窗/密码框，统一改用 7z.exe 控制台版，
        ; 避免 CLI/后台任务卡在 GUI 交互上。
        silent := this.SilentMode()
        use7z := is7z || silent
        if !use7z
            SetTimer(WinGetPID, 10)
        else if !this.guiShow
            this.cmdHide := true
        ;解压引擎直接写进 7zG 窗口标题，不再单独弹一个悬浮提示
        if !use7z
            SetTimer(EngineTitle, 10)
        if use7z
        {
            ; 静默模式自己启动 7z.exe 并立刻加入 job：即使刚启动就被外部强杀，
            ; 也不会留下控制台版 7z 子进程。
            pid := 0
            try
                Run(QuoteArg(this.7z) " " xa " " QuoteArg(path) " " args, , (hide || silent) ? "hide" : "", &pid)
            catch
                pid := 0
            if pid
            {
                this.AssignPidToKillJob(pid)
                h := this.OpenProcessForWait(pid)
                while ProcessExist(pid)
                {
                    WatchService.PumpNotify()
                    Sleep(30)
                }
                this.exitCode := h ? this.ProcessExitCode(h) : 0
                if h
                    DllCall("CloseHandle", "Ptr", h)
            }
            else
                this.exitCode := -1
        }
        else
        {
            jobTimer := ObjBindMethod(this, "AssignChildProcessesToKillJob")
            prepTimer := ObjBindMethod(this, "ClosePrepWhen7zGVisible")
            SetTimer(jobTimer, 100)
            SetTimer(prepTimer, 100)
            pid := 0
            try
                Run(QuoteArg(this.7zG) " " xa " " QuoteArg(path) " " args, , hide ? "hide" : "", &pid)
            catch
                pid := 0
            ; 记下 7zG 的 PID：密码框检测靠它，不再用 WMI 猜进程
            this.pid := pid
            if pid
            {
                this.AssignPidToKillJob(pid)
                h := this.OpenProcessForWait(pid)
                while ProcessExist(pid)
                {
                    WatchService.PumpNotify()
                    Sleep(30)
                }
                this.exitCode := h ? this.ProcessExitCode(h) : 0
                if h
                    DllCall("CloseHandle", "Ptr", h)
            }
            else
                this.exitCode := -1
            ; 7zG 一退出就结束“继续解压”的计时，后续清理不再算进解压耗时
            this.FinishManualPasswordStages()
            SetTimer(prepTimer, 0)
            SetTimer(jobTimer, 0)
            this.AssignChildProcessesToKillJob()
            SetTimer(EngineTitle, 0)
            this.ClosePrepStatus()
        }

        SetTimer(WinGetPID, 0)
        if !use7z
            WinGetPID()
        if log
            this.Loging('[' this.exitCode '] ' (xa = 'x' ? "解压" : "压缩") " <--> " path, linenum)
        this.StageEnd(runStage, this.exitCode = 0 ? "ok" : (this.wasCancelled ? "cancel" : "fail"), "退出码 " this.exitCode)

        WinGetPID()
        {
            ; 只认当前进程的直接子 7zG：不用 WMI + WinWait，避免 7zG 退出后每个计时器
            ; 空等 3 秒，把 RunWait 返回和任务总耗时拖长几十秒。
            static tries := 0
            pids := this.ChildProcessIds("7zG.exe")
            if !pids.Length
            {
                if ++tries > 300
                    SetTimer(WinGetPID, 0)
                return
            }
            tries := 0
            DetectHiddenWindows(1)
            this.pid := pids[1]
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

    ; 让解压子进程随 SmartZip 一起结束：Windows Job Object + KILL_ON_JOB_CLOSE。
    ; 正常失败、外部强杀 SmartZip、UI 取消都不会把 7z/7zG/UnRAR 留在系统里。
    EnsureKillJob()
    {
        static job := 0
        if job
            return job
        job := DllCall("CreateJobObjectW", "Ptr", 0, "Ptr", 0, "Ptr")
        if !job
            return 0
        ; JOBOBJECT_EXTENDED_LIMIT_INFORMATION：x64 144 字节 / x86 112 字节，
        ; LimitFlags 在偏移 16（PerProcessUserTimeLimit + PerJobUserTimeLimit 之后）。
        size := A_PtrSize = 8 ? 144 : 112
        info := Buffer(size, 0)
        NumPut("UInt", 0x2000, info, 16)   ; JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE
        if !DllCall("SetInformationJobObject", "Ptr", job, "Int", 9, "Ptr", info.Ptr, "UInt", size)
        {
            DllCall("CloseHandle", "Ptr", job)
            job := 0
        }
        return job
    }

    AssignPidToKillJob(pid)
    {
        if !pid
            return false
        job := this.EnsureKillJob()
        if !job
            return false
        ; PROCESS_TERMINATE(0x0001) | PROCESS_SET_QUOTA(0x0100)
        h := DllCall("OpenProcess", "UInt", 0x0001 | 0x0100, "Int", false, "UInt", pid, "Ptr")
        if !h
            return false
        ok := DllCall("AssignProcessToJobObject", "Ptr", job, "Ptr", h)
        DllCall("CloseHandle", "Ptr", h)
        return ok
    }

    OpenProcessForWait(pid)
    {
        if !pid
            return 0
        ; SYNCHRONIZE(0x00100000) | PROCESS_QUERY_LIMITED_INFORMATION(0x1000)
        return DllCall("OpenProcess", "UInt", 0x00100000 | 0x1000, "Int", false, "UInt", pid, "Ptr")
    }

    ProcessExitCode(h)
    {
        code := -1
        if h && DllCall("GetExitCodeProcess", "Ptr", h, "UIntP", &code)
            return code
        return -1
    }

    ; 只认当前 SmartZip 进程的直接子进程，避免把系统里其它 7z 进程拉进 job。
    AssignChildProcessesToKillJob()
    {
        ; 用 ToolHelp 直接枚子进程，不再走 WMI：WMI 偶尔会阻塞数秒，拖长任务结束时间。
        for name in ["7z.exe", "7zG.exe", "UnRAR.exe", "WinRAR.exe", "tar.exe"]
            for pid in this.ChildProcessIds(name)
                this.AssignPidToKillJob(pid)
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

    ; delSource 删除源文件：按完整路径逐个删除并检查结果；失败时记录清晰日志/失败项，
    ; 不静默吞掉，也不把残留源文件当成已完成。
    DeleteSourceAfterExtract(src, lineNum)
    {
        if !src
            return false
        displaySrc := WatchStripInProgressSuffix(src)
        if !FileExist(src)
            return true
        reason := ""
        try
            FileRecycle(src)
        catch as err
            reason := err.Message
        if FileExist(src)
        {
            if !reason
                reason := "未知错误"
            reason := "回收站操作失败（文件被占用、权限不足或回收站不可用）：" reason
            this.sourceDeleteFailures.Push({ file: displaySrc, reason: reason })
            this.AddStep("删除源文件失败: " displaySrc " / " reason)
            this.AddFailure(displaySrc, "解压完成但删除源文件失败：" reason)
            try WatchLog("删除源文件失败: " displaySrc " / " reason)
            return false
        }
        this.deletedSources.Push(displaySrc)
        this.Loging(displaySrc, lineNum, 1)
        ShellNotifyDeleted(src)
        try WatchLog("已删除源文件: " displaySrc)
        return true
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

    DisplayArchivePath(path)
    {
        alias := this.WatchAliasLookup(path)
        if alias != ""
            return alias
        if !this.HasProp("sourceAliasPath") || !this.sourceAliasPath
            return path
        if WatchIsInProgressPath(path)
            && StrLower(WatchStripInProgressSuffix(path)) = StrLower(this.sourceAliasPath)
            return this.sourceAliasPath
        return path
    }

    ; ===== 下载监视嵌套解压：当前层 .解压中 占用、原路径别名与链路/进度（item 318） =====
    ; 右键解压、CLI x 等普通解压的 watchNotifyItem 为 0，下面的标记/进度/别名逻辑完全不生效。
    WatchAliasRegister(originalPath, markedPath := "")
    {
        if !this.HasProp("watchAliasPaths") || !this.watchAliasPaths
            this.watchAliasPaths := Map()
        if !originalPath
            return
        original := WatchNormalizePath(originalPath)
        this.watchAliasPaths[WatchPathKey(original)] := original
        if markedPath
        {
            marked := WatchNormalizePath(markedPath)
            if marked && StrLower(marked) != StrLower(original)
                this.watchAliasPaths[WatchPathKey(marked)] := original
        }
    }

    WatchAliasLookup(path)
    {
        if !path || !this.HasProp("watchAliasPaths") || !this.watchAliasPaths
            return ""
        key := WatchPathKey(path)
        return this.watchAliasPaths.Has(key) ? this.watchAliasPaths[key] : ""
    }

    WatchPrepare(originalPath, markedPath := "")
    {
        if !this.watchNotifyItem
            return
        this.watchChainLayers := []
        this.watchChainStack := []
        this.watchActiveLayer := 0
        this.watchSourcePath := WatchNormalizePath(originalPath)
        SplitPath(this.watchSourcePath, &sourceName)
        if !sourceName
            sourceName := this.watchSourcePath
        this.watchChainLayers.Push(sourceName)
        this.watchChainStack.Push({ name: sourceName, layer: 1, path: this.watchSourcePath })
        if markedPath
        {
            marked := WatchNormalizePath(markedPath)
            if WatchIsInProgressPath(marked) && FileExist(marked)
                this.watchActiveLayer := { original: this.watchSourcePath, marked: marked }
        }
        WatchIgnoreNotifyPath(this.watchSourcePath)
        if this.watchActiveLayer
            WatchIgnoreNotifyPath(this.watchActiveLayer.marked)
        this.WatchChainPublish("extracting")
    }

    WatchChainPublish(phase)
    {
        if !this.watchNotifyItem
            return ""
        if !WatchShowChain()
        {
            WatchSetTrayProgress("")
            return ""
        }
        sourceName := this.watchChainLayers.Length ? this.watchChainLayers[1] : ""
        currentName := sourceName
        layer := 1
        if this.watchChainStack.Length
        {
            top := this.watchChainStack[this.watchChainStack.Length]
            currentName := top.name
            layer := top.layer
        }
        return WatchProgressPublish(phase, sourceName, currentName, layer, this.watchChainLayers)
    }

    WatchLayerEnter(path, depth, part)
    {
        if !this.watchNotifyItem || !path
            return 0
        original := WatchNormalizePath(path)
        SplitPath(original, &layerName)
        if !layerName
            layerName := original
        layer := { original: original, marked: "", name: layerName, layer: depth + 1 }
        this.watchChainLayers.Push(layerName)
        this.watchChainStack.Push({ name: layerName, layer: depth + 1, path: original })
        ; 只保留当前正在解压层的 .解压中：进入内层前先把外层等待中的占用后缀恢复原名。
        if this.watchActiveLayer
            this.WatchLayerRestoreActive()
        ; 分卷成员不改名（改名会破坏 7-Zip 的分卷序号识别）；只在单卷时标记。
        if part = -1 && FileExist(original) && !DirExist(original)
        {
            marked := original WatchInProgressSuffix()
            if !FileExist(marked) && !DirExist(marked)
            {
                try FileMove(original, marked, 0)
                catch as err
                    WatchLog("嵌套源文件改名 .解压中 失败: " original " / " err.Message)
                if FileExist(marked) && !FileExist(original)
                {
                    this.WatchAliasRegister(original, marked)
                    WatchIgnoreNotifyPath(original)
                    WatchIgnoreNotifyPath(marked)
                    ShellNotifyRenamed(original, marked)
                    WatchLog("嵌套层改名 .解压中: " original " -> " marked)
                    layer.marked := marked
                    this.watchActiveLayer := { original: original, marked: marked }
                }
            }
            else
                WatchLog("跳过嵌套 .解压中 改名（目标已存在）: " marked)
        }
        this.WatchChainPublish("extracting")
        if WatchShowChain()
            WatchLog("下载监视嵌套进度: " WatchProgressText(WatchProgressInfo()))
        return layer
    }

    WatchLayerRestore(active)
    {
        if !active || !active.marked
            return ""
        marked := active.marked
        original := active.original
        if !FileExist(marked) || DirExist(marked)
            return ""
        target := original
        if FileExist(target) || DirExist(target)
        {
            target := WatchUniqueRecoverPath(original)
            WatchLog("恢复 .解压中 文件名时原名已存在，已另存为: " marked " -> " target)
        }
        try FileMove(marked, target, 0)
        catch as err
        {
            WatchLog("恢复 .解压中 文件名失败: " marked " -> " target " / " err.Message)
            return ""
        }
        if !FileExist(target)
            return ""
        ; 中间层恢复原名后若需要 delSource 删除源文件，删除队列里的占用路径同步改成恢复后的原名。
        if this.HasProp("pendingDeleteSources") && this.pendingDeleteSources
            for index, queued in this.pendingDeleteSources
                if StrLower(WatchNormalizePath(queued)) = StrLower(marked)
                    this.pendingDeleteSources[index] := target
        WatchLog("恢复 .解压中 文件名: " marked " -> " target)
        ShellNotifyRenamed(marked, target)
        return target
    }

    WatchLayerRestoreActive()
    {
        if !this.watchActiveLayer
            return ""
        active := this.watchActiveLayer
        this.watchActiveLayer := 0
        return this.WatchLayerRestore(active)
    }

    WatchLayerLeave(layer)
    {
        if !this.watchNotifyItem
            return ""
        restored := ""
        if layer && layer.original
            restored := layer.original
        if layer && layer.marked && this.watchActiveLayer && this.watchActiveLayer.marked = layer.marked
        {
            restored := this.WatchLayerRestore(this.watchActiveLayer)
            this.watchActiveLayer := 0
            if !restored
                restored := layer.original
        }
        if this.watchChainStack.Length > 1
            this.watchChainStack.Pop()
        this.WatchChainPublish(this.watchChainStack.Length > 1 ? "extracting" : "finishing")
        return restored
    }

    ; 嵌套中间层解压成功后按既有规则删除（7-Zip 主路径/手动密码/回退引擎共用）。
    ; 若该层当前带着下载监视的 .解压中 占用后缀，先恢复原名再删除，避免残留 .解压中
    ; 或被回收站记录成带后缀的中间文件。
    WatchRecycleNestedSource(path, lineNum := 0)
    {
        target := path
        if this.watchNotifyItem && this.watchActiveLayer && this.watchActiveLayer.marked
            && StrLower(WatchNormalizePath(this.watchActiveLayer.marked)) = StrLower(WatchNormalizePath(path))
        {
            restored := this.WatchLayerRestoreActive()
            if restored
                target := restored
        }
        this.RecycleItem(target, lineNum, true)
    }

    WatchCleanup()
    {
        if !this.watchNotifyItem
            return
        if this.watchActiveLayer
            this.WatchLayerRestoreActive()
        WatchProgressEnd()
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
            args .= " " QuoteArg("-x!*." pattern)
        for pattern in excludeName
            args .= " " QuoteArg("-x!*" pattern "*")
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

    ;启动进程并丢弃输出，用于只需要退出码的探测（不经过 cmd.exe）。
    RunQuiet(cmdLine)
    {
        this.RunCmd(cmdLine, "CP0", (*) => "")
        return this.cmdExitCode
    }

    ;https://www.autohotkey.com/boards/viewtopic.php?t=93944
    RunCmd(CmdLine, Codepage := "CP0", fn := "") {
        this.cmdExitCode := -1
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

        if this.CMDPID
            this.AssignPidToKillJob(this.CMDPID)

        pumpTick := A_TickCount
        While (this.CMDPID + DllCall("Sleep", "Int", 0)) && DllCall("PeekNamedPipe", "Ptr", hPipeR, "Ptr", 0, "Int", 0, "Ptr", 0, "Ptr", 0, "Ptr", 0)
        {
            ; 监视进程在阻塞命令（列目录/预检/探针）期间也持续排空目录变更通知，避免事件丢失。
            if (A_TickCount - pumpTick) >= 20
            {
                pumpTick := A_TickCount
                WatchService.PumpNotify()
            }
            While this.CMDPID && !File.AtEOF
                Line := File.ReadLine(), sOutput .= fn ? Fn.Call(LineNum++ , Line) : this.CheckCMD(LineNum++ , Line)
        }

        this.CMDPID := 0
        hProcess := NumGet(PI, 0, "Ptr")
        hThread := NumGet(PI, A_PtrSize, "Ptr")

        if hProcess
        {
            code := 0
            DllCall("GetExitCodeProcess", "Ptr", hProcess, "UIntP", &code, "Int")
            this.cmdExitCode := code
        }
        DllCall("CloseHandle", "Ptr", hProcess)
        DllCall("CloseHandle", "Ptr", hThread)
        DllCall("CloseHandle", "Ptr", hPipeR)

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
    NewGuid()
    {
        guid := Buffer(16)
        if DllCall("ole32\CoCreateGuid", "Ptr", guid, "Int")
            throw Error("无法生成任务编号")
        id := Buffer(78)
        DllCall("ole32\StringFromGUID2", "Ptr", guid, "Ptr", id, "Int", 39)
        return SubStr(StrGet(id, "UTF-16"), 2, 36)
    }

    ; 时间轴起点：优先用右键/MSIX 交过来的 QPC；只接受本次启动内 2 分钟内的起点
    TaskSubmitted()
    {
        if this.handoffStart
        {
            now := this.ClockNow()
            if this.handoffStart <= now && this.ClockMs(now - this.handoffStart) < 120000
                return this.handoffStart
        }
        return this.ClockNow()
    }

    NewTask(action, sources, result)
    {
        pid := DllCall("GetCurrentProcessId", "UInt")
        DllCall("GetSystemTimePreciseAsFileTime", "Int64*", &order := 0)
        submitted := this.TaskSubmitted()
        id := this.NewGuid()
        return { id: id, owner: pid, token: this.TaskProcessToken(pid),
            time: FormatTime(A_Now, "yyyy-MM-dd HH:mm:ss"), file: sources[1], action: action, controllable: this.queuedTaskId != "",
            codePage: SubStr(this.codePage, 7), options: this.commandOptions.args, sources: sources, outputs: [], result: result,
            order: order, files: 0, size: 0, steps: [], passwordUsed: false, password: "", passwordMode: "",
            submitted: submitted, start: submitted, started: 0, finished: 0, totalMs: 0, stages: [],
            batch: this.batchId, timing: true, pauseNote: false, endUnknown: false }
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

    ; 暂停标记由设置窗口写入，任务进程收尾时读取后删除；只用于提示“耗时含暂停”
    PauseMarkerPath(id) => A_ScriptDir "\SmartZip.task." id ".paused"

    ; ===== 阶段计时（QueryPerformanceCounter 单调时钟）=====
    ClockFreq()
    {
        static freq := 0
        if !freq
            DllCall("QueryPerformanceFrequency", "Int64*", &freq := 0)
        return freq
    }

    ClockNow()
    {
        DllCall("QueryPerformanceCounter", "Int64*", &now := 0)
        return now
    }

    ClockMs(ticks)
    {
        freq := this.ClockFreq()
        return freq ? Round(ticks * 1000 / freq) : 0
    }

    TaskElapsed(entry := "")
    {
        if !IsObject(entry)
            entry := this.currentLog
        if !entry || !entry.HasProp("start") || !entry.start
            return 0
        now := this.ClockNow()
        return now > entry.start ? this.ClockMs(now - entry.start) : 0
    }

    StageBegin(name, kind := "normal", startTicks := 0)
    {
        if !this.currentLog || !this.HasOwnProp("timeline")
            return 0
        stage := { id: ++this.stageSeq, parent: this.stageStack.Length ? this.stageStack[this.stageStack.Length].id : 0,
            name: name, kind: kind, start: startTicks ? startTicks : this.ClockNow(), end: 0, status: "run", detail: "" }
        this.timeline.Push(stage)
        this.stageStack.Push(stage)
        this.SaveTaskProgress()
        return stage.id
    }

    StageEnd(id, status := "ok", detail := "")
    {
        if !id || !this.HasOwnProp("timeline")
            return
        stage := 0
        for item in this.timeline
            if item.id = id
            {
                stage := item
                break
            }
        if !stage || stage.end
            return
        stage.end := this.ClockNow()
        if stage.end < stage.start
            stage.end := stage.start
        stage.status := status
        stage.detail := StrReplace(StrReplace(detail, "`r", " "), "`n", " ")
        while this.stageStack.Length
        {
            last := this.stageStack.Pop()
            if last.id = id
                break
        }
        this.SaveTaskProgress()
    }

    ; 失败/取消时优先用真实结束状态，别把半途中断标成成功
    StageResultStatus(ok := true)
    {
        if this.wasCancelled || this.copyWasCancelled
            return "cancel"
        if !ok || this.failReason || this.failures.Length || this.copyFailed
            return "fail"
        return "ok"
    }

    ; 运行中的任务：阶段开始/结束就刷新 live 文件，任务列表每秒轮询能看到实时进度
    SaveTaskProgress()
    {
        entry := this.currentLog
        if !entry || (this.HasOwnProp("taskFinishing") && this.taskFinishing)
            return
        try this.WriteLiveTask(entry)
    }

    StageOffsetMs(entry, ticks)
    {
        if !ticks || !entry.HasProp("start") || !entry.start || ticks <= entry.start
            return 0
        return this.ClockMs(ticks - entry.start)
    }

    ; 手动密码框：7zG 弹出密码框时暂停“解压”计时，改记“等待输入密码”
    ; 7zG 的密码框是独立顶层窗口；用“有密码输入框”来识别，不依赖界面语言
    PasswordPromptWindow(pid)
    {
        if !pid
            return 0
        for hwnd in WinGetList("ahk_pid " pid)
        {
            if WinGetClass(hwnd) != "#32770"
                continue
            try
            {
                ControlGetHwnd("Edit1", hwnd)
                return hwnd
            }
        }
        return 0
    }

    ; 用 ToolHelp 快照按父进程找本次任务的 7zG：比 WMI 便宜，也不受 WMI 偶发阻塞影响
    ChildProcessIds(name)
    {
        me := DllCall("GetCurrentProcessId", "UInt")
        result := []
        ; PROCESSENTRY32W 的字段偏移随位数变化
        size := A_PtrSize = 8 ? 568 : 556
        parentOffset := A_PtrSize = 8 ? 32 : 24
        exeOffset := A_PtrSize = 8 ? 44 : 36
        snapshot := DllCall("CreateToolhelp32Snapshot", "UInt", 0x2, "UInt", 0, "Ptr")
        if snapshot = -1
            return result
        entry := Buffer(size, 0)
        NumPut("UInt", size, entry, 0)
        try
        {
            if DllCall("Process32FirstW", "Ptr", snapshot, "Ptr", entry)
            {
                loop
                {
                    pid := NumGet(entry, 8, "UInt")
                    parent := NumGet(entry, parentOffset, "UInt")
                    exe := StrGet(entry.Ptr + exeOffset, 260, "UTF-16")
                    if parent = me && StrLower(exe) = StrLower(name)
                        result.Push(pid)
                    if !DllCall("Process32NextW", "Ptr", snapshot, "Ptr", entry)
                        break
                }
            }
        }
        finally
            DllCall("CloseHandle", "Ptr", snapshot)
        return result
    }

    ; RunWait 期间 this.pid 未必已有值；按父进程找到本次任务的 7zG，找到后缓存
    Manual7zGPid()
    {
        if this.pid && ProcessExist(this.pid)
            return this.pid
        if this.HasOwnProp("manualGpid") && this.manualGpid
        {
            if ProcessExist(this.manualGpid)
                return this.manualGpid
            this.DeleteProp("manualGpid")
        }
        if this.HasOwnProp("manualGpidTick") && A_TickCount - this.manualGpidTick < 200
            return 0
        this.manualGpidTick := A_TickCount
        for pid in this.ChildProcessIds("7zG.exe")
        {
            this.manualGpid := pid
            return pid
        }
        return 0
    }

    BeginManualPasswordStages()
    {
        this.manualTask := true
        this.manualRunStage := this.StageBegin("启动 7-Zip")
        this.manualWaitStage := 0
    }

    TrackManualPasswordStage(prompt)
    {
        if !this.HasOwnProp("manualTask") || !this.manualTask
            return
        if prompt
        {
            if this.manualRunStage
            {
                this.StageEnd(this.manualRunStage, "ok", "弹出密码框，暂停解压计时")
                this.manualRunStage := 0
            }
            if !this.manualWaitStage
                this.manualWaitStage := this.StageBegin("等待输入密码", "wait")
        }
        else if this.manualWaitStage
        {
            this.StageEnd(this.manualWaitStage, "ok", "密码已提交")
            this.manualWaitStage := 0
            this.manualRunStage := this.StageBegin("继续解压")
        }
    }

    FinishManualPasswordStages()
    {
        if !this.HasOwnProp("manualTask") || !this.manualTask
            return
        status := this.exitCode = 255 || this.wasCancelled ? "cancel" : (this.exitCode = 0 ? "ok" : "fail")
        if this.manualWaitStage
            this.StageEnd(this.manualWaitStage, status)
        if this.manualRunStage
            this.StageEnd(this.manualRunStage, status, "退出码 " this.exitCode)
        this.manualWaitStage := 0
        this.manualRunStage := 0
        this.DeleteProp("manualTask")
        if this.HasOwnProp("manualGpid")
            this.DeleteProp("manualGpid")
    }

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
        ; 只有排队子进程才带批次；重试历史任务不从旧批次继承
        if queuedId && entry.HasProp("batch") && entry.batch
            args := "--sz-batch=" entry.batch " " args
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
        this.timeline := []
        this.stageStack := []
        this.stageSeq := 0
        this.taskFinishing := false
        entry.stages := this.timeline
        this.currentLog := entry
        try this.WithTaskLogLock(() => this.ClaimTask(entry))
        now := this.ClockNow()
        entry.started := now
        if entry.HasProp("queueStart") && entry.queueStart && now > entry.queueStart
        {
            stage := this.StageBegin("排队等待（不计入解压步骤）", "queue", entry.queueStart)
            this.StageEnd(stage, "ok")
        }
        else if this.handoffStart && entry.start = this.handoffStart && now > entry.start
        {
            ; 右键/MSIX 交接：从收到启动命令到脚本接手；点击到首次打点之前的时间未计入
            stage := this.StageBegin("启动与交接", "meta", entry.start)
            this.StageEnd(stage, "ok", "收到启动命令后开始计时；点击到首次打点之前未计入")
        }
        this.SaveTaskProgress()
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
            {
                entry.id := previous.id, entry.time := previous.time
                ; 父进程排队时刻的单调时钟起点（同批次任务共用），用于显示队列等待
                if previous.HasProp("start") && previous.start
                {
                    entry.start := previous.start
                    entry.submitted := previous.start
                    entry.queueStart := previous.start
                }
                if previous.HasProp("batch") && previous.batch
                    entry.batch := previous.batch
            }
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
        ; 使用过密码的任务结果同样不写明文预览缓存。
        if entry.HasProp("passwordUsed") && entry.passwordUsed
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
        if !this.vaultProtected
        {
            ; 未开启密码库保护：任务记录直接保存明文，任务详情直接显示且不出现「显示密码」按钮。
            if !InStr(password, "`r") && !InStr(password, "`n")
                entry.password := password
            return
        }
        if !this.vaultCredential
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
        if entry.passwordMode
        {
            block := "[passwordVault]" Chr(13) Chr(10) "version=1" Chr(13) Chr(10) "mode=" entry.passwordMode Chr(13) Chr(10) "data1=" entry.password Chr(13) Chr(10)
            vault := PasswordVault.Parse(block)
            credential := PasswordVault.Unlock(vault, masterPassword)
            return PasswordVault.Open(vault, credential)
        }
        ; 未开保护时任务记录保存的是明文；若之后开启了保护，仍需验证当前密码库解锁密码。
        if this.IsVaultProtectedNow()
        {
            vault := PasswordVault.Read()
            if !vault
                throw Error("请先解锁密码库。")
            PasswordVault.Unlock(vault, masterPassword)
        }
        return entry.password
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

        ; 任务总耗时 = 时间轴首尾差（含交接/排队，不是各阶段相加）
        this.taskFinishing := true
        entry.finished := this.ClockNow()
        entry.endUnknown := false
        entry.totalMs := Max(0, this.ClockMs(entry.finished - entry.start))
        marker := this.PauseMarkerPath(entry.id)
        if FileExist(marker)
        {
            entry.pauseNote := true
            try FileDelete(marker)
        }
        ; 强杀、异常退出等路径下仍打开的阶段：用真实结束时间收尾，不虚构成功
        finalStatus := this.StageResultStatus(entry.result = "成功" || entry.result = "部分成功" || entry.result = "跳过")
        while this.stageStack.Length
        {
            stage := this.stageStack.Pop()
            if !stage.end
            {
                stage.end := entry.finished
                if stage.end < stage.start
                    stage.end := stage.start
                stage.status := finalStatus
                if !stage.detail
                    stage.detail := "任务结束时收尾"
            }
        }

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
        try FileDelete(this.PauseMarkerPath(entry.id))
    }

    RecoverTask(id, expectedOwner)
    {
        entry := this.ReadLiveTask(this.TaskPath(id))
        if entry && entry.owner = expectedOwner && entry.result = "排队中"
        {
            entry.result := "已中断"
            entry.endUnknown := true
            entry.finished := 0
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
                try FileDelete(this.PauseMarkerPath(entry.id))
            }
            else if owners[entry.owner] != entry.token
            {
                entry.result := "已中断"
                entry.endUnknown := true
                entry.finished := 0
                ; 终止时间未知：总耗时只保留到最后一次写盘时记录到的事件位置（下界），
                ; 不把轮询发现进程退出的时刻当成精确终点。
                last := entry.HasProp("totalMs") ? entry.totalMs : 0
                for stage in entry.stages
                    if stage.HasProp("startMs")
                        last := Max(last, stage.startMs + stage.durMs)
                entry.totalMs := last
                entry.steps.Push("任务进程已退出。")
                if FileExist(this.PauseMarkerPath(entry.id))
                    entry.pauseNote := true
                ; 进程被强杀时阶段来不及正常收尾：标成已取消并保留最后一次记录到的耗时
                for stage in entry.stages
                    if stage.status = "run"
                        stage.status := "cancel"
                this.StoreTask(entry)
                history.Push(entry)
            }
            else
            {
                this.liveOwners[entry.owner] := entry.token
                entry.live := true
                ; 运行中的任务不用等下一次写盘：按 QPC 当前时间实时推算总耗时和进行中阶段
                liveMs := this.TaskElapsed(entry)
                if liveMs > 0
                {
                    entry.totalMs := liveMs
                    for stage in entry.stages
                        if stage.status = "run"
                            stage.durMs := Max(0, liveMs - stage.startMs)
                }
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
        ; 运行中的任务每秒都刷新一次，前端据此用 QPC 当前时间推算进行中阶段
        if !changed && this.liveOwners.Count
            changed := true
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
            case "t": return "检查压缩包"
            default: return "日志"
        }
    }

    CanRetryTask(entry)
    {
        return entry.sources.Length && (entry.result = "失败" || entry.result = "部分成功"
            || entry.result = "已取消" || entry.result = "已中断")
    }

    CanControlTask(entry)
    {
        return entry.HasProp("live") && entry.live && entry.result != "排队中" && entry.HasProp("controllable") && entry.controllable
    }

    TaskProcessList()
    {
        list := []
        try
        {
            for proc in ComObjGet("winmgmts:").ExecQuery("Select ProcessId,ParentProcessId,CommandLine from Win32_Process")
                list.Push({ pid: proc.ProcessId, parent: proc.ParentProcessId, cmd: proc.CommandLine })
        }
        return list
    }

    TaskProcessIds(id)
    {
        pids := []
        if !id
            return pids
        for proc in this.TaskProcessList()
            if proc.cmd && InStr(proc.cmd, "--sz-task=" id)
                pids.Push(proc.pid)
        return pids
    }

    TaskTreeIds(pids)
    {
        all := Map()
        for pid in pids
            all[pid] := true
        if !all.Count
            return []
        procs := this.TaskProcessList()
        changed := true
        while changed
        {
            changed := false
            for proc in procs
                if all.Has(proc.parent) && !all.Has(proc.pid)
                {
                    all[proc.pid] := true
                    changed := true
                }
        }
        result := []
        for pid, _ in all
            result.Push(pid)
        return result
    }

    SuspendTaskTree(pids, suspend)
    {
        for pid in pids
        {
            handle := DllCall("OpenProcess", "UInt", 0x0800, "Int", false, "UInt", pid, "Ptr")
            if !handle
                continue
            try DllCall("ntdll\Nt" (suspend ? "Suspend" : "Resume") "Process", "Ptr", handle)
            DllCall("CloseHandle", "Ptr", handle)
        }
    }

    PauseTask(entry)
    {
        pids := this.TaskProcessIds(entry.id)
        if !pids.Length
        {
            try this.settingsPanel.Send("status", "任务进程已结束。")
            return
        }
        this.SuspendTaskTree(this.TaskTreeIds(pids), true)
        this.pausedTasks[entry.id] := true
        ; 暂停期间没有精确的起止事件，只做标记，收尾时提示“耗时含暂停”
        try FileAppend("1", this.PauseMarkerPath(entry.id), "UTF-8")
        try this.settingsPanel.Send("status", "已暂停任务；点「继续」恢复。")
        try this.settingsPanel.RenderLog()
    }

    ResumeTask(entry)
    {
        pids := this.TaskProcessIds(entry.id)
        this.SuspendTaskTree(this.TaskTreeIds(pids), false)
        this.pausedTasks.Delete(entry.id)
        try this.settingsPanel.Send("status", "已继续任务。")
        try this.settingsPanel.RenderLog()
    }

    CancelTask(entry)
    {
        pids := this.TaskProcessIds(entry.id)
        if !pids.Length
        {
            try this.settingsPanel.Send("status", "任务进程已结束，无需取消。")
            return
        }
        for pid in this.TaskTreeIds(pids)
            try RunWait('taskkill /T /F /PID ' pid, , "Hide")
        this.pausedTasks.Delete(entry.id)
        try this.settingsPanel.Send("status", "已取消任务，已写入的文件会保留。")
    }

    IsTaskPath(path) => path ~= 'i)^(?:[a-z]:\\|\\\\)[^"`r`n]*$'

    ; 设置窗口瀑布图数据：统一成活记录 id/parent/name/startMs/durMs/status/kind
    TaskTimeline(entry)
    {
        stages := []
        if entry.HasProp("stages") && entry.stages.Length
        {
            for stage in entry.stages
            {
                if stage.HasProp("startMs")
                    stages.Push(stage)
                else
                    stages.Push({ id: stage.id, parent: stage.parent, name: stage.name,
                        startMs: this.StageOffsetMs(entry, stage.start),
                        durMs: Max(0, this.ClockMs((stage.end ? stage.end : this.ClockNow()) - stage.start)),
                        status: stage.status, kind: stage.kind })
            }
        }
        ; 旧任务没有结构化阶段：不回放/解析旧文本，由界面提示“无分步计时数据”
        return stages
    }

    ; 只有本版写入“计时: 1”的任务才算有分步计时。旧日志里的 阶段/总耗时 文本
    ; 属于旧结构，不再解析成新时间轴，界面按“旧任务”显示原文和提示。
    EntryHasTiming(entry)
    {
        return entry.HasProp("timing") && entry.timing
    }

    EntryTimingStatus(entry)
    {
        switch entry.result
        {
            case "成功", "部分成功", "跳过": return "ok"
            case "失败": return "fail"
            case "已取消", "已中断": return "cancel"
            default: return "run"
        }
    }

    TaskTimelineTotal(entry)
    {
        total := entry.HasProp("totalMs") ? entry.totalMs : 0
        ; 强杀/异常退出：终止时间未知，总耗时只能给到下界——取已记录事件的最大结束位置，
        ; 不把轮询发现进程退出的时刻当成精确终点。
        if entry.HasProp("endUnknown") && entry.endUnknown
        {
            last := 0
            if entry.HasProp("stages")
                for stage in entry.stages
                    if stage.HasProp("startMs")
                        last := Max(last, stage.startMs + stage.durMs)
            return Max(total, last)
        }
        if total
            return total
        return (entry.result = "进行中" || entry.result = "排队中") ? this.TaskElapsed(entry) : 0
    }

    ; 实时读取当前密码库保护状态，供任务详情/日志/显示密码统一判断。
    IsVaultProtectedNow()
    {
        try
        {
            if PasswordVault.IsExternal()
                return false
            return PasswordVault.HasSection(ReadTextFileAuto(ini.path))
        }
        catch
            return false
    }

    FormatLogDetail(entry)
    {
        s := "时间: " entry.time "`n操作: " this.TaskAction(entry) "`n状态: " (entry.result ? entry.result : "成功")
        if entry.HasProp("totalMs") && entry.totalMs
            s .= "`n总耗时: " this.FormatDuration(entry.totalMs)
        if !this.EntryHasTiming(entry)
            s .= "`n无分步计时数据（旧任务）"
        else
        {
            s .= "`n计时起点: 收到启动命令后开始（点击到首次打点之前未计入；MSIX 入口时间不纳入）"
            if entry.HasProp("batch") && entry.batch
                s .= "`n批次: " entry.batch
            if entry.HasProp("pauseNote") && entry.pauseNote
                s .= "`n计时说明: 暂停期间未单独剔除，阶段耗时含暂停"
            if entry.HasProp("endUnknown") && entry.endUnknown
                s .= "`n结束时间未知: 进程被强制结束，阶段的结束时间只到最后一次记录到的事件"
        }
        if this.IsVaultProtectedNow()
        {
            if (entry.password || entry.passwordUsed)
                s .= "`n密码: ***"
        }
        else if entry.password
        {
            ; 未开保护且不是旧版加密记录时直接显示明文。
            s .= "`n密码: " (entry.passwordMode ? "***" : entry.password)
        }
        else if entry.passwordUsed
            s .= "`n密码: ***"
        for option in entry.options
            if !(option ~= "i)^--password=")
                s .= "`n参数: " option
        for path in entry.sources.Length ? entry.sources : [entry.file]
            s .= "`n输入: " path
        for path in entry.outputs
            s .= "`n产物: " path
        if entry.files
            s .= "`n输出: " entry.files " 个文件 / " this.FormatSize(entry.size) "（" entry.size " 字节）"
        if entry.HasProp("stages") && entry.stages.Length
        {
            s .= "`n`n耗时分解（共 " entry.stages.Length " 项" (entry.HasProp("totalMs") && entry.totalMs ? "，任务总耗时 " this.FormatDuration(entry.totalMs) : "") "）"
            depths := Map()
            for stage in entry.stages
                depths[stage.id] := (stage.parent && depths.Has(stage.parent)) ? depths[stage.parent] + 1 : 0
            for stage in entry.stages
            {
                depth := depths.Has(stage.id) ? depths[stage.id] : 0
                pad := ""
                loop depth
                    pad .= "    "
                if stage.HasProp("durMs")
                    measure := stage.status = "unknown" ? "未测量" : this.FormatDuration(stage.durMs)
                else
                {
                    endTicks := stage.end ? stage.end : this.ClockNow()
                    measure := this.FormatDuration(Max(0, this.ClockMs(endTicks - stage.start)))
                }
                s .= "`n" pad "- " stage.name " · " measure " · " this.StageStatusText(stage)
            }
        }
        if entry.steps.Length
        {
            SplitPath(entry.file, , &baseDir)
            steps := this.FormatTaskSteps(entry, baseDir)
            s .= "`n`n处理步骤（" steps.Length " 项）"
            for i, step in steps
                s .= "`n" i ". " StrReplace(step, "`n", "`n    ")
        }
        return s
    }

    ; 把底层日志行换成用户能看懂的说明，并合并重复的移动/删除记录。
    FormatTaskSteps(entry, baseDir)
    {
        steps := [], prevMove := "", prevDeleted := "", prevRename := ""
        for raw in entry.steps
        {
            value := this.ShortenStep(StrReplace(raw, "`r`n", "`n"), baseDir)
            value := RegExReplace(value, "^\d\d:\d\d(?::\d\d)? ", "")
            moveTarget := prevMove, deletedCopy := prevDeleted, renameTarget := prevRename
            prevMove := "", prevDeleted := "", prevRename := ""
            if RegExMatch(value, "^\[(-?\d+)\] (解压|压缩) <--> (.+)$", &m)
                steps.Push((m[1] = "0") ? (m[2] "完成: " m[3]) : (m[2] "未成功（返回值 " m[1] "）: " m[3]))
            else if RegExMatch(value, "^7-Zip 探测: (.+)$", &m)
                steps.Push("检查压缩包: " m[1])
            else if RegExMatch(value, "^输出: (\d+) 个文件 / (\d+) 字节$", &m)
                steps.Push("解压出 " m[1] " 个文件（" this.FormatSize(m[2]) "）")
            else if RegExMatch(value, "^嵌套: (.+)$", &m)
                steps.Push("开始解压里面的压缩包: " m[1])
            else if RegExMatch(value, "^解压嵌套 <--> (.+)$", &m)
                steps.Push("里面的压缩包解压完成: " m[1])
            else if RegExMatch(value, "^可能是分卷包\s*<--> (.+)$", &m)
                steps.Push("可能是分卷包: " m[1])
            else if RegExMatch(value, "^打开 <--> (.+)$", &m)
                steps.Push("打开: " m[1])
            else if RegExMatch(value, "^(.+) <--> (.+)$", &m)
            {
                if (renameTarget && m[2] = renameTarget)
                    continue
                prevMove := m[2]
                steps.Push("移动: " m[1] " → " m[2])
            }
            else if RegExMatch(value, "^移动: (.+)$", &m)
            {
                if (moveTarget && m[1] = moveTarget)
                    continue
                steps.Push(value)
            }
            else if RegExMatch(value, "^复制后删除: (.+)$", &m)
            {
                prevDeleted := m[1]
                steps.Push("删除本地副本: " m[1])
            }
            else if RegExMatch(value, "^renameExt: (.+?) -> (.+)$", &m)
            {
                prevRename := m[2]
                steps.Push("按规则改名: " m[1] " → " m[2])
            }
            else if RegExMatch(value, "^删除: (.+)（匹配 deleteExp）$", &m)
                steps.Push("删除: " m[1] "（命中排除规则）")
            else if this.IsShortenedPath(value)
            {
                if (deletedCopy && value = deletedCopy)
                    continue
                if (value = "<tmp>")
                    steps.Push("清理临时目录")
                else if (InStr(value, "<tmp>\") = 1)
                    steps.Push("清理: " value)
                else
                    steps.Push("删除: " value)
            }
            else
                steps.Push(value)
        }
        for i, step in steps
        {
            step := StrReplace(step, "<tmp>", "临时目录")
            steps[i] := StrReplace(step, "…\", "压缩包所在目录\")
        }
        return steps
    }

    IsShortenedPath(value)
    {
        return value ~= "i)^(?:<tmp>|…\\|[a-z]:\\|\\\\)[^\r\n]*$"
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

    FormatDuration(ms)
    {
        if ms < 0
            ms := 0
        if ms < 1000
            return ms " 毫秒"
        seconds := ms / 1000
        if seconds < 60
            return Format("{:.2f}", seconds) " 秒"
        minutes := Floor(seconds / 60)
        return minutes " 分 " Format("{:.1f}", seconds - minutes * 60) " 秒"
    }

    StageStatusText(stage)
    {
        if stage.HasProp("kind") && stage.kind = "queue"
            return stage.status = "run" ? "排队中" : "排队等待"
        switch stage.status
        {
            case "ok": return "成功"
            case "fail": return "失败"
            case "cancel": return "已取消"
            case "run": return stage.kind = "wait" ? "等待输入" : "进行中"
            default: return "未测量"
        }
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
            if entry.HasProp("timing") && entry.timing
                text .= "  计时: 1`n"
            if entry.HasProp("batch") && entry.batch
                text .= "  批次: " entry.batch "`n"
            submitted := entry.HasProp("submitted") ? entry.submitted : 0
            started := entry.HasProp("started") ? entry.started : 0
            finished := entry.HasProp("finished") ? entry.finished : 0
            if submitted
                text .= "  提交: " submitted "`n"
            if started
                text .= "  开始: " started "`n"
            if finished
                text .= "  结束: " finished "`n"
            totalMs := entry.HasProp("totalMs") ? entry.totalMs : 0
            if !totalMs && (entry.result = "进行中" || entry.result = "排队中")
                totalMs := this.TaskElapsed(entry)
            if totalMs
                text .= "  总耗时: " totalMs "`n"
            if entry.HasProp("pauseNote") && entry.pauseNote
                text .= "  暂停未剔除: 1`n"
            if entry.HasProp("endUnknown") && entry.endUnknown
                text .= "  终止未知: 1`n"
            if entry.HasProp("stages") && entry.stages.Length
                for stage in entry.stages
                {
                    ; 解析出来的记录是 startMs/durMs；本进程内的阶段记录是 QPC 的 start/end
                    if stage.HasProp("startMs")
                    {
                        startMs := stage.startMs
                        durMs := stage.durMs
                    }
                    else
                    {
                        startMs := this.StageOffsetMs(entry, stage.start)
                        endTicks := stage.end ? stage.end : this.ClockNow()
                        durMs := Max(0, this.ClockMs(endTicks - stage.start))
                    }
                    text .= "  阶段: " stage.id " " stage.parent " " startMs " " durMs " "
                        . stage.status " " stage.kind " " StrReplace(StrReplace(stage.name, "`r", " "), "`n", " ") "`n"
                }
            if entry.result = "进行中" || entry.result = "排队中"
                text .= "  进程: " entry.owner " " entry.token "`n  顺序: " entry.order "`n"
            if entry.controllable
                text .= "  可控: 1`n"
            if entry.codePage
                text .= "  代码页: " entry.codePage "`n"
            if entry.passwordUsed
                text .= "  密码使用: 1`n"
            if entry.password
                text .= "  密码: " entry.password "`n"
            if entry.passwordMode
                text .= "  密码模式: " entry.passwordMode "`n"
            for option in entry.options
                if !(option ~= "i)^--password=")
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
            controllable: false, start: 0, totalMs: 0, stages: [],
            submitted: 0, started: 0, finished: 0, batch: "", timing: false, pauseNote: false, endUnknown: false,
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
                else if RegExMatch(line, "^  任务: ([0-9A-Fa-f-]{36}) ([xaot]|copy)$", &field)
                    entry.key := entry.id := field[1], entry.action := field[2]
                else if entry.id && RegExMatch(line, "^  进程: (\d+) (\d+)$", &field)
                    entry.owner := Integer(field[1]), entry.token := Integer(field[2])
                else if entry.id && RegExMatch(line, "^  顺序: (\d+)$", &field)
                    entry.order := Integer(field[1])
                else if entry.id && RegExMatch(line, "^  可控: 1$")
                    entry.controllable := true
                else if entry.id && RegExMatch(line, "^  代码页: (\d+)$", &field)
                    entry.codePage := field[1]
                else if entry.id && RegExMatch(line, "^  计时: 1$")
                    entry.timing := true
                else if entry.id && RegExMatch(line, "^  批次: ([0-9A-Fa-f-]{36})$", &field)
                    entry.batch := field[1]
                else if entry.id && RegExMatch(line, "^  提交: (\d+)$", &field)
                    entry.submitted := Integer(field[1])
                else if entry.id && RegExMatch(line, "^  开始: (\d+)$", &field)
                    entry.started := Integer(field[1])
                else if entry.id && RegExMatch(line, "^  结束: (\d+)$", &field)
                    entry.finished := Integer(field[1])
                else if entry.id && RegExMatch(line, "^  暂停未剔除: 1$")
                    entry.pauseNote := true
                else if entry.id && RegExMatch(line, "^  终止未知: 1$")
                    entry.endUnknown := true
                else if entry.id && RegExMatch(line, "^  总耗时: (\d+)$", &field)
                    entry.totalMs := Integer(field[1])
                else if entry.id && RegExMatch(line, "^  阶段: (\d+) (\d+) (\d+) (\d+) (ok|fail|cancel|run|unknown) ([a-z]+) (.+)$", &field)
                    entry.stages.Push({ id: Integer(field[1]), parent: Integer(field[2]), startMs: Integer(field[3]),
                        durMs: Integer(field[4]), status: field[5], kind: field[6], name: field[7] })
                else if entry.id && RegExMatch(line, '^  参数: (--[a-z-]+=[^"\x00-\x1F]+)$', &field)
                {
                    ; 旧记录里的压缩密码参数不再进入详情/重试，避免明文回放。
                    if !(field[1] ~= "i)^--password=")
                        entry.options.Push(field[1])
                }
                else if entry.id && RegExMatch(line, "^  (输入|产物): (.*)$", &field) && this.IsTaskPath(field[2])
                    (field[1] = "输入" ? entry.sources : entry.outputs).Push(field[2])
                else if entry.id && RegExMatch(line, "^  密码使用: 1$")
                    entry.passwordUsed := true
                else if entry.id && RegExMatch(line, "^  密码: (.*)$", &field)
                    entry.password := field[1]
                else if entry.id && RegExMatch(line, "^  密码模式: (ask|restart)$", &field)
                    entry.passwordMode := field[1]
                else if Trim(line)
                    entry.steps.Push(Trim(line))
            }
            ; 时间轴起点统一成“提交（收到启动命令）”；没有提交字段的旧记录退回“开始”
            entry.start := entry.submitted ? entry.submitted : entry.started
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
        {
            step := log
            if this.vaultProtected
                step := RegExReplace(step, 'i)(?:^|\h)-p(?:"[^"\r\n]*"|[^\s"]*)', " -p***")
            this.AddStep(step)
        }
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


; 同一个配置文件的多实例读写必须共用一把命名互斥量：写端用 FileMove 原子替换，
; 读端如果不协调，恰好在替换瞬间 FileRead 会拿到 (5) 拒绝访问。以前只有写端加锁，
; 所以一次开 30 个实例时，读配置的进程会弹未捕获异常。
WithConfigFileLock(path, action)
{
    keyPath := StrLower(path)
    key := DllCall("ntdll\RtlComputeCrc32", "UInt", 0, "Str", keyPath, "UInt", StrLen(keyPath) * 2, "UInt")
    mutex := DllCall("CreateMutexW", "Ptr", 0, "Int", false, "Str", "Local\SmartZip.Config." key, "Ptr")
    if !mutex
        throw OSError()
    wasCritical := A_IsCritical
    Critical("On")
    acquired := false
    try
    {
        ; 首次运行可能一次写上百个默认项；30 个实例同时启动时给足等待时间。
        state := DllCall("WaitForSingleObject", "Ptr", mutex, "UInt", 15000, "UInt")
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

; SmartZip.ini 统一按 UTF-8（无 BOM）读写。
; AHK 自带的 IniRead/IniWrite 只对带 UTF-16 BOM 的文件按 Unicode 处理，其它文件一律按系统 ANSI
; （本机是 GBK）：读写 UTF-8 中文时会在 UTF-8/GBK 之间来回转码，GBK 表示不了的字节就变成
; 替换字符（U+FFFD）写回，SmartZip.ini 里 mojibakeExe、watchDir 和 6 个菜单名的乱码就是这样
; 逐步积累出来的。这里自己按 UTF-8 解析和写回，读的时候兼容旧的 ANSI/UTF-16 文件。
class IniText
{
    static cache := Map()

    ; 读整个文件：UTF-16/UTF-8 BOM 按对应编码；无 BOM 时先按 UTF-8 解，
    ; 只有出现替换字符（说明不是合法 UTF-8、是旧版 ANSI 写的）才回退系统 ANSI。
    ; 多实例同时运行时，另一个实例会用 FileMove 原子替换 SmartZip.ini；读也拿同一把
    ; 配置文件互斥量，替换期间不会再去读半个文件；另留短重试防杀软/同步盘临时占用。
    static Load(path)
    {
        if !path || !FileExist(path)
            return ""
        ; 写端在 ini.WithWriteLock 里已经持锁，这里是同线程可重入的。
        try return WithConfigFileLock(path, () => this.LoadLocked(path))
        catch as lockErr
        {
            ; 等锁超时也不能把“读配置”变成未捕获异常；退回短重试并留诊断记录。
            msg := FormatTime(A_Now, "yyyy/M/d H:mm:ss") " 配置锁等待失败，改为重试读取 " path " - " lockErr.Message
            OutputDebug("SmartZip: " msg)
            try FileAppend(msg "`n", A_Temp "\SmartZip-ini-read-fail.log", "UTF-8")
            return this.LoadLocked(path)
        }
    }

    static LoadLocked(path)
    {
        loop 20
        {
            try
                return this.LoadOnce(path)
            catch as err
            {
                if (A_Index >= 20)
                {
                    ; 不静默当空配置：留下可诊断的记录，调用方仍按“读不到”处理。
                    msg := FormatTime(A_Now, "yyyy/M/d H:mm:ss") " 读取配置失败 " path " - " err.Message
                    OutputDebug("SmartZip: " msg)
                    try FileAppend(msg "`n", A_Temp "\SmartZip-ini-read-fail.log", "UTF-8")
                    return ""
                }
                Sleep(10)
            }
        }
        return ""
    }

    static LoadOnce(path)
    {
        b := Buffer(3, 0)
        f := FileOpen(path, "r")
        try
        {
            f.Pos := 0
            f.RawRead(b, 3)
        }
        finally
            f.Close()
        b0 := NumGet(b, 0, "UChar"), b1 := NumGet(b, 1, "UChar"), b2 := NumGet(b, 2, "UChar")
        if (b0 = 0xFF && b1 = 0xFE) || (b0 = 0xFE && b1 = 0xFF)
            return FileRead(path, "UTF-16")
        if (b0 = 0xEF && b1 = 0xBB && b2 = 0xBF)
            return FileRead(path, "UTF-8")
        text := FileRead(path, "UTF-8")
        if (text = "" || !InStr(text, Chr(0xFFFD)))
            return text
        return FileRead(path, "CP0")
    }

    ; 配置读得比较频繁，按“大小|修改时间”缓存，写回时清掉。
    static LoadCached(path)
    {
        stamp := ""
        try stamp := FileGetSize(path) "|" FileGetTime(path, "M")
        if (stamp != "" && this.cache.Has(path))
        {
            entry := this.cache[path]
            if (entry.stamp = stamp)
                return entry.text
        }
        text := this.Load(path)
        this.cache[path] := { stamp: stamp, text: text }
        return text
    }

    ; 其它写盘路径（ReplaceTextFile 等）改过文件后要清缓存，避免同一次运行里读到旧内容。
    static Invalidate(path)
    {
        if this.cache.Has(path)
            this.cache.Delete(path)
    }

    static Read(path, section, key, default := "")
    {
        found := 0
        value := this.Find(path, section, key, &found)
        return found ? value : default
    }

    ; 区分“键存在但值为空”和“键不存在”：旧代码用 try IniRead 判断缺失，这里保持同样语义。
    static Has(path, section, key)
    {
        found := 0
        this.Find(path, section, key, &found)
        return found != 0
    }

    static Find(path, section, key, &found)
    {
        found := 0
        text := this.LoadCached(path)
        if (text = "")
            return ""
        section := StrLower(Trim(section)), key := String(key)
        pattern := "i)^\s*" this.Escape(key) "\s*=(.*)$"
        current := ""
        for line in StrSplit(text, "`n", "`r")
        {
            if RegExMatch(line, "^\s*\[(.*?)\]\s*$", &m)
            {
                current := StrLower(Trim(m[1]))
                continue
            }
            if (current != section)
                continue
            if RegExMatch(line, pattern, &m)
            {
                found := 1
                return Trim(m[1], " `t")
            }
        }
        return ""
    }

    static Write(value, path, section, key)
    {
        lines := this.Split(path)
        this.SetValue(lines, section, key, value, false)
        this.Save(path, lines)
    }

    static Delete(path, section, key)
    {
        lines := this.Split(path)
        this.SetValue(lines, section, key, "", true)
        this.Save(path, lines)
    }

    static Split(path)
    {
        text := this.Load(path)
        return text = "" ? [] : StrSplit(text, "`n", "`r")
    }

    static SetValue(lines, section, key, value, remove)
    {
        section := Trim(section), key := String(key)
        header := 0, keyIdx := 0, current := ""
        for i, line in lines
        {
            if RegExMatch(line, "^\s*\[(.*?)\]\s*$", &m)
            {
                current := StrLower(Trim(m[1]))
                if (!header && current = StrLower(section))
                    header := i
                continue
            }
            if (!header || current != StrLower(section))
                continue
            if RegExMatch(line, "i)^\s*" this.Escape(key) "\s*=")
            {
                keyIdx := i
                break
            }
        }
        if remove
        {
            if keyIdx
                lines.RemoveAt(keyIdx)
            return
        }
        newLine := key "=" value
        if keyIdx
        {
            lines[keyIdx] := newLine
            return
        }
        if header
        {
            insertAt := header + 1
            for i, line in lines
            {
                if (i <= header)
                    continue
                if RegExMatch(line, "^\s*\[")
                    break
                if (Trim(line) != "")
                    insertAt := i + 1
            }
            lines.InsertAt(insertAt, newLine)
            return
        }
        if (lines.Length && Trim(lines[lines.Length]) != "")
            lines.Push("")
        lines.Push("[" section "]")
        lines.Push(newLine)
    }

    ; 写回一律 UTF-8 无 BOM；先写临时文件再替换，避免写一半把配置弄坏。
    static Save(path, lines)
    {
        text := ""
        for line in lines
            text .= line "`r`n"
        if this.cache.Has(path)
            this.cache.Delete(path)
        tmp := path ".tmp." DllCall("GetCurrentProcessId", "UInt")
        f := FileOpen(tmp, "w", "UTF-8-RAW")
        if !f
            throw OSError()
        try f.Write(text)
        finally f.Close()
        Loop 4
        {
            try
            {
                FileMove(tmp, path, 1)
                return
            }
            catch
            {
                if (A_Index = 4)
                {
                    try FileDelete(tmp)
                    throw
                }
                Sleep(15)
            }
        }
    }

    static Escape(value)
    {
        out := ""
        for ch in StrSplit(String(value))
            out .= InStr("\.^$|()[]{}*+?", ch) ? "\" ch : ch
        return out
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
            successPercent: [90, "set"],
            extractPrecheck: [1, "set"],
            ;开启时按文件内容识别伪装后缀的压缩包；旧配置缺字段按开启处理。
            embeddedAuto: [1, "set"],
            logLevel: [0, "set"],
            nesting: [0, "set"],
            nestingMuilt: [0, "set"],
            hideRunSize: [10, "set"],
            cmdLog: [0, "set"],
            dynamicPassSort: [1, "set"],
            passProbe: [1, "set"],
            passProbeThreads: [0, "set"],
            passDictFile: ["", "set"],
            vaultPath: ["", "set"],
            test: [0, "set"],
            partSkip: [0, "set"],
            autoRemovePass: [0, "set"],
            autoAddPass: [0, "set"],
            resultNotify: [1, "set"],
            compactSettings: [0, "set"],
            ;设置窗口外观：light/auto/dark，缺字段或未知值按 auto。
            appearance: ["auto", "set"],
            ;界面语言：zh-CN（简体中文，默认）/ en（English）；缺字段按简体中文。
            language: ["zh-CN", "set"],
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
            watchEnabled: [0, "set"],
            watchAuto: [0, "set"],
            ; 下载监视系统通知独立开关（1 开启，0 关闭）；默认开启，均与 watchSilent 解耦。
            watchNotifyStartup: [1, "set"],
            watchNotifyExtractStart: [1, "set"],
            watchNotifyExtractDone: [1, "set"],
            ; 下载监视嵌套解压链路/进度显示开关（1 显示状态行/托盘提示/记录详情/通知摘要，0 关闭；默认 0 保守不刷屏）。
            watchShowChain: [0, "set"],
            ; 下载监视解压时是否静默后台运行（1 不弹窗不显示流程，0 按右键智能解压流程展示界面）。
            watchSilent: [1, "set"],
            watchRecursive: [1, "set"],
            watchInterval: [15, "set"],
            watchStable: [15, "set"],
            compressFormat: ["zip", "set"],
            compressLevel: [5, "set"],
            compressMethod: ["lzma2", "set"],
            compressPassword: ["", "set"],
            compressHeader: [1, "set"],
            compressVolume: ["", "set"],
            compressSolid: [0, "set"],
            compressThreads: [0, "set"],
            compressDeleteSource: [0, "set"],
            openZipName: ["", "menu"],
            unZipName: ["", "menu"],
            unZipToName: ["解压到…", "menu"],
            unZipHereName: ["解压到当前位置", "menu"],
            checkZipName: ["检查压缩包", "menu"],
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

    static Read(Key, default := "", section := "")
    {
        value := IniText.Read(this.path, section, Key, default)
        ; 旧版 ANSI/UTF-8 混写可能留下替换字符（U+FFFD）或“锟斤拷”这类乱码，
        ; 读到就直接回退默认值，避免设置页继续显示乱码。
        if (value != "" && (InStr(value, Chr(0xFFFD)) || InStr(value, "锟斤拷")))
            return default
        return value
    }

    static setWrite(key, value := "") => this.Write(value, key, this.map.%key%[2])

    static Write(value := "", Key := "", section := "")
        {
            static sectionSave := section
            if section
                sectionSave := section
            this.WithWriteLock(() => IniText.Write(value, this.path, sectionSave, key))
        }

    static Delete(section, key)
        {
            this.WithWriteLock(() => IniText.Delete(this.path, section, key))
        }

    static WithWriteLock(action) => WithConfigFileLock(this.path, action)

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

; 路径前后空白按与设置窗口一致的规则去掉：除了 ASCII 空格/制表符，也包括
; 中文输入法或网页复制常见的全角空格、NBSP 和零宽空白。
PathWhitespaceChars()
{
    return " `t`r`n" Chr(0x85) Chr(0xA0) Chr(0x1680)
        . Chr(0x2000) Chr(0x2001) Chr(0x2002) Chr(0x2003) Chr(0x2004)
        . Chr(0x2005) Chr(0x2006) Chr(0x2007) Chr(0x2008) Chr(0x2009)
        . Chr(0x200A) Chr(0x200B) Chr(0x2028) Chr(0x2029) Chr(0x202F)
        . Chr(0x205F) Chr(0x3000) Chr(0xFEFF)
}

TrimPathText(str)
{
    return Trim(str, PathWhitespaceChars())
}

; 统一路径解析规则（与设置窗口 SettingsPathCheck 一致）：展开 %SmartZipDir% 和环境变量后，
; 相对路径一律按程序所在目录（A_ScriptDir）解析，而不是按当前工作目录/压缩包所在目录解析。
RelativePath(str)
{
    str := TrimPathText(str)
    if !str
        return ""
    str := ExpandEnvVariables(StrReplace(str, "%SmartZipDir%", A_ScriptDir))
    if !str
        return ""
    if SubStr(str, 1, 2) = "\\" || SubStr(str, 1, 2) = "//"
        return str
    if !(RegExMatch(str, "^[a-zA-Z]:") || SubStr(str, 1, 1) = "\" || SubStr(str, 1, 1) = "/")
        str := RTrim(A_ScriptDir, "\") "\" str
    return GetFullPathText(str)
}

GetFullPathText(path)
{
    size := 32768
    buf := Buffer(size * 2, 0)
    len := DllCall("GetFullPathNameW", "WStr", path, "UInt", size, "Ptr", buf, "Ptr", 0, "UInt")
    if !len || len >= size
        return path
    return StrGet(buf, len, "UTF-16")
}

; Windows 命令行参数转义：加引号，并转义参数内部的引号和结尾反斜杠。
QuoteArg(value)
{
    return '"' RegExReplace(RegExReplace(value, '(\\*)"', '$1$1\"'), '\\+$', '$0$0') '"'
}

; 历史支持的内置压缩/容器扩展名。旧配置的 [ext] 可能只有早期默认项，关闭
; 「自动识别后缀伪装的压缩包」时仍应按这份列表识别 tgz/jar 等格式。
BuiltinArchiveExtensions()
{
    static list := ["001", "7z", "apk", "br", "brotli", "bz2", "bzip2", "cab", "ear",
        "gz", "gzip", "iso", "jar", "liz", "lz4", "lz5", "lzma", "rar", "tar",
        "tb2", "tbz", "tbz2", "tgz", "tliz", "tlz4", "tlz5", "txz", "tz2",
        "tzst", "tzstd", "war", "wim", "xz", "zip", "zst", "zstd"]
    return list
}

;日志脱敏：命令行日志和“匹配: 密码”不能把明文密码写进文件。
RedactSecrets(text)
{
    text := RegExReplace(text, 'i)(?:^|\h)-p(?:"[^"\r\n]*"|[^\s"]*)', " -p***")
    text := RegExReplace(text, 'i)--password=(?:"[^"\r\n]*"|[^\s"]*)', "--password=***")
    text := RegExReplace(text, 'im)^(\s*匹配:\s*).*$', "$1***")
    return text
}

; 把配置里写的 %SystemRoot% 等环境变量换成实际值（未知变量保持原样，交给后续 FileExist 判空）
ExpandEnvVariables(str)
{
    if !InStr(str, "%")
        return str
    out := ""
    i := 1
    len := StrLen(str)
    while i <= len
    {
        if SubStr(str, i, 1) != "%"
        {
            out .= SubStr(str, i, 1)
            i += 1
            continue
        }
        end := InStr(str, "%", , i + 1)
        if !end
        {
            out .= SubStr(str, i)
            break
        }
        name := SubStr(str, i + 1, end - i - 1)
        value := name != "" && StrLen(name) <= 64 && !InStr(name, " ") && !InStr(name, A_Tab) ? EnvGet(name) : ""
        if value = ""
            out .= SubStr(str, i, end - i + 1)
        else
            out .= value
        i := end + 1
    }
    return out
}


ToSmartZipPath(str)
{
    if str && InStr(str, A_ScriptDir) = 1
        return "%SmartZipDir%" SubStr(str, StrLen(A_ScriptDir) + 1)
    return str
}

PreviewFileHash(path)
{
    ;预览缓存指纹：大小 + 修改时间 + 首/中/尾各 1MB 的 SHA-256。
    ;整包 SHA-256 在几十 GB 的压缩包上要读完全部数据，会让预览比解压还慢，所以只抽样。
    if !path || !FileExist(path) || DirExist(path)
        return ""
    try
    {
        size := FileGetSize(path)
        if (size <= 0)
            return ""
        mtime := FileGetTime(path, "M")
        chunk := Min(1048576, size)
        head := Buffer(chunk, 0)
        mid := Buffer(chunk, 0)
        tail := Buffer(chunk, 0)
        midOffset := size > chunk * 2 ? Max(0, size // 2 - chunk // 2) : 0
        f := FileOpen(path, "r")
        try
        {
            if (head.Size && f.RawRead(head, head.Size) != head.Size)
                return ""
            if (mid.Size && midOffset)
            {
                f.Seek(midOffset)
                if (f.RawRead(mid, mid.Size) != mid.Size)
                    return ""
            }
            if tail.Size
            {
                f.Seek(size - tail.Size)
                if (f.RawRead(tail, tail.Size) != tail.Size)
                    return ""
            }
        }
        finally f.Close()
    }
    catch
        return ""
    stamp := Buffer(16, 0)
    NumPut("Int64", size, stamp, 0)
    NumPut("Int64", Integer(mtime), stamp, 8)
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
            for buf in [stamp, head, mid, tail]
            {
                if !buf.Size
                    continue
                if !DllCall("advapi32\CryptHashData", "Ptr", hHash, "Ptr", buf, "UInt", buf.Size, "UInt", 0)
                    return ""
            }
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
        pattern := prefix = "backup_update_" ? "^backup_update_\d{8}_\d{6}$"
            : "^backup_before_[0-9A-Za-z._-]+_\d{8}_\d{6}$"
        arr := []
        loop files A_ScriptDir "\\" prefix "*", "D"
        {
            if !RegExMatch(A_LoopFileName, "i)" pattern)
                continue
            try time := FileGetTime(A_LoopFilePath, "M")
            catch
                continue
            arr.Push({ path: A_LoopFilePath, time: time })
        }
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

;清理本程序留下的过期临时目录；只处理符合自身命名格式且足够旧的目录，避免误删用户文件。
CleanupStaleTempDirs()
{
    cutoff := DateAdd(A_Now, -7, "Days")
    base := RTrim(A_Temp, "\")
    if base
    {
        loop files base "\SmartZip-*", "D"
        {
            if !RegExMatch(A_LoopFileName, "^SmartZip-\d+-\d+$")
                continue
            try
                if FileGetTime(A_LoopFilePath, "M") < cutoff
                    DirDelete(A_LoopFilePath, 1)
        }
    }
    ;兼容旧版本留在 C:\ 根目录的 SZ_<时间>_<pid>_<tick> 目录。
    loop files "C:\SZ_*", "D"
    {
        if !RegExMatch(A_LoopFileName, "^SZ_\d{14}_\d+_\d+$")
            continue
        try
            if FileGetTime(A_LoopFilePath, "M") < cutoff
                DirDelete(A_LoopFilePath, 1)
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
; 外部密码库可能在网络盘上，调用方已经读过文本时可以直接传入，避免再读一遍文件。
ReadPasswordSection(path, credential := 0, text := unset, snapshot := unset)
{
    if PasswordVault.IsExternal()
    {
        if IsSet(snapshot)
            return ReadExternalPasswordLibrary(credential, snapshot.text, snapshot.status, snapshot.attempts)
        return ReadExternalPasswordLibrary(credential, IsSet(text) ? text : unset)
    }
    return ParsePasswordLibrary(IsSet(text) ? text : ReadTextFileAuto(path), credential)
}

; 读取任意一个密码库文件：明文行、普通密码库 INI 或加密块都可以。
ReadPasswordFile(path, credential := 0)
{
    text := ReadTextFileAuto(path)
    if PasswordLibraryLooksLikeIni(text)
        return ParsePasswordLibrary(text, credential)
    return ParsePasswordLines(text)
}

; 外部密码库就是每行一个密码的明文文件，其他软件可以直接追加一行。
ParsePasswordLines(text)
{
    static maxPasswords := 2000
    res := { values: [], counts: [], categories: Map(), memberships: Map(), lastCategoryId: 0, lastPass: "", changed: false, total: 0 }
    seen := Map()
    for line in StrSplit(text, "`n", "`r")
    {
        res.total++
        if A_Index = 1 && SubStr(line, 1, 1) = Chr(0xFEFF)
            line := SubStr(line, 2)
        if Trim(line) = ""
        {
            res.changed := true
            continue
        }
        p := RepairMojibakeText(line)
        if p != line
            res.changed := true
        if !PasswordIsSane(p) || seen.Has(p) || res.values.Length >= maxPasswords
        {
            res.changed := true
            continue
        }
        seen[p] := true
        res.values.Push(p)
    }
    if res.values.Length != res.total
        res.changed := true
    return res
}

; 用密码本身生成稳定的元数据键，外部文件重排或由别的软件追加时仍能保留分类和使用次数。
PasswordMetaKey(password)
{
    buf := Buffer(StrPut(password, "UTF-8"))
    StrPut(password, buf, "UTF-8")
    bytes := buf.Size - 1
    if bytes <= 0
        return "0000000000000000"
    a := DllCall("ntdll\RtlComputeCrc32", "UInt", 0, "Ptr", buf, "UInt", bytes, "UInt") & 0xFFFFFFFF
    b := DllCall("ntdll\RtlComputeCrc32", "UInt", 0xFFFFFFFF, "Ptr", buf, "UInt", bytes, "UInt") & 0xFFFFFFFF
    return Format("{:08X}{:08X}", a, b)
}

PasswordIniSection(text, name)
{
    if RegExMatch(text, "ims)^[ \t]*\[" name "\][ \t]*\r?$(.*?)(?=^[ \t]*\[|\z)", &section)
        return section[1]
    return ""
}

PasswordLibraryLooksLikeIni(text)
{
    if PasswordVault.HasSection(text)
        return true
    if !RegExMatch(text, "im)^[ \t]*\[password\][ \t]*\r?$")
        return false
    ; 明文密码里可能恰好有一行是 [password]，还要有数字键值才当作密码库 INI。
    return RegExMatch(text, "im)^[ \t]*\d+[ \t]*=") != 0
}

; 外部模式下，分类、使用次数和最近使用的密码仍保存在本机 SmartZip.ini 中，
; 这样其他软件只需要读写明文密码行，不会破坏 SmartZip 的元数据。
ReadExternalPasswordMetadata()
{
    res := { counts: Map(), categoryIds: Map(), categories: Map(), lastCategoryId: 0, lastPass: "" }
    text := IniText.Load(ini.path)
    section := PasswordIniSection(text, "passwordCategories")
    for line in StrSplit(section, "`n", "`r")
    {
        if RegExMatch(line, "i)^\s*lastId\s*=\s*(\d+)\s*$", &m)
        {
            res.lastCategoryId := Max(res.lastCategoryId, Integer(m[1]))
            continue
        }
        if !RegExMatch(line, "^\s*(\d+)\s*=(.*)$", &m)
            continue
        id := Integer(m[1])
        if id > 0 && Trim(m[2]) != ""
        {
            res.categories[id] := m[2]
            res.lastCategoryId := Max(res.lastCategoryId, id)
        }
    }
    section := PasswordIniSection(text, "passwordMeta")
    for line in StrSplit(section, "`n", "`r")
    {
        if !RegExMatch(line, "^\s*([0-9A-Fa-f]{8,32})\s*=\s*(-?\d+)\s*\|\s*(\d+)\s*$", &m)
            continue
        res.counts[m[1]] := Max(0, Number(m[2]))
        if Integer(m[3]) > 0
            res.categoryIds[m[1]] := Integer(m[3])
    }
    section := PasswordIniSection(text, "temp")
    for line in StrSplit(section, "`n", "`r")
    {
        if RegExMatch(line, "i)^\s*lastPass\s*=(.*)$", &m)
        {
            res.lastPass := m[1]
            break
        }
    }
    return res
}

ReadExternalPasswordLibrary(credential := 0, text := unset, probeStatus := unset, probeAttempts := unset)
{
    path := PasswordVault.ExternalPath()
    if !path
    {
        info := ParsePasswordLines("")
        info.status := "not-configured", info.attempts := 0
        return info
    }
    probe := { status: "ok", text: "", attempts: 0 }
    if IsSet(probeStatus)
        probe := { status: probeStatus, text: IsSet(text) ? text : "", attempts: IsSet(probeAttempts) ? probeAttempts : 0 }
    else if IsSet(text)
        probe.text := text
    else
        probe := PasswordVault.SourceSnapshot()
    if probe.status = "ok"
    {
        ; 兼容把完整 SmartZip 密码库或加密块直接放到外部位置。
        if PasswordLibraryLooksLikeIni(probe.text)
            info := ParsePasswordLibrary(probe.text, credential)
        else
            info := ParsePasswordLines(probe.text)
    }
    else
        info := ParsePasswordLines("")
    ; 分类、使用次数和最近使用的密码仍保存在本机 ini；即使外部库读取失败，
    ; 也保留 lastPass 作为最后一个候选，而不是静默只剩它却不说明原因。
    meta := ReadExternalPasswordMetadata()
    info.categories := meta.categories
    info.lastCategoryId := meta.lastCategoryId
    info.lastPass := meta.lastPass
    for i, value in info.values
    {
        key := PasswordMetaKey(value)
        info.counts.Push(meta.counts.Get(key, 0))
        categoryId := meta.categoryIds.Get(key, 0)
        if categoryId && info.categories.Has(categoryId)
            info.memberships[value] := categoryId
    }
    info.status := probe.status
    info.attempts := probe.attempts
    return info
}

WriteExternalPasswordFile(path, info)
{
    text := ""
    for i, value in info.values
    {
        if i > 2000
            break
        text .= value "`r`n"
    }
    ReplaceTextFile(path, text, "UTF-8-RAW")
}

WriteExternalPasswordMetadata(info)
{
    path := ini.path
    ; SmartZip.ini 现在统一 UTF-8 读写：读用 IniText（兼容旧 ANSI 文件），写回一律 UTF-8，
    ; 不能再用“按检测到的编码原样写回”，否则 ANSI/UTF-8 混写会把中文逐步变成替换字符。
    original := IniText.Load(path)
    if original = "" && FileExist(path) && FileGetSize(path) > 3
        throw Error("无法读取配置文件，请稍后重试。")
    text := "", keep := true, section := "", hasTemp := false
    for line in StrSplit(original, "`n", "`r")
    {
        if RegExMatch(line, "^\s*\[(.*?)\]\s*$", &m)
        {
            section := Trim(m[1])
            keep := !RegExMatch(section, "i)^password(?:Sort|Category|Categories|Vault|Meta)?$")
            if section = "temp" && !hasTemp
            {
                hasTemp := true
                text .= line "`r`n"
                if info.lastPass != ""
                    text .= "lastPass=" info.lastPass "`r`n"
                continue
            }
        }
        if keep && !(section = "temp" && RegExMatch(line, "i)^\s*lastPass\s*="))
            text .= line "`r`n"
    }
    if !hasTemp && info.lastPass != ""
        text .= "[temp]`r`nlastPass=" info.lastPass "`r`n"

    categories := "[passwordCategories]`r`nlastId=" info.lastCategoryId "`r`n"
    for id, name in info.categories
        categories .= id "=" name "`r`n"
    meta := "[passwordMeta]`r`n"
    for i, value in info.values
    {
        if i > 2000
            break
        categoryId := info.memberships.Get(value, 0)
        count := info.counts[i]
        if count || categoryId
            meta .= PasswordMetaKey(value) "=" count "|" categoryId "`r`n"
    }
    text := RTrim(text, "`r`n") "`r`n`r`n" categories "`r`n" meta
    ReplaceTextFile(path, text, "UTF-8-RAW")
}

WriteExternalPasswordLibrary(info)
{
    path := PasswordVault.ExternalPath()
    if !path
        throw Error("请先设置密码库文件位置。")
    WriteExternalPasswordFile(path, info)
    WriteExternalPasswordMetadata(info)
}

; 切换密码库位置：内部 INI <-> 外部明文文件。迁移时保留已有分类和使用次数。
SetVaultLocation(newPath, credential := 0)
{
    oldPath := PasswordVault.ExternalPath()
    newPath := TrimPathText(newPath)
    if newPath
    {
        newPath := RelativePath(Trim(newPath, '"'))
        if !(RegExMatch(newPath, "^[a-zA-Z]:[\\/]") || SubStr(newPath, 1, 2) = "\\")
            newPath := A_ScriptDir "\" newPath
        if DirExist(newPath)
            throw Error("密码库位置必须是文件路径，不能是文件夹。")
        SplitPath(newPath, , &dir)
        if dir && !DirExist(dir)
            throw Error("密码库所在文件夹不存在：" dir)
        if StrLower(newPath) = StrLower(ini.path)
            throw Error("密码库文件不能是 SmartZip.ini 本身。")
    }
    if StrLower(newPath) = StrLower(oldPath)
        return
    if newPath != "" && oldPath = "" && PasswordVault.HasSection(IniText.Load(ini.path)) && !credential
        throw Error("请先解锁密码库，再更改密码库文件位置。")
    if oldPath != "" && !FileExist(oldPath)
        throw Error("当前密码库文件不存在：" oldPath)

    info := ReadPasswordSection(ini.path, credential)
    if newPath != "" && FileExist(newPath)
    {
        targetText := ReadTextFileAuto(newPath)
        if RegExMatch(targetText, "im)^[ \t]*\[set\][ \t]*\r?$")
            throw Error("这个文件是 SmartZip 配置文件，请换一个文件作为密码库。")
        if targetText != ""
        {
            target := ReadPasswordFile(newPath, credential)
            seen := Map()
            for value in info.values
                seen[value] := true
            for i, value in target.values
            {
                if info.values.Length >= 2000
                    break
                if seen.Has(value)
                    continue
                info.values.Push(value)
                info.counts.Push(i <= target.counts.Length ? target.counts[i] : 0)
                seen[value] := true
            }
        }
    }

    if newPath != ""
    {
        ; 先写目标文件，成功后再把 SmartZip.ini 指向它，避免失败时留下坏配置。
        WriteExternalPasswordFile(newPath, info)
        ini.setWrite("vaultPath", newPath)
        WriteExternalPasswordMetadata(info)
    }
    else
    {
        ini.setWrite("vaultPath", "")
        try WritePasswordLibrary(ini.path, info, credential, "")
        catch as err
        {
            ini.setWrite("vaultPath", oldPath)
            throw err
        }
    }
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
    ; 外部密码库由用户或其他软件维护，启动时不自动改写。
    if PasswordVault.IsExternal()
        return
    path := ini.path
    if !FileExist(path)
        return
    text := IniText.Load(path)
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

WritePasswordLibrary(path, info, credential := 0, protection := unset, forceInternal := false)
{
    ; 外部密码库只写入明文密码行，分类和使用次数另存为本机 SmartZip.ini 的元数据。
    if !forceInternal && StrLower(path) = StrLower(ini.path) && PasswordVault.IsExternal()
    {
        if IsSet(protection) && protection != ""
            throw Error("使用指定位置时，密码库以明文保存，不能开启保护。")
        WriteExternalPasswordLibrary(info)
        return
    }
    ; Publish the entries, counts and assignments together, keeping the other INI sections intact.
    ; SmartZip.ini 本身统一 UTF-8；其它导出/备份文件仍按原编码读写。
    rewriteIni := StrLower(path) = StrLower(ini.path)
    if rewriteIni
        original := IniText.Load(path)
    else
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
            keep := !RegExMatch(section, "i)^password(?:Sort|Category|Categories|Vault|Meta)?$")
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
    if rewriteIni
    {
        ReplaceTextFile(path, text, "UTF-8-RAW")
        return
    }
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

; 持锁状态下的原子替换；只对瞬时占用重试，持续失败仍然抛出，让调用方看到错误。
MoveFileWithRetry(source, target)
{
    loop 20
    {
        try
        {
            FileMove(source, target, 1)
            return
        }
        catch as err
        {
            if (A_Index >= 20)
                throw err
            Sleep(25)
        }
    }
}

ReplaceTextFile(path, contents, encoding := "UTF-8")
{
    tmp := path ".tmp." DllCall("GetCurrentProcessId", "UInt")
    try
    {
        f := FileOpen(tmp, "w", encoding)
        try f.Write(contents)
        finally f.Close()
        IniText.Invalidate(path)
        ; 目标文件可能正被另一个实例/设置窗口读取，替换与读共用同一把配置文件锁；
        ; 锁内再短重试，兜住外部程序（杀软/同步盘）的瞬时占用。
        WithConfigFileLock(path, () => MoveFileWithRetry(tmp, path))
        ; 密码库/配置文件写入后清掉来源探测缓存，避免同一次运行读到旧密码库内容。
        PasswordVault.InvalidateSnapshot()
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
        ini.setWrite("vaultPath")
        ini.setWrite("autoRemovePass", 0)
        ini.setWrite("targetDir")
        ini.setWrite("test", 0)
        ini.setWrite("successPercent", 90)
        ini.setWrite("extractPrecheck", 1)
        ini.setWrite("embeddedAuto", 1)
        ini.setWrite("appearance", "auto")
        ini.setWrite("language", "zh-CN")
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
        ini.setWrite("watchEnabled", 0)
        ini.Write("", "watchDir", "set")
        ini.Write(, 1, "watchDirs")
        ini.setWrite("watchAuto", 0)
        ini.setWrite("watchNotifyStartup", 1)
        ini.setWrite("watchNotifyExtractStart", 1)
        ini.setWrite("watchNotifyExtractDone", 1)
        ini.setWrite("watchShowChain", 0)
        ini.setWrite("watchSilent", 1)
        ini.setWrite("watchRecursive", 1)
        ini.setWrite("watchInterval", 15)
        ini.setWrite("watchStable", 15)
        ini.setWrite("compressFormat", "zip")
        ini.setWrite("compressLevel", 5)
        ini.setWrite("compressMethod", "lzma2")
        ini.setWrite("compressPassword")
        ini.setWrite("compressHeader", 1)
        ini.setWrite("compressVolume")
        ini.setWrite("compressSolid", 0)
        ini.setWrite("compressThreads", 0)
        ini.setWrite("compressDeleteSource", 0)

        ini.Write(0, "addDir2Pass", "set")

        ini.Write(, 1, "password")

        ini.setWrite("openZipName", "用7-Zip打开")
        ini.setWrite("unZipName", "智能解压")
        ini.setWrite("unZipToName", "解压到…")
        ini.setWrite("unZipHereName", "解压到当前位置")
        ini.setWrite("checkZipName", "检查压缩包")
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
        ; 4.12.11 起新增开关；老配置没有该字段时按开启迁移，延续旧版自动识别行为。
        if ini.Read("embeddedAuto", , "set") = ""
            ini.setWrite("embeddedAuto", 1)
        ; 设置窗口外观（light/auto/dark）：老配置缺字段时迁移为 auto。
        if ini.Read("appearance", , "set") = ""
            ini.setWrite("appearance", "auto")
        ; 界面语言（zh-CN/en）：老配置缺字段或未知值按简体中文迁移。
        if ini.Read("language", , "set") = "" || !(RegExMatch(StrLower(ini.Read("language", , "set")), "^(zh-cn|zh|en|en-us|en-gb|english)$"))
            ini.setWrite("language", "zh-CN")
        if ini.Read("successPercent", , "set") = ""
            ini.setWrite("successPercent", 90)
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
        if ini.Read("watchEnabled", , "set") = ""
            ini.setWrite("watchEnabled", 0)
        if ini.Read("watchDir", , "set") = ""
            ini.Write("", "watchDir", "set")
        if ini.Read("watchAuto", , "set") = ""
            ini.setWrite("watchAuto", 0)
        ; 新增下载监视系统通知独立开关；老配置升级后默认全部开启。
        if ini.Read("watchNotifyStartup", , "set") = ""
            ini.setWrite("watchNotifyStartup", 1)
        if ini.Read("watchNotifyExtractStart", , "set") = ""
            ini.setWrite("watchNotifyExtractStart", 1)
        if ini.Read("watchNotifyExtractDone", , "set") = ""
            ini.setWrite("watchNotifyExtractDone", 1)
        ; 新增下载监视嵌套链路/进度显示开关；老配置自动补保守默认值 0（关闭，不加额外界面信息）。
        if ini.Read("watchShowChain", , "set") = ""
            ini.setWrite("watchShowChain", 0)
        ; 新增下载监视静默选项；老配置保持原有的后台静默行为。
        if ini.Read("watchSilent", , "set") = ""
            ini.setWrite("watchSilent", 1)
        if ini.Read("watchRecursive", , "set") = ""
            ini.setWrite("watchRecursive", 1)
        if ini.Read("watchInterval", , "set") = ""
            ini.setWrite("watchInterval", 15)
        if ini.Read("watchStable", , "set") = ""
            ini.setWrite("watchStable", 15)
        ; 旧版单目录 watchDir 自动迁移到多目录 [watchDirs]，保留用户原路径。
        if !IniText.Has(ini.path, "watchDirs", 1)
        {
            legacyWatchDir := TrimPathText(ini.Read("watchDir", "", "set"))
            if legacyWatchDir != ""
            {
                ini.Write(legacyWatchDir, 1, "watchDirs")
                ini.Write("", "watchDir", "set")
            }
        }
        if ini.Read("openZipName", , "menu") = ""
            ini.setWrite("openZipName", "用7-Zip打开")
        if ini.Read("unZipName", , "menu") = ""
            ini.setWrite("unZipName", "智能解压")
        if ini.Read("checkZipName", , "menu") = ""
            ini.setWrite("checkZipName", "检查压缩包")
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


; ===== 分卷识别：只依赖文件名和同目录文件，不读取压缩包内容 =====
PadNumber(number, width)
{
    text := "" number
    while StrLen(text) < width
        text := "0" text
    return text
}

SortNumbers(items)
{
    if items.Length < 2
        return items
    loop items.Length - 1
    {
        index := A_Index
        while index >= 1 && items[index] > items[index + 1]
        {
            value := items[index], items[index] := items[index + 1], items[index + 1] := value
            index--
        }
    }
    return items
}

; 兼容旧调用：分卷组识别统一由 ArchiveDetect.Volumes 提供。
ArchiveVolumes(path)
{
    return ArchiveDetect.Volumes(path)
}
; ===== 下载目录监视 =====
WatchDataDir()
{
    dir := EnvGet("LOCALAPPDATA")
    if !dir
        dir := A_AppData
    return dir "\SmartZip"
}

WatchPidPath() => WatchDataDir() "\watch.pid"
WatchLogPath() => WatchDataDir() "\watch.log"
WatchStatePath() => WatchDataDir() "\watch-state.txt"
WatchModePath() => WatchDataDir() "\watch-mode.txt"
WatchRecordsPath() => WatchDataDir() "\watch-records.txt"
WatchProgressPath() => WatchDataDir() "\watch-progress.txt"

; 监视模块里源包/产物身份一律使用完整规范化路径：分隔符统一为反斜杠、折叠重复分隔符、
; 去掉末尾分隔符（保留盘符/UNC 根）、大小写不敏感。不同目录下的同名文件因此始终是
; 不同的源包/产物，状态标记、识别缓存、事件清理都只按完整路径精确匹配，绝不按文件名。
WatchNormalizePath(path)
{
    path := TrimPathText(path)
    if !path
        return ""
    path := StrReplace(path, "/", "\")
    if RegExMatch(path, "^[a-zA-Z]:\\")
        path := StrReplace(GetFullPathText(path), "/", "\")
    if SubStr(path, 1, 2) = "\\"
        path := "\\" RegExReplace(SubStr(path, 3), "\\+", "\")
    else
        path := RegExReplace(path, "\\+", "\")
    if RegExMatch(path, "^[a-zA-Z]:\\$") || path = "\\"
        return path
    if RegExMatch(path, "^[a-zA-Z]:$")
        return path "\"
    return RTrim(path, "\")
}

WatchPathKey(path)
{
    return StrLower(WatchNormalizePath(path))
}

; pathKey 等于 rootKey 或位于 rootKey 之下（两者都必须是 WatchPathKey 的结果）。
WatchPathIsUnder(pathKey, rootKey)
{
    if !pathKey || !rootKey
        return false
    if pathKey = rootKey
        return true
    if SubStr(rootKey, -1) = "\"
        return InStr(pathKey, rootKey) = 1
    return InStr(pathKey, rootKey "\") = 1
}

; 下载监视解压占用期间给源文件加的临时后缀（源文件临时改名为“原名.解压中”，
; 完成/失败后恢复原名或按 delSource 删除）。状态标记始终以去掉后缀的原路径为身份。
WatchInProgressSuffix() => ".解压中"

WatchIsInProgressPath(path)
{
    if !path
        return false
    suffix := ".解压中"
    len := StrLen(suffix)
    return StrLen(path) > len && SubStr(path, -len) = suffix
}

WatchStripInProgressSuffix(path)
{
    if WatchIsInProgressPath(path)
        return SubStr(path, 1, StrLen(path) - StrLen(".解压中"))
    return path
}

; 恢复遗留 .解压中 文件时若原名已被占用，生成一个保留原扩展名的唯一路径，避免覆盖或残留后缀。
WatchUniqueRecoverPath(path)
{
    SplitPath(path, , &dir, &ext, &nameNoExt)
    loop
    {
        candidate := dir "\" nameNoExt "_" A_Index (ext ? "." ext : "")
        if !FileExist(candidate) && !DirExist(candidate)
            return candidate
    }
    return path
}

; 主动通知 Windows Shell（资源管理器）本次文件操作，让已打开的资源管理器窗口无需手动 F5 即可刷新。
; 只发送与本次操作精确相关的事件：改名 SHCNE_RENAMEITEM、新建 SHCNE_CREATE/SHCNE_MKDIR、
; 删除 SHCNE_DELETE，并只刷新对应文件/目录的父文件夹，避免误刷新无关目录或大量通知噪音。
; 使用 SHCNF_FLUSH 让通知立即处理，避免连续改名/恢复/产物通知被 Shell 合并或延迟而漏掉刷新。
ShellNotifyChange(eventId, item1, item2 := "")
{
    if !item1
        return
    try
    {
        if item2
            DllCall("Shell32\SHChangeNotify", "Int", eventId, "UInt", 0x1005, "Str", item1, "Str", item2) ; SHCNF_PATHW | SHCNF_FLUSH
        else
            DllCall("Shell32\SHChangeNotify", "Int", eventId, "UInt", 0x1005, "Str", item1, "Ptr", 0) ; SHCNF_PATHW | SHCNF_FLUSH
    }
}

ShellNotifyParentDir(path)
{
    if !path
        return
    SplitPath(path, , &dir)
    if dir && DirExist(dir)
        ShellNotifyChange(0x00001000, dir) ; SHCNE_UPDATEDIR
}

ShellNotifyRenamed(oldPath, newPath)
{
    if !oldPath || !newPath || StrLower(oldPath) = StrLower(newPath)
        return
    if DirExist(oldPath) || DirExist(newPath)
        ShellNotifyChange(0x00010000, oldPath, newPath) ; SHCNE_RENAMEFOLDER
    else
        ShellNotifyChange(0x00000001, oldPath, newPath) ; SHCNE_RENAMEITEM
    ShellNotifyParentDir(newPath)
}

ShellNotifyCreated(path, updateParent := true)
{
    if !path
        return
    if DirExist(path)
        ShellNotifyChange(0x00000008, path) ; SHCNE_MKDIR
    else if FileExist(path)
        ShellNotifyChange(0x00000002, path) ; SHCNE_CREATE
    if updateParent
        ShellNotifyParentDir(path)
}

ShellNotifyDeleted(path)
{
    if !path
        return
    ShellNotifyChange(0x00000004, path) ; SHCNE_DELETE
    ShellNotifyParentDir(path)
}

; 判别 UNC、映射网络盘等网络位置：这些位置不依赖目录变更通知，自动降级为轮询。
WatchIsNetworkPath(path)
{
    if SubStr(path, 1, 2) = "\\" || SubStr(path, 1, 2) = "//"
        return true
    if RegExMatch(path, "^[a-zA-Z]:")
    {
        root := SubStr(path, 1, 3)
        if SubStr(root, 3, 1) != "\" && SubStr(root, 3, 1) != "/"
            root := SubStr(path, 1, 2) "\"
        try
        {
            ; GetDriveTypeW: DRIVE_REMOTE = 4
            if DllCall("GetDriveTypeW", "Str", root, "UInt") = 4
                return true
        }
    }
    return false
}

; 监视记录（结构化）保存在 %LOCALAPPDATA%\SmartZip\watch-records.txt，
; 保留原始 watch.log 兼容；每条记录字段：时间、完整路径、文件名、来源监视目录、结果、原因、产物。
WatchSourceDir(path)
{
    low := WatchPathKey(path)
    best := "", bestLen := 0
    for dir in WatchDirs()
    {
        root := WatchPathKey(dir)
        if !root
            continue
        if !WatchPathIsUnder(low, root)
            continue
        if StrLen(root) > bestLen
            best := dir, bestLen := StrLen(root)
    }
    if best
        return best
    SplitPath(path, , &parent)
    return parent
}

WatchRecordLine(time, path, name, sourceDir, result, reason := "", output := "", mode := "", chain := "")
{
    line := "record" Chr(9) CacheEncode(String(time)) Chr(9) CacheEncode(String(path)) Chr(9) CacheEncode(String(name)) Chr(9) CacheEncode(String(sourceDir)) Chr(9) CacheEncode(String(result)) Chr(9) CacheEncode(String(reason)) Chr(9) CacheEncode(String(output))
    ; 第 9 列记录本次实际采用的方式（静默后台 / 展示解压流程）；旧记录没有该列也能正常读取。
    if mode != ""
        line .= Chr(9) CacheEncode(String(mode))
    ; 第 10 列记录完整嵌套链路（仅在下载监视开启链路显示时写入）；旧记录没有该列也能正常读取。
    if chain != ""
    {
        if mode = ""
            line .= Chr(9)
        line .= Chr(9) CacheEncode(String(chain))
    }
    return line
}

WatchWriteTextAtomic(path, text)
{
    temp := path ".tmp." DllCall("GetCurrentProcessId", "UInt")
    try
    {
        f := FileOpen(temp, "w", "UTF-8-RAW")
        try f.Write(text)
        finally f.Close()
        FileMove(temp, path, 1)
    }
    catch
        try FileDelete(temp)
}

WatchParseLegacyLog()
{
    records := []
    logPath := WatchLogPath()
    if !FileExist(logPath)
        return records
    try text := FileRead(logPath, "UTF-8")
    catch
        return records
    if SubStr(text, 1, 1) = Chr(0xFEFF)
        text := SubStr(text, 2)
    started := Map()
    for line in StrSplit(text, "`n", "`r")
    {
        if !RegExMatch(line, "^\[(\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2})\]\s*(.*)$", &m)
            continue
        time := m[1], msg := m[2]
        path := "", result := "", reason := ""
        if RegExMatch(msg, "^自动解压完成:\s*(.+)$", &x)
            path := x[1], result := "已解压"
        else if RegExMatch(msg, "^跳过加密压缩包(?:（自动尝试密码失败）)?:\s*(.+)$", &x)
        {
            rest := x[1], reason := "加密压缩包"
            if RegExMatch(rest, "^(.+?)\s+/\s+(.+)$", &y)
                path := y[1], reason := y[2]
            else
                path := rest
            result := "跳过"
        }
        else if RegExMatch(msg, "^自动解压失败:\s*(.+?)\s+/\s*(.+)$", &x)
            path := x[1], reason := x[2], result := "失败"
        else if RegExMatch(msg, "^无法读取压缩包:\s*(.+)$", &x)
            path := x[1], reason := "无法读取压缩包", result := "失败"
        else if RegExMatch(msg, "^分卷还没到齐:\s*(.+)$", &x)
            path := x[1], reason := "分卷还没到齐", result := "等待"
        else if RegExMatch(msg, "^解压时发现分卷未到齐，等待后重试:\s*(.+?)\s+/\s*(.+)$", &x)
            path := x[1], reason := x[2], result := "等待"
        else if RegExMatch(msg, "^开始自动解压:\s*(.+)$", &x)
            started[WatchNormalizePath(x[1])] := time
        if result != ""
        {
            path := WatchNormalizePath(path)
            if started.Has(path)
                started.Delete(path)
            SplitPath(path, &name)
            records.Push({ time: time, path: path, name: name, sourceDir: WatchSourceDir(path),
                result: result, reason: reason, output: "", mode: "" })
        }
    }
    ; 旧日志里只有开始、没有结束记录的条目也保留展示为“处理中”。
    for path, time in started
    {
        SplitPath(path, &name)
        records.Push({ time: time, path: path, name: name, sourceDir: WatchSourceDir(path),
            result: "处理中", reason: "", output: "", mode: "" })
    }
    return records
}

WatchRecordsEnsureMigrated()
{
    path := WatchRecordsPath()
    if FileExist(path)
        return
    if !WatchEnsureDir()
        return
    records := WatchParseLegacyLog()
    text := "version" Chr(9) "1" Chr(10)
    for rec in records
        text .= WatchRecordLine(rec.time, rec.path, rec.name, rec.sourceDir, rec.result, rec.reason, rec.output, rec.mode) Chr(10)
    try
        WithConfigFileLock(path, () => WatchWriteMigratedLocked(path, text))
    catch
    {
    }
}

WatchWriteMigratedLocked(path, text)
{
    if !FileExist(path)
        WatchWriteTextAtomic(path, text)
}

WatchAppendRecord(time, path, name, sourceDir, result, reason := "", output := "", mode := "", chain := "")
{
    recPath := WatchRecordsPath()
    if !WatchEnsureDir()
        return
    line := WatchRecordLine(time, path, name, sourceDir, result, reason, output, mode, chain) Chr(10)
    try
        WithConfigFileLock(recPath, () => WatchAppendRecordLocked(recPath, line))
    catch
        return
    try
    {
        if FileExist(recPath) && FileGetSize(recPath) > 1048576
            WithConfigFileLock(recPath, () => WatchTrimRecordsLocked(recPath))
    }
    catch
        return
}

WatchAppendRecordLocked(recPath, line)
{
    if !FileExist(recPath)
        FileAppend("version" Chr(9) "1" Chr(10), recPath, "UTF-8-RAW")
    FileAppend(line, recPath, "UTF-8-RAW")
}

WatchTrimRecordsLocked(recPath)
{
    text := FileRead(recPath, "UTF-8")
    header := "", records := []
    for item in StrSplit(text, "`n", "`r")
    {
        if SubStr(item, 1, 7) = "record" Chr(9)
            records.Push(item)
        else if header = "" && item != ""
            header := item
    }
    keep := 1000
    if records.Length > keep
    {
        out := (header ? header : "version" Chr(9) "1") "`n"
        for i, item in records
            if i > records.Length - keep
                out .= item "`n"
        WatchWriteTextAtomic(recPath, out)
    }
}

; 监视进程写入的运行模式（实时监视/降级轮询），供状态行读取。
WatchModeInfo()
{
    info := { mode: "", realtime: 0, polling: 0, degraded: [] }
    path := WatchModePath()
    if !FileExist(path)
        return info
    try text := FileRead(path, "UTF-8")
    catch
        return info
    for line in StrSplit(text, "`n", "`r")
    {
        if SubStr(line, 1, 5) = "mode="
            info.mode := SubStr(line, 6)
        else if SubStr(line, 1, 9) = "realtime="
            info.realtime := Integer(SubStr(line, 10))
        else if SubStr(line, 1, 8) = "polling="
            info.polling := Integer(SubStr(line, 9))
        else if SubStr(line, 1, 9) = "degraded="
        {
            for item in StrSplit(SubStr(line, 10), "|")
                if item != ""
                    info.degraded.Push(CacheDecode(item))
        }
    }
    return info
}

WatchEnsureDir()
{
    dir := WatchDataDir()
    if !DirExist(dir)
        try DirCreate(dir)
    return DirExist(dir) ? dir : ""
}

WatchLog(text)
{
    dir := WatchEnsureDir()
    if !dir
        return
    line := "[" FormatTime(A_Now, "yyyy-MM-dd HH:mm:ss") "] " text Chr(10)
    ; 日志文件偶尔会被安全软件或并发读取短暂占用；重试几次避免静默丢掉关键结果行。
    loop 20
    {
        try
        {
            FileAppend(line, dir "\watch.log", "UTF-8")
            return
        }
        catch
        {
            if A_Index < 20
                Sleep(25)
        }
    }
}

WatchWritePid()
{
    path := WatchPidPath()
    if !WatchEnsureDir()
        return
    try FileDelete(path)
    try FileAppend(DllCall("GetCurrentProcessId", "UInt"), path, "UTF-8")
}

WatchReadPid()
{
    try return Integer(Trim(FileRead(WatchPidPath(), "UTF-8")))
    return 0
}

WatchMutexName()
{
    ; 测试可用独立互斥量，避免和本机正在运行的下载监视抢锁。
    name := EnvGet("SMARTZIP_WATCH_MUTEX")
    return name ? name : "Local\SmartZip.Watch"
}

WatchIsRunning()
{
    mutex := DllCall("OpenMutexW", "UInt", 0x00100000, "Int", 0, "Str", WatchMutexName(), "Ptr")
    if mutex
    {
        DllCall("CloseHandle", "Ptr", mutex)
        return true
    }
    return false
}

WatchRunCommand()
{
    if A_IsCompiled
        return '"' A_ScriptFullPath '" --watch'
    return '"' A_AhkPath '" "' A_ScriptFullPath '" --watch'
}

StartWatcher()
{
    if WatchIsRunning()
        return true
    try
        Run(WatchRunCommand(), A_ScriptDir, "Hide")
    catch
        return false
    ; 新进程要初始化脚本和 7-Zip 之后才会创建互斥量，这里稍等它起来，状态文字才不会误报
    loop 20
    {
        Sleep(100)
        if WatchIsRunning()
            return true
    }
    return false
}

StopWatcher()
{
    prev := A_DetectHiddenWindows
    DetectHiddenWindows(true)
    hwnd := WinExist("SmartZip 目录监视")
    if hwnd
        try PostMessage(0x0010, 0, 0, , "ahk_id " hwnd)
    DetectHiddenWindows(prev)
    loop 20
    {
        if !WatchIsRunning()
            break
        Sleep(100)
    }
    if WatchIsRunning()
    {
        pid := WatchReadPid()
        if pid && ProcessExist(pid)
        {
            name := StrLower(ProcessGetName(pid))
            if name = "smartzip.exe" || name = "autohotkey64.exe" || name = "autohotkey32.exe"
                try ProcessClose(pid)
        }
        Sleep(200)
    }
    try FileDelete(WatchPidPath())
}

SetWatchAutostart(enabled)
{
    key := "HKCU\Software\Microsoft\Windows\CurrentVersion\Run"
    try
    {
        if enabled
            RegWrite(WatchRunCommand(), "REG_SZ", key, "SmartZipWatch")
        else
            RegDelete(key, "SmartZipWatch")
    }
}

; 多目录监视：从缓存的 ini 文本解析 [watchDirs] 的数字键（1..N），空条目忽略；
; 兼容旧版单个 watchDir（仅在 [watchDirs] 整个节不存在时回退读取），解析后去重。
WatchDirs()
{
    dirs := [], seen := Map(), entries := Map(), present := false
    text := IniText.LoadCached(ini.path)
    if text != ""
    {
        current := ""
        for line in StrSplit(text, "`n", "`r")
        {
            if RegExMatch(line, "^\s*\[(.*?)\]\s*$", &m)
            {
                current := StrLower(Trim(m[1]))
                continue
            }
            if current != "watchdirs"
                continue
            if RegExMatch(line, "i)^\s*(\d+)\s*=(.*)$", &m)
            {
                present := true
                entries[Integer(m[1])] := Trim(m[2], " `t")
            }
        }
    }
    if present
    {
        numbers := []
        for number, raw in entries
            numbers.Push(number)
        SortNumbers(numbers)
        for number in numbers
            WatchAddDir(dirs, seen, entries[number])
    }
    else
    {
        legacy := ini.Read("watchDir", "", "set")
        WatchAddDir(dirs, seen, legacy)
    }
    return dirs
}

WatchAddDir(dirs, seen, raw)
{
    if TrimPathText(raw) = ""
        return
    path := WatchNormalizePath(RelativePath(raw))
    if !path
        return
    key := WatchPathKey(path)
    if seen.Has(key)
        return
    seen[key] := true
    dirs.Push(path)
}

WatchHasExistingDir()
{
    for dir in WatchDirs()
        if DirExist(dir)
            return true
    return false
}

JoinWatchDirs(dirs, separator := "；")
{
    text := ""
    for dir in dirs
        text .= (text != "" ? separator : "") dir
    return text
}

WatchStatusText()
{
    if LocIsEnglish()
        return WatchStatusTextEnglish()
    enabled := ini.watchEnabled
    dirs := WatchDirs()
    if !enabled
        return "未启用。开启并保存后，登录 Windows 时会自动在后台监视。"
    if !dirs.Length
        return "已启用，但还没有添加要监视的文件夹。"
    valid := [], missing := []
    for dir in dirs
        if DirExist(dir)
            valid.Push(dir)
        else
            missing.Push(dir)
    if !valid.Length
        return "已启用，但监视文件夹不存在：" JoinWatchDirs(missing)
    if WatchIsRunning()
    {
        modeInfo := WatchModeInfo()
        modeLabel := ""
        autoText := ini.watchAuto ? ("自动解压：" WatchModeStatusText()) : ("发现后提示；确认后：" WatchModeStatusText())
        detail := "每 " WatchInterval() " 秒检查；" autoText
        if modeInfo.mode = "realtime"
        {
            modeLabel := "实时监视："
            detail := "目录变更立即触发，每 " WatchInterval() " 秒兜底扫描；" autoText
        }
        else if modeInfo.mode = "polling"
            modeLabel := "降级轮询（网络路径或事件通知不可用）："
        else if modeInfo.mode = "mixed"
        {
            modeLabel := "实时监视 + 降级轮询"
            if modeInfo.degraded.Length
                modeLabel .= "（降级：" JoinWatchDirs(modeInfo.degraded) "）"
            modeLabel .= "："
        }
        text := "运行中：" modeLabel JoinWatchDirs(valid) "（" detail "）"
        if missing.Length
            text .= "；忽略不存在的文件夹：" JoinWatchDirs(missing)
        progressText := WatchStatusProgressText()
        if progressText != ""
            text .= "；" progressText
        return text
    }
    return "已启用，但监视进程未运行。保存设置或重新登录后会启动。"
}

; 下载监视解压方式：1 = 静默后台（只关进度/结果窗口，不吞系统通知）；0 = 按右键「智能解压」正常流程展示界面。
WatchStatusTextEnglish()
{
    enabled := ini.watchEnabled
    dirs := WatchDirs()
    if !enabled
        return "Disabled. Enable and save to watch in the background on Windows sign-in."
    if !dirs.Length
        return "Enabled, but no folders have been added."
    valid := [], missing := []
    for dir in dirs
        if DirExist(dir)
            valid.Push(dir)
        else
            missing.Push(dir)
    if !valid.Length
        return "Enabled, but watched folders do not exist: " JoinWatchDirs(missing)
    if WatchIsRunning()
    {
        modeInfo := WatchModeInfo()
        modeLabel := ""
        autoText := ini.watchAuto ? ("Auto-extract: " WatchModeStatusText()) : ("Prompt when found; after confirmation: " WatchModeStatusText())
        detail := "check every " WatchInterval() " s; " autoText
        if modeInfo.mode = "realtime"
        {
            modeLabel := "Real-time watch: "
            detail := "directory changes trigger immediately, full fallback scan every " WatchInterval() " s; " autoText
        }
        else if modeInfo.mode = "polling"
            modeLabel := "Fallback polling (network path or event notifications unavailable): "
        else if modeInfo.mode = "mixed"
        {
            modeLabel := "Real-time watch + fallback polling"
            if modeInfo.degraded.Length
                modeLabel .= " (fallback: " JoinWatchDirs(modeInfo.degraded) ")"
            modeLabel .= ": "
        }
        text := "Running: " modeLabel JoinWatchDirs(valid) " (" detail ")"
        if missing.Length
            text .= "; ignoring missing folders: " JoinWatchDirs(missing)
        progressText := WatchStatusProgressText()
        if progressText != ""
            text .= "; " progressText
        return text
    }
    return "Enabled, but the watcher is not running. It will start after saving settings or signing in again."
}

WatchSilent()
{
    value := ini.watchSilent
    if value = ""
        return 1
    return Integer(value) ? 1 : 0
}

WatchModeName()
{
    if LocIsEnglish()
        return WatchSilent() ? "Silent background" : "Show extraction flow"
    return WatchSilent() ? "静默后台" : "展示解压流程"
}

WatchModeStatusText()
{
    if LocIsEnglish()
        return WatchSilent() ? "Silent background extraction (no progress/result windows)" : "Show extraction flow normally"
    return WatchSilent() ? "静默后台解压（不弹进度/结果窗口）" : "按正常流程展示解压流程"
}

; 下载监视系统通知独立开关：只由各自 ini 键决定，不受 watchSilent/resultNotify 影响。
; 读写前清掉跨进程缓存，避免同一秒内等长开关切换后监视进程仍读到旧值。
WatchNotifyEnabled(key)
{
    try IniText.Invalidate(ini.path)
    value := ini.Read(key, 1, "set")
    if value = ""
        return 1
    return Integer(value) ? 1 : 0
}

; 下载监视链路/进度显示独立开关（item 318）：只控制附加的链路与进度 UI；
; 默认 0（保守，不增加界面信息），写入后即时生效，不重启后台 watcher。
WatchShowChain()
{
    try IniText.Invalidate(ini.path)
    value := ini.Read("watchShowChain", 0, "set")
    if value = ""
        return 0
    return Integer(value) ? 1 : 0
}

WatchProgressEncode(text)
{
    return StrReplace(CacheEncode(String(text)), "|", "%7C")
}

WatchProgressDecode(text)
{
    return CacheDecode(StrReplace(String(text), "%7C", "|"))
}

WatchChainArrowText(chain)
{
    text := ""
    if chain
        for name in chain
            text .= (text != "" ? " → " : "") name
    return text
}

; 链路/进度文件由 watcher 进程在进入/离开嵌套层、复制和结束时原子更新；
; 设置页状态行与各项 UI 只读该文件，避免跨进程轮询解析日志。
WatchProgressWrite(active, phase, sourceName, currentName, layer, chain)
{
    if !WatchEnsureDir()
        return
    chainText := ""
    if chain
        for name in chain
            chainText .= (chainText != "" ? "|" : "") WatchProgressEncode(name)
    text := "version=1`n"
        . "active=" (active ? 1 : 0) "`n"
        . "phase=" phase "`n"
        . "source=" WatchProgressEncode(sourceName) "`n"
        . "current=" WatchProgressEncode(currentName) "`n"
        . "layer=" layer "`n"
        . "chain=" chainText "`n"
        . "updated=" FormatTime(A_Now, "yyyy-MM-dd HH:mm:ss") "`n"
    WatchWriteTextAtomic(WatchProgressPath(), text)
}

WatchProgressClear()
{
    try FileDelete(WatchProgressPath())
}

WatchProgressInfo()
{
    info := { active: false, phase: "", source: "", current: "", layer: 0, chain: [], updated: "" }
    if !WatchShowChain()
        return info
    path := WatchProgressPath()
    if !FileExist(path)
        return info
    try text := FileRead(path, "UTF-8")
    catch
        return info
    if SubStr(text, 1, 1) = Chr(0xFEFF)
        text := SubStr(text, 2)
    for line in StrSplit(text, "`n", "`r")
    {
        pos := InStr(line, "=")
        if !pos
            continue
        key := SubStr(line, 1, pos - 1), value := SubStr(line, pos + 1)
        if key = "active"
            info.active := Integer(value) != 0
        else if key = "phase"
            info.phase := value
        else if key = "source"
            info.source := WatchProgressDecode(value)
        else if key = "current"
            info.current := WatchProgressDecode(value)
        else if key = "layer"
            info.layer := Integer(value)
        else if key = "chain"
        {
            for part in StrSplit(value, "|")
                if part != ""
                    info.chain.Push(WatchProgressDecode(part))
        }
        else if key = "updated"
            info.updated := value
    }
    return info
}

WatchProgressText(info)
{
    if !info || !info.active
        return ""
    chainText := WatchChainArrowText(info.chain)
    if LocIsEnglish()
    {
        if info.phase = "copying"
            return "Copying outputs (chain " chainText ")"
        if info.phase = "finishing"
            return "Finishing extraction (chain " chainText ")"
        if info.layer > 1
            return "Extracting " info.current " (layer " info.layer ", from " info.source "; chain " chainText ")"
        return "Extracting " info.current " (layer 1; chain " chainText ")"
    }
    if info.phase = "copying"
        return "正在复制结果（链路 " chainText "）"
    if info.phase = "finishing"
        return "正在完成解压（链路 " chainText "）"
    if info.layer > 1
        return "正在解压 " info.current "（第 " info.layer " 层，来自 " info.source "；链路 " chainText "）"
    return "正在解压 " info.current "（第 1 层；链路 " chainText "）"
}

WatchSetTrayProgress(text)
{
    if !WatchService.ctx
        return
    if text != ""
        A_IconTip := WatchNotifySummary(text, 120)
    else
        A_IconTip := LocTr("SmartZip 下载监视")
}

WatchProgressPublish(phase, sourceName, currentName, layer, chain)
{
    if !WatchShowChain()
        return ""
    WatchProgressWrite(phase != "", phase, sourceName, currentName, layer, chain)
    info := { active: phase != "", phase: phase, source: sourceName, current: currentName, layer: layer, chain: chain }
    text := WatchProgressText(info)
    WatchSetTrayProgress(text)
    return text
}

WatchProgressEnd()
{
    WatchProgressClear()
    WatchSetTrayProgress("")
}

WatchStatusProgressText()
{
    if !WatchShowChain()
        return ""
    return WatchProgressText(WatchProgressInfo())
}

WatchIgnoreNotifyPath(path)
{
    if !path || !WatchService.ctx || !WatchService.ctx.ignoreNotifyKeys
        return
    WatchService.ctx.ignoreNotifyKeys[WatchPathKey(path)] := true
}

; 通知正文概要：单行、压缩空白并按需截断，确保失败原因不会把系统通知撑爆。
WatchNotifySummary(text, maxLen := 72)
{
    text := Trim(StrReplace(StrReplace(text, "`r", " "), "`n", " "))
    while InStr(text, "  ")
        text := StrReplace(text, "  ", " ")
    if maxLen > 0 && StrLen(text) > maxLen
        text := SubStr(text, 1, maxLen - 1) "…"
    return text
}

WatchInterval()
{
    value := Integer(ini.watchInterval || 15)
    return value < 3 ? 3 : (value > 3600 ? 3600 : value)
}

WatchStable()
{
    value := Integer(ini.watchStable || 15)
    return value < 3 ? 3 : (value > 3600 ? 3600 : value)
}

; 标记路径所在卷/监视目录当前不可用（网络盘或移动盘离线）时返回 true，
; 避免临时读不到路径就把有效标记误清，导致恢复后重复处理。
WatchPathUnavailable(path, dirs)
{
    if !path
        return false
    path := WatchNormalizePath(path)
    if RegExMatch(path, "^[a-zA-Z]:\\")
    {
        if !DirExist(SubStr(path, 1, 3))
            return true
    }
    else if SubStr(path, 1, 2) = "\\"
    {
        rest := SubStr(path, 3)
        pos := InStr(rest, "\")
        if pos && !DirExist("\\" SubStr(rest, 1, pos - 1))
            return true
    }
    low := WatchPathKey(path)
    for dir in dirs
        if dir.root && !dir.exists && WatchPathIsUnder(low, dir.root)
            return true
    return false
}

; 清理失效处理标记：源压缩包或产物路径已不存在（删除、挪走、改名）时移除对应标记；
; 旧版遗留的 skipped 状态新流程已不再产生，一并移除让新流程重新检查一次（失败会写回 failed）。
; 仍存在的源文件/产物保持不动，避免重复解压。返回移除的标记条数。
WatchPruneState(state)
{
    if !state || !state.items || !state.outputs
        return 0
    dirs := []
    for dir in WatchDirs()
        dirs.Push({ root: WatchPathKey(dir), exists: DirExist(dir) })
    removed := 0
    for key, item in state.items.Clone()
    {
        if item.status = "skipped"
        {
            state.items.Delete(key)
            removed++
            continue
        }
        path := item.path ? WatchNormalizePath(item.path) : ""
        if path && FileExist(path)
            continue
        if path && WatchPathUnavailable(path, dirs)
            continue
        state.items.Delete(key)
        removed++
    }
    for key, output in state.outputs.Clone()
    {
        path := output.path ? WatchNormalizePath(output.path) : ""
        if path && FileExist(path)
            continue
        if path && WatchPathUnavailable(path, dirs)
            continue
        state.outputs.Delete(key)
        removed++
    }
    return removed
}

WatchLoadState()
{
    state := { items: Map(), outputs: Map() }
    path := WatchStatePath()
    if !FileExist(path)
        return state
    try text := WithConfigFileLock(path, () => FileRead(path, "UTF-8"))
    catch
        return state
    for line in StrSplit(text, Chr(10), Chr(13))
    {
        fields := StrSplit(line, Chr(9))
        if fields.Length >= 6 && fields[1] = "item"
        {
            itemPath := WatchNormalizePath(CacheDecode(fields[2]))
            if itemPath
                state.items[WatchPathKey(itemPath)] := { path: itemPath, sig: fields[3], status: fields[4],
                    time: fields[5], output: CacheDecode(fields[6]) }
        }
        else if fields.Length >= 3 && fields[1] = "output"
        {
            outputPath := WatchNormalizePath(CacheDecode(fields[2]))
            if outputPath
                state.outputs[WatchPathKey(outputPath)] := { path: outputPath, time: fields[3] }
        }
    }
    return state
}

WatchSaveState(state)
{
    path := WatchStatePath()
    if !path || !WatchEnsureDir()
        return
    text := "version" Chr(9) "1" Chr(10)
    count := 0
    for key, item in state.items
    {
        count++
        if count > 5000
            continue
        text .= "item" Chr(9) CacheEncode(WatchNormalizePath(item.path)) Chr(9) item.sig Chr(9) item.status Chr(9) item.time Chr(9) CacheEncode(item.output) Chr(10)
    }
    count := 0
    for key, output in state.outputs
    {
        count++
        if count > 5000
            continue
        text .= "output" Chr(9) CacheEncode(WatchNormalizePath(output.path)) Chr(9) output.time Chr(10)
    }
    try WithConfigFileLock(path, () => WatchWriteStateAtomic(path, text))
    catch
    {
    }
}

WatchWriteStateAtomic(path, text)
{
    temp := path ".tmp." DllCall("GetCurrentProcessId", "UInt")
    try
    {
        file := FileOpen(temp, "w", "UTF-8")
        try file.Write(text)
        finally file.Close()
        FileMove(temp, path, 1)
    }
    catch
        try FileDelete(temp)
}

class WatchService
{
    static ctx := 0
    static mutex := 0
    static hidden := 0
    static cache := 0
    static stopped := false
    static trayPaused := false
    static scanRequested := false

    static Run()
    {
        if WatchIsRunning()
            return
        this.mutex := DllCall("CreateMutexW", "Ptr", 0, "Int", false, "Str", WatchMutexName(), "Ptr")
        if !this.mutex
            return
        if A_LastError = 183
        {
            DllCall("CloseHandle", "Ptr", this.mutex)
            this.mutex := 0
            return
        }

        sevenZipDir := RelativePath(ini.zipDir)
        if !sevenZipDir || !FileExist(sevenZipDir "\7z.exe") || !FileExist(sevenZipDir "\7zG.exe") || !FileExist(sevenZipDir "\7zFM.exe")
        {
            WatchLog("找不到 7-Zip，目录监视未启动")
            return
        }
        zip := SmartZip(sevenZipDir)
        if !zip.HasProp("7z") || !FileExist(zip.7z)
        {
            WatchLog("找不到 7-Zip，目录监视未启动")
            return
        }
        zip.setShow := true
        zip.guiShow := false

        this.hidden := Gui("-Caption +ToolWindow", "SmartZip 目录监视")
        this.hidden.OnEvent("Close", (*) => ExitApp(0))
        this.hidden.Show("Hide")

        this.ctx := { zip: zip, state: WatchLoadState(), seen: Map(), content: Map(), prompt: 0, notify: 0, change: 0,
            extracting: false, watchDirs: [], stableRetryUntil: 0,
            pendingRemoved: [], pendingArrived: [], notifyOverflow: false, notifyOverflowRoots: [],
            ignoreNotifyKeys: Map(), notified: Map() }
        ; 启动时先清理上次留下的失效标记（源文件/产物已不存在或旧版 skipped），
        ; 避免旧标记挡住同路径新文件；仍存在的产物继续保留，不会重复解压。
        this.PruneMissingState()
        WatchRecordsEnsureMigrated()
        WatchProgressClear()
        WatchWritePid()
        try
        {
            if FileExist(WatchLogPath()) && FileGetSize(WatchLogPath()) > 1048576
                FileDelete(WatchLogPath())
        }
        OnExit((*) => this.Cleanup())
        this.SetupTray()
        WatchLog("目录监视已启动")

        loop
        {
            if !ini.watchEnabled || UpdateLockActive()
                break
            try this.SyncNotify()
            catch as err
                WatchLog("实时监视初始化失败，已降级为轮询：" err.Message)
            if !this.trayPaused
            {
                try this.Tick()
                catch as err
                    WatchLog("监视异常：" err.Message)
            }
            this.WaitNext()
        }
        this.Cleanup()
    }

    ; 目录变更通知：每个本地监视目录一个 ReadDirectoryChangesW 重叠读取（目录句柄 + 事件句柄）。
    ; 除了唤醒扫描，还解析被移出/改名/新增的文件名，立即清理被挪走文件的处理标记，
    ; 这样文件在两次扫描之间快速挪出再挪回时，也不会因为旧标记（同名/同指纹）被跳过。
    ; 网络/UNC 路径或创建句柄失败时列入降级轮询。设置改动（目录/递归）时重建句柄。
    static SyncNotify()
    {
        dirs := []
        for dir in WatchDirs()
            if DirExist(dir)
                dirs.Push(WatchNormalizePath(dir))
        recursive := ini.watchRecursive ? 1 : 0
        key := recursive "|" JoinWatchDirs(dirs, "|")
        if !this.ctx.change
            this.ctx.change := { key: "", recursive: -1, handles: [], degraded: [] }
        notify := this.ctx.change
        if notify.key = key
            return
        this.CloseNotifyHandles(notify)
        notify.key := key
        notify.recursive := recursive
        maxHandles := 60
        for dir in dirs
        {
            if WatchIsNetworkPath(dir) || notify.handles.Length >= maxHandles
            {
                notify.degraded.Push(dir)
                continue
            }
            entry := this.OpenNotifyEntry(dir, recursive)
            if !entry
            {
                notify.degraded.Push(dir)
                continue
            }
            notify.handles.Push(entry)
        }
        this.WriteModeFile()
    }

    static OpenNotifyEntry(dir, recursive)
    {
        ; FILE_LIST_DIRECTORY=1, FILE_SHARE_READ|WRITE|DELETE=7, OPEN_EXISTING=3,
        ; FILE_FLAG_BACKUP_SEMANTICS=0x02000000 | FILE_FLAG_OVERLAPPED=0x40000000
        handle := DllCall("CreateFileW", "Str", dir, "UInt", 1, "UInt", 7, "Ptr", 0, "UInt", 3,
            "UInt", 0x42000000, "Ptr", 0, "Ptr")
        if !handle || handle = -1
            return 0
        event := DllCall("CreateEventW", "Ptr", 0, "Int", false, "Int", false, "Ptr", 0, "Ptr")
        if !event
        {
            DllCall("CloseHandle", "Ptr", handle)
            return 0
        }
        buf := Buffer(65536, 0)
        ovl := Buffer(3 * A_PtrSize + 8, 0)
        NumPut("Ptr", event, ovl, 2 * A_PtrSize + 8)
        entry := { path: dir, handle: handle, event: event, buf: buf, ovl: ovl, recursive: recursive }
        if !this.IssueNotifyRead(entry)
        {
            try DllCall("CloseHandle", "Ptr", handle)
            try DllCall("CloseHandle", "Ptr", event)
            return 0
        }
        return entry
    }

    static IssueNotifyRead(entry)
    {
        ; 重置 OVERLAPPED 的 Internal/InternalHigh/Offset 字段，保留 hEvent。
        NumPut("Ptr", 0, entry.ovl, 0)
        NumPut("Ptr", 0, entry.ovl, A_PtrSize)
        NumPut("UInt", 0, entry.ovl, 2 * A_PtrSize)
        NumPut("UInt", 0, entry.ovl, 2 * A_PtrSize + 4)
        DllCall("ResetEvent", "Ptr", entry.event)
        ; FILE_NOTIFY_CHANGE_FILE_NAME|DIR_NAME|SIZE|LAST_WRITE|CREATION = 0x5B
        ret := DllCall("ReadDirectoryChangesW", "Ptr", entry.handle, "Ptr", entry.buf.Ptr, "UInt", entry.buf.Size,
            "Int", entry.recursive, "UInt", 0x5B, "Ptr", 0, "Ptr", entry.ovl.Ptr, "Ptr", 0, "Int")
        if !ret
        {
            ; ERROR_IO_PENDING = 997 表示异步读取已经排队，正常。
            if A_LastError != 997
                return false
        }
        return true
    }

    static ReadNotifyChanges(entry)
    {
        bytes := 0
        ok := DllCall("GetOverlappedResult", "Ptr", entry.handle, "Ptr", entry.ovl.Ptr, "UInt*", &bytes := 0,
            "Int", false, "Int")
        if !ok
        {
            err := A_LastError
            if err = 996 ; ERROR_IO_INCOMPLETE：仍然在等待，保持原读取
                return true
            ; 缓冲区溢出（ERROR_NOTIFY_ENUM_DIR=1022）等：本次没有文件名可解析，
            ; 记下发生溢出的具体监视根目录，解压结束后只对该目录范围内的源标记重新评估，
            ; 不能误清其它监视目录（或其它路径）的标记。
            if (err = 1022) && this.ctx
            {
                this.ctx.notifyOverflow := true
                root := WatchPathKey(entry.path)
                foundRoot := false
                for oldRoot in this.ctx.notifyOverflowRoots
                    if oldRoot = root
                        foundRoot := true
                if root && !foundRoot
                    this.ctx.notifyOverflowRoots.Push(root)
            }
        }
        removed := [], arrived := []
        if ok
        {
            offset := 0
            while bytes >= 12 && offset >= 0 && offset + 12 <= bytes
            {
                next := NumGet(entry.buf, offset, "UInt")
                action := NumGet(entry.buf, offset + 4, "UInt")
                nameLen := NumGet(entry.buf, offset + 8, "UInt")
                if nameLen > 0 && offset + 12 + nameLen <= bytes
                {
                    rel := StrGet(entry.buf.Ptr + offset + 12, nameLen // 2, "UTF-16")
                    if rel
                    {
                        rel := StrReplace(rel, "/", "\")
                        full := WatchNormalizePath(RTrim(entry.path, "\") "\" RTrim(rel, "\"))
                        ; 1=ADDED, 2=REMOVED, 4=RENAMED_OLD_NAME, 5=RENAMED_NEW_NAME
                        if action = 2 || action = 4
                            removed.Push(full)
                        else if action = 1 || action = 5
                            arrived.Push(full)
                    }
                }
                if next = 0
                    break
                offset += next
            }
        }
        if removed.Length || arrived.Length
            this.InvalidateNotifyPaths(removed, arrived)
        return this.IssueNotifyRead(entry)
    }

    ; 解压阻塞期间由 RunCmd/Run7z 等待循环持续调用：及时读取已经到达的目录变更并重新发起重叠读取，
    ; 避免内核变更缓冲区溢出丢掉文件名；解析出的路径先入队，等当前解压完成后再统一清理标记和全量对账。
    static PumpNotify()
    {
        if !this.ctx || !this.ctx.extracting || !this.ctx.change
            return
        notify := this.ctx.change
        if !notify.handles || !notify.handles.Length
            return
        handles := notify.handles
        for item in handles
        {
            if DllCall("WaitForSingleObject", "Ptr", item.event, "UInt", 0, "UInt") = 0
            {
                if !this.ReadNotifyChanges(item)
                {
                    this.NotifyWaitFailed()
                    break
                }
            }
        }
    }

    ; 解压结束（或失败/等待分卷）后清空事件队列：批量清理移出/改名/同名新文件重新出现路径的标记，
    ; 并安排一次全量对账扫描，保证阻塞期间挪动过的文件仍会重新进入正常处理流程。
    static FlushNotifyEvents()
    {
        if !this.ctx || !this.ctx.state || this.ctx.extracting
            return
        removed := this.ctx.pendingRemoved
        arrived := this.ctx.pendingArrived
        overflow := this.ctx.notifyOverflow
        overflowRoots := this.ctx.notifyOverflowRoots
        this.ctx.pendingRemoved := []
        this.ctx.pendingArrived := []
        this.ctx.notifyOverflow := false
        this.ctx.notifyOverflowRoots := []
        if !removed.Length && !arrived.Length && !overflow
            return
        changedPaths := []
        if removed.Length || arrived.Length
            changedPaths := this.ApplyNotifyPaths(removed, arrived)
        overflowCleared := []
        if overflow
        {
            ; 缓冲区溢出来不及解析具体文件名：只清掉发生溢出的监视根目录下仍存在的源 item
            ; 标记和识别缓存，让下一轮全量扫描重新评估；其它监视目录（即使是同名文件）的
            ; 标记保持不动，仍存在的产物 output 标记也保留，避免解开的结果被重复处理。
            for key, item in this.ctx.state.items.Clone()
            {
                if !item.path || !FileExist(item.path)
                    continue
                pathKey := WatchPathKey(item.path)
                if this.ctx.ignoreNotifyKeys && this.ctx.ignoreNotifyKeys.Has(pathKey)
                    continue
                underOverflow := false
                for root in overflowRoots
                    if WatchPathIsUnder(pathKey, root)
                        underOverflow := true
                if !underOverflow
                    continue
                this.ctx.state.items.Delete(key)
                overflowCleared.Push(WatchNormalizePath(item.path))
            }
            for key, entry in this.ctx.seen.Clone()
            {
                if this.ctx.ignoreNotifyKeys && this.ctx.ignoreNotifyKeys.Has(key)
                    continue
                underOverflow := false
                for root in overflowRoots
                    if WatchPathIsUnder(key, root)
                        underOverflow := true
                if underOverflow
                    this.ctx.seen.Delete(key)
            }
            for key, entry in this.ctx.content.Clone()
            {
                if this.ctx.ignoreNotifyKeys && this.ctx.ignoreNotifyKeys.Has(key)
                    continue
                underOverflow := false
                for root in overflowRoots
                    if WatchPathIsUnder(key, root)
                        underOverflow := true
                if underOverflow
                    this.ctx.content.Delete(key)
            }
            WatchLog("目录变更通知缓冲区溢出，已安排全量对账: " JoinWatchDirs(overflowRoots, "；"))
        }
        if changedPaths.Length || overflowCleared.Length
        {
            WatchSaveState(this.ctx.state)
            detailPaths := []
            detailSeen := Map()
            for path in changedPaths
            {
                key := WatchPathKey(path)
                if !detailSeen.Has(key)
                    detailSeen[key] := true, detailPaths.Push(WatchNormalizePath(path))
            }
            for path in overflowCleared
            {
                key := WatchPathKey(path)
                if !detailSeen.Has(key)
                    detailSeen[key] := true, detailPaths.Push(path)
            }
            WatchLog("清理失效处理标记: 路径已移出/改名/同名新文件出现: " JoinWatchDirs(detailPaths, "；"))
        }
        ; 即使没有旧标记可清，也可能有新文件在解压期间进入等待区；立即唤醒下一轮扫描。
        this.scanRequested := true
    }

    ; 事件里发现了移出/改名/新增路径：源压缩包已不存在或已被替换的 item 标记立刻清掉，
    ; 移出/改名的产物 output 标记也清掉；仍存在的产物不会被误清（只有移出事件才清 output）。
    ; 所有匹配都按完整规范化路径精确进行，不会按文件名误伤其它目录的同名文件。
    ; 正在解压阻塞时只入队，由 FlushNotifyEvents 在当前解压结束后统一应用。
    static InvalidateNotifyPaths(removed, arrived)
    {
        if !this.ctx || !this.ctx.state
            return
        if this.ctx.extracting
        {
            for path in removed
                this.ctx.pendingRemoved.Push(path)
            for path in arrived
                this.ctx.pendingArrived.Push(path)
            return
        }
        changedPaths := this.ApplyNotifyPaths(removed, arrived)
        if changedPaths.Length
        {
            WatchSaveState(this.ctx.state)
            WatchLog("清理失效处理标记: 路径已移出/改名/同名新文件出现: " JoinWatchDirs(changedPaths, "；"))
        }
    }

    ; 清理路径标记并保存状态（提取自 InvalidateNotifyPaths，供即时事件与解压后队列共用）。
    ; 返回发生状态变化的完整路径列表，仅用于日志准确说明清理了哪些路径。
    static ApplyNotifyPaths(removed, arrived)
    {
        if !this.ctx || !this.ctx.state
            return []
        changedPaths := []
        changedSeen := Map()
        for rawPath in removed
        {
            path := WatchNormalizePath(rawPath)
            if !path
                continue
            key := WatchPathKey(path)
            ; 解压期间源文件自己改名成 .解压中 / 恢复原名 / 被 delSource 删除产生的事件
            ; 不能当成外部挪走，否则会把刚写入的完成/失败标记误清并造成重复触发。
            if this.ctx.ignoreNotifyKeys && this.ctx.ignoreNotifyKeys.Has(key)
                continue
            hit := false
            if this.ctx.state.items.Has(key)
                this.ctx.state.items.Delete(key), hit := true
            if this.ctx.state.outputs.Has(key)
                this.ctx.state.outputs.Delete(key), hit := true
            if this.ctx.seen && this.ctx.seen.Has(key)
                this.ctx.seen.Delete(key)
            if this.ctx.content && this.ctx.content.Has(key)
                this.ctx.content.Delete(key)
            if this.ctx.notified && this.ctx.notified.Has(key)
                this.ctx.notified.Delete(key)
            if hit && !changedSeen.Has(key)
                changedSeen[key] := true, changedPaths.Push(path)
        }
        for rawPath in arrived
        {
            path := WatchNormalizePath(rawPath)
            if !path
                continue
            key := WatchPathKey(path)
            if this.ctx.ignoreNotifyKeys && this.ctx.ignoreNotifyKeys.Has(key)
                continue
            hit := false
            ; 新文件出现在同一完整路径时不能旧 item 标记挡住；output 标记保持，防止重解产物目录里的压缩包。
            if this.ctx.state.items.Has(key)
                this.ctx.state.items.Delete(key), hit := true
            if this.ctx.seen && this.ctx.seen.Has(key)
                this.ctx.seen.Delete(key)
            if this.ctx.content && this.ctx.content.Has(key)
                this.ctx.content.Delete(key)
            if this.ctx.notified && this.ctx.notified.Has(key)
                this.ctx.notified.Delete(key)
            if hit && !changedSeen.Has(key)
                changedSeen[key] := true, changedPaths.Push(path)
        }
        return changedPaths
    }

    static CloseNotifyHandles(notify)
    {
        if !notify
            return
        if notify.handles
        {
            for item in notify.handles
            {
                try DllCall("CancelIoEx", "Ptr", item.handle, "Ptr", 0)
                try DllCall("CloseHandle", "Ptr", item.handle)
                try DllCall("CloseHandle", "Ptr", item.event)
            }
            notify.handles := []
        }
        notify.degraded := []
    }

    static WriteModeFile()
    {
        if !this.ctx || !this.ctx.change
            return
        if !WatchEnsureDir()
            return
        notify := this.ctx.change
        mode := notify.handles.Length = 0 ? "polling" : (notify.degraded.Length = 0 ? "realtime" : "mixed")
        degradedText := ""
        for dir in notify.degraded
            degradedText .= (degradedText != "" ? "|" : "") CacheEncode(dir)
        text := "version=1`nmode=" mode "`nrealtime=" notify.handles.Length "`npolling=" notify.degraded.Length "`ndegraded=" degradedText "`n"
        path := WatchModePath()
        temp := path ".tmp." DllCall("GetCurrentProcessId", "UInt")
        try
        {
            file := FileOpen(temp, "w", "UTF-8")
            try file.Write(text)
            finally file.Close()
            FileMove(temp, path, 1)
        }
        catch
            try FileDelete(temp)
    }

    static NotifyWaitFailed()
    {
        WatchLog("目录变更通知等待失败，自动降级为轮询")
        notify := this.ctx.change
        if !notify
            return
        this.CloseNotifyHandles(notify)
        notify.key := (ini.watchRecursive ? 1 : 0) "|" JoinWatchDirs(WatchDirs(), "|")
        for dir in WatchDirs()
            if DirExist(dir)
                notify.degraded.Push(RTrim(dir, "\"))
        this.WriteModeFile()
    }

    static SetupTray()
    {
        A_IconHidden := false
        TraySetIcon(this.TrayIconPath())
        A_IconTip := LocTr("SmartZip 下载监视")
        A_TrayMenu.Delete()
        A_TrayMenu.Add(LocTr("打开 SmartZip 设置"), (*) => this.OpenSettings())
        A_TrayMenu.Add(LocTr("暂停监视"), (*) => this.TogglePause())
        A_TrayMenu.Add(LocTr("立即扫描"), (*) => this.ScanNow())
        A_TrayMenu.Add()
        A_TrayMenu.Add(LocTr("退出下载监视"), (*) => ExitApp(0))
        A_TrayMenu.Default := LocTr("打开 SmartZip 设置")
        if WatchNotifyEnabled("watchNotifyStartup")
            TrayTip(LocTr("下载监视已启动"), LocTr("SmartZip 下载监视"), 1)
    }

    static TrayIconPath()
    {
        icon := RelativePath(ini.icon)
        if icon && FileExist(icon)
            return icon
        if FileExist(A_ScriptDir "\ico.ico")
            return A_ScriptDir "\ico.ico"
        return A_ScriptFullPath
    }

    static LaunchSettings()
    {
        exe := A_IsCompiled ? '"' A_ScriptFullPath '"' : '"' A_AhkPath '" "' A_ScriptFullPath '"'
        Run(exe, A_ScriptDir)
    }

    static OpenSettings()
    {
        try this.LaunchSettings()
    }

    static Record(item, result, reason := "", output := "", mode := "", chain := "")
    {
        SplitPath(item.path, &name)
        if mode = ""
            mode := WatchModeName()
        WatchAppendRecord(FormatTime(A_Now, "yyyy-MM-dd HH:mm:ss"), item.path, name, WatchSourceDir(item.path), result, reason, output, mode, chain)
    }

    ; 监视记录/详情里的完整链路：a.rar → b.rar → c.rar → 产物（只在 watchShowChain 开启时写入）。
    static ChainRecordText(chainLayers, outputPath := "")
    {
        text := WatchChainArrowText(chainLayers)
        if outputPath != ""
        {
            SplitPath(outputPath, &outName)
            if outName != ""
            {
                ; 失败时可能保留中间层压缩包作为产物，避免出现“b.zip → b.zip”的重复末项。
                lastLayer := chainLayers && chainLayers.Length ? chainLayers[chainLayers.Length] : ""
                if !lastLayer || StrLower(outName) != StrLower(lastLayer)
                    text .= (text != "" ? " → " : "") outName
            }
        }
        return text
    }

    static TogglePause()
    {
        this.trayPaused := !this.trayPaused
        A_TrayMenu.ToggleCheck(LocTr("暂停监视"))
        A_IconTip := this.trayPaused ? LocTr("SmartZip 下载监视（已暂停）") : LocTr("SmartZip 下载监视")
        TrayTip(this.trayPaused ? LocTr("已暂停扫描") : LocTr("已继续扫描"), LocTr("SmartZip 下载监视"), 1)
    }

    static ScanNow()
    {
        this.scanRequested := true
        if this.trayPaused
        {
            this.trayPaused := false
            A_TrayMenu.ToggleCheck(LocTr("暂停监视"))
            A_IconTip := LocTr("SmartZip 下载监视")
        }
        TrayTip(LocTr("正在扫描监视文件夹…"), LocTr("SmartZip 下载监视"), 1)
    }

    static WatchSettingsSignature()
    {
        return WatchInterval() "|" JoinWatchDirs(WatchDirs(), "|") "|" ini.watchAuto "|" WatchSilent()
            . "|" ini.watchRecursive "|" ini.watchStable "|" ini.watchEnabled
    }

    ; 尚未处理、正在等待稳定时间的文件距离可处理的剩余毫秒；没有时返回 -1。
    static PendingStableMs()
    {
        if !this.ctx || this.ctx.prompt
            return -1
        stableMs := WatchStable() * 1000
        now := A_TickCount
        earliest := -1
        for key, entry in this.ctx.seen
        {
            stateItem := this.ctx.state.items.Get(key, 0)
            if stateItem && stateItem.sig = entry.sig
            {
                if !(stateItem.status = "prompted" && ini.watchAuto)
                    continue
            }
            remaining := (entry.since + stableMs) - now
            if earliest < 0 || remaining < earliest
                earliest := remaining
        }
        return earliest
    }

    static WaitNext()
    {
        interval := Max(3, WatchInterval()) * 1000
        sig := this.WatchSettingsSignature()
        start := A_TickCount
        while true
        {
            if this.scanRequested || this.stopped || this.WatchSettingsSignature() != sig
                break
            now := A_TickCount
            remaining := interval - (now - start)
            if remaining <= 0
                break
            pending := this.trayPaused ? -1 : this.PendingStableMs()
            if pending != -1
            {
                if pending <= 0
                {
                    ; 稳定时间已到，立刻检查；若文件仍被占用等，短暂等待后再检查，避免忙等。
                    if this.ctx.stableRetryUntil > now
                    {
                        retryLeft := this.ctx.stableRetryUntil - now
                        if retryLeft < remaining
                            remaining := retryLeft
                    }
                    else
                    {
                        this.ctx.stableRetryUntil := now + 250
                        break
                    }
                }
                else if pending < remaining
                    remaining := pending
            }
            slice := Min(200, remaining)
            notify := this.ctx.change
            if !this.trayPaused && notify && notify.handles.Length
            {
                handles := notify.handles
                count := handles.Length
                buf := Buffer(A_PtrSize * count, 0)
                for i, item in handles
                    NumPut("Ptr", item.event, buf, (i - 1) * A_PtrSize)
                res := DllCall("WaitForMultipleObjects", "UInt", count, "Ptr", buf.Ptr, "Int", false, "UInt", slice, "UInt")
                if res < count
                {
                    ; WAIT_OBJECT_0 + 目录下标：读取变更明细、清理移出路径标记并立刻重新发起读取
                    item := handles[res + 1]
                    if !this.ReadNotifyChanges(item)
                        this.NotifyWaitFailed()
                    Sleep(10)
                    break
                }
                if res = 0xFFFFFFFF
                {
                    this.NotifyWaitFailed()
                    Sleep(10)
                    break
                }
                ; 等超时：Sleep 让 AHK 处理托盘菜单/关闭消息等消息队列
                Sleep(10)
            }
            else
                Sleep(slice)
        }
        this.scanRequested := false
    }

    static Cleanup()
    {
        if this.stopped
            return
        this.stopped := true
        try A_IconHidden := true
        if this.ctx
        {
            if this.ctx.prompt
                try this.ctx.prompt.gui.Destroy()
            if this.ctx.notify
                try this.ctx.notify.gui.Destroy()
            this.CloseNotifyHandles(this.ctx.change)
            this.ctx.change := 0
        }
        if this.hidden
            try this.hidden.Destroy()
        try FileDelete(WatchPidPath())
        try FileDelete(WatchModePath())
        WatchProgressClear()
        WatchLog("目录监视已停止")
        this.ctx := 0
    }

    static Tick()
    {
        dirs := []
        for dir in WatchDirs()
            if DirExist(dir)
                dirs.Push(WatchNormalizePath(dir))
        this.ctx.watchDirs := dirs
        ; 先应用上一轮目录事件队列/溢出对账（发生在非解压阻塞期时由这里统一清理），
        ; 再清理失效标记，保证后面检查产物目录和发现文件时用的是最新状态。
        this.FlushNotifyEvents()
        this.PruneMissingState()
        if !dirs.Length
            return
        ready := [], seenKeys := Map(), inProgressFound := []
        mode := ini.watchRecursive ? "R" : "F"
        for dir in dirs
        {
            loop files dir "\*.*", mode
            {
                path := WatchNormalizePath(A_LoopFileFullPath)
                if WatchIsInProgressPath(path)
                {
                    ; 上次异常中断遗留的 .解压中 文件：不当作新压缩包，稍后恢复原名再处理。
                    inProgressFound.Push(path)
                    continue
                }
                key := WatchPathKey(path)
                ; 多个监视目录可能互相嵌套或重复，同一文件本轮只识别一次，避免重复触发。
                if seenKeys.Has(key)
                    continue
                seenKeys[key] := true
                item := this.Candidate(path)
                if item
                    ready.Push(item)
            }
        }
        for markedPath in inProgressFound
            this.RecoverInProgressFile(markedPath)
        stale := []
        for key, entry in this.ctx.seen
            if !seenKeys.Has(key)
                stale.Push(key)
        for key in stale
            this.ctx.seen.Delete(key)
        staleContent := []
        for key, entry in this.ctx.content
            if !seenKeys.Has(key)
                staleContent.Push(key)
        for key in staleContent
            this.ctx.content.Delete(key)
        if this.ctx.notified
            for key, entry in this.ctx.notified.Clone()
                if !seenKeys.Has(key)
                    this.ctx.notified.Delete(key)
        if !ready.Length
            return
        if ini.watchAuto
        {
            ; 每条自动解压的「开始解压」toast 由 watchNotifyExtractStart 开关在 Process 中单独控制，
            ; 不再按 watchSilent 决定是否提示，也不再额外弹批量开始通知避免重复刷屏。
            for item in ready
                this.Process(item)
        }
        else
        {
            TrayTip(LocIsEnglish() ? (ready.Length " archives ready to extract") : ("发现 " ready.Length " 个可解压的压缩包"), LocTr("SmartZip 下载监视"), 1)
            this.ShowPrompt(ready)
        }
    }

    ; 已从监视目录移走/删除的源文件、已删除/挪走的产物目录都不再保留处理标记：
    ; 挪走后再放回按新文件重新处理，即使大小和修改时间与之前相同；仍存在的产物继续
    ; 由 output 标记排除，避免重复解压。监视目录或所在卷本身不可用（如网络盘离线）时保留状态。
    static PruneMissingState()
    {
        if !this.ctx || !this.ctx.state || this.ctx.extracting
            return
        removed := WatchPruneState(this.ctx.state)
        if removed
        {
            WatchSaveState(this.ctx.state)
            WatchLog("清理失效处理标记: " removed " 项")
        }
    }

    static Candidate(path)
    {
        path := WatchNormalizePath(path)
        if WatchIsInProgressPath(path)
            return 0
        SplitPath(path, &name, , &ext)
        ext := StrLower(ext)
        if this.TempFile(name, ext)
            return 0
        if this.UnderOutput(path)
            return 0
        knownName := this.ArchiveName(name, ext)
        ; 内容识别开关与右键「智能解压」一致：关闭 embeddedAuto 时仍兼容已知压缩后缀。
        if !knownName && (!this.ContentRecognitionEnabled() || this.ContentExcludedExt(ext))
            return 0
        vol := ArchiveDetect.Volumes(path)
        if !vol.isFirst || WatchPathKey(vol.first) != WatchPathKey(path)
            return 0
        if !vol.complete
            return 0

        key := WatchPathKey(path)
        sig := vol.signature
        item := this.ctx.state.items.Get(key, 0)
        if item
        {
            if item.sig = sig
            {
                ; 用户从「只提示」改为「自动解压」后，之前点过「稍后」的项应继续处理
                if item.status != "prompted" || !ini.watchAuto
                    return 0
                this.ctx.state.items.Delete(key)
            }
            else
                this.ctx.state.items.Delete(key)
        }

        if knownName
        {
            if !this.ctx.zip.IsArchiveFile(path)
                return 0
        }
        else
        {
            ; 非扩展名白名单文件按内容识别（与右键「智能解压」同一套判定）：
            ; 先做只读头部/尾部且带结构确认的快判；疑似内嵌包等稳定后再按需扫描一次并缓存。
            contentState := this.ContentState(path, sig)
            if contentState = "no"
                return 0
            if contentState = "pending"
            {
                entry := this.ctx.seen.Get(key, 0)
                now := A_TickCount
                if !entry || entry.sig != sig
                {
                    this.ctx.seen[key] := { sig: sig, since: now }
                    return 0
                }
                if (now - entry.since) < WatchStable() * 1000
                    return 0
                if this.FileLocked(path)
                    return 0
                if !this.ProbeContentArchive(path, sig)
                {
                    this.ctx.seen.Delete(key)
                    return 0
                }
                return { path: path, vol: vol, sig: sig }
            }
        }

        entry := this.ctx.seen.Get(key, 0)
        now := A_TickCount
        if !entry || entry.sig != sig
        {
            this.ctx.seen[key] := { sig: sig, since: now }
            return 0
        }
        if (now - entry.since) < WatchStable() * 1000
            return 0
        if this.FileLocked(path)
            return 0
        return { path: path, vol: vol, sig: sig }
    }

    ; 与右键「智能解压」一致：老配置缺 embeddedAuto 字段时按开启处理。
    static ContentRecognitionEnabled()
    {
        value := ini.embeddedAuto
        return value = "" ? true : (Integer(value) != 0)
    }

    ; 内容识别的排除后缀：已知压缩包扩展名仍走上方的 ArchiveName 白名单路径（照旧处理），
    ; 这里只限制“改扩展名/未知扩展名按内容识别”的场景，避免把数据/安装器/系统容器和
    ; Office/OpenDocument/EPUB 等文档容器当成压缩包自动解开。
    static ContentExcludedExt(ext)
    {
        static names := Map("docx", 1, "docm", 1, "dotx", 1, "dotm", 1,
            "xlsx", 1, "xlsm", 1, "xltx", 1, "xltm", 1,
            "pptx", 1, "pptm", 1, "potx", 1, "potm", 1, "ppsx", 1, "ppsm", 1,
            "odt", 1, "ods", 1, "odp", 1, "ott", 1, "ots", 1, "otp", 1,
            "epub", 1, "xps", 1, "oxps", 1,
            "dat", 1, "bin", 1, "msi", 1, "msp", 1, "mst", 1, "msu", 1,
            "exe", 1, "com", 1, "scr", 1, "dll", 1, "sys", 1, "drv", 1,
            "ocx", 1, "cpl", 1, "mui", 1, "img", 1, "iso", 1,
            "vhd", 1, "vhdx", 1, "vmdk", 1, "vdi", 1, "esd", 1, "swm", 1,
            "db", 1, "sqlite", 1, "sqlite3", 1, "db3", 1, "mdb", 1, "accdb", 1,
            "resource", 1, "resources", 1, "assets", 1, "cache", 1, "pdb", 1)
        return ext != "" && names.Has(StrLower(ext))
    }

    ; 内容识别快判（不整文件扫描）：yes=确认是压缩包，no=确认不是，pending=可能是内嵌包，
    ; 需等文件稳定后调用 ProbeContentArchive() 复用 EmbeddedArchive.Probe 按需探测。
    ; 结果按路径+指纹缓存在 this.ctx.content，文件没变化时下一轮不会重复读取。
    static ContentState(path, sig)
    {
        key := WatchPathKey(path)
        cache := this.ctx.content
        entry := cache.Get(key, 0)
        if entry && entry.sig = sig
            return entry.state
        state := "pending"
        if EmbeddedArchive.NativeAtZero(path)
            state := "yes"
        else if (EmbeddedArchive.NativeMagic(path) != "")
            state := "pending"
        else if this.ctx.zip.IsArchiveFile(path)
            state := "yes"
        cache[key] := { sig: sig, state: state }
        return state
    }

    static ProbeContentArchive(path, sig)
    {
        key := WatchPathKey(path)
        cache := this.ctx.content
        probe := EmbeddedArchive.Probe(path)
        archive := IsObject(probe) && probe.found
        cache[key] := { sig: sig, state: archive ? "yes" : "no" }
        return archive
    }

    static ArchiveName(name, ext)
    {
        cache := this.Config()
        if cache.ext.Has(ext)
            return true
        for pattern in cache.extExp
            if ext ~= "i)" pattern
                return true
        return name ~= "i)\.(?:part\d+\.rar|[r-z]\d\d|0\d{2,})$"
    }

    static Config()
    {
        stamp := ""
        try stamp := FileGetSize(ini.path) "|" FileGetTime(ini.path, "M")
        if this.cache && this.cache.stamp = stamp
            return this.cache
        extSet := Map(), extExp := []
        loop
        {
            value := ini.Read(A_Index, , "ext")
            if value = ""
                break
            extSet[StrLower(value)] := true
        }
        loop
        {
            value := ini.Read(A_Index, , "extExp")
            if value = ""
                break
            extExp.Push(value)
        }
        ; extForOpen 里的 ISO/APK 等也可以交给 7-Zip 解压，监视时一并识别
        loop
        {
            value := ini.Read(A_Index, , "extForOpen")
            if value = ""
                break
            extSet[StrLower(value)] := true
        }
        ; 7-Zip ZS 等分支的格式、以及旧配置没列出的 tgz/jar 等历史格式，
        ; 即使 ini 没列也要识别（与 IsArchiveExt 的内置列表一致）。
        for k in BuiltinArchiveExtensions()
            extSet[k] := true
        this.cache := { stamp: stamp, ext: extSet, extExp: extExp }
        return this.cache
    }

    static TempFile(name, ext)
    {
        static names := Map("crdownload", 1, "part", 1, "partial", 1, "download", 1, "downloading", 1,
            "tmp", 1, "temp", 1, "!qb", 1, "aria2", 1, "bc!", 1, "td", 1, "xltd", 1,
            "opdownload", 1, "filepart", 1, "sav", 1)
        if names.Has(ext)
            return true
        return name ~= "i)\.(?:crdownload|partial|download|opdownload)$"
    }

    static UnderOutput(path)
    {
        low := WatchPathKey(path)
        for key, output in this.ctx.state.outputs
            if low = key || WatchPathIsUnder(low, key)
                return true
        return false
    }

    static FileLocked(path)
    {
        try file := FileOpen(path, "r")
        catch
            return true
        try file.Close()
        return false
    }

    static ArchiveInfo(path)
    {
        out := this.ctx.zip.RunCmd('"' this.ctx.zip.7z '" l -slt -p "' path '"', "CP0", (num, line) => line Chr(10))
        code := this.ctx.zip.cmdExitCode
        info := { ok: false, code: code, encrypted: false, incomplete: false, invalid: false, missing: [] }
        for line in StrSplit(out, Chr(10), Chr(13))
        {
            if InStr(line, "Encrypted = +") || InStr(line, "Can not open encrypted archive") || InStr(line, "Wrong password")
                info.encrypted := true
            if InStr(line, "Unexpected end of archive")
                info.incomplete := true
            if RegExMatch(line, "Missing volume\s*:\s*(.+?)\s*$", &m)
            {
                info.incomplete := true
                name := Trim(m[1])
                if name && !this.HasName(info.missing, name)
                    info.missing.Push(name)
            }
            if InStr(line, "Can not open the file as archive") || InStr(line, "Cannot open the file as archive") || InStr(line, "Can't open as archive")
                info.invalid := true
        }
        info.ok := (code = 0) && !info.encrypted && !info.incomplete && !info.invalid
        return info
    }

    static HasName(names, name)
    {
        for value in names
            if StrLower(value) = StrLower(name)
                return true
        return false
    }

    static Process(item)
    {
        if this.ctx.extracting
            return
        if !item || !item.path || !FileExist(item.path) || DirExist(item.path)
            return
        silent := WatchSilent()
        modeName := WatchModeName()
        info := { encrypted: false, incomplete: false }
        result := { ok: false, reason: "", outputs: [], deleteFailures: [] }
        progress := 0
        outcome := ""
        failureReason := ""
        started := false
        ; 从列目录/预检到解压等待全程视为阻塞期：目录事件持续入队，结束后统一清理标记并全量对账。
        this.ctx.extracting := true
        try
        {
            info := this.ArchiveInfo(item.path)
            if info.incomplete
                outcome := "incomplete"
            else
            {
                ; 解压占用期间把源文件改名为“原名.解压中”，让用户一眼看到正在解压；
                ; 状态/标记仍以原路径管理，自己改名产生的事件由 ignoreNotifyKeys 屏蔽。
                progress := this.BeginInProgress(item)
                if progress
                {
                    this.ctx.ignoreNotifyKeys[WatchPathKey(progress.original)] := true
                    this.ctx.ignoreNotifyKeys[WatchPathKey(progress.marked)] := true
                    ; 立刻排空“改名为 .解压中”自己产生的事件并重新发起目录变更读取，
                    ; 保证进入解压阶段时目录通知始终处于监听状态，不丢期间的外部挪动事件。
                    this.DrainNotifyNow()
                }
                WatchLog("开始自动解压: " item.path)
                WatchLog("解压方式: " WatchModeStatusText())
                this.NotifyExtractStart(item)
                started := true
                result := this.Extract(progress ? progress.marked : item.path, item.path, item)

                if result.ok && !result.deleteFailures.Length
                    outcome := "done"
                else if result.ok
                {
                    ; 解压本身完成但删除源文件失败：不能假装完成，状态标记为 failed 并保留产物标记，
                    ; 记录失败原因与完整源路径，避免源文件残留却显示已解压。
                    outcome := "deleteFailed"
                    details := []
                    for failure in result.deleteFailures
                        details.Push(failure.file " / " failure.reason)
                    failureReason := "解压完成但删除源文件失败：" JoinWatchDirs(details, "；")
                }
                else if this.SplitVolumesIncompleteReason(result.reason)
                {
                    ; 嵌套解压出来的最终产物是缺卷的分卷之一：外层已正常解开，按跳过记录并保留
                    ; 源文件与分卷，不记为结构损坏，也不进入等待/无效重试。
                    outcome := "splitIncomplete"
                    failureReason := result.reason
                }
                else if this.IncompleteReason(result.reason)
                {
                    outcome := "waitIncomplete"
                    failureReason := result.reason
                }
                else
                {
                    ; 与右键「智能解压」一致：展示流程模式已按正常界面提示/等待手动输入，
                    ; 静默模式无法弹窗时如实记录失败原因；不再笼统记为「跳过」。
                    outcome := "failed"
                    failureReason := result.reason
                    if silent && info.encrypted && this.PasswordFailure(failureReason)
                        failureReason .= "（静默后台模式不弹出手动输入；可补充密码库/密码表，或关闭「静默后台解压」后重试）"
                }
            }
        }
        finally
        {
            ; 先恢复占用后缀（成功未删源/失败/删除失败都恢复原名），再排空这次改名/删除
            ; 自己产生的目录事件并统一应用，最后才解除忽略，避免把自己的改名当成外部移出。
            if progress
                this.RestoreInProgressSource(progress)
            this.DrainNotifyNow()
            this.ctx.extracting := false
            this.FlushNotifyEvents()
            ; 外层的 .解压中 与嵌套当前层改名/恢复/删除事件都已排空，统一清掉本轮忽略键。
            this.ctx.ignoreNotifyKeys := Map()
            WatchProgressEnd()
        }
        ; 等占用后缀恢复、目录事件处理完并解除忽略后再写入最终状态和记录，
        ; 这样用户/测试看到完成或失败标记后立即挪动源文件，事件不会被误忽略。
        ; 链路信息（仅 watchShowChain 开启时写入记录和通知摘要）。
        chainLayers := result.HasProp("chain") && result.chain ? result.chain : []
        if !chainLayers.Length
        {
            SplitPath(item.path, &itemName)
            chainLayers := [itemName]
        }
        chainText := ""
        if WatchShowChain()
            chainText := this.ChainRecordText(chainLayers, result.outputs.Length ? result.outputs[1] : "")
        if outcome = "incomplete"
        {
            this.Mark(item, "waiting")
            WatchLog("分卷还没到齐: " item.path)
            this.Record(item, "等待", "分卷还没到齐", "", modeName, chainText)
        }
        else if outcome = "done"
        {
            this.MarkDone(item, result.outputs)
            WatchLog("自动解压完成: " item.path)
            this.Record(item, "已解压", info.encrypted ? "加密压缩包已自动匹配密码" : "",
                result.outputs.Length ? result.outputs[1] : "", modeName, chainText)
        }
        else if outcome = "deleteFailed"
        {
            this.MarkDeleteFailed(item, result.outputs)
            WatchLog("自动解压完成但删除源文件失败: " item.path " / " failureReason)
            this.Record(item, "失败", failureReason, result.outputs.Length ? result.outputs[1] : "", modeName, chainText)
        }
        else if outcome = "waitIncomplete"
        {
            this.Mark(item, "waiting")
            WatchLog("解压时发现分卷未到齐，等待后重试: " item.path " / " failureReason)
            this.Record(item, "等待", failureReason, "", modeName, chainText)
        }
        else if outcome = "splitIncomplete"
        {
            ; 保留 failed 标记便于用户补齐分卷后“重试未完成项”，记录结果写“跳过”和明确原因。
            this.Mark(item, "failed")
            WatchLog("分卷不齐全，停止解压: " item.path " / " failureReason)
            this.Record(item, "跳过", failureReason, result.outputs.Length ? result.outputs[1] : "", modeName, chainText)
        }
        else if outcome = "failed"
        {
            this.Mark(item, "failed")
            WatchLog("自动解压失败: " item.path " / " failureReason)
            this.Record(item, "失败", failureReason, "", modeName, chainText)
        }
        if started
        {
            extractNotified := result.HasProp("extractNotified") && result.extractNotified
            copyNotified := result.HasProp("copyNotified") && result.copyNotified
            if !extractNotified
                this.NotifyExtractDone(item, outcome, failureReason, chainLayers)
            if !copyNotified && result.HasProp("copy") && IsObject(result.copy) && result.copy.attempted
                this.NotifyCopyDone(item, result.copy, chainLayers)
        }
    }

    ; 同一文件/同一指纹的一次自动解压任务最多只弹一次开始和一次完成 toast，
    ; 防止目录事件重复触发或状态竞态导致刷屏；文件移出/替换/恢复后清除记录。
    static NotifyOnce(item, phase)
    {
        if !this.ctx || !this.ctx.notified
            return true
        key := WatchPathKey(item.path)
        sig := item.sig
        entry := this.ctx.notified.Get(key, 0)
        if !entry || entry.sig != sig
        {
            entry := { sig: sig, started: false, done: false, copy: false }
            this.ctx.notified[key] := entry
        }
        if phase = "started"
        {
            if entry.started
                return false
            entry.started := true
        }
        else if phase = "copy"
        {
            if entry.copy
                return false
            entry.copy := true
        }
        else
        {
            if entry.done
                return false
            entry.done := true
        }
        return true
    }

    static NotifyExtractStart(item)
    {
        if !WatchNotifyEnabled("watchNotifyExtractStart")
            return
        if !this.NotifyOnce(item, "started")
            return
        SplitPath(item.path, &name)
        TrayTip((LocIsEnglish() ? "Extraction started: " : "开始解压：") WatchNotifySummary(name, 96), LocTr("SmartZip 下载监视"), 1)
    }

    ; 结束通知摘要里的链路行：只在开关开启且确实是嵌套链路（>1 层）时附带，绝不逐层弹通知。
    static NotifyChainLine(chainLayers)
    {
        if !WatchShowChain() || !chainLayers || !IsObject(chainLayers) || chainLayers.Length <= 1
            return ""
        return (LocIsEnglish() ? "Chain: " : "链路：") WatchNotifySummary(WatchChainArrowText(chainLayers), 120)
    }

    static NotifyExtractDone(item, outcome, failureReason, chainLayers := 0)
    {
        if !WatchNotifyEnabled("watchNotifyExtractDone")
            return
        if !this.NotifyOnce(item, "done")
            return
        SplitPath(item.path, &name)
        chainLine := this.NotifyChainLine(chainLayers)
        if LocIsEnglish()
        {
            if outcome = "done"
                summary := "Result: Success"
            else if outcome = "failed" || outcome = "deleteFailed"
                summary := "Result: Failed (" WatchNotifySummary(LocTr(failureReason ? failureReason : "未知原因")) ")"
            else
                summary := "Result: Incomplete (" WatchNotifySummary(LocTr(failureReason ? failureReason : "原因未知")) ")"
            body := "Extraction completed: " WatchNotifySummary(name, 96) Chr(10) summary
            if chainLine != ""
                body .= Chr(10) chainLine
            TrayTip(body, LocTr("SmartZip 下载监视"), 1)
            return
        }
        if outcome = "done"
            summary := "结果：成功"
        else if outcome = "failed" || outcome = "deleteFailed"
            summary := "结果：失败（" WatchNotifySummary(failureReason ? failureReason : "未知原因") "）"
        else
            summary := "结果：未完成（" WatchNotifySummary(failureReason ? failureReason : "原因未知") "）"
        body := "解压完成：" WatchNotifySummary(name, 96) Chr(10) summary
        if chainLine != ""
            body .= Chr(10) chainLine
        TrayTip(body, "SmartZip 下载监视", 1)
    }

    ; 下载监视分阶段通知：复制前触发「解压完成」（只反映解压阶段，不包含接下来的复制结果）。
    static NotifyWatchExtractStage(item, zip)
    {
        otherReason := ""
        otherFailureCount := 0
        for failure in zip.failures
        {
            isDeleteFailure := InStr(failure.reason, "删除源文件失败") ? true : false
            if !isDeleteFailure
                otherFailureCount++
            if !isDeleteFailure && !otherReason
                otherReason := failure.reason
        }
        reason := otherReason
        if !reason && zip.skips.Length
            reason := zip.skips[1].reason
        if !reason && zip.wasCancelled
            reason := "已取消解压或密码输入"
        if !reason && !zip.successCount
            reason := zip.failReason ? zip.failReason : "没有生成解压结果"
        outcome := "failed"
        if (zip.successCount > 0) && otherFailureCount = 0 && !zip.skips.Length && !zip.wasCancelled
            outcome := "done"
        else if this.SplitVolumesIncompleteReason(reason)
            outcome := "splitIncomplete"
        else if this.IncompleteReason(reason)
            outcome := "waitIncomplete"
        chain := zip.HasProp("watchChainLayers") ? zip.watchChainLayers : 0
        this.NotifyExtractDone(item, outcome, reason, chain)
    }

    ; 下载监视分阶段通知：复制结束后单独触发「复制完成」（成功/失败/取消/跳过如实写入结果行）。
    static NotifyWatchCopyStage(item, zip, failureStart)
    {
        state := ""
        if zip.copyWasCancelled
            state := "cancelled"
        else if zip.copyFailed
            state := "failed"
        else if zip.copySucceeded
            state := "done"
        else if zip.copyWasSkipped || zip.mojibakeSkippedCopy
            state := "skipped"
        if !state
            return
        reason := ""
        if failureStart >= 0
            for i, failure in zip.failures
                if (i > failureStart) && !reason
                    reason := failure.reason
        if state = "skipped" && !reason
            reason := zip.mojibakeSkippedCopy ? "检测到乱码，已跳过复制" : "结果仍是压缩包"
        chain := zip.HasProp("watchChainLayers") ? zip.watchChainLayers : 0
        this.NotifyCopyDone(item, { attempted: true, state: state, reason: reason, partialSkipped: zip.copyWasSkipped && zip.copySucceeded }, chain)
    }

    static NotifyCopyDone(item, copyInfo, chainLayers := 0)
    {
        if !WatchNotifyEnabled("watchNotifyExtractDone")
            return
        if !this.NotifyOnce(item, "copy")
            return
        SplitPath(item.path, &name)
        state := copyInfo.state
        reason := copyInfo.reason ? copyInfo.reason : ""
        chainLine := this.NotifyChainLine(chainLayers)
        if LocIsEnglish()
        {
            if state = "cancelled"
                summary := "Result: Cancelled"
            else if state = "failed"
                summary := "Result: Failed (" WatchNotifySummary(LocTr(reason ? reason : "未知原因")) ")"
            else if state = "skipped"
                summary := "Result: Skipped (" WatchNotifySummary(LocTr(reason ? reason : "结果仍是压缩包")) ")"
            else if reason != ""
                summary := "Result: Failed (" WatchNotifySummary(LocTr(reason)) ")"
            else if copyInfo.partialSkipped
                summary := "Result: Success (some results are still archives and were not copied)"
            else
                summary := "Result: Success"
            body := "Copy completed: " WatchNotifySummary(name, 96) Chr(10) summary
            if chainLine != ""
                body .= Chr(10) chainLine
            TrayTip(body, LocTr("SmartZip 下载监视"), 1)
            return
        }
        if state = "cancelled"
            summary := "结果：已取消"
        else if state = "failed"
            summary := "结果：失败（" WatchNotifySummary(reason ? reason : "未知原因") "）"
        else if state = "skipped"
            summary := "结果：已跳过（" WatchNotifySummary(reason ? reason : "结果仍是压缩包") "）"
        else if reason != ""
            summary := "结果：失败（" WatchNotifySummary(reason) "）"
        else if copyInfo.partialSkipped
            summary := "结果：成功（部分结果仍是压缩包，未复制）"
        else
            summary := "结果：成功"
        body := "复制完成：" WatchNotifySummary(name, 96) Chr(10) summary
        if chainLine != ""
            body .= Chr(10) chainLine
        TrayTip(body, "SmartZip 下载监视", 1)
    }

    ; 开始解压前把单个源文件临时改名为“原名.解压中”。分卷源文件不改名（改名会破坏
    ; 7-Zip 的分卷序号识别）；改名失败时保持原名继续解压，不影响正常流程。
    static BeginInProgress(item)
    {
        if !item || !item.path
            return 0
        src := WatchNormalizePath(item.path)
        if !FileExist(src) || DirExist(src)
            return 0
        if item.HasProp("vol") && item.vol && item.vol.kind != "single"
            return 0
        marked := src WatchInProgressSuffix()
        if FileExist(marked) || DirExist(marked)
        {
            WatchLog("跳过 .解压中 改名（目标已存在）: " marked)
            return 0
        }
        try FileMove(src, marked, 0)
        catch as err
        {
            WatchLog("源文件改名 .解压中 失败: " src " / " err.Message)
            return 0
        }
        if FileExist(marked) && !FileExist(src)
        {
            ShellNotifyRenamed(src, marked)
            return { original: src, marked: marked }
        }
        return 0
    }

    ; 去掉临时占用后缀：正常恢复原名；若原名已被新文件占用，则另存为保留扩展名的唯一名称，
    ; 不覆盖用户文件，也不留下 .解压中 残留。
    static RestoreInProgressSource(progress)
    {
        if !progress || !progress.marked
            return
        marked := progress.marked
        if !FileExist(marked) || DirExist(marked)
            return
        original := progress.original
        target := original
        if FileExist(target) || DirExist(target)
        {
            target := WatchUniqueRecoverPath(original)
            WatchLog("恢复源文件名时原名已存在，已另存为: " marked " -> " target)
        }
        try FileMove(marked, target, 0)
        catch as err
        {
            WatchLog("恢复源文件名失败: " marked " -> " target " / " err.Message)
            return
        }
        if FileExist(target)
        {
            WatchLog("恢复源文件名: " marked " -> " target)
            ShellNotifyRenamed(marked, target)
        }
    }

    ; 启动/扫描时发现上次异常中断遗留的 .解压中 文件：不当作新包，也不让它永久卡住；
    ; 恢复为原名（或唯一名称）并清掉旧标记/缓存，下一轮扫描按正常流程重新处理。
    static RecoverInProgressFile(markedPath)
    {
        if !this.ctx || !markedPath
            return false
        marked := WatchNormalizePath(markedPath)
        if !FileExist(marked) || DirExist(marked)
            return false
        original := WatchStripInProgressSuffix(marked)
        if !original || original = marked
            return false
        target := original
        if FileExist(target) || DirExist(target)
        {
            target := WatchUniqueRecoverPath(original)
            WatchLog("发现遗留 .解压中 文件且原名已存在，已另存为: " marked " -> " target)
        }
        try FileMove(marked, target, 0)
        catch as err
        {
            WatchLog("恢复遗留 .解压中 文件失败: " marked " / " err.Message)
            return false
        }
        if !FileExist(target)
        {
            WatchLog("恢复遗留 .解压中 文件未生效: " marked)
            return false
        }
        WatchLog("恢复遗留 .解压中 文件: " marked " -> " target)
        ShellNotifyRenamed(marked, target)
        changed := false
        for p in [marked, target]
        {
            key := WatchPathKey(p)
            if this.ctx.state && this.ctx.state.items.Has(key)
                this.ctx.state.items.Delete(key), changed := true
            if this.ctx.state && this.ctx.state.outputs.Has(key)
                this.ctx.state.outputs.Delete(key), changed := true
            if this.ctx.seen && this.ctx.seen.Has(key)
                this.ctx.seen.Delete(key)
            if this.ctx.content && this.ctx.content.Has(key)
                this.ctx.content.Delete(key)
            if this.ctx.notified && this.ctx.notified.Has(key)
                this.ctx.notified.Delete(key)
        }
        if changed
            WatchSaveState(this.ctx.state)
        return true
    }

    ; 在解除 extracting 之前把已经到达的目录事件读空（此时仍按阻塞期入队），
    ; 这样本次自己改名/恢复/删除源文件产生的事件会在 ignoreNotifyKeys 生效期间被处理，
    ; 不会拖到解压结束后才被当成外部移出而误清标记。
    static DrainNotifyNow()
    {
        if !this.ctx || !this.ctx.change
            return
        notify := this.ctx.change
        if !notify.handles || !notify.handles.Length
            return
        loop 4
        {
            found := false
            for item in notify.handles
            {
                if DllCall("WaitForSingleObject", "Ptr", item.event, "UInt", 0, "UInt") = 0
                {
                    found := true
                    if !this.ReadNotifyChanges(item)
                    {
                        this.NotifyWaitFailed()
                        return
                    }
                }
            }
            if !found
                break
            Sleep(5)
        }
    }

    static PasswordFailure(reason)
    {
        if !reason
            return false
        for text in ["密码库已锁定", "没有可用密码", "密码错误", "压缩包已加密", "需要密码", "加密包无可用密码"]
            if InStr(reason, text)
                return true
        return false
    }

    static IncompleteReason(reason)
    {
        for text in ["压缩包不完整", "缺少后续分卷", "缺少分卷", "Unexpected end of archive", "还没下载完"]
            if InStr(reason, text)
                return true
        return false
    }

    ; 嵌套解压结束后最终产物是缺卷的分卷：外层成功，但后续不再强行解压。
    static SplitVolumesIncompleteReason(reason)
    {
        return reason && InStr(reason, "分卷不齐全，停止解压") > 0
    }

    static Extract(path, originalPath := "", item := 0)
    {
        zip := this.ctx.zip
        silent := WatchSilent()
        zip.setShow := true
        ; 复用右键「智能解压」同一套完整流水线：自动改名避免冲突、密码库/密码表/字典、
        ; 嵌套和分卷、副本/整理规则全部一致。静默模式只通过 --notify=off 关闭界面；
        ; 展示流程模式不传静默参数，保留与右键相同的进度、密码提示和结果通知。
        args := ["x"]
        if silent
            args.Push("--notify=off", "--open-folder=off")
        args.Push(path)
        try zip.Init(args)
        catch as err
            return { ok: false, reason: "无法启动解压：" err.Message, outputs: [], deleteFailures: [], copy: 0, extractNotified: false, copyNotified: false, chain: [] }
        ; .解压中 只是磁盘占用后缀：输出文件夹名、扩展名识别与冲突编号按原始源路径计算。
        zip.sourceAliasPath := originalPath ? originalPath : ""
        zip.WatchAliasRegister(originalPath ? originalPath : path, path)
        zip.setShow := true
        zip.guiShow := false
        ; 静默模式不能弹密码库解锁窗口；展示流程模式可像右键一样解锁/提示。
        zip.watchVaultPrompt := false
        ; 开启复制时，复制包装器会在解压完成/复制完成两个阶段分别触发通知。
        zip.watchNotifyItem := item
        zip.watchNotifyExtract := false
        zip.watchNotifyCopy := false
        zip.watchCopyFailureStart := 0
        ; 下载监视链路/进度与嵌套当前层 .解压中 标记由 SmartZip 实例在执行期维护。
        zip.WatchPrepare(originalPath ? originalPath : path, path)
        try zip.Exec()
        catch as err
        {
            zip.WatchCleanup()
            return { ok: false, reason: "解压异常：" err.Message, outputs: [], deleteFailures: [], copy: 0, extractNotified: zip.watchNotifyExtract, copyNotified: zip.watchNotifyCopy, chain: zip.watchChainLayers.Clone() }
        }
        zip.WatchCleanup()
        ; 嵌套续解会删除中间层压缩包，只保留仍然存在的最终产物路径；
        ; 开启「复制成功后删除原解压结果」时产物已按设置删除，但仍记录原产物路径供监视记录显示。
        outputs := []
        notifiedDirs := Map()
        for out in zip.outputs
        {
            normalized := WatchNormalizePath(out)
            if FileExist(normalized)
            {
                outputs.Push(normalized)
                ShellNotifyCreated(normalized, false)
                SplitPath(normalized, , &outDir)
                if outDir
                {
                    dirKey := StrLower(outDir)
                    if !notifiedDirs.Has(dirKey) && DirExist(outDir)
                    {
                        notifiedDirs[dirKey] := true
                        ShellNotifyChange(0x00001000, outDir) ; SHCNE_UPDATEDIR
                    }
                }
            }
            else if zip.HasProp("deletedAfterCopy") && zip.deletedAfterCopy.Has(out)
                outputs.Push(normalized)
        }
        deleteFailures := zip.HasProp("sourceDeleteFailures") ? zip.sourceDeleteFailures : []
        ; 下载监视分阶段通知的兜底信息（正常复制路径已在复制包装器前后分别触发）。
        copyInfo := { enabled: zip.copyTo ? true : false, attempted: false, state: "", reason: "", partialSkipped: false }
        if zip.copyTo
        {
            if zip.copyWasCancelled
                copyInfo.state := "cancelled"
            else if zip.copyFailed
                copyInfo.state := "failed"
            else if zip.copySucceeded
                copyInfo.state := "done"
            else if zip.copyWasSkipped || zip.mojibakeSkippedCopy
                copyInfo.state := "skipped"
            copyInfo.attempted := copyInfo.state != ""
            copyInfo.partialSkipped := zip.copyWasSkipped && zip.copySucceeded
        }
        otherReason := ""
        otherFailureCount := 0
        for failure in zip.failures
        {
            isDeleteFailure := false
            if InStr(failure.reason, "删除源文件失败")
                isDeleteFailure := true
            if !isDeleteFailure
                otherFailureCount++
            if !isDeleteFailure && !otherReason
                otherReason := failure.reason
        }
        reason := ""
        if otherReason
            reason := otherReason
        else if zip.skips.Length
            reason := zip.skips[1].reason
        else if zip.wasCancelled
            reason := "已取消解压或密码输入"
        else if !zip.successCount
            reason := zip.failReason ? zip.failReason : "没有生成解压结果"
        if copyInfo.state = "failed"
            copyInfo.reason := otherReason ? otherReason : reason
        else if copyInfo.state = "skipped" && !copyInfo.reason
            copyInfo.reason := zip.mojibakeSkippedCopy ? "检测到乱码，已跳过复制" : "结果仍是压缩包"
        ok := (zip.successCount > 0) && otherFailureCount = 0 && !zip.skips.Length && !zip.wasCancelled
        return { ok: ok, reason: reason, outputs: outputs, deleteFailures: deleteFailures, copy: copyInfo,
            extractNotified: zip.watchNotifyExtract, copyNotified: zip.watchNotifyCopy,
            chain: zip.HasProp("watchChainLayers") && zip.watchChainLayers ? zip.watchChainLayers.Clone() : [] }
    }

    static Mark(item, status)
    {
        p := WatchNormalizePath(item.path)
        this.ctx.state.items[WatchPathKey(p)] := { path: p, sig: item.sig, status: status,
            time: FormatTime(A_Now, "yyyy-MM-dd HH:mm:ss"), output: "" }
        WatchSaveState(this.ctx.state)
    }

    static MarkDone(item, outputs)
    {
        p := WatchNormalizePath(item.path)
        this.ctx.state.items[WatchPathKey(p)] := { path: p, sig: item.sig, status: "done",
            time: FormatTime(A_Now, "yyyy-MM-dd HH:mm:ss"), output: outputs.Length ? outputs[1] : "" }
        for out in outputs
            this.AddOutputRoot(out)
        WatchSaveState(this.ctx.state)
    }

    static MarkDeleteFailed(item, outputs)
    {
        p := WatchNormalizePath(item.path)
        this.ctx.state.items[WatchPathKey(p)] := { path: p, sig: item.sig, status: "failed",
            time: FormatTime(A_Now, "yyyy-MM-dd HH:mm:ss"), output: outputs.Length ? outputs[1] : "" }
        for out in outputs
            this.AddOutputRoot(out)
        WatchSaveState(this.ctx.state)
    }

    static AddOutputRoot(path)
    {
        path := WatchNormalizePath(path)
        if !path || !FileExist(path)
            return
        low := WatchPathKey(path)
        for dir in this.ctx.watchDirs
        {
            root := WatchPathKey(dir)
            if !root || WatchPathIsUnder(root, low)
                return
        }
        this.ctx.state.outputs[low] := { path: path, time: FormatTime(A_Now, "yyyy-MM-dd HH:mm:ss") }
    }

    static ShowPrompt(items)
    {
        if this.ctx.prompt || this.ctx.extracting
            return
        if LocIsEnglish()
        {
            g := Gui("+AlwaysOnTop -MinimizeBox", "SmartZip - Ready to extract")
            g.SetFont("s10")
            g.AddText(PopupStyle.TextOptions("w540"), "New archives are ready to extract in watched folders:")
            g.AddEdit("w540 h120 ReadOnly", this.PromptText(items))
            extract := g.AddButton("w120 Default", "Extract now")
            later := g.AddButton("w120", "Later")
        }
        else
        {
            g := Gui("+AlwaysOnTop -MinimizeBox", "SmartZip - 发现可解压的文件")
            g.SetFont("s10")
            g.AddText(PopupStyle.TextOptions("w540"), "监视文件夹里有下载完成、可以解压的内容：")
            g.AddEdit("w540 h120 ReadOnly", this.PromptText(items))
            extract := g.AddButton("w120 Default", "立即解压")
            later := g.AddButton("w120", "稍后")
        }
        this.ctx.prompt := { gui: g, items: items }
        extract.OnEvent("Click", (*) => this.PromptExtract())
        later.OnEvent("Click", (*) => this.PromptLater())
        g.OnEvent("Close", (*) => this.PromptLater())
        PopupStyle.Apply(g)
        g.Show("w580 h260 Center")
    }

    static PromptText(items)
    {
        text := ""
        for index, item in items
        {
            if index > 12
            {
                text .= "……另有 " (items.Length - 12) " 项"
                break
            }
            SplitPath(item.path, &name)
            text .= (index > 1 ? Chr(10) : "") index ". " name
        }
        return text
    }

    static PromptExtract()
    {
        prompt := this.ctx.prompt
        if !prompt
            return
        this.ctx.prompt := 0
        PopupStyle.Forget(prompt.gui)
        try prompt.gui.Destroy()
        for item in prompt.items
            this.Process(item)
    }

    static PromptLater()
    {
        prompt := this.ctx.prompt
        if !prompt
            return
        this.ctx.prompt := 0
        PopupStyle.Forget(prompt.gui)
        try prompt.gui.Destroy()
        for item in prompt.items
        {
            this.Mark(item, "prompted")
            this.Record(item, "已提示", "已选择稍后")
        }
        WatchLog("已提示，稍后手动处理: " prompt.items.Length " 项")
    }

    static Notify(title, text)
    {
        if this.ctx.notify
        {
            PopupStyle.Forget(this.ctx.notify.gui)
            try this.ctx.notify.gui.Destroy()
        }
        g := Gui("+AlwaysOnTop -MinimizeBox", title)
        g.SetFont("s10")
        g.AddText(PopupStyle.TextOptions("w520"), text)
        ok := g.AddButton("w100 Default", LocTr("知道了"))
        this.ctx.notify := { gui: g }
        ok.OnEvent("Click", (*) => this.CloseNotify())
        g.OnEvent("Close", (*) => this.CloseNotify())
        PopupStyle.Apply(g)
        g.Show("w560 Center")
    }

    static CloseNotify()
    {
        if !this.ctx || !this.ctx.notify
            return
        PopupStyle.Forget(this.ctx.notify.gui)
        try this.ctx.notify.gui.Destroy()
        this.ctx.notify := 0
    }
}

;读取 exe 的版本资源字符串（AHK 的 FileGetVersion 只给数字，识别不了 "26.05 ZS v1.5.7 R1"）
ZipVersionString(path)
{
    static cache := Map()
    key := StrLower(path)
    if cache.Has(key)
        return cache[key]
    result := ""
    try
    {
        size := DllCall("version\GetFileVersionInfoSizeW", "Str", path, "UInt*", &zero := 0, "UInt")
        if size
        {
            buf := Buffer(size, 0)
            if DllCall("version\GetFileVersionInfoW", "Str", path, "UInt", 0, "UInt", size, "Ptr", buf, "Int")
            {
                if DllCall("version\VerQueryValueW", "Ptr", buf, "Str", "\VarFileInfo\Translation", "Ptr*", &trans := 0, "UInt*", &transLen := 0, "Int")
                {
                    loop transLen // 4
                    {
                        lang := NumGet(trans, (A_Index - 1) * 4, "UShort")
                        page := NumGet(trans, (A_Index - 1) * 4 + 2, "UShort")
                        sub := Format("\StringFileInfo\{:04x}{:04x}\FileVersion", lang, page)
                        if DllCall("version\VerQueryValueW", "Ptr", buf, "Str", sub, "Ptr*", &val := 0, "UInt*", &valLen := 0, "Int") && valLen > 0
                        {
                            result := StrGet(val, valLen, "UTF-16")
                            break
                        }
                    }
                }
            }
        }
    }
    cache[key] := result
    return result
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
        if !IniText.Has(ini.path, section, 1)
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

; 无头 info 命令：输出环境/版本/7-Zip/配置位置等安全元数据（不读密码库内容，不输出敏感配置值）。
CliInfo(argsArr)
{
    resultPath := ""
    i := 2
    while i <= argsArr.Length
    {
        arg := argsArr[i]
        if SubStr(arg, 1, 9) = "--result="
        {
            value := SubStr(arg, 10)
            SplitPath(value, , &parent, &ext)
            if !(value ~= 'i)^(?:[a-z]:\\|\\\\)[^"`r`n]*$') || ext != "json" || !DirExist(parent) || FileExist(value)
            {
                try FileAppend("SmartZip: --result 需要尚不存在的 .json 绝对路径，且父目录须已存在。`n", "**", "UTF-8-RAW")
                return 2
            }
            resultPath := value
        }
        else
        {
            try FileAppend("SmartZip: info 不接受位置参数或无效参数：" arg "`n", "**", "UTF-8-RAW")
            return 2
        }
        i++
    }
    zipDir := RelativePath(ini.zipDir)
    sevenZipExe := zipDir ? zipDir "\7z.exe" : ""
    sevenZipExists := sevenZipExe != "" && FileExist(sevenZipExe)
    sevenZipVersion := sevenZipExists ? ZipVersionString(sevenZipExe) : ""
    bundledExe := A_ScriptDir "\7-zip\7z.exe"
    bundledVersion := FileExist(bundledExe) ? ZipVersionString(bundledExe) : ""
    vaultProtected := false
    try vaultProtected := PasswordVault.HasSection(PasswordVault.SourceText())
    json := '{"version":' CliJsonString(MainVersion)
        . ',"build":' buildVersion
        . ',"buildTime":' CliJsonString(buileTime)
        . ',"app":' CliJsonString(app)
        . ',"executable":' CliJsonString(A_IsCompiled ? A_ScriptFullPath : A_AhkPath)
        . ',"scriptPath":' CliJsonString(A_ScriptFullPath)
        . ',"scriptDir":' CliJsonString(A_ScriptDir)
        . ',"iniPath":' CliJsonString(ini.path)
        . ',"iniExists":' (FileExist(ini.path) ? "true" : "false")
        . ',"sevenZipDir":' CliJsonString(zipDir)
        . ',"sevenZipExe":' CliJsonString(sevenZipExe)
        . ',"sevenZipExists":' (sevenZipExists ? "true" : "false")
        . ',"sevenZipVersion":' CliJsonString(sevenZipVersion)
        . ',"bundledSevenZipVersion":' CliJsonString(bundledVersion)
        . ',"vaultProtected":' (vaultProtected ? "true" : "false")
        . ',"resultVersion":1'
        . ',"commands":["x","a","copy","t","list","plan","info","detect","xhere","preview","xc","xto","o"]'
        . ',"headlessCommands":["x","a","copy","t","list","plan","info","detect","xhere"]}'
    try FileAppend(json "`n", "*", "UTF-8")
    if resultPath
    {
        temp := resultPath ".tmp." DllCall("GetCurrentProcessId", "UInt")
        try
        {
            out := FileOpen(temp, "w", "UTF-8-RAW")
            try out.Write(json "`n")
            finally out.Close()
            FileMove(temp, resultPath, 0)
        }
        catch as err
        {
            try FileAppend("SmartZip: 无法写入结果文件：" err.Message "`n", "**", "UTF-8-RAW")
            return 3
        }
        finally
        {
            if FileExist(temp)
                try FileDelete(temp)
        }
    }
    return 0
}

CliJsonString(value)
{
    if value = ""
        return '""'
    escaped := StrReplace(StrReplace(value, '\', '\\'), '"', '\"')
    text := '"'
    for char in StrSplit(escaped)
        text .= Ord(char) < 32 ? Format("\u{:04X}", Ord(char)) : char
    return text '"'
}

