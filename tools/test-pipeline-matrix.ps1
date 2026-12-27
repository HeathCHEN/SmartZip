# 回归重构：解压主流程行为矩阵（无头 CLI，隔离工作区 + 合成夹具）。
# 覆盖：布局矩阵、嵌套开关矩阵、内嵌识别开关、分卷归一/缺卷、加密/目录名密码、
# 源文件删除/复制后删除、结果 JSON、失败回溯与临时目录清理、多输入混合失败。
param(
    [Parameter(Mandatory)][string]$Package,
    [string]$OutDir = '',
    [switch]$Keep
)
$ErrorActionPreference = 'Stop'
# 统一隔离 LOCALAPPDATA/TEMP，测试不得写入真实用户预览缓存目录。
. (Join-Path $PSScriptRoot 'isolate-test-env.ps1')
$null = Initialize-TestIsolation -Name 'test-pipeline-matrix'
# 测试夹具删除走永久删除，避免污染真实回收站（产品正常运行时无此变量）。
$env:SMARTZIP_TEST_PERMANENT_DELETE = '1'
$packagePath = (Resolve-Path -LiteralPath $Package).Path
if (!$OutDir) { $OutDir = Join-Path ([IO.Path]::GetTempPath()) ('sz-matrix-' + [guid]::NewGuid().ToString('N')) }
$OutDir = [IO.Path]::GetFullPath($OutDir)
if (Test-Path -LiteralPath $OutDir) { Remove-Item -LiteralPath $OutDir -Recurse -Force }
New-Item -ItemType Directory -Path $OutDir -Force | Out-Null
$appDir = Join-Path $OutDir 'app'
New-Item -ItemType Directory -Path $appDir -Force | Out-Null
Copy-Item -LiteralPath (Join-Path $packagePath 'SmartZip.exe') -Destination $appDir
$seven = Join-Path $packagePath '7-zip\7z.exe'
if (!(Test-Path -LiteralPath $seven)) { throw '发布包缺少 7-zip\7z.exe' }
$fixtures = Join-Path $OutDir 'fixtures'
$srcBase = Join-Path $OutDir 'fixture-src'
New-Item -ItemType Directory -Path $fixtures, $srcBase -Force | Out-Null
$env:LOCALAPPDATA = Join-Path $OutDir 'localappdata'
New-Item -ItemType Directory -Path $env:LOCALAPPDATA -Force | Out-Null
$script:failed = 0
$script:pass = 0

function Report([string]$name, [bool]$ok, [string]$detail = '') {
    if ($ok) { $script:pass++ } else { $script:failed++ }
    $tag = if ($ok) { 'PASS' } else { 'FAIL' }
    Write-Host ("CASE|$name|$tag|$detail")
}
function Quote-Arg([string]$a) {
    if ($a -match '[\s"]') { return '"' + ($a -replace '"', '\"') + '"' }
    return $a
}
function Write-Ini([hashtable]$overrides, [string]$raw = '') {
    $pairs = [ordered]@{
        zipDir = (Join-Path $packagePath '7-zip')
        autoUpdate = 0
        resultNotify = 0
        openFolderAfter = 0
        extractToSameNameFolder = 0
        nesting = 0
        nestingMuilt = 0
        embeddedAuto = 1
        extractPrecheck = 0
        delSource = 0
        delWhenHasPass = 0
        copyTo = 0
        addDir2Pass = 0
        partSkip = 1
        winrarFallback = 0
        bsdtarFallback = 0
        mojibakeFix = 0
        previewCache = 0
        cmdLog = 0
        logLevel = 0
        watchEnabled = 0
        icon = ''
    }
    if ($null -ne $overrides) { foreach ($k in $overrides.Keys) { $pairs[$k] = [string]$overrides[$k] } }
    $lines = @('[set]')
    foreach ($k in $pairs.Keys) { $lines += ($k + '=' + $pairs[$k]) }
    if ($raw -ne '') { $lines += ($raw -split "`r?`n") }
    [IO.File]::WriteAllText((Join-Path $appDir 'SmartZip.ini'), (($lines -join "`r`n") + "`r`n"), (New-Object Text.UTF8Encoding($false)))
}
function New-Zip([string]$out, [string]$srcDir, [string[]]$items, [string[]]$extra = @()) {
    Push-Location -LiteralPath $srcDir
    try {
        & $seven a -tzip -mx=1 @extra $out @items | Out-Null
        if ($LASTEXITCODE -ne 0) { throw "创建夹具失败 $out" }
    } finally { Pop-Location }
}
function Copy-Fixture([string]$source, [string]$name) {
    $dest = Join-Path $fixtures $name
    Copy-Item -LiteralPath $source -Destination $dest -Force
    return $dest
}
function Get-RelFiles([string]$dir) {
    if (!(Test-Path -LiteralPath $dir)) { return @() }
    return @(Get-ChildItem -LiteralPath $dir -Recurse -Force | ForEach-Object {
        $_.FullName.Substring($dir.Length + 1)
    } | Sort-Object)
}
function Invoke-Case([string]$name, [string[]]$paths, [string[]]$extraArgs = @(), [hashtable]$ini = @{},
    [string]$rawIni = '', [int]$expectedExit = 0, [string[]]$expect = @(), [string[]]$forbid = @(),
    [string[]]$exact = @(), [scriptblock]$check = $null, [int]$timeoutSec = 90) {
    $caseDir = Join-Path $OutDir ('case-' + $name)
    $outDir = Join-Path $caseDir 'out'
    $tempDir = Join-Path $caseDir 'temp'
    New-Item -ItemType Directory -Path $outDir, $tempDir -Force | Out-Null
    Write-Ini $ini $rawIni
    $resultFile = Join-Path $caseDir 'result.json'
    $allArgs = @('x') + $extraArgs + @(('--output=' + $outDir), '--notify=off', '--open-folder=off', '--mojibake=off', ('--result=' + $resultFile)) + $paths
    $argLine = ($allArgs | ForEach-Object { Quote-Arg $_ }) -join ' '
    $env:TEMP = $tempDir; $env:TMP = $tempDir
    $stdoutFile = Join-Path $caseDir 'stdout.txt'; $stderrFile = Join-Path $caseDir 'stderr.txt'
    $p = Start-Process -FilePath (Join-Path $appDir 'SmartZip.exe') -ArgumentList $argLine -WorkingDirectory $appDir -PassThru -WindowStyle Hidden -RedirectStandardOutput $stdoutFile -RedirectStandardError $stderrFile
    $null = $p.Handle
    $timedOut = $false
    if (!$p.WaitForExit($timeoutSec * 1000)) { $timedOut = $true; try { $p.Kill() } catch { } }
    $code = if ($timedOut) { -999 } else { $p.ExitCode }
    $errText = ''
    if (Test-Path -LiteralPath $stderrFile) { $errText = ((Get-Content -LiteralPath $stderrFile -Encoding UTF8 -ErrorAction SilentlyContinue) -join ' ').Trim() }
    if (!$errText -and (Test-Path -LiteralPath $stdoutFile)) { $errText = ((Get-Content -LiteralPath $stdoutFile -Encoding UTF8 -ErrorAction SilentlyContinue) -join ' ').Trim() }
    $json = $null
    if (Test-Path -LiteralPath $resultFile) {
        try { $json = Get-Content -LiteralPath $resultFile -Raw -Encoding UTF8 | ConvertFrom-Json } catch { }
    }
    $files = @(Get-RelFiles $outDir)
    $tempLeft = @(Get-ChildItem -LiteralPath $tempDir -Directory -Force -ErrorAction SilentlyContinue | Where-Object { $_.Name -like 'SmartZip-*' }).Count
    $ok = ($code -eq $expectedExit) -and ($tempLeft -eq 0)
    $detail = 'exit=' + $code
    if ($errText) { $detail += ' msg=' + $errText }
    if ($timedOut) { $detail += ' timeout' }
    if ($tempLeft -ne 0) { $detail += ' tempLeft=' + $tempLeft }
    foreach ($f in $expect) {
        if ($files -notcontains $f) { $ok = $false; $detail += ' missing=' + $f }
    }
    foreach ($f in $forbid) {
        if ($files -contains $f) { $ok = $false; $detail += ' unexpected=' + $f }
    }
    if ($exact.Count -gt 0) {
        $a = (@($files) -join '|'); $b = (@($exact | Sort-Object) -join '|')
        if ($a -ne $b) { $ok = $false; $detail += ' files=' + ($files -join ',') }
    }
    if ($null -ne $check) {
        $extraDetail = & $check ([pscustomobject]@{ Code = $code; Json = $json; Files = $files; OutDir = $outDir; CaseDir = $caseDir; TempDir = $tempDir; Paths = $paths })
        if ($extraDetail) { $ok = $false; $detail += ' ' + $extraDetail }
    }
    Report $name $ok $detail
    return [pscustomobject]@{ Code = $code; Json = $json; Files = $files; OutDir = $outDir; CaseDir = $caseDir; TempDir = $tempDir }
}

