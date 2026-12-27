# Targeted headless VM checks for item 266: download watcher extraction must continue through
# renamed/embedded archives (e.g. outer.zip -> inner.KQ which is really a ZIP) like right-click
# smart extract, remove intermediate archives, record the final output path, and stop with a
# truthful failure reason when the nesting depth limit is exceeded.
# Uses synthetic archives only; never reads real user vaults or archives.
param(
    [Parameter(Mandatory)][string]$Package,
    [string]$OutDir = ''
)
$ErrorActionPreference = 'Stop'
# 统一隔离 LOCALAPPDATA/TEMP，测试不得写入真实用户预览缓存目录。
. (Join-Path $PSScriptRoot 'isolate-test-env.ps1')
$null = Initialize-TestIsolation -Name 'test-item266-watch-nested'
# 测试夹具删除走永久删除，避免污染真实回收站（产品正常运行时无此变量）。
$env:SMARTZIP_TEST_PERMANENT_DELETE = '1'
$packagePath = (Resolve-Path -LiteralPath $Package).Path
if (!$OutDir) { $OutDir = Join-Path ([IO.Path]::GetTempPath()) ('sz-item266-' + [guid]::NewGuid().ToString('N')) }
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
function Read-StateItem([string]$statePath, [string]$itemPath) {
    $text = Read-Text $statePath
    foreach ($line in ($text -split '\r?\n')) {
        if (!$line) { continue }
        $fields = $line -split "`t"
        if ($fields.Count -lt 6 -or $fields[0] -ne 'item') { continue }
        if ((Decode-Cache $fields[1]) -ieq $itemPath) {
            return [pscustomobject]@{ Status = $fields[3]; Time = $fields[4]; Output = (Decode-Cache $fields[5]) }
        }
    }
    return $null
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
embeddedAuto=1
nesting=1
watchEnabled=1
watchNotifyStartup=0
watchNotifyExtractStart=0
watchNotifyExtractDone=0
watchAuto=1
watchSilent=1
watchRecursive=0
watchInterval=3600
watchStable=3
"@
    $ini += "`r`n" + $extra + "`r`n[watchDirs]`r`n1=$watchDir`r`n"
    [IO.File]::WriteAllText((Join-Path $ws 'SmartZip.ini'), $ini, $enc)
    Remove-Item -LiteralPath (Join-Path $ws 'SmartZip.log') -Force -ErrorAction SilentlyContinue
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
}
function Get-WatchRecord([string]$name) {
    $records = @(Read-Records (Join-Path $local 'SmartZip\watch-records.txt'))
    return @($records | Where-Object { $_.Name -eq $name }) | Select-Object -Last 1
}
function Test-OutputLine([string]$log, [string]$search) {
    foreach ($line in ($log -split '\r?\n')) {
        if ($line.Trim().StartsWith('产物:')) {
            $path = $line.Trim().Substring(3).Trim()
            if ($path.StartsWith($search, [StringComparison]::OrdinalIgnoreCase)) { return $true }
        }
    }
    return $false
}

$failed = 0
function Report([string]$name, [bool]$ok, [string]$detail) {
    Write-Output ("CASE|$name|" + $(if ($ok) { 'PASS' } else { 'FAIL' }) + "|" + $detail)
    if (!$ok) { $script:failed++ }
}

