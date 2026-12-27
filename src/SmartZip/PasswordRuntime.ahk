; SmartZip 流程分区（PasswordRuntime.ahk）：由 SmartZip.ahk 的 class SmartZip 通过 #Include 组成。

    LoadTaskPasswords(info)
    {
        this.password[2] := info.lastPass
        for i, password in info.values
        {
            this.password.Push(password)
            if this.dynamicPassSort || this.autoAddPass
            {
                this.passwordMap[password] := i
                this.loadedPasswordValues[password] := true
                this.dynamicPassArr.Push([password, info.counts[i]])
            }
        }
        this.NotePasswordLibrary(info)
    }

    ; 外部密码库读不到时，不能静默退化成“只有上次密码/剪贴板”。这里把状态写进
    ; 任务日志；交互模式再给一个非阻塞提示（设置窗口走 notice，否则 4 秒 ToolTip）。
    NotePasswordLibrary(info)
    {
        if !info || !info.HasProp("status") || info.status = "not-configured"
            return
        if this.externalVaultNoted
            return
        ; 多文件父进程没有自己的任务记录，通知留给各子任务，避免重复提示。
        if (!this.currentLog && this.to = "x" && this.muilt && !this.worker)
            return
        this.externalVaultNoted := true
        if info.status = "ok" && info.values.Length > 0
        {
            this.AddStep("密码库: 读取成功，候选 " info.values.Length " 条（第 " info.attempts " 次尝试）")
            return
        }
        this.externalVaultIssue := true
        if info.status = "ok"
            msg := "密码库可读但没有有效密码行，本次候选仅上次密码与剪贴板"
        else if info.status = "empty"
            msg := "密码库为空（文件存在但没有密码行），本次候选仅上次密码与剪贴板"
        else if info.status = "timeout"
            msg := "密码库读取超时（网络共享无响应），已跳过一次尝试；本次候选仅上次密码与剪贴板"
        else if info.status = "missing"
            msg := "密码库读取失败（文件不存在或网络共享不可达），已跳过一次尝试；本次候选仅上次密码与剪贴板"
        else
            msg := "密码库读取失败（文件无法读取），已跳过一次尝试；本次候选仅上次密码与剪贴板"
        this.AddStep(msg)
        if this.settingsPanel
        {
            try this.settingsPanel.Send("notice", msg)
        }
        else if !this.SilentMode()
        {
            ToolTip(msg)
            SetTimer(() => ToolTip(), -4000)
        }
    }

    PasswordCandidateCount()
    {
        seen := Map(), n := 0
        for p in this.password
            if p && !seen.Has(p)
                seen[p] := true, n++
        return n
    }

    EnsureTaskPasswordLibrary()
    {
        if this.HasOwnProp("passProbeEnabled") && !this.passProbeEnabled
            return
        ; 外部密码库每次需要试密码时都重新读取，任务进行中由其他软件追加的密码也能用上。
        if PasswordVault.IsExternal() && !this.vaultProtected
            this.RefreshExternalPasswords()
        if !this.vaultProtected || this.vaultPrompted
            return
        this.vaultPrompted := true
        ; 命令行/静默模式（--notify=off/--result/worker/下载监视静默后台）不弹解锁窗口；
        ; 交互模式与下载监视「展示解压流程」模式按现有交互流程提示解锁密码库。
        interactiveVault := !this.SilentMode() || this.watchVaultPrompt
        try vault := PasswordVault.Read()
        catch as err
        {
            if !interactiveVault
            {
                this.vaultLockedIssue := true
                this.AddStep("密码库已锁定，无可用密码")
                return
            }
            MsgBox(err.Message, "SmartZip - 密码库", "Icon!")
            return
        }
        if !vault
            return

        info := 0
        if !interactiveVault
        {
            ; 静默模式不能弹解锁窗口：只复用本次 Windows 登录期间已记住的解锁凭据，
            ; 没有解锁就跳过密码库并在结果中明确说明“密码库已锁定”。
            credential := PasswordVault.Remembered(vault)
            if credential
            {
                try
                {
                    info := ParsePasswordLibrary(PasswordVault.Open(vault, credential))
                    this.vaultCredential := credential
                }
                catch
                {
                    this.vaultCredential := 0
                    info := 0
                }
            }
            if !info
            {
                this.vaultLockedIssue := true
                this.AddStep("密码库已锁定，无可用密码")
                return
            }
        }
        else
        {
            try info := PasswordVault.WithSessionUnlock(vault, () => this.UnlockTaskPasswordLibrary(vault))
            catch as err
            {
                MsgBox(err.Message, "SmartZip - 密码库", "Icon!")
                return
            }
        }
        if !info
            return
        if this.addDir2Pass
            folderCandidate := this.password.Pop()
        this.LoadTaskPasswords(info)
        if IsSet(folderCandidate)
            this.password.Push(folderCandidate)
    }

    RefreshExternalPasswords()
    {
        if this.HasOwnProp("passProbeEnabled") && !this.passProbeEnabled
            return
        info := ReadExternalPasswordLibrary()
        this.NotePasswordLibrary(info)
        seen := Map()
        for value in this.password
            if value
                seen[value] := true
        for i, value in info.values
        {
            if seen.Has(value)
                continue
            ; addDir2Pass 时最后一项是当前压缩包所在文件夹名，新密码插在它前面。
            position := (this.addDir2Pass && this.password.Length) ? this.password.Length : this.password.Length + 1
            this.password.InsertAt(position, value)
            seen[value] := true
            if this.dynamicPassSort || this.autoAddPass
            {
                this.passwordMap[value] := this.dynamicPassArr.Length + 1
                this.loadedPasswordValues[value] := true
                this.dynamicPassArr.Push([value, info.counts[i]])
            }
        }
    }

    UnlockTaskPasswordLibrary(vault)
    {
        ; 本次会话/本进程已经解锁过同一密码库时直接复用，避免预览或任务里重复弹解锁框。
        credential := this.vaultCredential && PasswordVault.Matches(vault, this.vaultCredential) ? this.vaultCredential : 0
        if !credential
            credential := PasswordVault.Remembered(vault)
        prompt := "解锁后，SmartZip 会尝试密码库中的记录。取消可跳过密码库。"
        loop
        {
            if !credential
            {
                input := SmartZipWindowConnection.Prompt("password", "prompt", "SmartZip - 解锁密码库", prompt)
                if !input.Has(2) || input[1] != "ok"
                    return 0
            }
            try
            {
                if !credential
                {
                    credential := PasswordVault.Derive(input[2], vault.salt)
                }
                info := ParsePasswordLibrary(PasswordVault.Open(vault, credential))
                break
            }
            catch as err
            {
                credential := 0
                prompt := err.Message "`n请重试，或取消以跳过密码库。"
            }
            finally
                input := ""
        }
        this.vaultCredential := credential
        if vault.mode = "restart"
            PasswordVault.Cache(credential, true)
        return info
    }

    MaintainPasswords()
    {
        if this.vaultProtected && !this.vaultCredential
            return
        if this.autoRemovePass && (this.dynamicPassSort || this.autoAddPass)
        {
            if this.dynamicPassSort
                this.PasswordSort()

            if this.dynamicPassArr.Length > this.autoRemovePass
            {
                this.dynamicPassArr.RemoveAt(this.autoRemovePass + 1, this.dynamicPassArr.Length - this.autoRemovePass)
                this.WritePasswordSections()
                this.BuildPasswordRuntimeList()
            }
        } else if this.dynamicPassSort
            this.PasswordSort()
    }

    AddPass(pass, isNested := false)
    {
        if !pass
            return

        if !isNested
            this.notLoopPass := pass
        else if pass = this.notLoopPass
            return pass

        if this.vaultProtected && !this.vaultCredential
            return pass

        if this.worker && !this.vaultProtected
            this.usedPasses.Push(pass)

        add := false, countsDirty := false
        if this.dynamicPassSort || this.autoAddPass
        {
            if this.passwordMap.Has(pass)
            {
                this.dynamicPassArr[this.passwordMap[pass]][2]++
                ; 命中密码库里的密码时使用次数会变，即使顺序没变也要写回。
                countsDirty := true
            }
            else if this.autoAddPass && this.password[3] != pass
            {
                this.dynamicPassArr.Push([pass, 1]), this.passwordMap[pass] := this.dynamicPassArr.Length
                add := true
                countsDirty := true
            }
        }
        if countsDirty
            this.passwordCountsDirty := true
        if this.vaultProtected || (!this.worker && (add || this.password[2] != pass))
        {
            ini.WithWriteLock(() => this.SaveUsedPassword(pass, add))
            this.password[2] := pass
        }
        return pass
    }

    PasswordSort()
    {
        old := []
        for p in this.dynamicPassArr
            old.Push([p[1], p[2]])

        if this.dynamicPassArr.Length > 1
            this.dynamicPassArr := this.MergeSortPassword(this.dynamicPassArr)

        changed := false
        if old.Length != this.dynamicPassArr.Length
            changed := true
        else
        {
            for i, p in this.dynamicPassArr
            {
                if old[i][1] != p[1] || old[i][2] != p[2]
                {
                    changed := true
                    break
                }
            }
        }

        ; 使用次数变了但排序没变时也要写回，否则密码库里的使用次数永远停在旧值。
        if changed || this.passwordCountsDirty
        {
            this.WritePasswordSections()
            this.passwordCountsDirty := false
        }

        this.BuildPasswordRuntimeList()
    }

    MergeSortPassword(arr)
    {
        if arr.Length <= 1
            return arr

        mid := arr.Length // 2
        left := [], right := []
        for i, p in arr
            if i <= mid
                left.Push(p)
            else
                right.Push(p)

        left := this.MergeSortPassword(left)
        right := this.MergeSortPassword(right)

        out := []
        i := 1, j := 1
        while i <= left.Length && j <= right.Length
        {
            if left[i][2] >= right[j][2]
            {
                out.Push(left[i])
                i += 1
            }
            else
            {
                out.Push(right[j])
                j += 1
            }
        }
        while i <= left.Length
        {
            out.Push(left[i])
            i += 1
        }
        while j <= right.Length
        {
            out.Push(right[j])
            j += 1
        }
        return out
    }

    WritePasswordSections()
    {
        ini.WithWriteLock(ObjBindMethod(this, "StoreSortedPasswords"))
    }

    SaveUsedPassword(password, add)
    {
        vault := PasswordVault.Read()
        if vault && !PasswordVault.Matches(vault, this.vaultCredential) || !vault && this.vaultProtected
            return
        if !vault && ini.lastPass != password
            ini.Write(password, "lastPass", "temp")
        if !vault && !add
            return
        if !PasswordIsSane(password) || InStr(password, "`r") || InStr(password, "`n")
            return
        info := ReadPasswordSection(ini.path, this.vaultCredential)
        trackCount := this.dynamicPassSort && (vault || PasswordVault.IsExternal())
        changed := vault && info.lastPass != password
        if changed
            info.lastPass := password
        if add || trackCount
        {
            found := false
            for index, value in info.values
                if value == password
                {
                    found := true
                    if trackCount
                        info.counts[index]++, changed := true
                    break
                }
            if add && !found && info.values.Length < 2000
            {
                info.values.Push(password)
                info.counts.Push(trackCount ? 1 : 0)
                found := changed := true
            }
            if found
                this.loadedPasswordValues[password] := true
        }
        if changed
            this.WritePasswordLibrarySafe(info)
    }

    ; 外部密码库可能位于网络盘，写入失败不应让已经完成的解压任务失败。
    WritePasswordLibrarySafe(info)
    {
        try WritePasswordLibrary(ini.path, info, this.vaultCredential)
        catch as err
        {
            if !PasswordVault.IsExternal()
                throw
            this.Loging("密码库写入失败：" err.Message, A_LineNumber, 3)
        }
    }

    StoreSortedPasswords()
    {
        vault := PasswordVault.Read()
        if vault && !PasswordVault.Matches(vault, this.vaultCredential) || !vault && this.vaultProtected
            return
        info := ReadPasswordSection(ini.path, this.vaultCredential)
        current := Map(), seen := Map()
        for i, value in info.values
            current[value] := info.counts[i]

        values := [], counts := []
        for entry in this.dynamicPassArr
        {
            value := entry[1]
            ; A password removed by a settings window during extraction stays removed.
            if !PasswordIsSane(value) || (this.loadedPasswordValues.Has(value) && !current.Has(value))
                continue
            ; 关闭「自动保存解压成功的密码」时不把非密码库条目写回/新增进库。
            if !this.autoAddPass && !current.Has(value)
                continue
            values.Push(value)
            counts.Push(Max(entry[2], current.Get(value, 0)))
            seen[value] := true
        }
        for i, value in info.values
        {
            ; Keep passwords added elsewhere since this extraction started.
            if !this.loadedPasswordValues.Has(value) && !seen.Has(value)
            {
                values.Push(value)
                counts.Push(info.counts[i])
            }
        }
        ; Give already saved passwords priority if concurrent additions fill the library.
        index := values.Length
        while values.Length > 2000 && index > 0
        {
            if !current.Has(values[index])
            {
                values.RemoveAt(index)
                counts.RemoveAt(index)
            }
            index--
        }
        info.values := values
        info.counts := counts
        this.WritePasswordLibrarySafe(info)
        for value in values
            if seen.Has(value)
                this.loadedPasswordValues[value] := true
    }

    BuildPasswordRuntimeList()
    {
        newPassword := ["", this.password[2], this.FormatPassword(A_Clipboard)]
        seen := Map()
        for p in newPassword
            if p
                seen[p] := true
        for p in this.dynamicPassArr
            if p[1] && !seen.Has(p[1])
                newPassword.Push(p[1]), seen[p[1]] := true
        this.password := newPassword
    }

    FormatPassword(str) => StrLen(str) < 100 ? Trim(RegExReplace(str, "(\R*)")) : ""

    ; 试密码时的小进度窗：让用户看到正在试第几个
    PassGuiShow(engine, total)
    {
        if this.SilentMode() || total < 2
            return
        this.PassGuiClose()
        g := Gui("+AlwaysOnTop -MinimizeBox", "SmartZip - 正在试密码")
        g.SetFont("s10")
        g.AddText(PopupStyle.TextOptions("w430"), "解压引擎：" engine)
        txt := g.AddText(PopupStyle.TextOptions("w430"), "共 " total " 个候选密码")
        bar := g.AddProgress("w430 h16 Range0-100")
        PopupStyle.Apply(g)
        g.Show("w460 h140")
        this.passGui := { gui: g, txt: txt, bar: bar }
    }

    PassGuiUpdate(idx, total, engine)
    {
        if !this.passGui
            return
        this.passGui.txt.Value := "正在试第 " idx " / " total " 个密码（引擎：" engine "）"
        this.passGui.bar.Value := Round((idx - 1) / Max(1, total) * 100)
        Sleep(40)
    }

    PassGuiClose()
    {
        if !this.HasOwnProp("passGui") || !this.passGui
            return
        PopupStyle.Forget(this.passGui.gui)
        try this.passGui.gui.Destroy()
        this.passGui := ""
    }

    ; 实时读取当前密码库保护状态，供任务详情/日志/显示密码统一判断。
    IsVaultProtectedNow()
    {
        try
        {
            if PasswordVault.IsExternal()
                return false
            return PasswordVault.HasSection(ReadTextFileAuto(ini.path))
        }
        catch
            return false
    }

    RecordTaskPasswordUse(password, archivePath := "", depth := 0, nested := false)
    {
        if password = ""
            return
        this.taskPassword := password
        if !this.HasOwnProp("taskPasswords")
            this.taskPasswords := []
        name := archivePath != "" ? this.BaseName(archivePath) : ""
        key := StrLower(archivePath)
        for rec in this.taskPasswords
        {
            if StrLower(rec.archive) = key && rec.password = password
                return
        }
        this.taskPasswords.Push({ archive: archivePath, name: name, depth: depth, nested: nested ? true : false, password: password })
    }

    TaskPasswordLabel(rec)
    {
        if !rec.HasProp("name") && !rec.HasProp("depth") && !rec.HasProp("nested")
            return ""
        name := rec.HasProp("name") ? rec.name : ""
        archive := rec.HasProp("archive") ? rec.archive : ""
        if name = "" && archive = "" && (!rec.nested) && (!rec.depth)
            return ""
        if !name && archive != "" && StrLower(archive) = StrLower(this.path)
            name := this.BaseName(this.path)
        layer := rec.nested ? "嵌套第 " rec.depth " 层" : "外层"
        return name != "" ? layer " " name : layer
    }

    RecordTaskPassword(entry)
    {
        entries := []
        if this.HasOwnProp("taskPasswords")
        {
            for rec in this.taskPasswords
            {
                if rec.password != ""
                    entries.Push({ archive: rec.archive, name: rec.name, depth: rec.depth,
                        nested: rec.nested, password: rec.password, mode: "" })
            }
        }
        if !entries.Length
        {
            password := this.taskPassword
            if !password
                for value in this.resultPasswords
                {
                    password := value
                    break
                }
            if password != ""
                entries.Push({ archive: "", name: "", depth: 0, nested: false, password: password, mode: "" })
        }
        if !entries.Length
            return
        entry.passwordUsed := true
        if !this.vaultProtected
        {
            ; 未开启密码库保护：任务记录直接保存明文，任务详情直接显示且不出现「显示密码」按钮。
            entry.passwords := entries
            password := this.taskPassword
            if !password
                password := entries[1].password
            if !InStr(password, "`r") && !InStr(password, "`n")
                entry.password := password
            return
        }
        if !this.vaultCredential
            return
        try
        {
            sealedCache := Map()
            saved := []
            for rec in entries
            {
                if !sealedCache.Has(rec.password)
                    sealedCache[rec.password] := this.SealTaskPassword(rec.password)
                sealed := sealedCache[rec.password]
                if !sealed || !sealed.data
                    continue
                item := { archive: rec.archive, name: rec.name, depth: rec.depth, nested: rec.nested,
                    password: sealed.data, mode: sealed.mode }
                saved.Push(item)
            }
            if saved.Length
            {
                entry.passwords := saved
                entry.password := saved[1].password
                entry.passwordMode := saved[1].mode
            }
        }
        catch
        {
        }
    }

    SealTaskPassword(password)
    {
        vault := PasswordVault.Read()
        block := PasswordVault.Seal(password, this.vaultCredential, vault.mode)
        data := ""
        for line in StrSplit(block, Chr(10), Chr(13))
            if RegExMatch(line, "^data\d+=(.*)$", &field)
                data .= field[1]
        return { data: data, mode: vault.mode }
    }

    RevealTaskPassword(entry, masterPassword)
    {
        entries := []
        if entry.HasProp("passwords") && entry.passwords.Length
        {
            for rec in entry.passwords
                entries.Push(rec)
        }
        else if entry.password
            entries.Push({ archive: "", name: "", depth: 0, nested: false, password: entry.password, mode: entry.passwordMode })
        if !entries.Length
            throw Error("此任务没有记录可显示的解压密码。")
        protectedNow := this.IsVaultProtectedNow()
        currentCredential := 0
        if protectedNow
        {
            ; 开启密码库保护后，必须用当前密码库解锁密码验证本人才可查看具体密码。
            vault := PasswordVault.Read()
            if !vault
                throw Error("请先解锁密码库。")
            currentCredential := PasswordVault.Unlock(vault, masterPassword)
        }
        lines := []
        for rec in entries
        {
            value := rec.password
            if rec.HasProp("mode") && rec.mode
            {
                block := "[passwordVault]" Chr(13) Chr(10) "version=1" Chr(13) Chr(10) "mode=" rec.mode Chr(13) Chr(10) "data1=" rec.password Chr(13) Chr(10)
                vault := PasswordVault.Parse(block)
                credential := 0
                if currentCredential && PasswordVault.Matches(vault, currentCredential)
                    credential := currentCredential
                else
                    credential := PasswordVault.Unlock(vault, masterPassword)
                value := PasswordVault.Open(vault, credential)
            }
            label := this.TaskPasswordLabel(rec)
            lines.Push(label != "" ? label "：" value : value)
        }
        out := ""
        for line in lines
            out .= (out != "" ? "`n" : "") line
        return out
    }

    ; 手动密码框：7zG 弹出密码框时暂停“解压”计时，改记“等待输入密码”
    ; 7zG 的密码框是独立顶层窗口；用“有密码输入框”来识别，不依赖界面语言
    PasswordPromptWindow(pid)
    {
        if !pid
            return 0
        for hwnd in WinGetList("ahk_pid " pid)
        {
            if WinGetClass(hwnd) != "#32770"
                continue
            try
            {
                ControlGetHwnd("Edit1", hwnd)
                return hwnd
            }
        }
        return 0
    }