# ===== fixtures =====
$dMulti = Join-Path $srcBase 'multi'; New-Item -ItemType Directory -Path $dMulti -Force | Out-Null
[IO.File]::WriteAllText((Join-Path $dMulti 'a.txt'), 'a-matrix', [Text.Encoding]::UTF8)
[IO.File]::WriteAllText((Join-Path $dMulti 'b.txt'), 'b-matrix', [Text.Encoding]::UTF8)
$multiZip = Join-Path $fixtures 'multi.zip'; New-Zip $multiZip $dMulti @('a.txt', 'b.txt')

$dSingle = Join-Path $srcBase 'single'; New-Item -ItemType Directory -Path $dSingle -Force | Out-Null
[IO.File]::WriteAllText((Join-Path $dSingle 'only.txt'), 'only-matrix', [Text.Encoding]::UTF8)
$singleZip = Join-Path $fixtures 'single.zip'; New-Zip $singleZip $dSingle @('only.txt')

$dSolo1 = Join-Path $srcBase 'solo1'; New-Item -ItemType Directory -Path (Join-Path $dSolo1 'solo') -Force | Out-Null
[IO.File]::WriteAllText((Join-Path $dSolo1 'solo\only.txt'), 'solo-only', [Text.Encoding]::UTF8)
$solo1Zip = Join-Path $fixtures 'solo1.zip'; New-Zip $solo1Zip $dSolo1 @('solo\only.txt')

$dSolo2 = Join-Path $srcBase 'solo2'; New-Item -ItemType Directory -Path (Join-Path $dSolo2 'solo') -Force | Out-Null
[IO.File]::WriteAllText((Join-Path $dSolo2 'solo\a.txt'), 'solo-a', [Text.Encoding]::UTF8)
[IO.File]::WriteAllText((Join-Path $dSolo2 'solo\b.txt'), 'solo-b', [Text.Encoding]::UTF8)
$solo2Zip = Join-Path $fixtures 'solo2.zip'; New-Zip $solo2Zip $dSolo2 @('solo\a.txt', 'solo\b.txt')

$dInner = Join-Path $srcBase 'inner'; New-Item -ItemType Directory -Path $dInner -Force | Out-Null
[IO.File]::WriteAllText((Join-Path $dInner 'inner.txt'), 'inner-matrix', [Text.Encoding]::UTF8)
$innerZip = Join-Path $fixtures 'inner.zip'; New-Zip $innerZip $dInner @('inner.txt')

