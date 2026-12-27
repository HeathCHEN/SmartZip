# 下载监视分卷等待/补齐续解定向测试：
# - 直接下载的 .7z.001/.002... 先到一卷时暂存等待，后续卷到齐后统一从第一卷解压，按设置清理分卷；
# - 嵌套外层先解出缺卷分卷、后到外层补齐其余卷时，快速复查并继续走完后续清理/记录；
# - RAR5 用内置卷序号识别乱名分卷，不单靠可见文件名判断第几卷。
# 使用合成夹具，不读取真实用户目录、压缩包或密码库。
param(
    [Parameter(Mandatory)][string]$Package,
    [string]$OutDir = ''
)
$ErrorActionPreference = 'Stop'
# 统一隔离 LOCALAPPDATA/TEMP，测试不得写入真实用户预览缓存目录。
. (Join-Path $PSScriptRoot 'isolate-test-env.ps1')
$null = Initialize-TestIsolation -Name 'test-watch-volume-pending'
# 测试夹具删除走永久删除，避免污染真实回收站（产品正常运行时无此变量）。
$env:SMARTZIP_TEST_PERMANENT_DELETE = '1'
. (Join-Path $PSScriptRoot 'watch-test-session.ps1')
Start-SmartZipWatchTestSession
$packagePath = (Resolve-Path -LiteralPath $Package).Path
if (!$OutDir) { $OutDir = Join-Path ([IO.Path]::GetTempPath()) ('sz-watch-volume-' + [guid]::NewGuid().ToString('N')) }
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

