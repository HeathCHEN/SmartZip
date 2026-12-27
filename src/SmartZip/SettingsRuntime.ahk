; SmartZip 流程分区（SettingsRuntime.ahk）：由 SmartZip.ahk 的 class SmartZip 通过 #Include 组成。

    LoadUnzipSettings()
    {
        settingsStage := this.StageBegin("读取配置")
        this.autoAddPass := ini.autoAddPass
        this.dynamicPassSort := ini.dynamicPassSort
        this.test := ini.test
        this.partSkip := ini.partSkip
        this.delSource := ini.delSource
        this.delWhenHasPass := ini.delWhenHasPass
        this.delIntermediate := IniIntDefault("delIntermediate", 1) != 0
        this.nesting := ini.nesting
        this.nestingMuilt := ini.nestingMuilt
        this.extractToSameNameFolder := ini.extractToSameNameFolder = "1"
        this.extractPrecheck := IniIntDefault("extractPrecheck", 1)
        ; 旧配置没有这个字段时按开启处理（延续已交付的自动识别行为）。
        this.embeddedAuto := IniIntDefault("embeddedAuto", 1)
        this.succesSpercent := ini.successPercent
        this.autoRemovePass := ini.autoRemovePass
        this.passProbeEnabled := IniIntDefault("passProbeEnabled", 1) != 0
        this.passProbe := IniIntDefault("passProbe", 1)
        this.passProbeThreads := Max(0, Integer(ini.passProbeThreads || 0))
        this.passDictFile := RelativePath(ini.passDictFile || "")
        this.parallel := Max(0, Integer(ini.parallel || 0))
        this.copyTo := Integer(ini.copyTo || 0)
        this.copyToDir := RelativePath(ini.copyToDir || "")
        this.delAfterCopy := IniIntDefault("delAfterCopy", 0)
        this.copyCancelCleanup := IniIntDefault("copyCancelCleanup", 1)
        this.resultNotify := IniIntDefault("resultNotify", 1)
        this.openFolderAfter := IniIntDefault("openFolderAfter", 0)
        this.winrarFallback := IniIntDefault("winrarFallback", 1)
        this.winrarDir := RelativePath(ini.winrarDir || "")
        this.bsdtarFallback := IniIntDefault("bsdtarFallback", 1)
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
        this.mojibakeFix := IniIntDefault("mojibakeFix", 1)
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

        this.excludeRulesUse := useRules
        this.excludeRulesExtra := options.excludes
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
        ; 若此前已在本窗口取消过密码库解锁（例如取消 r2 缓存解锁），保留已提示状态，避免同一解锁框再次弹出。
        if !this.HasOwnProp("vaultPrompted")
            this.vaultPrompted := false
        if !this.vaultProtected
            this.LoadTaskPasswords(ReadPasswordSection(ini.path))
    }

