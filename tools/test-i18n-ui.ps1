# 定向界面验证（item 306 + item 311）：设置界面中英双语切换、持久化、重启保持、明暗主题、
# 所有页面英文无残留中文（命令示例/用户名等必要处除外）、任务列表/下载监视/命令行参考、
# 主页无语言浮卡、常规页语言下拉框样式/选项/展开选择、切换即时生效且不丢当前页面/设置/主题，
# 以及代码页工具窗口英文。
param(
    [Parameter(Mandatory)][string]$Package,
    [string]$OutDir = ''
)
$ErrorActionPreference = 'Stop'
# 统一隔离 LOCALAPPDATA/TEMP，测试不得写入真实用户预览缓存目录。
. (Join-Path $PSScriptRoot 'isolate-test-env.ps1')
$null = Initialize-TestIsolation -Name 'test-i18n-ui'
# 测试夹具删除走永久删除，避免污染真实回收站（产品正常运行时无此变量）。
$env:SMARTZIP_TEST_PERMANENT_DELETE = '1'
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
. (Join-Path $PSScriptRoot 'watch-test-session.ps1'); Start-SmartZipWatchTestSession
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
    [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr window);
    [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] public static extern bool SetCursorPos(int x, int y);
    [DllImport("user32.dll")] public static extern void mouse_event(uint flags, uint dx, uint dy, uint data, UIntPtr extraInfo);
}
'@
$types = [Windows.Automation.TreeScope]; $uia = [Windows.Automation.AutomationElement]
$invoke = [Windows.Automation.InvokePattern]::Pattern; $valuePattern = [Windows.Automation.ValuePattern]::Pattern
$expandPattern = [Windows.Automation.ExpandCollapsePattern]::Pattern; $windowPattern = [Windows.Automation.WindowPattern]::Pattern
$togglePattern = [Windows.Automation.TogglePattern]::Pattern; $selectItemPattern = [Windows.Automation.SelectionItemPattern]::Pattern
$textPattern = [Windows.Automation.TextPattern]::Pattern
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
            $b = Find-ByName $candidate '主页' ([Windows.Automation.ControlType]::Button)
            if (!$b) { $b = Find-ByName $candidate 'Home' ([Windows.Automation.ControlType]::Button) }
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
    # 语言下拉选项保留语言本名；菜单示例名等用户/配置值允许保留。
    if ($t -match '^简体中文$') { return $true }
    # 下载监视的临时文件名后缀固定为「.解压中」，英文版更新说明/日志引用它属于真实文件名而非未翻译界面。
    if ($t -match '\.解压中') { return $true }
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
function Save-ScreenRegion($rect, [string]$name) {
    $left = [int][Math]::Max(0, $rect.Left - 560)
    $top = [int][Math]::Max(0, $rect.Top - 70)
    $bounds = [Windows.Forms.Screen]::PrimaryScreen.Bounds
    $width = [int][Math]::Min($bounds.Width - $left, $rect.Width + 620)
    $height = [int][Math]::Min($bounds.Height - $top, 320)
    $bitmap = [Drawing.Bitmap]::new([Math]::Max(1, $width), [Math]::Max(1, $height))
    $graphics = [Drawing.Graphics]::FromImage($bitmap)
    try {
        $graphics.CopyFromScreen($left, $top, 0, 0, $bitmap.Size)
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
function Find-PinButton($window, [string]$lang) {
    $names = if ($lang -eq 'zh') { @('窗口置顶') } else { @('Keep window on top') }
    foreach ($n in $names) {
        $b = Find-ByName $window $n ([Windows.Automation.ControlType]::Button)
        if ($b) { return $b }
    }
    return $null
}
function Test-HomeNoLanguageCard($window, [string]$lang, [string]$theme) {
    $bad = @()
    foreach ($name in @('语言切换', 'Language switch', '界面语言', 'Interface language',
            '语言：简体中文', 'Language: 简体中文', '语言：English', 'Language: English')) {
        if (Find-ByName $window $name) { $bad += $name }
    }
    foreach ($name in @('简体中文', 'English')) {
        if (Find-ByName $window $name ([Windows.Automation.ControlType]::Button)) { $bad += "button:$name" }
    }
    foreach ($t in @(Collect-Texts $window)) {
        $trim = $t.Trim()
        if ($trim -eq '语言' -or $trim -eq 'Language') { $bad += "text:$trim" }
    }
    $pin = Find-PinButton $window $lang
    $ok = ($bad.Count -eq 0) -and [bool]$pin
    return [pscustomobject]@{ Ok = $ok; Detail = ("$lang-$theme homeLanguageCard=$($bad.Count -ne 0) bad=[" + ($bad -join ',') + "] pinVisible=$([bool]$pin)") }
}
function Get-LanguageCombo($window) {
    foreach ($name in @('界面语言', 'Interface language')) {
        $combo = Find-ByName $window $name ([Windows.Automation.ControlType]::ComboBox)
        if ($combo) { return $combo }
    }
    return $null
}
function Get-ComboSelection($combo) {
    try {
        $selection = $combo.GetCurrentPattern([Windows.Automation.SelectionPattern]::Pattern).Current.GetSelection()
        if ($selection -and $selection.Count -gt 0) { return $selection[0].Current.Name }
    } catch { }
    return ''
}
function Get-DropdownItems($window, [string[]]$expected) {
    $pidValue = $window.Current.ProcessId
    $found = @()
    foreach ($name in $expected) {
        $condition = [Windows.Automation.AndCondition]::new(
            [Windows.Automation.PropertyCondition]::new($uia::NameProperty, $name),
            [Windows.Automation.PropertyCondition]::new($uia::ControlTypeProperty, [Windows.Automation.ControlType]::ListItem),
            [Windows.Automation.PropertyCondition]::new($uia::ProcessIdProperty, $pidValue))
        try { if ($uia::RootElement.FindFirst($types::Descendants, $condition)) { $found += $name } } catch { }
    }
    return $found
}
function Test-LanguageDropdown($window, [string]$lang, [string]$expected, [double]$referenceHeight = 0, [string]$openShot = '') {
    $combo = Get-LanguageCombo $window
    $rect = Get-Rect $combo
    if (!$combo -or !$rect) { return [pscustomobject]@{ Ok = $false; Detail = "$lang language ComboBox missing" } }
    $selection = Get-ComboSelection $combo
    $items = @()
    try {
        $ec = $combo.GetCurrentPattern($expandPattern)
        if ($ec.Current.ExpandCollapseState -eq [Windows.Automation.ExpandCollapseState]::Collapsed) {
            $ec.Expand()
            Start-Sleep -Milliseconds 250
        }
        $items = @(Get-DropdownItems $window @('简体中文', 'English'))
        if ($openShot) { Save-ScreenRegion $rect $openShot }
        if ($ec.Current.ExpandCollapseState -ne [Windows.Automation.ExpandCollapseState]::Collapsed) {
            $ec.Collapse()
            Start-Sleep -Milliseconds 150
        }
    } catch { }
    $itemsOk = ($items -contains '简体中文') -and ($items -contains 'English')
    $heightOk = ($referenceHeight -le 0) -or ([Math]::Abs($rect.Height - $referenceHeight) -le 1.0)
    $ok = ($combo.Current.ControlType -eq [Windows.Automation.ControlType]::ComboBox) -and
        ($selection -eq $expected) -and $itemsOk -and ($rect.Width -ge 179.0) -and ($rect.Height -ge 31.0) -and $heightOk
    $detail = ("$lang combo=ComboBox selection=$selection expected=$expected width=$([Math]::Round($rect.Width,1)) height=$([Math]::Round($rect.Height,1)) " +
        "refHeight=$([Math]::Round($referenceHeight,1)) items=[$($items -join ',')]")
    return [pscustomobject]@{ Ok = $ok; Detail = $detail }
}
function Test-LanguageRightAligned($window, [string]$lang) {
    $combo = Get-LanguageCombo $window
    $cr = Get-Rect $combo
    $toggleName = if ($lang -eq 'zh') { '解压到同名文件夹' } else { 'Extract to folder with same name' }
    $toggle = Find-ByName $window $toggleName ([Windows.Automation.ControlType]::CheckBox)
    $tr = Get-Rect $toggle
    $wr = Get-Rect $window
    if (!$cr -or !$tr -or !$wr) {
        return [pscustomobject]@{ Ok = $false; Detail = "$lang missing rects combo=$([bool]$cr) toggle=$([bool]$tr) window=$([bool]$wr)" }
    }
    $rightDelta = [Math]::Abs($cr.Right - $tr.Right)
    $rightOffset = $wr.Right - $cr.Right
    $onLeft = ($cr.Left - $wr.Left) -lt ($wr.Width / 2)
    $ok = ($rightDelta -le 2.0) -and ($rightOffset -ge 0) -and ($rightOffset -lt 120) -and (-not $onLeft)
    $detail = ("$lang comboRight=$([Math]::Round($cr.Right,1)) toggleRight=$([Math]::Round($tr.Right,1)) rightDelta=$([Math]::Round($rightDelta,1)) " +
        "comboLeft=$([Math]::Round($cr.Left,1)) windowRight=$([Math]::Round($wr.Right,1)) rightOffset=$([Math]::Round($rightOffset,1)) onLeft=$onLeft")
    return [pscustomobject]@{ Ok = $ok; Detail = $detail }
}
function Select-Language($window, [string]$value, [string]$expectedTitle) {
    $currentWindow = $window
    for ($attempt = 0; $attempt -lt 5; $attempt++) {
        $combo = Wait-Ui { $c = Get-LanguageCombo $currentWindow; if ($c -and $c.Current.IsEnabled) { $c } } 'language dropdown not found' 5
        $handle = [IntPtr]$currentWindow.Current.NativeWindowHandle
        [void][SzI18nUiNative]::SetForegroundWindow($handle)
        Start-Sleep -Milliseconds 150
        $ec = $combo.GetCurrentPattern($expandPattern)
        if ($ec.Current.ExpandCollapseState -eq [Windows.Automation.ExpandCollapseState]::Collapsed) {
            $ec.Expand()
            Start-Sleep -Milliseconds 300
        }
        $pidValue = $currentWindow.Current.ProcessId
        $itemCondition = [Windows.Automation.AndCondition]::new(
            [Windows.Automation.PropertyCondition]::new($uia::NameProperty, $value),
            [Windows.Automation.PropertyCondition]::new($uia::ControlTypeProperty, [Windows.Automation.ControlType]::ListItem),
            [Windows.Automation.PropertyCondition]::new($uia::ProcessIdProperty, $pidValue))
        $item = Wait-Ui { $uia::RootElement.FindFirst($types::Descendants, $itemCondition) } "language option $value not found" 3
        $ir = Get-Rect $item
        if ($ir) {
            [void][SzI18nUiNative]::SetCursorPos([int]($ir.Left + $ir.Width / 2), [int]($ir.Top + $ir.Height / 2))
            Start-Sleep -Milliseconds 100
            [SzI18nUiNative]::mouse_event(0x0002, 0, 0, 0, [UIntPtr]::Zero)
            Start-Sleep -Milliseconds 60
            [SzI18nUiNative]::mouse_event(0x0004, 0, 0, 0, [UIntPtr]::Zero)
        }
        Start-Sleep -Milliseconds 500
        try { if ($ec.Current.ExpandCollapseState -ne [Windows.Automation.ExpandCollapseState]::Collapsed) { $ec.Collapse() } } catch { }
        $deadline = (Get-Date).AddSeconds(4)
        do {
            $switched = Read-Window $expectedTitle
            if ($switched) { Start-Sleep -Milliseconds 600; return $switched }
            Start-Sleep -Milliseconds 120
        } while ((Get-Date) -lt $deadline)
        $next = Read-Window 'SmartZip Settings'; if (!$next) { $next = Read-Window 'SmartZip 设置' }
        if ($next) { $currentWindow = $next }
    }
    throw "language dropdown did not switch to $value"
}
function Check-Pages-English($window, [string]$theme, [string[]]$pages, [string[]]$screenshotPages) {
    $failedPages = @(); $totalLeft = 0
    foreach ($spec in $pages) {
        $parts = $spec -split '\|',2; $group = $parts[0]; $page = $parts[1]
        Select-Page $window $group $page
        if ($page -eq 'Tasks' -or $page -eq 'File watch') { [void](Select-FirstGridRow $window) }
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
    $zhTexts = @(Collect-Texts $window)
    $zhHasHome = @($zhTexts | Where-Object { $_.Contains('主页') -or $_.Contains('智能解压') }).Count -gt 0
    Save-Window $window 'zh-home-light.png'
    Report 'default_chinese_old_ini_migration_and_home_text' ([bool]($migrateOk -and $zhHasHome)) (
        "migration=$migrateOk homeZh=$zhHasHome language=" + ([regex]::Match($iniText,'(?m)^language\s*=\s*(.+)$').Groups[1].Value.Trim()))
    $homeZhLight = Test-HomeNoLanguageCard $window 'zh' 'light'
    Report 'home_no_language_floating_card_zh_light' $homeZhLight.Ok $homeZhLight.Detail

    # 复制结果已并入「常规」页「后置处理」，不再有独立页面/标签
    $groupExtraction = Find-ByName $window '解压设置' ([Windows.Automation.ControlType]::Expander)
    try { $groupExtraction.GetCurrentPattern($expandPattern).Expand(); Start-Sleep -Milliseconds 200 } catch { }
    $copyInExtraction = Find-ByName $window '复制结果' ([Windows.Automation.ControlType]::Button)
    Select-Page $window '解压设置' '常规'
    $copyMaster = Wait-Ui { Find-ByName $window '自动复制解压结果' ([Windows.Automation.ControlType]::CheckBox) } '找不到自动复制解压结果总开关'
    $copyWasOn = $copyMaster.GetCurrentPattern($togglePattern).Current.ToggleState -eq [Windows.Automation.ToggleState]::On
    if (!$copyWasOn) {
        $copyMaster.GetCurrentPattern($togglePattern).Toggle()
        [void](Wait-IniValue 'copyTo' '1' 4)
    }
    $copyHeader = Wait-Ui { Find-ByName $window '自动复制设置' ([Windows.Automation.ControlType]::Button) } '找不到自动复制展开区域'
    if ($copyHeader.GetCurrentPattern($togglePattern).Current.ToggleState -ne [Windows.Automation.ToggleState]::On) {
        $copyHeader.GetCurrentPattern($togglePattern).Toggle()
        Start-Sleep -Milliseconds 450
    }
    $delAfterCopyCheck = Wait-Ui { Find-ByName $window '复制成功后删除原解压结果' ([Windows.Automation.ControlType]::CheckBox) } '找不到复制后删除原解压结果开关'
    $copyPageTexts = @(Collect-Texts $window) -join ' '
    $copyDescOk = $copyPageTexts.Contains('复制成功后，删除本次在解压位置生成的产物，仅保留目标位置的副本') -or
        ([bool](Find-ByName $window '复制成功后，删除本次在解压位置生成的产物，仅保留目标位置的副本'))
    $copyDefaultOff = $delAfterCopyCheck.GetCurrentPattern($togglePattern).Current.ToggleState -eq [Windows.Automation.ToggleState]::Off
    $copyToggleOk = $false
    try {
        $delAfterCopyCheck.GetCurrentPattern($togglePattern).Toggle()
        $copyToggleOk = $copyDefaultOff -and (Wait-IniValue 'delAfterCopy' '1' 4)
        $delAfterCopyCheck.GetCurrentPattern($togglePattern).Toggle()
        $copyToggleOk = $copyToggleOk -and (Wait-IniValue 'delAfterCopy' '0' 4)
    } catch { }
    if (!$copyWasOn) {
        $copyMaster = Wait-Ui { Find-ByName $window '自动复制解压结果' ([Windows.Automation.ControlType]::CheckBox) } '找不到自动复制解压结果总开关'
        if ($copyMaster.GetCurrentPattern($togglePattern).Current.ToggleState -eq [Windows.Automation.ToggleState]::On) {
            $copyMaster.GetCurrentPattern($togglePattern).Toggle()
            [void](Wait-IniValue 'copyTo' '0' 4)
        }
    }
    Save-Window $window 'zh-copy-results-light.png'
    Report 'copy_results_in_general_zh' ([bool]((!$copyInExtraction) -and $copyDescOk -and $copyToggleOk)) (
        "removedPageButton=$(![bool]$copyInExtraction) descOk=$copyDescOk defaultOff=$copyDefaultOff toggleSaved=$copyToggleOk")
    $chainInCopyResults = Find-ByName $window '显示嵌套解压链路与进度' ([Windows.Automation.ControlType]::CheckBox)

    # 下载监视页：新增「显示嵌套解压链路与进度」开关（默认关闭、旧 ini 自动补 0、切换写入 ini），不在复制结果页
    Select-Page $window '文件处理' '监听文件'
    $watchMaster = Wait-Ui { Find-ByName $window '启用下载目录监视' ([Windows.Automation.ControlType]::CheckBox) } '找不到启用下载目录监视总开关'
    $watchWasOn = $watchMaster.GetCurrentPattern($togglePattern).Current.ToggleState -eq [Windows.Automation.ToggleState]::On
    if (!$watchWasOn) {
        $watchMaster.GetCurrentPattern($togglePattern).Toggle()
        [void](Wait-IniValue 'watchEnabled' '1' 4)
    }
    $chainCheck = Wait-Ui { Find-ByName $window '显示嵌套解压链路与进度' ([Windows.Automation.ControlType]::CheckBox) } '找不到下载监视链路显示开关'
    $chainPageTexts = @(Collect-Texts $window) -join ' '
    $chainDescOk = $chainPageTexts.Contains('开启后，下载监视自动解压嵌套压缩包时，在监视状态行、托盘提示、监视记录详情和完成通知摘要中显示当前解压层及关联链路') -and
        $chainPageTexts.Contains('关闭后不显示附加链路与进度信息，原有通知与行为不变。')
    $chainDefaultOff = $chainCheck.GetCurrentPattern($togglePattern).Current.ToggleState -eq [Windows.Automation.ToggleState]::Off
    $chainIniDefault = [IO.File]::ReadAllText($iniPath, [Text.Encoding]::UTF8) -match '(?m)^watchShowChain\s*=\s*0\s*$'
    $chainToggleOk = $false
    try {
        $chainCheck.GetCurrentPattern($togglePattern).Toggle()
        $chainToggleOk = Wait-IniValue 'watchShowChain' '1' 4
        $chainCheck.GetCurrentPattern($togglePattern).Toggle()
        $chainToggleOk = $chainToggleOk -and (Wait-IniValue 'watchShowChain' '0' 4)
    } catch { }
    if (!$watchWasOn) {
        $watchMaster = Wait-Ui { Find-ByName $window '启用下载目录监视' ([Windows.Automation.ControlType]::CheckBox) } '找不到启用下载目录监视总开关'
        if ($watchMaster.GetCurrentPattern($togglePattern).Current.ToggleState -eq [Windows.Automation.ToggleState]::On) {
            $watchMaster.GetCurrentPattern($togglePattern).Toggle()
            [void](Wait-IniValue 'watchEnabled' '0' 4)
        }
    }
    Save-Window $window 'zh-download-watch-chain-light.png'
    Report 'watch_show_chain_switch_on_download_watch_zh' ([bool](-not $chainInCopyResults -and $chainDescOk -and $chainDefaultOff -and $chainIniDefault -and $chainToggleOk)) (
        "notInCopyResults=$(-not [bool]$chainInCopyResults) descOk=$chainDescOk defaultOff=$chainDefaultOff iniDefault=$chainIniDefault toggleSaved=$chainToggleOk")

    # ================= 2) 常规页下拉切换英文：即时刷新、保持当前页面/设置/主题 =================
    Select-Page $window '解压设置' '常规'
    $generalZh = @(Collect-Texts $window) -join ' '
    $zhGeneralOk = $generalZh.Contains('前置处理') -and $generalZh.Contains('解压过程') -and $generalZh.Contains('后置处理') -and $generalZh.Contains('界面语言')
    # 参考同设置页现有压缩格式下拉框（zip/7z/tar 同一个隐式 ComboBox 样式）的高度。
    Select-Page $window '压缩' '压缩设置'
    $formatCombo = Find-ByName $window '压缩格式' ([Windows.Automation.ControlType]::ComboBox)
    $formatRect = Get-Rect $formatCombo
    $formatHeight = if ($formatRect) { $formatRect.Height } else { 0 }
    Save-Window $window 'zh-compress-combo-reference.png'
    Select-Page $window '解压设置' '常规'
    $dropdownZh = Test-LanguageDropdown $window 'zh' '简体中文' $formatHeight 'zh-general-dropdown-open.png'
    $rightZh = Test-LanguageRightAligned $window 'zh'
    Save-Window $window 'zh-general-light.png'
    Report 'general_language_dropdown_style_and_options_zh' ([bool]($dropdownZh.Ok -and $zhGeneralOk)) (
        $dropdownZh.Detail + " zhGeneral=$zhGeneralOk compressComboHeight=$([Math]::Round($formatHeight,1))")
    Report 'general_language_dropdown_right_aligned_zh' $rightZh.Ok $rightZh.Detail
    $window = Select-Language $window 'English' 'SmartZip Settings'
    Start-Sleep -Milliseconds 600
    $generalEn = @(Collect-Texts $window) -join ' '
    $enStayOk = $generalEn.Contains('Pre-processing') -and $generalEn.Contains('Extraction process') -and $generalEn.Contains('Post-processing') -and $generalEn.Contains('Interface language') -and
        [bool](Find-ByName $window 'Pre-processing' ([Windows.Automation.ControlType]::Text))
    $leftGeneral = @(Chinese-Leftover $window)
    $dropdownEn = Test-LanguageDropdown $window 'en' 'English' $formatHeight 'en-general-dropdown-open.png'
    $rightEn = Test-LanguageRightAligned $window 'en'
    Save-Window $window 'en-general-light.png'
    Report 'general_language_dropdown_style_and_options_en' ([bool]($dropdownEn.Ok -and $enStayOk)) (
        $dropdownEn.Detail + " enStay=$enStayOk leftCJK=$($leftGeneral.Count) [" + ($leftGeneral -join ' || ') + "]")
    Report 'general_language_dropdown_right_aligned_en' $rightEn.Ok $rightEn.Detail
    # 切回中文再切英文，验证同页保持与不丢状态
    $window = Select-Language $window '简体中文' 'SmartZip 设置'
    Start-Sleep -Milliseconds 400
    $generalZh2 = @(Collect-Texts $window) -join ' '
    $stayZhOk = $generalZh2.Contains('前置处理') -and $generalZh2.Contains('解压过程') -and $generalZh2.Contains('后置处理') -and $generalZh2.Contains('界面语言') -and
        ((Get-ComboSelection (Get-LanguageCombo $window)) -eq '简体中文')
    $window = Select-Language $window 'English' 'SmartZip Settings'
    Start-Sleep -Milliseconds 600
    Report 'language_dropdown_switch_instant_same_page_general' ([bool]($zhGeneralOk -and $enStayOk -and $stayZhOk -and $leftGeneral.Count -eq 0)) (
        "zhGeneral=$zhGeneralOk enStay=$enStayOk backStay=$stayZhOk leftCJK=$($leftGeneral.Count) [" + ($leftGeneral -join ' || ') + "]")

    # 英文模式下自动复制位于「Extraction settings → General」的后置处理，不再有独立 Copy results 页面
    $groupExtractionEn = Find-ByName $window 'Extraction settings' ([Windows.Automation.ControlType]::Expander)
    try { $groupExtractionEn.GetCurrentPattern($expandPattern).Expand(); Start-Sleep -Milliseconds 150 } catch { }
    $copyInExtractionEn = Find-ByName $window 'Copy results' ([Windows.Automation.ControlType]::Button)
    Select-Page $window 'Extraction settings' 'General'
    $enCopyMaster = Wait-Ui { Find-ByName $window 'Auto-copy extraction results' ([Windows.Automation.ControlType]::CheckBox) } '找不到英文自动复制总开关'
    if ($enCopyMaster.GetCurrentPattern($togglePattern).Current.ToggleState -ne [Windows.Automation.ToggleState]::On) {
        $enCopyMaster.GetCurrentPattern($togglePattern).Toggle()
        [void](Wait-IniValue 'copyTo' '1' 4)
    }
    $enCopyHeader = Wait-Ui { Find-ByName $window 'Auto-copy settings' ([Windows.Automation.ControlType]::Button) } '找不到英文自动复制展开区域'
    if ($enCopyHeader.GetCurrentPattern($togglePattern).Current.ToggleState -ne [Windows.Automation.ToggleState]::On) {
        $enCopyHeader.GetCurrentPattern($togglePattern).Toggle()
        Start-Sleep -Milliseconds 450
    }
    $enCopyCheck = Wait-Ui { Find-ByName $window 'Delete original extraction result after copy succeeds' ([Windows.Automation.ControlType]::CheckBox) } '找不到英文复制后删除原解压结果开关'
    $enCopyTexts = @(Collect-Texts $window) -join ' '
    $enCopyDescOk = $enCopyTexts.Contains('After a successful copy, deletes this run''s outputs from the extraction location and keeps only the copies in the destination. Whether the source archive is deleted is controlled by the corresponding option on the General page. Outputs are preserved if copying fails, is cancelled, or is skipped.')
    Save-Window $window 'en-copy-results-light.png'
    $enCopyLeft = @(Chinese-Leftover $window)
    Report 'copy_results_in_general_en' ([bool]((!$copyInExtractionEn) -and $enCopyCheck -and $enCopyDescOk -and $enCopyLeft.Count -eq 0)) (
        "removedPageButton=$(![bool]$copyInExtractionEn) check=$([bool]$enCopyCheck) descOk=$enCopyDescOk leftCJK=$($enCopyLeft.Count) [" + ($enCopyLeft -join ' || ') + "]")

    # ================= 3) 所有页面英文、任务/下载监视/命令行参考/搜索/复制 =================
    Select-Page $window '' 'Home'
    $homeEnLight = Test-HomeNoLanguageCard $window 'en' 'light'
    Report 'home_no_language_floating_card_en_light' $homeEnLight.Ok $homeEnLight.Detail
    $pages = @('|Home','Extraction settings|General','Extraction settings|Preview and cache','Extraction settings|Password library','Extraction settings|Extraction tools','File processing|Exclude and rename','File processing|File watch','Compression|Archive settings','Task logs|Tasks','Explorer|Integration','Explorer|Customize','|What''s new','|About')
    $shotPages = @('Home', 'General', 'Tasks', 'File watch')
    $scan = Check-Pages-English $window 'light' $pages $shotPages
    Report 'english_all_pages_no_residual_chinese_light' ($scan.TotalLeft -eq 0) (
        "pages=$($pages.Count) leftovers=$($scan.TotalLeft) failed=[" + ($scan.FailedPages -join ' ; ') + "]")

    # 任务页：真实任务日志 + 时间轴/文字详情英文
    Select-Page $window 'Task logs' 'Tasks'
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
    Select-Page $window 'File processing' 'File watch'
    [void](Select-FirstGridRow $window)
    Start-Sleep -Milliseconds 800
    $watchTexts = @(Collect-Texts $window $true) -join "`n"
    $watchLeft = @(Chinese-Leftover $window $true)
    $watchOk = $watchTexts.Contains('Watch records') -and $watchTexts.Contains('File name') -or $watchTexts.Contains('Filename')
    $watchOk = $watchTexts.Contains('Extracted') -and $watchTexts.Contains('Skipped') -and $watchTexts.Contains('Encrypted archive') -and
        $watchTexts.Contains('Silent background') -and $watchTexts.Contains('Show extraction flow') -and
        $watchTexts.Contains('Time:') -and $watchTexts.Contains('Result:')
    $enChainCheck = Find-ByName $window 'Show nested extraction chain and progress' ([Windows.Automation.ControlType]::CheckBox)
    $enChainDescOk = $watchTexts.Contains('When on, while watch auto-extracts nested archives, shows the current layer and linked chain (e.g. a.rar → b.rar → c.rar) in the watch status line, tray tooltip, watch record details and completion notification summary') -and
        $watchTexts.Contains('When off, no extra chain/progress information is shown and existing notifications and behavior are unchanged.')
    Report 'english_download_watch_records_and_detail' ([bool]($watchLeft.Count -eq 0 -and $watchOk)) (
        "valuesOk=$watchOk leftCJK=$($watchLeft.Count) [" + ($watchLeft -join ' || ') + "]")
    Report 'english_download_watch_chain_switch' ([bool]($enChainCheck -and $enChainDescOk)) (
        "check=$([bool]$enChainCheck) descOk=$enChainDescOk")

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

    # 关于页展开命令行参考：复制按钮反馈与英文剪贴板内容
    Select-Page $window '' 'About'
    $cliToggleEn = Wait-Ui { Find-ByName $window 'Show command line reference' ([Windows.Automation.ControlType]::Button) } 'About page command reference toggle not found' 8
    $cliToggleEn.GetCurrentPattern($invoke).Invoke()
    $null = Wait-Ui { Find-ByName $window 'Detection and probing (headless)' ([Windows.Automation.ControlType]::Text) } 'command line reference did not expand' 10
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
    $restartLeft = @(Chinese-Leftover $window)
    $restartHomeCard = Test-HomeNoLanguageCard $window 'en' 'light'
    Select-Page $window 'Extraction settings' 'General'
    $restartDropdown = Test-LanguageDropdown $window 'en' 'English'
    $restartEnOk = $restartHome.Contains('Current version') -and $restartHome.Contains('Quick access') -and
        $restartHomeCard.Ok -and $restartDropdown.Ok -and ($restartLeft.Count -eq 0)
    Report 'english_restart_keeps_language' ([bool]$restartEnOk) (
        "title=$($window.Current.Name) homeEnglish=$($restartHome.Contains('Current version')) leftCJK=$($restartLeft.Count) " +
        $restartHomeCard.Detail + ' | ' + $restartDropdown.Detail)

    # ================= 5) 暗色主题英文 + 截图/亮度 =================
    Close-Settings $window; $window = $null
    $iniText = [IO.File]::ReadAllText($iniPath, [Text.Encoding]::UTF8)
    $iniText = [regex]::Replace($iniText, '(?m)^appearance\s*=.*$', 'appearance=dark')
    [IO.File]::WriteAllText($iniPath, $iniText + "`r`n", $utf8)
    $hostProc = Start-SmartZip
    $window = Wait-Settings 'SmartZip Settings'
    [void][SzI18nUiNative]::MoveWindow([IntPtr]$window.Current.NativeWindowHandle, 80, 40, 1000, 820, $true)
    Start-Sleep -Milliseconds 700
    $homeEnDark = Test-HomeNoLanguageCard $window 'en' 'dark'
    Report 'home_no_language_floating_card_en_dark' $homeEnDark.Ok $homeEnDark.Detail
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
    $window = Select-Language $window '简体中文' 'SmartZip 设置'
    Start-Sleep -Milliseconds 500
    $zhDarkTexts = @(Collect-Texts $window) -join ' '
    $zhStayOk = $zhDarkTexts.Contains('前置处理') -and $zhDarkTexts.Contains('解压过程') -and $zhDarkTexts.Contains('后置处理') -and $zhDarkTexts.Contains('界面语言') -and
        ((Get-ComboSelection (Get-LanguageCombo $window)) -eq '简体中文')
    $savedZh = Wait-IniValue 'language' 'zh-CN' 4
    $iniDarkZh = [IO.File]::ReadAllText($iniPath, [Text.Encoding]::UTF8)
    $darkPreserve = $savedZh -and ($iniDarkZh -match '(?m)^appearance\s*=\s*dark\s*$') -and ($iniDarkZh -match '(?m)^resultNotify\s*=\s*0\s*$')
    Save-Window $window 'zh-general-dark.png'
    Select-Page $window '' '主页'
    $homeZhDark = Test-HomeNoLanguageCard $window 'zh' 'dark'
    Report 'home_no_language_floating_card_zh_dark' $homeZhDark.Ok $homeZhDark.Detail
    Close-Settings $window; $window = $null
    $hostProc = Start-SmartZip
    $window = Wait-Settings 'SmartZip 设置'
    [void][SzI18nUiNative]::MoveWindow([IntPtr]$window.Current.NativeWindowHandle, 80, 40, 1000, 820, $true)
    Start-Sleep -Milliseconds 700
    $zhRestart = @(Collect-Texts $window) -join ' '
    $zhRestartCard = Test-HomeNoLanguageCard $window 'zh' 'dark'
    Select-Page $window '解压设置' '常规'
    $zhRestartDropdown = Test-LanguageDropdown $window 'zh' '简体中文'
    $zhRestartOk = $zhRestart.Contains('当前版本') -and $zhRestart.Contains('快速访问') -and $zhRestart.Contains('智能解压') -and
        $zhRestartCard.Ok -and $zhRestartDropdown.Ok
    Report 'chinese_switch_back_dark_preserve_and_restart' ([bool]($zhStayOk -and $darkPreserve -and $zhRestartOk)) (
        "stayGeneral=$zhStayOk savedZh=$savedZh darkPreserved=$darkPreserve restartZh=$zhRestartOk " + $zhRestartCard.Detail + ' | ' + $zhRestartDropdown.Detail)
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