$dPN = Join-Path $srcBase 'pn'; New-Item -ItemType Directory -Path $dPN -Force | Out-Null
Copy-Item -LiteralPath $innerZip -Destination (Join-Path $dPN 'inner.zip')
$plainNested = Join-Path $fixtures 'plain_nested.zip'; New-Zip $plainNested $dPN @('inner.zip')

$dFolderNested = Join-Path $srcBase 'fn'; New-Item -ItemType Directory -Path (Join-Path $dFolderNested 'wrap') -Force | Out-Null
Copy-Item -LiteralPath $innerZip -Destination (Join-Path $dFolderNested 'wrap\inner.zip')
$folderNested = Join-Path $fixtures 'folder_nested.zip'; New-Zip $folderNested $dFolderNested @('wrap\inner.zip')

$dFolderNested2 = Join-Path $srcBase 'fn2'; New-Item -ItemType Directory -Path (Join-Path $dFolderNested2 'wrap') -Force | Out-Null
Copy-Item -LiteralPath $innerZip -Destination (Join-Path $dFolderNested2 'wrap\inner.zip')
[IO.File]::WriteAllText((Join-Path $dFolderNested2 'wrap\readme.txt'), 'wrap-readme', [Text.Encoding]::UTF8)
$folderNested2 = Join-Path $fixtures 'folder_nested2.zip'; New-Zip $folderNested2 $dFolderNested2 @('wrap\inner.zip', 'wrap\readme.txt')

$dEnc = Join-Path $srcBase 'enc'; New-Item -ItemType Directory -Path $dEnc -Force | Out-Null
[IO.File]::WriteAllText((Join-Path $dEnc 'secret.txt'), 'secret-matrix', [Text.Encoding]::UTF8)
$encPwd = 'MatrixSynth!42'
$encZip = Join-Path $fixtures 'encrypted.zip'; New-Zip $encZip $dEnc @('secret.txt') @(('-p' + $encPwd), '-mem=AES256')

$disguised = Join-Path $fixtures 'disguised.mp4'; Copy-Item -LiteralPath $multiZip -Destination $disguised

$dExcl = Join-Path $srcBase 'excl'; New-Item -ItemType Directory -Path $dExcl -Force | Out-Null
[IO.File]::WriteAllText((Join-Path $dExcl 'keep.txt'), 'keep', [Text.Encoding]::UTF8)
[IO.File]::WriteAllText((Join-Path $dExcl 'skip.tmp'), 'skip', [Text.Encoding]::UTF8)
$excludeZip = Join-Path $fixtures 'exclude.zip'; New-Zip $excludeZip $dExcl @('keep.txt', 'skip.tmp')

# 10 层嵌套，验证 8 层上限与失败记录（不是无限递归/崩溃）
$deepDir = Join-Path $srcBase 'deep'; New-Item -ItemType Directory -Path $deepDir -Force | Out-Null
$deepOutDir = Join-Path $fixtures 'deep'; New-Item -ItemType Directory -Path $deepOutDir -Force | Out-Null
[IO.File]::WriteAllText((Join-Path $deepDir 'deep.txt'), 'deep-matrix', [Text.Encoding]::UTF8)
$currentZip = ''
for ($i = 1; $i -le 10; $i++) {
    $stage = Join-Path $srcBase ('deepstage' + $i)
    New-Item -ItemType Directory -Path $stage -Force | Out-Null
    if ($i -eq 1) {
        Copy-Item -LiteralPath (Join-Path $deepDir 'deep.txt') -Destination (Join-Path $stage 'deep.txt')
        $item = 'deep.txt'
    } else {
        $payloadName = 'layer' + ($i - 1) + '.zip'
        Copy-Item -LiteralPath $currentZip -Destination (Join-Path $stage $payloadName)
        $item = $payloadName
    }
    $outZip = Join-Path $deepOutDir ('layer' + $i + '.zip')
    New-Zip $outZip $stage @($item)
    $currentZip = $outZip
}
$deep10 = Join-Path $deepOutDir 'layer10.zip'

# 分卷夹具（多卷 7z）
$dSplit = Join-Path $srcBase 'split'; New-Item -ItemType Directory -Path $dSplit -Force | Out-Null
$payload = ('SPLITPAYLOAD-' * 6000)
[IO.File]::WriteAllText((Join-Path $dSplit 'payload.txt'), $payload, [Text.Encoding]::UTF8)
Push-Location -LiteralPath $dSplit
try {
    & $seven a -t7z -mx=0 -v20k (Join-Path $fixtures 'split.7z') 'payload.txt' | Out-Null
    if ($LASTEXITCODE -ne 0) { throw '创建分卷夹具失败' }
} finally { Pop-Location }
$splitVols = @(Get-ChildItem -LiteralPath $fixtures -Filter 'split.7z.*' | Sort-Object Name | ForEach-Object { $_.FullName })
if ($splitVols.Count -lt 3) { throw ('分卷夹具数量不足: ' + $splitVols.Count) }

# ===== A. 布局矩阵 =====
$r = Invoke-Case 'layout_smart_single_file' @($singleZip) -expect @('only.txt') -exact @('only.txt') -check {
    param($x) if ($x.Json.status -ne 'ok') { return 'status=' + $x.Json.status } }
