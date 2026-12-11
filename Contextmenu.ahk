;@Ahk2Exe-SetName         SmartZip Contextmenu
;@Ahk2Exe-SetDescription  SmartZip 右键菜单调用器
;@Ahk2Exe-SetCopyright    Copyright (c) since 2022
;@Ahk2Exe-SetCompanyName  viv
;@Ahk2Exe-SetOrigFilename Contextmenu.exe
;@Ahk2Exe-SetMainIcon     ico.ico
;@Ahk2Exe-SetFileVersion  3.5.0.0
;@Ahk2Exe-SetProductVersion 4.11.0
;@Ahk2Exe-ExeName Contextmenu.exe
#SingleInstance Ignore
#NoTrayIcon
SetWorkingDir(A_ScriptDir)

action := A_Args.Length ? A_Args[1] : "x"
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
args := action
for i in StrSplit(temp, "`n", "`r")
{
    if !i || SubStr(i, 1, 2) = "--" || !FileExist(i)
        continue
    ;结尾反斜杠（例如盘符根目录 C:）会转义后面的引号，先加倍再包引号。
    args .= ' "' RegExReplace(i, '\\+$', '$0$0') '"'
}
; 把单调时钟起点交给 SmartZip 子进程，任务日志可显示“启动与交接”耗时；
; QPC 在同一台机器本次启动内跨进程有效，旧版 SmartZip 不认识 --sz- 前缀会拒绝，
; 但发布包始终同版本复制，不会出现新旧混用。
DllCall("QueryPerformanceCounter", "Int64*", &startTicks := 0)
if startTicks
    args .= " --sz-start=" startTicks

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
