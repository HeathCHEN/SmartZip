; 下载监视流程注册表：会话（启动/配置/主循环/收尾）+ 扫描周期（通知对账/清理/扫描/恢复/分卷/稳定/提示/派发/回溯/等待/回溯清理）。
; WatchService.Run 用 Pipeline("watch-session") 执行会话，每次循环用 Pipeline("watch-cycle") 执行扫描周期，
; 形成注册式步骤 + 洋葱回溯结构；步骤处理器是 WatchService 的静态方法。

WatchSessionPipelineSpec()
{
    p := Pipeline("watch-session")
    p.Add("watch-startup", 10, "WatchStep_StartupDown", "", "WatchWhen_Always")
    p.Add("watch-settings", 20, "WatchStep_SettingsDown", "", "WatchWhen_Always")
    p.Add("watch-loop", 30, "WatchStep_LoopDown", "", "WatchWhen_Always")
    p.Add("watch-cleanup", 100, "", "WatchStep_CleanupUp", "WatchWhen_Always")
    return p
}

WatchCyclePipelineSpec()
{
    p := Pipeline("watch-cycle")
    p.Add("watch-notify-sync", 5, "WatchStep_NotifySyncDown", "", "WatchWhen_Always")
    p.Add("watch-notify-flush", 10, "WatchStep_NotifyFlushDown", "", "WatchWhen_Always")
    p.Add("watch-prune", 20, "WatchStep_PruneDown", "", "WatchWhen_Always")
    p.Add("watch-scan", 30, "WatchStep_ScanDown", "", "WatchWhen_Always")
    p.Add("watch-recover", 40, "WatchStep_RecoverDown", "", "WatchWhen_Always")
    p.Add("watch-pending-volumes", 50, "WatchStep_PendingDown", "", "WatchWhen_Always")
    p.Add("watch-stable", 60, "WatchStep_StableDown", "", "WatchWhen_Always")
    p.Add("watch-prompt", 70, "WatchStep_PromptDown", "", "WatchWhen_Always")
    p.Add("watch-dispatch", 80, "WatchStep_DispatchDown", "", "WatchWhen_Always")
    p.Add("watch-after", 85, "WatchStep_AfterDown", "", "WatchWhen_Always")
    p.Add("watch-wait", 90, "WatchStep_WaitDown", "", "WatchWhen_Always")
    p.Add("watch-cycle-cleanup", 100, "", "WatchStep_CycleCleanupUp", "WatchWhen_Always")
    return p
}

; 供流程图/实时轨迹汇总展示的组合注册表（步骤来自上面两个真实执行的注册表）。
WatchPipelineSpec()
{
    p := Pipeline("watch")
    for st in WatchSessionPipelineSpec().steps
        p.steps.Push(st)
    for st in WatchCyclePipelineSpec().steps
        p.steps.Push(st)
    return p
}
