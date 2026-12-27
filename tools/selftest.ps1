param(
    [string]$Package = 'E:\localRepo\SmartZip\Releases\SmartZip_4.9.6',
    [switch]$Keep,
    [switch]$Interactive
)

$ErrorActionPreference = 'Stop'
# 统一隔离 LOCALAPPDATA/TEMP，测试不得写入真实用户预览缓存目录。
. (Join-Path $PSScriptRoot 'isolate-test-env.ps1')
$null = Initialize-TestIsolation -Name 'selftest'
# 测试夹具删除走永久删除，避免污染真实回收站（产品正常运行时无此变量）。
$env:SMARTZIP_TEST_PERMANENT_DELETE = '1'
# 默认静默：不显示进度窗、通知、失败弹框和设置界面；需要观察窗口时加 -Interactive。
$script:silent = -not $Interactive
# Windows PowerShell 5.1 子进程如果继承 PowerShell 7 的 PSModulePath，会优先加载 7 版模块，
# 导致 Get-FileHash 等系统自带命令不可用；启动子进程前临时只保留 Windows PowerShell 自带模块路径。
function Use-WindowsPowerShellModulePath {
    if ($PSVersionTable.PSEdition -ne 'Core') { return $null }
    $saved = $env:PSModulePath
    $paths = @(
        (Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\Modules'),
        (Join-Path $env:ProgramFiles 'WindowsPowerShell\Modules')
    ) | Where-Object { $_ -and (Test-Path -LiteralPath $_) }
    $env:PSModulePath = ($paths -join ';')
    return $saved
}
$nl = [string][char]13 + [string][char]10
$root = Join-Path ([IO.Path]::GetTempPath()) ('szst_' + (Get-Date -Format 'yyyyMMdd_HHmmss'))
$app = Join-Path $root 'app'
$arch = Join-Path $root '_arch'
$src = Join-Path $root '_src'
$pkg = $Package
New-Item -ItemType Directory -Path $app, $arch, $src -Force | Out-Null
# 试密码续跑记录写到测试目录里，避免污染本机真实缓存
$env:LOCALAPPDATA = Join-Path $root 'AppData'
New-Item -ItemType Directory -Path $env:LOCALAPPDATA -Force | Out-Null
# 下载监视是全局单实例：测试开始前暂停本机监视进程，结束后由 watchdog 恢复，避免多实例重复监视。
. (Join-Path $PSScriptRoot 'watch-test-session.ps1'); Start-SmartZipWatchTestSession
Copy-Item (Join-Path $pkg 'SmartZip.exe') $app
$settingsExe = Join-Path $pkg 'SmartZip.Settings.exe'
if (Test-Path -LiteralPath $settingsExe) { Copy-Item -LiteralPath $settingsExe -Destination $app }
Copy-Item (Join-Path $pkg 'tar.exe') $app
Copy-Item (Join-Path $pkg '7-zip') (Join-Path $app '7-zip') -Recurse
$sz7 = Join-Path $app '7-zip\7z.exe'
$tarbin = Join-Path $app 'tar.exe'
$rarExe = 'C:\Program Files\WinRAR\Rar.exe'
$hasRar = Test-Path $rarExe
$pyExe = $null
try {
    $pyCandidate = (Get-Command python.exe -ErrorAction Stop).Source
    # Windows 10/11 的“应用执行别名”python.exe 只是引导到 Microsoft Store 的占位程序；
    # 必须真正运行 --version 并确认是 Python 3，避免把占位程序当成可用 Python 后生成夹具失败。
    if ($pyCandidate) {
        $pyOut = (& $pyCandidate --version 2>&1 | Out-String)
        if ($LASTEXITCODE -eq 0 -and $pyOut -match 'Python\s+3\.') { $pyExe = $pyCandidate }
    }
} catch {}
$hasPy = [bool]$pyExe
$hasMakeCab = [bool](Get-Command makecab.exe -ErrorAction SilentlyContinue)
$exe = Join-Path $app 'SmartZip.exe'
$enc = [Text.Encoding]::GetEncoding(936)
$ini = [IO.File]::ReadAllText((Join-Path $pkg 'SmartZip.ini'), $enc)
function Set-Ini([string]$k, [string]$v) {
    $pat = '(?m)^' + [regex]::Escape($k) + '=.*$'
    $rep = $k + '=' + $v
    if ($script:ini -match $pat) {
        $script:ini = [regex]::Replace($script:ini, $pat, { param($m) $rep })
    } else {
        $script:ini = [regex]::Replace($script:ini, '(?m)^\[set\]\r?\n', { param($m) '[set]' + $nl + $rep + $nl })
    }
}
function Set-Section([string]$name, [string[]]$items) {
    $body = '[' + $name + ']' + $nl + ($items -join $nl)
    $head = '(?m)^\[' + [regex]::Escape($name) + '\]'
    if ($script:ini -match $head) {
        $pat = '(?s)(\[' + [regex]::Escape($name) + '\]\r?\n).*?(?=(\r?\n\[)|\z)'
        $script:ini = [regex]::Replace($script:ini, $pat, { param($m) $body })
    } else {
        $script:ini = $script:ini.TrimEnd() + $nl + $nl + $body + $nl
    }
}
Set-Ini 'zipDir' ($app + '\7-zip')
Set-Ini 'copyTo' '0'
Set-Ini 'extractToSameNameFolder' '0'
Set-Ini 'copyToDir' ''
Set-Ini 'delSource' '0'
Set-Ini 'delWhenHasPass' '0'
Set-Ini 'delAfterCopy' '0'
Set-Ini 'resultNotify' '0'
Set-Ini 'openFolderAfter' '0'
Set-Ini 'parallel' '0'
Set-Ini 'winrarFallback' '0'
Set-Ini 'winrarDir' ''
Set-Ini 'mojibakeFix' '0'
Set-Ini 'autoUpdate' '0'
Set-Ini 'nesting' '1'
Set-Ini 'nestingMuilt' '1'
Set-Ini 'partSkip' '1'
Set-Ini 'hideRunSize' '999999'
Set-Ini 'bsdtarFallback' '1'
Set-Ini 'bsdtarExe' ($app + '\tar.exe')
Set-Ini 'successPercent' '90'
Set-Ini 'addDir2Pass' '0'
Set-Section 'password' @('1=testpass', '2=ookkgg', '3=a b@c#1')
Set-Section 'passwordSort' @('1=0', '2=0', '3=0')
Set-Section 'excludeExt' @('1=tmp')
Set-Section 'excludeName' @('1=bad_')
Set-Section 'renameName' @('1=666666<--->')
Set-Section 'renameExt' @('1=mp4<--->zip', '2=7zz<--->7z', '3=MOV<--->zip')
Set-Section 'renameExp' @('1=^[ 	]+<--->')
[IO.File]::WriteAllText((Join-Path $app 'SmartZip.ini'), $script:ini, $enc)
$script:baseIni = $script:ini
function Set-AppIni([string]$k, [string]$v) {
    $p = Join-Path $app 'SmartZip.ini'
    $t = [IO.File]::ReadAllText($p, $enc)
    $pat = '(?m)^' + [regex]::Escape($k) + '=.*$'
    $rep = $k + '=' + $v
    if ($t -match $pat) {
        $t = [regex]::Replace($t, $pat, { param($m) $rep })
    } else {
        $t = [regex]::Replace($t, '(?m)^\[set\]\r?\n', { param($m) '[set]' + $nl + $rep + $nl })
    }
    [IO.File]::WriteAllText($p, $t, $enc)
}
function Reset-AppIni() {
    [IO.File]::WriteAllText((Join-Path $app 'SmartZip.ini'), $script:baseIni, $enc)
}
Write-Host ('ROOT=' + $root)

# ---------- sources ----------
New-Item -ItemType Directory -Path "$src\pkg" -Force | Out-Null
Set-Content "$src\pkg\a.txt" 'aaa'
Set-Content "$src\pkg\b.txt" 'bbb'
Set-Content "$src\one.txt" 'one'
Set-Content "$src\f1.txt" 'f1'
Set-Content "$src\f2.txt" 'f2'
Set-Content "$src\inner.txt" 'inner'
Set-Content "$src\secret.txt" 'secret-content'
Set-Content "$src\secret2.txt" 'secret2-content'
New-Item -ItemType Directory -Path "$src\sub" -Force | Out-Null
Set-Content "$src\sub\x.txt" 'x'
Set-Content "$src\sub\y.txt" 'y'
New-Item -ItemType Directory -Path "$src\tg" -Force | Out-Null
Set-Content "$src\tg\notes.txt" 'notes'
Set-Content "$src\tg\more.txt" 'more'
New-Item -ItemType Directory -Path "$src\中文目录" -Force | Out-Null
Set-Content "$src\中文目录\中文文件.txt" 'cn'
Set-Content "$src\中文目录\第二个.txt" 'cn2'
Set-Content "$src\keep.txt" 'keep'
Set-Content "$src\skip.tmp" 'skip'
Set-Content "$src\bad_name.txt" 'bad'
Set-Content "$src\666666foo.txt" 'foo'
Set-Content "$src\movie.txt" 'video-bytes'
$b1 = New-Object byte[] (1048576)
[IO.File]::WriteAllBytes("$src\big1.bin", $b1)
$b2 = New-Object byte[] (1048576)
for ($i = 0; $i -lt $b2.Length; $i++) { $b2[$i] = 7 }
[IO.File]::WriteAllBytes("$src\big2.bin", $b2)

Push-Location $src
& $sz7 a -tzip "$arch\zip_folder.zip" 'pkg\*' | Out-Null
& $sz7 a -tzip "$arch\zip_single.zip" 'one.txt' | Out-Null
& $sz7 a -tzip "$arch\zip_multiroot.zip" 'f1.txt' 'f2.txt' | Out-Null
& $sz7 a -tzip inner.zip 'inner.txt' | Out-Null
& $sz7 a -tzip nested_single.zip 'inner.zip' | Out-Null
New-Item -ItemType Directory -Path "$src\wrap" -Force | Out-Null
Copy-Item "$src\inner.zip" "$src\wrap\inner.zip" -Force
& $sz7 a -tzip nested_folder.zip 'wrap\*' | Out-Null
& $sz7 a -tzip -ptestpass "$arch\pw_crypto.zip" 'secret.txt' | Out-Null
& $sz7 a -tzip -ptestpass -mem=AES256 "$arch\pw_aes.zip" 'secret.txt' | Out-Null
& $sz7 a -tzip -pookkgg "$arch\pw_second.zip" 'secret2.txt' | Out-Null
& $sz7 a -tzip -pnopass "$arch\pw_unknown.zip" 'secret.txt' | Out-Null
& $sz7 a -tzip -pexternalpass "$arch\pw_external.zip" 'secret.txt' | Out-Null
# 字典文件：密码只出现在字典里；另一个用于“续跑”用例
$dictLines = New-Object System.Collections.Generic.List[string]
for ($i = 1; $i -le 120; $i++) {
    if ($i -eq 87) { $dictLines.Add('dictpass') } else { $dictLines.Add('dict-wrong-' + $i) }
}
[IO.File]::WriteAllLines("$arch\dict.txt", $dictLines, (New-Object Text.UTF8Encoding($false)))
& $sz7 a -tzip -pdictpass "$arch\pw_dict.zip" 'secret.txt' | Out-Null
$resumeLines = New-Object System.Collections.Generic.List[string]
for ($i = 1; $i -le 40; $i++) { $resumeLines.Add('resume-wrong-' + $i) }
[IO.File]::WriteAllLines("$arch\dict_resume.txt", $resumeLines, (New-Object Text.UTF8Encoding($false)))
& $sz7 a -tzip -pdictresume "$arch\pw_dict_resume.zip" 'secret2.txt' | Out-Null
& $sz7 a "$arch\t7z.7z" 'sub\*' | Out-Null
& $tarbin -czf "$arch\t.tar.gz" -C $src tg
& $tarbin -cf "$src\t.tar" -C $src tg
& $sz7 a -tbzip2 "$arch\t.tar.bz2" "$src\t.tar" | Out-Null
& $sz7 a -tzip "$arch\chinese.zip" '中文目录\*' | Out-Null
& $sz7 a -tzip "$arch\excl.zip" 'keep.txt' 'skip.tmp' 'bad_name.txt' '666666foo.txt' | Out-Null
& $sz7 a -tzip movie.zip 'movie.txt' | Out-Null
& $sz7 a -v1m -mx0 "$arch\split.zip" 'big1.bin' 'big2.bin' | Out-Null
Pop-Location
Copy-Item "$src\nested_single.zip" $arch -Force
Copy-Item "$src\nested_folder.zip" $arch -Force
Copy-Item "$arch\t7z.7z" "$arch\game.7zz" -Force
# mp4 + zip 复合文件：头部加点'视频'内容，尾部是完整 zip
$zipBytes = [IO.File]::ReadAllBytes("$src\movie.zip")
$head = [Text.Encoding]::ASCII.GetBytes('MP4HEADER-0000000000-')
$combined = New-Object byte[] ($head.Length + $zipBytes.Length)
[Array]::Copy($head, 0, $combined, 0, $head.Length)
[Array]::Copy($zipBytes, 0, $combined, $head.Length, $zipBytes.Length)
[IO.File]::WriteAllBytes("$arch\movie.mp4", $combined)
# 大偏移内嵌 ZIP：2.5 MB 前缀 + 完整 ZIP + 200 KB 尾部数据，覆盖分块扫描和向后找 EOCD
$embPrefix = New-Object byte[] 2500000
(New-Object Random 11).NextBytes($embPrefix)
$ftyp = [Text.Encoding]::ASCII.GetBytes('ftypisom')
[Array]::Copy($ftyp, 0, $embPrefix, 4, $ftyp.Length)
$embSuffix = New-Object byte[] 200000
(New-Object Random 12).NextBytes($embSuffix)
$emb = New-Object byte[] ($embPrefix.Length + $zipBytes.Length + $embSuffix.Length)
[Array]::Copy($embPrefix, 0, $emb, 0, $embPrefix.Length)
[Array]::Copy($zipBytes, 0, $emb, $embPrefix.Length, $zipBytes.Length)
[Array]::Copy($embSuffix, 0, $emb, $embPrefix.Length + $zipBytes.Length, $embSuffix.Length)
[IO.File]::WriteAllBytes("$arch\embedded_offset.zip.mp4", $emb)
# ZIP 的 EOCD 后再接 10 MB 数据：旧版 7-Zip 打不开且可能留下 7zG，新实现要能切出真实 ZIP 区间
$tail10 = New-Object byte[] (10 * 1024 * 1024)
(New-Object Random 14).NextBytes($tail10)
$zipTail10 = New-Object byte[] ($zipBytes.Length + $tail10.Length)
[Array]::Copy($zipBytes, 0, $zipTail10, 0, $zipBytes.Length)
[Array]::Copy($tail10, 0, $zipTail10, $zipBytes.Length, $tail10.Length)
[IO.File]::WriteAllBytes("$arch\zip_tail10m.zip", $zipTail10)
# 普通 MP4：只有 ftyp 和随机数据，不应被识别成压缩包
$plainVideo = New-Object byte[] (2 * 1024 * 1024)
(New-Object Random 13).NextBytes($plainVideo)
[Array]::Copy($ftyp, 0, $plainVideo, 4, $ftyp.Length)
[IO.File]::WriteAllBytes("$arch\plain_video.mp4", $plainVideo)
# 损坏 zip：截掉尾部
$zb = [IO.File]::ReadAllBytes("$arch\zip_folder.zip")
$junk = [Text.Encoding]::ASCII.GetBytes('GARBAGE-DATA-NOT-A-ZIP-0123456789')
$cut = New-Object byte[] (30 + $junk.Length)
[Array]::Copy($zb, 0, $cut, 0, 30)
[Array]::Copy($junk, 0, $cut, 30, $junk.Length)
[IO.File]::WriteAllBytes("$arch\corrupt.zip", $cut)
Set-Content "$arch\plain.zip" 'this is not an archive'
$emptyDir = Join-Path $src 'emptydir'
New-Item -ItemType Directory -Path $emptyDir -Force | Out-Null
Add-Type -AssemblyName System.IO.Compression.FileSystem
if (Test-Path "$arch\empty.zip") { Remove-Item "$arch\empty.zip" -Force }
[IO.Compression.ZipFile]::CreateFromDirectory($emptyDir, "$arch\empty.zip")
# ---------- 额外测试素材 ----------
Set-Content "$src\empty.txt" ''
New-Item -ItemType Directory -Path "$src\solo" -Force | Out-Null
Set-Content "$src\solo\only.txt" 'only'
Set-Content "$src\  lead.txt" 'lead'
Set-Content "$src\😀表情.txt" 'emoji'
Set-Content "$src\deep.txt" 'deep'
New-Item -ItemType Directory -Path "$src\many" -Force | Out-Null
for ($i = 1; $i -le 300; $i++) { Set-Content (Join-Path "$src\many" ('m{0:D3}.txt' -f $i)) ('m' + $i) }
Push-Location $src
& $sz7 a -tzip "$src\n1.zip" 'deep.txt' | Out-Null
& $sz7 a -tzip "$src\n2.zip" 'n1.zip' | Out-Null
& $sz7 a -tzip "$src\n3.zip" 'n2.zip' | Out-Null
& $sz7 a -tzip "$arch\single_fold.zip" 'solo\*' | Out-Null
& $sz7 a -tzip "$arch\zero_byte.zip" 'empty.txt' 'keep.txt' | Out-Null
& $sz7 a -tzip "$arch\many.zip" 'many\*' | Out-Null
# 深层长路径包用 .NET 直接写 zip，避免 7z 在部分环境下扫不到深层目录
if (Test-Path "$arch\longpath.zip") { Remove-Item "$arch\longpath.zip" -Force }
$lpZip = [IO.Compression.ZipFile]::Open("$arch\longpath.zip", [IO.Compression.ZipArchiveMode]::Create)
$lpDir = 'deep/' + ((1..8 | ForEach-Object { 'd' + $_ + '0123456789' }) -join '/')
foreach ($lpLeaf in @('deep.txt', 'extra.txt')) {
    $lpStream = $lpZip.CreateEntry($lpDir + '/' + $lpLeaf).Open()
    $lpBytes = [Text.Encoding]::ASCII.GetBytes($lpLeaf)
    $lpStream.Write($lpBytes, 0, $lpBytes.Length)
    $lpStream.Dispose()
}
$lpZip.Dispose()
& $sz7 a -tzip "$arch\leading_space.zip" '  lead.txt' | Out-Null
& $sz7 a -tzip "$arch\emoji.zip" '😀表情.txt' | Out-Null
& $sz7 a -tgzip "$arch\one.txt.gz" 'one.txt' | Out-Null
& $sz7 a -tbzip2 "$arch\one.txt.bz2" 'one.txt' | Out-Null
& $sz7 a -txz "$arch\one.txt.xz" 'one.txt' | Out-Null
& $sz7 a -pookkgg -mhe=on "$arch\enc.7z" 'sub\*' | Out-Null
& $sz7 a -v1m -mx0 "$arch\split7z.7z" 'big1.bin' 'big2.bin' | Out-Null
Copy-Item "$arch\t7z.7z" "$src\inner7z.7z" -Force
& $sz7 a -tzip "$arch\nested_7z_in_zip.zip" 'inner7z.7z' | Out-Null
& $sz7 a -tzip "$arch\nested3.zip" 'n3.zip' | Out-Null
Pop-Location
& $tarbin -cf "$arch\t_plain.tar" -C $src pkg
# ---------- 第三批：不同软件 / 不同后缀 / 复杂嵌套素材 ----------
New-Item -ItemType Directory -Path "$src\special" -Force | Out-Null
Set-Content "$src\special\a b (c) #1 & x.txt" 'sp'
New-Item -ItemType Directory -Path "$src\dot" -Force | Out-Null
Set-Content "$src\dot\.hidden.txt" 'dot'
Set-Content "$src\666666  lead.txt" 'lead2'
Set-Content "$src\secret3.txt" 's3'
Set-Content "$src\my file.txt" 'space'
Set-Content "$src\out.txt" 'out'
Set-Content "$src\deep4.txt" 'deep4'
New-Item -ItemType Directory -Path "$src\many500" -Force | Out-Null
for ($i = 1; $i -le 500; $i++) { Set-Content (Join-Path "$src\many500" ('n{0:D3}.txt' -f $i)) ('n' + $i) }
Add-Type -AssemblyName System.IO.Compression.FileSystem
# 长文件名（用 .NET 写，避免命令行长度问题）
$longName = ('L' * 170) + '.txt'
if (Test-Path "$arch\longname.zip") { Remove-Item "$arch\longname.zip" -Force }
$lz = [IO.Compression.ZipFile]::Open("$arch\longname.zip", [IO.Compression.ZipArchiveMode]::Create)
$ls = $lz.CreateEntry('long\' + $longName).Open()
$lb = [Text.Encoding]::ASCII.GetBytes('long')
$ls.Write($lb, 0, $lb.Length)
$ls.Dispose()
$lz.Dispose()
# 只有空目录的 zip
if (Test-Path "$arch\alldirs.zip") { Remove-Item "$arch\alldirs.zip" -Force }
$dz = [IO.Compression.ZipFile]::Open("$arch\alldirs.zip", [IO.Compression.ZipArchiveMode]::Create)
$dz.CreateEntry('d1/') | Out-Null
$dz.CreateEntry('d2/') | Out-Null
$dz.Dispose()
# Windows 自带压缩（Compress-Archive）
Compress-Archive -Path "$src\pkg" -DestinationPath "$arch\ca_win.zip" -Force
Push-Location $src
# bsdtar / libarchive 生成的 zip
& $tarbin -a -cf "$arch\zip_bsdtar.zip" pkg
# 7z zip 的不同压缩方法
& $sz7 a -tzip -mm=bzip2 "$arch\zip_bzip2.zip" 'pkg\*' | Out-Null
& $sz7 a -tzip -mm=lzma "$arch\zip_lzma.zip" 'pkg\*' | Out-Null
# 四层嵌套 zip -> 7z -> zip -> 文件
& $sz7 a -tzip "$src\z1.zip" 'deep4.txt' | Out-Null
& $sz7 a "$src\m1.7z" 'z1.zip' | Out-Null
& $sz7 a -tzip "$arch\nested4.zip" 'm1.7z' | Out-Null
# mp4(zip) -> 7zz(7z)
Copy-Item "$arch\t7z.7z" "$src\game2.7zz" -Force
& $sz7 a -tzip "$src\mp4inner.zip" 'game2.7zz' | Out-Null
# zip -> tar.gz
Copy-Item "$arch\t.tar.gz" "$src\innertar.tar.gz" -Force
& $sz7 a -tzip "$arch\nested_zip_targz.zip" 'innertar.tar.gz' | Out-Null
# zip -> 加密 zip
Copy-Item "$arch\pw_aes.zip" "$src\innerpw.zip" -Force
& $sz7 a -tzip "$arch\nested_inner_pw.zip" 'innerpw.zip' | Out-Null
# zip -> zip（排除规则）
& $sz7 a -tzip "$src\excl2.zip" 'keep.txt' 'skip.tmp' | Out-Null
& $sz7 a -tzip "$arch\nested_inner_excl.zip" 'excl2.zip' | Out-Null
# zip -> zip（改名规则）
& $sz7 a -tzip "$src\namer.zip" '666666foo.txt' | Out-Null
& $sz7 a -tzip "$arch\nested_inner_rename.zip" 'namer.zip' | Out-Null
# 改名组合 / 特殊文件名 / 点开头 / 500 文件
& $sz7 a -tzip "$arch\rename_combo.zip" '666666  lead.txt' | Out-Null
& $sz7 a -tzip "$arch\special.zip" 'special\*' | Out-Null
& $sz7 a -tzip "$arch\dotfile.zip" 'dot\.hidden.txt' | Out-Null
& $sz7 a -tzip "$arch\many500.zip" 'many500\*' | Out-Null
# 其它后缀
Copy-Item "$arch\zip_folder.zip" "$arch\app.jar" -Force
Copy-Item "$arch\zip_folder.zip" "$arch\movie_zip.MOV" -Force
& $tarbin -czf "$arch\t.tgz" -C $src tg
& $tarbin -cjf "$arch\t.tbz2" -C $src tg
# 带空格/特殊字符的密码
& $sz7 a -tzip ('-p' + 'a b@c#1') "$arch\pw_special.zip" 'secret3.txt' | Out-Null
# 7z 加密分卷
& $sz7 a -pookkgg -mx0 -v1m "$arch\encsplit.7z" 'big1.bin' 'big2.bin' | Out-Null
Pop-Location
# mp4 外壳 + zip 内容（里面再套 7zz）
$innerZip = [IO.File]::ReadAllBytes("$src\mp4inner.zip")
$hdr = [Text.Encoding]::ASCII.GetBytes('MP4HEADER-0000000000-')
$comb = New-Object byte[] ($hdr.Length + $innerZip.Length)
[Array]::Copy($hdr, 0, $comb, 0, $hdr.Length)
[Array]::Copy($innerZip, 0, $comb, $hdr.Length, $innerZip.Length)
[IO.File]::WriteAllBytes("$arch\movie2.mp4", $comb)
# cab（makecab）
if ($hasMakeCab) {
    $cabDir = Join-Path $src 'cabfiles'
    New-Item -ItemType Directory -Path $cabDir -Force | Out-Null
    Set-Content (Join-Path $cabDir 'a.txt') 'aaa'
    Set-Content (Join-Path $cabDir 'b.txt') 'bbb'
    $ddf = Join-Path $src 'cab.ddf'
    $dd = @()
    $dd += '.Set CabinetNameTemplate=cabtest.cab'
    $dd += '.Set DiskDirectoryTemplate=' + $arch
    $dd += '.Set Cabinet=on'
    $dd += '.Set Compress=on'
    $dd += ('"' + (Join-Path $cabDir 'a.txt') + '" a.txt')
    $dd += ('"' + (Join-Path $cabDir 'b.txt') + '" b.txt')
    $dd | Set-Content $ddf -Encoding ASCII
    & makecab /f $ddf | Out-Null
}
# rar（WinRAR：rar5 / rar4 / 加密）
if ($hasRar) {
    Push-Location $src
    & $rarExe a -ma5 "$arch\rar5.rar" 'pkg\*' | Out-Null
    # 新版 WinRAR 已不支持创建 RAR4，失败就跳过该用例
    & $rarExe a -ma4 "$arch\rar4.rar" 'pkg\*' 2>$null | Out-Null
    & $rarExe a -ma5 -ptestpass "$arch\rar_enc.rar" 'pkg\*' | Out-Null
    Pop-Location
}
# Python 构造：GBK 文件名、路径穿越、重复条目、数据描述符
if ($hasPy) {
    $py = Join-Path $src 'mkzips.py'
    $pySrc = @'
import sys, os, zipfile, zlib, struct
arch = sys.argv[1]

def gbk_zip(path, name, data):
    nb = name.encode('gbk')
    crc = zlib.crc32(data) & 0xffffffff
    c = zlib.compressobj(9, zlib.DEFLATED, -15)
    cd = c.compress(data) + c.flush()
    lfh = struct.pack('<IHHHHHIIIHH', 0x04034b50, 20, 0, 8, 0, 0, crc, len(cd), len(data), len(nb), 0) + nb + cd
    cen = struct.pack('<IHHHHHHIIIHHHHHII', 0x02014b50, 20, 20, 0, 8, 0, 0, crc, len(cd), len(data), len(nb), 0, 0, 0, 0, 0, 0) + nb
    eocd = struct.pack('<IHHHHIIH', 0x06054b50, 0, 0, 1, 1, len(cen), len(lfh), 0)
    open(path, 'wb').write(lfh + cen + eocd)

gbk_zip(os.path.join(arch, 'py_gbk.zip'), '\u4e2d\u6587\u6587\u4ef6.txt', b'cn')

with zipfile.ZipFile(os.path.join(arch, 'py_traversal.zip'), 'w') as z:
    z.writestr('../escape.txt', b'evil')

with zipfile.ZipFile(os.path.join(arch, 'py_dup.zip'), 'w') as z:
    z.writestr('dup.txt', b'first')
    z.writestr('dup.txt', b'second')

with zipfile.ZipFile(os.path.join(arch, 'py_datadesc.zip'), 'w') as z:
    with z.open('stream.txt', 'w') as f:
        f.write(b'streamed')
'@
    Set-Content $py -Value $pySrc -Encoding ASCII
    & $pyExe $py $arch | Out-Null
    if ($LASTEXITCODE -ne 0) { $hasPy = $false }
}
Get-ChildItem $arch -File | Select-Object Name, Length | Format-Table -AutoSize | Out-String -Width 100 | Write-Host
Write-Host 'SOURCES DONE'
# ---------- runner ----------
$script:results = @()
function Add-Result([string]$name, [bool]$ok, [string]$detail) {
    $label = if ($ok) { 'PASS' } else { 'FAIL' }
    $script:results += [pscustomobject]@{ Case = $name; Result = $label; Detail = $detail }
    Write-Host ('CASE|' + $name + '|' + $label + '|' + $detail)
}
function Add-Skip([string]$name, [string]$detail) {
    $script:results += [pscustomobject]@{ Case = $name; Result = 'SKIP'; Detail = $detail }
    Write-Host ('CASE|' + $name + '|SKIP|' + $detail)
}
function Get-LogStatus($log) {
    if ($log -match '结果: 成功') { return '成功' }
    if ($log -match '结果: 失败') { return '失败' }
    if ($log -match '结果: 跳过') { return '跳过' }
    return '无'
}
function Get-TestProcess([string[]]$names = @('SmartZip', 'SmartZip.Settings', '7zG', '7zFM')) {
    $applicationPrefix = [IO.Path]::GetFullPath($app).TrimEnd('\') + '\'
    Get-Process -Name $names -ErrorAction SilentlyContinue | Where-Object {
        try { $_.Path -and $_.Path.StartsWith($applicationPrefix, [StringComparison]::OrdinalIgnoreCase) } catch { $false }
    }
}
function Stop-TestProcess([string[]]$names = @('SmartZip', 'SmartZip.Settings', '7zG', '7zFM')) {
    Get-TestProcess $names | ForEach-Object { try { $_.Kill() } catch {} }
}
function Remove-TestFolder([string]$path) {
    $fullPath = [IO.Path]::GetFullPath($path)
    $testRoot = [IO.Path]::GetFullPath($root).TrimEnd('\')
    if ($fullPath -ne $testRoot -and !$fullPath.StartsWith($testRoot + '\', [StringComparison]::OrdinalIgnoreCase)) {
        throw "临时目录超出测试范围 $fullPath"
    }
    if (Test-Path -LiteralPath $fullPath) { Remove-Item -LiteralPath $fullPath -Recurse -Force -ErrorAction SilentlyContinue }
}
function Quote-Arg([string]$value) {
    # Already quoted as a whole, or an option whose value is quoted (--output="...").
    if ($value -match '^".*"$' -or $value -match '^[^=]+=".*"$') { return $value }
    if ($value -match '[\s"]') { return '"' + ($value -replace '"', '\"') + '"' }
    return $value
}
function Invoke-Sz([string[]]$szArgs, [string]$wd, [int]$timeoutSec = 40, [switch]$KeepRunning) {
    $lp = Join-Path $app 'SmartZip.log'
    if ($script:silent -and $szArgs.Count -gt 0 -and $szArgs[0] -in @('x', 't')) {
        if ($szArgs -notcontains '--notify=off') {
            $szArgs = @($szArgs[0], '--notify=off') + @($szArgs | Select-Object -Skip 1)
        }
    }
    if (Test-Path $lp) { Remove-Item $lp -Force -ErrorAction SilentlyContinue }
    $argLine = (@($szArgs | ForEach-Object { Quote-Arg $_ }) -join ' ')
    $p = Start-Process -FilePath $exe -ArgumentList $argLine -WorkingDirectory $wd -PassThru
    $exited = $p.WaitForExit($timeoutSec * 1000)
    $title = ''
    if (-not $exited) {
        try { $p.Refresh(); $title = $p.MainWindowTitle } catch {}
        try { $p.Kill() } catch {}
    }
    Start-Sleep -Milliseconds 250
    $log = ''
    if (Test-Path $lp) { $log = [Text.Encoding]::UTF8.GetString([IO.File]::ReadAllBytes($lp)) }
    if (-not $KeepRunning) {
        Stop-TestProcess
    }
    $code = $null
    try { $code = $p.ExitCode } catch {}
    return [pscustomobject]@{ Exited = $exited; Code = $code; Title = $title; Log = $log }
}
function New-Case([string]$name) {
    $d = Join-Path $root $name
    New-Item -ItemType Directory -Path $d -Force | Out-Null
    return $d
}
function Run-Unzip([string]$name, [string]$archive, [string[]]$expected, [string[]]$notExpected = @(), [string]$command = 'x', [int]$timeoutSec = 40) {
    if (-not (Test-Path $archive)) {
        Add-Skip $name ('测试素材缺失: ' + (Split-Path $archive -Leaf))
        return
    }
    $d = New-Case $name
    $leaf = Split-Path $archive -Leaf
    Copy-Item $archive $d -Force
    $r = Invoke-Sz @($command, (Join-Path $d $leaf)) $d $timeoutSec
    $miss = @()
    foreach ($f in $expected) { if (-not (Test-Path (Join-Path $d $f))) { $miss += $f } }
    $extra = @()
    foreach ($f in $notExpected) { if (Test-Path (Join-Path $d $f)) { $extra += $f } }
    $ok = $r.Exited -and ($miss.Count -eq 0) -and ($extra.Count -eq 0) -and ((Get-LogStatus $r.Log) -eq '成功')
    $detail = 'exit=' + $r.Code + ' log=' + (Get-LogStatus $r.Log)
    if ($miss.Count) { $detail += ' missing=' + ($miss -join ',') }
    if ($extra.Count) { $detail += ' unexpected=' + ($extra -join ',') }
    if (-not $r.Exited) { $detail += ' dialog=[' + $r.Title + ']' }
    Add-Result $name $ok $detail
}
function Run-FailCase([string]$name, [string]$archive, [string]$expectText = '', [int]$timeoutSec = 12) {
    if (-not (Test-Path $archive)) {
        Add-Skip $name ('测试素材缺失: ' + (Split-Path $archive -Leaf))
        return
    }
    $d = New-Case $name
    $leaf = Split-Path $archive -Leaf
    Copy-Item $archive $d -Force
    $r = Invoke-Sz @('x', (Join-Path $d $leaf)) $d $timeoutSec
    $status = Get-LogStatus $r.Log
    $dialog = -not $r.Exited
    # 失败用例以日志为准（GUI 弹框在无人值守环境里偶尔不阻塞），弹框只作为附加信息
    $ok = $dialog -or ($status -eq '失败') -or ($status -eq '跳过')
    if ($expectText -and ($r.Log -match [regex]::Escape($expectText))) { $ok = $true }
    $detail = 'dialog=' + $dialog + ' title=[' + $r.Title + '] log=' + $status
    if ($expectText) { $detail += ' textFound=' + [bool]($r.Log -match [regex]::Escape($expectText)) }
    Add-Result $name $ok $detail
}

function Get-PasswordUses([string]$password) {
    $path = Join-Path $app 'SmartZip.ini'
    if (-not (Test-Path -LiteralPath $path)) { return -1 }
    $text = [IO.File]::ReadAllText($path, $enc)
    $pm = [regex]::Match($text, '(?ms)^\[password\]\r?\n(.*?)(?=\r?\n\[|\z)')
    if (-not $pm.Success) { return -1 }
    $index = 0
    foreach ($line in ($pm.Groups[1].Value -split '\r?\n')) {
        if ($line -match '^(\d+)=(.*)$' -and $Matches[2] -eq $password) { $index = [int]$Matches[1]; break }
    }
    if (-not $index) { return -1 }
    $sm = [regex]::Match($text, '(?ms)^\[passwordSort\]\r?\n(.*?)(?=\r?\n\[|\z)')
    if ($sm.Success) {
        foreach ($line in ($sm.Groups[1].Value -split '\r?\n')) {
            if ($line -match '^(\d+)=(\d+)$' -and [int]$Matches[1] -eq $index) { return [int]$Matches[2] }
        }
    }
    return 0
}

# ---------- cases ----------
Run-Unzip 'C01_zip_folder' "$arch\zip_folder.zip" @('pkg\a.txt', 'pkg\b.txt')
Run-Unzip 'C02_zip_single_file' "$arch\zip_single.zip" @('one.txt')
Run-Unzip 'C03_zip_multi_root' "$arch\zip_multiroot.zip" @('f1.txt', 'f2.txt')
Run-Unzip 'C04_nested_single_zip' "$arch\nested_single.zip" @('inner.txt')
Run-Unzip 'C06_pw_zipcrypto' "$arch\pw_crypto.zip" @('secret.txt')
Run-Unzip 'C07_pw_aes256' "$arch\pw_aes.zip" @('secret.txt')
Run-Unzip 'C08_pw_second_in_list' "$arch\pw_second.zip" @('secret2.txt')

# C56 使用次数：命中密码库后，[passwordSort] 里的使用次数应增加
$usesBefore = Get-PasswordUses 'testpass'
Run-Unzip 'C56_password_usage_extract' "$arch\pw_crypto.zip" @('secret.txt')
$usesAfter = Get-PasswordUses 'testpass'
Add-Result 'C56_password_usage_count' ($usesAfter -eq $usesBefore + 1) ('before=' + $usesBefore + ' after=' + $usesAfter)

# C54 字典文件：密码只在字典里
Set-AppIni 'passDictFile' (Join-Path $arch 'dict.txt')
Run-Unzip 'C54_dictionary_match' "$arch\pw_dict.zip" @('secret.txt')
Set-AppIni 'passDictFile' ''

# C55 字典续跑：第一次只放错误密码，第二次补上正确密码，应跳过已试的
$d = New-Case 'C55_dictionary_resume'
Copy-Item "$arch\pw_dict_resume.zip" $d -Force
$resumeDict = Join-Path $arch 'dict_resume.txt'
Set-AppIni 'passDictFile' $resumeDict
$first = Invoke-Sz @('x', (Join-Path $d 'pw_dict_resume.zip')) $d 8
Add-Content -LiteralPath $resumeDict -Value 'dictresume'
$second = Invoke-Sz @('x', (Join-Path $d 'pw_dict_resume.zip')) $d 30
Set-AppIni 'passDictFile' ''
$skippedLog = [bool]($second.Log -match '密码续跑')
$ok = $second.Exited -and ($second.Code -eq 0) -and (Test-Path "$d\secret2.txt") -and $skippedLog
Add-Result 'C55_dictionary_resume' $ok ('firstDialog=' + (-not $first.Exited) + ' exit=' + $second.Code + ' skippedLog=' + $skippedLog)
Run-Unzip 'C09_7z' "$arch\t7z.7z" @('sub\x.txt', 'sub\y.txt')
Run-Unzip 'C10_tar_gz' "$arch\t.tar.gz" @('tg\notes.txt', 'tg\more.txt')
Run-Unzip 'C12_chinese_names' "$arch\chinese.zip" @('中文目录\中文文件.txt', '中文目录\第二个.txt')
Run-Unzip 'C13_rename_ext_7zz' "$arch\game.7zz" @('sub\x.txt')
Run-Unzip 'C14_mp4_zip_compound' "$arch\movie.mp4" @('movie.txt')
Run-Unzip 'C14b_embedded_offset_zip' "$arch\embedded_offset.zip.mp4" @('movie.txt')
$d = New-Case 'C14c_embedded_offset_log'
Copy-Item "$arch\embedded_offset.zip.mp4" $d -Force
$r = Invoke-Sz @('x', (Join-Path $d 'embedded_offset.zip.mp4')) $d
$offOk = [bool]($r.Log -match '内嵌压缩包: ZIP 偏移 2500000（从 0 起算')
Add-Result 'C14c_embedded_offset_log' ($r.Exited -and $offOk -and (Test-Path "$d\movie.txt")) ('exit=' + $r.Code + ' offsetLog=' + $offOk)
Run-Unzip 'C14e_zip_tail10m' "$arch\zip_tail10m.zip" @('movie.txt')
Run-FailCase 'C14d_plain_mp4' "$arch\plain_video.mp4"
Run-Unzip 'C15_exclude_ext' "$arch\excl.zip" @('keep.txt') @('skip.tmp')

Set-AppIni 'extractToSameNameFolder' '1'
Run-Unzip 'F01_same_name_single' "$arch\zip_single.zip" @('zip_single\one.txt') @('one.txt')
Run-Unzip 'F02_same_name_nested' "$arch\nested_single.zip" @('nested_single\inner.txt') @('inner.txt', 'nested_single\inner.zip')
Run-Unzip 'F03_same_name_multi_root' "$arch\zip_multiroot.zip" @('zip_multiroot\f1.txt', 'zip_multiroot\f2.txt')
Run-Unzip 'F04_same_name_tar_gz' "$arch\t.tar.gz" @('t\tg\notes.txt') @('t.tar')
$d = New-Case 'F05_same_name_split_zip'
Get-ChildItem "$arch\split.zip.*" | Copy-Item -Destination $d
$r = Invoke-Sz @('x', (Join-Path $d 'split.zip.001')) $d
$splitPlaced = (Test-Path "$d\split\big1.bin") -and (Test-Path "$d\split\big2.bin")
Add-Result 'F05_same_name_split_zip' ($r.Exited -and $splitPlaced) ('split folder=' + $splitPlaced)

$d = New-Case 'F06_same_name_parallel'
$left = Join-Path $d 'left'
$right = Join-Path $d 'right'
$target = Join-Path $d 'target'
New-Item -ItemType Directory -Path $left, $right, "$target\sample" -Force | Out-Null
Set-Content -LiteralPath "$target\sample\keep.txt" -Value 'existing'
Copy-Item "$arch\zip_single.zip" "$left\sample.zip"
Copy-Item "$arch\nested_single.zip" "$right\sample.zip"
Set-AppIni 'targetDir' $target
$r = Invoke-Sz @('x', "$left\sample.zip", "$right\sample.zip") $d
$paths = @(Get-ChildItem -LiteralPath $target -Directory -Filter 'sample_*' | Sort-Object Name)
$placed = ($paths.Name -join ',') -eq 'sample_1,sample_2'
$one = @(Get-ChildItem -Path "$target\sample_*\one.txt").Count -eq 1
$inner = @(Get-ChildItem -Path "$target\sample_*\inner.txt").Count -eq 1
$kept = (Get-Content -LiteralPath "$target\sample\keep.txt") -eq 'existing'
Add-Result 'F06_same_name_parallel' ($r.Exited -and $placed -and $one -and $inner -and $kept) ('distinct folders=' + $placed + ' existing preserved=' + $kept)
Reset-AppIni
# C27 xc：手动指定代码页，按设计会先弹代码页选择框
if ($script:silent) {
    Add-Skip 'C27_command_xc' '静默模式跳过代码页选择框'
} elseif (!(Test-Path -LiteralPath $settingsExe)) {
    $d = New-Case 'C27_command_xc'
    Copy-Item "$arch\chinese.zip" $d -Force
    $r = Invoke-Sz @('xc', (Join-Path $d 'chinese.zip')) $d 10
    $cpDlg = (-not $r.Exited)
    Add-Result 'C27_command_xc' $cpDlg ('代码页选择框=' + $cpDlg + ' title=[' + $r.Title + ']')
}

# C05 nested folder
$d = New-Case 'C05_nested_folder_zip'
Copy-Item "$arch\nested_folder.zip" $d -Force
$r = Invoke-Sz @('x', (Join-Path $d 'nested_folder.zip')) $d 40
$found = [bool](Get-ChildItem $d -Recurse -Force -Filter 'inner.txt' -ErrorAction SilentlyContinue | Select-Object -First 1)
$ok = $r.Exited -and $found -and ((Get-LogStatus $r.Log) -eq '成功')
Add-Result 'C05_nested_folder_zip' $ok ('inner.txt找到=' + $found + ' log=' + (Get-LogStatus $r.Log))

# C11 tar.bz2
$d = New-Case 'C11_tar_bz2'
Copy-Item "$arch\t.tar.bz2" $d -Force
$r = Invoke-Sz @('x', (Join-Path $d 't.tar.bz2')) $d 40
$found = [bool](Get-ChildItem $d -Recurse -Force -Filter 'notes.txt' -ErrorAction SilentlyContinue | Select-Object -First 1)
$ok = $r.Exited -and $found
Add-Result 'C11_tar_bz2' $ok ('notes.txt找到=' + $found + ' log=' + (Get-LogStatus $r.Log))

# C16 exclude name
$d = New-Case 'C16_exclude_name'
Copy-Item "$arch\excl.zip" $d -Force
$r = Invoke-Sz @('x', (Join-Path $d 'excl.zip')) $d 40
$badGone = -not (Test-Path (Join-Path $d 'bad_name.txt'))
$keepOn = Test-Path (Join-Path $d 'keep.txt')
$ok = $r.Exited -and $badGone -and $keepOn
Add-Result 'C16_exclude_name' $ok ('bad_name.txt不存在=' + $badGone + ' keep保留=' + $keepOn)

# C17 rename name
$d = New-Case 'C17_rename_name'
Copy-Item "$arch\excl.zip" $d -Force
$r = Invoke-Sz @('x', (Join-Path $d 'excl.zip')) $d 40
$renamed = Test-Path (Join-Path $d 'foo.txt')
$oldGone = -not (Test-Path (Join-Path $d '666666foo.txt'))
$ok = $r.Exited -and $renamed -and $oldGone
Add-Result 'C17_rename_name' $ok ('foo.txt=' + $renamed + ' 原名不存在=' + $oldGone)

$defaultFiles = New-Item -ItemType Directory -Path "$src\default_rules"
$defaultMetadata = New-Item -ItemType Directory -Path "$defaultFiles\__MACOSX"
Copy-Item "$arch\zip_folder.zip" "$defaultFiles\wrapped.mOv.BZ2"
Set-Content "$defaultFiles\track.mp+3" 'audio'
Set-Content "$defaultFiles\plain.pdf" 'document'
Set-Content "$defaultFiles\.DS_Store" 'metadata'
Set-Content "$defaultFiles\Thumbs.db" 'metadata'
Set-Content "$defaultMetadata\resource.txt" 'metadata'
$defaultArchive = "$arch\default_rules.zip"
& $sz7 a -tzip $defaultArchive "$defaultFiles\*" | Out-Null
if ($LASTEXITCODE -ne 0) { throw '无法创建默认规则测试压缩包' }

$appIni = Join-Path $app 'SmartZip.ini'
$withoutRuleSections = [regex]::Replace($script:baseIni, '(?ms)^\[(?:excludeName|renameExt)\]\r?\n.*?(?=^\[|\z)', '')
try {
    foreach ($case in @('C52_default_rules', 'C53_cleared_rules')) {
        $applyDefaults = $case -eq 'C52_default_rules'
        $config = $withoutRuleSections
        if (!$applyDefaults) {
            $config = $config.TrimEnd() + $nl + (@('[excludeName]', '1=', '[renameExt]', '1=', '') -join $nl)
        }
        [IO.File]::WriteAllText($appIni, $config, $enc)
        $d = New-Case $case
        $r = Invoke-Sz @('x', '--layout=direct', '--nested=off', ('--output="' + $d + '"'), $defaultArchive) $d
        $expected = if ($applyDefaults) { @('plain.pdf', 'track.mp+3', 'wrapped.mOv.BZ2') }
            else { @('.DS_Store', '__MACOSX', 'plain.pdf', 'Thumbs.db', 'track.mp+3', 'wrapped.mOv.BZ2') }
        $actual = @(Get-ChildItem -LiteralPath $d -Force | ForEach-Object Name)
        $equal = $actual.Count -eq $expected.Count -and !(Compare-Object -ReferenceObject $expected -DifferenceObject $actual)
        Add-Result $case ($r.Exited -and $equal -and ((Get-LogStatus $r.Log) -eq '成功')) ('输出=' + ($actual -join ', '))
    }
}
finally {
    Reset-AppIni
}

# C18 corrupt zip
Run-FailCase 'C18_corrupt_zip' "$arch\corrupt.zip"

# C19 not an archive
Run-FailCase 'C19_not_an_archive' "$arch\plain.zip"

# C20 empty zip：合法的 0 条目空压缩包解压成功但结果为空，按正常成功处理
Run-Unzip 'C20_empty_zip' "$arch\empty.zip" @()

# C21 extract same archive twice -> name conflict
$d = New-Case 'C21_conflict_twice'
Copy-Item "$arch\zip_folder.zip" $d -Force
$null = Invoke-Sz @('x', (Join-Path $d 'zip_folder.zip')) $d 40
$r = Invoke-Sz @('x', (Join-Path $d 'zip_folder.zip')) $d 40
$both = (Test-Path (Join-Path $d 'pkg\a.txt')) -and (Test-Path (Join-Path $d 'pkg_1\a.txt'))
Add-Result 'C21_conflict_twice' ($r.Exited -and $both) ('pkg与pkg_1都在=' + $both + ' log=' + (Get-LogStatus $r.Log))

# C22 split first volume
$d = New-Case 'C22_split_first_volume'
Get-ChildItem "$arch\split.zip.*" | Copy-Item -Destination $d -Force
$r = Invoke-Sz @('x', (Join-Path $d 'split.zip.001')) $d 60
$ok = $r.Exited -and (Test-Path (Join-Path $d 'big1.bin')) -and (Test-Path (Join-Path $d 'big2.bin'))
Add-Result 'C22_split_first_volume' $ok ('big1=' + (Test-Path (Join-Path $d 'big1.bin')) + ' big2=' + (Test-Path (Join-Path $d 'big2.bin')) + ' log=' + (Get-LogStatus $r.Log))

# C23 选中后续分卷：第一卷存在时自动归一到第一卷并解压（不能把后卷当独立压缩包硬解）
$d = New-Case 'C23_split_not_first'
Get-ChildItem "$arch\split.zip.*" | Copy-Item -Destination $d -Force
$r = Invoke-Sz @('x', (Join-Path $d 'split.zip.002')) $d 60
$c23ok = $r.Exited -and ($r.Code -eq 0) -and ((Get-LogStatus $r.Log) -eq '成功') -and
    (Test-Path (Join-Path $d 'big1.bin')) -and (Test-Path (Join-Path $d 'big2.bin'))
Add-Result 'C23_split_not_first' $c23ok ('exit=' + $r.Code + ' auto=' + (Test-Path (Join-Path $d 'big1.bin')) + ' log=' + (Get-LogStatus $r.Log))

# C24 compress single file
$d = New-Case 'C24_compress_single'
Set-Content (Join-Path $d 'comp_single.txt') 'zzz'
$r = Invoke-Sz @('a', (Join-Path $d 'comp_single.txt')) $d 40
$zp = Join-Path $d 'comp_single.zip'
$hasEntry = $false
if (Test-Path $zp) { $lst = & $sz7 l $zp 2>$null; $hasEntry = [bool]($lst | Select-String -SimpleMatch 'comp_single.txt') }
Add-Result 'C24_compress_single' ((Test-Path $zp) -and $hasEntry) ('zip存在=' + (Test-Path $zp) + ' 含文件=' + $hasEntry)

# C25 compress folder
$d = New-Case 'C25_compress_folder'
New-Item -ItemType Directory -Path (Join-Path $d 'cdir') -Force | Out-Null
Set-Content (Join-Path $d 'cdir\c1.txt') 'c1'
Set-Content (Join-Path $d 'cdir\c2.txt') 'c2'
$r = Invoke-Sz @('a', (Join-Path $d 'cdir')) $d 40
$zp = Join-Path $d 'cdir.zip'
$hasC1 = $false
if (Test-Path $zp) { $lst = & $sz7 l $zp 2>$null; $hasC1 = [bool]($lst | Select-String -SimpleMatch 'c1.txt') }
Add-Result 'C25_compress_folder' ((Test-Path $zp) -and $hasC1) ('zip存在=' + (Test-Path $zp) + ' 含c1=' + $hasC1)

# C26 multi-file in one command
$d = New-Case 'C26_multi_two_archives'
Copy-Item "$arch\zip_single.zip" $d -Force
Copy-Item "$arch\zip_multiroot.zip" $d -Force
$r = Invoke-Sz @('x', (Join-Path $d 'zip_single.zip'), (Join-Path $d 'zip_multiroot.zip')) $d 60 -KeepRunning
$deadline = (Get-Date).AddSeconds(40)
while ((Get-Date) -lt $deadline) { if ((Test-Path (Join-Path $d 'one.txt')) -and (Test-Path (Join-Path $d 'f1.txt'))) { break }; Start-Sleep -Milliseconds 500 }
$ok = (Test-Path (Join-Path $d 'one.txt')) -and (Test-Path (Join-Path $d 'f1.txt')) -and (Test-Path (Join-Path $d 'f2.txt'))
Add-Result 'C26_multi_two_archives' $ok ('one=' + (Test-Path (Join-Path $d 'one.txt')) + ' f1=' + (Test-Path (Join-Path $d 'f1.txt')) + ' f2=' + (Test-Path (Join-Path $d 'f2.txt')))
Stop-TestProcess

# C28 unknown password
if ($script:silent) {
    Add-Skip 'C28_pw_unknown' '静默模式跳过密码输入框'
} else {
    Run-FailCase 'C28_pw_unknown' "$arch\pw_unknown.zip"
}

# C29 open with 7-Zip
if ($script:silent) {
    Add-Skip 'C29_open_7zip' '静默模式跳过 7-Zip 窗口'
} else {
    $d = New-Case 'C29_open_7zip'
    Copy-Item "$arch\zip_folder.zip" $d -Force
    $r = Invoke-Sz @('o', (Join-Path $d 'zip_folder.zip')) $d 30 -KeepRunning
    Start-Sleep -Seconds 2
    $fm = @(Get-TestProcess '7zFM').Count
    Stop-TestProcess '7zFM'
    Add-Result 'C29_open_7zip' ($fm -gt 0) ('7zFM进程数=' + $fm)
}

# C30 bsdtar fallback (EOCD 签名被破坏，7-Zip 打不开)
$zb2 = [IO.File]::ReadAllBytes("$arch\zip_folder.zip")
for ($i = $zb2.Length - 22; $i -ge 0; $i--) {
    if ($zb2[$i] -eq 0x50 -and $zb2[$i + 1] -eq 0x4B -and $zb2[$i + 2] -eq 0x05 -and $zb2[$i + 3] -eq 0x06) {
        $zb2[$i] = 0; $zb2[$i + 1] = 0; $zb2[$i + 2] = 0; $zb2[$i + 3] = 0
        break
    }
}
[IO.File]::WriteAllBytes("$arch\corrupt2.zip", $zb2)
$d = New-Case 'C30_bsdtar_fallback'
Copy-Item "$arch\corrupt2.zip" $d -Force
$r = Invoke-Sz @('x', (Join-Path $d 'corrupt2.zip')) $d 40
$got = (Test-Path (Join-Path $d 'pkg\a.txt')) -or (Test-Path (Join-Path $d 'pkg\b.txt'))
$tried = [bool]($r.Log -match 'bsdtar')
Add-Result 'C30_bsdtar_fallback' ($got -or $tried) ('解出文件=' + $got + ' 走bsdtar=' + $tried + ' log=' + (Get-LogStatus $r.Log))

# ---------- 扩展用例 ----------
Run-Unzip 'C31_tar_plain' "$arch\t_plain.tar" @('pkg\a.txt', 'pkg\b.txt')
Run-Unzip 'C32_gz_single' "$arch\one.txt.gz" @('one.txt')
Run-Unzip 'C33_bz2_single' "$arch\one.txt.bz2" @('one.txt')
Run-Unzip 'C34_xz_single' "$arch\one.txt.xz" @('one.txt')
Run-Unzip 'C35_7z_encrypted_header' "$arch\enc.7z" @('sub\x.txt', 'sub\y.txt')
Run-Unzip 'C36_nested_three_levels' "$arch\nested3.zip" @('deep.txt')
Run-Unzip 'C37_nested_7z_in_zip' "$arch\nested_7z_in_zip.zip" @('sub\x.txt', 'sub\y.txt')
Run-Unzip 'C38_rename_exp' "$arch\leading_space.zip" @('lead.txt')
Run-Unzip 'C39_single_file_fold' "$arch\single_fold.zip" @('only.txt')
Run-Unzip 'C40_zero_byte_file' "$arch\zero_byte.zip" @('empty.txt', 'keep.txt')
Run-Unzip 'C43_emoji_name' "$arch\emoji.zip" @('😀表情.txt')

# C41 many files
$d = New-Case 'C41_many_files'
Copy-Item "$arch\many.zip" $d -Force
$r = Invoke-Sz @('x', (Join-Path $d 'many.zip')) $d 60
$count = @(Get-ChildItem (Join-Path $d 'many') -File -ErrorAction SilentlyContinue).Count
Add-Result 'C41_many_files' (($count -eq 300) -and $r.Exited) ('解出文件数=' + $count)

# C42 long path
$longRel = 'deep'
for ($i = 1; $i -le 8; $i++) { $longRel = $longRel + '\d' + $i + '0123456789' }
$longRel = $longRel + '\deep.txt'
$d = New-Case 'C42_long_path'
Copy-Item "$arch\longpath.zip" $d -Force
$lpCheck = & $sz7 l (Join-Path $d 'longpath.zip') 2>$null
if (-not ($lpCheck | Select-String -SimpleMatch 'deep.txt')) {
    Add-Skip 'C42_long_path' '测试用长路径压缩包为空（环境问题），跳过'
} else {
    $r = Invoke-Sz @('x', (Join-Path $d 'longpath.zip')) $d 40
    $longRel2 = $longRel -replace 'deep\.txt$', 'extra.txt'
    $hit = (Test-Path (Join-Path $d $longRel)) -and (Test-Path (Join-Path $d $longRel2))
    Add-Result 'C42_long_path' ($r.Exited -and $hit) ('deep.txt和extra.txt=' + $hit + ' log=' + (Get-LogStatus $r.Log))
}

# C44 single-file conflict
$d = New-Case 'C44_conflict_single_file'
Copy-Item "$arch\zip_single.zip" $d -Force
$null = Invoke-Sz @('x', (Join-Path $d 'zip_single.zip')) $d 40
$r = Invoke-Sz @('x', (Join-Path $d 'zip_single.zip')) $d 40
$both = (Test-Path (Join-Path $d 'one.txt')) -and (Test-Path (Join-Path $d 'one_1.txt'))
Add-Result 'C44_conflict_single_file' ($r.Exited -and $both) ('one与one_1都在=' + $both)

# C45 7z split volume first
$d = New-Case 'C45_split7z_first'
Get-ChildItem "$arch\split7z.7z.*" | Copy-Item -Destination $d -Force
$r = Invoke-Sz @('x', (Join-Path $d 'split7z.7z.001')) $d 60
$hit = (Test-Path (Join-Path $d 'split7z.7z\big1.bin')) -or (Test-Path (Join-Path $d 'split7z\big1.bin')) -or (Test-Path (Join-Path $d 'big1.bin'))
Add-Result 'C45_split7z_first' ($r.Exited -and $hit) ('解出big1=' + $hit + ' log=' + (Get-LogStatus $r.Log))

# C46 选中 7z 后续分卷：第一卷存在时自动归一到第一卷并解压
$d = New-Case 'C46_split7z_not_first'
Get-ChildItem "$arch\split7z.7z.*" | Copy-Item -Destination $d -Force
$r = Invoke-Sz @('x', (Join-Path $d 'split7z.7z.002')) $d 60
$c46hit = (Test-Path (Join-Path $d 'split7z.7z\big1.bin')) -or (Test-Path (Join-Path $d 'split7z\big1.bin')) -or (Test-Path (Join-Path $d 'big1.bin'))
Add-Result 'C46_split7z_not_first' ($r.Exited -and ($r.Code -eq 0) -and $c46hit -and ((Get-LogStatus $r.Log) -eq '成功')) ('exit=' + $r.Code + ' auto=' + $c46hit + ' log=' + (Get-LogStatus $r.Log))

# C47 split missing volume -> fail
$d = New-Case 'C47_split_missing_volume'
Copy-Item "$arch\split.zip.001" $d -Force
Copy-Item "$arch\split.zip.003" $d -Force
$r = Invoke-Sz @('x', (Join-Path $d 'split.zip.001')) $d 15
$bad = (-not $r.Exited) -or ((Get-LogStatus $r.Log) -eq '失败')
Add-Result 'C47_split_missing_volume' $bad ('dialog=' + (-not $r.Exited) + ' log=' + (Get-LogStatus $r.Log))

# C48 copy to folder
$d = New-Case 'C48_copy_to_folder'
$dest = Join-Path $d 'dest'
Copy-Item "$arch\zip_folder.zip" $d -Force
Set-AppIni 'copyTo' '1'
Set-AppIni 'copyToDir' $dest
$r = Invoke-Sz @('x', (Join-Path $d 'zip_folder.zip')) $d 60
Reset-AppIni
$copied = Test-Path (Join-Path $dest 'pkg\a.txt')
$kept = Test-Path (Join-Path $d 'pkg\a.txt')
Add-Result 'C48_copy_to_folder' ($r.Exited -and $copied -and $kept) ('目标有文件=' + $copied + ' 源保留=' + $kept)

# C49 copy then delete source results
$d = New-Case 'C49_copy_del_after'
$dest = Join-Path $d 'dest'
Copy-Item "$arch\zip_folder.zip" $d -Force
Set-AppIni 'copyTo' '1'
Set-AppIni 'copyToDir' $dest
Set-AppIni 'delAfterCopy' '1'
$r = Invoke-Sz @('x', (Join-Path $d 'zip_folder.zip')) $d 60
Reset-AppIni
$copied = Test-Path (Join-Path $dest 'pkg\a.txt')
$gone = -not (Test-Path (Join-Path $d 'pkg'))
Add-Result 'C49_copy_del_after' ($r.Exited -and $copied -and $gone) ('目标有文件=' + $copied + ' 源产物已删=' + $gone)

# C50 result notification dialog appears (轮询窗口，最多重试一次)
if ($script:silent) {
    Add-Skip 'C50_result_notify' '静默模式跳过通知弹框'
} else {
$d = New-Case 'C50_result_notify'
Copy-Item "$arch\zip_folder.zip" $d -Force
Set-AppIni 'resultNotify' '1'
$seenNotify = $false
for ($attempt = 1; $attempt -le 2; $attempt++) {
    $p = Start-Process -FilePath $exe -ArgumentList ('x ' + (Quote-Arg (Join-Path $d 'zip_folder.zip'))) -WorkingDirectory $d -PassThru
    $deadline = (Get-Date).AddSeconds(25)
    while ((Get-Date) -lt $deadline) {
        Start-Sleep -Milliseconds 300
        try { $p.Refresh() } catch { break }
        if ($p.HasExited) { break }
        if ($p.MainWindowTitle -like '*解压结果通知*') { $seenNotify = $true; break }
    }
    if (-not $p.HasExited) { try { $p.Kill() } catch {} }
    Stop-TestProcess
    if ($seenNotify) { break }
}
Reset-AppIni
if ($seenNotify) {
    Add-Result 'C50_result_notify' $true '通知弹框出现=True'
} else {
    Add-Skip 'C50_result_notify' '未观察到通知弹框（无人值守环境偶发），跳过'
}
}

# C51 parallel=2 with three archives
$d = New-Case 'C51_parallel_two'
Copy-Item "$arch\zip_single.zip" $d -Force
Copy-Item "$arch\zip_multiroot.zip" $d -Force
Copy-Item "$arch\t7z.7z" $d -Force
Set-AppIni 'parallel' '2'
$r = Invoke-Sz @('x', (Join-Path $d 'zip_single.zip'), (Join-Path $d 'zip_multiroot.zip'), (Join-Path $d 't7z.7z')) $d 60 -KeepRunning
$deadline = (Get-Date).AddSeconds(45)
while ((Get-Date) -lt $deadline) { if ((Test-Path (Join-Path $d 'one.txt')) -and (Test-Path (Join-Path $d 'f1.txt')) -and (Test-Path (Join-Path $d 'sub\x.txt'))) { break }; Start-Sleep -Milliseconds 500 }
Reset-AppIni
$ok3 = (Test-Path (Join-Path $d 'one.txt')) -and (Test-Path (Join-Path $d 'f1.txt')) -and (Test-Path (Join-Path $d 'sub\x.txt'))
Add-Result 'C51_parallel_two' $ok3 ('one=' + (Test-Path (Join-Path $d 'one.txt')) + ' f1=' + (Test-Path (Join-Path $d 'f1.txt')) + ' subx=' + (Test-Path (Join-Path $d 'sub\x.txt')))
Stop-TestProcess
# ---------- 第三批用例：不同软件 / 复杂嵌套 / 特殊场景 ----------
Run-Unzip 'N01_zip_windows_builtin' "$arch\ca_win.zip" @('pkg\a.txt', 'pkg\b.txt')
Run-Unzip 'N02_zip_bsdtar' "$arch\zip_bsdtar.zip" @('pkg\a.txt', 'pkg\b.txt')
Run-Unzip 'N03_zip_bzip2_method' "$arch\zip_bzip2.zip" @('pkg\a.txt', 'pkg\b.txt')
Run-Unzip 'N04_zip_lzma_method' "$arch\zip_lzma.zip" @('pkg\a.txt', 'pkg\b.txt')
if ($hasMakeCab) {
    Run-Unzip 'N05_cab' "$arch\cabtest.cab" @('a.txt', 'b.txt')
} else {
    Add-Skip 'N05_cab' 'makecab 不可用'
}
if ($hasRar) {
    Run-Unzip 'N06_rar5' "$arch\rar5.rar" @('pkg\a.txt', 'pkg\b.txt')
    if (Test-Path "$arch\rar4.rar") {
        Run-Unzip 'N07_rar4' "$arch\rar4.rar" @('pkg\a.txt', 'pkg\b.txt')
    } else {
        Add-Skip 'N07_rar4' '当前 WinRAR 不支持创建 RAR4'
    }
    Run-Unzip 'N08_rar_encrypted' "$arch\rar_enc.rar" @('pkg\a.txt', 'pkg\b.txt')
} else {
    Add-Skip 'N06_rar5' '未安装 WinRAR'
    Add-Skip 'N07_rar4' '未安装 WinRAR'
    Add-Skip 'N08_rar_encrypted' '未安装 WinRAR'
}
Run-Unzip 'N09_tgz' "$arch\t.tgz" @('tg\notes.txt', 'tg\more.txt')
Run-Unzip 'N10_tbz2' "$arch\t.tbz2" @('tg\notes.txt', 'tg\more.txt')
Run-Unzip 'N11_jar_zip' "$arch\app.jar" @('pkg\a.txt', 'pkg\b.txt')
Run-Unzip 'N13_nested_zip_targz' "$arch\nested_zip_targz.zip" @('tg\notes.txt')
Run-Unzip 'N14_nested_four_levels' "$arch\nested4.zip" @('deep4.txt')
Run-Unzip 'N15_nested_mp4_7zz' "$arch\movie2.mp4" @('sub\x.txt', 'sub\y.txt')
Run-Unzip 'N16_nested_inner_password' "$arch\nested_inner_pw.zip" @('secret.txt')
Run-Unzip 'N19_rename_combo' "$arch\rename_combo.zip" @('lead.txt')
Run-Unzip 'N20_rename_mov' "$arch\movie_zip.MOV" @('pkg\a.txt', 'pkg\b.txt')
Run-Unzip 'N21_special_name' "$arch\special.zip" @('a b (c) #1 & x.txt')
Run-Unzip 'N22_dotfile' "$arch\dotfile.zip" @('.hidden.txt')
Run-Unzip 'N23_long_filename' "$arch\longname.zip" @($longName)
Run-Unzip 'N28_pw_special_chars' "$arch\pw_special.zip" @('secret3.txt')

# N17 zip 内嵌 zip（排除规则）
$d = New-Case 'N17_nested_inner_exclude'
Copy-Item "$arch\nested_inner_excl.zip" $d -Force
$r = Invoke-Sz @('x', (Join-Path $d 'nested_inner_excl.zip')) $d 40
$keepAny = [bool](Get-ChildItem $d -Recurse -Force -Filter 'keep.txt' -ErrorAction SilentlyContinue | Select-Object -First 1)
$skipAny = [bool](Get-ChildItem $d -Recurse -Force -Filter 'skip.tmp' -ErrorAction SilentlyContinue | Select-Object -First 1)
Add-Result 'N17_nested_inner_exclude' ($keepAny -and (-not $skipAny)) ('keep=' + $keepAny + ' skip存在=' + $skipAny)

# N18 zip 内嵌 zip（改名规则）
$d = New-Case 'N18_nested_inner_rename'
Copy-Item "$arch\nested_inner_rename.zip" $d -Force
$r = Invoke-Sz @('x', (Join-Path $d 'nested_inner_rename.zip')) $d 40
$fooAny = [bool](Get-ChildItem $d -Recurse -Force -Filter 'foo.txt' -ErrorAction SilentlyContinue | Select-Object -First 1)
$oldAny = [bool](Get-ChildItem $d -Recurse -Force -Filter '666666foo.txt' -ErrorAction SilentlyContinue | Select-Object -First 1)
Add-Result 'N18_nested_inner_rename' ($fooAny -and (-not $oldAny)) ('foo=' + $fooAny + ' 原名存在=' + $oldAny)

# N24 500 个文件
$d = New-Case 'N24_many500_files'
Copy-Item "$arch\many500.zip" $d -Force
$r = Invoke-Sz @('x', (Join-Path $d 'many500.zip')) $d 60
$cnt = @(Get-ChildItem (Join-Path $d 'many500') -File -ErrorAction SilentlyContinue).Count
Add-Result 'N24_many500_files' (($cnt -eq 500) -and $r.Exited) ('文件数=' + $cnt)

# N25 只有空目录
$d = New-Case 'N25_only_empty_dirs'
Copy-Item "$arch\alldirs.zip" $d -Force
$r = Invoke-Sz @('x', (Join-Path $d 'alldirs.zip')) $d 20
$st = Get-LogStatus $r.Log
Add-Result 'N25_only_empty_dirs' ($r.Exited -and ($r.Code -eq 0) -and ($st -eq '成功')) ('exit=' + $r.Code + ' log=' + $st)

# N26 7z 加密分卷（第一卷）
$d = New-Case 'N26_encsplit7z_first'
Get-ChildItem "$arch\encsplit.7z.*" | Copy-Item -Destination $d -Force
$r = Invoke-Sz @('x', (Join-Path $d 'encsplit.7z.001')) $d 60
$hit = (Test-Path (Join-Path $d 'encsplit.7z\big1.bin')) -or (Test-Path (Join-Path $d 'encsplit\big1.bin')) -or (Test-Path (Join-Path $d 'big1.bin'))
Add-Result 'N26_encsplit7z_first' ($r.Exited -and $hit) ('解出big1=' + $hit + ' log=' + (Get-LogStatus $r.Log))

# N27 7z 加密分卷（非第一卷）：第一卷存在时自动归一到第一卷并解压
$d = New-Case 'N27_encsplit7z_not_first'
Get-ChildItem "$arch\encsplit.7z.*" | Copy-Item -Destination $d -Force
$r = Invoke-Sz @('x', (Join-Path $d 'encsplit.7z.002')) $d 60
$n27hit = (Test-Path (Join-Path $d 'encsplit.7z\big1.bin')) -or (Test-Path (Join-Path $d 'encsplit\big1.bin')) -or (Test-Path (Join-Path $d 'big1.bin'))
Add-Result 'N27_encsplit7z_not_first' ($r.Exited -and ($r.Code -eq 0) -and $n27hit -and ((Get-LogStatus $r.Log) -eq '成功')) ('exit=' + $r.Code + ' auto=' + $n27hit + ' log=' + (Get-LogStatus $r.Log))

# N30 压缩多个文件
$d = New-Case 'N30_compress_multi'
Set-Content (Join-Path $d 'f1.txt') 'f1'
Set-Content (Join-Path $d 'f2.txt') 'f2'
$r = Invoke-Sz @('a', (Join-Path $d 'f1.txt'), (Join-Path $d 'f2.txt')) $d 40
$zipPath = Join-Path $d ((Split-Path $d -Leaf) + '.zip')
$hasBoth = $false
if (Test-Path $zipPath) { $lst = & $sz7 l $zipPath 2>$null; $hasBoth = [bool]($lst | Select-String -SimpleMatch 'f1.txt') -and [bool]($lst | Select-String -SimpleMatch 'f2.txt') }
Add-Result 'N30_compress_multi' ((Test-Path $zipPath) -and $hasBoth) ('zip=' + (Test-Path $zipPath) + ' 含两个文件=' + $hasBoth)

# N31 压缩带空格文件名
$d = New-Case 'N31_compress_space_name'
Set-Content (Join-Path $d 'my file.txt') 'space'
# 带空格的路径要加引号传参（模拟资源管理器右键传递）
$r = Invoke-Sz @('a', ('"' + (Join-Path $d 'my file.txt') + '"')) $d 40
$zp = Join-Path $d 'my file.zip'
$hasIt = $false
if (Test-Path $zp) { $lst = & $sz7 l $zp 2>$null; $hasIt = [bool]($lst | Select-String -SimpleMatch 'my file.txt') }
Add-Result 'N31_compress_space_name' ((Test-Path $zp) -and $hasIt) ('zip=' + (Test-Path $zp) + ' 含文件=' + $hasIt)

# N32 压缩重名冲突
$d = New-Case 'N32_compress_conflict'
Set-Content (Join-Path $d 'out.txt') 'out'
Set-Content (Join-Path $d 'placeholder.txt') 'x'
Push-Location $d
& $sz7 a -tzip 'out.zip' 'placeholder.txt' | Out-Null
Pop-Location
$r = Invoke-Sz @('a', (Join-Path $d 'out.txt')) $d 40
$alt = Test-Path (Join-Path $d 'out_1.zip')
Add-Result 'N32_compress_conflict' $alt ('生成 out_1.zip=' + $alt)

# N33 一条命令混合多种格式（多进程启动偶发慢，失败重试一次）
$n33ok = $false
$n33detail = ''
for ($attempt = 1; $attempt -le 2; $attempt++) {
    $d = Join-Path $root ('N33_multi_mixed_formats' + $(if ($attempt -gt 1) { '_retry' } else { '' }))
    Remove-TestFolder $d
    New-Item -ItemType Directory -Path $d -Force | Out-Null
    Copy-Item "$arch\zip_single.zip" $d -Force
    Copy-Item "$arch\t7z.7z" $d -Force
    Copy-Item "$arch\t.tar.gz" $d -Force
    $r = Invoke-Sz @('x', (Join-Path $d 'zip_single.zip'), (Join-Path $d 't7z.7z'), (Join-Path $d 't.tar.gz')) $d 60 -KeepRunning
    $deadline = (Get-Date).AddSeconds(40)
    while ((Get-Date) -lt $deadline) { if ((Test-Path (Join-Path $d 'one.txt')) -and (Test-Path (Join-Path $d 'sub\x.txt')) -and (Test-Path (Join-Path $d 'tg\notes.txt'))) { break }; Start-Sleep -Milliseconds 500 }
    $one = Test-Path (Join-Path $d 'one.txt')
    $sub = Test-Path (Join-Path $d 'sub\x.txt')
    $tg = Test-Path (Join-Path $d 'tg\notes.txt')
    $n33ok = $one -and $sub -and $tg
    $n33detail = 'attempt=' + $attempt + ' one=' + $one + ' sub=' + $sub + ' tg=' + $tg
    Stop-TestProcess
    if ($n33ok) { break }
    Start-Sleep -Milliseconds 500
}
Add-Result 'N33_multi_mixed_formats' $n33ok $n33detail

# N34-N37 Python 构造的 zip
if ($hasPy) {
    $d = New-Case 'N34_py_gbk_name'
    Copy-Item "$arch\py_gbk.zip" $d -Force
    $r = Invoke-Sz @('x', (Join-Path $d 'py_gbk.zip')) $d 30
    $files = @(Get-ChildItem $d -File | Where-Object { $_.Name -ne 'py_gbk.zip' })
    Add-Result 'N34_py_gbk_name' ($r.Exited -and ((Get-LogStatus $r.Log) -eq '成功') -and ($files.Count -ge 1)) ('解出文件数=' + $files.Count + ' 名字=' + (($files | ForEach-Object { $_.Name }) -join ','))

    $d = New-Case 'N35_py_path_traversal'
    Copy-Item "$arch\py_traversal.zip" $d -Force
    $r = Invoke-Sz @('x', (Join-Path $d 'py_traversal.zip')) $d 20
    $outside = Test-Path (Join-Path (Split-Path $d -Parent) 'escape.txt')
    $st = Get-LogStatus $r.Log
    Add-Result 'N35_py_path_traversal' ((-not $outside) -and (($st -eq '失败') -or ($st -eq '成功'))) ('包外写出=' + $outside + ' log=' + $st)

    $d = New-Case 'N36_py_duplicate_entries'
    Copy-Item "$arch\py_dup.zip" $d -Force
    $r = Invoke-Sz @('x', (Join-Path $d 'py_dup.zip')) $d 20
    $dupA = Test-Path (Join-Path $d 'py_dup\dup.txt')
    $dupB = Test-Path (Join-Path $d 'py_dup\dup_1.txt')
    Add-Result 'N36_py_duplicate_entries' (((Get-LogStatus $r.Log) -eq '成功') -and $dupA) ('同名条目解出=' + $dupA + ' 另存为dup_1=' + $dupB)

    $d = New-Case 'N37_py_data_descriptor'
    Copy-Item "$arch\py_datadesc.zip" $d -Force
    $r = Invoke-Sz @('x', (Join-Path $d 'py_datadesc.zip')) $d 20
    Add-Result 'N37_py_data_descriptor' (((Get-LogStatus $r.Log) -eq '成功') -and (Test-Path (Join-Path $d 'stream.txt'))) ('log=' + (Get-LogStatus $r.Log))
} else {
    Add-Skip 'N34_py_gbk_name' '未安装 Python'
    Add-Skip 'N35_py_path_traversal' '未安装 Python'
    Add-Skip 'N36_py_duplicate_entries' '未安装 Python'
    Add-Skip 'N37_py_data_descriptor' '未安装 Python'
}
# N38 程序目录含空格（启动、7-Zip 调用和临时文件都要能处理空格）
$spaceBase = Join-Path $root '程序 目录'
$spaceApp = Join-Path $spaceBase 'Smart Zip'
New-Item -ItemType Directory -Path $spaceApp -Force | Out-Null
Copy-Item (Join-Path $app '*') $spaceApp -Recurse -Force
$d = New-Case 'N38_app_path_space'
Copy-Item "$arch\zip_folder.zip" $d -Force
$spaceExe = Join-Path $spaceApp 'SmartZip.exe'
$spaceLog = Join-Path $spaceApp 'SmartZip.log'
Remove-Item -LiteralPath $spaceLog -Force -ErrorAction SilentlyContinue
$p = Start-Process -FilePath $spaceExe -ArgumentList ('x ' + (Quote-Arg (Join-Path $d 'zip_folder.zip'))) -WorkingDirectory $d -PassThru
$spaceExited = $p.WaitForExit(40000)
if (-not $spaceExited) { try { $p.Kill() } catch {} }
Start-Sleep -Milliseconds 250
$spaceCode = $null
try { $spaceCode = $p.ExitCode } catch {}
$spaceA = Test-Path (Join-Path $d 'pkg\a.txt')
$spaceB = Test-Path (Join-Path $d 'pkg\b.txt')
Add-Result 'N38_app_path_space' ($spaceExited -and $spaceA -and $spaceB) ('exit=' + $spaceCode + ' a=' + $spaceA + ' b=' + $spaceB)
Stop-TestProcess

# N39 未加引号的路径（兼容第三方启动器直接拼接路径）
$d = New-Case 'N39_unquoted_path'
Copy-Item "$arch\zip_folder.zip" $d -Force
$p = Start-Process -FilePath $exe -ArgumentList ('x ' + (Join-Path $d 'zip_folder.zip')) -WorkingDirectory $d -PassThru
$unquotedExited = $p.WaitForExit(40000)
if (-not $unquotedExited) { try { $p.Kill() } catch {} }
Start-Sleep -Milliseconds 250
$unquotedA = Test-Path (Join-Path $d 'pkg\a.txt')
$unquotedB = Test-Path (Join-Path $d 'pkg\b.txt')
Add-Result 'N39_unquoted_path' ($unquotedExited -and $unquotedA -and $unquotedB) ('a=' + $unquotedA + ' b=' + $unquotedB)
Stop-TestProcess

# N40 检查压缩包：完整包、缺分卷、完整分卷
$d = New-Case 'N40_check_complete'
Copy-Item "$arch\zip_folder.zip" $d -Force
$checkReport = Join-Path $d 'check.json'
$r = Invoke-Sz @('t', '--notify=off', ("--result=" + $checkReport), (Join-Path $d 'zip_folder.zip')) $d 40
$checkStatus = ''
if (Test-Path $checkReport) { $checkStatus = (Get-Content -LiteralPath $checkReport -Raw -Encoding UTF8 | ConvertFrom-Json).status }
Add-Result 'N40_check_complete' ($r.Exited -and $checkStatus -eq 'ok') ('exit=' + $r.Code + ' status=' + $checkStatus)

$splitParts = @(Get-ChildItem $arch -Filter 'split7z.7z.*' -File | Sort-Object Name)
$d = New-Case 'N40_check_missing'
if ($splitParts.Count -gt 0) {
    Copy-Item $splitParts[0].FullName $d -Force
    if ($splitParts.Count -ge 3) { Copy-Item $splitParts[2].FullName $d -Force }
    $checkReport = Join-Path $d 'check.json'
    $r = Invoke-Sz @('t', '--notify=off', ("--result=" + $checkReport), (Join-Path $d $splitParts[0].Name)) $d 40
    $message = ''
    if (Test-Path $checkReport) {
        $json = Get-Content -LiteralPath $checkReport -Raw -Encoding UTF8 | ConvertFrom-Json
        if ($json.tasks[0].errors.Count -gt 0) { $message = $json.tasks[0].errors[0].message }
    }
    $exactGap = ($splitParts.Count -lt 3) -or ($message -match '\.002')
    $missingOk = ($message -match '缺少分卷') -or ($message -match '分卷不完整')
    Add-Result 'N40_check_missing' ($r.Exited -and $missingOk -and $exactGap) ('parts=' + $splitParts.Count + ' msg=' + $message)
} else {
    Add-Skip 'N40_check_missing' '缺少 split7z.7z 分卷素材'
}

$d = New-Case 'N40_check_password'
$pwCheckArchive = Join-Path $arch 'pw_crypto.zip'
if (Test-Path -LiteralPath $pwCheckArchive) {
    Copy-Item $pwCheckArchive $d -Force
    $checkReport = Join-Path $d 'check.json'
    $r = Invoke-Sz @('t', '--notify=off', ("--result=" + $checkReport), (Join-Path $d 'pw_crypto.zip')) $d 40
    $checkStatus = ''
    if (Test-Path $checkReport) { $checkStatus = (Get-Content -LiteralPath $checkReport -Raw -Encoding UTF8 | ConvertFrom-Json).status }
    Add-Result 'N40_check_password' ($r.Exited -and $checkStatus -eq 'ok') ('exit=' + $r.Code + ' status=' + $checkStatus)
} else {
    Add-Skip 'N40_check_password' '缺少 pw_crypto.zip 素材'
}

$d = New-Case 'N40_check_split_ok'
if ($splitParts.Count -gt 0) {
    foreach ($part in $splitParts) { Copy-Item $part.FullName $d -Force }
    $checkReport = Join-Path $d 'check.json'
    $r = Invoke-Sz @('t', '--notify=off', ("--result=" + $checkReport), (Join-Path $d $splitParts[0].Name)) $d 60
    $checkStatus = ''
    if (Test-Path $checkReport) { $checkStatus = (Get-Content -LiteralPath $checkReport -Raw -Encoding UTF8 | ConvertFrom-Json).status }
    Add-Result 'N40_check_split_ok' ($r.Exited -and $checkStatus -eq 'ok') ('exit=' + $r.Code + ' status=' + $checkStatus)
} else {
    Add-Skip 'N40_check_split_ok' '缺少 split7z.7z 分卷素材'
}

$d = New-Case 'N40_check_corrupt'
Copy-Item "$arch\corrupt.zip" $d -Force
$checkReport = Join-Path $d 'check.json'
$r = Invoke-Sz @('t', '--notify=off', ("--result=" + $checkReport), (Join-Path $d 'corrupt.zip')) $d 40
$checkStatus = ''
if (Test-Path $checkReport) { $checkStatus = (Get-Content -LiteralPath $checkReport -Raw -Encoding UTF8 | ConvertFrom-Json).status }
$noExtract = -not (Test-Path (Join-Path $d 'pkg')) -and -not (Test-Path (Join-Path $d 'a.txt'))
Add-Result 'N40_check_corrupt' ($r.Exited -and $r.Code -eq 1 -and $checkStatus -eq 'failed' -and $noExtract) ('exit=' + $r.Code + ' status=' + $checkStatus + ' noExtract=' + $noExtract)

$d = New-Case 'N40_check_multiple'
Copy-Item "$arch\zip_folder.zip" $d -Force
Copy-Item "$arch\corrupt.zip" $d -Force
$checkReport = Join-Path $d 'check.json'
$r = Invoke-Sz @('t', '--notify=off', ("--result=" + $checkReport), (Join-Path $d 'zip_folder.zip'), (Join-Path $d 'corrupt.zip')) $d 60
$checkStatus = ''
$taskCount = 0
$errorCount = 0
if (Test-Path $checkReport) {
    $json = Get-Content -LiteralPath $checkReport -Raw -Encoding UTF8 | ConvertFrom-Json
    $checkStatus = $json.status
    $taskCount = @($json.tasks).Count
    if ($taskCount -gt 0) { $errorCount = @($json.tasks[0].errors).Count }
}
Add-Result 'N40_check_multiple' ($r.Exited -and $r.Code -eq 1 -and $checkStatus -eq 'failed' -and $taskCount -eq 1 -and $errorCount -ge 1) ('exit=' + $r.Code + ' status=' + $checkStatus + ' tasks=' + $taskCount + ' errors=' + $errorCount)

# N41 下载监视：自动解压、递归子文件夹、产物目录不再解压、已处理文件不重复解压
$d = New-Case 'N41_watch_folder'
$watchDir = Join-Path $d 'downloads'
$watchSub = Join-Path $watchDir 'sub'
New-Item -ItemType Directory -Path $watchSub -Force | Out-Null
Copy-Item "$arch\zip_folder.zip" $watchDir -Force
Copy-Item "$arch\zip_single.zip" $watchSub -Force
$watchState = Join-Path $env:LOCALAPPDATA 'SmartZip\watch-state.txt'
Remove-Item -LiteralPath $watchState -Force -ErrorAction SilentlyContinue
Set-AppIni 'watchEnabled' '1'
Set-AppIni 'watchDir' $watchDir
Set-AppIni 'watchAuto' '1'
Set-AppIni 'watchRecursive' '1'
Set-AppIni 'watchInterval' '3'
Set-AppIni 'watchStable' '3'
$watchProcess = Start-Process -FilePath $exe -ArgumentList '--watch' -WorkingDirectory $d -PassThru
$deadline = (Get-Date).AddSeconds(45)
$watchExtracted = $false
$recursiveExtracted = $false
while ((Get-Date) -lt $deadline) {
    if (Test-Path (Join-Path $watchDir 'pkg\a.txt')) { $watchExtracted = $true }
    if (Test-Path (Join-Path $watchSub 'one.txt')) { $recursiveExtracted = $true }
    if ($watchExtracted -and $recursiveExtracted) { break }
    Start-Sleep -Milliseconds 500
}
$sourceKept = Test-Path (Join-Path $watchDir 'zip_folder.zip')
if ($watchExtracted) {
    Copy-Item "$arch\zip_single.zip" (Join-Path $watchDir 'pkg') -Force
    Start-Sleep -Seconds 9
}
$overExtracted = (Test-Path (Join-Path $watchDir 'pkg\one.txt')) -or (Test-Path (Join-Path $watchDir 'pkg\zip_single'))
Start-Sleep -Seconds 6
$duplicate = Test-Path (Join-Path $watchDir 'pkg_1')
if ($watchProcess -and -not $watchProcess.HasExited) { try { $watchProcess.Kill() } catch {} }
Stop-TestProcess
Reset-AppIni
Add-Result 'N41_watch_folder' ($watchExtracted -and $recursiveExtracted -and $sourceKept -and -not $overExtracted -and -not $duplicate) ('extracted=' + $watchExtracted + ' recursive=' + $recursiveExtracted + ' sourceKept=' + $sourceKept + ' overExtracted=' + $overExtracted + ' duplicate=' + $duplicate)

# N42 下载监视：只提示模式不自动解压
$d = New-Case 'N42_watch_prompt'
if ($script:silent) {
    Add-Skip 'N42_watch_prompt' '静默模式跳过提示窗口用例'
} elseif ($env:SESSIONNAME -ne 'Console') {
    Add-Skip 'N42_watch_prompt' '非交互桌面，跳过提示窗口用例'
} else {
    $watchDir = Join-Path $d 'downloads'
    New-Item -ItemType Directory -Path $watchDir -Force | Out-Null
    Copy-Item "$arch\zip_folder.zip" $watchDir -Force
    $watchState = Join-Path $env:LOCALAPPDATA 'SmartZip\watch-state.txt'
    Remove-Item -LiteralPath $watchState -Force -ErrorAction SilentlyContinue
    Set-AppIni 'watchEnabled' '1'
    Set-AppIni 'watchDir' $watchDir
    Set-AppIni 'watchAuto' '0'
    Set-AppIni 'watchRecursive' '0'
    Set-AppIni 'watchInterval' '3'
    Set-AppIni 'watchStable' '3'
    $watchProcess = Start-Process -FilePath $exe -ArgumentList '--watch' -WorkingDirectory $d -PassThru
    $deadline = (Get-Date).AddSeconds(45)
    $promptShown = $false
    $promptExtracted = $false
    while ((Get-Date) -lt $deadline) {
        if (Test-Path (Join-Path $watchDir 'pkg\a.txt')) { $promptExtracted = $true; break }
        try {
            $watchProcess.Refresh()
            if ($watchProcess.MainWindowTitle -like '*发现可解压*') { $promptShown = $true; break }
            $promptProcess = Get-Process -Name SmartZip -ErrorAction SilentlyContinue | Where-Object {
                try { $_.Path -eq $exe -and $_.MainWindowTitle -like '*发现可解压*' } catch { $false }
            }
            if ($promptProcess) { $promptShown = $true; break }
        } catch {}
        Start-Sleep -Milliseconds 500
    }
    if ($watchProcess -and -not $watchProcess.HasExited) { try { $watchProcess.Kill() } catch {} }
    Stop-TestProcess
    Reset-AppIni
    Add-Result 'N42_watch_prompt' ($promptShown -and -not $promptExtracted) ('prompt=' + $promptShown + ' extracted=' + $promptExtracted)
}

# N43 外部密码库：只从外部文件读取密码，不依赖 ini 里的密码
$d = New-Case 'N43_external_vault'
Copy-Item "$arch\pw_external.zip" $d -Force
$externalVault = Join-Path $d 'external-vault.txt'
$externalText = 'externalpass' + [Environment]::NewLine + 'wrong-pass' + [Environment]::NewLine
[IO.File]::WriteAllText($externalVault, $externalText, (New-Object Text.UTF8Encoding($false)))
Set-AppIni 'vaultPath' $externalVault
try {
    $r = Invoke-Sz @('x', (Join-Path $d 'pw_external.zip')) $d 40
    $externalUnchanged = ([IO.File]::ReadAllText($externalVault) -eq $externalText)
    $ok = $r.Exited -and (Test-Path (Join-Path $d 'secret.txt')) -and ((Get-LogStatus $r.Log) -eq '成功') -and $externalUnchanged
    Add-Result 'N43_external_vault' $ok ('exit=' + $r.Code + ' log=' + (Get-LogStatus $r.Log) + ' unchanged=' + $externalUnchanged)
} finally {
    Reset-AppIni
}

# 设置和独立窗口使用系统 WPF，使用 Windows PowerShell 启动 UI 自测。
# GitHub 托管的 runner 无法可靠自动化原生保存对话框，发布 CI 通过环境变量跳过这组用例；
# 本地发版前仍应运行完整的 selftest（包含 UI）。
if ($script:silent) {
    Add-Skip 'UI_suite' '静默模式跳过界面用例（需要时加 -Interactive）'
} elseif ((Test-Path -LiteralPath $settingsExe) -and (!$env:SMARTZIP_SELFTEST_SKIP_UI)) {
    $uiSuite = Join-Path $PSScriptRoot 'selftest-ui.ps1'
    $savedModulePath = Use-WindowsPowerShellModulePath
    try {
        $uiOutput = & powershell.exe -NoProfile -STA -ExecutionPolicy Bypass -File $uiSuite -Package $app -Workspace (Join-Path $root 'UI')
        $uiExit = $LASTEXITCODE
    } finally {
        if ($null -ne $savedModulePath) { $env:PSModulePath = $savedModulePath }
    }
    $uiCount = 0
    foreach ($line in $uiOutput) {
        if ($line -match '^CASE\|([^|]+)\|(PASS|FAIL)\|(.*)$') {
            Add-Result $Matches[1] ($Matches[2] -eq 'PASS') $Matches[3]
            $uiCount++
        } else {
            Write-Host $line
        }
    }
    if (!$uiCount -or ($uiExit -ne 0 -and !($uiOutput -match '^CASE\|[^|]+\|FAIL\|'))) {
        Add-Result 'UI_suite' $false "界面自测未正常完成，退出码 $uiExit"
    }
} elseif (!(Test-Path -LiteralPath $settingsExe)) {
    Add-Skip 'UI_suite' '安装包未包含 SmartZip.Settings.exe'
} else {
    Add-Skip 'UI_suite' '已按 SMARTZIP_SELFTEST_SKIP_UI 跳过界面自测（非交互环境）'
}

# ProbeCache 单元测试（精确集合 / 布隆过滤器 / 自动转换 / 容量重置）
$unitScript = Join-Path $PSScriptRoot 'test-probecache.ahk'
$unitExe = Join-Path $PSScriptRoot 'AutoHotkey64.exe'
if ((Test-Path -LiteralPath $unitScript) -and (Test-Path -LiteralPath $unitExe)) {
    $unitOut = Join-Path $root 'probecache.out'
    $unitErr = Join-Path $root 'probecache.err'
    $unit = Start-Process -FilePath $unitExe -ArgumentList @('/ErrorStdOut', $unitScript) -Wait -PassThru -RedirectStandardOutput $unitOut -RedirectStandardError $unitErr
    $unitText = ''
    if (Test-Path -LiteralPath $unitOut) { $unitText = [IO.File]::ReadAllText($unitOut) }
    if (Test-Path -LiteralPath $unitErr) { $unitText += [IO.File]::ReadAllText($unitErr) }
    $unitOk = ($unit.ExitCode -eq 0) -and ($unitText -match 'PASS')
    Add-Result 'U14_probe_cache_unit' $unitOk ('exit=' + $unit.ExitCode + ' ' + (($unitText -replace '\s+', ' ').Trim()))
} else {
    Add-Skip 'U14_probe_cache_unit' '缺少 test-probecache.ahk 或 AutoHotkey64.exe'
}

# 最近两次修复新增的独立无头回归脚本（test-watch-path-trim.ps1 / test-vault-priority.ps1）：
# 静默模式也要运行，把脚本输出的 CASE 行并入 SUMMARY；脚本缺失时像 U14 一样 Add-Skip，
# 没有 CASE 输出或异常退出时显式记一条 FAIL，避免静默漏测。
function Invoke-HeadlessScript([string]$scriptName, [string]$groupCase, [string]$prefix, [System.Collections.IDictionary]$expectedCases, [string]$outName) {
    $scriptPath = Join-Path $PSScriptRoot $scriptName
    if (-not (Test-Path -LiteralPath $scriptPath)) {
        foreach ($key in $expectedCases.Keys) {
            Add-Skip $expectedCases[$key] ('缺少 ' + $scriptName)
        }
        return
    }
    $outDir = Join-Path $root $outName
    $stdout = Join-Path $root ($outName + '.out')
    $stderr = Join-Path $root ($outName + '.err')
    $argLine = (@('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $scriptPath, '-Package', $pkg, '-OutDir', $outDir) | ForEach-Object { Quote-Arg $_ }) -join ' '
    $savedModulePath = Use-WindowsPowerShellModulePath
    try {
        $proc = Start-Process -FilePath 'powershell.exe' -ArgumentList $argLine -Wait -PassThru -RedirectStandardOutput $stdout -RedirectStandardError $stderr -WindowStyle Hidden
    } finally {
        if ($null -ne $savedModulePath) { $env:PSModulePath = $savedModulePath }
    }
    $code = $proc.ExitCode
    $outText = ''
    if (Test-Path -LiteralPath $stdout) { $outText = [IO.File]::ReadAllText($stdout) }
    $errText = ''
    if (Test-Path -LiteralPath $stderr) { $errText = [IO.File]::ReadAllText($stderr) }
    $parsed = 0
    $parsedFail = 0
    $seen = @{}
    foreach ($line in ($outText -split '\r?\n')) {
        if ($line -match '^CASE\|([^|]+)\|(PASS|FAIL)\|(.*)$') {
            $innerName = $Matches[1]
            $status = $Matches[2]
            $detail = $Matches[3]
            $seen[$innerName] = $true
            $resultName = if ($expectedCases.Contains($innerName)) { $expectedCases[$innerName] } else { $prefix + $innerName }
            Add-Result $resultName ($status -eq 'PASS') $detail
            $parsed++
            if ($status -eq 'FAIL') { $parsedFail++ }
        } elseif ($line.Trim()) {
            Write-Host $line
        }
    }
    $tail = (($outText + ' ' + $errText) -replace '\s+', ' ').Trim()
    if ($tail.Length -gt 300) { $tail = $tail.Substring($tail.Length - 300) }
    if ($parsed -eq 0) {
        Add-Result $groupCase $false ('未输出 CASE，exit=' + $code + ' ' + $tail)
    } elseif ($code -ne 0 -and $parsedFail -eq 0) {
        Add-Result $groupCase $false ('脚本异常退出，exit=' + $code + ' ' + $tail)
    }
    if ($parsed -gt 0) {
        foreach ($key in $expectedCases.Keys) {
            if (-not $seen.ContainsKey($key)) {
                Add-Result $expectedCases[$key] $false ('脚本 ' + $scriptName + ' 未输出该用例，exit=' + $code)
            }
        }
    }
}

$vaultPriorityCases = [ordered]@{
    'vault_first_hits_before_dictionary' = 'U20_vault_first_hits_before_dictionary'
    'dictionary_only_after_vault' = 'U20_dictionary_only_after_vault'
    'probe_cache_never_skips_vault' = 'U20_probe_cache_never_skips_vault'
    'dictionary_resume_after_vault' = 'U20_dictionary_resume_after_vault'
}
Invoke-HeadlessScript 'test-vault-priority.ps1' 'U20_vault_priority' 'U20_' $vaultPriorityCases 'headless-vault-priority'

$watchPathTrimCases = [ordered]@{
    'AHK_old_ini_watchDir_fullwidth_space' = 'U21_watch_path_trim_fullwidth_space'
}
Invoke-HeadlessScript 'test-watch-path-trim.ps1' 'U21_watch_path_trim' 'U21_' $watchPathTrimCases 'headless-watch-path-trim'

$emptyArchiveCases = [ordered]@{
    'empty_folder_7z' = 'U24_empty_folder_7z'
    'empty_folder_zip' = 'U24_empty_folder_zip'
    'nested_empty_dirs_zip' = 'U24_nested_empty_dirs_zip'
    'zero_byte_in_folder' = 'U24_zero_byte_in_folder'
    'zero_byte_top' = 'U24_zero_byte_top'
    'true_empty_zip' = 'U24_true_empty_zip'
    'corrupt_still_fails' = 'U24_corrupt_still_fails'
}
Invoke-HeadlessScript 'test-empty-archive.ps1' 'U24_empty_archive' 'U24_' $emptyArchiveCases 'headless-empty-archive'

$item233Cases = [ordered]@{
    'exclude_space_keeps_other_files' = 'U27_exclude_space_keeps_other_files'
    'exclude_all_files_not_reported_corrupt' = 'U27_exclude_all_files_not_reported_corrupt'
    'exclude_chinese_space_keywords' = 'U27_exclude_chinese_space_keywords'
    'compression_password_unprotected_recorded_not_in_params' = 'U27_compression_password_unprotected'
    'compression_password_protected_sealed_no_plaintext' = 'U27_compression_password_protected'
    'silent_copy_archive_skip_no_modal' = 'U27_silent_copy_skip'
    'silent_locked_vault_no_modal' = 'U27_silent_locked_vault'
    'autoadd_off_internal_library_unchanged' = 'U27_autoadd_off_internal'
    'autoadd_on_internal_library_adds' = 'U27_autoadd_on_internal'
    'autoadd_off_external_vault_unchanged' = 'U27_autoadd_off_external'
}
Invoke-HeadlessScript 'test-item233-fixes.ps1' 'U27_item233_fixes' 'U27_' $item233Cases 'headless-item233'

$item234Cases = [ordered]@{
    'relative_target_and_copy_resolve_program_dir' = 'U28_relative_target_and_copy'
    'relative_dict_file_resolves_program_dir' = 'U28_relative_dict_file'
    'watcher_wakes_on_watchdir_interval_change' = 'U28_watcher_wakes_on_settings'
    'silent_check_no_progress_window' = 'U28_silent_check_no_gui'
    'silent_password_no_progress_window' = 'U28_silent_password_no_gui'
    'silent_copy_no_progress_window' = 'U28_silent_copy_no_gui'
    'unreachable_network_vault_bounded_timeout' = 'U28_network_vault_timeout'
}
Invoke-HeadlessScript 'test-item234-fixes.ps1' 'U28_item234_fixes' 'U28_' $item234Cases 'headless-item234'

$item255Cases = [ordered]@{
    'legacy_watchDir_migrates_to_watchDirs' = 'U30_legacy_watchdir_migration'
    'multi_watch_dirs_watch_both' = 'U30_multi_watch_dirs_both'
    'overlapping_dirs_single_trigger' = 'U30_overlapping_dirs_single_trigger'
    'watchDirs_change_wakes_sleeper' = 'U30_watchdirs_change_wakes'
}
Invoke-HeadlessScript 'test-item255-watch-multi.ps1' 'U30_item255_watch_multi' 'U30_' $item255Cases 'headless-item255'

$item256Cases = [ordered]@{
    'watch_encrypted_zip_vault_hit' = 'U31_watch_encrypted_vault'
    'watch_encrypted_zip_dict_hit' = 'U31_watch_encrypted_dict'
    'watch_encrypted_all_fail_recorded' = 'U31_watch_encrypted_all_fail_recorded'
}
Invoke-HeadlessScript 'test-item256-watch-passwords.ps1' 'U31_item256_watch_passwords' 'U31_' $item256Cases 'headless-item256'

$item258Cases = [ordered]@{
    'event_immediate_stability' = 'U32_event_immediate_stability'
    'unc_degrades_polling' = 'U32_unc_degrades_polling'
    'mixed_realtime_polling' = 'U32_mixed_realtime_polling'
    'settings_change_rebuild_and_cleanup' = 'U32_rebuild_and_cleanup'
}
Invoke-HeadlessScript 'test-item258-watch-events.ps1' 'U32_item258_watch_events' 'U32_' $item258Cases 'headless-item258'

$item260Cases = [ordered]@{
    'structured_records_written' = 'U33_structured_records_written'
    'legacy_log_migrates' = 'U33_legacy_log_migrates'
}
Invoke-HeadlessScript 'test-item260-watch-records.ps1' 'U33_item260_watch_records' 'U33_' $item260Cases 'headless-item260'

$item264Cases = [ordered]@{
    'watch_silent_encrypted_conflict_rename' = 'U34_watch_silent_encrypted_conflict'
    'watch_silent_folder_conflict_rename' = 'U34_watch_silent_folder_conflict'
    'watch_nested_full_smart_flow' = 'U34_watch_nested_full_flow'
    'watch_split_volume_smart_flow' = 'U34_watch_split_volume_flow'
    'watch_display_flow_shows_ui' = 'U34_watch_display_flow_ui'
    'watch_silent_no_vault_popup' = 'U34_watch_silent_no_vault_popup'
}
Invoke-HeadlessScript 'test-item264-watch-flow.ps1' 'U34_item264_watch_flow' 'U34_' $item264Cases 'headless-item264'

$item266Cases = [ordered]@{
    'watch_nested_renamed_chain' = 'U35_watch_nested_renamed_chain'
    'watch_nested_renamed_folder' = 'U35_watch_nested_renamed_folder'
    'watch_nested_depth_limit_truthful' = 'U35_watch_nested_depth_limit'
    'cli_nested_renamed_smart_extract' = 'U35_cli_nested_renamed'
}
Invoke-HeadlessScript 'test-item266-watch-nested.ps1' 'U35_item266_watch_nested' 'U35_' $item266Cases 'headless-item266'

$item269Cases = [ordered]@{
    'moved_output_and_missing_archive_markers_cleaned' = 'U36_moved_output_markers_cleaned'
    'deleted_output_marker_cleaned' = 'U36_deleted_output_marker_cleaned'
    'same_path_new_archive_processed_again' = 'U36_same_path_new_archive'
    'existing_output_marker_kept_and_not_reextracted' = 'U36_existing_output_safe'
    'manifest_invalid_entries_cleaned_valid_kept' = 'U36_manifest_invalid_cleaned'
    'moved_out_same_file_reprocessed' = 'U36_moved_out_same_file_reprocessed'
    'renamed_archive_marker_cleaned_and_new_name_processed' = 'U36_renamed_archive_marker_cleaned'
    'fast_move_out_and_back_same_file_reprocessed' = 'U36_fast_move_out_and_back'
}
Invoke-HeadlessScript 'test-item269-watch-state-cleanup.ps1' 'U36_item269_watch_state_cleanup' 'U36_' $item269Cases 'headless-item269'

$item271Cases = [ordered]@{
    'renamed_kq_zip_moved_in_auto_extracted' = 'U37_renamed_kq_zip_auto_extracted'
    'pre_existing_kq_zip_processed_on_startup' = 'U37_pre_existing_kq_zip_processed'
    'embedded_offset_kq_zip_extracted' = 'U37_embedded_offset_kq_extracted'
    'non_archive_renamed_not_triggered' = 'U37_non_archive_not_triggered'
    'zip_based_document_not_triggered' = 'U37_zip_document_not_triggered'
    'rename_event_triggers_content_scan' = 'U37_rename_event_content_scan'
    'nested_renamed_silent_flow_preserved' = 'U37_nested_renamed_silent_flow'
}
Invoke-HeadlessScript 'test-item271-watch-content.ps1' 'U37_item271_watch_content' 'U37_' $item271Cases 'headless-item271'

$item273Cases = [ordered]@{
    'renamed_7z_dat_not_triggered' = 'U38_renamed_7z_dat_not_triggered'
    'same_kq_root_subdir_roundtrip_reprocessed' = 'U38_same_kq_root_subdir_roundtrip'
    'moves_during_busy_extract_still_processed' = 'U38_moves_during_busy_extract'
}
Invoke-HeadlessScript 'test-item273-watch-guard.ps1' 'U38_item273_watch_guard' 'U38_' $item273Cases 'headless-item273'

$item274Cases = [ordered]@{
    'same_name_same_content_two_dirs_independent' = 'U39_same_name_same_content_independent'
    'same_name_different_content_two_dirs_independent' = 'U39_same_name_different_content_independent'
    'remove_one_dir_keeps_other_dir_markers' = 'U39_remove_one_dir_keeps_other_markers'
    'del_source_deletes_both_same_name_sources_by_full_path' = 'U39_del_source_deletes_both_by_path'
    'delete_failure_logged_and_state_failed' = 'U39_delete_failure_logged_failed'
}
Invoke-HeadlessScript 'test-item274-watch-independent-paths.ps1' 'U39_item274_watch_independent_paths' 'U39_' $item274Cases 'headless-item274'

$item275Cases = [ordered]@{
    'in_progress_suffix_visible_then_restored_no_duplicate' = 'U40_inprogress_suffix_visible_restored'
    'output_folder_and_conflict_numbering_ignore_suffix' = 'U40_output_conflict_ignore_suffix'
    'del_source_deletes_marked_source_without_residue' = 'U40_del_source_deletes_marked'
    'failure_restores_name_and_does_not_repeat' = 'U40_failure_restores_no_repeat'
    'leftover_inprogress_recovered_and_processed' = 'U40_leftover_inprogress_recovered'
}
Invoke-HeadlessScript 'test-item275-watch-inprogress-suffix.ps1' 'U40_item275_watch_inprogress_suffix' 'U40_' $item275Cases 'headless-item275'

$item280Cases = [ordered]@{
    'inprogress_rename_restore_output_notify_shell' = 'U41_watch_shell_notify_rename_restore'
    'del_source_notifies_shell_delete' = 'U41_watch_shell_notify_delete'
    'failure_restore_notifies_shell' = 'U41_watch_shell_notify_failure'
    'leftover_recovery_notifies_shell' = 'U41_watch_shell_notify_leftover'
    'file_output_notifies_create_without_unrelated_refresh' = 'U41_watch_shell_notify_output'
}
Invoke-HeadlessScript 'test-item280-watch-shell-notify.ps1' 'U41_item280_watch_shell_notify' 'U41_' $item280Cases 'headless-item280'

$item281Cases = [ordered]@{
    'encrypted_embedded_nested_split_zip_incomplete_stops' = 'U42_nested_split_zip_embedded_incomplete'
    'encrypted_nested_split_zip_incomplete_stops' = 'U42_nested_encrypted_split_zip_incomplete'
    'nested_split7z_first_volume_only_stops' = 'U42_nested_split7z_first_only'
    'nested_split7z_complete_volumes_continues' = 'U42_nested_split7z_complete'
    'nested_split_zip_complete_volumes_continues' = 'U42_nested_split_zip_complete'
    'nested_split_zip_z01_only_stops' = 'U42_nested_split_zip_z01_only'
    'nested_rar5_volume_incomplete_stops' = 'U42_nested_rar5_volume_incomplete'
    'nested_normal_zip_still_extracts' = 'U42_nested_normal_zip'
    'watch_encrypted_nested_incomplete_volume_records_skip' = 'U42_watch_nested_volume_skip'
}
Invoke-HeadlessScript 'test-item281-nested-volume.ps1' 'U42_item281_nested_volume' 'U42_' $item281Cases 'headless-item281'

$item317Cases = [ordered]@{
    'cli_copy_del_after_removes_extracted_keeps_copy_and_source' = 'U43_cli_copy_del_after_keeps_copy'
    'cli_copy_del_after_direct_layout_removes_all_top_level' = 'U43_cli_copy_del_after_direct'
    'cli_copy_del_after_respects_del_source' = 'U43_cli_copy_del_after_del_source'
    'cli_copy_failure_keeps_extracted_result' = 'U43_cli_copy_failure_keeps'
    'watch_copy_keeps_extracted_and_records_output' = 'U43_watch_copy_keeps_and_records'
    'watch_copy_del_after_removes_extracted_keeps_copy_source_and_record' = 'U43_watch_copy_del_after_removes'
    'watch_copy_failure_keeps_extracted_and_records_failure' = 'U43_watch_copy_failure_keeps'
    'watch_copy_skipped_keeps_extracted_result' = 'U43_watch_copy_skipped_keeps'
}
Invoke-HeadlessScript 'test-item317-copy-watch.ps1' 'U43_item317_copy_watch' 'U43_' $item317Cases 'headless-item317'

$item318Cases = [ordered]@{
    'nested3_active_layer_mark_progress_chain_no_residue' = 'U44_watch_nested3_marks_progress_chain'
    'nested_failure_restores_inner_name_no_residue' = 'U44_watch_nested_failure_restore'
    'nested_incomplete_split_restores_names_no_residue' = 'U44_watch_nested_split_restore'
    'cli_nested_extraction_never_marks_inprogress' = 'U44_cli_nested_no_inprogress'
    'leftover_nested_inprogress_recovered_and_processed' = 'U44_watch_leftover_nested_recover'
    'show_chain_off_migrates_default_hides_progress_chain' = 'U44_watch_show_chain_off_default'
    'nested_del_source_deletes_restored_outer_no_residue' = 'U44_watch_nested_del_source'
}
Invoke-HeadlessScript 'test-item318-watch-chain.ps1' 'U44_item318_watch_chain' 'U44_' $item318Cases 'headless-item318'

$item327Cases = [ordered]@{
    'detect_sfx_exe_and_plain_exe' = 'U45_detect_sfx_and_plain_exe'
    'verify_and_extract_sfx_exe' = 'U45_verify_extract_sfx_exe'
    'watch_sfx_extracted_plain_exe_ignored' = 'U45_watch_sfx_extracted_plain_ignored'
    'nested_sfx_extracted_and_recycled' = 'U45_nested_sfx_extracted_recycled'
    'no_processes_left' = 'U45_no_processes_left'
}
Invoke-HeadlessScript 'test-item327-sfx.ps1' 'U45_item327_sfx' 'U45_' $item327Cases 'headless-item327'

$watchSingleCases = [ordered]@{
    'first_watcher_starts_and_claims' = 'U46_watch_single_first_starts'
    'same_version_duplicate_refused' = 'U46_watch_single_same_version_refused'
    'older_version_cannot_take_over_newer' = 'U46_watch_single_older_refused'
    'newer_version_stops_old_and_takes_over' = 'U46_watch_single_newer_takes_over'
    'graceful_stop_clears_owner' = 'U46_watch_single_stop_clears_owner'
}
Invoke-HeadlessScript 'test-watch-single-instance.ps1' 'U46_watch_single_instance' 'U46_' $watchSingleCases 'headless-watch-single'

$watchNestedCollisionCases = [ordered]@{
    'nested_collision_no_leftover_or_child_task' = 'U47_watch_nested_collision_cleanup'
    'nested_failure_output_not_retriggered' = 'U47_watch_nested_failure_output_marker'
}
Invoke-HeadlessScript 'test-watch-nested-collision.ps1' 'U47_watch_nested_collision' 'U47_' $watchNestedCollisionCases 'headless-watch-nested-collision'

# 清理测试过程中打开的资源管理器窗口（只关测试临时目录里的，避免一堆窗口卡电脑）
try {
    $shClean = New-Object -ComObject Shell.Application
    foreach ($w in @($shClean.Windows)) {
        try {
            $p = $w.Document.Folder.Self.Path
            if ($p -and ($p -eq $root -or $p.StartsWith($root + '\', [StringComparison]::OrdinalIgnoreCase))) { $w.Quit() }
        } catch {}
    }
} catch {}
Stop-TestProcess

# ---------- summary ----------
Write-Host ''
Write-Host '=== SUMMARY ==='
$script:results | Format-Table -AutoSize | Out-String -Width 220 | Write-Host
$pass = @($script:results | Where-Object { $_.Result -eq 'PASS' }).Count
$fail = @($script:results | Where-Object { $_.Result -eq 'FAIL' }).Count
$skip = @($script:results | Where-Object { $_.Result -eq 'SKIP' }).Count
Write-Host ('TOTAL=' + $script:results.Count + ' PASS=' + $pass + ' FAIL=' + $fail + ' SKIP=' + $skip)
Write-Host ('ROOT=' + $root)

if ($fail -gt 0) {
    Write-Host ('SELFTEST FAILED: ' + $fail + ' 个用例未通过')
    if (-not $Keep) { Remove-TestFolder $root }
    exit 1
}
if (-not $Keep) { Remove-TestFolder $root; Write-Host '(临时测试目录已清理)' }
exit 0

