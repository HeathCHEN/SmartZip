# 4.15.54 预览密码分支与关闭回收 UI 回归（VM SmartZipTest11 交互桌面，仅合成夹具；隔离 LOCALAPPDATA/TEMP）。
# 覆盖：
#   P4 英文界面加密包密码库无可用密码提示与独立密码弹窗均为英文（CJK=0，无中英混用）；
#   P5 加密包预览关闭主窗口时（独立密码弹窗仍开着）宿主与设置进程及时退出、不残留；
#      普通未加密包预览关闭后进程同样及时退出。
param(
    [Parameter(Mandatory)][string]$Package,
    [string]$OutDir = ''
)
$ErrorActionPreference = 'Stop'
$script:realLocal = [Environment]::GetFolderPath('LocalApplicationData')
$script:realCacheDir = Join-Path $script:realLocal 'SmartZip\PreviewCache'
$script:realCacheBefore = if (Test-Path -LiteralPath $script:realCacheDir) { @(Get-ChildItem -LiteralPath $script:realCacheDir -File -ErrorAction SilentlyContinue).Count } else { 0 }
. (Join-Path $PSScriptRoot 'isolate-test-env.ps1')
$null = Initialize-TestIsolation -Name 'test-preview-password-ui'
$env:SMARTZIP_TEST_PERMANENT_DELETE = '1'
$packagePath = (Resolve-Path -LiteralPath $Package).Path
if (!$OutDir) { $OutDir = Join-Path ([IO.Path]::GetTempPath()) ('sz-preview-password-ui-' + [guid]::NewGuid().ToString('N')) }
$OutDir = [IO.Path]::GetFullPath($OutDir)
New-Item -ItemType Directory -Path $OutDir -Force | Out-Null
$logPath = Join-Path $OutDir 'harness.log'
$script:failed = 0
$script:workRoot = Join-Path $OutDir 'work'
if (Test-Path -LiteralPath $script:workRoot) { Remove-Item -LiteralPath $script:workRoot -Recurse -Force -ErrorAction SilentlyContinue }
New-Item -ItemType Directory -Path $script:workRoot -Force | Out-Null
$archivePassword = 'AuditPass54!'

