#Requires AutoHotkey v2.0
; 设置窗口深链纯函数单元测试：由 tools/test-settings-deeplink.ps1 调用，只用合成参数，不接触配置/用户数据。
#Include ..\modules\SettingsDeepLink.ahk

main()

main()
{
    outFile := A_Args.Length >= 1 ? A_Args[1] : ""
    results := []
    Check(results, "deeplink_arg_canonical", SettingsDeepLinkPage(["--task-list"]) = "tasks", SettingsDeepLinkPage(["--task-list"]))
    Check(results, "deeplink_arg_alias_and_case", SettingsDeepLinkPage(["--TASKS"]) = "tasks" && SettingsDeepLinkPage(["/TaskList"]) = "tasks", "")
    Check(results, "deeplink_reject_other_or_non_first",
        SettingsDeepLinkPage(["--other"]) = "" && SettingsDeepLinkPage([]) = "" && SettingsDeepLinkPage(["x", "--task-list"]) = "", "")
    Check(results, "page_key_normalize",
        SettingsPageKeyNormalize("tasks") = "tasks" && SettingsPageKeyNormalize("task-list") = "tasks"
        && SettingsPageKeyNormalize("tasklist") = "tasks" && SettingsPageKeyNormalize("任务列表") = "tasks"
        && SettingsPageKeyNormalize("bogus") = "" && SettingsPageKeyNormalize("") = "", "")
    Check(results, "message_name_and_click_constant",
        SettingsDeepLinkMessageName() = "SmartZip.NavigateTaskList"
        && SettingsDeepLinkTaskListArg() = "--task-list" && SettingsDeepLinkTaskListPage() = "tasks"
        && WatchTrayClickIsUserClick(1029) && !WatchTrayClickIsUserClick(1028)
        && !WatchTrayClickIsUserClick(1026) && !WatchTrayClickIsUserClick(1027), "")

    Check(results, "window_args_legacy_no_page",
        SettingsWindowCommandArgs("settings", "auto", "", "") = " settings auto"
        && SettingsWindowCommandArgs("settings", "light", "en", "") = " settings light en"
        && SettingsWindowCommandArgs("tool", "", "", "") = " tool", SettingsWindowCommandArgs("settings", "auto", "", ""))
    Check(results, "window_args_with_page_placeholders",
        SettingsWindowCommandArgs("settings", "auto", "", "tasks") = ' settings auto "" tasks'
        && SettingsWindowCommandArgs("settings", "", "", "tasks") = ' settings "" "" tasks'
        && SettingsWindowCommandArgs("settings", "light", "en", "task-list") = " settings light en tasks", "")
    Check(results, "navigate_fields",
        JoinArr(SettingsNavigateFields("tasks")) = "navigate|tasks"
        && JoinArr(SettingsNavigateFields("任务列表")) = "navigate|tasks"
        && SettingsNavigateFields("bogus").Length = 0 && SettingsNavigateFields("").Length = 0, "")

    total := results.Length
    pass := 0
    for line in results
    {
        if InStr(line, "|PASS|")
            pass++
        if outFile != ""
            FileAppend(line "`n", outFile, "UTF-8")
    }
    summary := "TOTAL=" total " PASS=" pass " FAIL=" (total - pass)
    if outFile != ""
        FileAppend(summary "`n", outFile, "UTF-8")
    ExitApp(pass = total ? 0 : 1)
}

Check(results, name, ok, detail)
{
    results.Push("CASE|" name "|" (ok ? "PASS" : "FAIL") "|" detail)
}

JoinArr(arr)
{
    out := ""
    for v in arr
        out .= (out = "" ? "" : "|") v
    return out
}
