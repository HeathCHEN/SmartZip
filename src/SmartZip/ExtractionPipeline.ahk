; SmartZip 流程分区（ExtractionPipeline.ahk）：解压主流程的步骤注册与帧栈编排。
; 设计：
;   - 开关/选项决定注册哪些步骤（Pipeline.ActiveSteps 的 when 谓词）；
;   - 每个压缩包是一帧，嵌套解压由 nested-expand 步骤压入子帧，子帧完成后再按逆序回溯；
;   - 下载监视只注册 watch-layer 钩子步骤，不单独维护一套解压主流程。
; 由 SmartZip.ahk 的 class SmartZip 通过 #Include 组成。

    ; ===== 步骤注册表 =====
    BuildExtractionPipeline()
    {
        p := Pipeline("extract")
        p.Add("nested-mark", 1, "PipeStep_NestedMarkDown", "PipeStep_NestedMarkUp", "PipeWhen_Nested")
        p.Add("watch-layer", 2, "PipeStep_WatchLayerDown", "PipeStep_WatchLayerUp", "PipeWhen_NestedWatch")
        p.Add("frame-setup", 10, "PipeStep_FrameSetupDown", "PipeStep_FrameSetupUp", "PipeWhen_Normal")
        p.Add("volume-preflight", 12, "PipeStep_VolumePreflightDown", "", "PipeWhen_Normal")
        p.Add("content-gate", 14, "PipeStep_ContentGateDown", "", "PipeWhen_ContentGate")
        p.Add("precheck", 16, "PipeStep_PrecheckDown", "", "PipeWhen_Precheck")
        p.Add("exclude-rules", 18, "PipeStep_ExcludeRulesDown", "", "PipeWhen_Normal")
        p.Add("archive-scan", 19, "PipeStep_ArchiveScanDown", "PipeStep_ArchiveScanUp", "PipeWhen_Normal")
        p.Add("extract-list", 20, "PipeStep_ExtractListDown", "", "PipeWhen_Normal")
        p.Add("password-probe", 21, "PipeStep_ExtractPasswordDown", "", "PipeWhen_Normal")
        p.Add("embedded-extract", 22, "PipeStep_ExtractDown", "", "PipeWhen_Normal")
        p.Add("fallback-engines", 23, "PipeStep_FallbackEnginesDown", "", "PipeWhen_Normal")
        p.Add("extract-classify", 24, "PipeStep_ExtractClassifyDown", "", "PipeWhen_Normal")
        p.Add("output-rules", 28, "PipeStep_OutputRulesDown", "", "PipeWhen_Normal")
        p.Add("layout-direct", 30, "PipeStep_LayoutDirectDown", "", "PipeWhen_LayoutDirect")
        p.Add("layout-folder", 30, "PipeStep_LayoutFolderDown", "", "PipeWhen_LayoutFolder")
        p.Add("layout-smart", 30, "PipeStep_LayoutSmartDown", "", "PipeWhen_LayoutSmart")
        p.Add("nested-expand", 32, "PipeStep_NestedExpandDown", "", "PipeWhen_NestedExpand")
        p.Add("output-final-rename", 44, "", "PipeStep_OutputFinalRenameUp", "PipeWhen_OutputFinalRename")
        p.Add("copy-watch-before", 42, "", "PipeStep_CopyWatchBeforeUp", "PipeWhen_CopyWatch")
        p.Add("copy-outputs", 40, "", "PipeStep_CopyOutputsUp", "PipeWhen_Copy")
        p.Add("copy-delete-originals", 39, "", "PipeStep_CopyDeleteOriginalsUp", "PipeWhen_CopyDeleteAfter")
        p.Add("copy-watch-after", 38, "", "PipeStep_CopyWatchAfterUp", "PipeWhen_CopyWatch")
        p.Add("finalize-maintain", 100, "PipeStep_FinalizeMaintainDown", "", "PipeWhen_FinalizeMaintain")
        p.Add("mojibake-auto", 104, "PipeStep_MojibakeAutoDown", "", "PipeWhen_MojibakeFix")
        p.Add("mojibake-tool", 106, "PipeStep_MojibakeToolDown", "", "PipeWhen_MojibakeFix")
        p.Add("finalize-mojibake", 110, "PipeStep_FinalizeMojibakeDown", "", "PipeWhen_FinalizeMojibake")
        p.Add("finalize-delete-sources", 120, "PipeStep_FinalizeDeleteDown", "", "PipeWhen_FinalizeDelete")
        return p
    }

    NewExtractionFrame(archive, loopPath := "", nestingDepth := 0, rootIndex := 0, isNested := false)
    {
        return {
            archive: archive,
            extractPath: archive,
            nestedPath: isNested ? archive : "",
            loopPath: loopPath,
            nestingDepth: nestingDepth,
            rootIndex: rootIndex,
            rootId: isNested ? 0 : rootIndex,
            isNested: isNested ? true : false,
            isFinalize: false,
            children: [],
            stop: false,
            part: -1,
            nestPart: -1,
            splitState: "",
            nestSplitState: "",
            displayI: archive,
            tmpRoot: "",
            tmpDir: "",
            aliasPath: "",
            extractedPassword: "",
            scanCancelled: false,
            hideBool: true,
            prepShown: false,
            currentSize: 0,
            outputStage: "",
            nestingStage: "",
            timeSave: "",
            sizeSave: 0,
            nestTimeSave: "",
            nestSizeSave: 0,
            watchLayer: 0,
            nestRestoredPath: "",
            outputsPlan: 0,
            outputPlan: 0,
            primaryOutput: "",
            primaryOutputIsDir: false,
            primarySingle: false
        }
    }

    ; ===== when 谓词：开关打开/选项命中才注册对应步骤 =====
    PipeWhen_Nested(frame) => (!frame.isFinalize && frame.isNested) ? true : false
    PipeWhen_NestedWatch(frame) => (!frame.isFinalize && frame.isNested && this.watchNotifyItem) ? true : false
    PipeWhen_Normal(frame) => (!frame.isFinalize) ? true : false
    PipeWhen_ContentGate(frame) => (!frame.isFinalize && !this.embeddedAuto) ? true : false
    PipeWhen_Precheck(frame) => (!frame.isFinalize && this.extractPrecheck) ? true : false
    PipeWhen_LayoutDirect(frame) => (!frame.isFinalize && this.outputLayout = "direct") ? true : false
    PipeWhen_LayoutFolder(frame) => (!frame.isFinalize && !frame.isNested && this.outputLayout != "direct"
        && (this.outputLayout != "smart" || this.outputFolderName)) ? true : false
    PipeWhen_LayoutSmart(frame) => (!frame.isFinalize && this.outputLayout != "direct"
        && (frame.isNested || (this.outputLayout = "smart" && !this.outputFolderName))) ? true : false
    PipeWhen_NestedExpand(frame) => (!frame.isFinalize && (this.nesting || this.nestingMuilt)) ? true : false
    PipeWhen_Copy(frame) => (!frame.isFinalize && !frame.isNested && this.copyTo) ? true : false
    PipeWhen_OutputFinalRename(frame) => (!frame.isFinalize && !frame.isNested) ? true : false
    PipeWhen_CopyWatch(frame) => (!frame.isFinalize && !frame.isNested && this.copyTo && this.watchNotifyItem && !this.worker) ? true : false
    PipeWhen_CopyDeleteAfter(frame) => (!frame.isFinalize && !frame.isNested && this.copyTo && this.delAfterCopy && !this.worker) ? true : false
    PipeWhen_FinalizeMaintain(frame) => (frame.isFinalize && (!this.worker || this.vaultProtected)) ? true : false
    PipeWhen_MojibakeFix(frame) => (frame.isFinalize && !this.worker && this.mojibakeFix) ? true : false
    PipeWhen_FinalizeMojibake(frame) => (frame.isFinalize && !this.worker) ? true : false
    PipeWhen_FinalizeDelete(frame) => (frame.isFinalize && !this.worker && (this.delSource || this.delWhenHasPass)) ? true : false

    RunExtractionFrames(frames)
    {
        pipeline := this.BuildExtractionPipeline()
        pipeline.Run(this, frames)
        finalFrame := { isFinalize: true, isNested: false, stop: false, children: [] }
        pipeline.Run(this, [finalFrame])
    }

    ; ===== 帧进入/退出步骤 =====
    PipeStep_NestedMarkDown(frame)
    {
        this.MarkStage("嵌套解压")
        this.AddStep("嵌套: " frame.archive)
        frame.nestingStage := this.StageBegin("嵌套解压", "group")
        frame.timeSave := FileGetTime(frame.archive)
        frame.sizeSave := FileGetSize(frame.archive)
        this.exitCode := -1
    }

    PipeStep_NestedMarkUp(frame)
    {
        this.Loging("解压嵌套 <--> " frame.archive, A_LineNumber)
        this.StageEnd(frame.nestingStage, !this.exitCode ? "ok" : (this.wasCancelled ? "cancel" : "fail"),
            this.BaseName(frame.archive))
        if !this.exitCode
            this.WatchNoteCompletedVolume(frame.nestSplitState, frame.archive, true)
        restoredPath := frame.nestRestoredPath ? frame.nestRestoredPath : frame.archive
        if this.delIntermediate && !this.exitCode && frame.nestPart = -1 && FileExist(restoredPath)
            && FileGetTime(restoredPath) = frame.timeSave && FileGetSize(restoredPath) = frame.sizeSave
            this.RecycleItem(restoredPath, A_LineNumber)
    }

    PipeStep_WatchLayerDown(frame)
    {
        layer := this.WatchLayerEnter(frame.archive, frame.nestingDepth, frame.nestPart)
        frame.watchLayer := layer
        frame.extractPath := layer && layer.marked ? layer.marked : frame.archive
    }

    PipeStep_WatchLayerUp(frame)
    {
        restored := frame.archive
        if frame.watchLayer
        {
            restoredLayer := this.WatchLayerLeave(frame.watchLayer)
            if restoredLayer
                restored := restoredLayer
        }
        frame.nestRestoredPath := restored
    }

    PipeStep_FrameSetupDown(frame)
    {
        this.activeRootId := frame.HasOwnProp("rootId") ? frame.rootId : 0
        if frame.isNested
        {
            SplitPath(frame.extractPath, , &dir)
            SetWorkingDir(dir)
        }
        else if A_WorkingDir != this.defaultDir
            SetWorkingDir(this.defaultDir)
        if !frame.isNested
            this.index := frame.rootIndex
        tmpRoot := this.CreateExtractionTempRoot()
        if !tmpRoot
        {
            this.AddFailure(frame.extractPath, "无法创建临时解压目录")
            frame.stop := true
            return
        }
        this.temp := tmpRoot
        frame.tmpRoot := tmpRoot
        frame.tmpDir := tmpRoot "\x"
        this.failReason := ""
        this.lastErrorLine := ""
        this.extractSucceeded := false
        this.embeddedInfo := ""
        this.embeddedProbe := ""
        this.detectedArchiveFormat := ""
        this.backendUnavailable := false
        frame.aliasPath := ""
        frame.extractedPassword := ""
        frame.scanCancelled := false
    }

    PipeStep_FrameSetupUp(frame)
    {
        if frame.tmpRoot
            try DirDelete(frame.tmpRoot, 1)
    }

    ; ===== 分卷归一与预检步骤 =====
    PipeStep_VolumePreflightDown(frame)
    {
        i := frame.extractPath
        part := this.IsPart(i)
        if part = 0
        {
            vol := ArchiveDetect.Volumes(i)
            reason := ""
            if !vol.firstExists
            {
                reason := "分卷不齐全，停止解压：找不到第一卷（" this.BaseName(i) " 是后续分卷）：" vol.first
                if vol.missing.Length
                    reason .= "`n缺少分卷：" this.JoinFileNames(vol.missing, 8)
            }
            else if vol.missing.Length
                reason := "分卷不齐全，停止解压：分卷不连续，缺少：" this.JoinFileNames(vol.missing, 8)
            else if vol.zero.Length
                reason := "分卷不齐全，停止解压：分卷为空，可能未下载完整：" this.JoinFileNames(vol.zero, 8)
            if reason
            {
                this.AddFailure(i, reason)
                this.AddStep("失败: " reason)
                if !frame.isNested
                    this.ShowVolumeNotices([reason])
                frame.stop := true
                return
            }
            note := "选中的是后续分卷，已自动归一到第一卷：" this.BaseName(vol.first)
            this.AddStep(note)
            if !frame.isNested
                this.ShowVolumeNotices([note])
            i := vol.first
            frame.extractPath := i
            if !frame.isNested
                this.arr[frame.rootIndex] := vol.first
            part := 1
        }
        splitState := this.InspectSplitVolume(i)
        if splitState.isVolume && !splitState.complete
        {
            reason := splitState.reason
            this.WatchNotePendingVolume(splitState, i)
            this.AddFailure(i, reason)
            if !frame.isNested && !this.SilentMode()
                this.ShowVolumeNotices([reason])
            frame.stop := true
            return
        }
        if splitState.isVolume && splitState.complete && !frame.isNested
            this.WatchNoteCompletedVolume(splitState, i, false)
        frame.part := part
        frame.splitState := splitState
        frame.displayI := this.DisplayArchivePath(i)
        this.currentSize := FileGetSize(i)
        frame.currentSize := this.currentSize
        hideBool := this.currentSize / 1024 / 1024 < this.hideRunSize
        frame.hideBool := hideBool
        prepShown := !frame.isNested && !this.muilt && !this.cmdHide && !this.guiShow && !this.SilentMode()
            && !hideBool && this.to = "x" && this.currentSize >= 64 * 1024 * 1024
        frame.prepShown := prepShown
        if prepShown
            this.ShowPrepStatus("正在识别压缩包…")
    }

    PipeStep_ContentGateDown(frame)
    {
        if frame.isNested || frame.part != -1 || DirExist(frame.extractPath)
            return
        if this.commandOptions.values.Has("as-ext")
            return
        SplitPath(frame.displayI, , , &inputExt)
        if !this.IsArchiveExt(inputExt)
        {
            this.AddFailure(frame.extractPath, "不是压缩包，或后缀不在压缩包扩展名列表里（「自动识别压缩包格式（忽略扩展名）」已关闭，可用 --as-ext 手动指定后缀）")
            this.AddStep("未识别为压缩包: 已关闭内容识别，后缀 " (inputExt ? "." inputExt : "（无）") " 不在压缩包扩展名列表")
            frame.stop := true
        }
    }

    PipeStep_PrecheckDown(frame)
    {
        if frame.isNested || frame.currentSize < 20 * 1024 * 1024
            return
        prepShown := frame.prepShown
        if prepShown
            this.SetPrepStatus("正在预检压缩包（空间与同名项）…")
        precheckStage := this.StageBegin("预检")
        precheckOK := this.PrecheckExtraction(frame.extractPath)
        this.StageEnd(precheckStage, precheckOK ? "ok" : (this.wasCancelled ? "cancel" : "fail"))
        if !precheckOK
            frame.stop := true
    }

    ; ===== 格式识别/内嵌扫描/切片（独立注册步骤） =====
    PipeStep_ArchiveScanDown(frame)
    {
        frame.aliasPath := ""
        frame.aliasFolder := ""
        frame.aliasDir := ""
        frame.scanCancelled := false
        frame.embeddedInfo := ""
        frame.embeddedProbe := ""
        frame.detectedArchiveFormat := ""
        frame.backendUnavailable := false
        frame.addDir2PassPushed := false
        if this.addDir2Pass
        {
            SplitPath(frame.extractPath, , &dir)
            this.password.Push(RegExReplace(dir, ".+\\"))
            frame.addDir2PassPushed := true
        }
        try
        {
            ; 浏览器重命名的 zip 分卷主卷：在交给 7-Zip 前建基名一致的临时别名。
            if frame.part != -1 && frame.HasOwnProp("splitState") && IsObject(frame.splitState)
            {
                aliasGroup := ArchiveDetect.CreateSplitAlias(frame.splitState, frame.extractPath)
                if IsObject(aliasGroup)
                {
                    frame.aliasPath := aliasGroup.main
                    frame.aliasDir := aliasGroup.dir
                }
            }
            asExt := !frame.isNested ? this.commandOptions.values.Get("as-ext", "") : ""
            if asExt != "" && frame.part != -1
                throw ValueError("指定后缀适用于单卷压缩包。请保留分卷的文件名并从第一卷解压。")
            if this.embeddedAuto
            {
                if frame.prepShown
                    this.SetPrepStatus("正在扫描压缩包结构，大文件可能需要几十秒…")
                scanStage := this.StageBegin("格式识别与内嵌扫描")
                probe := this.ProbeEmbeddedArchive(frame.extractPath, frame.part)
                if IsObject(probe) && probe.cancelled
                    frame.scanCancelled := true
                else if IsObject(probe)
                {
                    if probe.found
                    {
                        frame.embeddedInfo := probe
                        endKnown := !probe.HasOwnProp("endKnown") || probe.endKnown
                        sfxDirect := probe.HasOwnProp("sfx") && probe.sfx
                        if (!sfxDirect && (probe.offset > 0 || probe.end < FileGetSize(frame.extractPath)) && endKnown)
                            frame.aliasPath := this.CreateEmbeddedSlice(frame.extractPath, probe, frame.tmpRoot)
                        if (frame.aliasPath = "" && this.wasCancelled)
                            frame.scanCancelled := true
                    }
                }
                else
                    this.ReportNativeArchiveOffset(frame.extractPath)
                scanDetail := (IsObject(probe) && probe.found) ? "识别到内嵌压缩包 " probe.format : "按后缀识别"
                this.StageEnd(scanStage, frame.scanCancelled ? "cancel" : "ok", scanDetail)
            }
            ; --as-ext 仍先按统一内容检测（与默认自动识别一致）；没有可切出的内嵌切片时再按指定后缀建别名。
            if asExt != "" && frame.aliasPath = ""
                frame.aliasPath := this.CreateArchiveAlias(frame.extractPath, asExt)
            else if asExt = "" && !this.embeddedAuto && !frame.isNested
            {
                scanStage := this.StageBegin("格式识别与内嵌扫描")
                this.ReportNativeArchiveOffset(frame.extractPath)
                this.StageEnd(scanStage, "ok", "内容识别已关闭，按后缀识别")
            }
        }
        catch as err
        {
            this.ArchiveScanCleanup(frame)
            throw err
        }
        if frame.scanCancelled
        {
            this.AddSkip(frame.extractPath, "内嵌压缩包扫描已取消")
            frame.stop := true
        }
    }

    PipeStep_ArchiveScanUp(frame)
    {
        this.ArchiveScanCleanup(frame)
    }

    ArchiveScanCleanup(frame)
    {
        if frame.HasOwnProp("aliasPath") && frame.aliasPath
        {
            aliasPath := frame.aliasPath
            frame.aliasPath := ""
            SplitPath(aliasPath, , &aliasFolder)
            try FileDelete(aliasPath)
            try DirDelete(aliasFolder)
        }
        if frame.HasOwnProp("aliasDir") && frame.aliasDir
        {
            aliasDir := frame.aliasDir
            frame.aliasDir := ""
            try DirDelete(aliasDir, 1)
        }
        if frame.HasOwnProp("addDir2PassPushed") && frame.addDir2PassPushed
        {
            frame.addDir2PassPushed := false
            if this.password.Length
                this.password.Pop()
        }
    }

    ExtractIsSuccess(tmpDir)
    {
        if !this.exitCode
            return true
        if !DirExist(tmpDir)
        {
            if !this.failReason
                this.failReason := this.ExitReason(this.exitCode)
            return false
        }
        if this.exitCode != 255
        {
            folderSize := this.fileSystemObject.GetFolder(tmpDir).Size
            this.Loging("文件大小: " this.currentSize " 临时文件夹大小: " folderSize, A_LineNumber)
            if folderSize >= this.currentSize
                return true
            else if folderSize / this.currentSize * 100 > this.succesSpercent
                return true
        }
        if !this.failReason
            this.failReason := this.ExitReason(this.exitCode)
        this.RecycleItem(tmpDir, A_LineNumber, true)
        return false
    }

    ; ===== 解压引擎：列目录/加密检测 → 密码探测 → 7-Zip 解压 → 回退引擎 → 结果判定 =====
    PipeStep_ExtractListDown(frame)
    {
        frame.extractPathUsed := frame.aliasPath ? frame.aliasPath : frame.extractPath
        path := frame.extractPathUsed
        frame.extractPass := ""
        frame.extractMatchedPassword := ""
        frame.extractExtractedPassword := ""
        frame.extractNeedPass := 0
        frame.extractError := false
        frame.extractContinue := false
        frame.extractProbeNeeded := false
        frame.extractNeedFallback := false
        frame.extractFallbackKind := ""
        frame.extractAborted := false
        this.unsafeArchive := false
        this.PassGuiClose()
        this.AddStep("7-Zip 探测: " path)
        if this.logLevel
            this.log .= '`n#####`n' path '`n'
        this.continue := false
        this.error := false
        this.isFile := this.isCmdReturn := false
        this.needPass := 4
        cmdArgs := QuoteArg(this.7z) " l -slt -bsp1 " QuoteArg(path)
        if this.cmdLog
            this.testLog .= '`n#####`n' cmdArgs '`n'
        listStage := this.StageBegin("列目录与加密检测")
        this.RunCmd(cmdArgs, , CheckEncrypted)
        if this.needPass = 4
            this.needPass := 0
        this.StageEnd(listStage, "ok", this.needPass = 0 ? "未加密" : (this.needPass = 3 ? "无法读取" : "需要密码"))
        switch this.needPass
        {
            case 0:
                frame.extractNeedPass := 0
                return
            case 1:
                this.EnsureTaskPasswordLibrary()
                frame.extractNeedPass := 1
                frame.extractProbeNeeded := true
                return
            case 2:
            {
                this.EnsureTaskPasswordLibrary()
                total := 0
                for n in this.password
                    if n
                        total += 1
                this.PassGuiShow("7-Zip", total)
                idx := 0
                autoStage := this.StageBegin("自动尝试密码")
                matchedPassword := ""
                pass := ""
                try
                {
                    for n in this.password
                    {
                        if n
                        {
                            idx += 1
                            this.PassGuiUpdate(idx, total, "7-Zip")
                            this.isFile := this.isCmdReturn := false
                            this.needPass := 5
                            cmdArgs := QuoteArg(this.7z) " l -slt -bsp1 " QuoteArg("-p" n) " " QuoteArg(path)
                            this.RunCmd(cmdArgs, , CheckEncrypted)
                            if this.cmdLog
                                this.testLog .= '`n#####`n' cmdArgs '`n'
                            if this.needPass = 1
                            {
                                this.error := 0
                                matchedPassword := this.AddPass(n, frame.loopPath != "")
                                this.RecordTaskPasswordUse(matchedPassword, frame.archive, frame.nestingDepth, frame.isNested)
                                pass := " " QuoteArg("-p" matchedPassword)
                                this.AddStep("密码匹配: 第 " idx " / " total " 个（7-Zip）")
                                this.PassGuiClose()
                                break
                            }
                        }
                    }
                }
                finally
                    this.StageEnd(autoStage, matchedPassword != "" ? "ok" : "fail",
                        "尝试 " idx " / " total " 个密码")
                this.PassGuiClose()
                frame.extractNeedPass := this.needPass
                frame.extractError := this.error ? true : false
                if matchedPassword != ""
                {
                    frame.extractPass := pass
                    frame.extractMatchedPassword := matchedPassword
                    return
                }
                frame.extractProbeNeeded := true
                return
            }
            case 3:
                frame.extractNeedPass := 3
                frame.extractNeedFallback := true
                frame.extractFallbackKind := "unreadable"
                return
        }

        CheckEncrypted(LineNum, Line)
        {
            if this.isCmdReturn
                return
            if this.cmdLog
                this.testLog .= "[" LineNum "] " line '`n'
            if !this.isFile && InStr(Line, "Attributes = A") || Line ~= "CRC = [A-Z0-9]+"
                this.isFile := true
            else if this.isFile && InStr(Line, "Attributes = D") || Line ~= "CRC = *?$"
                this.isFile := false
            else if InStr(Line, "Encrypted = -")
                this.needPass := 0
            else if InStr(Line, "Wrong password?")
                LogAndReturn(2, A_LineNumber)
            else if InStr(Line, "Encrypted = +")
                LogAndReturn(1, A_LineNumber)
            else if InStr(Line, "Enter password (will not be echoed):")
                LogAndReturn(2, A_LineNumber)
            else if this.needPass = 5 && InStr(Line, "Errors: 1")
                LogAndReturn(2, A_LineNumber)
            else if InStr(Line, "Unexpected end of archive")
            {
                this.SetFail("压缩包不完整：缺少后续分卷（.z02/.z03…）或文件未下载完整")
                this.continue := true, LogAndReturn(3, A_LineNumber)
            }
            else if InStr(Line, "Errors: 1") || InStr(Line, "Cannot open the file as archive")
            {
                this.SetFail("无法读取压缩包（不是压缩包、格式不支持或文件已损坏）")
                this.continue := true, LogAndReturn(3, A_LineNumber)
            }
            if InStr(Line, "Data Error") || InStr(Line, "CRC Failed")
                this.SetFail("压缩包数据损坏（CRC 校验失败）")
            if InStr(Line, "ERROR")
                this.lastErrorLine := Trim(Line)
            LogAndReturn(num := "", logLineNum := "")
            {
                this.isCmdReturn := true
                this.needPass := num
                ProcessClose(this.CMDPID), ProcessWaitClose(this.CMDPID)
                this.CMDPID := 0
                this.Loging(cmdArgs '`n[' LineNum '] ' line, logLineNum, this.needPass > 2 ? 3 : 4)
            }
        }
    }

    PipeStep_ExtractPasswordDown(frame)
    {
        if frame.extractNeedFallback || frame.extractAborted || !frame.extractProbeNeeded
            return
        path := frame.extractPathUsed
        candidates := this.PasswordCandidateCount()
        candidateNote := this.externalVaultIssue ? "（外部密码库候选缺失）" : ""
        this.AddStep("密码候选: " candidates " 个" candidateNote)
        probeStage := this.StageBegin("自动尝试密码")
        probe := this.FindPasswordParallel(path, this.password)
        this.StageEnd(probeStage, probe.password ? "ok" : (probe.continue ? "fail" : "fail"),
            probe.password ? "找到可用密码" : (probe.reason ? probe.reason : "没有可用密码"))
        if probe.continue
        {
            this.continue := true
            frame.extractContinue := true
            frame.extractNeedFallback := true
            frame.extractFallbackKind := "continue"
            frame.extractError := true
            return
        }
        this.error := !probe.password
        frame.extractError := this.error ? true : false
        if probe.password
        {
            matchedPassword := this.AddPass(probe.password, frame.loopPath != "")
            this.RecordTaskPasswordUse(matchedPassword, frame.archive, frame.nestingDepth, frame.isNested)
            frame.extractMatchedPassword := matchedPassword
            frame.extractPass := " " QuoteArg("-p" matchedPassword)
            this.AddStep("密码匹配: 7-Zip")
        }
        else if probe.reason
            this.SetFail(this.vaultLockedIssue ? "密码库已锁定，无可用密码"
                : this.externalVaultIssue ? "外部密码库读取失败；" probe.reason
                : probe.reason)
    }

    PipeStep_ExtractDown(frame)
    {
        path := frame.extractPathUsed
        tmpDir := frame.tmpDir
        part := frame.part
        loopPath := frame.loopPath
        hideBool := frame.hideBool
        originalPath := frame.extractPath
        pass := frame.extractPass
        matchedPassword := frame.extractMatchedPassword
        extractedPassword := frame.extractExtractedPassword
        if frame.extractAborted || frame.extractNeedFallback
            return
        if !frame.extractNeedPass || !frame.extractError
        {
            this.Run7z(hideBool, 'x', path, '-aou -o' QuoteArg(tmpDir) " " this.ExtractionFormatArg(path) pass this.excludeArgs this.codePage, hideBool || this.guiShow, () => this.ExtractIsSuccess(tmpDir), A_LineNumber)
            if this.ExtractIsSuccess(tmpDir)
            {
                this.extractSucceeded := true
                extractedPassword := matchedPassword
                frame.extractExtractedPassword := extractedPassword
                if part != -1
                    return
                if loopPath
                    this.WatchRecycleNestedSource(path, A_LineNumber)
                else
                    this.ScheduleSourceDelete(originalPath, pass, part, loopPath)
            }
            else
            {
                frame.extractNeedFallback := true
                frame.extractFallbackKind := "failed"
            }
        }
        else
        {
            ;命令行/后台任务不能弹 7zG 的密码输入框，否则会无限等待。
            silentMode := this.SilentMode()
            if silentMode
            {
                if !this.failReason
                    this.failReason := this.vaultLockedIssue ? "密码库已锁定，无可用密码"
                        : this.externalVaultIssue ? "压缩包已加密，外部密码库读取失败，无法自动尝试密码库"
                        : "压缩包已加密，密码库中没有可用密码"
                frame.extractAborted := true
                return
            }
            this.tryPasssword := ""
            if this.autoAddPass || (this.resultNotify && !this.worker)
                SetTimer(TrackPass, 50)
            this.manualPasswordPending := true
            try this.Run7z(false, 'x', path, '-aou -o' QuoteArg(tmpDir) " " this.ExtractionFormatArg(path) pass this.excludeArgs this.codePage, , () => this.ExtractIsSuccess(tmpDir), A_LineNumber)
            finally
            {
                SetTimer(TrackPass, 0), ToolTip()
                this.FinishManualPasswordStages()
                try this.DeleteProp("manualPasswordPending")
            }
            if this.autoAddPass && this.tryPasssword && this.exitCode != 255
            {
                this.error := true
                this.AddStep("验证手动输入的密码")
                this.CheckCMD(, QuoteArg(this.7z) " t -bsp1 " QuoteArg(path) " " QuoteArg("-p" this.tryPasssword))
                if !this.error
                    matchedPassword := this.AddPass(this.tryPasssword, loopPath != "")
            }
            else if this.exitCode = 0
                matchedPassword := this.tryPasssword
            success := this.ExtractIsSuccess(tmpDir)
            if success
            {
                this.extractSucceeded := true
                extractedPassword := matchedPassword
                frame.extractExtractedPassword := extractedPassword
                frame.extractMatchedPassword := matchedPassword
                if matchedPassword != ""
                    this.RecordTaskPasswordUse(matchedPassword, frame.archive, frame.nestingDepth, frame.isNested)
            }
            if success && part = -1
            {
                if loopPath
                    this.WatchRecycleNestedSource(path, A_LineNumber)
                else if this.delSource || this.delWhenHasPass
                    this.ScheduleSourceDelete(originalPath, "manual", part, loopPath)
            }
            else if !success
            {
                frame.extractNeedFallback := true
                frame.extractFallbackKind := "manual-failed"
            }
        }

        TrackPass()
        {
            ; 7zG 的密码框是独立窗口（与进度窗同进程、不同 HWND），不能只看标题；
            ; 这里按“窗口里有没有密码输入框”判断，避免依赖界面语言。
            prompt := this.PasswordPromptWindow(this.Manual7zGPid())
            this.TrackManualPasswordStage(prompt ? true : false)
            if !prompt
            {
                ToolTip()
                return
            }
            try
                this.tryPasssword := ControlGetText("Edit1", prompt)
            if this.autoAddPass && this.tryPasssword && !this.vaultProtected
                ToolTip "当前密码 : " this.tryPasssword
        }
    }

    PipeStep_FallbackEnginesDown(frame)
    {
        if !frame.extractNeedFallback
            return
        path := frame.extractPathUsed
        tmpDir := frame.tmpDir
        part := frame.part
        loopPath := frame.loopPath
        originalPath := frame.extractPath
        pass := frame.extractPass
        matchedPassword := frame.extractMatchedPassword
        extractedPassword := frame.extractExtractedPassword
        if this.TryFallback(path, tmpDir, pass, &extractedPassword, matchedPassword)
        {
            this.extractSucceeded := true
            if this.needPass = 0
                extractedPassword := ""
            frame.extractExtractedPassword := extractedPassword
            if extractedPassword != ""
                this.RecordTaskPasswordUse(extractedPassword, frame.archive, frame.nestingDepth, frame.isNested)
            if part != -1
                return
            if loopPath
                this.WatchRecycleNestedSource(path, A_LineNumber)
            else
                this.ScheduleSourceDelete(originalPath, pass, part, loopPath)
            return
        }
        if frame.extractFallbackKind = "unreadable" || frame.extractFallbackKind = "continue"
        {
            if this.IsMp4File(path)
                this.failReason := "这是 MP4 视频，不是压缩包（文件后缀可能被改错）"
            else if !this.failReason
                this.failReason := "无法读取压缩包（不是压缩包、格式不支持或文件已损坏）"
        }
    }

    PipeStep_ExtractClassifyDown(frame)
    {
        this.ArchiveScanCleanup(frame)
        if frame.scanCancelled
            return
        if !this.extractSucceeded && (!DirExist(frame.tmpDir) || (this.failReason && this.FileCount(frame.tmpDir) = 0))
            this.ClassifyEmbeddedFailure()
        if !DirExist(frame.tmpDir)
        {
            if this.extractSucceeded
            {
                this.AddEmptyExtractionSuccess(frame.tmpDir, 0, frame.loopPath != "")
                frame.stop := true
                return
            }
            if this.failReason
                this.AddFailure(frame.extractPath, this.failReason)
            else
                this.AddFailure(frame.extractPath, "未能解压出任何文件（可能是密码错误、格式不支持或压缩包已损坏）")
            frame.stop := true
        }
    }

    ; ===== 排除规则与输出规则步骤 =====
    PipeStep_ExcludeRulesDown(frame)
    {
        ; 重新按当前规则生成 7-Zip 排除参数，确保本步骤实际过滤 excludeExt/excludeName。
        if this.HasOwnProp("excludeRulesUse")
            this.excludeArgs := this.ExcludeArguments(frame.isNested ? true : this.excludeRulesUse, this.excludeRulesExtra)
        else
            this.excludeArgs := this.ExcludeArguments(true)
    }

    PipeStep_OutputRulesDown(frame)
    {
        ; 输出整理前只应用 deleteExp（移入回收站）并清理空目录；改名统一在最终产物阶段执行。
        frame.outputPlan := this.PrepareOutputLayout(frame)
    }

    ; 全部嵌套子帧回溯完成后，对本次根任务的最终产物应用改名规则。
    PipeStep_OutputFinalRenameUp(frame)
    {
        this.FinalizeOutputRenames(frame.HasOwnProp("rootId") ? frame.rootId : 0)
    }

    ; ===== 输出布局步骤（按 outputLayout 注册其中一个） =====
    PrepareOutputLayout(frame)
    {
        outputStage := this.StageBegin("输出整理")
        frame.outputStage := outputStage
        failBefore := this.failures.Length
        loop files frame.tmpDir "\*.*", "RDF"
            this.AfterUnzip(A_LoopFileFullPath)
        this.CleanEmptyFolders(frame.tmpDir)
        count := 0, souceFile := ""
        loop files frame.tmpDir "\*.*", "DF"
        {
            count := A_Index, souceFile := A_LoopFileFullPath
            if A_Index > 2
                break
        }
        if !count
        {
            if this.extractSucceeded
            {
                this.AddEmptyExtractionSuccess(frame.tmpDir, outputStage, frame.loopPath != "")
                frame.stop := true
                return 0
            }
            this.AddFailure(frame.extractPath, this.failReason ? this.failReason : "解压完成但没有得到任何文件")
            this.RecycleItem(frame.tmpDir, A_LineNumber, true)
            this.StageEnd(outputStage, "fail", "没有可整理的产物")
            frame.stop := true
            return 0
        }
        this.AddStep("输出: " this.FileCount(frame.tmpDir) " 个文件 / " this.DirSize(frame.tmpDir) " 字节")
        notDir := 0, souceFile2 := ""
        loop files frame.tmpDir "\*.*", "FR"
        {
            if !DirExist(A_LoopFileFullPath)
                notDir++, souceFile2 := A_LoopFileFullPath
            if notDir = 2
                break
        }
        return { outputStage: outputStage, failBefore: failBefore, count: count, notDir: notDir,
            souceFile: souceFile, souceFile2: souceFile2 }
    }

    CompletePlacedOutput(frame, p, outFile, isDir, singleItem, archiveFolder)
    {
        this.AddStep("移动: " outFile)
        if archiveFolder
        {
            if !this.HasOwnProp("keepOutputNames")
                this.keepOutputNames := Map()
            this.keepOutputNames[WatchPathKey(WatchNormalizePath(archiveFolder))] := true
        }
        this.AddOutput(archiveFolder ? archiveFolder : outFile)
        if frame.extractedPassword != ""
            this.RecordTaskPasswordUse(frame.extractedPassword, frame.archive, frame.nestingDepth, frame.isNested)
        if this.resultNotify && !this.worker && !this.vaultProtected && frame.extractedPassword != ""
            this.resultPasswords[frame.extractedPassword] := true
        if !frame.isNested
        {
            this.successCount++
            this.extractedFolder := archiveFolder
        }
        if singleItem
            this.RecycleItem(frame.tmpDir, A_LineNumber, true)
        this.StageEnd(p.outputStage, this.failures.Length > p.failBefore ? "fail" : "ok",
            "产物: " this.BaseName(archiveFolder ? archiveFolder : outFile))
        frame.primaryOutput := outFile
        frame.primaryOutputIsDir := isDir
        frame.primarySingle := singleItem
        frame.outputsPlan := { mode: "primary", items: [outFile], itemCount: 1 }
    }

    PipeStep_LayoutDirectDown(frame)
    {
        p := frame.HasOwnProp("outputPlan") ? frame.outputPlan : this.PrepareOutputLayout(frame)
        if !IsObject(p)
            return
        result := this.MoveDirectOutputs(frame.extractPath, frame.tmpDir, frame.loopPath ? A_WorkingDir : "", !frame.isNested)
        this.StageEnd(p.outputStage, this.failures.Length > p.failBefore ? "fail" : "ok", "直接解压到目标位置")
        frame.outputsPlan := { mode: "direct", items: result.moved, itemCount: result.itemCount }
    }

    PipeStep_LayoutFolderDown(frame)
    {
        p := frame.HasOwnProp("outputPlan") ? frame.outputPlan : this.PrepareOutputLayout(frame)
        if !IsObject(p)
            return
        displayI := frame.displayI
        archiveFolder := this.CreateArchiveOutputFolder(displayI, A_WorkingDir, this.outputLayout, this.outputFolderName)
        if !archiveFolder
        {
            this.AddFailure(frame.extractPath, "无法创建同名文件夹：" A_WorkingDir)
            this.StageEnd(p.outputStage, "fail", "无法创建同名文件夹")
            frame.stop := true
            return
        }
        singleItem := this.IsSingleOutput(p.count, p.notDir)
        if singleItem
        {
            source := p.notDir = p.count ? p.souceFile2 : p.souceFile
            isDir := DirExist(source)
            SplitPath(source, &name, , &ext)
            dest := (archiveFolder ? archiveFolder : A_WorkingDir) "\" name
        }
        else
        {
            source := frame.tmpDir
            isDir := true
            SplitPath(displayI, , , , &nameNoExt)
            dest := archiveFolder ? archiveFolder : A_WorkingDir "\" nameNoExt
        }
        outFile := this.MoveItem(source, dest, isDir, A_LineNumber, archiveFolder && !singleItem)
        if outFile = source
        {
            if archiveFolder
                try DirDelete(archiveFolder)
            this.exitCode := -1
            this.AddFailure(frame.extractPath, "无法把解压结果移动到目标文件夹（可能权限不足、路径过长或目标被占用）")
            this.StageEnd(p.outputStage, "fail", "移动产物失败")
            frame.stop := true
            return
        }
        this.CompletePlacedOutput(frame, p, outFile, isDir, singleItem, archiveFolder)
    }

    PipeStep_LayoutSmartDown(frame)
    {
        p := frame.HasOwnProp("outputPlan") ? frame.outputPlan : this.PrepareOutputLayout(frame)
        if !IsObject(p)
            return
        singleItem := this.IsSingleOutput(p.count, p.notDir)
        if !singleItem
        {
            ; smart 多顶层项目：不再套压缩包名文件夹，直接放进工作目录。外层与嵌套一致。
            result := this.MoveDirectOutputs(frame.extractPath, frame.tmpDir, A_WorkingDir, !frame.isNested)
            this.StageEnd(p.outputStage, this.failures.Length > p.failBefore ? "fail" : "ok", "直接解压到目标位置")
            frame.outputsPlan := { mode: "direct", items: result.moved, itemCount: result.itemCount }
            return
        }
        source := p.notDir = p.count ? p.souceFile2 : p.souceFile
        isDir := DirExist(source)
        SplitPath(source, &name, , &ext)
        dest := A_WorkingDir "\" name
        outFile := this.MoveItem(source, dest, isDir, A_LineNumber, false)
        if outFile = source
        {
            this.exitCode := -1
            this.AddFailure(frame.extractPath, "无法把解压结果移动到目标文件夹（可能权限不足、路径过长或目标被占用）")
            this.StageEnd(p.outputStage, "fail", "移动产物失败")
            frame.stop := true
            return
        }
        this.CompletePlacedOutput(frame, p, outFile, isDir, true, "")
    }

    ; ===== 嵌套展开步骤：校验候选并压入子帧（替代旧 UnZipNesting 递归） =====
    PipeStep_NestedExpandDown(frame)
    {
        if !frame.outputsPlan || !IsObject(frame.outputsPlan)
            return
        if !this.nesting && !this.nestingMuilt
            return
        depth := frame.nestingDepth + 1
        candidates := []
        plan := frame.outputsPlan
        if plan.mode = "direct"
        {
            count := plan.itemCount
            for path in plan.items
            {
                if DirExist(path)
                {
                    if count = 1 && this.nestingMuilt
                        loop files path "\*.*", "F"
                            candidates.Push({ path: A_LoopFileFullPath, ext: A_LoopFileExt, depth: depth })
                }
                else if (count = 1 ? this.nesting : this.nestingMuilt)
                {
                    SplitPath(path, , , &ext)
                    candidates.Push({ path: path, ext: ext, depth: depth })
                }
            }
        }
        else
        {
            outFile := plan.items[1]
            if !frame.primaryOutputIsDir
            {
                if this.nesting
                {
                    SplitPath(outFile, , , &ext)
                    candidates.Push({ path: outFile, ext: ext, depth: depth })
                }
            }
            else if this.nestingMuilt
            {
                loop files outFile "\*.*", "F"
                    candidates.Push({ path: A_LoopFileFullPath, ext: A_LoopFileExt, depth: depth })
            }
        }
        for cand in candidates
            this.AddNestedFrame(frame, cand.path, cand.ext, cand.depth)
    }

    AddNestedFrame(parent, path, ext, depth)
    {
        if (!this.IsArchiveExt(ext) && !this.embeddedAuto && ArchiveDetect.Volumes(path).kind = "single")
            return
        if !this.IsArchiveExt(ext) && !this.IsArchiveFile(path) && ArchiveDetect.Volumes(path).kind = "single"
            return
        splitState := this.InspectSplitVolume(path)
        part := -1
        if splitState.isVolume
        {
            if !splitState.complete
            {
                this.WatchNotePendingVolume(splitState, path)
                this.AddFailure(path, splitState.reason)
                return
            }
            entry := splitState.first ? splitState.first : path
            if !this.IsArchiveFile(entry)
                return
            if !this.HasOwnProp("nestedVolumeDone")
                this.nestedVolumeDone := Map()
            volKey := StrLower(entry)
            if this.nestedVolumeDone.Has(volKey)
                return
            this.nestedVolumeDone[volKey] := true
            if StrLower(entry) != StrLower(path)
                this.AddStep("分卷齐全，从第一卷继续嵌套解压: " this.BaseName(entry))
            path := entry
            SplitPath(path, , , &ext)
            part := this.IsPart(path)
            if part = -1
                part := 1
        }
        else
        {
            if !this.IsArchiveFile(path)
                return
            part := this.IsPart(path)
            if !part
                return
        }
        maxDepth := 8
        if depth > maxDepth
        {
            reason := "嵌套层数超过上限（" maxDepth " 层），未继续解压：" this.BaseName(path)
            this.AddStep("嵌套超过上限: " path)
            this.AddFailure(path, reason)
            return
        }
        child := this.NewExtractionFrame(path, path, depth, 0, true)
        child.rootId := parent.rootId
        child.nestPart := part
        child.nestSplitState := splitState
        child.nestTimeSave := FileGetTime(path)
        child.nestSizeSave := FileGetSize(path)
        parent.children.Push(child)
    }

    ; ===== 回溯步骤 =====
    PipeStep_CopyWatchBeforeUp(frame)
    {
        if this.watchNotifyItem && this.copyTo && WatchShowChain()
            this.WatchChainPublish("copying")
        this.NotifyWatchCopyStage("before")
    }

    PipeStep_CopyOutputsUp(frame)
    {
        if !frame.isFinalize && !frame.isNested
            this.CopyOutputs()
    }

    PipeStep_CopyDeleteOriginalsUp(frame)
    {
        if !this.delAfterCopy || !this.copySucceeded || this.copyFailed || this.copyWasCancelled || this.copyWasSkipped
            return
        for src, dest in this.copiedTo
        {
            if !FileExist(src)
                continue
            info := DirExist(src) ? "文件夹" : this.FormatSize(FileGetSize(src))
            this.AddStep("复制后删除: " src)
            this.RecycleItem(src, A_LineNumber, true)
            if FileExist(src)
                this.AddFailure(src, "复制后删除解压产物失败")
            else
            {
                this.deletedAfterCopy[src] := info
                ShellNotifyDeleted(src)
            }
        }
    }

    PipeStep_CopyWatchAfterUp(frame)
    {
        this.NotifyWatchCopyStage("after")
    }

    PipeStep_FinalizeMaintainDown(frame)
    {
        this.MaintainPasswords()
    }

    PipeStep_MojibakeAutoDown(frame)
    {
        this.PrepareMojibakeAuto()
    }

    PipeStep_MojibakeToolDown(frame)
    {
        this.RunMojibakeTool()
    }

    PipeStep_FinalizeMojibakeDown(frame)
    {
        if !this.HasOwnProp("mojibakeState") || this.mojibakeState = "clean" || this.mojibakeState = "fixed"
            this.CopyOutputs()
    }

    PipeStep_FinalizeDeleteDown(frame)
    {
        if this.pendingDeleteSources.Length
        {
            clean := !this.failures.Length && !this.skips.Length && !this.copyFailed && !this.copyWasCancelled && !this.copyWasSkipped && !this.mojibakeSkippedCopy && !this.wasCancelled
            if clean
            {
                for src in this.pendingDeleteSources
                    this.DeleteSourceAfterExtract(src, A_LineNumber)
            }
            else
            {
                for src in this.pendingDeleteSources
                    this.AddStep("未删除源文件（本次任务存在失败/跳过/复制问题）: " this.BaseName(WatchStripInProgressSuffix(src)))
            }
            this.pendingDeleteSources := []
        }
    }
