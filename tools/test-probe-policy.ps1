# 无头单测：预览内藏候选策略/状态文案/解出失败分类/预览缓存清理。
# 只使用隔离 LOCALAPPDATA/TEMP 与合成缓存文件，不读取真实用户数据。
param(
    [string]$Package = '',
    [string]$OutDir = '',
    [string]$AutoHotkey = (Join-Path $PSScriptRoot 'AutoHotkey64.exe')
)
$ErrorActionPreference = 'Stop'
# 统一隔离 LOCALAPPDATA/TEMP，测试不得写入真实用户预览缓存目录。
. (Join-Path $PSScriptRoot 'isolate-test-env.ps1')
$null = Initialize-TestIsolation -Name 'test-probe-policy'
$env:SMARTZIP_TEST_PERMANENT_DELETE = '1'
if (!$OutDir) { $OutDir = Join-Path ([IO.Path]::GetTempPath()) ('sz-probe-policy-' + [guid]::NewGuid().ToString('N')) }
$OutDir = [IO.Path]::GetFullPath($OutDir)
if (Test-Path -LiteralPath $OutDir) { Remove-Item -LiteralPath $OutDir -Recurse -Force }
New-Item -ItemType Directory -Path $OutDir -Force | Out-Null
$local = Join-Path $OutDir 'localappdata'
$temp = Join-Path $OutDir 'temp'
$work = Join-Path $OutDir 'work'
New-Item -ItemType Directory -Path $local, $temp, $work -Force | Out-Null
if (!(Test-Path -LiteralPath $AutoHotkey)) { throw "找不到 AutoHotkey: $AutoHotkey" }
$oldLocal = $env:LOCALAPPDATA
$oldTemp = $env:TEMP
$oldTmp = $env:TMP
$failed = 0
try {
    $env:LOCALAPPDATA = $local
    $env:TEMP = $temp
    $env:TMP = $temp
    $script = Join-Path $PSScriptRoot 'test-probe-policy.ahk'
    $quote = { param($v) if ($v -match '[\s"]') { '"' + ($v -replace '"', '\"') + '"' } else { $v } }
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $AutoHotkey
    $psi.Arguments = (@('/ErrorStdOut', $script, $work) | ForEach-Object { & $quote $_ }) -join ' '
    $psi.WorkingDirectory = $PSScriptRoot
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.StandardOutputEncoding = [Text.Encoding]::UTF8
    $psi.StandardErrorEncoding = [Text.Encoding]::UTF8
    $proc = [Diagnostics.Process]::Start($psi)
    $outTask = $proc.StandardOutput.ReadToEndAsync()
    $errTask = $proc.StandardError.ReadToEndAsync()
    if (!$proc.WaitForExit(60000)) {
        try { $proc.Kill() } catch { }
        $failed++
    } elseif ($proc.ExitCode -ne 0) {
        $failed++
    }
    $lines = @()
    foreach ($task in @($outTask, $errTask)) {
        $text = ''
        try { $text = $task.GetAwaiter().GetResult() } catch { }
        if ($text) { $lines += @($text -split "`r?`n" | Where-Object { $_ -ne '' }) }
    }
    foreach ($line in $lines) {
        if ($line -match '^CASE\|[^|]+\|FAIL\|') { $failed++ }
        Write-Output $line
    }
    # 确认没有写到真实 LOCALAPPDATA：本次只在隔离目录产生缓存文件。
    if (!(Test-Path -LiteralPath (Join-Path $local 'SmartZip\PreviewCache'))) {
        Write-Output 'CASE|isolated_localappdata_used|FAIL|隔离目录未产生缓存文件'
        $failed++
    }
} finally {
    $env:LOCALAPPDATA = $oldLocal
    $env:TEMP = $oldTemp
    $env:TMP = $oldTmp
}
if ($failed -ne 0) { exit 1 }
exit 0
