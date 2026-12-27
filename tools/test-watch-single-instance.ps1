# 下载监视全局单实例与最新版本接管定向测试：
# - 同一时间只允许一个 SmartZip --watch 进程；
# - 同版本/更旧版本在较新监视进程运行时直接退出，不重复监视；
# - 更新版本启动时停止旧监视进程并接管全局互斥量/所有者元数据；
# - 正常退出清理所有者元数据。
# 仅使用隔离工作区与合成配置，不读取真实用户目录、压缩包或密码库。
param(
    [Parameter(Mandatory)][string]$Package,
    [string]$OutDir = ''
)

$ErrorActionPreference = 'Stop'
# 统一隔离 LOCALAPPDATA/TEMP，测试不得写入真实用户预览缓存目录。
. (Join-Path $PSScriptRoot 'isolate-test-env.ps1')
$null = Initialize-TestIsolation -Name 'test-watch-single-instance'
# 测试夹具删除走永久删除，避免污染真实回收站（产品正常运行时无此变量）。
$env:SMARTZIP_TEST_PERMANENT_DELETE = '1'
. (Join-Path $PSScriptRoot 'watch-test-session.ps1')
Start-SmartZipWatchTestSession

$packagePath = (Resolve-Path -LiteralPath $Package).Path
if (!$OutDir) { $OutDir = Join-Path ([IO.Path]::GetTempPath()) ('sz-watch-single-' + [guid]::NewGuid().ToString('N')) }
$OutDir = [IO.Path]::GetFullPath($OutDir)
if (Test-Path -LiteralPath $OutDir) { Remove-Item -LiteralPath $OutDir -Recurse -Force }
New-Item -ItemType Directory -Path $OutDir -Force | Out-Null
$enc = New-Object System.Text.UTF8Encoding($false)

function Read-Text([string]$path) {
    if (!(Test-Path -LiteralPath $path)) { return '' }
    for ($attempt = 0; $attempt -lt 20; $attempt++) {
        try {
            $share = [IO.FileShare]::ReadWrite -bor [IO.FileShare]::Delete
            $stream = [IO.File]::Open($path, [IO.FileMode]::Open, [IO.FileAccess]::Read, $share)
            try {
                $reader = New-Object IO.StreamReader($stream, [Text.Encoding]::UTF8)
                try { return $reader.ReadToEnd() } finally { $reader.Dispose() }
            } finally { $stream.Dispose() }
        } catch [IO.IOException] { Start-Sleep -Milliseconds 30 }
    }
    return ''
}

function New-Workspace([string]$name) {
    $root = Join-Path $OutDir $name
    $ws = Join-Path $root 'workspace'
    $dl = Join-Path $root 'downloads'
    $local = Join-Path $root 'localappdata'
    New-Item -ItemType Directory -Path $ws, $dl, (Join-Path $local 'SmartZip') -Force | Out-Null
    Copy-Item -LiteralPath (Join-Path $packagePath 'SmartZip.exe') (Join-Path $ws 'SmartZip.exe') -Force
    Copy-Item -LiteralPath (Join-Path $packagePath '7-zip') (Join-Path $ws '7-zip') -Recurse -Force
    $ini = @"
[set]
zipDir=$ws\7-zip
icon=
autoUpdate=0
resultNotify=0
openFolderAfter=0
mojibakeFix=0
winrarFallback=0
bsdtarFallback=0
extractToSameNameFolder=0
extractPrecheck=0
delSource=0
addDir2Pass=0
dynamicPassSort=1
autoAddPass=0
logLevel=5
watchEnabled=1
watchAuto=1
watchSilent=1
watchNotifyStartup=0
watchNotifyExtractStart=0
watchNotifyExtractDone=0
watchRecursive=1
watchInterval=5
watchStable=3
[watchDirs]
1=$dl
"@
    [IO.File]::WriteAllText((Join-Path $ws 'SmartZip.ini'), $ini + "`r`n", $enc)
    return [pscustomobject]@{
        Root = $root
        Workspace = $ws
        Downloads = $dl
        Local = $local
        Exe = Join-Path $ws 'SmartZip.exe'
        Log = Join-Path $local 'SmartZip\watch.log'
    }
}

function Start-WatcherAt($w) {
    $oldLocal = $env:LOCALAPPDATA
    $env:LOCALAPPDATA = $w.Local
    try {
        return Start-Process -FilePath $w.Exe -ArgumentList '--watch' -WorkingDirectory $w.Workspace -PassThru -WindowStyle Hidden
    } finally {
        $env:LOCALAPPDATA = $oldLocal
    }
}

function Get-OwnerRaw {
    try { return [string](Get-ItemProperty -LiteralPath 'HKCU:\Software\SmartZipWatchOwner' -Name Owner -ErrorAction Stop).Owner } catch { return '' }
}

function Set-OwnerRaw([string]$raw) {
    if (!$raw) { try { Remove-ItemProperty -LiteralPath 'HKCU:\Software\SmartZipWatchOwner' -Name Owner -ErrorAction SilentlyContinue } catch {} ; return }
    if (!(Test-Path -LiteralPath 'HKCU:\Software\SmartZipWatchOwner')) { New-Item -Path 'HKCU:\Software\SmartZipWatchOwner' -Force | Out-Null }
    Set-ItemProperty -LiteralPath 'HKCU:\Software\SmartZipWatchOwner' -Name Owner -Value $raw
}

function Wait-Until([scriptblock]$probe, [int]$seconds) {
    $deadline = [DateTime]::UtcNow.AddSeconds($seconds)
    while ([DateTime]::UtcNow -lt $deadline) {
        try { if (& $probe) { return $true } } catch { }
        Start-Sleep -Milliseconds 100
    }
    try { return [bool](& $probe) } catch { return $false }
}

