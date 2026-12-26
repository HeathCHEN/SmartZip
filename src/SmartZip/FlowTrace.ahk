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
            label := "任务收尾（复制/乱码/删源）"
        else if frame.HasOwnProp("isNested") && frame.isNested
            label := "嵌套[" depth "]: " this.BaseName(frame.archive)
        else
            label := "解压: " this.BaseName(frame.HasOwnProp("archive") ? frame.archive : "")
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
        for kind in ["extract", "preview"]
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
        return this.BuildConfiguredPreviewFlow()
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
        if id = "exclude-rules"
        {
            exts := this.FlowRuleItems("excludeExt"), names := this.FlowRuleItems("excludeName")
            parts := []
            if exts.Length
                parts.Push("排除扩展名: " this.JoinFileNames(exts, 8))
            if names.Length
                parts.Push("排除名称: " this.JoinFileNames(names, 8))
            return (parts.Length ? this.JoinFileNames(parts, 6) : "未配置 excludeExt/excludeName") "；重新生成 7-Zip 排除参数并应用到本次解压"
        }
        if id = "output-rules"
            return this.FlowRuleSummary() "；deleteExp 匹配项移入回收站，renameExt/renameName/renameExp 在移动产物前应用"
        if id = "embedded-extract"
            return (this.embeddedAuto ? "内容识别压缩格式/内嵌切片后由 7-Zip 解压" : "内容识别关闭：按后缀直读（--as-ext 可指定后缀）") "；密码：密码库/手动/--password；回退：bsdtar=" IniIntDefault("bsdtarFallback", 1) " WinRAR=" IniIntDefault("winrarFallback", 1)
        if id = "frame-setup"
            return "创建隔离临时目录、设置工作目录、初始化结果报告与帧状态"
        if id = "volume-preflight"
            return "分卷归一到第一卷；缺卷/未下完等待；RAR5 .r32 单卷不误判；检查分卷完整性"
        if id = "content-gate"
            return "仅允许已知压缩后缀/分卷/--as-ext，拦截无后缀伪装文件"
        if id = "precheck"
            return "20MB 以上包解压前检查目标盘/临时盘空间与同名冲突"
        if id = "layout-direct"
            return "直接移动到 --output 指定目录（保持目录结构）"
        if id = "layout-folder"
            return "创建同名文件夹并按重名自动编号；单项目/嵌套产物放入该文件夹"
        if id = "layout-smart"
            return "单顶层项目保留并按冲突编号；多顶层直接放入目标目录，不套压缩包名文件夹"
        if id = "nested-expand"
            return "按开关继续解压" (this.nesting ? " 单个内层压缩包" : "") (this.nestingMuilt ? " 结果文件夹顶层压缩包" : "") "；最多 8 层，帧栈展开/回溯"
        if id = "nested-mark"
            return "嵌套帧入栈/出栈标记；出栈时回收成功解开的单卷中间包并恢复原名"
        if id = "watch-layer"
            return "下载监视层标记：按分卷层标记嵌套/外层路径，回溯时恢复"
        if id = "copy-outputs"
            return (this.copyTo ? "回溯阶段复制到已配置目标文件夹" (IniIntDefault("delAfterCopy", 0) != 0 ? "；复制成功后删除原产物" : "") "；失败/取消/跳过保留原产物" : "copyTo=0，当前不会注册执行（when 谓词不满足）")
        if id = "finalize-maintain"
            return "维护密码使用次数/成功密码缓存（受密码库保护状态约束）"
        if id = "finalize-mojibake"
            return "检测/还原乱码文件名" (this.mojibakeFix ? "，无法判断时调用修复工具并自动关闭" : "（mojibakeFix=0，跳过修复检测）") "；未触发修复时执行延迟复制"
        if id = "finalize-delete-sources"
            return "成功且无失败/跳过/取消/复制问题后删除源文件" (this.delSource ? "；delSource 开启" : "") (this.delWhenHasPass ? "；delWhenHasPass 开启" : "") "；按完整路径去重"
        return ""
    }

    FlowStepAppliesToFrame(id, frameKey)
    {
        isFinal := InStr(id, "finalize-") = 1
        isNestedOnly := id = "nested-mark" || id = "watch-layer"
        if frameKey = "final"
            return isFinal
        if isFinal
            return false
        if isNestedOnly
            return frameKey = "nested"
        return true
    }

    BuildConfiguredExtractFlow()
    {
        this.SyncFlowSettings()
        p := this.BuildExtractionPipeline()
        rootFrame := this.NewExtractionFrame("示例.zip")
        nestedFrame := this.NewExtractionFrame("内层示例.zip", "", 1, 0, true)
        finalFrame := { isFinalize: true, isNested: false, stop: false, children: [] }
        rootActive := p.ActiveSteps(this, rootFrame)
        nestedActive := p.ActiveSteps(this, nestedFrame)
        finalActive := p.ActiveSteps(this, finalFrame)
        specs := [
            { key: "root", label: "外层解压帧（来自 Pipeline 注册表与 when 谓词）", active: rootActive, showDisabled: true },
            { key: "nested", label: "嵌套解压帧（来自 Pipeline 注册表与 when 谓词）", active: nestedActive, showDisabled: false },
            { key: "final", label: "任务收尾帧（来自 Pipeline 注册表与 when 谓词）", active: finalActive, showDisabled: true }
        ]
        frames := []
        enabledCount := 0
        for spec in specs
        {
            if spec.key = "nested" && !(this.nesting || this.nestingMuilt)
                continue
            activeIds := Map()
            for st in spec.active
                activeIds[st.id] := true
            steps := []
            for st in p.steps
            {
                if !this.FlowStepAppliesToFrame(st.id, spec.key)
                    continue
                enabled := activeIds.Has(st.id)
                if spec.key = "nested" && !enabled && !(st.id = "nested-mark" || st.id = "watch-layer")
                    continue
                if enabled
                    enabledCount++
                steps.Push({ order: st.order, id: st.id, status: enabled ? "已启用" : "未启用", detail: this.ExtractionFlowDetail(st.id, spec.key) })
            }
            if steps.Length
                frames.Push({ id: frames.Length + 1, depth: 0, label: spec.label, status: "Pipeline 注册", steps: steps })
        }
        meta := "注册表: Pipeline('extract') 共 " p.steps.Length " 步；when(当前配置) 命中 " enabledCount " 步 · embeddedAuto=" this.embeddedAuto
            . " precheck=" this.extractPrecheck " sameName=" (this.extractToSameNameFolder ? 1 : 0)
            . " nesting=" (this.nesting ? 1 : 0) "/" (this.nestingMuilt ? 1 : 0)
            . " copyTo=" (this.copyTo ? 1 : 0) " mojibakeFix=" this.mojibakeFix
        return FlowTraceFormat("SmartZip 解压流程", meta, "configured", frames, "实时配置")
    }

    PreviewFlowDetail(id)
    {
        if id = "depth-guard"
            return "深度/数量/体积限制：自动展开 " IniIntDefault("previewMaxNested", 30) " 个、单轮候选 " IniIntDefault("previewMaxProbeCandidates", 60) " 个、内藏 " IniIntDefault("previewMaxEmbeddedProbes", 12) " 个、单候选 " IniIntDefault("previewMaxProbeMB", 10240) "MB"
        if id = "suffix-expand"
            return "按改名/后缀规则尝试展开嵌套压缩包；规则: " this.FlowRuleSummary()
        if id = "direct-expand"
            return "当前后缀可识别时直接展开嵌套（nesting=" IniIntDefault("nesting", 0) " nestingMuilt=" IniIntDefault("nestingMuilt", 0) "）；失败/损坏时继续内藏探测"
        if id = "embedded-expand"
            return "按内容签名识别内藏压缩包并切片探测（embeddedAuto=" IniIntDefault("embeddedAuto", 1) "，最多 " IniIntDefault("previewMaxEmbeddedProbes", 12) " 个）"
        if id = "probe-cleanup"
            return "up 回溯步骤：失败/取消时清理本次探测临时切片与别名目录；成功展开时保留临时目录给树使用"
        return ""
    }

    BuildConfiguredPreviewFlow()
    {
        p := PreviewProbePipelineSpec()
        autoOn := IniIntDefault("previewAutoProbe", 1) != 0
        embOn := IniIntDefault("embeddedAuto", 1) != 0
        steps := []
        enabledCount := 0
        for st in p.steps
        {
            enabled := autoOn
            if st.id = "embedded-expand" && !embOn
                enabled := false
            if enabled
                enabledCount++
            steps.Push({ order: st.order, id: st.id, status: enabled ? "已启用" : "未启用", detail: this.PreviewFlowDetail(st.id) })
        }
        frame := { id: 1, depth: 0, label: "预览探测帧（来自 Pipeline('preview-probe') 注册表与 when 谓词）", status: "Pipeline 注册", steps: steps }
        meta := "注册表: Pipeline('preview-probe') 共 " p.steps.Length " 步；when(当前配置) 命中 " enabledCount " 步 · previewAutoProbe=" (autoOn ? 1 : 0)
            . " embeddedAuto=" IniIntDefault("embeddedAuto", 1) " previewCache=" IniIntDefault("previewCache", 1)
            . " · 外层: 目录/密码/缓存/规则/结构投影（" this.FlowRuleSummary() "）"
        return FlowTraceFormat("SmartZip 预览流程", meta, "configured", [frame], "实时配置")
    }


