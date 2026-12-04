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
    }

    Show()
    {
        g := this.gui := Gui("+Resize +MinSize590x465", "SmartZip - 解压前预览")
        g.BackColor := "F5F7FA"
        g.SetFont("s17 w600 c202938", "Microsoft YaHei UI")
        g.AddText("x20 y16 w400 h30", "解压前预览")
        g.SetFont("s10 norm c202938", "Microsoft YaHei UI")
        choices := []
        for path in this.zip.arr
        {
            SplitPath(path, &name, &parent)
            choices.Push(name "    ·    " parent)
        }
        this.archive := g.AddDropDownList("x20 y57 w640 Choose1", choices)
        this.summary := g.AddText("x20 y96 w640 h24")
        g.SetFont("s9 c4A5668", "Microsoft YaHei UI")
        this.topLevel := g.AddText("x20 y124 w640 h22")
        g.SetFont("s10 c202938", "Microsoft YaHei UI")
        this.view := g.AddDropDownList("x20 y156 w162 Choose1", ["预计解压结构", "包内目录"])
        this.destination := g.AddEdit("x194 y156 w466 h26 ReadOnly -Tabstop -E0x200 BackgroundF5F7FA")
        this.tree := g.AddTreeView("x20 y192 w640 h275 +Lines +Buttons +Border")
        g.SetFont("s9 c4A5668", "Microsoft YaHei UI")
        this.hint := g.AddText("x20 y477 w640 h40")
        g.SetFont("s10 c202938", "Microsoft YaHei UI")
        this.unlock := g.AddButton("x20 y526 w120 h32", "输入密码预览")
        this.extractButton := g.AddButton("x452 y526 w100 h32", "智能解压")
        this.closeButton := g.AddButton("x560 y526 w100 h32", "关闭")

        this.archive.OnEvent("Change", (*) => this.Load())
        this.view.OnEvent("Change", (*) => this.ShowTree())
        this.tree.OnEvent("ItemExpand", ObjBindMethod(this, "ExpandFolder"))
        this.tree.OnEvent("DoubleClick", ObjBindMethod(this, "ShowMore"))
        this.unlock.OnEvent("Click", (*) => this.AskPassword())
        this.extractButton.OnEvent("Click", (*) => this.Extract())
        this.closeButton.OnEvent("Click", (*) => this.Close())
        g.OnEvent("Close", (*) => this.Close())
        g.OnEvent("Escape", (*) => this.Close())
        g.OnEvent("Size", ObjBindMethod(this, "Resize"))
        g.Show("w680 h578")
        SetTimer(() => this.Load(), -1)
    }

    Resize(gui, state, width, height)
    {
        if state = -1
            return
        for control in [this.archive, this.summary, this.topLevel, this.hint]
            control.Move(, , width - 40)
        this.destination.Move(, , width - 214)
        this.tree.Move(, , width - 40, height - 303)
        this.hint.Move(, height - 101)
        this.unlock.Move(, height - 52)
        this.extractButton.Move(width - 228, height - 52)
        this.closeButton.Move(width - 120, height - 52)
    }

    Load(password := "")
    {
        this.path := this.zip.arr[this.archive.Value]
        this.archive.Enabled := this.view.Enabled := this.extractButton.Enabled := false
        this.unlock.Visible := false
        this.summary.Text := "正在读取压缩包目录…"
        this.topLevel.Text := this.hint.Text := this.destination.Value := ""
        this.source := this.output := ""
        this.tree.Delete()
        try
        {
            if DirExist(this.path)
                throw Error("请选择要预览的压缩包。")
            if ini.partSkip && !this.zip.IsPart(this.path)
                throw Error("这是后续分卷。请从第一卷打开预览。")

            listing := this.ReadListing(this.path, password)
            if listing.locked
            {
                this.summary.Text := "已加密 · 目录需要密码"
                this.topLevel.Text := password != "" ? "密码未能打开目录，请检查密码后重试。" : "输入密码后可查看文件数、大小和结构。"
                this.hint.Text := "此处输入的密码仅用于预览。"
                this.unlock.Visible := this.extractButton.Enabled := true
                return
            }
            if !listing.readable
                throw Error(listing.incomplete ? "压缩包不完整，请检查文件是否已下载完整、分卷是否齐全。"
                    : "无法读取压缩包目录。文件可能已损坏，或格式不受支持。")

            this.source := listing.root
            size := listing.root.unknown && !listing.root.bytes ? "未知"
                : (listing.root.unknown ? "至少 " : "") this.zip.SizeText(listing.root.bytes)
            this.summary.Text := listing.root.files " 个文件    ·    解压后 " size
                . "    ·    " (listing.encrypted || password != "" ? "已加密" : listing.incomplete ? "加密状态未知" : "未加密")
            top := listing.root.items.Length
            this.topLevel.Text := "包内顶层 " top " 项（" listing.root.dirs.Count " 个文件夹、" (top - listing.root.dirs.Count) " 个文件）"
            this.extractButton.Enabled := true
            this.hint.Text := "预计结构按当前解压设置计算。嵌套包的内部目录需在实际解压时读取。"
            if listing.incomplete
                this.hint.Text := "压缩包可能不完整。以上统计和目录来自已读取的条目。"
            else
            {
                filtered := this.excludeArgs ? this.ReadListing(this.path, password, this.excludeArgs) : listing
                if filtered.readable && !filtered.incomplete
                    this.PlanOutput(filtered.root)
                else
                    this.hint.Text := "无法预览应用排除规则后的目录。可切换到「包内目录」。"
            }
            if !this.output
                this.view.Choose(2)
            this.ShowTree()
            this.view.Enabled := true
        }
        catch as err
        {
            if this.source
            {
                this.hint.Text := "无法计算预计解压结构。可查看已读取的包内目录。"
                this.view.Choose(2)
                this.view.Enabled := true
                this.ShowTree()
            }
            else
            {
                this.summary.Text := "无法预览"
                this.hint.Text := err.Message
            }
        }
        finally
            this.archive.Enabled := true
    }

    AskPassword()
    {
        this.gui.Opt("+OwnDialogs")
        answer := InputBox("请输入压缩包密码以查看目录。", "SmartZip - 输入密码", "Password w395 h135")
        if answer.Result = "OK" && answer.Value != ""
            this.Load(answer.Value)
    }

    Extract()
    {
        try this.zip.StartTask({ action: "x", options: [], sources: [this.path], codePage: this.zip.commandOptions.values.Get("code-page", "") })
        catch as err
        {
            MsgBox("无法启动智能解压。`n" err.Message, "SmartZip", "IconX")
            return
        }
        this.Close()
    }

    Close()
    {
        if this.process
            DllCall("TerminateProcess", "Ptr", this.process, "UInt", 1)
        ExitApp()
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
            this.hint.Text := "目录为预计结果。需读取文件内容的改名、嵌套解压及同名冲突以实际结果为准。"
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
                node := { name: name, folder: false }
                result.files++
                result.onlyFile := node
            }
            result.items.Push(node)
        }
        return result
    }

    ShowTree()
    {
        this.tree.Delete()
        this.pending := Map()
        this.more := Map()
        archiveView := this.view.Value = 2
        model := archiveView ? this.source : this.output
        this.destination.Value := archiveView ? this.path : model ? this.target : ""
        if !model || !model.items.Length
        {
            this.tree.Add(!model ? "无法预览此结构" : archiveView ? "压缩包中没有条目" : "按当前设置预计没有解压产物")
            return
        }
        this.RenderPage(model.items, 0, 1)
        if model.items.Length = 1
        {
            item := this.tree.GetNext()
            if this.pending.Has(item)
            {
                this.ExpandFolder(this.tree, item, true)
                this.tree.Modify(item, "Expand")
            }
        }
    }

    RenderPage(items, parent, start)
    {
        count := Min(this.pageSize, items.Length - start + 1)
        this.tree.Opt("-Redraw")
        try
        {
            loop count
            {
                node := items[start + A_Index - 1]
                id := this.tree.Add(node.folder ? node.name "\" : node.name, parent)
                if node.folder && node.items.Length
                    this.pending[id] := [node.items, this.tree.Add("", id)]
            }
            if start + count <= items.Length
            {
                more := this.tree.Add("双击显示更多（剩余 " (items.Length - start - count + 1) " 项）", parent)
                this.more[more] := [items, parent, start + count]
            }
        }
        finally
            this.tree.Opt("+Redraw")
    }

    ExpandFolder(tree, item, expanded)
    {
        if expanded && this.pending.Has(item)
        {
            data := this.pending.Delete(item)
            this.RenderPage(data[1], item, 1)
            tree.Delete(data[2])
        }
    }

    ShowMore(tree, item)
    {
        if this.more.Has(item)
        {
            data := this.more.Delete(item)
            this.RenderPage(data*)
            next := tree.GetNext(item)
            tree.Delete(item)
            if next
                tree.Modify(next, "Select Vis")
        }
    }

    ReadListing(path, password, excludes := "")
    {
        ; 7-Zip treats a missing -p value as an interactive request for a password.
        if password = ""
            password := "SmartZipPreview-" Random(0, 0x7FFFFFFF) "-" Random(0, 0x7FFFFFFF)
        cmd := this.QuoteArg(this.zip.7z) " l -slt -sccUTF-8 -bsp0 " this.QuoteArg("-p" password)
            . this.zip.codePage excludes " --" this.zip.TaskPaths([path])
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
            while (wait := DllCall("WaitForSingleObject", "Ptr", this.process, "UInt", 0, "UInt")) = 258
                Sleep(35)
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
        listing := { root: this.NewFolder(""), encrypted: false, locked: false, incomplete: false, readable: false }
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
                entry := { path: SubStr(line, 8), folder: false, size: -1, encrypted: false, anti: false }
            }
            else if entry
            {
                if line = ""
                    this.AddEntry(listing, entry), entry := ""
                else if line = "Folder = +" || line ~= "^Attributes = (?:D|.* d[-rwx])" || SubStr(line, 1, 8) = "Mode = d"
                    entry.folder := true
                else if RegExMatch(line, "^Size = (\d+)$", &size)
                    entry.size := Integer(size[1])
                else if line = "Encrypted = +"
                    entry.encrypted := true
                else if line = "Anti = +"
                    entry.anti := true
            }
            if code && (line ~= "i)Unexpected end|Missing volume")
                listing.incomplete := true
            if Mod(A_Index, 2000) = 0
                Sleep(-1)
        }
        if entry
            this.AddEntry(listing, entry)
        listing.incomplete := listing.incomplete || (listing.readable && code != 0)
        return listing
    }

    NewFolder(name) => { name: name, folder: true, items: [], dirs: Map(), files: 0, bytes: 0, unknown: false }

    AddEntry(listing, entry)
    {
        if entry.anti
            return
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
                    folder.items.Push({ name: part, folder: false })
                    break
                }
            }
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
