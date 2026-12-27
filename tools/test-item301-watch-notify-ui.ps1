# 定向界面验证（item 301，Win11 测试机 SmartZipTest11 交互桌面运行）：
# 下载监视设置页的三个系统通知开关、文案区分、静默解压说明、ini 迁移与持久化、
# 开关变化不重启 watcher、布局不重叠、无障碍名称与暗色主题显示。只使用合成 ini/隔离目录。
param(
    [Parameter(Mandatory)][string]$Package,
    [string]$OutDir = ''
)
$ErrorActionPreference = 'Stop'
# 统一隔离 LOCALAPPDATA/TEMP，测试不得写入真实用户预览缓存目录。
. (Join-Path $PSScriptRoot 'isolate-test-env.ps1')
$null = Initialize-TestIsolation -Name 'test-item301-watch-notify-ui'
# 测试夹具删除走永久删除，避免污染真实回收站（产品正常运行时无此变量）。
$env:SMARTZIP_TEST_PERMANENT_DELETE = '1'
$packagePath = (Resolve-Path -LiteralPath $Package).Path
if (!$OutDir) { $OutDir = Join-Path ([IO.Path]::GetTempPath()) ('sz-item301-ui-' + [guid]::NewGuid().ToString('N')) }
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
if (Test-Path -LiteralPath (Join-Path $packagePath '7-zip')) {
    Copy-Item -LiteralPath (Join-Path $packagePath '7-zip') (Join-Path $ws '7-zip') -Recurse -Force
}
if (Test-Path -LiteralPath (Join-Path $packagePath 'ico.ico')) {
    Copy-Item -LiteralPath (Join-Path $packagePath 'ico.ico') (Join-Path $ws 'ico.ico') -Force
}
$exe = Join-Path $ws 'SmartZip.exe'
$settingsExe = Join-Path $ws 'SmartZip.Settings.exe'
$iniPath = Join-Path $ws 'SmartZip.ini'
$localAppData = Join-Path $OutDir 'localappdata'
New-Item -ItemType Directory -Path $localAppData -Force | Out-Null
$dataDir = Join-Path $localAppData 'SmartZip'
$watchDir = Join-Path $OutDir 'downloads'
New-Item -ItemType Directory -Path $dataDir, $watchDir -Force | Out-Null
$env:LOCALAPPDATA = $localAppData
. (Join-Path $PSScriptRoot 'watch-test-session.ps1'); Start-SmartZipWatchTestSession
$enc = New-Object System.Text.UTF8Encoding($false)

function Write-BaseIni([string]$appearance) {
    $lines = @(
        '[set]',
        ('zipDir=' + (Join-Path $ws '7-zip')),
        'autoUpdate=0',
        'resultNotify=0',
        'openFolderAfter=0',
        'mojibakeFix=0',
        'winrarFallback=0',
        'bsdtarFallback=0',
        'extractPrecheck=0',
        'delSource=0',
        'copyTo=0',
        'addDir2Pass=0',
        'dynamicPassSort=1',
        'autoAddPass=0',
        'logLevel=5',
        'cmdLog=0',
        'passProbe=1',
        'passProbeThreads=0',
        'watchEnabled=0',
        'watchAuto=1',
        'watchSilent=1',
        'watchRecursive=0',
        'watchInterval=3600',
        'watchStable=3600',
        ('appearance=' + $appearance)
    ) -join "`r`n"
    [IO.File]::WriteAllText($iniPath, $lines + "`r`n`r`n[watchDirs]`r`n1=$watchDir`r`n", $enc)
}
function Read-IniText {
    for ($i = 0; $i -lt 20; $i++) {
        try { return [IO.File]::ReadAllText($iniPath, [Text.Encoding]::UTF8) } catch { Start-Sleep -Milliseconds 25 }
    }
    return ''
}
function IniHas([string]$pattern) { return (Read-IniText) -match $pattern }
function Read-Text([string]$path) {
    if (Test-Path -LiteralPath $path) {
        try { return [IO.File]::ReadAllText($path, [Text.Encoding]::UTF8) } catch { return '' }
    }
    return ''
}
function Wait-Until([scriptblock]$probe, [int]$seconds) {
    $deadline = (Get-Date).AddSeconds($seconds)
    while ((Get-Date) -lt $deadline) {
        try { $value = & $probe; if ($value) { return $value } } catch { }
        Start-Sleep -Milliseconds 120
    }
    try { return & $probe } catch { return $false }
}

Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes, WindowsBase, System.Drawing, System.Windows.Forms
Add-Type @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Text;
public static class SzItem301UiNative {
    public delegate bool EnumProc(IntPtr h, IntPtr l);
    [DllImport("user32.dll")] static extern bool EnumWindows(EnumProc p, IntPtr l);
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetWindowText(IntPtr h, StringBuilder b, int n);
    [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr h);
    [DllImport("user32.dll")] public static extern bool PrintWindow(IntPtr window, IntPtr context, uint flags);
    [DllImport("user32.dll")] public static extern bool MoveWindow(IntPtr window, int x, int y, int width, int height, bool repaint);
    [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int n);
    public static string[] VisibleTitles(uint target) {
        var list = new List<string>();
        EnumWindows((h, l) => {
            uint pid; GetWindowThreadProcessId(h, out pid);
            if (pid != target || !IsWindowVisible(h)) return true;
            var sb = new StringBuilder(512); GetWindowText(h, sb, sb.Capacity);
            if (sb.Length > 0) list.Add(sb.ToString());
            return true;
        }, IntPtr.Zero);
        return list.ToArray();
    }
}
'@