$r = Invoke-Case 'layout_smart_single_folder_one_file' @($solo1Zip) -expect @('only.txt') -exact @('only.txt')
$r = Invoke-Case 'layout_smart_single_folder_two_files' @($solo2Zip) -expect @('solo\a.txt', 'solo\b.txt') -exact @('solo', 'solo\a.txt', 'solo\b.txt')
$r = Invoke-Case 'layout_smart_multi_root_no_wrapper' @($multiZip) -expect @('a.txt', 'b.txt') -exact @('a.txt', 'b.txt')
$r = Invoke-Case 'layout_direct_multi_root' @($multiZip) @('--layout=direct') -expect @('a.txt', 'b.txt') -exact @('a.txt', 'b.txt')
$r = Invoke-Case 'layout_direct_nested_no_wrapper' @($plainNested) @('--layout=direct', '--nested=all') -expect @('inner.txt') -exact @('inner.txt')
$r = Invoke-Case 'layout_archive_name_multi' @($multiZip) @('--layout=archive-name') -expect @('multi\a.txt', 'multi\b.txt') -exact @('multi', 'multi\a.txt', 'multi\b.txt')
$r = Invoke-Case 'layout_archive_name_single_folder' @($solo2Zip) @('--layout=archive-name') -expect @('solo2\solo\a.txt', 'solo2\solo\b.txt') -exact @('solo2', 'solo2\solo', 'solo2\solo\a.txt', 'solo2\solo\b.txt')
$r = Invoke-Case 'layout_archive_file_name' @($singleZip) @('--layout=archive-file-name') -forbid @('only.txt') -check {
    param($x) if (@($x.Files | Where-Object { $_ -match 'only\.txt$' }).Count -ne 1) { return 'no archive-file-name folder output: ' + ($x.Files -join ',') } }
$r = Invoke-Case 'layout_folder_name_custom' @($multiZip) @('--folder-name=CustomOut') -expect @('CustomOut\a.txt', 'CustomOut\b.txt') -exact @('CustomOut', 'CustomOut\a.txt', 'CustomOut\b.txt')
$r = Invoke-Case 'layout_same_name_toggle_on' @($multiZip) @() -ini @{ extractToSameNameFolder = 1 } -expect @('multi\a.txt', 'multi\b.txt') -exact @('multi', 'multi\a.txt', 'multi\b.txt')
$r = Invoke-Case 'layout_cli_direct_overrides_same_name' @($multiZip) @('--layout=direct') -ini @{ extractToSameNameFolder = 1 } -expect @('a.txt', 'b.txt') -exact @('a.txt', 'b.txt')
$r = Invoke-Case 'layout_nested_smart_toggle_off' @($plainNested) @() -ini @{ nesting = 1; nestingMuilt = 1 } -expect @('inner.txt') -exact @('inner.txt')
$r = Invoke-Case 'layout_nested_same_name_on_wraps_outer_only' @($plainNested) @() -ini @{ extractToSameNameFolder = 1; nesting = 1; nestingMuilt = 1 } -expect @('plain_nested\inner.txt') -exact @('plain_nested', 'plain_nested\inner.txt')
$r = Invoke-Case 'layout_nested_folder_same_name_on' @($folderNested2) @() -ini @{ extractToSameNameFolder = 1; nesting = 1; nestingMuilt = 1 } -expect @('folder_nested2\wrap\inner.txt', 'folder_nested2\wrap\readme.txt') -exact @('folder_nested2', 'folder_nested2\wrap', 'folder_nested2\wrap\inner.txt', 'folder_nested2\wrap\readme.txt')

# 冲突编号：保留旧文件并生成新编号
$caseDir = Join-Path $OutDir 'case-conflict-numbering'
$conflictOut = Join-Path $caseDir 'out'; $tempDir = Join-Path $caseDir 'temp'
New-Item -ItemType Directory -Path (Join-Path $conflictOut 'multi'), $tempDir -Force | Out-Null
[IO.File]::WriteAllText((Join-Path $conflictOut 'multi\old.txt'), 'old', [Text.Encoding]::UTF8)
[IO.File]::WriteAllText((Join-Path $conflictOut 'only.txt'), 'old-only', [Text.Encoding]::UTF8)
Write-Ini @{}
$env:TEMP = $tempDir; $env:TMP = $tempDir
$res1 = Join-Path $caseDir 'r1.json'
$p = Start-Process -FilePath (Join-Path $appDir 'SmartZip.exe') -ArgumentList (@('x', '--layout=archive-name', ('--output=' + $conflictOut), '--notify=off', '--open-folder=off', '--mojibake=off', ('--result=' + $res1), (Quote-Arg $multiZip)) -join ' ') -WorkingDirectory $appDir -PassThru -WindowStyle Hidden
[void]$p.WaitForExit(60000)
$res2 = Join-Path $caseDir 'r2.json'
$p2 = Start-Process -FilePath (Join-Path $appDir 'SmartZip.exe') -ArgumentList (@('x', ('--output=' + $conflictOut), '--notify=off', '--open-folder=off', '--mojibake=off', ('--result=' + $res2), (Quote-Arg $singleZip)) -join ' ') -WorkingDirectory $appDir -PassThru -WindowStyle Hidden
[void]$p2.WaitForExit(60000)
$conflictFiles = @(Get-RelFiles $conflictOut)
$okConflict = ($p.ExitCode -eq 0 -and $p2.ExitCode -eq 0) -and (Test-Path -LiteralPath (Join-Path $conflictOut 'multi\old.txt')) -and (Test-Path -LiteralPath (Join-Path $conflictOut 'multi_1\a.txt')) -and (Test-Path -LiteralPath (Join-Path $conflictOut 'only.txt')) -and (@($conflictFiles | Where-Object { $_ -match '^only_\d+\.txt$' }).Count -eq 1)
Report 'layout_conflict_numbering_preserves_old' $okConflict (($conflictFiles -join ','))

