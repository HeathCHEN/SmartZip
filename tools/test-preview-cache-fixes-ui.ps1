# SmartZip 4.15.53 预览只保留「预计解压结构」后的 UI 回归（VM SmartZipTest11 交互桌面，仅合成夹具；隔离 LOCALAPPDATA/TEMP）。
# 覆盖：无视图下拉/无包内目录与上次实际结果入口、预计结构正常、多源切换、内层预览、全选/解压选中、
# 树缓存写入/命中/失效、英文界面、加密包预览与解压无明文/无结果缓存、多卷缓存失效。
param(
    [Parameter(Mandatory)][string]$Package,
    [string]$OutDir = ''
)
$ErrorActionPreference = 'Stop'
$script:realLocal = [Environment]::GetFolderPath('LocalApplicationData')
$script:realCacheDir = Join-Path $script:realLocal 'SmartZip\PreviewCache'
$script:realCacheBefore = if (Test-Path -LiteralPath $script:realCacheDir) { @(Get-ChildItem -LiteralPath $script:realCacheDir -File -ErrorAction SilentlyContinue).Count } else { 0 }
. (Join-Path $PSScriptRoot 'isolate-test-env.ps1')
$null = Initialize-TestIsolation -Name 'test-preview-cache-fixes-ui'
$env:SMARTZIP_TEST_PERMANENT_DELETE = '1'
$packagePath = (Resolve-Path -LiteralPath $Package).Path
if (!$OutDir) { $OutDir = Join-Path ([IO.Path]::GetTempPath()) ('sz-preview-cache-fixes-ui-' + [guid]::NewGuid().ToString('N')) }
$OutDir = [IO.Path]::GetFullPath($OutDir)
New-Item -ItemType Directory -Path $OutDir -Force | Out-Null
$shots = Join-Path $OutDir 'shots'
New-Item -ItemType Directory -Path $shots -Force | Out-Null
$logPath = Join-Path $OutDir 'harness.log'
$script:failed = 0
$script:workRoot = Join-Path $OutDir 'work'
if (Test-Path -LiteralPath $script:workRoot) { Remove-Item -LiteralPath $script:workRoot -Recurse -Force -ErrorAction SilentlyContinue }
New-Item -ItemType Directory -Path $script:workRoot -Force | Out-Null
$archivePassword = 'AuditPass53!'

