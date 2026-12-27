; SmartZip 公共核心：路径/文本/编码识别/JSON/命令行与互斥量等纯工具。
; 不依赖窗口、tab 或设置页；CLI、监视、设置与解压流程共用。

; 命名互斥量 + Critical 区段的统一包装（配置读写锁、任务日志锁共用）。
WithNamedMutex(mutexName, timeoutMs, timeoutMessage, action)
{
    mutex := DllCall("CreateMutexW", "Ptr", 0, "Int", false, "Str", mutexName, "Ptr")
    if !mutex
        throw OSError()
    wasCritical := A_IsCritical
    Critical("On")
    acquired := false
    try
    {
        state := DllCall("WaitForSingleObject", "Ptr", mutex, "UInt", timeoutMs, "UInt")
        acquired := state = 0 || state = 0x80
        if !acquired
            throw Error(timeoutMessage)
        return action.Call()
    }
    finally
    {
        if acquired
            DllCall("ReleaseMutex", "Ptr", mutex)
        DllCall("CloseHandle", "Ptr", mutex)
        Critical(wasCritical)
    }
}

; 全局解压互斥锁：主动智能解压与下载监视自动解压共用，保证同一时间只有一个任务在解压。
ExtractionLockName()
{
    return "Local\SmartZip.Extract"
}

; 非阻塞获取；成功返回互斥量句柄（需要 ReleaseExtractionLock 释放），被占用返回 0。
TryAcquireExtractionLock()
{
    mutex := DllCall("CreateMutexW", "Ptr", 0, "Int", false, "Str", ExtractionLockName(), "Ptr")
    if !mutex
        return 0
    state := DllCall("WaitForSingleObject", "Ptr", mutex, "UInt", 0, "UInt")
    if state = 0 || state = 0x80
        return mutex
    DllCall("CloseHandle", "Ptr", mutex)
    return 0
}

; 阻塞获取（timeoutMs 默认无限等待）；成功返回句柄，失败返回 0。
AcquireExtractionLock(timeoutMs := 0xFFFFFFFF)
{
    mutex := DllCall("CreateMutexW", "Ptr", 0, "Int", false, "Str", ExtractionLockName(), "Ptr")
    if !mutex
        return 0
    state := DllCall("WaitForSingleObject", "Ptr", mutex, "UInt", timeoutMs, "UInt")
    if state = 0 || state = 0x80
        return mutex
    DllCall("CloseHandle", "Ptr", mutex)
    return 0
}

ReleaseExtractionLock(mutex)
{
    if mutex
    {
        try DllCall("ReleaseMutex", "Ptr", mutex)
        DllCall("CloseHandle", "Ptr", mutex)
    }
}

; 路径前后空白按与设置窗口一致的规则去掉：除了 ASCII 空格/制表符，也包括
; 中文输入法或网页复制常见的全角空格、NBSP 和零宽空白。
PathWhitespaceChars()
{
    return " `t`r`n" Chr(0x85) Chr(0xA0) Chr(0x1680)
        . Chr(0x2000) Chr(0x2001) Chr(0x2002) Chr(0x2003) Chr(0x2004)
        . Chr(0x2005) Chr(0x2006) Chr(0x2007) Chr(0x2008) Chr(0x2009)
        . Chr(0x200A) Chr(0x200B) Chr(0x2028) Chr(0x2029) Chr(0x202F)
        . Chr(0x205F) Chr(0x3000) Chr(0xFEFF)
}

TrimPathText(str)
{
    return Trim(str, PathWhitespaceChars())
}

; 统一路径解析规则（与设置窗口 SettingsPathCheck 一致）：展开 %SmartZipDir% 和环境变量后，
; 相对路径一律按程序所在目录（A_ScriptDir）解析，而不是按当前工作目录/压缩包所在目录解析。
RelativePath(str)
{
    str := TrimPathText(str)
    if !str
        return ""
    str := ExpandEnvVariables(StrReplace(str, "%SmartZipDir%", A_ScriptDir))
    if !str
        return ""
    if SubStr(str, 1, 2) = "\\" || SubStr(str, 1, 2) = "//"
        return str
    if !(RegExMatch(str, "^[a-zA-Z]:") || SubStr(str, 1, 1) = "\" || SubStr(str, 1, 1) = "/")
        str := RTrim(A_ScriptDir, "\") "\" str
    return GetFullPathText(str)
}

GetFullPathText(path)
{
    size := 32768
    buf := Buffer(size * 2, 0)
    len := DllCall("GetFullPathNameW", "WStr", path, "UInt", size, "Ptr", buf, "Ptr", 0, "UInt")
    if !len || len >= size
        return path
    return StrGet(buf, len, "UTF-16")
}

; Windows 命令行参数转义：加引号，并转义参数内部的引号和结尾反斜杠。
QuoteArg(value)
{
    return '"' RegExReplace(RegExReplace(value, '(\\*)"', '$1$1\"'), '\\+$', '$0$0') '"'
}

; 当前程序自身的可执行命令前缀（编译版直接启动 exe；源码运行经 AutoHotkey 解释器）。
SelfExecutableCommand()
{
    return A_IsCompiled ? '"' A_ScriptFullPath '"' : '"' A_AhkPath '" "' A_ScriptFullPath '"'
}

PowerShellExe()
{
    ps := A_WinDir "\System32\WindowsPowerShell\v1.0\powershell.exe"
    if !FileExist(ps)
        ps := "powershell.exe"
    return ps
}

;日志脱敏：命令行日志和“匹配: 密码”不能把明文密码写进文件。
RedactSecrets(text)
{
    text := RegExReplace(text, 'i)(?:^|\h)-p(?:"[^"\r\n]*"|[^\s"]*)', " -p***")
    text := RegExReplace(text, 'i)--password=(?:"[^"\r\n]*"|[^\s"]*)', "--password=***")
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

; 测试专用删除模式：测试脚本设置 SMARTZIP_TEST_PERMANENT_DELETE=1 时，
; 删源/回收类操作改为永久删除，避免把合成夹具丢进主人真实回收站；正常运行不设置该变量。
TestPermanentDeleteMode()
{
    return EnvGet("SMARTZIP_TEST_PERMANENT_DELETE") = "1"
}

; 按 time 字段倒序（修改时间新的在前）的插入排序；输入数组原地排序并返回。
SortByTimeDesc(arr)
{
    loop arr.Length - 1
    {
        i := A_Index
        while (i >= 1 && StrCompare(arr[i].time, arr[i + 1].time) < 0)
        {
            tmp := arr[i], arr[i] := arr[i + 1], arr[i + 1] := tmp
            i--
        }
    }
    return arr
}

CacheEncode(value) => StrReplace(StrReplace(StrReplace(StrReplace(value, "%", "%25"), "`t", "%09"), "`r", "%0D"), "`n", "%0A")

CacheDecode(value) => StrReplace(StrReplace(StrReplace(StrReplace(value, "%0A", "`n"), "%0D", "`r"), "%09", "`t"), "%25", "%")

JsonEscape(value)
{
    if value = ""
        return '""'
    escaped := StrReplace(StrReplace(value, '\', '\\'), '"', '\"')
    text := '"'
    for char in StrSplit(escaped)
        text .= Ord(char) < 32 ? Format("\u{:04X}", Ord(char)) : char
    return text '"'
}

