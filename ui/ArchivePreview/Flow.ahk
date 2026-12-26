    ; ===== 预览流程实时轨迹（任务日志「预览流程」tab）与预览设置 =====
    ApplyPreviewSettings()
    {
        this.passProbeEnabled := IniIntDefault("passProbeEnabled", 1) != 0
        this.previewAutoProbe := IniIntDefault("previewAutoProbe", 1) != 0
        this.maxNested := Max(1, IniIntDefault("previewMaxNested", 30))
        this.maxProbeCandidates := Max(1, IniIntDefault("previewMaxProbeCandidates", 60))
        this.maxEmbeddedProbes := Max(0, IniIntDefault("previewMaxEmbeddedProbes", 12))
        this.maxProbeBytes := Max(1, IniIntDefault("previewMaxProbeMB", 10240)) * 1024 * 1024
        this.previewPasswordBudgetSec := Max(1, IniIntDefault("previewPasswordBudgetSec", 15))
        this.pageSize := Max(1, IniIntDefault("previewPageSize", 250))
        this.maxTreeCacheNodes := Max(1, IniIntDefault("previewMaxTreeCacheNodes", 4000))
    }

    FlowTraceSteps(frame, steps)
    {
        entry := { id: 1, depth: 0, label: "探测节点: " (this.previewFlowNode != "" ? this.previewFlowNode : "预览探测"), status: "检查中", steps: [] }
        for step in steps
            entry.steps.Push({ order: step.order, id: step.id, status: "等待" })
        this.flowTraceCurrent := entry
        this.previewFlowState := "running"
        this.WritePreviewFlow()
    }

    FlowTraceEvent(event, frame, step)
    {
        if !this.HasOwnProp("flowTraceCurrent") || !IsObject(this.flowTraceCurrent)
            this.FlowTraceSteps(frame, [])
        entry := this.flowTraceCurrent
        if IsObject(step)
        {
            status := ""
            if event = "step-down-start"
            {
                entry.status := "执行中"
                status := "执行中"
            }
            else if event = "step-down-done"
                status := "完成"
            else if event = "frame-stop"
            {
                entry.status := "提前停止"
                status := "已停止"
            }
            else if event = "step-up-start"
            {
                entry.status := "回溯中"
                status := "回溯中"
            }
            else if event = "step-up-done"
                status := "回溯完成"
            if status != ""
                for s in entry.steps
                    if s.id = step.id
                    {
                        s.status := status
                        break
                    }
        }
        if event = "frame-done"
            entry.status := "完成"
        if event != "run-start" && event != "run-done"
            this.WritePreviewFlow()
    }

    WritePreviewFlow()
    {
        frames := []
        if this.HasOwnProp("flowTraceCurrent") && IsObject(this.flowTraceCurrent)
            frames.Push(this.flowTraceCurrent)
        FlowTraceWrite("preview", "SmartZip 预览流程", this.PreviewFlowMeta(), this.previewFlowState, frames)
    }

    PreviewFlowMeta()
    {
        SplitPath(this.path, &name)
        view := this.viewMode = 1 ? "预计解压结构" : this.viewMode = 2 ? "包内目录" : "上次实际结果"
        text := "文件: " name " · 视图: " view
        if this.HasOwnProp("previewFlowNote") && this.previewFlowNote != ""
            text .= " · " this.previewFlowNote
        if this.HasOwnProp("previewTempDirs") && this.previewTempDirs.Length
            text .= " · 预览临时项 " this.previewTempDirs.Length
        return text
    }
