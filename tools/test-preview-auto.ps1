# 解压前预览定向测试（在测试机 tester 交互式会话中运行；合成密码夹具，不读真实密码库）：
# 自动密码库/嵌套递归解锁/内层大包不弹确认框/选中样式/解压选中按钮可用性与配色。
# 用法：把发布包放到 C:\SmartZipTest，把程序 exe、7-zip、Assets、ico、tar 放到 C:\SmartZipTest\bin32；结果写到 -OutDir。
param(
    [string]$Root = 'C:\SmartZipTest',
    [string]$OutDir = 'C:\SmartZipTest\out',
    [string]$BinDir = 'C:\SmartZipTest\bin32',
    [string]$Password = 'PreviewPass29!',
    [string]$VaultPassword = 'VaultUnlock29!',
    [string]$RealSample = 'C:\SmartZipTest\fixtures29\C5262_1130_180351.zip'
)
$ErrorActionPreference = 'Stop'
# 统一隔离 LOCALAPPDATA/TEMP，测试不得写入真实用户预览缓存目录。
. (Join-Path $PSScriptRoot 'isolate-test-env.ps1')
$null = Initialize-TestIsolation -Name 'test-preview-auto'
# 测试夹具删除走永久删除，避免污染真实回收站（产品正常运行时无此变量）。
$env:SMARTZIP_TEST_PERMANENT_DELETE = '1'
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
    # SetText('') 在部分系统会抛异常导致剪贴板保留上一条路径，预览会把剪贴板当额外密码候选。
    try { [System.Windows.Forms.Clipboard]::Clear() } catch { }
    try { [System.Windows.Forms.Clipboard]::SetText('') } catch { }
}
function Close-PreviewWindow {
    $w = Get-Window (Get-PreviewWindow)
    if (!$w) { return }
    try { $w.GetCurrentPattern([Windows.Automation.WindowPattern]::Pattern).Close() } catch { }
    $until = (Get-Date).AddSeconds(8)
    while ((Get-Date) -lt $until) {
        if (!(Get-PreviewWindow)) { return }
        Start-Sleep -Milliseconds 100
    }
}
function New-Workspace([string]$name) {
    Clear-Clipboard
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
    Remove-Item Env:SMARTZIP_PREVIEW_PASSWORD_TOTAL_MS -ErrorAction SilentlyContinue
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
        if ($t -match '已检查 \d+ 个候选|未发现内藏压缩包|已按后缀规则展开|已按当前嵌套设置跳过自动展开|没有可继续展开的嵌套压缩包|本次没有实际检查内藏候选|只读预览') { return $t }
        Start-Sleep -Milliseconds 100
    } while ((Get-Date) -lt $until)
    return (Get-EmbeddedStatus)
}
function Test-ProbeSettled([string]$text) {
    return ($null -ne $text) -and ($text -notmatch '本次没有实际检查内藏候选|只读预览')
}
function Test-Contains([string]$text, [string]$part) {
    if ($null -eq $text -or $null -eq $part) { return $false }
    return ($text.IndexOf($part, [StringComparison]::Ordinal) -ge 0)
}
function Get-FoundPasswordElement($w) {
    if (!$w) { return $null }
    return Find-ById $w 'PreviewFoundPassword'
}
function Get-FoundPasswordState($w) {
    $e = Get-FoundPasswordElement $w
    if (!$e) { return $null }
    try {
        return [pscustomobject]@{ Name = [string]$e.Current.Name; Offscreen = [bool]$e.Current.IsOffscreen; Element = $e; Rect = $e.Current.BoundingRectangle }
    } catch { return $null }
}
function Wait-FoundPassword([string]$password, [int]$seconds = 30) {
    $until = (Get-Date).AddSeconds($seconds)
    do {
        Assert-NoAhkError
        $w = Get-Window (Get-PreviewWindow)
        $state = Get-FoundPasswordState $w
        if ($state -and (-not $state.Offscreen) -and (Test-Contains $state.Name $password)) { return $state }
        Start-Sleep -Milliseconds 100
    } while ((Get-Date) -lt $until)
    return $null
}
function Test-CopyPasswordTag([string]$password, [string]$shotName = '') {
    try { [System.Windows.Forms.Clipboard]::Clear() } catch { }
    try { [System.Windows.Forms.Clipboard]::SetText('') } catch { }
    $state = Wait-FoundPassword $password 15
    if (!$state) {
        return [pscustomobject]@{ Ok = $false; Name = ''; Clipboard = ''; CopiedName = ''; Note = 'found password tag not visible' }
    }
    $before = $state.Name
    if ($shotName -ne '') { Save-WindowShot (Get-PreviewWindow) ($shotName + '-before') | Out-Null }
    try { $state.Element.GetCurrentPattern($invoke).Invoke() } catch {
        return [pscustomobject]@{ Ok = $false; Name = $before; Clipboard = ''; CopiedName = ''; Note = $_.Exception.Message }
    }
    $clip = ''
    $until = (Get-Date).AddSeconds(6)
    do {
        Start-Sleep -Milliseconds 100
        try { $clip = [string][System.Windows.Forms.Clipboard]::GetText() } catch { $clip = '' }
        if ($clip -eq $password) { break }
    } while ((Get-Date) -lt $until)
    $copiedName = ''
    $until = (Get-Date).AddSeconds(3)
    do {
        $w = Get-Window (Get-PreviewWindow)
        $after = Get-FoundPasswordState $w
        if ($after) { $copiedName = $after.Name }
        if ($copiedName -match '已复制') { break }
        Start-Sleep -Milliseconds 60
    } while ((Get-Date) -lt $until)
    if ($shotName -ne '') { Save-WindowShot (Get-PreviewWindow) ($shotName + '-copied') | Out-Null }
    $ok = ($clip -eq $password) -and ($copiedName -match '已复制') -and (Test-Contains $before $password)
    return [pscustomobject]@{ Ok = $ok; Name = $before; Clipboard = $clip; CopiedName = $copiedName; Note = '' }
}
function Get-PreviewProbeLog([string]$ws) {
    $probe = Join-Path $ws 'Temp\SmartZip-preview-probe.log'
    if (!(Test-Path -LiteralPath $probe)) { return '' }
    return [IO.File]::ReadAllText($probe, [Text.Encoding]::UTF8)
}
function Get-TempNestedDirs([string]$ws) {
    $temp = Join-Path $ws 'Temp'
    if (!(Test-Path -LiteralPath $temp)) { return @() }
    return @(Get-ChildItem -LiteralPath $temp -Directory -Filter 'SmartZip-nested-*' -ErrorAction SilentlyContinue)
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
# 合成 RAR5 大条目夹具（WinRAR 7.10 生成：200MB 压缩条目 RJ01557100.KQ，传统 -p 加密头不加密，密码为上面的合成密码）
$Rar5LargeB64 = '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'
# 合成加密固实 RAR5（-p 条目加密）：单个伪装成 PDF 的内藏 ZIP，内部 14 个 .assets/.dll/.pak/.dat/.bin/.so/.resS 条目
$UnityDisguisedRar5B64 = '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'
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

function Write-Ini31([string]$ws, [string]$vaultKind, [string]$theme = 'light', [int]$Nesting = 1, [string]$ExtraSet = '') {
    $lines = @('[set]', ('zipDir=' + (Join-Path $ws '7-zip')), ('nesting=' + $Nesting), ('nestingMuilt=' + $Nesting), 'partSkip=1',
        'autoUpdate=0', 'resultNotify=0', 'openFolderAfter=0', 'cmdLog=0', 'logLevel=0', ('appearance=' + $theme),
        'embeddedAuto=1', 'previewCache=0', 'winrarFallback=0', 'bsdtarFallback=1')
    if ($ExtraSet -ne '') { $lines += $ExtraSet }
    $lines += @(('bsdtarExe=' + (Join-Path $ws 'tar.exe')), ('icon=' + (Join-Path $ws 'ico.ico')), '[menu]', 'unZipName=智能解压', '[renameExt]')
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
    $fx = Join-Path $Root 'fixtures32'
    if (Test-Path $fx) { Remove-Item $fx -Recurse -Force }
    New-Item -ItemType Directory -Path $fx -Force | Out-Null
    $seven = Join-Path $BinDir '7-zip\7z.exe'
    if (!(Test-Path $seven)) { $seven = Join-Path $Root 'bin32\7-zip\7z.exe' }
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

    # 普通嵌套（无密码）：plain-nested.zip(明文) -> inner-plain.zip(明文) -> inner-final.txt
    $dInFinal = Join-Path $src 'infinal'; New-Item -ItemType Directory -Path $dInFinal -Force | Out-Null
    [IO.File]::WriteAllText((Join-Path $dInFinal 'inner-final.txt'), ('inner-final-c31-' * 120), [Text.Encoding]::UTF8)
    $innerPlain = Join-Path $fx 'inner-plain.zip'
    Push-Location $dInFinal
    try { & $seven a -tzip -mx=1 $innerPlain 'inner-final.txt' | Out-Null } finally { Pop-Location }
    $dPN = Join-Path $src 'pn'; New-Item -ItemType Directory -Path $dPN -Force | Out-Null; Copy-Item $innerPlain (Join-Path $dPN 'inner-plain.zip')
    $plainNested = Join-Path $fx 'plain-nested.zip'
    Push-Location $dPN
    try { & $seven a -tzip -mx=1 $plainNested 'inner-plain.zip' | Out-Null } finally { Pop-Location }

    # 隐藏内藏包：embedded-hidden.zip（明文）里的 video.mp4 尾部内嵌一个加密 ZIP（InnerPassword）
    $dHid = Join-Path $src 'hid'; New-Item -ItemType Directory -Path $dHid -Force | Out-Null
    [IO.File]::WriteAllText((Join-Path $dHid 'hidden-secret.txt'), ('hidden-secret-c31-' * 120), [Text.Encoding]::UTF8)
    $hiddenZip = Join-Path $src 'hidden-inner.zip'
    Push-Location $dHid
    try { & $seven a -tzip -mx=1 ('-p' + $InnerPassword) '-mem=AES256' $hiddenZip 'hidden-secret.txt' | Out-Null } finally { Pop-Location }
    $video = Join-Path $src 'video.mp4'
    $prefixBytes = New-Object byte[] 131072
    for ($i = 0; $i -lt $prefixBytes.Length; $i++) { $prefixBytes[$i] = [byte](($i * 37 + 11) % 251) }
    $zipBytes = [IO.File]::ReadAllBytes($hiddenZip)
    $suffixBytes = New-Object byte[] 4096
    $ms = New-Object IO.MemoryStream
    try {
        $ms.Write($prefixBytes, 0, $prefixBytes.Length)
        $ms.Write($zipBytes, 0, $zipBytes.Length)
        $ms.Write($suffixBytes, 0, $suffixBytes.Length)
        [IO.File]::WriteAllBytes($video, $ms.ToArray())
    } finally { $ms.Dispose() }
    $dEmb = Join-Path $src 'emb'; New-Item -ItemType Directory -Path $dEmb -Force | Out-Null; Copy-Item $video (Join-Path $dEmb 'video.mp4')
    $embeddedHidden = Join-Path $fx 'embedded-hidden.zip'
    Push-Location $dEmb
    try { & $seven a -tzip -mx=1 $embeddedHidden 'video.mp4' | Out-Null } finally { Pop-Location }

    # 加密头 7z（目录也需要密码）：用于验证底部「输入密码预览」（unlock 指令）不把明文密码写进日志
    $dLock = Join-Path $src 'lock'; New-Item -ItemType Directory -Path $dLock -Force | Out-Null
    [IO.File]::WriteAllText((Join-Path $dLock 'locked.txt'), ('locked-c31-' * 120), [Text.Encoding]::UTF8)
    $locked7z = Join-Path $fx 'locked.7z'
    Push-Location $dLock
    try { & $seven a -t7z -mx=1 -mhe=on ('-p' + $Password) $locked7z 'locked.txt' | Out-Null } finally { Pop-Location }

    # 复现 item324：非标准扩展名 .zKiQp、目录不加密但唯一条目用传统 ZipCrypto 加密且解压后 >16MB。
    # 旧逻辑因条目超过 TestEncryptedEntry 的 16MB 上限返回 unknown，密码库命中也会被误判未命中。
    $dZipCrypto = Join-Path $src 'zipcrypto'; New-Item -ItemType Directory -Path $dZipCrypto -Force | Out-Null
    $bigKq = Join-Path $dZipCrypto 'RJ01557105.KQ'
    $fs = [IO.File]::Create($bigKq); $fs.SetLength(200MB); $fs.Close()
    $zipCryptSample = Join-Path $fx '01557100.zKiQp'
    Push-Location $dZipCrypto
    try { & $seven a -tzip -mx=1 ('-p' + $Password) '-mem=ZipCrypto' $zipCryptSample 'RJ01557105.KQ' | Out-Null } finally { Pop-Location }

    # 7z 目录不加密、条目加密、唯一加密条目 >16MB（200MB）：分别用压缩条目和存储(Copy+7zAES)条目
    $dSevenLarge = Join-Path $src 'sevenlarge'; New-Item -ItemType Directory -Path $dSevenLarge -Force | Out-Null
    $sevenBig = Join-Path $dSevenLarge 'bigfile.bin'
    $fs = [IO.File]::Create($sevenBig); $fs.SetLength(200MB); $fs.Close()
    $sevenLargeCompressed = Join-Path $fx 'seven-large-compressed.7z'
    Push-Location $dSevenLarge
    try { & $seven a -t7z -mx=1 ('-p' + $Password) $sevenLargeCompressed 'bigfile.bin' | Out-Null } finally { Pop-Location }
    $sevenLargeStored = Join-Path $fx 'seven-large-stored.7z'
    Push-Location $dSevenLarge
    try { & $seven a -t7z -mx=0 ('-p' + $Password) $sevenLargeStored 'bigfile.bin' | Out-Null } finally { Pop-Location }
    # RAR5 目录不加密、条目加密、唯一加密条目 >16MB（固定合成夹具，避免测试机需要安装 WinRAR）
    $rar5Large = Join-Path $fx 'rar5-large-enc.rar'
    [IO.File]::WriteAllBytes($rar5Large, [Convert]::FromBase64String($Rar5LargeB64))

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
    # Unity 样式加密固实包：外层只有一个伪装成 PDF 的内藏 ZIP（内部全是 .assets/.dll/.pak 等数据容器）
    $dUnity = Join-Path $src 'unity'; $dUnityFiles = Join-Path $dUnity 'files'
    New-Item -ItemType Directory -Path $dUnityFiles -Force | Out-Null
    $rngUnity = [Random]::new(329)
    foreach ($uname in @('globalgamemanagers.assets', 'resources.assets', 'sharedassets0.assets', 'UnityPlayer.dll', 'mono.dll', 'baselib.dll', 'data.pak', 'level1.dat', 'level2.bin', 'level3.bin', 'boot.config', 'game.so', 'resources.resource', 'default.resS')) {
        $ub = New-Object byte[] 2048
        $rngUnity.NextBytes($ub)
        [IO.File]::WriteAllBytes((Join-Path $dUnityFiles $uname), $ub)
    }
    $unityInnerZip = Join-Path $dUnity 'inner-unity.zip'
    Push-Location $dUnityFiles
    try { & $seven a -tzip -mx=1 $unityInnerZip * | Out-Null } finally { Pop-Location }
    Copy-Item $unityInnerZip (Join-Path $dUnity 'carrier.pdf') -Force
    $unityDisguised = Join-Path $fx 'unity-disguised.7z'
    Push-Location $dUnity
    try { & $seven a -t7z -mx=1 -mhe=on ('-p' + $Password) $unityDisguised 'carrier.pdf' | Out-Null } finally { Pop-Location }
    $unityDisguisedRar5 = Join-Path $fx 'unity-disguised.rar'
    [IO.File]::WriteAllBytes($unityDisguisedRar5, [Convert]::FromBase64String($UnityDisguisedRar5B64))
    # 检查上限文案：15 个媒体候选，previewMaxEmbeddedProbes=2 时其余 13 个受单次检查上限限制
    $dMany = Join-Path $src 'many'; New-Item -ItemType Directory -Path $dMany -Force | Out-Null
    $manyBytes = New-Object byte[] 2048
    ([Random]::new(330)).NextBytes($manyBytes)
    for ($mi = 1; $mi -le 15; $mi++) { [IO.File]::WriteAllBytes((Join-Path $dMany ('clip{0:D2}.mp4' -f $mi)), $manyBytes) }
    $innerMany = Join-Path $fx 'inner-many.zip'
    Push-Location $dMany
    try { & $seven a -tzip -mx=1 $innerMany 'clip*.mp4' | Out-Null } finally { Pop-Location }
    $dManyOuter = Join-Path $src 'manyouter'; New-Item -ItemType Directory -Path $dManyOuter -Force | Out-Null
    Copy-Item $innerMany (Join-Path $dManyOuter 'inner-many.zip') -Force
    $budgetOuter = Join-Path $fx 'budget-outer.zip'
    Push-Location $dManyOuter
    try { & $seven a -tzip -mx=1 $budgetOuter 'inner-many.zip' | Out-Null } finally { Pop-Location }
    # 解出超时文案：64MB 明文条目 + SMARTZIP_PREVIEW_PROBE_TIMEOUT_MS=1 稳定触发超时
    $dSlow = Join-Path $src 'slow'; New-Item -ItemType Directory -Path $dSlow -Force | Out-Null
    $slowFile = Join-Path $dSlow 'movie.mp4'
    $slowFs = [IO.File]::Create($slowFile); $slowFs.SetLength(64MB); $slowFs.Close()
    $timeoutOuter = Join-Path $fx 'timeout-outer.zip'
    Push-Location $dSlow
    try { & $seven a -tzip -mx=0 $timeoutOuter 'movie.mp4' | Out-Null } finally { Pop-Location }
    # 清掉中间层夹具，避免和预览预计输出同名冲突（保留外层夹具）
    foreach ($mid in @('level1.zip', 'level2.7z', 'level3.zip', 'inner-secret.zip', 'inner-plain.zip')) {
        $p = Join-Path $fx $mid
        if (Test-Path -LiteralPath $p) { Remove-Item -LiteralPath $p -Force }
    }
    try { Remove-Item $src -Recurse -Force } catch { }
    $drive = Get-PSDrive C
    Log ('fixtures32 ready: outerAes=' + (Test-Path $outerAes) + ' nested=' + (Test-Path $nested) + ' innerMiss=' + (Test-Path $innerMiss) + ' big=' + (Test-Path $bigZip) + ' bigInnerUnpacked=' + $innerLen + ' plain=' + (Test-Path $plainZip) + ' plainNested=' + (Test-Path $plainNested) + ' embeddedHidden=' + (Test-Path $embeddedHidden) + ' locked7z=' + (Test-Path $locked7z) + ' zipCryptSample=' + (Test-Path $zipCryptSample) + ' sevenC=' + (Get-Item $sevenLargeCompressed).Length + ' sevenS=' + (Get-Item $sevenLargeStored).Length + ' rar5=' + (Get-Item $rar5Large).Length + ' unityDisguised=' + (Test-Path $unityDisguised) + ' unityRar5=' + (Test-Path $unityDisguisedRar5) + ' budgetOuter=' + (Test-Path $budgetOuter) + ' timeoutOuter=' + (Test-Path $timeoutOuter) + ' CfreeMB=' + [int]($drive.Free / 1MB))
    return @{ outerAes = $outerAes; nested = $nested; innerMiss = $innerMiss; bigZip = $bigZip; plain = $plainZip; plainNested = $plainNested; embeddedHidden = $embeddedHidden; locked7z = $locked7z; zipCryptSample = $zipCryptSample; sevenLargeCompressed = $sevenLargeCompressed; sevenLargeStored = $sevenLargeStored; rar5Large = $rar5Large; unityDisguised = $unityDisguised; unityDisguisedRar5 = $unityDisguisedRar5; budgetOuter = $budgetOuter; timeoutOuter = $timeoutOuter }
}

# ---------- c31 cases ----------
function Case-OuterAuto($fx) {
    $name = 'outer-auto'; $sw = [Diagnostics.Stopwatch]::StartNew(); Log ('case ' + $name + ' start')
    Close-ShellWindows; Stop-All; $ws = New-Workspace $name; Write-Ini31 $ws 'hit' 'light' 1
    $iniPath = Join-Path $ws 'SmartZip.ini'
    $out = [pscustomobject]@{ Case = $name; Ok = $false; Trying = ''; Tree = ''; SourceText = ''; NoChoiceUI = $false; UnlockVisible = $false; InputVisible = $false; DialogSeen = $false; Embedded = ''; PasswordTag = ''; TagRightSide = $false; TagCentered = $false; TagCenterDelta = -1; CopyOk = $false; CopiedName = ''; Clipboard = ''; ProbeHasPlaintext = $true; IniPasswordCount = -1; Ms = -1; Note = '' }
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
        $tagState = Wait-FoundPassword $Password 30
        if ($tagState) {
            $winR = New-Object Em29+RECT
            [void][Em29]::GetWindowRect((Get-PreviewWindow), [ref]$winR)
            $out.PasswordTag = $tagState.Name
            $out.TagRightSide = ($tagState.Rect.Left -gt ($winR.Left + ($winR.Right - $winR.Left) * 0.35))
            try {
                $firstRow = $null
                $treeItems = @($w.FindAll($types::Descendants, [Windows.Automation.PropertyCondition]::new($uia::ControlTypeProperty, [Windows.Automation.ControlType]::TreeItem)))
                foreach ($ti in $treeItems) { if (-not $ti.Current.IsOffscreen) { $firstRow = $ti; break } }
                if ($firstRow -and $tagState.Rect.Height -gt 0) {
                    $rowRect = $firstRow.Current.BoundingRectangle
                    $tagRect = $tagState.Rect
                    $out.TagCenterDelta = [Math]::Abs(($tagRect.Top + $tagRect.Height / 2) - ($rowRect.Top + $rowRect.Height / 2))
                    $out.TagCentered = ($out.TagCenterDelta -le 8)
                }
            } catch { }
        }
        $copy = Test-CopyPasswordTag $Password 'c31-outer-copy'
        $out.CopyOk = $copy.Ok; $out.CopiedName = $copy.CopiedName; $out.Clipboard = $copy.Clipboard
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
        $out.InputVisible = Button-VisibleNamed $w '输入密码'
        $plog = Get-PreviewProbeLog $ws
        $out.ProbeHasPlaintext = ($plog.IndexOf($Password, [StringComparison]::Ordinal) -ge 0)
        $iniText = [IO.File]::ReadAllText($iniPath, [Text.Encoding]::UTF8)
        $out.IniPasswordCount = ([regex]::Matches($iniText, [regex]::Escape($Password))).Count
        Save-WindowShot (Get-PreviewWindow) 'c31-outer-done' | Out-Null
        $out.Ok = ($trying -match '第 \d+/4 条') -and ($out.Tree -match '报告\.txt') -and (-not $out.DialogSeen) -and $out.NoChoiceUI -and (-not $out.UnlockVisible) -and (-not $out.InputVisible) -and ($out.SourceText -match '密码来自密码库') -and ($null -ne $tagState) -and ($out.PasswordTag -match '密码') -and $out.TagRightSide -and $out.TagCentered -and $out.CopyOk -and ($out.Clipboard -eq $Password) -and ($out.CopiedName -match '已复制') -and (-not $out.ProbeHasPlaintext) -and ($out.IniPasswordCount -eq 1)
        if (!$out.Ok) { $out.Note = ('inputVisible=' + $out.InputVisible + ' tag=' + $out.PasswordTag + ' right=' + $out.TagRightSide + ' centered=' + $out.TagCentered + ' delta=' + $out.TagCenterDelta + ' copy=' + $out.CopyOk + ' clip=' + $out.Clipboard + ' copiedName=' + $out.CopiedName + ' probePlain=' + $out.ProbeHasPlaintext + ' iniCount=' + $out.IniPasswordCount) }
    } catch { $out.Note = $_.Exception.Message; Log ('case ' + $name + ' ERROR ' + $_.Exception.Message) }
    finally { $out.Ms = [int]$sw.ElapsedMilliseconds; Save-Result (Save-CaseArtifacts $name $ws) $out; Add-Row $out; Stop-All }
}

