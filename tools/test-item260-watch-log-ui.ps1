# Targeted interactive VM check for item 260: "打开监视记录" table window.
# Verifies structured records table, columns, row selection/detail, search filter, clear +
# empty state, and legacy watch.log fallback display. Uses synthetic data only.
param(
    [Parameter(Mandatory)][string]$Package,
    [string]$OutDir = '',
    [string]$ScreenshotDir = ''
)
$ErrorActionPreference = 'Stop'
$packagePath = (Resolve-Path -LiteralPath $Package).Path
if (!$OutDir) { $OutDir = Join-Path ([IO.Path]::GetTempPath()) ('sz-item260-ui-' + [guid]::NewGuid().ToString('N')) }
$OutDir = [IO.Path]::GetFullPath($OutDir)
if (Test-Path -LiteralPath $OutDir) { Remove-Item -LiteralPath $OutDir -Recurse -Force }
New-Item -ItemType Directory -Path $OutDir -Force | Out-Null

$ws = Join-Path $OutDir 'workspace'
New-Item -ItemType Directory -Path $ws -Force | Out-Null
Copy-Item -LiteralPath (Join-Path $packagePath 'SmartZip.Settings.exe') (Join-Path $ws 'SmartZip.Settings.exe') -Force
$settingsExe = Join-Path $ws 'SmartZip.Settings.exe'
$enc = New-Object System.Text.UTF8Encoding($false)

Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes, WindowsBase, System.Drawing
Add-Type @'
using System;
using System.Runtime.InteropServices;
public static class SzWatchLogUiTest {
    [DllImport("user32.dll")] public static extern bool PrintWindow(IntPtr window, IntPtr context, uint flags);
}
'@
$types = [Windows.Automation.TreeScope]
$uia = [Windows.Automation.AutomationElement]
$invoke = [Windows.Automation.InvokePattern]::Pattern
$valuePattern = [Windows.Automation.ValuePattern]::Pattern
$selectionItem = [Windows.Automation.SelectionItemPattern]::Pattern
$windowPattern = [Windows.Automation.WindowPattern]::Pattern

