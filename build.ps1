# 默认打包并部署到 F:\系统软件\SmartZip；用 -NoDeploy 只打包不替换。
# -Deploy 保留兼容旧用法（现在默认就会部署）。
[CmdletBinding()]
param(
    # 仅用于 -Test 的隔离工作区副本；发布目录和压缩包始终使用
    # packaging\SmartZip-default.ini.template，与本参数无关。
    [string]$IniSource = '',
    # 留空则使用 tools\get-7zip-zstd.ps1 固定版本的 7-Zip ZS（含 zstd/brotli/lz4 等编解码器）
    [string]$SevenZipSource = '',
    [string]$Ahk2Exe = "$PSScriptRoot\tools\Ahk2Exe.exe",
    [string]$BaseExe = "$PSScriptRoot\tools\AutoHotkey64.exe",
    [string]$DeployDir = 'F:\系统软件\SmartZip',
    [switch]$Deploy,
    [switch]$NoDeploy,
    [switch]$NoZip,
    [switch]$KillRunning,
    [switch]$Test,
    [switch]$SkipTest,
    # 默认静默回归；需要观察窗口/运行界面用例时加 -Interactive。
    [switch]$Interactive
)

$ErrorActionPreference = 'Stop'
$repo = $PSScriptRoot
$releases = Join-Path $repo 'Releases'
$buildDir = Join-Path $repo 'build'

