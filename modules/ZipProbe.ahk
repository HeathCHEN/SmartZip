; SmartZip 公共核心：ZIP 尾部/目录加密信息与 ZipCrypto/AES 轻量校验（预览/检测共用）。
; 纯函数无 UI 依赖；从原 ArchivePreview 抽出，行为保持不变。
class ZipProbe
{
    static ParseZipEncryption(path)
    {
        f := 0
        try
        {
            f := FileOpen(path, "r")
            if !f
                return ""
            size := f.Length
            if size < 22
                return ""
            tailLen := Min(size, 65557)
            f.Seek(size - tailLen)
            tail := Buffer(tailLen)
            if f.RawRead(tail, tailLen) != tailLen
                return ""
            eocd := -1
            i := tailLen - 22
            while i >= 0
            {
                if NumGet(tail, i, "UInt") = 0x06054B50
                {
                    commentLen := NumGet(tail, i + 20, "UShort")
                    if i + 22 + commentLen <= tailLen
                    {
                        eocd := i
                        break
                    }
                }
                i--
            }
            if eocd < 0
                return ""
            eocdAbs := size - tailLen + eocd
            cdSize := NumGet(tail, eocd + 12, "UInt")
            cdOff := NumGet(tail, eocd + 16, "UInt")
            cdAbs := 0
            ; Zip64：目录后紧跟 Zip64 EOCD(56) + 定位器(20) + EOCD(22)，用它们修正目录起点。
            if eocdAbs >= 76
            {
                f.Seek(eocdAbs - 20)
                locator := Buffer(20)
                if f.RawRead(locator, 20) = 20 && NumGet(locator, 0, "UInt") = 0x07064B50
                {
                    z64 := eocdAbs - 76
                    f.Seek(z64)
                    record := Buffer(56)
                    if f.RawRead(record, 56) = 56 && NumGet(record, 0, "UInt") = 0x06064B50
                    {
                        cdSize := NumGet(record, 40, "UInt64")
                        cdOff := NumGet(record, 48, "UInt64")
                        cdAbs := z64 - cdSize
                    }
                }
            }
            if !cdAbs
                cdAbs := eocdAbs - cdSize
            zipStart := cdAbs - cdOff
            if zipStart < 0
                return ""
            cdEnd := cdAbs + cdSize
            pos := cdAbs
            while pos + 46 <= cdEnd
            {
                f.Seek(pos)
                h := Buffer(46)
                if f.RawRead(h, 46) != 46
                    return ""
                if NumGet(h, 0, "UInt") != 0x02014B50
                    return ""
                flags := NumGet(h, 8, "UShort")
                method := NumGet(h, 10, "UShort")
                usize := NumGet(h, 20, "UInt")
                csize := NumGet(h, 24, "UInt")
                nameLen := NumGet(h, 28, "UShort")
                extraLen := NumGet(h, 30, "UShort")
                commentLen := NumGet(h, 32, "UShort")
                localOff := NumGet(h, 42, "UInt")
                if flags & 1
                {
                    strength := 0
                    extra := Buffer(extraLen > 0 ? extraLen : 1)
                    if extraLen
                    {
                        f.Seek(pos + 46 + nameLen)
                        if f.RawRead(extra, extraLen) != extraLen
                            return ""
                        j := 0
                        while j + 4 <= extraLen
                        {
                            id := NumGet(extra, j, "UShort")
                            sz := NumGet(extra, j + 2, "UShort")
                            if id = 0x9901 && sz >= 7
                                strength := NumGet(extra, j + 8, "UChar")
                            else if id = 1 && localOff = 0xFFFFFFFF && sz >= 8
                            {
                                off := j + 4
                                if usize = 0xFFFFFFFF
                                    off += 8
                                if csize = 0xFFFFFFFF
                                    off += 8
                                if off + 8 <= j + 4 + sz
                                    localOff := NumGet(extra, off, "UInt64")
                            }
                            j += 4 + sz
                        }
                    }
                    if method != 99 || strength < 1 || strength > 3
                    {
                        ; 传统 ZipCrypto：读 12 字节加密头并取校验字节（bit 3 置位用修改时间高字节，
                        ; 否则用 CRC 高字节），让 3.1GB 这类大条目也能快速校验密码。
                        if method = 99
                            return { kind: "other" }
                        f.Seek(zipStart + localOff)
                        lh := Buffer(30)
                        if f.RawRead(lh, 30) != 30 || NumGet(lh, 0, "UInt") != 0x04034B50
                            return ""
                        dataOff := zipStart + localOff + 30 + NumGet(lh, 26, "UShort") + NumGet(lh, 28, "UShort")
                        f.Seek(dataOff)
                        zh := Buffer(12)
                        if f.RawRead(zh, 12) != 12
                            return ""
                        header := Buffer(12)
                        DllCall("ntdll\RtlMoveMemory", "Ptr", header, "Ptr", zh, "UPtr", 12)
                        check := (flags & 8)
                            ? ((NumGet(h, 12, "UShort") >> 8) & 0xFF)
                            : ((NumGet(h, 16, "UInt") >> 24) & 0xFF)
                        return { kind: "zipcrypto", header: header, check: check }
                    }
                    keyLen := 32, saltLen := 16
                    if strength = 1
                        keyLen := 16, saltLen := 8
                    else if strength = 2
                        keyLen := 24, saltLen := 12
                    f.Seek(zipStart + localOff)
                    lh := Buffer(30)
                    if f.RawRead(lh, 30) != 30 || NumGet(lh, 0, "UInt") != 0x04034B50
                        return ""
                    dataOff := zipStart + localOff + 30 + NumGet(lh, 26, "UShort") + NumGet(lh, 28, "UShort")
                    f.Seek(dataOff)
                    sp := Buffer(saltLen + 2)
                    if f.RawRead(sp, saltLen + 2) != saltLen + 2
                        return ""
                    salt := Buffer(saltLen)
                    DllCall("ntdll\RtlMoveMemory", "Ptr", salt, "Ptr", sp, "UPtr", saltLen)
                    return { kind: "aes", keyLen: keyLen, saltLen: saltLen, salt: salt, pv0: NumGet(sp, saltLen, "UChar"), pv1: NumGet(sp, saltLen + 1, "UChar") }
                }
                pos += 46 + nameLen + extraLen + commentLen
            }
            return ""
        }
        finally
        {
            if f
                f.Close()
        }
    }


