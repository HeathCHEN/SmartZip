; 设置/工具窗口连接层：命名管道与 SmartZip.Settings.exe 通信，启动设置窗口入口 Setting()。

Setting(initialPage := "")
{
    if FileExist(UpdateFailedPath())
    {
        failed := ""
        try failed := Trim(FileRead(UpdateFailedPath(), "UTF-8"))
        try FileDelete(UpdateFailedPath())
        MsgBox("上次更新" (failed ? "到 " failed : "") "没有完成，SmartZip 已继续使用当前版本。`n`n可在「关于」页重新检查更新，或用「回滚到上一版本」恢复更新前的程序文件。`n`n详细记录见程序目录的 update.log。",
            app " - 更新未完成", "Icon!")
    }
    page := SettingsPageKeyNormalize(initialPage)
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
                if page != "" && SettingsPostNavigateMessage(hwnd)
                    WinActivate(window)
                ExitApp(0)
            }
        }
        zip.settingsPanel := SettingsPanel(zip, exe, page)
        ; 深链打开时等设置窗口出现并置前，避免由后台 watcher 拉起后落在其他窗口后面。
        if page != ""
            SettingsActivateWindow(exe, 3000)
    }
    catch as err
    {
        MsgBox(err.Message, "SmartZip 设置", "IconX")
        ExitApp(1)
    }
}

; 向已打开的设置窗口发送页面切换消息（注册窗口消息）；不额外启动第二个设置窗口。
SettingsPostNavigateMessage(hwnd)
{
    msgId := DllCall("RegisterWindowMessageW", "Str", SettingsDeepLinkMessageName(), "UInt")
    if !msgId
        return false
    return DllCall("PostMessageW", "Ptr", hwnd, "UInt", msgId, "Ptr", 0, "Ptr", 0, "Int") ? true : false
}

; 等待指定设置窗口出现并恢复/置前（最多 timeoutMs 毫秒）；找不到时静默返回 false。
SettingsActivateWindow(exe, timeoutMs := 3000)
{
    deadline := A_TickCount + timeoutMs
    loop
    {
        for hwnd in WinGetList("SmartZip ahk_exe SmartZip.Settings.exe")
        {
            window := "ahk_id " hwnd
            try
            {
                if WinGetTitle(window) != "SmartZip 设置"
                    continue
                if WinGetProcessPath(window) != exe
                    continue
            }
            catch
                continue
            if WinGetMinMax(window) = -1
                WinRestore(window)
            WinActivate(window)
            return true
        }
        if A_TickCount >= deadline
            return false
        Sleep(40)
    }
}

class SmartZipWindowConnection
{
    handle := 0
    pid := 0
    incoming := ""
    initialPage := ""

    static ExecutablePath()
    {
        exe := A_ScriptDir "\SmartZip.Settings.exe"
        if !A_IsCompiled && !FileExist(exe)
            exe := A_ScriptDir "\build\SmartZip.Settings.exe"
        if !FileExist(exe)
            throw Error("找不到 SmartZip.Settings.exe。请重新解压安装包，或使用 build.ps1 编译源码。")
        return exe
    }

    __New(exe, windowType := "settings", appearance := "", language := "", initialPage := "")
    {
        this.initialPage := SettingsPageKeyNormalize(initialPage)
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
            ; 设置窗口和工具窗口都要在启动前带上外观、语言和初始页面，窗口第一帧就是目标主题/语言/页面。
            args := SettingsWindowCommandArgs(windowType, appearance, language, this.initialPage)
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

    Stop(force := false)
    {
        if this.handle
            DllCall("CloseHandle", "Ptr", this.handle), this.handle := 0
        if this.pid
        {
            pid := this.pid
            this.pid := 0
            ProcessWaitClose(pid, 2)
            ; 取消预览密码弹窗时，关掉管道后若子窗口仍残留则终止，避免宿主/设置进程悬挂。
            if force && ProcessExist(pid)
                try ProcessClose(pid)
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
