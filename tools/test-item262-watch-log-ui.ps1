# Targeted interactive VM check for item 262 (updated for item 265 layout): watch records
# embedded at the bottom of the download-watch settings page. Verifies layout/scroll, records
# table, row selection/details, copy path, auto-refresh on new records, search/clear/empty
# state, legacy watch.log fallback, and single settings-window reuse without opening a
# standalone records window. Uses synthetic data only.
param(
    [Parameter(Mandatory)][string]$Package,
    [string]$OutDir = '',
    [string]$ScreenshotDir = ''
)
$ErrorActionPreference = 'Stop'
# 统一隔离 LOCALAPPDATA/TEMP，测试不得写入真实用户预览缓存目录。
. (Join-Path $PSScriptRoot 'isolate-test-env.ps1')
$null = Initialize-TestIsolation -Name 'test-item262-watch-log-ui'
# 测试夹具删除走永久删除，避免污染真实回收站（产品正常运行时无此变量）。
$env:SMARTZIP_TEST_PERMANENT_DELETE = '1'
$packagePath = (Resolve-Path -LiteralPath $Package).Path
if (!$OutDir) { $OutDir = Join-Path ([IO.Path]::GetTempPath()) ('sz-item262-ui-' + [guid]::NewGuid().ToString('N')) }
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
$dataDir = Join-Path $localAppData 'SmartZip'
$enc = New-Object System.Text.UTF8Encoding($false)
$lines = [Environment]::NewLine
$baseline = @(
    '[set]', ('zipDir=' + (Join-Path $ws '7-zip')), 'autoUpdate=0', 'resultNotify=0',
    'openFolderAfter=0', 'cmdLog=0', 'logLevel=0', 'watchEnabled=0', 'appearance=light'
) -join $lines
[IO.File]::WriteAllText($iniPath, $baseline + $lines, [Text.Encoding]::Unicode)

Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes, WindowsBase, System.Drawing, System.Windows.Forms
Add-Type @'
using System;
using System.Runtime.InteropServices;
public static class SzWatchLogEmbeddedUiTest {
    [DllImport("user32.dll")] public static extern bool PrintWindow(IntPtr window, IntPtr context, uint flags);
    [DllImport("user32.dll")] public static extern bool MoveWindow(IntPtr window, int x, int y, int width, int height, bool repaint);
}
'@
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
        try {
            $result = & $probe
            if ($result) { return $result }
        } catch [Windows.Automation.ElementNotAvailableException] { }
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
function Is-VisibleElement($element) {
    if (!$element) { return $false }
    try {
        if ($element.Current.IsOffscreen) { return $false }
        $rect = $element.Current.BoundingRectangle
        return $rect.Width -gt 0 -and $rect.Height -gt 0
    } catch { return $false }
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
            if (![SzWatchLogEmbeddedUiTest]::PrintWindow([IntPtr]$window.Current.NativeWindowHandle, $context, 2)) { throw "截图失败 $name" }
        } finally { $graphics.ReleaseHdc($context) }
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
function SettingsProcessCount {
    return @(Get-Process SmartZip.Settings -ErrorAction SilentlyContinue | Where-Object {
        try { $_.Path -eq $settingsExe } catch { $false }
    }).Count
}
function Get-RecordsTable($window) {
    return Find-ByName $window '监视记录' ([Windows.Automation.ControlType]::DataGrid)
}
function Wait-RecordsLocated($window, [int]$seconds = 12) {
    return Wait-Ui {
        $heading = Find-Text $window '监视记录'
        $table = Get-RecordsTable $window
        if ($heading -and $table -and (Is-OnScreen $window $table)) {
            $r = $table.Current.BoundingRectangle
            $w = $window.Current.BoundingRectangle
            $visibleHeight = [Math]::Min($r.Bottom, $w.Bottom) - [Math]::Max($r.Top, $w.Top)
            if ($visibleHeight -ge 150) { $table }
        }
    } '设置页没有定位到监视记录区' $seconds
}

$failed = 0
$proc = $null
$win = $null
function Report([string]$name, [bool]$ok, [string]$detail) {
    Write-Output ("CASE|$name|" + $(if ($ok) { 'PASS' } else { 'FAIL' }) + "|" + $detail)
    if (!$ok) { $script:failed++ }
}

