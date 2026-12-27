# Targeted headless checks for item 234 (relative paths, watcher settings, silent GUI, network vault timeout).
# Preview cache (234-4) is verified in the GUI/VM test. Synthetic fixtures only.
param(
    [Parameter(Mandatory)][string]$Package,
    [string]$OutDir = ''
)
$ErrorActionPreference = 'Stop'
# 统一隔离 LOCALAPPDATA/TEMP，测试不得写入真实用户预览缓存目录。
. (Join-Path $PSScriptRoot 'isolate-test-env.ps1')
$null = Initialize-TestIsolation -Name 'test-item234-fixes'
# 测试夹具删除走永久删除，避免污染真实回收站（产品正常运行时无此变量）。
$env:SMARTZIP_TEST_PERMANENT_DELETE = '1'
$packagePath = (Resolve-Path -LiteralPath $Package).Path
if (!$OutDir) { $OutDir = Join-Path ([IO.Path]::GetTempPath()) ('sz-item234-' + [guid]::NewGuid().ToString('N')) }
$OutDir = [IO.Path]::GetFullPath($OutDir)
if (Test-Path -LiteralPath $OutDir) { Remove-Item -LiteralPath $OutDir -Recurse -Force }
New-Item -ItemType Directory -Path $OutDir -Force | Out-Null

