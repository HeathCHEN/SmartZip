# SmartZip 4.15.52 preview/cache/actual-result 12 项修复回归（VM SmartZipTest11 交互桌面，仅合成夹具；隔离 LOCALAPPDATA/TEMP）。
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
$AutoHotkey = Join-Path $PSScriptRoot 'AutoHotkey64.exe'
$helperScript = Join-Path $PSScriptRoot 'test-result-cache-vault.ahk'
if (!$OutDir) { $OutDir = Join-Path ([IO.Path]::GetTempPath()) ('sz-preview-cache-fixes-ui-' + [guid]::NewGuid().ToString('N')) }
$OutDir = [IO.Path]::GetFullPath($OutDir)
New-Item -ItemType Directory -Path $OutDir -Force | Out-Null
$shots = Join-Path $OutDir 'shots'
New-Item -ItemType Directory -Path $shots -Force | Out-Null
$logPath = Join-Path $OutDir 'harness.log'
$script:failed = 0
# Reusable UI automation helpers (derived from tools/test-result-cache-vault-ui.ps1, audit 4.15.51)
# Expects $OutDir/$shots/$logPath/$AutoHotkey/$helperScript/$script:failed to be set by caller.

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
function Invoke-Ahk([string[]]$ahkArgs, [int]$timeoutMs = 60000) {
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $AutoHotkey
    $psi.WorkingDirectory = $PSScriptRoot
    $psi.Arguments = (@('/ErrorStdOut', $helperScript) + $ahkArgs | ForEach-Object { Quote-Arg $_ }) -join ' '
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
function Get-PreviewWindow { return [Em51]::FindExact('SmartZip - 解压前预览') }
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
function Dialog-WindowHandle([string]$title) { return [Em51]::FindExact($title) }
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
function Wait-TreeContains([string]$ws, [string]$pattern, [int]$seconds = 60, [bool]$forbidDialog = $false, [string]$dialogTitle = '') {
    $until = (Get-Date).AddSeconds($seconds)
    $last = @()
    do {
        Assert-NoAhkError
        if ($forbidDialog -and $dialogTitle -ne '') {
            $d = Find-DialogByTitle $dialogTitle 0
            if ($d) { throw ('unexpected dialog: ' + $dialogTitle) }
        }
        $w = Get-Window (Get-PreviewWindow)
        if ($w) {
            $last = @(Get-TreeNames $w)
            foreach ($n in $last) { if ([string]$n -match $pattern) { return $last } }
        }
        Start-Sleep -Milliseconds 150
    } while ((Get-Date) -lt $until)
    return $last
}
function New-Workspace([string]$name) {
    Clear-Clipboard
    $ws = Join-Path $OutDir ('ws-' + $name)
    if (Test-Path -LiteralPath $ws) { Remove-Item -LiteralPath $ws -Recurse -Force }
    foreach ($d in @($ws, (Join-Path $ws 'AppData'), (Join-Path $ws 'Temp'))) { New-Item -ItemType Directory -Path $d -Force | Out-Null }
    foreach ($f in @('SmartZip.exe', 'SmartZip.Settings.exe', 'tar.exe', 'ico.ico')) {
        $s = Join-Path $packagePath $f
        if (Test-Path -LiteralPath $s) { Copy-Item -LiteralPath $s (Join-Path $ws $f) -Force }
    }
    foreach ($d in @('7-zip')) {
        $s = Join-Path $packagePath $d
        if (Test-Path -LiteralPath $s) { Copy-Item -LiteralPath $s (Join-Path $ws $d) -Recurse -Force }
    }
    $env:LOCALAPPDATA = Join-Path $ws 'AppData'
    $env:TEMP = Join-Path $ws 'Temp'; $env:TMP = $env:TEMP
    return $ws
}
function Write-WorkspaceIni([string]$ws, [string]$vaultFile) {
    $lines = @(
        '[set]',
        ('zipDir=' + (Join-Path $ws '7-zip')),
        'nesting=1', 'nestingMuilt=1', 'partSkip=1', 'autoUpdate=0', 'resultNotify=0',
        'openFolderAfter=0', 'cmdLog=0', 'logLevel=0', 'appearance=light', 'embeddedAuto=1',
        'previewCache=1', 'previewCacheMaxFiles=200', 'previewCacheMaxMB=200', 'previewCacheMaxDays=30',
        'winrarFallback=0', 'bsdtarFallback=1',
        ('bsdtarExe=' + (Join-Path $ws 'tar.exe')),
        ('icon=' + (Join-Path $ws 'ico.ico')),
        '[menu]', 'unZipName=智能解压', '[renameExt]',
        '[ext]', '1=zip', '2=rar', '3=7z', '4=001', '5=cab', '6=bz2', '7=gz', '8=gzip', '9=tar',
        '[extExp]', '1=^\d+$', '2=zi', '3=7', '4=z',
        '[unZipCheckError]', '1=Wrong password<--->1',
        '[unZipCheckSuccess]', '1=Everything is Ok<--->1'
    )
    if ($vaultFile) {
        $text = ($lines -join "`r`n") + "`r`n`r`n" + [IO.File]::ReadAllText($vaultFile, [Text.Encoding]::UTF8)
        Write-Utf8 (Join-Path $ws 'SmartZip.ini') $text
    } else {
        Write-Utf8 (Join-Path $ws 'SmartZip.ini') (($lines -join "`r`n") + "`r`n")
    }
}
function Start-Preview([string]$ws, [string]$archive) {
    $exe = Join-Path $ws 'SmartZip.exe'
    Start-Process -FilePath $exe -WorkingDirectory $ws -ArgumentList @('preview', ('"' + $archive + '"')) | Out-Null
    $h = Wait-Preview 45
    if ($h -eq [IntPtr]::Zero) { throw 'preview window did not appear' }
    Place-Window $h
    return $h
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
function Get-PreviewCacheFiles([string]$ws) {
    $dir = Join-Path $ws 'AppData\SmartZip\PreviewCache'
    if (!(Test-Path -LiteralPath $dir)) { return @() }
    return @(Get-ChildItem -LiteralPath $dir -File -Filter 'preview_*.cache' -ErrorAction SilentlyContinue)
}
function Scan-PreviewCache([string]$ws, [string[]]$tokens) {
    $files = @(Get-PreviewCacheFiles $ws)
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
function Wait-TextLike([string]$ws, [string]$pattern, [int]$seconds = 25) {
    $until = (Get-Date).AddSeconds($seconds)
    $last = ''
    do {
        Assert-NoAhkError
        $w = Get-Window (Get-PreviewWindow)
        if ($w) {
            $last = (@(Get-Texts $w) -join "`n")
            if ($last -match $pattern) { return $last }
        }
        Start-Sleep -Milliseconds 150
    } while ((Get-Date) -lt $until)
    return $last
}
function Write-ResultCache([string]$sourceArchive, [string]$master, [string]$mode, [string]$fileToken, [string]$vaultFile) {
    $entriesFile = Join-Path $OutDir ('entries-' + [guid]::NewGuid().ToString('N') + '.txt')
    Write-Utf8 $entriesFile ("F`t" + $fileToken + "`t1234`nF`tsecond-cache-only-51.txt`t99`n")
    $r = Invoke-Ahk @('write-result-cache', $sourceArchive, $master, $mode, $entriesFile, $vaultFile)
    if ($r.Code -ne 0 -or $r.Out -notmatch 'RESULT_CACHE\|') { throw ('write-result-cache failed: ' + $r.Out + $r.Err) }
    $m = [regex]::Match($r.Out, 'RESULT_CACHE\|([^|\r\n]+)\|')
    return $m.Groups[1].Value.Trim()
}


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
function Select-ComboItem($window, [string]$name, [string]$itemName) {
    $combo = Find-Combo $window $name
    if (!$combo) { throw "combo not found: $name" }
    $hwnd = [IntPtr]$window.Current.NativeWindowHandle
    for ($attempt = 0; $attempt -lt 3; $attempt++) {
        try {
            $ec = $combo.GetCurrentPattern($expandPattern)
            if ($ec.Current.ExpandCollapseState -eq [Windows.Automation.ExpandCollapseState]::Collapsed) { $ec.Expand() }
            Start-Sleep -Milliseconds 200
            $cond = [Windows.Automation.AndCondition]::new(
                [Windows.Automation.PropertyCondition]::new($uia::NameProperty, $itemName),
                [Windows.Automation.PropertyCondition]::new($uia::ControlTypeProperty, [Windows.Automation.ControlType]::ListItem))
            $item = $uia::RootElement.FindFirst($types::Descendants, $cond)
            if ($item) {
                $item.GetCurrentPattern($selectionPattern).Select()
                Start-Sleep -Milliseconds 250
                return $true
            }
            try { $ec.Collapse() } catch { }
        } catch { }
        # fallback: keyboard selection
        try {
            [void][Em51]::SetForegroundWindow($hwnd)
            $combo.SetFocus()
            if ($combo.GetCurrentPattern($expandPattern).Current.ExpandCollapseState -eq [Windows.Automation.ExpandCollapseState]::Collapsed) { $combo.GetCurrentPattern($expandPattern).Expand() }
            Start-Sleep -Milliseconds 150
            [Windows.Forms.SendKeys]::SendWait('{HOME}')
            $target = 0
            if ($itemName -eq '包内目录') { $target = 1 } elseif ($itemName -eq '上次实际结果') { $target = 2 }
            for ($i = 0; $i -lt $target; $i++) { [Windows.Forms.SendKeys]::SendWait('{DOWN}') }
            [Windows.Forms.SendKeys]::SendWait('{ENTER}')
            Start-Sleep -Milliseconds 300
            if ((Get-ComboSelected $window $name) -eq $itemName) { return $true }
        } catch { }
    }
    return $false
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
function Wait-Until([scriptblock]$probe, [int]$seconds = 30) {
    $until = (Get-Date).AddSeconds($seconds)
    while ((Get-Date) -lt $until) {
        try { if (& $probe) { return $true } } catch { }
        Start-Sleep -Milliseconds 150
    }
    try { return [bool](& $probe) } catch { return $false }
}
function Get-PreviewTexts() {
    $w = Get-Window (Get-PreviewWindow)
    if (!$w) { return @() }
    return @(Get-Texts $w)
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
function Get-CacheFiles([string]$ws) { return @(Get-PreviewCacheFiles $ws) }
function Write-ResultCacheFor([string]$ws, [string]$sourceArchive, [string]$master, [string]$mode, [string]$fileToken, [string]$vaultFile) {
    $entriesFile = Join-Path $script:workRoot ('entries-' + [guid]::NewGuid().ToString('N') + '.txt')
    Write-Utf8 $entriesFile ("F`t" + $fileToken + "`t1234`nD`tROTATION_DIR_51`nF`tROTATION_DIR_51\\inner-51.txt`t77`n")
    $r = Invoke-Ahk @('write-result-cache', $sourceArchive, $master, $mode, $entriesFile, $vaultFile)
    if ($r.Code -ne 0 -or $r.Out -notmatch 'RESULT_CACHE\|') { throw ('write-result-cache failed: ' + $r.Out + $r.Err) }
    $m = [regex]::Match($r.Out, 'RESULT_CACHE\|([^|\r\n]+)\|')
    return $m.Groups[1].Value.Trim()
}
function Close-Dialog($dialog) { try { Click-Button $dialog '取消' | Out-Null } catch { } }
function Get-TopNames([string]$dir) {
    $res = @()
    Get-ChildItem -LiteralPath $dir -Force | ForEach-Object { if ($_.PSIsContainer) { $res += ($_.Name + '\') } else { $res += $_.Name } }
    return @($res | Sort-Object)
}
function New-FixtureDirs() {
    $fx = Join-Path $script:workRoot 'fixtures'
    $src = Join-Path $fx 'plainA'; $d = Join-Path $src 'DIRA'; New-Item -ItemType Directory -Path $d -Force | Out-Null
    Write-Utf8 (Join-Path $d 'a.txt') "a`n"; Write-Utf8 (Join-Path $d 'a2.txt') "a2`n"
    $srcB = Join-Path $fx 'plainB'; $dB = Join-Path $srcB 'DIRB'; New-Item -ItemType Directory -Path $dB -Force | Out-Null
    Write-Utf8 (Join-Path $dB 'b.txt') "b`n"
    $srcS = Join-Path $fx 'singleFolder'; $dS = Join-Path $srcS 'pack'; New-Item -ItemType Directory -Path $dS -Force | Out-Null
    Write-Utf8 (Join-Path $dS 'only.txt') "only`n"
    $encSrc = Join-Path $fx 'encSrc'; $dE = Join-Path $encSrc 'ENCDIR'; New-Item -ItemType Directory -Path $dE -Force | Out-Null
    Write-Utf8 (Join-Path $dE 'enc-visible-51.txt') "enc-visible`n"; Write-Utf8 (Join-Path $dE 'enc-other-51.txt') "enc-other`n"
    $seven = Join-Path $Package '7-zip\7z.exe'
    function ZipFolder([string]$archive, [string]$cwd, [string[]]$items, [string[]]$extra = @()) {
        Push-Location $cwd
        try { & $seven a -tzip @extra $archive @items | Out-Null; if ($LASTEXITCODE -ne 0) { throw "7z zip failed $archive" } } finally { Pop-Location }
    }
    ZipFolder (Join-Path $fx 'plainA.zip') $src @('DIRA')
    ZipFolder (Join-Path $fx 'plainB.zip') $srcB @('DIRB')
    ZipFolder (Join-Path $fx 'singleFolder.zip') $srcS @('pack')
    Push-Location $encSrc
    try { & $seven a -t7z -mhe=on ('-p' + $script:archivePassword) (Join-Path $fx 'enc.7z') 'ENCDIR' | Out-Null; if ($LASTEXITCODE -ne 0) { throw '7z enc failed' } } finally { Pop-Location }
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
function Write-WorkspaceIni([string]$ws, [string]$vaultFile, [hashtable]$extra = @{}) {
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
    $lines += @('[menu]', 'unZipName=智能解压', '[renameExt]', '[ext]', '1=zip', '2=rar', '3=7z', '4=001', '5=cab', '6=bz2', '7=gz', '8=gzip', '9=tar',
        '[extExp]', '1=^\d+$', '2=zi', '3=7', '4=z', '[unZipCheckError]', '1=Wrong password<--->1', '[unZipCheckSuccess]', '1=Everything is Ok<--->1')
    $text = ($lines -join "`r`n") + "`r`n"
    if ($vaultFile) { $text += "`r`n" + [IO.File]::ReadAllText($vaultFile, [Text.Encoding]::UTF8) }
    Write-Utf8 (Join-Path $ws 'SmartZip.ini') $text
}
function New-AuditWorkspace([string]$name, [string]$vaultFile, [hashtable]$extra = @{}) {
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
    Write-WorkspaceIni $ws $vaultFile $extra
    $env:LOCALAPPDATA = Join-Path $ws 'AppData'
    $env:TEMP = Join-Path $ws 'Temp'; $env:TMP = $env:TEMP
    return $ws
}

$script:workRoot = Join-Path $OutDir 'work'
if (Test-Path -LiteralPath $script:workRoot) { Remove-Item -LiteralPath $script:workRoot -Recurse -Force -ErrorAction SilentlyContinue }
New-Item -ItemType Directory -Path $script:workRoot -Force | Out-Null
function Select-ArchiveIndex($window, [string]$name, [int]$index) {
    $combo = Find-Combo $window $name
    if (!$combo) { return $false }
    $hwnd = [IntPtr]$window.Current.NativeWindowHandle
    for ($attempt = 0; $attempt -lt 3; $attempt++) {
        try {
            [void][Em51]::SetForegroundWindow($hwnd)
            $combo.SetFocus()
            Start-Sleep -Milliseconds 120
            try { $combo.GetCurrentPattern($expandPattern).Expand(); Start-Sleep -Milliseconds 150 } catch { }
            [Windows.Forms.SendKeys]::SendWait('{HOME}')
            for ($i = 0; $i -lt $index; $i++) { [Windows.Forms.SendKeys]::SendWait('{DOWN}') }
            [Windows.Forms.SendKeys]::SendWait('{ENTER}')
            Start-Sleep -Milliseconds 500
            $sel = $combo.GetCurrentPattern([Windows.Automation.SelectionPattern]::Pattern).Current.GetSelection()
            if ($sel -and $sel.Length -gt 0 -and [string]$sel[0].Current.Name -like 'plainB.zip*') { return $true }
            if ($sel -and $sel.Length -gt 0 -and [string]$sel[0].Current.Name -like '*plainB*') { return $true }
        } catch { }
        Start-Sleep -Milliseconds 300
    }
    return $false
}

# 英文模式窗口标题也会被翻译，预览窗口查找兼容中英文标题。
function Get-PreviewWindow {
    $h = [Em51]::FindExact('SmartZip - 解压前预览')
    if ($h -ne [IntPtr]::Zero) { return $h }
    return [Em51]::FindExact('SmartZip - Preview before extraction')
}

$archivePassword = 'AuditPass52!'
$master = 'AuditMaster52!'
$newMaster = 'AuditNewMaster52!'
$secretToken = 'AUDIT_R2_TOKEN_52.txt'
$vaultFiles = New-Object System.Collections.Generic.List[string]
$workspaces = New-Object System.Collections.Generic.List[string]
try {
    $fx = New-FixtureDirs
    $vaultAsk = Join-Path $fx 'vault-ask.section'
    $vaultRestart = Join-Path $fx 'vault-restart.section'
    $vaultRotated = Join-Path $fx 'vault-rotated.section'
    $vaultPlain = Join-Path $fx 'vault-plain.section'
    $vaultFiles.Add($vaultAsk); $vaultFiles.Add($vaultRestart); $vaultFiles.Add($vaultRotated)
    foreach ($spec in @(@($vaultAsk, $master, 'ask'), @($vaultRestart, $master, 'restart'), @($vaultRotated, $newMaster, 'ask'))) {
        $mk = Invoke-Ahk @('make-vault', $spec[0], $spec[1], $spec[2], $archivePassword)
        if ($mk.Code -ne 0) { throw ('make-vault failed: ' + $mk.Out + $mk.Err) }
    }
    Write-Utf8 $vaultPlain ("[password]`r`n1=$archivePassword`r`n[passwordSort]`r`n1=1`r`n[temp]`r`nlastPass=$archivePassword`r`n")

    # ---------- B: archive switch resets view; result view keeps Smart Extract enabled and Select all disabled ----------
    try {
        $wsB = New-AuditWorkspace 'switchview' '' @{ previewAutoProbe = '0' }
        $workspaces.Add($wsB)
        $zipA = Join-Path $wsB 'plainA.zip'; Copy-Item (Join-Path $fx 'plainA.zip') $zipA -Force
        $zipB = Join-Path $wsB 'plainB.zip'; Copy-Item (Join-Path $fx 'plainB.zip') $zipB -Force
        $outB = Join-Path $wsB 'out'; New-Item -ItemType Directory -Path $outB -Force | Out-Null
        $resB = Join-Path $wsB 'x.json'
        $xr = Invoke-Exe (Join-Path $wsB 'SmartZip.exe') @('x', '--notify=off', '--open-folder=off', '--mojibake=off', '--layout=direct', ('--output=' + $outB), ('--result=' + $resB), $zipA) $wsB 60000
        $h = Start-Preview $wsB @($zipA, $zipB)
        $null = Wait-Until { $names = @(Get-TreeNames (Get-Window (Get-PreviewWindow))); return ($names.Count -gt 0 -and -not ($names -match '正在读取')) } 20
        Start-Sleep -Milliseconds 800
        $w = Get-Window (Get-PreviewWindow)
        $viewA = Get-ComboSelected $w '目录视图'
        $treeA = @(Get-TreeNames $w)
        $extractBtn = Find-Button $w '智能解压'
        $extractEnabledInResult = if ($extractBtn) { $extractBtn.Current.IsEnabled } else { $false }
        $selectAllBtn = Find-Button $w '全选'
        $selectAllEnabled = if ($selectAllBtn) { $selectAllBtn.Current.IsEnabled } else { $true }
        Save-WindowShot (Get-PreviewWindow) 'fix-B-view3-archiveA' | Out-Null
        $sel1 = Select-ComboItem $w '目录视图' '预计解压结构'
        Start-Sleep -Milliseconds 600
        $sel2 = Select-ComboItem $w '目录视图' '上次实际结果'
        Start-Sleep -Milliseconds 600
        $selArch = Select-ArchiveIndex $w '压缩包' 1
        $null = Wait-Until {
            $w2 = Get-Window (Get-PreviewWindow)
            $archSel = Get-ComboSelected $w2 '压缩包'
            $nm = @(Get-TreeNames $w2)
            return ($archSel -like '*plainB.zip*') -and ($nm.Count -gt 0) -and (-not ($nm -match '正在读取')) -and (@($nm | Where-Object { [string]$_ -match 'b\.txt' }).Count -gt 0)
        } 15
        Start-Sleep -Milliseconds 900
        $w = Get-Window (Get-PreviewWindow)
        $viewB = Get-ComboSelected $w '目录视图'
        $treeB = @(Get-TreeNames $w)
        $textsB = @(Get-Texts $w) -join "`n"
        $extractBtnB = Find-Button $w '智能解压'
        $extractEnabledB = if ($extractBtnB) { $extractBtnB.Current.IsEnabled } else { $false }
        Save-WindowShot (Get-PreviewWindow) 'fix-B-after-switch-B' | Out-Null
        $viewsOk = ($viewA -eq '上次实际结果') -and (@($treeA | Where-Object { [string]$_ -match 'a\.txt' }).Count -gt 0) `
            -and $extractEnabledInResult -and (-not $selectAllEnabled) `
            -and $sel1 -and $sel2 -and ($viewB -eq '预计解压结构') `
            -and (@($treeB | Where-Object { [string]$_ -match 'b\.txt' }).Count -gt 0) -and $extractEnabledB `
            -and (-not ($textsB -match '暂无上次实际解压记录'))
        Report 'ui_archive_switch_after_manual_view_falls_back_to_live_structure' $viewsOk ("archA_view=[$viewA] treeA=[" + ($treeA -join ',') + "] extractEnabledInResult=$extractEnabledInResult selectAllEnabledInResult=$selectAllEnabled switch1=$sel1 switch2=$sel2 archiveSwitchB=$selArch viewB=[$viewB] treeB=[" + ($treeB -join ',') + "] extractEnabledB=$extractEnabledB placeholder=" + ($textsB -match '暂无上次实际解压记录'))
        Close-PreviewWindow
    } catch { try { Close-PreviewWindow } catch { }; Report 'ui_archive_switch_after_manual_view_falls_back_to_live_structure' $false $_.Exception.Message }

    # ---------- C: Preview inner archive enabled in Archive contents view ----------
    try {
        $wsC = New-AuditWorkspace 'innerview' '' @{ previewAutoProbe = '0'; nesting = '1'; nestingMuilt = '1' }
        $workspaces.Add($wsC)
        $zipC = Join-Path $wsC 'nestedLimit.zip'; Copy-Item (Join-Path $fx 'nestedLimit.zip') $zipC -Force
        $h = Start-Preview $wsC @($zipC)
        $null = Wait-Until { $names = @(Get-TreeNames (Get-Window (Get-PreviewWindow))); return ($names.Count -gt 0 -and -not ($names -match '正在读取')) } 20
        Start-Sleep -Milliseconds 700
        $w = Get-Window (Get-PreviewWindow)
        $tree1 = @(Get-TreeNames $w)
        $oneNode = @($w.FindAll($types::Descendants, [Windows.Automation.PropertyCondition]::new($uia::ControlTypeProperty, [Windows.Automation.ControlType]::TreeItem)) | Where-Object { [string]$_.Current.Name -match 'one\.zip' }) | Select-Object -First 1
        $previewInnerView1 = $false
        if ($oneNode) { $oneNode.GetCurrentPattern($selectionPattern).Select(); Start-Sleep -Milliseconds 500; $btn = Find-Button $w '预览内层'; $previewInnerView1 = if ($btn) { $btn.Current.IsEnabled } else { $false } }
        $sw = Select-ComboItem $w '目录视图' '包内目录'
        Start-Sleep -Milliseconds 900
        $w = Get-Window (Get-PreviewWindow)
        $tree2 = @(Get-TreeNames $w)
        $packNode = @($w.FindAll($types::Descendants, [Windows.Automation.PropertyCondition]::new($uia::ControlTypeProperty, [Windows.Automation.ControlType]::TreeItem)) | Where-Object { [string]$_.Current.Name -match '^pack' }) | Select-Object -First 1
        if ($packNode) { try { $packNode.GetCurrentPattern($expandPattern).Expand(); Start-Sleep -Milliseconds 500 } catch { } }
        $oneNode2 = @($w.FindAll($types::Descendants, [Windows.Automation.PropertyCondition]::new($uia::ControlTypeProperty, [Windows.Automation.ControlType]::TreeItem)) | Where-Object { [string]$_.Current.Name -match 'one\.zip' }) | Select-Object -First 1
        $previewInnerView2 = $false; $fileStatus2 = ''
        if ($oneNode2) {
            $oneNode2.GetCurrentPattern($selectionPattern).Select()
            Start-Sleep -Milliseconds 500
            $btn2 = Find-Button $w '预览内层'
            $previewInnerView2 = if ($btn2) { $btn2.Current.IsEnabled } else { $false }
            $texts2 = @(Get-Texts $w) -join "`n"
            $fileStatus2 = if ($texts2 -match '已选择：[^\n]*') { $Matches[0] } else { '' }
        }
        Save-WindowShot (Get-PreviewWindow) 'fix-C-inner-view2' | Out-Null
        Report 'ui_preview_inner_enabled_in_archive_view' ($previewInnerView2 -and $previewInnerView1 -and ($fileStatus2 -match '可预览内层')) ("view1Tree=[" + ($tree1 -join ',') + "] view1PreviewInner=$previewInnerView1 switchedView2=$sw view2Tree=[" + ($tree2 -join ',') + "] foundInnerInView2=$([bool]$oneNode2) view2PreviewInner=$previewInnerView2 fileStatus=[$fileStatus2]")
        Close-PreviewWindow
    } catch { try { Close-PreviewWindow } catch { }; Report 'ui_preview_inner_enabled_in_archive_view' $false $_.Exception.Message }

    # ---------- D: partial tree not cached; probe settings invalidate cache; nesting limit reported ----------
    try {
        $wsD = New-AuditWorkspace 'nestedcache' '' @{ previewMaxNested = '1'; previewAutoProbe = '1'; nesting = '1'; nestingMuilt = '1'; embeddedAuto = '1' }
        $workspaces.Add($wsD)
        $zipD = Join-Path $wsD 'nestedLimit.zip'; Copy-Item (Join-Path $fx 'nestedLimit.zip') $zipD -Force
        $h = Start-Preview $wsD @($zipD)
        $null = Wait-Until { $texts = @(Get-Texts (Get-Window (Get-PreviewWindow))) -join "`n"; return ($texts -match '超过嵌套上限|未完全检查|未完全展开') } 30
        Start-Sleep -Milliseconds 900
        $wD = Get-Window (Get-PreviewWindow)
        $treeD1 = @(Get-TreeNames $wD)
        $textsD1 = @(Get-Texts $wD) -join "`n"
        $t2D1 = @(Get-CacheFiles $wsD | Where-Object { ([IO.File]::ReadAllText($_.FullName, [Text.Encoding]::UTF8)) -like 't2*' })
        $limitNotice = $textsD1 -match '超过嵌套上限'
        $partialNotCached = ($t2D1.Count -eq 0)
        Save-WindowShot (Get-PreviewWindow) 'fix-D-limit1' | Out-Null
        Close-PreviewWindow
        $iniPath = Join-Path $wsD 'SmartZip.ini'
        $iniText = [IO.File]::ReadAllText($iniPath, [Text.Encoding]::UTF8)
        $iniText = $iniText -replace 'previewMaxNested=1', 'previewMaxNested=30'
        Write-Utf8 $iniPath $iniText
        $h = Start-Preview $wsD @($zipD)
        $t2Text2 = ''
        $null = Wait-Until {
            $t2 = @(Get-CacheFiles $wsD | Where-Object { ([IO.File]::ReadAllText($_.FullName, [Text.Encoding]::UTF8)) -like 't2*' } | Select-Object -First 1)
            if ($t2.Count -gt 0) { $script:t2Text2 = [IO.File]::ReadAllText($t2[0].FullName, [Text.Encoding]::UTF8) }
            return ($script:t2Text2 -match 'previewMaxNested=30') -and ($script:t2Text2 -match 'deepA\.txt') -and ($script:t2Text2 -match 'deepB\.txt')
        } 35
        Start-Sleep -Milliseconds 1000
        $wD2 = Get-Window (Get-PreviewWindow)
        $treeD2 = @(Get-TreeNames $wD2)
        $t2After = @(Get-CacheFiles $wsD | Where-Object { ([IO.File]::ReadAllText($_.FullName, [Text.Encoding]::UTF8)) -like 't2*' } | Select-Object -First 1)
        $t2Text2 = if ($t2After.Count -gt 0) { [IO.File]::ReadAllText($t2After[0].FullName, [Text.Encoding]::UTF8) } else { '' }
        $hasDeep2 = @($treeD2 | Where-Object { [string]$_ -match 'deep[AB]\.txt' }).Count -gt 0
        $nNodes2 = ([regex]::Matches($t2Text2, '(?m)^N\t')).Count
        $headerHasLimits = $t2Text2 -match 'previewMaxNested=30' -and $t2Text2 -match 'previewMaxProbeCandidates=' -and $t2Text2 -match 'previewMaxEmbeddedProbes=' -and $t2Text2 -match 'previewMaxTreeCacheNodes='
        $expectedOk = $limitNotice -and $partialNotCached -and ($t2Text2 -match 'deepA\.txt') -and ($t2Text2 -match 'deepB\.txt') -and $headerHasLimits -and ($nNodes2 -ge 3)
        Save-WindowShot (Get-PreviewWindow) 'fix-D-after-limit30' | Out-Null
        Report 'ui_tree_cache_invalidates_on_probe_limit_change_and_skips_partial' $expectedOk ("limitNotice=$limitNotice partialNotCached=$partialNotCached t2Limit1Count=$($t2D1.Count) headerHasLimitFields=$headerHasLimits nNodesLimit30=$nNodes2 tree1HasDeep=" + (@($treeD1 | Where-Object { [string]$_ -match 'deep[AB]\.txt' }).Count -gt 0) + " tree1=[" + ($treeD1 -join ',') + "] tree2HasDeep=$hasDeep2 tree2=[" + ($treeD2 -join ',') + "]")
        Close-PreviewWindow
    } catch { try { Close-PreviewWindow } catch { }; Report 'ui_tree_cache_invalidates_on_probe_limit_change_and_skips_partial' $false $_.Exception.Message }

    # ---------- E: cancel r2 cache unlock does not re-prompt same vault ----------
    try {
        $wsE = New-AuditWorkspace 'dupUnlock' $vaultAsk @{ previewAutoProbe = '1' }
        $workspaces.Add($wsE)
        $zipE = Join-Path $wsE 'enc.7z'; Copy-Item (Join-Path $fx 'enc.7z') $zipE -Force
        $cacheE = Write-ResultCacheFor $wsE $zipE $master 'ask' $secretToken $vaultAsk
        $h = Start-Preview $wsE @($zipE)
        $dlg1 = Find-DialogByTitle 'SmartZip - 解锁密码库' 30
        $firstSeen = [bool]$dlg1; $secondSeen = $false; $secondDesc = ''; $nextDialog = ''
        if ($dlg1) {
            Save-WindowShot (Get-PreviewWindow) 'fix-E-first-unlock-prompt' | Out-Null
            Click-Button $dlg1 '取消' | Out-Null
            $until = (Get-Date).AddSeconds(12)
            do {
                Start-Sleep -Milliseconds 250
                $d = Find-DialogByTitle 'SmartZip - 解锁密码库' 0
                if ($d) { $secondSeen = $true; $secondDesc = (@(Get-Texts $d) -join ' '); break }
                $pm = Find-DialogByTitle 'SmartZip - 输入压缩包密码' 0
                if ($pm) { $nextDialog = 'manual-archive-password'; break }
            } while ((Get-Date) -lt $until)
            if ($secondSeen) {
                $d2 = Find-DialogByTitle 'SmartZip - 解锁密码库' 0
                Save-WindowShot (Get-PreviewWindow) 'fix-E-second-unlock-prompt' | Out-Null
                Close-Dialog $d2
                Start-Sleep -Milliseconds 500
            }
            $pm2 = Find-DialogByTitle 'SmartZip - 输入压缩包密码' 8
            if ($pm2) { if ($nextDialog -eq '') { $nextDialog = 'manual-archive-password' }; Close-Dialog $pm2 }
            Start-Sleep -Milliseconds 800
            $wE = Get-Window (Get-PreviewWindow)
            $textsE = @(Get-Texts $wE) -join "`n"
            $noLeak = -not ($textsE.Contains($secretToken)) -and (@(Get-TreeNames $wE | Where-Object { [string]$_ -match [regex]::Escape($secretToken) }).Count -eq 0)
            $noticeOk = $textsE -match '上次实际结果已加密保存'
            $okE = $firstSeen -and (-not $secondSeen) -and $noLeak -and $noticeOk
            Report 'ui_cancel_cache_unlock_does_not_reprompt_same_vault' $okE ("firstSeen=$firstSeen secondSeen=$secondSeen secondDesc=[$secondDesc] nextDialog=[$nextDialog] noLeak=$noLeak notice=$noticeOk")
        } else {
            Report 'ui_cancel_cache_unlock_does_not_reprompt_same_vault' $false 'no first unlock dialog'
        }
        Close-PreviewWindow
    } catch { try { Close-PreviewWindow } catch { }; Report 'ui_cancel_cache_unlock_does_not_reprompt_same_vault' $false $_.Exception.Message }

    # ---------- F: rotated vault -> old r2 stale notice, no misleading prompt, no token ----------
    try {
        $wsF = New-AuditWorkspace 'rotation' $vaultRotated @{ previewAutoProbe = '0' }
        $workspaces.Add($wsF)
        $zipF = Join-Path $wsF 'plainA.zip'; Copy-Item (Join-Path $fx 'plainA.zip') $zipF -Force
        $cacheF = Write-ResultCacheFor $wsF $zipF $master 'ask' $secretToken $vaultAsk
        $h = Start-Preview $wsF @($zipF)
        $null = Wait-Until { $names = @(Get-TreeNames (Get-Window (Get-PreviewWindow))); return ($names.Count -gt 0 -and -not ($names -match '正在读取')) } 20
        $promptSeen = $false
        $until = (Get-Date).AddSeconds(3)
        do {
            Start-Sleep -Milliseconds 200
            if (Find-DialogByTitle 'SmartZip - 解锁密码库' 0) { $promptSeen = $true; break }
        } while ((Get-Date) -lt $until)
        Start-Sleep -Milliseconds 700
        $wF = Get-Window (Get-PreviewWindow)
        $textsF = @(Get-Texts $wF) -join "`n"
        $treeF = @(Get-TreeNames $wF)
        $viewF = Get-ComboSelected $wF '目录视图'
        $tokenShown = ($textsF.Contains($secretToken)) -or (@($treeF | Where-Object { [string]$_ -match [regex]::Escape($secretToken) }).Count -gt 0)
        $staleNotice = $textsF -match '旧密码库|已失效'
        $liveF = $textsF -match '不是上次实际解压结果'
        $okF = (-not $promptSeen) -and (-not $tokenShown) -and $staleNotice -and $liveF -and ($viewF -eq '预计解压结构') -and (@($treeF | Where-Object { [string]$_ -match 'a\.txt' }).Count -gt 0)
        Save-WindowShot (Get-PreviewWindow) 'fix-F-rotated-stale-notice' | Out-Null
        Report 'ui_rotated_vault_old_r2_invalidated_with_notice' $okF ("promptSeen=$promptSeen staleNotice=$staleNotice tokenShown=$tokenShown view=[$viewF] liveNote=$liveF tree=[" + ($treeF -join ',') + "]")
        Close-PreviewWindow
    } catch { try { Close-PreviewWindow } catch { }; Report 'ui_rotated_vault_old_r2_invalidated_with_notice' $false $_.Exception.Message }

    # ---------- G: r2 cache when protection is now off (regression) ----------
    try {
        $wsG = New-AuditWorkspace 'unprotected-r2' $vaultPlain @{ previewAutoProbe = '0' }
        $workspaces.Add($wsG)
        $zipG = Join-Path $wsG 'plainB.zip'; Copy-Item (Join-Path $fx 'plainB.zip') $zipG -Force
        $cacheG = Write-ResultCacheFor $wsG $zipG $master 'ask' $secretToken $vaultAsk
        $h = Start-Preview $wsG @($zipG)
        $null = Wait-Until { $names = @(Get-TreeNames (Get-Window (Get-PreviewWindow))); return ($names.Count -gt 0 -and -not ($names -match '正在读取')) } 20
        Start-Sleep -Milliseconds 1000
        $wG = Get-Window (Get-PreviewWindow)
        $textsG = @(Get-Texts $wG) -join "`n"
        $namesG = @(Get-TreeNames $wG)
        $noticeG = $textsG -match '密码库保护未开启' -or $textsG -match '无法解密'
        $noTokenG = -not ($textsG.Contains($secretToken)) -and (@($namesG | Where-Object { [string]$_ -match [regex]::Escape($secretToken) }).Count -eq 0)
        $liveG = $textsG -match '不是上次实际解压结果'
        Save-WindowShot (Get-PreviewWindow) 'fix-G-protection-off-r2' | Out-Null
        Report 'ui_r2_cache_with_protection_off_shows_locked_notice' ($noticeG -and $noTokenG -and $liveG) ("notice=$noticeG noLeak=$noTokenG liveNote=$liveG tree=[" + ($namesG -join ',') + "]")
        Close-PreviewWindow
    } catch { try { Close-PreviewWindow } catch { }; Report 'ui_r2_cache_with_protection_off_shows_locked_notice' $false $_.Exception.Message }

    # ---------- H: English preview window has no untranslated Chinese ----------
    try {
        $wsH = New-AuditWorkspace 'english' '' @{ previewAutoProbe = '0'; language = 'en'; appearance = 'light' }
        $workspaces.Add($wsH)
        $zipH = Join-Path $wsH 'nestedLimit.zip'; Copy-Item (Join-Path $fx 'nestedLimit.zip') $zipH -Force
        $h = Start-Preview $wsH @($zipH)
        $null = Wait-Until { $names = @(Get-TreeNames (Get-Window (Get-PreviewWindow))); return ($names.Count -gt 0 -and -not ($names -match 'Reading')) } 20
        Start-Sleep -Milliseconds 2500
        $uiStrings = @(Get-AllUiStrings)
        $cjk = @($uiStrings | Where-Object { $_ -match '[\u4e00-\u9fff]' })
        Save-WindowShot (Get-PreviewWindow) 'fix-H-english-preview' | Out-Null
        Report 'ui_english_preview_has_no_untranslated_chinese' ($cjk.Count -eq 0) ("cjkCount=$($cjk.Count) samples=[" + (($cjk | Select-Object -First 16) -join ' | ') + "]")
        Close-PreviewWindow
    } catch { try { Close-PreviewWindow } catch { }; Report 'ui_english_preview_has_no_untranslated_chinese' $false $_.Exception.Message }

    # ---------- H2: English preview with background probe enabled ----------
    try {
        $wsH2 = New-AuditWorkspace 'english-probe' '' @{ previewAutoProbe = '1'; language = 'en'; appearance = 'light'; nesting = '1'; nestingMuilt = '1'; embeddedAuto = '1' }
        $workspaces.Add($wsH2)
        $zipH2 = Join-Path $wsH2 'nestedLimit.zip'; Copy-Item (Join-Path $fx 'nestedLimit.zip') $zipH2 -Force
        $h = Start-Preview $wsH2 @($zipH2)
        $null = Wait-Until { $names = @(Get-TreeNames (Get-Window (Get-PreviewWindow))); return ($names.Count -gt 0 -and -not ($names -match 'Reading')) } 20
        Start-Sleep -Milliseconds 3500
        $uiStrings2 = @(Get-AllUiStrings)
        $cjk2 = @($uiStrings2 | Where-Object { $_ -match '[\u4e00-\u9fff]' })
        Save-WindowShot (Get-PreviewWindow) 'fix-H2-english-preview-probe' | Out-Null
        Report 'ui_english_preview_probe_has_no_untranslated_chinese' ($cjk2.Count -eq 0) ("cjkCount=$($cjk2.Count) samples=[" + (($cjk2 | Select-Object -First 16) -join ' | ') + "]")
        Close-PreviewWindow
    } catch { try { Close-PreviewWindow } catch { }; Report 'ui_english_preview_probe_has_no_untranslated_chinese' $false $_.Exception.Message }

    # ---------- I: watcher auto-extract result cache reachable from preview ----------
    try {
        $wsI = New-AuditWorkspace 'watcher' '' @{ previewAutoProbe = '0'; watchEnabled = '1'; watchAuto = '1'; watchSilent = '1'
            watchNotifyStartup = '0'; watchNotifyExtractStart = '0'; watchNotifyExtractDone = '0'; watchInterval = '3600'; watchStable = '1'
            watchRecursive = '0'; watchInProgressMark = '1'; watchShowChain = '0' }
        $workspaces.Add($wsI)
        $watchDir = Join-Path $wsI 'downloads'; New-Item -ItemType Directory -Path $watchDir -Force | Out-Null
        $iniPath = Join-Path $wsI 'SmartZip.ini'
        $iniText = [IO.File]::ReadAllText($iniPath, [Text.Encoding]::UTF8)
        $iniText += "`r`n[watchDirs]`r`n1=$watchDir`r`n"
        Write-Utf8 $iniPath $iniText
        $env:SMARTZIP_WATCH_TEST_SILENCE = '1'
        $wp = Start-Process -FilePath (Join-Path $wsI 'SmartZip.exe') -ArgumentList '--watch' -WorkingDirectory $wsI -PassThru -WindowStyle Hidden
        Start-Sleep -Milliseconds 1500
        Copy-Item (Join-Path $fx 'plainA.zip') (Join-Path $watchDir 'watchA.zip') -Force
        $extractedOk = Wait-Until { return (Test-Path -LiteralPath (Join-Path $watchDir 'DIRA\a.txt')) } 40
        Start-Sleep -Milliseconds 1500
        try { if (!$wp.HasExited) { $wp.Kill(); $wp.WaitForExit(3000) | Out-Null } } catch { }
        $cachesI = @(Get-CacheFiles $wsI)
        $cachePathsI = @(); $markedBody = $false; $pathEqualsOriginal = $false
        $watchSource = Join-Path $watchDir 'watchA.zip'
        foreach ($c in $cachesI) {
            $txt = [IO.File]::ReadAllText($c.FullName, [Text.Encoding]::UTF8)
            $pl = @(($txt -split "`r?`n") | Where-Object { $_ -match '^path=' } | Select-Object -First 1)
            $cachePathsI += $pl
            if ($txt -match '\.解压中') { $markedBody = $true }
            if ($pl.Count -gt 0 -and $pl[0] -eq ('path=' + $watchSource)) { $pathEqualsOriginal = $true }
        }
        $h = Start-Preview $wsI @($watchSource)
        $null = Wait-Until { $names = @(Get-TreeNames (Get-Window (Get-PreviewWindow))); return ($names.Count -gt 0 -and -not ($names -match '正在读取')) } 25
        Start-Sleep -Milliseconds 1200
        $wI = Get-Window (Get-PreviewWindow)
        $viewI = Get-ComboSelected $wI '目录视图'
        $textsI = @(Get-Texts $wI) -join "`n"
        $liveI = $textsI -match '不是上次实际解压结果'
        $treeI = @(Get-TreeNames $wI)
        Save-WindowShot (Get-PreviewWindow) 'fix-I-watcher-preview' | Out-Null
        $okI = $extractedOk -and ($cachesI.Count -eq 1) -and (-not $markedBody) -and $pathEqualsOriginal -and ($viewI -eq '上次实际结果') -and (-not $liveI) -and (@($treeI | Where-Object { [string]$_ -match 'a\.txt' }).Count -gt 0)
        Report 'ui_watcher_extract_result_cache_reachable_from_preview' $okI ("extracted=$extractedOk cacheCount=$($cachesI.Count) bodyHasInProgressSuffix=$markedBody pathEqualsOriginal=$pathEqualsOriginal view=[$viewI] liveNote=$liveI cachePathField=[" + ($cachePathsI -join ';') + "] tree=[" + ($treeI -join ',') + "]")
        Close-PreviewWindow
    } catch {
        try { if ($wp -and !$wp.HasExited) { $wp.Kill() } } catch { }
        Report 'ui_watcher_extract_result_cache_reachable_from_preview' $false $_.Exception.Message
    }

    # ---------- J: multi-volume stale preview cache invalidated when second volume changes ----------
    try {
        $wsJ = New-AuditWorkspace 'splitcache' '' @{ previewAutoProbe = '1'; partSkip = '0' }
        $workspaces.Add($wsJ)
        $srcJ = Join-Path $wsJ 'src'; New-Item -ItemType Directory -Path $srcJ -Force | Out-Null
        $bytesJ = New-Object byte[] 200000; (New-Object Random 77).NextBytes($bytesJ)
        [IO.File]::WriteAllBytes((Join-Path $srcJ 'payload.bin'), $bytesJ)
        $sevenJ = Join-Path $wsJ '7-zip\7z.exe'
        Push-Location $srcJ
        try { & $sevenJ a -t7z -v90k (Join-Path $wsJ 'splitvol.7z') 'payload.bin' | Out-Null } finally { Pop-Location }
        $vol1 = Join-Path $wsJ 'splitvol.7z.001'; $vol2 = Join-Path $wsJ 'splitvol.7z.002'; $vol3 = Join-Path $wsJ 'splitvol.7z.003'
        $h = Start-Preview $wsJ @($vol1)
        $null = Wait-Until { $names = @(Get-TreeNames (Get-Window (Get-PreviewWindow))); return ($names.Count -gt 0 -and -not ($names -match '正在读取')) } 25
        Start-Sleep -Milliseconds 1500
        $treeJ1 = @(Get-TreeNames (Get-Window (Get-PreviewWindow)))
        $cacheTimes1 = @(Get-CacheFiles $wsJ | ForEach-Object { $_.Name + ':' + $_.LastWriteTimeUtc.Ticks })
        Save-WindowShot (Get-PreviewWindow) 'fix-J-split-before' | Out-Null
        Close-PreviewWindow
        $v1Before = (Get-Item -LiteralPath $vol1).LastWriteTimeUtc; $v1LenBefore = (Get-Item -LiteralPath $vol1).Length
        Move-Item -LiteralPath $vol2 -Destination ($vol2 + '.bak') -Force
        $h = Start-Preview $wsJ @($vol1)
        $null = Wait-Until {
            $texts = @(Get-Texts (Get-Window (Get-PreviewWindow))) -join "`n"
            $names = @(Get-TreeNames (Get-Window (Get-PreviewWindow)))
            return ($texts -match '不是上次实际解压结果' -or $texts -match '无法预览' -or $texts -match '不完整' -or @($names | Where-Object { [string]$_ -match 'payload\.bin' }).Count -eq 0 -and $texts.Length -gt 0)
        } 25
        Start-Sleep -Milliseconds 1200
        $wJ = Get-Window (Get-PreviewWindow)
        $treeJ2 = @(Get-TreeNames $wJ)
        $textsJ2 = @(Get-Texts $wJ) -join "`n"
        $cachedJ = $textsJ2 -match '来自预览缓存'
        $payloadShown = @($treeJ2 | Where-Object { [string]$_ -match 'payload\.bin' }).Count -gt 0
        $cacheTimes2 = @(Get-CacheFiles $wsJ | ForEach-Object { $_.Name + ':' + $_.LastWriteTimeUtc.Ticks })
        Save-WindowShot (Get-PreviewWindow) 'fix-J-split-after-remove-vol2' | Out-Null
        $okJ = (-not ($cachedJ -and $payloadShown)) -and (-not $payloadShown)
        Report 'ui_multivolume_cache_invalidated_when_second_volume_changes' $okJ ("vol1Untouched=" + (((Get-Item -LiteralPath $vol1).LastWriteTimeUtc -eq $v1Before) -and ((Get-Item -LiteralPath $vol1).Length -eq $v1LenBefore)) + " cachedNoticeAfterVol2Removed=$cachedJ payloadStillShown=$payloadShown cacheUnchanged=$((($cacheTimes1 -join ',') -eq ($cacheTimes2 -join ','))) treeBefore=[" + ($treeJ1 -join ',') + "] treeAfter=[" + ($treeJ2 -join ',') + "] texts=[" + (($textsJ2 -replace "`r?`n", ' / ')) + "]")
        Close-PreviewWindow
    } catch { try { Close-PreviewWindow } catch { }; Report 'ui_multivolume_cache_invalidated_when_second_volume_changes' $false $_.Exception.Message }

    $realCacheAfter = if (Test-Path -LiteralPath $script:realCacheDir) { @(Get-ChildItem -LiteralPath $script:realCacheDir -File -ErrorAction SilentlyContinue).Count } else { 0 }
    Log ("OBS|real_preview_cache_untouched|before=$($script:realCacheBefore) after=$realCacheAfter")
} catch {
    Report 'audit_ui_unexpected_error' $false $_.Exception.Message
} finally {
    foreach ($ws in $workspaces) { try { Stop-Workspace $ws } catch { } }
    try { Remove-Item Env:SMARTZIP_WATCH_TEST_SILENCE -ErrorAction SilentlyContinue } catch { }
    try {
        [IO.File]::WriteAllText((Join-Path $OutDir 'summary.log'), ((Get-Content -LiteralPath $logPath -ErrorAction SilentlyContinue) -join "`r`n") + "`r`n", (New-Object System.Text.UTF8Encoding($false)))
    } catch { }
}
if ($script:failed -gt 0) { exit 1 }
exit 0