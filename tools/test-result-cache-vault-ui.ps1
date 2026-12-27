# 解压前预览定向 UI 回归（Win11 测试机交互桌面运行）：加密保存的「上次实际结果」缓存。
# 只使用隔离工作区、合成密码库/合成主密码/合成压缩包；不读取真实密码库/压缩包/PreviewCache。
param(
    [Parameter(Mandatory)][string]$Package,
    [string]$OutDir = '',
    [string]$AutoHotkey = ''
)
$ErrorActionPreference = 'Stop'
if (!$AutoHotkey) { $AutoHotkey = Join-Path $PSScriptRoot 'AutoHotkey64.exe' }
# 统一隔离 LOCALAPPDATA/TEMP，测试不得写入真实用户预览缓存目录。
. (Join-Path $PSScriptRoot 'isolate-test-env.ps1')
$null = Initialize-TestIsolation -Name 'test-result-cache-vault-ui'
$env:SMARTZIP_TEST_PERMANENT_DELETE = '1'
$packagePath = (Resolve-Path -LiteralPath $Package).Path
if (!$OutDir) { $OutDir = Join-Path ([IO.Path]::GetTempPath()) ('sz-result-cache-vault-ui-' + [guid]::NewGuid().ToString('N')) }
$OutDir = [IO.Path]::GetFullPath($OutDir)
New-Item -ItemType Directory -Path $OutDir -Force | Out-Null
$shots = Join-Path $OutDir 'shots'
New-Item -ItemType Directory -Path $shots -Force | Out-Null
if (!(Test-Path -LiteralPath $AutoHotkey)) { throw "找不到 AutoHotkey: $AutoHotkey" }
$helperScript = Join-Path $PSScriptRoot 'test-result-cache-vault.ahk'
if (!(Test-Path -LiteralPath $helperScript)) { throw "找不到辅助脚本: $helperScript" }
$logPath = Join-Path $OutDir 'harness.log'
$script:failed = 0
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

