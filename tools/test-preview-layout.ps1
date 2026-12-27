# Targeted checks for post-4.15.5 regressions:
# 1) "Create a same-name folder for each archive" OFF must not wrap multi-item archives in an
#    archive-name folder (outer and nested); ON still creates the archive-name folder.
# 2) A single-volume RAR5 archive named with an old RAR4 volume suffix (.r32) must not be
#    treated as a missing old-style volume set; detect reports split.isVolume=false and the
#    interactive preview opens and lists the archive instead of "这是后续分卷" (partSkip=1).
# Synthetic fixtures only; isolated workspace/LOCALAPPDATA; never touches real user files.
param(
    [Parameter(Mandatory)][string]$Package,
    [string]$OutDir = ''
)
$ErrorActionPreference = 'Stop'
# 统一隔离 LOCALAPPDATA/TEMP，测试不得写入真实用户预览缓存目录。
. (Join-Path $PSScriptRoot 'isolate-test-env.ps1')
$null = Initialize-TestIsolation -Name 'test-preview-layout'
# 测试夹具删除走永久删除，避免污染真实回收站（产品正常运行时无此变量）。
$env:SMARTZIP_TEST_PERMANENT_DELETE = '1'
$packagePath = (Resolve-Path -LiteralPath $Package).Path
if (!$OutDir) { $OutDir = Join-Path ([IO.Path]::GetTempPath()) ('sz-preview-layout-' + [guid]::NewGuid().ToString('N')) }
$OutDir = [IO.Path]::GetFullPath($OutDir)
if (Test-Path -LiteralPath $OutDir) { Remove-Item -LiteralPath $OutDir -Recurse -Force }
New-Item -ItemType Directory -Path $OutDir -Force | Out-Null
$enc = New-Object System.Text.UTF8Encoding($false)
$script:failed = 0
function Report([string]$name, [bool]$ok, [string]$detail) {
    Write-Output ("CASE|$name|" + $(if ($ok) { 'PASS' } else { 'FAIL' }) + "|$detail")
    if (!$ok) { $script:failed++ }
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
        } catch [IO.IOException] { Start-Sleep -Milliseconds 30 }
    }
    return ''
}
function Wait-Until([scriptblock]$probe, [int]$seconds) {
    $deadline = [DateTime]::UtcNow.AddSeconds($seconds)
    while ([DateTime]::UtcNow -lt $deadline) {
        try { if (& $probe) { return $true } } catch { }
        Start-Sleep -Milliseconds 120
    }
    try { return [bool](& $probe) } catch { return $false }
}
function New-Workspace([string]$name, [string]$iniExtra = '') {
    $root = Join-Path $OutDir $name
    $ws = Join-Path $root 'ws'
    New-Item -ItemType Directory -Path $ws, (Join-Path $root 'local') -Force | Out-Null
    Copy-Item -LiteralPath (Join-Path $packagePath 'SmartZip.exe') (Join-Path $ws 'SmartZip.exe') -Force
    Copy-Item -LiteralPath (Join-Path $packagePath 'SmartZip.Settings.exe') (Join-Path $ws 'SmartZip.Settings.exe') -Force
    Copy-Item -LiteralPath (Join-Path $packagePath '7-zip') (Join-Path $ws '7-zip') -Recurse -Force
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
logLevel=5
cmdLog=0
previewCache=0
partSkip=1
embeddedAuto=1
nesting=1
nestingMuilt=1
watchEnabled=0
$iniExtra
"@
    [IO.File]::WriteAllText((Join-Path $ws 'SmartZip.ini'), $ini, $enc)
    return [pscustomobject]@{ Root = $root; Ws = $ws; Local = Join-Path $root 'local'; Exe = Join-Path $ws 'SmartZip.exe'; SevenZip = Join-Path $ws '7-zip\7z.exe' }
}
function Invoke-Extract($w, [string]$archive, [string]$out) {
    $oldLocal = $env:LOCALAPPDATA
    $env:LOCALAPPDATA = $w.Local
    try {
        $res = Join-Path $w.Root 'result.json'
        if (Test-Path -LiteralPath $res) { Remove-Item -LiteralPath $res -Force }
        $p = Start-Process -FilePath $w.Exe -ArgumentList @('x', '--notify=off', '--open-folder=off', '--mojibake=off', "--result=$res", '--', $archive) -WorkingDirectory $out -PassThru -WindowStyle Hidden
        $exited = $p.WaitForExit(30000)
        if (!$exited) { try { $p.Kill() } catch {} }
        return [pscustomobject]@{ Exit = $(if ($exited) { $p.ExitCode } else { -1 }); Exited = $exited; Result = $res }
    } finally { $env:LOCALAPPDATA = $oldLocal }
}
function Get-WorkProcesses($w) {
    $prefix = [IO.Path]::GetFullPath($w.Ws).TrimEnd('\') + '\'
    return @(Get-Process SmartZip, 'SmartZip.Settings' -ErrorAction SilentlyContinue | Where-Object {
        try { $_.Path -and ([IO.Path]::GetFullPath($_.Path)).StartsWith($prefix, [StringComparison]::OrdinalIgnoreCase) } catch { $false }
    })
}

# ---------- 1) layout: default smart multi-item direct; toggle on wraps archive-name ----------
try {
    $w = New-Workspace 'layout'
    $src = Join-Path $w.Root 'src'
    New-Item -ItemType Directory -Path $src -Force | Out-Null
    Set-Content -LiteralPath (Join-Path $src 'f1.txt') -Value 'one' -Encoding ASCII
    Set-Content -LiteralPath (Join-Path $src 'f2.txt') -Value 'two' -Encoding ASCII
    Push-Location $src
    try { & $w.SevenZip a -tzip (Join-Path $w.Root 'multi.zip') 'f1.txt' 'f2.txt' | Out-Null } finally { Pop-Location }
    $outOff = Join-Path $w.Root 'out-off'
    New-Item -ItemType Directory -Path $outOff -Force | Out-Null
    Copy-Item -LiteralPath (Join-Path $w.Root 'multi.zip') (Join-Path $outOff 'multi.zip') -Force
    $r = Invoke-Extract $w (Join-Path $outOff 'multi.zip') $outOff
    $offOk = $r.Exited -and ($r.Exit -eq 0) -and (Test-Path -LiteralPath (Join-Path $outOff 'f1.txt')) -and (Test-Path -LiteralPath (Join-Path $outOff 'f2.txt')) -and -not (Test-Path -LiteralPath (Join-Path $outOff 'multi'))
    Report 'multi_item_default_no_archive_folder' ([bool]$offOk) ("exit=$($r.Exit) f1=$(Test-Path -LiteralPath (Join-Path $outOff 'f1.txt')) wrap=$(Test-Path -LiteralPath (Join-Path $outOff 'multi'))")

    $iniPath = Join-Path $w.Ws 'SmartZip.ini'
    [IO.File]::WriteAllText($iniPath, ([IO.File]::ReadAllText($iniPath).Replace('extractToSameNameFolder=0', 'extractToSameNameFolder=1')), $enc)
    $outOn = Join-Path $w.Root 'out-on'
    New-Item -ItemType Directory -Path $outOn -Force | Out-Null
    Copy-Item -LiteralPath (Join-Path $w.Root 'multi.zip') (Join-Path $outOn 'multi.zip') -Force
    $r = Invoke-Extract $w (Join-Path $outOn 'multi.zip') $outOn
    $onOk = $r.Exited -and ($r.Exit -eq 0) -and (Test-Path -LiteralPath (Join-Path $outOn 'multi\f1.txt')) -and (Test-Path -LiteralPath (Join-Path $outOn 'multi\f2.txt'))
    Report 'multi_item_same_name_on_wraps' ([bool]$onOk) ("exit=$($r.Exit) wrapped=$(Test-Path -LiteralPath (Join-Path $outOn 'multi\f1.txt'))")

    [IO.File]::WriteAllText($iniPath, ([IO.File]::ReadAllText($iniPath).Replace('extractToSameNameFolder=1', 'extractToSameNameFolder=0')), $enc)
    $innerSrc = Join-Path $w.Root 'inner-src'
    New-Item -ItemType Directory -Path $innerSrc -Force | Out-Null
    Set-Content -LiteralPath (Join-Path $innerSrc 'a.txt') -Value 'a' -Encoding ASCII
    Set-Content -LiteralPath (Join-Path $innerSrc 'b.txt') -Value 'b' -Encoding ASCII
    Push-Location $innerSrc
    try { & $w.SevenZip a -tzip (Join-Path $w.Root 'inner.zip') 'a.txt' 'b.txt' | Out-Null } finally { Pop-Location }
    $outerSrc = Join-Path $w.Root 'outer-src'
    New-Item -ItemType Directory -Path $outerSrc -Force | Out-Null
    Copy-Item -LiteralPath (Join-Path $w.Root 'inner.zip') (Join-Path $outerSrc 'inner.zip') -Force
    Push-Location $outerSrc
    try { & $w.SevenZip a -tzip (Join-Path $w.Root 'outer.zip') 'inner.zip' | Out-Null } finally { Pop-Location }
    $outNested = Join-Path $w.Root 'out-nested'
    New-Item -ItemType Directory -Path $outNested -Force | Out-Null
    Copy-Item -LiteralPath (Join-Path $w.Root 'outer.zip') (Join-Path $outNested 'outer.zip') -Force
    $r = Invoke-Extract $w (Join-Path $outNested 'outer.zip') $outNested
    $nestedOk = $r.Exited -and ($r.Exit -eq 0) -and (Test-Path -LiteralPath (Join-Path $outNested 'a.txt')) -and (Test-Path -LiteralPath (Join-Path $outNested 'b.txt')) -and -not (Test-Path -LiteralPath (Join-Path $outNested 'inner')) -and -not (Test-Path -LiteralPath (Join-Path $outNested 'outer'))
    Report 'nested_default_no_archive_folder' ([bool]$nestedOk) ("exit=$($r.Exit) a=$(Test-Path -LiteralPath (Join-Path $outNested 'a.txt')) innerWrap=$(Test-Path -LiteralPath (Join-Path $outNested 'inner'))")
} catch { Report 'layout_cases' $false $_.Exception.Message }

# ---------- 2) RAR5 single volume renamed .r32: detect + interactive preview ----------
$previewHost = $null
try {
    $w = New-Workspace 'r32-preview'
    $fixtureScript = Join-Path $PSScriptRoot 'test-preview-auto.ps1'
    $fixtureText = Read-Text $fixtureScript
    $m = [regex]::Match($fixtureText, "\`$Rar5LargeB64\s*=\s*'([^']+)'")
    if (!$m.Success) { throw '未找到 RAR5 合成夹具' }
    $r32 = Join-Path $w.Root 'sample_1226_000000.r32'
    [IO.File]::WriteAllBytes($r32, [Convert]::FromBase64String($m.Groups[1].Value))

    $oldLocal = $env:LOCALAPPDATA
    $env:LOCALAPPDATA = $w.Local
    try {
        $detectFile = Join-Path $w.Root 'detect.json'
        $dp = Start-Process -FilePath $w.Exe -ArgumentList @('detect', "--result=$detectFile", '--', $r32) -WorkingDirectory $w.Root -PassThru -WindowStyle Hidden
        $dexited = $dp.WaitForExit(20000)
        if (!$dexited) { try { $dp.Kill() } catch {} }
        $dj = if (Test-Path -LiteralPath $detectFile) { [IO.File]::ReadAllText($detectFile, [Text.Encoding]::UTF8) | ConvertFrom-Json } else { $null }
        $item = if ($dj) { $dj.items[0] } else { $null }
        $detectOk = $dexited -and $item -and $item.isArchive -eq $true -and $item.format -eq 'RAR5' -and $item.split.isVolume -eq $false -and $item.split.kind -eq 'single'
        Report 'rar5_r32_detect_single' ([bool]$detectOk) ("exit=$(if ($dexited) { $dp.ExitCode } else { -1 }) archive=$($item.isArchive) format=$($item.format) isVol=$($item.split.isVolume) kind=$($item.split.kind)")

        $previewProc = Start-Process -FilePath $w.Exe -ArgumentList @('preview', '--', $r32) -WorkingDirectory $w.Root -PassThru -WindowStyle Hidden
        $previewHost = $previewProc
        Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes, WindowsBase
        $types = [Windows.Automation.TreeScope]
        $uia = [Windows.Automation.AutomationElement]
        $window = $null
        $deadline = [DateTime]::UtcNow.AddSeconds(25)
        while ([DateTime]::UtcNow -lt $deadline -and -not $window) {
            $cond = New-Object Windows.Automation.PropertyCondition($uia::NameProperty, 'SmartZip - 解压前预览')
            try { $window = $uia::RootElement.FindFirst($types::Children, $cond) } catch { }
            if (-not $window) { Start-Sleep -Milliseconds 250 }
        }
        $texts = @()
        $listOk = $false
        if ($window) {
            $deadline = [DateTime]::UtcNow.AddSeconds(20)
            while ([DateTime]::UtcNow -lt $deadline) {
                try {
                    $all = $window.FindAll($types::Descendants, [Windows.Automation.Condition]::TrueCondition)
                    $texts = @()
                    foreach ($el in $all) {
                        $n = ''
                        try { $n = $el.Current.Name } catch { }
                        if ($n) { $texts += $n }
                    }
                } catch { $texts = @() }
                $joined = $texts -join "`n"
                if ($joined -match 'RJ01557100' -and $joined -notmatch '后续分卷') { $listOk = $true; break }
                Start-Sleep -Milliseconds 300
            }
            $joined = $texts -join "`n"
            $hasWrongMsg = [bool]($joined -match '这是后续分卷')
            $hasEntry = [bool]($joined -match 'RJ01557100')
            $previewOk = $listOk -and $hasEntry -and -not $hasWrongMsg
            Report 'rar5_r32_preview_opens_and_lists' $previewOk ("window=$([bool]$window) entry=$hasEntry wrongVolumeMsg=$hasWrongMsg textCount=$($texts.Count)")
        } else {
            Report 'rar5_r32_preview_opens_and_lists' $false '未找到预览窗口'
        }
        if ($window) { try { $window.GetCurrentPattern([Windows.Automation.WindowPattern]::Pattern).Close() } catch { } }
        Start-Sleep -Milliseconds 400
    } finally { $env:LOCALAPPDATA = $oldLocal }
} catch { Report 'rar5_r32_preview_opens_and_lists' $false $_.Exception.Message }
finally {
    if ($previewHost -and -not $previewHost.HasExited) { try { $previewHost.Kill() } catch {} }
    foreach ($w in @(Get-ChildItem -LiteralPath $OutDir -Directory -ErrorAction SilentlyContinue | ForEach-Object { [pscustomobject]@{ Ws = (Join-Path $_.FullName 'ws') } })) {
        foreach ($p in @(Get-WorkProcesses $w)) { try { $p.Kill() } catch {} }
    }
}

if ($script:failed -gt 0) { exit 1 }
exit 0
