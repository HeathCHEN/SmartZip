#Requires AutoHotkey v2.0
#Warn All, Off
; 「上次实际结果」缓存密码库密封测试辅助脚本（合成数据，不读取真实密码库/压缩包/缓存）。
; 模式：
;   make-vault <outFile> <master> <mode> <archivePassword>
;   remember-vault <vaultFile> <master>
;   forget-vault <vaultFile>
;   verify-result <cacheFile> <sourcePath> <master> <wrongMaster> <expectedName>
;   write-result-cache <sourceArchive> <master> <mode> <entriesFile>
;   unit-tests <workDir>
#Include ..\modules\Util.ahk
#Include ..\modules\IniStore.ahk
#Include ..\modules\FileIo.ahk
#Include ..\PasswordVault.ahk
#Include ..\modules\PreviewCache.ahk

if (A_Args.Length < 1)
{
    FileAppend("usage: test-result-cache-vault.ahk <mode> ...`n", "*", "UTF-8")
    ExitApp(2)
}
mode := A_Args[1]
total := 0, failed := 0
Report(name, ok, detail := "")
{
    global total, failed
    total++
    if !ok
        failed++
    FileAppend("CASE|" name "|" (ok ? "PASS" : "FAIL") "|" detail "`n", "*", "UTF-8")
}
Fail(msg)
{
    FileAppend("ERROR|" msg "`n", "*", "UTF-8")
    ExitApp(1)
}

if mode = "make-vault"
{
    if A_Args.Length < 5
        Fail("make-vault needs outFile master mode archivePassword")
    outFile := A_Args[2], master := A_Args[3], vmode := A_Args[4], archivePassword := A_Args[5]
    if !(vmode = "ask" || vmode = "restart")
        Fail("invalid vault mode")
    try
    {
        library := "[password]`r`n1=" archivePassword "`r`n[passwordSort]`r`n1=1`r`n[passwordCategories]`r`nlastId=0`r`n[passwordCategory]`r`n[temp]`r`nlastPass=" archivePassword "`r`n"
        credential := PasswordVault.Derive(master)
        block := PasswordVault.Seal(library, credential, vmode)
        WriteTextAtomic(outFile, block, "UTF-8")
        if !FileExist(outFile) || !InStr(FileRead(outFile, "UTF-8"), "[passwordVault]")
            Fail("vault write failed")
    }
    catch as err
    {
        Fail("make-vault: " err.Message)
    }
    ExitApp(0)
}

if mode = "remember-vault"
{
    if A_Args.Length < 3
        Fail("remember-vault needs vaultFile master")
    try
    {
        vaultFile := A_Args[2], master := A_Args[3]
        vault := PasswordVault.Parse(FileRead(vaultFile, "UTF-8"))
        credential := PasswordVault.Unlock(vault, master)
        if !PasswordVault.Cache(credential, true)
            Fail("remember-vault cache failed")
        FileAppend("REMEMBER|ok=1`n", "*", "UTF-8")
    }
    catch as err
    {
        Fail("remember-vault: " err.Message)
    }
    ExitApp(0)
}

if mode = "forget-vault"
{
    if A_Args.Length < 2
        Fail("forget-vault needs vaultFile")
    try
    {
        vault := PasswordVault.Parse(FileRead(A_Args[2], "UTF-8"))
        if vault
            PasswordVault.Cache({ id: vault.id, salt: vault.salt, key: Buffer(32) }, false)
        FileAppend("FORGET|ok=1`n", "*", "UTF-8")
    }
    catch as err
    {
        Fail("forget-vault: " err.Message)
    }
    ExitApp(0)
}

if mode = "clear-cache"
{
    ; 与设置页「清理预览缓存」相同入口：PreviewCacheClear 删除全部 preview_*.cache（r1/r2/t2）。
    try
    {
        count := PreviewCacheClear()
        FileAppend("CLEARED|" count "`n", "*", "UTF-8")
    }
    catch as err
    {
        Fail("clear-cache: " err.Message)
    }
    ExitApp(0)
}

