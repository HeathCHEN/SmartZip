[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Package,
    [Parameter(Mandatory)][string]$Workspace,
    [string]$ScreenshotDir,
    [string]$OnlyCase = ''
)

$ErrorActionPreference = 'Stop'
# 统一隔离 LOCALAPPDATA/TEMP，测试不得写入真实用户预览缓存目录。
. (Join-Path $PSScriptRoot 'isolate-test-env.ps1')
$null = Initialize-TestIsolation -Name 'selftest-ui'
# 测试夹具删除走永久删除，避免污染真实回收站（产品正常运行时无此变量）。
$env:SMARTZIP_TEST_PERMANENT_DELETE = '1'
$packagePath = (Resolve-Path -LiteralPath $Package).Path
$workspacePath = (New-Item -ItemType Directory -Path $Workspace).FullName
$exe = Join-Path $workspacePath 'SmartZip.UiTest.exe'
$settingsExe = Join-Path $workspacePath 'SmartZip.Settings.exe'
$iniPath = Join-Path $workspacePath 'SmartZip.ini'
$lines = [Environment]::NewLine
$archivePassword = 'DemoArchive630'
$vaultPassword = 'VaultTest321'
# 外观自动档用可注入时钟验证 07:00 / 19:00 边界，不改本机系统时间：设置进程读取这个文件。
$clockFile = Join-Path $workspacePath 'appearance-clock.txt'
Set-Content -LiteralPath $clockFile -Value '2026-12-11T12:00:00' -Encoding Ascii
$env:SMARTZIP_CLOCK_FILE = $clockFile
$env:SMARTZIP_THEME_TICK_MS = '300'
. (Join-Path $PSScriptRoot 'watch-test-session.ps1'); Start-SmartZipWatchTestSession
# 路径检查超时缩短到 1.5s，只为让不可达 UNC 用例在 UI 测试等待时间内快速显示超时原因。
# 生产默认值不受影响（网络路径 12 秒）。
$env:SMARTZIP_PATHCHECK_TIMEOUT_MS = '1500'
Copy-Item -LiteralPath (Join-Path $packagePath 'SmartZip.exe') -Destination $exe
Copy-Item -LiteralPath (Join-Path $packagePath 'SmartZip.Settings.exe') -Destination $settingsExe

Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes, WindowsBase, System.Drawing, System.Windows.Forms
Add-Type @'
using System;
using System.Runtime.InteropServices;
using System.Text;
public static class SmartZipUiTest {
    public delegate bool ChildCallback(IntPtr child, IntPtr context);
    public delegate bool EnumWindowsProc(IntPtr h, IntPtr l);
    [DllImport("user32.dll")] public static extern bool EnumWindows(EnumWindowsProc cb, IntPtr l);
    [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern int GetWindowText(IntPtr h, StringBuilder s, int n);
    public static IntPtr FindWindowByTitle(string title) {
        IntPtr found = IntPtr.Zero;
        EnumWindows((h, l) => { if (!IsWindowVisible(h)) return true; var sb = new StringBuilder(512); GetWindowText(h, sb, 512); if (sb.ToString() == title) { found = h; return false; } return true; }, IntPtr.Zero);
        return found;
    }
    [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr window);
    [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] public static extern bool PrintWindow(IntPtr window, IntPtr context, uint flags);
    [DllImport("user32.dll")] public static extern bool PostMessage(IntPtr window, uint message, IntPtr wparam, IntPtr lparam);
    [DllImport("user32.dll")] public static extern bool SetWindowPos(IntPtr window, IntPtr after, int x, int y, int width, int height, uint flags);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern IntPtr SendMessage(IntPtr window, uint message, IntPtr wparam, string value);
    [DllImport("user32.dll")] private static extern bool EnumChildWindows(IntPtr window, ChildCallback callback, IntPtr context);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] private static extern int GetClassName(IntPtr window, StringBuilder name, int capacity);
    public static IntPtr FileNameInput(IntPtr window) {
        IntPtr edit = IntPtr.Zero;
        EnumChildWindows(window, (child, context) => {
            var name = new StringBuilder(32);
            GetClassName(child, name, name.Capacity);
            if (name.ToString() != "Edit") return true;
            edit = child;
            return false;
        }, IntPtr.Zero);
        return edit;
    }
}
'@

$sevenZip = Join-Path $packagePath '7-zip/7z.exe'
$baseline = @(
    '[set]', ('zipDir=' + (Split-Path -Parent $sevenZip)), 'autoUpdate=0', 'resultNotify=0',
    'openFolderAfter=0', 'cmdLog=1', 'logLevel=5', '[password]', "1=$archivePassword", '2=第二条样例',
    '[passwordSort]', '1=5', '2=2', '[passwordCategories]', 'lastId=1', '1=示例分类', '[passwordCategory]', '1=1'
) -join $lines
[IO.File]::WriteAllText($iniPath, $baseline + $lines, [Text.Encoding]::Unicode)
$demo = (New-Item -ItemType Directory -Path (Join-Path $workspacePath '示例资料')).FullName
$docs = (New-Item -ItemType Directory -Path (Join-Path $demo '文档')).FullName
[IO.File]::WriteAllText((Join-Path $demo '说明.txt'), 'SmartZip example')
[IO.File]::WriteAllText((Join-Path $docs '安装指南.txt'), 'Install example')
$publicZip = Join-Path $workspacePath '示例资料.zip'
$secretZip = Join-Path $workspacePath '加密示例.7z'
& $sevenZip a -tzip $publicZip (Join-Path $demo '*') | Out-Null
if ($LASTEXITCODE -ne 0) { throw '无法创建预览用 ZIP' }
& $sevenZip a -t7z -mhe=on "-p$archivePassword" $secretZip (Join-Path $demo '*') | Out-Null
if ($LASTEXITCODE -ne 0) { throw '无法创建加密测试压缩包' }

$types = [Windows.Automation.TreeScope]
$uia = [Windows.Automation.AutomationElement]
$invoke = [Windows.Automation.InvokePattern]::Pattern
$expand = [Windows.Automation.ExpandCollapsePattern]::Pattern
$toggle = [Windows.Automation.TogglePattern]::Pattern
$valuePattern = [Windows.Automation.ValuePattern]::Pattern
$failed = 0

function Find-Element($parent, [string]$name, [string]$class = '') {
    if (!$parent) { return }
    $match = [Windows.Automation.PropertyCondition]::new($uia::NameProperty, $name)
    if ($class) {
        $type = [Windows.Automation.PropertyCondition]::new($uia::ClassNameProperty, $class)
        $match = [Windows.Automation.AndCondition]::new($match, $type)
    }
    try { $parent.FindFirst($types::Descendants, $match) } catch [Windows.Automation.ElementNotAvailableException] { }
}

function Wait-Ui([scriptblock]$probe, [string]$message) {
    $until = (Get-Date).AddSeconds(12)
    do {
        try {
            $result = & $probe
            if ($result) { return $result }
        } catch [Windows.Automation.ElementNotAvailableException] { }
        Start-Sleep -Milliseconds 100
    } while ((Get-Date) -lt $until)
    throw $message
}

function Read-Window([string]$name, [int]$exceptPid = 0) {
    foreach ($process in @(Get-Process SmartZip.Settings -ErrorAction SilentlyContinue | Where-Object { $_.Id -ne $exceptPid -and $_.Path -eq $settingsExe })) {
        $nameMatch = [Windows.Automation.PropertyCondition]::new($uia::NameProperty, $name)
        $processMatch = [Windows.Automation.PropertyCondition]::new($uia::ProcessIdProperty, $process.Id)
        $windowMatch = [Windows.Automation.PropertyCondition]::new($uia::ControlTypeProperty, [Windows.Automation.ControlType]::Window)
        $match = [Windows.Automation.AndCondition]::new($nameMatch, $processMatch, $windowMatch)
        $window = $uia::RootElement.FindFirst($types::Children, $match)
        if ($window) { return $window }
        if ($process.MainWindowHandle -ne [IntPtr]::Zero) {
            $main = $uia::FromHandle($process.MainWindowHandle)
            $window = $main.FindFirst($types::Descendants, $match)
            if ($window) { return $window }
        }
    }
}

function Wait-Window([string]$name, [int]$exceptPid = 0) {
    Wait-Ui { Read-Window $name $exceptPid } "找不到窗口 $name"
}

function Wait-Settings([int]$exceptPid = 0) {
    Wait-Ui {
        $candidate = Read-Window 'SmartZip 设置' $exceptPid
        $button = Find-Element $candidate '导出配置' 'Button'
        if ($button -and $button.Current.IsEnabled) { $candidate }
    } '设置窗口未加载'
}

function Use-Button($parent, [string]$name) {
    $button = Wait-Ui { $element = Find-Element $parent $name 'Button'; if ($element -and $element.Current.IsEnabled) { $element } } "按钮不可用 $name"
    $button.GetCurrentPattern($invoke).Invoke()
}

function Select-Page($window, [string]$page, [string]$group = '') {
    if ($group) { (Find-Element $window $group 'Expander').GetCurrentPattern($expand).Expand() }
    Use-Button $window $page
}

function Ensure-CopyOptionsExpanded($window) {
    $master = Wait-Ui { Find-Element $window '自动复制解压结果' 'CheckBox' } '找不到自动复制解压结果开关'
    $wasOn = $master.GetCurrentPattern($toggle).Current.ToggleState -eq [Windows.Automation.ToggleState]::On
    if (!$wasOn) {
        $master.GetCurrentPattern($toggle).Toggle()
        $null = Wait-Ui { [IO.File]::ReadAllText($iniPath) -match '(?m)^copyTo=1\s*$' } '无法开启自动复制解压结果'
    }
    $header = Wait-Ui { Find-Element $window '自动复制设置' } '找不到复制结果展开区域'
    if ($header.GetCurrentPattern($toggle).Current.ToggleState -ne [Windows.Automation.ToggleState]::On) {
        $header.GetCurrentPattern($toggle).Toggle()
        Start-Sleep -Milliseconds 450
    }
    return $wasOn
}

function Restore-CopyOptions($window, [bool]$wasOn) {
    if ($wasOn) { return }
    $master = Wait-Ui { Find-Element $window '自动复制解压结果' 'CheckBox' } '找不到自动复制解压结果开关'
    if ($master.GetCurrentPattern($toggle).Current.ToggleState -eq [Windows.Automation.ToggleState]::On) {
        $master.GetCurrentPattern($toggle).Toggle()
        $null = Wait-Ui { [IO.File]::ReadAllText($iniPath) -match '(?m)^copyTo=0\s*$' } '无法关闭自动复制解压结果'
    }
}

function Select-SecondChoice($window, $combo) {
    $handle = [IntPtr]$window.Current.NativeWindowHandle
    [void][SmartZipUiTest]::SetForegroundWindow($handle)
    $combo.SetFocus()
    if ([SmartZipUiTest]::GetForegroundWindow() -ne $handle) { throw '无法激活测试下拉框窗口' }
    $combo.GetCurrentPattern($expand).Expand()
    [Windows.Forms.SendKeys]::SendWait('{HOME}{DOWN}{ENTER}')
}

function Enter-Password($window, [string]$label, [string]$text) {
    $field = Wait-Ui { Find-Element $window $label 'PasswordBox' } "找不到密码框 $label"
    if (!$field.Current.IsPassword) { throw '密码框没有遮盖内容' }
    $handle = [IntPtr]$window.Current.NativeWindowHandle
    [void][SmartZipUiTest]::SetForegroundWindow($handle)
    $field.SetFocus()
    if ([SmartZipUiTest]::GetForegroundWindow() -ne $handle) { throw '无法将焦点设到测试密码窗口' }
    [Windows.Forms.SendKeys]::SendWait($text)
}

function Submit-File([string]$title, [string]$file) {
    # 原生另存为/打开对话框的文件名框是 DirectUI 子控件，直接 SendMessage/IDOK 在测试机
    # 不生效；用 Alt+N 聚焦文件名框、粘贴路径后回车，兼容 Windows 11 的原生对话框。
    $null = Wait-Window $title
    Start-Sleep -Milliseconds 400
    $handle = [SmartZipUiTest]::FindWindowByTitle($title)
    if ($handle -eq [IntPtr]::Zero) { $window = Wait-Window $title; $handle = [IntPtr]$window.Current.NativeWindowHandle }
    try { [Windows.Forms.Clipboard]::SetText($file) } catch { }
    [void][SmartZipUiTest]::SetForegroundWindow($handle)
    Start-Sleep -Milliseconds 300
    [Windows.Forms.SendKeys]::SendWait('%n')
    Start-Sleep -Milliseconds 400
    [Windows.Forms.SendKeys]::SendWait('^a')
    [Windows.Forms.SendKeys]::SendWait('^v')
    Start-Sleep -Milliseconds 600
    [Windows.Forms.SendKeys]::SendWait('{ENTER}')
    Start-Sleep -Milliseconds 1000
    for ($i = 0; $i -lt 2; $i++) {
        if ([SmartZipUiTest]::FindWindowByTitle($title) -eq [IntPtr]::Zero) { break }
        [Windows.Forms.SendKeys]::SendWait('{ENTER}')
        Start-Sleep -Milliseconds 1000
    }
}

