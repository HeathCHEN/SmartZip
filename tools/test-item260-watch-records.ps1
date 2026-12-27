# Targeted headless checks for item 260: structured watch records file.
# Covers writing structured records for real watcher events (extracted / skipped), keeping the
# legacy watch.log, and migrating old text-only watch.log history on watcher startup.
# Uses synthetic archives only.
param(
    [Parameter(Mandatory)][string]$Package,
    [string]$OutDir = ''
)
$ErrorActionPreference = 'Stop'
# 统一隔离 LOCALAPPDATA/TEMP，测试不得写入真实用户预览缓存目录。
. (Join-Path $PSScriptRoot 'isolate-test-env.ps1')
$null = Initialize-TestIsolation -Name 'test-item260-watch-records'
# 测试夹具删除走永久删除，避免污染真实回收站（产品正常运行时无此变量）。
$env:SMARTZIP_TEST_PERMANENT_DELETE = '1'
$packagePath = (Resolve-Path -LiteralPath $Package).Path
if (!$OutDir) { $OutDir = Join-Path ([IO.Path]::GetTempPath()) ('sz-item260-' + [guid]::NewGuid().ToString('N')) }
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
function Write-WatchIni([string]$watchDir, [int]$enabled = 1, [string]$extra = '') {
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
passProbe=1
passProbeThreads=0
watchEnabled=$enabled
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
            $v = $v.Replace('%0A', "`n").Replace('%0D', "`r").Replace('%09', "`t").Replace('%25', '%')
            $decoded += $v
        }
        $records += [pscustomobject]@{
            Time = $decoded[0]; Path = $decoded[1]; Name = $decoded[2]; SourceDir = $decoded[3]
            Result = $decoded[4]; Reason = $decoded[5]; Output = $decoded[6]; Mode = $decoded[7]
        }
    }
    return $records
}

$failed = 0
function Report([string]$name, [bool]$ok, [string]$detail) {
    Write-Output ("CASE|$name|" + $(if ($ok) { 'PASS' } else { 'FAIL' }) + "|$detail")
    if (!$ok) { $script:failed++ }
}

$wp = $null
# ---------- 260-1: watcher append structured records for extracted and skipped encrypted archives ----------
try {
    $d = Join-Path $OutDir 'structured'
    $watchDir = Join-Path $d 'downloads'
    $src = Join-Path $d 'src'
    New-Item -ItemType Directory -Path $watchDir, $src -Force | Out-Null
    Set-Content -LiteralPath (Join-Path $src 'good.txt') -Value 'good-ok' -Encoding ASCII
    Set-Content -LiteralPath (Join-Path $src 'locked.txt') -Value 'locked-ok' -Encoding ASCII
    New-Zip (Join-Path $src 'good.zip') $src @('good.txt')
    Push-Location $src
    try {
        $out = & $sz7 a -tzip '-pNoSuchPass260' (Join-Path $src 'locked.zip') 'locked.txt' 2>&1
        if ($LASTEXITCODE -ne 0) { throw ("7z encrypted create failed: " + ($out -join "`n")) }
    } finally { Pop-Location }
    Remove-Item -LiteralPath (Join-Path $src 'good.txt'), (Join-Path $src 'locked.txt') -Force
    Write-WatchIni $watchDir 1 "`r`n[password]`r`n1=WrongVaultOnly`r`n[passwordSort]`r`n1=0`r`n"
    $wp = Start-Watcher
    Copy-Item -LiteralPath (Join-Path $src 'good.zip'), (Join-Path $src 'locked.zip') $watchDir -Force
    $handled = Wait-Until {
        $state = Read-Text (Join-Path $local 'SmartZip\watch-state.txt')
        return ((Test-Path -LiteralPath (Join-Path $watchDir 'good.txt')) -and ($state -match '\tfailed\t'))
    } 25
    Start-Sleep -Milliseconds 600
    $recordsPath = Join-Path $local 'SmartZip\watch-records.txt'
    $records = @(Read-Records $recordsPath)
    $good = @($records | Where-Object { $_.Name -eq 'good.zip' })
    $locked = @($records | Where-Object { $_.Name -eq 'locked.zip' })
    $rawLog = Read-Text (Join-Path $local 'SmartZip\watch.log')
    $goodOk = $good.Count -ge 1 -and $good[0].Result -eq '已解压' -and $good[0].Path -eq (Join-Path $watchDir 'good.zip') -and
        $good[0].SourceDir -eq $watchDir -and $good[0].Output -eq (Join-Path $watchDir 'good.txt') -and
        $good[0].Time -match '^\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}$' -and $good[0].Mode -eq '静默后台'
    $lockedOk = $locked.Count -ge 1 -and $locked[0].Result -eq '失败' -and
        $locked[0].Reason -match '密码|加密' -and $locked[0].Mode -eq '静默后台' -and $locked[0].SourceDir -eq $watchDir
    $rawOk = $rawLog -match '目录监视已启动' -and $rawLog -match '自动解压完成' -and
        $rawLog -match '自动解压失败' -and $rawLog -notmatch '跳过加密压缩包'
    $ok = $handled -and $goodOk -and $lockedOk -and $rawOk
    Report 'structured_records_written' $ok ("handled=" + $handled + " goodOk=" + $goodOk + " lockedOk=" + $lockedOk + " rawLogOk=" + $rawOk + " records=" + $records.Count)
} catch { Report 'structured_records_written' $false $_.Exception.Message }
finally { Stop-ProcessSafe $wp; $wp = $null }

