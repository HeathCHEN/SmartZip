# 卸载 Windows 11 一级右键菜单包。
[CmdletBinding()]
param([string]$AppDir = 'F:\系统软件\SmartZip')
$ErrorActionPreference = 'Stop'
Get-AppxPackage -Name 'SmartZip.Shell' -ErrorAction SilentlyContinue | Remove-AppxPackage
# 恢复静态文件子菜单：一级菜单包卸载后由注册表级联继续提供入口。
$fileRoot = 'HKCU:\Software\Classes\*\shell\SmartZip'
if (Test-Path -LiteralPath $fileRoot) {
    Remove-ItemProperty -LiteralPath $fileRoot -Name 'LegacyDisable' -ErrorAction SilentlyContinue
    if (-not ('SmartZipShellNotify' -as [type])) {
        Add-Type -TypeDefinition 'using System;using System.Runtime.InteropServices;public static class SmartZipShellNotify{[DllImport("shell32.dll")]public static extern void SHChangeNotify(int e,uint f,IntPtr a,IntPtr b);}'
    }
    [SmartZipShellNotify]::SHChangeNotify(0x08000000, 0, [IntPtr]::Zero, [IntPtr]::Zero)
}
$app = [IO.Path]::GetFullPath($AppDir).TrimEnd('\')
Remove-Item (Join-Path $app 'SmartZipShell.dll') -Force -ErrorAction SilentlyContinue
Remove-Item (Join-Path $app 'SmartZip.shell-installed') -Force -ErrorAction SilentlyContinue
Remove-Item (Join-Path $app 'resources.pri') -Force -ErrorAction SilentlyContinue
Remove-Item (Join-Path $app 'Assets') -Recurse -Force -ErrorAction SilentlyContinue
Write-Host '已卸载 SmartZip.Shell。'