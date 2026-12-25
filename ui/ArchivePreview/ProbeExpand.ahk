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
            resolved := this.ReadListingWithAuto(alias, node, ObjBindMethod(this, "ProbeCancelled"), false, "内层压缩包", true)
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
            if inner.items.Length = 1
                expanded := inner.items[1]
            else
                expanded := { name: this.zip.ArchiveOutputFolderName(node.name, "smart"), folder: true, items: inner.items }
            this.AttachArchiveContext([expanded], innerArchive)
            if expanded.folder
            {
                if force || this.nestingMuilt
                    this.ExpandFolderTop(expanded.items, depth + 1, force)
            }
            else if force || this.nesting
            {
                deeper := this.ExpandFileNode(expanded, depth + 1, force)
                if deeper
                    expanded := deeper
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
