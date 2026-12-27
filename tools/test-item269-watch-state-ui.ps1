# Targeted interactive VM check for item 269: the records toolbar has a "清理失效标记" button
# that manually removes stale watch-state markers (missing source/output + legacy skipped) while
# keeping existing output markers, and shows the cleanup result. Uses synthetic data only.
param(
    [Parameter(Mandatory)][string]$Package,
    [string]$OutDir = '',
    [string]$ScreenshotDir = ''
)
$ErrorActionPreference = 'Stop'
# 统一隔离 LOCALAPPDATA/TEMP，测试不得写入真实用户预览缓存目录。
. (Join-Path $PSScriptRoot 'isolate-test-env.ps1')
$null = Initialize-TestIsolation -Name 'test-item269-watch-state-ui'
# 测试夹具删除走永久删除，避免污染真实回收站（产品正常运行时无此变量）。
$env:SMARTZIP_TEST_PERMANENT_DELETE = '1'
$packagePath = (Resolve-Path -LiteralPath $Package).Path
if (!$OutDir) { $OutDir = Join-Path ([IO.Path]::GetTempPath()) ('sz-item269-ui-' + [guid]::NewGuid().ToString('N')) }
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
New-Item -ItemType Directory -Path $dataDir -Force | Out-Null
$enc = New-Object System.Text.UTF8Encoding($false)
$lines = [Environment]::NewLine
$watchDir = Join-Path $OutDir 'downloads'
$stageDir = Join-Path $OutDir 'stage'
New-Item -ItemType Directory -Path $watchDir, (Join-Path $watchDir 'existing-out'), (Join-Path $stageDir 'missing-retry') -Force | Out-Null
Set-Content -LiteralPath (Join-Path $watchDir 'existing-out\kept.txt') -Value 'kept-269' -Encoding ASCII
Set-Content -LiteralPath (Join-Path $stageDir 'missing-retry\legacy-skipped.txt') -Value 'skipped-269' -Encoding ASCII
$baseline = @(
    '[set]', ('zipDir=' + (Join-Path $ws '7-zip')), 'autoUpdate=0', 'resultNotify=0',
    'openFolderAfter=0', 'cmdLog=0', 'logLevel=0', 'watchEnabled=0', 'appearance=light',
    'watchAuto=0', 'watchSilent=1', 'watchRecursive=0', 'watchInterval=3600', 'watchStable=3600'
) -join $lines
[IO.File]::WriteAllText($iniPath, $baseline + $lines + $lines + "[watchDirs]$lines" + "1=$watchDir$lines", [Text.Encoding]::Unicode)

$missingArchive = Join-Path $watchDir 'deleted-archive.zip'
$deadOutput = Join-Path $watchDir 'deleted-output'
$legacySkipped = Join-Path $stageDir 'missing-retry\legacy-skipped.txt'
$existingOut = Join-Path $watchDir 'existing-out'
$present = Join-Path $watchDir 'existing-out\kept.txt'
function Encode-Cache([string]$value) {
    return $value.Replace('%', '%25').Replace("`t", '%09').Replace("`r", '%0D').Replace("`n", '%0A')
}
$statePath = Join-Path $dataDir 'watch-state.txt'
$seed = @(
    "version`t1",
    ("item`t" + (Encode-Cache $missingArchive) + "`t11111111`tdone`t2026-12-18 01:00:00`t"),
    ("item`t" + (Encode-Cache $legacySkipped) + "`t22222222`tskipped`t2026-12-18 01:00:01`t"),
    ("item`t" + (Encode-Cache $present) + "`t33333333`tdone`t2026-12-18 01:00:02`t" + (Encode-Cache $existingOut)),
    ("output`t" + (Encode-Cache $deadOutput) + "`t2026-12-18 01:00:03"),
    ("output`t" + (Encode-Cache $existingOut) + "`t2026-12-18 01:00:04")
)
[IO.File]::WriteAllText($statePath, ($seed -join "`n") + "`n", $enc)

Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes, WindowsBase, System.Drawing, System.Windows.Forms
Add-Type @'
using System;
using System.Runtime.InteropServices;
public static class SzItem269Ui {
    [DllImport("user32.dll")] public static extern bool PrintWindow(IntPtr window, IntPtr context, uint flags);
    [DllImport("user32.dll")] public static extern bool MoveWindow(IntPtr window, int x, int y, int width, int height, bool repaint);
    [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int n);
    [DllImport("kernel32.dll")] public static extern IntPtr GetConsoleWindow();
}
'@
[void][SzItem269Ui]::ShowWindow([SzItem269Ui]::GetConsoleWindow(), 6)

$types = [Windows.Automation.TreeScope]
$uia = [Windows.Automation.AutomationElement]
$invoke = [Windows.Automation.InvokePattern]::Pattern
$expand = [Windows.Automation.ExpandCollapsePattern]::Pattern
$scroll = [Windows.Automation.ScrollPattern]::Pattern
$windowPattern = [Windows.Automation.WindowPattern]::Pattern
$buttonType = [Windows.Automation.ControlType]::Button
$textType = [Windows.Automation.ControlType]::Text

