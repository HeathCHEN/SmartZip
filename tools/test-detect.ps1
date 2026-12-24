# 定向无头验证（item 305）：统一检测模块 ArchiveDetect + 公共 detect 命令，
# 以及原有解压/嵌套/分卷不齐即停/检查/列目录/预检流程回归。
# 仅使用隔离工作区、合成夹具和合成密码；不打开 GUI、不读取真实用户数据。
param(
    [Parameter(Mandatory)][string]$Package,
    [string]$OutDir = ''
)
$ErrorActionPreference = 'Stop'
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

    # ---------- 1) 文档覆盖 ----------
    $docPath = Join-Path $packagePath 'SmartZip-Agent.md'
    $doc = if (Test-Path -LiteralPath $docPath) { [IO.File]::ReadAllText($docPath, [Text.Encoding]::UTF8) } else { '' }
    $docTokens = @('4.15-candidate69', 'SmartZip.exe detect', '--verify=on', '--encoding=on', '--precheck=on', '--precheck-dir=',
        '--deep=on', 'expectedVolumes', 'skipped-volume', 'extensionMismatch', 'items[]', 'nested.entries', 'verify', 'encoding', 'precheck')
    $missingDoc = @($docTokens | Where-Object { $doc.IndexOf($_, [StringComparison]::Ordinal) -lt 0 })
    Report 'doc_covers_detect_command_and_schema' ($doc.Length -gt 10000 -and $missingDoc.Count -eq 0) (
        "length=$($doc.Length) missing=[" + ($missingDoc -join ',') + "]")

    # ---------- 2) info 命令 ----------
    $r = Invoke-Cli $ws @('info')
    $info = Parse-Json $r.Out
    $infoOk = $r.Code -eq 0 -and $info -and $info.build -eq 117 -and $info.commands -contains 'detect' -and $info.headlessCommands -contains 'detect'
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
