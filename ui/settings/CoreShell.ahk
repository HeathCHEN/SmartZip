; 设置页后端分区（CoreShell.ahk）：SmartZip 设置窗口对应页面/功能的 AHK 桥接逻辑。
; 由 ui/SettingsPanel.ahk 的 class SettingsPanel 通过 #Include 组成；只调用公共核心模块。

    __New(zip, exe, initialPage := "")
    {
        this.zip := zip
        ; 把 ini 里的外观、语言和深链目标页带到设置窗口命令行，窗口构造时就已经是目标明暗/页面。
        super.__New(exe, "settings", ini.appearance, ini.language, initialPage)
        zip.setShow := true
        this.pollTimer := ObjBindMethod(this, "Poll")
        this.refreshTimer := ObjBindMethod(zip, "RefreshLog")
        this.checkUpdateTimer := ObjBindMethod(this, "CheckForUpdates")
        this.watchTimer := ObjBindMethod(this, "RefreshWatchStatus")
        OnExit((*) => (this.Stop(), 0))
        SetTimer(this.pollTimer, 50)
        SetTimer(this.refreshTimer, 1000)
        SetTimer(this.watchTimer, 2000)
    }

    Poll()
    {
        while (state := this.Receive(&args)) = 1
        {
            try this.Dispatch(args)
            catch as err
            {
                if args[1] ~= "^(password-(?:list|change|category-change|unlock|protection)|export-passwords|import|confirm-import)$"
                    this.Send("password-error", err.Message)
                else if args[1] = "import-config"
                    this.Send("config-import-error", err.Message)
                else
                    this.Send(args[1] = "save" ? "save-error" : "error", err.Message)
            }
        }
        if state = -1
            this.Close()
    }

    Dispatch(args)
    {
        if !this.ready && args[1] != "ready"
            return
        switch args[1]
        {
            case "ready": this.Load()
            case "close": this.Close()
            case "restart-settings":
                if this.restartAfterClose
                    this.Send("restart-close")
            case "save": this.Save(args)
            case "import-config", "export-config": ini.WithWriteLock(() => this.TransferConfiguration(args[2], args[1] = "import-config"))
            case "reset-settings": this.ResetAllSettings()
            case "password-list": this.SendPasswordList(false, args.Has(2) && args[2] = "refresh")
            case "password-leave": this.passwordGrant := 0
            case "password-unlock": this.UnlockPasswordLibrary(args[2])
            case "password-protection": this.ChangePasswordProtection(args[2], args.Has(3) ? args[3] : "")
            case "export-passwords": this.ExportPasswords(args[2])
            case "password-change", "password-category-change": this.ChangePasswordLibrary(args)
            case "import": this.ImportPasswords(args[2])
            case "confirm-import": this.FinishImport(args.Has(2) ? args[2] : "skip")
            case "register": this.RegisterMenu(args)
            case "classic-menu": this.ApplyClassicMenu(args.Has(2) && args[2] = "1")
            case "rollback-update": this.RollbackUpdate()
            case "watch-restart": this.RestartWatcher()
            case "watch-clear": this.ClearWatchState()
            case "watch-prune": this.PruneWatchState()
            case "open-cache": this.OpenCache()
            case "clear-cache": this.ClearCache()
            case "clear-log": this.zip.ClearLog()
            case "detail":
                if args[2] = this.generation && this.logRows.Has(args[3])
                {
                    entry := this.logRows[args[3]]
                    protected := this.zip.IsVaultProtectedNow()
                    hasPassword := (entry.password != "") || (entry.HasProp("passwords") && entry.passwords.Length)
                    message := ["detail", args[2], args[3], this.zip.FormatLogDetail(entry), (protected && hasPassword) ? "1" : "0"]
                    message.Push(entry.outputs*)
                    this.Send(message*)
                    this.SendTimeline(args[2], args[3], entry)
                }
            case "show-task-password":
                if this.logRows.Has(args[2])
                {
                    try
                    {
                        password := this.zip.RevealTaskPassword(this.logRows[args[2]], args[3])
                        this.Send("task-password", password)
                    }
                    catch as err
                        this.Send("notice", err.Message)
                }
                else
                    this.Send("status", "这条任务记录已移出列表")
            case "retry-task", "open-output", "copy-task-path", "pause-task", "resume-task", "cancel-task":
                if this.logRows.Has(args[2])
                    this.HandleTaskAction(args[1], this.logRows[args[2]], args.Has(3) ? args[3] : "")
                else
                    this.Send("status", "这条任务记录已移出列表")
            case "check-update": SetTimer(this.checkUpdateTimer, -1)
            case "install-update": this.InstallUpdate()
            case "open": this.Open(args[2])
            case "drop":
                args.RemoveAt(1)
                if !this.zip.HasProp("7z")
                    this.Send("status", "请在「解压设置」中填写 7-Zip 安装文件夹，关闭设置窗口后重新打开 SmartZip。")
                else if this.HasOwnProp("dropPending") || (this.zip.HasProp("isRunning") && this.zip.isRunning)
                    this.Send("status", "正在处理，请在任务结束后再拖入文件")
                else
                {
                    this.dropPending := true
                    SetTimer(() => this.Extract(args), -1)
                }
        }
    }

    Load()
    {
        if this.ready
            return
        this.fields := Map()
        for key in ini.map.OwnProps()
        {
            if key = "lastPass" || key = "version"
                continue
            this.fields[key] := true
            this.Send("setting", key, ini.%key%)
        }
        for section in this.sections
        {
            message := ["rules", section]
            loop
            {
                value := ini.Read(A_Index, "", section)
                if value = ""
                    break
                message.Push(value, 0)
            }
            this.Send(message*)
        }
        this.Send("meta", MainVersion, buileTime, A_ScriptDir, !!FileExist(A_ScriptDir "\log.txt"), !!FileExist(A_ScriptDir "\cmdLog.txt"),
            A_IsCompiled ? A_ScriptFullPath : A_AhkPath, A_IsCompiled ? "" : A_ScriptFullPath)
        this.SendMenuLabels()
        this.Send("classic-menu-status", this.ClassicMenuActive() ? "1" : "0")
        contexts := ["menu", "context"]
        shortcuts := ["menu", "sendto"]
        useContextDefaults := !ini.Read("contextMenuApplied", 0, "menu")
        for i, key in this.menuKeys
        {
            registry := "HKCU\SOFTWARE\Classes\*\shell\SmartZip\shell\" this.menuVerbs[i] "\command"
            target := this.menuCommands[i] = "" ? A_ScriptFullPath : A_ScriptDir "\Contextmenu"
            registered := !!InStr(RegRead(registry, , ""), target)
            contexts.Push(registered)
            if registered
                useContextDefaults := false
            shortcuts.Push(this.IsShortcutRegistered(this.ShortcutPath(ini.%key%), this.menuCommands[i]))
        }
        if useContextDefaults
            for i, key in this.menuKeys
                contexts[i + 2] := key = "unZipName" || key = "unZipToName" || key = "panelName" || key = "previewName" || key = "checkZipName"
        this.Send(contexts*)
        this.Send(shortcuts*)

        ; 最新版本打开设置时可直接接管旧版监视进程；相同或更旧版本由 StartWatcher 判定为不重复启动。
        if ini.watchEnabled && WatchHasExistingDir()
            StartWatcher()
        this.Send("watch-status", WatchStatusText())

        this.zip.logMax := this.ReadLogLimit()
        this.ready := true
        try this.RenderLog()
        catch as err
            this.Send("status", err.Message)
        this.Send("ready")
        ; 深链启动时再经管道确认一次目标页（窗口构造参数已保证首帧就是任务列表）。
        if this.initialPage != ""
            this.NavigateToPage(this.initialPage)
        if !A_IsCompiled
            this.SetUpdateStatus("unavailable", , "源码运行模式，自动更新仅适用于编译版。")
        else if ini.autoUpdate
            SetTimer(this.checkUpdateTimer, -1)
    }

    NavigateToPage(page)
    {
        fields := SettingsNavigateFields(page)
        if fields.Length
            this.Send(fields*)
    }

    Close()
    {
        if this.zip.HasOwnProp("temp")
            this.zip.RecycleItem(this.zip.temp, A_LineNumber, true)
        if this.restartAfterClose
        {
            this.Stop()
            Run(SelfExecutableCommand(), A_ScriptDir)
        }
        ExitApp(0)
    }

