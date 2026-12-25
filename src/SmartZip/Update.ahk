; SmartZip 流程分区（Update.ahk）：由 SmartZip.ahk 的 class SmartZip 通过 #Include 组成。

    CheckForUpdates()
    {
        scriptPath := A_ScriptDir "\Update.ps1"
        if !FileExist(scriptPath)
            throw Error("未找到 Update.ps1。")
        if UpdateLockActive()
            throw Error("SmartZip 正在更新，请稍候。")

        ps := PowerShellExe()
        resultFile := A_Temp "\SmartZip_update_" DllCall("GetCurrentProcessId") ".txt"
        try FileDelete(resultFile)

        cmd := '"' ps '" -NoProfile -ExecutionPolicy Bypass -File "' scriptPath '" -Check -Repo "HeathCHEN/SmartZip" -CurrentVersion "' MainVersion '" -ResultFile "' resultFile '"'
        pid := 0
        try
        {
            Run(cmd, A_ScriptDir, "Hide", &pid)
            ProcessWaitClose(pid, 45)
            if ProcessExist(pid)
            {
                try ProcessClose(pid)
                throw Error("检查更新超时。")
            }
            if !FileExist(resultFile)
                throw Error("未收到版本检查结果。")
            text := FileRead(resultFile, "UTF-8")
        }
        finally
            try FileDelete(resultFile)

        status := "", latest := "", url := "", digest := "", message := ""
        for line in StrSplit(text, "`n", "`r")
        {
            p := InStr(line, "=")
            if !p
                continue
            key := SubStr(line, 1, p - 1), value := SubStr(line, p + 1)
            if key = "STATUS"
                status := value
            else if key = "VERSION"
                latest := value
            else if key = "URL"
                url := value
            else if key = "DIGEST"
                digest := value
            else if key = "MESSAGE"
                message := value
        }

        if status = "latest" && latest
            return {version: latest, url: "", digest: ""}
        if status != "update"
            throw Error(message ? message : "未收到有效的版本检查结果。")
        if !latest
            throw Error("发布页缺少版本号。")
        if !url
            throw Error("版本 " latest " 缺少可下载的更新包。")
        if !digest
            throw Error("发布页未提供更新包 SHA-256 校验值，已中止自动更新。请稍后重试或手动下载。")
        return {version: latest, url: url, digest: digest}
    }

    InstallUpdate(release)
    {
        if UpdateLockActive()
            throw Error("SmartZip 正在更新，请稍候。")
        scriptPath := A_ScriptDir "\Update.ps1"
        if !FileExist(scriptPath)
            throw Error("未找到 Update.ps1。")
        ps := PowerShellExe()
        upCmd := '"' ps '" -NoProfile -ExecutionPolicy Bypass -File "' scriptPath '" -Url "' release.url '" -Version "' release.version '" -Digest "' release.digest '" -InstallDir "' A_ScriptDir '" -WaitPid ' DllCall("GetCurrentProcessId")
        lockFile := UpdateLockPath()
        try FileDelete(UpdateFailedPath())
        try FileDelete(lockFile)
        try FileAppend("pid=0`nversion=" release.version "`n", lockFile, "UTF-8")
        pid := 0
        try Run(upCmd, A_ScriptDir, "", &pid)
        catch
        {
            try FileDelete(lockFile)
            throw
        }
        if pid
        {
            try FileDelete(lockFile)
            try FileAppend("pid=" pid "`nversion=" release.version "`n", lockFile, "UTF-8")
        }
        ExitApp(0)
    }

