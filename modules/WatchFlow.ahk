; 下载监视实时流水线轨迹：把 WatchService 正在执行的阶段写入 flow-watch.txt，
; 供设置窗口「流水线 → 监听流水线」显示最近运行状态。步骤来自 WatchPipelineSpec 注册表。

global WatchFlowStatus := 0
global WatchFlowState := "running"
global WatchFlowMeta := "监听运行中"

WatchFlowReset()
{
    global WatchFlowStatus, WatchFlowState, WatchFlowMeta
    WatchFlowStatus := Map()
    for step in WatchPipelineSpec().steps
        WatchFlowStatus[step.id] := "等待"
    WatchFlowState := "running"
    WatchFlowMeta := "监听运行中"
    WatchFlowWrite()
}

WatchFlowSet(id, status)
{
    global WatchFlowStatus, WatchFlowState, WatchFlowMeta
    if !IsObject(WatchFlowStatus)
        WatchFlowStatus := Map()
    WatchFlowStatus[id] := status
    WatchFlowState := "running"
    WatchFlowWrite()
}

WatchFlowMetaSet(text)
{
    global WatchFlowMeta
    WatchFlowMeta := text
    WatchFlowWrite()
}

WatchFlowStop(reason := "监听已停止")
{
    global WatchFlowState, WatchFlowMeta
    WatchFlowState := "done"
    WatchFlowMeta := reason
    WatchFlowWrite()
}

WatchFlowWrite()
{
    global WatchFlowStatus, WatchFlowState, WatchFlowMeta
    if !IsObject(WatchFlowStatus)
        WatchFlowStatus := Map()
    steps := []
    for step in WatchPipelineSpec().steps
        steps.Push({ order: step.order, id: step.id, status: WatchFlowStatus.Has(step.id) ? WatchFlowStatus[step.id] : "等待" })
    frame := { id: 1, depth: 0, label: "下载监视主循环（实时）", status: WatchFlowState = "running" ? "运行中" : "已完成", steps: steps }
    try FlowTraceWrite("watch", "SmartZip 监听流水线", WatchFlowMeta, WatchFlowState, [frame])
}
