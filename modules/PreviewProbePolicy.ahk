; SmartZip 公共核心：预览内藏候选策略、解出失败分类与状态文案格式。
; 不依赖窗口/预览实例，便于 tools/test-probe-policy.ps1 直接驱动单测。

; 数据/安装器/系统容器/文档容器等“普通内容”后缀：预览不再把它们当成可能夹带内藏包的载体
; 逐个解出扫描。参考 WatchService.ContentExcludedExt 的约定，并补充 Unity/游戏常见数据后缀。
EmbeddedProbeExcludedExtMap()
{
    static names := Map(
        ; 纯文本/配置/代码（沿用旧排除列表，并补充常见配置后缀）
        "txt", 1, "md", 1, "json", 1, "xml", 1, "html", 1, "htm", 1, "css", 1, "js", 1, "ts", 1,
        "cs", 1, "ahk", 1, "ps1", 1, "ini", 1, "log", 1, "csv", 1, "yml", 1, "yaml", 1, "py", 1,
        "java", 1, "c", 1, "h", 1, "cpp", 1, "go", 1, "rs", 1, "sh", 1, "bat", 1, "cmd", 1,
        "cfg", 1, "config", 1, "properties", 1, "toml", 1, "sql", 1, "map", 1,
        ; 数据/二进制/系统/安装器/磁盘镜像/数据库/缓存
        "dat", 1, "bin", 1, "msi", 1, "msp", 1, "mst", 1, "msu", 1, "msm", 1,
        "dll", 1, "sys", 1, "drv", 1, "ocx", 1, "cpl", 1, "mui", 1,
        "img", 1, "vhd", 1, "vhdx", 1, "vmdk", 1, "vdi", 1, "esd", 1, "swm", 1,
        "db", 1, "sqlite", 1, "sqlite3", 1, "db3", 1, "mdb", 1, "accdb", 1,
        "resource", 1, "resources", 1, "assets", 1, "ress", 1, "cache", 1, "pdb", 1,
        "pak", 1, "pck", 1, "bundle", 1, "uasset", 1, "umap", 1, "wad", 1, "vpk", 1, "bsa", 1, "esm", 1, "esp", 1,
        "so", 1, "dylib", 1, "lib", 1, "obj", 1, "o", 1, "a", 1, "class", 1, "pyc", 1, "pyd", 1, "dmp", 1,
        "appx", 1, "msix", 1, "appxbundle", 1, "msixbundle", 1,
        ; Office / OpenDocument / EPUB / XPS 等本身是 ZIP 容器的文档，避免把其内部结构当成内藏包
        "docx", 1, "docm", 1, "dotx", 1, "dotm", 1,
        "xlsx", 1, "xlsm", 1, "xltx", 1, "xltm", 1,
        "pptx", 1, "pptm", 1, "potx", 1, "potm", 1, "ppsx", 1, "ppsm", 1,
        "odt", 1, "ods", 1, "odp", 1, "ott", 1, "ots", 1, "otp", 1,
        "epub", 1, "xps", 1, "oxps", 1,
        ; 可执行文件只按自解压归档（PE + 尾部归档）识别，不整体扫描普通程序。
        "exe", 1, "com", 1, "scr", 1)
    return names
}

EmbeddedProbeIsTextExt(ext)
{
    static texts := Map("txt", 1, "md", 1, "json", 1, "xml", 1, "html", 1, "htm", 1, "css", 1,
        "js", 1, "ts", 1, "cs", 1, "ahk", 1, "ps1", 1, "ini", 1, "log", 1, "csv", 1,
        "yml", 1, "yaml", 1, "py", 1, "java", 1, "c", 1, "h", 1, "cpp", 1, "go", 1,
        "rs", 1, "sh", 1, "bat", 1, "cmd", 1, "cfg", 1, "config", 1, "properties", 1,
        "toml", 1, "sql", 1, "map", 1)
    return ext != "" && texts.Has(StrLower(ext))
}

; 可执行后缀单独处理：解出后先用 ArchiveDetect.SfxCandidate 快速确认是否是 PE+尾部归档。
EmbeddedProbeSfxExt(ext)
{
    ext := StrLower(ext)
    return ext = "exe" || ext = "com" || ext = "scr"
}

; 预览探测候选的文件名后缀判定（不含自动识别开关与预算）。
; archiveExt: 后缀已被 [ext]/内置压缩格式覆盖，走嵌套压缩包分支。
EmbeddedProbeCarrierExt(ext, archiveExt := false)
{
    if archiveExt
        return false
    ext := StrLower(ext)
    if ext = ""
        return true
    if EmbeddedProbeIsTextExt(ext)
        return false
    return !EmbeddedProbeExcludedExtMap().Has(ext)
}

; 7-Zip 单条解出失败分类：返回 { kind, detail }，kind 直接作为未检查原因类别。
EmbeddedProbeClassifyExtract(exitCode, output, timedOut := false, cancelled := false)
{
    if cancelled
        return { kind: "cancelled", detail: "" }
    if timedOut
        return { kind: "timeout", detail: "" }
    text := StrLower(output != "" ? output : "")
    if RegExMatch(text, "i)wrong password|cannot open encrypted archive|can not open encrypted archive|data error in encrypted")
        return { kind: "auth", detail: "" }
    if exitCode = 0 && !RegExMatch(text, "i)\berror\b|unexpected end|missing volume|cannot open")
        return { kind: "", detail: "" }
    return { kind: "extract", detail: exitCode != 0 ? "7-Zip 退出码 " exitCode : "" }
}

