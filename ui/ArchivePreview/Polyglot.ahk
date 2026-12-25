    ReadZipTailListing(path, excludes := "")
    {
        parsed := ZipProbe.ParseZipTail(path)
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

    PolyglotListing(excludes)
    {
        if !this.polyglotParsed
            return ""
        return this.ReadZipTailListing(this.path, excludes)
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

    IsZipTailExcluded(name, excludes)
    {
        pos := 1
        ; 规则可能由 QuoteArg 包成 "-x!*my file*"，按引号整体解析，不能再按空白截断。
        while RegExMatch(excludes, 'i)(?:"-x!([^"]*)"|-x!(\S+))', &m, pos)
        {
            pos := m.Pos + StrLen(m[0])
            pattern := m[1] != "" ? m[1] : m[2]
            if pattern != "" && ZipProbe.WildcardMatch(name, pattern)
                return true
        }
        return false
    }