$archivePassword = 'PreviewCachePass51!'
$master = 'PreviewVaultMaster51!'
$wrongMaster = 'PreviewWrongMaster51!'
$archiveDirToken = 'ARCHIVE_VISIBLE_DIR_51'
$archiveFileToken = 'ARCHIVE_VISIBLE_FILE_51.txt'
# 只存在于「上次实际结果」缓存里的文件名，用来区分缓存显示与普通目录列表。
$secretFileToken = 'SZVAULTCACHE_UI_TOKEN_51.txt'
$vaultFiles = New-Object System.Collections.Generic.List[string]
$workspaces = New-Object System.Collections.Generic.List[string]
try {
    $fx = Join-Path $OutDir 'fixtures'
    $srcRoot = Join-Path $fx 'src'
    $secDir = Join-Path $srcRoot $archiveDirToken
    New-Item -ItemType Directory -Path $secDir -Force | Out-Null
    Write-Utf8 (Join-Path $secDir $archiveFileToken) "ui-cache-secret-51`n"
    Write-Utf8 (Join-Path $secDir 'other-ui-51.txt') "other`n"
    $seven = Join-Path $packagePath '7-zip\7z.exe'
    $encArchive = Join-Path $fx 'ui-cache-encrypted.7z'
    Push-Location $srcRoot
    try {
        & $seven a -t7z -mhe=on ('-p' + $archivePassword) $encArchive $archiveDirToken | Out-Null
        if ($LASTEXITCODE -ne 0) { throw "无法创建合成加密包 (exit $LASTEXITCODE)" }
    } finally { Pop-Location }
    $plainArchive = Join-Path $fx 'ui-cache-plain.zip'
    Push-Location $srcRoot
    try {
        & $seven a -tzip $plainArchive $archiveDirToken | Out-Null
        if ($LASTEXITCODE -ne 0) { throw "无法创建合成普通包 (exit $LASTEXITCODE)" }
    } finally { Pop-Location }
    if (!(Test-Path -LiteralPath $encArchive) -or !(Test-Path -LiteralPath $plainArchive)) { throw 'missing synthetic archives' }

    $vaultAsk = Join-Path $fx 'vault-ask.section'
    $vaultRestart = Join-Path $fx 'vault-restart.section'
    $vaultUnprotected = Join-Path $fx 'vault-unprotected.section'
    $vaultFiles.Add($vaultAsk); $vaultFiles.Add($vaultRestart)
    $mk1 = Invoke-Ahk @('make-vault', $vaultAsk, $master, 'ask', $archivePassword)
    $mk2 = Invoke-Ahk @('make-vault', $vaultRestart, $master, 'restart', $archivePassword)
    if ($mk1.Code -ne 0 -or $mk2.Code -ne 0) { throw ('make-vault failed: ' + $mk1.Out + $mk1.Err + $mk2.Out + $mk2.Err) }
    Write-Utf8 $vaultUnprotected ("[password]`r`n1=$archivePassword`r`n[passwordSort]`r`n1=1`r`n[temp]`r`nlastPass=$archivePassword`r`n")

    # ---------- Case 1: 加密包 + r2 缓存 + 密码库未解锁(ask)：提示解锁、错密码重试、正确密码后显示上次实际结果 ----------
    $ws1 = New-Workspace 'prompt-encrypted'
    $workspaces.Add($ws1)
    Write-WorkspaceIni $ws1 $vaultAsk
    $sample1 = Join-Path $ws1 'ui-cache-encrypted.7z'
    Copy-Item -LiteralPath $encArchive $sample1 -Force
    $cache1 = Write-ResultCache $sample1 $master 'ask' $secretFileToken $vaultAsk
    $raw1 = [IO.File]::ReadAllText($cache1, [Text.Encoding]::UTF8)
    Report 'ui_encrypted_result_cache_is_sealed_on_disk' ((Test-Path -LiteralPath $cache1) -and $raw1.StartsWith('r2') -and -not $raw1.Contains($secretFileToken) -and -not $raw1.Contains($sample1)) ("cache=$([IO.Path]::GetFileName($cache1)) format=r2")
    try {
        $h = Start-Preview $ws1 $sample1
        $dlg1 = Find-DialogByTitle 'SmartZip - 解锁密码库' 30
        $promptOk = $false; $noLeakBefore = $false; $wrongRejected = $false; $shownAfter = $false; $noArchivePwdDialog = $false
        $desc1 = ''
        if ($dlg1) {
            $desc1 = (@(Get-Texts $dlg1) -join ' ')
            $promptOk = ($desc1 -match '上次实际结果已加密保存') -and ($desc1 -match '请输入密码库解锁密码')
            $wBefore = Get-Window (Get-PreviewWindow)
            $treeBefore = @(Get-TreeNames $wBefore)
            $textsBefore = @(Get-Texts $wBefore) -join "`n"
            $noLeakBefore = !(@($treeBefore | Where-Object { [string]$_ -match [regex]::Escape($secretFileToken) }).Count -gt 0) -and ($textsBefore -notmatch [regex]::Escape($secretFileToken))
            Save-WindowShot (Get-PreviewWindow) 'ui-cache-unlock-prompt' | Out-Null
            Set-DialogPassword $dlg1 $wrongMaster
            Start-Sleep -Milliseconds 150
            Click-Button $dlg1 '确定' | Out-Null
            $dlg2 = $null
            $until = (Get-Date).AddSeconds(20)
            do {
                Start-Sleep -Milliseconds 300
                $d = Find-DialogByTitle 'SmartZip - 解锁密码库' 0
                if ($d) {
                    $t = (@(Get-Texts $d) -join ' ')
                    if ($t -match '解锁密码不正确') { $dlg2 = $d; break }
                }
            } while ((Get-Date) -lt $until)
            if ($dlg2) {
                $wrongRejected = $true
                Save-WindowShot (Dialog-WindowHandle 'SmartZip - 解锁密码库') 'ui-cache-wrong-password' | Out-Null
                Set-DialogPassword $dlg2 $master
                Start-Sleep -Milliseconds 150
                Click-Button $dlg2 '确定' | Out-Null
                try {
                    $names = Wait-TreeContains $ws1 ([regex]::Escape($secretFileToken)) 45 $true 'SmartZip - 输入压缩包密码'
                    $shownAfter = (@($names | Where-Object { [string]$_ -match [regex]::Escape($secretFileToken) }).Count -gt 0)
                    $noArchivePwdDialog = $true
                } catch {
                    Log ('case1 display wait error: ' + $_.Exception.Message)
                }
                $wAfter = Get-Window (Get-PreviewWindow)
                $textsAfter = @(Get-Texts $wAfter) -join "`n"
                $viewShown = ($textsAfter -match '上次实际解压产物') -or ($textsAfter -match '上次实际结果')
                Save-WindowShot (Get-PreviewWindow) 'ui-cache-unlocked-result' | Out-Null
                Report 'ui_encrypted_cache_prompts_unlock_wrong_password_and_shows_result' ($promptOk -and $noLeakBefore -and $wrongRejected -and $shownAfter -and $noArchivePwdDialog -and $viewShown)
                    ("prompt=$promptOk noLeak=$noLeakBefore wrong=$wrongRejected shown=$shownAfter noArchivePrompt=$noArchivePwdDialog view=$viewShown desc=[$desc1]")
            } else {
                Report 'ui_encrypted_cache_prompts_unlock_wrong_password_and_shows_result' $false ("no wrong-password retry dialog; prompt=$promptOk noLeak=$noLeakBefore desc=[$desc1]")
            }
        } else {
            Report 'ui_encrypted_cache_prompts_unlock_wrong_password_and_shows_result' $false 'no vault unlock prompt dialog'
        }
        Close-PreviewWindow
    } catch {
        Report 'ui_encrypted_cache_prompts_unlock_wrong_password_and_shows_result' $false $_.Exception.Message
    } finally {
        Stop-Workspace $ws1
    }

    # ---------- Case 2: 锁定缓存取消解锁：不泄露、有解锁引导 ----------
    $ws2 = New-Workspace 'cancel-plain'
    $workspaces.Add($ws2)
    Write-WorkspaceIni $ws2 $vaultAsk
    $sample2 = Join-Path $ws2 'ui-cache-plain.zip'
    Copy-Item -LiteralPath $plainArchive $sample2 -Force
    $cache2 = Write-ResultCache $sample2 $master 'ask' $secretFileToken $vaultAsk
    try {
        $h = Start-Preview $ws2 $sample2
        $dlg = Find-DialogByTitle 'SmartZip - 解锁密码库' 30
        $guidance = $false; $noLeak = $false; $hintOk = $false
        if ($dlg) {
            Click-Button $dlg '取消' | Out-Null
            Start-Sleep -Milliseconds 1200
            Assert-NoAhkError
            $w = Get-Window (Get-PreviewWindow)
            $names = @(Get-TreeNames $w)
            $noLeak = !(@($names | Where-Object { [string]$_ -match [regex]::Escape($secretFileToken) }).Count -gt 0)
            $texts = @(Get-Texts $w) -join "`n"
            $hintOk = $texts -match '上次实际结果已加密保存'
            Save-WindowShot (Get-PreviewWindow) 'ui-cache-cancel-guidance' | Out-Null
            Report 'ui_encrypted_cache_cancel_keeps_hidden_with_unlock_guidance' ($noLeak -and $hintOk) ("noLeak=$noLeak hint=$hintOk")
        } else {
            Report 'ui_encrypted_cache_cancel_keeps_hidden_with_unlock_guidance' $false 'no unlock prompt dialog'
        }
        Close-PreviewWindow
    } catch {
        Report 'ui_encrypted_cache_cancel_keeps_hidden_with_unlock_guidance' $false $_.Exception.Message
    } finally {
        Stop-Workspace $ws2
    }

    # ---------- Case 3: 当前会话已解锁(restart 记住凭据)：自动解密显示，不再弹解锁框 ----------
    $ws3 = New-Workspace 'session-unlocked'
    $workspaces.Add($ws3)
    Write-WorkspaceIni $ws3 $vaultRestart
    $sample3 = Join-Path $ws3 'ui-cache-plain-session.zip'
    Copy-Item -LiteralPath $plainArchive $sample3 -Force
    $rem = Invoke-Ahk @('remember-vault', $vaultRestart, $master)
    $cache3 = Write-ResultCache $sample3 $master 'restart' $secretFileToken $vaultRestart
    try {
        if ($rem.Code -ne 0) { throw 'remember-vault failed' }
        $h = Start-Preview $ws3 $sample3
        $noPrompt = $false; $shown = $false; $viewShown = $false
        try {
            $names = Wait-TreeContains $ws3 ([regex]::Escape($secretFileToken)) 40 $true 'SmartZip - 解锁密码库'
            $shown = (@($names | Where-Object { [string]$_ -match [regex]::Escape($secretFileToken) }).Count -gt 0)
            $noPrompt = $true
        } catch {
            $shown = $false
            Log ('case3 wait error: ' + $_.Exception.Message)
        }
        $w = Get-Window (Get-PreviewWindow)
        $texts = @(Get-Texts $w) -join "`n"
        $viewShown = ($texts -match '上次实际解压产物') -or ($texts -match '上次实际结果')
        Save-WindowShot (Get-PreviewWindow) 'ui-cache-session-unlocked' | Out-Null
        Report 'ui_session_unlocked_cache_auto_decrypts_without_prompt' ($shown -and $noPrompt -and $viewShown) ("shown=$shown noPrompt=$noPrompt view=$viewShown")
        Close-PreviewWindow
    } catch {
        Report 'ui_session_unlocked_cache_auto_decrypts_without_prompt' $false $_.Exception.Message
    } finally {
        Stop-Workspace $ws3
    }

    # ---------- Case 4: 真实解压写出 r2 缓存 -> 预览默认「上次实际结果」；清理缓存后不再显示旧结果，改为实时「预计解压结构」并明确提示 ----------
    $ws4 = New-Workspace 'e2e-protected'
    $workspaces.Add($ws4)
    Write-WorkspaceIni $ws4 $vaultRestart
    $sample4 = Join-Path $ws4 'e2e-encrypted.7z'
    Copy-Item -LiteralPath $encArchive $sample4 -Force
    $out4 = Join-Path $ws4 'out4'
    New-Item -ItemType Directory -Path $out4 -Force | Out-Null
    $res4 = Join-Path $ws4 'x-result.json'
    $rem4 = Invoke-Ahk @('remember-vault', $vaultRestart, $master)
    $extracted4 = Join-Path $out4 (Join-Path $archiveDirToken $archiveFileToken)
    $extCode = -1
    if ($rem4.Code -eq 0) {
        $ex = Invoke-Exe (Join-Path $ws4 'SmartZip.exe') @('x', '--notify=off', '--open-folder=off', '--mojibake=off', '--layout=direct', ('--output=' + $out4), ('--result=' + $res4), $sample4) $ws4 90000
        $extCode = $ex.Code
    }
    $cacheFiles4 = @(Get-PreviewCacheFiles $ws4)
    $cacheLine4 = ''
    if ($cacheFiles4.Count -eq 1) { $cacheLine4 = (([IO.File]::ReadAllText($cacheFiles4[0].FullName, [Text.Encoding]::UTF8)) -split "`r?`n")[0] }
    $tokens4 = @($archiveDirToken, $archiveFileToken, 'e2e-encrypted', $sample4, $master, $archivePassword, $vaultRestart)
    $scan4a = Scan-PreviewCache $ws4 $tokens4
    $e2eExtractOk = ($rem4.Code -eq 0) -and ($extCode -eq 0) -and (Test-Path -LiteralPath $extracted4) -and ($cacheFiles4.Count -ge 1) -and ($cacheLine4 -eq 'r2') -and (@($cacheFiles4 | Where-Object { $_.Name -notmatch '^preview_[0-9A-F]{8}\.cache$' }).Count -eq 0) -and ($scan4a.Hits.Count -eq 0)
    try {
        $h = Start-Preview $ws4 $sample4
        $shownResult = $false; $noPrompt = $false; $treeOk = $false
        try {
            $names = Wait-TreeContains $ws4 ([regex]::Escape($archiveDirToken)) 45 $true 'SmartZip - 解锁密码库'
            $treeOk = (@($names | Where-Object { [string]$_ -match [regex]::Escape($archiveDirToken) }).Count -gt 0)
            $noPrompt = $true
        } catch { Log ('case4 preview wait error: ' + $_.Exception.Message) }
        $texts4 = Wait-TextLike $ws4 '上次实际解压产物' 10
        $viewResult = ($texts4 -match '上次实际解压产物')
        $shownResult = $noPrompt -and $treeOk -and $viewResult
        $liveNoteShown = ($texts4 -match '不是上次实际解压结果')
        Save-WindowShot (Get-PreviewWindow) 'ui-e2e-protected-result' | Out-Null
        Report 'ui_protected_extract_r2_cache_preview_defaults_to_last_actual_result' ($e2eExtractOk -and $shownResult -and (-not $liveNoteShown))
            ("extract=$extCode file=$(Test-Path -LiteralPath $extracted4) cacheCount=$($cacheFiles4.Count) fmt=$cacheLine4 scanHits=$($scan4a.Hits.Count) noPrompt=$noPrompt tree=$treeOk view=$viewResult")
        $scan4b = Scan-PreviewCache $ws4 $tokens4
        $nonResult4 = @($scan4b.Files | Where-Object {
            $txt = [IO.File]::ReadAllText($_.FullName, [Text.Encoding]::UTF8)
            -not ($txt.StartsWith("r2`n") -or $txt.StartsWith("r2`r`n"))
        })
        Report 'ui_protected_preview_writes_no_plaintext_tree_or_listing_cache' ($scan4b.Hits.Count -eq 0 -and $nonResult4.Count -eq 0)
            ("files=" + ((@($scan4b.Files | ForEach-Object Name)) -join ',') + " scanHits=$($scan4b.Hits.Count) nonR2=$($nonResult4.Count)")
        Close-PreviewWindow
        # 设置页「清理预览缓存」同一入口 PreviewCacheClear：必须删除全部 preview_*.cache（含 r2 结果缓存）
        $clear = Invoke-Ahk @('clear-cache')
        $clearedCount = 0
        if ($clear.Out -match 'CLEARED\|(\d+)') { $clearedCount = [int]$Matches[1] }
        $afterClearFiles = @(Get-PreviewCacheFiles $ws4)
        Report 'ui_clear_preview_cache_removes_r2_result_cache' ($clear.Code -eq 0 -and $clearedCount -ge 1 -and $afterClearFiles.Count -eq 0)
            ("exit=$($clear.Code) cleared=$clearedCount remain=$($afterClearFiles.Count)")
        # 清理后重开同一加密包：不再显示旧结果，显示实时「预计解压结构」并明确说明非上次实际结果
        $h = Start-Preview $ws4 $sample4
        $liveTreeOk = $false; $liveNoteOk = $false; $notResultView = $false; $noPrompt2 = $false
        try {
            $names2 = Wait-TreeContains $ws4 ([regex]::Escape($archiveDirToken)) 45 $true 'SmartZip - 解锁密码库'
            $liveTreeOk = (@($names2 | Where-Object { [string]$_ -match [regex]::Escape($archiveDirToken) }).Count -gt 0)
            $noPrompt2 = $true
        } catch { Log ('case4 after-clear preview wait error: ' + $_.Exception.Message) }
        $textsLive = Wait-TextLike $ws4 '不是上次实际解压结果' 15
        $liveNoteOk = ($textsLive -match '不是上次实际解压结果') -and ($textsLive -match '预计解压结构')
        $notResultView = ($textsLive -notmatch '上次实际解压产物')
        Save-WindowShot (Get-PreviewWindow) 'ui-e2e-live-projected-structure' | Out-Null
        Report 'ui_after_clear_shows_live_projected_structure_with_clear_wording' ($liveTreeOk -and $liveNoteOk -and $notResultView -and $noPrompt2)
            ("tree=$liveTreeOk note=$liveNoteOk notResult=$notResultView noPrompt=$noPrompt2")
        $scan4c = Scan-PreviewCache $ws4 $tokens4
        Report 'ui_protected_encrypted_preview_after_clear_writes_no_plaintext_tree_cache' ($scan4c.Scanned -eq 0 -and $scan4c.Hits.Count -eq 0)
            ("cacheFiles=$($scan4c.Scanned) hits=$($scan4c.Hits.Count)")
        Close-PreviewWindow
    } catch {
        Report 'ui_protected_e2e_and_clear_flow' $false $_.Exception.Message
    } finally {
        Stop-Workspace $ws4
    }

    # ---------- Case 5: 未开启密码库保护（明文密码库配置）：加密包预览仍不写明文树/目录缓存 ----------
    $ws5 = New-Workspace 'unprotected-preview'
    $workspaces.Add($ws5)
    Write-WorkspaceIni $ws5 $vaultUnprotected
    $sample5 = Join-Path $ws5 'unprotected-encrypted.7z'
    Copy-Item -LiteralPath $encArchive $sample5 -Force
    $tokens5 = @($archiveDirToken, $archiveFileToken, 'unprotected-encrypted', $sample5, $archivePassword)
    try {
        $h = Start-Preview $ws5 $sample5
        $tree5 = $false; $note5 = $false; $notResult5 = $false
        try {
            $names5 = Wait-TreeContains $ws5 ([regex]::Escape($archiveDirToken)) 45 $true 'SmartZip - 输入压缩包密码'
            $tree5 = (@($names5 | Where-Object { [string]$_ -match [regex]::Escape($archiveDirToken) }).Count -gt 0)
        } catch { Log ('case5 preview wait error: ' + $_.Exception.Message) }
        $texts5 = Wait-TextLike $ws5 '不是上次实际解压结果' 15
        $note5 = ($texts5 -match '不是上次实际解压结果')
        $notResult5 = ($texts5 -notmatch '上次实际解压产物')
        $scan5 = Scan-PreviewCache $ws5 $tokens5
        Save-WindowShot (Get-PreviewWindow) 'ui-unprotected-live-structure' | Out-Null
        Report 'ui_unprotected_encrypted_preview_no_plaintext_tree_cache_and_live_wording' ($tree5 -and $note5 -and $notResult5 -and $scan5.Scanned -eq 0 -and $scan5.Hits.Count -eq 0)
            ("tree=$tree5 note=$note5 notResult=$notResult5 cacheFiles=$($scan5.Scanned) hits=$($scan5.Hits.Count)")
        Close-PreviewWindow
    } catch {
        Report 'ui_unprotected_encrypted_preview_flow' $false $_.Exception.Message
    } finally {
        Stop-Workspace $ws5
    }
} catch {
    Report 'ui_unexpected_error' $false $_.Exception.Message
} finally {
    foreach ($ws in $workspaces) { try { Stop-Workspace $ws } catch { } }
    foreach ($vf in $vaultFiles) { try { $null = Invoke-Ahk @('forget-vault', $vf) 15000 } catch { } }
}
try {
    [IO.File]::WriteAllText((Join-Path $OutDir 'summary.log'), ((Get-Content -LiteralPath $logPath -ErrorAction SilentlyContinue) -join "`r`n") + "`r`n", (New-Object System.Text.UTF8Encoding($false)))
} catch { }
if ($script:failed -gt 0) { exit 1 }
exit 0
