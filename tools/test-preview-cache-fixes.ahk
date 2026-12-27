#Requires AutoHotkey v2.0
#Warn All, Off
; 4.15.52 预览/缓存/上次实际结果 12 项修复的宿主回归辅助（合成数据，不读取真实缓存/密码库）。
; 模式：
;   fingerprint-tests <workDir>
;   cache-tests <workDir>
;   result-tests <workDir>
;   cache-info <path>
#Include ..\modules\Util.ahk
#Include ..\modules\IniStore.ahk
#Include ..\modules\FileIo.ahk
#Include ..\PasswordVault.ahk
#Include ..\modules\PreviewCache.ahk
#Include ..\modules\PreviewProbePolicy.ahk
#Include ..\ui\Localization.ahk
#Include ..\ui\LocalizationStrings.ahk
#Include ..\modules\ArchiveSupport.ahk
#Include ..\ArchiveDetect.ahk

if (A_Args.Length < 1)
{
    FileAppend("usage: test-preview-cache-fixes.ahk <mode> ...`n", "*", "UTF-8")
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
Obs(name, value)
{
    FileAppend("OBS|" name "|" value "`n", "*", "UTF-8")
}
Fail(msg)
{
    FileAppend("ERROR|" msg "`n", "*", "UTF-8")
    ExitApp(1)
}
SetIniText(path, text)
{
    f := FileOpen(path, "w", "UTF-8-RAW")
    try f.Write(text)
    finally f.Close()
    IniText.Invalidate(path)
}
WriteBytes(path, size, fill := 0x5A)
{
    buf := Buffer(Min(size, 65536), fill)
    f := FileOpen(path, "w")
    try
    {
        remaining := size
        while remaining > 0
        {
            n := Min(remaining, buf.Size)
            f.RawWrite(buf, n)
            remaining -= n
        }
    }
    finally f.Close()
}
CountCache(dir)
{
    n := 0
    loop files dir "\preview_*.cache"
        n++
    return n
}
TouchSize(path, bytes)
{
    f := FileOpen(path, "w")
    try
    {
        f.Seek(bytes - 1)
        f.WriteUInt(0)
    }
    finally f.Close()
}
ClearCacheDir(cacheDir)
{
    loop files cacheDir "\preview_*.cache*"
        try FileDelete(A_LoopFilePath)
}

if mode = "cache-info"
{
    path := A_Args[2]
    hash := PreviewFileHash(path)
    cache := PreviewCacheFile(path, "result", hash)
    FileAppend("CACHEINFO|" hash "|" cache "`n", "*", "UTF-8")
    ExitApp(0)
}

if mode = "fingerprint-tests"
{
    work := RTrim(A_Args[2], "\")
    if !DirExist(work)
        DirCreate(work)
    ; 分卷组：splitvol.7z.001/.002/.003
    loop 3
        WriteBytes(work "\splitvol.7z." Format("{:03d}", A_Index), 65536 + A_Index * 1024, 0x40 + A_Index)
    v1 := work "\splitvol.7z.001", v2 := work "\splitvol.7z.002", v3 := work "\splitvol.7z.003"
    h1 := PreviewFileHash(v1)
    c1 := PreviewCacheFile(v1, "tree1", h1)
    r1 := PreviewCacheFile(v1, "result", h1)
    ; 只改第二卷内容与大小，主卷不变。
    Sleep(1100)
    WriteBytes(v2, 70000, 0x77)
    h2 := PreviewFileHash(v1)
    Report("multi_volume_second_volume_change_invalidates", h1 != "" && h2 != "" && h1 != h2 && PreviewCacheFile(v1, "tree1", h2) != c1 && PreviewCacheFile(v1, "result", h2) != r1,
        "h1=" SubStr(h1, 1, 12) " h2=" SubStr(h2, 1, 12))
    ; 仅改第二卷 mtime（同大小同内容）也必须失效。
    Loop 2
        FileSetTime(DateAdd(A_Now, -A_Index, "Minutes"), v2, "M")
    h3 := PreviewFileHash(v1)
    Report("multi_volume_second_volume_mtime_change_invalidates", h3 != h2, "h2=" SubStr(h2, 1, 12) " h3=" SubStr(h3, 1, 12))
    ; 第二卷缺失：必须改变指纹并包含 missing 成员。
    FileMove(v2, v2 ".bak", 1)
    h4 := PreviewFileHash(v1)
    Report("multi_volume_missing_volume_invalidates", h4 != "" && h4 != h3, "h3=" SubStr(h3, 1, 12) " h4=" SubStr(h4, 1, 12))
    ; 恢复第二卷改第三卷，同样失效。
    FileMove(v2 ".bak", v2, 1)
    Sleep(1100)
    WriteBytes(v3, 80000, 0x33)
    h5 := PreviewFileHash(v1)
    Report("multi_volume_third_volume_change_invalidates", h5 != h4 && h5 != h3, "h4=" SubStr(h4, 1, 12) " h5=" SubStr(h5, 1, 12))
    ; 单卷保持旧算法（旧 r1/树缓存可继续命中）。
    single := work "\single.zip"
    WriteBytes(single, 40000, 0x21)
    hs := PreviewFileHash(single)
    hSample := PreviewFileSampleHash(single)
    Report("single_volume_fingerprint_unchanged", hs != "" && hs = hSample && PreviewFileHash(single) = hs, "hash=" SubStr(hs, 1, 12))
    ; 输入后续卷 .002 时同样覆盖整组：改动 .001 也会改变 .002 的指纹。
    hFromVol2 := PreviewFileHash(v2)
    Sleep(1100)
    WriteBytes(v1, 66000, 0x66)
    hFromVol2b := PreviewFileHash(v2)
    Report("multi_volume_hash_from_member_covers_group", hFromVol2 != "" && hFromVol2b != "" && hFromVol2 != hFromVol2b,
        "vol2Before=" SubStr(hFromVol2, 1, 12) " vol2After=" SubStr(hFromVol2b, 1, 12))
    FileAppend("SUMMARY|total=" total " fail=" failed "`n", "*", "UTF-8")
    ExitApp(failed ? 1 : 0)
}

if mode = "cache-tests"
{
    work := RTrim(A_Args[2], "\")
    if !DirExist(work)
        DirCreate(work)
    ini.path := work "\cache-tests.ini"
    cacheDir := PreviewCacheDir()
    if !DirExist(cacheDir)
        DirCreate(cacheDir)
    ClearCacheDir(cacheDir)
    now := A_Now

    ; 1) 三项缓存上限 =0 均表示不限制。
    ClearCacheDir(cacheDir)
    SetIniText(ini.path, "[set]`r`nlanguage=zh-CN`r`npreviewCacheMaxFiles=0`r`npreviewCacheMaxMB=0`r`npreviewCacheMaxDays=0`r`n")
    loop 205
    {
        p := cacheDir "\preview_0000" Format("{:04X}", A_Index) ".cache"
        f := FileOpen(p, "w", "UTF-8")
        try f.Write("r1`npath=x`nhash=x`n")
        finally f.Close()
        FileSetTime(DateAdd(now, -A_Index, "Minutes"), p, "M")
    }
    PreviewCacheTrim()
    kept := CountCache(cacheDir)
    Report("trim_maxFiles_zero_unlimited", kept = 205, "maxFiles=0 kept=" kept " expected=205")

    ClearCacheDir(cacheDir)
    SetIniText(ini.path, "[set]`r`nlanguage=zh-CN`r`npreviewCacheMaxFiles=0`r`npreviewCacheMaxMB=0`r`npreviewCacheMaxDays=0`r`n")
    loop 3
    {
        p := cacheDir "\preview_0000D00" A_Index ".cache"
        f := FileOpen(p, "w", "UTF-8")
        try f.Write("r1`npath=x`nhash=x`n")
        finally f.Close()
        FileSetTime(DateAdd(now, -100, "Days"), p, "M")
    }
    PreviewCacheTrim()
    keptDays := CountCache(cacheDir)
    Report("trim_maxDays_zero_unlimited", keptDays = 3, "maxDays=0 kept=" keptDays " expected=3")

    ClearCacheDir(cacheDir)
    SetIniText(ini.path, "[set]`r`nlanguage=zh-CN`r`npreviewCacheMaxFiles=0`r`npreviewCacheMaxMB=0`r`npreviewCacheMaxDays=0`r`n")
    loop 3
        TouchSize(cacheDir "\preview_0000M00" A_Index ".cache", 80 * 1024 * 1024)
    PreviewCacheTrim()
    keptMB := CountCache(cacheDir)
    Report("trim_maxMB_zero_unlimited", keptMB = 3, "maxMB=0 kept=" keptMB " expected=3")
    ClearCacheDir(cacheDir)

    ; 2) 空值/缺键回退默认值（200 个），正数上限仍生效。
    SetIniText(ini.path, "[set]`r`nlanguage=zh-CN`r`npreviewCacheMaxFiles=`r`npreviewCacheMaxMB=200`r`npreviewCacheMaxDays=30`r`n")
    loop 205
    {
        p := cacheDir "\preview_0000E" Format("{:04X}", A_Index) ".cache"
        f := FileOpen(p, "w", "UTF-8")
        try f.Write("r1`npath=x`nhash=x`n")
        finally f.Close()
        FileSetTime(DateAdd(now, -A_Index, "Minutes"), p, "M")
    }
    PreviewCacheTrim()
    keptDefault := CountCache(cacheDir)
    Report("trim_blank_maxFiles_falls_back_to_default", keptDefault = 200, "blank kept=" keptDefault " expected=200")

    ClearCacheDir(cacheDir)
    SetIniText(ini.path, "[set]`r`nlanguage=zh-CN`r`npreviewCacheMaxFiles=2`r`npreviewCacheMaxMB=100`r`npreviewCacheMaxDays=30`r`n")
    loop 5
    {
        p := cacheDir "\preview_0000F0" A_Index ".cache"
        f := FileOpen(p, "w", "UTF-8")
        try f.Write("r1`npath=x`nhash=x`n")
        finally f.Close()
        FileSetTime(DateAdd(now, -A_Index, "Minutes"), p, "M")
    }
    PreviewCacheTrim()
    kept2 := CountCache(cacheDir)
    Report("trim_positive_maxFiles_works", kept2 = 2, "maxFiles=2 kept=" kept2)

    ClearCacheDir(cacheDir)
    SetIniText(ini.path, "[set]`r`nlanguage=zh-CN`r`npreviewCacheMaxFiles=200`r`npreviewCacheMaxMB=100`r`npreviewCacheMaxDays=3`r`n")
    pOld := cacheDir "\preview_0000F99.cache"
    f := FileOpen(pOld, "w", "UTF-8")
    try f.Write("r1`npath=x`nhash=x`n")
    finally f.Close()
    FileSetTime(DateAdd(now, -10, "Days"), pOld, "M")
    PreviewCacheTrim()
    Report("trim_positive_maxDays_works", CountCache(cacheDir) = 0, "maxDays=3 old10d kept=" CountCache(cacheDir))

    ; 3) 清理/裁剪删除中断残留 preview_*.cache.tmp.<pid>，保留当前进程临时文件。
    ClearCacheDir(cacheDir)
    SetIniText(ini.path, "[set]`r`nlanguage=zh-CN`r`npreviewCacheMaxFiles=0`r`npreviewCacheMaxMB=0`r`npreviewCacheMaxDays=0`r`n")
    p1 := cacheDir "\preview_0000AAAA.cache"
    f := FileOpen(p1, "w", "UTF-8")
    try f.Write("r1`npath=x`nhash=x`n")
    finally f.Close()
    tmpOld := cacheDir "\preview_0000AAAA.cache.tmp.1234"
    f := FileOpen(tmpOld, "w", "UTF-8")
    try f.Write("partial")
    finally f.Close()
    cleared := PreviewCacheClear()
    tmpLeft := FileExist(tmpOld) ? 1 : 0
    Report("clear_removes_tmp_residue_and_counts_it", cleared = 2 && !FileExist(p1) && !tmpLeft,
        "cleared=" cleared " tmpLeft=" tmpLeft)

    ; 裁剪路径同样清理残留 tmp，但不误删正常缓存与当前进程临时文件。
    f := FileOpen(p1, "w", "UTF-8")
    try f.Write("r1`npath=x`nhash=x`n")
    finally f.Close()
    tmpOld2 := cacheDir "\preview_0000BBBB.cache.tmp.4321"
    f := FileOpen(tmpOld2, "w", "UTF-8")
    try f.Write("partial")
    finally f.Close()
    curPid := DllCall("GetCurrentProcessId", "UInt")
    tmpCurrent := cacheDir "\preview_0000BBBB.cache.tmp." curPid
    f := FileOpen(tmpCurrent, "w", "UTF-8")
    try f.Write("inflight")
    finally f.Close()
    PreviewCacheTrim()
    okTrimTmp := !FileExist(tmpOld2) && FileExist(p1) && FileExist(tmpCurrent)
    if FileExist(tmpCurrent)
        FileDelete(tmpCurrent)
    Report("trim_removes_stale_tmp_and_keeps_current_pid_and_cache", okTrimTmp,
        "staleRemoved=" (!FileExist(tmpOld2)) " cacheKept=" FileExist(p1) " currentPidKept=" okTrimTmp)
    ClearCacheDir(cacheDir)
    FileAppend("SUMMARY|total=" total " fail=" failed "`n", "*", "UTF-8")
    ExitApp(failed ? 1 : 0)
}

