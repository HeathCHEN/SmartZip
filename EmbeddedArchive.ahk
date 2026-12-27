; 内嵌/伪装压缩包探测：按块扫描任意偏移，识别并确认 ZIP / RAR4 / RAR5 / 7z。
; 只依赖 AutoHotkey 内置能力，不读 ini、不调 UI，方便用 tools\test-embedded.ahk 单独测试。
;
; 设计要点：
; - 按 1 MB 分块读取，块间留 15 字节重叠，所以任意偏移的签名都能扫到，且不会整文件读入内存。
; - 字节搜索用 msvcrt 的 memchr，避免在 AHK 里逐字节循环拖慢大文件。
; - 每个候选都做结构确认，而不是只看几个魔数字节：
;     ZIP  = 本地文件头 + EOCD/中央目录交叉校验（含 ZIP64）；
;     RAR4 = 标记 + 主头/文件头/END 头，逐个头校验 CRC16；
;     RAR5 = 标记 + 块头 CRC32 + vint 长度链，直到 END 块；
;     7z   = 32 字节起始头 CRC32 + 下一个头 CRC32。
;   普通 MP4/PDF 里即使偶然出现签名字节，也会在结构确认时被排除。
class EmbeddedArchive
{
    static ChunkSize := 1048576
    static SignatureOverlap := 15
    static MaxCandidates := 20000
    static MaxHeader := 4194304
    static SliceChunk := 1048576
    static LastSliceError := ""
    ; 大文件尾部 ZIP 快路径阈值：小于该值的文件仍走完整签名扫描，保持候选计数等旧语义不变。
    static FastTailZipMinSize := 8388608

    ; 返回对象（始终返回，便于报告失败分类）：
    ; { found, format, offset, end, candidates, damaged, failure, encrypted, cancelled }
    ;   found      = 是否找到结构确认通过的内嵌包；
    ;   offset/end = 0 起算的绝对字节位置，end 不含在切片内；
    ;   candidates = 结构确认通过的有效候选数（多个时取文件顺序第一个）；
    ;   damaged    = 有可信文件头、但结构确认失败的候选数；
    ;   failure    = "none" | "no-candidate" | "damaged" | "cancelled"（缺密码在解压阶段补充）；
    ;   encrypted  = 是否识别到通过校验的 RAR5 加密头；
    ;   cancelled  = 扫描/切片是否被取消回调中断。
    ; progress 为可选回调 progress(doneBytes, totalBytes)，每个扫描块报告一次真实已读字节；
    ; 不传时行为与旧版完全一致。
    static Probe(path, cancel := 0, progress := 0)
    {
        result := { found: false, format: "", ext: "", offset: 0, end: 0, candidates: 0, damaged: 0
            , failure: "no-candidate", encrypted: false, cancelled: false, endKnown: true, error: "", reason: "" }
        if !path || !FileExist(path) || DirExist(path)
            return result
        try size := FileGetSize(path)
        catch as err
        {
            result.failure := "error", result.error := err.Message
            return result
        }
        if (size < 24)
            return result

        f := 0
        try
        {
            f := FileOpen(path, "r")
            if !f
            {
                result.failure := "error", result.error := "无法打开文件"
                return result
            }

            ; 取消回调在进入任何快路径前先检查一次，避免大文件快路径跳过取消。
            if IsObject(cancel) && cancel.Call()
            {
                result.failure := "cancelled", result.cancelled := true
                return result
            }
            ; 明显是分卷扩展名但头部不是有效本地文件头/主卷结构（例如 .z01 以 PK\x07\x08
            ; 数据描述符开头、或损坏分卷）：快速返回缺主卷/损坏结果，不对大文件做整文件内嵌扫描。
            reject := this.SplitPartRejectInfo(path, f, size)
            if IsObject(reject)
            {
                result.failure := "split-part"
                result.format := reject.format
                result.offset := 0
                result.splitPart := reject.kind
                result.reason := reject.reason
                return result
            }
            ; 大文件先走 ZIP 尾部索引快路径（MP4+ZIP / PNG+ZIP 等复合包），不用整文件扫签名。
            ; 只有尾部 EOCD/ZIP64 结构、中央目录和本地头都通过校验时才命中；否则回退完整扫描。
            if (size >= this.FastTailZipMinSize)
            {
                fast := this.FastTailZip(f, size)
                if IsObject(fast)
                    return fast
            }

            candidates := []
            base := 0
            while (base < size)
            {
                ; 每块检查一次取消，配合下层的分块读取保证大文件也能及时退出。
                if IsObject(cancel) && cancel.Call()
                {
                    result.failure := "cancelled", result.cancelled := true
                    return result
                }
                want := Min(this.ChunkSize + this.SignatureOverlap, size - base)
                if (want < 8)
                    break
                chunk := this.ReadAt(f, base, want)
                if (chunk.len < 8)
                    break
                this.CollectCandidates(chunk.buf, chunk.len, base, candidates)
                if IsObject(progress)
                    progress.Call(Min(base + chunk.len, size), size)
                if (candidates.Length >= this.MaxCandidates)
                    break
                base += this.ChunkSize
            }

            if !candidates.Length
                return result
            this.SortCandidates(candidates)

            firstValid := ""
            firstDamaged := ""
            validCount := 0
            damagedCount := 0
            lastOffset := -1
            ; ZIP 的 EOCD 位置只缓存一次，避免每个伪候选都把文件从头扫到尾。
            zipCache := { positions: [], map: Map(), tailDone: false, forwardDone: false }
            for item in candidates
            {
                if IsObject(cancel) && cancel.Call()
                {
                    result.failure := "cancelled", result.cancelled := true
                    return result
                }
                if (item.offset = lastOffset)
                    continue
                lastOffset := item.offset
                info := this.Confirm(f, size, item.offset, item.type, zipCache)
                if info
                {
                    validCount++
                    if !firstValid
                        firstValid := info
                }
                else if this.QuickCheck(f, size, item.offset, item.type)
                {
                    damagedCount++
                    if (item.type = "rar5" && this.Rar5HeaderType(f, size, item.offset) = 4)
                        result.encrypted := true
                    if !firstDamaged
                        firstDamaged := { offset: item.offset, type: item.type }
                }
            }

            if firstValid
                return { found: true, format: firstValid.format, ext: firstValid.ext, offset: firstValid.offset
                    , end: firstValid.end, candidates: validCount, damaged: damagedCount, failure: "none"
                    , encrypted: firstValid.HasOwnProp("encrypted") ? firstValid.encrypted : false
                    , endKnown: firstValid.HasOwnProp("endKnown") ? firstValid.endKnown : true, cancelled: false }

            result.damaged := damagedCount
            if (damagedCount > 0 && firstDamaged)
            {
                result.failure := "damaged"
                result.format := this.Label(firstDamaged.type)
                result.offset := firstDamaged.offset
            }
            return result
        }
        catch as err
        {
            result.failure := "error", result.error := err.Message
            return result
        }
        finally
        {
            if IsObject(f)
                try f.Close()
        }
    }

    ; 只判断“像不像该格式的文件头”，用于区分“结构损坏/截断”和“无候选”：
    ; 通过这里但 Confirm 失败，就算一个可疑候选（damaged）。
    static QuickCheck(f, size, offset, type)
    {
        switch type
        {
            case "zip": return this.ZipHeaderOk(f, size, offset)
            case "rar4": return this.Rar4HeadOk(f, size, offset)
            case "rar5": return this.Rar5HeadOk(f, size, offset)
            case "7z": return this.SevenZipHeadOk(f, size, offset)
        }
        return false
    }

    static Label(type)
    {
        switch StrLower(type)
        {
            case "zip": return "ZIP"
            case "rar4": return "RAR4"
            case "rar5": return "RAR5"
            case "7z": return "7z"
        }
        return ""
    }

