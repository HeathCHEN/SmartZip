# 定向无头验证 item 280：下载监视执行 .解压中 改名/恢复、delSource 删除、失败恢复、
# 启动遗留恢复以及产物创建后，是否主动向 Windows Shell 发送精确的变更通知
# （SHCNE_RENAMEITEM / SHCNE_DELETE / SHCNE_CREATE / SHCNE_MKDIR / SHCNE_UPDATEDIR），
# 并且不向无关目录广播。使用合成夹具，不接触真实下载目录或真实压缩包。
param(
    [Parameter(Mandatory)][string]$Package,
    [string]$OutDir = ''
)
$ErrorActionPreference = 'Stop'
# 统一隔离 LOCALAPPDATA/TEMP，测试不得写入真实用户预览缓存目录。
. (Join-Path $PSScriptRoot 'isolate-test-env.ps1')
$null = Initialize-TestIsolation -Name 'test-item280-watch-shell-notify'
# 测试夹具删除走永久删除，避免污染真实回收站（产品正常运行时无此变量）。
$env:SMARTZIP_TEST_PERMANENT_DELETE = '1'
$packagePath = (Resolve-Path -LiteralPath $Package).Path
if (!$OutDir) { $OutDir = Join-Path ([IO.Path]::GetTempPath()) ('sz-item280-' + [guid]::NewGuid().ToString('N')) }
$OutDir = [IO.Path]::GetFullPath($OutDir)
if (Test-Path -LiteralPath $OutDir) { Remove-Item -LiteralPath $OutDir -Recurse -Force }
New-Item -ItemType Directory -Path $OutDir -Force | Out-Null

$ws = Join-Path $OutDir 'workspace'
New-Item -ItemType Directory -Path $ws -Force | Out-Null
Copy-Item -LiteralPath (Join-Path $packagePath 'SmartZip.exe') (Join-Path $ws 'SmartZip.exe') -Force
Copy-Item -LiteralPath (Join-Path $packagePath '7-zip') (Join-Path $ws '7-zip') -Recurse -Force
$exe = Join-Path $ws 'SmartZip.exe'
$sz7 = Join-Path $ws '7-zip\7z.exe'
$local = Join-Path $ws 'localappdata'
New-Item -ItemType Directory -Path $local -Force | Out-Null
$enc = New-Object System.Text.UTF8Encoding($false)
$suffix = [string][char]0x89E3 + [char]0x538B + [char]0x4E2D
$inprogress = '.' + $suffix

# 监听器辅助程序：独立进程主线程持续泵消息（等价于资源管理器持续处理 Shell 通知），
# 通过 SHChangeNotifyRegister 记录本测试目录下收到的真实 Shell 变更事件到文件。
# 非 NewDelivery 模式：wParam 指向两个 PIDL 指针，lParam 是事件 ID。
$listenerCs = @'
using System;
using System.Text;
using System.IO;
using System.Runtime.InteropServices;

public class ShellNotifyListener280 {
    [StructLayout(LayoutKind.Sequential)] struct SHChangeNotifyEntry { public IntPtr pidl; [MarshalAs(UnmanagedType.Bool)] public bool fRecursive; }
    [StructLayout(LayoutKind.Sequential, CharSet=CharSet.Unicode)]
    struct WNDCLASSEX {
        public uint cbSize; public uint style; public IntPtr lpfnWndProc; public int cbClsExtra; public int cbWndExtra;
        public IntPtr hInstance; public IntPtr hIcon; public IntPtr hCursor; public IntPtr hbrBackground;
        public string lpszMenuName; public string lpszClassName; public IntPtr hIconSm;
    }
    [StructLayout(LayoutKind.Sequential)] struct POINT { public int x, y; }
    [StructLayout(LayoutKind.Sequential)] struct MSG { public IntPtr hwnd; public uint message; public IntPtr wParam; public IntPtr lParam; public uint time; public POINT pt; public uint lPrivate; }
    delegate IntPtr WndProcDelegate(IntPtr hWnd, uint msg, IntPtr wParam, IntPtr lParam);

