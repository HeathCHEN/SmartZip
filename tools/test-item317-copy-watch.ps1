# Targeted headless checks for item 317:
# A/B copy + delete-original-extraction-result behavior on both normal CLI extraction and the
# download watcher, plus the copyTo/delAfterCopy switch semantics (success/failure/skip and
# source-archive rules). Notifications themselves are verified by test-item317-watch-copy-notify.ps1
# on the Win11 interactive VM; this script keeps watch notifications off so it is headless-safe.
# Uses synthetic fixtures only; never reads real user data.
param(
    [Parameter(Mandatory)][string]$Package,
    [string]$OutDir = ''
)
$ErrorActionPreference = 'Stop'
# 统一隔离 LOCALAPPDATA/TEMP，测试不得写入真实用户预览缓存目录。
. (Join-Path $PSScriptRoot 'isolate-test-env.ps1')
$null = Initialize-TestIsolation -Name 'test-item317-copy-watch'
# 测试夹具删除走永久删除，避免污染真实回收站（产品正常运行时无此变量）。
$env:SMARTZIP_TEST_PERMANENT_DELETE = '1'
$packagePath = (Resolve-Path -LiteralPath $Package).Path
if (!$OutDir) { $OutDir = Join-Path ([IO.Path]::GetTempPath()) ('sz-item317-' + [guid]::NewGuid().ToString('N')) }
$OutDir = [IO.Path]::GetFullPath($OutDir)
if (Test-Path -LiteralPath $OutDir) { Remove-Item -LiteralPath $OutDir -Recurse -Force }
New-Item -ItemType Directory -Path $OutDir -Force | Out-Null

