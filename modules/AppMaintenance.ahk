; 启动期维护与更新锁：旧备份/临时目录清理、更新锁判断。
; 供主入口与设置页（关于/更新）共用。

CleanOldBackups()
{
    for prefix in ["backup_update_", "backup_before_"]
    {
        pattern := prefix = "backup_update_" ? "^backup_update_\d{8}_\d{6}$"
            : "^backup_before_[0-9A-Za-z._-]+_\d{8}_\d{6}$"
        arr := []
        loop files A_ScriptDir "\\" prefix "*", "D"
        {
            if !RegExMatch(A_LoopFileName, "i)" pattern)
                continue
            try time := FileGetTime(A_LoopFilePath, "M")
            catch
                continue
            arr.Push({ path: A_LoopFilePath, time: time })
        }
        if (arr.Length <= 3)
            continue
        SortByTimeDesc(arr)
        for i, item in arr
            if (i > 3)
                try DirDelete(item.path, 1)
    }
}

;清理本程序留下的过期临时目录；只处理符合自身命名格式且足够旧的目录，避免误删用户文件。
CleanupStaleTempDirs()
{
    cutoff := DateAdd(A_Now, -7, "Days")
    base := RTrim(A_Temp, "\")
    if base
    {
        loop files base "\SmartZip-*", "D"
        {
            if !RegExMatch(A_LoopFileName, "^SmartZip-\d+-\d+$")
                continue
            try
                if FileGetTime(A_LoopFilePath, "M") < cutoff
                    DirDelete(A_LoopFilePath, 1)
        }
    }
    ;兼容旧版本留在 C:\ 根目录的 SZ_<时间>_<pid>_<tick> 目录。
    loop files "C:\SZ_*", "D"
    {
        if !RegExMatch(A_LoopFileName, "^SZ_\d{14}_\d+_\d+$")
            continue
        try
            if FileGetTime(A_LoopFilePath, "M") < cutoff
                DirDelete(A_LoopFilePath, 1)
    }
}

UpdateLockPath() => A_ScriptDir "\\.smartzip_updating"

UpdateFailedPath() => A_ScriptDir "\\.smartzip_update_failed"

UpdateLockActive()
{
    path := UpdateLockPath()
    if !FileExist(path)
        return false
    text := ""
    try text := FileRead(path, "UTF-8")
    pid := 0
    if RegExMatch(text, "pid=(\d+)", &m)
        pid := Integer(m[1])
    if pid {
        if ProcessExist(pid)
            return true
        try FileDelete(path)
        return false
    }
    try
    {
        if DateDiff(A_Now, FileGetTime(path, "M"), "Seconds") > 120
        {
            FileDelete(path)
            return false
        }
    }
    return true
}

