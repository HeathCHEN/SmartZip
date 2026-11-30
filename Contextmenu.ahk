;@Ahk2Exe-SetName         SmartZip Contextmenu
;@Ahk2Exe-SetDescription  SmartZip 右键菜单调用器
;@Ahk2Exe-SetCopyright    Copyright (c) since 2022
;@Ahk2Exe-SetCompanyName  viv
;@Ahk2Exe-SetOrigFilename Contextmenu.exe
;@Ahk2Exe-SetMainIcon     ico.ico
;@Ahk2Exe-SetFileVersion  3.5.0.0
;@Ahk2Exe-SetProductVersion 3.5.25
;@Ahk2Exe-ExeName Contextmenu.exe
#SingleInstance Ignore
#NoTrayIcon
SetWorkingDir(A_ScriptDir)

ClipSaved := ClipboardAll()
A_Clipboard := ""
Send("^c")
ClipWait(1)
args := A_Args.Length ? A_Args[1] : "x"
temp := A_Clipboard
A_Clipboard := ClipSaved

if temp
{
    for i in StrSplit(temp, "`r`n")
        args .= ' "' i '"'
} else
{
    ToolTip("未复制到路径,请重试")
    Sleep(1500)
    ExitApp
}

if FileExist("SmartZip.ahk")
    RunWait("SmartZip.ahk " args)
else if FileExist("SmartZip.exe")
    RunWait("SmartZip.exe " args)
else
    MsgBox("主脚本不存在")