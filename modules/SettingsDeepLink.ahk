; 设置窗口深链约定：SmartZip.exe 启动参数、宿主→设置窗口管道命令、运行中设置窗口的页面切换消息。
; 供主入口（Setting）、下载监视通知点击（WatchService）、设置窗口连接层（Connection）共用。

; SmartZip.exe 直接打开设置到「任务列表」的命令行参数（由通知点击和手动/测试触发）。
SettingsDeepLinkTaskListArg() => "--task-list"

; 设置窗口内部页面键：任务列表（任务日志分组）。
SettingsDeepLinkTaskListPage() => "tasks"

; 运行中设置窗口接收的页面切换窗口消息名；C# 端用 RegisterWindowMessageW 注册同名消息。
SettingsDeepLinkMessageName() => "SmartZip.NavigateTaskList"

; 统一页面键：兼容管道/命令行里常见写法，非法值返回空字符串。
SettingsPageKeyNormalize(value)
{
    low := StrLower(Trim(String(value)))
    if low = "tasks" || low = "task-list" || low = "tasklist" || low = "task-log" || low = "tasklog"
        return SettingsDeepLinkTaskListPage()
    if low = "任务列表"
        return SettingsDeepLinkTaskListPage()
    return ""
}

; 解析 SmartZip.exe 命令行：只有第一个参数是深链参数时才请求任务列表，
; 避免误伤正常解压/CLI 命令里作为路径或选项出现的文本。
SettingsDeepLinkPage(args)
{
    if !IsObject(args) || !(args is Array) || !args.Length
        return ""
    low := StrLower(Trim(String(args[1])))
    if low = "--task-list" || low = "--tasks" || low = "/task-list" || low = "/tasklist"
        return SettingsDeepLinkTaskListPage()
    return ""
}

; 宿主拉起 SmartZip.Settings.exe 时拼在 hostPid 后面的参数（windowType [appearance] [language] [page]）。
; 需要保留位置但不传值的参数用空引号占位，避免命令行解析把后面的参数前移。
SettingsWindowCommandArgs(windowType, appearance := "", language := "", initialPage := "")
{
    page := SettingsPageKeyNormalize(initialPage)
    args := " " windowType
    if appearance != "" || language != "" || page != ""
        args .= " " (appearance != "" ? appearance : '""')
    if language != "" || page != ""
        args .= " " (language != "" ? language : '""')
    if page != ""
        args .= " " page
    return args
}

; 宿主发往设置窗口的管道命令字段；页面键非法时不发送。
SettingsNavigateFields(value)
{
    page := SettingsPageKeyNormalize(value)
    if page = ""
        return []
    return ["navigate", page]
}

; 通知点击（NIN_BALLOONUSERCLICK = WM_USER + 5）判定；其它托盘回调（显示/超时/隐藏等）不触发。
WatchTrayClickIsUserClick(lParam)
{
    return Integer(lParam) = 0x405
}
