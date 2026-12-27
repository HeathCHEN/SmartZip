; SmartZip 公共核心：解压前预览缓存指纹/路径/清理。
; 供 ArchivePreview、任务结果记录、设置页缓存页共用。

PreviewFileHash(path)
{
    ;预览缓存指纹：大小 + 修改时间 + 首/中/尾各 1MB 的 SHA-256。
    ;整包 SHA-256 在几十 GB 的压缩包上要读完全部数据，会让预览比解压还慢，所以只抽样。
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
            for buf in [stamp, head, mid, tail]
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

PreviewCacheTrim()
{
    dir := PreviewCacheDir()
    if !DirExist(dir)
        return
    maxMB := Integer(ini.Read("previewCacheMaxMB", "200", "set") || 200)
    maxDays := Integer(ini.Read("previewCacheMaxDays", "30", "set") || 30)
    maxFiles := Integer(ini.Read("previewCacheMaxFiles", "200", "set") || 200)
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
    return count
}