    ; 0 偏移“原生整包”快路径：整个文件就是某格式的完整压缩包时，直接交给 7-Zip，
    ; 不做整文件签名扫描。判断仍是结构确认（不是看后缀），所以：
    ; - 后缀与真实格式不一致也能识别（返回真实 format）；
    ; - 尾部还有数据（end != size）或 RAR5 -hp（endKnown=false）时返回 ""，
    ;   交给上层 Probe() 按“内嵌包”处理（切片或保留未知结束位置）；
    ; - ZIP 仍要求尾部 64 KB 内有合法 EOCD（与旧快路径一致），这样 ZIP64 普通字段
    ;   未置满、尾部带数据等情况继续走 Probe()，保持旧版的偏移报告语义。
    ; 返回 Confirm* 的结果对象，非原生返回 ""。
    static NativeAtZero(path)
    {
        if !path || !FileExist(path) || DirExist(path)
            return ""
        try size := FileGetSize(path)
        catch
            return ""
        if (size < 24)
            return ""
        f := 0
        try
        {
            f := FileOpen(path, "r")
            if !f
                return ""
            head := this.ReadAt(f, 0, 8)
            if (head.len < 8)
                return ""
            info := ""
            if (NumGet(head.buf, 0, "UInt") = 0x04034B50)
            {
                ; 直接做完整结构确认，不要再用“EOCD - 中央目录 - 偏移”推起点：
                ; ZIP64 在中央目录和普通 EOCD 之间还有 56B ZIP64 EOCD + 20B 定位器，
                ; 那个公式会得到错误的起点，把合法的大 ZIP 误送进全文件扫描。
                ; ConfirmZip 的尾部 64 KB 快查本身就能处理 ZIP64。
                info := this.ConfirmZip(f, size, 0, { positions: [], map: Map(), tailDone: false, forwardDone: false })
            }
            else if this.Matches(head.buf, 0, [0x52, 0x61, 0x72, 0x21, 0x1A, 0x07, 0x00])
                info := this.ConfirmRar4(f, size, 0)
            else if this.Matches(head.buf, 0, [0x52, 0x61, 0x72, 0x21, 0x1A, 0x07, 0x01])
                info := this.ConfirmRar5(f, size, 0)
            else if this.Matches(head.buf, 0, [0x37, 0x7A, 0xBC, 0xAF, 0x27, 0x1C])
                info := this.Confirm7z(f, size, 0)
        }
        catch
            return ""
        finally
        {
            if IsObject(f)
                try f.Close()
        }
        if !info
            return ""
        if (info.end != size)
            return ""
        if (info.HasOwnProp("endKnown") && !info.endKnown)
        {
            ; RAR5 头加密（-hp）无法读取 END 头确认结束位置，但偏移 0 的魔数/加密头已通过
            ; 结构确认，整个文件就是这一个原生包；按原生包处理，不再整文件扫描当“内嵌偏移 0”。
            if !(info.HasOwnProp("encrypted") && info.encrypted && info.format = "RAR5" && info.end = size)
                return ""
        }
        return info
    }

    ; 只看 0 偏移的格式魔数（不做结构确认），用于“压缩后缀 + 0 偏移魔数”的
    ; 旧快路径：确认函数对少见的合法变体过于严格时，仍直接交给 7-Zip，避免整文件扫描。
    static NativeMagic(path)
    {
        if !path || !FileExist(path) || DirExist(path)
            return ""
        f := 0
        try
        {
            f := FileOpen(path, "r")
            if !f
                return ""
            head := this.ReadAt(f, 0, 8)
            if (head.len < 8)
                return ""
            if (NumGet(head.buf, 0, "UInt") = 0x04034B50)
                return "ZIP"
            if this.Matches(head.buf, 0, [0x52, 0x61, 0x72, 0x21, 0x1A, 0x07, 0x00])
                return "RAR4"
            if this.Matches(head.buf, 0, [0x52, 0x61, 0x72, 0x21, 0x1A, 0x07, 0x01])
                return "RAR5"
            if this.Matches(head.buf, 0, [0x37, 0x7A, 0xBC, 0xAF, 0x27, 0x1C])
                return "7z"
            return ""
        }
        catch
            return ""
        finally
        {
            if IsObject(f)
                try f.Close()
        }
    }

    ; 把 [offset, end) 复制到 dest，供现有 7-Zip 流程按普通压缩包读取。
    ; cancel 是可选的取消回调，每 1 MB 检查一次，取消时返回 false 且不留下半个切片。
    ; progress 为可选回调 progress(doneBytes, totalBytes)，用于显示真实复制字节。
    static Slice(path, offset, end, dest, cancel := 0, progress := 0)
    {
        this.LastSliceError := ""
        try size := FileGetSize(path)
        catch as err
        {
            this.LastSliceError := err.Message
            return false
        }
        if (offset < 0 || end <= offset || end > size)
        {
            this.LastSliceError := "切片范围无效"
            return false
        }

        src := 0
        dst := 0
        try
        {
            src := FileOpen(path, "r")
            if !src
            {
                this.LastSliceError := "无法打开源文件"
                return false
            }
            dst := FileOpen(dest, "w")
            if !dst
            {
                this.LastSliceError := "无法创建切片文件"
                return false
            }
            src.Seek(offset)
            remaining := end - offset
            buf := Buffer(this.SliceChunk)
            while (remaining > 0)
            {
                if IsObject(cancel) && cancel.Call()
                {
                    this.LastSliceError := "已取消"
                    return false
                }
                want := Min(this.SliceChunk, remaining)
                got := src.RawRead(buf, want)
                if (got < 1)
                {
                    this.LastSliceError := "读取源文件失败"
                    return false
                }
                dst.RawWrite(buf, got)
                remaining -= got
                if IsObject(progress)
                    progress.Call(end - offset - remaining, end - offset)
            }
            return true
        }
        catch as err
        {
            ; 保留底层 OSError/权限/磁盘错误的原始信息和错误码。
            this.LastSliceError := err.Message
            return false
        }
        finally
        {
            if IsObject(src)
                try src.Close()
            if IsObject(dst)
                try dst.Close()
        }
    }

    ; ---------- 候选收集 ----------

    static CollectCandidates(buf, len, base, list)
    {
        ; ZIP 本地文件头 50 4B 03 04
        p := 0
        while (p >= 0)
        {
            p := this.MemChr(buf, p, len, 0x50)
            if (p < 0)
                break
            if (p + 4 <= len && p < this.ChunkSize && NumGet(buf, p, "UInt") = 0x04034B50)
                list.Push({ offset: base + p, type: "zip" })
            p++
        }

        ; RAR 标记 52 61 72 21 1A 07，第 7 字节区分 RAR4(00)/RAR5(01 00)
        p := 0
        while (p >= 0)
        {
            p := this.MemChr(buf, p, len, 0x52)
            if (p < 0)
                break
            if (p + 8 <= len && p < this.ChunkSize
                && NumGet(buf, p + 1, "UChar") = 0x61
                && NumGet(buf, p + 2, "UChar") = 0x72
                && NumGet(buf, p + 3, "UChar") = 0x21
                && NumGet(buf, p + 4, "UChar") = 0x1A
                && NumGet(buf, p + 5, "UChar") = 0x07)
            {
                if (NumGet(buf, p + 6, "UChar") = 0x00)
                    list.Push({ offset: base + p, type: "rar4" })
                else if (NumGet(buf, p + 6, "UChar") = 0x01 && NumGet(buf, p + 7, "UChar") = 0x00)
                    list.Push({ offset: base + p, type: "rar5" })
            }
            p++
        }

        ; 7z 标记 37 7A BC AF 27 1C
        p := 0
        while (p >= 0)
        {
            p := this.MemChr(buf, p, len, 0x37)
            if (p < 0)
                break
            if (p + 6 <= len && p < this.ChunkSize
                && NumGet(buf, p + 1, "UChar") = 0x7A
                && NumGet(buf, p + 2, "UChar") = 0xBC
                && NumGet(buf, p + 3, "UChar") = 0xAF
                && NumGet(buf, p + 4, "UChar") = 0x27
                && NumGet(buf, p + 5, "UChar") = 0x1C)
                list.Push({ offset: base + p, type: "7z" })
            p++
        }
    }

    static MemChr(buf, start, len, byte)
    {
        if (start < 0 || start >= len)
            return -1
        p := DllCall("msvcrt\memchr", "Ptr", buf.Ptr + start, "Int", byte, "UInt", len - start, "Ptr")
        return p ? p - buf.Ptr : -1
    }