# ---------- 260-2: legacy watch.log migrates into structured records on watcher startup ----------
try {
    $d = Join-Path $OutDir 'legacy'
    $watchDir = Join-Path $d 'old-downloads'
    New-Item -ItemType Directory -Path $watchDir -Force | Out-Null
    $local2 = Join-Path $d 'localappdata'
    $dataDir = Join-Path $local2 'SmartZip'
    New-Item -ItemType Directory -Path $dataDir -Force | Out-Null
    $legacyLog = @"
[2026-12-18 01:00:00] 目录监视已启动
[2026-12-18 01:00:05] 开始自动解压: $watchDir\a.zip
[2026-12-18 01:00:08] 自动解压完成: $watchDir\a.zip
[2026-12-18 01:01:00] 跳过加密压缩包: $watchDir\b.zip
[2026-12-18 01:02:00] 自动解压失败: $watchDir\c.zip / 磁盘空间不足
[2026-12-18 01:03:00] 无法读取压缩包: $watchDir\d.zip
[2026-12-18 01:04:00] 分卷还没到齐: $watchDir\e.zip
[2026-12-18 01:05:00] 开始自动解压: $watchDir\f.zip
"@ + "`r`n"
    [IO.File]::WriteAllText((Join-Path $dataDir 'watch.log'), $legacyLog, $enc)
    Write-WatchIni $watchDir 0
    $oldLocal = $env:LOCALAPPDATA
    $env:LOCALAPPDATA = $local2; . (Join-Path $PSScriptRoot 'watch-test-session.ps1'); Start-SmartZipWatchTestSession
    try {
        $p = Start-Process -FilePath $exe -ArgumentList '--watch' -WorkingDirectory $ws -PassThru -WindowStyle Hidden
        $null = $p.WaitForExit(12000)
    } finally { $env:LOCALAPPDATA = $oldLocal }
    $recordsPath = Join-Path $dataDir 'watch-records.txt'
    $created = Wait-Until { Test-Path -LiteralPath $recordsPath } 5
    $records = @(Read-Records $recordsPath)
    $byName = @{}
    foreach ($r in $records) { $byName[$r.Name] = $r }
    $ok = $created -and $byName.ContainsKey('a.zip') -and $byName['a.zip'].Result -eq '已解压' -and
        $byName['a.zip'].SourceDir -eq $watchDir -and
        $byName.ContainsKey('b.zip') -and $byName['b.zip'].Result -eq '跳过' -and
        $byName.ContainsKey('c.zip') -and $byName['c.zip'].Result -eq '失败' -and $byName['c.zip'].Reason -eq '磁盘空间不足' -and
        $byName.ContainsKey('d.zip') -and $byName['d.zip'].Result -eq '失败' -and
        $byName.ContainsKey('e.zip') -and $byName['e.zip'].Result -eq '等待' -and
        $byName.ContainsKey('f.zip') -and $byName['f.zip'].Result -eq '处理中' -and
        (Test-Path -LiteralPath (Join-Path $dataDir 'watch.log'))
    Report 'legacy_log_migrates' $ok ("created=" + $created + " count=" + $records.Count)
} catch { Report 'legacy_log_migrates' $false $_.Exception.Message }

if ($failed -gt 0) { exit 1 }