function Find-ByName($parent, [string]$name, $controlType = $null) {
    if (!$parent) { return }
    $match = [Windows.Automation.PropertyCondition]::new($uia::NameProperty, $name)
    if ($controlType) {
        $type = [Windows.Automation.PropertyCondition]::new($uia::ControlTypeProperty, $controlType)
        $match = [Windows.Automation.AndCondition]::new($match, $type)
    }
    try { $parent.FindFirst($types::Descendants, $match) } catch [Windows.Automation.ElementNotAvailableException] { }
}
function Find-TextLike($parent, [string]$pattern) {
    if (!$parent) { return }
    try {
        $matches = $parent.FindAll($types::Descendants, [Windows.Automation.PropertyCondition]::new($uia::ControlTypeProperty, $textType))
        foreach ($item in $matches) {
            try { if ($item.Current.Name -like $pattern) { return $item } } catch { }
        }
    } catch { }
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
function Save-Window($window, [string]$name) {
    if (!$ScreenshotDir) { return }
    [void](New-Item -ItemType Directory -Path $ScreenshotDir -Force)
    $rect = $window.Current.BoundingRectangle
    $bitmap = [Drawing.Bitmap]::new([int]$rect.Width, [int]$rect.Height)
    $graphics = [Drawing.Graphics]::FromImage($bitmap)
    try {
        $context = $graphics.GetHdc()
        try {
            if (![SzItem269Ui]::PrintWindow([IntPtr]$window.Current.NativeWindowHandle, $context, 2)) { throw "截图失败 $name" }
        } finally { $graphics.ReleaseHdc($context) }
        $bitmap.Save((Join-Path $ScreenshotDir $name), [Drawing.Imaging.ImageFormat]::Png)
    } finally { $graphics.Dispose(); $bitmap.Dispose() }
}
function Close-SettingsWindow($window) {
    if ($window) { try { $window.GetCurrentPattern($windowPattern).Close() } catch { } }
    $until = (Get-Date).AddSeconds(5)
    while ((Get-Date) -lt $until -and (Read-Window 'SmartZip 设置')) { Start-Sleep -Milliseconds 150 }
    Get-Process SmartZip, SmartZip.Settings -ErrorAction SilentlyContinue | Where-Object {
        try { $_.Path -eq $exe -or $_.Path -eq $settingsExe } catch { $false }
    } | ForEach-Object { try { if (!$_.HasExited) { $_.Kill() } } catch { } }
}
function Read-StateText { return [IO.File]::ReadAllText($statePath, [Text.Encoding]::UTF8) }

$failed = 0
$proc = $null
$win = $null
function Report([string]$name, [bool]$ok, [string]$detail) {
    Write-Output ("CASE|$name|" + $(if ($ok) { 'PASS' } else { 'FAIL' }) + "|" + $detail)
    if (!$ok) { $script:failed++ }
}

try {
    $proc = Start-Process -FilePath $exe -WorkingDirectory $ws -PassThru -WindowStyle Hidden
    $win = Wait-Settings 15
    $handle = [IntPtr]$win.Current.NativeWindowHandle
    [void][SzItem269Ui]::MoveWindow($handle, 60, 40, 900, 700, $true)
    Start-Sleep -Milliseconds 500
    Select-Page $win '监听文件' '文件处理'
    $table = Wait-Ui { Find-ByName $win '监视记录' ([Windows.Automation.ControlType]::DataGrid) } '下载监视页没有嵌入监视记录表格'
    $pruneBtn = Wait-Ui { Find-ByName $win '清理失效标记' $buttonType } '找不到清理失效标记按钮' 10
    $clearBtn = Wait-Ui { Find-ByName $win '清空记录' $buttonType } '找不到清空记录按钮' 8
    $null = Scroll-ElementNearTop $win $pruneBtn 12
    Start-Sleep -Milliseconds 350
    $tableRect = $table.Current.BoundingRectangle
    $pruneRect = $pruneBtn.Current.BoundingRectangle
    $onScreen = $pruneBtn -and -not $pruneBtn.Current.IsOffscreen -and $pruneRect.Width -gt 0 -and $pruneRect.Height -gt 0
    $aboveTable = $pruneRect.Bottom -le ($tableRect.Top + 1)
    $insideWindow = $pruneRect.Right -le ($win.Current.BoundingRectangle.Right + 0.5) -and
        $pruneRect.Left -ge ($win.Current.BoundingRectangle.Left - 0.5)
    $beforeText = Read-StateText
    $pruneBtn.GetCurrentPattern($invoke).Invoke()
    $cleaned = Wait-Ui {
        $t = Read-StateText
        if (($t -notmatch 'deleted-archive\.zip') -and ($t -notmatch 'legacy-skipped\.txt') -and
            ($t -notmatch 'deleted-output') -and ($t -match 'existing-out') -and ($t -match 'kept\.txt')) {
            return $true
        }
        return $false
    } '点击清理失效标记后 watch-state 未清理' 10
    $notice = Wait-Ui { Find-TextLike $win '已清理*失效处理标记*' } '没有显示清理结果提示' 8
    $afterText = Read-StateText
    $keptExisting = $afterText -match 'existing-out'
    $removedStale = ($afterText -notmatch 'deleted-archive\.zip') -and ($afterText -notmatch 'legacy-skipped\.txt') -and
        ($afterText -notmatch 'output\t.*deleted-output')
    Save-Window $win 'smartzip-watch-state-prune.png'
    Report 'watch_prune_button_manual_cleanup' (
        [bool]$onScreen -and [bool]$aboveTable -and $insideWindow -and $cleaned -and [bool]$notice -and
        $keptExisting -and $removedStale) (
        "onScreen=" + [bool]$onScreen + " aboveTable=" + [bool]$aboveTable + " inside=" + $insideWindow +
        " cleaned=" + $cleaned + " notice=" + [bool]$notice + " keptExisting=" + $keptExisting +
        " removedStale=" + $removedStale + " beforeLen=" + $beforeText.Length + " afterLen=" + $afterText.Length)
} catch { Report 'watch_prune_button_manual_cleanup' $false $_.Exception.Message }
finally { Close-SettingsWindow $win; $proc = $null; $win = $null }

if ($failed -gt 0) { exit 1 }
