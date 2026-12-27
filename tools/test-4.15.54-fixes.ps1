# 4.15.54（build 169）第二轮真实素材测试产品问题回归（宿主，隔离 LOCALAPPDATA/TEMP，合成夹具）：
#   P1 仅主卷缺 .z01 时 detect/plan/list/x 报缺卷/阻塞/立即停止（含 EOCD 磁盘号=0 的跨卷结构）；
#   P2 完整单包 name(01).zip + 无关 name.z01（文本/另一单包）不得误归组；
#   P3 中断遗留的 SmartZip-<pid>-... 临时目录按死 PID/超时安全回收，不删活动任务或无关 Temp；
#   P6 无输入参数 detect/plan/list/x 输出清晰错误（exit 2）；
#   P7 锁定源文件 / 目录入参 / 输出目录不可写给出真实原因；
#   P8 预览缓存 preview_*.cache.tmp.<pid> 在失败命令启动时清理（存活其它进程的临时文件保留）。
param(
    [Parameter(Mandatory)][string]$Package,
    [string]$OutDir = ''
)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'isolate-test-env.ps1')
$null = Initialize-TestIsolation -Name 'test-41554-fixes'
$env:SMARTZIP_TEST_PERMANENT_DELETE = '1'
$packagePath = (Resolve-Path -LiteralPath $Package).Path
if (!$OutDir) { $OutDir = Join-Path ([IO.Path]::GetTempPath()) ('sz-41554-' + [guid]::NewGuid().ToString('N')) }
$OutDir = [IO.Path]::GetFullPath($OutDir)
if (Test-Path -LiteralPath $OutDir) { Remove-Item -LiteralPath $OutDir -Recurse -Force }
New-Item -ItemType Directory -Path $OutDir -Force | Out-Null
$script:failed = 0
function Log([string]$m) { Write-Output $m }
function Report([string]$name, [bool]$ok, [string]$detail = '') {
    $tag = if ($ok) { 'PASS' } else { 'FAIL' }
    if (!$ok) { $script:failed++ }
    Log ("CASE|$name|$tag|$detail")
}
$env:LOCALAPPDATA = Join-Path $OutDir 'localappdata'
New-Item -ItemType Directory -Path $env:LOCALAPPDATA -Force | Out-Null
$enc = New-Object System.Text.UTF8Encoding($false)

