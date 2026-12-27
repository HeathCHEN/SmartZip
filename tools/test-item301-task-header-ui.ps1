# 定向界面验证（任务列表表头圆角，Win11 测试机 SmartZipTest11 交互桌面运行）：
# 设置 → 任务日志 → 任务列表 的「最近任务」表格表头左上/右上圆角；
# 明暗主题下截图 + 局部放大 + 像素采样；表头列、表体滚动、选中详情、追加任务自动刷新；
# 同时确认只影响任务列表表格，不破坏标题栏/其他控件。使用合成任务日志与隔离工作区。
param(
    [Parameter(Mandatory)][string]$Package,
    [string]$OutDir = ''
)
$ErrorActionPreference = 'Stop'
# 统一隔离 LOCALAPPDATA/TEMP，测试不得写入真实用户预览缓存目录。
. (Join-Path $PSScriptRoot 'isolate-test-env.ps1')
$null = Initialize-TestIsolation -Name 'test-item301-task-header-ui'
# 测试夹具删除走永久删除，避免污染真实回收站（产品正常运行时无此变量）。
$env:SMARTZIP_TEST_PERMANENT_DELETE = '1'
$packagePath = (Resolve-Path -LiteralPath $Package).Path
if (!$OutDir) { $OutDir = Join-Path ([IO.Path]::GetTempPath()) ('sz-item301-task-header-ui-' + [guid]::NewGuid().ToString('N')) }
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
$logPath = Join-Path $ws 'SmartZip.log'
$localAppData = Join-Path $OutDir 'localappdata'
New-Item -ItemType Directory -Path $localAppData -Force | Out-Null
$env:LOCALAPPDATA = $localAppData
$enc = New-Object System.Text.UTF8Encoding($false)
$lines = [Environment]::NewLine

function Write-Ini([string]$appearance) {
    $ini = @(
        '[set]',
        ('zipDir=' + (Join-Path $ws '7-zip')),
        'autoUpdate=0', 'resultNotify=0', 'openFolderAfter=0', 'cmdLog=0', 'logLevel=0',
        'logMax=9999', 'watchEnabled=0', ('appearance=' + $appearance)
    ) -join "`r`n"
    [IO.File]::WriteAllText($iniPath, $ini + "`r`n", $enc)
}
function New-TaskBlock([string]$filesDir, [int]$index, [string]$result = '成功') {
    $name = ('task-{0:00}.zip' -f $index)
    $src = Join-Path $filesDir $name
    $id = ('{0:00000000}-0000-4000-8000-{0:000000000000}' -f $index)
    $total = 15000 + $index
    return @(
        ("[2026-12-17 12:" + ('{0:00}' -f $index) + ":00] " + $src)
        ("  结果: " + $result)
        ("  任务: " + $id + " x")
        '  计时: 1'
        '  提交: 1000000000000'
        '  开始: 1000000000000'
        ('  结束: ' + (1000000000000 + $total))
        ('  总耗时: ' + $total)
        '  阶段: 1 0 0 200 ok group 读取配置'
        '  阶段: 2 1 0 150 ok normal 实际解压'
        '  阶段: 3 1 150 3000 ok normal 输出整理'
        ('  输入: ' + $src)
    ) -join $lines
}
function Seed-TaskLog([int]$count = 12) {
    $filesDir = Join-Path $OutDir 'files'
    New-Item -ItemType Directory -Path $filesDir -Force | Out-Null
    $blocks = @()
    for ($i = 1; $i -le $count; $i++) {
        $blocks += (New-TaskBlock $filesDir $i)
    }
    $text = ($blocks -join "`n===== SmartZip log =====`n") + "`n===== SmartZip log =====`n"
    [IO.File]::WriteAllText($logPath, $text, $enc)
    return $filesDir
}

Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes, WindowsBase, System.Drawing, System.Windows.Forms
Add-Type @'
using System;
using System.Runtime.InteropServices;
public static class SzTaskHeaderNative {
    [DllImport("user32.dll")] public static extern bool PrintWindow(IntPtr window, IntPtr context, uint flags);
    [DllImport("user32.dll")] public static extern bool MoveWindow(IntPtr window, int x, int y, int width, int height, bool repaint);
    [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr hWnd);
    [DllImport("user32.dll")] public static extern bool SetWindowPos(IntPtr hWnd, IntPtr after, int x, int y, int cx, int cy, uint flags);
    [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);
    [DllImport("kernel32.dll")] public static extern IntPtr GetConsoleWindow();
}
'@
[void][SzTaskHeaderNative]::ShowWindow([SzTaskHeaderNative]::GetConsoleWindow(), 6)

