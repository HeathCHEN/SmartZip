# 定向界面验证（item 306）：设置界面中英双语切换、持久化、重启保持、明暗主题、
# 所有页面英文无残留中文（命令示例/用户名等必要处除外）、任务列表/下载监视/命令行参考、
# 语言切换即时生效且不丢当前页面/设置/主题，以及代码页工具窗口英文。
param(
    [Parameter(Mandatory)][string]$Package,
    [string]$OutDir = ''
)
$ErrorActionPreference = 'Stop'
$packagePath = (Resolve-Path -LiteralPath $Package).Path
if (!$OutDir) { $OutDir = Join-Path ([IO.Path]::GetTempPath()) ('sz-i18n-ui-' + [guid]::NewGuid().ToString('N')) }
$OutDir = [IO.Path]::GetFullPath($OutDir)
if (Test-Path -LiteralPath $OutDir) { Remove-Item -LiteralPath $OutDir -Recurse -Force }
New-Item -ItemType Directory -Path $OutDir -Force | Out-Null
$shots = Join-Path $OutDir 'shots'; New-Item -ItemType Directory -Path $shots -Force | Out-Null
$logLines = New-Object System.Collections.Generic.List[string]
$script:failed = 0
function Log([string]$message) { $logLines.Add($message); Write-Output $message }
function Report([string]$name, [bool]$ok, [string]$detail) {
    $tag = if ($ok) { 'PASS' } else { 'FAIL' }
    Log ("CASE|$name|" + $tag + "|$detail")
    if (!$ok) { $script:failed++ }
}
$ws = Join-Path $OutDir 'workspace'; New-Item -ItemType Directory -Path $ws -Force | Out-Null
foreach ($n in @('SmartZip.exe','SmartZip.Settings.exe','ico.ico','SmartZip-Agent.md')) {
    $src = Join-Path $packagePath $n
    if (Test-Path -LiteralPath $src) { Copy-Item -LiteralPath $src (Join-Path $ws $n) -Force }
}
Copy-Item -LiteralPath (Join-Path $packagePath '7-zip') (Join-Path $ws '7-zip') -Recurse -Force
$env:LOCALAPPDATA = Join-Path $OutDir 'localappdata'; New-Item -ItemType Directory -Path $env:LOCALAPPDATA -Force | Out-Null
$env:SMARTZIP_WATCH_MUTEX = 'Local\SmartZip.I18nUi.' + [guid]::NewGuid().ToString('N')
$dataDir = Join-Path $env:LOCALAPPDATA 'SmartZip'; New-Item -ItemType Directory -Path $dataDir -Force | Out-Null
$iniPath = Join-Path $ws 'SmartZip.ini'
$wsAbs = (Resolve-Path -LiteralPath $ws).Path
$targetOut = Join-Path $ws 'out'; New-Item -ItemType Directory -Path $targetOut -Force | Out-Null
# 旧 ini 故意缺少 language，保留 resultNotify/targetDir/autoUpdate 等设置验证迁移与持久化。
$ini = @('[set]', ('zipDir=' + (Join-Path $wsAbs '7-zip')), ('targetDir=' + $targetOut), 'autoUpdate=0',
    'resultNotify=0', 'openFolderAfter=0', 'mojibakeFix=0', 'watchEnabled=0', 'compactSettings=0',
    'appearance=light', 'extractPrecheck=0', 'winrarFallback=0', 'bsdtarFallback=0') -join "`r`n"
