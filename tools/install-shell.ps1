# 构建并安装 Windows 11 一级右键菜单（sparse MSIX + IExplorerCommand）。
# 需要：管理员 PowerShell、Visual Studio Build Tools（C++）、Windows SDK（makeappx/signtool）。
[CmdletBinding()]
param(
    [string]$AppDir = 'F:\系统软件\SmartZip',
    [switch]$SkipInstall,
    [switch]$RestartExplorer
)

$ErrorActionPreference = 'Stop'
$repo = Split-Path $PSScriptRoot -Parent
$build = Join-Path $repo 'build'
$shell = Join-Path $repo 'shell'
$appDir = [IO.Path]::GetFullPath($AppDir).TrimEnd('\')
$publisher = 'CN=SmartZipDev'

if (!(Test-Path (Join-Path $appDir 'SmartZip.exe'))) {
    throw "未找到 $appDir\SmartZip.exe。请先安装/部署 SmartZip，或用 -AppDir 指定目录。"
}
New-Item -ItemType Directory -Path $build -Force | Out-Null

function Find-Tool([string]$name) {
    $candidates = @()
    $kits = 'C:\Program Files (x86)\Windows Kits\10\bin'
    if (Test-Path $kits) {
        $candidates += Get-ChildItem $kits -Recurse -Filter $name -ErrorAction SilentlyContinue |
            Where-Object { $_.FullName -match '\\x64\\' } | Sort-Object FullName -Descending
    }
    $cmd = Get-Command $name -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }
    if ($candidates.Count) { return $candidates[0].FullName }
    throw "找不到 $name，请安装 Windows SDK。"
}

$makeappx = Find-Tool 'makeappx.exe'
$signtool = Find-Tool 'signtool.exe'

# 1. 编译 COM DLL（静态链接 C 运行库）
$vswhere = 'C:\Program Files (x86)\Microsoft Visual Studio\Installer\vswhere.exe'
if (!(Test-Path $vswhere)) { throw '找不到 vswhere，请安装 Visual Studio Build Tools。' }
$vsPath = & $vswhere -latest -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
if (!$vsPath) { throw 'Visual Studio Build Tools 缺少 C++ 生成工具。' }
$vcvars = Join-Path $vsPath 'VC\Auxiliary\Build\vcvars64.bat'
if (!(Test-Path $vcvars)) { throw "找不到 $vcvars" }

$cmdFile = Join-Path $build 'build-shell.cmd'
@"
@echo off
call "$vcvars" >nul
cd /d "$repo"
cl /nologo /LD /EHsc /O2 /MT /utf-8 /DUNICODE /D_UNICODE /W3 shell\SmartZipShell.cpp /Fo:"$build\SmartZipShell.obj" /Fe:"$build\SmartZipShell.dll" /link /DEF:shell\SmartZipShell.def ole32.lib shell32.lib shlwapi.lib user32.lib
"@ | Set-Content -LiteralPath $cmdFile -Encoding ASCII
& cmd.exe /c $cmdFile
if ($LASTEXITCODE -ne 0 -or !(Test-Path (Join-Path $build 'SmartZipShell.dll'))) {
    throw '编译 SmartZipShell.dll 失败。'
}

