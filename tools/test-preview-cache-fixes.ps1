# 4.15.52 修复回归（宿主，隔离 LOCALAPPDATA/TEMP，合成缓存/压缩包/密码）：
#   P2-1 下载监视 .解压中 结果缓存键/正文落到原路径
#   P2-2 分卷指纹覆盖整组各卷（变化/缺失/替换均失效）
#   P2-3 缓存上限 0=不限制、空值回退默认、正数正常
#   P2-7 r2 绑定当前 vault 标识，主密码轮换后旧缓存 stale-vault 不可解
#   P3-3 超大 r2 写入前裁剪到可读上限、Seal 超限拒绝
#   P3-4 清理/裁剪删除残留 preview_*.cache.tmp.<pid>
#   P3-5 嵌套上限/体积跳过进入状态分类与对象示例
# 其余 UI 行为（P2-4/P2-5/P2-6/P3-1/P3-2 及 P3-5 展示）在 VM SmartZipTest11
# 的 test-preview-cache-fixes-ui.ps1 覆盖。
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
function Invoke-AhkCases([string[]]$ahkArgs, [string]$label) {
    $r = Invoke-Proc $AutoHotkey (@('/ErrorStdOut', $helper) + $ahkArgs) $PSScriptRoot 180000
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
function Write-Utf8([string]$path, [string]$text) {
    [IO.File]::WriteAllText($path, $text, (New-Object System.Text.UTF8Encoding($false)))
}

$oldLocal = $env:LOCALAPPDATA
$oldTemp = $env:TEMP
$oldTmp = $env:TMP
try {
    if (!(Test-Path -LiteralPath (Join-Path $packagePath 'SmartZip.exe'))) { throw "package not found: $Package" }
    $env:TEMP = Join-Path $OutDir 'temp'; $env:TMP = $env:TEMP
    New-Item -ItemType Directory -Path $env:TEMP -Force | Out-Null

    # ---------- helper unit tests: items 2,3,7,10,11,12 ----------
    foreach ($spec in @(
        @('fingerprint-tests', 'fingerprint'),
        @('cache-tests', 'cache'),
        @('result-tests', 'result')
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

    # ---------- item 1: CLI on .解压中 marked path writes result cache keyed by original path ----------
    $ws = Join-Path $OutDir 'ws-marked'
    foreach ($d in @($ws, (Join-Path $ws 'AppData'), (Join-Path $ws 'Temp'))) { New-Item -ItemType Directory -Path $d -Force | Out-Null }
    Copy-Item -LiteralPath (Join-Path $packagePath 'SmartZip.exe') (Join-Path $ws 'SmartZip.exe') -Force
    Copy-Item -LiteralPath (Join-Path $packagePath '7-zip') (Join-Path $ws '7-zip') -Recurse -Force
    $env:LOCALAPPDATA = Join-Path $ws 'AppData'
    $env:TEMP = Join-Path $ws 'Temp'; $env:TMP = $env:TEMP
    $ini = @(
        '[set]', ('zipDir=' + (Join-Path $ws '7-zip')), 'autoUpdate=0', 'resultNotify=0', 'openFolderAfter=0',
        'mojibakeFix=0', 'winrarFallback=0', 'bsdtarFallback=0', 'extractPrecheck=0', 'extractToSameNameFolder=0',
        'delSource=0', 'delWhenHasPass=0', 'autoAddPass=0', 'passDictFile=', 'vaultPath=', 'copyTo=0', 'copyToDir=',
        'targetDir=', 'watchEnabled=0', 'logLevel=0', 'cmdLog=0', 'embeddedAuto=1', 'partSkip=1',
        'previewCache=1', 'previewCacheMaxFiles=200', 'previewCacheMaxMB=200', 'previewCacheMaxDays=30'
    ) -join "`r`n"
    Write-Utf8 (Join-Path $ws 'SmartZip.ini') ($ini + "`r`n")
    $fx = Join-Path $OutDir 'fixtures'
    $srcRoot = Join-Path $fx 'plain'
    New-Item -ItemType Directory -Path $srcRoot -Force | Out-Null
    Write-Utf8 (Join-Path $srcRoot 'alpha.txt') "alpha`n"
    Write-Utf8 (Join-Path $srcRoot 'beta.txt') "beta`n"
    $plainZip = Join-Path $fx 'plain-52.zip'
    $seven = Join-Path $ws '7-zip\7z.exe'
    Push-Location $srcRoot
    try { & $seven a -tzip $plainZip alpha.txt beta.txt | Out-Null } finally { Pop-Location }
    $marked = Join-Path $fx 'watchme.zip.解压中'
    $orig = Join-Path $fx 'watchme.zip'
    Copy-Item -LiteralPath $plainZip $marked -Force
    $outDir = Join-Path $OutDir 'out-marked'; New-Item -ItemType Directory -Path $outDir -Force | Out-Null
    $resJson = Join-Path $OutDir 'x-marked.json'
    $xr = Invoke-Proc (Join-Path $ws 'SmartZip.exe') @('x', '--notify=off', '--open-folder=off', '--mojibake=off', '--layout=direct',
        ('--output=' + $outDir), ('--result=' + $resJson), $marked) $ws 60000
    $cacheDir = Join-Path $env:LOCALAPPDATA 'SmartZip\PreviewCache'
    $caches = @(Get-ChildItem -LiteralPath $cacheDir -Filter 'preview_*.cache' -ErrorAction SilentlyContinue)
    $cacheText = if ($caches.Count -ge 1) { [IO.File]::ReadAllText($caches[0].FullName, [Text.Encoding]::UTF8) } else { '' }
    Rename-Item -LiteralPath $marked -NewName 'watchme.zip'
    $infoRun = Invoke-AhkCases @('cache-info', $orig) 'cache_info'
    $infoLine = @(($infoRun.Out -split "`r?`n") | Where-Object { $_ -match '^CACHEINFO\|' })[0]
    $expectedCache = ''
    if ($infoLine) { $expectedCache = ($infoLine -split '\|')[2] }
    $expectedExists = $expectedCache -and (Test-Path -LiteralPath $expectedCache)
    $cacheIsExpected = $expectedExists -and ($caches.Count -eq 1) -and ((Get-Item -LiteralPath $expectedCache).FullName -eq $caches[0].FullName)
    $pathLine = @(($cacheText -split "`r?`n") | Where-Object { $_ -match '^path=' })[0]
    $bodyMarked = $cacheText -match '\.解压中'
    $bodyPathOk = $pathLine -eq ('path=' + $orig)
    Report 'marked_source_extract_writes_r1_cache_under_original_key' `
        ($xr.Code -eq 0 -and $caches.Count -eq 1 -and $cacheIsExpected -and $bodyPathOk -and (-not $bodyMarked)) `
        ("exit=$($xr.Code) cacheCount=$($caches.Count) cacheIsExpected=$cacheIsExpected bodyPathOk=$bodyPathOk bodyHasMarked=$bodyMarked")

    $realCacheAfter = if ($realCacheDir -and (Test-Path -LiteralPath $realCacheDir)) { @(Get-ChildItem -LiteralPath $realCacheDir -File -ErrorAction SilentlyContinue).Count } else { 0 }
    Report 'real_preview_cache_untouched' ($realCacheBefore -eq $realCacheAfter) ("before=$realCacheBefore after=$realCacheAfter")
} catch {
    Report 'unexpected_error' $false $_.Exception.Message
} finally {
    $env:LOCALAPPDATA = $oldLocal
    $env:TEMP = $oldTemp
    $env:TMP = $oldTmp
    try {
        [IO.File]::WriteAllText((Join-Path $OutDir 'preview-cache-fixes.log'), (($logLines -join "`r`n") + "`r`n"), (New-Object System.Text.UTF8Encoding($false)))
    } catch { }
}
if ($script:failed -gt 0) { exit 1 }
exit 0
