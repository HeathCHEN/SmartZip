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
