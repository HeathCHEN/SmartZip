# Targeted headless VM checks for item 273: watcher content exclusion for data/installer
# containers and event preservation while busy extracting.
# Covers: 7z content renamed .dat must not trigger extraction/output/record/log; same-name
# same-MD5 renamed ZIP (.KQ) moved back and forth between watch root and subfolder is
# reprocessed on every re-entry (including fast same-round move); while a larger archive is
# being extracted, directory-event noise overflows a non-pumped 64KB change buffer and another
# processed archive is moved out/back during that time, yet it is still reprocessed afterward
# without re-extracting the large archive in a loop. Synthetic fixtures only; never reads real
# user vaults or archives.
param(
    [Parameter(Mandatory)][string]$Package,
    [string]$OutDir = ''
)
$ErrorActionPreference = 'Stop'
# 统一隔离 LOCALAPPDATA/TEMP，测试不得写入真实用户预览缓存目录。
. (Join-Path $PSScriptRoot 'isolate-test-env.ps1')
$null = Initialize-TestIsolation -Name 'test-item273-watch-guard'
# 测试夹具删除走永久删除，避免污染真实回收站（产品正常运行时无此变量）。
$env:SMARTZIP_TEST_PERMANENT_DELETE = '1'
$packagePath = (Resolve-Path -LiteralPath $Package).Path
if (!$OutDir) { $OutDir = Join-Path ([IO.Path]::GetTempPath()) ('sz-item273-' + [guid]::NewGuid().ToString('N')) }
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