function Log([string]$m) {
    $line = '[{0}] {1}' -f (Get-Date -Format 'HH:mm:ss.fff'), $m
    Write-Host $line
    Add-Content -LiteralPath $logPath -Value $line -Encoding UTF8
}
function Report([string]$name, [bool]$ok, [string]$detail = '') {
    $tag = if ($ok) { 'PASS' } else { 'FAIL' }
    if (!$ok) { $script:failed++ }
    Log ("CASE|$name|$tag|$detail")
}
function Quote-Arg([string]$v) {
    if ($v -match '[\s"]' -or $v -eq '') { return '"' + ($v -replace '"', '\"') + '"' }
    return $v
}
function Write-Utf8([string]$path, [string]$text) {
    [IO.File]::WriteAllText($path, $text, (New-Object System.Text.UTF8Encoding($false)))
}

Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes, WindowsBase, System.Drawing, System.Windows.Forms
Add-Type -TypeDefinition @'
using System;
using System.Text;
using System.Runtime.InteropServices;
public static class Em51 {
    public delegate bool EnumProc(IntPtr h, IntPtr l);
    [DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
    [DllImport("user32.dll")] public static extern bool EnumWindows(EnumProc cb, IntPtr l);
    [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
    [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out RECT r);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern int GetWindowText(IntPtr h, StringBuilder s, int n);
    [DllImport("user32.dll")] public static extern bool EnumChildWindows(IntPtr h, EnumProc cb, IntPtr l);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern IntPtr SendMessage(IntPtr h, uint m, IntPtr w, StringBuilder l);
    public static string WindowText(IntPtr h) { var sb = new StringBuilder(8192); SendMessage(h, 0x000D, (IntPtr)8192, sb); return sb.ToString(); }
    [DllImport("user32.dll")] public static extern bool SetWindowPos(IntPtr h, IntPtr after, int x, int y, int cx, int cy, uint flags);
    [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
    [StructLayout(LayoutKind.Sequential)] public struct RECT { public int Left, Top, Right, Bottom; }
    public static IntPtr FindExact(string title) {
        IntPtr f = IntPtr.Zero;
        EnumWindows((h, l) => { if (!IsWindowVisible(h)) return true; var t = new StringBuilder(512); GetWindowText(h, t, 512); if (t.ToString() == title) { f = h; return false; } return true; }, IntPtr.Zero);
        return f;
    }
}
'@
[void][Em51]::SetProcessDPIAware()
$types = [Windows.Automation.TreeScope]
$uia = [Windows.Automation.AutomationElement]
$invoke = [Windows.Automation.InvokePattern]::Pattern
$valuePattern = [Windows.Automation.ValuePattern]::Pattern
$selectionPattern = [Windows.Automation.SelectionItemPattern]::Pattern
$expandPattern = [Windows.Automation.ExpandCollapsePattern]::Pattern

function Get-WorkspaceProcesses([string]$ws) {
    $list = @()
    foreach ($name in @('SmartZip', 'SmartZip.Settings', '7z', '7zG')) {
        foreach ($p in @(Get-Process $name -ErrorAction SilentlyContinue)) {
            try { if ($p.Path -and $p.Path.StartsWith($ws, [StringComparison]::OrdinalIgnoreCase)) { $list += $p } } catch { }
        }
    }
    return $list
}
function Stop-Workspace([string]$ws) {
    foreach ($p in Get-WorkspaceProcesses $ws) { try { $p.Kill(); $p.WaitForExit(3000) | Out-Null } catch { } }
    Start-Sleep -Milliseconds 400
}
function Clear-Clipboard {
    try { [System.Windows.Forms.Clipboard]::Clear() } catch { }
    try { [System.Windows.Forms.Clipboard]::SetText('') } catch { }
}
function Get-PreviewWindow {
    $h = [Em51]::FindExact('SmartZip - 解压前预览')
    if ($h -ne [IntPtr]::Zero) { return $h }
    return [Em51]::FindExact('SmartZip - Preview before extraction')
}
function Get-Window($h) {
    if ($h -eq [IntPtr]::Zero) { return $null }
    try { return [Windows.Automation.AutomationElement]::FromHandle($h) } catch { return $null }
}
function Find-ById($parent, [string]$id) {
    if (!$parent) { return $null }
    try { return $parent.FindFirst($types::Descendants, [Windows.Automation.PropertyCondition]::new($uia::AutomationIdProperty, $id)) } catch { return $null }
}
function Get-Texts($parent) {
    if (!$parent) { return @() }
    try {
        return @($parent.FindAll($types::Descendants, [Windows.Automation.PropertyCondition]::new($uia::ControlTypeProperty, [Windows.Automation.ControlType]::Text)) |
            ForEach-Object { [string]$_.Current.Name } | Where-Object { $_ })
    } catch { return @() }
}
function Get-TreeNames($w) {
    if (!$w) { return @() }
    try {
        return @($w.FindAll($types::Descendants, [Windows.Automation.PropertyCondition]::new($uia::ControlTypeProperty, [Windows.Automation.ControlType]::TreeItem)) |
            ForEach-Object { [string]$_.Current.Name } | Where-Object { $_ })
    } catch { return @() }
}
function Get-ComboNames($w) {
    if (!$w) { return @() }
    try {
        return @($w.FindAll($types::Descendants, [Windows.Automation.PropertyCondition]::new($uia::ControlTypeProperty, [Windows.Automation.ControlType]::ComboBox)) |
            ForEach-Object { [string]$_.Current.Name } | Where-Object { $_ })
    } catch { return @() }
}
function Get-TreeControlName($w) {
    if (!$w) { return '' }
    try {
        $tree = $w.FindFirst($types::Descendants, [Windows.Automation.PropertyCondition]::new($uia::ControlTypeProperty, [Windows.Automation.ControlType]::Tree))
        if ($tree) { return [string]$tree.Current.Name }
    } catch { }
    return ''
}
function Get-AhkErrorText {
    $h = [Em51]::FindExact('SmartZip.exe')
    if ($h -eq [IntPtr]::Zero) { return '' }
    $parts = New-Object System.Collections.ArrayList
    [void][Em51]::EnumChildWindows($h, { param($c, $l)
        $s = [Em51]::WindowText($c)
        if ($s -and $s.Trim()) { [void]$parts.Add($s) }
        return $true
    }, [IntPtr]::Zero)
    return (@($parts) -join "`n")
}
function Assert-NoAhkError {
    $text = Get-AhkErrorText
    if ($text) {
        Log ('AHK error: ' + (($text -split "`n") -join ' '))
        throw ('AHK runtime error: ' + (($text -split "`n") | Select-Object -First 2 | Out-String))
    }
}
function Save-WindowShot([IntPtr]$h, [string]$name) {
    if ($h -eq [IntPtr]::Zero) { return '' }
    $r = New-Object Em51+RECT
    [void][Em51]::GetWindowRect($h, [ref]$r)
    $w = $r.Right - $r.Left; $hgt = $r.Bottom - $r.Top
    if ($w -lt 20 -or $hgt -lt 20) { return '' }
    $bmp = New-Object System.Drawing.Bitmap $w, $hgt
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    try { $g.CopyFromScreen($r.Left, $r.Top, 0, 0, $bmp.Size) } finally { $g.Dispose() }
    $file = Join-Path $shots ($name + '.png')
    $bmp.Save($file, [System.Drawing.Imaging.ImageFormat]::Png)
    $bmp.Dispose()
    return $file
}
function Place-Window([IntPtr]$h) {
    if ($h -eq [IntPtr]::Zero) { return }
    [void][Em51]::SetWindowPos($h, [IntPtr]::Zero, 60, 60, 0, 0, 0x0015)
    [void][Em51]::SetForegroundWindow($h)
    Start-Sleep -Milliseconds 300
}
function Wait-Preview([int]$seconds = 45) {
    $until = (Get-Date).AddSeconds($seconds)
    do {
        Assert-NoAhkError
        $h = Get-PreviewWindow
        if ($h -ne [IntPtr]::Zero) { return $h }
        Start-Sleep -Milliseconds 100
    } while ((Get-Date) -lt $until)
    return [IntPtr]::Zero
}
function Close-PreviewWindow {
    $w = Get-Window (Get-PreviewWindow)
    if (!$w) { return }
    try { $w.GetCurrentPattern([Windows.Automation.WindowPattern]::Pattern).Close() } catch { }
    $until = (Get-Date).AddSeconds(8)
    while ((Get-Date) -lt $until) {
        if (!(Get-PreviewWindow)) { return }
        Start-Sleep -Milliseconds 100
    }
}
function Find-DialogByTitle([string]$title, [int]$seconds = 20) {
    $cond = [Windows.Automation.AndCondition]::new(
        [Windows.Automation.PropertyCondition]::new($uia::NameProperty, $title),
        [Windows.Automation.PropertyCondition]::new($uia::ControlTypeProperty, [Windows.Automation.ControlType]::Window))
    $until = (Get-Date).AddSeconds($seconds)
    do {
        Assert-NoAhkError
        $e = $null
        try { $e = $uia::RootElement.FindFirst($types::Descendants, $cond) } catch { }
        if ($e) { return $e }
        Start-Sleep -Milliseconds 100
    } while ((Get-Date) -lt $until)
    return $null
}
function Set-DialogPassword($dialog, [string]$text) {
    $edit = $dialog.FindFirst($types::Descendants, [Windows.Automation.PropertyCondition]::new($uia::ControlTypeProperty, [Windows.Automation.ControlType]::Edit))
    if (!$edit) { throw 'password dialog has no edit' }
    $edit.GetCurrentPattern($valuePattern).SetValue($text)
}
function Click-Button($dialog, [string]$name) {
    $btns = @($dialog.FindAll($types::Descendants, [Windows.Automation.PropertyCondition]::new($uia::ControlTypeProperty, [Windows.Automation.ControlType]::Button)))
    foreach ($b in $btns) { if ([string]$b.Current.Name -eq $name) { $b.GetCurrentPattern($invoke).Invoke(); return $true } }
    return $false
}
function Close-Dialog($dialog) { try { Click-Button $dialog '取消' | Out-Null } catch { } }
function Find-Element($parent, [string]$name, [string]$controlType) {
    if (!$parent) { return $null }
    try {
        $cond = [Windows.Automation.PropertyCondition]::new($uia::NameProperty, $name)
        if ($controlType) {
            $ct = switch ($controlType) {
                'Button' { [Windows.Automation.ControlType]::Button }
                'ComboBox' { [Windows.Automation.ControlType]::ComboBox }
                'TreeItem' { [Windows.Automation.ControlType]::TreeItem }
                'ListItem' { [Windows.Automation.ControlType]::ListItem }
                'Edit' { [Windows.Automation.ControlType]::Edit }
                'Text' { [Windows.Automation.ControlType]::Text }
                default { throw "unknown control type $controlType" }
            }
            $cond = [Windows.Automation.AndCondition]::new($cond,
                [Windows.Automation.PropertyCondition]::new($uia::ControlTypeProperty, $ct))
        }
        return $parent.FindFirst($types::Descendants, $cond)
    } catch { return $null }
}
function Find-Button($window, [string]$name) { return Find-Element $window $name 'Button' }
function Find-Combo($window, [string]$name) { return Find-Element $window $name 'ComboBox' }
function Get-ComboSelected($window, [string]$name) {
    $c = Find-Combo $window $name
    if (!$c) { return '' }
    try {
        $sel = $c.GetCurrentPattern([Windows.Automation.SelectionPattern]::Pattern).Current.GetSelection()
        if ($sel -and $sel.Length -gt 0) { return [string]$sel[0].Current.Name }
    } catch { }
    return ''
}
function Select-ComboItemLike($window, [string]$name, [string]$pattern) {
    $combo = Find-Combo $window $name
    if (!$combo) { throw "combo not found: $name" }
    try {
        $ec = $combo.GetCurrentPattern($expandPattern)
        if ($ec.Current.ExpandCollapseState -eq [Windows.Automation.ExpandCollapseState]::Collapsed) { $ec.Expand() }
        Start-Sleep -Milliseconds 250
        $items = @($uia::RootElement.FindAll($types::Descendants, [Windows.Automation.PropertyCondition]::new($uia::ControlTypeProperty, [Windows.Automation.ControlType]::ListItem)))
        foreach ($item in $items) {
            try {
                if ([string]$item.Current.Name -like $pattern) {
                    $item.GetCurrentPattern($selectionPattern).Select()
                    Start-Sleep -Milliseconds 300
                    try { $ec.Collapse() } catch { }
                    return $true
                }
            } catch { }
        }
        try { $ec.Collapse() } catch { }
    } catch { }
    return $false
}
function Get-AllUiStrings() {
    $w = Get-Window (Get-PreviewWindow)
    if (!$w) { return @() }
    $out = New-Object System.Collections.Generic.List[string]
    try {
        foreach ($e in $w.FindAll($types::Descendants, [Windows.Automation.Condition]::TrueCondition)) {
            try {
                $n = [string]$e.Current.Name
                if ($n) { $out.Add($n) }
            } catch { }
        }
    } catch { }
    return @($out | Sort-Object -Unique)
}
function Get-CacheFiles([string]$ws) {
    $dir = Join-Path $ws 'AppData\SmartZip\PreviewCache'
    if (!(Test-Path -LiteralPath $dir)) { return @() }
    return @(Get-ChildItem -LiteralPath $dir -File -Filter 'preview_*.cache' -ErrorAction SilentlyContinue)
}
function Find-Bytes([byte[]]$haystack, [byte[]]$needle) {
    if ($needle.Length -eq 0 -or $haystack.Length -lt $needle.Length) { return $false }
    $limit = $haystack.Length - $needle.Length
    $first = $needle[0]
    for ($i = 0; $i -le $limit; $i++) {
        if ($haystack[$i] -ne $first) { continue }
        $match = $true
        for ($j = 1; $j -lt $needle.Length; $j++) {
            if ($haystack[$i + $j] -ne $needle[$j]) { $match = $false; break }
        }
        if ($match) { return $true }
    }
    return $false
}
function Scan-PreviewCache([string]$ws, [string[]]$tokens) {
    $files = @(Get-CacheFiles $ws)
    $hits = @()
    $scanned = 0
    foreach ($f in $files) {
        $bytes = [IO.File]::ReadAllBytes($f.FullName)
        $scanned++
        foreach ($tok in $tokens) {
            if ((Find-Bytes $bytes ([Text.Encoding]::UTF8.GetBytes($tok))) -or
                (Find-Bytes $bytes ([Text.Encoding]::Unicode.GetBytes($tok)))) {
                $hits += ($f.Name + ':' + $tok)
            }
        }
    }
    return [pscustomobject]@{ Scanned = $scanned; Hits = $hits; Files = $files }
}
function Wait-Until([scriptblock]$probe, [int]$seconds = 30) {
    $until = (Get-Date).AddSeconds($seconds)
    while ((Get-Date) -lt $until) {
        try { if (& $probe) { return $true } } catch { }
        Start-Sleep -Milliseconds 150
    }
    try { return [bool](& $probe) } catch { return $false }
}
function Wait-TreeContains([string]$pattern, [int]$seconds = 30) {
    $until = (Get-Date).AddSeconds($seconds)
    $last = @()
    do {
        Assert-NoAhkError
        $w = Get-Window (Get-PreviewWindow)
        if ($w) {
            $last = @(Get-TreeNames $w)
            if (@($last | Where-Object { [string]$_ -match $pattern }).Count -gt 0) { return $last }
        }
        Start-Sleep -Milliseconds 150
    } while ((Get-Date) -lt $until)
    return $last
}
function Expand-TreeItem($w, [string]$pattern) {
    if (!$w) { return $false }
    $items = @($w.FindAll($types::Descendants, [Windows.Automation.PropertyCondition]::new($uia::ControlTypeProperty, [Windows.Automation.ControlType]::TreeItem)))
    foreach ($it in $items) {
        try {
            if ([string]$it.Current.Name -match $pattern) {
                $ec = $it.GetCurrentPattern($expandPattern)
                if ($ec.Current.ExpandCollapseState -eq [Windows.Automation.ExpandCollapseState]::Collapsed) { $ec.Expand() }
                Start-Sleep -Milliseconds 350
                return $true
            }
        } catch { }
    }
    return $false
}
function Select-TreeItem($w, [string]$pattern) {
    if (!$w) { return $false }
    $items = @($w.FindAll($types::Descendants, [Windows.Automation.PropertyCondition]::new($uia::ControlTypeProperty, [Windows.Automation.ControlType]::TreeItem)))
    foreach ($it in $items) {
        try {
            if ([string]$it.Current.Name -match $pattern) {
                $it.GetCurrentPattern($selectionPattern).Select()
                Start-Sleep -Milliseconds 300
                return $true
            }
        } catch { }
    }
    return $false
}
function Invoke-Exe([string]$file, [string[]]$arguments, [string]$workDir, [int]$timeoutMs = 60000) {
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $file
    $psi.WorkingDirectory = $workDir
    $psi.Arguments = (@($arguments | ForEach-Object { Quote-Arg $_ }) -join ' ')
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.StandardOutputEncoding = [Text.Encoding]::UTF8
    $psi.StandardErrorEncoding = [Text.Encoding]::UTF8
    $p = [Diagnostics.Process]::Start($psi)
    $outTask = $p.StandardOutput.ReadToEndAsync()
    $errTask = $p.StandardError.ReadToEndAsync()
    if (!$p.WaitForExit($timeoutMs)) { try { $p.Kill() } catch { }; return [pscustomobject]@{ Code = -1; Out = ''; Err = 'TIMEOUT' } }
    $out = ''; $err = ''
    try { $out = $outTask.GetAwaiter().GetResult() } catch { }
    try { $err = $errTask.GetAwaiter().GetResult() } catch { }
    return [pscustomobject]@{ Code = $p.ExitCode; Out = $out; Err = $err }
}
function Write-WorkspaceIni([string]$ws, [hashtable]$extra = @{}) {
    $settings = [ordered]@{
        zipDir = (Join-Path $ws '7-zip'); nesting = '1'; nestingMuilt = '1'; partSkip = '1'; autoUpdate = '0'; resultNotify = '0'
        openFolderAfter = '0'; cmdLog = '0'; logLevel = '0'; appearance = 'light'; embeddedAuto = '1'
        previewCache = '1'; previewCacheMaxFiles = '200'; previewCacheMaxMB = '200'; previewCacheMaxDays = '30'
        previewAutoProbe = '1'; previewMaxNested = '30'; previewMaxProbeCandidates = '60'; previewMaxEmbeddedProbes = '12'
        previewMaxProbeMB = '10240'; previewPageSize = '250'; previewMaxTreeCacheNodes = '4000'
        winrarFallback = '0'; bsdtarFallback = '1'; bsdtarExe = (Join-Path $ws 'tar.exe'); icon = (Join-Path $ws 'ico.ico')
        extractToSameNameFolder = '0'; language = 'zh-CN'; delSource = '0'
    }
    foreach ($k in $extra.Keys) { $settings[$k] = [string]$extra[$k] }
    $lines = @('[set]')
    foreach ($k in $settings.Keys) { $lines += ($k + '=' + $settings[$k]) }
    $lines += @('[password]', '[temp]', 'lastPass=', '[menu]', 'unZipName=智能解压', '[renameExt]', '[ext]', '1=zip', '2=rar', '3=7z', '4=001', '5=cab', '6=bz2', '7=gz', '8=gzip', '9=tar',
        '[extExp]', '1=^\d+$', '2=zi', '3=7', '4=z', '[unZipCheckError]', '1=Wrong password<--->1', '[unZipCheckSuccess]', '1=Everything is Ok<--->1')
    Write-Utf8 (Join-Path $ws 'SmartZip.ini') (($lines -join "`r`n") + "`r`n")
}
function New-Workspace([string]$name, [hashtable]$extra = @{}) {
    Clear-Clipboard
    $ws = Join-Path $script:workRoot ('ws-' + $name)
    if (Test-Path -LiteralPath $ws) { Remove-Item -LiteralPath $ws -Recurse -Force }
    foreach ($d in @($ws, (Join-Path $ws 'AppData'), (Join-Path $ws 'Temp'))) { New-Item -ItemType Directory -Path $d -Force | Out-Null }
    foreach ($f in @('SmartZip.exe', 'SmartZip.Settings.exe', 'tar.exe', 'ico.ico')) {
        $s = Join-Path $packagePath $f
        if (Test-Path -LiteralPath $s) { Copy-Item -LiteralPath $s (Join-Path $ws $f) -Force }
    }
    $s7 = Join-Path $packagePath '7-zip'
    if (Test-Path -LiteralPath $s7) { Copy-Item -LiteralPath $s7 (Join-Path $ws '7-zip') -Recurse -Force }
    Write-WorkspaceIni $ws $extra
    $env:LOCALAPPDATA = Join-Path $ws 'AppData'
    $env:TEMP = Join-Path $ws 'Temp'; $env:TMP = $env:TEMP
    return $ws
}
function Start-Preview([string]$ws, [string[]]$archives) {
    Clear-Clipboard
    $exe = Join-Path $ws 'SmartZip.exe'
    $args = @('preview') + @($archives | ForEach-Object { '"' + $_ + '"' })
    Start-Process -FilePath $exe -WorkingDirectory $ws -ArgumentList $args | Out-Null
    $h = Wait-Preview 45
    if ($h -eq [IntPtr]::Zero) { throw 'preview window did not appear' }
    Place-Window $h
    return $h
}
function New-FixtureDirs() {
    $fx = Join-Path $script:workRoot 'fixtures'
    New-Item -ItemType Directory -Path $fx -Force | Out-Null
    $src = Join-Path $fx 'plainA'; $d = Join-Path $src 'DIRA'; New-Item -ItemType Directory -Path $d -Force | Out-Null
    Write-Utf8 (Join-Path $d 'a.txt') "a`n"; Write-Utf8 (Join-Path $d 'a2.txt') "a2`n"
    $srcB = Join-Path $fx 'plainB'; $dB = Join-Path $srcB 'DIRB'; New-Item -ItemType Directory -Path $dB -Force | Out-Null
    Write-Utf8 (Join-Path $dB 'b.txt') "b`n"
    $encSrc = Join-Path $fx 'encSrc'; $dE = Join-Path $encSrc 'ENCDIR'; New-Item -ItemType Directory -Path $dE -Force | Out-Null
    Write-Utf8 (Join-Path $dE 'enc-visible-53.txt') "enc-visible`n"; Write-Utf8 (Join-Path $dE 'enc-other-53.txt') "enc-other`n"
    $seven = Join-Path $packagePath '7-zip\7z.exe'
    function ZipFolder([string]$archive, [string]$cwd, [string[]]$items, [string[]]$extra = @()) {
        Push-Location $cwd
        try { & $seven a -tzip @extra $archive @items | Out-Null; if ($LASTEXITCODE -ne 0) { throw "7z zip failed $archive" } } finally { Pop-Location }
    }
    ZipFolder (Join-Path $fx 'plainA.zip') $src @('DIRA')
    ZipFolder (Join-Path $fx 'plainB.zip') $srcB @('DIRB')
    Push-Location $encSrc
    try { & $seven a -t7z -mhe=on ('-p' + $archivePassword) (Join-Path $fx 'enc.7z') 'ENCDIR' | Out-Null; if ($LASTEXITCODE -ne 0) { throw '7z enc failed' } } finally { Pop-Location }
    # nested probe fixture: nestedLimit.zip -> pack/one.zip -> twoA.zip + twoB.zip -> deepA.txt / deepB.txt
    $n1 = Join-Path $fx 'n1'; New-Item -ItemType Directory -Path $n1 -Force | Out-Null; Write-Utf8 (Join-Path $n1 'deepA.txt') "deepA`n"
    $n2 = Join-Path $fx 'n2'; New-Item -ItemType Directory -Path $n2 -Force | Out-Null; Write-Utf8 (Join-Path $n2 'deepB.txt') "deepB`n"
    ZipFolder (Join-Path $fx 'twoA.zip') $n1 @('deepA.txt')
    ZipFolder (Join-Path $fx 'twoB.zip') $n2 @('deepB.txt')
    $nOne = Join-Path $fx 'n3'; New-Item -ItemType Directory -Path $nOne -Force | Out-Null
    Copy-Item (Join-Path $fx 'twoA.zip') $nOne -Force; Copy-Item (Join-Path $fx 'twoB.zip') $nOne -Force
    ZipFolder (Join-Path $fx 'one.zip') $nOne @('twoA.zip', 'twoB.zip')
    $nOuter = Join-Path $fx 'n4'; $nPack = Join-Path $nOuter 'pack'; New-Item -ItemType Directory -Path $nPack -Force | Out-Null
    Copy-Item (Join-Path $fx 'one.zip') $nPack -Force
    ZipFolder (Join-Path $fx 'nestedLimit.zip') $nOuter @('pack')
    return $fx
}

$workspaces = New-Object System.Collections.Generic.List[string]
try {
    $fx = New-FixtureDirs

    # ---------- A: only projected structure; no view dropdown and no old entries ----------
    try {
        $wsA = New-Workspace 'viewonly' @{ previewAutoProbe = '0' }
        $workspaces.Add($wsA)
        $zipA = Join-Path $wsA 'plainA.zip'; Copy-Item (Join-Path $fx 'plainA.zip') $zipA -Force
        $h = Start-Preview $wsA @($zipA)
        $null = Wait-Until { $names = @(Get-TreeNames (Get-Window (Get-PreviewWindow))); return ($names.Count -gt 0 -and -not ($names -match '正在读取')) } 25
        $w = Get-Window (Get-PreviewWindow)
        $null = Expand-TreeItem $w 'DIRA'
        $null = Wait-TreeContains 'a\.txt' 15
        Start-Sleep -Milliseconds 500
        $w = Get-Window (Get-PreviewWindow)
        $texts = @(Get-Texts $w) -join "`n"
        $tree = @(Get-TreeNames $w)
        $viewCombo = Find-Combo $w '目录视图'
        $comboNames = @(Get-ComboNames $w)
        $label = Find-ById $w 'PreviewViewLabel'
        $labelName = if ($label) { [string]$label.Current.Name } else { '' }
        $treeName = Get-TreeControlName $w
        $extractBtn = Find-Button $w '智能解压'
        $extractEnabled = if ($extractBtn) { $extractBtn.Current.IsEnabled } else { $false }
        $hasBatchButtons = [bool](Find-Button $w '全选') -and [bool](Find-Button $w '清除选择') -and [bool](Find-Button $w '解压选中')
        $search = Find-Element $w '搜索条目' 'Edit'
        $dest = Find-Element $w '目标路径' 'Edit'
        $destValue = if ($dest) { $dest.GetCurrentPattern($valuePattern).Current.Value } else { '' }
        $noOldEntry = ($null -eq $viewCombo) -and (-not ($comboNames -contains '目录视图')) -and ($labelName -eq '预计解压结构') `
            -and ($treeName -eq '预计解压结构') -and (-not ($treeName -match 'Archive contents|压缩包目录')) `
            -and ($texts -match '预计解压结构') -and (-not ($texts -match '包内目录')) -and (-not ($texts -match '上次实际结果')) `
            -and (-not ($texts -match '目录视图')) -and (-not ($texts -match '不是上次实际解压结果')) -and (-not ($texts -match '暂无上次实际解压记录'))
        $okA = $noOldEntry -and $extractEnabled -and $hasBatchButtons -and [bool]$search -and ($destValue.Length -gt 0) -and (@($tree | Where-Object { [string]$_ -match 'a\.txt' }).Count -gt 0)
        Save-WindowShot (Get-PreviewWindow) 'fix-53-viewonly' | Out-Null
        Report 'ui_only_projected_view_no_dropdown_and_no_old_entries' $okA ("comboNames=[" + ($comboNames -join ',') + "] viewCombo=$([bool]$viewCombo) label=[$labelName] treeControlName=[$treeName] tree=[" + ($tree -join ',') + "] extractEnabled=$extractEnabled batchButtons=$hasBatchButtons search=$([bool]$search) dest=[$destValue] noOldEntry=$noOldEntry texts=[" + (($texts -replace "`r?`n", ' / ')) + "]")
        Close-PreviewWindow
    } catch { try { Close-PreviewWindow } catch { }; Report 'ui_only_projected_view_no_dropdown_and_no_old_entries' $false $_.Exception.Message }

    # ---------- B: archive switch keeps projected structure, no old view/placeholder ----------
    try {
        $wsB = New-Workspace 'switch' @{ previewAutoProbe = '0' }
        $workspaces.Add($wsB)
        $zipA = Join-Path $wsB 'plainA.zip'; Copy-Item (Join-Path $fx 'plainA.zip') $zipA -Force
        $zipB = Join-Path $wsB 'plainB.zip'; Copy-Item (Join-Path $fx 'plainB.zip') $zipB -Force
        $h = Start-Preview $wsB @($zipA, $zipB)
        $null = Wait-Until { $names = @(Get-TreeNames (Get-Window (Get-PreviewWindow))); return ($names.Count -gt 0 -and -not ($names -match '正在读取|Reading')) } 25
        $w = Get-Window (Get-PreviewWindow)
        $treeA = @(Get-TreeNames $w)
        $sw = Select-ComboItemLike $w '压缩包' '*plainB.zip*'
        $null = Wait-Until {
            $w2 = Get-Window (Get-PreviewWindow)
            $sel = Get-ComboSelected $w2 '压缩包'
            $nm = @(Get-TreeNames $w2)
            return ($sel -like '*plainB.zip*') -and ($nm.Count -gt 0) -and (-not ($nm -match '正在读取|Reading'))
        } 20
        Start-Sleep -Milliseconds 500
        $w = Get-Window (Get-PreviewWindow)
        $null = Expand-TreeItem $w 'DIRB'
        $null = Wait-TreeContains 'b\.txt' 15
        Start-Sleep -Milliseconds 400
        $w = Get-Window (Get-PreviewWindow)
        $treeB = @(Get-TreeNames $w)
        $textsB = @(Get-Texts $w) -join "`n"
        $labelB = Find-ById $w 'PreviewViewLabel'
        $labelNameB = if ($labelB) { [string]$labelB.Current.Name } else { '' }
        $treeNameB = Get-TreeControlName $w
        $extractBtn = Find-Button $w '智能解压'
        $extractEnabledB = if ($extractBtn) { $extractBtn.Current.IsEnabled } else { $false }
        $okB = $sw -and ($labelNameB -eq '预计解压结构') -and ($treeNameB -eq '预计解压结构') -and (@($treeB | Where-Object { [string]$_ -match 'b\.txt' }).Count -gt 0) `
            -and $extractEnabledB -and (-not ($textsB -match '暂无上次实际解压记录')) -and (-not ($textsB -match '包内目录')) `
            -and (-not ($textsB -match '上次实际结果')) -and ($null -eq (Find-Combo $w '目录视图'))
        Save-WindowShot (Get-PreviewWindow) 'fix-53-switch-B' | Out-Null
        Report 'ui_archive_switch_keeps_projected_structure' $okB ("treeA=[" + ($treeA -join ',') + "] switched=$sw label=[$labelNameB] treeControlName=[$treeNameB] treeB=[" + ($treeB -join ',') + "] extractEnabled=$extractEnabledB")
        Close-PreviewWindow
    } catch { try { Close-PreviewWindow } catch { }; Report 'ui_archive_switch_keeps_projected_structure' $false $_.Exception.Message }

    # ---------- C: preview inner enabled and expands in projected structure ----------
    try {
        $wsC = New-Workspace 'inner' @{ previewAutoProbe = '0' }
        $workspaces.Add($wsC)
        $zipC = Join-Path $wsC 'nestedLimit.zip'; Copy-Item (Join-Path $fx 'nestedLimit.zip') $zipC -Force
        $h = Start-Preview $wsC @($zipC)
        $null = Wait-Until { $names = @(Get-TreeNames (Get-Window (Get-PreviewWindow))); return ($names.Count -gt 0 -and -not ($names -match '正在读取')) } 25
        Start-Sleep -Milliseconds 500
        $w = Get-Window (Get-PreviewWindow)
        $tree1 = @(Get-TreeNames $w)
        $sel = Select-TreeItem $w 'one\.zip'
        $btn = Find-Button $w '预览内层'
        $previewInnerEnabled = if ($btn) { $btn.Current.IsEnabled } else { $false }
        $texts = @(Get-Texts $w) -join "`n"
        $statusOk = $texts -match '可预览内层'
        $clicked = $false
        if ($previewInnerEnabled) { $btn.GetCurrentPattern($invoke).Invoke(); $clicked = $true; $null = Wait-TreeContains 'twoA\.zip' 25 }
        Start-Sleep -Milliseconds 600
        $tree2 = @(Get-TreeNames (Get-Window (Get-PreviewWindow)))
        $okC = $sel -and $previewInnerEnabled -and $statusOk -and $clicked -and (@($tree2 | Where-Object { [string]$_ -match 'two[AB]\.zip' }).Count -ge 1)
        Save-WindowShot (Get-PreviewWindow) 'fix-53-inner' | Out-Null
        Report 'ui_preview_inner_enabled_in_projected_structure' $okC ("tree1=[" + ($tree1 -join ',') + "] selected=$sel previewInner=$previewInnerEnabled statusOk=$statusOk clicked=$clicked tree2=[" + ($tree2 -join ',') + "]")
        Close-PreviewWindow
    } catch { try { Close-PreviewWindow } catch { }; Report 'ui_preview_inner_enabled_in_projected_structure' $false $_.Exception.Message }

    # ---------- D: select all / extract selected / single file buttons on projected structure ----------
    try {
        $wsD = New-Workspace 'batch' @{ previewAutoProbe = '0' }
        $workspaces.Add($wsD)
        $zipD = Join-Path $wsD 'plainA.zip'; Copy-Item (Join-Path $fx 'plainA.zip') $zipD -Force
        $h = Start-Preview $wsD @($zipD)
        $null = Wait-Until { $names = @(Get-TreeNames (Get-Window (Get-PreviewWindow))); return ($names.Count -gt 0 -and -not ($names -match '正在读取')) } 25
        Start-Sleep -Milliseconds 500
        $w = Get-Window (Get-PreviewWindow)
        $null = Expand-TreeItem $w 'DIRA'
        $null = Wait-TreeContains 'a\.txt' 15
        Start-Sleep -Milliseconds 500
        $w = Get-Window (Get-PreviewWindow)
        $selectAll = Find-Button $w '全选'
        $selectAllEnabled = if ($selectAll) { $selectAll.Current.IsEnabled } else { $false }
        $checkable = @($w.FindAll($types::Descendants, [Windows.Automation.PropertyCondition]::new($uia::ControlTypeProperty, [Windows.Automation.ControlType]::CheckBox)))
        if ($selectAll -and $selectAllEnabled) { $selectAll.GetCurrentPattern($invoke).Invoke() }
        Start-Sleep -Milliseconds 500
        $w = Get-Window (Get-PreviewWindow)
        $extractChecked = Find-Button $w '解压选中 (2)'
        $extractChecked2 = Find-Button $w '解压选中'
        $batchCountOk = [bool]$extractChecked -or ($extractChecked2 -and $extractChecked2.Current.Name -match '2')
        $clearBtn = Find-Button $w '清除选择'
        if ($clearBtn) { $clearBtn.GetCurrentPattern($invoke).Invoke() }
        Start-Sleep -Milliseconds 500
        $w = Get-Window (Get-PreviewWindow)
        $afterClear = Find-Button $w '解压选中'
        $clearOk = if ($afterClear) { -not $afterClear.Current.IsEnabled } else { $true }
        $selFile = Select-TreeItem $w 'a\.txt'
        Start-Sleep -Milliseconds 400
        $w = Get-Window (Get-PreviewWindow)
        $extractFile = Find-Button $w '解压此文件'
        $openFile = Find-Button $w '直接打开'
        $singleEnabled = ($extractFile -and $extractFile.Current.IsEnabled) -and ($openFile -and $openFile.Current.IsEnabled)
        $textsD = @(Get-Texts $w) -join "`n"
        $statusOk = $textsD -match '已选择：a\.txt'
        $okD = $selectAllEnabled -and ($checkable.Count -ge 2) -and $batchCountOk -and $clearOk -and $selFile -and $singleEnabled -and $statusOk
        Save-WindowShot (Get-PreviewWindow) 'fix-53-batch' | Out-Null
        Report 'ui_select_all_extract_selected_and_single_file_actions' $okD ("selectAllEnabled=$selectAllEnabled checkboxes=$($checkable.Count) batchCountOk=$batchCountOk clearOk=$clearOk selFile=$selFile singleEnabled=$singleEnabled statusOk=$statusOk")
        Close-PreviewWindow
    } catch { try { Close-PreviewWindow } catch { }; Report 'ui_select_all_extract_selected_and_single_file_actions' $false $_.Exception.Message }

    # ---------- E: encrypted extract writes no result cache; preview has no plaintext cache ----------
    try {
        $wsE = New-Workspace 'encrypted' @{ previewAutoProbe = '0'; previewCache = '1' }
        $workspaces.Add($wsE)
        $zipE = Join-Path $wsE 'enc.7z'; Copy-Item (Join-Path $fx 'enc.7z') $zipE -Force
        $outE = Join-Path $wsE 'out'; New-Item -ItemType Directory -Path $outE -Force | Out-Null
        $resE = Join-Path $wsE 'x.json'
        $xr = Invoke-Exe (Join-Path $wsE 'SmartZip.exe') @('x', '--notify=off', '--open-folder=off', '--mojibake=off', '--layout=direct',
            ('--password=' + $archivePassword), ('--output=' + $outE), ('--result=' + $resE), $zipE) $wsE 90000
        $extractedOk = (Test-Path -LiteralPath (Join-Path $outE 'ENCDIR\enc-visible-53.txt'))
        $cachesAfterExtract = @(Get-CacheFiles $wsE)
        $h = Start-Preview $wsE @($zipE)
        $passwordOk = $false
        $null = Wait-Until {
            $dlg = Find-DialogByTitle 'SmartZip - 输入压缩包密码' 0
            if ($dlg) {
                Set-DialogPassword $dlg $archivePassword
                Start-Sleep -Milliseconds 200
                Click-Button $dlg '确定' | Out-Null
                $script:passwordOk = $true
                return $true
            }
            $w = Get-Window (Get-PreviewWindow)
            if ($w) {
                $nm = @(Get-TreeNames $w)
                if (@($nm | Where-Object { [string]$_ -match 'ENCDIR' }).Count -gt 0) { $script:passwordOk = $true; return $true }
            }
            return $false
        } 30
        $passwordOk = [bool]$script:passwordOk
        $null = Wait-TreeContains 'ENCDIR' 30
        Start-Sleep -Milliseconds 1200
        $wE = Get-Window (Get-PreviewWindow)
        $treeE = @(Get-TreeNames $wE)
        $textsE = @(Get-Texts $wE) -join "`n"
        $labelE = Find-ById $wE 'PreviewViewLabel'
        $labelNameE = if ($labelE) { [string]$labelE.Current.Name } else { '' }
        $cacheFiles = @(Get-CacheFiles $wsE)
        $tokens = @('enc.7z', 'ENCDIR', 'enc-visible-53.txt', 'enc-other-53.txt', $archivePassword)
        $scan = Scan-PreviewCache $wsE $tokens
        $okE = $xr.Code -eq 0 -and $extractedOk -and ($cachesAfterExtract.Count -eq 0) -and $passwordOk -and (@($treeE | Where-Object { [string]$_ -match 'ENCDIR' }).Count -gt 0) `
            -and ($cacheFiles.Count -eq 0) -and ($scan.Hits.Count -eq 0) -and ($labelNameE -eq '预计解压结构') `
            -and (-not ($textsE -match '包内目录')) -and (-not ($textsE -match '上次实际结果'))
        Save-WindowShot (Get-PreviewWindow) 'fix-53-encrypted' | Out-Null
        Report 'ui_encrypted_no_result_cache_and_no_plaintext_preview_cache' $okE ("exit=$($xr.Code) extracted=$extractedOk cachesAfterExtract=$($cachesAfterExtract.Count) passwordDialog=$passwordOk tree=[" + ($treeE -join ',') + "] cacheFiles=$($cacheFiles.Count) diskHits=[" + ($scan.Hits -join ',') + "] label=[$labelNameE]")
        Close-PreviewWindow
    } catch { try { Close-PreviewWindow } catch { }; Report 'ui_encrypted_no_result_cache_and_no_plaintext_preview_cache' $false $_.Exception.Message }

    # ---------- F: English preview (no probe and with probe) has no untranslated Chinese ----------
    try {
        $wsF = New-Workspace 'english' @{ previewAutoProbe = '0'; language = 'en'; appearance = 'light' }
        $workspaces.Add($wsF)
        $zipF = Join-Path $wsF 'plainA.zip'; Copy-Item (Join-Path $fx 'plainA.zip') $zipF -Force
        $h = Start-Preview $wsF @($zipF)
        $null = Wait-Until { $names = @(Get-TreeNames (Get-Window (Get-PreviewWindow))); return ($names.Count -gt 0 -and -not ($names -match 'Reading')) } 25
        Start-Sleep -Milliseconds 1200
        $wF = Get-Window (Get-PreviewWindow)
        $labelF = Find-ById $wF 'PreviewViewLabel'
        $labelNameF = if ($labelF) { [string]$labelF.Current.Name } else { '' }
        $treeNameF = Get-TreeControlName $wF
        $uiStrings = @(Get-AllUiStrings)
        $cjk = @($uiStrings | Where-Object { $_ -match '[\u4e00-\u9fff]' })
        $oldCombo = Find-Combo $wF 'Directory view'
        $comboNamesF = @(Get-ComboNames $wF)
        $textsF = @(Get-Texts $wF)
        $okF = ($cjk.Count -eq 0) -and ($labelNameF -eq 'Planned extraction structure') -and ($treeNameF -eq 'Planned extraction structure') `
            -and (-not ($treeNameF -match 'Archive contents|压缩包目录')) -and (-not $oldCombo) `
            -and (-not ($comboNamesF -contains 'Directory view')) -and (-not ($textsF -match '^(Archive contents|Last actual result)$'))
        Save-WindowShot (Get-PreviewWindow) 'fix-53-english-preview' | Out-Null
        Report 'ui_english_preview_has_no_untranslated_chinese' $okF ("cjkCount=$($cjk.Count) label=[$labelNameF] treeControlName=[$treeNameF] comboNames=[" + ($comboNamesF -join ',') + "] samples=[" + (($cjk | Select-Object -First 16) -join ' | ') + "] texts=[" + (($textsF -join ' / ')) + "]")
        Close-PreviewWindow
    } catch { try { Close-PreviewWindow } catch { }; Report 'ui_english_preview_has_no_untranslated_chinese' $false $_.Exception.Message }
    try {
        $wsF2 = New-Workspace 'english-probe' @{ previewAutoProbe = '1'; language = 'en'; appearance = 'light'; nesting = '1'; nestingMuilt = '1'; embeddedAuto = '1' }
        $workspaces.Add($wsF2)
        $zipF2 = Join-Path $wsF2 'nestedLimit.zip'; Copy-Item (Join-Path $fx 'nestedLimit.zip') $zipF2 -Force
        $h = Start-Preview $wsF2 @($zipF2)
        $null = Wait-Until { $names = @(Get-TreeNames (Get-Window (Get-PreviewWindow))); return ($names.Count -gt 0 -and -not ($names -match 'Reading')) } 25
        Start-Sleep -Milliseconds 3500
        $uiStrings2 = @(Get-AllUiStrings)
        $cjk2 = @($uiStrings2 | Where-Object { $_ -match '[\u4e00-\u9fff]' })
        Save-WindowShot (Get-PreviewWindow) 'fix-53-english-preview-probe' | Out-Null
        Report 'ui_english_preview_probe_has_no_untranslated_chinese' ($cjk2.Count -eq 0) ("cjkCount=$($cjk2.Count) samples=[" + (($cjk2 | Select-Object -First 16) -join ' | ') + "]")
        Close-PreviewWindow
    } catch { try { Close-PreviewWindow } catch { }; Report 'ui_english_preview_probe_has_no_untranslated_chinese' $false $_.Exception.Message }

    # ---------- G: partial tree not cached; probe settings invalidate cache; t2 reused next open ----------
    try {
        $wsG = New-Workspace 'nestedcache' @{ previewMaxNested = '1'; previewAutoProbe = '1'; nesting = '1'; nestingMuilt = '1'; embeddedAuto = '1' }
        $workspaces.Add($wsG)
        $zipG = Join-Path $wsG 'nestedLimit.zip'; Copy-Item (Join-Path $fx 'nestedLimit.zip') $zipG -Force
        $h = Start-Preview $wsG @($zipG)
        $null = Wait-Until { $texts = @(Get-Texts (Get-Window (Get-PreviewWindow))) -join "`n"; return ($texts -match '超过嵌套上限|未完全检查|未完全展开') } 30
        Start-Sleep -Milliseconds 900
        $wG = Get-Window (Get-PreviewWindow)
        $treeG1 = @(Get-TreeNames $wG)
        $textsG1 = @(Get-Texts $wG) -join "`n"
        $t2G1 = @(Get-CacheFiles $wsG | Where-Object { ([IO.File]::ReadAllText($_.FullName, [Text.Encoding]::UTF8)) -like 't2*' })
        $limitNotice = $textsG1 -match '超过嵌套上限'
        $partialNotCached = ($t2G1.Count -eq 0)
        Save-WindowShot (Get-PreviewWindow) 'fix-53-limit1' | Out-Null
        Close-PreviewWindow
        $iniPath = Join-Path $wsG 'SmartZip.ini'
        $iniText = [IO.File]::ReadAllText($iniPath, [Text.Encoding]::UTF8)
        $iniText = $iniText -replace 'previewMaxNested=1', 'previewMaxNested=30'
        Write-Utf8 $iniPath $iniText
        $h = Start-Preview $wsG @($zipG)
        $t2Text2 = ''
        $null = Wait-Until {
            $t2 = @(Get-CacheFiles $wsG | Where-Object { ([IO.File]::ReadAllText($_.FullName, [Text.Encoding]::UTF8)) -like 't2*' } | Select-Object -First 1)
            if ($t2.Count -gt 0) { $script:t2Text2 = [IO.File]::ReadAllText($t2[0].FullName, [Text.Encoding]::UTF8) }
            return ($script:t2Text2 -match 'previewMaxNested=30') -and ($script:t2Text2 -match 'deepA\.txt') -and ($script:t2Text2 -match 'deepB\.txt')
        } 35
        Start-Sleep -Milliseconds 1000
        $wG2 = Get-Window (Get-PreviewWindow)
        $treeG2 = @(Get-TreeNames $wG2)
        $t2After = @(Get-CacheFiles $wsG | Where-Object { ([IO.File]::ReadAllText($_.FullName, [Text.Encoding]::UTF8)) -like 't2*' } | Select-Object -First 1)
        $t2Text2 = if ($t2After.Count -gt 0) { [IO.File]::ReadAllText($t2After[0].FullName, [Text.Encoding]::UTF8) } else { '' }
        $hasDeep2 = @($treeG2 | Where-Object { [string]$_ -match 'deep[AB]\.txt' }).Count -gt 0
        $nNodes2 = ([regex]::Matches($t2Text2, '(?m)^N\t')).Count
        $headerHasLimits = $t2Text2 -match 'previewMaxNested=30' -and $t2Text2 -match 'previewMaxProbeCandidates=' -and $t2Text2 -match 'previewMaxEmbeddedProbes=' -and $t2Text2 -match 'previewMaxTreeCacheNodes=' -and $t2Text2 -match '(?m)^view=1\r?$'
        $expectedOk = $limitNotice -and $partialNotCached -and ($t2Text2 -match 'deepA\.txt') -and ($t2Text2 -match 'deepB\.txt') -and $headerHasLimits -and ($nNodes2 -ge 3)
        Save-WindowShot (Get-PreviewWindow) 'fix-53-after-limit30' | Out-Null
        Report 'ui_tree_cache_invalidates_on_probe_limit_change_and_skips_partial' $expectedOk ("limitNotice=$limitNotice partialNotCached=$partialNotCached t2Limit1Count=$($t2G1.Count) headerHasLimitFields=$headerHasLimits nNodesLimit30=$nNodes2 tree1=[" + ($treeG1 -join ',') + "] tree2HasDeep=$hasDeep2 tree2=[" + ($treeG2 -join ',') + "]")
        Close-PreviewWindow
        # 同配置重开应命中 t2 缓存，直接显示展开树与「来自预览缓存」。
        $h = Start-Preview $wsG @($zipG)
        $null = Wait-Until {
            $texts = @(Get-Texts (Get-Window (Get-PreviewWindow))) -join "`n"
            $names = @(Get-TreeNames (Get-Window (Get-PreviewWindow)))
            return ($texts -match '来自预览缓存') -and (@($names | Where-Object { [string]$_ -match 'deepA\.txt' }).Count -gt 0)
        } 30
        Start-Sleep -Milliseconds 500
        $wG3 = Get-Window (Get-PreviewWindow)
        $textsG3 = @(Get-Texts $wG3) -join "`n"
        $treeG3 = @(Get-TreeNames $wG3)
        $cacheHit = ($textsG3 -match '来自预览缓存') -and (@($treeG3 | Where-Object { [string]$_ -match 'deepA\.txt' }).Count -gt 0)
        Report 'ui_tree_cache_reused_on_reopen' $cacheHit ("cacheHit=$cacheHit tree=[" + ($treeG3 -join ',') + "]")
        Close-PreviewWindow
    } catch { try { Close-PreviewWindow } catch { }; Report 'ui_tree_cache_invalidates_on_probe_limit_change_and_skips_partial' $false $_.Exception.Message }

    # ---------- H: multi-volume stale preview cache invalidated when second volume changes ----------
    try {
        $wsH = New-Workspace 'splitcache' @{ previewAutoProbe = '1'; partSkip = '0' }
        $workspaces.Add($wsH)
        $srcH = Join-Path $wsH 'src'; New-Item -ItemType Directory -Path $srcH -Force | Out-Null
        $bytesH = New-Object byte[] 200000; (New-Object Random 77).NextBytes($bytesH)
        [IO.File]::WriteAllBytes((Join-Path $srcH 'payload.bin'), $bytesH)
        $sevenH = Join-Path $wsH '7-zip\7z.exe'
        Push-Location $srcH
        try { & $sevenH a -t7z -v90k (Join-Path $wsH 'splitvol.7z') 'payload.bin' | Out-Null } finally { Pop-Location }
        $vol1 = Join-Path $wsH 'splitvol.7z.001'; $vol2 = Join-Path $wsH 'splitvol.7z.002'
        $h = Start-Preview $wsH @($vol1)
        $null = Wait-TreeContains 'payload\.bin' 25
        Start-Sleep -Milliseconds 1200
        $treeH1 = @(Get-TreeNames (Get-Window (Get-PreviewWindow)))
        Save-WindowShot (Get-PreviewWindow) 'fix-53-split-before' | Out-Null
        Close-PreviewWindow
        $v1Before = (Get-Item -LiteralPath $vol1).LastWriteTimeUtc; $v1LenBefore = (Get-Item -LiteralPath $vol1).Length
        Move-Item -LiteralPath $vol2 -Destination ($vol2 + '.bak') -Force
        $h = Start-Preview $wsH @($vol1)
        $null = Wait-Until {
            $texts = @(Get-Texts (Get-Window (Get-PreviewWindow))) -join "`n"
            $names = @(Get-TreeNames (Get-Window (Get-PreviewWindow)))
            return (($texts -match '无法预览|不完整|无法读取') -or (@($names | Where-Object { [string]$_ -match 'payload\.bin' }).Count -eq 0 -and $texts.Length -gt 0 -and -not ($texts -match '正在读取|Reading')))
        } 25
        Start-Sleep -Milliseconds 1200
        $wH = Get-Window (Get-PreviewWindow)
        $treeH2 = @(Get-TreeNames $wH)
        $textsH2 = @(Get-Texts $wH) -join "`n"
        $cachedH = $textsH2 -match '来自预览缓存'
        $payloadShown = @($treeH2 | Where-Object { [string]$_ -match 'payload\.bin' }).Count -gt 0
        Save-WindowShot (Get-PreviewWindow) 'fix-53-split-after-remove-vol2' | Out-Null
        $okH = (-not ($cachedH -and $payloadShown)) -and (-not $payloadShown) -and ($textsH2 -match '无法预览|不完整')
        Report 'ui_multivolume_cache_invalidated_when_second_volume_changes' $okH ("vol1Untouched=" + (((Get-Item -LiteralPath $vol1).LastWriteTimeUtc -eq $v1Before) -and ((Get-Item -LiteralPath $vol1).Length -eq $v1LenBefore)) + " cachedNoticeAfterVol2Removed=$cachedH payloadStillShown=$payloadShown treeBefore=[" + ($treeH1 -join ',') + "] treeAfter=[" + ($treeH2 -join ',') + "] texts=[" + (($textsH2 -replace "`r?`n", ' / ')) + "]")
        Close-PreviewWindow
    } catch { try { Close-PreviewWindow } catch { }; Report 'ui_multivolume_cache_invalidated_when_second_volume_changes' $false $_.Exception.Message }

    $realCacheAfter = if (Test-Path -LiteralPath $script:realCacheDir) { @(Get-ChildItem -LiteralPath $script:realCacheDir -File -ErrorAction SilentlyContinue).Count } else { 0 }
    Log ("OBS|real_preview_cache_untouched|before=$($script:realCacheBefore) after=$realCacheAfter")
} catch {
    Report 'audit_ui_unexpected_error' $false $_.Exception.Message
} finally {
    foreach ($ws in $workspaces) { try { Stop-Workspace $ws } catch { } }
    try {
        [IO.File]::WriteAllText((Join-Path $OutDir 'summary.log'), ((Get-Content -LiteralPath $logPath -ErrorAction SilentlyContinue) -join "`r`n") + "`r`n", (New-Object System.Text.UTF8Encoding($false)))
    } catch { }
}
if ($script:failed -gt 0) { exit 1 }
exit 0
