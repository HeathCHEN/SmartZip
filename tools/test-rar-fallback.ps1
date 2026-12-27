# 定向验证：原生 .rar 头加密 RAR5 回退（Reviewer 反馈的挂起问题）
# 用真实 WinRAR 创建正常加密 / 头加密 RAR5，再用“受控失败的 7z.exe”让首选后端失败，
# 验证回退时 UnRAR/WinRAR 不会停在交互式询问密码，并核对解出文件哈希。
# 用法：
#   powershell -File tools\test-rar-fallback.ps1 -SmartZipExe build\SmartZip.exe
# 可选 -Rar（WinRAR 的 Rar.exe）、-Ahk2Exe、-AutoHotkey、-Keep。
param(
    [Parameter(Mandatory)][string]$SmartZipExe,
    [string]$Rar = 'C:\Program Files\WinRAR\Rar.exe',
    [string]$SevenZip = 'C:\Program Files\7-Zip\7z.exe',
    [string]$Ahk2Exe = (Join-Path $PSScriptRoot 'Ahk2Exe.exe'),
    [string]$AutoHotkey = (Join-Path $PSScriptRoot 'AutoHotkey64.exe'),
    [switch]$Keep
)

$ErrorActionPreference = 'Stop'
# 统一隔离 LOCALAPPDATA/TEMP，测试不得写入真实用户预览缓存目录。
. (Join-Path $PSScriptRoot 'isolate-test-env.ps1')
$null = Initialize-TestIsolation -Name 'test-rar-fallback'
# 测试夹具删除走永久删除，避免污染真实回收站（产品正常运行时无此变量）。
$env:SMARTZIP_TEST_PERMANENT_DELETE = '1'
if (!(Test-Path $SmartZipExe)) { throw "找不到 SmartZip.exe: $SmartZipExe" }
if (!(Test-Path $Rar)) { throw "找不到 Rar.exe（真实加密 RAR5 样例需要 WinRAR）: $Rar" }
if (!(Test-Path $Ahk2Exe) -or !(Test-Path $AutoHotkey)) { throw '缺少 Ahk2Exe.exe / AutoHotkey64.exe，无法编译受控失败的 7z.exe' }

$root = Join-Path ([IO.Path]::GetTempPath()) ('szrarfb_' + (Get-Date -Format 'yyyyMMdd_HHmmss'))
# 隔离 LOCALAPPDATA/TEMP，避免测试里的 SmartZip.exe 把结果缓存写入真实用户目录。
$isoLocal = Join-Path $root 'localappdata'
$isoTemp = Join-Path $root 'temp'
New-Item -ItemType Directory -Path $isoLocal, $isoTemp -Force | Out-Null
$env:LOCALAPPDATA = $isoLocal
$env:TEMP = $isoTemp
$env:TMP = $isoTemp
$fix = Join-Path $root 'fixtures'
$src = Join-Path $root '_src'
New-Item -ItemType Directory -Path $fix, $src -Force | Out-Null
$pass = 'FallbackPass1'
$payloadText = 'fallback-payload-ok'
$secretText = 'fallback-secret-ok'
Set-Content -LiteralPath (Join-Path $src 'payload.txt') -Value $payloadText -NoNewline -Encoding Ascii
Set-Content -LiteralPath (Join-Path $src 'secret.txt') -Value $secretText -NoNewline -Encoding Ascii
$payloadHash = (Get-FileHash -LiteralPath (Join-Path $src 'payload.txt') -Algorithm SHA256).Hash
$secretHash = (Get-FileHash -LiteralPath (Join-Path $src 'secret.txt') -Algorithm SHA256).Hash
$total = 0
$failed = 0
# 剪贴板也是 SmartZip 的候选密码来源；测试前清空，避免无关文本影响候选数量与提示断言。
Set-Clipboard -Value ''