function Case-NestedAutoProbe($fx) {
    $name = 'nested-auto-probe'; $sw = [Diagnostics.Stopwatch]::StartNew(); Log ('case ' + $name + ' start')
    Close-ShellWindows; Stop-All; $ws = New-Workspace $name; Write-Ini31 $ws 'hit' 'light' 1
    $out = [pscustomobject]@{ Case = $name; Ok = $false; TreeOpen = ''; Embedded = ''; DialogAny = $false; TagName = ''; CopyOk = $false; Clipboard = ''; ProbeLibrary = 0; ProbeLevel2 = 0; TempDirsAfterClose = -1; Ms = -1; Note = '' }
    try {
        $h = Start-Preview $fx.nested ''
        $null = Wait-TreeContains 'final\.txt' 120
        $embedded = Wait-EmbeddedSettled 60
        Start-Sleep -Milliseconds 700
        $w = Get-Window (Get-PreviewWindow)
        $dlg = Find-DialogByTitle 'SmartZip - 输入压缩包密码' 0
        if ($dlg) { $out.DialogAny = $true; Click-Button $dlg '取消' | Out-Null }
        $out.TreeOpen = (@(Get-TreeNames $w) -join ',')
        $out.Embedded = $embedded
        $tag = Wait-FoundPassword $InnerPassword 20
        if ($tag) { $out.TagName = $tag.Name }
        $copy = Test-CopyPasswordTag $InnerPassword 'c31-nested-auto-copy'
        $out.CopyOk = $copy.Ok; $out.Clipboard = $copy.Clipboard
        $plog = Get-PreviewProbeLog $ws
        $out.ProbeLevel2 = ([regex]::Matches($plog, 'inner password try #\d+/\d+ source=library')).Count
        $out.ProbeLibrary = ([regex]::Matches($plog, 'inner password try #\d+/\d+ source=library target=level2\.7z')).Count
        Save-WindowShot (Get-PreviewWindow) 'c31-nested-auto-done' | Out-Null
        Close-PreviewWindow; Start-Sleep -Milliseconds 800
        $out.TempDirsAfterClose = @(Get-TempNestedDirs $ws).Count
        $out.Ok = (-not $out.DialogAny) -and ($out.TreeOpen -match 'final\.txt') -and ($out.TreeOpen -match '深层说明\.txt') -and (Test-ProbeSettled $out.Embedded) -and ($null -ne $tag) -and (Test-Contains $out.TagName $InnerPassword) -and $out.CopyOk -and ($out.Clipboard -eq $InnerPassword) -and ($out.ProbeLibrary -ge 1) -and ($out.ProbeLevel2 -ge 1) -and ($out.TempDirsAfterClose -eq 0)
        if (!$out.Ok) { $out.Note = ('tree=' + $out.TreeOpen + ' embedded=' + $out.Embedded + ' tag=' + $out.TagName + ' copy=' + $out.CopyOk + ' probeLib=' + $out.ProbeLevel2 + ' probeL2=' + $out.ProbeLibrary + ' tempAfter=' + $out.TempDirsAfterClose) }
    } catch { $out.Note = $_.Exception.Message; Log ('case ' + $name + ' ERROR ' + $_.Exception.Message) }
    finally { $out.Ms = [int]$sw.ElapsedMilliseconds; Save-Result (Save-CaseArtifacts $name $ws) $out; Add-Row $out; Stop-All }
}

