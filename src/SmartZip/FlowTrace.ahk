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
            return this.FlowRuleSummary() "；deleteExp 匹配项移入回收站，renameExt/renameName/renameExp 在移动产物前应用" (frameKey = "nested" ? "（嵌套帧同样执行重命名/删除规则）" : "")
        if id = "archive-scan"
            return (this.embeddedAuto ? "按内容探测内嵌压缩包/原生偏移，必要时创建临时切片；" : "内容识别关闭，跳过内嵌扫描；") "--as-ext 时创建临时别名；扫描取消/清理临时切片；addDir2Pass=" IniIntDefault("addDir2Pass", 0) (frameKey = "nested" ? "（嵌套内层包同样走内嵌扫描/切片）" : "")
        if id = "extract-list"
            return "7-Zip l -slt 列目录与加密检测；区分未加密/需要密码/无法读取，决定是否进入密码探测或回退引擎"
        if id = "password-probe"
            return "密码库/组合字典/并发或顺序尝试/手动输入/--password；addDir2Pass=" IniIntDefault("addDir2Pass", 0)
                . " autoAddPass=" IniIntDefault("autoAddPass", 0) " passProbe=" IniIntDefault("passProbe", 1)
                . " passProbeThreads=" IniIntDefault("passProbeThreads", 0) " dynamicPassSort=" IniIntDefault("dynamicPassSort", 1)
                . " autoRemovePass=" IniIntDefault("autoRemovePass", 0)
        if id = "embedded-extract"
            return "实际执行 7-Zip x 解压（密码/排除参数/别名切片路径）；手动密码时走 7zG 输入并验证；成功后安排源删除/监视回收内层；回退引擎兜底"
        if id = "fallback-engines"
            return "7-Zip 无法读取/密码失败时按开关调用回退引擎：bsdtar=" IniIntDefault("bsdtarFallback", 1) " WinRAR=" IniIntDefault("winrarFallback", 1) "；成功记录密码与产物"
        if id = "extract-classify"
            return "检查临时产物、空压缩包/仅空目录成功处理、失败原因归类、清理临时切片/别名与 addDir2Pass 密码候选"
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
            return "发现内层压缩包后压入嵌套帧；嵌套帧会再次执行完整 Pipeline（重命名/排除规则、格式识别与内嵌扫描、密码探测、7-Zip/回退解压、输出规则、布局、嵌套……），最多 8 层，子帧完成后压栈回溯"
        if id = "nested-mark"
            return "嵌套帧入栈/出栈标记；出栈时回收成功解开的单卷中间包并恢复原名"
        if id = "watch-layer"
            return "下载监视层标记：按分卷层标记嵌套/外层路径，回溯时恢复"
        if id = "copy-watch-before"
            return "下载监视复制前通知：先发「解压完成」通知并让界面先展示；非监视/未开复制时不启用"
        if id = "copy-watch-after"
            return "下载监视复制后通知：发送「复制完成」通知并汇总失败信息"
        if id = "copy-outputs"
        {
            if frameKey = "nested"
                return "嵌套帧不复制，由最外层帧在子帧回溯完成后统一复制"
            return (this.copyTo ? "回溯阶段复制文件/文件夹到已配置目标文件夹：统计与进度、复制确认（结果仍像压缩包时询问/静默跳过）、本地/网络复制、取消时按 copyCancelCleanup 清理已写入目的地、失败/取消/跳过保留原产物" : "copyTo=0，当前不会注册执行（when 谓词不满足）")
        }
        if id = "copy-delete-originals"
            return (this.copyTo && IniIntDefault("delAfterCopy", 0) != 0 ? "复制成功且无失败/取消/跳过时，把已复制的解压产物移入回收站（源压缩包不动）" : "未启用（需要 copyTo=1 且 delAfterCopy=1，when 谓词不满足）")
        if id = "finalize-maintain"
            return "维护密码使用次数/成功密码缓存（受密码库保护状态约束）"
        if id = "mojibake-auto"
            return (this.mojibakeFix ? "检测输出文件名乱码；按代码页/UTF-8 往返校验生成还原计划，确认后自动改名，彻底还原则不再打开外部工具" : "mojibakeFix=0，跳过乱码检测/自动还原")
        if id = "mojibake-tool"
            return (this.mojibakeFix ? "自动无法判断或仍有残留时调用日文乱码处理软件；等待改名稳定后自动关闭并强制结束残留；copyTo=1 时标记本次跳过复制；找不到工具则记为失败" : "mojibakeFix=0，不使用修复工具")
        if id = "finalize-mojibake"
            return "收尾复制兜底：未触发外部工具（无乱码/已自动还原）时执行延迟 CopyOutputs；工具/失败路径不复制"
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
        nestedEnabled := this.nesting || this.nestingMuilt
        specs := [
            { key: "root", depth: 0, label: "外层解压帧（最外层压缩包，执行完整 Pipeline）", active: rootActive },
            { key: "nested", depth: 1, label: "嵌套解压帧（内层压缩包，再次执行完整 Pipeline：含重命名/排除规则、内嵌扫描、密码、回退、布局等；完成后回溯）", active: nestedActive },
            { key: "final", depth: 0, label: "任务收尾帧（所有解压帧回溯后执行）", active: finalActive }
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
                enabled := activeIds.Has(st.id) && (spec.key != "nested" || nestedEnabled)
                if enabled && spec.key != "nested"
                    enabledCount++
                steps.Push({ order: st.order, id: st.id, status: enabled ? "已启用" : "未启用", detail: this.ExtractionFlowDetail(st.id, spec.key) })
            }
            if steps.Length
                frames.Push({ id: frames.Length + 1, depth: spec.depth,
                    label: spec.label,
                    status: spec.key = "nested" ? (nestedEnabled ? "已启用" : "未启用") : "Pipeline 注册",
                    steps: steps })
        }
        meta := "注册表: Pipeline('extract') 共 " p.steps.Length " 步；when(当前配置) 命中 " enabledCount " 步 · embeddedAuto=" this.embeddedAuto
            . " precheck=" this.extractPrecheck " sameName=" (this.extractToSameNameFolder ? 1 : 0)
            . " nesting=" (this.nesting ? 1 : 0) "/" (this.nestingMuilt ? 1 : 0)
            . " copyTo=" (this.copyTo ? 1 : 0) " mojibakeFix=" this.mojibakeFix
        return FlowTraceFormat("SmartZip 解压流程", meta, "configured", frames, "实时配置")
    }

    PreviewFlowDetail(id)
    {
        if id = "preview-connect"
            return "建立与设置窗口的连接、发送可预览归档列表、初始化视图/节点/探测/临时目录状态"
        if id = "preview-load"
            return "读取压缩包目录：7-Zip/复合 ZIP 尾部目录解析、文件名编码探测/重试、排除参数、rename/deleteExp 规则投影、树渲染与缓存读写"
        if id = "preview-probe-plan"
            return "缓存命中检查、外层密码门（密码库/解锁/手动）、历史实际结果/预计结构模型选择、嵌套/自动识别开关门（与解压共用 nesting/nestingMuilt/embeddedAuto）、候选收集与后缀/内藏两阶段计划、自动探测开关；预计解压结构按同一布局/同名文件夹/重命名规则投影"
        if id = "preview-password"
            return "外层/内层密码阶段：密码库候选/验证/复用、手动输入入口、内层自动尝试预算 " IniIntDefault("previewPasswordBudgetSec", 15) " 秒"
        if id = "preview-node-probe"
            return "逐节点执行 Pipeline('preview-probe')：每展开一层内层/内藏包就递归进入下一嵌套预览帧，重复同一 preview-probe 流程（对应解压流程里的嵌套解压帧）；预览只投影目录与规则，不实际解压/复制/删除；层数受 previewMaxNested / 深度上限约束"
        if id = "preview-close"
            return "回溯清理：停止探测、断开设置窗口连接、删除预览临时目录/别名目录"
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
        frames.Push({ id: 1, depth: 0,
            label: "预览会话帧（最外层压缩包：目录/编码/规则投影/密码/探测计划；每展开一层内层包会递归压入嵌套预览帧）",
            status: "Pipeline 注册", steps: sessionSteps })
        probe := PreviewProbePipelineSpec()
        layerLabels := [
            "预览探测帧 · 外层压缩包（Pipeline('preview-probe')，同样受嵌套/内嵌开关控制）",
            "嵌套预览帧 1 · 内层压缩包（由 suffix/direct/embedded 展开后压入，再次执行同一预览流程：目录/重命名规则/密码验证/内嵌探测递归应用）",
            "更深嵌套预览帧 2（递归模板：若内层仍含压缩包/内藏包，继续重复同一 preview-probe 流程，直到达到 previewMaxNested/候选/体积/深度上限）"
        ]
        for layer in [1, 2, 3]
        {
            probeSteps := []
            for st in probe.steps
            {
                enabled := autoOn
                if st.id = "embedded-expand" && !embOn
                    enabled := false
                detail := this.PreviewFlowDetail(st.id)
                if layer >= 2
                    detail := "嵌套层 " (layer - 1) "：" detail
                status := enabled ? (layer = 3 ? "按需递归" : "已启用") : "未启用"
                probeSteps.Push({ order: st.order, id: st.id, status: status, detail: detail })
            }
            frames.Push({ id: frames.Length + 1, depth: layer,
                label: layerLabels[layer],
                status: autoOn ? (layer = 3 ? "按需递归" : "已启用") : "未启用",
                steps: probeSteps })
        }
        frames.Push({ id: frames.Length + 1, depth: 0,
            label: "预览收尾帧（所有嵌套预览层完成/取消后回溯清理）",
            status: "Pipeline 注册",
            steps: [ { order: 90, id: "preview-close", status: "已启用", detail: this.PreviewFlowDetail("preview-close") } ] })
        meta := "注册表: preview-session " session.steps.Length " 步 + preview-probe " probe.steps.Length " 步 · 嵌套预览: 每展开一层递归进入下一嵌套帧（与解压嵌套帧共用 nesting/nestingMuilt/embeddedAuto、规则与布局投影；只投影不实际解压/复制/删除） · previewAutoProbe=" (autoOn ? 1 : 0)
            . " embeddedAuto=" IniIntDefault("embeddedAuto", 1) " previewMaxNested=" IniIntDefault("previewMaxNested", 30) " previewCache=" IniIntDefault("previewCache", 1)
            . " · 规则: " this.FlowRuleSummary()
        return FlowTraceFormat("SmartZip 预览流程", meta, "configured", frames, "实时配置")
    }




