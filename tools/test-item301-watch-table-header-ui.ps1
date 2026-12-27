# 定向界面验证（item 301 追加，Win11 测试机 SmartZipTest11 交互桌面运行）：
# 设置 → 任务日志 → 下载监视 的「监视记录」表格表头左上/右上圆角。
# 明暗主题下截图 + 局部放大 + 像素采样验证：表头首行顶部两角露出卡片背景，表体列宽、
# 滚动、选中详情与自动刷新不受影响。只使用合成记录与隔离工作区。
param(
    [Parameter(Mandatory)][string]$Package,
    [string]$OutDir = ''
)
$ErrorActionPreference = 'Stop'
# 统一隔离 LOCALAPPDATA/TEMP，测试不得写入真实用户预览缓存目录。
. (Join-Path $PSScriptRoot 'isolate-test-env.ps1')
$null = Initialize-TestIsolation -Name 'test-item301-watch-table-header-ui'
# 测试夹具删除走永久删除，避免污染真实回收站（产品正常运行时无此变量）。
$env:SMARTZIP_TEST_PERMANENT_DELETE = '1'
$packagePath = (Resolve-Path -LiteralPath $Package).Path
if (!$OutDir) { $OutDir = Join-Path ([IO.Path]::GetTempPath()) ('sz-item301-header-ui-' + [guid]::NewGuid().ToString('N')) }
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
New-Item -ItemType Directory -Path $dataDir -Force | Out-Null
$env:LOCALAPPDATA = $localAppData
$enc = New-Object System.Text.UTF8Encoding($false)

function Write-Ini([string]$appearance) {
    $lines = @(
        '[set]',
        ('zipDir=' + (Join-Path $ws '7-zip')),
        'autoUpdate=0', 'resultNotify=0', 'openFolderAfter=0', 'cmdLog=0', 'logLevel=0',
        'watchEnabled=0', ('appearance=' + $appearance)
    ) -join "`r`n"
    [IO.File]::WriteAllText($iniPath, $lines + "`r`n", $enc)
}
function Seed-Records {
    $filesDir = Join-Path $OutDir 'files'
    New-Item -ItemType Directory -Path $filesDir -Force | Out-Null
    $outLines = @('version`t1')
    $results = @('已解压', '已解压', '跳过', '失败', '已解压', '等待', '已解压', '已解压', '已解压', '已解压')
    for ($i = 1; $i -le 10; $i++) {
        $name = ('record-{0:00}.zip' -f $i)
        $src = Join-Path $filesDir $name
        $out = Join-Path $filesDir ('record-{0:00}' -f $i)
        $result = $results[$i - 1]
        $reason = if ($result -eq '失败') { '磁盘空间不足' } elseif ($result -eq '等待') { '分卷还没到齐' } else { '' }
        $mode = '静默后台'
        $outLines += ("record`t2026-12-18 01:" + ('{0:00}' -f $i) + ":00`t" + $src + "`t" + $name + "`t" + $filesDir + "`t" + $result + "`t" + $reason + "`t" + $out + "`t" + $mode)
    }
    [IO.File]::WriteAllText((Join-Path $dataDir 'watch-records.txt'), ($outLines -join "`r`n") + "`r`n", $enc)
    return $filesDir
}

Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes, WindowsBase, System.Drawing, System.Windows.Forms
Add-Type @'
using System;
using System.Runtime.InteropServices;
public static class SzItem301HeaderNative {
    [DllImport("user32.dll")] public static extern bool PrintWindow(IntPtr window, IntPtr context, uint flags);
    [DllImport("user32.dll")] public static extern bool MoveWindow(IntPtr window, int x, int y, int width, int height, bool repaint);
    [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr hWnd);
    [DllImport("user32.dll")] public static extern bool SetWindowPos(IntPtr hWnd, IntPtr after, int x, int y, int cx, int cy, uint flags);
    [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);
    [DllImport("kernel32.dll")] public static extern IntPtr GetConsoleWindow();
}
'@
[void][SzItem301HeaderNative]::ShowWindow([SzItem301HeaderNative]::GetConsoleWindow(), 6)

