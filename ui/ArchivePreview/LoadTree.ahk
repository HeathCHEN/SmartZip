    Load(password := "")
    {
        this.path := this.zip.arr[this.selected]
        this.ApplyPreviewSettings()
        this.previewFlowState := "loading"
        this.previewFlowNode := ""
        this.previewFlowNote := "正在读取目录"
        try this.WritePreviewFlow()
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
        this.probeEmbeddedTimeoutSkipped := 0
        this.probeEmbeddedExtractFailed := 0
        this.probeEmbeddedAuthFailed := 0
        this.lastMaterializeKind := ""
        this.lastMaterializeDetail := ""
        this.lastExtractKind := ""
        this.lastExtractDetail := ""
        this.fileHash := ""
        this.lastResult := ""
        this.actualResultLocked := false
        this.actualResultNotice := ""
        this.polyglot := false
        this.polyglotParsed := false
        if ini.previewCache
        {
            this.TrySend("status", LocTr("正在校验文件指纹…"))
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
            this.EmbeddedStatus("disabled", LocTr(this.EmbeddedDisabledText()))
        else
            this.EmbeddedStatus("pending", LocTr("准备检查内藏压缩包…"))
        this.TrySend("status", LocTr("正在读取压缩包目录…"))
        try
        {
            if DirExist(this.path)
                throw Error(LocTr("请选择要预览的压缩包。"))
            if ini.partSkip && !this.zip.IsPart(this.path)
                throw Error(LocTr("这是后续分卷。请从第一卷打开预览。"))

            listing := this.LoadListing(password, "", true)
            if !listing.readable && !listing.locked
            {
                ;MP4+ZIP 等复合文件：7-Zip 读不了前置数据后的 ZIP，直接读尾部目录
                poly := this.zip.IsArchiveFile(this.path) ? this.ReadZipTailListing(this.path) : ""
                if poly
                {
                    listing := poly
                    this.polyglotParsed := true
                    this.polyglot := !ZipProbe.HasArchiveHead(this.path)
                }
            }
            if listing.locked
            {
                this.encrypted := true
                this.passwordHeaderLocked := true
                this.summary := LocTr("已加密 · 目录需要密码")
                this.detail := LocTr(password != "" ? "密码未能打开目录，请检查密码后重试。" : "将自动尝试密码库，命中后查看文件数、大小和结构。")
                this.hint := LocTr("此处输入的密码仅用于预览。")
                this.canUnlock := password != ""
                this.canExtract := true
                if password != ""
                    this.ShowPasswordEntry(LocTr("密码未能打开目录，请重新输入。"))
                return
            }
            this.passwordHeaderLocked := false
            if !listing.readable
                throw Error(LocTr(listing.incomplete ? "压缩包不完整，请检查文件是否已下载完整、分卷是否齐全。"
                    : "无法读取压缩包目录。文件可能已损坏，或格式不受支持。"))

            this.encrypted := listing.encrypted || password != ""
            if this.password != "" && this.passwordSource != ""
                this.SetFoundPassword(this.password, this.passwordSource = "library" ? "library" : "user", "outer")
            this.source := listing.root
            this.AttachArchiveContext(this.source.items, this.path)
            size := listing.root.unknown && !listing.root.bytes ? LocTr("未知")
                : (listing.root.unknown ? LocTr("至少 ") : "") this.zip.SizeText(listing.root.bytes)
            this.summary := LocTrFormat("{1} 个文件    ·    解压后 {2}    ·    {3}", listing.root.files, size,
                LocTr(listing.encrypted || password != "" ? "已加密" : listing.incomplete ? "加密状态未知" : "未加密"))
            top := listing.root.items.Length
            this.detail := LocTrFormat("包内顶层 {1} 项（{2} 个文件夹、{3} 个文件）", top, listing.root.dirs.Count, top - listing.root.dirs.Count)
            this.canExtract := true
            this.hint := LocTr("预计结构按当前解压设置计算；嵌套包会在后台逐步展开，改名规则已应用。")
            if listing.incomplete
                this.hint := LocTr("压缩包可能不完整。以上统计和目录来自已读取的条目。")
            else
            {
                this.TrySend("status", LocTr("正在应用解压规则…"))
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
                            this.hint := LocTr("目录为预计结果。嵌套包、改名和同名冲突以实际结果为准。")
                        this.AppendRenameHint()
                    }
                }
                else
                    this.hint := LocTr("无法预览应用排除规则后的目录。可切换到「包内目录」。")
            }
            if this.polyglot
                this.hint := LocTr("这是复合压缩包：前置数据后附带的 ZIP，已直接读取尾部目录。") . (this.hint ? " " this.hint : "")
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
                this.hint := LocTrFormat("无法计算预计解压结构：{1}", err.Message)
                if this.viewMode != 3
                    this.viewMode := 2
                this.canView := true
                this.ShowTree()
            }
            else
            {
                this.summary := LocTr("无法预览")
                this.hint := err.Message
            }
        }
        finally
        {
            ; 命中密码后，状态区写明密码来源，方便主人确认这次是谁提供的密码。
            if this.password != "" && this.passwordSource != "" && this.canView
            {
                note := LocTr(this.passwordSource = "library" ? "密码来自密码库" : "密码由你输入")
                if !InStr(this.hint, note)
                    this.hint := note (LocIsEnglish() ? ". " : "。") (this.hint ? this.hint : "")
            }
            ; 已经不需要密码（没加密或已有密码）时收起状态区的密码入口。
            if !this.encrypted || this.password != ""
                this.TrySend("password", "0", "0", "0", "")
            if this.actualResultNotice != "" && !InStr(this.hint, this.actualResultNotice)
                this.hint := this.actualResultNotice (this.hint ? " " : "") this.hint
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
            this.hint := LocTr("目录为预计结果。需读取文件内容的改名、嵌套解压及同名冲突以实际结果为准。")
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
        destination := resultView ? (this.lastResult ? LocTrFormat("上次实际结果 · {1}", this.lastResult.time) : LocTr("上次实际结果"))
            : archiveView ? this.path : model ? this.target : ""
        placeholder := resultView ? (!this.lastResult ? (this.actualResultLocked && this.actualResultNotice != ""
                ? this.actualResultNotice : LocTr("暂无上次实际解压记录"))
            : model.items.Length ? (this.lastResult.truncated ? LocTr("上次实际结果（条目过多，仅显示部分）") : "") : LocTr("上次实际结果为空"))
            : !model ? LocTr("无法预览此结构") : model.items.Length ? "" : archiveView ?
            LocTr("压缩包中没有条目") : LocTr("按当前设置预计没有解压产物")
        if resultView
        {
            summary := LocTr("上次实际结果")
            detail := ""
            hint := LocTr("暂无上次实际解压记录。")
            if !this.lastResult && this.actualResultNotice != ""
                hint := this.actualResultNotice
            if this.lastResult
            {
                summary := LocTrFormat("{1} 个文件    ·    {2}", this.lastResult.root.files, this.zip.SizeText(this.lastResult.root.bytes))
                detail := LocTrFormat("任务时间 {1}", this.lastResult.time)
                if this.lastResult.task != ""
                    detail .= (LocIsEnglish() ? "    ·    Task " : "    ·    任务 ") this.lastResult.task
                if this.lastResult.truncated
                    detail .= (LocIsEnglish() ? "    ·    Too many entries; showing only part" : "    ·    条目过多，仅显示部分")
                hint := LocTr("这是上次实际解压产物；规则变化或产物被移动时仅供参考。")
                if this.lastResult.stale
                    hint := LocTr("这是上次实际解压产物，但当前改名/排除规则已变化，仅供参考。")
            }
            this.connection.Send("state", summary, detail, hint, 3, true, false, this.canExtract)
        }
        else
        {
            if this.actualResultNotice != "" && !InStr(this.hint, this.actualResultNotice)
                this.hint := this.actualResultNotice (this.hint ? " " : "") this.hint
            ; 没有可用的「上次实际结果」时，明确说明当前是实时计算/实时读取的视图，避免被误当成上次解压结果。
            if !this.lastResult
            {
                liveNote := this.viewMode = 2 ? LocTr("当前为实时读取的包内目录，不是上次实际解压结果。")
                    : this.viewMode = 1 ? LocTr("当前为按当前设置实时计算的预计解压结构，不是上次实际解压结果。") : ""
                if liveNote != "" && !InStr(this.hint, liveNote)
                    this.hint .= (this.hint ? " " : "") liveNote
            }
            this.connection.Send("state", this.summary, this.detail, this.hint, this.viewMode, this.canView, this.canUnlock, this.canExtract)
        }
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
            nestedArchive := expandable && node.HasOwnProp("nestedArchive") && node.nestedArchive
            isArchive := !node.folder && this.viewMode != 3 && this.IsArchiveNode(node)
            type := expandable ? (nestedArchive ? "nested" : "folder") : isArchive ? "archive" : "leaf"
            entryPath := this.viewMode = 3 ? "" : node.HasOwnProp("path") ? node.path : ""
            archivePath := this.viewMode = 3 ? "" : node.HasOwnProp("archivePath") ? node.archivePath : ""
            size := node.HasOwnProp("bytes") ? node.bytes : 0
            time := node.HasOwnProp("time") ? node.time : ""
            nestedPassword := nestedArchive && node.HasOwnProp("nestedPassword") ? node.nestedPassword : ""
            fields.Push(id, type, node.folder && !nestedArchive ? node.name "\" : node.name, entryPath, archivePath, size, time, nestedPassword)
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
            ;条目字段固定为 8 项（id、类型、显示名、条目路径、所在压缩包、大小、时间、嵌套密码），分页条也要补齐。
            fields.Push(id, "more", LocTrFormat("双击显示更多（剩余 {1} 项）", items.Length - start - count + 1), "", "", "", "", "")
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
                    throw Error(LocTr("预览已关闭。"))
                }
                if IsObject(cancel) && cancel.Call()
                {
                    DllCall("TerminateProcess", "Ptr", this.process, "UInt", 1)
                    throw Error(LocTr("预览已取消。"))
                }
                if A_TickCount > deadline
                {
                    DllCall("TerminateProcess", "Ptr", this.process, "UInt", 1)
                    throw Error(LocTr("读取压缩包目录超时。文件可能不是压缩包，或体积过大。"))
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

    NewFolder(name) => { name: name, folder: true, items: [], dirs: Map(), files: 0, bytes: 0, unknown: false, time: "" }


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
