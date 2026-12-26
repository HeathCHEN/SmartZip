; 下载监视流程注册表（监听流水线）：步骤 ID 与 WatchService 的实际阶段一一对应。
; 流程页只读取该注册表，不另行用 ini 拼步骤清单。
WatchPipelineSpec()
{
    p := Pipeline("watch")
    p.Add("watch-startup", 10, "", "", "WatchWhen_Always")
    p.Add("watch-settings", 20, "", "", "WatchWhen_Always")
    p.Add("watch-wait", 30, "", "", "WatchWhen_Enabled")
    p.Add("watch-notify-flush", 40, "", "", "WatchWhen_Enabled")
    p.Add("watch-prune", 50, "", "", "WatchWhen_Enabled")
    p.Add("watch-scan", 60, "", "", "WatchWhen_Enabled")
    p.Add("watch-recover", 70, "", "", "WatchWhen_Enabled")
    p.Add("watch-pending-volumes", 80, "", "", "WatchWhen_Enabled")
    p.Add("watch-stable", 90, "", "", "WatchWhen_Enabled")
    p.Add("watch-prompt", 100, "", "", "WatchWhen_Enabled")
    p.Add("watch-dispatch", 110, "", "", "WatchWhen_Enabled")
    p.Add("watch-notify-chain", 120, "", "", "WatchWhen_Enabled")
    p.Add("watch-record", 130, "", "", "WatchWhen_Enabled")
    p.Add("watch-cleanup", 140, "", "", "WatchWhen_Always")
    return p
}
