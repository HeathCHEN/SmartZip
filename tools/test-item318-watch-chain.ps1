# Targeted headless checks for item 318: download-watch nested extraction visibility.
# Covers: current-layer .解压中 marking (outer -> inner -> innermost, only one active mark at a time),
# restore/recycle on success/failure/incomplete-split, no residue, no => chain filenames,
# watchShowChain=0 migration/default hides progress/chain, switch on writes progress + record chain,
# nested delSource deletes the restored outer archive, interrupted leftover nested .解压中 recovery,
# CLI/ordinary extraction never marks .解压中, and no duplicate watch triggering.
# Uses synthetic fixtures only; never touches real user directories, archives or vaults.
param(
    [Parameter(Mandatory)][string]$Package,
    [string]$OutDir = ''
)
$ErrorActionPreference = 'Stop'
# 统一隔离 LOCALAPPDATA/TEMP，测试不得写入真实用户预览缓存目录。
. (Join-Path $PSScriptRoot 'isolate-test-env.ps1')
$null = Initialize-TestIsolation -Name 'test-item318-watch-chain'
# 测试夹具删除走永久删除，避免污染真实回收站（产品正常运行时无此变量）。
$env:SMARTZIP_TEST_PERMANENT_DELETE = '1'
try { [Console]::OutputEncoding = [Text.Encoding]::UTF8 } catch { }
$packagePath = (Resolve-Path -LiteralPath $Package).Path
if (!$OutDir) { $OutDir = Join-Path ([IO.Path]::GetTempPath()) ('sz-item318-' + [guid]::NewGuid().ToString('N')) }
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
        $out = & $sz7 a -tzip -mx=1 $archive @items 2>&1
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
            Start-Sleep -Milliseconds 20
        }
    }
    return ''
}
function Decode-Cache([string]$value) {
    return $value.Replace('%0A', "`n").Replace('%0D', "`r").Replace('%09', "`t").Replace('%25', '%')
}
function Read-RecordsRaw([string]$path) {
    $rows = @()
    if (!(Test-Path -LiteralPath $path)) { return $rows }
    $text = Read-Text $path
    if ($text.Length -gt 0 -and $text[0] -eq [char]0xFEFF) { $text = $text.Substring(1) }
    foreach ($line in ($text -split '\r?\n')) {
        if (!$line) { continue }
        $fields = $line -split "`t"
        if ($fields.Count -lt 8 -or $fields[0] -ne 'record') { continue }
        $decoded = @()
        for ($i = 1; $i -le 9; $i++) {
            $v = if ($i -lt $fields.Count) { $fields[$i] } else { '' }
            $decoded += (Decode-Cache $v)
        }
        $rows += [pscustomobject]@{
            Time = $decoded[0]; Path = $decoded[1]; Name = $decoded[2]; SourceDir = $decoded[3]
            Result = $decoded[4]; Reason = $decoded[5]; Output = $decoded[6]; Mode = $decoded[7]
            Chain = $decoded[8]; FieldCount = $fields.Count
        }
    }
    return $rows
}
function Read-State([string]$statePath) {
    $items = @(); $outputs = @()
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
function Read-Progress([string]$path) {
    $info = @{ active = $false; phase = ''; source = ''; current = ''; layer = 0; chain = @() }
    if (!(Test-Path -LiteralPath $path)) { return [pscustomobject]$info }
    $text = Read-Text $path
    foreach ($line in ($text -split '\r?\n')) {
        $pos = $line.IndexOf('=')
        if ($pos -lt 1) { continue }
        $k = $line.Substring(0, $pos); $v = $line.Substring($pos + 1)
        switch ($k) {
            'active' { $info.active = ($v -eq '1') }
            'phase' { $info.phase = $v }
            'source' { $info.source = (Decode-Cache ($v.Replace('%7C', '|'))) }
            'current' { $info.current = (Decode-Cache ($v.Replace('%7C', '|'))) }
            'layer' { $info.layer = [int]$v }
            'chain' {
                $items = @()
                foreach ($part in $v.Split('|')) {
                    if ($part) { $items += (Decode-Cache ($part.Replace('%7C', '|'))) }
                }
                $info.chain = $items
            }
        }
    }
    return [pscustomobject]$info
}
function Write-WatchIni([string]$watchDir, [hashtable]$opts = @{}) {
    $showChain = ''
    if ($opts.ContainsKey('showChain')) { $showChain = [string]$opts.showChain }
    $delSource = 0
    if ($opts.ContainsKey('delSource')) { $delSource = [int]$opts.delSource }
    $lines = @(
        '[set]',
        "zipDir=$ws\7-zip",
        'icon=',
        'autoUpdate=0',
        'resultNotify=0',
        'openFolderAfter=0',
        'mojibakeFix=0',
        'winrarFallback=0',
        'bsdtarFallback=0',
        'extractToSameNameFolder=0',
        'extractPrecheck=0',
        "delSource=$delSource",
        'delWhenHasPass=0',
        'copyTo=0',
        'addDir2Pass=0',
        'dynamicPassSort=1',
        'autoAddPass=0',
        'logLevel=5',
        'cmdLog=0',
        'passProbe=1',
        'passProbeThreads=0',
        'embeddedAuto=1',
        'nesting=1',
        'nestingMuilt=0',
        'watchEnabled=1',
        'watchAuto=1',
        'watchSilent=1',
        'watchRecursive=0',
        'watchInterval=3600',
        'watchStable=3',
        'watchNotifyStartup=0',
        'watchNotifyExtractStart=0',
        'watchNotifyExtractDone=0'
    )
    if ($showChain -ne '') { $lines += "watchShowChain=$showChain" }
    $ini = ($lines -join "`r`n") + "`r`n[watchDirs]`r`n1=$watchDir`r`n"
    [IO.File]::WriteAllText((Join-Path $ws 'SmartZip.ini'), $ini, $enc)
    Remove-Item -LiteralPath (Join-Path $ws 'SmartZip.log') -Force -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath (Join-Path $ws 'SmartZip-*.log') -Force -ErrorAction SilentlyContinue
}
function Clear-WatchData {
    foreach ($f in 'watch.pid','watch.log','watch-state.txt','watch-mode.txt','watch-records.txt','watch-progress.txt') {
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
        Start-Sleep -Milliseconds 100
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
    $records = @(Read-RecordsRaw (Join-Path $local 'SmartZip\watch-records.txt'))
    return @($records | Where-Object { $_.Name -eq $name })
}
function Find-InProgressFiles([string]$root) {
    if (!(Test-Path -LiteralPath $root)) { return @() }
    return @(Get-ChildItem -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue | Where-Object { $_.Name.EndsWith($suffix) })
}
function Find-ChainFiles([string]$root) {
    if (!(Test-Path -LiteralPath $root)) { return @() }
    return @(Get-ChildItem -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue | Where-Object { $_.Name -like '*=>*' })
}
function Same-Path([string]$a, [string]$b) {
    if (!$a -or !$b) { return $false }
    return $a.TrimEnd('\') -ieq $b.TrimEnd('\')
}
function Remove-CaseDir([string]$path) {
    try { if (Test-Path -LiteralPath $path) { Remove-Item -LiteralPath $path -Recurse -Force -ErrorAction SilentlyContinue } } catch { }
}

$failed = 0
$wp = $null
$statePath = Join-Path $local 'SmartZip\watch-state.txt'
$progressPath = Join-Path $local 'SmartZip\watch-progress.txt'
$recordsPath = Join-Path $local 'SmartZip\watch-records.txt'
$watchLogPath = Join-Path $local 'SmartZip\watch.log'
function Report([string]$name, [bool]$ok, [string]$detail) {
    Write-Output ("CASE|$name|" + $(if ($ok) { 'PASS' } else { 'FAIL' }) + "|$detail")
    if (!$ok) { $script:failed++ }
}

# ---------- shared slow 3-layer fixture: a.zip -> b.zip -> c.zip -> bigout ----------
$bigRoot = Join-Path $OutDir 'bigfixture'
$bigStage = Join-Path $bigRoot 'stage'
$bigOut = Join-Path $bigStage 'bigout'
New-Item -ItemType Directory -Path $bigOut -Force | Out-Null
$fs = [IO.File]::Open((Join-Path $bigOut 'zeros.bin'), 'Create', 'Write')
try { $fs.SetLength(128MB) } finally { $fs.Close() }
$rng = [Security.Cryptography.RandomNumberGenerator]::Create()
$buf = New-Object byte[] (4MB)
$fs = [IO.File]::Open((Join-Path $bigOut 'random.bin'), 'Create', 'Write')
try { for ($i = 0; $i -lt 8; $i++) { $rng.GetBytes($buf); $fs.Write($buf, 0, $buf.Length) } } finally { $fs.Close() }
$rng.Dispose()
Set-Content -LiteralPath (Join-Path $bigOut 'final.txt') -Value 'final-318-big' -Encoding ASCII
for ($i = 0; $i -lt 2500; $i++) {
    [IO.File]::WriteAllText((Join-Path $bigOut ('f{0:d5}.txt' -f $i)), 'x')
}
New-Zip (Join-Path $bigStage 'c.zip') $bigStage @('bigout')
New-Zip (Join-Path $bigStage 'b.zip') $bigStage @('c.zip')
New-Zip (Join-Path $bigStage 'a.zip') $bigStage @('b.zip')

# ---------- 318-1: 3-layer nested extraction, only current layer marked, progress/chain/no residue ----------
try {
    $d = Join-Path $OutDir 'nested-on'
    $watchDir = Join-Path $d 'downloads'
    New-Item -ItemType Directory -Path $watchDir -Force | Out-Null
    Write-WatchIni $watchDir @{ showChain = 1 }
    $wp = Start-Watcher
    Copy-Item -LiteralPath (Join-Path $bigStage 'a.zip') (Join-Path $watchDir 'a.zip') -Force
    $seen = New-Object 'System.Collections.Generic.HashSet[string]'
    $progressSeen = New-Object 'System.Collections.Generic.HashSet[string]'
    $overlap = $false
    $maxMarks = 0
    $sawLayer3 = $false
    $sawLayer2 = $false
    $sawArrowChain = $false
    $done = $false
    $deadline = [DateTime]::UtcNow.AddSeconds(90)
    while ([DateTime]::UtcNow -lt $deadline) {
        $marks = @(Find-InProgressFiles $watchDir)
        if ($marks.Count -gt 0) {
            if ($marks.Count -gt $maxMarks) { $maxMarks = $marks.Count }
            if ($marks.Count -gt 1) { $overlap = $true }
            foreach ($m in $marks) { [void]$seen.Add($m.Name) }
        }
        $p = Read-Progress $progressPath
        if ($p.active) {
            $sig = ("phase={0};current={1};layer={2};source={3};chain={4}" -f $p.phase, $p.current, $p.layer, $p.source, ($p.chain -join ' → '))
            [void]$progressSeen.Add($sig)
            if ($p.phase -eq 'extracting' -and $p.current -eq 'c.zip' -and $p.layer -eq 3 -and $p.source -eq 'a.zip' -and ($p.chain -join ' → ') -eq 'a.zip → b.zip → c.zip') {
                $sawLayer3 = $true
                if ($p.chain -join ' → ' -match '→') { $sawArrowChain = $true }
            }
            if ($p.phase -eq 'extracting' -and $p.current -eq 'b.zip' -and $p.layer -eq 2 -and $p.source -eq 'a.zip') {
                $sawLayer2 = $true
            }
        }
        $st = Read-StateItem $statePath (Join-Path $watchDir 'a.zip')
        if ($st -and $st.Status -eq 'done' -and (Test-Path -LiteralPath (Join-Path $watchDir 'bigout\final.txt'))) {
            $recsNow = @(Get-WatchRecords 'a.zip')
            if ($recsNow.Count -ge 1) { $done = $true; break }
        }
        Start-Sleep -Milliseconds 8
    }
    Start-Sleep -Seconds 2
    $item = Read-StateItem $statePath (Join-Path $watchDir 'a.zip')
    $records = @(Get-WatchRecords 'a.zip')
    $state = Read-State $statePath
    $log = Read-Text $watchLogPath
    $finalFile = Join-Path $watchDir 'bigout\final.txt'
    $finalOk = (Test-Path -LiteralPath $finalFile) -and ((Read-Text $finalFile).Trim() -eq 'final-318-big')
    $marksOk = $seen.Contains('a.zip.解压中') -and $seen.Contains('b.zip.解压中') -and $seen.Contains('c.zip.解压中')
    $restoredOk = (Test-Path -LiteralPath (Join-Path $watchDir 'a.zip'))
    $intermediatesGone = -not (Test-Path -LiteralPath (Join-Path $watchDir 'b.zip')) -and -not (Test-Path -LiteralPath (Join-Path $watchDir 'c.zip'))
    $noResidual = (@(Find-InProgressFiles $watchDir).Count -eq 0)
    $noChainNames = (@(Find-ChainFiles $watchDir).Count -eq 0)
    $suffixState = @($state.Items | Where-Object { $_.Key.EndsWith($suffix) }).Count
    $startCount = ([regex]::Matches($log, [regex]::Escape('开始自动解压: ' + (Join-Path $watchDir 'a.zip')))).Count
    $logProgressOk = $log.Contains('正在解压 b.zip（第 2 层，来自 a.zip；链路 a.zip → b.zip）') -and
        $log.Contains('正在解压 c.zip（第 3 层，来自 a.zip；链路 a.zip → b.zip → c.zip）')
    $recordOk = ($records.Count -eq 1) -and $records[0].Result -eq '已解压' -and $records[0].Chain -eq 'a.zip → b.zip → c.zip → bigout' -and
        ($records[0].FieldCount -ge 10)
    $stateOk = $item -and $item.Status -eq 'done' -and (Same-Path $item.Output (Join-Path $watchDir 'bigout')) -and $suffixState -eq 0
    $progressCleared = -not (Test-Path -LiteralPath $progressPath) -or ((Read-Text $progressPath).Trim() -eq '')
    $ok = $done -and $finalOk -and $marksOk -and (-not $overlap) -and $sawLayer2 -and $sawLayer3 -and $restoredOk -and
        $intermediatesGone -and $noResidual -and $noChainNames -and $logProgressOk -and $recordOk -and $stateOk -and
        ($startCount -eq 1) -and $progressCleared
    Report 'nested3_active_layer_mark_progress_chain_no_residue' $ok (
        "done=$done final=$finalOk marks=[$($seen -join ',')] maxMarks=$maxMarks overlap=$overlap layer2=$sawLayer2 layer3=$sawLayer3 " +
        "restored=$restoredOk intermediatesGone=$intermediatesGone noResidual=$noResidual noChainNames=$noChainNames " +
        "logProgress=$logProgressOk recordOk=$recordOk chain=$(if ($records.Count) { $records[0].Chain } else { '' }) " +
        "stateOk=$stateOk startCount=$startCount progressCleared=$progressCleared")
} catch { Report 'nested3_active_layer_mark_progress_chain_no_residue' $false $_.Exception.Message }
finally { Stop-ProcessSafe $wp; $wp = $null; Remove-CaseDir (Join-Path $OutDir 'nested-on') }

# ---------- 318-2: inner nested failure restores names, records failure, no residue ----------
try {
    $d = Join-Path $OutDir 'nested-fail'
    $watchDir = Join-Path $d 'downloads'
    $stage = Join-Path $d 'stage'
    New-Item -ItemType Directory -Path $watchDir, $stage -Force | Out-Null
    Set-Content -LiteralPath (Join-Path $stage 'secret.txt') -Value 'secret-318' -Encoding ASCII
    New-EncryptedZip (Join-Path $stage 'b.zip') $stage 'NoSuchPass318!' @('secret.txt')
    New-Zip (Join-Path $stage 'a.zip') $stage @('b.zip')
    Write-WatchIni $watchDir @{ showChain = 1 }
    $wp = Start-Watcher
    Copy-Item -LiteralPath (Join-Path $stage 'a.zip') (Join-Path $watchDir 'a.zip') -Force
    $done = Wait-Until {
        $item = Read-StateItem $statePath (Join-Path $watchDir 'a.zip')
        $recs = @(Get-WatchRecords 'a.zip')
        return ($item -and $item.Status -eq 'failed') -and ($recs.Count -ge 1) -and (Test-Path -LiteralPath (Join-Path $watchDir 'b.zip'))
    } 40
    Start-Sleep -Seconds 2
    $item = Read-StateItem $statePath (Join-Path $watchDir 'a.zip')
    $records = @(Get-WatchRecords 'a.zip')
    $log = Read-Text $watchLogPath
    $restoredOuter = (Test-Path -LiteralPath (Join-Path $watchDir 'a.zip')) -and -not (Test-Path -LiteralPath ((Join-Path $watchDir 'a.zip') + $suffix))
    $restoredInner = (Test-Path -LiteralPath (Join-Path $watchDir 'b.zip')) -and -not (Test-Path -LiteralPath ((Join-Path $watchDir 'b.zip') + $suffix))
    $noResidual = (@(Find-InProgressFiles $watchDir).Count -eq 0)
    $logRename = $log.Contains('嵌套层改名 .解压中: ' + (Join-Path $watchDir 'b.zip') + ' -> ' + ((Join-Path $watchDir 'b.zip') + $suffix))
    $logRestore = $log.Contains('恢复 .解压中 文件名: ' + ((Join-Path $watchDir 'b.zip') + $suffix) + ' -> ' + (Join-Path $watchDir 'b.zip'))
    $logOk = $logRename -and $logRestore
    $recordOk = ($records.Count -eq 1) -and $records[0].Result -eq '失败' -and $records[0].Chain -eq 'a.zip → b.zip'
    $ok = $done -and $restoredOuter -and $restoredInner -and $noResidual -and $logOk -and $recordOk -and $item -and ($item.Status -eq 'failed')
    Report 'nested_failure_restores_inner_name_no_residue' $ok (
        "done=$done restoredOuter=$restoredOuter restoredInner=$restoredInner noResidual=$noResidual logRename=$logRename logRestore=$logRestore recordOk=$recordOk " +
        "records=$($records.Count) reason=$(if ($records.Count) { $records[0].Reason } else { '' }) chain=$(if ($records.Count) { $records[0].Chain } else { '' })")
} catch { Report 'nested_failure_restores_inner_name_no_residue' $false $_.Exception.Message }
finally { Stop-ProcessSafe $wp; $wp = $null; Remove-CaseDir (Join-Path $OutDir 'nested-fail') }

# ---------- 318-3: nested incomplete split volume keeps names, no .解压中 residue ----------
try {
    $d = Join-Path $OutDir 'nested-split'
    $watchDir = Join-Path $d 'downloads'
    $stage = Join-Path $d 'stage'
    New-Item -ItemType Directory -Path $watchDir, $stage -Force | Out-Null
    $rng = [Security.Cryptography.RandomNumberGenerator]::Create()
    $buf = New-Object byte[] (64KB)
    $rng.GetBytes($buf); $rng.Dispose()
    [IO.File]::WriteAllBytes((Join-Path $stage 'payload.bin'), $buf)
    Push-Location $stage
    try {
        $out = & $sz7 a -t7z -mx=0 -v16k 'split.7z' 'payload.bin' 2>&1
        if ($LASTEXITCODE -ne 0) { throw ("7z split failed: " + ($out -join "`n")) }
    } finally { Pop-Location }
    Remove-Item -LiteralPath (Join-Path $stage 'payload.bin') -Force
    $secondVolume = @(Get-ChildItem -LiteralPath $stage -Filter 'split.7z.0*' | Sort-Object Name | Select-Object -Skip 1)
    foreach ($extra in $secondVolume) { Remove-Item -LiteralPath $extra.FullName -Force }
    New-Zip (Join-Path $stage 'a.zip') $stage @('split.7z.001')
    Write-WatchIni $watchDir @{ showChain = 1 }
    $wp = Start-Watcher
    Copy-Item -LiteralPath (Join-Path $stage 'a.zip') (Join-Path $watchDir 'a.zip') -Force
    $done = Wait-Until {
        $item = Read-StateItem $statePath (Join-Path $watchDir 'a.zip')
        $recs = @(Get-WatchRecords 'a.zip')
        return ($item -and $item.Status -eq 'failed') -and ($recs.Count -ge 1)
    } 40
    Start-Sleep -Seconds 2
    $item = Read-StateItem $statePath (Join-Path $watchDir 'a.zip')
    $records = @(Get-WatchRecords 'a.zip')
    $outerRestored = (Test-Path -LiteralPath (Join-Path $watchDir 'a.zip'))
    $volumeKept = (Test-Path -LiteralPath (Join-Path $watchDir 'split.7z.001')) -and -not (Test-Path -LiteralPath ((Join-Path $watchDir 'split.7z.001') + $suffix))
    $noResidual = (@(Find-InProgressFiles $watchDir).Count -eq 0)
    $recordOk = ($records.Count -eq 1) -and $records[0].Result -eq '跳过' -and $records[0].Reason -match '分卷不齐全'
    $ok = $done -and $outerRestored -and $volumeKept -and $noResidual -and $recordOk -and $item -and ($item.Status -eq 'failed')
    Report 'nested_incomplete_split_restores_names_no_residue' $ok (
        "done=$done outerRestored=$outerRestored volumeKept=$volumeKept noResidual=$noResidual recordOk=$recordOk " +
        "result=$(if ($records.Count) { $records[0].Result } else { '' }) reason=$(if ($records.Count) { $records[0].Reason } else { '' })")
} catch { Report 'nested_incomplete_split_restores_names_no_residue' $false $_.Exception.Message }
finally { Stop-ProcessSafe $wp; $wp = $null; Remove-CaseDir (Join-Path $OutDir 'nested-split') }

# ---------- 318-4: CLI/ordinary extraction never creates .解压中 or watch chain ----------
try {
    $d = Join-Path $OutDir 'cli-nested'
    New-Item -ItemType Directory -Path $d -Force | Out-Null
    $inProgressSeen = $false
    $progressSeen = $false
    Write-WatchIni $d @{ showChain = 1 }
    Copy-Item -LiteralPath (Join-Path $bigStage 'a.zip') (Join-Path $d 'a.zip') -Force
    $proc = Start-Process -FilePath $exe -ArgumentList ("x --notify=off --open-folder=off --result=`"" + (Join-Path $d 'result.json') + "`" `"" + (Join-Path $d 'a.zip') + "`"") -WorkingDirectory $d -PassThru -WindowStyle Hidden -RedirectStandardOutput (Join-Path $d 'stdout.txt') -RedirectStandardError (Join-Path $d 'stderr.txt')
    try { $null = $proc.Handle } catch { }
    $deadline = [DateTime]::UtcNow.AddSeconds(90)
    while (!$proc.HasExited -and [DateTime]::UtcNow -lt $deadline) {
        if (@(Find-InProgressFiles $d).Count -gt 0) { $inProgressSeen = $true }
        if (Test-Path -LiteralPath $progressPath) { $progressSeen = $true }
        Start-Sleep -Milliseconds 8
    }
    if (!$proc.HasExited) { try { $proc.Kill(); $proc.WaitForExit(3000) | Out-Null } catch {} }
    else { try { $proc.WaitForExit(3000) | Out-Null } catch { } }
    Start-Sleep -Milliseconds 500
    $finalOk = (Test-Path -LiteralPath (Join-Path $d 'bigout\final.txt'))
    $noResidual = (@(Find-InProgressFiles $d).Count -eq 0)
    $intermediatesGone = -not (Test-Path -LiteralPath (Join-Path $d 'b.zip')) -and -not (Test-Path -LiteralPath (Join-Path $d 'c.zip'))
    $noChainNames = (@(Find-ChainFiles $d).Count -eq 0)
    $taskLog = Read-Text (Join-Path $ws 'SmartZip.log')
    $noWatchLog = -not $taskLog.Contains('下载监视嵌套进度')
    $resultText = Read-Text (Join-Path $d 'result.json')
    $resultOk = $resultText -match '"status"\s*:\s*"ok"'
    $cliExit = $null
    try { $cliExit = $proc.ExitCode } catch { }
    $exitOk = ($cliExit -eq 0) -or ((($null -eq $cliExit) -or ("$cliExit" -eq '')) -and $resultOk)
    $ok = $proc.HasExited -and $exitOk -and $finalOk -and (-not $inProgressSeen) -and (-not $progressSeen) -and
        $noResidual -and $intermediatesGone -and $noChainNames -and $noWatchLog
    Report 'cli_nested_extraction_never_marks_inprogress' $ok (
        "exited=$($proc.HasExited) exit=$cliExit exitOk=$exitOk resultOk=$resultOk final=$finalOk inProgressSeen=$inProgressSeen progressSeen=$progressSeen " +
        "noResidual=$noResidual intermediatesGone=$intermediatesGone noChainNames=$noChainNames noWatchLog=$noWatchLog")
} catch { Report 'cli_nested_extraction_never_marks_inprogress' $false $_.Exception.Message }
finally { Stop-ProcessSafe $wp; $wp = $null; Remove-CaseDir (Join-Path $OutDir 'cli-nested') }

# ---------- 318-5: leftover nested .解压中 recovered on scan and processed ----------
try {
    $d = Join-Path $OutDir 'leftover-nested'
    $watchDir = Join-Path $d 'downloads'
    $stage = Join-Path $d 'stage'
    New-Item -ItemType Directory -Path $watchDir, $stage -Force | Out-Null
    Set-Content -LiteralPath (Join-Path $stage 'leaf.txt') -Value 'leaf-318' -Encoding ASCII
    New-Zip (Join-Path $stage 'c.zip') $stage @('leaf.txt')
    $orig = Join-Path $watchDir 'c.zip'
    $marked = $orig + $suffix
    Copy-Item -LiteralPath (Join-Path $stage 'c.zip') $marked -Force
    Write-WatchIni $watchDir @{ showChain = 1 }
    $wp = Start-Watcher
    $done = Wait-Until {
        $item = Read-StateItem $statePath $orig
        $recs = @(Get-WatchRecords 'c.zip')
        return ($item -and $item.Status -eq 'done') -and ($recs.Count -ge 1) -and
            (Test-Path -LiteralPath (Join-Path $watchDir 'leaf.txt'))
    } 40
    Start-Sleep -Seconds 2
    $item = Read-StateItem $statePath $orig
    $records = @(Get-WatchRecords 'c.zip')
    $log = Read-Text $watchLogPath
    $recoverLogged = $log.Contains('恢复遗留 .解压中 文件: ' + $marked + ' -> ' + $orig)
    $restored = (Test-Path -LiteralPath $orig) -and -not (Test-Path -LiteralPath $marked)
    $noResidual = (@(Find-InProgressFiles $watchDir).Count -eq 0)
    $stateOk = $item -and $item.Status -eq 'done' -and (Same-Path $item.Output (Join-Path $watchDir 'leaf.txt'))
    $recordOk = ($records.Count -eq 1) -and $records[0].Result -eq '已解压' -and ($records[0].Chain -eq 'c.zip → leaf.txt')
    $ok = $done -and $recoverLogged -and $restored -and $noResidual -and $stateOk -and $recordOk
    Report 'leftover_nested_inprogress_recovered_and_processed' $ok (
        "done=$done recoverLogged=$recoverLogged restored=$restored noResidual=$noResidual stateOk=$stateOk recordOk=$recordOk " +
        "chain=$(if ($records.Count) { $records[0].Chain } else { '' })")
} catch { Report 'leftover_nested_inprogress_recovered_and_processed' $false $_.Exception.Message }
finally { Stop-ProcessSafe $wp; $wp = $null; Remove-CaseDir (Join-Path $OutDir 'leftover-nested') }

# ---------- 318-6: watchShowChain=0 migrates from old ini and shows no extra chain/progress ----------
try {
    $d = Join-Path $OutDir 'nested-off'
    $watchDir = Join-Path $d 'downloads'
    New-Item -ItemType Directory -Path $watchDir -Force | Out-Null
    Write-WatchIni $watchDir @{}   # intentionally omits watchShowChain (old ini)
    $wp = Start-Watcher
    Copy-Item -LiteralPath (Join-Path $bigStage 'a.zip') (Join-Path $watchDir 'a.zip') -Force
    $seen = New-Object 'System.Collections.Generic.HashSet[string]'
    $progressSeen = $false
    $done = $false
    $deadline = [DateTime]::UtcNow.AddSeconds(90)
    while ([DateTime]::UtcNow -lt $deadline) {
        $marks = @(Find-InProgressFiles $watchDir)
        foreach ($m in $marks) { [void]$seen.Add($m.Name) }
        if (Test-Path -LiteralPath $progressPath) { $progressSeen = $true }
        $st = Read-StateItem $statePath (Join-Path $watchDir 'a.zip')
        if ($st -and $st.Status -eq 'done' -and (Test-Path -LiteralPath (Join-Path $watchDir 'bigout\final.txt'))) {
            $recsNow = @(Get-WatchRecords 'a.zip')
            if ($recsNow.Count -ge 1) { $done = $true; break }
        }
        Start-Sleep -Milliseconds 8
    }
    Start-Sleep -Seconds 2
    $iniText = Read-Text (Join-Path $ws 'SmartZip.ini')
    $migrated = $iniText -match '(?m)^watchShowChain=0\s*$'
    $item = Read-StateItem $statePath (Join-Path $watchDir 'a.zip')
    $records = @(Get-WatchRecords 'a.zip')
    $log = Read-Text $watchLogPath
    $noChainLog = -not $log.Contains('下载监视嵌套进度') -and -not $log.Contains('正在解压 ')
    $marksStillWork = $seen.Contains('a.zip.解压中') -and $seen.Contains('b.zip.解压中') -and $seen.Contains('c.zip.解压中')
    $recordNoChain = ($records.Count -eq 1) -and ($records[0].Chain -eq '') -and ($records[0].FieldCount -le 9)
    $noResidual = (@(Find-InProgressFiles $watchDir).Count -eq 0)
    $ok = $done -and $migrated -and (-not $progressSeen) -and $noChainLog -and $marksStillWork -and $recordNoChain -and
        $noResidual -and $item -and ($item.Status -eq 'done')
    Report 'show_chain_off_migrates_default_hides_progress_chain' $ok (
        "done=$done migrated=$migrated progressSeen=$progressSeen noChainLog=$noChainLog marksStillWork=$marksStillWork " +
        "recordNoChain=$recordNoChain fields=$(if ($records.Count) { $records[0].FieldCount } else { 0 }) noResidual=$noResidual")
} catch { Report 'show_chain_off_migrates_default_hides_progress_chain' $false $_.Exception.Message }
finally { Stop-ProcessSafe $wp; $wp = $null; Remove-CaseDir (Join-Path $OutDir 'nested-off') }

# ---------- 318-7: nested delSource=1 deletes the restored outer source, no .解压中 residue ----------
try {
    $d = Join-Path $OutDir 'nested-delsource'
    $watchDir = Join-Path $d 'downloads'
    $stage = Join-Path $d 'stage'
    New-Item -ItemType Directory -Path $watchDir, $stage -Force | Out-Null
    Set-Content -LiteralPath (Join-Path $stage 'leaf.txt') -Value 'leaf-del-318' -Encoding ASCII
    New-Zip (Join-Path $stage 'c.zip') $stage @('leaf.txt')
    New-Zip (Join-Path $stage 'b.zip') $stage @('c.zip')
    New-Zip (Join-Path $stage 'a.zip') $stage @('b.zip')
    Write-WatchIni $watchDir @{ showChain = 1; delSource = 1 }
    $wp = Start-Watcher
    Copy-Item -LiteralPath (Join-Path $stage 'a.zip') (Join-Path $watchDir 'a.zip') -Force
    $done = Wait-Until {
        $recs = @(Get-WatchRecords 'a.zip')
        return ($recs.Count -ge 1) -and (Test-Path -LiteralPath (Join-Path $watchDir 'leaf.txt'))
    } 40
    Start-Sleep -Seconds 2
    $records = @(Get-WatchRecords 'a.zip')
    $sourceGone = -not (Test-Path -LiteralPath (Join-Path $watchDir 'a.zip')) -and -not (Test-Path -LiteralPath ((Join-Path $watchDir 'a.zip') + $suffix))
    $intermediatesGone = -not (Test-Path -LiteralPath (Join-Path $watchDir 'b.zip')) -and -not (Test-Path -LiteralPath (Join-Path $watchDir 'c.zip'))
    $noResidual = (@(Find-InProgressFiles $watchDir).Count -eq 0)
    $recordOk = ($records.Count -eq 1) -and $records[0].Result -eq '已解压' -and ($records[0].Chain -eq 'a.zip → b.zip → c.zip → leaf.txt')
    $ok = $done -and $sourceGone -and $intermediatesGone -and $noResidual -and $recordOk
    Report 'nested_del_source_deletes_restored_outer_no_residue' $ok (
        "done=$done sourceGone=$sourceGone intermediatesGone=$intermediatesGone noResidual=$noResidual recordOk=$recordOk " +
        "chain=$(if ($records.Count) { $records[0].Chain } else { '' })")
} catch { Report 'nested_del_source_deletes_restored_outer_no_residue' $false $_.Exception.Message }
finally { Stop-ProcessSafe $wp; $wp = $null; Remove-CaseDir (Join-Path $OutDir 'nested-delsource') }

Remove-CaseDir $bigRoot
if ($failed -gt 0) { exit 1 }