function Add-Line([string]$file, [string]$line) { Add-Content -LiteralPath $file -Value $line -Encoding Ascii }
function Get-Sha256([string]$path) { if (!(Test-Path -LiteralPath $path)) { return '' }; (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash }
function Quote-Arg([string]$value) { if ($value -match '[\s"]') { return '"' + ($value -replace '"', '\"') + '"' }; $value }
function Add-Result([string]$name, [bool]$ok, [string]$detail) {
    $script:total++
    if ($ok) { Write-Host ('CASE|' + $name + '|PASS|' + $detail) }
    else { Write-Host ('CASE|' + $name + '|FAIL|' + $detail); $script:failed++ }
}

# ---------- 真实 RAR5 样例（WinRAR 创建） ----------
Push-Location $src
try {
    & $Rar a -idq -ma5 "-p$pass" -ep1 -r- (Join-Path $fix 'data_encrypted.rar') 'payload.txt'
    if ($LASTEXITCODE -ne 0) { throw '创建正常加密 RAR5 失败' }
    & $Rar a -idq -ma5 "-hp$pass" -ep1 -r- (Join-Path $fix 'header_encrypted.rar') 'secret.txt'
    if ($LASTEXITCODE -ne 0) { throw '创建头加密 RAR5 失败' }
}
finally { Pop-Location }
$normalZip = Join-Path $fix 'smoke.zip'
& $SevenZip a -tzip $normalZip (Join-Path $src 'payload.txt') | Out-Null
if ($LASTEXITCODE -ne 0) { throw '创建冒烟 ZIP 失败' }

# 确认样例确实是头加密：UnRAR 带 -p- 列目录应失败并提示密码，而不是等待输入
$unrar = 'C:\Program Files\WinRAR\UnRAR.exe'
$hasUnrar = Test-Path $unrar
$hasWinRar = Test-Path 'C:\Program Files\WinRAR\WinRAR.exe'
if (!$hasUnrar -and !$hasWinRar) { throw '本机没有 WinRAR/UnRAR，无法验证回退' }
if ($hasUnrar) {
    $o = Join-Path $root 'hp-list.txt'
    $sw0 = [Diagnostics.Stopwatch]::StartNew()
    $p0 = Start-Process -FilePath $unrar -ArgumentList @('lb', '-p-', ('"' + (Join-Path $fix 'header_encrypted.rar') + '"')) -RedirectStandardOutput $o -RedirectStandardError ($o + '.err') -PassThru -WindowStyle Hidden
    $exited = $p0.WaitForExit(15000)
    $code0 = -1
    if ($exited) { $code0 = $p0.ExitCode } else { try { $p0.Kill() } catch {} }
    $sw0.Stop()
    $errText = (Get-Content ($o + '.err') -Raw -ErrorAction SilentlyContinue)
    Add-Result 'fixture_header_encrypted_noninteractive' ($exited -and $code0 -ne 0 -and $errText -match '(?i)password') ('exit=' + $code0 + ' elapsed=' + [int]$sw0.Elapsed.TotalMilliseconds + 'ms')
}

# ---------- 受控失败的首选 7-Zip ----------
$stubDir = Join-Path $root 'fake7z'
New-Item -ItemType Directory -Path $stubDir -Force | Out-Null
$stubSrc = Join-Path $root 'fake7z.ahk'
[IO.File]::WriteAllText($stubSrc, "#Requires AutoHotkey v2.0`r`nFileAppend(`"Cannot open the file as archive``n`", `"*`")`r`nExitApp(2)`r`n", [Text.Encoding]::UTF8)
$stub = Join-Path $stubDir '7z.exe'
$stubArgs = @('/in', ('"' + $stubSrc + '"'), '/out', ('"' + $stub + '"'), '/base', ('"' + $AutoHotkey + '"'))
$p = Start-Process -FilePath $Ahk2Exe -ArgumentList $stubArgs -Wait -PassThru -NoNewWindow
if ($p.ExitCode -ne 0 -or !(Test-Path $stub)) { throw '无法编译受控失败的 7z.exe' }
Copy-Item $stub (Join-Path $stubDir '7zG.exe') -Force
Copy-Item $stub (Join-Path $stubDir '7zFM.exe') -Force

$stubApp = Join-Path $root 'app_stub'
$stubNoPwApp = Join-Path $root 'app_stub_nopw'
$stubWrongPwApp = Join-Path $root 'app_stub_wrongpw'
$realApp = Join-Path $root 'app_real'
function New-App([string]$dir, [string[]]$setLines, [string[]]$passwordLines) {
    New-Item -ItemType Directory -Path $dir -Force | Out-Null
    Copy-Item $SmartZipExe (Join-Path $dir 'SmartZip.exe') -Force
    $lines = @('[set]') + $setLines + @('[password]') + $passwordLines
    [IO.File]::WriteAllLines((Join-Path $dir 'SmartZip.ini'), $lines, [Text.Encoding]::GetEncoding(936))
}
$common = @('winrarFallback=1', 'winrarDir=', 'bsdtarFallback=0', 'resultNotify=0', 'extractPrecheck=0',
    'nesting=0', 'nestingMuilt=0', 'partSkip=1', 'autoUpdate=0', 'mojibakeFix=0', 'hideRunSize=999999')
New-App $stubApp (@(('zipDir=' + $stubDir)) + $common) @('1=' + $pass)
New-App $stubNoPwApp (@(('zipDir=' + $stubDir)) + $common) @()
New-App $stubWrongPwApp (@(('zipDir=' + $stubDir)) + $common) @('1=WrongFallbackPass')
New-App $realApp (@(('zipDir=' + (Split-Path $SevenZip -Parent))) + $common) @('1=' + $pass)

function Get-ArchiveProcesses { @(Get-Process 7z, 7zG, UnRAR, WinRAR -ErrorAction SilentlyContinue) }
function Invoke-App($appDir, $caseDir, [string[]]$paths) {
    New-Item -ItemType Directory -Path $caseDir -Force | Out-Null
    $report = Join-Path $caseDir 'result.json'
    if (Test-Path $report) { Remove-Item $report -Force }
    $argList = @('x', '--notify=off', ('--result=' + $report)) + $paths | ForEach-Object { Quote-Arg $_ }
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $p = Start-Process -FilePath (Join-Path $appDir 'SmartZip.exe') -ArgumentList ($argList -join ' ') -WorkingDirectory $caseDir -PassThru
    $exited = $p.WaitForExit(90000)
    if (!$exited) { try { $p.Kill() } catch {} }
    $sw.Stop()
    $json = ''
    if (Test-Path $report) { $json = [IO.File]::ReadAllText($report) }
    return @{ code = ($exited ? $p.ExitCode : -1); json = $json; elapsed = [int]$sw.Elapsed.TotalMilliseconds; app = $appDir }
}

$before = @(Get-ArchiveProcesses | Select-Object -ExpandProperty Id)

# 1) 原生 .rar 头加密 RAR5 + 受控首选失败 + 有正确密码：应解出并核对哈希
$case = Join-Path $root 'case_native_hp_pw'
New-Item -ItemType Directory -Path $case -Force | Out-Null
Copy-Item (Join-Path $fix 'header_encrypted.rar') (Join-Path $case 'archive.rar') -Force
$r = Invoke-App $stubApp $case @((Join-Path $case 'archive.rar'))
$out = Join-Path $case 'secret.txt'
$log = (Test-Path (Join-Path $stubApp 'SmartZip.log')) ? [IO.File]::ReadAllText((Join-Path $stubApp 'SmartZip.log')) : ''
$usedFallback = [bool]($log -match '已识别为 RAR[45]，切换到 WinRAR/UnRAR') -and [bool]($log -match '（UnRAR）|（WinRAR）')
$logged = [bool]($log -match 'UnRAR: 加密头无法列目录')
Add-Result 'native_hp_with_password' ($r.code -eq 0 -and (Get-Sha256 $out) -eq $secretHash -and $usedFallback -and $logged) ('exit=' + $r.code + ' elapsed=' + $r.elapsed + 'ms fallback=' + $usedFallback + ' directModeLog=' + $logged + ' sha=' + (Get-Sha256 $out))

# 2) 原生 .rar 头加密 RAR5 + 受控首选失败 + 没有密码：必须及时返回并明确提示密码
Set-Clipboard -Value ''
$case = Join-Path $root 'case_native_hp_nopw'
New-Item -ItemType Directory -Path $case -Force | Out-Null
Copy-Item (Join-Path $fix 'header_encrypted.rar') (Join-Path $case 'archive.rar') -Force
$r = Invoke-App $stubNoPwApp $case @((Join-Path $case 'archive.rar'))
$prompt = $r.elapsed -le 15000
$needPw = [bool]($r.json -match '密码')
$noOut = -not (Test-Path (Join-Path $case 'secret.txt'))
Add-Result 'native_hp_no_password' ($r.code -ne 0 -and $prompt -and $needPw -and $noOut) ('exit=' + $r.code + ' elapsed=' + $r.elapsed + 'ms needPasswordMessage=' + $needPw + ' noOutput=' + $noOut)

# 3) 原生 .rar 头加密 RAR5 + 受控首选失败 + 只有错误密码：同样及时返回、提示密码错误/没有可用密码
Set-Clipboard -Value ''
$case = Join-Path $root 'case_native_hp_wrongpw'
New-Item -ItemType Directory -Path $case -Force | Out-Null
Copy-Item (Join-Path $fix 'header_encrypted.rar') (Join-Path $case 'archive.rar') -Force
$r = Invoke-App $stubWrongPwApp $case @((Join-Path $case 'archive.rar'))
Add-Result 'native_hp_wrong_password' ($r.code -ne 0 -and $r.elapsed -le 20000 -and $r.json -match '密码' -and -not (Test-Path (Join-Path $case 'secret.txt'))) ('exit=' + $r.code + ' elapsed=' + $r.elapsed + 'ms sha=' + (Get-Sha256 (Join-Path $case 'secret.txt')))

# 4) 正常加密 RAR5（头未加密，数据加密）+ 受控首选失败：目录列表非交互，密码流程照常
$case = Join-Path $root 'case_data_encrypted'
New-Item -ItemType Directory -Path $case -Force | Out-Null
Copy-Item (Join-Path $fix 'data_encrypted.rar') (Join-Path $case 'archive.rar') -Force
$r = Invoke-App $stubApp $case @((Join-Path $case 'archive.rar'))
$out = Join-Path $case 'payload.txt'
$log = (Test-Path (Join-Path $stubApp 'SmartZip.log')) ? [IO.File]::ReadAllText((Join-Path $stubApp 'SmartZip.log')) : ''
Add-Result 'data_encrypted_with_password' ($r.code -eq 0 -and (Get-Sha256 $out) -eq $payloadHash -and $log -match '（UnRAR）|（WinRAR）') ('exit=' + $r.code + ' elapsed=' + $r.elapsed + 'ms sha=' + (Get-Sha256 $out))

# 5) 构建冒烟：真实 7-Zip 解普通 ZIP
$case = Join-Path $root 'case_smoke_zip'
New-Item -ItemType Directory -Path $case -Force | Out-Null
Copy-Item $normalZip (Join-Path $case 'smoke.zip') -Force
$r = Invoke-App $realApp $case @((Join-Path $case 'smoke.zip'))
$out = Join-Path $case 'payload.txt'
Add-Result 'smoke_normal_zip' ($r.code -eq 0 -and (Get-Sha256 $out) -eq $payloadHash) ('exit=' + $r.code + ' sha=' + (Get-Sha256 $out))

# 6) 整个定向用例结束后不能留下本次启动的 7z/UnRAR/WinRAR
Start-Sleep -Milliseconds 800
$leftover = @(Get-ArchiveProcesses | Where-Object { $_.Id -notin $before })
Add-Result 'process_cleanup' ($leftover.Count -eq 0) ('leftover=' + (($leftover | ForEach-Object { "$($_.Id):$($_.ProcessName)" }) -join ','))

Write-Host ('SUMMARY|total=' + $total + ' fail=' + $failed)
if (-not $Keep) { try { Remove-Item -LiteralPath $root -Recurse -Force } catch { Write-Host ('KEEP=' + $root) } }
else { Write-Host ('KEEP=' + $root) }
if ($failed -ne 0) { exit 1 }
exit 0
