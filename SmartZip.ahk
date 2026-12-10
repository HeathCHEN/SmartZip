;@Ahk2Exe-SetName         SmartZip
;@Ahk2Exe-SetDescription  7-zip的功能扩展
;@Ahk2Exe-SetCopyright    Copyright (c) since 2022
;@Ahk2Exe-SetCompanyName  viv
;@Ahk2Exe-SetOrigFilename SmartZip.exe
;@Ahk2Exe-SetMainIcon     ico.ico
;@Ahk2Exe-SetFileVersion 4.12.7.0
;@Ahk2Exe-SetProductVersion 4.12.7
;@Ahk2Exe-ExeName SmartZip.exe
buildVersion := 41
MainVersion := "4.12.7"
;Msgbox FormatTime(A_Now, "yyyy/M/d H:m:s")
buileTime := "2026/12/10 02:40:00"
app := "SmartZip"
#SingleInstance off
#NoTrayIcon
#Include ui\SettingsPanel.ahk
#Include ui\ArchivePreview.ahk
#Include NetworkCopy.ahk
#Include PasswordVault.ahk
#Include ProbeCache.ahk
#Include core\ArchiveVolumes.ahk
#Include app\Startup.ahk

StartSmartZip()

#Include app\SmartZipFacade.ahk
#Include config\Ini.ahk
#Include compat\Shared.ahk
#Include config\IniCreate.ahk
#Include platform\WatchService.ahk
#Include platform\ZipVersion.ahk
#Include config\IniDefaults.ahk
