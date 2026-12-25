param(
    [Parameter(Mandatory)][string]$MutexName,
    [Parameter(Mandatory)][string]$BackupFile
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'watch-test-session.ps1')

$mutex = New-Object System.Threading.Mutex($false, $MutexName)
try {
    $mutex.WaitOne() | Out-Null
} catch [System.Threading.AbandonedMutexException] {
}

try {
    $backup = $null
    try {
        if (Test-Path -LiteralPath $BackupFile) {
            $backup = Get-Content -LiteralPath $BackupFile -Raw | ConvertFrom-Json
        }
    } catch { }

    # 停掉测试退出前可能残留的 watcher（正常情况下脚本 finally 已自行结束）
    Stop-SmartZipWatchProcesses

    # 强制结束会留下 stale 元数据；恢复原监视进程前先清理。
    try { Remove-ItemProperty -LiteralPath 'HKCU:\Software\SmartZipWatchOwner' -Name Owner -ErrorAction SilentlyContinue } catch { }
    $pidFile = Join-Path (Get-SmartZipRealLocalAppData) 'SmartZip\watch.pid'
    if (Test-Path -LiteralPath $pidFile) {
        try {
            $oldPid = [int]((Get-Content -LiteralPath $pidFile -Raw).Trim())
            if ($oldPid -le 0 -or -not (Get-Process -Id $oldPid -ErrorAction SilentlyContinue)) {
                Remove-Item -LiteralPath $pidFile -Force -ErrorAction SilentlyContinue
            }
        } catch {
            Remove-Item -LiteralPath $pidFile -Force -ErrorAction SilentlyContinue
        }
    }

    if ($backup -and $backup.hadOwner -and $backup.exe -and (Test-Path -LiteralPath $backup.exe)) {
        $wd = $backup.workingDir
        if (-not $wd -or -not (Test-Path -LiteralPath $wd)) { $wd = Split-Path -Parent $backup.exe }
        $realLocal = Get-SmartZipRealLocalAppData
        $savedLocal = $env:LOCALAPPDATA
        try {
            $env:LOCALAPPDATA = $realLocal
            Remove-Item Env:SMARTZIP_WATCH_TEST_SILENCE -ErrorAction SilentlyContinue
            Remove-Item Env:SMARTZIP_WATCH_TEST_SESSION -ErrorAction SilentlyContinue
            Start-Process -FilePath $backup.exe -ArgumentList '--watch' -WorkingDirectory $wd -WindowStyle Hidden | Out-Null
        } finally {
            $env:LOCALAPPDATA = $savedLocal
        }
        $deadline = (Get-Date).AddSeconds(5)
        while ((Get-Date) -lt $deadline) {
            if (Get-SmartZipWatchOwner) { break }
            Start-Sleep -Milliseconds 150
        }
    }
} finally {
    try { if (Test-Path -LiteralPath $BackupFile) { Remove-Item -LiteralPath $BackupFile -Force -ErrorAction SilentlyContinue } } catch { }
    try { $mutex.ReleaseMutex() } catch { }
    try { $mutex.Dispose() } catch { }
}
