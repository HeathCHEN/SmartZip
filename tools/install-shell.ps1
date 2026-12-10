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
cl /nologo /LD /EHsc /O2 /MT /utf-8 /DUNICODE /D_UNICODE /W3 shell\SmartZipShell.cpp /Fe:"$build\SmartZipShell.dll" /link /DEF:shell\SmartZipShell.def ole32.lib shell32.lib shlwapi.lib user32.lib
"@ | Set-Content -LiteralPath $cmdFile -Encoding ASCII
& cmd.exe /c $cmdFile
if ($LASTEXITCODE -ne 0 -or !(Test-Path (Join-Path $build 'SmartZipShell.dll'))) {
    throw '编译 SmartZipShell.dll 失败。'
}

# 2. 资源图片（与 AppxManifest 中的 Assets 对应）
$assets = Join-Path $shell 'Assets'
if (!(Test-Path (Join-Path $assets 'Square44x44Logo.png'))) {
    Add-Type -AssemblyName System.Drawing
    New-Item -ItemType Directory -Path $assets -Force | Out-Null
    foreach ($pair in @(@('Square44x44Logo.png',44), @('Square150x150Logo.png',150), @('StoreLogo.png',50))) {
        $icon = New-Object System.Drawing.Icon((Join-Path $repo 'ico.ico'), $pair[1], $pair[1])
        $bmp = $icon.ToBitmap()
        $bmp.Save((Join-Path $assets $pair[0]), [System.Drawing.Imaging.ImageFormat]::Png)
        $bmp.Dispose(); $icon.Dispose()
    }
}

# 3. 打包
$stage = Join-Path $build 'shellpkg'
if (Test-Path $stage) { Remove-Item $stage -Recurse -Force }
New-Item -ItemType Directory -Path $stage | Out-Null
Copy-Item (Join-Path $shell 'AppxManifest.xml') $stage
Copy-Item $assets $stage -Recurse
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
Copy-Item (Join-Path $build 'SmartZipShell.dll') (Join-Path $appDir 'SmartZipShell.dll') -Force
Copy-Item $assets (Join-Path $appDir 'Assets') -Recurse -Force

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