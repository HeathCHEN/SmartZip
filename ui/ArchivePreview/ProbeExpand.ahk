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
            inner := this.ExtractNestedArchive(srcArchive, node.path, this.ProbeExtractTimeout(node, srcArchive), ObjBindMethod(this, "ProbeCancelled"),
                ObjBindMethod(this, "ProbeBytes"))
            if this.ProbeCancelled()
            {
                this.directFail := "cancel"
                return ""
            }
            this.SetProbePhase("正在读取内层目录", node)
            resolved := this.ReadListingWithAuto(inner, node, ObjBindMethod(this, "ProbeCancelled"), false, "内层压缩包", true)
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
                : this.MaterializeProbeEntry(srcArchive, node.path, this.ProbeExtractTimeout(node, srcArchive), this.ProbeExtractBudgetBytes(node), node)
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
                        failKind := this.lastMaterializeKind != "" ? this.lastMaterializeKind : "extract"
                        if failKind = "timeout"
                        {
                            this.probeEmbeddedTimeoutSkipped++
                            this.NoteEmbeddedSkip("timeout", node)
                        }
                        else if failKind = "auth"
                        {
                            this.probeEmbeddedAuthFailed++
                            this.NoteEmbeddedSkip("auth", node)
                        }
                        else if failKind = "unreadable"
                        {
                            this.probeEmbeddedUnreadable++
                            this.NoteEmbeddedSkip("unreadable", node)
                        }
                        else
                        {
                            this.probeEmbeddedExtractFailed++
                            this.NoteEmbeddedSkip("extract", node)
                        }
                    }
                }
                return ""
            }
            ext := StrLower(RegExMatch(node.path, "\.([^./\\]+)$", &em) ? em[1] : "")
            ; 可执行文件只在确认是 PE + 尾部归档的自解压包时才继续扫描，普通程序直接视为已检查未发现。
            if EmbeddedProbeSfxExt(ext) && !ArchiveDetect.SfxCandidate(materialized)
            {
                this.probeEmbeddedChecked++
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
                    this.NoteEmbeddedSkip("unreadable", node, probe.HasOwnProp("error") ? probe.error : "")
                }
                return ""
            }
            ; 命中数按实际探测结果统计，包含随后因密码/结构无法展开的包。
            this.probeEmbeddedFound++
            endKnown := !probe.HasOwnProp("endKnown") || probe.endKnown
            offset := probe.HasOwnProp("offset") ? probe.offset : 0
            endPos := probe.HasOwnProp("end") ? probe.end : 0
            size := FileGetSize(materialized)
            ; 偏移 0 的整个文件本身就是嵌套压缩包：即使加密头无法确认结束位置，
            ; 也可以用整文件别名 + 密码候选尝试解开，不再直接跳过。
            wholeAtZero := offset = 0
            if !endKnown && !wholeAtZero
            {
                this.NotePassword("内藏压缩包使用了加密头，预览无法确认结束位置。")
                this.NoteEmbeddedSkip("locked", node, "内藏包使用了加密头")
                return ""
            }
            scanPath := materialized
            if offset > 0 || (endKnown && endPos > 0 && endPos < size)
            {
                if !this.ProbeDiskBudget(endPos - offset + 268435456, node, "复制内藏切片")
                    return ""
                dir := this.NewProbeTempDir("embedded")
                scanPath := RTrim(dir, "\") "\slice." probe.ext
                this.SetProbePhase("正在复制内藏切片", node)
                if !EmbeddedArchive.Slice(materialized, offset, endPos, scanPath, cancel, progress)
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
            resolved := this.ReadListingWithAuto(scanPath, node, cancel, false, "内藏压缩包", true)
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
            ; 保留被展开的嵌套压缩包名称作为树容器，让预览树能看出条目是由哪个压缩包解出的。
            expanded := { name: node.name, folder: true, items: inner.items, nestedArchive: true }
            if pw != ""
                expanded.nestedPassword := pw
            this.AttachArchiveContext([expanded], archivePath)
            return expanded
        }
        catch
        {
            return ""
        }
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
            resolved := this.ReadListingWithAuto(sourceArchive, node, 0, true, "外层压缩包", true)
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
        timeout := Max(force ? 120 : 15, this.ProbeExtractTimeout(node, sourceArchive))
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
            resolved := this.ReadListingWithAuto(innerArchive, node, 0, true, "内层压缩包", true)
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
            expanded := { name: node.name, folder: true, items: inner.items, nestedArchive: true }
            if innerPw != ""
                expanded.nestedPassword := innerPw
            this.AttachArchiveContext([expanded], innerArchive)
            if force || this.nestingMuilt || this.nesting
            {
                this.ExpandFolderTop(expanded.items, depth + 1, force)
                for child in expanded.items
                    if child.folder && (force || this.nestingMuilt)
                        this.ExpandFolderTop(child.items, depth + 1, force)
            }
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
        ; 后缀已覆盖的压缩包走 archive 分支，不再重复当内藏候选解出/扫描。
        if this.IsArchiveNode(node)
            return false
        if node.HasOwnProp("bytes") && node.bytes > 0 && node.bytes < 256
            return false
        ext := StrLower(RegExMatch(node.path, "\.([^./\\]+)$", &m) ? m[1] : "")
        return EmbeddedProbeCarrierExt(ext)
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


    ProbeExtractTimeout(node, archivePath := "")
    {
        size := node.HasOwnProp("bytes") ? node.bytes : 0
        seconds := size <= 0 ? 15 : Max(15, Min(900, Ceil(size / (64 * 1048576))))
        ; 固实/加密包解单条目可能要先把前面的块解完；按源包体积放宽超时上限，
        ; 避免大固实包里的普通候选被误判为「无法读取」。
        if archivePath != "" && FileExist(archivePath)
        {
            try archiveSize := FileGetSize(archivePath)
            catch
                archiveSize := 0
            if archiveSize > 0
                seconds := Max(seconds, Min(900, Ceil(archiveSize / (16 * 1048576))))
        }
        ; 测试用：用毫秒覆盖单次解出超时，验证超时原因文案。
        overrideMs := EnvGet("SMARTZIP_PREVIEW_PROBE_TIMEOUT_MS")
        if (overrideMs != "")
            seconds := Max(0, Integer(overrideMs)) / 1000.0
        return seconds
    }


    ExtractNestedArchive(archivePath, entryPath, timeout := 15, cancel := 0, progress := 0)
    {
        this.lastExtractKind := ""
        this.lastExtractDetail := ""
        entryName := RegExReplace(entryPath, "^.*[\\/]", "")
        tempDir := A_Temp "\SmartZip-nested-" DllCall("GetCurrentProcessId", "UInt") "-" A_TickCount "-" this.nestedCount
        this.EnsureDir(tempDir, "嵌套预览临时文件夹")
        this.previewTempDirs.Push(tempDir)
        meta := this.PolyglotEntry(archivePath, entryPath)
        if meta
            return this.ExtractPolyglotEntry(archivePath, entryPath, tempDir, meta, cancel, progress)
        cmd := this.QuoteArg(this.zip.7z) " e -y -aoa -spd -sccUTF-8 -o" this.QuoteArg(tempDir)
        if this.zip.codePage
            cmd .= this.zip.codePage
        pw := this.ArchivePassword(archivePath)
        if pw != ""
            cmd .= " -p" this.QuoteArg(pw)
        cmd .= " -- " this.QuoteArg(archivePath) " " this.QuoteArg(entryPath)
        result := this.Run7zCaptureTimeout(cmd, timeout, cancel, progress)
        if result.cancelled
        {
            this.lastExtractKind := "cancelled"
            throw Error("预览已取消。")
        }
        if result.timedOut
        {
            this.lastExtractKind := "timeout"
            this.lastExtractDetail := ""
            throw Error("7-Zip 操作超时（" timeout " 秒），可能是文件过大、固实包需要先解出前序数据或需要密码。")
        }
        nested := RTrim(tempDir, "\") "\" entryName
        if result.exitCode != 0 || !FileExist(nested)
        {
            verdict := EmbeddedProbeClassifyExtract(result.exitCode, result.output, false, false)
            if verdict.kind != ""
            {
                this.lastExtractKind := verdict.kind
                this.lastExtractDetail := verdict.detail
            }
            else
            {
                this.lastExtractKind := "extract"
                this.lastExtractDetail := "未能解出条目"
            }
            if result.exitCode != 0
                throw Error("未能解出嵌套压缩包（7-Zip 退出码 " result.exitCode "）。")
            throw Error("未能解出嵌套压缩包（可能不是压缩包或文件过大）。")
        }
        return nested
    }