$wp = $null
# ---------- 266-1: outer.zip -> mid.KQ (ZIP) -> inner.KQ (ZIP) -> final.txt ----------
try {
    $d = Join-Path $OutDir 'renamed-chain'
    $watchDir = Join-Path $d 'downloads'
    $src = Join-Path $d 'src'
    $stage = Join-Path $d 'stage'
    New-Item -ItemType Directory -Path $watchDir, $src, $stage -Force | Out-Null
    Set-Content -LiteralPath (Join-Path $stage 'final.txt') -Value 'final-266-chain' -Encoding ASCII
    New-Zip (Join-Path $stage 'inner.zip') $stage @('final.txt')
    Copy-Item -LiteralPath (Join-Path $stage 'inner.zip') (Join-Path $stage 'inner.KQ') -Force
    New-Zip (Join-Path $stage 'mid.zip') $stage @('inner.KQ')
    Copy-Item -LiteralPath (Join-Path $stage 'mid.zip') (Join-Path $stage 'mid.KQ') -Force
    New-Zip (Join-Path $stage 'outer.zip') $stage @('mid.KQ')
    Write-WatchIni $watchDir
    $wp = Start-Watcher
    Copy-Item -LiteralPath (Join-Path $stage 'outer.zip') (Join-Path $watchDir 'outer.zip') -Force
    $done = Wait-Until {
        $item = Read-StateItem (Join-Path $local 'SmartZip\watch-state.txt') (Join-Path $watchDir 'outer.zip')
        return ($item -and $item.Status -eq 'done' -and (Test-Path -LiteralPath (Join-Path $watchDir 'final.txt')))
    } 30
    Start-Sleep -Milliseconds 400
    $rec = Get-WatchRecord 'outer.zip'
    $finalFile = Join-Path $watchDir 'final.txt'
    $finalOk = (Test-Path -LiteralPath $finalFile) -and ((Read-Text $finalFile).Trim() -eq 'final-266-chain')
    $intermediatesGone = -not (Test-Path -LiteralPath (Join-Path $watchDir 'mid.KQ')) -and -not (Test-Path -LiteralPath (Join-Path $watchDir 'inner.KQ'))
    $item = Read-StateItem (Join-Path $local 'SmartZip\watch-state.txt') (Join-Path $watchDir 'outer.zip')
    $recordOk = $rec -and $rec.Result -eq '已解压' -and $rec.Mode -eq '静默后台' -and
        $rec.Output -ieq $finalFile -and (-not ($rec.Output -like '*.KQ'))
    $stateOk = $item -and $item.Status -eq 'done' -and $item.Output -ieq $finalFile
    $log = Read-Text (Join-Path $ws 'SmartZip.log')
    $taskOk = ($log -match '(?m)^\s*结果: 成功') -and (Test-OutputLine $log $finalFile) -and (-not ($log -match '(?m)^\s*产物: .*\.KQ'))
    Report 'watch_nested_renamed_chain' ($done -and $finalOk -and $intermediatesGone -and [bool]$recordOk -and [bool]$stateOk -and $taskOk) (
        "done=" + $done + " final=" + $finalOk + " intermediatesGone=" + $intermediatesGone +
        " recordOk=" + [bool]$recordOk + " recordOut=" + $(if ($rec) { $rec.Output } else { '' }) +
        " stateOk=" + [bool]$stateOk + " taskOk=" + $taskOk)
} catch { Report 'watch_nested_renamed_chain' $false $_.Exception.Message }
finally { Stop-ProcessSafe $wp; $wp = $null }

