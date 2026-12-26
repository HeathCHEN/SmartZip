    ; ===== 解压流程实时轨迹 + 设置窗口流程文件刷新 =====
    BeginFlowTrace()
    {
        this.flowTraceKind := "extract"
        this.flowTraceFrames := Map()
        this.flowTraceOrder := []
        this.flowTraceNext := 0
        this.flowTraceState := "running"
        names := []
        for item in this.arr
            names.Push(this.BaseName(item))
        this.flowTraceMeta := names.Length ? ("输入: " this.JoinFileNames(names, 6)) : "准备解压"
        this.WriteFlowTrace()
    }

    EndFlowTrace()
    {
        if !this.HasOwnProp("flowTraceKind") || this.flowTraceKind = ""
            return
        this.flowTraceState := "done"
        this.flowTraceMeta := this.flowTraceMeta " · 已结束"
        this.WriteFlowTrace()
    }

    FlowTraceSteps(frame, steps)
    {
        entry := this.FlowTraceFrame(frame)
        for step in steps
        {
            exists := false
            for s in entry.steps
                if s.id = step.id
                {
                    exists := true
                    break
                }
            if !exists
                entry.steps.Push({ order: step.order, id: step.id, status: "等待" })
        }
        this.WriteFlowTrace()
    }

    FlowTraceEvent(event, frame, step)
    {
        if event = "run-start" || event = "run-done"
            return
        entry := this.FlowTraceFrame(frame)
        if event = "step-down-start"
        {
            entry.status := "执行中"
            this.FlowTraceStepStatus(entry, step, "执行中")
        }
        else if event = "step-down-done"
            this.FlowTraceStepStatus(entry, step, "完成")
        else if event = "frame-stop"
        {
            entry.status := "提前停止（收尾中）"
            this.FlowTraceStepStatus(entry, step, "已停止")
        }
        else if event = "step-up-start"
        {
            entry.status := "回溯中"
            this.FlowTraceStepStatus(entry, step, "回溯中")
        }
        else if event = "step-up-done"
            this.FlowTraceStepStatus(entry, step, "回溯完成")
        else if event = "frame-done"
            entry.status := "完成"
        this.WriteFlowTrace()
    }

    FlowTraceStepStatus(entry, step, status)
    {
        if !IsObject(step)
            return
        for s in entry.steps
            if s.id = step.id
            {
                s.status := status
                return
            }
        entry.steps.Push({ order: step.order, id: step.id, status: status })
    }

    FlowTraceFrame(frame)
    {
        if !this.HasOwnProp("flowTraceFrames")
            this.BeginFlowTrace()
        ptr := ObjPtr(frame)
        if this.flowTraceFrames.Has(ptr)
            return this.flowTraceFrames[ptr]
        this.flowTraceNext++
        depth := frame.HasOwnProp("nestingDepth") ? frame.nestingDepth : 0
        if frame.HasOwnProp("isFinalize") && frame.isFinalize
            label := "任务收尾"
        else
            label := "嵌套解压帧: " this.BaseName(frame.HasOwnProp("archive") ? frame.archive : "")
        entry := { id: this.flowTraceNext, depth: depth, label: label, status: "等待", steps: [] }
        this.flowTraceFrames[ptr] := entry
        this.flowTraceOrder.Push(entry)
        return entry
    }

    WriteFlowTrace()
    {
        FlowTraceWrite("extract", "SmartZip 解压流程", this.flowTraceMeta, this.flowTraceState, this.flowTraceOrder)
    }

    RefreshFlowState(force := false)
    {
        if !this.settingsPanel
            return
        if !this.HasOwnProp("flowStateCache")
            this.flowStateCache := Map()
        for kind in ["extract", "preview", "watch"]
        {
            configText := this.BuildConfiguredFlow(kind)
            path := FlowTracePath(kind)
            liveText := ""
            if FileExist(path)
                try liveText := ReadTextFileAuto(path)
            key := kind "|" configText "|" liveText
            if force || !this.flowStateCache.Has(kind) || this.flowStateCache[kind] != key
            {
                this.flowStateCache[kind] := key
                this.settingsPanel.Send("flow-state", kind, configText, liveText)
            }
        }
    }

    ; 按当前设置开关组合生成一条可读流程链（即使当前没有任务运行，任务日志里也有内容）。
    BuildConfiguredFlow(kind)
    {
        if kind = "extract"
            return this.BuildConfiguredExtractFlow()
        if kind = "preview"
            return this.BuildConfiguredPreviewFlow()
        return this.BuildConfiguredWatchFlow()
    }

    WatchFlowDetail(id)
    {
        switch id
        {
            case "watch-startup": return "单实例锁 / 所有权 / 状态载入"
            case "watch-settings": return "读取监视/自动/通知配置"
            case "watch-loop": return "循环调度扫描周期"
            case "watch-cleanup": return "回溯：关闭句柄 / 释放锁 / 清理"
            case "watch-notify-sync": return "同步目录事件通知句柄"
            case "watch-notify-flush": return "应用目录事件 / 溢出对账"
            case "watch-prune": return "清理失效处理标记"
            case "watch-scan": return "扫描监视目录"
            case "watch-recover": return "恢复 .解压中 遗留 / 清理失效项"
            case "watch-pending-volumes": return "分卷暂存 / 补齐后继续"
            case "watch-stable": return "稳定性检查 / 占用重试"
            case "watch-prompt": return "自动处理或弹窗询问"
            case "watch-dispatch": return "调用解压流水线（被监视文件）"
            case "watch-after": return "回溯：复查分卷 / 等待下一次扫描"
            case "watch-wait": return "等待目录事件 / 间隔 / 稳定期"
            case "watch-cycle-cleanup": return "回溯：清理本轮临时扫描状态"
        }
        return ""
    }

    BuildConfiguredWatchFlow()
    {
        enabled := IniIntDefault("watchEnabled", 0) != 0
        auto := IniIntDefault("watchAuto", 0) != 0
        notifyOn := IniIntDefault("watchNotifyEnabled", 1) != 0 && (IniIntDefault("watchNotifyStartup", 1) != 0 || IniIntDefault("watchNotifyExtractStart", 1) != 0 || IniIntDefault("watchNotifyExtractDone", 1) != 0) || IniIntDefault("watchShowChain", 0) != 0
        copyOn := Integer(ini.copyTo || 0) != 0
        frames := []
        enabledCount := 0
        session := WatchSessionPipelineSpec()
        sessionSteps := []
        for st in session.steps
        {
            active := (st.id = "watch-loop") ? enabled : true
            if active
                enabledCount++
            sessionSteps.Push({ order: st.order, id: st.id, status: active ? "已启用" : "未启用", detail: this.WatchFlowDetail(st.id) })
        }
        frames.Push({ id: 1, depth: 0, label: "监听会话", status: enabled ? "已启用" : "未启用", steps: sessionSteps })
        cycle := WatchCyclePipelineSpec()
        cycleSteps := []
        for st in cycle.steps
        {
            active := enabled
            status := active ? "已启用" : "未启用"
            if active && st.id = "watch-prompt" && auto
                status := "已跳过"
            if active && st.id = "watch-notify-chain" && !notifyOn
                status := "未启用"
            if status = "已启用"
                enabledCount++
            cycleSteps.Push({ order: st.order, id: st.id, status: status, detail: this.WatchFlowDetail(st.id) })
        }
        frames.Push({ id: 2, depth: 1, label: "监听扫描周期", status: enabled ? "已启用" : "未启用", steps: cycleSteps })
        ; 监听到文件后实际调用的解压流水线（同一套注册流程）与监视钩子。
        parts := this.BuildExtractionFlowParts()
        for fr in parts.frames
        {
            fr.depth := 2
            frames.Push(fr)
        }
        hookSteps := []
        extractPipeline := this.BuildExtractionPipeline()
        for st in extractPipeline.steps
        {
            if st.id != "watch-layer" && st.id != "copy-watch-before" && st.id != "copy-watch-after"
                continue
            hookOn := enabled
            if (st.id = "copy-watch-before" || st.id = "copy-watch-after") && !copyOn
                hookOn := false
            hookSteps.Push({ order: st.order, id: st.id, status: hookOn ? "已启用" : "未启用", detail: this.ExtractionFlowDetail(st.id, "root") })
        }
        if hookSteps.Length
            frames.Push({ id: frames.Length + 1, depth: 2, label: "监视触发的解压钩子", status: enabled ? "已启用" : "未启用", steps: hookSteps })
        meta := "监视 " (enabled ? "开" : "关") " · 自动解压 " (auto ? "开" : "关") " · 通知 " (notifyOn ? "开" : "关")
            . " · 启用 " enabledCount " 步"
        return FlowTraceFormat("SmartZip 监听流水线", meta, "configured", frames, "实时配置")
    }


    FlowRuleItems(section, maxItems := 8)
    {
        items := []
        loop 50
        {
            v := Trim(ini.Read(String(A_Index), "", section))
            if v != ""
            {
                items.Push(v)
                if items.Length >= maxItems
                    break
            }
        }
        return items
    }

    FlowRuleSummary()
    {
        parts := []
        v := this.FlowRuleItems("excludeExt")
        if v.Length
            parts.Push("排除扩展名: " this.JoinFileNames(v, 8))
        v := this.FlowRuleItems("excludeName")
        if v.Length
            parts.Push("排除名称: " this.JoinFileNames(v, 8))
        v := this.FlowRuleItems("deleteExp")
        if v.Length
            parts.Push("删除匹配(回收站): " this.JoinFileNames(v, 6))
        v := this.FlowRuleItems("renameExt")
        if v.Length
            parts.Push("改扩展名: " this.JoinFileNames(v, 6))
        v := this.FlowRuleItems("renameName")
        if v.Length
            parts.Push("名称替换: " this.JoinFileNames(v, 6))
        v := this.FlowRuleItems("renameExp")
        if v.Length
            parts.Push("正则重命名: " this.JoinFileNames(v, 6))
        return parts.Length ? this.JoinFileNames(parts, 12) : "未配置排除/删除/重命名规则"
    }

    SyncFlowSettings()
    {
        this.embeddedAuto := IniIntDefault("embeddedAuto", 1)
        this.extractPrecheck := IniIntDefault("extractPrecheck", 1)
        this.extractToSameNameFolder := IniIntDefault("extractToSameNameFolder", 0) != 0
        this.outputLayout := this.extractToSameNameFolder ? "archive-name" : "smart"
        this.outputFolderName := ""
        this.nesting := IniIntDefault("nesting", 0) != 0
        this.nestingMuilt := IniIntDefault("nestingMuilt", 0) != 0
        this.copyTo := Integer(ini.copyTo || 0)
        this.delAfterCopy := IniIntDefault("delAfterCopy", 0)
        this.delSource := ini.delSource
        this.delWhenHasPass := ini.delWhenHasPass
        this.mojibakeFix := IniIntDefault("mojibakeFix", 1)
        this.worker := false
        if !this.HasOwnProp("vaultProtected")
            this.vaultProtected := false
        if !this.HasOwnProp("watchNotifyItem")
            this.watchNotifyItem := false
        if !this.HasOwnProp("excludeRulesUse")
        {
            this.excludeRulesUse := true
            this.excludeRulesExtra := []
        }
    }

    ExtractionFlowDetail(id, frameKey)
    {
        switch id
        {
            case "frame-setup": return "创建临时目录"
            case "volume-preflight": return "分卷归一 / 缺卷等待"
            case "content-gate": return "仅允许已知压缩后缀"
            case "precheck": return "空间 / 同名预检"
            case "exclude-rules": return "应用排除扩展名 / 名称"
            case "archive-scan": return "内嵌扫描 / 切片"
            case "extract-list": return "列目录 / 检测加密"
            case "password-probe": return "密码库 / 字典 / 手动"
            case "embedded-extract": return "7-Zip 解压"
            case "fallback-engines": return "bsdtar / WinRAR 回退"
            case "extract-classify": return "结果判定 / 空包成功"
            case "output-rules": return "删除规则 / 清理空目录"
            case "output-final-rename": return "最终产物改名（全部嵌套完成后）"
            case "layout-direct": return "直接输出到目标目录"
            case "layout-folder": return "同名文件夹布局"
            case "layout-smart": return "智能布局"
            case "nested-expand": return "压入内层帧（递归同一流程）"
            case "nested-mark": return "嵌套帧回溯清理"
            case "watch-layer": return "监视层标记"
            case "copy-watch-before": return "监视复制前通知"
            case "copy-outputs": return (frameKey = "nested" ? "嵌套帧不复制，由最外层复制" : "复制到目标目录")
            case "copy-delete-originals": return "复制后删除原产物"
            case "copy-watch-after": return "监视复制后通知"
            case "finalize-maintain": return "维护密码记录"
            case "mojibake-auto": return "乱码检测 / 自动还原"
            case "mojibake-tool": return "修复工具兜底"
            case "finalize-mojibake": return "延迟复制兜底"
            case "finalize-delete-sources": return "删除源文件"
        }
        return ""
    }

    FlowStepAppliesToFrame(id, frameKey)
    {
        isFinal := InStr(id, "finalize-") = 1 || id = "mojibake-auto" || id = "mojibake-tool"
        isWatch := id = "watch-layer" || id = "copy-watch-before" || id = "copy-watch-after"
        isCopy := id = "copy-outputs" || id = "copy-delete-originals"
        isOutputFinal := id = "output-final-rename"
        isNestedOnly := id = "nested-mark" || id = "watch-layer"
        if isWatch
            return false
        if frameKey = "post"
            return isOutputFinal
        if frameKey = "copy"
            return isCopy
        if frameKey = "final"
            return isFinal
        if isFinal || isCopy || isOutputFinal
            return false
        if frameKey = "nested"
            return true
        if isNestedOnly
            return false
        return true
    }

    BuildExtractionFlowParts()
    {

        this.SyncFlowSettings()
        p := this.BuildExtractionPipeline()
        rootFrame := this.NewExtractionFrame("示例.zip")
        nestedFrame := this.NewExtractionFrame("内层示例.zip", "", 1, 0, true)
        finalFrame := { isFinalize: true, isNested: false, stop: false, children: [] }
        rootActive := p.ActiveSteps(this, rootFrame)
        nestedActive := p.ActiveSteps(this, nestedFrame)
        finalActive := p.ActiveSteps(this, finalFrame)
        nestedEnabled := this.nesting || this.nestingMuilt
        specs := [
            { key: "root", depth: 0, label: "嵌套解压帧", active: rootActive },
            { key: "post", depth: 0, label: "最终产物改名", active: rootActive },
            { key: "copy", depth: 0, label: "复制结果", active: rootActive },
            { key: "final", depth: 0, label: "任务收尾帧", active: finalActive }
        ]
        frames := []
        enabledCount := 0
        for spec in specs
        {
            activeIds := Map()
            for st in spec.active
                activeIds[st.id] := true
            steps := []
            for st in p.steps
            {
                if !this.FlowStepAppliesToFrame(st.id, spec.key)
                    continue
                if st.id = "nested-mark"
                {
                    steps.Push({ order: st.order, id: st.id, status: nestedEnabled ? "嵌套帧专用" : "未启用", detail: "仅嵌套帧入栈/回溯清理中间包" })
                    continue
                }
                enabled := activeIds.Has(st.id)
                if enabled && spec.key != "nested"
                    enabledCount++
                steps.Push({ order: st.order, id: st.id, status: enabled ? "已启用" : "未启用", detail: this.ExtractionFlowDetail(st.id, spec.key) })
            }
            if steps.Length
                frames.Push({ id: frames.Length + 1, depth: spec.depth, label: spec.label,
                    status: "Pipeline 注册", steps: steps })
        }
        return { frames: frames, enabledCount: enabledCount, stepCount: p.steps.Length }
    }

    BuildConfiguredExtractFlow()
    {
        parts := this.BuildExtractionFlowParts()
        meta := "启用 " parts.enabledCount " / " parts.stepCount " 步 · 嵌套 " (this.nesting || this.nestingMuilt ? "开" : "关") " · 复制 " (this.copyTo ? "开" : "关")
        return FlowTraceFormat("SmartZip 解压流程", meta, "configured", parts.frames, "实时配置")
    }



    PreviewFlowDetail(id)
    {
        switch id
        {
            case "preview-connect": return "连接设置窗口 / 初始化"
            case "preview-load": return "读取目录 / 编码 / 规则投影"
            case "preview-probe-plan": return "缓存 / 密码门 / 候选计划"
            case "preview-password": return "密码库 / 解锁 / 手动"
            case "preview-node-probe": return "逐层探测（可递归嵌套）"
            case "preview-close": return "断开连接 / 清临时目录"
            case "depth-guard": return "层数 / 数量 / 体积限制"
            case "direct-expand": return "按后缀直接展开"
            case "embedded-expand": return "内嵌压缩包探测（可递归嵌套）"
            case "probe-cleanup": return "回溯清理探测临时项"
        }
        return ""
    }

    BuildConfiguredPreviewFlow()
    {
        autoOn := IniIntDefault("previewAutoProbe", 1) != 0
        embOn := IniIntDefault("embeddedAuto", 1) != 0
        frames := []
        session := PreviewSessionPipelineSpec()
        sessionSteps := []
        for st in session.steps
        {
            if st.id = "preview-close"
                continue
            enabled := autoOn || st.id = "preview-connect" || st.id = "preview-load" || st.id = "preview-probe-plan" || st.id = "preview-password"
            sessionSteps.Push({ order: st.order, id: st.id, status: enabled ? "已启用" : "未启用", detail: this.PreviewFlowDetail(st.id) })
        }
        frames.Push({ id: 1, depth: 0, label: "预览会话", status: "Pipeline 注册", steps: sessionSteps })
        probe := PreviewProbePipelineSpec()
        probeSteps := []
        enabledCount := 0
        for st in probe.steps
        {
            enabled := autoOn
            if st.id = "embedded-expand" && !embOn
                enabled := false
            if enabled
                enabledCount++
            probeSteps.Push({ order: st.order, id: st.id, status: enabled ? "已启用" : "未启用", detail: this.PreviewFlowDetail(st.id) })
        }
        frames.Push({ id: 2, depth: 0, label: "嵌套预览帧", status: "Pipeline 注册", steps: probeSteps })
        frames.Push({ id: 3, depth: 0, label: "预览收尾帧", status: "Pipeline 注册",
            steps: [ { order: 90, id: "preview-close", status: "已启用", detail: this.PreviewFlowDetail("preview-close") } ] })
        meta := "自动探测 " (autoOn ? "开" : "关") " · 内嵌 " (embOn ? "开" : "关") " · 嵌套层上限 " IniIntDefault("previewMaxNested", 30) " · 缓存 " (IniIntDefault("previewCache", 1) ? "开" : "关") "（只投影，不解压/复制/删除）"
        return FlowTraceFormat("SmartZip 预览流程", meta, "configured", frames, "实时配置")
    }





