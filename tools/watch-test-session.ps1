# SmartZip 下载监视测试的单一监视者占用工具。
# 下载监视现在是全局单实例（最新版本接管旧版本）。测试启动真实 watcher 前必须先调用
# Start-SmartZipWatchTestSession：串行化所有 watcher 测试、暂停当前正在运行的监视进程，
# 并在测试进程退出后由后台 watchdog 停掉残留测试 watcher、恢复原监视进程。
# 子进程（selftest.ps1 调起的独立用例）继承 SMARTZIP_WATCH_TEST_SESSION，不会重复接管。

function Get-SmartZipRealLocalAppData {
    $p = ''
    try { $p = [Environment]::GetFolderPath('LocalApplicationData') } catch { }
    if (-not $p) { $p = Join-Path $env:USERPROFILE 'AppData\Local' }
    return $p
}

if (-not ('SmartZipWatchTestWin32' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class SmartZipWatchTestWin32
{
    private delegate bool EnumWindowsProc(IntPtr hWnd, IntPtr lParam);
    [DllImport("user32.dll")] private static extern bool EnumWindows(EnumWindowsProc cb, IntPtr lParam);
    [DllImport("user32.dll")] private static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint pid);
    [DllImport("user32.dll")] private static extern bool PostMessage(IntPtr hWnd, uint msg, IntPtr wParam, IntPtr lParam);
    public static int CloseWindows(int targetPid)
    {
        int count = 0;
        EnumWindows((h, l) =>
        {
            uint pid;
            GetWindowThreadProcessId(h, out pid);
            if (pid == (uint)targetPid)
            {
                PostMessage(h, 0x0010, IntPtr.Zero, IntPtr.Zero);
                count++;
            }
            return true;
        }, IntPtr.Zero);
        return count;
    }
}
'@
}

function Get-SmartZipWatchOwner {
    $owner = $null
    try {
        $raw = (Get-ItemProperty -LiteralPath 'HKCU:\Software\SmartZipWatchOwner' -Name Owner -ErrorAction Stop).Owner
        if ($raw) {
            $fields = $raw -split '\|'
            if ($fields.Length -ge 5) {
                $procId = 0
                [void][int]::TryParse($fields[2], [ref]$procId)
                if ($procId -gt 0) {
                    $proc = Get-Process -Id $procId -ErrorAction SilentlyContinue
                    if ($proc -and $proc.ProcessName -match '^(SmartZip|AutoHotkey64|AutoHotkey32)$') {
                        $owner = [pscustomobject]@{
                            Pid = $procId
                            Version = $fields[0]
                            Build = $fields[1]
                            Exe = $fields[3]
                            Started = $fields[4]
                            Legacy = $false
                        }
                    }
                }
            }
        }
    } catch { }
    if ($owner) { return $owner }
    $pidFile = Join-Path (Get-SmartZipRealLocalAppData) 'SmartZip\watch.pid'
    if (Test-Path -LiteralPath $pidFile) {
        $procId = 0
        try { $procId = [int]((Get-Content -LiteralPath $pidFile -Raw).Trim()) } catch { }
        if ($procId -gt 0) {
            $proc = Get-Process -Id $procId -ErrorAction SilentlyContinue
            if ($proc -and $proc.ProcessName -match '^(SmartZip|AutoHotkey64|AutoHotkey32)$') {
                $exe = ''
                try { $exe = $proc.Path } catch { }
                $ver = ''
                if ($exe -and (Test-Path -LiteralPath $exe)) {
                    try { $ver = (Get-Item -LiteralPath $exe).VersionInfo.FileVersion } catch { }
                }
                $owner = [pscustomobject]@{
                    Pid = $procId
                    Version = $ver
                    Build = '0'
                    Exe = $exe
                    Started = ''
                    Legacy = $true
                }
            }
        }
    }
    return $owner
}

function Get-SmartZipWatchProcesses {
    $all = @()
    try {
        $all = @(Get-CimInstance Win32_Process -Filter "Name='SmartZip.exe' OR Name='AutoHotkey64.exe' OR Name='AutoHotkey32.exe'" -ErrorAction Stop)
    } catch {
        try {
            $all = @(Get-WmiObject -Class Win32_Process -Filter "Name='SmartZip.exe' OR Name='AutoHotkey64.exe' OR Name='AutoHotkey32.exe'" -ErrorAction Stop)
        } catch { $all = @() }
    }
    return @($all | Where-Object { $_.CommandLine -and $_.CommandLine -match '--watch(\s|$)' })
}