# ---------- 266-2: folder top-level with renamed ZIP follows nestingMuilt settings ----------
try {
    $d = Join-Path $OutDir 'renamed-folder'
    $watchDir = Join-Path $d 'downloads'
    $src = Join-Path $d 'src'
    $stage = Join-Path $d 'stage'
    New-Item -ItemType Directory -Path $watchDir, "$src\wrap", $stage -Force | Out-Null
    Set-Content -LiteralPath (Join-Path $stage 'a.txt') -Value 'folder-266-a' -Encoding ASCII
    Set-Content -LiteralPath (Join-Path $stage 'b.txt') -Value 'folder-266-b' -Encoding ASCII
    New-Zip (Join-Path $stage 'mid.zip') $stage @('a.txt', 'b.txt')
    Copy-Item -LiteralPath (Join-Path $stage 'mid.zip') (Join-Path $src 'wrap\mid.KQ') -Force
    Set-Content -LiteralPath (Join-Path $src 'wrap\extra.txt') -Value 'extra-266' -Encoding ASCII
    New-Zip (Join-Path $src 'outer.zip') $src @('wrap')
    Write-WatchIni $watchDir "nestingMuilt=1`r`n"
    $wp = Start-Watcher
    Copy-Item -LiteralPath (Join-Path $src 'outer.zip') (Join-Path $watchDir 'outer.zip') -Force
    $done = Wait-Until {
        $item = Read-StateItem (Join-Path $local 'SmartZip\watch-state.txt') (Join-Path $watchDir 'outer.zip')
        return ($item -and $item.Status -eq 'done' -and (Test-Path -LiteralPath (Join-Path $watchDir 'wrap\a.txt')))
    } 30
    Start-Sleep -Milliseconds 400
    $rec = Get-WatchRecord 'outer.zip'
    $aOk = (Test-Path -LiteralPath (Join-Path $watchDir 'wrap\a.txt')) -and ((Read-Text (Join-Path $watchDir 'wrap\a.txt')).Trim() -eq 'folder-266-a')
    $bOk = (Test-Path -LiteralPath (Join-Path $watchDir 'wrap\b.txt')) -and ((Read-Text (Join-Path $watchDir 'wrap\b.txt')).Trim() -eq 'folder-266-b')
    $extraOk = Test-Path -LiteralPath (Join-Path $watchDir 'wrap\extra.txt')
    $midGone = -not (Test-Path -LiteralPath (Join-Path $watchDir 'wrap\mid.KQ'))
    $finalDir = Join-Path $watchDir 'wrap'
    $recordOk = $rec -and $rec.Result -eq '已解压' -and $rec.Mode -eq '静默后台' -and (Test-Path -LiteralPath $rec.Output) -and
        ($rec.Output.TrimEnd('\') -ieq $finalDir.TrimEnd('\')) -and (-not ($rec.Output -like '*.KQ'))
    Report 'watch_nested_renamed_folder' ($done -and $aOk -and $bOk -and $extraOk -and $midGone -and [bool]$recordOk) (
        "done=" + $done + " a=" + $aOk + " b=" + $bOk + " extra=" + $extraOk + " midGone=" + $midGone +
        " recordOk=" + [bool]$recordOk + " recordOut=" + $(if ($rec) { $rec.Output } else { '' }))
} catch { Report 'watch_nested_renamed_folder' $false $_.Exception.Message }
finally { Stop-ProcessSafe $wp; $wp = $null }

# ---------- 266-3: depth limit stops safely and records a truthful reason ----------
try {
    $d = Join-Path $OutDir 'depth-limit'
    $watchDir = Join-Path $d 'downloads'
    $src = Join-Path $d 'src'
    $stage = Join-Path $d 'stage'
    New-Item -ItemType Directory -Path $watchDir, $src, $stage -Force | Out-Null
    Set-Content -LiteralPath (Join-Path $stage 'final.txt') -Value 'too-deep-266' -Encoding ASCII
    New-Zip (Join-Path $stage 'l0.zip') $stage @('final.txt')
    Copy-Item -LiteralPath (Join-Path $stage 'l0.zip') (Join-Path $stage 'l0.KQ') -Force
    for ($i = 1; $i -le 8; $i++) {
        $prev = "l$($i - 1).KQ"
        New-Zip (Join-Path $stage "l$i.zip") $stage @($prev)
        Copy-Item -LiteralPath (Join-Path $stage "l$i.zip") (Join-Path $stage "l$i.KQ") -Force
    }
    New-Zip (Join-Path $stage 'outer.zip') $stage @('l8.KQ')
    Write-WatchIni $watchDir
    $wp = Start-Watcher
    Copy-Item -LiteralPath (Join-Path $stage 'outer.zip') (Join-Path $watchDir 'outer.zip') -Force
    $recorded = Wait-Until {
        $rec = Get-WatchRecord 'outer.zip'
        return ($rec -and $rec.Result -ne '' -and $rec.Result -ne '处理中')
    } 35
    Start-Sleep -Milliseconds 400
    $rec = Get-WatchRecord 'outer.zip'
    $reasonOk = $rec -and $rec.Result -eq '失败' -and $rec.Reason -match '嵌套层数超过上限'
    $notSuccess = $rec -and $rec.Result -ne '已解压' -and $rec.Result -ne '成功'
    $limitArtifactKept = Test-Path -LiteralPath (Join-Path $watchDir 'l0.KQ')
    $deepNotExtracted = -not (Test-Path -LiteralPath (Join-Path $watchDir 'final.txt'))
    Report 'watch_nested_depth_limit_truthful' ($recorded -and [bool]$reasonOk -and $notSuccess -and $limitArtifactKept -and $deepNotExtracted) (
        "recorded=" + $recorded + " result=" + $(if ($rec) { $rec.Result } else { '' }) +
        " reason=" + $(if ($rec) { $rec.Reason } else { '' }) + " limitArtifactKept=" + $limitArtifactKept +
        " deepNotExtracted=" + $deepNotExtracted)
} catch { Report 'watch_nested_depth_limit_truthful' $false $_.Exception.Message }
finally { Stop-ProcessSafe $wp; $wp = $null }

# ---------- 266-4: right-click smart extract (CLI x) shares the same renamed-nested flow ----------
try {
    $d = Join-Path $OutDir 'cli-nested'
    $src = Join-Path $d 'src'
    $stage = Join-Path $d 'stage'
    $out = Join-Path $d 'out'
    New-Item -ItemType Directory -Path $src, $stage, $out -Force | Out-Null
    Set-Content -LiteralPath (Join-Path $stage 'deep.txt') -Value 'cli-266' -Encoding ASCII
    New-Zip (Join-Path $stage 'inner.zip') $stage @('deep.txt')
    Copy-Item -LiteralPath (Join-Path $stage 'inner.zip') (Join-Path $stage 'inner.KQ') -Force
    New-Zip (Join-Path $stage 'outer.zip') $stage @('inner.KQ')
    # Use a plain extraction config (watcher disabled).
    $plainIni = @"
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
logLevel=5
cmdLog=0
embeddedAuto=1
nesting=1
nestingMuilt=0
watchEnabled=0
"@
    [IO.File]::WriteAllText((Join-Path $ws 'SmartZip.ini'), $plainIni, $enc)
    Remove-Item -LiteralPath (Join-Path $ws 'SmartZip.log') -Force -ErrorAction SilentlyContinue
    Copy-Item -LiteralPath (Join-Path $stage 'outer.zip') (Join-Path $out 'outer.zip') -Force
    $p = Start-Process -FilePath $exe -ArgumentList @('x','--notify=off','--open-folder=off',"$out\outer.zip") -WorkingDirectory $out -PassThru
    $exited = $p.WaitForExit(30000)
    if (!$exited) { try { $p.Kill() } catch {} }
    Start-Sleep -Milliseconds 300
    $deepOk = (Test-Path -LiteralPath (Join-Path $out 'deep.txt')) -and ((Read-Text (Join-Path $out 'deep.txt')).Trim() -eq 'cli-266')
    $innerGone = -not (Test-Path -LiteralPath (Join-Path $out 'inner.KQ'))
    $log = Read-Text (Join-Path $ws 'SmartZip.log')
    $taskOk = ($log -match '(?m)^\s*结果: 成功') -and (Test-OutputLine $log (Join-Path $out 'deep.txt')) -and (-not ($log -match '(?m)^\s*产物: .*\.KQ'))
    Report 'cli_nested_renamed_smart_extract' ($exited -and $deepOk -and $innerGone -and $taskOk) (
        "exited=" + $exited + " deep=" + $deepOk + " innerGone=" + $innerGone + " taskOk=" + $taskOk)
} catch { Report 'cli_nested_renamed_smart_extract' $false $_.Exception.Message }

if ($failed -gt 0) { exit 1 }
