# Targeted headless checks for item 258: event-driven directory change notifications.
# Covers real-time change triggering with the stability window preserved, UNC/mixed degraded
# polling, settings-change handle rebuild, and handle cleanup on graceful exit.
# Synthetic fixtures only.
param(
    [Parameter(Mandatory)][string]$Package,
    [string]$OutDir = ''
)
$ErrorActionPreference = 'Stop'
# 统一隔离 LOCALAPPDATA/TEMP，测试不得写入真实用户预览缓存目录。
. (Join-Path $PSScriptRoot 'isolate-test-env.ps1')
$null = Initialize-TestIsolation -Name 'test-item258-watch-events'
# 测试夹具删除走永久删除，避免污染真实回收站（产品正常运行时无此变量）。
$env:SMARTZIP_TEST_PERMANENT_DELETE = '1'
$packagePath = (Resolve-Path -LiteralPath $Package).Path
if (!$OutDir) { $OutDir = Join-Path ([IO.Path]::GetTempPath()) ('sz-item258-' + [guid]::NewGuid().ToString('N')) }
$OutDir = [IO.Path]::GetFullPath($OutDir)
if (Test-Path -LiteralPath $OutDir) { Remove-Item -LiteralPath $OutDir -Recurse -Force }
New-Item -ItemType Directory -Path $OutDir -Force | Out-Null

$ws = Join-Path $OutDir 'workspace'
New-Item -ItemType Directory -Path $ws -Force | Out-Null
Copy-Item -LiteralPath (Join-Path $packagePath 'SmartZip.exe') (Join-Path $ws 'SmartZip.exe') -Force
Copy-Item -LiteralPath (Join-Path $packagePath '7-zip') (Join-Path $ws '7-zip') -Recurse -Force
$exe = Join-Path $ws 'SmartZip.exe'
$sz7 = Join-Path $ws '7-zip\7z.exe'
$local = Join-Path $ws 'localappdata'
New-Item -ItemType Directory -Path $local -Force | Out-Null
$enc = New-Object System.Text.UTF8Encoding($false)

Add-Type -ErrorAction SilentlyContinue -TypeDefinition @"
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Text;
public static class SzWin258 {
    public delegate bool EnumProc(IntPtr h, IntPtr l);
    [DllImport("user32.dll")] static extern bool EnumWindows(EnumProc p, IntPtr l);
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetWindowText(IntPtr h, StringBuilder b, int n);
    [DllImport("user32.dll")] static extern bool PostMessage(IntPtr h, uint msg, IntPtr w, IntPtr l);
    public static IntPtr FindByTitle(uint target, string title) {
        IntPtr found = IntPtr.Zero;
        EnumWindows((h, l) => {
            uint pid; GetWindowThreadProcessId(h, out pid);
            if (pid != target) return true;
            var sb = new StringBuilder(512); GetWindowText(h, sb, sb.Capacity);
            if (sb.ToString() == title) { found = h; return false; }
            return true;
        }, IntPtr.Zero);
        return found;
    }
    public static bool CloseByTitle(uint target, string title) {
        var h = FindByTitle(target, title);
        if (h == IntPtr.Zero) return false;
        return PostMessage(h, 0x0010, IntPtr.Zero, IntPtr.Zero);
    }
}
"@

