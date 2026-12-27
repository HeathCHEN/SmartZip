# Targeted interactive VM check for download-watch records/toolbar layout.
# Verifies "重启监视" and "重试未完成项" live in the records toolbar above the table (with
# "清空记录"/"打开数据目录"), the separate "监视维护" section is gone, the "打开监视记录"
# button is gone, the tray menu has no "打开监视记录", 900x700 layout scrolls without overlap,
# and the embedded records table still displays and auto-refreshes. Uses synthetic data only.
param(
    [Parameter(Mandatory)][string]$Package,
    [string]$OutDir = '',
    [string]$ScreenshotDir = ''
)
$ErrorActionPreference = 'Stop'
# 统一隔离 LOCALAPPDATA/TEMP，测试不得写入真实用户预览缓存目录。
. (Join-Path $PSScriptRoot 'isolate-test-env.ps1')
$null = Initialize-TestIsolation -Name 'test-item265-watch-layout-ui'
# 测试夹具删除走永久删除，避免污染真实回收站（产品正常运行时无此变量）。
$env:SMARTZIP_TEST_PERMANENT_DELETE = '1'
$packagePath = (Resolve-Path -LiteralPath $Package).Path
if (!$OutDir) { $OutDir = Join-Path ([IO.Path]::GetTempPath()) ('sz-item265-ui-' + [guid]::NewGuid().ToString('N')) }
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
$localAppData = Join-Path $OutDir 'localappdata'
New-Item -ItemType Directory -Path $localAppData -Force | Out-Null
$env:LOCALAPPDATA = $localAppData
. (Join-Path $PSScriptRoot 'watch-test-session.ps1'); Start-SmartZipWatchTestSession
$dataDir = Join-Path $localAppData 'SmartZip'
$enc = New-Object System.Text.UTF8Encoding($false)
$lines = [Environment]::NewLine
$baseline = @(
    '[set]', ('zipDir=' + (Join-Path $ws '7-zip')), 'autoUpdate=0', 'resultNotify=0',
    'openFolderAfter=0', 'cmdLog=0', 'logLevel=0', 'watchEnabled=0', 'appearance=light',
    'watchAuto=0', 'watchSilent=1', 'watchRecursive=0', 'watchInterval=3600', 'watchStable=3600'
) -join $lines
[IO.File]::WriteAllText($iniPath, $baseline + $lines, [Text.Encoding]::Unicode)

Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes, WindowsBase, System.Drawing, System.Windows.Forms
Add-Type @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Text;
public static class SzItem265Ui {
    [DllImport("user32.dll")] public static extern bool PrintWindow(IntPtr window, IntPtr context, uint flags);
    [DllImport("user32.dll")] public static extern bool MoveWindow(IntPtr window, int x, int y, int width, int height, bool repaint);
    [DllImport("user32.dll")] public static extern bool SetCursorPos(int x, int y);
    [DllImport("user32.dll")] public static extern void mouse_event(uint flags, uint dx, uint dy, uint data, UIntPtr extra);
    [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int n);
    [DllImport("kernel32.dll")] public static extern IntPtr GetConsoleWindow();
    [DllImport("user32.dll")] public static extern IntPtr SendMessage(IntPtr h, uint msg, IntPtr w, IntPtr l);
    [DllImport("user32.dll")] public static extern int GetMenuItemCount(IntPtr menu);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern int GetMenuString(IntPtr menu, uint item, StringBuilder sb, int max, uint flags);
    [DllImport("user32.dll")] public static extern uint GetMenuItemID(IntPtr menu, int pos);
    public static string[] MenuItems(IntPtr hwnd) {
        IntPtr menu = SendMessage(hwnd, 0x01E1, IntPtr.Zero, IntPtr.Zero);
        if (menu == IntPtr.Zero) return new string[0];
        int count = GetMenuItemCount(menu);
        var list = new List<string>();
        for (int i = 0; i < count; i++) {
            var sb = new StringBuilder(256);
            GetMenuString(menu, (uint)i, sb, sb.Capacity, 0x0400);
            uint id = GetMenuItemID(menu, i);
            list.Add(i + "|" + id + "|" + sb.ToString());
        }
        return list.ToArray();
    }
}
'@
[void][SzItem265Ui]::ShowWindow([SzItem265Ui]::GetConsoleWindow(), 6)

