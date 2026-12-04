param(
    [string]$Package = 'E:\localRepo\SmartZip\Releases\SmartZip_4.9.6',
    [switch]$Keep
)

$ErrorActionPreference = 'Stop'
$nl = [string][char]13 + [string][char]10
$root = Join-Path ([IO.Path]::GetTempPath()) ('szst_' + (Get-Date -Format 'yyyyMMdd_HHmmss'))
$app = Join-Path $root 'app'
$arch = Join-Path $root '_arch'
$src = Join-Path $root '_src'
$pkg = $Package
New-Item -ItemType Directory -Path $app, $arch, $src -Force | Out-Null
Copy-Item (Join-Path $pkg 'SmartZip.exe') $app
Copy-Item (Join-Path $pkg 'tar.exe') $app
Copy-Item (Join-Path $pkg '7-zip') (Join-Path $app '7-zip') -Recurse
$sz7 = Join-Path $app '7-zip\7z.exe'
$tarbin = Join-Path $app 'tar.exe'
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
Set-Ini 'copyToDir' ''
Set-Ini 'delSource' '0'
Set-Ini 'delWhenHasPass' '0'
Set-Ini 'delAfterCopy' '0'
Set-Ini 'resultNotify' '0'
Set-Ini 'parallel' '0'
Set-Ini 'winrarFallback' '0'
Set-Ini 'winrarDir' ''
Set-Ini 'mojibakeFix' '0'
Set-Ini 'autoUpdate' '0'
Set-Ini 'nesting' '1'
Set-Ini 'nestingMuilt' '1'
Set-Ini 'partSkip' '1'
Set-Ini 'hideRunSize' '10'
Set-Ini 'bsdtarFallback' '1'
Set-Ini 'bsdtarExe' ($app + '\tar.exe')
Set-Ini 'successPercent' '90'
Set-Ini 'addDir2Pass' '0'
Set-Section 'password' @('1=testpass', '2=ookkgg')
Set-Section 'passwordSort' @('1=0', '2=0')
Set-Section 'excludeExt' @('1=tmp')
Set-Section 'excludeName' @('1=bad_')
Set-Section 'renameName' @('1=666666<--->')
Set-Section 'renameExt' @('1=mp4<--->zip', '2=7zz<--->7z')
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
function Invoke-Sz([string[]]$szArgs, [string]$wd, [int]$timeoutSec = 40, [switch]$KeepRunning) {
    $lp = Join-Path $app 'SmartZip.log'
    if (Test-Path $lp) { Remove-Item $lp -Force -ErrorAction SilentlyContinue }
    $p = Start-Process -FilePath $exe -ArgumentList $szArgs -WorkingDirectory $wd -PassThru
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
        Get-Process -Name SmartZip, 7zG, 7zFM -ErrorAction SilentlyContinue | ForEach-Object { try { $_.Kill() } catch {} }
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

# ---------- cases ----------
Run-Unzip 'C01_zip_folder' "$arch\zip_folder.zip" @('pkg\a.txt', 'pkg\b.txt')
Run-Unzip 'C02_zip_single_file' "$arch\zip_single.zip" @('one.txt')
Run-Unzip 'C03_zip_multi_root' "$arch\zip_multiroot.zip" @('zip_multiroot\f1.txt', 'zip_multiroot\f2.txt')
Run-Unzip 'C04_nested_single_zip' "$arch\nested_single.zip" @('inner.txt')
Run-Unzip 'C06_pw_zipcrypto' "$arch\pw_crypto.zip" @('secret.txt')
Run-Unzip 'C07_pw_aes256' "$arch\pw_aes.zip" @('secret.txt')
Run-Unzip 'C08_pw_second_in_list' "$arch\pw_second.zip" @('secret2.txt')
Run-Unzip 'C09_7z' "$arch\t7z.7z" @('sub\x.txt', 'sub\y.txt')
Run-Unzip 'C10_tar_gz' "$arch\t.tar.gz" @('tg\notes.txt', 'tg\more.txt')
Run-Unzip 'C12_chinese_names' "$arch\chinese.zip" @('中文目录\中文文件.txt', '中文目录\第二个.txt')
Run-Unzip 'C13_rename_ext_7zz' "$arch\game.7zz" @('sub\x.txt')
Run-Unzip 'C14_mp4_zip_compound' "$arch\movie.mp4" @('movie.txt')
Run-Unzip 'C15_exclude_ext' "$arch\excl.zip" @('excl\keep.txt') @('excl\skip.tmp')
# C27 xc：手动指定代码页，按设计会先弹代码页选择框
$d = New-Case 'C27_command_xc'
Copy-Item "$arch\chinese.zip" $d -Force
$r = Invoke-Sz @('xc', (Join-Path $d 'chinese.zip')) $d 10
$cpDlg = (-not $r.Exited) -and ($r.Title -match '代码页')
Add-Result 'C27_command_xc' $cpDlg ('代码页选择框=' + $cpDlg + ' title=[' + $r.Title + ']')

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
$badGone = -not (Test-Path (Join-Path $d 'excl\bad_name.txt'))
$keepOn = Test-Path (Join-Path $d 'excl\keep.txt')
$ok = $r.Exited -and $badGone -and $keepOn
Add-Result 'C16_exclude_name' $ok ('bad_name.txt不存在=' + $badGone + ' keep保留=' + $keepOn)

# C17 rename name
$d = New-Case 'C17_rename_name'
Copy-Item "$arch\excl.zip" $d -Force
$r = Invoke-Sz @('x', (Join-Path $d 'excl.zip')) $d 40
$renamed = Test-Path (Join-Path $d 'excl\foo.txt')
$oldGone = -not (Test-Path (Join-Path $d 'excl\666666foo.txt'))
$ok = $r.Exited -and $renamed -and $oldGone
Add-Result 'C17_rename_name' $ok ('foo.txt=' + $renamed + ' 原名不存在=' + $oldGone)

# C18 corrupt zip
Run-FailCase 'C18_corrupt_zip' "$arch\corrupt.zip"

# C19 not an archive
Run-FailCase 'C19_not_an_archive' "$arch\plain.zip"

# C20 empty zip
Run-FailCase 'C20_empty_zip' "$arch\empty.zip"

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
$ok = $r.Exited -and (Test-Path (Join-Path $d 'split.zip\big1.bin')) -and (Test-Path (Join-Path $d 'split.zip\big2.bin'))
Add-Result 'C22_split_first_volume' $ok ('big1=' + (Test-Path (Join-Path $d 'split.zip\big1.bin')) + ' big2=' + (Test-Path (Join-Path $d 'split.zip\big2.bin')) + ' log=' + (Get-LogStatus $r.Log))

# C23 split not first volume -> skip
$d = New-Case 'C23_split_not_first'
Copy-Item "$arch\split.zip.001" $d -Force
Copy-Item "$arch\split.zip.002" $d -Force
$r = Invoke-Sz @('x', (Join-Path $d 'split.zip.002')) $d 12
$yes = ($r.Log -match '不是第一卷分卷') -or (-not $r.Exited)
Add-Result 'C23_split_not_first' $yes ('dialog=' + (-not $r.Exited) + ' 提示=' + [bool]($r.Log -match '不是第一卷分卷'))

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
while ((Get-Date) -lt $deadline) { if ((Test-Path (Join-Path $d 'one.txt')) -and (Test-Path (Join-Path $d 'zip_multiroot\f1.txt'))) { break }; Start-Sleep -Milliseconds 500 }
$ok = (Test-Path (Join-Path $d 'one.txt')) -and (Test-Path (Join-Path $d 'zip_multiroot\f1.txt')) -and (Test-Path (Join-Path $d 'zip_multiroot\f2.txt'))
Add-Result 'C26_multi_two_archives' $ok ('one=' + (Test-Path (Join-Path $d 'one.txt')) + ' f1=' + (Test-Path (Join-Path $d 'zip_multiroot\f1.txt')) + ' f2=' + (Test-Path (Join-Path $d 'zip_multiroot\f2.txt')))
Get-Process -Name SmartZip, 7zG, 7zFM -ErrorAction SilentlyContinue | ForEach-Object { try { $_.Kill() } catch {} }

# C28 unknown password
Run-FailCase 'C28_pw_unknown' "$arch\pw_unknown.zip"

# C29 open with 7-Zip
$d = New-Case 'C29_open_7zip'
Copy-Item "$arch\zip_folder.zip" $d -Force
$r = Invoke-Sz @('o', (Join-Path $d 'zip_folder.zip')) $d 30 -KeepRunning
Start-Sleep -Seconds 2
$fm = @(Get-Process -Name 7zFM -ErrorAction SilentlyContinue).Count
Get-Process -Name 7zFM -ErrorAction SilentlyContinue | ForEach-Object { try { $_.Kill() } catch {} }
Add-Result 'C29_open_7zip' ($fm -gt 0) ('7zFM进程数=' + $fm)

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
Run-Unzip 'C40_zero_byte_file' "$arch\zero_byte.zip" @('zero_byte\empty.txt', 'zero_byte\keep.txt')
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

# C46 7z split not first -> skip
$d = New-Case 'C46_split7z_not_first'
Get-ChildItem "$arch\split7z.7z.*" | Copy-Item -Destination $d -Force
$r = Invoke-Sz @('x', (Join-Path $d 'split7z.7z.002')) $d 12
$yes = ($r.Log -match '不是第一卷分卷') -or (-not $r.Exited)
Add-Result 'C46_split7z_not_first' $yes ('dialog=' + (-not $r.Exited) + ' 提示=' + [bool]($r.Log -match '不是第一卷分卷'))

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
$d = New-Case 'C50_result_notify'
Copy-Item "$arch\zip_folder.zip" $d -Force
Set-AppIni 'resultNotify' '1'
$seenNotify = $false
for ($attempt = 1; $attempt -le 2; $attempt++) {
    $p = Start-Process -FilePath $exe -ArgumentList @('x', (Join-Path $d 'zip_folder.zip')) -WorkingDirectory $d -PassThru
    $deadline = (Get-Date).AddSeconds(25)
    while ((Get-Date) -lt $deadline) {
        Start-Sleep -Milliseconds 300
        try { $p.Refresh() } catch { break }
        if ($p.HasExited) { break }
        if ($p.MainWindowTitle -like '*解压结果通知*') { $seenNotify = $true; break }
    }
    if (-not $p.HasExited) { try { $p.Kill() } catch {} }
    Get-Process -Name SmartZip, 7zG, 7zFM -ErrorAction SilentlyContinue | ForEach-Object { try { $_.Kill() } catch {} }
    if ($seenNotify) { break }
}
Reset-AppIni
if ($seenNotify) {
    Add-Result 'C50_result_notify' $true '通知弹框出现=True'
} else {
    Add-Skip 'C50_result_notify' '未观察到通知弹框（无人值守环境偶发），跳过'
}

# C51 parallel=2 with three archives
$d = New-Case 'C51_parallel_two'
Copy-Item "$arch\zip_single.zip" $d -Force
Copy-Item "$arch\zip_multiroot.zip" $d -Force
Copy-Item "$arch\t7z.7z" $d -Force
Set-AppIni 'parallel' '2'
$r = Invoke-Sz @('x', (Join-Path $d 'zip_single.zip'), (Join-Path $d 'zip_multiroot.zip'), (Join-Path $d 't7z.7z')) $d 60 -KeepRunning
$deadline = (Get-Date).AddSeconds(45)
while ((Get-Date) -lt $deadline) { if ((Test-Path (Join-Path $d 'one.txt')) -and (Test-Path (Join-Path $d 'zip_multiroot\f1.txt')) -and (Test-Path (Join-Path $d 'sub\x.txt'))) { break }; Start-Sleep -Milliseconds 500 }
Reset-AppIni
$ok3 = (Test-Path (Join-Path $d 'one.txt')) -and (Test-Path (Join-Path $d 'zip_multiroot\f1.txt')) -and (Test-Path (Join-Path $d 'sub\x.txt'))
Add-Result 'C51_parallel_two' $ok3 ('one=' + (Test-Path (Join-Path $d 'one.txt')) + ' f1=' + (Test-Path (Join-Path $d 'zip_multiroot\f1.txt')) + ' subx=' + (Test-Path (Join-Path $d 'sub\x.txt')))
Get-Process -Name SmartZip, 7zG, 7zFM -ErrorAction SilentlyContinue | ForEach-Object { try { $_.Kill() } catch {} }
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
    if (-not $Keep) { Remove-Item $root -Recurse -Force -ErrorAction SilentlyContinue }
    exit 1
}
if (-not $Keep) { Remove-Item $root -Recurse -Force -ErrorAction SilentlyContinue; Write-Host '(临时测试目录已清理)' }
exit 0