try {
    # ---------- 262-1/2/3: embedded layout, records, selection/detail, auto-refresh, search, clear ----------
    New-Item -ItemType Directory -Path $dataDir -Force | Out-Null
    $filesDir = Join-Path $OutDir 'files'
    New-Item -ItemType Directory -Path $filesDir -Force | Out-Null
    Set-Content -LiteralPath (Join-Path $filesDir 'good.zip') -Value 'zip' -Encoding ASCII
    Set-Content -LiteralPath (Join-Path $filesDir 'locked.zip') -Value 'zip' -Encoding ASCII
    Set-Content -LiteralPath (Join-Path $filesDir 'c.zip') -Value 'zip' -Encoding ASCII
    Set-Content -LiteralPath (Join-Path $filesDir 'good.txt') -Value 'extracted' -Encoding ASCII
    Set-Content -LiteralPath (Join-Path $filesDir 'new-arrival.zip') -Value 'zip' -Encoding ASCII
    $recordLines = @(
        "version`t1",
        ("record`t2026-12-18 01:00:08`t" + (Join-Path $filesDir 'good.zip') + "`tgood.zip`t" + $filesDir + "`t已解压`t`t" + (Join-Path $filesDir 'good.txt')),
        ("record`t2026-12-18 01:01:00`t" + (Join-Path $filesDir 'locked.zip') + "`tlocked.zip`t" + $filesDir + "`t跳过`t密码错误或压缩包已加密`t"),
        ("record`t2026-12-18 01:02:00`t" + (Join-Path $filesDir 'c.zip') + "`tc.zip`t" + $filesDir + "`t失败`t磁盘空间不足`t")
    )
    [IO.File]::WriteAllText((Join-Path $dataDir 'watch-records.txt'), ($recordLines -join "`r`n") + "`r`n", $enc)
    [IO.File]::WriteAllText((Join-Path $dataDir 'watch.log'), "[2026-12-18 01:02:00] 自动解压失败: x / 旧日志`r`n", $enc)

    $proc = Start-SmartZip
    $win = Wait-Settings 15
    # Constrain the window so the page must scroll to reach the records section at the bottom.
    [void][SzWatchLogEmbeddedUiTest]::MoveWindow([IntPtr]$win.Current.NativeWindowHandle, 60, 40, 900, 700, $true)
    Start-Sleep -Milliseconds 500
    Select-Page $win '监听文件' '文件处理'
    $table = Wait-Ui { Get-RecordsTable $win } '下载监视页底部没有嵌入监视记录表格'
    $null = Wait-Ui { Find-Text $win 'good.zip' } '表格没有显示 good.zip 记录'

    # The records table is present on the download-watch page while settings controls remain usable.
    $watchToggle = Find-ByName $win '启用下载目录监视' ([Windows.Automation.ControlType]::CheckBox)
    $watchFolder = Find-ByName $win '要监视的文件夹' ([Windows.Automation.ControlType]::Edit)
    $scroll = Find-ByName $win '监听文件设置'
    if ($scroll) {
        try { $scroll.GetCurrentPattern($scrollPattern).SetScrollPercent([Windows.Automation.ScrollPattern]::NoScroll, 0) } catch { }
    }
    Start-Sleep -Milliseconds 250
    $tableRect = $table.Current.BoundingRectangle
    $toggleRect = $watchToggle.Current.BoundingRectangle
    $layoutBasic = $watchToggle -and $watchFolder -and $table -and
        ($tableRect.Height -ge 200 -and $tableRect.Height -le 640) -and
        ($tableRect.Width -ge 300) -and ($tableRect.Top -ge $toggleRect.Top)
    $offscreenBeforeLocate = -not (Is-OnScreen $win $table)

    # Scroll to the bottom of the page; the embedded records must be locatable in the same window.
    if ($scroll) {
        try { $scroll.GetCurrentPattern($scrollPattern).SetScrollPercent([Windows.Automation.ScrollPattern]::NoScroll, 100) } catch { }
    }
    $null = Wait-RecordsLocated $win 12
    if (Read-Window 'SmartZip - 监视记录') { throw '记录区不应弹出独立监视记录窗口' }
    if ((SettingsProcessCount) -ne 1) { throw ('设置窗口数量异常：' + (SettingsProcessCount)) }
    Save-Window $win 'smartzip-watch-records-embedded.png'

    $null = Wait-Ui { Find-Text $win 'locked.zip' } '表格没有显示 locked.zip 记录'
    $null = Wait-Ui { Find-Text $win 'c.zip' } '表格没有显示 c.zip 记录'
    $headersOk = $true
    foreach ($header in @('时间', '文件名', '来源目录', '结果', '原因')) {
        if (!(Find-Text $win $header)) { $headersOk = $false }
    }
    $resultsOk = (Find-Text $win '已解压') -and (Find-Text $win '跳过') -and (Find-Text $win '失败')
    $emptyHidden = -not (Is-VisibleElement (Find-Text $win '暂无监视记录'))
    $countOk = [bool](Find-Text $win '共 3 条记录')
    Report 'watch_records_embedded_layout' ($layoutBasic -and $headersOk -and $resultsOk -and $emptyHidden -and $countOk) (
        "tableHeight=" + $tableRect.Height + " tableWidth=" + $tableRect.Width +
        " offscreenBefore=" + $offscreenBeforeLocate + " headers=" + $headersOk + " results=" + $resultsOk +
        " emptyHidden=" + $emptyHidden + " count=" + $countOk)

    # Row selection detail + copy path + open-output enabled state.
    Select-RowWithText $win 'c.zip'
    $detail = Wait-Ui { Find-ByName $win '记录详情' ([Windows.Automation.ControlType]::Edit) } '找不到记录详情'
    $detailText = $detail.GetCurrentPattern($valuePattern).Current.Value
    $selectFailedOk = $detailText.Contains('c.zip') -and $detailText.Contains('失败') -and
        $detailText.Contains('磁盘空间不足') -and $detailText.Contains($filesDir)
    $openOutputButton = Find-ByName $win '打开产物' ([Windows.Automation.ControlType]::Button)
    $openOutputDisabledForFail = $openOutputButton -and -not $openOutputButton.Current.IsEnabled
    $selectRow = Wait-Ui { Select-RowWithText $win 'good.zip'; $true } '无法选中 good.zip'
    $detailGood = Wait-Ui {
        $d = (Find-ByName $win '记录详情' ([Windows.Automation.ControlType]::Edit)).GetCurrentPattern($valuePattern).Current.Value
        if ($d.Contains('good.zip') -and $d.Contains('已解压') -and $d.Contains('good.txt')) { $d }
    } '选中 good.zip 后详情未更新'
    $openOutputButton = Find-ByName $win '打开产物' ([Windows.Automation.ControlType]::Button)
    $openOutputEnabledForGood = $openOutputButton -and $openOutputButton.Current.IsEnabled
    Use-Button $win '复制路径'
    $copiedOk = $false
    try {
        $copiedOk = Wait-Ui {
            [Windows.Forms.Clipboard]::GetText() -eq (Join-Path $filesDir 'good.zip')
        } '复制路径后剪贴板内容不正确' 5
    } catch { $copiedOk = $false }
    $copyButtonsOk = (Find-ByName $win '打开所在目录' ([Windows.Automation.ControlType]::Button)) -and (Find-ByName $win '打开数据目录' ([Windows.Automation.ControlType]::Button))
    Report 'watch_records_selection_detail_copy' (
        $selectFailedOk -and $openOutputDisabledForFail -and [bool]$detailGood -and $openOutputEnabledForGood -and $copiedOk -and $copyButtonsOk) (
        "selectFailed=" + $selectFailedOk + " outputDisabledFail=" + $openOutputDisabledForFail +
        " outputEnabledGood=" + $openOutputEnabledForGood + " copyPath=" + $copiedOk + " buttons=" + [bool]$copyButtonsOk)

    # New records written by the watcher appear automatically without reopening the page/window.
    $newLine = "record`t2026-12-18 01:05:00`t" + (Join-Path $filesDir 'new-arrival.zip') + "`tnew-arrival.zip`t" + $filesDir + "`t已解压`t`t" + (Join-Path $filesDir 'new-arrival')
    [IO.File]::AppendAllText((Join-Path $dataDir 'watch-records.txt'), $newLine + "`r`n", $enc)
    $null = Wait-Ui { Find-Text $win 'new-arrival.zip' } '新记录没有自动刷新到表格' 10
    $refreshedCount = Wait-Ui { Find-Text $win '共 4 条记录' } '新记录刷新后计数没有更新' 5
    Report 'watch_records_auto_refresh' ([bool]$refreshedCount) ("count=" + [bool]$refreshedCount)

    # Search filter.
    $search = Wait-Ui { Find-ByName $win '搜索监视记录' ([Windows.Automation.ControlType]::Edit) } '找不到搜索框'
    $search.GetCurrentPattern($valuePattern).SetValue('locked')
    $null = Wait-Ui { Find-Text $win '共 4 条记录（筛选出 1 条）' } '搜索筛选没有更新计数' 5
    $filteredOk = [bool](Find-Text $win 'locked.zip') -and -not (Find-Text $win 'good.zip')
    $search.GetCurrentPattern($valuePattern).SetValue('')
    $null = Wait-Ui { Find-Text $win '共 4 条记录' } '清空搜索后计数未恢复' 5
    Report 'watch_records_search' $filteredOk ("filtered=" + $filteredOk)

    # Clear + empty state.
    Use-Button $win '清空记录'
    $null = Wait-Ui { Is-VisibleElement (Find-Text $win '暂无监视记录') } '清空后没有显示空状态' 6
    $clearedText = [IO.File]::ReadAllText((Join-Path $dataDir 'watch-records.txt'), [Text.Encoding]::UTF8)
    $rawLogGone = -not (Test-Path -LiteralPath (Join-Path $dataDir 'watch.log'))
    $clearOk = ($clearedText -notmatch '(?m)^record\t') -and $rawLogGone -and [bool](Find-Text $win '共 0 条记录')
    Report 'watch_records_clear_empty' $clearOk ("recordsCleared=" + ($clearedText -notmatch '(?m)^record\t') + " rawLogGone=" + $rawLogGone)
} catch { Report 'watch_records_embedded_phase' $false $_.Exception.Message }
finally { Close-SettingsWindow $win; $proc = $null; $win = $null }

