[CmdletBinding()]
param(
    [switch]$Check,
    [string]$CurrentVersion = "",
    [string]$Repo = "HeathCHEN/SmartZip",
    [string]$ResultFile = "",
    [string]$Url = "",
    [string]$Version = "",
    [string]$InstallDir = "",
    [string]$Digest = "",
    [int]$WaitPid = 0,
    [switch]$Rollback,
    [string]$BackupDir = ""
)

$ErrorActionPreference = 'Stop'
try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 } catch {}

function Write-Result {
    param(
        [string]$Status,
        [string]$Version = "",
        [string]$Url = "",
        [string]$Name = "",
        [string]$Digest = "",
        [string]$Message = ""
    )
    $lines = @(
        "STATUS=$Status",
        "VERSION=$Version",
        "URL=$Url",
        "NAME=$Name",
        "DIGEST=$Digest",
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

# GitHub API 限流时没有 digest 字段；随发布包上传的 .sha256 文件作为校验值来源。
function Get-SidecarHash([string]$Url) {
    if (-not $Url) { return '' }
    try {
        $content = (Invoke-WebRequest -Uri ($Url + '.sha256') -UseBasicParsing -TimeoutSec 20).Content
        if ($content -is [byte[]]) {
            $text = [System.Text.Encoding]::UTF8.GetString($content)
        } else {
            $text = [string]$content
        }
        $match = [regex]::Match($text, '(?i)\b[0-9a-f]{64}\b')
        if ($match.Success) {
            return 'sha256:' + $match.Value.ToLowerInvariant()
        }
    } catch {}
    return ''
}

if ($Check) {
    $latest = ""
    $downloadUrl = ""
    $assetName = ""
    $assetDigest = ""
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
        $assetDigest = [string]$asset.digest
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

    if (-not $assetDigest -and $downloadUrl) {
        $assetDigest = Get-SidecarHash $downloadUrl
    }

    $isNew = $true
    try { $isNew = ([version]$latest -gt [version]$CurrentVersion) } catch { $isNew = $true }
    if ($isNew) {
        Write-Result -Status 'update' -Version $latest -Url $downloadUrl -Name $assetName -Digest $assetDigest
    } else {
        Write-Result -Status 'latest' -Version $latest
    }
    exit 0
}

if (-not $Url -and -not $Rollback) {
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

#用临时目录整体替换，失败时恢复旧目录，避免留下半个 7-zip。
function Restore-Directory {
    param([string]$Source, [string]$Target)
    $staged = $Target + '.restore_new'
    $old = $Target + '.restore_old'
    Remove-Item -LiteralPath $staged, $old -Recurse -Force -ErrorAction SilentlyContinue
    Copy-Item -LiteralPath $Source -Destination $staged -Recurse -Force
    if (Test-Path -LiteralPath $Target) {
        Move-Item -LiteralPath $Target -Destination $old -Force
    }
    try {
        Move-Item -LiteralPath $staged -Destination $Target -Force
    } catch {
        if (Test-Path -LiteralPath $old) {
            try {
                if (Test-Path -LiteralPath $Target) { Remove-Item -LiteralPath $Target -Recurse -Force -ErrorAction SilentlyContinue }
                Move-Item -LiteralPath $old -Destination $Target -Force
            } catch {}
        }
        throw
    }
    Remove-Item -LiteralPath $old -Recurse -Force -ErrorAction SilentlyContinue
}

if ($Rollback) {
    $mutex = $null
    try {
        $mutex = New-Object System.Threading.Mutex($false, 'Global\SmartZipUpdate')
        if (-not $mutex.WaitOne(0)) {
            Write-UpdateLog '另一个更新进程正在运行，回滚已取消'
            exit 3
        }
    } catch {
        $mutex = $null
    }

    $exePath = Join-Path $InstallDir 'SmartZip.exe'
    $settingsExePath = Join-Path $InstallDir 'SmartZip.Settings.exe'
    $rollbackLock = $null
    try {
        if (-not $InstallDir -or -not (Test-Path -LiteralPath $InstallDir)) {
            throw "安装目录不存在: $InstallDir"
        }
        if (-not $BackupDir -or -not (Test-Path -LiteralPath $BackupDir)) {
            throw '没有可用的更新备份'
        }
        $oldExe = Join-Path $BackupDir 'SmartZip.exe.old'
        if (-not (Test-Path -LiteralPath $oldExe)) {
            throw '备份中缺少 SmartZip.exe.old'
        }
        $rollbackLock = Join-Path $InstallDir '.smartzip_updating'
        try { Set-Content -LiteralPath $rollbackLock -Value ("pid=$PID" + [Environment]::NewLine + "rollback=1") -Encoding UTF8 } catch {}
        Write-UpdateLog "开始回滚：$BackupDir"

        if ($WaitPid -gt 0) {
            try { Wait-Process -Id $WaitPid -Timeout 120 -ErrorAction Stop }
            catch { Start-Sleep -Seconds 1 }
        }

        # 等同一安装目录下的 SmartZip 进程退出，避免覆盖正在使用的程序文件
        $deadline = (Get-Date).AddSeconds(30)
        while ((Get-Date) -lt $deadline) {
            $running = @(Get-Process -Name 'SmartZip', 'SmartZip.Settings' -ErrorAction SilentlyContinue | Where-Object {
                try { $_.Path -and ($_.Path -ieq $exePath -or $_.Path -ieq $settingsExePath) } catch { $false }
            })
            if ($running.Count -eq 0) { break }
            Start-Sleep -Milliseconds 500
        }

        $pending = @()
        $pending += ,@($oldExe, $exePath)
        foreach ($name in @('SmartZip.Settings.exe', 'Contextmenu.exe', 'tar.exe')) {
            $source = Join-Path $BackupDir $name
            if (Test-Path -LiteralPath $source) {
                $pending += ,@($source, (Join-Path $InstallDir $name))
            }
        }
        # 先复制成同目录临时文件再替换，避免复制到一半留下损坏的 exe
        foreach ($pair in $pending) {
            $source = $pair[0]
            $target = $pair[1]
            $temp = $target + '.rollback'
            Copy-Item -LiteralPath $source -Destination $temp -Force
            for ($attempt = 1; $attempt -le 5; $attempt++) {
                try {
                    Move-Item -LiteralPath $temp -Destination $target -Force
                    Write-UpdateLog ('已恢复 ' + (Split-Path -Leaf $target))
                    break
                } catch {
                    if ($attempt -eq 5) { throw }
                    Start-Sleep -Milliseconds 500
                }
            }
        }
        $backup7 = Join-Path $BackupDir '7-zip'
        if (Test-Path -LiteralPath $backup7) {
            Restore-Directory -Source $backup7 -Target (Join-Path $InstallDir '7-zip')
            Write-UpdateLog '已恢复 7-zip'
        }
        # 保留新版本的 Update.ps1，下一次仍可用它升级或再次回滚
        Remove-Item -LiteralPath (Join-Path $InstallDir '.smartzip_update_failed') -Force -ErrorAction SilentlyContinue
        Write-UpdateLog '回滚完成'
        if ($rollbackLock) { Remove-Item -LiteralPath $rollbackLock -Force -ErrorAction SilentlyContinue; $rollbackLock = $null }
        Start-Process -FilePath $exePath -WorkingDirectory $InstallDir
        exit 0
    } catch {
        Write-UpdateLog ("回滚失败: " + $_.Exception.Message)
        if ($rollbackLock) { Remove-Item -LiteralPath $rollbackLock -Force -ErrorAction SilentlyContinue; $rollbackLock = $null }
        if ($exePath -and (Test-Path -LiteralPath $exePath)) {
            Start-Process -FilePath $exePath -WorkingDirectory $InstallDir
        }
        exit 1
    } finally {
        if ($rollbackLock) {
            try { Remove-Item -LiteralPath $rollbackLock -Force -ErrorAction SilentlyContinue } catch {}
        }
        if ($mutex) {
            try { $mutex.ReleaseMutex() } catch {}
            try { $mutex.Dispose() } catch {}
        }
    }
}

function Get-7ZipInfo([string]$dir) {
    $exe = Join-Path $dir '7z.exe'
    if (-not (Test-Path -LiteralPath $exe)) { return $null }
    try {
        $fv = (Get-Item -LiteralPath $exe).VersionInfo.FileVersion
        return [pscustomobject]@{ Version = [version]($fv.Split(' ')[0]); IsZS = ($fv -match '(?i)\bZS\b') }
    } catch { return $null }
}

function New-UpdateUi {
    try {
        Add-Type -AssemblyName System.Windows.Forms
        Add-Type -AssemblyName System.Drawing
        $form = New-Object System.Windows.Forms.Form
        $form.Text = 'SmartZip 更新'
        $form.Size = New-Object System.Drawing.Size(500, 190)
        $form.StartPosition = 'CenterScreen'
        $form.FormBorderStyle = 'FixedDialog'
        $form.MaximizeBox = $false
        $form.MinimizeBox = $false
        $form.ControlBox = $false
        $form.TopMost = $true
        $form.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 9)
        $title = New-Object System.Windows.Forms.Label
        $title.SetBounds(20, 18, 450, 34)
        $title.Text = '正在准备更新 SmartZip...'
        $bar = New-Object System.Windows.Forms.ProgressBar
        $bar.SetBounds(20, 62, 450, 22)
        $bar.Style = [System.Windows.Forms.ProgressBarStyle]::Marquee
        $bar.MarqueeAnimationSpeed = 30
        $status = New-Object System.Windows.Forms.Label
        $status.SetBounds(20, 95, 450, 40)
        $status.Text = '请稍候...'
        $form.Controls.Add($title)
        $form.Controls.Add($bar)
        $form.Controls.Add($status)
        $form.Show()
        [System.Windows.Forms.Application]::DoEvents()
        try {
            Add-Type -Namespace Win32 -Name Console -MemberDefinition '[DllImport("kernel32.dll")] public static extern IntPtr GetConsoleWindow(); [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);'
            $console = [Win32.Console]::GetConsoleWindow()
            if ($console -ne [IntPtr]::Zero) { [Win32.Console]::ShowWindow($console, 0) | Out-Null }
        } catch {}
        return [pscustomobject]@{ Form = $form; Title = $title; Bar = $bar; Status = $status }
    } catch {
        try { Add-Content -LiteralPath (Join-Path $InstallDir 'update-gui.log') -Value $_.Exception.Message -Encoding UTF8 } catch {}
        return $null
    }
}

function Set-UpdateUi {
    param($Ui, [string]$Text = '', [string]$Style = '', [int]$Value = 0)
    if (-not $Ui) { return }
    try {
        if ($Text) { $Ui.Title.Text = $Text }
        if ($Style -eq 'Marquee') {
            $Ui.Bar.Style = [System.Windows.Forms.ProgressBarStyle]::Marquee
        } elseif ($Style -eq 'Continuous') {
            $Ui.Bar.Style = [System.Windows.Forms.ProgressBarStyle]::Continuous
            $Ui.Bar.Value = [Math]::Min(100, [Math]::Max(0, $Value))
        }
        $Ui.Form.Refresh()
        [System.Windows.Forms.Application]::DoEvents()
    } catch {}
}

function Close-UpdateUi {
    param($Ui)
    if (-not $Ui) { return }
    try {
        $Ui.Form.Close()
        $Ui.Form.Dispose()
        [System.Windows.Forms.Application]::DoEvents()
    } catch {}
}

$mutex = $null
$temp = $null
$exePath = $null
$oldExePath = $null
$ui = $null
$lockFile = $null
$failedFile = $null
try {
    $mutex = New-Object System.Threading.Mutex($false, 'Global\SmartZipUpdate')
    if (-not $mutex.WaitOne(0)) {
        Write-UpdateLog '已有另一个更新进程在运行，退出'
        exit 3
    }
} catch {
    $mutex = $null
}

$backup = $null
try {
    if (-not $InstallDir -or -not (Test-Path -LiteralPath $InstallDir)) {
        throw "安装目录不存在: $InstallDir"
    }
    $exePath = Join-Path $InstallDir 'SmartZip.exe'
    $settingsExePath = Join-Path $InstallDir 'SmartZip.Settings.exe'
    $lockFile = Join-Path $InstallDir '.smartzip_updating'
    $failedFile = Join-Path $InstallDir '.smartzip_update_failed'
    try { Set-Content -LiteralPath $lockFile -Value ("pid=$PID" + [Environment]::NewLine + "version=$Version") -Encoding UTF8 } catch {}
    Write-UpdateLog "开始更新到 $Version，来源 $Url"
    $ui = New-UpdateUi
    Set-UpdateUi $ui '正在准备更新 SmartZip...' 'Marquee'

    if ($WaitPid -gt 0) {
        try { Wait-Process -Id $WaitPid -Timeout 120 -ErrorAction Stop }
        catch { Start-Sleep -Seconds 1 }
    }

    #等待同一个安装目录下的其他 SmartZip 实例退出，避免覆盖 exe 时被占用
    Set-UpdateUi $ui '正在等待其他 SmartZip 实例退出...' 'Marquee'
    $deadline = (Get-Date).AddSeconds(30)
    while ((Get-Date) -lt $deadline) {
        $running = @(Get-Process -Name 'SmartZip', 'SmartZip.Settings' -ErrorAction SilentlyContinue | Where-Object {
            try { $_.Path -and ($_.Path -ieq $exePath -or $_.Path -ieq $settingsExePath) } catch { $false }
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
            '-Digest', ('"' + $Digest + '"'),
            '-InstallDir', ('"' + $InstallDir + '"'),
            '-WaitPid', '0'
        )
        Close-UpdateUi $ui
        Start-Process -FilePath 'powershell.exe' -ArgumentList $argList -Verb RunAs
        exit 0
    }

    $temp = Join-Path $env:TEMP ('SmartZip_update_' + [guid]::NewGuid().ToString('N'))
    $pkg = Join-Path $temp 'pkg'
    New-Item -ItemType Directory -Path $pkg -Force | Out-Null
    $zip = Join-Path $temp 'update.zip'

    Write-UpdateLog '下载更新包'
    Set-UpdateUi $ui '正在下载更新包...' 'Marquee'
    $curl = Join-Path $env:SystemRoot 'System32\curl.exe'
    if (Test-Path -LiteralPath $curl) {
        $downloaded = $false
        for ($attempt = 1; $attempt -le 3; $attempt++) {
            Remove-Item -LiteralPath $zip -Force -ErrorAction SilentlyContinue
            $cp = Start-Process -FilePath $curl -ArgumentList @('-L', '--fail', '--retry', '3', '--retry-delay', '2', '--retry-connrefused', '--connect-timeout', '20', '--max-time', '600', '-sS', '-o', ('"' + $zip + '"'), ('"' + $Url + '"')) -PassThru -WindowStyle Hidden
            while (-not $cp.HasExited) {
                if (Test-Path -LiteralPath $zip) {
                    $mb = [Math]::Round((Get-Item -LiteralPath $zip).Length / 1MB, 1)
                    Set-UpdateUi $ui ("正在下载更新包... " + $mb + " MB") 'Marquee'
                }
                Start-Sleep -Milliseconds 200
            }
            $cp.WaitForExit()
            if ($cp.ExitCode -eq 0 -and (Test-Path -LiteralPath $zip) -and (Get-Item -LiteralPath $zip).Length -gt 0) {
                $downloaded = $true
                break
            }
            Write-UpdateLog "下载失败，重试 $attempt / 3（curl 退出码 $($cp.ExitCode)）"
            Set-UpdateUi $ui "下载失败，正在重试 $attempt / 3..." 'Marquee'
            Start-Sleep -Seconds 3
        }
        if (-not $downloaded) { throw 'curl 下载失败（已重试 3 次）' }
    } else {
        Set-UpdateUi $ui '正在下载更新包...' 'Marquee'
        Invoke-WebRequest -Uri $Url -OutFile $zip -UseBasicParsing -TimeoutSec 600
    }
    if (-not $Digest) {
        $Digest = Get-SidecarHash $Url
    }
    if (-not $Digest) {
        throw '更新包缺少 SHA-256 校验值，已中止更新'
    }
    $expectedHash = $Digest.Trim()
    if ($expectedHash -match '^sha256:') { $expectedHash = $expectedHash.Substring(7) }
    $expectedHash = $expectedHash.ToLowerInvariant()
    $sha = [System.Security.Cryptography.SHA256]::Create()
    $fs = [System.IO.File]::OpenRead($zip)
    try {
        $actualHash = ([BitConverter]::ToString($sha.ComputeHash($fs))).Replace('-', '').ToLowerInvariant()
    } finally {
        $fs.Dispose()
        $sha.Dispose()
    }
    if ($actualHash -ne $expectedHash) {
        Remove-Item -LiteralPath $zip -Force -ErrorAction SilentlyContinue
        throw "更新包 SHA-256 校验失败（期望 $expectedHash，实际 $actualHash）"
    }
    Write-UpdateLog "下载校验通过：$actualHash"
    Write-UpdateLog '解压更新包'
    Set-UpdateUi $ui '正在解压更新包...' 'Marquee'
    Expand-Archive -LiteralPath $zip -DestinationPath $pkg -Force

    $exeFile = Get-ChildItem -LiteralPath $pkg -Filter 'SmartZip.exe' -File -Recurse | Select-Object -First 1
    if (-not $exeFile) {
        throw '更新包中没有 SmartZip.exe'
    }
    $source = $exeFile.Directory.FullName

    $backup = Join-Path $InstallDir ('backup_update_' + (Get-Date -Format 'yyyyMMdd_HHmmss'))
    New-Item -ItemType Directory -Path $backup -Force | Out-Null
    foreach ($n in @('SmartZip.exe', 'SmartZip.Settings.exe', 'Contextmenu.exe', 'Update.ps1', 'tar.exe')) {
        $p = Join-Path $InstallDir $n
        if (Test-Path -LiteralPath $p) {
            Copy-Item -LiteralPath $p -Destination $backup -Force
        }
    }
    $installed7 = Join-Path $InstallDir '7-zip'
    if (Test-Path -LiteralPath $installed7) {
        Copy-Item -LiteralPath $installed7 -Destination (Join-Path $backup '7-zip') -Recurse -Force
    }
    try {
        Get-ChildItem -LiteralPath $InstallDir -Directory -Filter 'backup_update_*' |
            Sort-Object Name -Descending |
            Select-Object -Skip 3 |
            ForEach-Object { Remove-Item -LiteralPath $_.FullName -Recurse -Force -ErrorAction SilentlyContinue }
    } catch {}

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
    Set-UpdateUi $ui '正在替换程序文件...' 'Continuous' 0
    $items = @(Get-ChildItem -LiteralPath $source -Force)
    $itemIndex = 0
    foreach ($item in $items) {
        $itemIndex++
        Set-UpdateUi $ui ("正在替换程序文件... " + $item.Name) 'Continuous' ([int](100 * $itemIndex / [Math]::Max(1, $items.Count)))
        if ($item.Name -ieq 'SmartZip.ini') { continue }
        if ($item.Name -ieq '7-zip') {
            $installed7 = Join-Path $InstallDir '7-zip'
            if (Test-Path -LiteralPath $installed7) {
                $oldInfo = Get-7ZipInfo $installed7
                $newInfo = Get-7ZipInfo $item.FullName
                if (-not $newInfo -or ($oldInfo -and $oldInfo.IsZS -and $oldInfo.Version -ge $newInfo.Version)) {
                    $oldText = if ($oldInfo) { $oldInfo.Version.ToString() } else { '无' }
                    Write-UpdateLog ("保留现有 7-zip 目录（{0}）" -f $oldText)
                    continue
                }
                $oldText = if ($oldInfo) { $oldInfo.Version.ToString() } else { '无' }
                Write-UpdateLog ("更新 7-zip：{0} → {1}（ZS）" -f $oldText, $newInfo.Version)
            }
            # 先复制到同目录的临时目录，再整体改名替换；失败时恢复旧目录，避免只剩半个 7-zip。
            $staged7 = $installed7 + '.new'
            $old7 = $installed7 + '.old'
            try {
                Remove-Item -LiteralPath $staged7, $old7 -Recurse -Force -ErrorAction SilentlyContinue
                Copy-PackageItem -Source $item.FullName -Destination $staged7
                if (Test-Path -LiteralPath $installed7) {
                    Move-Item -LiteralPath $installed7 -Destination $old7 -Force
                }
                Move-Item -LiteralPath $staged7 -Destination $installed7 -Force
                Remove-Item -LiteralPath $old7 -Recurse -Force -ErrorAction SilentlyContinue
            } catch {
                Write-UpdateLog ('7-zip 更新失败，恢复旧版本：' + $_.Exception.Message)
                if (Test-Path -LiteralPath $old7) {
                    try {
                        if (Test-Path -LiteralPath $installed7) {
                            Remove-Item -LiteralPath $installed7 -Recurse -Force -ErrorAction SilentlyContinue
                        }
                        Move-Item -LiteralPath $old7 -Destination $installed7 -Force
                    } catch {}
                }
                Remove-Item -LiteralPath $staged7 -Recurse -Force -ErrorAction SilentlyContinue
            }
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
    Set-UpdateUi $ui '更新完成，正在启动新版本...' 'Continuous' 100
    Remove-Item -LiteralPath $lockFile -Force -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath $failedFile -Force -ErrorAction SilentlyContinue
    Start-Sleep -Milliseconds 500
    Close-UpdateUi $ui
    Start-Process -FilePath (Join-Path $InstallDir 'SmartZip.exe') -WorkingDirectory $InstallDir
    Write-UpdateLog '更新完成'
    Remove-Item -LiteralPath $temp -Recurse -Force -ErrorAction SilentlyContinue
    exit 0
} catch {
    Write-UpdateLog ("更新失败: " + $_.Exception.Message)
    Set-UpdateUi $ui ("更新失败：" + $_.Exception.Message) 'Marquee'
    if ($failedFile -and $Version) {
        try { Set-Content -LiteralPath $failedFile -Value $Version -Encoding UTF8 } catch {}
    }
    if ($temp -and (Test-Path -LiteralPath $temp)) {
        Remove-Item -LiteralPath $temp -Recurse -Force -ErrorAction SilentlyContinue
    }
    # 更新失败时无条件恢复旧 exe 和其它已备份程序，避免启动到半个新版本。
    if ($oldExePath -and (Test-Path -LiteralPath $oldExePath)) {
        try { Copy-Item -LiteralPath $oldExePath -Destination $exePath -Force } catch {}
    }
    if ($backup -and (Test-Path -LiteralPath $backup)) {
        foreach ($name in @('SmartZip.Settings.exe', 'Contextmenu.exe', 'tar.exe')) {
            $src = Join-Path $backup $name
            if (Test-Path -LiteralPath $src) {
                try { Copy-Item -LiteralPath $src -Destination (Join-Path $InstallDir $name) -Force } catch {}
            }
        }
        $backup7 = Join-Path $backup '7-zip'
        if (Test-Path -LiteralPath $backup7) {
            try { Restore-Directory -Source $backup7 -Target (Join-Path $InstallDir '7-zip') } catch {
                Write-UpdateLog ('恢复旧 7-zip 失败: ' + $_.Exception.Message)
            }
        }
    }
    # 恢复旧文件完成后再放开更新锁，避免用户在这个窗口启动到半个新版本。
    Remove-Item -LiteralPath $lockFile -Force -ErrorAction SilentlyContinue
    Start-Sleep -Seconds 3
    Close-UpdateUi $ui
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
