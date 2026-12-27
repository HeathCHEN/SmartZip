# 定向界面验证（Win11 测试机 SmartZipTest11 交互桌面，powershell -STA）：
# 设置 → 任务日志 → 命令行参考页面：新增 info/plan/list/t(checks)/xhere/xto/--password/
# --result 退出码与 JSON 提示、无头安全说明；明暗主题、长命令换行、滚动、搜索、复制按钮反馈
# 以及「复制调用指南」剪贴板内容（含最新 SmartZip-Agent.md 全文）。只使用隔离工作区。
param(
    [Parameter(Mandatory)][string]$Package,
    [string]$OutDir = ''
)
$ErrorActionPreference = 'Stop'
# 统一隔离 LOCALAPPDATA/TEMP，测试不得写入真实用户预览缓存目录。
. (Join-Path $PSScriptRoot 'isolate-test-env.ps1')
$null = Initialize-TestIsolation -Name 'test-cli-reference-ui'
# 测试夹具删除走永久删除，避免污染真实回收站（产品正常运行时无此变量）。
$env:SMARTZIP_TEST_PERMANENT_DELETE = '1'
$packagePath = (Resolve-Path -LiteralPath $Package).Path
if (!$OutDir) { $OutDir = Join-Path ([IO.Path]::GetTempPath()) ('sz-cli-ref-ui-' + [guid]::NewGuid().ToString('N')) }
$OutDir = [IO.Path]::GetFullPath($OutDir)
if (Test-Path -LiteralPath $OutDir) { Remove-Item -LiteralPath $OutDir -Recurse -Force }
New-Item -ItemType Directory -Path $OutDir -Force | Out-Null
$shots = Join-Path $OutDir 'shots'
New-Item -ItemType Directory -Path $shots -Force | Out-Null
$logLines = New-Object System.Collections.Generic.List[string]
$script:failed = 0
function Log([string]$message) { $logLines.Add($message); Write-Output $message }
function Report([string]$name, [bool]$ok, [string]$detail) {
    $tag = if ($ok) { 'PASS' } else { 'FAIL' }
    Log ("CASE|$name|" + $tag + "|$detail")
    if (!$ok) { $script:failed++ }
}

$ws = Join-Path $OutDir 'workspace'
New-Item -ItemType Directory -Path $ws -Force | Out-Null
foreach ($name in @('SmartZip.exe', 'SmartZip.Settings.exe', 'ico.ico', 'SmartZip-Agent.md')) {
    $src = Join-Path $packagePath $name
    if (Test-Path -LiteralPath $src) { Copy-Item -LiteralPath $src (Join-Path $ws $name) -Force }
}
if (Test-Path -LiteralPath (Join-Path $packagePath '7-zip')) {
    Copy-Item -LiteralPath (Join-Path $packagePath '7-zip') (Join-Path $ws '7-zip') -Recurse -Force
}
$exe = Join-Path $ws 'SmartZip.exe'
$settingsExe = Join-Path $ws 'SmartZip.Settings.exe'
$iniPath = Join-Path $ws 'SmartZip.ini'
$localAppData = Join-Path $OutDir 'localappdata'
New-Item -ItemType Directory -Path $localAppData -Force | Out-Null
$dataDir = Join-Path $localAppData 'SmartZip'
New-Item -ItemType Directory -Path $dataDir -Force | Out-Null
$env:LOCALAPPDATA = $localAppData
. (Join-Path $PSScriptRoot 'watch-test-session.ps1'); Start-SmartZipWatchTestSession
$enc = New-Object System.Text.UTF8Encoding($false)
$docPath = Join-Path $ws 'SmartZip-Agent.md'
$docText = if (Test-Path -LiteralPath $docPath) { [IO.File]::ReadAllText($docPath, [Text.Encoding]::UTF8) } else { '' }

