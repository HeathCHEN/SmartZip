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
        if ($t -match '已检查 \d+ 个候选|本次没有实际检查内藏候选|已按后缀规则展开|只读预览') { return $t }
        Start-Sleep -Milliseconds 100
    } while ((Get-Date) -lt $until)
    return (Get-EmbeddedStatus)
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
    # 清掉中间层夹具，避免和预览预计输出同名冲突（保留外层夹具）
    foreach ($mid in @('level1.zip', 'level2.7z', 'level3.zip', 'inner-secret.zip', 'inner-plain.zip')) {
        $p = Join-Path $fx $mid
        if (Test-Path -LiteralPath $p) { Remove-Item -LiteralPath $p -Force }
    }
    try { Remove-Item $src -Recurse -Force } catch { }
    $drive = Get-PSDrive C
    Log ('fixtures32 ready: outerAes=' + (Test-Path $outerAes) + ' nested=' + (Test-Path $nested) + ' innerMiss=' + (Test-Path $innerMiss) + ' big=' + (Test-Path $bigZip) + ' bigInnerUnpacked=' + $innerLen + ' plain=' + (Test-Path $plainZip) + ' plainNested=' + (Test-Path $plainNested) + ' embeddedHidden=' + (Test-Path $embeddedHidden) + ' locked7z=' + (Test-Path $locked7z) + ' zipCryptSample=' + (Test-Path $zipCryptSample) + ' sevenC=' + (Get-Item $sevenLargeCompressed).Length + ' sevenS=' + (Get-Item $sevenLargeStored).Length + ' rar5=' + (Get-Item $rar5Large).Length + ' CfreeMB=' + [int]($drive.Free / 1MB))
    return @{ outerAes = $outerAes; nested = $nested; innerMiss = $innerMiss; bigZip = $bigZip; plain = $plainZip; plainNested = $plainNested; embeddedHidden = $embeddedHidden; locked7z = $locked7z; zipCryptSample = $zipCryptSample; sevenLargeCompressed = $sevenLargeCompressed; sevenLargeStored = $sevenLargeStored; rar5Large = $rar5Large }
}

# ---------- c31 cases ----------
function Case-OuterAuto($fx) {
    $name = 'outer-auto'; $sw = [Diagnostics.Stopwatch]::StartNew(); Log ('case ' + $name + ' start')
    Close-ShellWindows; Stop-All; $ws = New-Workspace $name; Write-Ini31 $ws 'hit' 'light' 1
    $iniPath = Join-Path $ws 'SmartZip.ini'
    $out = [pscustomobject]@{ Case = $name; Ok = $false; Trying = ''; Tree = ''; SourceText = ''; NoChoiceUI = $false; UnlockVisible = $false; InputVisible = $false; DialogSeen = $false; Embedded = ''; PasswordTag = ''; TagRightSide = $false; CopyOk = $false; CopiedName = ''; Clipboard = ''; ProbeHasPlaintext = $true; IniPasswordCount = -1; Ms = -1; Note = '' }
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
        $out.Ok = ($trying -match '第 \d+/4 条') -and ($out.Tree -match '报告\.txt') -and (-not $out.DialogSeen) -and $out.NoChoiceUI -and (-not $out.UnlockVisible) -and (-not $out.InputVisible) -and ($out.SourceText -match '密码来自密码库') -and ($null -ne $tagState) -and ($out.PasswordTag -match '密码') -and $out.TagRightSide -and $out.CopyOk -and ($out.Clipboard -eq $Password) -and ($out.CopiedName -match '已复制') -and (-not $out.ProbeHasPlaintext) -and ($out.IniPasswordCount -eq 1)
        if (!$out.Ok) { $out.Note = ('inputVisible=' + $out.InputVisible + ' tag=' + $out.PasswordTag + ' right=' + $out.TagRightSide + ' copy=' + $out.CopyOk + ' clip=' + $out.Clipboard + ' copiedName=' + $out.CopiedName + ' probePlain=' + $out.ProbeHasPlaintext + ' iniCount=' + $out.IniPasswordCount) }
    } catch { $out.Note = $_.Exception.Message; Log ('case ' + $name + ' ERROR ' + $_.Exception.Message) }
    finally { $out.Ms = [int]$sw.ElapsedMilliseconds; Save-Result (Save-CaseArtifacts $name $ws) $out; Add-Row $out; Stop-All }
}

