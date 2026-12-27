# SmartZip 4.15.51 build 166 preview/cache/actual-result audit (VM interactive desktop, synthetic fixtures only).
param(
    [Parameter(Mandatory)][string]$Package,
    [string]$OutDir = ''
)
$ErrorActionPreference = 'Stop'
$script:realLocal = [Environment]::GetFolderPath('LocalApplicationData')
$script:realCacheDir = Join-Path $script:realLocal 'SmartZip\PreviewCache'
$script:realCacheBefore = if (Test-Path -LiteralPath $script:realCacheDir) { @(Get-ChildItem -LiteralPath $script:realCacheDir -File -ErrorAction SilentlyContinue).Count } else { 0 }
. (Join-Path $PSScriptRoot 'isolate-test-env.ps1')
$null = Initialize-TestIsolation -Name 'audit-4.15.51-ui'
$env:SMARTZIP_TEST_PERMANENT_DELETE = '1'
$packagePath = (Resolve-Path -LiteralPath $Package).Path
$AutoHotkey = Join-Path $PSScriptRoot 'AutoHotkey64.exe'
$helperScript = Join-Path $PSScriptRoot 'test-result-cache-vault.ahk'
if (!$OutDir) { $OutDir = Join-Path ([IO.Path]::GetTempPath()) ('sz-audit-ui-' + [guid]::NewGuid().ToString('N')) }
$OutDir = [IO.Path]::GetFullPath($OutDir)
New-Item -ItemType Directory -Path $OutDir -Force | Out-Null
$shots = Join-Path $OutDir 'shots'
New-Item -ItemType Directory -Path $shots -Force | Out-Null
$logPath = Join-Path $OutDir 'harness.log'
$script:failed = 0
. (Join-Path $PSScriptRoot 'ui-common.ps1')

