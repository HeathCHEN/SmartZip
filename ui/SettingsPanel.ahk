Setting()
{
    if FileExist(UpdateFailedPath())
    {
        failed := ""
        try failed := Trim(FileRead(UpdateFailedPath(), "UTF-8"))
        try FileDelete(UpdateFailedPath())
        MsgBox("上次更新" (failed ? "到 " failed : "") "没有完成，SmartZip 已继续使用当前版本。`n`n可在「关于」页重新检查更新，或用「回滚到上一版本」恢复更新前的程序文件。`n`n详细记录见程序目录的 update.log。",
            app " - 更新未完成", "Icon!")
    }
    try
    {
        exe := SettingsPanel.ExecutablePath()
        for hwnd in WinGetList("SmartZip ahk_exe SmartZip.Settings.exe")
        {
            window := "ahk_id " hwnd
            try
            {
                if WinGetTitle(window) != "SmartZip 设置"
                    continue
                runningExe := WinGetProcessPath(window)
            }
            catch
                continue
            if runningExe = exe
            {
                if WinGetMinMax(window) = -1
                    WinRestore(window)
                WinActivate(window)
                ExitApp(0)
            }
        }
        zip.settingsPanel := SettingsPanel(zip, exe)
    }
    catch as err
    {
        MsgBox(err.Message, "SmartZip 设置", "IconX")
        ExitApp(1)
    }
}

class SmartZipWindowConnection
{
    handle := 0
    pid := 0
    incoming := ""

    static ExecutablePath()
    {
        exe := A_ScriptDir "\SmartZip.Settings.exe"
        if !A_IsCompiled && !FileExist(exe)
            exe := A_ScriptDir "\build\SmartZip.Settings.exe"
        if !FileExist(exe)
            throw Error("找不到 SmartZip.Settings.exe。请重新解压安装包，或使用 build.ps1 编译源码。")
        return exe
    }

    __New(exe, windowType := "settings", appearance := "", language := "")
    {
        hostPid := DllCall("GetCurrentProcessId", "UInt")
        name := "SmartZip.Settings." hostPid "." Random(1, 0x7FFFFFFF)
        ; PIPE_ACCESS_DUPLEX, FILE_FLAG_FIRST_PIPE_INSTANCE, PIPE_REJECT_REMOTE_CLIENTS, PIPE_NOWAIT.
        pipe := DllCall("CreateNamedPipeW", "Str", "\\.\pipe\" name, "UInt", 0x80003,
            "UInt", 0x9, "UInt", 1, "UInt", 65536, "UInt", 65536, "UInt", 0, "Ptr", 0, "Ptr")
        if pipe = -1
            throw OSError()
        this.handle := pipe
        try
        {
            ; 设置窗口和工具窗口都要在启动前带上外观和语言，窗口第一帧就是目标主题/语言。
            args := " " windowType
            if appearance != "" || language != ""
                args .= " " appearance
            if language != ""
                args .= " " language
            Run('"' exe '" ' name ' ' hostPid args, A_ScriptDir, , &pid)
            this.pid := pid
            deadline := A_TickCount + 5000
            loop
            {
                if DllCall("ConnectNamedPipe", "Ptr", pipe, "Ptr", 0, "Int") || A_LastError = 535
                    break
                if A_LastError != 536 || A_TickCount >= deadline || !ProcessExist(pid)
                    throw Error("连接 SmartZip 设置窗口失败。")
                Sleep(25)
            }
            if !DllCall("GetNamedPipeClientProcessId", "Ptr", pipe, "UInt*", &peer := 0) || peer != pid
                throw Error("设置连接的进程不匹配。")
            mode := 0 ; PIPE_WAIT
            if !DllCall("SetNamedPipeHandleState", "Ptr", pipe, "UInt*", mode, "Ptr", 0, "Ptr", 0)
                throw OSError()
        }
        catch
        {
            this.Stop()
            throw
        }
    }

    Stop()
    {
        if this.handle
            DllCall("CloseHandle", "Ptr", this.handle), this.handle := 0
        if this.pid
        {
            pid := this.pid
            this.pid := 0
            ProcessWaitClose(pid, 2)
        }
    }

    ; One UTF-16 line per message. Escape separators and preserve arbitrary paths and rules.
    Send(fields*)
    {
        if !this.handle
            return
        line := ""
        for value in fields
        {
            encoded := StrReplace(StrReplace(StrReplace(StrReplace(value, "%", "%25"), "`t", "%09"), "`r", "%0D"), "`n", "%0A")
            line .= (A_Index = 1 ? "" : "`t") encoded
        }
        line .= "`n"
        if !DllCall("WriteFile", "Ptr", this.handle, "Str", line, "UInt", StrLen(line) * 2, "UInt*", &written := 0, "Ptr", 0)
            && A_LastError != 109 && A_LastError != 232
            throw OSError()
    }

    Receive(&args)
    {
        if !this.handle
            return -1
        while !(end := InStr(this.incoming, "`n"))
        {
            if !DllCall("PeekNamedPipe", "Ptr", this.handle, "Ptr", 0, "UInt", 0, "Ptr", 0, "UInt*", &available := 0, "Ptr", 0)
                return -1
            if available < 2
                return 0
            chunk := Buffer(Min(available & ~1, 65536))
            if !DllCall("ReadFile", "Ptr", this.handle, "Ptr", chunk, "UInt", chunk.Size, "UInt*", &read := 0, "Ptr", 0)
                return -1
            this.incoming .= StrGet(chunk, read // 2, "UTF-16")
        }
        args := StrSplit(SubStr(this.incoming, 1, end - 1), "`t")
        this.incoming := SubStr(this.incoming, end + 1)
        for i, value in args
            args[i] := StrReplace(StrReplace(StrReplace(StrReplace(value, "%0A", "`n"), "%0D", "`r"), "%09", "`t"), "%25", "%")
        return 1
    }

    static Prompt(windowType, values*)
    {
        ; 工具对话框也跟随设置里的外观（白天/自动/黑夜）和界面语言。
        channel := this(this.ExecutablePath(), windowType, ini.appearance, ini.language)
        try
        {
            channel.Send(values*)
            while (state := channel.Receive(&response)) = 0
                Sleep(25)
            return state = 1 ? response : []
        }
        finally
            channel.Stop()
    }
}

class SettingsPanel extends SmartZipWindowConnection
{
    generation := 0
    logRows := Map()
    importRows := []
    importFile := ""
    passwordGrant := 0
    ready := false
    restartAfterClose := false
    updateState := "idle"
    updateRelease := ""
    sections := Map("ext", 1, "extExp", 1, "extForOpen", 1, "renameExt", 1,
        "renameName", 1, "renameExp", 1, "excludeExt", 1, "excludeName", 1, "deleteExp", 1, "compressExclude", 1,
        "watchDirs", 1)
    menuKeys := ["openZipName", "unZipName", "addZipName", "unZipCPName", "panelName", "previewName", "checkZipName", "unZipToName", "unZipHereName"]
    menuCommands := ["o", "x", "a", "xc", "", "preview", "t", "xto", "xhere"]
    menuVerbs := ["OpenZip", "UnZip", "AddZip", "UnZipCP", "Panel", "Preview", "CheckZip", "UnZipTo", "UnZipHere"]
    menuDefaults := ["用 7-Zip 打开", "智能解压", "创建压缩包", "指定文件名编码解压", "打开 SmartZip 设置", "解压前预览", "检查压缩包", "解压到…", "解压到当前位置"]
    menuDefaultsEn := ["Open with 7-Zip", "Smart Extract", "Create archive", "Extract with filename code page", "Open SmartZip Settings", "Preview before extraction", "Check archive", "Extract to…", "Extract here"]
    ; 旧版平铺菜单项，应用新子菜单时清掉，避免同一功能出现两份
    legacyMenuRegistry := ["AllFilesystemObjects\shell\OpenZip", "*\shell\UnZip", "AllFilesystemObjects\shell\AddZip", "*\shell\unZipCP", "AllFilesystemObjects\shell\SmartZipPanel", "*\shell\SmartZipPreview", "*\shell\CheckZip", "*\shell\SmartZipUnZipTo", "*\shell\SmartZipUnZipHere", "AllFilesystemObjects\shell\SmartZip", "SystemFileAssociations\.zip\shell\SmartZip"]
    ; 把资源管理器切回经典右键菜单（Windows 11）用的 CLSID；新版系统需要第二个
    classicMenuClsid := ["{86ca1aa0-34aa-4e8b-a509-50c905bae2a2}", "{51668040-5e31-4023-bbe3-149163bd80f1}"]
    ; SmartZip.Shell 的包内 COM 类；包名可能随版本变化，用 CLSID 判断更稳
    shellPackageClsid := "{3F6B8BCA-6016-4335-B782-95770A6EB705}"