    static CheckZipAesPassword(info, password)
    {
        pass := Buffer(StrPut(password, "UTF-8"))
        if pass.Size <= 1
            return false
        StrPut(password, pass, "UTF-8")
        total := info.keyLen * 2 + 2
        derived := Buffer(total)
        provider := 0
        try
        {
            if DllCall("bcrypt\BCryptOpenAlgorithmProvider", "Ptr*", &provider, "WStr", "SHA1", "Ptr", 0, "UInt", 8, "Int")
                return false
            if DllCall("bcrypt\BCryptDeriveKeyPBKDF2", "Ptr", provider, "Ptr", pass, "UInt", pass.Size - 1
                , "Ptr", info.salt, "UInt", info.saltLen, "UInt64", 1000, "Ptr", derived, "UInt", total, "UInt", 0, "Int")
                return false
            return NumGet(derived, info.keyLen * 2, "UChar") = info.pv0
                && NumGet(derived, info.keyLen * 2 + 1, "UChar") = info.pv1
        }
        finally
        {
            DllCall("ntdll\RtlZeroMemory", "Ptr", pass, "UPtr", pass.Size)
            if provider
                DllCall("bcrypt\BCryptCloseAlgorithmProvider", "Ptr", provider, "UInt", 0)
        }
    }

    ; 传统 ZipCrypto（PKWARE 加密）密码校验：只解密 12 字节加密头并比对最后一个校验字节。
    ; 这样目录不加密但条目加密、且唯一条目超过 16MB 的 ZIP（例如 3.1GB 的 .zKiQp/.KQ 包）
    ; 也能在密码库自动尝试时命中，不会再因为 TestEncryptedEntry 超限返回 unknown 被误判为未命中。

    static CheckZipCryptoPassword(info, password)
    {
        pass := Buffer(StrPut(password, "UTF-8"))
        if pass.Size <= 1
            return false
        StrPut(password, pass, "UTF-8")
        key0 := 0x12345678, key1 := 0x23456789, key2 := 0x34567890
        one := Buffer(1)
        try
        {
            loop pass.Size - 1
            {
                NumPut("UChar", NumGet(pass, A_Index - 1, "UChar"), one)
                key0 := ZipProbe.ZipCryptoCrc(key0, one)
                key1 := ((key1 + (key0 & 0xFF)) * 134775813 + 1) & 0xFFFFFFFF
                NumPut("UChar", (key1 >> 24) & 0xFF, one)
                key2 := ZipProbe.ZipCryptoCrc(key2, one)
            }
            header := info.header
            loop 12
            {
                temp := (key2 | 2) & 0xFFFF
                plain := NumGet(header, A_Index - 1, "UChar") ^ (((temp * (temp ^ 1)) >> 8) & 0xFF)
                if A_Index = 12
                    return plain = info.check
                NumPut("UChar", plain, one)
                key0 := ZipProbe.ZipCryptoCrc(key0, one)
                key1 := ((key1 + (key0 & 0xFF)) * 134775813 + 1) & 0xFFFFFFFF
                NumPut("UChar", (key1 >> 24) & 0xFF, one)
                key2 := ZipProbe.ZipCryptoCrc(key2, one)
            }
            return false
        }
        finally
        {
            DllCall("ntdll\RtlZeroMemory", "Ptr", pass, "UPtr", pass.Size)
        }
    }


    static ZipCryptoCrc(crc, byteBuf)
    {
        ; RtlComputeCrc32 返回的是带前后取反的完整 CRC，这里还原成 ZipCrypto 逐字节更新用的原始 CRC。
        inverted := DllCall("ntdll\RtlComputeCrc32", "UInt", (crc ^ 0xFFFFFFFF) & 0xFFFFFFFF, "Ptr", byteBuf, "UInt", 1, "UInt")
        return (inverted ^ 0xFFFFFFFF) & 0xFFFFFFFF
    }


    static ParseZipTail(path)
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
                name := ZipProbe.DecodeZipEntryName(nameBuf, nameLen, flags)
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


    static DecodeZipEntryName(buf, len, flags)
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


    static WildcardMatch(name, pattern)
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


    static HasArchiveHead(path)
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


}
