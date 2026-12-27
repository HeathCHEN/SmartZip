# Targeted headless checks for item 233 (item 230 audit findings 1-5).
# Uses only synthetic archives/vaults/dictionaries; never reads the real user vault/archives.
param(
    [Parameter(Mandatory)][string]$Package,
    [string]$OutDir = ''
)
$ErrorActionPreference = 'Stop'
# 统一隔离 LOCALAPPDATA/TEMP，测试不得写入真实用户预览缓存目录。
. (Join-Path $PSScriptRoot 'isolate-test-env.ps1')
$null = Initialize-TestIsolation -Name 'test-item233-fixes'
# 测试夹具删除走永久删除，避免污染真实回收站（产品正常运行时无此变量）。
$env:SMARTZIP_TEST_PERMANENT_DELETE = '1'
$packagePath = (Resolve-Path -LiteralPath $Package).Path
if (!$OutDir) { $OutDir = Join-Path ([IO.Path]::GetTempPath()) ('sz-item233-' + [guid]::NewGuid().ToString('N')) }
$OutDir = [IO.Path]::GetFullPath($OutDir)
if (Test-Path -LiteralPath $OutDir) { Remove-Item -LiteralPath $OutDir -Recurse -Force }
New-Item -ItemType Directory -Path $OutDir -Force | Out-Null

$ws = Join-Path $OutDir 'workspace'
New-Item -ItemType Directory -Path $ws -Force | Out-Null
Copy-Item -LiteralPath (Join-Path $packagePath 'SmartZip.exe') (Join-Path $ws 'SmartZip.exe') -Force
Copy-Item -LiteralPath (Join-Path $packagePath '7-zip') (Join-Path $ws '7-zip') -Recurse -Force
if (Test-Path -LiteralPath (Join-Path $packagePath 'SmartZip.Settings.exe')) {
    Copy-Item -LiteralPath (Join-Path $packagePath 'SmartZip.Settings.exe') (Join-Path $ws 'SmartZip.Settings.exe') -Force
}
$exe = Join-Path $ws 'SmartZip.exe'
$sz7 = Join-Path $ws '7-zip\7z.exe'
$local = Join-Path $ws 'localappdata'
New-Item -ItemType Directory -Path $local -Force | Out-Null
$enc = New-Object System.Text.UTF8Encoding($false)
$vaultBlock = @"
[passwordVault]
version=1
mode=ask
data1=5+q0WCFpRgMM/wS3i3/MV4bl93XZ5AXtCEvCJ10WqSllk3ezAtg27SYUk8+8yrq9hDU4ovXKta7fm2+scivQhBGULoU1XGECiBnw18xT7dI6Cb14jU0VhG3upUQDe9tymEURQio0ILePiHCWhjoDmQLpxmKuUJj7gX4E2nlbumXZhsA/FmG25XiY2Wy36gXq5A77McjR8qWfqiIRFy+ijIst24ipIvgHCwNpvP8goyIyoHcTdQ6cfZBf1w==
"@
# The synthetic vault above was sealed with synthetic unlock password UnlockPass230;
# it contains WrongPass1 / Right230 only. It is not the real user vault.

