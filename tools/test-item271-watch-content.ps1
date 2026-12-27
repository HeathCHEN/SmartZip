# Targeted headless VM checks for item 271: download watcher identifies archives by content
# (same recognition as right-click smart extract) instead of the extension whitelist.
# Covers: renamed ZIP (.KQ) moved into watched folder auto-extracted with watch record; renamed
# archive already present before watcher startup processed on initial scan; embedded-offset
# renamed archive extracted; non-archive file with renamed extension not triggered; rename event
# triggers the content-aware scan; nested/silent flow preserved and processed output not extracted
# twice. Uses synthetic fixtures only; never reads real user vaults or archives.
param(
    [Parameter(Mandatory)][string]$Package,
    [string]$OutDir = ''
)
$ErrorActionPreference = 'Stop'
# 统一隔离 LOCALAPPDATA/TEMP，测试不得写入真实用户预览缓存目录。
. (Join-Path $PSScriptRoot 'isolate-test-env.ps1')
$null = Initialize-TestIsolation -Name 'test-item271-watch-content'
# 测试夹具删除走永久删除，避免污染真实回收站（产品正常运行时无此变量）。
$env:SMARTZIP_TEST_PERMANENT_DELETE = '1'
$packagePath = (Resolve-Path -LiteralPath $Package).Path
if (!$OutDir) { $OutDir = Join-Path ([IO.Path]::GetTempPath()) ('sz-item271-' + [guid]::NewGuid().ToString('N')) }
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
function Stop-ProcessSafe($proc) {
    if ($proc -and -not $proc.HasExited) { try { $proc.Kill(); $proc.WaitForExit(3000) | Out-Null } catch {} }
}
function Get-WatchRecord([string]$name) {
    $records = @(Read-Records (Join-Path $local 'SmartZip\watch-records.txt'))
    return @($records | Where-Object { $_.Name -eq $name }) | Select-Object -Last 1
}
function Get-WatchRecordCount([string]$name) {
    $records = @(Read-Records (Join-Path $local 'SmartZip\watch-records.txt'))
    return @($records | Where-Object { $_.Name -eq $name }).Count
}

$failed = 0
$wp = $null
function Report([string]$name, [bool]$ok, [string]$detail) {
    Write-Output ("CASE|$name|" + $(if ($ok) { 'PASS' } else { 'FAIL' }) + "|$detail")
    if (!$ok) { $script:failed++ }
}

# ---------- 271-1: renamed ZIP (.KQ) moved into watch folder is auto-extracted and recorded ----------
try {
    $d = Join-Path $OutDir 'renamed-kq'
    $watchDir = Join-Path $d 'downloads'
    $stage = Join-Path $d 'stage'
    New-Item -ItemType Directory -Path $watchDir, $stage -Force | Out-Null
    Set-Content -LiteralPath (Join-Path $stage 'report.txt') -Value 'kq-content-271' -Encoding ASCII
    New-Zip (Join-Path $stage 'payload.zip') $stage @('report.txt')
    Copy-Item -LiteralPath (Join-Path $stage 'payload.zip') (Join-Path $stage 'payload.KQ') -Force
    Write-WatchIni $watchDir
    $wp = Start-Watcher
    Start-Sleep -Milliseconds 500
    Copy-Item -LiteralPath (Join-Path $stage 'payload.KQ') (Join-Path $watchDir 'payload.KQ') -Force
    $outFile = Join-Path $watchDir 'report.txt'
    $done = Wait-Until {
        $item = Read-StateItem (Join-Path $local 'SmartZip\watch-state.txt') (Join-Path $watchDir 'payload.KQ')
        return ($item -and $item.Status -eq 'done' -and (Test-Path -LiteralPath $outFile))
    } 25
    Start-Sleep -Milliseconds 400
    $rec = Get-WatchRecord 'payload.KQ'
    $fileOk = (Test-Path -LiteralPath $outFile) -and ((Read-Text $outFile).Trim() -eq 'kq-content-271')
    $item = Read-StateItem (Join-Path $local 'SmartZip\watch-state.txt') (Join-Path $watchDir 'payload.KQ')
    $recordOk = $rec -and $rec.Result -eq '已解压' -and $rec.Mode -eq '静默后台' -and $rec.Output -ieq $outFile
    $stateOk = $item -and $item.Status -eq 'done' -and $item.Output -ieq $outFile
    # Existing-output marker logic must keep the processed archive/output from being extracted again.
    Start-Sleep -Seconds 4
    $recount = Get-WatchRecordCount 'payload.KQ'
    $noRepeat = ($recount -eq 1)
    Report 'renamed_kq_zip_moved_in_auto_extracted' ($done -and $fileOk -and [bool]$recordOk -and [bool]$stateOk -and $noRepeat) (
        "done=$done file=$fileOk recordOk=$([bool]$recordOk) out=$(if ($rec) { $rec.Output } else { '' }) " +
        "result=$(if ($rec) { $rec.Result } else { '' }) stateOk=$([bool]$stateOk) records=$recount")
} catch { Report 'renamed_kq_zip_moved_in_auto_extracted' $false $_.Exception.Message }
finally { Stop-ProcessSafe $wp; $wp = $null }

