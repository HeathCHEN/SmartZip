; SmartZip 流程分区（Extraction.ahk）：由 SmartZip.ahk 的 class SmartZip 通过 #Include 组成。

    ;解压临时目录放在当前用户的 %TEMP% 下，并先建一个随机父目录，
    ;让 7-Zip 创建的子目录继承“仅当前用户可访问”的 ACL，避免 C:\SZ_ 的跨用户读写问题。
    CreateExtractionTempRoot()
    {
        base := RTrim(A_Temp, "\")
        if !base
            return ""
        loop 20
        {
            root := base "\SmartZip-" A_TickCount "-" Random(100000, 999999)
            try DirCreate(root)
            catch
                continue
            if DirExist(root)
                return root
        }
        return ""
    }

    ;解压前预检：只处理 20 MB 以上的外层包，避免小文件多一次 7-Zip 调用。
    PrecheckExtraction(path)
    {
        target := A_WorkingDir
        if SubStr(target, 1, 2) = "\\"	;UNC 路径无法查询剩余空间
            return true
        pre := ArchiveDetect.SpaceSummary(this, path, target)
        if !pre.checked
            return true
        this.AddStep("预检: 解压后约 " this.SizeText(pre.needBytes) "，目标盘剩余 " this.SizeText(pre.targetFreeBytes) "，临时盘剩余 " this.SizeText(pre.tempFreeBytes))
        if pre.conflicts
            this.AddStep("预检: " pre.conflicts " 个同名项已存在，将自动编号")
        if pre.enough
            return true
        msg := "预计解压后约 " this.SizeText(pre.needBytes) "。`n`n目标盘剩余空间: " this.SizeText(pre.targetFreeBytes)
            . "`n临时盘剩余空间: " this.SizeText(pre.tempFreeBytes)
        if pre.conflicts
            msg .= "`n`n另有 " pre.conflicts " 个同名项，继续时会自动编号。"
        if this.SilentMode() || !this.resultNotify
        {
            this.AddFailure(path, "磁盘空间不足：" msg)
            return false
        }
        if MsgBox(msg "`n`n仍要继续解压吗？", "SmartZip - 磁盘空间不足", "Icon! YN Default2") = "No"
        {
            this.AddSkip(path, "磁盘空间不足，已取消")
            return false
        }
        return true
    }

    PrecheckScan(acc, line)
    {
        ; 7z 对 .7z.001 这类 split 包会先列出外层容器（把内层 .7z 当成一个条目，
        ; 带 Size = 整个 split 大小），再在 ---------- 之后列出内层真实条目。
        ; 只统计分隔线之后的条目，避免把同一份数据算两遍（600MB 被报成 1.2GB）。
        if line = "----------"
        {
            acc.inEntries := true
            return ""
        }
        if !acc.HasProp("inEntries") || !acc.inEntries
            return ""
        if RegExMatch(line, "^Size = (\d+)$", &m)
            acc.size += Integer(m[1])
        else if RegExMatch(line, "^Path = (.+)$", &p)
        {
            name := StrSplit(p[1], "\")[1]
            if name != ""
                acc.names[name] := true
        }
        return ""
    }

    ScheduleSourceDelete(path, pass, part, isNested)
    {
        if isNested || part != -1
            return
        if this.delSource || (pass && this.delWhenHasPass)
        {
            if !path
                return
            ; 按完整路径去重；不同目录的同名文件是不同的源文件，各自入队、各自删除。
            key := StrLower(path)
            for old in this.pendingDeleteSources
                if StrLower(old) = key
                    return
            this.pendingDeleteSources.Push(path)
        }
    }

    Unzip(loopPath := "", nestingDepth := 0)
    {
        if !loopPath
        {
            this.pendingDeleteSources := []
            if !this.settingsLoaded
                this.LoadUnzipSettings()
            arr := this.arr
            if this.zsCompatible
                this.AddStep("兼容模式: 配置的 7-Zip 不支持 zstd，已改用内置 7-Zip ZS")
        } else
        {
            arr := [loopPath]
            SplitPath(loopPath, , &dir)
            SetWorkingDir(dir)
        }

        for i in arr
        {
            if !loopPath && A_WorkingDir != this.defaultDir
                SetWorkingDir(this.defaultDir)
            if !loopPath
                this.index := A_Index

            tmpRoot := this.CreateExtractionTempRoot()
            if !tmpRoot
            {
                this.AddFailure(i, "无法创建临时解压目录")
                continue
            }
            this.temp := tmpRoot
            tmpDir := tmpRoot "\x"
            try
            {
            count := 0

            ; 单文件入口也要做分卷归一：选中后卷时自动从第一卷解压；缺主卷/缺卷直接
            ; 明确失败。不能把后卷当独立压缩包硬解，否则 7z 要么报不是压缩包，要么只
            ; 看到后段内容（磁盘空间估算也会随选中卷不同而不同）。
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
                    if !loopPath
                        this.ShowVolumeNotices([reason])
                    continue
                }
                note := "选中的是后续分卷，已自动归一到第一卷：" this.BaseName(vol.first)
                this.AddStep(note)
                if !loopPath
                    this.ShowVolumeNotices([note])
                i := vol.first
                ; 任务记录/结果报告也写归一到的主卷，而不是用户点中的后卷。
                if !loopPath
                    this.arr[A_Index] := vol.first
                part := 1
            }
            ; 分卷不齐全时立即停止：不再扫描内嵌/列目录/试密码/递归解压，
            ; 也不把分卷当损坏包处理。外层不是分卷时仍按正常流程先解开外层。
            splitState := this.InspectSplitVolume(i)
            if splitState.isVolume && !splitState.complete
            {
                reason := splitState.reason
                this.WatchNotePendingVolume(splitState, i)
                this.AddFailure(i, reason)
                if !loopPath && !this.SilentMode()
                    this.ShowVolumeNotices([reason])
                continue
            }
            if splitState.isVolume && splitState.complete && !loopPath
                this.WatchNoteCompletedVolume(splitState, i, false)
            ; 下载监视会把源文件临时改名为“原名.解压中”：磁盘读取仍用带后缀的实际路径，
            ; 但输出文件夹名、扩展名识别和冲突命名必须按去掉后缀的原文件名计算。
            displayI := this.DisplayArchivePath(i)

            this.currentSize := FileGetSize(i)
            hideBool := this.currentSize / 1024 / 1024 < this.hideRunSize
            ; 大文件在识别/预检/扫描阶段先给一个可见状态，避免几十秒看起来像没启动。
            ; 只给 GUI 单文件入口显示，命令行/后台任务和小文件保持安静。
            prepShown := !loopPath && !this.muilt && !this.cmdHide && !this.guiShow && !this.SilentMode()
                && !hideBool && this.to = "x" && this.currentSize >= 64 * 1024 * 1024
            if prepShown
                this.ShowPrepStatus("正在识别压缩包…")

            ; 关闭「自动识别后缀伪装的压缩包」时：不扫描内容，也不把非压缩后缀的普通文件
            ; 交给解压器隐式嗅探；已知压缩后缀、分卷和 --as-ext 手动指定继续可用。
            if !loopPath && !this.embeddedAuto && part = -1 && !DirExist(i)
                && !this.commandOptions.values.Has("as-ext")
            {
                SplitPath(displayI, , , &inputExt)
                if !this.IsArchiveExt(inputExt)
                {
                    this.AddFailure(i, "不是压缩包，或后缀不在压缩包扩展名列表里（「自动识别后缀伪装的压缩包」已关闭，可用 --as-ext 手动指定后缀）")
                    this.AddStep("未识别为压缩包: 已关闭内容识别，后缀 " (inputExt ? "." inputExt : "（无）") " 不在压缩包扩展名列表")
                    continue
                }
            }

            if !loopPath && this.extractPrecheck && this.currentSize >= 20 * 1024 * 1024
            {
                if prepShown
                    this.SetPrepStatus("正在预检压缩包（空间与同名项）…")
                precheckStage := this.StageBegin("预检")
                precheckOK := this.PrecheckExtraction(i)
                this.StageEnd(precheckStage, precheckOK ? "ok" : (this.wasCancelled ? "cancel" : "fail"))
                if !precheckOK
                    continue
            }

            if this.muilt && !this.guiShow && !hideBool
                this.Gui()

            if this.addDir2Pass
                SplitPath(i, , &dir), this.password.Push(RegExReplace(dir, ".+\\"))
            this.failReason := ""
            this.lastErrorLine := ""
            this.extractSucceeded := false
            this.MarkStage("解压")
            aliasPath := ""
            extractedPassword := ""
            this.embeddedInfo := ""
            this.embeddedProbe := ""
            this.detectedArchiveFormat := ""
            this.backendUnavailable := false
            scanCancelled := false
            try
            {
                if !loopPath && (asExt := this.commandOptions.values.Get("as-ext", ""))
                {
                    if part != -1
                        throw ValueError("指定后缀适用于单卷压缩包。请保留分卷的文件名并从第一卷解压。")
                    aliasPath := this.CreateArchiveAlias(i, asExt)
                }
                else
                {
                    if this.embeddedAuto
                    {
                        if prepShown
                            this.SetPrepStatus("正在扫描压缩包结构，大文件可能需要几十秒…")
                        scanStage := this.StageBegin("格式识别与内嵌扫描")
                        probe := this.ProbeEmbeddedArchive(i, part)
                        if IsObject(probe) && probe.cancelled
                            scanCancelled := true
                        else if IsObject(probe)
                        {
                            if probe.found
                            {
                                this.embeddedInfo := probe
                                ; 非零偏移、或 ZIP 的 EOCD 之后还跟着数据时，切出真实包区间；
                                ; 偏移 0 且正好到文件结尾（只是后缀被改）则直接交给 7-Zip。
                                ; endKnown=false（例如 RAR5 -hp）不切“假 end”，直接把原文件交给后端。
                                endKnown := !probe.HasOwnProp("endKnown") || probe.endKnown
                                ; 自解压可执行文件（PE + 尾部归档）直接把原文件交给 7-Zip 即可，
                                ; 不切出 300MB 级切片副本；其余非零偏移内嵌包仍按原逻辑切片。
                                sfxDirect := probe.HasOwnProp("sfx") && probe.sfx
                                if (!sfxDirect && (probe.offset > 0 || probe.end < FileGetSize(i)) && endKnown)
                                    aliasPath := this.CreateEmbeddedSlice(i, probe, tmpRoot)
                                if (aliasPath = "" && this.wasCancelled)
                                    scanCancelled := true
                            }
                        }
                        else
                            this.ReportNativeArchiveOffset(i)
                        scanDetail := (IsObject(probe) && probe.found) ? "识别到内嵌压缩包 " probe.format : "按后缀识别"
                        this.StageEnd(scanStage, scanCancelled ? "cancel" : "ok", scanDetail)
                    }
                    else if !loopPath
                    {
                        scanStage := this.StageBegin("格式识别与内嵌扫描")
                        this.ReportNativeArchiveOffset(i)
                        this.StageEnd(scanStage, "ok", "内容识别已关闭，按后缀识别")
                    }
                }
                if !scanCancelled
                    zipx(aliasPath ? aliasPath : i, i)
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

            ; 取消在扫描/切片阶段就中断，不再进入解压或失败分类。
            if scanCancelled
            {
                this.AddSkip(i, "内嵌压缩包扫描已取消")
                continue
            }

            ; 只有确实没有解出文件时才按内嵌失败归类。回退引擎成功时 failReason 可能残留，
            ; 不能把成功任务误标成损坏。解压引擎本身成功时（例如空压缩包只有空文件夹），
            ; 结果为空是正常成功，不能当成损坏/失败。
            if !this.extractSucceeded && (!DirExist(tmpDir) || (this.failReason && this.FileCount(tmpDir) = 0))
                this.ClassifyEmbeddedFailure()

            if !DirExist(tmpDir)	;密码错误以及未输入正确密码
            {
                if this.extractSucceeded
                {
                    this.AddEmptyExtractionSuccess(tmpDir, 0, loopPath != "")
                    continue
                }
                if this.failReason
                    this.AddFailure(i, this.failReason)
                else
                    this.AddFailure(i, "未能解压出任何文件（可能是密码错误、格式不支持或压缩包已损坏）")
                continue
            }

            outputStage := this.StageBegin("输出整理")
            failBefore := this.failures.Length
            loop files tmpDir "\*.*", "RDF"
                AfterUnzip(A_LoopFileFullPath)
            this.CleanEmptyFolders(tmpDir)

            loop files tmpDir "\*.*", "DF"
            {
                count := A_Index, souceFile := A_LoopFileFullPath
                if A_Index > 2
                    break
            }

            ;解压后没有文件
            if !count
            {
                if this.extractSucceeded
                {
                    this.AddEmptyExtractionSuccess(tmpDir, outputStage, loopPath != "")
                    continue
                }
                this.AddFailure(i, this.failReason ? this.failReason : "解压完成但没有得到任何文件")
                this.RecycleItem(tmpDir, A_LineNumber, true)
                this.StageEnd(outputStage, "fail", "没有可整理的产物")
                continue
            }

            this.AddStep("输出: " this.FileCount(tmpDir) " 个文件 / " this.DirSize(tmpDir) " 字节")

            if this.outputLayout = "direct"
            {
                MoveDirectOutputs(i, tmpDir, loopPath ? A_WorkingDir : "", !loopPath)
                this.StageEnd(outputStage, this.failures.Length > failBefore ? "fail" : "ok", "直接解压到目标位置")
                if !loopPath
                    this.CopyOutputs()
                continue
            }

            notDir := 0
            loop files tmpDir "\*.*", "FR"
            {
                if !DirExist(A_LoopFileFullPath)
                    notDir++ , souceFile2 := A_LoopFileFullPath
                if notDir = 2
                    break
            }

            archiveFolder := ""
            if !loopPath && (this.outputLayout != "smart" || this.outputFolderName)
            {
                archiveFolder := this.CreateArchiveOutputFolder(displayI, A_WorkingDir, this.outputLayout, this.outputFolderName)
                if !archiveFolder
                {
                    this.AddFailure(i, "无法创建同名文件夹：" A_WorkingDir)
                    this.StageEnd(outputStage, "fail", "无法创建同名文件夹")
                    continue
                }
            }

            singleItem := this.IsSingleOutput(count, notDir)
            ; smart 布局（未开启同名文件夹）遇到多个顶层项目时不再新建以压缩包命名的文件夹，
            ; 直接把各顶层项目放进目标目录（保留压缩包自身结构）；嵌套解压同样适用。
            if !singleItem && !archiveFolder
            {
                MoveDirectOutputs(i, tmpDir, A_WorkingDir, !loopPath)
                this.StageEnd(outputStage, this.failures.Length > failBefore ? "fail" : "ok", "直接解压到目标位置")
                if !loopPath
                    this.CopyOutputs()
                continue
            }
            if singleItem
            {
                ; 单个文件夹包含单个文件时，沿用智能解压的单文件产物。
                source := notDir = count ? souceFile2 : souceFile
                isDir := DirExist(source)
                SplitPath(source, &name, , &ext)
                dest := (archiveFolder ? archiveFolder : A_WorkingDir) "\" name
            }
            else
            {
                source := tmpDir
                isDir := true
                SplitPath(displayI, , , , &nameNoExt)
                dest := archiveFolder ? archiveFolder : A_WorkingDir "\" nameNoExt
            }

            outFile := this.MoveItem(source, dest, isDir, A_LineNumber, archiveFolder && !singleItem)
            if outFile = source
            {
                ; 只移除空目录，保留已经移动的产物。
                if archiveFolder
                    try DirDelete(archiveFolder)
                this.exitCode := -1
                this.AddFailure(i, "无法把解压结果移动到目标文件夹（可能权限不足、路径过长或目标被占用）")
                this.StageEnd(outputStage, "fail", "移动产物失败")
                continue
            }

            this.AddStep("移动: " outFile)
            this.AddOutput(archiveFolder ? archiveFolder : outFile)
            if extractedPassword != ""
                this.taskPassword := extractedPassword
            if this.resultNotify && !this.worker && !this.vaultProtected && extractedPassword != ""
                this.resultPasswords[extractedPassword] := true
            if !loopPath
            {
                this.successCount++
                this.extractedFolder := archiveFolder
            }
            if singleItem
                this.RecycleItem(tmpDir, A_LineNumber, true)
            this.StageEnd(outputStage, this.failures.Length > failBefore ? "fail" : "ok",
                "产物: " this.BaseName(archiveFolder ? archiveFolder : outFile))

            if !isDir
            {
                if this.nesting
                    UnZipNesting(outFile, ext, nestingDepth + 1)
            }
            else if this.nestingMuilt
                loop files outFile "\*.*", "F"
                    UnZipNesting(A_LoopFileFullPath, A_LoopFileExt, nestingDepth + 1)
            if !loopPath
                this.CopyOutputs()
            }
            finally
            {
                if tmpRoot
                    try DirDelete(tmpRoot, 1)
            }
        }

        if loopPath
            return

        if !this.worker || this.vaultProtected
            this.MaintainPasswords()
        if !this.worker
        {
            if !this.MaybeFixMojibake()
                this.CopyOutputs()
        }

        ;只有整次处理没有任何错误、跳过、取消或复制问题时，才删除源文件
        if !this.worker && this.pendingDeleteSources.Length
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
                    this.AddStep("未删除源文件（本次处理存在失败/跳过/复制问题）: " WatchStripInProgressSuffix(src))
            }
            this.pendingDeleteSources := []
        }


        MoveDirectOutputs(archive, tempFolder, targetDir := "", countSuccess := true)
        {
            if !targetDir
                targetDir := this.defaultDir
            items := [], moved := []
            loop files tempFolder "\*.*", "DF"
                items.Push(A_LoopFileFullPath)
            for source in items
            {
                SplitPath(source, &name)
                destination := this.MoveDirectItem(source, RTrim(targetDir, "\") "\" name)
                if destination = source
                {
                    this.AddFailure(archive, "无法移动解压结果：" name)
                    continue
                }
                this.AddStep("移动: " destination)
                this.AddOutput(destination)
                moved.Push(destination)
            }
            try DirDelete(tempFolder)
            if moved.Length && countSuccess
                this.successCount++
            for path in moved
            {
                if DirExist(path)
                {
                    if items.Length = 1 && this.nestingMuilt
                        loop files path "\*.*", "F"
                            UnZipNesting(A_LoopFileFullPath, A_LoopFileExt, nestingDepth + 1)
                }
                else if (items.Length = 1 ? this.nesting : this.nestingMuilt)
                {
                    SplitPath(path, , , &ext)
                    UnZipNesting(path, ext, nestingDepth + 1)
                }
            }
        }

        ;执行解压
        zipx(path, originalPath)
        {
            this.unsafeArchive := false
            this.PassGuiClose()
            this.AddStep("7-Zip 探测: " path)
            if this.logLevel
                this.log .= '`n#####`n' path '`n'

            pass := ""
            matchedPassword := ""
            this.continue := false
            this.error := false

            for i in this.password
            {
                if A_Index = 1
                {
                    this.isFile := this.isCmdReturn := false
                    this.needPass := 4
                    cmdArgs := QuoteArg(this.7z) " l -slt -bsp1 " QuoteArg(path)
                    if this.cmdLog
                        this.testLog .= '`n#####`n' cmdArgs '`n'
                    listStage := this.StageBegin("列目录与加密检测")
                    this.RunCmd(cmdArgs, , CheckEncrypted)
                    ; gzip/bzip2/xz/tar 等单流格式没有逐条目 Encrypted 标记；列表正常
                    ; 结束时 needPass 仍为 4 说明没看到任何加密信号，按未加密处理，
                    ; 否则会把 tgz 误当加密包去试密码并报“密码错误或压缩包已损坏”。
                    if this.needPass = 4
                        this.needPass := 0
                    this.StageEnd(listStage, "ok", this.needPass = 0 ? "未加密" : (this.needPass = 3 ? "无法读取" : "需要密码"))

                    switch this.needPass
                    {
                        case 0: break
                        case 1:
                            this.EnsureTaskPasswordLibrary()
                            continue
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
                                            matchedPassword := this.AddPass(n, loopPath != "")
                                            this.taskPassword := matchedPassword
                                            pass := " " QuoteArg("-p" matchedPassword)
                                            this.AddStep("密码匹配: 第 " idx " / " total " 个（7-Zip）")
                                            this.PassGuiClose()
                                            break 2
                                        }
                                    }
                                }
                            }
                            finally
                                this.StageEnd(autoStage, matchedPassword != "" ? "ok" : "fail",
                                    "尝试 " idx " / " total " 个密码")
                            this.PassGuiClose()
                        }
                        case 3:
                            if this.TryFallback(path, tmpDir, pass, &extractedPassword, matchedPassword)
                            {
                                FallbackSuccess()
                                return
                            }
                            if this.IsMp4File(path)
                                this.failReason := "这是 MP4 视频，不是压缩包（文件后缀可能被改错）"
                            else if !this.failReason
                                this.failReason := "无法读取压缩包（不是压缩包、格式不支持或文件已损坏）"
                            return
                    }
                    ;无需密码时不再逐个测试密码库
                    if this.needPass = 0
                        break
                }

                ; 并发试密码：同时跑多个 7z，命中或包异常时立即结束其余进程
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
                    if this.TryFallback(path, tmpDir, pass, &extractedPassword, matchedPassword)
                    {
                        FallbackSuccess()
                        return
                    }
                    if this.IsMp4File(path)
                        this.failReason := "这是 MP4 视频，不是压缩包（文件后缀可能被改错）"
                    else if !this.failReason
                        this.failReason := "无法读取压缩包（不是压缩包、格式不支持或文件已损坏）"
                    return
                }

                this.error := !probe.password
                if probe.password
                {
                    matchedPassword := this.AddPass(probe.password, loopPath != "")
                    this.taskPassword := matchedPassword
                    pass := " " QuoteArg("-p" matchedPassword)
                    this.AddStep("密码匹配: 7-Zip")
                }
                else if probe.reason
                    this.SetFail(this.vaultLockedIssue ? "密码库已锁定，无可用密码"
                        : this.externalVaultIssue ? "外部密码库读取失败；" probe.reason
                        : probe.reason)
                break
            }

            if this.error && !this.failReason
            {
                if this.vaultLockedIssue
                    this.failReason := "密码库已锁定，无可用密码"
                else if this.externalVaultIssue
                    this.failReason := "压缩包已加密，但外部密码库读取失败，密码库候选没有参与尝试"
                else
                    this.failReason := (this.needPass = 2) ? "压缩包已加密，但没有可用密码" : "密码错误或压缩包已损坏"
            }

            if !this.needPass || !this.error	;密码正确或无需密码
            {
                this.Run7z(hideBool, 'x', path, '-aou -o' QuoteArg(tmpDir) pass this.excludeArgs this.codePage, hideBool || this.guiShow, () => IsSuccess(), A_LineNumber)

                if IsSuccess()
                {
                    this.extractSucceeded := true
                    extractedPassword := matchedPassword
                    if part != -1
                        return
                    if loopPath
                        this.WatchRecycleNestedSource(path, A_LineNumber)
                    else
                        this.ScheduleSourceDelete(originalPath, pass, part, loopPath)
                }
                else if this.TryFallback(path, tmpDir, pass, &extractedPassword, matchedPassword)
                {
                    FallbackSuccess()
                    return
                }
            } else
            {
                ;命令行/后台任务不能弹 7zG 的密码输入框，否则会无限等待。
                silentMode := this.SilentMode()
                if silentMode
                {
                    if !this.failReason
                        this.failReason := this.vaultLockedIssue ? "密码库已锁定，无可用密码"
                            : this.externalVaultIssue ? "压缩包已加密，外部密码库读取失败，无法自动尝试密码库"
                            : "压缩包已加密，密码库中没有可用密码"
                    return
                }
                this.tryPasssword := ""
                if this.autoAddPass || (this.resultNotify && !this.worker)
                    SetTimer(TrackPass, 50)
                this.manualPasswordPending := true
                try this.Run7z(false, 'x', path, '-aou -o' QuoteArg(tmpDir) this.excludeArgs this.codePage, , () => IsSuccess(), A_LineNumber)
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

                success := IsSuccess()
                if success
                {
                    this.extractSucceeded := true
                    extractedPassword := matchedPassword
                    if matchedPassword != ""
                        this.taskPassword := matchedPassword
                }
                if success && part = -1
                {
                    if loopPath
                        this.WatchRecycleNestedSource(path, A_LineNumber)
                    else if this.delSource || this.delWhenHasPass
                        this.ScheduleSourceDelete(originalPath, "manual", part, loopPath)	;密码错误需手动输入密码
                }
                else if !success && this.TryFallback(path, tmpDir, pass, &extractedPassword, matchedPassword)
                {
                    FallbackSuccess()
                    return
                }
            }

            FallbackSuccess()
            {
                this.extractSucceeded := true
                if this.needPass = 0
                    extractedPassword := ""
                if extractedPassword != ""
                    this.taskPassword := extractedPassword
                if part != -1
                    return
                if loopPath
                    this.WatchRecycleNestedSource(path, A_LineNumber)
                else
                    this.ScheduleSourceDelete(originalPath, pass, part, loopPath)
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

                ;密码错误绝不能被当成命中：7-Zip ZS 会先把这行 ERROR 写进管道，
                ;19.00 则先写 stdout 的 Errors: 1；按行判定时两种顺序都要走同一个分支。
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

            IsSuccess()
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
        }

        ;解压嵌套
        UnZipNesting(path, ext, depth := 1)
        {
            ; 压缩包后缀或内容识别到压缩包都继续解（改扩展名/内嵌偏移 0 的包也按智能解压流程续解）；
            ; 关闭内容识别时仍只按压缩后缀续解；分卷后续卷（.002/.z02 等）可能没有压缩头，
            ; 按文件名识别为分卷时也要进入后续的分卷齐全性判断，不能当成普通产物跳过。
            if (!this.IsArchiveExt(ext) && !this.embeddedAuto && ArchiveDetect.Volumes(path).kind = "single")
                return
            if !this.IsArchiveExt(ext) && !this.IsArchiveFile(path) && ArchiveDetect.Volumes(path).kind = "single"
                return

            ; 分卷成员先做完整性判定：不齐全立即停止，不再继续扫描内嵌/列目录/试密码/递归；
            ; 齐全时从第一卷正常续解（同一组内多卷出现在同一目录时只续解一次）。
            splitState := this.InspectSplitVolume(path)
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
            this.MarkStage("嵌套解压")
            this.AddStep("嵌套: " path)

            nestingStage := this.StageBegin("嵌套解压", "group")
            timeSave := FileGetTime(path), sizeSave := FileGetSize(path)
            this.exitCode := -1
            ; 仅下载监视自动解压时：当前嵌套层也临时改名为“原名.解压中”（单卷才改名），
            ; 无论成功/失败/取消/跳过都由 finally 恢复原名，再沿用既有中间层删除逻辑。
            layer := this.WatchLayerEnter(path, depth, part)
            extractPath := layer && layer.marked ? layer.marked : path
            restoredPath := path
            try
            {
                this.Unzip(extractPath, depth)
            }
            finally
            {
                if layer
                {
                    restoredLayer := this.WatchLayerLeave(layer)
                    if restoredLayer
                        restoredPath := restoredLayer
                }
            }
            this.Loging("解压嵌套 <--> " path, A_LineNumber)
            this.StageEnd(nestingStage, !this.exitCode ? "ok" : (this.wasCancelled ? "cancel" : "fail"),
                this.BaseName(path))
            if !this.exitCode
                this.WatchNoteCompletedVolume(splitState, path, true)

            if !this.exitCode && part = -1 && FileExist(restoredPath) && FileGetTime(restoredPath) = timeSave && FileGetSize(restoredPath) = sizeSave	;!exitCode &&
                this.RecycleItem(restoredPath, A_LineNumber)
        }

        ; 解压后处理
        AfterUnzip(path)
        {
            rules := this.outputRules
            isDir := DirExist(path)

            SplitPath(path, &name, &dir)

            for i in rules.deleteExp
                if name ~= i
                {
                    this.AddStep("删除: " path "（匹配 deleteExp）")
                    return this.RecycleItem(path, A_LineNumber)
                }

            name := this.RenameOutputName(name, isDir, this.renameExtMap, rules, () => this.IsArchiveFile(path))

            if path != dir "\" name
            {
                this.MarkStage("改名")
                this.AddStep("renameExt: " path " -> " dir "\" name)
                this.MoveItem(path, dir "\" name, isDir, A_LineNumber)
            }
        }

    }

    ; 底向上清理解压结果中的空目录。不能用 FSO Folder.Size = 0 判断：
    ; 只含 0 字节文件的目录 Size 也是 0，会被误删；这里按目录项是否为空判断。
    CleanEmptyFolders(dir)
    {
        loop files dir "\*.*", "D"
        {
            sub := A_LoopFileFullPath
            if !DirExist(sub)
                continue
            this.CleanEmptyFolders(sub)
            if DirExist(sub) && this.DirIsEmpty(sub)
                this.RecycleItem(sub, A_LineNumber)
        }
    }

    DirIsEmpty(dir)
    {
        try
        {
            loop files dir "\*.*", "DF"
                return false
            return true
        }
        catch
            return false
    }

    ; 解压引擎已明确成功（7-Zip 退出码 0 / 回退引擎成功），但结果没有文件；
    ; 空压缩包或只含空文件夹属于正常结果，不能记为失败。
    AddEmptyExtractionSuccess(tmpDir, outputStage, isNested := false)
    {
        if !outputStage
            outputStage := this.StageBegin("输出整理")
        this.AddStep("解压完成: 压缩包为空或只包含空文件夹（没有文件）")
        if !isNested
        {
            this.successCount++
            this.emptyExtraction := true
            this.extractedFolder := ""
        }
        this.exitCode := 0
        if tmpDir && DirExist(tmpDir)
            this.RecycleItem(tmpDir, A_LineNumber, true)
        this.StageEnd(outputStage, "ok", "压缩包为空或只包含空文件夹")
    }

    CreateArchiveAlias(path, ext)
    {
        SplitPath(path, , , &originalExt, &nameNoExt)
        if ext = originalExt
            return ""
        folder := A_Temp "\SmartZip-archive-" DllCall("GetCurrentProcessId", "UInt") "-" A_TickCount
        if !DllCall("CreateDirectoryW", "Str", folder, "Ptr", 0, "Int")
            throw OSError()
        aliasPath := folder "\" nameNoExt "." ext
        try
        {
            if !this.CreateHardLink(aliasPath, path)
                FileCopy(path, aliasPath)
            this.AddStep("按后缀 ." ext " 读取: " path)
            return aliasPath
        }
        catch
        {
            try FileDelete(aliasPath)
            try DirDelete(folder)
            throw
        }
    }

    ; 内嵌/伪装压缩包探测（仅在「自动识别后缀伪装的压缩包」开启时进入）。
    ; 不看后缀名单：先用 NativeAtZero 确认“整个文件就是压缩包”的 0 偏移快路径，
    ; 其余（任意后缀、无后缀、非零偏移、尾部带数据、已知后缀但内容不同）都走内容扫描。
    ; 返回 "" 表示走原生 7-Zip 路径。
    ProbeEmbeddedArchive(path, part := -1)
    {
        if DirExist(path) || !this.embeddedAuto
            return ""
        ; 分卷包按原文件名交给 7-Zip 直读，扫描单卷拿不到完整结束位置。
        if part != -1
            return ""
        ; 下载监视的 .解压中 占用后缀只是磁盘改名，后缀判断仍按去掉后缀的原文件名。
        SplitPath(this.DisplayArchivePath(path), , , &ext)
        ext := StrLower(ext)
        probeInfo := ArchiveDetect.ProbeForExtraction(this, path, part, ext)
        if probeInfo.HasOwnProp("detectedFormat") && probeInfo.detectedFormat != ""
            this.detectedArchiveFormat := probeInfo.detectedFormat
        if probeInfo.HasOwnProp("skip") && probeInfo.skip
            return ""
        result := probeInfo.result
        if result.cancelled
        {
            this.wasCancelled := true
            return { cancelled: true }
        }
        if (result.failure = "error")
        {
            ; 读取文件本身失败（权限/IO）：保留原始错误，交给后端/后续错误路径判断。
            this.AddStep("内嵌压缩包扫描失败: " result.error)
            this.embeddedProbe := result
            return result
        }
        this.embeddedProbe := result
        if result.found
        {
            this.detectedArchiveFormat := result.format
            endKnown := !result.HasOwnProp("endKnown") || result.endKnown
            if result.HasOwnProp("sfx") && result.sfx
            {
                stub := result.HasOwnProp("sfxStub") ? result.sfxStub : "PE 自解压"
                this.AddStep("自解压压缩包: " stub "，内嵌 " result.format " 偏移 " result.offset "（从 0 起算，结束 " result.end
                    . "，直接交给 7-Zip）")
            }
            else if endKnown
                this.AddStep("内嵌压缩包: " result.format " 偏移 " result.offset "（从 0 起算，结束 " result.end
                    . "，有效候选 " result.candidates " 个，取文件顺序第一个）")
            else
                this.AddStep("内嵌压缩包: " result.format " 偏移 " result.offset "（从 0 起算，结束位置未确认，不切片）")
            if this.currentLog
                this.currentLog.embedded := { format: result.format, offset: result.offset, end: result.end
                    , endKnown: endKnown, candidates: result.candidates, damaged: result.damaged, failure: result.failure }
        }
        else if (result.failure = "damaged")
        {
            if (result.HasOwnProp("encrypted") && result.encrypted)
                this.AddStep("内嵌 RAR5 加密头: 偏移 " result.offset "（0 起算），无法确认结束位置，不切片")
            else
                this.AddStep("内嵌压缩包扫描: 结构损坏或截断（可疑候选 " result.format " 偏移 " result.offset "，0 起算）")
        }
        return result
    }

    ; 首选后端失败、按内容识别确认过 RAR 时返回 "RAR4"/"RAR5"，否则返回 ""。
    ; 只有结构确认通过的 RAR 才算，避免把普通文件误送给 WinRAR/UnRAR。
    DetectedRarFormat()
    {
        if (this.HasOwnProp("detectedArchiveFormat") && this.detectedArchiveFormat ~= "^RAR")
            return this.detectedArchiveFormat
        if (this.HasOwnProp("embeddedInfo") && IsObject(this.embeddedInfo) && this.embeddedInfo
            && this.embeddedInfo.HasOwnProp("format") && this.embeddedInfo.format ~= "^RAR")
            return this.embeddedInfo.format
        return ""
    }

    ; 进入回退时判断是否加密头：内嵌探测结果优先，原生文件再直接看 RAR5 头。
    ; 不能只依赖 embeddedInfo：原生 .rar 走 0 偏移快路径时不会生成 embeddedInfo，
    ; 否则 -hp 包会在回退里先跑交互式目录探测而挂住。
    ArchiveHeaderEncrypted(path)
    {
        if this.HasOwnProp("embeddedInfo") && IsObject(this.embeddedInfo) && this.embeddedInfo
            && this.embeddedInfo.HasOwnProp("encrypted") && this.embeddedInfo.encrypted
            return true
        return EmbeddedArchive.Rar5HeaderEncrypted(path)
    }

    EmbeddedScanCancelled()
    {
        return this.wasCancelled || this.checkCancelled
    }

    ; 原生可读的压缩包也报告 0 起点；不做扫描、不切片，行为与旧版一致。
    ReportNativeArchiveOffset(path)
    {
        SplitPath(path, , , &ext)
        if (ext = "")
            return
        this.AddStep("压缩包: ." StrLower(ext) " 偏移 0（从 0 起算）")
    }

    ; 解压失败时补充分类：无候选 / 结构损坏或截断 / 缺密码。
    ; 只有真正失败时才写入报告，避免“非压缩后缀但 7-Zip 仍能读”的成功任务被误标成失败。
    ClassifyEmbeddedFailure()
    {
        ; 已识别但备用后端（WinRAR/UnRAR）不可用时，失败原因必须保留，
        ; 不能被改写成“结构损坏或截断”。
        if this.HasOwnProp("backendUnavailable") && this.backendUnavailable
            return
        if !this.HasOwnProp("embeddedProbe") || !IsObject(this.embeddedProbe)
            return
        ; 完整包解压成功后的权限/磁盘/移动/写入错误必须原样保留，不能被改写成探测失败。
        if (this.failReason && this.LooksLikeBackendFailure(this.failReason))
            return
        probe := this.embeddedProbe
        if (probe.HasOwnProp("failure") && probe.failure = "error")
            return
        if probe.found
        {
            if RegExMatch(this.failReason, "密码|加密")
            {
                probe.failure := "no-password"
                this.failReason := "内嵌压缩包已加密，但没有可用密码"
            }
            else
            {
                probe.failure := "damaged"
                this.failReason := "内嵌压缩包结构损坏或截断（无法解压）"
            }
            if this.currentLog
                this.currentLog.embedded.failure := probe.failure
            this.AddStep("内嵌压缩包解压失败: " (probe.failure = "no-password" ? "缺少密码" : "结构损坏或截断"))
            return
        }

        if (probe.failure != "damaged")
            probe.failure := "no-candidate"
        if (probe.HasOwnProp("encrypted") && probe.encrypted)
        {
            ; 内嵌偏移的 -hp 无法确认结束位置，所以不切片；但 7-Zip 仍可能直接读到包。
            ; 只要后端明确是缺密码，就按“需要密码”归类，不要覆盖成结构损坏。
            if RegExMatch(this.failReason, "密码|加密")
            {
                probe.failure := "no-password"
                this.failReason := "内嵌压缩包已加密，但没有可用密码"
                if this.currentLog
                    this.currentLog.embedded := { format: probe.format, offset: probe.offset, end: 0
                        , candidates: 0, damaged: probe.damaged, failure: probe.failure }
                this.AddStep("内嵌 RAR5 加密头: 缺少密码")
                return
            }
            this.failReason := "RAR5 加密头已识别，但无法确认结束位置（不切片）"
        }
        else
            this.failReason := probe.failure = "damaged" ? "内嵌压缩包结构损坏或截断" : "未发现可用的内嵌压缩包（无候选）"
        if (this.currentLog && probe.failure = "damaged")
            this.currentLog.embedded := { format: probe.format, offset: probe.offset, end: 0
                , candidates: 0, damaged: probe.damaged, failure: probe.failure }
        this.AddStep("内嵌压缩包扫描: " (probe.failure = "damaged" ? "结构损坏或截断" : "无候选"))
    }

    ; 这些是解压后端/文件系统的真实错误，优先于“内嵌探测失败”的通用文案。
    LooksLikeBackendFailure(reason)
    {
        return reason ~= "i)拒绝访问|权限|访问被拒绝|磁盘|空间不足|空间不够|无法移动|移动失败|被占用|路径过长|写入失败|读取失败|无法创建|no space|access is denied|permission denied|disk full|not enough space|cannot create"
    }

    ; 把内嵌区间切到临时目录，交给现有 zipx()/7-Zip 解压与密码流程。
    CreateEmbeddedSlice(path, info, destDir)
    {
        folder := destDir "\embedded"
        if !DirExist(folder)
            DirCreate(folder)
        ; 固定用 ASCII 文件名：输出名仍取原文件，切片名不需要保留原文件名，
        ; 也能避免保留字、超长文件名等额外问题。
        dest := folder "\slice." info.ext
        if !EmbeddedArchive.Slice(path, info.offset, info.end, dest, ObjBindMethod(this, "EmbeddedScanCancelled"))
        {
            try FileDelete(dest)
            if this.EmbeddedScanCancelled()
            {
                this.wasCancelled := true
                return ""
            }
            ; 保留底层错误信息（权限/磁盘/路径），不要盖成“内嵌包损坏”。
            errText := EmbeddedArchive.LastSliceError
            throw Error("无法写出内嵌压缩包切片：" (errText ? errText : dest))
        }
        this.AddStep("内嵌切片: " dest "（" (info.end - info.offset) " 字节）")
        return dest
    }

    IsPart(path)
    {
        ; 分卷识别统一走 ArchiveVolumes，覆盖老式 RAR(.rar/.r00)、partN(.part01.rar)、
        ; rar5、7z 多卷(.7z.001)、zip 分卷(.zip/.z01) 和通用 .NNN 编号卷。
        ; 返回 1=第一卷，0=后续卷，-1=不是分卷（单卷）。
        vol := ArchiveDetect.Volumes(path)
        if vol.kind = "single"
            return -1
        if vol.isFirst
            return 1
        this.Loging("可能是分卷包  <--> " path, A_LineNumber, 5)
        return 0
    }

    ; 判断文件是否属于分卷压缩包，以及整组分卷是否齐全。
    ; 文件名识别（ArchiveVolumes）+ 内容识别（EmbeddedArchive）合并：
    ; - 只拿到分卷之一（如单独 .zip 末卷、只有 .7z.001/.part01.rar、只有 .z01）时
    ;   complete=false 并给出明确的“分卷不齐全，停止解压”原因；
    ; - 同组分卷齐全时 complete=true，first 指向应从哪一卷开始解压；
    ; - 普通单卷压缩包/普通文件 isVolume=false，行为保持原样。
    InspectSplitVolume(path)
    {
        return ArchiveDetect.InspectSplit(path, this)
    }

    DisplayArchivePath(path)
    {
        alias := this.WatchAliasLookup(path)
        if alias != ""
            return alias
        if !this.HasProp("sourceAliasPath") || !this.sourceAliasPath
            return path
        if WatchIsInProgressPath(path)
            && StrLower(WatchStripInProgressSuffix(path)) = StrLower(this.sourceAliasPath)
            return this.sourceAliasPath
        return path
    }

    CreateArchiveOutputFolder(archive, root, layout, customName)
    {
        name := this.ArchiveOutputFolderName(archive, layout, customName)
        return this.CreateNumberedFolder(RTrim(root, "\") "\" name)
    }

    ArchiveOutputFolderName(archive, layout, customName := "")
    {
        SplitPath(archive, &archiveName)
        name := customName || layout = "archive-file-name" ? (customName ? customName : archiveName)
            : RTrim(RegExReplace(archiveName, "i)\.(?:tar\.(?:gz|bz2|xz|zst|lzma)|(?:zip|7z|rar)\.\d+|part\d+\.rar|[^.]+)$"), " .")
        return name ? name : archiveName
    }

    ExcludeArguments(useRules, extra := [])
    {
        excludeExt := [], excludeName := [], args := ""
        if useRules
        {
            ini.ReadLoop("excludeExt", excludeExt)
            ini.ReadLoop("excludeName", excludeName)
        }
        for pattern in excludeExt
            args .= " " QuoteArg("-x!*." pattern)
        for pattern in excludeName
            args .= " " QuoteArg("-x!*" pattern "*")
        for exclude in extra
            args .= " " exclude
        return args ? args " -r" : ""
    }

    FindExtensionRename(name, extensions)
    {
        match := 0
        for from, target in extensions
        {
            suffix := "." from
            length := StrLen(suffix)
            if (!match || length > match.length) && SubStr(name, -length) = suffix
                match := { length: length, target: target }
        }
        return match
    }

    RenameOutputName(name, isDir, extensions, rules, isArchive)
    {
        if !isDir && (rule := this.FindExtensionRename(name, extensions))
            && (!this.IsArchiveExt(rule.target) || isArchive.Call())
            name := SubStr(name, 1, -rule.length) "." rule.target
        for needle, replaceText in rules.renameName
            if InStr(name, needle)
                name := StrReplace(name, needle, replaceText)
        for needle, replaceText in rules.renameExp
            if name ~= needle
                name := RegExReplace(name, needle, replaceText)
        return name
    }

    CreateNumberedFolder(base)
    {
        ; 直接创建目录，避免并行解压的同名结果写到一起。
        loop
        {
            path := A_Index = 1 ? base : base "_" (A_Index - 1)
            if DllCall("CreateDirectoryW", "Str", path, "Ptr", 0, "Int")
                return path
            if A_LastError != 183 && A_LastError != 80
                return ""
        }
    }

    MoveDirectItem(source, destination)
    {
        if DirExist(source)
        {
            reserved := this.CreateNumberedFolder(destination)
            if !reserved
                return source
            moved := this.MoveItem(source, reserved, true, A_LineNumber, true)
            if moved = source
                try DirDelete(reserved)
            return moved
        }
        loop
        {
            target := this.PathDupl(destination)
            try
            {
                FileMove(source, target, 0)
                return target
            }
            catch
                if !FileExist(target)
                    return source
        }
    }

    MoveItem(souce, dest, isdir, lineNum, reservedDirectory := false)
    {
        try
        {
            oPath := reservedDirectory ? dest : this.PathDupl(dest, isdir)
            if isdir
            {
                code := RunWait('robocopy "' souce '" "' oPath '" /E /MOVE /R:1 /W:1 /NFL /NDL /NJH /NJS', , "Hide")
                if code >= 8
                    return souce
            }
            else
                FileMove(souce, oPath, 1)
            this.Loging(souce " <--> " oPath, lineNum, 2)
            return oPath
        } catch
            return souce
    }

    AUO(name, ext)
    {
        path := this.PathDupl(A_WorkingDir "\" name ext, 0)
        return ext ? SubStr(path, 1, StrLen(path) - StrLen(ext)) : path
    }

    PathDupl(path, isdir := 0)
    {
        if FileExist(path)	;目标文件重复
        {
            SplitPath(path, , &dir, &ext, &nameNoExt)

            if isdir && ext	;文件夹包含.被识别为文件  示例 " D:\1.2"
                nameNoExt := RegExReplace(path, ".*\\")

            ext := (isdir || !ext) ? "" : "." ext	;目标为文件夹 或 目标为文件但无 ext 时 ext 为空
            while FileExist(path)
                path := dir '\' nameNoExt '_' A_Index ext
        }

        return path
    }

    IsArchive(ext)
    {
        ext := StrLower(ext)

        if !ext
            return true

        for k, v in this.renameExtMap
            if (StrLower(k) = ext) && this.IsArchiveExt(v)
                return true

        if this.ext.Has("zip")
            return true

        for i, n in this.ext
            if InStr(n, ext)
                return true

        for i in this.extExp
            if ext ~= "i)" i
                return true

        return false
    }

    IsArchiveExt(ext)
    {
        ext := StrLower(ext)
        if this.ext.Has(ext)
            return true
        ;rar/zip/7z 等是 7-Zip 的标准格式；tgz/tbz2/jar 等历史格式和 zst/br/lz4
        ;等 7-Zip ZS 格式不能只靠 ini 里的 [ext] 规则，否则旧配置关闭内容识别后
        ;会把它们当普通文件。
        for k in BuiltinArchiveExtensions()
            if ext = k
                return true
        return false
    }

    IsArchiveFile(path) => ArchiveDetect.IsArchiveFile(path)

    IsMp4File(path)
    {
        try
        {
            f := FileOpen(path, "r")
            if !f
                return false
            f.Seek(4)
            return f.Read(4) = "ftyp"
        }
        catch
            return false
        finally
        {
            try f.Close()
        }
    }

    FileCount(dir)
    {
        n := 0
        loop files dir "\*.*", "RF"
            n++
        return n
    }

    DirSize(dir)
    {
        total := 0
        loop files dir "\*.*", "RDF"
            total += A_LoopFileSize
        return total
    }

    CreateHardLink(link, target)
    {
        try
            return DllCall("CreateHardLinkW", "Str", link, "Str", target, "Ptr", 0)
        catch
            return false
    }

    FindWinRAR()
    {
        this.winrarExe := ""
        this.unrarExe := ""
        if !this.winrarFallback
            return

        dirs := []
        if this.winrarDir
            dirs.Push(this.winrarDir)
        dirs.Push(A_ScriptDir "\WinRAR")

        for key in ["HKLM\SOFTWARE\WinRAR", "HKLM\SOFTWARE\WOW6432Node\WinRAR", "HKCU\SOFTWARE\WinRAR"]
        {
            exe := ""
            try exe := RegRead(key, "exe64")
            if !exe
                try exe := RegRead(key, "exe32")
            if exe
                dirs.Push(exe)
        }

        for base in [EnvGet("ProgramFiles"), EnvGet("ProgramFiles(x86)")]
            if base
                dirs.Push(base "\WinRAR")

        for p in dirs
        {
            if DirExist(p)
            {
                if FileExist(p "\WinRAR.exe")
                    this.winrarExe := p "\WinRAR.exe"
                if FileExist(p "\UnRAR.exe")
                    this.unrarExe := p "\UnRAR.exe"
            } else if FileExist(p)
            {
                SplitPath(p, &fileName, &d)
                if fileName = "UnRAR.exe"
                {
                    this.unrarExe := p
                    if FileExist(d "\WinRAR.exe")
                        this.winrarExe := d "\WinRAR.exe"
                } else if fileName = "WinRAR.exe"
                {
                    this.winrarExe := p
                    if FileExist(d "\UnRAR.exe")
                        this.unrarExe := d "\UnRAR.exe"
                }
            }
            if this.winrarExe || this.unrarExe
                break
        }
    }

    MojibakeExePath()
    {
        v := RelativePath(ini.mojibakeExe)
        ; 旧版 ini 可能把中文名存成了 ?，这种情况回退到默认路径
        if InStr(v, "?", , SubStr(v, 1, 4) = "\\?\" ? 5 : 1)
            v := RelativePath(ini.map.mojibakeExe[1])
        if DirExist(v)
            v := RTrim(v, "\") "\日文乱码处理软件.exe"
        return v
    }

