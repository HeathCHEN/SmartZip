# 定向 VM 交互验证 item 280：打开真实资源管理器窗口监视合成下载目录，
# 运行下载监视自动解压，确认窗口无需手动 F5 就能自动显示 原名.解压中（解压中）、
# 恢复后的原名以及新产物文件夹，并保留 UI 时间线和截图证据。使用合成夹具，
# 不接触真实下载目录或真实压缩包；需要 tester 交互式桌面。
# Item 280 targeted VM check (interactive desktop required):
# Open a real Explorer folder window on a synthetic watch directory, run the watcher,
# and assert the open window updates names WITHOUT manual refresh/F5:
#  - source archive is renamed to <name>.<in-progress suffix> while extracting
#  - after completion the original name is restored and the output folder appears
# - Also records a UI timeline + screenshots. Uses synthetic fixtures only.
param(
    [Parameter(Mandatory)][string]$Package,
    [string]$OutDir = '',
    [int]$BigZeroMB = 160,
    [int]$SmallFiles = 6000
)
$ErrorActionPreference = 'Stop'
# 统一隔离 LOCALAPPDATA/TEMP，测试不得写入真实用户预览缓存目录。
. (Join-Path $PSScriptRoot 'isolate-test-env.ps1')
$null = Initialize-TestIsolation -Name 'test-item280-explorer-refresh'
# 测试夹具删除走永久删除，避免污染真实回收站（产品正常运行时无此变量）。
$env:SMARTZIP_TEST_PERMANENT_DELETE = '1'
$packagePath = (Resolve-Path -LiteralPath $Package).Path
if (!$OutDir) { $OutDir = Join-Path 'C:\SmartZipTest\out' 'item280-explorer' }
$OutDir = [IO.Path]::GetFullPath($OutDir)
if (Test-Path -LiteralPath $OutDir) { Remove-Item -LiteralPath $OutDir -Recurse -Force }
New-Item -ItemType Directory -Path $OutDir -Force | Out-Null
$log = Join-Path $OutDir 'item280-explorer.log'
function Log([string]$m) {
    $line = '[{0}] {1}' -f (Get-Date -Format 'HH:mm:ss.fff'), $m
    Add-Content -LiteralPath $log -Value $line -Encoding UTF8
    Write-Host $line
}

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
Add-Type -AssemblyName UIAutomationClient
Add-Type -AssemblyName UIAutomationTypes
Add-Type @'
using System;
using System.Runtime.InteropServices;
public static class SzExpWin {
    [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);
    [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr hWnd);
}
'@

$ws = Join-Path $OutDir 'ws'
$watchDir = Join-Path $ws 'downloads'
$stage = Join-Path $OutDir 'stage'
$bigOut = Join-Path $stage 'bigout'
New-Item -ItemType Directory -Path $ws, $watchDir, $bigOut -Force | Out-Null
Copy-Item -LiteralPath (Join-Path $packagePath 'SmartZip.exe') (Join-Path $ws 'SmartZip.exe') -Force
Copy-Item -LiteralPath (Join-Path $packagePath '7-zip') (Join-Path $ws '7-zip') -Recurse -Force
$exe = Join-Path $ws 'SmartZip.exe'
$sz7 = Join-Path $ws '7-zip\7z.exe'
$local = Join-Path $ws 'localappdata'
New-Item -ItemType Directory -Path $local -Force | Out-Null
$suffix = [string][char]0x89E3 + [char]0x538B + [char]0x4E2D  # "解压中" without leading dot
$inProgressSuffix = '.' + $suffix
$srcName = 'sample-big.zip'
$srcStem = 'sample-big'
$outName = 'bigout'
$enc = New-Object System.Text.UTF8Encoding($false)

function Shot([string]$name) {
    $bounds = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
    $bmp = New-Object System.Drawing.Bitmap $bounds.Width, $bounds.Height
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    try { $g.CopyFromScreen($bounds.Location, [System.Drawing.Point]::Empty, $bounds.Size) } finally { $g.Dispose() }
    $bmp.Save((Join-Path $OutDir $name), [System.Drawing.Imaging.ImageFormat]::Png)
    $bmp.Dispose()
}

