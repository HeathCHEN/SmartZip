# Targeted headless checks for item 264: download watcher runs the same smart-extract pipeline
# as right-click extraction (encrypted auto password, conflict auto-rename, nested/split flow),
# supports silent background vs normal visible flow, and records the actual mode/reason.
# Uses synthetic archives / passwords only; never reads real user vaults or archives.
param(
    [Parameter(Mandatory)][string]$Package,
    [string]$OutDir = ''
)
$ErrorActionPreference = 'Stop'
# 统一隔离 LOCALAPPDATA/TEMP，测试不得写入真实用户预览缓存目录。
. (Join-Path $PSScriptRoot 'isolate-test-env.ps1')
$null = Initialize-TestIsolation -Name 'test-item264-watch-flow'
# 测试夹具删除走永久删除，避免污染真实回收站（产品正常运行时无此变量）。
$env:SMARTZIP_TEST_PERMANENT_DELETE = '1'
$packagePath = (Resolve-Path -LiteralPath $Package).Path
if (!$OutDir) { $OutDir = Join-Path ([IO.Path]::GetTempPath()) ('sz-item264-' + [guid]::NewGuid().ToString('N')) }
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

Add-Type -ErrorAction SilentlyContinue -TypeDefinition @"
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Text;
public static class SzWin264 {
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
        if (button == IntPtr.Zero) return false;
        return PostMessage(button, 0x00F5, IntPtr.Zero, IntPtr.Zero);
    }
    public static bool CloseWindow(IntPtr window) {
        if (ClickButton(window)) return true;
        return PostMessage(window, 0x0010, IntPtr.Zero, IntPtr.Zero);
    }
}
"@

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
        if ($LASTEXITCODE -ne 0) { throw ("7z encrypted failed: " + ($out -join "`n")) }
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
resultNotify=1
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
        Start-Sleep -Milliseconds 120
    }
    try { return [bool](& $probe) } catch { return $false }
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
# ---------- 264-1: encrypted archive auto password + conflict auto-rename + silent mode ----------
try {
    $d = Join-Path $OutDir 'encrypted-conflict'
    $watchDir = Join-Path $d 'downloads'
    $src = Join-Path $d 'src'
    New-Item -ItemType Directory -Path $watchDir, $src -Force | Out-Null
    Set-Content -LiteralPath (Join-Path $src 'same.txt') -Value 'new-content-264' -Encoding ASCII
    New-EncryptedZip (Join-Path $src 'conflict.zip') $src 'Pass264' @('same.txt')
    Set-Content -LiteralPath (Join-Path $watchDir 'same.txt') -Value 'old-content' -Encoding ASCII
    Write-WatchIni $watchDir @"
[password]
1=WrongPass264
2=Pass264
[passwordSort]
1=0
2=0
[temp]
lastPass=
"@
    $wp = Start-Watcher
    Copy-Item -LiteralPath (Join-Path $src 'conflict.zip') (Join-Path $watchDir 'conflict.zip') -Force
    $script:sawUi = $false
    $done = Wait-Until {
        $titles = @([SzWin264]::VisibleTitles([uint32]$wp.Id))
        if ($titles.Count -gt 0) { $script:sawUi = $true }
        $state = Read-Text (Join-Path $local 'SmartZip\watch-state.txt')
        return ((Test-Path -LiteralPath (Join-Path $watchDir 'same_1.txt')) -and ($state -match '\tdone\t'))
    } 45
    Start-Sleep -Milliseconds 500
    $records = @(Read-Records (Join-Path $local 'SmartZip\watch-records.txt'))
    $rec = @($records | Where-Object { $_.Name -eq 'conflict.zip' }) | Select-Object -First 1
    $oldKept = (Read-Text (Join-Path $watchDir 'same.txt')).Trim() -eq 'old-content'
    $newOk = (Test-Path -LiteralPath (Join-Path $watchDir 'same_1.txt')) -and ((Read-Text (Join-Path $watchDir 'same_1.txt')).Trim() -eq 'new-content-264')
    $recordOk = $rec -and $rec.Result -eq '已解压' -and $rec.Mode -eq '静默后台' -and $rec.Reason -match '加密压缩包' -and $rec.Output -match 'same_1\.txt'
    $silentNoUi = -not $script:sawUi
    $ok = $done -and $oldKept -and $newOk -and $recordOk -and $silentNoUi
    Report 'watch_silent_encrypted_conflict_rename' $ok ("done=" + $done + " oldKept=" + $oldKept + " newOk=" + $newOk + " recordOk=" + [bool]$recordOk + " silentNoUi=" + $silentNoUi)
} catch { Report 'watch_silent_encrypted_conflict_rename' $false $_.Exception.Message }
finally { Stop-ProcessSafe $wp; $wp = $null }

