[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Version
)

$ErrorActionPreference = 'Stop'
$notesPath = Join-Path (Split-Path -Parent $PSScriptRoot) 'packaging/更新说明.txt'
$source = (Get-Content -LiteralPath $notesPath -Raw -Encoding UTF8) -replace '\r\n?', "`n"
$headings = [regex]::Matches($source, '(?m)^={3,}[ \t]*\nSmartZip[ \t]+(?<version>\d[^\n]*)\n={3,}[ \t]*(?:\n|$)')
if ($headings.Count -eq 0 -or $headings[0].Groups['version'].Value.Trim() -cne $Version) {
    throw "Add SmartZip $Version as the first section in packaging/更新说明.txt."
}

$start = $headings[0].Index + $headings[0].Length
$end = if ($headings.Count -gt 1) { $headings[1].Index } else { $source.Length }
$notes = $source.Substring($start, $end - $start).Trim()
if ($notes -notmatch '(?m)^[ \t]*-[ \t]+\S') {
    throw "Describe the changes in the SmartZip $Version section in packaging/更新说明.txt."
}

$notes