    static SortCandidates(list)
    {
        i := 2
        while (i <= list.Length)
        {
            item := list[i]
            j := i - 1
            while (j >= 1 && list[j].offset > item.offset)
            {
                list[j + 1] := list[j]
                j--
            }
            list[j + 1] := item
            i++
        }
    }

    ; ---------- 格式确认 ----------

    static Confirm(f, size, offset, type, zipCache := "")
    {
        switch type
        {
            case "zip": return this.ConfirmZip(f, size, offset, zipCache)
            case "rar4": return this.ConfirmRar4(f, size, offset)
            case "rar5": return this.ConfirmRar5(f, size, offset)
            case "7z": return this.Confirm7z(f, size, offset)
        }
        return ""
    }

    static ConfirmZip(f, size, offset, zipCache := "")
    {
        if !this.ZipHeaderOk(f, size, offset)
            return ""
        eocd := this.FindZipEocd(f, size, offset, zipCache)
        if !eocd
            return ""
        return { format: "ZIP", ext: "zip", offset: offset, end: eocd.end }
    }

    static ZipHeaderOk(f, size, offset)
    {
        if (offset + 30 > size)
            return false
        h := this.ReadAt(f, offset, 30)
        if (h.len != 30 || NumGet(h.buf, 0, "UInt") != 0x04034B50)
            return false
        version := NumGet(h.buf, 4, "UShort")
        flags := NumGet(h.buf, 6, "UShort")
        method := NumGet(h.buf, 8, "UShort")
        nameLen := NumGet(h.buf, 26, "UShort")
        extraLen := NumGet(h.buf, 28, "UShort")
        ; 明显不合法的头直接排除，避免在普通文件里逐字节试探 EOCD。
        if (version > 63 || (flags & 0xE000) || method > 99)
            return false
        if (nameLen < 1 || nameLen > 4096 || extraLen > 4096)
            return false
        if (offset + 30 + nameLen + extraLen > size)
            return false
        name := this.ReadAt(f, offset + 30, nameLen)
        return name.len = nameLen && this.ValidZipName(name.buf, nameLen)
    }

    static ValidZipName(buf, len)
    {
        seen := 0
        i := 0
        while (i < len)
        {
            b := NumGet(buf, i, "UChar")
            if (b = 0)
                return false
            if (b < 0x20 && b != 0x09)
                return false
            seen++
            i++
        }
        return seen > 0
    }

    ; EOCD 位置按文件缓存一次：先看尾部 64 KB；不匹配时只做一次全文件分块补齐，
    ; 之后所有 ZIP 候选都复用同一份位置表，不会为每个伪候选重复顺序读整个文件。
    static FindZipEocd(f, size, start, cache := "")
    {
        if !IsObject(cache)
            cache := { positions: [], map: Map(), tailDone: false, forwardDone: false }

        if !cache.tailDone
        {
            cache.tailDone := true
            tailLen := Min(size, 65557)
            if (tailLen >= 22)
            {
                tailBase := size - tailLen
                tail := this.ReadAt(f, tailBase, tailLen)
                if (tail.len = tailLen)
                {
                    i := tailLen - 22
                    while (i >= 0)
                    {
                        if (NumGet(tail.buf, i, "UInt") = 0x06054B50)
                            this.AddZipEocdPosition(cache, tailBase + i)
                        i--
                    }
                }
            }
        }

        result := this.ValidateCachedZipEocds(f, size, start, cache)
        if result
            return result

        if !cache.forwardDone
        {
            cache.forwardDone := true
            pos := 0
            while (pos < size)
            {
                want := Min(this.ChunkSize + 3, size - pos)
                if (want < 4)
                    break
                chunk := this.ReadAt(f, pos, want)
                if (chunk.len < 4)
                    break
                p := 0
                while (p >= 0)
                {
                    p := this.MemChr(chunk.buf, p, chunk.len, 0x50)
                    if (p < 0)
                        break
                    if (p + 4 <= chunk.len && NumGet(chunk.buf, p, "UInt") = 0x06054B50)
                        this.AddZipEocdPosition(cache, pos + p)
                    p++
                }
                pos += this.ChunkSize
            }
            return this.ValidateCachedZipEocds(f, size, start, cache)
        }
        return ""
    }

    static AddZipEocdPosition(cache, pos)
    {
        if cache.map.Has(pos)
            return
        cache.map[pos] := true
        if (cache.positions.Length < 20000)
            cache.positions.Push(pos)
    }

    static ValidateCachedZipEocds(f, size, start, cache)
    {
        for eocdAbs in cache.positions
        {
            result := this.ValidateZipEocd(f, size, start, eocdAbs)
            if result
                return result
        }
        return ""
    }

    static ValidateZipEocd(f, size, start, eocdAbs)
    {
        if (eocdAbs < start || eocdAbs + 22 > size)
            return ""
        e := this.ReadAt(f, eocdAbs, 22)
        if (e.len != 22 || NumGet(e.buf, 0, "UInt") != 0x06054B50)
            return ""
        commentLen := NumGet(e.buf, 20, "UShort")
        if (eocdAbs + 22 + commentLen > size)
            return ""
        ; 先尝试 ZIP64 定位器：合法 ZIP64 的普通 EOCD 字段可能没有置满，
        ; 只按“是否 0xFFFF/0xFFFFFFFF”判断会漏掉这类包。
        zip64 := this.ValidateZip64(f, size, start, eocdAbs, commentLen)
        if zip64
            return zip64
        total := NumGet(e.buf, 10, "UShort")
        cdSize := NumGet(e.buf, 12, "UInt")
        cdOff := NumGet(e.buf, 16, "UInt")
        if (total = 0)
            return ""
        if (total = 0xFFFF || cdSize = 0xFFFFFFFF || cdOff = 0xFFFFFFFF)
            return this.ValidateZip64(f, size, start, eocdAbs, commentLen)
        if (cdSize < 46)
            return ""
        ; 中央目录紧挨 EOCD，且按 cdOff 反推出的起点必须正是候选偏移。
        if (eocdAbs - cdSize - cdOff != start)
            return ""
        cdAbs := start + cdOff
        if (cdAbs + 46 > eocdAbs)
            return ""
        h := this.ReadAt(f, cdAbs, 46)
        if (h.len != 46 || NumGet(h.buf, 0, "UInt") != 0x02014B50)
            return ""
        nameLen := NumGet(h.buf, 28, "UShort")
        extraLen := NumGet(h.buf, 30, "UShort")
        fieldLen := NumGet(h.buf, 32, "UShort")
        localOff := NumGet(h.buf, 42, "UInt")
        if (46 + nameLen + extraLen + fieldLen > cdSize)
            return ""
        if (localOff >= cdOff)
            return ""
        lh := this.ReadAt(f, start + localOff, 4)
        if (lh.len != 4 || NumGet(lh.buf, 0, "UInt") != 0x04034B50)
            return ""
        return { end: eocdAbs + 22 + commentLen }
    }

    static ValidateZip64(f, size, start, eocdAbs, commentLen)
    {
        locAbs := eocdAbs - 20
        if (locAbs < start)
            return ""
        loc := this.ReadAt(f, locAbs, 20)
        if (loc.len != 20 || NumGet(loc.buf, 0, "UInt") != 0x07064B50)
            return ""
        z64Off := NumGet(loc.buf, 8, "UInt64")
        if (z64Off < 0 || z64Off > size)
            return ""
        z64Abs := start + z64Off
        if (z64Abs < start || z64Abs + 12 > locAbs || z64Abs + 56 > size)
            return ""
        z := this.ReadAt(f, z64Abs, 56)
        if (z.len != 56 || NumGet(z.buf, 0, "UInt") != 0x06064B50)
            return ""
        recSize := NumGet(z.buf, 4, "UInt64")
        if (recSize < 44 || recSize > size || z64Abs + 12 + recSize != locAbs)
            return ""
        total := NumGet(z.buf, 32, "UInt64")
        cdSize := NumGet(z.buf, 40, "UInt64")
        cdOff := NumGet(z.buf, 48, "UInt64")
        if (total < 0 || cdSize < 0 || cdOff < 0)
            return ""
        if (total = 0 || cdSize < 46 || cdOff > size || cdSize > size || cdOff + cdSize != z64Off)
            return ""
        cdAbs := start + cdOff
        if (cdAbs < start || cdAbs + 46 > z64Abs)
            return ""
        h := this.ReadAt(f, cdAbs, 46)
        if (h.len != 46 || NumGet(h.buf, 0, "UInt") != 0x02014B50)
            return ""
        if (46 + NumGet(h.buf, 28, "UShort") + NumGet(h.buf, 30, "UShort") + NumGet(h.buf, 32, "UShort") > cdSize)
            return ""
        return { end: eocdAbs + 22 + commentLen }
    }

