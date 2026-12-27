param(
    [Parameter(Mandatory)][string]$Package,
    [string]$OutDir = '',
    [string]$SourceRoot = ''
)
$ErrorActionPreference = 'Stop'
# 统一隔离 LOCALAPPDATA/TEMP，测试不得写入真实用户预览缓存目录。
. (Join-Path $PSScriptRoot 'isolate-test-env.ps1')
$null = Initialize-TestIsolation -Name 'test-settings-contract'
# 测试夹具删除走永久删除，避免污染真实回收站（产品正常运行时无此变量）。
$env:SMARTZIP_TEST_PERMANENT_DELETE = '1'
$packagePath = (Resolve-Path -LiteralPath $Package).Path
if (!$OutDir) { $OutDir = Join-Path ([IO.Path]::GetTempPath()) ('sz-contract-' + [guid]::NewGuid().ToString('N')) }
$OutDir = [IO.Path]::GetFullPath($OutDir)
New-Item -ItemType Directory -Path $OutDir -Force | Out-Null
if (!$SourceRoot) { $SourceRoot = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '..')).Path }
$sourcePath = (Resolve-Path -LiteralPath $SourceRoot).Path
$script:failed = 0
function Report([string]$name, [bool]$ok, [string]$detail = '') {
    $tag = if ($ok) { 'PASS' } else { 'FAIL' }
    if (!$ok) { $script:failed++ }
    Write-Output ("CASE|$name|$tag|$detail")
}
function Read-Text([string]$path) {
    if (!(Test-Path -LiteralPath $path)) { return '' }
    return [IO.File]::ReadAllText($path, [Text.Encoding]::UTF8)
}
function Require-File([string]$name, [string]$path) {
    $ok = Test-Path -LiteralPath $path
    $detail = if ($ok) { '' } else { 'missing ' + $path }
    Report $name $ok $detail
    return $ok
}

# 1. source tree availability + includes resolve
$ahkPath = Join-Path $sourcePath 'SmartZip.ahk'
$hasSource = Test-Path -LiteralPath $ahkPath
Report 'source_tree_available' $hasSource $sourcePath
$incMissing = @()
if ($hasSource) {
    $queue = New-Object System.Collections.Generic.Queue[string]
    foreach ($file in @((Join-Path $sourcePath 'SmartZip.ahk'), (Join-Path $sourcePath 'ui\SettingsPanel.ahk'), (Join-Path $sourcePath 'ui\ArchivePreview.ahk'))) {
        if (Test-Path -LiteralPath $file) { $queue.Enqueue($file) }
    }
    $seen = @{}
    while ($queue.Count -gt 0) {
        $file = $queue.Dequeue()
        if ($seen.ContainsKey($file)) { continue }
        $seen[$file] = $true
        $text = Read-Text $file
        foreach ($m in [regex]::Matches($text, '(?m)^\s*#Include\s+([^\r\n;]+)')) {
            $rel = $m.Groups[1].Value.Trim().Trim('"')
            if ($rel -match '^[A-Za-z]:\\' -or $rel.StartsWith('\\')) { $target = $rel }
            else { $target = Join-Path (Split-Path -Parent $file) $rel }
            if (!(Test-Path -LiteralPath $target)) { $incMissing += ($file + ' -> ' + $rel); continue }
            if ($target -match '\.ahk$') { $queue.Enqueue((Resolve-Path -LiteralPath $target).Path) }
        }
    }
}
Report 'source_includes_resolve' ($hasSource -and $incMissing.Count -eq 0) (($incMissing | Select-Object -First 3) -join '; ')