# 发布目录和压缩包里的 SmartZip.ini 固定为仓库合成模板（首次启动由程序补全），
# 不管 -IniSource 传什么；-IniSource 只允许用于 -Test 的隔离工作区副本。
$defaultIniTemplate = Join-Path $repo 'packaging\SmartZip-default.ini.template'
if (-not $IniSource) { $IniSource = $defaultIniTemplate }
$iniFull = if ([IO.Path]::IsPathRooted($IniSource)) { [IO.Path]::GetFullPath($IniSource) } else { [IO.Path]::GetFullPath((Join-Path $repo $IniSource)) }
$IniSource = $iniFull
$deployPrefix = [IO.Path]::GetFullPath($DeployDir).TrimEnd('\') + '\'
if ($IniSource.StartsWith($deployPrefix, [StringComparison]::OrdinalIgnoreCase)) {
    throw '拒绝把部署目录里的 SmartZip.ini（用户真实配置）复制到测试工作区；请用干净的 -IniSource 或留空走模板。'
}
if (-not (Test-Path $defaultIniTemplate)) { throw "缺少合成配置模板: $defaultIniTemplate" }

$source = Get-Content (Join-Path $repo 'SmartZip.ahk') -Raw
$mainVersion = [regex]::Match($source, 'MainVersion\s*:=\s*"([^"]+)"').Groups[1].Value
$buildVersion = [regex]::Match($source, 'buildVersion\s*:=\s*(\d+)').Groups[1].Value
if (-not $mainVersion -or -not $buildVersion) {
    throw '无法从 SmartZip.ahk 读取 MainVersion / buildVersion'
}

$packageName = "SmartZip_$mainVersion"
$package = Join-Path $releases $packageName
$zipPath = Join-Path $releases "$packageName.zip"

if (-not $SevenZipSource) {
    $SevenZipSource = & (Join-Path $repo 'tools\get-7zip-zstd.ps1') | Select-Object -Last 1
    if (-not $SevenZipSource -or -not (Test-Path (Join-Path $SevenZipSource '7z.exe'))) {
        throw '无法准备 7-Zip ZS，请检查网络或手动指定 -SevenZipSource'
    }
}

foreach ($p in @($IniSource, $SevenZipSource, $Ahk2Exe, $BaseExe, (Join-Path $repo 'ico.ico'), (Join-Path $repo 'Update.ps1'), (Join-Path $repo 'packaging\功能说明.md'))) {
    if (-not (Test-Path $p)) { throw "缺少文件/目录: $p" }
}

New-Item -ItemType Directory -Path $releases -Force | Out-Null
New-Item -ItemType Directory -Path $buildDir -Force | Out-Null

$framework = Join-Path ([Environment]::GetFolderPath('Windows')) 'Microsoft.NET\Framework\v4.0.30319'
$settingsExe = Join-Path $buildDir 'SmartZip.Settings.exe'
$settingsArgs = @(
    '/nologo', '/target:winexe', '/optimize+', '/codepage:65001', "/out:$settingsExe",
    "/win32icon:$(Join-Path $repo 'ico.ico')",
    "/resource:$(Join-Path $repo 'ico.ico'),SmartZip.ico",
    "/resource:$(Join-Path $repo 'ui\SettingsStyles.xaml'),SettingsStyles.xaml",
    "/resource:$(Join-Path $repo 'ui\SettingsControls.xaml'),SettingsControls.xaml",
    "/resource:$(Join-Path $repo 'packaging\更新说明.txt'),ReleaseNotes.txt",
    "/resource:$(Join-Path $repo 'packaging\ReleaseNotes.en.txt'),ReleaseNotes.en.txt",
    "/resource:$(Join-Path $repo 'ui\LocalizationStrings.tsv'),LocalizationStrings.tsv",
    "/resource:$(Join-Path $repo 'ui\LocalizationExtra.tsv'),LocalizationExtra.tsv",
    "/r:$(Join-Path $framework 'WPF\WindowsBase.dll')",
    "/r:$(Join-Path $framework 'WPF\PresentationCore.dll')",
    "/r:$(Join-Path $framework 'WPF\PresentationFramework.dll')",
    "/r:$(Join-Path $framework 'System.Xaml.dll')", '/r:System.Windows.Forms.dll',
    (Join-Path $repo 'ui\Program.cs'), (Join-Path $repo 'ui\SettingsWindow.cs'), (Join-Path $repo 'ui\SettingsNavigation.cs'),
    (Join-Path $repo 'ui\SettingsPersistence.cs'), (Join-Path $repo 'ui\SettingsReleaseNotes.cs'),
    (Join-Path $repo 'ui\SettingsPasswordLibrary.cs'), (Join-Path $repo 'ui\SettingsRuleLists.cs'),
    (Join-Path $repo 'ui\SettingsEntryEditor.cs'), (Join-Path $repo 'ui\SettingsMessageDialog.cs'), (Join-Path $repo 'ui\SettingsNumberBox.cs'), (Join-Path $repo 'ui\SettingsPathCheck.cs'), (Join-Path $repo 'ui\SettingsWheelHandoff.cs'),
    (Join-Path $repo 'ui\SettingsWatchFolders.cs'), (Join-Path $repo 'ui\WatchLogStore.cs'),
    (Join-Path $repo 'ui\WatchLogView.cs'), (Join-Path $repo 'ui\DataGridHeaderRounding.cs'),
    (Join-Path $repo 'ui\SettingsTheme.cs'), (Join-Path $repo 'ui\SettingsAppearance.cs'), (Join-Path $repo 'ui\SettingsBackdrop.cs'),
    (Join-Path $repo 'ui\SettingsControlFrame.cs'), (Join-Path $repo 'ui\TaskTimelineView.cs'),
    (Join-Path $repo 'ui\SettingsKeyboardFocus.cs'),
    (Join-Path $repo 'ui\Localization.cs'), (Join-Path $repo 'ui\SettingsLocalization.cs'),
    (Join-Path $repo 'ui\ToolWindows.cs')
)
& (Join-Path $framework 'csc.exe') @settingsArgs
if ($LASTEXITCODE -ne 0) { throw '编译 WPF 设置窗口失败' }

function Invoke-Compile([string]$scriptPath, [string]$outName) {
    $out = Join-Path $buildDir $outName
    if (Test-Path $out) { Remove-Item $out -Force }
    $compileArgs = @(
        '/in', ('"' + $scriptPath + '"'),
        '/out', ('"' + $out + '"'),
        '/base', ('"' + $BaseExe + '"'),
        '/icon', ('"' + (Join-Path $repo 'ico.ico') + '"')
    )
    $p = Start-Process -FilePath $Ahk2Exe -ArgumentList $compileArgs -Wait -PassThru -NoNewWindow
    if ($p.ExitCode -ne 0 -or -not (Test-Path $out)) {
        throw "编译失败: $outName (exit $($p.ExitCode))"
    }
    return $out
}

$smartExe = Invoke-Compile (Join-Path $repo 'SmartZip.ahk') 'SmartZip.exe'
$menuExe = Invoke-Compile (Join-Path $repo 'Contextmenu.ahk') 'Contextmenu.exe'

# 默认只编译/打包；需要全量回归（发版）时加 -Test 跑解压自测
if ($Test) {
    $stage = Join-Path $buildDir 'selftest_pkg'
    if (Test-Path $stage) { Remove-Item $stage -Recurse -Force }
    New-Item -ItemType Directory -Path $stage -Force | Out-Null
    Copy-Item $smartExe (Join-Path $stage 'SmartZip.exe')
    Copy-Item $menuExe (Join-Path $stage 'Contextmenu.exe')
    Copy-Item $settingsExe (Join-Path $stage 'SmartZip.Settings.exe')
    Copy-Item $SevenZipSource (Join-Path $stage '7-zip') -Recurse
    Remove-Item (Join-Path $stage '7-zip\Uninstall.exe') -Force -ErrorAction SilentlyContinue
    $tarSource = Join-Path ([Environment]::GetFolderPath('Windows')) 'System32\tar.exe'
    if (Test-Path $tarSource) { Copy-Item $tarSource (Join-Path $stage 'tar.exe') -Force }
    Copy-Item $IniSource (Join-Path $stage 'SmartZip.ini') -Force
    Write-Host '运行解压自测（tools\selftest.ps1）…'
    $testStart = Get-Date
    & (Join-Path $repo 'tools\selftest.ps1') -Package $stage -Interactive:$Interactive
    if ($LASTEXITCODE -ne 0) {
        throw '解压自测未通过，已中止打包/部署。确实要跳过请加 -SkipTest。'
    }
    Write-Host ('自测通过，用时 ' + [int]((Get-Date) - $testStart).TotalSeconds + ' 秒')
} else {
    Write-Host '未指定 -Test，跳过解压自测（发版时才跑全量回归）。'
}

# 自测通过后再重建发布目录，避免自测失败把上一版包删掉
if (Test-Path $package) { Remove-Item $package -Recurse -Force }
New-Item -ItemType Directory -Path $package -Force | Out-Null

Copy-Item $smartExe $package
Copy-Item $menuExe $package
Copy-Item $settingsExe $package
Copy-Item (Join-Path $repo 'ico.ico') $package
Copy-Item (Join-Path $repo 'LICENSE') $package
Copy-Item (Join-Path $repo 'README.md') $package
$screenshots = @(Get-ChildItem -LiteralPath (Join-Path $repo 'pic') -Filter 'smartzip-*.png' -File -ErrorAction SilentlyContinue)
if ($screenshots.Count) {
    $packagePictures = New-Item -ItemType Directory -Path (Join-Path $package 'pic')
    Copy-Item -LiteralPath $screenshots.FullName -Destination $packagePictures.FullName
}
Copy-Item (Join-Path $repo 'ini.md') $package
Copy-Item (Join-Path $repo 'packaging\SmartZip-Agent.md') $package
Copy-Item (Join-Path $repo 'Update.ps1') $package
# 发布产物固定带合成模板，绝不复制 -IniSource 或部署目录里的配置。
Copy-Item $defaultIniTemplate (Join-Path $package 'SmartZip.ini') -Force
$featureDoc = Get-Content (Join-Path $repo 'packaging\功能说明.md') -Raw
$featureDoc = $featureDoc.Replace('{{VERSION}}', $mainVersion)
Set-Content -Path (Join-Path $package '功能说明.md') -Value $featureDoc -Encoding UTF8
$pkgReadme = Get-Content (Join-Path $package 'README.md') -Raw
$pkgReadme = $pkgReadme.Replace('packaging/功能说明.md', '功能说明.md')
$pkgReadme = $pkgReadme.Replace('packaging/SmartZip-Agent.md', 'SmartZip-Agent.md')
Set-Content -Path (Join-Path $package 'README.md') -Value $pkgReadme -Encoding UTF8
if (Test-Path (Join-Path $repo '日文乱码处理软件.exe')) {
    Copy-Item (Join-Path $repo '日文乱码处理软件.exe') $package
} else {
    Write-Warning '未找到 日文乱码处理软件.exe，自动乱码处理不可用'
}

# 随包带一份 bsdtar(tar.exe)：用户机器上没有或没指定路径时直接用它
$sysRoot = [Environment]::GetFolderPath('Windows')
if (-not $sysRoot) { $sysRoot = 'C:\Windows' }
$tarSource = Join-Path $sysRoot 'System32\tar.exe'
if (Test-Path $tarSource) {
    Copy-Item $tarSource (Join-Path $package 'tar.exe') -Force
} else {
    Write-Warning '未找到系统 tar.exe，bsdtar 兜底只能依赖用户本机'
}

Copy-Item $SevenZipSource (Join-Path $package '7-zip') -Recurse
Remove-Item (Join-Path $package '7-zip\Uninstall.exe') -Force -ErrorAction SilentlyContinue
Remove-Item (Join-Path $package '7-zip\descript.ion') -Force -ErrorAction SilentlyContinue

# 部署目录里正在运行的 SmartZip/Contextmenu 会占用 exe，导致复制失败，先处理掉
function Get-SevenZipInfo([string]$dir) {
    $exe = Join-Path $dir '7z.exe'
    if (-not (Test-Path $exe)) { return $null }
    try {
        $fv = (Get-Item $exe).VersionInfo.FileVersion
        return [pscustomobject]@{ Version = [version]($fv.Split(' ')[0]); IsZS = ($fv -match '(?i)\bZS\b') }
    } catch { return $null }
}

function Get-DeployProcesses([string]$dir) {
    $prefix = [IO.Path]::GetFullPath($dir).TrimEnd('\') + '\'
    $list = @()
    foreach ($name in @('SmartZip', 'SmartZip.Settings', 'Contextmenu')) {
        foreach ($p in @(Get-Process -Name $name -ErrorAction SilentlyContinue)) {
            $path = $null
            try { $path = $p.Path } catch {}
            if ($path -and ([IO.Path]::GetFullPath($path)).StartsWith($prefix, [StringComparison]::OrdinalIgnoreCase)) {
                $list += $p
            }
        }
    }
    return $list
}

if (-not $NoDeploy) {
    if (-not (Test-Path $DeployDir)) { throw "部署目录不存在: $DeployDir" }

    $running = @(Get-DeployProcesses $DeployDir)
    if ($running.Count) {
        Write-Host '检测到部署目录里有程序在运行：'
        foreach ($p in $running) {
            Write-Host ("  {0} (PID {1}) {2}" -f $p.ProcessName, $p.Id, $p.MainWindowTitle)
        }
        if ($KillRunning) {
            Write-Host '按 -KillRunning 结束这些进程…'
            foreach ($p in $running) {
                try { $p.Kill(); $p.WaitForExit(5000) | Out-Null } catch {}
            }
        } else {
            Write-Host '尝试关闭窗口并等待 5 秒…'
            foreach ($p in $running) { try { $p.CloseMainWindow() | Out-Null } catch {} }
            $deadline = (Get-Date).AddSeconds(5)
            while ((Get-Date) -lt $deadline) {
                if (-not @(Get-DeployProcesses $DeployDir).Count) { break }
                Start-Sleep -Milliseconds 200
            }
            $left = @(Get-DeployProcesses $DeployDir)
            if ($left.Count) {
                $ids = ($left | ForEach-Object { "$($_.ProcessName) PID $($_.Id)" }) -join '、'
                throw ("部署目录里的程序还在运行，请先退出后再打包（或加 -KillRunning 强制结束）：" + $ids)
            }
        }
        Write-Host '已没有占用，继续部署。'
    }
    $backup = Join-Path $DeployDir ('backup_before_' + $mainVersion + '_' + (Get-Date -Format 'yyyyMMdd_HHmmss'))
    New-Item -ItemType Directory -Path $backup -Force | Out-Null
    foreach ($f in @('SmartZip.exe', 'SmartZip.Settings.exe', 'Contextmenu.exe', 'SmartZip.ini')) {
        $srcFile = Join-Path $DeployDir $f
        if (Test-Path $srcFile) { Copy-Item $srcFile $backup }
    }
    try {
        Get-ChildItem -LiteralPath $DeployDir -Directory -Filter 'backup_before_*' |
            Sort-Object @{ Expression = {
                if ($_.Name -match '_(\d{8}_\d{6})$') { $Matches[1] } else { '' }
            } }, @{ Expression = { $_.LastWriteTime } }, @{ Expression = { $_.Name } } -Descending |
            Select-Object -Skip 3 |
            ForEach-Object { Remove-Item -LiteralPath $_.FullName -Recurse -Force -ErrorAction SilentlyContinue }
    } catch {}

    try {
        Copy-Item $settingsExe (Join-Path $DeployDir 'SmartZip.Settings.exe') -Force
        Copy-Item $smartExe (Join-Path $DeployDir 'SmartZip.exe') -Force
        Copy-Item $menuExe (Join-Path $DeployDir 'Contextmenu.exe') -Force
    } catch {
        throw ("复制到部署目录失败（文件可能仍被占用）：" + $_.Exception.Message + [Environment]::NewLine + '请关闭正在运行的 SmartZip/Contextmenu 后重试，或使用 -KillRunning。')
    }
    Copy-Item (Join-Path $package 'ico.ico') $DeployDir -Force
    if (Test-Path (Join-Path $package '日文乱码处理软件.exe')) {
        Copy-Item (Join-Path $package '日文乱码处理软件.exe') $DeployDir -Force
    }
    if (Test-Path (Join-Path $package 'tar.exe')) {
        Copy-Item (Join-Path $package 'tar.exe') $DeployDir -Force
    }
    foreach ($doc in @('README.md', 'ini.md', 'Update.ps1', '功能说明.md', 'SmartZip-Agent.md')) {
        Copy-Item (Join-Path $package $doc) $DeployDir -Force
    }
    if ($screenshots.Count) {
        $deployedPictures = New-Item -ItemType Directory -Path (Join-Path $DeployDir 'pic') -Force
        Copy-Item -LiteralPath $screenshots.FullName -Destination $deployedPictures.FullName -Force
    }
    # 7-Zip 随包升级：包内是带 zstd/brotli/lz4 的 ZS 分支。目标不是 ZS、或版本更旧时替换；
    # 只有用户自己装了同样带 zstd 的更新 ZS 版本才保留。
    $bundled7 = Join-Path $package '7-zip'
    $target7 = Join-Path $DeployDir '7-zip'
    $bundledInfo = Get-SevenZipInfo $bundled7
    $targetInfo = Get-SevenZipInfo $target7
    $needZip = -not (Test-Path $target7) -or -not $targetInfo -or -not $targetInfo.IsZS -or
        ($bundledInfo -and $targetInfo.Version -lt $bundledInfo.Version)
    if ($needZip) {
        $from = '无'
        if ($targetInfo) {
            $from = $targetInfo.Version.ToString()
            if (-not $targetInfo.IsZS) { $from += '（不含 zstd）' }
        }
        $to = if ($bundledInfo) { $bundledInfo.Version.ToString() + ' (ZS)' } else { '包内版本' }
        Write-Host ("更新 7-Zip：$from → $to")
        try {
            if (Test-Path $target7) { Remove-Item $target7 -Recurse -Force }
            Copy-Item $bundled7 $target7 -Recurse
        } catch {
            Write-Warning ('替换 7-zip 失败，改为逐文件覆盖：' + $_.Exception.Message)
            New-Item -ItemType Directory -Path $target7 -Force | Out-Null
            Copy-Item (Join-Path $bundled7 '*') $target7 -Recurse -Force
        }
    } else {
        Write-Host ("保留现有 7-Zip：$($targetInfo.Version) (ZS)")
    }

    # 不覆盖 SmartZip.ini：让新程序自己把新设置合并进去
    $p = Start-Process -FilePath (Join-Path $DeployDir 'SmartZip.exe') -ArgumentList @('x', '__nonexistent__') -Wait -PassThru -NoNewWindow
    Write-Host "已部署到 $DeployDir；ini 迁移退出码 $($p.ExitCode)（2 表示无文件参数，正常）"
}

if (-not $NoZip) {
    if (Test-Path $zipPath) { Remove-Item $zipPath -Force }
    Compress-Archive -Path $package -DestinationPath $zipPath -CompressionLevel Optimal
    $hash = (Get-FileHash $zipPath -Algorithm SHA256).Hash
    Write-Host "ZIP: $zipPath"
    Write-Host "SHA256: $hash"
}

Write-Host "Package: $package"
Write-Host "Version: $mainVersion (build $buildVersion)"
Write-Host "INI: $(Join-Path $package 'SmartZip.ini')"
