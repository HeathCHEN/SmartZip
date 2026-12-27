# 无头定向回归：开启密码库保护时，用过密码的解压任务写密封（r2）「上次实际结果」缓存。
# 只使用隔离 LOCALAPPDATA/TEMP、合成密码库/合成加密包/合成主密码；不读取真实密码库、真实压缩包或真实 PreviewCache。
param(
    [Parameter(Mandatory)][string]$Package,
    [string]$OutDir = '',
    [string]$AutoHotkey = ''
)
$ErrorActionPreference = 'Stop'
if (!$AutoHotkey) { $AutoHotkey = Join-Path $PSScriptRoot 'AutoHotkey64.exe' }
# 记录真实用户 PreviewCache 文件数（只计数，不读内容），测试结束核对未被触碰。
$realLocalBefore = $env:LOCALAPPDATA
$realCacheDir = if ($realLocalBefore) { Join-Path $realLocalBefore 'SmartZip\PreviewCache' } else { '' }
$realCacheBefore = if ($realCacheDir -and (Test-Path -LiteralPath $realCacheDir)) { @(Get-ChildItem -LiteralPath $realCacheDir -File -ErrorAction SilentlyContinue).Count } else { 0 }
# 统一隔离 LOCALAPPDATA/TEMP，测试不得写入真实用户预览缓存目录。
. (Join-Path $PSScriptRoot 'isolate-test-env.ps1')
$null = Initialize-TestIsolation -Name 'test-result-cache-vault'
$env:SMARTZIP_TEST_PERMANENT_DELETE = '1'
$packagePath = (Resolve-Path -LiteralPath $Package).Path
if (!$OutDir) { $OutDir = Join-Path ([IO.Path]::GetTempPath()) ('sz-result-cache-vault-' + [guid]::NewGuid().ToString('N')) }
$OutDir = [IO.Path]::GetFullPath($OutDir)
if (Test-Path -LiteralPath $OutDir) { Remove-Item -LiteralPath $OutDir -Recurse -Force }
New-Item -ItemType Directory -Path $OutDir -Force | Out-Null
if (!(Test-Path -LiteralPath $AutoHotkey)) { throw "找不到 AutoHotkey: $AutoHotkey" }