function Close-NativeDialog($window, [int]$command = 0) {
    if ($command -eq 0) {
        [void][SmartZipUiTest]::PostMessage([IntPtr]$window.Current.NativeWindowHandle, 0x10, [IntPtr]::Zero, [IntPtr]::Zero)
    } else {
        [void][SmartZipUiTest]::PostMessage([IntPtr]$window.Current.NativeWindowHandle, 0x111, [IntPtr]$command, [IntPtr]::Zero)
    }
}

function Start-SmartZip([string[]]$arguments = @()) {
    $start = @{ FilePath = $exe; WorkingDirectory = $workspacePath; PassThru = $true; WindowStyle = 'Hidden' }
    if ($arguments.Count) { $start.ArgumentList = @($arguments | ForEach-Object { '"' + $_ + '"' }) }
    Start-Process @start
}

function Wait-SmartZip($process) {
    if (!$process.WaitForExit(12000) -or $process.ExitCode -ne 0) { throw 'SmartZip 未正常结束任务' }
}

function Save-Window($window, [string]$name) {
    if (!$ScreenshotDir) { return }
    [void](New-Item -ItemType Directory -Path $ScreenshotDir -Force)
    $rect = $window.Current.BoundingRectangle
    $bitmap = [Drawing.Bitmap]::new([int]$rect.Width, [int]$rect.Height)
    $graphics = [Drawing.Graphics]::FromImage($bitmap)
    try {
        $context = $graphics.GetHdc()
        try {
            if (![SmartZipUiTest]::PrintWindow([IntPtr]$window.Current.NativeWindowHandle, $context, 2)) { throw "截图失败 $name" }
        } finally { $graphics.ReleaseHdc($context) }
        $bitmap.Save((Join-Path $ScreenshotDir $name), [Drawing.Imaging.ImageFormat]::Png)
    } finally { $graphics.Dispose(); $bitmap.Dispose() }
}

function Test-Case([string]$name, [scriptblock]$test) {
    if ($OnlyCase -and $name -notlike $OnlyCase) { return }
    try {
        & $test
        Write-Output "CASE|$name|PASS|"
    } catch {
        $script:failed++
        $detail = ($_.Exception.Message + ' @' + $_.InvocationInfo.ScriptLineNumber) -replace '[\r\n|]+', ' '
        Write-Output "CASE|$name|FAIL|$detail"
    }
}

