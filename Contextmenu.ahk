;@Ahk2Exe-SetName         SmartZip Contextmenu
;@Ahk2Exe-SetDescription  SmartZip 右键菜单调用器
;@Ahk2Exe-SetCopyright    Copyright (c) since 2022
;@Ahk2Exe-SetCompanyName  viv
;@Ahk2Exe-SetOrigFilename Contextmenu.exe
;@Ahk2Exe-SetMainIcon     ico.ico
;@Ahk2Exe-SetFileVersion  3.5.0.0
;@Ahk2Exe-SetProductVersion 4.12.13
;@Ahk2Exe-ExeName Contextmenu.exe
#SingleInstance Ignore
#NoTrayIcon
SetWorkingDir(A_ScriptDir)

; 入口起点：程序收到右键启动命令之后立即取单调时钟。用户点击到本程序启动之间的
; 间隔无法准确测得，任务明细统一标注“点击到首次打点之前未计入”。
DllCall("QueryPerformanceCounter", "Int64*", &entryTicks := 0)
action := A_Args.Length ? A_Args[1] : "x"
; 外层（如未来的 MSIX 中转）可能再传一个更晚的起点；只接受不早于本程序启动的时刻，
; 更早的值（例如 MSIX 入口时间）一律不纳入计时。
forwardStart := 0
for arg in A_Args
    if RegExMatch(arg, "^--sz-start=(\d{1,19})$", &forwarded)
        forwardStart := Integer(forwarded[1])
temp := GetSelectedPaths()
if action = "preview" && A_Args.Has(2) && FileExist(A_Args[2])
{
    clicked := A_Args[2]
    if !InStr("`n" temp "`n", "`n" clicked "`n")
        temp := clicked
}
if !temp
{
    ClipSaved := ClipboardAll()
    A_Clipboard := ""
    Send("^c")
    ClipWait(1)
    temp := A_Clipboard
    A_Clipboard := ClipSaved
}
if !temp
{
    ToolTip("未获取到选中的文件,请重试")
    Sleep(1500)
    ExitApp
}
args := action, pathCount := 0
for i in StrSplit(temp, "`n", "`r")
{
    if !i || SubStr(i, 1, 2) = "--" || !FileExist(i)
        continue
    ;结尾反斜杠（例如盘符根目录 C:）会转义后面的引号，先加倍再包引号。
    args .= ' "' RegExReplace(i, '\\+$', '$0$0') '"'
    pathCount++
}
; 同一次显式多选/拖入/多路径只生成一个批次号；只有同批次任务才共用时间轴，
; 不靠进程 ID 或时间接近去猜。单个路径不需要批次。
if pathCount > 1
{
    batch := NewGuid()
    if batch
        args .= " --sz-batch=" batch
}
; 把单调时钟起点交给 SmartZip 子进程，任务日志可显示交接/启动耗时；
; QPC 在同一台机器本次启动内跨进程有效。更晚的外层起点优先，但绝不取更早的值。
startTicks := entryTicks
if forwardStart > startTicks
    startTicks := forwardStart
if startTicks
    args .= " --sz-start=" startTicks

NewGuid()
{
    guid := Buffer(16)
    if DllCall("ole32\CoCreateGuid", "Ptr", guid, "Int")
        return ""
    text := Buffer(78)
    DllCall("ole32\StringFromGUID2", "Ptr", guid, "Ptr", text, "Int", 39)
    return SubStr(StrGet(text, "UTF-16"), 2, 36)
}

GetSelectedPaths()
{
    try
    {
        active := WinExist("A")
        if !active
            return ""
        shell := ComObject("Shell.Application")
        windows := shell.Windows
        loop windows.Count
        {
            try
            {
                w := windows.Item(A_Index - 1)
                if (w.HWND != active)
                    continue
                items := w.Document.SelectedItems()
                out := ""
                loop items.Count
                    out .= (out ? "`n" : "") items.Item(A_Index - 1).Path
                if out
                    return out
            }
        }
    }
    return ""
}

if !A_IsCompiled && FileExist(A_ScriptDir "\SmartZip.ahk")
    Run('"' A_AhkPath '" "' A_ScriptDir '\SmartZip.ahk" ' args)
else if FileExist(A_ScriptDir "\SmartZip.exe")
    Run('"' A_ScriptDir '\SmartZip.exe" ' args)
else if FileExist(A_ScriptDir "\SmartZip.ahk")
    Run('"' A_ScriptDir '\SmartZip.ahk" ' args)
else
    MsgBox("主脚本不存在")