    static ConfirmRar4(f, size, offset)
    {
        if (offset + 8 > size)
            return ""
        marker := this.ReadAt(f, offset, 8)
        if (marker.len != 8 || !this.Matches(marker.buf, 0, [0x52, 0x61, 0x72, 0x21, 0x1A, 0x07, 0x00]))
            return ""

        pos := offset + 7
        sawMain := false
        files := 0
        loop
        {
            if (pos + 7 > size)
                return ""
            head := this.ReadAt(f, pos, 7)
            if (head.len != 7)
                return ""
            crc16 := NumGet(head.buf, 0, "UShort")
            type := NumGet(head.buf, 2, "UChar")
            flags := NumGet(head.buf, 3, "UShort")
            headSize := NumGet(head.buf, 5, "UShort")
            if (headSize < 7 || headSize > this.MaxHeader || pos + headSize > size)
                return ""
            block := this.ReadAt(f, pos, headSize)
            if (block.len != headSize)
                return ""
            ; RAR4 允许 HEAD_CRC=0 表示不校验（部分工具会省略）。
            if (crc16 != 0 && (this.Crc32(block.buf, 2, headSize - 2) & 0xFFFF) != crc16)
                return ""

            dataSize := 0
            if (type = 0x73)            ; 主头
            {
                if (headSize < 13)
                    return ""
                sawMain := true
            }
            else if (type = 0x74)       ; 文件头
            {
                if (headSize < 32)
                    return ""
                packSize := NumGet(block.buf, 7, "UInt")
                nameLen := NumGet(block.buf, 26, "UShort")
                if (nameLen < 1 || nameLen > 4096 || 32 + nameLen > headSize || packSize > size)
                    return ""
                files++
                dataSize := packSize
            }
            else if (type = 0x7B)       ; END 头
            {
                if (!sawMain || files < 1)
                    return ""
                return { format: "RAR4", ext: "rar", offset: offset, end: pos + headSize }
            }
            else if (type = 0x72 || type = 0x75 || type = 0x76 || type = 0x77
                || type = 0x78 || type = 0x79 || type = 0x7A)  ; 旧 AV/注释/子块/恢复记录/签名等
            {
                if (flags & 0x8000)     ; LONG_BLOCK：头后面跟着 ADD_SIZE 字节的数据
                {
                    if (headSize < 11)
                        return ""
                    dataSize := NumGet(block.buf, 7, "UInt")
                }
            }
            else
                return ""

            if (dataSize > size)
                return ""
            nextPos := pos + headSize + dataSize
            if (nextPos <= pos || nextPos > size)
                return ""
            pos := nextPos
        }
    }

    static Rar4HeadOk(f, size, offset)
    {
        marker := this.ReadAt(f, offset, 8)
        if (marker.len != 8 || !this.Matches(marker.buf, 0, [0x52, 0x61, 0x72, 0x21, 0x1A, 0x07, 0x00]))
            return false
        pos := offset + 7
        if (pos + 13 > size)
            return false
        base := this.ReadAt(f, pos, 7)
        if (base.len != 7)
            return false
        crc16 := NumGet(base.buf, 0, "UShort")
        type := NumGet(base.buf, 2, "UChar")
        headSize := NumGet(base.buf, 5, "UShort")
        if (type != 0x73 || headSize < 13 || headSize > this.MaxHeader || pos + headSize > size)
            return false
        block := this.ReadAt(f, pos, headSize)
        if (block.len != headSize)
            return false
        return crc16 = 0 || (this.Crc32(block.buf, 2, headSize - 2) & 0xFFFF) = crc16
    }

    static ConfirmRar5(f, size, offset)
    {
        if (offset + 8 > size)
            return ""
        marker := this.ReadAt(f, offset, 8)
        if (marker.len != 8 || !this.Matches(marker.buf, 0, [0x52, 0x61, 0x72, 0x21, 0x1A, 0x07, 0x01, 0x00]))
            return ""

        pos := offset + 8
        sawMain := false
        files := 0
        steps := 0
        loop
        {
            ; 防止畸形头把位置链卡在原地或倒退；同时给一个远高于正常包的上限。
            steps++
            if (steps > 2000000)
                return ""
            if (pos + 6 > size)
                return ""
            prefix := this.ReadAt(f, pos, Min(16, size - pos))
            if (prefix.len < 6)
                return ""
            crc := NumGet(prefix.buf, 0, "UInt")
            headSize := this.ReadVint(prefix.buf, 4, prefix.len)
            if !headSize
                return ""
            headerStart := pos + 4
            headerEnd := headerStart + headSize.len + headSize.value
            if (headSize.value < 3 || headSize.value > this.MaxHeader || headerEnd > size)
                return ""
            body := this.ReadAt(f, headerStart, headerEnd - headerStart)
            if (body.len != headerEnd - headerStart)
                return ""
            ; RAR5 的 CRC32 覆盖“头长度字段起”的整个头，不含最前面的 CRC 字段。
            if (this.Crc32(body.buf, 0, body.len) != crc)
                return ""

            cur := headSize.len
            typeValue := this.ReadVint(body.buf, cur, body.len)
            if !typeValue
                return ""
            type := typeValue.value
            cur += typeValue.len
            flagsValue := this.ReadVint(body.buf, cur, body.len)
            if !flagsValue
                return ""
            flags := flagsValue.value
            cur += flagsValue.len

            dataSize := 0
            if (flags & 0x0001)         ; 额外区长度
            {
                extra := this.ReadVint(body.buf, cur, body.len)
                if !extra
                    return ""
                cur += extra.len
            }
            if (flags & 0x0002)         ; 数据区长度
            {
                data := this.ReadVint(body.buf, cur, body.len)
                if !data
                    return ""
                dataSize := data.value
                cur += data.len
            }

            if (type = 1)               ; 主头
                sawMain := true
            else if (type = 2)          ; 文件头（空文件同样计数，DataSize 可以为 0）
                files++
            else if (type = 5)          ; END 头
            {
                if (!sawMain || files < 1)
                    return ""
                return { format: "RAR5", ext: "rar", offset: offset, end: headerEnd }
            }
            else if (type = 4 && !sawMain)
            {
                ; RAR5 头加密（-hp）：加密头通过 CRC 校验，但后面全是密文，无法确认真实结束。
                ; 对外不报告 end（endKnown=false），也不按文件大小切“假 end”；SmartZip 会把
                ; 原文件直接交给现有解压/密码流程，文件末尾只作为后端读取上限。
                return { format: "RAR5", ext: "rar", offset: offset, end: size, encrypted: true, endKnown: false }
            }
            else if (type != 3 && type != 4)  ; 3=服务头 4=加密头
                return ""

            if (dataSize < 0 || dataSize > size)
                return ""
            nextPos := headerEnd + dataSize
            if (nextPos <= pos || nextPos > size)
                return ""
            pos := nextPos
        }
    }

    static Rar5HeadOk(f, size, offset)
    {
        marker := this.ReadAt(f, offset, 8)
        if (marker.len != 8 || !this.Matches(marker.buf, 0, [0x52, 0x61, 0x72, 0x21, 0x1A, 0x07, 0x01, 0x00]))
            return false
        pos := offset + 8
        if (pos + 6 > size)
            return false
        prefix := this.ReadAt(f, pos, Min(16, size - pos))
        if (prefix.len < 6)
            return false
        crc := NumGet(prefix.buf, 0, "UInt")
        headSize := this.ReadVint(prefix.buf, 4, prefix.len)
        if !headSize
            return false
        headerStart := pos + 4
        headerEnd := headerStart + headSize.len + headSize.value
        if (headSize.value < 3 || headSize.value > this.MaxHeader || headerEnd > size)
            return false
        body := this.ReadAt(f, headerStart, headerEnd - headerStart)
        if (body.len != headerEnd - headerStart)
            return false
        return this.Crc32(body.buf, 0, body.len) = crc
    }

