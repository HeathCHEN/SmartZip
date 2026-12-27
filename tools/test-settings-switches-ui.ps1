# 回归重构：设置界面小开关矩阵（交互式 UI）。
# 1) 逐一在设置界面切换关键开关，验证 ini 立即写入并恢复；2) 关闭/重开设置验证持久化；
# 3) 用真实 CLI 解压验证 extractToSameNameFolder / embeddedAuto 两个开关确实驱动主流程。
param(
    [Parameter(Mandatory)][string]$Package,
    [string]$OutDir = ''
)
$ErrorActionPreference = 'Stop'
# 统一隔离 LOCALAPPDATA/TEMP，测试不得写入真实用户预览缓存目录。
. (Join-Path $PSScriptRoot 'isolate-test-env.ps1')
$null = Initialize-TestIsolation -Name 'test-settings-switches-ui'
# 测试夹具删除走永久删除，避免污染真实回收站（产品正常运行时无此变量）。
$env:SMARTZIP_TEST_PERMANENT_DELETE = '1'
$packagePath = (Resolve-Path -LiteralPath $Package).Path
if (!$OutDir) { $OutDir = Join-Path ([IO.Path]::GetTempPath()) ('sz-switch-ui-' + [guid]::NewGuid().ToString('N')) }
$OutDir = [IO.Path]::GetFullPath($OutDir)
if (Test-Path -LiteralPath $OutDir) { Remove-Item -LiteralPath $OutDir -Recurse -Force }
New-Item -ItemType Directory -Path $OutDir -Force | Out-Null
$ws = Join-Path $OutDir 'ws'
New-Item -ItemType Directory -Path $ws -Force | Out-Null
$exe = Join-Path $ws 'SmartZip.exe'
$settingsExe = Join-Path $ws 'SmartZip.Settings.exe'
$iniPath = Join-Path $ws 'SmartZip.ini'
$seven = Join-Path $packagePath '7-zip\7z.exe'
Copy-Item -LiteralPath (Join-Path $packagePath 'SmartZip.exe') -Destination $exe
Copy-Item -LiteralPath (Join-Path $packagePath 'SmartZip.Settings.exe') -Destination $settingsExe
$env:LOCALAPPDATA = Join-Path $OutDir 'localappdata'
$env:TEMP = Join-Path $OutDir 'temp'; $env:TMP = $env:TEMP
New-Item -ItemType Directory -Path $env:LOCALAPPDATA, $env:TEMP -Force | Out-Null
. (Join-Path $PSScriptRoot 'watch-test-session.ps1'); Start-SmartZipWatchTestSession

Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes, WindowsBase
$types = [Windows.Automation.TreeScope]
$uia = [Windows.Automation.AutomationElement]
$invoke = [Windows.Automation.InvokePattern]::Pattern
$toggle = [Windows.Automation.TogglePattern]::Pattern
$expand = [Windows.Automation.ExpandCollapsePattern]::Pattern
$selectItem = [Windows.Automation.SelectionItemPattern]::Pattern
$failed = 0
function Report([string]$name, [bool]$ok, [string]$detail = '') {
    if (!$ok) { $script:failed++ }
    $tag = if ($ok) { 'PASS' } else { 'FAIL' }
    Write-Output ("CASE|$name|$tag|$detail")
}
function Find-Element($parent, [string]$name, [string]$class = '') {
    if (!$parent) { return }
    $match = [Windows.Automation.PropertyCondition]::new($uia::NameProperty, $name)
    if ($class) {
        $type = [Windows.Automation.PropertyCondition]::new($uia::ClassNameProperty, $class)
        $match = [Windows.Automation.AndCondition]::new($match, $type)
    }
    try { return $parent.FindFirst($types::Descendants, $match) } catch [Windows.Automation.ElementNotAvailableException] { }
}
function Wait-Ui([scriptblock]$probe, [string]$message, [int]$seconds = 15) {
    $until = (Get-Date).AddSeconds($seconds)
    do {
        try { $result = & $probe; if ($result) { return $result } } catch [Windows.Automation.ElementNotAvailableException] { }
        Start-Sleep -Milliseconds 100
    } while ((Get-Date) -lt $until)
    throw $message
}
function Read-Window([string]$name) {
    foreach ($proc in @(Get-Process SmartZip.Settings -ErrorAction SilentlyContinue | Where-Object { try { $_.Path -eq $settingsExe } catch { $false } })) {
        $nameMatch = [Windows.Automation.PropertyCondition]::new($uia::NameProperty, $name)
        $procMatch = [Windows.Automation.PropertyCondition]::new($uia::ProcessIdProperty, $proc.Id)
        $windowMatch = [Windows.Automation.PropertyCondition]::new($uia::ControlTypeProperty, [Windows.Automation.ControlType]::Window)
        $match = [Windows.Automation.AndCondition]::new($nameMatch, $procMatch, $windowMatch)
        $window = $uia::RootElement.FindFirst($types::Children, $match)
        if ($window) { return $window }
    }
}
function Open-Settings {
    # 与正式入口一致：无参启动 SmartZip.exe 由它拉起同目录 SmartZip.Settings.exe。
    Start-Process -FilePath $exe -WorkingDirectory $ws | Out-Null
    return (Wait-Ui { $w = Read-Window 'SmartZip 设置'; if ($w) { $b = Find-Element $w '导出配置' 'Button'; if ($b -and $b.Current.IsEnabled) { $w } } } '设置窗口未加载' 30)
}
function Close-Settings($window) {
    if ($window) { try { $window.GetCurrentPattern([Windows.Automation.WindowPattern]::Pattern).Close() } catch { } }
    $until = (Get-Date).AddSeconds(10)
    while ((Get-Date) -lt $until) {
        $alive = @(Get-WorkspaceProcesses)
        if ($alive.Count -eq 0) { return }
        Start-Sleep -Milliseconds 120
    }
    foreach ($p in Get-WorkspaceProcesses) { try { $p.Kill() } catch { } }
    Start-Sleep -Milliseconds 300
}
function Select-Page($window, [string]$page, [string]$group = '') {
    if ($group) {
        $exp = Wait-Ui { Find-Element $window $group 'Expander' } "找不到分组 $group"
        try { $exp.GetCurrentPattern($expand).Expand() } catch { }
    }
    $button = Wait-Ui { $e = Find-Element $window $page 'Button'; if ($e -and $e.Current.IsEnabled) { $e } } "找不到页面 $page"
    $button.GetCurrentPattern($invoke).Invoke()
    Start-Sleep -Milliseconds 250
}
function Read-IniKey([string]$key) {
    if (!(Test-Path -LiteralPath $iniPath)) { return $null }
    $text = ''
    for ($attempt = 0; $attempt -lt 10 -and $text -eq ''; $attempt++) {
        try {
            $fs = [IO.File]::Open($iniPath, 'Open', 'Read', 'ReadWrite')
            try {
                $reader = New-Object IO.StreamReader($fs, [Text.Encoding]::UTF8)
                try { $text = $reader.ReadToEnd() } finally { $reader.Dispose() }
            } finally { $fs.Dispose() }
        } catch {
            Start-Sleep -Milliseconds 60
        }
    }
    $m = [regex]::Match($text, '(?m)^' + [regex]::Escape($key) + '=([^\r\n]*)')
    if (!$m.Success) { return $null }
    return $m.Groups[1].Value.Trim()
}
function Wait-IniKey([string]$key, [string]$value, [int]$seconds = 8) {
    $until = (Get-Date).AddSeconds($seconds)
    do {
        if ((Read-IniKey $key) -eq $value) { return $true }
        Start-Sleep -Milliseconds 80
    } while ((Get-Date) -lt $until)
    return $false
}
function Get-WorkspaceProcesses {
    return @(Get-Process SmartZip, SmartZip.Settings -ErrorAction SilentlyContinue | Where-Object { try { $_.Path -eq $exe -or $_.Path -eq $settingsExe } catch { $false } })
}
function New-Zip([string]$out, [string]$dir, [string[]]$items) {
    Push-Location -LiteralPath $dir
    try { & $seven a -tzip -mx=1 $out @items | Out-Null; if ($LASTEXITCODE -ne 0) { throw "7z failed $out" } } finally { Pop-Location }
}
function Invoke-WorkspaceCli([string]$name, [string[]]$extra) {
    $caseDir = Join-Path $OutDir ('cli-' + $name)
    $outDir = Join-Path $caseDir 'out'; $resultFile = Join-Path $caseDir 'result.json'
    New-Item -ItemType Directory -Path $outDir -Force | Out-Null
    $cliArgs = @('x') + @(('--output=' + $outDir), '--notify=off', '--open-folder=off', '--mojibake=off', ('--result=' + $resultFile)) + $extra
    $line = ($cliArgs | ForEach-Object { if ($_ -match '[\s"]') { '"' + ($_ -replace '"', '\"') + '"' } else { $_ } }) -join ' '
    $p = Start-Process -FilePath $exe -ArgumentList $line -WorkingDirectory $ws -PassThru -WindowStyle Hidden
    if (!$p.WaitForExit(45000)) { try { $p.Kill() } catch { }; return [pscustomobject]@{ Code = -999; OutDir = $outDir; Json = $null } }
    $json = $null
    if (Test-Path -LiteralPath $resultFile) { try { $json = Get-Content -LiteralPath $resultFile -Raw -Encoding UTF8 | ConvertFrom-Json } catch { } }
    return [pscustomobject]@{ Code = $p.ExitCode; OutDir = $outDir; Json = $json }
}
function Find-Radio($window, [string]$name) {
    return Wait-Ui { Find-Element $window $name 'RadioButton' } "找不到单选项 $name"
}
function Find-Text($window, [string]$name) {
    $match = [Windows.Automation.AndCondition]::new(
        [Windows.Automation.PropertyCondition]::new($uia::NameProperty, $name),
        [Windows.Automation.PropertyCondition]::new($uia::ControlTypeProperty, [Windows.Automation.ControlType]::Text))
    try { return $window.FindFirst($types::Descendants, $match) } catch [Windows.Automation.ElementNotAvailableException] { return $null }
}
function Get-ElementRect($element) {
    if (!$element) { return $null }
    try {
        $r = $element.Current.BoundingRectangle
        if ($r.Width -gt 0 -and $r.Height -gt 0) { return $r }
    } catch { }
    return $null
}
function Get-RadioSelected($window, [string]$name) {
    $radio = Find-Radio $window $name
    try { return [bool]$radio.GetCurrentPattern($selectItem).Current.IsSelected } catch { return $false }
}
function Select-Radio($window, [string]$name) {
    $radio = Find-Radio $window $name
    $radio.GetCurrentPattern($selectItem).Select()
    Start-Sleep -Milliseconds 250
}
function Set-IniValue([string]$key, [string]$value) {
    $text = [IO.File]::ReadAllText($iniPath, [Text.Encoding]::UTF8)
    if ($text -match ('(?m)^' + [regex]::Escape($key) + '=')) {
        $text = [regex]::Replace($text, ('(?m)^' + [regex]::Escape($key) + '=.*$'), ($key + '=' + $value))
    } else {
        $text = $text.Replace('[set]', ("[set]`r`n" + $key + '=' + $value))
    }
    [IO.File]::WriteAllText($iniPath, $text, (New-Object Text.UTF8Encoding($false)))
}

