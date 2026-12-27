# SmartZip 回归测试统一入口（重新设计后的分层回归）。
# 设计文档见 docs/regression-test-plan.md。
# Profiles:
#   quick    : 管道单元/设置契约/解压行为矩阵（快速，覆盖步骤注册与开关矩阵）
#   headless : quick + 全量无头 selftest + detect/cli-agent/embedded/rar/volume-pending
#   ui       : 交互式界面/预览/主题/各页面定向 UI 测试（需要桌面会话）
#   notify   : 真实下载监视 toast/通知 UI 测试（需要允许通知的交互式桌面）
#   full     : headless + ui + notify 全部（推荐在 Win11 测试机执行）
param(
    [Parameter(Mandatory)][string]$Package,
    [ValidateSet('quick', 'headless', 'ui', 'notify', 'full')]
    [string]$Profile = 'headless',
    [string]$OutDir = '',
    [string]$SourceRoot = '',
    [string]$Only = '',
    [string]$ModulePath = '',
    [string]$BinDir = '',
    [switch]$Keep
)
$ErrorActionPreference = 'Stop'
# 测试夹具删除走永久删除，避免污染真实回收站（产品正常运行时无此变量）。
$env:SMARTZIP_TEST_PERMANENT_DELETE = '1'
$packagePath = (Resolve-Path -LiteralPath $Package).Path
if (!$OutDir) { $OutDir = Join-Path ([IO.Path]::GetTempPath()) ('sz-regression-' + (Get-Date -Format 'yyyyMMdd_HHmmss')) }
$OutDir = [IO.Path]::GetFullPath($OutDir)
New-Item -ItemType Directory -Path $OutDir -Force | Out-Null
# 统一隔离测试进程的 LOCALAPPDATA/TEMP 到本次 OutDir 下；所有子套件继承该隔离环境。
. (Join-Path $PSScriptRoot 'isolate-test-env.ps1')
$null = Initialize-TestIsolation -Name 'run-regression' -Root (Join-Path $OutDir 'isolation')
$suitesDir = Join-Path $OutDir 'suites'
New-Item -ItemType Directory -Path $suitesDir -Force | Out-Null
if (!$SourceRoot) { $SourceRoot = Join-Path $PSScriptRoot '..' }
if (Test-Path -LiteralPath $SourceRoot) { $SourceRoot = (Resolve-Path -LiteralPath $SourceRoot).Path }
else { $SourceRoot = '' }
if (!$ModulePath -and $SourceRoot) {
    $cand = Join-Path $SourceRoot 'modules\Pipeline.ahk'
    if (Test-Path -LiteralPath $cand) { $ModulePath = $cand }
}
if (!$BinDir) {
    $siblingBin = Join-Path (Split-Path -Parent $packagePath) 'bin32'
    if (Test-Path -LiteralPath $siblingBin) { $BinDir = $siblingBin } else { $BinDir = $packagePath }
}
$onlyList = @()
if ($Only -ne '') { $onlyList = @($Only -split ',' | ForEach-Object { $_.Trim().ToLowerInvariant() } | Where-Object { $_ -ne '' }) }
$nl = [string][char]13 + [string][char]10

