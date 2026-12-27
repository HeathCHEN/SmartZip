# Targeted headless checks for item 256: download watcher tries password library and dictionary
# candidates before asking for manual extraction, and only notifies after all candidates fail.
# Uses synthetic encrypted archives / passwords only; never reads real user vaults or archives.
param(
    [Parameter(Mandatory)][string]$Package,
    [string]$OutDir = ''
)
$ErrorActionPreference = 'Stop'
# 统一隔离 LOCALAPPDATA/TEMP，测试不得写入真实用户预览缓存目录。
. (Join-Path $PSScriptRoot 'isolate-test-env.ps1')
$null = Initialize-TestIsolation -Name 'test-item256-watch-passwords'
# 测试夹具删除走永久删除，避免污染真实回收站（产品正常运行时无此变量）。
$env:SMARTZIP_TEST_PERMANENT_DELETE = '1'
$packagePath = (Resolve-Path -LiteralPath $Package).Path
if (!$OutDir) { $OutDir = Join-Path ([IO.Path]::GetTempPath()) ('sz-item256-' + [guid]::NewGuid().ToString('N')) }
$OutDir = [IO.Path]::GetFullPath($OutDir)
if (Test-Path -LiteralPath $OutDir) { Remove-Item -LiteralPath $OutDir -Recurse -Force }
New-Item -ItemType Directory -Path $OutDir -Force | Out-Null

$ws = Join-Path $OutDir 'workspace'
New-Item -ItemType Directory -Path $ws -Force | Out-Null
Copy-Item -LiteralPath (Join-Path $packagePath 'SmartZip.exe') (Join-Path $ws 'SmartZip.exe') -Force
Copy-Item -LiteralPath (Join-Path $packagePath '7-zip') (Join-Path $ws '7-zip') -Recurse -Force
if (Test-Path -LiteralPath (Join-Path $packagePath 'SmartZip.Settings.exe')) {
    Copy-Item -LiteralPath (Join-Path $packagePath 'SmartZip.Settings.exe') (Join-Path $ws 'SmartZip.Settings.exe') -Force
}
$exe = Join-Path $ws 'SmartZip.exe'
$sz7 = Join-Path $ws '7-zip\7z.exe'
$local = Join-Path $ws 'localappdata'
New-Item -ItemType Directory -Path $local -Force | Out-Null
$enc = New-Object System.Text.UTF8Encoding($false)