try {
    $null = Start-SmartZip
    $settings = Wait-Settings
    Test-Case 'U01_settings_controls_and_password_export' {
        Save-Window $settings 'smartzip-home.png'
        Select-Page $settings '密码库' '解压设置'
        $null = Wait-Ui { Find-Element $settings '2 条密码' } '密码库未加载'
        $filter = Find-Element $settings '密码分类筛选' 'ComboBox'
        Select-SecondChoice $settings $filter
        $null = Wait-Ui { Find-Element $settings '1 条密码' } '密码分类下拉筛选未生效'
        $export = Join-Path $workspacePath '密码列表.txt'
        Use-Button $settings '导出密码'
        Submit-File '导出密码字典表' $export
        $null = Wait-Ui { Test-Path -LiteralPath $export } '没有导出密码文本'
        $values = [IO.File]::ReadAllLines($export)
        if ($values.Count -ne 2 -or $values[0] -ne $archivePassword -or $values[1] -ne '第二条样例') { throw '应导出完整密码库和 Unicode 文本' }
        if ($values[0] -eq 'SmartZip 密码列表') { throw '字典导出不应包含标题行' }

        $dictionary = Join-Path $workspacePath '密码字典.txt'
        [IO.File]::WriteAllLines($dictionary, @('字典密码甲', '字典密码乙'), [Text.Encoding]::UTF8)
        Use-Button $settings '导入密码'
        Submit-File '选择要导入的密码文件' $dictionary
        $preview = Wait-Window '导入密码'
        Use-Button $preview '作为密码导入'
        $null = Wait-Ui { Find-Element $settings '3 条密码' } '字典导入未完成'
    }

    Test-Case 'U02_password_protection_and_relock' {
        (Find-Element $settings '密码库保护' 'CheckBox').GetCurrentPattern($toggle).Toggle()
        $dialog = Wait-Window '开启密码库保护'
        Save-Window $dialog 'smartzip-password-protection.png'
        Enter-Password $dialog '解锁密码' $vaultPassword
        Enter-Password $dialog '确认解锁密码' $vaultPassword
        Use-Button $dialog '开启保护'
        $null = Wait-Ui {
            $mode = Find-Element $settings '解锁方式' 'ComboBox'
            $mode -and $mode.Current.IsEnabled -and ([IO.File]::ReadAllText($iniPath) -match '(?m)^\[passwordVault\]')
        } '密码库保护未开启'
        $content = [IO.File]::ReadAllText($iniPath)
        if ($content -notmatch '(?m)^\[passwordVault\]' -or $content.Contains($archivePassword)) { throw '磁盘密码库未加密' }
        Select-Page $settings '主页'
        Select-Page $settings '密码库'
        $null = Wait-Ui { Find-Element $settings '解锁密码库' 'Button' } '离开密码库后没有重新锁定'
        Use-Button $settings '解锁密码库'
        $dialog = Wait-Window '解锁密码库'
        Enter-Password $dialog '解锁密码' 'WrongPwd123'
        Use-Button $dialog '解锁'
        Close-NativeDialog (Wait-Window '密码库')
        $null = Wait-Ui { $element = Find-Element $settings '解锁密码库' 'Button'; $element -and $element.Current.IsEnabled } '错误密码未保持锁定'
        Use-Button $settings '解锁密码库'
        $dialog = Wait-Window '解锁密码库'
        Enter-Password $dialog '解锁密码' $vaultPassword
        Use-Button $dialog '解锁'
        $null = Wait-Ui { Find-Element $settings '导出密码' 'Button' } '正确密码未解锁'
    }

    Test-Case 'U03_configuration_restores_encrypted_vault' {
        Select-Page $settings '主页'
        $export = Join-Path $workspacePath '配置备份.ini'
        Use-Button $settings '导出配置'
        Submit-File '导出 SmartZip 配置' $export
        $null = Wait-Ui { Test-Path -LiteralPath $export } '配置文件未导出'
        if ((Get-FileHash -LiteralPath $iniPath).Hash -ne (Get-FileHash -LiteralPath $export).Hash) { throw '导出的配置未保留密文' }
        $openFolder = Find-Element $settings '解压成功后打开目标文件夹' 'CheckBox'
        $openFolder.GetCurrentPattern($toggle).Toggle()
        $null = Wait-Ui { [IO.File]::ReadAllText($iniPath) -match '(?m)^openFolderAfter=1\s*$' } '测试设置未保存'
        $beforeImport = (Get-FileHash -LiteralPath $iniPath).Hash
        Use-Button $settings '导入配置'
        Submit-File '导入 SmartZip 配置' $export
        $confirm = Wait-Window '导入配置'
        $previousHandle = $confirm.Current.NativeWindowHandle
        Use-Button $confirm '导入'
        $notice = Wait-Ui { $dialog = Read-Window '导入配置'; if ($dialog -and $dialog.Current.NativeWindowHandle -ne $previousHandle) { $dialog } } '导入配置未完成'
        $oldPid = $settings.Current.ProcessId
        $ack = Find-Element $notice '确定' 'Button'
        $ackAction = $null
        if ($ack -and $ack.TryGetCurrentPattern($invoke, [ref]$ackAction)) {
            $ackAction.Invoke()
        } else {
            Close-NativeDialog $notice
        }
        $script:settings = Wait-Settings $oldPid
        $backup = Get-ChildItem -LiteralPath $workspacePath -Filter 'SmartZip-导入前-*.ini' | Select-Object -First 1
        if (!$backup -or (Get-FileHash -LiteralPath $backup.FullName).Hash -ne $beforeImport) { throw '导入前未备份原配置' }
        if ([IO.File]::ReadAllText($iniPath) -notmatch '(?m)^openFolderAfter=0\s*$') { throw '旧设置未恢复' }
        Select-Page $settings '密码库' '解压设置'
        $null = Wait-Ui { Find-Element $settings '解锁密码库' 'Button' } '恢复后密码库没有保持锁定'
    }

    Test-Case 'U04_task_password_prompt_and_result' {
        # 静默/自动化模式（--notify=off、--result）按设计不弹解锁窗口；这里验证交互模式的独立解锁窗口。
        $output = (New-Item -ItemType Directory -Path (Join-Path $workspacePath '解压结果')).FullName
        $task = Start-SmartZip @('x', '--fallback=none', '--layout=direct', "--output=$output", $secretZip)
        $dialog = Wait-Window 'SmartZip - 解锁密码库'
        Enter-Password $dialog '密码' $vaultPassword
        Use-Button $dialog '确定'
        Wait-SmartZip $task
        if (!(Test-Path -LiteralPath (Join-Path $output '文档/安装指南.txt'))) { throw '独立解锁窗口没有完成实际解压' }
        $log = [IO.File]::ReadAllText((Join-Path $workspacePath 'SmartZip.log'))
        if ($log.Contains($archivePassword)) { throw '任务日志记录了受保护的密码' }
        Select-Page $settings '任务列表' '任务日志'
        $walker = [Windows.Automation.TreeWalker]::RawViewWalker
        $null = Wait-Ui {
            $row = Find-Element $settings $secretZip 'TextBlock'
            while ($row -and $row.Current.ClassName -ne 'DataGridRow') { $row = $walker.GetParent($row) }
            if ($row) {
                $row.GetCurrentPattern([Windows.Automation.SelectionItemPattern]::Pattern).Select()
                $true
            }
        } '任务列表未显示刚完成的解压'
        $null = Wait-Ui {
            $open = Find-Element $settings '打开产物' 'Button'
            $open -and $open.Current.IsEnabled
        } '任务明细未加载解压产物'
        $show = Wait-Ui { Find-Element $settings '显示密码' 'Button' } '任务明细没有显示密码按钮'
        Use-Button $settings '显示密码'
        $reveal = Wait-Window '显示任务密码'
        Enter-Password $reveal '解锁密码' $vaultPassword
        Use-Button $reveal '显示'
        $message = Wait-Window '任务密码'
        $elements = $message.FindAll([Windows.Automation.TreeScope]::Descendants, [Windows.Automation.Condition]::TrueCondition)
        $found = $false
        foreach ($element in $elements) {
            if ($element.Current.Name -match [regex]::Escape($archivePassword)) { $found = $true }
        }
        if (!$found) { throw '任务密码窗口没有显示原始密码' }
        Save-Window $message 'smartzip-task-password.png'
        Close-NativeDialog $message
        Save-Window $settings 'smartzip-tasks.png'
    }

    Test-Case 'U05_remembered_unlock_across_processes' {
        Select-Page $settings '密码库' '解压设置'
        Use-Button $settings '解锁密码库'
        $dialog = Wait-Window '解锁密码库'
        Enter-Password $dialog '解锁密码' $vaultPassword
        Use-Button $dialog '解锁'
        $picker = Wait-Ui { $element = Find-Element $settings '解锁方式' 'ComboBox'; if ($element -and $element.Current.IsEnabled) { $element } } '解锁方式不可用'
        Select-SecondChoice $settings $picker
        $null = Wait-Ui { [IO.File]::ReadAllText($iniPath) -match '(?m)^mode=restart\s*$' } '未应用保持解锁'
        $report = Join-Path $workspacePath 'remember-result.json'
        $output = (New-Item -ItemType Directory -Path (Join-Path $workspacePath '保持解锁')).FullName
        Wait-SmartZip (Start-SmartZip @('x','--notify=off','--layout=direct',"--output=$output","--result=$report",$secretZip))
        if ((Get-Content -LiteralPath $report -Encoding UTF8 -Raw | ConvertFrom-Json).status -ne 'ok') { throw '其他 SmartZip 进程没有共享解锁' }
    }

    Test-Case 'U06_archive_preview_switch_expand_and_unlock' {
        $previewProcess = Start-SmartZip @('preview', $publicZip, $secretZip)
        $window = Wait-Ui {
            $candidate = Read-Window 'SmartZip - 解压前预览'
            if (Find-Element $candidate '文档\' 'TreeViewItem') { $candidate }
        } '预览未显示目录'
        $folder = Find-Element $window '文档\' 'TreeViewItem'
        $folder.GetCurrentPattern($expand).Expand()
        $null = Wait-Ui { Find-Element $window '安装指南.txt' 'TreeViewItem' } '展开目录后未显示文件'
        # 回归：预览默认必须成功计算「预计解压结构」，不能因规则/相对路径计算异常退回「包内目录」。
        $viewCombo = Find-Element $window '目录视图' 'ComboBox'
        $viewSelection = $viewCombo.GetCurrentPattern([Windows.Automation.SelectionPattern]::Pattern).Current.GetSelection()
        if (!$viewSelection -or $viewSelection[0].Current.Name -ne '预计解压结构') { throw '预览默认没有显示预计解压结构' }
        $previewTexts = @($window.FindAll($types::Descendants, [Windows.Automation.PropertyCondition]::new($uia::ControlTypeProperty, [Windows.Automation.ControlType]::Text)) | ForEach-Object { [string]$_.Current.Name })
        if ($previewTexts -match '无法计算预计解压结构') { throw '预览计算预计解压结构失败（退回包内目录）' }
        Save-Window $window 'smartzip-preview.png'
        Select-SecondChoice $window $viewCombo
        $null = Wait-Ui { $path = Find-Element $window '目标路径' 'TextBox'; $path -and $path.GetCurrentPattern($valuePattern).Current.Value -eq $publicZip } '未切到包内目录'
        Select-SecondChoice $window (Find-Element $window '压缩包' 'ComboBox')
        # 加密包现在会自动按密码库逐条试出并解锁，不再等待点击底部「输入密码预览」；
        # 只有密码库没命中时才回退到手动输入入口。
        try {
            $null = Wait-Ui { Find-Element $window '文档\' 'TreeViewItem' } '自动解锁后未显示目录'
        } catch {
            $unlockButton = Find-Element $window '输入密码预览' 'Button'
            if ($unlockButton) {
                Use-Button $window '输入密码预览'
                $dialog = Wait-Window 'SmartZip - 输入密码'
                Enter-Password $dialog '密码' $archivePassword
                Use-Button $dialog '确定'
            }
            $null = Wait-Ui { Find-Element $window '文档\' 'TreeViewItem' } '输入压缩包密码后未显示目录'
        }
        Use-Button $window '关闭'
        Wait-SmartZip $previewProcess
    }

    Test-Case 'U13_archive_preview_extract_single_file' {
        $singleDir = Join-Path $workspacePath '单文件解压'
        New-Item -ItemType Directory -Path $singleDir -Force | Out-Null
        $singleZip = Join-Path $singleDir '预览包.zip'
        Copy-Item -LiteralPath $publicZip -Destination $singleZip -Force
        $previewProcess = Start-SmartZip @('preview', $singleZip)
        $window = Wait-Ui {
            $candidate = Read-Window 'SmartZip - 解压前预览'
            if (Find-Element $candidate '文档\' 'TreeViewItem') { $candidate }
        } '预览未显示目录'
        Select-SecondChoice $window (Find-Element $window '目录视图' 'ComboBox')
        $null = Wait-Ui { $path = Find-Element $window '目标路径' 'TextBox'; $path -and $path.GetCurrentPattern($valuePattern).Current.Value -eq $singleZip } '未切到包内目录'
        $folder = Find-Element $window '文档\' 'TreeViewItem'
        $folder.GetCurrentPattern($expand).Expand()
        $file = Wait-Ui { Find-Element $window '安装指南.txt' 'TreeViewItem' } '展开目录后未显示文件'
        $file.GetCurrentPattern([Windows.Automation.SelectionItemPattern]::Pattern).Select()
        $null = Wait-Ui { $button = Find-Element $window '直接打开' 'Button'; $button -and $button.Current.IsEnabled } '选择文件后“直接打开”按钮不可用'
        Use-Button $window '解压此文件'
        $extracted = Join-Path $singleDir '安装指南.txt'
        $null = Wait-Ui { Test-Path -LiteralPath $extracted } '没有解出选中的深层文件'
        if ((Get-Item -LiteralPath $extracted).Length -le 0) { throw '解出的文件为空' }
        Use-Button $window '关闭'
        Wait-SmartZip $previewProcess
    }

    Test-Case 'U07_interactive_codepage' {
        $report = Join-Path $workspacePath 'codepage-result.json'
        $output = (New-Item -ItemType Directory -Path (Join-Path $workspacePath '编码设置')).FullName
        $task = Start-SmartZip @('xc', '--notify=off', '--layout=direct', "--output=$output", "--result=$report", $publicZip)
        $window = Wait-Window '请选择或输入你需要的代码页'
        $number = Find-Element $window '代码页编号' 'TextBox'
        Select-SecondChoice $window (Find-Element $window '常用代码页' 'ComboBox')
        if ($number.GetCurrentPattern($valuePattern).Current.Value -ne '950') { throw '选中的代码页没有填入输入框' }
        Save-Window $window 'smartzip-codepage.png'
        $number.GetCurrentPattern($valuePattern).SetValue('437')
        Use-Button $window '添加'
        Use-Button $window '确定'
        Wait-SmartZip $task
        if ([IO.File]::ReadAllText($iniPath) -notmatch '(?m)^1=437\s*$' -or !(Test-Path -LiteralPath $report)) { throw '没有保存自定义代码页或生成解压结果' }
    }

    Test-Case 'U08_cli_copy_compress_and_report' {
        $copies = (New-Item -ItemType Directory -Path (Join-Path $workspacePath '复制结果')).FullName
        $source = Join-Path $docs '安装指南.txt'
        $copyReport = Join-Path $workspacePath 'copy.json'
        Wait-SmartZip (Start-SmartZip @('copy', "--to=$copies", "--result=$copyReport", $source))
        $copy = Get-Content -LiteralPath $copyReport -Encoding UTF8 -Raw | ConvertFrom-Json
        $copied = Join-Path $copies '安装指南.txt'
        if ($copy.status -ne 'ok' -or !(Test-Path -LiteralPath $source) -or !(Test-Path -LiteralPath $copied)) { throw '复制命令或 JSON 结果失败' }
        $archiveReport = Join-Path $workspacePath 'archive.json'
        Wait-SmartZip (Start-SmartZip @('a','--format=zip','--name=重新打包',"--output=$copies","--result=$archiveReport",$copied))
        if (!(Test-Path -LiteralPath (Join-Path $copies '重新打包.zip')) -or (Get-Content -LiteralPath $archiveReport -Encoding UTF8 -Raw | ConvertFrom-Json).status -ne 'ok') {
            throw '压缩命令或 JSON 结果失败'
        }
    }

    Test-Case 'U09_turn_off_password_protection' {
        Select-Page $settings '密码库' '解压设置'
        $switch = Wait-Ui {
            $control = Find-Element $settings '密码库保护' 'CheckBox'
            if ($control -and $control.Current.IsEnabled) { $control }
        } '密码库保护开关不可用'
        $switch.GetCurrentPattern($toggle).Toggle()
        $dialog = Wait-Window '关闭密码库保护'
        Enter-Password $dialog '解锁密码' $vaultPassword
        Use-Button $dialog '关闭保护'
        $null = Wait-Ui { [IO.File]::ReadAllText($iniPath).Contains($archivePassword) } '关闭保护后未恢复已保存的密码'
        if ([IO.File]::ReadAllText($iniPath).Contains('[passwordVault]')) { throw '关闭保护后仍保留加密密码库' }
    }

    Test-Case 'U10_archive_preview_paging' {
        $batch = (New-Item -ItemType Directory -Path (Join-Path $workspacePath '分页资料')).FullName
        for ($i = 1; $i -le 251; $i++) {
            [IO.File]::WriteAllText((Join-Path $batch ('file-{0:000}.txt' -f $i)), 'Example')
        }
        $pagedZip = Join-Path $workspacePath '分页示例.zip'
        & $sevenZip a -tzip $pagedZip (Join-Path $batch '*') | Out-Null
        if ($LASTEXITCODE -ne 0) { throw '无法创建分页测试 ZIP' }
        $process = Start-SmartZip @('preview', $pagedZip)
        $window = Wait-Ui {
            $candidate = Read-Window 'SmartZip - 解压前预览'
            if (Find-Element $candidate '双击显示更多（剩余 1 项）' 'TreeViewItem') { $candidate }
        } '预览未显示分页入口'
        $more = Find-Element $window '双击显示更多（剩余 1 项）' 'TreeViewItem'
        [void][SmartZipUiTest]::SetForegroundWindow([IntPtr]$window.Current.NativeWindowHandle)
        $more.GetCurrentPattern([Windows.Automation.SelectionItemPattern]::Pattern).Select()
        $more.SetFocus()
        if ([SmartZipUiTest]::GetForegroundWindow() -ne [IntPtr]$window.Current.NativeWindowHandle) { throw '测试窗口无法取得焦点' }
        [Windows.Forms.SendKeys]::SendWait('{ENTER}')
        $null = Wait-Ui { Find-Element $window 'file-251.txt' 'TreeViewItem' } '未加载下一页条目'
        Use-Button $window '关闭'
        Wait-SmartZip $process
    }

    Test-Case 'U11_embedded_release_notes' {
        Select-Page $settings '新增内容'
        $null = Wait-Ui { Find-Element $settings '版本历史' } '未从程序资源加载版本历史'
        $null = Wait-Ui { Find-Element $settings 'SmartZip 4.9' 'Expander' } '历史版本未按次版本归并'
        if (Find-Element $settings 'SmartZip 4.10.23' 'Expander') { throw '修订版本仍逐个列出' }
        if (Find-Element $settings '【新增与增强】') { throw '更新说明分类标题未被解析，显示成了正文' }
        Save-Window $settings 'smartzip-release-notes.png'
    }

    Test-Case 'U12_default_context_menu_choices' {
        $checkBoxMatch = [Windows.Automation.PropertyCondition]::new(
            $uia::ControlTypeProperty, [Windows.Automation.ControlType]::CheckBox)
        $assertChoices = {
            param($window, [string[]]$selected)
            # 关联页是异步渲染的，先等第一组选项出现，避免页面没画完就断言
            $null = Wait-Ui {
                $probeName = [Windows.Automation.PropertyCondition]::new($uia::NameProperty, '用 7-Zip 打开')
                $probeMatch = [Windows.Automation.AndCondition]::new($probeName, $checkBoxMatch)
                ($window.FindAll($types::Descendants, $probeMatch)).Count -eq 2
            } '菜单开关未加载'
            foreach ($label in @('用 7-Zip 打开', '智能解压', '创建压缩包', '指定文件名编码解压', '打开 SmartZip 设置', '解压前预览')) {
                $nameMatch = [Windows.Automation.PropertyCondition]::new($uia::NameProperty, $label)
                $match = [Windows.Automation.AndCondition]::new($nameMatch, $checkBoxMatch)
                $choices = $window.FindAll($types::Descendants, $match)
                if ($choices.Count -ne 2) { throw "找不到两组菜单的「$label」开关" }
                $contextOn = $choices[0].GetCurrentPattern($toggle).Current.ToggleState -eq 'On'
                $sendToOn = $choices[1].GetCurrentPattern($toggle).Current.ToggleState -eq 'On'
                if ($contextOn -ne ($label -in $selected) -or $sendToOn) { throw "「$label」的菜单开关状态不正确" }
            }
        }

        Select-Page $settings '关联' '资源管理器'
        & $assertChoices $settings @('智能解压', '打开 SmartZip 设置', '解压前预览')
        Close-NativeDialog $settings
        $null = Wait-Ui { !(Read-Window 'SmartZip 设置') } '设置窗口未关闭'
        $content = [IO.File]::ReadAllText($iniPath)
        if ($content -match '(?m)^contextMenuApplied=') { throw '预选菜单不应记为已应用' }

        # 模拟已经应用过的空菜单，避免更改测试账户的资源管理器设置。
        $content = [regex]::Replace($content, '(?m)^(\[menu\]\r?\n)', '${1}contextMenuApplied=1' + $lines)
        [IO.File]::WriteAllText($iniPath, $content, [Text.Encoding]::Unicode)
        $null = Start-SmartZip
        $script:settings = Wait-Settings
        Select-Page $settings '关联' '资源管理器'
        & $assertChoices $settings @()
    }

    Test-Case 'U14_dictionary_setting_roundtrip' {
        Select-Page $settings '密码库' '解压设置'
        $field = Wait-Ui { Find-Element $settings '密码 / 字典文件' 'TextBox' } '找不到密码/字典文件输入框'
        $dict = Join-Path ([IO.Path]::GetTempPath()) ('sz-ui-dict-' + [guid]::NewGuid().ToString('N') + '.txt')
        [IO.File]::WriteAllLines($dict, @('one', 'two'), [Text.Encoding]::UTF8)
        try {
            $field.GetCurrentPattern($valuePattern).SetValue($dict)
            $null = Wait-Ui { [IO.File]::ReadAllText($iniPath) -match ('(?ims)^\[passFiles\]\s*\r?\n1=' + [regex]::Escape($dict) + '\s*$') } '密码/字典文件列表未保存'
            $null = Wait-Ui { [IO.File]::ReadAllText($iniPath) -match ('(?m)^vaultPath=' + [regex]::Escape($dict) + '\s*$') } '首个密码文件未同步为主密码库文件'
            $field.GetCurrentPattern($valuePattern).SetValue('')
            $null = Wait-Ui { [IO.File]::ReadAllText($iniPath) -notmatch [regex]::Escape($dict) } '密码/字典文件未清除'
            $null = Wait-Ui { [IO.File]::ReadAllText($iniPath) -notmatch '(?m)^passDictFile=\S' } '旧字典字段未清空'
        } finally {
            Remove-Item -LiteralPath $dict -Force -ErrorAction SilentlyContinue
        }
    }

    Test-Case 'U15_path_status_marker' {
        Select-Page $settings '解压工具' '解压设置'
        $field = Wait-Ui { Find-Element $settings '7-Zip 安装文件夹' 'TextBox' } '找不到 7-Zip 安装文件夹输入框'
        $original = $field.GetCurrentPattern($valuePattern).Current.Value
        try {
            $field.GetCurrentPattern($valuePattern).SetValue('Z:\SmartZipMissing\7-zip')
            $null = Wait-Ui {
                Find-Element $settings '7-Zip 安装文件夹：找不到 7-Zip 安装文件夹。'
            } '无效路径没有显示警告'
            $field.GetCurrentPattern($valuePattern).SetValue((Join-Path $packagePath '7-zip'))
            $null = Wait-Ui {
                Find-Element $settings '7-Zip 安装文件夹：已找到 7z.exe、7zG.exe、7zFM.exe。'
            } '有效路径没有显示绿色对勾'
        } finally {
            $field.GetCurrentPattern($valuePattern).SetValue($original)
        }
    }
    Test-Case 'U16_embedded_auto_toggle_persists' {
        Select-Page $settings '常规' '解压设置'
        $toggleField = Wait-Ui { Find-Element $settings '自动识别压缩包格式（忽略扩展名）' 'CheckBox' } '找不到「自动识别压缩包格式（忽略扩展名）」开关'
        $toggleField.GetCurrentPattern($toggle).Toggle()
        $null = Wait-Ui { [IO.File]::ReadAllText($iniPath) -match '(?m)^embeddedAuto=0\s*$' } '关闭自动识别未写入 ini'
        $toggleField.GetCurrentPattern($toggle).Toggle()
        $null = Wait-Ui { [IO.File]::ReadAllText($iniPath) -match '(?m)^embeddedAuto=1\s*$' } '重新开启自动识别未写入 ini'
    }

    Test-Case 'U18_watch_path_whitespace_trim' {
        Select-Page $settings '监听文件' '文件处理'
        $watchDir = Join-Path $workspacePath 'downloads\zip'
        New-Item -ItemType Directory -Path $watchDir -Force | Out-Null
        $field = Wait-Ui { Find-Element $settings '要监视的文件夹' 'TextBox' } '找不到要监视的文件夹输入框'
        $watchToggle = Wait-Ui { Find-Element $settings '启用下载目录监视' 'CheckBox' } '找不到启用下载目录监视开关'
        $originalDir = $field.GetCurrentPattern($valuePattern).Current.Value
        $originalEnabled = $watchToggle.GetCurrentPattern($toggle).Current.ToggleState -eq [Windows.Automation.ToggleState]::On
        try {
            if (!$originalEnabled) { $watchToggle.GetCurrentPattern($toggle).Toggle() }
            $fullWidthSpace = [string][char]0x3000
            $field.GetCurrentPattern($valuePattern).SetValue($fullWidthSpace + $watchDir + '  ')
            $null = Wait-Ui {
                Find-Element $settings '要监视的文件夹：文件夹可读取。'
            } '带首尾空格的监视路径没有显示通过'
            $null = Wait-Ui {
                $text = [IO.File]::ReadAllText($iniPath)
                $text -match ('(?ms)^\[watchDirs\]\s*\r?\n1=' + [regex]::Escape($watchDir) + '\s*(?:\r?\n|$)')
            } '手填带空格的监视路径没有按 trim 后保存'
            $null = Wait-Ui {
                $field.GetCurrentPattern($valuePattern).Current.Value -eq $watchDir
            } '手填路径没有在保存后去掉首尾空白'
            $null = Wait-Ui {
                $all = $settings.FindAll($types::Descendants, [Windows.Automation.Condition]::TrueCondition)
                foreach ($element in $all) {
                    try {
                        if ($element.Current.ControlType -eq [Windows.Automation.ControlType]::Text -and $element.Current.Name -like '运行中：*') { return $true }
                    } catch [Windows.Automation.ElementNotAvailableException] { }
                }
                return $false
            } '监视器没有用 trim 后的路径启动'
            $all = $settings.FindAll($types::Descendants, [Windows.Automation.Condition]::TrueCondition)
            foreach ($element in $all) {
                try {
                    if ($element.Current.Name -and $element.Current.Name.Contains('监视文件夹不存在')) { throw '同一路径手填后仍提示监视文件夹不存在' }
                    if ($element.Current.Name -and $element.Current.Name.Contains('路径前后有空格')) { throw '带首尾空格的路径仍误报红' }
                } catch [Windows.Automation.ElementNotAvailableException] { }
            }
            # 再手动填一遍与选文件夹完全相同的路径（只多了首尾空白），仍应通过且不误报。
            $field.GetCurrentPattern($valuePattern).SetValue(' ' + $watchDir + [string][char]0x3000)
            $null = Wait-Ui {
                Find-Element $settings '要监视的文件夹：文件夹可读取。'
            } '手填与选文件夹相同的路径时误报'
            $null = Wait-Ui {
                $field.GetCurrentPattern($valuePattern).Current.Value -eq $watchDir
            } '手填同一路径没有去掉首尾空白'
            Start-Sleep -Milliseconds 1200
            $all = $settings.FindAll($types::Descendants, [Windows.Automation.Condition]::TrueCondition)
            foreach ($element in $all) {
                try {
                    if ($element.Current.Name -and $element.Current.Name.Contains('监视文件夹不存在')) { throw '手填同一路径后出现监视文件夹不存在提示' }
                    if ($element.Current.Name -and $element.Current.Name.Contains('路径前后有空格')) { throw '手填同一路径仍误报红' }
                } catch [Windows.Automation.ElementNotAvailableException] { }
            }
            $missing = 'Z:\SmartZipMissingWatch\zip'
            $field.GetCurrentPattern($valuePattern).SetValue('  ' + $missing + $fullWidthSpace)
            $null = Wait-Ui {
                Find-Element $settings '要监视的文件夹：找不到这个文件夹。'
            } '确实不存在的监视路径没有显示红提示'
            $null = Wait-Ui {
                $all = $settings.FindAll($types::Descendants, [Windows.Automation.Condition]::TrueCondition)
                foreach ($element in $all) {
                    try {
                        if ($element.Current.Name -eq ('监视文件夹不存在：' + $missing)) { return $true }
                    } catch [Windows.Automation.ElementNotAvailableException] { }
                }
                return $false
            } '不存在的监视路径没有按 trim 后给出顶部提示'

            # 同一套规范化也覆盖设置页其它路径输入框。
            Select-Page $settings '解压工具' '解压设置'
            $zipField = Wait-Ui { Find-Element $settings '7-Zip 安装文件夹' 'TextBox' } '找不到 7-Zip 安装文件夹输入框'
            $zipDir = Split-Path -Parent $sevenZip
            $zipOriginal = $zipField.GetCurrentPattern($valuePattern).Current.Value
            try {
                $zipField.GetCurrentPattern($valuePattern).SetValue(' ' + $zipDir + $fullWidthSpace)
                $null = Wait-Ui {
                    Find-Element $settings '7-Zip 安装文件夹：已找到 7z.exe、7zG.exe、7zFM.exe。'
                } '其它路径输入框带首尾空白时没有通过'
                $null = Wait-Ui {
                    $zipField.GetCurrentPattern($valuePattern).Current.Value -eq $zipDir
                } '其它路径输入框没有去掉首尾空白'
            } finally {
                $zipField.GetCurrentPattern($valuePattern).SetValue($zipOriginal)
            }
            Select-Page $settings '监听文件' '文件处理'
        } finally {
            try {
                Select-Page $settings '监听文件' '文件处理'
                $fieldAgain = Wait-Ui { Find-Element $settings '要监视的文件夹' 'TextBox' } '清理时找不到要监视的文件夹输入框' 5
                $fieldAgain.GetCurrentPattern($valuePattern).SetValue($originalDir)
                if (!$originalEnabled) {
                    $toggleAgain = Wait-Ui { Find-Element $settings '启用下载目录监视' 'CheckBox' } '清理时找不到启用下载目录监视开关' 5
                    if ($toggleAgain.GetCurrentPattern($toggle).Current.ToggleState -eq [Windows.Automation.ToggleState]::On) {
                        $toggleAgain.GetCurrentPattern($toggle).Toggle()
                    }
                    $null = Wait-Ui { [IO.File]::ReadAllText($iniPath) -match '(?m)^watchEnabled=0\s*$' } '清理时未关闭下载监视' 8
                }
            } catch { }
        }
    }

    Test-Case 'U29_watch_multi_dirs_ui' {
        Select-Page $settings '监听文件' '文件处理'
        $watchToggle = Wait-Ui { Find-Element $settings '启用下载目录监视' 'CheckBox' } '找不到启用下载目录监视开关'
        $originalEnabled = $watchToggle.GetCurrentPattern($toggle).Current.ToggleState -eq [Windows.Automation.ToggleState]::On
        if ($watchToggle.GetCurrentPattern($toggle).Current.ToggleState -ne [Windows.Automation.ToggleState]::On) {
            $watchToggle.GetCurrentPattern($toggle).Toggle()
            $null = Wait-Ui { [IO.File]::ReadAllText($iniPath) -match '(?m)^watchEnabled=1\s*$' } '无法开启下载监视'
            Start-Sleep -Milliseconds 350
        }
        $addWatchButton = Wait-Ui { Find-Element $settings '要监视的文件夹 · 添加' 'Button' } '找不到添加监视文件夹按钮'
        $pickWatchButton = Wait-Ui { Find-Element $settings '要监视的文件夹 · 选文件夹' 'Button' } '找不到选择监视文件夹按钮'
        if (!$pickWatchButton.Current.IsEnabled) { throw '选文件夹按钮不可用' }
        $dirA = Join-Path $workspacePath 'watch-multi-a'
        $dirB = Join-Path $workspacePath 'watch-multi-b'
        $dirC = Join-Path $workspacePath 'watch-multi-c'
        New-Item -ItemType Directory -Path $dirA, $dirB, $dirC -Force | Out-Null
        function Get-WatchInputs {
            $all = $settings.FindAll($types::Descendants, [Windows.Automation.Condition]::TrueCondition)
            $list = @()
            foreach ($element in $all) {
                try {
                    if ($element.Current.ControlType -eq [Windows.Automation.ControlType]::Edit -and $element.Current.Name -eq '要监视的文件夹') { $list += $element }
                } catch [Windows.Automation.ElementNotAvailableException] { }
            }
            return $list
        }
        function Get-WatchDeleteButtons {
            $all = $settings.FindAll($types::Descendants, [Windows.Automation.Condition]::TrueCondition)
            $list = @()
            foreach ($element in $all) {
                try {
                    if ($element.Current.ControlType -eq [Windows.Automation.ControlType]::Button -and $element.Current.Name -eq '删除监视文件夹') { $list += $element }
                } catch [Windows.Automation.ElementNotAvailableException] { }
            }
            return $list
        }
        function Read-WatchIniText {
            # 配置保存使用原子替换，轮询时可能刚好遇到替换间隙，短暂重试避免误报。
            for ($attempt = 0; $attempt -lt 10; $attempt++) {
                try { return [IO.File]::ReadAllText($iniPath) } catch { Start-Sleep -Milliseconds 20 }
            }
            throw '无法读取 SmartZip.ini'
        }
        function Read-WatchIniDirs {
            $text = Read-WatchIniText
            $section = [regex]::Match($text, '(?ms)^\[watchDirs\]\s*\r?\n(.*?)(?=^\[|\z)')
            if (!$section.Success) { return @() }
            $entries = @{}
            foreach ($line in ($section.Groups[1].Value -split '\r?\n')) {
                if ($line -match '^\s*(\d+)\s*=(.*)$') { $entries[[int]$Matches[1]] = $Matches[2].Trim() }
            }
            $result = @()
            foreach ($key in ($entries.Keys | Sort-Object)) {
                if ($entries[$key] -ne '') { $result += $entries[$key] }
            }
            return $result
        }
        $originalDirs = @(Read-WatchIniDirs)
        try {
            # 清空原有条目，从干净状态开始（仅定向场景也应保持可重复）
            $inputs = @(Wait-Ui { $list = @(Get-WatchInputs); if ($list.Count -ge 1) { $list } } '找不到要监视的文件夹输入框')
            foreach ($input in $inputs) { $input.GetCurrentPattern($valuePattern).SetValue('') }
            while (@(Get-WatchInputs).Count -gt 1) {
                $deleteButtons = @(Get-WatchDeleteButtons)
                if ($deleteButtons.Count -eq 0) { break }
                $deleteButtons[-1].GetCurrentPattern($invoke).Invoke()
                Start-Sleep -Milliseconds 150
            }
            $null = Wait-Ui { @(Read-WatchIniDirs).Count -eq 0 } '无法清空原有监视文件夹'

            # 手工输入第一条，添加按钮追加第二条；空条目忽略、重复路径去重
            $inputs = @(Get-WatchInputs)
            $inputs[0].GetCurrentPattern($valuePattern).SetValue($dirA)
            $null = Wait-Ui {
                $values = @(Read-WatchIniDirs)
                $values.Count -eq 1 -and $values[0] -eq $dirA
            } '第一条监视文件夹未保存'
            Use-Button $settings '要监视的文件夹 · 添加'
            $null = Wait-Ui { @(Get-WatchInputs).Count -eq 2 } '添加按钮没有追加空条目'
            $inputs = @(Get-WatchInputs)
            $inputs[-1].GetCurrentPattern($valuePattern).SetValue(' ' + $dirB + '  ')
            $null = Wait-Ui {
                $values = @(Read-WatchIniDirs)
                $values.Count -eq 2 -and $values[0] -eq $dirA -and $values[1] -eq $dirB
            } '第二条监视文件夹未按 trim 后保存'
            Use-Button $settings '要监视的文件夹 · 添加'
            Use-Button $settings '要监视的文件夹 · 添加'
            $null = Wait-Ui { @(Get-WatchInputs).Count -eq 4 } '连续添加空条目失败'
            $inputs = @(Get-WatchInputs)
            $inputs[-1].GetCurrentPattern($valuePattern).SetValue($dirA)
            Start-Sleep -Milliseconds 1000
            $values = @(Read-WatchIniDirs)
            if ($values.Count -ne 2 -or $values[0] -ne $dirA -or $values[1] -ne $dirB) {
                throw ('空条目或重复路径未忽略：' + ($values -join ' | '))
            }
            # 删除单条（最后一条重复路径）
            $deleteButtons = @(Get-WatchDeleteButtons)
            if ($deleteButtons.Count -ne 4) { throw ('删除按钮数量不正确：' + $deleteButtons.Count) }
            $deleteButtons[-1].GetCurrentPattern($invoke).Invoke()
            $null = Wait-Ui { @(Get-WatchInputs).Count -eq 3 } '删除单条后行数没有减少'
            $values = @(Read-WatchIniDirs)
            if ($values.Count -ne 2 -or $values[0] -ne $dirA -or $values[1] -ne $dirB) { throw '删除空/重复行后改动了已保存目录' }

            # 启用监视：状态行应列出全部目录，并随保存启动监视进程
            if ($watchToggle.GetCurrentPattern($toggle).Current.ToggleState -ne [Windows.Automation.ToggleState]::On) {
                $watchToggle.GetCurrentPattern($toggle).Toggle()
            }
            $null = Wait-Ui { (Read-WatchIniText) -match '(?m)^watchEnabled=1\s*$' } '无法开启下载监视'
            $null = Wait-Ui {
                $all = $settings.FindAll($types::Descendants, [Windows.Automation.Condition]::TrueCondition)
                foreach ($element in $all) {
                    try {
                        if ($element.Current.ControlType -eq [Windows.Automation.ControlType]::Text -and $element.Current.Name -like '运行中：*' -and
                            $element.Current.Name.Contains('实时监视') -and
                            $element.Current.Name.Contains($dirA) -and $element.Current.Name.Contains($dirB)) { return $true }
                    } catch [Windows.Automation.ElementNotAvailableException] { }
                }
                return $false
            } '监视状态行没有显示实时监视和全部监视目录'
            Save-Window $settings 'smartzip-watch-multi.png'
            $pidPath = Join-Path $env:LOCALAPPDATA 'SmartZip\watch.pid'
            $firstPid = 0
            $null = Wait-Ui {
                if (!(Test-Path -LiteralPath $pidPath)) { return $false }
                try { $script:U29Pid = [int]([IO.File]::ReadAllText($pidPath).Trim()) } catch { return $false }
                return $script:U29Pid -gt 0
            } '监视进程没有写入 PID'
            $firstPid = $script:U29Pid

            # 编辑其中一条：保存后应立即重启监视进程，状态行同步更新
            $inputs = @(Get-WatchInputs)
            $inputs[1].GetCurrentPattern($valuePattern).SetValue($dirC)
            $null = Wait-Ui {
                $values = @(Read-WatchIniDirs)
                $values.Count -eq 2 -and $values[0] -eq $dirA -and $values[1] -eq $dirC
            } '编辑后的监视文件夹未保存'
            $null = Wait-Ui {
                if (!(Test-Path -LiteralPath $pidPath)) { return $false }
                try { $script:U29Pid = [int]([IO.File]::ReadAllText($pidPath).Trim()) } catch { return $false }
                return $script:U29Pid -gt 0 -and $script:U29Pid -ne $firstPid
            } '修改监视文件夹后没有重启监视进程'
            $null = Wait-Ui {
                $all = $settings.FindAll($types::Descendants, [Windows.Automation.Condition]::TrueCondition)
                foreach ($element in $all) {
                    try {
                        if ($element.Current.ControlType -eq [Windows.Automation.ControlType]::Text -and $element.Current.Name -like '运行中：*' -and
                            $element.Current.Name.Contains($dirA) -and $element.Current.Name.Contains($dirC) -and
                            -not $element.Current.Name.Contains($dirB)) { return $true }
                    } catch [Windows.Automation.ElementNotAvailableException] { }
                }
                return $false
            } '监视状态行没有随目录修改更新'

            # 清空全部条目：状态行提示还没有添加文件夹，监视进程停止
            $deleteButtons = @(Get-WatchDeleteButtons)
            $deleteButtons[1].GetCurrentPattern($invoke).Invoke()
            $null = Wait-Ui {
                $values = @(Read-WatchIniDirs)
                $values.Count -eq 1 -and $values[0] -eq $dirA
            } '删除单条有效目录未保存'
            $deleteButtons = @(Get-WatchDeleteButtons)
            $deleteButtons[0].GetCurrentPattern($invoke).Invoke()
            $null = Wait-Ui { @(Read-WatchIniDirs).Count -eq 0 } '清空全部监视文件夹未保存'
            $null = Wait-Ui { Find-Element $settings '已启用，但还没有添加要监视的文件夹。' } '清空监视文件夹后状态行未更新'

            # UNC 路径自动降级为轮询，状态行应明确提示降级轮询
            $uncLocal = Join-Path $workspacePath 'watch-unc-degraded'
            New-Item -ItemType Directory -Path $uncLocal -Force | Out-Null
            $uncPath = '\\localhost\' + $uncLocal.Substring(0, 1) + '$' + $uncLocal.Substring(2)
            $inputs = @(Get-WatchInputs)
            $inputs[0].GetCurrentPattern($valuePattern).SetValue($uncPath)
            $null = Wait-Ui {
                $values = @(Read-WatchIniDirs)
                $values.Count -eq 1 -and $values[0] -eq $uncPath
            } 'UNC 监视文件夹未保存'
            $null = Wait-Ui {
                $all = $settings.FindAll($types::Descendants, [Windows.Automation.Condition]::TrueCondition)
                foreach ($element in $all) {
                    try {
                        if ($element.Current.ControlType -eq [Windows.Automation.ControlType]::Text -and $element.Current.Name -like '运行中：*' -and
                            $element.Current.Name.Contains('降级轮询') -and $element.Current.Name.Contains($uncPath)) { return $true }
                    } catch [Windows.Automation.ElementNotAvailableException] { }
                }
                return $false
            } 'UNC 路径状态行未显示降级轮询'
        } finally {
            try {
                Select-Page $settings '监听文件' '文件处理'
                $toggleAgain = Wait-Ui { Find-Element $settings '启用下载目录监视' 'CheckBox' } '清理时找不到下载监视开关' 5
                if (!$originalEnabled -and $toggleAgain.GetCurrentPattern($toggle).Current.ToggleState -eq [Windows.Automation.ToggleState]::On) {
                    $toggleAgain.GetCurrentPattern($toggle).Toggle()
                    $null = Wait-Ui { (Read-WatchIniText) -match '(?m)^watchEnabled=0\s*$' } '清理时未关闭下载监视' 8
                }
                while (@(Get-WatchInputs).Count -gt 1) {
                    $deleteButtons = @(Get-WatchDeleteButtons)
                    if ($deleteButtons.Count -eq 0) { break }
                    $deleteButtons[-1].GetCurrentPattern($invoke).Invoke()
                    Start-Sleep -Milliseconds 150
                }
                $inputs = @(Get-WatchInputs)
                if ($inputs.Count -eq 0) {
                    Use-Button $settings '要监视的文件夹 · 添加'
                    $inputs = @(Get-WatchInputs)
                }
                $inputs[0].GetCurrentPattern($valuePattern).SetValue($(if ($originalDirs.Count -gt 0) { $originalDirs[0] } else { '' }))
                for ($i = 1; $i -lt $originalDirs.Count; $i++) {
                    Use-Button $settings '要监视的文件夹 · 添加'
                    $inputs = @(Get-WatchInputs)
                    $inputs[-1].GetCurrentPattern($valuePattern).SetValue($originalDirs[$i])
                }
                if ($originalEnabled -and $toggleAgain.GetCurrentPattern($toggle).Current.ToggleState -ne [Windows.Automation.ToggleState]::On) {
                    $toggleAgain.GetCurrentPattern($toggle).Toggle()
                }
                Start-Sleep -Milliseconds 500
            } catch { }
        }
    }

    Test-Case 'U30_watch_log_embedded_records_locate' {
        Select-Page $settings '监听文件' '文件处理'
        $viewer = Find-Element $settings '监听文件设置'
        if ($viewer) {
            try { $viewer.GetCurrentPattern([Windows.Automation.ScrollPattern]::Pattern).SetScrollPercent([Windows.Automation.ScrollPattern]::NoScroll, 100) } catch { }
            Start-Sleep -Milliseconds 350
        }
        $table = Wait-Ui { Find-Element $settings '监视记录' 'DataGrid' } '下载监视页没有内嵌监视记录表格' 12
        $null = Wait-Ui { Find-Element $settings '打开数据目录' 'Button' } '内嵌监视记录区没有打开数据目录按钮' 8
        $recordsHeading = Wait-Ui { Find-Element $settings '监视记录' 'TextBlock' } '找不到监视记录标题' 8
        $clear = Wait-Ui { Find-Element $settings '清空记录' 'Button' } '找不到清空记录按钮' 8
        $restart = Wait-Ui { Find-Element $settings '重启监视' 'Button' } '找不到重启监视按钮' 8
        $retry = Wait-Ui { Find-Element $settings '重试未完成项' 'Button' } '找不到重试未完成项按钮' 8
        if (Find-Element $settings '监视维护' 'TextBlock') { throw '监视维护单独区块应已移除' }
        if ([Math]::Abs($restart.Current.BoundingRectangle.Top - $clear.Current.BoundingRectangle.Top) -gt 12) { throw '重启监视按钮没有和监视记录工具栏按钮在同一行' }
        if ([Math]::Abs($retry.Current.BoundingRectangle.Top - $clear.Current.BoundingRectangle.Top) -gt 12) { throw '重试未完成项按钮没有和监视记录工具栏按钮在同一行' }
        if ($restart.Current.BoundingRectangle.Bottom -gt $table.Current.BoundingRectangle.Top + 1) { throw '重启监视按钮不在监视记录表格上方工具栏' }
        if (Find-Element $settings '打开监视记录' 'Button') { throw '打开监视记录按钮应已移除' }
        if (Read-Window 'SmartZip - 监视记录') { throw '监视记录不应弹出独立窗口' }
    }

    Test-Case 'U17_appearance_modes_and_auto_boundaries' {
        Select-Page $settings '常规' '解压设置'
        $lightButton = Wait-Ui { Find-Element $settings '外观：白天' } '找不到白天档'
        $autoButton = Find-Element $settings '外观：自动'
        $darkButton = Find-Element $settings '外观：黑夜'
        function Get-AppearanceHelp($button) {
            [string]$button.GetCurrentPropertyValue([Windows.Automation.AutomationElement]::HelpTextProperty)
        }
        function Wait-Appearance([string]$text) {
            $null = Wait-Ui { (Get-AppearanceHelp $autoButton) -like ('*' + $text + '*') } ('外观没有切换到 ' + $text)
        }
        # 外观开关现在只显示矢量图标：没有文字子元素，保留无障碍名称和矢量图标标记，顺序仍是 白天/自动/黑夜。
        $textType = [Windows.Automation.PropertyCondition]::new($uia::ControlTypeProperty, [Windows.Automation.ControlType]::Text)
        $appearanceCases = @(
            @{ Button = $lightButton; Name = '外观：白天'; Icon = '太阳' },
            @{ Button = $autoButton; Name = '外观：自动'; Icon = '太阳与月亮组合' },
            @{ Button = $darkButton; Name = '外观：黑夜'; Icon = '月亮' }
        )
        foreach ($case in $appearanceCases) {
            if (!$case.Button) { throw ('找不到外观按钮 ' + $case.Name) }
            if ($case.Button.Current.Name -ne $case.Name) { throw ('外观按钮无障碍名变化：' + $case.Button.Current.Name) }
            if (@($case.Button.FindAll($types::Descendants, $textType)).Count -ne 0) { throw ($case.Name + ' 仍包含文字标签') }
            $status = [string]$case.Button.GetCurrentPropertyValue([Windows.Automation.AutomationElement]::ItemStatusProperty)
            if ($status -notlike ('矢量图标：*' + $case.Icon + '*')) { throw ($case.Name + ' 缺少矢量图标标记：' + $status) }
            if ((Get-AppearanceHelp $case.Button) -notlike '*外观*' -and (Get-AppearanceHelp $case.Button) -notlike '*白天*' -and (Get-AppearanceHelp $case.Button) -notlike '*黑夜*') {
                throw ($case.Name + ' 缺少外观说明提示')
            }
        }
        if ($lightButton.Current.BoundingRectangle.Left -ge $autoButton.Current.BoundingRectangle.Left -or
            $autoButton.Current.BoundingRectangle.Left -ge $darkButton.Current.BoundingRectangle.Left) { throw '外观三档顺序变化' }
        if ($lightButton.Current.BoundingRectangle.Width -lt 24 -or $lightButton.Current.BoundingRectangle.Height -lt 20) { throw '外观图标按钮尺寸过小' }
        if ($autoButton.GetCurrentPattern($toggle).Current.ToggleState -ne [Windows.Automation.ToggleState]::On) { throw '缺少 appearance 时默认不是自动档' }
        if ($lightButton.GetCurrentPattern($toggle).Current.ToggleState -ne [Windows.Automation.ToggleState]::Off) { throw '默认自动档时白天不应选中' }
        if ($darkButton.GetCurrentPattern($toggle).Current.ToggleState -ne [Windows.Automation.ToggleState]::Off) { throw '默认自动档时黑夜不应选中' }
        if ([IO.File]::ReadAllText($iniPath) -notmatch '(?m)^appearance=auto\s*$') { throw '老配置没有迁移 appearance=auto' }

        # 07:00 前黑夜 -> 07:00 白天；19:00 前白天 -> 19:00 黑夜（时钟来自注入文件）
        Set-Content -LiteralPath $clockFile -Value '2026-12-11T06:59:00' -Encoding Ascii
        Wait-Appearance '当前显示黑夜'
        Set-Content -LiteralPath $clockFile -Value '2026-12-11T07:00:00' -Encoding Ascii
        Wait-Appearance '当前显示白天'
        Set-Content -LiteralPath $clockFile -Value '2026-12-11T18:59:59' -Encoding Ascii
        Wait-Appearance '当前显示白天'
        Set-Content -LiteralPath $clockFile -Value '2026-12-11T19:00:00' -Encoding Ascii
        Wait-Appearance '当前显示黑夜'

        # 手动档：写回 ini、立即生效，且不随时钟变化
        $lightButton.GetCurrentPattern($toggle).Toggle()
        $null = Wait-Ui { [IO.File]::ReadAllText($iniPath) -match '(?m)^appearance=light\s*$' } '白天档没有写入 ini'
        Wait-Appearance '当前显示白天'
        if ($lightButton.GetCurrentPattern($toggle).Current.ToggleState -ne [Windows.Automation.ToggleState]::On) { throw '白天档图标没有选中' }
        if ($autoButton.GetCurrentPattern($toggle).Current.ToggleState -ne [Windows.Automation.ToggleState]::Off) { throw '白天档选中时自动档仍选中' }
        if ($darkButton.GetCurrentPattern($toggle).Current.ToggleState -ne [Windows.Automation.ToggleState]::Off) { throw '白天档选中时黑夜档仍选中' }
        Save-Window $settings 'appearance-light.png'
        Set-Content -LiteralPath $clockFile -Value '2026-12-11T23:00:00' -Encoding Ascii
        Start-Sleep -Milliseconds 800
        if ((Get-AppearanceHelp $darkButton) -notlike '*当前显示白天*') { throw '手动白天档不应随时钟变成黑夜' }
        $darkButton.GetCurrentPattern($toggle).Toggle()
        $null = Wait-Ui { [IO.File]::ReadAllText($iniPath) -match '(?m)^appearance=dark\s*$' } '黑夜档没有写入 ini'
        Wait-Appearance '当前显示黑夜'
        if ($darkButton.GetCurrentPattern($toggle).Current.ToggleState -ne [Windows.Automation.ToggleState]::On) { throw '黑夜档图标没有选中' }
        if ($lightButton.GetCurrentPattern($toggle).Current.ToggleState -ne [Windows.Automation.ToggleState]::Off) { throw '黑夜档选中时白天档仍选中' }
        if ($autoButton.GetCurrentPattern($toggle).Current.ToggleState -ne [Windows.Automation.ToggleState]::Off) { throw '黑夜档选中时自动档仍选中' }
        Save-Window $settings 'appearance-dark.png'

        # 窄窗：外观开关、搜索框和窗口按钮仍可见且不互相重叠（SWP_NOSIZE 用 0x0001，这里用 0x0004 不动 Z 序）
        $handle = [IntPtr]$settings.Current.NativeWindowHandle
        [void][SmartZipUiTest]::SetWindowPos($handle, [IntPtr]::Zero, 40, 40, 720, 520, 0x0004)
        Start-Sleep -Milliseconds 600
        $narrowDark = Find-Element $settings '外观：黑夜'
        $narrowSearch = Find-Element $settings '搜索设置'
        $minimize = Find-Element $settings '最小化' 'Button'
        if (!$narrowDark -or !$narrowSearch -or !$minimize) { throw '窄窗下外观开关/搜索/窗口按钮不可见' }
        if ($narrowSearch.Current.BoundingRectangle.Right -gt $narrowDark.Current.BoundingRectangle.Left + 1) { throw '窄窗下搜索框与外观开关重叠' }
        if ($narrowDark.Current.BoundingRectangle.Right -gt $minimize.Current.BoundingRectangle.Left + 1) { throw '窄窗下外观开关与窗口按钮重叠' }
        Save-Window $settings 'appearance-narrow.png'

        # 重启读回
        (Find-Element $settings '关闭' 'Button').GetCurrentPattern($invoke).Invoke()
        $null = Wait-Ui { -not (Read-Window 'SmartZip 设置') } '设置窗口没有关闭'
        $null = Start-SmartZip
        $script:settings = Wait-Settings
        $darkAgain = Wait-Ui { Find-Element $script:settings '外观：黑夜' } '重启后找不到外观开关'
        if ($darkAgain.GetCurrentPattern($toggle).Current.ToggleState -ne [Windows.Automation.ToggleState]::On) { throw '重启后没有读回黑夜外观' }
        if ((Get-AppearanceHelp $darkAgain) -notlike '*当前显示黑夜*') { throw '重启后外观没有应用' }
        # 收尾恢复自动档
        $autoAgain = Find-Element $script:settings '外观：自动'
        $autoAgain.GetCurrentPattern($toggle).Toggle()
        $null = Wait-Ui { [IO.File]::ReadAllText($iniPath) -match '(?m)^appearance=auto\s*$' } '恢复自动档失败'
        if ($autoAgain.GetCurrentPattern($toggle).Current.ToggleState -ne [Windows.Automation.ToggleState]::On) { throw '恢复自动档后图标没有选中' }
    }
    Test-Case 'U19_task_password_display_by_protection' {
        # 起点应为未开启密码库保护（OnlyCase 单独运行与全量运行都一致）。
        if ([IO.File]::ReadAllText($iniPath) -match '(?m)^\[passwordVault\]') { throw 'U19 需要从关闭密码库保护的状态开始' }
        function Read-DetailText {
            $el = Find-Element $script:settings '任务文字详情'
            if (!$el) { return '' }
            $p = $null
            if ($el.TryGetCurrentPattern([Windows.Automation.TextPattern]::Pattern, [ref]$p)) {
                try { return $p.DocumentRange.GetText(-1) } catch { }
            }
            $v = $null
            if ($el.TryGetCurrentPattern($valuePattern, [ref]$v)) {
                try { return $v.Current.Value } catch { }
            }
            return ''
        }
        function Select-TaskRow([string]$filePath) {
            $walker = [Windows.Automation.TreeWalker]::RawViewWalker
            $row = Wait-Ui {
                $nameElement = Find-Element $script:settings $filePath 'TextBlock'
                while ($nameElement -and $nameElement.Current.ClassName -ne 'DataGridRow') { $nameElement = $walker.GetParent($nameElement) }
                if ($nameElement) { $nameElement.GetCurrentPattern([Windows.Automation.SelectionItemPattern]::Pattern).Select(); $nameElement }
            } ('任务列表未显示 ' + $filePath)
        }
        function Find-VisibleButton([string]$name) {
            $button = Find-Element $script:settings $name 'Button'
            if (!$button) { return $null }
            try {
                if ($button.Current.IsOffscreen) { return $null }
                $rect = $button.Current.BoundingRectangle
                if ($rect.Width -le 0 -or $rect.Height -le 0) { return $null }
            } catch [Windows.Automation.ElementNotAvailableException] { return $null }
            return $button
        }

        # 1) 未开启保护：任务详情直接显示明文密码、没有「显示密码」按钮，日志保留明文。
        $zipU = Join-Path $workspacePath 'unprotected-task.7z'
        & $sevenZip a -t7z -mhe=on "-p$archivePassword" $zipU (Join-Path $demo '*') | Out-Null
        if ($LASTEXITCODE -ne 0) { throw '无法创建未保护任务密码测试压缩包' }
        foreach ($f in 'log.txt','cmdLog.txt','SmartZip.log') {
            $p = Join-Path $workspacePath $f
            if (Test-Path -LiteralPath $p) { Remove-Item -LiteralPath $p -Force }
        }
        $outU = (New-Item -ItemType Directory -Path (Join-Path $workspacePath 'unprotected-out')).FullName
        $reportU = Join-Path $workspacePath 'unprotected-result.json'
        Wait-SmartZip (Start-SmartZip @('x', '--notify=off', '--layout=direct', "--output=$outU", "--result=$reportU", $zipU))
        if (!(Test-Path -LiteralPath (Join-Path $outU '文档\安装指南.txt'))) { throw '未保护任务没有解压产物' }
        $taskLogU = [IO.File]::ReadAllText((Join-Path $workspacePath 'SmartZip.log'), [Text.Encoding]::UTF8)
        if ($taskLogU -notmatch ('(?m)^  密码: ' + [regex]::Escape($archivePassword) + '\s*$')) { throw '未开保护时任务记录没有保存明文密码' }
        $cmdLogU = [IO.File]::ReadAllText((Join-Path $workspacePath 'cmdLog.txt'), [Text.Encoding]::UTF8)
        $logU = [IO.File]::ReadAllText((Join-Path $workspacePath 'log.txt'), [Text.Encoding]::UTF8)
        if ($cmdLogU -notmatch [regex]::Escape('-p' + $archivePassword)) { throw '未开保护时 cmdLog 没有保留明文密码' }
        if ($logU -notmatch [regex]::Escape('-p' + $archivePassword)) { throw '未开保护时 log 没有保留明文密码' }
        if ($cmdLogU -match '-p\*\*\*' -or $cmdLogU -match '匹配:\s*\*\*\*') { throw '未开保护时 cmdLog 仍被脱敏' }
        if ($logU -match '-p\*\*\*' -or $logU -match '匹配:\s*\*\*\*') { throw '未开保护时 log 仍被脱敏' }
        Select-Page $settings '任务列表' '任务日志'
        $null = Select-TaskRow $zipU
        $null = Wait-Ui {
            $open = Find-Element $script:settings '打开产物' 'Button'
            $open -and $open.Current.IsEnabled
        } '未保护任务明细未加载'
        $detailU = Wait-Ui {
            $text = Read-DetailText
            if ($text -match ('密码: ' + [regex]::Escape($archivePassword))) { $text }
        } '未保护任务详情没有直接显示明文密码'
        $unexpectedButton = Find-VisibleButton '显示密码'
        if ($unexpectedButton) { throw ('未开密码库保护时不应出现「显示密码」按钮 offscreen=' + $unexpectedButton.Current.IsOffscreen + ' rect=' + $unexpectedButton.Current.BoundingRectangle.ToString()) }
        Save-Window $settings 'smartzip-task-unprotected-password.png'

        # 2) 开启保护：任务详情显示「密码: ***」+「显示密码」，输入解锁密码后才能查看；日志脱敏且 cmdLog 禁用。
        Select-Page $settings '密码库' '解压设置'
        # 页面切换后密码列表异步加载，等列表和开关都稳定可用再切换，避免按钮状态回写与自动化点击竞争。
        $protectionToggle = Wait-Ui {
            $toggleEl = Find-Element $settings '密码库保护' 'CheckBox'
            $exportBtn = Find-Element $settings '导出密码' 'Button'
            if ($toggleEl -and $toggleEl.Current.IsEnabled -and $exportBtn -and $exportBtn.Current.IsEnabled) { $toggleEl }
        } '找不到可用的密码库保护开关'
        $protectionToggle.GetCurrentPattern($toggle).Toggle()
        $protoDialog = Wait-Window '开启密码库保护'
        Enter-Password $protoDialog '解锁密码' $vaultPassword
        Enter-Password $protoDialog '确认解锁密码' $vaultPassword
        Use-Button $protoDialog '开启保护'
        $null = Wait-Ui { [IO.File]::ReadAllText($iniPath) -match '(?m)^\[passwordVault\]' } '密码库保护未开启'
        $zipP = Join-Path $workspacePath 'protected-task.7z'
        & $sevenZip a -t7z -mhe=on "-p$archivePassword" $zipP (Join-Path $demo '*') | Out-Null
        if ($LASTEXITCODE -ne 0) { throw '无法创建受保护任务密码测试压缩包' }
        foreach ($f in 'log.txt','cmdLog.txt','SmartZip.log') {
            $p = Join-Path $workspacePath $f
            if (Test-Path -LiteralPath $p) { Remove-Item -LiteralPath $p -Force }
        }
        $outP = (New-Item -ItemType Directory -Path (Join-Path $workspacePath 'protected-out')).FullName
        # 交互模式才会弹解锁窗口；静默模式的锁定行为由无头 U27_silent_locked_vault 覆盖。
        $task = Start-SmartZip @('x', '--layout=direct', "--output=$outP", $zipP)
        $unlockDialog = Wait-Window 'SmartZip - 解锁密码库'
        Enter-Password $unlockDialog '密码' $vaultPassword
        Use-Button $unlockDialog '确定'
        Wait-SmartZip $task
        if (!(Test-Path -LiteralPath (Join-Path $outP '文档\安装指南.txt'))) { throw '受保护任务没有解压产物' }
        $taskLogP = [IO.File]::ReadAllText((Join-Path $workspacePath 'SmartZip.log'), [Text.Encoding]::UTF8)
        if ($taskLogP.Contains($archivePassword)) { throw '受保护任务记录包含明文密码' }
        if ($taskLogP -notmatch '(?m)^  密码模式: ask\s*$') { throw '受保护任务记录没有加密保存密码' }
        $logP = [IO.File]::ReadAllText((Join-Path $workspacePath 'log.txt'), [Text.Encoding]::UTF8)
        if ($logP.Contains($archivePassword)) { throw '受保护任务 log.txt 包含明文密码' }
        if ($logP -match [regex]::Escape('-p' + $archivePassword)) { throw '受保护任务 log.txt 的 -p 未脱敏' }
        $cmdLogPath = Join-Path $workspacePath 'cmdLog.txt'
        if ((Test-Path -LiteralPath $cmdLogPath) -and [IO.File]::ReadAllBytes($cmdLogPath).Length -gt 0) { throw '开启密码库保护后 cmdLog 应继续禁用' }
        Select-Page $settings '任务列表' '任务日志'
        $null = Select-TaskRow $zipP
        $null = Wait-Ui {
            $open = Find-Element $script:settings '打开产物' 'Button'
            $open -and $open.Current.IsEnabled
        } '受保护任务明细未加载'
        $detailP = Wait-Ui {
            $text = Read-DetailText
            if ($text -match '密码: \*\*\*') { $text }
        } '受保护任务详情没有显示「密码: ***」'
        $null = Wait-Ui { Find-VisibleButton '显示密码' } '受保护任务详情没有显示密码按钮'
        Use-Button $settings '显示密码'
        $reveal = Wait-Window '显示任务密码'
        Enter-Password $reveal '解锁密码' $vaultPassword
        Use-Button $reveal '显示'
        $message = Wait-Window '任务密码'
        $elements = $message.FindAll([Windows.Automation.TreeScope]::Descendants, [Windows.Automation.Condition]::TrueCondition)
        $found = $false
        foreach ($element in $elements) {
            if ($element.Current.Name -match [regex]::Escape($archivePassword)) { $found = $true }
        }
        if (!$found) { throw '受保护任务密码窗口没有显示原始密码' }
        Save-Window $message 'smartzip-task-protected-password.png'
        Close-NativeDialog $message

        # 收尾：关闭密码库保护，恢复后续用例需要的状态。
        Select-Page $settings '密码库' '解压设置'
        # 等锁定的密码库页状态加载完成（出现解锁按钮）再关闭保护，避免异步状态回写竞争。
        $switch = Wait-Ui {
            $control = Find-Element $settings '密码库保护' 'CheckBox'
            $unlockBtn = Find-Element $settings '解锁密码库' 'Button'
            if ($control -and $control.Current.IsEnabled -and $unlockBtn) { $control }
        } '密码库保护开关不可用'
        $switch.GetCurrentPattern($toggle).Toggle()
        $offDialog = Wait-Window '关闭密码库保护'
        Enter-Password $offDialog '解锁密码' $vaultPassword
        Use-Button $offDialog '关闭保护'
        $null = Wait-Ui { [IO.File]::ReadAllText($iniPath) -notmatch '(?m)^\[passwordVault\]' } '关闭密码库保护失败'
    }

    Test-Case 'U22_task_timeline_layout' {
        # 用合成任务日志定向检查瀑布图：顶部解释行已移除、图例保留、
        # 「最耗时」徽标在窄窗/深层缩进/超长步骤名场景下仍完整显示。
        $logPath = Join-Path $workspacePath 'SmartZip.log'
        $sourceA = Join-Path $workspacePath '合成瀑布图A.7z'
        $sourceB = Join-Path $workspacePath '合成瀑布图B.7z'
        $idA = 'a2290001-0000-4000-8000-000000000001'
        $idB = 'a2290002-0000-4000-8000-000000000002'
        $longName = '这是一个特别特别长的步骤名称用来验证省略号会优先截断步骤名而不会把最右侧的最耗时徽标裁掉'
        $blockA = @(
            "[2026-12-17 12:00:00] $sourceA"
            '  结果: 成功'
            "  任务: $idA x"
            '  计时: 1'
            '  提交: 1000000000000'
            '  开始: 1000000000000'
            '  结束: 1000000015000'
            '  总耗时: 15000'
            '  阶段: 1 0 0 200 ok group 嵌套解压'
            '  阶段: 2 1 0 150 ok normal 读取配置'
            '  阶段: 3 1 150 3000 ok normal 列目录与加密检测'
            '  阶段: 4 1 3150 11000 ok normal 自动尝试密码'
            '  阶段: 5 1 14150 400 ok normal 实际解压'
            '  阶段: 6 1 14550 450 ok normal 输出整理'
            "  输入: $sourceA"
        ) -join $lines
        $blockB = @(
            "[2026-12-17 12:01:00] $sourceB"
            '  结果: 成功'
            "  任务: $idB x"
            '  计时: 1'
            '  提交: 1000000000000'
            '  开始: 1000000000000'
            '  结束: 1000000011100'
            '  总耗时: 11100'
            '  阶段: 1 0 0 200 ok group 嵌套解压'
            '  阶段: 2 1 100 500 ok normal 嵌套解压一级'
            '  阶段: 3 2 600 500 ok normal 嵌套解压二级'
            '  阶段: 4 3 1100 500 ok normal 嵌套解压三级'
            "  阶段: 5 4 1600 9000 ok normal $longName"
            '  阶段: 6 1 10600 500 ok normal 输出整理'
            "  输入: $sourceB"
        ) -join $lines
        $existing = if (Test-Path -LiteralPath $logPath) { [IO.File]::ReadAllText($logPath, [Text.Encoding]::UTF8) } else { '' }
        $kept = @()
        foreach ($block in ($existing -split "`n===== SmartZip log =====")) {
            $trimmed = $block.Trim("`r`n ")
            if ($trimmed -and $trimmed -notmatch '合成瀑布图[AB]\.7z') { $kept += $trimmed }
        }
        $kept += $blockA
        $kept += $blockB
        [IO.File]::WriteAllText($logPath, (($kept -join "`n===== SmartZip log =====`n") + "`n===== SmartZip log =====`n"), (New-Object System.Text.UTF8Encoding($false)))

        function Find-TimelineTexts([string]$name) {
            $match = [Windows.Automation.PropertyCondition]::new($uia::NameProperty, $name)
            $found = @()
            try { $found = @($script:settings.FindAll($types::Descendants, $match)) } catch [Windows.Automation.ElementNotAvailableException] { }
            return $found
        }
        function Select-TimelineRow([string]$filePath) {
            $walker = [Windows.Automation.TreeWalker]::RawViewWalker
            $null = Wait-Ui {
                $nameElement = Find-Element $script:settings $filePath 'TextBlock'
                while ($nameElement -and $nameElement.Current.ClassName -ne 'DataGridRow') { $nameElement = $walker.GetParent($nameElement) }
                if ($nameElement) { $nameElement.GetCurrentPattern([Windows.Automation.SelectionItemPattern]::Pattern).Select(); $nameElement }
            } ('任务列表未显示 ' + $filePath)
        }
        function Read-TimelineDetailText {
            $el = Find-Element $script:settings '任务文字详情'
            if (!$el) { return '' }
            $p = $null
            if ($el.TryGetCurrentPattern([Windows.Automation.TextPattern]::Pattern, [ref]$p)) {
                try { return $p.DocumentRange.GetText(-1) } catch { }
            }
            $v = $null
            if ($el.TryGetCurrentPattern($valuePattern, [ref]$v)) {
                try { return $v.Current.Value } catch { }
            }
            return ''
        }
        function Assert-TimelineChrome {
            $stepsLabel = Wait-Ui { Find-Element $script:settings '步骤' 'TextBlock' } '找不到瀑布图步骤表头'
            $axisStart = Wait-Ui { Find-Element $script:settings '时间轴起点' 'TextBlock' } '找不到时间轴起点'
            $tab = Wait-Ui { Find-Element $script:settings '显示瀑布图' } '找不到瀑布图页签'
            foreach ($label in @('成功', '最耗时', '失败', '排队', '等待输入', '进行中', '未测量')) {
                $ok = $false
                foreach ($element in @(Find-TimelineTexts $label)) {
                    try {
                        $r = $element.Current.BoundingRectangle
                        if ($r.Top -ge ($tab.Current.BoundingRectangle.Bottom - 2) -and $r.Bottom -le ($stepsLabel.Current.BoundingRectangle.Top + 4)) { $ok = $true; break }
                    } catch [Windows.Automation.ElementNotAvailableException] { }
                }
                if (!$ok) { throw ('瀑布图图例缺少「' + $label + '」') }
            }
            $all = $script:settings.FindAll($types::Descendants, [Windows.Automation.Condition]::TrueCondition)
            foreach ($element in $all) {
                try {
                    $name = $element.Current.Name
                    if ($name -and ($name.Contains('条形位置') -or $name.Contains('MSIX 入口时间未计入'))) { throw ('瀑布图顶部仍显示解释文字：' + $name) }
                } catch [Windows.Automation.ElementNotAvailableException] { }
            }
            return @{ Steps = $stepsLabel; Axis = $axisStart }
        }
        function Get-LongestBadge($chrome) {
            $stepsTop = $chrome.Steps.Current.BoundingRectangle.Top
            foreach ($element in @(Find-TimelineTexts '最耗时')) {
                try {
                    $r = $element.Current.BoundingRectangle
                    if ($r.Top -gt ($stepsTop - 2) -and $r.Width -gt 0) { return $element }
                } catch [Windows.Automation.ElementNotAvailableException] { }
            }
            return $null
        }

        Select-Page $script:settings '任务列表' '任务日志'
        $originalWidth = 0
        $originalHeight = 0
        try {
            $handle = [IntPtr]$script:settings.Current.NativeWindowHandle
            $originalRect = $script:settings.Current.BoundingRectangle
            $originalWidth = [int]$originalRect.Width
            $originalHeight = [int]$originalRect.Height

            # 默认宽度
            Select-TimelineRow $sourceA
            $nameA = Wait-Ui { Find-Element $script:settings '自动尝试密码，成功，11.00 秒，最耗时' 'TextBlock' } '瀑布图未显示「自动尝试密码」最耗时行'
            $chrome = Assert-TimelineChrome
            $badgeA = Wait-Ui { Get-LongestBadge $chrome } '找不到瀑布图的「最耗时」徽标'
            $rectA = $badgeA.Current.BoundingRectangle
            $axisLeft = $chrome.Axis.Current.BoundingRectangle.Left
            if ($rectA.Width -lt 26) { throw ('默认宽度下「最耗时」徽标宽度不足：' + $rectA.Width) }
            if ($rectA.Right -gt ($axisLeft + 1)) { throw ('默认宽度下「最耗时」徽标超出步骤列：' + $rectA.Right + ' > ' + $axisLeft) }
            Save-Window $script:settings 'smartzip-timeline.png'

            # 文字详情仍保留「计时起点」说明
            $textTab = Wait-Ui { Find-Element $script:settings '显示文字详情' } '找不到文字详情页签'
            $textTab.GetCurrentPattern($toggle).Toggle()
            $null = Wait-Ui { (Read-TimelineDetailText) -match '计时起点: 收到启动命令后开始' } '文字详情缺少「计时起点」说明'
            $waterTab = Wait-Ui { Find-Element $script:settings '显示瀑布图' } '找不到瀑布图页签'
            $waterTab.GetCurrentPattern($toggle).Toggle()
            $null = Wait-Ui { Find-Element $script:settings '自动尝试密码，成功，11.00 秒，最耗时' 'TextBlock' } '切回瀑布图失败'

            # 窄窗（窗口最小宽度附近，步骤列触发 MinWidth=132）：徽标仍完整，深层缩进 + 超长步骤名只省略名字
            [void][SmartZipUiTest]::SetWindowPos($handle, [IntPtr]::Zero, 40, 40, 720, 900, 0x0004)
            Start-Sleep -Milliseconds 600
            Select-TimelineRow $sourceA
            $null = Wait-Ui { Find-Element $script:settings '自动尝试密码，成功，11.00 秒，最耗时' 'TextBlock' } '窄窗下未显示「自动尝试密码」行'
            $chrome = Assert-TimelineChrome
            $badgeNarrow = Wait-Ui { Get-LongestBadge $chrome } '窄窗下找不到「最耗时」徽标'
            $rectNarrow = $badgeNarrow.Current.BoundingRectangle
            $axisLeftNarrow = $chrome.Axis.Current.BoundingRectangle.Left
            if ($rectNarrow.Width -lt 26) { throw ('窄窗下「最耗时」徽标宽度不足：' + $rectNarrow.Width) }
            if ($rectNarrow.Right -gt ($axisLeftNarrow + 1)) { throw ('窄窗下「最耗时」徽标被裁掉：' + $rectNarrow.Right + ' > ' + $axisLeftNarrow) }
            Save-Window $script:settings 'smartzip-timeline-narrow.png'

            Select-TimelineRow $sourceB
            $longAutomation = $longName + '，成功，9.00 秒，最耗时'
            $longElement = Wait-Ui { Find-Element $script:settings $longAutomation 'TextBlock' } '窄窗下未显示超长步骤名的最耗时行'
            $chrome = Assert-TimelineChrome
            $badgeLong = Wait-Ui { Get-LongestBadge $chrome } '超长步骤名行找不到「最耗时」徽标'
            $rectLong = $badgeLong.Current.BoundingRectangle
            $axisLeftLong = $chrome.Axis.Current.BoundingRectangle.Left
            if ($rectLong.Width -lt 26) { throw ('超长步骤名下「最耗时」徽标宽度不足：' + $rectLong.Width) }
            if ($rectLong.Right -gt ($axisLeftLong + 1)) { throw ('超长步骤名把「最耗时」徽标挤出列宽：' + $rectLong.Right + ' > ' + $axisLeftLong) }
            if ($longElement.Current.BoundingRectangle.Width -ge 80) { throw ('窄窗下超长步骤名没有收缩省略：' + $longElement.Current.BoundingRectangle.Width) }
            Save-Window $script:settings 'smartzip-timeline-long-narrow.png'

            # 恢复默认宽度，确认超长步骤名正常省略、徽标仍完整
            [void][SmartZipUiTest]::SetWindowPos($handle, [IntPtr]::Zero, 40, 40, $originalWidth, $originalHeight, 0x0004)
            Start-Sleep -Milliseconds 600
            Select-TimelineRow $sourceB
            $longElement = Wait-Ui { Find-Element $script:settings $longAutomation 'TextBlock' } '默认宽度下未显示超长步骤名的最耗时行'
            $chrome = Assert-TimelineChrome
            $badgeLongWide = Wait-Ui { Get-LongestBadge $chrome } '默认宽度下找不到「最耗时」徽标'
            $rectLongWide = $badgeLongWide.Current.BoundingRectangle
            $axisLeftWide = $chrome.Axis.Current.BoundingRectangle.Left
            if ($rectLongWide.Width -lt 26) { throw ('默认宽度下超长步骤名的「最耗时」徽标宽度不足：' + $rectLongWide.Width) }
            if ($rectLongWide.Right -gt ($axisLeftWide + 1)) { throw ('默认宽度下超长步骤名把「最耗时」徽标挤出列宽：' + $rectLongWide.Right + ' > ' + $axisLeftWide) }
            if ($longElement.Current.BoundingRectangle.Width -ge 220) { throw ('默认宽度下超长步骤名没有按列宽收缩：' + $longElement.Current.BoundingRectangle.Width) }
            Save-Window $script:settings 'smartzip-timeline-long.png'
        } finally {
            try {
                $restoreHandle = [IntPtr]$script:settings.Current.NativeWindowHandle
                if ($originalWidth -gt 0 -and $originalHeight -gt 0) {
                    [void][SmartZipUiTest]::SetWindowPos($restoreHandle, [IntPtr]::Zero, 40, 40, $originalWidth, $originalHeight, 0x0004)
                }
            } catch { }
        }
    }

    Test-Case 'U23_unc_path_status' {
        Select-Page $settings '常规' '解压设置'
        $copyWasOn = Ensure-CopyOptionsExpanded $settings
        $field = Wait-Ui { Find-Element $settings '复制目标文件夹' 'TextBox' } '找不到 复制目标文件夹输入框'
        $original = $field.GetCurrentPattern($valuePattern).Current.Value
        try {
            # 合法可达的 UNC 路径必须显示绿色通过（VM 内本机管理共享，无需访问外部 NAS）
            $field.GetCurrentPattern($valuePattern).SetValue('\\localhost\C$\Windows')
            $null = Wait-Ui { Find-Element $settings '复制目标文件夹：文件夹可读取，解压结果会复制到这里。' } '可访问 UNC 路径没有显示通过'
            Start-Sleep -Milliseconds 250
            Save-Window $settings 'smartzip-unc-path-valid.png'
            # 不可达 UNC 超时仍要显示红色警告和原因
            $field.GetCurrentPattern($valuePattern).SetValue('\\192.0.2.1\share\sub')
            $null = Wait-Ui { Find-Element $settings '复制目标文件夹：路径检查超时，网络位置可能不可达或响应太慢。' } '不可达 UNC 路径没有显示超时原因'
            Start-Sleep -Milliseconds 250
            Save-Window $settings 'smartzip-unc-path-timeout.png'
            # 合法 UNC 上级下尚未创建的子文件夹仍可按“尚不存在，保存后会创建”通过
            $field.GetCurrentPattern($valuePattern).SetValue('\\localhost\C$\__SmartZip_231_missing__')
            $null = Wait-Ui { Find-Element $settings '复制目标文件夹：文件夹尚不存在，保存后会创建。' } '可创建的 UNC 子文件夹没有显示通过'
        } finally {
            $field.GetCurrentPattern($valuePattern).SetValue($original)
            Start-Sleep -Milliseconds 700
            Restore-CopyOptions $settings $copyWasOn
        }
    }

    Test-Case 'U25_preview_encrypted_cache_not_persisted' {
        $oldLocal = $env:LOCALAPPDATA
        $isoLocal = Join-Path $workspacePath 'preview-cache-localappdata'
        if (Test-Path -LiteralPath $isoLocal) { Remove-Item -LiteralPath $isoLocal -Recurse -Force }
        New-Item -ItemType Directory -Path $isoLocal -Force | Out-Null
        $cacheDir = Join-Path $isoLocal 'SmartZip\PreviewCache'
        try {
            $env:LOCALAPPDATA = $isoLocal

            # 1) 加密/需密码的包：解锁预览后不能把目录/展开树明文写入缓存
            $previewProcess = Start-SmartZip @('preview', $secretZip)
            $window = Wait-Ui {
                $candidate = Read-Window 'SmartZip - 解压前预览'
                if ($candidate) { $candidate }
            } '加密预览窗口未出现'
            try {
                $null = Wait-Ui { Find-Element $window '文档\' 'TreeViewItem' } '自动解锁后未显示目录'
            } catch {
                $unlockButton = Find-Element $window '输入密码预览' 'Button'
                if ($unlockButton) {
                    Use-Button $window '输入密码预览'
                    $dialog = Wait-Window 'SmartZip - 输入密码'
                    Enter-Password $dialog '密码' $archivePassword
                    Use-Button $dialog '确定'
                }
                $null = Wait-Ui { Find-Element $window '文档\' 'TreeViewItem' } '输入密码后加密预览未显示目录'
            }
            Save-Window $window 'smartzip-preview-encrypted-cache.png'
            Use-Button $window '关闭'
            Wait-SmartZip $previewProcess
            $encCaches = @(Get-ChildItem -LiteralPath $cacheDir -Filter 'preview_*.cache' -File -ErrorAction SilentlyContinue)
            if ($encCaches.Count -gt 0) {
                $leak = [IO.File]::ReadAllText($encCaches[0].FullName)
                throw ('加密预览不应写明文缓存，却生成了 ' + $encCaches.Count + ' 个文件：' + $encCaches[0].Name + ' leak=' + ($leak -match '安装指南|文档'))
            }

            # 2) 非加密包仍正常使用缓存，确认缓存功能没有被整体关闭
            $publicProcess = Start-SmartZip @('preview', $publicZip)
            $publicWindow = Wait-Ui {
                $candidate = Read-Window 'SmartZip - 解压前预览'
                if (Find-Element $candidate '文档\' 'TreeViewItem') { $candidate }
            } '普通预览未显示目录'
            Use-Button $publicWindow '关闭'
            Wait-SmartZip $publicProcess
            $plainCaches = @(Get-ChildItem -LiteralPath $cacheDir -Filter 'preview_*.cache' -File -ErrorAction SilentlyContinue)
            if ($plainCaches.Count -eq 0) { throw '普通预览仍应正常写入缓存' }
        } finally {
            $env:LOCALAPPDATA = $oldLocal
        }
    }

    Test-Case 'U26_relative_path_settings' {
        Select-Page $settings '常规' '解压设置'
        $targetField = Wait-Ui { Find-Element $settings '解压结果保存位置' 'TextBox' } '找不到 解压结果保存位置输入框'
        $originalTarget = $targetField.GetCurrentPattern($valuePattern).Current.Value
        try {
            # 相对路径按程序目录解析，与运行时 RelativePath 规则一致
            $targetField.GetCurrentPattern($valuePattern).SetValue('示例资料')
            $null = Wait-Ui { Find-Element $settings '解压结果保存位置：文件夹可读取。' } '相对 targetDir 没有显示读取通过'
            Select-Page $settings '常规' '解压设置'
            $copyWasOn = Ensure-CopyOptionsExpanded $settings
            $copyField = Wait-Ui { Find-Element $settings '复制目标文件夹' 'TextBox' } '找不到 复制目标文件夹输入框'
            $originalCopy = $copyField.GetCurrentPattern($valuePattern).Current.Value
            try {
                $copyField.GetCurrentPattern($valuePattern).SetValue('示例资料\新建复制子目录')
                $null = Wait-Ui { Find-Element $settings '复制目标文件夹：文件夹尚不存在，保存后会创建。' } '相对 copyToDir 没有按程序目录解析'
                Save-Window $settings 'smartzip-relative-path-settings.png'
            } finally {
                $copyField.GetCurrentPattern($valuePattern).SetValue($originalCopy)
                Start-Sleep -Milliseconds 400
                Restore-CopyOptions $settings $copyWasOn
            }
        } finally {
            Select-Page $settings '常规' '解压设置'
            $targetField.GetCurrentPattern($valuePattern).SetValue($originalTarget)
            Start-Sleep -Milliseconds 500
        }
    }
    Test-Case 'U31_about_project_icon_buttons' {
        Select-Page $settings '关于'
        $expected = @(
            @('GitHub 项目', '打开 GitHub 项目主页'),
            @('Star 收藏', '在 GitHub 上 Star 收藏 SmartZip')
        )
        $windowRect = $settings.Current.BoundingRectangle
        $rects = @()
        foreach ($item in $expected) {
            $button = Wait-Ui {
                $b = Find-Element $settings $item[0] 'Button'
                if ($b -and $b.Current.BoundingRectangle.Width -gt 30) { $b }
            } ('找不到关于页图标按钮 ' + $item[0])
            if ($button.Current.HelpText -ne $item[1]) { throw ('图标按钮提示不正确：' + $item[0] + ' / ' + $button.Current.HelpText) }
            $r = $button.Current.BoundingRectangle
            if ($r.Width -lt 60 -or $r.Width -gt 260 -or $r.Height -lt 32 -or $r.Height -gt 44) { throw ('图标按钮尺寸异常：' + $item[0] + ' ' + $r.Width + 'x' + $r.Height) }
            $null = Wait-Ui { Find-Element $button $item[0] } ('图标按钮缺少可见文字标签 ' + $item[0])
            if ($r.Left -lt $windowRect.Left -or $r.Right -gt $windowRect.Right -or $r.Top -lt $windowRect.Top -or $r.Bottom -gt $windowRect.Bottom) { throw ('图标按钮超出窗口：' + $item[0]) }
            $rects += [pscustomobject]@{ Name = $item[0]; Rect = $r }
        }
        for ($i = 0; $i -lt $rects.Count; $i++) {
            for ($j = $i + 1; $j -lt $rects.Count; $j++) {
                $a = $rects[$i].Rect; $b = $rects[$j].Rect
                $overlap = -not ($a.Right -le $b.Left + 0.5 -or $b.Right -le $a.Left + 0.5 -or $a.Bottom -le $b.Top + 0.5 -or $b.Bottom -le $a.Top + 0.5)
                if ($overlap) { throw ('图标按钮重叠：' + $rects[$i].Name + ' / ' + $rects[$j].Name) }
            }
        }
        if (Find-Element $settings 'GitHub 项目' 'Hyperlink') { throw '旧文字链接 GitHub 项目 应替换为图标按钮' }
        Save-Window $settings 'smartzip-about-icon-buttons.png'
    }
} finally {
    $processes = @(Get-Process SmartZip.UiTest, SmartZip.Settings -ErrorAction SilentlyContinue | Where-Object { $_.Path -eq $exe -or $_.Path -eq $settingsExe })
    foreach ($process in $processes) { if (!$process.HasExited) { [void]$process.CloseMainWindow() } }
    foreach ($process in $processes) { if (!$process.WaitForExit(1500)) { $process.Kill() } }
}

if ($failed) { exit 1 }