$types = [Windows.Automation.TreeScope]
$uia = [Windows.Automation.AutomationElement]
$invoke = [Windows.Automation.InvokePattern]::Pattern
$valuePattern = [Windows.Automation.ValuePattern]::Pattern
$selectionItem = [Windows.Automation.SelectionItemPattern]::Pattern
$windowPattern = [Windows.Automation.WindowPattern]::Pattern
$expand = [Windows.Automation.ExpandCollapsePattern]::Pattern
$scroll = [Windows.Automation.ScrollPattern]::Pattern
$buttonType = [Windows.Automation.ControlType]::Button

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
    $button = Wait-Ui { Find-ByName $parent $name ([Windows.Automation.ControlType]::Button) } "找不到按钮 $name"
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
function Rect($element) {
    return $element.Current.BoundingRectangle
}
function Overlaps($a, $b) {
    return -not ($a.Right -le $b.Left + 0.5 -or $b.Right -le $a.Left + 0.5 -or $a.Bottom -le $b.Top + 0.5 -or $b.Bottom -le $a.Top + 0.5)
}
function Is-OnScreen($window, $element) {
    if (!$element) { return $false }
    try {
        if ($element.Current.IsOffscreen) { return $false }
        $r = $element.Current.BoundingRectangle
        $w = $window.Current.BoundingRectangle
        return $r.Width -gt 0 -and $r.Height -gt 0 -and $r.Bottom -gt $w.Top -and $r.Top -lt $w.Bottom -and
            $r.Right -gt $w.Left -and $r.Left -lt $w.Right
    } catch { return $false }
}
function Save-Window($window, [string]$name) {
    if (!$ScreenshotDir) { return }
    [void](New-Item -ItemType Directory -Path $ScreenshotDir -Force)
    $rect = $window.Current.BoundingRectangle
    $bitmap = [Drawing.Bitmap]::new([int]$rect.Width, [int]$rect.Height)
    $graphics = [Drawing.Graphics]::FromImage($bitmap)
    try {
        $context = $graphics.GetHdc()
        try {
            if (![SzItem265Ui]::PrintWindow([IntPtr]$window.Current.NativeWindowHandle, $context, 2)) { throw "截图失败 $name" }
        } finally { $graphics.ReleaseHdc($context) }
        $bitmap.Save((Join-Path $ScreenshotDir $name), [Drawing.Imaging.ImageFormat]::Png)
    } finally { $graphics.Dispose(); $bitmap.Dispose() }
}
function Save-DesktopRect([double]$x, [double]$y, [double]$width, [double]$height, [string]$name) {
    if (!$ScreenshotDir) { return }
    [void](New-Item -ItemType Directory -Path $ScreenshotDir -Force)
    $pad = 16
    $bounds = [Windows.Forms.Screen]::PrimaryScreen.Bounds
    $left = [Math]::Max(0, [int]($x - $pad))
    $top = [Math]::Max(0, [int]($y - $pad))
    $right = [Math]::Min($bounds.Width, [int]($x + $width + $pad))
    $bottom = [Math]::Min($bounds.Height, [int]($y + $height + $pad))
    $w = [Math]::Max(1, $right - $left)
    $h = [Math]::Max(1, $bottom - $top)
    $bitmap = [Drawing.Bitmap]::new($w, $h)
    $graphics = [Drawing.Graphics]::FromImage($bitmap)
    try {
        $graphics.CopyFromScreen($left, $top, 0, 0, [Drawing.Size]::new($w, $h))
        $bitmap.Save((Join-Path $ScreenshotDir $name), [Drawing.Imaging.ImageFormat]::Png)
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
    Get-Process SmartZip, SmartZip.Settings -ErrorAction SilentlyContinue | Where-Object {
        try { $_.Path -eq $exe -or $_.Path -eq $settingsExe } catch { $false }
    } | ForEach-Object {
        try { if (!$_.HasExited) { $_.Kill() } } catch { }
    }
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
    try { $row.GetCurrentPattern($selectionItem).Select() } catch { throw ("无法选中行 " + $text + "：" + $_.Exception.Message) }
}
function Set-PageScrollBottom($window) {
    $viewer = Wait-Ui { Find-ByName $window '监听文件设置' } '找不到下载监视页面滚动容器'
    try {
        $pattern = $viewer.GetCurrentPattern($scroll)
        $pattern.SetScrollPercent([Windows.Automation.ScrollPattern]::NoScroll, 100)
        Start-Sleep -Milliseconds 400
        return $pattern
    } catch { return $null }
}
function Find-OverflowWindow {
    foreach ($w in $uia::RootElement.FindAll($types::Children, [Windows.Automation.Condition]::TrueCondition)) {
        try {
            if ($w.Current.ClassName -eq 'TopLevelWindowForOverflowXamlIsland' -and -not $w.Current.IsOffscreen) {
                $r = $w.Current.BoundingRectangle
                if (-not [double]::IsNaN($r.Left) -and $r.Width -gt 0 -and $r.Height -gt 0) { return $w }
            }
        } catch { }
    }
}
function Scroll-ElementNearTop($window, $element, [int]$topPad = 8) {
    $viewer = Wait-Ui { Find-ByName $window '监听文件设置' } '找不到下载监视页面滚动容器'
    $sp = $viewer.GetCurrentPattern($scroll)
    for ($i = 0; $i -lt 6; $i++) {
        try {
            $v = $viewer.Current.BoundingRectangle
            $r = $element.Current.BoundingRectangle
            $delta = $r.Top - ($v.Top + $topPad)
            if ([Math]::Abs($delta) -le 8) { return $true }
            $cur = $sp.Current
            if ($cur.VerticalViewSize -le 0 -or $cur.VerticalScrollPercent -lt 0) { return $false }
            $total = $v.Height / ($cur.VerticalViewSize / 100.0)
            $p = $cur.VerticalScrollPercent + ($delta / $total) * 100.0
            if ($p -lt 0) { $p = 0 }
            if ($p -gt 100) { $p = 100 }
            $sp.SetScrollPercent([Windows.Automation.ScrollPattern]::NoScroll, $p)
        } catch { return $false }
        Start-Sleep -Milliseconds 300
    }
    return $true
}
function New-RecordLine([string]$time, [string]$name, [string]$sourceDir, [string]$result, [string]$reason, [string]$output) {
    return ("record`t" + $time + "`t" + (Join-Path $sourceDir $name) + "`t" + $name + "`t" + $sourceDir + "`t" + $result + "`t" + $reason + "`t" + $output)
}

$failed = 0
$proc = $null
$win = $null
$watchProc = $null
function Report([string]$name, [bool]$ok, [string]$detail) {
    Write-Output ("CASE|$name|" + $(if ($ok) { 'PASS' } else { 'FAIL' }) + "|" + $detail)
    if (!$ok) { $script:failed++ }
}

# ---------- 265-1/2: bottom layout/button set + records display/refresh ----------
try {
    New-Item -ItemType Directory -Path $dataDir -Force | Out-Null
    $filesDir = Join-Path $OutDir 'files'
    New-Item -ItemType Directory -Path $filesDir -Force | Out-Null
    Set-Content -LiteralPath (Join-Path $filesDir 'good.zip') -Value 'zip' -Encoding ASCII
    Set-Content -LiteralPath (Join-Path $filesDir 'locked.zip') -Value 'zip' -Encoding ASCII
    Set-Content -LiteralPath (Join-Path $filesDir 'c.zip') -Value 'zip' -Encoding ASCII
    Set-Content -LiteralPath (Join-Path $filesDir 'good.txt') -Value 'extracted' -Encoding ASCII
    $recordLines = @(
        "version`t1",
        (New-RecordLine '2026-12-18 01:00:08' 'good.zip' $filesDir '已解压' '' (Join-Path $filesDir 'good.txt')),
        (New-RecordLine '2026-12-18 01:01:00' 'locked.zip' $filesDir '跳过' '密码错误或压缩包已加密' ''),
        (New-RecordLine '2026-12-18 01:02:00' 'c.zip' $filesDir '失败' '磁盘空间不足' '')
    )
    [IO.File]::WriteAllText((Join-Path $dataDir 'watch-records.txt'), ($recordLines -join "`r`n") + "`r`n", $enc)

    $proc = Start-SmartZip
    $win = Wait-Settings 15
    $handle = [IntPtr]$win.Current.NativeWindowHandle
    [void][SzItem265Ui]::MoveWindow($handle, 60, 40, 900, 700, $true)
    Start-Sleep -Milliseconds 600
    Select-Page $win '监听文件' '文件处理'
    $table = Wait-Ui { Find-ByName $win '监视记录' ([Windows.Automation.ControlType]::DataGrid) } '下载监视页没有嵌入监视记录表格'
    $null = Wait-Ui { Find-Text $win 'good.zip' } '表格没有显示 good.zip 记录'

    # Scroll to the bottom of the page at 900x700: the page must be scrollable to reach the records.
    # The table/detail panes now grow with the viewport height, so afterwards scroll the records
    # heading back to the top to verify the maintenance toolbar buttons stay on screen above the table.
    $scrollPattern = Set-PageScrollBottom $win
    $scrollOk = $scrollPattern -and $scrollPattern.Current.VerticallyScrollable -and
        $scrollPattern.Current.VerticalScrollPercent -ge 99 -and $scrollPattern.Current.VerticalViewSize -lt 100
    $recordsHeading = Wait-Ui { Find-Text $win '监视记录' } '找不到监视记录标题'
    $null = Scroll-ElementNearTop $win $recordsHeading 8
    Start-Sleep -Milliseconds 250
    $clearBtn = Wait-Ui { Find-ByName $win '清空记录' $buttonType } '找不到清空记录按钮' 8
    $openDirBtn = Wait-Ui { Find-ByName $win '打开数据目录' $buttonType } '找不到打开数据目录按钮' 8
    $restartBtn = Wait-Ui { Find-ByName $win '重启监视' $buttonType } '找不到重启监视按钮' 8
    $retryBtn = Wait-Ui { Find-ByName $win '重试未完成项' $buttonType } '找不到重试未完成项按钮' 8
    $openLogBtn = Find-ByName $win '打开监视记录' $buttonType
    $maintHeading = Find-Text $win '监视维护'
    $tableRect = Rect $table
    $recordsHeadingRect = Rect $recordsHeading
    $clearRect = Rect $clearBtn
    $openDirRect = Rect $openDirBtn
    $restartRect = Rect $restartBtn
    $retryRect = Rect $retryBtn
    $winRect = $win.Current.BoundingRectangle
    # At 900x700 the WrapPanel may wrap the last toolbar button to a second line; every button
    # must still stay in the toolbar area above the records table.
    $sameRow = ([Math]::Abs($restartRect.Top - $clearRect.Top) -le 12) -and
        ([Math]::Abs($openDirRect.Top - $clearRect.Top) -le 12)
    $toolbarAboveTable = $restartRect.Bottom -le ($tableRect.Top + 1) -and $retryRect.Bottom -le ($tableRect.Top + 1) -and
        $clearRect.Bottom -le ($tableRect.Top + 1) -and $retryRect.Top -ge ($clearRect.Top - 2)
    $noOverlap = -not (Overlaps $restartRect $retryRect) -and -not (Overlaps $restartRect $clearRect) -and
        -not (Overlaps $restartRect $openDirRect) -and -not (Overlaps $retryRect $openDirRect) -and
        -not (Overlaps $retryRect $clearRect)
    $insideWindow = $restartRect.Right -le ($winRect.Right + 0.5) -and $retryRect.Right -le ($winRect.Right + 0.5) -and
        $clearRect.Right -le ($winRect.Right + 0.5) -and $openDirRect.Right -le ($winRect.Right + 0.5) -and
        $restartRect.Left -ge ($winRect.Left - 0.5) -and $retryRect.Left -ge ($winRect.Left - 0.5)
    $bothOnScreen = (Is-OnScreen $win $restartBtn) -and (Is-OnScreen $win $retryBtn) -and
        (Is-OnScreen $win $clearBtn) -and (Is-OnScreen $win $openDirBtn) -and (Is-OnScreen $win $table)
    $headingGone = -not $maintHeading
    $noOpenLog = (-not $openLogBtn) -and (-not (Find-ByName $win '打开监视记录' $buttonType))
    $layoutOk = $sameRow -and $toolbarAboveTable -and $noOverlap -and $insideWindow -and $bothOnScreen -and
        $scrollOk -and $headingGone -and $noOpenLog
    Save-Window $win 'smartzip-watch-records-refreshed.png'
    Report 'watch_toolbar_maintenance_buttons' $layoutOk (
        "tableTop=" + $tableRect.Top + " clearTop=" + $clearRect.Top + " restartTop=" + $restartRect.Top +
        " retryTop=" + $retryRect.Top + " sameRow=" + $sameRow + " aboveTable=" + $toolbarAboveTable +
        " noOverlap=" + $noOverlap + " inside=" + $insideWindow + " onScreen=" + $bothOnScreen +
        " scroll=" + $scrollOk + " mHeadingGone=" + $headingGone + " noOpenLog=" + $noOpenLog)

    # Records still display details and auto-refresh new rows.
    Select-RowWithText $win 'c.zip'
    $detailFails = Wait-Ui {
        $detail = Find-ByName $win '记录详情' ([Windows.Automation.ControlType]::Edit)
        if ($detail) {
            $text = $detail.GetCurrentPattern($valuePattern).Current.Value
            if ($text.Contains('c.zip') -and $text.Contains('失败') -and $text.Contains('磁盘空间不足')) { $text }
        }
    } '记录详情没有显示选中记录'
    Set-PageScrollBottom $win | Out-Null
    $newLine = New-RecordLine '2026-12-18 01:05:00' 'new-arrival.zip' $filesDir '已解压' '' (Join-Path $filesDir 'new-arrival')
    [IO.File]::AppendAllText((Join-Path $dataDir 'watch-records.txt'), $newLine + "`r`n", $enc)
    $null = Wait-Ui { Find-Text $win 'new-arrival.zip' } '新记录没有自动刷新到表格' 10
    $newCount = Wait-Ui { Find-Text $win '共 4 条记录' } '记录计数没有随新记录刷新' 5
    $headersOk = (Find-Text $win '时间') -and (Find-Text $win '文件名') -and (Find-Text $win '来源目录') -and (Find-Text $win '结果') -and (Find-Text $win '原因')
    Save-Window $win 'smartzip-watch-records-refreshed.png'
    Report 'watch_records_display_and_refresh' ([bool]$detailFails -and [bool]$newCount -and [bool]$headersOk) (
        "detail=" + [bool]$detailFails + " refreshedCount=" + [bool]$newCount + " headers=" + [bool]$headersOk)
} catch { Report 'watch_layout_phase' $false $_.Exception.Message }
finally { Close-SettingsWindow $win; $proc = $null; $win = $null }

# ---------- 265-3: watcher tray menu no longer has "打开监视记录" ----------
try {
    # Use a synthetic isolated workspace/LOCALAPPDATA and watcher-enabled config for the tray menu.
    if (Test-Path -LiteralPath $dataDir) { Remove-Item -LiteralPath $dataDir -Recurse -Force }
    New-Item -ItemType Directory -Path $dataDir -Force | Out-Null
    $watchDir = Join-Path $OutDir 'downloads'
    New-Item -ItemType Directory -Path $watchDir -Force | Out-Null
    $watchIni = @(
        '[set]', ('zipDir=' + (Join-Path $ws '7-zip')), 'autoUpdate=0', 'resultNotify=0',
        'openFolderAfter=0', 'cmdLog=0', 'logLevel=0', 'watchEnabled=1', 'appearance=light',
        'watchAuto=0', 'watchSilent=1', 'watchRecursive=0', 'watchInterval=3600', 'watchStable=3600'
    ) -join "`r`n"
    [IO.File]::WriteAllText($iniPath, $watchIni + "`r`n`r`n[watchDirs]`r`n1=$watchDir`r`n", [Text.Encoding]::Unicode)
    $watchProc = Start-SmartZip @('--watch')
    $watchPid = Wait-Ui {
        $pidFile = Join-Path $dataDir 'watch.pid'
        if (Test-Path -LiteralPath $pidFile) {
            $value = [int](([IO.File]::ReadAllText($pidFile)).Trim())
            if ($value -gt 0 -and (Get-Process -Id $value -ErrorAction SilentlyContinue)) { $value }
        }
    } '下载监视进程没有启动' 15
    Start-Sleep -Milliseconds 1200

    $overflow = Find-OverflowWindow
    if (-not $overflow) {
        $tray = Wait-Ui {
            foreach ($w in $uia::RootElement.FindAll($types::Children, [Windows.Automation.Condition]::TrueCondition)) {
                try { if ($w.Current.ClassName -eq 'Shell_TrayWnd') { return $w } } catch { }
            }
        } '找不到任务栏'
        $showHidden = Wait-Ui { Find-ByName $tray '显示隐藏的图标' $buttonType } '找不到显示隐藏的图标按钮'
        $showHidden.GetCurrentPattern($invoke).Invoke()
        $overflow = Wait-Ui { Find-OverflowWindow } '托盘溢出窗口没有打开' 6
    }
    $icon = Wait-Ui {
        foreach ($w in $overflow.FindAll($types::Descendants, [Windows.Automation.Condition]::TrueCondition)) {
            try {
                if ($w.Current.Name -match 'SmartZip|下载监视') {
                    $r = $w.Current.BoundingRectangle
                    if (-not [double]::IsNaN($r.Left) -and $r.Width -gt 0 -and $r.Height -gt 0) { return $w }
                }
            } catch { }
        }
    } '托盘里找不到 SmartZip 下载监视图标' 10
    $ir = $icon.Current.BoundingRectangle
    $x = [int][Math]::Round($ir.Left + $ir.Width / 2)
    $y = [int][Math]::Round($ir.Top + $ir.Height / 2)
    [SzItem265Ui]::SetCursorPos($x, $y) | Out-Null
    Start-Sleep -Milliseconds 200
    [SzItem265Ui]::mouse_event(0x0008, 0, 0, 0, [UIntPtr]::Zero)
    Start-Sleep -Milliseconds 100
    [SzItem265Ui]::mouse_event(0x0010, 0, 0, 0, [UIntPtr]::Zero)
    $menuWin = Wait-Ui {
        foreach ($w in $uia::RootElement.FindAll($types::Children, [Windows.Automation.Condition]::TrueCondition)) {
            try {
                if ($w.Current.ClassName -eq '#32768' -and $w.Current.ProcessId -eq $watchPid) { return $w }
            } catch { }
        }
    } '托盘右键菜单没有弹出' 8
    $menuHwnd = [IntPtr]$menuWin.Current.NativeWindowHandle
    $rawItems = @([SzItem265Ui]::MenuItems($menuHwnd))
    $labels = @()
    foreach ($item in $rawItems) {
        $parts = $item -split '\|', 3
        if ($parts.Count -ge 3 -and $parts[2]) { $labels += $parts[2] }
    }
    $expectedTray = @('打开 SmartZip 设置', '暂停监视', '立即扫描', '退出下载监视')
    $trayMatches = ($labels.Count -eq $expectedTray.Count) -and
        (@(Compare-Object $labels $expectedTray -SyncWindow 0).Count -eq 0)
    $noOpenLog = -not (@($rawItems | Where-Object { $_ -like '*打开监视记录*' }).Count)
    $menuRect = $menuWin.Current.BoundingRectangle
    Save-DesktopRect $menuRect.Left $menuRect.Top $menuRect.Width $menuRect.Height 'smartzip-watch-tray-menu.png'
    [System.Windows.Forms.SendKeys]::SendWait('{ESC}')
    Start-Sleep -Milliseconds 300
    Report 'tray_menu_no_open_watch_records' ($trayMatches -and $noOpenLog) (
        "labels=[" + ($labels -join ',') + "] noOpenLog=" + $noOpenLog)
} catch { Report 'watch_tray_phase' $false $_.Exception.Message }
finally {
    if ($watchProc -and !$watchProc.HasExited) { try { $watchProc.Kill() } catch { } }
    $watchPidFile = Join-Path $dataDir 'watch.pid'
    if (Test-Path -LiteralPath $watchPidFile) {
        try {
            $value = [int](([IO.File]::ReadAllText($watchPidFile)).Trim())
            if ($value -gt 0) { Stop-Process -Id $value -Force -ErrorAction SilentlyContinue }
        } catch { }
    }
    Get-Process SmartZip, SmartZip.Settings -ErrorAction SilentlyContinue | Where-Object {
        try { $_.Path -eq $exe -or $_.Path -eq $settingsExe } catch { $false }
    } | ForEach-Object {
        try { if (!$_.HasExited) { $_.Kill() } } catch { }
    }
}

if ($failed -gt 0) { exit 1 }