function Write-Ini([string]$extra = '') {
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
partSkip=0
copyTo=0
delSource=0
delWhenHasPass=0
logLevel=5
cmdLog=1
embeddedAuto=1
dynamicPassSort=1
autoAddPass=0
addDir2Pass=0
"@
    [IO.File]::WriteAllText((Join-Path $ws 'SmartZip.ini'), $ini + "`r`n" + $extra, $enc)
}
function Clear-Logs {
    foreach ($f in 'SmartZip.log','log.txt','cmdLog.txt') {
        $p = Join-Path $ws $f
        if (Test-Path -LiteralPath $p) { Remove-Item -LiteralPath $p -Force }
    }
}
function Invoke-Sz([string]$argLine, [int]$timeoutSec = 30) {
    Clear-Logs
    $oldLocal = $env:LOCALAPPDATA
    $env:LOCALAPPDATA = $local
    try {
        $p = Start-Process -FilePath $exe -ArgumentList $argLine -WorkingDirectory $ws -PassThru -WindowStyle Hidden
        $exited = $p.WaitForExit($timeoutSec * 1000)
        if (-not $exited) { try { $p.Kill() } catch {} }
    } finally { $env:LOCALAPPDATA = $oldLocal }
    $code = if ($exited) { $p.ExitCode } else { 'TIMEOUT' }
    return [pscustomobject]@{ Exited = $exited; Code = $code }
}
function Read-Text([string]$name) {
    $p = Join-Path $ws $name
    if (Test-Path -LiteralPath $p) { return [IO.File]::ReadAllText($p, [Text.Encoding]::UTF8) }
    return ''
}
function Read-Result([string]$path) {
    if (!(Test-Path -LiteralPath $path)) { return $null }
    try { return (Get-Content -LiteralPath $path -Raw -Encoding UTF8 | ConvertFrom-Json) } catch { return $null }
}
function Result-Errors($json) {
    $msgs = @()
    if ($json) {
        foreach ($task in @($json.tasks)) { foreach ($e in @($task.errors)) { if ($e.message) { $msgs += [string]$e.message } } }
    }
    return ($msgs -join ' ; ')
}
function Get-IniPasswordValues([string]$iniText) {
    $section = ''
    $vals = @()
    foreach ($line in ($iniText -split '\r?\n')) {
        if ($line -match '^\s*\[(.*?)\]\s*$') { $section = $Matches[1]; continue }
        if ($section -eq 'password' -and $line -match '^\d+=(.*)$') { $vals += $Matches[1] }
    }
    return $vals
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
        if ($LASTEXITCODE -ne 0) { throw ("7z failed: " + ($out -join "`n")) }
    } finally { Pop-Location }
}

$src = Join-Path $OutDir 'src'
New-Item -ItemType Directory -Path $src -Force | Out-Null
$failed = 0
function Report([string]$name, [bool]$ok, [string]$detail) {
    Write-Output ("CASE|$name|" + $(if ($ok) { 'PASS' } else { 'FAIL' }) + "|$detail")
    if (!$ok) { $script:failed++ }
}

