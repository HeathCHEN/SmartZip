param(
    # 扫描器单测用的 AutoHotkey（构建机 tools 目录里的 64 位解释器）
    [string]$AutoHotkey = (Join-Path $PSScriptRoot 'AutoHotkey64.exe'),
    [string]$SevenZip = 'C:\Program Files\7-Zip\7z.exe',
    [string]$Rar = 'C:\Program Files\WinRAR\Rar.exe',
    # 传了 SmartZip.exe 就额外跑入口级端到端用例（使用 7-Zip 作为后端）
    [string]$SmartZipExe = '',
    # 编译“受控失败 7-Zip”用的打包器；RAR 回退用例需要它和 WinRAR
    [string]$Ahk2Exe = (Join-Path $PSScriptRoot 'Ahk2Exe.exe'),
    # Tester 的只读样例目录：传入后按 manifest.json 追加扫描器用例
    [string]$SamplesDir = '',
    # 额外做进程快照/强制结束清理用例（较慢，默认关闭）
    [switch]$ProcessCleanup,
    [switch]$Keep
)

$ErrorActionPreference = 'Stop'
# 统一隔离 LOCALAPPDATA/TEMP，测试不得写入真实用户预览缓存目录。
. (Join-Path $PSScriptRoot 'isolate-test-env.ps1')
$null = Initialize-TestIsolation -Name 'test-embedded'
# 测试夹具删除走永久删除，避免污染真实回收站（产品正常运行时无此变量）。
$env:SMARTZIP_TEST_PERMANENT_DELETE = '1'
$root = Join-Path ([IO.Path]::GetTempPath()) ('szemb_' + (Get-Date -Format 'yyyyMMdd_HHmmss'))
# 隔离 LOCALAPPDATA/TEMP，避免测试里 SmartZip.exe 把预览/任务结果缓存写进真实用户目录。
$isoLocal = Join-Path $root 'localappdata'
$isoTemp = Join-Path $root 'temp'
New-Item -ItemType Directory -Path $isoLocal, $isoTemp -Force | Out-Null
$env:LOCALAPPDATA = $isoLocal
$env:TEMP = $isoTemp
$env:TMP = $isoTemp
$fix = Join-Path $root 'fixtures'
$sliceDir = Join-Path $root 'slices'
$src = Join-Path $root '_src'
New-Item -ItemType Directory -Path $fix, $sliceDir, $src -Force | Out-Null

function Fail([string]$message) { throw $message }
function Quote-Arg([string]$value) {
    if ($value -match '[\s"]') { return '"' + ($value -replace '"', '\"') + '"' }
    return $value
}
function Add-Case([string]$name, [string]$format, [long]$offset, [long]$end, [string]$failure = '', [int]$candidates = -1, [int]$maxMs = 10000) {
    $line = ($name + "`t" + $format + "`t" + $offset + "`t" + $end)
    if ($failure -or $candidates -ge 0 -or $maxMs -ne 10000) { $line += "`t" + $failure }
    if ($candidates -ge 0 -or $maxMs -ne 10000) { $line += "`t" + $candidates }
    if ($maxMs -ne 10000) { $line += "`t" + $maxMs }
    $script:manifest.Add($line)
}
function Get-Crc32([byte[]]$data, [int]$start = 0, [int]$count = -1) {
    if ($count -lt 0) { $count = $data.Length - $start }
    [uint32]$crc = [uint32]::MaxValue
    for ($i = 0; $i -lt $count; $i++) {
        $crc = [uint32]($crc -bxor [uint32]$data[$start + $i])
        for ($k = 0; $k -lt 8; $k++) {
            if (($crc -band [uint32]1) -ne 0) { $crc = [uint32](($crc -shr 1) -bxor [uint32]3988292384) }
            else { $crc = [uint32]($crc -shr 1) }
        }
    }
    return [uint32]($crc -bxor [uint32]::MaxValue)
}
# 构造一个合法 ZIP64：普通 EOCD 字段保持正常值（不置 0xFFFF/0xFFFFFFFF），
# 前面额外放 ZIP64 EOCD + 定位器，用于覆盖“普通字段没置满的合法 ZIP64”。
function New-Zip64Normal([string]$sourceZip, [string]$dest) {
    $b = [IO.File]::ReadAllBytes($sourceZip)
    $eocd = $b.Length - 22
    if ([BitConverter]::ToUInt32($b, $eocd) -ne 0x06054B50) { throw 'source zip has no EOCD' }
    $total = [BitConverter]::ToUInt16($b, $eocd + 10)
    $cdSize = [BitConverter]::ToUInt32($b, $eocd + 12)
    $cdOff = [BitConverter]::ToUInt32($b, $eocd + 16)
    $commentLen = [BitConverter]::ToUInt16($b, $eocd + 20)

    $z64 = New-Object byte[] 56
    [Array]::Copy([BitConverter]::GetBytes([uint32]0x06064B50), 0, $z64, 0, 4)
    [Array]::Copy([BitConverter]::GetBytes([uint64]44), 0, $z64, 4, 8)
    [Array]::Copy([BitConverter]::GetBytes([uint16]45), 0, $z64, 12, 2)
    [Array]::Copy([BitConverter]::GetBytes([uint16]45), 0, $z64, 14, 2)
    [Array]::Copy([BitConverter]::GetBytes([uint32]0), 0, $z64, 16, 4)
    [Array]::Copy([BitConverter]::GetBytes([uint32]0), 0, $z64, 20, 4)
    [Array]::Copy([BitConverter]::GetBytes([uint64]$total), 0, $z64, 24, 8)
    [Array]::Copy([BitConverter]::GetBytes([uint64]$total), 0, $z64, 32, 8)
    [Array]::Copy([BitConverter]::GetBytes([uint64]$cdSize), 0, $z64, 40, 8)
    [Array]::Copy([BitConverter]::GetBytes([uint64]$cdOff), 0, $z64, 48, 8)

    $loc = New-Object byte[] 20
    [Array]::Copy([BitConverter]::GetBytes([uint32]0x07064B50), 0, $loc, 0, 4)
    [Array]::Copy([BitConverter]::GetBytes([uint32]0), 0, $loc, 4, 4)
    [Array]::Copy([BitConverter]::GetBytes([uint64]($cdOff + $cdSize)), 0, $loc, 8, 8)
    [Array]::Copy([BitConverter]::GetBytes([uint32]1), 0, $loc, 16, 4)

    $tail = New-Object byte[] (22 + $commentLen)
    [Array]::Copy($b, $eocd, $tail, 0, $tail.Length)
    $out = New-Object byte[] ($eocd + $z64.Length + $loc.Length + $tail.Length)
    [Array]::Copy($b, 0, $out, 0, $eocd)
    [Array]::Copy($z64, 0, $out, $eocd, $z64.Length)
    [Array]::Copy($loc, 0, $out, $eocd + $z64.Length, $loc.Length)
    [Array]::Copy($tail, 0, $out, $eocd + $z64.Length + $loc.Length, $tail.Length)
    [IO.File]::WriteAllBytes($dest, $out)
}
# 合法 7z 起始头 CRC + 越界/变负的 nextOff/nextSize，用于确认先校验再分配内存。
function New-Malformed7z([string]$dest) {
    $h = New-Object byte[] 32
    [Array]::Copy([byte[]](0x37, 0x7A, 0xBC, 0xAF, 0x27, 0x1C, 0, 4), 0, $h, 0, 8)
    [Array]::Copy([BitConverter]::GetBytes([uint64]::MaxValue), 0, $h, 12, 8)
    [Array]::Copy([BitConverter]::GetBytes([uint64]::MaxValue), 0, $h, 20, 8)
    [Array]::Copy([BitConverter]::GetBytes([uint32]0), 0, $h, 28, 4)
    $crc = Get-Crc32 $h 12 20
    [Array]::Copy([BitConverter]::GetBytes([uint32]$crc), 0, $h, 8, 4)
    [IO.File]::WriteAllBytes($dest, $h)
}
# 32 MB 里每 8 KB 放一个可信的 ZIP 本地头，末尾再放真 ZIP：用于验证不会为每个伪候选重复扫全文件。
function New-FakeHeadsWithZip([string]$dest, [byte[]]$archive, [int]$count = 4096, [int]$stride = 8192) {
    $prefix = New-Object byte[] ($count * $stride)
    $name = [Text.Encoding]::ASCII.GetBytes('f.txt')
    for ($i = 0; $i -lt $count; $i++) {
        $off = $i * $stride
        [Array]::Copy([byte[]](0x50, 0x4B, 0x03, 0x04), 0, $prefix, $off, 4)
        [Array]::Copy([BitConverter]::GetBytes([uint16]20), 0, $prefix, $off + 4, 2)
        [Array]::Copy([BitConverter]::GetBytes([uint16]$name.Length), 0, $prefix, $off + 26, 2)
        [Array]::Copy($name, 0, $prefix, $off + 30, $name.Length)
    }
    $out = New-Object byte[] ($prefix.Length + $archive.Length)
    [Array]::Copy($prefix, 0, $out, 0, $prefix.Length)
    [Array]::Copy($archive, 0, $out, $prefix.Length, $archive.Length)
    [IO.File]::WriteAllBytes($dest, $out)
    return $prefix.Length
}