# ---------- 264-2: folder conflict auto-renames and silent mode pops no UI ----------
try {
    $d = Join-Path $OutDir 'folder-conflict'
    $watchDir = Join-Path $d 'downloads'
    $src = Join-Path $d 'src'
    New-Item -ItemType Directory -Path $watchDir, $src -Force | Out-Null
    New-Item -ItemType Directory -Path (Join-Path $src 'pkg') -Force | Out-Null
    Set-Content -LiteralPath (Join-Path $src 'pkg\a.txt') -Value 'folder-new-264' -Encoding ASCII
    Set-Content -LiteralPath (Join-Path $src 'pkg\b.txt') -Value 'folder-new-b' -Encoding ASCII
    New-Zip (Join-Path $src 'folder.zip') $src @('pkg')
    New-Item -ItemType Directory -Path (Join-Path $watchDir 'pkg') -Force | Out-Null
    Set-Content -LiteralPath (Join-Path $watchDir 'pkg\marker.txt') -Value 'existing' -Encoding ASCII
    Write-WatchIni $watchDir
    $wp = Start-Watcher
    Copy-Item -LiteralPath (Join-Path $src 'folder.zip') (Join-Path $watchDir 'folder.zip') -Force
    $script:sawUi = $false
    $done = Wait-Until {
        $titles = @([SzWin264]::VisibleTitles([uint32]$wp.Id))
        if ($titles.Count -gt 0) { $script:sawUi = $true }
        $state = Read-Text (Join-Path $local 'SmartZip\watch-state.txt')
        return ((Test-Path -LiteralPath (Join-Path $watchDir 'pkg_1\a.txt')) -and ($state -match '\tdone\t'))
    } 45
    Start-Sleep -Milliseconds 500
    $records = @(Read-Records (Join-Path $local 'SmartZip\watch-records.txt'))
    $rec = @($records | Where-Object { $_.Name -eq 'folder.zip' }) | Select-Object -First 1
    $kept = (Test-Path -LiteralPath (Join-Path $watchDir 'pkg\marker.txt')) -and -not (Test-Path -LiteralPath (Join-Path $watchDir 'pkg\a.txt'))
    $renamed = (Test-Path -LiteralPath (Join-Path $watchDir 'pkg_1\a.txt')) -and ((Read-Text (Join-Path $watchDir 'pkg_1\a.txt')).Trim() -eq 'folder-new-264')
    $recordOk = $rec -and $rec.Result -eq '已解压' -and $rec.Mode -eq '静默后台' -and $rec.Output -match 'pkg_1'
    $silentNoUi = -not $script:sawUi
    $ok = $done -and $kept -and $renamed -and $recordOk -and $silentNoUi
    Report 'watch_silent_folder_conflict_rename' $ok ("done=" + $done + " kept=" + $kept + " renamed=" + $renamed + " recordOk=" + [bool]$recordOk + " silentNoUi=" + $silentNoUi)
} catch { Report 'watch_silent_folder_conflict_rename' $false $_.Exception.Message }
finally { Stop-ProcessSafe $wp; $wp = $null }

# ---------- 264-3: nested archives follow full smart-extract settings (nestingMuilt respected) ----------
try {
    $d = Join-Path $OutDir 'nested-flow'
    $watchDir = Join-Path $d 'downloads'
    $src = Join-Path $d 'src'
    New-Item -ItemType Directory -Path $watchDir, (Join-Path $src 'wrap') -Force | Out-Null
    Set-Content -LiteralPath (Join-Path $src 'deep.txt') -Value 'deep-264' -Encoding ASCII
    Set-Content -LiteralPath (Join-Path $src 'extra.txt') -Value 'extra-264' -Encoding ASCII
    New-Zip (Join-Path $src 'inner.zip') $src @('deep.txt')
    Copy-Item -LiteralPath (Join-Path $src 'inner.zip') (Join-Path $src 'wrap\inner.zip') -Force
    Copy-Item -LiteralPath (Join-Path $src 'extra.txt') (Join-Path $src 'wrap\extra.txt') -Force
    New-Zip (Join-Path $src 'outer.zip') $src @('wrap')
    Write-WatchIni $watchDir @"
nesting=1
nestingMuilt=1
"@
    $wp = Start-Watcher
    Copy-Item -LiteralPath (Join-Path $src 'outer.zip') (Join-Path $watchDir 'outer.zip') -Force
    $done = Wait-Until {
        $state = Read-Text (Join-Path $local 'SmartZip\watch-state.txt')
        return ((Test-Path -LiteralPath (Join-Path $watchDir 'wrap\deep.txt')) -and ($state -match '\tdone\t'))
    } 45
    $records = @(Read-Records (Join-Path $local 'SmartZip\watch-records.txt'))
    $rec = @($records | Where-Object { $_.Name -eq 'outer.zip' }) | Select-Object -First 1
    $nestedOk = (Test-Path -LiteralPath (Join-Path $watchDir 'wrap\deep.txt')) -and
        ((Read-Text (Join-Path $watchDir 'wrap\deep.txt')).Trim() -eq 'deep-264')
    $recordOk = $rec -and $rec.Result -eq '已解压' -and $rec.Mode -eq '静默后台'
    $ok = $done -and $nestedOk -and $recordOk
    Report 'watch_nested_full_smart_flow' $ok ("done=" + $done + " nested=" + $nestedOk + " recordOk=" + [bool]$recordOk)
} catch { Report 'watch_nested_full_smart_flow' $false $_.Exception.Message }
finally { Stop-ProcessSafe $wp; $wp = $null }

