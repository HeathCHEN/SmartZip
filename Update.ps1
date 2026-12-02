[CmdletBinding()]
param(
    [switch]$Check,
    [string]$CurrentVersion = "",
    [string]$Repo = "HeathCHEN/SmartZip",
    [string]$ResultFile = "",
    [string]$Url = "",
    [string]$Version = "",
    [string]$InstallDir = "",
    [int]$WaitPid = 0
)

$ErrorActionPreference = 'Stop'
try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 } catch {}

function Write-Result {
    param(
        [string]$Status,
        [string]$Version = "",
        [string]$Url = "",
        [string]$Name = "",
        [string]$Message = ""
    )
    $lines = @(
        "STATUS=$Status",
        "VERSION=$Version",
        "URL=$Url",
        "NAME=$Name",
        "MESSAGE=$Message"
    )
    if ($ResultFile) {
        Set-Content -LiteralPath $ResultFile -Value $lines -Encoding UTF8
    } else {
        $lines | Write-Output
    }
}

function Get-LatestFromPage {
    param([string]$RepoName)
    $page = Invoke-WebRequest -Uri "https://github.com/$RepoName/releases/latest" -UseBasicParsing -TimeoutSec 20
    $final = [string]$page.BaseResponse.RequestMessage.RequestUri
    if (-not $final) { $final = [string]$page.BaseResponse.ResponseUri }
    $m = [regex]::Match($final, '/releases/tag/([^/?#]+)')
    if (-not $m.Success) {
        $m = [regex]::Match([string]$page.Content, '/releases/tag/(v?[0-9][0-9A-Za-z._-]*)')
    }
    if (-not $m.Success) { throw '无法从 GitHub 发布页读取最新版本' }
    $tag = $m.Groups[1].Value
    $ver = $tag.TrimStart([char[]]'vV')
    $assetName = "SmartZip_$ver.zip"
    $assetUrl = "https://github.com/$RepoName/releases/download/v$ver/$assetName"
    return [pscustomobject]@{ tag_name = $tag; version = $ver; name = $assetName; url = $assetUrl }
}

if ($Check) {
    $latest = ""
    $downloadUrl = ""
    $assetName = ""
    try {
        $headers = @{
            'User-Agent' = 'SmartZip-Updater'
            'Accept' = 'application/vnd.github+json'
        }
        $release = Invoke-RestMethod -Uri "https://api.github.com/repos/$Repo/releases/latest" -Headers $headers -TimeoutSec 15
        $latest = ([string]$release.tag_name).TrimStart([char[]]'vV')
        $asset = @($release.assets) | Where-Object { $_.name -like 'SmartZip*.zip' } | Select-Object -First 1
        if (-not $asset) {
            $asset = @($release.assets) | Where-Object { $_.name -match '\.zip$' } | Select-Object -First 1
        }
        if (-not $asset) { throw 'latest release has no zip asset' }
        $downloadUrl = $asset.browser_download_url
        $assetName = $asset.name
    } catch {
        $apiError = $_.Exception.Message
        try {
            $page = Get-LatestFromPage -RepoName $Repo
            $latest = $page.version
            $downloadUrl = $page.url
            $assetName = $page.name
        } catch {
            Write-Result -Status 'error' -Message ($apiError + ' / ' + $_.Exception.Message)
            exit 1
        }
    }

    $isNew = $true
    try { $isNew = ([version]$latest -gt [version]$CurrentVersion) } catch { $isNew = $true }
    if ($isNew) {
        Write-Result -Status 'update' -Version $latest -Url $downloadUrl -Name $assetName
    } else {
        Write-Result -Status 'latest' -Version $latest
    }
    exit 0
}

if (-not $Url) {
    exit 2
}

$logPath = Join-Path $InstallDir 'update.log'
function Write-UpdateLog {
    param([string]$Message)
    try {
        $line = "[{0}] {1}" -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Message
        Add-Content -LiteralPath $logPath -Value $line -Encoding UTF8
    } catch {}
}

function Copy-PackageItem {
    param([string]$Source, [string]$Destination)
    if (Test-Path -LiteralPath $Source -PathType Container) {
        New-Item -ItemType Directory -Path $Destination -Force | Out-Null
        foreach ($item in Get-ChildItem -LiteralPath $Source -Force) {
            Copy-PackageItem -Source $item.FullName -Destination (Join-Path $Destination $item.Name)
        }
    } else {
        Copy-Item -LiteralPath $Source -Destination $Destination -Force
    }
}

