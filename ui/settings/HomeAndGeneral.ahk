; 设置页后端分区（HomeAndGeneral.ahk）：SmartZip 设置窗口对应页面/功能的 AHK 桥接逻辑。
; 由 ui/SettingsPanel.ahk 的 class SettingsPanel 通过 #Include 组成；只调用公共核心模块。

    SetUpdateStatus(state, latest := "", detail := "")
    {
        this.updateState := state
        this.Send("update-status", state, latest, detail)
    }

    CheckForUpdates()
    {
        if this.updateState = "checking" || this.updateState = "installing" || this.updateState = "unavailable"
            return
        this.updateRelease := ""
        this.SetUpdateStatus("checking")
        try
        {
            release := this.zip.CheckForUpdates()
            this.updateRelease := release
            this.SetUpdateStatus(release.url ? "available" : "latest", release.version)
        }
        catch as err
            this.SetUpdateStatus("error", , err.Message)
    }

    InstallUpdate()
    {
        if this.updateState != "available"
            return
        release := this.updateRelease
        if this.HasOwnProp("dropPending") || (this.zip.HasProp("isRunning") && this.zip.isRunning)
        {
            this.SetUpdateStatus("available", release.version, "请在解压完成后更新")
            return
        }
        this.SetUpdateStatus("installing", release.version)
        try this.zip.InstallUpdate(release)
        catch as err
            this.SetUpdateStatus("available", release.version, "启动更新失败：" err.Message)
    }

    RollbackUpdate()
    {
        if this.zip.HasProp("isRunning") && this.zip.isRunning
        {
            this.Send("status", "请在解压完成后回滚。")
            return
        }
        backup := this.FindUpdateBackup()
        if !backup
        {
            this.Send("status", "没有可回滚的更新备份。")
            return
        }
        if MsgBox("将把程序文件恢复到更新前的备份：`n`n" backup "`n`nSmartZip 会退出，回滚完成后自动重新打开。继续吗？",
            "SmartZip - 回滚更新", "YN Icon? Default2") != "Yes"
            return
        script := A_ScriptDir "\Update.ps1"
        if !FileExist(script)
        {
            this.Send("notice", "未找到 Update.ps1，无法回滚。")
            return
        }
        ps := PowerShellExe()
        cmd := '"' ps '" -NoProfile -ExecutionPolicy Bypass -File "' script '" -Rollback -BackupDir "' backup '" -InstallDir "' A_ScriptDir '" -WaitPid ' DllCall("GetCurrentProcessId")
        try Run(cmd, A_ScriptDir, "Hide")
        catch as err
        {
            this.Send("notice", "启动回滚失败：" err.Message)
            return
        }
        ExitApp(0)
    }

    FindUpdateBackup()
    {
        latest := ""
        latestTime := ""
        loop files A_ScriptDir "\backup_update_*", "D"
        {
            if !FileExist(A_LoopFileFullPath "\SmartZip.exe.old")
                continue
            time := FileGetTime(A_LoopFileFullPath, "M")
            if !latest || time > latestTime
            {
                latest := A_LoopFileFullPath
                latestTime := time
            }
        }
        return latest
    }

    IsMenuDefaultLabel(index, value)
    {
        if (value = "" || value = this.menuDefaults[index] || value = this.menuDefaultsEn[index])
            return true
        ; 旧版本写入 ini 的历史默认菜单名也按当前语言显示。
        legacy := Map(
            1, ["用7-Zip打开"],
            3, ["压缩"],
            4, ["手动指定代码页解压"],
            5, ["打开SmartZip控制面板"]
        )
        if legacy.Has(index)
            for item in legacy[index]
                if value = item
                    return true
        return false
    }

    LocalizedMenuLabel(index, value)
    {
        if this.IsMenuDefaultLabel(index, value)
            return LocIsEnglish() ? this.menuDefaultsEn[index] : this.menuDefaults[index]
        return value
    }

    SendMenuLabels()
    {
        message := ["menu-labels"]
        for index, key in this.menuKeys
            message.Push(this.LocalizedMenuLabel(index, ini.%key%))
        this.Send(message*)
    }

    Save(args)
    {
        offset := 4
        changes := Map()
        loop Integer(args[3])
        {
            key := args[offset++]
            if !this.fields.Has(key)
                throw Error("未知设置项：" key)
            changes[key] := args[offset++]
        }
        sections := Map()
        while offset <= args.Length
        {
            key := args[offset++]
            if !this.sections.Has(key) || sections.Has(key)
                throw Error("未知设置列表：" key)
            sections[key] := values := []
            loop Integer(args[offset++])
                values.Push(args[offset++])
        }
        passFilesMerged := false
        if sections.Has("passFiles")
        {
            oldFiles := PassFileList()
            oldKeys := Map()
            for file in oldFiles
            {
                k := StrLower(TrimPathText(file))
                if k
                    oldKeys[k] := true
            }
            sections["passFiles"] := values := this.CleanPassFileValues(sections["passFiles"])
            newPrimary := values.Length ? TrimPathText(values[1]) : ""
            if !(newPrimary = TrimPathText(ini.Read("vaultPath", "", "set")))
            {
                ini.WithWriteLock(() => SetVaultLocation(newPrimary, this.passwordGrant))
                this.passwordGrant := 0
            }
            if TrimPathText(ini.Read("passDictFile", "", "set")) != ""
                ini.setWrite("passDictFile", "")
            ; 新增的额外密码文件：把其中的密码合并到当前密码库，刷新底部密码列表。
            if values.Length > 1
            {
                try
                {
                    info := ReadPasswordSection(ini.path, this.passwordGrant)
                    seen := Map()
                    for value in info.values
                        seen[value] := true
                    mergedAny := false
                    for i, raw in values
                    {
                        if i = 1
                            continue
                        path := TrimPathText(raw)
                        key := StrLower(path)
                        if !key || oldKeys.Has(key) || key = StrLower(newPrimary)
                            continue
                        if !FileExist(path)
                            continue
                        try fileInfo := ReadPasswordFile(path)
                        catch
                            continue
                        for j, value in fileInfo.values
                        {
                            if info.values.Length >= 2000
                                break
                            if !PasswordIsSane(value) || seen.Has(value)
                                continue
                            info.values.Push(value)
                            info.counts.Push(j <= fileInfo.counts.Length ? fileInfo.counts[j] : 0)
                            seen[value] := true
                            mergedAny := true
                        }
                    }
                    if mergedAny
                    {
                        try
                        {
                            ini.WithWriteLock(() => WritePasswordLibrary(ini.path, info, this.passwordGrant))
                            PasswordVault.InvalidateSnapshot()
                            passFilesMerged := true
                        }
                        catch
                            passFilesMerged := false
                    }
                }
            }
        }
        ; 路径设置保存前统一去掉首尾空白（含全角空格/NBSP），与设置窗口的规范化一致。
        for key in ["targetDir", "zipDir", "copyToDir", "bsdtarExe", "winrarDir", "mojibakeExe", "watchDir", "icon", "passDictFile"]
            if changes.Has(key)
                changes[key] := TrimPathText(changes[key])
        vaultLocationChanged := false
        if changes.Has("vaultPath")
        {
            changes["vaultPath"] := TrimPathText(changes["vaultPath"])
            if !(changes["vaultPath"] = TrimPathText(ini.vaultPath))
            {
                ini.WithWriteLock(() => SetVaultLocation(changes["vaultPath"], this.passwordGrant))
                this.passwordGrant := 0
                vaultLocationChanged := true
            }
            changes.Delete("vaultPath")
        }
        for key, value in changes
            if !(ini.%key% == value)
                ini.setWrite(key, value)
        for section, values in sections
            this.SaveRuleSection(section, values)
        ; 多目录保存后清掉旧版单目录键，避免旧键在后续读取时被回退使用。
        if sections.Has("watchDirs")
            ini.Write("", "watchDir", "set")

        watchChanged := false
        for key in ["watchEnabled", "watchAuto", "watchSilent", "watchRecursive", "watchInterval", "watchStable"]
            if changes.Has(key)
                watchChanged := true
        if sections.Has("watchDirs")
            watchChanged := true
        if watchChanged
            this.ApplyWatchSettings()

        if changes.Has("previewCacheMaxMB") || changes.Has("previewCacheMaxDays") || changes.Has("previewCacheMaxFiles")
            PreviewCacheTrim()
        if changes.Has("logMax")
        {
            this.zip.logMax := this.ReadLogLimit()
            this.RenderLog()
        }
        if changes.Has("language")
        {
            ; 切换语言后让下载监视后台进程按新语言重建托盘菜单/通知，并立即刷新设置页状态。
            try this.RestartWatcher()
            catch as err
                this.Send("status", "监视设置已保存，但后台进程操作失败：" err.Message)
            this.Send("watch-status", WatchStatusText())
            this.SendMenuLabels()
        }
        for key in this.menuKeys
        {
            if changes.Has(key)
            {
                this.SendMenuLabels()
                break
            }
        }
        this.Send("saved", args[2])
        if vaultLocationChanged || passFilesMerged
            this.SendPasswordList(true)
    }

    TransferConfiguration(path, importing)
    {
        SplitPath(path, , , &ext)
        if ext != "ini"
            throw Error("请选择 .ini 配置文件。")
        if path = ini.path
            throw Error("请选择程序当前使用的 SmartZip.ini 以外的文件。")
        if importing && (this.HasOwnProp("dropPending") || (this.zip.HasProp("isRunning") && this.zip.isRunning))
            throw Error("请等当前任务结束后再导入配置。")

        source := importing ? path : ini.path
        destination := importing ? ini.path : path
        pid := DllCall("GetCurrentProcessId", "UInt")
        staged := destination ".tmp." pid
        try
        {
            FileCopy(source, staged, 1)
            if !importing && PasswordVault.IsExternal()
            {
                ; 外部密码库不在 SmartZip.ini 里，导出配置时把它合并进备份文件，
                ; 并清空 vaultPath，使备份可以单独恢复。
                externalPath := PasswordVault.ExternalPath()
                if !FileExist(externalPath)
                    throw Error("密码库文件不存在，无法导出配置：" externalPath)
                info := ReadPasswordSection(ini.path, this.passwordGrant)
                WritePasswordLibrary(staged, info, this.passwordGrant, "", true)
                IniText.Write("", staged, "set", "vaultPath")
            }
            if importing
            {
                ; 旧代码用不带默认值的 IniRead 判断“不是配置备份”，IniText 读不到只返回空串，
                ; 这里改成显式判断键是否存在。
                if !IniText.Has(staged, "set", "zipDir")
                    throw Error("这个文件缺少 SmartZip 的配置项。请选择 SmartZip.ini 或导出的配置备份。")
                PasswordVault.Parse(ReadTextFileAuto(staged))
                this.ConfirmImportedToolPaths(staged)

                backupName := "SmartZip-导入前-" FormatTime(, "yyyyMMdd-HHmmss") "-" pid ".ini"
                FileCopy(ini.path, A_ScriptDir "\" backupName)
            }
            FileMove(staged, destination, 1)
        }
        finally
            if FileExist(staged)
                try FileDelete(staged)

        if importing
        {
            this.restartAfterClose := true
            this.Send("config-imported", backupName)
        }
        else
            this.Send("status", "配置已导出")
    }

    ;配置导入可能来自别人，工具路径会决定后续执行哪个 exe，必须让用户确认。
    ConfirmImportedToolPaths(path)
    {
        keys := ["zipDir", "bsdtarExe", "winrarDir", "mojibakeExe"]
        changed := []
        for key in keys
        {
            imported := ""
            try imported := IniText.Read(path, "set", key)
            current := ini.Read(key, "", "set")
            if imported != "" && imported != current
                changed.Push(key "=" imported)
        }
        if changed.Length
        {
            msg := "导入的配置包含程序路径，继续后 SmartZip 可能执行这些位置的文件：`n`n"
            for item in changed
                msg .= "  " item "`n"
            msg .= "`n选择“否”将保留当前程序路径，只导入其余设置。"
            if MsgBox(msg, "SmartZip - 导入配置", "Icon! YN Default2") = "No"
                for key in keys
                    try IniText.Write(ini.Read(key, "", "set"), path, "set", key)
        }

        ;会移动/删除文件或自动处理下载的设置也要单独确认，避免导入恶意配置后误删数据。
        dangerKeys := ["delSource", "delWhenHasPass", "delAfterCopy", "copyTo", "watchEnabled", "watchAuto"]
        danger := []
        for key in dangerKeys
        {
            imported := ""
            try imported := IniText.Read(path, "set", key)
            current := ini.Read(key, "", "set")
            if imported != "" && imported != current && imported != "0"
                danger.Push(key "=" imported)
        }
        for key in ["watchDir", "copyToDir"]
        {
            imported := ""
            try imported := IniText.Read(path, "set", key)
            current := ini.Read(key, "", "set")
            if imported != "" && imported != current
                danger.Push(key "=" imported)
        }
        importedWatchDirs := this.ReadIniSectionValues(path, "watchDirs")
        currentWatchDirs := this.ReadIniSectionValues(ini.path, "watchDirs")
        watchDirsChanged := !this.SameStringList(importedWatchDirs, currentWatchDirs)
        if watchDirsChanged
            danger.Push("watchDirs=" this.JoinText(importedWatchDirs, "；"))
        if danger.Length
        {
            msg := "导入的配置还会改变以下会移动/删除文件或自动处理的设置：`n`n"
            for item in danger
                msg .= "  " item "`n"
            msg .= "`n选择“否”将保留当前值，只导入其余设置。"
            if MsgBox(msg, "SmartZip - 导入配置", "Icon! YN Default2") = "No"
            {
                for key in dangerKeys
                    try IniText.Write(ini.Read(key, "", "set"), path, "set", key)
                for key in ["watchDir", "copyToDir"]
                    try IniText.Write(ini.Read(key, "", "set"), path, "set", key)
                if watchDirsChanged
                    this.WriteIniSectionValues(path, "watchDirs", currentWatchDirs)
            }
        }
    }

    ResetAllSettings()
    {
        if this.HasOwnProp("dropPending") || (this.zip.HasProp("isRunning") && this.zip.isRunning)
            throw Error("请等当前任务结束后再重置设置。")
        oldPath := ini.path
        pid := DllCall("GetCurrentProcessId", "UInt")
        backupName := "SmartZip-重置前-" FormatTime(, "yyyyMMdd-HHmmss") "-" pid ".ini"
        try FileCopy(oldPath, A_ScriptDir "\" backupName, 1)
        catch
            throw Error("无法备份当前配置，未执行重置。")
        oldText := ReadTextFileAuto(oldPath)
        keepKeys := ["vaultPath", "passDictFile", "passProbeEnabled", "passProbe",
            "passProbeThreads", "dynamicPassSort", "autoAddPass", "autoRemovePass", "addDir2Pass"]
        keepSections := ["password", "passwordSort", "passwordCategories", "passwordCategory",
            "passwordMeta", "passwordVault", "passFiles"]
        savedKeys := Map()
        for key in keepKeys
            if IniText.Has(oldPath, "set", key)
                savedKeys[key] := IniText.Read(oldPath, "set", key)
        savedSections := Map()
        for section in keepSections
        {
            block := this.ResetSectionText(oldText, section)
            if block != ""
                savedSections[section] := block
        }
        lastPass := ""
        if IniText.Has(oldPath, "temp", "lastPass")
            lastPass := IniText.Read(oldPath, "temp", "lastPass")
        tempPath := A_Temp "\SmartZip-reset-" pid "-" A_TickCount ".ini"
        if FileExist(tempPath)
            try FileDelete(tempPath)
        try
        {
            ini.Init(tempPath)
            try IniCreate()
            finally ini.Init(oldPath)
            for key, value in savedKeys
                IniText.Write(value, tempPath, "set", key)
            if lastPass != ""
                IniText.Write(lastPass, tempPath, "temp", "lastPass")
            freshText := ReadTextFileAuto(tempPath)
            for section in keepSections
            {
                if !savedSections.Has(section)
                    continue
                freshText := this.ResetRemoveSection(freshText, section)
                freshText := RTrim(freshText, "`r`n") "`r`n`r`n" savedSections[section] "`r`n"
            }
            lines := StrSplit(freshText, "`n", "`r")
            if lines.Length && lines[lines.Length] = ""
                lines.Pop()
            IniText.Save(tempPath, lines)
            ini.WithWriteLock(() => FileMove(tempPath, oldPath, 1))
            IniText.Invalidate(oldPath)
        }
        finally
        {
            ini.Init(oldPath)
            if FileExist(tempPath)
                try FileDelete(tempPath)
        }
        this.passwordGrant := 0
        this.ApplyWatchSettings()
        this.restartAfterClose := true
        this.Send("settings-reset", backupName)
    }

    ResetSectionText(text, name)
    {
        out := "", active := false
        for line in StrSplit(text, "`n", "`r")
        {
            if RegExMatch(line, "^\s*\[(.*?)\]\s*$", &m)
            {
                active := StrLower(Trim(m[1])) = StrLower(name)
                if active
                    out .= (out != "" ? "`r`n" : "") "[" Trim(m[1]) "]"
                continue
            }
            if active
                out .= "`r`n" line
        }
        return out
    }

    ResetRemoveSection(text, name)
    {
        lines := [], skipping := false
        for line in StrSplit(text, "`n", "`r")
        {
            if RegExMatch(line, "^\s*\[(.*?)\]\s*$", &m)
                skipping := StrLower(Trim(m[1])) = StrLower(name)
            if !skipping
                lines.Push(line)
        }
        out := ""
        for index, line in lines
            out .= (index > 1 ? "`r`n" : "") line
        return out
    }

    SaveRuleSection(section, values)
    {
        if section = "watchDirs"
            values := this.CleanWatchDirValues(values)
        else if section = "passFiles"
            values := this.CleanPassFileValues(values)
        loop
        {
            index := values.Length + A_Index
            if !ini.Read(index, , section)
                break
            ini.Delete(section, index)
        }
        for index, value in values
            if !(ini.Read(index, "", section) == value)
                ini.Write(value, index, section)
        ; An explicitly cleared list is different from a missing section in an older INI.
        if !values.Length
            ini.Write("", 1, section)
    }

    CleanPassFileValues(values)
    {
        out := [], seen := Map()
        for raw in values
        {
            value := TrimPathText(raw)
            if value = ""
                continue
            key := StrLower(value)
            if seen.Has(key)
                continue
            seen[key] := true
            out.Push(value)
        }
        return out
    }

    CleanWatchDirValues(values)
    {
        out := [], seen := Map()
        for raw in values
        {
            value := TrimPathText(raw)
            if value = ""
                continue
            key := StrLower(RTrim(value, "\/"))
            if seen.Has(key)
                continue
            seen[key] := true
            out.Push(value)
        }
        return out
    }

    ReadIniSectionValues(path, section)
    {
        values := []
        loop
        {
            index := A_Index
            if !IniText.Has(path, section, index)
                break
            value := TrimPathText(IniText.Read(path, section, index, ""))
            if value != ""
                values.Push(value)
        }
        return values
    }

    WriteIniSectionValues(path, section, values)
    {
        loop
        {
            if !IniText.Has(path, section, A_Index)
                break
            IniText.Delete(path, section, A_Index)
        }
        if !values.Length
            IniText.Write("", path, section, 1)
        else
            for index, value in values
                IniText.Write(value, path, section, index)
    }

    SameStringList(a, b)
    {
        if a.Length != b.Length
            return false
        for index, value in a
            if !(value == b[index])
                return false
        return true
    }

    ReadLogLimit()
    {
        value := ini.logMax
        return IsInteger(value) ? Max(1, Integer(value)) : 100
    }