$baseline = @(
    '[set]', ('zipDir=' + (Join-Path $packagePath '7-zip')), 'appearance=light', 'autoUpdate=0', 'resultNotify=0', 'openFolderAfter=0',
    'extractToSameNameFolder=0', 'nesting=0', 'nestingMuilt=0', 'delSource=0', 'delWhenHasPass=0', 'delIntermediate=1', 'extractPrecheck=0',
    'embeddedAuto=1', 'copyTo=0', 'delAfterCopy=0', 'previewCache=0', 'partSkip=1', 'watchShowChain=0', 'watchEnabled=0',
    'mojibakeFix=0', 'winrarFallback=0', 'bsdtarFallback=0', 'cmdLog=0', 'logLevel=0'
) -join "`r`n"
[IO.File]::WriteAllText($iniPath, $baseline + "`r`n", (New-Object Text.UTF8Encoding($false)))

# fixtures for behavior effect checks
$srcMulti = Join-Path $OutDir 'src-multi'; New-Item -ItemType Directory -Path $srcMulti -Force | Out-Null
[IO.File]::WriteAllText((Join-Path $srcMulti 'a.txt'), 'switch-a', [Text.Encoding]::UTF8)
[IO.File]::WriteAllText((Join-Path $srcMulti 'b.txt'), 'switch-b', [Text.Encoding]::UTF8)
$multiZip = Join-Path $OutDir 'multi.zip'; New-Zip $multiZip $srcMulti @('a.txt', 'b.txt')
$disguised = Join-Path $OutDir 'disguised.mp4'; Copy-Item -LiteralPath $multiZip -Destination $disguised

