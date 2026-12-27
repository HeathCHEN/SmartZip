# Targeted headless VM checks for item 269: automatically clean stale watch-state markers.
# Covers: processed output moved/deleted removes its output marker; missing source archive removes
# its item marker; a new archive at the same path is recognized and processed again; still-existing
# products keep their markers and archives inside them are not re-extracted; legacy invalid/skipped
# manifest entries are pruned at watcher startup while valid entries stay; offline watch folders keep
# their markers. Uses synthetic fixtures only; never reads real user vaults or archives.
param(
    [Parameter(Mandatory)][string]$Package,
    [string]$OutDir = ''
)
$ErrorActionPreference = 'Stop'
# 统一隔离 LOCALAPPDATA/TEMP，测试不得写入真实用户预览缓存目录。
. (Join-Path $PSScriptRoot 'isolate-test-env.ps1')
$null = Initialize-TestIsolation -Name 'test-item269-watch-state-cleanup'
# 测试夹具删除走永久删除，避免污染真实回收站（产品正常运行时无此变量）。
$env:SMARTZIP_TEST_PERMANENT_DELETE = '1'
$packagePath = (Resolve-Path -LiteralPath $Package).Path
if (!$OutDir) { $OutDir = Join-Path ([IO.Path]::GetTempPath()) ('sz-item269-' + [guid]::NewGuid().ToString('N')) }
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
function Encode-Cache([string]$value) {
    return $value.Replace('%', '%25').Replace("`t", '%09').Replace("`r", '%0D').Replace("`n", '%0A')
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
function Write-WatchIni([string[]]$watchDirs, [string]$extra = '') {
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
    $ini += "`r`n" + $extra + "`r`n[watchDirs]`r`n"
    $n = 0
    foreach ($dir in $watchDirs) {
        if (!$dir) { continue }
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

$failed = 0
$wp = $null
$statePath = Join-Path $local 'SmartZip\watch-state.txt'
function Report([string]$name, [bool]$ok, [string]$detail) {
    Write-Output ("CASE|$name|" + $(if ($ok) { 'PASS' } else { 'FAIL' }) + "|" + $detail)
    if (!$ok) { $script:failed++ }
}

# ---------- 269-1: moved output marker is cleaned, missing source archive marker is cleaned ----------
try {
    $d = Join-Path $OutDir 'moved-output'
    $watchDir = Join-Path $d 'downloads'
    $stage = Join-Path $d 'stage'
    $movedRoot = Join-Path $d 'moved-away'
    New-Item -ItemType Directory -Path $watchDir, "$stage\movedout", $movedRoot -Force | Out-Null
    Set-Content -LiteralPath (Join-Path $stage 'movedout\payload.txt') -Value 'moved-269' -Encoding ASCII
    Set-Content -LiteralPath (Join-Path $stage 'movedout\extra.txt') -Value 'moved-269-extra' -Encoding ASCII
    New-Zip (Join-Path $stage 'moveout.zip') $stage @('movedout')
    Write-WatchIni @($watchDir)
    $wp = Start-Watcher
    Copy-Item -LiteralPath (Join-Path $stage 'moveout.zip') (Join-Path $watchDir 'moveout.zip') -Force
    $product = Join-Path $watchDir 'movedout'
    $source = Join-Path $watchDir 'moveout.zip'
    $done = Wait-Until {
        $item = Read-StateItem $statePath $source
        return ($item -and $item.Status -eq 'done' -and (Test-Path -LiteralPath (Join-Path $product 'payload.txt')) -and (Has-Output $statePath $product))
    } 25
    $outputBefore = Has-Output $statePath $product
    Move-Item -LiteralPath $product -Destination (Join-Path $movedRoot 'movedout') -Force
    $outputPruned = Wait-Until { -not (Has-Output $statePath $product) } 12
    $itemKept = [bool](Read-StateItem $statePath $source)
    Remove-Item -LiteralPath $source -Force
    $itemPruned = Wait-Until { -not (Read-StateItem $statePath $source) } 12
    Report 'moved_output_and_missing_archive_markers_cleaned' ($done -and $outputBefore -and $outputPruned -and $itemKept -and $itemPruned) (
        "done=" + $done + " outputBefore=" + $outputBefore + " outputPruned=" + $outputPruned +
        " sourceMarkerKept=" + $itemKept + " missingSourceMarkerPruned=" + $itemPruned)
} catch { Report 'moved_output_and_missing_archive_markers_cleaned' $false $_.Exception.Message }
finally { Stop-ProcessSafe $wp; $wp = $null }

# ---------- 269-2: deleted output marker is cleaned while source done marker remains ----------
try {
    $d = Join-Path $OutDir 'deleted-output'
    $watchDir = Join-Path $d 'downloads'
    $stage = Join-Path $d 'stage'
    New-Item -ItemType Directory -Path $watchDir, "$stage\deletedout" -Force | Out-Null
    Set-Content -LiteralPath (Join-Path $stage 'deletedout\payload.txt') -Value 'deleted-269' -Encoding ASCII
    Set-Content -LiteralPath (Join-Path $stage 'deletedout\extra.txt') -Value 'deleted-269-extra' -Encoding ASCII
    New-Zip (Join-Path $stage 'delout.zip') $stage @('deletedout')
    Write-WatchIni @($watchDir)
    $wp = Start-Watcher
    $source = Join-Path $watchDir 'delout.zip'
    Copy-Item -LiteralPath (Join-Path $stage 'delout.zip') $source -Force
    $product = Join-Path $watchDir 'deletedout'
    $done = Wait-Until {
        $item = Read-StateItem $statePath $source
        return ($item -and $item.Status -eq 'done' -and (Test-Path -LiteralPath (Join-Path $product 'payload.txt')) -and (Has-Output $statePath $product))
    } 25
    $outputBefore = Has-Output $statePath $product
    Remove-Item -LiteralPath $product -Recurse -Force
    $outputPruned = Wait-Until { -not (Has-Output $statePath $product) } 12
    $item = Read-StateItem $statePath $source
    $itemKept = $item -and $item.Status -eq 'done'
    Report 'deleted_output_marker_cleaned' ($done -and $outputBefore -and $outputPruned -and $itemKept) (
        "done=" + $done + " outputBefore=" + $outputBefore + " outputPruned=" + $outputPruned + " sourceMarkerKept=" + $itemKept)
} catch { Report 'deleted_output_marker_cleaned' $false $_.Exception.Message }
finally { Stop-ProcessSafe $wp; $wp = $null }

# ---------- 269-3: new archive at the same path is recognized and processed again ----------
try {
    $d = Join-Path $OutDir 'same-path-new-archive'
    $watchDir = Join-Path $d 'downloads'
    $stage = Join-Path $d 'stage'
    New-Item -ItemType Directory -Path $watchDir, "$stage\ver1", "$stage\ver2" -Force | Out-Null
    Set-Content -LiteralPath (Join-Path $stage 'ver1\data.txt') -Value 'first-269' -Encoding ASCII
    Set-Content -LiteralPath (Join-Path $stage 'ver1\extra.txt') -Value 'first-269-extra' -Encoding ASCII
    New-Zip (Join-Path $stage 'same1.zip') $stage @('ver1')
    Set-Content -LiteralPath (Join-Path $stage 'ver2\data.txt') -Value 'second-269-new-content' -Encoding ASCII
    Set-Content -LiteralPath (Join-Path $stage 'ver2\extra.txt') -Value 'second-269-extra' -Encoding ASCII
    New-Zip (Join-Path $stage 'same2.zip') $stage @('ver2')
    Write-WatchIni @($watchDir)
    $wp = Start-Watcher
    $source = Join-Path $watchDir 'same.zip'
    Copy-Item -LiteralPath (Join-Path $stage 'same1.zip') $source -Force
    $firstDone = Wait-Until {
        $item = Read-StateItem $statePath $source
        return ($item -and $item.Status -eq 'done' -and (Test-Path -LiteralPath (Join-Path $watchDir 'ver1\data.txt')) -and
            (Has-Output $statePath (Join-Path $watchDir 'ver1')))
    } 25
    $firstItem = Read-StateItem $statePath $source
    # Remove both old source and old product so cleanup clears the old markers (including old output root).
    Remove-Item -LiteralPath (Join-Path $watchDir 'ver1') -Recurse -Force
    Remove-Item -LiteralPath $source -Force
    $cleared = Wait-Until {
        return (-not (Read-StateItem $statePath $source)) -and (-not (Has-Output $statePath (Join-Path $watchDir 'ver1')))
    } 12
    # A brand-new archive now appears at the exact same source path.
    Copy-Item -LiteralPath (Join-Path $stage 'same2.zip') $source -Force
    $secondDone = Wait-Until {
        $item = Read-StateItem $statePath $source
        return ($item -and $item.Status -eq 'done' -and (Test-Path -LiteralPath (Join-Path $watchDir 'ver2\data.txt')) -and
            ($item.Output -match 'ver2$'))
    } 25
    $secondItem = Read-StateItem $statePath $source
    $secondContent = Read-Text (Join-Path $watchDir 'ver2\data.txt')
    $records = @(Get-WatchRecords 'same.zip')
    $recordOk = ($records.Count -ge 2) -and (@($records | Where-Object { $_.Result -eq '已解压' }).Count -ge 2)
    $sigChanged = $firstItem -and $secondItem -and ($firstItem.Sig -ne $secondItem.Sig)
    Report 'same_path_new_archive_processed_again' ($firstDone -and $cleared -and $secondDone -and ($secondContent.Trim() -eq 'second-269-new-content') -and $recordOk -and $sigChanged) (
        "firstDone=" + $firstDone + " cleared=" + $cleared + " secondDone=" + $secondDone +
        " contentOk=" + ($secondContent.Trim() -eq 'second-269-new-content') + " records=" + $records.Count +
        " recordOk=" + $recordOk + " sigChanged=" + [bool]$sigChanged +
        " out=" + $(if ($secondItem) { $secondItem.Output } else { '' }))
} catch { Report 'same_path_new_archive_processed_again' $false $_.Exception.Message }
finally { Stop-ProcessSafe $wp; $wp = $null }

# ---------- 269-4: existing output marker kept, archives inside it not re-extracted, no duplicate ----------
try {
    $d = Join-Path $OutDir 'existing-output-safe'
    $watchDir = Join-Path $d 'downloads'
    $stage = Join-Path $d 'stage'
    $trapStage = Join-Path $d 'trapstage'
    New-Item -ItemType Directory -Path $watchDir, "$stage\stayout", $trapStage -Force | Out-Null
    Set-Content -LiteralPath (Join-Path $stage 'stayout\keep.txt') -Value 'stay-269' -Encoding ASCII
    Set-Content -LiteralPath (Join-Path $stage 'stayout\extra.txt') -Value 'stay-269-extra' -Encoding ASCII
    New-Zip (Join-Path $stage 'stay.zip') $stage @('stayout')
    Set-Content -LiteralPath (Join-Path $trapStage 'trap.txt') -Value 'trap-269' -Encoding ASCII
    New-Zip (Join-Path $trapStage 'trap.zip') $trapStage @('trap.txt')
    Write-WatchIni @($watchDir)
    $wp = Start-Watcher
    $source = Join-Path $watchDir 'stay.zip'
    Copy-Item -LiteralPath (Join-Path $stage 'stay.zip') $source -Force
    $product = Join-Path $watchDir 'stayout'
    $done = Wait-Until {
        $item = Read-StateItem $statePath $source
        return ($item -and $item.Status -eq 'done' -and (Test-Path -LiteralPath (Join-Path $product 'keep.txt')) -and (Has-Output $statePath $product))
    } 25
    $markerBefore = Has-Output $statePath $product
    Copy-Item -LiteralPath (Join-Path $trapStage 'trap.zip') (Join-Path $product 'trap.zip') -Force
    # Give the watcher several periodic/event scans (interval=3s, stable=3s) to prove it stays excluded.
    Start-Sleep -Seconds 9
    $trapInProduct = (Test-Path -LiteralPath (Join-Path $product 'trap.zip'))
    $trapNotExtracted = -not (Test-Path -LiteralPath (Join-Path $product 'trap.txt'))
    $trapNoItem = -not (Read-StateItem $statePath (Join-Path $product 'trap.zip'))
    $trapNoRecord = (@(Get-WatchRecords 'trap.zip').Count -eq 0)
    $markerKept = Has-Output $statePath $product
    $item = Read-StateItem $statePath $source
    $itemKept = $item -and $item.Status -eq 'done'
    $records = @(Get-WatchRecords 'stay.zip')
    $noDuplicate = ($records.Count -eq 1)
    Report 'existing_output_marker_kept_and_not_reextracted' (
        $done -and $markerBefore -and $markerKept -and $trapInProduct -and $trapNotExtracted -and
        $trapNoItem -and $trapNoRecord -and $itemKept -and $noDuplicate) (
        "done=" + $done + " markerBefore=" + $markerBefore + " markerKept=" + $markerKept +
        " trapInProduct=" + $trapInProduct + " trapNotExtracted=" + $trapNotExtracted +
        " trapNoItem=" + $trapNoItem + " trapNoRecord=" + $trapNoRecord +
        " sourceItemKept=" + [bool]$itemKept + " records=" + $records.Count + " noDuplicate=" + $noDuplicate)
} catch { Report 'existing_output_marker_kept_and_not_reextracted' $false $_.Exception.Message }
finally { Stop-ProcessSafe $wp; $wp = $null }

# ---------- 269-5: startup prunes old invalid/skipped manifest entries while keeping valid/offline ones ----------
try {
    $d = Join-Path $OutDir 'invalid-manifest-cleanup'
    $watchDir = Join-Path $d 'downloads'
    $offlineDir = Join-Path $d 'offline-watch'
    $elsewhere = Join-Path $d 'elsewhere-output'
    New-Item -ItemType Directory -Path $watchDir, "$watchDir\existing-out", $elsewhere -Force | Out-Null
    Set-Content -LiteralPath (Join-Path $watchDir 'existing-out\kept.txt') -Value 'kept-269' -Encoding ASCII
    Set-Content -LiteralPath (Join-Path $elsewhere 'kept.txt') -Value 'elsewhere-269' -Encoding ASCII
    Set-Content -LiteralPath (Join-Path $watchDir 'present.txt') -Value 'present-269' -Encoding ASCII
    Set-Content -LiteralPath (Join-Path $watchDir 'legacy-skipped.txt') -Value 'skipped-269' -Encoding ASCII
    $missingArchive = Join-Path $watchDir 'missing-archive.zip'
    $legacySkipped = Join-Path $watchDir 'legacy-skipped.txt'
    $present = Join-Path $watchDir 'present.txt'
    $deadOutput = Join-Path $watchDir 'dead-output'
    $existingOut = Join-Path $watchDir 'existing-out'
    $offlineArchive = Join-Path $offlineDir 'offline-archive.zip'
    $offlineOutput = Join-Path $offlineDir 'offline-output'
    Write-WatchIni @($watchDir, $offlineDir)
    New-Item -ItemType Directory -Path (Join-Path $local 'SmartZip') -Force | Out-Null
    $seed = @(
        "version`t1",
        ("item`t" + (Encode-Cache $missingArchive) + "`t11111111`tdone`t2026-12-18 01:00:00`t" + (Encode-Cache (Join-Path $watchDir 'dead-item-output'))),
        ("item`t" + (Encode-Cache $legacySkipped) + "`t22222222`tskipped`t2026-12-18 01:00:01`t"),
        ("item`t" + (Encode-Cache $present) + "`t33333333`tdone`t2026-12-18 01:00:02`t" + (Encode-Cache $existingOut)),
        ("item`t" + (Encode-Cache $offlineArchive) + "`t44444444`tdone`t2026-12-18 01:00:03`t" + (Encode-Cache $offlineOutput)),
        ("output`t" + (Encode-Cache $deadOutput) + "`t2026-12-18 01:00:04"),
        ("output`t" + (Encode-Cache $existingOut) + "`t2026-12-18 01:00:05"),
        ("output`t" + (Encode-Cache $elsewhere) + "`t2026-12-18 01:00:06"),
        ("output`t" + (Encode-Cache $offlineOutput) + "`t2026-12-18 01:00:07")
    )
    [IO.File]::WriteAllText((Join-Path $local 'SmartZip\watch-state.txt'), ($seed -join "`n") + "`n", $enc)
    # Start-Watcher clears watch data before launching; seed after clearing is needed, so start manually.
    $oldLocal = $env:LOCALAPPDATA
    $env:LOCALAPPDATA = $local
    . (Join-Path $PSScriptRoot 'watch-test-session.ps1'); Start-SmartZipWatchTestSession
    try {
        $wp = Start-Process -FilePath $exe -ArgumentList '--watch' -WorkingDirectory $ws -PassThru -WindowStyle Hidden
    } finally {
        $env:LOCALAPPDATA = $oldLocal
    }
    $pruned = Wait-Until {
        $state = Read-State $statePath
        $paths = @($state.Items | ForEach-Object { $_.Key.ToLowerInvariant() }) + @($state.Outputs | ForEach-Object { $_.Path.ToLowerInvariant() })
        return (-not ($paths -contains $missingArchive.ToLowerInvariant())) -and
            (-not ($paths -contains $legacySkipped.ToLowerInvariant())) -and
            (-not ($paths -contains $deadOutput.ToLowerInvariant())) -and
            (-not ($paths -contains (Join-Path $watchDir 'dead-item-output').ToLowerInvariant()))
    } 15
    $state = Read-State $statePath
    $itemPaths = @($state.Items | ForEach-Object { $_.Key })
    $outputPaths = @($state.Outputs | ForEach-Object { $_.Path })
    $keptPresent = @($itemPaths | Where-Object { $_ -ieq $present }).Count -eq 1
    $keptExisting = @($outputPaths | Where-Object { $_ -ieq $existingOut }).Count -eq 1
    $keptElsewhere = @($outputPaths | Where-Object { $_ -ieq $elsewhere }).Count -eq 1
    $keptOfflineItem = @($itemPaths | Where-Object { $_ -ieq $offlineArchive }).Count -eq 1
    $keptOfflineOutput = @($outputPaths | Where-Object { $_ -ieq $offlineOutput }).Count -eq 1
    $removedAll = (-not (@($itemPaths | Where-Object { $_ -ieq $missingArchive -or $_ -ieq $legacySkipped }).Count)) -and
        (-not (@($outputPaths | Where-Object { $_ -ieq $deadOutput }).Count))
    $log = Read-Text (Join-Path $local 'SmartZip\watch.log')
    $logCleaned = $log -match '清理失效处理标记'
    $validDirUntouched = (Test-Path -LiteralPath (Join-Path $existingOut 'kept.txt')) -and
        (Test-Path -LiteralPath (Join-Path $elsewhere 'kept.txt'))
    Report 'manifest_invalid_entries_cleaned_valid_kept' (
        $pruned -and $removedAll -and $keptPresent -and $keptExisting -and $keptElsewhere -and
        $keptOfflineItem -and $keptOfflineOutput -and $logCleaned -and $validDirUntouched) (
        "pruned=" + $pruned + " removedAll=" + $removedAll + " presentItem=" + $keptPresent +
        " existingOutput=" + $keptExisting + " elsewhereOutput=" + $keptElsewhere +
        " offlineItem=" + $keptOfflineItem + " offlineOutput=" + $keptOfflineOutput +
        " logCleaned=" + $logCleaned + " validDirs=" + $validDirUntouched +
        " items=" + ($itemPaths -join ';') + " outputs=" + ($outputPaths -join ';'))
} catch { Report 'manifest_invalid_entries_cleaned_valid_kept' $false $_.Exception.Message }
finally { Stop-ProcessSafe $wp; $wp = $null }

# ---------- 269-6: moved-out same file (same name/MD5/mtime) is reprocessed when moved back ----------
try {
    $d = Join-Path $OutDir 'roundtrip-same-file'
    $watchDir = Join-Path $d 'downloads'
    $stage = Join-Path $d 'stage'
    $parked = Join-Path $d 'parked'
    New-Item -ItemType Directory -Path $watchDir, "$stage\roundtripdir", $parked -Force | Out-Null
    Set-Content -LiteralPath (Join-Path $stage 'roundtripdir\payload.txt') -Value 'roundtrip-269' -Encoding ASCII
    Set-Content -LiteralPath (Join-Path $stage 'roundtripdir\extra.txt') -Value 'roundtrip-269-extra' -Encoding ASCII
    New-Zip (Join-Path $stage 'roundtrip.zip') $stage @('roundtripdir')
    Write-WatchIni @($watchDir)
    $wp = Start-Watcher
    $source = Join-Path $watchDir 'roundtrip.zip'
    $product = Join-Path $watchDir 'roundtripdir'
    Copy-Item -LiteralPath (Join-Path $stage 'roundtrip.zip') $source -Force
    $firstDone = Wait-Until {
        $item = Read-StateItem $statePath $source
        return ($item -and $item.Status -eq 'done' -and (Test-Path -LiteralPath (Join-Path $product 'payload.txt')) -and (Has-Output $statePath $product))
    } 25
    $hashBefore = (Get-FileHash -LiteralPath $source -Algorithm MD5).Hash
    $mtimeBefore = (Get-Item -LiteralPath $source).LastWriteTimeUtc.ToString('o')
    $lengthBefore = (Get-Item -LiteralPath $source).Length
    $markerBefore = [bool](Read-StateItem $statePath $source) -and (Has-Output $statePath $product)
    # Move both source archive and extracted product away; live event/periodic scan must clear both markers.
    $parkedSource = Join-Path $parked 'roundtrip.zip'
    Move-Item -LiteralPath $source -Destination $parkedSource -Force
    Move-Item -LiteralPath $product -Destination (Join-Path $parked 'roundtripdir') -Force
    $cleared = Wait-Until {
        return (-not (Read-StateItem $statePath $source)) -and (-not (Has-Output $statePath $product))
    } 12
    $parkedHash = (Get-FileHash -LiteralPath $parkedSource -Algorithm MD5).Hash
    $parkedMtime = (Get-Item -LiteralPath $parkedSource).LastWriteTimeUtc.ToString('o')
    # Move the exact same file (same name, content MD5, size and mtime; mtime not touched) back into watch dir.
    Move-Item -LiteralPath $parkedSource -Destination $source -Force
    $secondDone = Wait-Until {
        $item = Read-StateItem $statePath $source
        return ($item -and $item.Status -eq 'done' -and (Test-Path -LiteralPath (Join-Path $product 'payload.txt')) -and
            (Test-Path -LiteralPath (Join-Path $product 'extra.txt')))
    } 30
    Start-Sleep -Milliseconds 400
    $hashAfter = (Get-FileHash -LiteralPath $source -Algorithm MD5).Hash
    $mtimeAfter = (Get-Item -LiteralPath $source).LastWriteTimeUtc.ToString('o')
    $lengthAfter = (Get-Item -LiteralPath $source).Length
    $sameFile = ($hashBefore -eq $hashAfter) -and ($hashBefore -eq $parkedHash) -and ($mtimeBefore -eq $mtimeAfter) -and
        ($mtimeBefore -eq $parkedMtime) -and ($lengthBefore -eq $lengthAfter)
    $secondContent = Read-Text (Join-Path $product 'payload.txt')
    $records = @(Get-WatchRecords 'roundtrip.zip')
    $recordOk = ($records.Count -ge 2) -and (@($records | Where-Object { $_.Result -eq '已解压' }).Count -ge 2)
    $itemAfter = Read-StateItem $statePath $source
    $markerAfter = [bool]$itemAfter -and (Has-Output $statePath $product)
    Report 'moved_out_same_file_reprocessed' (
        $firstDone -and $markerBefore -and $cleared -and $secondDone -and $sameFile -and
        ($secondContent.Trim() -eq 'roundtrip-269') -and $recordOk -and $markerAfter) (
        "firstDone=" + $firstDone + " markerBefore=" + $markerBefore + " cleared=" + $cleared +
        " secondDone=" + $secondDone + " sameFile=" + $sameFile + " hashBefore=" + $hashBefore +
        " hashAfter=" + $hashAfter + " mtimeSame=" + ($mtimeBefore -eq $mtimeAfter) +
        " records=" + $records.Count + " recordOk=" + $recordOk + " markerAfter=" + $markerAfter)
} catch { Report 'moved_out_same_file_reprocessed' $false $_.Exception.Message }
finally { Stop-ProcessSafe $wp; $wp = $null }

# ---------- 269-7: rename inside watch dir clears old marker and new name is processed ----------
try {
    $d = Join-Path $OutDir 'renamed-source'
    $watchDir = Join-Path $d 'downloads'
    $stage = Join-Path $d 'stage'
    New-Item -ItemType Directory -Path $watchDir, "$stage\renamedout" -Force | Out-Null
    Set-Content -LiteralPath (Join-Path $stage 'renamedout\payload.txt') -Value 'renamed-269' -Encoding ASCII
    Set-Content -LiteralPath (Join-Path $stage 'renamedout\extra.txt') -Value 'renamed-269-extra' -Encoding ASCII
    New-Zip (Join-Path $stage 'renamed.zip') $stage @('renamedout')
    Write-WatchIni @($watchDir)
    $wp = Start-Watcher
    $oldSource = Join-Path $watchDir 'before-rename.zip'
    $newSource = Join-Path $watchDir 'after-rename.zip'
    $oldProduct = Join-Path $watchDir 'renamedout'
    Copy-Item -LiteralPath (Join-Path $stage 'renamed.zip') $oldSource -Force
    $firstDone = Wait-Until {
        $item = Read-StateItem $statePath $oldSource
        return ($item -and $item.Status -eq 'done' -and (Test-Path -LiteralPath (Join-Path $oldProduct 'payload.txt')) -and (Has-Output $statePath $oldProduct))
    } 25
    Rename-Item -LiteralPath $oldSource -NewName 'after-rename.zip'
    $oldPruned = Wait-Until { -not (Read-StateItem $statePath $oldSource) } 12
    $newDone = Wait-Until {
        $item = Read-StateItem $statePath $newSource
        return ($item -and $item.Status -eq 'done' -and $item.Output -and (Test-Path -LiteralPath $item.Output))
    } 30
    $newItem = Read-StateItem $statePath $newSource
    $recordsNew = @(Get-WatchRecords 'after-rename.zip')
    $recordOk = (@($recordsNew | Where-Object { $_.Result -eq '已解压' }).Count -ge 1)
    $oldProductKept = Test-Path -LiteralPath (Join-Path $oldProduct 'payload.txt')
    Report 'renamed_archive_marker_cleaned_and_new_name_processed' (
        $firstDone -and $oldPruned -and $newDone -and [bool]$newItem -and $recordOk -and $oldProductKept) (
        "firstDone=" + $firstDone + " oldMarkerPruned=" + $oldPruned + " newDone=" + $newDone +
        " out=" + $(if ($newItem) { $newItem.Output } else { '' }) + " recordsNew=" + $recordsNew.Count +
        " recordOk=" + $recordOk + " oldProductKept=" + $oldProductKept)
} catch { Report 'renamed_archive_marker_cleaned_and_new_name_processed' $false $_.Exception.Message }
finally { Stop-ProcessSafe $wp; $wp = $null }

# ---------- 269-8: fast move-out then move-back in the same event window still reprocesses ----------
try {
    $d = Join-Path $OutDir 'fast-move-back'
    $watchDir = Join-Path $d 'downloads'
    $stage = Join-Path $d 'stage'
    $parked = Join-Path $d 'parked'
    New-Item -ItemType Directory -Path $watchDir, "$stage\fastdir", $parked -Force | Out-Null
    Set-Content -LiteralPath (Join-Path $stage 'fastdir\payload.txt') -Value 'fast-269' -Encoding ASCII
    Set-Content -LiteralPath (Join-Path $stage 'fastdir\extra.txt') -Value 'fast-269-extra' -Encoding ASCII
    New-Zip (Join-Path $stage 'fast.zip') $stage @('fastdir')
    Write-WatchIni @($watchDir)
    $wp = Start-Watcher
    $source = Join-Path $watchDir 'fast.zip'
    $product = Join-Path $watchDir 'fastdir'
    Copy-Item -LiteralPath (Join-Path $stage 'fast.zip') $source -Force
    $firstDone = Wait-Until {
        $item = Read-StateItem $statePath $source
        return ($item -and $item.Status -eq 'done' -and (Test-Path -LiteralPath (Join-Path $product 'payload.txt')) -and (Has-Output $statePath $product))
    } 25
    $hashBefore = (Get-FileHash -LiteralPath $source -Algorithm MD5).Hash
    $mtimeBefore = (Get-Item -LiteralPath $source).LastWriteTimeUtc.ToString('o')
    $markerBefore = [bool](Read-StateItem $statePath $source) -and (Has-Output $statePath $product)
    # Move out and immediately back with no wait for an intermediate scan (same event window).
    Move-Item -LiteralPath $source -Destination (Join-Path $parked 'fast.zip') -Force
    Move-Item -LiteralPath (Join-Path $parked 'fast.zip') -Destination $source -Force
    $reprocessed = Wait-Until {
        $records = @(Get-WatchRecords 'fast.zip')
        $item = Read-StateItem $statePath $source
        $doneCount = @($records | Where-Object { $_.Result -eq '已解压' }).Count
        return ($doneCount -ge 2) -and $item -and $item.Status -eq 'done' -and $item.Output -and (Test-Path -LiteralPath $item.Output)
    } 30
    $afterItem = Read-StateItem $statePath $source
    $hashAfter = (Get-FileHash -LiteralPath $source -Algorithm MD5).Hash
    $mtimeAfter = (Get-Item -LiteralPath $source).LastWriteTimeUtc.ToString('o')
    $sameFile = ($hashBefore -eq $hashAfter) -and ($mtimeBefore -eq $mtimeAfter)
    $newOutputOk = [bool]$afterItem -and $afterItem.Output -and (Test-Path -LiteralPath $afterItem.Output) -and
        ($afterItem.Output.TrimEnd('\') -ine $product.TrimEnd('\'))
    $recordsAfter = @(Get-WatchRecords 'fast.zip')
    # Also move the existing product out and immediately back: its output marker must be invalidated even though it is present again.
    Move-Item -LiteralPath $product -Destination (Join-Path $parked 'fastdir') -Force
    Move-Item -LiteralPath (Join-Path $parked 'fastdir') -Destination $product -Force
    $outputMarkerCleared = Wait-Until { -not (Has-Output $statePath $product) } 12
    $outputStillThere = Test-Path -LiteralPath (Join-Path $product 'payload.txt')
    Report 'fast_move_out_and_back_same_file_reprocessed' (
        $firstDone -and $markerBefore -and $reprocessed -and $sameFile -and $newOutputOk -and
        $outputMarkerCleared -and $outputStillThere) (
        "firstDone=" + $firstDone + " markerBefore=" + $markerBefore + " reprocessed=" + $reprocessed +
        " sameFile=" + $sameFile + " records=" + $recordsAfter.Count +
        " newOut=" + $(if ($afterItem) { $afterItem.Output } else { '' }) + " newOutputOk=" + $newOutputOk +
        " outputMarkerCleared=" + $outputMarkerCleared + " outputStillThere=" + $outputStillThere)
} catch { Report 'fast_move_out_and_back_same_file_reprocessed' $false $_.Exception.Message }
finally { Stop-ProcessSafe $wp; $wp = $null }

if ($failed -gt 0) { exit 1 }
