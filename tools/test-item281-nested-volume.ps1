# Targeted headless checks for item 281: nested/recursive smart extraction must stop as soon as
# an extracted file is recognized as one volume of a multi-volume archive while the rest of the
# set is missing. Complete volume sets must still extract normally. Encrypted outer archives
# still use the normal password flow. All fixtures/passwords are synthetic; never touches real
# user directories, archives or password vaults.
param(
    [Parameter(Mandatory)][string]$Package,
    [string]$OutDir = ''
)
$ErrorActionPreference = 'Stop'
# 统一隔离 LOCALAPPDATA/TEMP，测试不得写入真实用户预览缓存目录。
. (Join-Path $PSScriptRoot 'isolate-test-env.ps1')
$null = Initialize-TestIsolation -Name 'test-item281-nested-volume'
# 测试夹具删除走永久删除，避免污染真实回收站（产品正常运行时无此变量）。
$env:SMARTZIP_TEST_PERMANENT_DELETE = '1'
$packagePath = (Resolve-Path -LiteralPath $Package).Path
if (!$OutDir) { $OutDir = Join-Path ([IO.Path]::GetTempPath()) ('sz-item281-' + [guid]::NewGuid().ToString('N')) }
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
public static class SzItem281Crc {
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

function Quote-Arg([string]$value) {
    if ($value -match '[\s"]') { return '"' + ($value -replace '"', '\"') + '"' }
    return $value
}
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
        if ($LASTEXITCODE -ne 0) { throw ("7z encrypt failed: " + ($out -join "`n")) }
    } finally { Pop-Location }
}
function Make-RandomFile([string]$path, [int]$length, [int]$seed) {
    $r = New-Object byte[] $length
    (New-Object Random $seed).NextBytes($r)
    [IO.File]::WriteAllBytes($path, $r)
}
function Get-U16([byte[]]$b, [int]$o) { return [int][BitConverter]::ToUInt16($b, $o) }
function Get-U32([byte[]]$b, [int]$o) { return [long][BitConverter]::ToUInt32($b, $o) }
function Set-U16([byte[]]$b, [int]$o, [int]$v) {
    $x = [BitConverter]::GetBytes([uint16]$v)
    [Array]::Copy($x, 0, $b, $o, 2)
}
function Set-U32([byte[]]$b, [int]$o, [long]$v) {
    $x = [BitConverter]::GetBytes([uint32]$v)
    [Array]::Copy($x, 0, $b, $o, 4)
}

