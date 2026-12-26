; SmartZip 流程分区（Mojibake.ahk）：由 SmartZip.ahk 的 class SmartZip 通过 #Include 组成。

    HasMojibake()
    {
        for out in this.outputs
        {
            if !FileExist(out)
                continue
            SplitPath(out, &name)
            if this.IsGarbledName(name)
                return true
            if DirExist(out)
            {
                loop files out "\*.*", "RDF"
                {
                    if this.IsGarbledName(A_LoopFileName)
                        return true
                }
            }
        }
        return false
    }

    PrepareMojibakeAuto()
    {
        this.mojibakeState := "clean"
        if this.worker || !this.mojibakeFix
            return
        if !this.HasMojibake()
            return

        ; 先尝试直接把乱码文件名还原成原始名称，还原彻底成功就不再打开外部工具
        plan := this.BuildMojibakePlan()
        if plan.Length && this.ConfirmMojibake(plan)
        {
            applied := this.ApplyMojibakePlan(plan)
            if applied && !this.HasMojibake()
            {
                this.AddStep("自动还原乱码文件名: " applied " 项")
                if !this.SilentMode()
                {
                    ToolTip("检测到文件名乱码，已自动还原 " applied " 项")
                    SetTimer(() => ToolTip(), -5000)
                }
                this.mojibakeState := "fixed"
                return
            }
        }
        this.mojibakeState := "tool"
    }

    RunMojibakeTool()
    {
        if !this.HasOwnProp("mojibakeState") || this.mojibakeState != "tool"
            return false
        ; 无法自动判断、用户选择手动或仍有残留时，沿用打开修复工具的流程。
        ; 只有本次启用了自动复制时，才存在“跳过自动复制”需要标记；未启用复制时
        ; 不能因此把整次解压标成部分成功或阻止删除源文件。
        if this.copyTo
            this.mojibakeSkippedCopy := true

        if !this.mojibakeExe || !FileExist(this.mojibakeExe)
        {
            this.AddFailure("", "检测到解压结果疑似乱码，但未找到日文乱码处理软件：" (this.mojibakeExe ? this.mojibakeExe : "(未设置)"))
            this.mojibakeState := "handled"
            return true
        }

        target := this.outputs.Length ? this.outputs[1] : A_WorkingDir
        if !FileExist(target)
            target := A_WorkingDir

        toolPid := 0
        try
        {
            Run('"' this.mojibakeExe '" "' target '"', A_WorkingDir, this.SilentMode() ? "Hide" : "", &toolPid)
        }
        catch as err
        {
            this.AddFailure("", "调用日文乱码处理软件失败：" err.Message)
            this.mojibakeState := "handled"
            return true
        }

        ; 等修复工具完成文件名改动并稳定后自动关闭它，不让它一直留在桌面上等主人手动关。
        ; 若工具自己退出也直接结束等待；超时(10 分钟)兜底强制关闭。
        if toolPid
        {
            this.AddStep("调用日文乱码处理软件: " this.BaseName(target))
            if this.WaitAndCloseMojibakeTool(toolPid, target)
                this.AddStep("已自动关闭日文乱码处理软件")
        }

        if !this.SilentMode()
        {
            ToolTip("检测到解压结果文件名可能乱码，已调用并自动关闭日文乱码处理软件；本次自动复制已跳过")
            SetTimer(() => ToolTip(), -5000)
        }
        this.mojibakeState := "handled"
        return true
    }

    ; 文件名/目录修改签名：用于判断乱码修复工具是否已经完成批量改名。
    MojibakeTreeSignature(root)
    {
        crc := 0
        loop files root "\*.*", "RDF"
        {
            path := A_LoopFileFullPath
            line := A_LoopFileName "|" (DirExist(path) ? "D" : FileGetSize(path)) "|" FileGetTime(path, "M") "`n"
            crc := DllCall("ntdll\RtlComputeCrc32", "UInt", crc, "Str", line, "UInt", StrLen(line) * 2, "UInt")
        }
        return crc
    }

    WaitAndCloseMojibakeTool(toolPid, target)
    {
        start := A_TickCount
        initial := this.MojibakeTreeSignature(target)
        changedAt := 0
        maxWaitMs := 600000
        ; 轮询工具是否退出、目标目录是否发生变化并稳定 4 秒。
        loop
        {
            if !ProcessExist(toolPid)
                return true
            now := A_TickCount
            if (now - start > maxWaitMs)
                break
            sig := this.MojibakeTreeSignature(target)
            if (sig != initial)
            {
                if !changedAt
                    changedAt := now
                else if (now - changedAt > 4000)
                    break
            }
            Sleep 300
        }
        ; 先正常关闭窗口，仍存活则强制结束进程，避免残留。
        loop 4
        {
            try WinClose("ahk_pid " toolPid)
            Sleep 180
            if !ProcessExist(toolPid)
                return true
        }
        try ProcessClose(toolPid)
        Sleep 120
        return !ProcessExist(toolPid)
    }

    IsGarbledName(name)
    {
        if InStr(name, "�")
            return true
        static markers := ["縺", "繧", "譁", "荳", "繝", "譛", "譌", "隲", "陋", "髫", "銇", "銈", "銉", "锛", "鈥", "Ã", "Â", "â€"]
        for m in markers
            if InStr(name, m)
                return true
        ; 私用区字符也可能是游戏资源里的合法文件名（例如 `EDM12 .ogg`），
        ; 不能只凭出现私用区字符就判定乱码；只有确实能按某个错误代码页还原成
        ; 可信 UTF-8 文件名时，才把它当作可修复的乱码。
        hasPua := false
        loop parse name
            if (code := Ord(A_LoopField)) >= 0xE000 && code <= 0xF8FF
            {
                hasPua := true
                break
            }
        if !hasPua
            return false
        return this.RepairMojibakeNameCore(name) != ""
    }

    ; 乱码名的还原思路与“日文乱码处理软件”一致：把当前名称按当时用错的代码页编回字节，
    ; 再按候选代码页解码。只有往返完全一致、字符也像正常文件名时才采纳。
    ConvertFileName(text, fromCP, toCP)
    {
        length := StrPut(text, "CP" fromCP)
        if (length <= 1)
            return ""
        buf := Buffer(length, 0)
        written := StrPut(text, buf, "CP" fromCP)
        return StrGet(buf, written - 1, "CP" toCP)
    }

    FileNameCharWeight(code)
    {
        if (code >= 0x20 && code <= 0x7E)
            return 1
        if (code >= 0x3040 && code <= 0x30FF)
            return 3
        if (code >= 0x4E00 && code <= 0x9FFF)
            return 2
        if (code >= 0xFF61 && code <= 0xFF9F)
            return 1
        if (code >= 0xAC00 && code <= 0xD7AF)
            return 1
        if (code >= 0x3000 && code <= 0x303F)
            return 1
        if (code >= 0xFF01 && code <= 0xFF60)
            return 1
        return -1
    }

    IsPlausibleFileName(text)
    {
        if text = "" || StrLen(text) > 200
            return false
        loop parse text
            if this.FileNameCharWeight(Ord(A_LoopField)) < 0
                return false
        return true
    }

    FileNameScore(text)
    {
        score := 0
        loop parse text
            score += this.FileNameCharWeight(Ord(A_LoopField))
        return score
    }

    RepairMojibakeNameCore(name)
    {
        ; 能触发检测的乱码几乎都来自“UTF-8 字节被别的代码页解码”，
        ; 所以只尝试还原成 UTF-8；还原不回来说明字节已经丢失，交给外部工具
        static sources := [932, 936, 1252, 950, 437, 850, 1251, 874, 949]
        best := "", bestScore := -1
        seen := Map()
        for fromCP in sources
        {
            converted := this.ConvertFileName(name, fromCP, 65001)
            if converted = "" || converted = name || seen.Has(converted)
                continue
            if !this.IsPlausibleFileName(converted)
                continue
            if this.ConvertFileName(converted, 65001, fromCP) != name
                continue
            seen[converted] := true
            score := this.FileNameScore(converted)
            if (score > bestScore)
            {
                best := converted
                bestScore := score
            }
        }
        return best
    }

    RepairMojibakeName(name)
    {
        if !this.IsGarbledName(name)
            return ""
        return this.RepairMojibakeNameCore(name)
    }

    BuildMojibakePlan()
    {
        paths := [], seen := Map()
        for out in this.outputs
            if FileExist(out)
                this.CollectMojibakePaths(out, &paths, &seen)

        plan := []
        for path in paths
        {
            SplitPath(path, &name, &dir)
            newName := this.RepairMojibakeName(name)
            if newName = ""
                continue
            plan.Push({ old: path, new: dir "\" newName, depth: this.PathDepth(path) })
        }

        ; 先改深层、再改父目录，避免子项路径失效
        loop plan.Length - 1
        {
            item := plan[A_Index + 1]
            j := A_Index
            while (j >= 1 && plan[j].depth < item.depth)
            {
                plan[j + 1] := plan[j]
                j--
            }
            plan[j + 1] := item
        }
        return plan
    }

    CollectMojibakePaths(root, &paths, &seen)
    {
        if seen.Has(root)
            return
        seen[root] := true
        SplitPath(root, &name)
        if this.IsGarbledName(name)
            paths.Push(root)
        if !DirExist(root)
            return
        loop files root "\*.*", "RDF"
        {
            path := A_LoopFileFullPath
            if seen.Has(path)
                continue
            seen[path] := true
            SplitPath(path, &name)
            if this.IsGarbledName(name)
                paths.Push(path)
        }
    }

    PathDepth(path)
    {
        depth := 0
        loop parse path, "\\"
            depth++
        return depth
    }

    ConfirmMojibake(plan)
    {
        ; 命令行/后台调用时不再弹窗，直接按推算结果重命名
        if this.SilentMode()
            return true

        msg := "检测到解压结果中有疑似乱码的文件名，可以按下面的结果重命名：`n`n"
        n := 0
        for item in plan
        {
            n++
            if (n > 10)
            {
                msg .= "……另有 " (plan.Length - 10) " 项`n"
                break
            }
            SplitPath(item.old, &oldName)
            SplitPath(item.new, &newName)
            msg .= oldName "  →  " newName "`n"
        }
        msg .= "`n是否立即重命名？`n选择“否”将打开日文乱码处理软件手动处理，并跳过本次自动复制。"
        return this.MsgBoxCascade(msg, app " - 乱码文件名", "YesNo Icon?") = "Yes"
    }

    ApplyMojibakePlan(plan)
    {
        applied := 0
        renamed := Map()
        for item in plan
        {
            if !FileExist(item.old)
                continue
            if FileExist(item.new)
            {
                this.AddStep("跳过重命名（目标已存在）: " item.new)
                continue
            }
            try
            {
                ; AHK 的 FileMove 只处理文件，目录要用 DirMove
                if DirExist(item.old)
                    DirMove(item.old, item.new, false)
                else
                    FileMove(item.old, item.new, false)
                if FileExist(item.new)
                {
                    renamed[item.old] := item.new
                    applied++
                    this.AddStep("重命名: " item.old " -> " item.new)
                }
            }
        }
        if applied
            for index, out in this.outputs
                if renamed.Has(out)
                    this.outputs[index] := renamed[out]
        return applied
    }

