# Targeted interactive VM check for item 264: download-watch settings expose the
# 'silent background vs normal displayed flow' option, the status line and records table
# reflect the actual mode, and live watcher extraction in display mode shows the same
# result UI as right-click while silent mode shows no UI. Uses synthetic fixtures only.
param(
    [Parameter(Mandatory)][string]$Package,
    [string]$OutDir = '',
    [string]$ScreenshotDir = ''
)
$ErrorActionPreference = 'Stop'
# 统一隔离 LOCALAPPDATA/TEMP，测试不得写入真实用户预览缓存目录。
. (Join-Path $PSScriptRoot 'isolate-test-env.ps1')
$null = Initialize-TestIsolation -Name 'test-item264-watch-ui'
# 测试夹具删除走永久删除，避免污染真实回收站（产品正常运行时无此变量）。
$env:SMARTZIP_TEST_PERMANENT_DELETE = '1'
$packagePath = (Resolve-Path -LiteralPath $Package).Path
if (!$OutDir) { $OutDir = Join-Path ([IO.Path]::GetTempPath()) ('sz-item264-ui-' + [guid]::NewGuid().ToString('N')) }
$OutDir = [IO.Path]::GetFullPath($OutDir)
if (Test-Path -LiteralPath $OutDir) { Remove-Item -LiteralPath $OutDir -Recurse -Force }
New-Item -ItemType Directory -Path $OutDir -Force | Out-Null

$ws = Join-Path $OutDir 'workspace'
New-Item -ItemType Directory -Path $ws -Force | Out-Null
Copy-Item -LiteralPath (Join-Path $packagePath 'SmartZip.exe') (Join-Path $ws 'SmartZip.exe') -Force
Copy-Item -LiteralPath (Join-Path $packagePath 'SmartZip.Settings.exe') (Join-Path $ws 'SmartZip.Settings.exe') -Force
Copy-Item -LiteralPath (Join-Path $packagePath '7-zip') (Join-Path $ws '7-zip') -Recurse -Force
$exe = Join-Path $ws 'SmartZip.exe'
$settingsExe = Join-Path $ws 'SmartZip.Settings.exe'
$iniPath = Join-Path $ws 'SmartZip.ini'
$sz7 = Join-Path $ws '7-zip\7z.exe'
$localAppData = Join-Path $OutDir 'localappdata'
New-Item -ItemType Directory -Path $localAppData -Force | Out-Null
$env:LOCALAPPDATA = $localAppData
. (Join-Path $PSScriptRoot 'watch-test-session.ps1'); Start-SmartZipWatchTestSession
$dataDir = Join-Path $localAppData 'SmartZip'
$watchDir = Join-Path $OutDir 'downloads'
New-Item -ItemType Directory -Path $dataDir, $watchDir, (Join-Path $OutDir 'src') -Force | Out-Null
$enc = New-Object System.Text.UTF8Encoding($false)

$iniLines = @(
    '[set]',
    ('zipDir=' + (Join-Path $ws '7-zip')),
    'autoUpdate=0',
    'resultNotify=1',
    'openFolderAfter=0',
    'mojibakeFix=0',
    'winrarFallback=0',
    'bsdtarFallback=0',
    'extractToSameNameFolder=0',
    'extractPrecheck=0',
    'delSource=0',
    'delWhenHasPass=0',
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
    'watchRecursive=0',
    'watchInterval=3600',
    'watchStable=3'
) -join "`r`n"
[IO.File]::WriteAllText($iniPath, $iniLines + "`r`n`r`n[watchDirs]`r`n1=$watchDir`r`n", $enc)

