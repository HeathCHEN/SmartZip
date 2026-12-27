# Targeted interactive VM check for item 256 protected vault flow in the download watcher:
# a synthetic protected vault (synthetic unlock password only) should show the existing unlock
# prompt; after unlocking, the watcher extracts the encrypted archive automatically.
# Uses only synthetic fixture vault/passwords; never reads real user vaults or archives.
param(
    [Parameter(Mandatory)][string]$Package,
    [string]$OutDir = ''
)
$ErrorActionPreference = 'Stop'
# 统一隔离 LOCALAPPDATA/TEMP，测试不得写入真实用户预览缓存目录。
. (Join-Path $PSScriptRoot 'isolate-test-env.ps1')
$null = Initialize-TestIsolation -Name 'test-item256-watch-vault-ui'
# 测试夹具删除走永久删除，避免污染真实回收站（产品正常运行时无此变量）。
$env:SMARTZIP_TEST_PERMANENT_DELETE = '1'
$packagePath = (Resolve-Path -LiteralPath $Package).Path
if (!$OutDir) { $OutDir = Join-Path ([IO.Path]::GetTempPath()) ('sz-item256-ui-' + [guid]::NewGuid().ToString('N')) }
$OutDir = [IO.Path]::GetFullPath($OutDir)
if (Test-Path -LiteralPath $OutDir) { Remove-Item -LiteralPath $OutDir -Recurse -Force }
New-Item -ItemType Directory -Path $OutDir -Force | Out-Null

