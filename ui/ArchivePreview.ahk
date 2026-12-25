class ArchivePreview
{
    connection := 0
    process := 0
    pageSize := 250
    ; 预览展开后的树缓存上限：节点过多时不写缓存，避免把整棵大树复制进缓存文件。
    maxTreeCacheNodes := 4000
    ; 预览后台探测上限：候选数、展开数、单个候选解出/扫描的大小上限。
    maxProbeCandidates := 60
    maxProbeTotal := 80
    maxNested := 30
    maxEmbeddedProbes := 12
    maxProbeBytes := 10737418240

    __New(zip)
    {
        this.zip := zip
        this.rules := { renameName: Map(), renameExp: Map(), deleteExp: [] }
        ini.ReadLoop("renameName", this.rules.renameName, , true)
        ini.ReadLoop("renameExp", this.rules.renameExp, , true)
        ini.ReadLoop("deleteExp", this.rules.deleteExp)
        this.excludeArgs := zip.ExcludeArguments(true)
        this.openTempDirs := []
        this.previewTempDirs := []
        this.polyglot := false
        this.polyglotParsed := false
        this.polyglotEntries := Map()
        this.detectedCodePage := ""
        this.deferred := []
        this.probeSerial := 0
        this.probeActive := false
        this.probeStage := 0
        this.probeIndex := 0
        this.probeNodes := []
        this.probeStepSerial := 0
        this.probeAbort := false
        ; 树旁常驻的内藏识别状态；只由探测回调更新，本次预览内不被视图切换清空。
        this.embeddedState := ""
        this.embeddedStatusText := ""
        this.embeddedLastState := ""
        this.embeddedLastText := ""
        this.embeddedScanDone := false
        this.statusOnly := false
        ; 大体积载体无法低成本解出时，用指纹匹配的上次实际结果补内藏层级（只补已核对目录骨架）。
        this.historyEvidenceUsed := 0
        this.historyEvidenceCarrier := ""
        this.historyEvidenceSizeText := ""
        this.historyEvidenceReason := ""
        this.historyEvidenceTime := ""
        this.historyEvidenceStale := false
        this.historyEvidenceNote := ""
        ; 内藏候选未检查的具体对象与原因；状态栏据此写出文件名/体积，不只给计数。
        this.embeddedSkipDetails := []
        this.probeProgressLabel := ""
        this.probeProgressTick := 0
        this.probeActivityTick := 0
        this.probeDiskSkipped := 0
        ; 内藏候选总数（含因加密/体积/深度/预算/临时盘未真正检查的）与临时盘不足计数，
        ; 完成文案用它们给出「已检查 N 个候选」和跳过原因分类。
        this.probeEmbeddedExamined := 0
        this.probeEmbeddedChecked := 0
        this.probeEmbeddedDiskSkipped := 0
        ; 后缀规则阶段解出的临时文件与失败原因，供内藏探测兜底复用，避免重复解出。
        this.suffixMaterialized := ""
        this.suffixFail := ""
        this.directFail := ""
        ; 预览展开树缓存：命中后直接复用上次解析好的内层结构，不重新扫描。
        this.cacheTreeUsed := false
        this.cacheTreeView := 0
        this.cacheTreeTime := ""
        this.cacheTreeState := ""
        this.cacheTreeText := ""
        ; 加密包自动取密码：先试密码库，未命中再问主人；同一窗口跳过一次后不再自动弹。
        this.passwordSource := ""
        this.passwordSkipped := false
        this.passwordLibraryTried := false
        this.passwordHeaderLocked := false
        this.passwordRowBusy := false
        ; 持久一点的密码入口提示：未命中/跳过后别被随后的探测结果立刻盖掉。
        this.passwordNotice := ""
        ; 本次预览已验证通过的密码：在文件列表右侧展示并点击复制；不进日志/配置。
        this.foundPassword := ""
        this.foundPasswordSource := ""
        this.foundPasswordScope := ""
        this.pwStage := ""
        this.pwIndex := 0
        this.pwCandidates := []
        this.pwCancel := false
        this.pwAuto := true
        this.pwStarted := 0
        this.pwUnknown := 0
        this.pwTargetInner := false
        this.lockedInnerPath := ""
        this.lockedInnerHeaderLocked := false
        this.aesCache := Map()
        ; 每一层压缩包各自记住已验证的密码；内层只复用本次预览已验证的密码，不再枚举密码库。
        this.archivePasswords := Map()
        this.recentPasswords := []
        this.archivePasswordSkipped := Map()
        this.manualTarget := ""
        this.manualHeaderLocked := false
        this.lastManualUnverified := false
        this.libraryPasswordsCache := ""
        this.libraryPasswordsLoaded := false
    }

    Show()
    {
        this.connection := SmartZipWindowConnection(SmartZipWindowConnection.ExecutablePath(), "preview", ini.appearance)
        try
        {
            choices := []
            for path in this.zip.arr
            {
                SplitPath(path, &name, &parent)
                choices.Push(name "    ·    " parent)
            }
            this.connection.Send("archives", choices*)
            this.selected := this.viewMode := 1
            this.nodeSerial := 0
            this.deferred := []
            this.probeSerial := 0
            this.probeActive := false
            this.userChoseView := false
            this.Load()
            this.StartProbe()
            loop
            {
                ; 阻塞的探测步骤期间收到的界面消息先缓存，回到主循环后按顺序处理。
                if this.deferred.Length
                {
                    if this.Dispatch(this.deferred.RemoveAt(1))
                        return
                    continue
                }
                state := this.connection.Receive(&args)
                if state = -1
                    return
                if state = 0
                {
                    if this.probeActive
                        this.ProbeStep()
                    else
                        Sleep(20)
                    continue
                }
                if this.Dispatch(args)
                    return
            }
        }
        finally
        {
            this.probeActive := false
            this.probeSerial++
            this.connection.Stop()
            for dir in this.openTempDirs
                try DirDelete(dir, 1)
            for dir in this.previewTempDirs
                try DirDelete(dir, 1)
        }
    }

    Dispatch(args)
    {
        ; unlock 的第二项是明文密码，不能写进调试日志。
        this.ProbeLog("dispatch " args[1] " " (args[1] = "unlock" ? "(redacted)" : args.Length > 2 ? args[2] : ""))
        switch args[1]
        {
            case "select":
                this.ResetPasswordFlow()
                this.selected := Integer(args[2])
                this.AbortProbe()
                this.deferred := []
                this.Load()
                this.StartProbe()
            case "view":
                this.viewMode := Integer(args[2])
                this.userChoseView := true
                this.AbortProbe()
                this.deferred := []
                this.ShowTree()
                this.StartProbe()
            case "unlock":
                this.ResetPasswordFlow()
                this.passwordSource := "user"
                this.AbortProbe()
                this.deferred := []
                this.Load(args[2])
                this.StartProbe()
            case "ask-password":
                this.AskPasswordExplicit()
            case "cancel-password":
                if this.probeActive && this.passwordRowBusy
                {
                    this.pwCancel := true
                    this.TrySend("password", "1", "0", "0", "正在取消密码库尝试…")
                }
            case "expand":
                if this.pending.Has(args[2])
                    this.RenderPage(this.pending.Delete(args[2]), args[2], 1)
            case "more":
                if this.more.Has(args[2])
                {
                    data := this.more.Delete(args[2])
                    this.RenderPage(data[1], data[2], data[3], args[2])
                }
            case "extract":
                if this.Extract()
                    return true
            case "expand-node":
                if this.nodeRefs.Has(args[2])
                {
                    ref := this.nodeRefs[args[2]]
                    expanded := this.ExpandFileNode(ref.node, 1, true)
                    if expanded
                    {
                        this.ApplyExpandedNode(ref.node, expanded)
                        this.TrySend("status", "已展开内层压缩包。")
                    }
                    else
                        this.TrySend("status", "未能展开内层压缩包。")
                }
                else
                    this.TrySend("status", "预览已刷新，请重新选择文件。")
            case "extract-file":
                this.ExtractFile(args[2], args[3], args[4])
            case "extract-many":
                this.ExtractFiles(args)
            case "open-file":
                this.OpenFile(args[2], args[3], args[4])
        }
        return false
    }

    Load(password := "")
    {
        this.path := this.zip.arr[this.selected]
        this.AbortProbe()
        this.probed := Map()
        this.probeNote := ""
        this.nodeIds := Map(), this.nodeParents := Map()
        this.password := password
        this.archivePasswords := Map()
        this.recentPasswords := []
        this.archivePasswordSkipped := Map()
        this.manualTarget := ""
        this.manualHeaderLocked := false
        this.lockedInnerPath := ""
        this.lockedInnerHeaderLocked := false
        this.ClearFoundPassword()
        if password != ""
            this.SetArchivePassword(this.path, password)
        this.encrypted := false
        this.target := ""
        this.detectedCodePage := ""
        this.renames := []
        this.canView := this.canUnlock := this.canExtract := false
        this.summary := this.detail := this.hint := ""
        this.source := this.output := ""
        this.pending := Map(), this.more := Map()
        for dir in this.previewTempDirs
            try DirDelete(dir, 1)
        this.previewTempDirs := []
        this.nestedCount := 0
        this.nesting := ini.nesting = "1"
        this.nestingMuilt := ini.nestingMuilt = "1"
        this.embeddedAuto := ini.embeddedAuto = "" ? 1 : Integer(ini.embeddedAuto)
        this.embeddedState := ""
        this.embeddedStatusText := ""
        this.embeddedLastState := ""
        this.embeddedLastText := ""
        this.embeddedScanDone := false
        this.statusOnly := false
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
        this.probeEmbeddedExamined := 0
        this.probeEmbeddedChecked := 0
        this.probeEmbeddedDiskSkipped := 0
        this.fileHash := ""
        this.lastResult := ""
        this.polyglot := false
        this.polyglotParsed := false
        if ini.previewCache
        {
            this.TrySend("status", "正在校验文件指纹…")
            this.fileHash := PreviewFileHash(this.path)
            this.lastResult := this.ReadActualResult(this.fileHash)
        }
        ; 有上次实际结果时默认打开该视图；用户手动切换后同一窗口内不再拉回。
        if !this.userChoseView
        {
            if this.lastResult
                this.viewMode := 3
            else if this.viewMode = 3
                this.viewMode := 1
        }
        ; 先给树旁状态区一个本次预览的真实起点；只读预览不会在后台展开嵌套或内藏压缩包。
        if !this.embeddedAuto
            this.EmbeddedStatus("disabled", this.EmbeddedDisabledText())
        else
            this.EmbeddedStatus("pending", "正在准备只读预览…")
        this.TrySend("status", "正在读取压缩包目录…")
        try
        {
            if DirExist(this.path)
                throw Error("请选择要预览的压缩包。")
            if ini.partSkip && !this.zip.IsPart(this.path)
                throw Error("这是后续分卷。请从第一卷打开预览。")

            listing := this.LoadListing(password, "", true)
            if !listing.readable && !listing.locked
            {
                ;MP4+ZIP 等复合文件：7-Zip 读不了前置数据后的 ZIP，直接读尾部目录
                poly := this.zip.IsArchiveFile(this.path) ? this.ReadZipTailListing(this.path) : ""
                if poly
                {
                    listing := poly
                    this.polyglotParsed := true
                    this.polyglot := !this.HasArchiveHead(this.path)
                }
            }
            if listing.locked
            {
                this.encrypted := true
                this.passwordHeaderLocked := true
                this.summary := "已加密 · 目录需要密码"
                this.detail := password != "" ? "密码未能打开目录，请检查密码后重试。" : "将自动尝试密码库，命中后查看文件数、大小和结构。"
                this.hint := "此处输入的密码仅用于预览。"
                this.canUnlock := password != ""
                this.canExtract := true
                if password != ""
                    this.ShowPasswordEntry("密码未能打开目录，请重新输入。")
                return
            }
            this.passwordHeaderLocked := false
            if !listing.readable
                throw Error(listing.incomplete ? "压缩包不完整，请检查文件是否已下载完整、分卷是否齐全。"
                    : "无法读取压缩包目录。文件可能已损坏，或格式不受支持。")

            this.encrypted := listing.encrypted || password != ""
            if this.password != "" && this.passwordSource != ""
                this.SetFoundPassword(this.password, this.passwordSource = "library" ? "library" : "user", "outer")
            this.source := listing.root
            this.AttachArchiveContext(this.source.items, this.path)
            size := listing.root.unknown && !listing.root.bytes ? "未知"
                : (listing.root.unknown ? "至少 " : "") this.zip.SizeText(listing.root.bytes)
            this.summary := listing.root.files " 个文件    ·    解压后 " size
                . "    ·    " (listing.encrypted || password != "" ? "已加密" : listing.incomplete ? "加密状态未知" : "未加密")
            top := listing.root.items.Length
            this.detail := "包内顶层 " top " 项（" listing.root.dirs.Count " 个文件夹、" (top - listing.root.dirs.Count) " 个文件）"
            this.canExtract := true
            this.hint := "预计结构按当前解压设置计算；改名规则已应用。嵌套压缩包可选中后点「预览内层」查看。"
            if listing.incomplete
                this.hint := "压缩包可能不完整。以上统计和目录来自已读取的条目。"
            else
            {
                this.TrySend("status", "正在应用解压规则…")
                filtered := this.PolyglotListing(this.excludeArgs)
                if !filtered
                    filtered := this.excludeArgs ? this.LoadListing(password, this.excludeArgs) : listing
                if filtered.readable && !filtered.incomplete
                {
                    this.PlanOutput(filtered.root)
                    if this.output
                    {
                        this.AttachArchiveContext(this.output.items, this.path)
                        if this.planConditional
                            this.hint := "目录为预计结果。嵌套包、改名和同名冲突以实际结果为准。"
                        this.AppendRenameHint()
                    }
                }
                else
                    this.hint := "无法预览应用排除规则后的目录。可切换到「包内目录」。"
            }
            if this.polyglot
                this.hint := "这是复合压缩包：前置数据后附带的 ZIP，已直接读取尾部目录。" (this.hint ? " " this.hint : "")
            if !this.output && this.viewMode != 3
                this.viewMode := 2
            this.TryApplyCachedTree(this.viewMode)
            this.ShowTree()
            this.canView := true
        }
        catch as err
        {
            if this.source
            {
                this.hint := "无法计算预计解压结构：" err.Message
                if this.viewMode != 3
                    this.viewMode := 2
                this.canView := true
                this.ShowTree()
            }
            else
            {
                this.summary := "无法预览"
                this.hint := err.Message
            }
        }
        finally
        {
            ; 命中密码后，状态区写明密码来源，方便主人确认这次是谁提供的密码。
            if this.password != "" && this.passwordSource != "" && this.canView
            {
                note := this.passwordSource = "library" ? "密码来自密码库" : "密码由你输入"
                if !InStr(this.hint, note)
                    this.hint := note "。" (this.hint ? this.hint : "")
            }
            ; 已经不需要密码（没加密或已有密码）时收起状态区的密码入口。
            if !this.encrypted || this.password != ""
                this.TrySend("password", "0", "0", "0", "")
            ; 默认打开「上次实际结果」时，ShowTree() 已发送结果视图的 state；
            ; 不能再用预计结构的 hint 覆盖它。
            if !(this.viewMode = 3 && this.canView)
                this.connection.Send("state", this.summary, this.detail, this.hint,
                    this.viewMode, this.canView, this.canUnlock, this.canExtract)
            ; 在 state/tree 之后发送，保证列表右侧的密码标签与目录一起出现。
            if this.foundPassword != ""
                this.SendFoundPassword()
        }
    }

    Extract()
    {
        codePage := this.detectedCodePage != "" ? this.detectedCodePage : this.zip.commandOptions.values.Get("code-page", "")
        try this.zip.StartTask({ action: "x", options: [], sources: [this.path], codePage: codePage })
        catch as err
        {
            this.connection.Send("error", "无法启动智能解压。`n" err.Message)
            return false
        }
        this.connection.Send("close")
        return true
    }

    AttachArchiveContext(items, archivePath)
    {
        for item in items
        {
            item.archivePath := archivePath
            if item.folder
                this.AttachArchiveContext(item.items, archivePath)
        }
    }

    ExpandFolderTop(items, depth := 1, force := false)
    {
        i := 1
        while i <= items.Length
        {
            node := items[i]
            if !node.folder && this.IsArchiveNode(node)
            {
                expanded := this.ExpandFileNode(node, depth, force)
                if expanded
                    items[i] := expanded
            }
            i++
        }
    }

    ; ===== 后台渐进探测：先后缀规则、再内藏压缩包 =====
    ; 只在预览进程里做列目录/解出候选到隔离临时目录，不修改源包，也不启动真实解压任务。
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
        ; 收敛为只读预览：后台不再自动展开嵌套压缩包，也不再探测/切片/解出隐藏的内藏压缩包。
        ; 外层加密包仍由上面的密码阶段自动尝试密码库并解锁；内层由用户显式点「预览内层」按需展开。
        if !this.embeddedAuto
            this.EmbeddedStatus("disabled", this.EmbeddedDisabledText())
        else
            this.EmbeddedStatus("none", "本次没有实际检查内藏候选：只读预览不自动展开嵌套压缩包，也不自动解出隐藏的内藏压缩包")
        this.ProbeLog("readonly preview skip auto nested/embedded probe view=" this.viewMode)
        this.WriteTreeCache()
        this.SendProbeDone("只读预览：未自动展开嵌套或内藏压缩包")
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

    TrySuffixExpand(node)
    {
        this.suffixFail := ""
        this.suffixMaterialized := ""
        rule := this.SuffixRuleFor(node)
        if !rule
        {
            this.suffixFail := "norule"
            return ""
        }
        if node.HasOwnProp("bytes") && node.bytes > this.ProbeByteLimit()
        {
            this.probeSkipBig++
            this.suffixFail := "size"
            if this.embeddedAuto && this.IsEmbeddedShape(node)
                this.NoteEmbeddedSkip("size", node)
            return ""
        }
        if this.nestedCount >= this.maxNested
        {
            this.probeLimit++
            this.suffixFail := "limit"
            if this.embeddedAuto && this.IsEmbeddedShape(node)
                this.NoteEmbeddedSkip("limit", node)
            return ""
        }
        ; 条目本身加密且没有密码时，改名后 7-Zip 只会等待密码直到超时；先直接说明原因，
        ; 由内藏探测兜底记录「已加密，未检查」。
        srcArchive := node.HasOwnProp("archivePath") && node.archivePath ? node.archivePath : this.path
        if node.HasOwnProp("encrypted") && node.encrypted && this.ArchivePassword(srcArchive) = ""
        {
            this.suffixFail := "materialize"
            this.NotePassword()
            return ""
        }
        try
        {
            this.nestedCount++
            this.ProbeLog("suffix materialize " node.path)
            this.SetProbePhase("正在解出嵌套候选", node)
            materialized := this.MaterializeProbeEntry(srcArchive, node.path, this.ProbeExtractTimeout(node), this.ProbeExtractBudgetBytes(node), node)
            this.ProbeLog("suffix materialized " materialized)
            if !materialized
            {
                ; 加密/无密码、临时盘不足、解出失败都走这里；具体原因由内藏探测兜底再判一次。
                this.suffixFail := "materialize"
                return ""
            }
            this.suffixMaterialized := materialized
            if this.ProbeCancelled()
            {
                this.suffixFail := "cancel"
                return ""
            }
            alias := this.CreateProbeAlias(materialized, rule.target)
            this.ProbeLog("suffix alias " alias)
            this.SetProbePhase("正在读取内层目录", node)
            resolved := this.ReadListingWithAuto(alias, node, ObjBindMethod(this, "ProbeCancelled"), true, "内层压缩包", false)
            this.ProbeLog("suffix listed ok=" (resolved.ok ? "yes" : "no"))
            if this.ProbeCancelled()
            {
                this.suffixFail := "cancel"
                return ""
            }
            if !resolved.ok
            {
                this.suffixFail := resolved.HasOwnProp("locked") && resolved.locked ? "locked" : "unreadable"
                if this.suffixFail = "locked"
                    this.NotePassword()
                return ""
            }
            listing := resolved.listing
            if !listing || (listing.HasOwnProp("locked") && listing.locked)
            {
                this.suffixFail := "unreadable"
                return ""
            }
            if !listing.readable
            {
                ; 典型情况：mp4 前缀 + ZIP 的 polyglot，7-Zip 只改后缀读不出来，需要切片做签名探测。
                this.suffixFail := "unreadable"
                return ""
            }
            expanded := this.BuildExpandedNode(node, listing, alias, ObjBindMethod(this, "ProbeCancelled"), resolved.password)
            this.ProbeLog("suffix expanded=" (expanded ? "yes" : "no"))
            if expanded
                this.probeSuffixOK++
            else
                this.suffixFail := "damaged"
            return expanded
        }
        catch as err
        {
            this.suffixFail := "error"
            this.ProbeLog("suffix error " err.Message)
            return ""
        }
    }

    TryDirectExpand(node)
    {
        this.directFail := ""
        if this.nestedCount >= this.maxNested
        {
            this.directFail := "limit"
            this.probeLimit++
            if this.embeddedAuto && this.IsEmbeddedShape(node)
                this.NoteEmbeddedSkip("limit", node)
            return ""
        }
        if node.HasOwnProp("bytes") && node.bytes > this.ProbeByteLimit()
        {
            this.directFail := "size"
            this.probeSkipBig++
            if this.embeddedAuto && this.IsEmbeddedShape(node)
                this.NoteEmbeddedSkip("size", node)
            return ""
        }
        srcArchive := node.HasOwnProp("archivePath") && node.archivePath ? node.archivePath : this.path
        if node.HasOwnProp("encrypted") && node.encrypted && this.ArchivePassword(srcArchive) = ""
        {
            this.directFail := "locked"
            this.NotePassword()
            if this.embeddedAuto && this.IsEmbeddedShape(node)
                this.NoteEmbeddedSkip("encrypted", node)
            return ""
        }
        if !this.ProbeDiskBudget(this.ProbeExtractBudgetBytes(node), node, "解出嵌套候选")
        {
            this.directFail := "disk"
            return ""
        }
        this.nestedCount++
        try
        {
            this.SetProbePhase("正在解出嵌套压缩包", node)
            inner := this.ExtractNestedArchive(srcArchive, node.path, this.ProbeExtractTimeout(node), ObjBindMethod(this, "ProbeCancelled"),
                ObjBindMethod(this, "ProbeBytes"))
            if this.ProbeCancelled()
            {
                this.directFail := "cancel"
                return ""
            }
            this.SetProbePhase("正在读取内层目录", node)
            resolved := this.ReadListingWithAuto(inner, node, ObjBindMethod(this, "ProbeCancelled"), true, "内层压缩包", false)
            if this.ProbeCancelled()
            {
                this.directFail := "cancel"
                return ""
            }
            if !resolved.ok
            {
                if resolved.HasOwnProp("locked") && resolved.locked
                {
                    this.directFail := "locked"
                    this.NotePassword()
                }
                else
                    this.directFail := "unreadable"
                return ""
            }
            listing := resolved.listing
            if !listing || !listing.readable || listing.locked
            {
                this.directFail := (listing && listing.locked) ? "locked" : "unreadable"
                return ""
            }
            expanded := this.BuildExpandedNode(node, listing, inner, ObjBindMethod(this, "ProbeCancelled"), resolved.password)
            if expanded
                this.probeDirectOK++
            else
                this.directFail := "damaged"
            return expanded
        }
        catch
        {
            this.directFail := "error"
            return ""
        }
    }

    ; preparedPath：后缀规则阶段已经解出的临时文件，可直接复用，避免同一候选解出两次。
    ; provenArchive：后缀规则已经成功展开，内容确认是压缩包，可跳过文本/过小的形状过滤。
    ; preparedCounted：后缀阶段已经计入 nestedCount，复用同一临时文件时不再重复计数。
    TryEmbeddedExpand(node, preparedPath := "", provenArchive := false, preparedCounted := false)
    {
        if !this.IsEmbeddedCandidate(node, provenArchive)
            return ""
        this.probeEmbeddedExamined++
        if this.nestedCount >= this.maxNested
        {
            this.probeLimit++
            this.probeEmbeddedLimitSkipped++
            this.NoteEmbeddedSkip("limit", node)
            return ""
        }
        if node.HasOwnProp("bytes") && node.bytes > this.ProbeByteLimit()
        {
            this.probeSkipBig++
            this.probeEmbeddedSizeSkipped++
            this.NoteEmbeddedSkip("size", node)
            ; 体积限制阻止重新解出时，若指纹匹配的上次实际结果已确认内藏层级，补目录骨架。
            evidence := this.HistoryEvidenceFor(node)
            if evidence
                return evidence
            return ""
        }
        srcArchive := node.HasOwnProp("archivePath") && node.archivePath ? node.archivePath : this.path
        if node.HasOwnProp("encrypted") && node.encrypted && this.ArchivePassword(srcArchive) = ""
        {
            this.NotePassword()
            this.probeEmbeddedPasswordSkipped++
            this.NoteEmbeddedSkip("encrypted", node)
            evidence := this.HistoryEvidenceFor(node, "候选加密未检查")
            if evidence
                return evidence
            return ""
        }
        this.embeddedProbes++
        cancel := ObjBindMethod(this, "ProbeCancelled")
        progress := ObjBindMethod(this, "ProbeBytes")
        try
        {
            if !preparedCounted
                this.nestedCount++
            beforeBlocked := this.probePasswordBlocked
            beforeDisk := this.probeDiskSkipped
            this.SetProbePhase("正在解出内藏候选", node)
            materialized := preparedPath != "" && FileExist(preparedPath) ? preparedPath
                : this.MaterializeProbeEntry(srcArchive, node.path, this.ProbeExtractTimeout(node), this.ProbeExtractBudgetBytes(node), node)
            if !materialized || this.ProbeCancelled()
            {
                if !this.ProbeCancelled()
                {
                    if this.probeDiskSkipped > beforeDisk
                        return ""
                    if this.probePasswordBlocked > beforeBlocked
                    {
                        this.probeEmbeddedPasswordSkipped++
                        this.NoteEmbeddedSkip("encrypted", node)
                    }
                    else
                    {
                        this.probeEmbeddedUnreadable++
                        this.NoteEmbeddedSkip("unreadable", node)
                    }
                }
                return ""
            }
            this.SetProbePhase("正在扫描内藏签名", node)
            this.probeEmbeddedChecked++
            probe := EmbeddedArchive.Probe(materialized, cancel, progress)
            if this.ProbeCancelled() || (probe.HasOwnProp("cancelled") && probe.cancelled)
                return ""
            if !probe.found
            {
                if probe.failure = "damaged"
                {
                    this.probeDamaged++
                    this.probeEmbeddedDamagedSkipped++
                    this.NoteEmbeddedSkip("damaged", node)
                }
                else if probe.failure = "error"
                {
                    this.probeEmbeddedUnreadable++
                    this.NoteEmbeddedSkip("unreadable", node)
                }
                return ""
            }
            ; 命中数按实际探测结果统计，包含随后因密码/结构无法展开的包。
            this.probeEmbeddedFound++
            endKnown := !probe.HasOwnProp("endKnown") || probe.endKnown
            if !endKnown
            {
                this.NotePassword("内藏压缩包使用了加密头，预览无法确认结束位置。")
                this.NoteEmbeddedSkip("locked", node, "内藏包使用了加密头")
                return ""
            }
            scanPath := materialized
            size := FileGetSize(materialized)
            if probe.offset > 0 || probe.end < size
            {
                if !this.ProbeDiskBudget(probe.end - probe.offset + 268435456, node, "复制内藏切片")
                    return ""
                dir := this.NewProbeTempDir("embedded")
                scanPath := RTrim(dir, "\") "\slice." probe.ext
                this.SetProbePhase("正在复制内藏切片", node)
                if !EmbeddedArchive.Slice(materialized, probe.offset, probe.end, scanPath, cancel, progress)
                {
                    try FileDelete(scanPath)
                    if this.ProbeCancelled()
                        return ""
                    this.probeDamaged++
                    this.probeEmbeddedDamagedSkipped++
                    this.NoteEmbeddedSkip("damaged", node)
                    return ""
                }
            }
            ext := RegExMatch(scanPath, "\.([^./\\]+)$", &m) ? StrLower(m[1]) : ""
            if probe.ext != "" && ext != StrLower(probe.ext)
                scanPath := this.CreateProbeAlias(scanPath, probe.ext)
            this.SetProbePhase("正在读取内藏目录", node)
            resolved := this.ReadListingWithAuto(scanPath, node, cancel, true, "内藏压缩包", false)
            if this.ProbeCancelled()
                return ""
            if !resolved.ok
            {
                if resolved.HasOwnProp("locked") && resolved.locked
                {
                    this.NotePassword()
                    this.NoteEmbeddedSkip("locked", node)
                    this.lockedInnerPath := scanPath
                    this.lockedInnerHeaderLocked := true
                }
                else
                    this.NoteEmbeddedSkip("unreadable", node)
                return ""
            }
            listing := resolved.listing
            if !listing || !listing.readable || listing.locked
            {
                this.NoteEmbeddedSkip("unreadable", node)
                return ""
            }
            expanded := this.BuildExpandedNode(node, listing, scanPath, cancel, resolved.password)
            if expanded
                this.probeEmbeddedOK++
            return expanded
        }
        catch
        {
            return ""
        }
    }

    BuildExpandedNode(node, listing, archivePath, cancel := 0, password := unset)
    {
        try
        {
            pw := IsSet(password) ? password : this.ArchivePassword(archivePath)
            if (listing.HasOwnProp("locked") && listing.locked) || !listing.readable
                return ""
            filtered := this.excludeArgs
                ? this.ReadListingFor(archivePath, pw, this.excludeArgs, false, cancel)
                : listing
            if !filtered.readable || filtered.incomplete
                filtered := listing
            inner := this.ProjectChildren(filtered.root)
            if !inner.items.Length
                return ""
            folderName := node.name
            ; 用条目真实后缀去掉扩展名再按现有归档命名规则取文件夹名。
            if node.HasOwnProp("path") && node.path != ""
            {
                SplitPath(node.path, , , &entryExt)
                suffix := entryExt != "" ? "." entryExt : ""
                if suffix != "" && SubStr(folderName, -StrLen(suffix)) = suffix
                    folderName := SubStr(folderName, 1, -StrLen(suffix))
            }
            if folderName = ""
                folderName := node.name
            expanded := inner.items.Length = 1 ? inner.items[1]
                : { name: this.zip.ArchiveOutputFolderName(folderName, "smart"), folder: true, items: inner.items }
            this.AttachArchiveContext([expanded], archivePath)
            return expanded
        }
        catch
        {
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
    PollControl()
    {
        loop
        {
            state := this.connection.Receive(&args)
            if state = -1
            {
                this.probeAbort := true
                return true
            }
            if state = 0
                return false
            this.ProbeLog("poll msg " args[1])
            this.deferred.Push(args)
            switch args[1]
            {
                case "select", "view", "unlock", "extract", "close":
                    this.probeAbort := true
                    this.probeAbortMsg := args[1]
                    this.ProbeLog("poll abort " args[1])
                    return true
            }
        }
    }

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

    LibraryPasswords()
    {
        if this.libraryPasswordsLoaded
            return this.libraryPasswordsCache
        ; 预览进程原先没有初始化密码库（this.password 不存在），必须先补齐最小状态；
        ; 外部密码库读取和「密码库保护」解锁都复用任务侧同一套限时/提示机制。
        this.libraryPasswordsLoaded := true
        this.libraryPasswordsCache := []
        try this.zip.PreparePreviewPasswordLibrary()
        catch
            return this.libraryPasswordsCache
        try this.zip.EnsureTaskPasswordLibrary()
        catch
            return this.libraryPasswordsCache
        if !this.zip.HasOwnProp("password")
            return this.libraryPasswordsCache
        list := [], seen := Map()
        for value in this.zip.password
        {
            if value = "" || seen.Has(value)
                continue
            seen[value] := true
            list.Push(value)
        }
        this.libraryPasswordsCache := list
        return list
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
        if noCandidates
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
            : auto ? "密码库没有命中。" : ""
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
        return 15000
    }

    ; 手动输入/显式预览内层默认给 8 秒有界完整校验预算；自动密码库由 VerifyPassword 传入剩余总预算。
    VerifyPasswordFor(target, headerLocked, candidate, cancel := 0, fallbackBudgetMs := 8000)
    {
        if !target || !FileExist(target) || DirExist(target)
            return "no"
        enc := this.ZipEncryptionTarget(target)
        if IsObject(enc) && enc.kind = "aes"
            return this.CheckZipAesPassword(enc, candidate) ? "match" : "no"
        if IsObject(enc) && enc.kind = "zipcrypto"
            return this.CheckZipCryptoPassword(enc, candidate) ? "match" : "no"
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
    ZipEncryptionTarget(path)
    {
        if this.aesCache.Has(path)
            return this.aesCache[path]
        target := ""
        try target := this.ParseZipEncryption(path)
        catch
            target := ""
        this.aesCache[path] := target
        return target
    }

    ParseZipEncryption(path)
    {
        f := 0
        try
        {
            f := FileOpen(path, "r")
            if !f
                return ""
            size := f.Length
            if size < 22
                return ""
            tailLen := Min(size, 65557)
            f.Seek(size - tailLen)
            tail := Buffer(tailLen)
            if f.RawRead(tail, tailLen) != tailLen
                return ""
            eocd := -1
            i := tailLen - 22
            while i >= 0
            {
                if NumGet(tail, i, "UInt") = 0x06054B50
                {
                    commentLen := NumGet(tail, i + 20, "UShort")
                    if i + 22 + commentLen <= tailLen
                    {
                        eocd := i
                        break
                    }
                }
                i--
            }
            if eocd < 0
                return ""
            eocdAbs := size - tailLen + eocd
            cdSize := NumGet(tail, eocd + 12, "UInt")
            cdOff := NumGet(tail, eocd + 16, "UInt")
            cdAbs := 0
            ; Zip64：目录后紧跟 Zip64 EOCD(56) + 定位器(20) + EOCD(22)，用它们修正目录起点。
            if eocdAbs >= 76
            {
                f.Seek(eocdAbs - 20)
                locator := Buffer(20)
                if f.RawRead(locator, 20) = 20 && NumGet(locator, 0, "UInt") = 0x07064B50
                {
                    z64 := eocdAbs - 76
                    f.Seek(z64)
                    record := Buffer(56)
                    if f.RawRead(record, 56) = 56 && NumGet(record, 0, "UInt") = 0x06064B50
                    {
                        cdSize := NumGet(record, 40, "UInt64")
                        cdOff := NumGet(record, 48, "UInt64")
                        cdAbs := z64 - cdSize
                    }
                }
            }
            if !cdAbs
                cdAbs := eocdAbs - cdSize
            zipStart := cdAbs - cdOff
            if zipStart < 0
                return ""
            cdEnd := cdAbs + cdSize
            pos := cdAbs
            while pos + 46 <= cdEnd
            {
                f.Seek(pos)
                h := Buffer(46)
                if f.RawRead(h, 46) != 46
                    return ""
                if NumGet(h, 0, "UInt") != 0x02014B50
                    return ""
                flags := NumGet(h, 8, "UShort")
                method := NumGet(h, 10, "UShort")
                usize := NumGet(h, 20, "UInt")
                csize := NumGet(h, 24, "UInt")
                nameLen := NumGet(h, 28, "UShort")
                extraLen := NumGet(h, 30, "UShort")
                commentLen := NumGet(h, 32, "UShort")
                localOff := NumGet(h, 42, "UInt")
                if flags & 1
                {
                    strength := 0
                    extra := Buffer(extraLen > 0 ? extraLen : 1)
                    if extraLen
                    {
                        f.Seek(pos + 46 + nameLen)
                        if f.RawRead(extra, extraLen) != extraLen
                            return ""
                        j := 0
                        while j + 4 <= extraLen
                        {
                            id := NumGet(extra, j, "UShort")
                            sz := NumGet(extra, j + 2, "UShort")
                            if id = 0x9901 && sz >= 7
                                strength := NumGet(extra, j + 8, "UChar")
                            else if id = 1 && localOff = 0xFFFFFFFF && sz >= 8
                            {
                                off := j + 4
                                if usize = 0xFFFFFFFF
                                    off += 8
                                if csize = 0xFFFFFFFF
                                    off += 8
                                if off + 8 <= j + 4 + sz
                                    localOff := NumGet(extra, off, "UInt64")
                            }
                            j += 4 + sz
                        }
                    }
                    if method != 99 || strength < 1 || strength > 3
                    {
                        ; 传统 ZipCrypto：读 12 字节加密头并取校验字节（bit 3 置位用修改时间高字节，
                        ; 否则用 CRC 高字节），让 3.1GB 这类大条目也能快速校验密码。
                        if method = 99
                            return { kind: "other" }
                        f.Seek(zipStart + localOff)
                        lh := Buffer(30)
                        if f.RawRead(lh, 30) != 30 || NumGet(lh, 0, "UInt") != 0x04034B50
                            return ""
                        dataOff := zipStart + localOff + 30 + NumGet(lh, 26, "UShort") + NumGet(lh, 28, "UShort")
                        f.Seek(dataOff)
                        zh := Buffer(12)
                        if f.RawRead(zh, 12) != 12
                            return ""
                        header := Buffer(12)
                        DllCall("ntdll\RtlMoveMemory", "Ptr", header, "Ptr", zh, "UPtr", 12)
                        check := (flags & 8)
                            ? ((NumGet(h, 12, "UShort") >> 8) & 0xFF)
                            : ((NumGet(h, 16, "UInt") >> 24) & 0xFF)
                        return { kind: "zipcrypto", header: header, check: check }
                    }
                    keyLen := 32, saltLen := 16
                    if strength = 1
                        keyLen := 16, saltLen := 8
                    else if strength = 2
                        keyLen := 24, saltLen := 12
                    f.Seek(zipStart + localOff)
                    lh := Buffer(30)
                    if f.RawRead(lh, 30) != 30 || NumGet(lh, 0, "UInt") != 0x04034B50
                        return ""
                    dataOff := zipStart + localOff + 30 + NumGet(lh, 26, "UShort") + NumGet(lh, 28, "UShort")
                    f.Seek(dataOff)
                    sp := Buffer(saltLen + 2)
                    if f.RawRead(sp, saltLen + 2) != saltLen + 2
                        return ""
                    salt := Buffer(saltLen)
                    DllCall("ntdll\RtlMoveMemory", "Ptr", salt, "Ptr", sp, "UPtr", saltLen)
                    return { kind: "aes", keyLen: keyLen, saltLen: saltLen, salt: salt, pv0: NumGet(sp, saltLen, "UChar"), pv1: NumGet(sp, saltLen + 1, "UChar") }
                }
                pos += 46 + nameLen + extraLen + commentLen
            }
            return ""
        }
        finally
        {
            if f
                f.Close()
        }
    }

    CheckZipAesPassword(info, password)
    {
        pass := Buffer(StrPut(password, "UTF-8"))
        if pass.Size <= 1
            return false
        StrPut(password, pass, "UTF-8")
        total := info.keyLen * 2 + 2
        derived := Buffer(total)
        provider := 0
        try
        {
            if DllCall("bcrypt\BCryptOpenAlgorithmProvider", "Ptr*", &provider, "WStr", "SHA1", "Ptr", 0, "UInt", 8, "Int")
                return false
            if DllCall("bcrypt\BCryptDeriveKeyPBKDF2", "Ptr", provider, "Ptr", pass, "UInt", pass.Size - 1
                , "Ptr", info.salt, "UInt", info.saltLen, "UInt64", 1000, "Ptr", derived, "UInt", total, "UInt", 0, "Int")
                return false
            return NumGet(derived, info.keyLen * 2, "UChar") = info.pv0
                && NumGet(derived, info.keyLen * 2 + 1, "UChar") = info.pv1
        }
        finally
        {
            DllCall("ntdll\RtlZeroMemory", "Ptr", pass, "UPtr", pass.Size)
            if provider
                DllCall("bcrypt\BCryptCloseAlgorithmProvider", "Ptr", provider, "UInt", 0)
        }
    }

    ; 传统 ZipCrypto（PKWARE 加密）密码校验：只解密 12 字节加密头并比对最后一个校验字节。
    ; 这样目录不加密但条目加密、且唯一条目超过 16MB 的 ZIP（例如 3.1GB 的 .zKiQp/.KQ 包）
    ; 也能在密码库自动尝试时命中，不会再因为 TestEncryptedEntry 超限返回 unknown 被误判为未命中。
    CheckZipCryptoPassword(info, password)
    {
        pass := Buffer(StrPut(password, "UTF-8"))
        if pass.Size <= 1
            return false
        StrPut(password, pass, "UTF-8")
        key0 := 0x12345678, key1 := 0x23456789, key2 := 0x34567890
        one := Buffer(1)
        try
        {
            loop pass.Size - 1
            {
                NumPut("UChar", NumGet(pass, A_Index - 1, "UChar"), one)
                key0 := this.ZipCryptoCrc(key0, one)
                key1 := ((key1 + (key0 & 0xFF)) * 134775813 + 1) & 0xFFFFFFFF
                NumPut("UChar", (key1 >> 24) & 0xFF, one)
                key2 := this.ZipCryptoCrc(key2, one)
            }
            header := info.header
            loop 12
            {
                temp := (key2 | 2) & 0xFFFF
                plain := NumGet(header, A_Index - 1, "UChar") ^ (((temp * (temp ^ 1)) >> 8) & 0xFF)
                if A_Index = 12
                    return plain = info.check
                NumPut("UChar", plain, one)
                key0 := this.ZipCryptoCrc(key0, one)
                key1 := ((key1 + (key0 & 0xFF)) * 134775813 + 1) & 0xFFFFFFFF
                NumPut("UChar", (key1 >> 24) & 0xFF, one)
                key2 := this.ZipCryptoCrc(key2, one)
            }
            return false
        }
        finally
        {
            DllCall("ntdll\RtlZeroMemory", "Ptr", pass, "UPtr", pass.Size)
        }
    }

    ZipCryptoCrc(crc, byteBuf)
    {
        ; RtlComputeCrc32 返回的是带前后取反的完整 CRC，这里还原成 ZipCrypto 逐字节更新用的原始 CRC。
        inverted := DllCall("ntdll\RtlComputeCrc32", "UInt", (crc ^ 0xFFFFFFFF) & 0xFFFFFFFF, "Ptr", byteBuf, "UInt", 1, "UInt")
        return (inverted ^ 0xFFFFFFFF) & 0xFFFFFFFF
    }

    ExpandFileNode(node, depth, force := false)
    {
        if !this.IsArchiveNode(node) || depth > (force ? 8 : 4) || this.nestedCount >= (force ? 60 : 30)
        {
            this.planConditional := true
            return ""
        }
        ; 不因体积阈值弹「继续吗」确认框：按安全上限、超时和磁盘预算直接展开，失败时只写状态。
        if node.HasOwnProp("bytes") && node.bytes > this.ProbeByteLimit()
        {
            this.TrySend("status", "内层压缩包超过预览解出上限，未自动展开。")
            this.planConditional := true
            return ""
        }
        sourceArchive := node.HasOwnProp("archivePath") && node.archivePath ? node.archivePath : this.path
        parentPw := this.ArchivePassword(sourceArchive)
        if node.HasOwnProp("encrypted") && node.encrypted && parentPw = ""
        {
            if force
                this.archivePasswordSkipped.Delete(StrLower(sourceArchive))
            resolved := this.ReadListingWithAuto(sourceArchive, node, 0, true, "外层压缩包", false)
            if !resolved.ok
            {
                this.planConditional := true
                return ""
            }
            parentPw := resolved.password != "" ? resolved.password : this.ArchivePassword(sourceArchive)
            if StrLower(sourceArchive) = StrLower(this.path) && parentPw != ""
            {
                this.password := parentPw
                if this.passwordSource = ""
                    this.passwordSource := "user"
                this.RecordFoundPassword(parentPw, this.passwordSource, "outer")
            }
        }
        timeout := Max(force ? 120 : 15, this.ProbeExtractTimeout(node))
        if !this.ProbeDiskBudget(this.ProbeExtractBudgetBytes(node), node, "解出内层压缩包")
        {
            this.planConditional := true
            return ""
        }
        this.TrySend("status", "正在解出内层压缩包：" node.name)
        this.nestedCount++
        innerArchive := ""
        try
        {
            innerArchive := this.ExtractNestedArchive(sourceArchive, node.path, timeout)
            this.TrySend("status", "正在读取内层目录…")
            resolved := this.ReadListingWithAuto(innerArchive, node, 0, true, "内层压缩包", false)
            if !resolved.ok
            {
                if resolved.HasOwnProp("locked") && resolved.locked
                    this.hint := "部分嵌套压缩包需要密码，未能展开。"
                this.planConditional := true
                return ""
            }
            listing := resolved.listing
            innerPw := resolved.password
            if listing.locked || !listing.readable
            {
                this.planConditional := true
                return ""
            }
            filtered := this.excludeArgs ? this.ReadListingFor(innerArchive, innerPw, this.excludeArgs) : listing
            if !filtered.readable || filtered.incomplete
                filtered := listing
            inner := this.ProjectChildren(filtered.root)
            if !inner.items.Length
            {
                this.planConditional := true
                return ""
            }
            if inner.items.Length = 1
                expanded := inner.items[1]
            else
                expanded := { name: this.zip.ArchiveOutputFolderName(node.name, "smart"), folder: true, items: inner.items }
            this.AttachArchiveContext([expanded], innerArchive)
            ; 预览内层只展开用户本次选中的这一层；更深层嵌套需要再次显式点「预览内层」，
            ; 不在后台递归解出，避免预览时一路嵌套解压和多层试密码。
            return expanded
        }
        catch
        {
            this.planConditional := true
            return ""
        }
    }

    IsArchiveNode(node)
    {
        if node.folder || !node.HasOwnProp("path") || node.path = ""
            return false
        ext := RegExMatch(node.path, "\.([^./\\]+)$", &m) ? m[1] : ""
        return this.zip.IsArchiveExt(ext)
    }

    ; 测试用：允许用环境变量模拟更小的探测上限，验证超限文案；生产不设置时用 10 GB。
    ProbeByteLimit()
    {
        override := EnvGet("SMARTZIP_PREVIEW_MAX_PROBE_BYTES")
        return (override != "") ? Integer(override) : this.maxProbeBytes
    }

    ; 内藏探测需要先把条目解到临时目录，代价高；只对不像纯文本、体积够大、
    ; 且总量受控的候选尝试，避免普通压缩包里的每个小文件都被扫描。
    ; provenArchive：后缀规则已成功展开，内容已确认是压缩包，不再按形状过滤（仍受预算限制）。
    IsEmbeddedCandidate(node, provenArchive := false)
    {
        if !this.embeddedAuto || this.embeddedProbes >= this.maxEmbeddedProbes
            return false
        if provenArchive
            return true
        return this.IsEmbeddedShape(node)
    }

    ; 只判断「像内藏候选」的基础条件，不含自动识别开关和本次预算，供跳过原因统计复用。
    IsEmbeddedShape(node)
    {
        if node.folder || !node.HasOwnProp("path") || node.path = ""
            return false
        if node.HasOwnProp("bytes") && node.bytes > 0 && node.bytes < 256
            return false
        ext := StrLower(RegExMatch(node.path, "\.([^./\\]+)$", &m) ? m[1] : "")
        if ext != "" && InStr(" txt md json xml html htm css js ts cs ahk ps1 ini log csv yml yaml py java c h cpp go rs sh bat cmd ", " " ext " ")
            return false
        return true
    }

    AppendRenameHint()
    {
        if !this.renames.Length
            return
        text := ""
        for i, item in this.renames
        {
            if i > 3
                break
            text .= (text ? "；" : "") item.from " → " item.to
        }
        this.hint .= (this.hint ? " " : "") "已应用改名：" text
            . (this.renames.Length > 3 ? "；等 " this.renames.Length " 项" : "")
    }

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

    ; 10 GB 上限下，解出/解密大候选需要的时间远超原来的 15 秒；按体积放宽，
    ; 但仍保留上限，避免异常候选无限占用预览进程。
    ProbeExtractTimeout(node)
    {
        size := node.HasOwnProp("bytes") ? node.bytes : 0
        if size <= 0
            return 15
        return Max(15, Min(900, Ceil(size / (64 * 1048576))))
    }

    ExtractNestedArchive(archivePath, entryPath, timeout := 15, cancel := 0, progress := 0)
    {
        entryName := RegExReplace(entryPath, "^.*[\\/]", "")
        tempDir := A_Temp "\SmartZip-nested-" DllCall("GetCurrentProcessId", "UInt") "-" A_TickCount "-" this.nestedCount
        this.EnsureDir(tempDir, "嵌套预览临时文件夹")
        this.previewTempDirs.Push(tempDir)
        meta := this.PolyglotEntry(archivePath, entryPath)
        if meta
            return this.ExtractPolyglotEntry(archivePath, entryPath, tempDir, meta, cancel, progress)
        cmd := this.QuoteArg(this.zip.7z) " e -y -aoa -spd -o" this.QuoteArg(tempDir)
        if this.zip.codePage
            cmd .= this.zip.codePage
        pw := this.ArchivePassword(archivePath)
        if pw != ""
            cmd .= " -p" this.QuoteArg(pw)
        cmd .= " -- " this.QuoteArg(archivePath) " " this.QuoteArg(entryPath)
        this.Run7zWithTimeout(cmd, timeout, cancel, progress)
        nested := RTrim(tempDir, "\") "\" entryName
        if !FileExist(nested)
            throw Error("未能解出嵌套压缩包（可能不是压缩包或文件过大）。")
        return nested
    }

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

    EnsureDir(path, label := "文件夹")
    {
        if DirExist(path)
            return
        try DirCreate(path)
        if !DirExist(path)
            throw Error("无法创建" label "：" path)
    }

    ActionDestination()
    {
        dir := this.viewMode = 2 ? "" : this.target
        if dir = ""
            SplitPath(this.path, , &dir)
        return dir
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

    IsRiskyExtension(ext) => ext != "" && RegExMatch(StrLower(ext), "i)^(exe|com|bat|cmd|ps1|psm1|vbs|vbe|js|jse|wsf|wsh|msi|msp|scr|lnk|reg|hta|pif|url|scf|cpl|msc|jar|xll|diagcab|application|appref-ms|settingcontent-ms|search-ms|website|contact|library-ms)$")

    TrySend(fields*)
    {
        if this.connection
            try this.connection.Send(fields*)
    }

    PlanOutput(root)
    {
        SplitPath(this.path, , &destination, , &baseName)
        configured := RelativePath(ini.targetDir)
        if configured
        {
            candidate := configured ~= "i)^[a-z]:\\$" ? configured : RTrim(configured, "\")
            if DirExist(candidate)
                destination := candidate
        }
        this.target := destination
        this.planConditional := false
        result := this.ProjectChildren(root)
        items := result.items
        prefix := RTrim(destination, "\") "\"
        if items.Length
        {
            if this.zip.IsSingleOutput(items.Length, result.files)
            {
                item := result.files = 1 ? result.onlyFile : items[1]
                items := [item]
            }
            if ini.extractToSameNameFolder = "1"
            {
                folderName := this.zip.ArchiveOutputFolderName(this.path, "archive-name")
                items := [this.OutputFolder(prefix folderName, items)]
            }
            else
            {
                ; 未开启「为每个压缩包创建同名文件夹」时：顶层项目直接放到目标目录，不再套压缩包名文件夹。
                for item in items
                {
                    SplitPath(this.zip.PathDupl(prefix item.name, item.folder), &name)
                    item.name := name
                }
            }
        }
        this.output := { items: items }
        if this.planConditional
            this.hint := "目录为预计结果。需读取文件内容的改名、嵌套解压及同名冲突以实际结果为准。"
    }

    OutputFolder(path, items)
    {
        SplitPath(this.zip.PathDupl(path, true), &name)
        return { name: name, folder: true, items: items }
    }

    ProjectChildren(parent)
    {
        result := { items: [], files: 0, onlyFile: "" }
        names := Map()
        names.CaseSense := "Off"
        for entry in parent.items
        {
            if entry.folder && !entry.bytes && !entry.unknown
                continue
            deleted := false
            for pattern in this.rules.deleteExp
                if entry.name ~= pattern
                {
                    deleted := true
                    break
                }
            if deleted
                continue

            name := this.zip.RenameOutputName(entry.name, entry.folder, this.zip.renameExtMap, this.rules,
                () => (this.planConditional := true, false))
            if !name || names.Has(name) || !this.zip.ValidOutputName(name)
                this.planConditional := true
            name := name || entry.name
            if name != "" && name != entry.name
                this.renames.Push({ from: entry.name, to: name })
            names[name] := true
            if entry.folder
            {
                child := this.ProjectChildren(entry)
                node := { name: name, folder: true, items: child.items }
                result.files += child.files
                if child.files = 1
                    result.onlyFile := child.onlyFile
            }
            else
            {
                node := { name: name, folder: false, path: entry.path, bytes: entry.HasOwnProp("bytes") ? entry.bytes : 0, encrypted: entry.HasOwnProp("encrypted") ? entry.encrypted : false }
                result.files++
                result.onlyFile := node
            }
            result.items.Push(node)
        }
        return result
    }

    ShowTree()
    {
        this.pending := Map(), this.more := Map()
        this.nodeRefs := Map()
        this.nodeIds := Map(), this.nodeParents := Map()
        archiveView := this.viewMode = 2
        resultView := this.viewMode = 3
        model := resultView ? (this.lastResult ? this.lastResult.root : "") : archiveView ? this.source : this.output
        destination := resultView ? (this.lastResult ? "上次实际结果 · " this.lastResult.time : "上次实际结果")
            : archiveView ? this.path : model ? this.target : ""
        placeholder := resultView ? (!this.lastResult ? "暂无上次实际解压记录"
            : model.items.Length ? (this.lastResult.truncated ? "上次实际结果（条目过多，仅显示部分）" : "") : "上次实际结果为空")
            : !model ? "无法预览此结构" : model.items.Length ? "" : archiveView ?
            "压缩包中没有条目" : "按当前设置预计没有解压产物"
        if resultView
        {
            summary := "上次实际结果"
            detail := ""
            hint := "暂无上次实际解压记录。"
            if this.lastResult
            {
                summary := this.lastResult.root.files " 个文件    ·    " this.zip.SizeText(this.lastResult.root.bytes)
                detail := "任务时间 " this.lastResult.time
                if this.lastResult.task != ""
                    detail .= "    ·    任务 " this.lastResult.task
                if this.lastResult.truncated
                    detail .= "    ·    条目过多，仅显示部分"
                hint := "这是上次实际解压产物；规则变化或产物被移动时仅供参考。"
                if this.lastResult.stale
                    hint := "这是上次实际解压产物，但当前改名/排除规则已变化，仅供参考。"
            }
            this.connection.Send("state", summary, detail, hint, 3, true, false, false)
        }
        else
            this.connection.Send("state", this.summary, this.detail, this.hint, this.viewMode, this.canView, this.canUnlock, this.canExtract)
        this.connection.Send("tree", destination, placeholder)
        if model && model.items.Length
            this.RenderPage(model.items, "0", 1)
    }

    RenderPage(items, parent, start, replacing := "")
    {
        count := Min(this.pageSize, items.Length - start + 1)
        fields := ["items", parent, replacing]
        loop count
        {
            node := items[start + A_Index - 1]
            id := String(++this.nodeSerial)
            expandable := node.folder && node.items.Length
            isArchive := !node.folder && this.viewMode = 1 && this.IsArchiveNode(node)
            type := expandable ? "folder" : isArchive ? "archive" : "leaf"
            entryPath := this.viewMode = 3 ? "" : node.HasOwnProp("path") ? node.path : ""
            archivePath := this.viewMode = 3 ? "" : node.HasOwnProp("archivePath") ? node.archivePath : ""
            size := node.HasOwnProp("bytes") ? node.bytes : 0
            time := node.HasOwnProp("time") ? node.time : ""
            fields.Push(id, type, node.folder ? node.name "\" : node.name, entryPath, archivePath, size, time)
            this.nodeRefs[id] := { items: items, index: start + A_Index - 1, node: node }
            this.nodeIds[node] := id
            this.nodeParents[node] := parent
            if expandable
                this.pending[id] := node.items
        }
        if start + count <= items.Length
        {
            id := String(++this.nodeSerial)
            this.more[id] := [items, parent, start + count]
            ;条目字段固定为 7 项（id、类型、显示名、条目路径、所在压缩包、大小、时间），分页条也要补齐。
            fields.Push(id, "more", "双击显示更多（剩余 " (items.Length - start - count + 1) " 项）", "", "", "", "")
        }
        this.connection.Send(fields*)
    }

    LoadListing(password, excludes, detectCodePage := false)
    {
        hash := this.HasOwnProp("fileHash") ? this.fileHash : ""
        if ini.previewCache && hash != ""
        {
            cached := this.ReadCache(excludes, detectCodePage, hash)
            if cached
                return cached
        }
        listing := this.ReadPreviewListing(this.path, password, excludes, detectCodePage)
        ; 加密/需要密码的包不缓存明文目录，避免二次打开绕过密码阶段。
        if ini.previewCache && hash != "" && password = "" && listing.readable && !listing.locked
            && !listing.incomplete && !listing.encrypted
            this.WriteCache(listing, excludes, hash)
        return listing
    }

    PolyglotListing(excludes)
    {
        if !this.polyglotParsed
            return ""
        return this.ReadZipTailListing(this.path, excludes)
    }

    ReadListingFor(path, password, excludes := "", detectCodePage := false, cancel := 0)
    {
        listing := this.ReadPreviewListing(path, password, excludes, detectCodePage, cancel)
        if listing.readable || listing.locked
            return listing
        if !this.zip.IsArchiveFile(path)
            return listing
        poly := this.ReadZipTailListing(path, excludes)
        return poly ? poly : listing
    }

    ReadZipTailListing(path, excludes := "")
    {
        parsed := this.ParseZipTail(path)
        if !parsed
            return ""
        listing := { root: this.NewFolder(""), encrypted: parsed.encrypted, locked: false, incomplete: false, readable: true, entries: [] }
        entries := Map()
        for entry in parsed.entries
        {
            if excludes != "" && this.IsZipTailExcluded(entry.path, excludes)
                continue
            this.AddEntry(listing, entry)
            entries[entry.path] := entry
        }
        this.polyglotEntries[StrLower(path)] := entries
        return listing
    }

    ; 前置数据 + ZIP 复合文件（MP4+ZIP 等）：7-Zip 打不开，但尾部有完整 ZIP 目录。
    ; 只读 EOCD 和中央目录，不碰数据区，所以再大的文件也是毫秒级。
    ParseZipTail(path)
    {
        if !path || !FileExist(path) || DirExist(path)
            return ""
        size := FileGetSize(path)
        if (size < 22)
            return ""
        f := 0
        try
        {
            f := FileOpen(path, "r")
            if !f
                return ""
            tailLen := Min(size, 65557)
            tailBase := size - tailLen
            f.Seek(tailBase)
            tail := Buffer(tailLen)
            if f.RawRead(tail, tailLen) != tailLen
                return ""
            eocd := -1
            i := tailLen - 22
            while (i >= 0)
            {
                if NumGet(tail, i, "UInt") = 0x06054B50
                {
                    commentLen := NumGet(tail, i + 20, "UShort")
                    if (i + 22 + commentLen <= tailLen)
                    {
                        total := NumGet(tail, i + 10, "UShort")
                        cdSize := NumGet(tail, i + 12, "UInt")
                        cdOff := NumGet(tail, i + 16, "UInt")
                        if (total != 0xFFFF && cdSize != 0xFFFFFFFF && cdOff != 0xFFFFFFFF && cdSize >= 46 && total > 0)
                        {
                            eocd := i
                            break
                        }
                    }
                }
                i--
            }
            if (eocd < 0)
                return ""
            total := NumGet(tail, eocd + 10, "UShort")
            cdSize := NumGet(tail, eocd + 12, "UInt")
            cdOff := NumGet(tail, eocd + 16, "UInt")
            eocdAbs := tailBase + eocd
            zipStart := eocdAbs - cdSize - cdOff
            if (zipStart < 0)
                return ""
            cdAbs := zipStart + cdOff
            if (cdAbs != eocdAbs - cdSize)
                return ""
            f.Seek(cdAbs)
            header := Buffer(46)
            listing := { entries: [], encrypted: false }
            loop total
            {
                if (f.RawRead(header, 46) != 46)
                    return ""
                if (NumGet(header, 0, "UInt") != 0x02014B50)
                    return ""
                flags := NumGet(header, 8, "UShort")
                method := NumGet(header, 10, "UShort")
                crc := NumGet(header, 16, "UInt")
                compressed := NumGet(header, 20, "UInt")
                uncompressed := NumGet(header, 24, "UInt")
                nameLen := NumGet(header, 28, "UShort")
                extraLen := NumGet(header, 30, "UShort")
                commentLen := NumGet(header, 32, "UShort")
                attributes := NumGet(header, 38, "UInt")
                localOffset := NumGet(header, 42, "UInt")
                nameBuf := Buffer(nameLen + 1, 0)
                if (nameLen && f.RawRead(nameBuf, nameLen) != nameLen)
                    return ""
                if extraLen
                {
                    extra := Buffer(extraLen)
                    if (f.RawRead(extra, extraLen) != extraLen)
                        return ""
                    if (compressed = 0xFFFFFFFF || uncompressed = 0xFFFFFFFF || localOffset = 0xFFFFFFFF)
                    {
                        pos := 0
                        while (pos + 4 <= extraLen)
                        {
                            id := NumGet(extra, pos, "UShort")
                            len := NumGet(extra, pos + 2, "UShort")
                            pos += 4
                            if (pos + len > extraLen)
                                break
                            if (id = 0x0001)
                            {
                                cursor := pos
                                if (uncompressed = 0xFFFFFFFF && cursor + 8 <= pos + len)
                                    uncompressed := NumGet(extra, cursor, "Int64"), cursor += 8
                                if (compressed = 0xFFFFFFFF && cursor + 8 <= pos + len)
                                    compressed := NumGet(extra, cursor, "Int64"), cursor += 8
                                if (localOffset = 0xFFFFFFFF && cursor + 8 <= pos + len)
                                    localOffset := NumGet(extra, cursor, "Int64"), cursor += 8
                                break
                            }
                            pos += len
                        }
                    }
                }
                if commentLen
                {
                    commentBuf := Buffer(commentLen)
                    if (f.RawRead(commentBuf, commentLen) != commentLen)
                        return ""
                }
                name := this.DecodeZipEntryName(nameBuf, nameLen, flags)
                folder := (SubStr(name, -1) = "/" || (attributes & 0x10))
                name := RTrim(StrReplace(name, "\", "/"), "/")
                if (name = "" || name = ".")
                    continue
                entry := { path: name, folder: folder, size: Max(0, uncompressed), encrypted: (flags & 1), anti: false,
                    method: method, compressed: compressed, crc: crc, localOffset: localOffset, zipStart: zipStart }
                listing.entries.Push(entry)
                if (flags & 1)
                    listing.encrypted := true
            }
            return listing.entries.Length ? listing : ""
        }
        catch
            return ""
        finally
        {
            if IsObject(f)
                try f.Close()
        }
    }

    DecodeZipEntryName(buf, len, flags)
    {
        name := ""
        if (flags & 0x800)
        {
            try name := StrGet(buf, len, "UTF-8")
            if (name != "" && !InStr(name, Chr(0xFFFD)))
                return name
        }
        try name := StrGet(buf, len, "CP936")
        if (name = "" || InStr(name, Chr(0xFFFD)))
            try name := StrGet(buf, len, "CP437")
        return name
    }

    IsZipTailExcluded(name, excludes)
    {
        pos := 1
        ; 规则可能由 QuoteArg 包成 "-x!*my file*"，按引号整体解析，不能再按空白截断。
        while RegExMatch(excludes, 'i)(?:"-x!([^"]*)"|-x!(\S+))', &m, pos)
        {
            pos := m.Pos + StrLen(m[0])
            pattern := m[1] != "" ? m[1] : m[2]
            if pattern != "" && this.WildcardMatch(name, pattern)
                return true
        }
        return false
    }

    WildcardMatch(name, pattern)
    {
        rx := "^"
        loop StrLen(pattern)
        {
            ch := SubStr(pattern, A_Index, 1)
            if ch = "*"
                rx .= ".*"
            else if ch = "?"
                rx .= "."
            else if InStr("\.^$|()[]{}+", ch)
                rx .= "\" ch
            else
                rx .= ch
        }
        try return name ~= "i)" rx "$"
        catch
            return false
    }

    HasArchiveHead(path)
    {
        f := 0
        try
        {
            f := FileOpen(path, "r")
            if !f
                return false
            magic := f.ReadUInt()
            if (magic = 0x04034B50 || magic = 0x06054B50 || magic = 0x06064B50 || magic = 0x07064B50)
                return true
            if (magic = 0x21726152 || magic = 0xAFBC7A37 || magic = 0x4643534D || magic = 0x587A37FD)
                return true
            if (magic & 0xFFFF) = 0x8B1F || (magic & 0xFFFFFF) = 0x685A42
                return true
            f.Seek(257)
            if (f.Read(5) = "ustar")
                return true
            f.Seek(32769)
            if (f.Read(5) = "CD001")
                return true
            return false
        }
        catch
            return false
        finally
        {
            if IsObject(f)
                try f.Close()
        }
    }

    PolyglotEntry(archivePath, entryPath)
    {
        key := StrLower(archivePath)
        if !this.polyglotEntries.Has(key)
            return ""
        entries := this.polyglotEntries[key]
        return entries.Has(entryPath) ? entries[entryPath] : ""
    }

    ExtractPolyglotEntry(archivePath, entryPath, outDir, meta, cancel := 0, progress := 0)
    {
        this.EnsureDir(outDir, "临时文件夹")
        if meta.encrypted || meta.method != 0
            return this.ExtractPolyglotViaWinRAR(archivePath, entryPath, outDir, meta, cancel, progress)
        return this.CopyStoredPolyglotEntry(archivePath, entryPath, outDir, meta, cancel, progress)
    }

    CopyStoredPolyglotEntry(archivePath, entryPath, outDir, meta, cancel := 0, progress := 0)
    {
        entryName := RegExReplace(entryPath, "^.*[\\/]", "")
        if !entryName
            throw Error("复合压缩包中的文件名无效。")
        target := this.zip.PathDupl(RTrim(outDir, "\") "\" entryName, 0)
        source := 0, output := 0, crc := 0
        try
        {
            source := FileOpen(archivePath, "r")
            if !source
                throw Error("无法读取复合压缩包。")
            offset := meta.zipStart + meta.localOffset
            source.Seek(offset)
            header := Buffer(30)
            if (source.RawRead(header, 30) != 30 || NumGet(header, 0, "UInt") != 0x04034B50)
                throw Error("复合压缩包中的条目结构已损坏。")
            source.Seek(offset + 30 + NumGet(header, 26, "UShort") + NumGet(header, 28, "UShort"))
            output := FileOpen(target, "w")
            if !output
                throw Error("无法写入临时文件。")
            buf := Buffer(1048576)
            remaining := meta.compressed
            while remaining > 0
            {
                if IsObject(cancel) && cancel.Call()
                    throw Error("预览已取消。")
                read := source.RawRead(buf, Min(buf.Size, remaining))
                if read <= 0
                    throw Error("读取复合压缩包失败（文件可能已损坏）。")
                output.RawWrite(buf, read)
                crc := DllCall("ntdll\RtlComputeCrc32", "UInt", crc, "Ptr", buf, "UInt", read, "UInt")
                remaining -= read
                if IsObject(progress)
                    progress.Call(meta.compressed - remaining, meta.compressed)
            }
        }
        finally
        {
            if IsObject(output)
                output.Close()
            if IsObject(source)
                source.Close()
        }
        if (meta.crc && crc != meta.crc)
        {
            try FileDelete(target)
            throw Error("复合压缩包中的文件校验失败（CRC 不匹配）。")
        }
        return target
    }

    ExtractPolyglotViaWinRAR(archivePath, entryPath, outDir, meta, cancel := 0, progress := 0)
    {
        if !this.zip.winrarExe
            throw Error("这个复合压缩包需要 WinRAR 才能取出文件；请改用「智能解压」。")
        entryName := RegExReplace(entryPath, "^.*[\\/]", "")
        destination := RTrim(outDir, "\")
        cmd := this.QuoteArg(this.zip.winrarExe) " x -o+ -y -ibck"
        pw := this.ArchivePassword(archivePath)
        if pw != ""
            cmd .= " " this.QuoteArg("-p" pw)
        cmd .= " " this.QuoteArg(archivePath) " " this.QuoteArg(entryName) " " this.QuoteArg(destination)
        pid := 0
        try Run(cmd, , "Hide", &pid)
        catch
            pid := 0
        if !pid
            throw Error("无法启动 WinRAR。")
        deadline := A_TickCount + 600000
        while ProcessExist(pid)
        {
            if IsObject(cancel) && cancel.Call()
            {
                try ProcessClose(pid)
                throw Error("预览已取消。")
            }
            if IsObject(progress)
                progress.Call(0, 0)
            if A_TickCount > deadline
            {
                try ProcessClose(pid)
                throw Error("WinRAR 操作超时。")
            }
            Sleep(50)
        }
        direct := destination "\" entryName
        if FileExist(direct)
            return direct
        found := "", foundTime := ""
        loop files destination "\*.*", "FR"
        {
            if (A_LoopFileName != entryName)
                continue
            time := FileGetTime(A_LoopFileFullPath, "M")
            if (found = "" || time > foundTime)
                found := A_LoopFileFullPath, foundTime := time
        }
        if !found
            throw Error("未能用 WinRAR 取出这个文件（复合压缩包可能已损坏，或密码错误）。")
        return found
    }

    ; ===== 预览展开树缓存 =====
    ; 记录「预计解压结构 / 包内目录」后台探测后实际得到的树（含展开的嵌套/内藏目录和状态），
    ; 下次打开同一源包直接复用，不重新解出/切片/扫内藏签名；不保存密码或文件内容。
    TryApplyCachedTree(viewMode := 0)
    {
        if !ini.previewCache || this.fileHash = ""
            return false
        ; 加密/使用过密码的预览不能直接命中缓存跳过密码阶段。
        if this.encrypted || this.password != "" || this.recentPasswords.Length || this.archivePasswords.Count
            return false
        if viewMode = 0
            viewMode := this.viewMode
        if viewMode != 1 && viewMode != 2
            return false
        model := viewMode = 2 ? this.source : this.output
        if !IsObject(model)
            return false
        cache := this.ReadTreeCache(viewMode)
        if !IsObject(cache)
            return false
        model.items := cache.items
        this.cacheTreeUsed := true
        this.cacheTreeView := viewMode
        this.cacheTreeTime := cache.time
        this.cacheTreeState := cache.state
        this.cacheTreeText := cache.text
        when := cache.time != "" ? cache.time : "上次"
        this.EmbeddedStatus(cache.state, "来自预览缓存（" when "）：" cache.text)
        if !InStr(this.hint, "预览缓存")
            this.hint .= (this.hint ? " " : "") "内层结构来自预览缓存（" when "），本次未重新解析。"
        return true
    }

    ReadTreeCache(viewMode)
    {
        if !ini.previewCache || this.fileHash = ""
            return ""
        file := PreviewCacheFile(this.path, "tree" viewMode, this.fileHash)
        if !file || !FileExist(file)
            return ""
        try lines := StrSplit(FileRead(file, "UTF-8"), Chr(10), Chr(13))
        catch
            return ""
        if lines.Length < 11 || lines[1] != "t2"
        {
            ; 旧格式 t1 没有记录加密状态，可能含已解锁加密包的明文文件名；丢弃。
            if lines.Length >= 1 && lines[1] = "t1"
                try FileDelete(file)
            return ""
        }
        header := Map()
        dataStart := 0
        i := 1
        while i <= lines.Length
        {
            line := lines[i]
            if line = "nodes"
            {
                dataStart := i + 1
                break
            }
            if RegExMatch(line, "^([A-Za-z][A-Za-z0-9]*)=(.*)$", &m)
                header[m[1]] := m[2]
            i++
        }
        if !dataStart || header.Get("probe", "") != "1"
            return ""
        if header.Get("encrypted", "") = "1"
        {
            try FileDelete(file)
            return ""
        }
        if StrLower(CacheDecode(header.Get("path", ""))) != StrLower(this.path)
            return ""
        if header.Get("hash", "") != this.fileHash
            return ""
        if header.Get("rules", "") != this.zip.PreviewRulesKey()
            return ""
        if Integer(header.Get("embeddedAuto", "-1")) != this.embeddedAuto
            return ""
        if Integer(header.Get("view", "0")) != viewMode
            return ""
        text := CacheDecode(header.Get("text", ""))
        if text = ""
            return ""
        root := { items: [] }
        active := Map(0, root.items)
        prevDepth := -1
        count := 0
        i := dataStart
        while i <= lines.Length
        {
            line := lines[i]
            i++
            if line = ""
                continue
            parts := StrSplit(line, Chr(9))
            if parts.Length < 3
                return ""
            depth := Integer(parts[2])
            if depth < 0 || depth > prevDepth + 1 || !active.Has(depth)
                return ""
            kind := parts[1]
            name := CacheDecode(parts[3])
            if name = ""
                return ""
            if kind = "D"
            {
                node := { name: name, folder: true, items: [] }
                parent := active[depth]
                parent.Push(node)
                active[depth + 1] := node.items
            }
            else if kind = "F"
            {
                if parts.Length < 8
                    return ""
                node := { name: name, folder: false, bytes: Integer(parts[4])
                    , time: CacheDecode(parts[5]), encrypted: parts[6] = "1" }
                if parts[7] = "1"
                {
                    entryPath := CacheDecode(parts[8])
                    if entryPath != "" && entryPath != "-"
                    {
                        node.path := entryPath
                        node.archivePath := this.path
                    }
                }
                parent := active[depth]
                parent.Push(node)
            }
            else
                return ""
            count++
            if count > this.maxTreeCacheNodes
                return ""
            prevDepth := depth
        }
        if !root.items.Length
            return ""
        return { items: root.items, state: header.Get("state", "none")
            , text: text, time: header.Get("time", "") }
    }

    WriteTreeCache()
    {
        if !ini.previewCache || this.fileHash = "" || this.statusOnly
            return false
        if this.viewMode != 1 && this.viewMode != 2
            return false
        ; 主包或内层使用过密码的预览结构不写明文缓存。
        if this.encrypted || this.password != "" || this.recentPasswords.Length || this.archivePasswords.Count
            return false
        ; 密码未解开、临时盘不足这类暂时性结果不写缓存，下次打开仍应重新尝试。
        if this.historyEvidenceUsed || this.probePasswordBlocked || this.probeEmbeddedPasswordSkipped
            || this.probeDiskSkipped
            return false
        model := this.viewMode = 2 ? this.source : this.output
        if !IsObject(model) || !model.items.Length
            return false
        lines := []
        this.SerializeTreeCache(model.items, 0, lines)
        if !lines.Length || lines.Length > this.maxTreeCacheNodes
            return false
        state := this.embeddedLastState != "" ? this.embeddedLastState : this.embeddedState
        text := this.embeddedLastText != "" ? this.embeddedLastText : this.embeddedStatusText
        ; 状态里的密码来源只属于上一次打开，不写进缓存，避免下次误报。
        text := StrReplace(text, "；密码来自密码库", "")
        text := StrReplace(text, "；密码由你输入", "")
        if text = ""
            text := "已缓存上次预览结构"
        time := FormatTime(A_Now, "yyyy-MM-dd HH:mm:ss")
        file := PreviewCacheFile(this.path, "tree" this.viewMode, this.fileHash)
        if !file
            return false
        nl := Chr(10)
        out := "t2" nl "probe=1" nl "path=" CacheEncode(this.path) nl "hash=" this.fileHash
            . nl "rules=" this.zip.PreviewRulesKey() nl "embeddedAuto=" this.embeddedAuto
            . nl "view=" this.viewMode nl "encrypted=0" nl "time=" time nl "state=" state nl "text=" CacheEncode(text)
            . nl "nodes" nl
        for line in lines
            out .= line nl
        dir := PreviewCacheDir()
        try
        {
            if !DirExist(dir)
                DirCreate(dir)
            tmp := file ".tmp." DllCall("GetCurrentProcessId", "UInt")
            try
            {
                f := FileOpen(tmp, "w", "UTF-8")
                try f.Write(out)
                finally f.Close()
                FileMove(tmp, file, 1)
            }
            finally
                if FileExist(tmp)
                    try FileDelete(tmp)
            PreviewCacheTrim()
            return true
        }
        catch
        {
            return false
        }
    }

    SerializeTreeCache(items, depth, lines)
    {
        tab := Chr(9)
        for node in items
        {
            if node.folder
            {
                lines.Push("D" tab depth tab CacheEncode(node.name))
                this.SerializeTreeCache(node.items, depth + 1, lines)
            }
            else
            {
                ; 只有仍指向外层源包的原始条目才保留操作路径；展开出来的内层条目
                ; 依赖的临时文件在关闭预览后已清理，缓存里只保留结构用于显示。
                base := node.HasOwnProp("archivePath") && node.archivePath != ""
                    && StrLower(node.archivePath) = StrLower(this.path)
                    && node.HasOwnProp("path") && node.path != ""
                lines.Push("F" tab depth tab CacheEncode(node.name)
                    tab (node.HasOwnProp("bytes") ? node.bytes : 0)
                    tab CacheEncode(node.HasOwnProp("time") ? node.time : "")
                    tab (node.HasOwnProp("encrypted") && node.encrypted ? 1 : 0)
                    tab (base ? 1 : 0) tab (base ? CacheEncode(node.path) : "-"))
            }
        }
    }

    ReadActualResult(hash)
    {
        if !ini.previewCache || hash = ""
            return ""
        file := PreviewCacheFile(this.path, "result", hash)
        if !file || !FileExist(file)
            return ""
        try
            lines := StrSplit(FileRead(file, "UTF-8"), Chr(10), Chr(13))
        catch
            return ""
        if lines.Length < 7 || lines[1] != "r1"
            return ""
        source := CacheDecode(SubStr(lines[2], 6))
        cachedHash := SubStr(lines[3], 6)
        if StrLower(source) != StrLower(this.path) || cachedHash != hash
            return ""
        meta := { task: SubStr(lines[4], 6), time: SubStr(lines[5], 6),
            rules: SubStr(lines[6], 7), truncated: SubStr(lines[7], 11) = "1" }
        listing := { root: this.NewFolder(""), encrypted: false, locked: false, incomplete: false, readable: true, entries: [] }
        for i, line in lines
        {
            if i <= 7 || line = ""
                continue
            parts := StrSplit(line, Chr(9))
            if parts.Length < 2
                continue
            entryPath := CacheDecode(parts[2])
            if parts[1] = "D"
                entry := { path: entryPath, folder: true, size: 0, encrypted: false, anti: false }
            else if parts[1] = "F" && parts.Length >= 3
                entry := { path: entryPath, folder: false, size: Integer(parts[3]), encrypted: false, anti: false }
            else
                continue
            this.AddEntry(listing, entry)
        }
        if !listing.root.items.Length
            return ""
        meta.root := listing.root
        meta.stale := meta.rules != "" && meta.rules != this.zip.PreviewRulesKey()
        return meta
    }

    ReadCache(keyExtra, detectCodePage, hash)
    {
        if !ini.previewCache || hash = ""
            return ""
        file := PreviewCacheFile(this.path, keyExtra, hash)
        if !file || !FileExist(file)
            return ""
        try
            lines := StrSplit(FileRead(file, "UTF-8"), Chr(10), Chr(13))
        catch
            return ""
        if lines.Length < 7 || lines[1] != "v2"
            return ""
        source := CacheDecode(SubStr(lines[2], 6))
        cachedHash := SubStr(lines[3], 6)
        size := SubStr(lines[4], 6)
        mtime := SubStr(lines[5], 7)
        codePage := SubStr(lines[6], 10)
        encrypted := SubStr(lines[7], 11) = "1"
        if StrLower(source) != StrLower(this.path) || cachedHash != hash
            return ""
        if encrypted
        {
            ; 旧版本可能把已解锁的加密包目录以明文写入缓存；读到就清理并忽略。
            try FileDelete(file)
            return ""
        }
        listing := { root: this.NewFolder(""), encrypted: encrypted, locked: false, incomplete: false, readable: true, entries: [] }
        for i, line in lines
        {
            if i <= 7 || line = ""
                continue
            parts := StrSplit(line, Chr(9))
            if parts.Length < 2
                continue
            entryPath := CacheDecode(parts[2])
            if parts[1] = "D"
                entry := { path: entryPath, folder: true, size: 0, encrypted: false, anti: false,
                    time: parts.Length >= 3 ? parts[3] : "" }
            else if parts[1] = "F" && parts.Length >= 4
                entry := { path: entryPath, folder: false, size: Integer(parts[3]), encrypted: parts[4] = "1", anti: false,
                    time: parts.Length >= 5 ? parts[5] : "" }
            else
                continue
            this.AddEntry(listing, entry)
        }
        if !listing.root.items.Length
            return ""
        if detectCodePage
            this.detectedCodePage := codePage
        return listing
    }

    WriteCache(listing, keyExtra, hash)
    {
        if !ini.previewCache || hash = "" || !listing.HasOwnProp("entries") || !listing.entries.Length
            || listing.encrypted
            return
        file := PreviewCacheFile(this.path, keyExtra, hash)
        if !file
            return
        nl := Chr(10), tab := Chr(9)
        text := "v2" nl "path=" CacheEncode(this.path) nl "hash=" hash nl "size=" FileGetSize(this.path)
            . nl "mtime=" FileGetTime(this.path, "M") nl "codePage=" this.detectedCodePage
            . nl "encrypted=" (listing.encrypted ? 1 : 0) nl
        for entry in listing.entries
        {
            if entry.folder
                text .= "D" tab CacheEncode(entry.path) tab entry.time nl
            else
                text .= "F" tab CacheEncode(entry.path) tab entry.size tab (entry.encrypted ? 1 : 0) tab entry.time nl
        }
        dir := PreviewCacheDir()
        try
        {
            if !DirExist(dir)
                DirCreate(dir)
            tmp := file ".tmp." DllCall("GetCurrentProcessId", "UInt")
            try
            {
                f := FileOpen(tmp, "w", "UTF-8")
                try f.Write(text)
                finally f.Close()
                FileMove(tmp, file, 1)
            }
            finally
                if FileExist(tmp)
                    try FileDelete(tmp)
            PreviewCacheTrim()
        }
        catch
        {
        }
    }

    ReadPreviewListing(path, password, excludes := "", detectCodePage := false, cancel := 0)
    {
        listing := this.ReadListing(path, password, excludes, "", cancel)
        if this.zip.codePage || !listing.readable || !this.HasGarbledNames(listing.root)
            return listing
        retry := this.ReadListing(path, password, excludes, " -mcp=65001", cancel)
        if retry.readable && !this.HasGarbledNames(retry.root)
        {
            if detectCodePage
            {
                this.readCodePage := " -mcp=65001"
                this.detectedCodePage := "65001"
            }
            return retry
        }
        return listing
    }

    HasGarbledNames(root)
    {
        for item in root.items
        {
            if this.IsGbkMojibake(item.name)
                return true
            if item.folder && this.HasGarbledNames(item)
                return true
        }
        return false
    }

    IsGbkMojibake(name)
    {
        if !name || !RegExMatch(name, "[^\x00-\x7F]")
            return false
        try
        {
            buf := Buffer(StrLen(name) * 4 + 32, 0)
            StrPut(name, buf, buf.Size, "CP936")
            candidate := StrGet(buf, "UTF-8")
        }
        catch
            return false
        return candidate != "" && candidate != name && !InStr(candidate, Chr(0xFFFD))
            && RegExMatch(candidate, "[\x{4E00}-\x{9FFF}]")
    }

    ReadListing(path, password, excludes := "", extra := "", cancel := 0)
    {
        ; 7-Zip treats a missing -p value as an interactive request for a password.
        if password = ""
            password := "SmartZipPreview-" Random(0, 0x7FFFFFFF) "-" Random(0, 0x7FFFFFFF)
        cmd := this.QuoteArg(this.zip.7z) " l -slt -sccUTF-8 -bsp0 " this.QuoteArg("-p" password)
            . this.zip.codePage extra excludes " --" this.zip.TaskPaths([path])
        temp := A_Temp "\SmartZip-preview-" DllCall("GetCurrentProcessId", "UInt") "-" A_TickCount ".txt"
        output := DllCall("CreateFileW", "Str", temp, "UInt", 0xC0000000, "UInt", 0, "Ptr", 0,
            "UInt", 1, "UInt", 0x04000100, "Ptr", 0, "Ptr") ; CREATE_NEW, DELETE_ON_CLOSE, TEMPORARY
        if output = -1
            throw OSError()

        input := 0
        try
        {
            input := DllCall("CreateFileW", "Str", "NUL", "UInt", 0x80000000, "UInt", 3, "Ptr", 0, "UInt", 3, "UInt", 0, "Ptr", 0, "Ptr")
            if input = -1
                throw OSError()
            for handle in [input, output]
                if !DllCall("SetHandleInformation", "Ptr", handle, "UInt", 1, "UInt", 1)
                    throw OSError()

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
                throw OSError()
            this.process := NumGet(info, 0, "Ptr")
            DllCall("CloseHandle", "Ptr", NumGet(info, A_PtrSize, "Ptr"))
            deadline := A_TickCount + 20000
            while (wait := DllCall("WaitForSingleObject", "Ptr", this.process, "UInt", 0, "UInt")) = 258
            {
                if this.connection && this.connection.pid && !ProcessExist(this.connection.pid)
                {
                    DllCall("TerminateProcess", "Ptr", this.process, "UInt", 1)
                    throw Error("预览已关闭。")
                }
                if IsObject(cancel) && cancel.Call()
                {
                    DllCall("TerminateProcess", "Ptr", this.process, "UInt", 1)
                    throw Error("预览已取消。")
                }
                if A_TickCount > deadline
                {
                    DllCall("TerminateProcess", "Ptr", this.process, "UInt", 1)
                    throw Error("读取压缩包目录超时。文件可能不是压缩包，或体积过大。")
                }
                Sleep(35)
            }
            if wait || !DllCall("GetExitCodeProcess", "Ptr", this.process, "UInt*", &code := 0)
                throw OSError()
            report := FileOpen(output, "h", "UTF-8-RAW")
            report.Seek(0, 0)
            return this.ParseListing(report, code)
        }
        finally
        {
            if this.process
                DllCall("CloseHandle", "Ptr", this.process), this.process := 0
            if input && input != -1
                DllCall("CloseHandle", "Ptr", input)
            DllCall("CloseHandle", "Ptr", output)
        }
    }

    QuoteArg(value)
    {
        return '"' RegExReplace(RegExReplace(value, '(\\*)"', '$1$1\"'), '\\+$', '$0$0') '"'
    }

    ParseListing(report, code)
    {
        listing := { root: this.NewFolder(""), encrypted: false, locked: false, incomplete: false, readable: false, entries: [], format: "" }
        entry := ""
        while !report.AtEOF
        {
            line := RTrim(report.ReadLine(), "`r`n")
            if !listing.readable
            {
                if line = "----------"
                    listing.readable := true
                else if code && (line ~= "i)encrypted archive|Wrong password\?")
                    listing.locked := true
                else if RegExMatch(line, "^Type = (.+)$", &formatMatch)
                    listing.format := Trim(formatMatch[1])
            }
            else if SubStr(line, 1, 7) = "Path = "
            {
                if entry
                    this.AddEntry(listing, entry)
                entry := { path: SubStr(line, 8), folder: false, size: -1, encrypted: false, anti: false, time: "", method: "" }
            }
            else if entry
            {
                if line = ""
                    this.AddEntry(listing, entry), entry := ""
                else if line = "Folder = +" || line ~= "^Attributes = (?:D|.* d[-rwx])" || SubStr(line, 1, 8) = "Mode = d"
                    entry.folder := true
                else if RegExMatch(line, "^Size = (\d+)$", &size)
                    entry.size := Integer(size[1])
                else if RegExMatch(line, "^Modified = (.+)$", &modified)
                    entry.time := modified[1]
                else if line = "Encrypted = +"
                    entry.encrypted := true
                else if SubStr(line, 1, 9) = "Method = "
                    entry.method := SubStr(line, 10)
                else if line = "Anti = +"
                    entry.anti := true
            }
            if code && (line ~= "i)Unexpected end|Missing volume")
                listing.incomplete := true
            if Mod(A_Index, 2000) = 0
            {
                if this.connection && this.connection.pid && !ProcessExist(this.connection.pid)
                    throw Error("预览已关闭。")
                Sleep(-1)
            }
        }
        if entry
            this.AddEntry(listing, entry)
        listing.incomplete := listing.incomplete || (listing.readable && code != 0)
        return listing
    }

    NewFolder(name) => { name: name, folder: true, items: [], dirs: Map(), files: 0, bytes: 0, unknown: false, time: "" }

    AddEntry(listing, entry)
    {
        if entry.anti
            return
        ;实际结果缓存和 ZIP 尾部目录没有时间字段，缺失时按空时间处理。
        entryTime := entry.HasOwnProp("time") ? entry.time : ""
        if !listing.HasOwnProp("entries")
            listing.entries := []
        listing.entries.Push(entry)
        parts := []
        for part in StrSplit(entry.path, ["\", "/"])
            if part != "" && part != "."
                parts.Push(part)
        if !parts.Length
            return
        folder := listing.root
        listing.encrypted := listing.encrypted || entry.encrypted
        for part in parts
        {
            if !entry.folder
            {
                folder.files++
                folder.bytes += Max(0, entry.size)
                folder.unknown := folder.unknown || entry.size < 0
                if A_Index = parts.Length
                {
                    folder.items.Push({ name: part, folder: false, path: entry.path, bytes: Max(0, entry.size), encrypted: entry.encrypted, time: entryTime })
                    break
                }
            }
            if entryTime != "" && (folder.time = "" || StrCompare(entryTime, folder.time) > 0)
                folder.time := entryTime
            if !folder.dirs.Has(part)
            {
                child := this.NewFolder(part)
                folder.dirs[part] := child
                folder.items.Push(child)
            }
            folder := folder.dirs[part]
        }
    }
}