# ---------- 271-2: renamed archive already in watch folder before startup is processed on scan ----------
try {
    $d = Join-Path $OutDir 'preexisting-kq'
    $watchDir = Join-Path $d 'downloads'
    $stage = Join-Path $d 'stage'
    New-Item -ItemType Directory -Path $watchDir, $stage -Force | Out-Null
    Set-Content -LiteralPath (Join-Path $stage 'existing.txt') -Value 'preexisting-271' -Encoding ASCII
    New-Zip (Join-Path $stage 'existing.zip') $stage @('existing.txt')
    Copy-Item -LiteralPath (Join-Path $stage 'existing.zip') (Join-Path $watchDir 'existing.KQ') -Force
    Write-WatchIni $watchDir
    $wp = Start-Watcher
    $outFile = Join-Path $watchDir 'existing.txt'
    $done = Wait-Until {
        $item = Read-StateItem (Join-Path $local 'SmartZip\watch-state.txt') (Join-Path $watchDir 'existing.KQ')
        return ($item -and $item.Status -eq 'done' -and (Test-Path -LiteralPath $outFile))
    } 30
    Start-Sleep -Milliseconds 400
    $rec = Get-WatchRecord 'existing.KQ'
    $fileOk = (Test-Path -LiteralPath $outFile) -and ((Read-Text $outFile).Trim() -eq 'preexisting-271')
    $recordOk = $rec -and $rec.Result -eq '已解压' -and $rec.Output -ieq $outFile
    Report 'pre_existing_kq_zip_processed_on_startup' ($done -and $fileOk -and [bool]$recordOk) (
        "done=$done file=$fileOk recordOk=$([bool]$recordOk) out=$(if ($rec) { $rec.Output } else { '' })")
} catch { Report 'pre_existing_kq_zip_processed_on_startup' $false $_.Exception.Message }
finally { Stop-ProcessSafe $wp; $wp = $null }

# ---------- 271-3: embedded-offset renamed archive is recognized and extracted ----------
try {
    $d = Join-Path $OutDir 'embedded-kq'
    $watchDir = Join-Path $d 'downloads'
    $stage = Join-Path $d 'stage'
    New-Item -ItemType Directory -Path $watchDir, $stage -Force | Out-Null
    Set-Content -LiteralPath (Join-Path $stage 'inside.txt') -Value 'embedded-271' -Encoding ASCII
    New-Zip (Join-Path $stage 'embedded.zip') $stage @('inside.txt')
    $prefix = [Text.Encoding]::ASCII.GetBytes('ITEM271-EMBEDDED-PREFIX-DATA-' * 16)
    $zipBytes = [IO.File]::ReadAllBytes((Join-Path $stage 'embedded.zip'))
    $combined = New-Object byte[] ($prefix.Length + $zipBytes.Length)
    [Array]::Copy($prefix, 0, $combined, 0, $prefix.Length)
    [Array]::Copy($zipBytes, 0, $combined, $prefix.Length, $zipBytes.Length)
    [IO.File]::WriteAllBytes((Join-Path $stage 'embedded.KQ'), $combined)
    Write-WatchIni $watchDir
    $wp = Start-Watcher
    Start-Sleep -Milliseconds 500
    Copy-Item -LiteralPath (Join-Path $stage 'embedded.KQ') (Join-Path $watchDir 'embedded.KQ') -Force
    $outFile = Join-Path $watchDir 'inside.txt'
    $done = Wait-Until {
        $item = Read-StateItem (Join-Path $local 'SmartZip\watch-state.txt') (Join-Path $watchDir 'embedded.KQ')
        return ($item -and $item.Status -eq 'done' -and (Test-Path -LiteralPath $outFile))
    } 25
    Start-Sleep -Milliseconds 400
    $rec = Get-WatchRecord 'embedded.KQ'
    $fileOk = (Test-Path -LiteralPath $outFile) -and ((Read-Text $outFile).Trim() -eq 'embedded-271')
    $recordOk = $rec -and $rec.Result -eq '已解压' -and $rec.Output -ieq $outFile
    Report 'embedded_offset_kq_zip_extracted' ($done -and $fileOk -and [bool]$recordOk) (
        "done=$done file=$fileOk recordOk=$([bool]$recordOk) out=$(if ($rec) { $rec.Output } else { '' })")
} catch { Report 'embedded_offset_kq_zip_extracted' $false $_.Exception.Message }
finally { Stop-ProcessSafe $wp; $wp = $null }

