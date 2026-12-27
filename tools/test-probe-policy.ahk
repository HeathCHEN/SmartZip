#Requires AutoHotkey v2.0
#Warn All, Off
; 预览内藏候选策略/状态文案/缓存清理单测：不启动 SmartZip，不接触真实数据。
; 用法：AutoHotkey64.exe test-probe-policy.ahk <隔离工作目录>
#Include ..\modules\Util.ahk
#Include ..\modules\IniStore.ahk
#Include ..\ui\Localization.ahk
#Include ..\ui\LocalizationStrings.ahk
#Include ..\modules\PreviewProbePolicy.ahk
#Include ..\modules\PreviewCache.ahk

if (A_Args.Length < 1)
{
    FileAppend("CASE|usage|FAIL|缺少隔离工作目录参数`n", "*", "UTF-8")
    ExitApp(2)
}
work := RTrim(A_Args[1], "\")
if !DirExist(work)
    DirCreate(work)
ini.path := work "\probe-test.ini"
SetIniLanguage("zh-CN")
total := 0, failed := 0
Report(name, ok, detail := "")
{
    global total, failed
    total++
    if !ok
        failed++
    FileAppend("CASE|" name "|" (ok ? "PASS" : "FAIL") "|" detail "`n", "*", "UTF-8")
}
SetIniLanguage(lang)
{
    text := "[set]`r`nlanguage=" lang "`r`npreviewCacheMaxFiles=200`r`npreviewCacheMaxMB=200`r`npreviewCacheMaxDays=30`r`n"
    f := FileOpen(ini.path, "w", "UTF-8-RAW")
    f.Write(text)
    f.Close()
}
SizeText(bytes) => Format("{} B", bytes)

; 1) 候选过滤：媒体/图片/文档/未知后缀保留；数据/安装器/系统/办公容器排除。
ok := EmbeddedProbeCarrierExt("mp4") && EmbeddedProbeCarrierExt("png") && EmbeddedProbeCarrierExt("pdf")
    && EmbeddedProbeCarrierExt("jpg") && EmbeddedProbeCarrierExt("") && EmbeddedProbeCarrierExt("zzz")
    && !EmbeddedProbeCarrierExt("zip", true) && !EmbeddedProbeCarrierExt("rar", true)
Report("carrier_allows_media_docs_unknown", ok, "mp4=" EmbeddedProbeCarrierExt("mp4") " png=" EmbeddedProbeCarrierExt("png") " pdf=" EmbeddedProbeCarrierExt("pdf") " unknown=" EmbeddedProbeCarrierExt("zzz") " archiveBranch=" EmbeddedProbeCarrierExt("zip", true))

bad := ["dat", "bin", "msi", "exe", "dll", "sys", "img", "assets", "pak", "so", "pdb", "ress", "resource", "db", "docx", "xlsx", "pptx", "epub", "txt", "ini", "json"]
leaked := ""
for ext in bad
    if EmbeddedProbeCarrierExt(ext)
        leaked .= (leaked != "" ? "," : "") ext
Report("carrier_excludes_data_installer_system_containers", leaked = "",
    leaked = "" ? "excluded=" bad.Length : "leaked=" leaked)
Report("sfx_executables_gated_separately", EmbeddedProbeSfxExt("exe") && EmbeddedProbeSfxExt("com") && EmbeddedProbeSfxExt("scr") && !EmbeddedProbeSfxExt("dll"),
    "exe=" EmbeddedProbeSfxExt("exe") " dll=" EmbeddedProbeSfxExt("dll"))

; 2) 解出失败分类。
c1 := EmbeddedProbeClassifyExtract(-1, "", true, false)
c2 := EmbeddedProbeClassifyExtract(-1, "", false, true)
c3 := EmbeddedProbeClassifyExtract(2, "ERROR: Wrong password", false, false)
c4 := EmbeddedProbeClassifyExtract(2, "ERROR: Can not open the file as archive", false, false)
c5 := EmbeddedProbeClassifyExtract(0, "", false, false)
ok := c1.kind = "timeout" && c2.kind = "cancelled" && c3.kind = "auth" && c4.kind = "extract" && c5.kind = ""
Report("classify_extract_failures", ok, "timeout=" c1.kind " cancel=" c2.kind " auth=" c3.kind " extract=" c4.kind " ok=" c5.kind)

; 3) 状态文案：分类计数不重复、对象最多列 3 个、其余明说未逐一列出。
details := [
    { kind: "timeout", name: "globalgamemanagers.assets", size: 123648, detail: "" },
    { kind: "timeout", name: "resources.assets", size: 60188262, detail: "" },
    { kind: "extract", name: "sharedassets0.assets", size: 17511137, detail: "" },
    { kind: "unreadable", name: "UnityPlayer.dll", size: 1048576, detail: "" }]
counts := Map("timeout", 2, "extract", 1, "unreadable", 1)
opts := Map("truncated", false, "maxCandidates", 60, "foundPending", 0)
text := EmbeddedSkipStatusSuffix(details, counts, opts, SizeText)
ok := InStr(text, "4 个候选未检查：解出超时 2、无法解出 1、无法读取 1")
    && InStr(text, "未检查对象示例（共 4 个，仅列前 3 个）：")
    && InStr(text, "globalgamemanagers.assets 123648 B（解出超时）")
    && InStr(text, "resources.assets 60188262 B（解出超时）")
    && InStr(text, "sharedassets0.assets 17511137 B（无法解出）")
    && !InStr(text, "UnityPlayer.dll")
    && !InStr(text, "未完成检查") && !InStr(text, "其余 ")
    && !InStr(text, "超过单次检查上限")
