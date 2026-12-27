# Targeted interactive Win11 VM checks for item 318 (run with powershell -STA on SmartZipTest11):
# 1) Download-watch settings page has the "显示嵌套解压链路与进度" switch (default off), shows the live
#    progress text in the status line and the full chain in watch record details when on, hides both when
#    off, and toggling it does not restart the running watcher;
# 2) Nested 3-layer extraction with the switch on emits only start + extraction completed (+ copy completed
#    when copyTo=1) toasts, with the chain summary line appended and no per-layer toasts;
# 3) With the switch off the same extraction keeps the old notification bodies with no chain line.
# Uses synthetic fixtures and isolated LOCALAPPDATA/watch folders; never touches real downloads/vaults.
param(
    [Parameter(Mandatory)][string]$Package,
    [string]$OutDir = ''
)
$ErrorActionPreference = 'Stop'
# 统一隔离 LOCALAPPDATA/TEMP，测试不得写入真实用户预览缓存目录。
. (Join-Path $PSScriptRoot 'isolate-test-env.ps1')
$null = Initialize-TestIsolation -Name 'test-item318-watch-chain-ui'
# 测试夹具删除走永久删除，避免污染真实回收站（产品正常运行时无此变量）。
$env:SMARTZIP_TEST_PERMANENT_DELETE = '1'
try { [Console]::OutputEncoding = [Text.Encoding]::UTF8 } catch { }
$packagePath = (Resolve-Path -LiteralPath $Package).Path
if (!$OutDir) { $OutDir = Join-Path ([IO.Path]::GetTempPath()) ('sz-item318-ui-' + [guid]::NewGuid().ToString('N')) }
$OutDir = [IO.Path]::GetFullPath($OutDir)
if (Test-Path -LiteralPath $OutDir) { Remove-Item -LiteralPath $OutDir -Recurse -Force }
New-Item -ItemType Directory -Path $OutDir -Force | Out-Null
$shots = Join-Path $OutDir 'shots'; New-Item -ItemType Directory -Path $shots -Force | Out-Null
$script:failed = 0
function Log([string]$message) { Write-Output $message }
function Report([string]$name, [bool]$ok, [string]$detail) {
    Log ("CASE|$name|" + $(if ($ok) { 'PASS' } else { 'FAIL' }) + "|$detail")
    if (!$ok) { $script:failed++ }
}

Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes, WindowsBase, System.Drawing, System.Windows.Forms
Add-Type @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Text;
public static class SzItem318UiNative {
    public delegate bool EnumProc(IntPtr h, IntPtr l);
    [DllImport("user32.dll")] static extern bool EnumWindows(EnumProc p, IntPtr l);
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetWindowText(IntPtr h, StringBuilder b, int n);
    [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr h);
    [DllImport("user32.dll")] static extern bool PostMessage(IntPtr h, uint msg, IntPtr w, IntPtr l);
    [DllImport("user32.dll")] public static extern bool PrintWindow(IntPtr window, IntPtr context, uint flags);
    [DllImport("user32.dll")] public static extern bool MoveWindow(IntPtr window, int x, int y, int width, int height, bool repaint);
    public static IntPtr FindVisibleContaining(uint target, string part) {
        IntPtr found = IntPtr.Zero;
        EnumWindows((h, l) => {
            uint pid; GetWindowThreadProcessId(h, out pid);
            if (pid != target || !IsWindowVisible(h)) return true;
            var sb = new StringBuilder(512); GetWindowText(h, sb, sb.Capacity);
            if (sb.ToString().IndexOf(part, StringComparison.Ordinal) >= 0) { found = h; return false; }
            return true;
        }, IntPtr.Zero);
        return found;
    }
    public static bool CloseWindow(IntPtr window) {
        return window != IntPtr.Zero && PostMessage(window, 0x0010, IntPtr.Zero, IntPtr.Zero);
    }
}
'@
$types = [Windows.Automation.TreeScope]; $uia = [Windows.Automation.AutomationElement]
$invoke = [Windows.Automation.InvokePattern]::Pattern; $valuePattern = [Windows.Automation.ValuePattern]::Pattern
$expandPattern = [Windows.Automation.ExpandCollapsePattern]::Pattern; $togglePattern = [Windows.Automation.TogglePattern]::Pattern
$selectItemPattern = [Windows.Automation.SelectionItemPattern]::Pattern; $textPattern = [Windows.Automation.TextPattern]::Pattern
function Find-ByName($parent, [string]$name, $controlType = $null) {
    if (!$parent) { return }
    $match = [Windows.Automation.PropertyCondition]::new($uia::NameProperty, $name)
    if ($controlType) { $match = [Windows.Automation.AndCondition]::new($match, [Windows.Automation.PropertyCondition]::new($uia::ControlTypeProperty, $controlType)) }
    try { $parent.FindFirst($types::Descendants, $match) } catch [Windows.Automation.ElementNotAvailableException] { }
}
function Wait-Ui([scriptblock]$probe, [string]$message, [int]$seconds = 15) {
    $until = (Get-Date).AddSeconds($seconds)
    do {
        try { $result = & $probe; if ($result) { return $result } } catch [Windows.Automation.ElementNotAvailableException] { }
        Start-Sleep -Milliseconds 120
    } while ((Get-Date) -lt $until)
    throw $message
}
function Read-Window([string]$name) {
    foreach ($process in @(Get-Process SmartZip.Settings -ErrorAction SilentlyContinue | Where-Object { try { $_.Path -eq (Join-Path $ws 'SmartZip.Settings.exe') } catch { $false } })) {
        $match = [Windows.Automation.AndCondition]::new(
            [Windows.Automation.PropertyCondition]::new($uia::NameProperty, $name),
            [Windows.Automation.PropertyCondition]::new($uia::ProcessIdProperty, $process.Id),
            [Windows.Automation.PropertyCondition]::new($uia::ControlTypeProperty, [Windows.Automation.ControlType]::Window))
        try { $win = $uia::RootElement.FindFirst($types::Children, $match); if ($win) { return $win } } catch [Windows.Automation.ElementNotAvailableException] { }
    }
}
function Wait-Settings([string]$title = 'SmartZip 设置') {
    return Wait-Ui {
        $candidate = Read-Window $title
        if ($candidate) {
            $b = Find-ByName $candidate '主页' ([Windows.Automation.ControlType]::Button)
            if ($b) { return $candidate }
        }
    } 'settings window not ready' 20
}
function Select-Page($window, [string]$group, [string]$page) {
    if ($group) {
        $expander = Find-ByName $window $group ([Windows.Automation.ControlType]::Expander)
        if ($expander) {
            try {
                if ($expander.GetCurrentPattern($expandPattern).Current.ExpandCollapseState -eq [Windows.Automation.ExpandCollapseState]::Collapsed) {
                    $expander.GetCurrentPattern($expandPattern).Expand(); Start-Sleep -Milliseconds 150
                }
            } catch { }
        }
    }
    $button = Wait-Ui { $e = Find-ByName $window $page ([Windows.Automation.ControlType]::Button); if ($e -and $e.Current.IsEnabled) { $e } } "page button $page not found"
    $button.GetCurrentPattern($invoke).Invoke()
    Start-Sleep -Milliseconds 450
}
function Collect-Texts($window, [bool]$includeEdits = $false) {
    $out = New-Object System.Collections.Generic.List[string]
    foreach ($type in @([Windows.Automation.ControlType]::Text, [Windows.Automation.ControlType]::Document)) {
        try {
            $cond = [Windows.Automation.PropertyCondition]::new($uia::ControlTypeProperty, $type)
            foreach ($el in $window.FindAll($types::Descendants, $cond)) {
                try {
                    if ($type -eq [Windows.Automation.ControlType]::Document) {
                        try { $tp = $el.GetCurrentPattern($textPattern); $t = $tp.DocumentRange.GetText(-1); if ($t) { $out.Add($t) } } catch { }
                    } else {
                        $n = $el.Current.Name
                        if ($n) { $out.Add($n) }
                    }
                } catch { }
            }
        } catch { }
    }
    if ($includeEdits) {
        try {
            $cond = [Windows.Automation.PropertyCondition]::new($uia::ControlTypeProperty, [Windows.Automation.ControlType]::Edit)
            foreach ($el in $window.FindAll($types::Descendants, $cond)) {
                try {
                    if ($el.Current.IsEnabled) {
                        $v = $el.GetCurrentPattern($valuePattern).Current.Value
                        if ($v) { $out.Add($v) }
                    }
                } catch { }
            }
        } catch { }
    }
    return $out
}
function Select-FirstGridRow($window) {
    try {
        $grid = $window.FindFirst($types::Descendants, [Windows.Automation.PropertyCondition]::new($uia::ControlTypeProperty, [Windows.Automation.ControlType]::DataGrid))
        if (!$grid) { return $false }
        $rowCond = [Windows.Automation.PropertyCondition]::new($uia::ControlTypeProperty, [Windows.Automation.ControlType]::DataItem)
        $row = $grid.FindFirst($types::Descendants, $rowCond)
        if ($row) { try { $row.GetCurrentPattern($selectItemPattern).Select(); Start-Sleep -Milliseconds 700; return $true } catch { } }
    } catch { }
    return $false
}
function Save-Window($window, [string]$name) {
    $rect = $window.Current.BoundingRectangle
    $bitmap = [Drawing.Bitmap]::new([Math]::Max(1, [int]$rect.Width), [Math]::Max(1, [int]$rect.Height))
    $graphics = [Drawing.Graphics]::FromImage($bitmap)
    try {
        $ctx = $graphics.GetHdc()
        try { if (![SzItem318UiNative]::PrintWindow([IntPtr]$window.Current.NativeWindowHandle, $ctx, 2)) { throw "capture failed $name" } } finally { $graphics.ReleaseHdc($ctx) }
        $bitmap.Save((Join-Path $shots $name), [Drawing.Imaging.ImageFormat]::Png)
    } finally { $graphics.Dispose(); $bitmap.Dispose() }
}
function Save-Desktop([string]$name) {
    $bounds = [Windows.Forms.Screen]::PrimaryScreen.Bounds
    $bitmap = [Drawing.Bitmap]::new($bounds.Width, $bounds.Height)
    $graphics = [Drawing.Graphics]::FromImage($bitmap)
    try { $graphics.CopyFromScreen(0, 0, 0, 0, $bounds.Size); $bitmap.Save((Join-Path $shots $name), [Drawing.Imaging.ImageFormat]::Png) }
    finally { $graphics.Dispose(); $bitmap.Dispose() }
}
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
        try { $value = & $probe; if ($value) { return $value } } catch { }
        Start-Sleep -Milliseconds 100
    }
    try { return & $probe } catch { return $false }
}

