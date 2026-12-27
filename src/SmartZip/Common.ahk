; SmartZip 流程分区（Common.ahk）：由 SmartZip.ahk 的 class SmartZip 通过 #Include 组成。

    SetFail(reason)
    {
        if !this.failReason
            this.failReason := reason
    }

    ExitReason(code)
    {
        switch code
        {
            case 1: return "解压完成但有警告（部分文件可能未解压）"
            case 2: return "解压失败（压缩包损坏、密码错误或磁盘空间不足）"
            case 7: return "解压失败（命令行参数错误）"
            case 8: return "解压失败（内存不足）"
            case 255: return "已取消解压或密码输入"
            default: return "解压失败（7-Zip 退出码 " code "）"
        }
    }

    AddFailure(file, reason)
    {
        this.AddStep("ERROR: " reason)
        if !file && !reason
            return
        for f in this.failures
            if (f.file = file) && (f.reason = reason)
                return
        this.failures.Push({ file: file, reason: reason })
    }

    AddSkip(file, reason)
    {
        for s in this.skips
            if s.file = file
                return
        this.skips.Push({ file: file, reason: reason })
    }

    AddOutput(path)
    {
        if !path || !FileExist(path)
            return

        if !this.HasOwnProp("outputOwners")
            this.outputOwners := Map()
        path := WatchNormalizePath(path)
        key := WatchPathKey(path)
        for out in this.outputs
        {
            outKey := WatchPathKey(out)
            if outKey = key
                return
            if DirExist(out) && WatchPathIsUnder(key, outKey)
                return
        }

        if DirExist(path)
        {
            kept := []
            for out in this.outputs
            {
                outKey := WatchPathKey(out)
                if !WatchPathIsUnder(outKey, key)
                    kept.Push(out)
                else if this.outputOwners.Has(outKey)
                    this.outputOwners.Delete(outKey)
            }
            this.outputs := kept
        }

        this.outputs.Push(path)
        this.outputOwners[key] := this.HasOwnProp("activeRootId") ? this.activeRootId : 0
    }

    MarkStage(name)
    {
        for s in this.stageList
            if s = name
                return
        this.stageList.Push(name)
    }

    PreviewRulesKey()
    {
        parts := []
        for key in ["extractToSameNameFolder", "nesting", "nestingMuilt"]
            parts.Push(ini.%key%)
        for section in ["excludeExt", "excludeName", "renameExt", "renameName", "renameExp", "deleteExp"]
        {
            loop 200
            {
                value := ini.Read(A_Index, "", section)
                if value = ""
                    break
                parts.Push(value)
            }
        }
        key := ""
        for part in parts
            key .= part "|"
        crc := DllCall("ntdll\RtlComputeCrc32", "UInt", 0, "Str", key, "UInt", StrLen(key) * 2, "UInt")
        return Format("{:08X}", crc & 0xFFFFFFFF)
    }

    TaskPaths(paths)
    {
        args := ""
        for path in paths
            args .= ' "' RegExReplace(path, '\\+$', '$0$0') '"'
        return args
    }

    JoinFileNames(names, limit := 5) => ArchiveDetect.JoinNames(names, limit)

    BaseName(path) => ArchiveDetect.FileName(path)

    ArchiveSetSize(vol) => ArchiveDetect.SetSize(vol)

    IsSingleOutput(topLevelCount, fileCount) => topLevelCount = 1 || fileCount = 1

    ; 解压前确认源文件可读（共享冲突/权限不足时给出准确原因，而不是误报“格式不支持/已损坏”）。
    PathReadable(path)
    {
        try
        {
            if !path || !FileExist(path) || DirExist(path)
                return false
            f := FileOpen(path, "r")
            if !f
                return false
            f.Close()
            return true
        }
        catch
            return false
    }

    ; 把未捕获的系统异常转换为用户可读的场景原因（保留原异常文本便于排查）。
    FriendlyExecutionError(err)
    {
        msg := ""
        try msg := err.Message
        catch
        {
            try msg := String(err)
            catch
                msg := "未知错误"
        }
        low := StrLower(msg)
        dir := this.HasProp("defaultDir") && this.defaultDir ? "：" this.defaultDir : ""
        if InStr(msg, "拒绝访问") || InStr(low, "access is denied") || InStr(msg, "(5)")
            return "无法写入输出文件夹（拒绝访问，权限不足或目标为只读）" dir
        if InStr(msg, "另一个程序正在使用") || InStr(low, "being used by another process")
            || InStr(low, "sharing violation") || InStr(msg, "(32)")
            return "文件正被其他程序占用，无法访问" dir
        if InStr(msg, "磁盘空间不足") || InStr(low, "not enough space") || InStr(low, "disk full") || InStr(msg, "(112)")
            return "磁盘空间不足，无法写入输出文件夹" dir
        if InStr(msg, "找不到路径") || InStr(low, "cannot find the path") || InStr(msg, "(3)")
            return "找不到输出路径或父文件夹不存在" dir
        return "程序异常：" msg
    }