function New-Zip([string]$archive, [string]$sourceDir, [string[]]$items) {
    Push-Location $sourceDir
    try {
        $out = & $sz7 a -tzip $archive @items 2>&1
        if ($LASTEXITCODE -ne 0) { throw ("7z failed: " + ($out -join "`n")) }
    } finally { Pop-Location }
}
function Read-Text([string]$path) {
    if (!(Test-Path -LiteralPath $path)) { return '' }
    for ($attempt = 0; $attempt -lt 20; $attempt++) {
        try {
            $share = [IO.FileShare]::ReadWrite -bor [IO.FileShare]::Delete
            $stream = [IO.File]::Open($path, [IO.FileMode]::Open, [IO.FileAccess]::Read, $share)
            try {
                $reader = New-Object IO.StreamReader($stream, [Text.Encoding]::UTF8)
                try { return $reader.ReadToEnd() } finally { $reader.Dispose() }
            } finally { $stream.Dispose() }
        } catch [IO.IOException] {
            Start-Sleep -Milliseconds 50
        }
    }
    return [IO.File]::ReadAllText($path, [Text.Encoding]::UTF8)
}
function Write-Ini([string]$dirsBlock, [int]$interval = 3, [int]$stable = 3, [int]$recursive = 0) {
    $ini = @"
[set]
zipDir=$ws\7-zip
icon=
autoUpdate=0
resultNotify=0
openFolderAfter=0
mojibakeFix=0
winrarFallback=0
bsdtarFallback=0
extractToSameNameFolder=0
extractPrecheck=0
delSource=0
addDir2Pass=0
dynamicPassSort=1
autoAddPass=0
logLevel=5
watchEnabled=1
watchNotifyStartup=0
watchNotifyExtractStart=0
watchNotifyExtractDone=0
watchAuto=1
watchRecursive=$recursive
watchInterval=$interval
watchStable=$stable
"@ + "`r`n" + $dirsBlock + "`r`n"
    [IO.File]::WriteAllText((Join-Path $ws 'SmartZip.ini'), $ini, $enc)
}
function Read-Mode {
    $path = Join-Path $local 'SmartZip\watch-mode.txt'
    $info = @{ mode = ''; realtime = 0; polling = 0; degraded = '' }
    $text = Read-Text $path
    foreach ($line in ($text -split '\r?\n')) {
        if ($line -match '^mode=(.*)$') { $info.mode = $Matches[1] }
        elseif ($line -match '^realtime=(\d+)$') { $info.realtime = [int]$Matches[1] }
        elseif ($line -match '^polling=(\d+)$') { $info.polling = [int]$Matches[1] }
        elseif ($line -match '^degraded=(.*)$') { $info.degraded = $Matches[1] }
    }
    return $info
}
function Start-Watcher {
    $oldLocal = $env:LOCALAPPDATA
    $env:LOCALAPPDATA = $local
    . (Join-Path $PSScriptRoot 'watch-test-session.ps1'); Start-SmartZipWatchTestSession
    try {
        Remove-Item -LiteralPath (Join-Path $local 'SmartZip\watch.pid') -Force -ErrorAction SilentlyContinue
        Remove-Item -LiteralPath (Join-Path $local 'SmartZip\watch-mode.txt') -Force -ErrorAction SilentlyContinue
        return Start-Process -FilePath $exe -ArgumentList '--watch' -WorkingDirectory $ws -PassThru -WindowStyle Hidden
    } finally {
        $env:LOCALAPPDATA = $oldLocal
    }
}
function Wait-Until([scriptblock]$probe, [int]$seconds) {
    $deadline = [DateTime]::UtcNow.AddSeconds($seconds)
    while ([DateTime]::UtcNow -lt $deadline) {
        try { if (& $probe) { return $true } } catch { }
        Start-Sleep -Milliseconds 150
    }
    try { return [bool](& $probe) } catch { return $false }
}
function Wait-File([string]$path, [int]$seconds) {
    return Wait-Until { Test-Path -LiteralPath $path } $seconds
}
function Stop-ProcessSafe($proc) {
    if ($proc -and -not $proc.HasExited) { try { $proc.Kill(); $proc.WaitForExit(3000) | Out-Null } catch {} }
}

$failed = 0
function Report([string]$name, [bool]$ok, [string]$detail) {
    Write-Output ("CASE|$name|" + $(if ($ok) { 'PASS' } else { 'FAIL' }) + "|$detail")
    if (!$ok) { $script:failed++ }
}

