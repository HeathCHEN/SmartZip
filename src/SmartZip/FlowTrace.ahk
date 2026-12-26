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

    BuildConfiguredExtractFlow()
    {
        steps := []
        metaOff := []
        add(s) => steps.Push(s)
        add({ order: 10, id: "frame-setup", status: "已启用 · 创建临时目录/切换工作目录" })
        add({ order: 12, id: "volume-preflight", status: "已启用 · 分卷归一并检查完整性/缺卷等待" })
        if IniIntDefault("extractPrecheck", 1) != 0
            add({ order: 16, id: "precheck", status: "已启用 · 20MB 以上包预检目标盘/临时盘空间" })
        else
            metaOff.Push("预检")
        if IniIntDefault("embeddedAuto", 1) = 0
        {
            add({ order: 14, id: "content-gate", status: "已启用 · 关闭内容识别，仅允许已知压缩后缀/--as-ext" })
            add({ order: 20, id: "embedded-extract", status: "已启用 · 按后缀直读 + 7-Zip 解压（密码库/回退引擎）" })
        }
        else
        {
            add({ order: 20, id: "embedded-extract", status: "已启用 · 内容识别/内嵌切片 + 7-Zip 解压（密码库/回退引擎）" })
        }
        if IniIntDefault("extractToSameNameFolder", 0) != 0
            add({ order: 30, id: "layout-folder", status: "已启用 · 为每个压缩包创建同名文件夹（重名自动编号）" })
        else
            add({ order: 30, id: "layout-smart", status: "已启用 · smart 布局（单项目保留、多顶层直接放入、不套压缩包名）" })
        n1 := IniIntDefault("nesting", 0) != 0
        n2 := IniIntDefault("nestingMuilt", 0) != 0
        if n1 || n2
            add({ order: 32, id: "nested-expand", status: "已启用 · 继续解压" (n1 ? "单个内层包" : "") (n1 && n2 ? "+" : "") (n2 ? "结果文件夹顶层包" : "") "（最多 8 层，帧栈回溯）" })
        else
            metaOff.Push("嵌套解压")
        if IniIntDefault("copyTo", 0) != 0
            add({ order: 40, id: "copy-outputs", status: "已启用 · 回溯阶段复制到已配置目标文件夹" (IniIntDefault("delAfterCopy", 0) != 0 ? "，复制成功后删除原产物" : "") })
        else
            metaOff.Push("复制结果")
        add({ order: 100, id: "finalize-maintain", status: "已启用 · 维护密码使用记录" })
        if IniIntDefault("mojibakeFix", 1) != 0
            add({ order: 110, id: "finalize-mojibake", status: "已启用 · 乱码检测/自动还原/修复工具兜底" })
        else
            metaOff.Push("乱码修复")
        if IniIntDefault("delSource", 0) != 0 || IniIntDefault("delWhenHasPass", 0) != 0
            add({ order: 120, id: "finalize-delete-sources", status: "已启用 · 全部成功后删除源文件" (IniIntDefault("delWhenHasPass", 0) != 0 ? "（含用过密码的源包）" : "") })
        else
            metaOff.Push("删除源文件")
        frame := { id: 1, depth: 0, label: "解压主流程（按当前设置生成的步骤链）", status: "已配置", steps: steps }
        meta := "embeddedAuto=" IniIntDefault("embeddedAuto", 1)
            . " · precheck=" IniIntDefault("extractPrecheck", 1)
            . " · sameNameFolder=" IniIntDefault("extractToSameNameFolder", 0)
            . " · nesting=" IniIntDefault("nesting", 0) "/" IniIntDefault("nestingMuilt", 0)
            . " · copyTo=" IniIntDefault("copyTo", 0)
            . " · mojibakeFix=" IniIntDefault("mojibakeFix", 1)
            . " · delSource=" IniIntDefault("delSource", 0) "/" IniIntDefault("delWhenHasPass", 0)
        if metaOff.Length
            meta .= " · 未启用步骤: " this.JoinFileNames(metaOff, 8)
        return FlowTraceFormat("SmartZip 解压流程", meta, "configured", [frame], "实时配置")
    }

    BuildConfiguredPreviewFlow()
    {
        steps := []
        metaOff := []
        add(s) => steps.Push(s)
        add({ order: 10, id: "load", status: "已启用 · 读取目录/编码探测，按密码库尝试外层密码" })
        if IniIntDefault("previewCache", 1) != 0
            add({ order: 20, id: "preview-cache", status: "已启用 · 命中缓存直接复用（上限 " IniIntDefault("previewCacheMaxMB", 200) "MB / " IniIntDefault("previewCacheMaxDays", 30) "天 / " IniIntDefault("previewCacheMaxFiles", 200) "个）" })
        else
            metaOff.Push("预览缓存")
        if IniIntDefault("previewAutoProbe", 1) != 0
        {
            add({ order: 30, id: "depth-guard", status: "已启用 · 限制：展开 " IniIntDefault("previewMaxNested", 30) " 个 / 候选 " IniIntDefault("previewMaxProbeCandidates", 60) " 个 / 内藏 " IniIntDefault("previewMaxEmbeddedProbes", 12) " 个 / 单候选 " IniIntDefault("previewMaxProbeMB", 10240) "MB" })
            add({ order: 40, id: "suffix-expand", status: "已启用 · 按改名/后缀规则尝试展开嵌套压缩包" })
            add({ order: 50, id: "direct-expand", status: "已启用 · 按当前后缀展开嵌套（nesting=" IniIntDefault("nesting", 0) " nestingMuilt=" IniIntDefault("nestingMuilt", 0) "）" })
            if IniIntDefault("embeddedAuto", 1) != 0
                add({ order: 60, id: "embedded-expand", status: "已启用 · 内容识别/内嵌压缩包切片探测" })
            else
                metaOff.Push("内藏识别")
            add({ order: 70, id: "probe-cleanup", status: "回溯步骤 · 失败/取消时清理探测临时切片与别名目录" })
        }
        else
            add({ order: 30, id: "auto-probe-disabled", status: "未启用 · 仅显示当前目录，可手动点「预览内层」" })
        add({ order: 80, id: "password-budget", status: "已配置 · 内层密码自动尝试总时长 " IniIntDefault("previewPasswordBudgetSec", 15) " 秒" })
        add({ order: 90, id: "tree-projection", status: "已启用 · 预计解压结构/包内目录/上次实际结果投影（每页 " IniIntDefault("previewPageSize", 250) " 条，同名文件夹=" IniIntDefault("extractToSameNameFolder", 0) "）" })
        add({ order: 95, id: "write-cache", status: "已启用 · 树缓存最大 " IniIntDefault("previewMaxTreeCacheNodes", 4000) " 节点" })
        add({ order: 100, id: "close-cleanup", status: "回溯步骤 · 窗口关闭时断开连接并清理预览临时目录" })
        frame := { id: 1, depth: 0, label: "预览探测流程（按当前设置生成的步骤链）", status: "已配置", steps: steps }
        meta := "previewAutoProbe=" IniIntDefault("previewAutoProbe", 1)
            . " · embeddedAuto=" IniIntDefault("embeddedAuto", 1)
            . " · nesting=" IniIntDefault("nesting", 0) "/" IniIntDefault("nestingMuilt", 0)
            . " · previewCache=" IniIntDefault("previewCache", 1)
            . " · passwordBudget=" IniIntDefault("previewPasswordBudgetSec", 15) "s"
        if metaOff.Length
            meta .= " · 未启用步骤: " this.JoinFileNames(metaOff, 8)
        return FlowTraceFormat("SmartZip 预览流程", meta, "configured", [frame], "实时配置")
    }
