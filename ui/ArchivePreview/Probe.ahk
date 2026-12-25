    AbortProbe()
    {
        this.ProbeLog("abort probe serial " this.probeSerial " view=" this.viewMode)
        this.probeSerial++
        this.probeActive := false
        this.probeAbort := false
        this.probeNodes := []
        this.stage1 := []
        this.stage2Initial := []
    }


    StartProbe()
    {
        this.AbortProbe()
        this.probeActive := false
        this.statusOnly := this.viewMode = 3
        ; 预览展开树缓存命中：直接显示上次解析好的内层结构，不重新解析/扫描/走密码阶段。
        if this.cacheTreeUsed && this.cacheTreeView = this.viewMode
        {
            when := this.cacheTreeTime != "" ? this.cacheTreeTime : "上次"
            this.EmbeddedStatus(this.cacheTreeState, "来自预览缓存（" when "）：" this.cacheTreeText)
            this.SendProbeDone("内层结构来自预览缓存")
            return
        }
        if (this.viewMode = 1 || this.viewMode = 2) && this.TryApplyCachedTree(this.viewMode)
        {
            this.ShowTree()
            this.SendProbeDone("内层结构来自预览缓存")
            return
        }
        ; 发现需要密码且本次还没试过：先把密码库/主人密码作为探测的第一个阶段，
        ; 命中后自动重跑内层与内藏探测。未加密的包完全不走这里，不碰密码库。
        if this.NeedsPreviewPassword()
        {
            this.BeginPasswordStage(true)
            return
        }
        if !this.canView
        {
            this.EmbeddedStatus("unavailable", "无法读取压缩包目录，本次未扫描内藏压缩包")
            return
        }
        resultView := this.viewMode = 3
        if resultView
        {
            ; 历史视图保持只读：不把探测结果写进树/缓存。自动识别关闭时直接说明原因；
            ; 开启时仍用同一套探测在后台给出本次状态，避免默认历史视图下再次静默。
            if !this.embeddedAuto
            {
                this.EmbeddedStatus("disabled", this.EmbeddedDisabledText())
                return
            }
            if this.embeddedScanDone && this.embeddedLastState != ""
            {
                this.EmbeddedStatus(this.embeddedLastState, this.embeddedLastText)
                return
            }
        }
        this.statusOnly := resultView
        model := resultView ? (IsObject(this.output) ? this.output : this.source)
            : this.viewMode = 2 ? this.source : this.output
        if !IsObject(model)
        {
            this.EmbeddedStatus("unavailable", "没有可扫描的包内目录，本次未扫描内藏压缩包")
            return
        }
        items := model.items
        ; 预计结构尊重现有嵌套开关；包内目录是用户主动查看，仍然渐进探测。
        if this.viewMode != 2 && items.Length = 1
        {
            if (items[1].folder && !this.nestingMuilt) || (!items[1].folder && !this.nesting)
            {
                if this.embeddedAuto
                    this.EmbeddedStatus("skipped", "已按当前嵌套设置跳过自动展开，本次未扫描内藏压缩包")
                else
                    this.EmbeddedStatus("disabled", this.EmbeddedDisabledText())
                this.SendProbeDone("已按当前嵌套设置跳过自动展开")
                return
            }
        }
        this.probed := Map(), this.nodeDepth := Map(), this.suffixTried := Map()
        this.probeNote := ""
        this.probeTruncated := false
        this.probeSuffixOK := this.probeDirectOK := this.probeEmbeddedOK := 0
        this.probePasswordBlocked := this.probeSkipBig := this.probeDamaged := this.probeLimit := 0
        this.probeDone := 0
        this.embeddedProbes := 0
        this.probeEmbeddedFound := 0
        this.probeEmbeddedSizeSkipped := 0
        this.probeEmbeddedBudgetSkipped := 0
        this.probeEmbeddedLimitSkipped := 0
        this.probeEmbeddedPasswordSkipped := 0
        this.probeEmbeddedDamagedSkipped := 0
        this.probeEmbeddedUnreadable := 0
        this.probeEmbeddedExamined := 0
        this.probeEmbeddedChecked := 0
        this.probeEmbeddedDiskSkipped := 0
        this.historyEvidenceUsed := 0
        this.historyEvidenceCarrier := ""
        this.historyEvidenceSizeText := ""
        this.historyEvidenceReason := ""
        this.historyEvidenceTime := ""
        this.historyEvidenceStale := false
        this.historyEvidenceNote := ""
        this.embeddedSkipDetails := []
        this.probeProgressLabel := ""
        this.probeProgressTick := 0
        this.probeActivityTick := 0
        this.probeDiskSkipped := 0
        this.suffixMaterialized := ""
        this.suffixFail := ""
        this.directFail := ""
        this.cacheTreeUsed := false
        this.cacheTreeView := 0
        this.cacheTreeTime := ""
        this.cacheTreeState := ""
        this.cacheTreeText := ""
        this.nestedCount := 0
        ; 已在本窗口确认过历史内藏层级：切换视图时把同一骨架补到新模型，
        ; 不再因为证据节点里没有文件而把状态覆盖成「未发现」。
        if this.embeddedScanDone && this.embeddedLastState = "history"
        {
            this.ApplyHistoryEvidenceForModel(model)
            if this.historyEvidenceUsed
            {
                if !InStr(this.hint, "内藏层级来自")
                    this.hint .= (this.hint ? "。" : "") this.historyEvidenceNote
                this.connection.Send("state", this.summary, this.detail, this.hint, this.viewMode, this.canView, this.canUnlock, this.canExtract)
            }
            this.EmbeddedStatus("history", this.embeddedLastText)
            this.SendProbeDone("内藏层级来自上次实际结果")
            return
        }
        candidates := []
        this.CollectProbeCandidates(items, 0, candidates)
        if !candidates.Length
        {
            if this.embeddedAuto
                this.EmbeddedStatus("none", "未发现内藏压缩包")
            else
                this.EmbeddedStatus("disabled", this.EmbeddedDisabledText())
            this.SendProbeDone("没有可继续展开的嵌套压缩包")
            return
        }
        if candidates.Length >= this.maxProbeCandidates
            this.probeTruncated := true
        ; 只有密码库已经尝试过且没解开（用户跳过/取消/全不命中）时才给手动输入入口；
        ; 已有密码或正在自动尝试时不再出现「用密码库试 / 输入密码」的选择分支。
        if this.password = "" && this.passwordSkipped && !this.statusOnly
        {
            for node in candidates
            {
                if this.IsEmbeddedShape(node) && node.HasOwnProp("encrypted") && node.encrypted
                {
                    this.canUnlock := true
                    if !InStr(this.hint, "密码")
                        this.hint .= (this.hint ? " " : "") "部分内藏候选已加密，输入密码后可重新探测。"
                    text := this.passwordNotice != "" ? this.passwordNotice : "部分内藏候选已加密：请输入密码后重新探测。"
                    this.ShowPasswordEntry(text)
                    try this.connection.Send("state", this.summary, this.detail, this.hint, this.viewMode, this.canView, this.canUnlock, this.canExtract)
                    break
                }
            }
        }
        this.stage1 := [], this.stage2Initial := []
        for node in candidates
        {
            if this.SuffixRuleFor(node)
                this.stage1.Push(node)
            else
                this.stage2Initial.Push(node)
        }
        this.probeStage := this.stage1.Length ? 1 : 2
        this.probeNodes := this.probeStage = 1 ? this.stage1 : this.stage2Initial
        this.probeIndex := 0
        this.probeActive := true
        this.ProbeLog("start probe view=" this.viewMode " stage=" this.probeStage " nodes=" this.probeNodes.Length)
        if this.embeddedAuto
            this.EmbeddedStatus("scanning", this.EmbeddedScanText(this.probeStage, 0, this.probeNodes.Length))
        else
            this.EmbeddedStatus("disabled", this.EmbeddedDisabledText())
        this.SendProgress(this.probeStage = 1 ? "正在按后缀规则尝试嵌套" : "正在识别内藏压缩包",
            0, this.probeNodes.Length, false)
    }

    ; 内藏识别状态与阶段/结果共用同一套探测回调，不另起扫描。

    EmbeddedStatus(state, text)
    {
        this.embeddedState := state
        this.embeddedStatusText := text
        if state = "found" || state = "none" || state = "history"
        {
            this.embeddedLastState := state
            this.embeddedLastText := text
            this.embeddedScanDone := true
        }
        this.ProbeLog("embedded " state " " text)
        this.TrySend("embedded", state, text)
    }

    ; 记录本次内藏探测里「哪个候选因为什么没检查」；同名同原因只记一次。

    NoteEmbeddedSkip(kind, node, detail := "")
    {
        name := node.HasOwnProp("name") ? node.name : ""
        if name = ""
            name := "候选"
        for item in this.embeddedSkipDetails
            if item.kind = kind && item.name = name
                return false
        this.embeddedSkipDetails.Push({ kind: kind, name: name
            , size: node.HasOwnProp("bytes") ? node.bytes : 0, detail: detail })
        return true
    }


    HasEncryptedSkip()
    {
        for item in this.embeddedSkipDetails
            if item.kind = "encrypted" || item.kind = "locked"
                return true
        return false
    }


    EmbeddedSkipReason(item)
    {
        switch item.kind
        {
            case "size":
                return "超过 " this.zip.SizeText(this.ProbeByteLimit()) " 探测上限，未检查"
            case "encrypted":
                return "已加密，未检查"
            case "locked":
                return "内藏包需要密码，未检查"
            case "budget":
                return "超出本次检查预算（最多 " this.maxEmbeddedProbes " 个），未检查"
            case "limit":
                return "达到嵌套上限（" this.maxNested " 个），未检查"
            case "damaged":
                return "结构损坏，未确认是否含内藏"
            case "unreadable":
                return "无法解出或读取，未能确认"
            case "disk":
                return item.detail != "" ? item.detail : "临时盘空间不足，未检查"
        }
        return item.detail != "" ? item.detail "，未检查" : "未检查"
    }

    ; 状态栏的「原因 + 对象」文字：最多列 3 个具体候选，其余只给数量，避免状态栏无限变长。

    EmbeddedSkipText()
    {
        text := ""
        for index, item in this.embeddedSkipDetails
        {
            if index > 3
            {
                text .= "；另有 " (this.embeddedSkipDetails.Length - 3) " 个候选未检查"
                break
            }
            size := item.size > 0 ? " " this.zip.SizeText(item.size) : ""
            text .= (text ? "；" : "") item.name size "，" this.EmbeddedSkipReason(item)
        }
        return text
    }


    EmbeddedDisabledText()
    {
        return "内藏识别已关闭（设置 → 自动识别），本次未扫描"
    }


    EmbeddedScanText(stage, done, total)
    {
        if stage = 1
            return "正在按后缀规则尝试嵌套…（第 " done "/" total " 个），随后检查内藏压缩包"
        return "正在检查内藏压缩包…（第 " done "/" total " 个候选）"
    }

    ; 中途状态跟随当前步骤的真实类型，避免把「展开嵌套」说成「识别内藏」。

    EmbeddedStepText(label, done, total)
    {
        if InStr(label, "内藏")
            return "正在检查内藏压缩包…（第 " done "/" total " 个候选）"
        if InStr(label, "后缀规则")
            return "正在按后缀规则尝试嵌套…（第 " done "/" total " 个），随后检查内藏压缩包"
        if InStr(label, "展开嵌套")
            return "正在展开嵌套压缩包…（第 " done "/" total " 个候选）"
        return "正在检查内藏候选…（第 " done "/" total " 个候选）"
    }

    ; 完成后按真实扫描计数给出结果：先给「已检查 N 个候选，发现/未发现」，再按
    ; 加密/超体积/超深度/超候选数/损坏/临时盘不足分类列出没检查或没确认的候选。

    SendEmbeddedResult()
    {
        if !this.embeddedAuto
        {
            this.EmbeddedStatus("disabled", this.EmbeddedDisabledText())
            return
        }
        ; 分类计数只统计本次内藏候选真正遇到的跳过原因，不把后缀/普通嵌套阶段的跳过算进来。
        skipParts := []
        skipTotal := 0
        if this.probeEmbeddedPasswordSkipped
        {
            skipTotal += this.probeEmbeddedPasswordSkipped
            skipParts.Push("加密 " this.probeEmbeddedPasswordSkipped)
        }
        if this.probeEmbeddedSizeSkipped
        {
            skipTotal += this.probeEmbeddedSizeSkipped
            skipParts.Push("超体积 " this.probeEmbeddedSizeSkipped)
        }
        if this.probeEmbeddedLimitSkipped
        {
            skipTotal += this.probeEmbeddedLimitSkipped
            skipParts.Push("超深度 " this.probeEmbeddedLimitSkipped)
        }
        if this.probeEmbeddedBudgetSkipped
        {
            skipTotal += this.probeEmbeddedBudgetSkipped
            skipParts.Push("超候选数 " this.probeEmbeddedBudgetSkipped)
        }
        if this.probeEmbeddedDamagedSkipped
        {
            skipTotal += this.probeEmbeddedDamagedSkipped
            skipParts.Push("损坏 " this.probeEmbeddedDamagedSkipped)
        }
        if this.probeEmbeddedDiskSkipped
        {
            skipTotal += this.probeEmbeddedDiskSkipped
            skipParts.Push("临时盘不足 " this.probeEmbeddedDiskSkipped)
        }
        if this.probeEmbeddedUnreadable
        {
            skipTotal += this.probeEmbeddedUnreadable
            skipParts.Push("无法读取 " this.probeEmbeddedUnreadable)
        }
        if this.probeTruncated
            skipParts.Push("候选总数超过 " this.maxProbeCandidates " 个")
        if this.probeEmbeddedFound > this.probeEmbeddedOK
            skipParts.Push("已发现 " (this.probeEmbeddedFound - this.probeEmbeddedOK) " 个待解锁或无法展开")
        examined := this.probeEmbeddedExamined
        checkedCount := this.probeEmbeddedChecked
        state := this.probeEmbeddedFound > 0 ? "found" : "none"
        text := ""
        if this.probeEmbeddedFound > 0
            text := "已检查 " checkedCount " 个候选，发现 " this.probeEmbeddedFound " 个内藏压缩包"
        else if checkedCount = 0 && examined > 0
            text := "本次没有实际检查内藏候选"
        else
            text := "已检查 " checkedCount " 个候选，未发现内藏压缩包"
        if this.probeSuffixOK > 0 && !InStr(text, "已按后缀规则展开")
            text .= "；已按后缀规则展开 " this.probeSuffixOK " 个伪装候选"
        if skipParts.Length
        {
            detail := ""
            for i, part in skipParts
                detail .= (i > 1 ? "、" : "") part
            if skipTotal > 0
                text .= "；未检查或未确认 " skipTotal " 个（" detail "）"
            else
                text .= "；" detail
        }
        ; 具体是哪个候选、多大、为什么没检查，能拿到对象时补在后面；拿不到就只留分类计数。
        objectText := this.EmbeddedSkipText()
        if objectText != ""
            text .= "；" objectText
        ; 密码来源写进最终状态，命中密码后重新探测的结果能看出用的是哪来的密码。
        if this.password != "" && this.passwordSource != ""
            text .= "；" (this.passwordSource = "library" ? "密码来自密码库" : "密码由你输入")
        if this.HasEncryptedSkip()
        {
            ; 只有外层也还没解锁、并且已经走过/跳过密码库时才给手动入口；
            ; 内层失败的手动入口由解锁过程自己发出，避免自动成功后残留等待按钮。
            if this.password = "" && this.passwordSkipped
            {
                this.canUnlock := true
                if !InStr(this.hint, "密码")
                    this.hint .= (this.hint ? " " : "") "部分内藏候选已加密，输入密码后可重新探测。"
                text := this.passwordNotice != "" ? this.passwordNotice : "部分内藏候选仍加密：请输入密码后重试。"
                this.ShowPasswordEntry(text)
            }
            if this.probeEmbeddedFound = 0
                text .= "；输入密码后可重新检查"
        }
        if this.historyEvidenceUsed
        {
            htext := this.HistoryEvidenceText()
            if this.probeEmbeddedFound > 0
                htext := "发现 " this.probeEmbeddedFound " 个内藏压缩包；另有 " htext
            this.EmbeddedStatus("history", htext)
            return
        }
        this.EmbeddedStatus(state, text)
    }

    ; 历史证据的状态文案：只说明已核对的来源、本次没重新解出的真实限制。

    HistoryEvidenceText()
    {
        carrier := this.historyEvidenceUsed > 1 ? this.historyEvidenceUsed " 个载体"
            : this.historyEvidenceCarrier != "" ? this.historyEvidenceCarrier : "载体"
        text := "已确认 " carrier " 的内藏层级（来自 " this.historyEvidenceTime " 实际结果，源包指纹匹配）；本次未重新解出"
        if this.historyEvidenceReason != ""
            text .= "：" this.historyEvidenceReason
        return text
    }

    ; 只在「单一顶层文件夹名 = 载体文件名去扩展名」时，把历史结果视为该载体的内藏层级证据。
    ; 只取目录骨架（默认两层），不复制文件列表，避免把历史树整棵搬进当前预览。

    HistoryEvidenceFor(node, reason := "")
    {
        if !IsObject(this.lastResult) || !IsObject(this.lastResult.root)
            return ""
        if !this.lastResult.root.items.Length || this.lastResult.root.items.Length != 1
            return ""
        top := this.lastResult.root.items[1]
        if !top.folder
            return ""
        if this.nodeDepth.Has(node) && this.nodeDepth[node] != 0
            return ""
        name := node.HasOwnProp("name") ? node.name : ""
        if name = ""
            return ""
        SplitPath(name, , , , &stem)
        if stem = "" || StrLower(top.name) != StrLower(stem)
            return ""
        skeleton := this.HistoryEvidenceSkeleton(top, 2)
        this.historyEvidenceUsed++
        this.historyEvidenceCarrier := node.name
        this.historyEvidenceSizeText := node.HasOwnProp("bytes") ? this.zip.SizeText(node.bytes) : ""
        this.historyEvidenceReason := reason != "" ? reason
            : (node.HasOwnProp("bytes") && node.bytes > this.ProbeByteLimit()
                ? this.historyEvidenceSizeText " 超过 " this.zip.SizeText(this.ProbeByteLimit()) " 预览上限" : "")
        this.historyEvidenceTime := this.lastResult.time
        this.historyEvidenceStale := this.lastResult.stale
        this.historyEvidenceNote := "树中 " node.name " 的内藏层级来自 " this.lastResult.time
            . " 实际结果（" (this.lastResult.task != "" ? "任务 " this.lastResult.task "，" : "")
            . "源包指纹匹配，共 " this.lastResult.root.files " 个文件 / "
            . this.zip.SizeText(this.lastResult.root.bytes) "）；本次未重新解出"
        if this.historyEvidenceReason != ""
            this.historyEvidenceNote .= "：" this.historyEvidenceReason
        if this.lastResult.stale
            this.historyEvidenceNote .= "；当前改名/排除规则与上次不同，仅供参考"
        ; 保留载体文件名作为父节点，下面才是历史已确认的内藏目录层级。
        return { name: node.name, folder: true, items: [skeleton] }
    }


    HistoryEvidenceSkeleton(folder, depth)
    {
        node := { name: folder.name, folder: true, items: [] }
        if depth <= 1
            return node
        for child in folder.items
            if child.folder
                node.items.Push(this.HistoryEvidenceSkeleton(child, depth - 1))
        return node
    }

    ; 视图切换复用历史证据：只找顶层、因体积上限没检查的内藏形状载体。

    ApplyHistoryEvidenceForModel(model)
    {
        if !IsObject(model) || !this.embeddedAuto
            return
        carriers := []
        for node in model.items
        {
            if node.folder
                continue
            if node.HasOwnProp("bytes") && node.bytes > this.ProbeByteLimit() && this.IsEmbeddedShape(node)
                carriers.Push(node)
        }
        for node in carriers
        {
            evidence := this.HistoryEvidenceFor(node)
            if evidence
                this.ApplyExpandedNode(node, evidence)
        }
    }


    CollectProbeCandidates(items, depth, out)
    {
        for node in items
        {
            if out.Length >= this.maxProbeCandidates
                return
            if node.folder
            {
                if depth < 3
                    this.CollectProbeCandidates(node.items, depth + 1, out)
            }
            else if node.HasOwnProp("path") && node.path != ""
            {
                this.nodeDepth[node] := depth
                out.Push(node)
            }
        }
    }

    ; 后缀规则来自 [renameExt]；只接受目标是压缩包格式的规则，且只用于预览尝试。

    SuffixRuleFor(node)
    {
        if node.folder
            return ""
        name := node.HasOwnProp("path") && node.path != "" ? RegExReplace(node.path, "^.*[\\/]", "") : node.name
        rule := this.zip.FindExtensionRename(name, this.zip.renameExtMap)
        if rule && this.zip.IsArchiveExt(rule.target)
            return rule
        return ""
    }


    ProbeKey(node)
    {
        archivePath := node.HasOwnProp("archivePath") && node.archivePath ? node.archivePath : this.path
        return StrLower(archivePath) Chr(10) (node.HasOwnProp("path") ? node.path : node.name)
    }


    SendProgress(stage, done, total, finished, detail := "")
    {
        this.ProbeLog("progress " stage " " done "/" total " " (finished ? "final" : "active") " " detail)
        try this.connection.Send("progress", stage, String(done), String(total), finished ? "1" : "0", detail)
        this.ProbeLog("progress sent")
    }

    ; 大文件探测的真实进度：有总量时报已处理字节，没有总量时只报活动状态。

    SetProbePhase(label, node)
    {
        this.probeProgressLabel := label "：" (node.HasOwnProp("name") ? node.name : "候选")
        this.probeProgressTick := 0
        this.probeActivityTick := 0
    }


    ProbeBytes(done, total)
    {
        label := this.probeProgressLabel
        if label = ""
            return
        now := A_TickCount
        if total > 0
        {
            if done < total && now - this.probeProgressTick < 120
                return
            this.probeProgressTick := now
            try this.connection.Send("progress", label, String(Min(done, total)), String(total), "0", "bytes")
        }
        else
        {
            if now - this.probeActivityTick < 400
                return
            this.probeActivityTick := now
            try this.connection.Send("progress", label, "0", "0", "0", "activity")
        }
    }


    ProbeLog(text)
    {
        if EnvGet("SMARTZIP_PREVIEW_DEBUG") != "1"
            return
        try FileAppend(A_Now " tick=" A_TickCount " pid=" DllCall("GetCurrentProcessId", "UInt") " serial=" this.probeSerial " " text "`n",
            A_Temp "\SmartZip-preview-probe.log", "UTF-8")
    }


    SendProbeDone(text)
    {
        this.probeActive := false
        this.SendProgress("预览检查完成", "0", "0", true, text)
    }


    ProbeStep()
    {
        if !this.probeActive
            return
        ; 阶段 0：加密包打开时先取密码（密码库 -> 解锁 -> 手动输入），每步只试一条候选，
        ; 与普通探测共用主循环，界面可刷新、可取消。
        if this.probeStage = 0
        {
            this.PasswordStep()
            return
        }
        if this.probeIndex >= this.probeNodes.Length
        {
            if this.probeStage = 1
                this.BeginStage2()
            else
                this.FinishProbe()
            return
        }
        node := this.probeNodes[this.probeIndex + 1]
        this.probeIndex++
        this.probeStepSerial := this.probeSerial
        this.probeAbort := false
        this.probeAbortMsg := ""
        this.ProbeLog("step begin " node.name)
        key := this.ProbeKey(node)
        isSuffix := this.SuffixRuleFor(node) ? true : false
        this.ProbeLog("step flags suffix=" (isSuffix ? 1 : 0) " archive=" (this.IsArchiveNode(node) ? 1 : 0))
        label := this.probeStage = 1 ? "正在按后缀规则尝试嵌套"
            : isSuffix && !this.suffixTried.Has(key) ? "正在按后缀规则尝试嵌套"
            : this.IsArchiveNode(node) ? "正在展开嵌套压缩包"
            : this.IsEmbeddedCandidate(node) ? "正在识别内藏压缩包" : "正在检查候选文件"
        this.SendProgress(label "：" node.name, this.probeIndex - 1, this.probeNodes.Length, false)
        this.SetProbePhase(label, node)
        ; 测试用慢速档：只由环境变量启用，方便截取阶段提示；生产默认不等待。
        delay := EnvGet("SMARTZIP_PREVIEW_STEP_DELAY")
        if (delay != "" && Integer(delay) > 0)
            Sleep(Integer(delay))
        depth := this.nodeDepth.Has(node) ? this.nodeDepth[node] : 1
        expanded := ""
        tempStart := this.previewTempDirs.Length
        if depth > 4 || this.nestedCount >= this.maxNested
        {
            this.probeLimit++
            ; 无论候选是内藏形状还是普通嵌套包，只要因上限没检查就写明对象。
            if this.embeddedAuto && this.IsEmbeddedShape(node)
                this.NoteEmbeddedSkip("limit", node)
            ; 只有本来会走内藏检查的候选才计入内藏未检查，避免把后缀/嵌套阶段的上限算进来。
            if this.embeddedAuto && !isSuffix && !this.IsArchiveNode(node) && this.IsEmbeddedShape(node)
            {
                this.probeEmbeddedExamined++
                this.probeEmbeddedLimitSkipped++
            }
        }
        else if this.probeStage = 1 || (isSuffix && !this.suffixTried.Has(key))
        {
            this.suffixTried[key] := true
            this.suffixFail := ""
            this.suffixMaterialized := ""
            expanded := this.TrySuffixExpand(node)
            suffixExpanded := expanded != ""
            ; 后缀规则只负责按改名后的格式尝试列出目录；成功后也继续按内容扫内藏签名，
            ; 尽量不漏掉「改名后展开、里面还套着内藏包」的候选，并复用已解出的临时文件。
            ; 后缀规则失败但属于可兜底原因时同样尝试，别让伪装载体被后缀阶段吞掉。
            suffixFallback := !suffixExpanded && this.suffixFail != "" && this.suffixFail != "norule"
                && this.suffixFail != "size" && this.suffixFail != "limit"
                && this.suffixFail != "cancel" && this.suffixFail != "locked"
            if !this.probeAbort && this.probeSerial = this.probeStepSerial && this.embeddedAuto
                && (suffixExpanded || (suffixFallback && this.IsEmbeddedShape(node)))
            {
                ; 后缀规则已展开说明内容本身就是压缩包，不再受“纯文本/过小”形状过滤限制。
                if this.IsEmbeddedCandidate(node, suffixExpanded)
                {
                    prepared := this.suffixMaterialized
                    label := "正在识别内藏压缩包"
                    this.SetProbePhase(label, node)
                    embeddedExpanded := this.TryEmbeddedExpand(node, prepared, suffixExpanded, prepared != "")
                    if embeddedExpanded
                        expanded := embeddedExpanded
                }
                else
                {
                    this.probeEmbeddedExamined++
                    this.probeEmbeddedBudgetSkipped++
                    this.NoteEmbeddedSkip("budget", node)
                }
            }
        }
        else if this.IsArchiveNode(node)
        {
            expanded := this.TryDirectExpand(node)
            ; 后缀看似压缩包但 7-Zip 读不出来（例如前置数据 + ZIP 的复合文件）时，
            ; 继续按内容做内藏签名探测，尽量都扫一下；加密/体积/上限/取消等已有原因的不重复尝试。
            directFallback := !expanded && (this.directFail = "unreadable" || this.directFail = "damaged")
            if directFallback && !this.probeAbort && this.probeSerial = this.probeStepSerial
                && this.embeddedAuto && this.IsEmbeddedShape(node)
            {
                if this.IsEmbeddedCandidate(node)
                {
                    label := "正在识别内藏压缩包"
                    this.SetProbePhase(label, node)
                    expanded := this.TryEmbeddedExpand(node)
                }
                else
                {
                    this.probeEmbeddedExamined++
                    this.probeEmbeddedBudgetSkipped++
                    this.NoteEmbeddedSkip("budget", node)
                }
            }
        }
        else if this.IsEmbeddedCandidate(node)
            expanded := this.TryEmbeddedExpand(node)
        else if this.embeddedAuto && this.IsEmbeddedShape(node)
        {
            this.probeEmbeddedExamined++
            this.probeEmbeddedBudgetSkipped++
            this.NoteEmbeddedSkip("budget", node)
        }
        if this.probeAbort || this.probeSerial != this.probeStepSerial
        {
            this.DiscardProbeTempDirs(tempStart)
            this.ProbeLog("step aborted at " node.name " msg=" this.probeAbortMsg)
            this.probeActive := false
            if this.passwordRowBusy
            {
                this.passwordRowBusy := false
                this.pwCancel := false
                this.TrySend("password", "0", "0", "0", "")
            }
            this.SendProgress("预览检查已取消", "0", "0", true, "")
            if this.embeddedAuto
                this.EmbeddedStatus("cancelled", "内藏压缩包识别已取消（切换视图或关闭预览）")
            return
        }
        this.probed[key] := true
        this.probeDone++
        if expanded
        {
            ; 历史视图只在后台给出内藏状态，不把探测节点写进只读的上次实际结果树。
            if !this.statusOnly
                this.ApplyExpandedNode(node, expanded)
            this.ProbeLog("add deeper")
            this.AddDeeperCandidates(node, expanded, depth + 1)
            this.ProbeLog("deeper done")
        }
        else
            this.DiscardProbeTempDirs(tempStart)
        ; 总条目可能在展开后增加，进度按当前真实候选数刷新。
        this.SendProgress(label, this.probeIndex, this.probeNodes.Length, false)
        if this.embeddedAuto
            this.EmbeddedStatus("scanning", this.EmbeddedStepText(label, this.probeIndex, this.probeNodes.Length))
    }


    BeginStage2()
    {
        nodes := []
        for node in this.stage1
            if !this.probed.Has(this.ProbeKey(node))
                nodes.Push(node)
        for node in this.stage2Initial
            if !this.probed.Has(this.ProbeKey(node))
                nodes.Push(node)
        this.probeStage := 2
        this.probeNodes := nodes
        this.probeIndex := 0
        if !this.probeNodes.Length
        {
            this.FinishProbe()
            return
        }
        if this.embeddedAuto
            this.EmbeddedStatus("scanning", this.EmbeddedScanText(2, 0, this.probeNodes.Length))
        this.SendProgress("正在识别内藏压缩包", 0, this.probeNodes.Length, false)
    }


    FinishProbe()
    {
        this.probeActive := false
        parts := []
        if this.probeSuffixOK
            parts.Push("按后缀规则展开 " this.probeSuffixOK " 个")
        if this.probeDirectOK
            parts.Push("展开嵌套 " this.probeDirectOK " 个")
        if this.probeEmbeddedOK
            parts.Push("识别内藏 " this.probeEmbeddedOK " 个")
        if this.probePasswordBlocked
            parts.Push("有加密内层需要密码")
        if this.probeSkipBig
            parts.Push("跳过 " this.probeSkipBig " 个较大文件")
        if this.probeDamaged
            parts.Push(this.probeDamaged " 个候选结构损坏")
        if this.probeLimit
            parts.Push("达到嵌套上限 " this.maxNested " 个")
        if this.probeDiskSkipped
            parts.Push("临时盘空间不足，跳过 " this.probeDiskSkipped " 个")
        if this.probeTruncated
            parts.Push("仅检查前 " this.maxProbeCandidates " 个候选")
        detail := parts.Length ? parts[1] : "未发现可继续展开的嵌套或内藏压缩包"
        for i, text in parts
            if i > 1
                detail .= "；" text
        this.SendProgress("预览检查完成", "0", "0", true, detail)
        this.SendEmbeddedResult()
        ; 记录本次实际展开好的树，下次打开预览直接复用，不再重复解析和扫描。
        this.WriteTreeCache()
        ; 只刷新提示区，不重建树，避免抢走用户选中、展开和滚动位置。
        ; 历史视图的 summary/detail/hint 属于上次实际结果，不能被探测摘要覆盖。
        if !this.statusOnly
        {
            if this.historyEvidenceUsed && !InStr(this.hint, "内藏层级来自")
                this.hint .= (this.hint ? "。" : "") this.historyEvidenceNote
            this.connection.Send("state", this.summary, this.detail, this.hint, this.viewMode, this.canView, this.canUnlock, this.canExtract)
        }
    }


    AddDeeperCandidates(node, expanded, depth)
    {
        if !IsObject(expanded)
            return
        if depth > 4 || this.nestedCount >= this.maxNested
            return
        found := []
        if !expanded.folder
        {
            ; 内层只有一个压缩包时 BuildExpandedNode 返回该文件本身，也必须继续递归探测。
            ; 同时把内藏形状的单个文件也入队：单文件套单文件的链条很像内藏压缩包，尽量都扫。
            if expanded.HasOwnProp("path") && expanded.path != ""
                && (this.SuffixRuleFor(expanded) || this.IsArchiveNode(expanded)
                    || (this.embeddedAuto && this.IsEmbeddedShape(expanded)))
                found.Push(expanded)
        }
        else if expanded.HasOwnProp("items")
            this.CollectDeeperCandidates(expanded.items, depth, found)
        for child in found
        {
            key := this.ProbeKey(child)
            if this.probed.Has(key) || this.QueueHas(child)
                continue
            this.nodeDepth[child] := depth
            if this.probeStage = 1
            {
                if this.stage2Initial.Length + this.stage1.Length >= this.maxProbeTotal
                {
                    this.probeTruncated := true
                    continue
                }
                this.stage2Initial.Push(child)
            }
            else
            {
                if this.probeNodes.Length >= this.maxProbeTotal
                {
                    this.probeTruncated := true
                    continue
                }
                this.probeNodes.Push(child)
            }
        }
    }


    CollectDeeperCandidates(items, depth, out)
    {
        for child in items
        {
            if child.folder
            {
                if depth < 3
                    this.CollectDeeperCandidates(child.items, depth + 1, out)
            }
            else if child.HasOwnProp("path") && child.path != ""
                && (this.SuffixRuleFor(child) || this.IsArchiveNode(child)
                    || (this.embeddedAuto && this.IsEmbeddedShape(child)))
                out.Push(child)
        }
    }


    QueueHas(node)
    {
        for item in this.probeNodes
            if ObjPtr(item) = ObjPtr(node)
                return true
        for item in this.stage1
            if ObjPtr(item) = ObjPtr(node)
                return true
        for item in this.stage2Initial
            if ObjPtr(item) = ObjPtr(node)
                return true
        return false
    }


    NewProbeTempDir(label)
    {
        dir := A_Temp "\SmartZip-nested-" label "-" DllCall("GetCurrentProcessId", "UInt") "-" A_TickCount "-" this.nestedCount
        this.EnsureDir(dir, "预览临时文件夹")
        this.previewTempDirs.Push(dir)
        return dir
    }


    DiscardProbeTempDirs(startIndex)
    {
        while this.previewTempDirs.Length > startIndex
        {
            dir := this.previewTempDirs.Pop()
            try DirDelete(dir, 1)
        }
    }


    CreateProbeAlias(path, targetExt)
    {
        SplitPath(path, , , , &nameNoExt)
        dir := this.NewProbeTempDir("alias")
        alias := RTrim(dir, "\") "\" nameNoExt "." targetExt
        try
        {
            if !this.zip.CreateHardLink(alias, path)
                FileCopy(path, alias)
        }
        catch
        {
        }
        if !FileExist(alias)
            throw Error("无法为后缀规则创建预览临时文件。")
        return alias
    }

    ; 解出候选还要在 TEMP 写一份临时文件；按候选大小加 256 MB 余量核对磁盘预算。

    ProbeExtractBudgetBytes(node)
    {
        if !node.HasOwnProp("bytes") || node.bytes <= 0
            return 0
        return node.bytes + 268435456
    }

    ; 只按 1 MB 分块读写，内存占用不随文件增大；但解出/切片会写入 TEMP，
    ; 空间不足时直接停下并在状态里写明对象、体积和剩余空间，避免写满磁盘。

    ProbeDiskBudget(bytes, node, label)
    {
        if bytes <= 0
            return true
        try freeMB := DriveGetSpaceFree(A_Temp)
        catch
            return true
        ; 测试用：用环境变量模拟小容量临时盘，验证空间不足时的状态文案。
        overrideMB := EnvGet("SMARTZIP_PREVIEW_DISK_FREE_MB")
        if (overrideMB != "")
            freeMB := Integer(overrideMB)
        neededMB := Ceil(bytes / 1048576) + 256
        if freeMB >= neededMB
            return true
        this.probeDiskSkipped++
        if IsObject(node) && this.embeddedAuto && this.IsEmbeddedShape(node)
        {
            ; 同一个候选在后缀阶段和内藏兜底各查一次磁盘时只算一次未检查。
            if this.NoteEmbeddedSkip("disk", node, label "需要约 " this.zip.SizeText(bytes)
                " 临时空间，临时盘只剩 " this.zip.SizeText(freeMB * 1048576))
                this.probeEmbeddedDiskSkipped++
        }
        return false
    }


    MaterializeProbeEntry(srcArchive, entryPath, timeout := 15, budgetBytes := 0, node := "")
    {
        if entryPath = ""
            return ""
        if budgetBytes > 0 && !this.ProbeDiskBudget(budgetBytes, node, "解出候选")
            return ""
        meta := this.PolyglotEntry(srcArchive, entryPath)
        if meta && (meta.encrypted || meta.method != 0) && this.ArchivePassword(srcArchive) = ""
        {
            this.NotePassword()
            return ""
        }
        try return this.ExtractNestedArchive(srcArchive, entryPath, timeout, ObjBindMethod(this, "ProbeCancelled"),
            ObjBindMethod(this, "ProbeBytes"))
        catch
            return ""
    }


    NotePassword(text := "")
    {
        this.probePasswordBlocked++
        this.hint := text != "" ? text : "部分内层或内藏压缩包已加密，输入密码后可预览内层。"
    }


    ProbeCancelled()
    {
        if !this.probeActive || this.probeSerial != this.probeStepSerial || this.probeAbort
            return true
        return this.PollControl()
    }

    ; 阻塞步骤期间非阻塞读界面消息：控制类消息让当前步骤立即取消，其余留到主循环再处理。

    ApplyExpandedNode(oldNode, expanded)
    {
        this.ProbeLog("apply start")
        loc := ""
        for model in [this.source, this.output]
        {
            if !IsObject(model)
                continue
            loc := this.FindNodeLocation(model.items, oldNode)
            if loc
                break
        }
        this.ProbeLog("apply loc=" (loc ? "yes" : "no"))
        if !loc
            return
        loc.items[loc.index] := expanded
        this.SendNodeReplacement(oldNode, expanded, loc)
        this.ProbeLog("apply done")
    }


    FindNodeLocation(items, target)
    {
        for index, node in items
        {
            if ObjPtr(node) = ObjPtr(target)
                return { items: items, index: index }
            if node.folder
            {
                loc := this.FindNodeLocation(node.items, target)
                if loc
                    return loc
            }
        }
        return ""
    }


    SendNodeReplacement(oldNode, newNode, loc)
    {
        if !this.nodeIds.Has(oldNode)
            return
        oldId := this.nodeIds[oldNode]
        parentId := this.nodeParents.Has(oldNode) ? this.nodeParents[oldNode] : "0"
        this.nodeIds.Delete(oldNode)
        this.nodeParents.Delete(oldNode)
        if this.nodeRefs.Has(oldId)
            this.nodeRefs.Delete(oldId)
        if this.pending.Has(oldId)
            this.pending.Delete(oldId)
        fields := ["update", parentId, oldId]
        newId := this.AppendNodeFields(fields, newNode, parentId)
        this.nodeRefs[newId] := { items: loc.items, index: loc.index, node: newNode }
        this.ProbeLog("send update parent=" parentId " replace=" oldId " -> " newId)
        try this.connection.Send(fields*)
        this.ProbeLog("update sent")
    }


    AppendNodeFields(fields, node, parentId)
    {
        id := String(++this.nodeSerial)
        expandable := node.folder && node.items.Length
        isArchive := !node.folder && this.viewMode = 1 && this.IsArchiveNode(node)
        type := expandable ? "folder" : isArchive ? "archive" : "leaf"
        entryPath := this.viewMode = 3 ? "" : node.HasOwnProp("path") ? node.path : ""
        archivePath := this.viewMode = 3 ? "" : node.HasOwnProp("archivePath") ? node.archivePath : ""
        size := node.HasOwnProp("bytes") ? node.bytes : 0
        time := node.HasOwnProp("time") ? node.time : ""
        fields.Push(id, type, node.folder ? node.name "\" : node.name, entryPath, archivePath, size, time)
        this.nodeIds[node] := id
        this.nodeParents[node] := parentId
        if expandable
            this.pending[id] := node.items
        return id
    }