# ---------- 258-1: event notification triggers check immediately; stability window still required ----------
$wp = $null
try {
    $d = Join-Path $OutDir 'realtime'
    $dirA = Join-Path $d 'watch-a'
    $src = Join-Path $d 'src'
    $stage = Join-Path $d 'stage'
    New-Item -ItemType Directory -Path $dirA, $src, $stage -Force | Out-Null
    Set-Content -LiteralPath (Join-Path $src 'event.txt') -Value 'event-ok' -Encoding ASCII
    New-Zip (Join-Path $stage 'event.zip') $src @('event.txt')
    Write-Ini "[watchDirs]`r`n1=$dirA" 3600 3 0
    $wp = Start-Watcher
    $modeReady = Wait-Until { $m = Read-Mode; $m.mode -eq 'realtime' -and $m.realtime -eq 1 } 8
    Start-Sleep -Milliseconds 500
    $sw = [Diagnostics.Stopwatch]::StartNew()
    Copy-Item -LiteralPath (Join-Path $stage 'event.zip') (Join-Path $dirA 'event.zip') -Force
    $extracted = Wait-File (Join-Path $dirA 'event.txt') 12
    $elapsed = [math]::Round($sw.Elapsed.TotalSeconds, 2)
    $ok = $modeReady -and $extracted -and ($elapsed -ge 2.0) -and ($elapsed -le 10.0)
    Report 'event_immediate_stability' $ok ("modeReady=" + $modeReady + " extracted=" + $extracted + " elapsedSec=" + $elapsed)
} catch { Report 'event_immediate_stability' $false $_.Exception.Message }
finally { Stop-ProcessSafe $wp; $wp = $null }

# ---------- 258-2: UNC path degrades to polling and still discovers new archives ----------
try {
    $d = Join-Path $OutDir 'unc'
    $dirLocal = Join-Path $d 'watch-unc'
    $src = Join-Path $d 'src'
    $stage = Join-Path $d 'stage'
    New-Item -ItemType Directory -Path $dirLocal, $src, $stage -Force | Out-Null
    Set-Content -LiteralPath (Join-Path $src 'unc.txt') -Value 'unc-ok' -Encoding ASCII
    New-Zip (Join-Path $stage 'unc.zip') $src @('unc.txt')
    $uncPath = '\\localhost\' + $dirLocal.Substring(0, 1) + '$' + $dirLocal.Substring(2)
    if (!(Test-Path -LiteralPath $uncPath)) { throw ('UNC admin share path unavailable: ' + $uncPath) }
    Write-Ini "[watchDirs]`r`n1=$uncPath" 3 3 0
    $wp = Start-Watcher
    $modeReady = Wait-Until { $m = Read-Mode; $m.mode -eq 'polling' -and $m.realtime -eq 0 -and $m.polling -eq 1 } 8
    Copy-Item -LiteralPath (Join-Path $stage 'unc.zip') (Join-Path $dirLocal 'unc.zip') -Force
    $extracted = Wait-File (Join-Path $dirLocal 'unc.txt') 18
    $ok = $modeReady -and $extracted
    Report 'unc_degrades_polling' $ok ("modeReady=" + $modeReady + " extracted=" + $extracted)
} catch { Report 'unc_degrades_polling' $false $_.Exception.Message }
finally { Stop-ProcessSafe $wp; $wp = $null }

# ---------- 258-3: mixed local realtime + UNC polling both discover archives ----------
try {
    $d = Join-Path $OutDir 'mixed'
    $localDir = Join-Path $d 'local'
    $uncLocal = Join-Path $d 'unc'
    $src = Join-Path $d 'src'
    $stage = Join-Path $d 'stage'
    New-Item -ItemType Directory -Path $localDir, $uncLocal, $src, $stage -Force | Out-Null
    Set-Content -LiteralPath (Join-Path $src 'local.txt') -Value 'local-ok' -Encoding ASCII
    Set-Content -LiteralPath (Join-Path $src 'remote.txt') -Value 'remote-ok' -Encoding ASCII
    New-Zip (Join-Path $stage 'local.zip') $src @('local.txt')
    New-Zip (Join-Path $stage 'remote.zip') $src @('remote.txt')
    $uncPath = '\\localhost\' + $uncLocal.Substring(0, 1) + '$' + $uncLocal.Substring(2)
    Write-Ini ("[watchDirs]`r`n1=$localDir`r`n2=$uncPath") 3 3 0
    $wp = Start-Watcher
    $modeReady = Wait-Until { $m = Read-Mode; $m.mode -eq 'mixed' -and $m.realtime -eq 1 -and $m.polling -eq 1 -and $m.degraded -ne '' } 8
    Start-Sleep -Milliseconds 500
    $sw = [Diagnostics.Stopwatch]::StartNew()
    Copy-Item -LiteralPath (Join-Path $stage 'local.zip') (Join-Path $localDir 'local.zip') -Force
    $localOk = Wait-File (Join-Path $localDir 'local.txt') 12
    $localElapsed = [math]::Round($sw.Elapsed.TotalSeconds, 2)
    Copy-Item -LiteralPath (Join-Path $stage 'remote.zip') (Join-Path $uncLocal 'remote.zip') -Force
    $remoteOk = Wait-File (Join-Path $uncLocal 'remote.txt') 18
    $ok = $modeReady -and $localOk -and $remoteOk -and ($localElapsed -le 10.0)
    Report 'mixed_realtime_polling' $ok ("modeReady=" + $modeReady + " local=" + $localOk + " localSec=" + $localElapsed + " remote=" + $remoteOk)
} catch { Report 'mixed_realtime_polling' $false $_.Exception.Message }
finally { Stop-ProcessSafe $wp; $wp = $null }

