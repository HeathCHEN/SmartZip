; SmartZip 公共核心：解压前预览缓存指纹/路径/清理与旧缓存清理。
; 供 ArchivePreview 与设置页缓存页共用。

; 通用 SHA-256（十六进制大写），按传入的 Buffer 顺序连续哈希。
PreviewSha256Hex(buffers)
{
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
            for buf in buffers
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

PreviewUtf8Buffer(text)
{
    bytes := StrPut(text, "UTF-8") - 1
    if (bytes < 0)
        bytes := 0
    buf := Buffer(bytes + 1, 0)
    if (bytes > 0)
        StrPut(text, buf, "UTF-8")
    buf.Size := bytes
    return buf
}

PreviewTextSha256(text)
{
    return PreviewSha256Hex([PreviewUtf8Buffer(text)])
}

; 单个文件指纹：大小 + 修改时间 + 首/中/尾各 1MB 的 SHA-256。
; 整包 SHA-256 在几十 GB 的压缩包上要读完全部数据，会让预览比解压还慢，所以只抽样。
PreviewFileSampleHash(path)
{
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
    return PreviewSha256Hex([stamp, head, mid, tail])
}

; 分卷成员的小指纹：大小 + 修改时间 + 首尾各 64KB，避免只改后续卷内容却沿用旧缓存。
PreviewVolumeSideHash(path)
{
    if !path || !FileExist(path) || DirExist(path)
        return ""
    try
    {
        size := FileGetSize(path)
        if (size <= 0)
            return ""
        mtime := FileGetTime(path, "M")
        chunk := Min(65536, size)
        head := Buffer(chunk, 0)
        tail := Buffer(chunk, 0)
        f := FileOpen(path, "r")
        try
        {
            if (f.RawRead(head, head.Size) != head.Size)
                return ""
            f.Seek(size - tail.Size)
            if (f.RawRead(tail, tail.Size) != tail.Size)
                return ""
        }
        finally f.Close()
        stamp := Buffer(16, 0)
        NumPut("Int64", size, stamp, 0)
        NumPut("Int64", Integer(mtime), stamp, 8)
        return PreviewSha256Hex([stamp, head, tail])
    }
    catch
        return ""
}

PreviewFileHash(path)
{
    ; 单卷保持既有指纹算法（旧树/目录缓存仍可命中）。
    base := PreviewFileSampleHash(path)
    if !base
        return ""
    ; 分卷组：任何同组成员变化/缺失/为空都必须改变指纹。
    try
    {
        vol := ArchiveDetect.Volumes(path)
        if !IsObject(vol) || !vol.HasOwnProp("volumes")
            return base
        if vol.volumes.Length <= 1 && vol.missing.Length = 0
            && (!vol.HasOwnProp("zero") || vol.zero.Length = 0)
            return base
        parts := ["primary|" base]
        for vp in vol.volumes
        {
            if StrLower(vp) = StrLower(path)
                continue
            parts.Push("vol|" StrLower(vp) "|" FileGetSize(vp) "|" FileGetTime(vp, "M") "|" PreviewVolumeSideHash(vp))
        }
        for name in vol.missing
            parts.Push("missing|" StrLower(name))
        if vol.HasOwnProp("zero")
            for zp in vol.zero
                parts.Push("zero|" StrLower(zp))
        combined := ""
        for part in parts
            combined .= (combined != "" ? "`n" : "") part
        result := PreviewTextSha256(combined)
        return result != "" ? result : base
    }
    catch
        return base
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

; 中断遗留的临时写入文件（preview_*.cache.tmp.<pid>）可被裁剪/清理；保留当前进程正在写的。
PreviewCacheTempResidual(path)
{
    SplitPath(path, &name)
    if !RegExMatch(name, "i)\.tmp\.(\d+)$", &m)
        return false
    return Integer(m[1]) != DllCall("GetCurrentProcessId", "UInt")
}

; 清理本进程/崩溃进程留下的预览缓存临时写入文件。
; 不传 includeCurrent 时保留当前进程正在写的临时文件；其它仍在运行的进程（PID 存活）
; 的临时文件默认跳过，避免误删并发预览正在写入的数据。
PreviewCacheCleanupTemp(includeCurrent := false)
{
    dir := PreviewCacheDir()
    if !DirExist(dir)
        return 0
    cur := DllCall("GetCurrentProcessId", "UInt")
    removed := 0
    loop files dir "\preview_*.cache.tmp.*"
    {
        SplitPath(A_LoopFilePath, &name)
        if !RegExMatch(name, "i)\.tmp\.(\d+)$", &m)
            continue
        pid := Integer(m[1])
        if pid = cur
        {
            if !includeCurrent
                continue
        }
        else if pid > 0 && ProcessExist(pid)
            continue
        try
        {
            FileDelete(A_LoopFilePath)
            removed++
        }
    }
    return removed
}

PreviewCacheTrim()
{
    dir := PreviewCacheDir()
    if !DirExist(dir)
        return
    ; 0 表示不限制；只有空值才回退默认值（AHK 中 "0" 在 || 里为假，不能直接 || 默认值）。
    maxMB := Max(0, IniIntDefault("previewCacheMaxMB", 200))
    maxDays := Max(0, IniIntDefault("previewCacheMaxDays", 30))
    maxFiles := Max(0, IniIntDefault("previewCacheMaxFiles", 200))
    ; 顺手清掉异常退出留下的临时写入文件（保留当前/仍在运行的其它进程）。
    PreviewCacheCleanupTemp(false)
    arr := []
    loop files dir "\preview_*.cache"
        arr.Push({ path: A_LoopFilePath, time: FileGetTime(A_LoopFilePath, "M"), size: FileGetSize(A_LoopFilePath) })
    SortByTimeDesc(arr)
    total := 0, kept := 0
    for item in arr
    {
        expired := maxDays > 0 && DateDiff(A_Now, item.time, "Days") > maxDays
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
    ; 同时清理崩溃/中断遗留的临时写入文件，避免清理后仍残留 preview_*.cache.tmp.*。
    count += PreviewCacheCleanupTemp(false)
    return count
}