    __New(zip, exe)
    {
        this.zip := zip
        ; 把 ini 里的外观带到设置窗口命令行，窗口构造时就已经是目标明暗。
        super.__New(exe, "settings", ini.appearance, ini.language)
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
            case "password-list": this.SendPasswordList()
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
                    message := ["detail", args[2], args[3], this.zip.FormatLogDetail(entry), (protected && entry.password) ? "1" : "0"]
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

        if ini.watchEnabled && !WatchIsRunning() && WatchHasExistingDir()
            StartWatcher()
        this.Send("watch-status", WatchStatusText())

        this.zip.logMax := this.ReadLogLimit()
        this.ready := true
        try this.RenderLog()
        catch as err
            this.Send("status", err.Message)
        this.Send("ready")
        if !A_IsCompiled
            this.SetUpdateStatus("unavailable", , "源码运行模式，自动更新仅适用于编译版。")
        else if ini.autoUpdate
            SetTimer(this.checkUpdateTimer, -1)
    }

    RefreshWatchStatus()
    {
        if !this.ready
            return
        try this.Send("watch-status", WatchStatusText())
    }

    SetUpdateStatus(state, latest := "", detail := "")
    {
        this.updateState := state
        this.Send("update-status", state, latest, detail)
    }

    CheckForUpdates()
    {
        if this.updateState = "checking" || this.updateState = "installing" || this.updateState = "unavailable"
            return
        this.updateRelease := ""
        this.SetUpdateStatus("checking")
        try
        {
            release := this.zip.CheckForUpdates()
            this.updateRelease := release
            this.SetUpdateStatus(release.url ? "available" : "latest", release.version)
        }
        catch as err
            this.SetUpdateStatus("error", , err.Message)
    }

    InstallUpdate()
    {
        if this.updateState != "available"
            return
        release := this.updateRelease
        if this.HasOwnProp("dropPending") || (this.zip.HasProp("isRunning") && this.zip.isRunning)
        {
            this.SetUpdateStatus("available", release.version, "请在解压完成后更新")
            return
        }
        this.SetUpdateStatus("installing", release.version)
        try this.zip.InstallUpdate(release)
        catch as err
            this.SetUpdateStatus("available", release.version, "启动更新失败：" err.Message)
    }

    RollbackUpdate()
    {
        if this.zip.HasProp("isRunning") && this.zip.isRunning
        {
            this.Send("status", "请在解压完成后回滚。")
            return
        }
        backup := this.FindUpdateBackup()
        if !backup
        {
            this.Send("status", "没有可回滚的更新备份。")
            return
        }
        if MsgBox("将把程序文件恢复到更新前的备份：`n`n" backup "`n`nSmartZip 会退出，回滚完成后自动重新打开。继续吗？",
            "SmartZip - 回滚更新", "YN Icon? Default2") != "Yes"
            return
        script := A_ScriptDir "\Update.ps1"
        if !FileExist(script)
        {
            this.Send("notice", "未找到 Update.ps1，无法回滚。")
            return
        }
        ps := A_WinDir "\System32\WindowsPowerShell\v1.0\powershell.exe"
        if !FileExist(ps)
            ps := "powershell.exe"
        cmd := '"' ps '" -NoProfile -ExecutionPolicy Bypass -File "' script '" -Rollback -BackupDir "' backup '" -InstallDir "' A_ScriptDir '" -WaitPid ' DllCall("GetCurrentProcessId")
        try Run(cmd, A_ScriptDir, "Hide")
        catch as err
        {
            this.Send("notice", "启动回滚失败：" err.Message)
            return
        }
        ExitApp(0)
    }

    FindUpdateBackup()
    {
        latest := ""
        latestTime := ""
        loop files A_ScriptDir "\backup_update_*", "D"
        {
            if !FileExist(A_LoopFileFullPath "\SmartZip.exe.old")
                continue
            time := FileGetTime(A_LoopFileFullPath, "M")
            if !latest || time > latestTime
            {
                latest := A_LoopFileFullPath
                latestTime := time
            }
        }
        return latest
    }

    IsMenuDefaultLabel(index, value)
    {
        if (value = "" || value = this.menuDefaults[index] || value = this.menuDefaultsEn[index])
            return true
        ; 旧版本写入 ini 的历史默认菜单名也按当前语言显示。
        legacy := Map(
            1, ["用7-Zip打开"],
            3, ["压缩"],
            4, ["手动指定代码页解压"],
            5, ["打开SmartZip控制面板"]
        )
        if legacy.Has(index)
            for item in legacy[index]
                if value = item
                    return true
        return false
    }

    LocalizedMenuLabel(index, value)
    {
        if this.IsMenuDefaultLabel(index, value)
            return LocIsEnglish() ? this.menuDefaultsEn[index] : this.menuDefaults[index]
        return value
    }

    SendMenuLabels()
    {
        message := ["menu-labels"]
        for index, key in this.menuKeys
            message.Push(this.LocalizedMenuLabel(index, ini.%key%))
        this.Send(message*)
    }

