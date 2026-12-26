; SmartZip 公共核心：密码库解析/修复/内外库读写与元数据。
; 依赖 PasswordVault.ahk（保护/轮换）、IniStore 与 FileIo；供解压、预览、下载监视、设置页密码库共用。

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
; 外部密码库可能在网络盘上，调用方已经读过文本时可以直接传入，避免再读一遍文件。
ReadPasswordSection(path, credential := 0, text := unset, snapshot := unset)
{
    if PasswordVault.IsExternal()
    {
        if IsSet(snapshot)
            return ReadExternalPasswordLibrary(credential, snapshot.text, snapshot.status, snapshot.attempts)
        return ReadExternalPasswordLibrary(credential, IsSet(text) ? text : unset)
    }
    return ParsePasswordLibrary(IsSet(text) ? text : ReadTextFileAuto(path), credential)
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

; 统一密码探测文件列表：[passFiles] 优先；旧配置回退 vaultPath + passDictFile。
PassFileList()
{
    files := [], seen := Map()
    loop
    {
        value := TrimPathText(ini.Read(A_Index, "", "passFiles"))
        if value = ""
            break
        key := StrLower(value)
        if seen.Has(key)
            continue
        seen[key] := true
        files.Push(value)
    }
    if !files.Length
    {
        for key in ["vaultPath", "passDictFile"]
        {
            value := TrimPathText(ini.Read(key, "", "set"))
            if value = ""
                continue
            dedupe := StrLower(value)
            if seen.Has(dedupe)
                continue
            seen[dedupe] := true
            files.Push(value)
        }
    }
    return files
}

; 额外密码/字典文件：统一列表除去主密码库文件，并兼容直接写旧 passDictFile 的调用。
PassExtraFiles()
{
    files := [], seen := Map()
    rawPrimary := TrimPathText(ini.Read("vaultPath", "", "set"))
    if rawPrimary != ""
        seen[StrLower(RelativePath(rawPrimary))] := true
    for value in PassFileList()
    {
        resolved := RelativePath(TrimPathText(value))
        if resolved = ""
            continue
        key := StrLower(resolved)
        if seen.Has(key)
            continue
        seen[key] := true
        files.Push(resolved)
    }
    legacy := TrimPathText(ini.Read("passDictFile", "", "set"))
    if legacy != ""
    {
        resolvedLegacy := RelativePath(legacy)
        key := StrLower(resolvedLegacy)
        if !seen.Has(key)
        {
            seen[key] := true
            files.Push(resolvedLegacy)
        }
    }
    return files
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
    text := IniText.Load(ini.path)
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

ReadExternalPasswordLibrary(credential := 0, text := unset, probeStatus := unset, probeAttempts := unset)
{
    path := PasswordVault.ExternalPath()
    if !path
    {
        info := ParsePasswordLines("")
        info.status := "not-configured", info.attempts := 0
        return info
    }
    probe := { status: "ok", text: "", attempts: 0 }
    if IsSet(probeStatus)
        probe := { status: probeStatus, text: IsSet(text) ? text : "", attempts: IsSet(probeAttempts) ? probeAttempts : 0 }
    else if IsSet(text)
        probe.text := text
    else
        probe := PasswordVault.SourceSnapshot()
    if probe.status = "ok"
    {
        ; 兼容把完整 SmartZip 密码库或加密块直接放到外部位置。
        if PasswordLibraryLooksLikeIni(probe.text)
            info := ParsePasswordLibrary(probe.text, credential)
        else
            info := ParsePasswordLines(probe.text)
    }
    else
        info := ParsePasswordLines("")
    ; 分类、使用次数和最近使用的密码仍保存在本机 ini；即使外部库读取失败，
    ; 也保留 lastPass 作为最后一个候选，而不是静默只剩它却不说明原因。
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
    info.status := probe.status
    info.attempts := probe.attempts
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

; 去掉 INI 中的密码相关节并保留其它内容；按需把 lastPass 写进 [temp]。
; 外部密码库元数据与内部密码库写回共用这段节过滤/保留规则。
StripPasswordSections(original, lastPass, writeLastPass := true)
{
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
                if writeLastPass && lastPass != ""
                    text .= "lastPass=" lastPass "`r`n"
                continue
            }
        }
        if keep && !(section = "temp" && RegExMatch(line, "i)^\s*lastPass\s*="))
            text .= line "`r`n"
    }
    if writeLastPass && !hasTemp && lastPass != ""
        text .= "[temp]`r`nlastPass=" lastPass "`r`n"
    return text
}

WriteExternalPasswordMetadata(info)
{
    path := ini.path
    ; SmartZip.ini 现在统一 UTF-8 读写：读用 IniText（兼容旧 ANSI 文件），写回一律 UTF-8，
    ; 不能再用“按检测到的编码原样写回”，否则 ANSI/UTF-8 混写会把中文逐步变成替换字符。
    original := IniText.Load(path)
    if original = "" && FileExist(path) && FileGetSize(path) > 3
        throw Error("无法读取配置文件，请稍后重试。")
    text := StripPasswordSections(original, info.lastPass, true)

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
    ReplaceTextFile(path, text, "UTF-8-RAW")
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
    newPath := TrimPathText(newPath)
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
    if newPath != "" && oldPath = "" && PasswordVault.HasSection(IniText.Load(ini.path)) && !credential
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
    text := IniText.Load(path)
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
    ; SmartZip.ini 本身统一 UTF-8；其它导出/备份文件仍按原编码读写。
    rewriteIni := StrLower(path) = StrLower(ini.path)
    if rewriteIni
        original := IniText.Load(path)
    else
        original := ReadTextFileAuto(path, &encoding)
    if original = "" && FileExist(path) && FileGetSize(path) > 3
        throw Error("无法读取配置文件，请稍后重试。")
    vault := PasswordVault.Parse(original)
    if vault && !PasswordVault.Matches(vault, credential)
        throw Error("密码库保护已更改，请重新解锁。")
    mode := IsSet(protection) ? protection : vault ? vault.mode : ""
    text := StripPasswordSections(original, info.lastPass, !mode)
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
    if rewriteIni
    {
        ReplaceTextFile(path, text, "UTF-8-RAW")
        return
    }
    if encoding = "CP0"
    {
        encoded := Buffer(StrPut(text, "CP0"))
        StrPut(text, encoded, "CP0")
        if !(StrGet(encoded, "CP0") == text)
            encoding := "UTF-16"
    }
    ReplaceTextFile(path, text, encoding)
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

