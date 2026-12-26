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
        p.Add("embedded-extract", 20, "PipeStep_ExtractDown", "", "PipeWhen_Normal")
        p.Add("output-rules", 28, "PipeStep_OutputRulesDown", "", "PipeWhen_Normal")
        p.Add("layout-direct", 30, "PipeStep_LayoutDirectDown", "", "PipeWhen_LayoutDirect")
        p.Add("layout-folder", 30, "PipeStep_LayoutFolderDown", "", "PipeWhen_LayoutFolder")
        p.Add("layout-smart", 30, "PipeStep_LayoutSmartDown", "", "PipeWhen_LayoutSmart")
        p.Add("nested-expand", 32, "PipeStep_NestedExpandDown", "", "PipeWhen_NestedExpand")
        p.Add("copy-outputs", 40, "", "PipeStep_CopyOutputsUp", "PipeWhen_Copy")
        p.Add("finalize-maintain", 100, "PipeStep_FinalizeMaintainDown", "", "PipeWhen_FinalizeMaintain")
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
    PipeWhen_FinalizeMaintain(frame) => (frame.isFinalize && (!this.worker || this.vaultProtected)) ? true : false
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
        if !this.exitCode && frame.nestPart = -1 && FileExist(restoredPath)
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

    ; ===== 内嵌识别/切片 + 引擎解压 + 分类 =====
    PipeStep_ExtractDown(frame)
    {
        hideBool := frame.hideBool
        if this.muilt && !this.guiShow && !hideBool
            this.Gui()
        this.failReason := ""
        this.lastErrorLine := ""
        this.extractSucceeded := false
        this.MarkStage("解压")
        this.embeddedInfo := ""
        this.embeddedProbe := ""
        this.detectedArchiveFormat := ""
        this.backendUnavailable := false
        aliasPath := ""
        scanCancelled := false
        if this.addDir2Pass
        {
            SplitPath(frame.extractPath, , &dir)
            this.password.Push(RegExReplace(dir, ".+\\"))
        }
        try
        {
            if !frame.isNested && (asExt := this.commandOptions.values.Get("as-ext", ""))
            {
                if frame.part != -1
                    throw ValueError("指定后缀适用于单卷压缩包。请保留分卷的文件名并从第一卷解压。")
                aliasPath := this.CreateArchiveAlias(frame.extractPath, asExt)
            }
            else
            {
                if this.embeddedAuto
                {
                    if frame.prepShown
                        this.SetPrepStatus("正在扫描压缩包结构，大文件可能需要几十秒…")
                    scanStage := this.StageBegin("格式识别与内嵌扫描")
                    probe := this.ProbeEmbeddedArchive(frame.extractPath, frame.part)
                    if IsObject(probe) && probe.cancelled
                        scanCancelled := true
                    else if IsObject(probe)
                    {
                        if probe.found
                        {
                            this.embeddedInfo := probe
                            endKnown := !probe.HasOwnProp("endKnown") || probe.endKnown
                            sfxDirect := probe.HasOwnProp("sfx") && probe.sfx
                            if (!sfxDirect && (probe.offset > 0 || probe.end < FileGetSize(frame.extractPath)) && endKnown)
                                aliasPath := this.CreateEmbeddedSlice(frame.extractPath, probe, frame.tmpRoot)
                            if (aliasPath = "" && this.wasCancelled)
                                scanCancelled := true
                        }
                    }
                    else
                        this.ReportNativeArchiveOffset(frame.extractPath)
                    scanDetail := (IsObject(probe) && probe.found) ? "识别到内嵌压缩包 " probe.format : "按后缀识别"
                    this.StageEnd(scanStage, scanCancelled ? "cancel" : "ok", scanDetail)
                }
                else if !frame.isNested
                {
                    scanStage := this.StageBegin("格式识别与内嵌扫描")
                    this.ReportNativeArchiveOffset(frame.extractPath)
                    this.StageEnd(scanStage, "ok", "内容识别已关闭，按后缀识别")
                }
            }
            if !scanCancelled
                this.ExtractWithZipx(frame, aliasPath ? aliasPath : frame.extractPath, frame.extractPath)
        }
        finally
        {
            if aliasPath
            {
                SplitPath(aliasPath, , &aliasFolder)
                try FileDelete(aliasPath)
                try DirDelete(aliasFolder)
            }
            if this.addDir2Pass
                this.password.Pop()
        }
        frame.aliasPath := aliasPath
        frame.scanCancelled := scanCancelled
        if scanCancelled
        {
            this.AddSkip(frame.extractPath, "内嵌压缩包扫描已取消")
            frame.stop := true
            return
        }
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
        ; 对临时解压产物应用 deleteExp（移入回收站）、renameExt/renameName/renameExp 改名，并清理空目录。
        frame.outputPlan := this.PrepareOutputLayout(frame)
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
        this.AddOutput(archiveFolder ? archiveFolder : outFile)
        if frame.extractedPassword != ""
            this.taskPassword := frame.extractedPassword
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
        child.nestPart := part
        child.nestSplitState := splitState
        child.nestTimeSave := FileGetTime(path)
        child.nestSizeSave := FileGetSize(path)
        parent.children.Push(child)
    }

    ; ===== 回溯步骤 =====
    PipeStep_CopyOutputsUp(frame)
    {
        if !frame.isFinalize && !frame.isNested
            this.CopyOutputs()
    }

    PipeStep_FinalizeMaintainDown(frame)
    {
        this.MaintainPasswords()
    }

    PipeStep_FinalizeMojibakeDown(frame)
    {
        if !this.MaybeFixMojibake()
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
