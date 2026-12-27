#Requires AutoHotkey v2.0
#Warn All, Off
; Audit helper for 4.15.51 preview/cache/result-cache review (synthetic data only).
#Include ..\..\..\modules\Util.ahk
#Include ..\..\..\modules\IniStore.ahk
#Include ..\..\..\modules\FileIo.ahk
#Include ..\..\..\PasswordVault.ahk
#Include ..\..\..\modules\PreviewCache.ahk

if (A_Args.Length < 1)
{
    FileAppend("usage: host-helper.ahk <mode> ...`n", "*", "UTF-8")
    ExitApp(2)
}
mode := A_Args[1]
reportObs(name, value)
{
    FileAppend("OBS|" name "|" value "`n", "*", "UTF-8")
}
reportCase(name, ok, detail)
{
    FileAppend("CASE|" name "|" (ok ? "PASS" : "FAIL") "|" detail "`n", "*", "UTF-8")
}
writeIni(path, text)
{
    f := FileOpen(path, "w", "UTF-8-RAW")
    try f.Write(text)
    finally f.Close()
    IniText.Invalidate(path)
}
countCache(dir)
{
    n := 0
    loop files dir "\preview_*.cache"
        n++
    return n
}
touchSize(path, bytes)
{
    f := FileOpen(path, "w")
    try
    {
        f.Seek(bytes - 1)
        f.WriteUInt(0)
    }
    finally f.Close()
}
;

if mode = "hash-file"
{
    path := A_Args[2]
    hash := PreviewFileHash(path)
    cache := PreviewCacheFile(path, "tree1", hash)
    cacheResult := PreviewCacheFile(path, "result", hash)
    FileAppend("HASH|" hash "|TREE|" cache "|RESULT|" cacheResult "`n", "*", "UTF-8")
    ExitApp(0)
}

if mode = "trim-tests"
{
    work := RTrim(A_Args[2], "\")
    if !DirExist(work)
        DirCreate(work)
    ini.path := work "\audit.ini"
    cacheDir := PreviewCacheDir()
    if !DirExist(cacheDir)
        DirCreate(cacheDir)
    clearAll()
    {
        loop files cacheDir "\preview_*.cache*"
            try FileDelete(A_LoopFilePath)
    }

    ; 1) maxFiles=0 should mean unlimited; create 205 tiny caches.
    writeIni(ini.path, "[set]`r`npreviewCacheMaxFiles=0`r`npreviewCacheMaxMB=0`r`npreviewCacheMaxDays=0`r`n")
    now := A_Now
    loop 205
    {
        p := cacheDir "\preview_0000" Format("{:04X}", A_Index) ".cache"
        f := FileOpen(p, "w", "UTF-8")
        try f.Write("r1`npath=x`nhash=x`n")
        finally f.Close()
        FileSetTime(DateAdd(now, -A_Index, "Minutes"), p, "M")
    }
    PreviewCacheTrim()
    kept := countCache(cacheDir)
    reportCase("trim_maxFiles_zero_unlimited", kept = 205, "maxFiles=0 kept=" kept " expected=205 (actual default 200 applied)")

    ; 2) maxDays=0 should mean no expiry; old files must remain.
    clearAll()
    writeIni(ini.path, "[set]`r`npreviewCacheMaxFiles=0`r`npreviewCacheMaxMB=0`r`npreviewCacheMaxDays=0`r`n")
    loop 3
    {
        p := cacheDir "\preview_0000D00" A_Index ".cache"
        f := FileOpen(p, "w", "UTF-8")
        try f.Write("r1`npath=x`nhash=x`n")
        finally f.Close()
        FileSetTime(DateAdd(now, -100, "Days"), p, "M")
    }
    PreviewCacheTrim()
    keptDays := countCache(cacheDir)
    reportCase("trim_maxDays_zero_unlimited", keptDays = 3, "maxDays=0 kept=" keptDays " expected=3 (actual default 30 days applied)")

    ; 3) maxMB=0 should mean no size limit; 240MB total must remain.
    clearAll()
    writeIni(ini.path, "[set]`r`npreviewCacheMaxFiles=0`r`npreviewCacheMaxMB=0`r`npreviewCacheMaxDays=0`r`n")
    loop 3
    {
        p := cacheDir "\preview_0000M00" A_Index ".cache"
        touchSize(p, 80 * 1024 * 1024)
    }
    PreviewCacheTrim()
    keptMB := countCache(cacheDir)
    reportCase("trim_maxMB_zero_unlimited", keptMB = 3, "maxMB=0 kept=" keptMB " expected=3 (actual default 200MB applied)")
    clearAll()

    ; 4) Positive limits still work: maxFiles=2 keeps newest 2.
    writeIni(ini.path, "[set]`r`npreviewCacheMaxFiles=2`r`npreviewCacheMaxMB=100`r`npreviewCacheMaxDays=30`r`n")
    loop 5
    {
        p := cacheDir "\preview_0000F0" A_Index ".cache"
        f := FileOpen(p, "w", "UTF-8")
        try f.Write("r1`npath=x`nhash=x`n")
        finally f.Close()
        FileSetTime(DateAdd(now, -A_Index, "Minutes"), p, "M")
    }
    PreviewCacheTrim()
    kept2 := countCache(cacheDir)
    reportCase("trim_positive_maxFiles_works", kept2 = 2, "maxFiles=2 kept=" kept2)

    ; 5) maxDays=3 removes 10-day-old cache.
    clearAll()
    writeIni(ini.path, "[set]`r`npreviewCacheMaxFiles=200`r`npreviewCacheMaxMB=100`r`npreviewCacheMaxDays=3`r`n")
    p := cacheDir "\preview_0000F99.cache"
    f := FileOpen(p, "w", "UTF-8")
    try f.Write("r1`npath=x`nhash=x`n")
    finally f.Close()
    FileSetTime(DateAdd(now, -10, "Days"), p, "M")
    PreviewCacheTrim()
    reportCase("trim_positive_maxDays_works", countCache(cacheDir) = 0, "maxDays=3 old10d kept=" countCache(cacheDir))

    ; 6) PreviewCacheClear leaves crash-residual *.tmp.* files behind.
    clearAll()
    p1 := cacheDir "\preview_0000AAAA.cache"
    f := FileOpen(p1, "w", "UTF-8")
    try f.Write("r1`npath=x`nhash=x`n")
    finally f.Close()
    tmp := cacheDir "\preview_0000AAAA.cache.tmp.1234"
    f := FileOpen(tmp, "w", "UTF-8")
    try f.Write("r1`npartial")
    finally f.Close()
    cleared := PreviewCacheClear()
    leftover := FileExist(tmp) ? 1 : 0
    reportObs("clear_leaves_tmp_residue", "cleared=" cleared " tmpLeft=" leftover " tmpName=" (leftover ? "preview_*.cache.tmp.<pid>" : ""))
    FileAppend("SUMMARY|done=1`n", "*", "UTF-8")
    ExitApp(0)
}

