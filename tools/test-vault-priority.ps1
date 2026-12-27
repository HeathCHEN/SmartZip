# Targeted headless check (item 226):
#   1. The whole password library (last pass / clipboard / vault entries) is always tried
#      before the dictionary, and a correct password in the vault's first entry matches
#      without the dictionary ever being started.
#   2. ProbeCache resume records may skip dictionary entries, but never vault entries.
#   3. With password vault protection disabled, task records and log.txt / cmdLog.txt
#      keep plaintext passwords (no hard-coded *** redaction).
# Uses synthetic vaults/archives only; never reads the real user vault.
param(
    [Parameter(Mandatory)][string]$Package,
    [string]$OutDir = ''
)
$ErrorActionPreference = 'Stop'
# 统一隔离 LOCALAPPDATA/TEMP，测试不得写入真实用户预览缓存目录。
. (Join-Path $PSScriptRoot 'isolate-test-env.ps1')
$null = Initialize-TestIsolation -Name 'test-vault-priority'
# 测试夹具删除走永久删除，避免污染真实回收站（产品正常运行时无此变量）。
$env:SMARTZIP_TEST_PERMANENT_DELETE = '1'
$packagePath = (Resolve-Path -LiteralPath $Package).Path
if (!$OutDir) { $OutDir = Join-Path ([IO.Path]::GetTempPath()) ('sz-vault-priority-' + [guid]::NewGuid().ToString('N')) }
$OutDir = [IO.Path]::GetFullPath($OutDir)
if (Test-Path -LiteralPath $OutDir) { Remove-Item -LiteralPath $OutDir -Recurse -Force }
New-Item -ItemType Directory -Path $OutDir -Force | Out-Null

$ws = Join-Path $OutDir 'workspace'
New-Item -ItemType Directory -Path $ws -Force | Out-Null
Copy-Item -LiteralPath (Join-Path $packagePath 'SmartZip.exe') (Join-Path $ws 'SmartZip.exe') -Force
Copy-Item -LiteralPath (Join-Path $packagePath '7-zip') (Join-Path $ws '7-zip') -Recurse -Force
$exe = Join-Path $ws 'SmartZip.exe'
$sz7 = Join-Path $ws '7-zip\7z.exe'
$archDir = Join-Path $ws 'arch'
New-Item -ItemType Directory -Path $archDir -Force | Out-Null
$local = Join-Path $ws 'localappdata'
New-Item -ItemType Directory -Path $local -Force | Out-Null
$enc = New-Object System.Text.UTF8Encoding($false)
$inv = [Globalization.CultureInfo]::InvariantCulture

Add-Type @'
using System;
using System.Text;
public static class SmartZipVaultTestCrc {
    static uint[] table;
    static SmartZipVaultTestCrc() {
        table = new uint[256];
        for (uint i = 0; i < 256; i++) {
            uint c = i;
            for (int k = 0; k < 8; k++) c = ((c & 1) != 0) ? (0xEDB88320u ^ (c >> 1)) : (c >> 1);
            table[i] = c;
        }
    }
    static uint Raw(byte[] data, uint init) {
        uint crc = init;
        foreach (byte b in data) crc = table[(crc ^ b) & 0xFF] ^ (crc >> 8);
        return crc;
    }
    static uint Rtl(byte[] data, uint init) { return ~Raw(data, ~init); }
    public static string Hash64(string text) {
        byte[] bytes = Encoding.Unicode.GetBytes(text);
        uint h1 = Rtl(bytes, 0);
        uint h2 = Rtl(bytes, 0xFFFFFFFFu);
        return h1.ToString("x8") + h2.ToString("x8");
    }
}
'@

function Get-ArchiveKey([string]$path) {
    $item = Get-Item -LiteralPath $path
    $mtime = $item.LastWriteTime.ToString('yyyyMMddHHmmss', $inv)
    return [SmartZipVaultTestCrc]::Hash64($path + '|' + $item.Length + '|' + $mtime)
}