function Case-MissManual($fx) {
    $name = 'miss-manual'; $sw = [Diagnostics.Stopwatch]::StartNew(); Log ('case ' + $name + ' start')
    Close-ShellWindows; Stop-All; $ws = New-Workspace $name; Write-Ini31 $ws 'miss' 'light' 1
    $out = [pscustomobject]@{ Case = $name; Ok = $false; Trying = ''; EarlyDialog = $false; DialogSeen = $false; SkipText = ''; EntryVisible = $false; NoChoiceUI = $false; SourceText = ''; Tree = ''; UnlockAfter = $false; TagName = ''; CopyOk = $false; CopiedName = ''; Clipboard = ''; ProbeHasPlaintext = $true; IniHasPlaintext = $true; Ms = -1; Note = '' }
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
        $tag = Wait-FoundPassword $Password 20
        $out.TagName = if ($tag) { $tag.Name } else { '' }
        $copy = Test-CopyPasswordTag $Password 'c31-miss-manual-copy'
        $out.CopyOk = $copy.Ok; $out.CopiedName = $copy.CopiedName; $out.Clipboard = $copy.Clipboard
        Start-Sleep -Milliseconds 400
        $w = Get-Window (Get-PreviewWindow)
        $plog = Get-PreviewProbeLog $ws
        $out.Tree = (@($names) -join ',')
        $out.SourceText = (@($srcTexts) -join ' | ')
        $out.NoChoiceUI = $out.NoChoiceUI -and (Test-NoChoiceUI $w)
        $out.UnlockAfter = Button-VisibleNamed $w '输入密码预览'
        Save-WindowShot (Get-PreviewWindow) 'c31-miss-manual-done' | Out-Null
        $probeMiss = ($plog -match 'password miss: 密码库未命中（已试 3 条）')
        $out.ProbeHasPlaintext = ($plog.IndexOf($Password, [StringComparison]::Ordinal) -ge 0)
        $iniText = [IO.File]::ReadAllText((Join-Path $ws 'SmartZip.ini'), [Text.Encoding]::UTF8)
        $out.IniHasPlaintext = ($iniText.IndexOf($Password, [StringComparison]::Ordinal) -ge 0)
        $out.Ok = ($trying -match '第 \d+/3 条') -and (-not $out.EarlyDialog) -and $out.DialogSeen -and ($skipText -match '已跳过密码') -and $out.EntryVisible -and $out.NoChoiceUI -and ($out.Tree -match '报告\.txt') -and ($out.SourceText -match '密码由你输入') -and (-not $out.UnlockAfter) -and $probeMiss -and ($null -ne $tag) -and $out.CopyOk -and ($out.Clipboard -eq $Password) -and ($out.CopiedName -match '已复制') -and (-not $out.ProbeHasPlaintext) -and (-not $out.IniHasPlaintext)
    } catch { $out.Note = $_.Exception.Message; Log ('case ' + $name + ' ERROR ' + $_.Exception.Message) }
    finally { $out.Ms = [int]$sw.ElapsedMilliseconds; Save-Result (Save-CaseArtifacts $name $ws) $out; Add-Row $out; Stop-All }
}