if mode = "result-tests"
{
    work := RTrim(A_Args[2], "\")
    if !DirExist(work)
        DirCreate(work)
    ini.path := work "\result-tests.ini"
    SetIniText(ini.path, "[set]`r`nlanguage=zh-CN`r`npreviewCacheMaxFiles=200`r`npreviewCacheMaxMB=200`r`npreviewCacheMaxDays=30`r`n")
    cacheDir := PreviewCacheDir()
    if !DirExist(cacheDir)
        DirCreate(cacheDir)
    loop files cacheDir "\preview_*.cache*"
        try FileDelete(A_LoopFilePath)
    source := work "\source-rotation.zip"
    WriteBytes(source, 30000, 0x31)
    hash := PreviewFileHash(source)
    entries := ["F" Chr(9) CacheEncode("rotation-token.txt") Chr(9) 42]
    body := PreviewActualResultText(source, hash, "task-rotation", "2026-12-27 15:00:00", "rules-rotation", false, entries)

    ; ---- 7) r2 绑定当前密码库标识，主密码轮换后旧 r2 判失效且不被旧主密码解密 ----
    credOld := PasswordVault.Derive("OldMaster52!")
    credNew := PasswordVault.Derive("NewMaster52!")
    sealed := PreviewActualResultSeal(body, hash, credOld, "ask")
    lines := StrSplit(sealed, "`n", "`r")
    hasVaultHeader := InStr(sealed, "`nvault=" credOld.id "`n") > 0 || InStr(sealed, "`r`nvault=" credOld.id) > 0
    Report("r2_header_binds_vault_id", hasVaultHeader && lines[1] = "r2" && !InStr(sealed, "rotation-token.txt"),
        "vaultId=" SubStr(credOld.id, 1, 8) " header=" hasVaultHeader)
    cachePath := work "\preview_0000A701.cache"
    WriteTextAtomic(cachePath, sealed, "UTF-8")
    resSame := PreviewActualResultLoad(cachePath, source, hash, 0, "OldMaster52!", credOld.id)
    resSameCred := PreviewActualResultLoad(cachePath, source, hash, credOld, "", credOld.id)
    resWrong := PreviewActualResultLoad(cachePath, source, hash, 0, "WrongMaster52!", credOld.id)
    Report("r2_same_vault_unlock_and_wrong_password_still_work",
        resSame.status = "ok" && resSame.meta != "" && resSame.meta.entries.Length = 1
            && resSameCred.status = "ok" && resWrong.status = "wrong-password" && resWrong.meta = "",
        "pwd=" resSame.status " cred=" resSameCred.status " wrong=" resWrong.status)
    resRotPwd := PreviewActualResultLoad(cachePath, source, hash, 0, "OldMaster52!", credNew.id)
    resRotCurrent := PreviewActualResultLoad(cachePath, source, hash, 0, "NewMaster52!", credNew.id)
    resRotCred := PreviewActualResultLoad(cachePath, source, hash, credNew, "", credNew.id)
    Report("r2_rotated_vault_old_cache_stale_and_not_decryptable",
        resRotPwd.status = "stale-vault" && resRotPwd.meta = ""
            && resRotCurrent.status = "stale-vault" && resRotCurrent.meta = ""
            && resRotCred.status = "stale-vault" && resRotCred.meta = "",
        "oldPwd=" resRotPwd.status " newPwd=" resRotCurrent.status " newCred=" resRotCred.status)
    ; 兼容 4.15.51 无 vault= 头的旧 r2：同 vault 仍可解，换 vault 也判失效。
    legacy := RegExReplace(sealed, "(?m)^vault=[0-9A-Fa-f]+\r?\n", "")
    legacyPath := work "\preview_0000A702.cache"
    WriteTextAtomic(legacyPath, legacy, "UTF-8")
    resLegacySame := PreviewActualResultLoad(legacyPath, source, hash, 0, "OldMaster52!", credOld.id)
    resLegacyRot := PreviewActualResultLoad(legacyPath, source, hash, 0, "OldMaster52!", credNew.id)
    Report("legacy_r2_without_vault_header_same_vault_ok_rotated_stale",
        resLegacySame.status = "ok" && resLegacyRot.status = "stale-vault",
        "same=" resLegacySame.status " rotated=" resLegacyRot.status)

    ; ---- 10) 超大结果清单：写入前按上限裁剪并可读回；Seal 超限拒绝写出 ----
    longName := ""
    loop 260
        longName .= "密"
    bigEntries := []
    loop 4000
        bigEntries.Push("F" Chr(9) CacheEncode(longName A_Index ".txt") Chr(9) A_Index)
    fit := PreviewActualResultFitText(source, hash, "task-big", "2026-12-27 15:00:00", "rules-big", false, bigEntries)
    Report("oversize_fit_truncates_under_limit",
        fit.text != "" && fit.truncated && fit.entries.Length > 0 && fit.entries.Length < 4000
            && PreviewActualResultFits(fit.text)
            && PreviewActualResultText(source, hash, "task-big", "2026-12-27 15:00:00", "rules-big", true, fit.entries) = fit.text,
        "entries=" fit.entries.Length " truncated=" fit.truncated " bytes=" (StrPut(fit.text, "UTF-8") - 1))
    credBig := PasswordVault.Derive("BigMaster52!")
    sealedFit := ""
    sealErr := ""
    try sealedFit := PreviewActualResultSeal(fit.text, hash, credBig, "ask")
    catch as e
        sealErr := e.Message
    fitPath := work "\preview_0000A703.cache"
    if sealedFit != ""
        WriteTextAtomic(fitPath, sealedFit, "UTF-8")
    resBig := PreviewActualResultLoad(fitPath, source, hash, credBig)
    Report("oversize_r2_write_then_read_ok",
        sealErr = "" && resBig.status = "ok" && IsObject(resBig.meta)
            && resBig.meta.entries.Length = fit.entries.Length && resBig.meta.truncated
            && FileGetSize(fitPath) > 1000000,
        "sealErr=[" sealErr "] status=" resBig.status " entries=" (IsObject(resBig.meta) ? resBig.meta.entries.Length : 0) " bytes=" (sealedFit != "" ? StrLen(sealedFit) : 0))
    ; 直接密封超大正文必须拒绝（绝不写出读不回的缓存）。
    bigBody := PreviewActualResultText(source, hash, "task-too-big", "2026-12-27 15:00:00", "rules-big", false, bigEntries)
    rejected := false, rejectMsg := ""
    try PreviewActualResultSeal(bigBody, hash, credBig, "ask")
    catch as e
    {
        rejected := true
        rejectMsg := e.Message
    }
    Report("oversize_seal_rejects_unreadable_payload", rejected && rejectMsg != "", "rejected=" rejected " msg=" rejectMsg)

    ; ---- 12) 状态策略：通用嵌套上限/跳过计数进入未检查分类与对象示例 ----
    detailItems := [
        { kind: "limit", name: "twoA.zip", size: 1000, detail: "" },
        { kind: "limit", name: "twoB.zip", size: 2000, detail: "" }]
    counts := Map("limit", 2)
    opts := Map("truncated", false, "maxCandidates", 60, "foundPending", 0)
    statusText := EmbeddedSkipStatusSuffix(detailItems, counts, opts, (bytes) => Format("{} B", bytes))
    Report("probe_limit_status_reports_limit_and_examples",
        InStr(statusText, "2 个候选未检查：超过嵌套上限 2") && InStr(statusText, "twoA.zip") && InStr(statusText, "twoB.zip"),
        statusText)
    sizeText := EmbeddedSkipStatusSuffix([{ kind: "size", name: "big.mp4", size: 4096, detail: "" }], Map("size", 1), opts, (bytes) => Format("{} B", bytes))
    Report("probe_size_skip_status_reports_size_limit",
        InStr(sizeText, "超过体积上限 1") && InStr(sizeText, "big.mp4"), sizeText)
    keys := ["已检查 {1} 个候选，仍有候选未检查", "内藏压缩包未完全检查", "达到嵌套上限（上限 {1} 个）",
        "本次预览未完全展开：", "展开嵌套 {1} 个", "识别内藏 {1} 个", "跳过 {1} 个较大文件", "{1} 个候选结构损坏",
        "此缓存由旧密码库加密，已失效；请重新解压以生成新的上次实际结果。",
        "{1} 个文件    ·    解压后 {2}    ·    {3}", "包内顶层 {1} 项（{2} 个文件夹、{3} 个文件）"]
    missing := ""
    for k in keys
        if !LocMap.Has(k) || LocMap[k] = k
            missing .= (missing != "" ? "," : "") k
    Report("localization_templates_for_new_wording_present", missing = "", missing = "" ? "keys=" keys.Length : "missing=" missing)
    loop files cacheDir "\preview_*.cache*"
        try FileDelete(A_LoopFilePath)
    FileAppend("SUMMARY|total=" total " fail=" failed "`n", "*", "UTF-8")
    ExitApp(failed ? 1 : 0)
}

Fail("unknown mode: " mode)