if mode = "r2-rotation"
{
    work := RTrim(A_Args[2], "\")
    if !DirExist(work)
        DirCreate(work)
    source := work "\rot-source.zip"
    if !FileExist(source)
        Fail("missing source")
    hash := PreviewFileHash(source)
    entries := ["F" Chr(9) CacheEncode("rotation-token-51.txt") Chr(9) 42]
    body := PreviewActualResultText(source, hash, "task-rot", "2026-12-27 15:00:00", "rules-rot", false, entries)
    credOld := PasswordVault.Derive("OldMaster51!")
    sealed := PreviewActualResultSeal(body, hash, credOld, "ask")
    cacheDir := PreviewCacheDir()
    if !DirExist(cacheDir)
        DirCreate(cacheDir)
    cachePath := PreviewCacheFile(source, "result", hash)
    WriteTextAtomic(cachePath, sealed, "UTF-8")
    ; New vault created after disabling protection and enabling again with a new master (new random salt).
    credNew := PasswordVault.Derive("NewMaster51!")
    resNewCred := PreviewActualResultLoad(cachePath, source, hash, credNew)
    reportObs("rotation_session_credential_status", resNewCred.status)
    resNewPwd := PreviewActualResultLoad(cachePath, source, hash, 0, "NewMaster51!")
    reportObs("rotation_current_master_password_status", resNewPwd.status)
    resOldPwd := PreviewActualResultLoad(cachePath, source, hash, 0, "OldMaster51!")
    oldOk := resOldPwd.status = "ok" && IsObject(resOldPwd.meta) && resOldPwd.meta.entries.Length = 1
    reportObs("rotation_old_master_password_status", resOldPwd.status " entries=" (oldOk ? resOldPwd.meta.entries.Length : 0))
    reportCase("rotation_current_master_rejected_old_master_decrypts",
        resNewCred.status = "need-unlock" && resNewPwd.status = "wrong-password" && oldOk,
        "newCred=" resNewCred.status " newPwd=" resNewPwd.status " oldPwd=" resOldPwd.status " oldEntries=" (oldOk ? 1 : 0))
    FileAppend("SUMMARY|done=1`n", "*", "UTF-8")
    ExitApp(0)
}

if mode = "r2-oversize"
{
    work := RTrim(A_Args[2], "\")
    if !DirExist(work)
        DirCreate(work)
    source := work "\oversize-source.zip"
    if !FileExist(source)
        Fail("missing source")
    hash := PreviewFileHash(source)
    ; 4000 entries x ~260 CJK chars -> plaintext > 3 MB -> Sealed data > 3,000,000 bytes -> base64 > 4,000,000 chars.
    longName := ""
    loop 260
        longName .= "密"
    entries := []
    loop 4000
        entries.Push("F" Chr(9) CacheEncode(longName A_Index ".txt") Chr(9) A_Index)
    body := PreviewActualResultText(source, hash, "task-big", "2026-12-27 15:00:00", "rules-big", false, entries)
    cred := PasswordVault.Derive("BigMaster51!")
    sealed := ""
    sealErr := ""
    try sealed := PreviewActualResultSeal(body, hash, cred, "ask")
    catch as e
        sealErr := e.Message
    cachePath := PreviewCacheFile(source, "result", hash)
    WriteTextAtomic(cachePath, sealed, "UTF-8")
    size := FileGetSize(cachePath)
    res := PreviewActualResultLoad(cachePath, source, hash, cred)
    reportObs("oversize_body_chars", StrLen(body))
    reportObs("oversize_cache_file_bytes", size)
    reportObs("oversize_load_status", res.status)
    reportCase("oversize_r2_written_but_unreadable",
        sealErr = "" && res.status = "corrupt",
        "sealErr=[" sealErr "] fileBytes=" size " loadStatus=" res.status " expected=ok-after-write")
    FileAppend("SUMMARY|done=1`n", "*", "UTF-8")
    ExitApp(0)
}

Fail(msg)
{
    FileAppend("ERROR|" msg "`n", "*", "UTF-8")
    ExitApp(1)
}
Fail("unknown mode: " mode)
