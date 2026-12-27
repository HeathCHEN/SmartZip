; 下载监视状态机：实时/轮询扫描、候选判断、解压调用、目录变更通知、提示与系统通知。
; 依赖 WatchState/ArchiveDetect/PasswordVault 等公共模块；设置页与主入口只调用本模块入口。

class WatchService
{
    static ctx := 0
    static mutex := 0
    static hidden := 0
    static cache := 0
    static stopped := false
    static trayPaused := false
    static trayAutoCopyChecked := false
    static scanRequested := false

    static WatchWhen_Always(frame) => true

    static Run()
    {
        frame := { started: false, stop: false }
        WatchSessionPipelineSpec().Run(this, [frame])
    }

    static WatchStep_StartupDown(frame)
    {
        frame.started := false
        claim := WatchClaimOwnership()
        if !claim.ok
        {
            if claim.reason = "running"
            {
                owner := claim.HasProp("owner") ? claim.owner : 0
                newer := !owner || !owner.version || WatchCompareVersion(MainVersion, buildVersion, owner.version, owner.build) <= 0
                WatchLog("已有" (newer ? "相同或更新" : "其他") "版本的 SmartZip 下载监视在运行（" WatchOwnerText(owner) "），本实例不重复启动")
            }
            else if claim.reason = "stop-failed"
            {
                WatchLog("无法停止旧版 SmartZip 下载监视进程（" WatchOwnerText(claim.HasProp("owner") ? claim.owner : 0) "），本实例不重复启动")
            }
            else
                WatchLog("无法取得下载监视单实例锁：" claim.reason)
            return
        }
        this.mutex := claim.mutex

        sevenZipDir := RelativePath(ini.zipDir)
        if !sevenZipDir || !FileExist(sevenZipDir "\7z.exe") || !FileExist(sevenZipDir "\7zG.exe") || !FileExist(sevenZipDir "\7zFM.exe")
        {
            WatchLog("找不到 7-Zip，目录监视未启动")
            this.ReleaseOwnership()
            return
        }
        zip := SmartZip(sevenZipDir)
        if !zip.HasProp("7z") || !FileExist(zip.7z)
        {
            WatchLog("找不到 7-Zip，目录监视未启动")
            this.ReleaseOwnership()
            return
        }
        zip.setShow := true
        zip.guiShow := false

        this.hidden := Gui("-Caption +ToolWindow", "SmartZip 目录监视")
        this.hidden.OnEvent("Close", (*) => ExitApp(0))
        this.hidden.Show("Hide")

        this.ctx := { zip: zip, state: WatchLoadState(), seen: Map(), content: Map(), volumeMeta: Map(), prompt: 0, notify: 0, change: 0,
            extracting: false, checkingVolumes: false, volumeResuming: false,
            pendingVolumes: WatchLoadPendingVolumes(), watchDirs: [], stableRetryUntil: 0,
            pendingRemoved: [], pendingArrived: [], notifyOverflow: false, notifyOverflowRoots: [],
            ignoreNotifyKeys: Map(), notified: Map() }
        if this.ctx.pendingVolumes.entries.Length
            WatchLog("已载入待补齐分卷记录: " this.ctx.pendingVolumes.entries.Length " 项")
        ; 启动时先清理上次留下的失效标记（源文件/产物已不存在或旧版 skipped），
        ; 避免旧标记挡住同路径新文件；仍存在的产物继续保留，不会重复解压。
        this.PruneMissingState()
        WatchRecordsEnsureMigrated()
        WatchProgressClear()
        WatchWritePid()
        try
        {
            if FileExist(WatchLogPath()) && FileGetSize(WatchLogPath()) > 1048576
                FileDelete(WatchLogPath())
        }
        OnExit((*) => this.Cleanup())
        this.SetupTray()
        WatchLog("目录监视已启动")
        WatchFlowReset()
        WatchFlowSet("watch-startup", "完成")
        WatchFlowSet("watch-settings", "执行中")
        frame.started := true
    }

    static WatchStep_SettingsDown(frame)
    {
        if !frame.started
            return
        WatchFlowSet("watch-settings", "完成")
        WatchFlowSet("watch-loop", "执行中")
    }

    static WatchStep_LoopDown(frame)
    {
        if !frame.started
            return
        while true
        {
            if !ini.watchEnabled || UpdateLockActive()
                break
            try this.RunCyclePipeline()
            catch as err
                WatchLog("监视异常：" err.Message)
        }
        WatchFlowSet("watch-loop", "完成")
    }

    static WatchStep_CleanupUp(frame)
    {
        if frame.started
            this.Cleanup()
    }

    ; ===== 单次扫描周期的注册式 Pipeline（洋葱回溯） =====
    static RunCyclePipeline()
    {
        this.SyncTrayAutoCopy()
        frame := { paused: this.trayPaused, scanned: [], inProgressFound: [], stale: [], staleContent: [], staleNotified: [],
            seenKeys: Map(), ready: [], noDirs: false, noReady: false }
        WatchCyclePipelineSpec().Run(this, [frame])
    }

    static WatchStep_NotifySyncDown(frame)
    {
        WatchFlowSet("watch-notify-sync", "执行中")
        try this.SyncNotify()
        catch as err
            WatchLog("实时监视初始化失败，已降级为轮询：" err.Message)
        WatchFlowSet("watch-notify-sync", "完成")
    }

    static WatchStep_NotifyFlushDown(frame)
    {
        if frame.paused
        {
            WatchFlowSet("watch-notify-flush", "已跳过")
            return
        }
        WatchFlowSet("watch-notify-flush", "执行中")
        this.FlushNotifyEvents()
        WatchFlowSet("watch-notify-flush", "完成")
    }

    static WatchStep_PruneDown(frame)
    {
        if frame.paused
        {
            WatchFlowSet("watch-prune", "已跳过")
            return
        }
        WatchFlowSet("watch-prune", "执行中")
        this.PruneMissingState()
        WatchFlowSet("watch-prune", "完成")
    }

    static WatchStep_ScanDown(frame)
    {
        WatchFlowSet("watch-wait", "完成")
        if frame.paused
        {
            WatchFlowSet("watch-scan", "已跳过")
            frame.noDirs := true
            return
        }
        WatchFlowSet("watch-scan", "执行中")
        WatchFlowMetaSet("扫描监视目录")
        dirs := []
        for dir in WatchDirs()
            if DirExist(dir)
                dirs.Push(WatchNormalizePath(dir))
        this.ctx.watchDirs := dirs
        if !dirs.Length
        {
            frame.noDirs := true
            WatchFlowSet("watch-scan", "已跳过")
            WatchFlowSet("watch-recover", "已跳过")
            WatchFlowMetaSet("没有可用的监视目录")
            return
        }
        scanned := [], seenKeys := Map(), inProgressFound := []
        mode := ini.watchRecursive ? "R" : "F"
        for dir in dirs
        {
            loop files dir "\*.*", mode
            {
                path := WatchNormalizePath(A_LoopFileFullPath)
                if WatchIsInProgressPath(path)
                {
                    inProgressFound.Push(path)
                    continue
                }
                key := WatchPathKey(path)
                if seenKeys.Has(key)
                    continue
                seenKeys[key] := true
                scanned.Push(path)
            }
        }
        frame.scanned := scanned
        frame.seenKeys := seenKeys
        frame.inProgressFound := inProgressFound
        stale := []
        for key, entry in this.ctx.seen
            if !seenKeys.Has(key)
                stale.Push(key)
        staleContent := []
        for key, entry in this.ctx.content
            if !seenKeys.Has(key)
                staleContent.Push(key)
        staleNotified := []
        if this.ctx.notified
            for key, entry in this.ctx.notified.Clone()
                if !seenKeys.Has(key)
                    staleNotified.Push(key)
        frame.stale := stale
        frame.staleContent := staleContent
        frame.staleNotified := staleNotified
        WatchFlowSet("watch-scan", "完成")
    }

    static WatchStep_RecoverDown(frame)
    {
        if frame.paused || frame.noDirs
            return
        WatchFlowSet("watch-recover", "执行中")
        for markedPath in frame.inProgressFound
            this.RecoverInProgressFile(markedPath)
        for key in frame.stale
            this.ctx.seen.Delete(key)
        for key in frame.staleContent
            this.ctx.content.Delete(key)
        if frame.staleNotified.Length
            for key in frame.staleNotified
                this.ctx.notified.Delete(key)
        WatchFlowSet("watch-recover", frame.inProgressFound.Length ? "完成" : "已跳过")
    }

    static WatchStep_PendingDown(frame)
    {
        if frame.paused || frame.noDirs
            return
        WatchFlowSet("watch-pending-volumes", "执行中")
        this.CheckPendingVolumes()
        for path in frame.scanned
            this.ObserveVolumeFile(path)
        this.CheckPendingVolumes()
        WatchFlowSet("watch-pending-volumes", "完成")
    }

    static WatchStep_StableDown(frame)
    {
        if frame.paused || frame.noDirs
            return
        WatchFlowSet("watch-stable", "执行中")
        ready := []
        for path in frame.scanned
        {
            if !FileExist(path) || DirExist(path)
                continue
            item := this.Candidate(path)
            if item
                ready.Push(item)
        }
        frame.ready := ready
        frame.noReady := !ready.Length
        WatchFlowSet("watch-stable", ready.Length ? "完成" : "已跳过")
        if ready.Length
            WatchFlowMetaSet("发现 " ready.Length " 个可处理压缩包")
        else
            WatchFlowMetaSet("等待下一次扫描")
    }

    static WatchStep_PromptDown(frame)
    {
        if frame.paused || frame.noDirs || frame.noReady
            return
        if ini.watchAuto
        {
            WatchFlowSet("watch-prompt", "已跳过")
            return
        }
        WatchFlowSet("watch-prompt", "执行中")
        WatchTrayTip(LocIsEnglish() ? (frame.ready.Length " archives ready to extract") : ("发现 " frame.ready.Length " 个可解压的压缩包"), LocTr("SmartZip 下载监视"))
        this.ShowPrompt(frame.ready)
        WatchFlowSet("watch-prompt", "完成")
        WatchFlowSet("watch-dispatch", "已跳过")
    }

    static WatchStep_DispatchDown(frame)
    {
        if frame.paused || frame.noDirs || frame.noReady || !ini.watchAuto
            return
        WatchFlowSet("watch-dispatch", "执行中")
        for item in frame.ready
            this.Process(item)
        WatchFlowSet("watch-dispatch", "完成")
        WatchFlowMetaSet("等待下一次扫描")
    }

    static WatchStep_AfterDown(frame)
    {
        if frame.paused || frame.noDirs || frame.noReady
            return
        WatchFlowSet("watch-pending-volumes", "执行中")
        this.CheckPendingVolumes()
        WatchFlowSet("watch-pending-volumes", "完成")
        WatchFlowMetaSet("等待下一次扫描")
    }

    static WatchStep_WaitDown(frame)
    {
        WatchFlowSet("watch-wait", "执行中")
        this.WaitNext()
        WatchFlowSet("watch-wait", "完成")
    }

    static WatchStep_CycleCleanupUp(frame)
    {
        frame.scanned := []
        frame.ready := []
        frame.inProgressFound := []
        frame.seenKeys := Map()
    }

    ; 目录变更通知：每个本地监视目录一个 ReadDirectoryChangesW 重叠读取（目录句柄 + 事件句柄）。
    ; 除了唤醒扫描，还解析被移出/改名/新增的文件名，立即清理被挪走文件的处理标记，
    ; 这样文件在两次扫描之间快速挪出再挪回时，也不会因为旧标记（同名/同指纹）被跳过。
    ; 网络/UNC 路径或创建句柄失败时列入降级轮询。设置改动（目录/递归）时重建句柄。
    static SyncNotify()
    {
        dirs := []
        for dir in WatchDirs()
            if DirExist(dir)
                dirs.Push(WatchNormalizePath(dir))
        recursive := ini.watchRecursive ? 1 : 0
        key := recursive "|" JoinWatchDirs(dirs, "|")
        if !this.ctx.change
            this.ctx.change := { key: "", recursive: -1, handles: [], degraded: [] }
        notify := this.ctx.change
        if notify.key = key
            return
        this.CloseNotifyHandles(notify)
        notify.key := key
        notify.recursive := recursive
        maxHandles := 60
        for dir in dirs
        {
            if WatchIsNetworkPath(dir) || notify.handles.Length >= maxHandles
            {
                notify.degraded.Push(dir)
                continue
            }
            entry := this.OpenNotifyEntry(dir, recursive)
            if !entry
            {
                notify.degraded.Push(dir)
                continue
            }
            notify.handles.Push(entry)
        }
        this.WriteModeFile()
    }