$types = [Windows.Automation.TreeScope]
$uia = [Windows.Automation.AutomationElement]
$invoke = [Windows.Automation.InvokePattern]::Pattern
$toggle = [Windows.Automation.TogglePattern]::Pattern
$windowPattern = [Windows.Automation.WindowPattern]::Pattern
$expand = [Windows.Automation.ExpandCollapsePattern]::Pattern
$scroll = [Windows.Automation.ScrollPattern]::Pattern

function Find-ByName($parent, [string]$name, $controlType = $null) {
    if (!$parent) { return }
    $match = [Windows.Automation.PropertyCondition]::new($uia::NameProperty, $name)
    if ($controlType) {
        $type = [Windows.Automation.PropertyCondition]::new($uia::ControlTypeProperty, $controlType)
        $match = [Windows.Automation.AndCondition]::new($match, $type)
    }
    try { $parent.FindFirst($types::Descendants, $match) } catch [Windows.Automation.ElementNotAvailableException] { }
}
function Wait-Ui([scriptblock]$probe, [string]$message, [int]$seconds = 12) {
    $until = (Get-Date).AddSeconds($seconds)
    do {
        try { $result = & $probe; if ($result) { return $result } } catch [Windows.Automation.ElementNotAvailableException] { }
        Start-Sleep -Milliseconds 150
    } while ((Get-Date) -lt $until)
    throw $message
}
function Read-Window([string]$name) {
    foreach ($process in @(Get-Process SmartZip.Settings -ErrorAction SilentlyContinue | Where-Object {
        try { $_.Path -eq $settingsExe } catch { $false }
    })) {
        $nameMatch = [Windows.Automation.PropertyCondition]::new($uia::NameProperty, $name)
        $processMatch = [Windows.Automation.PropertyCondition]::new($uia::ProcessIdProperty, $process.Id)
        $windowMatch = [Windows.Automation.PropertyCondition]::new($uia::ControlTypeProperty, [Windows.Automation.ControlType]::Window)
        $match = [Windows.Automation.AndCondition]::new($nameMatch, $processMatch, $windowMatch)
        try {
            $window = $uia::RootElement.FindFirst($types::Children, $match)
            if ($window) { return $window }
        } catch [Windows.Automation.ElementNotAvailableException] { }
    }
}
function Wait-Settings([int]$seconds = 15) {
    return Wait-Ui {
        $candidate = Read-Window 'SmartZip 设置'
        if ($candidate) {
            foreach ($probe in @(
                @('启用下载目录监视', [Windows.Automation.ControlType]::CheckBox),
                @('导出配置', [Windows.Automation.ControlType]::Button)
            )) {
                $control = Find-ByName $candidate $probe[0] $probe[1]
                if ($control -and $control.Current.IsEnabled) { return $candidate }
            }
        }
    } '设置窗口未加载' $seconds
}
function Select-Page($window, [string]$page, [string]$group = '') {
    if ($group) {
        $expander = Wait-Ui { Find-ByName $window $group ([Windows.Automation.ControlType]::Expander) } "找不到分组 $group"
        try {
            if ($expander.GetCurrentPattern($expand).Current.ExpandCollapseState -eq [Windows.Automation.ExpandCollapseState]::Collapsed) {
                $expander.GetCurrentPattern($expand).Expand()
            }
        } catch { }
    }
    $button = Wait-Ui { $e = Find-ByName $window $page ([Windows.Automation.ControlType]::Button); if ($e -and $e.Current.IsEnabled) { $e } } "找不到页面按钮 $page"
    $button.GetCurrentPattern($invoke).Invoke()
}
function Get-AllTextNames($window) {
    $names = New-Object System.Collections.Generic.List[string]
    try {
        $all = $window.FindAll($types::Descendants, [Windows.Automation.Condition]::TrueCondition)
        foreach ($element in $all) {
            try {
                if ($element.Current.ControlType -eq [Windows.Automation.ControlType]::Text) {
                    $n = $element.Current.Name
                    if ($n) { $names.Add($n) }
                }
            } catch { }
        }
    } catch { }
    return $names
}
function PageContainsText($window, [string]$needle) {
    foreach ($text in (Get-AllTextNames $window)) {
        if ($text.Contains($needle)) { return $true }
    }
    return $false
}
function Save-Window($window, [string]$name) {
    $rect = $window.Current.BoundingRectangle
    $bitmap = [Drawing.Bitmap]::new([Math]::Max(1, [int]$rect.Width), [Math]::Max(1, [int]$rect.Height))
    $graphics = [Drawing.Graphics]::FromImage($bitmap)
    try {
        $context = $graphics.GetHdc()
        try {
            if (![SzItem301UiNative]::PrintWindow([IntPtr]$window.Current.NativeWindowHandle, $context, 2)) { throw "截图失败 $name" }
        } finally { $graphics.ReleaseHdc($context) }
        $bitmap.Save((Join-Path $shots $name), [Drawing.Imaging.ImageFormat]::Png)
    } finally { $graphics.Dispose(); $bitmap.Dispose() }
}
function Rect($element) { return $element.Current.BoundingRectangle }
function Overlaps($a, $b) {
    return -not ($a.Right -le $b.Left + 0.5 -or $b.Right -le $a.Left + 0.5 -or $a.Bottom -le $b.Top + 0.5 -or $b.Bottom -le $a.Top + 0.5)
}
function Inside-Horizontal($window, $element) {
    if (!$element) { return $false }
    $w = $window.Current.BoundingRectangle
    $r = $element.Current.BoundingRectangle
    return $r.Width -gt 0 -and $r.Height -gt 0 -and $r.Left -ge ($w.Left - 0.5) -and $r.Right -le ($w.Right + 0.5)
}
function Set-Scroll($window, [double]$percent) {
    $viewer = Wait-Ui { Find-ByName $window '监听文件设置' } '找不到下载监视页面滚动容器' 8
    try {
        $pattern = $viewer.GetCurrentPattern($scroll)
        $pattern.SetScrollPercent([Windows.Automation.ScrollPattern]::NoScroll, $percent)
        Start-Sleep -Milliseconds 350
        return $pattern
    } catch { return $null }
}
function Start-SmartZip {
    return Start-Process -FilePath $exe -WorkingDirectory $ws -PassThru -WindowStyle Hidden
}
function Get-WatchPid {
    try { return [int]((Read-Text (Join-Path $dataDir 'watch.pid')).Trim()) } catch { return 0 }
}
function Close-Settings($window) {
    if ($window) { try { $window.GetCurrentPattern($windowPattern).Close() } catch { } }
    $until = (Get-Date).AddSeconds(5)
    while ((Get-Date) -lt $until -and (Read-Window 'SmartZip 设置')) { Start-Sleep -Milliseconds 150 }
    Get-Process SmartZip, SmartZip.Settings -ErrorAction SilentlyContinue | Where-Object {
        try { $_.Path -eq $exe -or $_.Path -eq $settingsExe } catch { $false }
    } | ForEach-Object { try { if (!$_.HasExited) { $_.Kill() } } catch { } }
    Start-Sleep -Milliseconds 400
}
function Find-NotifyToggle($window, [string]$name) {
    return Wait-Ui { Find-ByName $window $name ([Windows.Automation.ControlType]::CheckBox) } ("找不到通知开关：" + $name)
}
function Toggle-IsOn($element) {
    return $element.GetCurrentPattern($toggle).Current.ToggleState -eq [Windows.Automation.ToggleState]::On
}
function Expand-NotifyCard($window) {
    $header = Wait-Ui { Find-ByName $window '系统通知设置' ([Windows.Automation.ControlType]::Button) } '找不到系统通知展开区域' 10
    if (!(Toggle-IsOn $header)) { $header.GetCurrentPattern($toggle).Toggle() }
    Start-Sleep -Milliseconds 450
}

