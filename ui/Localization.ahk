; AHK 侧界面语言与共享文案翻译（与设置窗口使用同一份英文资源词条）。
; 当前语言读取 [set] language，缺省/未知值按 zh-CN；每次读取前失效缓存，保证设置的
; 语言切换能被下载监视后台进程和当前进程及时看到。

LocCurrentLanguage()
{
    value := "zh-CN"
    try
    {
        if IsSet(ini) && ini.path
        {
            try IniText.Invalidate(ini.path)
            value := IniText.Read(ini.path, "set", "language", "zh-CN")
        }
    }
    catch
    {
        try value := ini.Read("language", "zh-CN", "set")
    }
    return RegExMatch(StrLower(value), "^(en|en-us|en-gb|english)$") ? "en" : "zh-CN"
}

LocIsEnglish()
{
    return LocCurrentLanguage() = "en"
}

LocTr(text)
{
    if (text = "" || LocCurrentLanguage() != "en")
        return text
    return LocMap.Has(text) ? LocMap[text] : text
}

; 带占位符模板的本地化：模板与参数都来自本文件/TSV，非英文环境原样拼回中文。
LocTrFormat(text, args*)
{
    translated := LocTr(text)
    for i, arg in args
        translated := StrReplace(translated, "{" i "}", arg)
    return translated
}