    static OpenNotifyEntry(dir, recursive)
    {
        ; FILE_LIST_DIRECTORY=1, FILE_SHARE_READ|WRITE|DELETE=7, OPEN_EXISTING=3,
        ; FILE_FLAG_BACKUP_SEMANTICS=0x02000000 | FILE_FLAG_OVERLAPPED=0x40000000
        handle := DllCall("CreateFileW", "Str", dir, "UInt", 1, "UInt", 7, "Ptr", 0, "UInt", 3,
            "UInt", 0x42000000, "Ptr", 0, "Ptr")
        if !handle || handle = -1
            return 0
        event := DllCall("CreateEventW", "Ptr", 0, "Int", false, "Int", false, "Ptr", 0, "Ptr")
        if !event
        {
            DllCall("CloseHandle", "Ptr", handle)
            return 0
        }
        buf := Buffer(65536, 0)
        ovl := Buffer(3 * A_PtrSize + 8, 0)
        NumPut("Ptr", event, ovl, 2 * A_PtrSize + 8)
        entry := { path: dir, handle: handle, event: event, buf: buf, ovl: ovl, recursive: recursive }
        if !this.IssueNotifyRead(entry)
        {
            try DllCall("CloseHandle", "Ptr", handle)
            try DllCall("CloseHandle", "Ptr", event)
            return 0
        }
        return entry
    }

    static IssueNotifyRead(entry)
    {
        ; 重置 OVERLAPPED 的 Internal/InternalHigh/Offset 字段，保留 hEvent。
        NumPut("Ptr", 0, entry.ovl, 0)
        NumPut("Ptr", 0, entry.ovl, A_PtrSize)
        NumPut("UInt", 0, entry.ovl, 2 * A_PtrSize)
        NumPut("UInt", 0, entry.ovl, 2 * A_PtrSize + 4)
        DllCall("ResetEvent", "Ptr", entry.event)
        ; FILE_NOTIFY_CHANGE_FILE_NAME|DIR_NAME|SIZE|LAST_WRITE|CREATION = 0x5B
        ret := DllCall("ReadDirectoryChangesW", "Ptr", entry.handle, "Ptr", entry.buf.Ptr, "UInt", entry.buf.Size,
            "Int", entry.recursive, "UInt", 0x5B, "Ptr", 0, "Ptr", entry.ovl.Ptr, "Ptr", 0, "Int")
        if !ret
        {
            ; ERROR_IO_PENDING = 997 表示异步读取已经排队，正常。
            if A_LastError != 997
                return false
        }
        return true
    }

