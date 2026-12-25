; 下载监视分卷等待队列：持久化暂存尚未凑齐的分卷信息，运行中按内置卷信息/文件名快速复查。
; 供 WatchService 与解压流程共用；不依赖窗口/设置页。

WatchPendingVolumesPath()
{
    return WatchDataDir() "\watch-pending-volumes.txt"
}

; 分卷路径统一规范化，并去掉下载监视临时加上的 .解压中 占用后缀。
WatchPendingPath(path)
{
    p := WatchNormalizePath(path)
    if p && WatchIsInProgressPath(p)
        p := WatchNormalizePath(WatchStripInProgressSuffix(p))
    return p
}

WatchPendingJoinList(list)
{
    text := ""
    for item in list
    {
        path := IsObject(item) ? (item.HasProp("path") ? item.path : "") : item
        if !path
            continue
        text .= (text != "" ? "|" : "") CacheEncode(WatchPendingPath(path))
    }
    return text
}

WatchPendingSplitList(text)
{
    list := []
    if !text
        return list
    seen := Map()
    for item in StrSplit(text, "|")
    {
        if item = ""
            continue
        path := WatchPendingPath(CacheDecode(item))
        if !path
            continue
        key := WatchPathKey(path)
        if seen.Has(key)
            continue
        seen[key] := true
        list.Push(path)
    }
    return list
}

WatchLoadPendingVolumes()
{
    store := { entries: [], done: Map() }
    path := WatchPendingVolumesPath()
    if !FileExist(path)
        return store
    try text := WithConfigFileLock(path, () => FileRead(path, "UTF-8"))
    catch
        return store
    if SubStr(text, 1, 1) = Chr(0xFEFF)
        text := SubStr(text, 2)
    for line in StrSplit(text, "`n", "`r")
    {
        if !line
            continue
        fields := StrSplit(line, "`t")
        if fields.Length >= 12 && fields[1] = "pending"
        {
            entry := {
                id: CacheDecode(fields[2]),
                dir: WatchNormalizePath(CacheDecode(fields[3])),
                baseName: CacheDecode(fields[4]),
                format: CacheDecode(fields[5]),
                kind: CacheDecode(fields[6]),
                first: WatchNormalizePath(CacheDecode(fields[7])),
                members: WatchPendingSplitList(fields[8]),
                sources: WatchPendingSplitList(fields[9]),
                created: fields[10],
                updated: fields[11],
                reason: CacheDecode(fields[12]),
                seed: "",
                sig: "",
                sigTime: 0,
                wasComplete: false
            }
            if entry.members.Length
                entry.seed := entry.members[1]
            else if entry.first
                entry.seed := entry.first
            if entry.dir || entry.first || entry.members.Length
                store.entries.Push(entry)
        }
        else if fields.Length >= 3 && fields[1] = "done"
            store.done[CacheDecode(fields[2])] := { time: fields[3] }
    }
    return store
}

WatchSavePendingVolumes(store)
{
    if !store || !WatchEnsureDir()
        return
    text := "version`t1`n"
    for entry in store.entries
    {
        text .= "pending`t" CacheEncode(entry.id)
            . "`t" CacheEncode(entry.dir)
            . "`t" CacheEncode(entry.baseName)
            . "`t" CacheEncode(entry.format)
            . "`t" CacheEncode(entry.kind)
            . "`t" CacheEncode(entry.first)
            . "`t" WatchPendingJoinList(entry.members)
            . "`t" WatchPendingJoinList(entry.sources)
            . "`t" entry.created
            . "`t" entry.updated
            . "`t" CacheEncode(entry.reason ? entry.reason : "") "`n"
    }
    for fp, info in store.done
        text .= "done`t" CacheEncode(fp) "`t" info.time "`n"
    try WithConfigFileLock(WatchPendingVolumesPath(), () => WatchWriteTextAtomic(WatchPendingVolumesPath(), text))
    catch
    {
    }
}

WatchPendingDoneHas(store, fp)
{
    return fp && store && store.done && store.done.Has(fp)
}

WatchPendingMarkDone(store, fp)
{
    if !fp || !store
        return
    store.done[fp] := { time: FormatTime(A_Now, "yyyy-MM-dd HH:mm:ss") }
    ; 等待队列只需短期防重复解压，最多保留 500 条。
    if store.done.Count > 500
    {
        oldestKey := "", oldestTime := ""
        for key, info in store.done
        {
            if !oldestTime || StrCompare(info.time, oldestTime) < 0
                oldestKey := key, oldestTime := info.time
        }
        if oldestKey
            store.done.Delete(oldestKey)
    }
}

WatchPathListAdd(paths, seen, path)
{
    if !path
        return
    p := WatchPendingPath(path)
    if !p
        return
    key := WatchPathKey(p)
    if seen.Has(key)
        return
    seen[key] := true
    paths.Push(p)
}

WatchReportMemberPaths(report)
{
    paths := [], seen := Map()
    if !IsObject(report)
        return paths
    if report.HasProp("members") && IsObject(report.members)
    {
        for item in report.members
        {
            if IsObject(item)
            {
                if item.HasProp("path")
                    WatchPathListAdd(paths, seen, item.path)
            }
            else
                WatchPathListAdd(paths, seen, item)
        }
    }
    if report.HasProp("vol") && IsObject(report.vol) && report.vol.HasProp("volumes")
    {
        for path in report.vol.volumes
            WatchPathListAdd(paths, seen, path)
    }
    if report.HasProp("first") && report.first && FileExist(report.first)
        WatchPathListAdd(paths, seen, report.first)
    return paths
}

WatchVolumeFileCrc(path)
{
    try
    {
        size := FileGetSize(path)
        if size <= 0
            return "0"
        f := FileOpen(path, "r")
        len := Min(size, 65536)
        buf := Buffer(len, 0)
        read := f.RawRead(buf, len)
        f.Close()
        crc := DllCall("ntdll\RtlComputeCrc32", "UInt", 0, "Ptr", buf.Ptr, "UInt", read, "UInt")
        return Format("{:08X}", crc & 0xFFFFFFFF)
    }
    catch
        return ""
}

WatchVolumeGroupFingerprint(report)
{
    first := report.HasProp("first") ? WatchPendingPath(report.first) : ""
    if !first || !FileExist(first)
    {
        members := WatchReportMemberPaths(report)
        if members.Length
            first := members[1]
    }
    if !first || !FileExist(first)
        return ""
    kind := report.HasProp("kind") ? report.kind : ""
    return StrLower(kind) "|" FileGetSize(first) "|" WatchVolumeFileCrc(first)
}
