RelativePath(str) => ExpandEnvVariables(StrReplace(str, "%SmartZipDir%", A_ScriptDir))

; Windows 命令行参数转义：加引号，并转义参数内部的引号和结尾反斜杠。
QuoteArg(value)
{
    return '"' RegExReplace(RegExReplace(value, '(\\*)"', '$1$1\"'), '\\+$', '$0$0') '"'
}

;日志脱敏：命令行日志和“匹配: 密码”不能把明文密码写进文件。
RedactSecrets(text)
{
    text := RegExReplace(text, 'i)(?:^|\h)-p(?:"[^"\r\n]*"|[^\s"]*)', " -p***")
    text := RegExReplace(text, 'im)^(\s*匹配:\s*).*$', "$1***")
    return text
}

; 把配置里写的 %SystemRoot% 等环境变量换成实际值（未知变量保持原样，交给后续 FileExist 判空）
ExpandEnvVariables(str)
{
    if !InStr(str, "%")
        return str
    out := ""
    i := 1
    len := StrLen(str)
    while i <= len
    {
        if SubStr(str, i, 1) != "%"
        {
            out .= SubStr(str, i, 1)
            i += 1
            continue
        }
        end := InStr(str, "%", , i + 1)
        if !end
        {
            out .= SubStr(str, i)
            break
        }
        name := SubStr(str, i + 1, end - i - 1)
        value := name != "" && StrLen(name) <= 64 && !InStr(name, " ") && !InStr(name, A_Tab) ? EnvGet(name) : ""
        if value = ""
            out .= SubStr(str, i, end - i + 1)
        else
            out .= value
        i := end + 1
    }
    return out
}


