; 设置页后端分区（Watch.ahk）：SmartZip 设置窗口对应页面/功能的 AHK 桥接逻辑。
; 由 ui/SettingsPanel.ahk 的 class SettingsPanel 通过 #Include 组成；只调用公共核心模块。

    RefreshWatchStatus()
    {
        if !this.ready
            return
        try this.Send("watch-status", WatchStatusText())
    }

    ApplyWatchSettings()
    {
        enabled := ini.watchEnabled
        dirs := WatchDirs()
        hasExisting := false, missing := []
        for dir in dirs
        {
            if DirExist(dir)
                hasExisting := true
            else
                missing.Push(dir)
        }
        try
        {
            if enabled && hasExisting
            {
                SetWatchAutostart(true)
                ; 监视文件夹/间隔/自动解压/递归/稳定时间等任一变化都要让新设置立刻生效，
                ; 旧进程可能正按旧间隔睡眠（最长 1 小时），直接重启后台监视进程。
                if WatchIsRunning()
                    StopWatcher()
                StartWatcher()
            }
            else
            {
                SetWatchAutostart(false)
                if WatchIsRunning()
                    StopWatcher()
                if enabled
                    this.Send("status", dirs.Length ? "监视文件夹不存在：" JoinWatchDirs(missing) : "请先选择要监视的文件夹。")
            }
        }
        catch as err
            this.Send("status", "监视设置已保存，但后台进程操作失败：" err.Message)
        finally
            this.Send("watch-status", WatchStatusText())
    }

    ClearWatchState()
    {
        if WatchIsRunning()
            StopWatcher()
        ; 保留已完成的记录和仍存在的产物目录，只重试失败/跳过/已提示的项，避免重新解压旧产物
        state := WatchLoadState()
        changed := false
        for key, item in state.items.Clone()
            if item.status != "done"
                state.items.Delete(key), changed := true
        ; 顺带清理源压缩包/产物已不存在的失效标记
        if WatchPruneState(state)
            changed := true
        if changed
            WatchSaveState(state)
        if ini.watchEnabled && WatchHasExistingDir()
            StartWatcher()
        this.Send("status", "已重置未完成记录，下次扫描会重新检查失败、跳过或提示过的文件。")
        this.Send("watch-status", WatchStatusText())
    }

    ; 手动清理源压缩包或产物路径已不存在的处理标记（以及旧版 skipped 状态）。
    ; 先停后台监视再读写 state，避免与监视线程内存状态互相覆盖；清理后仍存在的产物标记保留。
    PruneWatchState()
    {
        if WatchIsRunning()
            StopWatcher()
        removed := 0, error := ""
        try
        {
            state := WatchLoadState()
            removed := WatchPruneState(state)
            if removed
                WatchSaveState(state)
        }
        catch as err
            error := err.Message
        if ini.watchEnabled && WatchHasExistingDir()
            StartWatcher()
        if error
            this.Send("status", "清理失效处理标记失败：" error)
        else if removed
            this.Send("status", "已清理 " removed " 条失效处理标记，仍存在的产物标记已保留。")
        else
            this.Send("status", "没有需要清理的失效处理标记。")
        this.Send("watch-status", WatchStatusText())
    }

    RestartWatcher()
    {
        if WatchIsRunning()
            StopWatcher()
        Sleep(200)
        if ini.watchEnabled && WatchHasExistingDir()
        {
            SetWatchAutostart(true)
            StartWatcher()
        }
        this.Send("watch-status", WatchStatusText())
    }

