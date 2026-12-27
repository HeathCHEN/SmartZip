; SmartZip 流程分区（EntryAndCli.ahk）：由 SmartZip.ahk 的 class SmartZip 通过 #Include 组成。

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
        ; 下载监视进程在调用 Exec 前已持有全局解压锁；此时 Exec 不再重复获取。
        this.extractionLockHeld := false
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
        {
            try FileAppend("SmartZip: 缺少输入路径。用法：SmartZip.exe <x|xhere|xto|plan|list|detect|...> [选项] <文件路径>`n", "**", "UTF-8-RAW")
            ExitApp(2)
        }

        interactiveCodePage := argsArr[1] = "xc"
        if interactiveCodePage
            argsArr.RemoveAt(1)
        if !argsArr.Length
        {
            try FileAppend("SmartZip: 缺少输入路径。用法：SmartZip.exe xc [选项] <文件路径>`n", "**", "UTF-8-RAW")
            ExitApp(2)
        }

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
            if DirExist(i) && (this.to = "x" || this.to = "xto" || this.to = "xhere")
            {
                ; 解压命令不接受文件夹作为压缩包输入；保留路径交给 Unzip 给出结构化失败原因。
                this.arr.Push(i)
            }
            else if FileExist(i)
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
        {
            try FileAppend("SmartZip: 缺少输入路径或输入路径不存在。`n", "**", "UTF-8-RAW")
            ExitApp(2)
        }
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
        this.outputOwners := Map()
        this.keepOutputNames := Map()
        this.activeRootId := 0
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
        this.passProbeEnabled := 1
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
        this.outputOwners := Map()
        this.keepOutputNames := Map()
        this.activeRootId := 0
        this.usedPasses := []
        this.passwordCountsDirty := false
        this.resultPasswords := Map()
        this.taskPassword := ""
        this.taskPasswords := []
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
        extractionLock := 0
        try
        {
            ; 所有主动智能解压（含多选由父进程统一持有）共享同一把全局解压锁；
            ; 多选并行子进程（--sz-report 子任务）由父进程持锁，不再重复加锁；监视进程在 Exec 前已持锁。
            childTask := this.HasOwnProp("childReportPath") && this.childReportPath != ""
            if this.to = "x" && !this.worker && !childTask && !(this.HasOwnProp("extractionLockHeld") && this.extractionLockHeld)
            {
                extractionLock := TryAcquireExtractionLock()
                if !extractionLock
                {
                    if !this.SilentMode()
                        try this.ShowPrepStatus("其他解压任务正在进行，等待完成…")
                    extractionLock := AcquireExtractionLock()
                    try this.ClosePrepStatus()
                }
                if !extractionLock
                    throw Error("无法获取全局解压互斥锁")
            }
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
            friendly := this.FriendlyExecutionError(err)
            this.AddFailure("", friendly)
            executionError := friendly
        }
        finally
        {
            try
            {
                try PreviewCacheCleanupTemp(true)
                this.ClosePrepStatus()
                this.FinishTask()
            }
            finally
            {
                if extractionLock
                    ReleaseExtractionLock(extractionLock)
            }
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
        writeCode := WriteResultFileAtomic(path, report, "任务结果")
        if writeCode
            return writeCode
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

    JsonString(value) => JsonEscape(value)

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
            ; 缺卷/空卷/找不到第一卷都无法启动解压任务，按阻塞组统计，不能静默按可执行成功计划。
            groupBlocked := !group.firstExists || group.missing.Length || group.zero.Length
            if !groupBlocked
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
                . ',"expectedTasks":' (groupBlocked ? 0 : 1) '}')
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
            vol := ArchiveDetect.GroupInfo(path)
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
            . ',"sfx":' (item.sfx ? "true" : "false")
            . ',"sfxStub":' this.JsonString(item.sfxStub)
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

        if this.parallel > 0
            maxParallel := Min(this.parallel, jobs.Length)
        else
        {
            cores := 1
            envCores := EnvGet("NUMBER_OF_PROCESSORS")
            if IsInteger(envCores)
                cores := Integer(envCores)
            maxParallel := Min(Min(Max(1, cores), 8), jobs.Length)
        }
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

    WriteJsonResultFile(path, text) => WriteResultFileAtomic(path, text)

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

