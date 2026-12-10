StartSmartZip()
{
    global app, zip, icon

    ini.Init(A_ScriptDir "\" app ".ini")
    ini.WithWriteLock(IniCreate)
    CleanOldBackups()
    CleanupStaleTempDirs()
    RepairPasswordDatabase()

    ;目录监视：由设置页或登录启动项拉起同一个程序，进入后台后不再打开设置窗口
    if A_Args.Length && A_Args[1] = "--watch"
    {
        if !UpdateLockActive()
            WatchService.Run()
        ExitApp(0)
    }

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

    if A_Args.Length
        zip.Init(A_Args).Exec()
    else
        Setting
}
