class NetworkCopy
{
    static BlockSize := 4194304

    static IsRemote(path)
    {
        path := StrReplace(path, "/", "\")
        if SubStr(path, 1, 8) = "\\?\UNC\"
            return true
        if SubStr(path, 1, 4) = "\\?\"
            path := SubStr(path, 5)
        if SubStr(path, 1, 2) = "\\"
            return SubStr(path, 1, 4) != "\\.\"
        SplitPath(path, , , , , &drive)
        if !drive
        {
            if SubStr(A_WorkingDir, 1, 2) = "\\"
                return true
            SplitPath(A_WorkingDir, , , , , &drive)
        }
        return drive && DllCall("GetDriveTypeW", "Str", drive "\", "UInt") = 4
    }

    static NativePath(path)
    {
        ; 暂存目录增加了一层路径，Win32 文件操作使用长路径格式。
        if SubStr(path, 1, 4) = "\\?\"
            return path
        full := Buffer(65536)
        length := DllCall("GetFullPathNameW", "Str", path, "UInt", full.Size // 2, "Ptr", full, "Ptr", 0, "UInt")
        if !length
            throw OSError(A_LastError, -1, "无法解析复制路径")
        if length >= full.Size // 2
            throw Error("复制路径过长")
        path := StrGet(full, length, "UTF-16")
        return SubStr(path, 1, 2) = "\\" ? "\\?\UNC\" SubStr(path, 3) : "\\?\" path
    }

    __New(owner, from, isDir, destBase, ui, stat, totalFiles, totalBytes)
    {
        this.owner := owner
        this.from := from
        this.isDir := isDir
        this.ui := ui
        this.stat := stat
        this.totalFiles := totalFiles
        this.totalBytes := totalBytes
        this.buf := Buffer(NetworkCopy.BlockSize)
        this.verifyBuf := Buffer(NetworkCopy.BlockSize)

        ; 重新解压时，已有的产物可能让源名称多出 _1、_2 等后缀。
        ; 共用暂存位置的文件仍会逐块与当前源文件比较。
        SplitPath(from, &name, &parent, &ext, &stem)
        if this.isDir
            stem := name, ext := ""
        key := StrLower(parent "\" RegExReplace(stem, "(?:_\d+)+$") "|" ext "|" this.isDir)
        hash := NetworkCopyHash()
        keyBuf := Buffer(StrPut(key, "UTF-8"))
        StrPut(key, keyBuf, "UTF-8")
        hash.Add(keyBuf, keyBuf.Size - 1)
        this.stageName := ".smartzip-copy-" hash.Finish() ".partial"
        this.stage := NetworkCopy.NativePath(destBase this.stageName)
        this.payload := this.stage "\data"
    }

    Run(dest, published)
    {
        ; Windows 的网络断开、路径暂时不可达和超时错误。
        static reconnectErrors := ",53,54,55,59,64,67,121,1201,1203,1222,1231,1232,1236,1460,2250,"
        startFiles := this.stat.files
        startBytes := this.stat.bytes
        loop 4
        {
            this.stat.files := startFiles
            this.stat.bytes := startBytes
            this.resumed := 0
            if this.owner.copyCancelled
                return dest
            try
                return this.Attempt(dest, published)
            catch as err
            {
                if this.owner.copyCancelled
                    return dest
                retryable := err is OSError && InStr(reconnectErrors, "," err.Number ",")
                if A_Index = 4 || !retryable
                {
                    this.stat.files := startFiles
                    this.stat.bytes := startBytes
                    detail := (err is OSError && err.Extra) ? err.Extra "：" err.Message : err.Message
                    throw Error(detail "。再次执行时会校验已有的暂存数据。")
                }
                this.owner.AddStep("网络复制中断，准备续传: " this.from)
                this.Update(this.from, "等待网络后重试", true)
                Sleep(1000 * A_Index)
            }
        }
    }

    Attempt(dest, published)
    {
        this.EnsureDirectory(this.stage)
        lock := this.Open(this.stage "\lock", 0x40010000, 0, 4, "无法锁定复制暂存目录", 0x04000080)
        try
        {
            try FileSetAttrib("+H", this.stage)
            SplitPath(this.from, &label)
            this.CopyEntry(NetworkCopy.NativePath(this.from), this.payload, this.isDir, label)
            if this.owner.copyCancelled
                return dest

            ; 同目录内无覆盖改名，完整文件或目录一次性出现在正式位置。
            baseDest := dest
            loop 10
            {
                dest := this.owner.PathDupl(baseDest, this.isDir)
                nativeDest := NetworkCopy.NativePath(dest)
                if DllCall("MoveFileExW", "Str", this.payload, "Str", nativeDest, "UInt", 8)
                {
                    published[dest] := true
                    if this.resumed
                        this.owner.AddStep("已续传: " this.owner.SizeText(this.resumed) "（" dest "）")
                    this.owner.AddStep("SHA-256 校验通过: " dest)
                    return dest
                }
                errorCode := A_LastError
                if !FileExist(dest)
                    throw OSError(errorCode, -1, "无法发布已校验的目标")
            }
            throw Error("目标名称持续被其他复制任务占用")
        }
        finally
        {
            if this.owner.copyCancelled
            {
                if this.owner.copyCancelCleanup
                {
                    try
                        this.RemoveEntry(this.payload)
                    catch as err
                        this.owner.AddStep("无法清理复制暂存: " this.stage "（" err.Message "）")
                }
                else if FileExist(this.payload)
                    this.owner.AddStep("已保留续传数据: " this.stage)
            }
            DllCall("CloseHandle", "Ptr", lock)
            try DirDelete(this.stage)
        }
    }

    CopyEntry(from, target, isDir, label)
    {
        if this.owner.copyCancelled
            return
        attrs := FileExist(target)
        if attrs && (!!InStr(attrs, "D") != isDir)
            this.RemoveEntry(target)
        if !isDir
        {
            this.CopyFile(from, target, label)
            if !this.owner.copyCancelled
                this.stat.files++
            return
        }

        this.EnsureDirectory(target)
        expected := Map()
        expected.CaseSense := "Off"
        for entry in this.DirectoryEntries(from)
        {
            if this.owner.copyCancelled
                return
            if entry.name = this.stageName
                throw Error("复制目标文件夹位于源文件夹内部")
            expected[entry.name] := true
            childLabel := label "\" entry.name
            this.CopyEntry(from "\" entry.name, target "\" entry.name, entry.isDir, childLabel)
        }
        ; 重新解压后若少了文件，清除暂存树中已经不属于当前目录的条目。
        if !this.owner.copyCancelled
            for entry in this.DirectoryEntries(target)
                if !expected.Has(entry.name)
                    this.RemoveEntry(target "\" entry.name)
    }

    CopyFile(from, target, label)
    {
        ; 允许删除或改名源文件，校验期间禁止写入同一个源文件。
        hIn := this.Open(from, 0x80000000, 5, 3, "无法打开源文件")
        hOut := 0
        try
        {
            hOut := this.Open(target, 0xC0000000, 0, 4, "无法打开目标暂存文件")
            size := this.FileSize(hIn)
            stagedSize := this.FileSize(hOut)
            sourceHash := NetworkCopyHash()
            targetHash := NetworkCopyHash()
            offset := 0, verified := 0
            while offset < size
            {
                if this.owner.copyCancelled
                    return
                count := Min(NetworkCopy.BlockSize, size - offset)
                this.Read(hIn, this.buf, count, "读取源文件")
                sourceHash.Add(this.buf, count)
                if offset + count <= stagedSize
                {
                    this.Read(hOut, this.verifyBuf, count, "读取已有暂存数据")
                    if DllCall("ntdll\RtlCompareMemory", "Ptr", this.buf, "Ptr", this.verifyBuf, "UPtr", count, "UPtr") = count
                    {
                        targetHash.Add(this.verifyBuf, count)
                        verified += count
                        this.resumed += count
                        offset += count
                        this.stat.bytes += count
                        this.Update(label, "正在校验续传数据")
                        continue
                    }
                    this.Seek(hOut, offset)
                }
                ; 发现缺损后重写剩余连续数据，短写也能在下次从最后一个完整块恢复。
                stagedSize := offset
                if !DllCall("WriteFile", "Ptr", hOut, "Ptr", this.buf, "UInt", count, "UInt*", &written := 0, "Ptr", 0)
                    throw OSError(A_LastError, -1, "写入目标暂存文件失败")
                if written != count
                    throw Error("目标暂存文件写入不完整")
                offset += count
                this.stat.bytes += count
                this.Update(label, "正在复制")
            }
            if this.owner.copyCancelled
                return
            if !DllCall("SetEndOfFile", "Ptr", hOut)
                throw OSError(A_LastError, -1, "无法设置目标文件长度")
            if !DllCall("FlushFileBuffers", "Ptr", hOut)
                throw OSError(A_LastError, -1, "无法刷新目标暂存文件")

            ; 已有分块已从目标读入哈希，只需回读本次写入的后半段。
            remaining := size - verified
            if remaining
            {
                this.Update(label, "正在校验 SHA-256")
                this.Seek(hOut, verified)
            }
            while remaining
            {
                if this.owner.copyCancelled
                    return
                count := Min(NetworkCopy.BlockSize, remaining)
                this.Read(hOut, this.verifyBuf, count, "回读目标暂存文件")
                targetHash.Add(this.verifyBuf, count)
                remaining -= count
                this.Update(label, "正在校验 SHA-256")
            }
            if sourceHash.Finish() != targetHash.Finish()
                throw Error("SHA-256 校验失败：" label)

            ; 保留原小文件复制时的创建和修改时间。
            created := Buffer(8), modified := Buffer(8)
            if DllCall("GetFileTime", "Ptr", hIn, "Ptr", created, "Ptr", 0, "Ptr", modified)
                DllCall("SetFileTime", "Ptr", hOut, "Ptr", created, "Ptr", 0, "Ptr", modified)
        }
        finally
        {
            if hOut
                DllCall("CloseHandle", "Ptr", hOut)
            DllCall("CloseHandle", "Ptr", hIn)
        }
    }

    Update(label, phase, force := false)
    {
        if force || A_TickCount - this.stat.lastTick > 80
        {
            this.stat.lastTick := A_TickCount
            this.owner.CopyGuiUpdate(this.ui, Min(this.stat.files + 1, this.totalFiles), this.totalFiles,
                this.stat.bytes, this.totalBytes, label, phase)
        }
    }

    Open(path, access, sharing, disposition, action, attrs := 0x80)
    {
        handle := DllCall("CreateFileW", "Str", path, "UInt", access, "UInt", sharing, "Ptr", 0,
            "UInt", disposition, "UInt", attrs, "Ptr", 0, "Ptr")
        if handle = -1
            throw OSError(A_LastError, -1, action)
        return handle
    }

    FileSize(handle)
    {
        if !DllCall("GetFileSizeEx", "Ptr", handle, "Int64*", &size := 0)
            throw OSError(A_LastError, -1, "无法获取文件大小")
        return size
    }

    Read(handle, buf, count, action)
    {
        if !DllCall("ReadFile", "Ptr", handle, "Ptr", buf, "UInt", count, "UInt*", &read := 0, "Ptr", 0)
            throw OSError(A_LastError, -1, action "失败")
        if read != count
            throw Error(action "不完整")
    }

    Seek(handle, offset)
    {
        if !DllCall("SetFilePointerEx", "Ptr", handle, "Int64", offset, "Ptr", 0, "UInt", 0)
            throw OSError(A_LastError, -1, "无法定位目标暂存文件")
    }

    EnsureDirectory(path)
    {
        if DllCall("CreateDirectoryW", "Str", path, "Ptr", 0)
            return
        errorCode := A_LastError
        if errorCode != 183 || !DirExist(path)
            throw OSError(errorCode, -1, "无法创建复制目录")
    }

    RemoveEntry(path)
    {
        if DirExist(path)
            DirDelete(path, true)
        else if FileExist(path)
            FileDelete(path)
    }

    DirectoryEntries(path)
    {
        ; 区分空目录和枚举中途失败，避免把不完整的目录当作成功。
        entries := []
        data := Buffer(592)
        handle := DllCall("FindFirstFileW", "Str", path "\*", "Ptr", data, "Ptr")
        if handle = -1
        {
            errorCode := A_LastError
            if errorCode = 2 && DirExist(path)
                return entries
            throw OSError(errorCode, -1, "无法读取复制目录")
        }
        try
        {
            loop
            {
                name := StrGet(data.Ptr + 44, "UTF-16")
                if name != "." && name != ".."
                {
                    attrs := NumGet(data, 0, "UInt")
                    if (attrs & 0x410) = 0x410
                        throw Error("复制目录包含重解析点：" path "\" name)
                    entries.Push({ name: name, isDir: !!(attrs & 0x10) })
                }
                if !DllCall("FindNextFileW", "Ptr", handle, "Ptr", data)
                {
                    if A_LastError != 18
                        throw OSError(A_LastError, -1, "读取复制目录中断")
                    break
                }
            }
        }
        finally DllCall("FindClose", "Ptr", handle)
        return entries
    }
}

class NetworkCopyHash
{
    handle := 0

    __New()
    {
        static algorithm := 0
        if !algorithm
            this.Check(DllCall("bcrypt\BCryptOpenAlgorithmProvider", "Ptr*", &algorithm, "WStr", "SHA256", "Ptr", 0, "UInt", 0))
        this.Check(DllCall("bcrypt\BCryptCreateHash", "Ptr", algorithm, "Ptr*", &handle := 0, "Ptr", 0,
            "UInt", 0, "Ptr", 0, "UInt", 0, "UInt", 0))
        this.handle := handle
    }

    __Delete()
    {
        if this.handle
            DllCall("bcrypt\BCryptDestroyHash", "Ptr", this.handle)
    }

    Add(buf, count)
    {
        this.Check(DllCall("bcrypt\BCryptHashData", "Ptr", this.handle, "Ptr", buf, "UInt", count, "UInt", 0))
    }

    Finish()
    {
        digest := Buffer(32)
        this.Check(DllCall("bcrypt\BCryptFinishHash", "Ptr", this.handle, "Ptr", digest, "UInt", digest.Size, "UInt", 0))
        hex := ""
        loop digest.Size
            hex .= Format("{:02x}", NumGet(digest, A_Index - 1, "UChar"))
        return hex
    }

    Check(status)
    {
        if status
            throw Error("SHA-256 运算失败（" Format("0x{:08X}", status & 0xFFFFFFFF) "）")
    }
}
