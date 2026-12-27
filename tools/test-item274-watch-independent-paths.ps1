# Targeted headless VM checks for item 274: watched sources/products are identified by full
# normalized path, so same-name files in different watched folders stay fully independent.
# Covers: same-name same-content archives in two folders both extracted with their own records,
# state entries and products; same-name different-content archives both extracted with their own
# content; moving/removing one folder's source+product cleans only that path's markers while the
# other folder's markers stay; delSource=1 deletes each source by its own full path (both gone,
# decoy outside untouched); deletion failure is logged and recorded as failed instead of done.
# Uses synthetic fixtures only; never reads real user vaults or archives.
param(
    [Parameter(Mandatory)][string]$Package,
    [string]$OutDir = ''
)
$ErrorActionPreference = 'Stop'
# 统一隔离 LOCALAPPDATA/TEMP，测试不得写入真实用户预览缓存目录。
. (Join-Path $PSScriptRoot 'isolate-test-env.ps1')
$null = Initialize-TestIsolation -Name 'test-item274-watch-independent-paths'
# 测试夹具删除走永久删除，避免污染真实回收站（产品正常运行时无此变量）。
$env:SMARTZIP_TEST_PERMANENT_DELETE = '1'
$packagePath = (Resolve-Path -LiteralPath $Package).Path
if (!$OutDir) { $OutDir = Join-Path ([IO.Path]::GetTempPath()) ('sz-item274-' + [guid]::NewGuid().ToString('N')) }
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

# ---------- 274-1: same-name same-content archives in two watch dirs are independent ----------
try {
    $d = Join-Path $OutDir 'same-content'
    $dirA = Join-Path $d 'dirA'
    $dirB = Join-Path $d 'dirB'
    $stage = Join-Path $d 'stage'
    New-Item -ItemType Directory -Path $dirA, $dirB, "$stage\payload" -Force | Out-Null
    Set-Content -LiteralPath (Join-Path $stage 'payload\data.txt') -Value 'same-content-274' -Encoding ASCII
    Set-Content -LiteralPath (Join-Path $stage 'payload\extra.txt') -Value 'same-content-extra-274' -Encoding ASCII
    New-Zip (Join-Path $stage 'same.zip') $stage @('payload')
    Write-WatchIni @($dirA, $dirB) 0
    $wp = Start-Watcher
    $srcA = Join-Path $dirA 'same.zip'
    $srcB = Join-Path $dirB 'same.zip'
    Copy-Item -LiteralPath (Join-Path $stage 'same.zip') $srcA -Force
    Copy-Item -LiteralPath (Join-Path $stage 'same.zip') $srcB -Force
    $outA = Join-Path $dirA 'payload'
    $outB = Join-Path $dirB 'payload'
    $bothDone = Wait-Until {
        $ia = Read-StateItem $statePath $srcA
        $ib = Read-StateItem $statePath $srcB
        return ($ia -and $ia.Status -eq 'done') -and ($ib -and $ib.Status -eq 'done') -and
            (Test-Path -LiteralPath (Join-Path $outA 'data.txt')) -and
            (Test-Path -LiteralPath (Join-Path $outB 'data.txt')) -and
            (Has-Output $statePath $outA) -and (Has-Output $statePath $outB) -and
            (@(Get-WatchRecords 'same.zip').Count -ge 2)
    } 40
    $ia = Read-StateItem $statePath $srcA
    $ib = Read-StateItem $statePath $srcB
    $outOk = (Same-Path $ia.Output $outA) -and (Same-Path $ib.Output $outB)
    $outMarkerOk = (Has-Output $statePath $outA) -and (Has-Output $statePath $outB)
    $contentOk = ((Read-Text (Join-Path $outA 'data.txt')).Trim() -eq 'same-content-274') -and
        ((Read-Text (Join-Path $outB 'data.txt')).Trim() -eq 'same-content-274')
    $records = @(Get-WatchRecords 'same.zip')
    $recA = @($records | Where-Object { $_.Path -ieq $srcA -and $_.Result -eq '已解压' -and $_.SourceDir -ieq $dirA })
    $recB = @($records | Where-Object { $_.Path -ieq $srcB -and $_.Result -eq '已解压' -and $_.SourceDir -ieq $dirB })
    $recordOk = ($recA.Count -ge 1) -and ($recB.Count -ge 1)
    Report 'same_name_same_content_two_dirs_independent' (
        $bothDone -and $outOk -and $outMarkerOk -and $contentOk -and $recordOk) (
        "bothDone=$bothDone itemA=$([bool]$ia) itemB=$([bool]$ib) outOk=$outOk outMarker=$outMarkerOk " +
        "contentOk=$contentOk recordsA=$($recA.Count) recordsB=$($recB.Count) " +
        "outA=$(if ($ia) { $ia.Output } else { '' }) outB=$(if ($ib) { $ib.Output } else { '' })")
} catch { Report 'same_name_same_content_two_dirs_independent' $false $_.Exception.Message }
finally { Stop-ProcessSafe $wp; $wp = $null }

