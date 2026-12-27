# Targeted headless check: a pre-existing ini watchDir with trailing full-width whitespace
# (U+3000) must still be trimmed before the watcher checks/extracts the folder.
param(
    [Parameter(Mandatory)][string]$Package,
    [string]$OutDir = ''
)

$ErrorActionPreference = 'Stop'
# 统一隔离 LOCALAPPDATA/TEMP，测试不得写入真实用户预览缓存目录。
. (Join-Path $PSScriptRoot 'isolate-test-env.ps1')
$null = Initialize-TestIsolation -Name 'test-watch-path-trim'
# 测试夹具删除走永久删除，避免污染真实回收站（产品正常运行时无此变量）。
$env:SMARTZIP_TEST_PERMANENT_DELETE = '1'
$packagePath = (Resolve-Path -LiteralPath $Package).Path
if (!$OutDir) { $OutDir = Join-Path ([IO.Path]::GetTempPath()) ('sz-watch-trim-' + [guid]::NewGuid().ToString('N')) }
$OutDir = [IO.Path]::GetFullPath($OutDir)
$ws = Join-Path $OutDir 'workspace'
if (Test-Path -LiteralPath $ws) { Remove-Item -LiteralPath $ws -Recurse -Force }
New-Item -ItemType Directory -Path $ws -Force | Out-Null
Copy-Item -LiteralPath (Join-Path $packagePath 'SmartZip.exe') (Join-Path $ws 'SmartZip.exe') -Force
Copy-Item -LiteralPath (Join-Path $packagePath '7-zip') (Join-Path $ws '7-zip') -Recurse -Force

$dl = Join-Path $ws 'downloads\zip'
New-Item -ItemType Directory -Path $dl -Force | Out-Null
$src = Join-Path $ws 'payload.txt'
Set-Content -LiteralPath $src -Value 'trim-test' -Encoding ASCII
$zip = Join-Path $dl 'trim.zip'
& (Join-Path $ws '7-zip\7z.exe') a -tzip $zip $src | Out-Null
if ($LASTEXITCODE -ne 0) { throw 'failed to create fixture zip' }

$oldLocal = $env:LOCALAPPDATA
$local = Join-Path $ws 'localappdata'
New-Item -ItemType Directory -Path $local -Force | Out-Null
$fullWidthSpace = [string][char]0x3000
$ini = @"
[set]
zipDir=$ws\7-zip
icon=
autoUpdate=0
watchEnabled=1
watchNotifyStartup=0
watchNotifyExtractStart=0
watchNotifyExtractDone=0
watchDir=$dl$fullWidthSpace
watchAuto=1
watchRecursive=0
watchInterval=3
watchStable=3
mojibakeFix=0
winrarFallback=0
resultNotify=0
openFolderAfter=0
"@
[IO.File]::WriteAllText((Join-Path $ws 'SmartZip.ini'), $ini + "`r`n", (New-Object System.Text.UTF8Encoding($false)))
$env:LOCALAPPDATA = $local
. (Join-Path $PSScriptRoot 'watch-test-session.ps1'); Start-SmartZipWatchTestSession
$p = $null
$ok = $false
try {
    $p = Start-Process -FilePath (Join-Path $ws 'SmartZip.exe') -ArgumentList '--watch' -WorkingDirectory $ws -PassThru -WindowStyle Hidden
    $deadline = (Get-Date).AddSeconds(35)
    while ((Get-Date) -lt $deadline) {
        if (Test-Path -LiteralPath (Join-Path $dl 'payload.txt')) { $ok = $true; break }
        if ($p.HasExited) { break }
        Start-Sleep -Milliseconds 500
    }
} finally {
    if ($p -and -not $p.HasExited) { try { $p.Kill() } catch {} }
    $env:LOCALAPPDATA = $oldLocal
}
$status = if ($ok) { 'PASS' } else { 'FAIL' }
Write-Output "CASE|AHK_old_ini_watchDir_fullwidth_space|$status|extracted=$ok"
if (!$ok) { exit 1 }
