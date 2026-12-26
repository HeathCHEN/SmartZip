    ; 预览节点探测：注册式步骤 + 洋葱回溯（与主解压 Pipeline 同一套引擎）。
    ; 每个候选节点的策略选择由 when 谓词决定；cleanup 是 up 步骤，确保
    ; 失败/取消时把本次探测产生的临时切片/别名目录清掉，成功展开时保留临时目录给树使用。
    BuildPreviewProbePipeline()
    {
        p := Pipeline("preview-probe")
        p.Add("depth-guard", 5, "PreviewProbe_DepthGuard", "", "PreviewProbe_Always")
        p.Add("suffix-expand", 10, "PreviewProbe_Suffix", "", "PreviewProbe_WhenSuffix")
        p.Add("direct-expand", 20, "PreviewProbe_Direct", "", "PreviewProbe_WhenDirect")
        p.Add("embedded-expand", 30, "PreviewProbe_Embedded", "", "PreviewProbe_WhenEmbedded")
        p.Add("probe-cleanup", 40, "", "PreviewProbe_CleanupUp", "PreviewProbe_Always")
        return p
    }

    PreviewProbe_Always(frame) => true
    PreviewProbe_WhenSuffix(frame) => (!frame.stop && (this.probeStage = 1 || (frame.isSuffix && !this.suffixTried.Has(frame.key)))) ? true : false
    PreviewProbe_WhenDirect(frame) => (!frame.stop && frame.branch = "" && this.IsArchiveNode(frame.node)) ? true : false
    PreviewProbe_WhenEmbedded(frame) => (!frame.stop && frame.branch = "" && !this.IsArchiveNode(frame.node)) ? true : false

    PreviewProbe_DepthGuard(frame)
    {
        node := frame.node
        if frame.depth > 4 || this.nestedCount >= this.maxNested
        {
            this.probeLimit++
            if this.embeddedAuto && this.IsEmbeddedShape(node)
                this.NoteEmbeddedSkip("limit", node)
            if this.embeddedAuto && !frame.isSuffix && !this.IsArchiveNode(node) && this.IsEmbeddedShape(node)
            {
                this.probeEmbeddedExamined++
                this.probeEmbeddedLimitSkipped++
            }
            frame.stop := true
        }
    }

    PreviewProbe_Suffix(frame)
    {
        node := frame.node, key := frame.key
        frame.branch := "suffix"
        this.suffixTried[key] := true
        this.suffixFail := ""
        this.suffixMaterialized := ""
        expanded := this.TrySuffixExpand(node)
        suffixExpanded := expanded != ""
        suffixFallback := !suffixExpanded && this.suffixFail != "" && this.suffixFail != "norule"
            && this.suffixFail != "size" && this.suffixFail != "limit"
            && this.suffixFail != "cancel" && this.suffixFail != "locked"
        if !this.probeAbort && this.probeSerial = this.probeStepSerial && this.embeddedAuto
            && (suffixExpanded || (suffixFallback && this.IsEmbeddedShape(node)))
        {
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
        frame.expanded := expanded
        if this.probeAbort || this.probeSerial != this.probeStepSerial
            frame.stop := true
    }

    PreviewProbe_Direct(frame)
    {
        node := frame.node
        frame.branch := "direct"
        expanded := this.TryDirectExpand(node)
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
        frame.expanded := expanded
        if this.probeAbort || this.probeSerial != this.probeStepSerial
            frame.stop := true
    }

    PreviewProbe_Embedded(frame)
    {
        node := frame.node
        frame.branch := "embedded"
        if this.IsEmbeddedCandidate(node)
            frame.expanded := this.TryEmbeddedExpand(node)
        else if this.embeddedAuto && this.IsEmbeddedShape(node)
        {
            this.probeEmbeddedExamined++
            this.probeEmbeddedBudgetSkipped++
            this.NoteEmbeddedSkip("budget", node)
        }
        if this.probeAbort || this.probeSerial != this.probeStepSerial
            frame.stop := true
    }

    PreviewProbe_CleanupUp(frame)
    {
        if (!frame.expanded || this.probeAbort || this.probeSerial != frame.serial)
            this.DiscardProbeTempDirs(frame.tempStart)
    }