$script:failed = 0
$logLines = New-Object System.Collections.Generic.List[string]
function Log([string]$m) { $logLines.Add($m); [Console]::Out.WriteLine($m) }
function Report([string]$name, [bool]$ok, [string]$detail = '') {
    $tag = if ($ok) { 'PASS' } else { 'FAIL' }
    if (!$ok) { $script:failed++ }
    Log ("CASE|$name|$tag|$detail")
}
function Quote-Arg([string]$v) {
    if ($v -match '[\s"]' -or $v -eq '') { return '"' + ($v -replace '"', '\"') + '"' }
    return $v
}
function Invoke-Proc([string]$file, [string[]]$arguments, [string]$workDir, [int]$timeoutMs = 60000) {
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $file
    $psi.WorkingDirectory = $workDir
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
    $out = ''
    $err = ''
    try { $out = $outTask.GetAwaiter().GetResult() } catch { }
    try { $err = $errTask.GetAwaiter().GetResult() } catch { }
    return [pscustomobject]@{ Code = $p.ExitCode; Out = $out; Err = $err }
}
function Invoke-Ahk([string[]]$ahkArgs, [int]$timeoutMs = 60000) {
    $argsList = @('/ErrorStdOut', (Join-Path $PSScriptRoot 'test-result-cache-vault.ahk')) + $ahkArgs
    $r = Invoke-Proc $AutoHotkey $argsList $PSScriptRoot $timeoutMs
    return $r
}
function Invoke-AhkCases([string[]]$ahkArgs, [string]$label) {
    $r = Invoke-Ahk $ahkArgs 90000
    $caseCount = 0
    foreach ($line in (($r.Out + "`n" + $r.Err) -split "`r?`n")) {
        if ($line -match '^CASE\|') {
            $caseCount++
            Log $line
            if ($line -match '^CASE\|[^|]+\|FAIL\|') { $script:failed++ }
        } elseif ($line -match '^ERROR\|') {
            Log ("CASE|" + $label + "_helper_error|FAIL|" + ($line -replace '^ERROR\|', ''))
            $script:failed++
        }
    }
    if ($r.Code -ne 0 -and $caseCount -eq 0) {
        Report ($label + '_helper_exit') $false ("exit=$($r.Code) out=[$($r.Out.Trim())] err=[$($r.Err.Trim())]")
    }
    return $r
}
function Write-Utf8([string]$path, [string]$text) {
    [IO.File]::WriteAllText($path, $text, (New-Object System.Text.UTF8Encoding($false)))
}
function New-Workspace([string]$name, [string]$vaultFile, [int]$previewCache = 1) {
    $ws = Join-Path $OutDir ('ws-' + $name)
    New-Item -ItemType Directory -Path $ws -Force | Out-Null
    Copy-Item -LiteralPath (Join-Path $packagePath 'SmartZip.exe') (Join-Path $ws 'SmartZip.exe') -Force
    Copy-Item -LiteralPath (Join-Path $packagePath '7-zip') (Join-Path $ws '7-zip') -Recurse -Force
    $lines = @(
        '[set]',
        ('zipDir=' + (Join-Path $ws '7-zip')),
        'autoUpdate=0', 'resultNotify=0', 'openFolderAfter=0', 'mojibakeFix=0',
        'winrarFallback=0', 'bsdtarFallback=0', 'extractPrecheck=0', 'extractToSameNameFolder=0',
        'delSource=0', 'delWhenHasPass=0', 'autoAddPass=0', 'passDictFile=', 'vaultPath=',
        'copyTo=0', 'copyToDir=', 'targetDir=', 'watchEnabled=0', 'logLevel=0', 'cmdLog=0',
        'embeddedAuto=1', 'partSkip=1',
        ('previewCache=' + $previewCache),
        'previewCacheMaxFiles=200', 'previewCacheMaxMB=200', 'previewCacheMaxDays=30'
    )
    $text = ($lines -join "`r`n") + "`r`n"
    if ($vaultFile) {
        $text += "`r`n" + [IO.File]::ReadAllText($vaultFile, [Text.Encoding]::UTF8)
    }
    Write-Utf8 (Join-Path $ws 'SmartZip.ini') $text
    return $ws
}
function Use-IsolatedLocal([string]$name) {
    $local = Join-Path $OutDir ('la-' + $name)
    if (Test-Path -LiteralPath $local) { Remove-Item -LiteralPath $local -Recurse -Force }
    New-Item -ItemType Directory -Path $local -Force | Out-Null
    $env:LOCALAPPDATA = $local
    return $local
}
function Get-CacheFiles([string]$local) {
    $dir = Join-Path $local 'SmartZip\PreviewCache'
    if (!(Test-Path -LiteralPath $dir)) { return @() }
    return @(Get-ChildItem -LiteralPath $dir -File -Filter 'preview_*.cache' -ErrorAction SilentlyContinue | Sort-Object Name)
}
function Find-Bytes([byte[]]$haystack, [byte[]]$needle) {
    if ($needle.Length -eq 0 -or $haystack.Length -lt $needle.Length) { return $false }
    $limit = $haystack.Length - $needle.Length
    $first = $needle[0]
    for ($i = 0; $i -le $limit; $i++) {
        if ($haystack[$i] -ne $first) { continue }
        $match = $true
        for ($j = 1; $j -lt $needle.Length; $j++) {
            if ($haystack[$i + $j] -ne $needle[$j]) { $match = $false; break }
        }
        if ($match) { return $true }
    }
    return $false
}
function Scan-Plaintext([string]$local, [string[]]$tokens) {
    $files = Get-CacheFiles $local
    $hits = @()
    $scanned = 0
    foreach ($f in $files) {
        $bytes = [IO.File]::ReadAllBytes($f.FullName)
        $scanned++
        foreach ($tok in $tokens) {
            $u8 = [Text.Encoding]::UTF8.GetBytes($tok)
            $u16 = [Text.Encoding]::Unicode.GetBytes($tok)
            if ((Find-Bytes $bytes $u8) -or (Find-Bytes $bytes $u16)) { $hits += ($f.Name + ':' + $tok) }
        }
    }
    return [pscustomobject]@{ Scanned = $scanned; Hits = $hits; Files = $files }
}

