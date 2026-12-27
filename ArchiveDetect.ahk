; 统一压缩包检测 / 探测模块。
; 汇总原有分散在 SmartZip.ahk 与 EmbeddedArchive.ahk 的检测能力：
; - 分卷组识别与整组完整性（Volumes / InspectSplit / BuildVolumeGroups）；
; - 内容格式识别（MagicFormat，含改后缀与 MP4+ZIP 尾部目录）；
; - 内嵌/隐藏压缩包探测（ProbeEmbeddedInfo，复用 EmbeddedArchive.NativeAtZero / Probe）；
; - 完整性校验摘要（PrepareVerify / TestIntegrity / ApplyVerifyInfo，供 t 与 detect 共用）；
; - 目录/编码/乱码探测（ReadListing / EncodingSummary）；
; - 解压空间与同名项预检（SpaceSummary，供 PrecheckExtraction 与 detect 共用）。
; 所有函数无 GUI、不写任务日志、不保存密码；需要密码时只从传入的 zip.password 候选中在内存尝试。
class ArchiveDetect
{
    ; ---------- 分卷组识别（原 ArchiveVolumes / VolumeSet 系列） ----------
    static VolumeSetSignature(volumes, missing)
    {
        text := ""
        for path in volumes
            text .= StrLower(path) "|" FileGetSize(path) "|" FileGetTime(path, "M") Chr(10)
        for name in missing
            text .= "missing|" StrLower(name) Chr(10)
        crc := DllCall("ntdll\RtlComputeCrc32", "UInt", 0, "Str", text, "UInt", StrLen(text) * 2, "UInt")
        return Format("{:08X}", crc & 0xFFFFFFFF)
    }

    static MakeVolumeSet(first, volumes, missing, zero, kind)
    {
        exists := FileExist(first)
        return { first: first, firstExists: exists, isFirst: false, volumes: volumes,
            missing: missing, zero: zero, kind: kind,
            complete: (exists && !missing.Length && !zero.Length),
            signature: this.VolumeSetSignature(volumes, missing) }
    }

    static VolumeSetFinish(path, first, volumes, missing, kind)
    {
        zero := []
        for volumePath in volumes
            if FileGetSize(volumePath) = 0
                zero.Push(volumePath)
        info := this.MakeVolumeSet(first, volumes, missing, zero, kind)
        info.isFirst := StrLower(path) = StrLower(first)
        return info
    }

    ; 浏览器/下载器重名后缀：name(01).zip / name(1).zip / name（1）.zip。
    ; 只在明确出现分卷兄弟文件时用于分组，找不到兄弟卷时返回空串，不影响普通文件名。
    static SplitBrowserBase(name)
    {
        if RegExMatch(name, "i)^(.*?)[ \t]*[\(\（]\d{1,3}[\)\）]$", &m)
        {
            base := RTrim(m[1], " `t")
            if base != ""
                return base
        }
        return ""
    }

    static IsZipSplitPart(path)
    {
        return EmbeddedArchive.IsSplitZipPart(path)
    }

    static SplitPartRejectInfo(path)
    {
        if !path || !FileExist(path) || DirExist(path)
            return ""
        f := 0
        try
        {
            f := FileOpen(path, "r")
            if !f
                return ""
            return EmbeddedArchive.SplitPartRejectInfo(path, f, f.Length)
        }
        catch
            return ""
        finally
        {
            if IsObject(f)
                try f.Close()
        }
    }

    static ZipMainLooksSplit(path)
    {
        if !path || !FileExist(path)
            return false
        content := EmbeddedArchive.SplitVolumeInfo(path)
        return content.detected && content.kind = "zip-split"
    }

    ; 收集同目录下与 base 精确匹配的 .z01/.z02… 分卷（不包含主卷 .zip）。
    ; 必须校验 .z01 是真正的分卷头且不是完整单包；否则 h(01).zip + 无关 h.z01
    ; （文本或另一合法单包）会被误判为完整分卷组。
    static CollectZipParts(dir, base)
    {
        found := Map()
        loop files dir "\*.z*", "F"
        {
            if !RegExMatch(A_LoopFileName, "i)^(.*)\.z(\d\d)$", &f)
                continue
            if StrLower(f[1]) != StrLower(base)
                continue
            part := Integer(f[2])
            if part = 1
            {
                if !this.IsZipSplitPart(A_LoopFileFullPath)
                    continue
            }
            else if EmbeddedArchive.ZipTailInfoFile(A_LoopFileFullPath) != ""
                continue
            found[part] := A_LoopFileFullPath
        }
        return found
    }

    ; 查找 base(01).zip / base (1).zip 这类被浏览器改名的同组分卷主卷。
    static FindBrowserZipMain(dir, base)
    {
        list := []
        loop files dir "\*.zip", "F"
        {
            if RegExMatch(A_LoopFileName, "i)^(.*)\.zip$", &f)
            {
                stripped := this.SplitBrowserBase(f[1])
                if stripped != "" && StrLower(stripped) = StrLower(base)
                    list.Push(A_LoopFileFullPath)
            }
        }
        return list
    }

    ; 浏览器重命名的主卷（name(01).zip）在交给 7-Zip 前需要一个基名一致的临时别名目录：
    ; 优先硬链接（同盘零拷贝），跨盘时尝试符号链接；都不可用则返回 "" 保持原路径行为。
    static CreateSplitAlias(splitState, path)
    {
        if !IsObject(splitState) || !splitState.HasOwnProp("vol") || !IsObject(splitState.vol)
            return ""
        vol := splitState.vol
        if !vol.HasOwnProp("zipBase") || !vol.zipBase
            return ""
        SplitPath(path, &mainName)
        mainBase := RegExReplace(mainName, "i)\.zip$", "")
        if StrLower(mainBase) = StrLower(vol.zipBase)
            return ""
        folder := ""
        loop 20
        {
            cand := A_Temp "\SmartZip-split-" DllCall("GetCurrentProcessId", "UInt") "-" A_TickCount "-" Random(100000, 999999)
            try DirCreate(cand)
            catch
                continue
            if DirExist(cand)
            {
                folder := cand
                break
            }
        }
        if !folder
            return ""
        keys := [], seen := Map()
        for vp in vol.volumes
        {
            if !vp || !FileExist(vp)
                continue
            key := StrLower(vp)
            if seen.Has(key)
                continue
            seen[key] := true
            keys.Push(vp)
        }
        ok := keys.Length > 1
        for vp in keys
        {
            if !ok
                break
            linkName := ""
            if StrLower(vp) = StrLower(path)
                linkName := vol.zipBase ".zip"
            else
            {
                SplitPath(vp, &vn, , &vext)
                if RegExMatch(vext, "i)^z\d\d$")
                    linkName := vol.zipBase "." vext
                else
                    linkName := vn
            }
            linkPath := folder "\" linkName
            linked := false
            try linked := DllCall("CreateHardLinkW", "Str", linkPath, "Str", vp, "Ptr", 0) ? true : false
            catch
                linked := false
            if !linked
            {
                try linked := DllCall("CreateSymbolicLinkW", "Str", linkPath, "Str", vp, "UInt", 0) ? true : false
                catch
                    linked := false
            }
            if !linked
                ok := false
        }
        if !ok
        {
            try DirDelete(folder, 1)
            return ""
        }
        return { main: folder "\" vol.zipBase ".zip", dir: folder }
    }

    static Volumes(path)
    {
        SplitPath(path, &name, &dir)
        if !dir
            dir := A_WorkingDir
        low := StrLower(name)

        ; 1) 资料.part01.rar / 资料.part1.rar
        if RegExMatch(name, "i)^(.*)\.part(\d+)\.rar$", &m)
        {
            prefix := m[1], selected := Integer(m[2])
            found := Map(), widths := Map()
            loop files dir "\*.rar", "F"
            {
                if RegExMatch(A_LoopFileName, "i)^(.*)\.part(\d+)\.rar$", &f) && StrLower(f[1]) = StrLower(prefix)
                {
                    index := Integer(f[2])
                    found[index] := A_LoopFileFullPath
                    widths[index] := StrLen(f[2])
                }
            }
            found[selected] := path
            widths[selected] := StrLen(m[2])
            numbers := []
            for index, volumePath in found
                numbers.Push(index)
            SortNumbers(numbers)
            lowIndex := numbers[1]
            width := widths.Has(lowIndex) ? widths[lowIndex] : StrLen(m[2])
            maxIndex := numbers[numbers.Length]
            missing := []
            loop maxIndex
                if !found.Has(A_Index)
                    missing.Push(prefix ".part" PadNumber(A_Index, width) ".rar")
            first := found.Has(1) ? found[1] : dir "\" prefix ".part" PadNumber(1, width) ".rar"
            volumes := []
            for index in numbers
                volumes.Push(found[index])
            return this.VolumeSetFinish(path, first, volumes, missing, "rar-part")
        }

        ; 2) 资料.7z.001 / 资料.001
        if RegExMatch(name, "i)^(.*)\.(0\d{2,})$", &m)
        {
            prefix := m[1], width := StrLen(m[2]), selected := Integer(m[2])
            found := Map()
            loop files dir "\*.*", "F"
            {
                if RegExMatch(A_LoopFileName, "i)^(.*)\.(0\d{2,})$", &f)
                    && StrLower(f[1]) = StrLower(prefix) && StrLen(f[2]) = width
                    found[Integer(f[2])] := A_LoopFileFullPath
            }
            found[selected] := path
            numbers := []
            for index, volumePath in found
                numbers.Push(index)
            SortNumbers(numbers)
            maxIndex := numbers[numbers.Length]
            missing := []
            loop maxIndex
                if !found.Has(A_Index)
                    missing.Push(prefix "." PadNumber(A_Index, width))
            first := found.Has(1) ? found[1] : dir "\" prefix "." PadNumber(1, width)
            volumes := []
            for index in numbers
                volumes.Push(found[index])
            return this.VolumeSetFinish(path, first, volumes, missing, "numeric")
        }