if mode = "write-result-cache"
{
    if A_Args.Length < 5
        Fail("write-result-cache needs sourceArchive master vaultMode entriesFile [vaultFile]")
    try
    {
        source := A_Args[2], master := A_Args[3], vmode := A_Args[4], entriesFile := A_Args[5]
        vaultFile := A_Args.Length >= 6 ? A_Args[6] : ""
        hash := PreviewFileHash(source)
        if !hash
            Fail("hash failed")
        cachePath := PreviewCacheFile(source, "result", hash)
        if !cachePath
            Fail("cache path failed")
        entries := []
        for line in StrSplit(FileRead(entriesFile, "UTF-8"), "`n", "`r")
        {
            if Trim(line) = ""
                continue
            parts := StrSplit(line, Chr(9))
            if parts.Length < 2
                continue
            if parts[1] = "D"
                entries.Push("D" Chr(9) CacheEncode(parts[2]))
            else if parts[1] = "F" && parts.Length >= 3
                entries.Push("F" Chr(9) CacheEncode(parts[2]) Chr(9) parts[3])
        }
        if !entries.Length
            Fail("no entries")
        body := PreviewActualResultText(source, hash, "00000000-0000-0000-0000-000000000051", "2026-12-27 15:00:00", "rules-synthetic", false, entries)
        if vaultFile != ""
        {
            vaultObj := PasswordVault.Parse(FileRead(vaultFile, "UTF-8"))
            if !vaultObj
                Fail("invalid vault file")
            credential := PasswordVault.Derive(master, vaultObj.salt)
            if !PasswordVault.Matches(vaultObj, credential)
                Fail("vault password mismatch")
            vmode := vaultObj.mode
        }
        else
            credential := PasswordVault.Derive(master)
        sealed := PreviewActualResultSeal(body, hash, credential, vmode)
        dir := PreviewCacheDir()
        if !DirExist(dir)
            DirCreate(dir)
        WriteTextAtomic(cachePath, sealed, "UTF-8")
        FileAppend("RESULT_CACHE|" cachePath "|" hash "`n", "*", "UTF-8")
    }
    catch as err
    {
        Fail("write-result-cache: " err.Message)
    }
    ExitApp(0)
}

if mode = "verify-result"
{
    if A_Args.Length < 6
        Fail("verify-result needs cacheFile sourcePath master wrongMaster expectedName")
    try
    {
        cacheFile := A_Args[2], source := A_Args[3], master := A_Args[4], wrongMaster := A_Args[5], expectedName := A_Args[6]
        hash := PreviewFileHash(source)
        expectedFile := PreviewCacheFile(source, "result", hash)
        Report("result_file_matches_source_and_hash", hash != "" && StrLower(expectedFile) = StrLower(cacheFile),
            "hash=" hash " expected=" expectedFile " actual=" cacheFile)
        raw := FileRead(cacheFile, "UTF-8")
        lines := StrSplit(raw, "`n", "`r")
        noPlain := lines.Length > 0 && lines[1] = "r2" && !InStr(raw, expectedName) && !InStr(raw, source)
            && !InStr(StrLower(raw), StrLower(source))
        Report("result_cache_has_no_plaintext_before_unlock", noPlain,
            "format=" (lines.Length ? lines[1] : "") " hasName=" InStr(raw, expectedName) " hasSource=" InStr(StrLower(raw), StrLower(source)))
        resNone := PreviewActualResultLoad(cacheFile, source, hash, 0)
        Report("result_cache_locked_requires_unlock_without_leak",
            resNone.status = "need-unlock" && resNone.meta = "" && !resNone.HasProp("entries"),
            "status=" resNone.status " meta=" (resNone.meta = "" ? "empty" : "leaked"))
        resWrong := PreviewActualResultLoad(cacheFile, source, hash, 0, wrongMaster)
        Report("result_cache_wrong_password_rejected",
            resWrong.status = "wrong-password" && resWrong.meta = "",
            "status=" resWrong.status " meta=" (resWrong.meta = "" ? "empty" : "leaked"))
        resOk := PreviewActualResultLoad(cacheFile, source, hash, 0, master)
        found := false
        entryDetail := ""
        entryCount := 0
        if resOk.status = "ok" && IsObject(resOk.meta) && resOk.meta != ""
        {
            entryCount := resOk.meta.entries.Length
            for item in resOk.meta.entries
            {
                entryDetail .= (entryDetail != "" ? ";" : "") item.kind ":" item.path ":" item.size
                if InStr(item.path, expectedName)
                    found := true
            }
        }
        Report("result_cache_unlocked_reads_expected_entries",
            resOk.status = "ok" && IsObject(resOk.meta) && resOk.meta != ""
                && StrLower(resOk.meta.source) = StrLower(source)
                && resOk.meta.hash = hash && resOk.meta.task != "" && resOk.meta.time != "" && found,
            "status=" resOk.status " entries=" entryCount " found=" found " detail=" entryDetail)
        sessionOk := false
        try
        {
            vault := PasswordVault.Parse(raw)
            cred := PasswordVault.Derive(master, vault.salt)
            resSession := PreviewActualResultLoad(cacheFile, source, hash, cred)
            sessionOk := resSession.status = "ok" && resSession.meta != "" && resSession.meta.entries.Length >= 1
        }
        Report("result_cache_session_credential_auto_decrypts", sessionOk, "ok=" sessionOk)
    }
    catch as err
    {
        Report("verify_result_unexpected_error", false, err.Message)
    }
    FileAppend("SUMMARY|total=" total " fail=" failed "`n", "*", "UTF-8")
    ExitApp(failed ? 1 : 0)
}

