# 4.15.55 设置窗口深链与下载监视通知点击 UI 回归（VM SmartZipTest11 交互桌面，合成夹具/隔离目录）：
# 1) 未打开设置时 SmartZip.exe --task-list 直接打开设置到「任务日志 → 任务列表」，首帧即任务列表（不闪主页）；
# 2) 已打开设置（含最小化/在其它页）时 --task-list 置前/恢复并切到任务列表，只保留一个设置窗口/进程；
# 3) 正常无参数启动仍默认主页（不改动其它入口）；
# 4) 下载监视通知由隐藏宿主显示并保留原文案；真实点击通知中心卡片（开始解压/解压完成/复制完成同通道）
#    打开设置到任务列表；watcher 退出后点击通知仍可打开；watcher 未运行时 --task-list 同样可用；
# 5) SMARTZIP_WATCH_TEST_SILENCE=1 仍不弹通知、不启动通知宿主。
param(
    [Parameter(Mandatory)][string]$Package,
    [string]$OutDir = ''
)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'isolate-test-env.ps1')
$null = Initialize-TestIsolation -Name 'test-settings-deeplink-ui'
$env:SMARTZIP_TEST_PERMANENT_DELETE = '1'
try { [Console]::OutputEncoding = [Text.Encoding]::UTF8 } catch { }
$packagePath = (Resolve-Path -LiteralPath $Package).Path
if (!$OutDir) { $OutDir = Join-Path ([IO.Path]::GetTempPath()) ('sz-deeplink-ui-' + [guid]::NewGuid().ToString('N')) }
$OutDir = [IO.Path]::GetFullPath($OutDir)
if (Test-Path -LiteralPath $OutDir) { Remove-Item -LiteralPath $OutDir -Recurse -Force }
New-Item -ItemType Directory -Path $OutDir -Force | Out-Null
$shots = Join-Path $OutDir 'shots'
New-Item -ItemType Directory -Path $shots -Force | Out-Null
$logLines = New-Object System.Collections.Generic.List[string]
$script:failed = 0
function Log([string]$message) { $logLines.Add($message); Write-Output $message }
function Report([string]$name, [bool]$ok, [string]$detail) {
    $tag = if ($ok) { 'PASS' } else { 'FAIL' }
    Log ("CASE|$name|" + $tag + "|$detail")
    if (!$ok) { $script:failed++ }
}

