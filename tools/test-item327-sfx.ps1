# Targeted headless checks for self-extracting archive executables (SFX .exe).
# Covers: detect marks PE + appended 7z archive as isArchive/sfx without treating ordinary
# .exe as archives; t verifies SFX; x extracts SFX directly (no slice copy); watcher extracts
# SFX downloaded into the watched folder while still ignoring ordinary .exe; nested SFX inside
# a zip is extracted and recycled. Synthetic fixtures only; never reads real user files.
param(
    [Parameter(Mandatory)][string]$Package,
    [string]$OutDir = ''
)
$ErrorActionPreference = 'Stop'
# 统一隔离 LOCALAPPDATA/TEMP，测试不得写入真实用户预览缓存目录。
. (Join-Path $PSScriptRoot 'isolate-test-env.ps1')
$null = Initialize-TestIsolation -Name 'test-item327-sfx'
# 测试夹具删除走永久删除，避免污染真实回收站（产品正常运行时无此变量）。
$env:SMARTZIP_TEST_PERMANENT_DELETE = '1'
$packagePath = (Resolve-Path -LiteralPath $Package).Path
if (!$OutDir) { $OutDir = Join-Path ([IO.Path]::GetTempPath()) ('sz-item327-' + [guid]::NewGuid().ToString('N')) }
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

function New-7z([string]$archive, [string]$sourceDir, [string[]]$items) {
    Push-Location $sourceDir
    try {
        $out = & $sz7 a -t7z -mx=1 $archive @items 2>&1
        if ($LASTEXITCODE -ne 0) { throw ("7z failed: " + ($out -join "`n")) }
    } finally { Pop-Location }
}
function New-Zip([string]$archive, [string]$sourceDir, [string[]]$items) {
    Push-Location $sourceDir
    try {
        $out = & $sz7 a -tzip $archive @items 2>&1
        if ($LASTEXITCODE -ne 0) { throw ("7z failed: " + ($out -join "`n")) }
    } finally { Pop-Location }
}
function New-Sfx([string]$sfxPath, [string]$stubPath, [string]$payloadPath) {
    $stub = [IO.File]::ReadAllBytes($stubPath)
    $payload = [IO.File]::ReadAllBytes($payloadPath)
    $all = New-Object byte[] ($stub.Length + $payload.Length)
    [Array]::Copy($stub, 0, $all, 0, $stub.Length)
    [Array]::Copy($payload, 0, $all, $stub.Length, $payload.Length)
    [IO.File]::WriteAllBytes($sfxPath, $all)
    return $stub.Length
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
    if ($text.Length -gt 0 -and $text[0] -eq [char]0xFEFF) { $text = $text.Substring(1) }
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
watchRecursive=1
watchInterval=3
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
    $pidFile = Join-Path $local 'SmartZip\watch.pid'
    if (Test-Path -LiteralPath $pidFile) {
        try {
            $value = [int](([IO.File]::ReadAllText($pidFile)).Trim())
            if ($value -gt 0) { Stop-Process -Id $value -Force -ErrorAction SilentlyContinue }
        } catch { }
    }
}
function Invoke-SmartZip([string[]]$arguments) {
    $psi = New-Object Diagnostics.ProcessStartInfo
    $psi.FileName = $exe
    $psi.WorkingDirectory = $ws
    $psi.UseShellExecute = $false
    $psi.Arguments = (@($arguments | ForEach-Object {
        if ($_ -match '[\s"]') { '"' + ($_ -replace '"', '\"') + '"' } else { $_ }
    }) -join ' ')
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.StandardOutputEncoding = [Text.Encoding]::UTF8
    $psi.StandardErrorEncoding = [Text.Encoding]::UTF8
    $p = [Diagnostics.Process]::Start($psi)
    $out = $p.StandardOutput.ReadToEnd()
    $err = $p.StandardError.ReadToEnd()
    $p.WaitForExit()
    return [pscustomobject]@{ Code = $p.ExitCode; Out = $out; Err = $err }
}

$failed = 0
$wp = $null
function Report([string]$name, [bool]$ok, [string]$detail) {
    Write-Output ("CASE|$name|" + $(if ($ok) { 'PASS' } else { 'FAIL' }) + "|$detail")
    if (!$ok) { $script:failed++ }
}