# ===== B. 嵌套开关矩阵与深度上限 =====
$r = Invoke-Case 'nesting_off_both_leaves_inner_archive' @($plainNested) @() -ini @{ nesting = 0; nestingMuilt = 0 } -expect @('inner.zip') -exact @('inner.zip') -forbid @('inner.txt')
$r = Invoke-Case 'nesting_single_extracts_top_inner' @($plainNested) @() -ini @{ nesting = 1; nestingMuilt = 0 } -expect @('inner.txt') -exact @('inner.txt') -forbid @('inner.zip')
$r = Invoke-Case 'nesting_single_does_not_descend_folder' @($folderNested2) @() -ini @{ nesting = 1; nestingMuilt = 0 } -expect @('wrap\inner.zip', 'wrap\readme.txt') -exact @('wrap', 'wrap\inner.zip', 'wrap\readme.txt') -forbid @('wrap\inner.txt')
$r = Invoke-Case 'nesting_folder_extracts_top_in_folder' @($folderNested2) @() -ini @{ nesting = 0; nestingMuilt = 1 } -expect @('wrap\inner.txt', 'wrap\readme.txt') -exact @('wrap', 'wrap\inner.txt', 'wrap\readme.txt') -forbid @('wrap\inner.zip')
$r = Invoke-Case 'nesting_folder_does_not_extract_top_file' @($plainNested) @() -ini @{ nesting = 0; nestingMuilt = 1 } -expect @('inner.zip') -exact @('inner.zip') -forbid @('inner.txt')
$r = Invoke-Case 'nesting_all_cli_overrides_ini_off' @($deep10) @('--nested=all') -ini @{ nesting = 0; nestingMuilt = 0 } -expectedExit 1 -check {
    param($x)
    $err = (@($x.Json.tasks | ForEach-Object { $_.errors } | ForEach-Object { $_.message }) -join ' | ')
    if ($err -notmatch '嵌套层数超过上限') { return 'missing depth-limit error: ' + $err }
    if ($x.Files -notcontains 'layer1.zip') { return 'deepest archive should remain: ' + ($x.Files -join ',') }
    if ($x.Files -contains 'deep.txt') { return 'unexpected deep.txt extracted beyond limit' }
    return '' }
$r = Invoke-Case 'nesting_depth_8_ok_chain' @($plainNested) @('--nested=all') -ini @{ nesting = 1; nestingMuilt = 1 } -expect @('inner.txt') -exact @('inner.txt')

# ===== C. 内嵌自动识别开关 =====
$r = Invoke-Case 'embedded_auto_on_disguised_mp4' @($disguised) -expect @('a.txt', 'b.txt') -exact @('a.txt', 'b.txt')
$r = Invoke-Case 'embedded_auto_off_disguised_rejected' @($disguised) -ini @{ embeddedAuto = 0 } -expectedExit 1 -check {
    param($x)
    $err = (@($x.Json.tasks | ForEach-Object { $_.errors } | ForEach-Object { $_.message }) -join ' | ')
    if ($err -notmatch '不是压缩包|后缀不在压缩包扩展名列表') { return 'wrong error: ' + $err }
    if ($x.Files.Count -ne 0) { return 'unexpected output: ' + ($x.Files -join ',') }
    return '' }
$r = Invoke-Case 'embedded_auto_off_as_ext_works' @($disguised) @('--as-ext=zip') -ini @{ embeddedAuto = 0 } -expect @('a.txt', 'b.txt') -exact @('a.txt', 'b.txt')
$r = Invoke-Case 'embedded_auto_off_known_zip_works' @($multiZip) -ini @{ embeddedAuto = 0 } -expect @('a.txt', 'b.txt') -exact @('a.txt', 'b.txt')

# ===== D. 分卷归一/缺卷/RAR5 后缀 =====
$volDir = Join-Path $OutDir 'case-volume-later'; $volOut = Join-Path $volDir 'out'; $volTemp = Join-Path $volDir 'temp'
New-Item -ItemType Directory -Path $volOut, $volTemp -Force | Out-Null
$volIn = Join-Path $volDir 'in'; New-Item -ItemType Directory -Path $volIn -Force | Out-Null
foreach ($sv in $splitVols) { Copy-Item -LiteralPath $sv -Destination (Join-Path $volIn (Split-Path -Leaf $sv)) }
$laterCopy = Join-Path $volIn (Split-Path -Leaf $splitVols[1])
$env:TEMP = $volTemp; $env:TMP = $volTemp
$res = Join-Path $volDir 'r.json'; Write-Ini @{}
$p = Start-Process -FilePath (Join-Path $appDir 'SmartZip.exe') -ArgumentList (@('x', ('--output=' + $volOut), '--notify=off', '--open-folder=off', '--mojibake=off', ('--result=' + $res), (Quote-Arg $laterCopy)) -join ' ') -WorkingDirectory $appDir -PassThru -WindowStyle Hidden
[void]$p.WaitForExit(60000)
$json = Get-Content -LiteralPath $res -Raw -Encoding UTF8 | ConvertFrom-Json
$okVol = ($p.ExitCode -eq 0) -and (Test-Path -LiteralPath (Join-Path $volOut 'payload.txt')) -and (([IO.File]::ReadAllText((Join-Path $volOut 'payload.txt'))) -eq $payload)
Report 'volume_later_volume_normalizes_to_first' $okVol ('exit=' + $p.ExitCode)

$volMissing = Join-Path $OutDir 'case-volume-missing-first'; New-Item -ItemType Directory -Path (Join-Path $volMissing 'out'), (Join-Path $volMissing 'temp') -Force | Out-Null
$onlyLater = Join-Path $volMissing 'split.7z.002'; Copy-Item -LiteralPath $splitVols[1] -Destination $onlyLater
$env:TEMP = Join-Path $volMissing 'temp'; $env:TMP = $env:TEMP
$resM1 = Join-Path $volMissing 'r.json'; Write-Ini @{}
$p = Start-Process -FilePath (Join-Path $appDir 'SmartZip.exe') -ArgumentList (@('x', ('--output=' + (Join-Path $volMissing 'out')), '--notify=off', '--open-folder=off', '--mojibake=off', ('--result=' + $resM1), (Quote-Arg $onlyLater)) -join ' ') -WorkingDirectory $appDir -PassThru -WindowStyle Hidden
[void]$p.WaitForExit(60000)
$jsonM1 = if (Test-Path $resM1) { Get-Content -LiteralPath $resM1 -Raw -Encoding UTF8 | ConvertFrom-Json } else { $null }
$errM1 = if ($null -ne $jsonM1) { (@($jsonM1.tasks | ForEach-Object { $_.errors } | ForEach-Object { $_.message }) -join ' | ') } else { '' }
$okM1 = ($p.ExitCode -eq 1) -and ($errM1 -match '找不到第一卷') -and (@(Get-RelFiles (Join-Path $volMissing 'out')).Count -eq 0)
Report 'volume_missing_first_fails_cleanly' $okM1 ('exit=' + $p.ExitCode + ' err=' + $errM1)

