# 定向通知行为验证（item 301，Win11 测试机 SmartZipTest11 交互桌面运行）：
# 1) 三个下载监视通知开关（watchNotifyStartup / watchNotifyExtractStart / watchNotifyExtractDone）
#    8 种开/关组合下，通过 Windows UserNotificationListener 读取真实 toast 通知记录，
#    验证启动/开始解压/解压完成通知是否按开关出现，内容含文件名与结果摘要，且无重复。
# 2) watchSilent=1 时 toast 仍按开关出现，且进度/结果窗口不弹；resultNotify 弹窗与完成通知互不打架。
# 3) 自动解压失败时完成通知带失败原因概要；重复目录事件不刷多条通知。
# 4) 手动/右键解压（SmartZip.exe x）仍保持原有 resultNotify 语义，且不产生下载监视 toast。
# 只使用合成夹具与隔离的 LOCALAPPDATA/监视目录，不接触真实下载目录。脚本需要可交互桌面且
# 系统通知已开启（ToastEnabled=1）。
param(
    [Parameter(Mandatory)][string]$Package,
    [string]$OutDir = ''
)
$ErrorActionPreference = 'Stop'
# 统一隔离 LOCALAPPDATA/TEMP，测试不得写入真实用户预览缓存目录。
. (Join-Path $PSScriptRoot 'isolate-test-env.ps1')
$null = Initialize-TestIsolation -Name 'test-item301-watch-notify'
# 测试夹具删除走永久删除，避免污染真实回收站（产品正常运行时无此变量）。
$env:SMARTZIP_TEST_PERMANENT_DELETE = '1'
$packagePath = (Resolve-Path -LiteralPath $Package).Path
if (!$OutDir) { $OutDir = Join-Path ([IO.Path]::GetTempPath()) ('sz-item301-notify-' + [guid]::NewGuid().ToString('N')) }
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
public static class SzItem301Native {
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
    public static bool ClickButton(IntPtr window) {
        IntPtr button = IntPtr.Zero;
        EnumChildWindows(window, (h, l) => {
            var cls = new StringBuilder(64); GetClassName(h, cls, cls.Capacity);
            if (String.Equals(cls.ToString(), "Button", StringComparison.OrdinalIgnoreCase)) { button = h; return false; }
            return true;
        }, IntPtr.Zero);
        return button != IntPtr.Zero && PostMessage(button, 0x00F5, IntPtr.Zero, IntPtr.Zero);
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
        Start-Sleep -Milliseconds 120
    }
    try { return & $probe } catch { return $false }
}

# ---------- 真实 toast 通知读取（Windows UserNotificationListener） ----------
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
    return @(Get-AllToastNotifications | Where-Object { $_.Title -eq 'SmartZip 下载监视' -or $_.App -match '7-zip|SmartZip' })
}
function Get-Ids($items) {
    return @($items | ForEach-Object { $_.Id })
}
function Get-NewSmartZipNotifications($beforeIds) {
    return @(Get-SmartZipNotifications | Where-Object { $beforeIds -notcontains $_.Id })
}
function Wait-NewSmartZipNotifications($beforeIds, [int]$minCount, [int]$seconds) {
    $deadline = (Get-Date).AddSeconds($seconds)
    do {
        $new = @(Get-NewSmartZipNotifications $beforeIds)
        if ($new.Count -ge $minCount) {
            Start-Sleep -Milliseconds 350
            return @(Get-NewSmartZipNotifications $beforeIds)
        }
        Start-Sleep -Milliseconds 180
    } while ((Get-Date) -lt $deadline)
    return @(Get-NewSmartZipNotifications $beforeIds)
}
function Format-NotifList($items) {
    return @($items | ForEach-Object { "[" + $_.Title + " | " + ($_.Body -replace "`r?`n", " / ") + "]" }) -join '; '
}

