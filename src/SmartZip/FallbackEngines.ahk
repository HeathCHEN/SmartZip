; SmartZip 流程分区（FallbackEngines.ahk）：由 SmartZip.ahk 的 class SmartZip 通过 #Include 组成。

    ; ===== 并发解密 =====
    ; 7-Zip 没有一次试多个密码的接口，所以并发就是同时开多个 7z 进程，
    ; 每个进程试一个候选；命中或发现压缩包异常时立刻结束其余进程。
    PasswordProbeLimit()
    {
        ;worker 或多选并行的子进程已经在跑多个包，再叠加并发会开出一堆 7z，直接退回串行
        if this.worker || this.queuedTaskId
            return 1
        if !this.passProbe
            return 1
        if this.passProbeThreads > 0
            return Min(this.passProbeThreads, 16)
        cores := 1
        envCores := EnvGet("NUMBER_OF_PROCESSORS")
        if IsInteger(envCores)
            cores := Integer(envCores)
        cores := cores <= 2 ? cores : cores - 1
        return Min(Max(1, cores), 8)
    }

    StartPasswordProbe(cmdLine, outPath)
    {
        static P8 := (A_PtrSize = 8)
        sa := Buffer(P8 ? 24 : 12, 0)
        NumPut("UInt", P8 ? 24 : 12, sa, 0)
        NumPut("Int", 1, sa, P8 ? 16 : 8)
        hOut := DllCall("CreateFileW", "Str", outPath, "UInt", 0x40000000, "UInt", 3
            , "Ptr", sa.Ptr, "UInt", 2, "UInt", 0x80, "Ptr", 0, "Ptr")
        if (hOut = 0 || hOut = -1)
            throw OSError("无法创建密码探测临时文件")

        si := Buffer(P8 ? 104 : 68, 0)
        NumPut("UInt", P8 ? 104 : 68, si, 0)
        NumPut("UInt", 0x100, si, P8 ? 60 : 44)
        NumPut("Ptr", hOut, si, P8 ? 88 : 60)
        NumPut("Ptr", hOut, si, P8 ? 96 : 64)
        pi := Buffer(P8 ? 24 : 16, 0)
        ok := DllCall("CreateProcessW", "Ptr", 0, "Str", cmdLine, "Ptr", 0, "Ptr", 0, "Int", 1
            , "UInt", 0x08000000 | DllCall("GetPriorityClass", "Ptr", -1, "UInt")
            , "Ptr", 0, "Ptr", 0, "Ptr", si.Ptr, "Ptr", pi.Ptr, "Int")
        DllCall("CloseHandle", "Ptr", hOut)
        if !ok
            throw OSError("无法启动 7-Zip 密码测试进程")

        job := { pid: NumGet(pi, P8 ? 16 : 8, "UInt"), hProcess: NumGet(pi, 0, "Ptr")
            , hThread: NumGet(pi, P8 ? 8 : 4, "Ptr"), code: "", pass: "", out: "" }
        if !job.hProcess
        {
            if job.hThread
                DllCall("CloseHandle", "Ptr", job.hThread)
            throw OSError("无法启动 7-Zip 密码测试进程")
        }
        return job
    }

    PasswordProbeFinished(job)
    {
        if !job.hProcess
            return true
        if DllCall("WaitForSingleObject", "Ptr", job.hProcess, "UInt", 0, "UInt") != 0
            return false
        code := 0
        DllCall("GetExitCodeProcess", "Ptr", job.hProcess, "UIntP", &code, "Int")
        DllCall("CloseHandle", "Ptr", job.hProcess)
        DllCall("CloseHandle", "Ptr", job.hThread)
        job.hProcess := 0, job.hThread := 0, job.code := code
        return true
    }

    StopPasswordProbe(job)
    {
        if !job.hProcess
            return
        DllCall("TerminateProcess", "Ptr", job.hProcess, "UInt", 1, "Int")
        DllCall("WaitForSingleObject", "Ptr", job.hProcess, "UInt", 3000, "UInt")
        DllCall("CloseHandle", "Ptr", job.hProcess)
        DllCall("CloseHandle", "Ptr", job.hThread)
        job.hProcess := 0, job.hThread := 0
    }

    ; 非交互、有超时的进程输出采集：UnRAR 在加密头包上会等密码输入，
    ; 列表探测必须加 -p- 并用超时兜底，绝不能无限等待 stdin。
    RunBounded(cmdLine, timeoutMs)
    {
        out := A_Temp "\SmartZip-probe-" DllCall("GetCurrentProcessId", "UInt") "-" A_TickCount "-" Random(1000, 9999) ".txt"
        text := "", code := -1, timedOut := false, job := 0
        try
        {
            job := this.StartPasswordProbe(cmdLine, out)
            job.out := out
            start := A_TickCount
            while !this.PasswordProbeFinished(job)
            {
                if (A_TickCount - start > timeoutMs)
                {
                    timedOut := true
                    break
                }
                Sleep(10)
            }
            if !timedOut
                code := job.code
        }
        catch
            timedOut := false
        finally
        {
            if IsObject(job) && job.hProcess
                this.StopPasswordProbe(job)
            try text := FileRead(out, "CP0")
            catch
                text := ""
            try FileDelete(out)
        }
        return { text: text, code: code, timedOut: timedOut }
    }

    ; 失败输出归类：优先判定密码错误，其次才是分卷缺失/包损坏。
    DescribePasswordProbe(text, result)
    {
        if InStr(text, "Wrong password?")
        {
            if !result.reason
                result.reason := "密码错误或压缩包已加密"
            return
        }
        if InStr(text, "Unexpected end of archive")
        {
            result.continue := true
            if !result.reason
                result.reason := "压缩包不完整：缺少后续分卷（.z02/.z03…）或文件未下载完整"
            return
        }
        if InStr(text, "Cannot open the file as archive")
        {
            result.continue := true
            if !result.reason
                result.reason := "无法读取压缩包（不是压缩包、格式不支持或文件已损坏）"
            return
        }
        if InStr(text, "Data Error") || InStr(text, "CRC Failed")
        {
            if !result.reason
                result.reason := "压缩包数据损坏（CRC 校验失败）"
        }
    }

    ; 字典文件编码：优先 BOM，其次按样本判断 UTF-8，最后回退系统 ANSI。
    DictionaryEncoding(path)
    {
        try f := FileOpen(path, "r")
        catch
            return "CP0"
        head := Buffer(3, 0)
        got := f.RawRead(head, head.Size)
        f.Close()
        if (got >= 3 && NumGet(head, 0, "UChar") = 0xEF && NumGet(head, 1, "UChar") = 0xBB && NumGet(head, 2, "UChar") = 0xBF)
            return "UTF-8"
        if (got >= 2 && ((NumGet(head, 0, "UChar") = 0xFF && NumGet(head, 1, "UChar") = 0xFE)
            || (NumGet(head, 0, "UChar") = 0xFE && NumGet(head, 1, "UChar") = 0xFF)))
            return "UTF-16"

        try f := FileOpen(path, "r")
        catch
            return "CP0"
        sample := Buffer(4096, 0)
        n := f.RawRead(sample, sample.Size)
        f.Close()
        if (n >= 4 && NumGet(sample, 1, "UChar") = 0 && NumGet(sample, 3, "UChar") = 0 && NumGet(sample, 0, "UChar") != 0)
            return "UTF-16"
        if (n > 3)
        {
            text := StrGet(sample, n - 3, "UTF-8")
            if !InStr(text, Chr(0xFFFD))
                return "UTF-8"
        }
        return "CP0"
    }

    ; 数一下字典有多少行，最多数到 limit（进度和布隆容量够用就行）。
    CountDictLines(path, limit, encoding := "CP0")
    {
        if (encoding = "UTF-16")
        {
            try f := FileOpen(path, "r", "UTF-16")
            catch
                return 0
            count := 0
            try
            {
                loop
                {
                    if (f.AtEOF || count >= limit)
                        break
                    f.ReadLine()
                    count++
                }
            }
            finally
                f.Close()
            return count
        }
        try f := FileOpen(path, "r")
        catch
            return 0
        count := 0, lastByte := 0
        buf := Buffer(1 << 20, 0)
        try
        {
            loop
            {
                n := f.RawRead(buf, buf.Size)
                if !n
                    break
                lastByte := NumGet(buf, n - 1, "UChar")
                chunk := StrGet(buf, n, "CP0")
                count += StrLen(chunk) - StrLen(StrReplace(chunk, "`n", ""))
                if (count >= limit)
                    return limit
            }
        }
        finally
            f.Close()
        if (lastByte && lastByte != 0x0A)
            count++
        return count
    }

    ; 返回 { password, continue, reason }。worker 或单核时并发数为 1，等价于原来的串行行为。
    ; 候选顺序固定：先把密码库候选（上次密码/剪贴板/库内条目/当前文件夹名）按顺序全部试完，
    ; 只有全部不命中时才开始读字典；字典按文件顺序尝试，不参与使用次数排序。
    ; 续跑缓存只用于跳过字典里试过且失败的候选，绝不会跳过密码库候选。
    FindPasswordParallel(path, candidates, engine := "7-Zip")
    {
        result := { password: "", continue: false, reason: "" }
        list := [], seen := Map()
        for p in candidates
        {
            if IsObject(p) || p = "" || seen.Has(p)
                continue
            seen[p] := true
            list.Push(p)
        }
        if this.HasOwnProp("passProbeEnabled") && !this.passProbeEnabled
            return result
        ;统一密码/字典文件列表：每行一个密码，密码库试完后按列表顺序尝试。
        dictFiles := PassExtraFiles()
        dictMax := 2000000
        dicts := [], dictTotal := 0
        for dictFile in dictFiles
        {
            if dictTotal >= dictMax
                break
            if !FileExist(dictFile)
                continue
            try
            {
                enc := this.DictionaryEncoding(dictFile)
                fileTotal := this.CountDictLines(dictFile, dictMax - dictTotal, enc)
                handle := FileOpen(dictFile, "r", enc)
                dicts.Push({ file: handle, limit: dictMax - dictTotal, read: 0 })
                dictTotal += Min(fileTotal, dictMax - dictTotal)
            }
            catch
            {
            }
        }
        if (dictTotal >= dictMax)
            this.AddStep("密码/字典文件超过 " dictMax " 条，只取前 " dictMax " 条")

        total := list.Length + dictTotal
        if !total
        {
            for dict in dicts
                try dict.file.Close()
            return result
        }

        ;续跑记录：只记录并跳过字典里已经试过且失败的候选；密码库候选永远全部先试。
        cache := "", skipped := 0
        try cache := ProbeCache.Open(ProbeCache.ArchiveKey(path), total)
        catch
            cache := ""

        vaultQueue := []
        for p in list
            vaultQueue.Push({ pass: p, hash: ProbeCache.Hash64(p) })

        ;按需取下一行字典密码，避免把大字典整个读进内存
        NextDictionaryCandidate(&pass, &hash)
        {
            loop
            {
                if !dicts.Length
                    return false
                dict := dicts[1]
                if (dict.read >= dict.limit)
                {
                    try dict.file.Close()
                    dicts.RemoveAt(1)
                    continue
                }
                line := dict.file.ReadLine()
                if (line = "" && dict.file.AtEOF)
                {
                    try dict.file.Close()
                    dicts.RemoveAt(1)
                    continue
                }
                dict.read++
                if line = ""
                    continue
                h := ProbeCache.Hash64(line)
                if cache && ProbeCache.Has(cache, h)
                {
                    skipped++
                    continue
                }
                pass := line, hash := h
                return true
            }
        }

        limit := Min(this.PasswordProbeLimit(), total)
        this.PassGuiShow(engine, total)
        if skipped && this.passGui
            this.passGui.txt.Value := "共 " total " 个候选密码（已跳过 " skipped " 个试过的）"

        outDir := A_Temp "\SmartZip-pass-" DllCall("GetCurrentProcessId", "UInt") "-" A_TickCount
        try DirCreate(outDir)
        catch
            outDir := ""

        jobs := [], done := 0, lastGui := 0, found := "", fallback := false, dictDone := !dicts.Length, seq := 0
        pending := 0, lastFlush := A_TickCount
        try
        {
            while ((jobs.Length || vaultQueue.Length || !dictDone) && !found && !result.continue)
            {
                ; 密码库阶段：先把密码库候选按顺序全部放入（可并发），此时绝不启动字典。
                while (jobs.Length < limit && vaultQueue.Length)
                {
                    entry := vaultQueue.RemoveAt(1)
                    seq++
                    cmd := QuoteArg(this.7z) " t -bsp1 " QuoteArg(path) " " QuoteArg("-p" entry.pass)
                    if this.cmdLog
                        this.testLog .= '`n#####`n' cmd '`n'
                    out := outDir ? outDir "\" seq ".txt" : ""
                    job := this.StartPasswordProbe(cmd, out)
                    job.pass := entry.pass, job.hash := entry.hash, job.out := out, job.isDict := false
                    jobs.Push(job)
                }
                ; 只有密码库候选已全部试完、且没有任何密码库探测还在跑时，才进入字典阶段。
                if !jobs.Length && !vaultQueue.Length && !dictDone
                {
                    while (jobs.Length < limit && !dictDone)
                    {
                        if !NextDictionaryCandidate(&pass, &hash)
                        {
                            dictDone := true
                            break
                        }
                        seq++
                        cmd := QuoteArg(this.7z) " t -bsp1 " QuoteArg(path) " " QuoteArg("-p" pass)
                        if this.cmdLog
                            this.testLog .= '`n#####`n' cmd '`n'
                        out := outDir ? outDir "\" seq ".txt" : ""
                        job := this.StartPasswordProbe(cmd, out)
                        job.pass := pass, job.hash := hash, job.out := out, job.isDict := true
                        jobs.Push(job)
                    }
                }

                if !jobs.Length
                    break

                Sleep(10)

                i := 1
                while i <= jobs.Length
                {
                    job := jobs[i]
                    if !this.PasswordProbeFinished(job)
                    {
                        i++
                        continue
                    }
                    text := ""
                    if job.out
                    {
                        try text := FileRead(job.out, "CP0")
                        try FileDelete(job.out)
                    }
                    jobs.RemoveAt(i)
                    done++
                    ;退出码 0 表示测试通过；1 是"有警告"，只要 7-Zip 明确说 Everything is Ok 也算密码正确。
                    if job.code = 0 || (job.code = 1 && InStr(text, "Everything is Ok"))
                    {
                        found := job.pass
                        if this.cmdLog
                            this.testLog .= "匹配: " job.pass '`n'
                        break
                    }
                    this.DescribePasswordProbe(text, result)
                    if this.cmdLog
                        this.testLog .= "[" job.code "] 未匹配`n"
                    if cache && job.isDict
                    {
                        ProbeCache.Add(cache, job.hash)
                        pending++
                        if (pending >= 200) || (A_TickCount - lastFlush > 3000)
                        {
                            ProbeCache.Flush(cache)
                            pending := 0, lastFlush := A_TickCount
                        }
                    }
                }

                if this.passGui && (A_TickCount - lastGui > 120)
                {
                    lastGui := A_TickCount
                    effective := Max(1, total - skipped)
                    this.passGui.txt.Value := "已完成 " done " / " effective "（" (limit = 1 ? "逐个" : "并发 " limit) (skipped ? "，跳过 " skipped : "") "，引擎：" engine "）"
                    this.passGui.bar.Value := Round(done / effective * 100)
                }
            }
        }
        catch as err
        {
            fallback := true
            this.Loging("并发解密失败，改为逐个测试：" err.Message, A_LineNumber)
        }
        finally
        {
            for job in jobs
            {
                this.StopPasswordProbe(job)
                if job.out
                    try FileDelete(job.out)
            }
            for dict in dicts
                try dict.file.Close()
            if outDir
                try DirDelete(outDir, 1)
            if cache
            {
                if found || result.continue
                    ProbeCache.Delete(cache)
                else
                    ProbeCache.Flush(cache)
            }
            this.PassGuiClose()
        }

        if skipped
            this.AddStep("密码续跑: 跳过 " skipped " 个试过的密码")
        if fallback
            return this.FindPasswordSerial(path, list)
        if !found && !result.reason
            result.reason := "密码错误或压缩包已加密"
        result.password := found
        return result
    }

    ; 并发不可用时的兜底：复用原来的逐个 CheckCMD 路径。
    FindPasswordSerial(path, list)
    {
        result := { password: "", continue: false, reason: "" }
        for entry in list
        {
            p := IsObject(entry) ? entry.pass : entry
            this.CheckCMD(, QuoteArg(this.7z) " t -bsp1 " QuoteArg(path) " " QuoteArg("-p" p))
            if this.continue
            {
                result.continue := true
                return result
            }
            if !this.error
            {
                result.password := p
                return result
            }
        }
        if this.failReason
            result.reason := this.failReason
        return result
    }

    ; headerEncrypted=true 用于已确认“头加密(-hp)”的 RAR：这种包在给密码之前
    ; 连目录都列不出来，所以跳过 lb/lt，直接按候选密码解压到临时目录验证。
    TryUnRAR(path, tmpDir, passPwd, pwds, &extractedPassword, headerEncrypted := false)
    {
        SplitPath(path, &name, &dir, &ext, &nameNoExt)
        linkDir := A_Temp "\SmartZip_unrar_" A_TickCount "_" A_Index
        try DirCreate(linkDir)
        catch
            return false
        linkPath := linkDir "\" nameNoExt ".rar"
        if !this.CreateHardLink(linkPath, path)
        {
            try FileCopy(path, linkPath, 0)
            catch
            {
                try DirDelete(linkDir, 1)
                return false
            }
        }

        first := ""
        directMode := headerEncrypted
        if !directMode
        {
            ;取第一个文件名，用 UnRAR p 只解出这一个文件验密码，避免每个密码都整包解压。
            ;-p- 明确禁止 UnRAR 交互式询问密码，RunBounded 再给 15 秒兜底。
            listing := this.RunBounded(QuoteArg(this.unrarExe) " lb -p- " QuoteArg(linkPath), 15000)
            if listing.timedOut || listing.code != 0
            {
                ; 加密头包（-hp）在给密码前无法列目录：不要就此放弃，改成按密码直接解压验证。
                if listing.timedOut || InStr(listing.text, "password") || InStr(listing.text, "encrypted")
                    directMode := true
                if directMode
                    this.AddStep("UnRAR: 无法非交互列目录" (listing.timedOut ? "（超时）" : "") "，改为按候选密码直接解压验证")
                else
                {
                    try DirDelete(linkDir, 1)
                    return false
                }
            }
            else
            {
                for line in StrSplit(listing.text, "`n", "`r")
                {
                    if Trim(line)
                    {
                        first := Trim(line)
                        break
                    }
                }
                if !first || SubStr(first, 1, 1) = "-"
                {
                    try DirDelete(linkDir, 1)
                    return false
                }
            }

            ;RAR 也可能带符号链接/硬链接；解压前先看 unrar lt 的 Type（同样非交互+超时）。
            if !directMode
            {
                linkListing := this.RunBounded(QuoteArg(this.unrarExe) " lt -p- " QuoteArg(linkPath), 15000)
                for line in StrSplit(linkListing.text, "`n", "`r")
                {
                    if RegExMatch(line, "i)^\s*Type:\s*(?:Symbolic|Hard)\s+Link") || InStr(line, "Symbolic Link")
                    {
                        this.unsafeArchive := true
                        this.failReason := "UnRAR 压缩包含链接条目，已跳过"
                        try DirDelete(linkDir, 1)
                        return false
                    }
                }
            }
        }

        totalPwd := pwds.Length
        this.AddStep("UnRAR: 尝试 " totalPwd " 个候选密码（rar）")
        this.PassGuiShow("UnRAR", totalPwd)

        found := ""
        pwdIdx := 0
        if directMode
            this.AddStep("UnRAR: 加密头无法列目录，按候选密码直接解压验证")
        for pwd in pwds
        {
            pwdIdx += 1
            this.PassGuiUpdate(pwdIdx, totalPwd, "UnRAR")
            if directMode
            {
                try DirDelete(tmpDir, 1)
                try DirCreate(tmpDir)
                ; 密码来自不可信压缩包/密码库，不能拼进 cmd.exe；RunQuiet 直接 CreateProcess。
                cmd := QuoteArg(this.unrarExe) " x -o+ -y " QuoteArg("-p" pwd) " " QuoteArg(linkPath) " " QuoteArg(tmpDir)
                this.RunQuiet(cmd)
                if this.DirSize(tmpDir) > 0
                {
                    found := pwd
                    break
                }
                continue
            }
            ; 条目名和密码都可能来自不可信压缩包/密码库，绝不能拼进 cmd.exe；直接启动 UnRAR。
            cmd := QuoteArg(this.unrarExe) " p -inul " QuoteArg("-p" pwd) " " QuoteArg(linkPath) " " QuoteArg(first)
            code := this.RunQuiet(cmd)
            if (code = 0)
            {
                found := pwd
                break
            }
        }

        if found != ""
        {
            this.AddStep("密码匹配: 第 " pwdIdx " / " totalPwd " 个（UnRAR）")
            if found != passPwd
                this.AddPass(found, false)

            if !directMode
            {
                try DirDelete(tmpDir, 1)
                try DirCreate(tmpDir)
                pid := 0
                try Run(QuoteArg(this.unrarExe) " x -o+ -y " QuoteArg("-p" found) " " QuoteArg(linkPath) " " QuoteArg(tmpDir), dir, "Hide", &pid)
                if pid
                    this.AssignPidToKillJob(pid)
                if pid
                {
                    try ProcessWaitClose(pid, 1800)
                    if ProcessExist(pid)
                        try ProcessClose(pid)
                }
            }
            if DirExist(tmpDir)
            {
                loop files tmpDir "\*.*", "RDF"
                {
                    if InStr(A_LoopFileAttrib, "L")
                    {
                        this.unsafeArchive := true
                        this.failReason := "UnRAR 解压出链接条目，已拒绝"
                        try DirDelete(tmpDir, 1)
                        return false
                    }
                }
            }
            if this.DirSize(tmpDir) > 0
            {
                extractedPassword := found
                if this.resultNotify && !this.worker && this.needPass = 3 && first != ""
                {
                    cmd := QuoteArg(this.unrarExe) " p -inul " QuoteArg("-p-") " " QuoteArg(linkPath) " " QuoteArg(first)
                    try
                        if this.RunQuiet(cmd) = 0
                            extractedPassword := ""
                }
                try DirDelete(linkDir, 1)
                this.PassGuiClose()
                this.exitCode := 0
                this.failReason := ""
                return true
            }
        }

        this.PassGuiClose()
        try DirDelete(linkDir, 1)
        try DirDelete(tmpDir, 1)
        return false
    }

    ; 备用工具（WinRAR/UnRAR/bsdtar）统一记一个阶段，成功/失败都带真实结束时间
    TryFallback(path, tmpDir, pass, &extractedPassword, knownPassword := "")
    {
        stage := this.StageBegin("备用工具回退")
        try
        {
            ok := this.TryWinRAR(path, tmpDir, pass, &extractedPassword, knownPassword)
            this.StageEnd(stage, ok ? "ok" : "fail", ok ? "备用工具解出文件" : "备用工具未能解出")
            return ok
        }
        catch as err
        {
            this.StageEnd(stage, "fail", err.Message)
            throw
        }
    }

    TryWinRAR(path, tmpDir, pass, &extractedPassword, knownPassword := "")
    {
        passPwd := knownPassword
        if passPwd = "" && RegExMatch(pass, '-p"((?:[^"\\]|\\.)*)"', &m)
            passPwd := m[1]
        ; 内容识别已确认是 RAR 时，必须按 RAR 交给 WinRAR/UnRAR；
        ; 不能再按源后缀/renameExt 选择目标，否则伪装后缀的 RAR 会被直接跳过。
        detectedRar := this.DetectedRarFormat()
        ; 加密头也按内容识别：原生 .rar 走 0 偏移快路径时没有内嵌探测结果，
        ; 只依赖 embeddedInfo 会漏掉 -hp，随后在回退里跑交互式目录探测而挂住。
        headerEncrypted := detectedRar != "" && this.ArchiveHeaderEncrypted(path)
        ; RAR（尤其 -hp 加密头）libarchive 无解，不能先让 bsdtar 白试一遍密码。
        if !detectedRar && this.TryBsdtar(path, tmpDir, pass, &extractedPassword, passPwd)
            return true
        if detectedRar
            this.AddStep("已识别为 " detectedRar "，切换到 WinRAR/UnRAR 解压")
        ;bsdtar 已发现链接条目时不要再交给 WinRAR/UnRAR，避免换一个引擎写出临时目录。
        if this.HasOwnProp("unsafeArchive") && this.unsafeArchive
            return false
        if !this.winrarFallback
        {
            if detectedRar
            {
                this.backendUnavailable := true
                this.failReason := (this.failReason ? this.failReason "；" : "") "已识别为 " detectedRar "，但「用 WinRAR 或 UnRAR 重试解压」未启用"
            }
            return false
        }
        if DirExist(path)
            return false
        if !detectedRar && this.IsMp4File(path) && !this.IsArchiveFile(path)
            return false
        if !this.winrarExe && !this.unrarExe
        {
            if detectedRar
                this.backendUnavailable := true
            this.failReason := (this.failReason ? this.failReason "；" : "") (detectedRar ? "已识别为 " detectedRar "，但" : "") "未找到 WinRAR/UnRAR，无法尝试 fallback（可在「备用工具」页指定 WinRAR 安装位置）"
            return false
        }

        SplitPath(path, &name, &dir, &ext, &nameNoExt)
        targetExt := ""
        if detectedRar
            targetExt := "rar"
        else if rule := this.FindExtensionRename(name, this.renameExtMap)
        {
            targetExt := StrLower(rule.target)
            nameNoExt := SubStr(name, 1, -rule.length)
        }
        if !targetExt
        {
            ;7-Zip 失败后，源后缀本身是压缩包就强制再试 WinRAR/UnRAR；
            ;不按文件头拦截，否则 WinRAR 能开的 ZIP 会被误跳过。
            if this.IsArchiveExt(ext)
                targetExt := StrLower(ext)
            else
                return false
        }
        if !this.IsArchiveExt(targetExt)
            return false

        this.EnsureTaskPasswordLibrary()
        candidates := [targetExt]
        if !detectedRar
            for v in ["zip", "rar"]
            {
                if this.IsArchiveExt(v) && v != StrLower(ext)
                {
                    exists := false
                    for c in candidates
                        if c = v
                            exists := true
                    if !exists
                        candidates.Push(v)
                }
            }

        pwds := []
        seen := Map()
        if passPwd
        {
            seen[passPwd] := true
            pwds.Push(passPwd)
        }
        for p in this.password
        {
            if p && !seen.Has(p)
            {
                seen[p] := true
                pwds.Push(p)
            }
        }
        if !pwds.Length
        {
            ; 原生 .rar 头加密 RAR5 在快路径没有 embeddedInfo，上一级可能留下 7-Zip 的
            ; “无法读取压缩包”通用文案；这里必须改成明确的“需要密码”，不能误导成损坏。
            if headerEncrypted
                this.failReason := "已识别为 " detectedRar " 加密头，但没有可用密码"
            else
                this.failReason := (this.failReason ? this.failReason "；" : "") "没有可用密码"
            return false
        }

        tried := ""
        for candidate in candidates
        {
            if this.HasOwnProp("unsafeArchive") && this.unsafeArchive
                return false
            if candidate = "zip" && !this.winrarExe
                continue
            if candidate = "rar" && !this.winrarExe && !this.unrarExe
                continue
            if candidate = "rar" && this.unrarExe
            {
                ; -hp 加密头在给密码前无法列目录：交给不依赖列表的直接解压验证。
                if this.TryUnRAR(path, tmpDir, passPwd, pwds, &extractedPassword, headerEncrypted)
                    return true
                tried .= (tried ? "/" : "") "UnRAR rar(" pwds.Length ")"
                try DirDelete(tmpDir, 1)
                ; UnRAR 失败时如果还有 WinRAR，继续用它试（WinRAR -p 能处理 -hp 加密头）。
                if !this.winrarExe
                    continue
            }

            linkDir := A_Temp "\SmartZip_winrar_" A_TickCount "_" A_Index
            try
                DirCreate(linkDir)
            catch
                continue

            linkPath := linkDir "\" nameNoExt "." candidate
            if !this.CreateHardLink(linkPath, path)
            {
                try
                    FileCopy(path, linkPath, 0)
                catch
                {
                    try DirDelete(linkDir, 1)
                    continue
                }
            }

            ;上一个分支已单独试过 UnRAR；这里统一用 WinRAR.exe 解压。
            if !this.winrarExe
            {
                try DirDelete(linkDir, 1)
                continue
            }
            baseCmd := '"' this.winrarExe '" x -o+ -y'

            totalPwd := pwds.Length
            this.AddStep("WinRAR: 尝试 " totalPwd " 个候选密码（" candidate "）")
            this.PassGuiShow("WinRAR", totalPwd)
            pwdIdx := 0
            for pwd in pwds
            {
                pwdIdx += 1
                this.PassGuiUpdate(pwdIdx, totalPwd, "WinRAR")
                try DirDelete(tmpDir, 1)
                try DirCreate(tmpDir)

                cmd := baseCmd
                if pwd
                    cmd .= " " QuoteArg("-p" pwd)
                cmd .= " " QuoteArg(linkPath) " " QuoteArg(tmpDir)

                pid := 0
                try
                    Run(cmd, dir, "Hide", &pid)
                catch
                    pid := 0

                if pid
                    this.AssignPidToKillJob(pid)
                if pid
                {
                    try ProcessWaitClose(pid, 1800)
                    if ProcessExist(pid)
                        try ProcessClose(pid)
                }

                if this.DirSize(tmpDir) > 0
                {
                    this.AddStep("密码匹配: 第 " pwdIdx " / " totalPwd " 个（WinRAR）")
                    if pwd && pwd != passPwd
                        this.AddPass(pwd, false)
                    try DirDelete(linkDir, 1)
                    this.PassGuiClose()
                    this.exitCode := 0
                    this.failReason := ""
                    extractedPassword := pwd
                    return true
                }
            }
            this.PassGuiClose()

            try DirDelete(linkDir, 1)
            tried .= (tried ? "/" : "") "WinRAR " candidate "(" pwds.Length ")"
            try DirDelete(tmpDir, 1)
        }

        ; 加密头是内容识别确认过的事实：这里直接给准确结论，不保留 7-Zip 的通用失败前缀。
        if headerEncrypted
            this.failReason := "已识别为 " detectedRar " 加密头，密码错误或没有可用密码（已尝试 " pwds.Length " 个）"
        else
            this.failReason := (this.failReason ? this.failReason "；" : "") "已尝试 WinRAR 解压 " (tried ? tried : "（无可用目标后缀）") "，仍失败"
        return false
    }

    TryBsdtar(path, tmpDir, pass, &extractedPassword, knownPassword := "")
    {
        if !this.bsdtarFallback || !this.bsdtarExe || !FileExist(this.bsdtarExe)
            return false
        if DirExist(path)
            return false
        ;纯 MP4 视频跳过；MP4+ZIP 复合文件仍可用 bsdtar 试密码
        if this.IsMp4File(path) && !this.IsArchiveFile(path)
            return false
        ;RAR 的加密 libarchive 解不了，直接交给 UnRAR/WinRAR，避免用 bsdtar 白试一遍密码
        SplitPath(path, , , &ext)
        if StrLower(ext) = "rar"
            return false

        lines := []
        try
            this.RunCmd(QuoteArg(this.bsdtarExe) " -tvf " QuoteArg(path), "CP0", (num, line) => lines.Push(line))
        catch
            return false

        total := 0
        first := ""
        for line in lines
        {
            if !line
                continue
            ;bsdtar 会还原符号链接/硬链接，后续条目可以借链接写出临时目录；直接拒绝。
            mode := SubStr(line, 1, 1)
            if (mode = "l" || mode = "h")
            {
                this.unsafeArchive := true
                this.failReason := "bsdtar 压缩包含链接条目，已跳过（防止写出临时目录）"
                return false
            }
            if RegExMatch(line, "^\S+\s+\S+\s+\S+\s+\S+\s+(\d+)\s+.*?\s+\d{2}:\d{2}\s+(.*)$", &m)
            {
                size := Integer(m[1])
                name := m[2]
                if SubStr(name, -1) = "/"
                    continue
                total += size
                if !first
                    first := name
            }
        }
        if !first || SubStr(first, 1, 1) = "-"
            return false

        pwds := []
        seen := Map()
        addPwd(p)
        {
            if p && !seen.Has(p)
            {
                seen[p] := true
                pwds.Push(p)
            }
        }
        passPwd := knownPassword
        if passPwd = "" && RegExMatch(pass, '-p"((?:[^"\\]|\\.)*)"', &m)
            passPwd := m[1]
        addPwd(passPwd)
        this.EnsureTaskPasswordLibrary()
        for p in this.password
            addPwd(p)
        if !pwds.Length
            return false

        try DirCreate(tmpDir)

        pg := "", txt := "", bar := ""
        cancelled := false
        if !this.SilentMode()
        {
            pg := Gui("+AlwaysOnTop", "SmartZip - bsdtar")
            pg.SetFont("s10")
            eng := pg.AddText(PopupStyle.TextOptions("w460"), "解压引擎：bsdtar / libarchive（" this.bsdtarExe "）")
            txt := pg.AddText(PopupStyle.TextOptions("w460"), "正在准备测试密码...")
            bar := pg.AddProgress("w460 h20 Range0-100")
            btn := pg.AddButton("w100", "取消")
            btn.OnEvent("Click", (*) => cancelled := true)
            PopupStyle.Apply(pg)
            pg.Show("w500 h160")
        }

        found := ""
        foundIdx := 0
        for idx, pwd in pwds
        {
            if cancelled
                break
            if pg
            {
                txt.Value := "正在试第 " idx " / " pwds.Length " 个密码（引擎：bsdtar）"
                bar.Value := Round((idx - 1) / pwds.Length * 100)
                Sleep(30)
            }
            ; 条目名/密码不经过 cmd.exe，避免引号和 & 被解释成命令。
            cmd := QuoteArg(this.bsdtarExe) " --passphrase " QuoteArg(pwd) " -xOf " QuoteArg(path) " " QuoteArg(first)
            code := this.RunQuiet(cmd)
            if (code = 0)
            {
                found := pwd
                foundIdx := idx
                break
            }
        }

        if found && !cancelled
        {
            if pg
            {
                txt.Value := "已命中第 " foundIdx " / " pwds.Length " 个密码（引擎：bsdtar）"
                bar.Value := 100
                Sleep(200)
            }
            this.AddStep("密码匹配: 第 " foundIdx " / " pwds.Length " 个（bsdtar）")
        }

        if !found || cancelled
        {
            this.AddStep("ERROR: bsdtar 未识别密码")
            if pg
            {
                PopupStyle.Forget(pg)
                try pg.Destroy()
            }
            if !this.failReason
                this.failReason := "bsdtar 无法识别密码"
            return false
        }

        if pg
            txt.Value := "正在用 bsdtar 解压...（引擎：bsdtar / libarchive）"
        this.AddStep("bsdtar: 解压 -> " tmpDir)
        pid := 0
        try
            Run(QuoteArg(this.bsdtarExe) " --passphrase " QuoteArg(found) " -xf " QuoteArg(path) " -C " QuoteArg(tmpDir), , "Hide", &pid)
        catch
            pid := 0
        if pid
            this.AssignPidToKillJob(pid)
        if !pid
        {
            if pg
            {
                PopupStyle.Forget(pg)
                try pg.Destroy()
            }
            return false
        }

        while ProcessExist(pid)
        {
            WatchService.PumpNotify()
            if cancelled
            {
                try ProcessClose(pid)
                break
            }
            if pg
            {
                size := this.DirSize(tmpDir)
                pct := total ? Min(99, Round(size / total * 100)) : 0
                bar.Value := pct
            }
            Sleep(200)
        }
        if !cancelled
            try ProcessWaitClose(pid, 1800)
        if pg
        {
            PopupStyle.Forget(pg)
            try pg.Destroy()
        }

        ;双保险：即使 bsdtar 版本没有在列表里暴露链接，也不接受解压出的 reparse point。
        if !cancelled && DirExist(tmpDir)
        {
            loop files tmpDir "\*.*", "RDF"
            {
                if InStr(A_LoopFileAttrib, "L")
                {
                    this.unsafeArchive := true
                    this.failReason := "bsdtar 解压出链接条目，已拒绝"
                    try DirDelete(tmpDir, 1)
                    return false
                }
            }
        }

        if this.DirSize(tmpDir) > 0 && !cancelled
        {
            if found != passPwd
                this.AddPass(found, false)
            this.exitCode := 0
            this.failReason := ""
            extractedPassword := found
            if this.resultNotify && !this.worker && this.needPass = 3
            {
                ; 7-Zip 无法探测时，确认 bsdtar 测试的条目确实需要密码。
                cmd := QuoteArg(this.bsdtarExe) " -xOf " QuoteArg(path) " " QuoteArg(first)
                try
                    if this.RunQuiet(cmd) = 0
                        extractedPassword := ""
            }
            return true
        }

        if !this.failReason
            this.failReason := "bsdtar 解压失败"
        return false
    }

