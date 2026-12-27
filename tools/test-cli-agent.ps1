# 定向无头验证：AI 命令行参考（SmartZip-Agent.md）与新暴露的 plan / list / info、
# 解压/检查 --password、t 结果 checks 字段、关键文档示例与错误退出码。
# 只使用隔离工作区、合成夹具和合成密码，不打开 GUI，不读取真实用户数据。
param(
    [Parameter(Mandatory)][string]$Package,
    [string]$OutDir = ''
)
$ErrorActionPreference = 'Stop'
# 统一隔离 LOCALAPPDATA/TEMP，测试不得写入真实用户预览缓存目录。
. (Join-Path $PSScriptRoot 'isolate-test-env.ps1')
$null = Initialize-TestIsolation -Name 'test-cli-agent'
# 测试夹具删除走永久删除，避免污染真实回收站（产品正常运行时无此变量）。
$env:SMARTZIP_TEST_PERMANENT_DELETE = '1'
$packagePath = (Resolve-Path -LiteralPath $Package).Path
if (!$OutDir) { $OutDir = Join-Path ([IO.Path]::GetTempPath()) ('sz-cli-agent-' + [guid]::NewGuid().ToString('N')) }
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

function New-Workspace([string]$name) {
    $ws = Join-Path $OutDir $name
    New-Item -ItemType Directory -Path $ws -Force | Out-Null
    Copy-Item -LiteralPath (Join-Path $packagePath 'SmartZip.exe') (Join-Path $ws 'SmartZip.exe') -Force
    if (Test-Path -LiteralPath (Join-Path $packagePath '7-zip')) {
        Copy-Item -LiteralPath (Join-Path $packagePath '7-zip') (Join-Path $ws '7-zip') -Recurse -Force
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
function Invoke-Cli($ws, [string[]]$arguments, [int]$timeoutMs = 25000) {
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
    $stdout = $stdoutTask.GetAwaiter().GetResult()
    $stderr = $stderrTask.GetAwaiter().GetResult()
    return [pscustomobject]@{ Code = $process.ExitCode; Out = $stdout; Err = $stderr; TimedOut = $false }
}
function Parse-Json([string]$text) {
    try { return ($text | ConvertFrom-Json) } catch { return $null }
}
function New-FixtureDir([string]$name) {
    $d = Join-Path $OutDir ('fixtures\' + $name)
    New-Item -ItemType Directory -Path $d -Force | Out-Null
    return $d
}
function Make-Files($ws, $dir, [hashtable]$files) {
    foreach ($key in $files.Keys) {
        $path = Join-Path $dir $key
        $parent = Split-Path -Parent $path
        if ($parent -and !(Test-Path -LiteralPath $parent)) { New-Item -ItemType Directory -Path $parent -Force | Out-Null }
        [IO.File]::WriteAllText($path, $files[$key], $enc)
    }
}
function Set-U16([byte[]]$b, [int]$o, [int]$v) { [Array]::Copy([BitConverter]::GetBytes([uint16]$v), 0, $b, $o, 2) }
function Set-U32([byte[]]$b, [int]$o, [long]$v) { [Array]::Copy([BitConverter]::GetBytes([uint32]$v), 0, $b, $o, 4) }
function Set-U64([byte[]]$b, [int]$o, [long]$v) { [Array]::Copy([BitConverter]::GetBytes([uint64]$v), 0, $b, $o, 8) }
function Get-U16([byte[]]$b, [int]$o) { return [int][BitConverter]::ToUInt16($b, $o) }
function Get-U32([byte[]]$b, [int]$o) { return [long][BitConverter]::ToUInt32($b, $o) }
# MP4+尾部 ZIP64（普通 EOCD 字段置满 + ZIP64 EOCD/定位器 + 注释）
function New-Zip64Polyglot([string]$plainZip, [string]$dest, [byte[]]$prefix, [int]$commentLen = 0) {
    $b = [IO.File]::ReadAllBytes($plainZip)
    $eocd = $b.Length - 22
    $total = Get-U16 $b ($eocd + 10); $cdSize = Get-U32 $b ($eocd + 12); $cdOff = Get-U32 $b ($eocd + 16)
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

try {
    # ---------- 1) 文档内容覆盖新命令/选项/无头安全提示 ----------
    $docPath = Join-Path $packagePath 'SmartZip-Agent.md'
    $doc = if (Test-Path -LiteralPath $docPath) { [IO.File]::ReadAllText($docPath, [Text.Encoding]::UTF8) } else { '' }
    $docTokens = @('plan', 'list', 'info', 'detect', 'xto', 'xhere', 'preview', 'xc', 'SmartZip.exe o', '--result', '--password', '--limit',
        'checks', 'listing', '--verify=on', '--encoding=on', '--precheck=on', '--deep=on', 'split', 'embedded',
        '--notify=off', '--open-folder=off', '--mojibake=off', '退出码', 'tasks', 'status')
    $missingTokens = @($docTokens | Where-Object { $doc.IndexOf($_, [StringComparison]::Ordinal) -lt 0 })
    Report 'doc_covers_new_and_key_cli_topics' ($doc.Length -gt 2000 -and $missingTokens.Count -eq 0) (
        "length=$($doc.Length) missing=[" + ($missingTokens -join ',') + "]")

    # ---------- 2) info ----------
    $ws = New-Workspace 'ws-info'
    $infoResult = Join-Path $OutDir 'info-result.json'
    $r = Invoke-Cli $ws @('info', "--result=$infoResult")
    $obj = Parse-Json $r.Out
    $fileObj = if (Test-Path -LiteralPath $infoResult) { Parse-Json ([IO.File]::ReadAllText($infoResult, [Text.Encoding]::UTF8)) } else { $null }
    $infoOk = $r.Code -eq 0 -and $obj -and $fileObj -and $obj.version -match '^4\.15\.\d+$' -and [int]$obj.build -ge 121 -and $obj.resultVersion -eq 1 -and
        $obj.sevenZipExists -eq $true -and $obj.iniExists -eq $true -and $obj.commands -contains 'list' -and $obj.commands -contains 'detect' -and
        $obj.headlessCommands -contains 'plan' -and $obj.headlessCommands -contains 'info' -and $obj.headlessCommands -contains 'detect' -and
        $obj.version -eq $fileObj.version -and $r.Out -notmatch 'vaultPath|SynthPass'
    Report 'info_stdout_json_and_result_file' ([bool]$infoOk) (
        "code=$($r.Code) version=$($obj.version) build=$($obj.build) sevenZip=$($obj.sevenZipVersion) file=$(Test-Path $infoResult) err=[$($r.Err.Trim())]")

    # ---------- 3) plan ----------
    $fx = New-FixtureDir 'plan'
    $fxSrc = Join-Path $fx 'src'
    New-Item -ItemType Directory -Path $fxSrc -Force | Out-Null
    $bytes = New-Object byte[] (512 * 1024)
    [Random]::new(61).NextBytes($bytes)
    [IO.File]::WriteAllBytes((Join-Path $fxSrc 'big.bin'), $bytes)
    & $ws.Sz7 a -tzip -v100k (Join-Path $fx 'split.zip') (Join-Path $fxSrc 'big.bin') | Out-Null
    $vols = @(Get-ChildItem -LiteralPath $fx -Filter 'split.zip.*' | Sort-Object Name)
    $planResult = Join-Path $OutDir 'plan-result.json'
    $volA = Join-Path $fx $vols[0].Name; $volB = Join-Path $fx $vols[1].Name
    $r = Invoke-Cli $ws @('plan', "--result=$planResult", $volA, $volB)
    $plan = Parse-Json $r.Out
    $planFile = if (Test-Path -LiteralPath $planResult) { Parse-Json ([IO.File]::ReadAllText($planResult, [Text.Encoding]::UTF8)) } else { $null }
    $planOk = $r.Code -eq 0 -and $plan -and $planFile -and $plan.selected -eq 2 -and $plan.groups -eq 1 -and
        $plan.expectedTasks -eq 1 -and $plan.blockedGroups -eq 0 -and $plan.items.Count -eq 1 -and
        $plan.items[0].firstExists -eq $true -and $plan.items[0].selectedCount -eq 2 -and $plan.items[0].volumeCount -ge 2 -and
        $plan.items[0].kind -eq 'numeric' -and $plan.items[0].missing.Count -eq 0 -and $plan.groups -eq $planFile.groups
    $rMissing = Invoke-Cli $ws @('plan', (Join-Path $OutDir 'no-such-file.zip'))
    $rBadOpt = Invoke-Cli $ws @('plan', '--bad=1', $volA)
    $rExists = Invoke-Cli $ws @('plan', "--result=$planResult", $volA)
    $planErrorsOk = $rMissing.Code -eq 2 -and $rMissing.Err.Contains('输入路径不存在') -and
        $rBadOpt.Code -eq 2 -and $rBadOpt.Err.Contains('无效的命令参数') -and
        $rExists.Code -eq 2 -and $rExists.Err.Contains('--result')
    Report 'plan_volumes_result_and_errors' ([bool]($planOk -and $planErrorsOk)) (
        "code=$($r.Code) selected=$($plan.selected) groups=$($plan.groups) vols=$($plan.items[0].volumeCount) " +
        "missingExit=$($rMissing.Code) missingErr=[$($rMissing.Err.Trim())] badOpt=$($rBadOpt.Code) exists=$($rExists.Code)")

    # ---------- 4) list: 普通包 / limit / 复合 ZIP / 错误 ----------
    $fx = New-FixtureDir 'list'
    $fxSrc = Join-Path $fx 'src'
    Make-Files $ws $fxSrc @{ 'docs\a.txt' = 'alpha-61'; 'docs\b.txt' = 'beta-61' }
    & $ws.Sz7 a -tzip (Join-Path $fx 'plain.zip') (Join-Path $fxSrc 'docs') | Out-Null
    $listResult = Join-Path $OutDir 'list-result.json'
    $r = Invoke-Cli $ws @('list', "--result=$listResult", (Join-Path $fx 'plain.zip'))
    $list = Parse-Json $r.Out
    $listFile = if (Test-Path -LiteralPath $listResult) { Parse-Json ([IO.File]::ReadAllText($listResult, [Text.Encoding]::UTF8)) } else { $null }
    $e0 = $list.tasks[0].listing.entries[0]
    $listOk = $r.Code -eq 0 -and $list -and $listFile -and $list.command -eq 'list' -and $list.status -eq 'ok' -and
        $list.tasks.Count -eq 1 -and $list.tasks[0].listing.readable -eq $true -and $list.tasks[0].listing.encrypted -eq $false -and
        $list.tasks[0].listing.files -eq 2 -and $list.tasks[0].listing.folders -ge 1 -and
        $list.tasks[0].listing.returnedEntries -eq $list.tasks[0].listing.totalEntries -and
        $list.tasks[0].listing.truncated -eq $false -and $listFile.tasks[0].listing.totalEntries -eq $list.tasks[0].listing.totalEntries -and
        ($e0.PSObject.Properties.Name -contains 'path') -and ($e0.PSObject.Properties.Name -contains 'folder') -and
        ($e0.PSObject.Properties.Name -contains 'size') -and ($e0.PSObject.Properties.Name -contains 'time') -and
        ($e0.PSObject.Properties.Name -contains 'encrypted')
    $rLimit = Invoke-Cli $ws @('list', '--limit=1', (Join-Path $fx 'plain.zip'))
    $limit = Parse-Json $rLimit.Out
    $limitOk = $rLimit.Code -eq 0 -and $limit.tasks[0].listing.returnedEntries -eq 1 -and $limit.tasks[0].listing.entries.Count -eq 1 -and
        $limit.tasks[0].listing.truncated -eq $true -and $limit.tasks[0].listing.totalEntries -eq $list.tasks[0].listing.totalEntries
    # MP4+ZIP 复合文件：复用预览尾部目录解析
    $poly = Join-Path $fx 'poly.bin'
    $prefix = New-Object byte[] 4096
    [Random]::new(62).NextBytes($prefix)
    $zipBytes = [IO.File]::ReadAllBytes((Join-Path $fx 'plain.zip'))
    $polyStream = [IO.File]::Open($poly, [IO.FileMode]::Create)
    try { $polyStream.Write($prefix, 0, $prefix.Length); $polyStream.Write($zipBytes, 0, $zipBytes.Length) } finally { $polyStream.Dispose() }
    $rPoly = Invoke-Cli $ws @('list', $poly)
    $polyObj = Parse-Json $rPoly.Out
    $polyOk = $rPoly.Code -eq 0 -and $polyObj.status -eq 'ok' -and $polyObj.tasks[0].listing.readable -eq $true -and
        $polyObj.tasks[0].listing.files -eq 2
    # MP4+尾部 ZIP64（普通 EOCD 字段置满 + 注释）：list 必须与 detect/x 一致可读
    $z64Prefix = New-Object byte[] (64 * 1024)
    [Random]::new(64).NextBytes($z64Prefix)
    [Array]::Copy([byte[]](0, 0, 0, 0x18, 0x66, 0x74, 0x79, 0x70, 0x69, 0x73, 0x6F, 0x6D), 0, $z64Prefix, 0, 12)
    $poly64Path = Join-Path $fx 'poly64.zip'
    $z64Info = New-Zip64Polyglot (Join-Path $fx 'plain.zip') $poly64Path $z64Prefix 19
    $rPoly64 = Invoke-Cli $ws @('list', '--limit=1', $poly64Path)
    $poly64Obj = Parse-Json $rPoly64.Out
    $poly64Ok = $rPoly64.Code -eq 0 -and $poly64Obj.status -eq 'ok' -and
        $poly64Obj.tasks[0].listing.readable -eq $true -and $poly64Obj.tasks[0].listing.incomplete -eq $false -and
        $poly64Obj.tasks[0].listing.files -eq 2 -and $poly64Obj.tasks[0].listing.totalEntries -eq 3 -and
        $poly64Obj.tasks[0].listing.returnedEntries -eq 1 -and $poly64Obj.tasks[0].listing.truncated -eq $true
    $rBadLimit = Invoke-Cli $ws @('list', '--limit=abc', (Join-Path $fx 'plain.zip'))
    $rMissingList = Invoke-Cli $ws @('list', (Join-Path $OutDir 'no-such.zip'))
    $listErrorsOk = $rBadLimit.Code -eq 2 -and $rBadLimit.Err.Contains('--limit') -and
        $rMissingList.Code -eq 2 -and $rMissingList.Err.Contains('输入路径不存在')
    Report 'list_plain_limit_polyglot_errors' ([bool]($listOk -and $limitOk -and $polyOk -and $poly64Ok -and $listErrorsOk)) (
        "code=$($r.Code) entries=$($list.tasks[0].listing.totalEntries) files=$($list.tasks[0].listing.files) folders=$($list.tasks[0].listing.folders) " +
        "limitOk=$limitOk polyOk=$polyOk poly64Ok=$poly64Ok badLimit=$($rBadLimit.Code) missing=$($rMissingList.Code)")

    # ---------- 5) list 加密包：无密码/错密码/右密码（全新工作区避免 lastPass 干扰） ----------
    $fx = New-FixtureDir 'enc'
    Make-Files $ws $fx @{ 'secret.txt' = 'top-secret-cli-61' }
    & $ws.Sz7 a -t7z -mhe=on "-p$synthPass" (Join-Path $fx 'secret.7z') (Join-Path $fx 'secret.txt') | Out-Null
    $wsEnc = New-Workspace 'ws-enc-list'
    $rNo = Invoke-Cli $wsEnc @('list', (Join-Path $fx 'secret.7z'))
    $noObj = Parse-Json $rNo.Out
    $rWrong = Invoke-Cli $wsEnc @('list', '--password=WrongPass61', (Join-Path $fx 'secret.7z'))
    $wrongObj = Parse-Json $rWrong.Out
    $rRight = Invoke-Cli $wsEnc @('list', "--password=$synthPass", (Join-Path $fx 'secret.7z'))
    $rightObj = Parse-Json $rRight.Out
    $encListOk = $rNo.Code -eq 1 -and $noObj.status -eq 'failed' -and $noObj.tasks[0].errors[0].message -match '加密|密码' -and
        $rWrong.Code -eq 1 -and $wrongObj.status -eq 'failed' -and $rRight.Code -eq 0 -and $rightObj.status -eq 'ok' -and
        $rightObj.tasks[0].listing.encrypted -eq $true -and $rightObj.tasks[0].listing.entries[0].path -eq 'secret.txt'
    Report 'list_encrypted_needs_password' ([bool]$encListOk) (
        "noPw=$($rNo.Code)/$($noObj.tasks[0].errors[0].message) wrongPw=$($rWrong.Code) rightPw=$($rRight.Code)/$($rightObj.status)")

    # ---------- 6) t 检查：checks 字段、--password、缺卷 ----------
    $wsCheck = New-Workspace 'ws-check'
    Make-Files $wsCheck $fx @{ 'good.txt' = 'good-check-61' }
    & $wsCheck.Sz7 a -tzip (Join-Path $fx 'good.zip') (Join-Path $fx 'good.txt') | Out-Null
    $checkPlain = Join-Path $OutDir 'check-plain.json'
    $r = Invoke-Cli $wsCheck @('t', '--notify=off', "--result=$checkPlain", (Join-Path $fx 'good.zip'))
    $tPlain = Parse-Json ([IO.File]::ReadAllText($checkPlain, [Text.Encoding]::UTF8))
    $plainCheckOk = $r.Code -eq 0 -and $tPlain.status -eq 'ok' -and $tPlain.tasks[0].checks.Count -eq 1 -and
        $tPlain.tasks[0].checks[0].ok -eq $true -and $tPlain.tasks[0].checks[0].volumes -eq 1 -and
        $tPlain.tasks[0].checks[0].size -gt 0 -and $tPlain.tasks[0].checks[0].name -eq 'good.zip' -and
        ($tPlain.tasks[0].checks[0].PSObject.Properties.Name -contains 'warning')
    $checkEnc = Join-Path $OutDir 'check-enc.json'
    $rNo = Invoke-Cli $wsCheck @('t', '--notify=off', "--result=$checkEnc", (Join-Path $fx 'secret.7z'))
    $tNo = Parse-Json ([IO.File]::ReadAllText($checkEnc, [Text.Encoding]::UTF8))
    $checkEnc2 = Join-Path $OutDir 'check-enc2.json'
    $rWrong = Invoke-Cli $wsCheck @('t', '--notify=off', '--password=WrongPass61', "--result=$checkEnc2", (Join-Path $fx 'secret.7z'))
    $tWrong = Parse-Json ([IO.File]::ReadAllText($checkEnc2, [Text.Encoding]::UTF8))
    $checkEnc3 = Join-Path $OutDir 'check-enc3.json'
    $rRight = Invoke-Cli $wsCheck @('t', '--notify=off', "--password=$synthPass", "--result=$checkEnc3", (Join-Path $fx 'secret.7z'))
    $tRight = Parse-Json ([IO.File]::ReadAllText($checkEnc3, [Text.Encoding]::UTF8))
    # 缺卷检查：只复制第一分卷到单独目录
    $fxSplit = New-FixtureDir 'split'
    $splitSrc = Join-Path $fxSplit 'src'
    New-Item -ItemType Directory -Path $splitSrc -Force | Out-Null
    $bigBytes = New-Object byte[] (512 * 1024)
    [Random]::new(63).NextBytes($bigBytes)
    [IO.File]::WriteAllBytes((Join-Path $splitSrc 'part.bin'), $bigBytes)
    & $wsCheck.Sz7 a -tzip -v100k (Join-Path $fxSplit 'multi.zip') (Join-Path $splitSrc 'part.bin') | Out-Null
    $splitOnly = Join-Path $fxSplit 'only-first'
    New-Item -ItemType Directory -Path $splitOnly -Force | Out-Null
    $firstVol = @(Get-ChildItem -LiteralPath $fxSplit -Filter 'multi.zip.*' | Sort-Object Name)[0]
    Copy-Item -LiteralPath $firstVol.FullName -Destination $splitOnly -Force
    $checkMissing = Join-Path $OutDir 'check-missing.json'
    $rMissing = Invoke-Cli $wsCheck @('t', '--notify=off', "--result=$checkMissing", (Join-Path $splitOnly $firstVol.Name))
    $tMissing = Parse-Json ([IO.File]::ReadAllText($checkMissing, [Text.Encoding]::UTF8))
    $checkOk = $plainCheckOk -and
        $rNo.Code -eq 1 -and $tNo.status -eq 'failed' -and $tNo.tasks[0].checks[0].ok -eq $false -and $tNo.tasks[0].checks[0].reason.Length -gt 0 -and
        $rWrong.Code -eq 1 -and $tWrong.tasks[0].checks[0].ok -eq $false -and
        $rRight.Code -eq 0 -and $tRight.status -eq 'ok' -and $tRight.tasks[0].checks[0].ok -eq $true -and $tRight.tasks[0].checks[0].volumes -eq 1 -and
        $rMissing.Code -eq 1 -and $tMissing.status -eq 'failed' -and $tMissing.tasks[0].checks[0].ok -eq $false -and
        $tMissing.tasks[0].checks[0].reason -match '缺少分卷|不完整|截断'
    Report 'check_checks_json_password_and_missing_volume' ([bool]$checkOk) (
        "plain=$($r.Code)/$($tPlain.tasks[0].checks[0].ok) noPw=$($rNo.Code)/$($tNo.tasks[0].checks[0].reason) " +
        "wrongPw=$($rWrong.Code) rightPw=$($rRight.Code)/$($tRight.tasks[0].checks[0].ok) missingVol=$($rMissing.Code)/$($tMissing.tasks[0].checks[0].reason)")

    # ---------- 7) x --password / xhere / 文档串行示例 ----------
    $wsX = New-Workspace 'ws-x'
    $xOut = Join-Path $OutDir 'x-enc-out'
    New-Item -ItemType Directory -Path $xOut -Force | Out-Null
    $xWrongOut = Join-Path $OutDir 'x-wrong-out'
    New-Item -ItemType Directory -Path $xWrongOut -Force | Out-Null
    $xWrongRes = Join-Path $OutDir 'x-wrong.json'
    $rWrong = Invoke-Cli $wsX @('x', '--notify=off', '--open-folder=off', '--mojibake=off', '--password=WrongPass61',
        "--output=$xWrongOut", '--layout=direct', "--result=$xWrongRes", (Join-Path $fx 'secret.7z'))
    $xWrongObj = Parse-Json ([IO.File]::ReadAllText($xWrongRes, [Text.Encoding]::UTF8))
    $rRight = Invoke-Cli $wsX @('x', '--notify=off', '--open-folder=off', '--mojibake=off', "--password=$synthPass",
        "--output=$xOut", '--layout=direct', ("--result=" + (Join-Path $OutDir 'x-right.json')), (Join-Path $fx 'secret.7z'))
    $xRightObj = Parse-Json ([IO.File]::ReadAllText((Join-Path $OutDir 'x-right.json'), [Text.Encoding]::UTF8))
    $xOutFile = Join-Path $xOut 'secret.txt'
    $xPasswordOk = $rWrong.Code -eq 1 -and $xWrongObj.status -eq 'failed' -and $xWrongObj.tasks[0].errors.Count -ge 1 -and
        !(Test-Path (Join-Path $xWrongOut 'secret.txt')) -and
        $rRight.Code -eq 0 -and $xRightObj.status -eq 'ok' -and (Test-Path -LiteralPath $xOutFile) -and
        ((Get-Content -LiteralPath $xOutFile -Raw) -eq 'top-secret-cli-61') -and
        ($xRightObj.tasks[0].outputs -contains $xOutFile)
    # 任务参数存档不包含 --password
    $logText = if (Test-Path (Join-Path $wsX.Dir 'SmartZip.log')) { [IO.File]::ReadAllText((Join-Path $wsX.Dir 'SmartZip.log'), [Text.Encoding]::UTF8) } else { '' }
    $argPrivacyOk = $logText -notmatch '--password='
    # xhere：解压到原包旁边（direct），全程无头
    $fxHere = New-FixtureDir 'xhere'
    $hereSrc = Join-Path $fxHere 'src'
    Make-Files $wsX $hereSrc @{ 'here.txt' = 'xhere-61' }
    & $wsX.Sz7 a -tzip (Join-Path $fxHere 'here.zip') (Join-Path $hereSrc 'here.txt') | Out-Null
    $hereResult = Join-Path $OutDir 'xhere.json'
    $rHere = Invoke-Cli $wsX @('xhere', '--notify=off', '--open-folder=off', '--mojibake=off', "--result=$hereResult", (Join-Path $fxHere 'here.zip'))
    $hereObj = Parse-Json ([IO.File]::ReadAllText($hereResult, [Text.Encoding]::UTF8))
    $hereOk = $rHere.Code -eq 0 -and (Test-Path -LiteralPath (Join-Path $fxHere 'here.txt')) -and $hereObj.status -eq 'ok'
    # 文档串行示例：解压 -> copy -> 重新打包
    $fxPipe = New-FixtureDir 'pipeline'
    $pipeSrc = Join-Path $fxPipe 'src'
    $pipeInput = Join-Path $fxPipe 'input'
    $pipeArchive = Join-Path $fxPipe 'archive'
    $pipeBackup = Join-Path $fxPipe 'backup'
    New-Item -ItemType Directory -Path $pipeInput, $pipeArchive -Force | Out-Null
    Make-Files $wsX $pipeSrc @{ 'pipe.txt' = 'pipeline-61' }
    & $wsX.Sz7 a -tzip (Join-Path $pipeInput 'sample.zip') (Join-Path $pipeSrc 'pipe.txt') | Out-Null
    $pipeX = Join-Path $OutDir 'pipe-x.json'
    $rX = Invoke-Cli $wsX @('x', '--output=source', '--layout=archive-name', '--copy-to=off', '--source=keep',
        '--notify=off', '--open-folder=off', '--mojibake=off', "--result=$pipeX", (Join-Path $pipeInput 'sample.zip'))
    $pipeXObj = Parse-Json ([IO.File]::ReadAllText($pipeX, [Text.Encoding]::UTF8))
    $extracted = @($pipeXObj.tasks[0].outputs)
    $pipeCopy = Join-Path $OutDir 'pipe-copy.json'
    $rCopy = Invoke-Cli $wsX (@('copy', "--to=$pipeBackup", "--result=$pipeCopy") + $extracted)
    $pipeCopyObj = Parse-Json ([IO.File]::ReadAllText($pipeCopy, [Text.Encoding]::UTF8))
    $copied = @($pipeCopyObj.tasks[0].outputs)
    $pipeA = Join-Path $OutDir 'pipe-a.json'
    $rA = Invoke-Cli $wsX (@('a', '--format=zip', "--output=$pipeArchive", '--name=delivery', "--result=$pipeA") + $copied)
    $pipeAObj = Parse-Json ([IO.File]::ReadAllText($pipeA, [Text.Encoding]::UTF8))
    $packed = @($pipeAObj.tasks[0].outputs)
    $pipeOk = $rX.Code -eq 0 -and $extracted.Count -ge 1 -and (Test-Path -LiteralPath $extracted[0]) -and
        $rCopy.Code -eq 0 -and $copied.Count -ge 1 -and (Test-Path -LiteralPath $copied[0]) -and
        $rA.Code -eq 0 -and $packed.Count -eq 1 -and (Test-Path -LiteralPath $packed[0])
    Report 'extract_password_xhere_and_result_pipeline' ([bool]($xPasswordOk -and $argPrivacyOk -and $hereOk -and $pipeOk)) (
        "xWrong=$($rWrong.Code) xRight=$($rRight.Code) passwordArgLeaked=$(!$argPrivacyOk) xhere=$hereOk pipeline=$pipeOk")

    # P5：MP4+ZIP64 复合包默认 x 与 --as-ext=zip 行为一致（都提取内嵌 ZIP64）
    $asDefOut = Join-Path $OutDir 'x-as-ext-default'; $asExtOut = Join-Path $OutDir 'x-as-ext-zip'
    $null = New-Item -ItemType Directory -Path $asDefOut, $asExtOut -Force
    $asDefRes = Join-Path $OutDir 'x-as-ext-default.json'; $asExtRes = Join-Path $OutDir 'x-as-ext-zip.json'
    $rAsDef = Invoke-Cli $wsX @('x', '--layout=direct', '--notify=off', '--open-folder=off', '--mojibake=off',
        ('--output=' + $asDefOut), ('--result=' + $asDefRes), $poly64Path)
    $rAsExt = Invoke-Cli $wsX @('x', '--as-ext=zip', '--layout=direct', '--notify=off', '--open-folder=off', '--mojibake=off',
        ('--output=' + $asExtOut), ('--result=' + $asExtRes), $poly64Path)
    $asDefObj = if (Test-Path $asDefRes) { Parse-Json ([IO.File]::ReadAllText($asDefRes, [Text.Encoding]::UTF8)) } else { $null }
    $asExtObj = if (Test-Path $asExtRes) { Parse-Json ([IO.File]::ReadAllText($asExtRes, [Text.Encoding]::UTF8)) } else { $null }
    $asExtOk = $rAsDef.Code -eq 0 -and $asDefObj -and $asDefObj.status -eq 'ok' -and
        $rAsExt.Code -eq 0 -and $asExtObj -and $asExtObj.status -eq 'ok' -and
        (Test-Path -LiteralPath (Join-Path $asDefOut 'docs\a.txt')) -and
        (Test-Path -LiteralPath (Join-Path $asExtOut 'docs\a.txt')) -and
        ([IO.File]::ReadAllText((Join-Path $asDefOut 'docs\b.txt')) -eq [IO.File]::ReadAllText((Join-Path $asExtOut 'docs\b.txt')))
    Report 'extract_as_ext_matches_default_for_mp4_zip64' ([bool]$asExtOk) (
        "default=$($rAsDef.Code)/$($asDefObj.status) asExt=$($rAsExt.Code)/$($asExtObj.status) defFile=$(Test-Path (Join-Path $asDefOut 'docs\a.txt')) extFile=$(Test-Path (Join-Path $asExtOut 'docs\a.txt'))")

    # ---------- 8) 参数/输入错误退出码 ----------
    $xMissingResult = Join-Path $OutDir 'x-missing.json'
    $rXMissing = Invoke-Cli $wsX @('x', '--notify=off', "--result=$xMissingResult", (Join-Path $OutDir 'no-such.zip'))
    $rTBad = Invoke-Cli $wsX @('t', '--bad=1', (Join-Path $fx 'good.zip'))
    $rInfoBad = Invoke-Cli $wsX @('info', 'extra')
    $rInfoExists = Invoke-Cli $wsX @('info', "--result=$infoResult")
    $errorsOk = $rXMissing.Code -eq 2 -and $rXMissing.Err.Contains('输入路径不存在') -and
        $rTBad.Code -eq 2 -and $rTBad.Err.Contains('无效的命令参数') -and
        $rInfoBad.Code -eq 2 -and $rInfoBad.Err.Length -gt 0 -and
        $rInfoExists.Code -eq 2 -and $rInfoExists.Err.Contains('--result')
    Report 'argument_and_input_error_exit_codes' ([bool]$errorsOk) (
        "xMissing=$($rXMissing.Code)/[$($rXMissing.Err.Trim())] tBad=$($rTBad.Code)/[$($rTBad.Err.Trim())] " +
        "infoBad=$($rInfoBad.Code)/[$($rInfoBad.Err.Trim())] infoExists=$($rInfoExists.Code)/[$($rInfoExists.Err.Trim())]")

    # ---------- 9) 全程无残留 GUI/后台进程 ----------
    Start-Sleep -Milliseconds 400
    $left = @(Get-Process SmartZip, SmartZip.Settings -ErrorAction SilentlyContinue | Where-Object {
        try { $_.Path -and $_.Path.StartsWith($OutDir, [StringComparison]::OrdinalIgnoreCase) } catch { $false }
    })
    $winTitles = @($left | ForEach-Object { $_.MainWindowTitle } | Where-Object { $_ })
    Report 'no_gui_windows_or_processes_left' ($left.Count -eq 0 -and $winTitles.Count -eq 0) (
        "leftProcesses=$($left.Count) titles=[" + ($winTitles -join ',') + "]")
} catch {
    Report 'unexpected_error' $false $_.Exception.ToString()
} finally {
    Get-Process SmartZip, SmartZip.Settings -ErrorAction SilentlyContinue | Where-Object {
        try { $_.Path -and $_.Path.StartsWith($OutDir, [StringComparison]::OrdinalIgnoreCase) } catch { $false }
    } | ForEach-Object { try { $_.Kill() } catch { } }
    $resultPath = Join-Path $OutDir 'cli-agent-test.log'
    [IO.File]::WriteAllText($resultPath, (($logLines -join "`r`n") + "`r`n"), (New-Object System.Text.UTF8Encoding($true)))
}
if ($script:failed -gt 0) { exit 1 }
exit 0
