class ArchivePreview
{
    process := 0
    pageSize := 250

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
    }

    Show()
    {
        this.connection := SmartZipWindowConnection(SmartZipWindowConnection.ExecutablePath(), "preview")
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
            this.Load()
            loop
            {
                state := this.connection.Receive(&args)
                if state = -1
                    return
                if state = 0
                {
                    Sleep(25)
                    continue
                }
                switch args[1]
                {
                    case "select":
                        this.selected := Integer(args[2])
                        this.Load()
                    case "view":
                        this.viewMode := Integer(args[2])
                        this.ShowTree()
                    case "unlock": this.Load(args[2])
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
                            return
                    case "expand-node":
                        if this.nodeRefs.Has(args[2])
                        {
                            ref := this.nodeRefs[args[2]]
                            expanded := this.ExpandFileNode(ref.node, 1, true)
                            if expanded
                            {
                                ref.items[ref.index] := expanded
                                this.TrySend("status", "已展开内层压缩包。")
                                this.ShowTree()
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
            }
        }
        finally
        {
            this.connection.Stop()
            for dir in this.openTempDirs
                try DirDelete(dir, 1)
            for dir in this.previewTempDirs
                try DirDelete(dir, 1)
        }
    }

    Load(password := "")
    {
        this.path := this.zip.arr[this.selected]
        this.password := password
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
                this.summary := "已加密 · 目录需要密码"
                this.detail := password != "" ? "密码未能打开目录，请检查密码后重试。" : "输入密码后可查看文件数、大小和结构。"
                this.hint := "此处输入的密码仅用于预览。"
                this.canUnlock := this.canExtract := true
                return
            }
            if !listing.readable
                throw Error(listing.incomplete ? "压缩包不完整，请检查文件是否已下载完整、分卷是否齐全。"
                    : "无法读取压缩包目录。文件可能已损坏，或格式不受支持。")

            this.encrypted := listing.encrypted || password != ""
            this.source := listing.root
            this.AttachArchiveContext(this.source.items, this.path)
            size := listing.root.unknown && !listing.root.bytes ? "未知"
                : (listing.root.unknown ? "至少 " : "") this.zip.SizeText(listing.root.bytes)
            this.summary := listing.root.files " 个文件    ·    解压后 " size
                . "    ·    " (listing.encrypted || password != "" ? "已加密" : listing.incomplete ? "加密状态未知" : "未加密")
            top := listing.root.items.Length
            this.detail := "包内顶层 " top " 项（" listing.root.dirs.Count " 个文件夹、" (top - listing.root.dirs.Count) " 个文件）"
            this.canExtract := true
            this.hint := "预计结构按当前解压设置计算；已按设置展开嵌套压缩包并应用改名规则。"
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
                        this.ExpandNestedOutput()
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
            if !this.output
                this.viewMode := 2
            this.ShowTree()
            this.canView := true
        }
        catch as err
        {
            if this.source
            {
                this.hint := "无法计算预计解压结构：" err.Message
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
            this.connection.Send("state", this.summary, this.detail, this.hint,
                this.viewMode, this.canView, this.canUnlock, this.canExtract)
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

    ExpandNestedOutput()
    {
        SplitPath(this.path, , , &ext)
        if !this.zip.IsArchiveExt(ext) && FileGetSize(this.path) > 500 * 1024 * 1024
        {
            this.planConditional := true
            this.hint := "文件较大且不是标准压缩包扩展名，未在预览中展开嵌套包。"
            return
        }
        items := this.output.items
        if items.Length != 1
            return
        node := items[1]
        if node.folder
        {
            if this.nestingMuilt
                this.ExpandFolderTop(node.items, 1)
        }
        else if this.nesting
        {
            expanded := this.ExpandFileNode(node, 1)
            if expanded
                items[1] := expanded
        }
    }

    ExpandFolderTop(items, depth := 1)
    {
        i := 1
        while i <= items.Length
        {
            node := items[i]
            if !node.folder && this.IsArchiveNode(node)
            {
                expanded := this.ExpandFileNode(node, depth)
                if expanded
                    items[i] := expanded
            }
            i++
        }
    }

    LibraryPasswords()
    {
        if !this.zip.HasOwnProp("password")
            return []
        try this.zip.EnsureTaskPasswordLibrary()
        catch
            return []
        list := [], seen := Map()
        for value in this.zip.password
        {
            if value = "" || seen.Has(value)
                continue
            seen[value] := true
            list.Push(value)
        }
        return list
    }

    ExpandFileNode(node, depth, force := false)
    {
        if !this.IsArchiveNode(node) || depth > (force ? 8 : 4) || this.nestedCount >= (force ? 60 : 30)
        {
            this.planConditional := true
            return ""
        }
        if node.HasOwnProp("bytes") && node.bytes > 200 * 1024 * 1024
        {
            if !force
            {
                this.planConditional := true
                this.hint := "部分嵌套压缩包较大，请选择后点击「预览内层」。"
                return ""
            }
            if MsgBox("内层压缩包较大（" this.zip.SizeText(node.bytes) "）。预览需要先解出，可能耗时。继续吗？", "SmartZip - 预览内层", "Icon! YN Default2") = "No"
            {
                this.TrySend("status", "已取消预览内层。")
                return ""
            }
        }
        if node.HasOwnProp("encrypted") && node.encrypted && !force
        {
            this.planConditional := true
            this.hint := "内层压缩包已加密，请选择后点击「预览内层」。"
            return ""
        }
        sourceArchive := node.HasOwnProp("archivePath") && node.archivePath ? node.archivePath : this.path
        timeout := force ? 120 : 15
        candidates := []
        if this.password != ""
            candidates.Push(this.password)
        else if force
            candidates := this.LibraryPasswords()
        if !candidates.Length
            candidates.Push("")
        this.TrySend("status", (force ? "正在尝试密码库…" : "正在展开嵌套包：") node.name)
        this.nestedCount++
        success := false, innerArchive := "", listing := ""
        for candidate in candidates
        {
            this.password := candidate
            try
            {
                innerArchive := this.ExtractNestedArchive(sourceArchive, node.path, timeout)
                listing := this.ReadListingFor(innerArchive, candidate)
                if listing.readable && !listing.locked
                {
                    success := true
                    break
                }
            }
            catch
            {
                this.password := ""
            }
        }
        if !success && force
        {
            this.password := ""
            if node.HasOwnProp("encrypted") && node.encrypted
                this.encrypted := true
            if !this.EnsurePassword()
                return ""
            try
            {
                innerArchive := this.ExtractNestedArchive(sourceArchive, node.path, timeout)
                listing := this.ReadListingFor(innerArchive, this.password)
                success := listing.readable && !listing.locked
            }
            catch
            {
                success := false
            }
        }
        if !success
        {
            if node.encrypted
                this.hint := "部分嵌套压缩包需要密码，未能展开。"
            this.planConditional := true
            return ""
        }
        this.TrySend("status", "正在读取内层目录…")
        try
        {
            if listing.encrypted && this.password = ""
                this.encrypted := true
            if listing.locked || !listing.readable
            {
                this.planConditional := true
                return ""
            }
            filtered := this.excludeArgs ? this.ReadListingFor(innerArchive, this.password, this.excludeArgs) : listing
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
                if this.nestingMuilt
                    this.ExpandFolderTop(expanded.items, depth + 1)
            }
            else if this.nesting
            {
                deeper := this.ExpandFileNode(expanded, depth + 1)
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

    Run7zWithTimeout(cmd, seconds)
    {
        pid := 0
        try Run(cmd, , "Hide", &pid)
        catch as err
            throw Error("无法启动 7-Zip：" err.Message)
        if !pid
            throw Error("无法启动 7-Zip。")
        if ProcessWaitClose(pid, seconds) != 0
        {
            try ProcessClose(pid)
            throw Error("7-Zip 操作超时（" seconds " 秒），可能是文件过大、不是压缩包或需要密码。")
        }
    }

    ExtractNestedArchive(archivePath, entryPath, timeout := 15)
    {
        entryName := RegExReplace(entryPath, "^.*[\\/]", "")
        tempDir := A_Temp "\SmartZip-nested-" DllCall("GetCurrentProcessId", "UInt") "-" A_TickCount "-" this.nestedCount
        this.EnsureDir(tempDir, "嵌套预览临时文件夹")
        this.previewTempDirs.Push(tempDir)
        meta := this.PolyglotEntry(archivePath, entryPath)
        if meta
            return this.ExtractPolyglotEntry(archivePath, entryPath, tempDir, meta)
        cmd := this.QuoteArg(this.zip.7z) " e -y -aoa -spd -o" this.QuoteArg(tempDir)
        if this.zip.codePage
            cmd .= this.zip.codePage
        if this.password != ""
            cmd .= " -p" this.QuoteArg(this.password)
        cmd .= " -- " this.QuoteArg(archivePath) " " this.QuoteArg(entryPath)
        this.Run7zWithTimeout(cmd, timeout)
        nested := RTrim(tempDir, "\") "\" entryName
        if !FileExist(nested)
            throw Error("未能解出嵌套压缩包（可能不是压缩包或文件过大）。")
        return nested
    }

    ExtractFile(entryPath, displayName := "", archivePath := "")
    {
        try
        {
            if !this.EnsurePassword()
                return
            destination := this.ActionDestination()
            this.EnsureDir(destination, "目标文件夹")
            stage := A_Temp "\SmartZip-extract-" DllCall("GetCurrentProcessId", "UInt") "-" A_TickCount
            try
            {
                this.EnsureDir(stage, "临时文件夹")
                extracted := this.ExtractEntry(entryPath, stage, archivePath != "" ? archivePath : this.path)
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
            if this.encrypted
                this.password := ""
            this.TrySend("error", "解压此文件失败。`n" err.Message)
        }
    }

    ExtractFiles(args)
    {
        try
        {
            count := Integer(args[2] || 0)
            if count < 1
                return
            if !this.EnsurePassword()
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
                cmd := this.QuoteArg(this.zip.7z) " x -y -aoa -o" this.QuoteArg(destination)
                if this.zip.codePage
                    cmd .= this.zip.codePage
                if this.password != ""
                    cmd .= " -p" this.QuoteArg(this.password)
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
            if this.encrypted
                this.password := ""
            this.TrySend("error", "批量解压失败。`n" err.Message)
        }
    }

    OpenFile(entryPath, displayName := "", archivePath := "")
    {
        try
        {
            if !this.EnsurePassword()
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
            extracted := this.ExtractEntry(entryPath, temp, archivePath != "" ? archivePath : this.path)
            Run('"' extracted '"', temp)
            this.TrySend("status", "已打开：" extracted)
        }
        catch as err
        {
            if this.encrypted
                this.password := ""
            this.TrySend("error", "打开文件失败。`n" err.Message)
        }
    }

    EnsurePassword()
    {
        if !this.encrypted || this.password != ""
            return true
        input := SmartZipWindowConnection.Prompt("password", "prompt", "SmartZip - 输入密码", "此压缩包已加密，请输入密码以解压所选文件。")
        if !input.Has(2) || input[1] != "ok"
        {
            this.TrySend("status", "已取消。")
            return false
        }
        this.password := input[2]
        return true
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
        if this.password != ""
            cmd .= " -p" this.QuoteArg(this.password)
        sourceArchive := archivePath != "" ? archivePath : this.path
        cmd .= " -- " this.QuoteArg(sourceArchive) " " this.QuoteArg(entryPath)
        this.Run7zWithTimeout(cmd, 120)
        extracted := RTrim(outDir, "\") "\" entryName
        if !FileExist(extracted)
            throw Error("未能解出文件（可能不是压缩包、密码错误或文件过大）。")
        return extracted
    }

    IsRiskyExtension(ext) => ext != "" && RegExMatch(StrLower(ext), "i)^(exe|com|bat|cmd|ps1|psm1|vbs|vbe|js|jse|wsf|wsh|msi|msp|scr|lnk|reg|hta|pif|url|scf|cpl|msc|jar|xll|diagcab|application|appref-ms|settingcontent-ms|search-ms|website|contact|library-ms)$")

    TrySend(action, message := "")
    {
        try this.connection.Send(action, message)
    }

    PlanOutput(root)
    {
        SplitPath(this.path, , &destination, , &baseName)
        configured := ini.targetDir
        if configured
        {
            candidate := this.zip.IsTaskPath(configured) ? configured : RTrim(destination, "\") "\" configured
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
            else if items.Length > 1
                items := [this.OutputFolder(prefix baseName, items)]
            else
            {
                item := items[1]
                SplitPath(this.zip.PathDupl(prefix item.name, item.folder), &name)
                item.name := name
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
        if ini.previewCache && hash != "" && listing.readable && !listing.locked && !listing.incomplete
            this.WriteCache(listing, excludes, hash)
        return listing
    }

    PolyglotListing(excludes)
    {
        if !this.polyglotParsed
            return ""
        return this.ReadZipTailListing(this.path, excludes)
    }

    ReadListingFor(path, password, excludes := "", detectCodePage := false)
    {
        listing := this.ReadPreviewListing(path, password, excludes, detectCodePage)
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
        while RegExMatch(excludes, "-x!(\S+)", &m, pos)
        {
            pos := m.Pos + StrLen(m[0])
            if this.WildcardMatch(name, m[1])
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

    ExtractPolyglotEntry(archivePath, entryPath, outDir, meta)
    {
        this.EnsureDir(outDir, "临时文件夹")
        if meta.encrypted || meta.method != 0
            return this.ExtractPolyglotViaWinRAR(archivePath, entryPath, outDir, meta)
        return this.CopyStoredPolyglotEntry(archivePath, entryPath, outDir, meta)
    }

    CopyStoredPolyglotEntry(archivePath, entryPath, outDir, meta)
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
                read := source.RawRead(buf, Min(buf.Size, remaining))
                if read <= 0
                    throw Error("读取复合压缩包失败（文件可能已损坏）。")
                output.RawWrite(buf, read)
                crc := DllCall("ntdll\RtlComputeCrc32", "UInt", crc, "Ptr", buf, "UInt", read, "UInt")
                remaining -= read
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

    ExtractPolyglotViaWinRAR(archivePath, entryPath, outDir, meta)
    {
        if !this.zip.winrarExe
            throw Error("这个复合压缩包需要 WinRAR 才能取出文件；请改用「智能解压」。")
        entryName := RegExReplace(entryPath, "^.*[\\/]", "")
        destination := RTrim(outDir, "\")
        cmd := this.QuoteArg(this.zip.winrarExe) " x -o+ -y -ibck"
        if this.password != ""
            cmd .= " " this.QuoteArg("-p" this.password)
        cmd .= " " this.QuoteArg(archivePath) " " this.QuoteArg(entryName) " " this.QuoteArg(destination)
        pid := 0
        try Run(cmd, , "Hide", &pid)
        catch
            pid := 0
        if !pid
            throw Error("无法启动 WinRAR。")
        try ProcessWaitClose(pid, 600)
        if ProcessExist(pid)
            try ProcessClose(pid)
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

    ReadPreviewListing(path, password, excludes := "", detectCodePage := false)
    {
        listing := this.ReadListing(path, password, excludes)
        if this.zip.codePage || !listing.readable || !this.HasGarbledNames(listing.root)
            return listing
        retry := this.ReadListing(path, password, excludes, " -mcp=65001")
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

    ReadListing(path, password, excludes := "", extra := "")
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
                if !ProcessExist(this.connection.pid)
                {
                    DllCall("TerminateProcess", "Ptr", this.process, "UInt", 1)
                    throw Error("预览已关闭。")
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
        listing := { root: this.NewFolder(""), encrypted: false, locked: false, incomplete: false, readable: false, entries: [] }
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
            }
            else if SubStr(line, 1, 7) = "Path = "
            {
                if entry
                    this.AddEntry(listing, entry)
                entry := { path: SubStr(line, 8), folder: false, size: -1, encrypted: false, anti: false, time: "" }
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
                else if line = "Anti = +"
                    entry.anti := true
            }
            if code && (line ~= "i)Unexpected end|Missing volume")
                listing.incomplete := true
            if Mod(A_Index, 2000) = 0
            {
                if !ProcessExist(this.connection.pid)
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