# 2. version / build contract
$mainVersion = ''; $buildVersion = ''
if ($hasSource) {
    $ahkText = Read-Text $ahkPath
    if ($ahkText -match '(?m)^MainVersion\s*:=\s*"([^"]+)"') { $mainVersion = $Matches[1] }
    if ($ahkText -match '(?m)^buildVersion\s*:=\s*(\d+)') { $buildVersion = $Matches[1] }
}
$infoFile = Join-Path $OutDir 'info.json'
$infoExe = Join-Path $packagePath 'SmartZip.exe'
$infoReady = $false
if (Test-Path -LiteralPath $infoExe) {
    # 复制到隔离目录执行 info，避免 SmartZip 启动时把默认键写回发布包里的模板 ini。
    $infoApp = Join-Path $OutDir 'info-app'
    New-Item -ItemType Directory -Path $infoApp -Force | Out-Null
    Copy-Item -LiteralPath $infoExe -Destination (Join-Path $infoApp 'SmartZip.exe')
    $pkgIniSrc = Join-Path $packagePath 'SmartZip.ini'
    if (Test-Path -LiteralPath $pkgIniSrc) { Copy-Item -LiteralPath $pkgIniSrc -Destination (Join-Path $infoApp 'SmartZip.ini') }
    $p = Start-Process -FilePath (Join-Path $infoApp 'SmartZip.exe') -ArgumentList @('info', ('--result=' + $infoFile)) -WorkingDirectory $infoApp -PassThru -WindowStyle Hidden
    if ($p.WaitForExit(20000)) { $infoReady = (Test-Path -LiteralPath $infoFile) }
    else { try { $p.Kill() } catch { } }
}
$info = $null
if ($infoReady) { $info = Get-Content -LiteralPath $infoFile -Raw -Encoding UTF8 | ConvertFrom-Json }
$infoVersionText = if ($null -ne $info) { [string]$info.version } else { 'missing' }
Report 'info_command_json' ($null -ne $info) ('status=' + $infoVersionText)
$pkgExe = Join-Path $packagePath 'SmartZip.exe'
$verInfo = if (Test-Path -LiteralPath $pkgExe) { (Get-Item -LiteralPath $pkgExe).VersionInfo } else { $null }
$pkgVersionText = if ($null -ne $info) { [string]$info.version + '/' + [string]$info.build } else { 'missing' }
Report 'version_matches_source' ($mainVersion -ne '' -and $null -ne $info -and [string]$info.version -eq $mainVersion -and [string]$info.build -eq $buildVersion) ("source=$mainVersion/$buildVersion package=" + $pkgVersionText)
$fileVer = if ($null -ne $verInfo) { $verInfo.FileVersion } else { '' }
$prodVer = if ($null -ne $verInfo) { $verInfo.ProductVersion } else { '' }
Report 'version_resource_matches' ($null -ne $verInfo -and $verInfo.ProductVersion -eq $mainVersion -and $verInfo.FileVersion.StartsWith($mainVersion + '.')) ("file=" + $fileVer + " product=" + $prodVer)

# docs version consistency
$docChecks = @(
    @('README_version', 'README.md', ('**' + $mainVersion + '（build ' + $buildVersion + '）**')),
    @('ini_md_version', 'ini.md', ($mainVersion + '（build ' + $buildVersion + '）')),
    @('usage_version', 'packaging\使用说明.txt', ($mainVersion + '（build ' + $buildVersion + '）')),
    @('agent_version', 'packaging\SmartZip-Agent.md', ('**' + $mainVersion + '（build ' + $buildVersion + '）**'))
)
foreach ($dc in $docChecks) {
    $text = Read-Text (Join-Path $sourcePath $dc[1])
    Report $dc[0] ($text.Contains($dc[2])) $dc[1]
}
$cnNotes = Read-Text (Join-Path $sourcePath 'packaging\更新说明.txt')
$enNotes = Read-Text (Join-Path $sourcePath 'packaging\ReleaseNotes.en.txt')
Report 'release_notes_have_current_version' ($cnNotes -match ('(?m)^SmartZip ' + [regex]::Escape($mainVersion) + '\s*$') -and $enNotes -match ('(?m)^SmartZip ' + [regex]::Escape($mainVersion) + '\s*$')) $mainVersion