# ---------- 233-1: quoted exclude rules ----------
try {
    $d = Join-Path $src 'ex1'
    New-Item -ItemType Directory -Path (Join-Path $d 'src') -Force | Out-Null
    Set-Content -LiteralPath (Join-Path $d 'src\my file.txt') -Value 'aaa' -Encoding ASCII
    Set-Content -LiteralPath (Join-Path $d 'src\file2.txt') -Value 'ccc' -Encoding ASCII
    Set-Content -LiteralPath (Join-Path $d 'src\other.txt') -Value 'bbb' -Encoding ASCII
    New-Zip (Join-Path $d 'test.zip') (Join-Path $d 'src') @('my file.txt','file2.txt','other.txt')
    Write-Ini ("[excludeName]`r`n1=my file`r`n")
    $out = Join-Path $d 'out'; New-Item -ItemType Directory -Path $out -Force | Out-Null
    $resPath = Join-Path $d 'res.json'
    $r = Invoke-Sz ('x --notify=off --open-folder=off --result="' + $resPath + '" --output="' + $out + '" "' + (Join-Path $d 'test.zip') + '"')
    $json = Read-Result $resPath
    $files = @(Get-ChildItem -LiteralPath $out -Recurse -Force -File -ErrorAction SilentlyContinue | ForEach-Object Name)
    $ok = $r.Exited -and ($r.Code -eq 0) -and $json -and ($json.status -eq 'ok') -and
        ($files -contains 'file2.txt') -and ($files -contains 'other.txt') -and ($files -notcontains 'my file.txt')
    Report 'exclude_space_keeps_other_files' $ok ("exit=" + $r.Code + " status=" + $(if ($json) { $json.status } else { 'no-json' }) + " files=" + ($files -join ','))

    # Only excluded file: must succeed empty, not misreport damaged
    $d2 = Join-Path $src 'ex2'
    New-Item -ItemType Directory -Path (Join-Path $d2 'src') -Force | Out-Null
    Set-Content -LiteralPath (Join-Path $d2 'src\my file.txt') -Value 'aaa' -Encoding ASCII
    New-Zip (Join-Path $d2 'only.zip') (Join-Path $d2 'src') @('my file.txt')
    Write-Ini ("[excludeName]`r`n1=my file`r`n")
    $out2 = Join-Path $d2 'out'; New-Item -ItemType Directory -Path $out2 -Force | Out-Null
    $res2 = Join-Path $d2 'res.json'
    $r2 = Invoke-Sz ('x --notify=off --open-folder=off --result="' + $res2 + '" --output="' + $out2 + '" "' + (Join-Path $d2 'only.zip') + '"')
    $json2 = Read-Result $res2
    $log2 = Read-Text 'SmartZip.log'
    $ok2 = $r2.Exited -and ($r2.Code -eq 0) -and $json2 -and ($json2.status -eq 'ok') -and ($log2 -notmatch '损坏|密码错误')
    Report 'exclude_all_files_not_reported_corrupt' $ok2 ("exit=" + $r2.Code + " status=" + $(if ($json2) { $json2.status } else { 'no-json' }))

    # Chinese keyword with ASCII space and full-width space (U+3000)
    $d3 = Join-Path $src 'ex3'
    New-Item -ItemType Directory -Path (Join-Path $d3 'src') -Force | Out-Null
    $fullSpace = [string][char]0x3000
    Set-Content -LiteralPath (Join-Path $d3 ('src\广告 推广.txt')) -Value 'bad' -Encoding UTF8
    Set-Content -LiteralPath (Join-Path $d3 ('src\广告' + $fullSpace + '推广.txt')) -Value 'bad2' -Encoding UTF8
    Set-Content -LiteralPath (Join-Path $d3 'src\keep.txt') -Value 'keep' -Encoding ASCII
    New-Zip (Join-Path $d3 'cn.zip') (Join-Path $d3 'src') @(('广告 推广.txt'),('广告' + $fullSpace + '推广.txt'),'keep.txt')
    Write-Ini ("[excludeName]`r`n1=广告 推广`r`n2=广告" + $fullSpace + "推广`r`n")
    $out3 = Join-Path $d3 'out'; New-Item -ItemType Directory -Path $out3 -Force | Out-Null
    $res3 = Join-Path $d3 'res.json'
    $r3 = Invoke-Sz ('x --notify=off --open-folder=off --result="' + $res3 + '" --output="' + $out3 + '" "' + (Join-Path $d3 'cn.zip') + '"')
    $json3 = Read-Result $res3
    $files3 = @(Get-ChildItem -LiteralPath $out3 -Recurse -Force -File -ErrorAction SilentlyContinue | ForEach-Object Name)
    $ok3 = $r3.Exited -and ($r3.Code -eq 0) -and $json3 -and ($json3.status -eq 'ok') -and ($files3 -contains 'keep.txt') -and ($files3.Count -eq 1)
    Report 'exclude_chinese_space_keywords' $ok3 ("exit=" + $r3.Code + " status=" + $(if ($json3) { $json3.status } else { 'no-json' }) + " files=" + ($files3 -join ','))
} catch {
    Report 'exclude_suite' $false $_.Exception.Message
}