# Build a real multi-volume ZIP (.z01 + .zip) from a normal ZIP by cutting inside the first
# file's data and rewriting central-directory disk numbers/local offsets plus EOCD disk fields.
# The final .zip volume alone is exactly the shape that used to trigger embedded "damaged"
# scan + encrypted listing + password probing when sibling volumes were missing.
function New-SplitZipFixture([string]$dir, [string]$baseName, [string]$password, [byte[]]$big1, [byte[]]$big2) {
    New-Item -ItemType Directory -Path $dir -Force | Out-Null
    $src = Join-Path $dir 'src'
    New-Item -ItemType Directory -Path $src -Force | Out-Null
    [IO.File]::WriteAllBytes((Join-Path $src 'big1.bin'), $big1)
    [IO.File]::WriteAllBytes((Join-Path $src 'big2.bin'), $big2)
    $normal = Join-Path $dir ($baseName + '-normal.zip')
    if ($password) { New-EncryptedZip $normal $src $password @('big1.bin', 'big2.bin') }
    else { New-Zip $normal $src @('big1.bin', 'big2.bin') }
    $data = [IO.File]::ReadAllBytes($normal)
    $eocd = -1
    for ($i = $data.Length - 22; $i -ge 0; $i--) {
        if ($data[$i] -eq 0x50 -and $data[$i + 1] -eq 0x4B -and $data[$i + 2] -eq 0x05 -and $data[$i + 3] -eq 0x06) {
            $cl = Get-U16 $data ($i + 20)
            if ($i + 22 + $cl -le $data.Length) { $eocd = $i; break }
        }
    }
    if ($eocd -lt 0) { throw 'normal zip has no EOCD' }
    $total = Get-U16 $data ($eocd + 10)
    $cdSize = Get-U32 $data ($eocd + 12)
    $cdOff = Get-U32 $data ($eocd + 16)
    $entries = @()
    $p = [int]$cdOff
    for ($n = 0; $n -lt $total; $n++) {
        if (!($data[$p] -eq 0x50 -and $data[$p + 1] -eq 0x4B -and $data[$p + 2] -eq 0x01 -and $data[$p + 3] -eq 0x02)) { throw 'bad central directory' }
        $nlen = Get-U16 $data ($p + 28)
        $elen = Get-U16 $data ($p + 30)
        $clen = Get-U16 $data ($p + 32)
        $lo = Get-U32 $data ($p + 42)
        $entries += [pscustomobject]@{ Pos = $p; Lo = [int]$lo }
        $p += 46 + $nlen + $elen + $clen
    }
    if ($entries.Count -lt 2) { throw 'split fixture needs two entries' }
    $firstLo = $entries[0].Lo
    $secondLo = $entries[1].Lo
    $lnlen = Get-U16 $data ($firstLo + 26)
    $lelen = Get-U16 $data ($firstLo + 28)
    $dataStart = $firstLo + 30 + $lnlen + $lelen
    $mid = $dataStart + [int][Math]::Floor(($secondLo - $dataStart) / 2)
    if ($mid -le $dataStart -or $mid -ge $secondLo) { throw 'cannot choose split point' }

    $newCd = New-Object byte[] ([int]$cdSize)
    [Array]::Copy($data, [int]$cdOff, $newCd, 0, [int]$cdSize)
    foreach ($e in $entries) {
        if ($e.Lo -lt $mid) { $disk = 0; $off = $e.Lo }
        else { $disk = 1; $off = $e.Lo - $mid }
        $rel = $e.Pos - [int]$cdOff
        Set-U16 $newCd ($rel + 34) $disk
        Set-U32 $newCd ($rel + 42) $off
    }

    $part1 = New-Object byte[] $mid
    [Array]::Copy($data, 0, $part1, 0, $mid)
    $dataLen = [int]$cdOff - $mid
    $part2 = New-Object byte[] ($dataLen + [int]$cdSize + 22)
    [Array]::Copy($data, $mid, $part2, 0, $dataLen)
    [Array]::Copy($newCd, 0, $part2, $dataLen, [int]$cdSize)
    $eo = $dataLen + [int]$cdSize
    $part2[$eo] = 0x50; $part2[$eo + 1] = 0x4B; $part2[$eo + 2] = 0x05; $part2[$eo + 3] = 0x06
    Set-U16 $part2 ($eo + 4) 1
    Set-U16 $part2 ($eo + 6) 1
    Set-U16 $part2 ($eo + 8) $total
    Set-U16 $part2 ($eo + 10) $total
    Set-U32 $part2 ($eo + 12) ([int]$cdSize)
    Set-U32 $part2 ($eo + 16) $dataLen
    Set-U16 $part2 ($eo + 20) 0

    $z01 = Join-Path $dir ($baseName + '.z01')
    $zip = Join-Path $dir ($baseName + '.zip')
    [IO.File]::WriteAllBytes($z01, $part1)
    [IO.File]::WriteAllBytes($zip, $part2)
    return [pscustomobject]@{ Zip = $zip; Z01 = $z01; Big1 = (Join-Path $src 'big1.bin'); Big2 = (Join-Path $src 'big2.bin') }
}