function New-Rar4([string]$path, [string]$name, [byte[]]$content) {
    $nameBytes = [Text.Encoding]::ASCII.GetBytes($name)
    $fileCrc = Get-Crc32 $content 0 $content.Length
    $fh = New-Object System.Collections.Generic.List[byte]
    $fh.AddRange([byte[]](0, 0, 0x74, 0x00, 0x80))
    $hs = 32 + $nameBytes.Length
    $fh.Add([byte]($hs -band 0xFF)); $fh.Add([byte](($hs -shr 8) -band 0xFF))
    $fh.AddRange([BitConverter]::GetBytes([uint32]$content.Length))
    $fh.AddRange([BitConverter]::GetBytes([uint32]$content.Length))
    $fh.Add(0)
    $fh.AddRange([BitConverter]::GetBytes([uint32]$fileCrc))
    $fh.AddRange([BitConverter]::GetBytes([uint32]0x5A210000))
    $fh.Add(20)
    $fh.Add(0x30)
    $fh.AddRange([BitConverter]::GetBytes([uint16]$nameBytes.Length))
    $fh.AddRange([BitConverter]::GetBytes([uint32]0x20))
    $fh.AddRange($nameBytes)
    $fa = $fh.ToArray()
    $crc16 = [uint32](Get-Crc32 $fa 2 ($fa.Length - 2))
    $fa[0] = [byte]($crc16 -band 0xFF); $fa[1] = [byte](($crc16 -shr 8) -band 0xFF)
    $mh = [byte[]](0, 0, 0x73, 0, 0, 13, 0, 0, 0, 0, 0, 0, 0)
    $mcrc = [uint32](Get-Crc32 $mh 2 11); $mh[0] = [byte]($mcrc -band 0xFF); $mh[1] = [byte](($mcrc -shr 8) -band 0xFF)
    $eh = [byte[]](0, 0, 0x7B, 0x00, 0x40, 7, 0)
    $ecrc = [uint32](Get-Crc32 $eh 2 5); $eh[0] = [byte]($ecrc -band 0xFF); $eh[1] = [byte](($ecrc -shr 8) -band 0xFF)
    $out = New-Object System.Collections.Generic.List[byte]
    $out.AddRange([byte[]](0x52, 0x61, 0x72, 0x21, 0x1A, 0x07, 0x00))
    $out.AddRange($mh); $out.AddRange($fa); $out.AddRange($content); $out.AddRange($eh)
    [IO.File]::WriteAllBytes($path, $out.ToArray())
}
function New-RandomBytes([int]$length, [int]$seed) {
    $b = New-Object byte[] $length
    ([Random]::new($seed)).NextBytes($b)
    return $b
}
function Set-Header([byte[]]$buffer, [byte[]]$marker) {
    [Array]::Copy($marker, 0, $buffer, 0, $marker.Length)
}
function New-Embedded([string]$dest, [string]$kind, [byte[]]$prefix, [byte[]]$archive, [int]$suffixLen, [int]$seed) {
    $suffix = $suffixLen -gt 0 ? (New-RandomBytes $suffixLen $seed) : [byte[]]::new(0)
    $out = New-Object byte[] ($prefix.Length + $archive.Length + $suffix.Length)
    [Array]::Copy($prefix, 0, $out, 0, $prefix.Length)
    [Array]::Copy($archive, 0, $out, $prefix.Length, $archive.Length)
    [Array]::Copy($suffix, 0, $out, $prefix.Length + $archive.Length, $suffix.Length)
    [IO.File]::WriteAllBytes($dest, $out)
}
function New-Prefix([string]$kind, [int]$length, [int]$seed) {
    $b = New-RandomBytes $length $seed
    switch ($kind) {
        'mp4' { Set-Header $b ([byte[]](0, 0, 0, 0x18, 0x66, 0x74, 0x79, 0x70, 0x69, 0x73, 0x6F, 0x6D)) }
        'pdf' { $m = [Text.Encoding]::ASCII.GetBytes("%PDF-1.7`n%"); Set-Header $b $m }
        'jpg' { Set-Header $b ([byte[]](0xFF, 0xD8, 0xFF, 0xE0, 0, 0x10, 0x4A, 0x46, 0x49, 0x46)) }
        default { }
    }
    return $b
}

if (-not (Test-Path $AutoHotkey)) { Fail "找不到 AutoHotkey: $AutoHotkey" }
if (-not (Test-Path $SevenZip)) { Fail "找不到 7-Zip: $SevenZip" }
$hasRar = Test-Path $Rar

# ---------- 基础压缩包 ----------
$payloadText = 'embedded-payload-ok'
Set-Content -LiteralPath (Join-Path $src 'payload.txt') -Value $payloadText -NoNewline -Encoding ascii
Set-Content -LiteralPath (Join-Path $src 'secret.txt') -Value 'embedded-secret-ok' -NoNewline -Encoding ascii
Set-Content -LiteralPath (Join-Path $src 'empty.txt') -Value '' -NoNewline -Encoding ascii
Push-Location $src
try {
    & $SevenZip a -tzip (Join-Path $fix 'normal.zip') 'payload.txt' | Out-Null
    & $SevenZip a -t7z (Join-Path $fix 'normal.7z') 'payload.txt' | Out-Null
    & $SevenZip a -tzip -ptestpass (Join-Path $fix 'pw.zip') 'secret.txt' | Out-Null
    if ($hasRar) {
        & $Rar a -ep1 -r- -ma5 (Join-Path $fix 'normal_rar5.rar') 'payload.txt' | Out-Null
        & $Rar a -ep1 -r- -ma5 (Join-Path $fix 'emptyfile.rar') 'empty.txt' | Out-Null
    }
}
finally { Pop-Location }
New-Rar4 (Join-Path $fix 'normal_rar4.rar') 'payload.txt' ([Text.Encoding]::ASCII.GetBytes($payloadText))
# 空 ZIP（22 字节，EOCD total=0）：不能进入无限循环，也不能误报
Add-Type -AssemblyName System.IO.Compression.FileSystem
$emptyDir = Join-Path $src 'emptydir'
New-Item -ItemType Directory -Path $emptyDir -Force | Out-Null
[IO.Compression.ZipFile]::CreateFromDirectory($emptyDir, (Join-Path $fix 'empty.zip'))

$zip = [IO.File]::ReadAllBytes((Join-Path $fix 'normal.zip'))
$seven = [IO.File]::ReadAllBytes((Join-Path $fix 'normal.7z'))
$rar4 = [IO.File]::ReadAllBytes((Join-Path $fix 'normal_rar4.rar'))
$rar5 = $hasRar ? [IO.File]::ReadAllBytes((Join-Path $fix 'normal_rar5.rar')) : $null
$emptyRar5 = $hasRar ? [IO.File]::ReadAllBytes((Join-Path $fix 'emptyfile.rar')) : $null
$pwzip = [IO.File]::ReadAllBytes((Join-Path $fix 'pw.zip'))

# ZIP64 正常字段、畸形 RAR5/7z、RAR5 头加密、大量伪头大文件
New-Zip64Normal (Join-Path $fix 'normal.zip') (Join-Path $fix 'zip64_normal_fields.zip')
$zip64 = [IO.File]::ReadAllBytes((Join-Path $fix 'zip64_normal_fields.zip'))

$malRar5 = New-Object byte[] (8 + 10 + 2048)
[Array]::Copy([byte[]](0x52, 0x61, 0x72, 0x21, 0x1A, 0x07, 0x01, 0x00), 0, $malRar5, 0, 8)
for ($i = 0; $i -lt 10; $i++) { $malRar5[8 + $i] = 0xFF }
[Array]::Copy((New-RandomBytes 2048 501), 0, $malRar5, 18, 2048)
[IO.File]::WriteAllBytes((Join-Path $fix 'malformed_rar5.bin'), $malRar5)
New-Malformed7z (Join-Path $fix 'malformed_7z.bin')