# ---------- 274-2: same-name different-content archives keep their own content/products ----------
try {
    $d = Join-Path $OutDir 'different-content'
    $dirC = Join-Path $d 'dirC'
    $dirD = Join-Path $d 'dirD'
    $stageC = Join-Path $d 'stageC'
    $stageD = Join-Path $d 'stageD'
    New-Item -ItemType Directory -Path $dirC, $dirD, "$stageC\payload", "$stageD\payload" -Force | Out-Null
    Set-Content -LiteralPath (Join-Path $stageC 'payload\data.txt') -Value 'from-C-274' -Encoding ASCII
    Set-Content -LiteralPath (Join-Path $stageC 'payload\extra.txt') -Value 'from-C-extra-274' -Encoding ASCII
    Set-Content -LiteralPath (Join-Path $stageD 'payload\data.txt') -Value 'from-D-274' -Encoding ASCII
    Set-Content -LiteralPath (Join-Path $stageD 'payload\extra.txt') -Value 'from-D-extra-274' -Encoding ASCII
    New-Zip (Join-Path $stageC 'same.zip') $stageC @('payload')
    New-Zip (Join-Path $stageD 'same.zip') $stageD @('payload')
    $md5C = (Get-FileHash -LiteralPath (Join-Path $stageC 'same.zip') -Algorithm MD5).Hash
    $md5D = (Get-FileHash -LiteralPath (Join-Path $stageD 'same.zip') -Algorithm MD5).Hash
    Write-WatchIni @($dirC, $dirD) 0
    $wp = Start-Watcher
    $srcC = Join-Path $dirC 'same.zip'
    $srcD = Join-Path $dirD 'same.zip'
    Copy-Item -LiteralPath (Join-Path $stageC 'same.zip') $srcC -Force
    Copy-Item -LiteralPath (Join-Path $stageD 'same.zip') $srcD -Force
    $outC = Join-Path $dirC 'payload'
    $outD = Join-Path $dirD 'payload'
    $bothDone = Wait-Until {
        $ic = Read-StateItem $statePath $srcC
        $id = Read-StateItem $statePath $srcD
        return ($ic -and $ic.Status -eq 'done') -and ($id -and $id.Status -eq 'done') -and
            (Test-Path -LiteralPath (Join-Path $outC 'data.txt')) -and
            (Test-Path -LiteralPath (Join-Path $outD 'data.txt')) -and
            (@(Get-WatchRecords 'same.zip').Count -ge 2)
    } 40
    $ic = Read-StateItem $statePath $srcC
    $id = Read-StateItem $statePath $srcD
    $contentC = (Read-Text (Join-Path $outC 'data.txt')).Trim()
    $contentD = (Read-Text (Join-Path $outD 'data.txt')).Trim()
    $contentOk = ($contentC -eq 'from-C-274') -and ($contentD -eq 'from-D-274') -and ($md5C -ne $md5D)
    $outOk = (Same-Path $ic.Output $outC) -and (Same-Path $id.Output $outD) -and
        (Has-Output $statePath $outC) -and (Has-Output $statePath $outD)
    $records = @(Get-WatchRecords 'same.zip')
    $recC = @($records | Where-Object { $_.Path -ieq $srcC -and $_.Result -eq '已解压' })
    $recD = @($records | Where-Object { $_.Path -ieq $srcD -and $_.Result -eq '已解压' })
    $recordOk = ($recC.Count -ge 1) -and ($recD.Count -ge 1)
    Report 'same_name_different_content_two_dirs_independent' (
        $bothDone -and $contentOk -and $outOk -and $recordOk) (
        "bothDone=$bothDone contentC=$contentC contentD=$contentD contentOk=$contentOk outOk=$outOk " +
        "recordsC=$($recC.Count) recordsD=$($recD.Count) md5Diff=$($md5C -ne $md5D)")
} catch { Report 'same_name_different_content_two_dirs_independent' $false $_.Exception.Message }
finally { Stop-ProcessSafe $wp; $wp = $null }