function Get-WatchProcesses {
    return @(Get-SmartZipWatchProcesses | Where-Object { $_.Name -eq 'SmartZip.exe' })
}

$failed = 0
function Report([string]$name, [bool]$ok, [string]$detail) {
    Write-Output ("CASE|$name|" + $(if ($ok) { 'PASS' } else { 'FAIL' }) + "|$detail")
    if (!$ok) { $script:failed++ }
}

$wpA = $null; $wpB = $null; $wpC = $null; $wpD = $null
try {
    try { Remove-ItemProperty -LiteralPath 'HKCU:\Software\SmartZipWatchOwner' -Name Owner -ErrorAction SilentlyContinue } catch {}
    $a = New-Workspace 'a'
    $b = New-Workspace 'b'
    $c = New-Workspace 'c'
    $d = New-Workspace 'd'

    # ---------- 1: 首个监视进程启动并写入所有者元数据 ----------
    $wpA = Start-WatcherAt $a
    $started = Wait-Until { $raw = Get-OwnerRaw; $f = $raw -split '\|'; $f.Length -ge 5 -and $f[2] -eq [string]$wpA.Id } 10
    $ownerA = Get-OwnerRaw
    $wpAlive = -not $wpA.HasExited
    $procs = @(Get-WatchProcesses)
    $logA = Read-Text $a.Log
    Report 'first_watcher_starts_and_claims' ($started -and $wpAlive -and ($procs.Count -eq 1) -and ($logA -match '目录监视已启动')) ("alive=$wpAlive procs=$($procs.Count) owner=$ownerA")

    # ---------- 2: 同版本第二个实例被拒绝，不重复监视 ----------
    $rawBeforeB = Get-OwnerRaw
    $wpB = Start-WatcherAt $b
    $bExited = $wpB.WaitForExit(6000)
    $logB = Read-Text $b.Log
    $ownerA2 = Get-OwnerRaw
    $procs = @(Get-WatchProcesses)
    $ownerKept = ($ownerA2 -eq $rawBeforeB) -and ((($ownerA2 -split '\|')[2]) -eq [string]$wpA.Id)
    Report 'same_version_duplicate_refused' ($bExited -and ($logB -match '已有相同或更新版本的 SmartZip 下载监视在运行') -and $ownerKept -and (-not $wpA.HasExited) -and ($procs.Count -eq 1)) ("exited=$bExited procs=$($procs.Count) log=$($logB.Trim())")

    # ---------- 3: 较旧版本不能停掉较新监视进程 ----------
    $rawSaved = Get-OwnerRaw
    $fields = $rawSaved -split '\|'
    $fakeNewer = @('9.9.9', '999', $fields[2], $fields[3], $fields[4]) -join '|'
    Set-OwnerRaw $fakeNewer
    $wpC = Start-WatcherAt $c
    $cExited = $wpC.WaitForExit(6000)
    $logC = Read-Text $c.Log
    $procs = @(Get-WatchProcesses)
    $ownerAfterC = Get-OwnerRaw
    Set-OwnerRaw $rawSaved
    Report 'older_version_cannot_take_over_newer' ($cExited -and ($logC -match '已有相同或更新版本的 SmartZip 下载监视在运行') -and (-not $wpA.HasExited) -and ($ownerAfterC -eq $fakeNewer) -and ($procs.Count -eq 1)) ("exited=$cExited aliveA=$(-not $wpA.HasExited) procs=$($procs.Count) log=$($logC.Trim())")

    # ---------- 4: 更新版本停止旧监视进程并接管 ----------
    $rawSaved = Get-OwnerRaw
    $fields = $rawSaved -split '\|'
    $fakeOlder = @('1.0.0', '1', $fields[2], $fields[3], $fields[4]) -join '|'
    Set-OwnerRaw $fakeOlder
    $wpD = Start-WatcherAt $d
    $tookOver = Wait-Until { $raw = Get-OwnerRaw; $f = $raw -split '\|'; $f.Length -ge 5 -and $f[2] -eq [string]$wpD.Id } 10
    $aExited = $wpA.WaitForExit(4000)
    $logDStarted = Wait-Until { (Read-Text $d.Log) -match '目录监视已启动' } 5
    $logD = Read-Text $d.Log
    $procs = @(Get-WatchProcesses)
    Report 'newer_version_stops_old_and_takes_over' ($tookOver -and $aExited -and (-not $wpD.HasExited) -and $logDStarted -and ($procs.Count -eq 1)) ("tookOver=$tookOver aExited=$aExited aliveD=$(-not $wpD.HasExited) procs=$($procs.Count) logD=$($logD.Trim())")

    # ---------- 5: 正常退出清理所有者元数据，且不残留监视进程 ----------
    Stop-SmartZipWatchProcesses
    $allStopped = Wait-Until { @(Get-WatchProcesses).Count -eq 0 } 5
    $ownerCleared = Wait-Until { !(Get-OwnerRaw) } 3
    $logD2 = Read-Text $d.Log
    Report 'graceful_stop_clears_owner' ($allStopped -and $ownerCleared -and ($logD2 -match '目录监视已停止')) ("stopped=$allStopped ownerCleared=$ownerCleared log=$($logD2.Trim())")
} finally {
    foreach ($w in @($wpA, $wpB, $wpC, $wpD)) {
        if ($w -and -not $w.HasExited) { try { $w.Kill() } catch {} }
    }
    Stop-SmartZipWatchProcesses
    try { Remove-ItemProperty -LiteralPath 'HKCU:\Software\SmartZipWatchOwner' -Name Owner -ErrorAction SilentlyContinue } catch {}
}

if ($failed -gt 0) { exit 1 }
