# Targeted headless check (item 232):
#   Valid archives that extract to no files (only empty folders, nested empty folders,
#   or a truly empty zip) and archives whose only file is a 0-byte file must succeed
#   with no error. Corrupt archives must still fail.
# Uses synthetic archives only; never reads the real user archive/vault.
param(
    [Parameter(Mandatory)][string]$Package,
    [string]$OutDir = '',
    [string]$Rar = 'C:\Program Files\WinRAR\Rar.exe'
)
$ErrorActionPreference = 'Stop'
# 统一隔离 LOCALAPPDATA/TEMP，测试不得写入真实用户预览缓存目录。
. (Join-Path $PSScriptRoot 'isolate-test-env.ps1')
$null = Initialize-TestIsolation -Name 'test-empty-archive'
# 测试夹具删除走永久删除，避免污染真实回收站（产品正常运行时无此变量）。
$env:SMARTZIP_TEST_PERMANENT_DELETE = '1'
$packagePath = (Resolve-Path -LiteralPath $Package).Path
if (!$OutDir) { $OutDir = Join-Path ([IO.Path]::GetTempPath()) ('sz-empty-' + [guid]::NewGuid().ToString('N')) }
$OutDir = [IO.Path]::GetFullPath($OutDir)
if (Test-Path -LiteralPath $OutDir) { Remove-Item -LiteralPath $OutDir -Recurse -Force }
New-Item -ItemType Directory -Path $OutDir -Force | Out-Null

$ws = Join-Path $OutDir 'workspace'
New-Item -ItemType Directory -Path $ws -Force | Out-Null
Copy-Item -LiteralPath (Join-Path $packagePath 'SmartZip.exe') (Join-Path $ws 'SmartZip.exe') -Force
Copy-Item -LiteralPath (Join-Path $packagePath '7-zip') (Join-Path $ws '7-zip') -Recurse -Force
$exe = Join-Path $ws 'SmartZip.exe'
$sz7 = Join-Path $ws '7-zip\7z.exe'
$local = Join-Path $ws 'localappdata'
New-Item -ItemType Directory -Path $local -Force | Out-Null
$enc = New-Object System.Text.UTF8Encoding($false)

$ini = @"
[set]
zipDir=$ws\7-zip
icon=
autoUpdate=0
resultNotify=0
openFolderAfter=0
mojibakeFix=0
winrarFallback=0
bsdtarFallback=0
extractToSameNameFolder=0
extractPrecheck=0
copyTo=0
delSource=0
delWhenHasPass=0
partSkip=0
logLevel=5
cmdLog=1
embeddedAuto=1
"@
[IO.File]::WriteAllText((Join-Path $ws 'SmartZip.ini'), $ini + "`r`n", $enc)

$src = Join-Path $ws 'src'
New-Item -ItemType Directory -Path $src -Force | Out-Null
$fixtures = Join-Path $OutDir 'fixtures'
New-Item -ItemType Directory -Path $fixtures -Force | Out-Null

function New-Fixture([string]$name, [scriptblock]$create) {
    $dir = Join-Path $src $name
    New-Item -ItemType Directory -Path $dir -Force | Out-Null
    Push-Location $dir
    try { & $create $dir } finally { Pop-Location }
}

function Run-7z([string[]]$argsList) {
    $out = & $sz7 @argsList 2>&1
    if ($LASTEXITCODE -ne 0) { throw ("7z failed: " + ($argsList -join ' ') + "`n" + ($out -join "`n")) }
}

# 1) only an empty folder, 7z / zip / rar
New-Fixture 'empty7z' { param($d) New-Item -ItemType Directory -Path (Join-Path $d 'emptydir') -Force | Out-Null; Run-7z @('a','-t7z',(Join-Path $fixtures 'empty_dir.7z'),'emptydir') }
New-Fixture 'emptyzip' { param($d) New-Item -ItemType Directory -Path (Join-Path $d 'emptydir') -Force | Out-Null; Run-7z @('a','-tzip',(Join-Path $fixtures 'empty_dir.zip'),'emptydir') }
$haveRar = Test-Path -LiteralPath $Rar
if ($haveRar) {
    New-Fixture 'emptyrar' {
        param($d)
        New-Item -ItemType Directory -Path (Join-Path $d 'emptydir') -Force | Out-Null
        & $Rar a -idq (Join-Path $fixtures 'empty_dir.rar') 'emptydir' | Out-Null
        if ($LASTEXITCODE -ne 0 -or !(Test-Path (Join-Path $fixtures 'empty_dir.rar'))) { throw 'Rar.exe failed to create empty_dir.rar' }
    }
}

# 2) nested empty directories
New-Fixture 'nested' { param($d) New-Item -ItemType Directory -Path (Join-Path $d 'nested\a\b') -Force | Out-Null; Run-7z @('a','-tzip',(Join-Path $fixtures 'nested_empty.zip'),'nested') }

# 3) only a 0-byte file inside a folder (must extract and keep the empty file)
New-Fixture 'zerofolder' {
    param($d)
    New-Item -ItemType Directory -Path (Join-Path $d 'sub') -Force | Out-Null
    [IO.File]::WriteAllBytes((Join-Path $d 'sub\empty.txt'), [byte[]]@())
    Run-7z @('a','-tzip',(Join-Path $fixtures 'zero_in_folder.zip'),'sub')
}