# 3. license / provenance contract
$license = Read-Text (Join-Path $sourcePath 'LICENSE')
Report 'license_retains_original_notice' ($license -match 'MIT License' -and $license -match 'Copyright \(c\) 2022 vvyoko') ''
Report 'license_has_modification_notice' ($license -match 'Copyright \(c\) 2026 HeathCHEN') ''
$readme = Read-Text (Join-Path $sourcePath 'README.md')
Report 'readme_provenance' ($readme -match 'vvyoko/SmartZip' -and $readme -match 'HeathCHEN/SmartZip' -and $readme -match '二次开发' -and $readme -match 'MIT') ''
$featureDoc = Read-Text (Join-Path $sourcePath 'packaging\功能说明.md')
Report 'feature_doc_provenance' ($featureDoc -match '二开说明' -and $featureDoc -match 'vvyoko/SmartZip' -and $featureDoc -match 'MIT') ''
$usageDoc = Read-Text (Join-Path $sourcePath 'packaging\使用说明.txt')
Report 'usage_doc_provenance' ($usageDoc -match 'vvyoko/SmartZip' -and $usageDoc -match 'MIT') ''
$agentDoc = Read-Text (Join-Path $sourcePath 'packaging\SmartZip-Agent.md')
Report 'agent_doc_provenance' ($agentDoc -match 'vvyoko/SmartZip' -and $agentDoc -match 'MIT') ''

# 4. package contents / template config / bundled tools
$required = @('SmartZip.exe', 'SmartZip.Settings.exe', 'Contextmenu.exe', 'tar.exe', 'ico.ico', 'SmartZip.ini', 'README.md', 'ini.md', '功能说明.md', 'SmartZip-Agent.md', 'LICENSE', '7-zip\7z.exe', '7-zip\7zG.exe', '7-zip\7zFM.exe')
$missing = @($required | Where-Object { !(Test-Path -LiteralPath (Join-Path $packagePath $_)) })
Report 'package_required_files' ($missing.Count -eq 0) (($missing -join ', '))
$pkgIni = Read-Text (Join-Path $packagePath 'SmartZip.ini')
$iniSafe = ($pkgIni -notmatch 'C:\\Users\\' -and $pkgIni -notmatch '(?im)^\s*(watchDir|watchDirs|vaultPath|compressPassword|copyToDir|targetDir)\s*=\s*\S' -and $pkgIni -notmatch '(?ims)^\s*\[(password|passwordSort|passwordCategory|watchDirs|tasks)\]\s*\r?\n\s*\S')
Report 'package_ini_is_synthetic_template' $iniSafe ('lines=' + (($pkgIni -split "`n").Count))
$seven = Join-Path $packagePath '7-zip\7z.exe'
$sevenOut = Join-Path $OutDir '7z-version.txt'
if (Test-Path -LiteralPath $seven) {
    $sp = Start-Process -FilePath $seven -ArgumentList @('i') -PassThru -WindowStyle Hidden -RedirectStandardOutput $sevenOut -RedirectStandardError (Join-Path $OutDir '7z-err.txt')
    if (-not $sp.WaitForExit(10000)) { try { $sp.Kill() } catch { } }
}
$sevenText = Read-Text $sevenOut
Report 'bundled_7zip_zstd_version' ($sevenText -match '26\.05') ('')
$pkgLicense = Read-Text (Join-Path $packagePath 'LICENSE')
Report 'package_license_matches_source' ($pkgLicense -eq $license) ''

