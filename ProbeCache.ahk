; 试密码续跑记录：按压缩包保存"试过且失败"的候选密码（只存 64 位哈希，不存明文）。
; 候选数不超过 BloomThreshold 时用精确哈希集合；超过阈值自动换成布隆过滤器，
; 用很低的误判率换更小的内存和磁盘占用。
; 记录按压缩包指纹（路径 + 大小 + 修改时间）分开存，压缩包一变旧记录就失效。
class ProbeCache
{
    static BloomThreshold := 10000
    static BloomBitsPerItem := 24
    static BloomHashes := 4
    static MaxAgeDays := 30
    static lastCleanup := 0
    static baseDir := ""

    static Dir()
    {
        if this.baseDir
            return this.baseDir
        base := EnvGet("LOCALAPPDATA")
        if !base
            base := EnvGet("APPDATA")
        if !base
            base := A_Temp
        this.baseDir := base "\SmartZip\Probe"
        return this.baseDir
    }

    ; 两个不同种子的 CRC32 拼成 64 位，够续跑去重用；候选密码不会以明文落盘。
    static Hash64(text)
    {
        bytes := StrLen(text) * 2
        h1 := DllCall("ntdll\RtlComputeCrc32", "UInt", 0, "Str", text, "UInt", bytes, "UInt")
        h2 := DllCall("ntdll\RtlComputeCrc32", "UInt", 0xFFFFFFFF, "Str", text, "UInt", bytes, "UInt")
        return Format("{:08x}{:08x}", h1, h2)
    }

    static ArchiveKey(path)
    {
        size := 0
        mtime := ""
        try
        {
            size := FileGetSize(path)
            mtime := FileGetTime(path, "M")
        }
        return this.Hash64(path "|" size "|" mtime)
    }

    static FileFor(key) => this.Dir() "\" key ".txt"

    ; 打开（或新建）某个压缩包的续跑记录。
    static Open(key, candidates)
    {
        cache := { key: key, path: this.FileFor(key), mode: "", capacity: 0, count: 0
            , hashes: Map(), bits: 0, bitCount: 0, dirty: false }
        try
        {
            this.Cleanup()
            if FileExist(cache.path)
                this.Read(cache)
            if !cache.mode
                this.Reset(cache, candidates)
            else if cache.mode = "exact" && candidates > this.BloomThreshold
                this.ConvertToBloom(cache, candidates)
            else if cache.mode = "bloom" && cache.capacity < candidates
                this.Reset(cache, candidates)
        }
        catch
            this.Reset(cache, candidates)
        return cache
    }