$ws = Join-Path $OutDir 'workspace'
New-Item -ItemType Directory -Path $ws -Force | Out-Null
Copy-Item -LiteralPath (Join-Path $packagePath 'SmartZip.exe') (Join-Path $ws 'SmartZip.exe') -Force
Copy-Item -LiteralPath (Join-Path $packagePath 'SmartZip.Settings.exe') (Join-Path $ws 'SmartZip.Settings.exe') -Force
if (Test-Path -LiteralPath (Join-Path $packagePath 'ico.ico')) { Copy-Item -LiteralPath (Join-Path $packagePath 'ico.ico') (Join-Path $ws 'ico.ico') -Force }
if (Test-Path -LiteralPath (Join-Path $packagePath '7-zip')) { Copy-Item -LiteralPath (Join-Path $packagePath '7-zip') (Join-Path $ws '7-zip') -Recurse -Force }
$exe = Join-Path $ws 'SmartZip.exe'
$settingsExe = Join-Path $ws 'SmartZip.Settings.exe'
$iniPath = Join-Path $ws 'SmartZip.ini'
$sz7 = Join-Path $ws '7-zip\7z.exe'
$enc = New-Object System.Text.UTF8Encoding($false)

Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes, WindowsBase, System.Drawing, System.Windows.Forms
Add-Type @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Text;
public static class SzDeepLinkUiNative {
    public delegate bool EnumProc(IntPtr h, IntPtr l);
    [DllImport("user32.dll")] static extern bool EnumWindows(EnumProc p, IntPtr l);
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
    [DllImport("user32.dll", CharSet=CharSet.Unicode)] static extern int GetWindowText(IntPtr h, StringBuilder b, int n);
    [DllImport("user32.dll", CharSet=CharSet.Unicode)] static extern int GetClassName(IntPtr h, StringBuilder b, int n);
    [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
    [DllImport("user32.dll")] public static extern bool IsIconic(IntPtr h);
    [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int n);
    [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] public static extern bool SetCursorPos(int x, int y);
    [DllImport("user32.dll")] public static extern void mouse_event(uint flags, uint dx, uint dy, uint data, UIntPtr extra);
    [DllImport("user32.dll")] public static extern void keybd_event(byte vk, byte scan, uint flags, UIntPtr extra);
    [DllImport("kernel32.dll")] public static extern IntPtr GetConsoleWindow();
    public static IntPtr FindWindow(uint targetPid, string title, bool visibleOnly) {
        IntPtr found = IntPtr.Zero;
        EnumWindows((h, l) => {
            uint pid; GetWindowThreadProcessId(h, out pid);
            if (pid != targetPid) return true;
            if (visibleOnly && !IsWindowVisible(h)) return true;
            var sb = new StringBuilder(512); GetWindowText(h, sb, 512);
            if (title.Length == 0 || sb.ToString() == title) { found = h; return false; }
            return true;
        }, IntPtr.Zero);
        return found;
    }
    public static IntPtr FindByClass(uint targetPid, string cls) {
        IntPtr found = IntPtr.Zero;
        EnumWindows((h, l) => {
            uint pid; GetWindowThreadProcessId(h, out pid);
            if (pid != targetPid) return true;
            var sb = new StringBuilder(128); GetClassName(h, sb, 128);
            if (sb.ToString() == cls) { found = h; return false; }
            return true;
        }, IntPtr.Zero);
        return found;
    }
    public static void ClickAt(int x, int y) {
        SetCursorPos(x, y);
        System.Threading.Thread.Sleep(140);
        mouse_event(0x0002, 0, 0, 0, UIntPtr.Zero);
        System.Threading.Thread.Sleep(70);
        mouse_event(0x0004, 0, 0, 0, UIntPtr.Zero);
    }
    public static void OpenActionCenter() {
        keybd_event(0x5B, 0, 0, UIntPtr.Zero);
        System.Threading.Thread.Sleep(80);
        keybd_event(0x4E, 0, 0, UIntPtr.Zero);
        System.Threading.Thread.Sleep(80);
        keybd_event(0x4E, 0, 2, UIntPtr.Zero);
        System.Threading.Thread.Sleep(80);
        keybd_event(0x5B, 0, 2, UIntPtr.Zero);
    }
    public static void PressEsc() {
        keybd_event(0x1B, 0, 0, UIntPtr.Zero);
        System.Threading.Thread.Sleep(60);
        keybd_event(0x1B, 0, 2, UIntPtr.Zero);
    }
}
'@
[void][SzDeepLinkUiNative]::ShowWindow([SzDeepLinkUiNative]::GetConsoleWindow(), 0)

$types = [Windows.Automation.TreeScope]
$uia = [Windows.Automation.AutomationElement]
$invoke = [Windows.Automation.InvokePattern]::Pattern
$windowPattern = [Windows.Automation.WindowPattern]::Pattern
$expand = [Windows.Automation.ExpandCollapsePattern]::Pattern

function Read-Text([string]$path) {
    for ($attempt = 0; $attempt -lt 20; $attempt++) {
        if (!(Test-Path -LiteralPath $path)) { return '' }
        try {
            $share = [IO.FileShare]::ReadWrite -bor [IO.FileShare]::Delete
            $stream = [IO.File]::Open($path, [IO.FileMode]::Open, [IO.FileAccess]::Read, $share)
            try { $reader = New-Object IO.StreamReader($stream, [Text.Encoding]::UTF8); try { return $reader.ReadToEnd() } finally { $reader.Dispose() } }
            finally { $stream.Dispose() }
        } catch [IO.IOException] { Start-Sleep -Milliseconds 30 }
    }
    return ''
}
function Wait-Until([scriptblock]$probe, [int]$seconds) {
    $deadline = (Get-Date).AddSeconds($seconds)
    while ((Get-Date) -lt $deadline) {
        try { $v = & $probe; if ($v) { return $v } } catch { }
        Start-Sleep -Milliseconds 100
    }
    try { return & $probe } catch { return $false }
}
function Wait-Ui([scriptblock]$probe, [int]$seconds = 12) {
    $deadline = (Get-Date).AddSeconds($seconds)
    while ((Get-Date) -lt $deadline) {
        try { $r = & $probe; if ($r) { return $r } } catch [Windows.Automation.ElementNotAvailableException] { }
        Start-Sleep -Milliseconds 100
    }
    return $null
}
function Save-Desktop([string]$name) {
    $bounds = [Windows.Forms.Screen]::PrimaryScreen.Bounds
    $bitmap = [Drawing.Bitmap]::new($bounds.Width, $bounds.Height)
    $g = [Drawing.Graphics]::FromImage($bitmap)
    try { $g.CopyFromScreen(0, 0, 0, 0, $bounds.Size); $bitmap.Save((Join-Path $shots $name), [Drawing.Imaging.ImageFormat]::Png) } finally { $g.Dispose(); $bitmap.Dispose() }
}
function Find-ByName($parent, [string]$name, $controlType = $null) {
    if (!$parent) { return $null }
    $match = [Windows.Automation.PropertyCondition]::new($uia::NameProperty, $name)
    if ($controlType) { $match = [Windows.Automation.AndCondition]::new($match, [Windows.Automation.PropertyCondition]::new($uia::ControlTypeProperty, $controlType)) }
    try { $parent.FindFirst($types::Descendants, $match) } catch [Windows.Automation.ElementNotAvailableException] { $null }
}
function Get-SettingsProcesses {
    return @(Get-Process SmartZip.Settings -ErrorAction SilentlyContinue | Where-Object { try { $_.Path -eq $settingsExe } catch { $false } })
}
function Get-SettingsWindowInfo {
    foreach ($proc in (Get-SettingsProcesses)) {
        $hwnd = [SzDeepLinkUiNative]::FindWindow([uint32]$proc.Id, 'SmartZip 设置', $true)
        if ($hwnd -ne [IntPtr]::Zero) {
            $uiaWin = $null
            try { $uiaWin = $uia::FromHandle($hwnd) } catch { }
            return [pscustomobject]@{ Pid = $proc.Id; Hwnd = $hwnd; Element = $uiaWin }
        }
    }
    return $null
}
function Get-PageSignature($window) {
    if (!$window) { return '' }
    if (Find-ByName $window '搜索任务' ([Windows.Automation.ControlType]::Edit)) { return 'tasks' }
    if (Find-ByName $window '清空历史' ([Windows.Automation.ControlType]::Button)) { return 'tasks' }
    if (Find-ByName $window '导出配置' ([Windows.Automation.ControlType]::Button)) { return 'home' }
    if (Find-ByName $window '启用下载目录监视' ([Windows.Automation.ControlType]::CheckBox)) { return 'watch' }
    return ''
}
function Wait-Page([string]$expected, [int]$seconds = 12) {
    return Wait-Ui {
        $info = Get-SettingsWindowInfo
        if ($info -and $info.Element -and (Get-PageSignature $info.Element) -eq $expected) { return $info }
    } $seconds
}
function Wait-SettingsOpen([int]$seconds = 15) {
    return Wait-Ui {
        $info = Get-SettingsWindowInfo
        if ($info -and $info.Element) {
            $sig = Get-PageSignature $info.Element
            if ($sig) { return [pscustomobject]@{ Info = $info; Page = $sig } }
        }
    } $seconds
}
function Close-SettingsGraceful {
    $info = Get-SettingsWindowInfo
    if ($info -and $info.Element) { try { $info.Element.GetCurrentPattern($windowPattern).Close() } catch { } }
    $null = Wait-Until { (Get-SettingsProcesses).Count -eq 0 } 8
    Stop-AllWorkspaceProcesses
    Start-Sleep -Milliseconds 300
}
function Close-SettingsOnly {
    $info = Get-SettingsWindowInfo
    if ($info -and $info.Element) { try { $info.Element.GetCurrentPattern($windowPattern).Close() } catch { } }
    $null = Wait-Until { (Get-SettingsProcesses).Count -eq 0 } 8
    Get-Process SmartZip -ErrorAction SilentlyContinue | Where-Object { try { $_.Path -eq $exe } catch { $false } } | ForEach-Object {
        $cmd = ''
        try { $cmd = (Get-CimInstance Win32_Process -Filter ("ProcessId=" + $_.Id)).CommandLine } catch { }
        if ($cmd -notmatch '--watch(\s|$)' -and $cmd -notmatch '--watch-notify') { try { if (!$_.HasExited) { $_.Kill() } } catch { } }
    }
    Start-Sleep -Milliseconds 300
}
function Stop-AllWorkspaceProcesses {
    $prefix = $OutDir.TrimEnd('\') + '\'
    Get-Process SmartZip, SmartZip.Settings -ErrorAction SilentlyContinue | Where-Object {
        try { $_.Path -and ([IO.Path]::GetFullPath($_.Path)).StartsWith($prefix, [StringComparison]::OrdinalIgnoreCase) } catch { $false }
    } | ForEach-Object { try { if (!$_.HasExited) { $_.Kill() } } catch { } }
    Start-Sleep -Milliseconds 500
}
function Get-HelperProcesses {
    $out = @()
    try {
        $all = @(Get-CimInstance Win32_Process -Filter "Name='SmartZip.exe'" -ErrorAction Stop)
        foreach ($p in $all) {
            if ($p.CommandLine -and $p.CommandLine -match '--watch-notify') {
                $path = ''
                try { $path = $p.ExecutablePath } catch { }
                if (!$path) { try { $path = (Get-Process -Id $p.ProcessId -ErrorAction Stop).Path } catch { } }
                if ($path -and ([IO.Path]::GetFullPath($path)) -ieq $exe) { $out += $p }
            }
        }
    } catch { }
    return $out
}
function Get-WatchPid([string]$local) {
    $p = Join-Path $local 'SmartZip\watch.pid'
    if (!(Test-Path -LiteralPath $p)) { return 0 }
    try { return [int]((Read-Text $p).Trim()) } catch { return 0 }
}
function Write-WatchIni([string]$watchDir, [string]$local, [hashtable]$opts = @{}) {
    $dataDir = Join-Path $local 'SmartZip'
    New-Item -ItemType Directory -Force -Path $dataDir, $watchDir | Out-Null
    foreach ($name in @('watch.pid','watch.log','watch-state.txt','watch-mode.txt','watch-records.txt','watch-progress.txt','watch-pending-volumes.txt')) {
        Remove-Item -LiteralPath (Join-Path $dataDir $name) -Force -ErrorAction SilentlyContinue
    }
    $settings = @{
        watchEnabled = 1; watchAuto = 1; watchSilent = 1; resultNotify = 0; language = 'zh-CN'
        watchRecursive = 0; watchInterval = 3600; watchStable = 3; watchShowChain = 0
        watchNotifyEnabled = 1; watchNotifyStartup = 0; watchNotifyExtractStart = 1; watchNotifyExtractDone = 1
        delSource = 0; delWhenHasPass = 0; copyTo = 0; copyToDir = ''; delAfterCopy = 0; copyCancelCleanup = 1
        openFolderAfter = 0; mojibakeFix = 0; winrarFallback = 0; bsdtarFallback = 0; extractPrecheck = 0
        nesting = 0; nestingMuilt = 0; extractToSameNameFolder = 0; autoUpdate = 0; passProbe = 1
        logLevel = 5; cmdLog = 0; embeddedAuto = 1; addDir2Pass = 0; dynamicPassSort = 1; autoAddPass = 0
        appearance = 'light'
    }
    foreach ($key in $opts.Keys) { $settings[$key] = $opts[$key] }
    $lines = @('[set]', ('zipDir=' + (Join-Path $ws '7-zip')), 'icon=')
    foreach ($key in @('autoUpdate','resultNotify','openFolderAfter','mojibakeFix','winrarFallback','bsdtarFallback','extractPrecheck',
        'delSource','delWhenHasPass','copyTo','copyToDir','delAfterCopy','copyCancelCleanup','nesting','nestingMuilt','extractToSameNameFolder',
        'logLevel','cmdLog','passProbe','embeddedAuto','watchEnabled','watchAuto','watchSilent','watchRecursive','watchInterval','watchStable',
        'watchShowChain','watchNotifyEnabled','watchNotifyStartup','watchNotifyExtractStart','watchNotifyExtractDone','language','appearance',
        'addDir2Pass','dynamicPassSort','autoAddPass')) {
        $lines += ($key + '=' + $settings[$key])
    }
    $text = ($lines -join "`r`n") + "`r`n`r`n[watchDirs]`r`n1=" + $watchDir + "`r`n"
    [IO.File]::WriteAllText($iniPath, $text, $enc)
}
function Start-SmartZipAt([string]$local, [string[]]$arguments = @()) {
    $old = $env:LOCALAPPDATA
    $env:LOCALAPPDATA = $local
    try {
        if ($arguments -and $arguments.Count -gt 0) {
            return Start-Process -FilePath $exe -ArgumentList $arguments -WorkingDirectory $ws -PassThru -WindowStyle Hidden
        }
        return Start-Process -FilePath $exe -WorkingDirectory $ws -PassThru -WindowStyle Hidden
    } finally { $env:LOCALAPPDATA = $old }
}
function Write-PlainIni([string]$appearance = 'light') {
    $lines = @(
        '[set]',
        ('zipDir=' + (Join-Path $ws '7-zip')),
        'autoUpdate=0', 'resultNotify=0', 'openFolderAfter=0', 'mojibakeFix=0', 'winrarFallback=0', 'bsdtarFallback=0',
        'extractPrecheck=0', 'delSource=0', 'delWhenHasPass=0', 'delIntermediate=1', 'copyTo=0', 'watchEnabled=0',
        'logLevel=0', 'cmdLog=0', 'embeddedAuto=1', 'passProbe=1', ('appearance=' + $appearance)
    ) -join "`r`n"
    [IO.File]::WriteAllText($iniPath, $lines + "`r`n", $enc)
}
function New-ZipFixture([string]$stage, [string]$name) {
    New-Item -ItemType Directory -Force -Path $stage | Out-Null
    $payload = Join-Path $stage 'payload'
    New-Item -ItemType Directory -Force -Path $payload | Out-Null
    Set-Content -LiteralPath (Join-Path $payload 'hello.txt') -Value 'deeplink-ui-fixture' -Encoding ASCII
    $zip = Join-Path $stage $name
    Push-Location $payload
    try { & $sz7 a -tzip $zip 'hello.txt' | Out-Null } finally { Pop-Location }
    return $zip
}
function Invoke-ActionCenterClickForNewest([string]$tag = '') {
    [SzDeepLinkUiNative]::PressEsc()
    Start-Sleep -Milliseconds 250
    [SzDeepLinkUiNative]::OpenActionCenter()
    Start-Sleep -Milliseconds 1400
    $bounds = [Windows.Forms.Screen]::PrimaryScreen.Bounds
    # Win11 通知中心卡片起始于右侧栏顶部；最新通知在最上方卡片。
    [SzDeepLinkUiNative]::ClickAt($bounds.Width - 185, 140)
    Start-Sleep -Milliseconds 400
    [SzDeepLinkUiNative]::PressEsc()
}
function Clear-ActionCenter([string]$tag = '') {
    [SzDeepLinkUiNative]::PressEsc()
    Start-Sleep -Milliseconds 200
    [SzDeepLinkUiNative]::OpenActionCenter()
    Start-Sleep -Milliseconds 1200
    $bounds = [Windows.Forms.Screen]::PrimaryScreen.Bounds
    # 「全部清除」按钮在通知中心右上角；清掉历史测试通知，避免旧卡片占位干扰截图/点击。
    [SzDeepLinkUiNative]::ClickAt($bounds.Width - 85, 36)
    Start-Sleep -Milliseconds 700
    if ($tag) { Save-Desktop ("center-cleared-" + $tag + ".png") }
    [SzDeepLinkUiNative]::PressEsc()
    Start-Sleep -Milliseconds 250
}

# 隔离并暂停真实监视（测试结束由 watchdog 恢复）
. (Join-Path $PSScriptRoot 'watch-test-session.ps1')
Start-SmartZipWatchTestSession -AllowNotifications
$caseRoot = Join-Path $OutDir 'cases'
New-Item -ItemType Directory -Force -Path $caseRoot | Out-Null

try {
    # ============ 1) 未打开设置时 --task-list 首帧直达任务列表 ============
    try {
        Stop-AllWorkspaceProcesses
        Write-PlainIni 'light'
        $local1 = Join-Path $caseRoot 'case1\localappdata'
        New-Item -ItemType Directory -Force -Path $local1 | Out-Null
        $env:LOCALAPPDATA = $local1
        $launch = Start-Process -FilePath $exe -ArgumentList '--task-list' -WorkingDirectory $ws -PassThru -WindowStyle Hidden
        $observed = New-Object System.Collections.Generic.List[string]
        $first = ''
        $deadline = (Get-Date).AddSeconds(15)
        while ((Get-Date) -lt $deadline) {
            $info = Get-SettingsWindowInfo
            if ($info -and $info.Element) {
                $sig = ''
                try { $sig = Get-PageSignature $info.Element } catch { }
                if ($sig) {
                    if ($observed.Count -eq 0 -or $observed[$observed.Count - 1] -ne $sig) { $observed.Add($sig) }
                    if (!$first) { $first = $sig }
                    if ($sig -eq 'tasks') {
                        Start-Sleep -Milliseconds 350
                        break
                    }
                }
            }
            Start-Sleep -Milliseconds 25
        }
        $tasksWait = Wait-Page 'tasks' 10
        $settingsCount = @(Get-SettingsProcesses).Count
        $winCount = 0
        foreach ($p in (Get-SettingsProcesses)) { if ([SzDeepLinkUiNative]::FindWindow([uint32]$p.Id, 'SmartZip 设置', $true) -ne [IntPtr]::Zero) { $winCount++ } }
        Save-Desktop 'case1-deeplink-first-frame.png'
        $ok = $first -eq 'tasks' -and ($observed -notcontains 'home') -and [bool]$tasksWait -and $settingsCount -eq 1 -and $winCount -eq 1
        Report 'deeplink_fresh_open_first_frame_tasks' ([bool]$ok) ("first=$first observed=[" + ($observed -join ',') + "] settingsProcs=$settingsCount windows=$winCount")
        Close-SettingsGraceful
    } catch { Report 'deeplink_fresh_open_first_frame_tasks' $false $_.Exception.Message; Stop-AllWorkspaceProcesses }

    # ============ 2) 正常启动仍默认主页；已打开（最小化/其它页）时 --task-list 置前恢复切页且不重复窗口 ============
    try {
        Stop-AllWorkspaceProcesses
        Write-PlainIni 'light'
        $local2 = Join-Path $caseRoot 'case2\localappdata'
        New-Item -ItemType Directory -Force -Path $local2 | Out-Null
        $env:LOCALAPPDATA = $local2
        $normal = Start-SmartZipAt $local2
        $openInfo = Wait-SettingsOpen 15
        $homePage = if ($openInfo) { $openInfo.Page } else { 'missing' }
        $winInfo = if ($openInfo) { $openInfo.Info } else { Get-SettingsWindowInfo }
        $hwnd = if ($winInfo) { $winInfo.Hwnd } else { [IntPtr]::Zero }

        # 最小化后运行 --task-list
        [void][SzDeepLinkUiNative]::ShowWindow($hwnd, 6)
        Start-Sleep -Milliseconds 500
        $wasMinimized = [SzDeepLinkUiNative]::IsIconic($hwnd)
        $pidBefore = @(Get-SettingsProcesses | ForEach-Object { $_.Id })
        $hostBefore = @(Get-Process SmartZip -ErrorAction SilentlyContinue | Where-Object { try { $_.Path -eq $exe } catch { $false } } | ForEach-Object { $_.Id })
        $deep = Start-SmartZipAt $local2 @('--task-list')
        $deepExited = $deep.WaitForExit(8000)
        $deepExit = if ($deepExited) { $deep.ExitCode } else { 'timeout' }
        $tasksInfo = Wait-Page 'tasks' 10
        Start-Sleep -Milliseconds 400
        $restored = -not [SzDeepLinkUiNative]::IsIconic($hwnd) -and [SzDeepLinkUiNative]::IsWindowVisible($hwnd)
        $fg = [SzDeepLinkUiNative]::GetForegroundWindow()
        $fgOk = ($fg -eq $hwnd)
        $settingsCount = @(Get-SettingsProcesses).Count
        $afterPids = @(Get-SettingsProcesses | ForEach-Object { $_.Id })
        $sameSettingsProc = ($afterPids.Count -eq 1) -and ($pidBefore.Count -eq 1) -and ($afterPids[0] -eq $pidBefore[0])
        $hostAfter = @(Get-Process SmartZip -ErrorAction SilentlyContinue | Where-Object { try { $_.Path -eq $exe } catch { $false } } | ForEach-Object { $_.Id })
        $singleHost = ($hostAfter.Count -eq 1) -and ($hostAfter[0] -eq $normal.Id)
        Save-Desktop 'case2-minimized-restored-tasks.png'
        Report 'deeplink_existing_minimized_restore_switch_single_window' ([bool]($homePage -eq 'home' -and $wasMinimized -and $deepExited -and $deepExit -eq 0 -and [bool]$tasksInfo -and $restored -and $settingsCount -eq 1 -and $sameSettingsProc -and $singleHost)) (
            "normalStartPage=$homePage minimized=$wasMinimized deepExited=$deepExited exit=$deepExit tasks=$([bool]$tasksInfo) restored=$restored fg=$fgOk settingsProcs=$settingsCount sameProc=$sameSettingsProc singleHost=$singleHost")

        # 切到「监听文件」后再由 --task-list 切回任务列表
        $groupExp = Wait-Ui { Find-ByName $winInfo.Element '文件处理' ([Windows.Automation.ControlType]::Expander) } 8
        if ($groupExp) { try { if ($groupExp.GetCurrentPattern($expand).Current.ExpandCollapseState -eq [Windows.Automation.ExpandCollapseState]::Collapsed) { $groupExp.GetCurrentPattern($expand).Expand() } } catch { } }
        Start-Sleep -Milliseconds 250
        $pageBtn = Wait-Ui { Find-ByName $winInfo.Element '监听文件' ([Windows.Automation.ControlType]::Button) } 8
        if ($pageBtn) { try { $pageBtn.GetCurrentPattern($invoke).Invoke() } catch { } }
        $watchPage = Wait-Page 'watch' 8
        $deep2 = Start-SmartZipAt $local2 @('--task-list')
        $deep2Exited = $deep2.WaitForExit(8000)
        $backTasks = Wait-Page 'tasks' 10
        $settingsCount2 = @(Get-SettingsProcesses).Count
        Report 'deeplink_existing_other_page_switches_to_tasks' ([bool]($watchPage -and $deep2Exited -and [bool]$backTasks -and $settingsCount2 -eq 1)) (
            "watchPage=$([bool]$watchPage) exited=$deep2Exited tasks=$([bool]$backTasks) settingsProcs=$settingsCount2")
        Close-SettingsGraceful
    } catch { Report 'deeplink_existing_minimized_restore_switch_single_window' $false $_.Exception.Message; Stop-AllWorkspaceProcesses }

    # ============ 3) 通知点击真实链路：显示通知 -> 点击通知中心卡片打开任务列表 ============
    $watchLocal = Join-Path $caseRoot 'case3\localappdata'
    $watchDir = Join-Path $caseRoot 'case3\downloads'
    $destDir = Join-Path $caseRoot 'case3\copydest'
    $stage = Join-Path $caseRoot 'case3\stage'
    New-Item -ItemType Directory -Force -Path $destDir | Out-Null
    $fixture = New-ZipFixture $stage 'notifyclick.zip'
    try {
        Stop-AllWorkspaceProcesses
        Clear-ActionCenter 'before-case3'
        Write-WatchIni $watchDir $watchLocal @{ watchNotifyStartup = 1; watchNotifyExtractStart = 1; watchNotifyExtractDone = 1; copyTo = 1; copyToDir = $destDir; watchSilent = 1 }
        $wp = Start-SmartZipAt $watchLocal @('--watch')
        $watchPid = Wait-Until { $v = Get-WatchPid $watchLocal; if ($v -gt 0 -and (Get-Process -Id $v -ErrorAction SilentlyContinue)) { return $v } } 12
        $helper = Wait-Until { $h = @(Get-HelperProcesses); if ($h.Count -ge 1) { return $h } } 10
        $helperAlive = @(Get-HelperProcesses).Count -ge 1
        Start-Sleep -Milliseconds 800
        Copy-Item -LiteralPath $fixture (Join-Path $watchDir 'notifyclick.zip') -Force
        $recorded = Wait-Until { $t = Read-Text (Join-Path $watchLocal 'SmartZip\watch-records.txt'); if ($t -match 'notifyclick\.zip' -and $t -match '已解压') { return $true } } 30
        Start-Sleep -Milliseconds 1800
        $helperAliveAfter = @(Get-HelperProcesses).Count -ge 1
        Invoke-ActionCenterClickForNewest 'case3-running'
        $openedTasks = Wait-Page 'tasks' 12
        $settingsCount = @(Get-SettingsProcesses).Count
        $winCount = 0
        foreach ($p in (Get-SettingsProcesses)) { if ([SzDeepLinkUiNative]::FindWindow([uint32]$p.Id, 'SmartZip 设置', $true) -ne [IntPtr]::Zero) { $winCount++ } }
        Save-Desktop 'case3-after-notification-click.png'
        $okClick = [bool]($watchPid -and $helperAlive -and $recorded -and $helperAliveAfter -and [bool]$openedTasks -and $settingsCount -eq 1 -and $winCount -eq 1)
        Report 'notification_click_opens_settings_task_list' ([bool]$okClick) (
            "watchPid=$watchPid helper=$helperAlive helperAfter=$helperAliveAfter recorded=$recorded tasks=$([bool]$openedTasks) settingsProcs=$settingsCount windows=$winCount")
        Close-SettingsOnly
        Stop-AllWorkspaceProcesses
    } catch { Report 'notification_click_opens_settings_task_list' $false $_.Exception.Message; Stop-AllWorkspaceProcesses }

    # ============ 4) watcher 退出后点击旧通知仍能打开任务列表（独立全新通知，避免已点击卡片残留干扰） ============
    $exitLocal = Join-Path $caseRoot 'case4\localappdata'
    $exitDir = Join-Path $caseRoot 'case4\downloads'
    try {
        Stop-AllWorkspaceProcesses
        Clear-ActionCenter 'before-case4'
        Write-WatchIni $exitDir $exitLocal @{ watchNotifyStartup = 1; watchNotifyExtractStart = 0; watchNotifyExtractDone = 0; copyTo = 0; watchSilent = 1 }
        $wpExit = Start-SmartZipAt $exitLocal @('--watch')
        $exitWatchPid = Wait-Until { $v = Get-WatchPid $exitLocal; if ($v -gt 0 -and (Get-Process -Id $v -ErrorAction SilentlyContinue)) { return $v } } 12
        $helperExit = Wait-Until { $h = @(Get-HelperProcesses); if ($h.Count -ge 1) { return $h } } 10
        Start-Sleep -Milliseconds 1800
        if ($exitWatchPid -gt 0) { try { Stop-Process -Id $exitWatchPid -Force -ErrorAction SilentlyContinue } catch { } }
        try { if (!$wpExit.HasExited) { $wpExit.Kill() } } catch { }
        $watcherExited = Wait-Until { $exitWatchPid -gt 0 -and -not (Get-Process -Id $exitWatchPid -ErrorAction SilentlyContinue) } 8
        $helperStill = @(Get-HelperProcesses).Count -ge 1
        Start-Sleep -Milliseconds 700
        Invoke-ActionCenterClickForNewest 'case4-after-watcher-exit'
        $openedTasksAfterExit = Wait-Page 'tasks' 12
        $settingsCount2 = @(Get-SettingsProcesses).Count
        Save-Desktop 'case4-after-watcher-exit-click.png'
        $okAfterExit = [bool]($watcherExited -and $helperStill -and [bool]$openedTasksAfterExit -and $settingsCount2 -eq 1)
        Report 'notification_click_after_watcher_exit_opens_task_list' ([bool]$okAfterExit) (
            "watcherExited=$watcherExited helperStill=$helperStill tasks=$([bool]$openedTasksAfterExit) settingsProcs=$settingsCount2")
        Close-SettingsGraceful
    } catch { Report 'notification_click_after_watcher_exit_opens_task_list' $false $_.Exception.Message; Stop-AllWorkspaceProcesses }

    # ============ 5) watcher 未运行（无 watcher/宿主进程）时 --task-list 也能打开任务列表 ============
    try {
        Stop-AllWorkspaceProcesses
        [SzDeepLinkUiNative]::PressEsc()
        $noWatcher = @(Get-Process SmartZip -ErrorAction SilentlyContinue | Where-Object { try { $_.Path -eq $exe } catch { $false } }).Count -eq 0
        $deepNoWatcher = Start-SmartZipAt $watchLocal @('--task-list')
        $tasksNoWatcher = Wait-Page 'tasks' 12
        Report 'deeplink_without_watcher_running_opens_task_list' ([bool]($noWatcher -and [bool]$tasksNoWatcher)) (
            "noWatcherProcs=$noWatcher tasks=$([bool]$tasksNoWatcher)")
        Close-SettingsGraceful
    } catch { Report 'deeplink_without_watcher_running_opens_task_list' $false $_.Exception.Message; Stop-AllWorkspaceProcesses }

    # ============ 6) 测试静音仍不弹通知、不启动隐藏通知宿主 ============
    try {
        Stop-AllWorkspaceProcesses
        [SzDeepLinkUiNative]::PressEsc()
        $silentLocal = Join-Path $caseRoot 'case4\localappdata'
        $silentDir = Join-Path $caseRoot 'case4\downloads'
        Write-WatchIni $silentDir $silentLocal @{ watchNotifyStartup = 1; watchNotifyExtractStart = 1; watchNotifyExtractDone = 1 }
        $oldSilence = $env:SMARTZIP_WATCH_TEST_SILENCE
        $env:SMARTZIP_WATCH_TEST_SILENCE = '1'
        try {
            $wp2 = Start-SmartZipAt $silentLocal @('--watch')
            $silentPid = Wait-Until { $v = Get-WatchPid $silentLocal; if ($v -gt 0 -and (Get-Process -Id $v -ErrorAction SilentlyContinue)) { return $v } } 12
            Start-Sleep -Milliseconds 1800
            $helperCount = @(Get-HelperProcesses).Count
            if ($silentPid -gt 0) { try { Stop-Process -Id $silentPid -Force -ErrorAction SilentlyContinue } catch { } }
            try { if (!$wp2.HasExited) { $wp2.Kill() } } catch { }
            Report 'silent_env_still_suppresses_notifications_and_host' ([bool]($silentPid -and $helperCount -eq 0)) ("watchPid=$silentPid helperProcs=$helperCount")
        } finally {
            $env:SMARTZIP_WATCH_TEST_SILENCE = $oldSilence
        }
    } catch { Report 'silent_env_still_suppresses_notifications_and_host' $false $_.Exception.Message }
} catch {
    Report 'unexpected_error' $false $_.Exception.ToString()
} finally {
    try { [SzDeepLinkUiNative]::PressEsc() } catch { }
    try { Stop-AllWorkspaceProcesses } catch { }
    $resultPath = Join-Path $OutDir 'settings-deeplink-ui.log'
    $text = ($logLines -join "`r`n") + "`r`n"
    [IO.File]::WriteAllText($resultPath, $text, (New-Object Text.UTF8Encoding($true)))
}
if ($script:failed -gt 0) { exit 1 }
exit 0