# ---------- 274-3: removing one folder's source+product keeps the other folder's markers ----------
try {
    $d = Join-Path $OutDir 'remove-one-dir'
    $dirA = Join-Path $d 'dirA'
    $dirB = Join-Path $d 'dirB'
    $parked = Join-Path $d 'parked'
    $stage = Join-Path $d 'stage'
    New-Item -ItemType Directory -Path $dirA, $dirB, $parked, "$stage\payload" -Force | Out-Null
    Set-Content -LiteralPath (Join-Path $stage 'payload\data.txt') -Value 'remove-one-274' -Encoding ASCII
    Set-Content -LiteralPath (Join-Path $stage 'payload\extra.txt') -Value 'remove-one-extra-274' -Encoding ASCII
    New-Zip (Join-Path $stage 'same.zip') $stage @('payload')
    Write-WatchIni @($dirA, $dirB) 0
    $wp = Start-Watcher
    $srcA = Join-Path $dirA 'same.zip'
    $srcB = Join-Path $dirB 'same.zip'
    Copy-Item -LiteralPath (Join-Path $stage 'same.zip') $srcA -Force
    Copy-Item -LiteralPath (Join-Path $stage 'same.zip') $srcB -Force
    $outA = Join-Path $dirA 'payload'
    $outB = Join-Path $dirB 'payload'
    $bothDone = Wait-Until {
        $ia = Read-StateItem $statePath $srcA
        $ib = Read-StateItem $statePath $srcB
        return ($ia -and $ia.Status -eq 'done') -and ($ib -and $ib.Status -eq 'done') -and
            (Has-Output $statePath $outA) -and (Has-Output $statePath $outB) -and
            (Test-Path -LiteralPath (Join-Path $outA 'data.txt')) -and
            (Test-Path -LiteralPath (Join-Path $outB 'data.txt'))
    } 40
    $cleanupLogStart = (Read-Text (Join-Path $local 'SmartZip\watch.log')).Length
    Move-Item -LiteralPath $srcA -Destination (Join-Path $parked 'same.zip') -Force
    Move-Item -LiteralPath $outA -Destination (Join-Path $parked 'payload') -Force
    $onlyACleared = Wait-Until {
        $ia = Read-StateItem $statePath $srcA
        $ib = Read-StateItem $statePath $srcB
        return (-not $ia) -and (-not (Has-Output $statePath $outA)) -and
            ($ib -and $ib.Status -eq 'done') -and (Has-Output $statePath $outB)
    } 20
    Start-Sleep -Seconds 5
    $ia = Read-StateItem $statePath $srcA
    $ib = Read-StateItem $statePath $srcB
    $aGone = (-not $ia) -and (-not (Has-Output $statePath $outA))
    $bKept = ($ib -and $ib.Status -eq 'done') -and (Has-Output $statePath $outB) -and
        (Same-Path $ib.Output $outB)
    $bFilesIntact = (Test-Path -LiteralPath (Join-Path $outB 'data.txt')) -and
        ((Read-Text (Join-Path $outB 'data.txt')).Trim() -eq 'remove-one-274') -and
        (Test-Path -LiteralPath $srcB)
    $log = Read-Text (Join-Path $local 'SmartZip\watch.log')
    $cleanupLines = @($log -split '\r?\n' | Where-Object { $_ -match '清理失效处理标记' })
    $noCrossClear = (@($cleanupLines | Where-Object { $_ -match [regex]::Escape($dirB) -or $_ -match [regex]::Escape($srcB) }).Count -eq 0)
    Report 'remove_one_dir_keeps_other_dir_markers' (
        $bothDone -and $onlyACleared -and $aGone -and $bKept -and $bFilesIntact -and $noCrossClear) (
        "bothDone=$bothDone onlyACleared=$onlyACleared aGone=$aGone bKept=$bKept bFilesIntact=$bFilesIntact " +
        "noCrossClear=$noCrossClear cleanupLines=$($cleanupLines.Count)")
} catch { Report 'remove_one_dir_keeps_other_dir_markers' $false $_.Exception.Message }
finally { Stop-ProcessSafe $wp; $wp = $null }

