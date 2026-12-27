; 下载监视系统通知宿主：独立隐藏进程（SmartZip.exe --watch-notify <队列目录>）通过隐藏托盘图标
; 调用 Shell_NotifyIcon(NIF_INFO) 显示系统通知，点击 NIN_BALLOONUSERCLICK 打开设置到任务列表。
; 不显示托盘图标/窗口/控制台、不注册协议；watcher 退出/未运行时宿主仍在，点击旧通知也能打开任务列表。

; 当前监视进程的数据目录下的通知队列；按自身 exe 路径分组，避免不同程序副本互相串队列。
WatchNotifyQueueRoot()
{
    dir := WatchDataDir()
    return dir "\watch-notify"
}

WatchNotifyPathKey(text)
{
    text := StrLower(String(text))
    crc := DllCall("ntdll\RtlComputeCrc32", "UInt", 0, "Str", text, "UInt", StrLen(text) * 2, "UInt")
    return Format("{:08X}", crc & 0xFFFFFFFF)
}

WatchNotifyQueueDir()
{
    return WatchNotifyQueueRoot() "\" WatchNotifyPathKey(A_ScriptFullPath)
}

WatchNotifyMutexName(queueDir)
{
    return "Local\SmartZip.WatchNotify." WatchNotifyPathKey(queueDir)
}

WatchNotifyHostRunning(queueDir)
{
    mutex := DllCall("OpenMutexW", "UInt", 0x00100000, "Int", false, "Str", WatchNotifyMutexName(queueDir), "Ptr")
    if mutex
    {
        DllCall("CloseHandle", "Ptr", mutex)
        return true
    }
    return false
}

WatchNotifyEnsureHost(queueDir)
{
    if WatchNotifyHostRunning(queueDir)
        return true
    try
    {
        Run(SelfExecutableCommand() " --watch-notify " QuoteArg(queueDir), A_ScriptDir, "Hide")
        return true
    }
    catch
        return false
}

; 通知入队（由 watcher 的 WatchTrayTip 调用）；失败时调用方回退为原 TrayTip。
WatchNotifyPublish(title, text)
{
    queueDir := WatchNotifyQueueDir()
    if !DirExist(queueDir)
        try DirCreate(queueDir)
    if !DirExist(queueDir)
        return false
    if !WatchNotifyEnsureHost(queueDir)
        return false
    global watchNotifySeq
    seq := IsSet(watchNotifySeq) ? watchNotifySeq : 0
    file := ""
    tmp := ""
    loop 100
    {
        seq += 1
        base := Format("{:013}-{:05}", A_TickCount, seq)
        file := queueDir "\" base ".txt"
        tmp := queueDir "\" base ".tmp"
        if !FileExist(file) && !FileExist(tmp)
            break
        file := ""
    }
    watchNotifySeq := seq
    if !file
        return false
    content := CacheEncode(String(title)) "`n" CacheEncode(String(text))
    try
    {
        if FileExist(tmp)
            FileDelete(tmp)
        FileAppend(content, tmp, "UTF-8-RAW")
        FileMove(tmp, file, 0)
        return true
    }
    catch
    {
        try FileDelete(tmp)
        return false
    }
}

; ===== 通知宿主进程入口 =====
WatchNotificationHost(queueDir)
{
    global watchNotifyHostMutex, watchNotifyHostHIcon
    if !queueDir
        return
    try DirCreate(queueDir)
    mutex := DllCall("CreateMutexW", "Ptr", 0, "Int", false, "Str", WatchNotifyMutexName(queueDir), "Ptr")
    if !mutex || A_LastError = 183
    {
        if mutex
            DllCall("CloseHandle", "Ptr", mutex)
        return
    }
    watchNotifyHostMutex := mutex
    OnError(WatchNotifyHostError)
    OnMessage(0x404, WatchTrayMessage)
    ; 更新程序会在安装目录写入 .smartzip_updating，宿主看到后退出，避免占用 exe 阻碍自动更新。
    OnMessage(0x0010, (*) => ExitApp(0))
    WatchNotifyHostIconInit()
    missingSince := 0
    loop
    {
        try
        {
            if FileExist(A_ScriptDir "\.smartzip_updating")
                ExitApp(0)
        }
        catch
        {
        }
        if DirExist(queueDir)
            missingSince := 0
        else if !missingSince
            missingSince := A_TickCount
        else if (A_TickCount - missingSince) > 30000
            ExitApp(0)
        WatchNotifyHostDrain(queueDir)
        Sleep(50)
    }
}

; 通知宿主后台运行不得弹 AHK 错误框；异常时记录日志并安静退出。
WatchNotifyHostError(err, mode)
{
    try WatchLog("通知宿主异常(" mode "): " err.Message)
    ExitApp(1)
}

