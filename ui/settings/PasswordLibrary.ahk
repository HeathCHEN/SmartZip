; 设置页后端分区（PasswordLibrary.ahk）：SmartZip 设置窗口对应页面/功能的 AHK 桥接逻辑。
; 由 ui/SettingsPanel.ahk 的 class SettingsPanel 通过 #Include 组成；只调用公共核心模块。

    SendPasswordList(changed := false, force := false)
    {
        ; 外部密码库可能在网络盘上：统一走带超时探测的缓存快照，不在设置页同步全量读取。
        snapshot := PasswordVault.SourceSnapshot(force)
        sourceText := snapshot.text
        vault := PasswordVault.Parse(sourceText)
        if vault && !PasswordVault.Matches(vault, this.passwordGrant)
            this.passwordGrant := PasswordVault.Remembered(vault)
        if vault && !this.passwordGrant
        {
            this.Send("password-protection-state", vault.mode, "0")
            if changed
                this.Send("password-operation-complete")
            return
        }
        if PasswordVault.IsExternal() && snapshot.status != "ok"
        {
            statusText := snapshot.status = "missing" ? "密码库文件不存在："
                : snapshot.status = "timeout" ? "密码库读取超时（网络共享无响应）："
                : "密码库读取失败："
            this.Send("status", statusText PasswordVault.ExternalPath())
        }
        else
        {
            ; 之前读取失败留下的过期提示：现在读取成功（或改为本地密码库）后让界面清掉它。
            this.Send("clear-password-read-status")
        }
        try info := ReadPasswordSection(ini.path, this.passwordGrant, sourceText, snapshot)
        catch
        {
            if vault
            {
                this.passwordGrant := 0
                this.Send("password-protection-state", vault.mode, "0")
            }
            throw
        }
        ; 让密码列表始终反映「密码文件」列表里所有文件的内容：已有额外文件也会合并进来。
        try this.MergeExtraPasswordFiles(info, this.passwordGrant)
        catch
            PasswordVault.InvalidateSnapshot()
        this.Send("password-protection-state", vault ? vault.mode : "", "1")
        message := [changed ? "passwords-changed" : "passwords", info.categories.Count]
        for id, name in info.categories
            message.Push(id, name)
        for i, value in info.values
            message.Push(value, info.counts[i], info.memberships.Get(value, ""))
        this.Send(message*)
    }

    MergeExtraPasswordFiles(info, credential := 0)
    {
        files := PassFileList()
        if files.Length <= 1
            return false
        seen := Map()
        for value in info.values
            seen[value] := true
        merged := false
        for i, raw in files
        {
            if i = 1
                continue
            path := TrimPathText(raw)
            if path = "" || !FileExist(path)
                continue
            if StrLower(path) = StrLower(PasswordVault.ExternalPath())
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
                merged := true
            }
        }
        if merged
        {
            try ini.WithWriteLock(() => WritePasswordLibrary(ini.path, info, credential))
            PasswordVault.InvalidateSnapshot()
        }
        return merged
    }

    UnlockPasswordLibrary(password)
    {
        vault := PasswordVault.Read()
        if !vault
        {
            this.SendPasswordList(true)
            return
        }
        this.passwordGrant := PasswordVault.Unlock(vault, password)
        this.SendPasswordList(true)
        if vault.mode = "restart" && !PasswordVault.Cache(this.passwordGrant, true)
            this.Send("status", "已解锁，Windows 未能保留本次解锁。")
    }

    ChangePasswordProtection(mode, password)
    {
        if mode != "ask" && mode != "restart" && mode != ""
            throw Error("请选择有效的解锁方式。")
        if this.HasOwnProp("dropPending") || (this.zip.HasProp("isRunning") && this.zip.isRunning)
            throw Error("请等当前任务结束后再更改密码库保护。")

        this.passwordGrant := ini.WithWriteLock(() => this.SavePasswordProtection(mode, password))
        this.SendPasswordList(true)
        if mode = "restart" && !PasswordVault.Cache(this.passwordGrant, true)
            this.Send("status", "解锁方式已保存，Windows 未能保留本次解锁。")
    }

    SavePasswordProtection(mode, password)
    {
        if PasswordVault.IsExternal()
        {
            if mode != ""
                throw Error("使用指定位置时，密码库以明文保存，不能开启密码库保护。")
            return 0
        }
        current := PasswordVault.Read()
        if current
        {
            ; Turning encryption off always requires the vault password.
            credential := mode = "" ? PasswordVault.Unlock(current, password) : this.passwordGrant
            if !PasswordVault.Matches(current, credential)
                throw Error("请先解锁密码库。")
        }
        else
        {
            if !mode
                return 0
            if StrLen(password) < 8 || Trim(password) = ""
                throw Error("请设置至少 8 个字符的解锁密码。")
            credential := PasswordVault.Derive(password)
        }
        info := ReadPasswordSection(ini.path, credential)
        WritePasswordLibrary(ini.path, info, credential, mode)
        if current && mode != "restart"
            PasswordVault.Cache(credential, false)
        return mode ? credential : 0
    }

    ChangePasswordLibrary(args)
    {
        try ini.WithWriteLock(() => this.SavePasswordLibraryChange(args))
        catch
        {
            try this.SendPasswordList()
            throw
        }
        this.SendPasswordList(true)
    }

    SavePasswordLibraryChange(args)
    {
        info := ReadPasswordSection(ini.path, this.passwordGrant)
        if args[1] = "password-category-change"
            this.ChangePasswordCategory(info, args)
        else
            this.ChangePassword(info, args)
        WritePasswordLibrary(ini.path, info, this.passwordGrant)
    }

    ChangePassword(info, args)
    {
        operation := args[2]
        values := info.values
        if operation = "add"
        {
            if values.Length >= 2000
                throw Error("密码库已达到 2000 条。请先删除一条再新增。")
            position := values.Length + 1
            replacement := args[3]
            category := args[4]
        }
        else
        {
            position := 0
            for i, value in values
            {
                if value == args[3]
                {
                    position := i
                    break
                }
            }
            if !position
                throw Error("这条密码已从密码库移除，列表已刷新。")
            if operation = "delete"
            {
                values.RemoveAt(position)
                info.counts.RemoveAt(position)
                return
            }
            if operation != "replace"
                throw Error("未知密码操作。")
            replacement := args[4]
            category := args[5]
        }

        if !PasswordIsSane(replacement)
            throw Error("请输入 1 到 256 个有效字符的密码。")
        for i, value in values
            if i != position && value == replacement
                throw Error("密码库里已经有这条密码。")

        if category != "" && (!IsInteger(category) || !info.categories.Has(Integer(category)))
            throw Error("这个分类已被移除，请重新选择。")

        if operation = "add"
        {
            values.Push(replacement)
            info.counts.Push(0)
        }
        else
            values[position] := replacement
        if category != ""
            info.memberships[replacement] := Integer(category)
        else if info.memberships.Has(replacement)
            info.memberships.Delete(replacement)
    }

    ChangePasswordCategory(info, args)
    {
        operation := args[2]
        categories := info.categories
        if operation = "add"
        {
            id := ++info.lastCategoryId
            name := Trim(args[3])
        }
        else
        {
            id := Integer(args[3])
            if !categories.Has(id)
                throw Error("这个分类已被移除，列表已刷新。")
            if operation = "delete"
            {
                for password, category in info.memberships
                    if category = id
                        throw Error("这个分类还有密码。请先移走或删除其中的密码。")
                categories.Delete(id)
                return
            }
            if operation != "rename"
                throw Error("未知分类操作。")
            name := Trim(args[4])
        }
        if name = "" || StrLen(name) > 40 || RegExMatch(name, "[\x00-\x1F\x7F-\x9F]")
            throw Error("请输入 1 到 40 个字符的分类名称。")
        if name = "全部" || name = "未分类"
            throw Error("这个分类名称已被使用。")
        for otherId, otherName in categories
            if otherId != id && otherName = name
                throw Error("这个分类名称已被使用。")
        categories[id] := name
    }

    ExportPasswords(path)
    {
        SplitPath(path, , , &ext)
        ext := StrLower(ext)
        if ext != "txt" && ext != "dic" && ext != "lst"
            throw Error("请选择 .txt、.dic 或 .lst 字典文件保存密码。")

        values := ReadPasswordSection(ini.path, this.passwordGrant).values
        if !values.Length
        {
            this.Send("status", "密码库为空，没有可导出的密码。")
            return
        }

        ; 字典表格式：每行一个密码，没有标题行，导出后可直接作为字典文件使用。
        ; 不写 BOM，避免其他工具把 BOM 当成第一个密码的一部分。
        text := ""
        for password in values
            text .= password "`r`n"
        ReplaceTextFile(path, text, "UTF-8-RAW")
        this.Send("status", "已按字典格式导出 " values.Length " 条密码")
    }

    ImportPasswords(path)
    {
        SplitPath(path, , , &ext)
        ext := StrLower(ext)
        if ext = "ini"
        {
            text := ReadTextFileAuto(path)
            if PasswordVault.HasSection(text)
                throw Error("请通过主页的「导入配置」恢复加密的密码库。")
            this.importRows := ParseIniPasswordValues(text)
            this.importFile := ""
            this.FinishImport("skip")
            return
        }

        this.importRows := []
        this.importFile := path
        firstLine := this.FirstDictionaryLine(path, &knownHeader)
        if firstLine = ""
            throw Error("文件里没有可导入的密码。")
        this.Send("import-preview", firstLine, knownHeader ? "1" : "0")
    }

    FirstDictionaryLine(path, &knownHeader)
    {
        knownHeader := false
        encoding := this.zip.DictionaryEncoding(path)
        f := FileOpen(path, "r", encoding)
        try
        {
            loop
            {
                if f.AtEOF
                    return ""
                line := f.ReadLine()
                if Trim(line, "`r`n") = ""
                    continue
                knownHeader := line = "SmartZip 密码列表"
                return SubStr(line, 1, 200)
            }
        }
        finally
            f.Close()
    }

    FinishImport(skipFirst := "skip")
    {
        if this.importFile
            added := this.ImportDictionaryFile(skipFirst = "skip")
        else
            added := ini.WithWriteLock(ObjBindMethod(this, "SaveImportedPasswords"))
        this.importRows := []
        this.importFile := ""
        this.SendPasswordList(true)
        this.Send("status", "已导入 " added " 条密码")
    }

    ImportDictionaryFile(skipFirst)
    {
        path := this.importFile
        encoding := this.zip.DictionaryEncoding(path)
        return ini.WithWriteLock(ObjBindMethod(this, "SaveDictionaryPasswords", path, encoding, skipFirst))
    }

    SaveDictionaryPasswords(path, encoding, skipFirst)
    {
        info := ReadPasswordSection(ini.path, this.passwordGrant)
        values := info.values
        added := 0
        seen := Map()
        for password in values
            seen[password] := true

        f := FileOpen(path, "r", encoding)
        try
        {
            headerSeen := !skipFirst
            while values.Length < 2000
            {
                if f.AtEOF
                    break
                line := f.ReadLine()
                if !headerSeen
                {
                    if Trim(line, "`r`n") = ""
                        continue
                    headerSeen := true
                    continue
                }
                password := RepairMojibakeText(line)
                if PasswordIsSane(password) && !seen.Has(password)
                {
                    values.Push(password)
                    info.counts.Push(0)
                    seen[password] := true
                    added++
                }
            }
        }
        finally
            f.Close()

        if added
            WritePasswordLibrary(ini.path, info, this.passwordGrant)
        return added
    }

    SaveImportedPasswords()
    {
        info := ReadPasswordSection(ini.path, this.passwordGrant)
        values := info.values
        added := 0
        seen := Map()
        for password in values
            seen[password] := true
        for item in this.importRows
        {
            if values.Length >= 2000
                break
            password := RepairMojibakeText(Trim(item, "`r`n"))
            if PasswordIsSane(password) && !seen.Has(password)
            {
                values.Push(password)
                info.counts.Push(0)
                seen[password] := true
                added++
            }
        }
        if added
            WritePasswordLibrary(ini.path, info, this.passwordGrant)
        return added
    }