# ---------- 274-4: delSource=1 deletes both same-name sources by full path, decoy untouched ----------
try {
    $d = Join-Path $OutDir 'del-source-two-dirs'
    $dirA = Join-Path $d 'dirA'
    $dirB = Join-Path $d 'dirB'
    $outside = Join-Path $d 'outside'
    $stage = Join-Path $d 'stage'
    New-Item -ItemType Directory -Path $dirA, $dirB, $outside, "$stage\payload" -Force | Out-Null
    Set-Content -LiteralPath (Join-Path $stage 'payload\data.txt') -Value 'del-source-274' -Encoding ASCII
    Set-Content -LiteralPath (Join-Path $stage 'payload\extra.txt') -Value 'del-source-extra-274' -Encoding ASCII
    New-Zip (Join-Path $stage 'same.zip') $stage @('payload')
    $decoy = Join-Path $outside 'same.zip'
    Copy-Item -LiteralPath (Join-Path $stage 'same.zip') $decoy -Force
    $decoyHash = (Get-FileHash -LiteralPath $decoy -Algorithm MD5).Hash
    Write-WatchIni @($dirA, $dirB) 1
    $wp = Start-Watcher
    $srcA = Join-Path $dirA 'same.zip'
    $srcB = Join-Path $dirB 'same.zip'
    Copy-Item -LiteralPath (Join-Path $stage 'same.zip') $srcA -Force
    Copy-Item -LiteralPath (Join-Path $stage 'same.zip') $srcB -Force
    $outA = Join-Path $dirA 'payload'
    $outB = Join-Path $dirB 'payload'
    $done = Wait-Until {
        $recs = @(Get-WatchRecords 'same.zip')
        $recA = @($recs | Where-Object { $_.Path -ieq $srcA -and $_.Result -eq '已解压' })
        $recB = @($recs | Where-Object { $_.Path -ieq $srcB -and $_.Result -eq '已解压' })
        return ($recA.Count -ge 1) -and ($recB.Count -ge 1) -and
            (-not (Test-Path -LiteralPath $srcA)) -and (-not (Test-Path -LiteralPath $srcB)) -and
            (Test-Path -LiteralPath (Join-Path $outA 'data.txt')) -and
            (Test-Path -LiteralPath (Join-Path $outB 'data.txt'))
    } 45
    $itemsGone = Wait-Until {
        return (-not (Read-StateItem $statePath $srcA)) -and (-not (Read-StateItem $statePath $srcB))
    } 15
    $outputsKept = (Has-Output $statePath $outA) -and (Has-Output $statePath $outB)
    $sourcesGone = (-not (Test-Path -LiteralPath $srcA)) -and (-not (Test-Path -LiteralPath $srcB))
    $contentOk = ((Read-Text (Join-Path $outA 'data.txt')).Trim() -eq 'del-source-274') -and
        ((Read-Text (Join-Path $outB 'data.txt')).Trim() -eq 'del-source-274')
    $decoyOk = (Test-Path -LiteralPath $decoy) -and ((Get-FileHash -LiteralPath $decoy -Algorithm MD5).Hash -eq $decoyHash)
    $records = @(Get-WatchRecords 'same.zip')
    $recA = @($records | Where-Object { $_.Path -ieq $srcA -and $_.Result -eq '已解压' })
    $recB = @($records | Where-Object { $_.Path -ieq $srcB -and $_.Result -eq '已解压' })
    $log = Read-Text (Join-Path $local 'SmartZip\watch.log')
    $deletedLogged = ($log -match [regex]::Escape($srcA)) -and ($log -match [regex]::Escape($srcB)) -and ($log -match '已删除源文件')
    Report 'del_source_deletes_both_same_name_sources_by_full_path' (
        $done -and $itemsGone -and $outputsKept -and $sourcesGone -and $contentOk -and $decoyOk -and
        ($recA.Count -ge 1) -and ($recB.Count -ge 1) -and $deletedLogged) (
        "done=$done itemsGone=$itemsGone outputsKept=$outputsKept sourcesGone=$sourcesGone contentOk=$contentOk " +
        "decoyOk=$decoyOk recordsA=$($recA.Count) recordsB=$($recB.Count) deletedLogged=$deletedLogged")
} catch { Report 'del_source_deletes_both_same_name_sources_by_full_path' $false $_.Exception.Message }
finally { Stop-ProcessSafe $wp; $wp = $null }

