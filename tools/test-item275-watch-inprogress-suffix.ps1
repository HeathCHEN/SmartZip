# Targeted headless VM checks for item 275: watcher renames the source archive to
# "<name>.解压中" while extraction is running, restores/deletes it afterwards, ignores the
# temporary suffix as a new archive, keeps state identity on the original path, preserves
# correct output/conflict naming, and recovers leftovers from interrupted runs.
# Uses synthetic fixtures only; never touches real user directories or archives.
param(
    [Parameter(Mandatory)][string]$Package,
    [string]$OutDir = ''
)
$ErrorActionPreference = 'Stop'
# 统一隔离 LOCALAPPDATA/TEMP，测试不得写入真实用户预览缓存目录。
. (Join-Path $PSScriptRoot 'isolate-test-env.ps1')
$null = Initialize-TestIsolation -Name 'test-item275-watch-inprogress-suffix'
# 测试夹具删除走永久删除，避免污染真实回收站（产品正常运行时无此变量）。
$env:SMARTZIP_TEST_PERMANENT_DELETE = '1'
$packagePath = (Resolve-Path -LiteralPath $Package).Path
if (!$OutDir) { $OutDir = Join-Path ([IO.Path]::GetTempPath()) ('sz-item275-' + [guid]::NewGuid().ToString('N')) }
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
$suffix = '.解压中'