# 2. 资源图片（与 AppxManifest 中的 Assets 对应）
# Windows 11 任务栏/开始菜单只认带 targetsize 与 altform-unplated/lightunplated 的图标变体；
# 缺少这些变体时系统会自行加一层深色底板，任务栏图标背景就会发黑。
Add-Type -AssemblyName System.Drawing
$assets = Join-Path $shell 'Assets'
New-Item -ItemType Directory -Path $assets -Force | Out-Null
Get-ChildItem -LiteralPath $assets -Filter '*.png' -File -ErrorAction SilentlyContinue | Remove-Item -Force
$icoPath = Join-Path $repo 'ico.ico'
$icoBytes = [IO.File]::ReadAllBytes($icoPath)
$frames = New-Object System.Collections.Generic.List[object]
$icoCount = [BitConverter]::ToUInt16($icoBytes, 4)
for ($i = 0; $i -lt $icoCount; $i++) {
    $off = 6 + $i * 16
    $w = [int]$icoBytes[$off]; if ($w -eq 0) { $w = 256 }
    $h = [int]$icoBytes[$off + 1]; if ($h -eq 0) { $h = 256 }
    $size = [BitConverter]::ToUInt32($icoBytes, $off + 8)
    $dataOff = [BitConverter]::ToUInt32($icoBytes, $off + 12)
    if ($size -le 8 -or [BitConverter]::ToUInt32($icoBytes, $dataOff) -ne 0x474E5089) { continue }
    $bytes = New-Object byte[] $size
    [Array]::Copy($icoBytes, $dataOff, $bytes, 0, $size)
    $frames.Add([pscustomobject]@{ Size = $w; Bytes = $bytes })
}
if (!$frames.Count) { throw 'ico.ico 中没有可用的 PNG 帧' }
$masterFrame = $frames | Sort-Object Size | Select-Object -Last 1
$masterStream = New-Object IO.MemoryStream(,$masterFrame.Bytes)
$master = New-Object System.Drawing.Bitmap($masterStream)
function Save-ShellIconPng([int]$size, [string]$outPath) {
    $exact = $frames | Where-Object { $_.Size -eq $size } | Select-Object -First 1
    if ($exact) {
        [IO.File]::WriteAllBytes($outPath, $exact.Bytes)
        return
    }
    $bmp = New-Object System.Drawing.Bitmap $size, $size, ([System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    try {
        $g.Clear([System.Drawing.Color]::Transparent)
        $g.CompositingMode = [System.Drawing.Drawing2D.CompositingMode]::SourceCopy
        $g.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
        $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::HighQuality
        $g.PixelOffsetMode = [System.Drawing.Drawing2D.PixelOffsetMode]::HighQuality
        $g.DrawImage($master, (New-Object System.Drawing.Rectangle 0, 0, $size, $size))
    } finally { $g.Dispose() }
    $bmp.Save($outPath, [System.Drawing.Imaging.ImageFormat]::Png)
    $bmp.Dispose()
}
$targetSizes = @(16, 20, 24, 30, 32, 36, 40, 44, 48, 60, 64, 72, 80, 96, 256)
foreach ($s in $targetSizes) {
    Save-ShellIconPng $s (Join-Path $assets "Square44x44Logo.targetsize-$s.png")
    Save-ShellIconPng $s (Join-Path $assets "Square44x44Logo.targetsize-${s}_altform-unplated.png")
    Save-ShellIconPng $s (Join-Path $assets "Square44x44Logo.targetsize-${s}_altform-lightunplated.png")
}
$logoNames = @(@('Square44x44Logo', 44), @('Square150x150Logo', 150), @('StoreLogo', 50))
$logoSizes = @(100, 125, 150, 200, 400)
foreach ($logo in $logoNames) {
    $name = $logo[0]; $basePx = [int]$logo[1]
    Save-ShellIconPng $basePx (Join-Path $assets "$name.png")
    foreach ($scale in $logoSizes) {
        $px = [int][Math]::Ceiling($basePx * $scale / 100 - 1e-9)
        Save-ShellIconPng $px (Join-Path $assets "$name.scale-$scale.png")
    }
}
$master.Dispose(); $masterStream.Dispose()

# 3. 打包
$stage = Join-Path $build 'shellpkg'
if (Test-Path $stage) { Remove-Item $stage -Recurse -Force }
New-Item -ItemType Directory -Path $stage | Out-Null
Copy-Item (Join-Path $shell 'AppxManifest.xml') $stage
Copy-Item $assets $stage -Recurse
# 生成 resources.pri，资源解析器才会按 targetsize/altform 限定符选到无底板任务栏图标。
$makepri = Find-Tool 'makepri.exe'
$priConfig = Join-Path $build 'shell-priconfig.xml'
if (Test-Path $priConfig) { Remove-Item $priConfig -Force }
& $makepri createconfig /cf $priConfig /dq zh-CN /o | Out-Null
if ($LASTEXITCODE -ne 0) { throw '生成 PRI 配置失败。' }
# 默认配置会按 Scale 拆出 resources.scale-*.pri；任务栏不读拆分后的 PRI，会退回带底板图标。
# 去掉 autoResourcePackage，只生成单个 resources.pri。
$priText = Get-Content -LiteralPath $priConfig -Raw -Encoding UTF8
$priText = [regex]::Replace($priText, '\s*<autoResourcePackage[^>]*/>', '')
[IO.File]::WriteAllText($priConfig, $priText, (New-Object Text.UTF8Encoding($false)))
& $makepri new /pr $stage /cf $priConfig /mn (Join-Path $stage 'AppxManifest.xml') /of (Join-Path $stage 'resources.pri') /o | Out-Null
if ($LASTEXITCODE -ne 0 -or !(Test-Path (Join-Path $stage 'resources.pri'))) { throw '生成 resources.pri 失败。' }
$msix = Join-Path $build 'SmartZip.Shell.msix'
& $makeappx pack /d $stage /p $msix /o /nv
if ($LASTEXITCODE -ne 0) { throw '打包 SmartZip.Shell.msix 失败。' }

# 4. 开发证书（正式分发请换成受信任的代码签名证书，并同步修改清单 Publisher）
$cert = Get-ChildItem Cert:\CurrentUser\My | Where-Object { $_.Subject -eq $publisher -and $_.HasPrivateKey } | Sort-Object NotAfter -Descending | Select-Object -First 1
if (!$cert) {
    $cert = New-SelfSignedCertificate -Type CodeSigningCert -Subject $publisher -KeyUsage DigitalSignature -FriendlyName 'SmartZip Shell Dev' -CertStoreLocation Cert:\CurrentUser\My -NotAfter (Get-Date).AddYears(5)
}
$cer = Join-Path $build 'SmartZipDev.cer'
Export-Certificate -Cert $cert -FilePath $cer -Force | Out-Null
try {
    Import-Certificate -FilePath $cer -CertStoreLocation Cert:\LocalMachine\TrustedPeople | Out-Null
} catch {
    Write-Warning '无法写入本机受信任存储；请用管理员 PowerShell 重新运行。'
    try { Import-Certificate -FilePath $cer -CertStoreLocation Cert:\CurrentUser\TrustedPeople | Out-Null } catch {}
}

# 5. 签名
foreach ($file in @((Join-Path $build 'SmartZipShell.dll'), $msix)) {
    & $signtool sign /fd SHA256 /sha1 $cert.Thumbprint $file
    if ($LASTEXITCODE -ne 0) { throw "签名失败：$file" }
}

# 6. 把外部内容放到应用目录
# 外部位置包（AllowExternalContent）的资源和 PRI 要从应用目录读取；resources.pri 不在
# 应用目录时任务栏解析不到无底板图标，会退回带深色底板的默认图标（就是任务栏图标背景发黑）。
Copy-Item (Join-Path $build 'SmartZipShell.dll') (Join-Path $appDir 'SmartZipShell.dll') -Force
Copy-Item (Join-Path $stage 'resources.pri') (Join-Path $appDir 'resources.pri') -Force
Get-ChildItem -LiteralPath $appDir -Filter 'resources.*.pri' -File -ErrorAction SilentlyContinue | Remove-Item -Force
$appAssets = Join-Path $appDir 'Assets'
if (Test-Path $appAssets) { Remove-Item -LiteralPath $appAssets -Recurse -Force }
Copy-Item $assets $appAssets -Recurse -Force

if ($SkipInstall) {
    Write-Host "已生成 $msix 和 SmartZipShell.dll；未安装包。"
    return
}

# 7. 安装 sparse 包（外部位置就是应用目录）
Get-AppxPackage -Name 'SmartZip.Shell' -ErrorAction SilentlyContinue | Remove-AppxPackage
Add-AppxPackage -Path $msix -ExternalLocation $appDir
Set-Content -LiteralPath (Join-Path $appDir 'SmartZip.shell-installed') -Value '1' -Encoding ASCII
# 静态文件子菜单隐藏：一级菜单包已经提供文件入口，留着会在“显示更多选项”里出现两份。
# 目录项仍由静态 Directory\shell\SmartZip 提供。
$fileRoot = 'HKCU:\Software\Classes\*\shell\SmartZip'
if (Test-Path -LiteralPath $fileRoot) {
    New-ItemProperty -LiteralPath $fileRoot -Name 'LegacyDisable' -Value '' -PropertyType String -Force | Out-Null
    if (-not ('SmartZipShellNotify' -as [type])) {
        Add-Type -TypeDefinition 'using System;using System.Runtime.InteropServices;public static class SmartZipShellNotify{[DllImport("shell32.dll")]public static extern void SHChangeNotify(int e,uint f,IntPtr a,IntPtr b);}'
    }
    [SmartZipShellNotify]::SHChangeNotify(0x08000000, 0, [IntPtr]::Zero, [IntPtr]::Zero)
}
Write-Host "已安装 SmartZip.Shell（外部位置：$appDir）。"
Write-Host '如果资源管理器里还没出现，请注销/重新登录，或运行本脚本时加 -RestartExplorer。'

if ($RestartExplorer) {
    Stop-Process -Name explorer -Force -ErrorAction SilentlyContinue
    Start-Sleep -Seconds 3
    Start-Process explorer.exe
}