# 设置窗口深链/通知点击宿主可测契约验证（4.15.55）：
# 1) 纯函数单元测试：SmartZip.exe 深链参数解析、设置页键归一、设置窗口启动参数占位、管道 navigate 字段、
#    NIN_BALLOONUSERCLICK 判定（tools/settings-deeplink-unit.ahk 经 AutoHotkey64.exe 运行）；
# 2) 源码契约：主入口/设置连接层/管道命令/C# 启动参数与页面切换消息（RegisterWindowMessage）/已打开窗口切页；
# 3) 下载监视通知通道：OnMessage(0x404) 回调注册、点击走 --task-list 深链、通知文案/开关/测试静音保持不变。
# 只读源码与运行纯函数，不启动 UI、不触碰真实配置/缓存；隔离 LOCALAPPDATA/TEMP。
param(
    [Parameter(Mandatory)][string]$Package,
    [string]$OutDir = '',
    [string]$SourceRoot = ''
)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'isolate-test-env.ps1')
$null = Initialize-TestIsolation -Name 'test-settings-deeplink'
$env:SMARTZIP_TEST_PERMANENT_DELETE = '1'
$packagePath = (Resolve-Path -LiteralPath $Package).Path
if (!$OutDir) { $OutDir = Join-Path ([IO.Path]::GetTempPath()) ('sz-deeplink-' + [guid]::NewGuid().ToString('N')) }
$OutDir = [IO.Path]::GetFullPath($OutDir)
if (Test-Path -LiteralPath $OutDir) { Remove-Item -LiteralPath $OutDir -Recurse -Force }
New-Item -ItemType Directory -Path $OutDir -Force | Out-Null
if (!$SourceRoot) { $SourceRoot = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '..')).Path }
$sourcePath = (Resolve-Path -LiteralPath $SourceRoot).Path
$script:failed = 0
function Report([string]$name, [bool]$ok, [string]$detail = '') {
    $tag = if ($ok) { 'PASS' } else { 'FAIL' }
    if (!$ok) { $script:failed++ }
    Write-Output ("CASE|$name|$tag|$detail")
}
function Read-Text([string]$path) {
    if (!(Test-Path -LiteralPath $path)) { return '' }
    return [IO.File]::ReadAllText($path, [Text.Encoding]::UTF8)
}

