# 解压前预览定向测试（在测试机 tester 交互式会话中运行；合成密码夹具，不读真实密码库）：
# 加密外层自动按密码库试出预览 / 嵌套加密递归解锁并优先复用上一步密码 / 密码库全不命中才请求手输 / 无内层大包确认框与成功无残留等待按钮 / 选中样式。
# 用法：把发布包与 bin31 结构放在 C:\SmartZipTest，或传入 -Root/-BinDir/-OutDir；结果写到 -OutDir。
# 只用合成密码与独立夹具，不读取主人真实密码库；所有产物写 C:\SmartZipTest\out，由主机拷回。
param(
    [string]$Root = 'C:\SmartZipTest',
    [string]$OutDir = 'C:\SmartZipTest\out',
    [string]$BinDir = 'C:\SmartZipTest\bin31',
    [string]$Password = 'PreviewPass29!',
    [string]$VaultPassword = 'VaultUnlock29!',
    [string]$RealSample = 'C:\SmartZipTest\fixtures29\C5262_1130_180351.zip'
)
$ErrorActionPreference = 'Stop'
$nl = [string][char]13 + [string][char]10
$script:ws = ''
$script:exe = ''
$script:shots = Join-Path $OutDir 'shots'
$script:casesOut = Join-Path $OutDir 'cases'
New-Item -ItemType Directory -Path $OutDir -Force | Out-Null
New-Item -ItemType Directory -Path $script:shots -Force | Out-Null
New-Item -ItemType Directory -Path $script:casesOut -Force | Out-Null
$logPath = Join-Path $OutDir 'harness.log'
function Log([string]$m) {
    $line = '[{0}] {1}' -f (Get-Date -Format 'HH:mm:ss.fff'), $m
    Write-Host $line
    Add-Content -LiteralPath $logPath -Value $line -Encoding UTF8
}

Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes, WindowsBase, System.Drawing, System.Windows.Forms
Add-Type -TypeDefinition @'
using System;
using System.Text;
using System.Runtime.InteropServices;
public static class Em29 {
    public delegate bool EnumProc(IntPtr h, IntPtr l);
    [DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
    [DllImport("user32.dll")] public static extern bool EnumWindows(EnumProc cb, IntPtr l);
    [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
    [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out RECT r);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern int GetWindowText(IntPtr h, StringBuilder s, int n);
    [DllImport("user32.dll")] public static extern bool EnumChildWindows(IntPtr h, EnumProc cb, IntPtr l);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern IntPtr SendMessage(IntPtr h, uint m, IntPtr w, StringBuilder l);
    public static string WindowText(IntPtr h) { var sb = new StringBuilder(8192); SendMessage(h, 0x000D, (IntPtr)8192, sb); return sb.ToString(); }
    [DllImport("user32.dll")] public static extern bool SetWindowPos(IntPtr h, IntPtr after, int x, int y, int cx, int cy, uint flags);
    [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
    [DllImport("kernel32.dll")] public static extern IntPtr GetConsoleWindow();
    [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int cmd);
    [StructLayout(LayoutKind.Sequential)] public struct RECT { public int Left, Top, Right, Bottom; }
    public static IntPtr FindExact(string title) {
        IntPtr f = IntPtr.Zero;
        EnumWindows((h, l) => { if (!IsWindowVisible(h)) return true; var t = new StringBuilder(512); GetWindowText(h, t, 512); if (t.ToString() == title) { f = h; return false; } return true; }, IntPtr.Zero);
        return f;
    }
}
'@
[void][Em29]::SetProcessDPIAware()
$console = [Em29]::GetConsoleWindow(); if ($console -ne [IntPtr]::Zero) { [void][Em29]::ShowWindow($console, 0) }
$types = [Windows.Automation.TreeScope]
$uia = [Windows.Automation.AutomationElement]
$invoke = [Windows.Automation.InvokePattern]::Pattern
$valuePattern = [Windows.Automation.ValuePattern]::Pattern
$selectionPattern = [Windows.Automation.SelectionItemPattern]::Pattern
$expandPattern = [Windows.Automation.ExpandCollapsePattern]::Pattern

function Get-WorkspaceProcesses {
    $list = @()
    foreach ($name in @('SmartZip', 'SmartZip.Settings', '7z')) {
        foreach ($p in @(Get-Process $name -ErrorAction SilentlyContinue)) {
            try { if ($p.Path -and $p.Path.StartsWith($script:ws, [StringComparison]::OrdinalIgnoreCase)) { $list += $p } } catch { }
        }
    }
    return $list
}
function Stop-All {
    foreach ($p in Get-WorkspaceProcesses) { try { $p.Kill(); $p.WaitForExit(3000) | Out-Null } catch { } }
    Start-Sleep -Milliseconds 500
}
function Clear-Clipboard {
    try { [System.Windows.Forms.Clipboard]::SetText('') } catch { }
}
function New-Workspace([string]$name) {
    $ws = Join-Path $Root ('cases\pw-' + $name)
    if (Test-Path $ws) { Remove-Item $ws -Recurse -Force }
    foreach ($d in @($ws, (Join-Path $ws 'AppData'), (Join-Path $ws 'Temp'))) { New-Item -ItemType Directory -Path $d -Force | Out-Null }
    foreach ($f in @('SmartZip.exe', 'SmartZip.Settings.exe', 'tar.exe', 'ico.ico')) {
        $s = Join-Path $BinDir $f
        if (Test-Path $s) { Copy-Item $s $ws -Force }
    }
    foreach ($d in @('Assets', '7-zip')) {
        $s = Join-Path $BinDir $d
        if (Test-Path $s) { Copy-Item $s (Join-Path $ws $d) -Recurse -Force }
    }
    $env:LOCALAPPDATA = Join-Path $ws 'AppData'
    $env:TEMP = Join-Path $ws 'Temp'; $env:TMP = $env:TEMP
    $env:SMARTZIP_PREVIEW_DEBUG = '1'
    $env:SMARTZIP_PREVIEW_STEP_DELAY = '0'
    Remove-Item Env:SMARTZIP_PREVIEW_PASSWORD_DELAY -ErrorAction SilentlyContinue
    Remove-Item Env:SMARTZIP_PREVIEW_MAX_PROBE_BYTES -ErrorAction SilentlyContinue
    $script:ws = $ws
    $script:exe = Join-Path $ws 'SmartZip.exe'
    return $ws
}
function Write-Ini([string]$ws, [string]$vaultKind, [string]$theme = 'light', [int]$Nesting = 1) {
    $lines = @('[set]', ('zipDir=' + (Join-Path $ws '7-zip')), ('nesting=' + $Nesting), ('nestingMuilt=' + $Nesting), 'partSkip=1',
        'autoUpdate=0', 'resultNotify=0', 'openFolderAfter=0', 'cmdLog=0', 'logLevel=0', ('appearance=' + $theme),
        'embeddedAuto=1', 'previewCache=0', 'winrarFallback=0', 'bsdtarFallback=1',
        ('bsdtarExe=' + (Join-Path $ws 'tar.exe')), ('icon=' + (Join-Path $ws 'ico.ico')), '[menu]', 'unZipName=智能解压', '[renameExt]')
    $lines += '[ext]'; $lines += '1=zip'; $lines += '2=rar'; $lines += '3=7z'; $lines += '4=001'; $lines += '5=cab'; $lines += '6=bz2'; $lines += '7=gz'; $lines += '8=gzip'; $lines += '9=tar'
    $lines += '[extExp]'; $lines += '1=^\d+$'; $lines += '2=zi'; $lines += '3=7'; $lines += '4=z'
    $lines += '[unZipCheckError]'; $lines += '1=Wrong password<--->1'
    $lines += '[unZipCheckSuccess]'; $lines += '1=Everything is Ok<--->1'
    switch ($vaultKind) {
        'hit' {
            # 正确的在最后；最后使用密码 wrong-a 也会作为候选先试，因此正确密码是第 4 条。
            $lines += '[password]'; $lines += '1=wrong-a'; $lines += '2=wrong-b'; $lines += '3=wrong-c'; $lines += ('4=' + $Password)
            $lines += '[passwordSort]'; $lines += '1=9'; $lines += '2=8'; $lines += '3=7'; $lines += '4=1'
            $lines += '[temp]'; $lines += 'lastPass=wrong-a'
        }
        'miss' {
            $lines += '[password]'; $lines += '1=wrong-a'; $lines += '2=wrong-b'; $lines += '3=wrong-c'
            $lines += '[passwordSort]'; $lines += '1=9'; $lines += '2=8'; $lines += '3=7'
            $lines += '[temp]'; $lines += 'lastPass=wrong-a'
        }
        'none' {
            $lines += '[password]'
            $lines += '[temp]'; $lines += 'lastPass='
        }
        'locked' {
            $sectionPath = Join-Path $Root 'payload\vault-protected.section'
            if (!(Test-Path $sectionPath)) { $sectionPath = Join-Path $Root 'scripts\vault-protected.section' }
            $section = Get-Content $sectionPath -Encoding UTF8
            $lines += $section
        }
    }
    [IO.File]::WriteAllText((Join-Path $ws 'SmartZip.ini'), (($lines -join $nl) + $nl), [Text.Encoding]::Unicode)
}
function Get-PreviewWindow { return [Em29]::FindExact('SmartZip - 解压前预览') }
function Wait-Preview([int]$seconds = 45) {
    $until = (Get-Date).AddSeconds($seconds)
    do {
        Assert-NoAhkError
        $h = Get-PreviewWindow
        if ($h -ne [IntPtr]::Zero) { return $h }
        Start-Sleep -Milliseconds 100
    } while ((Get-Date) -lt $until)
    return [IntPtr]::Zero
}
function Get-Window($h) {
    if ($h -eq [IntPtr]::Zero) { return $null }
    try { return [Windows.Automation.AutomationElement]::FromHandle($h) } catch { return $null }
}
function Find-ById($parent, [string]$id) {
    if (!$parent) { return $null }
    try { return $parent.FindFirst($types::Descendants, [Windows.Automation.PropertyCondition]::new($uia::AutomationIdProperty, $id)) } catch { return $null }
}
function Find-Name($parent, [string]$name) {
    if (!$parent) { return $null }
    try { return $parent.FindFirst($types::Descendants, [Windows.Automation.PropertyCondition]::new($uia::NameProperty, $name)) } catch { return $null }
}
function Get-Texts($parent) {
    if (!$parent) { return @() }
    try {
        return @($parent.FindAll($types::Descendants, [Windows.Automation.PropertyCondition]::new($uia::ControlTypeProperty, [Windows.Automation.ControlType]::Text)) |
            ForEach-Object { [string]$_.Current.Name } | Where-Object { $_ })
    } catch { return @() }
}
function Get-TextLike($parent, [string]$pattern) {
    return @(Get-Texts $parent | Where-Object { $_ -match $pattern })
}
function Get-AhkErrorText {
    $h = [Em29]::FindExact('SmartZip.exe')
    if ($h -eq [IntPtr]::Zero) { return '' }
    $script:ehParts = New-Object System.Collections.ArrayList
    [void][Em29]::EnumChildWindows($h, { param($c, $l)
        $s = [Em29]::WindowText($c)
        if ($s -and $s.Trim()) { [void]$script:ehParts.Add($s) }
        return $true
    }, [IntPtr]::Zero)
    return (@($script:ehParts) -join "`n")
}
function Assert-NoAhkError {
    $text = Get-AhkErrorText
    if ($text) {
        Save-WindowShot ([Em29]::FindExact('SmartZip.exe')) 'ahk-error' | Out-Null
        Set-Content -LiteralPath (Join-Path $OutDir 'ahk-error.txt') -Value $text -Encoding UTF8
        $line = (@($text -split "`n" | Where-Object { $_ -match '^\s*[▶]?\s*\d+:' }) | Select-Object -First 1)
        throw ('AHK runtime error: ' + $line)
    }
}
function Get-PasswordStatus {
    Assert-NoAhkError
    $w = Get-Window (Get-PreviewWindow)
    $e = Find-ById $w 'PreviewPasswordStatus'
    if ($e) { return [string]$e.Current.Name }
    return ''
}
function Get-EmbeddedStatus {
    Assert-NoAhkError
    $w = Get-Window (Get-PreviewWindow)
    $e = Find-ById $w 'PreviewEmbeddedStatus'
    if ($e) { return [string]$e.Current.Name }
    return ''
}
function Save-WindowShot([IntPtr]$h, [string]$name) {
    if ($h -eq [IntPtr]::Zero) { return '' }
    $r = New-Object Em29+RECT
    [void][Em29]::GetWindowRect($h, [ref]$r)
    $w = $r.Right - $r.Left; $hgt = $r.Bottom - $r.Top
    if ($w -lt 20 -or $hgt -lt 20) { Log ("WARN shot $name size $w x $hgt"); return '' }
    $bmp = New-Object System.Drawing.Bitmap $w, $hgt
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    try { $g.CopyFromScreen($r.Left, $r.Top, 0, 0, $bmp.Size) } finally { $g.Dispose() }
    $file = Join-Path $script:shots ($name + '.png')
    $bmp.Save($file, [System.Drawing.Imaging.ImageFormat]::Png)
    $bmp.Dispose()
    return $file
}
function Place-Preview([IntPtr]$h) {
    if ($h -eq [IntPtr]::Zero) { return }
    [void][Em29]::SetWindowPos($h, [IntPtr]::Zero, 60, 60, 0, 0, 0x0015)
    [void][Em29]::SetForegroundWindow($h)
    Start-Sleep -Milliseconds 400
}
function Find-DialogByTitle([string]$title, [int]$seconds = 20) {
    $cond = [Windows.Automation.AndCondition]::new(
        [Windows.Automation.PropertyCondition]::new($uia::NameProperty, $title),
        [Windows.Automation.PropertyCondition]::new($uia::ControlTypeProperty, [Windows.Automation.ControlType]::Window))
    $until = (Get-Date).AddSeconds($seconds)
    do {
        $e = $null
        try { $e = $uia::RootElement.FindFirst($types::Descendants, $cond) } catch { }
        if ($e) { return $e }
        Start-Sleep -Milliseconds 100
    } while ((Get-Date) -lt $until)
    return $null
}
function Dialog-WindowHandle([string]$title) { return [Em29]::FindExact($title) }
function Set-DialogPassword($dialog, [string]$text) {
    $edit = $dialog.FindFirst($types::Descendants, [Windows.Automation.PropertyCondition]::new($uia::ControlTypeProperty, [Windows.Automation.ControlType]::Edit))
    if (!$edit) { throw 'password dialog has no edit' }
    $edit.GetCurrentPattern($valuePattern).SetValue($text)
}
function Click-Button($dialog, [string]$name) {
    $btns = @($dialog.FindAll($types::Descendants, [Windows.Automation.PropertyCondition]::new($uia::ControlTypeProperty, [Windows.Automation.ControlType]::Button)))
    foreach ($b in $btns) { if ([string]$b.Current.Name -eq $name) { $b.GetCurrentPattern($invoke).Invoke(); return $true } }
    return $false
}
function Set-View([string]$name) {
    $w = Get-Window (Get-PreviewWindow)
    if (!$w) { return $false }
    $combo = Find-Name $w '目录视图'
    if (!$combo) { return $false }
    try {
        $combo.GetCurrentPattern($expandPattern).Expand()
        Start-Sleep -Milliseconds 400
        $cond = [Windows.Automation.AndCondition]::new(
            [Windows.Automation.PropertyCondition]::new($uia::NameProperty, $name),
            [Windows.Automation.PropertyCondition]::new($uia::ControlTypeProperty, [Windows.Automation.ControlType]::ListItem))
        $item = $uia::RootElement.FindFirst($types::Descendants, $cond)
        if (!$item) { $item = $combo.FindFirst($types::Descendants, $cond) }
        if ($item) { $item.GetCurrentPattern($selectionPattern).Select(); Start-Sleep -Milliseconds 300; return $true }
        return $false
    } catch { return $false } finally { try { $combo.GetCurrentPattern($expandPattern).Collapse() } catch { } }
}
function Get-TreeNames($w) {
    if (!$w) { return @() }
    try {
        return @($w.FindAll($types::Descendants, [Windows.Automation.PropertyCondition]::new($uia::ControlTypeProperty, [Windows.Automation.ControlType]::TreeItem)) |
            ForEach-Object { [string]$_.Current.Name } | Where-Object { $_ })
    } catch { return @() }
}
function Select-TreeItem($w, [string]$name) {
    if (!$w) { return $false }
    $items = @($w.FindAll($types::Descendants, [Windows.Automation.PropertyCondition]::new($uia::ControlTypeProperty, [Windows.Automation.ControlType]::TreeItem)))
    foreach ($item in $items) {
        if ([string]$item.Current.Name -eq $name) {
            try { $item.GetCurrentPattern($selectionPattern).Select(); Start-Sleep -Milliseconds 300; return $true } catch { return $false }
        }
    }
    return $false
}
function Wait-EmbeddedMatch([string]$pattern, [int]$seconds = 90) {
    $until = (Get-Date).AddSeconds($seconds)
    do {
        $t = Get-EmbeddedStatus
        if ($t -match $pattern) { return $t }
        Start-Sleep -Milliseconds 100
    } while ((Get-Date) -lt $until)
    throw ('embedded status not matching ' + $pattern + '; last=' + (Get-EmbeddedStatus))
}
function Wait-EmbeddedSettled([int]$seconds = 120) {
    $until = (Get-Date).AddSeconds($seconds)
    do {
        $dlg = Find-DialogByTitle 'SmartZip - 输入压缩包密码' 0
        if ($dlg) { Click-Button $dlg '取消' | Out-Null; throw 'unexpected manual password dialog' }
        $t = Get-EmbeddedStatus
        if ($t -match '已检查 \d+ 个候选|本次没有实际检查内藏候选|已按后缀规则展开') { return $t }
        Start-Sleep -Milliseconds 100
    } while ((Get-Date) -lt $until)
    return (Get-EmbeddedStatus)
}
function Save-CaseArtifacts([string]$name, [string]$ws) {
    $dir = Join-Path $script:casesOut $name
    New-Item -ItemType Directory -Path $dir -Force | Out-Null
    $probe = Join-Path $ws 'Temp\SmartZip-preview-probe.log'
    if (Test-Path $probe) { Copy-Item $probe (Join-Path $dir 'probe.log') -Force }
    $ini = Join-Path $ws 'SmartZip.ini'
    if (Test-Path $ini) { Copy-Item $ini (Join-Path $dir 'SmartZip.ini') -Force }
    return $dir
}
function Start-Preview([string]$archive, [string]$passwordDelay = '') {
    if ($passwordDelay -ne '') { $env:SMARTZIP_PREVIEW_PASSWORD_DELAY = $passwordDelay }
    else { Remove-Item Env:SMARTZIP_PREVIEW_PASSWORD_DELAY -ErrorAction SilentlyContinue }
    Start-Process -FilePath $script:exe -WorkingDirectory $script:ws -ArgumentList @('preview', ('"' + $archive + '"')) | Out-Null
    $h = Wait-Preview 45
    if ($h -eq [IntPtr]::Zero) { throw 'preview window did not appear' }
    Place-Preview $h
    return $h
}
function Save-Result($dir, $data) {
    $data | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath (Join-Path $dir 'result.json') -Encoding UTF8
}

# ---------- fixtures ----------

# ---------- c31 fixtures & helpers ----------
$Password = 'PreviewOuter31!'
$InnerPassword = 'PreviewInner31!'
$script:rows = New-Object System.Collections.ArrayList
function Add-Row($data) { [void]$script:rows.Add($data) }
$script:lastTreeDialog = ''
function Close-ShellWindows {
    try {
        $cond = New-Object Windows.Automation.PropertyCondition($uia::ControlTypeProperty, [Windows.Automation.ControlType]::Window)
        $wins = $uia::RootElement.FindAll($types::Children, $cond)
        foreach ($w in $wins) {
            try {
                $cls = [string]$w.Current.ClassName
                if ($cls -eq 'CabinetWClass' -or $cls -eq 'ExploreWClass') {
                    $w.GetCurrentPattern([Windows.Automation.WindowPattern]::Pattern).Close()
                    Start-Sleep -Milliseconds 200
                }
            } catch { }
        }
    } catch { }
}

function Write-Ini31([string]$ws, [string]$vaultKind, [string]$theme = 'light', [int]$Nesting = 1) {
    $lines = @('[set]', ('zipDir=' + (Join-Path $ws '7-zip')), ('nesting=' + $Nesting), ('nestingMuilt=' + $Nesting), 'partSkip=1',
        'autoUpdate=0', 'resultNotify=0', 'openFolderAfter=0', 'cmdLog=0', 'logLevel=0', ('appearance=' + $theme),
        'embeddedAuto=1', 'previewCache=0', 'winrarFallback=0', 'bsdtarFallback=1',
        ('bsdtarExe=' + (Join-Path $ws 'tar.exe')), ('icon=' + (Join-Path $ws 'ico.ico')), '[menu]', 'unZipName=智能解压', '[renameExt]')
    $lines += '[ext]'; $lines += '1=zip'; $lines += '2=rar'; $lines += '3=7z'; $lines += '4=001'; $lines += '5=cab'; $lines += '6=bz2'; $lines += '7=gz'; $lines += '8=gzip'; $lines += '9=tar'
    $lines += '[extExp]'; $lines += '1=^\d+$'; $lines += '2=zi'; $lines += '3=7'; $lines += '4=z'
    $lines += '[unZipCheckError]'; $lines += '1=Wrong password<--->1'
    $lines += '[unZipCheckSuccess]'; $lines += '1=Everything is Ok<--->1'
    switch ($vaultKind) {
        'hit' {
            # 库顺序（去重后）：lastPass wrong-a -> wrong-b -> PreviewOuter31! -> PreviewInner31!
            $lines += '[password]'; $lines += '1=wrong-a'; $lines += '2=wrong-b'; $lines += ('3=' + $Password); $lines += ('4=' + $InnerPassword)
            $lines += '[passwordSort]'; $lines += '1=9'; $lines += '2=8'; $lines += '3=2'; $lines += '4=1'
            $lines += '[temp]'; $lines += 'lastPass=wrong-a'
        }
        'outeronly' {
            $lines += '[password]'; $lines += '1=wrong-a'; $lines += ('2=' + $Password)
            $lines += '[passwordSort]'; $lines += '1=9'; $lines += '2=2'
            $lines += '[temp]'; $lines += 'lastPass=wrong-a'
        }
        'miss' {
            $lines += '[password]'; $lines += '1=wrong-a'; $lines += '2=wrong-b'; $lines += '3=wrong-c'
            $lines += '[passwordSort]'; $lines += '1=9'; $lines += '2=8'; $lines += '3=7'
            $lines += '[temp]'; $lines += 'lastPass=wrong-a'
        }
        'none' {
            $lines += '[password]'
            $lines += '[temp]'; $lines += 'lastPass='
        }
    }
    [IO.File]::WriteAllText((Join-Path $ws 'SmartZip.ini'), (($lines -join $nl) + $nl), [Text.Encoding]::Unicode)
}

function Get-ButtonsInfo($w) {
    if (!$w) { return @() }
    try {
        return @($w.FindAll($types::Descendants, [Windows.Automation.PropertyCondition]::new($uia::ControlTypeProperty, [Windows.Automation.ControlType]::Button)) |
            ForEach-Object { [pscustomobject]@{ Name = [string]$_.Current.Name; Offscreen = [bool]$_.Current.IsOffscreen; Enabled = [bool]$_.Current.IsEnabled; Element = $_ } })
    } catch { return @() }
}
function Has-ButtonNamed($w, [string]$name) {
    return @(Get-ButtonsInfo $w | Where-Object { $_.Name -eq $name }).Count -gt 0
}
function Button-VisibleNamed($w, [string]$name) {
    $hits = @(Get-ButtonsInfo $w | Where-Object { $_.Name -eq $name -and -not $_.Offscreen })
    return $hits.Count -gt 0
}
function Click-ButtonNamed($w, [string]$name) {
    $hit = @(Get-ButtonsInfo $w | Where-Object { $_.Name -eq $name }) | Select-Object -First 1
    if (!$hit) { return $false }
    try { $hit.Element.GetCurrentPattern($invoke).Invoke(); return $true } catch { return $false }
}
function Expand-AllTree($w) {
    if (!$w) { return }
    try {
        $items = @($w.FindAll($types::Descendants, [Windows.Automation.PropertyCondition]::new($uia::ControlTypeProperty, [Windows.Automation.ControlType]::TreeItem)))
        foreach ($it in $items) {
            try {
                $ec = $it.GetCurrentPattern($expandPattern)
                if ($ec.Current.ExpandCollapseState -eq [Windows.Automation.ExpandCollapseState]::Collapsed) { $ec.Expand() }
            } catch { }
        }
    } catch { }
}
function Wait-TreeContains([string]$pattern, [int]$seconds = 60) {
    $until = (Get-Date).AddSeconds($seconds)
    $names = @()
    do {
        Assert-NoAhkError
        $bad = Find-DialogByTitle 'SmartZip - 预览内层' 0
        if ($bad) { $script:lastTreeDialog = 'confirm-inner-big'; try { Click-Button $bad '否' | Out-Null } catch { }; throw 'unexpected inner-preview confirm dialog' }
        $dlg = Find-DialogByTitle 'SmartZip - 输入压缩包密码' 0
        if ($dlg) { $script:lastTreeDialog = 'manual-password'; throw 'unexpected manual password dialog' }
        $w = Get-Window (Get-PreviewWindow)
        if ($w) {
            $names = @(Get-TreeNames $w)
            if ((@($names) -join '|') -match $pattern) { return $names }
            Expand-AllTree $w
            Start-Sleep -Milliseconds 180
            $w = Get-Window (Get-PreviewWindow)
            if ($w) {
                $names = @(Get-TreeNames $w)
                if ((@($names) -join '|') -match $pattern) { return $names }
            }
        }
        Start-Sleep -Milliseconds 120
    } while ((Get-Date) -lt $until)
    return $names
}
function Wait-TextLike([string]$pattern, [int]$seconds = 30) {
    $until = (Get-Date).AddSeconds($seconds)
    $hits = @()
    do {
        Assert-NoAhkError
        $w = Get-Window (Get-PreviewWindow)
        $hits = @(Get-TextLike $w $pattern)
        if ($hits.Count -gt 0) { return $hits }
        Start-Sleep -Milliseconds 100
    } while ((Get-Date) -lt $until)
    return $hits
}
function Test-NoChoiceUI($w) {
    $badBtn = Has-ButtonNamed $w '用密码库试'
    $badText = @(Get-TextLike $w '或先用密码库试')
    return ((-not $badBtn) -and ($badText.Count -eq 0))
}
function Get-BluePixelCount([string]$path) {
    if (!(Test-Path $path)) { return -1 }
    $bmp = New-Object System.Drawing.Bitmap $path
    $count = 0
    try {
        for ($y = 0; $y -lt $bmp.Height; $y += 2) {
            for ($x = 0; $x -lt $bmp.Width; $x += 2) {
                $c = $bmp.GetPixel($x, $y)
                if ($c.B -gt ($c.R + 60) -and $c.B -gt ($c.G + 25) -and $c.B -gt 140) { $count++ }
            }
        }
    } finally { $bmp.Dispose() }
    return $count
}
function Get-InnerAttempts($probePath, [string]$target) {
    $out = @()
    if (!(Test-Path $probePath)) { return $out }
    $lines = @(Get-Content -LiteralPath $probePath -Encoding UTF8)
    for ($i = 0; $i -lt $lines.Count; $i++) {
        $m = [regex]::Match($lines[$i], 'inner password try #(\d+)/(\d+) source=(\w+) target=' + [regex]::Escape($target))
        if ($m.Success) {
            $res = ''
            if ($i + 1 -lt $lines.Count) {
                $v = [regex]::Match($lines[$i + 1], 'inner password verify #' + [regex]::Escape($m.Groups[1].Value) + ' result=(\w+)')
                if ($v.Success) { $res = $v.Groups[1].Value }
            }
            $out += [pscustomobject]@{ Index = [int]$m.Groups[1].Value; Total = [int]$m.Groups[2].Value; Source = $m.Groups[3].Value; Result = $res }
        }
    }
    return $out
}

function New-Fixtures31 {
    $fx = Join-Path $Root 'fixtures31'
    if (Test-Path $fx) { Remove-Item $fx -Recurse -Force }
    New-Item -ItemType Directory -Path $fx -Force | Out-Null
    $seven = Join-Path $BinDir '7-zip\7z.exe'
    if (!(Test-Path $seven)) { $seven = Join-Path $Root 'bin31\7-zip\7z.exe' }
    $src = Join-Path $fx 'src'
    $dOuter = Join-Path $src 'outer'; New-Item -ItemType Directory -Path $dOuter -Force | Out-Null
    [IO.File]::WriteAllText((Join-Path $dOuter '报告.txt'), ('c31-outer-preview-' * 200), [Text.Encoding]::UTF8)
    [IO.File]::WriteAllText((Join-Path $dOuter 'readme.txt'), ('readme-c31-' * 100), [Text.Encoding]::UTF8)
    $outerAes = Join-Path $fx 'outer-aes.zip'
    Push-Location $dOuter
    try { & $seven a -tzip -mx=1 ('-p' + $Password) '-mem=AES256' $outerAes '报告.txt' 'readme.txt' | Out-Null } finally { Pop-Location }

    $dPlain = Join-Path $src 'plain'; New-Item -ItemType Directory -Path $dPlain -Force | Out-Null
    [IO.File]::WriteAllText((Join-Path $dPlain 'alpha.txt'), ('alpha-c31-' * 100), [Text.Encoding]::UTF8)
    [IO.File]::WriteAllText((Join-Path $dPlain 'beta.txt'), ('beta-c31-' * 100), [Text.Encoding]::UTF8)
    $plainZip = Join-Path $fx 'plain.zip'
    Push-Location $dPlain
    try { & $seven a -tzip -mx=1 $plainZip 'alpha.txt' 'beta.txt' | Out-Null } finally { Pop-Location }

    # 嵌套 4 层：nested.zip(AES P_outer) -> level1.zip(AES P_outer) -> level2.7z(加密头 P_inner) -> level3.zip(AES P_inner) -> final.txt
    $dFinal = Join-Path $src 'final'; New-Item -ItemType Directory -Path $dFinal -Force | Out-Null
    [IO.File]::WriteAllText((Join-Path $dFinal 'final.txt'), ('final-c31-secret-' * 300), [Text.Encoding]::UTF8)
    [IO.File]::WriteAllText((Join-Path $dFinal '深层说明.txt'), ('deep-c31-' * 150), [Text.Encoding]::UTF8)
    $level3 = Join-Path $fx 'level3.zip'
    Push-Location $dFinal
    try { & $seven a -tzip -mx=1 ('-p' + $InnerPassword) '-mem=AES256' $level3 'final.txt' '深层说明.txt' | Out-Null } finally { Pop-Location }
    $dL2 = Join-Path $src 'l2'; New-Item -ItemType Directory -Path $dL2 -Force | Out-Null; Copy-Item $level3 (Join-Path $dL2 'level3.zip')
    $level2 = Join-Path $fx 'level2.7z'
    Push-Location $dL2
    try { & $seven a -t7z -mx=1 -mhe=on ('-p' + $InnerPassword) $level2 'level3.zip' | Out-Null } finally { Pop-Location }
    $dL1 = Join-Path $src 'l1'; New-Item -ItemType Directory -Path $dL1 -Force | Out-Null; Copy-Item $level2 (Join-Path $dL1 'level2.7z')
    $level1 = Join-Path $fx 'level1.zip'
    Push-Location $dL1
    try { & $seven a -tzip -mx=1 ('-p' + $Password) '-mem=AES256' $level1 'level2.7z' | Out-Null } finally { Pop-Location }
    $dN = Join-Path $src 'nested'; New-Item -ItemType Directory -Path $dN -Force | Out-Null; Copy-Item $level1 (Join-Path $dN 'level1.zip')
    $nested = Join-Path $fx 'nested.zip'
    Push-Location $dN
    try { & $seven a -tzip -mx=1 ('-p' + $Password) '-mem=AES256' $nested 'level1.zip' | Out-Null } finally { Pop-Location }

    # 内层独立密码：outer(P_outer) -> inner-secret.zip(P_inner) -> 内层答案.txt
    $dAns = Join-Path $src 'ans'; New-Item -ItemType Directory -Path $dAns -Force | Out-Null
    [IO.File]::WriteAllText((Join-Path $dAns '内层答案.txt'), ('inner-answer-c31-' * 200), [Text.Encoding]::UTF8)
    $innerSecret = Join-Path $fx 'inner-secret.zip'
    Push-Location $dAns
    try { & $seven a -tzip -mx=1 ('-p' + $InnerPassword) '-mem=AES256' $innerSecret '内层答案.txt' | Out-Null } finally { Pop-Location }
    $dIM = Join-Path $src 'innermiss'; New-Item -ItemType Directory -Path $dIM -Force | Out-Null; Copy-Item $innerSecret (Join-Path $dIM 'inner-secret.zip')
    $innerMiss = Join-Path $fx 'inner-miss.zip'
    Push-Location $dIM
    try { & $seven a -tzip -mx=1 ('-p' + $Password) '-mem=AES256' $innerMiss 'inner-secret.zip' | Out-Null } finally { Pop-Location }

    # 超过 200MB 的内层包：big_inner.zip 里放 205MB 的 big_payload.txt（store），外层 big.zip 用 deflate 压小
    $dBig = Join-Path $src 'big'; New-Item -ItemType Directory -Path $dBig -Force | Out-Null
    $bigTxt = Join-Path $dBig 'big_payload.txt'
    $fs = [IO.File]::Create($bigTxt); $fs.SetLength((205MB)); $fs.Close()
    $bigInner = Join-Path $dBig 'big_inner.zip'
    $bigZip = Join-Path $fx 'big.zip'
    $innerLen = 0
    Push-Location $dBig
    try {
        & $seven a -tzip -mx=0 $bigInner 'big_payload.txt' | Out-Null
        $innerLen = (Get-Item $bigInner).Length
        & $seven a -tzip -mx=1 ('-p' + $Password) '-mem=AES256' $bigZip 'big_inner.zip' | Out-Null
    } finally { Pop-Location }
    # 清理大临时文件，只保留压小的外层 big.zip
    try { Remove-Item $dBig -Recurse -Force } catch { }
    # 清掉中间层夹具，避免和预览预计输出同名冲突（保留外层夹具）
    foreach ($mid in @('level1.zip', 'level2.7z', 'level3.zip', 'inner-secret.zip')) {
        $p = Join-Path $fx $mid
        if (Test-Path -LiteralPath $p) { Remove-Item -LiteralPath $p -Force }
    }
    try { Remove-Item $src -Recurse -Force } catch { }
    $drive = Get-PSDrive C
    Log ('fixtures31 ready: outerAes=' + (Test-Path $outerAes) + ' nested=' + (Test-Path $nested) + ' innerMiss=' + (Test-Path $innerMiss) + ' big=' + (Test-Path $bigZip) + ' bigInnerUnpacked=' + $innerLen + ' plain=' + (Test-Path $plainZip) + ' CfreeMB=' + [int]($drive.Free / 1MB))
    return @{ outerAes = $outerAes; nested = $nested; innerMiss = $innerMiss; bigZip = $bigZip; plain = $plainZip }
}

# ---------- c31 cases ----------
function Case-OuterAuto($fx) {
    $name = 'outer-auto'; $sw = [Diagnostics.Stopwatch]::StartNew(); Log ('case ' + $name + ' start')
    Close-ShellWindows; Stop-All; $ws = New-Workspace $name; Write-Ini31 $ws 'hit' 'light' 1
    $out = [pscustomobject]@{ Case = $name; Ok = $false; Trying = ''; Tree = ''; SourceText = ''; NoChoiceUI = $false; UnlockVisible = $false; DialogSeen = $false; Embedded = ''; Ms = -1; Note = '' }
    try {
        $h = Start-Preview $fx.outerAes '350'
        $trying = ''; $until = (Get-Date).AddSeconds(20)
        do {
            $t = Get-PasswordStatus
            if ($t -match '正在尝试密码库（第 \d+/\d+ 条）') { $trying = $t; break }
            Start-Sleep -Milliseconds 25
        } while ((Get-Date) -lt $until)
        $w = Get-Window (Get-PreviewWindow)
        if ($trying -ne '') { Save-WindowShot (Get-PreviewWindow) 'c31-outer-trying' | Out-Null }
        $noChoiceDuring = Test-NoChoiceUI $w
        $names = Wait-TreeContains '报告\.txt' 40
        $embedded = Wait-EmbeddedSettled 60
        Start-Sleep -Milliseconds 500
        $w = Get-Window (Get-PreviewWindow)
        $dlg = Find-DialogByTitle 'SmartZip - 输入压缩包密码' 0
        if ($dlg) { $out.DialogSeen = $true; Click-Button $dlg '取消' | Out-Null }
        $out.Trying = $trying
        $out.Tree = (@($names) -join ',')
        $out.Embedded = $embedded
        $out.SourceText = (@(Get-TextLike $w '密码来自密码库')) -join ' | '
        $out.NoChoiceUI = ($noChoiceDuring -and (Test-NoChoiceUI $w))
        $out.UnlockVisible = Button-VisibleNamed $w '输入密码预览'
        $inputVisible = Button-VisibleNamed $w '输入密码'
        Save-WindowShot (Get-PreviewWindow) 'c31-outer-done' | Out-Null
        $out.Ok = ($trying -match '第 \d+/4 条') -and ($out.Tree -match '报告\.txt') -and (-not $out.DialogSeen) -and $out.NoChoiceUI -and (-not $out.UnlockVisible) -and (-not $inputVisible) -and ($out.SourceText -match '密码来自密码库')
        if (!$out.Ok) { $out.Note = 'inputVisible=' + $inputVisible }
    } catch { $out.Note = $_.Exception.Message; Log ('case ' + $name + ' ERROR ' + $_.Exception.Message) }
    finally { $out.Ms = [int]$sw.ElapsedMilliseconds; Save-Result (Save-CaseArtifacts $name $ws) $out; Add-Row $out; Stop-All }
}

function Case-NestedRecursive($fx) {
    $name = 'nested-recursive'; $sw = [Diagnostics.Stopwatch]::StartNew(); Log ('case ' + $name + ' start')
    Close-ShellWindows; Stop-All; $ws = New-Workspace $name; Write-Ini31 $ws 'hit' 'light' 1
    $out = [pscustomobject]@{ Case = $name; Ok = $false; Tree = ''; L1 = ''; L2 = ''; L3 = ''; NoChoiceUI = $false; UnlockVisible = $false; InputVisible = $false; DialogSeen = $false; SourceText = ''; Embedded = ''; Ms = -1; Note = '' }
    try {
        $h = Start-Preview $fx.nested ''
        $script:lastTreeDialog = ''
        $names = Wait-TreeContains 'final\.txt' 90
        $embedded = Wait-EmbeddedSettled 90
        Start-Sleep -Milliseconds 500
        $w = Get-Window (Get-PreviewWindow)
        $probe = Join-Path $ws 'Temp\SmartZip-preview-probe.log'
        $l1 = @(Get-InnerAttempts $probe 'level1.zip')
        $l2 = @(Get-InnerAttempts $probe 'level2.7z')
        $l3 = @(Get-InnerAttempts $probe 'level3.zip')
        $out.L1 = (@($l1 | ForEach-Object { ('#{0}/{1} {2}={3}' -f $_.Index, $_.Total, $_.Source, $_.Result) }) -join ';')
        $out.L2 = (@($l2 | ForEach-Object { ('#{0}/{1} {2}={3}' -f $_.Index, $_.Total, $_.Source, $_.Result) }) -join ';')
        $out.L3 = (@($l3 | ForEach-Object { ('#{0}/{1} {2}={3}' -f $_.Index, $_.Total, $_.Source, $_.Result) }) -join ';')
        $out.Tree = (@($names) -join ',')
        $out.Embedded = $embedded
        $out.DialogSeen = ($script:lastTreeDialog -ne '')
        $out.SourceText = (@(Get-TextLike $w '密码来自密码库')) -join ' | '
        $out.NoChoiceUI = Test-NoChoiceUI $w
        $out.UnlockVisible = Button-VisibleNamed $w '输入密码预览'
        $out.InputVisible = Button-VisibleNamed $w '输入密码'
        Save-WindowShot (Get-PreviewWindow) 'c31-nested-done' | Out-Null
        $l1ok = ($l1.Count -ge 1) -and ($l1[0].Index -eq 1) -and ($l1[0].Source -eq 'previous') -and ($l1[0].Result -eq 'match')
        $l2ok = ($l2.Count -ge 2) -and ($l2[0].Index -eq 1) -and ($l2[0].Source -eq 'previous') -and ($l2[0].Result -eq 'no') -and (@($l2 | Where-Object { $_.Result -eq 'match' }).Count -ge 1)
        $l3ok = ($l3.Count -ge 1) -and ($l3[0].Index -eq 1) -and ($l3[0].Source -eq 'previous') -and ($l3[0].Result -eq 'match')
        $out.Ok = ($out.Tree -match 'final\.txt') -and $l1ok -and $l2ok -and $l3ok -and (-not $out.DialogSeen) -and $out.NoChoiceUI -and (-not $out.UnlockVisible) -and (-not $out.InputVisible) -and ($out.SourceText -match '密码来自密码库')
    } catch { $out.Note = $_.Exception.Message; Log ('case ' + $name + ' ERROR ' + $_.Exception.Message) }
    finally { $out.Ms = [int]$sw.ElapsedMilliseconds; Save-Result (Save-CaseArtifacts $name $ws) $out; Add-Row $out; Stop-All }
}

function Case-MissManual($fx) {
    $name = 'miss-manual'; $sw = [Diagnostics.Stopwatch]::StartNew(); Log ('case ' + $name + ' start')
    Close-ShellWindows; Stop-All; $ws = New-Workspace $name; Write-Ini31 $ws 'miss' 'light' 1
    $out = [pscustomobject]@{ Case = $name; Ok = $false; Trying = ''; EarlyDialog = $false; DialogSeen = $false; SkipText = ''; EntryVisible = $false; NoChoiceUI = $false; SourceText = ''; Tree = ''; UnlockAfter = $false; Ms = -1; Note = '' }
    try {
        $h = Start-Preview $fx.outerAes '300'
        $trying = ''; $until = (Get-Date).AddSeconds(20)
        do {
            $t = Get-PasswordStatus
            if ($t -match '正在尝试密码库（第 \d+/\d+ 条）') { $trying = $t; break }
            Start-Sleep -Milliseconds 20
        } while ((Get-Date) -lt $until)
        $w = Get-Window (Get-PreviewWindow)
        $early = Find-DialogByTitle 'SmartZip - 输入压缩包密码' 0
        $out.EarlyDialog = ($early -ne $null)
        if ($early) { Click-Button $early '取消' | Out-Null; throw 'manual dialog appeared before library finished' }
        $out.Trying = $trying
        $out.NoChoiceUI = Test-NoChoiceUI $w
        Save-WindowShot (Get-PreviewWindow) 'c31-miss-trying' | Out-Null
        $dialog = Find-DialogByTitle 'SmartZip - 输入压缩包密码' 25
        if (!$dialog) { throw 'manual password dialog did not appear after library miss' }
        $out.DialogSeen = $true
        Save-WindowShot (Dialog-WindowHandle 'SmartZip - 输入压缩包密码') 'c31-miss-dialog' | Out-Null
        Click-Button $dialog '取消' | Out-Null
        $skipText = ''; $until = (Get-Date).AddSeconds(10)
        do {
            $t = Get-PasswordStatus
            if ($t -match '已跳过密码|密码库没有可用密码|部分内藏候选') { $skipText = $t; break }
            Start-Sleep -Milliseconds 50
        } while ((Get-Date) -lt $until)
        Start-Sleep -Milliseconds 800
        $w = Get-Window (Get-PreviewWindow)
        $out.SkipText = $skipText
        $out.EntryVisible = Button-VisibleNamed $w '输入密码'
        $entryBtn = @(Get-ButtonsInfo $w | Where-Object { $_.Name -eq '输入密码' -and -not $_.Offscreen }) | Select-Object -First 1
        if (!$entryBtn) { throw 'manual password entry button not visible after skipping' }
        Save-WindowShot (Get-PreviewWindow) 'c31-miss-skipped' | Out-Null
        $entryBtn.Element.GetCurrentPattern($invoke).Invoke()
        $dialog2 = Find-DialogByTitle 'SmartZip - 输入压缩包密码' 15
        if (!$dialog2) { throw 'manual dialog did not appear from entry button' }
        Set-DialogPassword $dialog2 $Password
        Start-Sleep -Milliseconds 150
        Click-Button $dialog2 '确定' | Out-Null
        $srcTexts = Wait-TextLike '密码由你输入' 30
        $names = Wait-TreeContains '报告\.txt' 20
        Start-Sleep -Milliseconds 400
        $w = Get-Window (Get-PreviewWindow)
        $probe = Join-Path $ws 'Temp\SmartZip-preview-probe.log'
        $plog = ''
        if (Test-Path $probe) { $plog = Get-Content -LiteralPath $probe -Raw -Encoding UTF8 }
        $out.Tree = (@($names) -join ',')
        $out.SourceText = (@($srcTexts) -join ' | ')
        $out.NoChoiceUI = $out.NoChoiceUI -and (Test-NoChoiceUI $w)
        $out.UnlockAfter = Button-VisibleNamed $w '输入密码预览'
        Save-WindowShot (Get-PreviewWindow) 'c31-miss-manual-done' | Out-Null
        $probeMiss = ($plog -match 'password miss: 密码库未命中（已试 3 条）')
        $out.Ok = ($trying -match '第 \d+/3 条') -and (-not $out.EarlyDialog) -and $out.DialogSeen -and ($skipText -match '已跳过密码') -and $out.EntryVisible -and $out.NoChoiceUI -and ($out.Tree -match '报告\.txt') -and ($out.SourceText -match '密码由你输入') -and (-not $out.UnlockAfter) -and $probeMiss
    } catch { $out.Note = $_.Exception.Message; Log ('case ' + $name + ' ERROR ' + $_.Exception.Message) }
    finally { $out.Ms = [int]$sw.ElapsedMilliseconds; Save-Result (Save-CaseArtifacts $name $ws) $out; Add-Row $out; Stop-All }
}

function Case-InnerMissManual($fx) {
    $name = 'inner-miss-manual'; $sw = [Diagnostics.Stopwatch]::StartNew(); Log ('case ' + $name + ' start')
    Close-ShellWindows; Stop-All; $ws = New-Workspace $name; Write-Ini31 $ws 'outeronly' 'light' 1
    $out = [pscustomobject]@{ Case = $name; Ok = $false; OuterSource = ''; DialogSeen = $false; Tree = ''; NoChoiceUI = $false; UnlockVisible = $false; InputVisible = $false; ProbeInnerMiss = $false; ProbeManual = $false; Ms = -1; Note = '' }
    try {
        $h = Start-Preview $fx.innerMiss ''
        $dialog = Find-DialogByTitle 'SmartZip - 输入压缩包密码' 30
        if (!$dialog) { throw 'inner manual password dialog did not appear after library miss' }
        $out.DialogSeen = $true
        Save-WindowShot (Dialog-WindowHandle 'SmartZip - 输入压缩包密码') 'c31-inner-miss-dialog' | Out-Null
        Set-DialogPassword $dialog $InnerPassword
        Start-Sleep -Milliseconds 150
        Click-Button $dialog '确定' | Out-Null
        $names = Wait-TreeContains '内层答案\.txt' 60
        Start-Sleep -Milliseconds 600
        $w = Get-Window (Get-PreviewWindow)
        $probe = Join-Path $ws 'Temp\SmartZip-preview-probe.log'
        $plog = ''
        if (Test-Path $probe) { $plog = Get-Content -LiteralPath $probe -Raw -Encoding UTF8 }
        $out.Tree = (@($names) -join ',')
        $out.OuterSource = (@(Get-TextLike $w '密码来自密码库')) -join ' | '
        $out.NoChoiceUI = Test-NoChoiceUI $w
        $out.UnlockVisible = Button-VisibleNamed $w '输入密码预览'
        $out.InputVisible = Button-VisibleNamed $w '输入密码'
        $out.ProbeInnerMiss = ($plog -match 'inner password miss target=inner-secret\.zip')
        $out.ProbeManual = ($plog -match 'inner password manual accepted target=inner-secret\.zip')
        Save-WindowShot (Get-PreviewWindow) 'c31-inner-miss-done' | Out-Null
        $out.Ok = ($out.Tree -match '内层答案\.txt') -and $out.DialogSeen -and $out.ProbeInnerMiss -and $out.ProbeManual -and $out.NoChoiceUI -and (-not $out.UnlockVisible) -and (-not $out.InputVisible)
    } catch { $out.Note = $_.Exception.Message; Log ('case ' + $name + ' ERROR ' + $_.Exception.Message) }
    finally { $out.Ms = [int]$sw.ElapsedMilliseconds; Save-Result (Save-CaseArtifacts $name $ws) $out; Add-Row $out; Stop-All }
}

function Case-BigInner($fx) {
    $name = 'big-inner-no-confirm'; $sw = [Diagnostics.Stopwatch]::StartNew(); Log ('case ' + $name + ' start')
    Close-ShellWindows; Stop-All; $ws = New-Workspace $name; Write-Ini31 $ws 'outeronly' 'light' 0
    $out = [pscustomobject]@{ Case = $name; Ok = $false; DialogSeen = $false; ConfirmSeen = $false; TreeBefore = ''; TreeAfter = ''; NoChoiceUI = $false; UnlockVisible = $false; InputVisible = $false; Ms = -1; Note = '' }
    try {
        $h = Start-Preview $fx.bigZip ''
        $names = Wait-TreeContains 'big_inner\.zip' 60
        $out.TreeBefore = (@($names) -join ',')
        $w = Get-Window (Get-PreviewWindow)
        if (!(Select-TreeItem $w 'big_inner.zip')) { throw ('big_inner.zip not selectable; tree=' + $out.TreeBefore) }
        $w = Get-Window (Get-PreviewWindow)
        Save-WindowShot (Get-PreviewWindow) 'c31-big-before-preview' | Out-Null
        if (!(Click-ButtonNamed $w '预览内层')) { throw '预览内层 button not found' }
        # 轮询是否弹出确认框/密码框；超过 200MB 的内层不应再询问「继续吗」。
        $namesAfter = @(); $until = (Get-Date).AddSeconds(90)
        do {
            Assert-NoAhkError
            $confirm = Find-DialogByTitle 'SmartZip - 预览内层' 0
            if ($confirm) {
                $out.ConfirmSeen = $true
                Save-WindowShot (Dialog-WindowHandle 'SmartZip - 预览内层') 'c31-big-confirm-dialog' | Out-Null
                Click-Button $confirm '否' | Out-Null
                throw 'large inner archive showed continue confirm dialog'
            }
            $dlg = Find-DialogByTitle 'SmartZip - 输入压缩包密码' 0
            if ($dlg) {
                $out.DialogSeen = $true
                Save-WindowShot (Dialog-WindowHandle 'SmartZip - 输入压缩包密码') 'c31-big-unexpected-password-dialog' | Out-Null
                Click-Button $dlg '取消' | Out-Null
                throw 'unexpected manual password dialog for big inner archive'
            }
            $w = Get-Window (Get-PreviewWindow)
            if ($w) {
                $namesAfter = @(Get-TreeNames $w)
                if ((@($namesAfter) -join '|') -match 'big_payload\.txt') { break }
                Expand-AllTree $w
                Start-Sleep -Milliseconds 200
                $w = Get-Window (Get-PreviewWindow)
                if ($w) {
                    $namesAfter = @(Get-TreeNames $w)
                    if ((@($namesAfter) -join '|') -match 'big_payload\.txt') { break }
                }
            }
            Start-Sleep -Milliseconds 150
        } while ((Get-Date) -lt $until)
        Start-Sleep -Milliseconds 500
        $w = Get-Window (Get-PreviewWindow)
        $out.TreeAfter = (@($namesAfter) -join ',')
        $out.NoChoiceUI = Test-NoChoiceUI $w
        $out.UnlockVisible = Button-VisibleNamed $w '输入密码预览'
        $out.InputVisible = Button-VisibleNamed $w '输入密码'
        Save-WindowShot (Get-PreviewWindow) 'c31-big-done' | Out-Null
        $out.Ok = ($out.TreeAfter -match 'big_payload\.txt') -and (-not $out.ConfirmSeen) -and (-not $out.DialogSeen) -and $out.NoChoiceUI -and (-not $out.UnlockVisible) -and (-not $out.InputVisible)
    } catch { $out.Note = $_.Exception.Message; Log ('case ' + $name + ' ERROR ' + $_.Exception.Message) }
    finally { $out.Ms = [int]$sw.ElapsedMilliseconds; Save-Result (Save-CaseArtifacts $name $ws) $out; Add-Row $out; Stop-All }
}

function Case-Plain($fx) {
    $name = 'plain-no-password'; $sw = [Diagnostics.Stopwatch]::StartNew(); Log ('case ' + $name + ' start')
    Close-ShellWindows; Stop-All; $ws = New-Workspace $name; Write-Ini31 $ws 'none' 'light' 1
    $out = [pscustomobject]@{ Case = $name; Ok = $false; Tree = ''; DialogSeen = $false; NoChoiceUI = $false; PasswordStatus = ''; UnlockVisible = $false; Ms = -1; Note = '' }
    try {
        $h = Start-Preview $fx.plain ''
        $names = Wait-TreeContains 'alpha\.txt' 30
        Start-Sleep -Milliseconds 500
        $w = Get-Window (Get-PreviewWindow)
        $out.Tree = (@($names) -join ',')
        $dlg = Find-DialogByTitle 'SmartZip - 输入压缩包密码' 0
        $out.DialogSeen = ($dlg -ne $null)
        if ($dlg) { Click-Button $dlg '取消' | Out-Null }
        $out.PasswordStatus = Get-PasswordStatus
        $out.NoChoiceUI = Test-NoChoiceUI $w
        $out.UnlockVisible = Button-VisibleNamed $w '输入密码预览'
        Save-WindowShot (Get-PreviewWindow) 'c31-plain' | Out-Null
        $out.Ok = ($out.Tree -match 'alpha\.txt') -and (-not $out.DialogSeen) -and $out.NoChoiceUI -and (-not $out.UnlockVisible) -and (($out.PasswordStatus -eq '') -or ($out.PasswordStatus -notmatch '密码库|输入密码|尝试'))
    } catch { $out.Note = $_.Exception.Message; Log ('case ' + $name + ' ERROR ' + $_.Exception.Message) }
    finally { $out.Ms = [int]$sw.ElapsedMilliseconds; Save-Result (Save-CaseArtifacts $name $ws) $out; Add-Row $out; Stop-All }
}

function Case-CancelTrying($fx) {
    $name = 'cancel-trying'; $sw = [Diagnostics.Stopwatch]::StartNew(); Log ('case ' + $name + ' start')
    Close-ShellWindows; Stop-All; $ws = New-Workspace $name; Write-Ini31 $ws 'hit' 'light' 1
    $out = [pscustomobject]@{ Case = $name; Ok = $false; Trying = ''; CancelText = ''; DialogSeen = $false; NoChoiceUI = $false; Ms = -1; Note = '' }
    try {
        $h = Start-Preview $fx.outerAes '1500'
        $trying = ''; $until = (Get-Date).AddSeconds(20)
        do {
            $t = Get-PasswordStatus
            if ($t -match '正在尝试密码库（第 \d+/\d+ 条）') { $trying = $t; break }
            Start-Sleep -Milliseconds 30
        } while ((Get-Date) -lt $until)
        $w = Get-Window (Get-PreviewWindow)
        if (!(Click-ButtonNamed $w '取消尝试')) { throw '取消尝试 button not found during library attempt' }
        $cancelText = ''; $until = (Get-Date).AddSeconds(12)
        do {
            $t = Get-PasswordStatus
            if ($t -match '已取消密码库尝试') { $cancelText = $t; break }
            Start-Sleep -Milliseconds 50
        } while ((Get-Date) -lt $until)
        Start-Sleep -Seconds 2
        $dlg = Find-DialogByTitle 'SmartZip - 输入压缩包密码' 0
        $out.DialogSeen = ($dlg -ne $null)
        if ($dlg) { Click-Button $dlg '取消' | Out-Null }
        $w = Get-Window (Get-PreviewWindow)
        $out.Trying = $trying; $out.CancelText = $cancelText
        $out.NoChoiceUI = Test-NoChoiceUI $w
        Save-WindowShot (Get-PreviewWindow) 'c31-cancel-done' | Out-Null
        $out.Ok = ($trying -ne '') -and ($cancelText -match '已取消密码库尝试') -and (-not $out.DialogSeen) -and $out.NoChoiceUI
    } catch { $out.Note = $_.Exception.Message; Log ('case ' + $name + ' ERROR ' + $_.Exception.Message) }
    finally { $out.Ms = [int]$sw.ElapsedMilliseconds; Save-Result (Save-CaseArtifacts $name $ws) $out; Add-Row $out; Stop-All }
}

function Case-Selection($fx, [string]$name, [string]$theme, [string]$shotName) {
    $sw = [Diagnostics.Stopwatch]::StartNew(); Log ('case ' + $name + ' start')
    Close-ShellWindows; Stop-All; $ws = New-Workspace $name; Write-Ini31 $ws 'none' $theme 1
    $out = [pscustomobject]@{ Case = $name; Ok = $false; Tree = ''; Shot = ''; BluePixels = -1; NoChoiceUI = $false; Ms = -1; Note = '' }
    try {
        $h = Start-Preview $fx.plain ''
        $names = Wait-TreeContains 'alpha\.txt' 30
        $w = Get-Window (Get-PreviewWindow)
        if (!(Select-TreeItem $w 'alpha.txt')) { throw ('alpha.txt not selectable; tree=' + ((@($names)) -join ',')) }
        Start-Sleep -Milliseconds 600
        $shot = Save-WindowShot (Get-PreviewWindow) $shotName
        $w = Get-Window (Get-PreviewWindow)
        $out.Tree = (@($names) -join ',')
        $out.Shot = $shot
        $out.BluePixels = Get-BluePixelCount $shot
        $out.NoChoiceUI = Test-NoChoiceUI $w
        $out.Ok = ($out.Tree -match 'alpha\.txt') -and $out.NoChoiceUI -and ($out.BluePixels -ge 0) -and ($out.BluePixels -lt 120)
    } catch { $out.Note = $_.Exception.Message; Log ('case ' + $name + ' ERROR ' + $_.Exception.Message) }
    finally { $out.Ms = [int]$sw.ElapsedMilliseconds; Save-Result (Save-CaseArtifacts $name $ws) $out; Add-Row $out; Stop-All }
}

try {
    Log ('start c31 bin=' + $BinDir + ' user=' + $env:USERNAME + ' session=' + (Get-Process -Id $PID).SessionId)
    Close-ShellWindows
    $fx = New-Fixtures31
    Case-OuterAuto $fx
    Case-NestedRecursive $fx
    Case-MissManual $fx
    Case-InnerMissManual $fx
    Case-BigInner $fx
    Case-Plain $fx
    Case-CancelTrying $fx
    Case-Selection $fx 'select-light' 'light' 'c31-select-light'
    Case-Selection $fx 'select-dark' 'dark' 'c31-select-dark'
    $script:rows | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath (Join-Path $OutDir 'summary.json') -Encoding UTF8
    $script:rows | ForEach-Object { '{0}|ok={1}|ms={2}|{3}' -f $_.Case, $_.Ok, $_.Ms, $_.Note } | Set-Content -LiteralPath (Join-Path $OutDir 'summary.tsv') -Encoding UTF8
    Log ('done rows=' + $script:rows.Count)
} catch {
    Log ('FATAL ' + $_.Exception.Message + ' | ' + $_.ScriptStackTrace)
} finally {
    Stop-All
    Set-Content -LiteralPath (Join-Path $OutDir 'done.txt') -Value 'done' -Encoding ASCII
}