# Seed structured records (including an old 8-field record) to verify the mode column/detail.
$seed = @(
    "version`t1",
    ("record`t2026-12-19 00:10:00`t" + (Join-Path $OutDir 'seed-old.zip') + "`tseed-old.zip`t" + $watchDir + "`t已解压`t`t" + (Join-Path $OutDir 'seed-old') + "`t静默后台"),
    ("record`t2026-12-19 00:11:00`t" + (Join-Path $OutDir 'seed-flow.zip') + "`tseed-flow.zip`t" + $watchDir + "`t失败`t密码错误或压缩包已加密`t`t展示解压流程")
) -join "`r`n"
[IO.File]::WriteAllText((Join-Path $dataDir 'watch-records.txt'), $seed + "`r`n", $enc)

Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes, WindowsBase, System.Drawing, System.Windows.Forms
Add-Type @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Text;
public static class SzItem264Ui {
    public delegate bool EnumProc(IntPtr h, IntPtr l);
    [DllImport("user32.dll")] static extern bool EnumWindows(EnumProc p, IntPtr l);
    [DllImport("user32.dll")] static extern bool EnumChildWindows(IntPtr h, EnumProc p, IntPtr l);
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetWindowText(IntPtr h, StringBuilder b, int n);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetClassName(IntPtr h, StringBuilder b, int n);
    [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr h);
    [DllImport("user32.dll")] public static extern bool PrintWindow(IntPtr window, IntPtr context, uint flags);
    [DllImport("user32.dll")] public static extern bool MoveWindow(IntPtr window, int x, int y, int width, int height, bool repaint);
    [DllImport("user32.dll")] static extern bool PostMessage(IntPtr h, uint msg, IntPtr w, IntPtr l);
    public struct RECT { public int Left, Top, Right, Bottom; }
    [DllImport("user32.dll")] static extern bool GetWindowRect(IntPtr h, out RECT r);
    public static int[] Bounds(IntPtr h) {
        RECT r; GetWindowRect(h, out r);
        return new int[] { r.Right - r.Left, r.Bottom - r.Top };
    }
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
    public static IntPtr FindVisible(uint target, string title) {
        IntPtr found = IntPtr.Zero;
        EnumWindows((h, l) => {
            uint pid; GetWindowThreadProcessId(h, out pid);
            if (pid != target || !IsWindowVisible(h)) return true;
            var sb = new StringBuilder(512); GetWindowText(h, sb, sb.Capacity);
            if (sb.ToString() == title) { found = h; return false; }
            return true;
        }, IntPtr.Zero);
        return found;
    }
    public static bool ClickButton(IntPtr window) {
        IntPtr button = IntPtr.Zero;
        EnumChildWindows(window, (h, l) => {
            var cls = new StringBuilder(64); GetClassName(h, cls, cls.Capacity);
            if (String.Equals(cls.ToString(), "Button", StringComparison.OrdinalIgnoreCase)) { button = h; return false; }
            return true;
        }, IntPtr.Zero);
        return button != IntPtr.Zero && PostMessage(button, 0x00F5, IntPtr.Zero, IntPtr.Zero);
    }
}
'@

$types = [Windows.Automation.TreeScope]
$uia = [Windows.Automation.AutomationElement]
$invoke = [Windows.Automation.InvokePattern]::Pattern
$valuePattern = [Windows.Automation.ValuePattern]::Pattern
$selectionItem = [Windows.Automation.SelectionItemPattern]::Pattern
$windowPattern = [Windows.Automation.WindowPattern]::Pattern
$expand = [Windows.Automation.ExpandCollapsePattern]::Pattern
$toggle = [Windows.Automation.TogglePattern]::Pattern