    [DllImport("shell32.dll", CharSet=CharSet.Unicode)] static extern IntPtr SHSimpleIDListFromPath(string path);
    [DllImport("shell32.dll", CharSet=CharSet.Unicode)] static extern bool SHGetPathFromIDListW(IntPtr pidl, StringBuilder path);
    [DllImport("shell32.dll")] static extern uint SHChangeNotifyRegister(IntPtr hwnd, int fSources, int fEvents, int wMsg, int cEntries, ref SHChangeNotifyEntry pshcne);
    [DllImport("shell32.dll")] static extern bool SHChangeNotifyDeregister(uint h);
    [DllImport("user32.dll", CharSet=CharSet.Unicode)] static extern ushort RegisterClassEx(ref WNDCLASSEX wc);
    [DllImport("user32.dll", CharSet=CharSet.Unicode)] static extern IntPtr CreateWindowEx(uint exStyle, string cls, string name, uint style, int x, int y, int w, int h, IntPtr parent, IntPtr menu, IntPtr inst, IntPtr param);
    [DllImport("user32.dll")] static extern bool DestroyWindow(IntPtr h);
    [DllImport("user32.dll")] static extern IntPtr DefWindowProc(IntPtr h, uint m, IntPtr w, IntPtr l);
    [DllImport("user32.dll")] static extern int GetMessage(out MSG msg, IntPtr h, uint min, uint max);
    [DllImport("user32.dll")] static extern bool TranslateMessage(ref MSG msg);
    [DllImport("user32.dll")] static extern IntPtr DispatchMessage(ref MSG msg);
    [DllImport("kernel32.dll", CharSet=CharSet.Unicode)] static extern IntPtr GetModuleHandle(string name);

    static WndProcDelegate del;
    static IntPtr hwnd;
    static FileStream stream;

    static IntPtr WndProc(IntPtr h, uint msg, IntPtr wParam, IntPtr lParam) {
        if (msg == 0x8001) {
            try {
                int lEvent = lParam.ToInt32();
                IntPtr p1 = IntPtr.Zero;
                IntPtr p2 = IntPtr.Zero;
                if (wParam != IntPtr.Zero) {
                    p1 = Marshal.ReadIntPtr(wParam, 0);
                    p2 = Marshal.ReadIntPtr(wParam, IntPtr.Size);
                }
                string line = lEvent.ToString() + "|" + PidlPath(p1) + "|" + PidlPath(p2) + "\n";
                byte[] bytes = Encoding.UTF8.GetBytes(line);
                lock (stream) {
                    stream.Write(bytes, 0, bytes.Length);
                    stream.Flush();
                }
            } catch { }
            return IntPtr.Zero;
        }
        return DefWindowProc(h, msg, wParam, lParam);
    }

    static string PidlPath(IntPtr pidl) {
        if (pidl == IntPtr.Zero) { return ""; }
        StringBuilder sb = new StringBuilder(1024);
        if (SHGetPathFromIDListW(pidl, sb)) { return sb.ToString(); }
        return "";
    }