# 5. Settings UI keys <-> IniStore mapping <-> docs <-> localization
if ($hasSource) {
    $sw = Read-Text (Join-Path $sourcePath 'ui\SettingsWindow.cs')
    $iniStore = Read-Text (Join-Path $sourcePath 'modules\IniStore.ahk')
    $iniMd = Read-Text (Join-Path $sourcePath 'ini.md')
    $locText = (Read-Text (Join-Path $sourcePath 'ui\LocalizationStrings.tsv')) + (Read-Text (Join-Path $sourcePath 'ui\LocalizationExtra.tsv')) + (Read-Text (Join-Path $sourcePath 'ui\LocalizationStrings.ahk'))
    $uiKeys = @()
    $missingLoc = @()
    foreach ($m in [regex]::Matches($sw, '\b(?:Check|Combo|Number|TextField|PathField|RuleList)\(\s*"([^"]+)"\s*,\s*"([^"]*)"')) {
        $key = $m.Groups[1].Value; $label = $m.Groups[2].Value
        $uiKeys += $key
        if ($label -ne '' -and !$locText.Contains($label)) { $missingLoc += "$key=$label" }
    }
    $ruleSections = @('excludeExt', 'excludeName', 'deleteExp', 'renameExt', 'renameName', 'renameExp', 'compressExclude', 'ext', 'extExp', 'extForOpen')
    $mapKeys = @([regex]::Matches($iniStore, '(?m)^\s*([A-Za-z0-9_]+)\s*:\s*\[') | ForEach-Object { $_.Groups[1].Value })
    $mdKeys = @([regex]::Matches($iniMd, '(?m)^\|\s*([A-Za-z0-9_]+)\s*\|') | ForEach-Object { $_.Groups[1].Value })
    $unmappedUi = @($uiKeys | Where-Object { $_ -notin $mapKeys -and $_ -notin $ruleSections })
    Report 'settings_ui_keys_in_inistore_or_rule_sections' ($unmappedUi.Count -eq 0) (($unmappedUi -join ', '))
    $undocumentedMap = @($mapKeys | Where-Object { $_ -notin $mdKeys })
    Report 'inistore_keys_documented_in_ini_md' ($undocumentedMap.Count -eq 0) (($undocumentedMap -join ', '))
    Report 'settings_labels_localized' ($missingLoc.Count -eq 0) (($missingLoc | Select-Object -First 5) -join '; ')
    $behaviorKeys = @('extractToSameNameFolder','nesting','nestingMuilt','embeddedAuto','extractPrecheck','delSource','delWhenHasPass','copyTo','delAfterCopy','addDir2Pass','partSkip','watchAuto','watchSilent','watchRecursive','watchShowChain','previewCache','mojibakeFix','bsdtarFallback','winrarFallback','passProbe','autoAddPass','dynamicPassSort','copyCancelCleanup','resultNotify','openFolderAfter','autoUpdate','watchNotifyEnabled','watchNotifyStartup','watchNotifyExtractStart','watchNotifyExtractDone')
    $testText = ''
    foreach ($f in Get-ChildItem -LiteralPath (Join-Path $sourcePath 'tools') -Filter 'test-*.ps1' -File) { $testText += (Read-Text $f.FullName) + "`n" }
    $untested = @($behaviorKeys | Where-Object { !$testText.Contains($_) })
    Report 'every_behavior_switch_referenced_by_tests' ($untested.Count -eq 0) (($untested -join ', '))
}

# 6. CLI contract: commands advertised by info appear in Agent reference
if ($null -ne $info -and $hasSource) {
    $commands = @($info.commands)
    $agent = Read-Text (Join-Path $sourcePath 'packaging\SmartZip-Agent.md')
    $missingCmd = @($commands | Where-Object { $agent -notmatch ('SmartZip\.exe\s+' + [regex]::Escape($_) + '(?=[\s\[]|$)') })
    Report 'cli_commands_documented_in_agent' ($missingCmd.Count -eq 0) (($missingCmd -join ', '))
}