$hpRar = Join-Path $fix 'rar5_hp.dat'
if ($hasRar) {
    & $Rar a -ma5 -hptestpass -ep1 -r- $hpRar (Join-Path $src 'secret.txt') 2>&1 | Out-Null
    $hpBytes = [IO.File]::ReadAllBytes($hpRar)
    $p10 = New-Prefix 'pdf' 500000 502
    New-Embedded (Join-Path $fix 'embedded_rar5_hp.pdf') 'pdf' $p10 $hpBytes 0 503
}
$perfLen = New-FakeHeadsWithZip (Join-Path $fix 'perf_fakeheads.bin') $zip
$hpLen = $hasRar ? (Get-Item -LiteralPath $hpRar).Length : 0

# 伪装后缀：整体是压缩包，偏移 0
Copy-Item (Join-Path $fix 'normal.zip') (Join-Path $fix 'renamed.mp4') -Force

# 内嵌：前缀 2.5 MB + ZIP + 200 KB 尾部，强制跨块扫描并走“向后找 EOCD”
$p1 = New-Prefix 'mp4' 2500000 101
New-Embedded (Join-Path $fix 'embedded_prefix.zip.mp4') 'mp4' $p1 $zip 200000 201
# 内嵌：ZIP 在文件尾部，走 64 KB 尾部快路径
$p2 = New-Prefix 'mp4' 1200000 102
New-Embedded (Join-Path $fix 'embedded_tail.zip.mp4') 'mp4' $p2 $zip 0 202
# PDF + RAR5 + 尾部垃圾
if ($hasRar) {
    $p3 = New-Prefix 'pdf' 900000 103
    New-Embedded (Join-Path $fix 'embedded.rar5.pdf') 'pdf' $p3 $rar5 80000 203
}
# JPG + 7z + 尾部垃圾
$p4 = New-Prefix 'jpg' 1100000 104
New-Embedded (Join-Path $fix 'embedded.7z.jpg') 'jpg' $p4 $seven 120000 204
# 无后缀 + RAR4 + 尾部垃圾
$p5 = New-RandomBytes 700000 105
New-Embedded (Join-Path $fix 'embedded.rar4.bin') 'bin' $p5 $rar4 100000 205
# 加密 ZIP 内嵌
$p6 = New-Prefix 'pdf' 800000 106
New-Embedded (Join-Path $fix 'embedded_pw.zip.pdf') 'pdf' $p6 $pwzip 60000 206
# ZIP EOCD 后再接 10 MiB 数据（回归 §4.5：7-Zip 打不开、旧版会挂住）
$tail10 = New-RandomBytes (10 * 1024 * 1024) 401
$zipTail = New-Object byte[] ($zip.Length + $tail10.Length)
[Array]::Copy($zip, 0, $zipTail, 0, $zip.Length)
[Array]::Copy($tail10, 0, $zipTail, $zip.Length, $tail10.Length)
[IO.File]::WriteAllBytes((Join-Path $fix 'zip_tail10m.zip'), $zipTail)
$p8 = New-Prefix 'mp4' 1200000 402
New-Embedded (Join-Path $fix 'embedded_tail10m.mp4') 'mp4' $p8 $zip $tail10.Length 403
# 12 MiB 前导数据后接 RAR5 / 7z（BA 实测缺口）
$p9 = New-Prefix 'pdf' (12 * 1024 * 1024) 404
if ($hasRar) { New-Embedded (Join-Path $fix 'embedded12.rar5.pdf') 'pdf' $p9 $rar5 200000 405 }
New-Embedded (Join-Path $fix 'embedded12.7z.jpg') 'jpg' $p9 $seven 200000 406
# 带空格和中文的文件名
Copy-Item (Join-Path $fix 'embedded_tail.zip.mp4') (Join-Path $fix '内嵌 测试.mp4') -Force
# RAR5 里只有空文件：DataSize=0 也必须算作有效文件头
if ($hasRar) {
    $p7 = New-Prefix 'pdf' 400000 107
    New-Embedded (Join-Path $fix 'embedded_empty.rar5.pdf') 'pdf' $p7 $emptyRar5 30000 207
}

# ---------- 普通文件 / 损坏包 ----------
$plainMp4 = New-Prefix 'mp4' 3000000 301
[IO.File]::WriteAllBytes((Join-Path $fix 'plain.mp4'), $plainMp4)
$plainPdf = New-Prefix 'pdf' 2000000 302
[IO.File]::WriteAllBytes((Join-Path $fix 'plain.pdf'), $plainPdf)
# 普通数据里恰好出现 PK 03 04
$fake = New-RandomBytes 400000 303
[Array]::Copy([byte[]](0x50, 0x4B, 0x03, 0x04), 0, $fake, 12345, 4)
[IO.File]::WriteAllBytes((Join-Path $fix 'fake_pk.bin'), $fake)
# 只有 ZIP 本地头（含文件名）和一段数据，没有 EOCD/中央目录
$corruptPrefix = New-Prefix 'mp4' 1300000 304
$zipNameLen = [BitConverter]::ToUInt16($zip, 26)
$cutLen = [Math]::Min($zip.Length, 30 + $zipNameLen + 64)
$cut = New-Object byte[] $cutLen
[Array]::Copy($zip, 0, $cut, 0, $cutLen)
$tail = New-RandomBytes 50000 305
$corrupt = New-Object byte[] ($corruptPrefix.Length + $cut.Length + $tail.Length)
[Array]::Copy($corruptPrefix, 0, $corrupt, 0, $corruptPrefix.Length)
[Array]::Copy($cut, 0, $corrupt, $corruptPrefix.Length, $cut.Length)
[Array]::Copy($tail, 0, $corrupt, $corruptPrefix.Length + $cut.Length, $tail.Length)
[IO.File]::WriteAllBytes((Join-Path $fix 'corrupt_zip.mp4'), $corrupt)
# 4.15.56 O1：孤儿分卷（PK\x07\x08 数据描述符起头）Probe 快速拒绝，不走整文件扫描。
$orphanZ01Bytes = New-Object byte[] 65536
[Array]::Copy([byte[]](0x50, 0x4B, 0x07, 0x08), 0, $orphanZ01Bytes, 0, 4)
for ($i = 4; $i + 4 -le $orphanZ01Bytes.Length; $i += 4) {
    $orphanZ01Bytes[$i] = 0x50; $orphanZ01Bytes[$i + 1] = 0x4B; $orphanZ01Bytes[$i + 2] = 0x07; $orphanZ01Bytes[$i + 3] = 0x08
}
[IO.File]::WriteAllBytes((Join-Path $fix 'orphan_split.z01'), $orphanZ01Bytes)
# 截断的 RAR5 / 7z
$rp = New-Prefix 'pdf' 800000 306
$rarHead = New-Object byte[] 12
if ($hasRar) { [Array]::Copy($rar5, 0, $rarHead, 0, 12) }
New-Embedded (Join-Path $fix 'truncated_rar5.pdf') 'pdf' $rp $rarHead 40000 307
$zp = New-Prefix 'jpg' 1000000 308
$sevenHead = New-Object byte[] 16
[Array]::Copy($seven, 0, $sevenHead, 0, 16)
New-Embedded (Join-Path $fix 'truncated_7z.jpg') 'jpg' $zp $sevenHead 40000 309
# Unity 数据文件形态：真实内藏 ZIP 必须识别；仅含魔数/截断本地头的 .assets 不得误报。
$assetRealPrefix = New-RandomBytes 350000 350
New-Embedded (Join-Path $fix 'unity_real_embedded.assets') 'bin' $assetRealPrefix $zip 120000 351
$fakeMagic = New-RandomBytes 420000 352
[Array]::Copy([byte[]](0x50, 0x4B, 0x03, 0x04), 0, $fakeMagic, 777, 4)
[Array]::Copy([byte[]](0x52, 0x61, 0x72, 0x21, 0x1A, 0x07, 0x01, 0x00), 0, $fakeMagic, 9999, 8)
[Array]::Copy([byte[]](0x37, 0x7A, 0xBC, 0xAF, 0x27, 0x1C), 0, $fakeMagic, 21000, 6)
[IO.File]::WriteAllBytes((Join-Path $fix 'unity_fake_magic.assets'), $fakeMagic)
$assetCorruptPrefix = New-RandomBytes 420000 353
$assetCorruptTail = New-RandomBytes 40000 354
$assetCorrupt = New-Object byte[] ($assetCorruptPrefix.Length + $cut.Length + $assetCorruptTail.Length)
[Array]::Copy($assetCorruptPrefix, 0, $assetCorrupt, 0, $assetCorruptPrefix.Length)
[Array]::Copy($cut, 0, $assetCorrupt, $assetCorruptPrefix.Length, $cut.Length)
[Array]::Copy($assetCorruptTail, 0, $assetCorrupt, $assetCorruptPrefix.Length + $cut.Length, $assetCorruptTail.Length)
[IO.File]::WriteAllBytes((Join-Path $fix 'unity_truncated_zip.assets'), $assetCorrupt)

