; 设置页后端分区（TasksAndTools.ahk）：SmartZip 设置窗口对应页面/功能的 AHK 桥接逻辑。
; 由 ui/SettingsPanel.ahk 的 class SettingsPanel 通过 #Include 组成；只调用公共核心模块。

    OpenCache()
    {
        dir := PreviewCacheDir()
        try
        {
            if !DirExist(dir)
                DirCreate(dir)
            Run('"' dir '"')
        }
        catch as err
            this.Send("status", "无法打开缓存文件夹：" err.Message)
    }

    ClearCache()
    {
        count := PreviewCacheClear()
        this.Send("notice", "已清理 " count " 个预览缓存文件。")
    }

    Open(key)
    {
        static files := Map("ini", "SmartZip.ini", "log", "SmartZip.log", "debug", "log.txt", "command", "cmdLog.txt")
        if key = "arcflow"
            Run("https://github.com/HeathCHEN/ArcFlow")
        else if key = "github"
            Run("https://github.com/HeathCHEN/SmartZip")
        else if key = "feedback"
            Run("https://github.com/HeathCHEN/SmartZip/issues/new/choose")
        else if files.Has(key)
        {
            path := A_ScriptDir "\" files[key]
            if FileExist(path)
                Run('"' path '"')
            else
                this.Send("notice", "未找到文件：" files[key])
        }
    }

    Extract(paths)
    {
        this.Send("status", "处理中…")
        try
        {
            this.zip.Init(paths).Exec()
            this.Send("status", "处理完成")
        }
        catch as err
        {
            this.zip.isRunning := false
            this.Send("status", "处理失败")
            this.Send("error", err.Message)
        }
        finally
            this.DeleteProp("dropPending")
    }

    RenderLog()
    {
        if !this.ready
            return
        rows := this.zip.ReadTaskRows()
        this.logRows := Map()
        message := ["tasks", ++this.generation]
        for entry in rows
        {
            this.logRows[entry.key] := entry
            message.Push(entry.key, entry.time, entry.file, this.zip.TaskAction(entry), entry.result ? entry.result : "成功",
                entry.sources.Length, this.zip.CanRetryTask(entry),
                this.zip.CanControlTask(entry) ? 1 : 0, entry.id && this.zip.pausedTasks.Has(entry.id) ? 1 : 0)
        }
        this.Send(message*)
    }

    SendTimeline(generation, key, entry)
    {
        stages := this.zip.TaskTimeline(entry)
        total := this.zip.TaskTimelineTotal(entry)
        hasTiming := this.zip.EntryHasTiming(entry) ? 1 : 0
        batchCount := 1
        ; 只有本版计时结构、且真的带批次号的任务才合并时间轴；旧任务不参与。
        if hasTiming && entry.HasProp("batch") && entry.batch
        {
            siblings := this.BatchSiblings(entry)
            if siblings.Length > 1
            {
                batchCount := siblings.Length
                stages := this.BatchStages(siblings, key)
                total := 0
                for sibling in siblings
                    total := Max(total, this.zip.TaskTimelineTotal(sibling))
            }
        }
        message := ["timeline", generation, key, total, total ? 1 : 0, hasTiming, batchCount,
            entry.HasProp("pauseNote") && entry.pauseNote ? 1 : 0,
            entry.HasProp("endUnknown") && entry.endUnknown ? 1 : 0]
        for stage in stages
            message.Push(stage.id, stage.parent, stage.name, stage.startMs, stage.durMs, stage.status, stage.kind)
        this.Send(message*)
    }

    BatchSiblings(entry)
    {
        siblings := []
        for k, other in this.logRows
        {
            if !this.zip.EntryHasTiming(other)
                continue
            if !other.HasProp("batch") || !other.batch || other.batch != entry.batch
                continue
            siblings.Push(other)
        }
        ; 按提交时刻（同一批次的共享起点）排序；没有提交字段时退回排队顺序，保持稳定。
        loop siblings.Length - 1
        {
            i := A_Index
            while i >= 1 && this.BatchBefore(siblings[i + 1], siblings[i])
            {
                temp := siblings[i], siblings[i] := siblings[i + 1], siblings[i + 1] := temp
                i--
            }
        }
        return siblings
    }

    BatchBefore(a, b)
    {
        sa := a.HasProp("submitted") ? a.submitted : 0
        sb := b.HasProp("submitted") ? b.submitted : 0
        if sa != sb
            return sa < sb
        return a.order < b.order
    }

    ; 同批次任务共用一条时间轴：每个任务一个顶层分组，原阶段 id 重映射后挂到分组下
    BatchStages(siblings, currentKey)
    {
        nextId := 0
        for sibling in siblings
        {
            stageList := this.zip.TaskTimeline(sibling)
            for stage in stageList
            {
                if (stage.id > nextId)
                    nextId := stage.id
            }
        }
        merged := []
        index := 0
        for sibling in siblings
        {
            index += 1
            nextId += 1
            groupId := nextId
            label := "任务 " index "：" this.zip.BaseName(sibling.file)
            if (sibling.key = currentKey)
                label .= "（当前查看）"
            resultText := sibling.result ? sibling.result : "成功"
            label .= "（" resultText "）"
            merged.Push({ id: groupId, parent: 0, name: label,
                startMs: 0, durMs: this.zip.TaskTimelineTotal(sibling),
                status: this.zip.EntryTimingStatus(sibling), kind: "group" })
            stageList := this.zip.TaskTimeline(sibling)
            idMap := Map()
            for stage in stageList
            {
                nextId += 1
                idMap[stage.id] := nextId
            }
            for stage in stageList
            {
                parentId := groupId
                if (stage.parent && idMap.Has(stage.parent))
                    parentId := idMap[stage.parent]
                merged.Push({ id: idMap[stage.id], parent: parentId, name: stage.name,
                    startMs: stage.startMs, durMs: stage.durMs, status: stage.status, kind: stage.kind })
            }
        }
        return merged
    }

    HandleTaskAction(action, entry, value)
    {
        switch action
        {
            case "retry-task":
                if !this.zip.CanRetryTask(entry)
                    return
                for path in entry.sources
                    if !FileExist(path)
                    {
                        this.Send("status", "源文件或文件夹已不存在：" path)
                        return
                    }
                this.zip.StartTask(entry)
                this.Send("status", "已重新启动任务")
            case "pause-task": this.zip.PauseTask(entry)
            case "resume-task": this.zip.ResumeTask(entry)
            case "cancel-task": this.zip.CancelTask(entry)
            case "open-output":
                index := Integer(value)
                if !entry.outputs.Has(index)
                    return
                path := entry.outputs[index]
                if FileExist(path)
                    Run(LTrim(this.zip.TaskPaths([path])))
                else
                    this.Send("status", "产物已移动或删除：" path)
            case "copy-task-path":
                paths := entry.outputs.Length ? entry.outputs : entry.sources
                if !paths.Length
                    return
                value := ""
                for path in paths
                    value .= (A_Index = 1 ? "" : "`r`n") path
                A_Clipboard := value
                this.Send("status", entry.outputs.Length ? "已复制产物路径" : "已复制源路径")
        }
    }