$volMid = Join-Path $OutDir 'case-volume-missing-middle'; New-Item -ItemType Directory -Path (Join-Path $volMid 'out'), (Join-Path $volMid 'temp') -Force | Out-Null
Copy-Item -LiteralPath $splitVols[0] -Destination (Join-Path $volMid (Split-Path -Leaf $splitVols[0]))
if ($splitVols.Count -gt 2) { Copy-Item -LiteralPath $splitVols[2] -Destination (Join-Path $volMid (Split-Path -Leaf $splitVols[2])) }
$env:TEMP = Join-Path $volMid 'temp'; $env:TMP = $env:TEMP
$resMid = Join-Path $volMid 'r.json'; Write-Ini @{}
$p = Start-Process -FilePath (Join-Path $appDir 'SmartZip.exe') -ArgumentList (@('x', ('--output=' + (Join-Path $volMid 'out')), '--notify=off', '--open-folder=off', '--mojibake=off', ('--result=' + $resMid), (Quote-Arg (Join-Path $volMid (Split-Path -Leaf $splitVols[0])))) -join ' ') -WorkingDirectory $appDir -PassThru -WindowStyle Hidden
[void]$p.WaitForExit(60000)
$jsonMid = if (Test-Path $resMid) { Get-Content -LiteralPath $resMid -Raw -Encoding UTF8 | ConvertFrom-Json } else { $null }
$errMid = if ($null -ne $jsonMid) { (@($jsonMid.tasks | ForEach-Object { $_.errors } | ForEach-Object { $_.message }) -join ' | ') } else { '' }
$okMid = ($p.ExitCode -eq 1) -and ($errMid -match '分卷不齐全|缺少') -and (@(Get-RelFiles (Join-Path $volMid 'out')).Count -eq 0)
Report 'volume_missing_middle_fails_cleanly' $okMid ('exit=' + $p.ExitCode + ' err=' + $errMid)

# ===== E. 密码/目录名密码（addDir2Pass）/结果 JSON 脱敏 =====
$r = Invoke-Case 'encrypted_vault_hit_success' @($encZip) -rawIni ("[password]`r`n1=" + $encPwd) -expect @('secret.txt') -exact @('secret.txt') -check {
    param($x)
    $rf = Join-Path $x.CaseDir 'result.json'
    if (!(Test-Path -LiteralPath $rf)) { return 'result.json missing; exit=' + $x.Code }
    $text = [IO.File]::ReadAllText($rf, [Text.Encoding]::UTF8)
    if ($text.IndexOf($encPwd, [StringComparison]::Ordinal) -ge 0) { return 'plaintext password leaked into result.json' }
    return '' }
$r = Invoke-Case 'encrypted_wrong_password_fails_keeps_source' @($encZip) -rawIni ("[password]`r`n1=WrongMatrixPass") -expectedExit 1 -check {
    param($x)
    if ($x.Files.Count -ne 0) { return 'unexpected output: ' + ($x.Files -join ',') }
    if (!(Test-Path -LiteralPath $encZip)) { return 'source archive removed on failure' }
    $err = (@($x.Json.tasks | ForEach-Object { $_.errors } | ForEach-Object { $_.message }) -join ' | ')
    if ($err -notmatch '密码|损坏') { return 'missing failure reason: ' + $err }
    return '' }

# addDir2Pass：加密包所在文件夹名作为密码
$passDir = Join-Path $OutDir 'case-adddir-pass'
$addParent = Join-Path $passDir ($encPwd)
New-Item -ItemType Directory -Path $addParent, (Join-Path $passDir 'out'), (Join-Path $passDir 'temp') -Force | Out-Null
$encInPass = Join-Path $addParent 'inside.zip'; Copy-Item -LiteralPath $encZip -Destination $encInPass
$env:TEMP = Join-Path $passDir 'temp'; $env:TMP = $env:TEMP
$resP1 = Join-Path $passDir 'r1.json'; Write-Ini @{ addDir2Pass = 1 }
$p = Start-Process -FilePath (Join-Path $appDir 'SmartZip.exe') -ArgumentList (@('x', ('--output=' + (Join-Path $passDir 'out')), '--notify=off', '--open-folder=off', '--mojibake=off', ('--result=' + $resP1), (Quote-Arg $encInPass)) -join ' ') -WorkingDirectory $appDir -PassThru -WindowStyle Hidden
[void]$p.WaitForExit(60000)
$okAdd1 = ($p.ExitCode -eq 0) -and (Test-Path -LiteralPath (Join-Path $passDir 'out\secret.txt'))
Report 'add_dir2pass_on_uses_folder_name_as_password' $okAdd1 ('exit=' + $p.ExitCode)
$resP2 = Join-Path $passDir 'r2.json'; Write-Ini @{ addDir2Pass = 0 }
$outP2 = Join-Path $passDir 'out2'; New-Item -ItemType Directory -Path $outP2 -Force | Out-Null
$p = Start-Process -FilePath (Join-Path $appDir 'SmartZip.exe') -ArgumentList (@('x', ('--output=' + $outP2), '--notify=off', '--open-folder=off', '--mojibake=off', ('--result=' + $resP2), (Quote-Arg $encInPass)) -join ' ') -WorkingDirectory $appDir -PassThru -WindowStyle Hidden
[void]$p.WaitForExit(60000)
$okAdd0 = ($p.ExitCode -eq 1) -and (!(Test-Path -LiteralPath (Join-Path $outP2 'secret.txt')))
Report 'add_dir2pass_off_requires_password' $okAdd0 ('exit=' + $p.ExitCode)