# ---------- 258-4: settings change rebuilds notification handles; graceful exit releases them ----------
try {
    $d = Join-Path $OutDir 'rebuild'
    $dirA = Join-Path $d 'dirA'
    $dirB = Join-Path $d 'dirB'
    $src = Join-Path $d 'src'
    $stage = Join-Path $d 'stage'
    New-Item -ItemType Directory -Path $dirA, $dirB, $src, $stage -Force | Out-Null
    Set-Content -LiteralPath (Join-Path $src 'b.txt') -Value 'b-ok' -Encoding ASCII
    New-Zip (Join-Path $stage 'b.zip') $src @('b.txt')
    Write-Ini "[watchDirs]`r`n1=$dirA" 3600 3 0
    $wp = Start-Watcher
    $modeReady = Wait-Until { $m = Read-Mode; $m.mode -eq 'realtime' -and $m.realtime -eq 1 } 8
    $pidPath = Join-Path $local 'SmartZip\watch.pid'
    $pidOk = Wait-Until { (Read-Text $pidPath).Trim() -ne '' } 5
    Start-Sleep -Milliseconds 400
    # Change watched folder externally while sleeping on the long fallback interval.
    Write-Ini "[watchDirs]`r`n1=$dirB" 3600 3 0
    Start-Sleep -Milliseconds 600
    Copy-Item -LiteralPath (Join-Path $stage 'b.zip') (Join-Path $dirB 'b.zip') -Force
    $extracted = Wait-File (Join-Path $dirB 'b.txt') 12
    Start-Sleep -Milliseconds 500
    $wp.Refresh()
    $baselineHandles = $wp.HandleCount

    # Toggle the watched folder several times and ensure handles are released/rebuilt without leaking.
    for ($i = 0; $i -lt 8; $i++) {
        $target = if ($i % 2 -eq 0) { $dirA } else { $dirB }
        Write-Ini "[watchDirs]`r`n1=$target" 3600 3 0
        Start-Sleep -Milliseconds 350
    }
    Start-Sleep -Milliseconds 400
    $wp.Refresh()
    $handleCount = $wp.HandleCount

    # Graceful stop via the same hidden-window close message used by StopWatcher.
    $closed = [SzWin258]::CloseByTitle([uint32]$wp.Id, 'SmartZip 目录监视')
    $exited = $wp.WaitForExit(4000)
    $modeFileGone = -not (Test-Path -LiteralPath (Join-Path $local 'SmartZip\watch-mode.txt'))
    $ok = $modeReady -and $pidOk -and $extracted -and ($handleCount -le ($baselineHandles + 6)) -and $closed -and $exited -and $modeFileGone
    Report 'settings_change_rebuild_and_cleanup' $ok ("modeReady=" + $modeReady + " extracted=" + $extracted + " handlesBase=" + $baselineHandles + " handlesAfter=" + $handleCount + " closed=" + $closed + " exited=" + $exited + " modeFileGone=" + $modeFileGone)
} catch { Report 'settings_change_rebuild_and_cleanup' $false $_.Exception.Message }
finally { Stop-ProcessSafe $wp; $wp = $null }

if ($failed -gt 0) { exit 1 }
