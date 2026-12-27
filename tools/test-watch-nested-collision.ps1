# 下载监视嵌套解压回归：子压缩包不能被当成新的下载任务，也不能残留造成重复解压循环。
# 1) 兄弟同名冲突：外层 a.zip → b.zip → b.mp4（改后缀为 zip）→ 文件夹 b，验证 b_1.zip
#    等嵌套中间层不会残留成新的监视任务/记录；
# 2) 嵌套加密失败：a2.zip 内的 b2.zip 应作为本次失败任务的产物保留，但不能再被监视器
#    当成新的下载单独开任务/记录。
# 仅使用隔离工作区与合成夹具，不读取真实用户目录、压缩包或密码库。
param(
    [Parameter(Mandatory)][string]$Package,
    [string]$OutDir = ''
)

$ErrorActionPreference = 'Stop'
# 统一隔离 LOCALAPPDATA/TEMP，测试不得写入真实用户预览缓存目录。
. (Join-Path $PSScriptRoot 'isolate-test-env.ps1')
$null = Initialize-TestIsolation -Name 'test-watch-nested-collision'
# 测试夹具删除走永久删除，避免污染真实回收站（产品正常运行时无此变量）。
$env:SMARTZIP_TEST_PERMANENT_DELETE = '1'
. (Join-Path $PSScriptRoot 'watch-test-session.ps1')
Start-SmartZipWatchTestSession

$packagePath = (Resolve-Path -LiteralPath $Package).Path
if (!$OutDir) { $OutDir = Join-Path ([IO.Path]::GetTempPath()) ('sz-watch-nested-collision-' + [guid]::NewGuid().ToString('N')) }
$OutDir = [IO.Path]::GetFullPath($OutDir)
if (Test-Path -LiteralPath $OutDir) { Remove-Item -LiteralPath $OutDir -Recurse -Force }
New-Item -ItemType Directory -Path $OutDir -Force | Out-Null
$enc = New-Object System.Text.UTF8Encoding($false)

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
        } catch [IO.IOException] { Start-Sleep -Milliseconds 30 }
    }
    return ''
}

function Wait-Until([scriptblock]$probe, [int]$seconds) {
    $deadline = [DateTime]::UtcNow.AddSeconds($seconds)
    while ([DateTime]::UtcNow -lt $deadline) {
        try { if (& $probe) { return $true } } catch { }
        Start-Sleep -Milliseconds 150
    }
    try { return [bool](& $probe) } catch { return $false }
}