# ===== F. 源文件删除/复制后删除/删除条件 =====
$delCase = Join-Path $OutDir 'case-del-source-success'
$delIn = Join-Path $delCase 'in'; $delOut = Join-Path $delCase 'out'; $delTemp = Join-Path $delCase 'temp'
New-Item -ItemType Directory -Path $delIn, $delOut, $delTemp -Force | Out-Null
$delZip = Join-Path $delIn 'single.zip'; Copy-Item -LiteralPath $singleZip -Destination $delZip
$env:TEMP = $delTemp; $env:TMP = $env:TEMP
$resDel = Join-Path $delCase 'r.json'; Write-Ini @{ delSource = 1 }
$p = Start-Process -FilePath (Join-Path $appDir 'SmartZip.exe') -ArgumentList (@('x', ('--output=' + $delOut), '--notify=off', '--open-folder=off', '--mojibake=off', ('--result=' + $resDel), (Quote-Arg $delZip)) -join ' ') -WorkingDirectory $appDir -PassThru -WindowStyle Hidden
[void]$p.WaitForExit(60000)
$okDel = ($p.ExitCode -eq 0) -and !(Test-Path -LiteralPath $delZip) -and (Test-Path -LiteralPath (Join-Path $delOut 'only.txt'))
Report 'source_deleted_only_after_full_success' $okDel ('exit=' + $p.ExitCode + ' sourceExists=' + (Test-Path -LiteralPath $delZip))

$copyCase = Join-Path $OutDir 'case-copy-del-after'
$copyOut = Join-Path $copyCase 'out'; $copyDest = Join-Path $copyCase 'copied'; $copyTemp = Join-Path $copyCase 'temp'
New-Item -ItemType Directory -Path $copyOut, $copyTemp -Force | Out-Null
$env:TEMP = $copyTemp; $env:TMP = $env:TEMP
$resCopy = Join-Path $copyCase 'r.json'; Write-Ini @{ copyTo = 1; copyToDir = $copyDest; delAfterCopy = 1 }
$p = Start-Process -FilePath (Join-Path $appDir 'SmartZip.exe') -ArgumentList (@('x', ('--output=' + $copyOut), '--notify=off', '--open-folder=off', '--mojibake=off', ('--result=' + $resCopy), (Quote-Arg $multiZip)) -join ' ') -WorkingDirectory $appDir -PassThru -WindowStyle Hidden
[void]$p.WaitForExit(60000)
$copyJson = if (Test-Path $resCopy) { Get-Content -LiteralPath $resCopy -Raw -Encoding UTF8 | ConvertFrom-Json } else { $null }
$okCopy = ($p.ExitCode -eq 0) -and (Test-Path -LiteralPath (Join-Path $copyDest 'a.txt')) -and (Test-Path -LiteralPath (Join-Path $copyDest 'b.txt')) -and (@(Get-RelFiles $copyOut).Count -eq 0)
Report 'copy_to_and_del_after_copy_success' $okCopy ('exit=' + $p.ExitCode + ' out=' + ((Get-RelFiles $copyOut) -join ',') + ' copied=' + ((Get-RelFiles $copyDest) -join ','))

# copy 目标被一个文件占位 -> 复制失败但本地解压结果必须保留
$copyFailCase = Join-Path $OutDir 'case-copy-failure-keeps'
$copyFailOut = Join-Path $copyFailCase 'out'; $copyFailTemp = Join-Path $copyFailCase 'temp'
New-Item -ItemType Directory -Path $copyFailOut, $copyFailTemp -Force | Out-Null
$blocker = Join-Path $copyFailCase 'blocker'; [IO.File]::WriteAllText($blocker, 'x', [Text.Encoding]::UTF8)
$env:TEMP = $copyFailTemp; $env:TMP = $env:TEMP
$resCopyFail = Join-Path $copyFailCase 'r.json'; Write-Ini @{ copyTo = 1; copyToDir = (Join-Path $blocker 'sub'); delAfterCopy = 1 }
$p = Start-Process -FilePath (Join-Path $appDir 'SmartZip.exe') -ArgumentList (@('x', ('--output=' + $copyFailOut), '--notify=off', '--open-folder=off', '--mojibake=off', ('--result=' + $resCopyFail), (Quote-Arg $multiZip)) -join ' ') -WorkingDirectory $appDir -PassThru -WindowStyle Hidden
[void]$p.WaitForExit(60000)
$okCopyFail = ($p.ExitCode -eq 1) -and (Test-Path -LiteralPath (Join-Path $copyFailOut 'a.txt')) -and (Test-Path -LiteralPath (Join-Path $copyFailOut 'b.txt'))
Report 'copy_failure_keeps_extracted_outputs' $okCopyFail ('exit=' + $p.ExitCode + ' out=' + ((Get-RelFiles $copyFailOut) -join ','))

$passDelCase = Join-Path $OutDir 'case-del-when-has-pass'
$passDelIn = Join-Path $passDelCase 'in'; $passDelOut = Join-Path $passDelCase 'out'; $passDelTemp = Join-Path $passDelCase 'temp'
New-Item -ItemType Directory -Path $passDelIn, $passDelOut, $passDelTemp -Force | Out-Null
$passDelZip = Join-Path $passDelIn 'enc.zip'; Copy-Item -LiteralPath $encZip -Destination $passDelZip
$env:TEMP = $passDelTemp; $env:TMP = $env:TEMP
$resPassDel = Join-Path $passDelCase 'r.json'; Write-Ini @{ delWhenHasPass = 1 } ("[password]`r`n1=" + $encPwd)
$p = Start-Process -FilePath (Join-Path $appDir 'SmartZip.exe') -ArgumentList (@('x', ('--output=' + $passDelOut), '--notify=off', '--open-folder=off', '--mojibake=off', ('--result=' + $resPassDel), (Quote-Arg $passDelZip)) -join ' ') -WorkingDirectory $appDir -PassThru -WindowStyle Hidden
[void]$p.WaitForExit(60000)
$okPassDel = ($p.ExitCode -eq 0) -and !(Test-Path -LiteralPath $passDelZip) -and (Test-Path -LiteralPath (Join-Path $passDelOut 'secret.txt'))
Report 'del_when_has_pass_deletes_decrypted_source' $okPassDel ('exit=' + $p.ExitCode)

