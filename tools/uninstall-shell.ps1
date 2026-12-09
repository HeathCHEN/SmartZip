# 卸载 Windows 11 一级右键菜单包。
[CmdletBinding()]
param([string]$AppDir = 'F:\系统软件\SmartZip')
$ErrorActionPreference = 'Stop'
Get-AppxPackage -Name 'SmartZip.Shell' -ErrorAction SilentlyContinue | Remove-AppxPackage
$app = [IO.Path]::GetFullPath($AppDir).TrimEnd('\')
Remove-Item (Join-Path $app 'SmartZipShell.dll') -Force -ErrorAction SilentlyContinue
Remove-Item (Join-Path $app 'SmartZip.shell-installed') -Force -ErrorAction SilentlyContinue
Remove-Item (Join-Path $app 'Assets') -Recurse -Force -ErrorAction SilentlyContinue
Write-Host '已卸载 SmartZip.Shell。'