    Save(args)
    {
        offset := 4
        changes := Map()
        loop Integer(args[3])
        {
            key := args[offset++]
            if !this.fields.Has(key)
                throw Error("未知设置项：" key)
            changes[key] := args[offset++]
        }
        sections := Map()
        while offset <= args.Length
        {
            key := args[offset++]
            if !this.sections.Has(key) || sections.Has(key)
                throw Error("未知设置列表：" key)
            sections[key] := values := []
            loop Integer(args[offset++])
                values.Push(args[offset++])
        }
        ; 路径设置保存前统一去掉首尾空白（含全角空格/NBSP），与设置窗口的规范化一致。
        for key in ["targetDir", "zipDir", "copyToDir", "bsdtarExe", "winrarDir", "mojibakeExe", "watchDir", "icon", "passDictFile"]
            if changes.Has(key)
                changes[key] := TrimPathText(changes[key])
        vaultLocationChanged := false
        if changes.Has("vaultPath")
        {
            changes["vaultPath"] := TrimPathText(changes["vaultPath"])
            if !(changes["vaultPath"] = TrimPathText(ini.vaultPath))
            {
                ini.WithWriteLock(() => SetVaultLocation(changes["vaultPath"], this.passwordGrant))
                this.passwordGrant := 0
                vaultLocationChanged := true
            }
            changes.Delete("vaultPath")
        }
        for key, value in changes
            if !(ini.%key% == value)
                ini.setWrite(key, value)
        for section, values in sections
            this.SaveRuleSection(section, values)
        ; 多目录保存后清掉旧版单目录键，避免旧键在后续读取时被回退使用。
        if sections.Has("watchDirs")
            ini.Write("", "watchDir", "set")

        watchChanged := false
        for key in ["watchEnabled", "watchAuto", "watchSilent", "watchRecursive", "watchInterval", "watchStable"]
            if changes.Has(key)
                watchChanged := true
        if sections.Has("watchDirs")
            watchChanged := true
        if watchChanged
            this.ApplyWatchSettings()

        if changes.Has("previewCacheMaxMB") || changes.Has("previewCacheMaxDays") || changes.Has("previewCacheMaxFiles")
            PreviewCacheTrim()
        if changes.Has("logMax")
        {
            this.zip.logMax := this.ReadLogLimit()
            this.RenderLog()
        }
        if changes.Has("language")
        {
            ; 切换语言后让下载监视后台进程按新语言重建托盘菜单/通知，并立即刷新设置页状态。
            try this.RestartWatcher()
            catch as err
                this.Send("status", "监视设置已保存，但后台进程操作失败：" err.Message)
            this.Send("watch-status", WatchStatusText())
            this.SendMenuLabels()
        }
        for key in this.menuKeys
        {
            if changes.Has(key)
            {
                this.SendMenuLabels()
                break
            }
        }
        this.Send("saved", args[2])
        if vaultLocationChanged
            this.SendPasswordList(true)
    }