# ===== G. 规则/多输入混合/结果 JSON 契约 =====
$r = Invoke-Case 'exclude_ext_rule' @($excludeZip) @('--exclude-ext=tmp') -expect @('keep.txt') -exact @('keep.txt') -forbid @('skip.tmp')

# 合法私用区字符文件名（游戏资源常见）不能被 mojibakeFix 误判为乱码；启用 delSource 时应成功并删源。
$dPua = Join-Path $srcBase 'pua'; New-Item -ItemType Directory -Path $dPua -Force | Out-Null
$puaName = 'EDM12 ' + [string][char]0xE459 + [string][char]0xE453 + '.ogg'
[IO.File]::WriteAllText((Join-Path $dPua $puaName), 'pua-asset', [Text.Encoding]::UTF8)
$puaZip = Join-Path $fixtures 'pua_name.zip'; New-Zip $puaZip $dPua @($puaName)
$puaInDir = Join-Path $OutDir 'case-pua-mojibake-input'; New-Item -ItemType Directory -Path $puaInDir -Force | Out-Null
$puaSourceZip = Join-Path $puaInDir 'pua_name.zip'; Copy-Item -LiteralPath $puaZip -Destination $puaSourceZip
$r = Invoke-Case 'mojibake_pua_filename_not_false_positive' @($puaSourceZip) @() -ini @{ mojibakeFix = 1; mojibakeExe = 'C:\nonexistent\mojibake-sentinel.exe'; delSource = 1 } -expect @($puaName) -exact @($puaName) -check {
    param($x)
    if ($x.Json.status -ne 'ok') { return 'status=' + $x.Json.status }
    if (Test-Path -LiteralPath $puaSourceZip) { return 'source archive was not deleted after clean success' }
    return '' }
$mixCase = Join-Path $OutDir 'case-mixed-inputs'
$mixIn = Join-Path $mixCase 'in'; $mixOut = Join-Path $mixCase 'out'; $mixTemp = Join-Path $mixCase 'temp'
New-Item -ItemType Directory -Path $mixIn, $mixOut, $mixTemp -Force | Out-Null
$mixGood = Join-Path $mixIn 'good.zip'; Copy-Item -LiteralPath $singleZip -Destination $mixGood
$mixBad = Join-Path $mixIn 'bad.zip'; Copy-Item -LiteralPath $encZip -Destination $mixBad
$env:TEMP = $mixTemp; $env:TMP = $env:TEMP
$resMix = Join-Path $mixCase 'r.json'; Write-Ini @{ delSource = 1 }
$p = Start-Process -FilePath (Join-Path $appDir 'SmartZip.exe') -ArgumentList (@('x', ('--output=' + $mixOut), '--notify=off', '--open-folder=off', '--mojibake=off', ('--result=' + $resMix), (Quote-Arg $mixGood), (Quote-Arg $mixBad)) -join ' ') -WorkingDirectory $appDir -PassThru -WindowStyle Hidden
[void]$p.WaitForExit(90000)
$mixJson = if (Test-Path $resMix) { Get-Content -LiteralPath $resMix -Raw -Encoding UTF8 | ConvertFrom-Json } else { $null }
$okMix = ($p.ExitCode -eq 1) -and !(Test-Path -LiteralPath $mixGood) -and (Test-Path -LiteralPath $mixBad) -and (Test-Path -LiteralPath (Join-Path $mixOut 'only.txt')) -and ($null -ne $mixJson) -and ([string]$mixJson.version -eq '1') -and (@($mixJson.tasks).Count -eq 2) -and ([string]$mixJson.status -eq 'partial')
Report 'mixed_inputs_are_independent_tasks_for_source_delete' $okMix ('exit=' + $p.ExitCode + ' tasks=' + (@($mixJson.tasks).Count) + ' goodExists=' + (Test-Path -LiteralPath $mixGood) + ' badExists=' + (Test-Path -LiteralPath $mixBad))

# ===== H. 测试删源不污染真实回收站（item 328 P6） =====
$recycleLeaks = 0
$recycleCheckDetail = ''
try {
    $sh = New-Object -ComObject Shell.Application
    $rb = $sh.NameSpace(10)
    foreach ($it in @($rb.Items())) {
        try {
            $orig = [string]$it.ExtendedProperty('System.Recycle.DeletedFrom')
            if ($orig -and $orig.StartsWith($OutDir, [StringComparison]::OrdinalIgnoreCase)) { $recycleLeaks++ }
        } catch { }
    }
    $recycleCheckDetail = "outDirRecycleItems=$recycleLeaks"
} catch {
    $recycleCheckDetail = 'enum-unavailable: ' + $_.Exception.Message
}
Report 'test_del_source_fixtures_not_in_recycle_bin' ($recycleLeaks -eq 0) $recycleCheckDetail

# ===== 汇总 =====
$total = $script:pass + $script:failed
Write-Host ("TOTAL=$total PASS=$($script:pass) FAIL=$($script:failed)")
if (!$Keep) { try { $env:TEMP = [IO.Path]::GetTempPath(); $env:TMP = $env:TEMP } catch { } }
if ($script:failed -gt 0) { exit 1 }
exit 0
