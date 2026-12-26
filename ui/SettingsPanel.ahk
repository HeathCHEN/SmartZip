; SmartZip 设置窗口 AHK 桥接入口。
; 连接层在 ui/settings/Connection.ahk；页面后端按设置页/职责拆到 ui/settings/*.ahk。
#Include settings\Connection.ahk

class SettingsPanel extends SmartZipWindowConnection
{
    generation := 0
    logRows := Map()
    importRows := []
    importFile := ""
    passwordGrant := 0
    ready := false
    restartAfterClose := false
    updateState := "idle"
    updateRelease := ""
    sections := Map("ext", 1, "extExp", 1, "extForOpen", 1, "renameExt", 1,
        "renameName", 1, "renameExp", 1, "excludeExt", 1, "excludeName", 1, "deleteExp", 1, "compressExclude", 1,
        "watchDirs", 1, "passFiles", 1)
    menuKeys := ["openZipName", "unZipName", "addZipName", "unZipCPName", "panelName", "previewName", "checkZipName", "unZipToName", "unZipHereName"]
    menuCommands := ["o", "x", "a", "xc", "", "preview", "t", "xto", "xhere"]
    menuVerbs := ["OpenZip", "UnZip", "AddZip", "UnZipCP", "Panel", "Preview", "CheckZip", "UnZipTo", "UnZipHere"]
    menuDefaults := ["用 7-Zip 打开", "智能解压", "创建压缩包", "指定文件名编码解压", "打开 SmartZip 设置", "解压前预览", "检查压缩包", "解压到…", "解压到当前位置"]
    menuDefaultsEn := ["Open with 7-Zip", "Smart Extract", "Create archive", "Extract with filename code page", "Open SmartZip Settings", "Preview before extraction", "Check archive", "Extract to…", "Extract here"]
    ; 旧版平铺菜单项，应用新子菜单时清掉，避免同一功能出现两份
    legacyMenuRegistry := ["AllFilesystemObjects\shell\OpenZip", "*\shell\UnZip", "AllFilesystemObjects\shell\AddZip", "*\shell\unZipCP", "AllFilesystemObjects\shell\SmartZipPanel", "*\shell\SmartZipPreview", "*\shell\CheckZip", "*\shell\SmartZipUnZipTo", "*\shell\SmartZipUnZipHere", "AllFilesystemObjects\shell\SmartZip", "SystemFileAssociations\.zip\shell\SmartZip"]
    ; 把资源管理器切回经典右键菜单（Windows 11）用的 CLSID；新版系统需要第二个
    classicMenuClsid := ["{86ca1aa0-34aa-4e8b-a509-50c905bae2a2}", "{51668040-5e31-4023-bbe3-149163bd80f1}"]
    ; SmartZip.Shell 的包内 COM 类；包名可能随版本变化，用 CLSID 判断更稳
    shellPackageClsid := "{3F6B8BCA-6016-4335-B782-95770A6EB705}"


    ; ---- 按设置页/职责分区的后端方法（#Include 在 class SettingsPanel 内展开）----
    #Include settings\CoreShell.ahk
    #Include settings\HomeAndGeneral.ahk
    #Include settings\PasswordLibrary.ahk
    #Include settings\Watch.ahk
    #Include settings\ShellMenu.ahk
    #Include settings\TasksAndTools.ahk
}