function Case-NestedConverged($fx) {
    $name = 'nested-converged'; $sw = [Diagnostics.Stopwatch]::StartNew(); Log ('case ' + $name + ' start')
    Close-ShellWindows; Stop-All; $ws = New-Workspace $name; Write-Ini31 $ws 'hit' 'light' 1
    $out = [pscustomobject]@{ Case = $name; Ok = $false; TreeOpen = ''; TreeL1 = ''; TreeL2 = ''; TreeL3 = ''; DialogOpen = $false; DialogInner = $false; DialogLevel3 = $false; InnerLogOpen = -1; InnerLogLibrary = -1; InnerLogL1 = -1; InnerLogL2 = -1; Embedded = ''; TagOuter = ''; CopyOuterOk = $false; TagInner = ''; CopyInnerOk = $false; TempDirsOpen = -1; Ms = -1; Note = '' }
    try {
        $h = Start-Preview $fx.nested ''
        $names = Wait-TreeContains 'level1\.zip' 45
        $embedded = Wait-EmbeddedSettled 60
        Start-Sleep -Milliseconds 2500
        $w = Get-Window (Get-PreviewWindow)
        $dlgOpen = Find-DialogByTitle 'SmartZip - 输入压缩包密码' 0
        if ($dlgOpen) { $out.DialogOpen = $true; Click-Button $dlgOpen '取消' | Out-Null }
        $out.TreeOpen = (@(Get-TreeNames $w) -join ',')
        $out.Embedded = $embedded
        $out.TempDirsOpen = @(Get-TempNestedDirs $ws).Count
        $plogOpen = Get-PreviewProbeLog $ws
        $out.InnerLogOpen = ([regex]::Matches($plogOpen, 'inner password')).Count
        $tagOuter = Wait-FoundPassword $Password 15
        $out.TagOuter = if ($tagOuter) { $tagOuter.Name } else { '' }
        $copyOuter = Test-CopyPasswordTag $Password 'c31-nested-outer-copy'
        $out.CopyOuterOk = $copyOuter.Ok

        # 显式点「预览内层」只展开第一层，并复用本次已确认的外层密码
        $w = Get-Window (Get-PreviewWindow)
        if (!(Select-TreeItem $w 'level1.zip')) { throw ('level1.zip not selectable; tree=' + $out.TreeOpen) }
        if (!(Click-ButtonNamed $w '预览内层')) { throw '预览内层 button not found for level1' }
        $null = Wait-TreeContains 'level2\.7z' 60
        $out.TreeL1 = (@(Get-TreeNames (Get-Window (Get-PreviewWindow))) -join ',')

        # 第二层使用内层独立密码：不会自动枚举密码库，必须由用户显式输入（即使密码库里有该密码）
        $w = Get-Window (Get-PreviewWindow)
        if (!(Select-TreeItem $w 'level2.7z')) { throw ('level2.7z not selectable; tree=' + $out.TreeL1) }
        if (!(Click-ButtonNamed $w '预览内层')) { throw '预览内层 button not found for level2' }
        $dialog = Find-DialogByTitle 'SmartZip - 输入压缩包密码' 20
        if (!$dialog) { throw 'explicit inner preview did not prompt for level2 password' }
        $out.DialogInner = $true
        Save-WindowShot (Dialog-WindowHandle 'SmartZip - 输入压缩包密码') 'c31-nested-inner-dialog' | Out-Null
        Set-DialogPassword $dialog $InnerPassword
        Start-Sleep -Milliseconds 150
        Click-Button $dialog '确定' | Out-Null
        $null = Wait-TreeContains 'level3\.zip' 60
        $out.TreeL2 = (@(Get-TreeNames (Get-Window (Get-PreviewWindow))) -join ',')
        $tagInner = Wait-FoundPassword $InnerPassword 20
        $out.TagInner = if ($tagInner) { $tagInner.Name } else { '' }
        $copyInner = Test-CopyPasswordTag $InnerPassword 'c31-nested-inner-copy'
        $out.CopyInnerOk = $copyInner.Ok

        # 第三层复用刚验证过的内层密码，不再弹框
        $w = Get-Window (Get-PreviewWindow)
        if (!(Select-TreeItem $w 'level3.zip')) { throw ('level3.zip not selectable; tree=' + $out.TreeL2) }
        if (!(Click-ButtonNamed $w '预览内层')) { throw '预览内层 button not found for level3' }
        $null = Wait-TreeContains 'final\.txt' 60
        Start-Sleep -Milliseconds 500
        $w = Get-Window (Get-PreviewWindow)
        $out.TreeL3 = (@(Get-TreeNames $w) -join ',')
        $dlgAfter = Find-DialogByTitle 'SmartZip - 输入压缩包密码' 0
        if ($dlgAfter) { $out.DialogLevel3 = $true; Click-Button $dlgAfter '取消' | Out-Null }
        $plog = Get-PreviewProbeLog $ws
        $out.InnerLogLibrary = ([regex]::Matches($plog, 'inner password try #\d+/\d+ source=library')).Count
        $out.InnerLogL1 = ([regex]::Matches($plog, 'inner password try #\d+/\d+ source=previous target=level1\.zip')).Count
        $out.InnerLogL2 = ([regex]::Matches($plog, 'inner password try #\d+/\d+ source=previous target=level2\.7z')).Count
        Save-WindowShot (Get-PreviewWindow) 'c31-nested-done' | Out-Null
        $out.Ok = ($out.InnerLogOpen -eq 0) -and (-not $out.DialogOpen) -and ($out.Embedded -match '本次没有实际检查内藏候选') -and ($out.TempDirsOpen -eq 0) -and ($out.TreeOpen -match 'level1\.zip') -and ($out.TreeOpen -notmatch 'level2\.7z|final\.txt') -and ($null -ne $tagOuter) -and $out.CopyOuterOk -and ($out.TreeL1 -match 'level2\.7z') -and $out.DialogInner -and ($out.TreeL2 -match 'level3\.zip') -and ($null -ne $tagInner) -and $out.CopyInnerOk -and ($out.TreeL3 -match 'final\.txt') -and (-not $out.DialogLevel3) -and ($out.InnerLogLibrary -eq 0) -and ($out.InnerLogL1 -ge 1) -and ($out.InnerLogL2 -ge 1)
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
        $out.Ok = ($out.InnerLogBefore -eq 0) -and (-not $out.BackgroundDialog) -and ($out.TempDirsOpen -eq 0) -and ($out.TreeOpen -match 'inner-secret\.zip') -and ($out.TreeOpen -notmatch '内层答案\.txt') -and ($out.Embedded -match '本次没有实际检查内藏候选') -and ($null -ne $tagOuter) -and ($out.Tree -match '内层答案\.txt') -and $out.DialogSeen -and $out.ProbeInnerMiss -and $out.ProbeManual -and ($out.InnerLogLibrary -eq 0) -and ($null -ne $tagInner) -and $out.CopyInnerOk -and (Test-Contains $out.TagInner $InnerPassword) -and $out.NoChoiceUI -and (-not $out.UnlockVisible) -and (-not $out.InputVisible)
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
        $out.Ok = ($out.Tree -match 'alpha\.txt') -and (-not $out.DialogSeen) -and $out.NoChoiceUI -and (-not $out.UnlockVisible) -and (($out.PasswordStatus -eq '') -or ($out.PasswordStatus -notmatch '密码库|输入密码|尝试')) -and ($out.Embedded -match '本次没有实际检查内藏候选') -and $out.TagHidden -and ($out.SearchVisible -match 'alpha\.txt') -and ($out.SearchVisible -notmatch 'beta\.txt')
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
    $out = [pscustomobject]@{ Case = $name; Ok = $false; DialogSeen = $false; TreeOpen = ''; TempDirsOpen = -1; Embedded = ''; BtnName = ''; BtnEnabled = $false; Extracted = $false; Ms = -1; Note = '' }
    try {
        $h = Start-Preview $sample ''
        $null = Wait-TreeContains 'inner-plain\.zip' 30
        $embedded = Wait-EmbeddedSettled 60
        Start-Sleep -Milliseconds 2200
        $w = Get-Window (Get-PreviewWindow)
        $dlg = Find-DialogByTitle 'SmartZip - 输入压缩包密码' 0
        $out.DialogSeen = ($dlg -ne $null)
        if ($dlg) { Click-Button $dlg '取消' | Out-Null }
        $out.TreeOpen = (@(Get-TreeNames $w) -join ',')
        $out.TempDirsOpen = @(Get-TempNestedDirs $ws).Count
        $out.Embedded = $embedded
        Save-WindowShot (Get-PreviewWindow) 'c32-inner-subitem-open' | Out-Null
        if (!(Select-TreeItem $w 'inner-plain.zip')) { throw ('inner-plain.zip not selectable; tree=' + $out.TreeOpen) }
        if (!(Click-ButtonNamed $w '预览内层')) { throw '预览内层 button not found for inner-plain.zip' }
        $null = Wait-TreeContains 'inner-final\.txt' 45
        $w = Get-Window (Get-PreviewWindow)
        if (!(Select-TreeItem $w 'inner-final.txt')) { throw 'inner-final.txt not selectable' }
        Start-Sleep -Milliseconds 450
        $w = Get-Window (Get-PreviewWindow)
        $btn = Get-ButtonByPrefix $w '解压选中'
        if (!$btn) { throw '解压选中 not found for inner subitem' }
        $out.BtnName = $btn.Name; $out.BtnEnabled = [bool]$btn.Enabled
        $btn.Element.GetCurrentPattern($invoke).Invoke()
        $out.Extracted = Wait-FileReady (Join-Path $ws 'inner-final.txt') 30
        Start-Sleep -Milliseconds 400
        Save-WindowShot (Get-PreviewWindow) 'c32-inner-subitem-done' | Out-Null
        $noAutoNested = ($out.TreeOpen -match 'inner-plain\.zip') -and ($out.TreeOpen -notmatch 'inner-final\.txt') -and ($out.TempDirsOpen -eq 0) -and ($out.Embedded -match '本次没有实际检查内藏候选')
        $out.Ok = $noAutoNested -and (-not $out.DialogSeen) -and ($out.BtnName -eq '解压选中 (1)') -and $out.BtnEnabled -and $out.Extracted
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

function Case-EmbeddedNoProbe($fx) {
    $name = 'embedded-no-probe'; $sw = [Diagnostics.Stopwatch]::StartNew(); Log ('case ' + $name + ' start')
    Close-ShellWindows; Stop-All; $ws = New-Workspace $name; Write-Ini31 $ws 'hit' 'light' 1
    $sample = Join-Path $ws 'embedded-hidden.zip'; Copy-Item $fx.embeddedHidden $sample -Force
    $out = [pscustomobject]@{ Case = $name; Ok = $false; Tree = ''; DialogSeen = $false; Embedded = ''; TempDirs = -1; ProbeSteps = -1; ProbeInner = -1; TagHidden = $false; HiddenFileVisible = $false; Ms = -1; Note = '' }
    try {
        $h = Start-Preview $sample ''
        $null = Wait-TreeContains 'video\.mp4' 30
        $embedded = Wait-EmbeddedSettled 60
        Start-Sleep -Milliseconds 2500
        $w = Get-Window (Get-PreviewWindow)
        $dlg = Find-DialogByTitle 'SmartZip - 输入压缩包密码' 0
        $out.DialogSeen = ($dlg -ne $null)
        if ($dlg) { Click-Button $dlg '取消' | Out-Null }
        $names = @(Get-TreeNames $w)
        $out.Tree = (@($names) -join ',')
        $out.HiddenFileVisible = ((@($names) -join '|') -match 'hidden-secret')
        $out.Embedded = $embedded
        $out.TempDirs = @(Get-TempNestedDirs $ws).Count
        $plog = Get-PreviewProbeLog $ws
        $out.ProbeSteps = ([regex]::Matches($plog, 'step begin|start probe')).Count
        $out.ProbeInner = ([regex]::Matches($plog, 'inner password|embedded found|embedded scanning')).Count
        $tag = Get-FoundPasswordState $w
        $out.TagHidden = ($null -eq $tag) -or $tag.Offscreen
        Save-WindowShot (Get-PreviewWindow) 'c33-embedded-no-probe' | Out-Null
        $out.Ok = ($out.Tree -match 'video\.mp4') -and (-not $out.HiddenFileVisible) -and (-not $out.DialogSeen) -and ($out.Embedded -match '本次没有实际检查内藏候选') -and ($out.TempDirs -eq 0) -and ($out.ProbeSteps -eq 0) -and ($out.ProbeInner -eq 0) -and $out.TagHidden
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
        $out.Ok = ($null -ne $tag) -and (-not $out.DialogSeen) -and ($out.Tree -match 'RJ01557105\.KQ') -and ($out.Embedded -match '本次没有实际检查内藏候选') -and $out.CopyOk -and ($out.Clipboard -eq $Password) -and ($out.CopiedName -match '已复制') -and $out.ProbeVerifyMatch -and (-not $out.ProbeVerifyUnknown) -and (-not $out.ProbeHasPlaintext)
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
        $out.Ok = ($null -ne $tag) -and (-not $out.DialogSeen) -and ($out.Tree -match $entryPattern) -and ($out.Embedded -match '本次没有实际检查内藏候选') -and $out.CopyOk -and ($out.Clipboard -eq $Password) -and ($out.CopiedName -match '已复制') -and $out.VerifyFirstNo -and $out.ProbeVerifyMatch -and (-not $out.ProbeVerifyUnknown) -and (-not $out.ProbeHasPlaintext)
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
    Case-NestedConverged $fx
    Case-MissManual $fx
    Case-InnerManualExplicit $fx
    Case-BigInner $fx
    Case-Plain $fx
    Case-EmbeddedNoProbe $fx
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
