    AbortProbe()
    {
        this.previewFlowState := "cancelled"
        this.previewFlowNote := "已停止探测"
        try this.WritePreviewFlow()
        this.ProbeLog("abort probe serial " this.probeSerial " view=" this.viewMode)
        this.probeSerial++
        this.probeActive := false
        this.probeAbort := false
        this.probeNodes := []
    }


    StartProbe()
    {
        this.AbortProbe()
        this.probeActive := false
        this.statusOnly := this.viewMode = 3
        ; 预览展开树缓存命中：直接显示上次解析好的内层结构，不重新解析/扫描/走密码阶段。
        if this.cacheTreeUsed && this.cacheTreeView = this.viewMode
        {
            when := this.cacheTreeTime != "" ? this.cacheTreeTime : LocTr("上次")
            this.EmbeddedStatus(this.cacheTreeState, LocTrFormat("来自预览缓存（{1}）：{2}", when, this.cacheTreeText))
            this.SendProbeDone(LocTr("内层结构来自预览缓存"))
            return
        }
        if (this.viewMode = 1 || this.viewMode = 2) && this.TryApplyCachedTree(this.viewMode)
        {
            this.ShowTree()
            this.SendProbeDone(LocTr("内层结构来自预览缓存"))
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
            this.EmbeddedStatus("unavailable", LocTr("无法读取压缩包目录，本次未扫描内藏压缩包"))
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
            this.EmbeddedStatus("unavailable", LocTr("没有可扫描的包内目录，本次未扫描内藏压缩包"))
            return
        }
        if !this.previewAutoProbe
        {
            this.EmbeddedStatus("skipped", LocTr("预览后台自动探测已关闭（设置 → 解压设置 → 预览设置）"))
            this.previewFlowState := "done"
            this.previewFlowNote := "自动探测已关闭"
            this.WritePreviewFlow()
            this.SendProbeDone(LocTr("已关闭预览后台自动探测"))
            return
        }
        items := model.items
        ; 预计结构尊重现有嵌套开关；包内目录是用户主动查看，仍然渐进探测。
        if this.viewMode != 2 && items.Length = 1
        {
            if (items[1].folder && !this.nestingMuilt) || (!items[1].folder && !this.nesting)
            {
                if this.embeddedAuto
                    this.EmbeddedStatus("skipped", LocTr("已按当前嵌套设置跳过自动展开，本次未扫描内藏压缩包"))
                else
                    this.EmbeddedStatus("disabled", this.EmbeddedDisabledText())
                this.SendProbeDone(LocTr("已按当前嵌套设置跳过自动展开"))
                return
            }
        }
        this.probed := Map(), this.nodeDepth := Map()
        this.probeNote := ""
        this.probeTruncated := false
        this.probeDirectOK := this.probeEmbeddedOK := 0
        this.probePasswordBlocked := this.probeSkipBig := this.probeDamaged := this.probeLimit := 0
        this.probeDone := 0
        this.embeddedProbes := 0
        this.probeEmbeddedFound := 0
        this.probeEmbeddedSizeSkipped := 0
        this.probeEmbeddedBudgetSkipped := 0
        this.probeEmbeddedLimitSkipped := 0
        this.probeEmbeddedPasswordSkipped := 0
        this.probeEmbeddedDamagedSkipped := 0
        this.probeEmbeddedTimeoutSkipped := 0
        this.probeEmbeddedExtractFailed := 0
        this.probeEmbeddedAuthFailed := 0
        this.probeEmbeddedUnreadable := 0
        this.probeEmbeddedExamined := 0
        this.probeEmbeddedChecked := 0
        this.probeEmbeddedDiskSkipped := 0
        this.lastMaterializeKind := ""
        this.lastMaterializeDetail := ""
        this.lastExtractKind := ""
        this.lastExtractDetail := ""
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
                this.EmbeddedStatus("none", LocTr("未发现内藏压缩包"))
            else
                this.EmbeddedStatus("disabled", this.EmbeddedDisabledText())
            this.SendProbeDone(LocTr("没有可继续展开的嵌套压缩包"))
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
                    if !InStr(this.hint, "密码") && !InStr(this.hint, "password")
                        this.hint .= (this.hint ? " " : "") LocTr("部分内藏候选已加密，输入密码后可重新探测。")
                    text := this.passwordNotice != "" ? this.passwordNotice : LocTr("部分内藏候选已加密：请输入密码后重新探测。")
                    this.ShowPasswordEntry(text)
                    try this.connection.Send("state", this.summary, this.detail, this.hint, this.viewMode, this.canView, this.canUnlock, this.canExtract)
                    break
                }
            }
        }
        this.probeStage := 2
        this.probeNodes := candidates
        this.probeIndex := 0
        this.probeActive := true
        this.ProbeLog("start probe view=" this.viewMode " stage=" this.probeStage " nodes=" this.probeNodes.Length)
        if this.embeddedAuto
            this.EmbeddedStatus("scanning", this.EmbeddedScanText(this.probeStage, 0, this.probeNodes.Length))
        else
            this.EmbeddedStatus("disabled", this.EmbeddedDisabledText())
        this.previewFlowState := "running"
        this.previewFlowNote := "阶段 " this.probeStage " · 候选 " this.probeNodes.Length
        this.WritePreviewFlow()
        this.SendProgress(LocTr("正在识别内藏压缩包"), 0, this.probeNodes.Length, false)
    }

    ; 内藏识别状态与阶段/结果共用同一套探测回调，不另起扫描。

    EmbeddedStatus(state, text)
    {
        this.embeddedState := state
        this.embeddedStatusText := text
        if state = "found" || state = "none" || state = "history" || state = "partial"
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
        return EmbeddedProbeReasonLong(item.kind, item.HasOwnProp("detail") ? item.detail : "")
    }

    ; 状态栏的「原因 + 对象」文字：由 PreviewProbePolicy 统一生成，最多列 3 个对象示例，
    ; 其余只说明未逐一列出，避免重复计数。

    EmbeddedSkipBriefReason(item)
    {
        return EmbeddedSkipDetailBrief(item)
    }

    ; 内藏状态里展示的未检查分类：把通用嵌套上限/超大/损坏计数并入，
    ; 否则达到嵌套上限时仍写成「未发现内藏压缩包」。
    EmbeddedSkipCounts()
    {
        limit := this.probeEmbeddedLimitSkipped
        if this.HasOwnProp("probeLimit") && this.probeLimit > limit
            limit := this.probeLimit
        size := this.probeEmbeddedSizeSkipped
        if this.HasOwnProp("probeSkipBig") && this.probeSkipBig > size
            size := this.probeSkipBig
        damaged := this.probeEmbeddedDamagedSkipped
        if this.HasOwnProp("probeDamaged") && this.probeDamaged > damaged
            damaged := this.probeDamaged
        return Map(
            "encrypted", this.probeEmbeddedPasswordSkipped
            , "size", size
            , "limit", limit
            , "budget", this.probeEmbeddedBudgetSkipped
            , "damaged", damaged
            , "disk", this.probeEmbeddedDiskSkipped
            , "timeout", this.probeEmbeddedTimeoutSkipped
            , "extract", this.probeEmbeddedExtractFailed
            , "auth", this.probeEmbeddedAuthFailed
            , "unreadable", this.probeEmbeddedUnreadable)
    }


    EmbeddedSkipText()
    {
        return EmbeddedSkipStatusSuffix(this.embeddedSkipDetails, this.EmbeddedSkipCounts(),
            Map("truncated", this.HasOwnProp("probeTruncated") ? this.probeTruncated : false
                , "maxCandidates", this.maxProbeCandidates),
            ObjBindMethod(this.zip, "SizeText"))
    }


    EmbeddedDisabledText()
    {
        return LocTr("内藏识别已关闭（设置 → 自动识别），本次未扫描")
    }


    EmbeddedScanText(stage, done, total)
    {
        return LocIsEnglish() ? "Checking embedded archives… (" done "/" total ")" : "正在检查内藏压缩包…（第 " done "/" total " 个候选）"
    }

    ; 中途状态跟随当前步骤的真实类型，避免把「展开嵌套」说成「识别内藏」。

    EmbeddedStepText(label, done, total)
    {
        if InStr(label, "内藏") || InStr(label, "embedded") || InStr(label, "Embedded")
            return LocIsEnglish() ? "Checking embedded archives… (" done "/" total ")" : "正在检查内藏压缩包…（第 " done "/" total " 个候选）"
        if InStr(label, "展开嵌套") || InStr(label, "Expanding nested")
            return LocIsEnglish() ? "Expanding nested archives… (" done "/" total ")" : "正在展开嵌套压缩包…（第 " done "/" total " 个候选）"
        return LocIsEnglish() ? "Checking embedded candidates… (" done "/" total ")" : "正在检查内藏候选…（第 " done "/" total " 个候选）"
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
        ; 分类计数：内藏候选自身跳过原因 + 通用探测上限/超大/损坏/截断计数。
        counts := this.EmbeddedSkipCounts()
        skipTotal := 0
        for kind, n in counts
            skipTotal += n
        truncated := this.HasOwnProp("probeTruncated") && this.probeTruncated
        ; 只有嵌套上限/体积/损坏/截断属于「没有检查完整」的结构性原因，才改变基础文案；
        ; 预算/超时等仍沿用「已检查 N 个候选，未发现…」+ 未检查分类后缀。
        partial := truncated || (counts.Has("limit") && counts["limit"] > 0)
            || (counts.Has("size") && counts["size"] > 0)
            || (counts.Has("damaged") && counts["damaged"] > 0)
        examined := this.probeEmbeddedExamined
        checkedCount := this.probeEmbeddedChecked
        state := this.probeEmbeddedFound > 0 ? "found" : partial ? "partial" : "none"
        text := ""
        if this.probeEmbeddedFound > 0
            text := Format(LocTr("已检查 {1} 个候选，发现 {2} 个内藏压缩包"), checkedCount, this.probeEmbeddedFound)
        else if partial
        {
            if checkedCount > 0
                text := Format(LocTr("已检查 {1} 个候选，仍有候选未检查"), checkedCount)
            else
                text := LocTr("内藏压缩包未完全检查")
        }
        else if checkedCount = 0 && examined > 0
            text := LocTr("本次没有实际检查内藏候选")
        else if checkedCount = 0 && examined = 0
            text := LocTr("未发现内藏压缩包")
        else
            text := Format(LocTr("已检查 {1} 个候选，未发现内藏压缩包"), checkedCount)
        ; 分类计数 + 最多 3 个对象示例；不再重复写总数或「其余 N 个候选未完成检查」。
        suffix := EmbeddedSkipStatusSuffix(this.embeddedSkipDetails, counts,
            Map("truncated", truncated, "maxCandidates", this.maxProbeCandidates
                , "foundPending", this.probeEmbeddedFound > this.probeEmbeddedOK ? this.probeEmbeddedFound - this.probeEmbeddedOK : 0),
            ObjBindMethod(this.zip, "SizeText"))
        text .= suffix
        ; 密码来源写进最终状态，命中密码后重新探测的结果能看出用的是哪来的密码。
        if this.password != "" && this.passwordSource != ""
            text .= (LocIsEnglish() ? "; " : "；") LocTr(this.passwordSource = "library" ? "密码来自密码库" : "密码由你输入")
        if this.HasEncryptedSkip()
        {
            ; 只有外层也还没解锁、并且已经走过/跳过密码库时才给手动入口；
            ; 内层失败的手动入口由解锁过程自己发出，避免自动成功后残留等待按钮。
            if this.password = "" && this.passwordSkipped
            {
                this.canUnlock := true
                if !InStr(this.hint, "密码") && !InStr(this.hint, "password")
                    this.hint .= (this.hint ? " " : "") LocTr("部分内藏候选已加密，输入密码后可重新探测。")
                text := this.passwordNotice != "" ? this.passwordNotice : LocTr("部分内藏候选仍加密：请输入密码后重试。")
                this.ShowPasswordEntry(text)
            }
            if this.probeEmbeddedFound = 0
                text .= (LocIsEnglish() ? "; " : "；") LocTr("输入密码后可重新检查")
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
        if !items.Length || out.Length >= this.maxProbeCandidates
            return
        files := [], folders := []
        for node in items
        {
            if node.folder
                folders.Push(node)
            else if node.HasOwnProp("path") && node.path != ""
                files.Push(node)
        }
        ; 嵌套/内藏探测只针对「单一顶层文件」：或包内只有一层包装文件夹、其中仅有一个文件。
        ; 普通文件夹里的大量实际产物文件不再逐个扫描；分卷组仍按一个压缩包处理。
        if files.Length = 1 && folders.Length = 0
        {
            this.nodeDepth[files[1]] := depth
            out.Push(files[1])
            return
        }
        if files.Length = 0 && folders.Length = 1 && depth < 3
        {
            folder := folders[1]
            if folder.items.Length = 1
                this.CollectProbeCandidates(folder.items, depth + 1, out)
            return
        }
        for node in this.VolumeGroupCandidates(files)
        {
            if out.Length >= this.maxProbeCandidates
                return
            this.nodeDepth[node] := depth
            out.Push(node)
        }
    }

    ; 分卷文件名归组：partN.rar / 名称.zip.001 / 名称.z01+名称.zip / 旧式 rar .r00+.rar。

    VolumeGroupKey(name)
    {
        if RegExMatch(name, "i)^(.*)\.part(\d+)\.rar$", &m)
            return "rar-part|" StrLower(m[1])
        if RegExMatch(name, "i)^(.*)\.(0\d{2,})$", &m)
            return "numeric|" StrLower(m[1])
        if RegExMatch(name, "i)^(.*)\.z(\d+)$", &m)
            return "zip-split|" StrLower(m[1]) ".zip"
        if RegExMatch(name, "i)^(.*)\.zip$")
            return "zip-split|" StrLower(name)
        if RegExMatch(name, "i)^(.*)\.([r-z])(\d\d)$", &m)
            return "rar-old|" StrLower(m[1]) ".rar"
        if RegExMatch(name, "i)^(.*)\.rar$")
            return "rar-old|" StrLower(name)
        return ""
    }

    VolumeGroupCandidates(files)
    {
        groups := Map()
        for node in files
        {
            name := node.HasOwnProp("name") ? node.name : node.path
            key := this.VolumeGroupKey(name)
            if key = ""
                continue
            if !groups.Has(key)
                groups[key] := []
            groups[key].Push(node)
        }
        result := []
        for key, nodes in groups
            if nodes.Length >= 2
                for node in nodes
                    result.Push(node)
        return result
    }

    ; 后缀规则来自 [renameExt]；只接受目标是压缩包格式的规则，且只用于预览尝试。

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
        this.probeProgressLabel := label (LocIsEnglish() ? ": " : "：") (node.HasOwnProp("name") ? node.name : LocTr("候选"))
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
            this.PreviewSessionRun("preview-password")
            return
        }
        if this.probeIndex >= this.probeNodes.Length
        {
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
        this.ProbeLog("step flags archive=" (this.IsArchiveNode(node) ? 1 : 0))
        label := this.IsArchiveNode(node) ? LocTr("正在展开嵌套压缩包")
            : this.IsEmbeddedCandidate(node) ? LocTr("正在识别内藏压缩包") : LocTr("正在检查候选文件")
        this.SendProgress(label (LocIsEnglish() ? ": " : "：") node.name, this.probeIndex - 1, this.probeNodes.Length, false)
        this.SetProbePhase(label, node)
        ; 测试用慢速档：只由环境变量启用，方便截取阶段提示；生产默认不等待。
        delay := EnvGet("SMARTZIP_PREVIEW_STEP_DELAY")
        if (delay != "" && Integer(delay) > 0)
            Sleep(Integer(delay))
        depth := this.nodeDepth.Has(node) ? this.nodeDepth[node] : 1
        tempStart := this.previewTempDirs.Length
        this.previewFlowNode := node.name
        this.previewFlowNote := label " · 候选 " this.probeIndex "/" this.probeNodes.Length
        this.previewFlowState := "running"
        frame := { node: node, key: key, depth: depth, expanded: "",
            tempStart: tempStart, branch: "", stop: false, serial: this.probeStepSerial, embeddedTried: false }
        this.BuildPreviewProbePipeline().Run(this, frame)
        expanded := frame.expanded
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
                this.EmbeddedStatus("cancelled", LocTr("内藏压缩包识别已取消（切换视图或关闭预览）"))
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


    FinishProbe()
    {
        this.probeActive := false
        this.previewFlowState := "done"
        this.previewFlowNote := "探测完成 · 候选 " this.probeNodes.Length
        try this.WritePreviewFlow()
        parts := []
        if this.probeDirectOK
            parts.Push(Format(LocTr("展开嵌套 {1} 个"), this.probeDirectOK))
        if this.probeEmbeddedOK
            parts.Push(Format(LocTr("识别内藏 {1} 个"), this.probeEmbeddedOK))
        if this.probePasswordBlocked
            parts.Push(LocTr("有加密内层需要密码"))
        if this.probeSkipBig
            parts.Push(Format(LocTr("跳过 {1} 个较大文件"), this.probeSkipBig))
        if this.probeDamaged
            parts.Push(Format(LocTr("{1} 个候选结构损坏"), this.probeDamaged))
        if this.probeLimit
            parts.Push(Format(LocTr("达到嵌套上限（上限 {1} 个）"), this.maxNested))
        if this.probeDiskSkipped
            parts.Push(Format(LocTr("临时盘空间不足，跳过 {1} 个"), this.probeDiskSkipped))
        if this.probeTruncated
            parts.Push(Format(LocTr("仅检查前 {1} 个候选"), this.maxProbeCandidates))
        detail := parts.Length ? parts[1] : LocTr("未发现可继续展开的嵌套或内藏压缩包")
        for i, text in parts
            if i > 1
                detail .= (LocIsEnglish() ? "; " : "；") text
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
            ; 越限/截断/跳过摘要也写进主提示区（progress detail 在界面里不会常驻显示）。
            if (this.probeLimit || this.probeSkipBig || this.probeDamaged || this.probeTruncated)
                && detail != ""
                && !InStr(this.hint, detail)
                this.hint .= (this.hint ? " " : "") LocTr("本次预览未完全展开：") detail
            this.connection.Send("state", this.summary, this.detail, this.hint, this.viewMode, this.canView, this.canUnlock, this.canExtract)
        }
    }


    AddDeeperCandidates(node, expanded, depth)
    {
        if !IsObject(expanded)
            return
        found := []
        if !expanded.folder
        {
            ; 内层只有一个压缩包时 BuildExpandedNode 返回该文件本身，也必须继续递归探测。
            ; 同时把内藏形状的单个文件也入队：单文件套单文件的链条很像内藏压缩包，尽量都扫。
            if expanded.HasOwnProp("path") && expanded.path != ""
                && (this.IsArchiveNode(expanded)
                    || (this.embeddedAuto && this.IsEmbeddedShape(expanded)))
                found.Push(expanded)
        }
        else if expanded.HasOwnProp("items")
            this.CollectDeeperCandidates(expanded.items, depth, found)
        ; 达到嵌套上限时不再入队，但必须记入越限计数并给出对象，否则状态仍写成「未发现」。
        if depth > 4 || this.nestedCount >= this.maxNested
        {
            for child in found
            {
                key := this.ProbeKey(child)
                if this.probed.Has(key) || this.QueueHas(child)
                    continue
                this.probeLimit++
                if this.embeddedAuto
                    this.NoteEmbeddedSkip("limit", child)
                if this.embeddedAuto && !this.IsArchiveNode(child) && this.IsEmbeddedShape(child)
                {
                    this.probeEmbeddedExamined++
                    this.probeEmbeddedLimitSkipped++
                }
            }
            return
        }
        for child in found
        {
            key := this.ProbeKey(child)
            if this.probed.Has(key) || this.QueueHas(child)
                continue
            this.nodeDepth[child] := depth
            if this.probeNodes.Length >= this.maxProbeTotal
            {
                this.probeTruncated := true
                continue
            }
            this.probeNodes.Push(child)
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
                && (this.IsArchiveNode(child)
                    || (this.embeddedAuto && this.IsEmbeddedShape(child)))
                out.Push(child)
        }
    }


    QueueHas(node)
    {
        for item in this.probeNodes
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
        this.lastMaterializeKind := ""
        this.lastMaterializeDetail := ""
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
        catch as err
        {
            kind := this.HasOwnProp("lastExtractKind") ? this.lastExtractKind : ""
            this.lastMaterializeKind := kind != "" && kind != "cancelled" ? kind : "extract"
            this.lastMaterializeDetail := this.lastExtractDetail != "" ? this.lastExtractDetail : err.Message
            return ""
        }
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
        nestedArchive := expandable && node.HasOwnProp("nestedArchive") && node.nestedArchive
        isArchive := !node.folder && this.viewMode != 3 && this.IsArchiveNode(node)
        type := expandable ? (nestedArchive ? "nested" : "folder") : isArchive ? "archive" : "leaf"
        entryPath := this.viewMode = 3 ? "" : node.HasOwnProp("path") ? node.path : ""
        archivePath := this.viewMode = 3 ? "" : node.HasOwnProp("archivePath") ? node.archivePath : ""
        size := node.HasOwnProp("bytes") ? node.bytes : 0
        time := node.HasOwnProp("time") ? node.time : ""
        nestedPassword := nestedArchive && node.HasOwnProp("nestedPassword") ? node.nestedPassword : ""
        fields.Push(id, type, node.folder && !nestedArchive ? node.name "\" : node.name, entryPath, archivePath, size, time, nestedPassword)
        this.nodeIds[node] := id
        this.nodeParents[node] := parentId
        if expandable
            this.pending[id] := node.items
        return id
    }