$oldLocal = $env:LOCALAPPDATA
$oldTemp = $env:TEMP
$oldTmp = $env:TMP
$vaultFiles = New-Object System.Collections.Generic.List[string]
try {
    $work = Join-Path $OutDir 'work'
    New-Item -ItemType Directory -Path $work -Force | Out-Null
    $env:TEMP = Join-Path $OutDir 'temp'
    $env:TMP = $env:TEMP
    New-Item -ItemType Directory -Path $env:TEMP -Force | Out-Null

    # 合成加密包（7z AES + 加密头）与合成密码库（仅测试用合成密码）
    $archivePassword = 'ArchivePass51!'
    $master = 'VaultMaster51!'
    $wrongMaster = 'WrongMaster51!'
    $secretFileToken = 'SZVAULTCACHE_SECRET_FILE_417a.txt'
    $secretDirToken = 'SZVAULTCACHE_SECRET_DIR_51'
    $archiveToken = 'SZVAULTCACHE_ARCHIVE_417a'
    $fx = Join-Path $OutDir 'fixtures'
    $srcRoot = Join-Path $fx 'src'
    $secretDir = Join-Path $srcRoot $secretDirToken
    New-Item -ItemType Directory -Path $secretDir -Force | Out-Null
    Write-Utf8 (Join-Path $secretDir $secretFileToken) "synthetic-secret-content-51`n"
    Write-Utf8 (Join-Path $secretDir 'second-entry-51.txt') "second`n"
    $archive = Join-Path $fx ($archiveToken + '.7z')
    $seven = Join-Path $packagePath '7-zip\7z.exe'
    Push-Location $srcRoot
    try {
        & $seven a -t7z -mhe=on ('-p' + $archivePassword) $archive $secretDirToken | Out-Null
        if ($LASTEXITCODE -ne 0) { throw "无法创建合成加密包 (exit $LASTEXITCODE)" }
    } finally { Pop-Location }
    if (!(Test-Path -LiteralPath $archive)) { throw '缺少合成加密包' }

    $vaultFile = Join-Path $fx 'vault-protected.section'
    $vaultFiles.Add($vaultFile)
    $mk = Invoke-Ahk @('make-vault', $vaultFile, $master, 'restart', $archivePassword)
    if ($mk.Code -ne 0) { throw ("生成合成密码库失败: " + $mk.Out + $mk.Err) }
    $plainVaultFile = Join-Path $fx 'vault-plain.section'
    $plainVault = "[password]`r`n1=$archivePassword`r`n[passwordSort]`r`n1=1`r`n[temp]`r`nlastPass=$archivePassword`r`n"
    Write-Utf8 $plainVaultFile $plainVault

    # ---------- 1) 开启保护 + 密码库命中解压 -> r2 密封缓存 ----------
    $localA = Use-IsolatedLocal 'protected'
    $wsA = New-Workspace 'protected' $vaultFile 1
    $rem = Invoke-Ahk @('remember-vault', $vaultFile, $master)
    Report 'synthetic_vault_remembered_for_session' ($rem.Code -eq 0 -and $rem.Out -match 'REMEMBER\|ok=1') ("exit=$($rem.Code)")
    $outA = Join-Path $OutDir 'out-protected'
    New-Item -ItemType Directory -Path $outA -Force | Out-Null
    $resA = Join-Path $OutDir 'x-protected.json'
    $rA = Invoke-Proc (Join-Path $wsA 'SmartZip.exe') @('x', '--notify=off', '--open-folder=off', '--mojibake=off', '--layout=direct',
        ('--output=' + $outA), ('--result=' + $resA), $archive) $wsA 90000
    $extractedFile = Join-Path $outA (Join-Path $secretDirToken $secretFileToken)
    Report 'protected_vault_hit_extracts_encrypted_archive' ($rA.Code -eq 0 -and (Test-Path -LiteralPath $extractedFile)) ("exit=$($rA.Code) extracted=$(Test-Path -LiteralPath $extractedFile)")

    $cacheA = Get-CacheFiles $localA
    $resultCacheA = $cacheA | Where-Object { $_.Name -match '^preview_[0-9A-F]{8}\.cache$' } | Select-Object -First 1
    $firstLineA = ''
    $headerOkA = $false
    if ($resultCacheA) {
        $textA = [IO.File]::ReadAllText($resultCacheA.FullName, [Text.Encoding]::UTF8)
        $firstLineA = (($textA -split "`r?`n")[0])
        $headerOkA = ($firstLineA -eq 'r2' -and $textA -match '(?m)^hash=[0-9A-Fa-f]{64}\s*$' -and $textA -match '(?m)^\[passwordVault\]\s*$')
    }
    Report 'protected_task_writes_r2_encrypted_result_cache' ($null -ne $resultCacheA -and $cacheA.Count -eq 1 -and $headerOkA) ("cacheCount=$($cacheA.Count) firstLine=$firstLineA")

    $plainTokens = @($secretFileToken, $secretDirToken, $archiveToken, $archive, (Join-Path $fx 'vault-protected.section'), $master, $archivePassword)
    $scanA = Scan-Plaintext $localA $plainTokens
    Report 'protected_result_cache_disk_scan_no_plaintext' ($scanA.Scanned -ge 1 -and $scanA.Hits.Count -eq 0) ("scanned=$($scanA.Scanned) files=" + (($scanA.Files | ForEach-Object Name) -join ',') + " hits=" + ($scanA.Hits -join ','))

    if ($resultCacheA) {
        $verify = Invoke-AhkCases @('verify-result', $resultCacheA.FullName, $archive, $master, $wrongMaster, $secretFileToken) 'verify_result'
        if ($verify.Code -ne 0 -and $verify.Out -notmatch 'SUMMARY\|') { Report 'verify_result_exit' $false ("exit=$($verify.Code) err=[$($verify.Err.Trim())]") }
    } else {
        Report 'verify_result_skipped_no_cache' $false 'no r2 cache produced'
    }

    # ---------- 2) 开启保护但当前会话未解锁：--password 仍能解压，但绝不写明文缓存 ----------
    $null = Invoke-Ahk @('forget-vault', $vaultFile) 15000
    $localB = Use-IsolatedLocal 'protected-locked'
    $wsB = New-Workspace 'protected-locked' $vaultFile 1
    $outB = Join-Path $OutDir 'out-protected-locked'
    New-Item -ItemType Directory -Path $outB -Force | Out-Null
    $resB = Join-Path $OutDir 'x-protected-locked.json'
    $rB = Invoke-Proc (Join-Path $wsB 'SmartZip.exe') @('x', '--notify=off', '--open-folder=off', '--mojibake=off', '--layout=direct',
        ('--password=' + $archivePassword), ('--output=' + $outB), ('--result=' + $resB), $archive) $wsB 90000
    $extractedB = Join-Path $outB (Join-Path $secretDirToken $secretFileToken)
    $cacheB = Get-CacheFiles $localB
    Report 'protected_locked_task_never_writes_plaintext_cache' ($rB.Code -eq 0 -and (Test-Path -LiteralPath $extractedB) -and $cacheB.Count -eq 0) ("exit=$($rB.Code) extracted=$(Test-Path -LiteralPath $extractedB) cacheCount=$($cacheB.Count)")

    # ---------- 3) 未开启密码库保护：用过密码的任务仍不写缓存 ----------
    $localC = Use-IsolatedLocal 'unprotected'
    $wsC = New-Workspace 'unprotected' $plainVaultFile 1
    $outC = Join-Path $OutDir 'out-unprotected'
    New-Item -ItemType Directory -Path $outC -Force | Out-Null
    $resC = Join-Path $OutDir 'x-unprotected.json'
    $rC = Invoke-Proc (Join-Path $wsC 'SmartZip.exe') @('x', '--notify=off', '--open-folder=off', '--mojibake=off', '--layout=direct',
        ('--output=' + $outC), ('--result=' + $resC), $archive) $wsC 90000
    $extractedC = Join-Path $outC (Join-Path $secretDirToken $secretFileToken)
    $cacheC = Get-CacheFiles $localC
    Report 'unprotected_password_task_writes_no_result_cache' ($rC.Code -eq 0 -and (Test-Path -LiteralPath $extractedC) -and $cacheC.Count -eq 0) ("exit=$($rC.Code) extracted=$(Test-Path -LiteralPath $extractedC) cacheCount=$($cacheC.Count)")

    # ---------- 4) 开启保护但未用密码的普通任务仍写 r1（不扩大改动面） ----------
    $plainArchive = Join-Path $fx 'plain-51.zip'
    $plainSrc = Join-Path $fx 'plain-src'
    New-Item -ItemType Directory -Path $plainSrc -Force | Out-Null
    Write-Utf8 (Join-Path $plainSrc 'plain-51.txt') "plain`n"
    Push-Location $plainSrc
    try { & $seven a -tzip $plainArchive 'plain-51.txt' | Out-Null } finally { Pop-Location }
    if (!(Test-Path -LiteralPath $plainArchive)) { throw '缺少普通合成压缩包' }
    $localD = Use-IsolatedLocal 'protected-plain'
    $wsD = New-Workspace 'protected-plain' $vaultFile 1
    $outD = Join-Path $OutDir 'out-protected-plain'
    New-Item -ItemType Directory -Path $outD -Force | Out-Null
    $resD = Join-Path $OutDir 'x-protected-plain.json'
    $rD = Invoke-Proc (Join-Path $wsD 'SmartZip.exe') @('x', '--notify=off', '--open-folder=off', '--mojibake=off', '--layout=direct',
        ('--output=' + $outD), ('--result=' + $resD), $plainArchive) $wsD 90000
    $cacheD = Get-CacheFiles $localD
    $firstLineD = ''
    if ($cacheD.Count -eq 1) { $firstLineD = (([IO.File]::ReadAllText($cacheD[0].FullName, [Text.Encoding]::UTF8)) -split "`r?`n")[0] }
    Report 'protected_plain_task_still_writes_r1_cache' ($rD.Code -eq 0 -and $cacheD.Count -eq 1 -and $firstLineD -eq 'r1') ("exit=$($rD.Code) cacheCount=$($cacheD.Count) firstLine=$firstLineD")

    # ---------- 5) 缓存格式/解密/损坏/r1 兼容/裁剪单测（AHK 隔离环境） ----------
    $unitDir = Join-Path $OutDir 'unit'
    New-Item -ItemType Directory -Path $unitDir -Force | Out-Null
    $env:LOCALAPPDATA = Join-Path $unitDir 'localappdata'
    New-Item -ItemType Directory -Path $env:LOCALAPPDATA -Force | Out-Null
    $unit = Invoke-AhkCases @('unit-tests', (Join-Path $unitDir 'work')) 'unit'
    if ($unit.Code -ne 0 -and $unit.Out -notmatch 'SUMMARY\|') { Report 'unit_tests_exit' $false ("exit=$($unit.Code) err=[$($unit.Err.Trim())]") }

    # 真实用户 PreviewCache 不应被测试触碰（只做计数，不读取内容）。
    $realCacheAfter = if ($realCacheDir -and (Test-Path -LiteralPath $realCacheDir)) { @(Get-ChildItem -LiteralPath $realCacheDir -File -ErrorAction SilentlyContinue).Count } else { 0 }
    Report 'real_preview_cache_untouched' ($realCacheBefore -eq $realCacheAfter) ("before=$realCacheBefore after=$realCacheAfter")
} catch {
    Report 'unexpected_error' $false $_.Exception.Message
} finally {
    foreach ($vf in $vaultFiles) {
        try { $null = Invoke-Ahk @('forget-vault', $vf) 15000 } catch { }
    }
    $env:LOCALAPPDATA = $oldLocal
    $env:TEMP = $oldTemp
    $env:TMP = $oldTmp
    try {
        [IO.File]::WriteAllText((Join-Path $OutDir 'result-cache-vault.log'), (($logLines -join "`r`n") + "`r`n"), (New-Object System.Text.UTF8Encoding($false)))
    } catch { }
}
if ($script:failed -gt 0) { exit 1 }
exit 0
