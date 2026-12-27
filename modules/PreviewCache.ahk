; SmartZip 公共核心：解压前预览缓存指纹/路径/清理。
; 供 ArchivePreview、任务结果记录、设置页缓存页共用。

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
    ; 单卷保持 4.15.51 的原始指纹算法（旧 r1/r2/树缓存仍可命中）。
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

; pathMayBeMissing=true 时允许用「原始源路径 + 已知指纹」计算缓存键（下载监视还原原名前的 .解压中 结果）。
PreviewCacheFile(path, keyExtra := "", hash := "", pathMayBeMissing := false)
{
    if !path
        return ""
    if !pathMayBeMissing && !FileExist(path)
        return ""
    if hash = ""
    {
        if !FileExist(path)
            return ""
        hash := PreviewFileHash(path)
    }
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

; ===== 上次实际结果缓存（r1 明文 / r2 密码库密封）=====
; r1 继续用于未使用密码的任务；开启密码库保护且任务用过密码时写 r2：
; 包内文件名清单、源路径等全部放在 PasswordVault.Seal 的 AES-256-GCM 密文里，
; 磁盘上只保留 r2 版本号、指纹 hash、当前密码库标识 vault= 和加密块。读取端兼容旧 r1。

PreviewActualResultText(source, hash, taskId, time, rules, truncated, entries)
{
    nl := Chr(10)
    text := "r1" nl "path=" CacheEncode(source) nl "hash=" hash nl "task=" taskId
        . nl "time=" time nl "rules=" rules nl "truncated=" (truncated ? 1 : 0) nl
    for item in entries
        text .= item nl
    return text
}

; 结果缓存 r2 正文的 UTF-8 安全上限：PasswordVault 的 base64 读取上限为 4,000,000 字符，
; 对应密文 3,000,000 字节（44 字节 salt/nonce/tag + 明文），预留头部/估算余量。
PreviewActualResultMaxPlainBytes() => 2999000

PreviewActualResultFits(text)
{
    try
        return (StrPut(text, "UTF-8") - 1) <= PreviewActualResultMaxPlainBytes()
    catch
        return false
}

; 生成保证「写后必可读」的 r1 正文：超过上限时从尾部裁剪条目并置 truncated=1。
; 返回 { text, entries, truncated }；text="" 表示连最小头部都超限（调用方应跳过写入）。
PreviewActualResultFitText(source, hash, taskId, time, rules, truncated, entries)
{
    nl := Chr(10)
    header := "r1" nl "path=" CacheEncode(source) nl "hash=" hash nl "task=" taskId
        . nl "time=" time nl "rules=" rules nl "truncated=0" nl
    limit := PreviewActualResultMaxPlainBytes()
    used := StrPut(header, "UTF-8") - 1
    kept := []
    over := false
    for item in entries
    {
        bytes := StrPut(item, "UTF-8") - 1 + 1
        if used + bytes > limit
        {
            over := true
            break
        }
        kept.Push(item)
        used += bytes
    }
    if over
        truncated := true
    if !kept.Length
        return { text: "", entries: kept, truncated: truncated }
    return { text: PreviewActualResultText(source, hash, taskId, time, rules, truncated, kept)
        , entries: kept, truncated: truncated }
}

; 用已解锁的密码库凭据密封 r1 正文，输出 r2 缓存文件文本（复用 PasswordVault.Seal 格式）。
; vault= 记录当前密码库标识（盐的哈希 id）；主密码轮换后旧缓存可据此优雅识别为失效。
PreviewActualResultSeal(r1Text, hash, credential, mode, vaultId := "")
{
    if !vaultId && credential && credential.HasOwnProp("id")
        vaultId := credential.id
    nl := Chr(10)
    header := "r2" nl "hash=" hash
    if vaultId != ""
        header .= nl "vault=" vaultId
    return header nl PasswordVault.Seal(r1Text, credential, mode)
}

; 解析 r1 正文 -> { source, hash, task, time, rules, truncated, entries: [{kind,path,size}] }
PreviewActualResultParseBody(body)
{
    lines := StrSplit(body, "`n", "`r")
    if lines.Length < 7 || lines[1] != "r1"
        return ""
    meta := { source: CacheDecode(SubStr(lines[2], 6)), hash: SubStr(lines[3], 6),
        task: SubStr(lines[4], 6), time: SubStr(lines[5], 6), rules: SubStr(lines[6], 7),
        truncated: SubStr(lines[7], 11) = "1", entries: [] }
    loop lines.Length
    {
        i := A_Index
        if i <= 7
            continue
        line := lines[i]
        if line = ""
            continue
        parts := StrSplit(line, Chr(9))
        if parts.Length < 2
            continue
        entryPath := CacheDecode(parts[2])
        if parts[1] = "D"
            meta.entries.Push({ kind: "D", path: entryPath, size: 0 })
        else if parts[1] = "F" && parts.Length >= 3
            meta.entries.Push({ kind: "F", path: entryPath, size: Integer(parts[3]) })
    }
    return meta
}

; 读取并校验一份上次实际结果缓存（r1 明文 / r2 密封）。
; credential: 当前会话已解锁密码库的凭据（0 表示没有）；
; password: 用户输入的主密码（0 或空表示未输入），仅用于本地派生后尝试解密 r2；
; expectedVaultId: 当前密码库标识；提供时 r2 必须属于同一密码库，否则返回 stale-vault。
; 返回 { status: ok|none|need-unlock|wrong-password|stale-vault|corrupt|mismatch, format, meta, credential? }
; need-unlock/wrong-password/stale-vault 不返回任何 meta/文件名，避免把密文当命中或泄露内容。
PreviewActualResultLoad(file, expectedSource, expectedHash, credential := 0, password := "", expectedVaultId := "")
{
    if !file || !FileExist(file)
        return { status: "none", format: "", meta: "" }
    try text := FileRead(file, "UTF-8")
    catch
        return { status: "corrupt", format: "", meta: "" }
    lines := StrSplit(text, "`n", "`r")
    if !lines.Length
        return { status: "corrupt", format: "", meta: "" }
    if lines[1] = "r1"
    {
        meta := PreviewActualResultParseBody(text)
        if !meta
            return { status: "corrupt", format: "r1", meta: "" }
        if StrLower(meta.source) != StrLower(expectedSource) || meta.hash != expectedHash
            return { status: "mismatch", format: "r1", meta: "" }
        return { status: "ok", format: "r1", meta: meta }
    }
    if lines[1] != "r2"
        return { status: "corrupt", format: "", meta: "" }
    headerHash := ""
    headerVault := ""
    for line in lines
    {
        if SubStr(line, 1, 1) = "["
            break
        if RegExMatch(line, "^hash=(.*)$", &m)
            headerHash := m[1]
        else if RegExMatch(line, "^vault=([0-9A-Fa-f]+)$", &m)
            headerVault := m[1]
    }
    if !headerHash
        return { status: "corrupt", format: "r2", meta: "" }
    if headerHash != expectedHash
        return { status: "mismatch", format: "r2", meta: "" }
    ; 旧密码库（主密码轮换后新盐/新 id）的旧 r2：直接判失效，不再拿当前密码库提示框试密码。
    if headerVault != "" && expectedVaultId != "" && StrLower(headerVault) != StrLower(expectedVaultId)
        return { status: "stale-vault", format: "r2", meta: "" }
    try vault := PasswordVault.Parse(text)
    catch
        return { status: "corrupt", format: "r2", meta: "" }
    if !IsObject(vault)
        return { status: "corrupt", format: "r2", meta: "" }
    if headerVault != "" && StrLower(headerVault) != StrLower(vault.id)
        return { status: "corrupt", format: "r2", meta: "" }
    ; 兼容 4.15.51 未写 vault= 头的旧 r2：只要密文自带盐 id 与当前 vault 不一致同样判失效。
    if expectedVaultId != "" && StrLower(vault.id) != StrLower(expectedVaultId)
        return { status: "stale-vault", format: "r2", meta: "" }
    if !credential && password = ""
        return { status: "need-unlock", format: "r2", meta: "", vault: vault }
    if password != "" && !credential
    {
        try credential := PasswordVault.Derive(password, vault.salt)
        catch
            return { status: "wrong-password", format: "r2", meta: "", vault: vault }
    }
    if !credential || !PasswordVault.Matches(vault, credential)
    {
        ; 凭据不属于这一份密封缓存（例如密码库轮换后 salt 已变化），提示重新输入主密码。
        return { status: "need-unlock", format: "r2", meta: "", vault: vault }
    }
    try body := PasswordVault.Open(vault, credential)
    catch
        return { status: password != "" ? "wrong-password" : "corrupt", format: "r2", meta: "", vault: vault }
    meta := PreviewActualResultParseBody(body)
    if !meta
        return { status: "corrupt", format: "r2", meta: "", vault: vault }
    if StrLower(meta.source) != StrLower(expectedSource) || meta.hash != expectedHash
        return { status: "mismatch", format: "r2", meta: "", vault: vault }
    return { status: "ok", format: "r2", meta: meta, credential: credential }
}

; 中断遗留的临时写入文件（preview_*.cache.tmp.<pid>）可被裁剪/清理；保留当前进程正在写的。
PreviewCacheTempResidual(path)
{
    SplitPath(path, &name)
    if !RegExMatch(name, "i)\.tmp\.(\d+)$", &m)
        return false
    return Integer(m[1]) != DllCall("GetCurrentProcessId", "UInt")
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
    ; 顺手清掉异常退出留下的临时写入文件（非当前进程）。
    loop files dir "\preview_*.cache.tmp.*"
        if PreviewCacheTempResidual(A_LoopFilePath)
            try FileDelete(A_LoopFilePath)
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
    loop files dir "\preview_*.cache.tmp.*"
    {
        if !PreviewCacheTempResidual(A_LoopFilePath)
            continue
        try
        {
            FileDelete(A_LoopFilePath)
            count++
        }
    }
    return count
}
