param([string]$DeployDir = 'F:\系统软件\SmartZip')
$ErrorActionPreference = 'Stop'
Add-Type @'
using System;
using System.Text;
using System.Runtime.InteropServices;
public static class SmartZipDeployStop41555 {
    public delegate bool EnumProc(IntPtr h, IntPtr l);
    [DllImport("user32.dll")] static extern bool EnumWindows(EnumProc cb, IntPtr l);
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
    [DllImport("user32.dll", CharSet=CharSet.Unicode)] static extern int GetWindowText(IntPtr h, StringBuilder sb, int n);
    [DllImport("user32.dll", CharSet=CharSet.Unicode)] static extern int GetClassName(IntPtr h, StringBuilder sb, int n);
    [DllImport("user32.dll")] static extern bool PostMessage(IntPtr h, uint msg, IntPtr w, IntPtr l);
    public static IntPtr FindByPidTitle(uint target, string title) {
        IntPtr found = IntPtr.Zero;
        EnumWindows((h, l) => {
            uint pid; GetWindowThreadProcessId(h, out pid);
            if (pid != target) return true;
            var sb = new StringBuilder(512); GetWindowText(h, sb, 512);
            if (sb.ToString() == title) { found = h; return false; }
            return true;
        }, IntPtr.Zero);
        return found;
    }
    public static IntPtr FindByPidClass(uint target, string cls) {
        IntPtr found = IntPtr.Zero;
        EnumWindows((h, l) => {
            uint pid; GetWindowThreadProcessId(h, out pid);
            if (pid != target) return true;
            var sb = new StringBuilder(128); GetClassName(h, sb, 128);
            if (sb.ToString() == cls) { found = h; return false; }
            return true;
        }, IntPtr.Zero);
        return found;
    }
    public static void Close(IntPtr h) { if (h != IntPtr.Zero) PostMessage(h, 0x0010, IntPtr.Zero, IntPtr.Zero); }
}
'@
$deployPrefix = [IO.Path]::GetFullPath($DeployDir).TrimEnd('\') + '\'
function Get-DeployProcs {
    Get-Process SmartZip, SmartZip.Settings, Contextmenu -ErrorAction SilentlyContinue | Where-Object {
        try { $_.Path -and ([IO.Path]::GetFullPath($_.Path)).StartsWith($deployPrefix, [StringComparison]::OrdinalIgnoreCase) } catch { $false }
    }
}
function Get-Cmd($p) {
    try { return (Get-CimInstance Win32_Process -Filter "ProcessId=$($p.Id)").CommandLine } catch { return '' }
}
$procs = @(Get-DeployProcs)
Write-Output 'BEFORE:'
foreach ($p in $procs) { Write-Output ("  PID {0} {1} cmd={2}" -f $p.Id, $p.ProcessName, (Get-Cmd $p)) }

# 1) Close settings window(s) gracefully.
foreach ($p in @(Get-DeployProcs | Where-Object { $_.ProcessName -eq 'SmartZip.Settings' })) {
    $hwnd = [SmartZipDeployStop41555]::FindByPidTitle([uint32]$p.Id, 'SmartZip 设置')
    if ($hwnd -eq [IntPtr]::Zero) { $hwnd = $p.MainWindowHandle }
    Write-Output ("closing settings PID {0} hwnd={1}" -f $p.Id, $hwnd)
    if ($hwnd -ne [IntPtr]::Zero) { [SmartZipDeployStop41555]::Close($hwnd) } elseif ($p.MainWindowHandle -ne [IntPtr]::Zero) { [void]$p.CloseMainWindow() }
}
$deadline = (Get-Date).AddSeconds(10)
while ((Get-Date) -lt $deadline) {
    $left = @(Get-DeployProcs | Where-Object { $_.ProcessName -eq 'SmartZip.Settings' })
    if (-not $left.Count) { break }
    Start-Sleep -Milliseconds 200
}

# 2) Close main host (settings shell) gracefully.
foreach ($p in @(Get-DeployProcs | Where-Object { $_.ProcessName -eq 'SmartZip' })) {
    $cmd = Get-Cmd $p
    if ($cmd -match '--watch(\s|$)') { continue }
    if ($cmd -match '--watch-notify') { continue }
    $hwnd = [SmartZipDeployStop41555]::FindByPidTitle([uint32]$p.Id, $p.Path)
    Write-Output ("closing main host PID {0} hwnd={1}" -f $p.Id, $hwnd)
    if ($hwnd -ne [IntPtr]::Zero) { [SmartZipDeployStop41555]::Close($hwnd) }
}
Start-Sleep -Seconds 2

# 3) Close notify host (hidden icon host) gracefully.
foreach ($p in @(Get-DeployProcs | Where-Object { $_.ProcessName -eq 'SmartZip' })) {
    $cmd = Get-Cmd $p
    if ($cmd -notmatch '--watch-notify') { continue }
    $hwnd = [SmartZipDeployStop41555]::FindByPidTitle([uint32]$p.Id, $p.Path)
    if ($hwnd -eq [IntPtr]::Zero) { $hwnd = [SmartZipDeployStop41555]::FindByPidClass([uint32]$p.Id, 'AutoHotkey') }
    Write-Output ("closing notify host PID {0} hwnd={1}" -f $p.Id, $hwnd)
    if ($hwnd -ne [IntPtr]::Zero) { [SmartZipDeployStop41555]::Close($hwnd) }
}

# 4) Close watcher gracefully (so it writes stop log and clears pid).
foreach ($p in @(Get-DeployProcs | Where-Object { $_.ProcessName -eq 'SmartZip' })) {
    $cmd = Get-Cmd $p
    if ($cmd -notmatch '--watch(\s|$)') { continue }
    if ($cmd -match '--watch-notify') { continue }
    $hwnd = [SmartZipDeployStop41555]::FindByPidTitle([uint32]$p.Id, 'SmartZip 目录监视')
    Write-Output ("closing watcher PID {0} hwnd={1}" -f $p.Id, $hwnd)
    if ($hwnd -ne [IntPtr]::Zero) { [SmartZipDeployStop41555]::Close($hwnd) }
}
$deadline = (Get-Date).AddSeconds(20)
while ((Get-Date) -lt $deadline) {
    if (-not @(Get-DeployProcs).Count) { break }
    Start-Sleep -Milliseconds 250
}
# 兜底结束无窗口残留的隐藏通知宿主（不持有配置写操作）。
foreach ($p in @(Get-DeployProcs | Where-Object { $_.ProcessName -eq 'SmartZip' })) {
    $cmd = Get-Cmd $p
    if ($cmd -match '--watch-notify') { try { Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue } catch { } }
}
Start-Sleep -Milliseconds 400
$left = @(Get-DeployProcs)
Write-Output ("AFTER remaining={0}" -f $left.Count)
foreach ($p in $left) { Write-Output ("  STILL RUNNING PID {0} {1} cmd={2}" -f $p.Id, $p.ProcessName, (Get-Cmd $p)) }
if ($left.Count) { exit 1 }
exit 0