$script:hostProc = $null
$window = $null
try {
    # 旧版 ini 没有三个新通知 key，验证升级迁移默认开启且不覆盖原有设置。
    Write-BaseIni 'light'
    $hostProc = Start-SmartZip
    $window = Wait-Settings 18
    [void][SzItem301UiNative]::MoveWindow([IntPtr]$window.Current.NativeWindowHandle, 60, 40, 1000, 820, $true)
    Start-Sleep -Milliseconds 500
    $migrated = (IniHas '(?m)^watchNotifyEnabled=1\s*$') -and (IniHas '(?m)^watchNotifyStartup=1\s*$') -and (IniHas '(?m)^watchNotifyExtractStart=1\s*$') -and
        (IniHas '(?m)^watchNotifyExtractDone=1\s*$') -and (IniHas '(?m)^watchSilent=1\s*$') -and
        (IniHas '(?m)^resultNotify=0\s*$') -and (IniHas '(?m)^appearance=light\s*$')
    Report 'ini_migration_adds_three_notify_keys_default_on' $migrated (
        "master=" + (IniHas '(?m)^watchNotifyEnabled=1\s*$') + " startup=" + (IniHas '(?m)^watchNotifyStartup=1\s*$') + " start=" + (IniHas '(?m)^watchNotifyExtractStart=1\s*$') +
        " done=" + (IniHas '(?m)^watchNotifyExtractDone=1\s*$') + " oldKeysPreserved=$((IniHas '(?m)^watchSilent=1\s*$') -and (IniHas '(?m)^resultNotify=0\s*$'))")

    Select-Page $window '监听文件' '文件处理'
    $watchToggle = Find-NotifyToggle $window '启用下载目录监视'
    $notifyMaster = Find-NotifyToggle $window '系统通知'
    $silentToggle = Find-NotifyToggle $window '静默解压（不显示进度/结果窗口）'
    $watchOffDisabled = (-not $notifyMaster.Current.IsEnabled) -and (-not $silentToggle.Current.IsEnabled)
    Report 'watch_master_disables_dependent_controls' $watchOffDisabled (
        "notifyEnabled=$($notifyMaster.Current.IsEnabled) silentEnabled=$($silentToggle.Current.IsEnabled)")
    if (!(Toggle-IsOn $watchToggle)) { $watchToggle.GetCurrentPattern($toggle).Toggle() }
    $null = Wait-Until { IniHas '(?m)^watchEnabled=1\s*$' } 8
    Start-Sleep -Milliseconds 450
    $notifyMaster = Find-NotifyToggle $window '系统通知'
    Expand-NotifyCard $window
    $startupToggle = Find-NotifyToggle $window '下载监视启动时通知'
    $startToggle = Find-NotifyToggle $window '开始解压时通知'
    $doneToggle = Find-NotifyToggle $window '解压完成时通知'
    $silentToggle = Find-NotifyToggle $window '静默解压（不显示进度/结果窗口）'
    $defaultOn = (Toggle-IsOn $notifyMaster) -and (Toggle-IsOn $startupToggle) -and (Toggle-IsOn $startToggle) -and (Toggle-IsOn $doneToggle)
    $descOk = (PageContainsText $window '下载监视系统通知总开关。关闭后不发送任何下载监视系统通知') -and
        (PageContainsText $window '下载监视在后台启动时弹出系统通知「下载监视已启动」') -and
        (PageContainsText $window '关闭后不再显示启动通知；不影响开始解压和完成通知') -and
        (PageContainsText $window '每次自动解压一个压缩包时弹出系统通知「开始解压：文件名」') -and
        (PageContainsText $window '即使开启静默解压也会显示') -and
        (PageContainsText $window '显示成功/失败结果摘要，失败时概要提示原因') -and
        (PageContainsText $window '与常规页的「任务完成后显示结果摘要」弹窗相互独立') -and
        (PageContainsText $window '只控制解压交互窗口') -and
        (PageContainsText $window '系统通知（下载监视启动、开始解压、解压完成）由上方「系统通知」总开关及三个子开关单独控制') -and
        (PageContainsText $window '也不会被静默模式吞掉')
    $silentDescOk = (PageContainsText $window '只控制解压交互窗口') -and (PageContainsText $window '不受本开关影响，也不会被静默模式吞掉')
    $namesOk = $notifyMaster -and $startupToggle -and $startToggle -and $doneToggle -and $silentToggle -and $defaultOn -and $descOk -and $silentDescOk
    Report 'settings_switches_names_defaults_and_copy' ([bool]$namesOk) (
        "defaultOn=$defaultOn descOk=$descOk silentDescOk=$silentDescOk")
    Set-Scroll $window 0 | Out-Null
    Save-Window $window 'item301-watch-notify-top.png'

    # 布局：总开关、三个子开关与静默开关均在窗口内、互不重叠；说明文字可见。
    $toggles = @($notifyMaster, $startupToggle, $startToggle, $doneToggle, $silentToggle)
    $inside = $true
    $overlap = $false
    for ($i = 0; $i -lt $toggles.Count; $i++) {
        if (!(Inside-Horizontal $window $toggles[$i])) { $inside = $false }
        for ($j = $i + 1; $j -lt $toggles.Count; $j++) {
            if (Overlaps (Rect $toggles[$i]) (Rect $toggles[$j])) { $overlap = $true }
        }
    }
    $masterInside = Inside-Horizontal $window $notifyMaster
    $layoutOk = $inside -and (!$overlap) -and $masterInside
    Report 'settings_notify_layout_no_overlap_inside_window' $layoutOk (
        "inside=$inside overlap=$overlap masterToggle=$masterInside rects=" +
        (($toggles | ForEach-Object { $r = Rect $_; ('{0},{1},{2},{3}' -f [int]$r.Left,[int]$r.Top,[int]$r.Width,[int]$r.Height) }) -join ' '))

    # 总开关：关闭后写入 ini，三个子开关禁用但保留状态；重新开启后恢复可用。
    $notifyMaster.GetCurrentPattern($toggle).Toggle()
    $masterOff = Wait-Until { IniHas '(?m)^watchNotifyEnabled=0\s*$' } 8
    $subsDisabled = (-not $startupToggle.Current.IsEnabled) -and (-not $startToggle.Current.IsEnabled) -and (-not $doneToggle.Current.IsEnabled)
    $notifyMaster.GetCurrentPattern($toggle).Toggle()
    $masterOn = Wait-Until { IniHas '(?m)^watchNotifyEnabled=1\s*$' } 8
    $subsEnabled = $startupToggle.Current.IsEnabled -and $startToggle.Current.IsEnabled -and $doneToggle.Current.IsEnabled
    $masterKeepsSubs = (Toggle-IsOn $startupToggle) -and (Toggle-IsOn $startToggle) -and (Toggle-IsOn $doneToggle)
    Report 'master_switch_persists_and_gates_sub_switches' ($masterOff -and $masterOn -and $subsDisabled -and $subsEnabled -and $masterKeepsSubs) (
        "masterOff=$masterOff subsDisabled=$subsDisabled masterOn=$masterOn subsEnabled=$subsEnabled subValuesPreserved=$masterKeepsSubs")

    # 下载监视已开启，确认状态行文案更新；再切换三个通知开关，确认写入 ini 且不重启 watcher。
    $watchToggle = Find-NotifyToggle $window '启用下载目录监视'
    if (!(Toggle-IsOn $watchToggle)) { $watchToggle.GetCurrentPattern($toggle).Toggle() }
    $null = Wait-Until { IniHas '(?m)^watchEnabled=1\s*$' } 8
    $firstPid = Wait-Until {
        $value = Get-WatchPid
        if ($value -gt 0 -and (Get-Process -Id $value -ErrorAction SilentlyContinue)) { return $value }
    } 12
    $statusOk = Wait-Until {
        foreach ($text in (Get-AllTextNames $window)) {
            if ($text.StartsWith('运行中：') -and $text.Contains('静默解压（不显示进度/结果窗口）')) { return $true }
        }
        return $false
    } 10
    $switchMap = @(
        @('下载监视启动时通知', 'watchNotifyStartup'),
        @('开始解压时通知', 'watchNotifyExtractStart'),
        @('解压完成时通知', 'watchNotifyExtractDone')
    )
    $toggleIniOk = $true
    foreach ($pair in $switchMap) {
        $element = Find-NotifyToggle $window $pair[0]
        $element.GetCurrentPattern($toggle).Toggle()
        $written = Wait-Until { IniHas ('(?m)^' + $pair[1] + '=0\s*$') } 8
        $stateOff = -not (Toggle-IsOn $element)
        if (!($written -and $stateOff)) { $toggleIniOk = $false }
    }
    Start-Sleep -Milliseconds 1000
    $samePid = (Get-WatchPid) -eq $firstPid
    $watcherAlive = [bool](Get-Process -Id $firstPid -ErrorAction SilentlyContinue)
    Report 'toggles_persist_to_ini_and_do_not_restart_watcher' ($toggleIniOk -and $samePid -and $watcherAlive -and [bool]$firstPid -and $statusOk) (
        "toggleIniOk=$toggleIniOk samePid=$samePid watcherAlive=$watcherAlive statusCopy=$statusOk pid=$firstPid current=" + (Get-WatchPid))
    Set-Scroll $window 45 | Out-Null
    Save-Window $window 'item301-watch-notify-silent.png'

    # 关闭下载监视并退出设置，重新打开验证三个开关持久化为关闭。
    if (Toggle-IsOn $watchToggle) { $watchToggle.GetCurrentPattern($toggle).Toggle() }
    $null = Wait-Until { IniHas '(?m)^watchEnabled=0\s*$' } 8
    Start-Sleep -Milliseconds 600
    Close-Settings $window
    $window = $null

    $hostProc = Start-SmartZip
    $window = Wait-Settings 15
    [void][SzItem301UiNative]::MoveWindow([IntPtr]$window.Current.NativeWindowHandle, 60, 40, 1000, 820, $true)
    Start-Sleep -Milliseconds 400
    Select-Page $window '监听文件' '文件处理'
    $reopenWatch = Find-NotifyToggle $window '启用下载目录监视'
    if (!(Toggle-IsOn $reopenWatch)) { $reopenWatch.GetCurrentPattern($toggle).Toggle() }
    $null = Wait-Until { IniHas '(?m)^watchEnabled=1\s*$' } 8
    Start-Sleep -Milliseconds 450
    $reopenMaster = Find-NotifyToggle $window '系统通知'
    Expand-NotifyCard $window
    $startupToggle = Find-NotifyToggle $window '下载监视启动时通知'
    $startToggle = Find-NotifyToggle $window '开始解压时通知'
    $doneToggle = Find-NotifyToggle $window '解压完成时通知'
    $persistedOff = (Toggle-IsOn $reopenMaster) -and (-not (Toggle-IsOn $startupToggle)) -and (-not (Toggle-IsOn $startToggle)) -and (-not (Toggle-IsOn $doneToggle))
    $restoredOk = $true
    foreach ($pair in @(@('下载监视启动时通知','watchNotifyStartup'), @('开始解压时通知','watchNotifyExtractStart'), @('解压完成时通知','watchNotifyExtractDone'))) {
        $element = Find-NotifyToggle $window $pair[0]
        if (!(Toggle-IsOn $element)) { $element.GetCurrentPattern($toggle).Toggle() }
        $writtenOn = Wait-Until { IniHas ('(?m)^' + $pair[1] + '=1\s*$') } 8
        if (!($writtenOn -and (Toggle-IsOn $element))) { $restoredOk = $false }
    }
    Report 'notify_switches_persist_after_reopen' ($persistedOff -and $restoredOk) (
        "persistedOff=$persistedOff restoredOn=$restoredOk")
    Close-Settings $window
    $window = $null

    # 暗色主题下的布局与复选框名称/状态检查。
    Write-BaseIni 'dark'
    $hostProc = Start-SmartZip
    $window = Wait-Settings 15
    [void][SzItem301UiNative]::MoveWindow([IntPtr]$window.Current.NativeWindowHandle, 60, 40, 1000, 820, $true)
    Start-Sleep -Milliseconds 500
    Select-Page $window '监听文件' '文件处理'
    $dWatch = Find-NotifyToggle $window '启用下载目录监视'
    if (!(Toggle-IsOn $dWatch)) { $dWatch.GetCurrentPattern($toggle).Toggle() }
    $null = Wait-Until { IniHas '(?m)^watchEnabled=1\s*$' } 8
    Start-Sleep -Milliseconds 450
    $dMaster = Find-NotifyToggle $window '系统通知'
    Expand-NotifyCard $window
    $dStartup = Find-NotifyToggle $window '下载监视启动时通知'
    $dStart = Find-NotifyToggle $window '开始解压时通知'
    $dDone = Find-NotifyToggle $window '解压完成时通知'
    $dSilent = Find-NotifyToggle $window '静默解压（不显示进度/结果窗口）'
    $darkOk = (Toggle-IsOn $dMaster) -and (Toggle-IsOn $dStartup) -and (Toggle-IsOn $dStart) -and (Toggle-IsOn $dDone) -and
        (Inside-Horizontal $window $dMaster) -and (Inside-Horizontal $window $dStartup) -and (Inside-Horizontal $window $dStart) -and
        (Inside-Horizontal $window $dDone) -and (Inside-Horizontal $window $dSilent) -and
        (PageContainsText $window '系统通知（下载监视启动、开始解压、解压完成）由上方「系统通知」总开关及三个子开关单独控制')
    Set-Scroll $window 0 | Out-Null
    Save-Window $window 'item301-watch-notify-dark.png'
    Report 'dark_theme_notify_controls_readable_and_inside_window' $darkOk (
        "defaultsOn=$((Toggle-IsOn $dMaster) -and (Toggle-IsOn $dStartup) -and (Toggle-IsOn $dStart) -and (Toggle-IsOn $dDone)) insideWindow=$((Inside-Horizontal $window $dStartup) -and (Inside-Horizontal $window $dDone))")
    Close-Settings $window
    $window = $null
} catch {
    Report 'unexpected_error' $false $_.Exception.ToString()
} finally {
    if ($window) { try { Close-Settings $window } catch { } }
    Get-Process SmartZip, SmartZip.Settings -ErrorAction SilentlyContinue | Where-Object {
        try { $_.Path -eq $exe -or $_.Path -eq $settingsExe } catch { $false }
    } | ForEach-Object { try { if (!$_.HasExited) { $_.Kill() } } catch { } }
    $resultPath = Join-Path $OutDir 'item301-notify-ui.log'
    $text = ($logLines -join "`r`n") + "`r`n"
    [IO.File]::WriteAllText($resultPath, $text, (New-Object System.Text.UTF8Encoding($true)))
}
if ($script:failed -gt 0) { exit 1 }
exit 0