    ; 返回第一个通过 CRC 校验的 RAR5 头类型（4=加密头），用于区分 -hp 和普通损坏。
    static Rar5HeaderType(f, size, offset)
    {
        pos := offset + 8
        if (pos + 6 > size)
            return -1
        prefix := this.ReadAt(f, pos, Min(16, size - pos))
        if (prefix.len < 6)
            return -1
        crc := NumGet(prefix.buf, 0, "UInt")
        headSize := this.ReadVint(prefix.buf, 4, prefix.len)
        if !headSize
            return -1
        headerStart := pos + 4
        headerEnd := headerStart + headSize.len + headSize.value
        if (headSize.value < 3 || headSize.value > this.MaxHeader || headerEnd > size)
            return -1
        body := this.ReadAt(f, headerStart, headerEnd - headerStart)
        if (body.len != headerEnd - headerStart || this.Crc32(body.buf, 0, body.len) != crc)
            return -1
        tv := this.ReadVint(body.buf, headSize.len, body.len)
        return tv ? tv.value : -1
    }

    ; 原生（0 偏移）RAR5 是否加密头（-hp）。回退到 WinRAR/UnRAR 前用它判断，
    ; 不能依赖内嵌探测结果：原生 .rar 走 0 偏移快路径时不会生成 embeddedInfo。
    static Rar5HeaderEncrypted(path)
    {
        if !path || !FileExist(path) || DirExist(path)
            return false
        try size := FileGetSize(path)
        catch
            return false
        if (size < 8)
            return false
        f := 0
        try
        {
            f := FileOpen(path, "r")
            if !f
                return false
            marker := this.ReadAt(f, 0, 8)
            if (marker.len != 8 || !this.Matches(marker.buf, 0, [0x52, 0x61, 0x72, 0x21, 0x1A, 0x07, 0x01, 0x00]))
                return false
            return this.Rar5HeaderType(f, size, 0) = 4
        }
        catch
            return false
        finally
        {
            if IsObject(f)
                try f.Close()
        }
    }

    static Confirm7z(f, size, offset)
    {
        if (offset + 32 > size)
            return ""
        h := this.ReadAt(f, offset, 32)
        if (h.len != 32 || !this.Matches(h.buf, 0, [0x37, 0x7A, 0xBC, 0xAF, 0x27, 0x1C]))
            return ""
        if (NumGet(h.buf, 6, "UChar") != 0 || NumGet(h.buf, 7, "UChar") > 4)
            return ""
        startCrc := NumGet(h.buf, 8, "UInt")
        if (this.Crc32(h.buf, 12, 20) != startCrc)
            return ""
        nextOff := NumGet(h.buf, 12, "UInt64")
        nextSize := NumGet(h.buf, 20, "UInt64")
        nextCrc := NumGet(h.buf, 28, "UInt")
        ; 先用文件实际范围校验偏移/长度（UInt64 超范围在 AHK 里会变成负数），
        ; 全部通过后才分配 nextSize 大小的缓冲区。
        if (nextOff < 0 || nextSize < 0)
            return ""
        if (nextSize < 1 || nextSize > 268435456)
            return ""
        base := offset + 32
        if (nextOff > size - base)
            return ""
        nextPos := base + nextOff
        if (nextPos < base || nextPos > size)
            return ""
        if (nextSize > size - nextPos)
            return ""
        endPos := nextPos + nextSize
        if (endPos <= offset || endPos > size)
            return ""
        next := this.ReadAt(f, nextPos, nextSize)
        if (next.len != nextSize || this.Crc32(next.buf, 0, nextSize) != nextCrc)
            return ""
        id := NumGet(next.buf, 0, "UChar")
        if !(id = 0 || id = 1 || id = 0x17)
            return ""
        return { format: "7z", ext: "7z", offset: offset, end: endPos }
    }

    static SevenZipHeadOk(f, size, offset)
    {
        if (offset + 32 > size)
            return false
        h := this.ReadAt(f, offset, 32)
        if (h.len != 32 || !this.Matches(h.buf, 0, [0x37, 0x7A, 0xBC, 0xAF, 0x27, 0x1C]))
            return false
        if (NumGet(h.buf, 6, "UChar") != 0 || NumGet(h.buf, 7, "UChar") > 4)
            return false
        return this.Crc32(h.buf, 12, 20) = NumGet(h.buf, 8, "UInt")
    }

    ; ---------- 分卷识别（内容层面） ----------
    ; 识别“这个文件本身是不是多卷压缩包的一卷”，不依赖文件名：
    ; - ZIP：EOCD（含 ZIP64）里的磁盘号/本盘条目数表明它是分卷，返回卷序号和总卷数；
    ; - RAR4/RAR5：主头带 VOLUME 标记，并尽量读出末卷标记/END 头判断后面是否还需要分卷；
    ; - 7z 原始分卷（.7z.001/.002）：由头部的下一头偏移/长度给出整包应有总大小，供上层比对。
    ; 找不到时 detected=false，保持普通单卷/损坏包的既有判定。
    static SplitVolumeInfo(path)
    {
        result := { detected: false, kind: "", format: "", volumeIndex: -1, totalVolumes: 0
            , isVolume: false, needsMoreVolumes: false, headerEncrypted: false, error: "" }
        if !path || !FileExist(path) || DirExist(path)
            return result
        try size := FileGetSize(path)
        catch
            return result
        if (size < 8)
            return result
        f := 0
        try
        {
            f := FileOpen(path, "r")
            if !f
                return result
            head := this.ReadAt(f, 0, 8)
            if (head.len < 8)
                return result
            if this.Matches(head.buf, 0, [0x52, 0x61, 0x72, 0x21, 0x1A, 0x07, 0x00])
                return this.Rar4VolumeInfo(f, size)
            if this.Matches(head.buf, 0, [0x52, 0x61, 0x72, 0x21, 0x1A, 0x07, 0x01, 0x00])
                return this.Rar5VolumeInfo(f, size)
            return this.ZipSplitInfo(f, size)
        }
        catch as err
        {
            result.error := err.Message
            return result
        }
        finally
        {
            if IsObject(f)
                try f.Close()
        }
    }

    ; ---------- ZIP 尾部目录 / ZIP64 EOCD 定位（预览列表、分卷检测、内嵌快路径共用） ----------
    ; 返回 {eocdAbs, eocdEnd, commentLen, disk, cdDisk, entDisk, entTotal, cdSize, cdOff,
    ;       cdAbs, zip64, z64Abs, z64OffRel, zipStart, zipStartLoc}
    ; 普通 EOCD 字段可能置 0xFFFF/0xFFFFFFFF，也可能保留正常值但同时带 ZIP64 记录；
    ; 两者都接受。ZIP64 EOCD 按“紧挨定位器之前”在本地文件内定位，兼容带前缀的复合包和分卷末卷。
    static ZipTailInfo(f, size)
    {
        if !f || size < 22
            return ""
        tailLen := Min(size, 65557)
        tailBase := size - tailLen
        tail := this.ReadAt(f, tailBase, tailLen)
        if (tail.len != tailLen)
            return ""
        i := tailLen - 22
        while (i >= 0)
        {
            if (NumGet(tail.buf, i, "UInt") = 0x06054B50)
            {
                commentLen := NumGet(tail.buf, i + 20, "UShort")
                if (i + 22 + commentLen <= tailLen)
                {
                    info := this.ParseZipTailEocd(f, size, tail, tailBase, i, commentLen)
                    if IsObject(info)
                        return info
                }
            }
            i--
        }
        return ""
    }