# ---------- 274-5: source deletion failure is logged and marked failed, not done ----------
$lockStream = $null
try {
    $d = Join-Path $OutDir 'delete-failure'
    $watchDir = Join-Path $d 'downloads'
    $stage = Join-Path $d 'stage'
    New-Item -ItemType Directory -Path $watchDir, "$stage\lockedout" -Force | Out-Null
    Set-Content -LiteralPath (Join-Path $stage 'lockedout\data.txt') -Value 'locked-274' -Encoding ASCII
    Set-Content -LiteralPath (Join-Path $stage 'lockedout\extra.txt') -Value 'locked-extra-274' -Encoding ASCII
    New-Zip (Join-Path $stage 'locked.zip') $stage @('lockedout')
    Write-WatchIni @($watchDir) 1
    $wp = Start-Watcher
    $src = Join-Path $watchDir 'locked.zip'
    Copy-Item -LiteralPath (Join-Path $stage 'locked.zip') $src -Force
    # Keep a read handle open without FILE_SHARE_DELETE: 7-Zip can still read, but moving the
    # source to the recycle bin fails until the handle is released.
    $lockStream = [IO.File]::Open($src, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::ReadWrite)
    $failedObserved = Wait-Until {
        $item = Read-StateItem $statePath $src
        $recs = @(Get-WatchRecords 'locked.zip')
        $recFailed = @($recs | Where-Object { $_.Result -eq '失败' -and $_.Reason -match '删除源文件失败' })
        return ($item -and $item.Status -eq 'failed') -and ($recFailed.Count -ge 1)
    } 35
    $item = Read-StateItem $statePath $src
    $records = @(Get-WatchRecords 'locked.zip')
    $rec = @($records | Where-Object { $_.Result -eq '失败' -and $_.Reason -match '删除源文件失败' }) | Select-Object -First 1
    $log = Read-Text (Join-Path $local 'SmartZip\watch.log')
    $taskLog = Read-Text (Join-Path $ws 'SmartZip.log')
    $logOk = ($log -match '删除源文件失败') -and ($log -match [regex]::Escape($src)) -and
        ($taskLog -match '删除源文件失败')
    $sourceStillThere = Test-Path -LiteralPath $src
    $outputExists = Test-Path -LiteralPath (Join-Path $watchDir 'lockedout\data.txt')
    $recOk = [bool]$rec -and ($rec.Reason -match [regex]::Escape($src)) -and ($rec.Output -and (Test-Path -LiteralPath $rec.Output))
    $failedState = [bool]$item -and $item.Status -eq 'failed'
    Report 'delete_failure_logged_and_state_failed' (
        $failedObserved -and $logOk -and $sourceStillThere -and $outputExists -and $recOk -and $failedState) (
        "failedObserved=$failedObserved failedState=$failedState logOk=$logOk sourceStillThere=$sourceStillThere " +
        "outputExists=$outputExists recOk=$recOk reason=$(if ($rec) { $rec.Reason } else { '' })")
} catch { Report 'delete_failure_logged_and_state_failed' $false $_.Exception.Message }
finally {
    if ($lockStream) { try { $lockStream.Close() } catch {}; $lockStream = $null }
    Stop-ProcessSafe $wp; $wp = $null
}

if ($failed -gt 0) { exit 1 }