# ---------- 262-4: legacy watch.log fallback + fresh/existing external entry (tray equivalent) ----------
try {
    if (Test-Path -LiteralPath $dataDir) { Remove-Item -LiteralPath $dataDir -Recurse -Force }
    New-Item -ItemType Directory -Path $dataDir -Force | Out-Null
    $legacyDir = Join-Path $OutDir 'legacy-downloads'
    New-Item -ItemType Directory -Path $legacyDir -Force | Out-Null
    $legacyLog = @"
[2026-12-18 02:00:00] 目录监视已启动
[2026-12-18 02:00:05] 开始自动解压: $legacyDir\legacy-a.zip
[2026-12-18 02:00:08] 自动解压完成: $legacyDir\legacy-a.zip
[2026-12-18 02:01:00] 跳过加密压缩包: $legacyDir\legacy-b.zip
[2026-12-18 02:02:00] 自动解压失败: $legacyDir\legacy-c.zip / 旧日志失败原因
"@ + "`r`n"
    [IO.File]::WriteAllText((Join-Path $dataDir 'watch.log'), $legacyLog, $enc)

    # Fresh launch: the embedded records area shows legacy watch.log entries too.
    $proc = Start-SmartZip
    $win = Wait-Settings 15
    Select-Page $win '监听文件' '文件处理'
    $legacyScroll = Find-ByName $win '监听文件设置'
    if ($legacyScroll) {
        try { $legacyScroll.GetCurrentPattern($scrollPattern).SetScrollPercent([Windows.Automation.ScrollPattern]::NoScroll, 100) } catch { }
    }
    $null = Wait-RecordsLocated $win 12
    if (Read-Window 'SmartZip - 监视记录') { throw '记录区不应弹出独立监视记录窗口' }
    $null = Wait-Ui { Find-Text $win 'legacy-a.zip' } '旧日志 fallback 没有显示 legacy-a.zip' 8
    $null = Wait-Ui { Find-Text $win 'legacy-b.zip' } '旧日志 fallback 没有显示 legacy-b.zip' 8
    $null = Wait-Ui { Find-Text $win 'legacy-c.zip' } '旧日志 fallback 没有显示 legacy-c.zip' 8
    $legacyResults = (Find-Text $win '已解压') -and (Find-Text $win '跳过') -and (Find-Text $win '失败')
    Select-RowWithText $win 'legacy-c.zip'
    $detailLegacy = Wait-Ui {
        $d = (Find-ByName $win '记录详情' ([Windows.Automation.ControlType]::Edit)).GetCurrentPattern($valuePattern).Current.Value
        if ($d.Contains('legacy-c.zip') -and $d.Contains('旧日志失败原因')) { $d }
    } '旧日志记录详情没有显示原因' 8
    Save-Window $win 'smartzip-watch-records-legacy.png'
    Report 'watch_records_legacy_fresh_entry' ($legacyResults -and [bool]$detailLegacy) ("results=" + $legacyResults + " detail=" + [bool]$detailLegacy)

    # Existing settings window on another page: a second launch reuses it instead of adding a window.
    Select-Page $win '主页'
    $null = Wait-Ui { -not (Get-RecordsTable $win) } '切换到主页后记录表格仍残留'
    $second = Start-SmartZip
    $secondExited = $second.WaitForExit(6000)
    if (!$secondExited) { try { $second.Kill() } catch { } }
    $singleWindowOk = ((SettingsProcessCount) -eq 1) -and -not (Read-Window 'SmartZip - 监视记录')
    $existingEntryOk = $secondExited -and $singleWindowOk
    Report 'watch_records_existing_window_entry' $existingEntryOk ("secondExited=" + $secondExited + " settingsWindows=" + (SettingsProcessCount) + " standalone=" + [bool](Read-Window 'SmartZip - 监视记录'))
} catch { Report 'watch_records_legacy_entry_phase' $false $_.Exception.Message }
finally { Close-SettingsWindow $win; $proc = $null; $win = $null }

if ($failed -gt 0) { exit 1 }
