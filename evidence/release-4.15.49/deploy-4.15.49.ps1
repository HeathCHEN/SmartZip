param(
    [string]$Package = 'Releases\SmartZip_4.15.49',
    [string]$DeployDir = 'F:\系统软件\SmartZip',
    [string]$EvidenceDir = 'evidence\release-4.15.49'
)
$ErrorActionPreference = 'Stop'
$repo = (Get-Location).Path
$pkg = (Resolve-Path -LiteralPath $Package).Path
$deploy = (Resolve-Path -LiteralPath $DeployDir).Path
New-Item -ItemType Directory -Path $EvidenceDir -Force | Out-Null
$ev = (Resolve-Path -LiteralPath $EvidenceDir).Path
function Get-Sha([string]$p) { if (Test-Path -LiteralPath $p) { (Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash.ToUpperInvariant() } else { '' } }
function Read-IniMap([string]$path) {
    $map = [ordered]@{}
    $section = ''
    foreach ($line in [IO.File]::ReadAllLines($path)) {
        $t = $line.Trim()
        if ($t -match '^\[(.+)\]$') { $section = $Matches[1]; continue }
        if ($t -match '^([^=]+)=(.*)$') { $map["$section|$($Matches[1].Trim())"] = $Matches[2] }
    }
    return $map
}
function Write-Log([string]$path, [string[]]$lines) { [IO.File]::WriteAllLines($path, $lines, (New-Object Text.UTF8Encoding($false))) }

$pkgExe = Join-Path $pkg 'SmartZip.exe'
$pkgSettings = Join-Path $pkg 'SmartZip.Settings.exe'
$pkgMenu = Join-Path $pkg 'Contextmenu.exe'
$deployPrefix = $deploy.TrimEnd('\') + '\'
$ownerIni = Join-Path $deploy 'SmartZip.ini'
$dataDir = Join-Path $env:LOCALAPPDATA 'SmartZip'
$statePath = Join-Path $dataDir 'watch-state.txt'
$recordsPath = Join-Path $dataDir 'watch-records.txt'
$logPath = Join-Path $dataDir 'watch.log'

# 0) Pre-state
$preLines = New-Object System.Collections.Generic.List[string]
$preLines.Add('Deploy pre-state (4.15.49)')
$preLines.Add(('time=' + (Get-Date -Format o)))
$preLines.Add(('package=' + $pkg))
$preLines.Add(('zip_sha256=' + (Get-Sha (Join-Path (Split-Path $pkg -Parent) 'SmartZip_4.15.49.zip'))))
$preLines.Add(('package_SmartZip.exe_sha256=' + (Get-Sha $pkgExe)))
$preLines.Add(('package_SmartZip.Settings.exe_sha256=' + (Get-Sha $pkgSettings)))
$preLines.Add(('package_Contextmenu.exe_sha256=' + (Get-Sha $pkgMenu)))
$preProcs = @(Get-Process SmartZip, 'SmartZip.Settings', Contextmenu -ErrorAction SilentlyContinue | Where-Object { try { $_.Path -and ([IO.Path]::GetFullPath($_.Path)).StartsWith($deployPrefix, [StringComparison]::OrdinalIgnoreCase) } catch { $false } })
$watchWasRunning = $false
foreach ($p in $preProcs) {
    $cmd = ''
    try { $cmd = (Get-CimInstance Win32_Process -Filter "ProcessId=$($p.Id)").CommandLine } catch {}
    $preLines.Add(("proc pid=$($p.Id) name=$($p.ProcessName) cmd=$cmd"))
    if ($p.ProcessName -eq 'SmartZip' -and $cmd -match '--watch') { $watchWasRunning = $true }
}
$iniBefore = Read-IniMap $ownerIni
$preLines.Add(('owner_ini_sha256_before=' + (Get-Sha $ownerIni)))
$preLines.Add(('owner_ini_key_count_before=' + $iniBefore.Count))
if ($iniBefore.Contains('temp|version')) { $preLines.Add(('owner_ini_temp_version_before=' + $iniBefore['temp|version'])) }
$stateBefore = Get-Sha $statePath
$recordsBefore = Get-Sha $recordsPath
$preLines.Add(('watch-state_sha256_before=' + $stateBefore))
$preLines.Add(('watch-records_sha256_before=' + $recordsBefore))
$preLines.Add(('watcher_running_before=' + $watchWasRunning))
# Save a copy of pre-deploy watch state (real user data backup, kept in evidence only).
if (Test-Path -LiteralPath $statePath) { Copy-Item -LiteralPath $statePath -Destination (Join-Path $ev 'watch-state-before.txt') -Force }
$preLogLines = @()
if (Test-Path -LiteralPath $logPath) { $preLogLines = @(Get-Content -LiteralPath $logPath -Encoding UTF8 -Tail 20) }
Write-Log (Join-Path $ev 'deploy-pre.txt') $preLines.ToArray()
Write-Log (Join-Path $ev 'watch-log-before-tail.txt') $preLogLines

# 1) Graceful stop
Write-Host '[1/7] Graceful stop...'
$stopScript = Join-Path $ev 'stop-real-smartzip.ps1'
$stopSource = Join-Path (Join-Path $repo 'evidence\release-4.15.5') 'stop-real-smartzip.ps1'
if (!(Test-Path -LiteralPath $stopSource)) { $stopSource = 'C:/Users/Administrator/orca/workspaces/SmartZip/smartzip-embedded/build/item312-regression/deploy/stop-real-smartzip.ps1' }
Copy-Item -LiteralPath $stopSource -Destination $stopScript -Force
$stopOut = & pwsh -NoProfile -ExecutionPolicy Bypass -File $stopScript -DeployDir $deploy 2>&1 | Out-String
$stopExit = $LASTEXITCODE
[IO.File]::WriteAllText((Join-Path $ev 'deploy-stop.log'), $stopOut, (New-Object Text.UTF8Encoding($false)))
Write-Host $stopOut
if ($stopExit -ne 0) { throw "Graceful stop failed (exit $stopExit)" }

# 2) Backup deployed files + owner ini
Write-Host '[2/7] Backup...'
$stamp = Get-Date -Format 'yyyyMMdd_HHmmss'
$backup = Join-Path $deploy ('backup_before_4.15.49_' + $stamp)
New-Item -ItemType Directory -Path $backup -Force | Out-Null
foreach ($f in @('SmartZip.exe', 'SmartZip.Settings.exe', 'Contextmenu.exe', 'SmartZip.ini', 'Update.ps1', 'README.md', 'ini.md', '功能说明.md', 'SmartZip-Agent.md')) {
    $src = Join-Path $deploy $f
    if (Test-Path -LiteralPath $src) { Copy-Item -LiteralPath $src -Destination (Join-Path $backup $f) -Force }
}
$backupIniHash = Get-Sha (Join-Path $backup 'SmartZip.ini')
if ($backupIniHash -ne (Get-Sha $ownerIni)) { throw 'Backup ini hash mismatch' }

# 3) Copy package files (do not overwrite SmartZip.ini; keep existing 7-zip)
Write-Host '[3/7] Copy files...'
$copyFiles = @('SmartZip.exe', 'SmartZip.Settings.exe', 'Contextmenu.exe', 'ico.ico', 'LICENSE', 'README.md', 'ini.md', 'Update.ps1', '功能说明.md', 'SmartZip-Agent.md')
foreach ($f in $copyFiles) {
    $src = Join-Path $pkg $f
    if (Test-Path -LiteralPath $src) { Copy-Item -LiteralPath $src -Destination (Join-Path $deploy $f) -Force }
}
foreach ($f in @('日文乱码处理软件.exe', 'tar.exe')) {
    $src = Join-Path $pkg $f
    if (Test-Path -LiteralPath $src) { Copy-Item -LiteralPath $src -Destination (Join-Path $deploy $f) -Force }
}
if (Test-Path -LiteralPath (Join-Path $pkg 'pic')) {
    $targetPic = Join-Path $deploy 'pic'
    New-Item -ItemType Directory -Path $targetPic -Force | Out-Null
    Get-ChildItem -LiteralPath (Join-Path $pkg 'pic') -File -ErrorAction SilentlyContinue | Copy-Item -Destination $targetPic -Force
}

# 4) Migrate owner ini (only version should change)
Write-Host '[4/7] Migrate owner ini...'
$p = Start-Process -FilePath (Join-Path $deploy 'SmartZip.exe') -ArgumentList @('x', '__nonexistent__') -WorkingDirectory $deploy -Wait -PassThru -WindowStyle Hidden
$iniMigrateExit = $p.ExitCode

# 5) Prevent old-version leftover inner archives inside E:\Downloads\C6576 from being re-extracted as new downloads:
#    mark that existing extracted folder as an output root in watch-state (preserve user files; backup saved in evidence).
Write-Host '[5/7] Guard old leftover output folder...'
$guardDir = 'E:\Downloads\C6576'
$guardAdded = $false
if (Test-Path -LiteralPath $guardDir) {
    $stateText = if (Test-Path -LiteralPath $statePath) { [IO.File]::ReadAllText($statePath, [Text.Encoding]::UTF8) } else { "version`t1`n" }
    if ($stateText -notmatch '(?m)^output\tE:\\Downloads\\C6576\t') {
        if ($stateText.Length -gt 0 -and -not $stateText.EndsWith("`n")) { $stateText += "`n" }
        $stateText += "output`t$guardDir`t" + (Get-Date -Format 'yyyy-MM-dd HH:mm:ss') + "`n"
        $tmpState = $statePath + '.tmp.' + [guid]::NewGuid().ToString('N')
        [IO.File]::WriteAllText($tmpState, $stateText, (New-Object Text.UTF8Encoding($false)))
        Move-Item -LiteralPath $tmpState -Destination $statePath -Force
        $guardAdded = $true
    }
}

# 6) Start watcher if watchEnabled=1 (owner's watcher was intentionally stopped waiting for fixed build)
Write-Host '[6/7] Start watcher and verify...'
$watchEnabled = $iniBefore.Contains('set|watchEnabled') -and $iniBefore['set|watchEnabled'] -eq '1'
$startWatcher = $watchWasRunning -or $watchEnabled
if ($startWatcher) {
    Start-Process -FilePath (Join-Path $deploy 'SmartZip.exe') -ArgumentList '--watch' -WorkingDirectory $deploy | Out-Null
    Start-Sleep -Seconds 6
}
$watchPidFile = Join-Path $dataDir 'watch.pid'
$watchPid = if (Test-Path -LiteralPath $watchPidFile) { ([IO.File]::ReadAllText($watchPidFile)).Trim() } else { '' }
$watchAlive = $false
if ($watchPid -and ($watchPid -as [int])) { $watchAlive = [bool](Get-Process -Id ([int]$watchPid) -ErrorAction SilentlyContinue) }
$watchMode = if (Test-Path -LiteralPath (Join-Path $dataDir 'watch-mode.txt')) { ([IO.File]::ReadAllText((Join-Path $dataDir 'watch-mode.txt'))).Trim() } else { '' }
Start-Sleep -Seconds 2
$postLogLines = if (Test-Path -LiteralPath $logPath) { @(Get-Content -LiteralPath $logPath -Encoding UTF8 -Tail 30) } else { @() }
$badExtract = @($postLogLines | Where-Object { $_ -match 'C6576\(0[12]\)' -or $_ -match '开始自动解压: .*\\C6576\\' })
$recordsAfter = Get-Sha $recordsPath
$stateAfter = Get-Sha $statePath

# 7) Verify hashes/version/ini diff/markers/info/processes
Write-Host '[7/7] Write verification...'
$afterLines = New-Object System.Collections.Generic.List[string]
$afterLines.Add('Deploy verification (4.15.49)')
$afterLines.Add(('time=' + (Get-Date -Format o)))
$afterLines.Add(('package=' + $pkg))
$afterLines.Add(('package_zip_sha256=' + (Get-Sha (Join-Path (Split-Path $pkg -Parent) 'SmartZip_4.15.49.zip'))))
$afterLines.Add(('deployed_dir=' + $deploy))
$afterLines.Add(('backup=' + $backup))
$afterLines.Add(('backup_ini_sha256=' + $backupIniHash))
$afterLines.Add(('ini_migrate_exit=' + $iniMigrateExit))
foreach ($pair in @(
    @('SmartZip.exe', 'SmartZip.exe'),
    @('SmartZip.Settings.exe', 'SmartZip.Settings.exe'),
    @('Contextmenu.exe', 'Contextmenu.exe'),
    @('SmartZip-Agent.md', 'SmartZip-Agent.md'),
    @('README.md', 'README.md'),
    @('ini.md', 'ini.md'),
    @('功能说明.md', '功能说明.md')
)) {
    $pkgHash = Get-Sha (Join-Path $pkg $pair[0])
    $depHash = Get-Sha (Join-Path $deploy $pair[1])
    $afterLines.Add(("deployed|$($pair[1])|$depHash|package_match=$($pkgHash -eq $depHash)"))
}
$exeInfo = (Get-Item -LiteralPath (Join-Path $deploy 'SmartZip.exe')).VersionInfo
$menuInfo = (Get-Item -LiteralPath (Join-Path $deploy 'Contextmenu.exe')).VersionInfo
$afterLines.Add(("deployed_version|SmartZip.exe|FileVersion=$($exeInfo.FileVersion)|ProductVersion=$($exeInfo.ProductVersion)"))
$afterLines.Add(("deployed_version|Contextmenu.exe|FileVersion=$($menuInfo.FileVersion)|ProductVersion=$($menuInfo.ProductVersion)"))

$iniAfter = Read-IniMap $ownerIni
$changed = @()
foreach ($k in $iniBefore.Keys) {
    if ((-not $iniAfter.Contains($k)) -or ($iniAfter[$k] -ne $iniBefore[$k])) { $changed += $k }
}
$added = @($iniAfter.Keys | Where-Object { -not $iniBefore.Contains($_) })
$afterLines.Add(('owner_ini_changed_keys=' + ($changed -join ',')))
$afterLines.Add(('owner_ini_missing_old_keys=' + (@($iniBefore.Keys | Where-Object { -not $iniAfter.Contains($_) }) -join ',')))
$afterLines.Add(('owner_ini_added_keys=' + ($added -join ',')))
$afterLines.Add(('owner_ini_key_count_after=' + $iniAfter.Count))
$afterLines.Add(('owner_ini_temp_version_after=' + $(if ($iniAfter.Contains('temp|version')) { $iniAfter['temp|version'] } else { '' })))
$afterLines.Add(('owner_ini_sha256_after=' + (Get-Sha $ownerIni)))

$afterLines.Add(('watch-state_sha256_before=' + $stateBefore))
$afterLines.Add(('watch-state_sha256_after=' + $stateAfter))
$afterLines.Add(('watch-records_sha256_before=' + $recordsBefore))
$afterLines.Add(('watch-records_sha256_after=' + $recordsAfter))
$afterLines.Add(('watch_state_guard_dir=' + $guardDir))
$afterLines.Add(('watch_state_guard_added=' + $guardAdded))
$afterLines.Add(('watcher_was_running_before=' + $watchWasRunning))
$afterLines.Add(('watcher_pid=' + $watchPid))
$afterLines.Add(('watcher_alive=' + $watchAlive))
$afterLines.Add(('watch-mode=' + ($watchMode -replace "`r?`n", ' ')))
$afterLines.Add(('post_start_bad_c6576_extract_lines=' + $badExtract.Count))

$markers = @('watchShowChain','NotifyWatchCopyStage','NotifyCopyDone','WatchLayerEnter','WatchProgressPath','WatchOwner','WatchClaimOwnership','WatchIntermediateTrack','WatchTrayTip','VolumeMeta','HasFileMagic','sfxStub','VerifyPasswordFor','Run7zStreamProbe','StreamConfirmsMatch','RunBoundedEntryTest')
$exeText = [Text.Encoding]::UTF8.GetString([IO.File]::ReadAllBytes((Join-Path $deploy 'SmartZip.exe')))
foreach ($m in $markers) { $afterLines.Add(("exe_marker|$m|count=" + ([regex]::Matches($exeText, [regex]::Escape($m))).Count)) }
$settingsText = [Text.Encoding]::UTF8.GetString([IO.File]::ReadAllBytes((Join-Path $deploy 'SmartZip.Settings.exe')))
foreach ($m in @('watchShowChain','ShowChainVisible','SmartZip 4.15.49')) { $afterLines.Add(("settings_exe_marker|$m|count=" + ([regex]::Matches($settingsText, [regex]::Escape($m))).Count)) }

$infoPath = Join-Path $ev 'deployed-info.json'
if (Test-Path -LiteralPath $infoPath) { Remove-Item -LiteralPath $infoPath -Force }
$r = Start-Process -FilePath (Join-Path $deploy 'SmartZip.exe') -ArgumentList @('info', "--result=$infoPath") -WorkingDirectory $deploy -PassThru -WindowStyle Hidden -Wait
$afterLines.Add(('deployed_info_exit=' + $r.ExitCode))
if (Test-Path -LiteralPath $infoPath) { $afterLines.Add(('deployed_info=' + ([IO.File]::ReadAllText($infoPath, [Text.Encoding]::UTF8)).Trim())) }

Add-Type -ErrorAction SilentlyContinue -TypeDefinition @'
using System; using System.Collections.Generic; using System.Runtime.InteropServices;
public static class SzDeployWin156 {
    public delegate bool EnumProc(IntPtr h, IntPtr l);
    [DllImport("user32.dll")] static extern bool EnumWindows(EnumProc cb, IntPtr l);
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
    [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr h);
    public static int CountVisible(uint[] pids) {
        var set = new HashSet<uint>(pids); int n = 0;
        EnumWindows((h, l) => { uint pid; GetWindowThreadProcessId(h, out pid); if (set.Contains(pid) && IsWindowVisible(h)) n++; return true; }, IntPtr.Zero);
        return n;
    }
}
'@
$depProcs = @(Get-Process SmartZip, 'SmartZip.Settings', Contextmenu -ErrorAction SilentlyContinue | Where-Object { try { $_.Path -and ([IO.Path]::GetFullPath($_.Path)).StartsWith($deployPrefix, [StringComparison]::OrdinalIgnoreCase) } catch { $false } })
$vis = if ($depProcs.Count -gt 0) { [SzDeployWin156]::CountVisible([uint32[]]@($depProcs | ForEach-Object { $_.Id })) } else { 0 }
$afterLines.Add(('deployed_process_count=' + $depProcs.Count))
$afterLines.Add(('visible_deployed_windows=' + $vis))
foreach ($p in $depProcs) {
    $cmd = ''
    try { $cmd = (Get-CimInstance Win32_Process -Filter "ProcessId=$($p.Id)").CommandLine } catch {}
    $afterLines.Add(("deployed_proc pid=$($p.Id) name=$($p.ProcessName) cmd=$cmd"))
}
Write-Log (Join-Path $ev 'deploy-verify.txt') $afterLines.ToArray()
Write-Log (Join-Path $ev 'watch-log-after-tail.txt') $postLogLines
Get-Content -LiteralPath (Join-Path $ev 'deploy-verify.txt') | ForEach-Object { Write-Host $_ }
if ($startWatcher -and -not $watchAlive) { throw 'Watcher did not start after deploy' }
