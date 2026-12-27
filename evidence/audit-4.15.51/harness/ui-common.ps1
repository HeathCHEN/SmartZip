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