function Find-ByName($parent, [string]$name, $controlType = $null) {
    if (!$parent) { return }
    $match = [Windows.Automation.PropertyCondition]::new($uia::NameProperty, $name)
    if ($controlType) {
        $type = [Windows.Automation.PropertyCondition]::new($uia::ControlTypeProperty, $controlType)
        $match = [Windows.Automation.AndCondition]::new($match, $type)
    }
    try { $parent.FindFirst($types::Descendants, $match) } catch [Windows.Automation.ElementNotAvailableException] { }
}
function Find-Text($parent, [string]$name) {
    return Find-ByName $parent $name ([Windows.Automation.ControlType]::Text)
}
function Wait-Ui([scriptblock]$probe, [string]$message, [int]$seconds = 12) {
    $until = (Get-Date).AddSeconds($seconds)
    do {
        try {
            $result = & $probe
            if ($result) { return $result }
        } catch [Windows.Automation.ElementNotAvailableException] { }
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
function Wait-Settings([int]$seconds = 12) {
    return Wait-Ui {
        $candidate = Read-Window 'SmartZip 设置'
        if ($candidate) {
            foreach ($probe in @(
                @('导出配置', [Windows.Automation.ControlType]::Button),
                @('启用下载目录监视', [Windows.Automation.ControlType]::CheckBox)
            )) {
                $control = Find-ByName $candidate $probe[0] $probe[1]
                if ($control -and $control.Current.IsEnabled) { return $candidate }
            }
        }
    } '设置窗口未加载' $seconds
}
function Use-Button($parent, [string]$name) {
    $button = Wait-Ui { $element = Find-ByName $parent $name ([Windows.Automation.ControlType]::Button); if ($element -and $element.Current.IsEnabled) { $element } } "找不到按钮 $name"
    $button.GetCurrentPattern($invoke).Invoke()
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
    Use-Button $window $page
}
function Read-IniText {
    for ($i = 0; $i -lt 10; $i++) {
        try { return [IO.File]::ReadAllText($iniPath, [Text.Encoding]::UTF8) } catch { Start-Sleep -Milliseconds 20 }
    }
    return ''
}
function Read-Text([string]$path) {
    if (Test-Path -LiteralPath $path) { return [IO.File]::ReadAllText($path, [Text.Encoding]::UTF8) }
    return ''
}
function Read-Records([string]$path) {
    $records = @()
    $text = Read-Text $path
    if ($text.Length -gt 0 -and $text[0] -eq [char]0xFEFF) { $text = $text.Substring(1) }
    foreach ($line in ($text -split '\r?\n')) {
        if (!$line) { continue }
        $fields = $line -split "`t"
        if ($fields.Count -lt 8 -or $fields[0] -ne 'record') { continue }
        $decoded = @()
        for ($i = 1; $i -le 8; $i++) {
            $v = if ($i -lt $fields.Count) { $fields[$i] } else { '' }
            $decoded += $v.Replace('%0A', "`n").Replace('%0D', "`r").Replace('%09', "`t").Replace('%25', '%')
        }
        $records += [pscustomobject]@{
            Time = $decoded[0]; Path = $decoded[1]; Name = $decoded[2]; SourceDir = $decoded[3]
            Result = $decoded[4]; Reason = $decoded[5]; Output = $decoded[6]; Mode = $decoded[7]
        }
    }
    return $records
}
function Get-WatchPid {
    try { return [int]((Read-Text (Join-Path $dataDir 'watch.pid')).Trim()) } catch { return 0 }
}
function Wait-WatchPid([int]$notPid = 0, [int]$seconds = 12) {
    return Wait-Ui {
        $watchPid = Get-WatchPid
        if ($watchPid -gt 0 -and $watchPid -ne $notPid -and (Get-Process -Id $watchPid -ErrorAction SilentlyContinue)) { $watchPid }
    } '监视进程没有启动/重启' $seconds
}
function Wait-Status([string]$contains, [int]$seconds = 12) {
    return Wait-Ui {
        $all = $window.FindAll($types::Descendants, [Windows.Automation.Condition]::TrueCondition)
        foreach ($element in $all) {
            try {
                if ($element.Current.ControlType -eq [Windows.Automation.ControlType]::Text -and
                    $element.Current.Name -like '运行中：*' -and $element.Current.Name.Contains($contains)) { return $element }
            } catch [Windows.Automation.ElementNotAvailableException] { }
        }
    } ('状态行没有包含：' + $contains) $seconds
}
function Save-Bitmap($bitmap, [string]$name) {
    if (!$ScreenshotDir) { return }
    [void](New-Item -ItemType Directory -Path $ScreenshotDir -Force)
    $bitmap.Save((Join-Path $ScreenshotDir $name), [Drawing.Imaging.ImageFormat]::Png)
}
function Save-Window($window, [string]$name) {
    if (!$ScreenshotDir) { return }
    $rect = $window.Current.BoundingRectangle
    $bitmap = [Drawing.Bitmap]::new([int]$rect.Width, [int]$rect.Height)
    $graphics = [Drawing.Graphics]::FromImage($bitmap)
    try {
        $context = $graphics.GetHdc()
        try {
            if (![SzItem264Ui]::PrintWindow([IntPtr]$window.Current.NativeWindowHandle, $context, 2)) { throw "截图失败 $name" }
        } finally { $graphics.ReleaseHdc($context) }
        Save-Bitmap $bitmap $name
    } finally { $graphics.Dispose(); $bitmap.Dispose() }
}
function Save-Hwnd([IntPtr]$hwnd, [string]$name) {
    if (!$ScreenshotDir) { return }
    $bounds = [SzItem264Ui]::Bounds($hwnd)
    $bitmap = [Drawing.Bitmap]::new([Math]::Max(1, $bounds[0]), [Math]::Max(1, $bounds[1]))
    $graphics = [Drawing.Graphics]::FromImage($bitmap)
    try {
        $context = $graphics.GetHdc()
        try {
            if (![SzItem264Ui]::PrintWindow($hwnd, $context, 2)) { throw "截图失败 $name" }
        } finally { $graphics.ReleaseHdc($context) }
        Save-Bitmap $bitmap $name
    } finally { $graphics.Dispose(); $bitmap.Dispose() }
}
function Start-SmartZip([string[]]$arguments = @()) {
    $start = @{ FilePath = $exe; WorkingDirectory = $ws; PassThru = $true; WindowStyle = 'Hidden' }
    if ($arguments.Count) { $start.ArgumentList = $arguments }
    return Start-Process @start
}
function Close-SettingsWindow($window) {
    if ($window) {
        try { $window.GetCurrentPattern($windowPattern).Close() } catch { }
    }
    $until = (Get-Date).AddSeconds(5)
    while ((Get-Date) -lt $until -and (Read-Window 'SmartZip 设置')) { Start-Sleep -Milliseconds 150 }
}
function Select-RowWithText($window, [string]$text) {
    $element = Wait-Ui { Find-Text $window $text } "表格里找不到文本 $text"
    $walker = [Windows.Automation.TreeWalker]::RawViewWalker
    $row = $element
    for ($i = 0; $i -lt 12 -and $row; $i++) {
        try {
            if ($row.Current.ControlType -eq [Windows.Automation.ControlType]::DataItem -or $row.Current.ClassName -eq 'DataGridRow') { break }
        } catch { }
        $row = $walker.GetParent($row)
    }
    if (!$row) { throw "找不到包含 $text 的表格行" }
    $row.GetCurrentPattern($selectionItem).Select()
}
function New-Zip([string]$archive, [string]$sourceDir, [string[]]$items) {
    Push-Location $sourceDir
    try {
        $out = & $sz7 a -tzip $archive @items 2>&1
        if ($LASTEXITCODE -ne 0) { throw ("7z failed: " + ($out -join "`n")) }
    } finally { Pop-Location }
}

$failed = 0
$proc = $null
$window = $null
function Report([string]$name, [bool]$ok, [string]$detail) {
    Write-Output ("CASE|$name|" + $(if ($ok) { 'PASS' } else { 'FAIL' }) + "|" + $detail)
    if (!$ok) { $script:failed++ }
}

try {
    Set-Content -LiteralPath (Join-Path $OutDir 'src\ui-flow.txt') -Value 'ui-flow-264' -Encoding ASCII
    Set-Content -LiteralPath (Join-Path $OutDir 'src\ui-silent.txt') -Value 'ui-silent-264' -Encoding ASCII
    New-Zip (Join-Path $OutDir 'display-ui.zip') (Join-Path $OutDir 'src') @('ui-flow.txt')
    New-Zip (Join-Path $OutDir 'silent-ui.zip') (Join-Path $OutDir 'src') @('ui-silent.txt')

    $proc = Start-SmartZip
    $window = Wait-Settings 15
    [void][SzItem264Ui]::MoveWindow([IntPtr]$window.Current.NativeWindowHandle, 50, 30, 960, 760, $true)
    Start-Sleep -Milliseconds 500
    Select-Page $window '监听文件' '文件处理'

    $silentToggle = Wait-Ui { Find-ByName $window '静默解压（不显示进度/结果窗口）' ([Windows.Automation.ControlType]::CheckBox) } '找不到静默解压开关'
    $recordsTable = Wait-Ui { Find-ByName $window '监视记录' ([Windows.Automation.ControlType]::DataGrid) } '找不到内嵌监视记录表格'
    $defaultOn = $silentToggle.GetCurrentPattern($toggle).Current.ToggleState -eq [Windows.Automation.ToggleState]::On
    $migrated = (Read-IniText) -match '(?m)^watchSilent=1\s*$'
    $modeHeader = [bool](Wait-Ui { Find-Text $window '方式' } '记录表格缺少「方式」列')
    $modeValues = [bool](Find-Text $window '静默后台') -and [bool](Find-Text $window '展示解压流程')
    Select-RowWithText $window 'seed-flow.zip'
    $detailMode = Wait-Ui {
        $detail = Find-ByName $window '记录详情' ([Windows.Automation.ControlType]::Edit)
        if ($detail) {
            $text = $detail.GetCurrentPattern($valuePattern).Current.Value
            if ($text.Contains('方式：展示解压流程')) { $text }
        }
    } '记录详情没有显示方式'
    Save-Window $window 'smartzip-watch-silent-option.png'
    Report 'watch_records_mode_column' ($defaultOn -and $migrated -and $modeHeader -and $modeValues -and [bool]$detailMode) (
        "defaultOn=" + $defaultOn + " migrated=" + $migrated + " header=" + $modeHeader + " values=" + $modeValues + " detail=" + [bool]$detailMode)

    # Enable watcher: status line shows silent mode; disabling silent restarts watcher and status updates.
    $watchToggle = Wait-Ui { Find-ByName $window '启用下载目录监视' ([Windows.Automation.ControlType]::CheckBox) } '找不到启用下载目录监视开关'
    if ($watchToggle.GetCurrentPattern($toggle).Current.ToggleState -ne [Windows.Automation.ToggleState]::On) {
        $watchToggle.GetCurrentPattern($toggle).Toggle()
    }
    $null = Wait-Ui { (Read-IniText) -match '(?m)^watchEnabled=1\s*$' } '无法开启下载监视' 8
    $silentStatus = Wait-Status '静默解压（不显示进度/结果窗口）' 12
    $firstPid = Wait-WatchPid 0 12

    $silentToggle.GetCurrentPattern($toggle).Toggle()
    $null = Wait-Ui { (Read-IniText) -match '(?m)^watchSilent=0\s*$' } '无法关闭静默解压' 8
    $flowStatus = Wait-Status '按正常流程展示解压流程' 12
    $flowPid = Wait-WatchPid $firstPid 12
    Save-Window $window 'smartzip-watch-flow-option.png'
    Report 'watch_silent_option_ui_status' ([bool]$silentStatus -and [bool]$flowStatus -and $flowPid -ne $firstPid) (
        "silentStatus=" + [bool]$silentStatus + " flowStatus=" + [bool]$flowStatus + " restarted=" + ($flowPid -ne $firstPid))

    # Display-flow live extraction: right-click result dialog must appear, and record mode is 展示解压流程.
    Copy-Item -LiteralPath (Join-Path $OutDir 'display-ui.zip') (Join-Path $watchDir 'display-ui.zip') -Force
    $dialogHwnd = Wait-Ui {
        $h = [SzItem264Ui]::FindVisible([uint32]$flowPid, 'SmartZip - 解压结果通知')
        if ($h -ne [IntPtr]::Zero) { $h }
    } '展示流程模式没有出现解压结果通知界面' 30
    Save-Hwnd $dialogHwnd 'smartzip-watch-flow-display.png'
    $shownInUi = $dialogHwnd -ne [IntPtr]::Zero
    [void][SzItem264Ui]::ClickButton($dialogHwnd)
    $dismissed = Wait-Ui { [SzItem264Ui]::FindVisible([uint32]$flowPid, 'SmartZip - 解压结果通知') -eq [IntPtr]::Zero } '解压结果通知无法关闭' 10
    $extractedFlow = Wait-Ui { Test-Path -LiteralPath (Join-Path $watchDir 'ui-flow.txt') } '展示流程模式没有解出文件' 10
    $flowRecord = Wait-Ui {
        $recs = @(Read-Records (Join-Path $dataDir 'watch-records.txt'))
        $r = @($recs | Where-Object { $_.Name -eq 'display-ui.zip' -and $_.Result -eq '已解压' -and $_.Mode -eq '展示解压流程' }) | Select-Object -First 1
        if ($r) { $r }
    } '展示流程模式没有写入正确记录' 10
    Report 'watch_display_flow_shows_ui' ($shownInUi -and $dismissed -and $extractedFlow -and [bool]$flowRecord) (
        "shown=" + $shownInUi + " dismissed=" + $dismissed + " extracted=" + $extractedFlow + " record=" + [bool]$flowRecord)

    # Silent live extraction: no UI window and record mode is 静默后台.
    $silentToggle.GetCurrentPattern($toggle).Toggle()
    $null = Wait-Ui { (Read-IniText) -match '(?m)^watchSilent=1\s*$' } '无法重新开启静默解压' 8
    $null = Wait-Status '静默解压（不显示进度/结果窗口）' 12
    $silentPid = Wait-WatchPid $flowPid 12
    Copy-Item -LiteralPath (Join-Path $OutDir 'silent-ui.zip') (Join-Path $watchDir 'silent-ui.zip') -Force
    $script:sawUi = $false
    $silentDone = Wait-Ui {
        $titles = @([SzItem264Ui]::VisibleTitles([uint32]$silentPid))
        if ($titles.Count -gt 0) { $script:sawUi = $true }
        if (Test-Path -LiteralPath (Join-Path $watchDir 'ui-silent.txt')) { return $true }
    } '静默模式没有解出文件' 20
    $silentRecord = Wait-Ui {
        $recs = @(Read-Records (Join-Path $dataDir 'watch-records.txt'))
        $r = @($recs | Where-Object { $_.Name -eq 'silent-ui.zip' -and $_.Result -eq '已解压' -and $_.Mode -eq '静默后台' }) | Select-Object -First 1
        if ($r) { $r }
    } '静默模式没有写入正确记录' 10
    $null = Wait-Ui { Find-Text $window 'silent-ui.zip' } '记录表格没有自动刷新新记录' 10
    $pageViewer = Find-ByName $window '监听文件设置'
    if ($pageViewer) {
        try { $pageViewer.GetCurrentPattern([Windows.Automation.ScrollPattern]::Pattern).SetScrollPercent([Windows.Automation.ScrollPattern]::NoScroll, 100) } catch { }
    }
    Start-Sleep -Milliseconds 600
    Select-RowWithText $window 'display-ui.zip'
    $flowDetail = Wait-Ui {
        $detail = Find-ByName $window '记录详情' ([Windows.Automation.ControlType]::Edit)
        if ($detail -and $detail.GetCurrentPattern($valuePattern).Current.Value.Contains('方式：展示解压流程')) { $true }
    } '新记录详情没有显示展示解压流程' 8
    Save-Window $window 'smartzip-watch-records-mode.png'
    Report 'watch_silent_flow_no_ui_live' ($silentDone -and (-not $script:sawUi) -and [bool]$silentRecord -and [bool]$flowDetail) (
        "extracted=" + $silentDone + " sawUi=" + $script:sawUi + " record=" + [bool]$silentRecord + " tableDetail=" + [bool]$flowDetail)

    # Cleanup: disable watcher through settings so no background process is left behind.
    if ($watchToggle.GetCurrentPattern($toggle).Current.ToggleState -eq [Windows.Automation.ToggleState]::On) {
        $watchToggle.GetCurrentPattern($toggle).Toggle()
        try { $null = Wait-Ui { (Read-IniText) -match '(?m)^watchEnabled=0\s*$' } '清理时无法关闭下载监视' 8 } catch { }
    }
} catch { Report 'watch_ui_phase' $false $_.Exception.Message }
finally {
    try { Close-SettingsWindow $window } catch { }
    Start-Sleep -Milliseconds 500
    foreach ($p in @(Get-Process -Name SmartZip, SmartZip.Settings -ErrorAction SilentlyContinue)) {
        try {
            if ($p.Path -and ([IO.Path]::GetFullPath($p.Path)).StartsWith($ws, [StringComparison]::OrdinalIgnoreCase)) {
                if (!$p.HasExited) { $p.Kill() }
            }
        } catch { }
    }
    $watchPid = Get-WatchPid
    if ($watchPid -gt 0) { try { Stop-Process -Id $watchPid -Force -ErrorAction SilentlyContinue } catch { } }
}

if ($failed -gt 0) { exit 1 }