    public static int Main(string[] args) {
        if (args.Length < 3) { return 2; }
        string root = args[0];
        string eventsFile = args[1];
        string readyFile = args[2];
        stream = new FileStream(eventsFile, FileMode.Create, FileAccess.Write, FileShare.ReadWrite);
        string clsName = "SzShellListener280_" + Guid.NewGuid().ToString("N");
        del = new WndProcDelegate(WndProc);
        WNDCLASSEX wc = new WNDCLASSEX();
        wc.cbSize = (uint)Marshal.SizeOf(typeof(WNDCLASSEX));
        wc.lpfnWndProc = Marshal.GetFunctionPointerForDelegate(del);
        wc.hInstance = GetModuleHandle(null);
        wc.lpszClassName = clsName;
        RegisterClassEx(ref wc);
        hwnd = CreateWindowEx(0, clsName, "SzShellListener280", 0, 0, 0, 0, 0, new IntPtr(-3), IntPtr.Zero, wc.hInstance, IntPtr.Zero);
        SHChangeNotifyEntry e = new SHChangeNotifyEntry();
        e.pidl = SHSimpleIDListFromPath(root);
        e.fRecursive = true;
        uint reg = SHChangeNotifyRegister(hwnd, 0x1003, 0x7FFFFFFF, 0x8001, 1, ref e);
        if (reg == 0) { stream.Close(); return 3; }
        File.WriteAllText(readyFile, "ready", Encoding.ASCII);
        MSG msg;
        while (GetMessage(out msg, IntPtr.Zero, 0, 0) > 0) {
            TranslateMessage(ref msg);
            DispatchMessage(ref msg);
        }
        SHChangeNotifyDeregister(reg);
        DestroyWindow(hwnd);
        stream.Close();
        return 0;
    }
}
'@
$listenerExe = Join-Path $OutDir 'shell-notify-listener.exe'
if (Test-Path -LiteralPath $listenerExe) { Remove-Item -LiteralPath $listenerExe -Force }
Add-Type -TypeDefinition $listenerCs -OutputAssembly $listenerExe -OutputType ConsoleApplication -ErrorAction Stop

function Start-ShellListener([string]$root) {
    $tag = [guid]::NewGuid().ToString('N')
    $eventsFile = Join-Path $OutDir ('events-' + $tag + '.txt')
    $readyFile = Join-Path $OutDir ('events-' + $tag + '.ready')
    $proc = Start-Process -FilePath $listenerExe -ArgumentList @($root, $eventsFile, $readyFile) -PassThru -WindowStyle Hidden
    $deadline = [DateTime]::UtcNow.AddSeconds(8)
    while ([DateTime]::UtcNow -lt $deadline) {
        if (Test-Path -LiteralPath $readyFile) { break }
        if ($proc.HasExited) { throw ('Shell listener exited: ' + $proc.ExitCode) }
        Start-Sleep -Milliseconds 80
    }
    if (!(Test-Path -LiteralPath $readyFile)) { throw 'Shell listener did not become ready' }
    return [pscustomobject]@{ Proc = $proc; EventsFile = $eventsFile; ReadyFile = $readyFile }
}
function Stop-ShellListener($listener) {
    if (!$listener -or !$listener.Proc) { return }
    try {
        if (!$listener.Proc.HasExited) {
            $listener.Proc.Kill()
            $listener.Proc.WaitForExit(2000) | Out-Null
        }
    } catch {}
}
function Read-ShellEvents($listener, [string]$root) {
    Start-Sleep -Milliseconds 900
    $raw = @()
    if ($listener -and (Test-Path -LiteralPath $listener.EventsFile)) {
        $raw = @(Get-Content -LiteralPath $listener.EventsFile -Encoding UTF8 -ErrorAction SilentlyContinue)
    }
    Stop-ShellListener $listener
    return @(Parse-ShellEvents $raw $root)
}