    static ParseZipTailEocd(f, size, tail, tailBase, i, commentLen)
    {
        eocdAbs := tailBase + i
        eocdEnd := eocdAbs + 22 + commentLen
        disk := NumGet(tail.buf, i + 4, "UShort")
        cdDisk := NumGet(tail.buf, i + 6, "UShort")
        entDisk := NumGet(tail.buf, i + 8, "UShort")
        entTotal := NumGet(tail.buf, i + 10, "UShort")
        cdSize := NumGet(tail.buf, i + 12, "UInt")
        cdOff := NumGet(tail.buf, i + 16, "UInt")
        zip64 := false
        z64Abs := -1
        z64OffRel := -1
        locAbs := eocdAbs - 20
        if (locAbs >= 0)
        {
            loc := this.ReadAt(f, locAbs, 20)
            if (loc.len = 20 && NumGet(loc.buf, 0, "UInt") = 0x07064B50)
            {
                z64OffRel := NumGet(loc.buf, 8, "Int64")
                z64Abs := this.FindZip64Record(f, locAbs, z64OffRel)
                if (z64Abs >= 0)
                {
                    z := this.ReadAt(f, z64Abs, 56)
                    if (z.len = 56 && NumGet(z.buf, 0, "UInt") = 0x06064B50)
                    {
                        disk := NumGet(z.buf, 16, "UInt")
                        cdDisk := NumGet(z.buf, 20, "UInt")
                        entDisk := NumGet(z.buf, 24, "Int64")
                        entTotal := NumGet(z.buf, 32, "Int64")
                        cdSize := NumGet(z.buf, 40, "Int64")
                        cdOff := NumGet(z.buf, 48, "Int64")
                        zip64 := true
                    }
                }
            }
        }
        if !zip64
        {
            if (entTotal = 0 || entTotal = 0xFFFF || cdSize = 0xFFFFFFFF || cdOff = 0xFFFFFFFF
                || disk = 0xFFFF || cdDisk = 0xFFFF || entDisk = 0xFFFF)
                return ""
        }
        if (entTotal <= 0 || cdSize < 46 || cdSize > size || cdOff < 0)
            return ""
        if zip64
        {
            if (z64Abs < 0 || z64Abs < cdSize)
                return ""
            cdAbs := z64Abs - cdSize
        }
        else
        {
            if (eocdAbs < cdSize)
                return ""
            cdAbs := eocdAbs - cdSize
        }
        if (cdAbs < 0 || cdAbs + 46 > size)
            return ""
        sig := this.ReadAt(f, cdAbs, 4)
        if (sig.len != 4 || NumGet(sig.buf, 0, "UInt") != 0x02014B50)
            return ""
        zipStart := cdAbs - cdOff
        zipStartLoc := -1
        if (zip64 && z64OffRel >= 0)
        {
            cand := z64Abs - z64OffRel
            if (cand >= 0)
                zipStartLoc := cand
        }
        return { eocdAbs: eocdAbs, eocdEnd: eocdEnd, commentLen: commentLen
            , disk: disk, cdDisk: cdDisk, entDisk: entDisk, entTotal: entTotal
            , cdSize: cdSize, cdOff: cdOff, cdAbs: cdAbs, zip64: zip64
            , z64Abs: z64Abs, z64OffRel: z64OffRel
            , zipStart: zipStart, zipStartLoc: zipStartLoc }
    }

    static ZipTailInfoFile(path)
    {
        if !path || !FileExist(path) || DirExist(path)
            return ""
        f := 0
        try
        {
            f := FileOpen(path, "r")
            if !f
                return ""
            size := f.Length
            return this.ZipTailInfo(f, size)
        }
        catch
            return ""
        finally
        {
            if IsObject(f)
                try f.Close()
        }
    }

    static ValidZip64At(f, locAbs, z64Abs)
    {
        if (z64Abs < 0 || z64Abs + 12 > locAbs)
            return false
        h := this.ReadAt(f, z64Abs, 12)
        if (h.len != 12 || NumGet(h.buf, 0, "UInt") != 0x06064B50)
            return false
        recSize := NumGet(h.buf, 4, "Int64")
        return recSize >= 44 && z64Abs + 12 + recSize = locAbs
    }

    static FindZip64Record(f, locAbs, z64OffRel)
    {
        ; 标准布局：ZIP64 EOCD 紧挨定位器之前（固定 56 字节）。
        if (locAbs >= 56 && this.ValidZip64At(f, locAbs, locAbs - 56))
            return locAbs - 56
        ; 允许扩展数据扇区：在定位器前最多 1 MiB 内回溯查找结束位置正好是 locAbs 的记录。
        minPos := Max(0, locAbs - 1048576)
        pos := locAbs - 57
        while (pos >= minPos)
        {
            h := this.ReadAt(f, pos, 4)
            if (h.len = 4 && NumGet(h.buf, 0, "UInt") = 0x06064B50
                && this.ValidZip64At(f, locAbs, pos))
                return pos
            pos--
        }
        ; 某些写入器在定位器里写的是绝对偏移（标准应为相对压缩包起点）。
        if (z64OffRel >= 0 && z64OffRel < locAbs && this.ValidZip64At(f, locAbs, z64OffRel))
            return z64OffRel
        return -1
    }

    ; 大文件尾部 ZIP 快路径：从 EOCD/ZIP64 直接推出压缩包起点并做结构确认，避免整文件扫描。
    static FastTailZip(f, size)
    {
        info := this.ZipTailInfo(f, size)
        if !IsObject(info)
            return ""
        starts := []
        if (info.zipStart >= 0)
            starts.Push(info.zipStart)
        if (info.zipStartLoc >= 0 && info.zipStartLoc != info.zipStart)
            starts.Push(info.zipStartLoc)
        for start in starts
        {
            if (start < 0 || start + 30 > size)
                continue
            if !this.ZipHeaderOk(f, size, start)
                continue
            zipCache := { positions: [], map: Map(), tailDone: false, forwardDone: false }
            if !this.ConfirmZip(f, size, start, zipCache)
                continue
            return { found: true, format: "ZIP", ext: "zip", offset: start, end: info.eocdEnd
                , candidates: 1, damaged: 0, failure: "none", encrypted: false
                , endKnown: true, cancelled: false }
        }
        return ""
    }

    ; 分卷扩展名识别：.z01/.z02…、.partN.rar、.NNN 数字序号卷、老式 RAR .r00/.s00…。
    static SplitPartNameKind(name)
    {
        if RegExMatch(name, "i)\.z\d\d$")
            return "zip-split"
        if RegExMatch(name, "i)\.part\d+\.rar$")
            return "rar-part"
        if RegExMatch(name, "i)\.0\d{2,}$")
            return "numeric"
        if RegExMatch(name, "i)\.[r-z]\d\d$")
            return "rar-old"
        return ""
    }

    ; 分卷成员头部是否是合法本地文件头/主卷结构（ZIP 本地头/EOCD/ZIP64、RAR4/5、7z）。
    ; PK\x07\x08 数据描述符只用于数据段，不是合法起点；未知头同样不算主卷结构。
    static SplitPartHeadValid(f, size)
    {
        if !f || size < 4
            return false
        h := this.ReadAt(f, 0, Min(size, 8))
        if h.len < 4
            return false
        magic := NumGet(h.buf, 0, "UInt")
        if magic = 0x04034B50 || magic = 0x06054B50 || magic = 0x06064B50 || magic = 0x07064B50
            return true
        if h.len >= 8 && this.Matches(h.buf, 0, [0x52, 0x61, 0x72, 0x21, 0x1A, 0x07, 0x00])
            return true
        if h.len >= 8 && this.Matches(h.buf, 0, [0x52, 0x61, 0x72, 0x21, 0x1A, 0x07, 0x01, 0x00])
            return true
        if h.len >= 6 && this.Matches(h.buf, 0, [0x37, 0x7A, 0xBC, 0xAF, 0x27, 0x1C])
            return true
        return false
    }