function Case-InnerManualExplicit($fx) {
    $name = 'inner-manual-explicit'; $sw = [Diagnostics.Stopwatch]::StartNew(); Log ('case ' + $name + ' start')
    Close-ShellWindows; Stop-All; $ws = New-Workspace $name; Write-Ini31 $ws 'outeronly' 'light' 1
    $out = [pscustomobject]@{ Case = $name; Ok = $false; TreeOpen = ''; BackgroundDialog = $false; DialogSeen = $false; Tree = ''; NoChoiceUI = $false; UnlockVisible = $false; InputVisible = $false; ProbeInnerMiss = $false; ProbeManual = $false; InnerLogBefore = -1; InnerLogLibrary = -1; TagOuter = ''; TagInner = ''; CopyInnerOk = $false; TempDirsOpen = -1; Embedded = ''; Ms = -1; Note = '' }
    try {
        $h = Start-Preview $fx.innerMiss ''
        $null = Wait-TreeContains 'inner-secret\.zip' 45
        $embedded = Wait-EmbeddedSettled 60
        $out.Embedded = $embedded
        $out.TempDirsOpen = @(Get-TempNestedDirs $ws).Count
        Start-Sleep -Milliseconds 2500
        $w = Get-Window (Get-PreviewWindow)
        $dlgBg = Find-DialogByTitle 'SmartZip - 输入压缩包密码' 0
        if ($dlgBg) { $out.BackgroundDialog = $true; Click-Button $dlgBg '取消' | Out-Null }
        $out.TreeOpen = (@(Get-TreeNames $w) -join ',')
        $plogBefore = Get-PreviewProbeLog $ws
        $out.InnerLogBefore = ([regex]::Matches($plogBefore, 'inner password')).Count
        $tagOuter = Wait-FoundPassword $Password 15
        $out.TagOuter = if ($tagOuter) { $tagOuter.Name } else { '' }

        $w = Get-Window (Get-PreviewWindow)
        if (!(Select-TreeItem $w 'inner-secret.zip')) { throw ('inner-secret.zip not selectable; tree=' + $out.TreeOpen) }
        if (!(Click-ButtonNamed $w '预览内层')) { throw '预览内层 button not found' }
        $dialog = Find-DialogByTitle 'SmartZip - 输入压缩包密码' 20
        if (!$dialog) { throw 'inner manual password dialog did not appear for explicit preview inner' }
        $out.DialogSeen = $true
        Save-WindowShot (Dialog-WindowHandle 'SmartZip - 输入压缩包密码') 'c31-inner-miss-dialog' | Out-Null
        Set-DialogPassword $dialog $InnerPassword
        Start-Sleep -Milliseconds 150
        Click-Button $dialog '确定' | Out-Null
        $names = Wait-TreeContains '内层答案\.txt' 60
        $tagInner = Wait-FoundPassword $InnerPassword 20
        $out.TagInner = if ($tagInner) { $tagInner.Name } else { '' }
        $copyInner = Test-CopyPasswordTag $InnerPassword 'c31-inner-miss-copy'
        $out.CopyInnerOk = $copyInner.Ok
        Start-Sleep -Milliseconds 600
        $w = Get-Window (Get-PreviewWindow)
        $plog = Get-PreviewProbeLog $ws
        $out.Tree = (@($names) -join ',')
        $out.NoChoiceUI = Test-NoChoiceUI $w
        $out.UnlockVisible = Button-VisibleNamed $w '输入密码预览'
        $out.InputVisible = Button-VisibleNamed $w '输入密码'
        $out.ProbeInnerMiss = ($plog -match 'inner password miss target=inner-secret\.zip')
        $out.ProbeManual = ($plog -match 'inner password manual accepted target=inner-secret\.zip')
        $out.InnerLogLibrary = ([regex]::Matches($plog, 'inner password try #\d+/\d+ source=library')).Count
        Save-WindowShot (Get-PreviewWindow) 'c31-inner-miss-done' | Out-Null
        $out.Ok = ($out.InnerLogBefore -gt 0) -and (-not $out.BackgroundDialog) -and ($out.TempDirsOpen -eq 0) -and ($out.TreeOpen -match 'inner-secret\.zip') -and ($out.TreeOpen -notmatch '内层答案\.txt') -and (Test-ProbeSettled $out.Embedded) -and ($null -ne $tagOuter) -and ($out.Tree -match '内层答案\.txt') -and $out.DialogSeen -and $out.ProbeInnerMiss -and $out.ProbeManual -and ($out.InnerLogLibrary -ge 1) -and ($null -ne $tagInner) -and $out.CopyInnerOk -and (Test-Contains $out.TagInner $InnerPassword) -and $out.NoChoiceUI -and (-not $out.UnlockVisible) -and (-not $out.InputVisible)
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
    $out = [pscustomobject]@{ Case = $name; Ok = $false; Tree = ''; DialogSeen = $false; NoChoiceUI = $false; PasswordStatus = ''; UnlockVisible = $false; Embedded = ''; TagHidden = $false; SearchVisible = ''; Ms = -1; Note = '' }
    try {
        $h = Start-Preview $fx.plain ''
        $names = Wait-TreeContains 'alpha\.txt' 30
        $embedded = Wait-EmbeddedSettled 60
        Start-Sleep -Milliseconds 500
        $w = Get-Window (Get-PreviewWindow)
        $out.Tree = (@($names) -join ',')
        $out.Embedded = $embedded
        $dlg = Find-DialogByTitle 'SmartZip - 输入压缩包密码' 0
        $out.DialogSeen = ($dlg -ne $null)
        if ($dlg) { Click-Button $dlg '取消' | Out-Null }
        $out.PasswordStatus = Get-PasswordStatus
        $out.NoChoiceUI = Test-NoChoiceUI $w
        $out.UnlockVisible = Button-VisibleNamed $w '输入密码预览'
        $tag = Get-FoundPasswordState $w
        $out.TagHidden = ($null -eq $tag) -or $tag.Offscreen
        $search = $w.FindFirst($types::Descendants, [Windows.Automation.AndCondition]::new(
            [Windows.Automation.PropertyCondition]::new($uia::NameProperty, '搜索条目'),
            [Windows.Automation.PropertyCondition]::new($uia::ControlTypeProperty, [Windows.Automation.ControlType]::Edit)))
        if (!$search) { throw 'preview search box not found' }
        $search.GetCurrentPattern($valuePattern).SetValue('alpha')
        Start-Sleep -Milliseconds 500
        $visibleItems = @($w.FindAll($types::Descendants, [Windows.Automation.PropertyCondition]::new($uia::ControlTypeProperty, [Windows.Automation.ControlType]::TreeItem)) |
            Where-Object { -not $_.Current.IsOffscreen } | ForEach-Object { [string]$_.Current.Name })
        $out.SearchVisible = (@($visibleItems) -join ',')
        $search.GetCurrentPattern($valuePattern).SetValue('')
        Start-Sleep -Milliseconds 400
        Save-WindowShot (Get-PreviewWindow) 'c31-plain' | Out-Null
        $out.Ok = ($out.Tree -match 'alpha\.txt') -and (-not $out.DialogSeen) -and $out.NoChoiceUI -and (-not $out.UnlockVisible) -and (($out.PasswordStatus -eq '') -or ($out.PasswordStatus -notmatch '密码库|输入密码|尝试')) -and (Test-ProbeSettled $out.Embedded) -and $out.TagHidden -and ($out.SearchVisible -match 'alpha\.txt') -and ($out.SearchVisible -notmatch 'beta\.txt')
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

function Get-ButtonByPrefix($w, [string]$prefix) {
    return @(Get-ButtonsInfo $w | Where-Object { $_.Name -like ($prefix + '*') -and -not $_.Offscreen }) | Select-Object -First 1
}
function Get-ButtonFillColor($w, [string]$prefix, [string]$shotPath) {
    $btn = Get-ButtonByPrefix $w $prefix
    $winH = Get-PreviewWindow
    if (!$btn -or $winH -eq [IntPtr]::Zero -or !(Test-Path $shotPath)) { return '' }
    $wr = New-Object Em29+RECT
    [void][Em29]::GetWindowRect($winH, [ref]$wr)
    $br = $btn.Element.Current.BoundingRectangle
    $bmp = New-Object System.Drawing.Bitmap $shotPath
    try {
        $px = [int]($br.Left - $wr.Left + 10)
        $py = [int]($br.Top - $wr.Top + $br.Height / 2)
        if ($px -lt 0 -or $py -lt 0 -or $px -ge $bmp.Width -or $py -ge $bmp.Height) { return '' }
        $c = $bmp.GetPixel($px, $py)
        return ('{0:X2}{1:X2}{2:X2}' -f $c.R, $c.G, $c.B)
    } finally { $bmp.Dispose() }
}
function Get-SelectedTreeNames($w) {
    if (!$w) { return @() }
    try {
        $items = @($w.FindAll($types::Descendants, [Windows.Automation.PropertyCondition]::new($uia::ControlTypeProperty, [Windows.Automation.ControlType]::TreeItem)))
        $names = @()
        foreach ($item in $items) {
            try {
                if ($item.GetCurrentPattern($selectionPattern).Current.IsSelected) { $names += [string]$item.Current.Name }
            } catch { }
        }
        return $names
    } catch { return @() }
}
function Wait-FileReady([string]$path, [int]$seconds = 30) {
    $until = (Get-Date).AddSeconds($seconds)
    do {
        if ((Test-Path -LiteralPath $path) -and ((Get-Item -LiteralPath $path).Length -gt 0)) { return $true }
        Start-Sleep -Milliseconds 100
    } while ((Get-Date) -lt $until)
    return $false
}

function Case-SingleSelectExtract($fx) {
    $name = 'single-select-extract'; $sw = [Diagnostics.Stopwatch]::StartNew(); Log ('case ' + $name + ' start')
    Close-ShellWindows; Stop-All; $ws = New-Workspace $name; Write-Ini31 $ws 'none' 'light' 1
    $sample = Join-Path $ws 'sample.zip'; Copy-Item $fx.plain $sample -Force
    $out = [pscustomobject]@{ Case = $name; Ok = $false; BeforeName = ''; BeforeEnabled = $true; AfterName = ''; AfterEnabled = $false; ClearEnabled = $false; AllEnabled = $false; ColorBatch = ''; ColorAll = ''; AlphaOk = $false; BetaExists = $false; AfterExtractEnabled = $false; Ms = -1; Note = '' }
    try {
        $h = Start-Preview $sample ''
        $null = Wait-TreeContains 'alpha\.txt' 30
        $w = Get-Window (Get-PreviewWindow)
        $before = Get-ButtonByPrefix $w '解压选中'
        if ($before) { $out.BeforeName = $before.Name; $out.BeforeEnabled = [bool]$before.Enabled }
        if (!(Select-TreeItem $w 'alpha.txt')) { throw 'alpha.txt not selectable' }
        Start-Sleep -Milliseconds 500
        $w = Get-Window (Get-PreviewWindow)
        $btn = Get-ButtonByPrefix $w '解压选中'
        if (!$btn) { throw '解压选中 button not found' }
        $out.AfterName = $btn.Name; $out.AfterEnabled = [bool]$btn.Enabled
        $clr = @(Get-ButtonsInfo $w | Where-Object { $_.Name -eq '清除选择' }) | Select-Object -First 1
        if ($clr) { $out.ClearEnabled = [bool]$clr.Enabled }
        $all = Get-ButtonByPrefix $w '智能解压'
        if ($all) { $out.AllEnabled = [bool]$all.Enabled }
        $shot = Save-WindowShot (Get-PreviewWindow) 'c32-single-select'
        $out.ColorBatch = Get-ButtonFillColor $w '解压选中' $shot
        $out.ColorAll = Get-ButtonFillColor $w '智能解压' $shot
        $btn.Element.GetCurrentPattern($invoke).Invoke()
        $out.AlphaOk = Wait-FileReady (Join-Path $ws 'alpha.txt') 30
        Start-Sleep -Milliseconds 600
        $out.BetaExists = Test-Path -LiteralPath (Join-Path $ws 'beta.txt')
        $w = Get-Window (Get-PreviewWindow)
        $after = Get-ButtonByPrefix $w '解压选中'
        if ($after) { $out.AfterExtractEnabled = [bool]$after.Enabled }
        Save-WindowShot (Get-PreviewWindow) 'c32-single-select-done' | Out-Null
        $out.Ok = (-not $out.BeforeEnabled) -and ($out.BeforeName -eq '解压选中') -and ($out.AfterName -eq '解压选中 (1)') -and $out.AfterEnabled -and (-not $out.ClearEnabled) -and $out.AllEnabled -and ($out.ColorBatch -ne '') -and ($out.ColorBatch -eq $out.ColorAll) -and $out.AlphaOk -and (-not $out.BetaExists) -and $out.AfterExtractEnabled
        if (!$out.Ok) { $out.Note = 'colors=' + $out.ColorBatch + '/' + $out.ColorAll }
    } catch { $out.Note = $_.Exception.Message; Log ('case ' + $name + ' ERROR ' + $_.Exception.Message) }
    finally { $out.Ms = [int]$sw.ElapsedMilliseconds; Save-Result (Save-CaseArtifacts $name $ws) $out; Add-Row $out; Stop-All }
}

function Case-CheckboxAll($fx) {
    $name = 'checkbox-all-extract'; $sw = [Diagnostics.Stopwatch]::StartNew(); Log ('case ' + $name + ' start')
    Close-ShellWindows; Stop-All; $ws = New-Workspace $name; Write-Ini31 $ws 'none' 'light' 1
    $sample = Join-Path $ws 'sample.zip'; Copy-Item $fx.plain $sample -Force
    $out = [pscustomobject]@{ Case = $name; Ok = $false; CheckedOneName = ''; CheckedOneEnabled = $false; AllName = ''; AllEnabled = $false; ClearedName = ''; ClearedEnabled = $true; AlphaOk = $false; BetaOk = $false; Ms = -1; Note = '' }
    try {
        $h = Start-Preview $sample ''
        $null = Wait-TreeContains 'alpha\.txt' 30
        $w = Get-Window (Get-PreviewWindow)
        $chk = Find-Name $w '选择 alpha.txt'
        if (!$chk) { throw 'checkbox for alpha.txt not found' }
        $chk.GetCurrentPattern([Windows.Automation.TogglePattern]::Pattern).Toggle()
        Start-Sleep -Milliseconds 400
        $w = Get-Window (Get-PreviewWindow)
        $b1 = Get-ButtonByPrefix $w '解压选中'
        if ($b1) { $out.CheckedOneName = $b1.Name; $out.CheckedOneEnabled = [bool]$b1.Enabled }
        if (!(Click-ButtonNamed $w '全选')) { throw '全选 button not found' }
        Start-Sleep -Milliseconds 500
        $w = Get-Window (Get-PreviewWindow)
        $b2 = Get-ButtonByPrefix $w '解压选中'
        if ($b2) { $out.AllName = $b2.Name; $out.AllEnabled = [bool]$b2.Enabled }
        Save-WindowShot (Get-PreviewWindow) 'c32-checkbox-all' | Out-Null
        if (!(Click-ButtonNamed $w '清除选择')) { throw '清除选择 button not found' }
        Start-Sleep -Milliseconds 500
        $w = Get-Window (Get-PreviewWindow)
        $b3 = Get-ButtonByPrefix $w '解压选中'
        if ($b3) { $out.ClearedName = $b3.Name; $out.ClearedEnabled = [bool]$b3.Enabled }
        if (!(Click-ButtonNamed $w '全选')) { throw '全选 second click failed' }
        Start-Sleep -Milliseconds 400
        $w = Get-Window (Get-PreviewWindow)
        $b4 = Get-ButtonByPrefix $w '解压选中'
        if (!$b4) { throw '解压选中 not found after 全选' }
        $b4.Element.GetCurrentPattern($invoke).Invoke()
        $out.AlphaOk = Wait-FileReady (Join-Path $ws 'alpha.txt') 30
        $out.BetaOk = Wait-FileReady (Join-Path $ws 'beta.txt') 30
        Save-WindowShot (Get-PreviewWindow) 'c32-checkbox-all-done' | Out-Null
        $out.Ok = ($out.CheckedOneName -eq '解压选中 (1)') -and $out.CheckedOneEnabled -and ($out.AllName -eq '解压选中 (2)') -and $out.AllEnabled -and ($out.ClearedName -eq '解压选中') -and (-not $out.ClearedEnabled) -and $out.AlphaOk -and $out.BetaOk
    } catch { $out.Note = $_.Exception.Message; Log ('case ' + $name + ' ERROR ' + $_.Exception.Message) }
    finally { $out.Ms = [int]$sw.ElapsedMilliseconds; Save-Result (Save-CaseArtifacts $name $ws) $out; Add-Row $out; Stop-All }
}

function Case-InnerSubitem($fx) {
    $name = 'inner-subitem-extract'; $sw = [Diagnostics.Stopwatch]::StartNew(); Log ('case ' + $name + ' start')
    Close-ShellWindows; Stop-All; $ws = New-Workspace $name; Write-Ini31 $ws 'none' 'light' 1
    $sample = Join-Path $ws 'plain-nested.zip'; Copy-Item $fx.plainNested $sample -Force
    $out = [pscustomobject]@{ Case = $name; Ok = $false; DialogSeen = $false; TreeOpen = ''; Embedded = ''; BtnName = ''; BtnEnabled = $false; Extracted = $false; TempDirsAfterClose = -1; Ms = -1; Note = '' }
    try {
        $h = Start-Preview $sample ''
        $null = Wait-TreeContains 'inner-final\.txt' 60
        $embedded = Wait-EmbeddedSettled 60
        Start-Sleep -Milliseconds 600
        $w = Get-Window (Get-PreviewWindow)
        $dlg = Find-DialogByTitle 'SmartZip - 输入压缩包密码' 0
        $out.DialogSeen = ($dlg -ne $null)
        if ($dlg) { Click-Button $dlg '取消' | Out-Null }
        $w = Get-Window (Get-PreviewWindow)
        $out.TreeOpen = (@(Get-TreeNames $w) -join ',')
        $out.Embedded = $embedded
        Save-WindowShot (Get-PreviewWindow) 'c32-inner-subitem-open' | Out-Null
        if (!(Select-TreeItem $w 'inner-final.txt')) { throw ('inner-final.txt not selectable; tree=' + $out.TreeOpen) }
        Start-Sleep -Milliseconds 300
        $w = Get-Window (Get-PreviewWindow)
        $btn = Get-ButtonByPrefix $w '解压选中'
        if (!$btn) { throw '解压选中 not found for auto-expanded inner subitem' }
        $out.BtnName = $btn.Name; $out.BtnEnabled = [bool]$btn.Enabled
        $btn.Element.GetCurrentPattern($invoke).Invoke()
        $out.Extracted = Wait-FileReady (Join-Path $ws 'inner-final.txt') 30
        Start-Sleep -Milliseconds 400
        Save-WindowShot (Get-PreviewWindow) 'c32-inner-subitem-done' | Out-Null
        Close-PreviewWindow; Start-Sleep -Milliseconds 800
        $out.TempDirsAfterClose = @(Get-TempNestedDirs $ws).Count
        $out.Ok = (-not $out.DialogSeen) -and (Test-ProbeSettled $out.Embedded) -and ($out.TreeOpen -match 'inner-final\.txt') -and ($out.BtnName -eq '解压选中 (1)') -and $out.BtnEnabled -and $out.Extracted -and ($out.TempDirsAfterClose -eq 0)
        if (!$out.Ok) { $out.Note = ('tree=' + $out.TreeOpen + ' embedded=' + $out.Embedded + ' btn=' + $out.BtnName + ' enabled=' + $out.BtnEnabled + ' extracted=' + $out.Extracted + ' tempAfter=' + $out.TempDirsAfterClose) }
    } catch { $out.Note = $_.Exception.Message; Log ('case ' + $name + ' ERROR ' + $_.Exception.Message) }
    finally { $out.Ms = [int]$sw.ElapsedMilliseconds; Save-Result (Save-CaseArtifacts $name $ws) $out; Add-Row $out; Stop-All }
}

function Case-InnerReadingButton($fx) {
    $name = 'inner-reading-button'; $sw = [Diagnostics.Stopwatch]::StartNew(); Log ('case ' + $name + ' start')
    Close-ShellWindows; Stop-All; $ws = New-Workspace $name; Write-Ini31 $ws 'outeronly' 'light' 0
    $sample = Join-Path $ws 'big.zip'; Copy-Item $fx.bigZip $sample -Force
    $out = [pscustomobject]@{ Case = $name; Ok = $false; SelectedName = ''; SelectedEnabled = $false; StayedEnabled = $true; AfterName = ''; AfterEnabled = $false; ConfirmSeen = $false; Tree = ''; Ms = -1; Note = '' }
    try {
        $h = Start-Preview $sample ''
        $null = Wait-TreeContains 'big_inner\.zip' 60
        $w = Get-Window (Get-PreviewWindow)
        if (!(Select-TreeItem $w 'big_inner.zip')) { throw 'big_inner.zip not selectable' }
        Start-Sleep -Milliseconds 400
        $w = Get-Window (Get-PreviewWindow)
        $b0 = Get-ButtonByPrefix $w '解压选中'
        if (!$b0) { throw '解压选中 not found before preview-inner' }
        $out.SelectedName = $b0.Name; $out.SelectedEnabled = [bool]$b0.Enabled
        if (!(Click-ButtonNamed $w '预览内层')) { throw '预览内层 button not found' }
        # 读取/展开内层期间轮询：「解压选中」不应被 fileActionPending/正在读取内层 长期压灰。
        $until = (Get-Date).AddSeconds(60)
        $names = @()
        do {
            Assert-NoAhkError
            $bad = Find-DialogByTitle 'SmartZip - 预览内层' 0
            if ($bad) { $out.ConfirmSeen = $true; Click-Button $bad '否' | Out-Null; throw 'unexpected confirm dialog' }
            $w = Get-Window (Get-PreviewWindow)
            if ($w) {
                $b = Get-ButtonByPrefix $w '解压选中'
                if ($b -and -not $b.Enabled) { $out.StayedEnabled = $false }
                $names = @(Get-TreeNames $w)
                if ((@($names) -join '|') -match 'big_payload\.txt') { break }
                Expand-AllTree $w
            }
            Start-Sleep -Milliseconds 80
        } while ((Get-Date) -lt $until)
        Start-Sleep -Milliseconds 700
        $w = Get-Window (Get-PreviewWindow)
        $ba = Get-ButtonByPrefix $w '解压选中'
        if ($ba) { $out.AfterName = $ba.Name; $out.AfterEnabled = [bool]$ba.Enabled }
        $out.Tree = (@($names) -join ',')
        Save-WindowShot (Get-PreviewWindow) 'c32-inner-reading-button' | Out-Null
        $out.Ok = $out.SelectedEnabled -and $out.StayedEnabled -and ($out.AfterName -eq '解压选中 (1)') -and $out.AfterEnabled -and (-not $out.ConfirmSeen) -and ($out.Tree -match 'big_payload\.txt')
    } catch { $out.Note = $_.Exception.Message; Log ('case ' + $name + ' ERROR ' + $_.Exception.Message) }
    finally { $out.Ms = [int]$sw.ElapsedMilliseconds; Save-Result (Save-CaseArtifacts $name $ws) $out; Add-Row $out; Stop-All }
}

function Case-EmbeddedAutoProbe($fx) {
    $name = 'embedded-auto-probe'; $sw = [Diagnostics.Stopwatch]::StartNew(); Log ('case ' + $name + ' start')
    Close-ShellWindows; Stop-All; $ws = New-Workspace $name; Write-Ini31 $ws 'hit' 'light' 1
    $sample = Join-Path $ws 'embedded-hidden.zip'; Copy-Item $fx.embeddedHidden $sample -Force
    $out = [pscustomobject]@{ Case = $name; Ok = $false; Tree = ''; DialogSeen = $false; Embedded = ''; ProbeSteps = -1; ProbeInner = -1; TagName = ''; CopyOk = $false; Clipboard = ''; TempDirsAfterClose = -1; Ms = -1; Note = '' }
    try {
        $h = Start-Preview $sample ''
        $null = Wait-TreeContains 'hidden-secret\.txt' 120
        $embedded = Wait-EmbeddedSettled 60
        Start-Sleep -Milliseconds 700
        $w = Get-Window (Get-PreviewWindow)
        $dlg = Find-DialogByTitle 'SmartZip - 输入压缩包密码' 0
        $out.DialogSeen = ($dlg -ne $null)
        if ($dlg) { Click-Button $dlg '取消' | Out-Null }
        $out.Tree = (@(Get-TreeNames $w) -join ',')
        $out.Embedded = $embedded
        $plog = Get-PreviewProbeLog $ws
        $out.ProbeSteps = ([regex]::Matches($plog, 'step begin|start probe')).Count
        $out.ProbeInner = ([regex]::Matches($plog, 'inner password|embedded found|embedded scanning')).Count
        $tag = Wait-FoundPassword $InnerPassword 20
        if ($tag) { $out.TagName = $tag.Name }
        $copy = Test-CopyPasswordTag $InnerPassword 'c33-embedded-auto-copy'
        $out.CopyOk = $copy.Ok; $out.Clipboard = $copy.Clipboard
        Save-WindowShot (Get-PreviewWindow) 'c33-embedded-auto-probe' | Out-Null
        Close-PreviewWindow; Start-Sleep -Milliseconds 800
        $out.TempDirsAfterClose = @(Get-TempNestedDirs $ws).Count
        $out.Ok = ($out.Tree -match 'hidden-secret\.txt') -and (-not $out.DialogSeen) -and ($out.Embedded -match '内藏压缩包') -and ($out.TempDirsAfterClose -eq 0) -and ($out.ProbeSteps -ge 1) -and ($out.ProbeInner -ge 1) -and ($null -ne $tag) -and (Test-Contains $out.TagName $InnerPassword) -and $out.CopyOk -and ($out.Clipboard -eq $InnerPassword)
        if (!$out.Ok) { $out.Note = ('tree=' + $out.Tree + ' embedded=' + $out.Embedded + ' steps=' + $out.ProbeSteps + ' inner=' + $out.ProbeInner + ' tag=' + $out.TagName + ' copy=' + $out.CopyOk + ' tempAfter=' + $out.TempDirsAfterClose) }
    } catch { $out.Note = $_.Exception.Message; Log ('case ' + $name + ' ERROR ' + $_.Exception.Message) }
    finally { $out.Ms = [int]$sw.ElapsedMilliseconds; Save-Result (Save-CaseArtifacts $name $ws) $out; Add-Row $out; Stop-All }
}

function Case-UnlockButtonRedaction($fx) {
    $name = 'unlock-button-redaction'; $sw = [Diagnostics.Stopwatch]::StartNew(); Log ('case ' + $name + ' start')
    Close-ShellWindows; Stop-All; $ws = New-Workspace $name; Write-Ini31 $ws 'miss' 'light' 1
    $sample = Join-Path $ws 'locked.7z'; Copy-Item $fx.locked7z $sample -Force
    $out = [pscustomobject]@{ Case = $name; Ok = $false; AutoDialog = $false; UnlockVisible = $false; UnlockDialog = $false; Tree = ''; TagName = ''; CopyOk = $false; ProbeRedacted = $false; ProbeHasPlaintext = $true; IniHasPlaintext = $true; Ms = -1; Note = '' }
    try {
        $h = Start-Preview $sample ''
        $dialog = Find-DialogByTitle 'SmartZip - 输入压缩包密码' 25
        if (!$dialog) { throw 'locked archive did not prompt for password after library miss' }
        $out.AutoDialog = $true
        Click-Button $dialog '取消' | Out-Null
        $until = (Get-Date).AddSeconds(15)
        do {
            Start-Sleep -Milliseconds 100
            $w = Get-Window (Get-PreviewWindow)
            if (Button-VisibleNamed $w '输入密码预览') { $out.UnlockVisible = $true; break }
        } while ((Get-Date) -lt $until)
        if (!$out.UnlockVisible) { throw 'bottom 输入密码预览 button not visible after skipping' }
        $w = Get-Window (Get-PreviewWindow)
        if (!(Click-ButtonNamed $w '输入密码预览')) { throw '输入密码预览 button click failed' }
        $dialog2 = Find-DialogByTitle 'SmartZip - 输入密码' 15
        if (!$dialog2) { throw 'unlock password dialog did not appear' }
        $out.UnlockDialog = $true
        Set-DialogPassword $dialog2 $Password
        Start-Sleep -Milliseconds 150
        Click-Button $dialog2 '确定' | Out-Null
        $names = Wait-TreeContains 'locked\.txt' 30
        $tag = Wait-FoundPassword $Password 20
        $out.TagName = if ($tag) { $tag.Name } else { '' }
        $copy = Test-CopyPasswordTag $Password 'c31-unlock-copy'
        $out.CopyOk = $copy.Ok
        Start-Sleep -Milliseconds 400
        $w = Get-Window (Get-PreviewWindow)
        $out.Tree = (@($names) -join ',')
        $plog = Get-PreviewProbeLog $ws
        $out.ProbeRedacted = ($plog -match [regex]::Escape('dispatch unlock (redacted)'))
        $out.ProbeHasPlaintext = ($plog.IndexOf($Password, [StringComparison]::Ordinal) -ge 0)
        $iniText = [IO.File]::ReadAllText((Join-Path $ws 'SmartZip.ini'), [Text.Encoding]::UTF8)
        $out.IniHasPlaintext = ($iniText.IndexOf($Password, [StringComparison]::Ordinal) -ge 0)
        Save-WindowShot (Get-PreviewWindow) 'c31-unlock-done' | Out-Null
        $out.Ok = $out.AutoDialog -and $out.UnlockVisible -and $out.UnlockDialog -and ($out.Tree -match 'locked\.txt') -and ($null -ne $tag) -and $out.CopyOk -and $out.ProbeRedacted -and (-not $out.ProbeHasPlaintext) -and (-not $out.IniHasPlaintext)
    } catch { $out.Note = $_.Exception.Message; Log ('case ' + $name + ' ERROR ' + $_.Exception.Message) }
    finally { $out.Ms = [int]$sw.ElapsedMilliseconds; Save-Result (Save-CaseArtifacts $name $ws) $out; Add-Row $out; Stop-All }
}

function Case-ZipCryptLargeVaultHit($fx) {
    $name = 'zipcrypto-large-vault-hit'; $sw = [Diagnostics.Stopwatch]::StartNew(); Log ('case ' + $name + ' start')
    Close-ShellWindows; Stop-All; $ws = New-Workspace $name; Write-Ini31 $ws 'outeronly' 'light' 1
    $sample = Join-Path $ws '01557100.zKiQp'; Copy-Item $fx.zipCryptSample $sample -Force
    $out = [pscustomobject]@{ Case = $name; Ok = $false; DialogSeen = $false; Tree = ''; Embedded = ''; TagName = ''; CopyOk = $false; CopiedName = ''; Clipboard = ''; ProbeVerifyMatch = $false; ProbeVerifyUnknown = $false; ProbeHasPlaintext = $true; Ms = -1; Note = '' }
    try {
        $h = Start-Preview $sample ''
        $tag = Wait-FoundPassword $Password 25
        if ($tag) { $out.TagName = $tag.Name }
        $names = Wait-TreeContains 'RJ01557105\.KQ' 20
        $embedded = Wait-EmbeddedSettled 30
        $w = Get-Window (Get-PreviewWindow)
        $dlg = Find-DialogByTitle 'SmartZip - 输入压缩包密码' 0
        $out.DialogSeen = ($dlg -ne $null)
        if ($dlg) { Click-Button $dlg '取消' | Out-Null }
        $out.Tree = (@(Get-TreeNames $w) -join ',')
        $out.Embedded = $embedded
        $copy = Test-CopyPasswordTag $Password 'c34-zipcrypto-copy'
        $out.CopyOk = $copy.Ok; $out.CopiedName = $copy.CopiedName; $out.Clipboard = $copy.Clipboard
        Start-Sleep -Milliseconds 400
        $w = Get-Window (Get-PreviewWindow)
        $out.Tree = (@(Get-TreeNames $w) -join ',')
        $plog = Get-PreviewProbeLog $ws
        $out.ProbeVerifyMatch = ($plog -match 'password verify #\d+ match')
        $out.ProbeVerifyUnknown = ($plog -match 'password verify #\d+ unknown')
        $out.ProbeHasPlaintext = ($plog.IndexOf($Password, [StringComparison]::Ordinal) -ge 0)
        Save-WindowShot (Get-PreviewWindow) 'c34-zipcrypto-large-done' | Out-Null
        $out.Ok = ($null -ne $tag) -and (-not $out.DialogSeen) -and ($out.Tree -match 'RJ01557105\.KQ') -and (Test-ProbeSettled $out.Embedded) -and $out.CopyOk -and ($out.Clipboard -eq $Password) -and ($out.CopiedName -match '已复制') -and $out.ProbeVerifyMatch -and (-not $out.ProbeVerifyUnknown) -and (-not $out.ProbeHasPlaintext)
        if (!$out.Ok) { $out.Note = ('dialog=' + $out.DialogSeen + ' tag=' + $out.TagName + ' tree=' + $out.Tree + ' copy=' + $out.CopyOk + ' clip=' + $out.Clipboard + ' match=' + $out.ProbeVerifyMatch + ' unknown=' + $out.ProbeVerifyUnknown) }
    } catch { $out.Note = $_.Exception.Message; Log ('case ' + $name + ' ERROR ' + $_.Exception.Message) }
    finally { $out.Ms = [int]$sw.ElapsedMilliseconds; Save-Result (Save-CaseArtifacts $name $ws) $out; Add-Row $out; Stop-All }
}

function Case-LargeEntryVaultHit($fx, [string]$name, [string]$fixture, [string]$entryPattern, [string]$shot) {
    $sw = [Diagnostics.Stopwatch]::StartNew(); Log ('case ' + $name + ' start')
    Close-ShellWindows; Stop-All; $ws = New-Workspace $name; Write-Ini31 $ws 'outeronly' 'light' 1
    $sample = Join-Path $ws ([IO.Path]::GetFileName($fixture)); Copy-Item $fixture $sample -Force
    $out = [pscustomobject]@{ Case = $name; Ok = $false; DialogSeen = $false; Tree = ''; Embedded = ''; TagName = ''; CopyOk = $false; CopiedName = ''; Clipboard = ''; VerifyFirstNo = $false; ProbeVerifyMatch = $false; ProbeVerifyUnknown = $false; ProbeHasPlaintext = $true; Ms = -1; Note = '' }
    try {
        $h = Start-Preview $sample ''
        $tag = Wait-FoundPassword $Password 25
        if ($tag) { $out.TagName = $tag.Name }
        $names = Wait-TreeContains $entryPattern 20
        $embedded = Wait-EmbeddedSettled 30
        $w = Get-Window (Get-PreviewWindow)
        $dlg = Find-DialogByTitle 'SmartZip - 输入压缩包密码' 0
        $out.DialogSeen = ($dlg -ne $null)
        if ($dlg) { Click-Button $dlg '取消' | Out-Null }
        $out.Embedded = $embedded
        $copy = Test-CopyPasswordTag $Password ($shot + '-copy')
        $out.CopyOk = $copy.Ok; $out.CopiedName = $copy.CopiedName; $out.Clipboard = $copy.Clipboard
        Start-Sleep -Milliseconds 400
        $w = Get-Window (Get-PreviewWindow)
        $out.Tree = (@(Get-TreeNames $w) -join ',')
        $plog = Get-PreviewProbeLog $ws
        $out.VerifyFirstNo = ($plog -match 'password verify #1 no')
        $out.ProbeVerifyMatch = ($plog -match 'password verify #\d+ match')
        $out.ProbeVerifyUnknown = ($plog -match 'password verify #\d+ unknown')
        $out.ProbeHasPlaintext = ($plog.IndexOf($Password, [StringComparison]::Ordinal) -ge 0)
        Save-WindowShot (Get-PreviewWindow) ($shot + '-done') | Out-Null
        $out.Ok = ($null -ne $tag) -and (-not $out.DialogSeen) -and ($out.Tree -match $entryPattern) -and (Test-ProbeSettled $out.Embedded) -and $out.CopyOk -and ($out.Clipboard -eq $Password) -and ($out.CopiedName -match '已复制') -and $out.VerifyFirstNo -and $out.ProbeVerifyMatch -and (-not $out.ProbeVerifyUnknown) -and (-not $out.ProbeHasPlaintext)
        if (!$out.Ok) { $out.Note = ('dialog=' + $out.DialogSeen + ' tag=' + $out.TagName + ' tree=' + $out.Tree + ' copy=' + $out.CopyOk + ' firstNo=' + $out.VerifyFirstNo + ' match=' + $out.ProbeVerifyMatch + ' unknown=' + $out.ProbeVerifyUnknown) }
    } catch { $out.Note = $_.Exception.Message; Log ('case ' + $name + ' ERROR ' + $_.Exception.Message) }
    finally { $out.Ms = [int]$sw.ElapsedMilliseconds; Save-Result (Save-CaseArtifacts $name $ws) $out; Add-Row $out; Stop-All }
}

function Case-UnknownBudgetPrompt($fx) {
    $name = 'unknown-budget-prompt'; $sw = [Diagnostics.Stopwatch]::StartNew(); Log ('case ' + $name + ' start')
    Close-ShellWindows; Stop-All; $ws = New-Workspace $name; Write-Ini31 $ws 'miss' 'light' 1
    $sample = Join-Path $ws 'seven-large-stored.7z'; Copy-Item $fx.sevenLargeStored $sample -Force
    $out = [pscustomobject]@{ Case = $name; Ok = $false; DialogSeen = $false; PromptText = ''; VerifyUnknown = $false; VerifyMatch = $false; MissText = $false; TagHidden = $false; Ms = -1; Note = '' }
    try {
        $env:SMARTZIP_PREVIEW_PASSWORD_TOTAL_MS = '100'
        $h = Start-Preview $sample ''
        $dialog = Find-DialogByTitle 'SmartZip - 输入压缩包密码' 25
        if (!$dialog) { throw 'manual prompt did not appear after unknown candidates exhausted budget' }
        $out.DialogSeen = $true
        $out.PromptText = Get-PasswordStatus
        Save-WindowShot (Dialog-WindowHandle 'SmartZip - 输入压缩包密码') 'c36-unknown-budget-dialog' | Out-Null
        Click-Button $dialog '取消' | Out-Null
        Start-Sleep -Milliseconds 800
        $w = Get-Window (Get-PreviewWindow)
        $plog = Get-PreviewProbeLog $ws
        $out.VerifyUnknown = ($plog -match 'password verify #\d+ unknown')
        $out.VerifyMatch = ($plog -match 'password verify #\d+ match')
        $out.MissText = ($plog -match '密码库未确认（已试 \d+ 条，其中 \d+ 条大条目无法快速校验）')
        $tag = Get-FoundPasswordState $w
        $out.TagHidden = ($null -eq $tag) -or $tag.Offscreen
        Save-WindowShot (Get-PreviewWindow) 'c36-unknown-budget-done' | Out-Null
        $out.Ok = $out.DialogSeen -and ($out.PromptText -match '未确认') -and ($out.PromptText -match '无法快速校验') -and $out.VerifyUnknown -and (-not $out.VerifyMatch) -and $out.MissText -and $out.TagHidden
        if (!$out.Ok) { $out.Note = ('prompt=' + $out.PromptText + ' unknown=' + $out.VerifyUnknown + ' match=' + $out.VerifyMatch + ' missText=' + $out.MissText) }
    } catch { $out.Note = $_.Exception.Message; Log ('case ' + $name + ' ERROR ' + $_.Exception.Message) }
    finally { $out.Ms = [int]$sw.ElapsedMilliseconds; Remove-Item Env:SMARTZIP_PREVIEW_PASSWORD_TOTAL_MS -ErrorAction SilentlyContinue; Save-Result (Save-CaseArtifacts $name $ws) $out; Add-Row $out; Stop-All }
}

function Case-LargeManualWrongRejected($fx) {
    $name = 'manual-wrong-large-stored-rejected'; $sw = [Diagnostics.Stopwatch]::StartNew(); Log ('case ' + $name + ' start')
    Close-ShellWindows; Stop-All; $ws = New-Workspace $name; Write-Ini31 $ws 'none' 'light' 1
    $sample = Join-Path $ws 'seven-large-stored.7z'; Copy-Item $fx.sevenLargeStored $sample -Force
    $wrong = 'WrongManual99!'
    $out = [pscustomobject]@{ Case = $name; Ok = $false; FirstDialog = $false; WrongRejected = $false; TagHiddenAfterWrong = $false; SecondDialog = $false; TagName = ''; Tree = ''; CopyOk = $false; ProbeHasPlaintext = $true; Ms = -1; Note = '' }
    try {
        $h = Start-Preview $sample ''
        $dialog = Find-DialogByTitle 'SmartZip - 输入压缩包密码' 25
        if (!$dialog) { throw 'first manual password dialog did not appear' }
        $out.FirstDialog = $true
        Set-DialogPassword $dialog $wrong
        Start-Sleep -Milliseconds 150
        Click-Button $dialog '确定' | Out-Null
        Start-Sleep -Milliseconds 600
        $w = Get-Window (Get-PreviewWindow)
        $tag1 = Get-FoundPasswordState $w
        $out.TagHiddenAfterWrong = ($null -eq $tag1) -or $tag1.Offscreen
        $dialog2 = Find-DialogByTitle 'SmartZip - 输入压缩包密码' 25
        if (!$dialog2) { throw 'wrong manual password on large stored 7z was not rejected (dialog did not reappear)' }
        $out.WrongRejected = $true
        $out.SecondDialog = $true
        Save-WindowShot (Dialog-WindowHandle 'SmartZip - 输入压缩包密码') 'c37-manual-wrong-retry-dialog' | Out-Null
        Set-DialogPassword $dialog2 $Password
        Start-Sleep -Milliseconds 150
        Click-Button $dialog2 '确定' | Out-Null
        $tag = Wait-FoundPassword $Password 20
        if ($tag) { $out.TagName = $tag.Name }
        $names = Wait-TreeContains 'bigfile\.bin' 20
        $embedded = Wait-EmbeddedSettled 30
        $copy = Test-CopyPasswordTag $Password 'c37-manual-wrong-copy'
        $out.CopyOk = $copy.Ok
        Start-Sleep -Milliseconds 400
        $w = Get-Window (Get-PreviewWindow)
        $out.Tree = (@(Get-TreeNames $w) -join ',')
        $plog = Get-PreviewProbeLog $ws
        $out.ProbeHasPlaintext = ($plog.IndexOf($Password, [StringComparison]::Ordinal) -ge 0) -or ($plog.IndexOf($wrong, [StringComparison]::Ordinal) -ge 0)
        Save-WindowShot (Get-PreviewWindow) 'c37-manual-wrong-done' | Out-Null
        $out.Ok = $out.FirstDialog -and $out.TagHiddenAfterWrong -and $out.WrongRejected -and ($null -ne $tag) -and ($out.Tree -match 'bigfile\.bin') -and $out.CopyOk -and (-not $out.ProbeHasPlaintext)
    } catch { $out.Note = $_.Exception.Message; Log ('case ' + $name + ' ERROR ' + $_.Exception.Message) }
    finally { $out.Ms = [int]$sw.ElapsedMilliseconds; Save-Result (Save-CaseArtifacts $name $ws) $out; Add-Row $out; Stop-All }
}

function Case-UnityCarrier($fx, [string]$name, [string]$fixture) {
    $sw = [Diagnostics.Stopwatch]::StartNew(); Log ('case ' + $name + ' start')
    Close-ShellWindows; Stop-All; $ws = New-Workspace $name; Write-Ini31 $ws 'hit' 'light' 1
    $out = [pscustomobject]@{ Case = $name; Ok = $false; Embedded = ''; Tree = ''; DialogSeen = $false; Steps = -1; InnerSteps = -1; TempDirsAfterClose = -1; Ms = -1; Note = '' }
    try {
        $sample = Join-Path $ws ([IO.Path]::GetFileName($fixture))
        Copy-Item $fixture $sample -Force
        $h = Start-Preview $sample ''
        $null = Wait-TreeContains 'resources\.assets' 90
        $embedded = Wait-EmbeddedSettled 90
        Start-Sleep -Milliseconds 600
        $w = Get-Window (Get-PreviewWindow)
        $dlg = Find-DialogByTitle 'SmartZip - 输入压缩包密码' 0
        $out.DialogSeen = ($dlg -ne $null)
        if ($dlg) { Click-Button $dlg '取消' | Out-Null }
        $out.Tree = (@(Get-TreeNames $w) -join ',')
        $out.Embedded = $embedded
        $plog = Get-PreviewProbeLog $ws
        $out.Steps = ([regex]::Matches($plog, 'step begin ')).Count
        $out.InnerSteps = ([regex]::Matches($plog, 'step begin (?:globalgamemanagers|resources|sharedassets0|UnityPlayer|mono|baselib|data\.pak|level1\.dat|level2\.bin|level3\.bin|boot\.config|game\.so|resources\.resource|default\.resS)')).Count
        Close-PreviewWindow; Start-Sleep -Milliseconds 800
        $out.TempDirsAfterClose = @(Get-TempNestedDirs $ws).Count
        $out.Ok = ($embedded -match '已检查 1 个候选，发现 1 个内藏压缩包') -and
            ($embedded -notmatch '未完成检查|其余 |无法读取|候选未检查|超过单次检查上限') -and
            ($out.Tree -match 'resources\.assets') -and (-not $out.DialogSeen) -and
            ($out.Steps -eq 1) -and ($out.InnerSteps -eq 0) -and ($out.TempDirsAfterClose -eq 0)
        if (!$out.Ok) { $out.Note = ('tree=' + $out.Tree + ' embedded=' + $out.Embedded + ' steps=' + $out.Steps + ' inner=' + $out.InnerSteps + ' tempAfter=' + $out.TempDirsAfterClose) }
    } catch { $out.Note = $_.Exception.Message; Log ('case ' + $name + ' ERROR ' + $_.Exception.Message) }
    finally { $out.Ms = [int]$sw.ElapsedMilliseconds; Save-Result (Save-CaseArtifacts $name $ws) $out; Add-Row $out; Stop-All }
}

function Case-EmbeddedBudgetWording($fx) {
    $name = 'embedded-budget-wording'; $sw = [Diagnostics.Stopwatch]::StartNew(); Log ('case ' + $name + ' start')
    Close-ShellWindows; Stop-All; $ws = New-Workspace $name; Write-Ini31 $ws 'none' 'light' 1 'previewMaxEmbeddedProbes=2'
    $out = [pscustomobject]@{ Case = $name; Ok = $false; Embedded = ''; Tree = ''; TempDirsAfterClose = -1; Ms = -1; Note = '' }
    try {
        $sample = Join-Path $ws 'budget-outer.zip'; Copy-Item $fx.budgetOuter $sample -Force
        $h = Start-Preview $sample ''
        $null = Wait-TreeContains 'clip15\.mp4' 60
        $embedded = Wait-EmbeddedSettled 90
        Start-Sleep -Milliseconds 500
        $w = Get-Window (Get-PreviewWindow)
        $out.Tree = (@(Get-TreeNames $w) -join ',')
        $out.Embedded = $embedded
        Close-PreviewWindow; Start-Sleep -Milliseconds 800
        $out.TempDirsAfterClose = @(Get-TempNestedDirs $ws).Count
        $out.Ok = ($embedded -match '已检查 2 个候选，未发现内藏压缩包') -and
            ($embedded -match '13 个候选未检查：受单次检查上限限制 13') -and
            ($embedded -match '未检查对象示例（共 13 个，仅列前 3 个）：') -and
            ($embedded -match 'clip03\.mp4') -and
            ($embedded -notmatch '未完成检查|其余 |另有 |超过单次检查上限|无法读取') -and
            ($out.Tree -match 'clip01\.mp4') -and ($out.TempDirsAfterClose -eq 0)
        if (!$out.Ok) { $out.Note = ('embedded=' + $out.Embedded + ' tree=' + $out.Tree + ' tempAfter=' + $out.TempDirsAfterClose) }
    } catch { $out.Note = $_.Exception.Message; Log ('case ' + $name + ' ERROR ' + $_.Exception.Message) }
    finally { $out.Ms = [int]$sw.ElapsedMilliseconds; Save-Result (Save-CaseArtifacts $name $ws) $out; Add-Row $out; Stop-All }
}

function Case-EmbeddedTimeoutReason($fx) {
    $name = 'embedded-timeout-reason'; $sw = [Diagnostics.Stopwatch]::StartNew(); Log ('case ' + $name + ' start')
    Close-ShellWindows; Stop-All; $ws = New-Workspace $name; Write-Ini31 $ws 'none' 'light' 1
    $out = [pscustomobject]@{ Case = $name; Ok = $false; Embedded = ''; TempDirsAfterClose = -1; Ms = -1; Note = '' }
    try {
        $sample = Join-Path $ws 'timeout-outer.zip'; Copy-Item $fx.timeoutOuter $sample -Force
        $env:SMARTZIP_PREVIEW_PROBE_TIMEOUT_MS = '1'
        $h = Start-Preview $sample ''
        $embedded = Wait-EmbeddedSettled 60
        Start-Sleep -Milliseconds 400
        $out.Embedded = $embedded
        Close-PreviewWindow; Start-Sleep -Milliseconds 800
        $out.TempDirsAfterClose = @(Get-TempNestedDirs $ws).Count
        $out.Ok = ($embedded -match '1 个候选未检查：解出超时 1') -and
            ($embedded -match 'movie\.mp4') -and ($embedded -match '（解出超时）') -and
            ($embedded -notmatch '无法读取|未完成检查|其余 ') -and
            ($out.TempDirsAfterClose -eq 0)
        if (!$out.Ok) { $out.Note = ('embedded=' + $out.Embedded + ' tempAfter=' + $out.TempDirsAfterClose) }
    } catch { $out.Note = $_.Exception.Message; Log ('case ' + $name + ' ERROR ' + $_.Exception.Message) }
    finally { Remove-Item Env:SMARTZIP_PREVIEW_PROBE_TIMEOUT_MS -ErrorAction SilentlyContinue; $out.Ms = [int]$sw.ElapsedMilliseconds; Save-Result (Save-CaseArtifacts $name $ws) $out; Add-Row $out; Stop-All }
}

try {
    Log ('start c32 bin=' + $BinDir + ' user=' + $env:USERNAME + ' session=' + (Get-Process -Id $PID).SessionId)
    Close-ShellWindows
    $fx = New-Fixtures31
    Case-OuterAuto $fx
    Case-ZipCryptLargeVaultHit $fx
    Case-LargeEntryVaultHit $fx 'seven-compressed-large-vault-hit' $fx.sevenLargeCompressed 'bigfile\.bin' 'c35-seven-compressed'
    Case-LargeEntryVaultHit $fx 'seven-stored-large-vault-hit' $fx.sevenLargeStored 'bigfile\.bin' 'c35-seven-stored'
    Case-LargeEntryVaultHit $fx 'rar5-large-vault-hit' $fx.rar5Large 'RJ01557100\.KQ' 'c35-rar5'
    Case-UnknownBudgetPrompt $fx
    Case-LargeManualWrongRejected $fx
    Case-NestedAutoProbe $fx
    Case-MissManual $fx
    Case-InnerManualExplicit $fx
    Case-BigInner $fx
    Case-Plain $fx
    Case-EmbeddedAutoProbe $fx
    Case-UnityCarrier $fx 'unity-disguised-7z-filter' $fx.unityDisguised
    Case-UnityCarrier $fx 'unity-disguised-rar5-filter' $fx.unityDisguisedRar5
    Case-EmbeddedBudgetWording $fx
    Case-EmbeddedTimeoutReason $fx
    Case-UnlockButtonRedaction $fx
    Case-CancelTrying $fx
    Case-Selection $fx 'select-light' 'light' 'c31-select-light'
    Case-Selection $fx 'select-dark' 'dark' 'c31-select-dark'
    Case-SingleSelectExtract $fx
    Case-CheckboxAll $fx
    Case-InnerSubitem $fx
    Case-InnerReadingButton $fx
    $script:rows | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath (Join-Path $OutDir 'summary.json') -Encoding UTF8
    $script:rows | ForEach-Object { '{0}|ok={1}|ms={2}|{3}' -f $_.Case, $_.Ok, $_.Ms, $_.Note } | Set-Content -LiteralPath (Join-Path $OutDir 'summary.tsv') -Encoding UTF8
    Log ('done rows=' + $script:rows.Count)
} catch {
    Log ('FATAL ' + $_.Exception.Message + ' | ' + $_.ScriptStackTrace)
} finally {
    Stop-All
    Set-Content -LiteralPath (Join-Path $OutDir 'done.txt') -Value 'done' -Encoding ASCII
}
