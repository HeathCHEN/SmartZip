# SmartZip 测试统一隔离：所有 tools/test-*.ps1、tools/selftest*.ps1、tools/run-regression.ps1 入口调用。
# 把 LOCALAPPDATA/TEMP/TMP 指向临时隔离根，确保测试中的 SmartZip.exe 不会把预览缓存/任务结果缓存
# 写进真实用户目录 %LOCALAPPDATA%\SmartZip\PreviewCache，也不会留下测试残留。
# 通过 SMARTZIP_TEST_ISOLATION=1 标记已隔离环境，避免子脚本重复创建隔离根。
function Initialize-TestIsolation {
    param(
        [string]$Name = 'test',
        [string]$Root = ''
    )
    if ($env:SMARTZIP_TEST_ISOLATION -eq '1' -and $env:SMARTZIP_TEST_ISOLATED_ROOT -and
        (Test-Path -LiteralPath (Join-Path $env:SMARTZIP_TEST_ISOLATED_ROOT 'localappdata'))) {
        return $env:SMARTZIP_TEST_ISOLATED_ROOT
    }
    $base = [IO.Path]::GetTempPath()
    if (!$base) { $base = $env:TEMP }
    if (!$base) { $base = [IO.Path]::GetTempPath() }
    $safeName = ($Name -replace '[^A-Za-z0-9_.-]', '_')
    if (!$safeName) { $safeName = 'test' }
    $isoBase = Join-Path $base 'SmartZipTestIsolation'
    # 清理 1 天前的历史隔离目录，避免临时目录无限累积（本进程退出不依赖事件钩子）。
    try {
        if (Test-Path -LiteralPath $isoBase) {
            $cutoff = (Get-Date).AddDays(-1)
            Get-ChildItem -LiteralPath $isoBase -Directory -ErrorAction SilentlyContinue |
                Where-Object { $_.LastWriteTime -lt $cutoff } |
                ForEach-Object { Remove-Item -LiteralPath $_.FullName -Recurse -Force -ErrorAction SilentlyContinue }
        }
    } catch { }
    if (!$Root) {
        $Root = Join-Path $isoBase ($safeName + '-' + (Get-Date -Format 'yyyyMMdd_HHmmss') + '-' + $PID)
    }
    $Root = [IO.Path]::GetFullPath($Root)
    $local = Join-Path $Root 'localappdata'
    $temp = Join-Path $Root 'temp'
    foreach ($d in @($Root, $local, $temp)) {
        New-Item -ItemType Directory -Path $d -Force | Out-Null
    }
    $env:LOCALAPPDATA = $local
    $env:TEMP = $temp
    $env:TMP = $temp
    $env:SMARTZIP_TEST_ISOLATION = '1'
    $env:SMARTZIP_TEST_ISOLATED_ROOT = $Root
    return $Root
}