function Write-Ini([string]$appearance) {
    $lines = @(
        '[set]',
        ('zipDir=' + (Join-Path $ws '7-zip')),
        'autoUpdate=0', 'resultNotify=0', 'openFolderAfter=0', 'mojibakeFix=0',
        'cmdLog=0', 'logLevel=0', 'watchEnabled=0', 'compactSettings=0',
        ('appearance=' + $appearance)
    ) -join "`r`n"
    [IO.File]::WriteAllText($iniPath, $lines + "`r`n", $enc)
}

Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes, WindowsBase, System.Drawing, System.Windows.Forms
Add-Type @'
using System;
using System.Runtime.InteropServices;
public static class SzCliRefUiNative {
    [DllImport("user32.dll")] public static extern bool PrintWindow(IntPtr window, IntPtr context, uint flags);
    [DllImport("user32.dll")] public static extern bool MoveWindow(IntPtr window, int x, int y, int width, int height, bool repaint);
    [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr hWnd);
}
'@

$types = [Windows.Automation.TreeScope]
$uia = [Windows.Automation.AutomationElement]
$invoke = [Windows.Automation.InvokePattern]::Pattern
$valuePattern = [Windows.Automation.ValuePattern]::Pattern
$windowPattern = [Windows.Automation.WindowPattern]::Pattern
$expand = [Windows.Automation.ExpandCollapsePattern]::Pattern
$scrollPattern = [Windows.Automation.ScrollPattern]::Pattern
$scrollItemPattern = [Windows.Automation.ScrollItemPattern]::Pattern

