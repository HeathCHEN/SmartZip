# Targeted headless checks for item 255: multiple watched folders.
# Covers legacy single watchDir migration, polling two folders independently, duplicate/empty
# entries, overlapping folder dedupe, and waking a sleeping watcher when [watchDirs] changes.
# Synthetic fixtures only; no real user configuration or passwords are read.
param(
    [Parameter(Mandatory)][string]$Package,
    [string]$OutDir = ''
)
$ErrorActionPreference = 'Stop'
# 统一隔离 LOCALAPPDATA/TEMP，测试不得写入真实用户预览缓存目录。
. (Join-Path $PSScriptRoot 'isolate-test-env.ps1')
$null = Initialize-TestIsolation -Name 'test-item255-watch-multi'
# 测试夹具删除走永久删除，避免污染真实回收站（产品正常运行时无此变量）。
$env:SMARTZIP_TEST_PERMANENT_DELETE = '1'
$packagePath = (Resolve-Path -LiteralPath $Package).Path
if (!$OutDir) { $OutDir = Join-Path ([IO.Path]::GetTempPath()) ('sz-item255-' + [guid]::NewGuid().ToString('N')) }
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

function New-Zip([string]$archive, [string]$sourceDir, [string[]]$items) {
    Push-Location $sourceDir
    try {
        $out = & $sz7 a -tzip $archive @items 2>&1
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
function Read-WatchDirs([string]$iniPath) {
    $text = Read-Text $iniPath
    $section = [regex]::Match($text, '(?ms)^\[watchDirs\]\s*\r?\n(.*?)(?=^\[|\z)')
    if (!$section.Success) { return @() }
    $entries = @{}
    foreach ($line in ($section.Groups[1].Value -split '\r?\n')) {
        if ($line -match '^\s*(\d+)\s*=(.*)$') { $entries[[int]$Matches[1]] = $Matches[2].Trim() }
    }
    $result = @()
    foreach ($key in ($entries.Keys | Sort-Object)) {
        if ($entries[$key] -ne '') { $result += $entries[$key] }
    }
    return $result
}
function Read-SetValue([string]$iniPath, [string]$key) {
    $text = Read-Text $iniPath
    $section = [regex]::Match($text, '(?ms)^\[set\]\s*\r?\n(.*?)(?=^\[|\z)')
    if (!$section.Success) { return $null }
    foreach ($line in ($section.Groups[1].Value -split '\r?\n')) {
        if ($line -match ('^\s*' + [regex]::Escape($key) + '\s*=(.*)$')) { return $Matches[1].Trim() }
    }
    return $null
}
function Invoke-Sz([string]$argLine, [int]$timeoutSec = 30) {
    $oldLocal = $env:LOCALAPPDATA
    $env:LOCALAPPDATA = $local
    try {
        $p = Start-Process -FilePath $exe -ArgumentList $argLine -WorkingDirectory $ws -PassThru -WindowStyle Hidden
        $exited = $p.WaitForExit($timeoutSec * 1000)
        if (-not $exited) { try { $p.Kill() } catch {} }
    } finally { $env:LOCALAPPDATA = $oldLocal }
    $code = if ($exited) { $p.ExitCode } else { 'TIMEOUT' }
    return [pscustomobject]@{ Exited = $exited; Code = $code }
}
function Start-Watcher([string]$mutex) {
    $oldLocal = $env:LOCALAPPDATA
    $env:LOCALAPPDATA = $local
    . (Join-Path $PSScriptRoot 'watch-test-session.ps1'); Start-SmartZipWatchTestSession
    try {
        Remove-Item -LiteralPath (Join-Path $local 'SmartZip\watch.pid') -Force -ErrorAction SilentlyContinue
        $p = Start-Process -FilePath $exe -ArgumentList '--watch' -WorkingDirectory $ws -PassThru -WindowStyle Hidden
    } finally {
        $env:LOCALAPPDATA = $oldLocal
    }
    return $p
}
function Wait-File([string]$path, [int]$seconds) {
    $deadline = [DateTime]::UtcNow.AddSeconds($seconds)
    while ([DateTime]::UtcNow -lt $deadline) {
        if (Test-Path -LiteralPath $path) { return $true }
        Start-Sleep -Milliseconds 200
    }
    return $false
}
function Wait-Pid([string]$pidPath, [int]$seconds) {
    $deadline = [DateTime]::UtcNow.AddSeconds($seconds)
    while ([DateTime]::UtcNow -lt $deadline) {
        if (Test-Path -LiteralPath $pidPath) {
            try {
                $text = (Read-Text $pidPath).Trim()
                if ($text) { return [int]$text }
            } catch { }
        }
        Start-Sleep -Milliseconds 100
    }
    return 0
}
function Stop-ProcessSafe($proc) {
    if ($proc -and -not $proc.HasExited) { try { $proc.Kill(); $proc.WaitForExit(3000) | Out-Null } catch {} }
}

$failed = 0
function Report([string]$name, [bool]$ok, [string]$detail) {
    Write-Output ("CASE|$name|" + $(if ($ok) { 'PASS' } else { 'FAIL' }) + "|$detail")
    if (!$ok) { $script:failed++ }
}

# ---------- 255-1: old single watchDir migrates to [watchDirs] and keeps watching ----------
$wp = $null
try {
    $d = Join-Path $OutDir 'legacy'
    $dirA = Join-Path $d 'legacy-downloads'
    $src = Join-Path $d 'src'
    New-Item -ItemType Directory -Path $dirA, $src -Force | Out-Null
    $iniPath = Join-Path $ws 'SmartZip.ini'
    [IO.File]::WriteAllText($iniPath, @"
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
watchNotifyStartup=0
watchNotifyExtractStart=0
watchNotifyExtractDone=0
watchDir=$dirA
watchAuto=1
watchRecursive=0
watchInterval=3
watchStable=3
"@ + "`r`n", $enc)
    $r = Invoke-Sz 'x __nonexistent__' 30
    $watchDirs = @(Read-WatchDirs $iniPath)
    $legacyAfter = Read-SetValue $iniPath 'watchDir'
    $versionText = Read-Text $iniPath
    $versionOk = [bool]($versionText -match '(?m)^version=(\d+)\s*$' -and [int]$Matches[1] -ge 89)
    Set-Content -LiteralPath (Join-Path $src 'legacy.txt') -Value 'legacy-ok' -Encoding ASCII
    New-Zip (Join-Path $dirA 'legacy.zip') $src @('legacy.txt')
    $wp = Start-Watcher ('Local\SmartZip.Watch.Item255.Legacy.' + [guid]::NewGuid().ToString('N'))
    $extracted = Wait-File (Join-Path $dirA 'legacy.txt') 40
    $ok = $r.Exited -and ($watchDirs.Count -eq 1) -and ($watchDirs[0] -eq $dirA) -and
        ($legacyAfter -eq '') -and $versionOk -and $extracted
    Report 'legacy_watchDir_migrates_to_watchDirs' $ok ("exit=" + $r.Code + " dirs=" + ($watchDirs -join ';') + " legacy=" + $legacyAfter + " versionOk=" + $versionOk + " extracted=" + $extracted)
} catch { Report 'legacy_watchDir_migrates_to_watchDirs' $false $_.Exception.Message }
finally { Stop-ProcessSafe $wp; $wp = $null }

# ---------- 255-2: two folders watched together; missing/duplicate/empty entries ignored; no duplicate trigger ----------
try {
    $d = Join-Path $OutDir 'multi'
    $dirA = Join-Path $d 'dirA'
    $dirB = Join-Path $d 'dirB'
    $missing = Join-Path $d 'missing-dir'
    $src = Join-Path $d 'src'
    New-Item -ItemType Directory -Path $dirA, $dirB, $src -Force | Out-Null
    Set-Content -LiteralPath (Join-Path $src 'a.txt') -Value 'a-ok' -Encoding ASCII
    Set-Content -LiteralPath (Join-Path $src 'b.txt') -Value 'b-ok' -Encoding ASCII
    New-Zip (Join-Path $dirA 'a.zip') $src @('a.txt')
    New-Zip (Join-Path $dirB 'b.zip') $src @('b.txt')
    $iniPath = Join-Path $ws 'SmartZip.ini'
    [IO.File]::WriteAllText($iniPath, @"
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
watchNotifyStartup=0
watchNotifyExtractStart=0
watchNotifyExtractDone=0
watchAuto=1
watchRecursive=0
watchInterval=3
watchStable=3
[watchDirs]
1=$dirA
2=$dirB
3=$missing
4=$dirA
5=
"@ + "`r`n", $enc)
    $wp = Start-Watcher ('Local\SmartZip.Watch.Item255.Multi.' + [guid]::NewGuid().ToString('N'))
    $okA = Wait-File (Join-Path $dirA 'a.txt') 40
    $okB = Wait-File (Join-Path $dirB 'b.txt') 40
    Start-Sleep -Seconds 4
    $log = Read-Text (Join-Path $local 'SmartZip\watch.log')
    $countA = ([regex]::Matches($log, [regex]::Escape('开始自动解压: ' + (Join-Path $dirA 'a.zip')))).Count
    $countB = ([regex]::Matches($log, [regex]::Escape('开始自动解压: ' + (Join-Path $dirB 'b.zip')))).Count
    $ok = $okA -and $okB -and ($countA -eq 1) -and ($countB -eq 1) -and
        (Test-Path -LiteralPath (Join-Path $dirA 'a.zip')) -and (Test-Path -LiteralPath (Join-Path $dirB 'b.zip'))
    Report 'multi_watch_dirs_watch_both' $ok ("a=" + $okA + " b=" + $okB + " logA=" + $countA + " logB=" + $countB)
} catch { Report 'multi_watch_dirs_watch_both' $false $_.Exception.Message }
finally { Stop-ProcessSafe $wp; $wp = $null }

# ---------- 255-3: overlapping parent/child folders trigger the same file only once ----------
try {
    $d = Join-Path $OutDir 'overlap'
    $parent = Join-Path $d 'parent'
    $child = Join-Path $parent 'child'
    $src = Join-Path $d 'src'
    New-Item -ItemType Directory -Path $child, $src -Force | Out-Null
    Set-Content -LiteralPath (Join-Path $src 'only.txt') -Value 'once-ok' -Encoding ASCII
    New-Zip (Join-Path $child 'only.zip') $src @('only.txt')
    $iniPath = Join-Path $ws 'SmartZip.ini'
    [IO.File]::WriteAllText($iniPath, @"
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
watchNotifyStartup=0
watchNotifyExtractStart=0
watchNotifyExtractDone=0
watchAuto=1
watchRecursive=1
watchInterval=3
watchStable=3
[watchDirs]
1=$parent
2=$child
"@ + "`r`n", $enc)
    $wp = Start-Watcher ('Local\SmartZip.Watch.Item255.Overlap.' + [guid]::NewGuid().ToString('N'))
    $extracted = Wait-File (Join-Path $child 'only.txt') 40
    Start-Sleep -Seconds 4
    $log = Read-Text (Join-Path $local 'SmartZip\watch.log')
    $count = ([regex]::Matches($log, [regex]::Escape('开始自动解压: ' + (Join-Path $child 'only.zip')))).Count
    $ok = $extracted -and ($count -eq 1)
    Report 'overlapping_dirs_single_trigger' $ok ("extracted=" + $extracted + " starts=" + $count)
} catch { Report 'overlapping_dirs_single_trigger' $false $_.Exception.Message }
finally { Stop-ProcessSafe $wp; $wp = $null }

# ---------- 255-4: changing [watchDirs] wakes a watcher sleeping on a long interval ----------
try {
    $d = Join-Path $OutDir 'wake'
    $dirA = Join-Path $d 'dirA'
    $dirB = Join-Path $d 'dirB'
    $src = Join-Path $d 'src'
    New-Item -ItemType Directory -Path $dirA, $dirB, $src -Force | Out-Null
    Set-Content -LiteralPath (Join-Path $src 'wake.txt') -Value 'wake-ok' -Encoding ASCII
    $iniPath = Join-Path $ws 'SmartZip.ini'
    $iniBase = @"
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
watchNotifyStartup=0
watchNotifyExtractStart=0
watchNotifyExtractDone=0
watchAuto=1
watchRecursive=0
watchInterval=3600
watchStable=1
[watchDirs]
1=$dirA
"@ + "`r`n"
    [IO.File]::WriteAllText($iniPath, $iniBase, $enc)
    $wp = Start-Watcher ('Local\SmartZip.Watch.Item255.Wake.' + [guid]::NewGuid().ToString('N'))
    $pidPath = Join-Path $local 'SmartZip\watch.pid'
    $startedPid = Wait-Pid $pidPath 10
    Start-Sleep -Milliseconds 600
    New-Zip (Join-Path $dirB 'wake.zip') $src @('wake.txt')
    $changed = $iniBase.Replace("1=$dirA", "1=$dirB").Replace('watchInterval=3600', 'watchInterval=3')
    [IO.File]::WriteAllText($iniPath, $changed, $enc)
    $extracted = Wait-File (Join-Path $dirB 'wake.txt') 14
    $ok = ($startedPid -ne 0) -and $extracted
    Report 'watchDirs_change_wakes_sleeper' $ok ("pid=" + $startedPid + " extracted=" + $extracted)
} catch { Report 'watchDirs_change_wakes_sleeper' $false $_.Exception.Message }
finally { Stop-ProcessSafe $wp; $wp = $null }

if ($failed -gt 0) { exit 1 }