# ---------- 1) 纯函数单元测试 ----------
$ahk = Join-Path $PSScriptRoot 'AutoHotkey64.exe'
$unit = Join-Path $PSScriptRoot 'settings-deeplink-unit.ahk'
$mod = Join-Path $sourcePath 'modules\SettingsDeepLink.ahk'
$runRoot = Join-Path $OutDir 'run'
$runScripts = Join-Path $runRoot 'scripts'
$runModules = Join-Path $runRoot 'modules'
New-Item -ItemType Directory -Path $runScripts, $runModules -Force | Out-Null
if ((Test-Path -LiteralPath $ahk) -and (Test-Path -LiteralPath $unit) -and (Test-Path -LiteralPath $mod)) {
    Copy-Item -LiteralPath $unit -Destination (Join-Path $runScripts 'settings-deeplink-unit.ahk')
    Copy-Item -LiteralPath $mod -Destination (Join-Path $runModules 'SettingsDeepLink.ahk')
    $unitResult = Join-Path $OutDir 'unit.txt'
    $argLine = '/ErrorStdOut "' + (Join-Path $runScripts 'settings-deeplink-unit.ahk') + '" "' + $unitResult + '"'
    $proc = Start-Process -FilePath $ahk -ArgumentList $argLine -Wait -PassThru -NoNewWindow `
        -RedirectStandardOutput (Join-Path $OutDir 'stdout.txt') -RedirectStandardError (Join-Path $OutDir 'stderr.txt')
    $unitLines = @()
    if (Test-Path -LiteralPath $unitResult) {
        $unitLines = @(Get-Content -LiteralPath $unitResult -Encoding UTF8)
        foreach ($line in $unitLines) { Write-Output $line }
        if ($proc.ExitCode -ne 0) { $script:failed++ }
    } else {
        Report 'unit_result_file' $false ('missing ' + $unitResult)
    }
    $unitTotal = @($unitLines | Where-Object { $_ -match '^CASE\|' }).Count
    Report 'deeplink_unit_cases_ran' ($unitTotal -ge 8 -and $proc.ExitCode -eq 0) ("cases=$unitTotal exit=$($proc.ExitCode)")
} else {
    Report 'deeplink_unit_prereq' $false ('missing ahk/unit/module: ' + $ahk + ' ' + $unit + ' ' + $mod)
}

# ---------- 2) 主入口与设置连接层契约 ----------
$main = Read-Text (Join-Path $sourcePath 'SmartZip.ahk')
$connection = Read-Text (Join-Path $sourcePath 'ui\settings\Connection.ahk')
$core = Read-Text (Join-Path $sourcePath 'ui\settings\CoreShell.ahk')
$program = Read-Text (Join-Path $sourcePath 'ui\Program.cs')
$window = Read-Text (Join-Path $sourcePath 'ui\SettingsWindow.cs')
$watch = Read-Text (Join-Path $sourcePath 'modules\WatchService.ahk')
$watchState = Read-Text (Join-Path $sourcePath 'modules\WatchState.ahk')
$notifyHost = Read-Text (Join-Path $sourcePath 'modules\WatchNotifyHost.ahk')
$deepLink = Read-Text $mod

Report 'main_includes_deeplink_module' ($main -match '#Include\s+modules\\SettingsDeepLink\.ahk') ''
Report 'main_routes_task_list_arg_before_cli' (
    $main -match 'deepLinkPage\s*:=\s*SettingsDeepLinkPage\(A_Args\)' -and
    $main -match 'if deepLinkPage != ""\s*\r?\n\s*Setting\(deepLinkPage\)' -and
    $main -match 'else if A_Args\.Length\s*\r?\n\s*zip\.Init\(A_Args\)\.Exec\(\)') ''
Report 'setting_accepts_initial_page_and_activates_existing' (
    $connection -match 'Setting\(initialPage := ""\)' -and
    $connection -match 'SettingsPostNavigateMessage\(hwnd\)' -and
    $connection -match 'SettingsPanel\(zip, exe, page\)' -and
    $connection -match 'SettingsActivateWindow\(exe, 3000\)') ''
Report 'setting_reuses_single_instance_and_posts_message' (
    $connection -match 'RegisterWindowMessageW' -and
    $connection -match 'SettingsDeepLinkMessageName\(\)' -and
    $connection -match 'PostMessageW' -and
    $connection -match 'SettingsWindowCommandArgs\(windowType, appearance, language, this\.initialPage\)') ''
Report 'settings_panel_passes_page_and_pipe_navigate' (
    $core -match 'super\.__New\(exe, "settings", ini\.appearance, ini\.language, initialPage\)' -and
    $core -match 'NavigateToPage\(page\)' -and
    $core -match 'SettingsNavigateFields\(page\)' -and
    $core -match 'this\.NavigateToPage\(this\.initialPage\)') ''
Report 'cs_program_accepts_six_args_and_passes_initial_page' (
    $program -match 'args\.Length > 6' -and
    $program -match 'string initialPage = args\.Length > 5 \? args\[5\] : "";' -and
    $program -match 'RunWindow\(app, pipe, appearance, initialPage\)' -and
    $program -match 'new SettingsWindow\(values => outgoing\.Add\(Encode\(values\)\), initialPage\)') ''
Report 'cs_window_selects_task_page_before_first_frame' (
    $window -match 'internal SettingsWindow\(Action<string\[\]> send, string initialPage = ""\)' -and
    $window -match 'if \(NormalizeSettingsPageKey\(initialPage\) != ""\)\s*\r?\n\s*NavigateToPage\(initialPage\);' -and
    $window -match 'taskPage = new SettingsPage\(TaskPageTitle' -and
    $window -match 'pages\.Add\(taskPage\)') ''
Report 'cs_window_registered_navigate_message' (
    $window -match 'NavigateTaskListMessageName = "SmartZip\.NavigateTaskList"' -and
    $window -match 'RegisterWindowMessageW\(NavigateTaskListMessageName\)' -and
    $window -match 'windowSource\.AddHook\(SettingsWndProc\)' -and
    $window -match '\(uint\)msg == NavigateTaskListMessage' -and
    $window -match 'NavigateToPage\("tasks"\);\s*\r?\n\s*BringToFront\(\)' -and
    $window -match 'if \(WindowState == WindowState\.Minimized\)\s*\r?\n\s*WindowState = WindowState\.Normal;') ''
Report 'cs_window_pipe_navigate_command' (
    $window -match 'case "navigate":\s*\r?\n\s*NavigateToPage\(data\.Length > 1 \? data\[1\] : ""\);') ''
Report 'deep_link_message_name_matches_between_ahk_and_cs' (
    $deepLink -match 'SettingsDeepLinkMessageName\(\)\s*=>\s*"SmartZip\.NavigateTaskList"' -and
    $window -match 'NavigateTaskListMessageName = "SmartZip\.NavigateTaskList"') ''

# ---------- 3) 下载监视通知点击通道与隐藏通知宿主 ----------
Report 'main_routes_watch_notify_host_before_ini' (
    $main -match '#Include\s+modules\\WatchNotifyHost\.ahk' -and
    $main -match 'A_Args\[1\] = "--watch-notify"\s*\r?\n\{\s*\r?\n\s*WatchNotificationHost\(A_Args\[2\]\)' -and
    $main.IndexOf('--watch-notify') -lt $main.IndexOf('ini.Init(')) ''
Report 'watch_registers_tray_callback_message' (
    $watch -match 'OnMessage\(0x404,\s*WatchTrayMessage\)' -and
    $notifyHost -match 'OnMessage\(0x404,\s*WatchTrayMessage\)') ''
Report 'watch_tray_callback_checks_balloon_user_click_only' (
    $notifyHost -match 'WatchTrayMessage\(wParam, lParam, msg, hwnd\)' -and
    $notifyHost -match 'if hwnd != A_ScriptHwnd' -and
    $notifyHost -match 'if WatchTrayClickIsUserClick\(lParam\)' -and
    $notifyHost -match 'WatchOpenTaskListSettings\(\)') ''
Report 'watch_click_opens_task_list_via_deeplink_even_without_ctx' (
    $notifyHost -match 'WatchOpenTaskListSettings\(\)\s*\r?\n\{' -and
    $notifyHost -match 'AllowSetForegroundWindow' -and
    $notifyHost -match 'SettingsDeepLinkTaskListArg\(\)' -and
    $notifyHost -match 'SelfExecutableCommand\(\)') ''
Report 'watch_notify_entry_keeps_title_text_switch_and_silence' (
    $deepLink -match 'WatchTrayClickIsUserClick\(lParam\)' -and
    $deepLink -match 'Integer\(lParam\) = 0x405' -and
    $watchState -match 'WatchTrayTip\(text, title := "SmartZip 下载监视"\)\s*\r?\n\{' -and
    $watchState -match 'if EnvGet\("SMARTZIP_WATCH_TEST_SILENCE"\) = "1"\s*\r?\n\s*return' -and
    $watchState -match 'if WatchNotifyPublish\(title, text\)\s*\r?\n\s*return\s*\r?\n\s*TrayTip\(text, title, 1\)') ''
Report 'watch_notify_host_hidden_icon_and_queue' (
    $notifyHost -match 'Shell_NotifyIconW' -and
    $notifyHost -match 'NIS_HIDDEN' -and
    $notifyHost -match 'WatchNotifyPublish\(title, text\)' -and
    $notifyHost -match 'WatchNotifyEnsureHost\(queueDir\)' -and
    $notifyHost -match 'WatchNotifyHostRunning\(queueDir\)' -and
    $notifyHost -match 'watchNotifyHostMutex' -and
    $notifyHost -match '\.smartzip_updating') ''
Report 'watch_notify_host_persists_for_click_after_watcher_exit' (
    $notifyHost -match 'WatchNotificationHost\(queueDir\)' -and
    $notifyHost -match 'WatchNotifyHostShow\(title, body\)' -and
    $notifyHost -notmatch 'Cleanup\(\)' -and
    $notifyHost -match 'NIM_MODIFY' -and
    $notifyHost -match 'NIIF_INFO') ''
Report 'watch_notify_switches_unchanged' (
    $watch -match 'WatchNotifyEnabled\("watchNotifyExtractStart"\)' -and
    $watch -match 'WatchNotifyEnabled\("watchNotifyExtractDone"\)' -and
    $watch -match '开始解压：' -and $watch -match '解压完成：' -and $watch -match '复制完成：') ''

Report 'package_has_tray_deeplink_markers' (
    (Test-Path -LiteralPath (Join-Path $packagePath 'SmartZip.exe')) -and
    (Test-Path -LiteralPath (Join-Path $packagePath 'SmartZip.Settings.exe'))
) ("package=" + $packagePath)

if ($script:failed -gt 0) { exit 1 }
exit 0
