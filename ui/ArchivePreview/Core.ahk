    __New(zip)
    {
        this.zip := zip
        this.flowTraceKind := "preview"
        this.flowTraceCurrent := ""
        this.previewFlowState := "idle"
        this.previewFlowNote := ""
        this.previewFlowNode := ""
        this.ApplyPreviewSettings()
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
        this.probeEmbeddedTimeoutSkipped := 0
        this.probeEmbeddedExtractFailed := 0
        this.probeEmbeddedAuthFailed := 0
        this.lastMaterializeKind := ""
        this.lastMaterializeDetail := ""
        this.lastExtractKind := ""
        this.lastExtractDetail := ""
        ; 后缀规则阶段解出的临时文件与失败原因，供内藏探测兜底复用，避免重复解出。
        this.directFail := ""
        ; 预览展开树缓存：命中后直接复用上次解析好的内层结构，不重新扫描。
        this.cacheTreeUsed := false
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


    PreviewSession_Always(frame) => true

    PreviewSessionRun(stepId)
    {
        frame := { stop: false }
        for step in PreviewSessionPipelineSpec().steps
        {
            if step.id != stepId
                continue
            if step.down != ""
                ObjBindMethod(this, step.down).Call(frame)
            if step.up != ""
                ObjBindMethod(this, step.up).Call(frame)
            return true
        }
        return false
    }

    PreviewSession_ConnectDown(frame)
    {
        this.connection := SmartZipWindowConnection(SmartZipWindowConnection.ExecutablePath(), "preview", ini.appearance, ini.language)
        choices := []
        for path in this.zip.arr
        {
            SplitPath(path, &name, &parent)
            choices.Push(name "    ·    " parent)
        }
        this.connection.Send("archives", choices*)
        this.selected := 1
        this.nodeSerial := 0
        this.deferred := []
        this.probeSerial := 0
        this.probeActive := false
    }

    PreviewSession_LoadDown(frame) => this.Load()
    PreviewSession_ProbePlanDown(frame) => this.StartProbe()
    PreviewSession_PasswordDown(frame) => this.PasswordStep()
    PreviewSession_ProbeStepDown(frame) => this.ProbeStep()

    PreviewSession_CloseUp(frame)
    {
        this.probeActive := false
        this.probeSerial++
        this.previewFlowState := "closed"
        this.previewFlowNote := "预览窗口已关闭"
        try this.WritePreviewFlow()
        this.connection.Stop()
        try PreviewCacheCleanupTemp(true)
        for dir in this.openTempDirs
            try DirDelete(dir, 1)
        for dir in this.previewTempDirs
            try DirDelete(dir, 1)
    }

    Show()
    {
        this.PreviewSessionRun("preview-connect")
        try
        {
            this.PreviewSessionRun("preview-load")
            this.PreviewSessionRun("preview-probe-plan")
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
                        this.PreviewSessionRun("preview-node-probe")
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
            this.PreviewSessionRun("preview-close")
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

    PollControl()
    {
        if this.connection && this.connection.pid && !ProcessExist(this.connection.pid)
        {
            this.probeAbort := true
            return true
        }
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
                case "select", "unlock", "extract", "close":
                    this.probeAbort := true
                    this.probeAbortMsg := args[1]
                    this.ProbeLog("poll abort " args[1])
                    return true
            }
        }
    }

    ; 等待独立密码弹窗时，同时监听预览主窗口是否已关闭/已发出切换操作；
    ; 主窗口关闭时立刻取消弹窗，避免宿主进程与密码弹窗残留。
    PreviewShouldCancelPrompt()
    {
        if !this.connection
            return true
        if this.connection.pid && !ProcessExist(this.connection.pid)
            return true
        loop
        {
            state := this.connection.Receive(&msg)
            if state = -1
                return true
            if state = 0
                return false
            this.deferred.Push(msg)
            switch msg[1]
            {
                case "close", "select", "unlock", "ask-password":
                    return true
            }
        }
    }

    PromptPasswordDialog(title, description)
    {
        channel := 0
        try
        {
            channel := SmartZipWindowConnection(SmartZipWindowConnection.ExecutablePath(), "password", ini.appearance, ini.language)
            channel.Send("prompt", title, description)
            loop
            {
                state := channel.Receive(&response)
                if state = 1
                    return (response.Length >= 2 && response[1] = "ok") ? response : []
                if state = -1
                    return []
                if this.PreviewShouldCancelPrompt()
                    return []
                Sleep(25)
            }
        }
        catch
        {
            return []
        }
        finally
        {
            if channel
                try channel.Stop(true)
        }
    }


    TrySend(fields*)
    {
        if this.connection
            try this.connection.Send(fields*)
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
        dir := this.target
        if dir = ""
            SplitPath(this.path, , &dir)
        return dir
    }


    IsRiskyExtension(ext) => ext != "" && RegExMatch(StrLower(ext), "i)^(exe|com|bat|cmd|ps1|psm1|vbs|vbe|js|jse|wsf|wsh|msi|msp|scr|lnk|reg|hta|pif|url|scf|cpl|msc|jar|xll|diagcab|application|appref-ms|settingcontent-ms|search-ms|website|contact|library-ms)$")


    QuoteArg(value)
    {
        return '"' RegExReplace(RegExReplace(value, '(\\*)"', '$1$1\"'), '\\+$', '$0$0') '"'
    }