# ---------- 清单 ----------
$manifest = New-Object System.Collections.Generic.List[string]
Add-Case 'normal.zip' 'ZIP' 0 $zip.Length '' 1
Add-Case 'normal.7z' '7z' 0 $seven.Length '' 1
Add-Case 'normal_rar4.rar' 'RAR4' 0 $rar4.Length '' 1
if ($hasRar) { Add-Case 'normal_rar5.rar' 'RAR5' 0 $rar5.Length '' 1 }
Add-Case 'renamed.mp4' 'ZIP' 0 $zip.Length '' 1
Add-Case 'embedded_prefix.zip.mp4' 'ZIP' $p1.Length ($p1.Length + $zip.Length) '' 1
Add-Case 'embedded_tail.zip.mp4' 'ZIP' $p2.Length ($p2.Length + $zip.Length) '' 1
Add-Case 'zip_tail10m.zip' 'ZIP' 0 $zip.Length '' 1
Add-Case 'embedded_tail10m.mp4' 'ZIP' $p8.Length ($p8.Length + $zip.Length) '' 1
if ($hasRar) { Add-Case 'embedded.rar5.pdf' 'RAR5' $p3.Length ($p3.Length + $rar5.Length) '' 1 }
Add-Case 'embedded.7z.jpg' '7z' $p4.Length ($p4.Length + $seven.Length) '' 1
Add-Case 'embedded.rar4.bin' 'RAR4' $p5.Length ($p5.Length + $rar4.Length) '' 1
Add-Case 'embedded_pw.zip.pdf' 'ZIP' $p6.Length ($p6.Length + $pwzip.Length) '' 1
Add-Case '内嵌 测试.mp4' 'ZIP' $p2.Length ($p2.Length + $zip.Length) '' 1
if ($hasRar) { Add-Case 'embedded_empty.rar5.pdf' 'RAR5' $p7.Length ($p7.Length + $emptyRar5.Length) '' 1 }
if ($hasRar) { Add-Case 'embedded12.rar5.pdf' 'RAR5' $p9.Length ($p9.Length + $rar5.Length) '' 1 }
Add-Case 'embedded12.7z.jpg' '7z' $p9.Length ($p9.Length + $seven.Length) '' 1
Add-Case 'zip64_normal_fields.zip' 'ZIP' 0 $zip64.Length '' 1 5000
Add-Case 'malformed_rar5.bin' '-' 0 -1 'no-candidate' -1 3000
Add-Case 'malformed_7z.bin' '-' 0 -1 'damaged' -1 3000
if ($hasRar) { Add-Case 'rar5_hp.dat' 'RAR5' 0 -1 '' 1 3000 }
if ($hasRar) { Add-Case 'embedded_rar5_hp.pdf' 'RAR5' $p10.Length -1 '' 1 3000 }
Add-Case 'perf_fakeheads.bin' 'ZIP' $perfLen ($perfLen + $zip.Length) '' 1 5000
Add-Case 'plain.mp4' '-' 0 -1 'no-candidate'
Add-Case 'plain.pdf' '-' 0 -1 'no-candidate'
Add-Case 'empty.zip' '-' 0 -1 'no-candidate'
Add-Case 'fake_pk.bin' '-' 0 -1 'no-candidate'
Add-Case 'corrupt_zip.mp4' '-' 1300000 -1 'damaged'
Add-Case 'orphan_split.z01' '-' 0 -1 'split-part' -1 3000
if ($hasRar) { Add-Case 'truncated_rar5.pdf' '-' 0 -1 'no-candidate' }
Add-Case 'truncated_7z.jpg' '-' 0 -1 'no-candidate'
Add-Case 'unity_real_embedded.assets' 'ZIP' $assetRealPrefix.Length ($assetRealPrefix.Length + $zip.Length) '' 1
Add-Case 'unity_fake_magic.assets' '-' 0 -1 'no-candidate'
Add-Case 'unity_truncated_zip.assets' '-' 420000 -1 'damaged'

# Tester 只读样例：直接按 manifest.json 追加扫描器用例
if ($SamplesDir) {
    $qaManifest = Join-Path $SamplesDir 'manifest.json'
    if (!(Test-Path $qaManifest)) { Fail "找不到 QA manifest: $qaManifest" }
    $qa = Get-Content -LiteralPath $qaManifest -Raw -Encoding UTF8 | ConvertFrom-Json
    function Get-QaFormat([string]$value) {
        if ($value -match '(?i)rar4') { return 'RAR4' }
        if ($value -match '(?i)rar') { return 'RAR5' }
        if ($value -match '(?i)7z') { return '7z' }
        if ($value -match '(?i)zip') { return 'ZIP' }
        return ''
    }
    foreach ($s in $qa.samples) {
        $samplePath = Join-Path (Join-Path $SamplesDir 'samples') $s.file
        if (!(Test-Path $samplePath)) { continue }
        if ($s.kind -eq 'volume') { continue }
        $candidates = $s.name -eq 'multi_candidates_zip.bin' ? 2 : 1
        switch ($s.expect) {
            'extract_ok' { Add-Case $samplePath (Get-QaFormat $s.format) $s.expectedOffset -1 '' $candidates }
            'detect_no_extract' { Add-Case $samplePath '-' $s.expectedOffset -1 'damaged' }
            'not_archive' { Add-Case $samplePath '-' 0 -1 'no-candidate' }
        }
    }
}
$manifestPath = Join-Path $root 'manifest.tsv'
[IO.File]::WriteAllLines($manifestPath, $manifest, (New-Object Text.UTF8Encoding($false)))