function New-Zip([string]$archive, [string]$sourceDir, [string[]]$items) {
    Push-Location $sourceDir
    try {
        $out = & $sz7 a -tzip $archive @items 2>&1
        if ($LASTEXITCODE -ne 0) { throw ("7z failed: " + ($out -join "`n")) }
    } finally { Pop-Location }
}
function New-EncryptedZip([string]$archive, [string]$sourceDir, [string]$password, [string[]]$items) {
    Push-Location $sourceDir
    try {
        $out = & $sz7 a -tzip ('-p' + $password) $archive @items 2>&1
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
function Read-State([string]$statePath) {
    $items = @()
    $outputs = @()
    $text = Read-Text $statePath
    if ($text.Length -gt 0 -and $text[0] -eq [char]0xFEFF) { $text = $text.Substring(1) }
    foreach ($line in ($text -split '\r?\n')) {
        if (!$line) { continue }
        $fields = $line -split "`t"
        if ($fields.Count -ge 6 -and $fields[0] -eq 'item') {
            $items += [pscustomobject]@{
                Key = (Decode-Cache $fields[1]); Sig = $fields[2]; Status = $fields[3]
                Time = $fields[4]; Output = (Decode-Cache $fields[5])
            }
        } elseif ($fields.Count -ge 3 -and $fields[0] -eq 'output') {
            $outputs += [pscustomobject]@{ Path = (Decode-Cache $fields[1]); Time = $fields[2] }
        }
    }
    return [pscustomobject]@{ Items = $items; Outputs = $outputs }
}
function Read-StateItem([string]$statePath, [string]$itemPath) {
    $state = Read-State $statePath
    return @($state.Items | Where-Object { $_.Key -ieq $itemPath }) | Select-Object -First 1
}
function Has-Output([string]$statePath, [string]$outputPath) {
    $state = Read-State $statePath
    return (@($state.Outputs | Where-Object { $_.Path -ieq $outputPath.TrimEnd('\') }).Count -gt 0)
}
function Write-WatchIni([string[]]$watchDirs, [int]$delSource = 0) {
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
delSource=$delSource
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
    $ini += "`r`n[watchDirs]`r`n"
    $n = 0
    foreach ($dir in $watchDirs) {
        $n++
        $ini += "$n=$dir`r`n"
    }
    [IO.File]::WriteAllText((Join-Path $ws 'SmartZip.ini'), $ini, $enc)
    Remove-Item -LiteralPath (Join-Path $ws 'SmartZip.log') -Force -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath (Join-Path $ws 'SmartZip-*.log') -Force -ErrorAction SilentlyContinue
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
function Test-HasInProgressFile([string]$root) {
    if (!(Test-Path -LiteralPath $root)) { return $false }
    return (@(Get-ChildItem -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue | Where-Object { $_.Name.EndsWith($suffix) }).Count -gt 0)
}
function Same-Path([string]$a, [string]$b) {
    if (!$a -or !$b) { return $false }
    return $a.TrimEnd('\') -ieq $b.TrimEnd('\')
}

$failed = 0
$wp = $null
$statePath = Join-Path $local 'SmartZip\watch-state.txt'
function Report([string]$name, [bool]$ok, [string]$detail) {
    Write-Output ("CASE|$name|" + $(if ($ok) { 'PASS' } else { 'FAIL' }) + "|$detail")
    if (!$ok) { $script:failed++ }
}

# ---------- 275-1: .解压中 visible during extraction, restored after success, no duplicate ----------
try {
    $d = Join-Path $OutDir 'visible-during'
    $watchDir = Join-Path $d 'downloads'
    $stage = Join-Path $d 'stage'
    $bigStage = Join-Path $stage 'bigsrc'
    $bigOutDir = Join-Path $bigStage 'bigout'
    New-Item -ItemType Directory -Path $watchDir, $bigOutDir -Force | Out-Null
    $fs = [IO.File]::Open((Join-Path $bigOutDir 'zeros.bin'), 'Create', 'Write')
    try { $fs.SetLength(96MB) } finally { $fs.Close() }
    for ($i = 0; $i -lt 6000; $i++) {
        [IO.File]::WriteAllText((Join-Path $bigOutDir ('f{0:d5}.txt' -f $i)), 'x')
    }
    New-Zip (Join-Path $stage 'big.zip') $bigStage @('bigout')
    Write-WatchIni @($watchDir) 0
    $wp = Start-Watcher
    $src = Join-Path $watchDir 'big.zip'
    $marked = $src + $suffix
    Copy-Item -LiteralPath (Join-Path $stage 'big.zip') $src -Force
    $sawMarked = $false
    $origAbsentWhileMarked = $false
    $deadline = [DateTime]::UtcNow.AddSeconds(40)
    while ([DateTime]::UtcNow -lt $deadline) {
        if (Test-Path -LiteralPath $marked) {
            $sawMarked = $true
            if (!(Test-Path -LiteralPath $src)) { $origAbsentWhileMarked = $true }
        }
        $item = Read-StateItem $statePath $src
        if ($item -and $item.Status -eq 'done' -and (Test-Path -LiteralPath (Join-Path $watchDir 'bigout\f00000.txt'))) { break }
        Start-Sleep -Milliseconds 40
    }
    $done = Wait-Until {
        $item = Read-StateItem $statePath $src
        return ($item -and $item.Status -eq 'done') -and
            (Test-Path -LiteralPath (Join-Path $watchDir 'bigout\f00000.txt')) -and
            (@(Get-WatchRecords 'big.zip').Count -ge 1)
    } 60
    Start-Sleep -Seconds 5
    $item = Read-StateItem $statePath $src
    $records = @(Get-WatchRecords 'big.zip')
    $log = Read-Text (Join-Path $local 'SmartZip\watch.log')
    $startCount = ([regex]::Matches($log, [regex]::Escape('开始自动解压: ' + $src))).Count
    $state = Read-State $statePath
    $suffixState = @($state.Items | Where-Object { $_.Key.EndsWith($suffix) }).Count
    $restored = (Test-Path -LiteralPath $src) -and !(Test-Path -LiteralPath $marked)
    $noResidual = -not (Test-HasInProgressFile $watchDir)
    $outputOk = Test-Path -LiteralPath (Join-Path $watchDir 'bigout\f00000.txt')
    $recordOk = ($records.Count -eq 1) -and ($records[0].Path -ieq $src) -and ($records[0].Result -eq '已解压')
    $stateOk = $item -and $item.Status -eq 'done' -and (Same-Path $item.Output (Join-Path $watchDir 'bigout')) -and ($suffixState -eq 0)
    Report 'in_progress_suffix_visible_then_restored_no_duplicate' (
        $sawMarked -and $origAbsentWhileMarked -and $done -and $restored -and $noResidual -and $outputOk -and
        $recordOk -and $stateOk -and ($startCount -eq 1)) (
        "sawMarked=$sawMarked origAbsentWhileMarked=$origAbsentWhileMarked done=$done restored=$restored " +
        "noResidual=$noResidual outputOk=$outputOk recordOk=$recordOk stateOk=$stateOk " +
        "records=$($records.Count) startCount=$startCount suffixState=$suffixState")
} catch { Report 'in_progress_suffix_visible_then_restored_no_duplicate' $false $_.Exception.Message }
finally { Stop-ProcessSafe $wp; $wp = $null }

# ---------- 275-2: output folder name / conflict numbering ignore .解压中 suffix ----------
try {
    $d = Join-Path $OutDir 'output-naming'
    $watchDir = Join-Path $d 'downloads'
    $stage = Join-Path $d 'stage'
    New-Item -ItemType Directory -Path $watchDir, "$watchDir\named", $stage -Force | Out-Null
    Set-Content -LiteralPath (Join-Path $watchDir 'named\old.txt') -Value 'existing-275' -Encoding ASCII
    Set-Content -LiteralPath (Join-Path $stage 'a.txt') -Value 'a-275' -Encoding ASCII
    Set-Content -LiteralPath (Join-Path $stage 'b.txt') -Value 'b-275' -Encoding ASCII
    New-Zip (Join-Path $stage 'named.zip') $stage @('a.txt','b.txt')
    Write-WatchIni @($watchDir) 0
    $iniPath = Join-Path $ws 'SmartZip.ini'
    [IO.File]::WriteAllText($iniPath, ([IO.File]::ReadAllText($iniPath).Replace('extractToSameNameFolder=0', 'extractToSameNameFolder=1')), $enc)
    $wp = Start-Watcher
    $src = Join-Path $watchDir 'named.zip'
    Copy-Item -LiteralPath (Join-Path $stage 'named.zip') $src -Force
    $out1 = Join-Path $watchDir 'named_1'
    $done = Wait-Until {
        $item = Read-StateItem $statePath $src
        return ($item -and $item.Status -eq 'done') -and
            (Test-Path -LiteralPath (Join-Path $out1 'a.txt')) -and
            (Test-Path -LiteralPath (Join-Path $out1 'b.txt')) -and
            (@(Get-WatchRecords 'named.zip').Count -ge 1)
    } 35
    Start-Sleep -Seconds 3
    $item = Read-StateItem $statePath $src
    $records = @(Get-WatchRecords 'named.zip')
    $outOk = ($item -and (Same-Path $item.Output $out1)) -and ($records.Count -eq 1) -and
        (Same-Path $records[0].Output $out1)
    $oldUntouched = Test-Path -LiteralPath (Join-Path $watchDir 'named\old.txt')
    $noSuffixOutput = -not (Test-HasInProgressFile $watchDir) -and
        (@(Get-ChildItem -LiteralPath $watchDir -Directory -Force | Where-Object { $_.Name -like '*解压中*' }).Count -eq 0)
    $restored = (Test-Path -LiteralPath $src) -and !(Test-Path -LiteralPath ($src + $suffix))
    Report 'output_folder_and_conflict_numbering_ignore_suffix' (
        $done -and $outOk -and $oldUntouched -and $noSuffixOutput -and $restored) (
        "done=$done outOk=$outOk oldUntouched=$oldUntouched noSuffixOutput=$noSuffixOutput restored=$restored " +
        "out=$(if ($item) { $item.Output } else { '' })")
} catch { Report 'output_folder_and_conflict_numbering_ignore_suffix' $false $_.Exception.Message }
finally { Stop-ProcessSafe $wp; $wp = $null }

# ---------- 275-3: delSource=1 deletes the marked source, no .解压中 residue ----------
try {
    $d = Join-Path $OutDir 'del-source'
    $watchDir = Join-Path $d 'downloads'
    $stage = Join-Path $d 'stage'
    New-Item -ItemType Directory -Path $watchDir, "$stage\payload" -Force | Out-Null
    Set-Content -LiteralPath (Join-Path $stage 'payload\data.txt') -Value 'del-275' -Encoding ASCII
    Set-Content -LiteralPath (Join-Path $stage 'payload\extra.txt') -Value 'del-extra-275' -Encoding ASCII
    New-Zip (Join-Path $stage 'gone.zip') $stage @('payload')
    Write-WatchIni @($watchDir) 1
    $wp = Start-Watcher
    $src = Join-Path $watchDir 'gone.zip'
    $marked = $src + $suffix
    Copy-Item -LiteralPath (Join-Path $stage 'gone.zip') $src -Force
    $done = Wait-Until {
        $recs = @(Get-WatchRecords 'gone.zip')
        return ($recs.Count -ge 1) -and ($recs[0].Result -eq '已解压') -and
            !(Test-Path -LiteralPath $src) -and !(Test-Path -LiteralPath $marked) -and
            (Test-Path -LiteralPath (Join-Path $watchDir 'payload\data.txt'))
    } 40
    Start-Sleep -Seconds 3
    $records = @(Get-WatchRecords 'gone.zip')
    $sourceGone = !(Test-Path -LiteralPath $src) -and !(Test-Path -LiteralPath $marked)
    $noResidual = -not (Test-HasInProgressFile $watchDir)
    $outputOk = (Test-Path -LiteralPath (Join-Path $watchDir 'payload\data.txt')) -and
        (Test-Path -LiteralPath (Join-Path $watchDir 'payload\extra.txt')) -and
        (Has-Output $statePath (Join-Path $watchDir 'payload'))
    $recordOk = ($records.Count -eq 1) -and ($records[0].Path -ieq $src) -and ($records[0].Result -eq '已解压')
    Report 'del_source_deletes_marked_source_without_residue' (
        $done -and $sourceGone -and $noResidual -and $outputOk -and $recordOk) (
        "done=$done sourceGone=$sourceGone noResidual=$noResidual outputOk=$outputOk recordOk=$recordOk records=$($records.Count)")
} catch { Report 'del_source_deletes_marked_source_without_residue' $false $_.Exception.Message }
finally { Stop-ProcessSafe $wp; $wp = $null }

# ---------- 275-4: failed extraction restores original name and does not loop ----------
try {
    $d = Join-Path $OutDir 'failure-restore'
    $watchDir = Join-Path $d 'downloads'
    $stage = Join-Path $d 'stage'
    New-Item -ItemType Directory -Path $watchDir, "$stage\secret" -Force | Out-Null
    Set-Content -LiteralPath (Join-Path $stage 'secret\data.txt') -Value 'secret-275' -Encoding ASCII
    Set-Content -LiteralPath (Join-Path $stage 'secret\extra.txt') -Value 'secret-extra-275' -Encoding ASCII
    New-EncryptedZip (Join-Path $stage 'secret.zip') $stage 'NoSuchPass275' @('secret')
    Write-WatchIni @($watchDir) 0
    $wp = Start-Watcher
    $src = Join-Path $watchDir 'secret.zip'
    $marked = $src + $suffix
    Copy-Item -LiteralPath (Join-Path $stage 'secret.zip') $src -Force
    $failedSeen = Wait-Until {
        $item = Read-StateItem $statePath $src
        $recs = @(Get-WatchRecords 'secret.zip')
        return ($item -and $item.Status -eq 'failed') -and
            (@($recs | Where-Object { $_.Result -eq '失败' }).Count -ge 1) -and
            (Test-Path -LiteralPath $src)
    } 40
    Start-Sleep -Seconds 8
    $item = Read-StateItem $statePath $src
    $records = @(Get-WatchRecords 'secret.zip')
    $log = Read-Text (Join-Path $local 'SmartZip\watch.log')
    $startCount = ([regex]::Matches($log, [regex]::Escape('开始自动解压: ' + $src))).Count
    $restored = (Test-Path -LiteralPath $src) -and !(Test-Path -LiteralPath $marked)
    $noResidual = -not (Test-HasInProgressFile $watchDir)
    $stateOk = $item -and $item.Status -eq 'failed'
    $noLoop = ($records.Count -eq 1) -and ($startCount -eq 1) -and ($records[0].Result -eq '失败')
    $outputAbsent = -not (Test-Path -LiteralPath (Join-Path $watchDir 'secret\data.txt'))
    Report 'failure_restores_name_and_does_not_repeat' (
        $failedSeen -and $restored -and $noResidual -and $stateOk -and $noLoop) (
        "failedSeen=$failedSeen restored=$restored noResidual=$noResidual stateOk=$stateOk noLoop=$noLoop " +
        "records=$($records.Count) startCount=$startCount outputAbsent=$outputAbsent reason=$(if ($records.Count) { $records[0].Reason } else { '' })")
} catch { Report 'failure_restores_name_and_does_not_repeat' $false $_.Exception.Message }
finally { Stop-ProcessSafe $wp; $wp = $null }

# ---------- 275-5: leftover .解压中 from interrupted run is recovered on startup/scan ----------
try {
    $d = Join-Path $OutDir 'leftover-recover'
    $watchDir = Join-Path $d 'downloads'
    $stage = Join-Path $d 'stage'
    New-Item -ItemType Directory -Path $watchDir, "$stage\legacyout" -Force | Out-Null
    Set-Content -LiteralPath (Join-Path $stage 'legacyout\data.txt') -Value 'legacy-275' -Encoding ASCII
    Set-Content -LiteralPath (Join-Path $stage 'legacyout\extra.txt') -Value 'legacy-extra-275' -Encoding ASCII
    New-Zip (Join-Path $stage 'legacy.zip') $stage @('legacyout')
    $orig = Join-Path $watchDir 'legacy.zip'
    $marked = $orig + $suffix
    Copy-Item -LiteralPath (Join-Path $stage 'legacy.zip') $marked -Force
    # Also leave a stale marker for the original path as an interrupted extraction would.
    Write-WatchIni @($watchDir) 0
    New-Item -ItemType Directory -Path (Join-Path $local 'SmartZip') -Force | Out-Null
    $seed = @(
        "version`t1",
        ("item`t" + $orig + "`t11111111`tdone`t2026-12-18 01:00:00`t" + (Join-Path $watchDir 'legacyout'))
    )
    [IO.File]::WriteAllText($statePath, ($seed -join "`n") + "`n", $enc)
    $oldLocal = $env:LOCALAPPDATA
    $env:LOCALAPPDATA = $local
    . (Join-Path $PSScriptRoot 'watch-test-session.ps1'); Start-SmartZipWatchTestSession
    try {
        $wp = Start-Process -FilePath $exe -ArgumentList '--watch' -WorkingDirectory $ws -PassThru -WindowStyle Hidden
    } finally {
        $env:LOCALAPPDATA = $oldLocal
    }
    $recovered = Wait-Until {
        return (Test-Path -LiteralPath $orig) -and !(Test-Path -LiteralPath $marked) -and
            (Test-Path -LiteralPath (Join-Path $watchDir 'legacyout\data.txt'))
    } 40
    Start-Sleep -Seconds 3
    $item = Read-StateItem $statePath $orig
    $records = @(Get-WatchRecords 'legacy.zip')
    $log = Read-Text (Join-Path $local 'SmartZip\watch.log')
    $recoverLogged = $log -match '恢复遗留 \.解压中 文件'
    $stateOk = $item -and $item.Status -eq 'done' -and (Same-Path $item.Output (Join-Path $watchDir 'legacyout'))
    $recordOk = ($records.Count -eq 1) -and ($records[0].Path -ieq $orig) -and ($records[0].Result -eq '已解压')
    $noResidual = -not (Test-HasInProgressFile $watchDir)
    $originalPresent = (Test-Path -LiteralPath $orig) -and !(Test-Path -LiteralPath $marked)
    Report 'leftover_inprogress_recovered_and_processed' (
        $recovered -and $recoverLogged -and $stateOk -and $recordOk -and $noResidual -and $originalPresent) (
        "recovered=$recovered recoverLogged=$recoverLogged stateOk=$stateOk recordOk=$recordOk " +
        "noResidual=$noResidual originalPresent=$originalPresent records=$($records.Count) out=$(if ($item) { $item.Output } else { '' })")
} catch { Report 'leftover_inprogress_recovered_and_processed' $false $_.Exception.Message }
finally { Stop-ProcessSafe $wp; $wp = $null }

if ($failed -gt 0) { exit 1 }
