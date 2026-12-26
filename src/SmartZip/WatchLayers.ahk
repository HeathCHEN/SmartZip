; SmartZip 流程分区（WatchLayers.ahk）：下载监视嵌套当前层 .解压中 占用、原路径别名与链路/进度（item 318）。
; 由 SmartZip.ahk 的 class SmartZip 通过 #Include 组成；右键解压、CLI x 等普通解压的 watchNotifyItem 为 0，不生效。

    ; ===== 下载监视嵌套解压：当前层 .解压中 占用、原路径别名与链路/进度（item 318） =====
    ; 右键解压、CLI x 等普通解压的 watchNotifyItem 为 0，下面的标记/进度/别名逻辑完全不生效。
    WatchAliasRegister(originalPath, markedPath := "")
    {
        if !this.HasProp("watchAliasPaths") || !this.watchAliasPaths
            this.watchAliasPaths := Map()
        if !originalPath
            return
        original := WatchNormalizePath(originalPath)
        this.watchAliasPaths[WatchPathKey(original)] := original
        if markedPath
        {
            marked := WatchNormalizePath(markedPath)
            if marked && StrLower(marked) != StrLower(original)
                this.watchAliasPaths[WatchPathKey(marked)] := original
        }
    }

    WatchAliasLookup(path)
    {
        if !path || !this.HasProp("watchAliasPaths") || !this.watchAliasPaths
            return ""
        key := WatchPathKey(path)
        return this.watchAliasPaths.Has(key) ? this.watchAliasPaths[key] : ""
    }

    ; 记录当前下载任务自己产生的嵌套中间层路径：这些文件只是为了继续解压而临时落在
    ; 监视目录中，任务结束/失败时一律回收，并屏蔽其目录事件，绝不能残留成新的下载任务。
    WatchIntermediateTrack(path)
    {
        if !this.watchNotifyItem || !path
            return
        if !this.HasProp("watchIntermediatePaths") || !this.watchIntermediatePaths
            this.watchIntermediatePaths := Map()
        p := WatchNormalizePath(path)
        if !p || (this.HasProp("watchSourcePath") && StrLower(p) = StrLower(this.watchSourcePath))
            return
        this.watchIntermediatePaths[WatchPathKey(p)] := p
        WatchIgnoreNotifyPath(p)
    }

    WatchIntermediateCleanup()
    {
        if !this.watchNotifyItem || !this.HasProp("watchIntermediatePaths") || !this.watchIntermediatePaths
            return
        if !this.delIntermediate
            return
        for key, p in this.watchIntermediatePaths.Clone()
        {
            this.watchIntermediatePaths.Delete(key)
            if !FileExist(p) && !DirExist(p)
                continue
            if this.HasProp("watchSourcePath") && StrLower(WatchNormalizePath(p)) = StrLower(this.watchSourcePath)
                continue
            ; 失败/缺卷等情况下已作为本次任务的产物保留（例如加密的内层压缩包），
            ; 不能当作中间垃圾删掉；仅删除不会交付给用户的临时嵌套中间层。
            keep := false
            if this.HasProp("outputs") && IsObject(this.outputs)
            {
                for out in this.outputs
                {
                    if StrLower(WatchNormalizePath(out)) = StrLower(WatchNormalizePath(p))
                    {
                        keep := true
                        break
                    }
                }
            }
            if keep
                continue
            try this.RecycleItem(p, A_LineNumber, true)
        }
    }

    WatchPrepare(originalPath, markedPath := "")
    {
        if !this.watchNotifyItem
            return
        this.watchChainLayers := []
        this.watchChainStack := []
        this.watchActiveLayer := 0
        this.watchIntermediatePaths := Map()
        this.watchPendingVolumes := []
        this.watchCompletedVolumes := []
        this.watchSourcePath := WatchNormalizePath(originalPath)
        SplitPath(this.watchSourcePath, &sourceName)
        if !sourceName
            sourceName := this.watchSourcePath
        this.watchChainLayers.Push(sourceName)
        this.watchChainStack.Push({ name: sourceName, layer: 1, path: this.watchSourcePath })
        if markedPath
        {
            marked := WatchNormalizePath(markedPath)
            if WatchIsInProgressPath(marked) && FileExist(marked)
                this.watchActiveLayer := { original: this.watchSourcePath, marked: marked }
        }
        WatchIgnoreNotifyPath(this.watchSourcePath)
        if this.watchActiveLayer
            WatchIgnoreNotifyPath(this.watchActiveLayer.marked)
        this.WatchChainPublish("extracting")
    }

    WatchChainPublish(phase)
    {
        if !this.watchNotifyItem
            return ""
        if !WatchShowChain()
        {
            WatchSetTrayProgress("")
            return ""
        }
        sourceName := this.watchChainLayers.Length ? this.watchChainLayers[1] : ""
        currentName := sourceName
        layer := 1
        if this.watchChainStack.Length
        {
            top := this.watchChainStack[this.watchChainStack.Length]
            currentName := top.name
            layer := top.layer
        }
        return WatchProgressPublish(phase, sourceName, currentName, layer, this.watchChainLayers)
    }

    WatchLayerEnter(path, depth, part)
    {
        if !this.watchNotifyItem || !path
            return 0
        original := WatchNormalizePath(path)
        SplitPath(original, &layerName)
        if !layerName
            layerName := original
        layer := { original: original, marked: "", name: layerName, layer: depth + 1, restored: "" }
        this.watchChainLayers.Push(layerName)
        this.watchChainStack.Push({ name: layerName, layer: depth + 1, path: original })
        this.WatchIntermediateTrack(original)
        ; 只保留当前正在解压层的 .解压中：进入内层前先把外层等待中的占用后缀恢复原名。
        if this.watchActiveLayer
            this.WatchLayerRestoreActive()
        ; 分卷成员不改名（改名会破坏 7-Zip 的分卷序号识别）；只在单卷时标记。
        if WatchInProgressMark() && part = -1 && FileExist(original) && !DirExist(original)
        {
            marked := original WatchInProgressSuffix()
            if !FileExist(marked) && !DirExist(marked)
            {
                try FileMove(original, marked, 0)
                catch as err
                    WatchLog("嵌套源文件改名 .解压中 失败: " original " / " err.Message)
                if FileExist(marked) && !FileExist(original)
                {
                    this.WatchAliasRegister(original, marked)
                    this.WatchIntermediateTrack(original)
                    this.WatchIntermediateTrack(marked)
                    ShellNotifyRenamed(original, marked)
                    WatchLog("嵌套层改名 .解压中: " original " -> " marked)
                    layer.marked := marked
                    this.watchActiveLayer := { original: original, marked: marked, layer: layer }
                }
            }
            else
                WatchLog("跳过嵌套 .解压中 改名（目标已存在）: " marked)
        }
        this.WatchChainPublish("extracting")
        if WatchShowChain()
            WatchLog("下载监视嵌套进度: " WatchProgressText(WatchProgressInfo()))
        return layer
    }

    WatchLayerRestore(active)
    {
        if !active || !active.marked
            return ""
        marked := active.marked
        original := active.original
        if !FileExist(marked) || DirExist(marked)
            return ""
        target := original
        if FileExist(target) || DirExist(target)
        {
            target := WatchUniqueRecoverPath(original)
            WatchLog("恢复 .解压中 文件名时原名已存在，已另存为: " marked " -> " target)
        }
        try FileMove(marked, target, 0)
        catch as err
        {
            WatchLog("恢复 .解压中 文件名失败: " marked " -> " target " / " err.Message)
            return ""
        }
        if !FileExist(target)
            return ""
        ; 恢复出的原名/唯一名称属于当前任务自己产生的嵌套中间层：屏蔽事件并在任务结束时回收；
        ; 顶层下载源恢复由 delSource/重试流程管理，不能当成中间层删除。
        WatchIgnoreNotifyPath(target)
        if active.HasProp("layer") && active.layer
            this.WatchIntermediateTrack(target)
        ; 中间层恢复原名后若需要 delSource 删除源文件，删除队列里的占用路径同步改成恢复后的原名。
        if this.HasProp("pendingDeleteSources") && this.pendingDeleteSources
            for index, queued in this.pendingDeleteSources
                if StrLower(WatchNormalizePath(queued)) = StrLower(marked)
                    this.pendingDeleteSources[index] := target
        WatchLog("恢复 .解压中 文件名: " marked " -> " target)
        ShellNotifyRenamed(marked, target)
        return target
    }

    WatchLayerRestoreActive()
    {
        if !this.watchActiveLayer
            return ""
        active := this.watchActiveLayer
        this.watchActiveLayer := 0
        restored := this.WatchLayerRestore(active)
        if restored && active.HasProp("layer") && active.layer
            active.layer.restored := restored
        return restored
    }

    WatchLayerLeave(layer)
    {
        if !this.watchNotifyItem
            return ""
        restored := ""
        if layer && layer.original
            restored := layer.original
        if layer && layer.marked && this.watchActiveLayer && this.watchActiveLayer.marked = layer.marked
        {
            restoredNow := this.WatchLayerRestoreActive()
            if restoredNow
                restored := restoredNow
            else if layer.HasProp("restored") && layer.restored
                restored := layer.restored
            else
                restored := layer.original
            if restored
                layer.restored := restored
        }
        else if layer && layer.HasProp("restored") && layer.restored
            restored := layer.restored
        if this.watchChainStack.Length > 1
            this.watchChainStack.Pop()
        this.WatchChainPublish(this.watchChainStack.Length > 1 ? "extracting" : "finishing")
        return restored
    }

    ; 嵌套中间层解压成功后按既有规则删除（7-Zip 主路径/手动密码/回退引擎共用）。
    ; 若该层当前带着下载监视的 .解压中 占用后缀，先恢复原名再删除，避免残留 .解压中
    ; 或被回收站记录成带后缀的中间文件。
    WatchRecycleNestedSource(path, lineNum := 0)
    {
        if !this.delIntermediate
            return
        target := path
        if this.watchNotifyItem && this.watchActiveLayer && this.watchActiveLayer.marked
            && StrLower(WatchNormalizePath(this.watchActiveLayer.marked)) = StrLower(WatchNormalizePath(path))
        {
            restored := this.WatchLayerRestoreActive()
            if restored
                target := restored
        }
        this.RecycleItem(target, lineNum, true)
    }

    WatchCleanup()
    {
        if !this.watchNotifyItem
            return
        if this.watchActiveLayer
            this.WatchLayerRestoreActive()
        this.WatchIntermediateCleanup()
        WatchProgressEnd()
    }

    ; 下载监视解压时记录不齐全的分卷组，交给 WatchService 暂存并在后续文件到达时快速复查。
    WatchNotePendingVolume(splitState, path)
    {
        if !this.watchNotifyItem || !splitState || !splitState.isVolume || splitState.complete
            return
        if !this.HasProp("watchPendingVolumes") || !this.watchPendingVolumes
            this.watchPendingVolumes := []
        this.watchPendingVolumes.Push({ report: splitState, path: WatchNormalizePath(path) })
    }

    ; 记录本次已经成功解压的完整分卷组；WatchService 在整次任务成功后统一清理分卷、
    ; 更新关联的等待记录，并确保同一组只从第一卷解压一次。
    WatchNoteCompletedVolume(splitState, path, nested)
    {
        if !this.watchNotifyItem || !splitState || !splitState.isVolume || !splitState.complete
            return
        if !this.HasProp("watchCompletedVolumes") || !this.watchCompletedVolumes
            this.watchCompletedVolumes := []
        this.watchCompletedVolumes.Push({ report: splitState, path: WatchNormalizePath(path), nested: nested ? true : false })
    }