function Find-ByName($parent, [string]$name, $controlType = $null) {
    if (!$parent) { return }
    $match = [Windows.Automation.PropertyCondition]::new($uia::NameProperty, $name)
    if ($controlType) {
        $type = [Windows.Automation.PropertyCondition]::new($uia::ControlTypeProperty, $controlType)
        $match = [Windows.Automation.AndCondition]::new($match, $type)
    }
    try { $parent.FindFirst($types::Descendants, $match) } catch [Windows.Automation.ElementNotAvailableException] { }
}
function Find-AllByType($parent, $controlType) {
    if (!$parent) { return @() }
    $match = [Windows.Automation.PropertyCondition]::new($uia::ControlTypeProperty, $controlType)
    try { return @($parent.FindAll($types::Descendants, $match)) } catch [Windows.Automation.ElementNotAvailableException] { return @() }
}
function Wait-Ui([scriptblock]$probe, [string]$message, [int]$seconds = 12) {
    $until = (Get-Date).AddSeconds($seconds)
    do {
        try {
            $result = & $probe
            if ($result) { return $result }
        } catch [Windows.Automation.ElementNotAvailableException] { }
        Start-Sleep -Milliseconds 120
    } while ((Get-Date) -lt $until)
    throw $message
}
function Find-ProcessWindow($process, [string]$title) {
    $name = [Windows.Automation.PropertyCondition]::new($uia::NameProperty, $title)
    $pidCondition = [Windows.Automation.PropertyCondition]::new($uia::ProcessIdProperty, $process.Id)
    $type = [Windows.Automation.PropertyCondition]::new($uia::ControlTypeProperty, [Windows.Automation.ControlType]::Window)
    $match = [Windows.Automation.AndCondition]::new($name, $pidCondition, $type)
    return $uia::RootElement.FindFirst($types::Descendants, $match)
}
function Wait-ProcessWindow($process, [string]$title, [int]$seconds = 12) {
    return Wait-Ui { Find-ProcessWindow $process $title } "找不到窗口 $title" $seconds
}
function Use-Button($parent, [string]$name) {
    $button = Wait-Ui { Find-ByName $parent $name ([Windows.Automation.ControlType]::Button) } "找不到按钮 $name"
    $button.GetCurrentPattern($invoke).Invoke()
}
function Find-Text($parent, [string]$name) {
    return Find-ByName $parent $name ([Windows.Automation.ControlType]::Text)
}
function Is-VisibleElement($element) {
    if (!$element) { return $false }
    try {
        if ($element.Current.IsOffscreen) { return $false }
        $rect = $element.Current.BoundingRectangle
        return $rect.Width -gt 0 -and $rect.Height -gt 0
    } catch { return $false }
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
function Save-Window($window, [string]$name) {
    if (!$ScreenshotDir) { return }
    [void](New-Item -ItemType Directory -Path $ScreenshotDir -Force)
    $rect = $window.Current.BoundingRectangle
    $bitmap = [Drawing.Bitmap]::new([int]$rect.Width, [int]$rect.Height)
    $graphics = [Drawing.Graphics]::FromImage($bitmap)
    try {
        $context = $graphics.GetHdc()
        try {
            if (![SzWatchLogUiTest]::PrintWindow([IntPtr]$window.Current.NativeWindowHandle, $context, 2)) { throw "截图失败 $name" }
        } finally { $graphics.ReleaseHdc($context) }
        $bitmap.Save((Join-Path $ScreenshotDir $name), [Drawing.Imaging.ImageFormat]::Png)
    } finally { $graphics.Dispose(); $bitmap.Dispose() }
}
function Start-WatchLogWindow([string]$dataDir) {
    return Start-Process -FilePath $settingsExe -ArgumentList @('--watch-log', $dataDir, 'light') -WorkingDirectory $ws -PassThru -WindowStyle Hidden
}
function Close-Window($process, $window) {
    if ($window) {
        try { $window.GetCurrentPattern($windowPattern).Close() } catch { }
    }
    if ($process -and -not $process.HasExited) { [void]$process.WaitForExit(3000) }
    if ($process -and -not $process.HasExited) { try { $process.Kill() } catch {} }
}

$failed = 0
function Report([string]$name, [bool]$ok, [string]$detail) {
    Write-Output ("CASE|$name|" + $(if ($ok) { 'PASS' } else { 'FAIL' }) + "|" + $detail)
    if (!$ok) { $script:failed++ }
}

# ---------- 260-3: structured table, selection/detail, search, clear and empty state ----------
$proc = $null
$win = $null
try {
    $dataDir = Join-Path $OutDir 'table\SmartZip'
    $filesDir = Join-Path $OutDir 'table\files'
    New-Item -ItemType Directory -Path $dataDir, $filesDir -Force | Out-Null
    Set-Content -LiteralPath (Join-Path $filesDir 'good.zip') -Value 'zip' -Encoding ASCII
    Set-Content -LiteralPath (Join-Path $filesDir 'locked.zip') -Value 'zip' -Encoding ASCII
    Set-Content -LiteralPath (Join-Path $filesDir 'c.zip') -Value 'zip' -Encoding ASCII
    Set-Content -LiteralPath (Join-Path $filesDir 'good.txt') -Value 'extracted' -Encoding ASCII
    $lines = @(
        "version`t1",
        ("record`t2026-12-18 01:00:08`t" + (Join-Path $filesDir 'good.zip') + "`tgood.zip`t" + $filesDir + "`t已解压`t`t" + (Join-Path $filesDir 'good.txt')),
        ("record`t2026-12-18 01:01:00`t" + (Join-Path $filesDir 'locked.zip') + "`tlocked.zip`t" + $filesDir + "`t跳过`t密码错误或压缩包已加密`t"),
        ("record`t2026-12-18 01:02:00`t" + (Join-Path $filesDir 'c.zip') + "`tc.zip`t" + $filesDir + "`t失败`t磁盘空间不足`t")
    )
    [IO.File]::WriteAllText((Join-Path $dataDir 'watch-records.txt'), ($lines -join "`r`n") + "`r`n", $enc)
    [IO.File]::WriteAllText((Join-Path $dataDir 'watch.log'), "[2026-12-18 01:02:00] 自动解压失败: x / 旧日志`r`n", $enc)
    $proc = Start-WatchLogWindow $dataDir
    $win = Wait-ProcessWindow $proc 'SmartZip - 监视记录' 15
    $table = Wait-Ui { Find-ByName $win '监视记录' ([Windows.Automation.ControlType]::DataGrid) } '找不到监视记录表格'
    $null = Wait-Ui { Find-Text $win 'good.zip' } '表格没有显示 good.zip 记录'
    $null = Wait-Ui { Find-Text $win 'locked.zip' } '表格没有显示 locked.zip 记录'
    $null = Wait-Ui { Find-Text $win 'c.zip' } '表格没有显示 c.zip 记录'
    $headersOk = $true
    foreach ($header in @('时间', '文件名', '来源目录', '结果', '原因')) {
        if (!(Find-Text $win $header)) { $headersOk = $false }
    }
    $resultsOk = (Find-Text $win '已解压') -and (Find-Text $win '跳过') -and (Find-Text $win '失败')
    $emptyHidden = -not (Is-VisibleElement (Find-Text $win '暂无监视记录'))

    Select-RowWithText $win 'c.zip'
    $detail = Wait-Ui { Find-ByName $win '记录详情' ([Windows.Automation.ControlType]::Edit) } '找不到记录详情'
    $detailText = $detail.GetCurrentPattern($valuePattern).Current.Value
    $selectFailedOk = $detailText.Contains('c.zip') -and $detailText.Contains('失败') -and
        $detailText.Contains('磁盘空间不足') -and $detailText.Contains($filesDir)
    $openOutputButton = Find-ByName $win '打开产物' ([Windows.Automation.ControlType]::Button)
    $openOutputDisabledForFail = $openOutputButton -and -not $openOutputButton.Current.IsEnabled

    Select-RowWithText $win 'good.zip'
    $detailGood = Wait-Ui {
        $d = (Find-ByName $win '记录详情' ([Windows.Automation.ControlType]::Edit)).GetCurrentPattern($valuePattern).Current.Value
        if ($d.Contains('good.zip') -and $d.Contains('已解压') -and $d.Contains('good.txt')) { $d }
    } '选中 good.zip 后详情未更新'
    $openOutputButton = Find-ByName $win '打开产物' ([Windows.Automation.ControlType]::Button)
    $openOutputEnabledForGood = $openOutputButton -and $openOutputButton.Current.IsEnabled
    Save-Window $win 'smartzip-watch-log.png'

    # 搜索筛选
    $search = Wait-Ui { Find-ByName $win '搜索监视记录' ([Windows.Automation.ControlType]::Edit) } '找不到搜索框'
    $search.GetCurrentPattern($valuePattern).SetValue('locked')
    $null = Wait-Ui { Find-Text $win '共 3 条记录（筛选出 1 条）' } '搜索筛选没有更新计数'
    $filteredOk = [bool](Find-Text $win 'locked.zip') -and -not (Find-Text $win 'good.zip')
    $search.GetCurrentPattern($valuePattern).SetValue('')
    $null = Wait-Ui { Find-Text $win '共 3 条记录' } '清空搜索后计数未恢复'

    # 清空记录 + 空状态
    Use-Button $win '清空记录'
    $null = Wait-Ui { Is-VisibleElement (Find-Text $win '暂无监视记录') } '清空后没有显示空状态'
    $clearedText = [IO.File]::ReadAllText((Join-Path $dataDir 'watch-records.txt'), [Text.Encoding]::UTF8)
    $rawLogGone = -not (Test-Path -LiteralPath (Join-Path $dataDir 'watch.log'))
    $clearOk = ($clearedText -notmatch '(?m)^record\t') -and $rawLogGone
    $ok = $headersOk -and $resultsOk -and $emptyHidden -and $selectFailedOk -and $openOutputDisabledForFail -and
        $openOutputEnabledForGood -and $filteredOk -and $clearOk
    Report 'watch_log_table_selection_search_clear' $ok ("headers=" + $headersOk + " results=" + $resultsOk + " emptyHidden=" + $emptyHidden + " selectFailed=" + $selectFailedOk + " outputDisabledFail=" + $openOutputDisabledForFail + " outputEnabledGood=" + $openOutputEnabledForGood + " filter=" + $filteredOk + " clear=" + $clearOk)
} catch { Report 'watch_log_table_selection_search_clear' $false $_.Exception.Message }
finally { Close-Window $proc $win; $proc = $null; $win = $null }

# ---------- 260-4: legacy watch.log only is displayed compatibly ----------
try {
    $dataDir = Join-Path $OutDir 'legacy-display\SmartZip'
    New-Item -ItemType Directory -Path $dataDir -Force | Out-Null
    $legacyDir = Join-Path $OutDir 'legacy-display\downloads'
    $legacyLog = @"
[2026-12-18 02:00:00] 目录监视已启动
[2026-12-18 02:00:05] 开始自动解压: $legacyDir\legacy-a.zip
[2026-12-18 02:00:08] 自动解压完成: $legacyDir\legacy-a.zip
[2026-12-18 02:01:00] 跳过加密压缩包: $legacyDir\legacy-b.zip
[2026-12-18 02:02:00] 自动解压失败: $legacyDir\legacy-c.zip / 旧日志失败原因
"@ + "`r`n"
    [IO.File]::WriteAllText((Join-Path $dataDir 'watch.log'), $legacyLog, $enc)
    $proc = Start-WatchLogWindow $dataDir
    $win = Wait-ProcessWindow $proc 'SmartZip - 监视记录' 15
    $null = Wait-Ui { Find-Text $win 'legacy-a.zip' } '旧日志 fallback 没有显示 legacy-a.zip'
    $null = Wait-Ui { Find-Text $win 'legacy-b.zip' } '旧日志 fallback 没有显示 legacy-b.zip'
    $null = Wait-Ui { Find-Text $win 'legacy-c.zip' } '旧日志 fallback 没有显示 legacy-c.zip'
    $legacyResults = (Find-Text $win '已解压') -and (Find-Text $win '跳过') -and (Find-Text $win '失败')
    Select-RowWithText $win 'legacy-c.zip'
    $detailLegacy = Wait-Ui {
        $d = (Find-ByName $win '记录详情' ([Windows.Automation.ControlType]::Edit)).GetCurrentPattern($valuePattern).Current.Value
        if ($d.Contains('legacy-c.zip') -and $d.Contains('旧日志失败原因')) { $d }
    } '旧日志记录详情没有显示原因'
    Save-Window $win 'smartzip-watch-log-legacy.png'
    Report 'watch_log_legacy_display' ($legacyResults -and [bool]$detailLegacy) ("results=" + $legacyResults + " detail=" + [bool]$detailLegacy)
} catch { Report 'watch_log_legacy_display' $false $_.Exception.Message }
finally { Close-Window $proc $win; $proc = $null; $win = $null }

if ($failed -gt 0) { exit 1 }