# 4) only a 0-byte file at top level
New-Fixture 'zerotop' {
    param($d)
    [IO.File]::WriteAllBytes((Join-Path $d 'empty.txt'), [byte[]]@())
    Run-7z @('a','-tzip',(Join-Path $fixtures 'zero_top.zip'),'empty.txt')
}

# 5) a valid archive with zero entries (empty zip)
New-Fixture 'trueempty' {
    param($d)
    New-Item -ItemType Directory -Path (Join-Path $d 'emptysrc') -Force | Out-Null
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    [IO.Compression.ZipFile]::CreateFromDirectory((Join-Path $d 'emptysrc'), (Join-Path $fixtures 'true_empty.zip'))
}

# 6) corrupt archive: truncated zip with one file entry (must still fail)
New-Fixture 'corrupt' {
    param($d)
    Set-Content -LiteralPath (Join-Path $d 'payload.txt') -Value ('x' * 64) -Encoding ASCII
    Run-7z @('a','-tzip',(Join-Path $fixtures 'good_for_corrupt.zip'),'payload.txt')
    $bytes = [IO.File]::ReadAllBytes((Join-Path $fixtures 'good_for_corrupt.zip'))
    $cut = New-Object byte[] 60
    [Array]::Copy($bytes, 0, $cut, 0, [Math]::Min(30, $bytes.Length))
    $junk = [Text.Encoding]::ASCII.GetBytes('NOT-A-VALID-ZIP-TAIL-DATA-0123456789')
    [Array]::Copy($junk, 0, $cut, 30, [Math]::Min($junk.Length, 30))
    [IO.File]::WriteAllBytes((Join-Path $fixtures 'corrupt.zip'), $cut)
}

$failed = 0
function Report([string]$name, [bool]$ok, [string]$detail) {
    $label = if ($ok) { 'PASS' } else { 'FAIL' }
    Write-Output "CASE|$name|$label|$detail"
    if (!$ok) { $script:failed++ }
}

function Invoke-Extract([string]$name, [string]$archive, [bool]$expectSuccess, [string]$needFile = '') {
    $outDir = Join-Path $OutDir ('out-' + $name)
    New-Item -ItemType Directory -Path $outDir -Force | Out-Null
    $resPath = Join-Path $outDir ('result-' + $name + '.json')
    if (Test-Path $resPath) { Remove-Item -LiteralPath $resPath -Force }
    $argLine = 'x --notify=off --open-folder=off --output="' + $outDir + '" --result="' + $resPath + '" "' + $archive + '"'
    $oldLocal = $env:LOCALAPPDATA
    $env:LOCALAPPDATA = $local
    try {
        $p = Start-Process -FilePath $exe -ArgumentList $argLine -WorkingDirectory $ws -PassThru -WindowStyle Hidden
        $exited = $p.WaitForExit(30000)
        if (-not $exited) { try { $p.Kill() } catch {} }
    } finally { $env:LOCALAPPDATA = $oldLocal }
    $code = if ($exited) { $p.ExitCode } else { 'TIMEOUT' }
    $status = ''
    $messages = ''
    if (Test-Path $resPath) {
        try {
            $json = Get-Content -LiteralPath $resPath -Raw -Encoding UTF8 | ConvertFrom-Json
            $status = [string]$json.status
            $msgs = @()
            foreach ($task in @($json.tasks)) {
                foreach ($e in @($task.errors)) { if ($e.message) { $msgs += [string]$e.message } }
            }
            $messages = ($msgs -join ' ; ')
        } catch { $status = 'PARSE_ERROR' }
    }
    $files = @(Get-ChildItem -LiteralPath $outDir -Recurse -Force -File -ErrorAction SilentlyContinue | Where-Object { $_.Name -ne ('result-' + $name + '.json') })
    $hasNeed = $false
    if ($needFile) {
        $hasNeed = @($files | Where-Object { $_.Name -eq $needFile -and $_.Length -eq 0 }).Count -gt 0
    }
    $ok = $false
    if ($expectSuccess) {
        $ok = $exited -and ($code -eq 0) -and ($status -eq 'ok') -and ($messages -eq '') -and (!$needFile -or $hasNeed)
    } else {
        $ok = $exited -and ($code -ne 0) -and ($status -eq 'failed') -and ($messages -ne '')
    }
    $detail = "exit=$code status=$status files=$($files.Count) need=${needFile}:$hasNeed"
    if ($messages) { $detail += " errors=$messages" }
    Report $name $ok $detail
}

Invoke-Extract 'empty_folder_7z' (Join-Path $fixtures 'empty_dir.7z') $true
Invoke-Extract 'empty_folder_zip' (Join-Path $fixtures 'empty_dir.zip') $true
if ($haveRar) { Invoke-Extract 'empty_folder_rar' (Join-Path $fixtures 'empty_dir.rar') $true }
else { Write-Output 'CASE|empty_folder_rar|SKIP|Rar.exe not found' }
Invoke-Extract 'nested_empty_dirs_zip' (Join-Path $fixtures 'nested_empty.zip') $true
Invoke-Extract 'zero_byte_in_folder' (Join-Path $fixtures 'zero_in_folder.zip') $true 'empty.txt'
Invoke-Extract 'zero_byte_top' (Join-Path $fixtures 'zero_top.zip') $true 'empty.txt'
Invoke-Extract 'true_empty_zip' (Join-Path $fixtures 'true_empty.zip') $true
Invoke-Extract 'corrupt_still_fails' (Join-Path $fixtures 'corrupt.zip') $false

if ($failed) { exit 1 }