# ---------- 271-4: non-archive file with renamed extension must not trigger ----------
try {
    $d = Join-Path $OutDir 'non-archive'
    $watchDir = Join-Path $d 'downloads'
    $stage = Join-Path $d 'stage'
    New-Item -ItemType Directory -Path $watchDir, $stage -Force | Out-Null
    Set-Content -LiteralPath (Join-Path $stage 'notes.KQ') -Value ('plain text payload 271 ' * 200) -Encoding ASCII
    Write-WatchIni $watchDir
    $wp = Start-Watcher
    Start-Sleep -Milliseconds 800
    Copy-Item -LiteralPath (Join-Path $stage 'notes.KQ') (Join-Path $watchDir 'notes.KQ') -Force
    Start-Sleep -Seconds 10
    $alive = -not $wp.HasExited
    $records = @(Read-Records (Join-Path $local 'SmartZip\watch-records.txt'))
    $recCount = @($records | Where-Object { $_.Name -eq 'notes.KQ' }).Count
    $log = Read-Text (Join-Path $local 'SmartZip\watch.log')
    $state = Read-StateItem (Join-Path $local 'SmartZip\watch-state.txt') (Join-Path $watchDir 'notes.KQ')
    $logMention = $log -match 'notes\.KQ'
    Report 'non_archive_renamed_not_triggered' ($alive -and ($recCount -eq 0) -and (-not $state) -and (-not $logMention)) (
        "alive=$alive records=$recCount state=$([bool]$state) logMention=$logMention")
} catch { Report 'non_archive_renamed_not_triggered' $false $_.Exception.Message }
finally { Stop-ProcessSafe $wp; $wp = $null }

# ---------- 271-4b: ZIP-based document (docx) must not be auto-extracted as an archive ----------
try {
    $d = Join-Path $OutDir 'docx-container'
    $watchDir = Join-Path $d 'downloads'
    $stage = Join-Path $d 'stage'
    $doc = Join-Path $stage 'docx_src'
    New-Item -ItemType Directory -Path $watchDir, $stage, "$doc\word" -Force | Out-Null
    Set-Content -LiteralPath (Join-Path $doc 'word\document.xml') -Value '<w:document>docx-271</w:document>' -Encoding UTF8
    Set-Content -LiteralPath (Join-Path $doc '[Content_Types].xml') -Value '<Types/>' -Encoding UTF8
    New-Zip (Join-Path $stage 'manual.docx') $doc @('word', '[Content_Types].xml')
    Write-WatchIni $watchDir
    $wp = Start-Watcher
    Start-Sleep -Milliseconds 800
    Copy-Item -LiteralPath (Join-Path $stage 'manual.docx') (Join-Path $watchDir 'manual.docx') -Force
    Start-Sleep -Seconds 10
    $alive = -not $wp.HasExited
    $records = @(Read-Records (Join-Path $local 'SmartZip\watch-records.txt'))
    $recCount = @($records | Where-Object { $_.Name -eq 'manual.docx' }).Count
    $state = Read-StateItem (Join-Path $local 'SmartZip\watch-state.txt') (Join-Path $watchDir 'manual.docx')
    $folderCreated = Test-Path -LiteralPath (Join-Path $watchDir 'manual')
    $wordsCreated = Test-Path -LiteralPath (Join-Path $watchDir 'word\document.xml')
    Report 'zip_based_document_not_triggered' ($alive -and ($recCount -eq 0) -and (-not $state) -and (-not $folderCreated) -and (-not $wordsCreated)) (
        "alive=$alive records=$recCount state=$([bool]$state) folder=$folderCreated wordXml=$wordsCreated")
} catch { Report 'zip_based_document_not_triggered' $false $_.Exception.Message }
finally { Stop-ProcessSafe $wp; $wp = $null }