EmbeddedProbeReasonCountLabel(kind)
{
    static labels := Map(
        "encrypted", "已加密",
        "size", "超过体积上限",
        "limit", "超过嵌套上限",
        "budget", "受单次检查上限限制",
        "damaged", "结构损坏",
        "disk", "临时盘不足",
        "timeout", "解出超时",
        "extract", "无法解出",
        "auth", "解密失败",
        "unreadable", "无法读取")
    return labels.Has(kind) ? labels[kind] : "未检查"
}

EmbeddedProbeReasonBrief(kind)
{
    static labels := Map(
        "encrypted", "已加密",
        "size", "超过体积上限",
        "limit", "超过嵌套上限",
        "budget", "受单次检查上限限制",
        "damaged", "结构损坏",
        "disk", "临时盘空间不足",
        "timeout", "解出超时",
        "extract", "无法解出",
        "auth", "解密失败",
        "locked", "需要密码",
        "unreadable", "无法读取")
    return labels.Has(kind) ? labels[kind] : "未检查"
}

EmbeddedProbeReasonLong(kind, detail := "")
{
    switch kind
    {
        case "size": return LocTr("超过体积上限")
        case "encrypted": return LocTr("已加密")
        case "locked": return LocTr("内藏包需要密码")
        case "budget": return LocTr("受单次检查上限限制")
        case "limit": return LocTr("超过嵌套上限")
        case "damaged": return LocTr("结构损坏")
        case "timeout": return LocTr("解出超时")
        case "extract": return LocTr("无法解出")
        case "auth": return LocTr("解密失败（密码错误或文件损坏）")
        case "unreadable": return LocTr("无法读取")
        case "disk": return detail != "" ? detail : LocTr("临时盘空间不足")
    }
    return detail != "" ? detail : LocTr("未检查")
}

EmbeddedProbeJoin(list, englishSep, chineseSep)
{
    text := ""
    for i, item in list
        text .= (i > 1 ? (LocIsEnglish() ? englishSep : chineseSep) : "") item
    return text
}

; 生成内藏识别状态后缀（分类计数 + 最多 3 个对象示例），不重复统计总数。
; counts: Map(kind => count)；opts: Map(truncated, maxCandidates, foundPending, maxEmbeddedProbes, maxNested, byteLimit)
; details: NoteEmbeddedSkip 记录数组；sizeTextFn: 可选的字节文本格式化函数。
EmbeddedSkipStatusSuffix(details, counts, opts, sizeTextFn := "")
{
    static order := ["encrypted", "size", "limit", "budget", "damaged", "disk", "timeout", "extract", "auth", "unreadable"]
    en := LocIsEnglish()
    sep := en ? "; " : "；"
    suffix := ""
    skipTotal := 0
    reasonParts := []
    for kind in order
    {
        n := counts.Has(kind) ? Integer(counts[kind]) : 0
        if n <= 0
            continue
        skipTotal += n
        reasonParts.Push(LocTr(EmbeddedProbeReasonCountLabel(kind)) " " n)
    }
    truncated := opts.Has("truncated") && opts["truncated"]
    if skipTotal > 0
        suffix .= sep Format(LocTr("{1} 个候选未检查：{2}"), skipTotal, EmbeddedProbeJoin(reasonParts, ", ", "、"))
    if truncated
        suffix .= sep Format(LocTr("候选总数超过 {1} 个"), opts.Has("maxCandidates") ? opts["maxCandidates"] : 0)
    foundPending := opts.Has("foundPending") ? Integer(opts["foundPending"]) : 0
    if foundPending > 0
        suffix .= sep Format(LocTr("已发现 {1} 个内藏压缩包待解锁或无法展开"), foundPending)
    if IsObject(details) && details.Length > 0
    {
        maxShow := 3
        showCount := Min(details.Length, maxShow)
        items := []
        loop showCount
        {
            item := details[A_Index]
            size := ""
            if item.HasOwnProp("size") && item.size > 0 && sizeTextFn != ""
                size := " " sizeTextFn.Call(item.size)
            name := item.HasOwnProp("name") ? item.name : "候选"
            brief := EmbeddedSkipDetailBrief(item)
            items.Push(name size (en ? " (" brief ")" : "（" brief "）"))
        }
        totalShown := Max(skipTotal, details.Length)
        if details.Length > maxShow
            suffix .= sep Format(LocTr("未检查对象示例（共 {1} 个，仅列前 {2} 个）：{3}"),
                totalShown, showCount, EmbeddedProbeJoin(items, ", ", "、"))
        else
            suffix .= sep LocTr("未检查对象：") EmbeddedProbeJoin(items, ", ", "、")
    }
    return suffix
}

EmbeddedSkipDetailBrief(item)
{
    if !item.HasOwnProp("kind")
        return LocTr("未检查")
    if item.kind = "disk" && item.HasOwnProp("detail") && item.detail != ""
        return item.detail
    return LocTr(EmbeddedProbeReasonBrief(item.kind))
}