# ---------- 264-4: split volumes handled by the shared smart-extract pipeline ----------
try {
    $d = Join-Path $OutDir 'split-flow'
    $watchDir = Join-Path $d 'downloads'
    $src = Join-Path $d 'src'
    $stage = Join-Path $d 'stage'
    New-Item -ItemType Directory -Path $watchDir, $src, $stage -Force | Out-Null
    $bytes1 = New-Object byte[] 4096
    for ($i = 0; $i -lt $bytes1.Length; $i++) { $bytes1[$i] = ($i % 251) }
    $bytes2 = New-Object byte[] 4096
    for ($i = 0; $i -lt $bytes2.Length; $i++) { $bytes2[$i] = (($i + 17) % 251) }
    [IO.File]::WriteAllBytes((Join-Path $src 'part1.bin'), $bytes1)
    [IO.File]::WriteAllBytes((Join-Path $src 'part2.bin'), $bytes2)
    Push-Location $src
    try {
        $out = & $sz7 a -t7z -v1k (Join-Path $stage 'split.7z') 'part1.bin' 'part2.bin' 2>&1
        if ($LASTEXITCODE -ne 0) { throw ("7z split failed: " + ($out -join "`n")) }
    } finally { Pop-Location }
    Write-WatchIni $watchDir
    $wp = Start-Watcher
    Get-ChildItem -LiteralPath $stage -Filter 'split.7z.*' -File | ForEach-Object {
        Copy-Item -LiteralPath $_.FullName (Join-Path $watchDir $_.Name) -Force
    }
    $done = Wait-Until {
        $state = Read-Text (Join-Path $local 'SmartZip\watch-state.txt')
        return ((Test-Path -LiteralPath (Join-Path $watchDir 'part1.bin')) -and
            (Test-Path -LiteralPath (Join-Path $watchDir 'part2.bin')) -and ($state -match '\tdone\t'))
    } 45
    $records = @(Read-Records (Join-Path $local 'SmartZip\watch-records.txt'))
    $rec = @($records | Where-Object { $_.Name -eq 'split.7z.001' }) | Select-Object -First 1
    $recordOk = $rec -and $rec.Result -eq '已解压' -and $rec.Mode -eq '静默后台'
    $ok = $done -and $recordOk
    Report 'watch_split_volume_smart_flow' $ok ("done=" + $done + " recordOk=" + [bool]$recordOk)
} catch { Report 'watch_split_volume_smart_flow' $false $_.Exception.Message }
finally { Stop-ProcessSafe $wp; $wp = $null }