function Log([string]$m) {
    $line = '[{0}] {1}' -f (Get-Date -Format 'HH:mm:ss.fff'), $m
    Write-Host $line
    Add-Content -LiteralPath $logPath -Value $line -Encoding UTF8
}
function Report([string]$name, [bool]$ok, [string]$detail = '') {
    $tag = if ($ok) { 'PASS' } else { 'FAIL' }
    if (!$ok) { $script:failed++ }
    Log ("CASE|$name|$tag|$detail")
}
function Write-Utf8([string]$path, [string]$text) {
    [IO.File]::WriteAllText($path, $text, (New-Object System.Text.UTF8Encoding($false)))
}
function Quote-Arg([string]$v) {
    if ($v -match '[\s"]' -or $v -eq '') { return '"' + ($v -replace '"', '\"') + '"' }
    return $v
}

Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes, WindowsBase, System.Windows.Forms
Add-Type -TypeDefinition @'
using System;
using System.Text;
using System.Runtime.InteropServices;
public static class Em54 {
    [DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
}
'@
[void][Em54]::SetProcessDPIAware()
$types = [Windows.Automation.TreeScope]
$uia = [Windows.Automation.AutomationElement]

function Get-WorkspaceProcesses([string]$ws) {
    $list = @()
    foreach ($name in @('SmartZip', 'SmartZip.Settings')) {
        foreach ($p in @(Get-Process $name -ErrorAction SilentlyContinue)) {
            try { if ($p.Path -and $p.Path.StartsWith($ws, [StringComparison]::OrdinalIgnoreCase)) { $list += $p } } catch { }
        }
    }
    return $list
}
function Stop-Workspace([string]$ws) {
    foreach ($p in Get-WorkspaceProcesses $ws) { try { $p.Kill(); $p.WaitForExit(3000) | Out-Null } catch { } }
    Start-Sleep -Milliseconds 300
}
function Get-WindowOfElement($element) {
    if (!$element) { return $null }
    try {
        $walker = [Windows.Automation.TreeWalker]::ControlViewWalker
        $cur = $element
        for ($k = 0; $k -lt 16 -and $cur; $k++) {
            if ($cur.Current.ControlType -eq [Windows.Automation.ControlType]::Window) { return $cur }
            $cur = $walker.GetParent($cur)
        }
    } catch { }
    return $null
}
function Get-WorkspaceWindows([string]$ws) {
    $pids = @(Get-WorkspaceProcesses $ws | ForEach-Object { $_.Id })
    if ($pids.Count -eq 0) { return @() }
    $result = @()
    try {
        $all = $uia::RootElement.FindAll($types::Children, [Windows.Automation.PropertyCondition]::new($uia::ControlTypeProperty, [Windows.Automation.ControlType]::Window))
        foreach ($w in $all) {
            try {
                if ($pids -contains $w.Current.ProcessId) { $result += $w }
            } catch { }
        }
    } catch { }
    return $result
}
function Get-PreviewWindowElement([string]$ws) {
    # 只在本测试工作区自己的窗口里找预览窗，避免顺序执行时命中其它套件残留窗口。
    foreach ($w in @(Get-WorkspaceWindows $ws)) {
        try {
            $label = $w.FindFirst($types::Descendants, [Windows.Automation.PropertyCondition]::new($uia::AutomationIdProperty, 'PreviewViewLabel'))
            if ($label) { return $w }
        } catch { }
    }
    return $null
}
function Get-WorkspaceAllNames([string]$ws) {
    $texts = @()
    foreach ($w in @(Get-WorkspaceWindows $ws)) { $texts += @(Get-WindowAllNames $w) }
    return @($texts)
}
function Clear-Clipboard {
    # 产品会把剪贴板中的“上次密码”当作候选；清空剪贴板，避免前序套件残留导致密码库分支变化。
    try { [System.Windows.Forms.Clipboard]::Clear() } catch { }
    try { if ([System.Windows.Forms.Clipboard]::ContainsText()) { [System.Windows.Forms.Clipboard]::SetText('') } } catch { }
}
function Get-WindowAllNames($window) {
    if (!$window) { return @() }
    $names = New-Object System.Collections.Generic.List[string]
    try { if ($window.Current.Name) { $names.Add([string]$window.Current.Name) } } catch { }
    try {
        $all = $window.FindAll($types::Descendants, [Windows.Automation.Condition]::TrueCondition)
        foreach ($el in $all) {
            try {
                $n = [string]$el.Current.Name
                if ($n) { $names.Add($n) }
            } catch { }
        }
    } catch { }
    return @($names)
}
function Wait-Until([scriptblock]$probe, [int]$seconds = 30) {
    $until = (Get-Date).AddSeconds($seconds)
    while ((Get-Date) -lt $until) {
        try { if (& $probe) { return $true } } catch { }
        Start-Sleep -Milliseconds 150
    }
    try { return [bool](& $probe) } catch { return $false }
}
function Write-WorkspaceIni([string]$ws, [hashtable]$extra = @{}) {
    $settings = [ordered]@{
        zipDir = (Join-Path $ws '7-zip'); nesting = '0'; nestingMuilt = '0'; partSkip = '1'; autoUpdate = '0'; resultNotify = '0'
        openFolderAfter = '0'; cmdLog = '0'; logLevel = '0'; appearance = 'light'; embeddedAuto = '1'
        previewCache = '1'; previewCacheMaxFiles = '200'; previewCacheMaxMB = '200'; previewCacheMaxDays = '30'
        previewAutoProbe = '0'; previewMaxNested = '30'; previewMaxProbeCandidates = '60'; previewMaxEmbeddedProbes = '12'
        previewMaxProbeMB = '10240'; previewPageSize = '250'; previewMaxTreeCacheNodes = '4000'
        winrarFallback = '0'; bsdtarFallback = '0'; icon = (Join-Path $ws 'ico.ico')
        extractToSameNameFolder = '0'; language = 'en'; delSource = '0'; delWhenHasPass = '0'; autoAddPass = '0'
        passDictFile = ''; vaultPath = ''; mojibakeFix = '0'
    }
    foreach ($k in $extra.Keys) { $settings[$k] = [string]$extra[$k] }
    $lines = @('[set]')
    foreach ($k in $settings.Keys) { $lines += ($k + '=' + $settings[$k]) }
    $lines += @('[password]', '[temp]', 'lastPass=', '[menu]', 'unZipName=智能解压', '[renameExt]', '[ext]', '1=zip', '2=rar', '3=7z', '4=001', '5=cab', '6=bz2', '7=gz', '8=gzip', '9=tar',
        '[extExp]', '1=^\d+$', '2=zi', '3=7', '4=z', '[unZipCheckError]', '1=Wrong password<--->1', '[unZipCheckSuccess]', '1=Everything is Ok<--->1')
    Write-Utf8 (Join-Path $ws 'SmartZip.ini') (($lines -join "`r`n") + "`r`n")
}
function New-Workspace([string]$name, [hashtable]$extra = @{}) {
    Clear-Clipboard
    $ws = Join-Path $script:workRoot ('ws-' + $name)
    if (Test-Path -LiteralPath $ws) { Remove-Item -LiteralPath $ws -Recurse -Force }
    foreach ($d in @($ws, (Join-Path $ws 'AppData'), (Join-Path $ws 'Temp'))) { New-Item -ItemType Directory -Path $d -Force | Out-Null }
    foreach ($f in @('SmartZip.exe', 'SmartZip.Settings.exe', 'tar.exe', 'ico.ico')) {
        $s = Join-Path $packagePath $f
        if (Test-Path -LiteralPath $s) { Copy-Item -LiteralPath $s (Join-Path $ws $f) -Force }
    }
    $s7 = Join-Path $packagePath '7-zip'
    if (Test-Path -LiteralPath $s7) { Copy-Item -LiteralPath $s7 (Join-Path $ws '7-zip') -Recurse -Force }
    Write-WorkspaceIni $ws $extra
    $env:LOCALAPPDATA = Join-Path $ws 'AppData'
    $env:TEMP = Join-Path $ws 'Temp'; $env:TMP = $env:TEMP
    return $ws
}
function Start-PreviewProcess([string]$ws, [string]$archive) {
    $exe = Join-Path $ws 'SmartZip.exe'
    $args = @('preview', ('"' + $archive + '"'))
    Start-Process -FilePath $exe -WorkingDirectory $ws -ArgumentList $args | Out-Null
}
function Close-WindowElement($window) {
    if (!$window) { return }
    try { $window.GetCurrentPattern([Windows.Automation.WindowPattern]::Pattern).Close() } catch { }
}
function Measure-ProcessExit([string]$ws, [int]$timeoutMs = 8000) {
    $sw = [Diagnostics.Stopwatch]::StartNew()
    while ($sw.ElapsedMilliseconds -lt $timeoutMs) {
        $alive = @(Get-WorkspaceProcesses $ws)
        if ($alive.Count -eq 0) { return $sw.ElapsedMilliseconds }
        Start-Sleep -Milliseconds 100
    }
    return -1
}

$workspaces = New-Object System.Collections.Generic.List[string]
try {
    $fx = Join-Path $script:workRoot 'fixtures'
    $src = Join-Path $fx 'src'; New-Item -ItemType Directory -Path $src -Force | Out-Null
    Write-Utf8 (Join-Path $src 'a.txt') "alpha-54`n"
    Write-Utf8 (Join-Path $src 'b.txt') "beta-54`n"
    $seven = Join-Path $packagePath '7-zip\7z.exe'
    $plainZip = Join-Path $fx 'plain.zip'
    Push-Location $src
    try {
        & $seven a -tzip $plainZip 'a.txt' 'b.txt' | Out-Null
        if ($LASTEXITCODE -ne 0) { throw 'plain zip failed' }
        & $seven a -tzip ('-p' + $archivePassword) -mem=ZipCrypto (Join-Path $fx 'enc.zip') 'a.txt' 'b.txt' | Out-Null
        if ($LASTEXITCODE -ne 0) { throw 'encrypted zip failed' }
    } finally { Pop-Location }

    # ---------- P4：英文加密预览密码库无可用密码提示 + 独立密码弹窗全部英文 ----------
    try {
        Clear-Clipboard
        $wsEnc = New-Workspace 'enc-en' @{ language = 'en'; previewAutoProbe = '0' }
        $workspaces.Add($wsEnc)
        $zipEnc = Join-Path $wsEnc 'enc.zip'; Copy-Item -LiteralPath (Join-Path $fx 'enc.zip') -Destination $zipEnc -Force
        Start-PreviewProcess $wsEnc $zipEnc
        $windowReady = Wait-Until { [bool](Get-PreviewWindowElement $wsEnc) } 30
        if (!$windowReady) { throw 'preview window did not appear' }
        $allTexts = ''
        $sawLibraryEmpty = $false
        $sawDialogMiss = $false
        $bothBranches = Wait-Until {
            $texts = @(Get-WorkspaceAllNames $wsEnc)
            $script:allTexts = ($texts -join "`n")
            if ($script:allTexts -match 'No password available in the library') { $script:sawLibraryEmpty = $true }
            if ($script:allTexts -match 'No match in the password library') { $script:sawDialogMiss = $true }
            return $script:sawLibraryEmpty -and $script:sawDialogMiss
        } 30
        if (!$bothBranches) { Start-Sleep -Milliseconds 800 }
        $texts = @(Get-WorkspaceAllNames $wsEnc)
        $allTexts = ($texts -join "`n")
        $finalHasLibraryEmpty = $allTexts -match 'No password available in the library'
        $finalHasDialogMiss = $allTexts -match 'No match in the password library'
        $bothBranches = $finalHasLibraryEmpty -and $finalHasDialogMiss
        $hasMixedToken = $allTexts -match '请手动输入' -or $allTexts -match '请在' -or $allTexts -match '密码库'
        $hasCjk = [regex]::IsMatch($allTexts, '[\u4e00-\u9fff]')
        $hasPromptSuffix = $allTexts -match 'enter it manually or cancel' -or $allTexts -match 'Enter it manually or cancel'
        $p4Ok = $bothBranches -and (-not $hasCjk) -and (-not $hasMixedToken) -and $hasPromptSuffix
        Report 'p4_english_encrypted_preview_and_password_dialog_no_cjk' ([bool]$p4Ok) (
            "windowReady=$windowReady bothBranches=$bothBranches cjk=$hasCjk suffix=$hasPromptSuffix windows=$(@(Get-WorkspaceWindows $wsEnc).Count) hasLibraryEmpty=$finalHasLibraryEmpty hasDialogMiss=$finalHasDialogMiss sawBoth=$($sawLibraryEmpty -and $sawDialogMiss) sample=" + (($allTexts -replace "`r?`n", ' | ').Substring(0, [Math]::Min(300, $allTexts.Length))))

        # ---------- P5：加密预览（独立密码弹窗仍开着）关闭主窗口后宿主与设置进程及时退出 ----------
        $previewWindow = Get-PreviewWindowElement $wsEnc
        $beforeProcs = @(Get-WorkspaceProcesses $wsEnc)
        Close-WindowElement $previewWindow
        $ms = Measure-ProcessExit $wsEnc 8000
        Start-Sleep -Milliseconds 800
        $left = @(Get-WorkspaceProcesses $wsEnc)
        $p5EncOk = $ms -ge 0 -and $left.Count -eq 0
        Report 'p5_close_encrypted_preview_reclaims_host_and_password_dialog' ([bool]$p5EncOk) (
            "before=" + (($beforeProcs | ForEach-Object { "$($_.ProcessName):$($_.Id)" }) -join ',') + " exitMs=$ms leftover=$($left.Count)")
        if ($left.Count -gt 0) { Stop-Workspace $wsEnc }
    } catch {
        try { Stop-Workspace (Join-Path $script:workRoot 'ws-enc-en') } catch { }
        Report 'p4_p5_encrypted_preview_error' $false ($_.Exception.Message + ' @' + $_.InvocationInfo.ScriptLineNumber)
    }

    # ---------- P5 对照：普通未加密预览关闭后进程及时退出 ----------
    try {
        $wsPlain = New-Workspace 'plain-zh' @{ language = 'zh-CN'; previewAutoProbe = '0' }
        $workspaces.Add($wsPlain)
        $zipPlain = Join-Path $wsPlain 'plain.zip'; Copy-Item -LiteralPath $plainZip -Destination $zipPlain -Force
        Start-PreviewProcess $wsPlain $zipPlain
        $windowReady = Wait-Until { $w = Get-PreviewWindowElement $wsPlain; if (!$w) { return $false }; $names = @(Get-WindowAllNames $w); return ($names -match 'a\.txt').Count -gt 0 -or ($names -match 'b\.txt').Count -gt 0 } 20
        $previewWindow = Get-PreviewWindowElement $wsPlain
        if (!$previewWindow) { throw 'plain preview window did not appear' }
        $beforeProcs = @(Get-WorkspaceProcesses $wsPlain)
        Close-WindowElement $previewWindow
        $ms = Measure-ProcessExit $wsPlain 6000
        Start-Sleep -Milliseconds 600
        $left = @(Get-WorkspaceProcesses $wsPlain)
        Report 'p5_close_plain_preview_reclaims_processes' ($ms -ge 0 -and $left.Count -eq 0) (
            "before=" + (($beforeProcs | ForEach-Object { "$($_.ProcessName):$($_.Id)" }) -join ',') + " exitMs=$ms leftover=$($left.Count)")
        if ($left.Count -gt 0) { Stop-Workspace $wsPlain }
    } catch {
        try { Stop-Workspace (Join-Path $script:workRoot 'ws-plain-zh') } catch { }
        Report 'p5_plain_preview_error' $false ($_.Exception.Message + ' @' + $_.InvocationInfo.ScriptLineNumber)
    }

    $realCacheAfter = if (Test-Path -LiteralPath $script:realCacheDir) { @(Get-ChildItem -LiteralPath $script:realCacheDir -File -ErrorAction SilentlyContinue).Count } else { 0 }
    Log ("OBS|real_preview_cache_untouched|before=$($script:realCacheBefore) after=$realCacheAfter")
} finally {
    foreach ($ws in $workspaces) { try { Stop-Workspace $ws } catch { } }
}
if ($script:failed -gt 0) { exit 1 }
exit 0