Add-Type -ErrorAction SilentlyContinue -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
using System.Text;
public static class SzWin256 {
    public delegate bool EnumProc(IntPtr h, IntPtr l);
    [DllImport("user32.dll")] static extern bool EnumWindows(EnumProc p, IntPtr l);
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetWindowText(IntPtr h, StringBuilder b, int n);
    [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr h);
    public static string[] VisibleTitles(uint target) {
        var list = new System.Collections.Generic.List<string>();
        EnumWindows((h, l) => {
            uint pid; GetWindowThreadProcessId(h, out pid);
            if (pid != target) return true;
            var sb = new StringBuilder(512); GetWindowText(h, sb, sb.Capacity);
            if (sb.Length > 0) list.Add(sb.ToString());
            return true;
        }, IntPtr.Zero);
        return list.ToArray();
    }
}
"@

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
            $decoded += $v.Replace('%0A', "`n").Replace('%0D', "`r").Replace('%09', "`t").Replace('%25', '%')
        }
        $records += [pscustomobject]@{
            Time = $decoded[0]; Path = $decoded[1]; Name = $decoded[2]; SourceDir = $decoded[3]
            Result = $decoded[4]; Reason = $decoded[5]; Output = $decoded[6]; Mode = $decoded[7]
        }
    }
    return $records
}
function Write-WatchIni([string]$watchDir, [string]$extra = '') {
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
delWhenHasPass=0
copyTo=0
addDir2Pass=0
dynamicPassSort=1
autoAddPass=0
logLevel=5
cmdLog=0
passProbe=1
passProbeThreads=0
watchEnabled=1
watchNotifyStartup=0
watchNotifyExtractStart=0
watchNotifyExtractDone=0
watchAuto=1
watchRecursive=0
watchInterval=3600
watchStable=3
"@
    $ini += "`r`n" + $extra + "`r`n[watchDirs]`r`n1=$watchDir`r`n"
    [IO.File]::WriteAllText((Join-Path $ws 'SmartZip.ini'), $ini, $enc)
}
function Start-Watcher {
    $oldLocal = $env:LOCALAPPDATA
    $env:LOCALAPPDATA = $local
    . (Join-Path $PSScriptRoot 'watch-test-session.ps1'); Start-SmartZipWatchTestSession
    try {
        foreach ($f in 'watch.pid','watch.log','watch-state.txt','watch-mode.txt') {
            Remove-Item -LiteralPath (Join-Path $local ('SmartZip\' + $f)) -Force -ErrorAction SilentlyContinue
        }
        $watcher = Start-Process -FilePath $exe -ArgumentList '--watch' -WorkingDirectory $ws -PassThru -WindowStyle Hidden
        # 等监视进程完成初始化并写入 watch.pid 后再投递文件，避免启动瞬间目录事件尚未注册导致漏检。
        $pidPath = Join-Path $local 'SmartZip\watch.pid'
        $deadline = (Get-Date).AddSeconds(10)
        while ((Get-Date) -lt $deadline -and -not (Test-Path -LiteralPath $pidPath)) { Start-Sleep -Milliseconds 100 }
        Start-Sleep -Milliseconds 300
        return $watcher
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
function Wait-File([string]$path, [int]$seconds) {
    return Wait-Until { Test-Path -LiteralPath $path } $seconds
}
function Stop-ProcessSafe($proc) {
    if ($proc -and -not $proc.HasExited) { try { $proc.Kill(); $proc.WaitForExit(3000) | Out-Null } catch {} }
}

$failed = 0
function Report([string]$name, [bool]$ok, [string]$detail) {
    Write-Output ("CASE|$name|" + $(if ($ok) { 'PASS' } else { 'FAIL' }) + "|" + $detail)
    if (!$ok) { $script:failed++ }
}

$wp = $null
# ---------- 256-1: encrypted archive matched by password library candidate ----------
try {
    $d = Join-Path $OutDir 'vault-hit'
    $watchDir = Join-Path $d 'downloads'
    $src = Join-Path $d 'src'
    New-Item -ItemType Directory -Path $watchDir, $src -Force | Out-Null
    Set-Content -LiteralPath (Join-Path $src 'vault-ok.txt') -Value 'vault-ok' -Encoding ASCII
    New-EncryptedZip (Join-Path $src 'vault-hit.zip') $src 'VaultPass256' @('vault-ok.txt')
    Write-WatchIni $watchDir @"
[password]
1=WrongPassBefore
2=VaultPass256
3=WrongPassAfter
[passwordSort]
1=0
2=0
3=0
[temp]
lastPass=
"@
    $wp = Start-Watcher
    Copy-Item -LiteralPath (Join-Path $src 'vault-hit.zip') (Join-Path $watchDir 'vault-hit.zip') -Force
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $done = Wait-Until {
        $log = Read-Text (Join-Path $local 'SmartZip\watch.log')
        return ((Test-Path -LiteralPath (Join-Path $watchDir 'vault-ok.txt')) -and ($log -match '自动解压完成'))
    } 60
    $sw.Stop()
    Start-Sleep -Milliseconds 500
    $log = Read-Text (Join-Path $local 'SmartZip\watch.log')
    $records = @(Read-Records (Join-Path $local 'SmartZip\watch-records.txt'))
    $hit = @($records | Where-Object { $_.Name -eq 'vault-hit.zip' }) | Select-Object -First 1
    $recordOk = $hit -and $hit.Result -eq '已解压' -and $hit.Mode -eq '静默后台' -and $hit.Reason -match '加密压缩包'
    $fileOk = Test-Path -LiteralPath (Join-Path $watchDir 'vault-ok.txt')
    $logDone = [bool]($log -match '自动解压完成')
    $ok = $done -and ($log -notmatch '跳过加密压缩包') -and $recordOk
    Report 'watch_encrypted_zip_vault_hit' $ok ("done=" + $done + " elapsed=" + [Math]::Round($sw.Elapsed.TotalSeconds, 2) + " file=" + $fileOk + " logDone=" + $logDone + " manualLog=" + [bool]($log -match '跳过加密压缩包') + " recordOk=" + [bool]$recordOk + " out=" + $(if ($hit) { $hit.Output } else { '' }))
} catch { Report 'watch_encrypted_zip_vault_hit' $false $_.Exception.Message }
finally { Stop-ProcessSafe $wp; $wp = $null }

# ---------- 256-2: encrypted archive matched by dictionary after password library fails ----------
try {
    $d = Join-Path $OutDir 'dict-hit'
    $watchDir = Join-Path $d 'downloads'
    $src = Join-Path $d 'src'
    New-Item -ItemType Directory -Path $watchDir, $src -Force | Out-Null
    Set-Content -LiteralPath (Join-Path $src 'dict-ok.txt') -Value 'dict-ok' -Encoding ASCII
    $dict = Join-Path $d 'dict.txt'
    $lines = @(); 1..12 | ForEach-Object { $lines += ('wrong-dict-' + $_) }; $lines[7] = 'DictPass256'
    [IO.File]::WriteAllLines($dict, $lines, $enc)
    New-EncryptedZip (Join-Path $src 'dict-hit.zip') $src 'DictPass256' @('dict-ok.txt')
    Write-WatchIni $watchDir @"
passDictFile=$dict
[password]
1=WrongVaultOnly
[passwordSort]
1=0
[temp]
lastPass=
"@
    $wp = Start-Watcher
    Copy-Item -LiteralPath (Join-Path $src 'dict-hit.zip') (Join-Path $watchDir 'dict-hit.zip') -Force
    $done = Wait-Until {
        $log = Read-Text (Join-Path $local 'SmartZip\watch.log')
        return ((Test-Path -LiteralPath (Join-Path $watchDir 'dict-ok.txt')) -and ($log -match '自动解压完成'))
    } 60
    Start-Sleep -Milliseconds 500
    $log = Read-Text (Join-Path $local 'SmartZip\watch.log')
    $records = @(Read-Records (Join-Path $local 'SmartZip\watch-records.txt'))
    $hit = @($records | Where-Object { $_.Name -eq 'dict-hit.zip' }) | Select-Object -First 1
    $recordOk = $hit -and $hit.Result -eq '已解压' -and $hit.Mode -eq '静默后台' -and $hit.Reason -match '加密压缩包'
    $ok = $done -and ($log -notmatch '跳过加密压缩包') -and $recordOk
    Report 'watch_encrypted_zip_dict_hit' $ok ("done=" + $done + " completedLog=" + [bool]($log -match '自动解压完成') + " recordOk=" + [bool]$recordOk)
} catch { Report 'watch_encrypted_zip_dict_hit' $false $_.Exception.Message }
finally { Stop-ProcessSafe $wp; $wp = $null }

# ---------- 256-3: all candidates fail in silent mode -> record real failure reason, no popup/UI, never skip ----------
try {
    $d = Join-Path $OutDir 'all-fail'
    $watchDir = Join-Path $d 'downloads'
    $src = Join-Path $d 'src'
    New-Item -ItemType Directory -Path $watchDir, $src -Force | Out-Null
    Set-Content -LiteralPath (Join-Path $src 'locked.txt') -Value 'locked' -Encoding ASCII
    $dict = Join-Path $d 'dict.txt'
    [IO.File]::WriteAllLines($dict, @('wrong-dict-1','wrong-dict-2','wrong-dict-3'), $enc)
    New-EncryptedZip (Join-Path $src 'locked.zip') $src 'NoSuchPass256' @('locked.txt')
    Write-WatchIni $watchDir @"
passDictFile=$dict
[password]
1=WrongVaultA
2=WrongVaultB
[passwordSort]
1=0
2=0
[temp]
lastPass=
"@
    $wp = Start-Watcher
    Copy-Item -LiteralPath (Join-Path $src 'locked.zip') (Join-Path $watchDir 'locked.zip') -Force
    $recorded = Wait-Until {
        $log = Read-Text (Join-Path $local 'SmartZip\watch.log')
        $state = Read-Text (Join-Path $local 'SmartZip\watch-state.txt')
        return (($log -match '自动解压失败') -and ($state -match '\tfailed\t'))
    } 60
    $seenPopup = $false
    for ($i = 0; $i -lt 10; $i++) {
        $titles = @([SzWin256]::VisibleTitles([uint32]$wp.Id))
        if ($titles -contains 'SmartZip - 下载监视') { $seenPopup = $true; break }
        Start-Sleep -Milliseconds 80
    }
    Start-Sleep -Milliseconds 500
    $log = Read-Text (Join-Path $local 'SmartZip\watch.log')
    $state = Read-Text (Join-Path $local 'SmartZip\watch-state.txt')
    $records = @(Read-Records (Join-Path $local 'SmartZip\watch-records.txt'))
    $locked = @($records | Where-Object { $_.Name -eq 'locked.zip' }) | Select-Object -First 1
    $manualLog = $log -match '跳过加密压缩包'
    $stateSkipped = $state -match '\tskipped\t'
    $stateFailed = $state -match '\tfailed\t'
    $recordOk = $locked -and $locked.Result -eq '失败' -and $locked.Reason -match '密码|加密' -and $locked.Mode -eq '静默后台'
    $notExtracted = -not (Test-Path -LiteralPath (Join-Path $watchDir 'locked.txt'))
    $ok = $recorded -and (-not $seenPopup) -and (-not $manualLog) -and (-not $stateSkipped) -and $stateFailed -and $recordOk -and $notExtracted
    Report 'watch_encrypted_all_fail_recorded' $ok ("recorded=" + $recorded + " popup=" + $seenPopup + " manualLog=" + $manualLog + " skipped=" + $stateSkipped + " failed=" + $stateFailed + " recordOk=" + [bool]$recordOk + " notExtracted=" + $notExtracted)
} catch { Report 'watch_encrypted_all_fail_recorded' $false $_.Exception.Message }
finally { Stop-ProcessSafe $wp; $wp = $null }

if ($failed -gt 0) { exit 1 }
