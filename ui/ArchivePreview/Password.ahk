    LibraryPasswords()
    {
        if this.libraryPasswordsLoaded
            return this.libraryPasswordsCache
        ; 预览进程原先没有初始化密码库（this.password 不存在），必须先补齐最小状态；
        ; 外部密码库读取和「密码库保护」解锁都复用任务侧同一套限时/提示机制。
        this.libraryPasswordsLoaded := true
        this.libraryPasswordsCache := []
        if this.HasOwnProp("passProbeEnabled") && !this.passProbeEnabled
            return this.libraryPasswordsCache
        try this.zip.PreparePreviewPasswordLibrary()
        catch
            return this.libraryPasswordsCache
        try this.zip.EnsureTaskPasswordLibrary()
        catch
            return this.libraryPasswordsCache
        if !this.zip.HasOwnProp("password")
            return this.libraryPasswordsCache
        list := [], seen := Map()
        if this.zip.HasOwnProp("password")
            for value in this.zip.password
            {
                if value = "" || seen.Has(value)
                    continue
                seen[value] := true
                list.Push(value)
            }
        this.AppendExtraPasswordFiles(list, seen)
        this.libraryPasswordsCache := list
        return list
    }

    ; 预览也尝试统一「密码 / 字典文件」列表里的额外文件（主密码库由上面的密码库流程负责）。
    AppendExtraPasswordFiles(list, seen)
    {
        maxCandidates := 2000
        for file in PassExtraFiles()
        {
            if list.Length >= maxCandidates
                return
            if !file || !FileExist(file)
                continue
            enc := this.zip.DictionaryEncoding(file)
            try f := FileOpen(file, "r", enc)
            catch
                continue
            try
            {
                loop
                {
                    if f.AtEOF || list.Length >= maxCandidates
                        break
                    line := f.ReadLine()
                    p := Trim(line, " `t" Chr(0xFEFF))
                    if p = "" || seen.Has(p) || !PasswordIsSane(p)
                        continue
                    seen[p] := true
                    list.Push(p)
                }
            }
            finally f.Close()
        }
    }


    SetArchivePassword(archivePath, candidate)
    {
        if archivePath = "" || candidate = ""
            return
        this.archivePasswords[StrLower(archivePath)] := candidate
        this.AddRecentPassword(candidate)
    }


    AddRecentPassword(candidate)
    {
        if candidate = ""
            return
        list := [candidate]
        for pw in this.recentPasswords
            if pw != candidate
                list.Push(pw)
        this.recentPasswords := list
    }


    ArchivePassword(archivePath := "")
    {
        if archivePath = ""
            archivePath := this.path
        key := StrLower(archivePath)
        if this.archivePasswords.Has(key)
            return this.archivePasswords[key]
        if key = StrLower(this.path) && this.password != ""
            return this.password
        return ""
    }


    ArchiveLogName(archivePath)
    {
        return RegExReplace(archivePath, "^.*[\\/]", "")
    }

    ; 候选顺序：刚成功的密码（可跨多层复用）在前，再按密码库现有顺序补其余候选。

    PasswordCandidates(includeLibrary := true)
    {
        list := [], seen := Map()
        for pw in this.recentPasswords
            this.AddPasswordCandidate(list, seen, pw, "previous")
        if this.password != ""
            this.AddPasswordCandidate(list, seen, this.password, "previous")
        if includeLibrary
            for pw in this.LibraryPasswords()
                this.AddPasswordCandidate(list, seen, pw, "library")
        return list
    }


    AddPasswordCandidate(list, seen, candidate, source)
    {
        if candidate = "" || seen.Has(candidate)
            return
        seen[candidate] := true
        list.Push({ pw: candidate, source: source })
    }

    ; 记住本次预览验证通过的密码，供文件列表右侧的密码标签展示/点击复制。
    ; source 只传代码（library/user/previous），scope 只传 outer/inner/embedded；明文不进日志。

    SetFoundPassword(pw, source, scope)
    {
        if pw = ""
            return
        if source = "previous" && this.foundPassword = pw && this.foundPasswordSource != ""
            source := this.foundPasswordSource
        this.foundPassword := pw
        this.foundPasswordSource := source
        this.foundPasswordScope := scope
        this.ProbeLog("found password scope=" scope " source=" source)
    }


    RecordFoundPassword(pw, source, scope)
    {
        if pw = ""
            return
        before := this.foundPassword "|" this.foundPasswordSource "|" this.foundPasswordScope
        this.SetFoundPassword(pw, source, scope)
        if before != this.foundPassword "|" this.foundPasswordSource "|" this.foundPasswordScope
            this.SendFoundPassword()
    }


    SendFoundPassword()
    {
        this.TrySend("found-password", this.foundPassword, this.foundPasswordSource, this.foundPasswordScope)
    }


    ClearFoundPassword()
    {
        this.foundPassword := ""
        this.foundPasswordSource := ""
        this.foundPasswordScope := ""
        this.TrySend("found-password", "", "", "")
    }


    PasswordScope(layerLabel)
    {
        if InStr(layerLabel, "内藏")
            return "embedded"
        if InStr(layerLabel, "外层")
            return "outer"
        return "inner"
    }


    MarkPasswordSkipped(target, isOuter)
    {
        if target != ""
            this.archivePasswordSkipped[StrLower(target)] := true
        if isOuter
            this.passwordSkipped := true
    }

    ; 为内层/内藏压缩包列出目录：未加密直接返回；加密时只尝试本次预览已验证过的密码，
    ; 不再枚举密码库或后台自动弹框（外层密码库自动尝试在外层密码阶段完成）。
    ; includeLibrary=false 供内层/显式预览使用；返回 { ok, listing, password, locked }。

    ReadListingWithAuto(target, node, cancel := 0, allowPrompt := true, layerLabel := "内层压缩包", includeLibrary := false)
    {
        if !target || !FileExist(target)
            return { ok: false, listing: "", password: "", locked: false }
        ; 先不带密码列目录，只用来判断是明文、加密条目还是加密头。
        base := this.ReadListingFor(target, "", "", false, cancel)
        if IsObject(cancel) && cancel.Call()
            return { ok: false, listing: base, password: "", locked: false }
        if base && base.readable && !base.locked && !base.encrypted
            return { ok: true, listing: base, password: "" }
        ; 既不可读也不是「需要密码（目录/头加密）」时，是损坏或根本不是压缩包，
        ; 不能当加密头去试密码库，更不能误弹手动密码框。
        if !base || (!base.readable && !base.locked)
            return { ok: false, listing: base, password: "", locked: false }
        headerLocked := base.locked ? true : false
        if headerLocked && base.readable
            headerLocked := false
        key := StrLower(target)
        if this.archivePasswordSkipped.Has(key)
        {
            this.manualTarget := target
            this.manualHeaderLocked := headerLocked
            return { ok: false, listing: base, password: "", locked: true }
        }
        candidates := this.PasswordCandidates(includeLibrary)
        total := candidates.Length
        if !total
            return this.InnerPasswordMiss(target, headerLocked, base, node, allowPrompt, layerLabel, cancel, 0, includeLibrary)
        this.ProbeLog("inner password start target=" this.ArchiveLogName(target) " candidates=" total " headerLocked=" (headerLocked ? 1 : 0) " includeLibrary=" (includeLibrary ? 1 : 0))
        started := A_TickCount
        tried := 0
        loop total
        {
            if this.pwCancel
            {
                this.pwCancel := false
                this.passwordRowBusy := false
                this.MarkPasswordSkipped(target, false)
                this.manualTarget := target
                this.manualHeaderLocked := headerLocked
                this.passwordNotice := "已取消密码尝试，继续只读预览。"
                this.TrySend("password", "0", "1", "0", this.passwordNotice)
                this.EmbeddedStatus("password", "已取消密码尝试，继续只读检查")
                this.ProbeLog("inner password cancelled target=" this.ArchiveLogName(target))
                return { ok: false, listing: base, password: "", locked: true }
            }
            if IsObject(cancel) && cancel.Call()
                return { ok: false, listing: base, password: "", locked: false }
            if A_Index > 1 && (A_TickCount - started > 15000)
            {
                this.ProbeLog("inner password timeout target=" this.ArchiveLogName(target) " tried=" tried)
                break
            }
            item := candidates[A_Index]
            msg := "正在尝试用" layerLabel "密码（第 " A_Index "/" total " 条）…"
            this.passwordRowBusy := true
            this.TrySend("password", "1", "0", "0", msg)
            this.EmbeddedStatus("password", msg)
            this.SendProgress(msg, A_Index - 1, total, false)
            delay := EnvGet("SMARTZIP_PREVIEW_PASSWORD_DELAY")
            if (delay != "" && Integer(delay) > 0 && item.source = "library")
                Sleep(Integer(delay))
            this.ProbeLog("inner password try #" A_Index "/" total " source=" item.source " target=" this.ArchiveLogName(target))
            result := this.VerifyPasswordFor(target, headerLocked, item.pw, cancel)
            tried++
            this.ProbeLog("inner password verify #" A_Index " result=" result)
            if result = "cancel"
                return { ok: false, listing: base, password: "", locked: false }
            if result = "match"
            {
                this.passwordRowBusy := false
                this.SetArchivePassword(target, item.pw)
                this.RecordFoundPassword(item.pw, item.source, this.PasswordScope(layerLabel))
                this.TrySend("password", "0", "0", "0", "")
                this.EmbeddedStatus("password", "已解开" layerLabel "，继续读取目录…")
                finalListing := this.ReadListingFor(target, item.pw, "", false, cancel)
                if finalListing && finalListing.readable && !finalListing.locked
                    return { ok: true, listing: finalListing, password: item.pw, source: item.source }
                if !headerLocked
                    return { ok: true, listing: base, password: item.pw, source: item.source }
            }
        }
        return this.InnerPasswordMiss(target, headerLocked, base, node, allowPrompt, layerLabel, cancel, tried, includeLibrary)
    }


    InnerPasswordMiss(target, headerLocked, base, node, allowPrompt, layerLabel, cancel, tried, vaultTried := true)
    {
        this.passwordRowBusy := false
        text := tried > 0 ? (vaultTried ? "密码库没有解开" : "已知密码没有解开") layerLabel "（已试 " tried " 条）"
            : (vaultTried ? "没有可用密码解开" layerLabel : layerLabel "已加密，需要密码")
        this.ProbeLog("inner password miss target=" this.ArchiveLogName(target) " tried=" tried " vaultTried=" (vaultTried ? 1 : 0))
        this.EmbeddedStatus("password", text)
        this.manualTarget := target
        this.manualHeaderLocked := headerLocked
        if !allowPrompt || this.statusOnly
        {
            this.MarkPasswordSkipped(target, false)
            this.TrySend("password", "0", "1", "0", text "，可手动输入密码。")
            return { ok: false, listing: base, password: "", locked: true }
        }
        this.TrySend("password", "0", "1", "0", text "，请手动输入或取消。")
        candidate := this.PromptManualPasswordFor(target, headerLocked, true, layerLabel, vaultTried)
        if candidate = ""
            return { ok: false, listing: base, password: "", locked: true }
        listing := this.ReadListingFor(target, candidate, "", false, cancel)
        if listing && listing.readable && !listing.locked
            return { ok: true, listing: listing, password: candidate, source: "user" }
        if !headerLocked && base
            return { ok: true, listing: base, password: candidate, source: "user" }
        return { ok: false, listing: base, password: "", locked: true }
    }

    ; ===== 加密包自动取密码：密码库 -> 解锁 -> 手动输入 =====

    ResetPasswordFlow()
    {
        this.passwordSource := ""
        this.passwordSkipped := false
        this.passwordLibraryTried := false
        this.passwordRowBusy := false
        this.passwordNotice := ""
        this.pwStage := ""
        this.pwIndex := 0
        this.pwCandidates := []
        this.pwCancel := false
        this.pwStarted := 0
        this.pwUnknown := 0
        this.pwTargetInner := false
        this.manualTarget := ""
        this.manualHeaderLocked := false
        this.lastManualUnverified := false
        this.passwordPromptAttempts := 0
    }

    ; 只有「本次确实需要密码」才触发：未加密的包不读密码库、不弹任何框。

    NeedsPreviewPassword()
    {
        if !this.encrypted || this.password != "" || this.passwordSkipped
            return false
        if this.pwStage != "" || this.probeActive
            return false
        return true
    }


    BeginPasswordStage(auto)
    {
        this.pwAuto := auto
        this.pwStage := "vault"
        this.pwIndex := 0
        this.pwCandidates := []
        this.pwCancel := false
        this.pwUnknown := 0
        this.pwStarted := A_TickCount
        this.passwordSkipped := false
        this.passwordRowBusy := true
        this.passwordNotice := ""
        this.probeStage := 0
        this.probeActive := true
        this.probeAbort := false
        this.probeStepSerial := this.probeSerial
        this.TrySend("password", "1", "0", "0", "正在读取密码库…")
        this.EmbeddedStatus("password", "正在读取密码库（若开启保护会先请求解锁）…")
        this.SendProgress("正在尝试密码库", "0", "0", false)
        this.ProbeLog("password stage start auto=" (auto ? 1 : 0))
    }


    PasswordStep()
    {
        ; 密码阶段也要有有效的 step serial，块内的 7-Zip 校验才能用 ProbeCancelled
        ; 正常轮询取消（否则是未初始化属性，异常被 catch 当成「密码不对」）。
        this.probeStepSerial := this.probeSerial
        if this.pwStage = "vault"
        {
            this.TrySend("password", "1", "0", "0", "正在读取密码库…")
            this.EmbeddedStatus("password", "正在读取密码库…")
            candidates := this.LibraryPasswords()
            this.pwCandidates := candidates
            this.passwordLibraryTried := true
            this.ProbeLog("password candidates=" candidates.Length)
            if !candidates.Length
            {
                this.PasswordMiss(true)
                return
            }
            this.pwStage := "verify"
            this.pwIndex := 0
            this.TrySend("password", "1", "0", "0", "正在尝试密码库（第 0/" candidates.Length " 条）")
            return
        }
        if this.pwStage = "verify"
        {
            if this.pwCancel
            {
                this.PasswordCancelled()
                return
            }
            total := this.pwCandidates.Length
            if this.pwIndex >= total
            {
                this.PasswordMiss(false)
                return
            }
            this.pwIndex++
            candidate := this.pwCandidates[this.pwIndex]
            msg := "正在尝试密码库（第 " this.pwIndex "/" total " 条）"
            this.TrySend("password", "1", "0", "0", msg)
            this.EmbeddedStatus("password", msg)
            this.SendProgress(msg, this.pwIndex - 1, total, false)
            ; 测试用慢速档：只由环境变量启用，方便截取「第 n/m 条」；生产默认不等待。
            delay := EnvGet("SMARTZIP_PREVIEW_PASSWORD_DELAY")
            if (delay != "" && Integer(delay) > 0)
                Sleep(Integer(delay))
            result := this.VerifyPassword(candidate)
            this.ProbeLog("password verify #" this.pwIndex " " result)
            if result = "cancel"
            {
                this.PasswordCancelled()
                return
            }
            if result = "match"
            {
                this.AcceptPassword(candidate, "library", false)
                return
            }
            if result = "unknown"
                this.pwUnknown++
            ; 单条校验很便宜，但候选特别多或大条目校验较慢时不无限占着预览；超时改为问主人。
            if this.pwAuto && (A_TickCount - this.pwStarted > this.PasswordAutoBudgetMs())
            {
                this.EmbeddedStatus("password", "密码库校验超时，已试 " this.pwIndex " 条")
                this.PasswordMiss(false)
                return
            }
            return
        }
        if this.pwStage = "manual"
        {
            this.pwStage := ""
            this.PromptManualPassword(true)
            return
        }
        this.pwStage := ""
        this.probeActive := false
        this.StartProbe()
    }

    ; 只有密码库全部失败（或用户取消/跳过）后才显示手动输入入口；不再提供「用密码库试」按钮。

    ShowPasswordEntry(text)
    {
        this.TrySend("password", "0", "1", "0", this.passwordNotice != "" ? this.passwordNotice : text)
    }


    PasswordMiss(noCandidates)
    {
        this.passwordRowBusy := false
        this.pwStage := ""
        this.probeActive := false
        if this.HasOwnProp("passProbeEnabled") && !this.passProbeEnabled
            text := "密码探测已关闭"
        else if this.zip.HasOwnProp("externalVaultIssue") && this.zip.externalVaultIssue && noCandidates
            text := "外部密码库读取失败或超时，本次未试到密码"
        else if noCandidates
            text := "密码库没有可用密码（未解锁、为空或读取失败）"
        else if this.pwUnknown > 0
            text := "密码库未确认（已试 " this.pwIndex " 条，其中 " this.pwUnknown " 条大条目无法快速校验）"
        else
            text := "密码库未命中（已试 " this.pwIndex " 条）"
        this.ProbeLog("password miss: " text)
        this.EmbeddedStatus("password", text)
        if this.pwAuto
        {
            this.canUnlock := true
            this.TrySend("password", "0", "1", "0", text "，请手动输入或取消。")
            this.PromptManualPassword(true)
            return
        }
        this.TrySend("password", "0", "1", "0", text "，请点「输入密码」。")
        this.passwordNotice := text "，请点「输入密码」。"
        ; 显式试库未命中后不要再被 StartProbe 当成「自动流程」重新触发、进而自动弹框。
        this.passwordSkipped := true
        this.StartProbe()
    }


    PasswordCancelled()
    {
        this.passwordRowBusy := false
        this.pwStage := ""
        this.passwordSkipped := true
        this.probeActive := false
        this.pwCancel := false
        this.passwordNotice := "已取消密码库尝试，继续只读预览。"
        this.canUnlock := true
        this.TrySend("password", "0", "1", "0", this.passwordNotice)
        this.EmbeddedStatus("password", "已取消密码库尝试，继续只读检查")
        this.TrySend("state", this.summary, this.detail, this.hint, this.viewMode, this.canView, this.canUnlock, this.canExtract)
        this.StartProbe()
    }

    ; 询问手动密码（只在外层密码库没命中/被跳过时由外层流程调用）。

    PromptManualPassword(auto)
    {
        target := this.manualTarget != "" ? this.manualTarget : this.path
        headerLocked := this.manualTarget != "" ? this.manualHeaderLocked : this.passwordHeaderLocked
        isInner := StrLower(target) != StrLower(this.path)
        this.pwStage := ""
        candidate := this.PromptManualPasswordFor(target, headerLocked, auto, isInner ? "内层压缩包" : "")
        if candidate = ""
        {
            this.passwordSkipped := true
            this.probeActive := false
            this.PasswordAfterManualCancel(target, isInner)
            return
        }
        if isInner
        {
            this.SetArchivePassword(target, candidate)
            this.TrySend("password", "0", "0", "0", "")
            this.AbortProbe()
            this.StartProbe()
            return
        }
        this.AcceptPassword(candidate, "user", this.lastManualUnverified)
    }


    PasswordAfterManualCancel(target, isInner)
    {
        this.manualTarget := target
        this.manualHeaderLocked := isInner ? this.manualHeaderLocked : this.passwordHeaderLocked
        if !isInner
            this.canUnlock := true
        this.EmbeddedStatus("password", "已跳过密码，继续只读检查")
        if !isInner
            this.TrySend("state", this.summary, this.detail, this.hint, this.viewMode, this.canView, this.canUnlock, this.canExtract)
        this.StartProbe()
    }


    PromptManualPasswordFor(target, headerLocked, auto, layerLabel := "", vaultTried := true)
    {
        isOuter := target = "" || StrLower(target) = StrLower(this.path)
        if target = ""
            target := this.path
        this.passwordRowBusy := false
        prefix := layerLabel != "" ? (vaultTried ? "密码库没有解开" layerLabel "。" : layerLabel "已加密，需要密码。")
            : (this.HasOwnProp("passProbeEnabled") && !this.passProbeEnabled ? "密码探测已关闭。"
            : auto ? "密码库没有命中。" : "")
        description := prefix "请输入这个压缩包的密码；取消可继续只读预览。"
        cancelCall := this.probeActive ? ObjBindMethod(this, "ProbeCancelled") : 0
        loop 3
        {
            input := SmartZipWindowConnection.Prompt("password", "prompt", "SmartZip - 输入压缩包密码", description)
            if !input.Has(2) || input[1] != "ok"
            {
                this.MarkPasswordSkipped(target, isOuter)
                this.passwordNotice := isOuter ? "已跳过密码，保持只读预览。可点「输入密码」重试。"
                    : layerLabel "需要密码，已跳过并保持只读预览。可点「输入密码」重试。"
                this.TrySend("password", "0", "1", "0", this.passwordNotice)
                this.ProbeLog("password manual cancelled target=" this.ArchiveLogName(target))
                return ""
            }
            result := this.VerifyPasswordFor(target, headerLocked, input[2], cancelCall)
            if result = "match" || result = "unknown"
            {
                this.lastManualUnverified := result = "unknown"
                this.passwordNotice := ""
                if isOuter
                    return input[2]
                this.SetArchivePassword(target, input[2])
                this.passwordRowBusy := false
                this.manualTarget := ""
                this.manualHeaderLocked := false
                this.TrySend("password", "0", "0", "0", "")
                this.ProbeLog("inner password manual accepted target=" this.ArchiveLogName(target))
                this.RecordFoundPassword(input[2], "user", this.PasswordScope(layerLabel))
                return input[2]
            }
            if result = "cancel"
            {
                this.MarkPasswordSkipped(target, isOuter)
                return ""
            }
            description := "密码不正确，请重试；取消可继续只读预览。"
        }
        this.MarkPasswordSkipped(target, isOuter)
        this.passwordNotice := "密码不正确，已停止尝试；可点「输入密码」重试。"
        this.TrySend("password", "0", "1", "0", this.passwordNotice)
        this.ProbeLog("password manual failed target=" this.ArchiveLogName(target))
        return ""
    }


    AcceptPassword(candidate, source, unverified)
    {
        this.password := candidate
        this.passwordSource := source
        this.passwordSkipped := false
        this.passwordRowBusy := false
        this.passwordNotice := ""
        this.pwStage := ""
        this.pwIndex := 0
        this.pwCandidates := []
        this.pwCancel := false
        this.manualTarget := ""
        this.manualHeaderLocked := false
        note := source = "library" ? "密码来自密码库" : "密码由你输入"
        this.TrySend("password", "0", "0", "0", "")
        note .= unverified ? "（未能快速校验，已按你的输入重试）" : ""
        this.ProbeLog("password accepted source=" source)
        this.EmbeddedStatus("password", note "，正在重新读取压缩包…")
        this.TrySend("status", note "，正在重新读取压缩包…")
        this.Load(candidate)
        this.StartProbe()
    }

    ; 用户点「输入密码」。

    AskPasswordExplicit()
    {
        this.AbortProbe()
        this.passwordLibraryTried := true
        target := this.manualTarget != "" ? this.manualTarget : this.path
        headerLocked := this.manualTarget != "" ? this.manualHeaderLocked : this.passwordHeaderLocked
        isInner := StrLower(target) != StrLower(this.path)
        candidate := this.PromptManualPasswordFor(target, headerLocked, false, isInner ? "内层压缩包" : "")
        if candidate = ""
        {
            this.AbortProbe()
            this.StartProbe()
            return
        }
        if isInner
        {
            this.SetArchivePassword(target, candidate)
            this.passwordRowBusy := false
            this.passwordNotice := ""
            this.TrySend("password", "0", "0", "0", "")
            this.ProbeLog("inner password manual accepted target=" this.ArchiveLogName(target))
            this.AbortProbe()
            this.StartProbe()
            return
        }
        this.AcceptPassword(candidate, "user", this.lastManualUnverified)
    }

    ; 判断一条候选密码：zip AES/ZipCrypto 直接比对校验值；加密头格式看目录能否解开；
    ; 目录不加密但条目加密时：小条目完整 7z t，大条目按格式能力做流式试解或有限回退。

    VerifyPassword(candidate)
    {
        target := this.pwTargetInner && this.lockedInnerPath != "" ? this.lockedInnerPath : this.path
        headerLocked := this.pwTargetInner ? this.lockedInnerHeaderLocked : this.passwordHeaderLocked
        ; 自动密码库流程总预算（默认 15 秒）：给没有轻量校验字段的大条目留出有界完整校验的余量。
        budget := 0
        if this.pwAuto && this.pwStarted
            budget := Max(0, this.PasswordAutoBudgetMs() - (A_TickCount - this.pwStarted) - 300)
        return this.VerifyPasswordFor(target, headerLocked, candidate, ObjBindMethod(this, "ProbeCancelled"), budget)
    }

    ; 测试用环境变量可缩短自动密码库总预算，验证 unknown 候选提示；生产默认 15 秒。

    PasswordAutoBudgetMs()
    {
        override := EnvGet("SMARTZIP_PREVIEW_PASSWORD_TOTAL_MS")
        if override != "" && Integer(override) > 0
            return Integer(override)
        return Max(1, this.HasOwnProp("previewPasswordBudgetSec") ? this.previewPasswordBudgetSec : 15) * 1000
    }

    ; 手动输入/显式预览内层默认给 8 秒有界完整校验预算；自动密码库由 VerifyPassword 传入剩余总预算。

    VerifyPasswordFor(target, headerLocked, candidate, cancel := 0, fallbackBudgetMs := 8000)
    {
        if !target || !FileExist(target) || DirExist(target)
            return "no"
        enc := this.ZipEncryptionTarget(target)
        if IsObject(enc) && enc.kind = "aes"
            return ZipProbe.CheckZipAesPassword(enc, candidate) ? "match" : "no"
        if IsObject(enc) && enc.kind = "zipcrypto"
            return ZipProbe.CheckZipCryptoPassword(enc, candidate) ? "match" : "no"
        try listing := this.ReadPreviewListing(target, candidate, "", false, cancel)
        catch
        {
            return this.probeAbort ? "cancel" : "no"
        }
        if this.probeAbort
            return "cancel"
        if headerLocked
            return (listing.readable && !listing.locked) ? "match" : "no"
        if listing.locked || !listing.readable
            return "no"
        if !listing.encrypted
            return "match"
        return this.TestEncryptedEntry(target, listing, candidate, cancel, fallbackBudgetMs)
    }


    TestEncryptedEntry(target, listing, candidate, cancel := 0, fallbackBudgetMs := 0)
    {
        if !IsObject(listing) || !listing.HasOwnProp("entries")
            return "unknown"
        limit := 16 * 1024 * 1024
        override := EnvGet("SMARTZIP_PREVIEW_PASSWORD_TEST_BYTES")
        if (override != "")
            limit := Integer(override)
        small := "", smallSize := -1
        large := "", largeSize := -1, largeMethod := ""
        for item in listing.entries
        {
            if item.folder || !item.HasOwnProp("encrypted") || !item.encrypted
                continue
            size := item.HasOwnProp("size") ? item.size : -1
            if size >= 0 && size <= limit
            {
                if smallSize < 0 || size < smallSize
                    smallSize := size, small := item.path
                continue
            }
            if large = "" || (size >= 0 && (largeSize < 0 || size < largeSize))
            {
                large := item.path, largeSize := size
                largeMethod := item.HasOwnProp("method") ? item.method : ""
            }
        }
        if small != ""
        {
            cmd := this.QuoteArg(this.zip.7z) " t -bsp0 -bd -y -p" this.QuoteArg(candidate)
                . " -- " this.QuoteArg(target) " " this.QuoteArg(small)
            seconds := Max(8, Min(30, 2 + smallSize / 1048576))
            code := this.Run7zStatus(cmd, seconds, cancel)
            if this.probeAbort
                return "cancel"
            if code = 0
                return "match"
            if code = -1
                return "unknown"
            return "no"
        }
        if large = ""
            return "unknown"
        ; 大条目（或大小未知）先做流式试解，只读取前 64KB 解压输出即停止：
        ; 对压缩条目/RAR5 等可提前判错的格式，错误密码会在产出数据前报错；
        ; 不对整包硬解，也不把无法区分对错的输出直接当命中。
        probeCmd := this.QuoteArg(this.zip.7z) " e -so -y -bd -bsp0 -p" this.QuoteArg(candidate)
            . " -- " this.QuoteArg(target) " " this.QuoteArg(large)
        probe := this.Run7zStreamProbe(probeCmd, 3, cancel, 65536)
        if this.probeAbort || probe.cancelled
            return "cancel"
        if probe.exited
            return probe.code = 0 ? "match" : "no"
        if probe.streamed
        {
            if this.StreamConfirmsMatch(listing, largeMethod)
                return "match"
            ; 没有轻量校验字段的格式（如 7z Copy+7zAES 存储大条目）：流式输出对错都是数据，
            ; 不能当命中；仅在还有预算时做有上限的完整校验，超时交回 unknown 由上层提示。
            if fallbackBudgetMs <= 0
                return "unknown"
            return this.RunBoundedEntryTest(target, large, candidate, fallbackBudgetMs, cancel)
        }
        if fallbackBudgetMs > 0
            return this.RunBoundedEntryTest(target, large, candidate, fallbackBudgetMs, cancel)
        return "unknown"
    }


    RunBoundedEntryTest(target, entry, candidate, budgetMs, cancel := 0)
    {
        cmd := this.QuoteArg(this.zip.7z) " t -bsp0 -bd -y -p" this.QuoteArg(candidate)
            . " -- " this.QuoteArg(target) " " this.QuoteArg(entry)
        seconds := Max(1, Min(30, Integer(budgetMs / 1000)))
        code := this.Run7zStatus(cmd, seconds, cancel)
        if this.probeAbort
            return "cancel"
        if code = 0
            return "match"
        if code = -1
            return "unknown"
        return "no"
    }

    ; 流式试解产出有效输出时，仅对错误密码会在产出前明确报错的格式/方法判为命中；
    ; 7z 的存储（Copy）大条目没有提前校验字段，留给有界完整校验，避免误把错误密码当命中。

    StreamConfirmsMatch(listing, method)
    {
        fmt := StrLower(listing.HasOwnProp("format") ? listing.format : "")
        m := StrLower(method)
        if fmt = "rar5"
            return true
        if fmt = "7z"
            return RegExMatch(m, "i)(lzma2?|ppmd|bzip2|deflate|zstd|brotli|lz4)") ? true : false
        return false
    }

    ; 跑一次 7-Zip 并拿退出码（stdout 丢弃）。带超时与取消，超时返回 -1。

    Run7zStatus(cmd, seconds, cancel := 0)
    {
        temp := A_Temp "\SmartZip-pwcheck-" DllCall("GetCurrentProcessId", "UInt") "-" A_TickCount "-" Random(1000, 9999) ".txt"
        output := DllCall("CreateFileW", "Str", temp, "UInt", 0xC0000000, "UInt", 0, "Ptr", 0,
            "UInt", 1, "UInt", 0x04000100, "Ptr", 0, "Ptr") ; CREATE_NEW, DELETE_ON_CLOSE, TEMPORARY
        if output = -1
            return -1
        input := 0, pid := 0
        try
        {
            input := DllCall("CreateFileW", "Str", "NUL", "UInt", 0x80000000, "UInt", 3, "Ptr", 0, "UInt", 3, "UInt", 0, "Ptr", 0, "Ptr")
            if input = -1
                return -1
            for handle in [input, output]
                if !DllCall("SetHandleInformation", "Ptr", handle, "UInt", 1, "UInt", 1)
                    return -1
            x64 := A_PtrSize = 8
            startup := Buffer(x64 ? 104 : 68, 0)
            NumPut("UInt", startup.Size, startup)
            NumPut("UInt", 0x100, startup, x64 ? 60 : 44) ; STARTF_USESTDHANDLES
            NumPut("Ptr", input, "Ptr", output, "Ptr", output, startup, x64 ? 80 : 56)
            info := Buffer(A_PtrSize * 2 + 8, 0)
            command := Buffer(StrPut(cmd, "UTF-16") * 2)
            StrPut(cmd, command, "UTF-16")
            if !DllCall("CreateProcessW", "Str", this.zip.7z, "Ptr", command, "Ptr", 0, "Ptr", 0, "Int", true,
                "UInt", 0x08000000, "Ptr", 0, "Ptr", 0, "Ptr", startup, "Ptr", info, "Int")
                return -1
            pid := NumGet(info, 0, "Ptr")
            DllCall("CloseHandle", "Ptr", NumGet(info, A_PtrSize, "Ptr"))
            deadline := A_TickCount + seconds * 1000
            loop
            {
                wait := DllCall("WaitForSingleObject", "Ptr", pid, "UInt", 35, "UInt")
                if wait != 258
                    break
                if !ProcessExist(this.connection.pid)
                {
                    DllCall("TerminateProcess", "Ptr", pid, "UInt", 1)
                    return -1
                }
                if IsObject(cancel) && cancel.Call()
                {
                    DllCall("TerminateProcess", "Ptr", pid, "UInt", 1)
                    return -1
                }
                if A_TickCount > deadline
                {
                    DllCall("TerminateProcess", "Ptr", pid, "UInt", 1)
                    return -1
                }
            }
            if wait || !DllCall("GetExitCodeProcess", "Ptr", pid, "UInt*", &code := 0)
                return -1
            return code
        }
        finally
        {
            if pid
                DllCall("CloseHandle", "Ptr", pid)
            if input && input != -1
                DllCall("CloseHandle", "Ptr", input)
            DllCall("CloseHandle", "Ptr", output)
        }
    }

    ; 流式试解：把 7-Zip 解压输出重定向到临时文件，只监控是否在超时前退出或达到输出阈值；
    ; 达到阈值立即终止 7-Zip 并删除临时文件，不会为验证密码把大文件整包解出/落盘。

    Run7zStreamProbe(cmd, seconds, cancel := 0, threshold := 65536)
    {
        temp := A_Temp "\SmartZip-pwstream-" DllCall("GetCurrentProcessId", "UInt") "-" A_TickCount "-" Random(1000, 9999) ".bin"
        output := DllCall("CreateFileW", "Str", temp, "UInt", 0xC0000000, "UInt", 0, "Ptr", 0,
            "UInt", 1, "UInt", 0x04000100, "Ptr", 0, "Ptr") ; CREATE_NEW, DELETE_ON_CLOSE, TEMPORARY
        if output = -1
            return { code: -1, bytes: 0, streamed: false, exited: false, cancelled: false }
        input := 0, pid := 0
        streamed := false, cancelled := false, timedOut := false
        try
        {
            input := DllCall("CreateFileW", "Str", "NUL", "UInt", 0x80000000, "UInt", 3, "Ptr", 0, "UInt", 3, "UInt", 0, "Ptr", 0, "Ptr")
            if input = -1
                return { code: -1, bytes: 0, streamed: false, exited: false, cancelled: false }
            for handle in [input, output]
                if !DllCall("SetHandleInformation", "Ptr", handle, "UInt", 1, "UInt", 1)
                    return { code: -1, bytes: 0, streamed: false, exited: false, cancelled: false }
            x64 := A_PtrSize = 8
            startup := Buffer(x64 ? 104 : 68, 0)
            NumPut("UInt", startup.Size, startup)
            NumPut("UInt", 0x100, startup, x64 ? 60 : 44)
            ; stdout 写入临时文件只用于统计产出字节；stderr 丢弃，避免错误提示被当成解压输出。
            NumPut("Ptr", input, "Ptr", output, "Ptr", input, startup, x64 ? 80 : 56)
            info := Buffer(A_PtrSize * 2 + 8, 0)
            command := Buffer(StrPut(cmd, "UTF-16") * 2)
            StrPut(cmd, command, "UTF-16")
            if !DllCall("CreateProcessW", "Str", this.zip.7z, "Ptr", command, "Ptr", 0, "Ptr", 0, "Int", true,
                "UInt", 0x08000000, "Ptr", 0, "Ptr", 0, "Ptr", startup, "Ptr", info, "Int")
                return { code: -1, bytes: 0, streamed: false, exited: false, cancelled: false }
            pid := NumGet(info, 0, "Ptr")
            DllCall("CloseHandle", "Ptr", NumGet(info, A_PtrSize, "Ptr"))
            deadline := A_TickCount + seconds * 1000
            wait := 0
            loop
            {
                wait := DllCall("WaitForSingleObject", "Ptr", pid, "UInt", 35, "UInt")
                if wait != 258
                    break
                if threshold > 0
                {
                    sizeNow := 0
                    if DllCall("GetFileSizeEx", "Ptr", output, "Int64*", &sizeNow := 0) && sizeNow >= threshold
                    {
                        DllCall("TerminateProcess", "Ptr", pid, "UInt", 1)
                        streamed := true
                        break
                    }
                }
                if this.connection && this.connection.pid && !ProcessExist(this.connection.pid)
                {
                    DllCall("TerminateProcess", "Ptr", pid, "UInt", 1)
                    return { code: -1, bytes: 0, streamed: false, exited: false, cancelled: true }
                }
                if IsObject(cancel) && cancel.Call()
                {
                    DllCall("TerminateProcess", "Ptr", pid, "UInt", 1)
                    cancelled := true
                    break
                }
                if A_TickCount > deadline
                {
                    DllCall("TerminateProcess", "Ptr", pid, "UInt", 1)
                    timedOut := true
                    break
                }
            }
            bytes := 0
            if !DllCall("GetFileSizeEx", "Ptr", output, "Int64*", &bytes := 0)
                bytes := 0
            if streamed
                return { code: -1, bytes: bytes, streamed: true, exited: false, cancelled: false }
            if cancelled
                return { code: -1, bytes: bytes, streamed: false, exited: false, cancelled: true }
            if timedOut
                return { code: -1, bytes: bytes, streamed: false, exited: false, cancelled: false }
            exitCode := -1
            if wait || !DllCall("GetExitCodeProcess", "Ptr", pid, "UInt*", &exitCode := 0)
                return { code: -1, bytes: bytes, streamed: false, exited: false, cancelled: false }
            return { code: exitCode, bytes: bytes, streamed: false, exited: true, cancelled: false }
        }
        finally
        {
            if pid
            {
                DllCall("WaitForSingleObject", "Ptr", pid, "UInt", 1000, "UInt")
                DllCall("CloseHandle", "Ptr", pid)
            }
            if input && input != -1
                DllCall("CloseHandle", "Ptr", input)
            DllCall("CloseHandle", "Ptr", output)
        }
    }

    ; zip 加密密码校验信息：AES（WinZip AES）与 ZipCrypto（传统 PKWARE 加密）都只读目录/加密头，
    ; 毫秒级判断对错，不需要解压任何数据，也不受大条目体积上限影响。

    Run7zWithTimeout(cmd, seconds, cancel := 0, progress := 0)
    {
        pid := 0
        try Run(cmd, , "Hide", &pid)
        catch as err
            throw Error("无法启动 7-Zip：" err.Message)
        if !pid
            throw Error("无法启动 7-Zip。")
        deadline := A_TickCount + seconds * 1000
        while ProcessExist(pid)
        {
            if IsObject(cancel) && cancel.Call()
            {
                try ProcessClose(pid)
                throw Error("预览已取消。")
            }
            ; 7-Zip 不提供总字节进度；这里只报活动状态，不伪造百分比。
            if IsObject(progress)
                progress.Call(0, 0)
            if A_TickCount > deadline
            {
                try ProcessClose(pid)
                throw Error("7-Zip 操作超时（" seconds " 秒），可能是文件过大、不是压缩包或需要密码。")
            }
            Sleep(35)
        }
    }

    ; 执行 7-Zip 并捕获 stdout/stderr 与退出码：用于预览解出候选时区分超时/密码/格式失败，
    ; 避免把底层原因全吞成「无法读取」。超时/取消会结束子进程。
    Run7zCaptureTimeout(cmd, seconds, cancel := 0, progress := 0)
    {
        result := { exitCode: -1, output: "", timedOut: false, cancelled: false }
        temp := A_Temp "\SmartZip-probe7z-" DllCall("GetCurrentProcessId", "UInt") "-" A_TickCount "-" Random(1000, 9999) ".txt"
        output := DllCall("CreateFileW", "Str", temp, "UInt", 0xC0000000, "UInt", 0, "Ptr", 0,
            "UInt", 1, "UInt", 0x04000100, "Ptr", 0, "Ptr") ; CREATE_NEW, DELETE_ON_CLOSE, TEMPORARY
        if output = -1
            return result
        input := 0, pid := 0
        try
        {
            input := DllCall("CreateFileW", "Str", "NUL", "UInt", 0x80000000, "UInt", 3, "Ptr", 0, "UInt", 3, "UInt", 0, "Ptr", 0, "Ptr")
            if input = -1
                return result
            for handle in [input, output]
                if !DllCall("SetHandleInformation", "Ptr", handle, "UInt", 1, "UInt", 1)
                    return result
            x64 := A_PtrSize = 8
            startup := Buffer(x64 ? 104 : 68, 0)
            NumPut("UInt", startup.Size, startup)
            NumPut("UInt", 0x100, startup, x64 ? 60 : 44) ; STARTF_USESTDHANDLES
            NumPut("Ptr", input, "Ptr", output, "Ptr", output, startup, x64 ? 80 : 56)
            info := Buffer(A_PtrSize * 2 + 8, 0)
            command := Buffer(StrPut(cmd, "UTF-16") * 2)
            StrPut(cmd, command, "UTF-16")
            if !DllCall("CreateProcessW", "Str", this.zip.7z, "Ptr", command, "Ptr", 0, "Ptr", 0, "Int", true,
                "UInt", 0x08000000, "Ptr", 0, "Ptr", 0, "Ptr", startup, "Ptr", info, "Int")
                return result
            pid := NumGet(info, 0, "Ptr")
            DllCall("CloseHandle", "Ptr", NumGet(info, A_PtrSize, "Ptr"))
            deadline := A_TickCount + Round(seconds * 1000)
            loop
            {
                wait := DllCall("WaitForSingleObject", "Ptr", pid, "UInt", 35, "UInt")
                if wait != 258
                    break
                if IsObject(progress)
                    progress.Call(0, 0)
                if IsObject(cancel) && cancel.Call()
                {
                    DllCall("TerminateProcess", "Ptr", pid, "UInt", 1)
                    result.cancelled := true
                    break
                }
                if A_TickCount > deadline
                {
                    DllCall("TerminateProcess", "Ptr", pid, "UInt", 1)
                    result.timedOut := true
                    break
                }
            }
            if !result.cancelled && !result.timedOut
            {
                DllCall("WaitForSingleObject", "Ptr", pid, "UInt", 1000, "UInt")
                if DllCall("GetExitCodeProcess", "Ptr", pid, "UInt*", &code := 0)
                    result.exitCode := code
            }
            try
            {
                report := FileOpen(output, "h", "UTF-8-RAW")
                if report
                {
                    report.Seek(0, 0)
                    result.output := report.Read()
                }
            }
            catch
            {
            }
            return result
        }
        finally
        {
            if pid
                DllCall("CloseHandle", "Ptr", pid)
            if input && input != -1
                DllCall("CloseHandle", "Ptr", input)
            DllCall("CloseHandle", "Ptr", output)
        }
    }

    ; 10 GB 上限下，解出/解密大候选需要的时间远超原来的 15 秒；按体积放宽，
    ; 但仍保留上限，避免异常候选无限占用预览进程。

    ExtractFile(entryPath, displayName := "", archivePath := "")
    {
        targetArchive := archivePath != "" ? archivePath : this.path
        try
        {
            if !this.EnsurePasswordForArchive(targetArchive)
                return
            destination := this.ActionDestination()
            this.EnsureDir(destination, "目标文件夹")
            stage := A_Temp "\SmartZip-extract-" DllCall("GetCurrentProcessId", "UInt") "-" A_TickCount
            try
            {
                this.EnsureDir(stage, "临时文件夹")
                extracted := this.ExtractEntry(entryPath, stage, targetArchive)
                SplitPath(extracted, &entryName)
                target := this.zip.PathDupl(RTrim(destination, "\") "\" (displayName || entryName))
                FileMove(extracted, target, 0)
                this.TrySend("status", "已解压此文件：" target)
            }
            finally
                try DirDelete(stage, 1)
        }
        catch as err
        {
            this.ClearArchivePassword(targetArchive)
            this.TrySend("error", "解压此文件失败。`n" err.Message)
        }
    }


    ExtractFiles(args)
    {
        currentArchive := ""
        try
        {
            count := Integer(args[2] || 0)
            if count < 1
                return
            entries := []
            i := 3
            loop count
            {
                path := args[i], archive := args[i + 1]
                i += 2
                if path != ""
                    entries.Push({ path: path, archive: archive })
            }
            if !entries.Length
                return
            destination := this.ActionDestination()
            this.EnsureDir(destination, "目标文件夹")
            groups := Map()
            for entry in entries
            {
                key := entry.archive != "" ? entry.archive : this.path
                if !groups.Has(key)
                    groups[key] := []
                groups[key].Push(entry.path)
            }
            total := 0
            for archive, paths in groups
            {
                currentArchive := archive
                if !this.EnsurePasswordForArchive(archive)
                    return
                cmd := this.QuoteArg(this.zip.7z) " x -y -aoa -o" this.QuoteArg(destination)
                if this.zip.codePage
                    cmd .= this.zip.codePage
                pw := this.ArchivePassword(archive)
                if pw != ""
                    cmd .= " -p" this.QuoteArg(pw)
                cmd .= " -- " this.QuoteArg(archive)
                for path in paths
                {
                    cmd .= " " this.QuoteArg(path)
                    total++
                }
                this.Run7zWithTimeout(cmd, 600)
            }
            this.TrySend("status", "已解压 " total " 个文件到 " destination)
        }
        catch as err
        {
            if currentArchive != ""
                this.ClearArchivePassword(currentArchive)
            this.TrySend("error", "批量解压失败。`n" err.Message)
        }
    }


    OpenFile(entryPath, displayName := "", archivePath := "")
    {
        targetArchive := archivePath != "" ? archivePath : this.path
        try
        {
            if !this.EnsurePasswordForArchive(targetArchive)
                return
            ext := RegExMatch(entryPath, "\.([^./\\]+)$", &m) ? m[1] : ""
            if this.IsRiskyExtension(ext)
            {
                if MsgBox("要直接打开压缩包内的可执行文件吗？`n`n" entryPath, "SmartZip - 直接打开", "Icon! YN Default2") = "No"
                {
                    this.TrySend("status", "已取消打开。")
                    return
                }
            }
            temp := A_Temp "\SmartZip-open-" DllCall("GetCurrentProcessId", "UInt") "-" A_TickCount
            this.EnsureDir(temp, "临时文件夹")
            this.openTempDirs.Push(temp)
            extracted := this.ExtractEntry(entryPath, temp, targetArchive)
            Run('"' extracted '"', temp)
            this.TrySend("status", "已打开：" extracted)
        }
        catch as err
        {
            this.ClearArchivePassword(targetArchive)
            this.TrySend("error", "打开文件失败。`n" err.Message)
        }
    }


    ClearArchivePassword(archivePath)
    {
        if archivePath = ""
            return
        key := StrLower(archivePath)
        if this.archivePasswords.Has(key)
            this.archivePasswords.Delete(key)
        if key = StrLower(this.path)
            this.password := ""
    }


    EnsurePasswordForArchive(archivePath := "")
    {
        if archivePath = ""
            archivePath := this.path
        if this.ArchivePassword(archivePath) != ""
            return true
        if StrLower(archivePath) = StrLower(this.path) && (!this.encrypted || this.password != "")
            return true
        ; 内层压缩包可能本身未加密（例如用户显式「预览内层」展开的明文嵌套包）：
        ; 先确认是否真的需要密码，避免解压内层普通文件时多余地弹密码框。
        if StrLower(archivePath) != StrLower(this.path)
        {
            try
            {
                probeListing := this.ReadListingFor(archivePath, "", "", false)
                if probeListing && probeListing.readable && !probeListing.locked && !probeListing.encrypted
                    return true
            }
        }
        input := SmartZipWindowConnection.Prompt("password", "prompt", "SmartZip - 输入密码", "此压缩包已加密，请输入密码以解压所选文件。")
        if !input.Has(2) || input[1] != "ok"
        {
            this.TrySend("status", "已取消。")
            return false
        }
        this.SetArchivePassword(archivePath, input[2])
        isOuter := StrLower(archivePath) = StrLower(this.path)
        if isOuter
            this.password := input[2]
        this.RecordFoundPassword(input[2], "user", isOuter ? "outer" : "inner")
        return true
    }


    EnsurePassword()
    {
        return this.EnsurePasswordForArchive(this.path)
    }


    ExtractEntry(entryPath, outDir, archivePath := "")
    {
        entryName := RegExReplace(entryPath, "^.*[\\/]", "")
        this.EnsureDir(outDir, "临时文件夹")
        meta := this.PolyglotEntry(archivePath != "" ? archivePath : this.path, entryPath)
        if meta
            return this.ExtractPolyglotEntry(archivePath != "" ? archivePath : this.path, entryPath, outDir, meta)
        cmd := this.QuoteArg(this.zip.7z) " e -y -aoa -spd -o" this.QuoteArg(outDir)
        if this.zip.codePage
            cmd .= this.zip.codePage
        sourceArchive := archivePath != "" ? archivePath : this.path
        pw := this.ArchivePassword(sourceArchive)
        if pw != ""
            cmd .= " -p" this.QuoteArg(pw)
        cmd .= " -- " this.QuoteArg(sourceArchive) " " this.QuoteArg(entryPath)
        this.Run7zWithTimeout(cmd, 120)
        extracted := RTrim(outDir, "\") "\" entryName
        if !FileExist(extracted)
            throw Error("未能解出文件（可能不是压缩包、密码错误或文件过大）。")
        return extracted
    }


    ZipEncryptionTarget(path)
    {
        if this.aesCache.Has(path)
            return this.aesCache[path]
        target := ""
        try target := ZipProbe.ParseZipEncryption(path)
        catch
            target := ""
        this.aesCache[path] := target
        return target
    }
