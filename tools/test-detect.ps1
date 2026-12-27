# 定向无头验证（item 305）：统一检测模块 ArchiveDetect + 公共 detect 命令，
# 以及原有解压/嵌套/分卷不齐即停/检查/列目录/预检流程回归。
# 仅使用隔离工作区、合成夹具和合成密码；不打开 GUI、不读取真实用户数据。
param(
    [Parameter(Mandatory)][string]$Package,
    [string]$OutDir = ''
)
$ErrorActionPreference = 'Stop'
# 统一隔离 LOCALAPPDATA/TEMP，测试不得写入真实用户预览缓存目录。
. (Join-Path $PSScriptRoot 'isolate-test-env.ps1')
$null = Initialize-TestIsolation -Name 'test-detect'
# 测试夹具删除走永久删除，避免污染真实回收站（产品正常运行时无此变量）。
$env:SMARTZIP_TEST_PERMANENT_DELETE = '1'
$packagePath = (Resolve-Path -LiteralPath $Package).Path
if (!$OutDir) { $OutDir = Join-Path ([IO.Path]::GetTempPath()) ('sz-detect-' + [guid]::NewGuid().ToString('N')) }
$OutDir = [IO.Path]::GetFullPath($OutDir)
if (Test-Path -LiteralPath $OutDir) { Remove-Item -LiteralPath $OutDir -Recurse -Force }
New-Item -ItemType Directory -Path $OutDir -Force | Out-Null
$logLines = New-Object System.Collections.Generic.List[string]
$script:failed = 0
function Log([string]$message) { $logLines.Add($message); Write-Output $message }
function Report([string]$name, [bool]$ok, [string]$detail) {
    $tag = if ($ok) { 'PASS' } else { 'FAIL' }
    Log ("CASE|$name|" + $tag + "|$detail")
    if (!$ok) { $script:failed++ }
}
$env:LOCALAPPDATA = Join-Path $OutDir 'localappdata'
New-Item -ItemType Directory -Path $env:LOCALAPPDATA -Force | Out-Null
$enc = New-Object System.Text.UTF8Encoding($false)
$synthPass = 'SynthPass61'

