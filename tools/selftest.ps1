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
    $script:ini = [regex]::Replace($script:ini, $pat, { param($m) $rep })
}
function Set-Section([string]$name, [string[]]$items) {
    $pat = '(?s)(\[' + [regex]::Escape($name) + '\]\r?\n).*?(?=(\r?\n\[)|\z)'
    $body = '[' + $name + ']' + $nl + ($items -join $nl)
    $script:ini = [regex]::Replace($script:ini, $pat, { param($m) $body })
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
[IO.File]::WriteAllText((Join-Path $app 'SmartZip.ini'), $script:ini, $enc)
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
Get-ChildItem $arch -File | Select-Object Name, Length | Format-Table -AutoSize | Out-String -Width 100 | Write-Host
Write-Host 'SOURCES DONE'
# ---------- runner ----------
$script:results = @()
function Add-Result([string]$name, [bool]$ok, [string]$detail) {
    $label = if ($ok) { 'PASS' } else { 'FAIL' }
    $script:results += [pscustomobject]@{ Case = $name; Result = $label; Detail = $detail }
    Write-Host ('CASE|' + $name + '|' + $label + '|' + $detail)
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
    $ok = $false
    if ($dialog) { $ok = $true }
    if ($expectText -and ($r.Log -match [regex]::Escape($expectText))) { $ok = $true }
    if ($expectText -and $dialog -and ($r.Title -ne '')) { $ok = $true }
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

# ---------- summary ----------
Write-Host ''
Write-Host '=== SUMMARY ==='
$script:results | Format-Table -AutoSize | Out-String -Width 220 | Write-Host
$pass = @($script:results | Where-Object { $_.Result -eq 'PASS' }).Count
$fail = @($script:results | Where-Object { $_.Result -eq 'FAIL' }).Count
Write-Host ('TOTAL=' + $script:results.Count + ' PASS=' + $pass + ' FAIL=' + $fail)
Write-Host ('ROOT=' + $root)

if (-not $Keep) { Remove-Item $root -Recurse -Force -ErrorAction SilentlyContinue; Write-Host '(临时测试目录已清理)' }