Write-Host ('ROOT=' + $root)
Write-Host '--- 扫描器单测 ---'
$scanStdout = Join-Path $root 'scan.out'
$scanStderr = Join-Path $root 'scan.err'
$scanArgs = @('/ErrorStdOut', (Join-Path $PSScriptRoot 'test-embedded.ahk'), $fix, $manifestPath, $sliceDir)
$scanLine = ($scanArgs | ForEach-Object { Quote-Arg $_ }) -join ' '
$scanProc = Start-Process -FilePath $AutoHotkey -ArgumentList $scanLine -Wait -PassThru -NoNewWindow `
    -RedirectStandardOutput $scanStdout -RedirectStandardError $scanStderr
$scanFail = $scanProc.ExitCode
$scanOut = @()
if (Test-Path $scanStdout) { $scanOut += Get-Content -LiteralPath $scanStdout -Encoding utf8 }
if (Test-Path $scanStderr) { $scanErr = Get-Content -LiteralPath $scanStderr -Encoding utf8; $scanOut += $scanErr }
$scanOut | ForEach-Object { Write-Host $_ }

# ---------- 用 7-Zip 验证切片确实可解压 ----------
Write-Host '--- 切片后端验证 ---'
$sliceFail = 0
$sliceCount = 0
foreach ($line in $scanOut) {
    if ($line -notmatch '^SLICE\|') { continue }
    $parts = $line -split '\|'
    if ($parts.Count -lt 6) { continue }
    $sliceCount++
    $slicePath = $parts[1]
    $flag = $parts[5]
    $isPw = $flag -eq 'pw'
    $isEmpty = $flag -eq 'empty'
    $outDir = Join-Path $root ('sliceout_' + $sliceCount)
    New-Item -ItemType Directory -Path $outDir -Force | Out-Null
    if ($isPw) { & $SevenZip x -y -ptestpass ("-o" + $outDir) $slicePath 2>&1 | Out-Null }
    else { & $SevenZip x -y ("-o" + $outDir) $slicePath 2>&1 | Out-Null }
    $wantFile = $isPw ? 'secret.txt' : $isEmpty ? 'empty.txt' : 'payload.txt'
    $wantText = $isPw ? 'embedded-secret-ok' : $isEmpty ? '' : $payloadText
    $outFile = Join-Path $outDir $wantFile
    $ok = (Test-Path $outFile) -and ([IO.File]::ReadAllText($outFile) -eq $wantText)
    if ($ok) { Write-Host ('SLICE-OK|' + (Split-Path $slicePath -Leaf)) }
    else { Write-Host ('SLICE-FAIL|' + $slicePath); $sliceFail++ }
}

# ---------- 入口级端到端（可选） ----------
$e2eFail = 0
$e2eCount = 0
if ($SmartZipExe) {
    if (-not (Test-Path $SmartZipExe)) { Fail "找不到 SmartZip.exe: $SmartZipExe" }
    Write-Host '--- 入口级端到端（SmartZip.exe x） ---'
    $app = Join-Path $root 'app'
    New-Item -ItemType Directory -Path $app -Force | Out-Null
    Copy-Item $SmartZipExe (Join-Path $app 'SmartZip.exe') -Force
    $iniLines = @(
        '[set]',
        ('zipDir=' + (Split-Path $SevenZip -Parent)),
        'winrarFallback=0',
        'bsdtarFallback=0',
        'resultNotify=0',
        'extractPrecheck=0',
        'nesting=0',
        'nestingMuilt=0',
        'partSkip=1',
        'autoUpdate=0',
        'mojibakeFix=0',
        'hideRunSize=999999',
        'logMax=100',
        '[password]',
        '1=testpass'
    )
    [IO.File]::WriteAllLines((Join-Path $app 'SmartZip.ini'), $iniLines, [Text.Encoding]::GetEncoding(936))
    $exe = Join-Path $app 'SmartZip.exe'

    function Invoke-Sz([string]$dir, [string]$file, [string]$report) {
        if (Test-Path $report) { Remove-Item $report -Force }
        $argLine = (@('x', '--notify=off', ('--result=' + $report), $file) | ForEach-Object { Quote-Arg $_ }) -join ' '
        $p = Start-Process -FilePath $exe -ArgumentList $argLine -WorkingDirectory $dir -PassThru
        if (-not $p.WaitForExit(30000)) {
            try { $p.Kill() } catch {}
            return -1
        }
        return $p.ExitCode
    }
    function Get-ArchiveProcesses {
        return @(Get-Process 7z, 7zG, UnRAR, WinRAR -ErrorAction SilentlyContinue)
    }
    $procSnapshot = @(Get-ArchiveProcesses | Select-Object -ExpandProperty Id)

    function Test-Case([string]$name, [string]$fixture, [string]$expectFile, [string]$expectText, [long]$expectOffset, [bool]$expectOk, [string]$expectFailure = '', [bool]$expectEndNull = $false) {
        $script:e2eCount++
        $dir = Join-Path $root ('case_' + $script:e2eCount)
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
        $fileName = Split-Path $fixture -Leaf
        Copy-Item $fixture (Join-Path $dir $fileName) -Force
        $report = Join-Path $dir 'result.json'
        $code = Invoke-Sz $dir (Join-Path $dir $fileName) $report
        $ok = $true
        $detail = "exit=$code"
        $json = ''
        if (Test-Path $report) { $json = [IO.File]::ReadAllText($report) }
        if ($expectOk) {
            if ($code -ne 0) { $ok = $false }
            if ($expectFile) {
                $out = Join-Path $dir $expectFile
                if (-not (Test-Path $out)) { $ok = $false; $detail += " missing=$expectFile" }
                elseif ($expectText -and ([IO.File]::ReadAllText($out) -ne $expectText)) { $ok = $false; $detail += ' content-mismatch' }
            }
            if ($json) {
                if ($expectOffset -ge 0) {
                    if ($json -notmatch ('"offset":' + $expectOffset + ',"offsetBase":0')) {
                        $ok = $false; $detail += ' json-offset-mismatch'
                    }
                    if ($json -notmatch '"failure":"none"') { $ok = $false; $detail += ' json-failure-mismatch' }
                    if ($expectEndNull -and $json -notmatch '"end":null') { $ok = $false; $detail += ' json-end-not-null' }
                }
            } else { $ok = $false; $detail += ' no-report' }
            $logPath = Join-Path $app 'SmartZip.log'
            if (Test-Path $logPath) {
                $log = [IO.File]::ReadAllText($logPath)
                if ($expectOffset -ge 0 -and $log -notmatch ('内嵌压缩包: \S+ 偏移 ' + $expectOffset + '（从 0 起算')) {
                    $ok = $false; $detail += ' log-offset-missing'
                }
            } else { $ok = $false; $detail += ' no-log' }
        } else {
            if ($code -eq 0) { $ok = $false }
            if ($expectFile -and (Test-Path (Join-Path $dir $expectFile))) { $ok = $false; $detail += ' unexpected-output' }
            $text = $json
            switch ($expectFailure) {
                'no-candidate' { if ($text -notmatch '无候选') { $ok = $false; $detail += ' failure-not-classified' } }
                'damaged' { if ($text -notmatch '结构损坏或截断' -and $text -notmatch '"failure":"damaged"') { $ok = $false; $detail += ' failure-not-classified' } }
                'no-password' { if ($text -notmatch '密码' -or $text -notmatch '"failure":"no-password"') { $ok = $false; $detail += ' failure-not-classified' } }
            }
        }
        if ($ok) { Write-Host ('E2E-PASS|' + $name + '|' + $detail) }
        else { Write-Host ('E2E-FAIL|' + $name + '|' + $detail); $script:e2eFail++ }
    }

    Test-Case 'e2e_normal_zip' (Join-Path $fix 'normal.zip') 'payload.txt' $payloadText -1 $true
    Test-Case 'e2e_normal_7z' (Join-Path $fix 'normal.7z') 'payload.txt' $payloadText -1 $true
    Test-Case 'e2e_normal_rar4' (Join-Path $fix 'normal_rar4.rar') 'payload.txt' $payloadText -1 $true
    if ($hasRar) { Test-Case 'e2e_normal_rar5' (Join-Path $fix 'normal_rar5.rar') 'payload.txt' $payloadText -1 $true }
    Test-Case 'e2e_renamed_mp4' (Join-Path $fix 'renamed.mp4') 'payload.txt' $payloadText 0 $true
    Test-Case 'e2e_embedded_prefix' (Join-Path $fix 'embedded_prefix.zip.mp4') 'payload.txt' $payloadText $p1.Length $true
    Test-Case 'e2e_embedded_tail' (Join-Path $fix 'embedded_tail.zip.mp4') 'payload.txt' $payloadText $p2.Length $true
    Test-Case 'e2e_embedded_chinese' (Join-Path $fix '内嵌 测试.mp4') 'payload.txt' $payloadText $p2.Length $true
    Test-Case 'e2e_zip_tail10m' (Join-Path $fix 'zip_tail10m.zip') 'payload.txt' $payloadText 0 $true
    Test-Case 'e2e_embedded_tail10m' (Join-Path $fix 'embedded_tail10m.mp4') 'payload.txt' $payloadText $p8.Length $true
    if ($hasRar) { Test-Case 'e2e_embedded12_rar5' (Join-Path $fix 'embedded12.rar5.pdf') 'payload.txt' $payloadText $p9.Length $true }
    Test-Case 'e2e_embedded12_7z' (Join-Path $fix 'embedded12.7z.jpg') 'payload.txt' $payloadText $p9.Length $true
    # 压缩后缀的完整原生包沿用 7-Zip 快路径，不再写内嵌报告（仅验证可正常解压；ZIP64 识别由扫描器用例覆盖）
    Test-Case 'e2e_zip64_normal' (Join-Path $fix 'zip64_normal_fields.zip') 'payload.txt' $payloadText -1 $true
    if ($hasRar) { Test-Case 'e2e_rar5_hp' (Join-Path $fix 'rar5_hp.dat') 'secret.txt' 'embedded-secret-ok' 0 $true '' $true }
    if ($hasRar) { Test-Case 'e2e_embedded_rar5_hp' (Join-Path $fix 'embedded_rar5_hp.pdf') 'secret.txt' 'embedded-secret-ok' $p10.Length $true '' $true }
    Test-Case 'e2e_malformed_rar5' (Join-Path $fix 'malformed_rar5.bin') '' '' -1 $false 'no-candidate'
    Test-Case 'e2e_malformed_7z' (Join-Path $fix 'malformed_7z.bin') '' '' -1 $false 'damaged'
    Test-Case 'e2e_perf_fakeheads' (Join-Path $fix 'perf_fakeheads.bin') 'payload.txt' $payloadText $perfLen $true
    if ($hasRar) { Test-Case 'e2e_embedded_rar5' (Join-Path $fix 'embedded.rar5.pdf') 'payload.txt' $payloadText $p3.Length $true }
    if ($hasRar) { Test-Case 'e2e_embedded_empty_rar5' (Join-Path $fix 'embedded_empty.rar5.pdf') 'empty.txt' '' $p7.Length $true }
    Test-Case 'e2e_embedded_7z' (Join-Path $fix 'embedded.7z.jpg') 'payload.txt' $payloadText $p4.Length $true
    Test-Case 'e2e_embedded_rar4' (Join-Path $fix 'embedded.rar4.bin') 'payload.txt' $payloadText $p5.Length $true
    Test-Case 'e2e_embedded_pw' (Join-Path $fix 'embedded_pw.zip.pdf') 'secret.txt' 'embedded-secret-ok' $p6.Length $true
    Test-Case 'e2e_plain_mp4' (Join-Path $fix 'plain.mp4') '' '' -1 $false 'no-candidate'
    Test-Case 'e2e_plain_pdf' (Join-Path $fix 'plain.pdf') '' '' -1 $false 'no-candidate'
    # 合法空 ZIP 现在按成功空结果处理（不误报损坏/无候选）
    Test-Case 'e2e_empty_zip' (Join-Path $fix 'empty.zip') '' '' -1 $true
    Test-Case 'e2e_corrupt_zip' (Join-Path $fix 'corrupt_zip.mp4') '' '' -1 $false 'damaged'
    if ($hasRar) { Test-Case 'e2e_truncated_rar5' (Join-Path $fix 'truncated_rar5.pdf') '' '' -1 $false 'no-candidate' }
    Test-Case 'e2e_truncated_7z' (Join-Path $fix 'truncated_7z.jpg') '' '' -1 $false 'no-candidate'

    # 无密码副本：确认静默模式不卡交互，并归为“缺密码”失败
    $appNoPw = Join-Path $root 'app_nopw'
    New-Item -ItemType Directory $appNoPw -Force | Out-Null
    Copy-Item (Join-Path $app '*') $appNoPw -Recurse -Force
    $noPwLines = $iniLines | Where-Object { $_ -notin @('[password]', '1=testpass') }
    [IO.File]::WriteAllLines((Join-Path $appNoPw 'SmartZip.ini'), $noPwLines, [Text.Encoding]::GetEncoding(936))
    $savedExe = $exe
    $exe = Join-Path $appNoPw 'SmartZip.exe'
    Test-Case 'e2e_no_password' (Join-Path $fix 'embedded_pw.zip.pdf') '' '' $p6.Length $false 'no-password'
    if ($hasRar) { Test-Case 'e2e_hp_no_password' (Join-Path $fix 'rar5_hp.dat') '' '' 0 $false 'no-password' }
    if ($hasRar) { Test-Case 'e2e_embedded_hp_no_password' (Join-Path $fix 'embedded_rar5_hp.pdf') '' '' -1 $false 'no-password' }
    $exe = $savedExe

    # ---------- 自动识别开关（embeddedAuto） + RAR 后端回退 ----------
    $commonSet = @(
        ('zipDir=' + (Split-Path $SevenZip -Parent)),
        'winrarFallback=0', 'bsdtarFallback=0', 'resultNotify=0', 'extractPrecheck=0',
        'nesting=0', 'nestingMuilt=0', 'partSkip=1', 'autoUpdate=0', 'mojibakeFix=0',
        'hideRunSize=999999', 'logMax=100'
    )
    $passwordSection = @('[password]', '1=testpass')
    function New-TestApp([string]$name, [string[]]$setLines) {
        $dir = Join-Path $root $name
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
        Copy-Item (Join-Path $app 'SmartZip.exe') (Join-Path $dir 'SmartZip.exe') -Force
        $lines = @('[set]') + $setLines + $passwordSection
        [IO.File]::WriteAllLines((Join-Path $dir 'SmartZip.ini'), $lines, [Text.Encoding]::GetEncoding(936))
        return $dir
    }
    function Invoke-TestApp([string]$appDir, [string]$caseDir, [string[]]$extra, [string[]]$paths, [bool]$defaultAction = $false) {
        New-Item -ItemType Directory -Path $caseDir -Force | Out-Null
        $report = Join-Path $caseDir 'result.json'
        if (Test-Path $report) { Remove-Item $report -Force }
        $base = @('--notify=off', ('--result=' + $report))
        if (-not $defaultAction) { $base = @('x') + $base }
        $argList = ($base + $extra + $paths) | ForEach-Object { Quote-Arg $_ }
        $p = Start-Process -FilePath (Join-Path $appDir 'SmartZip.exe') -ArgumentList ($argList -join ' ') -WorkingDirectory $caseDir -PassThru
        if (-not $p.WaitForExit(120000)) { try { $p.Kill() } catch {}; return @{ code = -1; json = '' } }
        $json = ''
        if (Test-Path $report) { $json = [IO.File]::ReadAllText($report) }
        return @{ code = $p.ExitCode; json = $json }
    }
    function Add-Check([string]$name, [bool]$ok, [string]$detail) {
        $script:e2eCount++
        if ($ok) { Write-Host ('E2E-PASS|' + $name + '|' + $detail) }
        else { Write-Host ('E2E-FAIL|' + $name + '|' + $detail); $script:e2eFail++ }
    }
    function Get-Sha256([string]$path) {
        if (-not (Test-Path $path)) { return '' }
        return (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash
    }

    # 新增输入变体：无后缀、自定义后缀、后缀与真实格式不符
    Copy-Item (Join-Path $fix 'normal.zip') (Join-Path $fix 'archive_noext') -Force
    Copy-Item (Join-Path $fix 'normal.7z') (Join-Path $fix 'archive_custom.zzz') -Force
    if ($hasRar) {
        Copy-Item (Join-Path $fix 'normal_rar5.rar') (Join-Path $fix 'rar_content_named.zip') -Force
        Copy-Item (Join-Path $fix 'normal_rar5.rar') (Join-Path $fix 'rar5_payload.dat') -Force
        Copy-Item $hpRar (Join-Path $fix 'rar5_hp_payload.custom') -Force
    }
    Copy-Item (Join-Path $fix 'normal.zip') (Join-Path $fix 'zip_content_named.rar') -Force
    $payloadHash = Get-Sha256 (Join-Path $src 'payload.txt')

    # 迁移与持久化：老 ini 没有 embeddedAuto -> 启动时写入 1；改成 0 后重启仍是 0；再改回 1 后恢复识别
    $migDir = New-TestApp 'app_migrate' @(('zipDir=' + (Split-Path $SevenZip -Parent)), 'autoUpdate=0', 'resultNotify=0')
    $migIni = Join-Path $migDir 'SmartZip.ini'
    $null = Start-Process -FilePath (Join-Path $migDir 'SmartZip.exe') -ArgumentList 'x __nonexistent__' -PassThru -Wait
    $migText = [IO.File]::ReadAllText($migIni)
    Add-Check 'toggle_migrate_missing_field_to_on' ($migText -match '(?m)^embeddedAuto=1\s*$') ('ini=' + ($migText -split "`r?`n" | Where-Object { $_ -match '^embeddedAuto=' }))
    [IO.File]::WriteAllText($migIni, ($migText -replace '(?m)^embeddedAuto=1\s*$', 'embeddedAuto=0'), [Text.Encoding]::GetEncoding(936))
    $migCase1 = Join-Path $root 'case_mig_off'
    New-Item -ItemType Directory $migCase1 -Force | Out-Null
    Copy-Item (Join-Path $fix 'renamed.mp4') $migCase1 -Force
    $r1 = Invoke-TestApp $migDir $migCase1 @() @((Join-Path $migCase1 'renamed.mp4'))
    $stillOff = [IO.File]::ReadAllText($migIni) -match '(?m)^embeddedAuto=0\s*$'
    Add-Check 'toggle_persist_off_readback' ($stillOff -and $r1.code -ne 0 -and -not (Test-Path (Join-Path $migCase1 'payload.txt'))) ('exit=' + $r1.code + ' iniStillOff=' + $stillOff)
    $migText = [IO.File]::ReadAllText($migIni) -replace '(?m)^embeddedAuto=0\s*$', 'embeddedAuto=1'
    [IO.File]::WriteAllText($migIni, $migText, [Text.Encoding]::GetEncoding(936))
    $migCase2 = Join-Path $root 'case_mig_on'
    New-Item -ItemType Directory $migCase2 -Force | Out-Null
    Copy-Item (Join-Path $fix 'renamed.mp4') $migCase2 -Force
    $r2 = Invoke-TestApp $migDir $migCase2 @() @((Join-Path $migCase2 'renamed.mp4'))
    Add-Check 'toggle_persist_on_after_restart' ($r2.code -eq 0 -and (Test-Path (Join-Path $migCase2 'payload.txt'))) ('exit=' + $r2.code + ' sha=' + (Get-Sha256 (Join-Path $migCase2 'payload.txt')))

    # 开启：无后缀 / 自定义后缀 / 已知压缩后缀但内容不符（双向）
    $onDir = New-TestApp 'app_on' (@('embeddedAuto=1') + $commonSet)
    $onCases = @(
        @('on_noext_zip', 'archive_noext'),
        @('on_custom_ext_7z', 'archive_custom.zzz'),
        @('on_zip_named_7z', 'zip64_normal_fields.zip'),
        @('on_zip_content_named_rar', 'zip_content_named.rar')
    )
    if ($hasRar) { $onCases += , @('on_rar_content_named_zip', 'rar_content_named.zip') }
    foreach ($c in $onCases) {
        $name = $c[0]; $file = $c[1]
        $dir = Join-Path $root ('case_' + $name)
        New-Item -ItemType Directory $dir -Force | Out-Null
        Copy-Item (Join-Path $fix $file) $dir -Force
        $r = Invoke-TestApp $onDir $dir @() @((Join-Path $dir $file))
        $out = Join-Path $dir 'payload.txt'
        $ok = $r.code -eq 0 -and (Test-Path $out) -and (Get-Sha256 $out) -eq $payloadHash
        $fmt = ''
        if ($r.json -match '"embedded":\{"format":"([^"]+)"') { $fmt = $matches[1] }
        Add-Check $name $ok ('exit=' + $r.code + ' embeddedFormat=' + $fmt + ' sha=' + (Get-Sha256 $out))
    }

    # 关闭：普通文件（无后缀/任意后缀/伪装后缀）必须被明确挡住；已知压缩后缀与 --as-ext 继续可用
    $offDir = New-TestApp 'app_off' (@('embeddedAuto=0') + $commonSet)
    $blocked = @(
        @('off_block_noext', 'archive_noext'),
        @('off_block_custom_ext', 'archive_custom.zzz'),
        @('off_block_renamed_mp4', 'renamed.mp4'),
        @('off_block_plain_mp4', 'plain.mp4')
    )
    foreach ($c in $blocked) {
        $name = $c[0]; $file = $c[1]
        $dir = Join-Path $root ('case_' + $name)
        New-Item -ItemType Directory $dir -Force | Out-Null
        Copy-Item (Join-Path $fix $file) $dir -Force
        $r = Invoke-TestApp $offDir $dir @() @((Join-Path $dir $file))
        $blockedText = $r.json -match '已关闭|压缩包扩展名列表'
        $ok = $r.code -ne 0 -and -not (Test-Path (Join-Path $dir 'payload.txt')) -and $blockedText
        Add-Check $name $ok ('exit=' + $r.code + ' classified=' + $blockedText)
    }
    $offOk = @(
        @('off_normal_zip', 'normal.zip'),
        @('off_normal_7z', 'normal.7z')
    )
    if ($hasRar) { $offOk += , @('off_normal_rar5', 'normal_rar5.rar') }
    foreach ($c in $offOk) {
        $name = $c[0]; $file = $c[1]
        $dir = Join-Path $root ('case_' + $name)
        New-Item -ItemType Directory $dir -Force | Out-Null
        Copy-Item (Join-Path $fix $file) $dir -Force
        $r = Invoke-TestApp $offDir $dir @() @((Join-Path $dir $file))
        $out = Join-Path $dir 'payload.txt'
        $ok = $r.code -eq 0 -and (Test-Path $out) -and (Get-Sha256 $out) -eq $payloadHash
        Add-Check $name $ok ('exit=' + $r.code + ' sha=' + (Get-Sha256 $out))
    }
    $dir = Join-Path $root 'case_off_as_ext'
    New-Item -ItemType Directory $dir -Force | Out-Null
    Copy-Item (Join-Path $fix 'archive_noext') $dir -Force
    $r = Invoke-TestApp $offDir $dir @('--as-ext=zip') @((Join-Path $dir 'archive_noext'))
    $ok = $r.code -eq 0 -and (Test-Path (Join-Path $dir 'payload.txt')) -and (Get-Sha256 (Join-Path $dir 'payload.txt')) -eq $payloadHash
    Add-Check 'off_as_ext_manual_override' $ok ('exit=' + $r.code + ' sha=' + (Get-Sha256 (Join-Path $dir 'payload.txt')))

    # 拖入入口：SettingsPanel 把拖进来的路径交给 zip.Init(paths).Exec()，不带动作参数（默认 x）
    $dir = Join-Path $root 'case_on_drop_entry'
    New-Item -ItemType Directory $dir -Force | Out-Null
    Copy-Item (Join-Path $fix 'archive_custom.zzz') $dir -Force
    $r = Invoke-TestApp $onDir $dir @() @((Join-Path $dir 'archive_custom.zzz')) $true
    $ok = $r.code -eq 0 -and (Test-Path (Join-Path $dir 'payload.txt')) -and (Get-Sha256 (Join-Path $dir 'payload.txt')) -eq $payloadHash
    Add-Check 'on_drop_entry_default_action' $ok ('exit=' + $r.code + ' sha=' + (Get-Sha256 (Join-Path $dir 'payload.txt')))
    # 拖入入口 + 非零偏移（2.5 MB 前缀后的 ZIP）
    $dir = Join-Path $root 'case_on_drop_entry_offset'
    New-Item -ItemType Directory $dir -Force | Out-Null
    Copy-Item (Join-Path $fix 'embedded_prefix.zip.mp4') $dir -Force
    $r = Invoke-TestApp $onDir $dir @() @((Join-Path $dir 'embedded_prefix.zip.mp4')) $true
    $offOk = $r.json -match ('"offset":' + $p1.Length + ',"offsetBase":0') -and $r.json -match '"format":"ZIP"'
    $ok = $r.code -eq 0 -and (Test-Path (Join-Path $dir 'payload.txt')) -and (Get-Sha256 (Join-Path $dir 'payload.txt')) -eq $payloadHash -and $offOk
    Add-Check 'on_drop_entry_offset' $ok ('exit=' + $r.code + ' offsetJson=' + $offOk + ' sha=' + (Get-Sha256 (Join-Path $dir 'payload.txt')))

    # 关闭：加密包仍走原密码流程
    $dir = Join-Path $root 'case_off_password_zip'
    New-Item -ItemType Directory $dir -Force | Out-Null
    Copy-Item (Join-Path $fix 'pw.zip') $dir -Force
    $r = Invoke-TestApp $offDir $dir @() @((Join-Path $dir 'pw.zip'))
    $ok = $r.code -eq 0 -and (Test-Path (Join-Path $dir 'secret.txt')) -and ([IO.File]::ReadAllText((Join-Path $dir 'secret.txt')) -eq 'embedded-secret-ok')
    Add-Check 'off_password_zip' $ok ('exit=' + $r.code + ' sha=' + (Get-Sha256 (Join-Path $dir 'secret.txt')))

    # RAR 回退：受控让首选 7-Zip 失败（只输出 Cannot open the file as archive），
    # 由真实 WinRAR/UnRAR 解出。注意：这不是“兼容性”结论，只验证回退链路。
    $winrarExe = 'C:\Program Files\WinRAR\WinRAR.exe'
    $unrarExe = 'C:\Program Files\WinRAR\UnRAR.exe'
    $hasWinRar = (Test-Path $winrarExe) -or (Test-Path $unrarExe)
    if ($hasRar -and $hasWinRar -and (Test-Path $Ahk2Exe) -and (Test-Path $AutoHotkey)) {
        $stubDir = Join-Path $root 'fake7z'
        New-Item -ItemType Directory $stubDir -Force | Out-Null
        $stubSrc = Join-Path $root 'fake7z.ahk'
        [IO.File]::WriteAllText($stubSrc, "#Requires AutoHotkey v2.0`r`nFileAppend(`"Cannot open the file as archive``n`", `"*`")`r`nExitApp(2)`r`n", [Text.Encoding]::UTF8)
        $stubOut = Join-Path $stubDir '7z.exe'
        $stubArgs = @('/in', ('"' + $stubSrc + '"'), '/out', ('"' + $stubOut + '"'), '/base', ('"' + $AutoHotkey + '"'))
        $stubProc = Start-Process -FilePath $Ahk2Exe -ArgumentList $stubArgs -Wait -PassThru -NoNewWindow
        if ($stubProc.ExitCode -ne 0 -or -not (Test-Path $stubOut)) {
            Add-Check 'rar_fallback_stub_7z' $false '无法编译受控失败的 7z.exe'
        } else {
            Copy-Item $stubOut (Join-Path $stubDir '7zG.exe') -Force
            Copy-Item $stubOut (Join-Path $stubDir '7zFM.exe') -Force
            Add-Check 'rar_fallback_stub_7z' $true ('stub=' + (Get-Sha256 $stubOut))

            $fbSet = @('embeddedAuto=1', 'winrarFallback=1', 'winrarDir=', 'bsdtarFallback=0',
                'resultNotify=0', 'extractPrecheck=0', 'nesting=0', 'nestingMuilt=0', 'partSkip=1',
                'autoUpdate=0', 'mojibakeFix=0', 'hideRunSize=999999', 'logMax=100', ('zipDir=' + $stubDir))
            $fbDir = New-TestApp 'app_rar_fallback' $fbSet

            foreach ($c in @(@('rar_fallback_plain_fake_ext', 'rar5_payload.dat', 'payload.txt', $payloadHash),
                    @('rar_fallback_hp_fake_ext', 'rar5_hp_payload.custom', 'secret.txt', 'embedded-secret-ok'))) {
                $name = $c[0]; $file = $c[1]; $want = $c[2]; $wantHash = $c[3]
                $dir = Join-Path $root ('case_' + $name)
                New-Item -ItemType Directory $dir -Force | Out-Null
                Copy-Item (Join-Path $fix $file) $dir -Force
                $r = Invoke-TestApp $fbDir $dir @() @((Join-Path $dir $file))
                $out = Join-Path $dir $want
                $gotHash = Get-Sha256 $out
                $logPath = Join-Path $fbDir 'SmartZip.log'
                $log = (Test-Path $logPath) ? [IO.File]::ReadAllText($logPath) : ''
                $usedWinrar = [bool]($log -match '（UnRAR）|（WinRAR）')
                $detected = [bool]($log -match '已识别为 RAR[45]，切换到 WinRAR/UnRAR')
                if ($wantHash -match '^[0-9a-f]{64}$') {
                    $ok = $r.code -eq 0 -and (Test-Path $out) -and $gotHash -eq $wantHash
                } else {
                    $ok = $r.code -eq 0 -and (Test-Path $out) -and ([IO.File]::ReadAllText($out) -eq $wantHash)
                }
                $ok = $ok -and $usedWinrar -and $detected
                $fmt = ''
                if ($r.json -match '"embedded":\{"format":"([^"]+)"') { $fmt = $matches[1] }
                Add-Check $name $ok ('exit=' + $r.code + ' embeddedFormat=' + $fmt + ' usedWinrar=' + $usedWinrar + ' sha=' + $gotHash)
            }

            # 只有 WinRAR.exe 可用（没有 UnRAR）时也要能走回退；用 -hp 加密头包验证密码流程
            if (Test-Path $winrarExe) {
                $wrOnly = Join-Path $root 'winrar_only'
                New-Item -ItemType Directory $wrOnly -Force | Out-Null
                Copy-Item $winrarExe (Join-Path $wrOnly 'WinRAR.exe') -Force
                $fbSet2 = @('embeddedAuto=1', 'winrarFallback=1', ('winrarDir=' + $wrOnly), 'bsdtarFallback=0',
                    'resultNotify=0', 'extractPrecheck=0', 'nesting=0', 'nestingMuilt=0', 'partSkip=1',
                    'autoUpdate=0', 'mojibakeFix=0', 'hideRunSize=999999', 'logMax=100', ('zipDir=' + $stubDir))
                $fbWinrarDir = New-TestApp 'app_rar_fallback_winrar' $fbSet2
                $dir = Join-Path $root 'case_rar_fallback_winrar_hp'
                New-Item -ItemType Directory $dir -Force | Out-Null
                Copy-Item (Join-Path $fix 'rar5_hp_payload.custom') $dir -Force
                $r = Invoke-TestApp $fbWinrarDir $dir @() @((Join-Path $dir 'rar5_hp_payload.custom'))
                $out = Join-Path $dir 'secret.txt'
                $log = (Test-Path (Join-Path $fbWinrarDir 'SmartZip.log')) ? [IO.File]::ReadAllText((Join-Path $fbWinrarDir 'SmartZip.log')) : ''
                $ok = $r.code -eq 0 -and (Test-Path $out) -and ([IO.File]::ReadAllText($out) -eq 'embedded-secret-ok') -and
                    ($log -match '（WinRAR）') -and ($log -match '已识别为 RAR5，切换到 WinRAR/UnRAR')
                Add-Check 'rar_fallback_winrar_only_hp' $ok ('exit=' + $r.code + ' sha=' + (Get-Sha256 $out))
            }

            # 首选和后端都不可用（--fallback=none）：明确报“已识别为 RAR…未启用”，不静默
            $dir = Join-Path $root 'case_rar_fallback_disabled'
            New-Item -ItemType Directory $dir -Force | Out-Null
            Copy-Item (Join-Path $fix 'rar5_hp_payload.custom') $dir -Force
            $r = Invoke-TestApp $fbDir $dir @('--fallback=none') @((Join-Path $dir 'rar5_hp_payload.custom'))
            $clear = $r.json -match '已识别为 RAR5' -and $r.json -match '未启用'
            $endNull = $r.json -match '"end":null'
            Add-Check 'rar_fallback_unavailable_message' ($r.code -ne 0 -and -not (Test-Path (Join-Path $dir 'secret.txt')) -and $clear -and $endNull) ('exit=' + $r.code + ' clear=' + $clear + ' endNull=' + $endNull)

            # 普通文件不得误报为 RAR
            $dir = Join-Path $root 'case_rar_fallback_normal_file'
            New-Item -ItemType Directory $dir -Force | Out-Null
            Copy-Item (Join-Path $fix 'plain.mp4') $dir -Force
            $r = Invoke-TestApp $fbDir $dir @() @((Join-Path $dir 'plain.mp4'))
            $misreported = $r.json -match '已识别为 RAR'
            Add-Check 'rar_fallback_no_false_rar' ($r.code -ne 0 -and -not $misreported -and -not (Test-Path (Join-Path $dir 'payload.txt'))) ('exit=' + $r.code + ' misreported=' + $misreported)
        }
    } else {
        Write-Host 'E2E-SKIP|rar_fallback|缺少 WinRAR 或 Ahk2Exe'
    }

    # 所有解压相关用例结束后不能留下本次启动的 7z/7zG/UnRAR/WinRAR
    Start-Sleep -Seconds 1
    $leftover = @(Get-ArchiveProcesses | Where-Object { $_.Id -notin $procSnapshot })
    if ($leftover.Count) {
        Write-Host ('E2E-FAIL|process-cleanup|leftover=' + (($leftover | ForEach-Object { "$($_.Id):$($_.ProcessName)" }) -join ','))
        $e2eFail++
    } else { Write-Host 'E2E-PASS|process-cleanup|no leftover 7z/7zG/UnRAR/WinRAR' }

    # 可选：解压中强杀 SmartZip，验证 Job Object 会带走 7z 子进程
    if ($ProcessCleanup) {
        $bigSrc = Join-Path $root '_slow_big.bin'
        $bigZip = Join-Path $root 'slow.zip'
        fsutil file createnew $bigSrc 1288490188 | Out-Null
        Push-Location $root
        try { & $SevenZip a -tzip -mx=1 $bigZip '_slow_big.bin' | Out-Null }
        finally { Pop-Location; Remove-Item $bigSrc -Force -ErrorAction SilentlyContinue }
        $case = Join-Path $root 'case_kill'
        New-Item -ItemType Directory (Join-Path $case 'out') -Force | Out-Null
        Copy-Item $bigZip $case
        $before = @(Get-ArchiveProcesses | Select-Object -ExpandProperty Id)
        $p = Start-Process -FilePath $savedExe -ArgumentList @('x', '--notify=off', '--layout=direct', ('--output=' + (Join-Path $case 'out')), (Join-Path $case 'slow.zip')) -WorkingDirectory $case -PassThru
        $child = $null
        $deadline = (Get-Date).AddSeconds(8)
        while ((Get-Date) -lt $deadline) {
            $cand = @(Get-ArchiveProcesses | Where-Object { $_.Id -notin $before })
            if ($cand.Count) { $child = $cand[0]; break }
            if ($p.HasExited) { break }
            Start-Sleep -Milliseconds 10
        }
        if ($child) {
            Stop-Process -Id $p.Id -Force
            Start-Sleep -Seconds 2
            $alive = @(Get-Process -Id $child.Id -ErrorAction SilentlyContinue)
            if ($alive.Count) { Write-Host ("E2E-FAIL|forced-kill-cleanup|leftover=" + $child.Id); $e2eFail++ }
            else { Write-Host 'E2E-PASS|forced-kill-cleanup|child brought down with parent' }
        } else {
            Write-Host ('E2E-SKIP|forced-kill-cleanup|child not observed (parentExited=' + $p.HasExited + ')')
            if (-not $p.HasExited) { $p.Kill() }
        }
        Remove-Item $case -Recurse -Force -ErrorAction SilentlyContinue
        Remove-Item $bigZip -Force -ErrorAction SilentlyContinue
    }
}

$totalFail = $scanFail + $sliceFail + $e2eFail
Write-Host ('SUMMARY|scanFail=' + $scanFail + ' slices=' + $sliceCount + ' sliceFail=' + $sliceFail + ' e2e=' + $e2eCount + ' e2eFail=' + $e2eFail)
if (-not $Keep) {
    try { Remove-Item -LiteralPath $root -Recurse -Force } catch { Write-Host ('保留临时目录（删除失败）：' + $root) }
} else {
    Write-Host ('KEEP=' + $root)
}
if ($totalFail -ne 0) { exit 1 }
exit 0
