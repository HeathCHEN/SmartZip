Setting()
{
    try
    {
        exe := SettingsPanel.ExecutablePath()
        for hwnd in WinGetList("SmartZip ahk_exe SmartZip.Settings.exe")
        {
            window := "ahk_id " hwnd
            try runningExe := WinGetProcessPath(window)
            catch
                continue
            if runningExe = exe
            {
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

class SettingsPanel
{
    handle := 0
    pid := 0
    incoming := ""
    generation := 0
    logRows := []
    importRows := []
    ready := false
    updateState := "idle"
    updateRelease := ""
    sections := Map("ext", 1, "extExp", 1, "extForOpen", 1, "renameExt", 1,
        "renameName", 1, "renameExp", 1, "excludeExt", 1, "excludeName", 1, "deleteExp", 1)
    menuKeys := ["openZipName", "unZipName", "addZipName", "unZipCPName", "panelName"]
    menuCommands := ["o", "x", "a", "xc", ""]
    menuRegistry := ["AllFilesystemObjects\shell\OpenZip", "*\shell\UnZip", "AllFilesystemObjects\shell\AddZip", "*\shell\unZipCP", "AllFilesystemObjects\shell\SmartZipPanel"]

    static ExecutablePath()
    {
        exe := A_ScriptDir "\SmartZip.Settings.exe"
        if !A_IsCompiled && !FileExist(exe)
            exe := A_ScriptDir "\build\SmartZip.Settings.exe"
        if !FileExist(exe)
            throw Error("找不到 SmartZip.Settings.exe。请重新解压安装包，或使用 build.ps1 编译源码。")
        return exe
    }

    __New(zip, exe)
    {
        this.zip := zip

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
            Run('"' exe '" ' name ' ' hostPid, A_ScriptDir, , &pid)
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

        zip.setShow := true
        this.pollTimer := ObjBindMethod(this, "Poll")
        this.refreshTimer := ObjBindMethod(zip, "RefreshLog")
        this.checkUpdateTimer := ObjBindMethod(this, "CheckForUpdates")
        OnExit((*) => (this.Stop(), 0))
        SetTimer(this.pollTimer, 50)
        SetTimer(this.refreshTimer, 1000)
    }

    Stop()
    {
        if this.handle
            DllCall("CloseHandle", "Ptr", this.handle), this.handle := 0
        if this.pid
            ProcessWaitClose(this.pid, 2)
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

    Poll()
    {
        if !this.handle
            return
        while DllCall("PeekNamedPipe", "Ptr", this.handle, "Ptr", 0, "UInt", 0, "Ptr", 0, "UInt*", &available := 0, "Ptr", 0)
        {
            if available < 2
                return
            chunk := Buffer(Min(available & ~1, 65536))
            if !DllCall("ReadFile", "Ptr", this.handle, "Ptr", chunk, "UInt", chunk.Size, "UInt*", &read := 0, "Ptr", 0)
                break
            this.incoming .= StrGet(chunk, read // 2, "UTF-16")
            while end := InStr(this.incoming, "`n")
            {
                line := SubStr(this.incoming, 1, end - 1)
                this.incoming := SubStr(this.incoming, end + 1)
                args := StrSplit(line, "`t")
                for i, value in args
                    args[i] := StrReplace(StrReplace(StrReplace(StrReplace(value, "%0A", "`n"), "%0D", "`r"), "%09", "`t"), "%25", "%")
                try this.Dispatch(args)
                catch as err
                {
                    if args[1] = "password-change" || args[1] = "import" || args[1] = "confirm-import"
                        this.Send("password-error", err.Message)
                    else
                        this.Send(args[1] = "save" ? "save-error" : "error", err.Message)
                }
            }
        }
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
            case "reload": Reload()
            case "save": this.Save(args)
            case "password-list": this.SendPasswordList()
            case "password-change": this.ChangePassword(args)
            case "import": this.ImportPasswords(args[2])
            case "confirm-import": this.FinishImport()
            case "register": this.RegisterMenu(args)
            case "clear-log": this.zip.ClearLog()
            case "detail":
                index := Integer(args[3])
                if args[2] = this.generation && this.logRows.Has(index)
                    this.Send("detail", args[2], args[3], this.zip.FormatLogDetail(this.logRows[index]))
            case "check-update": SetTimer(this.checkUpdateTimer, -1)
            case "install-update": this.InstallUpdate()
            case "open": this.Open(args[2])
            case "drop":
                args.RemoveAt(1)
                if !this.zip.HasProp("7z")
                    this.Send("status", "请设置 7-Zip 路径，再到左下角的「关于」选择「重新读取配置」。")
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
            value := ini.%key%
            this.Send("setting", key, (key = "mojibakeExe" && !value) ? "%SmartZipDir%\日文乱码处理软件.exe" : value)
        }
        this.SendPasswordList()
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
        this.Send("meta", MainVersion, buileTime, A_ScriptDir, !!FileExist(A_ScriptDir "\log.txt"), !!FileExist(A_ScriptDir "\cmdLog.txt"))
        this.SendMenuLabels()
        contexts := ["menu", "context"]
        shortcuts := ["menu", "sendto"]
        for i, key in this.menuKeys
        {
            registry := "HKCU\SOFTWARE\Classes\" this.menuRegistry[i] "\command"
            target := i = 5 ? A_ScriptFullPath : A_ScriptDir "\Contextmenu"
            contexts.Push(!!InStr(RegRead(registry, , ""), target))
            shortcuts.Push(this.IsShortcutRegistered(this.ShortcutPath(ini.%key%), this.menuCommands[i]))
        }
        this.Send(contexts*)
        this.Send(shortcuts*)

        this.zip.logMax := this.ReadLogLimit()
        this.zip.LoadLog()
        this.ready := true
        this.RenderLog()
        this.Send("ready")
        if !A_IsCompiled
            this.SetUpdateStatus("unavailable", , "源码运行模式，自动更新仅适用于编译版。")
        else if ini.autoUpdate
            SetTimer(this.checkUpdateTimer, -1)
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

    SendMenuLabels()
    {
        message := ["menu-labels"]
        for key in this.menuKeys
            message.Push(ini.%key%)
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
        for key, value in changes
            if !(ini.%key% == value)
                ini.setWrite(key, value)
        for section, values in sections
            this.SaveRuleSection(section, values)

        if changes.Has("logMax")
        {
            this.zip.logMax := this.ReadLogLimit()
            this.zip.LoadLog()
            this.RenderLog()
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
    }

    SaveRuleSection(section, values)
    {
        counts := Map()
        if section = "password"
        {
            pinfo := ReadPasswordSection(ini.path)
            for i, value in pinfo.values
                counts[value] := pinfo.counts.Has(i) ? pinfo.counts[i] : 0
        }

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
        if section != "password"
        {
            ; An explicitly cleared list is different from a missing section in an older INI.
            if !values.Length
                ini.Write("", 1, section)
            return
        }

        for i, password in values
        {
            count := counts.Has(password) ? counts[password] : 0
            if ini.Read(i, "", "passwordSort") != count
                ini.Write(count, i, "passwordSort")
        }
        loop
        {
            index := values.Length + A_Index
            if !IsNumber(ini.Read(index, , "passwordSort"))
                break
            ini.Delete("passwordSort", index)
        }
    }

    ReadLogLimit()
    {
        value := ini.logMax
        return IsInteger(value) ? Max(1, Integer(value)) : 100
    }

    SendPasswordList(changed := false)
    {
        pinfo := ReadPasswordSection(ini.path)
        message := [changed ? "passwords-changed" : "rules", "password"]
        for i, value in pinfo.values
            message.Push(value, pinfo.counts[i])
        this.Send(message*)
    }

    ChangePassword(args)
    {
        operation := args[2]
        values := ReadPasswordSection(ini.path).values
        if operation = "add"
        {
            if values.Length >= 2000
                throw Error("密码库已达到 2000 条。请先删除一条再新增。")
            position := values.Length + 1
            replacement := args[3]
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
            {
                this.SendPasswordList()
                throw Error("这条密码已从密码库移除，列表已刷新。")
            }
            if operation = "delete"
            {
                values.RemoveAt(position)
                this.SaveRuleSection("password", values)
                this.SendPasswordList(true)
                return
            }
            if operation != "replace"
                throw Error("未知密码操作。")
            replacement := args[4]
        }

        if !PasswordIsSane(replacement) || InStr(replacement, "`r") || InStr(replacement, "`n")
            throw Error("请输入 1 到 256 个有效字符的密码。")
        for i, value in values
            if i != position && value == replacement
                throw Error("密码库里已经有这条密码。")

        if operation = "add"
            values.Push(replacement)
        else
            values[position] := replacement
        this.SaveRuleSection("password", values)
        this.SendPasswordList(true)
    }

    ImportPasswords(path)
    {
        SplitPath(path, , , &ext)
        text := ReadTextFileAuto(path)
        if ext = "ini"
        {
            this.importRows := ParseIniPasswordValues(text)
            this.FinishImport()
            return
        }
        this.importRows := StrSplit(text, "`n", "`r")
        this.Send("import-preview", this.importRows.RemoveAt(1))
    }

    FinishImport()
    {
        values := ReadPasswordSection(ini.path).values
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
                seen[password] := true
                added++
            }
        }
        this.importRows := []
        if added
            this.SaveRuleSection("password", values)
        this.SendPasswordList(true)
        this.Send("status", "已导入 " added " 条密码")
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
        any := false
        for i, key in this.menuKeys
        {
            label := ini.%key%
            command := this.menuCommands[i]
            selected := args[i + 2] = "1"
            any := any || selected
            if sendTo
            {
                link := this.ShortcutPath(label)
                if selected && !this.IsShortcutRegistered(link, command)
                    FileCreateShortcut(A_ScriptFullPath, link, , command)
                else if !selected
                    try FileDelete(link)
            }
            else
            {
                path := "HKCU\SOFTWARE\Classes\" this.menuRegistry[i]
                if selected
                {
                    if i != 5 && !FileExist(A_ScriptDir "\Contextmenu.ahk") && !FileExist(A_ScriptDir "\Contextmenu.exe")
                        throw Error("找不到右键菜单程序。")
                    icon := FileExist(candidate := RelativePath(ini.icon)) ? candidate : ""
                    RegWrite(icon, "REG_SZ", path, "Icon")
                    RegWrite(label, "REG_SZ", path)
                    RegWrite(i = 5 ? '"' A_ScriptFullPath '"' : menuPath command, "REG_SZ", path "\command")
                }
                else
                    try RegDeleteKey(path)
            }
        }
        this.Send("notice", (any ? "已注册" : "已删除") (sendTo ? "发送到菜单" : "右键菜单"))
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
        rows := this.zip.ReadLiveLogs()
        loop this.zip.logs.Length
            rows.Push(this.zip.logs[this.zip.logs.Length - A_Index + 1])
        this.logRows := rows
        message := ["logs", ++this.generation]
        for entry in rows
            message.Push(entry.time, entry.file, entry.result ? entry.result : "成功")
        this.Send(message*)
    }

    Close()
    {
        if this.zip.HasOwnProp("temp")
            this.zip.RecycleItem(this.zip.temp, A_LineNumber, true)
        ExitApp(0)
    }
}