Add-Type -TypeDefinition @'
public static class SzWatchVolumeCrc {
    public static uint Compute(byte[] data) {
        uint crc = 0xFFFFFFFFu;
        foreach (byte b in data) {
            crc ^= b;
            for (int i = 0; i < 8; i++) {
                crc = ((crc & 1u) != 0u) ? ((crc >> 1) ^ 0xEDB88320u) : (crc >> 1);
            }
        }
        return ~crc;
    }
}
'@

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
        } catch [IO.IOException] { Start-Sleep -Milliseconds 30 }
    }
    return ''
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
function Write-WatchIni([string]$watchDir, [int]$delSource = 0) {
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
nestingMuilt=1
watchEnabled=1
watchNotifyStartup=0
watchNotifyExtractStart=0
watchNotifyExtractDone=0
watchAuto=1
watchSilent=1
watchRecursive=0
watchInterval=3600
watchStable=1
[watchDirs]
1=$watchDir
"@
    [IO.File]::WriteAllText((Join-Path $ws 'SmartZip.ini'), $ini, $enc)
}
function Clear-WatchData {
    foreach ($f in 'watch.pid','watch.log','watch-state.txt','watch-mode.txt','watch-records.txt','watch-pending-volumes.txt') {
        Remove-Item -LiteralPath (Join-Path $local ('SmartZip\' + $f)) -Force -ErrorAction SilentlyContinue
    }
}
function Start-Watcher {
    $oldLocal = $env:LOCALAPPDATA
    $env:LOCALAPPDATA = $local
    try {
        Clear-WatchData
        return Start-Process -FilePath $exe -ArgumentList '--watch' -WorkingDirectory $ws -PassThru -WindowStyle Hidden
    } finally { $env:LOCALAPPDATA = $oldLocal }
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
function Make-RandomFile([string]$path, [int]$length, [int]$seed) {
    $r = New-Object byte[] $length
    (New-Object Random $seed).NextBytes($r)
    [IO.File]::WriteAllBytes($path, $r)
}
function New-Rar5Block([byte[]]$body) {
    $crc = [SzWatchVolumeCrc]::Compute($body)
    $out = New-Object System.Collections.Generic.List[byte]
    foreach ($b in [BitConverter]::GetBytes([uint32]$crc)) { $out.Add($b) }
    foreach ($b in $body) { $out.Add($b) }
    return $out.ToArray()
}
# 生成只有 RAR5 主头/卷号/可选 END 头的最小合成卷，用于验证“按内置卷序号识别乱名分卷”。
function New-Rar5Volume([string]$path, [int]$volumeIndex, [bool]$last) {
    $bytes = New-Object System.Collections.Generic.List[byte]
    foreach ($b in [byte[]](0x52, 0x61, 0x72, 0x21, 0x1A, 0x07, 0x01, 0x00)) { $bytes.Add($b) }
    foreach ($b in (New-Rar5Block ([byte[]](4, 1, 0, 3, $volumeIndex)))) { $bytes.Add($b) }
    if ($last) {
        foreach ($b in (New-Rar5Block ([byte[]](3, 5, 0, 0)))) { $bytes.Add($b) }
    }
    [IO.File]::WriteAllBytes($path, $bytes.ToArray())
}
function Get-PendingText {
    return (Read-Text (Join-Path $local 'SmartZip\watch-pending-volumes.txt'))
}
function PendingExists([string]$needle = 'pending') {
    return ((Get-PendingText) -match ('(?m)^' + [regex]::Escape($needle) + '\t'))
}

$failed = 0
function Report([string]$name, [bool]$ok, [string]$detail) {
    Write-Output ("CASE|$name|" + $(if ($ok) { 'PASS' } else { 'FAIL' }) + "|" + $detail)
    if (!$ok) { $script:failed++ }
}

$wp = $null
# ---------- 1) 直接下载 7z 分卷：先到第 1 卷，后续卷到齐后从第 1 卷统一解压并清理 ----------
try {
    $d = Join-Path $OutDir 'direct-seq'
    $watchDir = Join-Path $d 'downloads'; $src = Join-Path $d 'src'; $stage = Join-Path $d 'stage'
    New-Item -ItemType Directory -Path $watchDir, $src, $stage -Force | Out-Null
    Make-RandomFile (Join-Path $src 'a.bin') 20000 11
    Make-RandomFile (Join-Path $src 'b.bin') 20000 12
    Push-Location $src
    try {
        $o = & $sz7 a -t7z -mx0 -v16k (Join-Path $stage 'data.7z') 'a.bin' 'b.bin' 2>&1
        if ($LASTEXITCODE -ne 0) { throw ($o -join "`n") }
    } finally { Pop-Location }
    $vols = @(Get-ChildItem -LiteralPath $stage -Filter 'data.7z.*' | Sort-Object Name)
    if ($vols.Count -lt 2) { throw 'fixture did not create multiple volumes' }
    Write-WatchIni $watchDir 1
    $wp = Start-Watcher
    Start-Sleep -Milliseconds 700
    Copy-Item -LiteralPath $vols[0].FullName (Join-Path $watchDir $vols[0].Name) -Force
    $pendingSeen = Wait-Until { PendingExists 'pending' } 15
    Start-Sleep -Milliseconds 500
    $notYet = -not (Test-Path -LiteralPath (Join-Path $watchDir 'a.bin'))
    foreach ($v in @($vols | Select-Object -Skip 1)) { Copy-Item -LiteralPath $v.FullName (Join-Path $watchDir $v.Name) -Force }
    $done = Wait-Until {
        $recs = @(Read-Records (Join-Path $local 'SmartZip\watch-records.txt'))
        $rec = @($recs | Where-Object { $_.Name -eq $vols[0].Name -and $_.Result -eq '已解压' }) | Select-Object -Last 1
        return ((Test-Path -LiteralPath (Join-Path $watchDir 'a.bin')) -and (Test-Path -LiteralPath (Join-Path $watchDir 'b.bin')) -and $rec -and -not (PendingExists 'pending'))
    } 30
    Start-Sleep -Milliseconds 900
    $filesOk = (Test-Path -LiteralPath (Join-Path $watchDir 'a.bin')) -and (Test-Path -LiteralPath (Join-Path $watchDir 'b.bin'))
    $volsGone = (@($vols | Where-Object { Test-Path -LiteralPath (Join-Path $watchDir $_.Name) }).Count -eq 0)
    $pendingCleared = -not (PendingExists 'pending')
    $records = @(Read-Records (Join-Path $local 'SmartZip\watch-records.txt'))
    $doneRecords = @($records | Where-Object { $_.Name -eq $vols[0].Name -and $_.Result -eq '已解压' })
    $recOk = ($doneRecords.Count -eq 1) -and $doneRecords[0].Output -match '(a|b)\.bin$'
    $outCount = @(Get-ChildItem -LiteralPath $watchDir -Directory -Filter 'data*').Count
    $log = Read-Text (Join-Path $local 'SmartZip\watch.log')
    $startCount = ([regex]::Matches($log, [regex]::Escape('开始自动解压: ' + (Join-Path $watchDir $vols[0].Name)))).Count
    $logOk = ($log -match '分卷还没到齐，已暂存') -and ($log -match '分卷已齐全，从第一卷继续自动解压') -and ($startCount -eq 1)
    Report 'direct_7z_split_wait_then_resume_from_first' ($pendingSeen -and $notYet -and $done -and $filesOk -and $volsGone -and $pendingCleared -and $recOk -and ($outCount -eq 0) -and $logOk) (
        "pendingSeen=$pendingSeen notYet=$notYet done=$done files=$filesOk volsGone=$volsGone pendingCleared=$pendingCleared recs=$($doneRecords.Count) outCount=$outCount startCount=$startCount logOk=$logOk")
} catch { Report 'direct_7z_split_wait_then_resume_from_first' $false $_.Exception.Message }
finally { Stop-ProcessSafe $wp; $wp = $null }

# ---------- 2) 直接下载 7z 分卷：后续卷先到、第 1 卷后到；不删除分卷设置时保留分卷且不重复解压 ----------
try {
    $d = Join-Path $OutDir 'direct-rev'
    $watchDir = Join-Path $d 'downloads'; $src = Join-Path $d 'src'; $stage = Join-Path $d 'stage'
    New-Item -ItemType Directory -Path $watchDir, $src, $stage -Force | Out-Null
    Make-RandomFile (Join-Path $src 'r1.bin') 18000 21
    Make-RandomFile (Join-Path $src 'r2.bin') 18000 22
    Push-Location $src
    try {
        $o = & $sz7 a -t7z -mx0 -v16k (Join-Path $stage 'rev.7z') 'r1.bin' 'r2.bin' 2>&1
        if ($LASTEXITCODE -ne 0) { throw ($o -join "`n") }
    } finally { Pop-Location }
    $vols = @(Get-ChildItem -LiteralPath $stage -Filter 'rev.7z.*' | Sort-Object Name)
    Write-WatchIni $watchDir 0
    $wp = Start-Watcher
    Start-Sleep -Milliseconds 700
    Copy-Item -LiteralPath $vols[-1].FullName (Join-Path $watchDir $vols[-1].Name) -Force
    $pendingSeen = Wait-Until { PendingExists 'pending' } 15
    foreach ($v in @($vols | Select-Object -SkipLast 1)) { Copy-Item -LiteralPath $v.FullName (Join-Path $watchDir $v.Name) -Force }
    $done = Wait-Until {
        $recs = @(Read-Records (Join-Path $local 'SmartZip\watch-records.txt'))
        $rec = @($recs | Where-Object { $_.Name -eq $vols[0].Name -and $_.Result -eq '已解压' }) | Select-Object -First 1
        return ((Test-Path -LiteralPath (Join-Path $watchDir 'r1.bin')) -and (Test-Path -LiteralPath (Join-Path $watchDir 'r2.bin')) -and $rec)
    } 30
    Start-Sleep -Milliseconds 900
    $filesOk = (Test-Path -LiteralPath (Join-Path $watchDir 'r1.bin')) -and (Test-Path -LiteralPath (Join-Path $watchDir 'r2.bin'))
    $volsKept = (@($vols | Where-Object { Test-Path -LiteralPath (Join-Path $watchDir $_.Name) }).Count -eq $vols.Count)
    $doneRecords = @(Read-Records (Join-Path $local 'SmartZip\watch-records.txt') | Where-Object { $_.Result -eq '已解压' })
    $outCount = @(Get-ChildItem -LiteralPath $watchDir -Directory -Filter 'rev*').Count
    Report 'direct_7z_split_reverse_order_keep_volumes_once' ($pendingSeen -and $done -and $filesOk -and $volsKept -and ($doneRecords.Count -eq 1) -and ($outCount -eq 0)) (
        "pendingSeen=$pendingSeen done=$done files=$filesOk volsKept=$volsKept doneRecords=$($doneRecords.Count) outCount=$outCount")
} catch { Report 'direct_7z_split_reverse_order_keep_volumes_once' $false $_.Exception.Message }
finally { Stop-ProcessSafe $wp; $wp = $null }

# ---------- 3) 嵌套外层先解出第 2 卷、后到外层补齐第 1 卷：补齐后自动续解并清理 ----------
try {
    $d = Join-Path $OutDir 'nested-pair'
    $watchDir = Join-Path $d 'downloads'; $src = Join-Path $d 'src'; $stage = Join-Path $d 'stage'
    New-Item -ItemType Directory -Path $watchDir, $src, $stage -Force | Out-Null
    Make-RandomFile (Join-Path $src 'n1.bin') 9000 31
    Make-RandomFile (Join-Path $src 'n2.bin') 9000 32
    Push-Location $src
    try {
        $o = & $sz7 a -t7z -mx0 -v16k (Join-Path $stage 'pack.7z') 'n1.bin' 'n2.bin' 2>&1
        if ($LASTEXITCODE -ne 0) { throw ($o -join "`n") }
    } finally { Pop-Location }
    $vols = @(Get-ChildItem -LiteralPath $stage -Filter 'pack.7z.*' | Sort-Object Name)
    if ($vols.Count -ne 2) { throw ("expected 2 volumes, got " + $vols.Count) }
    $sa = Join-Path $stage 'a'; $sb = Join-Path $stage 'b'
    New-Item -ItemType Directory -Path $sa, $sb -Force | Out-Null
    Copy-Item -LiteralPath $vols[1].FullName (Join-Path $sa $vols[1].Name) -Force
    Copy-Item -LiteralPath $vols[0].FullName (Join-Path $sb $vols[0].Name) -Force
    New-Zip (Join-Path $stage 'outerA.zip') $sa @($vols[1].Name)
    New-Zip (Join-Path $stage 'outerB.zip') $sb @($vols[0].Name)
    Write-WatchIni $watchDir 1
    $wp = Start-Watcher
    Start-Sleep -Milliseconds 700
    Copy-Item -LiteralPath (Join-Path $stage 'outerA.zip') (Join-Path $watchDir 'outerA.zip') -Force
    $pendingSeen = Wait-Until {
        $recs = @(Read-Records (Join-Path $local 'SmartZip\watch-records.txt'))
        $rec = @($recs | Where-Object { $_.Name -eq 'outerA.zip' -and $_.Result -ne '处理中' }) | Select-Object -Last 1
        return (($rec -and $rec.Result -eq '跳过') -and (Test-Path -LiteralPath (Join-Path $watchDir $vols[1].Name)) -and (PendingExists 'pending'))
    } 25
    Copy-Item -LiteralPath (Join-Path $stage 'outerB.zip') (Join-Path $watchDir 'outerB.zip') -Force
    $done = Wait-Until {
        $recs = @(Read-Records (Join-Path $local 'SmartZip\watch-records.txt'))
        $recB = @($recs | Where-Object { $_.Name -eq 'outerB.zip' -and $_.Result -eq '已解压' }) | Select-Object -Last 1
        return ((Test-Path -LiteralPath (Join-Path $watchDir 'n1.bin')) -and (Test-Path -LiteralPath (Join-Path $watchDir 'n2.bin')) -and $recB -and -not (PendingExists 'pending'))
    } 35
    Start-Sleep -Seconds 1
    $filesOk = (Test-Path -LiteralPath (Join-Path $watchDir 'n1.bin')) -and (Test-Path -LiteralPath (Join-Path $watchDir 'n2.bin'))
    $volsGone = (@($vols | Where-Object { Test-Path -LiteralPath (Join-Path $watchDir $_.Name) }).Count -eq 0)
    $outersGone = -not (Test-Path -LiteralPath (Join-Path $watchDir 'outerA.zip')) -and -not (Test-Path -LiteralPath (Join-Path $watchDir 'outerB.zip'))
    $pendingCleared = -not (PendingExists 'pending')
    $records = @(Read-Records (Join-Path $local 'SmartZip\watch-records.txt'))
    $recA = @($records | Where-Object { $_.Name -eq 'outerA.zip' }) | Select-Object -Last 1
    $recB = @($records | Where-Object { $_.Name -eq 'outerB.zip' }) | Select-Object -Last 1
    $recOk = $recA -and $recA.Result -eq '已解压' -and $recB -and $recB.Result -eq '已解压' -and $recB.Output -match '(n1|n2)\.bin$'
    $outCount = @(Get-ChildItem -LiteralPath $watchDir -Directory -Filter 'pack*').Count
    $log = Read-Text (Join-Path $local 'SmartZip\watch.log')
    $startB = ([regex]::Matches($log, [regex]::Escape('开始自动解压: ' + (Join-Path $watchDir 'outerB.zip')))).Count
    Report 'nested_outer_pair_completes_and_resumes_once' ($pendingSeen -and $done -and $filesOk -and $volsGone -and $outersGone -and $pendingCleared -and $recOk -and ($outCount -eq 0) -and ($startB -eq 1)) (
        "pendingSeen=$pendingSeen done=$done files=$filesOk volsGone=$volsGone outersGone=$outersGone pendingCleared=$pendingCleared recA=$($recA.Result) recB=$($recB.Result) outCount=$outCount startB=$startB")
} catch { Report 'nested_outer_pair_completes_and_resumes_once' $false $_.Exception.Message }
finally { Stop-ProcessSafe $wp; $wp = $null }

# ---------- 4) RAR5 乱名分卷用内置卷序号识别齐全/缺卷 ----------
try {
    $d = Join-Path $OutDir 'rar5-scrambled'
    New-Item -ItemType Directory -Path $d -Force | Out-Null
    New-Rar5Volume (Join-Path $d 'zb.rar') 1 $true
    $onlyJson = Join-Path $OutDir 'rar5-only.json'
    if (Test-Path -LiteralPath $onlyJson) { Remove-Item -LiteralPath $onlyJson -Force }
    & $exe detect "--result=$onlyJson" (Join-Path $d 'zb.rar') | Out-Null
    $onlySplit = ([IO.File]::ReadAllText($onlyJson, [Text.Encoding]::UTF8) | ConvertFrom-Json).items[0].split
    New-Rar5Volume (Join-Path $d 'aa.rar') 0 $false
    $bothJson = Join-Path $OutDir 'rar5-both.json'
    if (Test-Path -LiteralPath $bothJson) { Remove-Item -LiteralPath $bothJson -Force }
    & $exe detect "--result=$bothJson" (Join-Path $d 'zb.rar') | Out-Null
    $bothSplit = ([IO.File]::ReadAllText($bothJson, [Text.Encoding]::UTF8) | ConvertFrom-Json).items[0].split
    $onlyOk = $onlySplit.isVolume -eq $true -and $onlySplit.complete -eq $false
    $bothOk = $bothSplit.isVolume -eq $true -and $bothSplit.complete -eq $true -and $bothSplit.first -ieq (Join-Path $d 'aa.rar') -and $bothSplit.presentVolumes -eq 2
    Report 'rar5_scrambled_names_use_internal_volume_index' ($onlyOk -and $bothOk) (
        "onlyComplete=$($onlySplit.complete) bothComplete=$($bothSplit.complete) first=$($bothSplit.first) present=$($bothSplit.presentVolumes)")
} catch { Report 'rar5_scrambled_names_use_internal_volume_index' $false $_.Exception.Message }

# ---------- 5) RAR5 单卷改成 .r32 后缀：内容不是老式 RAR4 分卷，不能被误判为缺 .rar/.r00 的卷组 ----------
try {
    $d = Join-Path $OutDir 'rar5-single-r32'
    New-Item -ItemType Directory -Path $d -Force | Out-Null
    $r32 = Join-Path $d 'single_1226_000000.r32'
    $bytes = New-Object System.Collections.Generic.List[byte]
    foreach ($b in [byte[]](0x52, 0x61, 0x72, 0x21, 0x1A, 0x07, 0x01, 0x00)) { $bytes.Add($b) }
    foreach ($b in (New-Rar5Block ([byte[]](3, 1, 0, 0)))) { $bytes.Add($b) }
    foreach ($b in (New-Rar5Block ([byte[]](3, 5, 0, 0)))) { $bytes.Add($b) }
    [IO.File]::WriteAllBytes($r32, $bytes.ToArray())
    $json = Join-Path $OutDir 'rar5-single-r32.json'
    if (Test-Path -LiteralPath $json) { Remove-Item -LiteralPath $json -Force }
    & $exe detect "--result=$json" $r32 | Out-Null
    $item = ([IO.File]::ReadAllText($json, [Text.Encoding]::UTF8) | ConvertFrom-Json).items[0]
    $ok = $item.isArchive -eq $true -and $item.split.isVolume -eq $false -and $item.split.kind -eq 'single'
    Report 'rar5_single_r32_not_old_rar_volume' ([bool]$ok) (
        "isArchive=$($item.isArchive) format=$($item.format) isVolume=$($item.split.isVolume) kind=$($item.split.kind) reason=$($item.reason)")
} catch { Report 'rar5_single_r32_not_old_rar_volume' $false $_.Exception.Message }

if ($failed -gt 0) { exit 1 }