# ---------- Real toast reader (UserNotificationListener) ----------
Add-Type -AssemblyName System.Runtime.WindowsRuntime
$script:extType = [System.WindowsRuntimeSystemExtensions]
$listenerType = [Windows.UI.Notifications.Management.UserNotificationListener, Windows.UI.Notifications.Management, ContentType=WindowsRuntime]
$script:listener = $listenerType::Current
$script:asTaskOp = $script:extType.GetMethods() | Where-Object {
    $_.Name -eq 'AsTask' -and $_.IsGenericMethod -and $_.GetParameters().Count -eq 1 -and
    $_.GetParameters()[0].ParameterType.Name -eq 'IAsyncOperation`1'
} | Select-Object -First 1
function Get-ToastAccess() {
    $task = $script:asTaskOp.MakeGenericMethod([Windows.UI.Notifications.Management.UserNotificationListenerAccessStatus]).Invoke($null, @($script:listener.RequestAccessAsync()))
    if (!$task.Wait(5000)) { throw '通知访问申请超时' }
    return [string]$task.Result
}
function Get-AllToastNotifications {
    $op = $script:listener.GetNotificationsAsync([Windows.UI.Notifications.NotificationKinds]::Toast)
    $task = $script:asTaskOp.MakeGenericMethod([System.Collections.Generic.IReadOnlyList[Windows.UI.Notifications.UserNotification]]).Invoke($null, @($op))
    if (!$task.Wait(5000)) { return @() }
    $items = @()
    foreach ($n in $task.Result) {
        $app = ''
        try { $app = $n.AppInfo.DisplayInfo.DisplayName } catch { }
        $texts = @()
        try {
            $binding = $n.Notification.Visual.GetBinding([Windows.UI.Notifications.KnownNotificationBindings]::ToastGeneric)
            if ($binding) {
                foreach ($textElement in $binding.GetTextElements()) { if ($textElement.Text) { $texts += $textElement.Text } }
            }
        } catch { }
        $title = if ($texts.Count -gt 0) { $texts[0] } else { '' }
        $body = if ($texts.Count -gt 1) { ($texts[1..($texts.Count - 1)] -join "`n") } else { '' }
        $items += [pscustomobject]@{ Id = [string]$n.Id; App = $app; Title = $title; Body = $body }
    }
    return $items
}
function Get-SmartZipNotifications {
    return @(Get-AllToastNotifications | Where-Object { $_.Title -eq 'SmartZip 下载监视' -or $_.Title -eq 'SmartZip Download Watch' -or $_.App -match '7-zip|SmartZip' })
}
function Get-Ids($items) { return @($items | ForEach-Object { $_.Id }) }
function Get-NewSmartZipNotifications($beforeIds) {
    return @(Get-SmartZipNotifications | Where-Object { $beforeIds -notcontains $_.Id })
}
function Wait-NewSmartZipNotifications($beforeIds, [int]$minCount, [int]$seconds) {
    $deadline = (Get-Date).AddSeconds($seconds)
    do {
        $new = @(Get-NewSmartZipNotifications $beforeIds)
        if ($new.Count -ge $minCount) { Start-Sleep -Milliseconds 500; return @(Get-NewSmartZipNotifications $beforeIds) }
        Start-Sleep -Milliseconds 150
    } while ((Get-Date) -lt $deadline)
    Start-Sleep -Milliseconds 500
    return @(Get-NewSmartZipNotifications $beforeIds)
}
function Format-NotifList($items) {
    return @($items | ForEach-Object { "[" + $_.Title + " | " + ($_.Body -replace "`r?`n", ' / ') + "]" }) -join '; '
}