function Find-Element($parent, [string]$name, [string]$controlType) {
    if (!$parent) { return $null }
    try {
        $cond = [Windows.Automation.PropertyCondition]::new($uia::NameProperty, $name)
        if ($controlType) {
            $ct = switch ($controlType) {
                'Button' { [Windows.Automation.ControlType]::Button }
                'ComboBox' { [Windows.Automation.ControlType]::ComboBox }
                'TreeItem' { [Windows.Automation.ControlType]::TreeItem }
                'ListItem' { [Windows.Automation.ControlType]::ListItem }
                'Edit' { [Windows.Automation.ControlType]::Edit }
                'Text' { [Windows.Automation.ControlType]::Text }
                default { throw "unknown control type $controlType" }
            }
            $cond = [Windows.Automation.AndCondition]::new($cond,
                [Windows.Automation.PropertyCondition]::new($uia::ControlTypeProperty, $ct))
        }
        return $parent.FindFirst($types::Descendants, $cond)
    } catch { return $null }
}
function Find-Button($window, [string]$name) { return Find-Element $window $name 'Button' }
function Find-Combo($window, [string]$name) { return Find-Element $window $name 'ComboBox' }
function Get-ComboSelected($window, [string]$name) {
    $c = Find-Combo $window $name
    if (!$c) { return '' }
    try {
        $sel = $c.GetCurrentPattern([Windows.Automation.SelectionPattern]::Pattern).Current.GetSelection()
        if ($sel -and $sel.Length -gt 0) { return [string]$sel[0].Current.Name }
    } catch { }
    return ''
}
function Select-ComboItem($window, [string]$name, [string]$itemName) {
    $combo = Find-Combo $window $name
    if (!$combo) { throw "combo not found: $name" }
    $hwnd = [IntPtr]$window.Current.NativeWindowHandle
    for ($attempt = 0; $attempt -lt 3; $attempt++) {
        try {
            $ec = $combo.GetCurrentPattern($expandPattern)
            if ($ec.Current.ExpandCollapseState -eq [Windows.Automation.ExpandCollapseState]::Collapsed) { $ec.Expand() }
            Start-Sleep -Milliseconds 200
            $cond = [Windows.Automation.AndCondition]::new(
                [Windows.Automation.PropertyCondition]::new($uia::NameProperty, $itemName),
                [Windows.Automation.PropertyCondition]::new($uia::ControlTypeProperty, [Windows.Automation.ControlType]::ListItem))
            $item = $uia::RootElement.FindFirst($types::Descendants, $cond)
            if ($item) {
                $item.GetCurrentPattern($selectionPattern).Select()
                Start-Sleep -Milliseconds 250
                return $true
            }
            try { $ec.Collapse() } catch { }
        } catch { }
        # fallback: keyboard selection
        try {
            [void][Em51]::SetForegroundWindow($hwnd)
            $combo.SetFocus()
            if ($combo.GetCurrentPattern($expandPattern).Current.ExpandCollapseState -eq [Windows.Automation.ExpandCollapseState]::Collapsed) { $combo.GetCurrentPattern($expandPattern).Expand() }
            Start-Sleep -Milliseconds 150
            [Windows.Forms.SendKeys]::SendWait('{HOME}')
            $target = 0
            if ($itemName -eq '包内目录') { $target = 1 } elseif ($itemName -eq '上次实际结果') { $target = 2 }
            for ($i = 0; $i -lt $target; $i++) { [Windows.Forms.SendKeys]::SendWait('{DOWN}') }
            [Windows.Forms.SendKeys]::SendWait('{ENTER}')
            Start-Sleep -Milliseconds 300
            if ((Get-ComboSelected $window $name) -eq $itemName) { return $true }
        } catch { }
    }
    return $false
}
function Start-Preview([string]$ws, [string[]]$archives) {
    Clear-Clipboard
    $exe = Join-Path $ws 'SmartZip.exe'
    $args = @('preview') + @($archives | ForEach-Object { '"' + $_ + '"' })
    Start-Process -FilePath $exe -WorkingDirectory $ws -ArgumentList $args | Out-Null
    $h = Wait-Preview 45
    if ($h -eq [IntPtr]::Zero) { throw 'preview window did not appear' }
    Place-Window $h
    return $h
}
function Wait-Until([scriptblock]$probe, [int]$seconds = 30) {
    $until = (Get-Date).AddSeconds($seconds)
    while ((Get-Date) -lt $until) {
        try { if (& $probe) { return $true } } catch { }
        Start-Sleep -Milliseconds 150
    }
    try { return [bool](& $probe) } catch { return $false }
}
function Get-PreviewTexts() {
    $w = Get-Window (Get-PreviewWindow)
    if (!$w) { return @() }
    return @(Get-Texts $w)
}
function Get-AllUiStrings() {
    $w = Get-Window (Get-PreviewWindow)
    if (!$w) { return @() }
    $out = New-Object System.Collections.Generic.List[string]
    try {
        foreach ($e in $w.FindAll($types::Descendants, [Windows.Automation.Condition]::TrueCondition)) {
            try {
                $n = [string]$e.Current.Name
                if ($n) { $out.Add($n) }
            } catch { }
        }
    } catch { }
    return @($out | Sort-Object -Unique)
}
function Get-CacheFiles([string]$ws) { return @(Get-PreviewCacheFiles $ws) }
function Write-ResultCacheFor([string]$ws, [string]$sourceArchive, [string]$master, [string]$mode, [string]$fileToken, [string]$vaultFile) {
    $entriesFile = Join-Path $script:workRoot ('entries-' + [guid]::NewGuid().ToString('N') + '.txt')
    Write-Utf8 $entriesFile ("F`t" + $fileToken + "`t1234`nD`tROTATION_DIR_51`nF`tROTATION_DIR_51\\inner-51.txt`t77`n")
    $r = Invoke-Ahk @('write-result-cache', $sourceArchive, $master, $mode, $entriesFile, $vaultFile)
    if ($r.Code -ne 0 -or $r.Out -notmatch 'RESULT_CACHE\|') { throw ('write-result-cache failed: ' + $r.Out + $r.Err) }
    $m = [regex]::Match($r.Out, 'RESULT_CACHE\|([^|\r\n]+)\|')
    return $m.Groups[1].Value.Trim()
}
function Close-Dialog($dialog) { try { Click-Button $dialog '取消' | Out-Null } catch { } }
function Get-TopNames([string]$dir) {
    $res = @()
    Get-ChildItem -LiteralPath $dir -Force | ForEach-Object { if ($_.PSIsContainer) { $res += ($_.Name + '\') } else { $res += $_.Name } }
    return @($res | Sort-Object)
}
function New-FixtureDirs() {
    $fx = Join-Path $script:workRoot 'fixtures'
    $src = Join-Path $fx 'plainA'; $d = Join-Path $src 'DIRA'; New-Item -ItemType Directory -Path $d -Force | Out-Null
    Write-Utf8 (Join-Path $d 'a.txt') "a`n"; Write-Utf8 (Join-Path $d 'a2.txt') "a2`n"
    $srcB = Join-Path $fx 'plainB'; $dB = Join-Path $srcB 'DIRB'; New-Item -ItemType Directory -Path $dB -Force | Out-Null
    Write-Utf8 (Join-Path $dB 'b.txt') "b`n"
    $srcS = Join-Path $fx 'singleFolder'; $dS = Join-Path $srcS 'pack'; New-Item -ItemType Directory -Path $dS -Force | Out-Null
    Write-Utf8 (Join-Path $dS 'only.txt') "only`n"
    $encSrc = Join-Path $fx 'encSrc'; $dE = Join-Path $encSrc 'ENCDIR'; New-Item -ItemType Directory -Path $dE -Force | Out-Null
    Write-Utf8 (Join-Path $dE 'enc-visible-51.txt') "enc-visible`n"; Write-Utf8 (Join-Path $dE 'enc-other-51.txt') "enc-other`n"
    $seven = Join-Path $Package '7-zip\7z.exe'
    function ZipFolder([string]$archive, [string]$cwd, [string[]]$items, [string[]]$extra = @()) {
        Push-Location $cwd
        try { & $seven a -tzip @extra $archive @items | Out-Null; if ($LASTEXITCODE -ne 0) { throw "7z zip failed $archive" } } finally { Pop-Location }
    }
    ZipFolder (Join-Path $fx 'plainA.zip') $src @('DIRA')
    ZipFolder (Join-Path $fx 'plainB.zip') $srcB @('DIRB')
    ZipFolder (Join-Path $fx 'singleFolder.zip') $srcS @('pack')
    Push-Location $encSrc
    try { & $seven a -t7z -mhe=on ('-p' + $script:archivePassword) (Join-Path $fx 'enc.7z') 'ENCDIR' | Out-Null; if ($LASTEXITCODE -ne 0) { throw '7z enc failed' } } finally { Pop-Location }
    # nested probe fixture: nestedLimit.zip -> pack/one.zip -> twoA.zip + twoB.zip -> deepA.txt / deepB.txt
    $n1 = Join-Path $fx 'n1'; New-Item -ItemType Directory -Path $n1 -Force | Out-Null; Write-Utf8 (Join-Path $n1 'deepA.txt') "deepA`n"
    $n2 = Join-Path $fx 'n2'; New-Item -ItemType Directory -Path $n2 -Force | Out-Null; Write-Utf8 (Join-Path $n2 'deepB.txt') "deepB`n"
    ZipFolder (Join-Path $fx 'twoA.zip') $n1 @('deepA.txt')
    ZipFolder (Join-Path $fx 'twoB.zip') $n2 @('deepB.txt')
    $nOne = Join-Path $fx 'n3'; New-Item -ItemType Directory -Path $nOne -Force | Out-Null
    Copy-Item (Join-Path $fx 'twoA.zip') $nOne -Force; Copy-Item (Join-Path $fx 'twoB.zip') $nOne -Force
    ZipFolder (Join-Path $fx 'one.zip') $nOne @('twoA.zip', 'twoB.zip')
    $nOuter = Join-Path $fx 'n4'; $nPack = Join-Path $nOuter 'pack'; New-Item -ItemType Directory -Path $nPack -Force | Out-Null
    Copy-Item (Join-Path $fx 'one.zip') $nPack -Force
    ZipFolder (Join-Path $fx 'nestedLimit.zip') $nOuter @('pack')
    return $fx
}
function Write-WorkspaceIni([string]$ws, [string]$vaultFile, [hashtable]$extra = @{}) {
    $settings = [ordered]@{
        zipDir = (Join-Path $ws '7-zip'); nesting = '1'; nestingMuilt = '1'; partSkip = '1'; autoUpdate = '0'; resultNotify = '0'
        openFolderAfter = '0'; cmdLog = '0'; logLevel = '0'; appearance = 'light'; embeddedAuto = '1'
        previewCache = '1'; previewCacheMaxFiles = '200'; previewCacheMaxMB = '200'; previewCacheMaxDays = '30'
        previewAutoProbe = '1'; previewMaxNested = '30'; previewMaxProbeCandidates = '60'; previewMaxEmbeddedProbes = '12'
        previewMaxProbeMB = '10240'; previewPageSize = '250'; previewMaxTreeCacheNodes = '4000'
        winrarFallback = '0'; bsdtarFallback = '1'; bsdtarExe = (Join-Path $ws 'tar.exe'); icon = (Join-Path $ws 'ico.ico')
        extractToSameNameFolder = '0'; language = 'zh-CN'; delSource = '0'
    }
    foreach ($k in $extra.Keys) { $settings[$k] = [string]$extra[$k] }
    $lines = @('[set]')
    foreach ($k in $settings.Keys) { $lines += ($k + '=' + $settings[$k]) }
    $lines += @('[menu]', 'unZipName=智能解压', '[renameExt]', '[ext]', '1=zip', '2=rar', '3=7z', '4=001', '5=cab', '6=bz2', '7=gz', '8=gzip', '9=tar',
        '[extExp]', '1=^\d+$', '2=zi', '3=7', '4=z', '[unZipCheckError]', '1=Wrong password<--->1', '[unZipCheckSuccess]', '1=Everything is Ok<--->1')
    $text = ($lines -join "`r`n") + "`r`n"
    if ($vaultFile) { $text += "`r`n" + [IO.File]::ReadAllText($vaultFile, [Text.Encoding]::UTF8) }
    Write-Utf8 (Join-Path $ws 'SmartZip.ini') $text
}
function New-AuditWorkspace([string]$name, [string]$vaultFile, [hashtable]$extra = @{}) {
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
    Write-WorkspaceIni $ws $vaultFile $extra
    $env:LOCALAPPDATA = Join-Path $ws 'AppData'
    $env:TEMP = Join-Path $ws 'Temp'; $env:TMP = $env:TEMP
    return $ws
}

$script:workRoot = Join-Path (Split-Path -Parent $OutDir) 'work'
if (Test-Path -LiteralPath $script:workRoot) { Remove-Item -LiteralPath $script:workRoot -Recurse -Force -ErrorAction SilentlyContinue }
New-Item -ItemType Directory -Path $script:workRoot -Force | Out-Null
function Select-ArchiveIndex($window, [string]$name, [int]$index) {
    $combo = Find-Combo $window $name
    if (!$combo) { return $false }
    $hwnd = [IntPtr]$window.Current.NativeWindowHandle
    for ($attempt = 0; $attempt -lt 3; $attempt++) {
        try {
            [void][Em51]::SetForegroundWindow($hwnd)
            $combo.SetFocus()
            Start-Sleep -Milliseconds 120
            try { $combo.GetCurrentPattern($expandPattern).Expand(); Start-Sleep -Milliseconds 150 } catch { }
            [Windows.Forms.SendKeys]::SendWait('{HOME}')
            for ($i = 0; $i -lt $index; $i++) { [Windows.Forms.SendKeys]::SendWait('{DOWN}') }
            [Windows.Forms.SendKeys]::SendWait('{ENTER}')
            Start-Sleep -Milliseconds 500
            $sel = $combo.GetCurrentPattern([Windows.Automation.SelectionPattern]::Pattern).Current.GetSelection()
            if ($sel -and $sel.Length -gt 0 -and [string]$sel[0].Current.Name -like 'plainB.zip*') { return $true }
            if ($sel -and $sel.Length -gt 0 -and [string]$sel[0].Current.Name -like '*plainB*') { return $true }
        } catch { }
        Start-Sleep -Milliseconds 300
    }
    return $false
}

$archivePassword = 'AuditPass51!'
$master = 'AuditMaster51!'
$newMaster = 'AuditNewMaster51!'
$secretToken = 'AUDIT_R2_TOKEN_51.txt'
$vaultFiles = New-Object System.Collections.Generic.List[string]
$workspaces = New-Object System.Collections.Generic.List[string]
try {
    $fx = New-FixtureDirs
    $vaultAsk = Join-Path $fx 'vault-ask.section'
    $vaultRestart = Join-Path $fx 'vault-restart.section'
    $vaultRotated = Join-Path $fx 'vault-rotated.section'
    $vaultPlain = Join-Path $fx 'vault-plain.section'
    $vaultFiles.Add($vaultAsk); $vaultFiles.Add($vaultRestart); $vaultFiles.Add($vaultRotated)
    foreach ($spec in @(@($vaultAsk, $master, 'ask'), @($vaultRestart, $master, 'restart'), @($vaultRotated, $newMaster, 'ask'))) {
        $mk = Invoke-Ahk @('make-vault', $spec[0], $spec[1], $spec[2], $archivePassword)
        if ($mk.Code -ne 0) { throw ('make-vault failed: ' + $mk.Out + $mk.Err) }
    }
    Write-Utf8 $vaultPlain ("[password]`r`n1=$archivePassword`r`n[passwordSort]`r`n1=1`r`n[temp]`r`nlastPass=$archivePassword`r`n")

    # ---------- A: single wrapper folder + single file projected structure vs actual extraction ----------
    try {
        $wsA = New-AuditWorkspace 'singlefolder' '' @{ previewAutoProbe = '0'; extractToSameNameFolder = '0' }
        $workspaces.Add($wsA)
        $zipA = Join-Path $wsA 'singleFolder.zip'; Copy-Item (Join-Path $fx 'singleFolder.zip') $zipA -Force
        $actualZip = Join-Path $wsA 'singleFolderActual.zip'; Copy-Item (Join-Path $fx 'singleFolder.zip') $actualZip -Force
        $outActual = Join-Path $wsA 'outActual'; New-Item -ItemType Directory -Path $outActual -Force | Out-Null
        $res = Join-Path $wsA 'x.json'
        $xr = Invoke-Exe (Join-Path $wsA 'SmartZip.exe') @('x', '--notify=off', '--open-folder=off', '--mojibake=off', '--layout=smart', ('--output=' + $outActual), ('--result=' + $res), $actualZip) $wsA 60000
        $actualTop = @(Get-TopNames $outActual)
        $h = Start-Preview $wsA @($zipA)
        $null = Wait-Until { $names = @(Get-TreeNames (Get-Window (Get-PreviewWindow))); return ($names.Count -gt 0 -and -not ($names -match '正在读取')) } 20
        Start-Sleep -Milliseconds 700
        $treeRoot = @(Get-TreeNames (Get-Window (Get-PreviewWindow)) | Sort-Object)
        $viewSel = Get-ComboSelected (Get-Window (Get-PreviewWindow)) '目录视图'
        Save-WindowShot (Get-PreviewWindow) 'audit-A-singlefolder-preview' | Out-Null
        $okA = (($actualTop -join '|') -eq ($treeRoot -join '|'))
        Report 'ui_single_wrapper_folder_tree_matches_actual_extraction' $okA ("exit=$($xr.Code) actualTop=[" + ($actualTop -join ',') + "] view=[$viewSel] previewRoot=[" + ($treeRoot -join ',') + "]")
        Close-PreviewWindow
        # --- with extractToSameNameFolder=1 ---
        $wsA2 = New-AuditWorkspace 'singlefolder-wrap' '' @{ previewAutoProbe = '0'; extractToSameNameFolder = '1' }
        $workspaces.Add($wsA2)
        $zipA2 = Join-Path $wsA2 'singleFolder.zip'; Copy-Item (Join-Path $fx 'singleFolder.zip') $zipA2 -Force
        $outActual2 = Join-Path $wsA2 'outActual2'; New-Item -ItemType Directory -Path $outActual2 -Force | Out-Null
        $res2 = Join-Path $wsA2 'x.json'
        $xr2 = Invoke-Exe (Join-Path $wsA2 'SmartZip.exe') @('x', '--notify=off', '--open-folder=off', '--mojibake=off', ('--output=' + $outActual2), ('--result=' + $res2), $zipA2) $wsA2 60000
        $actualTop2 = @(Get-TopNames $outActual2)
        $actualChild2 = @()
        if ($actualTop2.Count -eq 1 -and $actualTop2[0].EndsWith('\')) { $actualChild2 = @(Get-TopNames (Join-Path $outActual2 $actualTop2[0].TrimEnd('\'))) }
        $h = Start-Preview $wsA2 @($zipA2)
        $null = Wait-Until { $names = @(Get-TreeNames (Get-Window (Get-PreviewWindow))); return ($names.Count -gt 0 -and -not ($names -match '正在读取')) } 20
        Start-Sleep -Milliseconds 700
        $wA2 = Get-Window (Get-PreviewWindow)
        $treeRoot2 = @(Get-TreeNames $wA2 | Sort-Object)
        $topItem = @($wA2.FindAll($types::Descendants, [Windows.Automation.PropertyCondition]::new($uia::ControlTypeProperty, [Windows.Automation.ControlType]::TreeItem)) | Where-Object { [string]$_.Current.Name -match '^singleFolder' }) | Select-Object -First 1
        if ($topItem) { try { $topItem.GetCurrentPattern($expandPattern).Expand(); Start-Sleep -Milliseconds 500 } catch { } }
        $treeAll2 = @(Get-TreeNames $wA2)
        Save-WindowShot (Get-PreviewWindow) 'audit-A-singlefolder-wrap-preview' | Out-Null
        $okA2 = (($actualTop2 -join '|') -eq ($treeRoot2 -join '|')) -and (@($actualChild2 | Where-Object { $treeAll2 -contains $_ }).Count -eq $actualChild2.Count)
        Report 'ui_single_wrapper_folder_tree_matches_actual_extraction_wrap_on' $okA2 ("exit=$($xr2.Code) actualTop=[" + ($actualTop2 -join ',') + "] actualChild=[" + ($actualChild2 -join ',') + "] previewAll=[" + ($treeAll2 -join ',') + "]")
        Close-PreviewWindow
    } catch { Report 'ui_single_wrapper_folder_tree_matches_actual_extraction' $false $_.Exception.Message }

    # ---------- B: view 3 across archives after manual view choice ----------
    try {
        $wsB = New-AuditWorkspace 'switchview' '' @{ previewAutoProbe = '0' }
        $workspaces.Add($wsB)
        $zipA = Join-Path $wsB 'plainA.zip'; Copy-Item (Join-Path $fx 'plainA.zip') $zipA -Force
        $zipB = Join-Path $wsB 'plainB.zip'; Copy-Item (Join-Path $fx 'plainB.zip') $zipB -Force
        $outB = Join-Path $wsB 'out'; New-Item -ItemType Directory -Path $outB -Force | Out-Null
        $resB = Join-Path $wsB 'x.json'
        $xr = Invoke-Exe (Join-Path $wsB 'SmartZip.exe') @('x', '--notify=off', '--open-folder=off', '--mojibake=off', '--layout=direct', ('--output=' + $outB), ('--result=' + $resB), $zipA) $wsB 60000
        $h = Start-Preview $wsB @($zipA, $zipB)
        $null = Wait-Until { $names = @(Get-TreeNames (Get-Window (Get-PreviewWindow))); return ($names.Count -gt 0 -and -not ($names -match '正在读取')) } 20
        Start-Sleep -Milliseconds 800
        $w = Get-Window (Get-PreviewWindow)
        $viewA = Get-ComboSelected $w '目录视图'
        $treeA = @(Get-TreeNames $w)
        $extractBtn = Find-Button $w '智能解压'
        $extractEnabledInResult = if ($extractBtn) { $extractBtn.Current.IsEnabled } else { $false }
        $selectAllBtn = Find-Button $w '全选'
        $selectAllEnabled = if ($selectAllBtn) { $selectAllBtn.Current.IsEnabled } else { $false }
        Save-WindowShot (Get-PreviewWindow) 'audit-B-view3-archiveA' | Out-Null
        # manually switch view to 1 then back to 3 so userChoseView becomes true
        $sel1 = Select-ComboItem $w '目录视图' '预计解压结构'
        Start-Sleep -Milliseconds 600
        $sel2 = Select-ComboItem $w '目录视图' '上次实际结果'
        Start-Sleep -Milliseconds 600
        # switch archive to B (no result cache) by keyboard selection (second item)
        $selArch = Select-ArchiveIndex $w '压缩包' 1
        $null = Wait-Until {
            $w2 = Get-Window (Get-PreviewWindow)
            $archSel = Get-ComboSelected $w2 '压缩包'
            $nm = @(Get-TreeNames $w2)
            return ($archSel -like '*plainB.zip*') -and ($nm.Count -gt 0) -and (-not ($nm -match '正在读取'))
        } 15
        Start-Sleep -Milliseconds 700
        $w = Get-Window (Get-PreviewWindow)
        Start-Sleep -Milliseconds 1200
        $viewB = Get-ComboSelected $w '目录视图'
        $treeB = @(Get-TreeNames $w)
        $textsB = @(Get-Texts $w) -join "`n"
        $extractBtnB = Find-Button $w '智能解压'
        $extractEnabledB = if ($extractBtnB) { $extractBtnB.Current.IsEnabled } else { $false }
        Save-WindowShot (Get-PreviewWindow) 'audit-B-after-switch-B' | Out-Null
        $viewsOk = ($viewA -eq '上次实际结果') -and ($sel1 -and $sel2) -and ($viewB -eq '预计解压结构') -and (@($treeB | Where-Object { [string]$_ -match 'b\.txt' }).Count -gt 0) -and $extractEnabledB
        Report 'ui_archive_switch_after_manual_view_falls_back_to_live_structure' $viewsOk ("archA_view=[$viewA] treeA=[" + ($treeA -join ',') + "] extractEnabledInResult=$extractEnabledInResult selectAllEnabledInResult=$selectAllEnabled switch1=$sel1 switch2=$sel2 archiveSwitchB=$selArch viewB=[$viewB] treeB=[" + ($treeB -join ',') + "] extractEnabledB=$extractEnabledB placeholder=" + ($textsB -match '暂无上次实际解压记录'))
        Close-PreviewWindow
    } catch { Report 'ui_archive_switch_after_manual_view_falls_back_to_live_structure' $false $_.Exception.Message }

    # ---------- C: 预览内层 disabled in 包内目录 view ----------
    try {
        $wsC = New-AuditWorkspace 'innerview' '' @{ previewAutoProbe = '0'; nesting = '1'; nestingMuilt = '1' }
        $workspaces.Add($wsC)
        $zipC = Join-Path $wsC 'nestedLimit.zip'; Copy-Item (Join-Path $fx 'nestedLimit.zip') $zipC -Force
        $h = Start-Preview $wsC @($zipC)
        $null = Wait-Until { $names = @(Get-TreeNames (Get-Window (Get-PreviewWindow))); return ($names.Count -gt 0 -and -not ($names -match '正在读取')) } 20
        Start-Sleep -Milliseconds 700
        $w = Get-Window (Get-PreviewWindow)
        $tree1 = @(Get-TreeNames $w)
        # select the archive node one.zip in view 1 (预计结构) - flatten bug may show one.zip at root
        $oneNode = @($w.FindAll($types::Descendants, [Windows.Automation.PropertyCondition]::new($uia::ControlTypeProperty, [Windows.Automation.ControlType]::TreeItem)) | Where-Object { [string]$_.Current.Name -match 'one\.zip' }) | Select-Object -First 1
        $previewInnerView1 = $false
        if ($oneNode) { $oneNode.GetCurrentPattern($selectionPattern).Select(); Start-Sleep -Milliseconds 500; $btn = Find-Button $w '预览内层'; $previewInnerView1 = if ($btn) { $btn.Current.IsEnabled } else { $false } }
        # switch to view 2 包内目录
        $sw = Select-ComboItem $w '目录视图' '包内目录'
        Start-Sleep -Milliseconds 900
        $w = Get-Window (Get-PreviewWindow)
        $tree2 = @(Get-TreeNames $w)
        # expand pack folder if collapsed
        $packNode = @($w.FindAll($types::Descendants, [Windows.Automation.PropertyCondition]::new($uia::ControlTypeProperty, [Windows.Automation.ControlType]::TreeItem)) | Where-Object { [string]$_.Current.Name -match '^pack' }) | Select-Object -First 1
        if ($packNode) { try { $packNode.GetCurrentPattern($expandPattern).Expand(); Start-Sleep -Milliseconds 500 } catch { } }
        $oneNode2 = @($w.FindAll($types::Descendants, [Windows.Automation.PropertyCondition]::new($uia::ControlTypeProperty, [Windows.Automation.ControlType]::TreeItem)) | Where-Object { [string]$_.Current.Name -match 'one\.zip' }) | Select-Object -First 1
        $previewInnerView2 = $false; $fileStatus2 = ''
        if ($oneNode2) {
            $oneNode2.GetCurrentPattern($selectionPattern).Select()
            Start-Sleep -Milliseconds 500
            $btn2 = Find-Button $w '预览内层'
            $previewInnerView2 = if ($btn2) { $btn2.Current.IsEnabled } else { $false }
            $texts2 = @(Get-Texts $w) -join "`n"
            $fileStatus2 = if ($texts2 -match '已选择：[^\n]*') { $Matches[0] } else { '' }
        }
        Save-WindowShot (Get-PreviewWindow) 'audit-C-inner-view2' | Out-Null
        Report 'ui_preview_inner_enabled_in_archive_view' ($previewInnerView2 -and $previewInnerView1) ("view1Tree=[" + ($tree1 -join ',') + "] view1PreviewInner=$previewInnerView1 switchedView2=$sw view2Tree=[" + ($tree2 -join ',') + "] foundInnerInView2=$([bool]$oneNode2) view2PreviewInner=$previewInnerView2 fileStatus=[$fileStatus2]")
        Close-PreviewWindow
    } catch { Report 'ui_preview_inner_enabled_in_archive_view' $false $_.Exception.Message }

    # ---------- D: partial tree cache reused after previewMaxNested change ----------
    try {
        $wsD = New-AuditWorkspace 'nestedcache' '' @{ previewMaxNested = '1'; previewAutoProbe = '1'; nesting = '1'; nestingMuilt = '1'; embeddedAuto = '1' }
        $workspaces.Add($wsD)
        $zipD = Join-Path $wsD 'nestedLimit.zip'; Copy-Item (Join-Path $fx 'nestedLimit.zip') $zipD -Force
        $h = Start-Preview $wsD @($zipD)
        $cacheFiles = @()
        $null = Wait-Until { $cacheFiles = @(Get-CacheFiles $wsD); $t2 = @($cacheFiles | Where-Object { ([IO.File]::ReadAllText($_.FullName, [Text.Encoding]::UTF8)) -like 't2*' }); return ($t2.Count -gt 0 -and $t2[0].Length -gt 60) } 30
        Start-Sleep -Milliseconds 1200
        $cacheFiles = @(Get-CacheFiles $wsD)
        $t2 = @($cacheFiles | Where-Object { ([IO.File]::ReadAllText($_.FullName, [Text.Encoding]::UTF8)) -like 't2*' } | Select-Object -First 1)
        $t2Text1 = if ($t2) { [IO.File]::ReadAllText($t2.FullName, [Text.Encoding]::UTF8) } else { '' }
        $t2Name = if ($t2) { $t2.Name } else { '' }
        $mt1 = if ($t2) { $t2.LastWriteTimeUtc.Ticks } else { 0 }
        $nNodes1 = ([regex]::Matches($t2Text1, '(?m)^N\t')).Count
        $treeD1 = @(Get-TreeNames (Get-Window (Get-PreviewWindow)))
        $hasDeep1 = @($treeD1 | Where-Object { [string]$_ -match 'deep[AB]\.txt' }).Count -gt 0
        $hdrHasLimits = $t2Text1 -match 'maxNested|previewMaxNested|previewMaxProbe|previewMaxEmbedded|previewMaxTree|previewAutoProbe'
        Save-WindowShot (Get-PreviewWindow) 'audit-D-limit1' | Out-Null
        Close-PreviewWindow
        # change setting to 30 and reopen
        $iniPath = Join-Path $wsD 'SmartZip.ini'
        $iniText = [IO.File]::ReadAllText($iniPath, [Text.Encoding]::UTF8)
        $iniText = $iniText -replace 'previewMaxNested=1', 'previewMaxNested=30'
        Write-Utf8 $iniPath $iniText
        $h = Start-Preview $wsD @($zipD)
        $null = Wait-Until { $texts = @(Get-Texts (Get-Window (Get-PreviewWindow))) -join "`n"; return ($texts -match '来自预览缓存' -or $texts -match '未发现内藏') } 15
        Start-Sleep -Milliseconds 1500
        $treeD2 = @(Get-TreeNames (Get-Window (Get-PreviewWindow)))
        $textsD2 = @(Get-Texts (Get-Window (Get-PreviewWindow))) -join "`n"
        $t2After = @(Get-CacheFiles $wsD | Where-Object { ([IO.File]::ReadAllText($_.FullName, [Text.Encoding]::UTF8)) -like 't2*' } | Select-Object -First 1)
        $mt2 = if ($t2After) { $t2After.LastWriteTimeUtc.Ticks } else { 0 }
        $t2Text2 = if ($t2After) { [IO.File]::ReadAllText($t2After.FullName, [Text.Encoding]::UTF8) } else { '' }
        $hasDeep2 = @($treeD2 | Where-Object { [string]$_ -match 'deep[AB]\.txt' }).Count -gt 0
        $cachedNotice2 = $textsD2 -match '来自预览缓存'
        Save-WindowShot (Get-PreviewWindow) 'audit-D-after-limit30' | Out-Null
        $expectedOk = $hasDeep2 -and (([regex]::Matches($t2Text2, '(?m)^N\t')).Count -ge 3)
        Report 'ui_tree_cache_invalidates_on_probe_limit_change_and_skips_partial' $expectedOk ("t2=$t2Name nNodesLimit1=$nNodes1 headerHasLimitFields=$hdrHasLimits tree1HasDeep=$hasDeep1 tree1=[" + ($treeD1 -join ',') + "] cacheMtimeUnchangedAfterLimit30=$($mt1 -eq $mt2) cachedNotice=$cachedNotice2 tree2HasDeep=$hasDeep2 tree2=[" + ($treeD2 -join ',') + "]")
        Close-PreviewWindow
    } catch { Report 'ui_tree_cache_invalidates_on_probe_limit_change_and_skips_partial' $false $_.Exception.Message }

    # ---------- E: r2 cache unlock cancel on encrypted archive -> duplicate vault unlock prompt ----------
    try {
        $wsE = New-AuditWorkspace 'dupUnlock' $vaultAsk @{ previewAutoProbe = '1' }
        $workspaces.Add($wsE)
        $zipE = Join-Path $wsE 'enc.7z'; Copy-Item (Join-Path $fx 'enc.7z') $zipE -Force
        $cacheE = Write-ResultCacheFor $wsE $zipE $master 'ask' $secretToken $vaultAsk
        $h = Start-Preview $wsE @($zipE)
        $dlg1 = Find-DialogByTitle 'SmartZip - 解锁密码库' 30
        $firstSeen = [bool]$dlg1; $firstDesc = ''; $secondSeen = $false; $secondDesc = ''; $thirdTitle = ''
        if ($dlg1) {
            $firstDesc = (@(Get-Texts $dlg1) -join ' ')
            Save-WindowShot (Get-PreviewWindow) 'audit-E-first-unlock-prompt' | Out-Null
            Click-Button $dlg1 '取消' | Out-Null
            # poll for a second unlock dialog (same title, different description)
            $until = (Get-Date).AddSeconds(12)
            do {
                Start-Sleep -Milliseconds 250
                $d = Find-DialogByTitle 'SmartZip - 解锁密码库' 0
                if ($d) { $secondSeen = $true; $secondDesc = (@(Get-Texts $d) -join ' '); break }
                $pm = Find-DialogByTitle 'SmartZip - 输入压缩包密码' 0
                if ($pm) { $thirdTitle = 'manual-archive-password'; break }
            } while ((Get-Date) -lt $until)
            if ($secondSeen) {
                $d2 = Find-DialogByTitle 'SmartZip - 解锁密码库' 0
                Save-WindowShot (Get-PreviewWindow) 'audit-E-second-unlock-prompt' | Out-Null
                Close-Dialog $d2
                Start-Sleep -Milliseconds 500
            }
            # observe manual password dialog after cancelling vault prompts
            $pm2 = Find-DialogByTitle 'SmartZip - 输入压缩包密码' 10
            if ($pm2) { $thirdTitle = 'manual-archive-password'; Save-WindowShot (Get-PreviewWindow) 'audit-E-manual-archive-password' | Out-Null; Close-Dialog $pm2 }
            Start-Sleep -Milliseconds 800
            $wE = Get-Window (Get-PreviewWindow)
            $textsE = @(Get-Texts $wE) -join "`n"
            $noLeak = -not ($textsE.Contains($secretToken)) -and (@(Get-TreeNames $wE | Where-Object { [string]$_ -match [regex]::Escape($secretToken) }).Count -eq 0)
            $noticeOk = $textsE -match '上次实际结果已加密保存'
            $okE = $firstSeen -and (-not $secondSeen) -and $noLeak -and $noticeOk
            Report 'ui_cancel_cache_unlock_does_not_reprompt_same_vault' $okE ("firstSeen=$firstSeen secondSeen=$secondSeen secondDesc=[$secondDesc] nextDialog=[$thirdTitle] noLeak=$noLeak notice=$noticeOk")
        } else {
            Report 'ui_cancel_cache_unlock_does_not_reprompt_same_vault' $false 'no first unlock dialog'
        }
        Close-PreviewWindow
    } catch { Report 'ui_cancel_cache_unlock_does_not_reprompt_same_vault' $false $_.Exception.Message }

    # ---------- F: r2 cache after master password rotation (plain source) ----------
    try {
        $wsF = New-AuditWorkspace 'rotation' $vaultRotated @{ previewAutoProbe = '0' }
        $workspaces.Add($wsF)
        $zipF = Join-Path $wsF 'plainA.zip'; Copy-Item (Join-Path $fx 'plainA.zip') $zipF -Force
        # seal r2 with OLD vault (master) -> then workspace uses rotated vault (newMaster)
        $cacheF = Write-ResultCacheFor $wsF $zipF $master 'ask' $secretToken $vaultAsk
        $h = Start-Preview $wsF @($zipF)
        $dlg1 = Find-DialogByTitle 'SmartZip - 解锁密码库' 30
        $flow = @()
        $wrongRejected = $false; $oldAccepted = $false; $tokenShown = $false
        if ($dlg1) {
            $flow += 'prompt1:cache-unlock'
            Set-DialogPassword $dlg1 $newMaster
            Start-Sleep -Milliseconds 150
            Click-Button $dlg1 '确定' | Out-Null
            $until = (Get-Date).AddSeconds(20); $dlg2 = $null
            do {
                Start-Sleep -Milliseconds 250
                $d = Find-DialogByTitle 'SmartZip - 解锁密码库' 0
                if ($d) { $t = (@(Get-Texts $d) -join ' '); if ($t -match '解锁密码不正确') { $dlg2 = $d; break } }
            } while ((Get-Date) -lt $until)
            if ($dlg2) {
                $wrongRejected = $true
                $flow += 'prompt2:wrong-current-master'
                Save-WindowShot (Get-PreviewWindow) 'audit-F-current-master-rejected' | Out-Null
                Set-DialogPassword $dlg2 $master
                Start-Sleep -Milliseconds 150
                Click-Button $dlg2 '确定' | Out-Null
                $names = @()
                $tokenShown = Wait-Until {
                    $wF = Get-Window (Get-PreviewWindow)
                    $names = @(Get-TreeNames $wF)
                    return (@($names | Where-Object { [string]$_ -match [regex]::Escape($secretToken) }).Count -gt 0)
                } 12
                Save-WindowShot (Get-PreviewWindow) 'audit-F-old-master-decrypted' | Out-Null
                $oldAccepted = [bool]$tokenShown
            }
        }
        Report 'ui_rotated_vault_current_master_works_for_old_r2' ($wrongRejected -and $oldAccepted -and (-not ($flow -contains 'prompt2:wrong-current-master'))) ("wrongRejected=$wrongRejected oldMasterDecrypted=$oldAccepted flow=[" + ($flow -join ';') + "] tokenShown=$tokenShown (expected: current new master decrypts old r2 or cache invalidated)")
        Close-PreviewWindow
    } catch { Report 'ui_rotated_vault_current_master_works_for_old_r2' $false $_.Exception.Message }

    # ---------- G: r2 cache when protection is now off ----------
    try {
        $wsG = New-AuditWorkspace 'unprotected-r2' $vaultPlain @{ previewAutoProbe = '0' }
        $workspaces.Add($wsG)
        $zipG = Join-Path $wsG 'plainB.zip'; Copy-Item (Join-Path $fx 'plainB.zip') $zipG -Force
        $cacheG = Write-ResultCacheFor $wsG $zipG $master 'ask' $secretToken $vaultAsk
        $h = Start-Preview $wsG @($zipG)
        $null = Wait-Until { $names = @(Get-TreeNames (Get-Window (Get-PreviewWindow))); return ($names.Count -gt 0 -and -not ($names -match '正在读取')) } 20
        Start-Sleep -Milliseconds 1000
        $wG = Get-Window (Get-PreviewWindow)
        $textsG = @(Get-Texts $wG) -join "`n"
        $namesG = @(Get-TreeNames $wG)
        $noticeG = $textsG -match '密码库保护未开启' -or $textsG -match '无法解密'
        $noTokenG = -not ($textsG.Contains($secretToken)) -and (@($namesG | Where-Object { [string]$_ -match [regex]::Escape($secretToken) }).Count -eq 0)
        $liveG = $textsG -match '不是上次实际解压结果'
        Save-WindowShot (Get-PreviewWindow) 'audit-G-protection-off-r2' | Out-Null
        Report 'ui_r2_cache_with_protection_off_shows_locked_notice' ($noticeG -and $noTokenG -and $liveG) ("notice=$noticeG noLeak=$noTokenG liveNote=$liveG tree=[" + ($namesG -join ',') + "]")
        Close-PreviewWindow
    } catch { Report 'ui_r2_cache_with_protection_off_shows_locked_notice' $false $_.Exception.Message }

    # ---------- H: English UI localization completeness (preview window) ----------
    try {
        $wsH = New-AuditWorkspace 'english' '' @{ previewAutoProbe = '0'; language = 'en'; appearance = 'light' }
        $workspaces.Add($wsH)
        $zipH = Join-Path $wsH 'nestedLimit.zip'; Copy-Item (Join-Path $fx 'nestedLimit.zip') $zipH -Force
        $h = Start-Preview $wsH @($zipH)
        $null = Wait-Until { $names = @(Get-TreeNames (Get-Window (Get-PreviewWindow))); return ($names.Count -gt 0 -and -not ($names -match 'Reading')) } 20
        Start-Sleep -Milliseconds 2000
        $uiStrings = @(Get-AllUiStrings)
        $cjk = @($uiStrings | Where-Object { $_ -match '[\u4e00-\u9fff]' })
        # filter strings that are legitimately in Chinese (none in English mode)
        Save-WindowShot (Get-PreviewWindow) 'audit-H-english-preview' | Out-Null
        Report 'ui_english_preview_has_no_untranslated_chinese' ($cjk.Count -eq 0) ("cjkCount=$($cjk.Count) samples=[" + (($cjk | Select-Object -First 12) -join ' | ') + "]")
        Close-PreviewWindow
    } catch { Report 'ui_english_preview_has_no_untranslated_chinese' $false $_.Exception.Message }

    # ---------- I: watcher auto-extract '.解压中' result cache unreachable from preview ----------
    try {
        $wsI = New-AuditWorkspace 'watcher' '' @{ previewAutoProbe = '0'; watchEnabled = '1'; watchAuto = '1'; watchSilent = '1'
            watchNotifyStartup = '0'; watchNotifyExtractStart = '0'; watchNotifyExtractDone = '0'; watchInterval = '3600'; watchStable = '1'
            watchRecursive = '0'; watchInProgressMark = '1'; watchShowChain = '0' }
        $workspaces.Add($wsI)
        $watchDir = Join-Path $wsI 'downloads'; New-Item -ItemType Directory -Path $watchDir -Force | Out-Null
        $iniPath = Join-Path $wsI 'SmartZip.ini'
        $iniText = [IO.File]::ReadAllText($iniPath, [Text.Encoding]::UTF8)
        $iniText += "`r`n[watchDirs]`r`n1=$watchDir`r`n"
        Write-Utf8 $iniPath $iniText
        $env:SMARTZIP_WATCH_TEST_SILENCE = '1'
        $wp = Start-Process -FilePath (Join-Path $wsI 'SmartZip.exe') -ArgumentList '--watch' -WorkingDirectory $wsI -PassThru -WindowStyle Hidden
        Start-Sleep -Milliseconds 1500
        Copy-Item (Join-Path $fx 'plainA.zip') (Join-Path $watchDir 'watchA.zip') -Force
        $extractedOk = Wait-Until { return (Test-Path -LiteralPath (Join-Path $watchDir 'DIRA\a.txt')) } 40
        Start-Sleep -Milliseconds 1500
        try { if (!$wp.HasExited) { $wp.Kill(); $wp.WaitForExit(3000) | Out-Null } } catch { }
        $cachesI = @(Get-CacheFiles $wsI)
        $cachePathsI = @(); $markedBody = $false
        foreach ($c in $cachesI) {
            $txt = [IO.File]::ReadAllText($c.FullName, [Text.Encoding]::UTF8)
            $pl = @(($txt -split "`r?`n") | Where-Object { $_ -match '^path=' } | Select-Object -First 1)
            $cachePathsI += $pl
            if ($txt -match '\.解压中') { $markedBody = $true }
        }
        $h = Start-Preview $wsI @((Join-Path $watchDir 'watchA.zip'))
        $null = Wait-Until { $names = @(Get-TreeNames (Get-Window (Get-PreviewWindow))); return ($names.Count -gt 0 -and -not ($names -match '正在读取')) } 25
        Start-Sleep -Milliseconds 1200
        $wI = Get-Window (Get-PreviewWindow)
        $viewI = Get-ComboSelected $wI '目录视图'
        $textsI = @(Get-Texts $wI) -join "`n"
        $liveI = $textsI -match '不是上次实际解压结果'
        $treeI = @(Get-TreeNames $wI)
        Save-WindowShot (Get-PreviewWindow) 'audit-I-watcher-preview' | Out-Null
        $okI = $extractedOk -and ($cachesI.Count -eq 1) -and $markedBody -and ($viewI -eq '上次实际结果') -and (-not $liveI)
        Report 'ui_watcher_extract_result_cache_reachable_from_preview' $okI ("extracted=$extractedOk cacheCount=$($cachesI.Count) bodyHasInProgressSuffix=$markedBody view=[$viewI] liveNote=$liveI cachePathField=[" + ($cachePathsI -join ';') + "] tree=[" + ($treeI -join ',') + "]")
        Close-PreviewWindow
    } catch {
        try { if ($wp -and !$wp.HasExited) { $wp.Kill() } } catch { }
        Report 'ui_watcher_extract_result_cache_reachable_from_preview' $false $_.Exception.Message
    }

    # ---------- J: multi-volume stale preview cache after second volume changes ----------
    try {
        $wsJ = New-AuditWorkspace 'splitcache' '' @{ previewAutoProbe = '1'; partSkip = '0' }
        $workspaces.Add($wsJ)
        $srcJ = Join-Path $wsJ 'src'; New-Item -ItemType Directory -Path $srcJ -Force | Out-Null
        $bytesJ = New-Object byte[] 200000; (New-Object Random 77).NextBytes($bytesJ)
        [IO.File]::WriteAllBytes((Join-Path $srcJ 'payload.bin'), $bytesJ)
        $sevenJ = Join-Path $wsJ '7-zip\7z.exe'
        Push-Location $srcJ
        try { & $sevenJ a -t7z -v90k (Join-Path $wsJ 'splitvol.7z') 'payload.bin' | Out-Null } finally { Pop-Location }
        $vol1 = Join-Path $wsJ 'splitvol.7z.001'; $vol2 = Join-Path $wsJ 'splitvol.7z.002'; $vol3 = Join-Path $wsJ 'splitvol.7z.003'
        $h = Start-Preview $wsJ @($vol1)
        $null = Wait-Until { $names = @(Get-TreeNames (Get-Window (Get-PreviewWindow))); return ($names.Count -gt 0 -and -not ($names -match '正在读取')) } 25
        Start-Sleep -Milliseconds 1500
        $treeJ1 = @(Get-TreeNames (Get-Window (Get-PreviewWindow)))
        $cacheTimes1 = @(Get-CacheFiles $wsJ | ForEach-Object { $_.Name + ':' + $_.LastWriteTimeUtc.Ticks })
        Save-WindowShot (Get-PreviewWindow) 'audit-J-split-before' | Out-Null
        Close-PreviewWindow
        # remove second volume keeping first untouched
        $v1Before = (Get-Item -LiteralPath $vol1).LastWriteTimeUtc; $v1LenBefore = (Get-Item -LiteralPath $vol1).Length
        Move-Item -LiteralPath $vol2 -Destination ($vol2 + '.bak') -Force
        $h = Start-Preview $wsJ @($vol1)
        $null = Wait-Until { $texts = @(Get-Texts (Get-Window (Get-PreviewWindow))) -join "`n"; return ($texts -match '来自预览缓存' -or $texts -match '不是上次实际解压结果' -or $texts -match '无法预览') } 25
        Start-Sleep -Milliseconds 1200
        $wJ = Get-Window (Get-PreviewWindow)
        $treeJ2 = @(Get-TreeNames $wJ)
        $textsJ2 = @(Get-Texts $wJ) -join "`n"
        $cachedJ = $textsJ2 -match '来自预览缓存'
        $payloadShown = @($treeJ2 | Where-Object { [string]$_ -match 'payload\.bin' }).Count -gt 0
        $cacheTimes2 = @(Get-CacheFiles $wsJ | ForEach-Object { $_.Name + ':' + $_.LastWriteTimeUtc.Ticks })
        Save-WindowShot (Get-PreviewWindow) 'audit-J-split-after-remove-vol2' | Out-Null
        $okJ = -not ($cachedJ -and $payloadShown)
        Report 'ui_multivolume_cache_invalidated_when_second_volume_changes' $okJ ("vol1Untouched=" + (((Get-Item -LiteralPath $vol1).LastWriteTimeUtc -eq $v1Before) -and ((Get-Item -LiteralPath $vol1).Length -eq $v1LenBefore)) + " cachedNoticeAfterVol2Removed=$cachedJ payloadStillShown=$payloadShown cacheUnchanged=$((($cacheTimes1 -join ',') -eq ($cacheTimes2 -join ','))) treeBefore=[" + ($treeJ1 -join ',') + "] treeAfter=[" + ($treeJ2 -join ',') + "] texts=[" + (($textsJ2 -replace "`r?`n", ' / ')) + "]")
        Close-PreviewWindow
    } catch { Report 'ui_multivolume_cache_invalidated_when_second_volume_changes' $false $_.Exception.Message }

    $realCacheAfter = if (Test-Path -LiteralPath $script:realCacheDir) { @(Get-ChildItem -LiteralPath $script:realCacheDir -File -ErrorAction SilentlyContinue).Count } else { 0 }
    Log ("OBS|real_preview_cache_untouched|before=$($script:realCacheBefore) after=$realCacheAfter")
} catch {
    Report 'audit_ui_unexpected_error' $false $_.Exception.Message
} finally {
    foreach ($ws in $workspaces) { try { Stop-Workspace $ws } catch { } }
    try { Remove-Item Env:SMARTZIP_WATCH_TEST_SILENCE -ErrorAction SilentlyContinue } catch { }
    try {
        [IO.File]::WriteAllText((Join-Path $OutDir 'summary.log'), ((Get-Content -LiteralPath $logPath -ErrorAction SilentlyContinue) -join "`r`n") + "`r`n", (New-Object System.Text.UTF8Encoding($false)))
    } catch { }
}
if ($script:failed -gt 0) { exit 1 }
exit 0
