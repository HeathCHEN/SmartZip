# 默认打包并部署到 F:\系统软件\SmartZip；用 -NoDeploy 只打包不替换。
# -Deploy 保留兼容旧用法（现在默认就会部署）。
[CmdletBinding()]
param(
    [string]$IniSource = 'F:\系统软件\SmartZip\SmartZip.ini',
    [string]$SevenZipSource = 'C:\Program Files\7-Zip',
    [string]$Ahk2Exe = "$PSScriptRoot\tools\Ahk2Exe.exe",
    [string]$BaseExe = "$PSScriptRoot\tools\AutoHotkey64.exe",
    [string]$DeployDir = 'F:\系统软件\SmartZip',
    [switch]$Deploy,
    [switch]$NoDeploy,
    [switch]$NoZip
)

$ErrorActionPreference = 'Stop'
$repo = $PSScriptRoot
$releases = Join-Path $repo 'Releases'
$buildDir = Join-Path $repo 'build'

$source = Get-Content (Join-Path $repo 'SmartZip.ahk') -Raw
$mainVersion = [regex]::Match($source, 'MainVersion\s*:=\s*"([^"]+)"').Groups[1].Value
$buildVersion = [regex]::Match($source, 'buildVersion\s*:=\s*(\d+)').Groups[1].Value
if (-not $mainVersion -or -not $buildVersion) {
    throw '无法从 SmartZip.ahk 读取 MainVersion / buildVersion'
}

$packageName = "SmartZip_$mainVersion"
$package = Join-Path $releases $packageName
$zipPath = Join-Path $releases "$packageName.zip"

foreach ($p in @($IniSource, $SevenZipSource, $Ahk2Exe, $BaseExe, (Join-Path $repo 'ico.ico'), (Join-Path $repo 'Update.ps1'), (Join-Path $repo 'packaging\功能说明.md'))) {
    if (-not (Test-Path $p)) { throw "缺少文件/目录: $p" }
}

New-Item -ItemType Directory -Path $releases -Force | Out-Null
New-Item -ItemType Directory -Path $buildDir -Force | Out-Null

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

if (Test-Path $package) { Remove-Item $package -Recurse -Force }
New-Item -ItemType Directory -Path $package -Force | Out-Null

$smartExe = Invoke-Compile (Join-Path $repo 'SmartZip.ahk') 'SmartZip.exe'
$menuExe = Invoke-Compile (Join-Path $repo 'Contextmenu.ahk') 'Contextmenu.exe'

Copy-Item $smartExe $package
Copy-Item $menuExe $package
Copy-Item (Join-Path $repo 'ico.ico') $package
Copy-Item (Join-Path $repo 'LICENSE') $package
Copy-Item (Join-Path $repo 'README.md') $package
Copy-Item (Join-Path $repo 'ini.md') $package
Copy-Item (Join-Path $repo 'packaging\使用说明.txt') $package
Copy-Item (Join-Path $repo 'packaging\更新说明.txt') $package
Copy-Item (Join-Path $repo 'Update.ps1') $package
$featureDoc = Get-Content (Join-Path $repo 'packaging\功能说明.md') -Raw
$featureDoc = $featureDoc.Replace('{{VERSION}}', $mainVersion)
Set-Content -Path (Join-Path $package '功能说明.md') -Value $featureDoc -Encoding UTF8
$pkgReadme = Get-Content (Join-Path $package 'README.md') -Raw
$pkgReadme = $pkgReadme.Replace('packaging/功能说明.md', '功能说明.md')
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

if (-not $NoDeploy) {
    if (-not (Test-Path $DeployDir)) { throw "部署目录不存在: $DeployDir" }
    $backup = Join-Path $DeployDir ('backup_before_' + $mainVersion + '_' + (Get-Date -Format 'yyyyMMdd_HHmmss'))
    New-Item -ItemType Directory -Path $backup -Force | Out-Null
    foreach ($f in @('SmartZip.exe', 'Contextmenu.exe', 'SmartZip.ini')) {
        $srcFile = Join-Path $DeployDir $f
        if (Test-Path $srcFile) { Copy-Item $srcFile $backup }
    }
    try {
        Get-ChildItem -LiteralPath $DeployDir -Directory -Filter 'backup_before_*' |
            Sort-Object Name -Descending |
            Select-Object -Skip 3 |
            ForEach-Object { Remove-Item -LiteralPath $_.FullName -Recurse -Force -ErrorAction SilentlyContinue }
    } catch {}

    Copy-Item $smartExe (Join-Path $DeployDir 'SmartZip.exe') -Force
    Copy-Item $menuExe (Join-Path $DeployDir 'Contextmenu.exe') -Force
    Copy-Item (Join-Path $package 'ico.ico') $DeployDir -Force
    if (Test-Path (Join-Path $package '日文乱码处理软件.exe')) {
        Copy-Item (Join-Path $package '日文乱码处理软件.exe') $DeployDir -Force
    }
    if (Test-Path (Join-Path $package 'tar.exe')) {
        Copy-Item (Join-Path $package 'tar.exe') $DeployDir -Force
    }
    foreach ($doc in @('使用说明.txt', '更新说明.txt', 'README.md', 'ini.md', 'Update.ps1', '功能说明.md')) {
        Copy-Item (Join-Path $package $doc) $DeployDir -Force
    }
    # 目标目录没有 7-zip 时才复制包内的；已有 7-Zip 不覆盖（可能比包内新）
    if (-not (Test-Path (Join-Path $DeployDir '7-zip'))) {
        Copy-Item (Join-Path $package '7-zip') (Join-Path $DeployDir '7-zip') -Recurse
    }

    # 不覆盖 SmartZip.ini：让新程序自己把新设置合并进去
    $p = Start-Process -FilePath (Join-Path $DeployDir 'SmartZip.exe') -ArgumentList @('x', '__nonexistent__') -Wait -PassThru -NoNewWindow
    Write-Host "已部署到 $DeployDir；ini 迁移退出码 $($p.ExitCode)（2 表示无文件参数，正常）"
    Copy-Item (Join-Path $DeployDir 'SmartZip.ini') (Join-Path $package 'SmartZip.ini') -Force
} else {
    Copy-Item $IniSource (Join-Path $package 'SmartZip.ini') -Force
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