# ---------- Isolated workspace ----------
$ws = Join-Path $OutDir 'workspace'
New-Item -ItemType Directory -Path $ws -Force | Out-Null
foreach ($n in @('SmartZip.exe','SmartZip.Settings.exe','ico.ico','SmartZip-Agent.md')) {
    $src = Join-Path $packagePath $n
    if (Test-Path -LiteralPath $src) { Copy-Item -LiteralPath $src (Join-Path $ws $n) -Force }
}
Copy-Item -LiteralPath (Join-Path $packagePath '7-zip') (Join-Path $ws '7-zip') -Recurse -Force
$exe = Join-Path $ws 'SmartZip.exe'
$sz7 = Join-Path $ws '7-zip\7z.exe'
$enc = New-Object System.Text.UTF8Encoding($false)
$suffix = '.解压中'
$env:LOCALAPPDATA = Join-Path $OutDir 'localappdata-main'
New-Item -ItemType Directory -Path $env:LOCALAPPDATA -Force | Out-Null
. (Join-Path $PSScriptRoot 'watch-test-session.ps1'); Start-SmartZipWatchTestSession -AllowNotifications

function New-NestedFixture([string]$stage, [string]$baseName, [string]$leafContent) {
    $dir = Join-Path $stage $baseName
    New-Item -ItemType Directory -Path $dir -Force | Out-Null
    $leaf = Join-Path $dir 'leaf.txt'
    Set-Content -LiteralPath $leaf -Value $leafContent -Encoding ASCII
    Push-Location $dir
    try {
        & $sz7 a -tzip (Join-Path $dir 'c.zip') 'leaf.txt' | Out-Null
        & $sz7 a -tzip (Join-Path $dir 'b.zip') 'c.zip' | Out-Null
        & $sz7 a -tzip (Join-Path $dir ($baseName + '.zip')) 'b.zip' | Out-Null
    } finally { Pop-Location }
    return [pscustomobject]@{ Outer = (Join-Path $dir ($baseName + '.zip')); C = (Join-Path $dir 'c.zip'); B = (Join-Path $dir 'b.zip') }
}
function Write-WatchIniAt([string]$path, [string]$watchDir, [hashtable]$opts = @{}) {
    $settings = @{
        watchEnabled = 1; watchAuto = 1; watchSilent = 1; resultNotify = 0; language = 'zh-CN'
        watchRecursive = 0; watchInterval = 3600; watchStable = 3; watchShowChain = 0
        watchNotifyStartup = 0; watchNotifyExtractStart = 1; watchNotifyExtractDone = 1
        delSource = 0; delWhenHasPass = 0; copyTo = 0; copyToDir = ''; delAfterCopy = 0; copyCancelCleanup = 1
        openFolderAfter = 0; mojibakeFix = 0; winrarFallback = 0; bsdtarFallback = 0; extractPrecheck = 0
        nesting = 1; nestingMuilt = 0; extractToSameNameFolder = 0; autoUpdate = 0; passProbe = 1
        logLevel = 5; cmdLog = 0; embeddedAuto = 1; addDir2Pass = 0; dynamicPassSort = 1; autoAddPass = 0; appearance = 'light'
    }
    foreach ($key in $opts.Keys) { $settings[$key] = $opts[$key] }
    $lines = @('[set]', ('zipDir=' + (Join-Path $ws '7-zip')))
    foreach ($key in @('autoUpdate','resultNotify','openFolderAfter','mojibakeFix','winrarFallback','bsdtarFallback','extractPrecheck',
        'delSource','delWhenHasPass','copyTo','copyToDir','delAfterCopy','copyCancelCleanup','nesting','nestingMuilt','extractToSameNameFolder',
        'logLevel','cmdLog','passProbe','embeddedAuto','watchEnabled','watchAuto','watchSilent','watchRecursive','watchInterval','watchStable',
        'watchShowChain','watchNotifyStartup','watchNotifyExtractStart','watchNotifyExtractDone','language','appearance','addDir2Pass','dynamicPassSort','autoAddPass')) {
        $lines += ($key + '=' + $settings[$key])
    }
    $lines += 'icon='
    $text = ($lines -join "`r`n") + "`r`n`r`n[watchDirs]`r`n1=" + $watchDir + "`r`n"
    [IO.File]::WriteAllText($path, $text, $enc)
}
function Stop-WatcherSafe($proc, [string]$local) {
    if ($proc -and !$proc.HasExited) { try { $proc.Kill(); $proc.WaitForExit(3000) | Out-Null } catch { } }
    try {
        $pidPath = Join-Path $local 'SmartZip\watch.pid'
        if (Test-Path -LiteralPath $pidPath) {
            $value = [int]((Read-Text $pidPath).Trim())
            if ($value -gt 0) { Stop-Process -Id $value -Force -ErrorAction SilentlyContinue }
        }
    } catch { }
    Start-Sleep -Milliseconds 200
}
function Start-WatcherAt([string]$local) {
    $oldLocal = $env:LOCALAPPDATA
    $env:LOCALAPPDATA = $local
    try { return Start-Process -FilePath $exe -ArgumentList '--watch' -WorkingDirectory $ws -PassThru -WindowStyle Hidden }
    finally { $env:LOCALAPPDATA = $oldLocal }
}
function Clear-WatchData([string]$local) {
    foreach ($name in @('watch.pid','watch.log','watch-state.txt','watch-mode.txt','watch-records.txt','watch-progress.txt')) {
        Remove-Item -LiteralPath (Join-Path $local ('SmartZip\' + $name)) -Force -ErrorAction SilentlyContinue
    }
}
function Get-ChainRecords([string]$local, [string]$name) {
    $text = Read-Text (Join-Path $local 'SmartZip\watch-records.txt')
    if ($text.Length -gt 0 -and $text[0] -eq [char]0xFEFF) { $text = $text.Substring(1) }
    $out = @()
    foreach ($line in ($text -split '\r?\n')) {
        if (!$line) { continue }
        $f = $line -split "`t"
        if ($f.Count -ge 9 -and $f[0] -eq 'record' -and $f[3] -eq $name) {
            $chain = if ($f.Count -ge 10) { $f[9].Replace('%0A', "`n").Replace('%0D', "`r").Replace('%09', "`t").Replace('%25', '%') } else { '' }
            $out += [pscustomobject]@{ Result = $f[5]; Output = $f[7]; Chain = $chain }
        }
    }
    return $out
}

$window = $null
$wp = $null
$wp2 = $null
try {
    # ================= 1) Settings switch + status line + watch record detail =================
    $uiCase = Join-Path $OutDir 'ui-case'
    $uiLocal = Join-Path $uiCase 'localappdata'
    $uiWatch = Join-Path $uiCase 'downloads'
    New-Item -ItemType Directory -Path $uiLocal, $uiWatch -Force | Out-Null
    $oldLocal = $env:LOCALAPPDATA
    $env:LOCALAPPDATA = $uiLocal
    Write-WatchIniAt (Join-Path $ws 'SmartZip.ini') $uiWatch @{ watchShowChain = 0; watchNotifyExtractStart = 0; watchNotifyExtractDone = 0 }
    Clear-WatchData $uiLocal
    $wp = Start-WatcherAt $uiLocal
    $null = Wait-Until { Test-Path -LiteralPath (Join-Path $uiLocal 'SmartZip\watch.pid') } 10
    Start-Sleep -Milliseconds 600
    $watcherPidBefore = (Read-Text (Join-Path $uiLocal 'SmartZip\watch.pid')).Trim()
    # Seed live progress + structured records (second record is shown first in the reversed table).
    $prog = "version=1`nactive=1`nphase=extracting`nsource=a.rar`ncurrent=c.rar`nlayer=3`nchain=a.rar|b.rar|c.rar`nupdated=2026-12-25 03:00:00`n"
    [IO.File]::WriteAllText((Join-Path $uiLocal 'SmartZip\watch-progress.txt'), $prog, $enc)
    $recPlain = "record`t2026-12-25 02:50:00`t$($ws -replace '\\','/')/out/a.rar`ta.rar`t$($ws -replace '\\','/')/out`t已解压`t`t`t静默后台"
    $recChain = "record`t2026-12-25 02:51:00`t$($ws -replace '\\','/')/out/a.rar`ta.rar`t$($ws -replace '\\','/')/out`t已解压`t`t$($ws -replace '\\','/')/out/final.txt`t静默后台`ta.rar → b.rar → c.rar → final.txt"
    [IO.File]::WriteAllText((Join-Path $uiLocal 'SmartZip\watch-records.txt'), "version`t1`r`n$recPlain`r`n$recChain`r`n", $enc)
    $script:uiHostProc = Start-Process -FilePath $exe -WorkingDirectory $ws -PassThru -WindowStyle Hidden
    $window = Wait-Settings
    [void][SzItem318UiNative]::MoveWindow([IntPtr]$window.Current.NativeWindowHandle, 80, 40, 1000, 820, $true)
    Start-Sleep -Milliseconds 500
    Select-Page $window '文件处理' '监听文件'
    $chainCheck = Wait-Ui { Find-ByName $window '显示嵌套解压链路与进度' ([Windows.Automation.ControlType]::CheckBox) } 'download watch chain switch not found'
    $defaultOff = $chainCheck.GetCurrentPattern($togglePattern).Current.ToggleState -eq [Windows.Automation.ToggleState]::Off
    $null = Wait-Until { $t = @(Collect-Texts $window) -join "`n"; return $t -match '运行中：' } 8
    $offTexts = @(Collect-Texts $window $true) -join "`n"
    $offStatusHidden = -not ($offTexts -match '正在解压 c\.rar')
    $null = Select-FirstGridRow $window
    Start-Sleep -Milliseconds 500
    $offDetailTexts = @(Collect-Texts $window $true) -join "`n"
    $offDetailHidden = -not ($offDetailTexts -match '链路：a\.rar → b\.rar → c\.rar → final\.txt')
    $chainCheck.GetCurrentPattern($togglePattern).Toggle()
    $iniOn = Wait-Until { [IO.File]::ReadAllText((Join-Path $ws 'SmartZip.ini'), [Text.Encoding]::UTF8) -match '(?m)^watchShowChain\s*=\s*1\s*$' } 5
    $onStatus = Wait-Until { $t = @(Collect-Texts $window) -join "`n"; if ($t -match '正在解压 c\.rar（第 3 层，来自 a\.rar；链路 a\.rar → b\.rar → c\.rar）') { $t } } 6
    $onDetailTexts = @(Collect-Texts $window $true) -join "`n"
    $onDetailShown = ($onDetailTexts -match '链路：a\.rar → b\.rar → c\.rar → final\.txt')
    $watcherPidAfter = (Read-Text (Join-Path $uiLocal 'SmartZip\watch.pid')).Trim()
    $noRestart = ($watcherPidBefore -eq $watcherPidAfter) -and ($watcherPidBefore -ne '')
    Save-Window $window 'item318-watch-chain-on.png'
    $chainCheck.GetCurrentPattern($togglePattern).Toggle()
    $iniOff = Wait-Until { [IO.File]::ReadAllText((Join-Path $ws 'SmartZip.ini'), [Text.Encoding]::UTF8) -match '(?m)^watchShowChain\s*=\s*0\s*$' } 5
    $statusHiddenAgain = Wait-Until { $t = @(Collect-Texts $window) -join "`n"; return -not ($t -match '正在解压 c\.rar') } 6
    Start-Sleep -Milliseconds 400
    $detailHiddenAgain = -not ((@(Collect-Texts $window $true) -join "`n") -match '链路：a\.rar → b\.rar → c\.rar → final\.txt')
    Save-Window $window 'item318-watch-chain-off.png'
    Report 'watch_show_chain_settings_status_record_immediate' ([bool]($defaultOff -and $offStatusHidden -and $offDetailHidden -and $iniOn -and $onStatus -and $onDetailShown -and $noRestart -and $iniOff -and $statusHiddenAgain -and $detailHiddenAgain)) (
        "defaultOff=$defaultOff offStatusHidden=$offStatusHidden offDetailHidden=$offDetailHidden iniOn=$iniOn onStatus=$([bool]$onStatus) onDetail=$onDetailShown " +
        "noRestart=$noRestart pidBefore=$watcherPidBefore pidAfter=$watcherPidAfter iniOff=$iniOff hiddenAgain=$statusHiddenAgain detailHidden=$detailHiddenAgain")
} catch { Report 'watch_show_chain_settings_status_record_immediate' $false $_.Exception.Message }
finally {
    if ($window) { try { $window.GetCurrentPattern([Windows.Automation.WindowPattern]::Pattern).Close() } catch { } }
    Start-Sleep -Milliseconds 400
    Get-Process SmartZip, SmartZip.Settings -ErrorAction SilentlyContinue | Where-Object { try { $_.Path -and $_.Path.StartsWith($OutDir, [StringComparison]::OrdinalIgnoreCase) } catch { $false } } | ForEach-Object { try { $_.Kill() } catch { } }
    Stop-WatcherSafe $wp (Join-Path $OutDir 'ui-case\localappdata')
    Start-Sleep -Milliseconds 300
}

# ================= 2) Real toast verification: nested chain summary, no per-layer spam =================
$toastAccess = ''
try { $toastAccess = Get-ToastAccess } catch { $toastAccess = 'error:' + $_.Exception.Message }
Report 'toast_access_precondition' ($toastAccess -eq 'Allowed') "access=$toastAccess"
if ($toastAccess -ne 'Allowed') { throw '系统通知访问未授权，无法验证真实 toast' }

function Start-NotifyCase([string]$caseName, [hashtable]$opts, [string]$fixtureName, [string]$leaf) {
    $dir = Join-Path $OutDir ('notify-' + $caseName)
    $local = Join-Path $dir 'localappdata'
    $watch = Join-Path $dir 'downloads'
    $dest = Join-Path $dir 'copydest'
    $stage = Join-Path $dir 'stage'
    New-Item -ItemType Directory -Path $local, $watch, $dest, $stage -Force | Out-Null
    $fixture = New-NestedFixture $stage $fixtureName $leaf
    $env:LOCALAPPDATA = $local
    Write-WatchIniAt (Join-Path $ws 'SmartZip.ini') $watch $opts
    Clear-WatchData $local
    $env:LOCALAPPDATA = $local
    $proc = Start-Process -FilePath $exe -ArgumentList '--watch' -WorkingDirectory $ws -PassThru -WindowStyle Hidden
    $null = Wait-Until { Test-Path -LiteralPath (Join-Path $local 'SmartZip\watch.pid') } 10
    Start-Sleep -Milliseconds 500
    return [pscustomobject]@{ Root = $dir; Local = $local; Watch = $watch; Dest = $dest; Fixture = $fixture; Proc = $proc }
}
function Finish-NotifyCase($case) {
    Stop-WatcherSafe $case.Proc $case.Local
    Remove-Item -LiteralPath $case.Root -Recurse -Force -ErrorAction SilentlyContinue
}

# 318UI-2: switch on + copyTo=1 -> start + extract done + copy done, chain summary, no per-layer toasts
$case = $null
try {
    $opts = @{ watchShowChain = 1; watchSilent = 1; watchNotifyStartup = 0; watchNotifyExtractStart = 1; watchNotifyExtractDone = 1;
        nesting = 1; copyTo = 1; copyToDir = (Join-Path $OutDir 'notify-on\copydest') }
    $case = Start-NotifyCase 'on' $opts 'chainon' 'leaf-on-318'
    $before = @(Get-Ids (Get-SmartZipNotifications))
    Copy-Item -LiteralPath $case.Fixture.Outer (Join-Path $case.Watch 'chainon.zip') -Force
    $rec = Wait-Until { $r = @(Get-ChainRecords $case.Local 'chainon.zip'); if ($r.Count -ge 1) { $r[0] } } 30
    $new = Wait-NewSmartZipNotifications $before 3 8
    Start-Sleep -Milliseconds 1200
    $new = @(Get-NewSmartZipNotifications $before)
    $starts = @($new | Where-Object { $_.Body.StartsWith('开始解压：') })
    $dones = @($new | Where-Object { $_.Body.StartsWith('解压完成：') })
    $copies = @($new | Where-Object { $_.Body.StartsWith('复制完成：') })
    $startOk = ($starts.Count -eq 1) -and $starts[0].Body.Contains('开始解压：chainon.zip')
    $doneOk = ($dones.Count -eq 1) -and $dones[0].Body.Contains('解压完成：chainon.zip') -and
        $dones[0].Body.Contains('结果：成功') -and $dones[0].Body.Contains('链路：chainon.zip → b.zip → c.zip')
    $copyOk = ($copies.Count -eq 1) -and $copies[0].Body.Contains('复制完成：chainon.zip') -and
        $copies[0].Body.Contains('链路：chainon.zip → b.zip → c.zip')
    $noPerLayer = -not (($new | Where-Object { $_.Body -match '开始解压：(b|c)\.zip|解压完成：(b|c)\.zip' }).Count)
    $totalOk = ($new.Count -eq 3)
    $recOk = $rec -and $rec.Result -eq '已解压' -and $rec.Chain -eq 'chainon.zip → b.zip → c.zip → leaf.txt'
    Save-Desktop 'item318-toast-nested-chain-on.png'
    Report 'watch_nested_chain_toasts_no_per_layer_spam_on' ([bool]($startOk -and $doneOk -and $copyOk -and $noPerLayer -and $totalOk -and $recOk)) (
        "count=$($new.Count) startOk=$startOk doneOk=$doneOk copyOk=$copyOk noPerLayer=$noPerLayer recOk=$([bool]$recOk) chain=$(if ($rec) { $rec.Chain } else { '' }) toasts=" + (Format-NotifList $new))
} catch { Report 'watch_nested_chain_toasts_no_per_layer_spam_on' $false $_.Exception.Message }
finally { if ($case) { Finish-NotifyCase $case } }

# 318UI-3: switch off -> old notification bodies without chain summary
$case = $null
try {
    $opts = @{ watchShowChain = 0; watchSilent = 1; watchNotifyStartup = 0; watchNotifyExtractStart = 1; watchNotifyExtractDone = 1; nesting = 1; copyTo = 0 }
    $case = Start-NotifyCase 'off' $opts 'chainoff' 'leaf-off-318'
    $before = @(Get-Ids (Get-SmartZipNotifications))
    Copy-Item -LiteralPath $case.Fixture.Outer (Join-Path $case.Watch 'chainoff.zip') -Force
    $rec = Wait-Until { $r = @(Get-ChainRecords $case.Local 'chainoff.zip'); if ($r.Count -ge 1) { $r[0] } } 30
    $new = Wait-NewSmartZipNotifications $before 2 8
    Start-Sleep -Milliseconds 1200
    $new = @(Get-NewSmartZipNotifications $before)
    $starts = @($new | Where-Object { $_.Body.StartsWith('开始解压：') })
    $dones = @($new | Where-Object { $_.Body.StartsWith('解压完成：') })
    $copyToasts = @($new | Where-Object { $_.Body.StartsWith('复制完成：') })
    $startOk = ($starts.Count -eq 1) -and $starts[0].Body.Contains('开始解压：chainoff.zip')
    $doneOk = ($dones.Count -eq 1) -and $dones[0].Body.Contains('解压完成：chainoff.zip') -and
        $dones[0].Body.Contains('结果：成功') -and (-not $dones[0].Body.Contains('链路：'))
    $noChain = -not (@($new | Where-Object { $_.Body.Contains('链路：') }).Count)
    $recOk = $rec -and $rec.Result -eq '已解压' -and $rec.Chain -eq ''
    Report 'watch_nested_chain_toasts_off_keeps_old_behavior' ([bool]($startOk -and $doneOk -and $noChain -and $copyToasts.Count -eq 0 -and $new.Count -eq 2 -and $recOk)) (
        "count=$($new.Count) startOk=$startOk doneOk=$doneOk noChain=$noChain copyToasts=$($copyToasts.Count) recOk=$([bool]$recOk) toasts=" + (Format-NotifList $new))
} catch { Report 'watch_nested_chain_toasts_off_keeps_old_behavior' $false $_.Exception.Message }
finally { if ($case) { Finish-NotifyCase $case } }

if ($script:failed -gt 0) { exit 1 }