# ---------- 隔离工作区/夹具 ----------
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
        if ($password) {
            & $sz7 a -tzip ('-p' + $password) $zip $fileName | Out-Null
        } else {
            & $sz7 a -tzip $zip $fileName | Out-Null
        }
        if ($LASTEXITCODE -ne 0) { throw ("7z 创建夹具失败: " + $zipName) }
    } finally { Pop-Location }
    return $zip
}
function Write-WatchIni([string]$watchDir, [hashtable]$opts) {
    $settings = @{
        watchEnabled = 1; watchAuto = 1; watchSilent = 1; resultNotify = 1
        watchRecursive = 0; watchInterval = 3600; watchStable = 3
        watchNotifyStartup = 1; watchNotifyExtractStart = 1; watchNotifyExtractDone = 1
        delSource = 0; openFolderAfter = 0; mojibakeFix = 0; winrarFallback = 0
        bsdtarFallback = 0; extractPrecheck = 0; nesting = 0; extractToSameNameFolder = 0
        autoUpdate = 0; copyTo = 0; passProbe = 1; logLevel = 5; cmdLog = 0
    }
    foreach ($key in $opts.Keys) { $settings[$key] = $opts[$key] }
    $lines = @('[set]')
    foreach ($key in @('zipDir','icon','autoUpdate','resultNotify','openFolderAfter','mojibakeFix','winrarFallback',
        'bsdtarFallback','extractPrecheck','delSource','copyTo','nesting','extractToSameNameFolder','logLevel','cmdLog',
        'passProbe','watchEnabled','watchAuto','watchSilent','watchRecursive','watchInterval','watchStable',
        'watchNotifyStartup','watchNotifyExtractStart','watchNotifyExtractDone')) {
        $value = if ($key -eq 'zipDir') { Join-Path $ws '7-zip' } elseif ($key -eq 'icon') { '' } else { $settings[$key] }
        $lines += ($key + '=' + $value)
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
function Wait-WatchPidFile([string]$local, [int]$seconds = 8) {
    return Wait-Until {
        $path = Join-Path $local 'SmartZip\watch.pid'
        if (Test-Path -LiteralPath $path) {
            try {
                $value = [int]((Read-Text $path).Trim())
                if ($value -gt 0) { return $value }
            } catch { }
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
function Wait-ExtractionResult([string]$local, [string]$name, [string]$expectedResult, [int]$seconds, [int]$watchPid, $visibleLog) {
    $deadline = (Get-Date).AddSeconds($seconds)
    while ((Get-Date) -lt $deadline) {
        if ($watchPid) {
            foreach ($title in [SzItem301Native]::VisibleTitles([uint32]$watchPid)) {
                if ($visibleLog -notcontains $title) { $visibleLog.Add($title) }
            }
        }
        $records = Read-Text (Join-Path $local 'SmartZip\watch-records.txt')
        if ($records.Contains($name) -and $records.Contains($expectedResult)) { return $true }
        Start-Sleep -Milliseconds 150
    }
    return $false
}
function Reset-CaseDirs([string]$caseName) {
    $dir = Join-Path $OutDir ('case-' + $caseName)
    $local = Join-Path $dir 'localappdata'
    $watch = Join-Path $dir 'downloads'
    $stage = Join-Path $dir 'stage'
    New-Item -ItemType Directory -Path $local, $watch, $stage -Force | Out-Null
    return [pscustomobject]@{ Root = $dir; Local = $local; Watch = $watch; Stage = $stage }
}

$script:mainProc = $null
$script:mainLocal = ''
try {
    $access = Get-ToastAccess
    $toastReg = 0
    try {
        $pn = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\PushNotifications'
        if (Test-Path $pn) { $toastReg = [int](Get-ItemProperty -Path $pn -Name ToastEnabled -ErrorAction SilentlyContinue).ToastEnabled }
    } catch { }
    Report 'precondition_notification_center_records_toasts' ($access -eq 'Allowed') ("access=$access toastEnabled=$toastReg")
    if ($access -ne 'Allowed') { throw '系统通知访问未授权，无法验证真实 toast' }

    # ---------- 301-1: 8 种通知开关组合矩阵（全程 watchSilent=1, resultNotify=1） ----------
    for ($mask = 0; $mask -lt 8; $mask++) {
        $startupOn = (($mask -band 4) -ne 0)
        $startOn = (($mask -band 2) -ne 0)
        $doneOn = (($mask -band 1) -ne 0)
        $case = Reset-CaseDirs ('matrix-' + $mask)
        $fixture = New-ZipFixture $case.Stage ('combo' + $mask + '.zip') ('combo' + $mask + '.txt') ('toast-item301-' + $mask)
        Clear-WatchData $case.Local
        Write-WatchIni $case.Watch @{
            watchSilent = 1; resultNotify = 1
            watchNotifyStartup = if ($startupOn) { 1 } else { 0 }
            watchNotifyExtractStart = if ($startOn) { 1 } else { 0 }
            watchNotifyExtractDone = if ($doneOn) { 1 } else { 0 }
        }
        $baseIds = @(Get-Ids (Get-SmartZipNotifications))
        $proc = Start-WatcherProcess $case.Local
        $watchPid = Wait-WatchPidFile $case.Local 10
        if (!$watchPid) { Report ('matrix_' + $mask) $false 'watcher 未启动'; Stop-WatcherProcess $proc $case.Local; continue }
        $visible = New-Object System.Collections.Generic.List[string]

        if ($startupOn) {
            $newStartup = @(Wait-NewSmartZipNotifications $baseIds 1 5)
            if ($mask -eq 7) { Save-Desktop 'toast-startup.png' }
        } else {
            Start-Sleep -Milliseconds 1300
            $newStartup = @(Get-NewSmartZipNotifications $baseIds)
        }
        $startupTitlesOk = $true
        foreach ($n in $newStartup) {
            if ($n.Title -ne 'SmartZip 下载监视' -or $n.Body -notmatch '下载监视已启动') { $startupTitlesOk = $false }
        }
        $startupCountOk = if ($startupOn) { $newStartup.Count -eq 1 } else { $newStartup.Count -eq 0 }

        $phaseBase = @(Get-Ids (Get-SmartZipNotifications))
        Copy-Item -LiteralPath $fixture (Join-Path $case.Watch ('combo' + $mask + '.zip')) -Force
        $extracted = Wait-ExtractionResult $case.Local ('combo' + $mask + '.zip') '已解压' 20 $watchPid $visible
        $expectedNew = $(if ($startOn) { 1 } else { 0 }) + $(if ($doneOn) { 1 } else { 0 })
        if ($expectedNew -gt 0) {
            $newExtract = @(Wait-NewSmartZipNotifications $phaseBase $expectedNew 6)
        } else {
            Start-Sleep -Milliseconds 1400
            $newExtract = @(Get-NewSmartZipNotifications $phaseBase)
        }
        for ($i = 0; $i -lt 4; $i++) {
            foreach ($title in [SzItem301Native]::VisibleTitles([uint32]$watchPid)) {
                if ($visible -notcontains $title) { $visible.Add($title) }
            }
            Start-Sleep -Milliseconds 100
        }
        if ($mask -eq 7) { Save-Desktop 'toast-extract.png' }
        $startToasts = @($newExtract | Where-Object { $_.Body.StartsWith('开始解压：') })
        $doneToasts = @($newExtract | Where-Object { $_.Body.StartsWith('解压完成：') })
        $startupOk = $startupCountOk -and $startupTitlesOk
        $startCountOk = $startToasts.Count -eq $(if ($startOn) { 1 } else { 0 })
        $doneCountOk = $doneToasts.Count -eq $(if ($doneOn) { 1 } else { 0 })
        $startBodyOk = $true
        if ($startOn) {
            $startBodyOk = ($startToasts.Count -eq 1) -and $startToasts[0].Title -eq 'SmartZip 下载监视' -and
                $startToasts[0].Body.Contains('开始解压：combo' + $mask + '.zip')
        }
        $doneBodyOk = $true
        if ($doneOn) {
            $doneBodyOk = ($doneToasts.Count -eq 1) -and $doneToasts[0].Title -eq 'SmartZip 下载监视' -and
                $doneToasts[0].Body.Contains('解压完成：combo' + $mask + '.zip') -and $doneToasts[0].Body.Contains('结果：成功')
        }
        $noOther = $newExtract.Count -eq $expectedNew
        $noUi = $visible.Count -eq 0
        $records = Read-Text (Join-Path $case.Local 'SmartZip\watch-records.txt')
        $silentModeOk = $records.Contains('静默后台')
        $ok = $extracted -and $startupOk -and $startCountOk -and $doneCountOk -and $startBodyOk -and $doneBodyOk -and $noOther -and $noUi -and $silentModeOk
        $detail = "startupOn=$startupOn startOn=$startOn doneOn=$doneOn startupN=" + $newStartup.Count +
            " extractN=" + $newExtract.Count + " extracted=$extracted startupOk=$startupOk startN=" + $startToasts.Count +
            " doneN=" + $doneToasts.Count + " startBody=$startBodyOk doneBody=$doneBodyOk noOther=$noOther" +
            " noUi=$noUi silentMode=$silentModeOk visible=[" + ($visible -join ',') + "] new=[" + (Format-NotifList $newExtract) + "]"
        Report ('matrix_' + $mask + '_S' + [int]$startupOn + 'X' + [int]$startOn + 'D' + [int]$doneOn) $ok $detail
        Stop-WatcherProcess $proc $case.Local
    }

    # ---------- 301-2: 自动解压失败 toast 带失败原因概要 ----------
    try {
        $case = Reset-CaseDirs 'failure'
        $fixture = New-ZipFixture $case.Stage 'secret301.zip' 'secret.txt' 'synthetic-secret-content' 'SynthPass301'
        Clear-WatchData $case.Local
        Write-WatchIni $case.Watch @{ watchSilent = 1; resultNotify = 1 }
        $baseIds = @(Get-Ids (Get-SmartZipNotifications))
        $proc = Start-WatcherProcess $case.Local
        $watchPid = Wait-WatchPidFile $case.Local 10
        $newStartup = @(Wait-NewSmartZipNotifications $baseIds 1 5)
        $visible = New-Object System.Collections.Generic.List[string]
        $phaseBase = @(Get-Ids (Get-SmartZipNotifications))
        Copy-Item -LiteralPath $fixture (Join-Path $case.Watch 'secret301.zip') -Force
        $failedRecorded = Wait-ExtractionResult $case.Local 'secret301.zip' '失败' 25 $watchPid $visible
        $newExtract = @(Wait-NewSmartZipNotifications $phaseBase 2 6)
        $startToasts = @($newExtract | Where-Object { $_.Body.StartsWith('开始解压：') })
        $doneToasts = @($newExtract | Where-Object { $_.Body.StartsWith('解压完成：') })
        $doneBody = if ($doneToasts.Count -ge 1) { $doneToasts[0].Body } else { '' }
        $hasReason = $doneBody.Contains('结果：失败（') -and ($doneBody.Contains('密码') -or $doneBody.Contains('加密') -or $doneBody.Contains('失败'))
        $ok = $failedRecorded -and ($newStartup.Count -eq 1) -and ($newExtract.Count -eq 2) -and
            ($startToasts.Count -eq 1) -and ($doneToasts.Count -eq 1) -and $hasReason -and ($visible.Count -eq 0)
        Report 'failure_toast_has_reason_summary' $ok (
            "failedRecorded=$failedRecorded startupN=" + $newStartup.Count + " extractN=" + $newExtract.Count +
            " hasReason=$hasReason noUi=" + ($visible.Count -eq 0) + " new=[" + (Format-NotifList $newExtract) + "]")
        Stop-WatcherProcess $proc $case.Local
    } catch { Report 'failure_toast_has_reason_summary' $false $_.Exception.Message }

    # ---------- 301-3: 重复目录事件/多次触碰不重复刷开始和完成通知 ----------
    try {
        $case = Reset-CaseDirs 'dedup'
        $fixture = New-ZipFixture $case.Stage 'dup301.zip' 'dup301.txt' 'dedup-item301'
        Clear-WatchData $case.Local
        Write-WatchIni $case.Watch @{ watchSilent = 1; resultNotify = 1 }
        $baseIds = @(Get-Ids (Get-SmartZipNotifications))
        $proc = Start-WatcherProcess $case.Local
        $watchPid = Wait-WatchPidFile $case.Local 10
        $newStartup = @(Wait-NewSmartZipNotifications $baseIds 1 5)
        $visible = New-Object System.Collections.Generic.List[string]
        $phaseBase = @(Get-Ids (Get-SmartZipNotifications))
        $dest = Join-Path $case.Watch 'dup301.zip'
        Copy-Item -LiteralPath $fixture $dest -Force
        for ($i = 0; $i -lt 8; $i++) {
            try { (Get-Item -LiteralPath $dest).LastWriteTime = (Get-Date) } catch { }
            Start-Sleep -Milliseconds 140
        }
        $done = Wait-ExtractionResult $case.Local 'dup301.zip' '已解压' 25 $watchPid $visible
        $newExtract = @(Wait-NewSmartZipNotifications $phaseBase 2 6)
        Start-Sleep -Milliseconds 700
        $newExtract = @(Get-NewSmartZipNotifications $phaseBase)
        $records = Read-Text (Join-Path $case.Local 'SmartZip\watch-records.txt')
        $recordCount = ([regex]::Matches($records, '(?m)^record\t[^\r\n]*dup301\.zip[^\r\n]*$')).Count
        $ok = $done -and ($newStartup.Count -eq 1) -and ($newExtract.Count -eq 2) -and ($recordCount -eq 1) -and ($visible.Count -eq 0)
        Report 'duplicate_events_no_toast_spam' $ok (
            "done=$done startupN=" + $newStartup.Count + " extractN=" + $newExtract.Count +
            " recordLines=$recordCount noUi=" + ($visible.Count -eq 0) + " new=[" + (Format-NotifList $newExtract) + "]")
        Stop-WatcherProcess $proc $case.Local
    } catch { Report 'duplicate_events_no_toast_spam' $false $_.Exception.Message }

    # ---------- 301-4: 展示流程模式 + resultNotify=0：不弹结果窗，完成 toast 仍按开关出现 ----------
    try {
        $case = Reset-CaseDirs 'display-no-result'
        $fixture = New-ZipFixture $case.Stage 'flownoresult301.zip' 'flownoresult301.txt' 'display-flow-item301'
        Clear-WatchData $case.Local
        Write-WatchIni $case.Watch @{ watchSilent = 0; resultNotify = 0; watchNotifyStartup = 0 }
        $baseIds = @(Get-Ids (Get-SmartZipNotifications))
        $proc = Start-WatcherProcess $case.Local
        $watchPid = Wait-WatchPidFile $case.Local 10
        $visible = New-Object System.Collections.Generic.List[string]
        $phaseBase = @(Get-Ids (Get-SmartZipNotifications))
        Copy-Item -LiteralPath $fixture (Join-Path $case.Watch 'flownoresult301.zip') -Force
        $done = Wait-ExtractionResult $case.Local 'flownoresult301.zip' '已解压' 20 $watchPid $visible
        $newExtract = @(Wait-NewSmartZipNotifications $phaseBase 2 6)
        $sawResultDialog = $visible -contains 'SmartZip - 解压结果通知'
        $records = Read-Text (Join-Path $case.Local 'SmartZip\watch-records.txt')
        $ok = $done -and ($newExtract.Count -eq 2) -and (!$sawResultDialog) -and $records.Contains('展示解压流程')
        Report 'display_flow_resultNotify0_no_dialog_but_toasts' $ok (
            "done=$done extractN=" + $newExtract.Count + " sawResultDialog=$sawResultDialog visible=[" + ($visible -join ',') +
            "] new=[" + (Format-NotifList $newExtract) + "]")
        Stop-WatcherProcess $proc $case.Local
    } catch { Report 'display_flow_resultNotify0_no_dialog_but_toasts' $false $_.Exception.Message }

    # ---------- 301-5: 展示流程模式 + resultNotify=1：摘要窗照常出现，完成 toast 仍独立出现 ----------
    try {
        $case = Reset-CaseDirs 'display-result'
        $fixture = New-ZipFixture $case.Stage 'flowresult301.zip' 'flowresult301.txt' 'display-result-item301'
        Clear-WatchData $case.Local
        Write-WatchIni $case.Watch @{ watchSilent = 0; resultNotify = 1; watchNotifyStartup = 0; hideRunSize = 3600 }
        $baseIds = @(Get-Ids (Get-SmartZipNotifications))
        $proc = Start-WatcherProcess $case.Local
        $watchPid = Wait-WatchPidFile $case.Local 10
        $visible = New-Object System.Collections.Generic.List[string]
        $phaseBase = @(Get-Ids (Get-SmartZipNotifications))
        Copy-Item -LiteralPath $fixture (Join-Path $case.Watch 'flowresult301.zip') -Force
        $dialogHwnd = Wait-Until {
            $h = [SzItem301Native]::FindVisible([uint32]$watchPid, 'SmartZip - 解压结果通知')
            if ($h -ne [IntPtr]::Zero) { return $h }
        } 20
        $dialogShown = ($dialogHwnd -and $dialogHwnd -ne [IntPtr]::Zero)
        if ($dialogShown) {
            Save-Desktop 'result-dialog.png'
            [void][SzItem301Native]::ClickButton([IntPtr]$dialogHwnd)
        }
        $dismissed = Wait-Until { [SzItem301Native]::FindVisible([uint32]$watchPid, 'SmartZip - 解压结果通知') -eq [IntPtr]::Zero } 10
        $done = Wait-ExtractionResult $case.Local 'flowresult301.zip' '已解压' 20 $watchPid $visible
        $newExtract = @(Wait-NewSmartZipNotifications $phaseBase 2 6)
        $startToasts = @($newExtract | Where-Object { $_.Body.StartsWith('开始解压：') })
        $doneToasts = @($newExtract | Where-Object { $_.Body.StartsWith('解压完成：') })
        $ok = $dialogShown -and $dismissed -and $done -and ($startToasts.Count -eq 1) -and ($doneToasts.Count -eq 1)
        Report 'display_flow_resultNotify1_dialog_and_toasts_coexist' $ok (
            "dialogShown=$dialogShown dismissed=$dismissed done=$done startN=" + $startToasts.Count +
            " doneN=" + $doneToasts.Count + " new=[" + (Format-NotifList $newExtract) + "]")
        Stop-WatcherProcess $proc $case.Local
    } catch { Report 'display_flow_resultNotify1_dialog_and_toasts_coexist' $false $_.Exception.Message }

    # ---------- 301-6: 手动/右键解压保持原有 resultNotify 语义，且不产生下载监视 toast ----------
    try {
        $case = Reset-CaseDirs 'manual'
        $fixture = New-ZipFixture $case.Stage 'manual301.zip' 'manual301.txt' 'manual-item301'
        Clear-WatchData $case.Local
        Write-WatchIni $case.Watch @{ watchEnabled = 0; watchSilent = 1; resultNotify = 1; watchNotifyStartup = 1; watchNotifyExtractStart = 1; watchNotifyExtractDone = 1 }
        $oldLocal = $env:LOCALAPPDATA
        $env:LOCALAPPDATA = $case.Local
        try {
            # resultNotify=1：手动解压应照常弹出「SmartZip - 解压结果通知」摘要窗，且不发下载监视 toast
            $baseIds = @(Get-Ids (Get-SmartZipNotifications))
            $outOne = Join-Path $case.Root 'out1'
            New-Item -ItemType Directory -Path $outOne -Force | Out-Null
            Copy-Item -LiteralPath $fixture (Join-Path $outOne 'manual301.zip') -Force
            $p1 = Start-Process -FilePath $exe -ArgumentList @('x', '--open-folder=off', '--mojibake=off', '--output=source', '--layout=archive-name', '--source=keep', (Join-Path $outOne 'manual301.zip')) -WorkingDirectory $ws -PassThru
            $manualDialog = Wait-Until {
                $h = [SzItem301Native]::FindVisible([uint32]$p1.Id, 'SmartZip - 解压结果通知')
                if ($h -ne [IntPtr]::Zero) { return $h }
                if ($p1.HasExited) { return $false }
            } 20
            $manualShown = [bool]$manualDialog
            if ($manualShown) { [void][SzItem301Native]::ClickButton([IntPtr]$manualDialog) }
            if (!$p1.WaitForExit(15000)) { try { $p1.Kill() } catch { } }
            Start-Sleep -Milliseconds 600
            $manualToasts1 = @(Get-NewSmartZipNotifications $baseIds)
            # resultNotify=0：手动解压不弹摘要窗
            Write-WatchIni $case.Watch @{ watchEnabled = 0; watchSilent = 1; resultNotify = 0 }
            $outTwo = Join-Path $case.Root 'out2'
            New-Item -ItemType Directory -Path $outTwo -Force | Out-Null
            Copy-Item -LiteralPath $fixture (Join-Path $outTwo 'manual301.zip') -Force
            $p2 = Start-Process -FilePath $exe -ArgumentList @('x', '--open-folder=off', '--mojibake=off', '--output=source', '--layout=archive-name', '--source=keep', (Join-Path $outTwo 'manual301.zip')) -WorkingDirectory $ws -PassThru
            $offDialog = Wait-Until {
                $h = [SzItem301Native]::FindVisible([uint32]$p2.Id, 'SmartZip - 解压结果通知')
                if ($h -ne [IntPtr]::Zero) { return $h }
                if ($p2.HasExited) { return $false }
            } 15
            $manualShownWhenOff = [bool]$offDialog
            if ($offDialog -and $offDialog -ne [IntPtr]::Zero) { [void][SzItem301Native]::ClickButton([IntPtr]$offDialog) }
            $p2Exited = $p2.WaitForExit(15000)
            if (!$p2Exited) { try { $p2.Kill() } catch { } }
            Start-Sleep -Milliseconds 500
            $manualToasts2 = @(Get-NewSmartZipNotifications $baseIds)
            $ok = $manualShown -and (!$manualShownWhenOff) -and ($manualToasts1.Count -eq 0) -and ($manualToasts2.Count -eq 0)
            Report 'manual_extraction_keeps_resultNotify_without_watch_toasts' $ok (
                "resultNotify1Dialog=$manualShown resultNotify0Dialog=$manualShownWhenOff watchToasts=" +
                $manualToasts1.Count + "/" + $manualToasts2.Count)
        } finally { $env:LOCALAPPDATA = $oldLocal }
    } catch { Report 'manual_extraction_keeps_resultNotify_without_watch_toasts' $false $_.Exception.Message }
} catch {
    Report 'unexpected_error' $false $_.Exception.ToString()
} finally {
    if ($script:mainProc) { try { Stop-WatcherProcess $script:mainProc $script:mainLocal } catch { } }
    # 兜底清理本工作区启动的下载监视进程，避免残留托盘图标/占用。
    Get-Process SmartZip -ErrorAction SilentlyContinue | Where-Object {
        try { $_.Path -eq $exe } catch { $false }
    } | ForEach-Object { try { if (!$_.HasExited) { $_.Kill() } } catch { } }
    $resultPath = Join-Path $OutDir 'item301-notify.log'
    $text = ($logLines -join "`r`n") + "`r`n"
    [IO.File]::WriteAllText($resultPath, $text, (New-Object System.Text.UTF8Encoding($true)))
}
if ($script:failed -gt 0) { exit 1 }
exit 0
