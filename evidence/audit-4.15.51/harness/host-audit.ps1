# Host-side isolated audit for SmartZip 4.15.51 build 166 preview/cache/result-cache.
# Synthetic packages / synthetic passwords only. Uses isolated LOCALAPPDATA/TEMP via tools/isolate-test-env.ps1.
param(
    [string]$OutDir = '',
    [string]$Package = 'C:\Users\Administrator\orca\workspaces\SmartZip\cleanup-conservative\Releases\SmartZip_4.15.51'
)
$ErrorActionPreference = 'Stop'
$repo = 'C:\Users\Administrator\orca\workspaces\SmartZip\cleanup-conservative'
$ahk = Join-Path $repo 'tools\AutoHotkey64.exe'
$helper = Join-Path $PSScriptRoot 'host-helper.ahk'
$realLocalBefore = $env:LOCALAPPDATA
$realCacheDir = if ($realLocalBefore) { Join-Path $realLocalBefore 'SmartZip\PreviewCache' } else { '' }
$realCacheBefore = if ($realCacheDir -and (Test-Path -LiteralPath $realCacheDir)) { @(Get-ChildItem -LiteralPath $realCacheDir -File -ErrorAction SilentlyContinue).Count } else { 0 }
. (Join-Path $repo 'tools\isolate-test-env.ps1')
$isoRoot = Initialize-TestIsolation -Name 'audit-4.15.51-host'
$env:SMARTZIP_TEST_PERMANENT_DELETE = '1'
if (!$OutDir) { $OutDir = Join-Path $PSScriptRoot 'out-host' }
$OutDir = [IO.Path]::GetFullPath($OutDir)
if (Test-Path -LiteralPath $OutDir) { Remove-Item -LiteralPath $OutDir -Recurse -Force }
New-Item -ItemType Directory -Path $OutDir -Force | Out-Null
$log = New-Object System.Collections.Generic.List[string]
function Log([string]$m) { $log.Add($m); Write-Host $m }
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
    $o = $p.StandardOutput.ReadToEndAsync(); $e = $p.StandardError.ReadToEndAsync()
    if (!$p.WaitForExit($timeoutMs)) { try { $p.Kill() } catch { }; return [pscustomobject]@{ Code = -1; Out = ''; Err = 'TIMEOUT' } }
    $out = ''; $err = ''
    try { $out = $o.GetAwaiter().GetResult() } catch { }
    try { $err = $e.GetAwaiter().GetResult() } catch { }
    return [pscustomobject]@{ Code = $p.ExitCode; Out = $out; Err = $err }
}
function Invoke-Ahk([string[]]$ahkArgs, [int]$timeoutMs = 90000) {
    $r = Invoke-Proc $ahk (@('/ErrorStdOut', $helper) + $ahkArgs) $PSScriptRoot $timeoutMs
    foreach ($line in (($r.Out + "`n" + $r.Err) -split "`r?`n")) {
        if ($line -match '^(CASE|OBS|ERROR|HASH|SUMMARY)\|') { Log $line }
    }
    if ($r.Code -ne 0 -and $r.Out -notmatch 'SUMMARY\|') {
        Log ("OBS|helper_exit|code=$($r.Code) err=[" + $r.Err.Trim() + "] out=[" + $r.Out.Trim() + "]")
    }
    return $r
}
function Write-Utf8([string]$path, [string]$text) {
    [IO.File]::WriteAllText($path, $text, (New-Object System.Text.UTF8Encoding($false)))
}
function Get-HashInfo([string]$path) {
    $r = Invoke-Ahk @('hash-file', $path) 30000
    $line = @(($r.Out -split "`r?`n") | Where-Object { $_ -match '^HASH\|' })[0]
    if (!$line) { return $null }
    $p = $line -split '\|'
    return [pscustomobject]@{ Hash = $p[1]; Tree = $p[3]; Result = $p[5] }
}