function New-Zip([string]$archive, [string]$sourceDir, [string[]]$items) {
    Push-Location $sourceDir
    try {
        $out = & $sz7 a -tzip $archive @items 2>&1
        if ($LASTEXITCODE -ne 0) { throw ("7z failed: " + ($out -join "`n")) }
    } finally { Pop-Location }
}
function New-EncryptedZip([string]$archive, [string]$sourceDir, [string]$password, [string[]]$items) {
    Push-Location $sourceDir
    try {
        $out = & $sz7 a -tzip ('-p' + $password) $archive @items 2>&1
        if ($LASTEXITCODE -ne 0) { throw ("7z failed: " + ($out -join "`n")) }
    } finally { Pop-Location }
}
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
        } catch [IO.IOException] {
            Start-Sleep -Milliseconds 50
        }
    }
    return [IO.File]::ReadAllText($path, [Text.Encoding]::UTF8)
}
function Decode-Cache([string]$value) {
    return $value.Replace('%0A', "`n").Replace('%0D', "`r").Replace('%09', "`t").Replace('%25', '%')
}
function Read-Records([string]$path) {
    $records = @()
    if (!(Test-Path -LiteralPath $path)) { return $records }
    $text = Read-Text $path
    if ($text.Length -gt 0 -and $text[0] -eq [char]0xFEFF) { $text = $text.Substring(1) }
    foreach ($line in ($text -split '\r?\n')) {
        if (!$line) { continue }
        $fields = $line -split "`t"
        if ($fields.Count -lt 8 -or $fields[0] -ne 'record') { continue }
        $decoded = @()
        for ($i = 1; $i -le 8; $i++) {
            $v = if ($i -lt $fields.Count) { $fields[$i] } else { '' }
            $decoded += (Decode-Cache $v)
        }
        $records += [pscustomobject]@{
            Time = $decoded[0]; Path = $decoded[1]; Name = $decoded[2]; SourceDir = $decoded[3]
            Result = $decoded[4]; Reason = $decoded[5]; Output = $decoded[6]; Mode = $decoded[7]
        }
    }
    return $records
}
function Read-State([string]$statePath) {
    $items = @()
    $outputs = @()
    $text = Read-Text $statePath
    if ($text.Length -gt 0 -and $text[0] -eq [char]0xFEFF) { $text = $text.Substring(1) }
    foreach ($line in ($text -split '\r?\n')) {
        if (!$line) { continue }
        $fields = $line -split "`t"
        if ($fields.Count -ge 6 -and $fields[0] -eq 'item') {
            $items += [pscustomobject]@{
                Key = (Decode-Cache $fields[1]); Sig = $fields[2]; Status = $fields[3]
                Time = $fields[4]; Output = (Decode-Cache $fields[5])
            }
        } elseif ($fields.Count -ge 3 -and $fields[0] -eq 'output') {
            $outputs += [pscustomobject]@{ Path = (Decode-Cache $fields[1]); Time = $fields[2] }
        }
    }
    return [pscustomobject]@{ Items = $items; Outputs = $outputs }
}
function Read-StateItem([string]$statePath, [string]$itemPath) {
    $state = Read-State $statePath
    return @($state.Items | Where-Object { $_.Key -ieq $itemPath }) | Select-Object -First 1
}
function Write-WatchIni([string[]]$watchDirs, [int]$delSource = 0) {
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
delSource=$delSource
delWhenHasPass=0
copyTo=0
addDir2Pass=0
dynamicPassSort=1
autoAddPass=0
logLevel=5
cmdLog=0
passProbe=1
passProbeThreads=0
embeddedAuto=1
nesting=1
watchEnabled=1
watchNotifyStartup=0
watchNotifyExtractStart=0
watchNotifyExtractDone=0
watchAuto=1
watchSilent=1
watchRecursive=1
watchInterval=3
watchStable=2
"@
    $ini += "`r`n[watchDirs]`r`n"
    $n = 0
    foreach ($dir in $watchDirs) {
        $n++
        $ini += "$n=$dir`r`n"
    }
    [IO.File]::WriteAllText((Join-Path $ws 'SmartZip.ini'), $ini, $enc)
    Remove-Item -LiteralPath (Join-Path $ws 'SmartZip.log') -Force -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath (Join-Path $ws 'SmartZip-*.log') -Force -ErrorAction SilentlyContinue
}
function Clear-WatchData {
    foreach ($f in 'watch.pid','watch.log','watch-state.txt','watch-mode.txt','watch-records.txt') {
        Remove-Item -LiteralPath (Join-Path $local ('SmartZip\' + $f)) -Force -ErrorAction SilentlyContinue
    }
}
function Start-Watcher {
    $oldLocal = $env:LOCALAPPDATA
    $env:LOCALAPPDATA = $local
    . (Join-Path $PSScriptRoot 'watch-test-session.ps1'); Start-SmartZipWatchTestSession
    try {
        Clear-WatchData
        return Start-Process -FilePath $exe -ArgumentList '--watch' -WorkingDirectory $ws -PassThru -WindowStyle Hidden
    } finally {
        $env:LOCALAPPDATA = $oldLocal
    }
}
function Wait-Until([scriptblock]$probe, [int]$seconds) {
    $deadline = [DateTime]::UtcNow.AddSeconds($seconds)
    while ([DateTime]::UtcNow -lt $deadline) {
        try { if (& $probe) { return $true } } catch { }
        Start-Sleep -Milliseconds 150
    }
    try { return [bool](& $probe) } catch { return $false }
}
function Stop-ProcessSafe($proc) {
    if ($proc -and -not $proc.HasExited) { try { $proc.Kill(); $proc.WaitForExit(3000) | Out-Null } catch {} }
    $pidFile = Join-Path $local 'SmartZip\watch.pid'
    if (Test-Path -LiteralPath $pidFile) {
        try {
            $value = [int](([IO.File]::ReadAllText($pidFile)).Trim())
            if ($value -gt 0) { Stop-Process -Id $value -Force -ErrorAction SilentlyContinue }
        } catch { }
    }
}
function Get-WatchRecords([string]$name) {
    $records = @(Read-Records (Join-Path $local 'SmartZip\watch-records.txt'))
    return @($records | Where-Object { $_.Name -eq $name })
}
function Test-HasInProgressFile([string]$root) {
    if (!(Test-Path -LiteralPath $root)) { return $false }
    return (@(Get-ChildItem -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue | Where-Object { $_.Name.EndsWith($suffix) }).Count -gt 0)
}
function Same-Path([string]$a, [string]$b) {
    if (!$a -or !$b) { return $false }
    return $a.TrimEnd('\') -ieq $b.TrimEnd('\')
}
function Parse-ShellEvents([string[]]$raw, [string]$root) {
    $list = @()
    $rootKey = $root.TrimEnd('\') + '\'
    foreach ($line in $raw) {
        if (!$line) { continue }
        $parts = $line -split '\|', 3
        if ($parts.Count -lt 3) { continue }
        $ev = [int]$parts[0]
        $p1 = $parts[1]
        $p2 = $parts[2]
        if (!$p1) { continue }
        $inRoot = ($p1.TrimEnd('\') -ieq $root.TrimEnd('\')) -or $p1.StartsWith($rootKey, [StringComparison]::OrdinalIgnoreCase)
        if (!$inRoot) { continue }
        $list += [pscustomobject]@{ Event = $ev; Path1 = $p1; Path2 = $p2 }
    }
    return $list
}
function Has-Event($events, [int]$eventId, [string]$p1, [string]$p2 = '') {
    foreach ($e in $events) {
        if ($e.Event -ne $eventId) { continue }
        if (!(Same-Path $e.Path1 $p1)) { continue }
        if ($p2 -ne '' -and !(Same-Path $e.Path2 $p2)) { continue }
        return $true
    }
    return $false
}
function Count-Event($events, [int]$eventId, [string]$p1, [string]$p2 = '') {
    $n = 0
    foreach ($e in $events) {
        if ($e.Event -ne $eventId) { continue }
        if (!(Same-Path $e.Path1 $p1)) { continue }
        if ($p2 -ne '' -and !(Same-Path $e.Path2 $p2)) { continue }
        $n++
    }
    return $n
}

$failed = 0
$wp = $null
$listener = $null
$statePath = Join-Path $local 'SmartZip\watch-state.txt'
function Report([string]$name, [bool]$ok, [string]$detail) {
    Write-Output ("CASE|$name|" + $(if ($ok) { 'PASS' } else { 'FAIL' }) + "|$detail")
    if (!$ok) { $script:failed++ }
}
function EventSummary($events) {
    $names = @{ 1 = 'RENAMEITEM'; 2 = 'CREATE'; 4 = 'DELETE'; 8 = 'MKDIR'; 16 = 'RMDIR'; 4096 = 'UPDATEDIR'; 65536 = 'RENAMEFOLDER' }
    $out = @()
    foreach ($e in $events) {
        $n = if ($names.ContainsKey($e.Event)) { $names[$e.Event] } else { '0x' + $e.Event.ToString('X') }
        $out += ($n + ':' + $e.Path1 + $(if ($e.Path2) { '->' + $e.Path2 } else { '' }))
    }
    return ($out -join '; ')
}

# ---------- 280-1: rename to .解压中, restore, output creation notify Shell ----------
try {
    $listener = $null
    $d = Join-Path $OutDir 'rename-restore-output'
    $watchDir = Join-Path $d 'downloads'
    $stage = Join-Path $d 'stage'
    New-Item -ItemType Directory -Path $watchDir, "$stage\payload" -Force | Out-Null
    Set-Content -LiteralPath (Join-Path $stage 'payload\data.txt') -Value 'notify-280' -Encoding ASCII
    Set-Content -LiteralPath (Join-Path $stage 'payload\extra.txt') -Value 'notify-extra-280' -Encoding ASCII
    New-Zip (Join-Path $stage 'bundle.zip') $stage @('payload')
    Write-WatchIni @($watchDir) 0
    $listener = Start-ShellListener $watchDir
    $wp = Start-Watcher
    $src = Join-Path $watchDir 'bundle.zip'
    $marked = $src + $inprogress
    $payloadOutDir = Join-Path $watchDir 'payload'
    Copy-Item -LiteralPath (Join-Path $stage 'bundle.zip') $src -Force
    $done = Wait-Until {
        $item = Read-StateItem $statePath $src
        return ($item -and $item.Status -eq 'done') -and (Test-Path -LiteralPath (Join-Path $payloadOutDir 'data.txt')) -and (@(Get-WatchRecords 'bundle.zip').Count -ge 1)
    } 40
    $events = @(Read-ShellEvents $listener $watchDir)
    $listener = $null
    $rename1 = Has-Event $events 1 $src $marked
    $renameBack = Has-Event $events 1 $marked $src
    $mkdirOut = Has-Event $events 8 $payloadOutDir
    $dirUpdate = Has-Event $events 4096 $watchDir
    $restored = (Test-Path -LiteralPath $src) -and !(Test-Path -LiteralPath $marked)
    Report 'inprogress_rename_restore_output_notify_shell' (
        $done -and $rename1 -and $renameBack -and $mkdirOut -and $dirUpdate -and $restored) (
        "done=$done renameMarked=$rename1 renameBack=$renameBack mkdirOutput=$mkdirOut dirUpdate=$dirUpdate restored=$restored events=[" + (EventSummary $events) + "]")
} catch { Report 'inprogress_rename_restore_output_notify_shell' $false $_.Exception.Message }
finally { Stop-ProcessSafe $wp; $wp = $null; Stop-ShellListener $listener; $listener = $null }

# ---------- 280-2: delSource=1 notifies SHCNE_DELETE for marked source ----------
try {
    $listener = $null
    $d = Join-Path $OutDir 'del-source'
    $watchDir = Join-Path $d 'downloads'
    $stage = Join-Path $d 'stage'
    New-Item -ItemType Directory -Path $watchDir, "$stage\gone" -Force | Out-Null
    Set-Content -LiteralPath (Join-Path $stage 'gone\data.txt') -Value 'del-280' -Encoding ASCII
    Set-Content -LiteralPath (Join-Path $stage 'gone\extra.txt') -Value 'del-extra-280' -Encoding ASCII
    New-Zip (Join-Path $stage 'gone.zip') $stage @('gone')
    Write-WatchIni @($watchDir) 1
    $listener = Start-ShellListener $watchDir
    $wp = Start-Watcher
    $src = Join-Path $watchDir 'gone.zip'
    $marked = $src + $inprogress
    Copy-Item -LiteralPath (Join-Path $stage 'gone.zip') $src -Force
    $done = Wait-Until {
        $recs = @(Get-WatchRecords 'gone.zip')
        return ($recs.Count -ge 1) -and ($recs[0].Result -eq '已解压') -and !(Test-Path -LiteralPath $src) -and
            (Test-Path -LiteralPath (Join-Path $watchDir 'gone\data.txt'))
    } 40
    $events = @(Read-ShellEvents $listener $watchDir)
    $listener = $null
    $rename1 = Has-Event $events 1 $src $marked
    $deleted = Has-Event $events 4 $marked
    $mkdirOut = Has-Event $events 8 (Join-Path $watchDir 'gone')
    $noResidual = -not (Test-HasInProgressFile $watchDir) -and !(Test-Path -LiteralPath $src)
    Report 'del_source_notifies_shell_delete' (
        $done -and $rename1 -and $deleted -and $mkdirOut -and $noResidual) (
        "done=$done renameMarked=$rename1 deleteMarked=$deleted mkdirOutput=$mkdirOut noResidual=$noResidual events=[" + (EventSummary $events) + "]")
} catch { Report 'del_source_notifies_shell_delete' $false $_.Exception.Message }
finally { Stop-ProcessSafe $wp; $wp = $null; Stop-ShellListener $listener; $listener = $null }

# ---------- 280-3: failed extraction restores name and notifies both renames ----------
try {
    $listener = $null
    $d = Join-Path $OutDir 'failure-restore'
    $watchDir = Join-Path $d 'downloads'
    $stage = Join-Path $d 'stage'
    New-Item -ItemType Directory -Path $watchDir, "$stage\secret" -Force | Out-Null
    Set-Content -LiteralPath (Join-Path $stage 'secret\data.txt') -Value 'secret-280' -Encoding ASCII
    New-EncryptedZip (Join-Path $stage 'secret.zip') $stage 'NoSuchPass280' @('secret')
    Write-WatchIni @($watchDir) 0
    $listener = Start-ShellListener $watchDir
    $wp = Start-Watcher
    $src = Join-Path $watchDir 'secret.zip'
    $marked = $src + $inprogress
    Copy-Item -LiteralPath (Join-Path $stage 'secret.zip') $src -Force
    $failedSeen = Wait-Until {
        $item = Read-StateItem $statePath $src
        $recs = @(Get-WatchRecords 'secret.zip')
        return ($item -and $item.Status -eq 'failed') -and (@($recs | Where-Object { $_.Result -eq '失败' }).Count -ge 1) -and (Test-Path -LiteralPath $src)
    } 40
    $events = @(Read-ShellEvents $listener $watchDir)
    $listener = $null
    $rename1 = Has-Event $events 1 $src $marked
    $renameBack = Has-Event $events 1 $marked $src
    $noResidual = -not (Test-HasInProgressFile $watchDir)
    $restored = (Test-Path -LiteralPath $src) -and !(Test-Path -LiteralPath $marked)
    Report 'failure_restore_notifies_shell' (
        $failedSeen -and $rename1 -and $renameBack -and $noResidual -and $restored) (
        "failedSeen=$failedSeen renameMarked=$rename1 renameBack=$renameBack noResidual=$noResidual restored=$restored events=[" + (EventSummary $events) + "]")
} catch { Report 'failure_restore_notifies_shell' $false $_.Exception.Message }
finally { Stop-ProcessSafe $wp; $wp = $null; Stop-ShellListener $listener; $listener = $null }

# ---------- 280-4: startup leftover recovery notifies shell rename ----------
try {
    $listener = $null
    $d = Join-Path $OutDir 'leftover-recover'
    $watchDir = Join-Path $d 'downloads'
    $stage = Join-Path $d 'stage'
    New-Item -ItemType Directory -Path $watchDir, "$stage\legacyout" -Force | Out-Null
    Set-Content -LiteralPath (Join-Path $stage 'legacyout\data.txt') -Value 'legacy-280' -Encoding ASCII
    Set-Content -LiteralPath (Join-Path $stage 'legacyout\extra.txt') -Value 'legacy-extra-280' -Encoding ASCII
    New-Zip (Join-Path $stage 'legacy.zip') $stage @('legacyout')
    $orig = Join-Path $watchDir 'legacy.zip'
    $marked = $orig + $inprogress
    Copy-Item -LiteralPath (Join-Path $stage 'legacy.zip') $marked -Force
    Write-WatchIni @($watchDir) 0
    New-Item -ItemType Directory -Path (Join-Path $local 'SmartZip') -Force | Out-Null
    $seed = @(
        "version`t1",
        ("item`t" + $orig + "`t11111111`tdone`t2026-12-19 01:00:00`t" + (Join-Path $watchDir 'legacyout'))
    )
    [IO.File]::WriteAllText($statePath, ($seed -join "`n") + "`n", $enc)
    $listener = Start-ShellListener $watchDir
    $wp = Start-Watcher
    $recovered = Wait-Until {
        return (Test-Path -LiteralPath $orig) -and !(Test-Path -LiteralPath $marked) -and
            (Test-Path -LiteralPath (Join-Path $watchDir 'legacyout\data.txt'))
    } 40
    $events = @(Read-ShellEvents $listener $watchDir)
    $listener = $null
    $recoverCount = Count-Event $events 1 $marked $orig
    $log = Read-Text (Join-Path $local 'SmartZip\watch.log')
    $recoverLogged = $log -match '恢复遗留 \.解压中 文件'
    # 恢复时 marked->orig 一次；恢复后的正常流程解压结束再 marked->orig 一次，共至少 2 次。
    $restoredAgain = $recoverCount -ge 2
    $noResidual = -not (Test-HasInProgressFile $watchDir)
    Report 'leftover_recovery_notifies_shell' (
        $recovered -and $recoverLogged -and $restoredAgain -and $noResidual) (
        "recovered=$recovered recoverLogged=$recoverLogged markedToOrigCount=$recoverCount noResidual=$noResidual events=[" + (EventSummary $events) + "]")
} catch { Report 'leftover_recovery_notifies_shell' $false $_.Exception.Message }
finally { Stop-ProcessSafe $wp; $wp = $null; Stop-ShellListener $listener; $listener = $null }

# ---------- 280-5: file output notifies CREATE and unrelated folder gets no notifications ----------
$otherListener = $null
try {
    $listener = $null
    $otherListener = $null
    $d = Join-Path $OutDir 'file-output-unrelated'
    $watchDir = Join-Path $d 'downloads'
    $otherDir = Join-Path $d 'other-folder'
    $stage = Join-Path $d 'stage'
    New-Item -ItemType Directory -Path $watchDir, $otherDir, $stage -Force | Out-Null
    Set-Content -LiteralPath (Join-Path $stage 'solo.txt') -Value 'solo-280' -Encoding ASCII
    New-Zip (Join-Path $stage 'solo.zip') $stage @('solo.txt')
    Write-WatchIni @($watchDir) 0
    $listener = Start-ShellListener $watchDir
    $otherListener = Start-ShellListener $otherDir
    $wp = Start-Watcher
    $src = Join-Path $watchDir 'solo.zip'
    $outFile = Join-Path $watchDir 'solo.txt'
    Copy-Item -LiteralPath (Join-Path $stage 'solo.zip') $src -Force
    $done = Wait-Until {
        $item = Read-StateItem $statePath $src
        return ($item -and $item.Status -eq 'done') -and (Test-Path -LiteralPath $outFile) -and (@(Get-WatchRecords 'solo.zip').Count -ge 1)
    } 40
    $events = @(Read-ShellEvents $listener $watchDir)
    $listener = $null
    $otherEvents = @(Read-ShellEvents $otherListener $otherDir)
    $otherListener = $null
    $created = Has-Event $events 2 $outFile
    $dirUpdate = Has-Event $events 4096 $watchDir
    $otherNone = ($otherEvents.Count -eq 0)
    Report 'file_output_notifies_create_without_unrelated_refresh' (
        $done -and $created -and $dirUpdate -and $otherNone) (
        "done=$done createOutputFile=$created dirUpdate=$dirUpdate unrelatedEvents=$($otherEvents.Count) events=[" + (EventSummary $events) + "] other=[" + (EventSummary $otherEvents) + "]")
} catch { Report 'file_output_notifies_create_without_unrelated_refresh' $false $_.Exception.Message }
finally {
    Stop-ProcessSafe $wp; $wp = $null
    Stop-ShellListener $listener; $listener = $null
    Stop-ShellListener $otherListener; $otherListener = $null
}

if ($failed -gt 0) { exit 1 }
exit 0