$temp = $null
try {
    if (-not $InstallDir -or -not (Test-Path -LiteralPath $InstallDir)) {
        throw "安装目录不存在: $InstallDir"
    }
    Write-UpdateLog "开始更新到 $Version，来源 $Url"

    if ($WaitPid -gt 0) {
        try { Wait-Process -Id $WaitPid -Timeout 120 -ErrorAction Stop }
        catch { Start-Sleep -Seconds 1 }
    }

    $probe = Join-Path $InstallDir '.smartzip_write_test'
    try {
        Set-Content -LiteralPath $probe -Value 'x' -Encoding ASCII
        Remove-Item -LiteralPath $probe -Force
    } catch {
        Write-UpdateLog '安装目录需要管理员权限，尝试提升'
        $argList = @(
            '-NoProfile', '-ExecutionPolicy', 'Bypass',
            '-File', ('"' + $PSCommandPath + '"'),
            '-Url', ('"' + $Url + '"'),
            '-Version', ('"' + $Version + '"'),
            '-InstallDir', ('"' + $InstallDir + '"'),
            '-WaitPid', '0'
        )
        Start-Process -FilePath 'powershell.exe' -ArgumentList $argList -Verb RunAs
        exit 0
    }

    $temp = Join-Path $env:TEMP ('SmartZip_update_' + [guid]::NewGuid().ToString('N'))
    $pkg = Join-Path $temp 'pkg'
    New-Item -ItemType Directory -Path $pkg -Force | Out-Null
    $zip = Join-Path $temp 'update.zip'

    Write-UpdateLog '下载更新包'
    $curl = Join-Path $env:SystemRoot 'System32\curl.exe'
    if (Test-Path -LiteralPath $curl) {
        & $curl -L --fail --retry 3 --connect-timeout 20 --max-time 600 -sS -o $zip $Url
        if ($LASTEXITCODE -ne 0) { throw "curl 下载失败，退出码 $LASTEXITCODE" }
    } else {
        Invoke-WebRequest -Uri $Url -OutFile $zip -UseBasicParsing -TimeoutSec 600
    }
    Write-UpdateLog '解压更新包'
    Expand-Archive -LiteralPath $zip -DestinationPath $pkg -Force

    $exeFile = Get-ChildItem -LiteralPath $pkg -Filter 'SmartZip.exe' -File -Recurse | Select-Object -First 1
    if (-not $exeFile) {
        throw '更新包中没有 SmartZip.exe'
    }
    $source = $exeFile.Directory.FullName

    $backup = Join-Path $InstallDir ('backup_update_' + (Get-Date -Format 'yyyyMMdd_HHmmss'))
    New-Item -ItemType Directory -Path $backup -Force | Out-Null
    foreach ($n in @('SmartZip.exe', 'Contextmenu.exe', 'Update.ps1')) {
        $p = Join-Path $InstallDir $n
        if (Test-Path -LiteralPath $p) {
            Copy-Item -LiteralPath $p -Destination $backup -Force
        }
    }

    Write-UpdateLog '复制新版本（保留 SmartZip.ini）'
    foreach ($item in Get-ChildItem -LiteralPath $source -Force) {
        if ($item.Name -ieq 'SmartZip.ini') { continue }
        if ($item.Name -ieq '7-zip' -and (Test-Path -LiteralPath (Join-Path $InstallDir '7-zip'))) {
            Write-UpdateLog '保留现有 7-zip 目录（避免 7z.dll 占用）'
            continue
        }
        Copy-PackageItem -Source $item.FullName -Destination (Join-Path $InstallDir $item.Name)
    }

    Write-UpdateLog '启动新版本'
    Start-Process -FilePath (Join-Path $InstallDir 'SmartZip.exe') -WorkingDirectory $InstallDir
    Write-UpdateLog '更新完成'
    Remove-Item -LiteralPath $temp -Recurse -Force -ErrorAction SilentlyContinue
    exit 0
} catch {
    Write-UpdateLog ("更新失败: " + $_.Exception.Message)
    if ($temp -and (Test-Path -LiteralPath $temp)) {
        Remove-Item -LiteralPath $temp -Recurse -Force -ErrorAction SilentlyContinue
    }
    $startExe = Join-Path $InstallDir 'SmartZip.exe'
    if (Test-Path -LiteralPath $startExe) {
        Start-Process -FilePath $startExe -WorkingDirectory $InstallDir
    }
    exit 1
}