# 每个测试脚本都必须在 manifest 中登记；coverage=covered 表示已包含在 selftest 聚合入口内，不重复执行。
$suites = @(
    @{ Name = 'pipeline-unit'; File = 'test-pipeline-unit.ps1'; Mode = 'unit'; Profiles = @('quick', 'headless', 'full') },
    @{ Name = 'settings-contract'; File = 'test-settings-contract.ps1'; Mode = 'contract'; Profiles = @('quick', 'headless', 'full') },
    @{ Name = 'pipeline-matrix'; File = 'test-pipeline-matrix.ps1'; Mode = 'standard'; Profiles = @('quick', 'headless', 'full') },
    @{ Name = 'probe-policy'; File = 'test-probe-policy.ps1'; Mode = 'standard'; Profiles = @('quick', 'headless', 'full') },
    @{ Name = 'preview-cache-fixes'; File = 'test-preview-cache-fixes.ps1'; Mode = 'standard'; Profiles = @('quick', 'headless', 'full') },
    @{ Name = 'fixes-41554'; File = 'test-4.15.54-fixes.ps1'; Mode = 'standard'; Profiles = @('quick', 'headless', 'full') },
    @{ Name = 'settings-deeplink'; File = 'test-settings-deeplink.ps1'; Mode = 'standard'; Profiles = @('quick', 'headless', 'full') },
    @{ Name = 'selftest'; File = 'selftest.ps1'; Mode = 'selftest'; Profiles = @('headless', 'full') },
    @{ Name = 'detect'; File = 'test-detect.ps1'; Mode = 'standard'; Profiles = @('headless', 'full') },
    @{ Name = 'cli-agent'; File = 'test-cli-agent.ps1'; Mode = 'standard'; Profiles = @('headless', 'full') },
    @{ Name = 'embedded'; File = 'test-embedded.ps1'; Mode = 'embedded'; Profiles = @('headless', 'full') },
    @{ Name = 'rar-fallback'; File = 'test-rar-fallback.ps1'; Mode = 'rar'; Profiles = @('headless', 'full') },
    @{ Name = 'watch-volume-pending'; File = 'test-watch-volume-pending.ps1'; Mode = 'standard'; Profiles = @('headless', 'full') },

    @{ Name = 'selftest-ui'; File = 'selftest-ui.ps1'; Mode = 'ui'; Profiles = @('ui', 'full') },
    @{ Name = 'preview-auto'; File = 'test-preview-auto.ps1'; Mode = 'preview'; Profiles = @('ui', 'full') },
    @{ Name = 'preview-layout'; File = 'test-preview-layout.ps1'; Mode = 'standard'; Profiles = @('ui', 'full') },
    @{ Name = 'preview-cache-fixes-ui'; File = 'test-preview-cache-fixes-ui.ps1'; Mode = 'standard'; Profiles = @('ui', 'full') },
    @{ Name = 'preview-password-ui'; File = 'test-preview-password-ui.ps1'; Mode = 'standard'; Profiles = @('ui', 'full') },
    @{ Name = 'i18n-ui'; File = 'test-i18n-ui.ps1'; Mode = 'standard'; Profiles = @('ui', 'full') },
    @{ Name = 'theme-icons'; File = 'test-theme-icons.ps1'; Mode = 'theme'; Profiles = @('ui', 'full') },
    @{ Name = 'about-links-ui'; File = 'test-about-links-ui.ps1'; Mode = 'standard'; Profiles = @('ui', 'full') },
    @{ Name = 'cli-reference-ui'; File = 'test-cli-reference-ui.ps1'; Mode = 'standard'; Profiles = @('ui', 'full') },
    @{ Name = 'settings-switches-ui'; File = 'test-settings-switches-ui.ps1'; Mode = 'standard'; Profiles = @('ui', 'full') },
    @{ Name = 'settings-deeplink-ui'; File = 'test-settings-deeplink-ui.ps1'; Mode = 'standard'; Profiles = @('ui', 'full') },
    @{ Name = 'watch-vault-ui'; File = 'test-item256-watch-vault-ui.ps1'; Mode = 'standard'; Profiles = @('ui', 'full') },
    @{ Name = 'watch-log-ui'; File = 'test-item262-watch-log-ui.ps1'; Mode = 'standard'; Profiles = @('ui', 'full') },
    @{ Name = 'watch-flow-ui'; File = 'test-item264-watch-ui.ps1'; Mode = 'standard'; Profiles = @('ui', 'full') },
    @{ Name = 'watch-layout-ui'; File = 'test-item265-watch-layout-ui.ps1'; Mode = 'standard'; Profiles = @('ui', 'full') },
    @{ Name = 'watch-state-ui'; File = 'test-item269-watch-state-ui.ps1'; Mode = 'standard'; Profiles = @('ui', 'full') },
    @{ Name = 'task-header-ui'; File = 'test-item301-task-header-ui.ps1'; Mode = 'standard'; Profiles = @('ui', 'full') },
    @{ Name = 'watch-table-header-ui'; File = 'test-item301-watch-table-header-ui.ps1'; Mode = 'standard'; Profiles = @('ui', 'full') },
    @{ Name = 'explorer-refresh'; File = 'test-item280-explorer-refresh.ps1'; Mode = 'standard'; Profiles = @('ui', 'full') },

    @{ Name = 'notify-copy'; File = 'test-item317-watch-copy-notify.ps1'; Mode = 'standard'; Profiles = @('notify', 'full') },
    @{ Name = 'notify-chain-ui'; File = 'test-item318-watch-chain-ui.ps1'; Mode = 'standard'; Profiles = @('notify', 'full') },
    @{ Name = 'notify-watch'; File = 'test-item301-watch-notify.ps1'; Mode = 'standard'; Profiles = @('notify', 'full') },
    @{ Name = 'notify-watch-ui'; File = 'test-item301-watch-notify-ui.ps1'; Mode = 'standard'; Profiles = @('notify', 'full') },

    @{ Name = 'covered-vault-priority'; File = 'test-vault-priority.ps1'; Mode = 'covered'; Profiles = @(); CoveredBy = 'selftest U20' },
    @{ Name = 'covered-watch-path-trim'; File = 'test-watch-path-trim.ps1'; Mode = 'covered'; Profiles = @(); CoveredBy = 'selftest U21' },
    @{ Name = 'covered-empty-archive'; File = 'test-empty-archive.ps1'; Mode = 'covered'; Profiles = @(); CoveredBy = 'selftest U24' },
    @{ Name = 'covered-item233'; File = 'test-item233-fixes.ps1'; Mode = 'covered'; Profiles = @(); CoveredBy = 'selftest U27' },
    @{ Name = 'covered-item234'; File = 'test-item234-fixes.ps1'; Mode = 'covered'; Profiles = @(); CoveredBy = 'selftest U28' },
    @{ Name = 'covered-item255'; File = 'test-item255-watch-multi.ps1'; Mode = 'covered'; Profiles = @(); CoveredBy = 'selftest U30' },
    @{ Name = 'covered-item256'; File = 'test-item256-watch-passwords.ps1'; Mode = 'covered'; Profiles = @(); CoveredBy = 'selftest U31' },
    @{ Name = 'covered-item258'; File = 'test-item258-watch-events.ps1'; Mode = 'covered'; Profiles = @(); CoveredBy = 'selftest U32' },
    @{ Name = 'covered-item260'; File = 'test-item260-watch-records.ps1'; Mode = 'covered'; Profiles = @(); CoveredBy = 'selftest U33' },
    @{ Name = 'covered-item264'; File = 'test-item264-watch-flow.ps1'; Mode = 'covered'; Profiles = @(); CoveredBy = 'selftest U34' },
    @{ Name = 'covered-item266'; File = 'test-item266-watch-nested.ps1'; Mode = 'covered'; Profiles = @(); CoveredBy = 'selftest U35' },
    @{ Name = 'covered-item269'; File = 'test-item269-watch-state-cleanup.ps1'; Mode = 'covered'; Profiles = @(); CoveredBy = 'selftest U36' },
    @{ Name = 'covered-item271'; File = 'test-item271-watch-content.ps1'; Mode = 'covered'; Profiles = @(); CoveredBy = 'selftest U37' },
    @{ Name = 'covered-item273'; File = 'test-item273-watch-guard.ps1'; Mode = 'covered'; Profiles = @(); CoveredBy = 'selftest U38' },
    @{ Name = 'covered-item274'; File = 'test-item274-watch-independent-paths.ps1'; Mode = 'covered'; Profiles = @(); CoveredBy = 'selftest U39' },
    @{ Name = 'covered-item275'; File = 'test-item275-watch-inprogress-suffix.ps1'; Mode = 'covered'; Profiles = @(); CoveredBy = 'selftest U40' },
    @{ Name = 'covered-item280'; File = 'test-item280-watch-shell-notify.ps1'; Mode = 'covered'; Profiles = @(); CoveredBy = 'selftest U41' },
    @{ Name = 'covered-item281'; File = 'test-item281-nested-volume.ps1'; Mode = 'covered'; Profiles = @(); CoveredBy = 'selftest U42' },
    @{ Name = 'covered-item317'; File = 'test-item317-copy-watch.ps1'; Mode = 'covered'; Profiles = @(); CoveredBy = 'selftest U43' },
    @{ Name = 'covered-item318'; File = 'test-item318-watch-chain.ps1'; Mode = 'covered'; Profiles = @(); CoveredBy = 'selftest U44' },
    @{ Name = 'covered-item327'; File = 'test-item327-sfx.ps1'; Mode = 'covered'; Profiles = @(); CoveredBy = 'selftest U45' },
    @{ Name = 'covered-watch-single'; File = 'test-watch-single-instance.ps1'; Mode = 'covered'; Profiles = @(); CoveredBy = 'selftest U46' },
    @{ Name = 'covered-watch-collision'; File = 'test-watch-nested-collision.ps1'; Mode = 'covered'; Profiles = @(); CoveredBy = 'selftest U47' }
)