$types = [Windows.Automation.TreeScope]
$uia = [Windows.Automation.AutomationElement]
$invoke = [Windows.Automation.InvokePattern]::Pattern
$valuePattern = [Windows.Automation.ValuePattern]::Pattern
$selectionItem = [Windows.Automation.SelectionItemPattern]::Pattern
$windowPattern = [Windows.Automation.WindowPattern]::Pattern
$expand = [Windows.Automation.ExpandCollapsePattern]::Pattern
$scrollPattern = [Windows.Automation.ScrollPattern]::Pattern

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
function Get-RecordsTable($window) {
    return Find-ByName $window '监视记录' ([Windows.Automation.ControlType]::DataGrid)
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
function Wait-RecordsVisible($window, [int]$seconds = 12) {
    return Wait-Ui {
        $table = Get-RecordsTable $window
        if ($table -and (Is-OnScreen $window $table) -and $table.Current.BoundingRectangle.Height -ge 150) { $table }
    } '监视记录表格不可见' $seconds
}
function Scroll-Page($window, [double]$percent) {
    $viewer = Wait-Ui { Find-ByName $window '监听文件设置' } '找不到下载监视页面滚动容器' 8
    try {
        $viewer.GetCurrentPattern($scrollPattern).SetScrollPercent([Windows.Automation.ScrollPattern]::NoScroll, $percent)
    } catch { }
    Start-Sleep -Milliseconds 350
}
function Get-HeaderCells($table) {
    $cond = [Windows.Automation.PropertyCondition]::new($uia::ControlTypeProperty, [Windows.Automation.ControlType]::HeaderItem)
    $found = $table.FindAll($types::Descendants, $cond)
    $list = @()
    foreach ($element in $found) { $list += $element }
    return @($list | Sort-Object { $_.Current.BoundingRectangle.Left })
}
function Scroll-TableHeaderIntoView($window) {
    # The records table/detail panes grow with the window height now, so scrolling the page
    # to 100% can push the table header above the viewport. Bring the header back into view
    # before measuring its rounded corners.
    $viewer = Wait-Ui { Find-ByName $window '监听文件设置' } '找不到下载监视页面滚动容器' 8
    $sp = $viewer.GetCurrentPattern($scrollPattern)
    for ($i = 0; $i -lt 6; $i++) {
        $table = Get-RecordsTable $window
        if (!$table) { Start-Sleep -Milliseconds 200; continue }
        $headers = @(Get-HeaderCells $table)
        if ($headers.Count -eq 0) { Start-Sleep -Milliseconds 200; continue }
        $h = $headers[0].Current.BoundingRectangle
        $v = $viewer.Current.BoundingRectangle
        $delta = $h.Top - ($v.Top + 10)
        if ([Math]::Abs($delta) -le 8) { return $table }
        try {
            $cur = $sp.Current
            if ($cur.VerticalViewSize -le 0 -or $cur.VerticalScrollPercent -lt 0) { return $table }
            $total = $v.Height / ($cur.VerticalViewSize / 100.0)
            $p = $cur.VerticalScrollPercent + ($delta / $total) * 100.0
            if ($p -lt 0) { $p = 0 }
            if ($p -gt 100) { $p = 100 }
            $sp.SetScrollPercent([Windows.Automation.ScrollPattern]::NoScroll, $p)
        } catch { return $table }
        Start-Sleep -Milliseconds 300
    }
    return (Get-RecordsTable $window)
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
function Capture-Screen {
    $bounds = [Windows.Forms.Screen]::PrimaryScreen.Bounds
    $bitmap = [Drawing.Bitmap]::new($bounds.Width, $bounds.Height)
    $graphics = [Drawing.Graphics]::FromImage($bitmap)
    try {
        $graphics.CopyFromScreen(0, 0, 0, 0, $bounds.Size)
    } finally { $graphics.Dispose() }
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
function Start-SmartZip {
    return Start-Process -FilePath $exe -WorkingDirectory $ws -PassThru -WindowStyle Hidden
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

function Test-Theme([string]$theme, [string]$appearance) {
    $filesDir = Seed-Records
    Write-Ini $appearance
    $proc = Start-SmartZip
    $window = $null
    try {
        $window = Wait-Settings 18
        [void][SzItem301HeaderNative]::MoveWindow([IntPtr]$window.Current.NativeWindowHandle, 80, 40, 1000, 820, $true)
        Start-Sleep -Milliseconds 500
        Select-Page $window '监听文件' '文件处理'
        $null = Scroll-TableHeaderIntoView $window
        $table = Wait-RecordsVisible $window 15
        $null = Wait-Ui { Find-Text $window '共 10 条记录' } '记录计数没有显示 10 条合成记录' 10
        $null = Wait-Ui { Find-Text $window 'record-10.zip' } '记录表格没有显示最新一条合成记录' 10

        # 把设置窗口置于最前面再抓屏，避免测试控制台遮挡像素验证。
        $hwnd = [IntPtr]$window.Current.NativeWindowHandle
        [void][SzItem301HeaderNative]::SetWindowPos($hwnd, [IntPtr](-1), 0, 0, 0, 0, 0x0003)
        [void][SzItem301HeaderNative]::SetForegroundWindow($hwnd)
        Start-Sleep -Milliseconds 350

        $headers = @(Get-HeaderCells $table)
        $labels = @($headers | ForEach-Object { $_.Current.Name })
        $rects = @($headers | ForEach-Object { $_.Current.BoundingRectangle })
        $headersOk = ($headers.Count -eq 6) -and
            (($labels -join ',') -eq '时间,文件名,来源目录,方式,结果,原因') -and
            (@($rects | Where-Object { $_.Width -gt 0 -and $_.Height -ge 24 }).Count -eq 6)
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
            $headerWidthOk = ($bounds.Right -gt $bounds.Left + 300) -and ($fillWidth -ge ([int]$tableRect.Width - 24))
            $pad = 10
            Save-Crop $bitmap ([int]$bounds.Left - $pad) ([int]$bounds.Top - $pad) ($fillWidth + $pad * 2) ([int]$bounds.Height + $pad * 2) ("table-header-$theme.png")
            Save-Crop $bitmap ([int]$tableRect.Left - 12) ([int]$tableRect.Top - 12) ([int]$tableRect.Width + 24) ([int]$tableRect.Height + 24) ("watch-records-table-$theme.png")
            Save-Crop $bitmap ([int]$bounds.Left - 10) ([int]$bounds.Top - 10) 62 58 ("corner-top-left-$theme.png") 6
            Save-Crop $bitmap ([int]$bounds.Right - 50) ([int]$bounds.Top - 10) 62 58 ("corner-top-right-$theme.png") 6
            $leftOk = Test-CornerPixels $bitmap $bounds $true $theme 'topLeft'
            $rightOk = Test-CornerPixels $bitmap $bounds $false $theme 'topRight'
            Report ("watch_table_header_corners_" + $theme) ($headersOk -and $topAligned -and $headerWidthOk -and $leftOk -and $rightOk) (
                $logo + " topAligned=$topAligned widthOk=$headerWidthOk fill=[$($bounds.Left)..$($bounds.Right)] width=$fillWidth" +
                " leftRounded=$leftOk rightRounded=$rightOk" +
                " firstRect=$([int]$first.Left),$([int]$first.Top),$([int]$first.Width)x$([int]$first.Height)" +
                " lastRect=$([int]$last.Left),$([int]$last.Top),$([int]$last.Width)x$([int]$last.Height)")
        } finally { $bitmap.Dispose() }

        if ($theme -eq 'light') {
            # 表体滚动 + 选中详情 + 新记录自动刷新，确认表头圆角没有破坏既有交互。
            # The adaptive table height can be tall enough to show all 10 synthetic rows without
            # an inner scrollbar, in which case the oldest/newest rows are already visible.
            $scrollOk = $false
            $allRowsFit = $false
            $sp = $null
            try {
                $sp = $table.GetCurrentPattern($scrollPattern)
                $canScroll = $sp.Current.VerticallyScrollable
                $scrollOk = $canScroll -and $sp.Current.VerticalScrollPercent -lt 100
                if ($scrollOk) {
                    $sp.SetScrollPercent([Windows.Automation.ScrollPattern]::NoScroll, 100)
                    Start-Sleep -Milliseconds 350
                } elseif (-not $canScroll) {
                    $allRowsFit = [bool](Find-Text $window 'record-01.zip') -and [bool](Find-Text $window 'record-10.zip')
                }
            } catch { }
            $lastRowVisible = Wait-Ui { Find-Text $window 'record-01.zip' } '滚动后没有显示最早一条合成记录' 8
            Select-RowWithText $window 'record-01.zip'
            $detail = Wait-Ui {
                $edit = Find-ByName $window '记录详情' ([Windows.Automation.ControlType]::Edit)
                if ($edit) {
                    $text = $edit.GetCurrentPattern($valuePattern).Current.Value
                    if ($text.Contains('record-01.zip') -and $text.Contains('静默后台')) { return $text }
                }
            } '记录详情没有显示选中记录' 8
            $newLine = "record`t2026-12-18 02:00:00`t" + (Join-Path $filesDir 'new-arrival.zip') + "`tnew-arrival.zip`t" + $filesDir + "`t已解压`t`t" + (Join-Path $filesDir 'new-arrival') + "`t静默后台"
            [IO.File]::AppendAllText((Join-Path $dataDir 'watch-records.txt'), $newLine + "`r`n", $enc)
            $refreshed = Wait-Ui { Find-Text $window '共 11 条记录' } '新记录没有自动刷新' 10
            if ($sp) { try { $sp.SetScrollPercent([Windows.Automation.ScrollPattern]::NoScroll, 0); Start-Sleep -Milliseconds 300 } catch { } }
            $newRow = Wait-Ui { Find-Text $window 'new-arrival.zip' } '新记录没有显示在表格' 8
            Report 'watch_table_body_scroll_detail_refresh' (($scrollOk -or $allRowsFit) -and [bool]$lastRowVisible -and [bool]$detail -and [bool]$refreshed -and [bool]$newRow) (
                "scrollable=$scrollOk allRowsFit=$allRowsFit lastRowVisible=" + [bool]$lastRowVisible + " detail=" + [bool]$detail +
                " refreshed=" + [bool]$refreshed + " newRow=" + [bool]$newRow)
        }
    } finally {
        try { if ($window) { [void][SzItem301HeaderNative]::SetWindowPos([IntPtr]$window.Current.NativeWindowHandle, [IntPtr](-2), 0, 0, 0, 0, 0x0003) } } catch { }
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
    $resultPath = Join-Path $OutDir 'item301-table-header-ui.log'
    [IO.File]::WriteAllText($resultPath, (($logLines -join "`r`n") + "`r`n"), (New-Object System.Text.UTF8Encoding($true)))
}
if ($script:failed -gt 0) { exit 1 }
exit 0
