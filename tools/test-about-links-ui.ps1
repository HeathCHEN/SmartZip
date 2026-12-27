# 定向界面验证（item 312）：设置 → 关于 页开源项目图标按钮（GitHub 项目 / Star 收藏）。
# 旧「GitHub 项目」文字链接改为圆角图标按钮，验证中英文、明暗主题下按钮名称/提示、尺寸、窗口内布局与无重叠，并截图。
# 只使用隔离工作区与合成配置，不读取真实用户数据。
param(
    [Parameter(Mandatory)][string]$Package,
    [string]$OutDir = ''
)
$ErrorActionPreference = 'Stop'
# 统一隔离 LOCALAPPDATA/TEMP，测试不得写入真实用户预览缓存目录。
. (Join-Path $PSScriptRoot 'isolate-test-env.ps1')
$null = Initialize-TestIsolation -Name 'test-about-links-ui'
# 测试夹具删除走永久删除，避免污染真实回收站（产品正常运行时无此变量）。
$env:SMARTZIP_TEST_PERMANENT_DELETE = '1'
$packagePath = (Resolve-Path -LiteralPath $Package).Path
if (!$OutDir) { $OutDir = Join-Path ([IO.Path]::GetTempPath()) ('sz-about-ui-' + [guid]::NewGuid().ToString('N')) }
$OutDir = [IO.Path]::GetFullPath($OutDir)
if (Test-Path -LiteralPath $OutDir) { Remove-Item -LiteralPath $OutDir -Recurse -Force }
New-Item -ItemType Directory -Path $OutDir -Force | Out-Null
$shots = Join-Path $OutDir 'shots'; New-Item -ItemType Directory -Path $shots -Force | Out-Null
$logLines = New-Object System.Collections.Generic.List[string]
$script:failed = 0
function Log([string]$message) { $logLines.Add($message); Write-Output $message }
function Report([string]$name, [bool]$ok, [string]$detail) {
    $tag = if ($ok) { 'PASS' } else { 'FAIL' }
    Log ("CASE|$name|" + $tag + "|" + $detail)
    if (!$ok) { $script:failed++ }
}
$ws = Join-Path $OutDir 'workspace'; New-Item -ItemType Directory -Path $ws -Force | Out-Null
foreach ($n in @('SmartZip.exe', 'SmartZip.Settings.exe', 'ico.ico', 'SmartZip-Agent.md')) {
    $src = Join-Path $packagePath $n
    if (Test-Path -LiteralPath $src) { Copy-Item -LiteralPath $src (Join-Path $ws $n) -Force }
}
Copy-Item -LiteralPath (Join-Path $packagePath '7-zip') (Join-Path $ws '7-zip') -Recurse -Force
$env:LOCALAPPDATA = Join-Path $OutDir 'localappdata'; New-Item -ItemType Directory -Path $env:LOCALAPPDATA -Force | Out-Null
. (Join-Path $PSScriptRoot 'watch-test-session.ps1'); Start-SmartZipWatchTestSession
$env:SMARTZIP_THEME_TICK_MS = '300'
$clockFile = Join-Path $OutDir 'appearance-clock.txt'
Set-Content -LiteralPath $clockFile -Value '2026-12-11T12:00:00' -Encoding Ascii
$env:SMARTZIP_CLOCK_FILE = $clockFile
$iniPath = Join-Path $ws 'SmartZip.ini'
$wsAbs = (Resolve-Path -LiteralPath $ws).Path
function Write-Ini([string]$language, [string]$appearance) {
    $ini = @('[set]', ('zipDir=' + (Join-Path $wsAbs '7-zip')), 'autoUpdate=0', 'resultNotify=0',
        'openFolderAfter=0', 'watchEnabled=0', ('appearance=' + $appearance), ('language=' + $language)) -join "`r`n"
    [IO.File]::WriteAllText($iniPath, $ini + "`r`n", (New-Object System.Text.UTF8Encoding($false)))
}
Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes, WindowsBase, System.Drawing, System.Windows.Forms
Add-Type @'
using System;
using System.Runtime.InteropServices;
public static class SzAboutUiNative {
    [DllImport("user32.dll")] public static extern bool PrintWindow(IntPtr window, IntPtr context, uint flags);
    [DllImport("user32.dll")] public static extern bool MoveWindow(IntPtr window, int x, int y, int width, int height, bool repaint);
}
'@
$types = [Windows.Automation.TreeScope]; $uia = [Windows.Automation.AutomationElement]
$invoke = [Windows.Automation.InvokePattern]::Pattern; $windowPattern = [Windows.Automation.WindowPattern]::Pattern
$expandPattern = [Windows.Automation.ExpandCollapsePattern]::Pattern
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
function Select-Page($window, [string]$page) {
    $button = Wait-Ui { $e = Find-ByName $window $page ([Windows.Automation.ControlType]::Button); if ($e -and $e.Current.IsEnabled) { $e } } "page button $page not found"
    $button.GetCurrentPattern($invoke).Invoke()
    Start-Sleep -Milliseconds 500
}
function Save-Window($window, [string]$name) {
    $rect = $window.Current.BoundingRectangle
    $bitmap = [Drawing.Bitmap]::new([Math]::Max(1, [int]$rect.Width), [Math]::Max(1, [int]$rect.Height))
    $graphics = [Drawing.Graphics]::FromImage($bitmap)
    try {
        $ctx = $graphics.GetHdc()
        try { if (![SzAboutUiNative]::PrintWindow([IntPtr]$window.Current.NativeWindowHandle, $ctx, 2)) { throw "capture failed $name" } } finally { $graphics.ReleaseHdc($ctx) }
        $bitmap.Save((Join-Path $shots $name), [Drawing.Imaging.ImageFormat]::Png)
    } finally { $graphics.Dispose(); $bitmap.Dispose() }
}
function Get-Rect($el) {
    try {
        $r = $el.Current.BoundingRectangle
        if ($r.Width -gt 0 -and $r.Height -gt 0) { return $r }
    } catch { }
    return $null
}
function Close-App($window, $proc) {
    if ($window) { try { $window.GetCurrentPattern($windowPattern).Close() } catch { } }
    $until = (Get-Date).AddSeconds(5)
    while ((Get-Date) -lt $until) {
        $left = @(Get-Process SmartZip, SmartZip.Settings -ErrorAction SilentlyContinue | Where-Object { try { $_.Path -and $_.Path.StartsWith($wsAbs, [StringComparison]::OrdinalIgnoreCase) } catch { $false } })
        if (!$left.Count) { break }
        Start-Sleep -Milliseconds 150
    }
    Get-Process SmartZip, SmartZip.Settings -ErrorAction SilentlyContinue | Where-Object { try { $_.Path -and $_.Path.StartsWith($wsAbs, [StringComparison]::OrdinalIgnoreCase) } catch { $false } } | ForEach-Object { try { $_.Kill() } catch { } }
    if ($proc -and -not $proc.HasExited) { try { $proc.Kill() } catch { } }
    Start-Sleep -Milliseconds 300
}
function Test-About([string]$caseName, [string]$language, [string]$appearance, [string]$title, [string]$pageName, [array]$expected, [string]$oldLinkText, [string]$screenshot) {
    $window = $null; $proc = $null
    try {
        Write-Ini $language $appearance
        $proc = Start-Process -FilePath (Join-Path $ws 'SmartZip.exe') -WorkingDirectory $ws -PassThru -WindowStyle Hidden
        $window = Wait-Ui {
            $candidate = Read-Window $title
            if ($candidate) {
                $b = Find-ByName $candidate $pageName ([Windows.Automation.ControlType]::Button)
                if ($b -and $b.Current.IsEnabled) { $candidate }
            }
        } "settings window not ready: $title" 20
        [void][SzAboutUiNative]::MoveWindow([IntPtr]$window.Current.NativeWindowHandle, 80, 40, 1000, 820, $true)
        Start-Sleep -Milliseconds 700
        Select-Page $window $pageName
        $windowRect = $window.Current.BoundingRectangle
        $rects = @()
        $names = @()
        foreach ($item in $expected) {
            $name = $item[0]; $tip = $item[1]
            $button = Wait-Ui {
                $b = Find-ByName $window $name ([Windows.Automation.ControlType]::Button)
                if ($b) {
                    $r = Get-Rect $b
                    if ($r -and $r.Width -gt 30) { $b }
                }
            } "about icon button not found: $name"
            if ($button.Current.HelpText -ne $tip) { throw "about icon button help text mismatch: $name / [$($button.Current.HelpText)] expected [$tip]" }
            $r = Get-Rect $button
            if ($r.Width -lt 60 -or $r.Width -gt 260 -or $r.Height -lt 32 -or $r.Height -gt 44) { throw "about icon button size invalid: $name $($r.Width)x$($r.Height)" }
            if (!(Find-ByName $button $name ([Windows.Automation.ControlType]::Text))) { throw "about icon button missing visible label: $name" }
            if ($r.Left -lt $windowRect.Left -or $r.Right -gt $windowRect.Right -or $r.Top -lt $windowRect.Top -or $r.Bottom -gt $windowRect.Bottom) { throw "about icon button outside window: $name" }
            $rects += [pscustomobject]@{ Name = $name; Rect = $r }
            $names += $name
        }
        for ($i = 0; $i -lt $rects.Count; $i++) {
            for ($j = $i + 1; $j -lt $rects.Count; $j++) {
                $a = $rects[$i].Rect; $b = $rects[$j].Rect
                $overlap = -not ($a.Right -le $b.Left + 0.5 -or $b.Right -le $a.Left + 0.5 -or $a.Bottom -le $b.Top + 0.5 -or $b.Bottom -le $a.Top + 0.5)
                if ($overlap) { throw "about icon buttons overlap: $($rects[$i].Name) / $($rects[$j].Name)" }
            }
        }
        if (Find-ByName $window $oldLinkText ([Windows.Automation.ControlType]::Hyperlink)) { throw "legacy text hyperlink still present: $oldLinkText" }
        Save-Window $window $screenshot
        Report $caseName $true ("buttons=" + ($names -join ',') + " height=36 labels=True overlap=False hyperlink=False screenshot=$screenshot")
    } catch {
        Report $caseName $false $_.Exception.Message
    } finally {
        Close-App $window $proc
    }
}
try {
    Test-About 'about_icon_buttons_zh_light' 'zh-CN' 'light' 'SmartZip 设置' '关于' @(
        @('GitHub 项目', '打开 GitHub 项目主页'),
        @('Star 收藏', '在 GitHub 上 Star 收藏 SmartZip')
    ) 'GitHub 项目' 'about-links-zh-light.png'
    Test-About 'about_icon_buttons_en_light' 'en' 'light' 'SmartZip Settings' 'About' @(
        @('GitHub project', 'Open the GitHub project home page'),
        @('Star', 'Star SmartZip on GitHub')
    ) 'GitHub project' 'about-links-en-light.png'
    Test-About 'about_icon_buttons_en_dark' 'en' 'dark' 'SmartZip Settings' 'About' @(
        @('GitHub project', 'Open the GitHub project home page'),
        @('Star', 'Star SmartZip on GitHub')
    ) 'GitHub project' 'about-links-en-dark.png'
} finally {
    Get-Process SmartZip, SmartZip.Settings -ErrorAction SilentlyContinue | Where-Object { try { $_.Path -and $_.Path.StartsWith($wsAbs, [StringComparison]::OrdinalIgnoreCase) } catch { $false } } | ForEach-Object { try { $_.Kill() } catch { } }
}
Log ("SUMMARY failed=$($script:failed)")
if ($script:failed -gt 0) { exit 1 }
exit 0
