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

$mutex = $null
$temp = $null
$exePath = $null
$oldExePath = $null
try {
    $mutex = New-Object System.Threading.Mutex($false, 'Global\SmartZipUpdate')
    if (-not $mutex.WaitOne(0)) {
        Write-UpdateLog '已有另一个更新进程在运行，退出'
        exit 3
    }
} catch {
    $mutex = $null
}

try {
    if (-not $InstallDir -or -not (Test-Path -LiteralPath $InstallDir)) {
        throw "安装目录不存在: $InstallDir"
    }
    $exePath = Join-Path $InstallDir 'SmartZip.exe'
    Write-UpdateLog "开始更新到 $Version，来源 $Url"

    if ($WaitPid -gt 0) {
        try { Wait-Process -Id $WaitPid -Timeout 120 -ErrorAction Stop }
        catch { Start-Sleep -Seconds 1 }
    }

    #等待同一个安装目录下的其他 SmartZip 实例退出，避免覆盖 exe 时被占用
    $deadline = (Get-Date).AddSeconds(30)
    while ((Get-Date) -lt $deadline) {
        $running = @(Get-Process -Name 'SmartZip' -ErrorAction SilentlyContinue | Where-Object {
            try { $_.Path -and ($_.Path -ieq $exePath) } catch { $false }
        })
        if ($running.Count -eq 0) { break }
        Start-Sleep -Milliseconds 500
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
        $downloaded = $false
        for ($attempt = 1; $attempt -le 3; $attempt++) {
            Remove-Item -LiteralPath $zip -Force -ErrorAction SilentlyContinue
            & $curl -L --fail --retry 3 --retry-delay 2 --retry-connrefused --connect-timeout 20 --max-time 600 -sS -o $zip $Url
            if ($LASTEXITCODE -eq 0 -and (Test-Path -LiteralPath $zip) -and (Get-Item -LiteralPath $zip).Length -gt 0) {
                $downloaded = $true
                break
            }
            Write-UpdateLog "下载失败，重试 $attempt / 3（curl 退出码 $LASTEXITCODE）"
            Start-Sleep -Seconds 3
        }
        if (-not $downloaded) { throw 'curl 下载失败（已重试 3 次）' }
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

    #运行中的 exe 不能直接覆盖，先改名让出文件名，失败时再恢复
    if (Test-Path -LiteralPath $exePath) {
        $oldExePath = Join-Path $backup 'SmartZip.exe.old'
        try {
            Move-Item -LiteralPath $exePath -Destination $oldExePath -Force
            Write-UpdateLog '已将旧 SmartZip.exe 改名备份'
        } catch {
            Write-UpdateLog ("无法改名旧 SmartZip.exe: " + $_.Exception.Message)
        }
    }

    Write-UpdateLog '复制新版本（保留 SmartZip.ini）'
    foreach ($item in Get-ChildItem -LiteralPath $source -Force) {
        if ($item.Name -ieq 'SmartZip.ini') { continue }
        if ($item.Name -ieq '7-zip' -and (Test-Path -LiteralPath (Join-Path $InstallDir '7-zip'))) {
            Write-UpdateLog '保留现有 7-zip 目录（避免 7z.dll 占用）'
            continue
        }
        $itemCopied = $false
        for ($attempt = 1; $attempt -le 5; $attempt++) {
            try {
                Copy-PackageItem -Source $item.FullName -Destination (Join-Path $InstallDir $item.Name)
                $itemCopied = $true
                break
            } catch {
                if ($attempt -eq 5) { throw }
                Write-UpdateLog ("复制 $($item.Name) 失败，重试 $attempt / 5: " + $_.Exception.Message)
                Start-Sleep -Seconds 1
            }
        }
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
    if ($oldExePath -and -not (Test-Path -LiteralPath $exePath) -and (Test-Path -LiteralPath $oldExePath)) {
        try { Move-Item -LiteralPath $oldExePath -Destination $exePath -Force } catch {}
    }
    if ($exePath -and (Test-Path -LiteralPath $exePath)) {
        Start-Process -FilePath $exePath -WorkingDirectory $InstallDir
    }
    exit 1
} finally {
    if ($mutex) {
        try { $mutex.ReleaseMutex() } catch {}
        try { $mutex.Dispose() } catch {}
    }
}