WatchNotifyHostIconInit()
{
    global watchNotifyHostHIcon
    static NIM_ADD := 0, NIF_MESSAGE := 0x1, NIF_ICON := 0x2, NIF_TIP := 0x4, NIF_STATE := 0x8, NIS_HIDDEN := 0x1
    iconPath := A_ScriptDir "\ico.ico"
    hIcon := 0
    if FileExist(iconPath)
        hIcon := DllCall("LoadImageW", "Ptr", 0, "Str", iconPath, "UInt", 1, "Int", 0, "Int", 0, "UInt", 0x10, "Ptr")
    if !hIcon
        hIcon := DllCall("LoadIconW", "Ptr", 0, "Ptr", 32512, "Ptr")
    watchNotifyHostHIcon := hIcon
    nid := WatchNotifyHostBuffer()
    NumPut("UInt", NIF_MESSAGE | NIF_ICON | NIF_TIP | NIF_STATE, nid, 20)
    NumPut("UInt", 0x404, nid, 24)
    NumPut("Ptr", hIcon, nid, 32)
    StrPut("SmartZip 下载监视", nid.Ptr + 40, 64, "UTF-16")
    NumPut("UInt", NIS_HIDDEN, nid, 296)
    NumPut("UInt", NIS_HIDDEN, nid, 300)
    return DllCall("Shell32\Shell_NotifyIconW", "UInt", NIM_ADD, "Ptr", nid.Ptr, "Int")
}

WatchNotifyHostBuffer()
{
    size := 976
    nid := Buffer(size, 0)
    NumPut("UInt", size, nid, 0)
    NumPut("Ptr", A_ScriptHwnd, nid, 8)
    NumPut("UInt", 1, nid, 16)
    return nid
}

WatchNotifyHostShow(title, body)
{
    global watchNotifyHostHIcon
    static NIM_MODIFY := 1, NIF_INFO := 0x10, NIIF_INFO := 0x1
    nid := WatchNotifyHostBuffer()
    NumPut("UInt", NIF_INFO, nid, 20)
    StrPut(SubStr(String(body), 1, 255), nid.Ptr + 304, 256, "UTF-16")
    NumPut("UInt", 10000, nid, 816)
    StrPut(SubStr(String(title), 1, 63), nid.Ptr + 820, 64, "UTF-16")
    NumPut("UInt", NIIF_INFO, nid, 948)
    return DllCall("Shell32\Shell_NotifyIconW", "UInt", NIM_MODIFY, "Ptr", nid.Ptr, "Int")
}

WatchNotifyHostDrain(queueDir)
{
    if !DirExist(queueDir)
        return
    names := []
    try
    {
        loop files queueDir "\*.txt", "F"
            names.Push(A_LoopFileName)
    }
    catch
        return
    if !names.Length
        return
    ; 按文件名（tick-序号）升序排列，保证通知按入队顺序显示；AHK v2 的 Sort 只接受字符串，这里用插入排序。
    loop names.Length - 1
    {
        i := A_Index
        while i >= 1 && StrCompare(names[i], names[i + 1]) > 0
        {
            temp := names[i], names[i] := names[i + 1], names[i + 1] := temp
            i--
        }
    }
    for name in names
    {
        path := queueDir "\" name
        text := ""
        try text := FileRead(path, "UTF-8")
        catch
            continue
        try FileDelete(path)
        catch
        {
            continue
        }
        if SubStr(text, 1, 1) = Chr(0xFEFF)
            text := SubStr(text, 2)
        title := "SmartZip 下载监视"
        body := ""
        pos := InStr(text, "`n")
        if pos
        {
            title := CacheDecode(Trim(SubStr(text, 1, pos - 1), "`r"))
            body := CacheDecode(SubStr(text, pos + 1))
        }
        else
            body := CacheDecode(Trim(text, "`r`n"))
        WatchNotifyHostShow(title, body)
        Sleep(20)
    }
}

; 托盘气泡点击回调（AHK 托盘图标消息 0x404）：仅 NIN_BALLOONUSERCLICK 触发打开设置到任务列表；
; 通知超时/关闭/隐藏等回调保持原样，不弹窗、不重复通知。
WatchTrayMessage(wParam, lParam, msg, hwnd)
{
    if hwnd != A_ScriptHwnd
        return 0
    if WatchTrayClickIsUserClick(lParam)
        WatchOpenTaskListSettings()
    return 0
}

; 通知点击/深链入口：由独立进程打开设置并定位到任务列表，即使 watcher 已退出/未运行也走同一路径。
WatchOpenTaskListSettings()
{
    try
    {
        DllCall("AllowSetForegroundWindow", "Int", -1)
        Run(SelfExecutableCommand() " " SettingsDeepLinkTaskListArg(), A_ScriptDir)
    }
    catch as err
    {
        try WatchLog("打开任务列表失败: " err.Message)
    }
}