ToSmartZipPath(str)
{
    if str && InStr(str, A_ScriptDir) = 1
        return "%SmartZipDir%" SubStr(str, StrLen(A_ScriptDir) + 1)
    return str
}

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
    loop arr.Length - 1
    {
        i := A_Index
        while (i >= 1 && StrCompare(arr[i].time, arr[i + 1].time) < 0)
        {
            tmp := arr[i], arr[i] := arr[i + 1], arr[i + 1] := tmp
            i--
        }
    }
    total := 0, kept := 0
    for item in arr
    {
        expired := maxDays > 0 && DateDiff("D", item.time, A_Now) > maxDays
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

CacheEncode(value) => StrReplace(StrReplace(StrReplace(StrReplace(value, "%", "%25"), "`t", "%09"), "`r", "%0D"), "`n", "%0A")

CacheDecode(value) => StrReplace(StrReplace(StrReplace(StrReplace(value, "%0A", "`n"), "%0D", "`r"), "%09", "`t"), "%25", "%")

CleanOldBackups()
{
    for prefix in ["backup_update_", "backup_before_"]
    {
        pattern := prefix = "backup_update_" ? "^backup_update_\d{8}_\d{6}$"
            : "^backup_before_[0-9A-Za-z._-]+_\d{8}_\d{6}$"
        arr := []
        loop files A_ScriptDir "\\" prefix "*", "D"
        {
            if !RegExMatch(A_LoopFileName, "i)" pattern)
                continue
            try time := FileGetTime(A_LoopFilePath, "M")
            catch
                continue
            arr.Push({ path: A_LoopFilePath, time: time })
        }
        if (arr.Length <= 3)
            continue
        loop arr.Length - 1
        {
            i := A_Index
            while (i >= 1 && StrCompare(arr[i].time, arr[i + 1].time) < 0)
            {
                tmp := arr[i], arr[i] := arr[i + 1], arr[i + 1] := tmp
                i--
            }
        }
        for i, item in arr
            if (i > 3)
                try DirDelete(item.path, 1)
    }
}

;清理本程序留下的过期临时目录；只处理符合自身命名格式且足够旧的目录，避免误删用户文件。
CleanupStaleTempDirs()
{
    cutoff := DateAdd(A_Now, -7, "Days")
    base := RTrim(A_Temp, "\")
    if base
    {
        loop files base "\SmartZip-*", "D"
        {
            if !RegExMatch(A_LoopFileName, "^SmartZip-\d+-\d+$")
                continue
            try
                if FileGetTime(A_LoopFilePath, "M") < cutoff
                    DirDelete(A_LoopFilePath, 1)
        }
    }
    ;兼容旧版本留在 C:\ 根目录的 SZ_<时间>_<pid>_<tick> 目录。
    loop files "C:\SZ_*", "D"
    {
        if !RegExMatch(A_LoopFileName, "^SZ_\d{14}_\d+_\d+$")
            continue
        try
            if FileGetTime(A_LoopFilePath, "M") < cutoff
                DirDelete(A_LoopFilePath, 1)
    }
}

UpdateLockPath() => A_ScriptDir "\\.smartzip_updating"
UpdateFailedPath() => A_ScriptDir "\\.smartzip_update_failed"

UpdateLockActive()
{
    path := UpdateLockPath()
    if !FileExist(path)
        return false
    text := ""
    try text := FileRead(path, "UTF-8")
    pid := 0
    if RegExMatch(text, "pid=(\d+)", &m)
        pid := Integer(m[1])
    if pid {
        if ProcessExist(pid)
            return true
        try FileDelete(path)
        return false
    }
    try
    {
        if DateDiff("S", FileGetTime(path, "M"), A_Now) > 120
        {
            FileDelete(path)
            return false
        }
    }
    return true
}

;密码库安全读取/修复：避免大量乱码密码拖死排序和界面
IsLikelyMojibake(s)
{
    for m in ["锟斤拷", "烫烫烫", "屯屯屯", "ï»¿", "â€"]
        if InStr(s, m)
            return true
    n := 0
    for m in ["Ã", "Â", "æ", "ç", "è", "é", "å", "ä", "ã"]
        if InStr(s, m)
            n++
    return n >= 2
}

RepairMojibakeText(s)
{
    if !s || StrLen(s) > 256 || !RegExMatch(s, "[^\x00-\x7F]")
        return s
    if !IsLikelyMojibake(s)
        return s
    cur := s
    loop 2
    {
        fixed := ""
        ;只按系统 ANSI（中文 GBK）反推，避免把正常中文/日文误转成问号
        for cp in ["CP936"]
        {
            try
            {
                size := StrLen(cur) * 4 + 32
                buf := Buffer(size, 0)
                StrPut(cur, buf, size, cp)
                cand := StrGet(buf, "UTF-8")
            }
            catch
                continue
            if cand && cand != cur && !InStr(cand, Chr(0xFFFD)) && !RegExMatch(cand, "[\x00-\x08\x0B\x0C\x0E-\x1F]")
            {
                fixed := cand
                break
            }
        }
        if !fixed
            break
        cur := fixed
    }
    return cur
}

PasswordIsSane(p)
{
    if !p || Trim(p) = ""
        return false
    if StrLen(p) > 256
        return false
    if InStr(p, Chr(0xFFFD))
        return false
    if RegExMatch(p, "[\x00-\x08\x0A-\x1F]")
        return false
    for marker in ["锟斤拷", "烫烫烫", "屯屯屯", "ï»¿", "â€", "Ã¤", "Ã©"]
        if InStr(p, marker)
            return false
    if RegExMatch(p, "^\?+$")
        return false
    return true
}

; 分类通过同一份 INI 中的密码编号关联，读取后按密码值关联，便于重新排序。
ReadPasswordSection(path, credential := 0)
{
    if PasswordVault.IsExternal()
        return ReadExternalPasswordLibrary(credential)
    return ParsePasswordLibrary(ReadTextFileAuto(path), credential)
}

; 读取任意一个密码库文件：明文行、普通密码库 INI 或加密块都可以。
ReadPasswordFile(path, credential := 0)
{
    text := ReadTextFileAuto(path)
    if PasswordLibraryLooksLikeIni(text)
        return ParsePasswordLibrary(text, credential)
    return ParsePasswordLines(text)
}

; 外部密码库就是每行一个密码的明文文件，其他软件可以直接追加一行。
ParsePasswordLines(text)
{
    static maxPasswords := 2000
    res := { values: [], counts: [], categories: Map(), memberships: Map(), lastCategoryId: 0, lastPass: "", changed: false, total: 0 }
    seen := Map()
    for line in StrSplit(text, "`n", "`r")
    {
        res.total++
        if A_Index = 1 && SubStr(line, 1, 1) = Chr(0xFEFF)
            line := SubStr(line, 2)
        if Trim(line) = ""
        {
            res.changed := true
            continue
        }
        p := RepairMojibakeText(line)
        if p != line
            res.changed := true
        if !PasswordIsSane(p) || seen.Has(p) || res.values.Length >= maxPasswords
        {
            res.changed := true
            continue
        }
        seen[p] := true
        res.values.Push(p)
    }
    if res.values.Length != res.total
        res.changed := true
    return res
}

; 用密码本身生成稳定的元数据键，外部文件重排或由别的软件追加时仍能保留分类和使用次数。
PasswordMetaKey(password)
{
    buf := Buffer(StrPut(password, "UTF-8"))
    StrPut(password, buf, "UTF-8")
    bytes := buf.Size - 1
    if bytes <= 0
        return "0000000000000000"
    a := DllCall("ntdll\RtlComputeCrc32", "UInt", 0, "Ptr", buf, "UInt", bytes, "UInt") & 0xFFFFFFFF
    b := DllCall("ntdll\RtlComputeCrc32", "UInt", 0xFFFFFFFF, "Ptr", buf, "UInt", bytes, "UInt") & 0xFFFFFFFF
    return Format("{:08X}{:08X}", a, b)
}

PasswordIniSection(text, name)
{
    if RegExMatch(text, "ims)^[ \t]*\[" name "\][ \t]*\r?$(.*?)(?=^[ \t]*\[|\z)", &section)
        return section[1]
    return ""
}

PasswordLibraryLooksLikeIni(text)
{
    if PasswordVault.HasSection(text)
        return true
    if !RegExMatch(text, "im)^[ \t]*\[password\][ \t]*\r?$")
        return false
    ; 明文密码里可能恰好有一行是 [password]，还要有数字键值才当作密码库 INI。
    return RegExMatch(text, "im)^[ \t]*\d+[ \t]*=") != 0
}

; 外部模式下，分类、使用次数和最近使用的密码仍保存在本机 SmartZip.ini 中，
; 这样其他软件只需要读写明文密码行，不会破坏 SmartZip 的元数据。
ReadExternalPasswordMetadata()
{
    res := { counts: Map(), categoryIds: Map(), categories: Map(), lastCategoryId: 0, lastPass: "" }
    text := ReadTextFileAuto(ini.path)
    section := PasswordIniSection(text, "passwordCategories")
    for line in StrSplit(section, "`n", "`r")
    {
        if RegExMatch(line, "i)^\s*lastId\s*=\s*(\d+)\s*$", &m)
        {
            res.lastCategoryId := Max(res.lastCategoryId, Integer(m[1]))
            continue
        }
        if !RegExMatch(line, "^\s*(\d+)\s*=(.*)$", &m)
            continue
        id := Integer(m[1])
        if id > 0 && Trim(m[2]) != ""
        {
            res.categories[id] := m[2]
            res.lastCategoryId := Max(res.lastCategoryId, id)
        }
    }
    section := PasswordIniSection(text, "passwordMeta")
    for line in StrSplit(section, "`n", "`r")
    {
        if !RegExMatch(line, "^\s*([0-9A-Fa-f]{8,32})\s*=\s*(-?\d+)\s*\|\s*(\d+)\s*$", &m)
            continue
        res.counts[m[1]] := Max(0, Number(m[2]))
        if Integer(m[3]) > 0
            res.categoryIds[m[1]] := Integer(m[3])
    }
    section := PasswordIniSection(text, "temp")
    for line in StrSplit(section, "`n", "`r")
    {
        if RegExMatch(line, "i)^\s*lastPass\s*=(.*)$", &m)
        {
            res.lastPass := m[1]
            break
        }
    }
    return res
}

ReadExternalPasswordLibrary(credential := 0)
{
    path := PasswordVault.ExternalPath()
    if !FileExist(path)
        return ParsePasswordLines("")
    text := ReadTextFileAuto(path)
    ; 兼容把完整 SmartZip 密码库或加密块直接放到外部位置。
    if PasswordLibraryLooksLikeIni(text)
        return ParsePasswordLibrary(text, credential)

    info := ParsePasswordLines(text)
    meta := ReadExternalPasswordMetadata()
    info.categories := meta.categories
    info.lastCategoryId := meta.lastCategoryId
    info.lastPass := meta.lastPass
    for i, value in info.values
    {
        key := PasswordMetaKey(value)
        info.counts.Push(meta.counts.Get(key, 0))
        categoryId := meta.categoryIds.Get(key, 0)
        if categoryId && info.categories.Has(categoryId)
            info.memberships[value] := categoryId
    }
    return info
}

WriteExternalPasswordFile(path, info)
{
    text := ""
    for i, value in info.values
    {
        if i > 2000
            break
        text .= value "`r`n"
    }
    ReplaceTextFile(path, text, "UTF-8-RAW")
}

WriteExternalPasswordMetadata(info)
{
    path := ini.path
    original := ReadTextFileAuto(path, &encoding)
    if original = "" && FileExist(path) && FileGetSize(path) > 3
        throw Error("无法读取配置文件，请稍后重试。")
    text := "", keep := true, section := "", hasTemp := false
    for line in StrSplit(original, "`n", "`r")
    {
        if RegExMatch(line, "^\s*\[(.*?)\]\s*$", &m)
        {
            section := Trim(m[1])
            keep := !RegExMatch(section, "i)^password(?:Sort|Category|Categories|Vault|Meta)?$")
            if section = "temp" && !hasTemp
            {
                hasTemp := true
                text .= line "`r`n"
                if info.lastPass != ""
                    text .= "lastPass=" info.lastPass "`r`n"
                continue
            }
        }
        if keep && !(section = "temp" && RegExMatch(line, "i)^\s*lastPass\s*="))
            text .= line "`r`n"
    }
    if !hasTemp && info.lastPass != ""
        text .= "[temp]`r`nlastPass=" info.lastPass "`r`n"

    categories := "[passwordCategories]`r`nlastId=" info.lastCategoryId "`r`n"
    for id, name in info.categories
        categories .= id "=" name "`r`n"
    meta := "[passwordMeta]`r`n"
    for i, value in info.values
    {
        if i > 2000
            break
        categoryId := info.memberships.Get(value, 0)
        count := info.counts[i]
        if count || categoryId
            meta .= PasswordMetaKey(value) "=" count "|" categoryId "`r`n"
    }
    text := RTrim(text, "`r`n") "`r`n`r`n" categories "`r`n" meta
    if encoding = "CP0"
    {
        encoded := Buffer(StrPut(text, "CP0"))
        StrPut(text, encoded, "CP0")
        if !(StrGet(encoded, "CP0") == text)
            encoding := "UTF-16"
    }
    ReplaceTextFile(path, text, encoding)
}

WriteExternalPasswordLibrary(info)
{
    path := PasswordVault.ExternalPath()
    if !path
        throw Error("请先设置密码库文件位置。")
    WriteExternalPasswordFile(path, info)
    WriteExternalPasswordMetadata(info)
}

; 切换密码库位置：内部 INI <-> 外部明文文件。迁移时保留已有分类和使用次数。
SetVaultLocation(newPath, credential := 0)
{
    oldPath := PasswordVault.ExternalPath()
    newPath := Trim(newPath)
    if newPath
    {
        newPath := RelativePath(Trim(newPath, '"'))
        if !(RegExMatch(newPath, "^[a-zA-Z]:[\\/]") || SubStr(newPath, 1, 2) = "\\")
            newPath := A_ScriptDir "\" newPath
        if DirExist(newPath)
            throw Error("密码库位置必须是文件路径，不能是文件夹。")
        SplitPath(newPath, , &dir)
        if dir && !DirExist(dir)
            throw Error("密码库所在文件夹不存在：" dir)
        if StrLower(newPath) = StrLower(ini.path)
            throw Error("密码库文件不能是 SmartZip.ini 本身。")
    }
    if StrLower(newPath) = StrLower(oldPath)
        return
    if newPath != "" && oldPath = "" && PasswordVault.HasSection(ReadTextFileAuto(ini.path)) && !credential
        throw Error("请先解锁密码库，再更改密码库文件位置。")
    if oldPath != "" && !FileExist(oldPath)
        throw Error("当前密码库文件不存在：" oldPath)

    info := ReadPasswordSection(ini.path, credential)
    if newPath != "" && FileExist(newPath)
    {
        targetText := ReadTextFileAuto(newPath)
        if RegExMatch(targetText, "im)^[ \t]*\[set\][ \t]*\r?$")
            throw Error("这个文件是 SmartZip 配置文件，请换一个文件作为密码库。")
        if targetText != ""
        {
            target := ReadPasswordFile(newPath, credential)
            seen := Map()
            for value in info.values
                seen[value] := true
            for i, value in target.values
            {
                if info.values.Length >= 2000
                    break
                if seen.Has(value)
                    continue
                info.values.Push(value)
                info.counts.Push(i <= target.counts.Length ? target.counts[i] : 0)
                seen[value] := true
            }
        }
    }

    if newPath != ""
    {
        ; 先写目标文件，成功后再把 SmartZip.ini 指向它，避免失败时留下坏配置。
        WriteExternalPasswordFile(newPath, info)
        ini.setWrite("vaultPath", newPath)
        WriteExternalPasswordMetadata(info)
    }
    else
    {
        ini.setWrite("vaultPath", "")
        try WritePasswordLibrary(ini.path, info, credential, "")
        catch as err
        {
            ini.setWrite("vaultPath", oldPath)
            throw err
        }
    }
}

ParsePasswordLibrary(text, credential := 0)
{
    static maxPasswords := 2000
    res := { values: [], counts: [], categories: Map(), memberships: Map(), lastCategoryId: 0, lastPass: "", changed: false, total: 0 }
    vault := PasswordVault.Parse(text)
    if vault
        text := PasswordVault.Open(vault, credential)

    section := ""
    kept := []
    seen := Map()
    oldCounts := Map()
    oldMemberships := Map()
    for line in StrSplit(text, "`n", "`r")
    {
        if RegExMatch(line, "^\s*\[(.*?)\]\s*$", &m)
        {
            section := Trim(m[1])
            continue
        }
        if section = "temp" && RegExMatch(line, "i)^\s*lastPass\s*=(.*)$", &m)
            res.lastPass := m[1]
        if section != "password" && section != "passwordSort" && section != "passwordCategories" && section != "passwordCategory"
            continue
        if section = "passwordCategories" && RegExMatch(line, "i)^\s*lastId\s*=\s*(\d+)\s*$", &m)
        {
            res.lastCategoryId := Max(res.lastCategoryId, Integer(m[1]))
            continue
        }
        if !RegExMatch(line, "^\s*(\d+)\s*=(.*)$", &m)
            continue
        index := Integer(m[1])
        if section = "passwordSort"
        {
            oldCounts[index] := IsNumber(m[2]) ? Number(m[2]) : 0
            continue
        }
        if section = "passwordCategories"
        {
            if index > 0 && Trim(m[2]) != ""
            {
                res.categories[index] := m[2]
                res.lastCategoryId := Max(res.lastCategoryId, index)
            }
            continue
        }
        if section = "passwordCategory"
        {
            if IsInteger(m[2])
                oldMemberships[index] := Integer(m[2])
            continue
        }

        res.total++
        raw := m[2]
        p := RepairMojibakeText(raw)
        if p != raw
            res.changed := true

        if !PasswordIsSane(p) || seen.Has(p) || kept.Length >= maxPasswords
        {
            res.changed := true
            continue
        }
        seen[p] := true
        kept.Push([index, p])
    }

    for i, item in kept
    {
        if item[1] != i
            res.changed := true
        res.values.Push(item[2])
        res.counts.Push(oldCounts.Get(item[1], 0))
        category := oldMemberships.Get(item[1], 0)
        if res.categories.Has(category)
            res.memberships[item[2]] := category
    }
    if res.values.Length != res.total
        res.changed := true
    return res
}

;启动时修复密码库：先备份原 ini，再重写 password/passwordSort
RepairPasswordDatabase()
{
    ini.WithWriteLock(RepairPasswordDatabaseLocked)
}

RepairPasswordDatabaseLocked()
{
    ; 外部密码库由用户或其他软件维护，启动时不自动改写。
    if PasswordVault.IsExternal()
        return
    path := ini.path
    if !FileExist(path)
        return
    text := ReadTextFileAuto(path)
    if PasswordVault.HasSection(text)
        return
    info := ParsePasswordLibrary(text)
    if !info.changed
        return

    backup := path ".passwordbak_" FormatTime(A_Now, "yyyyMMdd_HHmmss")
    try FileCopy(path, backup, 0)
    catch
        return

    WritePasswordLibrary(path, info)
}

WritePasswordLibrary(path, info, credential := 0, protection := unset, forceInternal := false)
{
    ; 外部密码库只写入明文密码行，分类和使用次数另存为本机 SmartZip.ini 的元数据。
    if !forceInternal && StrLower(path) = StrLower(ini.path) && PasswordVault.IsExternal()
    {
        if IsSet(protection) && protection != ""
            throw Error("使用指定位置时，密码库以明文保存，不能开启保护。")
        WriteExternalPasswordLibrary(info)
        return
    }
    ; Publish the entries, counts and assignments together, keeping the other INI sections intact.
    original := ReadTextFileAuto(path, &encoding)
    if original = "" && FileExist(path) && FileGetSize(path) > 3
        throw Error("无法读取配置文件，请稍后重试。")
    vault := PasswordVault.Parse(original)
    if vault && !PasswordVault.Matches(vault, credential)
        throw Error("密码库保护已更改，请重新解锁。")
    mode := IsSet(protection) ? protection : vault ? vault.mode : ""
    text := "", keep := true, section := "", hasTemp := false
    for line in StrSplit(original, "`n", "`r")
    {
        if RegExMatch(line, "^\s*\[(.*?)\]\s*$", &m)
        {
            section := Trim(m[1])
            keep := !RegExMatch(section, "i)^password(?:Sort|Category|Categories|Vault|Meta)?$")
            if section = "temp" && !hasTemp
            {
                hasTemp := true
                text .= line "`r`n"
                if !mode && info.lastPass != ""
                    text .= "lastPass=" info.lastPass "`r`n"
                continue
            }
        }
        if keep && !(section = "temp" && RegExMatch(line, "i)^\s*lastPass\s*="))
            text .= line "`r`n"
    }
    if !mode && !hasTemp && info.lastPass != ""
        text .= "[temp]`r`nlastPass=" info.lastPass "`r`n"
    passwords := "[password]`r`n", counts := "[passwordSort]`r`n"
    categories := "[passwordCategories]`r`nlastId=" info.lastCategoryId "`r`n", memberships := "[passwordCategory]`r`n"
    for id, name in info.categories
        categories .= id "=" name "`r`n"
    for i, value in info.values
    {
        if i > 2000
            break
        passwords .= i "=" value "`r`n"
        counts .= i "=" info.counts[i] "`r`n"
        if info.memberships.Has(value)
            memberships .= i "=" info.memberships[value] "`r`n"
    }
    library := passwords "`r`n" counts "`r`n" categories "`r`n" memberships
    if mode
        library := PasswordVault.Seal(library "`r`n[temp]`r`nlastPass=" info.lastPass "`r`n", credential, mode)
    text := RTrim(text, "`r`n") "`r`n`r`n" library
    if encoding = "CP0"
    {
        encoded := Buffer(StrPut(text, "CP0"))
        StrPut(text, encoded, "CP0")
        if !(StrGet(encoded, "CP0") == text)
            encoding := "UTF-16"
    }
    ReplaceTextFile(path, text, encoding)
}

ReplaceUtf8TextFile(path, contents) => ReplaceTextFile(path, contents)

ReplaceTextFile(path, contents, encoding := "UTF-8")
{
    tmp := path ".tmp." DllCall("GetCurrentProcessId", "UInt")
    try
    {
        f := FileOpen(tmp, "w", encoding)
        try f.Write(contents)
        finally f.Close()
        FileMove(tmp, path, 1)
    }
    finally
        if FileExist(tmp)
            try FileDelete(tmp)
}

;导入文本/旧 ini 时自动识别 UTF-8（含 BOM）和 ANSI/UTF-16
ReadTextFileAuto(path, &encoding := "")
{
    encoding := "CP0"
    if !FileExist(path)
        return ""

    try
    {
        f := FileOpen(path, "r")
        b := Buffer(3, 0)
        f.Pos := 0
        f.RawRead(b, 3)
        f.Close()
    }
    catch
        return ""

    b0 := NumGet(b, 0, "UChar")
    b1 := NumGet(b, 1, "UChar")
    b2 := NumGet(b, 2, "UChar")
    if (b0 = 0xEF && b1 = 0xBB && b2 = 0xBF)
    {
        encoding := "UTF-8"
        return FileRead(path, "UTF-8")
    }
    if (b0 = 0xFF && b1 = 0xFE) || (b0 = 0xFE && b1 = 0xFF)
    {
        encoding := "UTF-16"
        return FileRead(path)
    }

    try u := FileRead(path, "UTF-8")
    if (u != "" && !InStr(u, Chr(0xFFFD)) && RegExMatch(u, "[^\x00-\x7F]"))
    {
        encoding := "UTF-8-RAW"
        return u
    }
    return FileRead(path, "CP0")
}

ParseIniPasswordValues(text)
{
    arr := []
    section := ""
    for line in StrSplit(text, "`n", "`r")
    {
        if RegExMatch(line, "^\s*\[(.*?)\]\s*$", &m)
        {
            section := Trim(m[1])
            continue
        }
        if section = "password" && RegExMatch(line, "^\s*\d+\s*=(.*)$", &m)
            arr.Push(m[1])
    }
    return arr
}