function Quote-Arg([string]$a) {
    if ($a -match '[\s"]') { return '"' + ($a -replace '"', '\"') + '"' }
    return $a
}
function Invoke-Child([string]$file, [string[]]$arguments, [string]$logPath, [string]$errPath, [int]$timeoutSec, [bool]$sta) {
    $psArgs = @('-NoProfile', '-ExecutionPolicy', 'Bypass')
    if ($sta) { $psArgs += '-STA' }
    $psArgs += @('-File', $file) + $arguments
    $line = ($psArgs | ForEach-Object { Quote-Arg $_ }) -join ' '
    $p = Start-Process -FilePath 'powershell.exe' -ArgumentList $line -WorkingDirectory $PSScriptRoot -PassThru -WindowStyle Hidden -RedirectStandardOutput $logPath -RedirectStandardError $errPath
    $null = $p.Handle
    $timedOut = $false
    if (!$p.WaitForExit($timeoutSec * 1000)) {
        $timedOut = $true
        try { $p.Kill() } catch { }
    }
    return [pscustomobject]@{ Code = if ($timedOut) { -999 } else { $p.ExitCode }; TimedOut = $timedOut }
}
function Parse-Log([string]$mode, [string]$logPath, [string]$suiteDir) {
    $pass = 0; $fail = 0; $skip = 0
    $text = ''
    if (Test-Path -LiteralPath $logPath) { $text = [IO.File]::ReadAllText($logPath, [Text.Encoding]::UTF8) }
    if ($mode -eq 'preview') {
        $tsv = Join-Path $suiteDir 'summary.tsv'
        if (!(Test-Path -LiteralPath $tsv)) { $tsv = Join-Path (Join-Path $suiteDir 'preview') 'summary.tsv' }
        if (Test-Path -LiteralPath $tsv) {
            foreach ($line in @(Get-Content -LiteralPath $tsv -Encoding UTF8)) {
                if ($line -match '\|ok=True\|') { $pass++ }
                elseif ($line -match '\|ok=False\|') { $fail++ }
            }
        }
    } elseif ($mode -eq 'embedded') {
        $pass = ([regex]::Matches($text, '(?m)^(?:E2E-PASS\||SLICE-OK\|)')).Count
        $fail = ([regex]::Matches($text, '(?m)^(?:E2E-FAIL\||SLICE-FAIL\|)')).Count
        $skip = ([regex]::Matches($text, '(?m)^E2E-SKIP\|')).Count
        $m = [regex]::Match($text, 'SUMMARY\|scanFail=(\d+)\s+slices=(\d+)\s+sliceFail=(\d+)\s+e2e=(\d+)\s+e2eFail=(\d+)')
        if ($m.Success) {
            if ([int]$m.Groups[1].Value -gt 0 -and $fail -eq 0) { $fail += [int]$m.Groups[1].Value }
        }
    } elseif ($mode -eq 'theme') {
        foreach ($line in ($text -split "`r?`n")) {
            if ($line -match '^[^|]+\|PASS\|') { $pass++ }
            elseif ($line -match '^[^|]+\|FAIL\|') { $fail++ }
        }
    } else {
        foreach ($line in ($text -split "`r?`n")) {
            if ($line -match '^CASE\|[^|]+\|PASS\|') { $pass++ }
            elseif ($line -match '^CASE\|[^|]+\|FAIL\|') { $fail++ }
            elseif ($line -match '^CASE\|[^|]+\|SKIP\|') { $skip++ }
        }
        if ($mode -eq 'selftest' -and ($pass + $fail + $skip) -eq 0) {
            $m = [regex]::Match($text, 'TOTAL=(\d+)\s+PASS=(\d+)\s+FAIL=(\d+)\s+SKIP=(\d+)')
            if ($m.Success) { $pass = [int]$m.Groups[2].Value; $fail = [int]$m.Groups[3].Value; $skip = [int]$m.Groups[4].Value }
        }
    }
    return [pscustomobject]@{ Pass = $pass; Fail = $fail; Skip = $skip }
}
function Test-Selected($suite) {
    if ($onlyList.Count -gt 0) {
        foreach ($o in $onlyList) {
            if ($suite.Name.ToLowerInvariant().Contains($o) -or $suite.File.ToLowerInvariant().Contains($o)) { return $true }
        }
        return $false
    }
    return (@($suite.Profiles) -contains $Profile)
}
function Test-SuitePrereq($suite) {
    if ($suite.Mode -eq 'rar') {
        $rar = 'C:\Program Files\WinRAR\Rar.exe'
        if (!(Test-Path -LiteralPath $rar)) { return [pscustomobject]@{ Ok = $false; Reason = '缺少 WinRAR Rar.exe' } }
    }
    if ($suite.Mode -eq 'contract' -or $suite.Mode -eq 'unit') {
        if (!$SourceRoot -or !(Test-Path -LiteralPath (Join-Path $SourceRoot 'SmartZip.ahk'))) {
            return [pscustomobject]@{ Ok = $false; Reason = '缺少源码目录 -SourceRoot（契约/单元测试需要）' }
        }
    }
    if ($suite.Mode -eq 'unit' -and (!$ModulePath -or !(Test-Path -LiteralPath $ModulePath))) {
        return [pscustomobject]@{ Ok = $false; Reason = '缺少 modules/Pipeline.ahk' }
    }
    return [pscustomobject]@{ Ok = $true; Reason = '' }
}
function Build-SuiteArgs($suite, [string]$suiteDir) {
    $script = Join-Path $PSScriptRoot $suite.File
    switch ($suite.Mode) {
        'unit' {
            return @('-Package', $packagePath, '-OutDir', (Join-Path $suiteDir 'work'), '-ModulePath', $ModulePath)
        }
        'contract' {
            return @('-Package', $packagePath, '-OutDir', (Join-Path $suiteDir 'work'), '-SourceRoot', $SourceRoot)
        }
        'selftest' {
            return @('-Package', $packagePath)
        }
        'ui' {
            return @('-Package', $packagePath, '-Workspace', (Join-Path $suiteDir 'ui-workspace'), '-ScreenshotDir', (Join-Path $suiteDir 'ui-shots'))
        }
        'preview' {
            $root = Join-Path $suiteDir 'preview-root'
            New-Item -ItemType Directory -Path $root -Force | Out-Null
            return @('-Root', $root, '-OutDir', (Join-Path $suiteDir 'preview'), '-BinDir', $BinDir, '-RealSample', (Join-Path $suiteDir 'unused-synthetic-sample'))
        }
        'theme' {
            return @('-Package', $packagePath, '-OutDir', $suiteDir, '-Workspace', (Join-Path $suiteDir 'theme-workspace'))
        }
        'embedded' {
            $a = @('-SmartZipExe', (Join-Path $packagePath 'SmartZip.exe'), '-SevenZip', (Join-Path $packagePath '7-zip\7z.exe'))
            $ahk2 = Join-Path $PSScriptRoot 'Ahk2Exe.exe'; $ahk = Join-Path $PSScriptRoot 'AutoHotkey64.exe'
            if (Test-Path -LiteralPath $ahk2) { $a += @('-Ahk2Exe', $ahk2) }
            if (Test-Path -LiteralPath $ahk) { $a += @('-AutoHotkey', $ahk) }
            return $a
        }
        'rar' {
            return @('-SmartZipExe', (Join-Path $packagePath 'SmartZip.exe'), '-SevenZip', (Join-Path $packagePath '7-zip\7z.exe'), '-Rar', 'C:\Program Files\WinRAR\Rar.exe', '-Ahk2Exe', (Join-Path $PSScriptRoot 'Ahk2Exe.exe'), '-AutoHotkey', (Join-Path $PSScriptRoot 'AutoHotkey64.exe'))
        }
        default {
            return @('-Package', $packagePath, '-OutDir', (Join-Path $suiteDir 'work'))
        }
    }
}