# 公共 SFX 夹具：包内 7z.sfx 存根 + 7z 归档（PE overlay 起始处即 7z，延伸到文件尾）
$fixtureDir = Join-Path $OutDir 'fixture'
New-Item -ItemType Directory -Path $fixtureDir -Force | Out-Null
Set-Content -LiteralPath (Join-Path $fixtureDir 'sfx-payload.txt') -Value 'sfx-payload-327' -Encoding ASCII
New-7z (Join-Path $fixtureDir 'payload.7z') $fixtureDir @('sfx-payload.txt')
$stub = Join-Path $ws '7-zip\7z.sfx'
if (!(Test-Path -LiteralPath $stub)) { $stub = Join-Path $ws '7-zip\7zCon.sfx' }
if (!(Test-Path -LiteralPath $stub)) { throw 'package has no 7z SFX stub' }
$sfxPath = Join-Path $fixtureDir 'setup.exe'
$overlay = New-Sfx $sfxPath $stub (Join-Path $fixtureDir 'payload.7z')
$plainExe = Join-Path $fixtureDir 'plain.exe'
Copy-Item -LiteralPath (Join-Path $env:WINDIR 'System32\where.exe') $plainExe -Force

# ---------- 327-1: detect recognizes SFX exe and keeps ordinary exe non-archive ----------
try {
    $resFile = Join-Path $OutDir 'detect-sfx.json'
    $r = Invoke-SmartZip @('detect', "--result=$resFile", $sfxPath, $plainExe)
    $det = [IO.File]::ReadAllText($resFile, [Text.Encoding]::UTF8) | ConvertFrom-Json
    $sfx = $det.items[0]; $plain = $det.items[1]
    $ok = $r.Code -eq 0 -and $sfx.isArchive -eq $true -and $sfx.format -eq '7z' -and $sfx.sfx -eq $true -and
        $sfx.sfxStub -match '7-Zip SFX' -and $sfx.extensionMismatch -eq $false -and $sfx.renamed -eq $false -and
        $sfx.embedded.found -eq $true -and $sfx.embedded.offset -eq $overlay -and
        $sfx.embedded.end -eq ((Get-Item -LiteralPath $sfxPath).Length) -and $sfx.reason -match '自解压' -and
        $plain.isArchive -eq $false -and $plain.sfx -eq $false -and $plain.embedded.found -eq $false
    Report 'detect_sfx_exe_and_plain_exe' $ok (
        "code=$($r.Code) sfx=$($sfx.isArchive)/$($sfx.format)/sfx=$($sfx.sfx)/stub=$($sfx.sfxStub)/off=$($sfx.embedded.offset) " +
        "plain=$($plain.isArchive)/$($plain.sfx)/emb=$($plain.embedded.found)")
} catch { Report 'detect_sfx_exe_and_plain_exe' $false $_.Exception.Message }

# ---------- 327-2: t verifies SFX and x extracts SFX directly ----------
try {
    $tRes = Join-Path $OutDir 't-sfx.json'
    $rt = Invoke-SmartZip @('t', '--notify=off', "--result=$tRes", $sfxPath)
    $tj = if (Test-Path -LiteralPath $tRes) { [IO.File]::ReadAllText($tRes, [Text.Encoding]::UTF8) | ConvertFrom-Json } else { $null }
    $tOk = $rt.Code -eq 0 -and $tj -and $tj.tasks[0].checks[0].ok -eq $true
    $xOutDir = Join-Path $OutDir 'x-out'
    New-Item -ItemType Directory -Path $xOutDir -Force | Out-Null
    $xRes = Join-Path $OutDir 'x-sfx.json'
    $rx = Invoke-SmartZip @('x', '--notify=off', '--open-folder=off', '--mojibake=off', "--output=$xOutDir",
        '--layout=direct', "--result=$xRes", $sfxPath)
    $xj = if (Test-Path -LiteralPath $xRes) { [IO.File]::ReadAllText($xRes, [Text.Encoding]::UTF8) | ConvertFrom-Json } else { $null }
    $xOutFile = Join-Path $xOutDir 'sfx-payload.txt'
    $xOk = $rx.Code -eq 0 -and $xj -and $xj.tasks[0].embedded.format -eq '7z' -and
        (Test-Path -LiteralPath $xOutFile) -and ((Read-Text $xOutFile).Trim() -eq 'sfx-payload-327')
    Report 'verify_and_extract_sfx_exe' ($tOk -and $xOk) (
        "t=$($rt.Code)/ok=$($tj.tasks[0].checks[0].ok) x=$($rx.Code)/payload=$(Test-Path -LiteralPath $xOutFile) err=$($rx.Err.Trim())")
} catch { Report 'verify_and_extract_sfx_exe' $false $_.Exception.Message }