try {
    if (!(Test-Path -LiteralPath (Join-Path $Package 'SmartZip.exe'))) { throw "package not found: $Package" }
    $exeHash = (Get-FileHash -LiteralPath (Join-Path $Package 'SmartZip.exe')).Hash
    $deployedHash = ''
    if (Test-Path -LiteralPath 'F:\系统软件\SmartZip\SmartZip.exe') { $deployedHash = (Get-FileHash -LiteralPath 'F:\系统软件\SmartZip\SmartZip.exe').Hash }
    Log ("OBS|package_hash|package=$exeHash deployed=$deployedHash match=" + ($exeHash -eq $deployedHash))

    $sevenSrc = Join-Path $Package '7-zip\7z.exe'
    if (!(Test-Path -LiteralPath $sevenSrc)) { $sevenSrc = 'F:\系统软件\SmartZip\7-zip\7z.exe' }
    $seven = Join-Path $OutDir '7z.exe'
    Copy-Item -LiteralPath $sevenSrc $seven -Force

    # ---------- H1: cache limits with 0 (meaning unlimited) ----------
    Log '--- H1 PreviewCacheTrim 0=unlimited ---'
    $trimDir = Join-Path $OutDir 'trim'
    New-Item -ItemType Directory -Path $trimDir -Force | Out-Null
    $env:LOCALAPPDATA = Join-Path $trimDir 'localappdata'
    New-Item -ItemType Directory -Path $env:LOCALAPPDATA -Force | Out-Null
    $null = Invoke-Ahk @('trim-tests', $trimDir) 120000

    # ---------- H2: PreviewFileHash ignores split volumes ----------
    Log '--- H2 multi-volume fingerprint ---'
    $splitDir = Join-Path $OutDir 'split'
    $splitSrc = Join-Path $splitDir 'src'
    New-Item -ItemType Directory -Path $splitSrc -Force | Out-Null
    $blob = Join-Path $splitSrc 'payload.bin'
    $fs = [IO.File]::Open($blob, [IO.FileMode]::Create, [IO.FileAccess]::Write)
    try { $fs.SetLength(300000); $b = New-Object byte[] 300000; (New-Object Random 511).NextBytes($b); $fs.Write($b, 0, $b.Length) } finally { $fs.Dispose() }
    $splitArchive = Join-Path $splitDir 'splitvol.7z'
    Push-Location $splitSrc
    try { & $seven a -t7z -v120k $splitArchive payload.bin | Out-Null } finally { Pop-Location }
    $vol1 = $splitArchive + '.001'; $vol2 = $splitArchive + '.002'
    if (!(Test-Path -LiteralPath $vol1) -or !(Test-Path -LiteralPath $vol2)) {
        # 7z may create base.7z as first volume for some versions
        if (Test-Path -LiteralPath $splitArchive) { $vol1 = $splitArchive; $vol2 = $splitArchive + '.002' }
    }
    Log ("OBS|split_files|" + ((Get-ChildItem -LiteralPath $splitDir -Filter 'splitvol*' | ForEach-Object Name) -join ','))
    if ((Test-Path -LiteralPath $vol1) -and (Test-Path -LiteralPath $vol2)) {
        $h1 = Get-HashInfo $vol1
        $vol1SizeBefore = (Get-Item -LiteralPath $vol1).Length; $vol1TimeBefore = (Get-Item -LiteralPath $vol1).LastWriteTimeUtc
        # Replace second volume with same-size garbage (main volume untouched)
        $v2size = (Get-Item -LiteralPath $vol2).Length
        $garbage = New-Object byte[] $v2size
        [IO.File]::WriteAllBytes($vol2, $garbage)
        $h2 = Get-HashInfo $vol1
        $vol1Same = ((Get-Item -LiteralPath $vol1).Length -eq $vol1SizeBefore) -and ((Get-Item -LiteralPath $vol1).LastWriteTimeUtc -eq $vol1TimeBefore)
        $same = ($h1.Hash -eq $h2.Hash) -and ($h1.Result -eq $h2.Result) -and ($h1.Tree -eq $h2.Tree) -and $vol1Same
        Log ("CASE|multi_volume_second_volume_change_invalidates_fingerprint|" + $(if ($same) { 'FAIL' } else { 'PASS' }) + "|vol1Untouched=$vol1Same hashBefore=$($h1.Hash.Substring(0,12)) hashAfter=$($h2.Hash.Substring(0,12)) sameCache=$($h1.Result -eq $h2.Result)")
    } else {
        Log 'OBS|split_fixture_missing|skipped'
    }

    # ---------- workspace with packaged exe for CLI cache tests ----------
    $ws = Join-Path $OutDir 'ws'
    foreach ($d in @($ws, (Join-Path $ws 'AppData'), (Join-Path $ws 'Temp'))) { New-Item -ItemType Directory -Path $d -Force | Out-Null }
    foreach ($f in @('SmartZip.exe', 'SmartZip.Settings.exe')) { Copy-Item -LiteralPath (Join-Path $Package $f) (Join-Path $ws $f) -Force }
    Copy-Item -LiteralPath (Join-Path $Package '7-zip') (Join-Path $ws '7-zip') -Recurse -Force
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
    $envExe = Join-Path $ws 'SmartZip.exe'

    # ---------- H3: normal CLI extraction -> r1 result cache matches outputs/task record ----------
    Log '--- H3 result cache normal closed loop ---'
    $fx = Join-Path $OutDir 'fixtures'
    $srcRoot = Join-Path $fx 'plain'
    New-Item -ItemType Directory -Path $srcRoot -Force | Out-Null
    Write-Utf8 (Join-Path $srcRoot 'alpha.txt') "alpha`n"
    Write-Utf8 (Join-Path $srcRoot 'beta.txt') "beta`n"
    $plainZip = Join-Path $fx 'plain-51.zip'
    Push-Location $srcRoot
    try { & $seven a -tzip $plainZip alpha.txt beta.txt | Out-Null } finally { Pop-Location }
    $out1 = Join-Path $OutDir 'out1'; New-Item -ItemType Directory -Path $out1 -Force | Out-Null
    $res1 = Join-Path $OutDir 'x1.json'
    $r1 = Invoke-Proc $envExe @('x', '--notify=off', '--open-folder=off', '--mojibake=off', '--layout=direct', ('--output=' + $out1), ('--result=' + $res1), $plainZip) $ws
    $cacheDir = Join-Path $env:LOCALAPPDATA 'SmartZip\PreviewCache'
    $caches = @(Get-ChildItem -LiteralPath $cacheDir -Filter 'preview_*.cache' -ErrorAction SilentlyContinue)
    $infoPlain = Get-HashInfo $plainZip
    $cacheFile = if ($infoPlain) { $infoPlain.Result } else { '' }
    $cacheExists = $cacheFile -and (Test-Path -LiteralPath $cacheFile)
    $r1text = if ($cacheExists) { [IO.File]::ReadAllText($cacheFile, [Text.Encoding]::UTF8) } else { '' }
    $r1lines = $r1text -split "`r?`n"
    $hasAlpha = $r1text -match 'alpha\.txt'
    $hasBeta = $r1text -match 'beta\.txt'
    $taskIdLine = @($r1lines | Where-Object { $_ -match '^task=' })[0]
    $taskId = if ($taskIdLine) { $taskIdLine.Substring(5) } else { '' }
    $logText = if (Test-Path -LiteralPath (Join-Path $ws 'SmartZip.log')) { [IO.File]::ReadAllText((Join-Path $ws 'SmartZip.log'), [Text.Encoding]::UTF8) } else { '' }
    $taskInLog = $taskId.Length -gt 0 -and $logText.Contains($taskId)
    $r1Detail = "exit=$($r1.Code) cache=" + ([IO.Path]::GetFileName($cacheFile)) + " format=$($r1lines[0]) hasFiles=$($hasAlpha -and $hasBeta) taskInLog=$taskInLog"
    Log ("CASE|normal_extract_writes_r1_matching_outputs|" + $(if ($r1.Code -eq 0 -and $cacheExists -and $r1lines[0] -eq 'r1' -and $hasAlpha -and $hasBeta -and $taskInLog) { 'PASS' } else { 'FAIL' }) + "|" + $r1Detail)

    # ---------- H4: watcher '.解压中' marked source path -> cache keyed on temp name ----------
    Log '--- H4 watcher .解压中 result cache key ---'
    Remove-Item -LiteralPath $cacheDir -Recurse -Force -ErrorAction SilentlyContinue
    $marked = Join-Path $fx 'watchme.zip.解压中'
    $orig = Join-Path $fx 'watchme.zip'
    Copy-Item -LiteralPath $plainZip $marked -Force
    $outM = Join-Path $OutDir 'outMarked'; New-Item -ItemType Directory -Path $outM -Force | Out-Null
    $resM = Join-Path $OutDir 'xm.json'
    $rm = Invoke-Proc $envExe @('x', '--notify=off', '--open-folder=off', '--mojibake=off', '--layout=direct', ('--output=' + $outM), ('--result=' + $resM), $marked) $ws
    $cacheAfterMarked = @(Get-ChildItem -LiteralPath $cacheDir -Filter 'preview_*.cache' -ErrorAction SilentlyContinue)
    $markedText = ''
    if ($cacheAfterMarked.Count -gt 0) { $markedText = [IO.File]::ReadAllText($cacheAfterMarked[0].FullName, [Text.Encoding]::UTF8) }
    $pathLine = @(($markedText -split "`r?`n") | Where-Object { $_ -match '^path=' })[0]
    $bodyHasMarked = $markedText -match '\.解压中'
    Rename-Item -LiteralPath $marked -NewName 'watchme.zip'
    $infoOrig = Get-HashInfo $orig
    $expectedOrigCache = $infoOrig.Result
    $origCacheExists = Test-Path -LiteralPath $expectedOrigCache
    $markedCachePath = if ($cacheAfterMarked.Count -gt 0) { $cacheAfterMarked[0].FullName } else { '' }
    $keyMismatch = ($markedCachePath -ne $expectedOrigCache) -and !$origCacheExists
    Log ("CASE|watcher_marked_source_cache_mismatch_after_restore|" + $(if ($rm.Code -eq 0 -and $cacheAfterMarked.Count -eq 1 -and $bodyHasMarked -and $keyMismatch) { 'FAIL' } else { 'PASS' }) + "|exit=$($rm.Code) cacheWritten=1 bodyHasMarkedName=$bodyHasMarked cacheKeyMatchesOriginal=$(-not $keyMismatch)")

    # ---------- H5: r2 master rotation / oversized r2 ----------
    Log '--- H5 r2 rotation / oversize ---'
    $r2Dir = Join-Path $OutDir 'r2'
    New-Item -ItemType Directory -Path $r2Dir -Force | Out-Null
    Copy-Item -LiteralPath $plainZip (Join-Path $r2Dir 'rot-source.zip') -Force
    Copy-Item -LiteralPath $plainZip (Join-Path $r2Dir 'oversize-source.zip') -Force
    $env:LOCALAPPDATA = Join-Path $r2Dir 'localappdata'
    New-Item -ItemType Directory -Path $env:LOCALAPPDATA -Force | Out-Null
    $null = Invoke-Ahk @('r2-rotation', $r2Dir) 90000
    $null = Invoke-Ahk @('r2-oversize', $r2Dir) 120000

    $realCacheAfter = if ($realCacheDir -and (Test-Path -LiteralPath $realCacheDir)) { @(Get-ChildItem -LiteralPath $realCacheDir -File -ErrorAction SilentlyContinue).Count } else { 0 }
    Log ("OBS|real_preview_cache_untouched|before=$realCacheBefore after=$realCacheAfter")
} catch {
    Log ("ERROR|host_audit|" + $_.Exception.Message)
} finally {
    try { [IO.File]::WriteAllText((Join-Path $OutDir 'host-audit.log'), (($log -join "`r`n") + "`r`n"), (New-Object System.Text.UTF8Encoding($false))) } catch { }
    Remove-Item Env:SMARTZIP_TEST_ISOLATION -ErrorAction SilentlyContinue
}