$ws = Join-Path $OutDir 'workspace'
$local = Join-Path $ws 'localappdata'
New-Item -ItemType Directory -Path $ws, $local -Force | Out-Null
Copy-Item -LiteralPath (Join-Path $packagePath 'SmartZip.exe') (Join-Path $ws 'SmartZip.exe') -Force
Copy-Item -LiteralPath (Join-Path $packagePath '7-zip') (Join-Path $ws '7-zip') -Recurse -Force
$exe = Join-Path $ws 'SmartZip.exe'
$sz7 = Join-Path $ws '7-zip\7z.exe'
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
        } catch [IO.IOException] { Start-Sleep -Milliseconds 50 }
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
function Read-StateItem([string]$itemPath) {
    $items = @()
    $text = Read-Text (Join-Path $local 'SmartZip\watch-state.txt')
    if ($text.Length -gt 0 -and $text[0] -eq [char]0xFEFF) { $text = $text.Substring(1) }
    foreach ($line in ($text -split '\r?\n')) {
        if (!$line) { continue }
        $fields = $line -split "`t"
        if ($fields.Count -ge 6 -and $fields[0] -eq 'item') {
            $items += [pscustomobject]@{
                Key = (Decode-Cache $fields[1]); Sig = $fields[2]; Status = $fields[3]
                Time = $fields[4]; Output = (Decode-Cache $fields[5])
            }
        }
    }
    return @($items | Where-Object { $_.Key -ieq $itemPath }) | Select-Object -First 1
}
function Write-AppIni([string[]]$watchDirs, [hashtable]$opts) {
    $settings = @{
        autoUpdate = 0; resultNotify = 0; openFolderAfter = 0; mojibakeFix = 0
        winrarFallback = 0; bsdtarFallback = 0; extractToSameNameFolder = 0; extractPrecheck = 0
        delSource = 0; delWhenHasPass = 0; copyTo = 0; copyToDir = ''; delAfterCopy = 0
        copyCancelCleanup = 1; nesting = 0; nestingMuilt = 0; addDir2Pass = 0
        dynamicPassSort = 1; autoAddPass = 0; logLevel = 5; cmdLog = 0; passProbe = 1
        embeddedAuto = 1; watchEnabled = 1; watchAuto = 1; watchSilent = 1
        watchRecursive = 0; watchInterval = 3600; watchStable = 3
        watchNotifyStartup = 0; watchNotifyExtractStart = 0; watchNotifyExtractDone = 0
        language = 'zh-CN'
    }
    foreach ($key in $opts.Keys) { $settings[$key] = $opts[$key] }
    $lines = @('[set]', ('zipDir=' + $ws + '\7-zip'), 'icon=')
    foreach ($key in @('language','autoUpdate','resultNotify','openFolderAfter','mojibakeFix','winrarFallback',
        'bsdtarFallback','extractToSameNameFolder','extractPrecheck','delSource','delWhenHasPass','copyTo','copyToDir',
        'delAfterCopy','copyCancelCleanup','nesting','nestingMuilt','addDir2Pass','dynamicPassSort','autoAddPass',
        'logLevel','cmdLog','passProbe','embeddedAuto','watchEnabled','watchAuto','watchSilent','watchRecursive',
        'watchInterval','watchStable','watchNotifyStartup','watchNotifyExtractStart','watchNotifyExtractDone')) {
        $lines += ($key + '=' + $settings[$key])
    }
    $text = ($lines -join "`r`n") + "`r`n`r`n[watchDirs]`r`n"
    if ($watchDirs) {
        $n = 0
        foreach ($dir in $watchDirs) { $n++; $text += "$n=$dir`r`n" }
    }
    [IO.File]::WriteAllText((Join-Path $ws 'SmartZip.ini'), $text, $enc)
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
function Stop-Watcher($proc) {
    if ($proc -and -not $proc.HasExited) { try { $proc.Kill(); $proc.WaitForExit(3000) | Out-Null } catch {} }
    $pidFile = Join-Path $local 'SmartZip\watch.pid'
    if (Test-Path -LiteralPath $pidFile) {
        try {
            $value = [int](([IO.File]::ReadAllText($pidFile)).Trim())
            if ($value -gt 0) { Stop-Process -Id $value -Force -ErrorAction SilentlyContinue }
        } catch { }
    }
    Get-Process SmartZip -ErrorAction SilentlyContinue | Where-Object {
        try { $_.Path -eq $exe } catch { $false }
    } | ForEach-Object { try { if (!$_.HasExited) { $_.Kill() } } catch { } }
    Start-Sleep -Milliseconds 150
}
function Wait-Until([scriptblock]$probe, [int]$seconds) {
    $deadline = [DateTime]::UtcNow.AddSeconds($seconds)
    while ([DateTime]::UtcNow -lt $deadline) {
        try { if (& $probe) { return $true } } catch { }
        Start-Sleep -Milliseconds 150
    }
    try { return [bool](& $probe) } catch { return $false }
}
function Wait-WatchPid([int]$seconds = 10) {
    return Wait-Until {
        $path = Join-Path $local 'SmartZip\watch.pid'
        if (Test-Path -LiteralPath $path) {
            try { if ([int]((Read-Text $path).Trim()) -gt 0) { return $true } } catch { }
        }
    } $seconds
}
function Get-Records([string]$name) {
    return @(Read-Records (Join-Path $local 'SmartZip\watch-records.txt') | Where-Object { $_.Name -eq $name })
}
function Wait-Record([string]$name, [string]$result, [int]$seconds) {
    $deadline = [DateTime]::UtcNow.AddSeconds($seconds)
    while ([DateTime]::UtcNow -lt $deadline) {
        $hit = @(Get-Records $name | Where-Object { $_.Result -eq $result })
        if ($hit.Count -gt 0) { return $hit[0] }
        Start-Sleep -Milliseconds 150
    }
    return $null
}
function Invoke-App([string[]]$arguments, [int]$timeoutSec = 60) {
    $argLine = ($arguments | ForEach-Object {
        if ($_ -match '[\s"]') { '"' + ($_ -replace '"', '\"') + '"' } else { $_ }
    }) -join ' '
    $proc = Start-Process -FilePath $exe -ArgumentList $argLine -WorkingDirectory $ws -PassThru -Wait -WindowStyle Hidden
    $code = $proc.ExitCode
    if ($null -eq $code) { $code = -1 }
    return [pscustomobject]@{ Code = $code }
}

$failed = 0
$wp = $null
function Report([string]$name, [bool]$ok, [string]$detail) {
    Write-Output ("CASE|$name|" + $(if ($ok) { 'PASS' } else { 'FAIL' }) + "|$detail")
    if (!$ok) { $script:failed++ }
}
function New-CaseDir([string]$name) {
    $dir = Join-Path $OutDir $name
    New-Item -ItemType Directory -Path $dir -Force | Out-Null
    return $dir
}

try {
    # ---------- 317-1: CLI x + archive-name layout, delAfterCopy=1 ----------
    try {
        $d = New-CaseDir 'cli-archive-name'
        $srcDir = Join-Path $d 'src'
        $stage = Join-Path $d 'stage'
        $dest = Join-Path $d 'dest'
        New-Item -ItemType Directory -Path $srcDir, "$stage\payload\pkg", $dest -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $stage 'payload\pkg\a.txt') -Value 'item317-a' -Encoding ASCII
        Set-Content -LiteralPath (Join-Path $stage 'payload\pkg\b.txt') -Value 'item317-b' -Encoding ASCII
        New-Zip (Join-Path $stage 'fixture.zip') $stage @('payload')
        $zip = Join-Path $srcDir 'fixture.zip'
        Copy-Item -LiteralPath (Join-Path $stage 'fixture.zip') $zip -Force
        Write-AppIni @() @{ copyTo = 1; copyToDir = $dest; delAfterCopy = 1; delSource = 0 }
        $resPath = Join-Path $d 'result.json'
        $r = Invoke-App @('x', '--notify=off', '--open-folder=off', '--mojibake=off', '--output=source', '--layout=archive-name', "--result=$resPath", $zip)
        $copiedOk = Test-Path -LiteralPath (Join-Path $dest 'fixture\payload\pkg\a.txt')
        $extractedGone = -not (Test-Path -LiteralPath (Join-Path $srcDir 'fixture'))
        $sourceKept = Test-Path -LiteralPath $zip
        $resText = if (Test-Path -LiteralPath $resPath) { [IO.File]::ReadAllText($resPath, [Text.Encoding]::UTF8) } else { '' }
        $resOk = $resText -match '"status"\s*:\s*"ok"'
        Report 'cli_copy_del_after_removes_extracted_keeps_copy_and_source' ([bool]($r.Code -eq 0 -and $copiedOk -and $extractedGone -and $sourceKept -and $resOk)) (
            "exit=$($r.Code) copied=$copiedOk extractedGone=$extractedGone sourceKept=$sourceKept resultOk=$resOk")
    } catch { Report 'cli_copy_del_after_removes_extracted_keeps_copy_and_source' $false $_.Exception.Message }

    # ---------- 317-2: CLI x + direct layout with multiple top-level outputs ----------
    try {
        $d = New-CaseDir 'cli-direct'
        $srcDir = Join-Path $d 'src'
        $stage = Join-Path $d 'stage'
        $dest = Join-Path $d 'dest'
        New-Item -ItemType Directory -Path $srcDir, "$stage\dir", $dest -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $stage 'top.txt') -Value 'top-317' -Encoding ASCII
        Set-Content -LiteralPath (Join-Path $stage 'dir\inner.txt') -Value 'inner-317' -Encoding ASCII
        New-Zip (Join-Path $stage 'multi.zip') $stage @('top.txt', 'dir')
        $zip = Join-Path $srcDir 'multi.zip'
        Copy-Item -LiteralPath (Join-Path $stage 'multi.zip') $zip -Force
        Write-AppIni @() @{ copyTo = 1; copyToDir = $dest; delAfterCopy = 1; delSource = 0 }
        $r = Invoke-App @('x', '--notify=off', '--open-folder=off', '--mojibake=off', '--output=source', '--layout=direct', $zip)
        $copiedOk = (Test-Path -LiteralPath (Join-Path $dest 'top.txt')) -and (Test-Path -LiteralPath (Join-Path $dest 'dir\inner.txt'))
        $allGone = (-not (Test-Path -LiteralPath (Join-Path $srcDir 'top.txt'))) -and (-not (Test-Path -LiteralPath (Join-Path $srcDir 'dir')))
        $sourceKept = Test-Path -LiteralPath $zip
        Report 'cli_copy_del_after_direct_layout_removes_all_top_level' ([bool]($r.Code -eq 0 -and $copiedOk -and $allGone -and $sourceKept)) (
            "exit=$($r.Code) copied=$copiedOk allGone=$allGone sourceKept=$sourceKept")
    } catch { Report 'cli_copy_del_after_direct_layout_removes_all_top_level' $false $_.Exception.Message }

    # ---------- 317-3: CLI x + delSource=1 keeps source-delete rule together with delAfterCopy=1 ----------
    try {
        $d = New-CaseDir 'cli-del-source'
        $srcDir = Join-Path $d 'src'
        $stage = Join-Path $d 'stage'
        $dest = Join-Path $d 'dest'
        New-Item -ItemType Directory -Path $srcDir, "$stage\payload\pkg", $dest -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $stage 'payload\pkg\a.txt') -Value 'src-del-317' -Encoding ASCII
        Set-Content -LiteralPath (Join-Path $stage 'payload\pkg\b.txt') -Value 'src-del-317b' -Encoding ASCII
        New-Zip (Join-Path $stage 'drop.zip') $stage @('payload')
        $zip = Join-Path $srcDir 'drop.zip'
        Copy-Item -LiteralPath (Join-Path $stage 'drop.zip') $zip -Force
        Write-AppIni @() @{ copyTo = 1; copyToDir = $dest; delAfterCopy = 1; delSource = 1 }
        $r = Invoke-App @('x', '--notify=off', '--open-folder=off', '--mojibake=off', '--output=source', '--layout=archive-name', $zip)
        $copiedOk = Test-Path -LiteralPath (Join-Path $dest 'drop\payload\pkg\a.txt')
        $extractedGone = -not (Test-Path -LiteralPath (Join-Path $srcDir 'drop'))
        $sourceGone = -not (Test-Path -LiteralPath $zip)
        Report 'cli_copy_del_after_respects_del_source' ([bool]($r.Code -eq 0 -and $copiedOk -and $extractedGone -and $sourceGone)) (
            "exit=$($r.Code) copied=$copiedOk extractedGone=$extractedGone sourceGone=$sourceGone")
    } catch { Report 'cli_copy_del_after_respects_del_source' $false $_.Exception.Message }

    # ---------- 317-4: CLI x copy failure keeps extracted results (even with delAfterCopy=1) ----------
    try {
        $d = New-CaseDir 'cli-copy-fail'
        $srcDir = Join-Path $d 'src'
        $stage = Join-Path $d 'stage'
        New-Item -ItemType Directory -Path $srcDir, "$stage\payload\pkg" -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $stage 'payload\pkg\keep.txt') -Value 'keep-on-copy-fail-317' -Encoding ASCII
        Set-Content -LiteralPath (Join-Path $stage 'payload\pkg\keep2.txt') -Value 'keep-on-copy-fail-317b' -Encoding ASCII
        New-Zip (Join-Path $stage 'failcopy.zip') $stage @('payload')
        $zip = Join-Path $srcDir 'failcopy.zip'
        Copy-Item -LiteralPath (Join-Path $stage 'failcopy.zip') $zip -Force
        Write-AppIni @() @{ copyTo = 1; copyToDir = ''; delAfterCopy = 1; delSource = 0 }
        $resPath = Join-Path $d 'result.json'
        $r = Invoke-App @('x', '--notify=off', '--open-folder=off', '--mojibake=off', '--output=source', '--layout=archive-name', "--result=$resPath", $zip)
        $extractedKept = Test-Path -LiteralPath (Join-Path $srcDir 'failcopy\payload\pkg\keep.txt')
        $resText = if (Test-Path -LiteralPath $resPath) { [IO.File]::ReadAllText($resPath, [Text.Encoding]::UTF8) } else { '' }
        $reasonOk = $resText.Contains('目标文件夹为空')
        Report 'cli_copy_failure_keeps_extracted_result' ([bool]($extractedKept -and $reasonOk)) (
            "kept=$extractedKept failedReasonRecorded=$reasonOk exit=$($r.Code)")
    } catch { Report 'cli_copy_failure_keeps_extracted_result' $false $_.Exception.Message }

    # ---------- 317-5: watcher + copyTo without delAfterCopy keeps both extraction and copy ----------
    try {
        $d = New-CaseDir 'watch-copy-keep'
        $local = Join-Path $d 'localappdata'
        $watch = Join-Path $d 'downloads'; $dest = Join-Path $d 'dest'; $stage = Join-Path $d 'stage'
        New-Item -ItemType Directory -Path $local, $watch, $dest, "$stage\payload\pkg" -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $stage 'payload\pkg\a.txt') -Value 'watch-keep-317' -Encoding ASCII
        Set-Content -LiteralPath (Join-Path $stage 'payload\pkg\b.txt') -Value 'watch-keep-317b' -Encoding ASCII
        New-Zip (Join-Path $stage 'keep317.zip') $stage @('payload')
        Write-AppIni @($watch) @{ copyTo = 1; copyToDir = $dest; delAfterCopy = 0; delSource = 0; watchSilent = 1 }
        $wp = Start-Watcher
        $null = Wait-WatchPid 10
        Start-Sleep -Milliseconds 400
        Copy-Item -LiteralPath (Join-Path $stage 'keep317.zip') (Join-Path $watch 'keep317.zip') -Force
        $rec = Wait-Record 'keep317.zip' '已解压' 25
        $outPath = Join-Path $watch 'payload\pkg\a.txt'
        $destPath = Join-Path $dest 'payload\pkg\a.txt'
        $srcPath = Join-Path $watch 'keep317.zip'
        $keptOk = Test-Path -LiteralPath $outPath
        $copiedOk = Test-Path -LiteralPath $destPath
        $sourceOk = Test-Path -LiteralPath $srcPath
        $recordOk = $rec -and ($rec.Output -ieq (Join-Path $watch 'payload'))
        $state = Read-StateItem $srcPath
        $stateOk = $state -and $state.Status -eq 'done' -and ($state.Output -ieq (Join-Path $watch 'payload'))
        Report 'watch_copy_keeps_extracted_and_records_output' ([bool]($rec -and $keptOk -and $copiedOk -and $sourceOk -and $recordOk -and $stateOk)) (
            "record=$($rec.Result) kept=$keptOk copied=$copiedOk sourceKept=$sourceOk outputRecorded=$recordOk stateOk=$stateOk recordOutput=[$($rec.Output)]")
    } catch { Report 'watch_copy_keeps_extracted_and_records_output' $false $_.Exception.Message }
    finally { try { Stop-Watcher $wp } catch {}; $wp = $null }

    # ---------- 317-6: watcher + copyTo + delAfterCopy removes extraction, keeps copy & source, keeps record path ----------
    try {
        $d = New-CaseDir 'watch-copy-del'
        $local = Join-Path $d 'localappdata'
        $watch = Join-Path $d 'downloads'; $dest = Join-Path $d 'dest'; $stage = Join-Path $d 'stage'
        New-Item -ItemType Directory -Path $local, $watch, $dest, "$stage\payload\pkg" -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $stage 'payload\pkg\a.txt') -Value 'watch-del-317' -Encoding ASCII
        Set-Content -LiteralPath (Join-Path $stage 'payload\pkg\b.txt') -Value 'watch-del-317b' -Encoding ASCII
        New-Zip (Join-Path $stage 'del317.zip') $stage @('payload')
        Write-AppIni @($watch) @{ copyTo = 1; copyToDir = $dest; delAfterCopy = 1; delSource = 0; watchSilent = 1 }
        $wp = Start-Watcher
        $null = Wait-WatchPid 10
        Start-Sleep -Milliseconds 400
        Copy-Item -LiteralPath (Join-Path $stage 'del317.zip') (Join-Path $watch 'del317.zip') -Force
        $rec = Wait-Record 'del317.zip' '已解压' 25
        Start-Sleep -Milliseconds 700
        $extractedDir = Join-Path $watch 'payload'
        $destOk = (Test-Path -LiteralPath (Join-Path $dest 'payload\pkg\a.txt')) -and (Test-Path -LiteralPath (Join-Path $dest 'payload\pkg\b.txt'))
        $extractedGone = -not (Test-Path -LiteralPath $extractedDir)
        $sourceOk = Test-Path -LiteralPath (Join-Path $watch 'del317.zip')
        $recordOk = $rec -and ($rec.Output -ieq $extractedDir)
        $state = Read-StateItem (Join-Path $watch 'del317.zip')
        $stateOk = $state -and $state.Status -eq 'done' -and ($state.Output -ieq $extractedDir)
        $recordCount = @(Get-Records 'del317.zip').Count
        Report 'watch_copy_del_after_removes_extracted_keeps_copy_source_and_record' ([bool]($rec -and $destOk -and $extractedGone -and $sourceOk -and $recordOk -and $stateOk -and $recordCount -eq 1)) (
            "copied=$destOk extractedGone=$extractedGone sourceKept=$sourceOk recordOutput=[$($rec.Output)] recordPathOk=$recordOk stateOk=$stateOk recordCount=$recordCount")
    } catch { Report 'watch_copy_del_after_removes_extracted_keeps_copy_source_and_record' $false $_.Exception.Message }
    finally { try { Stop-Watcher $wp } catch {}; $wp = $null }

    # ---------- 317-7: watcher copy failure keeps extraction and records failure ----------
    try {
        $d = New-CaseDir 'watch-copy-fail'
        $local = Join-Path $d 'localappdata'
        $watch = Join-Path $d 'downloads'; $stage = Join-Path $d 'stage'
        New-Item -ItemType Directory -Path $local, $watch, "$stage\payload\pkg" -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $stage 'payload\pkg\a.txt') -Value 'watch-fail-317' -Encoding ASCII
        Set-Content -LiteralPath (Join-Path $stage 'payload\pkg\b.txt') -Value 'watch-fail-317b' -Encoding ASCII
        New-Zip (Join-Path $stage 'fail317.zip') $stage @('payload')
        Write-AppIni @($watch) @{ copyTo = 1; copyToDir = ''; delAfterCopy = 1; delSource = 0; watchSilent = 1 }
        $wp = Start-Watcher
        $null = Wait-WatchPid 10
        Start-Sleep -Milliseconds 400
        Copy-Item -LiteralPath (Join-Path $stage 'fail317.zip') (Join-Path $watch 'fail317.zip') -Force
        $rec = Wait-Record 'fail317.zip' '失败' 25
        $outPath = Join-Path $watch 'payload\pkg\a.txt'
        $keptOk = Test-Path -LiteralPath $outPath
        $sourceOk = Test-Path -LiteralPath (Join-Path $watch 'fail317.zip')
        $reasonOk = $rec -and $rec.Reason.Contains('目标文件夹为空')
        $state = Read-StateItem (Join-Path $watch 'fail317.zip')
        $stateOk = $state -and $state.Status -eq 'failed'
        Report 'watch_copy_failure_keeps_extracted_and_records_failure' ([bool]($rec -and $keptOk -and $sourceOk -and $reasonOk -and $stateOk)) (
            "result=$($rec.Result) kept=$keptOk sourceKept=$sourceOk reasonOk=$reasonOk stateStatus=$($state.Status)")
    } catch { Report 'watch_copy_failure_keeps_extracted_and_records_failure' $false $_.Exception.Message }
    finally { try { Stop-Watcher $wp } catch {}; $wp = $null }

    # ---------- 317-8: watcher copy skipped (archive-like result, silent mode) keeps extraction ----------
    try {
        $d = New-CaseDir 'watch-copy-skip'
        $local = Join-Path $d 'localappdata'
        $watch = Join-Path $d 'downloads'; $dest = Join-Path $d 'dest'; $stage = Join-Path $d 'stage'
        New-Item -ItemType Directory -Path $local, $watch, $dest, "$stage\payload" -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $stage 'payload\inner.txt') -Value 'inner-317' -Encoding ASCII
        New-Zip (Join-Path $stage 'inner.zip') $stage @('payload')
        $outerStage = Join-Path $d 'outerstage'
        New-Item -ItemType Directory -Path $outerStage -Force | Out-Null
        Copy-Item -LiteralPath (Join-Path $stage 'inner.zip') (Join-Path $outerStage 'inner.zip') -Force
        New-Zip (Join-Path $d 'outer317.zip') $outerStage @('inner.zip')
        Write-AppIni @($watch) @{ copyTo = 1; copyToDir = $dest; delAfterCopy = 1; delSource = 0; watchSilent = 1; nesting = 0 }
        $wp = Start-Watcher
        $null = Wait-WatchPid 10
        Start-Sleep -Milliseconds 400
        Copy-Item -LiteralPath (Join-Path $d 'outer317.zip') (Join-Path $watch 'outer317.zip') -Force
        $rec = Wait-Record 'outer317.zip' '已解压' 25
        Start-Sleep -Milliseconds 500
        $innerKept = Test-Path -LiteralPath (Join-Path $watch 'inner.zip')
        $sourceOk = Test-Path -LiteralPath (Join-Path $watch 'outer317.zip')
        $destNotCopied = -not (Test-Path -LiteralPath (Join-Path $dest 'inner.zip'))
        Report 'watch_copy_skipped_keeps_extracted_result' ([bool]($rec -and $innerKept -and $sourceOk -and $destNotCopied)) (
            "result=$($rec.Result) innerKept=$innerKept sourceKept=$sourceOk skippedCopy=$destNotCopied")
    } catch { Report 'watch_copy_skipped_keeps_extracted_result' $false $_.Exception.Message }
    finally { try { Stop-Watcher $wp } catch {}; $wp = $null }
} finally {
    try { if ($wp) { Stop-Watcher $wp } } catch { }
    Get-Process SmartZip -ErrorAction SilentlyContinue | Where-Object {
        try { $_.Path -eq $exe } catch { $false }
    } | ForEach-Object { try { if (!$_.HasExited) { $_.Kill() } } catch { } }
}
if ($script:failed -gt 0) { exit 1 }
exit 0
