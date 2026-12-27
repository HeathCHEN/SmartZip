param(
    [string]$Package = '',
    [string]$OutDir = '',
    [string]$ModulePath = ''
)
$ErrorActionPreference = 'Stop'
# 统一隔离 LOCALAPPDATA/TEMP，测试不得写入真实用户预览缓存目录。
. (Join-Path $PSScriptRoot 'isolate-test-env.ps1')
$null = Initialize-TestIsolation -Name 'test-pipeline-unit'
# 测试夹具删除走永久删除，避免污染真实回收站（产品正常运行时无此变量）。
$env:SMARTZIP_TEST_PERMANENT_DELETE = '1'
if (!$OutDir) { $OutDir = Join-Path ([IO.Path]::GetTempPath()) ('sz-pipe-unit-' + [guid]::NewGuid().ToString('N')) }
$OutDir = [IO.Path]::GetFullPath($OutDir)
New-Item -ItemType Directory -Path $OutDir -Force | Out-Null
if (!$ModulePath) {
    $candidates = @(
        (Join-Path $PSScriptRoot '..\modules\Pipeline.ahk'),
        (Join-Path $PSScriptRoot 'modules\Pipeline.ahk')
    )
    foreach ($c in $candidates) {
        if (Test-Path -LiteralPath $c) { $ModulePath = (Resolve-Path -LiteralPath $c).Path; break }
    }
}
$resultFile = Join-Path $OutDir 'pipeline-unit.txt'
if (!$ModulePath -or !(Test-Path -LiteralPath $ModulePath)) {
    "CASE|pipeline_unit_module_available|FAIL|missing modules/Pipeline.ahk" | Set-Content -LiteralPath $resultFile -Encoding UTF8
    "CASE|pipeline_unit_module_available|FAIL|missing modules/Pipeline.ahk"
    exit 1
}
$ahk = Join-Path $PSScriptRoot 'AutoHotkey64.exe'
if (!(Test-Path -LiteralPath $ahk)) {
    "CASE|pipeline_unit_autohotkey|FAIL|missing tools/AutoHotkey64.exe" | Set-Content -LiteralPath $resultFile -Encoding UTF8
    "CASE|pipeline_unit_autohotkey|FAIL|missing tools/AutoHotkey64.exe"
    exit 1
}
$testScript = Join-Path $PSScriptRoot 'pipeline-unit.ahk'
if (!(Test-Path -LiteralPath $testScript)) {
    "CASE|pipeline_unit_script|FAIL|missing tools/pipeline-unit.ahk" | Set-Content -LiteralPath $resultFile -Encoding UTF8
    "CASE|pipeline_unit_script|FAIL|missing tools/pipeline-unit.ahk"
    exit 1
}
# pipeline-unit.ahk uses #Include ..\modules\Pipeline.ahk; run from a temp layout so -ModulePath works everywhere.
$runRoot = Join-Path $OutDir 'run'
if (Test-Path -LiteralPath $runRoot) { Remove-Item -LiteralPath $runRoot -Recurse -Force }
$runScripts = Join-Path $runRoot 'scripts'
$runModules = Join-Path $runRoot 'modules'
New-Item -ItemType Directory -Path $runScripts, $runModules -Force | Out-Null
Copy-Item -LiteralPath $testScript -Destination (Join-Path $runScripts 'pipeline-unit.ahk')
Copy-Item -LiteralPath $ModulePath -Destination (Join-Path $runModules 'Pipeline.ahk')
$argLine = '/ErrorStdOut "' + (Join-Path $runScripts 'pipeline-unit.ahk') + '" "' + $resultFile + '"'
$proc = Start-Process -FilePath $ahk -ArgumentList $argLine -Wait -PassThru -NoNewWindow `
    -RedirectStandardOutput (Join-Path $OutDir 'stdout.txt') -RedirectStandardError (Join-Path $OutDir 'stderr.txt')
$lines = @()
if (Test-Path -LiteralPath $resultFile) {
    $lines = @(Get-Content -LiteralPath $resultFile -Encoding UTF8 | Where-Object { $_ -notmatch '^TOTAL=' })
    $summary = @(Get-Content -LiteralPath $resultFile -Encoding UTF8 | Where-Object { $_ -match '^TOTAL=' } | Select-Object -Last 1)
    foreach ($l in $lines) { Write-Output $l }
    foreach ($s in $summary) { Write-Output $s }
} else {
    Write-Output 'CASE|pipeline_unit_result_file|FAIL|result file missing'
    if (Test-Path (Join-Path $OutDir 'stderr.txt')) { Get-Content (Join-Path $OutDir 'stderr.txt') -Encoding UTF8 | Write-Output }
    exit 1
}
if ($proc.ExitCode -ne 0) { exit $proc.ExitCode }
exit 0