function Write-ProbeCache([string]$path, [string[]]$hashes) {
    $key = Get-ArchiveKey $path
    $probeDir = Join-Path $local 'SmartZip\Probe'
    New-Item -ItemType Directory -Path $probeDir -Force | Out-Null
    $text = "v1`nkey=$key`nmode=exact`ncapacity=100`ncount=$($hashes.Count)`ndata`n"
    foreach ($h in $hashes) { $text += $h + "`n" }
    [IO.File]::WriteAllText((Join-Path $probeDir ($key + '.txt')), $text, $enc)
}

function Reset-ProbeCache {
    $probeDir = Join-Path $local 'SmartZip\Probe'
    if (Test-Path -LiteralPath $probeDir) { Remove-Item -LiteralPath $probeDir -Recurse -Force }
}

function New-Fixture([string]$name, [string]$password) {
    $payload = Join-Path $archDir 'secret.txt'
    Set-Content -LiteralPath $payload -Value ('payload-' + $name) -Encoding ASCII
    $zip = Join-Path $archDir ($name + '.zip')
    & $sz7 a -tzip ('-p' + $password) $zip $payload | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "7z create failed for $name" }
    Remove-Item -LiteralPath $payload -Force
    return $zip
}

function Write-Ini([string]$vaultFirst, [string]$vaultSecond, [string]$lastPass, [string]$dictFile) {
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
delSource=0
delWhenHasPass=0
copyTo=0
extractToSameNameFolder=0
extractPrecheck=0
parallel=0
logLevel=5
cmdLog=1
passProbe=1
passProbeThreads=0
passDictFile=$dictFile
addDir2Pass=0
dynamicPassSort=1
autoAddPass=0
hideRunSize=999999

[password]
1=$vaultFirst
2=$vaultSecond
[passwordSort]
1=0
2=0
[temp]
lastPass=$lastPass
"@
    [IO.File]::WriteAllText((Join-Path $ws 'SmartZip.ini'), $ini + "`r`n", $enc)
}

function Write-Dictionary([string]$path, [int]$count, [string]$prefix, [int]$correctLine = 0, [string]$correct = '') {
    $lines = New-Object System.Collections.Generic.List[string]
    for ($i = 1; $i -le $count; $i++) {
        if ($correctLine -gt 0 -and $i -eq $correctLine) { $lines.Add($correct) }
        else { $lines.Add($prefix + $i.ToString('0000')) }
    }
    [IO.File]::WriteAllLines($path, $lines, $enc)
}

function Invoke-Case([string]$name, [string]$zip, [int]$threads, [int]$timeoutSec = 45) {
    $iniPath = Join-Path $ws 'SmartZip.ini'
    $text = [IO.File]::ReadAllText($iniPath)
    $text = [regex]::Replace($text, '(?m)^passProbeThreads=.*$', 'passProbeThreads=' + $threads)
    [IO.File]::WriteAllText($iniPath, $text, $enc)
    foreach ($f in 'SmartZip.log','log.txt','cmdLog.txt') {
        $p = Join-Path $ws $f
        if (Test-Path -LiteralPath $p) { Remove-Item -LiteralPath $p -Force }
    }
    $out = Join-Path $OutDir ('out-' + $name)
    if (Test-Path -LiteralPath $out) { Remove-Item -LiteralPath $out -Recurse -Force }
    New-Item -ItemType Directory -Path $out -Force | Out-Null
    $argLine = 'x --notify=off --open-folder=off --output="' + $out + '" "' + $zip + '"'
    $p = Start-Process -FilePath $exe -ArgumentList $argLine -WorkingDirectory $ws -PassThru -WindowStyle Hidden
    $exited = $p.WaitForExit($timeoutSec * 1000)
    if (-not $exited) { try { $p.Kill() } catch {} }
    Start-Sleep -Milliseconds 250
    $code = if ($exited) { $p.ExitCode } else { 'TIMEOUT' }
    $cmdLog = ''
    $cmdPath = Join-Path $ws 'cmdLog.txt'
    if (Test-Path -LiteralPath $cmdPath) { $cmdLog = [IO.File]::ReadAllText($cmdPath, [Text.Encoding]::UTF8) }
    $logText = ''
    $logPath = Join-Path $ws 'log.txt'
    if (Test-Path -LiteralPath $logPath) { $logText = [IO.File]::ReadAllText($logPath, [Text.Encoding]::UTF8) }
    $taskLog = ''
    $taskPath = Join-Path $ws 'SmartZip.log'
    if (Test-Path -LiteralPath $taskPath) { $taskLog = [IO.File]::ReadAllText($taskPath, [Text.Encoding]::UTF8) }
    $extracted = Test-Path -LiteralPath (Join-Path $out 'secret.txt')
    return [pscustomobject]@{ Exited = $exited; Code = $code; Extracted = $extracted; CmdLog = $cmdLog; Log = $logText; TaskLog = $taskLog }
}