# Minimal valid RAR5 main header with the volume flag and no END header; enough to prove
# content-based volume detection (VM has no WinRAR, so complete RAR extraction is covered by
# the 7z/zip split fixtures; the RAR path here checks the missing-volume early stop).
function New-MinimalRar5Volume([string]$path) {
    $arr = [byte[]](0x03, 0x01, 0x00, 0x01) # headSize=3, type=Main, flags=0, archiveFlags=Volume
    $crc = [SzItem281Crc]::Compute($arr)
    $out = New-Object System.Collections.Generic.List[byte]
    foreach ($b in [byte[]](0x52, 0x61, 0x72, 0x21, 0x1A, 0x07, 0x01, 0x00)) { $out.Add($b) }
    foreach ($b in [BitConverter]::GetBytes([uint32]$crc)) { $out.Add($b) }
    foreach ($b in $arr) { $out.Add($b) }
    [IO.File]::WriteAllBytes($path, $out.ToArray())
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
function Write-SmartZipIni([string]$password = '', [switch]$DelSource, [string]$extra = '') {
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
delSource=$(if ($DelSource) { '1' } else { '0' })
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
watchEnabled=0
"@
    if ($password) {
        $ini += "`r`n[password]`r`n1=$password`r`n[passwordSort]`r`n1=0`r`n[temp]`r`nlastPass=`r`n"
    }
    if ($extra) { $ini += "`r`n" + $extra + "`r`n" }
    [IO.File]::WriteAllText((Join-Path $ws 'SmartZip.ini'), $ini, $enc)
    Remove-Item -LiteralPath (Join-Path $ws 'SmartZip.log') -Force -ErrorAction SilentlyContinue
}
function Write-WatchIni([string]$watchDir, [string]$password) {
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
delSource=1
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
[password]
1=$password
[passwordSort]
1=0
[temp]
lastPass=
[watchDirs]
1=$watchDir
"@
    [IO.File]::WriteAllText((Join-Path $ws 'SmartZip.ini'), $ini, $enc)
    Remove-Item -LiteralPath (Join-Path $ws 'SmartZip.log') -Force -ErrorAction SilentlyContinue
}
function Invoke-SmartZip([string[]]$arguments, [string]$workDir, [int]$timeoutSec = 15) {
    $lp = Join-Path $ws 'SmartZip.log'
    Remove-Item -LiteralPath $lp -Force -ErrorAction SilentlyContinue
    $argLine = (@($arguments | ForEach-Object { Quote-Arg $_ }) -join ' ')
    $p = Start-Process -FilePath $exe -ArgumentList $argLine -WorkingDirectory $workDir -PassThru
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $exited = $p.WaitForExit($timeoutSec * 1000)
    $sw.Stop()
    if (!$exited) { try { $p.Kill() } catch {}; try { $p.WaitForExit(2000) | Out-Null } catch {} }
    Start-Sleep -Milliseconds 250
    $log = Read-Text $lp
    $code = $null
    if ($exited) { try { $code = $p.ExitCode } catch {} }
    return [pscustomobject]@{ Exited = $exited; Code = $code; ElapsedMs = $sw.ElapsedMilliseconds; Log = $log }
}
function Start-Watcher {
    $oldLocal = $env:LOCALAPPDATA
    $env:LOCALAPPDATA = $local
    . (Join-Path $PSScriptRoot 'watch-test-session.ps1'); Start-SmartZipWatchTestSession
    try {
        foreach ($f in 'watch.pid','watch.log','watch-state.txt','watch-mode.txt','watch-records.txt') {
            Remove-Item -LiteralPath (Join-Path $local ('SmartZip\' + $f)) -Force -ErrorAction SilentlyContinue
        }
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
function Get-Sha256([string]$path) {
    if (!(Test-Path -LiteralPath $path)) { return '' }
    return (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash
}
function Read-Result([string]$path) {
    if (!(Test-Path -LiteralPath $path)) { return $null }
    try { return ((Read-Text $path) | ConvertFrom-Json) } catch { return $null }
}
function Test-NoDamageText([string]$log) {
    return -not ($log -match '结构损坏|截断|无法读取压缩包|密码错误或压缩包已损坏|ERROR: 内嵌')
}
function Test-NoProbeOf([string]$log, [string]$leaf) {
    return -not ($log -match ('7-Zip 探测: .*' + [regex]::Escape($leaf)))
}

$failed = 0
function Report([string]$name, [bool]$ok, [string]$detail) {
    Write-Output ("CASE|$name|" + $(if ($ok) { 'PASS' } else { 'FAIL' }) + "|" + $detail)
    if (!$ok) { $script:failed++ }
}

$big1 = New-Object byte[] 3000
(New-Object Random 2811).NextBytes($big1)
$big2 = New-Object byte[] 3000
(New-Object Random 2812).NextBytes($big2)
$outerPass = 'SzItem281Outer'
$splitPass = 'SzItem281Split'

# Shared split zip fixture (final .zip volume is a real multi-volume zip part; encrypted so that
# the old flow also tried password candidates on the lone final volume).
$splitDir = Join-Path $OutDir 'fixtures\splitzip'
$split = New-SplitZipFixture $splitDir 'C0745' $splitPass $big1 $big2
$splitHash = Get-Sha256 $split.Zip

# ---------- 281-1: encrypted outer -> embedded/renamed wrapper -> split .zip final volume alone ----------
try {
    $d = Join-Path $OutDir 'encrypted-embedded-volume'
    $stage = Join-Path $d 'stage'
    $out = Join-Path $d 'out'
    New-Item -ItemType Directory -Path $stage, $out -Force | Out-Null
    Copy-Item -LiteralPath $split.Zip (Join-Path $stage 'C0745.zip') -Force
    New-Zip (Join-Path $stage 'inner.zip') $stage @('C0745.zip')
    $innerBytes = [IO.File]::ReadAllBytes((Join-Path $stage 'inner.zip'))
    $prefix = [Text.Encoding]::ASCII.GetBytes('MP4HEADER-ITEM281-0000000000-')
    $wrapper = New-Object byte[] ($prefix.Length + $innerBytes.Length)
    [Array]::Copy($prefix, 0, $wrapper, 0, $prefix.Length)
    [Array]::Copy($innerBytes, 0, $wrapper, $prefix.Length, $innerBytes.Length)
    [IO.File]::WriteAllBytes((Join-Path $stage 'wrapper.mp4'), $wrapper)
    New-EncryptedZip (Join-Path $stage 'C0745(2)_1219_233355.zip') $stage $outerPass @('wrapper.mp4')
    Write-SmartZipIni $outerPass -DelSource
    Copy-Item -LiteralPath (Join-Path $stage 'C0745(2)_1219_233355.zip') (Join-Path $out 'C0745(2)_1219_233355.zip') -Force
    $resPath = Join-Path $d 'result.json'
    $r = Invoke-SmartZip @('x', '--notify=off', '--open-folder=off', "--result=$resPath", (Join-Path $out 'C0745(2)_1219_233355.zip')) $out 15
    $res = Read-Result $resPath
    $finalVolume = Join-Path $out 'C0745.zip'
    $keptVolume = (Test-Path -LiteralPath $finalVolume) -and ((Get-Sha256 $finalVolume) -eq $splitHash)
    $sourceKept = Test-Path -LiteralPath (Join-Path $out 'C0745(2)_1219_233355.zip')
    $notExtracted = -not (Test-Path -LiteralPath (Join-Path $out 'big1.bin')) -and -not (Test-Path -LiteralPath (Join-Path $out 'big2.bin'))
    $reasonOk = ($r.Log -match '分卷不齐全，停止解压') -and (Test-NoDamageText $r.Log) -and (Test-NoProbeOf $r.Log 'C0745.zip')
    $resOk = $res -and $res.status -eq 'partial' -and (($res.tasks[0].errors | ForEach-Object { $_.message }) -join "`n") -match '分卷不齐全，停止解压'
    $fast = $r.Exited -and ($r.ElapsedMs -lt 12000)
    Report 'encrypted_embedded_nested_split_zip_incomplete_stops' ($fast -and $keptVolume -and $sourceKept -and $notExtracted -and $reasonOk -and [bool]$resOk) (
        "exited=" + $r.Exited + " ms=" + $r.ElapsedMs + " keptVolume=" + $keptVolume + " sourceKept=" + $sourceKept +
        " notExtracted=" + $notExtracted + " reasonOk=" + $reasonOk + " resOk=" + [bool]$resOk +
        " status=" + $(if ($res) { $res.status } else { '' }))
} catch { Report 'encrypted_embedded_nested_split_zip_incomplete_stops' $false $_.Exception.Message }

# ---------- 281-2: encrypted outer -> inner.zip -> split .zip final volume alone ----------
try {
    $d = Join-Path $OutDir 'encrypted-plain-chain'
    $stage = Join-Path $d 'stage'
    $out = Join-Path $d 'out'
    New-Item -ItemType Directory -Path $stage, $out -Force | Out-Null
    Copy-Item -LiteralPath $split.Zip (Join-Path $stage 'C0745.zip') -Force
    New-Zip (Join-Path $stage 'inner.zip') $stage @('C0745.zip')
    New-EncryptedZip (Join-Path $stage 'outer.zip') $stage $outerPass @('inner.zip')
    Write-SmartZipIni $outerPass -DelSource
    Copy-Item -LiteralPath (Join-Path $stage 'outer.zip') (Join-Path $out 'outer.zip') -Force
    $resPath = Join-Path $d 'result.json'
    $r = Invoke-SmartZip @('x', '--notify=off', '--open-folder=off', "--result=$resPath", (Join-Path $out 'outer.zip')) $out 15
    $res = Read-Result $resPath
    $finalVolume = Join-Path $out 'C0745.zip'
    $keptVolume = (Test-Path -LiteralPath $finalVolume) -and ((Get-Sha256 $finalVolume) -eq $splitHash)
    $sourceKept = Test-Path -LiteralPath (Join-Path $out 'outer.zip')
    $notExtracted = -not (Test-Path -LiteralPath (Join-Path $out 'big1.bin')) -and -not (Test-Path -LiteralPath (Join-Path $out 'big2.bin'))
    $reasonOk = ($r.Log -match '分卷不齐全，停止解压') -and (Test-NoDamageText $r.Log) -and (Test-NoProbeOf $r.Log 'C0745.zip')
    $resOk = $res -and $res.status -eq 'partial' -and (($res.tasks[0].errors | ForEach-Object { $_.message }) -join "`n") -match '分卷不齐全，停止解压'
    $fast = $r.Exited -and ($r.ElapsedMs -lt 12000)
    Report 'encrypted_nested_split_zip_incomplete_stops' ($fast -and $keptVolume -and $sourceKept -and $notExtracted -and $reasonOk -and [bool]$resOk) (
        "exited=" + $r.Exited + " ms=" + $r.ElapsedMs + " keptVolume=" + $keptVolume + " sourceKept=" + $sourceKept +
        " notExtracted=" + $notExtracted + " reasonOk=" + $reasonOk + " resOk=" + [bool]$resOk)
} catch { Report 'encrypted_nested_split_zip_incomplete_stops' $false $_.Exception.Message }

# ---------- 281-3: only first volume of a .7z.001/.002 split is extracted -> stop, do not probe ----------
try {
    $d = Join-Path $OutDir 'split7z-incomplete'
    $src = Join-Path $d 'src'
    $stage = Join-Path $d 'stage'
    $out = Join-Path $d 'out'
    New-Item -ItemType Directory -Path $src, $stage, $out -Force | Out-Null
    Make-RandomFile (Join-Path $src 'big1.bin') 200000 2821
    Make-RandomFile (Join-Path $src 'big2.bin') 200000 2822
    Push-Location $src
    try {
        $out7 = & $sz7 a -mx0 -v64k (Join-Path $d 'data.7z') 'big1.bin' 'big2.bin' 2>&1
        if ($LASTEXITCODE -ne 0) { throw ('7z split failed: ' + ($out7 -join "`n")) }
    } finally { Pop-Location }
    $volumes = @(Get-ChildItem -LiteralPath $d -Filter 'data.7z.*' | Sort-Object Name)
    if ($volumes.Count -lt 3) { throw 'expected multiple 7z volumes' }
    Copy-Item -LiteralPath $volumes[0].FullName (Join-Path $stage 'data.7z.001') -Force
    New-Zip (Join-Path $stage 'outer.zip') $stage @('data.7z.001')
    Write-SmartZipIni '' -DelSource
    Copy-Item -LiteralPath (Join-Path $stage 'outer.zip') (Join-Path $out 'outer.zip') -Force
    $resPath = Join-Path $d 'result.json'
    $r = Invoke-SmartZip @('x', '--notify=off', '--open-folder=off', "--result=$resPath", (Join-Path $out 'outer.zip')) $out 15
    $res = Read-Result $resPath
    $volKept = Test-Path -LiteralPath (Join-Path $out 'data.7z.001')
    $sourceKept = Test-Path -LiteralPath (Join-Path $out 'outer.zip')
    $notExtracted = -not (Test-Path -LiteralPath (Join-Path $out 'big1.bin')) -and -not (Test-Path -LiteralPath (Join-Path $out 'big2.bin'))
    $reasonOk = ($r.Log -match '分卷不齐全，停止解压') -and (Test-NoDamageText $r.Log) -and (Test-NoProbeOf $r.Log 'data.7z.001')
    $resOk = $res -and $res.status -eq 'partial'
    $fast = $r.Exited -and ($r.ElapsedMs -lt 12000)
    Report 'nested_split7z_first_volume_only_stops' ($fast -and $volKept -and $sourceKept -and $notExtracted -and $reasonOk -and [bool]$resOk) (
        "exited=" + $r.Exited + " ms=" + $r.ElapsedMs + " volKept=" + $volKept + " sourceKept=" + $sourceKept +
        " notExtracted=" + $notExtracted + " reasonOk=" + $reasonOk + " resOk=" + [bool]$resOk)
} catch { Report 'nested_split7z_first_volume_only_stops' $false $_.Exception.Message }

# ---------- 281-4: complete .7z.001/.002... volume set still extracts normally ----------
try {
    $d = Join-Path $OutDir 'split7z-complete'
    $src = Join-Path $d 'src'
    $stage = Join-Path $d 'stage'
    $out = Join-Path $d 'out'
    New-Item -ItemType Directory -Path $src, $stage, $out -Force | Out-Null
    Make-RandomFile (Join-Path $src 'big1.bin') 200000 2831
    Make-RandomFile (Join-Path $src 'big2.bin') 200000 2832
    Push-Location $src
    try {
        $out7 = & $sz7 a -mx0 -v64k (Join-Path $d 'data.7z') 'big1.bin' 'big2.bin' 2>&1
        if ($LASTEXITCODE -ne 0) { throw ('7z split failed: ' + ($out7 -join "`n")) }
    } finally { Pop-Location }
    $vols = @(Get-ChildItem -LiteralPath $d -Filter 'data.7z.*' | Sort-Object Name)
    if ($vols.Count -lt 2) { throw 'expected multiple 7z volumes' }
    foreach ($v in $vols) { Copy-Item -LiteralPath $v.FullName (Join-Path $stage $v.Name) -Force }
    New-Zip (Join-Path $stage 'outer.zip') $stage @($vols | ForEach-Object { $_.Name })
    Write-SmartZipIni
    Copy-Item -LiteralPath (Join-Path $stage 'outer.zip') (Join-Path $out 'outer.zip') -Force
    $resPath = Join-Path $d 'result.json'
    $r = Invoke-SmartZip @('x', '--notify=off', '--open-folder=off', "--result=$resPath", (Join-Path $out 'outer.zip')) $out 20
    $res = Read-Result $resPath
    $out1 = Join-Path $out 'big1.bin'
    $out2 = Join-Path $out 'big2.bin'
    $filesOk = (Test-Path -LiteralPath $out1) -and (Test-Path -LiteralPath $out2) -and
        ((Get-Sha256 $out1) -eq (Get-Sha256 (Join-Path $src 'big1.bin'))) -and
        ((Get-Sha256 $out2) -eq (Get-Sha256 (Join-Path $src 'big2.bin')))
    $noStop = -not ($r.Log -match '分卷不齐全，停止解压')
    $resOk = $res -and $res.status -eq 'ok'
    Report 'nested_split7z_complete_volumes_continues' ($r.Exited -and $filesOk -and $noStop -and [bool]$resOk) (
        "exited=" + $r.Exited + " ms=" + $r.ElapsedMs + " filesOk=" + $filesOk + " noStop=" + $noStop +
        " status=" + $(if ($res) { $res.status } else { '' }))
} catch { Report 'nested_split7z_complete_volumes_continues' $false $_.Exception.Message }

# ---------- 281-5: complete .zip + .z01 split volumes still extract normally ----------
try {
    $d = Join-Path $OutDir 'splitzip-complete'
    $fixture = New-SplitZipFixture (Join-Path $d 'fx') 'movie' '' $big1 $big2
    $stage = Join-Path $d 'stage'
    $out = Join-Path $d 'out'
    New-Item -ItemType Directory -Path $stage, $out -Force | Out-Null
    Copy-Item -LiteralPath $fixture.Z01 (Join-Path $stage 'movie.z01') -Force
    Copy-Item -LiteralPath $fixture.Zip (Join-Path $stage 'movie.zip') -Force
    New-Zip (Join-Path $stage 'outer.zip') $stage @('movie.z01', 'movie.zip')
    Write-SmartZipIni
    Copy-Item -LiteralPath (Join-Path $stage 'outer.zip') (Join-Path $out 'outer.zip') -Force
    $resPath = Join-Path $d 'result.json'
    $r = Invoke-SmartZip @('x', '--notify=off', '--open-folder=off', "--result=$resPath", (Join-Path $out 'outer.zip')) $out 20
    $res = Read-Result $resPath
    $out1 = Join-Path $out 'big1.bin'
    $out2 = Join-Path $out 'big2.bin'
    $filesOk = (Test-Path -LiteralPath $out1) -and (Test-Path -LiteralPath $out2) -and
        ((Get-Sha256 $out1) -eq (Get-Sha256 $fixture.Big1)) -and
        ((Get-Sha256 $out2) -eq (Get-Sha256 $fixture.Big2))
    $noStop = -not ($r.Log -match '分卷不齐全，停止解压')
    $resOk = $res -and $res.status -eq 'ok'
    Report 'nested_split_zip_complete_volumes_continues' ($r.Exited -and $filesOk -and $noStop -and [bool]$resOk) (
        "exited=" + $r.Exited + " ms=" + $r.ElapsedMs + " filesOk=" + $filesOk + " noStop=" + $noStop +
        " status=" + $(if ($res) { $res.status } else { '' }))
} catch { Report 'nested_split_zip_complete_volumes_continues' $false $_.Exception.Message }

# ---------- 281-6: only .z01 first part is extracted (missing .zip) -> stop clearly ----------
try {
    $d = Join-Path $OutDir 'splitzip-z01-only'
    $fixture = New-SplitZipFixture (Join-Path $d 'fx') 'movie' '' $big1 $big2
    $stage = Join-Path $d 'stage'
    $out = Join-Path $d 'out'
    New-Item -ItemType Directory -Path $stage, $out -Force | Out-Null
    Copy-Item -LiteralPath $fixture.Z01 (Join-Path $stage 'movie.z01') -Force
    New-Zip (Join-Path $stage 'outer.zip') $stage @('movie.z01')
    Write-SmartZipIni '' -DelSource
    Copy-Item -LiteralPath (Join-Path $stage 'outer.zip') (Join-Path $out 'outer.zip') -Force
    $resPath = Join-Path $d 'result.json'
    $r = Invoke-SmartZip @('x', '--notify=off', '--open-folder=off', "--result=$resPath", (Join-Path $out 'outer.zip')) $out 15
    $res = Read-Result $resPath
    $volKept = Test-Path -LiteralPath (Join-Path $out 'movie.z01')
    $sourceKept = Test-Path -LiteralPath (Join-Path $out 'outer.zip')
    $notExtracted = -not (Test-Path -LiteralPath (Join-Path $out 'big1.bin')) -and -not (Test-Path -LiteralPath (Join-Path $out 'big2.bin'))
    $reasonOk = ($r.Log -match '分卷不齐全，停止解压') -and (Test-NoDamageText $r.Log) -and (Test-NoProbeOf $r.Log 'movie.z01')
    $resOk = $res -and $res.status -eq 'partial'
    Report 'nested_split_zip_z01_only_stops' ($r.Exited -and $volKept -and $sourceKept -and $notExtracted -and $reasonOk -and [bool]$resOk) (
        "exited=" + $r.Exited + " ms=" + $r.ElapsedMs + " volKept=" + $volKept + " sourceKept=" + $sourceKept +
        " notExtracted=" + $notExtracted + " reasonOk=" + $reasonOk + " resOk=" + [bool]$resOk)
} catch { Report 'nested_split_zip_z01_only_stops' $false $_.Exception.Message }

# ---------- 281-7: RAR5 volume header without siblings (content-detected) -> stop ----------
try {
    $d = Join-Path $OutDir 'rar-volume-incomplete'
    $stage = Join-Path $d 'stage'
    $out = Join-Path $d 'out'
    New-Item -ItemType Directory -Path $stage, $out -Force | Out-Null
    New-MinimalRar5Volume (Join-Path $stage 'movie.part1.rar')
    New-Zip (Join-Path $stage 'outer.zip') $stage @('movie.part1.rar')
    Write-SmartZipIni '' -DelSource
    Copy-Item -LiteralPath (Join-Path $stage 'outer.zip') (Join-Path $out 'outer.zip') -Force
    $resPath = Join-Path $d 'result.json'
    $r = Invoke-SmartZip @('x', '--notify=off', '--open-folder=off', "--result=$resPath", (Join-Path $out 'outer.zip')) $out 15
    $res = Read-Result $resPath
    $volKept = Test-Path -LiteralPath (Join-Path $out 'movie.part1.rar')
    $sourceKept = Test-Path -LiteralPath (Join-Path $out 'outer.zip')
    $reasonOk = ($r.Log -match '分卷不齐全，停止解压') -and (Test-NoDamageText $r.Log) -and (Test-NoProbeOf $r.Log 'movie.part1.rar')
    $resOk = $res -and $res.status -eq 'partial'
    Report 'nested_rar5_volume_incomplete_stops' ($r.Exited -and $volKept -and $sourceKept -and $reasonOk -and [bool]$resOk) (
        "exited=" + $r.Exited + " ms=" + $r.ElapsedMs + " volKept=" + $volKept + " sourceKept=" + $sourceKept +
        " reasonOk=" + $reasonOk + " resOk=" + [bool]$resOk)
} catch { Report 'nested_rar5_volume_incomplete_stops' $false $_.Exception.Message }

# ---------- 281-8: manual nested zip still extracts normally (regression guard) ----------
try {
    $d = Join-Path $OutDir 'normal-nested'
    $stage = Join-Path $d 'stage'
    $out = Join-Path $d 'out'
    New-Item -ItemType Directory -Path $stage, $out -Force | Out-Null
    Set-Content -LiteralPath (Join-Path $stage 'final.txt') -Value 'normal-281' -Encoding ASCII
    New-Zip (Join-Path $stage 'inner.zip') $stage @('final.txt')
    New-Zip (Join-Path $stage 'outer.zip') $stage @('inner.zip')
    Write-SmartZipIni
    Copy-Item -LiteralPath (Join-Path $stage 'outer.zip') (Join-Path $out 'outer.zip') -Force
    $resPath = Join-Path $d 'result.json'
    $r = Invoke-SmartZip @('x', '--notify=off', '--open-folder=off', "--result=$resPath", (Join-Path $out 'outer.zip')) $out 20
    $res = Read-Result $resPath
    $finalOk = (Test-Path -LiteralPath (Join-Path $out 'final.txt')) -and ((Read-Text (Join-Path $out 'final.txt')).Trim() -eq 'normal-281')
    $innerGone = -not (Test-Path -LiteralPath (Join-Path $out 'inner.zip'))
    $resOk = $res -and $res.status -eq 'ok'
    Report 'nested_normal_zip_still_extracts' ($r.Exited -and $finalOk -and $innerGone -and [bool]$resOk) (
        "exited=" + $r.Exited + " finalOk=" + $finalOk + " innerGone=" + $innerGone +
        " status=" + $(if ($res) { $res.status } else { '' }))
} catch { Report 'nested_normal_zip_still_extracts' $false $_.Exception.Message }

# ---------- 281-9: download watcher records skip/partial-stop instead of damaged error ----------
$wp = $null
try {
    $d = Join-Path $OutDir 'watch-encrypted-nested'
    $watchDir = Join-Path $d 'downloads'
    $stage = Join-Path $d 'stage'
    New-Item -ItemType Directory -Path $watchDir, $stage -Force | Out-Null
    Copy-Item -LiteralPath $split.Zip (Join-Path $stage 'C0745.zip') -Force
    New-Zip (Join-Path $stage 'inner.zip') $stage @('C0745.zip')
    New-EncryptedZip (Join-Path $stage 'outer.zip') $stage $outerPass @('inner.zip')
    $outerName = 'C0745(2)_1219_233355.zip'
    $outerWatch = Join-Path $watchDir $outerName
    Write-WatchIni $watchDir $outerPass
    $wp = Start-Watcher
    Start-Sleep -Milliseconds 800
    Copy-Item -LiteralPath (Join-Path $stage 'outer.zip') $outerWatch -Force
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $recorded = Wait-Until {
        $recs = @(Read-Records (Join-Path $local 'SmartZip\watch-records.txt'))
        return (@($recs | Where-Object { $_.Name -eq $outerName -and $_.Result -ne '处理中' }).Count -gt 0)
    } 25
    $sw.Stop()
    Start-Sleep -Milliseconds 500
    $recs = @(Read-Records (Join-Path $local 'SmartZip\watch-records.txt'))
    $rec = @($recs | Where-Object { $_.Name -eq $outerName }) | Select-Object -Last 1
    $wlog = Read-Text (Join-Path $local 'SmartZip\watch.log')
    $taskLog = Read-Text (Join-Path $ws 'SmartZip.log')
    $stateItem = Read-StateItem (Join-Path $local 'SmartZip\watch-state.txt') $outerWatch
    $recOk = $rec -and $rec.Result -eq '跳过' -and $rec.Reason -match '分卷不齐全，停止解压' -and ($rec.Reason -notmatch '结构损坏|截断')
    $logOk = ($wlog -match '分卷不齐全，停止解压') -and ($wlog -notmatch '结构损坏|截断') -and
        ($taskLog -notmatch '结构损坏或截断') -and (Test-NoProbeOf $taskLog 'C0745.zip')
    $sourceKept = Test-Path -LiteralPath $outerWatch
    $volumeKept = (Test-Path -LiteralPath (Join-Path $watchDir 'C0745.zip')) -and ((Get-Sha256 (Join-Path $watchDir 'C0745.zip')) -eq $splitHash)
    $noInProgress = -not (Test-Path -LiteralPath ($outerWatch + '.解压中'))
    $stateOk = $stateItem -and $stateItem.Status -eq 'failed'
    $notExtracted = -not (Test-Path -LiteralPath (Join-Path $watchDir 'big1.bin')) -and -not (Test-Path -LiteralPath (Join-Path $watchDir 'big2.bin'))
    $fast = $recorded -and ($sw.Elapsed.TotalSeconds -lt 20)
    $recResultAscii = if ($rec -and $rec.Result -eq '跳过') { 'skip' } elseif ($rec) { [int][char]$rec.Result[0] } else { 0 }
    Report 'watch_encrypted_nested_incomplete_volume_records_skip' ($fast -and $recOk -and $logOk -and $sourceKept -and $volumeKept -and $noInProgress -and [bool]$stateOk -and $notExtracted) (
        "recorded=" + $recorded + " sec=" + [Math]::Round($sw.Elapsed.TotalSeconds, 1) +
        " resultCode=" + $recResultAscii +
        " recOk=" + [bool]$recOk + " logOk=" + $logOk + " sourceKept=" + $sourceKept +
        " volumeKept=" + $volumeKept + " noInProgress=" + $noInProgress + " state=" + $(if ($stateItem) { $stateItem.Status } else { '' }))
} catch { Report 'watch_encrypted_nested_incomplete_volume_records_skip' $false $_.Exception.Message }
finally { Stop-ProcessSafe $wp; $wp = $null }

if ($failed -gt 0) { exit 1 }
