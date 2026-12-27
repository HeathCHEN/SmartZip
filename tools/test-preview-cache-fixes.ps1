# 4.15.53 预览缓存/结构回归（宿主，隔离 LOCALAPPDATA/TEMP，合成缓存/压缩包/密码）：
#   分卷指纹覆盖整组各卷（变化/缺失/替换均失效）；
#   缓存上限 0=不限制、空值回退默认、正数正常；
#   清理/裁剪删除残留 preview_*.cache.tmp.<pid> 与旧 r1/r2/t2/v2 缓存；
#   解压任务不再写入「上次实际结果」结果缓存（普通/加密密码任务均无缓存）；
#   嵌套上限/体积跳过进入状态分类与对象示例；已移除视图词条不再存在。
# 交互界面（单一「预计解压结构」、无视图下拉/旧入口、内层预览、英文、加密包无明文缓存、
# 多卷缓存失效）在 VM SmartZipTest11 的 test-preview-cache-fixes-ui.ps1 覆盖。
param(
    [Parameter(Mandatory)][string]$Package,
    [string]$OutDir = '',
    [string]$AutoHotkey = ''
)
$ErrorActionPreference = 'Stop'
if (!$AutoHotkey) { $AutoHotkey = Join-Path $PSScriptRoot 'AutoHotkey64.exe' }
$realLocalBefore = $env:LOCALAPPDATA
$realCacheDir = if ($realLocalBefore) { Join-Path $realLocalBefore 'SmartZip\PreviewCache' } else { '' }
$realCacheBefore = if ($realCacheDir -and (Test-Path -LiteralPath $realCacheDir)) { @(Get-ChildItem -LiteralPath $realCacheDir -File -ErrorAction SilentlyContinue).Count } else { 0 }
. (Join-Path $PSScriptRoot 'isolate-test-env.ps1')
$null = Initialize-TestIsolation -Name 'test-preview-cache-fixes'
$env:SMARTZIP_TEST_PERMANENT_DELETE = '1'
$packagePath = (Resolve-Path -LiteralPath $Package).Path
if (!$OutDir) { $OutDir = Join-Path ([IO.Path]::GetTempPath()) ('sz-preview-cache-fixes-' + [guid]::NewGuid().ToString('N')) }
$OutDir = [IO.Path]::GetFullPath($OutDir)
if (Test-Path -LiteralPath $OutDir) { Remove-Item -LiteralPath $OutDir -Recurse -Force }
New-Item -ItemType Directory -Path $OutDir -Force | Out-Null
if (!(Test-Path -LiteralPath $AutoHotkey)) { throw "找不到 AutoHotkey: $AutoHotkey" }
$helper = Join-Path $PSScriptRoot 'test-preview-cache-fixes.ahk'
$vaultHelper = Join-Path $PSScriptRoot 'test-vault-fixture.ahk'
$logLines = New-Object System.Collections.Generic.List[string]
$script:failed = 0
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
function Invoke-Proc([string]$file, [string[]]$arguments, [string]$workDir, [int]$timeoutMs = 90000) {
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
    if (!$p.WaitForExit($timeoutMs)) { try { $p.Kill() } catch { }; return [pscustomobject]@{ Code = -1; Out = ''; Err = 'TIMEOUT' } }
    $out = ''; $err = ''
    try { $out = $outTask.GetAwaiter().GetResult() } catch { }
    try { $err = $errTask.GetAwaiter().GetResult() } catch { }
    return [pscustomobject]@{ Code = $p.ExitCode; Out = $out; Err = $err }
}
function Invoke-AhkCases([string[]]$ahkArgs, [string]$label, [string]$script = '') {
    if (!$script) { $script = $helper }
    $r = Invoke-Proc $AutoHotkey (@('/ErrorStdOut', $script) + $ahkArgs) $PSScriptRoot 180000
    $caseCount = 0
    foreach ($line in (($r.Out + "`n" + $r.Err) -split "`r?`n")) {
        if ($line -match '^(CASE|OBS)\|') {
            if ($line -match '^CASE\|') { $caseCount++; if ($line -match '^CASE\|[^|]+\|FAIL\|') { $script:failed++ } }
            Log $line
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
function Invoke-Vault([string[]]$ahkArgs) {
    return Invoke-Proc $AutoHotkey (@('/ErrorStdOut', $vaultHelper) + $ahkArgs) $PSScriptRoot 90000
}
function Write-Utf8([string]$path, [string]$text) {
    [IO.File]::WriteAllText($path, $text, (New-Object System.Text.UTF8Encoding($false)))
}
function New-Workspace([string]$name, [string]$extraIni = '') {
    $ws = Join-Path $OutDir ('ws-' + $name)
    foreach ($d in @($ws, (Join-Path $ws 'AppData'), (Join-Path $ws 'Temp'))) { New-Item -ItemType Directory -Path $d -Force | Out-Null }
    Copy-Item -LiteralPath (Join-Path $packagePath 'SmartZip.exe') (Join-Path $ws 'SmartZip.exe') -Force
    Copy-Item -LiteralPath (Join-Path $packagePath '7-zip') (Join-Path $ws '7-zip') -Recurse -Force
    $ini = @(
        '[set]', ('zipDir=' + (Join-Path $ws '7-zip')), 'autoUpdate=0', 'resultNotify=0', 'openFolderAfter=0',
        'mojibakeFix=0', 'winrarFallback=0', 'bsdtarFallback=0', 'extractPrecheck=0', 'extractToSameNameFolder=0',
        'delSource=0', 'delWhenHasPass=0', 'autoAddPass=0', 'passDictFile=', 'vaultPath=', 'copyTo=0', 'copyToDir=',
        'targetDir=', 'watchEnabled=0', 'logLevel=0', 'cmdLog=0', 'embeddedAuto=1', 'partSkip=1',
        'previewCache=1', 'previewCacheMaxFiles=200', 'previewCacheMaxMB=200', 'previewCacheMaxDays=30',
        'language=zh-CN', 'appearance=light'
    ) -join "`r`n"
    Write-Utf8 (Join-Path $ws 'SmartZip.ini') ($ini + "`r`n" + $extraIni)
    return $ws
}
function Get-CacheFiles([string]$local) {
    $dir = Join-Path $local 'SmartZip\PreviewCache'
    if (!(Test-Path -LiteralPath $dir)) { return @() }
    return @(Get-ChildItem -LiteralPath $dir -File -Filter 'preview_*.cache' -ErrorAction SilentlyContinue)
}

$oldLocal = $env:LOCALAPPDATA
$oldTemp = $env:TEMP
$oldTmp = $env:TMP
$vaultFiles = New-Object System.Collections.Generic.List[string]
try {
    if (!(Test-Path -LiteralPath (Join-Path $packagePath 'SmartZip.exe'))) { throw "package not found: $Package" }
    $env:TEMP = Join-Path $OutDir 'temp'; $env:TMP = $env:TEMP
    New-Item -ItemType Directory -Path $env:TEMP -Force | Out-Null

    # ---------- helper unit tests: fingerprint/cache/status ----------
    foreach ($spec in @(
        @('fingerprint-tests', 'fingerprint'),
        @('cache-tests', 'cache'),
        @('status-tests', 'status')
    )) {
        $work = Join-Path $OutDir ($spec[1] + '-local')
        $env:LOCALAPPDATA = Join-Path $work 'localappdata'
        New-Item -ItemType Directory -Path $env:LOCALAPPDATA -Force | Out-Null
        Log ("--- helper " + $spec[0] + " ---")
        $r = Invoke-AhkCases @($spec[0], (Join-Path $work 'work')) $spec[1]
        if ($r.Code -ne 0 -and $r.Out -notmatch 'SUMMARY\|') {
            Report ($spec[1] + '_helper_run') $false ("exit=$($r.Code) err=[$($r.Err.Trim())]")
        }
    }

    $fx = Join-Path $OutDir 'fixtures'
    New-Item -ItemType Directory -Path $fx -Force | Out-Null

    # ---------- plain extract (and .解压中 marked source) writes no result cache ----------
    $ws = New-Workspace 'plain'
    $env:LOCALAPPDATA = Join-Path $ws 'AppData'
    $env:TEMP = Join-Path $ws 'Temp'; $env:TMP = $env:TEMP
    $srcRoot = Join-Path $fx 'plain'
    New-Item -ItemType Directory -Path $srcRoot -Force | Out-Null
    Write-Utf8 (Join-Path $srcRoot 'alpha.txt') "alpha`n"
    Write-Utf8 (Join-Path $srcRoot 'beta.txt') "beta`n"
    $plainZip = Join-Path $fx 'plain-53.zip'
    $seven = Join-Path $ws '7-zip\7z.exe'
    Push-Location $srcRoot
    try { & $seven a -tzip $plainZip alpha.txt beta.txt | Out-Null } finally { Pop-Location }
    $outPlain = Join-Path $OutDir 'out-plain'; New-Item -ItemType Directory -Path $outPlain -Force | Out-Null
    $resJson = Join-Path $OutDir 'x-plain.json'
    $xr = Invoke-Proc (Join-Path $ws 'SmartZip.exe') @('x', '--notify=off', '--open-folder=off', '--mojibake=off', '--layout=direct',
        ('--output=' + $outPlain), ('--result=' + $resJson), $plainZip) $ws 60000
    $cachesPlain = @(Get-CacheFiles (Join-Path $ws 'AppData'))
    Report 'plain_extract_writes_no_result_cache' ($xr.Code -eq 0 -and (Test-Path -LiteralPath (Join-Path $outPlain 'alpha.txt')) -and $cachesPlain.Count -eq 0) ("exit=$($xr.Code) cacheCount=$($cachesPlain.Count)")

    $marked = Join-Path $fx 'watchme.zip.解压中'
    $orig = Join-Path $fx 'watchme.zip'
    Copy-Item -LiteralPath $plainZip -Destination $marked -Force
    $outMarked = Join-Path $OutDir 'out-marked'; New-Item -ItemType Directory -Path $outMarked -Force | Out-Null
    $resMarked = Join-Path $OutDir 'x-marked.json'
    $xm = Invoke-Proc (Join-Path $ws 'SmartZip.exe') @('x', '--notify=off', '--open-folder=off', '--mojibake=off', '--layout=direct',
        ('--output=' + $outMarked), ('--result=' + $resMarked), $marked) $ws 60000
    Rename-Item -LiteralPath $marked -NewName 'watchme.zip'
    $cachesMarked = @(Get-CacheFiles (Join-Path $ws 'AppData'))
    Report 'marked_source_extract_writes_no_result_cache' ($xm.Code -eq 0 -and (Test-Path -LiteralPath (Join-Path $outMarked 'alpha.txt')) -and $cachesMarked.Count -eq 0) ("exit=$($xm.Code) cacheCount=$($cachesMarked.Count)")

    # ---------- protected vault + encrypted extract writes no result cache ----------
    $archivePassword = 'ArchivePass53!'
    $master = 'VaultMaster53!'
    $secretFileToken = 'SZVAULTCACHE_SECRET_FILE_53a.txt'
    $secretDirToken = 'SZVAULTCACHE_SECRET_DIR_53'
    $archiveToken = 'SZVAULTCACHE_ARCHIVE_53a'
    $encSrc = Join-Path $fx 'encsrc'
    $secretDir = Join-Path $encSrc $secretDirToken
    New-Item -ItemType Directory -Path $secretDir -Force | Out-Null
    Write-Utf8 (Join-Path $secretDir $secretFileToken) "synthetic-secret-content-53`n"
    Write-Utf8 (Join-Path $secretDir 'second-entry-53.txt') "second`n"
    $encArchive = Join-Path $fx ($archiveToken + '.7z')
    Push-Location $encSrc
    try {
        & $seven a -t7z -mhe=on ('-p' + $archivePassword) $encArchive $secretDirToken | Out-Null
        if ($LASTEXITCODE -ne 0) { throw "无法创建合成加密包 (exit $LASTEXITCODE)" }
    } finally { Pop-Location }
    $vaultFile = Join-Path $fx 'vault-protected.section'
    $vaultFiles.Add($vaultFile)
    $mk = Invoke-Vault @('make-vault', $vaultFile, $master, 'restart', $archivePassword)
    if ($mk.Code -ne 0) { throw ("生成合成密码库失败: " + $mk.Out + $mk.Err) }
    $rem = Invoke-Vault @('remember-vault', $vaultFile, $master)
    if ($rem.Code -ne 0 -or $rem.Out -notmatch 'REMEMBER\|ok=1') { throw ("remember-vault failed: " + $rem.Out + $rem.Err) }
    $wsEnc = New-Workspace 'protected-enc'
    $env:LOCALAPPDATA = Join-Path $wsEnc 'AppData'
    $env:TEMP = Join-Path $wsEnc 'Temp'; $env:TMP = $env:TEMP
    # 把受保护密码库节附加到隔离 ini（仅合成夹具）。
    $iniPath = Join-Path $wsEnc 'SmartZip.ini'
    $iniText = [IO.File]::ReadAllText($iniPath, [Text.Encoding]::UTF8)
    $vaultText = [IO.File]::ReadAllText($vaultFile, [Text.Encoding]::UTF8)
    Write-Utf8 $iniPath ($iniText + "`r`n" + $vaultText)
    $outEnc = Join-Path $OutDir 'out-enc'; New-Item -ItemType Directory -Path $outEnc -Force | Out-Null
    $resEnc = Join-Path $OutDir 'x-enc.json'
    $xe = Invoke-Proc (Join-Path $wsEnc 'SmartZip.exe') @('x', '--notify=off', '--open-folder=off', '--mojibake=off', '--layout=direct',
        ('--output=' + $outEnc), ('--result=' + $resEnc), $encArchive) $wsEnc 90000
    $extractedEnc = Join-Path $outEnc (Join-Path $secretDirToken $secretFileToken)
    $cachesEnc = @(Get-CacheFiles (Join-Path $wsEnc 'AppData'))
    Report 'protected_vault_encrypted_extract_writes_no_result_cache' ($xe.Code -eq 0 -and (Test-Path -LiteralPath $extractedEnc) -and $cachesEnc.Count -eq 0) ("exit=$($xe.Code) extracted=$(Test-Path -LiteralPath $extractedEnc) cacheCount=$($cachesEnc.Count)")

    $realCacheAfter = if ($realCacheDir -and (Test-Path -LiteralPath $realCacheDir)) { @(Get-ChildItem -LiteralPath $realCacheDir -File -ErrorAction SilentlyContinue).Count } else { 0 }
    Report 'real_preview_cache_untouched' ($realCacheBefore -eq $realCacheAfter) ("before=$realCacheBefore after=$realCacheAfter")
} catch {
    Report 'unexpected_error' $false $_.Exception.Message
} finally {
    foreach ($vf in $vaultFiles) {
        try { $null = Invoke-Vault @('forget-vault', $vf) } catch { }
    }
    $env:LOCALAPPDATA = $oldLocal
    $env:TEMP = $oldTemp
    $env:TMP = $oldTmp
    try {
        [IO.File]::WriteAllText((Join-Path $OutDir 'preview-cache-fixes.log'), (($logLines -join "`r`n") + "`r`n"), (New-Object System.Text.UTF8Encoding($false)))
    } catch { }
}
if ($script:failed -gt 0) { exit 1 }
exit 0
