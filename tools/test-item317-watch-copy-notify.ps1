# Targeted toast verification for item 317 (run on the Win11 interactive test VM):
# 1) Watcher auto-extraction with copyTo=1 shows two separate toasts: "解压完成：文件 / 结果：成功"
#    when extraction completes, then "复制完成：文件 / 结果：成功" after copying (not merged);
# 2) Copy failure shows "解压完成：... / 结果：成功" then "复制完成：... / 结果：失败（原因）" and keeps extracted files;
# 3) copyTo=1 + delAfterCopy=1 shows separate extract/copy done toasts, keeps copy + source archive,
#    removes the original extraction result from the watch folder, and keeps the record output path;
# 4) Archive-like result skipped in silent mode shows "复制完成：... / 结果：已跳过（...）" and keeps result;
# 5) English UI uses two separate English notifications/title;
# 6) copyTo=0 keeps the original "解压完成：" wording and timing (no copy-completed toast);
# 7) Display-flow mode cancelling the copy window shows separate extract success + copy cancelled toasts
#    and keeps extraction results (delAfterCopy must not delete on cancel);
# 8) watchNotifyExtractDone=0 suppresses both extract-done and copy-done toasts (start toast still shows).
# Uses synthetic fixtures and isolated LOCALAPPDATA/watch folders; never touches real downloads.
param(
    [Parameter(Mandatory)][string]$Package,
    [string]$OutDir = ''
)
$ErrorActionPreference = 'Stop'
# 统一隔离 LOCALAPPDATA/TEMP，测试不得写入真实用户预览缓存目录。
. (Join-Path $PSScriptRoot 'isolate-test-env.ps1')
$null = Initialize-TestIsolation -Name 'test-item317-watch-copy-notify'
# 测试夹具删除走永久删除，避免污染真实回收站（产品正常运行时无此变量）。
$env:SMARTZIP_TEST_PERMANENT_DELETE = '1'
$packagePath = (Resolve-Path -LiteralPath $Package).Path
if (!$OutDir) { $OutDir = Join-Path ([IO.Path]::GetTempPath()) ('sz-item317-notify-' + [guid]::NewGuid().ToString('N')) }
$OutDir = [IO.Path]::GetFullPath($OutDir)
if (Test-Path -LiteralPath $OutDir) { Remove-Item -LiteralPath $OutDir -Recurse -Force }
New-Item -ItemType Directory -Path $OutDir -Force | Out-Null
$shots = Join-Path $OutDir 'shots'
New-Item -ItemType Directory -Path $shots -Force | Out-Null
$logLines = New-Object System.Collections.Generic.List[string]
$script:failed = 0
function Log([string]$message) { $logLines.Add($message); Write-Output $message }
function Report([string]$name, [bool]$ok, [string]$detail) {
    $tag = if ($ok) { 'PASS' } else { 'FAIL' }
    Log ("CASE|$name|" + $tag + "|$detail")
    if (!$ok) { $script:failed++ }
}

Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes, WindowsBase, System.Drawing, System.Windows.Forms
Add-Type @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Text;
public static class SzItem317Native {
    public delegate bool EnumProc(IntPtr h, IntPtr l);
    [DllImport("user32.dll")] static extern bool EnumWindows(EnumProc p, IntPtr l);
    [DllImport("user32.dll")] static extern bool EnumChildWindows(IntPtr h, EnumProc p, IntPtr l);
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetWindowText(IntPtr h, StringBuilder b, int n);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetClassName(IntPtr h, StringBuilder b, int n);
    [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr h);
    [DllImport("user32.dll")] static extern bool PostMessage(IntPtr h, uint msg, IntPtr w, IntPtr l);
    public static string[] VisibleTitles(uint target) {
        var list = new List<string>();
        EnumWindows((h, l) => {
            uint pid; GetWindowThreadProcessId(h, out pid);
            if (pid != target || !IsWindowVisible(h)) return true;
            var sb = new StringBuilder(512); GetWindowText(h, sb, sb.Capacity);
            if (sb.Length > 0) list.Add(sb.ToString());
            return true;
        }, IntPtr.Zero);
        return list.ToArray();
    }
    public static IntPtr FindVisible(uint target, string title) {
        IntPtr found = IntPtr.Zero;
        EnumWindows((h, l) => {
            uint pid; GetWindowThreadProcessId(h, out pid);
            if (pid != target || !IsWindowVisible(h)) return true;
            var sb = new StringBuilder(512); GetWindowText(h, sb, sb.Capacity);
            if (sb.ToString() == title) { found = h; return false; }
            return true;
        }, IntPtr.Zero);
        return found;
    }
    public static IntPtr FindVisibleContaining(uint target, string part) {
        IntPtr found = IntPtr.Zero;
        EnumWindows((h, l) => {
            uint pid; GetWindowThreadProcessId(h, out pid);
            if (pid != target || !IsWindowVisible(h)) return true;
            var sb = new StringBuilder(512); GetWindowText(h, sb, sb.Capacity);
            if (sb.ToString().IndexOf(part, StringComparison.Ordinal) >= 0) { found = h; return false; }
            return true;
        }, IntPtr.Zero);
        return found;
    }
    public static bool ClickButton(IntPtr window) {
        IntPtr button = IntPtr.Zero;
        EnumChildWindows(window, (h, l) => {
            var cls = new StringBuilder(64); GetClassName(h, cls, cls.Capacity);
            if (String.Equals(cls.ToString(), "Button", StringComparison.OrdinalIgnoreCase)) { button = h; return false; }
            return true;
        }, IntPtr.Zero);
        return button != IntPtr.Zero && PostMessage(button, 0x00F5, IntPtr.Zero, IntPtr.Zero);
    }
    public static bool CloseWindow(IntPtr window) {
        return window != IntPtr.Zero && PostMessage(window, 0x0010, IntPtr.Zero, IntPtr.Zero);
    }
}
'@