function Get-ExplorerWindow([string]$path) {
    try {
        $sh = New-Object -ComObject Shell.Application
        foreach ($w in @($sh.Windows())) {
            try {
                $p = $w.Document.Folder.Self.Path
                if ($p -and ($p.TrimEnd('\') -ieq $path.TrimEnd('\'))) { return $w }
            } catch {}
        }
    } catch {}
    return $null
}

function Get-UiaNames([int]$hwnd) {
    $names = @()
    try {
        $root = [System.Windows.Automation.AutomationElement]::FromHandle([IntPtr]$hwnd)
        if (-not $root) { return @() }
        $all = $root.FindAll([System.Windows.Automation.TreeScope]::Descendants, [System.Windows.Automation.Condition]::TrueCondition)
        foreach ($e in $all) {
            try {
                $ct = $e.Current.ControlType.ProgrammaticName
                if ($ct -eq 'ControlType.ListItem' -or $ct -eq 'ControlType.DataItem') {
                    $n = $e.Current.Name
                    if ($n) { $names += $n }
                }
            } catch {}
        }
    } catch {}
    return $names
}

function Has-NameLike($names, [string]$needle) {
    foreach ($n in $names) { if ($n -like ('*' + $needle + '*')) { return $true } }
    return $false
}

$failed = 0
function Report([string]$name, [bool]$ok, [string]$detail) {
    $line = 'CASE|' + $name + '|' + $(if ($ok) { 'PASS' } else { 'FAIL' }) + '|' + $detail
    Write-Output $line
    Add-Content -LiteralPath $log -Value $line -Encoding UTF8
    if (!$ok) { $script:failed++ }
}

$wp = $null
$win = $null
try {
    Log ("package=$packagePath exeProductVersion=" + (Get-Item $exe).VersionInfo.ProductVersion)
    # ---------- build fixture ----------
    Log 'creating fixture files...'
    $fs = [IO.File]::Open((Join-Path $bigOut 'zeros.bin'), 'Create', 'Write')
    try { $fs.SetLength([int64]$BigZeroMB * 1MB) } finally { $fs.Close() }
    for ($i = 0; $i -lt $SmallFiles; $i++) {
        [IO.File]::WriteAllText((Join-Path $bigOut ('f{0:d5}.txt' -f $i)), 'x')
    }
    $fixtureZip = Join-Path $stage $srcName
    Push-Location $stage
    try {
        $zout = & $sz7 a -tzip ('-mx=1') $fixtureZip $outName 2>&1
        if ($LASTEXITCODE -ne 0) { throw ('7z failed: ' + ($zout -join "`n")) }
    } finally { Pop-Location }
    Copy-Item -LiteralPath $fixtureZip (Join-Path $watchDir $srcName) -Force
    Log ("fixture ready: " + (Get-Item $fixtureZip).Length + ' bytes')

    # ---------- ini ----------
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
watchStable=2
"@
    $ini += "`r`n[watchDirs]`r`n1=$watchDir`r`n"
    [IO.File]::WriteAllText((Join-Path $ws 'SmartZip.ini'), $ini, $enc)
    foreach ($f in 'watch.pid','watch.log','watch-state.txt','watch-mode.txt','watch-records.txt') {
        Remove-Item -LiteralPath (Join-Path $local ('SmartZip\' + $f)) -Force -ErrorAction SilentlyContinue
    }

    # ---------- open Explorer on watch dir ----------
    Log "opening Explorer on $watchDir"
    Start-Process -FilePath 'explorer.exe' -ArgumentList ('"' + $watchDir + '"')
    $deadline = (Get-Date).AddSeconds(25)
    while ((Get-Date) -lt $deadline) {
        $win = Get-ExplorerWindow $watchDir
        if ($win) { break }
        Start-Sleep -Milliseconds 300
    }
    if (-not $win) { throw 'Explorer window did not open' }
    $hwnd = [int]$win.HWND
    [void][SzExpWin]::ShowWindow([IntPtr]$hwnd, 3)
    [void][SzExpWin]::SetForegroundWindow([IntPtr]$hwnd)
    $baseNames = @()
    $deadline = (Get-Date).AddSeconds(15)
    while ((Get-Date) -lt $deadline) {
        Start-Sleep -Milliseconds 400
        $baseNames = @(Get-UiaNames $hwnd)
        if (Has-NameLike $baseNames $srcStem) { break }
    }
    Shot '01-baseline.png'
    Log ("baseline UIA=[" + ($baseNames -join '|') + "]")
    if (-not (Has-NameLike $baseNames $srcStem)) { throw ('Explorer baseline does not list ' + $srcName) }

    # ---------- start watcher ----------
    Log 'starting watcher...'
    $oldLocal = $env:LOCALAPPDATA
    $env:LOCALAPPDATA = $local
    . (Join-Path $PSScriptRoot 'watch-test-session.ps1'); Start-SmartZipWatchTestSession
    try {
        $wp = Start-Process -FilePath $exe -ArgumentList '--watch' -WorkingDirectory $ws -PassThru -WindowStyle Hidden
    } finally {
        $env:LOCALAPPDATA = $oldLocal
    }

    # ---------- observe Explorer without any refresh ----------
    $timeline = New-Object System.Collections.Generic.List[string]
    $sawMarkedFs = $false
    $sawMarkedUi = $false
    $sawMarkedShot = $false
    $sawOutputFs = $false
    $sawOutputUi = $false
    $sawOutputShot = $false
    $done = $false
    $start = Get-Date
    $lastUiSig = ''
    $deadline = (Get-Date).AddSeconds(150)
    while ((Get-Date) -lt $deadline) {
        $fsNames = @(Get-ChildItem -LiteralPath $watchDir -Force -ErrorAction SilentlyContinue | ForEach-Object { $_.Name })
        $uiNames = @(Get-UiaNames $hwnd)
        $markedName = $srcName + $inProgressSuffix
        $hasMarkedFs = $fsNames -contains $markedName
        $hasMarkedUi = Has-NameLike $uiNames $inProgressSuffix
        $hasOutputFs = $fsNames -contains $outName
        $hasOutputUi = Has-NameLike $uiNames $outName
        $restoredFs = ($fsNames -contains $srcName) -and (-not $hasMarkedFs)
        if ($hasMarkedFs -and -not $sawMarkedFs) {
            $sawMarkedFs = $true
            Log ("FS shows in-progress name: " + ($fsNames -join '|') + ' UI=[' + ($uiNames -join '|') + ']')
        }
        if ($hasMarkedUi) { $sawMarkedUi = $true }
        if ($sawMarkedFs -and -not $sawMarkedShot -and $hasMarkedFs) {
            $sawMarkedShot = $true
            Shot '02-inprogress.png'
            Log ("shot 02-inprogress UI=[" + ($uiNames -join '|') + "]")
        }
        if ($hasOutputFs -and -not $sawOutputFs) {
            $sawOutputFs = $true
            Log ("FS shows output folder: " + ($fsNames -join '|') + ' UI=[' + ($uiNames -join '|') + ']')
        }
        if ($hasOutputUi) { $sawOutputUi = $true }
        if ($sawOutputFs -and -not $sawOutputShot -and $hasOutputFs) {
            $sawOutputShot = $true
            Shot '03-output.png'
            Log ("shot 03-output UI=[" + ($uiNames -join '|') + "]")
        }
        $uiSig = ($uiNames -join '|')
        if ($uiSig -ne $lastUiSig) {
            $lastUiSig = $uiSig
            $elapsed = [Math]::Round(((Get-Date) - $start).TotalSeconds, 2)
            $timeline.Add(("{0}`tFS={1}`tUI={2}" -f $elapsed, ($fsNames -join '|'), $uiSig))
        }
        $outFile = Join-Path $watchDir (Join-Path $outName 'f00000.txt')
        if ($restoredFs -and (Test-Path -LiteralPath $outFile)) {
            $recPath = Join-Path $local 'SmartZip\watch-records.txt'
            if (Test-Path -LiteralPath $recPath) {
                $recText = Get-Content -LiteralPath $recPath -Raw -Encoding UTF8 -ErrorAction SilentlyContinue
                if ($recText -and $recText.Contains($srcName)) { $done = $true; break }
            }
        }
        Start-Sleep -Milliseconds 350
    }
    # Wait a little after completion with no refresh at all, then sample again.
    Start-Sleep -Seconds 4
    $finalFs = @(Get-ChildItem -LiteralPath $watchDir -Force -ErrorAction SilentlyContinue | ForEach-Object { $_.Name })
    $finalUi = @(Get-UiaNames $hwnd)
    Shot '04-final-no-f5.png'
    Log ("final-no-f5 FS=[" + ($finalFs -join '|') + "] UI=[" + ($finalUi -join '|') + "] done=$done")
    if ($timeline.Count) {
        [IO.File]::WriteAllLines((Join-Path $OutDir 'ui-timeline.tsv'), $timeline, $enc)
    }

    $restoredUi = (Has-NameLike $finalUi $srcStem) -and (-not (Has-NameLike $finalUi $inProgressSuffix))
    $outputUi = Has-NameLike $finalUi $outName

    Report 'explorer_shows_inprogress_rename_without_refresh' ($sawMarkedFs -and $sawMarkedUi) (
        "sawMarkedFs=$sawMarkedFs sawMarkedUi=$sawMarkedUi finalUi=[" + ($finalUi -join '|') + "]")
    Report 'explorer_shows_restored_name_and_output_without_refresh' ($done -and $restoredUi -and $outputUi) (
        "done=$done restoredUi=$restoredUi outputUi=$outputUi finalUi=[" + ($finalUi -join '|') + "]")

    # Now simulate manual F5 via Shell window Refresh(), capture evidence whether it was needed.
    try { $win.Refresh() } catch { Log ("manual Refresh failed: " + $_.Exception.Message) }
    Start-Sleep -Seconds 2
    $afterF5 = @(Get-UiaNames $hwnd)
    Shot '05-after-manual-refresh.png'
    Log ("after-manual-refresh UI=[" + ($afterF5 -join '|') + "]")
    Report 'uia_reading_matches_filesystem_after_manual_refresh' (
        (Has-NameLike $afterF5 $srcStem) -and (-not (Has-NameLike $afterF5 $inProgressSuffix)) -and (Has-NameLike $afterF5 $outName)) (
        "afterF5=[" + ($afterF5 -join '|') + "]")
} catch {
    Report 'explorer_refresh_test_setup' $false $_.Exception.Message
} finally {
    try { if ($win) { $win.Quit() } } catch {}
    if ($wp -and -not $wp.HasExited) { try { $wp.Kill(); $wp.WaitForExit(3000) | Out-Null } catch {} }
    try {
        $pidFile = Join-Path $local 'SmartZip\watch.pid'
        if (Test-Path -LiteralPath $pidFile) {
            $value = [int](([IO.File]::ReadAllText($pidFile)).Trim())
            if ($value -gt 0) { Stop-Process -Id $value -Force -ErrorAction SilentlyContinue }
        }
    } catch {}
}
if ($failed -gt 0) { exit 1 }
exit 0