$ws = Join-Path $OutDir 'workspace'
New-Item -ItemType Directory -Path $ws -Force | Out-Null
Copy-Item -LiteralPath (Join-Path $packagePath 'SmartZip.exe') (Join-Path $ws 'SmartZip.exe') -Force
Copy-Item -LiteralPath (Join-Path $packagePath 'SmartZip.Settings.exe') (Join-Path $ws 'SmartZip.Settings.exe') -Force
Copy-Item -LiteralPath (Join-Path $packagePath '7-zip') (Join-Path $ws '7-zip') -Recurse -Force
$exe = Join-Path $ws 'SmartZip.exe'
$settingsExe = Join-Path $ws 'SmartZip.Settings.exe'
$sz7 = Join-Path $ws '7-zip\7z.exe'
$local = Join-Path $ws 'localappdata'
New-Item -ItemType Directory -Path $local -Force | Out-Null
$enc = New-Object System.Text.UTF8Encoding($false)
$unlockPassword = 'UnlockPass256'
$vaultBlock = @"
[passwordVault]
version=1
mode=ask
data1=KWg6e5CDFmPXfXEsdr+435lFxmOiPEx6ohSyZi3/IDpFMLvtflZmQihjUz5hj+nuPLf6CAEmX5H3tUnrTrh5yqI728vvpXkPmpSx+Fg8O566vcWOGrfuSpl4seZAN+cb6WN0ve47tV9TyPzcPrk9uY3eHqmLNdtQJUcH+YPA2A==
"@
# Synthetic vault sealed with UnlockPass256; it contains WrongPass1 / Right230 only.

Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes, WindowsBase, System.Windows.Forms
Add-Type @'
using System;
using System.Runtime.InteropServices;
public static class SzVaultUiTest {
    [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr window);
    [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
}
'@
$types = [Windows.Automation.TreeScope]
$uia = [Windows.Automation.AutomationElement]
$invoke = [Windows.Automation.InvokePattern]::Pattern
$valuePattern = [Windows.Automation.ValuePattern]::Pattern

function Find-Element($parent, [string]$name, [string]$class = '') {
    if (!$parent) { return }
    $match = [Windows.Automation.PropertyCondition]::new($uia::NameProperty, $name)
    if ($class) {
        $type = [Windows.Automation.PropertyCondition]::new($uia::ClassNameProperty, $class)
        $match = [Windows.Automation.AndCondition]::new($match, $type)
    }
    try { $parent.FindFirst($types::Descendants, $match) } catch [Windows.Automation.ElementNotAvailableException] { }
}
function Wait-Ui([scriptblock]$probe, [string]$message, [int]$seconds = 12) {
    $until = (Get-Date).AddSeconds($seconds)
    do {
        try {
            $result = & $probe
            if ($result) { return $result }
        } catch [Windows.Automation.ElementNotAvailableException] { }
        Start-Sleep -Milliseconds 100
    } while ((Get-Date) -lt $until)
    throw $message
}
function Read-Window([string]$name) {
    foreach ($process in @(Get-Process SmartZip.Settings -ErrorAction SilentlyContinue | Where-Object { $_.Path -eq $settingsExe })) {
        $nameMatch = [Windows.Automation.PropertyCondition]::new($uia::NameProperty, $name)
        $processMatch = [Windows.Automation.PropertyCondition]::new($uia::ProcessIdProperty, $process.Id)
        $windowMatch = [Windows.Automation.PropertyCondition]::new($uia::ControlTypeProperty, [Windows.Automation.ControlType]::Window)
        $match = [Windows.Automation.AndCondition]::new($nameMatch, $processMatch, $windowMatch)
        $window = $uia::RootElement.FindFirst($types::Descendants, $match)
        if ($window) { return $window }
    }
}
function Wait-Window([string]$name, [int]$seconds = 12) {
    Wait-Ui { Read-Window $name } "找不到窗口 $name" $seconds
}
function Use-Button($parent, [string]$name) {
    $button = Wait-Ui { $element = Find-Element $parent $name 'Button'; if ($element -and $element.Current.IsEnabled) { $element } } "按钮不可用 $name"
    $button.GetCurrentPattern($invoke).Invoke()
}
function Enter-Password($window, [string]$label, [string]$text) {
    $field = Wait-Ui { Find-Element $window $label 'PasswordBox' } "找不到密码框 $label"
    if (!$field.Current.IsPassword) { throw '密码框没有遮盖内容' }
    $handle = [IntPtr]$window.Current.NativeWindowHandle
    [void][SzVaultUiTest]::SetForegroundWindow($handle)
    Start-Sleep -Milliseconds 300
    $field.SetFocus()
    Start-Sleep -Milliseconds 200
    if ([SzVaultUiTest]::GetForegroundWindow() -ne $handle) { throw '无法将焦点设到测试解锁窗口' }
    [Windows.Forms.SendKeys]::SendWait($text)
    Start-Sleep -Milliseconds 500
}

$failed = 0
function Report([string]$name, [bool]$ok, [string]$detail) {
    Write-Output ("CASE|$name|" + $(if ($ok) { 'PASS' } else { 'FAIL' }) + "|" + $detail)
    if (!$ok) { $script:failed++ }
}

$wp = $null
try {
    $d = Join-Path $OutDir 'vault'
    $watchDir = Join-Path $d 'downloads'
    $src = Join-Path $d 'src'
    New-Item -ItemType Directory -Path $watchDir, $src -Force | Out-Null
    Set-Content -LiteralPath (Join-Path $src 'vault-watch.txt') -Value 'vault-watch-ok' -Encoding ASCII
    Push-Location $src
    try {
        $out = & $sz7 a -tzip '-pRight230' (Join-Path $src 'vault-watch.zip') 'vault-watch.txt' 2>&1
        if ($LASTEXITCODE -ne 0) { throw ("7z failed: " + ($out -join "`n")) }
    } finally { Pop-Location }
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
watchEnabled=1
watchNotifyStartup=0
watchNotifyExtractStart=0
watchNotifyExtractDone=0
watchAuto=1
watchSilent=0
watchRecursive=0
watchInterval=3600
watchStable=3
[watchDirs]
1=$watchDir
$vaultBlock
"@
    [IO.File]::WriteAllText((Join-Path $ws 'SmartZip.ini'), $ini + "`r`n", $enc)
    $oldLocal = $env:LOCALAPPDATA
    $env:LOCALAPPDATA = $local
    . (Join-Path $PSScriptRoot 'watch-test-session.ps1'); Start-SmartZipWatchTestSession
    try {
        $wp = Start-Process -FilePath $exe -ArgumentList '--watch' -WorkingDirectory $ws -PassThru -WindowStyle Hidden
    } finally {
        $env:LOCALAPPDATA = $oldLocal
    }
    Start-Sleep -Milliseconds 1200
    Copy-Item -LiteralPath (Join-Path $src 'vault-watch.zip') (Join-Path $watchDir 'vault-watch.zip') -Force
    $dialog = Wait-Window 'SmartZip - 解锁密码库' 20
    Start-Sleep -Milliseconds 500
    Enter-Password $dialog '密码' $unlockPassword
    Use-Button $dialog '确定'
    $closed = Wait-Ui { -not (Read-Window 'SmartZip - 解锁密码库') } '解锁窗口点击确定后没有关闭' 8
    $logPath = Join-Path $local 'SmartZip\watch.log'
    $done = Wait-Ui {
        $log = ''
        if (Test-Path -LiteralPath $logPath) { $log = [IO.File]::ReadAllText($logPath, [Text.Encoding]::UTF8) }
        (Test-Path -LiteralPath (Join-Path $watchDir 'vault-watch.txt')) -and ($log -match '自动解压完成')
    } '解锁后没有自动解压加密包' 25
    Report 'watch_encrypted_protected_vault_prompt' ([bool]$done) ("extracted=" + (Test-Path -LiteralPath (Join-Path $watchDir 'vault-watch.txt')) + " completedLog=True")
} catch { Report 'watch_encrypted_protected_vault_prompt' $false $_.Exception.Message }
finally {
    if ($wp -and -not $wp.HasExited) { try { $wp.Kill(); $wp.WaitForExit(3000) | Out-Null } catch {} }
    $left = @(Get-Process SmartZip.Settings -ErrorAction SilentlyContinue | Where-Object { try { $_.Path -eq $settingsExe } catch { $false } })
    foreach ($p in $left) { try { $p.Kill() } catch {} }
}

if ($failed -gt 0) { exit 1 }