# ---------- 271-5: rename event to a non-archive extension triggers the content-aware scan ----------
try {
    $d = Join-Path $OutDir 'rename-event'
    $watchDir = Join-Path $d 'downloads'
    $stage = Join-Path $d 'stage'
    New-Item -ItemType Directory -Path $watchDir, $stage -Force | Out-Null
    Set-Content -LiteralPath (Join-Path $stage 'event271.txt') -Value 'rename-event-271' -Encoding ASCII
    New-Zip (Join-Path $stage 'event.zip') $stage @('event271.txt')
    Write-WatchIni $watchDir
    $wp = Start-Watcher
    # Download in progress name is ignored by TempFile; renaming it to .KQ must trigger the scan.
    Copy-Item -LiteralPath (Join-Path $stage 'event.zip') (Join-Path $watchDir 'renamed.crdownload') -Force
    Start-Sleep -Seconds 2
    Rename-Item -LiteralPath (Join-Path $watchDir 'renamed.crdownload') -NewName 'renamed.KQ' -Force
    $outFile = Join-Path $watchDir 'event271.txt'
    $done = Wait-Until {
        $item = Read-StateItem (Join-Path $local 'SmartZip\watch-state.txt') (Join-Path $watchDir 'renamed.KQ')
        return ($item -and $item.Status -eq 'done' -and (Test-Path -LiteralPath $outFile))
    } 25
    Start-Sleep -Milliseconds 400
    $rec = Get-WatchRecord 'renamed.KQ'
    $fileOk = (Test-Path -LiteralPath $outFile) -and ((Read-Text $outFile).Trim() -eq 'rename-event-271')
    $recordOk = $rec -and $rec.Result -eq '已解压' -and $rec.Output -ieq $outFile
    Report 'rename_event_triggers_content_scan' ($done -and $fileOk -and [bool]$recordOk) (
        "done=$done file=$fileOk recordOk=$([bool]$recordOk) out=$(if ($rec) { $rec.Output } else { '' })")
} catch { Report 'rename_event_triggers_content_scan' $false $_.Exception.Message }
finally { Stop-ProcessSafe $wp; $wp = $null }

# ---------- 271-6: nested renamed archive + silent flow preserved ----------
try {
    $d = Join-Path $OutDir 'nested-silent'
    $watchDir = Join-Path $d 'downloads'
    $stage = Join-Path $d 'stage'
    New-Item -ItemType Directory -Path $watchDir, $stage -Force | Out-Null
    Set-Content -LiteralPath (Join-Path $stage 'deep.txt') -Value 'nested-silent-271' -Encoding ASCII
    New-Zip (Join-Path $stage 'inner.zip') $stage @('deep.txt')
    Copy-Item -LiteralPath (Join-Path $stage 'inner.zip') (Join-Path $stage 'inner.KQ') -Force
    New-Zip (Join-Path $stage 'outer.zip') $stage @('inner.KQ')
    Write-WatchIni $watchDir
    $wp = Start-Watcher
    Start-Sleep -Milliseconds 500
    Copy-Item -LiteralPath (Join-Path $stage 'outer.zip') (Join-Path $watchDir 'outer.zip') -Force
    $outFile = Join-Path $watchDir 'deep.txt'
    $done = Wait-Until {
        $item = Read-StateItem (Join-Path $local 'SmartZip\watch-state.txt') (Join-Path $watchDir 'outer.zip')
        return ($item -and $item.Status -eq 'done' -and (Test-Path -LiteralPath $outFile))
    } 30
    Start-Sleep -Milliseconds 400
    $rec = Get-WatchRecord 'outer.zip'
    $fileOk = (Test-Path -LiteralPath $outFile) -and ((Read-Text $outFile).Trim() -eq 'nested-silent-271')
    $interGone = -not (Test-Path -LiteralPath (Join-Path $watchDir 'inner.KQ'))
    $recordOk = $rec -and $rec.Result -eq '已解压' -and $rec.Mode -eq '静默后台' -and $rec.Output -ieq $outFile
    Report 'nested_renamed_silent_flow_preserved' ($done -and $fileOk -and $interGone -and [bool]$recordOk) (
        "done=$done file=$fileOk intermediatesGone=$interGone recordOk=$([bool]$recordOk) " +
        "mode=$(if ($rec) { $rec.Mode } else { '' }) out=$(if ($rec) { $rec.Output } else { '' })")
} catch { Report 'nested_renamed_silent_flow_preserved' $false $_.Exception.Message }
finally { Stop-ProcessSafe $wp; $wp = $null }

if ($failed -gt 0) { exit 1 }