function New-Workspace([string]$name, [bool]$copyDoc = $true) {
    $ws = Join-Path $OutDir $name
    New-Item -ItemType Directory -Path $ws -Force | Out-Null
    Copy-Item -LiteralPath (Join-Path $packagePath 'SmartZip.exe') (Join-Path $ws 'SmartZip.exe') -Force
    if (Test-Path -LiteralPath (Join-Path $packagePath '7-zip')) {
        Copy-Item -LiteralPath (Join-Path $packagePath '7-zip') (Join-Path $ws '7-zip') -Recurse -Force
    }
    if ($copyDoc -and (Test-Path -LiteralPath (Join-Path $packagePath 'SmartZip-Agent.md'))) {
        Copy-Item -LiteralPath (Join-Path $packagePath 'SmartZip-Agent.md') (Join-Path $ws 'SmartZip-Agent.md') -Force
    }
    $ini = @(
        '[set]',
        ('zipDir=' + (Join-Path $ws '7-zip')),
        'autoUpdate=0', 'resultNotify=0', 'openFolderAfter=0', 'mojibakeFix=0',
        'winrarFallback=0', 'bsdtarFallback=0', 'extractPrecheck=0', 'extractToSameNameFolder=0',
        'delSource=0', 'delWhenHasPass=0', 'autoAddPass=0', 'passDictFile=', 'vaultPath=',
        'copyTo=0', 'copyToDir=', 'targetDir=', 'watchEnabled=0', 'logLevel=0', 'cmdLog=0',
        'embeddedAuto=1', 'partSkip=1'
    ) -join "`r`n"
    [IO.File]::WriteAllText((Join-Path $ws 'SmartZip.ini'), $ini + "`r`n", $enc)
    return [pscustomobject]@{ Dir = $ws; Exe = (Join-Path $ws 'SmartZip.exe'); Sz7 = (Join-Path $ws '7-zip\7z.exe') }
}
function Quote-Arg([string]$value) {
    if ($value -match '[\s"]' -or $value -eq '') { return '"' + ($value -replace '"', '\"') + '"' }
    return $value
}
function Invoke-Cli($ws, [string[]]$arguments, [int]$timeoutMs = 30000) {
    $info = New-Object System.Diagnostics.ProcessStartInfo
    $info.FileName = $ws.Exe
    $info.WorkingDirectory = $ws.Dir
    $info.Arguments = (@($arguments | ForEach-Object { Quote-Arg $_ }) -join ' ')
    $info.UseShellExecute = $false
    $info.CreateNoWindow = $true
    $info.RedirectStandardOutput = $true
    $info.RedirectStandardError = $true
    $info.StandardOutputEncoding = [Text.Encoding]::UTF8
    $info.StandardErrorEncoding = [Text.Encoding]::UTF8
    $process = [Diagnostics.Process]::Start($info)
    $stdoutTask = $process.StandardOutput.ReadToEndAsync()
    $stderrTask = $process.StandardError.ReadToEndAsync()
    $exited = $process.WaitForExit($timeoutMs)
    if (!$exited) {
        try { $process.Kill() } catch { }
        return [pscustomobject]@{ Code = -1; Out = ''; Err = 'TIMEOUT'; TimedOut = $true }
    }
    return [pscustomobject]@{ Code = $process.ExitCode; Out = $stdoutTask.GetAwaiter().GetResult(); Err = $stderrTask.GetAwaiter().GetResult(); TimedOut = $false }
}
function Parse-Json([string]$text) { try { return ($text | ConvertFrom-Json) } catch { return $null } }
function New-FixtureDir([string]$name) { $d = Join-Path $OutDir ('fixtures\' + $name); New-Item -ItemType Directory -Path $d -Force | Out-Null; return $d }
function Make-Files($dir, [hashtable]$files) {
    foreach ($key in $files.Keys) {
        $path = Join-Path $dir $key
        $parent = Split-Path -Parent $path
        if ($parent -and !(Test-Path -LiteralPath $parent)) { New-Item -ItemType Directory -Path $parent -Force | Out-Null }
        [IO.File]::WriteAllText($path, $files[$key], $enc)
    }
}
function Write-BytesFile([string]$path, [byte[]]$bytes) { [IO.File]::WriteAllBytes($path, $bytes) }
function Get-RandomBytes([int]$count, [int]$seed) { $b = New-Object byte[] $count; [Random]::new($seed).NextBytes($b); return ,$b }
function Get-Crc32([byte[]]$data) {
    [uint32]$crc = [uint32]::MaxValue
    for ($i = 0; $i -lt $data.Length; $i++) {
        $crc = [uint32]($crc -bxor [uint32]$data[$i])
        for ($k = 0; $k -lt 8; $k++) {
            if (($crc -band [uint32]1) -ne 0) { $crc = [uint32](($crc -shr 1) -bxor [uint32]3988292384) }
            else { $crc = [uint32]($crc -shr 1) }
        }
    }
    return [uint32]($crc -bxor [uint32]::MaxValue)
}
function Set-U16([byte[]]$b, [int]$o, [int]$v) { [Array]::Copy([BitConverter]::GetBytes([uint16]$v), 0, $b, $o, 2) }
function Set-U32([byte[]]$b, [int]$o, [long]$v) { [Array]::Copy([BitConverter]::GetBytes([uint32]$v), 0, $b, $o, 4) }
function Set-U64([byte[]]$b, [int]$o, [long]$v) { [Array]::Copy([BitConverter]::GetBytes([uint64]$v), 0, $b, $o, 8) }
function Get-U16([byte[]]$b, [int]$o) { return [int][BitConverter]::ToUInt16($b, $o) }
function Get-U32([byte[]]$b, [int]$o) { return [long][BitConverter]::ToUInt32($b, $o) }

# 生成 ZIP64 EOCD（普通 EOCD 字段置满 + ZIP64 EOCD/定位器），可加前导数据/注释。
function New-Zip64Polyglot([string]$plainZip, [string]$dest, [byte[]]$prefix, [int]$commentLen = 0) {
    $b = [IO.File]::ReadAllBytes($plainZip)
    $eocd = $b.Length - 22
    $total = Get-U16 $b ($eocd + 10)
    $cdSize = Get-U32 $b ($eocd + 12)
    $cdOff = Get-U32 $b ($eocd + 16)
    $z64 = New-Object byte[] 56
    Set-U32 $z64 0 0x06064B50; Set-U64 $z64 4 44; Set-U16 $z64 12 45; Set-U16 $z64 14 45
    Set-U32 $z64 16 0; Set-U32 $z64 20 0; Set-U64 $z64 24 $total; Set-U64 $z64 32 $total
    Set-U64 $z64 40 $cdSize; Set-U64 $z64 48 $cdOff
    $loc = New-Object byte[] 20
    Set-U32 $loc 0 0x07064B50; Set-U32 $loc 4 0; Set-U64 $loc 8 ($cdOff + $cdSize); Set-U32 $loc 16 1
    $tail = New-Object byte[] (22 + $commentLen)
    [Array]::Copy($b, $eocd, $tail, 0, 22)
    Set-U16 $tail 4 0xFFFF; Set-U16 $tail 6 0xFFFF; Set-U16 $tail 8 0xFFFF; Set-U16 $tail 10 0xFFFF
    Set-U32 $tail 12 4294967295; Set-U32 $tail 16 4294967295; Set-U16 $tail 20 $commentLen
    $zip = New-Object byte[] ($eocd + 56 + 20 + $tail.Length)
    [Array]::Copy($b, 0, $zip, 0, $eocd)
    [Array]::Copy($z64, 0, $zip, $eocd, 56)
    [Array]::Copy($loc, 0, $zip, $eocd + 56, 20)
    [Array]::Copy($tail, 0, $zip, $eocd + 76, $tail.Length)
    $out = New-Object byte[] ($prefix.Length + $zip.Length)
    [Array]::Copy($prefix, 0, $out, 0, $prefix.Length)
    [Array]::Copy($zip, 0, $out, $prefix.Length, $zip.Length)
    [IO.File]::WriteAllBytes($dest, $out)
    return [pscustomobject]@{ ZipStart = $prefix.Length; End = $prefix.Length + $zip.Length }
}

# 由普通 ZIP 切成真实两卷 ZIP（.z01 + .zip 末卷，EOCD 磁盘号=1）。
function New-SplitZipFixture([string]$dir, [string]$baseName, [byte[]]$big1, [byte[]]$big2) {
    New-Item -ItemType Directory -Path $dir -Force | Out-Null
    $src = Join-Path $dir 'src'; New-Item -ItemType Directory -Path $src -Force | Out-Null
    [IO.File]::WriteAllBytes((Join-Path $src 'big1.bin'), $big1)
    [IO.File]::WriteAllBytes((Join-Path $src 'big2.bin'), $big2)
    $normal = Join-Path $dir ($baseName + '-normal.zip')
    & $ws.Sz7 a -tzip -mx=0 $normal (Join-Path $src 'big1.bin') (Join-Path $src 'big2.bin') | Out-Null
    if ($LASTEXITCODE -ne 0) { throw '创建分卷夹具失败' }
    $data = [IO.File]::ReadAllBytes($normal)
    $eocd = -1
    for ($i = $data.Length - 22; $i -ge 0; $i--) {
        if ($data[$i] -eq 0x50 -and $data[$i + 1] -eq 0x4B -and $data[$i + 2] -eq 0x05 -and $data[$i + 3] -eq 0x06) {
            $cl = Get-U16 $data ($i + 20)
            if ($i + 22 + $cl -le $data.Length) { $eocd = $i; break }
        }
    }
    if ($eocd -lt 0) { throw '普通 ZIP 无 EOCD' }
    $total = Get-U16 $data ($eocd + 10); $cdSize = Get-U32 $data ($eocd + 12); $cdOff = Get-U32 $data ($eocd + 16)
    $entries = @(); $p = [int]$cdOff
    for ($n = 0; $n -lt $total; $n++) {
        $nlen = Get-U16 $data ($p + 28); $elen = Get-U16 $data ($p + 30); $clen = Get-U16 $data ($p + 32)
        $lo = Get-U32 $data ($p + 42)
        $entries += [pscustomobject]@{ Pos = $p; Lo = [int]$lo }
        $p += 46 + $nlen + $elen + $clen
    }
    if ($entries.Count -lt 2) { throw '分卷夹具需要两个条目' }
    $firstLo = $entries[0].Lo; $secondLo = $entries[1].Lo
    $lnlen = Get-U16 $data ($firstLo + 26); $lelen = Get-U16 $data ($firstLo + 28)
    $dataStart = $firstLo + 30 + $lnlen + $lelen
    $mid = $dataStart + [int][Math]::Floor(($secondLo - $dataStart) / 2)
    $newCd = New-Object byte[] ([int]$cdSize)
    [Array]::Copy($data, [int]$cdOff, $newCd, 0, [int]$cdSize)
    foreach ($e in $entries) {
        if ($e.Lo -lt $mid) { $disk = 0; $off = $e.Lo } else { $disk = 1; $off = $e.Lo - $mid }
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
    Set-U16 $part2 ($eo + 4) 1; Set-U16 $part2 ($eo + 6) 1
    Set-U16 $part2 ($eo + 8) $total; Set-U16 $part2 ($eo + 10) $total
    Set-U32 $part2 ($eo + 12) ([int]$cdSize); Set-U32 $part2 ($eo + 16) $dataLen; Set-U16 $part2 ($eo + 20) 0
    $z01 = Join-Path $dir ($baseName + '.z01'); $zip = Join-Path $dir ($baseName + '.zip')
    [IO.File]::WriteAllBytes($z01, $part1); [IO.File]::WriteAllBytes($zip, $part2)
    return [pscustomobject]@{ Zip = $zip; Z01 = $z01; Big1 = (Join-Path $src 'big1.bin'); Big2 = (Join-Path $src 'big2.bin') }
}

try {
    $ws = New-Workspace 'ws-detect'
    $fx = New-FixtureDir 'main'
    $null = New-Item -ItemType Directory -Path (Join-Path $fx 'src\docs') -Force
    Make-Files (Join-Path $fx 'src') @{ 'docs\a.txt' = 'alpha-305'; 'docs\b.txt' = 'beta-305' }
    & $ws.Sz7 a -tzip (Join-Path $fx 'plain.zip') (Join-Path $fx 'src\docs') | Out-Null
    Copy-Item (Join-Path $fx 'plain.zip') (Join-Path $fx 'disguised.mp4') -Force
    Make-Files $fx @{ 'fake.zip' = 'not an archive'; 'plain.txt' = 'hello-detect-305' }
    $zipBytes = [IO.File]::ReadAllBytes((Join-Path $fx 'plain.zip'))
    $prefix = Get-RandomBytes 4096 7
    $movieStream = [IO.File]::Open((Join-Path $fx 'movie.mp4'), [IO.FileMode]::Create)
    try { $movieStream.Write($prefix, 0, $prefix.Length); $movieStream.Write($zipBytes, 0, $zipBytes.Length) } finally { $movieStream.Dispose() }
    $bigPrefix = Get-RandomBytes (2500 * 1024) 8
    $bigTail = Get-RandomBytes (200 * 1024) 9
    $bigStream = [IO.File]::Open((Join-Path $fx 'bigoffset.mp4'), [IO.FileMode]::Create)
    try { $bigStream.Write($bigPrefix, 0, $bigPrefix.Length); $bigStream.Write($zipBytes, 0, $zipBytes.Length); $bigStream.Write($bigTail, 0, $bigTail.Length) } finally { $bigStream.Dispose() }
    # 嵌套压缩包
    $null = New-Item -ItemType Directory -Path (Join-Path $fx 'nest') -Force
    Copy-Item (Join-Path $fx 'plain.zip') (Join-Path $fx 'nest\inner.zip') -Force
    Make-Files (Join-Path $fx 'nest') @{ 'readme.txt' = 'outer-readme-305' }
    & $ws.Sz7 a -tzip (Join-Path $fx 'nest\outer.zip') (Join-Path $fx 'nest\inner.zip') (Join-Path $fx 'nest\readme.txt') | Out-Null
    # 分卷组：完整/缺中间卷/仅第一卷/空卷
    $bigVol = Get-RandomBytes (512 * 1024) 10
    $null = New-Item -ItemType Directory -Path (Join-Path $fx 'split') -Force
    Write-BytesFile (Join-Path $fx 'split\big.bin') $bigVol
    & $ws.Sz7 a -tzip -v100k (Join-Path $fx 'split\split.zip') (Join-Path $fx 'split\big.bin') | Out-Null
    $splitFiles = @(Get-ChildItem (Join-Path $fx 'split') -Filter 'split.zip.*' | Sort-Object Name)
    $null = New-Item -ItemType Directory -Path (Join-Path $fx 'gap') -Force
    foreach ($f in $splitFiles) { if ($f.Name -ne 'split.zip.003') { Copy-Item $f.FullName (Join-Path $fx ('gap\' + $f.Name.Replace('split.zip', 'gap.zip'))) -Force } }
    $null = New-Item -ItemType Directory -Path (Join-Path $fx 'onlyfirst') -Force
    Copy-Item $splitFiles[0].FullName (Join-Path $fx 'onlyfirst\onlyfirst.zip.001') -Force
    $null = New-Item -ItemType Directory -Path (Join-Path $fx 'zero') -Force
    foreach ($f in $splitFiles) { Copy-Item $f.FullName (Join-Path $fx ('zero\' + $f.Name.Replace('split.zip', 'zero.zip'))) -Force }
    [IO.File]::WriteAllBytes((Join-Path $fx 'zero\zero.zip.002'), (New-Object byte[] 0))
    # 加密 7z（头加密）
    Make-Files $fx @{ 'secret.txt' = 'secret-305' }
    & $ws.Sz7 a -t7z -mhe=on "-p$synthPass" (Join-Path $fx 'secret.7z') (Join-Path $fx 'secret.txt') | Out-Null
    # 乱码文件名 zip（字面 mojibake 名称）
    $null = New-Item -ItemType Directory -Path (Join-Path $fx 'moji') -Force
    [IO.File]::WriteAllText((Join-Path $fx 'moji\涓枃.txt'), 'cn', $enc)
    & $ws.Sz7 a -tzip (Join-Path $fx 'garbled.zip') (Join-Path $fx 'moji\涓枃.txt') | Out-Null
    # 21MB 随机文件用于触发内部 >20MB 预检路径（压缩包本身也需 >=20MB）
    $big21 = Get-RandomBytes (21 * 1024 * 1024) 11
    $bigZipPath = Join-Path $fx 'big21.zip'
    Write-BytesFile (Join-Path $fx 'big21.bin') $big21
    & $ws.Sz7 a -tzip $bigZipPath (Join-Path $fx 'big21.bin') | Out-Null

    # ---- 真实素材测试问题 P1-P5 合成夹具 ----
    # P1：空目录、普通目录（不含/含压缩包）
    $emptyDir = Join-Path $fx 'dir-empty'; $null = New-Item -ItemType Directory -Path $emptyDir -Force
    $plainDir = Join-Path $fx 'dir-plain'; $null = New-Item -ItemType Directory -Path $plainDir -Force
    Make-Files $plainDir @{ 'note.txt' = 'folder-note-328' }
    $dirWithZip = Join-Path $fx 'dir-with-zip'; $null = New-Item -ItemType Directory -Path $dirWithZip -Force
    Copy-Item (Join-Path $fx 'plain.zip') (Join-Path $dirWithZip 'inside.zip') -Force
    # P2 / P5：MP4 + 尾部 ZIP64（EOCD32 字段置满、带注释），以及小文本 ZIP64 对照
    $z64Prefix = Get-RandomBytes (128 * 1024) 41
    [Array]::Copy([byte[]](0, 0, 0, 0x18, 0x66, 0x74, 0x79, 0x70, 0x69, 0x73, 0x6F, 0x6D), 0, $z64Prefix, 0, 12)
    Make-Files $fx @{ 'z64src\p64.bin' = 'zip64-payload-328' }
    $z64BaseZip = Join-Path $fx 'z64base.zip'
    Push-Location -LiteralPath (Join-Path $fx 'z64src')
    try { & $ws.Sz7 a -tzip -mx=0 $z64BaseZip 'p64.bin' | Out-Null } finally { Pop-Location }
    $z64Info = New-Zip64Polyglot $z64BaseZip (Join-Path $fx 'mp4_zip64.zip') $z64Prefix 24
    $z64Plain = New-Zip64Polyglot $z64BaseZip (Join-Path $fx 'plain64.zip') ([byte[]]::new(0)) 0
    # P3：真实两卷 ZIP，对齐命名 / 浏览器重命名 (01)、(1) / 仅主卷
    $bigVol1 = Get-RandomBytes (256 * 1024) 42
    $bigVol2 = Get-RandomBytes (64 * 1024) 43
    $splitBase = New-SplitZipFixture (Join-Path $fx 'splitbase') 'movie' $bigVol1 $bigVol2
    $splitAlign = Join-Path $fx 'split-align'; $null = New-Item -ItemType Directory -Path $splitAlign -Force
    Copy-Item $splitBase.Zip (Join-Path $splitAlign 'aligned.zip') -Force
    Copy-Item $splitBase.Z01 (Join-Path $splitAlign 'aligned.z01') -Force
    $splitBrowser = Join-Path $fx 'split-browser'; $null = New-Item -ItemType Directory -Path $splitBrowser -Force
    Copy-Item $splitBase.Zip (Join-Path $splitBrowser 'name(01).zip') -Force
    Copy-Item $splitBase.Z01 (Join-Path $splitBrowser 'name.z01') -Force
    $splitBrowser1 = Join-Path $fx 'split-browser1'; $null = New-Item -ItemType Directory -Path $splitBrowser1 -Force
    Copy-Item $splitBase.Zip (Join-Path $splitBrowser1 'clip (1).zip') -Force
    Copy-Item $splitBase.Z01 (Join-Path $splitBrowser1 'clip.z01') -Force
    $splitOnlyAligned = Join-Path $fx 'split-only-aligned'; $null = New-Item -ItemType Directory -Path $splitOnlyAligned -Force
    Copy-Item $splitBase.Zip (Join-Path $splitOnlyAligned 'aligned.zip') -Force
    $splitOnlyBrowser = Join-Path $fx 'split-only-browser'; $null = New-Item -ItemType Directory -Path $splitOnlyBrowser -Force
    Copy-Item $splitBase.Zip (Join-Path $splitOnlyBrowser 'name(01).zip') -Force
    # 4.15.56 O1：孤儿/损坏分卷快速拒绝夹具（PK\x07\x08 数据描述符/未知头 + 32MB 填充，
    # 旧实现会走整文件内嵌扫描；真实 4GB 孤儿 .z01 约 60 秒）。填充避免意外构成合法压缩包头。
    $emptySplitDir = Join-Path $fx 'split-orphan-isolated'; $null = New-Item -ItemType Directory -Path $emptySplitDir -Force
    $nearMainDir = Join-Path $fx 'split-orphan-near-main'; $null = New-Item -ItemType Directory -Path $nearMainDir -Force
    $badSplitDir = Join-Path $fx 'split-damaged'; $null = New-Item -ItemType Directory -Path $badSplitDir -Force
    $fillBlock = New-Object byte[] (1024 * 1024)
    for ($i = 0; $i -lt $fillBlock.Length; $i += 8) {
        [Array]::Copy([byte[]](0x50, 0x4B, 0x07, 0x08, 0x50, 0x31, 0x32, 0x33), 0, $fillBlock, $i, 8)
    }
    function New-DamagedSplitFile([string]$path, [byte[]]$prefix, [int]$totalBytes) {
        $fs = [IO.File]::Open($path, [IO.FileMode]::Create)
        try {
            $fs.Write($prefix, 0, $prefix.Length)
            $written = $prefix.Length
            while ($written -lt $totalBytes) {
                $want = [Math]::Min($fillBlock.Length, $totalBytes - $written)
                $fs.Write($fillBlock, 0, $want)
                $written += $want
            }
        } finally { $fs.Dispose() }
    }
    $pk0708 = [byte[]](0x50, 0x4B, 0x07, 0x08)
    $unknownHead = [byte[]](0x00, 0x11, 0x22, 0x33, 0x44, 0x55, 0x66, 0x77)
    $nearMainPrefix = New-Object byte[] (4 + [Math]::Min($zipBytes.Length, 64))
    [Array]::Copy($pk0708, 0, $nearMainPrefix, 0, 4)
    [Array]::Copy($zipBytes, 0, $nearMainPrefix, 4, [Math]::Min($zipBytes.Length, 64))
    $nearMainZip = Join-Path $nearMainDir 'solo.zip'; Copy-Item (Join-Path $fx 'plain.zip') $nearMainZip -Force
    $nearMainZ01 = Join-Path $nearMainDir 'solo.z01'; New-DamagedSplitFile $nearMainZ01 $nearMainPrefix (32 * 1024 * 1024)
    $orphanIsoZ01 = Join-Path $emptySplitDir 'orphan.z01'; New-DamagedSplitFile $orphanIsoZ01 $pk0708 (32 * 1024 * 1024)
    $badZ01 = Join-Path $badSplitDir 'badhead.z01'; New-DamagedSplitFile $badZ01 $unknownHead (32 * 1024 * 1024)
    $badPartRar = Join-Path $badSplitDir 'broken.part01.rar'; New-DamagedSplitFile $badPartRar $unknownHead (32 * 1024 * 1024)
    $badNumeric = Join-Path $badSplitDir 'broken.7z.001'; New-DamagedSplitFile $badNumeric $unknownHead (32 * 1024 * 1024)
    $renamedCompleteZ01 = Join-Path $emptySplitDir 'complete-renamed.z01'; Copy-Item (Join-Path $fx 'plain.zip') $renamedCompleteZ01 -Force
    # P4：最小原生 RAR5 头加密（-hp）夹具：标记 + CRC32 头 + 类型 4 头，无真实数据。
    $rar5Body = New-Object byte[] 34
    $rar5Body[0] = 33; $rar5Body[1] = 4; $rar5Body[2] = 0
    $rar5Crc = Get-Crc32 $rar5Body
    $rar5Hp = New-Object byte[] 46
    [Array]::Copy([byte[]](0x52, 0x61, 0x72, 0x21, 0x1A, 0x07, 0x01, 0x00), 0, $rar5Hp, 0, 8)
    [Array]::Copy([BitConverter]::GetBytes([uint32]$rar5Crc), 0, $rar5Hp, 8, 4)
    [Array]::Copy($rar5Body, 0, $rar5Hp, 12, $rar5Body.Length)
    $rar5Path = Join-Path $fx 'native_hp.rar'; Write-BytesFile $rar5Path $rar5Hp
    $rar5R32 = Join-Path $fx 'native_hp.r32'; Write-BytesFile $rar5R32 $rar5Hp
    # P4 大文件快路径：64MB 前导 + 尾部 ZIP，detect 不应整文件扫描
    $largePath = Join-Path $fx 'large_mp4_zip.mp4'
    # item329：.assets 数据文件里仅有魔数/截断头不算内嵌包；真实内藏 ZIP 仍要识别
    $assetFake = Get-RandomBytes 300000 44
    [Array]::Copy([byte[]](0x50, 0x4B, 0x03, 0x04), 0, $assetFake, 1024, 4)
    [Array]::Copy([byte[]](0x52, 0x61, 0x72, 0x21, 0x1A, 0x07, 0x01, 0x00), 0, $assetFake, 4096, 8)
    [Array]::Copy([byte[]](0x37, 0x7A, 0xBC, 0xAF, 0x27, 0x1C), 0, $assetFake, 8192, 6)
    $assetFakePath = Join-Path $fx 'fake_magic.assets'
    Write-BytesFile $assetFakePath $assetFake
    $assetPrefix = Get-RandomBytes 110000 45
    $assetRealPath = Join-Path $fx 'real_embedded.assets'
    $assetRealStream = [IO.File]::Open($assetRealPath, [IO.FileMode]::Create)
    try { $assetRealStream.Write($assetPrefix, 0, $assetPrefix.Length); $assetRealStream.Write($zipBytes, 0, $zipBytes.Length) } finally { $assetRealStream.Dispose() }
    $lfs = [IO.File]::Open($largePath, [IO.FileMode]::Create, [IO.FileAccess]::ReadWrite)
    try {
        $lfs.SetLength(64 * 1024 * 1024)
        $lfs.Write($z64Prefix, 0, [Math]::Min(12, $z64Prefix.Length))
        $z64Bytes = [IO.File]::ReadAllBytes((Join-Path $fx 'plain64.zip'))
        $null = $lfs.Seek(-$z64Bytes.Length, [IO.SeekOrigin]::End)
        $lfs.Write($z64Bytes, 0, $z64Bytes.Length)
    } finally { $lfs.Dispose() }

    # ---------- 1) 文档覆盖 ----------
    $docPath = Join-Path $packagePath 'SmartZip-Agent.md'
    $doc = if (Test-Path -LiteralPath $docPath) { [IO.File]::ReadAllText($docPath, [Text.Encoding]::UTF8) } else { '' }
    $docTokens = @('4.15', 'SmartZip.exe detect', '--verify=on', '--encoding=on', '--precheck=on', '--precheck-dir=',
        '--deep=on', 'expectedVolumes', 'skipped-volume', 'extensionMismatch', 'items[]', 'nested.entries', 'verify', 'encoding', 'precheck')
    $missingDoc = @($docTokens | Where-Object { $doc.IndexOf($_, [StringComparison]::Ordinal) -lt 0 })
    Report 'doc_covers_detect_command_and_schema' ($doc.Length -gt 10000 -and $missingDoc.Count -eq 0) (
        "length=$($doc.Length) missing=[" + ($missingDoc -join ',') + "]")

    # ---------- 2) info 命令 ----------
    $r = Invoke-Cli $ws @('info')
    $info = Parse-Json $r.Out
    $infoOk = $r.Code -eq 0 -and $info -and $info.version -match '^4\.15\.\d+$' -and [int]$info.build -ge 121 -and $info.commands -contains 'detect' -and $info.headlessCommands -contains 'detect'
    Report 'info_lists_detect' ([bool]$infoOk) ("code=$($r.Code) build=$($info.build) commands=" + (($info.commands) -join ','))

    # ---------- 3) detect 核心：真实格式/改错后缀/普通文件/内嵌隐藏包 ----------
    $r = Invoke-Cli $ws @('detect', (Join-Path $fx 'plain.zip'), (Join-Path $fx 'disguised.mp4'), (Join-Path $fx 'fake.zip'),
        (Join-Path $fx 'plain.txt'), (Join-Path $fx 'movie.mp4'), (Join-Path $fx 'bigoffset.mp4'))
    $det = Parse-Json $r.Out
    $plain = $det.items[0]; $dis = $det.items[1]; $fake = $det.items[2]; $txt = $det.items[3]; $movie = $det.items[4]; $bigOff = $det.items[5]
    $coreOk = $r.Code -eq 0 -and $det.status -eq 'ok' -and $det.items.Count -eq 6 -and
        $plain.isArchive -eq $true -and $plain.format -eq 'ZIP' -and $plain.extensionLooksArchive -eq $true -and $plain.extensionMismatch -eq $false -and
        $plain.split.isVolume -eq $false -and $null -eq $plain.split.complete -and $null -eq $plain.split.expectedVolumes -and
        $plain.embedded.found -eq $false -and $plain.status -eq 'ok' -and
        $dis.isArchive -eq $true -and $dis.format -eq 'ZIP' -and $dis.extensionLooksArchive -eq $false -and $dis.extensionMismatch -eq $true -and $dis.renamed -eq $true -and $dis.fakeExtension -eq $false -and
        $fake.isArchive -eq $false -and $fake.format -eq '' -and $fake.extensionLooksArchive -eq $true -and $fake.extensionMismatch -eq $true -and $fake.fakeExtension -eq $true -and $fake.renamed -eq $false -and
        $txt.isArchive -eq $false -and $txt.format -eq '' -and $txt.extensionMismatch -eq $false -and $txt.embedded.found -eq $false -and $txt.status -eq 'ok' -and
        $movie.isArchive -eq $true -and $movie.format -eq 'ZIP' -and $movie.extensionMismatch -eq $true -and $movie.renamed -eq $true -and
        $movie.embedded.found -eq $true -and $movie.embedded.format -eq 'ZIP' -and $movie.embedded.offset -eq 4096 -and
        $movie.embedded.end -eq (4096 + $zipBytes.Length) -and $movie.embedded.endKnown -eq $true -and
        $bigOff.isArchive -eq $false -and $bigOff.embedded.found -eq $true -and $bigOff.embedded.format -eq 'ZIP' -and
        $bigOff.embedded.offset -eq (2500 * 1024) -and $bigOff.embedded.end -eq ((2500 * 1024) + $zipBytes.Length) -and
        $bigOff.status -eq 'ok'
    Report 'detect_core_formats_suffix_and_embedded' ([bool]$coreOk) (
        "code=$($r.Code) status=$($det.status) items=$($det.items.Count) plain=$($plain.isArchive)/$($plain.format) disguised=$($dis.renamed)/$($dis.extensionMismatch) fake=$($fake.fakeExtension) movie=off$($movie.embedded.offset)/end$($movie.embedded.end) bigoff=arch$($bigOff.isArchive)/found$($bigOff.embedded.found)/off$($bigOff.embedded.offset)")

    # ---------- 4) detect 分卷组：完整/缺卷/仅首卷/空卷/后续卷归一 ----------
    $r = Invoke-Cli $ws @('detect', (Join-Path $fx 'split\split.zip.001'), (Join-Path $fx 'split\split.zip.003'),
        (Join-Path $fx 'gap\gap.zip.001'), (Join-Path $fx 'onlyfirst\onlyfirst.zip.001'), (Join-Path $fx 'zero\zero.zip.001'))
    $sp = Parse-Json $r.Out
    $s0 = $sp.items[0]; $s2 = $sp.items[1]; $sg = $sp.items[2]; $so = $sp.items[3]; $sz = $sp.items[4]
    $splitOk = $r.Code -eq 1 -and $sp.status -eq 'partial' -and $sp.items.Count -eq 5 -and
        $s0.status -eq 'ok' -and $s0.split.isVolume -eq $true -and $s0.split.complete -eq $true -and $s0.split.kind -eq 'numeric' -and
        $s0.split.presentVolumes -eq 6 -and $s0.split.expectedVolumes -eq 6 -and $s0.split.missing.Count -eq 0 -and
        $s0.embedded.failure -eq 'skipped-volume' -and
        $s2.status -eq 'ok' -and $s2.split.complete -eq $true -and $s2.split.presentVolumes -eq 6 -and $s2.split.expectedVolumes -eq 6 -and
        $s2.split.first -eq (Join-Path $fx 'split\split.zip.001') -and
        $sg.status -eq 'partial' -and $sg.split.complete -eq $false -and $sg.split.presentVolumes -eq 5 -and $sg.split.expectedVolumes -eq 6 -and
        ($sg.split.missing -contains 'gap.zip.003') -and $sg.errors.Count -ge 1 -and $sg.reason -match '缺少' -and
        $so.status -eq 'partial' -and $so.split.complete -eq $false -and $so.split.presentVolumes -eq 1 -and $null -eq $so.split.expectedVolumes -and
        $so.reason -match '分卷不齐全' -and
        $sz.status -eq 'partial' -and $sz.split.complete -eq $false -and $sz.split.zero.Count -ge 1 -and $sz.reason -match '分卷为空'
    Report 'detect_split_complete_missing_onlyfirst_zero' ([bool]$splitOk) (
        "code=$($r.Code) status=$($sp.status) complete=$($s0.split.complete)/$($s0.split.expectedVolumes) laterVol=$($s2.split.complete)/$($s2.split.first) gap=$($sg.status)/$($sg.split.missing -join ',')/$($sg.split.expectedVolumes) onlyfirst=$($so.status)/exp$($so.split.expectedVolumes) zero=$($sz.status)/$($sz.reason)")

    # ---------- 5) detect 批量 + --result + 错误退出码 ----------
    $batchRes = Join-Path $OutDir 'detect-batch.json'
    $r = Invoke-Cli $ws @('detect', "--result=$batchRes", (Join-Path $fx 'plain.zip'), (Join-Path $fx 'disguised.mp4'),
        (Join-Path $fx 'fake.zip'), (Join-Path $fx 'plain.txt'), (Join-Path $fx 'movie.mp4'), (Join-Path $fx 'split\split.zip.001'))
    $batch = Parse-Json $r.Out
    $batchFile = if (Test-Path -LiteralPath $batchRes) { Parse-Json ([IO.File]::ReadAllText($batchRes, [Text.Encoding]::UTF8)) } else { $null }
    $batchOk = $r.Code -eq 0 -and $batch -and $batchFile -and $batch.status -eq 'ok' -and $batch.items.Count -eq 6 -and
        $batch.items[0].name -eq 'plain.zip' -and $batch.items[5].name -eq 'split.zip.001' -and
        $batch.items[1].renamed -eq $true -and $batchFile.items.Count -eq 6 -and $batchFile.items[4].embedded.offset -eq 4096
    $blocked = Join-Path $fx 'gap.zip.001'
    $rMissing = Invoke-Cli $ws @('detect', (Join-Path $OutDir 'no-such.zip'))
    $rBadOpt = Invoke-Cli $ws @('detect', '--bad=1', (Join-Path $fx 'plain.zip'))
    $rBadDir = Invoke-Cli $ws @('detect', '--precheck=on', ('--precheck-dir=' + (Join-Path $OutDir 'no-dir')), (Join-Path $fx 'plain.zip'))
    $rExist = Invoke-Cli $ws @('detect', "--result=$batchRes", (Join-Path $fx 'plain.zip'))
    $denyDir = Join-Path $OutDir 'deny-write'
    $null = New-Item -ItemType Directory -Path $denyDir -Force
    $rWriteFail = $null
    try {
        & icacls $denyDir /deny "$($env:USERNAME):(OI)(CI)(W)" | Out-Null
        $denyResult = Join-Path $denyDir 'blocked.json'
        $rWriteFail = Invoke-Cli $ws @('detect', "--result=$denyResult", (Join-Path $fx 'plain.zip'))
    } finally {
        & icacls $denyDir /remove:d "$($env:USERNAME)" | Out-Null
        Remove-Item -LiteralPath $denyDir -Recurse -Force -ErrorAction SilentlyContinue
    }
    $errorsOk = $rMissing.Code -eq 2 -and $rMissing.Err.Contains('输入路径不存在') -and
        $rBadOpt.Code -eq 2 -and $rBadOpt.Err.Contains('无效的命令参数') -and
        $rBadDir.Code -eq 2 -and $rBadDir.Err.Contains('--precheck-dir') -and
        $rExist.Code -eq 2 -and $rExist.Err.Contains('--result') -and
        $rWriteFail.Code -eq 3 -and $rWriteFail.Err.Contains('无法写入结果文件')
    Report 'detect_batch_result_and_exit_codes' ([bool]($batchOk -and $errorsOk)) (
        "batch=$batchOk missing=$($rMissing.Code) badOpt=$($rBadOpt.Code) badDir=$($rBadDir.Code) exists=$($rExist.Code) writeFail=$($rWriteFail.Code)/[" + $rWriteFail.Err.Trim() + "]")

    # ---------- 6) detect 可选检查：--verify / --encoding / --deep / --precheck ----------
    $rV = Invoke-Cli $ws @('detect', '--verify=on', (Join-Path $fx 'plain.zip'), (Join-Path $fx 'secret.7z'), (Join-Path $fx 'gap\gap.zip.001'))
    $dv = Parse-Json $rV.Out
    $vPlain = $dv.items[0]; $vSec = $dv.items[1]; $vGap = $dv.items[2]
    $verifyOk = $rV.Code -eq 1 -and $vPlain.status -eq 'ok' -and $vPlain.verify.ok -eq $true -and
        $vSec.status -eq 'partial' -and $vSec.verify.ok -eq $false -and $vSec.verify.encrypted -eq $true -and $vSec.verify.reason -match '加密|密码' -and $vSec.errors.Count -ge 1 -and
        $vGap.status -eq 'partial' -and $vGap.verify.ok -eq $false -and $vGap.verify.reason -match '缺少分卷'
    $rV2 = Invoke-Cli $ws @('detect', '--verify=on', "--password=$synthPass", (Join-Path $fx 'secret.7z'))
    $dv2 = Parse-Json $rV2.Out
    $verifyPwOk = $rV2.Code -eq 0 -and $dv2.items[0].status -eq 'ok' -and $dv2.items[0].verify.ok -eq $true -and $dv2.items[0].verify.encrypted -eq $false
    $rE = Invoke-Cli $ws @('detect', '--encoding=on', (Join-Path $fx 'plain.zip'), (Join-Path $fx 'garbled.zip'), (Join-Path $fx 'secret.7z'))
    $de = Parse-Json $rE.Out
    $ePlain = $de.items[0]; $eGarbled = $de.items[1]; $eSec = $de.items[2]
    $encodingOk = $rE.Code -eq 0 -and $ePlain.encoding.readable -eq $true -and $ePlain.encoding.garbled -eq $false -and
        $eGarbled.encoding.readable -eq $true -and $eGarbled.encoding.garbled -eq $true -and $eGarbled.encoding.reason -match '乱码' -and
        $eSec.encoding.checked -eq $true -and $eSec.encoding.readable -eq $false -and $eSec.encoding.reason -match '加密|密码'
    $rE2 = Invoke-Cli $ws @('detect', '--encoding=on', '--deep=on', "--password=$synthPass", (Join-Path $fx 'secret.7z'))
    $de2 = Parse-Json $rE2.Out
    $encodingPwOk = $rE2.Code -eq 0 -and $de2.items[0].encoding.readable -eq $true -and $de2.items[0].encoding.encrypted -eq $true -and
        $de2.items[0].encoding.entries -eq 1 -and $de2.items[0].nested.readable -eq $true
    $rE3 = Invoke-Cli $ws @('detect', '--encoding=on', '--code-page=936', (Join-Path $fx 'plain.zip'))
    $de3 = Parse-Json $rE3.Out
    $codePageOk = $rE3.Code -eq 0 -and $de3.items[0].encoding.readable -eq $true -and $de3.items[0].encoding.codePage -eq '936' -and
        $de3.items[0].encoding.garbled -eq $false
    $rD = Invoke-Cli $ws @('detect', '--deep=on', (Join-Path $fx 'nest\outer.zip'), (Join-Path $fx 'plain.zip'))
    $dd = Parse-Json $rD.Out
    $nestedOk = $rD.Code -eq 0 -and $dd.items[0].nested.readable -eq $true -and $dd.items[0].nested.count -eq 1 -and
        $dd.items[0].nested.entries[0].path -eq 'inner.zip' -and $dd.items[0].nested.entries[0].formatHint -eq 'ZIP' -and
        $dd.items[0].nested.entries[0].size -eq $zipBytes.Length -and $dd.items[1].nested.count -eq 0
    $preDir = Join-Path $fx 'pretarget'
    $null = New-Item -ItemType Directory -Path (Join-Path $preDir 'docs') -Force
    $rP = Invoke-Cli $ws @('detect', '--precheck=on', "--precheck-dir=$preDir", (Join-Path $fx 'plain.zip'))
    $dp = Parse-Json $rP.Out
    $p0 = $dp.items[0]
    $precheckOk = $rP.Code -eq 0 -and $p0.precheck.checked -eq $true -and $p0.precheck.enough -eq $true -and
        $p0.precheck.needBytes -gt 0 -and $p0.precheck.conflicts -ge 1 -and $p0.precheck.targetDir -eq $preDir -and
        $p0.precheck.targetFreeBytes -gt 0 -and $p0.precheck.tempFreeBytes -gt 0 -and $p0.precheck.tempDir.Length -gt 0
    Report 'detect_verify_encoding_deep_precheck' ([bool]($verifyOk -and $verifyPwOk -and $encodingOk -and $encodingPwOk -and $codePageOk -and $nestedOk -and $precheckOk)) (
        "verify=$($rV.Code)/plain$($vPlain.verify.ok)/secret$($vSec.verify.ok)/gap$($vGap.verify.reason) verifyPw=$($rV2.Code)/$($dv2.items[0].verify.ok) " +
        "encoding=$($rE.Code)/garbled$($eGarbled.encoding.garbled)/lock$($eSec.encoding.readable) encodingPw=$encodingPwOk codePage=$codePageOk deep=$nestedOk precheck=$($p0.precheck.checked)/$($p0.precheck.enough)/conflicts$($p0.precheck.conflicts)")

    # ---------- 7) detect --password 不落盘/不写任务日志 ----------
    $wsClean = New-Workspace 'ws-clean'
    $null = Invoke-Cli $wsClean @('info')
    $iniClean = Join-Path $wsClean.Dir 'SmartZip.ini'
    $iniLinesBefore = @(Get-Content -LiteralPath $iniClean -Encoding UTF8 | Where-Object { $_.Trim() -ne '' })
    $filesBefore = @(Get-ChildItem -LiteralPath $wsClean.Dir -File | ForEach-Object { $_.Name })
    $cleanRes = Join-Path $OutDir 'detect-clean.json'
    $rC = Invoke-Cli $wsClean @('detect', '--verify=on', '--encoding=on', '--deep=on', '--precheck=on', "--password=$synthPass",
        "--result=$cleanRes", (Join-Path $fx 'secret.7z'))
    $dc = Parse-Json $rC.Out
    $iniLinesAfter = @(Get-Content -LiteralPath $iniClean -Encoding UTF8 | Where-Object { $_.Trim() -ne '' })
    $diffIni = @(Compare-Object $iniLinesBefore $iniLinesAfter)
    $newFiles = @(Get-ChildItem -LiteralPath $wsClean.Dir -File | ForEach-Object { $_.Name } | Where-Object { $_ -notin $filesBefore })
    $cleanOk = $rC.Code -eq 0 -and $dc.status -eq 'ok' -and $dc.items[0].verify.ok -eq $true -and $dc.items[0].encoding.readable -eq $true -and
        !$rC.Out.Contains($synthPass) -and ![IO.File]::ReadAllText($cleanRes, [Text.Encoding]::UTF8).Contains($synthPass) -and
        (Test-Path -LiteralPath $cleanRes) -and !(Test-Path (Join-Path $wsClean.Dir 'SmartZip.log')) -and
        !(Test-Path (Join-Path $wsClean.Dir 'log.txt')) -and !(Test-Path (Join-Path $wsClean.Dir 'cmdLog.txt')) -and
        $diffIni.Count -eq 0 -and !((Get-Content -LiteralPath $iniClean -Raw -Encoding UTF8) -match 'lastPass|\[password\]') -and $newFiles.Count -eq 0
    Report 'detect_password_not_persisted_no_task_log' ([bool]$cleanOk) (
        "code=$($rC.Code) status=$($dc.status) verify=$($dc.items[0].verify.ok) encReadable=$($dc.items[0].encoding.readable) " +
        "iniDiff=$($diffIni.Count) newFiles=[" + ($newFiles -join ',') + "] logExists=$(Test-Path (Join-Path $wsClean.Dir 'SmartZip.log'))")

    # ---------- 7b) item 328 真实素材测试问题 P1-P5 回归用例 ----------
    # P1：目录输入必须返回结构化 failed 项，不能内部异常
    $rEmpty = Invoke-Cli $ws @('detect', '--verify=off', $emptyDir)
    $rPlainDir = Invoke-Cli $ws @('detect', '--verify=off', $plainDir)
    $rDirMix = Invoke-Cli $ws @('detect', '--verify=off', (Join-Path $fx 'plain.zip'), $dirWithZip)
    $jEmpty = Parse-Json $rEmpty.Out; $jPlainDir = Parse-Json $rPlainDir.Out; $jDirMix = Parse-Json $rDirMix.Out
    $dirOk = $rEmpty.Code -eq 1 -and $jEmpty -and $jEmpty.status -eq 'failed' -and $jEmpty.items.Count -eq 1 -and
        $jEmpty.items[0].status -eq 'failed' -and $jEmpty.items[0].isDirectory -eq $true -and $jEmpty.items[0].exists -eq $true -and
        $jEmpty.items[0].split.isVolume -eq $false -and $jEmpty.items[0].embedded.found -eq $false -and
        $jEmpty.items[0].errors.Count -ge 1 -and $jEmpty.items[0].reason -match '文件夹' -and
        !($rEmpty.Err -match 'no property named|Expected an') -and
        $rPlainDir.Code -eq 1 -and $jPlainDir -and $jPlainDir.items[0].isDirectory -eq $true -and $jPlainDir.items[0].status -eq 'failed' -and
        $rDirMix.Code -eq 1 -and $jDirMix -and $jDirMix.status -eq 'partial' -and $jDirMix.items.Count -eq 2 -and
        $jDirMix.items[0].status -eq 'ok' -and $jDirMix.items[0].isArchive -eq $true -and
        $jDirMix.items[1].isDirectory -eq $true -and $jDirMix.items[1].status -eq 'failed'
    Report 'detect_directory_returns_structured_failed_item' ([bool]$dirOk) (
        "empty=$($rEmpty.Code)/$($jEmpty.items[0].status)/dir=$($jEmpty.items[0].isDirectory) plain=$($rPlainDir.Code) mix=$($rDirMix.Code)/$($jDirMix.status) err=[$($rEmpty.Err.Trim())]")

    # P2/P5：MP4+尾部 ZIP64 复合包 detect/list/x 默认与 --as-ext=zip 行为一致
    $rZ64D = Invoke-Cli $ws @('detect', '--verify=off', (Join-Path $fx 'mp4_zip64.zip'))
    $jZ64D = Parse-Json $rZ64D.Out
    $z64Item = if ($jZ64D) { $jZ64D.items[0] } else { $null }
    $rZ64L = Invoke-Cli $ws @('list', '--limit=1', (Join-Path $fx 'mp4_zip64.zip'))
    $jZ64L = Parse-Json $rZ64L.Out
    $z64LTask = if ($jZ64L) { $jZ64L.tasks[0] } else { $null }
    $z64LEntry = if ($z64LTask -and $z64LTask.listing.entries.Count -ge 1) { $z64LTask.listing.entries[0] } else { $null }
    $z64Out1 = Join-Path $OutDir 'x-z64-default'; $z64Out2 = Join-Path $OutDir 'x-z64-asext'
    $null = New-Item -ItemType Directory -Path $z64Out1, $z64Out2 -Force
    $z64Res1 = Join-Path $OutDir 'x-z64-default.json'; $z64Res2 = Join-Path $OutDir 'x-z64-asext.json'
    $rZ64X1 = Invoke-Cli $ws @('x', '--layout=direct', '--notify=off', '--open-folder=off', '--mojibake=off',
        ('--output=' + $z64Out1), ('--result=' + $z64Res1), (Join-Path $fx 'mp4_zip64.zip'))
    $rZ64X2 = Invoke-Cli $ws @('x', '--as-ext=zip', '--layout=direct', '--notify=off', '--open-folder=off', '--mojibake=off',
        ('--output=' + $z64Out2), ('--result=' + $z64Res2), (Join-Path $fx 'mp4_zip64.zip'))
    $jZ64X1 = if (Test-Path $z64Res1) { Parse-Json ([IO.File]::ReadAllText($z64Res1, [Text.Encoding]::UTF8)) } else { $null }
    $jZ64X2 = if (Test-Path $z64Res2) { Parse-Json ([IO.File]::ReadAllText($z64Res2, [Text.Encoding]::UTF8)) } else { $null }
    $z64File1 = Join-Path $z64Out1 'p64.bin'; $z64File2 = Join-Path $z64Out2 'p64.bin'
    $z64Ok = $rZ64D.Code -eq 0 -and $z64Item -and $z64Item.isArchive -eq $true -and $z64Item.format -eq 'ZIP' -and
        $z64Item.extensionMismatch -eq $false -and $z64Item.embedded.found -eq $true -and $z64Item.embedded.format -eq 'ZIP' -and
        $z64Item.embedded.offset -eq $z64Info.ZipStart -and $z64Item.embedded.end -eq $z64Info.End -and $z64Item.embedded.endKnown -eq $true -and
        $rZ64L.Code -eq 0 -and $jZ64L.status -eq 'ok' -and $z64LTask.listing.readable -eq $true -and
        $z64LTask.listing.files -eq 1 -and $z64LEntry -and $z64LEntry.path -eq 'p64.bin' -and $z64LEntry.size -eq 17 -and
        $rZ64X1.Code -eq 0 -and $jZ64X1.status -eq 'ok' -and (Test-Path -LiteralPath $z64File1) -and
        ([IO.File]::ReadAllText($z64File1) -eq 'zip64-payload-328') -and
        $rZ64X2.Code -eq 0 -and $jZ64X2.status -eq 'ok' -and (Test-Path -LiteralPath $z64File2) -and
        ([IO.File]::ReadAllText($z64File2) -eq 'zip64-payload-328')
    Report 'detect_list_extract_mp4_zip64_polyglot' ([bool]$z64Ok) (
        "detect=$($rZ64D.Code)/off$($z64Item.embedded.offset)/end$($z64Item.embedded.end) list=$($rZ64L.Code)/entries$($z64LTask.listing.totalEntries) " +
        "xDefault=$($rZ64X1.Code)/$($jZ64X1.status) xAsExt=$($rZ64X2.Code)/$($jZ64X2.status)")

    # P3：浏览器重命名 (01)/(1) 分卷归组；仅主卷提示缺 .z01；缺卷立即停无产物
    $rSplitPair = Invoke-Cli $ws @('detect', '--verify=off', (Join-Path $splitBrowser 'name(01).zip'), (Join-Path $splitBrowser 'name.z01'))
    $jSplitPair = Parse-Json $rSplitPair.Out
    $rSplitPair1 = Invoke-Cli $ws @('detect', '--verify=off', (Join-Path $splitBrowser1 'clip (1).zip'), (Join-Path $splitBrowser1 'clip.z01'))
    $jSplitPair1 = Parse-Json $rSplitPair1.Out
    $rSplitPlan = Invoke-Cli $ws @('plan', (Join-Path $splitBrowser 'name(01).zip'), (Join-Path $splitBrowser 'name.z01'))
    $jSplitPlan = Parse-Json $rSplitPlan.Out
    $rSplitL = Invoke-Cli $ws @('list', '--limit=1', (Join-Path $splitBrowser 'name(01).zip'), (Join-Path $splitBrowser 'name.z01'))
    $jSplitL = Parse-Json $rSplitL.Out
    $splitOut = Join-Path $OutDir 'x-split-browser'; $null = New-Item -ItemType Directory -Path $splitOut -Force
    $splitRes = Join-Path $OutDir 'x-split-browser.json'
    $rSplitX = Invoke-Cli $ws @('x', '--layout=direct', '--notify=off', '--open-folder=off', '--mojibake=off',
        ('--output=' + $splitOut), ('--result=' + $splitRes), (Join-Path $splitBrowser 'name(01).zip'), (Join-Path $splitBrowser 'name.z01'))
    $jSplitX = if (Test-Path $splitRes) { Parse-Json ([IO.File]::ReadAllText($splitRes, [Text.Encoding]::UTF8)) } else { $null }
    $splitPairOk = $rSplitPair.Code -eq 0 -and $jSplitPair.status -eq 'ok' -and $jSplitPair.items.Count -eq 2 -and
        $jSplitPair.items[0].split.isVolume -eq $true -and $jSplitPair.items[0].split.complete -eq $true -and
        $jSplitPair.items[0].split.kind -eq 'zip-split' -and $jSplitPair.items[0].split.expectedVolumes -eq 2 -and
        $jSplitPair.items[0].split.missing.Count -eq 0 -and $jSplitPair.items[1].split.complete -eq $true -and
        $jSplitPair.items[1].split.first -eq (Join-Path $splitBrowser 'name(01).zip') -and
        $rSplitPair1.Code -eq 0 -and $jSplitPair1.items[0].split.complete -eq $true -and $jSplitPair1.items[1].split.complete -eq $true -and
        $jSplitPair1.items[0].split.expectedVolumes -eq 2 -and
        $rSplitPlan.Code -eq 0 -and $jSplitPlan.groups -eq 1 -and $jSplitPlan.expectedTasks -eq 1 -and $jSplitPlan.blockedGroups -eq 0 -and
        $jSplitPlan.items[0].kind -eq 'zip-split' -and $jSplitPlan.items[0].volumeCount -eq 2 -and $jSplitPlan.items[0].missing.Count -eq 0 -and
        $rSplitL.Code -eq 0 -and $jSplitL.status -eq 'ok' -and $jSplitL.tasks[0].listing.readable -eq $true -and
        $jSplitL.tasks[0].listing.files -eq 2 -and $jSplitL.tasks[0].listing.incomplete -eq $false -and
        $rSplitX.Code -eq 0 -and $jSplitX.status -eq 'ok' -and
        ((Get-FileHash -LiteralPath (Join-Path $splitOut 'big1.bin') -Algorithm SHA256).Hash -eq (Get-FileHash -LiteralPath $splitBase.Big1 -Algorithm SHA256).Hash) -and
        ((Get-FileHash -LiteralPath (Join-Path $splitOut 'big2.bin') -Algorithm SHA256).Hash -eq (Get-FileHash -LiteralPath $splitBase.Big2 -Algorithm SHA256).Hash)
    Report 'split_browser_renamed_grouped_plan_list_extract' ([bool]$splitPairOk) (
        "detect=$($rSplitPair.Code)/$($jSplitPair.items[0].split.complete)/exp$($jSplitPair.items[0].split.expectedVolumes) " +
        "browser1=$($jSplitPair1.items[0].split.complete) plan=$($rSplitPlan.Code)/g$($jSplitPlan.groups)/b$($jSplitPlan.blockedGroups) " +
        "list=$($rSplitL.Code)/files$($jSplitL.tasks[0].listing.files) x=$($rSplitX.Code)/$($jSplitX.status)")

    $rOnlyA = Invoke-Cli $ws @('detect', '--verify=off', (Join-Path $splitOnlyAligned 'aligned.zip'))
    $jOnlyA = Parse-Json $rOnlyA.Out
    $rOnlyB = Invoke-Cli $ws @('detect', '--verify=off', (Join-Path $splitOnlyBrowser 'name(01).zip'))
    $jOnlyB = Parse-Json $rOnlyB.Out
    $rPlanOnlyA = Invoke-Cli $ws @('plan', (Join-Path $splitOnlyAligned 'aligned.zip'))
    $jPlanOnlyA = Parse-Json $rPlanOnlyA.Out
    $rPlanOnlyB = Invoke-Cli $ws @('plan', (Join-Path $splitOnlyBrowser 'name(01).zip'))
    $jPlanOnlyB = Parse-Json $rPlanOnlyB.Out
    $missOut1 = Join-Path $OutDir 'x-miss-aligned'; $missOut2 = Join-Path $OutDir 'x-miss-browser'
    $null = New-Item -ItemType Directory -Path $missOut1, $missOut2 -Force
    $missRes1 = Join-Path $OutDir 'x-miss-aligned.json'; $missRes2 = Join-Path $OutDir 'x-miss-browser.json'
    $rMissX1 = Invoke-Cli $ws @('x', '--layout=direct', '--notify=off', '--open-folder=off', '--mojibake=off',
        ('--output=' + $missOut1), ('--result=' + $missRes1), (Join-Path $splitOnlyAligned 'aligned.zip'))
    $rMissX2 = Invoke-Cli $ws @('x', '--layout=direct', '--notify=off', '--open-folder=off', '--mojibake=off',
        ('--output=' + $missOut2), ('--result=' + $missRes2), (Join-Path $splitOnlyBrowser 'name(01).zip'))
    $jMissX1 = if (Test-Path $missRes1) { Parse-Json ([IO.File]::ReadAllText($missRes1, [Text.Encoding]::UTF8)) } else { $null }
    $jMissX2 = if (Test-Path $missRes2) { Parse-Json ([IO.File]::ReadAllText($missRes2, [Text.Encoding]::UTF8)) } else { $null }
    $splitMissingOk = $rOnlyA.Code -eq 1 -and $jOnlyA.status -eq 'partial' -and
        $jOnlyA.items[0].split.isVolume -eq $true -and $jOnlyA.items[0].split.complete -eq $false -and
        $jOnlyA.items[0].split.kind -eq 'zip-split' -and $jOnlyA.items[0].split.expectedVolumes -eq 2 -and
        ($jOnlyA.items[0].split.missing -contains 'aligned.z01') -and $jOnlyA.items[0].reason -match '缺少.*z01' -and
        $rOnlyB.Code -eq 1 -and $jOnlyB.items[0].split.kind -eq 'zip-split' -and $jOnlyB.items[0].split.complete -eq $false -and
        ($jOnlyB.items[0].split.missing -contains 'name.z01') -and
        $rPlanOnlyA.Code -eq 0 -and $jPlanOnlyA.blockedGroups -eq 1 -and $jPlanOnlyA.expectedTasks -eq 0 -and
        $jPlanOnlyA.items[0].kind -eq 'zip-split' -and ($jPlanOnlyA.items[0].missing -contains 'aligned.z01') -and
        $rPlanOnlyB.Code -eq 0 -and $jPlanOnlyB.blockedGroups -eq 1 -and $jPlanOnlyB.expectedTasks -eq 0 -and
        ($jPlanOnlyB.items[0].missing -contains 'name.z01') -and
        $rMissX1.Code -eq 1 -and $jMissX1.status -eq 'failed' -and $jMissX1.tasks[0].errors[0].message -match '分卷不齐全' -and
        (@(Get-ChildItem -LiteralPath $missOut1 -Recurse -File -Force -ErrorAction SilentlyContinue).Count -eq 0) -and
        $rMissX2.Code -eq 1 -and $jMissX2.status -eq 'failed' -and $jMissX2.tasks[0].errors[0].message -match '缺少.*name\.z01' -and
        (@(Get-ChildItem -LiteralPath $missOut2 -Recurse -File -Force -ErrorAction SilentlyContinue).Count -eq 0)
    Report 'split_main_only_reports_missing_z01_and_stops_without_outputs' ([bool]$splitMissingOk) (
        "alignedDetect=$($rOnlyA.Code)/$($jOnlyA.items[0].split.missing -join ',') plan=$($rPlanOnlyA.blockedGroups)/$($jPlanOnlyA.expectedTasks) " +
        "browserDetect=$($rOnlyB.Code)/$($jOnlyB.items[0].split.missing -join ',') plan=$($rPlanOnlyB.blockedGroups)/$($jPlanOnlyB.expectedTasks) " +
        "xMiss=$($rMissX1.Code)/$($rMissX2.Code) outFiles=$((@(Get-ChildItem -LiteralPath $missOut1 -Recurse -File -Force -ErrorAction SilentlyContinue).Count))")

    # ---------- O1（4.15.56）：孤儿/损坏分卷快速拒绝，不做整文件内嵌扫描 ----------
    $swO1 = [Diagnostics.Stopwatch]::StartNew()
    $rO1Near = Invoke-Cli $ws @('detect', '--verify=off', $nearMainZ01)
    $msO1Near = $swO1.ElapsedMilliseconds
    $jO1Near = Parse-Json $rO1Near.Out
    $o1Near = if ($jO1Near) { $jO1Near.items[0] } else { $null }
    $swO1Pair = [Diagnostics.Stopwatch]::StartNew()
    $rO1Pair = Invoke-Cli $ws @('detect', '--verify=off', $nearMainZip, $nearMainZ01)
    $msO1Pair = $swO1Pair.ElapsedMilliseconds
    $jO1Pair = Parse-Json $rO1Pair.Out
    $o1PairMain = if ($jO1Pair) { $jO1Pair.items[0] } else { $null }
    $o1PairZ01 = if ($jO1Pair) { $jO1Pair.items[1] } else { $null }
    $rO1Plan = Invoke-Cli $ws @('plan', $nearMainZip, $nearMainZ01)
    $jO1Plan = Parse-Json $rO1Plan.Out
    $o1NearOk = $rO1Near.Code -eq 1 -and $o1Near -and $o1Near.status -eq 'partial' -and
        $o1Near.split.isVolume -eq $false -and $o1Near.split.kind -eq 'single' -and
        $o1Near.embedded.failure -eq 'split-part' -and $o1Near.embedded.offset -eq 0 -and $o1Near.embedded.candidates -eq 0 -and
        $o1Near.reason -match '缺少主卷|损坏|分卷不齐全' -and
        $rO1Pair.Code -eq 1 -and $o1PairMain -and $o1PairMain.status -eq 'ok' -and $o1PairMain.split.kind -eq 'single' -and
        $o1PairZ01 -and $o1PairZ01.status -eq 'partial' -and $o1PairZ01.embedded.failure -eq 'split-part' -and
        $o1PairZ01.embedded.candidates -eq 0 -and $o1PairZ01.split.isVolume -eq $false -and
        $rO1Plan.Code -eq 0 -and $jO1Plan.groups -eq 2 -and
        $msO1Near -lt 3000 -and $msO1Pair -lt 3000
    Report 'detect_orphan_z01_pk0708_near_complete_main_fast_reject' ([bool]$o1NearOk) (
        "ms=$msO1Near/${msO1Pair} code=$($rO1Near.Code)/$($rO1Pair.Code) z01=$($o1Near.status)/$($o1Near.split.kind)/$($o1Near.embedded.failure)/off$($o1Near.embedded.offset)/cand$($o1Near.embedded.candidates) pairMain=$($o1PairMain.status)/$($o1PairMain.split.kind) planGroups=$($jO1Plan.groups) reason=$($o1Near.reason)")

    $swO1Iso = [Diagnostics.Stopwatch]::StartNew()
    $rO1Iso = Invoke-Cli $ws @('detect', '--verify=off', $orphanIsoZ01)
    $msO1Iso = $swO1Iso.ElapsedMilliseconds
    $jO1Iso = Parse-Json $rO1Iso.Out
    $o1Iso = if ($jO1Iso) { $jO1Iso.items[0] } else { $null }
    $o1IsoOk = $rO1Iso.Code -eq 1 -and $o1Iso -and $o1Iso.status -eq 'partial' -and
        $o1Iso.split.isVolume -eq $true -and $o1Iso.split.kind -eq 'zip-split' -and $o1Iso.split.complete -eq $false -and
        ($o1Iso.split.missing -contains 'orphan.zip') -and $o1Iso.embedded.failure -eq 'skipped-volume' -and
        $o1Iso.reason -match '找不到第一卷' -and $msO1Iso -lt 3000
    Report 'detect_orphan_z01_isolated_missing_main_still_fast' ([bool]$o1IsoOk) (
        "ms=$msO1Iso code=$($rO1Iso.Code) status=$($o1Iso.status) kind=$($o1Iso.split.kind) missing=$($o1Iso.split.missing -join ',') emb=$($o1Iso.embedded.failure) reason=$($o1Iso.reason)")

    $swO1Bad = [Diagnostics.Stopwatch]::StartNew()
    $rO1Bad = Invoke-Cli $ws @('detect', '--verify=off', $badZ01, $badPartRar, $badNumeric, $renamedCompleteZ01)
    $msO1Bad = $swO1Bad.ElapsedMilliseconds
    $jO1Bad = Parse-Json $rO1Bad.Out
    $o1BadZ01 = if ($jO1Bad) { $jO1Bad.items[0] } else { $null }
    $o1BadRar = if ($jO1Bad) { $jO1Bad.items[1] } else { $null }
    $o1BadNum = if ($jO1Bad) { $jO1Bad.items[2] } else { $null }
    $o1Renamed = if ($jO1Bad) { $jO1Bad.items[3] } else { $null }
    $o1BadOk = $rO1Bad.Code -eq 1 -and $msO1Bad -lt 3000 -and
        $o1BadZ01 -and $o1BadZ01.status -eq 'partial' -and $o1BadZ01.embedded.failure -eq 'split-part' -and $o1BadZ01.reason -match '缺少主卷|损坏|分卷不齐全' -and
        $o1BadRar -and $o1BadRar.status -eq 'partial' -and $o1BadRar.split.kind -eq 'rar-part' -and $o1BadRar.split.complete -eq $false -and $o1BadRar.reason -match '缺少主卷|损坏' -and
        $o1BadNum -and $o1BadNum.status -eq 'partial' -and $o1BadNum.split.kind -eq 'numeric' -and $o1BadNum.split.complete -eq $false -and $o1BadNum.reason -match '缺少主卷|损坏' -and
        $o1Renamed -and $o1Renamed.status -eq 'ok' -and $o1Renamed.isArchive -eq $true -and $o1Renamed.format -eq 'ZIP' -and
        $o1Renamed.renamed -eq $true -and $o1Renamed.embedded.failure -eq 'none'
    Report 'detect_damaged_split_parts_quick_reject_keeps_renamed_zip' ([bool]$o1BadOk) (
        "ms=$msO1Bad code=$($rO1Bad.Code) z01=$($o1BadZ01.status)/$($o1BadZ01.embedded.failure) rar=$($o1BadRar.status)/$($o1BadRar.split.kind)/complete$($o1BadRar.split.complete) num=$($o1BadNum.status)/$($o1BadNum.split.kind)/complete$($o1BadNum.split.complete) renamedZip=$($o1Renamed.status)/$($o1Renamed.format)/renamed$($o1Renamed.renamed)/emb$($o1Renamed.embedded.failure)")

    $o1XOut = Join-Path $OutDir 'x-o1-orphan'; $null = New-Item -ItemType Directory -Path $o1XOut -Force
    $o1XRes = Join-Path $OutDir 'x-o1-orphan.json'
    $swO1X = [Diagnostics.Stopwatch]::StartNew()
    $rO1X = Invoke-Cli $ws @('x', '--layout=direct', '--notify=off', '--open-folder=off', '--mojibake=off',
        ('--output=' + $o1XOut), ('--result=' + $o1XRes), $nearMainZ01)
    $msO1X = $swO1X.ElapsedMilliseconds
    $jO1X = if (Test-Path -LiteralPath $o1XRes) { Parse-Json ([IO.File]::ReadAllText($o1XRes, [Text.Encoding]::UTF8)) } else { $null }
    $o1XMsg = if ($jO1X -and $jO1X.tasks[0].errors.Count -ge 1) { $jO1X.tasks[0].errors[0].message } else { '' }
    $o1XOk = $rO1X.Code -eq 1 -and $msO1X -lt 5000 -and $jO1X -and $jO1X.status -eq 'failed' -and
        $o1XMsg -match '缺少主卷|损坏|分卷不齐全' -and $jO1X.tasks[0].outputs.Count -eq 0 -and
        (@(Get-ChildItem -LiteralPath $o1XOut -Recurse -File -Force -ErrorAction SilentlyContinue).Count -eq 0)
    Report 'x_orphan_z01_fast_fail_no_outputs' ([bool]$o1XOk) (
        "ms=$msO1X code=$($rO1X.Code) status=$($jO1X.status) msg=$o1XMsg outFiles=$((@(Get-ChildItem -LiteralPath $o1XOut -Recurse -File -Force -ErrorAction SilentlyContinue).Count))")

    # P4：原生 RAR5（含 -hp 头加密）embedded.found=false；改错后缀 .r32 同样不误报内嵌
    $rRar = Invoke-Cli $ws @('detect', '--verify=off', $rar5Path)
    $jRar = Parse-Json $rRar.Out
    $rRar32 = Invoke-Cli $ws @('detect', '--verify=off', $rar5R32)
    $jRar32 = Parse-Json $rRar32.Out
    $rarOut = Join-Path $OutDir 'x-rar32'; $null = New-Item -ItemType Directory -Path $rarOut -Force
    $rarRes = Join-Path $OutDir 'x-rar32.json'
    $swRar = [Diagnostics.Stopwatch]::StartNew()
    $rRarX = Invoke-Cli $ws @('x', '--layout=direct', '--notify=off', '--open-folder=off', '--mojibake=off',
        ('--output=' + $rarOut), ('--result=' + $rarRes), $rar5R32)
    $swRar.Stop()
    $jRarX = if (Test-Path $rarRes) { Parse-Json ([IO.File]::ReadAllText($rarRes, [Text.Encoding]::UTF8)) } else { $null }
    $rarOk = $rRar.Code -eq 0 -and $jRar.status -eq 'ok' -and $jRar.items[0].isArchive -eq $true -and $jRar.items[0].format -eq 'RAR5' -and
        $jRar.items[0].embedded.found -eq $false -and $jRar.items[0].embedded.format -eq 'RAR5' -and $jRar.items[0].split.isVolume -eq $false -and
        $rRar32.Code -eq 0 -and $jRar32.items[0].renamed -eq $true -and $jRar32.items[0].extensionMismatch -eq $true -and
        $jRar32.items[0].format -eq 'RAR5' -and $jRar32.items[0].embedded.found -eq $false -and
        $rRarX.Code -eq 1 -and $jRarX.status -eq 'failed' -and $jRarX.tasks[0].errors.Count -ge 1 -and
        $jRarX.tasks[0].outputs.Count -eq 0 -and
        (@(Get-ChildItem -LiteralPath $rarOut -Recurse -File -Force -ErrorAction SilentlyContinue).Count -eq 0) -and
        $swRar.ElapsedMilliseconds -lt 10000
    Report 'detect_native_rar5_hp_embedded_false_and_fast_failure' ([bool]$rarOk) (
        "rar=$($rRar.Code)/emb$($jRar.items[0].embedded.found)/$($jRar.items[0].embedded.format) " +
        "r32=$($rRar32.Code)/emb$($jRar32.items[0].embedded.found)/renamed$($jRar32.items[0].renamed) x=$($rRarX.Code)/ms$($swRar.ElapsedMilliseconds)")

    # item329：数据容器 .assets 的伪魔数不误报 embedded；真实内藏 ZIP 仍定位到偏移/结束位置
    $rAsset = Invoke-Cli $ws @('detect', '--verify=off', $assetFakePath, $assetRealPath)
    $jAsset = Parse-Json $rAsset.Out
    $assetFakeItem = if ($jAsset) { $jAsset.items[0] } else { $null }
    $assetRealItem = if ($jAsset) { $jAsset.items[1] } else { $null }
    $assetOk = $rAsset.Code -eq 0 -and $jAsset -and $jAsset.status -eq 'ok' -and $assetFakeItem -and $assetRealItem -and
        $assetFakeItem.isArchive -eq $false -and $assetFakeItem.embedded.found -eq $false -and
        $assetRealItem.isArchive -eq $true -and $assetRealItem.embedded.found -eq $true -and
        $assetRealItem.embedded.format -eq 'ZIP' -and $assetRealItem.embedded.offset -eq $assetPrefix.Length -and
        $assetRealItem.embedded.end -eq ($assetPrefix.Length + $zipBytes.Length) -and $assetRealItem.embedded.endKnown -eq $true
    Report 'detect_assets_fake_magic_vs_real_embedded' ([bool]$assetOk) (
        "fakeFound=$($assetFakeItem.embedded.found)/$($assetFakeItem.status) realFound=$($assetRealItem.embedded.found)/off$($assetRealItem.embedded.offset)/end$($assetRealItem.embedded.end)")

    # P4：大文件内嵌扫描走尾部 ZIP 快路径（64MB；不整文件扫描）
    $swLarge = [Diagnostics.Stopwatch]::StartNew()
    $rLarge = Invoke-Cli $ws @('detect', '--verify=off', $largePath)
    $swLarge.Stop()
    $jLarge = Parse-Json $rLarge.Out
    $plain64Len = (Get-Item -LiteralPath (Join-Path $fx 'plain64.zip')).Length
    $largeItem = if ($jLarge) { $jLarge.items[0] } else { $null }
    $largeOk = $rLarge.Code -eq 0 -and $largeItem -and $largeItem.isArchive -eq $true -and $largeItem.format -eq 'ZIP' -and
        $largeItem.embedded.found -eq $true -and $largeItem.embedded.format -eq 'ZIP' -and
        $largeItem.embedded.offset -eq ((64 * 1024 * 1024) - $plain64Len) -and $largeItem.embedded.end -eq (64 * 1024 * 1024) -and
        $swLarge.ElapsedMilliseconds -lt 5000
    Report 'detect_large_tail_zip_uses_fast_path' ([bool]$largeOk) (
        "code=$($rLarge.Code) ms=$($swLarge.ElapsedMilliseconds) off=$($largeItem.embedded.offset) end=$($largeItem.embedded.end)")

    # ---------- 8) 原流程回归：自动解压/改错后缀/嵌套/分卷不齐即停/检查/列目录/预检 ----------
    # 8.1 MP4+ZIP 尾部目录自动解压 + embedded 结果 + 日志偏移
    $rX1 = Invoke-Cli $ws @('x', '--notify=off', '--open-folder=off', '--mojibake=off', '--output=source', '--layout=direct',
        ('--result=' + (Join-Path $OutDir 'x-movie.json')), (Join-Path $fx 'movie.mp4'))
    $jX1 = Parse-Json ([IO.File]::ReadAllText((Join-Path $OutDir 'x-movie.json'), [Text.Encoding]::UTF8))
    $log1 = Join-Path $ws.Dir 'SmartZip.log'
    $logText1 = if (Test-Path -LiteralPath $log1) { [IO.File]::ReadAllText($log1, [Text.Encoding]::UTF8) } else { '' }
    $xMovieOk = $rX1.Code -eq 0 -and $jX1.status -eq 'ok' -and (Test-Path (Join-Path $fx 'docs\a.txt')) -and
        $jX1.tasks[0].embedded.format -eq 'ZIP' -and $jX1.tasks[0].embedded.offset -eq 4096 -and $logText1 -match '内嵌压缩包: ZIP 偏移 4096'
    # 8.2 改错后缀 .mp4 的原生 ZIP 解压
    $disDir = Join-Path $OutDir 'x-disguised'
    $null = New-Item -ItemType Directory -Path $disDir -Force
    Copy-Item (Join-Path $fx 'disguised.mp4') (Join-Path $disDir 'disguised.mp4') -Force
    $rX2 = Invoke-Cli $ws @('x', '--notify=off', '--open-folder=off', '--mojibake=off', '--output=source', '--layout=direct',
        ('--result=' + (Join-Path $OutDir 'x-disguised.json')), (Join-Path $disDir 'disguised.mp4'))
    $jX2 = Parse-Json ([IO.File]::ReadAllText((Join-Path $OutDir 'x-disguised.json'), [Text.Encoding]::UTF8))
    $xDisguisedOk = $rX2.Code -eq 0 -and $jX2.status -eq 'ok' -and (Test-Path (Join-Path $disDir 'docs\a.txt'))
    # 8.3 嵌套解压：outer.zip -> inner.zip -> docs
    $nestDir = Join-Path $OutDir 'x-nested'
    $null = New-Item -ItemType Directory -Path $nestDir -Force
    Copy-Item (Join-Path $fx 'nest\outer.zip') (Join-Path $nestDir 'outer.zip') -Force
    $rX3 = Invoke-Cli $ws @('x', '--nested=all', '--notify=off', '--open-folder=off', '--mojibake=off', '--output=source', '--layout=direct',
        ('--result=' + (Join-Path $OutDir 'x-nested.json')), (Join-Path $nestDir 'outer.zip'))
    $jX3 = Parse-Json ([IO.File]::ReadAllText((Join-Path $OutDir 'x-nested.json'), [Text.Encoding]::UTF8))
    $xNestedOk = $rX3.Code -eq 0 -and $jX3.status -eq 'ok' -and (Test-Path (Join-Path $nestDir 'readme.txt')) -and (Test-Path (Join-Path $nestDir 'docs\a.txt'))
    # 8.4 分卷不齐即停（缺卷/仅首卷）
    $rX4 = Invoke-Cli $ws @('x', '--notify=off', '--open-folder=off', '--mojibake=off',
        ('--result=' + (Join-Path $OutDir 'x-gap.json')), (Join-Path $fx 'gap\gap.zip.001'))
    $jX4 = Parse-Json ([IO.File]::ReadAllText((Join-Path $OutDir 'x-gap.json'), [Text.Encoding]::UTF8))
    $rX5 = Invoke-Cli $ws @('x', '--notify=off', '--open-folder=off', '--mojibake=off',
        ('--result=' + (Join-Path $OutDir 'x-onlyfirst.json')), (Join-Path $fx 'onlyfirst\onlyfirst.zip.001'))
    $jX5 = Parse-Json ([IO.File]::ReadAllText((Join-Path $OutDir 'x-onlyfirst.json'), [Text.Encoding]::UTF8))
    $xSplitFailOk = $rX4.Code -eq 1 -and $jX4.status -eq 'failed' -and $jX4.tasks[0].errors[0].message -match '分卷不齐全' -and
        $jX4.tasks[0].errors[0].message -match '缺少' -and $rX5.Code -eq 1 -and $jX5.status -eq 'failed' -and
        $jX5.tasks[0].errors[0].message -match '分卷不齐全'
    # 8.5 内部预检（21MB 随机包触发 >=20MB 路径）
    $bigDir = Join-Path $OutDir 'x-precheck'
    $null = New-Item -ItemType Directory -Path $bigDir -Force
    Copy-Item $bigZipPath (Join-Path $bigDir 'big21.zip') -Force
    $rX6 = Invoke-Cli $ws @('x', '--precheck=on', '--notify=off', '--open-folder=off', '--mojibake=off', '--output=source', '--layout=direct',
        ('--result=' + (Join-Path $OutDir 'x-precheck.json')), (Join-Path $bigDir 'big21.zip'))
    $jX6 = Parse-Json ([IO.File]::ReadAllText((Join-Path $OutDir 'x-precheck.json'), [Text.Encoding]::UTF8))
    $xPrecheckOk = $rX6.Code -eq 0 -and $jX6.status -eq 'ok' -and (Test-Path (Join-Path $bigDir 'big21.bin'))
    # 8.6 t 检查：checks / 缺卷 / 密码
    $rT1 = Invoke-Cli $ws @('t', '--notify=off', ('--result=' + (Join-Path $OutDir 't-checks.json')),
        (Join-Path $fx 'gap\gap.zip.001'), (Join-Path $fx 'plain.zip'))
    $jT1 = Parse-Json ([IO.File]::ReadAllText((Join-Path $OutDir 't-checks.json'), [Text.Encoding]::UTF8))
    $rT2 = Invoke-Cli $ws @('t', '--notify=off', "--password=$synthPass", ('--result=' + (Join-Path $OutDir 't-secret.json')), (Join-Path $fx 'secret.7z'))
    $jT2 = Parse-Json ([IO.File]::ReadAllText((Join-Path $OutDir 't-secret.json'), [Text.Encoding]::UTF8))
    $tOk = $rT1.Code -eq 1 -and $jT1.tasks[0].checks.Count -eq 2 -and
        $jT1.tasks[0].checks[0].ok -eq $false -and $jT1.tasks[0].checks[0].reason -match '缺少分卷' -and
        $jT1.tasks[0].checks[1].ok -eq $true -and $jT1.tasks[0].checks[1].volumes -eq 1 -and
        $rT2.Code -eq 0 -and $jT2.tasks[0].checks[0].ok -eq $true
    # 8.7 list 列目录（普通包/复合包/缺卷失败）
    $rL1 = Invoke-Cli $ws @('list', '--limit=10', (Join-Path $fx 'plain.zip'), (Join-Path $fx 'movie.mp4'))
    $jL1 = Parse-Json $rL1.Out
    $rL2 = Invoke-Cli $ws @('list', (Join-Path $fx 'gap\gap.zip.001'))
    $jL2 = Parse-Json $rL2.Out
    $listOk = $rL1.Code -eq 0 -and $jL1.status -eq 'ok' -and $jL1.tasks.Count -eq 2 -and
        $jL1.tasks[0].listing.files -eq 2 -and $jL1.tasks[0].listing.folders -ge 1 -and
        $jL1.tasks[1].listing.files -eq 2 -and $jL1.tasks[1].listing.readable -eq $true -and
        $rL2.Code -eq 1 -and $jL2.tasks[0].status -eq 'failed' -and $jL2.tasks[0].errors[0].message -match '缺少分卷'
    $regOk = $xMovieOk -and $xDisguisedOk -and $xNestedOk -and $xSplitFailOk -and $xPrecheckOk -and $tOk -and $listOk
    Report 'internal_extract_nested_split_check_list_precheck_regression' ([bool]$regOk) (
        "movie=$xMovieOk(embedded+log) disguised=$xDisguisedOk nested=$xNestedOk splitFail=$xSplitFailOk precheck=$xPrecheckOk t=$tOk list=$listOk")

    # ---------- 9) 无残留进程 ----------
    Start-Sleep -Milliseconds 300
    $left = @(Get-Process SmartZip, SmartZip.Settings -ErrorAction SilentlyContinue | Where-Object {
        try { $_.Path -and $_.Path.StartsWith($OutDir, [StringComparison]::OrdinalIgnoreCase) } catch { $false }
    })
    Report 'no_gui_or_background_processes_left' ($left.Count -eq 0) ("left=$($left.Count)")
} catch {
    Report 'unexpected_error' $false $_.Exception.ToString()
} finally {
    Get-Process SmartZip, SmartZip.Settings -ErrorAction SilentlyContinue | Where-Object {
        try { $_.Path -and $_.Path.StartsWith($OutDir, [StringComparison]::OrdinalIgnoreCase) } catch { $false }
    } | ForEach-Object { try { $_.Kill() } catch { } }
    [IO.File]::WriteAllText((Join-Path $OutDir 'detect-test.log'), (($logLines -join "`r`n") + "`r`n"), (New-Object System.Text.UTF8Encoding($true)))
}
if ($script:failed -gt 0) { exit 1 }
exit 0
