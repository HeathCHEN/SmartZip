# 从 ui\LocalizationStrings.tsv + ui\LocalizationExtra.tsv 重新生成 ui\LocalizationStrings.ahk，
# 供 AHK 侧 LocTr() 使用（与设置窗口 WPF 资源保持同一套中英词条）。
param([string]$RepoRoot = '')
$ErrorActionPreference = 'Stop'
if (!$RepoRoot) { $RepoRoot = Split-Path -Parent $PSScriptRoot }
$files = @(
    (Join-Path $RepoRoot 'ui\LocalizationStrings.tsv'),
    (Join-Path $RepoRoot 'ui\LocalizationExtra.tsv')
)
function Unescape-Loc([string]$s) {
    return $s.Replace('\n', "`n").Replace('\r', "`r").Replace('\t', "`t")
}
$map = @{}
foreach ($file in $files) {
    if (!(Test-Path -LiteralPath $file)) { continue }
    foreach ($line in [IO.File]::ReadAllLines($file, [Text.Encoding]::UTF8)) {
        if ($line.Trim() -eq '' -or $line.StartsWith('#')) { continue }
        $parts = $line -split "`t", 2
        if ($parts.Count -lt 2) { continue }
        $k = Unescape-Loc $parts[0]
        $v = Unescape-Loc $parts[1]
        if ($k -and $v) { $map[$k] = $v }
    }
}
$lines = New-Object System.Collections.Generic.List[string]
$lines.Add('; 自动生成：由 ui/LocalizationStrings.tsv + ui/LocalizationExtra.tsv 合并，供 ui/Localization.ahk 的 LocTr 使用。')
$lines.Add('; 修改资源后请运行 tools/update-localization.ps1 重建本文件。')
$lines.Add('LocMap := Map(')
$items = @($map.GetEnumerator() | Sort-Object Key)
for ($i = 0; $i -lt $items.Count; $i++) {
    $k = $items[$i].Key
    $v = $items[$i].Value
    $kEsc = $k.Replace('`', '``').Replace('"', '`"').Replace("`r", '`r').Replace("`n", '`n').Replace("`t", '`t')
    $vEsc = $v.Replace('`', '``').Replace('"', '`"').Replace("`r", '`r').Replace("`n", '`n').Replace("`t", '`t')
    $comma = if ($i -lt $items.Count - 1) { ',' } else { '' }
    $lines.Add(('    "' + $kEsc + '", "' + $vEsc + '"' + $comma))
}
$lines.Add(')')
$out = Join-Path $RepoRoot 'ui\LocalizationStrings.ahk'
[IO.File]::WriteAllLines($out, $lines, (New-Object System.Text.UTF8Encoding($true)))
Write-Output ("Generated $out with $($items.Count) entries")
