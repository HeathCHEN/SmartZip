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

;清理本程序留下的过期临时目录：只处理符合自身命名格式的目录，避免误删其它 Temp 内容。
;新格式目录名带创建进程 PID：进程已退出（中断/崩溃）立即回收；PID 仍存活（并发任务）跳过。
;旧格式 SmartZip-<tick>-<rand> 不带 PID，保守按 60 分钟未修改超时回收。
CleanupStaleTempDirs()
{
    cutoff := DateAdd(A_Now, -7, "Days")
    legacyCutoff := DateAdd(A_Now, -60, "Minutes")
    curPid := DllCall("GetCurrentProcessId", "UInt")
    base := RTrim(A_Temp, "\")
    if base
    {
        loop files base "\SmartZip-*", "D"
        {
            name := A_LoopFileName
            ownerPid := 0
            hasPid := false
            if RegExMatch(name, "^SmartZip-(\d+)-(\d+)-(\d+)$", &m)
                || RegExMatch(name, "^SmartZip-split-(\d+)-(\d+)-(\d+)$", &m)
                || RegExMatch(name, "^SmartZip-nested-[A-Za-z0-9_]+-(\d+)-(\d+)-(\d+)$", &m)
            {
                ownerPid := Integer(m[1]), hasPid := true
            }
            else if RegExMatch(name, "^SmartZip-(?:archive|extract|open|pass)-(\d+)-(\d+)$", &m)
                ownerPid := Integer(m[1]), hasPid := true
            else if !RegExMatch(name, "^SmartZip-\d+-\d+$")
                continue
            try
            {
                if hasPid
                {
                    if ownerPid = curPid || (ownerPid > 0 && ProcessExist(ownerPid))
                        continue
                    DirDelete(A_LoopFilePath, 1)
                }
                else if FileGetTime(A_LoopFilePath, "M") < legacyCutoff
                    DirDelete(A_LoopFilePath, 1)
            }
        }
    }
    ;兼容旧版本留在 C:\ 根目录的 SZ_<时间>_<pid>_<tick> 目录（超 7 天且进程不在）。
    loop files "C:\SZ_*", "D"
    {
        if !RegExMatch(A_LoopFileName, "^SZ_\d{14}_(\d+)_\d+$", &sm)
            continue
        try
        {
            if ProcessExist(Integer(sm[1]))
                continue
            if FileGetTime(A_LoopFilePath, "M") < cutoff
                DirDelete(A_LoopFilePath, 1)
        }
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