# ---------- 233-2: compression --password storage/redaction ----------
try {
    $d = Join-Path $src 'cp1'
    New-Item -ItemType Directory -Path (Join-Path $d 'src') -Force | Out-Null
    Set-Content -LiteralPath (Join-Path $d 'src\a.txt') -Value 'hello' -Encoding ASCII
    Write-Ini ''
    $resPath = Join-Path $d 'res.json'
    $zipPath = Join-Path $d 'out.zip'
    $r = Invoke-Sz ('a --format=zip --output="' + $d + '" --name=out --password=SynthComp233 --result="' + $resPath + '" "' + (Join-Path $d 'src') + '"')
    # --name=out writes out.zip in working dir? Use explicit output cwd: CreateZip source cwd is src dir; archive created next to source? Check both locations.
    $taskLog = Read-Text 'SmartZip.log'
    $logTxt = Read-Text 'log.txt'
    $cmdLog = Read-Text 'cmdLog.txt'
    $created = @(Get-ChildItem -LiteralPath $d -Recurse -Filter 'out.zip' -ErrorAction SilentlyContinue | Select-Object -First 1)
    $json = Read-Result $resPath
    $tested = $false
    if ($created.Count) {
        $p7 = Start-Process -FilePath $sz7 -ArgumentList @('t','-pSynthComp233',($created[0].FullName)) -PassThru -WindowStyle Hidden -Wait
        $tested = ($p7.ExitCode -eq 0)
    }
    $ok = $r.Exited -and ($r.Code -eq 0) -and $json -and ($json.status -eq 'ok') -and $tested -and
        ($taskLog -match '密码使用: 1') -and ($taskLog -match '(?m)^  密码: SynthComp233\s*$') -and
        ($taskLog -notmatch '--password=') -and ($taskLog -notmatch '参数: --password') -and
        ($logTxt -notmatch 'SynthComp233') -and ($logTxt -notmatch '--password=') -and
        ($cmdLog -notmatch 'SynthComp233') -and ($cmdLog -notmatch '--password=')
    Report 'compression_password_unprotected_recorded_not_in_params' $ok ("exit=" + $r.Code + " tested=" + $tested + " hasParam=" + [bool]($taskLog -match '--password='))
} catch { Report 'compression_password_unprotected_recorded_not_in_params' $false $_.Exception.Message }

try {
    $d = Join-Path $src 'cp2'
    New-Item -ItemType Directory -Path (Join-Path $d 'src') -Force | Out-Null
    Set-Content -LiteralPath (Join-Path $d 'src\a.txt') -Value 'hello' -Encoding ASCII
    Write-Ini ($vaultBlock + "`r`n")
    $resPath = Join-Path $d 'res.json'
    $r = Invoke-Sz ('a --format=zip --output="' + $d + '" --name=out2 --password=SynthProtected233 --result="' + $resPath + '" "' + (Join-Path $d 'src') + '"')
    $taskLog = Read-Text 'SmartZip.log'
    $logTxt = Read-Text 'log.txt'
    $cmdLog = Read-Text 'cmdLog.txt'
    $json = Read-Result $resPath
    $ok = $r.Exited -and ($r.Code -eq 0) -and $json -and ($json.status -eq 'ok') -and
        ($taskLog -match '密码使用: 1') -and
        ($taskLog -notmatch 'SynthProtected233') -and ($taskLog -notmatch '--password=') -and ($taskLog -notmatch '参数: --password') -and
        ($logTxt -notmatch 'SynthProtected233') -and ($logTxt -notmatch '--password=') -and
        ($cmdLog -notmatch 'SynthProtected233') -and ($cmdLog -notmatch '--password=')
    Report 'compression_password_protected_sealed_no_plaintext' $ok ("exit=" + $r.Code + " sealed=" + [bool]($taskLog -match '密码模式: ask') + " plain=" + [bool]($taskLog -match 'SynthProtected233'))
} catch { Report 'compression_password_protected_sealed_no_plaintext' $false $_.Exception.Message }