function Stop-SmartZipWatchProcesses {
    $procs = @(Get-SmartZipWatchProcesses)
    if (-not $procs.Count) { return }
    foreach ($p in $procs) {
        try { [void][SmartZipWatchTestWin32]::CloseWindows([int]$p.ProcessId) } catch { }
    }
    $deadline = (Get-Date).AddSeconds(3)
    while ((Get-Date) -lt $deadline) {
        $alive = @($procs | Where-Object { Get-Process -Id $_.ProcessId -ErrorAction SilentlyContinue })
        if (-not $alive.Count) { break }
        Start-Sleep -Milliseconds 100
    }
    foreach ($p in $procs) {
        $proc = Get-Process -Id $p.ProcessId -ErrorAction SilentlyContinue
        if ($proc) { try { Stop-Process -Id $proc.Id -Force -ErrorAction Stop } catch { } }
    }
    Start-Sleep -Milliseconds 300
}

function Start-SmartZipWatchTestSession {
    param([int]$LockTimeoutSeconds = 1800, [switch]$AllowNotifications)
    if ($env:SMARTZIP_WATCH_TEST_SESSION) { return }
    $mutexName = 'Local\SmartZip.WatchTestSession'
    $mutex = New-Object System.Threading.Mutex($false, $mutexName)
    $acquired = $false
    try {
        $acquired = $mutex.WaitOne([TimeSpan]::FromSeconds($LockTimeoutSeconds))
    } catch [System.Threading.AbandonedMutexException] {
        $acquired = $true
    }
    if (-not $acquired) {
        try { $mutex.Dispose() } catch { }
        throw '等待其他 SmartZip 监视测试结束超时。'
    }
    $global:SmartZipWatchTestMutex = $mutex
    $sessionId = [guid]::NewGuid().ToString('N')
    $env:SMARTZIP_WATCH_TEST_SESSION = $sessionId
    $owner = Get-SmartZipWatchOwner
    $backup = @{
        session = $sessionId
        hadOwner = ($null -ne $owner)
        pid = 0
        version = ''
        exe = ''
        workingDir = ''
    }
    if ($owner) {
        $backup.pid = $owner.Pid
        $backup.version = $owner.Version
        $backup.exe = $owner.Exe
        $wd = ''
        if ($owner.Exe) { $wd = Split-Path -Parent $owner.Exe }
        if (-not $wd) {
            try { $wd = Split-Path -Parent (Get-Process -Id $owner.Pid -ErrorAction Stop).Path } catch { }
        }
        $backup.workingDir = $wd
    }
    $backupFile = Join-Path ([IO.Path]::GetTempPath()) ('sz-watch-session-' + $sessionId + '.json')
    $backup | ConvertTo-Json | Set-Content -LiteralPath $backupFile -Encoding UTF8
    $watchdog = Join-Path $PSScriptRoot 'watch-test-watchdog.ps1'
    $psExe = (Get-Process -Id $PID).Path
    $argLine = '-NoProfile -ExecutionPolicy Bypass -File "' + $watchdog + '" -MutexName "' + $mutexName + '" -BackupFile "' + $backupFile + '"'
    # 测试脚本可能已把 LOCALAPPDATA 切到隔离目录；watchdog 必须用真实用户目录启动，
    # 这样测试结束后恢复的原监视进程才会写回真实 watch.pid/状态，而不是测试临时目录。
    $realLocal = Get-SmartZipRealLocalAppData
    $savedLocal = $env:LOCALAPPDATA
    try {
        $env:LOCALAPPDATA = $realLocal
        $watchdogProc = Start-Process -FilePath $psExe -ArgumentList $argLine -WindowStyle Hidden -PassThru
    } finally {
        $env:LOCALAPPDATA = $savedLocal
    }
    Start-Sleep -Milliseconds 200
    if ($watchdogProc.HasExited) {
        throw '监视测试 watchdog 启动失败。'
    }
    Stop-SmartZipWatchProcesses
    # 默认静音测试 watcher 的托盘/系统通知，避免合成夹具的“开始解压/解压完成”弹到
    # 主人桌面通知中心；需要验证真实 toast 的用例显式传 -AllowNotifications。
    if ($AllowNotifications) {
        Remove-Item Env:SMARTZIP_WATCH_TEST_SILENCE -ErrorAction SilentlyContinue
    } else {
        $env:SMARTZIP_WATCH_TEST_SILENCE = '1'
    }
}