function Find-ByName($parent, [string]$name, $controlType = $null) {
    if (!$parent) { return }
    $match = [Windows.Automation.PropertyCondition]::new($uia::NameProperty, $name)
    if ($controlType) {
        $type = [Windows.Automation.PropertyCondition]::new($uia::ControlTypeProperty, $controlType)
        $match = [Windows.Automation.AndCondition]::new($match, $type)
    }
    try { $parent.FindFirst($types::Descendants, $match) } catch [Windows.Automation.ElementNotAvailableException] { }
}
function Wait-Ui([scriptblock]$probe, [string]$message, [int]$seconds = 12) {
    $until = (Get-Date).AddSeconds($seconds)
    do {
        try { $result = & $probe; if ($result) { return $result } } catch [Windows.Automation.ElementNotAvailableException] { }
        Start-Sleep -Milliseconds 120
    } while ((Get-Date) -lt $until)
    throw $message
}
function Read-Window([string]$name) {
    foreach ($process in @(Get-Process SmartZip.Settings -ErrorAction SilentlyContinue | Where-Object {
        try { $_.Path -eq $settingsExe } catch { $false }
    })) {
        $nameMatch = [Windows.Automation.PropertyCondition]::new($uia::NameProperty, $name)
        $processMatch = [Windows.Automation.PropertyCondition]::new($uia::ProcessIdProperty, $process.Id)
        $windowMatch = [Windows.Automation.PropertyCondition]::new($uia::ControlTypeProperty, [Windows.Automation.ControlType]::Window)
        $match = [Windows.Automation.AndCondition]::new($nameMatch, $processMatch, $windowMatch)
        try {
            $window = $uia::RootElement.FindFirst($types::Children, $match)
            if ($window) { return $window }
        } catch [Windows.Automation.ElementNotAvailableException] { }
    }
}
function Wait-Settings([int]$seconds = 15) {
    return Wait-Ui {
        $candidate = Read-Window 'SmartZip 设置'
        if ($candidate) {
            foreach ($probe in @(
                @('启用下载目录监视', [Windows.Automation.ControlType]::CheckBox),
                @('导出配置', [Windows.Automation.ControlType]::Button)
            )) {
                $control = Find-ByName $candidate $probe[0] $probe[1]
                if ($control -and $control.Current.IsEnabled) { return $candidate }
            }
        }
    } '设置窗口未加载' $seconds
}
function Select-Page($window, [string]$page, [string]$group = '') {
    if ($group) {
        $expander = Wait-Ui { Find-ByName $window $group ([Windows.Automation.ControlType]::Expander) } "找不到分组 $group"
        try {
            if ($expander.GetCurrentPattern($expand).Current.ExpandCollapseState -eq [Windows.Automation.ExpandCollapseState]::Collapsed) {
                $expander.GetCurrentPattern($expand).Expand()
            }
        } catch { }
    }
    $button = Wait-Ui { $e = Find-ByName $window $page ([Windows.Automation.ControlType]::Button); if ($e -and $e.Current.IsEnabled) { $e } } "找不到页面按钮 $page"
    $button.GetCurrentPattern($invoke).Invoke()
}
function Get-TextElements($window) {
    $texts = New-Object System.Collections.Generic.List[object]
    try {
        $cond = [Windows.Automation.PropertyCondition]::new($uia::ControlTypeProperty, [Windows.Automation.ControlType]::Text)
        $all = $window.FindAll($types::Descendants, $cond)
        foreach ($el in $all) {
            try {
                $n = $el.Current.Name
                if ($n) {
                    $r = $el.Current.BoundingRectangle
                    $texts.Add([pscustomobject]@{ Name = $n; Left = $r.Left; Top = $r.Top; Right = $r.Right; Bottom = $r.Bottom; Width = $r.Width; Height = $r.Height })
                }
            } catch { }
        }
    } catch { }
    return $texts
}
function PageContainsText($window, [string]$needle) {
    foreach ($t in (Get-TextElements $window)) {
        if ($t.Name.Contains($needle)) { return $true }
    }
    return $false
}
function Save-Window($window, [string]$name) {
    $rect = $window.Current.BoundingRectangle
    $bitmap = [Drawing.Bitmap]::new([Math]::Max(1, [int]$rect.Width), [Math]::Max(1, [int]$rect.Height))
    $graphics = [Drawing.Graphics]::FromImage($bitmap)
    try {
        $context = $graphics.GetHdc()
        try {
            if (![SzCliRefUiNative]::PrintWindow([IntPtr]$window.Current.NativeWindowHandle, $context, 2)) { throw "截图失败 $name" }
        } finally { $graphics.ReleaseHdc($context) }
        $bitmap.Save((Join-Path $shots $name), [Drawing.Imaging.ImageFormat]::Png)
    } finally { $graphics.Dispose(); $bitmap.Dispose() }
}
function Is-OnScreen($window, $element) {
    if (!$element) { return $false }
    try {
        if ($element.Current.IsOffscreen) { return $false }
        $r = $element.Current.BoundingRectangle
        $w = $window.Current.BoundingRectangle
        return $r.Width -gt 0 -and $r.Height -gt 0 -and $r.Bottom -gt $w.Top -and $r.Top -lt $w.Bottom -and
            $r.Right -gt $w.Left -and $r.Left -lt $w.Right
    } catch { return $false }
}
function Get-ScrollViewer($window) {
    return Find-ByName $window '关于设置'
}
function Scroll-BringIntoView($window, [string]$headingName) {
    $heading = Wait-Ui { Find-ByName $window $headingName ([Windows.Automation.ControlType]::Text) } "找不到标题 $headingName" 8
    try {
        $heading.GetCurrentPattern($scrollItemPattern).ScrollIntoView()
        Start-Sleep -Milliseconds 350
        if (Is-OnScreen $window $heading) { return $true }
    } catch { }
    $viewer = Get-ScrollViewer $window
    if ($viewer) {
        try {
            $sp = $viewer.GetCurrentPattern($scrollPattern)
            foreach ($pct in @(0, 10, 20, 30, 40, 50, 60, 70, 80, 90, 100)) {
                $sp.SetScrollPercent([Windows.Automation.ScrollPattern]::NoScroll, $pct)
                Start-Sleep -Milliseconds 200
                if (Is-OnScreen $window $heading) { return $true }
            }
        } catch { }
    }
    return $false
}
function Scroll-ContainsIntoView($window, [string]$needle) {
    $cond = [Windows.Automation.PropertyCondition]::new($uia::ControlTypeProperty, [Windows.Automation.ControlType]::Text)
    $all = $window.FindAll($types::Descendants, $cond)
    foreach ($el in $all) {
        try {
            if ($el.Current.Name.Contains($needle)) {
                try {
                    $el.GetCurrentPattern($scrollItemPattern).ScrollIntoView()
                    Start-Sleep -Milliseconds 350
                    if (Is-OnScreen $window $el) { return $true }
                } catch { }
            }
        } catch { }
    }
    $viewer = Get-ScrollViewer $window
    if ($viewer) {
        try {
            $sp = $viewer.GetCurrentPattern($scrollPattern)
            foreach ($pct in @(0, 10, 20, 30, 40, 50, 60, 70, 80, 90, 100)) {
                $sp.SetScrollPercent([Windows.Automation.ScrollPattern]::NoScroll, $pct)
                Start-Sleep -Milliseconds 200
                if (Is-OnScreen $window (Find-ByName $window $needle ([Windows.Automation.ControlType]::Text))) { return $true }
            }
        } catch { }
    }
    return $false
}
function Test-PageContent($window, [string]$theme) {
    $expectedHeadings = @('AI Agent 集成', '输出位置与命名', '解压', '只读查询与检查（无头）', '检测与探测（无头）', '复制、压缩与打开', '无头安全与结果 JSON', '串联命令')
    $missingHeadings = @($expectedHeadings | Where-Object { !(Find-ByName $window $_ ([Windows.Automation.ControlType]::Text)) })
    $expectedTexts = @(
        'SmartZip.exe info',
        'SmartZip.exe info "--result=D:\Output\info.json"',
        'SmartZip.exe plan "--result=D:\Output\plan.json"',
        'SmartZip.exe list --limit=200',
        'SmartZip.exe list "--password=示例密码"',
        'SmartZip.exe t --notify=off "--result=D:\Output\check.json"',
        'SmartZip.exe xhere --notify=off --open-folder=off --mojibake=off',
        'SmartZip.exe xto "C:\资料\待解压.zip"',
        'SmartZip.exe detect "C:\docs\sample.zip" "C:\资料\待解压.part1.rar"',
        'SmartZip.exe detect --verify=on "--result=D:\Output\detect.json"',
        'SmartZip.exe detect --encoding=on --deep=on "C:\资料\外层.zip"',
        'SmartZip.exe detect --precheck=on "--precheck-dir=D:\Output"',
        'detect 顶层 items[]',
        'detect 不写任务日志/不更新上次密码',
        '--result 支持 x、a、copy、t、list、detect、plan、info',
        '退出码：0 全部成功，1 有任务失败/跳过/取消或 detect 有 partial/failed，2 参数或输入错误，3 结果文件写入失败',
        'tasks[].checks',
        'tasks[].listing.entries',
        '--notify=off --open-folder=off --mojibake=off',
        '未带 --code-page 的 xc 需要桌面交互',
        '--password=本次密码',
        'SmartZip-Agent.md'
    )
    $missingTexts = @($expectedTexts | Where-Object { !(PageContainsText $window $_) })
    $button = Find-ByName $window '复制调用指南' ([Windows.Automation.ControlType]::Button)
    $viewer = Get-ScrollViewer $window
    $texts = @(Get-TextElements $window)
    $examples = @($texts | Where-Object { $_.Name.StartsWith('SmartZip.exe ') })
    $viewerRect = if ($viewer) { $viewer.Current.BoundingRectangle } else { $window.Current.BoundingRectangle }
    $clipped = @()
    $wrapped = 0
    foreach ($ex in $examples) {
        if ($ex.Width -le 0 -or $ex.Height -lt 14) { $clipped += ("zero:" + $ex.Name) }
        if ($ex.Right -gt ($viewerRect.Right + 2.5)) { $clipped += ("right:" + [int]$ex.Right + ">" + [int]$viewerRect.Right + ":" + $ex.Name) }
        if ($ex.Height -ge 28) { $wrapped++ }
    }
    $ok = $missingHeadings.Count -eq 0 -and $missingTexts.Count -eq 0 -and $button -and $viewer -and
        $examples.Count -ge 15 -and $clipped.Count -eq 0 -and $wrapped -ge 1
    Report ("cli_reference_page_content_and_wrap_" + $theme) ([bool]$ok) (
        "[$theme] headings=$($expectedHeadings.Count - $missingHeadings.Count)/$($expectedHeadings.Count) texts=$($expectedTexts.Count - $missingTexts.Count)/$($expectedTexts.Count) " +
        "examples=$($examples.Count) wrapped=$wrapped clipped=$($clipped.Count) viewerWidth=$([int]$viewerRect.Width) button=$([bool]$button) " +
        "missingHeadings=[" + ($missingHeadings -join ',') + "] missingTexts=[" + ($missingTexts -join ';') + "] clipped=[" + ($clipped -join ';') + "]")
    return $examples
}
function Start-SmartZip { return Start-Process -FilePath $exe -WorkingDirectory $ws -PassThru -WindowStyle Hidden }
function Close-Settings($window) {
    if ($window) { try { $window.GetCurrentPattern($windowPattern).Close() } catch { } }
    $until = (Get-Date).AddSeconds(5)
    while ((Get-Date) -lt $until -and (Read-Window 'SmartZip 设置')) { Start-Sleep -Milliseconds 150 }
    Get-Process SmartZip, SmartZip.Settings -ErrorAction SilentlyContinue | Where-Object {
        try { $_.Path -eq $exe -or $_.Path -eq $settingsExe } catch { $false }
    } | ForEach-Object { try { if (!$_.HasExited) { $_.Kill() } } catch { } }
    Start-Sleep -Milliseconds 400
}