function New-Zip([string]$archive, [string]$sourceDir, [string[]]$items) {
    Push-Location $sourceDir
    try {
        $out = & $sz7 a -tzip -mx=1 $archive @items 2>&1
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

function Read-Records([string]$path) {
    $rows = @()
    $text = Read-Text $path
    foreach ($line in ($text -split '\r?\n')) {
        if (!$line.StartsWith('record' + [char]9)) { continue }
        $f = $line -split "`t"
        if ($f.Length -lt 8) { continue }
        $rows += [pscustomobject]@{
            Time = $f[1]; Path = $f[2]; Name = $f[3]; Dir = $f[4]
            Result = $f[5]; Reason = $f[6]; Output = $f[7]
        }
    }
    return $rows
}

$failed = 0
function Report([string]$name, [bool]$ok, [string]$detail) {
    Write-Output ("CASE|$name|" + $(if ($ok) { 'PASS' } else { 'FAIL' }) + "|$detail")
    if (!$ok) { $script:failed++ }
}

function New-Workspace([string]$name, [int]$delSource, [bool]$renameMp4) {
    $root = Join-Path $OutDir $name
    $ws = Join-Path $root 'workspace'
    $watchDir = Join-Path $root 'downloads'
    $local = Join-Path $root 'localappdata'
    New-Item -ItemType Directory -Path $ws, $watchDir, (Join-Path $local 'SmartZip') -Force | Out-Null
    Copy-Item -LiteralPath (Join-Path $packagePath 'SmartZip.exe') (Join-Path $ws 'SmartZip.exe') -Force
    Copy-Item -LiteralPath (Join-Path $packagePath '7-zip') (Join-Path $ws '7-zip') -Recurse -Force
    $rename = if ($renameMp4) { "`r`n[renameExt]`r`n1=mp4<--->zip`r`n" } else { '' }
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
nesting=1
nestingMuilt=1
watchEnabled=1
watchAuto=1
watchSilent=1
watchRecursive=1
watchInterval=3
watchStable=3
watchNotifyStartup=0
watchNotifyExtractStart=0
watchNotifyExtractDone=0
[watchDirs]
1=$watchDir
"@
    [IO.File]::WriteAllText((Join-Path $ws 'SmartZip.ini'), $ini + $rename, $enc)
    return [pscustomobject]@{
        Root = $root; Workspace = $ws; WatchDir = $watchDir; Local = $local
        Exe = Join-Path $ws 'SmartZip.exe'; Records = Join-Path $local 'SmartZip\watch-records.txt'
        Log = Join-Path $local 'SmartZip\watch.log'
    }
}

function Start-WatcherAt($w) {
    $oldLocal = $env:LOCALAPPDATA
    $env:LOCALAPPDATA = $w.Local
    try {
        return Start-Process -FilePath $w.Exe -ArgumentList '--watch' -WorkingDirectory $w.Workspace -PassThru -WindowStyle Hidden
    } finally {
        $env:LOCALAPPDATA = $oldLocal
    }
}

function Get-WatchProcesses {
    return @(Get-SmartZipWatchProcesses | Where-Object { $_.Name -eq 'SmartZip.exe' })
}

$wp1 = $null; $wp2 = $null
try {
    $sz7 = Join-Path $packagePath '7-zip\7z.exe'

    # ---------- 1: 嵌套改后缀同名冲突不应残留 b_1.zip 或单独任务 ----------
    $w1 = New-Workspace 'collision' 1 $true
    $stage = Join-Path $w1.Root 'stage'
    New-Item -ItemType Directory -Path (Join-Path $stage 'leaf\b'), (Join-Path $stage 'mid'), (Join-Path $stage 'outer') -Force | Out-Null
    Set-Content -LiteralPath (Join-Path $stage 'leaf\b\leaf.txt') -Value 'nested-collision' -Encoding ASCII
    Set-Content -LiteralPath (Join-Path $stage 'leaf\b\leaf2.txt') -Value 'nested-collision-2' -Encoding ASCII
    New-Zip (Join-Path $stage 'leaf.zip') (Join-Path $stage 'leaf') @('b')
    Copy-Item -LiteralPath (Join-Path $stage 'leaf.zip') (Join-Path $stage 'mid\b.mp4') -Force
    New-Zip (Join-Path $stage 'mid.zip') (Join-Path $stage 'mid') @('b.mp4')
    Copy-Item -LiteralPath (Join-Path $stage 'mid.zip') (Join-Path $stage 'outer\b.zip') -Force
    New-Zip (Join-Path $stage 'a.zip') (Join-Path $stage 'outer') @('b.zip')
    Copy-Item -LiteralPath (Join-Path $stage 'a.zip') (Join-Path $w1.WatchDir 'a.zip') -Force
    $wp1 = Start-WatcherAt $w1
    $done1 = Wait-Until {
        $recs = @(Read-Records $w1.Records | Where-Object { $_.Name -eq 'a.zip' })
        return ($recs.Count -ge 1) -and ($recs[0].Result -eq '已解压') -and (Test-Path -LiteralPath (Join-Path $w1.WatchDir 'b\leaf.txt'))
    } 60
    # 额外等待多个扫描周期：若清理失败，残留的 b.zip / b_1.zip 会被当成新下载再开任务。
    Start-Sleep -Seconds 9
    $recs1 = @(Read-Records $w1.Records)
    $aRecs1 = @($recs1 | Where-Object { $_.Name -eq 'a.zip' })
    $childRecs1 = @($recs1 | Where-Object { $_.Name -like 'b*.zip' })
    $leftovers1 = @(Get-ChildItem -LiteralPath $w1.WatchDir -Force -ErrorAction SilentlyContinue | Where-Object { $_.Name -match '^(b(_\d+)?\.zip|.*\.解压中)$' } | ForEach-Object { $_.Name })
    $procs1 = @(Get-WatchProcesses)
    $ok1 = $done1 -and ($aRecs1.Count -eq 1) -and ($childRecs1.Count -eq 0) -and ($leftovers1.Count -eq 0) -and (-not $wp1.HasExited) -and ($procs1.Count -eq 1) -and (Test-Path -LiteralPath (Join-Path $w1.WatchDir 'b\leaf.txt'))
    Report 'nested_collision_no_leftover_or_child_task' $ok1 ("done=$done1 aRecords=$($aRecs1.Count) childRecords=$($childRecs1.Count) leftovers=$($leftovers1 -join ',') watcherAlive=$(-not $wp1.HasExited) procs=$($procs1.Count) output=$([bool](Test-Path -LiteralPath (Join-Path $w1.WatchDir 'b\leaf.txt')))")
    Stop-SmartZipWatchProcesses
    Start-Sleep -Milliseconds 300

    # ---------- 2: 嵌套加密失败保留内层产物但不单独开任务 ----------
    $w2 = New-Workspace 'nested-fail' 0 $false
    $stage2 = Join-Path $w2.Root 'stage'
    New-Item -ItemType Directory -Path (Join-Path $stage2 'secret'), (Join-Path $stage2 'outer') -Force | Out-Null
    Set-Content -LiteralPath (Join-Path $stage2 'secret\secret.txt') -Value 'nested-fail' -Encoding ASCII
    New-EncryptedZip (Join-Path $stage2 'secret\b2.zip') (Join-Path $stage2 'secret') 'NoSuchPass328!' @('secret.txt')
    Copy-Item -LiteralPath (Join-Path $stage2 'secret\b2.zip') (Join-Path $stage2 'outer\b2.zip') -Force
    New-Zip (Join-Path $stage2 'a2.zip') (Join-Path $stage2 'outer') @('b2.zip')
    Copy-Item -LiteralPath (Join-Path $stage2 'a2.zip') (Join-Path $w2.WatchDir 'a2.zip') -Force
    $wp2 = Start-WatcherAt $w2
    $failed2 = Wait-Until {
        $recs = @(Read-Records $w2.Records | Where-Object { $_.Name -eq 'a2.zip' })
        return ($recs.Count -ge 1) -and ($recs[0].Result -eq '失败') -and (Test-Path -LiteralPath (Join-Path $w2.WatchDir 'b2.zip'))
    } 60
    Start-Sleep -Seconds 9
    $recs2 = @(Read-Records $w2.Records)
    $aRecs2 = @($recs2 | Where-Object { $_.Name -eq 'a2.zip' })
    $childRecs2 = @($recs2 | Where-Object { $_.Name -eq 'b2.zip' })
    $b2Exists = (Test-Path -LiteralPath (Join-Path $w2.WatchDir 'b2.zip')) -and -not (Test-Path -LiteralPath (Join-Path $w2.WatchDir 'b2.zip.解压中'))
    $procs2 = @(Get-WatchProcesses)
    $ok2 = $failed2 -and $b2Exists -and ($aRecs2.Count -eq 1) -and ($childRecs2.Count -eq 0) -and (-not $wp2.HasExited) -and ($procs2.Count -eq 1)
    Report 'nested_failure_output_not_retriggered' $ok2 ("failed=$failed2 b2Kept=$b2Exists aRecords=$($aRecs2.Count) childRecords=$($childRecs2.Count) watcherAlive=$(-not $wp2.HasExited) procs=$($procs2.Count)")
} finally {
    foreach ($w in @($wp1, $wp2)) {
        if ($w -and -not $w.HasExited) { try { $w.Kill() } catch {} }
    }
    Stop-SmartZipWatchProcesses
}

if ($failed -gt 0) { exit 1 }
