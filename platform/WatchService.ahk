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
    try FileAppend("[" FormatTime(A_Now, "yyyy-MM-dd HH:mm:ss") "] " text Chr(10), dir "\watch.log", "UTF-8")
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

WatchStatusText()
{
    enabled := ini.watchEnabled
    dir := RelativePath(ini.watchDir)
    if !enabled
        return "未启用。开启并保存后，登录 Windows 时会自动在后台监视。"
    if !dir || !DirExist(dir)
        return "已启用，但监视文件夹不存在：" (dir ? dir : "(未填写)")
    if WatchIsRunning()
        return "运行中：" dir "（每 " WatchInterval() " 秒检查；" (ini.watchAuto ? "自动解压" : "发现后提示") "）"
    return "已启用，但监视进程未运行。保存设置或重新登录后会启动。"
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

WatchLoadState()
{
    state := { items: Map(), outputs: Map() }
    path := WatchStatePath()
    if !FileExist(path)
        return state
    try text := FileRead(path, "UTF-8")
    catch
        return state
    for line in StrSplit(text, Chr(10), Chr(13))
    {
        fields := StrSplit(line, Chr(9))
        if fields.Length >= 6 && fields[1] = "item"
        {
            itemPath := CacheDecode(fields[2])
            if itemPath
                state.items[StrLower(itemPath)] := { path: itemPath, sig: fields[3], status: fields[4],
                    time: fields[5], output: CacheDecode(fields[6]) }
        }
        else if fields.Length >= 3 && fields[1] = "output"
        {
            outputPath := RTrim(CacheDecode(fields[2]), "\")
            if outputPath
                state.outputs[StrLower(outputPath)] := { path: outputPath, time: fields[3] }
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
        text .= "item" Chr(9) CacheEncode(item.path) Chr(9) item.sig Chr(9) item.status Chr(9) item.time Chr(9) CacheEncode(item.output) Chr(10)
    }
    count := 0
    for key, output in state.outputs
    {
        count++
        if count > 5000
            continue
        text .= "output" Chr(9) CacheEncode(output.path) Chr(9) output.time Chr(10)
    }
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
        zip.guiShow := true

        this.hidden := Gui("-Caption +ToolWindow", "SmartZip 目录监视")
        this.hidden.OnEvent("Close", (*) => ExitApp(0))
        this.hidden.Show("Hide")

        this.ctx := { zip: zip, state: WatchLoadState(), seen: Map(), prompt: 0, notify: 0,
            extracting: false, watchDir: "" }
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

    static SetupTray()
    {
        A_IconHidden := false
        TraySetIcon(this.TrayIconPath())
        A_IconTip := "SmartZip 下载监视"
        A_TrayMenu.Delete()
        A_TrayMenu.Add("打开 SmartZip 设置", (*) => this.OpenSettings())
        A_TrayMenu.Add("暂停监视", (*) => this.TogglePause())
        A_TrayMenu.Add("立即扫描", (*) => this.ScanNow())
        A_TrayMenu.Add()
        A_TrayMenu.Add("打开监视记录", (*) => this.OpenLog())
        A_TrayMenu.Add("退出下载监视", (*) => ExitApp(0))
        A_TrayMenu.Default := "打开 SmartZip 设置"
        TrayTip("下载监视已启动", "SmartZip 下载监视", 1)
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

    static OpenSettings()
    {
        exe := A_IsCompiled ? '"' A_ScriptFullPath '"' : '"' A_AhkPath '" "' A_ScriptFullPath '"'
        try Run(exe, A_ScriptDir)
    }

    static OpenLog()
    {
        if FileExist(WatchLogPath())
        {
            try Run(WatchLogPath())
        }
        else
            TrayTip("还没有监视记录", "SmartZip 下载监视", 1)
    }

    static TogglePause()
    {
        this.trayPaused := !this.trayPaused
        A_TrayMenu.ToggleCheck("暂停监视")
        A_IconTip := this.trayPaused ? "SmartZip 下载监视（已暂停）" : "SmartZip 下载监视"
        TrayTip(this.trayPaused ? "已暂停扫描" : "已继续扫描", "SmartZip 下载监视", 1)
    }

    static ScanNow()
    {
        this.scanRequested := true
        if this.trayPaused
        {
            this.trayPaused := false
            A_TrayMenu.ToggleCheck("暂停监视")
            A_IconTip := "SmartZip 下载监视"
        }
        TrayTip("正在扫描监视文件夹…", "SmartZip 下载监视", 1)
    }

    static WaitNext()
    {
        interval := Max(3, WatchInterval()) * 1000
        waited := 0
        while waited < interval
        {
            if this.scanRequested || this.stopped
                break
            Sleep(200)
            waited += 200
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
        }
        if this.hidden
            try this.hidden.Destroy()
        try FileDelete(WatchPidPath())
        WatchLog("目录监视已停止")
        this.ctx := 0
    }

    static Tick()
    {
        dir := RTrim(RelativePath(ini.watchDir), "\")
        if !dir || !DirExist(dir)
            return
        this.ctx.watchDir := dir
        ready := [], seenKeys := Map()
        mode := ini.watchRecursive ? "R" : "F"
        loop files dir "\*.*", mode
        {
            path := A_LoopFileFullPath
            seenKeys[StrLower(path)] := true
            item := this.Candidate(path)
            if item
                ready.Push(item)
        }
        stale := []
        for key, entry in this.ctx.seen
            if !seenKeys.Has(key)
                stale.Push(key)
        for key in stale
            this.ctx.seen.Delete(key)
        if !ready.Length
            return
        TrayTip(ini.watchAuto ? "开始自动解压 " ready.Length " 个压缩包" : "发现 " ready.Length " 个可解压的压缩包",
            "SmartZip 下载监视", 1)
        if ini.watchAuto
        {
            for item in ready
                this.Process(item)
        }
        else
            this.ShowPrompt(ready)
    }

    static Candidate(path)
    {
        SplitPath(path, &name, , &ext)
        ext := StrLower(ext)
        if this.TempFile(name, ext)
            return 0
        if !this.ArchiveName(name, ext)
            return 0
        if this.UnderOutput(path)
            return 0
        vol := ArchiveVolumes(path)
        if !vol.isFirst || StrLower(vol.first) != StrLower(path)
            return 0
        if !vol.complete
            return 0
        if !this.ctx.zip.IsArchiveFile(path)
            return 0

        key := StrLower(path)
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
        ; 7-Zip ZS 等分支的格式即使 ini 没列也要识别（与 IsArchiveExt 的内置列表一致）
        for k in ["rar", "zip", "7z", "tar", "gz", "bz2", "xz", "cab", "iso",
            "zst", "tzst", "tzstd", "zstd", "br", "brotli", "lz4", "tlz4", "lz5", "tlz5", "liz", "tliz"]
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
        low := StrLower(RTrim(path, "\"))
        for key, output in this.ctx.state.outputs
            if low = key || InStr(low, key "\") = 1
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
        info := this.ArchiveInfo(item.path)
        if info.encrypted
        {
            this.Mark(item, "skipped")
            WatchLog("跳过加密压缩包: " item.path)
            this.Notify("SmartZip - 下载监视", "发现加密压缩包，需要手动解压：" Chr(10) Chr(10) item.path)
            return
        }
        if info.incomplete
        {
            this.Mark(item, "waiting")
            WatchLog("分卷还没到齐: " item.path)
            return
        }
        if info.invalid
        {
            this.Mark(item, "failed")
            WatchLog("无法读取压缩包: " item.path)
            this.Notify("SmartZip - 下载监视", "无法读取这个压缩包：" Chr(10) Chr(10) item.path)
            return
        }

        this.ctx.extracting := true
        WatchLog("开始自动解压: " item.path)
        try
            result := this.Extract(item.path)
        finally
            this.ctx.extracting := false

        if result.ok
        {
            this.MarkDone(item, result.outputs)
            WatchLog("自动解压完成: " item.path)
        }
        else if this.IncompleteReason(result.reason)
        {
            this.Mark(item, "waiting")
            WatchLog("解压时发现分卷未到齐，等待后重试: " item.path " / " result.reason)
        }
        else
        {
            this.Mark(item, "failed")
            WatchLog("自动解压失败: " item.path " / " result.reason)
            this.Notify("SmartZip - 自动解压失败", item.path Chr(10) Chr(10) result.reason)
        }
    }

    static IncompleteReason(reason)
    {
        for text in ["压缩包不完整", "缺少后续分卷", "缺少分卷", "Unexpected end of archive", "还没下载完"]
            if InStr(reason, text)
                return true
        return false
    }

    static Extract(path)
    {
        zip := this.ctx.zip
        zip.setShow := true
        ; 自动监视只继续解压“单个内层压缩包”的情况。多文件产物里夹带的压缩包通常已经是最终内容，
        ; 再套用全局 nestingMuilt 会把它们解开，造成过度解压。单个内层解压仍尊重常规页的开关。
        nestedMode := ini.nesting ? "single" : "off"
        try zip.Init(["x", "--notify=off", "--open-folder=off", "--nested=" nestedMode, path])
        catch as err
            return { ok: false, reason: "无法启动解压：" err.Message, outputs: [] }
        zip.setShow := true
        zip.guiShow := true
        try zip.Exec()
        catch as err
            return { ok: false, reason: "解压异常：" err.Message, outputs: [] }
        outputs := zip.outputs.Clone()
        reason := ""
        if zip.failures.Length
            reason := zip.failures[1].reason
        else if !zip.successCount
            reason := "没有生成解压结果"
        ok := (zip.successCount > 0) && !zip.failures.Length && !zip.wasCancelled
        return { ok: ok, reason: reason, outputs: outputs }
    }

    static Mark(item, status)
    {
        this.ctx.state.items[StrLower(item.path)] := { path: item.path, sig: item.sig, status: status,
            time: FormatTime(A_Now, "yyyy-MM-dd HH:mm:ss"), output: "" }
        WatchSaveState(this.ctx.state)
    }

    static MarkDone(item, outputs)
    {
        this.ctx.state.items[StrLower(item.path)] := { path: item.path, sig: item.sig, status: "done",
            time: FormatTime(A_Now, "yyyy-MM-dd HH:mm:ss"), output: outputs.Length ? outputs[1] : "" }
        for out in outputs
            this.AddOutputRoot(out)
        WatchSaveState(this.ctx.state)
    }

    static AddOutputRoot(path)
    {
        path := RTrim(path, "\")
        if !path || !FileExist(path)
            return
        low := StrLower(path)
        root := StrLower(RTrim(this.ctx.watchDir, "\"))
        if low = root || InStr(root, low "\") = 1
            return
        this.ctx.state.outputs[low] := { path: path, time: FormatTime(A_Now, "yyyy-MM-dd HH:mm:ss") }
    }

    static ShowPrompt(items)
    {
        if this.ctx.prompt || this.ctx.extracting
            return
        g := Gui("+AlwaysOnTop -MinimizeBox", "SmartZip - 发现可解压的文件")
        g.SetFont("s10")
        g.AddText("w540", "监视文件夹里有下载完成、可以解压的内容：")
        g.AddEdit("w540 h120 ReadOnly", this.PromptText(items))
        extract := g.AddButton("w120 Default", "立即解压")
        later := g.AddButton("w120", "稍后")
        this.ctx.prompt := { gui: g, items: items }
        extract.OnEvent("Click", (*) => this.PromptExtract())
        later.OnEvent("Click", (*) => this.PromptLater())
        g.OnEvent("Close", (*) => this.PromptLater())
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
        try prompt.gui.Destroy()
        for item in prompt.items
            this.Mark(item, "prompted")
        WatchLog("已提示，稍后手动处理: " prompt.items.Length " 项")
    }

    static Notify(title, text)
    {
        if this.ctx.notify
            try this.ctx.notify.gui.Destroy()
        g := Gui("+AlwaysOnTop -MinimizeBox", title)
        g.SetFont("s10")
        g.AddText("w520", text)
        ok := g.AddButton("w100 Default", "知道了")
        this.ctx.notify := { gui: g }
        ok.OnEvent("Click", (*) => this.CloseNotify())
        g.OnEvent("Close", (*) => this.CloseNotify())
        g.Show("w560 Center")
    }

    static CloseNotify()
    {
        if !this.ctx || !this.ctx.notify
            return
        try this.ctx.notify.gui.Destroy()
        this.ctx.notify := 0
    }
}
