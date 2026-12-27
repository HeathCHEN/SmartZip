# SmartZip 外观开关图标定向测试（在测试机 tester 交互式会话中运行；隔离工作区 + 合成配置，不读真实配置/数据）：
# 验证设置窗口右上角外观开关：白天=太阳、自动=太阳+月亮组合、黑夜=月亮，
# 按钮不含文字子元素、有矢量图标标记、点击/无障碍切换写回 ini 与选中态正确、自动档时段与测试钩子不变，
# 并截取三档在明暗主题下的窗口与开关放大截图做像素检查。
# 用法示例（在 VM 的 tester 交互式会话里）：
#   powershell.exe -NoProfile -STA -ExecutionPolicy Bypass -File C:\SmartZipTest\test-theme-icons.ps1 `
#       -Package C:\SmartZipTest\payload79 -OutDir C:\SmartZipTest\out-theme-icons
param(
    [Parameter(Mandatory)][string]$Package,
    [Parameter(Mandatory)][string]$OutDir,
    [string]$Workspace = ''
)

$ErrorActionPreference = 'Stop'
# 统一隔离 LOCALAPPDATA/TEMP，测试不得写入真实用户预览缓存目录。
. (Join-Path $PSScriptRoot 'isolate-test-env.ps1')
$null = Initialize-TestIsolation -Name 'test-theme-icons'
# 测试夹具删除走永久删除，避免污染真实回收站（产品正常运行时无此变量）。
$env:SMARTZIP_TEST_PERMANENT_DELETE = '1'
$packagePath = (Resolve-Path -LiteralPath $Package).Path
if (!$Workspace) { $Workspace = Join-Path $OutDir 'workspace' }
$Workspace = [IO.Path]::GetFullPath($Workspace)
$OutDir = [IO.Path]::GetFullPath($OutDir)
New-Item -ItemType Directory -Path $OutDir -Force | Out-Null
$shotsDir = Join-Path $OutDir 'shots'
if (Test-Path -LiteralPath $shotsDir) { Remove-Item -LiteralPath $shotsDir -Recurse -Force }
New-Item -ItemType Directory -Path $shotsDir -Force | Out-Null
New-Item -ItemType Directory -Path $Workspace -Force | Out-Null

$hostExe = Join-Path $Workspace 'SmartZip.exe'
$settingsExe = Join-Path $Workspace 'SmartZip.Settings.exe'
$iniPath = Join-Path $Workspace 'SmartZip.ini'
$clockFile = Join-Path $Workspace 'appearance-clock.txt'
$logPath = Join-Path $OutDir 'run.log'
$resultPath = Join-Path $OutDir 'results.txt'
$nl = [string][char]13 + [string][char]10
$script:failed = 0
$script:checks = New-Object System.Collections.Generic.List[string]
$script:shots = $shotsDir
$script:settings = $null
$script:settingsPid = 0
$script:clockFile = $clockFile
$script:iniPath = $iniPath

function Log([string]$message) {
    $line = '[{0}] {1}' -f (Get-Date -Format 'HH:mm:ss.fff'), $message
    Write-Host $line
    Add-Content -LiteralPath $logPath -Value $line -Encoding UTF8
}

