; SmartZip 公共核心：压缩格式扩展名/分卷编号/7-Zip 版本等归档辅助。
; 供 ArchiveDetect、解压流程、下载监视与预览共用，不依赖 UI。

; 历史支持的内置压缩/容器扩展名。旧配置的 [ext] 可能只有早期默认项，关闭
; 「自动识别压缩包格式（忽略扩展名）」时仍应按这份列表识别 tgz/jar 等格式。
BuiltinArchiveExtensions()
{
    static list := ["001", "7z", "apk", "br", "brotli", "bz2", "bzip2", "cab", "ear",
        "gz", "gzip", "iso", "jar", "liz", "lz4", "lz5", "lzma", "rar", "tar",
        "tb2", "tbz", "tbz2", "tgz", "tliz", "tlz4", "tlz5", "txz", "tz2",
        "tzst", "tzstd", "war", "wim", "xz", "zip", "zst", "zstd"]
    return list
}

;读取 exe 的版本资源字符串（AHK 的 FileGetVersion 只给数字，识别不了 "26.05 ZS v1.5.7 R1"）
ZipVersionString(path)
{
    static cache := Map()
    key := StrLower(path)
    if cache.Has(key)
        return cache[key]
    result := ""
    try
    {
        size := DllCall("version\GetFileVersionInfoSizeW", "Str", path, "UInt*", &zero := 0, "UInt")
        if size
        {
            buf := Buffer(size, 0)
            if DllCall("version\GetFileVersionInfoW", "Str", path, "UInt", 0, "UInt", size, "Ptr", buf, "Int")
            {
                if DllCall("version\VerQueryValueW", "Ptr", buf, "Str", "\VarFileInfo\Translation", "Ptr*", &trans := 0, "UInt*", &transLen := 0, "Int")
                {
                    loop transLen // 4
                    {
                        lang := NumGet(trans, (A_Index - 1) * 4, "UShort")
                        page := NumGet(trans, (A_Index - 1) * 4 + 2, "UShort")
                        sub := Format("\StringFileInfo\{:04x}{:04x}\FileVersion", lang, page)
                        if DllCall("version\VerQueryValueW", "Ptr", buf, "Str", sub, "Ptr*", &val := 0, "UInt*", &valLen := 0, "Int") && valLen > 0
                        {
                            result := StrGet(val, valLen, "UTF-16")
                            break
                        }
                    }
                }
            }
        }
    }
    cache[key] := result
    return result
}

; ===== 分卷识别：只依赖文件名和同目录文件，不读取压缩包内容 =====
PadNumber(number, width)
{
    text := "" number
    while StrLen(text) < width
        text := "0" text
    return text
}

SortNumbers(items)
{
    if items.Length < 2
        return items
    loop items.Length - 1
    {
        index := A_Index
        while index >= 1 && items[index] > items[index + 1]
        {
            value := items[index], items[index] := items[index + 1], items[index + 1] := value
            index--
        }
    }
    return items
}

; 兼容旧调用：分卷组识别统一由 ArchiveDetect.Volumes 提供。
ArchiveVolumes(path)
{
    return ArchiveDetect.Volumes(path)
}

