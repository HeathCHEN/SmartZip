    TryApplyCachedTree(viewMode := 0)
    {
        if !ini.previewCache || this.fileHash = ""
            return false
        ; 加密/使用过密码的预览不能直接命中缓存跳过密码阶段。
        if this.encrypted || this.password != "" || this.recentPasswords.Length || this.archivePasswords.Count
            return false
        if viewMode = 0
            viewMode := this.viewMode
        if viewMode != 1 && viewMode != 2
            return false
        model := viewMode = 2 ? this.source : this.output
        if !IsObject(model)
            return false
        cache := this.ReadTreeCache(viewMode)
        if !IsObject(cache)
            return false
        model.items := cache.items
        this.cacheTreeUsed := true
        this.cacheTreeView := viewMode
        this.cacheTreeTime := cache.time
        this.cacheTreeState := cache.state
        this.cacheTreeText := cache.text
        when := cache.time != "" ? cache.time : "上次"
        this.EmbeddedStatus(cache.state, LocTrFormat("来自预览缓存（{1}）：{2}", when, cache.text))
        if !InStr(this.hint, LocTr("预览缓存"))
            this.hint .= (this.hint ? " " : "") LocTrFormat("内层结构来自预览缓存（{1}），本次未重新解析。", when)
        return true
    }


    ReadTreeCache(viewMode)
    {
        if !ini.previewCache || this.fileHash = ""
            return ""
        file := PreviewCacheFile(this.path, "tree" viewMode, this.fileHash)
        if !file || !FileExist(file)
            return ""
        try lines := StrSplit(FileRead(file, "UTF-8"), Chr(10), Chr(13))
        catch
            return ""
        if lines.Length < 11 || lines[1] != "t2"
        {
            ; 旧格式 t1 没有记录加密状态，可能含已解锁加密包的明文文件名；丢弃。
            if lines.Length >= 1 && lines[1] = "t1"
                try FileDelete(file)
            return ""
        }
        header := Map()
        dataStart := 0
        i := 1
        while i <= lines.Length
        {
            line := lines[i]
            if line = "nodes"
            {
                dataStart := i + 1
                break
            }
            if RegExMatch(line, "^([A-Za-z][A-Za-z0-9]*)=(.*)$", &m)
                header[m[1]] := m[2]
            i++
        }
        if !dataStart || header.Get("probe", "") != "1"
            return ""
        if header.Get("encrypted", "") = "1"
        {
            try FileDelete(file)
            return ""
        }
        if StrLower(CacheDecode(header.Get("path", ""))) != StrLower(this.path)
            return ""
        if header.Get("hash", "") != this.fileHash
            return ""
        if header.Get("rules", "") != this.zip.PreviewRulesKey()
            return ""
        if Integer(header.Get("embeddedAuto", "-1")) != this.embeddedAuto
            return ""
        if header.Get("partial", "0") = "1"
            return ""
        if Integer(header.Get("view", "0")) != viewMode
            return ""
        ; 探测上限/预算/分页等设置变化必须让旧展开树缓存失效。
        probeSettings := this.TreeCacheProbeSettings()
        for key, value in probeSettings
            if header.Get(key, "") != String(value)
                return ""
        text := CacheDecode(header.Get("text", ""))
        if text = ""
            return ""
        root := { items: [] }
        active := Map(0, root.items)
        prevDepth := -1
        count := 0
        i := dataStart
        while i <= lines.Length
        {
            line := lines[i]
            i++
            if line = ""
                continue
            parts := StrSplit(line, Chr(9))
            if parts.Length < 3
                return ""
            depth := Integer(parts[2])
            if depth < 0 || depth > prevDepth + 1 || !active.Has(depth)
                return ""
            kind := parts[1]
            name := CacheDecode(parts[3])
            if name = ""
                return ""
            if kind = "D" || kind = "N"
            {
                node := { name: name, folder: true, items: [] }
                if kind = "N"
                    node.nestedArchive := true
                parent := active[depth]
                parent.Push(node)
                active[depth + 1] := node.items
            }
            else if kind = "F"
            {
                if parts.Length < 8
                    return ""
                node := { name: name, folder: false, bytes: Integer(parts[4])
                    , time: CacheDecode(parts[5]), encrypted: parts[6] = "1" }
                if parts[7] = "1"
                {
                    entryPath := CacheDecode(parts[8])
                    if entryPath != "" && entryPath != "-"
                    {
                        node.path := entryPath
                        node.archivePath := this.path
                    }
                }
                parent := active[depth]
                parent.Push(node)
            }
            else
                return ""
            count++
            if count > this.maxTreeCacheNodes
                return ""
            prevDepth := depth
        }
        if !root.items.Length
            return ""
        return { items: root.items, state: header.Get("state", "none")
            , text: text, time: header.Get("time", "") }
    }


    TreeCacheProbeSettings()
    {
        return Map(
            "previewAutoProbe", this.previewAutoProbe ? 1 : 0,
            "previewMaxNested", this.maxNested,
            "previewMaxProbeCandidates", this.maxProbeCandidates,
            "previewMaxEmbeddedProbes", this.maxEmbeddedProbes,
            "previewMaxProbeBytes", this.HasOwnProp("maxProbeBytes") ? this.maxProbeBytes : 0,
            "previewPasswordBudgetSec", this.HasOwnProp("previewPasswordBudgetSec") ? this.previewPasswordBudgetSec : 0,
            "previewPageSize", this.HasOwnProp("pageSize") ? this.pageSize : 0,
            "previewMaxTreeCacheNodes", this.HasOwnProp("maxTreeCacheNodes") ? this.maxTreeCacheNodes : 0)
    }


    ; 达到嵌套/候选上限、跳过超大/损坏/超时/解出失败等都会留下不完整树，不写长期缓存。
    TreeCacheProbePartial()
    {
        if this.HasOwnProp("probeLimit") && this.probeLimit > 0
            return true
        if this.HasOwnProp("probeTruncated") && this.probeTruncated
            return true
        if this.HasOwnProp("probeSkipBig") && this.probeSkipBig > 0
            return true
        if this.HasOwnProp("probeDamaged") && this.probeDamaged > 0
            return true
        for name in ["probeEmbeddedTimeoutSkipped", "probeEmbeddedAuthFailed", "probeEmbeddedExtractFailed"
            , "probeEmbeddedUnreadable", "probeEmbeddedBudgetSkipped", "probeEmbeddedLimitSkipped"
            , "probeEmbeddedSizeSkipped", "probeEmbeddedDamagedSkipped", "probeEmbeddedDiskSkipped"]
        {
            if this.HasOwnProp(name) && this.%name% > 0
                return true
        }
        return false
    }


    WriteTreeCache()
    {
        if !ini.previewCache || this.fileHash = "" || this.statusOnly
            return false
        if this.viewMode != 1 && this.viewMode != 2
            return false
        ; 主包或内层使用过密码的预览结构不写明文缓存。
        if this.encrypted || this.password != "" || this.recentPasswords.Length || this.archivePasswords.Count
            return false
        ; 密码未解开、临时盘不足、达到探测上限/截断/损坏等不完整结果不写缓存，下次打开仍应重新尝试。
        if this.historyEvidenceUsed || this.probePasswordBlocked || this.probeEmbeddedPasswordSkipped
            || this.probeDiskSkipped || this.TreeCacheProbePartial()
            return false
        model := this.viewMode = 2 ? this.source : this.output
        if !IsObject(model) || !model.items.Length
            return false
        lines := []
        this.SerializeTreeCache(model.items, 0, lines)
        if !lines.Length || lines.Length > this.maxTreeCacheNodes
            return false
        state := this.embeddedLastState != "" ? this.embeddedLastState : this.embeddedState
        text := this.embeddedLastText != "" ? this.embeddedLastText : this.embeddedStatusText
        ; 状态里的密码来源只属于上一次打开，不写进缓存，避免下次误报。
        for note in ["；密码来自密码库", "；密码由你输入", "; Password from password library", "; Password entered by you"]
            text := StrReplace(text, note, "")
        if text = ""
            text := LocTr("已缓存上次预览结构")
        time := FormatTime(A_Now, "yyyy-MM-dd HH:mm:ss")
        file := PreviewCacheFile(this.path, "tree" this.viewMode, this.fileHash)
        if !file
            return false
        nl := Chr(10)
        out := "t2" nl "probe=1" nl "path=" CacheEncode(this.path) nl "hash=" this.fileHash
            . nl "rules=" this.zip.PreviewRulesKey() nl "embeddedAuto=" this.embeddedAuto
            . nl "view=" this.viewMode nl "encrypted=0" nl "partial=0"
        probeSettings := this.TreeCacheProbeSettings()
        for key, value in probeSettings
            out .= nl key "=" value
        out .= nl "time=" time nl "state=" state nl "text=" CacheEncode(text)
            . nl "nodes" nl
        for line in lines
            out .= line nl
        dir := PreviewCacheDir()
        try
        {
            if !DirExist(dir)
                DirCreate(dir)
            tmp := file ".tmp." DllCall("GetCurrentProcessId", "UInt")
            try
            {
                f := FileOpen(tmp, "w", "UTF-8")
                try f.Write(out)
                finally f.Close()
                FileMove(tmp, file, 1)
            }
            finally
                if FileExist(tmp)
                    try FileDelete(tmp)
            PreviewCacheTrim()
            return true
        }
        catch
        {
            return false
        }
    }


    SerializeTreeCache(items, depth, lines)
    {
        tab := Chr(9)
        for node in items
        {
            if node.folder
            {
                kind := node.HasOwnProp("nestedArchive") && node.nestedArchive ? "N" : "D"
                lines.Push(kind tab depth tab CacheEncode(node.name))
                this.SerializeTreeCache(node.items, depth + 1, lines)
            }
            else
            {
                ; 只有仍指向外层源包的原始条目才保留操作路径；展开出来的内层条目
                ; 依赖的临时文件在关闭预览后已清理，缓存里只保留结构用于显示。
                base := node.HasOwnProp("archivePath") && node.archivePath != ""
                    && StrLower(node.archivePath) = StrLower(this.path)
                    && node.HasOwnProp("path") && node.path != ""
                lines.Push("F" tab depth tab CacheEncode(node.name)
                    tab (node.HasOwnProp("bytes") ? node.bytes : 0)
                    tab CacheEncode(node.HasOwnProp("time") ? node.time : "")
                    tab (node.HasOwnProp("encrypted") && node.encrypted ? 1 : 0)
                    tab (base ? 1 : 0) tab (base ? CacheEncode(node.path) : "-"))
            }
        }
    }


    ReadActualResult(hash)
    {
        if !ini.previewCache || hash = ""
            return ""
        file := PreviewCacheFile(this.path, "result", hash)
        if !file || !FileExist(file)
            return ""
        ; r1 旧缓存直接校验读取；r2 密封缓存先尝试当前会话已解锁的密码库凭据，
        ; 没有可用凭据时再提示输入密码库解锁密码（每个预览窗口、每个源包只提示一次）。
        vaultId := ""
        try
        {
            if this.zip.IsVaultProtectedNow()
            {
                currentVault := PasswordVault.Read()
                if currentVault
                    vaultId := currentVault.id
            }
        }
        catch
            vaultId := ""
        res := PreviewActualResultLoad(file, this.path, hash, this.UnlockedVaultCredential(), "", vaultId)
        if res.status = "stale-vault"
        {
            ; r2 绑定密码库标识：主密码轮换后的旧缓存直接判失效，不拿当前密码库提示框误导尝试。
            this.actualResultNotice := LocTr("此缓存由旧密码库加密，已失效；请重新解压以生成新的上次实际结果。")
            return ""
        }
        if res.status = "need-unlock" && this.actualResultPromptedPath != this.path
        {
            this.actualResultPromptedPath := this.path
            res := this.UnlockActualResultCache(file, hash)
        }
        if res.status = "stale-vault"
        {
            this.actualResultNotice := LocTr("此缓存由旧密码库加密，已失效；请重新解压以生成新的上次实际结果。")
            return ""
        }
        if res.status = "need-unlock" || res.status = "wrong-password"
        {
            this.actualResultLocked := true
            this.actualResultNotice := LocTr("上次实际结果已加密保存，解锁密码库后可查看。")
            return ""
        }
        if res.status = "locked"
        {
            this.actualResultNotice := LocTr("上次实际结果已加密保存，但当前密码库保护未开启，无法解密。")
            return ""
        }
        if res.status != "ok"
            return ""
        meta := res.meta
        listing := { root: this.NewFolder(""), encrypted: false, locked: false, incomplete: false, readable: true, entries: [] }
        for item in meta.entries
        {
            if item.kind = "D"
                entry := { path: item.path, folder: true, size: 0, encrypted: false, anti: false }
            else
                entry := { path: item.path, folder: false, size: item.size, encrypted: false, anti: false }
            this.AddEntry(listing, entry)
        }
        if !listing.root.items.Length
            return ""
        meta.root := listing.root
        meta.stale := meta.rules != "" && meta.rules != this.zip.PreviewRulesKey()
        return meta
    }


    UnlockedVaultCredential()
    {
        if this.zip.HasOwnProp("vaultCredential") && this.zip.vaultCredential
            return this.zip.vaultCredential
        try
        {
            if !this.zip.IsVaultProtectedNow()
                return 0
            vault := PasswordVault.Read()
            if vault
                return PasswordVault.Remembered(vault)
        }
        catch
        {
        }
        return 0
    }


    UnlockActualResultCache(file, hash)
    {
        vault := 0
        try
        {
            if !this.zip.IsVaultProtectedNow()
                return { status: "locked" }
            vault := PasswordVault.Read()
        }
        catch
            return { status: "locked" }
        if !vault
            return { status: "locked" }
        description := LocTr("上次实际结果已加密保存，请输入密码库解锁密码后查看。")
        loop 3
        {
            input := SmartZipWindowConnection.Prompt("password", "prompt", LocTr("SmartZip - 解锁密码库"), description)
            if !input.Has(2) || input[1] != "ok"
            {
                ; 用户已在本窗口拒绝解锁同一密码库：后续密码阶段不再重复弹同一个解锁框。
                this.zip.vaultPrompted := true
                return { status: "need-unlock" }
            }
            res := PreviewActualResultLoad(file, this.path, hash, 0, input[2], vault.id)
            if res.status = "ok"
            {
                if res.HasProp("credential") && res.credential
                {
                    ; 解锁成功后在本预览会话内复用，后续解压密码阶段不再重复弹密码库解锁框。
                    this.zip.vaultCredential := res.credential
                    if vault.mode = "restart"
                        try PasswordVault.Cache(res.credential, true)
                }
                return res
            }
            if res.status = "wrong-password"
            {
                description := LocTr("解锁密码不正确，请重试；取消后不显示加密的上次实际结果。")
                continue
            }
            this.zip.vaultPrompted := true
            return res
        }
        this.zip.vaultPrompted := true
        return { status: "wrong-password" }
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
        if encrypted
        {
            ; 旧版本可能把已解锁的加密包目录以明文写入缓存；读到就清理并忽略。
            try FileDelete(file)
            return ""
        }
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
            || listing.encrypted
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


    ReadPreviewListing(path, password, excludes := "", detectCodePage := false, cancel := 0)
    {
        listing := this.ReadListing(path, password, excludes, "", cancel)
        if this.zip.codePage || !listing.readable || !this.HasGarbledNames(listing.root)
            return listing
        retry := this.ReadListing(path, password, excludes, " -mcp=65001", cancel)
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