    static Reset(cache, candidates)
    {
        cache.count := 0
        cache.dirty := true
        if candidates > this.BloomThreshold
        {
            cache.mode := "bloom"
            ;留 1.5 倍余量：密码库少量增加时不至于把整张位图作废
            cache.capacity := Max(1, Ceil(candidates * 1.5))
            cache.bitCount := Max(1024, Ceil(cache.capacity * this.BloomBitsPerItem / 8) * 8)
            cache.bits := Buffer(cache.bitCount // 8, 0)
        }
        else
        {
            cache.mode := "exact"
            cache.capacity := candidates
            cache.hashes := Map()
        }
    }

    static ConvertToBloom(cache, candidates)
    {
        old := cache.hashes
        cache.mode := "bloom"
        cache.capacity := Max(1, Ceil(candidates * 1.5))
        cache.bitCount := Max(1024, Ceil(cache.capacity * this.BloomBitsPerItem / 8) * 8)
        cache.bits := Buffer(cache.bitCount // 8, 0)
        cache.count := 0
        for hash in old
        {
            this.BloomSet(cache, hash)
            cache.count++
        }
        cache.hashes := Map()
        cache.dirty := true
    }

    static Read(cache)
    {
        lines := StrSplit(FileRead(cache.path, "UTF-8-RAW"), "`n", "`r")
        header := Map()
        dataStart := 0
        i := 1
        while i <= lines.Length
        {
            line := lines[i]
            if line = "data"
            {
                dataStart := i + 1
                break
            }
            if RegExMatch(line, "^([a-z]+)=(.*)$", &m)
                header[m[1]] := m[2]
            i++
        }
        if !dataStart || header.Get("key", "") != cache.key
            throw Error("probe cache 格式不符")

        cache.capacity := Integer(header.Get("capacity", "0"))
        cache.count := Integer(header.Get("count", "0"))
        cache.dirty := false
        mode := header.Get("mode", "")
        if mode = "exact"
        {
            cache.mode := "exact"
            cache.hashes := Map()
            i := dataStart
            while i <= lines.Length
            {
                if RegExMatch(lines[i], "^[0-9a-f]{16}$")
                    cache.hashes[lines[i]] := true
                i++
            }
            cache.count := cache.hashes.Count
        }
        else if mode = "bloom"
        {
            cache.mode := "bloom"
            cache.bitCount := Integer(header.Get("m", "0"))
            if cache.bitCount < 8 || Mod(cache.bitCount, 8) != 0
                throw Error("probe cache 位图损坏")
            data := ""
            i := dataStart
            while i <= lines.Length
            {
                data .= lines[i]
                i++
            }
            this.DecodeBloom(cache, data)
        }
        else
            throw Error("probe cache 未知模式")
    }

    static DecodeBloom(cache, b64)
    {
        size := 0
        DllCall("crypt32\CryptStringToBinaryW", "Str", b64, "UInt", StrLen(b64), "UInt", 0x1
            , "Ptr", 0, "UIntP", &size, "Ptr", 0, "Ptr", 0)
        if size != cache.bitCount // 8
            throw Error("probe cache 位图长度不符")
        buf := Buffer(size, 0)
        if !DllCall("crypt32\CryptStringToBinaryW", "Str", b64, "UInt", StrLen(b64), "UInt", 0x1
            , "Ptr", buf.Ptr, "UIntP", &size, "Ptr", 0, "Ptr", 0)
            throw Error("probe cache 位图解码失败")
        cache.bits := buf
    }

    static EncodeBloom(cache)
    {
        size := cache.bits.Size
        chars := 0
        DllCall("crypt32\CryptBinaryToStringW", "Ptr", cache.bits.Ptr, "UInt", size, "UInt", 0x40000001
            , "Ptr", 0, "UIntP", &chars)
        if !chars
            throw Error("probe cache 位图编码失败")
        buf := Buffer(chars * 2, 0)
        cap := chars
        if !DllCall("crypt32\CryptBinaryToStringW", "Ptr", cache.bits.Ptr, "UInt", size, "UInt", 0x40000001
            , "Ptr", buf.Ptr, "UIntP", &cap)
            throw Error("probe cache 位图编码失败")
        return StrGet(buf.Ptr, "UTF-16")
    }

    static Has(cache, hash)
    {
        if cache.mode = "exact"
            return cache.hashes.Has(hash)
        return this.BloomHas(cache, hash)
    }

    static Add(cache, hash)
    {
        if cache.mode = "exact"
        {
            if !cache.hashes.Has(hash)
                cache.hashes[hash] := true, cache.count++, cache.dirty := true
            return
        }
        if !this.BloomHas(cache, hash)
        {
            this.BloomSet(cache, hash)
            cache.count++
            cache.dirty := true
        }
    }

    static BloomHas(cache, hash)
    {
        h1 := Integer("0x" SubStr(hash, 1, 8))
        h2 := Integer("0x" SubStr(hash, 9, 8)) | 1
        m := cache.bitCount
        loop this.BloomHashes
        {
            idx := Mod(h1 + (A_Index - 1) * h2, m)
            if !(NumGet(cache.bits, idx >> 3, "UChar") & (1 << (idx & 7)))
                return false
        }
        return true
    }

    static BloomSet(cache, hash)
    {
        h1 := Integer("0x" SubStr(hash, 1, 8))
        h2 := Integer("0x" SubStr(hash, 9, 8)) | 1
        m := cache.bitCount
        loop this.BloomHashes
        {
            idx := Mod(h1 + (A_Index - 1) * h2, m)
            byte := idx >> 3
            NumPut("UChar", NumGet(cache.bits, byte, "UChar") | (1 << (idx & 7)), cache.bits, byte)
        }
    }

    static Flush(cache)
    {
        if !cache.dirty
            return true
        text := "v1`nkey=" cache.key "`nmode=" cache.mode "`ncapacity=" cache.capacity "`ncount=" cache.count "`n"
        if cache.mode = "bloom"
        {
            text .= "m=" cache.bitCount "`n"
            try data := this.EncodeBloom(cache)
            catch
                return false
            text .= "data`n" data "`n"
        }
        else
        {
            text .= "data`n"
            for hash in cache.hashes
                text .= hash "`n"
        }

        dir := this.Dir()
        try DirCreate(dir)
        catch
            return false
        tmp := cache.path ".tmp." DllCall("GetCurrentProcessId", "UInt")
        try
        {
            f := FileOpen(tmp, "w", "UTF-8-RAW")
            try f.Write(text)
            finally f.Close()
            FileMove(tmp, cache.path, 1)
        }
        catch
        {
            try FileDelete(tmp)
            return false
        }
        cache.dirty := false
        return true
    }

    static Delete(cache)
    {
        cache.dirty := false
        if FileExist(cache.path)
            try FileDelete(cache.path)
    }

    static Cleanup()
    {
        if this.lastCleanup && (A_TickCount - this.lastCleanup < 3600000)
            return
        this.lastCleanup := A_TickCount
        dir := this.Dir()
        if !DirExist(dir)
            return
        cutoff := DateAdd(A_Now, -this.MaxAgeDays, "Days")
        loop files dir "\*.txt"
        {
            try
            {
                if FileGetTime(A_LoopFileFullPath, "M") < cutoff
                    FileDelete(A_LoopFileFullPath)
            }
        }
    }
}