    TransferConfiguration(path, importing)
    {
        SplitPath(path, , , &ext)
        if ext != "ini"
            throw Error("请选择 .ini 配置文件。")
        if path = ini.path
            throw Error("请选择程序当前使用的 SmartZip.ini 以外的文件。")
        if importing && (this.HasOwnProp("dropPending") || (this.zip.HasProp("isRunning") && this.zip.isRunning))
            throw Error("请等当前任务结束后再导入配置。")

        source := importing ? path : ini.path
        destination := importing ? ini.path : path
        pid := DllCall("GetCurrentProcessId", "UInt")
        staged := destination ".tmp." pid
        try
        {
            FileCopy(source, staged, 1)
            if !importing && PasswordVault.IsExternal()
            {
                ; 外部密码库不在 SmartZip.ini 里，导出配置时把它合并进备份文件，
                ; 并清空 vaultPath，使备份可以单独恢复。
                externalPath := PasswordVault.ExternalPath()
                if !FileExist(externalPath)
                    throw Error("密码库文件不存在，无法导出配置：" externalPath)
                info := ReadPasswordSection(ini.path, this.passwordGrant)
                WritePasswordLibrary(staged, info, this.passwordGrant, "", true)
                IniText.Write("", staged, "set", "vaultPath")
            }
            if importing
            {
                ; 旧代码用不带默认值的 IniRead 判断“不是配置备份”，IniText 读不到只返回空串，
                ; 这里改成显式判断键是否存在。
                if !IniText.Has(staged, "set", "zipDir")
                    throw Error("这个文件缺少 SmartZip 的配置项。请选择 SmartZip.ini 或导出的配置备份。")
                PasswordVault.Parse(ReadTextFileAuto(staged))
                this.ConfirmImportedToolPaths(staged)

                backupName := "SmartZip-导入前-" FormatTime(, "yyyyMMdd-HHmmss") "-" pid ".ini"
                FileCopy(ini.path, A_ScriptDir "\" backupName)
            }
            FileMove(staged, destination, 1)
        }
        finally
            if FileExist(staged)
                try FileDelete(staged)

        if importing
        {
            this.restartAfterClose := true
            this.Send("config-imported", backupName)
        }
        else
            this.Send("status", "配置已导出")
    }

    ;配置导入可能来自别人，工具路径会决定后续执行哪个 exe，必须让用户确认。
    ConfirmImportedToolPaths(path)
    {
        keys := ["zipDir", "bsdtarExe", "winrarDir", "mojibakeExe"]
        changed := []
        for key in keys
        {
            imported := ""
            try imported := IniText.Read(path, "set", key)
            current := ini.Read(key, "", "set")
            if imported != "" && imported != current
                changed.Push(key "=" imported)
        }
        if changed.Length
        {
            msg := "导入的配置包含程序路径，继续后 SmartZip 可能执行这些位置的文件：`n`n"
            for item in changed
                msg .= "  " item "`n"
            msg .= "`n选择“否”将保留当前程序路径，只导入其余设置。"
            if MsgBox(msg, "SmartZip - 导入配置", "Icon! YN Default2") = "No"
                for key in keys
                    try IniText.Write(ini.Read(key, "", "set"), path, "set", key)
        }

        ;会移动/删除文件或自动处理下载的设置也要单独确认，避免导入恶意配置后误删数据。
        dangerKeys := ["delSource", "delWhenHasPass", "delAfterCopy", "copyTo", "watchEnabled", "watchAuto"]
        danger := []
        for key in dangerKeys
        {
            imported := ""
            try imported := IniText.Read(path, "set", key)
            current := ini.Read(key, "", "set")
            if imported != "" && imported != current && imported != "0"
                danger.Push(key "=" imported)
        }
        for key in ["watchDir", "copyToDir"]
        {
            imported := ""
            try imported := IniText.Read(path, "set", key)
            current := ini.Read(key, "", "set")
            if imported != "" && imported != current
                danger.Push(key "=" imported)
        }
        importedWatchDirs := this.ReadIniSectionValues(path, "watchDirs")
        currentWatchDirs := this.ReadIniSectionValues(ini.path, "watchDirs")
        watchDirsChanged := !this.SameStringList(importedWatchDirs, currentWatchDirs)
        if watchDirsChanged
            danger.Push("watchDirs=" this.JoinText(importedWatchDirs, "；"))
        if danger.Length
        {
            msg := "导入的配置还会改变以下会移动/删除文件或自动处理的设置：`n`n"
            for item in danger
                msg .= "  " item "`n"
            msg .= "`n选择“否”将保留当前值，只导入其余设置。"
            if MsgBox(msg, "SmartZip - 导入配置", "Icon! YN Default2") = "No"
            {
                for key in dangerKeys
                    try IniText.Write(ini.Read(key, "", "set"), path, "set", key)
                for key in ["watchDir", "copyToDir"]
                    try IniText.Write(ini.Read(key, "", "set"), path, "set", key)
                if watchDirsChanged
                    this.WriteIniSectionValues(path, "watchDirs", currentWatchDirs)
            }
        }
    }

    SaveRuleSection(section, values)
    {
        if section = "watchDirs"
            values := this.CleanWatchDirValues(values)
        loop
        {
            index := values.Length + A_Index
            if !ini.Read(index, , section)
                break
            ini.Delete(section, index)
        }
        for index, value in values
            if !(ini.Read(index, "", section) == value)
                ini.Write(value, index, section)
        ; An explicitly cleared list is different from a missing section in an older INI.
        if !values.Length
            ini.Write("", 1, section)
    }

    CleanWatchDirValues(values)
    {
        out := [], seen := Map()
        for raw in values
        {
            value := TrimPathText(raw)
            if value = ""
                continue
            key := StrLower(RTrim(value, "\/"))
            if seen.Has(key)
                continue
            seen[key] := true
            out.Push(value)
        }
        return out
    }

    ReadIniSectionValues(path, section)
    {
        values := []
        loop
        {
            index := A_Index
            if !IniText.Has(path, section, index)
                break
            value := TrimPathText(IniText.Read(path, section, index, ""))
            if value != ""
                values.Push(value)
        }
        return values
    }

    WriteIniSectionValues(path, section, values)
    {
        loop
        {
            if !IniText.Has(path, section, A_Index)
                break
            IniText.Delete(path, section, A_Index)
        }
        if !values.Length
            IniText.Write("", path, section, 1)
        else
            for index, value in values
                IniText.Write(value, path, section, index)
    }

    SameStringList(a, b)
    {
        if a.Length != b.Length
            return false
        for index, value in a
            if !(value == b[index])
                return false
        return true
    }

    ReadLogLimit()
    {
        value := ini.logMax
        return IsInteger(value) ? Max(1, Integer(value)) : 100
    }

    SendPasswordList(changed := false)
    {
        ; 外部密码库可能在网络盘上：统一走带超时探测的缓存快照，不在设置页同步全量读取。
        snapshot := PasswordVault.SourceSnapshot()
        sourceText := snapshot.text
        vault := PasswordVault.Parse(sourceText)
        if vault && !PasswordVault.Matches(vault, this.passwordGrant)
            this.passwordGrant := PasswordVault.Remembered(vault)
        if vault && !this.passwordGrant
        {
            this.Send("password-protection-state", vault.mode, "0")
            if changed
                this.Send("password-operation-complete")
            return
        }
        if PasswordVault.IsExternal() && snapshot.status != "ok"
        {
            statusText := snapshot.status = "missing" ? "密码库文件不存在："
                : snapshot.status = "timeout" ? "密码库读取超时（网络共享无响应）："
                : "密码库读取失败："
            this.Send("status", statusText PasswordVault.ExternalPath())
        }
        try info := ReadPasswordSection(ini.path, this.passwordGrant, sourceText, snapshot)
        catch
        {
            if vault
            {
                this.passwordGrant := 0
                this.Send("password-protection-state", vault.mode, "0")
            }
            throw
        }
        this.Send("password-protection-state", vault ? vault.mode : "", "1")
        message := [changed ? "passwords-changed" : "passwords", info.categories.Count]
        for id, name in info.categories
            message.Push(id, name)
        for i, value in info.values
            message.Push(value, info.counts[i], info.memberships.Get(value, ""))
        this.Send(message*)
    }

    UnlockPasswordLibrary(password)
    {
        vault := PasswordVault.Read()
        if !vault
        {
            this.SendPasswordList(true)
            return
        }
        this.passwordGrant := PasswordVault.Unlock(vault, password)
        this.SendPasswordList(true)
        if vault.mode = "restart" && !PasswordVault.Cache(this.passwordGrant, true)
            this.Send("status", "已解锁，Windows 未能保留本次解锁。")
    }

    ChangePasswordProtection(mode, password)
    {
        if mode != "ask" && mode != "restart" && mode != ""
            throw Error("请选择有效的解锁方式。")
        if this.HasOwnProp("dropPending") || (this.zip.HasProp("isRunning") && this.zip.isRunning)
            throw Error("请等当前任务结束后再更改密码库保护。")

        this.passwordGrant := ini.WithWriteLock(() => this.SavePasswordProtection(mode, password))
        this.SendPasswordList(true)
        if mode = "restart" && !PasswordVault.Cache(this.passwordGrant, true)
            this.Send("status", "解锁方式已保存，Windows 未能保留本次解锁。")
    }

    SavePasswordProtection(mode, password)
    {
        if PasswordVault.IsExternal()
        {
            if mode != ""
                throw Error("使用指定位置时，密码库以明文保存，不能开启密码库保护。")
            return 0
        }
        current := PasswordVault.Read()
        if current
        {
            ; Turning encryption off always requires the vault password.
            credential := mode = "" ? PasswordVault.Unlock(current, password) : this.passwordGrant
            if !PasswordVault.Matches(current, credential)
                throw Error("请先解锁密码库。")
        }
        else
        {
            if !mode
                return 0
            if StrLen(password) < 8 || Trim(password) = ""
                throw Error("请设置至少 8 个字符的解锁密码。")
            credential := PasswordVault.Derive(password)
        }
        info := ReadPasswordSection(ini.path, credential)
        WritePasswordLibrary(ini.path, info, credential, mode)
        if current && mode != "restart"
            PasswordVault.Cache(credential, false)
        return mode ? credential : 0
    }

    ChangePasswordLibrary(args)
    {
        try ini.WithWriteLock(() => this.SavePasswordLibraryChange(args))
        catch
        {
            try this.SendPasswordList()
            throw
        }
        this.SendPasswordList(true)
    }

    SavePasswordLibraryChange(args)
    {
        info := ReadPasswordSection(ini.path, this.passwordGrant)
        if args[1] = "password-category-change"
            this.ChangePasswordCategory(info, args)
        else
            this.ChangePassword(info, args)
        WritePasswordLibrary(ini.path, info, this.passwordGrant)
    }

    ChangePassword(info, args)
    {
        operation := args[2]
        values := info.values
        if operation = "add"
        {
            if values.Length >= 2000
                throw Error("密码库已达到 2000 条。请先删除一条再新增。")
            position := values.Length + 1
            replacement := args[3]
            category := args[4]
        }
        else
        {
            position := 0
            for i, value in values
            {
                if value == args[3]
                {
                    position := i
                    break
                }
            }
            if !position
                throw Error("这条密码已从密码库移除，列表已刷新。")
            if operation = "delete"
            {
                values.RemoveAt(position)
                info.counts.RemoveAt(position)
                return
            }
            if operation != "replace"
                throw Error("未知密码操作。")
            replacement := args[4]
            category := args[5]
        }

        if !PasswordIsSane(replacement)
            throw Error("请输入 1 到 256 个有效字符的密码。")
        for i, value in values
            if i != position && value == replacement
                throw Error("密码库里已经有这条密码。")

        if category != "" && (!IsInteger(category) || !info.categories.Has(Integer(category)))
            throw Error("这个分类已被移除，请重新选择。")

        if operation = "add"
        {
            values.Push(replacement)
            info.counts.Push(0)
        }
        else
            values[position] := replacement
        if category != ""
            info.memberships[replacement] := Integer(category)
        else if info.memberships.Has(replacement)
            info.memberships.Delete(replacement)
    }

    ChangePasswordCategory(info, args)
    {
        operation := args[2]
        categories := info.categories
        if operation = "add"
        {
            id := ++info.lastCategoryId
            name := Trim(args[3])
        }
        else
        {
            id := Integer(args[3])
            if !categories.Has(id)
                throw Error("这个分类已被移除，列表已刷新。")
            if operation = "delete"
            {
                for password, category in info.memberships
                    if category = id
                        throw Error("这个分类还有密码。请先移走或删除其中的密码。")
                categories.Delete(id)
                return
            }
            if operation != "rename"
                throw Error("未知分类操作。")
            name := Trim(args[4])
        }
        if name = "" || StrLen(name) > 40 || RegExMatch(name, "[\x00-\x1F\x7F-\x9F]")
            throw Error("请输入 1 到 40 个字符的分类名称。")
        if name = "全部" || name = "未分类"
            throw Error("这个分类名称已被使用。")
        for otherId, otherName in categories
            if otherId != id && otherName = name
                throw Error("这个分类名称已被使用。")
        categories[id] := name
    }

    ExportPasswords(path)
    {
        SplitPath(path, , , &ext)
        ext := StrLower(ext)
        if ext != "txt" && ext != "dic" && ext != "lst"
            throw Error("请选择 .txt、.dic 或 .lst 字典文件保存密码。")

        values := ReadPasswordSection(ini.path, this.passwordGrant).values
        if !values.Length
        {
            this.Send("status", "密码库为空，没有可导出的密码。")
            return
        }

        ; 字典表格式：每行一个密码，没有标题行，导出后可直接作为字典文件使用。
        ; 不写 BOM，避免其他工具把 BOM 当成第一个密码的一部分。
        text := ""
        for password in values
            text .= password "`r`n"
        ReplaceTextFile(path, text, "UTF-8-RAW")
        this.Send("status", "已按字典格式导出 " values.Length " 条密码")
    }

    ImportPasswords(path)
    {
        SplitPath(path, , , &ext)
        ext := StrLower(ext)
        if ext = "ini"
        {
            text := ReadTextFileAuto(path)
            if PasswordVault.HasSection(text)
                throw Error("请通过主页的「导入配置」恢复加密的密码库。")
            this.importRows := ParseIniPasswordValues(text)
            this.importFile := ""
            this.FinishImport("skip")
            return
        }

        this.importRows := []
        this.importFile := path
        firstLine := this.FirstDictionaryLine(path, &knownHeader)
        if firstLine = ""
            throw Error("文件里没有可导入的密码。")
        this.Send("import-preview", firstLine, knownHeader ? "1" : "0")
    }

    FirstDictionaryLine(path, &knownHeader)
    {
        knownHeader := false
        encoding := this.zip.DictionaryEncoding(path)
        f := FileOpen(path, "r", encoding)
        try
        {
            loop
            {
                if f.AtEOF
                    return ""
                line := f.ReadLine()
                if Trim(line, "`r`n") = ""
                    continue
                knownHeader := line = "SmartZip 密码列表"
                return SubStr(line, 1, 200)
            }
        }
        finally
            f.Close()
    }

    FinishImport(skipFirst := "skip")
    {
        if this.importFile
            added := this.ImportDictionaryFile(skipFirst = "skip")
        else
            added := ini.WithWriteLock(ObjBindMethod(this, "SaveImportedPasswords"))
        this.importRows := []
        this.importFile := ""
        this.SendPasswordList(true)
        this.Send("status", "已导入 " added " 条密码")
    }

    ImportDictionaryFile(skipFirst)
    {
        path := this.importFile
        encoding := this.zip.DictionaryEncoding(path)
        return ini.WithWriteLock(ObjBindMethod(this, "SaveDictionaryPasswords", path, encoding, skipFirst))
    }

    SaveDictionaryPasswords(path, encoding, skipFirst)
    {
        info := ReadPasswordSection(ini.path, this.passwordGrant)
        values := info.values
        added := 0
        seen := Map()
        for password in values
            seen[password] := true

        f := FileOpen(path, "r", encoding)
        try
        {
            headerSeen := !skipFirst
            while values.Length < 2000
            {
                if f.AtEOF
                    break
                line := f.ReadLine()
                if !headerSeen
                {
                    if Trim(line, "`r`n") = ""
                        continue
                    headerSeen := true
                    continue
                }
                password := RepairMojibakeText(line)
                if PasswordIsSane(password) && !seen.Has(password)
                {
                    values.Push(password)
                    info.counts.Push(0)
                    seen[password] := true
                    added++
                }
            }
        }
        finally
            f.Close()

        if added
            WritePasswordLibrary(ini.path, info, this.passwordGrant)
        return added
    }

    SaveImportedPasswords()
    {
        info := ReadPasswordSection(ini.path, this.passwordGrant)
        values := info.values
        added := 0
        seen := Map()
        for password in values
            seen[password] := true
        for item in this.importRows
        {
            if values.Length >= 2000
                break
            password := RepairMojibakeText(Trim(item, "`r`n"))
            if PasswordIsSane(password) && !seen.Has(password)
            {
                values.Push(password)
                info.counts.Push(0)
                seen[password] := true
                added++
            }
        }
        if added
            WritePasswordLibrary(ini.path, info, this.passwordGrant)
        return added
    }

    ApplyWatchSettings()
    {
        enabled := ini.watchEnabled
        dirs := WatchDirs()
        hasExisting := false, missing := []
        for dir in dirs
        {
            if DirExist(dir)
                hasExisting := true
            else
                missing.Push(dir)
        }
        try
        {
            if enabled && hasExisting
            {
                SetWatchAutostart(true)
                ; 监视文件夹/间隔/自动解压/递归/稳定时间等任一变化都要让新设置立刻生效，
                ; 旧进程可能正按旧间隔睡眠（最长 1 小时），直接重启后台监视进程。
                if WatchIsRunning()
                    StopWatcher()
                StartWatcher()
            }
            else
            {
                SetWatchAutostart(false)
                if WatchIsRunning()
                    StopWatcher()
                if enabled
                    this.Send("status", dirs.Length ? "监视文件夹不存在：" JoinWatchDirs(missing) : "请先选择要监视的文件夹。")
            }
        }
        catch as err
            this.Send("status", "监视设置已保存，但后台进程操作失败：" err.Message)
        finally
            this.Send("watch-status", WatchStatusText())
    }

    ClearWatchState()
    {
        if WatchIsRunning()
            StopWatcher()
        ; 保留已完成的记录和仍存在的产物目录，只重试失败/跳过/已提示的项，避免重新解压旧产物
        state := WatchLoadState()
        changed := false
        for key, item in state.items.Clone()
            if item.status != "done"
                state.items.Delete(key), changed := true
        ; 顺带清理源压缩包/产物已不存在的失效标记
        if WatchPruneState(state)
            changed := true
        if changed
            WatchSaveState(state)
        if ini.watchEnabled && WatchHasExistingDir()
            StartWatcher()
        this.Send("status", "已重置未完成记录，下次扫描会重新检查失败、跳过或提示过的文件。")
        this.Send("watch-status", WatchStatusText())
    }

    ; 手动清理源压缩包或产物路径已不存在的处理标记（以及旧版 skipped 状态）。
    ; 先停后台监视再读写 state，避免与监视线程内存状态互相覆盖；清理后仍存在的产物标记保留。
    PruneWatchState()
    {
        if WatchIsRunning()
            StopWatcher()
        removed := 0, error := ""
        try
        {
            state := WatchLoadState()
            removed := WatchPruneState(state)
            if removed
                WatchSaveState(state)
        }
        catch as err
            error := err.Message
        if ini.watchEnabled && WatchHasExistingDir()
            StartWatcher()
        if error
            this.Send("status", "清理失效处理标记失败：" error)
        else if removed
            this.Send("status", "已清理 " removed " 条失效处理标记，仍存在的产物标记已保留。")
        else
            this.Send("status", "没有需要清理的失效处理标记。")
        this.Send("watch-status", WatchStatusText())
    }

    RestartWatcher()
    {
        if WatchIsRunning()
            StopWatcher()
        Sleep(200)
        if ini.watchEnabled && WatchHasExistingDir()
        {
            SetWatchAutostart(true)
            StartWatcher()
        }
        this.Send("watch-status", WatchStatusText())
    }

    RegisterMenu(args)
    {
        sendTo := args[2] = "sendto"
        menuPath := A_ScriptDir "\Contextmenu"
        if !sendTo
        {
            if FileExist(menuPath ".ahk")
                menuPath := '"' A_AhkPath '" "' menuPath '.ahk" '
            else
                menuPath := '"' menuPath '.exe" '
        }
        selected := []
        any := false
        for i, key in this.menuKeys
        {
            if !args.Has(i + 2)
                break
            selected.Push(args[i + 2] = "1")
            any := any || selected[i]
        }
        if sendTo
        {
            for i, key in this.menuKeys
            {
                if i > selected.Length
                    break
                command := this.menuCommands[i]
                link := this.ShortcutPath(ini.%key%)
                if selected[i] && !this.IsShortcutRegistered(link, command)
                    FileCreateShortcut(A_ScriptFullPath, link, , command)
                else if !selected[i]
                    try FileDelete(link)
            }
            this.Send("notice", (any ? "已注册" : "已删除") "发送到菜单")
            return
        }

        fileRoot := "HKCU\SOFTWARE\Classes\*\shell\SmartZip"
        folderRoot := "HKCU\SOFTWARE\Classes\Directory\shell\SmartZip"

        ; 改动前导出相关键，写一份可直接 reg import 的回滚脚本
        backupDir := this.BackupMenuRegistry()

        fileExists := this.RegKeyExists(fileRoot)
        folderExists := this.RegKeyExists(folderRoot)
        fileOwned := fileExists && this.SmartZipMenuRoot(fileRoot)
        folderOwned := folderExists && this.SmartZipMenuRoot(folderRoot)

        ; 升级时清掉旧版平铺菜单项；只删能确认属于 SmartZip 的键，第三方同名项一律保留
        removed := []
        for path in this.legacyMenuRegistry
        {
            full := "HKCU\SOFTWARE\Classes\" path
            if this.LegacyMenuKeyOwned(full)
            {
                try
                {
                    RegDeleteKey(full)
                    removed.Push(path)
                }
            }
        }

        ; 只重建确认属于 SmartZip 的当前根键，避免误删/重写第三方同名项
        if fileOwned
            try RegDeleteKey(fileRoot)
        if folderOwned
            try RegDeleteKey(folderRoot)
        ini.Write(1, "contextMenuApplied", "menu")
        if !any
        {
            msg := "已删除 SmartZip 静态右键子菜单。"
            if this.ShellPackageInstalled()
                msg .= "Windows 11 一级菜单包仍会在文件菜单提供 SmartZip 入口。"
            if backupDir
                msg .= "注册表备份：" backupDir
            this.Send("notice", msg)
            return
        }

        ; 同名根键存在但归属证据不足时，原样保留，不覆盖第三方级联。
        conflicts := []
        writeFile := true
        writeFolder := true
        if fileExists && !fileOwned
        {
            writeFile := false
            conflicts.Push("*\shell\SmartZip")
        }
        if folderExists && !folderOwned
        {
            writeFolder := false
            conflicts.Push("Directory\shell\SmartZip")
        }

        ; 装了 Windows 11 一级菜单包时，文件项由 MSIX 的 IExplorerCommand 提供；
        ; 静态文件子菜单再用 LegacyDisable 隐藏，避免「显示更多选项」里出现两份。
        packageInstalled := this.ShellPackageInstalled()
        icon := FileExist(candidate := RelativePath(ini.icon)) ? candidate : ""
        if writeFile
            this.WriteMenuRoot(fileRoot, icon, packageInstalled)
        if writeFolder
            this.WriteMenuRoot(folderRoot, icon, false)
        for i, key in this.menuKeys
        {
            if i > selected.Length || !selected[i]
                continue
            command := this.menuCommands[i]
            if command && !FileExist(A_ScriptDir "\Contextmenu.ahk") && !FileExist(A_ScriptDir "\Contextmenu.exe")
                throw Error("找不到右键菜单程序。")
            label := this.LocalizedMenuLabel(i, ini.%key%)
            invoke := command ? menuPath command : '"' A_ScriptFullPath '"'
            if command = "preview"
                invoke .= ' "%1"'
            if writeFile
                this.WriteMenuItem(fileRoot, this.menuVerbs[i], label, icon, invoke)
            ; 「用 7-Zip 打开」「创建压缩包」「打开设置」对文件夹同样适用
            if writeFolder && (i = 1 || i = 3 || i = 5)
                this.WriteMenuItem(folderRoot, this.menuVerbs[i], label, icon, invoke)
        }
        if writeFile && packageInstalled
            msg := "已更新 SmartZip 右键设置。Windows 11 一级菜单包已安装：文件项由它提供，静态文件子菜单已隐藏；目录项保留静态 SmartZip 子菜单，「显示更多选项」里也只有一份。"
        else if writeFile
            msg := "已更新 SmartZip 右键子菜单。Windows 10 直接显示在一级菜单；Windows 11 默认在「显示更多选项」里，可在上方启用经典菜单。"
        else
            msg := "文件级联未改写：同名 SmartZip 菜单键不属于本程序，已原样保留。"
        if backupDir
            msg .= " 注册表备份：" backupDir
        this.Send("notice", msg)
        if removed.Length
            this.Send("notice", "已清理旧版 SmartZip 菜单项：" this.JoinText(removed, "、"))
        if conflicts.Length
            this.Send("notice", "同名 SmartZip 右键键归属不明或属于其他程序，已保留未改写：" this.JoinText(conflicts, "、"))
    }

    ; 导出当前 SmartZip 菜单相关键，返回备份目录；即使原本没有键也会建目录并生成回滚脚本
    BackupMenuRegistry()
    {
        keys := []
        keys.Push("HKCU\SOFTWARE\Classes\*\shell\SmartZip")
        keys.Push("HKCU\SOFTWARE\Classes\Directory\shell\SmartZip")
        for path in this.legacyMenuRegistry
            keys.Push("HKCU\SOFTWARE\Classes\" path)

        existing := []
        for key in keys
            if this.RegKeyExists(key)
                existing.Push(key)

        stamp := FormatTime(A_Now, "yyyyMMdd-HHmmss")
        dir := A_ScriptDir "\backup\menu-" stamp
        try DirCreate(dir)
        catch as err
            throw Error("无法创建注册表备份目录：" err.Message)
        restore := []
        restore.Push("@echo off")
        restore.Push("chcp 65001 >nul")
        restore.Push("REM Restore SmartZip context menu registry keys captured before applying.")
        ; reg import 只合并、不会删除后来新增的值（例如 LegacyDisable），
        ; 回滚时先把这些已知键整个删掉，再导入当时存在的备份。
        for key in keys
            restore.Push('reg delete "' key '" /f >nul 2>&1')
        for key in existing
        {
            name := RegExReplace(SubStr(key, InStr(key, "Classes\") + 8), '[\\*?/:"<>|]', "_")
            file := dir "\" name ".reg"
            if RunWait('reg.exe export "' key '" "' file '" /y', , "Hide") != 0
                throw Error("注册表备份失败：" key)
            restore.Push('reg import "' file '"')
        }
        FileAppend(this.JoinText(restore, "`r`n"), dir "\restore-menu.cmd", "UTF-8")
        return dir
    }

    JoinText(items, sep := "、")
    {
        out := ""
        for item in items
            out .= (out ? sep : "") item
        return out
    }

    RegKeyExists(key)
    {
        return RunWait('reg.exe query "' key '"', , "Hide") = 0
    }

    ; 组合归属判定：历史键名只是候选，不能单独证明。
    ; 还必须同时有产品路径/元数据（目录段含 SmartZip、或当前程序目录）和历史子命令结构。
    SmartZipMenuRoot(root)
    {
        if !this.RegKeyExists(root)
            return false
        ; 固定键名是已知注册标识之一
        if !(root ~= "i)\\shell\\SmartZip$")
            return false
        ; 历史子命令结构（已知 verb + command 有产品路径证据）
        if !this.HistoricalMenuStructure(root)
            return false
        return true
    }

    ; 产品路径/元数据证据必须同时满足：
    ;   1) 可执行文件名是已知本产品程序（SmartZip.exe / Contextmenu.exe / SmartZip.Settings.exe）；
    ;   2) 路径目录符合 SmartZip 产品目录规则（当前程序目录、SmartZip、SmartZip_4.0、LegacySmartZip 等），
    ;      不是“目录名里碰巧含 smartzip”就算（SmartZipViewer 判模糊）。
    ; 参数、%1、显示名、图标文字、单独 exe 文件名都不参与判断；模糊或缺失即保留。
    ProductPathEvidence(text)
    {
        if !text
            return false
        path := text
        if RegExMatch(text, '^\s*"([^"]+)"', &m)
            path := m[1]
        else if RegExMatch(text, '^\s*([^\s]+)', &m)
            path := m[1]
        path := RegExReplace(path, ',\d+$', "")
        SplitPath(path, &name, &dir)
        if !this.IsKnownSmartZipExe(name)
            return false

        lowDir := StrLower(RTrim(dir, "\"))
        appDir := StrLower(RTrim(A_ScriptDir, "\"))
        appPrefix := appDir "\"
        if (lowDir = appDir || InStr(lowDir, appPrefix) = 1)
            return true
        for segment in StrSplit(lowDir, "\")
            if this.IsSmartZipProductDir(segment)
                return true
        return false
    }

    IsKnownSmartZipExe(name)
    {
        low := StrLower(name)
        return low = "smartzip.exe" || low = "contextmenu.exe" || low = "smartzip.settings.exe"
    }

    ; 合理的产品目录名：SmartZip、SmartZip_4.0、SmartZip-4.0、SmartZip 4.0、LegacySmartZip 等。
    ; SmartZipViewer / SmartZipTools / SmartZip2 这类后面直接跟字母或数字的判模糊。
    IsSmartZipProductDir(segment)
    {
        if (segment = "")
            return false
        if (segment = "%smartzipdir%")
            return true
        if RegExMatch(segment, 'i)^smartzip(?:$|[ _.\-])')
            return true
        if RegExMatch(segment, 'i)smartzip$')
            return true
        return false
    }

    ; 历史子命令结构：至少一个已知 verb，且它的 command 有产品路径证据。
    HistoricalMenuStructure(root)
    {
        for verb in this.menuVerbs
        {
            sub := root "\shell\" verb
            if !this.RegKeyExists(sub)
                continue
            cmd := ""
            try cmd := RegRead(sub "\command")
            if this.ProductPathEvidence(cmd)
                return true
        }
        return false
    }

    ; 旧版平铺键：已知键名 + 命令/图标里的产品路径证据，两者都满足才清理。
    LegacyMenuKeyOwned(root)
    {
        if !this.RegKeyExists(root)
            return false
        for sub in ["", "\command"]
        {
            try cmd := RegRead(root sub)
            catch
                continue
            if this.ProductPathEvidence(cmd)
                return true
        }
        try
        {
            if this.ProductPathEvidence(RegRead(root, "Icon"))
                return true
        }
        return false
    }

    ; 只看活跃的包注册（Package/ClassIndex 里的 SmartZip.Shell_* 子键）；
    ; marker 在 Windows 设置卸载后可能残留，不能作为“包仍存在”的依据。
    ShellPackageInstalled()
    {
        for hive in ["HKCU", "HKLM"]
        {
            classIndex := hive "\Software\Classes\PackagedCom\ClassIndex\" this.shellPackageClsid
            if this.RegKeyExists(classIndex)
            {
                try
                {
                    Loop Reg, classIndex, "K"
                        if InStr(A_LoopRegName, "SmartZip.Shell_") = 1
                            return true
                }
            }
            try
            {
                Loop Reg, hive "\Software\Classes\PackagedCom\Package", "K"
                    if InStr(A_LoopRegName, "SmartZip.Shell_") = 1
                        return true
            }
        }
        return false
    }

    WriteMenuRoot(root, icon, hidden := false)
    {
        RegWrite("SmartZip", "REG_SZ", root, "MUIVerb")
        RegWrite("", "REG_SZ", root, "SubCommands")
        if icon
            RegWrite(icon, "REG_SZ", root, "Icon")
        ; LegacyDisable 让这套静态级联在经典菜单里隐藏；文件项交给 MSIX 提供
        if hidden
            RegWrite("", "REG_SZ", root, "LegacyDisable")
        else
            try RegDelete(root, "LegacyDisable")
    }

    WriteMenuItem(root, verb, label, icon, invoke)
    {
        path := root "\shell\" verb
        RegWrite(label, "REG_SZ", path, "MUIVerb")
        RegWrite(label, "REG_SZ", path)
        if icon
            RegWrite(icon, "REG_SZ", path, "Icon")
        RegWrite(invoke, "REG_SZ", path "\command")
    }

    ClassicMenuActive()
    {
        try RegRead("HKCU\Software\Classes\CLSID\" this.classicMenuClsid[1] "\InprocServer32")
        catch
            return false
        return true
    }

    ApplyClassicMenu(enable)
    {
        for id in this.classicMenuClsid
        {
            root := "HKCU\Software\Classes\CLSID\" id
            if enable
                RegWrite("", "REG_SZ", root "\InprocServer32")
            else
                try RegDeleteKey(root)
        }
        this.Send("classic-menu-status", enable ? "1" : "0")
        try
        {
            DllCall("shell32\SHChangeNotify", "Int", 0x08000000, "UInt", 0, "Ptr", 0, "Ptr", 0)
            ProcessClose("explorer.exe")
            ProcessWaitClose("explorer.exe", 5)
            Sleep(600)
            Run("explorer.exe")
        }
        catch as err
        {
            this.Send("notice", "已保存经典菜单设置，但重启资源管理器失败：" err.Message)
            return
        }
        this.Send("notice", enable ? "已切换为经典右键菜单，资源管理器已重启。" : "已恢复 Windows 11 默认右键菜单，资源管理器已重启。")
    }

    ShortcutPath(name) => A_StartMenu "\..\SendTo\" name ".lnk"

    IsShortcutRegistered(path, command)
    {
        if !FileExist(path)
            return false
        try FileGetShortcut(path, &target, , &args)
        catch
            return false
        return target = A_ScriptFullPath && args = command
    }

    OpenCache()
    {
        dir := PreviewCacheDir()
        try
        {
            if !DirExist(dir)
                DirCreate(dir)
            Run('"' dir '"')
        }
        catch as err
            this.Send("status", "无法打开缓存文件夹：" err.Message)
    }

    ClearCache()
    {
        count := PreviewCacheClear()
        this.Send("notice", "已清理 " count " 个预览缓存文件。")
    }

    Open(key)
    {
        static files := Map("ini", "SmartZip.ini", "log", "SmartZip.log", "debug", "log.txt", "command", "cmdLog.txt")
        if key = "github"
            Run("https://github.com/HeathCHEN/SmartZip")
        else if key = "feedback"
            Run("https://github.com/HeathCHEN/SmartZip/issues/new/choose")
        else if files.Has(key)
        {
            path := A_ScriptDir "\" files[key]
            if FileExist(path)
                Run('"' path '"')
            else
                this.Send("notice", "未找到文件：" files[key])
        }
    }

    Extract(paths)
    {
        this.Send("status", "处理中…")
        try
        {
            this.zip.Init(paths).Exec()
            this.Send("status", "处理完成")
        }
        catch as err
        {
            this.zip.isRunning := false
            this.Send("status", "处理失败")
            this.Send("error", err.Message)
        }
        finally
            this.DeleteProp("dropPending")
    }

    RenderLog()
    {
        if !this.ready
            return
        rows := this.zip.ReadTaskRows()
        this.logRows := Map()
        message := ["tasks", ++this.generation]
        for entry in rows
        {
            this.logRows[entry.key] := entry
            message.Push(entry.key, entry.time, entry.file, this.zip.TaskAction(entry), entry.result ? entry.result : "成功",
                entry.sources.Length, this.zip.CanRetryTask(entry),
                this.zip.CanControlTask(entry) ? 1 : 0, entry.id && this.zip.pausedTasks.Has(entry.id) ? 1 : 0)
        }
        this.Send(message*)
    }

    SendTimeline(generation, key, entry)
    {
        stages := this.zip.TaskTimeline(entry)
        total := this.zip.TaskTimelineTotal(entry)
        hasTiming := this.zip.EntryHasTiming(entry) ? 1 : 0
        batchCount := 1
        ; 只有本版计时结构、且真的带批次号的任务才合并时间轴；旧任务不参与。
        if hasTiming && entry.HasProp("batch") && entry.batch
        {
            siblings := this.BatchSiblings(entry)
            if siblings.Length > 1
            {
                batchCount := siblings.Length
                stages := this.BatchStages(siblings, key)
                total := 0
                for sibling in siblings
                    total := Max(total, this.zip.TaskTimelineTotal(sibling))
            }
        }
        message := ["timeline", generation, key, total, total ? 1 : 0, hasTiming, batchCount,
            entry.HasProp("pauseNote") && entry.pauseNote ? 1 : 0,
            entry.HasProp("endUnknown") && entry.endUnknown ? 1 : 0]
        for stage in stages
            message.Push(stage.id, stage.parent, stage.name, stage.startMs, stage.durMs, stage.status, stage.kind)
        this.Send(message*)
    }

    BatchSiblings(entry)
    {
        siblings := []
        for k, other in this.logRows
        {
            if !this.zip.EntryHasTiming(other)
                continue
            if !other.HasProp("batch") || !other.batch || other.batch != entry.batch
                continue
            siblings.Push(other)
        }
        ; 按提交时刻（同一批次的共享起点）排序；没有提交字段时退回排队顺序，保持稳定。
        loop siblings.Length - 1
        {
            i := A_Index
            while i >= 1 && this.BatchBefore(siblings[i + 1], siblings[i])
            {
                temp := siblings[i], siblings[i] := siblings[i + 1], siblings[i + 1] := temp
                i--
            }
        }
        return siblings
    }

    BatchBefore(a, b)
    {
        sa := a.HasProp("submitted") ? a.submitted : 0
        sb := b.HasProp("submitted") ? b.submitted : 0
        if sa != sb
            return sa < sb
        return a.order < b.order
    }

    ; 同批次任务共用一条时间轴：每个任务一个顶层分组，原阶段 id 重映射后挂到分组下
    BatchStages(siblings, currentKey)
    {
        nextId := 0
        for sibling in siblings
        {
            stageList := this.zip.TaskTimeline(sibling)
            for stage in stageList
            {
                if (stage.id > nextId)
                    nextId := stage.id
            }
        }
        merged := []
        index := 0
        for sibling in siblings
        {
            index += 1
            nextId += 1
            groupId := nextId
            label := "任务 " index "：" this.zip.BaseName(sibling.file)
            if (sibling.key = currentKey)
                label .= "（当前查看）"
            resultText := sibling.result ? sibling.result : "成功"
            label .= "（" resultText "）"
            merged.Push({ id: groupId, parent: 0, name: label,
                startMs: 0, durMs: this.zip.TaskTimelineTotal(sibling),
                status: this.zip.EntryTimingStatus(sibling), kind: "group" })
            stageList := this.zip.TaskTimeline(sibling)
            idMap := Map()
            for stage in stageList
            {
                nextId += 1
                idMap[stage.id] := nextId
            }
            for stage in stageList
            {
                parentId := groupId
                if (stage.parent && idMap.Has(stage.parent))
                    parentId := idMap[stage.parent]
                merged.Push({ id: idMap[stage.id], parent: parentId, name: stage.name,
                    startMs: stage.startMs, durMs: stage.durMs, status: stage.status, kind: stage.kind })
            }
        }
        return merged
    }

    HandleTaskAction(action, entry, value)
    {
        switch action
        {
            case "retry-task":
                if !this.zip.CanRetryTask(entry)
                    return
                for path in entry.sources
                    if !FileExist(path)
                    {
                        this.Send("status", "源文件或文件夹已不存在：" path)
                        return
                    }
                this.zip.StartTask(entry)
                this.Send("status", "已重新启动任务")
            case "pause-task": this.zip.PauseTask(entry)
            case "resume-task": this.zip.ResumeTask(entry)
            case "cancel-task": this.zip.CancelTask(entry)
            case "open-output":
                index := Integer(value)
                if !entry.outputs.Has(index)
                    return
                path := entry.outputs[index]
                if FileExist(path)
                    Run(LTrim(this.zip.TaskPaths([path])))
                else
                    this.Send("status", "产物已移动或删除：" path)
            case "copy-task-path":
                paths := entry.outputs.Length ? entry.outputs : entry.sources
                if !paths.Length
                    return
                value := ""
                for path in paths
                    value .= (A_Index = 1 ? "" : "`r`n") path
                A_Clipboard := value
                this.Send("status", entry.outputs.Length ? "已复制产物路径" : "已复制源路径")
        }
    }

    Close()
    {
        if this.zip.HasOwnProp("temp")
            this.zip.RecycleItem(this.zip.temp, A_LineNumber, true)
        if this.restartAfterClose
        {
            this.Stop()
            command := (A_IsCompiled ? "" : '"' A_AhkPath '" ') '"' A_ScriptFullPath '"'
            Run(command, A_ScriptDir)
        }
        ExitApp(0)
    }
}