$window = $null
try {
    # ================= 浅色主题 =================
    Write-Ini 'light'
    $hostProc = Start-SmartZip
    $window = Wait-Settings 18
    [void][SzCliRefUiNative]::MoveWindow([IntPtr]$window.Current.NativeWindowHandle, 80, 40, 1000, 820, $true)
    Start-Sleep -Milliseconds 500
    Select-Page $window '关于'
    $cliToggle = Wait-Ui { Find-ByName $window '展开命令行参考' ([Windows.Automation.ControlType]::Button) } '关于页找不到展开命令行参考按钮' 8
    $cliToggle.GetCurrentPattern($invoke).Invoke()
    $null = Wait-Ui { Find-ByName $window '只读查询与检查（无头）' ([Windows.Automation.ControlType]::Text) } '关于页命令行参考未展开' 12
    Start-Sleep -Milliseconds 300
    $examplesLight = @(Test-PageContent $window 'light')
    $null = Scroll-BringIntoView $window 'AI Agent 集成'
    Save-Window $window 'cli-ref-light-top.png'
    $null = Scroll-BringIntoView $window '用本次密码静默解压加密包'
    Save-Window $window 'cli-ref-light-readonly.png'
    $null = Scroll-BringIntoView $window '解压空间与同名项预检（--precheck）'
    Save-Window $window 'cli-ref-light-detect.png'
    $null = Scroll-ContainsIntoView $window '--result 支持 x、a、copy、t、list、detect、plan、info'
    Save-Window $window 'cli-ref-light-safety.png'
    $null = Scroll-BringIntoView $window '串联命令'
    Save-Window $window 'cli-ref-light-bottom.png'

    # 滚动：可纵向滚动、滚到底部可见「串联命令」，滚回顶部
    $viewer = Get-ScrollViewer $window
    $scrollOk = $false
    try {
        $sp = $viewer.GetCurrentPattern($scrollPattern)
        $scrollOk = $sp.Current.VerticallyScrollable
        $sp.SetScrollPercent([Windows.Automation.ScrollPattern]::NoScroll, 100)
        Start-Sleep -Milliseconds 350
        $bottomHeading = Find-ByName $window '串联命令' ([Windows.Automation.ControlType]::Text)
        $footerHint = Find-ByName $window '示例路径 C:\docs' ([Windows.Automation.ControlType]::Text)
        $bottomVisible = Is-OnScreen $window $bottomHeading
        $sp.SetScrollPercent([Windows.Automation.ScrollPattern]::NoScroll, 0)
        Start-Sleep -Milliseconds 350
        $topVisible = Is-OnScreen $window (Find-ByName $window 'AI Agent 集成' ([Windows.Automation.ControlType]::Text))
    } catch { $bottomVisible = $false; $topVisible = $false }
    Report 'cli_reference_page_vertical_scroll' ($scrollOk -and $bottomVisible -and $topVisible) (
        "scrollable=$scrollOk bottomVisible=$bottomVisible topVisible=$topVisible")

    # 窄窗下长命令继续换行且不横向溢出
    [void][SzCliRefUiNative]::MoveWindow([IntPtr]$window.Current.NativeWindowHandle, 80, 40, 820, 760, $true)
    Start-Sleep -Milliseconds 500
    $narrowViewer = Get-ScrollViewer $window
    $nr = $narrowViewer.Current.BoundingRectangle
    $narrowTexts = @(Get-TextElements $window)
    $narrowExamples = @($narrowTexts | Where-Object { $_.Name.StartsWith('SmartZip.exe ') })
    $narrowClipped = @($narrowExamples | Where-Object { $_.Width -le 0 -or $_.Right -gt ($nr.Right + 2.5) })
    $narrowWrapped = @($narrowExamples | Where-Object { $_.Height -ge 28 }).Count
    Report 'cli_reference_page_narrow_wrap' ($narrowClipped.Count -eq 0 -and $narrowWrapped -ge 1 -and $narrowExamples.Count -ge 15) (
        "viewerWidth=$([int]$nr.Width) examples=$($narrowExamples.Count) wrapped=$narrowWrapped clipped=$($narrowClipped.Count)")
    [void][SzCliRefUiNative]::MoveWindow([IntPtr]$window.Current.NativeWindowHandle, 80, 40, 1000, 820, $true)
    Start-Sleep -Milliseconds 400

    # 搜索设置：搜索「命令行参考」仍能定位页面，随后清空恢复
    $searchBox = Wait-Ui { Find-ByName $window '搜索设置' ([Windows.Automation.ControlType]::Edit) } '找不到搜索设置框' 8
    $searchBox.GetCurrentPattern($valuePattern).SetValue('命令行参考')
    Start-Sleep -Milliseconds 500
    $searchRoot = [Windows.Automation.AutomationElement]::RootElement
    $searchList = Wait-Ui { Find-ByName $searchRoot '设置搜索结果' ([Windows.Automation.ControlType]::List) } '搜索设置结果列表未出现' 6
    $searchItem = Find-ByName $searchList '命令行参考' ([Windows.Automation.ControlType]::ListItem)
    $searchOk = [bool]$searchItem
    $searchBox.GetCurrentPattern($valuePattern).SetValue('')
    Start-Sleep -Milliseconds 300
    Report 'cli_reference_page_search_settings' ([bool]$searchOk) ("searchResult=$([bool]$searchItem)")

    # 复制调用指南：状态反馈 + 剪贴板内容为最新（含新命令示例与最新 SmartZip-Agent.md 全文）
    $copyButton = Wait-Ui { Find-ByName $window '复制调用指南' ([Windows.Automation.ControlType]::Button) } '找不到复制调用指南按钮' 8
    $copyButton.GetCurrentPattern($invoke).Invoke()
    $statusShown = Wait-Ui {
        $texts = Get-TextElements $window
        @($texts | Where-Object { $_.Name -eq '已复制 SmartZip 调用指南。' }).Count -gt 0
    } '复制后没有显示状态反馈' 6
    Start-Sleep -Milliseconds 200
    $clip = ''
    try { $clip = [Windows.Forms.Clipboard]::GetText() } catch { }
    $clipChecks = @(
        '===== SmartZip-Agent.md（完整 AI 命令行参考）=====',
        '# SmartZip 命令行说明（供 AI Agent 使用）',
        '本文件是 SmartZip 的 **AI Agent 命令行参考**',
        '### 2.6 列目录选项：',
        '### 2.7 检测与探测选项：',
        '--password=<密码>',
        'tasks[].checks',
        '## 7. 常见坑与注意事项',
        '不可恢复，调用前确认用户意图。',
        '查询版本与环境信息（info，无头）',
        '检测分卷是否齐全、是否含隐藏压缩包（detect）',
        "-ArgumentList 'info' -Wait",
        "-ArgumentList 'list --limit=200",
        "-ArgumentList 'detect --verify=on",
        "-ArgumentList 'xhere --notify=off",
        '--password=示例密码',
        '无头安全原则'
    )
    $missingClip = @($clipChecks | Where-Object { $clip.IndexOf($_, [StringComparison]::Ordinal) -lt 0 })
    $clipNorm = $clip.Replace("`r`n", "`n")
    $docNorm = $docText.Replace("`r`n", "`n").TrimEnd()
    $docTailOk = $docText.Length -gt 5000 -and $clipNorm.Contains($docNorm)
    $copyOk = $statusShown -and $clip.Length -gt 15000 -and $missingClip.Count -eq 0 -and $docTailOk
    Report 'copy_button_feedback_and_latest_guide_content' ([bool]$copyOk) (
        "statusShown=$statusShown clipLength=$($clip.Length) docLength=$($docText.Length) docTail=$docTailOk " +
        "missing=[" + ($missingClip -join ';') + "]")
    $null = Scroll-BringIntoView $window 'AI Agent 集成'
    Save-Window $window 'cli-ref-light-copy-feedback.png'
    Close-Settings $window
    $window = $null

    # ================= 暗色主题 =================
    Write-Ini 'dark'
    $hostProc = Start-SmartZip
    $window = Wait-Settings 18
    [void][SzCliRefUiNative]::MoveWindow([IntPtr]$window.Current.NativeWindowHandle, 80, 40, 1000, 820, $true)
    Start-Sleep -Milliseconds 500
    Select-Page $window '关于'
    $cliToggleDark = Wait-Ui { Find-ByName $window '展开命令行参考' ([Windows.Automation.ControlType]::Button) } '暗色关于页找不到展开命令行参考按钮' 8
    $cliToggleDark.GetCurrentPattern($invoke).Invoke()
    $null = Wait-Ui { Find-ByName $window '只读查询与检查（无头）' ([Windows.Automation.ControlType]::Text) } '暗色关于页命令行参考未展开' 12
    Start-Sleep -Milliseconds 300
    $examplesDark = @(Test-PageContent $window 'dark')
    $null = Scroll-BringIntoView $window 'AI Agent 集成'
    Save-Window $window 'cli-ref-dark-top.png'
    $null = Scroll-BringIntoView $window '用本次密码静默解压加密包'
    Save-Window $window 'cli-ref-dark-readonly.png'
    $null = Scroll-BringIntoView $window '解压空间与同名项预检（--precheck）'
    Save-Window $window 'cli-ref-dark-detect.png'
    $null = Scroll-ContainsIntoView $window '--result 支持 x、a、copy、t、list、detect、plan、info'
    Save-Window $window 'cli-ref-dark-safety.png'
    $null = Scroll-BringIntoView $window '串联命令'
    Save-Window $window 'cli-ref-dark-bottom.png'
    # 暗色下复制按钮仍可用并显示反馈
    $copyDark = Wait-Ui { Find-ByName $window '复制调用指南' ([Windows.Automation.ControlType]::Button) } '暗色下找不到复制按钮' 8
    $copyDark.GetCurrentPattern($invoke).Invoke()
    $darkStatus = Wait-Ui {
        @(Get-TextElements $window | Where-Object { $_.Name -eq '已复制 SmartZip 调用指南。' }).Count -gt 0
    } '暗色下复制后没有状态反馈' 6
    Report 'cli_reference_dark_copy_feedback' ([bool]$darkStatus) ("status=$darkStatus")
    Close-Settings $window
    $window = $null
} catch {
    Report 'unexpected_error' $false $_.Exception.ToString()
} finally {
    if ($window) { try { Close-Settings $window } catch { } }
    Get-Process SmartZip, SmartZip.Settings -ErrorAction SilentlyContinue | Where-Object {
        try { $_.Path -eq $exe -or $_.Path -eq $settingsExe } catch { $false }
    } | ForEach-Object { try { if (!$_.HasExited) { $_.Kill() } } catch { } }
    $resultPath = Join-Path $OutDir 'cli-reference-ui.log'
    [IO.File]::WriteAllText($resultPath, (($logLines -join "`r`n") + "`r`n"), (New-Object System.Text.UTF8Encoding($true)))
}
if ($script:failed -gt 0) { exit 1 }
exit 0