function New-Workspace([string]$name) {
    $ws = Join-Path $OutDir $name
    New-Item -ItemType Directory -Path $ws -Force | Out-Null
    Copy-Item -LiteralPath (Join-Path $packagePath 'SmartZip.exe') (Join-Path $ws 'SmartZip.exe') -Force
    Copy-Item -LiteralPath (Join-Path $packagePath '7-zip') (Join-Path $ws '7-zip') -Recurse -Force
    $ini = @(
        '[set]', ('zipDir=' + (Join-Path $ws '7-zip')), 'appearance=light', 'language=zh-CN',
        'autoUpdate=0', 'resultNotify=0', 'openFolderAfter=0', 'mojibakeFix=0',
        'winrarFallback=0', 'bsdtarFallback=0', 'extractPrecheck=0', 'extractToSameNameFolder=0',
        'delSource=0', 'delWhenHasPass=0', 'autoAddPass=0', 'passDictFile=', 'vaultPath=',
        'copyTo=0', 'copyToDir=', 'targetDir=', 'watchEnabled=0', 'logLevel=0', 'cmdLog=0',
        'embeddedAuto=1', 'partSkip=1', 'previewCache=1', 'nesting=0', 'delIntermediate=1'
    ) -join "`r`n"
    [IO.File]::WriteAllText((Join-Path $ws 'SmartZip.ini'), $ini + "`r`n", $enc)
    return [pscustomobject]@{ Dir = $ws; Exe = (Join-Path $ws 'SmartZip.exe'); Sz7 = (Join-Path $ws '7-zip\7z.exe') }
}
function Quote-Arg([string]$v) {
    if ($v -match '[\s"]' -or $v -eq '') { return '"' + ($v -replace '"', '\"') + '"' }
    return $v
}
function Invoke-Cli($ws, [string[]]$arguments, [int]$timeoutMs = 30000) {
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $ws.Exe
    $psi.WorkingDirectory = $ws.Dir
    $psi.Arguments = (@($arguments | ForEach-Object { Quote-Arg $_ }) -join ' ')
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.StandardOutputEncoding = [Text.Encoding]::UTF8
    $psi.StandardErrorEncoding = [Text.Encoding]::UTF8
    $p = [Diagnostics.Process]::Start($psi)
    $outTask = $p.StandardOutput.ReadToEndAsync()
    $errTask = $p.StandardError.ReadToEndAsync()
    if (!$p.WaitForExit($timeoutMs)) {
        try { $p.Kill() } catch { }
        return [pscustomobject]@{ Code = -1; Out = ''; Err = 'TIMEOUT' }
    }
    return [pscustomobject]@{ Code = $p.ExitCode; Out = $outTask.GetAwaiter().GetResult(); Err = $errTask.GetAwaiter().GetResult() }
}
function Parse-Json([string]$text) { try { return ($text | ConvertFrom-Json) } catch { return $null } }
function Read-ResultJson([string]$path) {
    if (!(Test-Path -LiteralPath $path)) { return $null }
    return Parse-Json ([IO.File]::ReadAllText($path, [Text.Encoding]::UTF8))
}
function Get-RandomBytes([int]$count, [int]$seed) {
    $b = New-Object byte[] $count
    [Random]::new($seed).NextBytes($b)
    return ,$b
}
function Set-U16([byte[]]$b, [int]$o, [int]$v) { [Array]::Copy([BitConverter]::GetBytes([uint16]$v), 0, $b, $o, 2) }
function Set-U32([byte[]]$b, [int]$o, [long]$v) { [Array]::Copy([BitConverter]::GetBytes([uint32]$v), 0, $b, $o, 4) }
function Get-U16([byte[]]$b, [int]$o) { return [int][BitConverter]::ToUInt16($b, $o) }
function Get-U32([byte[]]$b, [int]$o) { return [long][BitConverter]::ToUInt32($b, $o) }
function Get-Sha([string]$path) {
    $sha = [Security.Cryptography.SHA256]::Create()
    $fs = [IO.File]::OpenRead($path)
    try {
        return (($sha.ComputeHash($fs) | ForEach-Object { $_.ToString('X2') }) -join '')
    } finally {
        $fs.Dispose(); $sha.Dispose()
    }
}
function New-SplitZipFixture([string]$dir, [string]$baseName, [byte[]]$big1, [byte[]]$big2, [string]$seven) {
    New-Item -ItemType Directory -Path $dir -Force | Out-Null
    $src = Join-Path $dir 'src'; New-Item -ItemType Directory -Path $src -Force | Out-Null
    [IO.File]::WriteAllBytes((Join-Path $src 'big1.bin'), $big1)
    [IO.File]::WriteAllBytes((Join-Path $src 'big2.bin'), $big2)
    $normal = Join-Path $dir ($baseName + '-normal.zip')
    & $seven a -tzip -mx=0 $normal (Join-Path $src 'big1.bin') (Join-Path $src 'big2.bin') | Out-Null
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
    return [pscustomobject]@{ Dir = $dir; Zip = $zip; Z01 = $z01; Big1 = (Join-Path $src 'big1.bin'); Big2 = (Join-Path $src 'big2.bin'); Eocd = $eocd; CdOff = $cdOff }
}
function Patch-NonstandardSplitMain([string]$srcZip, [string]$destZip) {
    # 模拟真实写入器把 EOCD 磁盘号与中央目录条目磁盘号都写 0 的分卷末卷：
    # 只剩“条目跨卷/压缩数据超出单卷大小”的结构线索。
    $b = [IO.File]::ReadAllBytes($srcZip)
    $eocd = -1
    for ($i = $b.Length - 22; $i -ge 0; $i--) {
        if ($b[$i] -eq 0x50 -and $b[$i + 1] -eq 0x4B -and $b[$i + 2] -eq 0x05 -and $b[$i + 3] -eq 0x06) { $eocd = $i; break }
    }
    if ($eocd -lt 0) { throw '分卷末卷无 EOCD' }
    $total = Get-U16 $b ($eocd + 10); $cdSize = Get-U32 $b ($eocd + 12)
    Set-U16 $b ($eocd + 4) 0; Set-U16 $b ($eocd + 6) 0
    $cd = $eocd - [int]$cdSize
    $p = $cd
    for ($n = 0; $n -lt $total; $n++) {
        Set-U16 $b ($p + 34) 0
        $nlen = Get-U16 $b ($p + 28); $elen = Get-U16 $b ($p + 30); $clen = Get-U16 $b ($p + 32)
        $p += 46 + $nlen + $elen + $clen
    }
    [IO.File]::WriteAllBytes($destZip, $b)
}