# ---------- 264-5: display-flow mode shows right-click UI (pass window + result notification) ----------
try {
    $d = Join-Path $OutDir 'display-flow'
    $watchDir = Join-Path $d 'downloads'
    $src = Join-Path $d 'src'
    New-Item -ItemType Directory -Path $watchDir, $src -Force | Out-Null
    Set-Content -LiteralPath (Join-Path $src 'flow.txt') -Value 'display-flow-264' -Encoding ASCII
    $dict = Join-Path $d 'dict.txt'
    $lines = @()
    1..60 | ForEach-Object { $lines += ('wrong-flow-' + $_) }
    $lines[49] = 'FlowPass264'
    [IO.File]::WriteAllLines($dict, $lines, $enc)
    New-EncryptedZip (Join-Path $src 'display.zip') $src 'FlowPass264' @('flow.txt')
    Write-WatchIni $watchDir @"
watchSilent=0
resultNotify=1
hideRunSize=10
passProbe=0
passDictFile=$dict
[password]
1=WrongVaultFlow
[passwordSort]
1=0
[temp]
lastPass=
"@
    $wp = Start-Watcher
    Copy-Item -LiteralPath (Join-Path $src 'display.zip') (Join-Path $watchDir 'display.zip') -Force
    $sawPassGui = $false
    $sawResult = $false
    $deadline = [DateTime]::UtcNow.AddSeconds(35)
    while ([DateTime]::UtcNow -lt $deadline) {
        $titles = @([SzWin264]::VisibleTitles([uint32]$wp.Id))
        foreach ($t in $titles) {
            if ($t -eq 'SmartZip - 正在试密码') { $sawPassGui = $true }
            if ($t -eq 'SmartZip - 解压结果通知') { $sawResult = $true }
        }
        if ($sawResult) { break }
        Start-Sleep -Milliseconds 40
    }
    $extracted = Test-Path -LiteralPath (Join-Path $watchDir 'flow.txt')
    $dismissed = $false
    $dialog = [SzWin264]::FindVisible([uint32]$wp.Id, 'SmartZip - 解压结果通知')
    if ($dialog -ne [IntPtr]::Zero) {
        [void][SzWin264]::CloseWindow($dialog)
        $dismissed = Wait-Until { [SzWin264]::FindVisible([uint32]$wp.Id, 'SmartZip - 解压结果通知') -eq [IntPtr]::Zero } 8
    }
    $done = Wait-Until {
        $state = Read-Text (Join-Path $local 'SmartZip\watch-state.txt')
        return ($state -match '\tdone\t')
    } 20
    Start-Sleep -Milliseconds 500
    $records = @(Read-Records (Join-Path $local 'SmartZip\watch-records.txt'))
    $rec = @($records | Where-Object { $_.Name -eq 'display.zip' }) | Select-Object -First 1
    $recordOk = $rec -and $rec.Result -eq '已解压' -and $rec.Mode -eq '展示解压流程' -and $rec.Reason -match '加密压缩包'
    $ok = $extracted -and $sawPassGui -and $sawResult -and $dismissed -and $done -and $recordOk
    Report 'watch_display_flow_shows_ui' $ok ("extracted=" + $extracted + " passGui=" + $sawPassGui + " resultNotify=" + $sawResult + " dismissed=" + $dismissed + " done=" + $done + " recordOk=" + [bool]$recordOk)
} catch { Report 'watch_display_flow_shows_ui' $false $_.Exception.Message }
finally { Stop-ProcessSafe $wp; $wp = $null }

# ---------- 264-6: silent mode never pops locked-vault unlock; records truthful reason ----------
try {
    $d = Join-Path $OutDir 'silent-locked-vault'
    $watchDir = Join-Path $d 'downloads'
    $src = Join-Path $d 'src'
    New-Item -ItemType Directory -Path $watchDir, $src -Force | Out-Null
    Set-Content -LiteralPath (Join-Path $src 'vault-silent.txt') -Value 'vault-silent' -Encoding ASCII
    New-EncryptedZip (Join-Path $src 'vault-silent.zip') $src 'Right230' @('vault-silent.txt')
    $vaultBlock = @"
[passwordVault]
version=1
mode=ask
data1=KWg6e5CDFmPXfXEsdr+435lFxmOiPEx6ohSyZi3/IDpFMLvtflZmQihjUz5hj+nuPLf6CAEmX5H3tUnrTrh5yqI728vvpXkPmpSx+Fg8O566vcWOGrfuSpl4seZAN+cb6WN0ve47tV9TyPzcPrk9uY3eHqmLNdtQJUcH+YPA2A==
"@
    Write-WatchIni $watchDir $vaultBlock
    $wp = Start-Watcher
    Copy-Item -LiteralPath (Join-Path $src 'vault-silent.zip') (Join-Path $watchDir 'vault-silent.zip') -Force
    $script:sawUi = $false
    $recorded = Wait-Until {
        $titles = @([SzWin264]::VisibleTitles([uint32]$wp.Id))
        if ($titles.Count -gt 0) { $script:sawUi = $true }
        $log = Read-Text (Join-Path $local 'SmartZip\watch.log')
        $state = Read-Text (Join-Path $local 'SmartZip\watch-state.txt')
        return (($log -match '自动解压失败') -and ($state -match '\tfailed\t'))
    } 45
    Start-Sleep -Milliseconds 500
    $records = @(Read-Records (Join-Path $local 'SmartZip\watch-records.txt'))
    $rec = @($records | Where-Object { $_.Name -eq 'vault-silent.zip' }) | Select-Object -First 1
    $recordOk = $rec -and $rec.Result -eq '失败' -and $rec.Mode -eq '静默后台' -and
        $rec.Reason -match '密码库已锁定' -and $rec.Reason -match '静默后台'
    $notExtracted = -not (Test-Path -LiteralPath (Join-Path $watchDir 'vault-silent.txt'))
    $ok = $recorded -and (-not $script:sawUi) -and $recordOk -and $notExtracted
    Report 'watch_silent_no_vault_popup' $ok ("recorded=" + $recorded + " sawUi=" + $script:sawUi + " recordOk=" + [bool]$recordOk + " notExtracted=" + $notExtracted)
} catch { Report 'watch_silent_no_vault_popup' $false $_.Exception.Message }
finally { Stop-ProcessSafe $wp; $wp = $null }

if ($failed -gt 0) { exit 1 }