function New-Zip([string]$archive, [string]$sourceDir, [string[]]$items) {
    Push-Location $sourceDir
    try {
        $out = & $sz7 a -tzip $archive @items 2>&1
        if ($LASTEXITCODE -ne 0) { throw ("7z failed: " + ($out -join "`n")) }
    } finally { Pop-Location }
}
function New-7z([string]$archive, [string]$sourceDir, [string[]]$items) {
    Push-Location $sourceDir
    try {
        $out = & $sz7 a -t7z -mx=1 $archive @items 2>&1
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
function Decode-Cache([string]$value) {
    return $value.Replace('%0A', "`n").Replace('%0D', "`r").Replace('%09', "`t").Replace('%25', '%')
}
function Read-Records([string]$path) {
    $records = @()
    if (!(Test-Path -LiteralPath $path)) { return $records }
    $text = Read-Text $path
    if ($text.Length -gt 0 -and $text[0] -eq [char]0xFEFF) { $text = $text.Substring(1) }
    foreach ($line in ($text -split '\r?\n')) {
        if (!$line) { continue }
        $fields = $line -split "`t"
        if ($fields.Count -lt 8 -or $fields[0] -ne 'record') { continue }
        $decoded = @()
        for ($i = 1; $i -le 8; $i++) {
            $v = if ($i -lt $fields.Count) { $fields[$i] } else { '' }
            $decoded += (Decode-Cache $v)
        }
        $records += [pscustomobject]@{
            Time = $decoded[0]; Path = $decoded[1]; Name = $decoded[2]; SourceDir = $decoded[3]
            Result = $decoded[4]; Reason = $decoded[5]; Output = $decoded[6]; Mode = $decoded[7]
        }
    }
    return $records
}
function Read-StateItem([string]$statePath, [string]$itemPath) {
    $text = Read-Text $statePath
    if ($text.Length -gt 0 -and $text[0] -eq [char]0xFEFF) { $text = $text.Substring(1) }
    foreach ($line in ($text -split '\r?\n')) {
        if (!$line) { continue }
        $fields = $line -split "`t"
        if ($fields.Count -lt 6 -or $fields[0] -ne 'item') { continue }
        if ((Decode-Cache $fields[1]) -ieq $itemPath) {
            return [pscustomobject]@{ Status = $fields[3]; Time = $fields[4]; Output = (Decode-Cache $fields[5]) }
        }
    }
    return $null
}
function Write-WatchIni([string]$watchDir, [string]$extra = '') {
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
delWhenHasPass=0
copyTo=0
addDir2Pass=0
dynamicPassSort=1
autoAddPass=0
logLevel=5
cmdLog=0
passProbe=1
passProbeThreads=0
embeddedAuto=1
nesting=1
watchEnabled=1
watchNotifyStartup=0
watchNotifyExtractStart=0
watchNotifyExtractDone=0
watchAuto=1
watchSilent=1
watchRecursive=1
watchInterval=3
watchStable=3
"@
    $ini += "`r`n" + $extra + "`r`n[watchDirs]`r`n1=$watchDir`r`n"
    [IO.File]::WriteAllText((Join-Path $ws 'SmartZip.ini'), $ini, $enc)
    Remove-Item -LiteralPath (Join-Path $ws 'SmartZip.log') -Force -ErrorAction SilentlyContinue
}
function Clear-WatchData {
    foreach ($f in 'watch.pid','watch.log','watch-state.txt','watch-mode.txt','watch-records.txt') {
        Remove-Item -LiteralPath (Join-Path $local ('SmartZip\' + $f)) -Force -ErrorAction SilentlyContinue
    }
}
function Start-Watcher {
    $oldLocal = $env:LOCALAPPDATA
    $env:LOCALAPPDATA = $local
    . (Join-Path $PSScriptRoot 'watch-test-session.ps1'); Start-SmartZipWatchTestSession
    try {
        Clear-WatchData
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
function Wait-UntilFast([scriptblock]$probe, [int]$seconds) {
    $deadline = [DateTime]::UtcNow.AddSeconds($seconds)
    while ([DateTime]::UtcNow -lt $deadline) {
        try { if (& $probe) { return $true } } catch { }
        Start-Sleep -Milliseconds 50
    }
    try { return [bool](& $probe) } catch { return $false }
}
function Stop-ProcessSafe($proc) {
    if ($proc -and -not $proc.HasExited) { try { $proc.Kill(); $proc.WaitForExit(3000) | Out-Null } catch {} }
    $pidFile = Join-Path $local 'SmartZip\watch.pid'
    if (Test-Path -LiteralPath $pidFile) {
        try {
            $value = [int](([IO.File]::ReadAllText($pidFile)).Trim())
            if ($value -gt 0) { Stop-Process -Id $value -Force -ErrorAction SilentlyContinue }
        } catch { }
    }
}
function Get-WatchRecords([string]$name) {
    $records = @(Read-Records (Join-Path $local 'SmartZip\watch-records.txt'))
    return @($records | Where-Object { $_.Name -eq $name })
}

$failed = 0
$wp = $null
$statePath = Join-Path $local 'SmartZip\watch-state.txt'
function Report([string]$name, [bool]$ok, [string]$detail) {
    Write-Output ("CASE|$name|" + $(if ($ok) { 'PASS' } else { 'FAIL' }) + "|$detail")
    if (!$ok) { $script:failed++ }
}

# ---------- 273-1: 7z content renamed .dat is ignored by watcher content scan ----------
try {
    $d = Join-Path $OutDir 'dat-container'
    $watchDir = Join-Path $d 'downloads'
    $datDir = Join-Path $watchDir '达芬奇 20'
    $stage = Join-Path $d 'stage'
    New-Item -ItemType Directory -Path $watchDir, $datDir, "$stage\datpayload" -Force | Out-Null
    Set-Content -LiteralPath (Join-Path $stage 'datpayload\secret.txt') -Value 'should-not-extract-273' -Encoding ASCII
    New-7z (Join-Path $stage 'payload.7z') $stage @('datpayload')
    Copy-Item -LiteralPath (Join-Path $stage 'payload.7z') (Join-Path $stage 'Install Resolve 20.0b.dat') -Force
    $datPath = Join-Path $datDir 'Install Resolve 20.0b.dat'
    Write-WatchIni $watchDir
    $wp = Start-Watcher
    Start-Sleep -Milliseconds 500
    Copy-Item -LiteralPath (Join-Path $stage 'Install Resolve 20.0b.dat') $datPath -Force
    # stable=3s interval=3s: wait through several scans.
    Start-Sleep -Seconds 11
    $alive = -not $wp.HasExited
    $records = @(Read-Records (Join-Path $local 'SmartZip\watch-records.txt'))
    $recCount = @($records | Where-Object { $_.Name -eq 'Install Resolve 20.0b.dat' }).Count
    $state = Read-StateItem $statePath $datPath
    $folderCreated = (Test-Path -LiteralPath (Join-Path $watchDir 'datpayload')) -or
        (Test-Path -LiteralPath (Join-Path $datDir 'datpayload'))
    $secretCreated = (Test-Path -LiteralPath (Join-Path $watchDir 'datpayload\secret.txt')) -or
        (Test-Path -LiteralPath (Join-Path $datDir 'datpayload\secret.txt'))
    $log = Read-Text (Join-Path $local 'SmartZip\watch.log')
    $logMention = $log -match [regex]::Escape('Install Resolve 20.0b.dat')
    Report 'renamed_7z_dat_not_triggered' (
        $alive -and ($recCount -eq 0) -and (-not $state) -and (-not $folderCreated) -and
        (-not $secretCreated) -and (-not $logMention)) (
        "alive=$alive records=$recCount state=$([bool]$state) folder=$folderCreated secret=$secretCreated logMention=$logMention")
} catch { Report 'renamed_7z_dat_not_triggered' $false $_.Exception.Message }
finally { Stop-ProcessSafe $wp; $wp = $null }

# ---------- 273-2: same-name same-MD5 .KQ root<->subdir every re-entry reprocessed ----------
try {
    $d = Join-Path $OutDir 'kq-roundtrip'
    $watchDir = Join-Path $d 'downloads'
    $subDir = Join-Path $watchDir 'zip'
    $stage = Join-Path $d 'stage'
    $parked = Join-Path $d 'parked'
    New-Item -ItemType Directory -Path $watchDir, $subDir, $parked, "$stage\kqout" -Force | Out-Null
    Set-Content -LiteralPath (Join-Path $stage 'kqout\payload.txt') -Value 'kq-roundtrip-273' -Encoding ASCII
    Set-Content -LiteralPath (Join-Path $stage 'kqout\extra.txt') -Value 'kq-roundtrip-extra-273' -Encoding ASCII
    New-Zip (Join-Path $stage 'sample.zip') $stage @('kqout')
    Copy-Item -LiteralPath (Join-Path $stage 'sample.zip') (Join-Path $stage 'sample.KQ') -Force
    Write-WatchIni $watchDir
    $wp = Start-Watcher
    $source = Join-Path $watchDir 'sample.KQ'
    Copy-Item -LiteralPath (Join-Path $stage 'sample.KQ') $source -Force
    $hashBefore = (Get-FileHash -LiteralPath $source -Algorithm MD5).Hash
    $mtimeBefore = (Get-Item -LiteralPath $source).LastWriteTimeUtc.ToString('o')
    $firstDone = Wait-Until {
        $item = Read-StateItem $statePath $source
        return ($item -and $item.Status -eq 'done') -and (@((Get-WatchRecords 'sample.KQ')).Count -ge 1)
    } 30
    # Move into watched subfolder: old root marker must clear, subfolder file is processed again.
    $subSource = Join-Path $subDir 'sample.KQ'
    Move-Item -LiteralPath $source -Destination $subSource -Force
    $subDone = Wait-Until {
        $old = Read-StateItem $statePath $source
        $item = Read-StateItem $statePath $subSource
        $recs = @(Get-WatchRecords 'sample.KQ')
        return (-not $old) -and ($item -and $item.Status -eq 'done') -and (@($recs | Where-Object { $_.Result -eq '已解压' }).Count -ge 2)
    } 30
    $subItem = Read-StateItem $statePath $subSource
    # Move back to watched root: subfolder marker clears and root file is processed again.
    Move-Item -LiteralPath $subSource -Destination $source -Force
    $backDone = Wait-Until {
        $old = Read-StateItem $statePath $subSource
        $item = Read-StateItem $statePath $source
        $recs = @(Get-WatchRecords 'sample.KQ')
        return (-not $old) -and ($item -and $item.Status -eq 'done') -and (@($recs | Where-Object { $_.Result -eq '已解压' }).Count -ge 3)
    } 30
    # Fast same-event-window roundtrip root -> subdir -> root: still reprocessed.
    Move-Item -LiteralPath $source -Destination $subSource -Force
    Move-Item -LiteralPath $subSource -Destination $source -Force
    $fastDone = Wait-Until {
        $item = Read-StateItem $statePath $source
        $recs = @(Get-WatchRecords 'sample.KQ')
        return ($item -and $item.Status -eq 'done') -and (@($recs | Where-Object { $_.Result -eq '已解压' }).Count -ge 4)
    } 35
    Start-Sleep -Milliseconds 500
    $hashAfter = (Get-FileHash -LiteralPath $source -Algorithm MD5).Hash
    $mtimeAfter = (Get-Item -LiteralPath $source).LastWriteTimeUtc.ToString('o')
    $sameFile = ($hashBefore -eq $hashAfter) -and ($mtimeBefore -eq $mtimeAfter)
    $records = @(Get-WatchRecords 'sample.KQ')
    $doneRecords = @($records | Where-Object { $_.Result -eq '已解压' -and $_.Output -and (Test-Path -LiteralPath $_.Output) })
    $recordOk = ($records.Count -ge 4) -and ($doneRecords.Count -ge 4)
    $filesOk = (Test-Path -LiteralPath (Join-Path $watchDir 'kqout\payload.txt')) -or
        (Test-Path -LiteralPath (Join-Path $subDir 'kqout\payload.txt'))
    Report 'same_kq_root_subdir_roundtrip_reprocessed' (
        $firstDone -and $subDone -and $backDone -and $fastDone -and $sameFile -and $recordOk -and $filesOk) (
        "first=$firstDone sub=$subDone back=$backDone fast=$fastDone sameFile=$sameFile " +
        "records=$($records.Count) doneWithOutput=$($doneRecords.Count) " +
        "subOut=$(if ($subItem) { $subItem.Output } else { '' }) files=$filesOk")
} catch { Report 'same_kq_root_subdir_roundtrip_reprocessed' $false $_.Exception.Message }
finally { Stop-ProcessSafe $wp; $wp = $null }

# ---------- 273-3: moves during busy extraction are queued and processed afterward ----------
try {
    $d = Join-Path $OutDir 'busy-extract'
    $watchDir = Join-Path $d 'downloads'
    $stage = Join-Path $d 'stage'
    $parked = Join-Path $d 'parked'
    $bigStage = Join-Path $stage 'bigsrc'
    $bigOutDir = Join-Path $bigStage 'bigout'
    New-Item -ItemType Directory -Path $watchDir, $parked, "$stage\busyout", $bigOutDir -Force | Out-Null
    Set-Content -LiteralPath (Join-Path $stage 'busyout\payload.txt') -Value 'busy-target-273' -Encoding ASCII
    Set-Content -LiteralPath (Join-Path $stage 'busyout\extra.txt') -Value 'busy-target-extra-273' -Encoding ASCII
    New-Zip (Join-Path $stage 'target.zip') $stage @('busyout')
    Copy-Item -LiteralPath (Join-Path $stage 'target.zip') (Join-Path $stage 'busy.KQ') -Force
    # Large archive with many tiny files so extraction blocks the watcher for several seconds.
    $fs = [IO.File]::Open((Join-Path $bigOutDir 'zeros.bin'), 'Create', 'Write')
    try { $fs.SetLength(64MB) } finally { $fs.Close() }
    $noiseCount = 4000
    for ($i = 0; $i -lt $noiseCount; $i++) {
        [IO.File]::WriteAllText((Join-Path $bigOutDir ('f{0:d5}.txt' -f $i)), 'x')
    }
    New-Zip (Join-Path $stage 'big.zip') $bigStage @('bigout')
    Write-WatchIni $watchDir
    $wp = Start-Watcher
    $source = Join-Path $watchDir 'busy.KQ'
    $bigSource = Join-Path $watchDir 'big.zip'
    $t0 = Get-Date
    Copy-Item -LiteralPath (Join-Path $stage 'busy.KQ') $source -Force
    $firstDone = Wait-Until {
        $item = Read-StateItem $statePath $source
        return ($item -and $item.Status -eq 'done') -and (@((Get-WatchRecords 'busy.KQ')).Count -ge 1)
    } 30
    $tFirst = [math]::Round(((Get-Date) - $t0).TotalSeconds, 2)
    $hashBefore = (Get-FileHash -LiteralPath $source -Algorithm MD5).Hash
    Copy-Item -LiteralPath (Join-Path $stage 'big.zip') $bigSource -Force
    $tBigCopy = [math]::Round(((Get-Date) - $t0).TotalSeconds, 2)
    $logPath = Join-Path $local 'SmartZip\watch.log'
    $startToken = '开始自动解压: ' + $bigSource
    $doneToken = '自动解压完成: ' + $bigSource
    $bigStarted = Wait-UntilFast { (Read-Text $logPath).Contains($startToken) } 40
    $tBigStart = [math]::Round(((Get-Date) - $t0).TotalSeconds, 2)
    $movedDuringBusy = $false
    $noiseDoneDuringBusy = $false
    if ($bigStarted) {
        # Fast same-event-window move out/back of the already processed archive while big extraction runs.
        Move-Item -LiteralPath $source -Destination (Join-Path $parked 'busy.KQ') -Force
        Move-Item -LiteralPath (Join-Path $parked 'busy.KQ') -Destination $source -Force
        $logMid = Read-Text $logPath
        $movedDuringBusy = -not $logMid.Contains($doneToken)
        # Generate >64KB of change notifications in the watched tree; without pumping the 64KB
        # buffer overflows and drops the busy.KQ move events above.
        $noiseDir = Join-Path $watchDir 'zznoise'
        New-Item -ItemType Directory -Path $noiseDir -Force | Out-Null
        for ($i = 0; $i -lt 1600; $i++) {
            [IO.File]::WriteAllText((Join-Path $noiseDir ('n{0:d4}.tmp' -f $i)), 'n')
        }
        Remove-Item -LiteralPath $noiseDir -Recurse -Force
        $logAfterNoise = Read-Text $logPath
        $noiseDoneDuringBusy = -not $logAfterNoise.Contains($doneToken)
    }
    $bigDone = Wait-Until {
        $item = Read-StateItem $statePath $bigSource
        return ($item -and $item.Status -eq 'done') -and (Test-Path -LiteralPath (Join-Path $watchDir 'bigout\f00000.txt'))
    } 120
    $targetAgain = Wait-Until {
        $item = Read-StateItem $statePath $source
        $recs = @(Get-WatchRecords 'busy.KQ')
        return ($item -and $item.Status -eq 'done') -and
            (@($recs | Where-Object { $_.Result -eq '已解压' }).Count -ge 2)
    } 40
    Start-Sleep -Seconds 5
    $records = @(Get-WatchRecords 'busy.KQ')
    $doneCount = @($records | Where-Object { $_.Result -eq '已解压' }).Count
    $bigRecords = @(Get-WatchRecords 'big.zip')
    $bigDoneCount = @($bigRecords | Where-Object { $_.Result -eq '已解压' }).Count
    $hashAfter = (Get-FileHash -LiteralPath $source -Algorithm MD5).Hash
    $targetItem = Read-StateItem $statePath $source
    $outputOk = [bool]$targetItem -and $targetItem.Output -and (Test-Path -LiteralPath $targetItem.Output)
    $log = Read-Text $logPath
    $noException = $log -notmatch '监视异常'
    $noLoop = ($bigDoneCount -eq 1) -and ($doneCount -eq 2)
    Report 'moves_during_busy_extract_still_processed' (
        $firstDone -and $bigStarted -and $movedDuringBusy -and $noiseDoneDuringBusy -and $bigDone -and
        $targetAgain -and ($hashBefore -eq $hashAfter) -and $outputOk -and $noException -and $noLoop) (
        "first=$firstDone started=$bigStarted movedDuringBusy=$movedDuringBusy noiseDuringBusy=$noiseDoneDuringBusy " +
        "bigDone=$bigDone targetAgain=$targetAgain sameFile=$($hashBefore -eq $hashAfter) " +
        "targetDone=$doneCount bigDoneCount=$bigDoneCount outputOk=$outputOk noException=$noException noLoop=$noLoop " +
        "tFirst=$tFirst tBigCopy=$tBigCopy tBigStart=$tBigStart")
} catch { Report 'moves_during_busy_extract_still_processed' $false $_.Exception.Message }
finally { Stop-ProcessSafe $wp; $wp = $null }

if ($failed -gt 0) { exit 1 }