$userName = [Security.Principal.WindowsIdentity]::GetCurrent().Name
$oldLocal = $env:LOCALAPPDATA; $oldTemp = $env:TEMP; $oldTmp = $env:TMP
try {
    $ws = New-Workspace 'ws-main'
    $fx = Join-Path $OutDir 'fixtures'; New-Item -ItemType Directory -Path $fx -Force | Out-Null
    $srcDir = Join-Path $fx 'src'; New-Item -ItemType Directory -Path $srcDir -Force | Out-Null
    [IO.File]::WriteAllText((Join-Path $srcDir 'a.txt'), 'alpha-41554', $enc)
    [IO.File]::WriteAllText((Join-Path $srcDir 'b.txt'), 'beta-41554', $enc)
    $plainZip = Join-Path $fx 'plain.zip'
    Push-Location $srcDir; & $ws.Sz7 a -tzip $plainZip 'a.txt' 'b.txt' | Out-Null; Pop-Location

    # ---------- P1：仅主卷缺 .z01 ----------
    $big1 = Get-RandomBytes 300000 54
    $big2 = Get-RandomBytes 20000 55
    $split = New-SplitZipFixture (Join-Path $fx 'split-base') 'aligned' $big1 $big2 $ws.Sz7

    $mainOnly = Join-Path $fx 'aligned-main-only'; New-Item -ItemType Directory -Path $mainOnly -Force | Out-Null
    Copy-Item -LiteralPath $split.Zip -Destination (Join-Path $mainOnly 'aligned.zip') -Force
    $alignedOnly = Join-Path $mainOnly 'aligned.zip'
    $rDet = Invoke-Cli $ws @('detect', '--verify=off', $alignedOnly)
    $jDet = Parse-Json $rDet.Out
    $rPlan = Invoke-Cli $ws @('plan', $alignedOnly)
    $jPlan = Parse-Json $rPlan.Out
    $rList = Invoke-Cli $ws @('list', '--limit=1', $alignedOnly)
    $jList = Parse-Json $rList.Out
    $xOut1 = Join-Path $OutDir 'x-main-only'; New-Item -ItemType Directory -Path $xOut1 -Force | Out-Null
    $xRes1 = Join-Path $OutDir 'x-main-only.json'
    $rX = Invoke-Cli $ws @('x', ('--output=' + $xOut1), '--notify=off', '--open-folder=off', '--mojibake=off', ('--result=' + $xRes1), $alignedOnly)
    $jX = Read-ResultJson $xRes1
    $mainOnlyOk = $rDet.Code -eq 1 -and $jDet.status -eq 'partial' -and
        $jDet.items[0].split.isVolume -eq $true -and $jDet.items[0].split.kind -eq 'zip-split' -and
        $jDet.items[0].split.complete -eq $false -and $jDet.items[0].split.expectedVolumes -eq 2 -and
        ($jDet.items[0].split.missing -contains 'aligned.z01') -and $jDet.items[0].reason -match '缺少.*z01' -and
        $rPlan.Code -eq 0 -and $jPlan.groups -eq 1 -and $jPlan.expectedTasks -eq 0 -and $jPlan.blockedGroups -eq 1 -and
        $jPlan.items[0].kind -eq 'zip-split' -and ($jPlan.items[0].missing -contains 'aligned.z01') -and
        $rList.Code -eq 1 -and $jList.status -eq 'failed' -and
        ($jList.tasks[0].errors[0].message -match '缺少分卷.*aligned\.z01') -and
        $rX.Code -eq 1 -and $jX.status -eq 'failed' -and
        ($jX.tasks[0].errors[0].message -match '分卷不齐全') -and
        (@(Get-ChildItem -LiteralPath $xOut1 -Recurse -File -Force -ErrorAction SilentlyContinue).Count -eq 0)
    Report 'p1_main_only_missing_z01_detect_plan_list_x' ([bool]$mainOnlyOk) (
        "detect=$($rDet.Code)/$($jDet.items[0].split.kind)/$($jDet.items[0].split.missing -join ',') plan=$($jPlan.blockedGroups)/$($jPlan.expectedTasks) list=$($rList.Code)/$($jList.status) x=$($rX.Code)/$($jX.tasks[0].errors[0].message)")

    # 浏览器重命名主卷 name(01).zip 单独传入
    $browserOnly = Join-Path $fx 'name(01).zip'; Copy-Item -LiteralPath $split.Zip -Destination $browserOnly -Force
    $rBDet = Invoke-Cli $ws @('detect', '--verify=off', $browserOnly)
    $jBDet = Parse-Json $rBDet.Out
    $rBPlan = Invoke-Cli $ws @('plan', $browserOnly)
    $jBPlan = Parse-Json $rBPlan.Out
    $browserOnlyOk = $rBDet.Code -eq 1 -and $jBDet.items[0].split.kind -eq 'zip-split' -and
        $jBDet.items[0].split.complete -eq $false -and ($jBDet.items[0].split.missing -contains 'name.z01') -and
        $rBPlan.Code -eq 0 -and $jBPlan.blockedGroups -eq 1 -and $jBPlan.expectedTasks -eq 0
    Report 'p1_browser_renamed_main_only_missing_z01' ([bool]$browserOnlyOk) (
        "detect=$($rBDet.Code)/$($jBDet.items[0].split.kind)/$($jBDet.items[0].split.missing -join ',') plan=$($jBPlan.blockedGroups)/$($jBPlan.expectedTasks)")

    # 非标准 EOCD 磁盘号=0：仅靠中央目录跨卷结构也必须识别缺 .z01
    $nonstdDir = Join-Path $fx 'nonstd-main'; New-Item -ItemType Directory -Path $nonstdDir -Force | Out-Null
    $nonstdMain = Join-Path $nonstdDir 'aligned.zip'
    Patch-NonstandardSplitMain $split.Zip $nonstdMain
    $rNDet = Invoke-Cli $ws @('detect', '--verify=off', $nonstdMain)
    $jNDet = Parse-Json $rNDet.Out
    $rNPlan = Invoke-Cli $ws @('plan', $nonstdMain)
    $jNPlan = Parse-Json $rNPlan.Out
    $nonstdOk = $rNDet.Code -eq 1 -and $jNDet.items[0].split.isVolume -eq $true -and
        $jNDet.items[0].split.kind -eq 'zip-split' -and ($jNDet.items[0].split.missing -contains 'aligned.z01') -and
        $rNPlan.Code -eq 0 -and $jNPlan.blockedGroups -eq 1 -and $jNPlan.expectedTasks -eq 0
    Report 'p1_nonstandard_zero_eocd_disk_still_reports_missing_z01' ([bool]$nonstdOk) (
        "detect=$($rNDet.Code)/$($jNDet.items[0].split.kind)/$($jNDet.items[0].split.missing -join ',') plan=$($jNPlan.blockedGroups)")

    # 真实浏览器重命名分卷（主卷 name(01).zip + 分卷 name.z01）仍能归组并解压
    $pairDir = Join-Path $fx 'split-browser-pair'; New-Item -ItemType Directory -Path $pairDir -Force | Out-Null
    $pairMain = Join-Path $pairDir 'name(01).zip'; $pairZ01 = Join-Path $pairDir 'name.z01'
    Copy-Item -LiteralPath $split.Zip -Destination $pairMain -Force
    Copy-Item -LiteralPath $split.Z01 -Destination $pairZ01 -Force
    $rPair = Invoke-Cli $ws @('detect', '--verify=off', $pairMain, $pairZ01)
    $jPair = Parse-Json $rPair.Out
    $rPairPlan = Invoke-Cli $ws @('plan', $pairMain, $pairZ01)
    $jPairPlan = Parse-Json $rPairPlan.Out
    $pairOut = Join-Path $OutDir 'x-split-pair'; New-Item -ItemType Directory -Path $pairOut -Force | Out-Null
    $pairRes = Join-Path $OutDir 'x-split-pair.json'
    $rPairX = Invoke-Cli $ws @('x', '--layout=direct', '--notify=off', '--open-folder=off', '--mojibake=off', ('--output=' + $pairOut), ('--result=' + $pairRes), $pairMain, $pairZ01)
    $jPairX = Read-ResultJson $pairRes
    $pairOk = $rPair.Code -eq 0 -and $jPair.status -eq 'ok' -and
        $jPair.items[0].split.isVolume -eq $true -and $jPair.items[0].split.complete -eq $true -and $jPair.items[0].split.expectedVolumes -eq 2 -and
        $jPair.items[1].split.isVolume -eq $true -and $jPair.items[1].split.complete -eq $true -and
        $rPairPlan.Code -eq 0 -and $jPairPlan.groups -eq 1 -and $jPairPlan.expectedTasks -eq 1 -and $jPairPlan.blockedGroups -eq 0 -and
        $rPairX.Code -eq 0 -and $jPairX.status -eq 'ok' -and
        ((Get-Sha (Join-Path $pairOut 'big1.bin')) -eq (Get-Sha $split.Big1)) -and
        ((Get-Sha (Join-Path $pairOut 'big2.bin')) -eq (Get-Sha $split.Big2))
    Report 'p1_browser_renamed_real_split_still_grouped_and_extracted' ([bool]$pairOk) (
        "detect=$($rPair.Code)/$($jPair.items[0].split.complete) plan=$($jPairPlan.groups)/$($jPairPlan.expectedTasks) x=$($rPairX.Code)/$($jPairX.status)")

    # 非标准 EOCD 分卷 + .z01 同目录也应能归组
    Copy-Item -LiteralPath $split.Z01 -Destination (Join-Path $nonstdDir 'aligned.z01') -Force
    $rNPair = Invoke-Cli $ws @('detect', '--verify=off', $nonstdMain)
    $jNPair = Parse-Json $rNPair.Out
    $nPairOk = $rNPair.Code -eq 0 -and $jNPair.items[0].split.isVolume -eq $true -and
        $jNPair.items[0].split.complete -eq $true -and $jNPair.items[0].split.expectedVolumes -eq 2
    Report 'p1_nonstandard_split_groups_with_real_z01' ([bool]$nPairOk) (
        "detect=$($rNPair.Code)/complete=$($jNPair.items[0].split.complete)/exp$($jNPair.items[0].split.expectedVolumes)")

    # ---------- P2：完整单包 + 无关 .z01 不误归组 ----------
    $overText = Join-Path $fx 'over-text'; New-Item -ItemType Directory -Path $overText -Force | Out-Null
    $hMain = Join-Path $overText 'h(01).zip'; $hZ01 = Join-Path $overText 'h.z01'
    Copy-Item -LiteralPath $plainZip -Destination $hMain -Force
    [IO.File]::WriteAllText($hZ01, 'not a volume', $enc)
    $rOT = Invoke-Cli $ws @('detect', '--verify=off', $hMain, $hZ01)
    $jOT = Parse-Json $rOT.Out
    $rOTPlan = Invoke-Cli $ws @('plan', $hMain, $hZ01)
    $jOTPlan = Parse-Json $rOTPlan.Out
    $otOut = Join-Path $OutDir 'x-over-text'; New-Item -ItemType Directory -Path $otOut -Force | Out-Null
    $otRes = Join-Path $OutDir 'x-over-text.json'
    $rOTX = Invoke-Cli $ws @('x', '--layout=direct', '--notify=off', '--open-folder=off', '--mojibake=off', ('--output=' + $otOut), ('--result=' + $otRes), $hMain)
    $jOTX = Read-ResultJson $otRes
    $overTextOk = $rOT.Code -eq 0 -and $jOT.items[0].split.isVolume -eq $false -and
        $jOT.items[0].split.kind -eq 'single' -and $null -eq $jOT.items[0].split.complete -and
        @($jOT.items[0].split.missing).Count -eq 0 -and $jOT.items[1].split.isVolume -eq $false -and
        $rOTPlan.Code -eq 0 -and $jOTPlan.blockedGroups -eq 0 -and $jOTPlan.items[0].kind -eq 'single' -and
        $rOTX.Code -eq 0 -and $jOTX.status -eq 'ok' -and (Test-Path -LiteralPath (Join-Path $otOut 'a.txt'))
    Report 'p2_complete_single_plus_text_z01_not_overgrouped' ([bool]$overTextOk) (
        "detect=$($rOT.Code)/$($jOT.items[0].split.kind)/$($jOT.items[0].split.isVolume) plan=blocked$($jOTPlan.blockedGroups) x=$($rOTX.Code)/$($jOTX.status)")

    $overZip = Join-Path $fx 'over-zip'; New-Item -ItemType Directory -Path $overZip -Force | Out-Null
    $kMain = Join-Path $overZip 'k(01).zip'; $kZ01 = Join-Path $overZip 'k.z01'
    $srcK = Join-Path $fx 'src-k'; New-Item -ItemType Directory -Path $srcK -Force | Out-Null
    [IO.File]::WriteAllText((Join-Path $srcK 'main.txt'), 'main-k', $enc)
    Push-Location $srcK; & $ws.Sz7 a -tzip $kMain 'main.txt' | Out-Null; Pop-Location
    Copy-Item -LiteralPath $plainZip -Destination $kZ01 -Force
    $rOZ = Invoke-Cli $ws @('detect', '--verify=off', $kMain, $kZ01)
    $jOZ = Parse-Json $rOZ.Out
    $rOZPlan = Invoke-Cli $ws @('plan', $kMain, $kZ01)
    $jOZPlan = Parse-Json $rOZPlan.Out
    $ozOut = Join-Path $OutDir 'x-over-zip'; New-Item -ItemType Directory -Path $ozOut -Force | Out-Null
    $ozRes = Join-Path $OutDir 'x-over-zip.json'
    $rOZX = Invoke-Cli $ws @('x', '--layout=direct', '--notify=off', '--open-folder=off', '--mojibake=off', ('--output=' + $ozOut), ('--result=' + $ozRes), $kMain)
    $jOZX = Read-ResultJson $ozRes
    $overZipOk = $rOZ.Code -eq 0 -and $jOZ.items[0].split.isVolume -eq $false -and
        $jOZ.items[0].split.kind -eq 'single' -and $jOZ.items[1].split.isVolume -eq $false -and
        $jOZ.items[1].split.kind -eq 'single' -and $rOZPlan.Code -eq 0 -and $jOZPlan.blockedGroups -eq 0 -and
        $rOZX.Code -eq 0 -and $jOZX.status -eq 'ok' -and
        ([IO.File]::ReadAllText((Join-Path $ozOut 'main.txt'), [Text.Encoding]::UTF8) -eq 'main-k')
    Report 'p2_complete_single_plus_other_single_z01_not_overgrouped' ([bool]$overZipOk) (
        "detect=$($rOZ.Code)/$($jOZ.items[0].split.kind)/$($jOZ.items[1].split.kind) plan=blocked$($jOZPlan.blockedGroups) x=$($rOZX.Code)/$($jOZX.status)")

    # ---------- P6：无输入参数清晰退出 2 ----------
    $noArgs = @(
        @{ Name = 'detect'; Args = @('detect') },
        @{ Name = 'plan'; Args = @('plan') },
        @{ Name = 'list'; Args = @('list') },
        @{ Name = 'x'; Args = @('x') },
        @{ Name = 'x-option-only'; Args = @('x', '--notify=off') }
    )
    $noArgsOk = $true; $noArgsDetail = @()
    foreach ($na in $noArgs) {
        $r = Invoke-Cli $ws $na.Args
        $ok = $r.Code -eq 2 -and $r.Out.Length -eq 0 -and $r.Err -match '缺少输入路径'
        if (!$ok) { $noArgsOk = $false }
        $noArgsDetail += ("$($na.Name)=$($r.Code)/stderr[$($r.Err.Trim())]")
    }
    Report 'p6_no_input_args_exit2_with_clear_stderr' ([bool]$noArgsOk) ($noArgsDetail -join '; ')

    # ---------- P7：锁定源 / 目录入参 / 输出不可写 ----------
    $locked = Join-Path $fx 'locked.zip'; Copy-Item -LiteralPath $plainZip -Destination $locked -Force
    $lockedOut = Join-Path $OutDir 'out-locked'; New-Item -ItemType Directory -Path $lockedOut -Force | Out-Null
    $lockedRes = Join-Path $OutDir 'res-locked.json'
    $fs = [IO.File]::Open($locked, 'Open', 'Read', 'None')
    try {
        $rL = Invoke-Cli $ws @('x', ('--output=' + $lockedOut), '--notify=off', '--open-folder=off', '--mojibake=off', ('--result=' + $lockedRes), $locked)
    } finally { $fs.Close() }
    $jL = Read-ResultJson $lockedRes
    $lockedMsg = if ($jL) { $jL.tasks[0].errors[0].message } else { '' }
    $lockedOk = $rL.Code -eq 1 -and $jL.status -eq 'failed' -and ($lockedMsg -match '无法读取源压缩包') -and
        ($lockedMsg -match '占用') -and ($lockedMsg -notmatch '不是压缩包') -and (Test-Path -LiteralPath $locked) -and
        (@(Get-ChildItem -LiteralPath $lockedOut -Recurse -File -Force -ErrorAction SilentlyContinue).Count -eq 0)
    Report 'p7_locked_source_reports_sharing_or_permission' ([bool]$lockedOk) ("code=$($rL.Code) msg=$lockedMsg")

    $dirEmpty = Join-Path $fx 'dir-empty'; New-Item -ItemType Directory -Path $dirEmpty -Force | Out-Null
    $dirOut = Join-Path $OutDir 'out-dir'; New-Item -ItemType Directory -Path $dirOut -Force | Out-Null
    $dirRes = Join-Path $OutDir 'res-dir.json'
    $rDir = Invoke-Cli $ws @('x', ('--output=' + $dirOut), '--notify=off', '--open-folder=off', '--mojibake=off', ('--result=' + $dirRes), $dirEmpty)
    $jDir = Read-ResultJson $dirRes
    $dirMsg = if ($jDir) { $jDir.tasks[0].errors[0].message } else { '' }
    $dirOk = $rDir.Code -eq 1 -and $jDir.status -eq 'failed' -and ($dirMsg -match '输入是文件夹') -and
        ($dirMsg -notmatch '命令行参数错误') -and
        (@(Get-ChildItem -LiteralPath $dirOut -Recurse -File -Force -ErrorAction SilentlyContinue).Count -eq 0)
    Report 'p7_directory_input_reports_folder_not_archive' ([bool]$dirOk) ("code=$($rDir.Code) msg=$dirMsg")

    $roOut = Join-Path $OutDir 'out-ro'; New-Item -ItemType Directory -Path $roOut -Force | Out-Null
    & icacls $roOut /deny ("${userName}:(W)") | Out-Null
    $roRes = Join-Path $OutDir 'res-ro.json'
    try {
        $rRo = Invoke-Cli $ws @('x', ('--output=' + $roOut), '--notify=off', '--open-folder=off', '--mojibake=off', ('--result=' + $roRes), $plainZip)
    } finally { & icacls $roOut /remove:d $userName | Out-Null }
    $jRo = Read-ResultJson $roRes
    $roMsg = if ($jRo) { $jRo.tasks[0].errors[0].message } else { '' }
    $roOk = $rRo.Code -eq 1 -and $jRo.status -eq 'failed' -and ($roMsg -match '拒绝访问') -and
        ($roMsg -match '输出文件夹') -and ($roMsg -notmatch '^程序异常：')
    Report 'p7_nonwritable_output_reports_friendly_reason' ([bool]$roOk) ("code=$($rRo.Code) msg=$roMsg")

    # ---------- P8：失败命令启动时清理 preview_*.cache.tmp.<pid> ----------
    $cacheDir = Join-Path $env:LOCALAPPDATA 'SmartZip\PreviewCache'
    New-Item -ItemType Directory -Path $cacheDir -Force | Out-Null
    $deadTmp = Join-Path $cacheDir 'preview_deadbeef.cache.tmp.999999'
    $liveTmp = Join-Path $cacheDir ('preview_livebeef.cache.tmp.' + $PID)
    [IO.File]::WriteAllText($deadTmp, 'stale-tmp', $enc)
    [IO.File]::WriteAllText($liveTmp, 'live-tmp', $enc)
    $encZip = Join-Path $fx 'enc.zip'
    Push-Location $srcDir; & $ws.Sz7 a -tzip -pSynth41554 -mem=ZipCrypto $encZip 'a.txt' 'b.txt' | Out-Null; Pop-Location
    $encOut = Join-Path $OutDir 'out-enc'; New-Item -ItemType Directory -Path $encOut -Force | Out-Null
    $encRes = Join-Path $OutDir 'res-enc.json'
    $rEnc = Invoke-Cli $ws @('x', ('--output=' + $encOut), '--notify=off', '--open-folder=off', '--mojibake=off', ('--result=' + $encRes), $encZip)
    $deadGone = -not (Test-Path -LiteralPath $deadTmp)
    $liveKept = Test-Path -LiteralPath $liveTmp
    try { Remove-Item -LiteralPath $liveTmp -Force -ErrorAction SilentlyContinue } catch { }
    $cacheTmpOk = $rEnc.Code -eq 1 -and $deadGone -and $liveKept
    Report 'p8_failed_x_cleans_stale_cache_tmp_preserves_live_pid' ([bool]$cacheTmpOk) (
        "code=$($rEnc.Code) deadGone=$deadGone liveKept=$liveKept")

    # ---------- P3：陈旧临时目录回收 ----------
    $tempDir = Join-Path $OutDir 'temp'; New-Item -ItemType Directory -Path $tempDir -Force | Out-Null
    $env:TEMP = $tempDir; $env:TMP = $tempDir
    $deadProc = Start-Process -FilePath 'cmd.exe' -ArgumentList '/c exit 0' -PassThru -WindowStyle Hidden
    $deadProc.WaitForExit(5000) | Out-Null
    $deadPid = $deadProc.Id
    $staleNew = Join-Path $tempDir ("SmartZip-$deadPid-12345-67890")
    New-Item -ItemType Directory -Path $staleNew -Force | Out-Null
    [IO.File]::WriteAllText((Join-Path $staleNew 'payload.bin'), ('x' * 2048), $enc)
    $liveOwner = Join-Path $tempDir ("SmartZip-$PID-12345-67890")
    New-Item -ItemType Directory -Path $liveOwner -Force | Out-Null
    [IO.File]::WriteAllText((Join-Path $liveOwner 'keep.txt'), 'live', $enc)
    $legacyOld = Join-Path $tempDir 'SmartZip-22222-33333'
    New-Item -ItemType Directory -Path $legacyOld -Force | Out-Null
    (Get-Item -LiteralPath $legacyOld).LastWriteTime = (Get-Date).AddMinutes(-90)
    $legacyFresh = Join-Path $tempDir 'SmartZip-44444-55555'
    New-Item -ItemType Directory -Path $legacyFresh -Force | Out-Null
    $unrelatedDir = Join-Path $tempDir 'OtherTool-123-456'
    New-Item -ItemType Directory -Path $unrelatedDir -Force | Out-Null
    [IO.File]::WriteAllText((Join-Path $unrelatedDir 'keep.txt'), 'other', $enc)
    $unrelatedPrefixDir = Join-Path $tempDir 'SmartZip-not-ours'
    New-Item -ItemType Directory -Path $unrelatedPrefixDir -Force | Out-Null
    [IO.File]::WriteAllText((Join-Path $unrelatedPrefixDir 'keep.txt'), 'not-owned', $enc)
    $rInfo = Invoke-Cli $ws @('info')
    $staleGone = -not (Test-Path -LiteralPath $staleNew)
    $liveKept = Test-Path -LiteralPath $liveOwner
    $legacyOldGone = -not (Test-Path -LiteralPath $legacyOld)
    $legacyFreshKept = Test-Path -LiteralPath $legacyFresh
    $unrelatedKept = (Test-Path -LiteralPath (Join-Path $unrelatedDir 'keep.txt')) -and
        (Test-Path -LiteralPath (Join-Path $unrelatedPrefixDir 'keep.txt'))
    $tempCleanupOk = $rInfo.Code -eq 0 -and $staleGone -and $liveKept -and $legacyOldGone -and $legacyFreshKept -and $unrelatedKept
    Report 'p3_stale_temp_reclaim_dead_pid_and_legacy_safe' ([bool]$tempCleanupOk) (
        "info=$($rInfo.Code) staleGone=$staleGone liveKept=$liveKept legacyOldGone=$legacyOldGone legacyFreshKept=$legacyFreshKept unrelatedKept=$unrelatedKept")
    $env:TEMP = $oldTemp; $env:TMP = $oldTmp
} catch {
    Report 'fixes_41554_unexpected_error' $false ($_.Exception.Message + ' @' + $_.InvocationInfo.ScriptLineNumber)
} finally {
    $env:LOCALAPPDATA = $oldLocal
    $env:TEMP = $oldTemp; $env:TMP = $oldTmp
    $roPath = Join-Path $OutDir 'out-ro'
    if (Test-Path -LiteralPath $roPath) {
        try { Start-Process -FilePath 'icacls.exe' -ArgumentList @($roPath, '/remove:d', $userName) -Wait -WindowStyle Hidden | Out-Null } catch { }
    }
}
if ($script:failed -gt 0) { exit 1 }
exit 0