# ---------- 233-3: silent copy confirmation does not block ----------
try {
    $d = Join-Path $src 'cp3'
    New-Item -ItemType Directory -Path (Join-Path $d 'src') -Force | Out-Null
    Set-Content -LiteralPath (Join-Path $d 'src\inner.txt') -Value 'hello' -Encoding ASCII
    New-Zip (Join-Path $d 'src\inner.zip') (Join-Path $d 'src') @('inner.txt')
    New-Zip (Join-Path $d 'outer.zip') (Join-Path $d 'src') @('inner.zip')
    $copyDir = Join-Path $d 'copy'; New-Item -ItemType Directory -Path $copyDir -Force | Out-Null
    $out = Join-Path $d 'out'; New-Item -ItemType Directory -Path $out -Force | Out-Null
    [IO.File]::WriteAllText((Join-Path $ws 'SmartZip.ini'), @"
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
copyTo=1
copyToDir=$copyDir
delSource=0
addDir2Pass=0
dynamicPassSort=1
autoAddPass=0
logLevel=5
cmdLog=1
"@ + "`r`n", $enc)
    $resPath = Join-Path $d 'res.json'
    $r = Invoke-Sz ('x --notify=off --open-folder=off --result="' + $resPath + '" --output="' + $out + '" "' + (Join-Path $d 'outer.zip') + '"') 25
    $json = Read-Result $resPath
    $taskLog = Read-Text 'SmartZip.log'
    $copied = @(Get-ChildItem -LiteralPath $copyDir -Recurse -Force -ErrorAction SilentlyContinue | Where-Object { $_.Name -eq 'inner.zip' })
    $ok = $r.Exited -and ($r.Code -ne 'TIMEOUT') -and $json -and ($json.status -ne '') -and ($copied.Count -eq 0) -and ($taskLog -match '静默模式')
    Report 'silent_copy_archive_skip_no_modal' $ok ("exited=" + $r.Exited + " code=" + $r.Code + " status=" + $(if ($json) { $json.status } else { 'no-json' }) + " copied=" + $copied.Count + " step=" + [bool]($taskLog -match '静默模式'))
} catch { Report 'silent_copy_archive_skip_no_modal' $false $_.Exception.Message }

# ---------- 233-4: silent protected vault does not block / locked reason ----------
try {
    $d = Join-Path $src 'cp4'
    New-Item -ItemType Directory -Path (Join-Path $d 'src') -Force | Out-Null
    Set-Content -LiteralPath (Join-Path $d 'src\secret.txt') -Value 'secret' -Encoding ASCII
    New-EncryptedZip (Join-Path $d 'enc.zip') (Join-Path $d 'src') 'Right230' @('secret.txt')
    $out = Join-Path $d 'out'; New-Item -ItemType Directory -Path $out -Force | Out-Null
    $resPath = Join-Path $d 'res.json'
    # write protected vault ini (no unlock prompt should appear in silent mode)
    $iniText = @"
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
delSource=0
delWhenHasPass=0
copyTo=0
addDir2Pass=0
dynamicPassSort=1
autoAddPass=0
logLevel=5
cmdLog=1

$vaultBlock
"@
    [IO.File]::WriteAllText((Join-Path $ws 'SmartZip.ini'), $iniText.Replace("`r`n","`n").Replace("`n","`r`n"), $enc)
    $r = Invoke-Sz ('x --notify=off --open-folder=off --result="' + $resPath + '" --output="' + $out + '" "' + (Join-Path $d 'enc.zip') + '"') 20
    $json = Read-Result $resPath
    $errors = Result-Errors $json
    $leftover = @(Get-Process SmartZip.Settings -ErrorAction SilentlyContinue | Where-Object { $_.Path -like ($ws + '*') })
    $ok = $r.Exited -and ($r.Code -ne 'TIMEOUT') -and $json -and ($json.status -eq 'failed') -and ($errors -match '密码库已锁定，无可用密码') -and ($leftover.Count -eq 0)
    Report 'silent_locked_vault_no_modal' $ok ("exited=" + $r.Exited + " code=" + $r.Code + " status=" + $(if ($json) { $json.status } else { 'no-json' }) + " errors=" + $errors + " leftover=" + $leftover.Count)
} catch { Report 'silent_locked_vault_no_modal' $false $_.Exception.Message }

# ---------- 233-5: autoAddPass=0 never adds new dictionary passwords ----------
try {
    $d = Join-Path $src 'cp5'
    New-Item -ItemType Directory -Path (Join-Path $d 'src') -Force | Out-Null
    Set-Content -LiteralPath (Join-Path $d 'src\s.txt') -Value 'hello' -Encoding ASCII
    New-EncryptedZip (Join-Path $d 'enc.zip') (Join-Path $d 'src') 'DictPass233' @('s.txt')
    $dict = Join-Path $d 'dict.txt'
    $lines = @(); 1..20 | ForEach-Object { $lines += ('bad' + $_) }; $lines[5] = 'DictPass233'
    [IO.File]::WriteAllLines($dict, $lines, $enc)
    $out = Join-Path $d 'out'; New-Item -ItemType Directory -Path $out -Force | Out-Null
    $resPath = Join-Path $d 'res.json'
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
passDictFile=$dict
addDir2Pass=0
dynamicPassSort=1
autoAddPass=0
autoRemovePass=0
logLevel=5
cmdLog=1

[password]
1=WrongPassA
[passwordSort]
1=0
[temp]
lastPass=
"@
    [IO.File]::WriteAllText((Join-Path $ws 'SmartZip.ini'), $ini + "`r`n", $enc)
    $r = Invoke-Sz ('x --notify=off --open-folder=off --result="' + $resPath + '" --output="' + $out + '" "' + (Join-Path $d 'enc.zip') + '"')
    $json = Read-Result $resPath
    $iniAfter = [IO.File]::ReadAllText((Join-Path $ws 'SmartZip.ini'), [Text.Encoding]::UTF8)
    $vals = @(Get-IniPasswordValues $iniAfter)
    $ok = $r.Exited -and ($r.Code -eq 0) -and $json -and ($json.status -eq 'ok') -and (Test-Path -LiteralPath (Join-Path $out 's.txt')) -and
        ($vals.Count -eq 1) -and ($vals -contains 'WrongPassA') -and ($vals -notcontains 'DictPass233')
    Report 'autoadd_off_internal_library_unchanged' $ok ("exit=" + $r.Code + " passwords=" + ($vals -join ','))

    # control: autoAddPass=1 still adds
    $iniOn = $ini.Replace('autoAddPass=0','autoAddPass=1')
    [IO.File]::WriteAllText((Join-Path $ws 'SmartZip.ini'), $iniOn + "`r`n", $enc)
    $outOn = Join-Path $d 'outOn'; New-Item -ItemType Directory -Path $outOn -Force | Out-Null
    $resOn = Join-Path $d 'resOn.json'
    $rOn = Invoke-Sz ('x --notify=off --open-folder=off --result="' + $resOn + '" --output="' + $outOn + '" "' + (Join-Path $d 'enc.zip') + '"')
    $jsonOn = Read-Result $resOn
    $iniAfterOn = [IO.File]::ReadAllText((Join-Path $ws 'SmartZip.ini'), [Text.Encoding]::UTF8)
    $valsOn = @(Get-IniPasswordValues $iniAfterOn)
    $okOn = $rOn.Exited -and ($rOn.Code -eq 0) -and $jsonOn -and ($jsonOn.status -eq 'ok') -and ($valsOn -contains 'DictPass233')
    Report 'autoadd_on_internal_library_adds' $okOn ("exit=" + $rOn.Code + " passwords=" + ($valsOn -join ','))

    # external vault: autoAddPass=0 must not append the dictionary password to the external file
    $ext = Join-Path $d 'extvault.txt'
    [IO.File]::WriteAllText($ext, "WrongPassA`r`n", $enc)
    $iniExt = @"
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
passDictFile=$dict
vaultPath=$ext
addDir2Pass=0
dynamicPassSort=1
autoAddPass=0
autoRemovePass=0
logLevel=5
cmdLog=1
[temp]
lastPass=
"@
    [IO.File]::WriteAllText((Join-Path $ws 'SmartZip.ini'), $iniExt + "`r`n", $enc)
    $outExt = Join-Path $d 'outExt'; New-Item -ItemType Directory -Path $outExt -Force | Out-Null
    $resExt = Join-Path $d 'resExt.json'
    $rExt = Invoke-Sz ('x --notify=off --open-folder=off --result="' + $resExt + '" --output="' + $outExt + '" "' + (Join-Path $d 'enc.zip') + '"')
    $jsonExt = Read-Result $resExt
    $extLines = @([IO.File]::ReadAllLines($ext) | Where-Object { $_.Trim() -ne '' })
    $okExt = $rExt.Exited -and ($rExt.Code -eq 0) -and $jsonExt -and ($jsonExt.status -eq 'ok') -and
        ($extLines.Count -eq 1) -and ($extLines[0] -eq 'WrongPassA')
    Report 'autoadd_off_external_vault_unchanged' $okExt ("exit=" + $rExt.Code + " lines=" + ($extLines -join ','))
} catch { Report 'autoadd_suite' $false $_.Exception.Message }

if ($failed) { exit 1 }