# ---------- 327-3: watcher auto-extracts SFX while ignoring ordinary exe ----------
try {
    $d = Join-Path $OutDir 'watch-sfx'
    $watchDir = Join-Path $d 'downloads'
    New-Item -ItemType Directory -Path $watchDir -Force | Out-Null
    Write-WatchIni $watchDir
    $wp = Start-Watcher
    Start-Sleep -Milliseconds 600
    $watchSfx = Join-Path $watchDir 'setup.exe'
    $watchPlain = Join-Path $watchDir 'plain.exe'
    Copy-Item -LiteralPath $sfxPath $watchSfx -Force
    Copy-Item -LiteralPath $plainExe $watchPlain -Force
    $statePath = Join-Path $local 'SmartZip\watch-state.txt'
    $recordsPath = Join-Path $local 'SmartZip\watch-records.txt'
    $outFile = Join-Path $watchDir 'sfx-payload.txt'
    $done = Wait-Until {
        $item = Read-StateItem $statePath $watchSfx
        return ($item -and $item.Status -eq 'done' -and (Test-Path -LiteralPath $outFile))
    } 30
    Start-Sleep -Seconds 5
    $recs = @(Read-Records $recordsPath)
    $sfxRecs = @($recs | Where-Object { $_.Name -eq 'setup.exe' })
    $plainRecs = @($recs | Where-Object { $_.Name -eq 'plain.exe' })
    $plainState = Read-StateItem $statePath $watchPlain
    $log = Read-Text (Join-Path $local 'SmartZip\watch.log')
    $alive = -not $wp.HasExited
    $item = Read-StateItem $statePath $watchSfx
    $payloadOk = (Test-Path -LiteralPath $outFile) -and ((Read-Text $outFile).Trim() -eq 'sfx-payload-327')
    $recordOk = $sfxRecs.Count -ge 1 -and $sfxRecs[-1].Result -eq '已解压' -and
        $sfxRecs[-1].Output -and (Test-Path -LiteralPath $sfxRecs[-1].Output)
    $noResidue = -not (Test-Path -LiteralPath ($watchSfx + '.解压中'))
    $plainIgnored = $plainRecs.Count -eq 0 -and (-not $plainState) -and ($log -notmatch 'plain\.exe')
    $sourceKept = Test-Path -LiteralPath $watchSfx
    Report 'watch_sfx_extracted_plain_exe_ignored' (
        $alive -and $done -and $payloadOk -and $recordOk -and [bool]($item -and $item.Status -eq 'done') -and
        $noResidue -and $plainIgnored -and $sourceKept) (
        "alive=$alive done=$done payload=$payloadOk record=$recordOk state=$([bool]($item -and $item.Status -eq 'done')) " +
        "residue=$noResidue plainRecs=$($plainRecs.Count) plainState=$([bool]$plainState) sourceKept=$sourceKept")
} catch { Report 'watch_sfx_extracted_plain_exe_ignored' $false $_.Exception.Message }
finally { Stop-ProcessSafe $wp; $wp = $null }

# ---------- 327-4: nested SFX inside zip is extracted and intermediate recycled ----------
try {
    $d = Join-Path $OutDir 'nested-sfx'
    $stage = Join-Path $d 'stage'
    New-Item -ItemType Directory -Path $stage -Force | Out-Null
    Set-Content -LiteralPath (Join-Path $stage 'nested.txt') -Value 'nested-sfx-327' -Encoding ASCII
    New-7z (Join-Path $stage 'inner.7z') $stage @('nested.txt')
    $innerExe = Join-Path $stage 'inner.exe'
    $null = New-Sfx $innerExe $stub (Join-Path $stage 'inner.7z')
    New-Zip (Join-Path $stage 'outer.zip') $stage @('inner.exe')
    $runDir = Join-Path $d 'run'
    New-Item -ItemType Directory -Path $runDir -Force | Out-Null
    $outer = Join-Path $runDir 'outer.zip'
    Copy-Item -LiteralPath (Join-Path $stage 'outer.zip') $outer -Force
    $resFile = Join-Path $OutDir 'nested-sfx.json'
    $r = Invoke-SmartZip @('x', '--nested=all', '--notify=off', '--open-folder=off', '--mojibake=off',
        '--output=source', '--layout=direct', "--result=$resFile", $outer)
    $nestedFile = Join-Path $runDir 'nested.txt'
    $innerGone = -not (Test-Path -LiteralPath (Join-Path $runDir 'inner.exe'))
    $ok = $r.Code -eq 0 -and (Test-Path -LiteralPath $nestedFile) -and
        ((Read-Text $nestedFile).Trim() -eq 'nested-sfx-327') -and $innerGone
    Report 'nested_sfx_extracted_and_recycled' $ok (
        "code=$($r.Code) nested=$(Test-Path -LiteralPath $nestedFile) innerGone=$innerGone")
} catch { Report 'nested_sfx_extracted_and_recycled' $false $_.Exception.Message }

# ---------- 327-5: no SmartZip/7z processes left in isolation workspace ----------
try {
    Start-Sleep -Milliseconds 300
    $left = @(Get-Process SmartZip -ErrorAction SilentlyContinue | Where-Object {
        try { $_.Path -and $_.Path.StartsWith($OutDir, [StringComparison]::OrdinalIgnoreCase) } catch { $false }
    })
    Report 'no_processes_left' ($left.Count -eq 0) ("left=$($left.Count)")
} catch { Report 'no_processes_left' $false $_.Exception.Message }

if ($failed -gt 0) { exit 1 }
exit 0
