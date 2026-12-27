;@Ahk2Exe-SetName         SmartZip
;@Ahk2Exe-SetDescription  7-zip的功能扩展
;@Ahk2Exe-SetCopyright    Copyright (c) since 2022
;@Ahk2Exe-SetCompanyName  viv
;@Ahk2Exe-SetOrigFilename SmartZip.exe
;@Ahk2Exe-SetMainIcon     ico.ico
;@Ahk2Exe-SetFileVersion 4.15.56.0
;@Ahk2Exe-SetProductVersion 4.15.56
;@Ahk2Exe-ExeName SmartZip.exe
buildVersion := 171
MainVersion := "4.15.56"
;Msgbox FormatTime(A_Now, "yyyy/M/d H:m:s")
buileTime := "2026/12/27 20:50:00"
app := "SmartZip"
#SingleInstance off
#NoTrayIcon

; ---- 共享核心模块（按职责拆分；不反向依赖具体 tab/窗口）----
#Include modules\Util.ahk
#Include modules\SettingsDeepLink.ahk
#Include modules\Pipeline.ahk
#Include modules\FlowTrace.ahk
#Include modules\PreviewPipeline.ahk
#Include modules\WatchPipeline.ahk
#Include modules\WatchFlow.ahk
#Include modules\ArchiveSupport.ahk
#Include modules\AppMaintenance.ahk
#Include modules\IniStore.ahk
#Include modules\FileIo.ahk
#Include PasswordVault.ahk
#Include modules\PasswordLibrary.ahk
#Include ProbeCache.ahk
#Include EmbeddedArchive.ahk
#Include ArchiveDetect.ahk
#Include NetworkCopy.ahk
#Include modules\PreviewCache.ahk
#Include modules\ZipProbe.ahk
#Include modules\PreviewProbePolicy.ahk
#Include modules\TaskLog.ahk
#Include modules\Notify.ahk
#Include modules\WatchState.ahk
#Include modules\WatchVolumes.ahk
#Include modules\WatchNotifyHost.ahk
#Include modules\WatchService.ahk
#Include modules\Cli.ahk
; ---- 共享 UI 组件与页面入口（依赖公共模块）----
#Include ui\PopupStyle.ahk
#Include ui\Localization.ahk
#Include ui\LocalizationStrings.ahk
#Include ui\SettingsPanel.ahk
#Include ui\ArchivePreview.ahk

; 下载监视通知宿主：隐藏进程只负责显示系统通知并处理点击，watcher 退出后仍可点击通知打开任务列表。
; 必须在读取/迁移 ini 之前启动，避免宿主进程触碰配置或预览缓存。
if A_Args.Length >= 2 && A_Args[1] = "--watch-notify"
{
    WatchNotificationHost(A_Args[2])
    ExitApp(0)
}

; 外部密码库可能在 UNC/映射网络盘上。父进程没法给 FileRead 加超时，这里提供一个
; 只读探测子进程：父进程限时等待，超时就结束子进程，避免界面卡在 SMB 超时。
; 子进程只把“可读/不存在/为空/读取失败”写到临时状态文件，不传回任何密码内容。
if A_Args.Length && A_Args[1] = "--sz-vault-probe"
{
    probePath := "", probeOut := ""
    for arg in A_Args
    {
        if SubStr(arg, 1, 16) = "--sz-vault-path="
            probePath := SubStr(arg, 17)
        else if SubStr(arg, 1, 21) = "--sz-vault-probe-out="
            probeOut := SubStr(arg, 22)
    }
    probeStatus := "unreadable"
    try
    {
        if !probePath || !FileExist(probePath)
            probeStatus := "missing"
        else
        {
            probeText := ReadTextFileAuto(probePath)
            if Trim(probeText, " `t`r`n") != ""
                probeStatus := "ok"
            else if probeText != "" || FileGetSize(probePath) = 0
                probeStatus := "empty"
            else
                probeStatus := "unreadable"
        }
    }
    if probeOut
        try FileAppend(probeStatus, probeOut, "UTF-8")
    ExitApp(probeStatus = "ok" ? 0 : 1)
}

ini.Init(A_ScriptDir "\" app ".ini")
ini.WithWriteLock(IniCreate)
CleanOldBackups()
CleanupStaleTempDirs()
; 启动时即清理上次异常退出遗留的预览缓存临时写入文件（含 PID 复用留下的本进程名临时文件）。
PreviewCacheCleanupTemp(true)
RepairPasswordDatabase()

;目录监视：由设置页或登录启动项拉起同一个程序，进入后台后不再打开设置窗口
if A_Args.Length && A_Args[1] = "--watch"
{
    if !UpdateLockActive()
        WatchService.Run()
    ExitApp(0)
}

;环境/版本信息：纯无头输出 JSON，不构造界面对象，不读取/输出密码库或敏感配置值。
if A_Args.Length && A_Args[1] = "info"
    ExitApp(CliInfo(A_Args))

zip := SmartZip(RelativePath(ini.zipDir))

;https://www.iconfont.cn/collections/detail?spm=a313x.7781069.0.da5a778a4&cid=24599
icon := FileExist(icon := RelativePath(ini.icon)) ? icon : ""

if icon
    TraySetIcon(icon)

if UpdateLockActive()
{
    MsgBox("SmartZip 正在更新，请稍候。`n`n更新完成后会自动打开新版本。", app " - 正在更新", "Iconi")
    ExitApp
}

deepLinkPage := SettingsDeepLinkPage(A_Args)
if deepLinkPage != ""
    Setting(deepLinkPage)
else if A_Args.Length
    zip.Init(A_Args).Exec()
else
    Setting

class SmartZip
{
    currentLog := ""
    logMax := 100
    logStamp := ""
    liveOwners := Map()
    pausedTasks := Map()
    vaultProtected := false
    vaultCredential := 0
    vaultLockedIssue := false
    cmdExitCode := -1
    checkGui := ""
    checkResults := []
    checkCancelled := false
    testOutput := ""
    prepGui := ""
    prepText := ""
    extractSucceeded := false
    emptyExtraction := false


    ; ---- 实例方法与流程编排按入口/页面职责分区（#Include 在 class SmartZip 内展开）----
    #Include src\SmartZip\EntryAndCli.ahk
    #Include src\SmartZip\Common.ahk
    #Include src\SmartZip\SettingsRuntime.ahk
    #Include src\SmartZip\PasswordRuntime.ahk
    #Include src\SmartZip\FallbackEngines.ahk
    #Include src\SmartZip\Extraction.ahk
#Include src\SmartZip\ExtractionPipeline.ahk
#Include src\SmartZip\FlowTrace.ahk
    #Include src\SmartZip\WatchLayers.ahk
    #Include src\SmartZip\ArchiveCheck.ahk
    #Include src\SmartZip\Mojibake.ahk
    #Include src\SmartZip\Copy.ahk
    #Include src\SmartZip\CompressOpen.ahk
    #Include src\SmartZip\ProgressRun.ahk
    #Include src\SmartZip\Update.ahk
    #Include src\SmartZip\Tasks.ahk
    #Include src\SmartZip\NotifyWrappers.ahk
}