function Save-Desktop([string]$name) {
    $bounds = [Windows.Forms.Screen]::PrimaryScreen.Bounds
    $bitmap = [Drawing.Bitmap]::new($bounds.Width, $bounds.Height)
    $graphics = [Drawing.Graphics]::FromImage($bitmap)
    try {
        $graphics.CopyFromScreen(0, 0, 0, 0, $bounds.Size)
        $bitmap.Save((Join-Path $shots $name), [Drawing.Imaging.ImageFormat]::Png)
    } finally { $graphics.Dispose(); $bitmap.Dispose() }
}
function Read-Text([string]$path) {
    for ($attempt = 0; $attempt -lt 20; $attempt++) {
        if (!(Test-Path -LiteralPath $path)) { return '' }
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
function Wait-Until([scriptblock]$probe, [int]$seconds) {
    $deadline = (Get-Date).AddSeconds($seconds)
    while ((Get-Date) -lt $deadline) {
        try { $value = & $probe; if ($value) { return $value } } catch { }
        Start-Sleep -Milliseconds 100
    }
    try { return & $probe } catch { return $false }
}

# ---------- Real toast reader (UserNotificationListener) ----------
Add-Type -AssemblyName System.Runtime.WindowsRuntime
$script:extType = [System.WindowsRuntimeSystemExtensions]
$listenerType = [Windows.UI.Notifications.Management.UserNotificationListener, Windows.UI.Notifications.Management, ContentType=WindowsRuntime]
$script:listener = $listenerType::Current
$script:asTaskOp = $script:extType.GetMethods() | Where-Object {
    $_.Name -eq 'AsTask' -and $_.IsGenericMethod -and $_.GetParameters().Count -eq 1 -and
    $_.GetParameters()[0].ParameterType.Name -eq 'IAsyncOperation`1'
} | Select-Object -First 1
function Get-ToastAccess() {
    $task = $script:asTaskOp.MakeGenericMethod([Windows.UI.Notifications.Management.UserNotificationListenerAccessStatus]).Invoke($null, @($script:listener.RequestAccessAsync()))
    if (!$task.Wait(5000)) { throw '通知访问申请超时' }
    return [string]$task.Result
}
function Get-AllToastNotifications {
    $op = $script:listener.GetNotificationsAsync([Windows.UI.Notifications.NotificationKinds]::Toast)
    $task = $script:asTaskOp.MakeGenericMethod([System.Collections.Generic.IReadOnlyList[Windows.UI.Notifications.UserNotification]]).Invoke($null, @($op))
    if (!$task.Wait(5000)) { return @() }
    $items = @()
    foreach ($n in $task.Result) {
        $app = ''
        try { $app = $n.AppInfo.DisplayInfo.DisplayName } catch { }
        $texts = @()
        try {
            $binding = $n.Notification.Visual.GetBinding([Windows.UI.Notifications.KnownNotificationBindings]::ToastGeneric)
            if ($binding) {
                foreach ($textElement in $binding.GetTextElements()) {
                    if ($textElement.Text) { $texts += $textElement.Text }
                }
            }
        } catch { }
        $title = if ($texts.Count -gt 0) { $texts[0] } else { '' }
        $body = if ($texts.Count -gt 1) { ($texts[1..($texts.Count - 1)] -join "`n") } else { '' }
        $items += [pscustomobject]@{
            Id = [string]$n.Id
            App = $app
            Title = $title
            Body = $body
            Time = $n.CreationTime.ToString('HH:mm:ss.fff')
        }
    }
    return $items
}
function Get-SmartZipNotifications {
    return @(Get-AllToastNotifications | Where-Object { $_.Title -eq 'SmartZip 下载监视' -or $_.Title -eq 'SmartZip Download Watch' -or $_.App -match '7-zip|SmartZip' })
}
function Get-Ids($items) { return @($items | ForEach-Object { $_.Id }) }
function Get-NewSmartZipNotifications($beforeIds) {
    return @(Get-SmartZipNotifications | Where-Object { $beforeIds -notcontains $_.Id })
}
function Wait-NewSmartZipNotifications($beforeIds, [int]$minCount, [int]$seconds) {
    $deadline = (Get-Date).AddSeconds($seconds)
    do {
        $new = @(Get-NewSmartZipNotifications $beforeIds)
        if ($new.Count -ge $minCount) { Start-Sleep -Milliseconds 350; return @(Get-NewSmartZipNotifications $beforeIds) }
        Start-Sleep -Milliseconds 150
    } while ((Get-Date) -lt $deadline)
    return @(Get-NewSmartZipNotifications $beforeIds)
}
function Format-NotifList($items) {
    return @($items | ForEach-Object { "[" + $_.Title + " | " + ($_.Body -replace "`r?`n", " / ") + "]" }) -join '; '
}

# ---------- Isolated workspace/fixtures ----------
$ws = Join-Path $OutDir 'workspace'
New-Item -ItemType Directory -Path $ws -Force | Out-Null
Copy-Item -LiteralPath (Join-Path $packagePath 'SmartZip.exe') (Join-Path $ws 'SmartZip.exe') -Force
if (Test-Path -LiteralPath (Join-Path $packagePath '7-zip')) {
    Copy-Item -LiteralPath (Join-Path $packagePath '7-zip') (Join-Path $ws '7-zip') -Recurse -Force
}
$exe = Join-Path $ws 'SmartZip.exe'
$sz7 = Join-Path $ws '7-zip\7z.exe'
if (!(Test-Path -LiteralPath $sz7)) { $sz7 = Join-Path $ws '7-zip\7za.exe' }
$enc = New-Object System.Text.UTF8Encoding($false)
function New-ZipFixture([string]$stage, [string]$zipName, [string]$fileName, [string]$content, [string]$password = '') {
    $payload = Join-Path $stage 'payload'
    New-Item -ItemType Directory -Path $payload -Force | Out-Null
    Set-Content -LiteralPath (Join-Path $payload $fileName) -Value $content -Encoding ASCII
    $zip = Join-Path $stage $zipName
    Push-Location $payload
    try {
        if ($password) { & $sz7 a -tzip ('-p' + $password) $zip $fileName | Out-Null }
        else { & $sz7 a -tzip $zip $fileName | Out-Null }
        if ($LASTEXITCODE -ne 0) { throw ("7z 创建夹具失败: " + $zipName) }
    } finally { Pop-Location }
    return $zip
}
function New-FolderZipFixture([string]$stage, [string]$zipName, [string]$folderName, [string[]]$names, [string]$content = 'item317') {
    $root = Join-Path $stage 'root'
    $folder = Join-Path $root $folderName
    New-Item -ItemType Directory -Path $folder -Force | Out-Null
    foreach ($n in $names) { Set-Content -LiteralPath (Join-Path $folder $n) -Value ($content + '-' + $n) -Encoding ASCII }
    $zip = Join-Path $stage $zipName
    Push-Location $root
    try {
        & $sz7 a -tzip $zip $folderName | Out-Null
        if ($LASTEXITCODE -ne 0) { throw ("7z 创建夹具失败: " + $zipName) }
    } finally { Pop-Location }
    return $zip
}
function Write-WatchIni([string]$watchDir, [hashtable]$opts) {
    $settings = @{
        watchEnabled = 1; watchAuto = 1; watchSilent = 1; resultNotify = 0
        watchRecursive = 0; watchInterval = 3600; watchStable = 3
        watchNotifyStartup = 0; watchNotifyExtractStart = 1; watchNotifyExtractDone = 1
        delSource = 0; delWhenHasPass = 0; openFolderAfter = 0; mojibakeFix = 0; winrarFallback = 0
        bsdtarFallback = 0; extractPrecheck = 0; nesting = 0; extractToSameNameFolder = 0
        autoUpdate = 0; copyTo = 0; copyToDir = ''; delAfterCopy = 0; copyCancelCleanup = 1
        passProbe = 1; logLevel = 5; cmdLog = 0; language = 'zh-CN'
    }
    foreach ($key in $opts.Keys) { $settings[$key] = $opts[$key] }
    $lines = @('[set]', ('zipDir=' + (Join-Path $ws '7-zip')), 'icon=')
    foreach ($key in @('language','zipDir','icon','autoUpdate','resultNotify','openFolderAfter','mojibakeFix','winrarFallback',
        'bsdtarFallback','extractPrecheck','delSource','delWhenHasPass','copyTo','copyToDir','delAfterCopy','copyCancelCleanup',
        'nesting','extractToSameNameFolder','logLevel','cmdLog','passProbe','watchEnabled','watchAuto','watchSilent',
        'watchRecursive','watchInterval','watchStable','watchNotifyStartup','watchNotifyExtractStart','watchNotifyExtractDone')) {
        if ($key -eq 'zipDir') { $lines += ('zipDir=' + (Join-Path $ws '7-zip')) }
        elseif ($key -eq 'icon') { $lines += 'icon=' }
        else { $lines += ($key + '=' + $settings[$key]) }
    }
    $text = ($lines -join "`r`n") + "`r`n`r`n[watchDirs]`r`n1=" + $watchDir + "`r`n"
    [IO.File]::WriteAllText((Join-Path $ws 'SmartZip.ini'), $text, $enc)
}
function Clear-WatchData([string]$local) {
    foreach ($name in @('watch.pid','watch.log','watch-state.txt','watch-mode.txt','watch-records.txt')) {
        Remove-Item -LiteralPath (Join-Path $local ('SmartZip\' + $name)) -Force -ErrorAction SilentlyContinue
    }
}
function Start-WatcherProcess([string]$local) {
    $oldLocal = $env:LOCALAPPDATA
    $env:LOCALAPPDATA = $local
    . (Join-Path $PSScriptRoot 'watch-test-session.ps1'); Start-SmartZipWatchTestSession -AllowNotifications
    try {
        return Start-Process -FilePath $exe -ArgumentList '--watch' -WorkingDirectory $ws -PassThru -WindowStyle Hidden
    } finally {
        $env:LOCALAPPDATA = $oldLocal
    }
}
function Wait-WatchPidFile([string]$local, [int]$seconds = 10) {
    return Wait-Until {
        $path = Join-Path $local 'SmartZip\watch.pid'
        if (Test-Path -LiteralPath $path) {
            try { $value = [int]((Read-Text $path).Trim()); if ($value -gt 0) { return $value } } catch { }
        }
    } $seconds
}
function Stop-WatcherProcess($proc, [string]$local) {
    if ($proc -and !$proc.HasExited) { try { $proc.Kill(); $proc.WaitForExit(3000) | Out-Null } catch { } }
    try {
        $pidPath = Join-Path $local 'SmartZip\watch.pid'
        if (Test-Path -LiteralPath $pidPath) {
            $watchPid = [int]((Read-Text $pidPath).Trim())
            if ($watchPid -gt 0) { Stop-Process -Id $watchPid -Force -ErrorAction SilentlyContinue }
        }
    } catch { }
    Start-Sleep -Milliseconds 250
}
function Get-Records([string]$local, [string]$name) {
    $text = Read-Text (Join-Path $local 'SmartZip\watch-records.txt')
    if ($text.Length -gt 0 -and $text[0] -eq [char]0xFEFF) { $text = $text.Substring(1) }
    # Columns: 0=record 1=time 2=path 3=name 4=sourceDir 5=result 6=reason 7=output 8=mode
    $out = @()
    foreach ($line in ($text -split '\r?\n')) {
        if (!$line) { continue }
        $f = $line -split "`t"
        if ($f.Count -ge 9 -and $f[0] -eq 'record' -and $f[3] -eq $name) {
            $out += [pscustomobject]@{ Time = $f[1]; Path = $f[2]; Name = $f[3]; Result = $f[5]; Reason = $f[6]; Output = $f[7]; Mode = $f[8] }
        }
    }
    return $out
}
function Wait-ExtractionResult([string]$local, [string]$name, [string]$expectedResult, [int]$seconds) {
    $deadline = (Get-Date).AddSeconds($seconds)
    while ((Get-Date) -lt $deadline) {
        $hit = @(Get-Records $local $name | Where-Object { $_.Result -eq $expectedResult })
        if ($hit.Count -gt 0) { return $hit[0] }
        Start-Sleep -Milliseconds 150
    }
    return $null
}
function Reset-CaseDirs([string]$caseName) {
    $dir = Join-Path $OutDir ('case-' + $caseName)
    $local = Join-Path $dir 'localappdata'
    $watch = Join-Path $dir 'downloads'
    $dest = Join-Path $dir 'copydest'
    $stage = Join-Path $dir 'stage'
    New-Item -ItemType Directory -Path $local, $watch, $dest, $stage -Force | Out-Null
    return [pscustomobject]@{ Root = $dir; Local = $local; Watch = $watch; Dest = $dest; Stage = $stage }
}
function Get-StartToasts($items) {
    return @($items | Where-Object { $_.Body.StartsWith('开始解压：') -or $_.Body.StartsWith('Extraction started:') })
}
function Get-ExtractDoneToasts($items) {
    return @($items | Where-Object { $_.Body.StartsWith('解压完成：') -or $_.Body.StartsWith('Extraction completed:') })
}
function Get-CopyDoneToasts($items) {
    return @($items | Where-Object { $_.Body.StartsWith('复制完成：') -or $_.Body.StartsWith('Copy completed:') })
}

$script:activeProc = $null
$script:activeLocal = ''
function Stop-CaseWatcher {
    if ($script:activeProc) { try { Stop-WatcherProcess $script:activeProc $script:activeLocal } catch { } }
    $script:activeProc = $null
    $script:activeLocal = ''
}

try {
    $access = Get-ToastAccess
    Report 'precondition_notification_center_records_toasts' ($access -eq 'Allowed') ("access=$access")
    if ($access -ne 'Allowed') { throw '系统通知访问未授权，无法验证真实 toast' }

    # ---------- 317N-1: copy success -> separate extract-done and copy-done toasts, extraction kept when delAfterCopy=0 ----------
    try {
        $case = Reset-CaseDirs 'copy-success'
        $fixture = New-FolderZipFixture $case.Stage 'copyok.zip' 'payload' @('a.txt', 'b.txt')
        Clear-WatchData $case.Local
        Write-WatchIni $case.Watch @{ copyTo = 1; copyToDir = $case.Dest; delAfterCopy = 0; watchSilent = 1 }
        $baseIds = @(Get-Ids (Get-SmartZipNotifications))
        $script:activeLocal = $case.Local; $script:activeProc = Start-WatcherProcess $case.Local
        $watchPid = Wait-WatchPidFile $case.Local 10
        if (!$watchPid) { throw 'watcher 未启动' }
        Start-Sleep -Milliseconds 500
        $phaseBase = @(Get-Ids (Get-SmartZipNotifications))
        Copy-Item -LiteralPath $fixture (Join-Path $case.Watch 'copyok.zip') -Force
        $rec = Wait-ExtractionResult $case.Local 'copyok.zip' '已解压' 30
        $newExtract = @(Wait-NewSmartZipNotifications $phaseBase 3 10)
        Start-Sleep -Milliseconds 900
        $newExtract = @(Get-NewSmartZipNotifications $phaseBase)
        $startToasts = @(Get-StartToasts $newExtract)
        $extractToasts = @(Get-ExtractDoneToasts $newExtract)
        $copyToasts = @(Get-CopyDoneToasts $newExtract)
        $extractToast = if ($extractToasts.Count -eq 1) { $extractToasts[0] } else { $null }
        $copyToast = if ($copyToasts.Count -eq 1) { $copyToasts[0] } else { $null }
        $extractOk = $extractToast -and $extractToast.Title -eq 'SmartZip 下载监视' -and
            $extractToast.Body.StartsWith('解压完成：copyok.zip') -and $extractToast.Body.Contains('结果：成功')
        $copyOk = $copyToast -and $copyToast.Title -eq 'SmartZip 下载监视' -and
            $copyToast.Body.StartsWith('复制完成：copyok.zip') -and $copyToast.Body.Contains('结果：成功')
        $separateOk = $extractToast -and $copyToast -and ($extractToast.Id -ne $copyToast.Id) -and ($extractToast.Time -le $copyToast.Time)
        $noMerged = @($newExtract | Where-Object { $_.Body.Contains('、复制') -or $_.Body.Contains('copy completed,') -or $_.Body.StartsWith('解压完成、') }).Count -eq 0
        $keptOk = (Test-Path -LiteralPath (Join-Path $case.Watch 'payload\a.txt')) -and (Test-Path -LiteralPath (Join-Path $case.Dest 'payload\a.txt'))
        $sourceOk = Test-Path -LiteralPath (Join-Path $case.Watch 'copyok.zip')
        $ok = $rec -and ($startToasts.Count -eq 1) -and $extractOk -and $copyOk -and $separateOk -and $noMerged -and $keptOk -and $sourceOk -and ($newExtract.Count -eq 3)
        if ($ok) { Save-Desktop 'item317-toast-copy-success.png' }
        Report 'watch_copy_success_two_separate_toasts' ([bool]$ok) (
            "records=$([bool]$rec) startN=$($startToasts.Count) extractOk=$extractOk copyOk=$copyOk separate=$separateOk noMerged=$noMerged kept=$keptOk sourceKept=$sourceOk new=[" + (Format-NotifList $newExtract) + "]")
        Stop-CaseWatcher
    } catch { try { Stop-CaseWatcher } catch { }; Report 'watch_copy_success_two_separate_toasts' $false $_.Exception.Message }

    # ---------- 317N-2: copy failure -> extract done + copy failed toasts, extraction kept ----------
    try {
        $case = Reset-CaseDirs 'copy-fail'
        $fixture = New-FolderZipFixture $case.Stage 'copyfail.zip' 'payload' @('a.txt', 'b.txt')
        Clear-WatchData $case.Local
        Write-WatchIni $case.Watch @{ copyTo = 1; copyToDir = ''; delAfterCopy = 1; watchSilent = 1 }
        $baseIds = @(Get-Ids (Get-SmartZipNotifications))
        $script:activeLocal = $case.Local; $script:activeProc = Start-WatcherProcess $case.Local
        $watchPid = Wait-WatchPidFile $case.Local 10
        if (!$watchPid) { throw 'watcher 未启动' }
        Start-Sleep -Milliseconds 500
        $phaseBase = @(Get-Ids (Get-SmartZipNotifications))
        Copy-Item -LiteralPath $fixture (Join-Path $case.Watch 'copyfail.zip') -Force
        $rec = Wait-ExtractionResult $case.Local 'copyfail.zip' '失败' 30
        $newExtract = @(Wait-NewSmartZipNotifications $phaseBase 3 10)
        Start-Sleep -Milliseconds 900
        $newExtract = @(Get-NewSmartZipNotifications $phaseBase)
        $startToasts = @(Get-StartToasts $newExtract)
        $extractToasts = @(Get-ExtractDoneToasts $newExtract)
        $copyToasts = @(Get-CopyDoneToasts $newExtract)
        $extractToast = if ($extractToasts.Count -eq 1) { $extractToasts[0] } else { $null }
        $copyToast = if ($copyToasts.Count -eq 1) { $copyToasts[0] } else { $null }
        $extractOk = $extractToast -and $extractToast.Body.StartsWith('解压完成：copyfail.zip') -and $extractToast.Body.Contains('结果：成功')
        $copyOk = $copyToast -and $copyToast.Title -eq 'SmartZip 下载监视' -and
            $copyToast.Body.StartsWith('复制完成：copyfail.zip') -and $copyToast.Body.Contains('结果：失败（') -and $copyToast.Body.Contains('目标文件夹为空')
        $keptOk = (Test-Path -LiteralPath (Join-Path $case.Watch 'payload\a.txt')) -and (Test-Path -LiteralPath (Join-Path $case.Watch 'copyfail.zip'))
        $ok = $rec -and ($startToasts.Count -eq 1) -and $extractOk -and $copyOk -and $keptOk -and ($newExtract.Count -eq 3)
        if ($ok) { Save-Desktop 'item317-toast-copy-fail.png' }
        Report 'watch_copy_failure_two_toasts_keeps_extracted' ([bool]$ok) (
            "result=$($rec.Result) extractOk=$extractOk copyOk=$copyOk kept=$keptOk new=[" + (Format-NotifList $newExtract) + "]")
        Stop-CaseWatcher
    } catch { try { Stop-CaseWatcher } catch { }; Report 'watch_copy_failure_two_toasts_keeps_extracted' $false $_.Exception.Message }

    # ---------- 317N-3: copyTo + delAfterCopy=1 -> separate toasts, extraction removed, copy/source kept ----------
    try {
        $case = Reset-CaseDirs 'copy-del'
        $fixture = New-FolderZipFixture $case.Stage 'copydel.zip' 'payload' @('a.txt', 'b.txt')
        Clear-WatchData $case.Local
        Write-WatchIni $case.Watch @{ copyTo = 1; copyToDir = $case.Dest; delAfterCopy = 1; watchSilent = 1 }
        $baseIds = @(Get-Ids (Get-SmartZipNotifications))
        $script:activeLocal = $case.Local; $script:activeProc = Start-WatcherProcess $case.Local
        $watchPid = Wait-WatchPidFile $case.Local 10
        if (!$watchPid) { throw 'watcher 未启动' }
        Start-Sleep -Milliseconds 500
        $phaseBase = @(Get-Ids (Get-SmartZipNotifications))
        Copy-Item -LiteralPath $fixture (Join-Path $case.Watch 'copydel.zip') -Force
        $rec = Wait-ExtractionResult $case.Local 'copydel.zip' '已解压' 30
        $newExtract = @(Wait-NewSmartZipNotifications $phaseBase 3 10)
        Start-Sleep -Milliseconds 900
        $newExtract = @(Get-NewSmartZipNotifications $phaseBase)
        $startToasts = @(Get-StartToasts $newExtract)
        $extractToasts = @(Get-ExtractDoneToasts $newExtract)
        $copyToasts = @(Get-CopyDoneToasts $newExtract)
        $extractToast = if ($extractToasts.Count -eq 1) { $extractToasts[0] } else { $null }
        $copyToast = if ($copyToasts.Count -eq 1) { $copyToasts[0] } else { $null }
        $extractOk = $extractToast -and $extractToast.Body.StartsWith('解压完成：copydel.zip') -and $extractToast.Body.Contains('结果：成功')
        $copyOk = $copyToast -and $copyToast.Body.StartsWith('复制完成：copydel.zip') -and $copyToast.Body.Contains('结果：成功')
        $copiedOk = (Test-Path -LiteralPath (Join-Path $case.Dest 'payload\a.txt')) -and (Test-Path -LiteralPath (Join-Path $case.Dest 'payload\b.txt'))
        $extractedGone = -not (Test-Path -LiteralPath (Join-Path $case.Watch 'payload'))
        $sourceOk = Test-Path -LiteralPath (Join-Path $case.Watch 'copydel.zip')
        $recordOutputOk = $rec -and ($rec.Output.Length -gt 0) -and ($rec.Output -ieq (Join-Path $case.Watch 'payload'))
        $ok = $rec -and ($startToasts.Count -eq 1) -and $extractOk -and $copyOk -and $copiedOk -and $extractedGone -and $sourceOk -and $recordOutputOk -and ($newExtract.Count -eq 3)
        if ($ok) { Save-Desktop 'item317-toast-copy-del.png' }
        Report 'watch_copy_del_after_two_toasts_and_cleanup' ([bool]$ok) (
            "extractOk=$extractOk copyOk=$copyOk copied=$copiedOk extractedGone=$extractedGone sourceKept=$sourceOk recordOutputOk=$recordOutputOk new=[" + (Format-NotifList $newExtract) + "]")
        Stop-CaseWatcher
    } catch { try { Stop-CaseWatcher } catch { }; Report 'watch_copy_del_after_two_toasts_and_cleanup' $false $_.Exception.Message }

    # ---------- 317N-4: archive-like result skipped -> copy skipped toast, result kept ----------
    try {
        $case = Reset-CaseDirs 'copy-skip'
        $innerStage = Join-Path $case.Stage 'inner'
        $inner = New-FolderZipFixture $innerStage 'inner.zip' 'payload' @('inner.txt')
        $outerStage = Join-Path $case.Stage 'outer'
        New-Item -ItemType Directory -Path $outerStage -Force | Out-Null
        Copy-Item -LiteralPath $inner (Join-Path $outerStage 'inner.zip') -Force
        $outer = Join-Path $case.Stage 'copy-skip.zip'
        Push-Location $outerStage
        try { & $sz7 a -tzip $outer 'inner.zip' | Out-Null } finally { Pop-Location }
        Clear-WatchData $case.Local
        Write-WatchIni $case.Watch @{ copyTo = 1; copyToDir = $case.Dest; delAfterCopy = 1; watchSilent = 1; nesting = 0 }
        $baseIds = @(Get-Ids (Get-SmartZipNotifications))
        $script:activeLocal = $case.Local; $script:activeProc = Start-WatcherProcess $case.Local
        $watchPid = Wait-WatchPidFile $case.Local 10
        if (!$watchPid) { throw 'watcher 未启动' }
        Start-Sleep -Milliseconds 500
        $phaseBase = @(Get-Ids (Get-SmartZipNotifications))
        Copy-Item -LiteralPath $outer (Join-Path $case.Watch 'copy-skip.zip') -Force
        $rec = Wait-ExtractionResult $case.Local 'copy-skip.zip' '已解压' 30
        $newExtract = @(Wait-NewSmartZipNotifications $phaseBase 3 10)
        Start-Sleep -Milliseconds 900
        $newExtract = @(Get-NewSmartZipNotifications $phaseBase)
        $startToasts = @(Get-StartToasts $newExtract)
        $extractToasts = @(Get-ExtractDoneToasts $newExtract)
        $copyToasts = @(Get-CopyDoneToasts $newExtract)
        $extractToast = if ($extractToasts.Count -eq 1) { $extractToasts[0] } else { $null }
        $copyToast = if ($copyToasts.Count -eq 1) { $copyToasts[0] } else { $null }
        $extractOk = $extractToast -and $extractToast.Body.StartsWith('解压完成：copy-skip.zip') -and $extractToast.Body.Contains('结果：成功')
        $copyOk = $copyToast -and $copyToast.Body.StartsWith('复制完成：copy-skip.zip') -and $copyToast.Body.Contains('结果：已跳过（') -and $copyToast.Body.Contains('结果仍是压缩包')
        $keptOk = (Test-Path -LiteralPath (Join-Path $case.Watch 'inner.zip')) -and (Test-Path -LiteralPath (Join-Path $case.Watch 'copy-skip.zip'))
        $notCopied = -not (Test-Path -LiteralPath (Join-Path $case.Dest 'inner.zip'))
        $ok = $rec -and ($startToasts.Count -eq 1) -and $extractOk -and $copyOk -and $keptOk -and $notCopied -and ($newExtract.Count -eq 3)
        Report 'watch_copy_skipped_two_toasts' ([bool]$ok) (
            "extractOk=$extractOk copyOk=$copyOk kept=$keptOk notCopied=$notCopied new=[" + (Format-NotifList $newExtract) + "]")
        Stop-CaseWatcher
    } catch { try { Stop-CaseWatcher } catch { }; Report 'watch_copy_skipped_two_toasts' $false $_.Exception.Message }

    # ---------- 317N-5: English separate extract/copy notifications + English title ----------
    try {
        $case = Reset-CaseDirs 'copy-english'
        $fixture = New-FolderZipFixture $case.Stage 'copyen.zip' 'payload' @('a.txt', 'b.txt')
        Clear-WatchData $case.Local
        Write-WatchIni $case.Watch @{ copyTo = 1; copyToDir = $case.Dest; delAfterCopy = 0; watchSilent = 1; language = 'en' }
        $baseIds = @(Get-Ids (Get-SmartZipNotifications))
        $script:activeLocal = $case.Local; $script:activeProc = Start-WatcherProcess $case.Local
        $watchPid = Wait-WatchPidFile $case.Local 10
        if (!$watchPid) { throw 'watcher 未启动' }
        Start-Sleep -Milliseconds 500
        $phaseBase = @(Get-Ids (Get-SmartZipNotifications))
        Copy-Item -LiteralPath $fixture (Join-Path $case.Watch 'copyen.zip') -Force
        $rec = Wait-ExtractionResult $case.Local 'copyen.zip' '已解压' 30
        $newExtract = @(Wait-NewSmartZipNotifications $phaseBase 3 10)
        Start-Sleep -Milliseconds 900
        $newExtract = @(Get-NewSmartZipNotifications $phaseBase)
        $startToasts = @(Get-StartToasts $newExtract)
        $extractToasts = @(Get-ExtractDoneToasts $newExtract)
        $copyToasts = @(Get-CopyDoneToasts $newExtract)
        $extractToast = if ($extractToasts.Count -eq 1) { $extractToasts[0] } else { $null }
        $copyToast = if ($copyToasts.Count -eq 1) { $copyToasts[0] } else { $null }
        $extractOk = $extractToast -and $extractToast.Title -eq 'SmartZip Download Watch' -and
            $extractToast.Body.StartsWith('Extraction completed: copyen.zip') -and $extractToast.Body.Contains('Result: Success')
        $copyOk = $copyToast -and $copyToast.Title -eq 'SmartZip Download Watch' -and
            $copyToast.Body.StartsWith('Copy completed: copyen.zip') -and $copyToast.Body.Contains('Result: Success')
        $startOk = ($startToasts.Count -eq 1) -and $startToasts[0].Body.StartsWith('Extraction started: copyen.zip')
        $noMerged = @($newExtract | Where-Object { $_.Body.Contains('copy completed,') -or $_.Body.Contains('Extraction completed, copy') }).Count -eq 0
        $ok = $rec -and $extractOk -and $copyOk -and $startOk -and $noMerged -and ($newExtract.Count -eq 3)
        if ($ok) { Save-Desktop 'item317-toast-copy-en.png' }
        Report 'watch_english_two_separate_toasts' ([bool]$ok) (
            "records=$([bool]$rec) startOk=$startOk extractOk=$extractOk copyOk=$copyOk noMerged=$noMerged new=[" + (Format-NotifList $newExtract) + "]")
        Stop-CaseWatcher
    } catch { try { Stop-CaseWatcher } catch { }; Report 'watch_english_two_separate_toasts' $false $_.Exception.Message }

    # ---------- 317N-6: copyTo=0 keeps original "解压完成：" wording/timing ----------
    try {
        $case = Reset-CaseDirs 'no-copy'
        $fixture = New-FolderZipFixture $case.Stage 'nocopy.zip' 'payload' @('a.txt', 'b.txt')
        Clear-WatchData $case.Local
        Write-WatchIni $case.Watch @{ copyTo = 0; delAfterCopy = 0; watchSilent = 1 }
        $baseIds = @(Get-Ids (Get-SmartZipNotifications))
        $script:activeLocal = $case.Local; $script:activeProc = Start-WatcherProcess $case.Local
        $watchPid = Wait-WatchPidFile $case.Local 10
        if (!$watchPid) { throw 'watcher 未启动' }
        Start-Sleep -Milliseconds 500
        $phaseBase = @(Get-Ids (Get-SmartZipNotifications))
        Copy-Item -LiteralPath $fixture (Join-Path $case.Watch 'nocopy.zip') -Force
        $rec = Wait-ExtractionResult $case.Local 'nocopy.zip' '已解压' 30
        $newExtract = @(Wait-NewSmartZipNotifications $phaseBase 2 8)
        Start-Sleep -Milliseconds 900
        $newExtract = @(Get-NewSmartZipNotifications $phaseBase)
        $startToasts = @(Get-StartToasts $newExtract)
        $extractToasts = @(Get-ExtractDoneToasts $newExtract)
        $copyToasts = @(Get-CopyDoneToasts $newExtract)
        $extractToast = if ($extractToasts.Count -eq 1) { $extractToasts[0] } else { $null }
        $extractOk = $extractToast -and $extractToast.Body.StartsWith('解压完成：nocopy.zip') -and $extractToast.Body.Contains('结果：成功')
        $ok = $rec -and ($startToasts.Count -eq 1) -and $extractOk -and ($copyToasts.Count -eq 0) -and ($newExtract.Count -eq 2)
        Report 'watch_no_copy_keeps_original_toast' ([bool]$ok) (
            "startN=$($startToasts.Count) extractOk=$extractOk copyN=$($copyToasts.Count) new=[" + (Format-NotifList $newExtract) + "]")
        Stop-CaseWatcher
    } catch { try { Stop-CaseWatcher } catch { }; Report 'watch_no_copy_keeps_original_toast' $false $_.Exception.Message }

    # ---------- 317N-7: display-flow copy cancel -> extract done + copy cancelled toasts, extraction kept ----------
    try {
        $case = Reset-CaseDirs 'copy-cancel'
        # Many small files so the interactive copy progress window stays open long enough to cancel.
        $root = Join-Path $case.Stage 'root'
        $folder = Join-Path $root 'payload'
        New-Item -ItemType Directory -Path $folder -Force | Out-Null
        for ($i = 0; $i -lt 1400; $i++) {
            [IO.File]::WriteAllText((Join-Path $folder ('f' + $i + '.txt')), ('cancel-item317-' + $i), $enc)
        }
        $fixture = Join-Path $case.Stage 'cancelcopy.zip'
        Push-Location $root
        try { & $sz7 a -tzip $fixture 'payload' | Out-Null } finally { Pop-Location }
        Clear-WatchData $case.Local
        Write-WatchIni $case.Watch @{ copyTo = 1; copyToDir = $case.Dest; delAfterCopy = 1; watchSilent = 0; resultNotify = 0 }
        $baseIds = @(Get-Ids (Get-SmartZipNotifications))
        $script:activeLocal = $case.Local; $script:activeProc = Start-WatcherProcess $case.Local
        $watchPid = Wait-WatchPidFile $case.Local 10
        if (!$watchPid) { throw 'watcher 未启动' }
        Start-Sleep -Milliseconds 500
        $phaseBase = @(Get-Ids (Get-SmartZipNotifications))
        Copy-Item -LiteralPath $fixture (Join-Path $case.Watch 'cancelcopy.zip') -Force
        $cancelSeen = $false
        $copyWindowHwnd = Wait-Until {
            $h = [SzItem317Native]::FindVisible([uint32]$watchPid, 'SmartZip - 正在复制')
            if ($h -ne [IntPtr]::Zero) { return $h }
        } 30
        if ($copyWindowHwnd) {
            $cancelSeen = $true
            [void][SzItem317Native]::CloseWindow([IntPtr]$copyWindowHwnd)
        }
        $rec = Wait-ExtractionResult $case.Local 'cancelcopy.zip' '已解压' 35
        $newExtract = @(Wait-NewSmartZipNotifications $phaseBase 3 12)
        Start-Sleep -Milliseconds 900
        $newExtract = @(Get-NewSmartZipNotifications $phaseBase)
        $startToasts = @(Get-StartToasts $newExtract)
        $extractToasts = @(Get-ExtractDoneToasts $newExtract)
        $copyToasts = @(Get-CopyDoneToasts $newExtract)
        $extractToast = if ($extractToasts.Count -eq 1) { $extractToasts[0] } else { $null }
        $copyToast = if ($copyToasts.Count -eq 1) { $copyToasts[0] } else { $null }
        $extractOk = $extractToast -and $extractToast.Body.StartsWith('解压完成：cancelcopy.zip') -and $extractToast.Body.Contains('结果：成功')
        $copyOk = $copyToast -and $copyToast.Body.StartsWith('复制完成：cancelcopy.zip') -and $copyToast.Body.Contains('结果：已取消')
        $keptOk = Test-Path -LiteralPath (Join-Path $case.Watch 'payload\f0.txt')
        $sourceOk = Test-Path -LiteralPath (Join-Path $case.Watch 'cancelcopy.zip')
        $ok = $cancelSeen -and $rec -and ($startToasts.Count -eq 1) -and $extractOk -and $copyOk -and $keptOk -and $sourceOk -and ($newExtract.Count -eq 3)
        if ($ok) { Save-Desktop 'item317-toast-copy-cancel.png' }
        Report 'watch_copy_cancelled_two_toasts_keeps_extracted' ([bool]$ok) (
            "copyWindow=$cancelSeen extractOk=$extractOk copyOk=$copyOk kept=$keptOk sourceKept=$sourceOk new=[" + (Format-NotifList $newExtract) + "]")
        Stop-CaseWatcher
    } catch { try { Stop-CaseWatcher } catch { }; Report 'watch_copy_cancelled_two_toasts_keeps_extracted' $false $_.Exception.Message }

    # ---------- 317N-8: watchNotifyExtractDone=0 suppresses both extract-done and copy-done toasts ----------
    try {
        $case = Reset-CaseDirs 'notify-off'
        $fixture = New-FolderZipFixture $case.Stage 'notifyoff.zip' 'payload' @('a.txt', 'b.txt')
        Clear-WatchData $case.Local
        Write-WatchIni $case.Watch @{ copyTo = 1; copyToDir = $case.Dest; delAfterCopy = 0; watchSilent = 1; watchNotifyExtractDone = 0 }
        $baseIds = @(Get-Ids (Get-SmartZipNotifications))
        $script:activeLocal = $case.Local; $script:activeProc = Start-WatcherProcess $case.Local
        $watchPid = Wait-WatchPidFile $case.Local 10
        if (!$watchPid) { throw 'watcher 未启动' }
        Start-Sleep -Milliseconds 500
        $phaseBase = @(Get-Ids (Get-SmartZipNotifications))
        Copy-Item -LiteralPath $fixture (Join-Path $case.Watch 'notifyoff.zip') -Force
        $rec = Wait-ExtractionResult $case.Local 'notifyoff.zip' '已解压' 30
        $newExtract = @(Wait-NewSmartZipNotifications $phaseBase 1 8)
        Start-Sleep -Milliseconds 900
        $newExtract = @(Get-NewSmartZipNotifications $phaseBase)
        $startToasts = @(Get-StartToasts $newExtract)
        $extractToasts = @(Get-ExtractDoneToasts $newExtract)
        $copyToasts = @(Get-CopyDoneToasts $newExtract)
        $copiedOk = Test-Path -LiteralPath (Join-Path $case.Dest 'payload\a.txt')
        $ok = $rec -and ($startToasts.Count -eq 1) -and ($extractToasts.Count -eq 0) -and ($copyToasts.Count -eq 0) -and $copiedOk -and ($newExtract.Count -eq 1)
        Report 'watch_notify_switch_controls_both_done_toasts' ([bool]$ok) (
            "result=$($rec.Result) startN=$($startToasts.Count) extractN=$($extractToasts.Count) copyN=$($copyToasts.Count) copied=$copiedOk new=[" + (Format-NotifList $newExtract) + "]")
        Stop-CaseWatcher
    } catch { try { Stop-CaseWatcher } catch { }; Report 'watch_notify_switch_controls_both_done_toasts' $false $_.Exception.Message }
} catch {
    Report 'unexpected_error' $false $_.Exception.ToString()
} finally {
    try { Stop-CaseWatcher } catch { }
    Get-Process SmartZip -ErrorAction SilentlyContinue | Where-Object {
        try { $_.Path -eq $exe } catch { $false }
    } | ForEach-Object { try { if (!$_.HasExited) { $_.Kill() } } catch { } }
    $resultPath = Join-Path $OutDir 'item317-watch-copy-notify.log'
    $text = ($logLines -join "`r`n") + "`r`n"
    [IO.File]::WriteAllText($resultPath, $text, (New-Object System.Text.UTF8Encoding($true)))
}
if ($script:failed -gt 0) { exit 1 }
exit 0