    static ReadNotifyChanges(entry)
    {
        bytes := 0
        ok := DllCall("GetOverlappedResult", "Ptr", entry.handle, "Ptr", entry.ovl.Ptr, "UInt*", &bytes := 0,
            "Int", false, "Int")
        if !ok
        {
            err := A_LastError
            if err = 996 ; ERROR_IO_INCOMPLETE：仍然在等待，保持原读取
                return true
            ; 缓冲区溢出（ERROR_NOTIFY_ENUM_DIR=1022）等：本次没有文件名可解析，
            ; 记下发生溢出的具体监视根目录，解压结束后只对该目录范围内的源标记重新评估，
            ; 不能误清其它监视目录（或其它路径）的标记。
            if (err = 1022) && this.ctx
            {
                this.ctx.notifyOverflow := true
                root := WatchPathKey(entry.path)
                foundRoot := false
                for oldRoot in this.ctx.notifyOverflowRoots
                    if oldRoot = root
                        foundRoot := true
                if root && !foundRoot
                    this.ctx.notifyOverflowRoots.Push(root)
            }
        }
        removed := [], arrived := []
        if ok
        {
            offset := 0
            while bytes >= 12 && offset >= 0 && offset + 12 <= bytes
            {
                next := NumGet(entry.buf, offset, "UInt")
                action := NumGet(entry.buf, offset + 4, "UInt")
                nameLen := NumGet(entry.buf, offset + 8, "UInt")
                if nameLen > 0 && offset + 12 + nameLen <= bytes
                {
                    rel := StrGet(entry.buf.Ptr + offset + 12, nameLen // 2, "UTF-16")
                    if rel
                    {
                        rel := StrReplace(rel, "/", "\")
                        full := WatchNormalizePath(RTrim(entry.path, "\") "\" RTrim(rel, "\"))
                        ; 1=ADDED, 2=REMOVED, 4=RENAMED_OLD_NAME, 5=RENAMED_NEW_NAME
                        if action = 2 || action = 4
                            removed.Push(full)
                        else if action = 1 || action = 5
                            arrived.Push(full)
                    }
                }
                if next = 0
                    break
                offset += next
            }
        }
        if removed.Length || arrived.Length
            this.InvalidateNotifyPaths(removed, arrived)
        return this.IssueNotifyRead(entry)
    }

    ; 解压阻塞期间由 RunCmd/Run7z 等待循环持续调用：及时读取已经到达的目录变更并重新发起重叠读取，
    ; 避免内核变更缓冲区溢出丢掉文件名；解析出的路径先入队，等当前解压完成后再统一清理标记和全量对账。
    static PumpNotify()
    {
        if !this.ctx || !this.ctx.extracting || !this.ctx.change
            return
        notify := this.ctx.change
        if !notify.handles || !notify.handles.Length
            return
        handles := notify.handles
        for item in handles
        {
            if DllCall("WaitForSingleObject", "Ptr", item.event, "UInt", 0, "UInt") = 0
            {
                if !this.ReadNotifyChanges(item)
                {
                    this.NotifyWaitFailed()
                    break
                }
            }
        }
    }

    ; 解压结束（或失败/等待分卷）后清空事件队列：批量清理移出/改名/同名新文件重新出现路径的标记，
    ; 并安排一次全量对账扫描，保证阻塞期间挪动过的文件仍会重新进入正常处理流程。
    static FlushNotifyEvents()
    {
        if !this.ctx || !this.ctx.state || this.ctx.extracting
            return
        removed := this.ctx.pendingRemoved
        arrived := this.ctx.pendingArrived
        overflow := this.ctx.notifyOverflow
        overflowRoots := this.ctx.notifyOverflowRoots
        this.ctx.pendingRemoved := []
        this.ctx.pendingArrived := []
        this.ctx.notifyOverflow := false
        this.ctx.notifyOverflowRoots := []
        if !removed.Length && !arrived.Length && !overflow
            return
        changedPaths := []
        if removed.Length || arrived.Length
            changedPaths := this.ApplyNotifyPaths(removed, arrived)
        overflowCleared := []
        if overflow
        {
            ; 缓冲区溢出来不及解析具体文件名：只清掉发生溢出的监视根目录下仍存在的源 item
            ; 标记和识别缓存，让下一轮全量扫描重新评估；其它监视目录（即使是同名文件）的
            ; 标记保持不动，仍存在的产物 output 标记也保留，避免解开的结果被重复处理。
            for key, item in this.ctx.state.items.Clone()
            {
                if !item.path || !FileExist(item.path)
                    continue
                pathKey := WatchPathKey(item.path)
                if this.ctx.ignoreNotifyKeys && this.ctx.ignoreNotifyKeys.Has(pathKey)
                    continue
                if !this.InAnyRoot(pathKey, overflowRoots)
                    continue
                this.ctx.state.items.Delete(key)
                overflowCleared.Push(WatchNormalizePath(item.path))
            }
            for key, entry in this.ctx.seen.Clone()
            {
                if this.ctx.ignoreNotifyKeys && this.ctx.ignoreNotifyKeys.Has(key)
                    continue
                if this.InAnyRoot(key, overflowRoots)
                    this.ctx.seen.Delete(key)
            }
            for key, entry in this.ctx.content.Clone()
            {
                if this.ctx.ignoreNotifyKeys && this.ctx.ignoreNotifyKeys.Has(key)
                    continue
                if this.InAnyRoot(key, overflowRoots)
                    this.ctx.content.Delete(key)
            }
            WatchLog("目录变更通知缓冲区溢出，已安排全量对账: " JoinWatchDirs(overflowRoots, "；"))
        }
        if changedPaths.Length || overflowCleared.Length
        {
            WatchSaveState(this.ctx.state)
            detailPaths := []
            detailSeen := Map()
            for path in changedPaths
            {
                key := WatchPathKey(path)
                if !detailSeen.Has(key)
                    detailSeen[key] := true, detailPaths.Push(WatchNormalizePath(path))
            }
            for path in overflowCleared
            {
                key := WatchPathKey(path)
                if !detailSeen.Has(key)
                    detailSeen[key] := true, detailPaths.Push(path)
            }
            WatchLog("清理失效处理标记: 路径已移出/改名/同名新文件出现: " JoinWatchDirs(detailPaths, "；"))
        }
        ; 即使没有旧标记可清，也可能有新文件在解压期间进入等待区；立即唤醒下一轮扫描。
        this.scanRequested := true
    }

    ; 事件里发现了移出/改名/新增路径：源压缩包已不存在或已被替换的 item 标记立刻清掉，
    ; 移出/改名的产物 output 标记也清掉；仍存在的产物不会被误清（只有移出事件才清 output）。
    ; 所有匹配都按完整规范化路径精确进行，不会按文件名误伤其它目录的同名文件。
    ; 正在解压阻塞时只入队，由 FlushNotifyEvents 在当前解压结束后统一应用。
    static InvalidateNotifyPaths(removed, arrived)
    {
        if !this.ctx || !this.ctx.state
            return
        if this.ctx.extracting
        {
            for path in removed
                this.ctx.pendingRemoved.Push(path)
            for path in arrived
                this.ctx.pendingArrived.Push(path)
            return
        }
        changedPaths := this.ApplyNotifyPaths(removed, arrived)
        if changedPaths.Length
        {
            WatchSaveState(this.ctx.state)
            WatchLog("清理失效处理标记: 路径已移出/改名/同名新文件出现: " JoinWatchDirs(changedPaths, "；"))
        }
    }

    static InAnyRoot(key, roots)
    {
        for root in roots
            if WatchPathIsUnder(key, root)
                return true
        return false
    }

    ; 清掉某个完整路径在状态表/识别缓存里的旧标记；includeOutputs=false 时保留产物标记。
    ; 返回是否改动了持久化的 items/outputs 状态。
    static ForgetPathState(key, includeOutputs := true)
    {
        changed := false
        if this.ctx.state && this.ctx.state.items.Has(key)
            this.ctx.state.items.Delete(key), changed := true
        if includeOutputs && this.ctx.state && this.ctx.state.outputs.Has(key)
            this.ctx.state.outputs.Delete(key), changed := true
        if this.ctx.seen && this.ctx.seen.Has(key)
            this.ctx.seen.Delete(key)
        if this.ctx.content && this.ctx.content.Has(key)
            this.ctx.content.Delete(key)
        if this.ctx.volumeMeta && this.ctx.volumeMeta.Has(key)
            this.ctx.volumeMeta.Delete(key)
        if this.ctx.notified && this.ctx.notified.Has(key)
            this.ctx.notified.Delete(key)
        return changed
    }

    ; 清理路径标记并保存状态（提取自 InvalidateNotifyPaths，供即时事件与解压后队列共用）。
    ; 返回发生状态变化的完整路径列表，仅用于日志准确说明清理了哪些路径。
    static ApplyNotifyPaths(removed, arrived)
    {
        if !this.ctx || !this.ctx.state
            return []
        changedPaths := []
        changedSeen := Map()
        for rawPath in removed
        {
            path := WatchNormalizePath(rawPath)
            if !path
                continue
            key := WatchPathKey(path)
            ; 解压期间源文件自己改名成 .解压中 / 恢复原名 / 被 delSource 删除产生的事件
            ; 不能当成外部挪走，否则会把刚写入的完成/失败标记误清并造成重复触发。
            if this.ctx.ignoreNotifyKeys && this.ctx.ignoreNotifyKeys.Has(key)
                continue
            hit := this.ForgetPathState(key, true)
            if hit && !changedSeen.Has(key)
                changedSeen[key] := true, changedPaths.Push(path)
        }
        for rawPath in arrived
        {
            path := WatchNormalizePath(rawPath)
            if !path
                continue
            key := WatchPathKey(path)
            if this.ctx.ignoreNotifyKeys && this.ctx.ignoreNotifyKeys.Has(key)
                continue
            ; 新文件出现在同一完整路径时不能旧 item 标记挡住；output 标记保持，防止重解产物目录里的压缩包。
            hit := this.ForgetPathState(key, false)
            if hit && !changedSeen.Has(key)
                changedSeen[key] := true, changedPaths.Push(path)
        }
        return changedPaths
    }

    static CloseNotifyHandles(notify)
    {
        if !notify
            return
        if notify.handles
        {
            for item in notify.handles
            {
                try DllCall("CancelIoEx", "Ptr", item.handle, "Ptr", 0)
                try DllCall("CloseHandle", "Ptr", item.handle)
                try DllCall("CloseHandle", "Ptr", item.event)
            }
            notify.handles := []
        }
        notify.degraded := []
    }

    static WriteModeFile()
    {
        if !this.ctx || !this.ctx.change
            return
        if !WatchEnsureDir()
            return
        notify := this.ctx.change
        mode := notify.handles.Length = 0 ? "polling" : (notify.degraded.Length = 0 ? "realtime" : "mixed")
        degradedText := ""
        for dir in notify.degraded
            degradedText .= (degradedText != "" ? "|" : "") CacheEncode(dir)
        text := "version=1`nmode=" mode "`nrealtime=" notify.handles.Length "`npolling=" notify.degraded.Length "`ndegraded=" degradedText "`n"
        WriteTextAtomic(WatchModePath(), text, "UTF-8")
    }

    static NotifyWaitFailed()
    {
        WatchLog("目录变更通知等待失败，自动降级为轮询")
        notify := this.ctx.change
        if !notify
            return
        this.CloseNotifyHandles(notify)
        notify.key := (ini.watchRecursive ? 1 : 0) "|" JoinWatchDirs(WatchDirs(), "|")
        for dir in WatchDirs()
            if DirExist(dir)
                notify.degraded.Push(RTrim(dir, "\"))
        this.WriteModeFile()
    }

    static SetupTray()
    {
        ; 注册托盘通知图标的回调消息，点击“开始解压/解压完成/复制完成”等系统通知可直达任务列表。
        OnMessage(0x404, WatchTrayMessage)
        A_IconHidden := false
        TraySetIcon(this.TrayIconPath())
        A_IconTip := LocTr("SmartZip 下载监视")
        A_TrayMenu.Delete()
        A_TrayMenu.Add(LocTr("打开 SmartZip 设置"), (*) => this.OpenSettings())
        A_TrayMenu.Add(LocTr("暂停监视"), (*) => this.TogglePause())
        A_TrayMenu.Add(LocTr("立即扫描"), (*) => this.ScanNow())
        A_TrayMenu.Add(LocTr("自动复制解压结果"), (*) => this.ToggleAutoCopy())
        this.trayAutoCopyChecked := false
        this.SyncTrayAutoCopy()
        A_TrayMenu.Add()
        A_TrayMenu.Add(LocTr("退出下载监视"), (*) => ExitApp(0))
        A_TrayMenu.Default := LocTr("打开 SmartZip 设置")
        if WatchNotifyEnabled("watchNotifyStartup")
            WatchTrayTip(LocTr("下载监视已启动"), LocTr("SmartZip 下载监视"))
    }

    static TrayIconPath()
    {
        icon := RelativePath(ini.icon)
        if icon && FileExist(icon)
            return icon
        if FileExist(A_ScriptDir "\ico.ico")
            return A_ScriptDir "\ico.ico"
        return A_ScriptFullPath
    }

    static LaunchSettings()
    {
        Run(SelfExecutableCommand(), A_ScriptDir)
    }

    static OpenSettings()
    {
        try this.LaunchSettings()
    }

    static Record(item, result, reason := "", output := "", mode := "", chain := "")
    {
        SplitPath(item.path, &name)
        if mode = ""
            mode := WatchModeName()
        WatchAppendRecord(FormatTime(A_Now, "yyyy-MM-dd HH:mm:ss"), item.path, name, WatchSourceDir(item.path), result, reason, output, mode, chain)
    }

    ; 监视记录/详情里的完整链路：a.rar → b.rar → c.rar → 产物（只在 watchShowChain 开启时写入）。
    static ChainRecordText(chainLayers, outputPath := "")
    {
        text := WatchChainArrowText(chainLayers)
        if outputPath != ""
        {
            SplitPath(outputPath, &outName)
            if outName != ""
            {
                ; 失败时可能保留中间层压缩包作为产物，避免出现“b.zip → b.zip”的重复末项。
                lastLayer := chainLayers && chainLayers.Length ? chainLayers[chainLayers.Length] : ""
                if !lastLayer || StrLower(outName) != StrLower(lastLayer)
                    text .= (text != "" ? " → " : "") outName
            }
        }
        return text
    }

    static SyncTrayAutoCopy()
    {
        enabled := Integer(ini.copyTo || 0) != 0
        if enabled = this.trayAutoCopyChecked
            return
        A_TrayMenu.ToggleCheck(LocTr("自动复制解压结果"))
        this.trayAutoCopyChecked := enabled
    }

    static ToggleAutoCopy()
    {
        enabled := !(Integer(ini.copyTo || 0) != 0)
        try ini.setWrite("copyTo", enabled ? 1 : 0)
        catch as err
        {
            WatchLog("切换自动复制解压结果失败：" err.Message)
            return
        }
        this.SyncTrayAutoCopy()
        WatchTrayTip(LocTr(enabled ? "已开启自动复制解压结果" : "已关闭自动复制解压结果"), LocTr("SmartZip 下载监视"))
    }

    static TogglePause()
    {
        this.trayPaused := !this.trayPaused
        A_TrayMenu.ToggleCheck(LocTr("暂停监视"))
        A_IconTip := this.trayPaused ? LocTr("SmartZip 下载监视（已暂停）") : LocTr("SmartZip 下载监视")
        WatchTrayTip(this.trayPaused ? LocTr("已暂停扫描") : LocTr("已继续扫描"), LocTr("SmartZip 下载监视"))
    }

    static ScanNow()
    {
        this.scanRequested := true
        if this.trayPaused
        {
            this.trayPaused := false
            A_TrayMenu.ToggleCheck(LocTr("暂停监视"))
            A_IconTip := LocTr("SmartZip 下载监视")
        }
        WatchTrayTip(LocTr("正在扫描监视文件夹…"), LocTr("SmartZip 下载监视"))
    }

    static WatchSettingsSignature()
    {
        return WatchInterval() "|" JoinWatchDirs(WatchDirs(), "|") "|" ini.watchAuto "|" WatchSilent()
            . "|" ini.watchRecursive "|" ini.watchStable "|" ini.watchEnabled "|" Integer(ini.copyTo || 0)
    }

    ; 尚未处理、正在等待稳定时间的文件距离可处理的剩余毫秒；没有时返回 -1。
    static PendingStableMs()
    {
        if !this.ctx || this.ctx.prompt
            return -1
        stableMs := WatchStable() * 1000
        now := A_TickCount
        earliest := -1
        for key, entry in this.ctx.seen
        {
            stateItem := this.ctx.state.items.Get(key, 0)
            if stateItem && stateItem.sig = entry.sig
            {
                if !(stateItem.status = "prompted" && ini.watchAuto)
                    continue
            }
            remaining := (entry.since + stableMs) - now
            if earliest < 0 || remaining < earliest
                earliest := remaining
        }
        ; 已凑齐、等待稳定时间的分卷组也要按稳定期唤醒下一轮快速复查，
        ; 不能等到 watchInterval（可能被设为 3600 秒）才继续解压。
        if this.ctx.pendingVolumes && this.ctx.pendingVolumes.entries.Length
        {
            for pendingEntry in this.ctx.pendingVolumes.entries
            {
                if !pendingEntry.wasComplete || !pendingEntry.sigTime
                    continue
                remaining := (pendingEntry.sigTime + stableMs) - now
                if earliest < 0 || remaining < earliest
                    earliest := remaining
            }
        }
        return earliest
    }

    static WaitNext()
    {
        interval := Max(3, WatchInterval()) * 1000
        sig := this.WatchSettingsSignature()
        start := A_TickCount
        while true
        {
            if this.scanRequested || this.stopped || this.WatchSettingsSignature() != sig
                break
            now := A_TickCount
            remaining := interval - (now - start)
            if remaining <= 0
                break
            pending := this.trayPaused ? -1 : this.PendingStableMs()
            if pending != -1
            {
                if pending <= 0
                {
                    ; 稳定时间已到，立刻检查；若文件仍被占用等，短暂等待后再检查，避免忙等。
                    if this.ctx.stableRetryUntil > now
                    {
                        retryLeft := this.ctx.stableRetryUntil - now
                        if retryLeft < remaining
                            remaining := retryLeft
                    }
                    else
                    {
                        this.ctx.stableRetryUntil := now + 250
                        break
                    }
                }
                else if pending < remaining
                    remaining := pending
            }
            slice := Min(200, remaining)
            notify := this.ctx.change
            if !this.trayPaused && notify && notify.handles.Length
            {
                handles := notify.handles
                count := handles.Length
                buf := Buffer(A_PtrSize * count, 0)
                for i, item in handles
                    NumPut("Ptr", item.event, buf, (i - 1) * A_PtrSize)
                res := DllCall("WaitForMultipleObjects", "UInt", count, "Ptr", buf.Ptr, "Int", false, "UInt", slice, "UInt")
                if res < count
                {
                    ; WAIT_OBJECT_0 + 目录下标：读取变更明细、清理移出路径标记并立刻重新发起读取
                    item := handles[res + 1]
                    if !this.ReadNotifyChanges(item)
                        this.NotifyWaitFailed()
                    Sleep(10)
                    break
                }
                if res = 0xFFFFFFFF
                {
                    this.NotifyWaitFailed()
                    Sleep(10)
                    break
                }
                ; 等超时：Sleep 让 AHK 处理托盘菜单/关闭消息等消息队列
                Sleep(10)
            }
            else
                Sleep(slice)
        }
        this.scanRequested := false
    }

    static Cleanup()
    {
        if this.stopped
            return
        this.stopped := true
        try A_IconHidden := true
        if this.ctx
        {
            if this.ctx.prompt
                try this.ctx.prompt.gui.Destroy()
            if this.ctx.notify
                try this.ctx.notify.gui.Destroy()
            this.CloseNotifyHandles(this.ctx.change)
            this.ctx.change := 0
        }
        if this.hidden
            try this.hidden.Destroy()
        try FileDelete(WatchPidPath())
        try FileDelete(WatchModePath())
        WatchProgressClear()
        this.ReleaseOwnership()
        WatchLog("目录监视已停止")
        try WatchFlowStop("监听已停止")
        this.ctx := 0
    }

    static ReleaseOwnership()
    {
        if this.mutex
        {
            handle := this.mutex
            this.mutex := 0
            WatchReleaseOwnership(handle)
        }
        else
            WatchReleaseOwnership(0)
    }

    static Tick()
    {
        this.RunCyclePipeline()
    }

    ; 已从监视目录移走/删除的源文件、已删除/挪走的产物目录都不再保留处理标记：
    ; 挪走后再放回按新文件重新处理，即使大小和修改时间与之前相同；仍存在的产物继续
    ; 由 output 标记排除，避免重复解压。监视目录或所在卷本身不可用（如网络盘离线）时保留状态。
    static PruneMissingState()
    {
        if !this.ctx || !this.ctx.state || this.ctx.extracting
            return
        removed := WatchPruneState(this.ctx.state)
        if removed
        {
            WatchSaveState(this.ctx.state)
            WatchLog("清理失效处理标记: " removed " 项")
        }
    }

    static RecordPendingFromIncompleteItem(item)
    {
        if !item || !item.path
            return
        report := ArchiveDetect.InspectSplit(item.path)
        if IsObject(report) && report.isVolume && !report.complete
            this.RecordPendingVolume(report, item.path, "", "")
    }

    ; 目录扫描时观察分卷文件：文件名分卷不齐全时立即暂存；已有等待项时顺便合并新到分卷。
    static ObserveVolumeFile(path)
    {
        if !this.ctx || !this.ctx.pendingVolumes || !path
            return
        p := WatchNormalizePath(path)
        if WatchIsInProgressPath(p) || !FileExist(p) || DirExist(p)
            return
        SplitPath(p, &name, , &ext)
        ext := StrLower(ext)
        if this.TempFile(name, ext) || this.UnderOutput(p)
            return
        hasPending := this.ctx.pendingVolumes.entries.Length > 0
        knownName := this.ArchiveName(name, ext)
        volumeName := name ~= "i)\.(?:part\d+\.rar|[r-z]\d\d|0\d{2,})$"
        if !hasPending && !volumeName
            return
        if hasPending && !knownName && !volumeName && ext != ""
            return
        vol := ArchiveDetect.Volumes(p)
        if vol.kind = "single" && !hasPending
            return
        report := ArchiveDetect.InspectSplit(p)
        if IsObject(report) && report.isVolume && !report.complete
            this.RecordPendingVolume(report, p, "", "")
    }

    static PendingEntryExists(entry)
    {
        if !this.ctx || !this.ctx.pendingVolumes
            return false
        for e in this.ctx.pendingVolumes.entries
            if e = entry
                return true
        return false
    }

    static RemovePendingEntry(entry)
    {
        kept := []
        for e in this.ctx.pendingVolumes.entries
            if !(e = entry)
                kept.Push(e)
        this.ctx.pendingVolumes.entries := kept
    }

    static PendingEntryAcceptsReport(entry, report, seed)
    {
        if !entry || !report
            return false
        if seed
        {
            seedKey := WatchPathKey(seed)
            for p in entry.members
                if WatchPathKey(p) = seedKey
                    return true
            if entry.first && WatchPathKey(entry.first) = seedKey
                return true
        }
        if !report.HasProp("dir") || !report.dir || !entry.dir
            return false
        if WatchPathKey(report.dir) != WatchPathKey(entry.dir)
            return false
        fmt := report.HasProp("kind") ? report.kind : ""
        sameBase := report.HasProp("baseName") && report.baseName && entry.baseName && StrLower(report.baseName) = StrLower(entry.baseName)
        if StrLower(entry.format) = StrLower(fmt)
            return sameBase || fmt = "rar5" || fmt = "rar4"
        return sameBase
    }

    static MergePendingReport(entry, report, seed)
    {
        if report.HasProp("dir") && report.dir
            entry.dir := WatchNormalizePath(report.dir)
        if report.HasProp("baseName") && report.baseName
            entry.baseName := report.baseName
        if report.HasProp("kind") && report.kind
            entry.kind := report.kind
        if report.HasProp("first") && report.first
            entry.first := WatchPendingPath(report.first)
        if seed && !entry.seed
            entry.seed := WatchPendingPath(seed)
        if seed && FileExist(seed)
            entry.seed := WatchPendingPath(seed)
        members := WatchReportMemberPaths(report)
        if !members.Length && seed
            members := [WatchPendingPath(seed)]
        kept := [], seen := Map()
        for p in entry.members
            if FileExist(p)
                WatchPathListAdd(kept, seen, p)
        for p in members
            if FileExist(p) || (entry.first && WatchPathKey(p) = WatchPathKey(entry.first))
                WatchPathListAdd(kept, seen, p)
        if entry.first && entry.first != ""
            WatchPathListAdd(kept, seen, entry.first)
        entry.members := kept
        entry.reason := report.HasProp("reason") && report.reason ? report.reason : entry.reason
    }

    static RecordPendingVolume(report, seedPath, sourcePath, sourceSig)
    {
        if !this.ctx || !this.ctx.pendingVolumes || !IsObject(report) || !report.isVolume || report.complete
            return 0
        seed := WatchPendingPath(seedPath ? seedPath : (report.HasProp("first") ? report.first : ""))
        dir := report.HasProp("dir") && report.dir ? WatchNormalizePath(report.dir) : ""
        if !dir && seed
        {
            SplitPath(seed, , &seedDir)
            dir := WatchNormalizePath(seedDir ? seedDir : A_WorkingDir)
        }
        base := report.HasProp("baseName") && report.baseName ? report.baseName : ArchiveDetect.GroupBaseName(seed)
        fmt := report.HasProp("kind") && report.kind ? report.kind : "volume"
        entry := 0
        for old in this.ctx.pendingVolumes.entries
        {
            if this.PendingEntryAcceptsReport(old, report, seed)
            {
                entry := old
                break
            }
        }
        isNew := !entry
        beforeMembers := isNew ? "" : WatchPendingJoinList(entry.members)
        beforeSources := isNew ? "" : WatchPendingJoinList(entry.sources)
        beforeFirst := isNew ? "" : entry.first
        beforeReason := isNew ? "" : entry.reason
        if !entry
        {
            now := FormatTime(A_Now, "yyyy-MM-dd HH:mm:ss")
            entry := { id: fmt "|" WatchPathKey(dir) "|" StrLower(base), dir: dir, baseName: base,
                format: fmt, kind: fmt, first: "", members: [], sources: [], created: now, updated: now,
                reason: "", seed: seed, sig: "", sigTime: 0, wasComplete: false }
            this.ctx.pendingVolumes.entries.Push(entry)
        }
        this.MergePendingReport(entry, report, seed)
        if sourcePath
        {
            src := WatchPendingPath(sourcePath)
            isMember := false
            for p in entry.members
                if WatchPathKey(p) = WatchPathKey(src)
                    isMember := true
            if entry.first && WatchPathKey(entry.first) = WatchPathKey(src)
                isMember := true
            if !isMember && FileExist(src)
            {
                exists := false
                for old in entry.sources
                    if WatchPathKey(old) = WatchPathKey(src)
                        exists := true
                if !exists
                    entry.sources.Push(src)
            }
        }
        changed := isNew || beforeMembers != WatchPendingJoinList(entry.members) || beforeSources != WatchPendingJoinList(entry.sources) || beforeFirst != entry.first || beforeReason != entry.reason
        if changed
        {
            entry.updated := FormatTime(A_Now, "yyyy-MM-dd HH:mm:ss")
            WatchSavePendingVolumes(this.ctx.pendingVolumes)
            WatchLog("分卷还没到齐，已暂存等待后续分卷: " seed " / " entry.reason)
        }
        return entry
    }

    static PendingSeedPath(entry)
    {
        if !entry
            return ""
        if entry.seed && FileExist(entry.seed)
            return WatchPendingPath(entry.seed)
        for p in entry.members
            if p && FileExist(p)
                return WatchPendingPath(p)
        if entry.first && FileExist(entry.first)
            return WatchPendingPath(entry.first)
        return ""
    }

    static PendingReportSignature(report)
    {
        text := (report.HasProp("kind") ? report.kind : "") "|" (report.complete ? "1" : "0")
        arr := []
        for p in WatchReportMemberPaths(report)
        {
            try arr.Push(StrLower(p) "|" FileGetSize(p) "|" FileGetTime(p, "M"))
            catch
                arr.Push(StrLower(p))
        }
        ; 路径顺序不影响签名
        loop arr.Length - 1
        {
            i := A_Index
            while i >= 1 && StrCompare(arr[i], arr[i + 1]) > 0
            {
                tmp := arr[i], arr[i] := arr[i + 1], arr[i + 1] := tmp
                i--
            }
        }
        for line in arr
            text .= "|" line
        if report.HasProp("missing")
            for name in report.missing
                text .= "|m:" name
        crc := DllCall("ntdll\RtlComputeCrc32", "UInt", 0, "Str", text, "UInt", StrLen(text) * 2, "UInt")
        return Format("{:08X}", crc & 0xFFFFFFFF)
    }

    static RefreshPendingVolume(entry)
    {
        seed := this.PendingSeedPath(entry)
        if !seed
            return { complete: false, ready: false, changed: false, report: 0 }
        report := ArchiveDetect.InspectSplit(seed)
        if !IsObject(report)
            return { complete: false, ready: false, changed: false, report: 0 }
        if !report.isVolume
            return { complete: false, ready: false, changed: false, report: report }
        this.MergePendingReport(entry, report, seed)
        sig := this.PendingReportSignature(report)
        now := A_TickCount
        changed := false
        if !report.complete
        {
            if entry.wasComplete || entry.sig != sig
            {
                entry.wasComplete := false
                entry.sig := sig
                entry.sigTime := now
                changed := true
            }
            return { complete: false, ready: false, changed: changed, report: report }
        }
        if !entry.wasComplete || entry.sig != sig
        {
            entry.wasComplete := true
            entry.sig := sig
            entry.sigTime := now
            changed := true
            return { complete: true, ready: false, changed: changed, report: report }
        }
        if (now - entry.sigTime) < WatchStable() * 1000
            return { complete: true, ready: false, changed: changed, report: report }
        for p in WatchReportMemberPaths(report)
            if FileExist(p) && this.FileLocked(p)
            {
                entry.sigTime := now
                return { complete: true, ready: false, changed: changed, report: report }
            }
        return { complete: true, ready: true, changed: changed, report: report }
    }

    static ResumePendingVolume(entry, report)
    {
        if this.ctx.extracting || this.ctx.volumeResuming
            return
        first := report.HasProp("first") ? WatchPendingPath(report.first) : ""
        if !first || !FileExist(first)
            return
        firstVol := ArchiveDetect.Volumes(first)
        item := { path: first, sig: firstVol.signature, vol: firstVol, resumed: true, pendingId: entry.id }
        WatchLog("分卷已齐全，从第一卷继续自动解压: " first)
        this.ctx.volumeResuming := true
        try this.Process(item)
        finally this.ctx.volumeResuming := false
        if this.PendingEntryExists(entry)
        {
            this.RemovePendingEntry(entry)
            WatchSavePendingVolumes(this.ctx.pendingVolumes)
            WatchLog("分卷齐全但继续解压未完成，已移除等待项: " entry.id)
        }
    }

    static CheckPendingVolumes()
    {
        if !this.ctx || !this.ctx.pendingVolumes || this.ctx.extracting || this.ctx.checkingVolumes
            return 0
        if !this.ctx.pendingVolumes.entries.Length
            return 0
        this.ctx.checkingVolumes := true
        processed := 0
        changed := false
        try
        {
            dirsInfo := []
            for d in WatchDirs()
                dirsInfo.Push({ root: WatchPathKey(d), exists: DirExist(d) })
            snapshot := this.ctx.pendingVolumes.entries.Clone()
            for entry in snapshot
            {
                if !this.PendingEntryExists(entry)
                    continue
                seed := this.PendingSeedPath(entry)
                if !seed && (!entry.first || !FileExist(entry.first))
                {
                    if entry.dir && WatchPathUnavailable(entry.dir, dirsInfo)
                        continue
                    this.RemovePendingEntry(entry)
                    WatchLog("清理失效的分卷等待项: " entry.id)
                    changed := true
                    continue
                }
                refresh := this.RefreshPendingVolume(entry)
                if refresh.changed
                    changed := true
                if !refresh.complete || !refresh.ready || !IsObject(refresh.report)
                    continue
                report := refresh.report
                fp := WatchVolumeGroupFingerprint(report)
                if fp && WatchPendingDoneHas(this.ctx.pendingVolumes, fp)
                {
                    this.MarkVolumeMembersDone(report, "", "")
                    this.RemovePendingEntry(entry)
                    WatchLog("分卷组已处理过，跳过重复解压: " entry.id)
                    changed := true
                    continue
                }
                first := report.HasProp("first") ? WatchPendingPath(report.first) : ""
                if !first || !FileExist(first)
                    continue
                this.ResumePendingVolume(entry, report)
                processed++
                changed := true
            }
            if changed
                WatchSavePendingVolumes(this.ctx.pendingVolumes)
        }
        finally
        {
            this.ctx.checkingVolumes := false
        }
        return processed
    }

    static PendingMatchesCompletedEntry(entry, report, members, first)
    {
        if !entry || !report
            return false
        if entry.first && first && WatchPathKey(entry.first) = WatchPathKey(first)
            return true
        for em in entry.members
            for m in members
                if WatchPathKey(em) = WatchPathKey(m)
                    return true
        if entry.dir && report.HasProp("dir") && report.dir && WatchPathKey(entry.dir) = WatchPathKey(report.dir)
        {
            fmt := report.HasProp("kind") ? report.kind : ""
            if StrLower(entry.format) = StrLower(fmt)
            {
                if entry.baseName && report.HasProp("baseName") && report.baseName && StrLower(entry.baseName) = StrLower(report.baseName)
                    return true
                if fmt = "rar5" || fmt = "rar4"
                    return true
            }
        }
        return false
    }

    static MarkVolumeMembersDone(report, output, itemPath)
    {
        if !this.ctx || !this.ctx.state
            return
        members := WatchReportMemberPaths(report)
        now := FormatTime(A_Now, "yyyy-MM-dd HH:mm:ss")
        for p in members
        {
            if !p
                continue
            sig := ArchiveDetect.Volumes(p).signature
            this.ctx.state.items[WatchPathKey(p)] := { path: p, sig: sig, status: "done",
                time: now, output: output ? output : p }
        }
        if output
            this.AddOutputRoot(output)
    }

    static DeleteVolumeFiles(paths, label, protect := "")
    {
        protectKey := protect ? WatchPathKey(protect) : ""
        for p in paths
        {
            if !p || !FileExist(p) || DirExist(p)
                continue
            if protectKey && WatchPathKey(p) = protectKey
                continue
            if !TestPermanentDeleteMode()
            {
                try FileRecycle(p)
                catch
                {
                }
            }
            if FileExist(p)
                try FileDelete(p)
            if FileExist(p)
                WatchLog("删除" label "失败: " p)
            else
            {
                ShellNotifyDeleted(p)
                WatchLog("已删除" label ": " p)
            }
        }
    }

    static ResolveCompletedVolumeSet(info, report, item, result)
    {
        if !this.ctx || !this.ctx.pendingVolumes
            return
        members := WatchReportMemberPaths(report)
        first := report.HasProp("first") ? WatchPendingPath(report.first) : ""
        nested := info.HasProp("nested") ? info.nested : false
        output := result.outputs.Length ? result.outputs[1] : ""
        matched := []
        for entry in this.ctx.pendingVolumes.entries.Clone()
        {
            if this.PendingMatchesCompletedEntry(entry, report, members, first)
            {
                matched.Push(entry)
                if entry.sources.Length
                    nested := true
            }
        }
        sources := [], seenSrc := Map()
        for entry in matched
        {
            for src in entry.sources
                WatchPathListAdd(sources, seenSrc, src)
            this.RemovePendingEntry(entry)
        }
        this.MarkVolumeMembersDone(report, output, item.path)
        fp := WatchVolumeGroupFingerprint(report)
        if fp
            WatchPendingMarkDone(this.ctx.pendingVolumes, fp)
        ; 嵌套解出的分卷属于中间产物总是回收；直接下载的分卷按删除源文件设置处理。
        shouldDelete := nested || (ini.delSource ? true : false)
        if shouldDelete
            this.DeleteVolumeFiles(members, "分卷", output)
        modeName := WatchModeName()
        nowText := FormatTime(A_Now, "yyyy-MM-dd HH:mm:ss")
        for src in sources
        {
            if first && WatchPathKey(src) = WatchPathKey(first)
                continue
            if !FileExist(src)
                continue
            stateItem := this.ctx.state.items.Get(WatchPathKey(src), 0)
            sig := stateItem ? stateItem.sig : ArchiveDetect.Volumes(src).signature
            this.ctx.state.items[WatchPathKey(src)] := { path: src, sig: sig, status: "done",
                time: nowText, output: output }
            if FileExist(src)
            {
                this.Record({ path: src, sig: sig }, "已解压", "分卷齐全后自动继续解压", output, modeName)
                if ini.delSource
                    this.DeleteVolumeFiles([src], "中间压缩包", output)
            }
        }
        WatchSaveState(this.ctx.state)
        WatchSavePendingVolumes(this.ctx.pendingVolumes)
        if matched.Length || shouldDelete
            WatchLog("分卷已齐全并完成解压清理: " (first ? first : item.path))
    }

    static HandleExtractionVolumes(item, result, outcome)
    {
        if !result || !this.ctx || !this.ctx.pendingVolumes
            return
        if result.HasProp("pendingVolumes")
        {
            for info in result.pendingVolumes
            {
                if !IsObject(info)
                    continue
                rep := info.HasProp("report") ? info.report : info
                seed := info.HasProp("path") ? info.path : (rep.HasProp("first") ? rep.first : item.path)
                this.RecordPendingVolume(rep, seed, item.path, item.sig)
            }
        }
        if !result.ok || !result.HasProp("completedVolumes")
            return
        seen := Map()
        for info in result.completedVolumes
        {
            if !IsObject(info)
                continue
            rep := info.HasProp("report") ? info.report : info
            fp := WatchVolumeGroupFingerprint(rep)
            if fp && seen.Has(fp)
                continue
            if fp
                seen[fp] := true
            this.ResolveCompletedVolumeSet(info, rep, item, result)
        }
    }

    static Candidate(path)
    {
        path := WatchNormalizePath(path)
        if WatchIsInProgressPath(path)
            return 0
        SplitPath(path, &name, , &ext)
        ext := StrLower(ext)
        if this.TempFile(name, ext)
            return 0
        if this.UnderOutput(path)
            return 0
        knownName := this.ArchiveName(name, ext)
        ; 内容识别开关与右键「智能解压」一致：关闭 embeddedAuto 时仍兼容已知压缩后缀。
        if !knownName
        {
            if !this.ContentRecognitionEnabled()
                return 0
            if this.ContentExcludedExt(ext)
            {
                ; 普通 .exe 仍排除；只有 PE + 尾部归档的自解压可执行文件走内容识别。
                if !this.SfxWatchExt(ext) || !ArchiveDetect.SfxCandidate(path)
                    return 0
            }
        }
        vol := ArchiveDetect.Volumes(path)
        if !vol.isFirst || WatchPathKey(vol.first) != WatchPathKey(path)
            return 0
        if !vol.complete
            return 0

        key := WatchPathKey(path)
        sig := vol.signature
        item := this.ctx.state.items.Get(key, 0)
        if item
        {
            if item.sig = sig
            {
                ; 用户从「只提示」改为「自动解压」后，之前点过「稍后」的项应继续处理
                if item.status != "prompted" || !ini.watchAuto
                    return 0
                this.ctx.state.items.Delete(key)
            }
            else
                this.ctx.state.items.Delete(key)
        }

        if knownName
        {
            if !this.ctx.zip.IsArchiveFile(path)
                return 0
        }
        else
        {
            ; 非扩展名白名单文件按内容识别（与右键「智能解压」同一套判定）：
            ; 先做只读头部/尾部且带结构确认的快判；疑似内嵌包等稳定后再按需扫描一次并缓存。
            contentState := this.ContentState(path, sig)
            if contentState = "no"
                return 0
            if contentState = "pending"
            {
                entry := this.ctx.seen.Get(key, 0)
                now := A_TickCount
                if !entry || entry.sig != sig
                {
                    this.ctx.seen[key] := { sig: sig, since: now }
                    return 0
                }
                if (now - entry.since) < WatchStable() * 1000
                    return 0
                if this.FileLocked(path)
                    return 0
                if !this.ProbeContentArchive(path, sig)
                {
                    this.ctx.seen.Delete(key)
                    return 0
                }
                if this.SkipIncompleteVolumeCandidate(path, vol, sig)
                    return 0
                return { path: path, vol: vol, sig: sig }
            }
        }

        entry := this.ctx.seen.Get(key, 0)
        now := A_TickCount
        if !entry || entry.sig != sig
        {
            this.ctx.seen[key] := { sig: sig, since: now }
            return 0
        }
        if (now - entry.since) < WatchStable() * 1000
            return 0
        if this.FileLocked(path)
            return 0
        if this.SkipIncompleteVolumeCandidate(path, vol, sig)
            return 0
        return { path: path, vol: vol, sig: sig }
    }

    ; 文件名看起来是单卷时，再按压缩包内置头信息判断它是否其实是分卷成员：
    ; - 分卷不齐全：暂存等待并跳过，不再当作损坏包/单独硬解；
    ; - 分卷齐全但不是第一卷：统一由第一卷触发解压，避免每个分卷各解一份。
    static SkipIncompleteVolumeCandidate(path, vol, sig)
    {
        if !IsObject(vol) || vol.kind != "single"
            return false
        report := this.ContentVolumeReport(path, sig)
        if !IsObject(report) || !report.isVolume
            return false
        if !report.complete
        {
            this.RecordPendingVolume(report, path, "", "")
            return true
        }
        if !report.first || !FileExist(report.first)
            return true
        return WatchPathKey(report.first) != WatchPathKey(path)
    }

    static ContentVolumeReport(path, sig)
    {
        if !this.ctx.volumeMeta
            this.ctx.volumeMeta := Map()
        key := WatchPathKey(path)
        entry := this.ctx.volumeMeta.Get(key, 0)
        if entry && entry.sig = sig
            return entry.report
        report := ArchiveDetect.InspectSplit(path)
        this.ctx.volumeMeta[key] := { sig: sig, report: report }
        return report
    }

    ; 与右键「智能解压」一致：老配置缺 embeddedAuto 字段时按开启处理。
    static ContentRecognitionEnabled()
    {
        value := ini.embeddedAuto
        return value = "" ? true : (Integer(value) != 0)
    }

    ; 内容识别的排除后缀：已知压缩包扩展名仍走上方的 ArchiveName 白名单路径（照旧处理），
    ; 这里只限制“改扩展名/未知扩展名按内容识别”的场景，避免把数据/安装器/系统容器和
    ; Office/OpenDocument/EPUB 等文档容器当成压缩包自动解开。
    static ContentExcludedExt(ext)
    {
        static names := Map("docx", 1, "docm", 1, "dotx", 1, "dotm", 1,
            "xlsx", 1, "xlsm", 1, "xltx", 1, "xltm", 1,
            "pptx", 1, "pptm", 1, "potx", 1, "potm", 1, "ppsx", 1, "ppsm", 1,
            "odt", 1, "ods", 1, "odp", 1, "ott", 1, "ots", 1, "otp", 1,
            "epub", 1, "xps", 1, "oxps", 1,
            "dat", 1, "bin", 1, "msi", 1, "msp", 1, "mst", 1, "msu", 1,
            "exe", 1, "com", 1, "scr", 1, "dll", 1, "sys", 1, "drv", 1,
            "ocx", 1, "cpl", 1, "mui", 1, "img", 1, "iso", 1,
            "vhd", 1, "vhdx", 1, "vmdk", 1, "vdi", 1, "esd", 1, "swm", 1,
            "db", 1, "sqlite", 1, "sqlite3", 1, "db3", 1, "mdb", 1, "accdb", 1,
            "resource", 1, "resources", 1, "assets", 1, "cache", 1, "pdb", 1)
        return ext != "" && names.Has(StrLower(ext))
    }

    ; 被 ContentExcludedExt 排除、但允许按“自解压归档”内容识别的可执行后缀。
    static SfxWatchExt(ext)
    {
        ext := StrLower(ext)
        return ext = "exe" || ext = "com" || ext = "scr"
    }

    ; 内容识别快判（不整文件扫描）：yes=确认是压缩包，no=确认不是，pending=可能是内嵌包，
    ; 需等文件稳定后调用 ProbeContentArchive() 复用 EmbeddedArchive.Probe 按需探测。
    ; 结果按路径+指纹缓存在 this.ctx.content，文件没变化时下一轮不会重复读取。
    static ContentState(path, sig)
    {
        key := WatchPathKey(path)
        cache := this.ctx.content
        entry := cache.Get(key, 0)
        if entry && entry.sig = sig
            return entry.state
        state := "pending"
        if EmbeddedArchive.NativeAtZero(path)
            state := "yes"
        else if (EmbeddedArchive.NativeMagic(path) != "")
            state := "pending"
        else if ArchiveDetect.SfxCandidate(path)
            state := "pending"
        else if this.ctx.zip.IsArchiveFile(path)
            state := "yes"
        cache[key] := { sig: sig, state: state }
        return state
    }

    static ProbeContentArchive(path, sig)
    {
        key := WatchPathKey(path)
        cache := this.ctx.content
        archive := false
        if ArchiveDetect.IsPeFile(path)
        {
            ; PE 可执行文件只按自解压归档识别，避免普通程序/安装器里夹带的数据被误触发。
            archive := IsObject(ArchiveDetect.SfxInfo(path))
        }
        else
        {
            probe := EmbeddedArchive.Probe(path)
            archive := IsObject(probe) && probe.found
        }
        cache[key] := { sig: sig, state: archive ? "yes" : "no" }
        return archive
    }

    static ArchiveName(name, ext)
    {
        cache := this.Config()
        if cache.ext.Has(ext)
            return true
        for pattern in cache.extExp
            if ext ~= "i)" pattern
                return true
        return name ~= "i)\.(?:part\d+\.rar|[r-z]\d\d|0\d{2,})$"
    }

    static Config()
    {
        stamp := ""
        try stamp := FileGetSize(ini.path) "|" FileGetTime(ini.path, "M")
        if this.cache && this.cache.stamp = stamp
            return this.cache
        extSet := Map(), extExp := []
        loop
        {
            value := ini.Read(A_Index, , "ext")
            if value = ""
                break
            extSet[StrLower(value)] := true
        }
        loop
        {
            value := ini.Read(A_Index, , "extExp")
            if value = ""
                break
            extExp.Push(value)
        }
        ; extForOpen 里的 ISO/APK 等也可以交给 7-Zip 解压，监视时一并识别
        loop
        {
            value := ini.Read(A_Index, , "extForOpen")
            if value = ""
                break
            extSet[StrLower(value)] := true
        }
        ; 7-Zip ZS 等分支的格式、以及旧配置没列出的 tgz/jar 等历史格式，
        ; 即使 ini 没列也要识别（与 IsArchiveExt 的内置列表一致）。
        for k in BuiltinArchiveExtensions()
            extSet[k] := true
        this.cache := { stamp: stamp, ext: extSet, extExp: extExp }
        return this.cache
    }

    static TempFile(name, ext)
    {
        static names := Map("crdownload", 1, "part", 1, "partial", 1, "download", 1, "downloading", 1,
            "tmp", 1, "temp", 1, "!qb", 1, "aria2", 1, "bc!", 1, "td", 1, "xltd", 1,
            "opdownload", 1, "filepart", 1, "sav", 1)
        if names.Has(ext)
            return true
        return name ~= "i)\.(?:crdownload|partial|download|opdownload)$"
    }

    static UnderOutput(path)
    {
        low := WatchPathKey(path)
        for key, output in this.ctx.state.outputs
            if low = key || WatchPathIsUnder(low, key)
                return true
        return false
    }

    static FileLocked(path)
    {
        try file := FileOpen(path, "r")
        catch
            return true
        try file.Close()
        return false
    }

    static ArchiveInfo(path)
    {
        out := this.ctx.zip.RunCmd('"' this.ctx.zip.7z '" l -slt -p "' path '"', "CP0", (num, line) => line Chr(10))
        code := this.ctx.zip.cmdExitCode
        info := { ok: false, code: code, encrypted: false, incomplete: false, invalid: false, missing: [] }
        for line in StrSplit(out, Chr(10), Chr(13))
        {
            if InStr(line, "Encrypted = +") || InStr(line, "Can not open encrypted archive") || InStr(line, "Wrong password")
                info.encrypted := true
            if InStr(line, "Unexpected end of archive")
                info.incomplete := true
            if RegExMatch(line, "Missing volume\s*:\s*(.+?)\s*$", &m)
            {
                info.incomplete := true
                name := Trim(m[1])
                if name && !ArchiveDetect.HasName(info.missing, name)
                    info.missing.Push(name)
            }
            if InStr(line, "Can not open the file as archive") || InStr(line, "Cannot open the file as archive") || InStr(line, "Can't open as archive")
                info.invalid := true
        }
        info.ok := (code = 0) && !info.encrypted && !info.incomplete && !info.invalid
        return info
    }

    static Process(item)
    {
        if this.ctx.extracting
            return
        if !item || !item.path || !FileExist(item.path) || DirExist(item.path)
            return
        ; 主动智能解压持有全局解压锁时，下载监视不排队等待：直接取消自动解压并记为跳过，
        ; 源文件保持原样，之后由用户自己决定是否手动解压/重试。
        lock := TryAcquireExtractionLock()
        if !lock
        {
            this.SkipForExtractionBusy(item)
            return
        }
        try this.ProcessWithLock(item)
        finally ReleaseExtractionLock(lock)
    }

    static SkipForExtractionBusy(item)
    {
        reason := LocTr("已有解压任务正在运行，已取消自动解压并跳过")
        WatchFlowSet("watch-dispatch", "跳过")
        WatchFlowMetaSet("跳过自动解压: " WatchNotifySummary(item.path, 60))
        WatchLog("检测到已有解压任务正在运行，跳过自动解压: " item.path)
        this.Mark(item, "failed")
        this.Record(item, "跳过", reason, "", WatchModeName(), "")
        WatchFlowSet("watch-record", "完成")
        WatchFlowSet("watch-notify-chain", "已跳过")
        WatchFlowSet("watch-dispatch", "完成")
        WatchFlowMetaSet("等待下一次扫描")
    }

    static ProcessWithLock(item)
    {
        if this.ctx.extracting
            return
        if !item || !item.path || !FileExist(item.path) || DirExist(item.path)
            return
        WatchFlowSet("watch-dispatch", "执行中")
        WatchFlowMetaSet("正在解压: " WatchNotifySummary(item.path, 60))
        silent := WatchSilent()
        modeName := WatchModeName()
        info := { encrypted: false, incomplete: false }
        result := { ok: false, reason: "", outputs: [], deleteFailures: [], pendingVolumes: [], completedVolumes: [] }
        progress := 0
        outcome := ""
        failureReason := ""
        started := false
        ; 从列目录/预检到解压等待全程视为阻塞期：目录事件持续入队，结束后统一清理标记并全量对账。
        this.ctx.extracting := true
        try
        {
            info := this.ArchiveInfo(item.path)
            if info.incomplete
            {
                this.RecordPendingFromIncompleteItem(item)
                outcome := "incomplete"
            }
            else
            {
                ; 解压占用期间把源文件改名为“原名.解压中”，让用户一眼看到正在解压；
                ; 状态/标记仍以原路径管理，自己改名产生的事件由 ignoreNotifyKeys 屏蔽。
                progress := this.BeginInProgress(item)
                if progress
                {
                    this.ctx.ignoreNotifyKeys[WatchPathKey(progress.original)] := true
                    this.ctx.ignoreNotifyKeys[WatchPathKey(progress.marked)] := true
                    ; 立刻排空“改名为 .解压中”自己产生的事件并重新发起目录变更读取，
                    ; 保证进入解压阶段时目录通知始终处于监听状态，不丢期间的外部挪动事件。
                    this.DrainNotifyNow()
                }
                WatchLog("开始自动解压: " item.path)
                WatchLog("解压方式: " WatchModeStatusText())
                this.NotifyExtractStart(item)
                started := true
                result := this.Extract(progress ? progress.marked : item.path, item.path, item)

                if result.ok && !result.deleteFailures.Length
                    outcome := "done"
                else if result.ok
                {
                    ; 解压本身完成但删除源文件失败：不能假装完成，状态标记为 failed 并保留产物标记，
                    ; 记录失败原因与完整源路径，避免源文件残留却显示已解压。
                    outcome := "deleteFailed"
                    details := []
                    for failure in result.deleteFailures
                        details.Push(failure.file " / " failure.reason)
                    failureReason := "解压完成但删除源文件失败：" JoinWatchDirs(details, "；")
                }
                else if this.SplitVolumesIncompleteReason(result.reason)
                {
                    ; 嵌套解压出来的最终产物是缺卷的分卷之一：外层已正常解开，按跳过记录并保留
                    ; 源文件与分卷，不记为结构损坏，也不进入等待/无效重试。
                    outcome := "splitIncomplete"
                    failureReason := result.reason
                }
                else if this.IncompleteReason(result.reason)
                {
                    outcome := "waitIncomplete"
                    failureReason := result.reason
                }
                else
                {
                    ; 与右键「智能解压」一致：展示流程模式已按正常界面提示/等待手动输入，
                    ; 静默模式无法弹窗时如实记录失败原因；不再笼统记为「跳过」。
                    outcome := "failed"
                    failureReason := result.reason
                    if silent && info.encrypted && this.PasswordFailure(failureReason)
                        failureReason .= "（静默后台模式不弹出手动输入；可补充密码库/密码表，或关闭「静默解压」后重试）"
                }
            }
        }
        finally
        {
            ; 先恢复占用后缀（成功未删源/失败/删除失败都恢复原名），再排空这次改名/删除
            ; 自己产生的目录事件并统一应用，最后才解除忽略，避免把自己的改名当成外部移出。
            if progress
                this.RestoreInProgressSource(progress)
            this.DrainNotifyNow()
            this.ctx.extracting := false
            this.FlushNotifyEvents()
            ; 外层的 .解压中 与嵌套当前层改名/恢复/删除事件都已排空，统一清掉本轮忽略键。
            this.ctx.ignoreNotifyKeys := Map()
            WatchProgressEnd()
        }
        ; 等占用后缀恢复、目录事件处理完并解除忽略后再写入最终状态和记录，
        ; 这样用户/测试看到完成或失败标记后立即挪动源文件，事件不会被误忽略。
        ; 分卷等待/完成清理在写最终状态前完成，避免看到 done 时源分卷/中间产物还没删完。
        this.HandleExtractionVolumes(item, result, outcome)
        ; 链路信息（仅 watchShowChain 开启时写入记录和通知摘要）。
        chainLayers := result.HasProp("chain") && result.chain ? result.chain : []
        if !chainLayers.Length
        {
            SplitPath(item.path, &itemName)
            chainLayers := [itemName]
        }
        chainText := ""
        if WatchShowChain()
            chainText := this.ChainRecordText(chainLayers, result.outputs.Length ? result.outputs[1] : "")
        WatchFlowSet("watch-record", "执行中")
        if outcome = "incomplete"
        {
            this.Mark(item, "waiting")
            WatchLog("分卷还没到齐: " item.path)
            this.Record(item, "等待", "分卷还没到齐", "", modeName, chainText)
        }
        else if outcome = "done"
        {
            this.MarkDone(item, result.outputs)
            WatchLog("自动解压完成: " item.path)
            doneReason := info.encrypted ? "加密压缩包已自动匹配密码"
                : (item.HasProp("resumed") && item.resumed ? "分卷齐全后自动继续解压" : "")
            this.Record(item, "已解压", doneReason,
                result.outputs.Length ? result.outputs[1] : "", modeName, chainText)
        }
        else if outcome = "deleteFailed"
        {
            this.MarkDeleteFailed(item, result.outputs)
            WatchLog("自动解压完成但删除源文件失败: " item.path " / " failureReason)
            this.Record(item, "失败", failureReason, result.outputs.Length ? result.outputs[1] : "", modeName, chainText)
        }
        else if outcome = "waitIncomplete"
        {
            this.Mark(item, "waiting")
            WatchLog("解压时发现分卷未到齐，等待后重试: " item.path " / " failureReason)
            this.Record(item, "等待", failureReason, "", modeName, chainText)
        }
        else if outcome = "splitIncomplete"
        {
            ; 保留 failed 标记便于用户补齐分卷后“重试未完成项”，记录结果写“跳过”和明确原因。
            this.Mark(item, "failed")
            WatchLog("分卷不齐全，停止解压: " item.path " / " failureReason)
            this.Record(item, "跳过", failureReason, result.outputs.Length ? result.outputs[1] : "", modeName, chainText)
        }
        else if outcome = "failed"
        {
            this.Mark(item, "failed")
            WatchLog("自动解压失败: " item.path " / " failureReason)
            this.Record(item, "失败", failureReason, "", modeName, chainText)
        }
        WatchFlowSet("watch-record", "完成")
        if started
        {
            WatchFlowSet("watch-notify-chain", "执行中")
            extractNotified := result.HasProp("extractNotified") && result.extractNotified
            copyNotified := result.HasProp("copyNotified") && result.copyNotified
            if !extractNotified
                this.NotifyExtractDone(item, outcome, failureReason, chainLayers)
            if !copyNotified && result.HasProp("copy") && IsObject(result.copy) && result.copy.attempted
                this.NotifyCopyDone(item, result.copy, chainLayers)
            WatchFlowSet("watch-notify-chain", "完成")
        }
        else
            WatchFlowSet("watch-notify-chain", "已跳过")
        WatchFlowSet("watch-dispatch", "完成")
        WatchFlowMetaSet("等待下一次扫描")
        ; 失败/缺卷等未成功任务留下的外层/内层产物（如加密的内层压缩包）也要登记为产物根，
        ; 避免下一次扫描把同一个子文件当成新的下载再单独开任务/记录。
        if outcome != "done" && result.HasProp("outputs") && IsObject(result.outputs) && result.outputs.Length
        {
            added := false
            for out in result.outputs
                if this.AddOutputRoot(out)
                    added := true
            if added
                WatchSaveState(this.ctx.state)
        }
    }

    ; 同一文件/同一指纹的一次自动解压任务最多只弹一次开始和一次完成 toast，
    ; 防止目录事件重复触发或状态竞态导致刷屏；文件移出/替换/恢复后清除记录。
    static NotifyOnce(item, phase)
    {
        if !this.ctx || !this.ctx.notified
            return true
        key := WatchPathKey(item.path)
        sig := item.sig
        entry := this.ctx.notified.Get(key, 0)
        if !entry || entry.sig != sig
        {
            entry := { sig: sig, started: false, done: false, copy: false }
            this.ctx.notified[key] := entry
        }
        if phase = "started"
        {
            if entry.started
                return false
            entry.started := true
        }
        else if phase = "copy"
        {
            if entry.copy
                return false
            entry.copy := true
        }
        else
        {
            if entry.done
                return false
            entry.done := true
        }
        return true
    }

    static NotifyExtractStart(item)
    {
        if !WatchNotifyEnabled("watchNotifyExtractStart")
            return
        if !this.NotifyOnce(item, "started")
            return
        SplitPath(item.path, &name)
        WatchTrayTip((LocIsEnglish() ? "Extraction started: " : "开始解压：") WatchNotifySummary(name, 96), LocTr("SmartZip 下载监视"))
    }

    ; 结束通知摘要里的链路行：只在开关开启且确实是嵌套链路（>1 层）时附带，绝不逐层弹通知。
    static NotifyChainLine(chainLayers)
    {
        if !WatchShowChain() || !chainLayers || !IsObject(chainLayers) || chainLayers.Length <= 1
            return ""
        return (LocIsEnglish() ? "Chain: " : "链路：") WatchNotifySummary(WatchChainArrowText(chainLayers), 120)
    }

    static NotifyExtractDone(item, outcome, failureReason, chainLayers := 0)
    {
        if !WatchNotifyEnabled("watchNotifyExtractDone")
            return
        if !this.NotifyOnce(item, "done")
            return
        SplitPath(item.path, &name)
        chainLine := this.NotifyChainLine(chainLayers)
        if LocIsEnglish()
        {
            if outcome = "done"
                summary := "Result: Success"
            else if outcome = "failed" || outcome = "deleteFailed"
                summary := "Result: Failed (" WatchNotifySummary(LocTr(failureReason ? failureReason : "未知原因")) ")"
            else
                summary := "Result: Incomplete (" WatchNotifySummary(LocTr(failureReason ? failureReason : "原因未知")) ")"
            body := "Extraction completed: " WatchNotifySummary(name, 96) Chr(10) summary
            if chainLine != ""
                body .= Chr(10) chainLine
            WatchTrayTip(body, LocTr("SmartZip 下载监视"))
            return
        }
        if outcome = "done"
            summary := "结果：成功"
        else if outcome = "failed" || outcome = "deleteFailed"
            summary := "结果：失败（" WatchNotifySummary(failureReason ? failureReason : "未知原因") "）"
        else
            summary := "结果：未完成（" WatchNotifySummary(failureReason ? failureReason : "原因未知") "）"
        body := "解压完成：" WatchNotifySummary(name, 96) Chr(10) summary
        if chainLine != ""
            body .= Chr(10) chainLine
        WatchTrayTip(body, "SmartZip 下载监视")
    }

    ; 下载监视分阶段通知：复制前触发「解压完成」（只反映解压阶段，不包含接下来的复制结果）。
    static NotifyWatchExtractStage(item, zip)
    {
        otherReason := ""
        otherFailureCount := 0
        for failure in zip.failures
        {
            isDeleteFailure := InStr(failure.reason, "删除源文件失败") ? true : false
            if !isDeleteFailure
                otherFailureCount++
            if !isDeleteFailure && !otherReason
                otherReason := failure.reason
        }
        reason := otherReason
        if !reason && zip.skips.Length
            reason := zip.skips[1].reason
        if !reason && zip.wasCancelled
            reason := "已取消解压或密码输入"
        if !reason && !zip.successCount
            reason := zip.failReason ? zip.failReason : "没有生成解压结果"
        outcome := "failed"
        if (zip.successCount > 0) && otherFailureCount = 0 && !zip.skips.Length && !zip.wasCancelled
            outcome := "done"
        else if this.SplitVolumesIncompleteReason(reason)
            outcome := "splitIncomplete"
        else if this.IncompleteReason(reason)
            outcome := "waitIncomplete"
        chain := zip.HasProp("watchChainLayers") ? zip.watchChainLayers : 0
        this.NotifyExtractDone(item, outcome, reason, chain)
    }

    ; 下载监视分阶段通知：复制结束后单独触发「复制完成」（成功/失败/取消/跳过如实写入结果行）。
    static NotifyWatchCopyStage(item, zip, failureStart)
    {
        state := ""
        if zip.copyWasCancelled
            state := "cancelled"
        else if zip.copyFailed
            state := "failed"
        else if zip.copySucceeded
            state := "done"
        else if zip.copyWasSkipped || zip.mojibakeSkippedCopy
            state := "skipped"
        if !state
            return
        reason := ""
        if failureStart >= 0
            for i, failure in zip.failures
                if (i > failureStart) && !reason
                    reason := failure.reason
        if state = "skipped" && !reason
            reason := zip.mojibakeSkippedCopy ? "检测到乱码，已跳过复制" : "结果仍是压缩包"
        chain := zip.HasProp("watchChainLayers") ? zip.watchChainLayers : 0
        this.NotifyCopyDone(item, { attempted: true, state: state, reason: reason, partialSkipped: zip.copyWasSkipped && zip.copySucceeded }, chain)
    }

    static NotifyCopyDone(item, copyInfo, chainLayers := 0)
    {
        if !WatchNotifyEnabled("watchNotifyExtractDone")
            return
        if !this.NotifyOnce(item, "copy")
            return
        SplitPath(item.path, &name)
        state := copyInfo.state
        reason := copyInfo.reason ? copyInfo.reason : ""
        chainLine := this.NotifyChainLine(chainLayers)
        if LocIsEnglish()
        {
            if state = "cancelled"
                summary := "Result: Cancelled"
            else if state = "failed"
                summary := "Result: Failed (" WatchNotifySummary(LocTr(reason ? reason : "未知原因")) ")"
            else if state = "skipped"
                summary := "Result: Skipped (" WatchNotifySummary(LocTr(reason ? reason : "结果仍是压缩包")) ")"
            else if reason != ""
                summary := "Result: Failed (" WatchNotifySummary(LocTr(reason)) ")"
            else if copyInfo.partialSkipped
                summary := "Result: Success (some results are still archives and were not copied)"
            else
                summary := "Result: Success"
            body := "Copy completed: " WatchNotifySummary(name, 96) Chr(10) summary
            if chainLine != ""
                body .= Chr(10) chainLine
            WatchTrayTip(body, LocTr("SmartZip 下载监视"))
            return
        }
        if state = "cancelled"
            summary := "结果：已取消"
        else if state = "failed"
            summary := "结果：失败（" WatchNotifySummary(reason ? reason : "未知原因") "）"
        else if state = "skipped"
            summary := "结果：已跳过（" WatchNotifySummary(reason ? reason : "结果仍是压缩包") "）"
        else if reason != ""
            summary := "结果：失败（" WatchNotifySummary(reason) "）"
        else if copyInfo.partialSkipped
            summary := "结果：成功（部分结果仍是压缩包，未复制）"
        else
            summary := "结果：成功"
        body := "复制完成：" WatchNotifySummary(name, 96) Chr(10) summary
        if chainLine != ""
            body .= Chr(10) chainLine
        WatchTrayTip(body, "SmartZip 下载监视")
    }

    ; 开始解压前把单个源文件临时改名为“原名.解压中”。分卷源文件不改名（改名会破坏
    ; 7-Zip 的分卷序号识别）；改名失败时保持原名继续解压，不影响正常流程。
    static BeginInProgress(item)
    {
        if !WatchInProgressMark()
            return 0
        if !item || !item.path
            return 0
        src := WatchNormalizePath(item.path)
        if !FileExist(src) || DirExist(src)
            return 0
        if item.HasProp("vol") && item.vol && item.vol.kind != "single"
            return 0
        marked := src WatchInProgressSuffix()
        if FileExist(marked) || DirExist(marked)
        {
            WatchLog("跳过 .解压中 改名（目标已存在）: " marked)
            return 0
        }
        try FileMove(src, marked, 0)
        catch as err
        {
            WatchLog("源文件改名 .解压中 失败: " src " / " err.Message)
            return 0
        }
        if FileExist(marked) && !FileExist(src)
        {
            ShellNotifyRenamed(src, marked)
            return { original: src, marked: marked }
        }
        return 0
    }

    ; 去掉临时占用后缀：正常恢复原名；若原名已被新文件占用，则另存为保留扩展名的唯一名称，
    ; 不覆盖用户文件，也不留下 .解压中 残留。
    static RestoreInProgressSource(progress)
    {
        if !progress || !progress.marked
            return
        marked := progress.marked
        if !FileExist(marked) || DirExist(marked)
            return
        original := progress.original
        target := original
        if FileExist(target) || DirExist(target)
        {
            target := WatchUniqueRecoverPath(original)
            WatchLog("恢复源文件名时原名已存在，已另存为: " marked " -> " target)
        }
        try FileMove(marked, target, 0)
        catch as err
        {
            WatchLog("恢复源文件名失败: " marked " -> " target " / " err.Message)
            return
        }
        if FileExist(target)
        {
            WatchLog("恢复源文件名: " marked " -> " target)
            ShellNotifyRenamed(marked, target)
        }
    }

    ; 启动/扫描时发现上次异常中断遗留的 .解压中 文件：不当作新包，也不让它永久卡住；
    ; 恢复为原名（或唯一名称）并清掉旧标记/缓存，下一轮扫描按正常流程重新处理。
    static RecoverInProgressFile(markedPath)
    {
        if !this.ctx || !markedPath
            return false
        marked := WatchNormalizePath(markedPath)
        if !FileExist(marked) || DirExist(marked)
            return false
        original := WatchStripInProgressSuffix(marked)
        if !original || original = marked
            return false
        target := original
        if FileExist(target) || DirExist(target)
        {
            target := WatchUniqueRecoverPath(original)
            WatchLog("发现遗留 .解压中 文件且原名已存在，已另存为: " marked " -> " target)
        }
        try FileMove(marked, target, 0)
        catch as err
        {
            WatchLog("恢复遗留 .解压中 文件失败: " marked " / " err.Message)
            return false
        }
        if !FileExist(target)
        {
            WatchLog("恢复遗留 .解压中 文件未生效: " marked)
            return false
        }
        WatchLog("恢复遗留 .解压中 文件: " marked " -> " target)
        ShellNotifyRenamed(marked, target)
        changed := false
        for p in [marked, target]
            if this.ForgetPathState(WatchPathKey(p), true)
                changed := true
        if changed
            WatchSaveState(this.ctx.state)
        return true
    }

    ; 在解除 extracting 之前把已经到达的目录事件读空（此时仍按阻塞期入队），
    ; 这样本次自己改名/恢复/删除源文件产生的事件会在 ignoreNotifyKeys 生效期间被处理，
    ; 不会拖到解压结束后才被当成外部移出而误清标记。
    static DrainNotifyNow()
    {
        if !this.ctx || !this.ctx.change
            return
        notify := this.ctx.change
        if !notify.handles || !notify.handles.Length
            return
        loop 4
        {
            found := false
            for item in notify.handles
            {
                if DllCall("WaitForSingleObject", "Ptr", item.event, "UInt", 0, "UInt") = 0
                {
                    found := true
                    if !this.ReadNotifyChanges(item)
                    {
                        this.NotifyWaitFailed()
                        return
                    }
                }
            }
            if !found
                break
            Sleep(5)
        }
    }

    static PasswordFailure(reason)
    {
        if !reason
            return false
        for text in ["密码库已锁定", "没有可用密码", "密码错误", "压缩包已加密", "需要密码", "加密包无可用密码"]
            if InStr(reason, text)
                return true
        return false
    }

    static IncompleteReason(reason)
    {
        for text in ["压缩包不完整", "缺少后续分卷", "缺少分卷", "Unexpected end of archive", "还没下载完"]
            if InStr(reason, text)
                return true
        return false
    }

    ; 嵌套解压结束后最终产物是缺卷的分卷：外层成功，但后续不再强行解压。
    static SplitVolumesIncompleteReason(reason)
    {
        return reason && InStr(reason, "分卷不齐全，停止解压") > 0
    }

    static Extract(path, originalPath := "", item := 0)
    {
        zip := this.ctx.zip
        silent := WatchSilent()
        zip.setShow := true
        ; 复用右键「智能解压」同一套完整流水线：自动改名避免冲突、密码库/密码表/字典、
        ; 嵌套和分卷、副本/整理规则全部一致。静默模式只通过 --notify=off 关闭界面；
        ; 展示流程模式不传静默参数，保留与右键相同的进度、密码提示和结果通知。
        args := ["x"]
        if silent
            args.Push("--notify=off", "--open-folder=off")
        args.Push(path)
        try zip.Init(args)
        catch as err
            return { ok: false, reason: "无法启动解压：" err.Message, outputs: [], deleteFailures: [], copy: 0, extractNotified: false, copyNotified: false, chain: [], pendingVolumes: [], completedVolumes: [] }
        ; .解压中 只是磁盘占用后缀：输出文件夹名、扩展名识别与冲突编号按原始源路径计算。
        zip.sourceAliasPath := originalPath ? originalPath : ""
        zip.WatchAliasRegister(originalPath ? originalPath : path, path)
        zip.setShow := true
        zip.guiShow := false
        ; 静默模式不能弹密码库解锁窗口；展示流程模式可像右键一样解锁/提示。
        zip.watchVaultPrompt := false
        ; 开启复制时，复制包装器会在解压完成/复制完成两个阶段分别触发通知。
        zip.watchNotifyItem := item
        zip.watchNotifyExtract := false
        zip.watchNotifyCopy := false
        zip.watchCopyFailureStart := 0
        ; 下载监视链路/进度与嵌套当前层 .解压中 标记由 SmartZip 实例在执行期维护。
        zip.WatchPrepare(originalPath ? originalPath : path, path)
        ; 监视进程已持有全局解压锁，Exec 内不再重复获取，避免同进程互斥死锁。
        zip.extractionLockHeld := true
        try
        {
            try zip.Exec()
            catch as err
            {
                zip.WatchCleanup()
                return { ok: false, reason: "解压异常：" err.Message, outputs: [], deleteFailures: [], copy: 0, extractNotified: zip.watchNotifyExtract, copyNotified: zip.watchNotifyCopy, chain: zip.watchChainLayers.Clone(),
                    pendingVolumes: zip.HasProp("watchPendingVolumes") ? zip.watchPendingVolumes.Clone() : [],
                    completedVolumes: zip.HasProp("watchCompletedVolumes") ? zip.watchCompletedVolumes.Clone() : [] }
            }
        }
        finally
        {
            zip.extractionLockHeld := false
        }
        zip.WatchCleanup()
        ; 嵌套续解会删除中间层压缩包，只保留仍然存在的最终产物路径；
        ; 开启「复制成功后删除原解压结果」时产物已按设置删除，但仍记录原产物路径供监视记录显示。
        outputs := []
        notifiedDirs := Map()
        for out in zip.outputs
        {
            normalized := WatchNormalizePath(out)
            if FileExist(normalized)
            {
                outputs.Push(normalized)
                ShellNotifyCreated(normalized, false)
                SplitPath(normalized, , &outDir)
                if outDir
                {
                    dirKey := StrLower(outDir)
                    if !notifiedDirs.Has(dirKey) && DirExist(outDir)
                    {
                        notifiedDirs[dirKey] := true
                        ShellNotifyChange(0x00001000, outDir) ; SHCNE_UPDATEDIR
                    }
                }
            }
            else if zip.HasProp("deletedAfterCopy") && zip.deletedAfterCopy.Has(out)
                outputs.Push(normalized)
        }
        ; 嵌套解出的分卷组会在后续步骤里作为中间产物回收，不能把分卷本身当成最终产物
        ; 写进记录/状态（否则会挡住分卷清理，也会让记录显示错误产物路径）。
        if zip.HasProp("watchCompletedVolumes") && zip.watchCompletedVolumes
        {
            volumeKeys := Map()
            for info in zip.watchCompletedVolumes
            {
                if !IsObject(info)
                    continue
                rep := info.HasProp("report") ? info.report : info
                for vp in WatchReportMemberPaths(rep)
                    volumeKeys[WatchPathKey(vp)] := true
            }
            if volumeKeys.Count
            {
                filteredOutputs := []
                for out in outputs
                    if !volumeKeys.Has(WatchPathKey(out))
                        filteredOutputs.Push(out)
                if filteredOutputs.Length
                    outputs := filteredOutputs
            }
        }
        deleteFailures := zip.HasProp("sourceDeleteFailures") ? zip.sourceDeleteFailures : []
        ; 下载监视分阶段通知的兜底信息（正常复制路径已在复制包装器前后分别触发）。
        copyInfo := { enabled: zip.copyTo ? true : false, attempted: false, state: "", reason: "", partialSkipped: false }
        if zip.copyTo
        {
            if zip.copyWasCancelled
                copyInfo.state := "cancelled"
            else if zip.copyFailed
                copyInfo.state := "failed"
            else if zip.copySucceeded
                copyInfo.state := "done"
            else if zip.copyWasSkipped || zip.mojibakeSkippedCopy
                copyInfo.state := "skipped"
            copyInfo.attempted := copyInfo.state != ""
            copyInfo.partialSkipped := zip.copyWasSkipped && zip.copySucceeded
        }
        otherReason := ""
        otherFailureCount := 0
        for failure in zip.failures
        {
            isDeleteFailure := false
            if InStr(failure.reason, "删除源文件失败")
                isDeleteFailure := true
            if !isDeleteFailure
                otherFailureCount++
            if !isDeleteFailure && !otherReason
                otherReason := failure.reason
        }
        reason := ""
        if otherReason
            reason := otherReason
        else if zip.skips.Length
            reason := zip.skips[1].reason
        else if zip.wasCancelled
            reason := "已取消解压或密码输入"
        else if !zip.successCount
            reason := zip.failReason ? zip.failReason : "没有生成解压结果"
        if copyInfo.state = "failed"
            copyInfo.reason := otherReason ? otherReason : reason
        else if copyInfo.state = "skipped" && !copyInfo.reason
            copyInfo.reason := zip.mojibakeSkippedCopy ? "检测到乱码，已跳过复制" : "结果仍是压缩包"
        ok := (zip.successCount > 0) && otherFailureCount = 0 && !zip.skips.Length && !zip.wasCancelled
        return { ok: ok, reason: reason, outputs: outputs, deleteFailures: deleteFailures, copy: copyInfo,
            extractNotified: zip.watchNotifyExtract, copyNotified: zip.watchNotifyCopy,
            chain: zip.HasProp("watchChainLayers") && zip.watchChainLayers ? zip.watchChainLayers.Clone() : [],
            pendingVolumes: zip.HasProp("watchPendingVolumes") && zip.watchPendingVolumes ? zip.watchPendingVolumes.Clone() : [],
            completedVolumes: zip.HasProp("watchCompletedVolumes") && zip.watchCompletedVolumes ? zip.watchCompletedVolumes.Clone() : [] }
    }

    static Mark(item, status, outputs := "")
    {
        p := WatchNormalizePath(item.path)
        this.ctx.state.items[WatchPathKey(p)] := { path: p, sig: item.sig, status: status,
            time: FormatTime(A_Now, "yyyy-MM-dd HH:mm:ss"),
            output: (IsObject(outputs) && outputs.Length) ? outputs[1] : "" }
        if IsObject(outputs)
            for out in outputs
                this.AddOutputRoot(out)
        WatchSaveState(this.ctx.state)
    }

    static MarkDone(item, outputs) => this.Mark(item, "done", outputs)

    static MarkDeleteFailed(item, outputs) => this.Mark(item, "failed", outputs)

    static AddOutputRoot(path)
    {
        path := WatchNormalizePath(path)
        if !path || !FileExist(path)
            return false
        low := WatchPathKey(path)
        for dir in this.ctx.watchDirs
        {
            root := WatchPathKey(dir)
            if !root || WatchPathIsUnder(root, low)
                return false
        }
        if this.ctx.state.outputs.Has(low)
            return false
        this.ctx.state.outputs[low] := { path: path, time: FormatTime(A_Now, "yyyy-MM-dd HH:mm:ss") }
        return true
    }

    static ShowPrompt(items)
    {
        if this.ctx.prompt || this.ctx.extracting
            return
        if LocIsEnglish()
        {
            g := Gui("+AlwaysOnTop -MinimizeBox", "SmartZip - Ready to extract")
            g.SetFont("s10")
            g.AddText(PopupStyle.TextOptions("w540"), "New archives are ready to extract in watched folders:")
            g.AddEdit("w540 h120 ReadOnly", this.PromptText(items))
            extract := g.AddButton("w120 Default", "Extract now")
            later := g.AddButton("w120", "Later")
        }
        else
        {
            g := Gui("+AlwaysOnTop -MinimizeBox", "SmartZip - 发现可解压的文件")
            g.SetFont("s10")
            g.AddText(PopupStyle.TextOptions("w540"), "监视文件夹里有下载完成、可以解压的内容：")
            g.AddEdit("w540 h120 ReadOnly", this.PromptText(items))
            extract := g.AddButton("w120 Default", "立即解压")
            later := g.AddButton("w120", "稍后")
        }
        this.ctx.prompt := { gui: g, items: items }
        extract.OnEvent("Click", (*) => this.PromptExtract())
        later.OnEvent("Click", (*) => this.PromptLater())
        g.OnEvent("Close", (*) => this.PromptLater())
        PopupStyle.Apply(g)
        g.Show("w580 h260 Center")
    }

    static PromptText(items)
    {
        text := ""
        for index, item in items
        {
            if index > 12
            {
                text .= "……另有 " (items.Length - 12) " 项"
                break
            }
            SplitPath(item.path, &name)
            text .= (index > 1 ? Chr(10) : "") index ". " name
        }
        return text
    }

    ; 关闭“发现可解压文件”提示窗口并返回原 prompt 对象；没有窗口时返回 0。
    static TakePrompt()
    {
        prompt := this.ctx.prompt
        if !prompt
            return 0
        this.ctx.prompt := 0
        PopupStyle.Forget(prompt.gui)
        try prompt.gui.Destroy()
        return prompt
    }

    static PromptExtract()
    {
        if !(prompt := this.TakePrompt())
            return
        for item in prompt.items
            this.Process(item)
    }

    static PromptLater()
    {
        if !(prompt := this.TakePrompt())
            return
        for item in prompt.items
        {
            this.Mark(item, "prompted")
            this.Record(item, "已提示", "已选择稍后")
        }
        WatchLog("已提示，稍后手动处理: " prompt.items.Length " 项")
    }

    static Notify(title, text)
    {
        if this.ctx.notify
        {
            PopupStyle.Forget(this.ctx.notify.gui)
            try this.ctx.notify.gui.Destroy()
        }
        g := Gui("+AlwaysOnTop -MinimizeBox", title)
        g.SetFont("s10")
        g.AddText(PopupStyle.TextOptions("w520"), text)
        ok := g.AddButton("w100 Default", LocTr("知道了"))
        this.ctx.notify := { gui: g }
        ok.OnEvent("Click", (*) => this.CloseNotify())
        g.OnEvent("Close", (*) => this.CloseNotify())
        PopupStyle.Apply(g)
        g.Show("w560 Center")
    }

    static CloseNotify()
    {
        if !this.ctx || !this.ctx.notify
            return
        PopupStyle.Forget(this.ctx.notify.gui)
        try this.ctx.notify.gui.Destroy()
        this.ctx.notify := 0
    }
}