if mode = "unit-tests"
{
    if A_Args.Length < 2
        Fail("unit-tests needs workDir")
    work := RTrim(A_Args[2], "\")
    if !DirExist(work)
        DirCreate(work)
    ini.path := work "\result-cache-test.ini"
    try
    {
        master := "SyntheticMaster51!"
        wrongMaster := "WrongMaster51!"
        source := work "\源包-密钥路径-%41.zip"
        hash := "0123456789ABCDEF0123456789ABCDEF0123456789ABCDEF0123456789ABCDEF"
        token := "opaque-entry-9ZQ.txt"
        dirToken := "secret-dir-7K"
        entries := [
            "D" Chr(9) CacheEncode(dirToken),
            "F" Chr(9) CacheEncode(dirToken "\" token) Chr(9) 1234]
        body := PreviewActualResultText(source, hash, "task-51", "2026-12-27 15:00:00", "rules-abc", true, entries)
        cred := PasswordVault.Derive(master)
        sealed := PreviewActualResultSeal(body, hash, cred, "ask")
        sealed2 := PreviewActualResultSeal(body, hash, cred, "ask")
        lines := StrSplit(sealed, "`n", "`r")
        noPlain := lines[1] = "r2" && InStr(sealed, "hash=" hash) && !InStr(sealed, source)
            && !InStr(sealed, token) && !InStr(sealed, dirToken) && !InStr(sealed, "rules-abc")
        Report("r2_sealed_format_no_plaintext", noPlain && sealed != sealed2,
            "format=" lines[1] " freshNonce=" (sealed != sealed2) " hasSource=" InStr(sealed, source) " hasName=" InStr(sealed, token))

        cacheDir := PreviewCacheDir()
        if !DirExist(cacheDir)
            DirCreate(cacheDir)
        loop files cacheDir "\preview_*.cache"
            try FileDelete(A_LoopFilePath)
        cachePath := cacheDir "\preview_0000A051.cache"
        WriteTextAtomic(cachePath, sealed, "UTF-8")

        resNone := PreviewActualResultLoad(cachePath, source, hash, 0)
        Report("r2_locked_returns_need_unlock_without_meta",
            resNone.status = "need-unlock" && resNone.meta = "" && resNone.format = "r2",
            "status=" resNone.status " meta=" (resNone.meta = "" ? "empty" : "leaked"))
        resWrong := PreviewActualResultLoad(cachePath, source, hash, 0, wrongMaster)
        Report("r2_wrong_password_returns_wrong_password",
            resWrong.status = "wrong-password" && resWrong.meta = "",
            "status=" resWrong.status " meta=" (resWrong.meta = "" ? "empty" : "leaked"))
        resOk := PreviewActualResultLoad(cachePath, source, hash, 0, master)
        entriesOk := false
        if resOk.status = "ok" && IsObject(resOk.meta)
        {
            entriesOk := resOk.meta.entries.Length = 2 && resOk.meta.entries[1].kind = "D"
                && resOk.meta.entries[1].path = dirToken && resOk.meta.entries[2].kind = "F"
                && resOk.meta.entries[2].path = dirToken "\" token && resOk.meta.entries[2].size = 1234
        }
        Report("r2_correct_password_reads_full_meta_and_entries",
            resOk.status = "ok" && resOk.format = "r2" && resOk.meta.source = source && resOk.meta.hash = hash
                && resOk.meta.task = "task-51" && resOk.meta.time = "2026-12-27 15:00:00"
                && resOk.meta.rules = "rules-abc" && resOk.meta.truncated && entriesOk,
            "status=" resOk.status " entriesOk=" entriesOk " task=" (resOk.meta != "" ? resOk.meta.task : ""))

        sessionOk := false
        try
        {
            vaultObj := PasswordVault.Parse(sealed)
            sessionCred := PasswordVault.Derive(master, vaultObj.salt)
            resSession := PreviewActualResultLoad(cachePath, source, hash, sessionCred)
            sessionOk := resSession.status = "ok" && resSession.meta != "" && resSession.meta.entries.Length = 2
        }
        Report("r2_session_credential_auto_decrypts", sessionOk, "ok=" sessionOk)

        resMismatch := PreviewActualResultLoad(cachePath, source "\other.zip", hash, 0, master)
        Report("r2_wrong_source_or_hash_ignored",
            resMismatch.status = "mismatch" && resMismatch.meta = "",
            "status=" resMismatch.status)

        ; 旧 r1 明文缓存仍可读（兼容旧版本文件）。
        r1File := cacheDir "\preview_0000A052.cache"
        r1Body := PreviewActualResultText(source, hash, "legacy-task", "2026-12-01 10:00:00", "old-rules", false, entries)
        WriteTextAtomic(r1File, r1Body, "UTF-8")
        resR1 := PreviewActualResultLoad(r1File, source, hash, 0)
        r1Entries := IsObject(resR1.meta) && resR1.meta != "" ? resR1.meta.entries.Length : 0
        r1Ok := resR1.status = "ok" && resR1.format = "r1" && IsObject(resR1.meta) && resR1.meta != ""
            && r1Entries = 2 && resR1.meta.task = "legacy-task" && resR1.meta.entries[2].path = dirToken "\" token
        Report("legacy_r1_plaintext_still_readable", r1Ok,
            "status=" resR1.status " format=" resR1.format " entries=" r1Entries)

        ; 损坏/篡改/未知格式都优雅返回错误，不抛异常、不返回条目。
        corruptFile := cacheDir "\preview_0000A053.cache"
        WriteTextAtomic(corruptFile, "r2`nhash=" hash "`n[passwordVault]`nversion=1`nmode=ask`ndata1=AAAA`n", "UTF-8")
        resCorrupt1 := PreviewActualResultLoad(corruptFile, source, hash, 0, master)
        WriteTextAtomic(corruptFile, "r3`ngarbage`n", "UTF-8")
        resCorrupt2 := PreviewActualResultLoad(corruptFile, source, hash, 0, master)
        WriteTextAtomic(corruptFile, "", "UTF-8")
        resCorrupt3 := PreviewActualResultLoad(corruptFile, source, hash, 0, master)
        ; 篡改密文中的一个合法 base64 字符，应认证失败而不是解密出错误内容。
        replaced := 0
        tampered := RegExReplace(sealed, "data1=([A-Za-z0-9+/=])", "data1=Q", &replaced, 1)
        if !replaced || tampered = sealed
            tampered := sealed "X"
        WriteTextAtomic(corruptFile, tampered, "UTF-8")
        resTamper := PreviewActualResultLoad(corruptFile, source, hash, 0, master)
        corruptOk := resCorrupt1.status = "corrupt" && resCorrupt1.meta = ""
            && resCorrupt2.status = "corrupt" && resCorrupt2.meta = ""
            && resCorrupt3.status = "corrupt" && resCorrupt3.meta = ""
            && (resTamper.status = "wrong-password" || resTamper.status = "corrupt") && resTamper.meta = ""
        Report("corrupt_and_tampered_r2_ignored_gracefully", corruptOk,
            "badVault=" resCorrupt1.status " unknown=" resCorrupt2.status " empty=" resCorrupt3.status " tamper=" resTamper.status)

        ; PreviewCacheTrim 对 r1/r2 混合缓存同样按上限裁剪。
        loop files cacheDir "\preview_*.cache"
            try FileDelete(A_LoopFilePath)
        SetIniText(ini.path, "[set]`r`nlanguage=zh-CN`r`npreviewCacheMaxFiles=3`r`npreviewCacheMaxMB=200`r`npreviewCacheMaxDays=30`r`n")
        now := A_Now
        loop 5
        {
            p := cacheDir "\preview_00000B0" A_Index ".cache"
            content := (Mod(A_Index, 2) ? sealed : r1Body)
            WriteTextAtomic(p, content, "UTF-8")
            FileSetTime(DateAdd(now, -A_Index, "Minutes"), p, "M")
        }
        PreviewCacheTrim()
        kept := 0, hasR2 := false, hasR1 := false, oldRemoved := true
        loop files cacheDir "\preview_*.cache"
        {
            kept++
            txt := FileRead(A_LoopFilePath, "UTF-8")
            if InStr(txt, "`nr2`n") || SubStr(txt, 1, 3) = "r2`n" || SubStr(txt, 1, 4) = "r2`r`n"
                hasR2 := true
            if SubStr(txt, 1, 3) = "r1`n" || SubStr(txt, 1, 4) = "r1`r`n"
                hasR1 := true
            if A_LoopFileName = "preview_00000B04.cache" || A_LoopFileName = "preview_00000B05.cache"
                oldRemoved := false
        }
        Report("preview_cache_trim_handles_mixed_r1_r2", kept = 3 && hasR1 && hasR2 && oldRemoved,
            "kept=" kept " hasR1=" hasR1 " hasR2=" hasR2 " oldRemoved=" oldRemoved)

        ; 设置页「清理预览缓存」入口 PreviewCacheClear 必须删除全部 preview_*.cache（含 r2 结果缓存与树/目录缓存）。
        loop files cacheDir "\preview_*.cache"
            try FileDelete(A_LoopFilePath)
        mixed := [
            "r1`npath=" CacheEncode(source) "`nhash=" hash "`ntask=t`ntime=2026-12-27 15:00:00`nrules=r`ntruncated=0`n",
            sealed,
            "t2`nprobe=1`npath=" CacheEncode(source) "`nhash=" hash "`nnodes`nF`t0`t" CacheEncode(token) "`t1`tt`t0`t0`t-`n",
            "v2`npath=" CacheEncode(source) "`nhash=" hash "`nF`t" CacheEncode(token) "`t1`t0`t`n"]
        idx := 0
        for item in mixed
        {
            idx++
            WriteTextAtomic(cacheDir "\preview_0000C00" idx ".cache", item, "UTF-8")
        }
        cleared := PreviewCacheClear()
        remain := 0
        loop files cacheDir "\preview_*.cache"
            remain++
        Report("preview_cache_clear_removes_r1_r2_tree_listing_caches", cleared = 4 && remain = 0,
            "cleared=" cleared " remain=" remain)
    }
    catch as err
    {
        Report("unit_tests_unexpected_error", false, err.Message " line=" A_LineNumber)
    }
    FileAppend("SUMMARY|total=" total " fail=" failed "`n", "*", "UTF-8")
    ExitApp(failed ? 1 : 0)
}

Fail("unknown mode: " mode)

SetIniText(path, text)
{
    f := FileOpen(path, "w", "UTF-8-RAW")
    try f.Write(text)
    finally f.Close()
    IniText.Invalidate(path)
}