# Optional harness helpers in VM (dismiss toast once, set env).
if (Test-Path -LiteralPath (Join-Path $PSScriptRoot 'write-env.ps1')) {
    try { & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $PSScriptRoot 'write-env.ps1') | Out-Null } catch { }
}
if (Test-Path -LiteralPath (Join-Path $PSScriptRoot 'dismiss-toast.ps1')) {
    try {
        $dismissLog = Join-Path $OutDir 'dismiss.log'
        $p = Start-Process -FilePath 'powershell.exe' -ArgumentList ((@('-NoProfile', '-STA', '-ExecutionPolicy', 'Bypass', '-File', (Join-Path $PSScriptRoot 'dismiss-toast.ps1')) | ForEach-Object { Quote-Arg $_ }) -join ' ') -PassThru -WindowStyle Hidden -RedirectStandardOutput $dismissLog -RedirectStandardError ($dismissLog + '.err')
        if (!$p.WaitForExit(15000)) { try { $p.Kill() } catch { } }
    } catch { }
}

$results = New-Object System.Collections.ArrayList
$covered = New-Object System.Collections.ArrayList
$totalPass = 0; $totalFail = 0; $totalSkip = 0; $failedSuites = 0
foreach ($suite in $suites) {
    if ($suite.Mode -eq 'covered') {
        [void]$covered.Add([pscustomobject]@{ name = $suite.Name; file = $suite.File; coveredBy = $suite.CoveredBy })
        continue
    }
    if (!(Test-Selected $suite)) { continue }
    $scriptPath = Join-Path $PSScriptRoot $suite.File
    if (!(Test-Path -LiteralPath $scriptPath)) {
        [void]$results.Add([pscustomobject]@{ name = $suite.Name; file = $suite.File; status = 'FAIL'; exit = -2; pass = 0; fail = 1; skip = 0; sec = 0; detail = 'script missing' })
        $totalFail++; $failedSuites++
        Write-Host ("[RUN] " + $suite.Name + " FAIL script missing")
        continue
    }
    $prereq = Test-SuitePrereq $suite
    if (!$prereq.Ok) {
        [void]$results.Add([pscustomobject]@{ name = $suite.Name; file = $suite.File; status = 'SKIPPED_PREREQ'; exit = 0; pass = 0; fail = 0; skip = 0; sec = 0; detail = $prereq.Reason })
        Write-Host ("[SKIP] " + $suite.Name + " : " + $prereq.Reason)
        continue
    }
    $suiteDir = Join-Path $suitesDir $suite.Name
    New-Item -ItemType Directory -Path $suiteDir -Force | Out-Null
    $logPath = Join-Path $suiteDir 'suite.log'
    $errPath = Join-Path $suiteDir 'suite.err.log'
    $argsList = Build-SuiteArgs $suite $suiteDir
    $sta = @('ui', 'preview', 'theme', 'embedded') -contains $suite.Mode -or $suite.Name -match 'ui|notify|preview|theme|switches'
    $timeout = 1800
    if ($suite.Mode -eq 'selftest') { $timeout = 2400 }
    if ($suite.Name -eq 'preview-auto') { $timeout = 1200 }
    $sw = [Diagnostics.Stopwatch]::StartNew()
    Write-Host ("[RUN ] " + $suite.Name + " ...")
    $run = Invoke-Child $scriptPath $argsList $logPath $errPath $timeout $sta
    $sw.Stop()
    $counts = Parse-Log $suite.Mode $logPath $suiteDir
    $status = 'PASS'
    if ($run.TimedOut -or $run.Code -ne 0 -or $counts.Fail -gt 0) { $status = 'FAIL' }
    if ($status -eq 'FAIL') { $failedSuites++ }
    $totalPass += $counts.Pass; $totalFail += $counts.Fail; $totalSkip += $counts.Skip
    $detail = ''
    if ($run.TimedOut) { $detail = 'timeout' }
    elseif ($counts.Fail -gt 0 -and $run.Code -eq 0) { $detail = 'case failures despite exit 0' }
    [void]$results.Add([pscustomobject]@{ name = $suite.Name; file = $suite.File; status = $status; exit = $run.Code; pass = $counts.Pass; fail = $counts.Fail; skip = $counts.Skip; sec = [int]$sw.Elapsed.TotalSeconds; detail = $detail; log = $logPath })
    Write-Host ("[DONE] " + $suite.Name + " " + $status + " pass=" + $counts.Pass + " fail=" + $counts.Fail + " skip=" + $counts.Skip + " sec=" + [int]$sw.Elapsed.TotalSeconds)
    Start-Sleep -Seconds 3
}

$summary = [pscustomobject]@{
    timestamp = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
    package = $packagePath
    profile = $Profile
    only = $Only
    sourceRoot = $SourceRoot
    totalSuites = $results.Count
    failedSuites = $failedSuites
    pass = $totalPass
    fail = $totalFail
    skip = $totalSkip
    suites = @($results)
    covered = @($covered)
}
$jsonPath = Join-Path $OutDir 'regression-summary.json'
$summary | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $jsonPath -Encoding UTF8
Write-Host ''
Write-Host '=== REGRESSION SUMMARY ==='
$results | Format-Table name, status, exit, pass, fail, skip, sec, detail -AutoSize | Out-String -Width 220 | Write-Host
Write-Host ("SUITES=" + $results.Count + " FAILED=" + $failedSuites + " PASS=" + $totalPass + " FAIL=" + $totalFail + " SKIP=" + $totalSkip)
Write-Host ("JSON=" + $jsonPath)
try { Remove-Item -LiteralPath (Join-Path $OutDir 'isolation') -Recurse -Force -ErrorAction SilentlyContinue } catch { }
if ($failedSuites -gt 0) { exit 1 }
exit 0
