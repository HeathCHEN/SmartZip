; SmartZip 流程分区（Tasks.ahk）：由 SmartZip.ahk 的 class SmartZip 通过 #Include 组成。

    ; 时间轴起点：优先用右键/MSIX 交过来的 QPC；只接受本次启动内 2 分钟内的起点
    TaskSubmitted()
    {
        if this.handoffStart
        {
            now := this.ClockNow()
            if this.handoffStart <= now && this.ClockMs(now - this.handoffStart) < 120000
                return this.handoffStart
        }
        return this.ClockNow()
    }

    NewTask(action, sources, result)
    {
        pid := DllCall("GetCurrentProcessId", "UInt")
        DllCall("GetSystemTimePreciseAsFileTime", "Int64*", &order := 0)
        submitted := this.TaskSubmitted()
        id := this.NewGuid()
        return { id: id, owner: pid, token: this.TaskProcessToken(pid),
            time: FormatTime(A_Now, "yyyy-MM-dd HH:mm:ss"), file: sources[1], action: action, controllable: this.queuedTaskId != "",
            codePage: SubStr(this.codePage, 7), options: this.commandOptions.args, sources: sources, outputs: [], result: result,
            order: order, files: 0, size: 0, steps: [], passwordUsed: false, password: "", passwordMode: "",
            submitted: submitted, start: submitted, started: 0, finished: 0, totalMs: 0, stages: [],
            batch: this.batchId, timing: true, pauseNote: false, endUnknown: false }
    }

    TaskProcessToken(pid)
    {
        process := DllCall("OpenProcess", "UInt", 0x101000, "Int", false, "UInt", pid, "Ptr")
        if !process
            return 0
        try
        {
            if DllCall("WaitForSingleObject", "Ptr", process, "UInt", 0, "UInt") != 258
                return 0
            times := Buffer(32)
            if DllCall("GetProcessTimes", "Ptr", process, "Ptr", times, "Ptr", times.Ptr + 8,
                "Ptr", times.Ptr + 16, "Ptr", times.Ptr + 24)
                return NumGet(times, 0, "Int64")
            return 0
        }
        finally
            DllCall("CloseHandle", "Ptr", process)
    }

    TaskPath(id) => A_ScriptDir "\SmartZip.task." id

    ; 暂停标记由设置窗口写入，任务进程收尾时读取后删除；只用于提示“耗时含暂停”
    PauseMarkerPath(id) => A_ScriptDir "\SmartZip.task." id ".paused"

    ; ===== 阶段计时（QueryPerformanceCounter 单调时钟）=====
    ClockFreq()
    {
        static freq := 0
        if !freq
            DllCall("QueryPerformanceFrequency", "Int64*", &freq := 0)
        return freq
    }

    ClockNow()
    {
        DllCall("QueryPerformanceCounter", "Int64*", &now := 0)
        return now
    }

    ClockMs(ticks)
    {
        freq := this.ClockFreq()
        return freq ? Round(ticks * 1000 / freq) : 0
    }

    TaskElapsed(entry := "")
    {
        if !IsObject(entry)
            entry := this.currentLog
        if !entry || !entry.HasProp("start") || !entry.start
            return 0
        now := this.ClockNow()
        return now > entry.start ? this.ClockMs(now - entry.start) : 0
    }

    StageBegin(name, kind := "normal", startTicks := 0)
    {
        if !this.currentLog || !this.HasOwnProp("timeline")
            return 0
        stage := { id: ++this.stageSeq, parent: this.stageStack.Length ? this.stageStack[this.stageStack.Length].id : 0,
            name: name, kind: kind, start: startTicks ? startTicks : this.ClockNow(), end: 0, status: "run", detail: "" }
        this.timeline.Push(stage)
        this.stageStack.Push(stage)
        this.SaveTaskProgress()
        return stage.id
    }

    StageEnd(id, status := "ok", detail := "")
    {
        if !id || !this.HasOwnProp("timeline")
            return
        stage := 0
        for item in this.timeline
            if item.id = id
            {
                stage := item
                break
            }
        if !stage || stage.end
            return
        stage.end := this.ClockNow()
        if stage.end < stage.start
            stage.end := stage.start
        stage.status := status
        stage.detail := StrReplace(StrReplace(detail, "`r", " "), "`n", " ")
        while this.stageStack.Length
        {
            last := this.stageStack.Pop()
            if last.id = id
                break
        }
        this.SaveTaskProgress()
    }

    ; 失败/取消时优先用真实结束状态，别把半途中断标成成功
    StageResultStatus(ok := true)
    {
        if this.wasCancelled || this.copyWasCancelled
            return "cancel"
        if !ok || this.failReason || this.failures.Length || this.copyFailed
            return "fail"
        return "ok"
    }

    ; 运行中的任务：阶段开始/结束就刷新 live 文件，任务列表每秒轮询能看到实时进度
    SaveTaskProgress()
    {
        entry := this.currentLog
        if !entry || (this.HasOwnProp("taskFinishing") && this.taskFinishing)
            return
        try this.WriteLiveTask(entry)
    }

    StageOffsetMs(entry, ticks)
    {
        if !ticks || !entry.HasProp("start") || !entry.start || ticks <= entry.start
            return 0
        return this.ClockMs(ticks - entry.start)
    }

    ; 用 ToolHelp 快照按父进程找本次任务的 7zG：比 WMI 便宜，也不受 WMI 偶发阻塞影响
    ChildProcessIds(name)
    {
        me := DllCall("GetCurrentProcessId", "UInt")
        result := []
        ; PROCESSENTRY32W 的字段偏移随位数变化
        size := A_PtrSize = 8 ? 568 : 556
        parentOffset := A_PtrSize = 8 ? 32 : 24
        exeOffset := A_PtrSize = 8 ? 44 : 36
        snapshot := DllCall("CreateToolhelp32Snapshot", "UInt", 0x2, "UInt", 0, "Ptr")
        if snapshot = -1
            return result
        entry := Buffer(size, 0)
        NumPut("UInt", size, entry, 0)
        try
        {
            if DllCall("Process32FirstW", "Ptr", snapshot, "Ptr", entry)
            {
                loop
                {
                    pid := NumGet(entry, 8, "UInt")
                    parent := NumGet(entry, parentOffset, "UInt")
                    exe := StrGet(entry.Ptr + exeOffset, 260, "UTF-16")
                    if parent = me && StrLower(exe) = StrLower(name)
                        result.Push(pid)
                    if !DllCall("Process32NextW", "Ptr", snapshot, "Ptr", entry)
                        break
                }
            }
        }
        finally
            DllCall("CloseHandle", "Ptr", snapshot)
        return result
    }

    ; RunWait 期间 this.pid 未必已有值；按父进程找到本次任务的 7zG，找到后缓存
    Manual7zGPid()
    {
        if this.pid && ProcessExist(this.pid)
            return this.pid
        if this.HasOwnProp("manualGpid") && this.manualGpid
        {
            if ProcessExist(this.manualGpid)
                return this.manualGpid
            this.DeleteProp("manualGpid")
        }
        if this.HasOwnProp("manualGpidTick") && A_TickCount - this.manualGpidTick < 200
            return 0
        this.manualGpidTick := A_TickCount
        for pid in this.ChildProcessIds("7zG.exe")
        {
            this.manualGpid := pid
            return pid
        }
        return 0
    }

    BeginManualPasswordStages()
    {
        this.manualTask := true
        this.manualRunStage := this.StageBegin("启动 7-Zip")
        this.manualWaitStage := 0
    }

    TrackManualPasswordStage(prompt)
    {
        if !this.HasOwnProp("manualTask") || !this.manualTask
            return
        if prompt
        {
            if this.manualRunStage
            {
                this.StageEnd(this.manualRunStage, "ok", "弹出密码框，暂停解压计时")
                this.manualRunStage := 0
            }
            if !this.manualWaitStage
                this.manualWaitStage := this.StageBegin("等待输入密码", "wait")
        }
        else if this.manualWaitStage
        {
            this.StageEnd(this.manualWaitStage, "ok", "密码已提交")
            this.manualWaitStage := 0
            this.manualRunStage := this.StageBegin("继续解压")
        }
    }

    FinishManualPasswordStages()
    {
        if !this.HasOwnProp("manualTask") || !this.manualTask
            return
        status := this.exitCode = 255 || this.wasCancelled ? "cancel" : (this.exitCode = 0 ? "ok" : "fail")
        if this.manualWaitStage
            this.StageEnd(this.manualWaitStage, status)
        if this.manualRunStage
            this.StageEnd(this.manualRunStage, status, "退出码 " this.exitCode)
        this.manualWaitStage := 0
        this.manualRunStage := 0
        this.DeleteProp("manualTask")
        if this.HasOwnProp("manualGpid")
            this.DeleteProp("manualGpid")
    }

    StartTask(entry, queuedId := "", childReport := "")
    {
        exe := SelfExecutableCommand()
        args := entry.action (entry.options.Length ? this.TaskPaths(entry.options) " --" : "") this.TaskPaths(entry.sources)
        if entry.codePage
            args := "--sz-code-page=" entry.codePage " " args
        ; 只有排队子进程才带批次；重试历史任务不从旧批次继承
        if queuedId && entry.HasProp("batch") && entry.batch
            args := "--sz-batch=" entry.batch " " args
        if queuedId
            args := "--sz-task=" queuedId " " args
        if childReport
            args := this.TaskPaths(["--sz-report=" childReport]) " " args
        Run(exe " " args, A_ScriptDir, , &pid)
        return pid
    }

    BeginLog()
    {
        entry := this.NewTask(this.to, this.arr, "进行中")
        this.timeline := []
        this.stageStack := []
        this.stageSeq := 0
        this.taskFinishing := false
        entry.stages := this.timeline
        this.currentLog := entry
        try this.WithTaskLogLock(() => this.ClaimTask(entry))
        now := this.ClockNow()
        entry.started := now
        if entry.HasProp("queueStart") && entry.queueStart && now > entry.queueStart
        {
            stage := this.StageBegin("排队等待（不计入解压步骤）", "queue", entry.queueStart)
            this.StageEnd(stage, "ok")
        }
        else if this.handoffStart && entry.start = this.handoffStart && now > entry.start
        {
            ; 右键/MSIX 交接：从收到启动命令到脚本接手；点击到首次打点之前的时间未计入
            stage := this.StageBegin("启动与交接", "meta", entry.start)
            this.StageEnd(stage, "ok", "收到启动命令后开始计时；点击到首次打点之前未计入")
        }
        this.SaveTaskProgress()
        if !this.HasOwnProp("taskExit")
        {
            this.taskExit := ObjBindMethod(this, "TaskOnExit")
            OnExit(this.taskExit)
        }
    }

    ClaimTask(entry)
    {
        if this.queuedTaskId
        {
            previous := this.ReadLiveTask(this.TaskPath(this.queuedTaskId))
            if previous && previous.result = "排队中" && previous.file = entry.file
            {
                entry.id := previous.id, entry.time := previous.time
                ; 父进程排队时刻的单调时钟起点（同批次任务共用），用于显示队列等待
                if previous.HasProp("start") && previous.start
                {
                    entry.start := previous.start
                    entry.submitted := previous.start
                    entry.queueStart := previous.start
                }
                if previous.HasProp("batch") && previous.batch
                    entry.batch := previous.batch
            }
        }
        this.WriteLiveTask(entry)
    }

    WriteLiveTask(entry)
    {
        ReplaceUtf8TextFile(this.TaskPath(entry.id), this.LogToText(entry))
    }

    ReadLiveTask(path)
    {
        try return this.ParseLogBlock(FileRead(path, "UTF-8"))
        return ""
    }

    AddStep(value)
    {
        entry := this.currentLog
        if !entry
            return
        value := SubStr(value, 1, 2000)
        if entry.steps.Length && entry.steps[entry.steps.Length] = value
            return
        entry.steps.Push(value)
        path := this.TaskPath(entry.id)
        if FileExist(path)
            try FileAppend("`n" this.FormatTaskStep(entry, value), path, "UTF-8")
    }

    RecordTaskResult(entry)
    {
        if !ini.previewCache || entry.action != "x" || (entry.result != "成功" && entry.result != "部分成功")
            return
        passwordUsed := entry.HasProp("passwordUsed") && entry.passwordUsed
        vaultProtected := this.IsVaultProtectedNow()
        ; 未开启密码库保护时保持原状：使用过密码的任务不写明文结果缓存。
        if passwordUsed && !vaultProtected
            return
        if entry.sources.Length > 1 || !entry.outputs.Length
            return
        source := entry.sources.Length ? entry.sources[1] : entry.file
        if !FileExist(source)
            return
        ; 下载监视解压期间源文件临时改名为「原名.解压中」：结果缓存键与正文都记录还原后的原始路径，
        ; 否则还原原名后预览端按原路径查找永远命中不了。
        cacheSource := source
        try cacheSource := this.DisplayArchivePath(source)
        catch
            cacheSource := source
        if !cacheSource
            cacheSource := source
        if WatchIsInProgressPath(cacheSource)
            cacheSource := WatchStripInProgressSuffix(cacheSource)
        hash := PreviewFileHash(source)
        if !hash
            return
        entries := [], truncated := false
        for out in entry.outputs
        {
            if DirExist(out)
            {
                SplitPath(out, &name)
                entries.Push("D" Chr(9) CacheEncode(name))
                prefix := StrLen(out) + 2
                loop files out "\*.*", "FR"
                {
                    relative := SubStr(A_LoopFileFullPath, prefix)
                    entries.Push("F" Chr(9) CacheEncode(name "\" relative) Chr(9) A_LoopFileSize)
                    if entries.Length >= 4000
                    {
                        truncated := true
                        break 2
                    }
                }
            }
            else if FileExist(out)
            {
                SplitPath(out, &name)
                entries.Push("F" Chr(9) CacheEncode(name) Chr(9) FileGetSize(out))
            }
        }
        if !entries.Length
            return
        file := PreviewCacheFile(cacheSource, "result", hash, true)
        if !file
            return
        if passwordUsed
        {
            ; 开启密码库保护：使用过密码的任务缓存必须用当前解锁的密码库凭据密封；
            ; 没有可用凭据时直接跳过写入，绝不回退成明文。
            vault := this.TaskResultVault()
            if !vault
                return
            credential := this.TaskResultVaultCredential(vault)
            if !credential
                return
            ; 先按密文读取上限裁剪条目，保证写出的 r2 一定能被 PasswordVault.Parse 读回。
            fit := PreviewActualResultFitText(cacheSource, hash, entry.id, entry.time, this.PreviewRulesKey(), truncated, entries)
            if !fit.text
                return
            text := fit.text
            try text := PreviewActualResultSeal(text, hash, credential, vault.mode)
            catch
                return
        }
        else
            text := PreviewActualResultText(cacheSource, hash, entry.id, entry.time, this.PreviewRulesKey(), truncated, entries)
        try
        {
            dir := PreviewCacheDir()
            if !DirExist(dir)
                DirCreate(dir)
            WriteTextAtomic(file, text, "UTF-8")
            PreviewCacheTrim()
        }
        catch
        {
        }
    }

    TaskResultVault()
    {
        try
        {
            if !this.IsVaultProtectedNow()
                return 0
            return PasswordVault.Read()
        }
        catch
            return 0
    }

    ; 结果缓存加密凭据：优先用本次任务已解锁的密码库凭据，其次复用当前登录会话记住的凭据。
    TaskResultVaultCredential(vault)
    {
        if !vault
            return 0
        credential := this.HasOwnProp("vaultCredential") ? this.vaultCredential : 0
        if credential && PasswordVault.Matches(vault, credential)
            return credential
        try credential := PasswordVault.Remembered(vault)
        catch
            credential := 0
        return credential && PasswordVault.Matches(vault, credential) ? credential : 0
    }

    FinishTask(result := "")
    {
        if !(entry := this.currentLog)
            return
        ; 复制可能删除本地副本，优先保留仍存在的复制目标。
        for path in this.outputs
        {
            if this.copiedTo.Has(path) && FileExist(this.copiedTo[path])
                entry.outputs.Push(this.copiedTo[path])
            else if this.to != "copy" && FileExist(path)
                entry.outputs.Push(path)
        }

        if result
            entry.result := result
        else if this.wasCancelled || this.copyWasCancelled || (this.exitCode = 255 && !this.successCount)
            entry.result := "已取消"
        else if this.failures.Length || this.copyFailed
            entry.result := entry.outputs.Length ? "部分成功" : "失败"
        else if this.skips.Length
            entry.result := "跳过"
        else if this.copyWasSkipped || this.mojibakeSkippedCopy
            entry.result := "部分成功"
        else
            entry.result := "成功"

        ; 任务总耗时 = 时间轴首尾差（含交接/排队，不是各阶段相加）
        this.taskFinishing := true
        entry.finished := this.ClockNow()
        entry.endUnknown := false
        entry.totalMs := Max(0, this.ClockMs(entry.finished - entry.start))
        marker := this.PauseMarkerPath(entry.id)
        if FileExist(marker)
        {
            entry.pauseNote := true
            try FileDelete(marker)
        }
        ; 强杀、异常退出等路径下仍打开的阶段：用真实结束时间收尾，不虚构成功
        finalStatus := this.StageResultStatus(entry.result = "成功" || entry.result = "部分成功" || entry.result = "跳过")
        while this.stageStack.Length
        {
            stage := this.stageStack.Pop()
            if !stage.end
            {
                stage.end := entry.finished
                if stage.end < stage.start
                    stage.end := stage.start
                stage.status := finalStatus
                if !stage.detail
                    stage.detail := "任务结束时收尾"
            }
        }

        this.RecordTaskPassword(entry)
        this.RecordTaskResult(entry)
        this.currentLog := ""
        this.completedEntry := entry
        try this.CommitTask(entry)
    }

    TaskOnExit(reason, code)
    {
        if !this.currentLog
            return
        try
        {
            this.FinishTask(code = 255 || this.wasCancelled ? "已取消" : "已中断")
            if this.commandReportPath || this.childReportPath
                this.WriteCommandReport()
        }
    }

    WithTaskLogLock(action)
    {
        ; 读入再裁剪日志与并行进程追加使用同一个锁。
        dir := StrLower(A_ScriptDir)
        key := DllCall("ntdll\RtlComputeCrc32", "UInt", 0, "Str", dir, "UInt", StrLen(dir) * 2, "UInt")
        return WithNamedMutex("Local\SmartZip.Tasks." key, 3000, "任务记录暂时无法访问，请稍后重试。", action)
    }

    CommitTask(entry)
    {
        this.WithTaskLogLock(() => this.StoreTask(entry))
    }

    StoreTask(entry)
    {
        static divider := "`n===== SmartZip log =====`n"
        path := A_ScriptDir "\SmartZip.log"
        history := this.ReadLogBlocks()
        block := this.LogToText(entry)
        history.Push(block)
        limit := Max(1, Integer(ini.Read("logMax", "100", "set") || 100))
        if history.Length > limit
        {
            text := ""
            loop limit
                text .= history[history.Length - limit + A_Index] divider
            ReplaceUtf8TextFile(path, text)
        }
        else
            FileAppend(block divider, path, "UTF-8")
        try FileDelete(this.TaskPath(entry.id))
        try FileDelete(this.PauseMarkerPath(entry.id))
    }

    RecoverTask(id, expectedOwner)
    {
        entry := this.ReadLiveTask(this.TaskPath(id))
        if entry && entry.owner = expectedOwner && entry.result = "排队中"
        {
            entry.result := "已中断"
            entry.endUnknown := true
            entry.finished := 0
            entry.steps.Push("启动进程在接手任务前退出。")
            this.StoreTask(entry)
        }
    }

    ReadTaskRows()
    {
        stamp := this.GetTaskStamp()
        rows := this.WithTaskLogLock(ObjBindMethod(this, "LoadTaskRows"))
        this.logStamp := stamp
        return rows
    }

    LoadTaskRows()
    {
        history := this.ReadLogHistory()
        completed := Map()
        for entry in history
            if entry.id
                completed[entry.id] := true
        live := Map(), owners := Map(), order := "", this.liveOwners := Map()
        loop files A_ScriptDir "\SmartZip.task.*"
        {
            if !RegExMatch(A_LoopFileName, "^SmartZip\.task\.([0-9A-Fa-f-]{36})$", &name)
                continue
            entry := this.ReadLiveTask(A_LoopFileFullPath)
            if !entry || entry.id != name[1] || !entry.owner
                continue
            if !owners.Has(entry.owner)
                owners[entry.owner] := this.TaskProcessToken(entry.owner)
            if completed.Has(entry.id)
            {
                try FileDelete(A_LoopFileFullPath)
                try FileDelete(this.PauseMarkerPath(entry.id))
            }
            else if owners[entry.owner] != entry.token
            {
                entry.result := "已中断"
                entry.endUnknown := true
                entry.finished := 0
                ; 终止时间未知：总耗时只保留到最后一次写盘时记录到的事件位置（下界），
                ; 不把轮询发现进程退出的时刻当成精确终点。
                last := entry.HasProp("totalMs") ? entry.totalMs : 0
                for stage in entry.stages
                    if stage.HasProp("startMs")
                        last := Max(last, stage.startMs + stage.durMs)
                entry.totalMs := last
                entry.steps.Push("任务进程已退出。")
                if FileExist(this.PauseMarkerPath(entry.id))
                    entry.pauseNote := true
                ; 进程被强杀时阶段来不及正常收尾：标成已取消并保留最后一次记录到的耗时
                for stage in entry.stages
                    if stage.status = "run"
                        stage.status := "cancel"
                this.StoreTask(entry)
                history.Push(entry)
            }
            else
            {
                this.liveOwners[entry.owner] := entry.token
                entry.live := true
                ; 运行中的任务不用等下一次写盘：按 QPC 当前时间实时推算总耗时和进行中阶段
                liveMs := this.TaskElapsed(entry)
                if liveMs > 0
                {
                    entry.totalMs := liveMs
                    for stage in entry.stages
                        if stage.status = "run"
                            stage.durMs := Max(0, liveMs - stage.startMs)
                }
                key := (entry.result = "排队中" ? "1" : "0") "|" entry.order "|" entry.id
                order .= key "`n"
                live[key] := entry
            }
        }

        rows := []
        for key in StrSplit(Sort(RTrim(order, "`n")), "`n")
            if live.Has(key)
                rows.Push(live[key])
        loop Min(history.Length, this.logMax)
            rows.Push(history[history.Length - A_Index + 1])
        return rows
    }

    TaskFileStamp(path)
    {
        data := Buffer(36)
        if DllCall("GetFileAttributesExW", "Str", path, "Int", 0, "Ptr", data)
            return NumGet(data, 20, "UInt64") ":" NumGet(data, 28, "UInt") ":" NumGet(data, 32, "UInt")
        return ""
    }

    GetTaskStamp()
    {
        stamp := this.TaskFileStamp(A_ScriptDir "\SmartZip.log")
        loop files A_ScriptDir "\SmartZip.task.*"
            if A_LoopFileName ~= "^SmartZip\.task\.[0-9A-Fa-f-]{36}$"
                stamp .= "|" A_LoopFileName ":" this.TaskFileStamp(A_LoopFileFullPath)
        return stamp
    }

    RefreshLog()
    {
        if !this.settingsPanel
            return
        this.RefreshFlowState()
        changed := this.GetTaskStamp() != this.logStamp
        ; 运行中的任务每秒都刷新一次，前端据此用 QPC 当前时间推算进行中阶段
        if !changed && this.liveOwners.Count
            changed := true
        if !changed
            for pid, token in this.liveOwners
                if this.TaskProcessToken(pid) != token
                {
                    changed := true
                    break
                }
        if changed
            try this.settingsPanel.RenderLog()
    }

    ReadLogHistory()
    {
        rows := [], occurrences := Map()
        for block in this.ReadLogBlocks()
        {
            entry := this.ParseLogBlock(block)
            if !entry
                continue
            if !entry.id
            {
                key := entry.time "|" entry.file "|"
                occurrences[key] := (occurrences.Has(key) ? occurrences[key] : 0) + 1
                entry.key := "legacy|" key occurrences[key]
            }
            else
                entry.key := entry.id
            rows.Push(entry)
        }
        return rows
    }

    ReadLogBlocks()
    {
        rows := []
        path := A_ScriptDir "\SmartZip.log"
        if FileExist(path)
            for block in StrSplit(FileRead(path, "UTF-8"), "`n===== SmartZip log =====")
                if Trim(block, "`r`n `t")
                    rows.Push(Trim(block, "`r`n"))
        return rows
    }

    ClearLog()
    {
        this.WithTaskLogLock(() => ReplaceUtf8TextFile(A_ScriptDir "\SmartZip.log", ""))
        this.settingsPanel.RenderLog()
    }

    TaskProcessList()
    {
        list := []
        try
        {
            for proc in ComObjGet("winmgmts:").ExecQuery("Select ProcessId,ParentProcessId,CommandLine from Win32_Process")
                list.Push({ pid: proc.ProcessId, parent: proc.ParentProcessId, cmd: proc.CommandLine })
        }
        return list
    }

    TaskProcessIds(id)
    {
        pids := []
        if !id
            return pids
        for proc in this.TaskProcessList()
            if proc.cmd && InStr(proc.cmd, "--sz-task=" id)
                pids.Push(proc.pid)
        return pids
    }

    TaskTreeIds(pids)
    {
        all := Map()
        for pid in pids
            all[pid] := true
        if !all.Count
            return []
        procs := this.TaskProcessList()
        changed := true
        while changed
        {
            changed := false
            for proc in procs
                if all.Has(proc.parent) && !all.Has(proc.pid)
                {
                    all[proc.pid] := true
                    changed := true
                }
        }
        result := []
        for pid, _ in all
            result.Push(pid)
        return result
    }

    SuspendTaskTree(pids, suspend)
    {
        for pid in pids
        {
            handle := DllCall("OpenProcess", "UInt", 0x0800, "Int", false, "UInt", pid, "Ptr")
            if !handle
                continue
            try DllCall("ntdll\Nt" (suspend ? "Suspend" : "Resume") "Process", "Ptr", handle)
            DllCall("CloseHandle", "Ptr", handle)
        }
    }

    PauseTask(entry)
    {
        pids := this.TaskProcessIds(entry.id)
        if !pids.Length
        {
            try this.settingsPanel.Send("status", "任务进程已结束。")
            return
        }
        this.SuspendTaskTree(this.TaskTreeIds(pids), true)
        this.pausedTasks[entry.id] := true
        ; 暂停期间没有精确的起止事件，只做标记，收尾时提示“耗时含暂停”
        try FileAppend("1", this.PauseMarkerPath(entry.id), "UTF-8")
        try this.settingsPanel.Send("status", "已暂停任务；点「继续」恢复。")
        try this.settingsPanel.RenderLog()
    }

    ResumeTask(entry)
    {
        pids := this.TaskProcessIds(entry.id)
        this.SuspendTaskTree(this.TaskTreeIds(pids), false)
        this.pausedTasks.Delete(entry.id)
        try this.settingsPanel.Send("status", "已继续任务。")
        try this.settingsPanel.RenderLog()
    }

    CancelTask(entry)
    {
        pids := this.TaskProcessIds(entry.id)
        if !pids.Length
        {
            try this.settingsPanel.Send("status", "任务进程已结束，无需取消。")
            return
        }
        for pid in this.TaskTreeIds(pids)
            try RunWait('taskkill /T /F /PID ' pid, , "Hide")
        this.pausedTasks.Delete(entry.id)
        try this.settingsPanel.Send("status", "已取消任务，已写入的文件会保留。")
    }

    ; 关闭0/删除1/重命名2/命令行错误3/命令行正确4/其他5
    Loging(log, lineNum, level := 5)
    {
        if this.vaultProtected && (level = 3 || level = 4)
            log := "压缩工具命令已执行"
        if this.currentLog
        {
            step := log
            if this.vaultProtected
                step := RegExReplace(step, 'i)(?:^|\h)-p(?:"[^"\r\n]*"|[^\s"]*)', " -p***")
            this.AddStep(step)
        }
        if !this.logLevel || level > this.logLevel
            return

        switch level
        {
            case 5: msg := "其他"
            case 4: msg := "命令行正确"
            case 3: msg := "命令行错误"
            case 2: msg := "重命名"
            case 1: msg := "删除"
        }

        this.log .= Format("[{1}] [{2}] [{3}ms] [{4}]`n{5}", msg, lineNum, A_TickCount - this.now, FormatTime(A_Now, "yyyy/M/d H:m:s"), log) '`n'
        this.now := A_TickCount
    }

    CanControlTask(entry) => TaskLog.CanControlTask(entry)

    CanRetryTask(entry) => TaskLog.CanRetryTask(entry)

    EntryHasTiming(entry) => TaskLog.EntryHasTiming(entry)

    EntryTimingStatus(entry) => TaskLog.EntryTimingStatus(entry)

    FormatDuration(ms) => TaskLog.FormatDuration(ms)

    FormatLogDetail(entry) => TaskLog.Detail(this, entry)

    FormatSize(n) => TaskLog.FormatSize(n)

    FormatTaskStep(entry, step) => TaskLog.FormatTaskStep(this, entry, step)

    FormatTaskSteps(entry, baseDir) => TaskLog.FormatTaskSteps(this, entry, baseDir)

    IsShortenedPath(value) => TaskLog.IsShortenedPath(value)

    IsTaskPath(path) => TaskLog.IsTaskPath(path)

    LogToText(entry) => TaskLog.ToText(this, entry)

    ParseLogBlock(block) => TaskLog.Parse(block)

    ReadLegacyTask(entry) => TaskLog.ReadLegacy(entry)

    ShortenStep(text, base) => TaskLog.ShortenStep(this, text, base)

    StageStatusText(stage) => TaskLog.StageStatusText(stage)

    TaskAction(entry) => TaskLog.Action(entry)

    TaskTimeline(entry) => TaskLog.Timeline(this, entry)

    TaskTimelineTotal(entry) => TaskLog.Total(this, entry)

