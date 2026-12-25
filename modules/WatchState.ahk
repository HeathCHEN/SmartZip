; 下载监视核心状态：路径归一化、Shell 通知、监视记录/状态文件、目录列表与监视进程控制。
; 供 WatchService、设置页下载监视/任务日志与主入口共用；不含具体窗口代码。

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
    suffix := WatchInProgressSuffix()
    len := StrLen(suffix)
    return StrLen(path) > len && SubStr(path, -len) = suffix
}

WatchStripInProgressSuffix(path)
{
    if WatchIsInProgressPath(path)
        return SubStr(path, 1, StrLen(path) - StrLen(WatchInProgressSuffix()))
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
    WriteTextAtomic(path, text, "UTF-8-RAW")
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
    return SelfExecutableCommand() " --watch"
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

; 下载监视解压方式：1 = 静默后台（只关进度/结果窗口，不吞系统通知）；0 = 按右键「智能解压」正常流程展示界面。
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

ClampWatchSeconds(value)
{
    value := Integer(value || 15)
    return value < 3 ? 3 : (value > 3600 ? 3600 : value)
}

WatchInterval() => ClampWatchSeconds(ini.watchInterval)

WatchStable() => ClampWatchSeconds(ini.watchStable)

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
    WriteTextAtomic(path, text, "UTF-8")
}