        ; 3) 资料.zip + 资料.z01 / 资料.z02
        isZipMain := low ~= "\.zip$"
        hasZipPartName := RegExMatch(name, "i)^(.*)\.z\d\d$", &zm)
        ; 传入 .z01 时必须自证是分卷头（不是文本/完整单包），否则不按分卷处理。
        if isZipMain || (hasZipPartName && this.IsZipSplitPart(path))
        {
            base := isZipMain ? SubStr(name, 1, -4) : zm[1]
            canonical := base
            found := this.CollectZipParts(dir, base)
            first := ""
            canGroup := true
            if isZipMain
            {
                first := path
                ; 主卷内容必须确实带分卷标记（EOCD 磁盘号或中央目录条目跨卷），
                ; 才能与同名 .z01 归组；完整单包 name(01).zip + 无关 name.z01 不归组。
                if found.Count && !this.ZipMainLooksSplit(path)
                    found := Map()
                ; 主卷被浏览器重命名为 name(01).zip / name(1).zip，而分卷仍是 name.z01：
                ; 仅当精确基名没有分卷、且不存在同名规范主卷 name.zip 时，才按去掉重名后缀的基名归组。
                if !found.Count
                {
                    stripped := this.SplitBrowserBase(base)
                    if stripped != "" && stripped != base && !FileExist(dir "\" stripped ".zip")
                    {
                        altFound := this.CollectZipParts(dir, stripped)
                        if altFound.Count && this.ZipMainLooksSplit(path)
                        {
                            canonical := stripped
                            found := altFound
                        }
                    }
                }
                canGroup := found.Count > 0
            }
            else
            {
                ; 传入 .z01 时，主卷优先精确匹配 base.zip；找不到时再接受唯一的 base(01).zip。
                first := dir "\" base ".zip"
                if !FileExist(first)
                {
                    mains := this.FindBrowserZipMain(dir, base)
                    if mains.Length = 1
                        first := mains[1]
                }
                ; 若找到了主卷但主卷其实是完整单包，则这不是同一分卷组。
                if FileExist(first) && !this.ZipMainLooksSplit(first)
                    canGroup := false
            }
            if canGroup
            {
                if !isZipMain
                {
                    ; .z01 输入也把选中文件纳入组内（目录扫描通常已包含，异常路径兜底）。
                    if RegExMatch(name, "i)\.z(\d\d)$", &zmSelf)
                        found[Integer(zmSelf[1])] := path
                }
                if !canonical
                    canonical := base
                numbers := []
                for index, volumePath in found
                    numbers.Push(index)
                SortNumbers(numbers)
                missing := []
                if !FileExist(first)
                    missing.Push(canonical ".zip")
                if numbers.Length
                {
                    maxIndex := numbers[numbers.Length]
                    loop maxIndex
                        if !found.Has(A_Index)
                            missing.Push(canonical ".z" PadNumber(A_Index, 2))
                }
                volumes := []
                if FileExist(first)
                    volumes.Push(first)
                for index in numbers
                    volumes.Push(found[index])
                info := this.VolumeSetFinish(path, first, volumes, missing, "zip-split")
                info.zipBase := canonical
                return info
            }
        }

        ; 4) 老式 RAR：资料.rar + 资料.r00、资料.r01…（必要时 s00…）
        ; 老式 .r00/.r01/…/.r32 是 RAR4 专用卷命名；若内容实际是 RAR5（例如把单卷 RAR5
        ; 改成了 .r32 等后缀），不能按老式 RAR4 卷组判断，否则会被误判为缺三十多个老卷。
        ; .z01/.z02 优先属于 ZIP 分卷；没有同基名 .rar 主卷时不能按老式 RAR 卷组处理
        ; （否则完整单包 h(01).zip 旁的无关 h.z01 文本会被当成第 800 多个 RAR 卷）。
        isRarOldPart := RegExMatch(name, "i)^(.*)\.([r-z])\d\d$", &rm)
        if low ~= "\.rar$"
            isRarOldPart := true
        else if isRarOldPart && StrLower(rm[2]) = "z" && !FileExist(dir "\" rm[1] ".rar")
            isRarOldPart := false
        if isRarOldPart && !this.HasFileMagic(path, "rar5")
        {
            base := low ~= "\.rar$" ? SubStr(name, 1, -4) : rm[1]
            found := Map()
            loop files dir "\*.*", "F"
            {
                if RegExMatch(A_LoopFileName, "i)^(.*)\.([r-z])(\d\d)$", &f) && StrLower(f[1]) = StrLower(base)
                {
                    key := 1 + (Ord(StrLower(f[2])) - 114) * 100 + Integer(f[3])
                    found[key] := A_LoopFileFullPath
                }
            }
            if found.Count
            {
                first := dir "\" base ".rar"
                numbers := []
                for key, volumePath in found
                    numbers.Push(key)
                SortNumbers(numbers)
                missing := []
                if !FileExist(first)
                    missing.Push(base ".rar")
                maxKey := numbers[numbers.Length]
                loop maxKey
                {
                    key := A_Index
                    if found.Has(key)
                        continue
                    index := key - 1
                    letter := Chr(114 + index // 100)
                    missing.Push(base "." letter PadNumber(Mod(index, 100), 2))
                }
                volumes := []
                if FileExist(first)
                    volumes.Push(first)
                for key in numbers
                    volumes.Push(found[key])
                return this.VolumeSetFinish(path, first, volumes, missing, "rar-old")
            }
        }

        ; 5) 单卷
        volumes := [path]
        zero := FileGetSize(path) = 0 ? [path] : []
        info := this.MakeVolumeSet(path, volumes, [], zero, "single")
        info.isFirst := true
        return info
    }

    static SetSize(vol)
    {
        total := 0
        for path in vol.volumes
            try total += FileGetSize(path)
        return total
    }

    static FileName(path)
    {
        SplitPath(path, &name)
        return name
    }

    static HasName(names, name)
    {
        for value in names
            if StrLower(value) = StrLower(name)
                return true
        return false
    }

    static JoinNames(names, limit := 5)
    {
        text := ""
        for index, name in names
        {
            if index > limit
            {
                text .= " 等 " names.Length " 个"
                break
            }
            text .= (text ? "、" : "") name
        }
        return text
    }

    ; 按压缩包内部头信息读取分卷元数据（不依赖可见文件名）：
    ; RAR5 有卷序号，ZIP 末卷有 EOCD 磁盘号，7z 第一卷有整包应有大小，RAR4 有卷标记。
    static VolumeMeta(path, content := 0)
    {
        if !IsObject(content)
            content := EmbeddedArchive.SplitVolumeInfo(path)
        meta := { kind: "", format: "", isVolume: false, index: 0, total: 0,
            needsMore: false, headerEncrypted: false, totalBytes: 0 }
        if IsObject(content)
        {
            meta.format := content.format
            meta.headerEncrypted := content.headerEncrypted
            if content.detected && content.isVolume
            {
                if content.kind = "rar5"
                {
                    meta.kind := "rar5"
                    meta.isVolume := true
                    meta.index := content.volumeIndex >= 0 ? content.volumeIndex + 1 : 0
                    meta.needsMore := content.needsMoreVolumes
                }
                else if content.kind = "rar4"
                {
                    meta.kind := "rar4"
                    meta.isVolume := true
                    meta.needsMore := content.needsMoreVolumes
                }
                else if content.kind = "zip-split"
                {
                    meta.kind := "zip-split"
                    meta.isVolume := true
                    meta.index := content.volumeIndex >= 0 ? content.volumeIndex + 1 : 0
                    meta.total := content.totalVolumes
                    meta.needsMore := meta.total > 0 && meta.index > 0 ? meta.index < meta.total : content.needsMoreVolumes
                }
            }
        }
        if meta.kind = "" && path && FileExist(path) && !DirExist(path)
        {
            ; 7z 原始分卷第一卷：头部有整包应有大小，当前文件小于它说明后面还有卷。
            totalBytes := EmbeddedArchive.SevenZipTotalSize(path)
            if totalBytes > 0
            {
                try size := FileGetSize(path)
                catch
                    size := 0
                if size > 0 && size < totalBytes
                {
                    meta.kind := "7z-split"
                    meta.format := "7Z"
                    meta.isVolume := true
                    meta.index := 1
                    meta.needsMore := true
                    meta.totalBytes := totalBytes
                }
            }
        }
        return meta
    }

    static HasFileMagic(path, kind)
    {
        try
        {
            if !path || !FileExist(path) || DirExist(path) || FileGetSize(path) < 8
                return false
            f := FileOpen(path, "r")
            h := EmbeddedArchive.ReadAt(f, 0, 8)
            f.Close()
            if h.len < 8
                return false
            if kind = "rar5"
                return EmbeddedArchive.Matches(h.buf, 0, [0x52, 0x61, 0x72, 0x21, 0x1A, 0x07, 0x01, 0x00])
            if kind = "rar4"
                return EmbeddedArchive.Matches(h.buf, 0, [0x52, 0x61, 0x72, 0x21, 0x1A, 0x07, 0x00])
        }
        catch
        return false
    }

    ; 去掉分卷编号/扩展名后的组基本名，仅用于分组、匹配和缺失卷命名提示。
    static GroupBaseName(path, kind := "")
    {
        SplitPath(path, &name)
        if RegExMatch(name, "i)^(.*)\.part\d+\.rar$", &m)
            return m[1]
        if RegExMatch(name, "i)^(.*)\.(?:0\d{2,})$", &m)
            return m[1]
        if RegExMatch(name, "i)^(.*)\.(?:zip|z\d\d)$", &m)
            return m[1]
        if RegExMatch(name, "i)^(.*)\.(?:rar|r\d\d)$", &m)
            return m[1]
        SplitPath(path, , , , &base)
        return base ? base : name
    }

    static FileNames(paths)
    {
        names := []
        for p in paths
            names.Push(this.FileName(p))
        return names
    }

    ; RAR5 分卷用内置卷序号判定顺序和齐全度，文件名被改乱也能找齐/指出缺失卷。
    static InspectRar5Set(path, seedMeta, vol, content)
    {
        SplitPath(path, &name, &dir)
        if !dir
            dir := A_WorkingDir
        seedBase := this.GroupBaseName(path)
        found := Map()
        if IsObject(vol) && vol.HasProp("volumes")
        {
            for vp in vol.volumes
            {
                if !vp || !FileExist(vp)
                    continue
                m := this.VolumeMeta(vp)
                if m.kind = "rar5" && m.isVolume && m.index >= 1
                {
                    score := StrLower(this.GroupBaseName(vp)) = StrLower(seedBase) ? 2 : 1
                    if !found.Has(m.index) || score > found[m.index].score
                        found[m.index] := { path: vp, size: FileGetSize(vp), meta: m, score: score }
                }
            }
        }
        loop files dir "\*.*", "F"
        {
            p := A_LoopFileFullPath
            if StrLower(p) = StrLower(path)
            {
                if seedMeta.index >= 1
                    found[seedMeta.index] := { path: p, size: A_LoopFileSize, meta: seedMeta, score: 3 }
                continue
            }
            if !this.HasFileMagic(p, "rar5")
                continue
            m := this.VolumeMeta(p)
            if m.kind != "rar5" || !m.isVolume || m.index < 1
                continue
            score := StrLower(this.GroupBaseName(p)) = StrLower(seedBase) ? 2 : 1
            if !found.Has(m.index) || score > found[m.index].score
                found[m.index] := { path: p, size: A_LoopFileSize, meta: m, score: score }
        }
        if seedMeta.index >= 1 && FileExist(path)
            found[seedMeta.index] := { path: path, size: FileGetSize(path), meta: seedMeta, score: 3 }
        numbers := []
        for idx, item in found
            numbers.Push(idx)
        SortNumbers(numbers)
        members := [], zero := []
        for idx in numbers
        {
            item := found[idx]
            if item.size = 0
                zero.Push(item.path)
            members.Push({ index: idx, path: item.path, size: item.size, needsMore: item.meta.needsMore })
        }
        maxIdx := numbers.Length ? numbers[numbers.Length] : (seedMeta.index >= 1 ? seedMeta.index : 1)
        missing := []
        if IsObject(vol)
            for mname in vol.missing
                if !this.HasName(missing, mname)
                    missing.Push(mname)
        loop maxIdx
        {
            idx := A_Index
            if found.Has(idx)
                continue
            label := ""
            if RegExMatch(name, "i)^(.*)\.part(\d+)\.rar$", &pm)
                label := pm[1] ".part" PadNumber(idx, StrLen(pm[2])) ".rar"
            else if RegExMatch(name, "i)^(.*)\.rar$", &rm)
                label := rm[1] (idx = 1 ? ".rar" : ".part" idx ".rar")
            else
                label := "第 " idx " 卷"
            if !this.HasName(missing, label)
                missing.Push(label)
        }
        first := ""
        firstExists := false
        if found.Has(1)
        {
            first := found[1].path
            firstExists := true
        }
        else if IsObject(vol) && vol.first
            first := vol.first
        else if RegExMatch(name, "i)^(.*)\.rar$", &fm)
            first := dir "\" fm[1] ".rar"
        else
            first := dir "\" seedBase ".rar"
        last := members.Length ? members[members.Length] : { path: path, needsMore: seedMeta.needsMore }
        extraReason := ""
        if last.needsMore
            extraReason := "分卷不齐全，停止解压：" this.FileName(last.path) " 之后缺少后续分卷"
        complete := firstExists && !missing.Length && !zero.Length && !extraReason
        reason := ""
        if !complete
        {
            if extraReason
                reason := extraReason
            else if !firstExists
                reason := "分卷不齐全，停止解压：找不到第一卷（" this.FileName(first) "）"
            else if zero.Length
                reason := "分卷不齐全，停止解压：分卷为空（" this.JoinNames(this.FileNames(zero), 8) "）"
            else if missing.Length
                reason := "分卷不齐全，停止解压：缺少 " this.JoinNames(missing, 8)
            else
                reason := "分卷不齐全，停止解压：" this.FileName(path)
        }
        volPaths := []
        for member in members
            volPaths.Push(member.path)
        volSet := { first: first, firstExists: firstExists, isFirst: (firstExists && StrLower(first) = StrLower(path)),
            volumes: volPaths, missing: missing, zero: zero, kind: "rar5", complete: complete,
            signature: this.VolumeSetSignature(volPaths, missing) }
        return { isVolume: true, complete: complete, first: first, firstExists: firstExists,
            kind: "rar5", missing: missing, zero: zero, reason: reason, content: content, vol: volSet,
            meta: seedMeta, members: members, dir: dir, baseName: seedBase, format: "RAR5" }
    }

    ; 原 SmartZip.InspectSplitVolume：文件名分卷组 + 内容分卷标记合并，判断整组是否齐全。
    static InspectSplit(path, zip := 0)
    {
        vol := this.Volumes(path)
        content := EmbeddedArchive.SplitVolumeInfo(path)
        meta := this.VolumeMeta(path, content)
        if meta.kind = "rar5" && meta.isVolume
            return this.InspectRar5Set(path, meta, vol, content)
        isVol := (vol.kind != "single")
        missing := vol.missing.Clone()
        zero := vol.zero.Clone()
        first := vol.first
        firstExists := vol.firstExists
        extraReason := ""
        expectedBytes := 0
        SplitPath(path, &name, &dir)
        if !dir
            dir := A_WorkingDir
        base := name
        if RegExMatch(name, "i)^(.*)\.zip$", &m)
            base := m[1]
        else if RegExMatch(name, "i)^(.*)\.z\d\d$", &m)
            base := m[1]

        ; 文件名看起来是单卷（尤其是 .zip 末卷），但 ZIP EOCD 的磁盘号/每盘条目数
        ; 表明它其实是多卷 ZIP 的一部分。
        if !isVol && content.detected && content.kind = "zip-split"
        {
            isVol := true
            vol.kind := "zip-split"
            if RegExMatch(name, "i)^(.*)\.zip$", &zmMain)
            {
                ; 浏览器重命名的末卷 name(01).zip 缺少兄弟卷时，按去掉重名后缀的基名提示缺 .z01；
                ; 只有规范主卷 name.zip 不存在时才这样推断，避免和同名普通包混淆。
                stripped := this.SplitBrowserBase(base)
                if stripped != "" && stripped != base && !FileExist(dir "\" stripped ".zip")
                    base := stripped
                first := path
            }
            else
                first := dir "\" base ".zip"
            vol.zipBase := base
            expected := content.volumeIndex
            if expected < 1
                expected := 1
            loop expected
            {
                zname := base ".z" PadNumber(A_Index, 2)
                if !FileExist(dir "\" zname) && !this.HasName(missing, zname)
                    missing.Push(zname)
            }
            firstExists := FileExist(first) ? true : false
            if !firstExists && !this.HasName(missing, base ".zip")
                missing.Push(base ".zip")
        }

        ; 按文件名已经是 zip 分卷组时，再用现存 .zip 末卷的 EOCD 核对 .z01/.z02… 是否齐全。
        if isVol && vol.kind = "zip-split"
        {
            zipVol := vol.firstExists ? vol.first : path
            zinfo := content
            if (!zinfo.detected || zinfo.kind != "zip-split") && StrLower(zipVol) != StrLower(path)
                zinfo := EmbeddedArchive.SplitVolumeInfo(zipVol)
            SplitPath(zipVol, &zname, &zdir)
            if !zdir
                zdir := dir
            zbase := (vol.HasOwnProp("zipBase") && vol.zipBase) ? vol.zipBase : RegExReplace(zname, "i)\.zip$", "")
            if zinfo.detected && zinfo.kind = "zip-split" && zinfo.volumeIndex > 0
            {
                loop zinfo.volumeIndex
                {
                    wn := zbase ".z" PadNumber(A_Index, 2)
                    if !FileExist(zdir "\" wn) && !this.HasName(missing, wn)
                        missing.Push(wn)
                }
            }
        }

        ; 文件名是单卷 .rar（或任意后缀），但 RAR 主头带卷标记：说明这是分卷包的一员，
        ; 却没发现同组其他分卷。
        if !isVol && content.detected && content.isVolume && content.kind ~= "^rar"
        {
            isVol := true
            first := path
            firstExists := true
            if !this.HasName(missing, "其余分卷")
                missing.Push("其余分卷")
        }

        ; 文件名是单卷（被改乱/任意后缀），但 7z 起始头给出的整包大小大于当前卷：
        ; 说明这是 7z 原始分卷的第一卷，后面还缺后续分卷。
        if !isVol && meta.kind = "7z-split" && meta.isVolume
        {
            isVol := true
            vol.kind := "7z-split"
            first := path
            firstExists := true
            expectedBytes := meta.totalBytes
            extraReason := "分卷不齐全，停止解压：" this.FileName(path) " 之后缺少后续分卷（现有 1 卷总大小不足）"
        }

        if !isVol
            return { isVolume: false, complete: false, first: path, firstExists: true
                , kind: "single", missing: [], zero: [], reason: "", content: content, vol: vol,
                meta: meta, members: [], dir: dir, baseName: base, format: meta.format }

        ; 命名分卷组：分卷号可能只到当前最大卷，文件内容才能判断“后面还有没有卷”。
        if firstExists && !missing.Length && !zero.Length && !extraReason
        {
            if vol.kind = "numeric" && vol.volumes.Length
            {
                firstVol := vol.firstExists ? vol.first : vol.volumes[1]
                expected := EmbeddedArchive.SevenZipTotalSize(firstVol)
                expectedBytes := expected
                if expected > 0
                {
                    total := 0
                    for vp in vol.volumes
                        total += FileGetSize(vp)
                    if total < expected
                        extraReason := "分卷不齐全，停止解压：" this.FileName(firstVol) " 之后缺少后续分卷（现有 " vol.volumes.Length " 卷总大小不足）"
                }
                else if EmbeddedArchive.IsZipStart(firstVol)
                {
                    lastVol := vol.volumes[vol.volumes.Length]
                    if !EmbeddedArchive.HasZipEndRecord(lastVol)
                        extraReason := "分卷不齐全，停止解压：" this.FileName(lastVol) " 之后缺少后续分卷"
                }
            }
            else if vol.kind = "rar-part" || vol.kind = "rar-old"
            {
                lastVol := vol.volumes[vol.volumes.Length]
                rarInfo := EmbeddedArchive.SplitVolumeInfo(lastVol)
                if rarInfo.format ~= "^RAR"
                {
                    if rarInfo.headerEncrypted
                    {
                        ; 加密头读不到卷标记：只有第一卷且找不到后续卷时按不齐全处理。
                        if vol.kind = "rar-part" && vol.volumes.Length = 1
                            extraReason := "分卷不齐全，停止解压：" this.FileName(lastVol) " 之后缺少后续分卷"
                    }
                    else if rarInfo.isVolume && rarInfo.needsMoreVolumes
                        extraReason := "分卷不齐全，停止解压：" this.FileName(lastVol) " 之后缺少后续分卷"
                }
            }
        }

        complete := firstExists && !missing.Length && !zero.Length && !extraReason
        reason := ""
        if !complete
        {
            if extraReason
                reason := extraReason
            else if !firstExists
                reason := "分卷不齐全，停止解压：找不到第一卷（" this.FileName(first) "）"
            else if zero.Length
            {
                names := []
                for zp in zero
                    names.Push(this.FileName(zp))
                reason := "分卷不齐全，停止解压：分卷为空（" this.JoinNames(names, 8) "）"
            }
            else if missing.Length
                reason := "分卷不齐全，停止解压：缺少 " this.JoinNames(missing, 8)
            else
                reason := "分卷不齐全，停止解压：" this.FileName(path)
        }
        members := []
        seenMember := Map()
        for vp in vol.volumes
        {
            if !vp || !FileExist(vp)
                continue
            key := StrLower(vp)
            if seenMember.Has(key)
                continue
            seenMember[key] := true
            idx := 0
            SplitPath(vp, &vn)
            if vol.kind = "numeric" && RegExMatch(vn, "i)\.(0\d{2,})$", &vm)
                idx := Integer(vm[1])
            else if vol.kind = "rar-part" && RegExMatch(vn, "i)\.part(\d+)\.rar$", &pm)
                idx := Integer(pm[1])
            else
                idx := members.Length + 1
            members.Push({ index: idx, path: vp, size: FileGetSize(vp), needsMore: false })
        }
        if FileExist(path)
        {
            key := StrLower(path)
            if !seenMember.Has(key)
                members.Push({ index: members.Length + 1, path: path, size: FileGetSize(path), needsMore: false })
        }
        groupBase := this.GroupBaseName(first ? first : path, vol.kind)
        formatLabel := meta.format
        if !formatLabel
            formatLabel := (vol.kind = "numeric" || vol.kind = "7z-split") ? "7Z" : (vol.kind = "zip-split" ? "ZIP" : "RAR")
        return { isVolume: true, complete: complete, first: first, firstExists: firstExists
            , kind: vol.kind, missing: missing, zero: zero, reason: reason, content: content, vol: vol,
            meta: meta, members: members, dir: dir, baseName: groupBase, format: formatLabel,
            expectedBytes: expectedBytes }
    }

    ; 把“文件名分卷组”与“单卷文件名但内容带分卷标记（含仅主卷缺 .z01）”统一为可规划/可列目录的组信息。
    static GroupInfo(path)
    {
        vol := this.Volumes(path)
        if vol.kind = "single"
        {
            content := EmbeddedArchive.SplitVolumeInfo(path)
            if content.detected && content.kind = "zip-split"
            {
                split := this.InspectSplit(path)
                volumes := (IsObject(split.vol) && split.vol.HasOwnProp("volumes")) ? split.vol.volumes : [path]
                return { first: split.first, firstExists: split.firstExists, volumes: volumes,
                    missing: split.missing, zero: split.zero, kind: split.kind, zipBase: split.vol.zipBase }
            }
        }
        return vol
    }

    ; 原 SmartZip.BuildVolumeGroups：把输入路径按分卷组归一，同组只保留第一卷。
    static BuildVolumeGroups(arr)
    {
        groups := [], byFirst := Map()
        for path in arr
        {
            vol := this.GroupInfo(path)
            first := vol.first
            key := StrLower(first)
            if byFirst.Has(key)
            {
                byFirst[key].selected.Push(path)
                continue
            }
            group := { first: first, firstExists: vol.firstExists, selected: [path],
                volumes: vol.volumes, missing: vol.missing, zero: vol.zero, kind: vol.kind,
                isFirstSelected: false }
            byFirst[key] := group
            groups.Push(group)
        }
        for group in groups
            for selected in group.selected
                if StrLower(selected) = StrLower(group.first)
                    group.isFirstSelected := true
        return groups
    }

    ; ---------- 内容格式识别（原 SmartZip.IsArchiveFile 的判定逻辑） ----------
    ; 返回真实格式标签（ZIP/RAR4/RAR5/RAR/7z/CAB/xz/gzip/bzip2/tar/ISO/zstd/lz4/lz5/brotli），
    ; 不依赖后缀（brotli 无魔数时按后缀兜底，保持原行为）；非压缩包返回 ""。
    static MagicFormat(path)
    {
        SplitPath(path, , , &ext)
        ext := StrLower(ext)
        try
        {
            f := FileOpen(path, "r")
            if !f
                return ""
            ; 一次读 8 字节：保留原有 4 字节 magic 判定语义，同时细化 RAR4/RAR5。
            head := Buffer(8, 0)
            readBytes := f.RawRead(head, 8)
            magic := NumGet(head, 0, "UInt")
            ; Zstandard：0xFD2FB528，旧格式为 0xFD2FB522..0xFD2FB527；跳过帧 0x184D2A50..0x184D2A5F
            if (magic >= 0xFD2FB522 && magic <= 0xFD2FB528) || (magic >= 0x184D2A50 && magic <= 0x184D2A5F)
                return "zstd"
            ; LZ4 / LZ5 / Lizard（7-Zip ZS 分支）
            if (magic = 0x184D2204 || magic = 0x184D2205)
                return "lz4"
            if (magic = 0x184D2206)
                return "lz5"
            ; 只接受 ZIP 本地头/EOCD/ZIP64 结构；PK 07 08 是 data descriptor，不是合法起点
            if (magic = 0x04034B50 || magic = 0x06054B50 || magic = 0x06064B50 || magic = 0x07064B50)
                return "ZIP"
            if magic = 0x21726152
            {
                ; Rar!\x1a\x07：00 = RAR4，01 = RAR5；文件头很短时仍按旧行为返回 RAR。
                if readBytes >= 7 && NumGet(head, 4, "UChar") = 0x1A && NumGet(head, 5, "UChar") = 0x07
                {
                    ver := NumGet(head, 6, "UChar")
                    return ver = 0 ? "RAR4" : "RAR5"
                }
                return "RAR"
            }
            if magic = 0xAFBC7A37
            {
                if readBytes >= 6 && NumGet(head, 4, "UShort") = 0x1C27
                    return "7z"
            }
            if magic = 0x4643534D
                return "CAB"
            if magic = 0x587A37FD
                return "xz"
            if (magic & 0xFFFF) = 0x8B1F
                return "gzip"
            if (magic & 0xFFFFFF) = 0x685A42
                return "bzip2"

            try
            {
                f.Seek(257)
                if f.Read(5) = "ustar"
                    return "tar"
                f.Seek(32769)
                if f.Read(5) = "CD001"
                    return "ISO"
            }

            ; MP4+ZIP 复合文件：ZIP 尾部 EOCD 可能不在文件最后，往前找 64KB。
            ; 先按完整 EOCD/ZIP64/中央目录结构定位（支持 ZIP64 字段置满）；不通过时再保留旧宽松扫描兜底。
            size := f.Length
            if IsObject(EmbeddedArchive.ZipTailInfo(f, size))
                return "ZIP"
            tailLen := size < 65557 ? size : 65557
            if tailLen >= 22
            {
                f.Seek(size - tailLen)
                buf := Buffer(tailLen)
                f.RawRead(buf, tailLen)
                loop tailLen - 3
                {
                    o := A_Index - 1
                    if (NumGet(buf, o, "UChar") = 0x50
                        && NumGet(buf, o + 1, "UChar") = 0x4B
                        && NumGet(buf, o + 2, "UChar") = 0x05
                        && NumGet(buf, o + 3, "UChar") = 0x06)
                    {
                        nTotal := NumGet(buf, o + 10, "UShort")
                        cdSize := NumGet(buf, o + 12, "UInt")
                        cdOff := NumGet(buf, o + 16, "UInt")
                        if (nTotal > 0 && cdSize > 0 && cdOff + cdSize <= size)
                            return "ZIP"
                    }
                }
            }
            ; Brotli 没有魔数，只能认扩展名
            if (ext = "br" || ext = "brotli")
                return "brotli"
            return ""
        }
        catch
            return ""
        finally
        {
            try f.Close()
        }
    }

    static IsArchiveFile(path)
    {
        if this.MagicFormat(path) != ""
            return true
        return IsObject(this.SfxInfo(path))
    }

    ; ---------- 自解压压缩包（PE 可执行文件 + 尾部内嵌归档） ----------
    ; 只把“PE 节区结束后的 overlay 起始处就是结构有效的 ZIP/RAR/7z，并一直延伸到
    ; 文件尾（或签名证书表之前）”的可执行文件当作自解压包，避免把普通程序/安装器里
    ; 偶然夹带的数据当成压缩包。
    static IsPeFile(path)
    {
        if !path || !FileExist(path) || DirExist(path)
            return false
        f := 0
        try
        {
            f := FileOpen(path, "r")
            if !f
                return false
            head := EmbeddedArchive.ReadAt(f, 0, 2)
            return head.len = 2 && NumGet(head.buf, 0, "UShort") = 0x5A4D
        }
        catch
            return false
        finally
        {
            if IsObject(f)
                try f.Close()
        }
    }

    static PeLayout(path)
    {
        if !path || !FileExist(path) || DirExist(path)
            return ""
        try size := FileGetSize(path)
        catch
            return ""
        if (size < 64)
            return ""
        f := 0
        try
        {
            f := FileOpen(path, "r")
            if !f
                return ""
            dos := EmbeddedArchive.ReadAt(f, 0, 64)
            if (dos.len < 64 || NumGet(dos.buf, 0, "UShort") != 0x5A4D)
                return ""
            peOff := NumGet(dos.buf, 0x3C, "UInt")
            if (peOff < 64 || peOff > size - 24)
                return ""
            pe := EmbeddedArchive.ReadAt(f, peOff, 24)
            if (pe.len < 24 || NumGet(pe.buf, 0, "UInt") != 0x00004550)
                return ""
            nsec := NumGet(pe.buf, 6, "UShort")
            optSize := NumGet(pe.buf, 20, "UShort")
            if (nsec < 1 || nsec > 96 || optSize < 2)
                return ""
            opt := EmbeddedArchive.ReadAt(f, peOff + 24, optSize)
            if (opt.len < optSize)
                return ""
            magic := NumGet(opt.buf, 0, "UShort")
            if (magic != 0x10B && magic != 0x20B)
                return ""
            secOff := peOff + 24 + optSize
            secBytes := nsec * 40
            if (secOff + secBytes > size)
                return ""
            secs := EmbeddedArchive.ReadAt(f, secOff, secBytes)
            if (secs.len < secBytes)
                return ""
            overlay := 0
            loop nsec
            {
                rawSize := NumGet(secs.buf, (A_Index - 1) * 40 + 16, "UInt")
                rawPtr := NumGet(secs.buf, (A_Index - 1) * 40 + 20, "UInt")
                if (rawSize && rawPtr + rawSize > overlay)
                    overlay := rawPtr + rawSize
            }
            if (overlay < 64 || overlay > size)
                return ""
            ; 带 Authenticode 签名的自解压包，证书表紧跟在归档之后；允许归档结束在证书前。
            endLimit := size
            dataDirOff := magic = 0x20B ? 112 : 96
            if (optSize >= dataDirOff + 40)
            {
                certOff := NumGet(opt.buf, dataDirOff + 32, "UInt")
                certSize := NumGet(opt.buf, dataDirOff + 36, "UInt")
                if (certOff > overlay && certOff < size && certSize > 0 && certOff + certSize <= size)
                    endLimit := certOff
            }
            return { size: size, overlay: overlay, endLimit: endLimit }
        }
        catch
            return ""
        finally
        {
            if IsObject(f)
                try f.Close()
        }
    }

    static ArchiveTypeAt(f, offset)
    {
        h := EmbeddedArchive.ReadAt(f, offset, 16)
        if (h.len < 8)
            return ""
        if NumGet(h.buf, 0, "UInt") = 0x04034B50
            return "zip"
        if EmbeddedArchive.Matches(h.buf, 0, [0x52, 0x61, 0x72, 0x21, 0x1A, 0x07, 0x00])
            return "rar4"
        if EmbeddedArchive.Matches(h.buf, 0, [0x52, 0x61, 0x72, 0x21, 0x1A, 0x07, 0x01, 0x00])
            return "rar5"
        if EmbeddedArchive.Matches(h.buf, 0, [0x37, 0x7A, 0xBC, 0xAF, 0x27, 0x1C])
            return "7z"
        return ""
    }

    ; 快速预判（供下载监视用）：只读 PE 头和 overlay 起始 16 字节，不扫描整个文件。
    static SfxCandidate(path)
    {
        layout := this.PeLayout(path)
        if !layout
            return false
        if (layout.overlay >= layout.endLimit - 23)
            return false
        f := 0
        try
        {
            f := FileOpen(path, "r")
            if !f
                return false
            return this.ArchiveTypeAt(f, layout.overlay) != ""
        }
        catch
            return false
        finally
        {
            if IsObject(f)
                try f.Close()
        }
    }

    ; 结构化确认自解压归档；返回与 EmbeddedArchive.Probe 同形的对象（额外带 sfx/sfxStub）。
    ; 只校验 overlay 起点，不做整文件扫描：正确 PE 的尾部归档就在 overlay 起始处。
    static SfxInfo(path)
    {
        layout := this.PeLayout(path)
        if !layout
            return ""
        if (layout.overlay >= layout.endLimit - 23)
            return ""
        f := 0
        try
        {
            f := FileOpen(path, "r")
            if !f
                return ""
            type := this.ArchiveTypeAt(f, layout.overlay)
            if !type
                return ""
            zipCache := { positions: [], map: Map(), tailDone: false, forwardDone: false }
            info := EmbeddedArchive.Confirm(f, layout.size, layout.overlay, type, zipCache)
            if !IsObject(info)
                return ""
            end := info.HasOwnProp("end") ? info.end : 0
            endKnown := !info.HasOwnProp("endKnown") || info.endKnown
            encrypted := info.HasOwnProp("encrypted") && info.encrypted
            if endKnown
            {
                if (end != layout.endLimit)
                    return ""
            }
            else if !encrypted
                return ""
            return { found: true, format: info.format, ext: info.ext, offset: layout.overlay
                , end: end, candidates: 1, damaged: 0, failure: "none"
                , encrypted: encrypted, endKnown: endKnown, cancelled: false, error: ""
                , sfx: true, sfxStub: this.SfxStubLabel(path, layout), layout: layout }
        }
        catch
            return ""
        finally
        {
            if IsObject(f)
                try f.Close()
        }
    }

    static SfxStubLabel(path, layout)
    {
        len := Min(layout.overlay, 2 * 1024 * 1024)
        if (len < 16)
            return "PE 自解压"
        f := 0
        try
        {
            f := FileOpen(path, "r")
            if !f
                return "PE 自解压"
            b := EmbeddedArchive.ReadAt(f, 0, len)
            if (b.len < 16)
                return "PE 自解压"
            if this.BufferContains(b.buf, b.len, "WinRAR") || this.BufferContainsWide(b.buf, b.len, "WinRAR SFX")
                return "WinRAR SFX"
            if this.BufferContains(b.buf, b.len, "7-Zip") || this.BufferContains(b.buf, b.len, "7zS.sfx")
                || this.BufferContains(b.buf, b.len, "7zCon.sfx")
                return "7-Zip SFX"
            if this.BufferContains(b.buf, b.len, "Bandizip")
                return "Bandizip SFX"
            return "PE 自解压"
        }
        catch
            return "PE 自解压"
        finally
        {
            if IsObject(f)
                try f.Close()
        }
    }

    static BufferContains(buf, len, text)
    {
        return this.BufferFind(buf, len, this.AsciiBytes(text))
    }

    static BufferContainsWide(buf, len, text)
    {
        bytes := []
        loop StrLen(text)
        {
            c := Ord(SubStr(text, A_Index, 1))
            bytes.Push(c & 0xFF, (c >> 8) & 0xFF)
        }
        return this.BufferFind(buf, len, bytes)
    }

    static AsciiBytes(text)
    {
        bytes := []
        loop StrLen(text)
            bytes.Push(Ord(SubStr(text, A_Index, 1)) & 0xFF)
        return bytes
    }

    static BufferFind(buf, len, bytes)
    {
        n := bytes.Length
        if (n < 1 || len < n)
            return false
        pos := 0
        first := bytes[1]
        loop
        {
            p := EmbeddedArchive.MemChr(buf, pos, len, first)
            if p < 0
                return false
            if (p + n <= len && EmbeddedArchive.Matches(buf, p, bytes))
                return true
            pos := p + 1
            if (pos > len - n)
                return false
        }
    }

    static ExpectedFormatForExt(ext)
    {
        ext := StrLower(ext)
        switch ext
        {
            case "zip", "apk", "jar", "ear", "war":
                return "ZIP"
            case "rar":
                return "RAR"
            case "7z":
                return "7z"
            case "tar":
                return "tar"
            case "gz", "gzip", "tgz":
                return "gzip"
            case "bz2", "bzip2", "tb2", "tbz", "tbz2":
                return "bzip2"
            case "xz", "txz":
                return "xz"
            case "cab":
                return "CAB"
            case "iso":
                return "ISO"
            case "zst", "zstd", "tzst", "tzstd":
                return "zstd"
            case "br", "brotli":
                return "brotli"
            case "lz4", "tlz4":
                return "lz4"
            case "lz5", "tlz5":
                return "lz5"
            case "liz", "tliz":
                return "lizard"
        }
        return ""
    }

    static FormatMatches(expected, format)
    {
        if !expected || !format
            return true
        if expected = "RAR"
            return format ~= "^RAR"
        return StrLower(expected) = StrLower(format)
    }

    ; ---------- 内嵌/隐藏压缩包探测 ----------
    ; 返回统一结构：{found, format, offset, end, endKnown, encrypted, candidates, damaged, failure, reason, native}
    ; 文件本身是完整原生包（偏移 0 且到文件尾）时 found=false（顶层会报告 isArchive/format/extensionMismatch），
    ; 非原生/带前缀或尾部数据时复用 EmbeddedArchive.Probe 扫描任意偏移。
    static ProbeEmbeddedInfo(path)
    {
        result := { found: false, format: "", offset: 0, end: 0, endKnown: true,
            encrypted: false, candidates: 0, damaged: 0, failure: "no-candidate",
            reason: "未发现内嵌压缩包", native: false }
        if !path || !FileExist(path) || DirExist(path)
            return result
        native := EmbeddedArchive.NativeAtZero(path)
        if native
        {
            result.native := true
            result.format := native.format
            result.offset := 0
            result.end := native.end
            result.endKnown := true
            result.failure := "none"
            result.reason := "文件本身是完整压缩包（偏移 0），未单独扫描内嵌包"
            return result
        }
        probe := EmbeddedArchive.Probe(path)
        result.candidates := probe.candidates
        result.damaged := probe.damaged
        result.failure := probe.failure
        result.encrypted := probe.encrypted
        result.endKnown := probe.HasOwnProp("endKnown") ? probe.endKnown : true
        if probe.found
        {
            result.found := true
            result.format := probe.format
            result.offset := probe.offset
            result.end := probe.end
            result.endKnown := probe.HasOwnProp("endKnown") ? probe.endKnown : true
            result.encrypted := probe.encrypted
            if result.endKnown
                result.reason := "发现内嵌/隐藏压缩包 " probe.format "（偏移 " probe.offset "，结束 " probe.end "）"
            else
                result.reason := "发现内嵌/隐藏压缩包 " probe.format "（偏移 " probe.offset "，结束位置未确认）"
            return result
        }
        if probe.failure = "damaged"
        {
            result.format := probe.format
            result.offset := probe.offset
            result.reason := "发现疑似内嵌压缩包头但结构损坏或截断（" probe.format " 偏移 " probe.offset "）"
        }
        else if probe.failure = "split-part"
        {
            result.failure := "split-part"
            result.reason := probe.HasOwnProp("reason") && probe.reason != ""
                ? probe.reason : "分卷不齐全，停止解压：缺少主卷或分卷已损坏（已跳过整文件内嵌扫描）"
            result.damaged := 1
        }
        else if probe.failure = "error"
        {
            result.reason := "内嵌扫描失败：" (probe.HasOwnProp("error") ? probe.error : "读取文件失败")
        }
        else if result.encrypted
        {
            result.reason := "发现加密的内嵌 RAR5 头（无法确认结束位置）"
        }
        return result
    }

    ; 原 SmartZip.ProbeEmbeddedArchive 的公共决策部分：是否需要走内嵌扫描、原生 0 偏移快路径、
    ; 扩展名伪装/压缩后缀时的返回语义与旧流程保持一致；日志和状态由 SmartZip 侧包装处理。
    static ProbeForExtraction(zip, path, part := -1, ext := "")
    {
        if DirExist(path) || !zip.embeddedAuto
            return { skip: true }
        if part != -1
            return { skip: true }
        ext := StrLower(ext)
        native := EmbeddedArchive.NativeAtZero(path)
        if !native && zip.IsArchiveExt(ext)
        {
            magic := EmbeddedArchive.NativeMagic(path)
            if magic && magic != "ZIP"
                return { skip: true, detectedFormat: magic }
        }
        if native
        {
            if zip.IsArchiveExt(ext)
                return { skip: true, detectedFormat: native.format }
            result := { found: true, format: native.format, ext: native.ext, offset: 0
                , end: native.end, candidates: 1, damaged: 0, failure: "none"
                , encrypted: native.HasOwnProp("encrypted") ? native.encrypted : false
                , endKnown: native.HasOwnProp("endKnown") ? native.endKnown : true, cancelled: false }
            return { result: result, detectedFormat: native.format }
        }
        ; 自解压可执行文件（PE + 尾部归档）只确认 overlay 处的归档，不整文件扫描；
        ; 解压时直接把原 .exe 交给 7-Zip（7-Zip 原生支持读取 SFX），无需切片复制。
        sfx := this.SfxInfo(path)
        if IsObject(sfx)
            return { result: sfx, detectedFormat: sfx.format }
        result := EmbeddedArchive.Probe(path, ObjBindMethod(zip, "EmbeddedScanCancelled"))
        return { result: result }
    }

    ; ---------- 列表读取 / 编码探测 / 嵌套条目 ----------
    ; 复用 ArchivePreview 的无头目录读取；按密码候选顺序尝试，不弹窗、不写预览缓存。
    static ReadListing(zip, target, detectCodePage := false)
    {
        preview := ArchivePreview(zip)
        attempts := [""], seen := Map()
        for p in zip.password
        {
            if p && !seen.Has(p)
                seen[p] := true, attempts.Push(p)
        }
        listing := 0, lastListing := 0, lastError := ""
        aliasInfo := 0
        try
        {
            ; 浏览器重命名的分卷主卷先建基名一致的临时别名，让 7-Zip 能正常读取完整目录。
            vol := this.Volumes(target)
            if vol.kind = "zip-split" && vol.HasOwnProp("zipBase") && vol.zipBase
            {
                SplitPath(target, &tname)
                tbase := RegExReplace(tname, "i)\.zip$", "")
                if StrLower(tbase) != StrLower(vol.zipBase)
                {
                    split := this.InspectSplit(target)
                    if split.isVolume && split.complete
                    {
                        aliasInfo := this.CreateSplitAlias(split, target)
                        if IsObject(aliasInfo)
                            target := aliasInfo.main
                    }
                }
            }
            for pw in attempts
            {
                curr := 0
                try curr := preview.ReadListingFor(target, pw, "", detectCodePage, 0)
                catch as err
                {
                    lastError := err.Message
                    continue
                }
                if curr
                    lastListing := curr
                if curr && curr.readable && !curr.locked
                {
                    listing := curr
                    break
                }
            }
            if !listing && lastListing
                listing := lastListing
        }
        finally
        {
            if IsObject(aliasInfo)
                try DirDelete(aliasInfo.dir, 1)
        }
        return { listing: listing, preview: preview, error: lastError }
    }

    static EncodingSummary(zip, read, requestedCodePage := "")
    {
        listing := read.listing
        preview := read.preview
        summary := { checked: true, readable: false, locked: false, encrypted: false, incomplete: false,
            garbled: false, codePage: requestedCodePage, detectedCodePage: "", recommendedCodePage: "",
            entries: 0, reason: "" }
        if !listing
        {
            summary.reason := read.error != "" ? read.error : "无法读取压缩包目录"
            return summary
        }
        summary.locked := listing.locked ? true : false
        summary.encrypted := listing.encrypted ? true : false
        summary.incomplete := listing.incomplete ? true : false
        if !listing.readable
        {
            summary.reason := listing.locked
                ? (zip.vaultLockedIssue ? "密码库已锁定，无可用密码" : "压缩包已加密，需要密码（可用 --password=... 或密码库）")
                : "无法读取压缩包目录（不是压缩包、格式不支持或文件已损坏）"
            return summary
        }
        if listing.locked
        {
            summary.reason := zip.vaultLockedIssue ? "密码库已锁定，无可用密码" : "压缩包已加密，需要密码（可用 --password=... 或密码库）"
            return summary
        }
        summary.readable := true
        stillGarbled := preview.HasGarbledNames(listing.root)
        autoFixed := preview.detectedCodePage != ""
        summary.garbled := stillGarbled || autoFixed
        summary.detectedCodePage := autoFixed ? preview.detectedCodePage : requestedCodePage
        if autoFixed
        {
            summary.recommendedCodePage := preview.detectedCodePage
            summary.reason := "检测到疑似 GBK 乱码文件名，已按 UTF-8 重试成功，建议使用 --code-page=" preview.detectedCodePage
        }
        else if stillGarbled
        {
            summary.reason := "列表仍含疑似 GBK 乱码文件名，可尝试其它 --code-page"
            if requestedCodePage = ""
                summary.reason := "检测到疑似 GBK 乱码文件名；未能通过 UTF-8 重试修复，可尝试其它 --code-page"
        }
        else
            summary.reason := "未发现疑似乱码文件名"
        summary.entries := listing.HasOwnProp("entries") ? listing.entries.Length : 0
        return summary
    }

    static NestedSummary(zip, read, limit := 200)
    {
        summary := { checked: true, readable: false, entries: [], count: 0, truncated: false, reason: "" }
        listing := read.listing
        if !listing
        {
            summary.reason := read.error != "" ? read.error : "无法读取压缩包目录"
            return summary
        }
        if !listing.readable || listing.locked
        {
            summary.reason := listing.locked
                ? (zip.vaultLockedIssue ? "密码库已锁定，无可用密码" : "压缩包已加密，需要密码（可用 --password=... 或密码库）")
                : "无法读取压缩包目录（不是压缩包、格式不支持或文件已损坏）"
            return summary
        }
        summary.readable := true
        entries := []
        for entry in listing.entries
        {
            if entry.folder
                continue
            SplitPath(entry.path, &name, , &ext)
            if !zip.IsArchiveExt(ext)
                continue
            if entries.Length >= limit
            {
                summary.truncated := true
                break
            }
            entries.Push({ path: entry.path, name: name, extension: StrLower(ext),
                size: entry.HasOwnProp("size") ? entry.size : 0,
                encrypted: entry.HasOwnProp("encrypted") ? entry.encrypted : false,
                formatHint: this.ExpectedFormatForExt(ext) })
        }
        summary.entries := entries
        summary.count := entries.Length
        summary.reason := summary.count ? ("发现 " summary.count " 个名称像压缩包的嵌套条目（仅按扩展名识别，未解包）") : "未发现名称像压缩包的嵌套条目"
        return summary
    }

    ; ---------- 完整性校验（与 t / CheckArchiveItem 共用） ----------
    static PrepareVerify(zip, path)
    {
        vol := this.Volumes(path)
        result := { path: path, name: "", ok: false, reason: "", warning: "",
            volumes: vol.volumes.Length, size: this.SetSize(vol),
            encrypted: false, corrupt: false, invalid: false, incomplete: false,
            missing: [], code: -1 }
        SplitPath(path, &resultName)
        result.name := resultName
        stop := ""
        if !vol.firstExists
        {
            result.reason := vol.missing.Length ? ("缺少分卷：" this.JoinNames(vol.missing)) : ("找不到第一卷：" this.FileName(vol.first))
            stop := "first-missing"
        }
        else if vol.missing.Length
        {
            result.reason := "缺少分卷：" this.JoinNames(vol.missing)
            stop := "missing"
        }
        else if vol.zero.Length
        {
            names := []
            for zp in vol.zero
                names.Push(this.FileName(zp))
            result.reason := "分卷为空（可能还没下载完整）：" this.JoinNames(names)
            stop := "zero"
        }
        else if !this.IsArchiveFile(vol.first)
        {
            result.reason := "不是可识别的压缩包（可能不是压缩包、文件头已损坏或还没下载完整）"
            stop := "not-archive"
        }
        return { result: result, vol: vol, stop: stop }
    }

    static TestIntegrity(zip, path, vol)
    {
        cancelled := zip.HasOwnProp("checkCancelled") && zip.checkCancelled
        info := zip.RunArchiveTest(vol.first, "")
        if !info.ok && info.encrypted && !cancelled
        {
            ; 加密包只试密码库里的候选；错密码通常很快失败，命中的才会完整测试。
            if zip.vaultProtected
                zip.EnsureTaskPasswordLibrary()
            tried := Map()
            for pass in zip.password
            {
                if !pass || tried.Has(pass)
                    continue
                tried[pass] := true
                if zip.HasOwnProp("checkCancelled") && zip.checkCancelled
                    break
                info := zip.RunArchiveTest(vol.first, pass)
                if info.ok || !info.encrypted
                    break
            }
        }
        return info
    }

    static ApplyVerifyInfo(zip, result, vol, info, cancelled := false)
    {
        if !info
            info := {}
        if !info.HasOwnProp("encrypted")
            info := { ok: false, code: -1, encrypted: false, incomplete: false, corrupt: false,
                invalid: false, warning: "", detail: "", missing: [] }
        result.encrypted := info.encrypted
        result.corrupt := info.corrupt
        result.invalid := info.invalid
        result.incomplete := info.incomplete
        result.warning := info.warning
        result.missing := info.missing
        result.code := info.code
        if cancelled
        {
            result.reason := "检查已取消"
            return result
        }
        if info.ok
        {
            result.ok := true
            result.warning := info.warning
            result.reason := ""
            return result
        }
        if info.missing.Length
            result.reason := "缺少分卷：" this.JoinNames(info.missing)
        else if info.incomplete
        {
            if vol.volumes.Length > 1
                result.reason := "分卷不完整，可能最后一卷还没下载完：" this.FileName(vol.volumes[vol.volumes.Length])
            else
                result.reason := "压缩包不完整，文件可能还没下载完或已被截断"
        }
        else if info.encrypted
            result.reason := zip.vaultLockedIssue ? "密码库已锁定，无可用密码" : "压缩包已加密，密码库中没有可用密码"
        else if info.corrupt
            result.reason := info.detail ? ("压缩包数据损坏（CRC 校验失败）：" info.detail) : "压缩包数据损坏（CRC 校验失败）"
        else if info.invalid
            result.reason := "无法读取压缩包（不是压缩包、格式不支持或文件头损坏）"
        else if info.warning
            result.reason := info.warning
        else
            result.reason := "检查失败（7-Zip 退出码 " info.code "）"
        return result
    }

    static VerifyItem(zip, path)
    {
        pre := this.PrepareVerify(zip, path)
        result := pre.result
        if pre.stop
            return result
        info := this.TestIntegrity(zip, path, pre.vol)
        cancelled := zip.HasOwnProp("checkCancelled") && zip.checkCancelled
        return this.ApplyVerifyInfo(zip, result, pre.vol, info, cancelled)
    }

    ; ---------- 解压空间与同名项预检 ----------
    static SpaceSummary(zip, path, targetDir := "")
    {
        summary := { checked: false, ok: false, enough: false, needBytes: 0, conflicts: 0,
            targetDir: "", targetFreeBytes: 0, tempDir: A_Temp, tempFreeBytes: 0, reason: "" }
        if !path || !FileExist(path) || DirExist(path)
        {
            summary.reason := "路径不存在或不是文件"
            return summary
        }
        target := targetDir ? targetDir : A_WorkingDir
        summary.targetDir := target
        if SubStr(target, 1, 2) = "\\"
        {
            summary.reason := "UNC 路径无法查询剩余空间"
            return summary
        }
        acc := { size: 0, names: Map() }
        cmd := QuoteArg(zip.7z) " l -slt " QuoteArg("-p") " " QuoteArg(path)
        try
            zip.RunCmd(cmd, "CP0", (n, line) => zip.PrecheckScan(acc, line))
        catch as err
        {
            summary.reason := "无法估算解压大小：" err.Message
            return summary
        }
        if acc.size <= 0
        {
            summary.reason := "未获取到解压后大小（可能为空包、无法读取或需要密码）"
            return summary
        }
        targetDrive := SubStr(target, 1, 2)
        tempDrive := SubStr(A_Temp, 1, 2)
        freeTarget := DriveGetSpaceFree(targetDrive)
        freeTemp := DriveGetSpaceFree(tempDrive)
        conflicts := 0
        for name, _ in acc.names
            if name != "" && (FileExist(target "\" name) || DirExist(target "\" name))
                conflicts++
        summary.checked := true
        summary.ok := true
        summary.needBytes := acc.size
        summary.conflicts := conflicts
        summary.targetFreeBytes := freeTarget * 1024 * 1024
        summary.tempFreeBytes := freeTemp * 1024 * 1024
        summary.enough := summary.targetFreeBytes >= acc.size * 1.02 && summary.tempFreeBytes >= acc.size * 1.02
        if !summary.enough
            summary.reason := "磁盘空间可能不足（目标盘或临时盘剩余空间小于预计解压大小的 1.02 倍）"
        return summary
    }

    ; ---------- 统一单路径检测入口（供 detect 命令使用） ----------
    static Detect(path, zip, opts := "")
    {
        if !IsObject(opts)
            opts := {}
        wantVerify := opts.HasOwnProp("verify") && opts.verify
        wantEncoding := opts.HasOwnProp("encoding") && opts.encoding
        wantPrecheck := opts.HasOwnProp("precheck") && opts.precheck
        wantDeep := opts.HasOwnProp("deep") && opts.deep
        precheckDir := opts.HasOwnProp("precheckDir") ? opts.precheckDir : ""
        requestedCodePage := opts.HasOwnProp("codePage") ? opts.codePage : ""

        SplitPath(path, &name, , &ext)
        ; split/embedded 在目录、不存在、不可读等提前返回路径上也必须是完整对象，
        ; 否则 BuildDetectItemJson 访问 split.isVolume 会对整数报错、拿不到 JSON。
        emptySplit := { isVolume: false, complete: false, completeKnown: false, kind: "single",
            first: path, firstExists: false, presentVolumes: 0, expectedVolumes: -1, expectedKnown: false,
            missing: [], zero: [], reason: "", contentFormat: "", headerEncrypted: false, needsMoreVolumes: false }
        emptyEmbedded := { found: false, format: "", offset: 0, end: 0, endKnown: true, encrypted: false,
            candidates: 0, damaged: 0, failure: "no-candidate", reason: "未检测内嵌压缩包", native: false }
        item := { status: "ok", path: path, name: name, exists: false, isDirectory: false,
            size: 0, mtime: "", extension: StrLower(ext),
            extensionLooksArchive: false, extensionMismatch: false, renamed: false, fakeExtension: false,
            isArchive: false, format: "", sfx: false, sfxStub: "", split: emptySplit, embedded: emptyEmbedded,
            verify: 0, encoding: 0, precheck: 0, nested: 0, reason: "", errors: [] }

        if DirExist(path)
        {
            item.exists := true
            item.isDirectory := true
            item.status := "failed"
            item.reason := "仅支持检测文件路径（输入是文件夹）"
            item.errors.Push({ path: path, message: item.reason })
            return item
        }
        if !FileExist(path)
        {
            item.status := "failed"
            item.reason := "文件不存在"
            item.errors.Push({ path: path, message: item.reason })
            return item
        }
        item.exists := true
        try item.size := FileGetSize(path)
        catch as err
        {
            item.status := "failed"
            item.reason := "无法读取文件大小：" err.Message
            item.errors.Push({ path: path, message: item.reason })
            return item
        }
        try
        {
            mtimeRaw := FileGetTime(path, "M")
            item.mtime := mtimeRaw != "" ? FormatTime(mtimeRaw, "yyyy-MM-dd HH:mm:ss") : ""
        }
        catch
            item.mtime := ""
        readable := false
        try
        {
            f := FileOpen(path, "r")
            if f
                readable := true, f.Close()
        }
        catch
            readable := false
        if !readable
        {
            item.status := "failed"
            item.reason := "无法读取文件（权限不足、被占用或 IO 错误）"
            item.errors.Push({ path: path, message: item.reason })
            return item
        }

        item.extensionLooksArchive := zip.IsArchiveExt(ext)
        native := EmbeddedArchive.NativeAtZero(path)
        magicFormat := this.MagicFormat(path)

        splitRaw := this.InspectSplit(path, zip)
        ; 显式分卷扩展名但头部不是有效本地文件头/主卷结构：按缺主卷/损坏分卷处理，
        ; 不等同于可启动的完整分卷（例如损坏的 .partN.rar / .7z.001）。孤儿 .z01 等已在
        ; Volumes/InspectSplit 报缺卷的保持原缺卷原因；原生完整压缩包（改后缀 zip）不受影响。
        splitReject := this.SplitPartRejectInfo(path)
        ; 仅对分卷组第一卷（单卷组即自身）校验头部；后续卷是数据续段，本来就不是本地文件头。
        if splitRaw.isVolume && splitRaw.complete && IsObject(splitReject) && !IsObject(native)
            && splitRaw.first && StrLower(path) = StrLower(splitRaw.first)
        {
            splitRaw.complete := false
            splitRaw.reason := splitReject.reason
        }
        vol := splitRaw.vol
        isVol := splitRaw.isVolume ? true : false
        expectedVolumes := -1
        if isVol
        {
            if splitRaw.missing.Length && !this.HasName(splitRaw.missing, "其余分卷")
                expectedVolumes := vol.volumes.Length + splitRaw.missing.Length
            else if splitRaw.complete
                expectedVolumes := vol.volumes.Length
        }
        content := splitRaw.content
        item.split := { isVolume: isVol, complete: splitRaw.complete, completeKnown: isVol,
            kind: splitRaw.kind, first: splitRaw.first, firstExists: splitRaw.firstExists,
            presentVolumes: vol.volumes.Length, expectedVolumes: expectedVolumes,
            expectedKnown: expectedVolumes >= 0, missing: splitRaw.missing, zero: splitRaw.zero,
            reason: splitRaw.reason, contentFormat: content.HasOwnProp("format") ? content.format : "",
            headerEncrypted: content.HasOwnProp("headerEncrypted") ? content.headerEncrypted : false,
            needsMoreVolumes: content.HasOwnProp("needsMoreVolumes") ? content.needsMoreVolumes : false }

        sfxInfo := ""
        if isVol
        {
            item.embedded := { found: false, format: "", offset: 0, end: 0, endKnown: true,
                encrypted: false, candidates: 0, damaged: 0, failure: "skipped-volume",
                reason: "分卷成员按整组处理，未单独扫描单卷内嵌压缩包", native: false }
        }
        else if IsObject(native)
        {
            nativeEndKnown := !native.HasOwnProp("endKnown") || native.endKnown
            item.embedded := { found: false, format: native.format, offset: 0, end: native.end,
                endKnown: nativeEndKnown, encrypted: native.HasOwnProp("encrypted") ? native.encrypted : false,
                candidates: 0, damaged: 0, failure: "none",
                reason: "文件本身是完整压缩包（偏移 0），无额外内嵌压缩包", native: true }
        }
        else if IsObject(splitReject)
        {
            ; 缺主卷/损坏的分卷直接返回快速结果，不走整文件内嵌扫描（大文件慢扫）。
            item.embedded := { found: false, format: "", offset: 0, end: 0, endKnown: true,
                encrypted: false, candidates: 0, damaged: 1, failure: "split-part",
                reason: splitReject.reason, native: false }
        }
        else
        {
            sfxInfo := this.SfxInfo(path)
            if IsObject(sfxInfo)
                item.embedded := { found: true, format: sfxInfo.format, offset: sfxInfo.offset,
                    end: sfxInfo.end, endKnown: sfxInfo.endKnown, encrypted: sfxInfo.encrypted,
                    candidates: sfxInfo.candidates, damaged: sfxInfo.damaged, failure: sfxInfo.failure,
                    reason: "发现自解压压缩包 " sfxInfo.format "（偏移 " sfxInfo.offset
                        . (sfxInfo.endKnown ? "，结束 " sfxInfo.end : "，结束位置未确认") "）",
                    native: false }
            else
                item.embedded := this.ProbeEmbeddedInfo(path)
        }

        isSfx := IsObject(sfxInfo)
        ; ZIP 分卷主卷（.zip 末卷）文件头是数据区，MagicFormat 可能认不出；内容分卷标记已确认时同样算可识别压缩包。
        splitContentDetected := content.HasOwnProp("detected") && content.detected
            && content.HasOwnProp("format") && content.format != ""
        isArchive := (magicFormat != "") || isSfx || (isVol && splitContentDetected)
        if isSfx
            format := sfxInfo.format
        else if IsObject(native)
            format := native.format
        else if magicFormat != ""
            format := magicFormat
        else if (isVol && splitContentDetected)
            format := content.format
        else
            format := ""
        item.isArchive := isArchive
        item.format := format
        item.sfx := isSfx
        if isSfx
            item.sfxStub := sfxInfo.sfxStub
        expectedFormat := this.ExpectedFormatForExt(ext)
        extLow := StrLower(ext)
        if isSfx && (extLow = "exe" || extLow = "com" || extLow = "scr")
        {
            ; .exe/.com/.scr 本身就是自解压包的正常后缀，不算改错后缀。
            item.extensionMismatch := false
            item.renamed := false
            item.fakeExtension := false
        }
        else
        {
            if isArchive
            {
                if !item.extensionLooksArchive
                    item.extensionMismatch := true
                else if expectedFormat != "" && !this.FormatMatches(expectedFormat, format)
                    item.extensionMismatch := true
            }
            else if item.extensionLooksArchive
                item.extensionMismatch := true
            item.renamed := isArchive && !item.extensionLooksArchive
            item.fakeExtension := !isArchive && item.extensionLooksArchive
        }

        status := "ok"
        reason := ""
        if isVol
        {
            if !splitRaw.complete
            {
                status := "partial"
                reason := splitRaw.reason
                item.errors.Push({ path: splitRaw.first ? splitRaw.first : path, message: reason })
            }
            else
                reason := "分卷齐全（" vol.volumes.Length " 卷，格式 " (format ? format : (item.embedded.format ? item.embedded.format : "未知")) "）"
        }
        else if isSfx
        {
            reason := "自解压压缩包（" sfxInfo.sfxStub "，内嵌 " format "，偏移 " sfxInfo.offset
                . (sfxInfo.endKnown ? "，结束 " sfxInfo.end : "，结束位置未确认") "）"
            if item.extensionMismatch
                reason .= "；后缀 ." item.extension " 与内容不符"
        }
        else if item.embedded.found
        {
            reason := (isArchive ? "压缩包（格式 " format "）" : "未直接识别为压缩包")
                . "；发现内嵌/隐藏压缩包 " item.embedded.format "（偏移 " item.embedded.offset
                . (item.embedded.endKnown ? "，结束 " item.embedded.end : "，结束位置未确认") "）"
            if item.extensionMismatch
                reason .= "；后缀 ." item.extension " 与内容不符"
        }
        else if item.embedded.failure = "damaged"
        {
            status := "partial"
            reason := item.embedded.reason
            item.errors.Push({ path: path, message: reason })
        }
        else if item.embedded.failure = "split-part"
        {
            status := "partial"
            reason := item.embedded.reason
            item.errors.Push({ path: path, message: reason })
        }
        else if isArchive
        {
            reason := "压缩包（格式 " format "）"
            if item.extensionMismatch
                reason .= "；后缀 ." item.extension " 与真实格式不一致"
        }
        else if item.extensionLooksArchive
            reason := "后缀 ." item.extension " 像压缩包，但内容不是可识别的压缩包"
        else
            reason := "未识别为压缩包，未发现内嵌压缩包"

        read := 0
        if wantEncoding || wantDeep
        {
            listingTarget := (isVol && vol.firstExists) ? vol.first : ((splitRaw.firstExists && splitRaw.first) ? splitRaw.first : path)
            read := this.ReadListing(zip, listingTarget, wantEncoding ? true : false)
            if wantEncoding
                item.encoding := this.EncodingSummary(zip, read, requestedCodePage)
            if wantDeep
                item.nested := this.NestedSummary(zip, read)
        }

        if wantVerify
        {
            verify := this.VerifyItem(zip, path)
            item.verify := verify
            if !verify.ok
            {
                if status = "ok"
                    status := "partial"
                if reason = "" || isVol
                    reason := verify.reason
                item.errors.Push({ path: path, message: verify.reason })
            }
        }

        if wantPrecheck
        {
            archivePath := (splitRaw.firstExists && splitRaw.first) ? splitRaw.first : path
            summary := this.SpaceSummary(zip, archivePath, precheckDir)
            item.precheck := summary
            if summary.checked && !summary.enough
            {
                if status = "ok"
                    status := "partial"
                if reason = "" || isVol
                    reason := summary.reason
                item.errors.Push({ path: path, message: summary.reason })
            }
        }

        item.status := status
        item.reason := reason
        return item
    }
}