    ; 明显是分卷扩展名但头部不是有效本地文件头/主卷结构的文件（缺主卷的孤儿分卷或损坏分卷）：
    ; 返回快速拒绝信息；真实有效分卷（PK 本地头/RAR/7z 主卷结构）、浏览器重命名分卷、
    ; 完整改后缀 zip（0 偏移原生整包）仍走原有识别流程。
    static SplitPartRejectInfo(path, f, size)
    {
        SplitPath(path, &name)
        kind := this.SplitPartNameKind(name)
        if kind = ""
            return ""
        if this.SplitPartHeadValid(f, size)
            return ""
        if kind = "zip-split"
        {
            ; .z01/.z02：PK 前缀但不是合法本地头（如 PK\x07\x08 数据描述符）按孤儿/损坏分卷快速拒绝；
            ; 非 PK 的未知头小文件（例如 P2 回归里与完整单包同目录的无关文本 .z01）保持原有普通文件判定。
            h := this.ReadAt(f, 0, 2)
            isPk := h.len = 2 && NumGet(h.buf, 0, "UShort") = 0x4B50
            if !isPk && size < 1048576
                return ""
        }
        return { kind: kind, offset: 0, format: ""
            , reason: "分卷不齐全，停止解压：缺少主卷或分卷已损坏（" name " 头部不是有效的本地文件头/主卷结构，疑似孤儿或损坏分卷；已跳过整文件内嵌扫描）" }
    }

    ; 分卷 ZIP 的 .z01 第一分卷（WinRAR/Info-ZIP 等）：以本地文件头或数据描述符开头，
    ; 且不是可独立读取的完整 ZIP（没有有效 EOCD 中央目录）。用于校验同名 .z01 是否真的
    ; 属于该分卷组，避免完整单包 name(01).zip + 无关 name.z01 文本/另一单包被误归组。
    static IsSplitZipPart(path)
    {
        if !path || !FileExist(path) || DirExist(path)
            return false
        try
        {
            if FileGetSize(path) < 4
                return false
            f := FileOpen(path, "r")
            if !f
                return false
            try head := this.ReadAt(f, 0, 4)
            finally f.Close()
            if head.len < 4
                return false
            isLocal := NumGet(head.buf, 0, "UInt") = 0x04034B50
            isDataDescriptor := NumGet(head.buf, 0, "UInt") = 0x08074B50
            if !isLocal && !isDataDescriptor
                return false
            ; 完整单卷 ZIP 自带 EOCD，不是分卷成员。
            return this.ZipTailInfoFile(path) = ""
        }
        catch
            return false
    }

    ; 判断中央目录首条目是否显示数据跨卷：分卷 ZIP 末卷的中央目录条目
    ; “起始磁盘号”>0，或条目压缩数据长度超出当前单卷文件大小（含 ZIP64 扩展字段）。
    ; 兼容部分写入器 EOCD 磁盘号字段仍写 0 的真实分卷包。
    static ZipEntrySpansVolumes(f, size, info)
    {
        if !IsObject(info) || info.cdAbs < 0 || info.cdAbs + 46 > size
            return false
        hdr := this.ReadAt(f, info.cdAbs, 46)
        if (hdr.len != 46 || NumGet(hdr.buf, 0, "UInt") != 0x02014B50)
            return false
        compSize := NumGet(hdr.buf, 20, "UInt")
        uncompSize := NumGet(hdr.buf, 24, "UInt")
        nameLen := NumGet(hdr.buf, 28, "UShort")
        extraLen := NumGet(hdr.buf, 30, "UShort")
        diskStart := NumGet(hdr.buf, 34, "UShort")
        localOff := NumGet(hdr.buf, 42, "UInt")
        if diskStart > 0 && diskStart != 0xFFFF
            return true
        if (extraLen > 0 && info.cdAbs + 46 + nameLen + extraLen <= size)
        {
            extra := this.ReadAt(f, info.cdAbs + 46 + nameLen, Min(extraLen, 65535))
            pos := 0
            while pos + 4 <= extra.len
            {
                id := NumGet(extra.buf, pos, "UShort")
                len := NumGet(extra.buf, pos + 2, "UShort")
                pos += 4
                if pos + len > extra.len
                    break
                if id = 0x0001
                {
                    p := pos
                    if uncompSize = 0xFFFFFFFF && p + 8 <= pos + len
                        uncompSize := NumGet(extra.buf, p, "Int64"), p += 8
                    if compSize = 0xFFFFFFFF && p + 8 <= pos + len
                        compSize := NumGet(extra.buf, p, "Int64"), p += 8
                    if localOff = 0xFFFFFFFF && p + 8 <= pos + len
                        localOff := NumGet(extra.buf, p, "Int64"), p += 8
                    if diskStart = 0xFFFF && p + 4 <= pos + len
                        diskStart := NumGet(extra.buf, p, "UInt")
                    break
                }
                pos += len
            }
        }
        if diskStart > 0 && diskStart != 0xFFFF
            return true
        if (compSize != 0xFFFFFFFF && localOff != 0xFFFFFFFF)
        {
            try
            {
                if localOff + 30 + nameLen + compSize > size
                    return true
            }
        }
        return false
    }

    static ZipSplitInfo(f, size)
    {
        result := { detected: false, kind: "", format: "ZIP", volumeIndex: -1, totalVolumes: 0
            , isVolume: false, needsMoreVolumes: false, headerEncrypted: false, error: "" }
        info := this.ZipTailInfo(f, size)
        if !IsObject(info)
            return result
        disk := info.disk
        cdDisk := info.cdDisk
        entDisk := info.entDisk
        entTotal := info.entTotal
        isSplit := (disk > 0) || (cdDisk > 0) || (entTotal > 0 && entDisk != entTotal)
        spans := false
        if !isSplit
        {
            spans := this.ZipEntrySpansVolumes(f, size, info)
            isSplit := spans
        }
        if !isSplit
            return result
        result.detected := true
        result.kind := "zip-split"
        result.isVolume := true
        fracIndex := disk > 0 ? disk : (cdDisk > 0 ? cdDisk : 0)
        if fracIndex < 1 && spans
            fracIndex := 1
        result.volumeIndex := fracIndex
        maxDisk := Max(disk, cdDisk)
        result.totalVolumes := Max(maxDisk + 1, fracIndex + 1)
        result.needsMoreVolumes := result.volumeIndex > 0
        return result
    }

    static Rar4VolumeInfo(f, size)
    {
        result := { detected: false, kind: "rar4", format: "RAR4", volumeIndex: -1, totalVolumes: 0
            , isVolume: false, needsMoreVolumes: false, headerEncrypted: false, error: "" }
        if (size < 8)
            return result
        marker := this.ReadAt(f, 0, 8)
        if (marker.len != 8 || !this.Matches(marker.buf, 0, [0x52, 0x61, 0x72, 0x21, 0x1A, 0x07, 0x00]))
            return result
        pos := 7
        sawMain := false
        isVolume := false
        more := false
        endFound := false
        loop
        {
            if (pos + 7 > size)
                break
            head := this.ReadAt(f, pos, 7)
            if (head.len != 7)
                break
            crc16 := NumGet(head.buf, 0, "UShort")
            type := NumGet(head.buf, 2, "UChar")
            flags := NumGet(head.buf, 3, "UShort")
            headSize := NumGet(head.buf, 5, "UShort")
            if (headSize < 7 || headSize > this.MaxHeader || pos + headSize > size)
                break
            block := this.ReadAt(f, pos, headSize)
            if (block.len != headSize)
                break
            if (crc16 != 0 && (this.Crc32(block.buf, 2, headSize - 2) & 0xFFFF) != crc16)
                break
            dataSize := 0
            if (type = 0x73)
            {
                sawMain := true
                if (headSize < 13)
                    break
                isVolume := (flags & 0x0001) != 0
                if !isVolume
                    break
            }
            else if (type = 0x74)
            {
                if (headSize < 32)
                    break
                packSize := NumGet(block.buf, 7, "UInt")
                nameLen := NumGet(block.buf, 26, "UShort")
                if (nameLen < 1 || nameLen > 4096 || 32 + nameLen > headSize || packSize > size)
                    break
                ; RAR4 文件头：0x0001 = SPLIT_BEFORE，0x0002 = SPLIT_AFTER。
                if (flags & 0x0002)
                    more := true
                dataSize := packSize
            }
            else if (type = 0x7B)
            {
                endFound := true
                ; RAR4 END 头：flags 0x0001 表示后面还有下一卷。
                if (flags & 0x0001)
                    more := true
                break
            }
            else if (flags & 0x8000)
            {
                if (headSize < 11)
                    break
                dataSize := NumGet(block.buf, 7, "UInt")
            }
            nextPos := pos + headSize + dataSize
            if (nextPos <= pos || nextPos > size)
                break
            pos := nextPos
        }
        if (sawMain && isVolume)
        {
            result.detected := true
            result.isVolume := true
            result.volumeIndex := 0
            result.needsMoreVolumes := more || !endFound
        }
        return result
    }

