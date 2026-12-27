# Stage and run the 4.15.51 preview/cache audit harness on the SmartZipTest11 VM.
param(
    [string]$PayloadDir = '',
    [string]$OutDir = 'C:\Users\Administrator\orca\workspaces\SmartZip\cleanup-conservative\evidence\audit-4.15.51\vm-out',
    [int]$TimeoutMin = 25
)
$ErrorActionPreference = 'Stop'
$repo = 'C:\Users\Administrator\orca\workspaces\SmartZip\cleanup-conservative'
$pkg = Join-Path $repo 'Releases\SmartZip_4.15.51'
$harness = $PSScriptRoot
$vmRunner = 'C:\Users\Administrator\orca\workspaces\SmartZip\win11-test-vm\build\vm-win11\scripts\vm-run11.ps1'
if (!$PayloadDir) { $PayloadDir = Join-Path $env:TEMP ('sz-audit-payload-' + [guid]::NewGuid().ToString('N')) }
if (Test-Path -LiteralPath $PayloadDir) { Remove-Item -LiteralPath $PayloadDir -Recurse -Force }
foreach ($d in @('bin', 'scripts', 'modules')) { New-Item -ItemType Directory -Path (Join-Path $PayloadDir $d) -Force | Out-Null }
foreach ($f in @('SmartZip.exe', 'SmartZip.Settings.exe', 'tar.exe', 'ico.ico')) {
    Copy-Item -LiteralPath (Join-Path $pkg $f) (Join-Path $PayloadDir ('bin\' + $f)) -Force
}
Copy-Item -LiteralPath (Join-Path $pkg '7-zip') (Join-Path $PayloadDir 'bin\7-zip') -Recurse -Force
foreach ($f in @('audit-ui.ps1', 'ui-common.ps1')) {
    $txt = [IO.File]::ReadAllText((Join-Path $harness $f), [Text.Encoding]::UTF8)
    [IO.File]::WriteAllText((Join-Path $PayloadDir ('scripts\' + $f)), $txt, (New-Object System.Text.UTF8Encoding($true)))
}
$isoTxt = [IO.File]::ReadAllText((Join-Path $repo 'tools\isolate-test-env.ps1'), [Text.Encoding]::UTF8)
[IO.File]::WriteAllText((Join-Path $PayloadDir 'scripts\isolate-test-env.ps1'), $isoTxt, (New-Object System.Text.UTF8Encoding($true)))
Copy-Item -LiteralPath (Join-Path $repo 'tools\test-result-cache-vault.ahk') (Join-Path $PayloadDir 'scripts\test-result-cache-vault.ahk') -Force
Copy-Item -LiteralPath (Join-Path $repo 'tools\AutoHotkey64.exe') (Join-Path $PayloadDir 'scripts\AutoHotkey64.exe') -Force
Copy-Item -LiteralPath (Join-Path $repo 'PasswordVault.ahk') (Join-Path $PayloadDir 'PasswordVault.ahk') -Force
foreach ($f in @('Util.ahk', 'IniStore.ahk', 'FileIo.ahk', 'PreviewCache.ahk')) {
    Copy-Item -LiteralPath (Join-Path $repo ('modules\' + $f)) (Join-Path $PayloadDir ('modules\' + $f)) -Force
}
$runCmd = @(
    '@echo off',
    'chcp 65001 >nul',
    'set OUT=C:\SmartZipTest\out',
    'if not exist "%OUT%" mkdir "%OUT%"',
    '"C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe" -STA -NoProfile -ExecutionPolicy Bypass -File "C:\SmartZipTest\scripts\audit-ui.ps1" -Package "C:\SmartZipTest\bin" -OutDir "%OUT%" > "%OUT%\console.log" 2>&1',
    'echo %ERRORLEVEL% > "%OUT%\exit.txt"',
    'echo done > "%OUT%\done.txt"'
) -join "`r`n"
[IO.File]::WriteAllText((Join-Path $PayloadDir 'scripts\run.cmd'), $runCmd + "`r`n", (New-Object System.Text.UTF8Encoding($false)))
Write-Host "payload staged: $PayloadDir"
& $vmRunner -VMName SmartZipTest11 -PayloadDir $PayloadDir -RunCmd 'run.cmd' -OutDir $OutDir -TimeoutMin $TimeoutMin