$ws = Join-Path $OutDir 'workspace'
New-Item -ItemType Directory -Path $ws -Force | Out-Null
Copy-Item -LiteralPath (Join-Path $packagePath 'SmartZip.exe') (Join-Path $ws 'SmartZip.exe') -Force
Copy-Item -LiteralPath (Join-Path $packagePath '7-zip') (Join-Path $ws '7-zip') -Recurse -Force
if (Test-Path -LiteralPath (Join-Path $packagePath 'SmartZip.Settings.exe')) {
    Copy-Item -LiteralPath (Join-Path $packagePath 'SmartZip.Settings.exe') (Join-Path $ws 'SmartZip.Settings.exe') -Force
}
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
public static class SzWinEnum {
    public delegate bool EnumProc(IntPtr h, IntPtr l);
    [DllImport("user32.dll")] static extern bool EnumWindows(EnumProc p, IntPtr l);
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetWindowText(IntPtr h, StringBuilder b, int n);
    [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr h);
    public static string[] VisibleTitles(uint[] pids) {
        var wanted = new HashSet<uint>(pids);
        var result = new List<string>();
        EnumWindows((h, l) => {
            uint pid; GetWindowThreadProcessId(h, out pid);
            if (!wanted.Contains(pid) || !IsWindowVisible(h)) return true;
            var sb = new StringBuilder(512);
            GetWindowText(h, sb, sb.Capacity);
            if (sb.Length > 0) result.Add(sb.ToString());
            return true;
        }, IntPtr.Zero);
        return result.ToArray();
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
function Read-Result([string]$path) {
    if (!(Test-Path -LiteralPath $path)) { return $null }
    try { return (Get-Content -LiteralPath $path -Raw -Encoding UTF8 | ConvertFrom-Json) } catch { return $null }
}
function Read-Text([string]$path) {
    # 监视进程可能正在追加日志；短暂共享冲突时重试，避免把写入竞态误判为用例失败。
    for ($i = 0; $i -lt 12; $i++) {
        if (!(Test-Path -LiteralPath $path)) { return '' }
        try { return [IO.File]::ReadAllText($path, [Text.Encoding]::UTF8) } catch { Start-Sleep -Milliseconds 100 }
    }
    return ''
}
function Invoke-Sz([string]$argLine, [string]$workingDir, [int]$timeoutSec = 30, [bool]$trackWindows = $false) {
    $oldLocal = $env:LOCALAPPDATA
    $env:LOCALAPPDATA = $local
    try {
        $p = Start-Process -FilePath $exe -ArgumentList $argLine -WorkingDirectory $workingDir -PassThru -WindowStyle Hidden
        $saw = New-Object 'System.Collections.Generic.List[string]'
        $deadline = [DateTime]::UtcNow.AddSeconds($timeoutSec)
        while (-not $p.HasExited -and [DateTime]::UtcNow -lt $deadline) {
            if ($trackWindows) {
                try {
                    $titles = [SzWinEnum]::VisibleTitles([uint32[]]@([uint32]$p.Id))
                    foreach ($t in $titles) { if (!$saw.Contains($t)) { $saw.Add($t) } }
                } catch {}
            }
            Start-Sleep -Milliseconds 10
        }
        $exited = $p.HasExited
        if (-not $exited) { try { $p.Kill() } catch {} }
    } finally { $env:LOCALAPPDATA = $oldLocal }
    $code = if ($exited) { $p.ExitCode } else { 'TIMEOUT' }
    return [pscustomobject]@{ Exited = $exited; Code = $code; Titles = @($saw.ToArray()) }
}

$failed = 0
function Report([string]$name, [bool]$ok, [string]$detail) {
    Write-Output ("CASE|$name|" + $(if ($ok) { 'PASS' } else { 'FAIL' }) + "|$detail")
    if (!$ok) { $script:failed++ }
}

# ---------- 234-1: relative paths resolve against program dir (same as SettingsPathCheck) ----------
try {
    $d = Join-Path $OutDir 'rel'
    New-Item -ItemType Directory -Path (Join-Path $d 'src'), (Join-Path $ws 'reltarget'), (Join-Path $ws 'relcopy'), (Join-Path $d 'cwd') -Force | Out-Null
    Set-Content -LiteralPath (Join-Path $d 'src\hello.txt') -Value 'hello-relative' -Encoding ASCII
    New-Zip (Join-Path $d 'rel.zip') (Join-Path $d 'src') @('hello.txt')
    [IO.File]::WriteAllText((Join-Path $ws 'SmartZip.ini'), @"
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
targetDir=reltarget
copyTo=1
copyToDir=relcopy
delSource=0
addDir2Pass=0
dynamicPassSort=1
autoAddPass=0
logLevel=5
cmdLog=1
"@ + "`r`n", $enc)
    $resPath = Join-Path $d 'res.json'
    $r = Invoke-Sz ('x --notify=off --open-folder=off --layout=direct --result="' + $resPath + '" "' + (Join-Path $d 'rel.zip') + '"') (Join-Path $d 'cwd')
    $json = Read-Result $resPath
    $targetFile = Join-Path $ws 'reltarget\hello.txt'
    $copyFile = Join-Path $ws 'relcopy\hello.txt'
    $badTarget = Join-Path $d 'cwd\reltarget\hello.txt'
    $ok = $r.Exited -and ($r.Code -eq 0) -and $json -and ($json.status -eq 'ok') -and
        (Test-Path -LiteralPath $targetFile) -and (Test-Path -LiteralPath $copyFile) -and !(Test-Path -LiteralPath $badTarget)
    Report 'relative_target_and_copy_resolve_program_dir' $ok ("exit=" + $r.Code + " target=" + (Test-Path -LiteralPath $targetFile) + " copy=" + (Test-Path -LiteralPath $copyFile) + " cwdLeak=" + (Test-Path -LiteralPath $badTarget))

    # relative passDictFile must resolve against program dir, even when cwd is elsewhere
    $encoded = [Text.Encoding]::UTF8.GetBytes('relfilepass')
    [IO.File]::WriteAllBytes((Join-Path $d 'src\pw.zip'), [byte[]]@())
    Push-Location (Join-Path $d 'src')
    try { & $sz7 a -tzip -prelfilepass (Join-Path $d 'pw.zip') 'hello.txt' | Out-Null } finally { Pop-Location }
    [IO.File]::WriteAllText((Join-Path $ws 'reldict.txt'), "wrongpass`r`nrelfilepass`r`n", $enc)
    [IO.File]::WriteAllText((Join-Path $ws 'SmartZip.ini'), @"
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
passDictFile=reldict.txt
delSource=0
addDir2Pass=0
dynamicPassSort=1
autoAddPass=0
logLevel=5
cmdLog=1
"@ + "`r`n", $enc)
    $outD = Join-Path $d 'dictout'; New-Item -ItemType Directory -Path $outD -Force | Out-Null
    $resD = Join-Path $d 'resdict.json'
    $rD = Invoke-Sz ('x --notify=off --open-folder=off --layout=direct --result="' + $resD + '" --output="' + $outD + '" "' + (Join-Path $d 'pw.zip') + '"') (Join-Path $d 'cwd')
    $jsonD = Read-Result $resD
    $okD = $rD.Exited -and ($rD.Code -eq 0) -and $jsonD -and ($jsonD.status -eq 'ok') -and (Test-Path -LiteralPath (Join-Path $outD 'hello.txt'))
    Report 'relative_dict_file_resolves_program_dir' $okD ("exit=" + $rD.Code + " status=" + $(if ($jsonD) { $jsonD.status } else { 'no-json' }))
} catch { Report 'relative_suite' $false $_.Exception.Message }

# ---------- 234-2: watcher wakes/restarts when interval/watch dir settings change ----------
try {
    $d = Join-Path $OutDir 'watch'
    $dirA = Join-Path $d 'dirA'; $dirB = Join-Path $d 'dirB'; $outW = Join-Path $d 'out'
    New-Item -ItemType Directory -Path $dirA, $dirB, $outW, (Join-Path $d 'src') -Force | Out-Null
    Set-Content -LiteralPath (Join-Path $d 'src\watch.txt') -Value 'watch-ok' -Encoding ASCII
    $watchZip = Join-Path $dirB 'watch.zip'
    New-Zip $watchZip (Join-Path $d 'src') @('watch.txt')
    Remove-Item -LiteralPath $watchZip -Force
    $iniPath = Join-Path $ws 'SmartZip.ini'
    $iniBase = @"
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
cmdLog=1
targetDir=$outW
watchEnabled=1
watchNotifyStartup=0
watchNotifyExtractStart=0
watchNotifyExtractDone=0
watchDir=$dirA
watchAuto=1
watchRecursive=0
watchInterval=3600
watchStable=1
"@
    [IO.File]::WriteAllText($iniPath, $iniBase + "`r`n", $enc)
    $oldLocal = $env:LOCALAPPDATA
    $env:LOCALAPPDATA = $local
    . (Join-Path $PSScriptRoot 'watch-test-session.ps1'); Start-SmartZipWatchTestSession
    $wp = $null
    try {
        $wp = Start-Process -FilePath $exe -ArgumentList '--watch' -WorkingDirectory $ws -PassThru -WindowStyle Hidden
        $pidPath = Join-Path $local 'SmartZip\watch.pid'
        $startDeadline = [DateTime]::UtcNow.AddSeconds(8)
        while ([DateTime]::UtcNow -lt $startDeadline -and !(Test-Path -LiteralPath $pidPath) -and -not $wp.HasExited) { Start-Sleep -Milliseconds 100 }
        Start-Sleep -Milliseconds 800
        # Change watchDir + interval while watcher is sleeping on the 1h interval, then drop an archive into new dir.
        $changed = $iniBase.Replace("watchDir=$dirA", "watchDir=$dirB").Replace('watchInterval=3600', 'watchInterval=3')
        [IO.File]::WriteAllText($iniPath, $changed + "`r`n", $enc)
        Push-Location (Join-Path $d 'src')
        try { & $sz7 a -tzip $watchZip 'watch.txt' | Out-Null } finally { Pop-Location }
        $sw = [Diagnostics.Stopwatch]::StartNew()
        $found = $false
        while ($sw.Elapsed.TotalSeconds -lt 14) {
            if (Test-Path -LiteralPath (Join-Path $outW 'watch.txt')) { $found = $true; break }
            if (@(Get-ChildItem -LiteralPath $outW -Recurse -Filter 'watch.txt' -File -ErrorAction SilentlyContinue).Count -gt 0) { $found = $true; break }
            if (@(Get-ChildItem -LiteralPath $dirB -Recurse -Filter 'watch.txt' -File -ErrorAction SilentlyContinue | Where-Object { $_.FullName -ne (Join-Path $dirB 'watch.txt') }).Count -gt 0) { $found = $true; break }
            if ($wp.HasExited) { break }
            Start-Sleep -Milliseconds 150
        }
        $elapsed = [math]::Round($sw.Elapsed.TotalSeconds, 2)
        $logW = Read-Text (Join-Path $local 'SmartZip\watch.log')
        $ok = $found -and ($elapsed -lt 12) -and ($logW -match '开始自动解压')
        Report 'watcher_wakes_on_watchdir_interval_change' $ok ("found=" + $found + " elapsedSec=" + $elapsed + " exited=" + $wp.HasExited + " logStart=" + [bool]($logW -match '开始自动解压'))
    } finally {
        if ($wp -and -not $wp.HasExited) { try { $wp.Kill() } catch {} }
        $env:LOCALAPPDATA = $oldLocal
    }
} catch { Report 'watcher_wakes_on_watchdir_interval_change' $false $_.Exception.Message }

# ---------- 234-3: silent mode must not show check/pass GUI windows ----------
try {
    $d = Join-Path $OutDir 'silentgui'
    New-Item -ItemType Directory -Path (Join-Path $d 'src') -Force | Out-Null
    # 120 MiB file => CheckProgressShow threshold (>10MB) if not silenced.
    $big = Join-Path $d 'src\big.bin'
    $fs = [IO.File]::Open($big, [IO.FileMode]::Create, [IO.FileAccess]::Write)
    try { $fs.SetLength(120MB) } finally { $fs.Close() }
    $bigZip = Join-Path $d 'big.zip'
    Push-Location (Join-Path $d 'src')
    try { & $sz7 a -tzip $bigZip 'big.bin' | Out-Null } finally { Pop-Location }
    [IO.File]::WriteAllText((Join-Path $ws 'SmartZip.ini'), @"
[set]
zipDir=$ws\7-zip
icon=
autoUpdate=0
resultNotify=0
openFolderAfter=0
mojibakeFix=0
winrarFallback=0
bsdtarFallback=0
logLevel=5
cmdLog=1
"@ + "`r`n", $enc)
    $resT = Join-Path $d 't.json'
    $rt = Invoke-Sz ('t --notify=off --result="' + $resT + '" "' + $bigZip + '"') $ws 40 $true
    $jsonT = Read-Result $resT
    $badTitles = @($rt.Titles | Where-Object { $_ -match 'SmartZip - (正在检查|正在试密码|bsdtar|正在准备)' })
    $okT = $rt.Exited -and ($rt.Code -eq 0) -and $jsonT -and ($jsonT.status -eq 'ok') -and ($badTitles.Count -eq 0)
    Report 'silent_check_no_progress_window' $okT ("exit=" + $rt.Code + " status=" + $(if ($jsonT) { $jsonT.status } else { 'no-json' }) + " titles=" + (($rt.Titles | Select-Object -Unique) -join ' | '))

    # Encrypted zip with multiple candidates: PassGuiShow would show "正在试密码" if not silent.
    $srcPw = Join-Path $d 'pw'; New-Item -ItemType Directory -Path $srcPw -Force | Out-Null
    Set-Content -LiteralPath (Join-Path $srcPw 'p.txt') -Value 'pw-ok' -Encoding ASCII
    Push-Location $srcPw
    try { & $sz7 a -tzip -pPass234 ($d + '\pw.zip') 'p.txt' | Out-Null } finally { Pop-Location }
    $dict = Join-Path $d 'dict.txt'
    [IO.File]::WriteAllLines($dict, @('bad1','bad2','bad3','bad4','Pass234'), $enc)
    [IO.File]::WriteAllText((Join-Path $ws 'SmartZip.ini'), @"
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
passDictFile=$dict
addDir2Pass=0
dynamicPassSort=1
autoAddPass=0
logLevel=5
cmdLog=1
"@ + "`r`n", $enc)
    $outP = Join-Path $d 'pwout'; New-Item -ItemType Directory -Path $outP -Force | Out-Null
    $resP = Join-Path $d 'pw.json'
    $rp = Invoke-Sz ('x --notify=off --open-folder=off --layout=direct --result="' + $resP + '" --output="' + $outP + '" "' + (Join-Path $d 'pw.zip') + '"') $ws 25 $true
    $jsonP = Read-Result $resP
    $badP = @($rp.Titles | Where-Object { $_ -match 'SmartZip - (正在检查|正在试密码|bsdtar|正在准备)' })
    $okP = $rp.Exited -and ($rp.Code -eq 0) -and $jsonP -and ($jsonP.status -eq 'ok') -and ($badP.Count -eq 0) -and (Test-Path -LiteralPath (Join-Path $outP 'p.txt'))
    Report 'silent_password_no_progress_window' $okP ("exit=" + $rp.Code + " status=" + $(if ($jsonP) { $jsonP.status } else { 'no-json' }) + " titles=" + (($rp.Titles | Select-Object -Unique) -join ' | '))

    # Silent copy progress window: copyTo with a normal file result must not show "SmartZip - 正在复制".
    $cg = Join-Path $d 'copygui'; $cgSrc = Join-Path $cg 'src'; $cgOut = Join-Path $cg 'out'; $cgCopy = Join-Path $cg 'copy'
    New-Item -ItemType Directory -Path $cgSrc, $cgOut, $cgCopy -Force | Out-Null
    Set-Content -LiteralPath (Join-Path $cgSrc 'copy.txt') -Value 'copy-ok' -Encoding ASCII
    New-Zip (Join-Path $cg 'copy.zip') $cgSrc @('copy.txt')
    [IO.File]::WriteAllText((Join-Path $ws 'SmartZip.ini'), @"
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
copyTo=1
copyToDir=$cgCopy
delSource=0
addDir2Pass=0
dynamicPassSort=1
autoAddPass=0
logLevel=5
cmdLog=1
"@ + "`r`n", $enc)
    $resC = Join-Path $cg 'res.json'
    $rc = Invoke-Sz ('x --notify=off --open-folder=off --layout=direct --result="' + $resC + '" --output="' + $cgOut + '" "' + (Join-Path $cg 'copy.zip') + '"') $ws 25 $true
    $jsonC = Read-Result $resC
    $badC = @($rc.Titles | Where-Object { $_ -match 'SmartZip - (正在复制|正在检查|正在试密码|bsdtar|正在准备)' })
    $okC = $rc.Exited -and ($rc.Code -eq 0) -and $jsonC -and ($jsonC.status -eq 'ok') -and ($badC.Count -eq 0) -and
        (Test-Path -LiteralPath (Join-Path $cgCopy 'copy.txt'))
    Report 'silent_copy_no_progress_window' $okC ("exit=" + $rc.Code + " status=" + $(if ($jsonC) { $jsonC.status } else { 'no-json' }) + " copied=" + (Test-Path -LiteralPath (Join-Path $cgCopy 'copy.txt')) + " titles=" + (($rc.Titles | Select-Object -Unique) -join ' | '))
} catch { Report 'silent_gui_suite' $false $_.Exception.Message }

# ---------- 234-5: unreachable external network vault must use bounded probe, not sync hang ----------
try {
    $d = Join-Path $OutDir 'netvault'
    New-Item -ItemType Directory -Path (Join-Path $d 'src'), (Join-Path $d 'out') -Force | Out-Null
    Set-Content -LiteralPath (Join-Path $d 'src\info.txt') -Value 'network-vault-ok' -Encoding ASCII
    New-Zip (Join-Path $d 'normal.zip') (Join-Path $d 'src') @('info.txt')
    [IO.File]::WriteAllText((Join-Path $ws 'SmartZip.ini'), @"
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
vaultPath=\\192.0.2.1\share\password.txt
delSource=0
addDir2Pass=0
dynamicPassSort=1
autoAddPass=0
logLevel=5
cmdLog=1
"@ + "`r`n", $enc)
    $resN = Join-Path $d 'res.json'
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $rn = Invoke-Sz ('x --notify=off --open-folder=off --layout=direct --result="' + $resN + '" --output="' + (Join-Path $d 'out') + '" "' + (Join-Path $d 'normal.zip') + '"') $ws 30
    $sw.Stop()
    $elapsed = [math]::Round($sw.Elapsed.TotalSeconds, 2)
    $jsonN = Read-Result $resN
    $logN = Read-Text (Join-Path $ws 'SmartZip.log')
    $okN = $rn.Exited -and ($rn.Code -eq 0) -and $jsonN -and ($jsonN.status -eq 'ok') -and ($elapsed -lt 20) -and
        ($logN -match '密码库.*(失败|超时)') -and (Test-Path -LiteralPath (Join-Path $d 'out\info.txt'))
    Report 'unreachable_network_vault_bounded_timeout' $okN ("exit=" + $rn.Code + " elapsedSec=" + $elapsed + " status=" + $(if ($jsonN) { $jsonN.status } else { 'no-json' }) + " note=" + [bool]($logN -match '密码库.*(失败|超时)'))
} catch { Report 'unreachable_network_vault_bounded_timeout' $false $_.Exception.Message }

if ($failed) { exit 1 }