$oldLocal = $env:LOCALAPPDATA
$env:LOCALAPPDATA = $local
$failed = 0
function Report([string]$name, [bool]$ok, [string]$detail) {
    $label = if ($ok) { 'PASS' } else { 'FAIL' }
    if (!$ok) { $script:failed++ }
    Write-Output ('CASE|' + $name + '|' + $label + '|' + $detail)
}

try {
    $vaultCorrect = 'VaultFirst#26'
    $dictCorrect = 'DictCorrect#26'
    $dictPath = Join-Path $archDir 'dict.txt'
    Write-Dictionary $dictPath 400 'dict-sentinel-' 0 ''

    # Case A: unprotected vault, correct password is the FIRST vault entry; concurrency limit (8)
    # is larger than the number of vault candidates, so the old implementation started dictionary
    # probes in the same batch. The fixed implementation must match in the vault phase alone.
    Reset-ProbeCache
    $zipA = New-Fixture 'vault_first' $vaultCorrect
    Write-Ini $vaultCorrect 'wrong-vault-2' 'wrong-last' $dictPath
    $r = Invoke-Case 'vault_first_hits_before_dictionary' $zipA 8
    $probes = ([regex]::Matches($r.CmdLog, '(?m)^.+ t -bsp1 .*$')).Count
    $ok = $r.Exited -and ($r.Code -eq 0) -and $r.Extracted -and
        ($r.CmdLog -match [regex]::Escape('-p' + $vaultCorrect)) -and
        ($r.CmdLog -notmatch '-pdict-sentinel-') -and
        ($r.CmdLog -notmatch '-p\*\*\*') -and
        ($r.CmdLog -notmatch '匹配:\s*\*\*\*') -and
        ($r.Log -notmatch '-p\*\*\*') -and
        ($r.Log -notmatch '匹配:\s*\*\*\*') -and
        ($r.TaskLog -match ('(?m)^  密码: ' + [regex]::Escape($vaultCorrect) + '\s*$'))
    Report 'vault_first_hits_before_dictionary' $ok ('exit=' + $r.Code + ' extracted=' + $r.Extracted + ' probeCmds=' + $probes + ' dictStarted=' + [bool]($r.CmdLog -match '-pdict-sentinel-'))

    # Case B: correct password is only in the dictionary (line 7); serial probing makes the
    # candidate order explicit. Every vault candidate must be probed before any dictionary line.
    Reset-ProbeCache
    $zipB = New-Fixture 'dict_only' $dictCorrect
    Write-Dictionary $dictPath 30 'dict-sentinel-' 7 $dictCorrect
    Write-Ini 'wrong-vault-1' 'wrong-vault-2' 'wrong-last' $dictPath
    $r = Invoke-Case 'dictionary_only_after_vault' $zipB 1
    $idxLast = $r.CmdLog.IndexOf('-pwrong-last')
    $idxV1 = $r.CmdLog.IndexOf('-pwrong-vault-1')
    $idxV2 = $r.CmdLog.IndexOf('-pwrong-vault-2')
    $idxFirstDict = $r.CmdLog.IndexOf('-pdict-sentinel-0001')
    $idxCorrect = $r.CmdLog.IndexOf('-p' + $dictCorrect)
    $orderOK = ($idxLast -ge 0) -and ($idxV1 -gt $idxLast) -and ($idxV2 -gt $idxV1) -and
        ($idxFirstDict -gt $idxV2) -and ($idxCorrect -gt $idxFirstDict)
    $ok = $r.Exited -and ($r.Code -eq 0) -and $r.Extracted -and $orderOK -and
        ($r.CmdLog -match ('匹配: ' + [regex]::Escape($dictCorrect))) -and
        ($r.CmdLog -match '-pdict-sentinel-0002') -and
        ($r.CmdLog -notmatch '-pdict-sentinel-0008') -and
        ($r.TaskLog -match ('(?m)^  密码: ' + [regex]::Escape($dictCorrect) + '\s*$'))
    Report 'dictionary_only_after_vault' $ok ('exit=' + $r.Code + ' extracted=' + $r.Extracted + ' order=' + $idxLast + ',' + $idxV1 + ',' + $idxV2 + ',' + $idxFirstDict + ',' + $idxCorrect)

    # Case C: stale ProbeCache entry marks the vault-first correct password as already tried/failed.
    # Vault candidates must never be skipped by ProbeCache, so extraction still succeeds.
    Reset-ProbeCache
    $zipC = New-Fixture 'cached_vault' $vaultCorrect
    Write-Dictionary $dictPath 100 'dict-sentinel-' 0 ''
    Write-ProbeCache $zipC @([SmartZipVaultTestCrc]::Hash64($vaultCorrect))
    Write-Ini $vaultCorrect 'wrong-vault-2' 'wrong-last' $dictPath
    $r = Invoke-Case 'probe_cache_never_skips_vault' $zipC 8
    $ok = $r.Exited -and ($r.Code -eq 0) -and $r.Extracted -and
        ($r.CmdLog -match [regex]::Escape('-p' + $vaultCorrect)) -and
        ($r.CmdLog -notmatch '-pdict-sentinel-')
    Report 'probe_cache_never_skips_vault' $ok ('exit=' + $r.Code + ' extracted=' + $r.Extracted + ' vaultTried=' + [bool]($r.CmdLog -match [regex]::Escape('-p' + $vaultCorrect)))

    # Case D: ProbeCache still resumes dictionary searching (skips cached dictionary lines 1-4)
    # only after all vault candidates have been tried.
    Reset-ProbeCache
    $zipD = New-Fixture 'dict_resume' $dictCorrect
    Write-Dictionary $dictPath 20 'dict-sentinel-' 5 $dictCorrect
    $seeded = @()
    for ($i = 1; $i -le 4; $i++) { $seeded += [SmartZipVaultTestCrc]::Hash64('dict-sentinel-' + $i.ToString('0000')) }
    Write-ProbeCache $zipD $seeded
    Write-Ini 'wrong-vault-1' 'wrong-vault-2' 'wrong-last' $dictPath
    $r = Invoke-Case 'dictionary_resume_after_vault' $zipD 1
    $idxV1 = $r.CmdLog.IndexOf('-pwrong-vault-1')
    $idxFirstDict = $r.CmdLog.IndexOf('-p' + $dictCorrect)
    $ok = $r.Exited -and ($r.Code -eq 0) -and $r.Extracted -and
        ($idxV1 -ge 0) -and ($idxFirstDict -gt $idxV1) -and
        ($r.CmdLog -notmatch '-pdict-sentinel-0001') -and
        ($r.TaskLog -match '密码续跑: 跳过 4 个试过的密码')
    Report 'dictionary_resume_after_vault' $ok ('exit=' + $r.Code + ' extracted=' + $r.Extracted + ' resumeLog=' + [bool]($r.TaskLog -match '密码续跑: 跳过 4 个试过的密码') + ' firstDictSkipped=' + ($r.CmdLog -notmatch '-pdict-sentinel-0001'))
} finally {
    $env:LOCALAPPDATA = $oldLocal
}

if ($failed) { exit 1 }