# 7. test suite design contract: every test script is wired into tools/run-regression.ps1
$runnerPath = Join-Path $sourcePath 'tools\run-regression.ps1'
$runnerText = Read-Text $runnerPath
$testScripts = @(Get-ChildItem -LiteralPath (Join-Path $sourcePath 'tools') -Filter 'test-*.ps1' -File | ForEach-Object { $_.Name })
$unregistered = @($testScripts | Where-Object { !$runnerText.Contains($_) })
Report 'all_test_scripts_registered_in_runner' ((Test-Path -LiteralPath $runnerPath) -and $unregistered.Count -eq 0) (($unregistered -join ', '))

# 8. Pipeline step registry contract (flow pages must derive from actual registered steps)
if ($hasSource) {
    $extPipeline = Read-Text (Join-Path $sourcePath 'src\SmartZip\ExtractionPipeline.ahk')
    $previewPipeline = Read-Text (Join-Path $sourcePath 'modules\PreviewPipeline.ahk')
    $flowTrace = Read-Text (Join-Path $sourcePath 'src\SmartZip\FlowTrace.ahk')
    $expectedExtract = @('nested-mark','watch-layer','frame-setup','volume-preflight','content-gate','precheck','exclude-rules','archive-scan','extract-list','password-probe','embedded-extract','fallback-engines','extract-classify','output-rules','layout-direct','layout-folder','layout-smart','nested-expand','output-final-rename','copy-watch-before','copy-outputs','copy-delete-originals','copy-watch-after','finalize-maintain','mojibake-auto','mojibake-tool','finalize-mojibake','finalize-delete-sources')
    $missingExtract = @($expectedExtract | Where-Object { $extPipeline -notmatch ('p\.Add\(\s*"' + [regex]::Escape($_) + '"') })
    Report 'extract_pipeline_registers_all_steps' ($missingExtract.Count -eq 0) (($missingExtract -join ', '))
    $expectedPreview = @('preview-connect','preview-load','preview-probe-plan','preview-password','preview-node-probe','preview-close','depth-guard','direct-expand','embedded-expand','probe-cleanup')
    $missingPreview = @($expectedPreview | Where-Object { $previewPipeline -notmatch ('p\.Add\(\s*"' + [regex]::Escape($_) + '"') })
    Report 'preview_pipeline_registers_all_steps' ($missingPreview.Count -eq 0) (($missingPreview -join ', '))
    $flowUsesRegistry = ($flowTrace -match 'BuildExtractionPipeline\(\)' -and $flowTrace -match 'PreviewSessionPipelineSpec\(\)' -and $flowTrace -match 'PreviewProbePipelineSpec\(\)' -and $flowTrace -match 'ActiveSteps\(' -and $flowTrace -notmatch 'add\(\{\s*order\s*:')
    $watchPipeline = Read-Text (Join-Path $sourcePath 'modules\WatchPipeline.ahk')
    $expectedWatch = @('watch-startup','watch-settings','watch-loop','watch-cleanup','watch-notify-sync','watch-notify-flush','watch-prune','watch-scan','watch-recover','watch-pending-volumes','watch-stable','watch-prompt','watch-dispatch','watch-after','watch-wait','watch-cycle-cleanup')
    $missingWatch = @($expectedWatch | Where-Object { $watchPipeline -notmatch ('p\.Add\(\s*"' + [regex]::Escape($_) + '"') })
    Report 'watch_pipeline_registers_all_steps' ($missingWatch.Count -eq 0) (($missingWatch -join ', '))
    $flowUsesRegistry = ($flowUsesRegistry -and $flowTrace -match 'WatchSessionPipelineSpec\(\)' -and $flowTrace -match 'WatchCyclePipelineSpec\(\)')
    Report 'flow_chain_derives_from_registered_steps' $flowUsesRegistry ''
    Report 'pipeline_step_audit_doc_exists' (Test-Path -LiteralPath (Join-Path $sourcePath 'docs\pipeline-step-audit.md')) ''

}

$pass = if ($script:failed -eq 0) { 'PASS' } else { 'FAIL' }
Write-Output ("TOTAL_CONTRACT_FAIL=" + $script:failed)
if ($script:failed -gt 0) { exit 1 }
exit 0