$window = $null
try {
    $window = Open-Settings
    Report 'settings_window_opens' ($null -ne $window) ''

    $switches = @(
        @{ Key = 'extractToSameNameFolder'; Label = '解压到同名文件夹'; Page = '常规'; Group = '解压设置' },
        @{ Key = 'nesting'; AlsoKey = 'nestingMuilt'; Label = '自动解压嵌套压缩包'; Page = '常规'; Group = '解压设置' },
        @{ Key = 'extractPrecheck'; Label = '解压前检查磁盘空间'; Page = '常规'; Group = '解压设置' },
        @{ Key = 'embeddedAuto'; Label = '自动识别压缩包格式（忽略扩展名）'; Page = '常规'; Group = '解压设置' },
        @{ Key = 'copyTo'; Label = '自动复制解压结果'; Page = '常规'; Group = '解压设置' },
        @{ Key = 'delAfterCopy'; Label = '复制成功后删除原解压结果'; Page = '常规'; Group = '解压设置' },
        @{ Key = 'previewCache'; Label = '缓存压缩包结构'; Page = '预览与缓存'; Group = '解压设置' },
        @{ Key = 'partSkip'; Label = '仅解压首个分卷'; Page = '常规'; Group = '解压设置' },
        @{ Key = 'watchShowChain'; Label = '显示嵌套解压链路与进度'; Page = '监听文件'; Group = '文件处理' }
    )
    foreach ($sw in $switches) {
        $key = $sw.Key; $label = $sw.Label
        try {
            Select-Page $window $sw.Page $sw.Group
            if ($key -eq 'watchShowChain') {
                $masterBox = Wait-Ui { Find-Element $window '启用下载目录监视' 'CheckBox' } '找不到启用下载目录监视开关'
                if ($masterBox.GetCurrentPattern($toggle).Current.ToggleState -ne [Windows.Automation.ToggleState]::On) {
                    $masterBox.GetCurrentPattern($toggle).Toggle()
                    [void](Wait-IniKey 'watchEnabled' '1')
                }
            }

            if ($key -eq 'delAfterCopy') {
                $copyMaster = Wait-Ui { Find-Element $window '自动复制解压结果' 'CheckBox' } '找不到自动复制解压结果开关'
                if ($copyMaster.GetCurrentPattern($toggle).Current.ToggleState -ne [Windows.Automation.ToggleState]::On) {
                    $copyMaster.GetCurrentPattern($toggle).Toggle()
                    [void](Wait-IniKey 'copyTo' '1')
                }
            }
            $box = Wait-Ui { Find-Element $window $label 'CheckBox' } "找不到开关 $label"
            $before = Read-IniKey $key
            if ($null -eq $before) { throw "ini 初始缺少键 $key" }
            $alsoKey = if ($sw.ContainsKey('AlsoKey')) { $sw.AlsoKey } else { $null }
            $desired = if ($before -eq '1') { '0' } else { '1' }
            $box.GetCurrentPattern($toggle).Toggle()
            $toOk = Wait-IniKey $key $desired
            if ($alsoKey) { $toOk = $toOk -and (Wait-IniKey $alsoKey $desired) }
            $box = Wait-Ui { Find-Element $window $label 'CheckBox' } "找不到开关 $label"
            $box.GetCurrentPattern($toggle).Toggle()
            $backOk = Wait-IniKey $key $before
            if ($alsoKey) { $backOk = $backOk -and (Wait-IniKey $alsoKey '0') }
            Report ('switch_roundtrip_' + $key) ($toOk -and $backOk) ("before=$before toggled=$desired toOk=$toOk backOk=$backOk now=" + (Read-IniKey $key) + $(if ($alsoKey) { ' also=' + (Read-IniKey $alsoKey) } else { '' }))
            if ($key -eq 'watchShowChain') {
                $masterBox = Wait-Ui { Find-Element $window '启用下载目录监视' 'CheckBox' } '找不到启用下载目录监视开关'
                if ($masterBox.GetCurrentPattern($toggle).Current.ToggleState -eq [Windows.Automation.ToggleState]::On) {
                    $masterBox.GetCurrentPattern($toggle).Toggle()
                    [void](Wait-IniKey 'watchEnabled' '0')
                }
            }
            if ($key -eq 'delAfterCopy') {
                $copyMaster = Wait-Ui { Find-Element $window '自动复制解压结果' 'CheckBox' } '找不到自动复制解压结果开关'
                if ($copyMaster.GetCurrentPattern($toggle).Current.ToggleState -eq [Windows.Automation.ToggleState]::On) {
                    $copyMaster.GetCurrentPattern($toggle).Toggle()
                    [void](Wait-IniKey 'copyTo' '0')
                }
            }
        } catch {
            Report ('switch_roundtrip_' + $key) $false $_.Exception.Message
        }
    }

    # 删除原压缩包/中间产物：总开关 +「保留中间产物」「保留原压缩包」两个粒度选项
    # 映射兼容 ini 键 delSource / delWhenHasPass / delIntermediate
    Select-Page $window '常规' '解压设置'
    $masterLabel = '删除原压缩包和中间产物'
    $keepMidLabel = '保留中间产物'
    $keepOrigLabel = '保留原压缩包'
    try {
        $masterBox = Wait-Ui { Find-Element $window $masterLabel 'CheckBox' } '找不到删除原压缩包和中间产物总开关'
        $keepMidBox = Wait-Ui { Find-Element $window $keepMidLabel 'CheckBox' } '找不到保留中间产物选项'
        $keepOrigBox = Wait-Ui { Find-Element $window $keepOrigLabel 'CheckBox' } '找不到保留原压缩包选项'
        $masterOn = $masterBox.GetCurrentPattern($toggle).Current.ToggleState -eq [Windows.Automation.ToggleState]::On
        $keepMidOn = $keepMidBox.GetCurrentPattern($toggle).Current.ToggleState -eq [Windows.Automation.ToggleState]::On
        $keepOrigOn = $keepOrigBox.GetCurrentPattern($toggle).Current.ToggleState -eq [Windows.Automation.ToggleState]::On
        Report 'delete_source_master_loads_default_granularity' ($masterOn -and !$keepMidOn -and $keepOrigOn) "master=$masterOn keepMid=$keepMidOn keepOrig=$keepOrigOn ini=" + (Read-IniKey 'delSource') + '/' + (Read-IniKey 'delWhenHasPass') + '/' + (Read-IniKey 'delIntermediate')
        $oldHeader = Find-Element $window '删除源压缩包设置'
        $oldRadio = Find-Element $window '不删除原压缩包' 'RadioButton'
        $oldMidLabel = Find-Element $window '删除嵌套中间压缩包' 'CheckBox'
        Report 'delete_source_old_cards_removed' ((-not $oldHeader) -and (-not $oldRadio) -and (-not $oldMidLabel)) "oldHeader=$([bool]$oldHeader) oldRadio=$([bool]$oldRadio) oldMid=$([bool]$oldMidLabel)"

        # 三行开关宽度足够且说明文字完整显示（不越出窗口）
        try {
            $winRect = $window.Current.BoundingRectangle
            $specs = @(
                @($masterLabel, '开启后，成功解压后把最外层原压缩包和嵌套解压产生的中间压缩包移入回收站；可在下方分别保留其中一类。只有整次任务无失败、跳过、取消或复制问题时才删除；出现任一问题则保留原压缩包。'),
                @($keepMidLabel, '开启后，嵌套解压产生的中间压缩包保留在解压结果中，不回收；关闭时成功解压后回收中间压缩包。'),
                @($keepOrigLabel, '开启后，最外层原压缩包保留不删除，只回收中间产物；关闭时回收成功解压的原压缩包。与「保留中间产物」不能同时开启；要全部保留请关闭上方总开关。')
            )
            $rowWidthOk = $true; $descOk = $true; $detailParts = @()
            for ($idx = 0; $idx -lt $specs.Count; $idx++) {
                $box = Wait-Ui { Find-Element $window $specs[$idx][0] 'CheckBox' } "找不到选项 $($specs[$idx][0])"
                $rr = Get-ElementRect $box
                $title = Find-Text $window $specs[$idx][0]
                $desc = Find-Text $window $specs[$idx][1]
                $dr = Get-ElementRect $desc
                $rowOk = $rr -and ($rr.Width -ge 600) -and ($rr.Right -le ($winRect.Right + 1))
                $textOk = [bool]$title -and [bool]$desc -and [bool]$dr -and ($dr.Width -ge 240) -and ($dr.Right -le ($winRect.Right + 1)) -and ($dr.Height -ge 14)
                if (!$rowOk) { $rowWidthOk = $false }
                if (!$textOk) { $descOk = $false }
                $detailParts += ("row$idx rowW=" + $(if ($rr) { [int]$rr.Width } else { 0 }) + " descW=" + $(if ($dr) { [int]$dr.Width } else { 0 }) + " descH=" + $(if ($dr) { [int]$dr.Height } else { 0 }))
            }
            Report 'delete_source_rows_and_descriptions_visible' ([bool]($rowWidthOk -and $descOk)) ($detailParts -join '; ')
        } catch {
            Report 'delete_source_rows_and_descriptions_visible' $false ($_.Exception.Message + ' @' + $_.InvocationInfo.ScriptLineNumber)
        }

        # 总开关关闭：三项写 0（全部保留），子选项禁用且关闭
        $masterBox = Wait-Ui { Find-Element $window $masterLabel 'CheckBox' } '找不到总开关'
        $masterBox.GetCurrentPattern($toggle).Toggle()
        $offOk = (Wait-IniKey 'delIntermediate' '0') -and (Wait-IniKey 'delSource' '0') -and (Wait-IniKey 'delWhenHasPass' '0')
        $keepMidBox = Wait-Ui { Find-Element $window $keepMidLabel 'CheckBox' } '找不到保留中间产物选项'
        $keepOrigBox = Wait-Ui { Find-Element $window $keepOrigLabel 'CheckBox' } '找不到保留原压缩包选项'
        $childrenDisabled = (-not $keepMidBox.Current.IsEnabled) -and (-not $keepOrigBox.Current.IsEnabled)
        $childrenOff = ($keepMidBox.GetCurrentPattern($toggle).Current.ToggleState -eq [Windows.Automation.ToggleState]::Off) -and ($keepOrigBox.GetCurrentPattern($toggle).Current.ToggleState -eq [Windows.Automation.ToggleState]::Off)
        Report 'delete_source_master_off_keeps_all_and_disables_options' ([bool]($offOk -and $childrenDisabled -and $childrenOff)) ("offOk=$offOk childrenDisabled=$childrenDisabled childrenOff=$childrenOff ini=" + (Read-IniKey 'delSource') + '/' + (Read-IniKey 'delWhenHasPass') + '/' + (Read-IniKey 'delIntermediate'))

        # 总开关开启：默认删除两类（1/0/1），子选项恢复可用
        $masterBox = Wait-Ui { Find-Element $window $masterLabel 'CheckBox' } '找不到总开关'
        $masterBox.GetCurrentPattern($toggle).Toggle()
        $onOk = (Wait-IniKey 'delIntermediate' '1') -and (Wait-IniKey 'delSource' '1') -and (Wait-IniKey 'delWhenHasPass' '0')
        $keepMidBox = Wait-Ui { Find-Element $window $keepMidLabel 'CheckBox' } '找不到保留中间产物选项'
        $keepOrigBox = Wait-Ui { Find-Element $window $keepOrigLabel 'CheckBox' } '找不到保留原压缩包选项'
        $childrenEnabled = $keepMidBox.Current.IsEnabled -and $keepOrigBox.Current.IsEnabled
        $childrenOff = ($keepMidBox.GetCurrentPattern($toggle).Current.ToggleState -eq [Windows.Automation.ToggleState]::Off) -and ($keepOrigBox.GetCurrentPattern($toggle).Current.ToggleState -eq [Windows.Automation.ToggleState]::Off)
        Report 'delete_source_master_on_deletes_both_by_default' ([bool]($onOk -and $childrenEnabled -and $childrenOff)) ("onOk=$onOk childrenEnabled=$childrenEnabled childrenOff=$childrenOff ini=" + (Read-IniKey 'delSource') + '/' + (Read-IniKey 'delWhenHasPass') + '/' + (Read-IniKey 'delIntermediate'))

        # 勾选「保留中间产物」：只保留中间包，原压缩包仍删除（1/0/0）
        $keepMidBox = Wait-Ui { Find-Element $window $keepMidLabel 'CheckBox' } '找不到保留中间产物选项'
        $keepMidBox.GetCurrentPattern($toggle).Toggle()
        $keepMidOk = (Wait-IniKey 'delIntermediate' '0') -and (Wait-IniKey 'delSource' '1') -and (Wait-IniKey 'delWhenHasPass' '0')
        $keepOrigBox = Wait-Ui { Find-Element $window $keepOrigLabel 'CheckBox' } '找不到保留原压缩包选项'
        $keepOrigStillOff = $keepOrigBox.GetCurrentPattern($toggle).Current.ToggleState -eq [Windows.Automation.ToggleState]::Off
        Report 'delete_source_keep_intermediate_granularity' ([bool]($keepMidOk -and $keepOrigStillOff)) ("keepMidOk=$keepMidOk keepOrigOff=$keepOrigStillOff ini=" + (Read-IniKey 'delSource') + '/' + (Read-IniKey 'delWhenHasPass') + '/' + (Read-IniKey 'delIntermediate'))

        # 勾选「保留原压缩包」：互斥取消「保留中间产物」，只删中间包（0/0/1）
        $keepOrigBox = Wait-Ui { Find-Element $window $keepOrigLabel 'CheckBox' } '找不到保留原压缩包选项'
        $keepOrigBox.GetCurrentPattern($toggle).Toggle()
        $keepOrigOk = (Wait-IniKey 'delSource' '0') -and (Wait-IniKey 'delWhenHasPass' '0') -and (Wait-IniKey 'delIntermediate' '1')
        $keepMidBox = Wait-Ui { Find-Element $window $keepMidLabel 'CheckBox' } '找不到保留中间产物选项'
        $keepMidAutoOff = $keepMidBox.GetCurrentPattern($toggle).Current.ToggleState -eq [Windows.Automation.ToggleState]::Off
        $masterBox = Wait-Ui { Find-Element $window $masterLabel 'CheckBox' } '找不到总开关'
        $masterStillOn = $masterBox.GetCurrentPattern($toggle).Current.ToggleState -eq [Windows.Automation.ToggleState]::On
        Report 'delete_source_keep_original_granularity_mutually_exclusive' ([bool]($keepOrigOk -and $keepMidAutoOff -and $masterStillOn)) ("keepOrigOk=$keepOrigOk keepMidOff=$keepMidAutoOff masterOn=$masterStillOn ini=" + (Read-IniKey 'delSource') + '/' + (Read-IniKey 'delWhenHasPass') + '/' + (Read-IniKey 'delIntermediate'))

        # 取消勾选「保留原压缩包」：恢复删除原压缩包（1/0/1）
        $keepOrigBox = Wait-Ui { Find-Element $window $keepOrigLabel 'CheckBox' } '找不到保留原压缩包选项'
        $keepOrigBox.GetCurrentPattern($toggle).Toggle()
        $unkeepOk = (Wait-IniKey 'delSource' '1') -and (Wait-IniKey 'delWhenHasPass' '0') -and (Wait-IniKey 'delIntermediate' '1')
        Report 'delete_source_uncheck_keep_original_deletes_originals' ([bool]$unkeepOk) ("ini=" + (Read-IniKey 'delSource') + '/' + (Read-IniKey 'delWhenHasPass') + '/' + (Read-IniKey 'delIntermediate'))

        # 旧配置 1+1/0：总开关开启、保留原压缩包关闭、保留中间产物开启；打开设置不改写 ini
        Close-Settings $window; $window = $null
        Set-IniValue 'delSource' '1'; Set-IniValue 'delWhenHasPass' '1'; Set-IniValue 'delIntermediate' '0'
        $window = Open-Settings
        Select-Page $window '常规' '解压设置'
        $masterBox = Wait-Ui { Find-Element $window $masterLabel 'CheckBox' } '找不到总开关'
        $keepMidBox = Wait-Ui { Find-Element $window $keepMidLabel 'CheckBox' } '找不到保留中间产物选项'
        $keepOrigBox = Wait-Ui { Find-Element $window $keepOrigLabel 'CheckBox' } '找不到保留原压缩包选项'
        $legacyOn = ($masterBox.GetCurrentPattern($toggle).Current.ToggleState -eq [Windows.Automation.ToggleState]::On) -and
            ($keepMidBox.GetCurrentPattern($toggle).Current.ToggleState -eq [Windows.Automation.ToggleState]::On) -and
            ($keepOrigBox.GetCurrentPattern($toggle).Current.ToggleState -eq [Windows.Automation.ToggleState]::Off)
        Start-Sleep -Milliseconds 900
        $legacyIniKept = ((Read-IniKey 'delSource') -eq '1') -and ((Read-IniKey 'delWhenHasPass') -eq '1') -and ((Read-IniKey 'delIntermediate') -eq '0')
        Report 'delete_source_legacy_1_1_shows_master_without_rewriting_ini' ([bool]($legacyOn -and $legacyIniKept)) ("legacyOn=$legacyOn iniKept=$legacyIniKept ini=" + (Read-IniKey 'delSource') + '/' + (Read-IniKey 'delWhenHasPass') + '/' + (Read-IniKey 'delIntermediate'))

        # 旧配置 0/1/0（仅密码删原包）：同样显示总开关开启 + 保留中间产物，不改写 ini
        Close-Settings $window; $window = $null
        Set-IniValue 'delSource' '0'; Set-IniValue 'delWhenHasPass' '1'; Set-IniValue 'delIntermediate' '0'
        $window = Open-Settings
        Select-Page $window '常规' '解压设置'
        $masterBox = Wait-Ui { Find-Element $window $masterLabel 'CheckBox' } '找不到总开关'
        $keepMidBox = Wait-Ui { Find-Element $window $keepMidLabel 'CheckBox' } '找不到保留中间产物选项'
        $keepOrigBox = Wait-Ui { Find-Element $window $keepOrigLabel 'CheckBox' } '找不到保留原压缩包选项'
        $legacyPassOn = ($masterBox.GetCurrentPattern($toggle).Current.ToggleState -eq [Windows.Automation.ToggleState]::On) -and
            ($keepMidBox.GetCurrentPattern($toggle).Current.ToggleState -eq [Windows.Automation.ToggleState]::On) -and
            ($keepOrigBox.GetCurrentPattern($toggle).Current.ToggleState -eq [Windows.Automation.ToggleState]::Off)
        Start-Sleep -Milliseconds 900
        $legacyPassIniKept = ((Read-IniKey 'delSource') -eq '0') -and ((Read-IniKey 'delWhenHasPass') -eq '1') -and ((Read-IniKey 'delIntermediate') -eq '0')
        Report 'delete_source_legacy_0_1_shows_master_without_rewriting_ini' ([bool]($legacyPassOn -and $legacyPassIniKept)) ("legacyPassOn=$legacyPassOn iniKept=$legacyPassIniKept ini=" + (Read-IniKey 'delSource') + '/' + (Read-IniKey 'delWhenHasPass') + '/' + (Read-IniKey 'delIntermediate'))

        # 从旧配置勾选「保留原压缩包」恢复基线 0/0/1（只回收中间产物），供后续行为联动用例使用
        $keepOrigBox = Wait-Ui { Find-Element $window $keepOrigLabel 'CheckBox' } '找不到保留原压缩包选项'
        $keepOrigBox.GetCurrentPattern($toggle).Toggle()
        $baselineOk = (Wait-IniKey 'delSource' '0') -and (Wait-IniKey 'delWhenHasPass' '0') -and (Wait-IniKey 'delIntermediate' '1')
        Report 'delete_source_restore_baseline_via_granularity' ([bool]$baselineOk) ("ini=" + (Read-IniKey 'delSource') + '/' + (Read-IniKey 'delWhenHasPass') + '/' + (Read-IniKey 'delIntermediate'))
    } catch {
        Report 'delete_source_master_ui_error' $false ($_.Exception.Message + ' @' + $_.InvocationInfo.ScriptLineNumber)
    }

    # 行为联动 1：UI 打开同名文件夹 -> CLI 输出应套压缩包名文件夹
    Select-Page $window '常规' '解压设置'
    $sameBox = Wait-Ui { Find-Element $window '解压到同名文件夹' 'CheckBox' } '找不到同名文件夹开关'
    if ((Read-IniKey 'extractToSameNameFolder') -eq '0') { $sameBox.GetCurrentPattern($toggle).Toggle(); [void](Wait-IniKey 'extractToSameNameFolder' '1') }
    Close-Settings $window; $window = $null
    $r1 = Invoke-WorkspaceCli 'same-name-on' @($multiZip)
    $sameOnOk = ($r1.Code -eq 0) -and (Test-Path -LiteralPath (Join-Path $r1.OutDir 'multi\a.txt')) -and (Test-Path -LiteralPath (Join-Path $r1.OutDir 'multi\b.txt'))
    Report 'switch_effect_same_name_on_via_ui' $sameOnOk ('exit=' + $r1.Code + ' files=' + ((@(Get-ChildItem -LiteralPath $r1.OutDir -Recurse -Force -ErrorAction SilentlyContinue | ForEach-Object { $_.FullName.Substring($r1.OutDir.Length + 1) })) -join ','))

    # 重开设置：开关必须保持开启；关闭后 CLI 不再套文件夹
    $window = Open-Settings
    Select-Page $window '常规' '解压设置'
    $sameBox = Wait-Ui { Find-Element $window '解压到同名文件夹' 'CheckBox' } '重开后找不到同名文件夹开关'
    $persistedOn = ($sameBox.GetCurrentPattern($toggle).Current.ToggleState -eq [Windows.Automation.ToggleState]::On)
    Report 'switch_persists_after_reopen' $persistedOn ''
    $sameBox.GetCurrentPattern($toggle).Toggle()
    [void](Wait-IniKey 'extractToSameNameFolder' '0')
    Close-Settings $window; $window = $null
    $r2 = Invoke-WorkspaceCli 'same-name-off' @($multiZip)
    $sameOffOk = ($r2.Code -eq 0) -and (Test-Path -LiteralPath (Join-Path $r2.OutDir 'a.txt')) -and (Test-Path -LiteralPath (Join-Path $r2.OutDir 'b.txt')) -and !(Test-Path -LiteralPath (Join-Path $r2.OutDir 'multi'))
    Report 'switch_effect_same_name_off_via_ui' $sameOffOk ('exit=' + $r2.Code)

    # 行为联动 2：UI 关闭 embeddedAuto -> 伪装后缀包失败；再开启 -> 成功
    $window = Open-Settings
    Select-Page $window '常规' '解压设置'
    $embBox = Wait-Ui { Find-Element $window '自动识别压缩包格式（忽略扩展名）' 'CheckBox' } '找不到自动识别开关'
    if ((Read-IniKey 'embeddedAuto') -eq '1') { $embBox.GetCurrentPattern($toggle).Toggle(); [void](Wait-IniKey 'embeddedAuto' '0') }
    Close-Settings $window; $window = $null
    $r3 = Invoke-WorkspaceCli 'embedded-off' @($disguised)
    $embOffOk = ($r3.Code -eq 1) -and !(Test-Path -LiteralPath (Join-Path $r3.OutDir 'a.txt'))
    Report 'switch_effect_embedded_off_via_ui' $embOffOk ('exit=' + $r3.Code)

    $window = Open-Settings
    Select-Page $window '常规' '解压设置'
    $embBox = Wait-Ui { Find-Element $window '自动识别压缩包格式（忽略扩展名）' 'CheckBox' } '重开后找不到自动识别开关'
    $embBox.GetCurrentPattern($toggle).Toggle()
    [void](Wait-IniKey 'embeddedAuto' '1')
    Close-Settings $window; $window = $null
    $r4 = Invoke-WorkspaceCli 'embedded-on' @($disguised)
    $embOnOk = ($r4.Code -eq 0) -and (Test-Path -LiteralPath (Join-Path $r4.OutDir 'a.txt')) -and (Test-Path -LiteralPath (Join-Path $r4.OutDir 'b.txt'))
    Report 'switch_effect_embedded_on_via_ui' $embOnOk ('exit=' + $r4.Code)
} catch {
    Report 'settings_switches_ui_unexpected_error' $false ($_.Exception.Message + ' @' + $_.InvocationInfo.ScriptLineNumber)
} finally {
    try { Close-Settings $window } catch { }
    foreach ($p in Get-WorkspaceProcesses) { try { $p.Kill() } catch { } }
}
if ($failed -gt 0) { exit 1 }
exit 0