$types = [Windows.Automation.TreeScope]
$uia = [Windows.Automation.AutomationElement]
$invoke = [Windows.Automation.InvokePattern]::Pattern
$valuePattern = [Windows.Automation.ValuePattern]::Pattern
$selectionItem = [Windows.Automation.SelectionItemPattern]::Pattern
$windowPattern = [Windows.Automation.WindowPattern]::Pattern
$expand = [Windows.Automation.ExpandCollapsePattern]::Pattern
$scrollPattern = [Windows.Automation.ScrollPattern]::Pattern
$togglePattern = [Windows.Automation.TogglePattern]::Pattern

function Find-ByName($parent, [string]$name, $controlType = $null) {
    if (!$parent) { return }
    $match = [Windows.Automation.PropertyCondition]::new($uia::NameProperty, $name)
    if ($controlType) {
        $type = [Windows.Automation.PropertyCondition]::new($uia::ControlTypeProperty, $controlType)
        $match = [Windows.Automation.AndCondition]::new($match, $type)
    }
    try { $parent.FindFirst($types::Descendants, $match) } catch [Windows.Automation.ElementNotAvailableException] { }
}
function Find-Text($parent, [string]$name) { return Find-ByName $parent $name ([Windows.Automation.ControlType]::Text) }
function Wait-Ui([scriptblock]$probe, [string]$message, [int]$seconds = 12) {
    $until = (Get-Date).AddSeconds($seconds)
    do {
        try { $result = & $probe; if ($result) { return $result } } catch [Windows.Automation.ElementNotAvailableException] { }
        Start-Sleep -Milliseconds 120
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
function Get-TaskTable($window) { return Find-ByName $window '最近任务' ([Windows.Automation.ControlType]::DataGrid) }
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
function Get-HeaderCells($table) {
    $cond = [Windows.Automation.PropertyCondition]::new($uia::ControlTypeProperty, [Windows.Automation.ControlType]::HeaderItem)
    $found = $table.FindAll($types::Descendants, $cond)
    $list = @()
    foreach ($element in $found) { $list += $element }
    return @($list | Sort-Object { $_.Current.BoundingRectangle.Left })
}
function Capture-Screen {
    $bounds = [Windows.Forms.Screen]::PrimaryScreen.Bounds
    $bitmap = [Drawing.Bitmap]::new($bounds.Width, $bounds.Height)
    $graphics = [Drawing.Graphics]::FromImage($bitmap)
    try { $graphics.CopyFromScreen(0, 0, 0, 0, $bounds.Size) } finally { $graphics.Dispose() }
    return $bitmap
}
function Save-Crop($bitmap, [int]$x, [int]$y, [int]$w, [int]$h, [string]$name, [int]$scale = 1) {
    $x = [Math]::Max(0, $x); $y = [Math]::Max(0, $y)
    $w = [Math]::Min([Math]::Max(1, $w), $bitmap.Width - $x)
    $h = [Math]::Min([Math]::Max(1, $h), $bitmap.Height - $y)
    $crop = $bitmap.Clone([Drawing.Rectangle]::new($x, $y, $w, $h), $bitmap.PixelFormat)
    try {
        if ($scale -le 1) {
            $crop.Save((Join-Path $shots $name), [Drawing.Imaging.ImageFormat]::Png)
        } else {
            $big = [Drawing.Bitmap]::new($w * $scale, $h * $scale)
            $graphics = [Drawing.Graphics]::FromImage($big)
            try {
                $graphics.InterpolationMode = [Drawing.Drawing2D.InterpolationMode]::NearestNeighbor
                $graphics.PixelOffsetMode = [Drawing.Drawing2D.PixelOffsetMode]::Half
                $graphics.DrawImage($crop, 0, 0, $w * $scale, $h * $scale)
                $big.Save((Join-Path $shots $name), [Drawing.Imaging.ImageFormat]::Png)
            } finally { $graphics.Dispose(); $big.Dispose() }
        }
    } finally { $crop.Dispose() }
}
function Get-Pixel($bitmap, [int]$x, [int]$y) {
    $x = [Math]::Max(0, [Math]::Min($bitmap.Width - 1, $x))
    $y = [Math]::Max(0, [Math]::Min($bitmap.Height - 1, $y))
    $c = $bitmap.GetPixel($x, $y)
    return @($c.R, $c.G, $c.B)
}
function Color-Diff($a, $b) {
    return [Math]::Max([Math]::Abs([int]$a[0] - [int]$b[0]),
        [Math]::Max([Math]::Abs([int]$a[1] - [int]$b[1]), [Math]::Abs([int]$a[2] - [int]$b[2])))
}
function Find-HeaderFillBounds($bitmap, $headerRect, $tableRect) {
    $left = [int]$headerRect.Left
    $top = [int]$headerRect.Top
    $headerY = $top + [Math]::Min([int]$headerRect.Height - 3, 16)
    $outside = Get-Pixel $bitmap ($left - 4) $headerY
    $scanEnd = [Math]::Min($bitmap.Width - 1, [int]$tableRect.Left + [int]$tableRect.Width + 40)
    $gapRun = 0
    $right = $left
    for ($x = $left + 80; $x -le $scanEnd; $x++) {
        $pixel = Get-Pixel $bitmap $x $headerY
        if ((Color-Diff $pixel $outside) -le 1) {
            $gapRun++
            if ($gapRun -ge 4) { $right = $x - $gapRun; break }
        } else {
            $gapRun = 0
            $right = $x
        }
    }
    return [pscustomobject]@{ Left = $left; Right = $right; Top = $top; Height = [int]$headerRect.Height }
}
function Test-CornerPixels($bitmap, $bounds, [bool]$leftSide, [string]$theme, [string]$which) {
    $h = [int]$bounds.Height
    $yCorner = [int]$bounds.Top + 1
    $yInside = [int]$bounds.Top + [Math]::Min($h - 3, 16)
    if ($leftSide) {
        $xCorner = [int]$bounds.Left + 1
        $xOutside = [int]$bounds.Left - 4
    } else {
        $xCorner = [int]$bounds.Right - 1
        $xOutside = [int]$bounds.Right + 4
    }
    $corner = Get-Pixel $bitmap $xCorner $yCorner
    $outsideCorner = Get-Pixel $bitmap $xOutside $yCorner
    $inside = Get-Pixel $bitmap $xCorner $yInside
    $outsideInside = Get-Pixel $bitmap $xOutside $yInside
    $cornerDiff = Color-Diff $corner $outsideCorner
    $insideDiff = Color-Diff $inside $outsideInside
    $ok = ($cornerDiff -le 2) -and ($insideDiff -ge 2) -and ($cornerDiff -lt $insideDiff)
    Log ("PIXEL|$theme|$which|x=$xCorner,yCorner=$yCorner,yInside=$yInside" +
        " corner=$($corner -join ',') outsideCorner=$($outsideCorner -join ',')" +
        " inside=$($inside -join ',') outsideInside=$($outsideInside -join ',')" +
        " cornerDiff=$cornerDiff insideDiff=$insideDiff")
    return $ok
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
function Read-TaskDetailText($window) {
    $el = Find-ByName $window '任务文字详情'
    if (!$el) { return '' }
    try {
        $pattern = $el.GetCurrentPattern([Windows.Automation.TextPattern]::Pattern)
        return $pattern.DocumentRange.GetText(-1)
    } catch { }
    try { return $el.GetCurrentPattern($valuePattern).Current.Value } catch { return '' }
}
function Start-SmartZip { return Start-Process -FilePath $exe -WorkingDirectory $ws -PassThru -WindowStyle Hidden }
function Close-Settings($window) {
    if ($window) { try { $window.GetCurrentPattern($windowPattern).Close() } catch { } }
    $until = (Get-Date).AddSeconds(5)
    while ((Get-Date) -lt $until -and (Read-Window 'SmartZip 设置')) { Start-Sleep -Milliseconds 150 }
    Get-Process SmartZip, SmartZip.Settings -ErrorAction SilentlyContinue | Where-Object {
        try { $_.Path -eq $exe -or $_.Path -eq $settingsExe } catch { $false }
    } | ForEach-Object { try { if (!$_.HasExited) { $_.Kill() } } catch { } }
    Start-Sleep -Milliseconds 400
}

function Test-Theme([string]$theme, [string]$appearance) {
    $filesDir = Seed-TaskLog 25
    Write-Ini $appearance
    $proc = Start-SmartZip
    $window = $null
    try {
        $window = Wait-Settings 18
        [void][SzTaskHeaderNative]::MoveWindow([IntPtr]$window.Current.NativeWindowHandle, 80, 40, 1000, 820, $true)
        Start-Sleep -Milliseconds 500
        Select-Page $window '任务列表' '任务日志'
        $table = Wait-Ui { $t = Get-TaskTable $window; if ($t -and (Is-OnScreen $window $t) -and $t.Current.BoundingRectangle.Height -ge 120) { $t } } '任务列表表格不可见' 15
        $topTask = Join-Path $filesDir 'task-25.zip'
        $null = Wait-Ui { Find-Text $window $topTask } '任务列表没有显示最新任务' 12

        $hwnd = [IntPtr]$window.Current.NativeWindowHandle
        [void][SzTaskHeaderNative]::SetWindowPos($hwnd, [IntPtr](-1), 0, 0, 0, 0, 0x0003)
        [void][SzTaskHeaderNative]::SetForegroundWindow($hwnd)
        Start-Sleep -Milliseconds 350

        $headers = @(Get-HeaderCells $table)
        $labels = @($headers | ForEach-Object { $_.Current.Name })
        $rects = @($headers | ForEach-Object { $_.Current.BoundingRectangle })
        $headersOk = ($headers.Count -eq 4) -and (($labels -join ',') -eq '时间,输入,操作,状态') -and
            (@($rects | Where-Object { $_.Width -gt 0 -and $_.Height -ge 24 }).Count -eq 4)
        $topAligned = $true
        for ($i = 1; $i -lt $rects.Count; $i++) {
            if ([Math]::Abs($rects[$i].Top - $rects[0].Top) -gt 1) { $topAligned = $false }
        }
        $first = $rects[0]
        $last = $rects[$rects.Count - 1]
        $tableRect = $table.Current.BoundingRectangle
        $logo = "[$theme] headers=$($headers.Count) labels=[$($labels -join ',')] table=$([int]$tableRect.Width)x$([int]$tableRect.Height)"

        $bitmap = Capture-Screen
        try {
            $bounds = Find-HeaderFillBounds $bitmap $first $tableRect
            $fillWidth = [int]$bounds.Right - [int]$bounds.Left + 1
            $headerWidthOk = ($bounds.Right -gt $bounds.Left + 350) -and ($fillWidth -ge ([int]$tableRect.Width - 24))
            $pad = 10
            Save-Crop $bitmap ([int]$bounds.Left - $pad) ([int]$bounds.Top - $pad) ($fillWidth + $pad * 2) ([int]$bounds.Height + $pad * 2) ("task-header-$theme.png")
            Save-Crop $bitmap ([int]$tableRect.Left - 12) ([int]$tableRect.Top - 12) ([int]$tableRect.Width + 24) ([int]$tableRect.Height + 24) ("task-list-table-$theme.png")
            Save-Crop $bitmap ([int]$bounds.Left - 10) ([int]$bounds.Top - 10) 62 58 ("task-corner-top-left-$theme.png") 6
            Save-Crop $bitmap ([int]$bounds.Right - 50) ([int]$bounds.Top - 10) 62 58 ("task-corner-top-right-$theme.png") 6
            $leftOk = Test-CornerPixels $bitmap $bounds $true $theme 'topLeft'
            $rightOk = Test-CornerPixels $bitmap $bounds $false $theme 'topRight'
            if ($theme -eq 'light') {
                Save-Crop $bitmap ([int]$window.Current.BoundingRectangle.Left) ([int]$window.Current.BoundingRectangle.Top) ([int]$window.Current.BoundingRectangle.Width) ([int]$window.Current.BoundingRectangle.Height) ("settings-task-list-$theme.png")
            }
            Report ("task_list_header_corners_" + $theme) ($headersOk -and $topAligned -and $headerWidthOk -and $leftOk -and $rightOk) (
                $logo + " topAligned=$topAligned widthOk=$headerWidthOk fill=[$($bounds.Left)..$($bounds.Right)] width=$fillWidth" +
                " leftRounded=$leftOk rightRounded=$rightOk" +
                " firstRect=$([int]$first.Left),$([int]$first.Top),$([int]$first.Width)x$([int]$first.Height)" +
                " lastRect=$([int]$last.Left),$([int]$last.Top),$([int]$last.Width)x$([int]$last.Height)")
        } finally { $bitmap.Dispose() }

        if ($theme -eq 'light') {
            # 表体滚动 + 选中详情 + 追加任务自动刷新。
            $scrollOk = $false
            $sp = $null
            try {
                $sp = $table.GetCurrentPattern($scrollPattern)
                $scrollOk = $sp.Current.VerticallyScrollable -and $sp.Current.VerticalScrollPercent -lt 100
                if ($scrollOk) {
                    $sp.SetScrollPercent([Windows.Automation.ScrollPattern]::NoScroll, 100)
                    Start-Sleep -Milliseconds 350
                }
            } catch { }
            $bottomTask = Join-Path $filesDir 'task-01.zip'
            $bottomVisible = Wait-Ui { Find-Text $window $bottomTask } '滚动后没有显示最旧任务' 8
            Select-RowWithText $window $bottomTask
            $textTab = Wait-Ui { Find-ByName $window '显示文字详情' } '找不到文字详情页签' 8
            try {
                $tp = $textTab.GetCurrentPattern($togglePattern)
                if ($tp.Current.ToggleState -ne [Windows.Automation.ToggleState]::On) { $tp.Toggle() }
            } catch {
                try { $textTab.GetCurrentPattern($invoke).Invoke() } catch { }
            }
            $detail = Wait-Ui { $t = Read-TaskDetailText $window; if ($t.Contains('task-01.zip') -and $t.Contains('实际解压')) { $t } } '任务详情没有显示选中任务' 8
            if ($sp) { try { $sp.SetScrollPercent([Windows.Automation.ScrollPattern]::NoScroll, 0); Start-Sleep -Milliseconds 300 } catch { } }
            $newBlock = New-TaskBlock $filesDir 26
            $existing = [IO.File]::ReadAllText($logPath, [Text.Encoding]::UTF8)
            [IO.File]::WriteAllText($logPath, ($newBlock + "`n===== SmartZip log =====`n" + $existing), $enc)
            $newPath = Join-Path $filesDir 'task-26.zip'
            $newRow = Wait-Ui { Find-Text $window $newPath } '追加任务没有自动刷新到列表' 8
            $headersAfter = @(Get-HeaderCells $table)
            $headerCountStable = $headersAfter.Count -eq 4
            Report 'task_list_body_scroll_detail_refresh' ($scrollOk -and [bool]$bottomVisible -and [bool]$detail -and [bool]$newRow -and $headerCountStable) (
                "scrollable=$scrollOk bottomVisible=" + [bool]$bottomVisible + " detail=" + [bool]$detail +
                " newRow=" + [bool]$newRow + " headersStable=$headerCountStable")
        }
    } finally {
        try { if ($window) { [void][SzTaskHeaderNative]::SetWindowPos([IntPtr]$window.Current.NativeWindowHandle, [IntPtr](-2), 0, 0, 0, 0, 0x0003) } } catch { }
        Close-Settings $window
    }
}

try {
    Test-Theme 'light' 'light'
    Test-Theme 'dark' 'dark'
} catch {
    Report 'unexpected_error' $false $_.Exception.ToString()
} finally {
    Get-Process SmartZip, SmartZip.Settings -ErrorAction SilentlyContinue | Where-Object {
        try { $_.Path -eq $exe -or $_.Path -eq $settingsExe } catch { $false }
    } | ForEach-Object { try { if (!$_.HasExited) { $_.Kill() } } catch { } }
    $resultPath = Join-Path $OutDir 'item301-task-header-ui.log'
    [IO.File]::WriteAllText($resultPath, (($logLines -join "`r`n") + "`r`n"), (New-Object System.Text.UTF8Encoding($true)))
}
if ($script:failed -gt 0) { exit 1 }
exit 0