function Check([string]$name, [bool]$condition, [string]$detail = '') {
    $status = if ($condition) { 'PASS' } else { 'FAIL' }
    if (!$condition) { $script:failed++ }
    $line = "{0}|{1}|{2}" -f $name, $status, $detail
    $script:checks.Add($line)
    Write-Host $line
    Add-Content -LiteralPath $resultPath -Value $line -Encoding UTF8
}

Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes, WindowsBase, System.Drawing, System.Windows.Forms
Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
using System.Text;
public static class ThemeIconNative {
    public delegate bool EnumProc(IntPtr h, IntPtr l);
    [StructLayout(LayoutKind.Sequential)] public struct RECT { public int Left, Top, Right, Bottom; }
    [StructLayout(LayoutKind.Sequential)] public struct POINT { public int X, Y; }
    [DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
    [DllImport("user32.dll")] public static extern bool SetCursorPos(int x, int y);
    [DllImport("user32.dll")] public static extern bool GetCursorPos(out POINT point);
    [DllImport("user32.dll")] public static extern bool PrintWindow(IntPtr h, IntPtr hdc, uint flags);
    [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out RECT r);
    [DllImport("user32.dll")] public static extern bool SetWindowPos(IntPtr h, IntPtr after, int x, int y, int cx, int cy, uint flags);
    [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
    [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] public static extern bool EnumWindows(EnumProc cb, IntPtr l);
    [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern int GetWindowText(IntPtr h, StringBuilder s, int n);
    public static IntPtr FindWindow(uint pid, string title) {
        IntPtr found = IntPtr.Zero;
        EnumWindows((h, l) => {
            uint p; GetWindowThreadProcessId(h, out p);
            if (p != pid || !IsWindowVisible(h)) return true;
            var sb = new StringBuilder(512); GetWindowText(h, sb, 512);
            if (sb.ToString() == title) { found = h; return false; }
            return true;
        }, IntPtr.Zero);
        return found;
    }
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
}
'@
[void][ThemeIconNative]::SetProcessDPIAware()

$types = [Windows.Automation.TreeScope]
$uia = [Windows.Automation.AutomationElement]
$invoke = [Windows.Automation.InvokePattern]::Pattern
$toggle = [Windows.Automation.TogglePattern]::Pattern
$textType = [Windows.Automation.PropertyCondition]::new($uia::ControlTypeProperty, [Windows.Automation.ControlType]::Text)
$script:lastShot = $null

function Stop-TestProcesses {
    $procs = @(Get-Process SmartZip, SmartZip.Settings -ErrorAction SilentlyContinue | Where-Object {
        try { $_.Path -eq $hostExe -or $_.Path -eq $settingsExe } catch { $false }
    })
    foreach ($p in $procs) { try { $p.Kill() } catch { } }
    $until = (Get-Date).AddSeconds(6)
    while ((Get-Date) -lt $until) {
        $left = @(Get-Process SmartZip, SmartZip.Settings -ErrorAction SilentlyContinue | Where-Object {
            try { $_.Path -eq $hostExe -or $_.Path -eq $settingsExe } catch { $false }
        })
        if ($left.Count -eq 0) { break }
        Start-Sleep -Milliseconds 100
    }
}

function Find-Element($parent, [string]$name, [string]$class = '') {
    if (!$parent) { return }
    $match = [Windows.Automation.PropertyCondition]::new($uia::NameProperty, $name)
    if ($class) {
        $type = [Windows.Automation.PropertyCondition]::new($uia::ClassNameProperty, $class)
        $match = [Windows.Automation.AndCondition]::new($match, $type)
    }
    try { return $parent.FindFirst($types::Descendants, $match) } catch [Windows.Automation.ElementNotAvailableException] { }
}

function Wait-Ui([scriptblock]$probe, [string]$message, [int]$seconds = 12) {
    $until = (Get-Date).AddSeconds($seconds)
    do {
        try {
            $result = & $probe
            if ($result) { return $result }
        } catch [Windows.Automation.ElementNotAvailableException] { }
        Start-Sleep -Milliseconds 100
    } while ((Get-Date) -lt $until)
    throw $message
}

function Read-SettingsWindow {
    foreach ($process in @(Get-Process SmartZip.Settings -ErrorAction SilentlyContinue | Where-Object {
        try { $_.Path -eq $settingsExe } catch { $false }
    })) {
        $handle = [ThemeIconNative]::FindWindow([uint32]$process.Id, 'SmartZip 设置')
        if ($handle -ne [IntPtr]::Zero) {
            $window = [Windows.Automation.AutomationElement]::FromHandle($handle)
            $export = Find-Element $window '导出配置' 'Button'
            if ($export -and $export.Current.IsEnabled) { return @{ Element = $window; Handle = $handle; Process = $process } }
        }
    }
    return $null
}

function Wait-Settings([int]$seconds = 25) {
    return Wait-Ui { Read-SettingsWindow } '设置窗口未加载' $seconds
}

function Start-SmartZip {
    Stop-TestProcesses
    Start-Process -FilePath $hostExe -WorkingDirectory $Workspace -WindowStyle Hidden | Out-Null
    $script:settings = Wait-Settings
    $script:settingsPid = $script:settings.Process.Id
    Log ('settings ready pid=' + $script:settingsPid + ' handle=' + $script:settings.Handle)
}

function Close-Settings {
    $window = $script:settings.Element
    $close = Wait-Ui { Find-Element $window '关闭' 'Button' } '找不到关闭按钮' 8
    $close.GetCurrentPattern($invoke).Invoke()
    $null = Wait-Ui { -not (Read-SettingsWindow) } '设置窗口没有关闭' 12
    $script:settings = $null
}

function Get-AppearanceHelp($button) {
    [string]$button.GetCurrentPropertyValue([Windows.Automation.AutomationElement]::HelpTextProperty)
}
function Get-AppearanceStatus($button) {
    [string]$button.GetCurrentPropertyValue([Windows.Automation.AutomationElement]::ItemStatusProperty)
}

function Find-AppearanceButtons($window) {
    return @{
        Light = Wait-Ui { Find-Element $window '外观：白天' } '找不到白天图标按钮'
        Auto = Wait-Ui { Find-Element $window '外观：自动' } '找不到自动图标按钮'
        Dark = Wait-Ui { Find-Element $window '外观：黑夜' } '找不到黑夜图标按钮'
    }
}

function Wait-Ini([string]$pattern, [string]$message) {
    $null = Wait-Ui { [IO.File]::ReadAllText($script:iniPath) -match $pattern } $message 10
}

function Wait-Appearance([string]$buttonKey, [string]$text) {
    $buttons = Find-AppearanceButtons $script:settings.Element
    $button = $buttons[$buttonKey]
    $null = Wait-Ui { (Get-AppearanceHelp $button) -like ('*' + $text + '*') } ('外观没有切换到 ' + $text) 10
}

function Set-Clock([string]$iso) {
    Set-Content -LiteralPath $script:clockFile -Value $iso -Encoding Ascii
}

function Test-ControlNoText($button, [string]$name, [string]$icon) {
    if (!$button) { return @{ Ok = $false; Detail = 'missing' } }
    if ($button.Current.Name -ne $name) { return @{ Ok = $false; Detail = ('name=' + $button.Current.Name) } }
    $texts = @($button.FindAll($types::Descendants, $textType) | ForEach-Object { [string]$_.Current.Name } | Where-Object { $_ })
    if ($texts.Count -ne 0) { return @{ Ok = $false; Detail = ('text=' + ($texts -join ',')) } }
    $status = Get-AppearanceStatus $button
    if ($status -notlike ('矢量图标：*' + $icon + '*')) { return @{ Ok = $false; Detail = ('status=' + $status) } }
    $rect = $button.Current.BoundingRectangle
    if ($rect.Width -lt 24 -or $rect.Height -lt 20) { return @{ Ok = $false; Detail = ('size=' + $rect.Width + 'x' + $rect.Height) } }
    return @{ Ok = $true; Detail = ("name=$name status=$status size={0}x{1}" -f [int]$rect.Width, [int]$rect.Height) }
}

function Save-Bitmap($bitmap, [string]$name) {
    $file = Join-Path $script:shots ($name + '.png')
    $bitmap.Save($file, [System.Drawing.Imaging.ImageFormat]::Png)
    return $file
}

function Save-ScaledCrop($bitmap, [int]$x, [int]$y, [int]$w, [int]$h, [int]$zoom, [string]$name) {
    if ($x -lt 0) { $x = 0 }
    if ($y -lt 0) { $y = 0 }
    if ($x + $w -gt $bitmap.Width) { $w = $bitmap.Width - $x }
    if ($y + $h -gt $bitmap.Height) { $h = $bitmap.Height - $y }
    if ($w -le 1 -or $h -le 1) { return '' }
    $crop = $bitmap.Clone((New-Object System.Drawing.Rectangle $x, $y, $w, $h), [System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
    $big = New-Object System.Drawing.Bitmap ($w * $zoom), ($h * $zoom)
    $g = [System.Drawing.Graphics]::FromImage($big)
    try {
        $g.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::NearestNeighbor
        $g.PixelOffsetMode = [System.Drawing.Drawing2D.PixelOffsetMode]::Half
        $g.DrawImage($crop, 0, 0, ($w * $zoom), ($h * $zoom))
    } finally { $g.Dispose(); $crop.Dispose() }
    $file = Save-Bitmap $big $name
    $big.Dispose()
    return $file
}

function Capture-Window([string]$name) {
    $handle = $script:settings.Handle
    $window = $script:settings.Element
    $rect = $window.Current.BoundingRectangle
    $w = [int][math]::Round($rect.Width); $h = [int][math]::Round($rect.Height)
    if ($w -lt 50 -or $h -lt 50) { throw ('窗口矩形无效：' + $w + 'x' + $h) }
    # 优先 PrintWindow（不需要前台/不遮挡其它窗口），空白时退回屏幕截图（窗口置顶）。
    $bmp = New-Object System.Drawing.Bitmap $w, $h
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $ok = $false
    try {
        $hdc = $g.GetHdc()
        try { $ok = [ThemeIconNative]::PrintWindow($handle, $hdc, 2) } finally { $g.ReleaseHdc($hdc) }
    } finally { $g.Dispose() }
    $nonBlank = $false
    if ($ok) {
        $samples = @()
        for ($yy = 5; $yy -lt $h - 5; $yy += [math]::Max(1, [int]($h / 12))) {
            for ($xx = 5; $xx -lt $w - 5; $xx += [math]::Max(1, [int]($w / 12))) { $samples += $bmp.GetPixel($xx, $yy).ToArgb() }
        }
        $unique = @($samples | Sort-Object -Unique)
        $nonBlank = ($unique.Count -ge 3)
    }
    if (!$ok -or !$nonBlank) {
        $bmp.Dispose()
        $bmp = New-Object System.Drawing.Bitmap $w, $h
        $g = [System.Drawing.Graphics]::FromImage($bmp)
        try {
            [void][ThemeIconNative]::SetWindowPos($handle, [IntPtr](-1), 0, 0, 0, 0, 0x0003)
            [void][ThemeIconNative]::SetForegroundWindow($handle)
            Start-Sleep -Milliseconds 250
            $g.CopyFromScreen([int]$rect.Left, [int]$rect.Top, 0, 0, $bmp.Size)
        } finally { $g.Dispose() }
    }
    $script:lastShot = @{ Bitmap = $bmp; Rect = $rect; Name = $name }
    $file = Save-Bitmap $bmp $name
    Log ('shot ' + $file)
    return $file
}

function Analyze-Button($bmp, $windowRect, $button) {
    $r = $button.Current.BoundingRectangle
    $x = [int][math]::Round($r.Left - $windowRect.Left)
    $y = [int][math]::Round($r.Top - $windowRect.Top)
    $w = [int][math]::Round($r.Width)
    $h = [int][math]::Round($r.Height)
    if ($x -lt 0 -or $y -lt 0 -or $x + $w -gt $bmp.Width -or $y + $h -gt $bmp.Height) {
        return @{ Ok = $false; Detail = ("out of window: x=$x y=$y w=$w h=$h") }
    }
    $midX = $x + [int][math]::Floor($w / 2)
    $midY = $y + [int][math]::Floor($h / 2)
    $points = @(
        @(($x + 4), $midY), @(($x + $w - 5), $midY),
        @($midX, ($y + 3)), @($midX, ($y + $h - 4))
    )
    $sr = 0; $sg = 0; $sb = 0; $n = 0
    foreach ($p in $points) {
        $px = $p[0]; $py = $p[1]
        if ($px -ge 0 -and $py -ge 0 -and $px -lt $bmp.Width -and $py -lt $bmp.Height) {
            $c = $bmp.GetPixel($px, $py); $sr += $c.R; $sg += $c.G; $sb += $c.B; $n++
        }
    }
    if ($n -eq 0) { return @{ Ok = $false; Detail = 'no background samples' } }
    $br = [int]($sr / $n); $bg = [int]($sg / $n); $bb = [int]($sb / $n)
    $lum = 0.299 * $br + 0.587 * $bg + 0.114 * $bb
    $mask = New-Object System.Text.StringBuilder
    $ink = 0; $maxDiff = 0
    $minX = 0; $minY = 0; $maxX = 0; $maxY = 0
    for ($yy = $y + 2; $yy -le $y + $h - 3; $yy++) {
        for ($xx = $x + 5; $xx -le $x + $w - 6; $xx++) {
            $c = $bmp.GetPixel($xx, $yy)
            $diff = [math]::Max([math]::Abs($c.R - $br), [math]::Max([math]::Abs($c.G - $bg), [math]::Abs($c.B - $bb)))
            if ($diff -gt $maxDiff) { $maxDiff = $diff }
            if ($diff -ge 60) {
                [void]$mask.Append('#')
                if ($ink -eq 0) {
                    $minX = $xx; $maxX = $xx; $minY = $yy; $maxY = $yy
                } else {
                    if ($xx -lt $minX) { $minX = $xx }
                    if ($xx -gt $maxX) { $maxX = $xx }
                    if ($yy -lt $minY) { $minY = $yy }
                    if ($yy -gt $maxY) { $maxY = $yy }
                }
                $ink++
            } else {
                [void]$mask.Append('.')
            }
        }
        [void]$mask.Append('|')
    }
    $boxW = 0; $boxH = 0
    if ($ink -gt 0) { $boxW = $maxX - $minX + 1; $boxH = $maxY - $minY + 1 }
    return @{
        Ok = $true; Ink = $ink; MaxDiff = $maxDiff; Mask = $mask.ToString(); Lum = $lum;
        Bg = ("{0},{1},{2}" -f $br, $bg, $bb);
        BoxW = $boxW; BoxH = $boxH;
        Rect = @($x, $y, $w, $h)
    }
}

function Mask-Diff([string]$a, [string]$b) {
    $len = [math]::Min($a.Length, $b.Length)
    $diff = 0
    for ($i = 0; $i -lt $len; $i++) { if ($a[$i] -ne $b[$i]) { $diff++ } }
    return $diff
}

function Run-StateChecks([string]$state, [string]$selectedKey) {
    if (!$script:lastShot -or !$script:lastShot.Bitmap) { throw ('缺少截图：' + $state) }
    $bmp = $script:lastShot.Bitmap
    $windowRect = $script:lastShot.Rect
    $buttons = Find-AppearanceButtons $script:settings.Element
    $keys = @('Light', 'Auto', 'Dark')
    $names = @{ Light = '外观：白天'; Auto = '外观：自动'; Dark = '外观：黑夜' }
    $icons = @{ Light = '太阳'; Auto = '太阳与月亮组合'; Dark = '月亮' }
    $stats = @{}
    foreach ($key in $keys) {
        $s = Analyze-Button $bmp $windowRect $buttons[$key]
        $stats[$key] = $s
        if (!$s.Ok) { Check ("$state-$key-pixels") $false $s.Detail; continue }
        $visible = ($s.Ink -ge 12) -and ($s.MaxDiff -ge 80) -and ($s.BoxW -le 20) -and ($s.BoxH -le 20)
        Check ("$state-$key-icon-visible") $visible ("ink=$($s.Ink) maxDiff=$($s.MaxDiff) box=$($s.BoxW)x$($s.BoxH) bg=$($s.Bg)")
    }
    if ($stats.Light.Ok -and $stats.Auto.Ok -and $stats.Dark.Ok) {
        $dLA = Mask-Diff $stats.Light.Mask $stats.Auto.Mask
        $dAD = Mask-Diff $stats.Auto.Mask $stats.Dark.Mask
        $dLD = Mask-Diff $stats.Light.Mask $stats.Dark.Mask
        Check ("$state-icons-distinct") (($dLA -ge 15) -and ($dAD -ge 15) -and ($dLD -ge 15)) ("sun-auto=$dLA auto-moon=$dAD sun-moon=$dLD")
        $selLum = $stats[$selectedKey].Lum
        $other = @($keys | Where-Object { $_ -ne $selectedKey } | ForEach-Object { $stats[$_].Lum })
        $avgOther = ($other[0] + $other[1]) / 2.0
        $contrast = [math]::Abs($selLum - $avgOther)
        Check ("$state-selected-pill") ($contrast -ge 60) ("selected=$selectedKey lum={0:N1} others={1:N1} diff={2:N1}" -f $selLum, $avgOther, $contrast)
    }
    # 开关区域 4x 放大图，便于人工核对太阳/日月/月亮图标与无文字标签
    $xs = @(); $ys = @(); $rs = @(); $bs = @()
    foreach ($key in $keys) {
        $r = $buttons[$key].Current.BoundingRectangle
        $xs += [int][math]::Round($r.Left - $windowRect.Left)
        $ys += [int][math]::Round($r.Top - $windowRect.Top)
        $rs += [int][math]::Round($r.Right - $windowRect.Left)
        $bs += [int][math]::Round($r.Bottom - $windowRect.Top)
    }
    $left = ($xs | Measure-Object -Minimum).Minimum - 6
    $top = ($ys | Measure-Object -Minimum).Minimum - 6
    $right = ($rs | Measure-Object -Maximum).Maximum + 6
    $bottom = ($bs | Measure-Object -Maximum).Maximum + 6
    $crop = Save-ScaledCrop $bmp $left $top ($right - $left) ($bottom - $top) 4 ($state + '-switch-4x')
    Log ('switch crop ' + $crop)
}

function Capture-And-Check([string]$state, [string]$selectedKey) {
    Start-Sleep -Milliseconds 450
    $null = Capture-Window $state
    try {
        Run-StateChecks $state $selectedKey
    } finally {
        if ($script:lastShot -and $script:lastShot.Bitmap) { $script:lastShot.Bitmap.Dispose(); $script:lastShot = $null }
    }
}

try {
    foreach ($name in @('SmartZip.exe', 'SmartZip.Settings.exe')) {
        $src = Join-Path $packagePath $name
        if (!(Test-Path -LiteralPath $src)) { throw ('发布包缺少 ' + $name + '：' + $packagePath) }
        Copy-Item -LiteralPath $src -Destination (Join-Path $Workspace $name) -Force
    }
    $sevenZip = Join-Path $packagePath '7-zip\7z.exe'
    if (!(Test-Path -LiteralPath $sevenZip)) { throw ('发布包缺少 7-zip\7z.exe：' + $packagePath) }
    $baseline = @(
        '[set]', ('zipDir=' + (Split-Path -Parent $sevenZip)), 'autoUpdate=0', 'resultNotify=0',
        'openFolderAfter=0', 'cmdLog=1', 'logLevel=5'
    ) -join $nl
    [IO.File]::WriteAllText($iniPath, $baseline + $nl, [Text.Encoding]::Unicode)
    Set-Content -LiteralPath $clockFile -Value '2026-12-11T12:00:00' -Encoding Ascii
    $env:SMARTZIP_CLOCK_FILE = $clockFile
    $env:SMARTZIP_THEME_TICK_MS = '250'
    if (Test-Path -LiteralPath $resultPath) { Remove-Item -LiteralPath $resultPath -Force }
    if (Test-Path -LiteralPath $logPath) { Remove-Item -LiteralPath $logPath -Force }
    Log ('package=' + $packagePath + ' workspace=' + $Workspace + ' out=' + $OutDir)
    $started = Get-Date

    Start-SmartZip
    $buttons = Find-AppearanceButtons $script:settings.Element

    # 1. 无障碍/无文字/矢量标记检查
    $cases = @(
        @{ Key = 'Light'; Name = '外观：白天'; Icon = '太阳' },
        @{ Key = 'Auto'; Name = '外观：自动'; Icon = '太阳与月亮组合' },
        @{ Key = 'Dark'; Name = '外观：黑夜'; Icon = '月亮' }
    )
    foreach ($case in $cases) {
        $check = Test-ControlNoText $buttons[$case.Key] $case.Name $case.Icon
        Check ('a11y-no-text-' + $case.Key) $check.Ok $check.Detail
    }
    $lightRect = $buttons.Light.Current.BoundingRectangle
    $autoRect = $buttons.Auto.Current.BoundingRectangle
    $darkRect = $buttons.Dark.Current.BoundingRectangle
    Check 'order-left-to-right' ($lightRect.Left -lt $autoRect.Left -and $autoRect.Left -lt $darkRect.Left) ("light={0:N0} auto={1:N0} dark={2:N0}" -f $lightRect.Left, $autoRect.Left, $darkRect.Left)
    Check 'default-auto-selected' ($buttons.Auto.GetCurrentPattern($toggle).Current.ToggleState -eq [Windows.Automation.ToggleState]::On -and
        $buttons.Light.GetCurrentPattern($toggle).Current.ToggleState -eq [Windows.Automation.ToggleState]::Off -and
        $buttons.Dark.GetCurrentPattern($toggle).Current.ToggleState -eq [Windows.Automation.ToggleState]::Off) 'appearance default auto'
    Check 'default-ini-migrated' ([IO.File]::ReadAllText($iniPath) -match '(?m)^appearance=auto\s*$') 'appearance=auto'

    # 2. 自动档白天（默认）截图
    Capture-And-Check '01-auto-day-light-theme' 'Auto'

    # 3. 切到白天：ini/选中态/亮色主题截图
    $buttons.Light.GetCurrentPattern($toggle).Toggle()
    Wait-Ini '(?m)^appearance=light\s*$' '白天档没有写入 ini'
    Wait-Appearance 'Light' '当前显示白天'
    $buttons = Find-AppearanceButtons $script:settings.Element
    Check 'light-selected-only' ($buttons.Light.GetCurrentPattern($toggle).Current.ToggleState -eq [Windows.Automation.ToggleState]::On -and
        $buttons.Auto.GetCurrentPattern($toggle).Current.ToggleState -eq [Windows.Automation.ToggleState]::Off -and
        $buttons.Dark.GetCurrentPattern($toggle).Current.ToggleState -eq [Windows.Automation.ToggleState]::Off) 'light on, auto/dark off'
    Capture-And-Check '02-light-mode-light-theme' 'Light'

    # 4. 切到黑夜：ini/选中态/暗色主题截图
    $buttons.Dark.GetCurrentPattern($toggle).Toggle()
    Wait-Ini '(?m)^appearance=dark\s*$' '黑夜档没有写入 ini'
    Wait-Appearance 'Dark' '当前显示黑夜'
    $buttons = Find-AppearanceButtons $script:settings.Element
    Check 'dark-selected-only' ($buttons.Dark.GetCurrentPattern($toggle).Current.ToggleState -eq [Windows.Automation.ToggleState]::On -and
        $buttons.Light.GetCurrentPattern($toggle).Current.ToggleState -eq [Windows.Automation.ToggleState]::Off -and
        $buttons.Auto.GetCurrentPattern($toggle).Current.ToggleState -eq [Windows.Automation.ToggleState]::Off) 'dark on, light/auto off'
    Capture-And-Check '03-dark-mode-dark-theme' 'Dark'

    # 5. 切回自动（白天时钟）：亮色主题 + 自动选中
    Set-Clock '2026-12-11T12:00:00'
    $buttons.Auto.GetCurrentPattern($toggle).Toggle()
    Wait-Ini '(?m)^appearance=auto\s*$' '自动档没有写入 ini'
    Wait-Appearance 'Auto' '当前显示白天'
    $buttons = Find-AppearanceButtons $script:settings.Element
    Check 'auto-selected-only' ($buttons.Auto.GetCurrentPattern($toggle).Current.ToggleState -eq [Windows.Automation.ToggleState]::On -and
        $buttons.Light.GetCurrentPattern($toggle).Current.ToggleState -eq [Windows.Automation.ToggleState]::Off -and
        $buttons.Dark.GetCurrentPattern($toggle).Current.ToggleState -eq [Windows.Automation.ToggleState]::Off) 'auto on, light/dark off'
    Capture-And-Check '04-auto-day-light-theme' 'Auto'

    # 6. 自动档夜间：同自动图标切到暗色主题
    Set-Clock '2026-12-11T23:00:00'
    Wait-Appearance 'Auto' '当前显示黑夜'
    Capture-And-Check '05-auto-night-dark-theme' 'Auto'

    # 7. 自动档 07:00 / 19:00 边界与测试钩子（不改系统时间）
    foreach ($case in @(
        @{ Time = '2026-12-11T06:59:00'; Display = '当前显示黑夜' },
        @{ Time = '2026-12-11T07:00:00'; Display = '当前显示白天' },
        @{ Time = '2026-12-11T18:59:59'; Display = '当前显示白天' },
        @{ Time = '2026-12-11T19:00:00'; Display = '当前显示黑夜' }
    )) {
        Set-Clock $case.Time
        $shown = $false
        try { Wait-Appearance 'Auto' $case.Display; $shown = $true } catch { $shown = $false }
        Check ('auto-boundary-' + $case.Time.Substring(11, 5)) $shown $case.Time
    }
    Check 'auto-ini-unchanged-by-clock' ([IO.File]::ReadAllText($iniPath) -match '(?m)^appearance=auto\s*$') 'appearance=auto'

    # 8. 手动白天不随时钟变化，并确认点击顺序循环可用（白天 -> 自动 -> 黑夜 -> 自动）
    $buttons.Light.GetCurrentPattern($toggle).Toggle()
    Wait-Ini '(?m)^appearance=light\s*$' '白天档没有写入 ini'
    Wait-Appearance 'Light' '当前显示白天'
    Set-Clock '2026-12-11T23:00:00'
    Start-Sleep -Milliseconds 800
    Check 'manual-light-no-follow-clock' ((Get-AppearanceHelp $buttons.Light) -like '*当前显示白天*') (Get-AppearanceHelp $buttons.Light)
    $buttons.Auto.GetCurrentPattern($toggle).Toggle()
    Wait-Ini '(?m)^appearance=auto\s*$' '自动档没有写入 ini'
    Wait-Appearance 'Auto' '当前显示黑夜'
    $buttons.Dark.GetCurrentPattern($toggle).Toggle()
    Wait-Ini '(?m)^appearance=dark\s*$' '黑夜档没有写入 ini'
    Wait-Appearance 'Dark' '当前显示黑夜'
    $buttons.Auto.GetCurrentPattern($toggle).Toggle()
    Wait-Ini '(?m)^appearance=auto\s*$' '恢复自动档没有写入 ini'
    Wait-Appearance 'Auto' '当前显示黑夜'

    # 9. 键盘焦点可见/可用（焦点切到白天档，截图留证）
    $buttons.Light.SetFocus()
    Start-Sleep -Milliseconds 250
    Capture-Window '06-focus-light-focus' | Out-Null
    if ($script:lastShot -and $script:lastShot.Bitmap) { $script:lastShot.Bitmap.Dispose(); $script:lastShot = $null }

    # 10. 切到白天档，截取 hover 态，再缩小窗口检查图标按钮/搜索框/最小化按钮不重叠
    Set-Clock '2026-12-11T12:00:00'
    $buttons.Light.GetCurrentPattern($toggle).Toggle()
    Wait-Ini '(?m)^appearance=light\s*$' '窄窗前切换到白天档失败'
    Wait-Appearance 'Light' '当前显示白天'
    $hoverButtons = Find-AppearanceButtons $script:settings.Element
    $hoverRect = $hoverButtons.Auto.Current.BoundingRectangle
    $savedCursor = New-Object ThemeIconNative+POINT
    [void][ThemeIconNative]::GetCursorPos([ref]$savedCursor)
    [void][ThemeIconNative]::SetForegroundWindow($script:settings.Handle)
    [void][ThemeIconNative]::SetCursorPos([int]($hoverRect.Left + $hoverRect.Width / 2), [int]($hoverRect.Top + $hoverRect.Height / 2))
    Start-Sleep -Milliseconds 450
    Capture-Window '09-hover-auto-light-theme' | Out-Null
    $hoverStats = Analyze-Button $script:lastShot.Bitmap $script:lastShot.Rect $hoverButtons.Auto
    Check 'hover-auto-background' ($hoverStats.Ok -and $hoverStats.Ink -ge 12 -and $hoverStats.Lum -ge 180 -and $hoverStats.Lum -le 248) ("ink=$($hoverStats.Ink) lum={0:N1} bg=$($hoverStats.Bg)" -f $hoverStats.Lum)
    Run-StateChecks '09-hover-auto-light-theme' 'Light'
    if ($script:lastShot -and $script:lastShot.Bitmap) { $script:lastShot.Bitmap.Dispose(); $script:lastShot = $null }
    [void][ThemeIconNative]::SetCursorPos($savedCursor.X, $savedCursor.Y)
    Start-Sleep -Milliseconds 200
    $handle = $script:settings.Handle
    [void][ThemeIconNative]::SetWindowPos($handle, [IntPtr]::Zero, 40, 40, 720, 520, 0x0004)
    Start-Sleep -Milliseconds 600
    $narrowLight = Wait-Ui { Find-Element $script:settings.Element '外观：白天' } '窄窗找不到白天图标'
    $narrowAuto = Find-Element $script:settings.Element '外观：自动'
    $narrowDark = Find-Element $script:settings.Element '外观：黑夜'
    $narrowSearch = Find-Element $script:settings.Element '搜索设置'
    $minimize = Find-Element $script:settings.Element '最小化' 'Button'
    $narrowOk = ($narrowLight -and $narrowAuto -and $narrowDark -and $narrowSearch -and $minimize -and
        $narrowSearch.Current.BoundingRectangle.Right -le $narrowLight.Current.BoundingRectangle.Left + 1 -and
        $narrowDark.Current.BoundingRectangle.Right -le $minimize.Current.BoundingRectangle.Left + 1)
    Check 'narrow-layout-no-overlap' $narrowOk ("searchRight={0:N0} lightLeft={1:N0} darkRight={2:N0} minLeft={3:N0}" -f
        $narrowSearch.Current.BoundingRectangle.Right, $narrowLight.Current.BoundingRectangle.Left,
        $narrowDark.Current.BoundingRectangle.Right, $minimize.Current.BoundingRectangle.Left)
    Capture-Window '07-narrow-light-theme' | Out-Null
    if ($script:lastShot -and $script:lastShot.Bitmap) { $script:lastShot.Bitmap.Dispose(); $script:lastShot = $null }

    # 11. 重启读回黑夜档 + 恢复自动档
    $buttons.Dark.GetCurrentPattern($toggle).Toggle()
    Wait-Ini '(?m)^appearance=dark\s*$' '黑夜档没有写入 ini'
    Wait-Appearance 'Dark' '当前显示黑夜'
    Close-Settings
    Start-SmartZip
    $buttons = Find-AppearanceButtons $script:settings.Element
    Wait-Appearance 'Dark' '当前显示黑夜'
    Check 'restart-reads-dark' ($buttons.Dark.GetCurrentPattern($toggle).Current.ToggleState -eq [Windows.Automation.ToggleState]::On -and
        (Get-AppearanceHelp $buttons.Dark) -like '*当前显示黑夜*') (Get-AppearanceHelp $buttons.Dark)
    Capture-And-Check '08-restart-dark-theme' 'Dark'
    Set-Clock '2026-12-11T12:00:00'
    $buttons.Auto.GetCurrentPattern($toggle).Toggle()
    Wait-Ini '(?m)^appearance=auto\s*$' '恢复自动档失败'
    Wait-Appearance 'Auto' '当前显示白天'
    Close-Settings

    # 12. 崩溃检查：测试期间没有 SmartZip 相关应用错误/崩溃报告，进程干净退出
    $leftover = @()
    $exitDeadline = (Get-Date).AddSeconds(6)
    do {
        $leftover = @(Get-Process SmartZip, SmartZip.Settings -ErrorAction SilentlyContinue | Where-Object {
            try { $_.Path -eq $hostExe -or $_.Path -eq $settingsExe } catch { $false }
        })
        if ($leftover.Count -eq 0) { break }
        Start-Sleep -Milliseconds 200
    } while ((Get-Date) -lt $exitDeadline)
    Check 'process-clean-exit' ($leftover.Count -eq 0) ('leftover=' + $leftover.Count)
    $crashEvents = @()
    try {
        $crashEvents = @(Get-WinEvent -FilterHashtable @{ LogName = 'Application'; StartTime = $started } -ErrorAction Stop |
            Where-Object { $_.Message -match 'SmartZip' -and $_.LevelDisplayName -in @('Error', '错误', 'Critical', '严重') })
    } catch { }
    Check 'no-crash-events' ($crashEvents.Count -eq 0) ('events=' + $crashEvents.Count)
    Log 'VM 未重启/未蓝屏（脚本完整跑完）'
} catch {
    Check 'unexpected-error' $false ($_.Exception.Message + ' @' + $_.InvocationInfo.ScriptLineNumber)
} finally {
    if ($script:lastShot -and $script:lastShot.Bitmap) { try { $script:lastShot.Bitmap.Dispose() } catch { } }
    try { Stop-TestProcesses } catch { }
}

$summary = @(
    'SmartZip 外观图标定向测试',
    ('时间: ' + (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')),
    ('发布包: ' + $packagePath),
    ('工作区: ' + $Workspace),
    ('截图目录: ' + $shotsDir),
    ('检查项: ' + $script:checks.Count + '，失败: ' + $script:failed)
) -join $nl
Add-Content -LiteralPath $resultPath -Value $summary -Encoding UTF8
Write-Host $summary
if ($script:failed -gt 0) { exit 1 }
exit 0
