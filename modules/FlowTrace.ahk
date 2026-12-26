; SmartZip 公共核心：实时流程轨迹文件（解压流程 / 预览流程），供设置窗口「任务日志」实时展示。
; 文件格式简单可扩展（UTF-8，行式）：
;   title=解压流程标题
;   meta=当前状态/输入摘要
;   state=running|done|cancelled
;   updated=yyyy-MM-dd HH:mm:ss
;   frame=<id>\t<depth>\t<label>\t<status>
;   step=<frameId>\t<order>\t<id>\t<status>

FlowTracePath(kind)
{
    base := EnvGet("LOCALAPPDATA")
    if !base
        base := A_AppData
    return base "\SmartZip\flow-" kind ".txt"
}

FlowTraceSafe(value)
{
    return StrReplace(StrReplace(StrReplace(String(value), "`t", " "), "`r", " "), "`n", " ")
}

FlowTraceFormat(title, meta, state, frames, stamp := "")
{
    if stamp = ""
        stamp := FormatTime(A_Now, "yyyy-MM-dd HH:mm:ss")
    text := "title=" FlowTraceSafe(title) "`n"
        . "meta=" FlowTraceSafe(meta) "`n"
        . "state=" FlowTraceSafe(state) "`n"
        . "updated=" FlowTraceSafe(stamp) "`n"
    for frame in frames
    {
        text .= "frame=" frame.id "`t" frame.depth "`t" FlowTraceSafe(frame.label) "`t" FlowTraceSafe(frame.status) "`n"
        for step in frame.steps
            text .= "step=" frame.id "`t" step.order "`t" step.id "`t" FlowTraceSafe(step.status) "`t" FlowTraceSafe(step.HasOwnProp("detail") ? step.detail : "") "`n"
    }
    return text
}

FlowTraceWrite(kind, title, meta, state, frames)
{
    text := FlowTraceFormat(title, meta, state, frames)
    path := FlowTracePath(kind)
    tmp := path ".tmp"
    try
    {
        SplitPath(path, , &dir)
        if dir && !DirExist(dir)
            DirCreate(dir)
        if FileExist(tmp)
            FileDelete(tmp)
        FileAppend(text, tmp, "UTF-8-RAW")
        FileMove(tmp, path, 1)
    }
    catch
    {
    }
}