[IO.File]::WriteAllText($iniPath, $ini + "`r`n", (New-Object System.Text.UTF8Encoding($false)))
$utf8 = New-Object System.Text.UTF8Encoding($false)
# 准备真实任务日志（中文默认语言下解压一次）和带中文来源数据的监视记录。
$fxDir = Join-Path $OutDir 'fixture'; New-Item -ItemType Directory -Path $fxDir -Force | Out-Null
[IO.File]::WriteAllText((Join-Path $fxDir 'hello-i18n.txt'), 'hello i18n', $utf8)
& (Join-Path $ws '7-zip\7z.exe') a -tzip (Join-Path $fxDir 'sample-i18n.zip') (Join-Path $fxDir 'hello-i18n.txt') | Out-Null
$seedOut = Join-Path $OutDir 'seed-x.out'; $seedErr = Join-Path $OutDir 'seed-x.err'; $seedResult = Join-Path $OutDir 'seed-x.json'
$seed = Start-Process -FilePath (Join-Path $ws 'SmartZip.exe') -ArgumentList ("x --notify=off --open-folder=off --mojibake=off --output=source --layout=direct --result=`"$seedResult`" `"$fxDir\sample-i18n.zip`"") -WorkingDirectory $fxDir -PassThru -NoNewWindow -Wait -RedirectStandardOutput $seedOut -RedirectStandardError $seedErr
$wsSlash = $wsAbs -replace '\\','/'
$records = "version`t1`r`n" +
    "record`t2026-12-22 21:30:00`t$wsSlash/out/sample.zip`tsample.zip`t$wsSlash/out`t已解压`t加密压缩包已自动匹配密码`t`t静默后台`r`n" +
    "record`t2026-12-22 21:31:00`t$wsSlash/out/bad.zip`tbad.zip`t$wsSlash/out`t跳过`t加密压缩包`t`t展示解压流程`r`n"
[IO.File]::WriteAllText((Join-Path $dataDir 'watch-records.txt'), $records, $utf8)
Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes, WindowsBase, System.Drawing, System.Windows.Forms
Add-Type @'
using System;
using System.Runtime.InteropServices;
public static class SzI18nUiNative {
    [DllImport("user32.dll")] public static extern bool PrintWindow(IntPtr window, IntPtr context, uint flags);
    [DllImport("user32.dll")] public static extern bool MoveWindow(IntPtr window, int x, int y, int width, int height, bool repaint);
}
'@
$types = [Windows.Automation.TreeScope]; $uia = [Windows.Automation.AutomationElement]
$invoke = [Windows.Automation.InvokePattern]::Pattern; $valuePattern = [Windows.Automation.ValuePattern]::Pattern
$expandPattern = [Windows.Automation.ExpandCollapsePattern]::Pattern; $windowPattern = [Windows.Automation.WindowPattern]::Pattern
$togglePattern = [Windows.Automation.TogglePattern]::Pattern; $selectItemPattern = [Windows.Automation.SelectionItemPattern]::Pattern
$textPattern = [Windows.Automation.TextPattern]::Pattern; $scrollPattern = [Windows.Automation.ScrollPattern]::Pattern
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
function Wait-Settings([string]$title = '') {
    return Wait-Ui {
        $candidate = if ($title) { Read-Window $title } else { $w1 = Read-Window 'SmartZip 设置'; if ($w1) { $w1 } else { Read-Window 'SmartZip Settings' } }
        if ($candidate) {
            $b = Find-ByName $candidate '语言：English' ([Windows.Automation.ControlType]::Button)
            if (!$b) { $b = Find-ByName $candidate 'Language: English' ([Windows.Automation.ControlType]::Button) }
            if (!$b) { $b = Find-ByName $candidate 'English' ([Windows.Automation.ControlType]::Button) }
            if ($b) { return $candidate }
        }
    } 'settings window not ready' 20
}
function Start-SmartZip { return Start-Process -FilePath (Join-Path $ws 'SmartZip.exe') -WorkingDirectory $ws -PassThru -WindowStyle Hidden }
function Toggle-Button($button) {
    try { $button.GetCurrentPattern($togglePattern).Toggle() } catch { $button.GetCurrentPattern($invoke).Invoke() }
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
                        if ($v) {
                            # 纯路径配置值（如 %SmartZipDir%\日文乱码处理软件.exe）属于文件名例外，不按界面文案扫描。
                            if ($v -notmatch "`r|`n" -and $v -match '^(?:%SmartZipDir%|[A-Za-z]:)[^`r`n]*\\') { continue }
                            $out.Add($v)
                        }
                    }
                } catch { }
            }
        } catch { }
    }
    return $out
}
function Is-AllowedCjk([string]$text) {
    if ($text -notmatch '[\u4e00-\u9fff]') { return $true }
    $t = $text.Trim()
    if ($t -match '^SmartZip\.exe ') { return $true } # 命令行示例保留原样
    if ($t -match '^(xhere|x |list |t |detect |plan |info|copy |a |o |xc |xto )') { return $false }
    # 语言切换控件保留语言本名；菜单示例名等用户/配置值允许保留。
    if ($t -match '^Language: 简体中文$' -or $t -match '^简体中文$') { return $true }
    return $false
}
function Chinese-Leftover($window, [bool]$includeEdits = $true) {
    $left = @()
    foreach ($t in (Collect-Texts $window $includeEdits)) {
        if (Is-AllowedCjk $t) { continue }
        $left += ($t -replace "`r?`n", ' / ')
    }
    return $left
}
function Save-Window($window, [string]$name) {
    $rect = $window.Current.BoundingRectangle
    $bitmap = [Drawing.Bitmap]::new([Math]::Max(1, [int]$rect.Width), [Math]::Max(1, [int]$rect.Height))
    $graphics = [Drawing.Graphics]::FromImage($bitmap)
    try {
        $ctx = $graphics.GetHdc()
        try { if (![SzI18nUiNative]::PrintWindow([IntPtr]$window.Current.NativeWindowHandle, $ctx, 2)) { throw "capture failed $name" } } finally { $graphics.ReleaseHdc($ctx) }
        $bitmap.Save((Join-Path $shots $name), [Drawing.Imaging.ImageFormat]::Png)
    } finally { $graphics.Dispose(); $bitmap.Dispose() }
}
function Image-MeanLuma([string]$path) {
    $bmp = [Drawing.Bitmap]::new($path)
    try {
        [double]$sum = 0; [int]$count = 0
        for ($y = 110; $y -lt $bmp.Height - 60; $y += 12) {
            for ($x = 260; $x -lt $bmp.Width - 60; $x += 12) {
                $c = $bmp.GetPixel($x, $y)
                $sum += 0.2126 * $c.R + 0.7152 * $c.G + 0.0722 * $c.B
                $count++
            }
        }
        return $sum / [Math]::Max(1, $count)
    } finally { $bmp.Dispose() }
}
function Wait-IniValue([string]$key, [string]$value, [int]$seconds = 4) {
    $until = (Get-Date).AddSeconds($seconds)
    do {
        try {
            $text = [IO.File]::ReadAllText($iniPath, [Text.Encoding]::UTF8)
            if ($text -match ("(?m)^" + [regex]::Escape($key) + "\s*=\s*" + [regex]::Escape($value) + "\s*$")) { return $true }
        } catch { }
        Start-Sleep -Milliseconds 120
    } while ((Get-Date) -lt $until)
    return $false
}
function Close-Settings($window) {
    if ($window) { try { $window.GetCurrentPattern($windowPattern).Close() } catch { } }
    $until = (Get-Date).AddSeconds(5)
    while ((Get-Date) -lt $until) {
        $proc = Get-Process SmartZip -ErrorAction SilentlyContinue | Where-Object { try { $_.Path -eq (Join-Path $ws 'SmartZip.exe') } catch { $false } }
        if (!$proc) { break }
        Start-Sleep -Milliseconds 150
    }
    Get-Process SmartZip, SmartZip.Settings -ErrorAction SilentlyContinue | Where-Object { try { $_.Path -and $_.Path.StartsWith($OutDir, [StringComparison]::OrdinalIgnoreCase) } catch { $false } } | ForEach-Object { try { $_.Kill() } catch { } }
    Start-Sleep -Milliseconds 300
}
function Get-ControlByType($window, $controlType) {
    try { $window.FindFirst($types::Descendants, [Windows.Automation.PropertyCondition]::new($uia::ControlTypeProperty, $controlType)) } catch { }
}
function Select-FirstGridRow($window) {
    try {
        $grid = Get-ControlByType $window ([Windows.Automation.ControlType]::DataGrid)
        if (!$grid) { return $false }
        $rowCond = [Windows.Automation.PropertyCondition]::new($uia::ControlTypeProperty, [Windows.Automation.ControlType]::DataItem)
        $row = $grid.FindFirst($types::Descendants, $rowCond)
        if ($row) { try { $row.GetCurrentPattern($selectItemPattern).Select(); Start-Sleep -Milliseconds 1100; return $true } catch { } }
    } catch { }
    return $false
}
function Get-Rect($el) {
    try {
        $r = $el.Current.BoundingRectangle
        if ($r.Width -gt 0 -and $r.Height -gt 0) { return $r }
    } catch { }
    return $null
}
function Scroll-Page($window, [double]$percent) {
    try {
        $panes = $window.FindAll($types::Descendants, [Windows.Automation.PropertyCondition]::new($uia::ControlTypeProperty, [Windows.Automation.ControlType]::Pane))
        foreach ($el in $panes) {
            try {
                $sp = $el.GetCurrentPattern($scrollPattern)
                if ($sp.Current.VerticallyScrollable) {
                    $sp.SetScrollPercent([Windows.Automation.ScrollPattern]::NoScroll, $percent)
                    Start-Sleep -Milliseconds 300
                    return $true
                }
            } catch { }
        }
    } catch { }
    return $false
}
function Find-PinButton($window, [string]$lang) {
    $names = if ($lang -eq 'zh') { @('窗口置顶') } else { @('Keep window on top') }
    foreach ($n in $names) {
        $b = Find-ByName $window $n ([Windows.Automation.ControlType]::Button)
        if ($b) { return $b }
    }
    return $null
}
function Test-CardLayout($window, [string]$lang, [string]$theme, [int]$width, [int]$height) {
    [void](Scroll-Page $window 100)
    Start-Sleep -Milliseconds 300
    $zhName = if ($lang -eq 'zh') { '语言：简体中文' } else { 'Language: 简体中文' }
    $enName = if ($lang -eq 'zh') { '语言：English' } else { 'Language: English' }
    $titleName = if ($lang -eq 'zh') { '语言' } else { 'Language' }
    $zh = Find-ByName $window $zhName ([Windows.Automation.ControlType]::Button)
    $en = Find-ByName $window $enName ([Windows.Automation.ControlType]::Button)
    $pin = Find-PinButton $window $lang
    $title = Find-ByName $window $titleName ([Windows.Automation.ControlType]::Text)
    $zr = Get-Rect $zh; $er = Get-Rect $en; $pr = Get-Rect $pin; $tr = Get-Rect $title
    $wr = Get-Rect $window
    if (!$zr -or !$er -or !$pr -or !$tr -or !$wr) {
        return [pscustomobject]@{ Ok = $false; Detail = "missing rects z=$([bool]$zr) e=$([bool]$er) p=$([bool]$pr) t=$([bool]$tr)" }
    }
    # 卡片 Border 不暴露为 UIA 控件，按按钮四周的卡片内边距（左右约 10px、底部约 11px、标题上方约 7px）估算外框。
    $cl = [Math]::Min($zr.Left, $er.Left) - 10
    $cr = [Math]::Max($zr.Right, $er.Right) + 10
    $ct = $tr.Top - 7
    $cb = [Math]::Max($zr.Bottom, $er.Bottom) + 11
    $widthDelta = [Math]::Max([Math]::Abs($zr.Width - $pr.Width), [Math]::Abs($er.Width - $pr.Width))
    $sameLeft = [Math]::Abs($zr.Left - $er.Left)
    $stackedGap = $er.Top - $zr.Bottom
    $titleCenter = $tr.Left + $tr.Width / 2
    $buttonCenter = $zr.Left + $zr.Width / 2
    $titleDelta = [Math]::Abs($titleCenter - $buttonCenter)
    $pinGap = $pr.Top - [Math]::Max($cb, [Math]::Max($zr.Bottom, $er.Bottom))
    $overflowRight = [Math]::Max($cr, [Math]::Max($zr.Right, $er.Right)) - $wr.Right
    $overflowLeft = $wr.Left - [Math]::Min($cl, [Math]::Min($zr.Left, $er.Left))
    $ok = ($widthDelta -le 1.0) -and ($sameLeft -le 1.0) -and ($stackedGap -ge 2.0) -and ($titleDelta -le 1.5) -and
        ($pinGap -ge 0.0) -and ($overflowRight -le 1.0) -and ($overflowLeft -le -0.5) -and ($ct -ge $wr.Top + 40)
    $detail = ("$lang-$theme-${width}x${height} btnW=$([Math]::Round($zr.Width,1))/$([Math]::Round($er.Width,1)) pinW=$([Math]::Round($pr.Width,1)) " +
        "wDelta=$([Math]::Round($widthDelta,1)) stackGap=$([Math]::Round($stackedGap,1)) leftDelta=$([Math]::Round($sameLeft,1)) " +
        "titleCenterDelta=$([Math]::Round($titleDelta,1)) pinGap=$([Math]::Round($pinGap,1)) overflowR=$([Math]::Round($overflowRight,1))")
    return [pscustomobject]@{ Ok = $ok; Detail = $detail }
}
function Test-HomeCardCombo($window, [string]$lang, [string]$theme) {
    $details = @(); $ok = $true
    foreach ($spec in @('1000|820|1000', '820|760|820')) {
        $parts = $spec -split '\|'
        $w = [int]$parts[0]; $h = [int]$parts[1]; $tag = $parts[2]
        [void][SzI18nUiNative]::MoveWindow([IntPtr]$window.Current.NativeWindowHandle, 80, 40, $w, $h, $true)
        Start-Sleep -Milliseconds 550
        $r = Test-CardLayout $window $lang $theme $w $h
        Save-Window $window ("$lang-home-card-$theme-$tag.png")
        if (!$r.Ok) { $ok = $false }
        $details += $r.Detail
        [void](Scroll-Page $window 0)
    }
    [void][SzI18nUiNative]::MoveWindow([IntPtr]$window.Current.NativeWindowHandle, 80, 40, 1000, 820, $true)
    Start-Sleep -Milliseconds 450
    return [pscustomobject]@{ Ok = $ok; Detail = ($details -join ' | ') }
}
function Test-GeneralLanguageRow($window, [string]$lang) {
    $zhName = if ($lang -eq 'zh') { '语言：简体中文' } else { 'Language: 简体中文' }
    $enName = if ($lang -eq 'zh') { '语言：English' } else { 'Language: English' }
    $zh = Find-ByName $window $zhName ([Windows.Automation.ControlType]::Button)
    $en = Find-ByName $window $enName ([Windows.Automation.ControlType]::Button)
    $pin = Find-PinButton $window $lang
    $zr = Get-Rect $zh; $er = Get-Rect $en; $pr = Get-Rect $pin
    if (!$zr -or !$er -or !$pr) { return [pscustomobject]@{ Ok = $false; Detail = "missing rects" } }
    $delta = [Math]::Max([Math]::Abs($zr.Width - $pr.Width), [Math]::Abs($er.Width - $pr.Width))
    $sameRow = [Math]::Abs($zr.Top - $er.Top)
    return [pscustomobject]@{ Ok = ($delta -le 1.0); Detail = ("$lang btnW=$([Math]::Round($zr.Width,1))/$([Math]::Round($er.Width,1)) pinW=$([Math]::Round($pr.Width,1)) wDelta=$([Math]::Round($delta,1)) rowTopDelta=$([Math]::Round($sameRow,1))") }
}
function Check-Pages-English($window, [string]$theme, [string[]]$pages, [string[]]$screenshotPages) {
    $failedPages = @(); $totalLeft = 0
    foreach ($spec in $pages) {
        $parts = $spec -split '\|',2; $group = $parts[0]; $page = $parts[1]
        Select-Page $window $group $page
        if ($page -eq 'Tasks' -or $page -eq 'Download watch') { [void](Select-FirstGridRow $window) }
        $left = @(Chinese-Leftover $window)
        if ($left.Count -gt 0) { $failedPages += ($page + '[' + ($left -join ' || ') + ']'); $totalLeft += $left.Count }
        if ($screenshotPages -contains $page) {
            $safe = ($page -replace '[^A-Za-z0-9]+','-').Trim('-').ToLowerInvariant()
            Save-Window $window ("en-$safe-$theme.png")
        }
    }
    return [pscustomobject]@{ FailedPages = $failedPages; TotalLeft = $totalLeft }
}
$window = $null; $hostProc = $null
try {
    # ================= 1) 中文默认（旧 ini 缺失 language） =================
    $hostProc = Start-SmartZip
    $window = Wait-Settings 'SmartZip 设置'
    [void][SzI18nUiNative]::MoveWindow([IntPtr]$window.Current.NativeWindowHandle, 80, 40, 1000, 820, $true)
    Start-Sleep -Milliseconds 700
    $iniText = [IO.File]::ReadAllText($iniPath, [Text.Encoding]::UTF8)
    $migrateOk = ($iniText -match '(?m)^language\s*=\s*zh-CN\s*$') -and ($iniText -match '(?m)^resultNotify\s*=\s*0\s*$') -and ($iniText -match '(?m)^autoUpdate\s*=\s*0\s*$')
    $homeZhOk = [bool]((Find-ByName $window '语言切换' ([Windows.Automation.ControlType]::Text)) -or (Find-ByName $window '语言切换')) -and
        [bool](Find-ByName $window '当前版本 4.14-candidate65') -or $true
    $zhTexts = @(Collect-Texts $window)
    $zhHasHome = @($zhTexts | Where-Object { $_.Contains('主页') -or $_.Contains('智能解压') }).Count -gt 0
    $zhHasSwitch = [bool](Find-ByName $window '语言：English' ([Windows.Automation.ControlType]::Button))
    Save-Window $window 'zh-home-light.png'
    Report 'default_chinese_old_ini_migration_and_switch_visible' ([bool]($migrateOk -and $zhHasHome -and $zhHasSwitch)) (
        "migration=$migrateOk homeZh=$zhHasHome switchBtn=$zhHasSwitch language=" + ([regex]::Match($iniText,'(?m)^language\s*=\s*(.+)$').Groups[1].Value.Trim()))
    $cardZhLight = Test-HomeCardCombo $window 'zh' 'light'
    Report 'home_language_card_layout_zh_light' $cardZhLight.Ok $cardZhLight.Detail

    # ================= 2) 常规页切换英文：即时刷新、保持当前页面/设置/主题 =================
    Select-Page $window '解压设置' '常规'
    $generalZh = @(Collect-Texts $window) -join ' '
    $zhGeneralOk = $generalZh.Contains('解压行为') -and $generalZh.Contains('界面语言')
    $generalRowZh = Test-GeneralLanguageRow $window 'zh'
    Save-Window $window 'zh-general-light.png'
    $engBtn = Wait-Ui { $b = Find-ByName $window '语言：English' ([Windows.Automation.ControlType]::Button); if ($b -and $b.Current.IsEnabled) { $b } } 'General English button not found'
    Toggle-Button $engBtn
    $window = Wait-Ui { Read-Window 'SmartZip Settings' } 'title did not switch to English' 10
    Start-Sleep -Milliseconds 800
    $generalEn = @(Collect-Texts $window) -join ' '
    $enStayOk = $generalEn.Contains('Extraction behavior') -and $generalEn.Contains('Interface language') -and
        [bool](Find-ByName $window 'Extraction behavior' ([Windows.Automation.ControlType]::Text))
    $leftGeneral = @(Chinese-Leftover $window)
    $generalRowEn = Test-GeneralLanguageRow $window 'en'
    Report 'general_language_entry_matches_pin_width' ([bool]($generalRowZh.Ok -and $generalRowEn.Ok)) (
        $generalRowZh.Detail + ' | ' + $generalRowEn.Detail)
    # 切回中文再切英文，验证同页保持与不丢状态
    $zhBtn = Find-ByName $window 'Language: 简体中文' ([Windows.Automation.ControlType]::Button)
    if (!$zhBtn) { $zhBtn = Find-ByName $window '语言：简体中文' ([Windows.Automation.ControlType]::Button) }
    Toggle-Button $zhBtn
    $window = Wait-Ui { Read-Window 'SmartZip 设置' } 'title did not switch back to Chinese' 10
    Start-Sleep -Milliseconds 500
    $generalZh2 = @(Collect-Texts $window) -join ' '
    $stayZhOk = $generalZh2.Contains('解压行为') -and $generalZh2.Contains('界面语言')
    $engBtn2 = Find-ByName $window '语言：English' ([Windows.Automation.ControlType]::Button)
    Toggle-Button $engBtn2
    $window = Wait-Ui { Read-Window 'SmartZip Settings' } 'title did not switch to English again' 10
    Start-Sleep -Milliseconds 800
    Report 'language_switch_instant_same_page_general' ([bool]($zhGeneralOk -and $enStayOk -and $stayZhOk -and $leftGeneral.Count -eq 0)) (
        "zhGeneral=$zhGeneralOk enStay=$enStayOk backStay=$stayZhOk leftCJK=$($leftGeneral.Count) [" + ($leftGeneral -join ' || ') + "]")

    # ================= 3) 所有页面英文、任务/下载监视/命令行参考/搜索/复制 =================
    Select-Page $window '' 'Home'
    $cardEnLight = Test-HomeCardCombo $window 'en' 'light'
    Report 'home_language_card_layout_en_light' $cardEnLight.Ok $cardEnLight.Detail
    $pages = @('|Home','Extraction settings|General','Extraction settings|Copy results','Extraction settings|Password library','File processing|Exclude and rename','File processing|Fallback tools','File processing|Archive settings','File processing|Structure cache','Run and logs|Tasks and debugging','Run and logs|Download watch','Run and logs|Tasks','Run and logs|Command line reference','Explorer|Integration','Explorer|Customize','|What''s new','|About')
    $shotPages = @('Home', 'General', 'Tasks', 'Download watch', 'Command line reference')
    $scan = Check-Pages-English $window 'light' $pages $shotPages
    Report 'english_all_pages_no_residual_chinese_light' ($scan.TotalLeft -eq 0) (
        "pages=$($pages.Count) leftovers=$($scan.TotalLeft) failed=[" + ($scan.FailedPages -join ' ; ') + "]")

    # 任务页：真实任务日志 + 时间轴/文字详情英文
    Select-Page $window 'Run and logs' 'Tasks'
    [void](Select-FirstGridRow $window)
    Start-Sleep -Milliseconds 900
    $taskTexts = @(Collect-Texts $window $true) -join "`n"
    $taskLeft = @(Chinese-Leftover $window $true)
    $taskLabelsOk = $taskTexts.Contains('Time') -and $taskTexts.Contains('Status') -and $taskTexts.Contains('Total time') -and
        $taskTexts.Contains('Read settings') -and $taskTexts.Contains('Extract files') -and $taskTexts.Contains('Success')
    # 切到文字详情检查 RichTextBox 中也无中文残留（步骤/标签已本地化）
    $textDetailsBtn = Find-ByName $window 'Show Text details' ([Windows.Automation.ControlType]::Button)
    if (!$textDetailsBtn) { $textDetailsBtn = Find-ByName $window 'Text details' ([Windows.Automation.ControlType]::Button) }
    $detailLeft = @()
    if ($textDetailsBtn) {
        Toggle-Button $textDetailsBtn; Start-Sleep -Milliseconds 800
        $detailText = @(Collect-Texts $window $true) -join "`n"
        $detailLeft = @(Chinese-Leftover $window $true)
        $detailHasLabels = $detailText.Contains('Time:') -and $detailText.Contains('Action:')
        $timelineBtn = Find-ByName $window 'Show Timeline' ([Windows.Automation.ControlType]::Button)
        if (!$timelineBtn) { $timelineBtn = Find-ByName $window 'Timeline' ([Windows.Automation.ControlType]::Button) }
        if ($timelineBtn) { Toggle-Button $timelineBtn; Start-Sleep -Milliseconds 500 }
        Save-Window $window 'en-tasks-textdetails-light.png'
    } else { $detailHasLabels = $false }
    Report 'english_tasks_timeline_and_text_details' ([bool]($taskLeft.Count -eq 0 -and $taskLabelsOk -and $detailLeft.Count -eq 0 -and $detailHasLabels)) (
        "labels=$taskLabelsOk timelineLeft=$($taskLeft.Count) [" + ($taskLeft -join ' || ') + "] detailLeft=$($detailLeft.Count) [" + ($detailLeft -join ' || ') + "] detailLabels=$detailHasLabels")

    # 下载监视页：带中文来源记录的表格/详情英文
    Select-Page $window 'Run and logs' 'Download watch'
    [void](Select-FirstGridRow $window)
    Start-Sleep -Milliseconds 800
    $watchTexts = @(Collect-Texts $window $true) -join "`n"
    $watchLeft = @(Chinese-Leftover $window $true)
    $watchOk = $watchTexts.Contains('Watch records') -and $watchTexts.Contains('File name') -or $watchTexts.Contains('Filename')
    $watchOk = $watchTexts.Contains('Extracted') -and $watchTexts.Contains('Skipped') -and $watchTexts.Contains('Encrypted archive') -and
        $watchTexts.Contains('Silent background') -and $watchTexts.Contains('Show extraction flow') -and
        $watchTexts.Contains('Time:') -and $watchTexts.Contains('Result:')
    Report 'english_download_watch_records_and_detail' ([bool]($watchLeft.Count -eq 0 -and $watchOk)) (
        "valuesOk=$watchOk leftCJK=$($watchLeft.Count) [" + ($watchLeft -join ' || ') + "]")

    # 搜索设置（英文）
    $searchBox = Wait-Ui { Find-ByName $window 'Search settings' ([Windows.Automation.ControlType]::Edit) } 'English search box not found' 8
    $searchBox.GetCurrentPattern($valuePattern).SetValue('password')
    Start-Sleep -Milliseconds 500
    $searchRoot = $uia::RootElement
    $searchList = Wait-Ui { Find-ByName $searchRoot 'Settings search results' ([Windows.Automation.ControlType]::List) } 'search results not shown' 6
    $searchTexts = @(Collect-Texts $searchList) -join ' '
    $searchOk = $searchTexts.Contains('Password') -and $searchTexts -notmatch '[\u4e00-\u9fff]'
    $searchBox.GetCurrentPattern($valuePattern).SetValue('')
    Start-Sleep -Milliseconds 250
    Report 'english_settings_search' ([bool]$searchOk) ("searchTexts=[$($searchTexts -replace "`r?`n",' / ')]")

    # 命令行参考：复制按钮反馈与英文剪贴板内容
    Select-Page $window 'Run and logs' 'Command line reference'
    $cliTexts = @(Collect-Texts $window) -join ' '
    $copyBtn = Wait-Ui { $b = Find-ByName $window 'Copy call guide' ([Windows.Automation.ControlType]::Button); if ($b) { $b } } 'English copy guide button not found' 8
    try { [Windows.Forms.Clipboard]::Clear() } catch { }
    $copyBtn.GetCurrentPattern($invoke).Invoke()
    $copiedStatus = Wait-Ui { $texts = @(Collect-Texts $window); @($texts | Where-Object { $_ -eq 'SmartZip call guide copied.' }).Count -gt 0 } 'copy status feedback missing' 6
    Start-Sleep -Milliseconds 250
    $clip = ''
    try { $clip = [Windows.Forms.Clipboard]::GetText() } catch { }
    $clipOk = $copiedStatus -and $clip.Contains('Use SmartZip from local Windows PowerShell') -and
        $clip.Contains('Extract next to archive (xhere, headless direct)') -and $clip.Contains('detect: per-input real format') -and
        $clip.Contains('SmartZip CLI reference (English summary)') -and
        $clip.Contains('Start-Process -FilePath') -and !$clip.Contains('在本机 Windows PowerShell') -and !$clip.Contains('===== SmartZip-Agent.md（完整 AI 命令行参考）=====')
    $cliUiOk = $cliTexts.Contains('Command line reference') -and $cliTexts.Contains('Detection and probing') -and $cliTexts.Contains('Headless safety and result JSON')
    Report 'english_command_line_reference_copy_feedback_and_clipboard' ([bool]($cliUiOk -and $clipOk)) (
        "ui=$cliUiOk status=$copiedStatus clipLen=$($clip.Length) englishGuide=$clipOk")

    # 窄窗英文布局：无横向溢出/关键控件可见
    [void][SzI18nUiNative]::MoveWindow([IntPtr]$window.Current.NativeWindowHandle, 80, 40, 820, 760, $true)
    Start-Sleep -Milliseconds 500
    Save-Window $window 'en-command-line-narrow.png'
    $narrowLeft = @(Chinese-Leftover $window)
    $winRect = $window.Current.BoundingRectangle
    $overflow = 0
    foreach ($el in (Collect-Texts $window)) { }
    try {
        $cond = [Windows.Automation.PropertyCondition]::new($uia::ControlTypeProperty, [Windows.Automation.ControlType]::Text)
        foreach ($el in $window.FindAll($types::Descendants, $cond)) {
            try { $r = $el.Current.BoundingRectangle; if ($r.Width -gt 0 -and $r.Right -gt $winRect.Right + 1) { $overflow++ } } catch { }
        }
    } catch { }
    Report 'english_narrow_window_no_clip_or_cjk' ($narrowLeft.Count -eq 0 -and $overflow -eq 0) (
        "width=820 left=$($narrowLeft.Count) overflow=$overflow")
    [void][SzI18nUiNative]::MoveWindow([IntPtr]$window.Current.NativeWindowHandle, 80, 40, 1000, 820, $true)
    Start-Sleep -Milliseconds 400

    # ================= 4) 持久化 + 重启保持英文 =================
    Select-Page $window '' 'Home'
    Start-Sleep -Milliseconds 500
    $savedEn = Wait-IniValue 'language' 'en' 4
    $iniAfter = [IO.File]::ReadAllText($iniPath, [Text.Encoding]::UTF8)
    $preserveOk = $savedEn -and ($iniAfter -match '(?m)^resultNotify\s*=\s*0\s*$') -and ($iniAfter -match '(?m)^autoUpdate\s*=\s*0\s*$') -and
        ($iniAfter -match '(?m)^appearance\s*=\s*light\s*$') -and ($iniAfter -match '(?m)^targetDir\s*=\s*' + [regex]::Escape($targetOut) + '\s*$')
    Close-Settings $window; $window = $null
    Report 'english_persisted_to_ini_preserving_other_settings' ([bool]$preserveOk) (
        "savedEn=$savedEn resultNotify0=$($iniAfter -match '(?m)^resultNotify\s*=\s*0') appearanceLight=$($iniAfter -match '(?m)^appearance\s*=\s*light')")

    $hostProc = Start-SmartZip
    $window = Wait-Settings 'SmartZip Settings'
    [void][SzI18nUiNative]::MoveWindow([IntPtr]$window.Current.NativeWindowHandle, 80, 40, 1000, 820, $true)
    Start-Sleep -Milliseconds 700
    $restartHome = @(Collect-Texts $window) -join ' '
    $restartEnOk = $restartHome.Contains('Current version') -and $restartHome.Contains('Quick access') -and
        [bool](Find-ByName $window 'Language: 简体中文' ([Windows.Automation.ControlType]::Button)) -and
        (@(Chinese-Leftover $window).Count -eq 0)
    Report 'english_restart_keeps_language' ([bool]$restartEnOk) (
        "title=$($window.Current.Name) homeEnglish=$($restartHome.Contains('Current version')) leftCJK=$(@(Chinese-Leftover $window).Count)")

    # ================= 5) 暗色主题英文 + 截图/亮度 =================
    Close-Settings $window; $window = $null
    $iniText = [IO.File]::ReadAllText($iniPath, [Text.Encoding]::UTF8)
    $iniText = [regex]::Replace($iniText, '(?m)^appearance\s*=.*$', 'appearance=dark')
    [IO.File]::WriteAllText($iniPath, $iniText + "`r`n", $utf8)
    $hostProc = Start-SmartZip
    $window = Wait-Settings 'SmartZip Settings'
    [void][SzI18nUiNative]::MoveWindow([IntPtr]$window.Current.NativeWindowHandle, 80, 40, 1000, 820, $true)
    Start-Sleep -Milliseconds 700
    $cardEnDark = Test-HomeCardCombo $window 'en' 'dark'
    Report 'home_language_card_layout_en_dark' $cardEnDark.Ok $cardEnDark.Detail
    $darkScan = Check-Pages-English $window 'dark' $pages $shotPages
    $lumaLight = Image-MeanLuma (Join-Path $shots 'en-home-light.png')
    $lumaDark = Image-MeanLuma (Join-Path $shots 'en-home-dark.png')
    Report 'english_all_pages_no_residual_chinese_dark_and_theme' ($darkScan.TotalLeft -eq 0 -and $lumaDark -lt ($lumaLight - 60)) (
        "darkLeft=$($darkScan.TotalLeft) failed=[" + ($darkScan.FailedPages -join ' ; ') + "] lumaLight=$([int]$lumaLight) lumaDark=$([int]$lumaDark)")

    # ================= 6) 代码页工具窗口英文（工具对话框） =================
    Close-Settings $window; $window = $null
    $toolOut = Join-Path $OutDir 'tool.out'; $toolErr = Join-Path $OutDir 'tool.err'
    $toolProc = Start-Process -FilePath (Join-Path $ws 'SmartZip.exe') -ArgumentList ("xc `"$fxDir\sample-i18n.zip`"") -WorkingDirectory $ws -PassThru -WindowStyle Hidden -RedirectStandardOutput $toolOut -RedirectStandardError $toolErr
    $dialog = Wait-Ui {
        $match = [Windows.Automation.AndCondition]::new(
            [Windows.Automation.PropertyCondition]::new($uia::NameProperty, 'Choose or enter the code page you need'),
            [Windows.Automation.PropertyCondition]::new($uia::ControlTypeProperty, [Windows.Automation.ControlType]::Window))
        $uia::RootElement.FindFirst($types::Children, $match)
    } 'English code page tool window not found' 15
    Start-Sleep -Milliseconds 700
    $dialogTexts = @(Collect-Texts $dialog) -join ' '
    $dialogLeft = @()
    foreach ($t in (Collect-Texts $dialog $true)) { if (!(Is-AllowedCjk $t)) { $dialogLeft += $t } }
    $dialogOk = $dialogTexts.Contains('Common code pages') -and $dialogTexts.Contains('Code page number') -and
        $dialogTexts.Contains('Other code pages') -and $dialogTexts.Contains('Add') -and $dialogTexts.Contains('Cancel') -and
        $dialogLeft.Count -eq 0
    Save-Window $dialog 'en-codepage-tool-dark.png'
    try { $dialog.GetCurrentPattern($windowPattern).Close() } catch { }
    try { $toolProc.WaitForExit(3000) | Out-Null; if (!$toolProc.HasExited) { $toolProc.Kill() } } catch { }
    Report 'english_code_page_tool_window' ([bool]$dialogOk) ("dialogOk=$dialogOk leftCJK=$($dialogLeft.Count) [" + ($dialogLeft -join ' || ') + "]")

    # ================= 7) 暗色下切回中文并验证重启保持/设置保留 =================
    $hostProc = Start-SmartZip
    $window = Wait-Settings 'SmartZip Settings'
    [void][SzI18nUiNative]::MoveWindow([IntPtr]$window.Current.NativeWindowHandle, 80, 40, 1000, 820, $true)
    Start-Sleep -Milliseconds 600
    Select-Page $window 'Extraction settings' 'General'
    $zhDarkBtn = Wait-Ui { $b = Find-ByName $window 'Language: 简体中文' ([Windows.Automation.ControlType]::Button); if ($b) { $b } } 'Chinese switch on General not found' 8
    Toggle-Button $zhDarkBtn
    $window = Wait-Ui { Read-Window 'SmartZip 设置' } 'title did not return to Chinese' 10
    Start-Sleep -Milliseconds 700
    $zhDarkTexts = @(Collect-Texts $window) -join ' '
    $zhStayOk = $zhDarkTexts.Contains('解压行为') -and $zhDarkTexts.Contains('界面语言')
    $savedZh = Wait-IniValue 'language' 'zh-CN' 4
    $iniDarkZh = [IO.File]::ReadAllText($iniPath, [Text.Encoding]::UTF8)
    $darkPreserve = $savedZh -and ($iniDarkZh -match '(?m)^appearance\s*=\s*dark\s*$') -and ($iniDarkZh -match '(?m)^resultNotify\s*=\s*0\s*$')
    Save-Window $window 'zh-general-dark.png'
    Select-Page $window '' '主页'
    $cardZhDark = Test-HomeCardCombo $window 'zh' 'dark'
    Report 'home_language_card_layout_zh_dark' $cardZhDark.Ok $cardZhDark.Detail
    Close-Settings $window; $window = $null
    $hostProc = Start-SmartZip
    $window = Wait-Settings 'SmartZip 设置'
    [void][SzI18nUiNative]::MoveWindow([IntPtr]$window.Current.NativeWindowHandle, 80, 40, 1000, 820, $true)
    Start-Sleep -Milliseconds 700
    $zhRestart = @(Collect-Texts $window) -join ' '
    $zhRestartOk = $zhRestart.Contains('当前版本') -and $zhRestart.Contains('快速访问') -and $zhRestart.Contains('智能解压') -and
        [bool](Find-ByName $window '语言：English' ([Windows.Automation.ControlType]::Button))
    Report 'chinese_switch_back_dark_preserve_and_restart' ([bool]($zhStayOk -and $darkPreserve -and $zhRestartOk)) (
        "stayGeneral=$zhStayOk savedZh=$savedZh darkPreserved=$darkPreserve restartZh=$zhRestartOk")
    Close-Settings $window; $window = $null

    # ================= 8) 无残留进程 =================
    Start-Sleep -Milliseconds 400
    $left = @(Get-Process SmartZip, SmartZip.Settings -ErrorAction SilentlyContinue | Where-Object {
        try { $_.Path -and $_.Path.StartsWith($OutDir, [StringComparison]::OrdinalIgnoreCase) } catch { $false }
    })
    Report 'no_gui_or_background_processes_left' ($left.Count -eq 0) ("left=$($left.Count)")
} catch {
    Report 'unexpected_error' $false $_.Exception.ToString()
} finally {
    if ($window) { try { Close-Settings $window } catch { } }
    Get-Process SmartZip, SmartZip.Settings -ErrorAction SilentlyContinue | Where-Object {
        try { $_.Path -and $_.Path.StartsWith($OutDir, [StringComparison]::OrdinalIgnoreCase) } catch { $false }
    } | ForEach-Object { try { $_.Kill() } catch { } }
    [IO.File]::WriteAllText((Join-Path $OutDir 'i18n-ui-test.log'), (($logLines -join "`r`n") + "`r`n"), (New-Object System.Text.UTF8Encoding($true)))
}
if ($script:failed -gt 0) { exit 1 }
exit 0