    static Rar5VolumeInfo(f, size)
    {
        result := { detected: false, kind: "rar5", format: "RAR5", volumeIndex: -1, totalVolumes: 0
            , isVolume: false, needsMoreVolumes: false, headerEncrypted: false, error: "" }
        if (size < 8)
            return result
        marker := this.ReadAt(f, 0, 8)
        if (marker.len != 8 || !this.Matches(marker.buf, 0, [0x52, 0x61, 0x72, 0x21, 0x1A, 0x07, 0x01, 0x00]))
            return result
        pos := 8
        sawMain := false
        isVolume := false
        more := false
        endFound := false
        steps := 0
        loop
        {
            steps++
            if (steps > 2000)
                break
            if (pos + 6 > size)
                break
            prefix := this.ReadAt(f, pos, Min(16, size - pos))
            if (prefix.len < 6)
                break
            crc := NumGet(prefix.buf, 0, "UInt")
            headSize := this.ReadVint(prefix.buf, 4, prefix.len)
            if !headSize
                break
            headerStart := pos + 4
            headerEnd := headerStart + headSize.len + headSize.value
            if (headSize.value < 3 || headSize.value > this.MaxHeader || headerEnd > size)
                break
            body := this.ReadAt(f, headerStart, headerEnd - headerStart)
            if (body.len != headerEnd - headerStart || this.Crc32(body.buf, 0, body.len) != crc)
                break
            cur := headSize.len
            typeValue := this.ReadVint(body.buf, cur, body.len)
            if !typeValue
                break
            type := typeValue.value
            cur += typeValue.len
            flagsValue := this.ReadVint(body.buf, cur, body.len)
            if !flagsValue
                break
            flags := flagsValue.value
            cur += flagsValue.len
            dataSize := 0
            if (flags & 0x0001)
            {
                extra := this.ReadVint(body.buf, cur, body.len)
                if !extra
                    break
                cur += extra.len
            }
            if (flags & 0x0002)
            {
                data := this.ReadVint(body.buf, cur, body.len)
                if !data
                    break
                dataSize := data.value
                cur += data.len
            }
            if (type = 4 && !sawMain)
            {
                ; 头加密（-hp）：只能确认是 RAR5 头加密分卷候选，读不到卷标记。
                result.headerEncrypted := true
                return result
            }
            if (type = 1)
            {
                sawMain := true
                archiveFlags := this.ReadVint(body.buf, cur, body.len)
                if !archiveFlags
                    break
                cur += archiveFlags.len
                isVolume := (archiveFlags.value & 0x0001) != 0
                volumeIndex := 0
                if (archiveFlags.value & 0x0002)
                {
                    volNum := this.ReadVint(body.buf, cur, body.len)
                    if volNum
                    {
                        volumeIndex := volNum.value
                        cur += volNum.len
                    }
                    else
                        volumeIndex := -1
                }
                result.isVolume := isVolume
                result.volumeIndex := volumeIndex
                if !isVolume
                    return result
                result.detected := true
                result.kind := "rar5"
                result.format := "RAR5"
            }
            else if (type = 2)
            {
                ; RAR5 公共头 flags：0x0008 = SPLIT_BEFORE，0x0010 = SPLIT_AFTER。
                if (flags & 0x0010)
                    more := true
            }
            else if (type = 5)
            {
                endFound := true
                if sawMain
                {
                    endFlags := this.ReadVint(body.buf, cur, body.len)
                    ; END 头 end flags 0x0001 表示后面还有下一卷。
                    if (endFlags && (endFlags.value & 0x0001))
                        more := true
                }
                break
            }
            else if (type != 3 && type != 4)
                break
            nextPos := headerEnd + dataSize
            if (nextPos <= pos || nextPos > size)
                break
            pos := nextPos
        }
        if (sawMain && isVolume)
        {
            result.detected := true
            result.needsMoreVolumes := more || !endFound
        }
        return result
    }

    ; 7z 起始头记录的整包应有字节数（32 + NextHeaderOffset + NextHeaderSize）；
    ; 不是 7z 或头部无效时返回 0。用于判断 .7z.001 后是否缺后续分卷。
    static SevenZipTotalSize(path)
    {
        if !path || !FileExist(path) || DirExist(path)
            return 0
        f := 0
        try
        {
            size := FileGetSize(path)
            if (size < 32)
                return 0
            f := FileOpen(path, "r")
            if !f
                return 0
            h := this.ReadAt(f, 0, 32)
            if (h.len != 32 || !this.Matches(h.buf, 0, [0x37, 0x7A, 0xBC, 0xAF, 0x27, 0x1C]))
                return 0
            if (NumGet(h.buf, 6, "UChar") != 0 || NumGet(h.buf, 7, "UChar") > 4)
                return 0
            if (this.Crc32(h.buf, 12, 20) != NumGet(h.buf, 8, "UInt"))
                return 0
            nextOff := NumGet(h.buf, 12, "Int64")
            nextSize := NumGet(h.buf, 20, "Int64")
            if (nextOff < 0 || nextSize < 1)
                return 0
            total := 32 + nextOff + nextSize
            if (total < 32)
                return 0
            return total
        }
        catch
            return 0
        finally
        {
            if IsObject(f)
                try f.Close()
        }
    }

    static IsZipStart(path)
    {
        if !path || !FileExist(path) || DirExist(path)
            return false
        f := 0
        try
        {
            f := FileOpen(path, "r")
            if !f
                return false
            h := this.ReadAt(f, 0, 4)
            if (h.len != 4)
                return false
            magic := NumGet(h.buf, 0, "UInt")
            return magic = 0x04034B50 || magic = 0x06054B50 || magic = 0x06064B50 || magic = 0x07064B50
        }
        catch
            return false
        finally
        {
            if IsObject(f)
                try f.Close()
        }
    }

    ; 文件尾部是否存在 ZIP EOCD 记录（原始分卷 .zip.001/.002 的最后一卷应带 EOCD）。
    static HasZipEndRecord(path)
    {
        if !path || !FileExist(path) || DirExist(path)
            return false
        f := 0
        try
        {
            size := FileGetSize(path)
            if (size < 22)
                return false
            f := FileOpen(path, "r")
            if !f
                return false
            tailLen := Min(size, 65557)
            tail := this.ReadAt(f, size - tailLen, tailLen)
            if (tail.len != tailLen)
                return false
            i := tailLen - 22
            while (i >= 0)
            {
                if (NumGet(tail.buf, i, "UInt") = 0x06054B50)
                {
                    commentLen := NumGet(tail.buf, i + 20, "UShort")
                    if (i + 22 + commentLen <= tailLen)
                        return true
                }
                i--
            }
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

    ; ---------- 基础工具 ----------

    static ReadAt(f, pos, count)
    {
        if (count < 1)
            return { buf: 0, len: 0 }
        buf := Buffer(count)
        f.Seek(pos)
        return { buf: buf, len: f.RawRead(buf, count) }
    }

    static Matches(buf, off, bytes)
    {
        for i, b in bytes
            if (NumGet(buf, off + i - 1, "UChar") != b)
                return false
        return true
    }

    static ReadVint(buf, start, len)
    {
        value := 0
        shift := 0
        i := 0
        while (i < 10 && start + i < len)
        {
            b := NumGet(buf, start + i, "UChar")
            ; 64 位 vint 最多 10 字节，第 10 字节只允许最低 1 位，其余位会让结果溢出/变负。
            if (i = 9 && (b & 0xFE))
                return ""
            value |= (b & 0x7F) << shift
            if (value < 0)
                return ""
            i++
            if !(b & 0x80)
                return { value: value, len: i }
            shift += 7
        }
        return ""
    }

    static Crc32(buf, start, len)
    {
        if (len < 1)
            return 0
        ; ntdll 的 RtlComputeCrc32(0, ...) 就是标准 CRC32，比在 AHK 里逐字节算快得多。
        return DllCall("ntdll\RtlComputeCrc32", "UInt", 0, "Ptr", buf.Ptr + start, "UInt", len, "UInt")
    }
}
