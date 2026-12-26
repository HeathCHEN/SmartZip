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