Report("skip_status_reason_counts_and_object_limit", ok, text)

counts2 := Map("budget", 3)
details2 := [
    { kind: "budget", name: "a.mp4", size: 1000, detail: "" },
    { kind: "budget", name: "b.mp4", size: 2000, detail: "" },
    { kind: "budget", name: "c.mp4", size: 3000, detail: "" }]
text2 := EmbeddedSkipStatusSuffix(details2, counts2, opts, SizeText)
ok := InStr(text2, "3 个候选未检查：受单次检查上限限制 3")
    && InStr(text2, "未检查对象：a.mp4 1000 B（受单次检查上限限制）、b.mp4 2000 B（受单次检查上限限制）、c.mp4 3000 B（受单次检查上限限制）")
    && !InStr(text2, "其余")
Report("skip_status_budget_clear_not_error_like", ok, text2)

text3 := EmbeddedSkipStatusSuffix([], Map(), Map("truncated", true, "maxCandidates", 60, "foundPending", 0), SizeText)
Report("skip_status_truncated_note", text3 = "；候选总数超过 60 个", text3)

; 4) 英文模式同步。
SetIniLanguage("en")
countsEn := Map("timeout", 2, "extract", 1)
detailsEn := [
    { kind: "timeout", name: "a.mp4", size: 1000, detail: "" },
    { kind: "extract", name: "b.pdf", size: 2000, detail: "" },
    { kind: "extract", name: "c.png", size: 3000, detail: "" }]
textEn := EmbeddedSkipStatusSuffix(detailsEn, countsEn, opts, SizeText)
ok := InStr(textEn, "3 candidate(s) not checked: Extraction timed out 2, Extraction failed 1")
    && InStr(textEn, "Unchecked candidates: a.mp4 1000 B (Extraction timed out), b.pdf 2000 B (Extraction failed), c.png 3000 B (Extraction failed)")
    && !InStr(textEn, "候选未检查")
Report("skip_status_english_localized", ok, textEn)
SetIniLanguage("zh-CN")

; 5) 本地化模板齐全（中英词条生成自 LocalizationExtra.tsv）。
keys := ["已检查 {1} 个候选，发现 {2} 个内藏压缩包", "已检查 {1} 个候选，未发现内藏压缩包",
    "本次没有实际检查内藏候选", "未发现内藏压缩包", "{1} 个候选未检查：{2}",
    "未检查对象示例（共 {1} 个，仅列前 {2} 个）：{3}", "未检查对象：", "解出超时", "无法解出", "解密失败",
    "受单次检查上限限制", "已发现 {1} 个内藏压缩包待解锁或无法展开", "密码来自密码库", "密码由你输入"]
missing := ""
for k in keys
    if !LocMap.Has(k) || LocMap[k] = k
        missing .= (missing != "" ? "," : "") k
Report("localization_templates_present", missing = "", missing = "" ? "keys=" keys.Length : "missing=" missing)

; 6) PreviewCacheTrim：maxFiles 与 maxDays 都真正生效（修复 DateDiff 参数顺序）。
cacheDir := PreviewCacheDir()
if !DirExist(cacheDir)
    DirCreate(cacheDir)
loop files cacheDir "\preview_*.cache"
    FileDelete(A_LoopFilePath)
now := A_Now
loop 210
{
    p := cacheDir "\preview_" Format("{:08X}", A_Index) ".cache"
    f := FileOpen(p, "w", "UTF-8-RAW")
    f.Write("dummy")
    f.Close()
    FileSetTime(DateAdd(now, -A_Index, "Minutes"), p, "M")
}
SetIniLanguage("zh-CN")
PreviewCacheTrim()
countAfter := 0
newestKept := true
oldestKept := true
loop files cacheDir "\preview_*.cache"
{
    countAfter++
    name := A_LoopFileName
    if name = "preview_00000001.cache"
        newestKept := true
    if name = "preview_00000001.cache" || name = "preview_000000C8.cache"
        newestKept := true
    if name = "preview_000000C9.cache"
        oldestKept := false
    if name = "preview_000000D2.cache"
        oldestKept := false
}
ok := countAfter = 200 && newestKept && oldestKept && FileExist(cacheDir "\preview_00000001.cache")
    && FileExist(cacheDir "\preview_000000C8.cache") && !FileExist(cacheDir "\preview_000000C9.cache")
    && !FileExist(cacheDir "\preview_000000D2.cache")
Report("preview_cache_trim_maxfiles", ok, "count=" countAfter " newest=" FileExist(cacheDir "\preview_00000001.cache") " cut=" (!FileExist(cacheDir "\preview_000000C9.cache")))

; 过期文件：把最新一条改到 40 天前，maxDays=30 应删除它，其余保留 199 条。
FileSetTime(DateAdd(A_Now, -40, "Days"), cacheDir "\preview_00000001.cache", "M")
PreviewCacheTrim()
countExpired := 0
loop files cacheDir "\preview_*.cache"
    countExpired++
ok := countExpired = 199 && !FileExist(cacheDir "\preview_00000001.cache") && FileExist(cacheDir "\preview_00000002.cache")
Report("preview_cache_trim_maxdays", ok, "count=" countExpired " expiredRemoved=" (!FileExist(cacheDir "\preview_00000001.cache")))

FileAppend("SUMMARY|total=" total " fail=" failed "`n", "*", "UTF-8")
ExitApp(failed ? 1 : 0)
