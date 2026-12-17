# SmartZip 命令行说明（供 AI Agent 使用）

SmartZip 是 Windows 上的压缩和解压工具。请使用与本文件同目录的 `SmartZip.exe`，将示例中的文件路径替换为用户要处理的实际路径。

## 命令

| 操作 | 命令格式 | 行为 |
| --- | --- | --- |
| 智能解压 | `SmartZip.exe x [选项...] "压缩包路径" ["其他压缩包路径" ...]` | 每个压缩包独立处理，同一组参数应用于所有输入。 |
| 创建压缩包 | `SmartZip.exe a [选项...] "文件或文件夹路径" ["其他路径" ...]` | 可以传入多个文件或文件夹。全部是文件夹时，每个文件夹单独打包。 |
| 独立复制 | `SmartZip.exe copy "--to=目标目录" ["--result=结果文件.json"] "源路径" ["其他路径" ...]` | 复制指定文件或文件夹，保留源。目标不存在时尝试创建，重名时添加编号。 |
| 用 7-Zip 打开 | `SmartZip.exe o "压缩包路径"` | 在桌面打开 7-Zip。传入普通文件或文件夹时，可能会先创建压缩包。 |
| 指定文件名编码解压 | `SmartZip.exe xc "压缩包路径"` | 在桌面弹出文件名编码选择窗口，由用户选择后继续。 |
| 检查压缩包 | `SmartZip.exe t [选项...] "压缩包路径" ["其他压缩包路径" ...]` | 只校验完整性和分卷，不解压；缺卷时在错误信息里给出缺失的分卷文件名。 |

`t` 检查时只读取压缩包并做完整性/分卷校验，不解压、不修改文件。可用 `--notify=off` 关闭结果弹窗，用 `--result=结果文件.json` 读取每个输入的状态和错误原因。

方括号内是可选参数。选项写在操作名称后、文件路径前，格式为 `--选项=值`。路径优先用绝对路径。含空格的选项和路径分别用双引号包起来，例如 `"--output=C:\Output Files"`。可用 `--` 标记选项结束。

## 解压选项 `x`

参数只影响本次任务。省略的选项沿用 SmartZip 设置。命令中可以同时指定多个选项。

| 选项 | 行为 |
| --- | --- |
| `--nested=off` / `single` / `top` / `all` | `off` 只解外层。`single` 继续解压单文件结果。`top` 继续解压输出文件夹顶层的压缩包。`all` 同时开启后两种行为。已检查的内层结果可以继续向下解压。 |
| `--as-ext=zip` | 为外层输入临时使用指定后缀后解压，适合装在 `.mp4`、`.bin` 等后缀里的压缩包。支持 `.tar.gz` 这类双段后缀。参数保持原包的后缀，是否回收原包由 `--source` 或设置决定。分卷请保留原始文件名并从第一卷开始。 |
| `--rename-ext=mp+3:zip` | 解压后把结果中的 `.mp+3` 改为 `.zip`。可重复，亦可与 `--nested=all` 一起用。改成压缩后缀时会验证文件内容。 |
| `--output=目录` / `source` | 保存到已存在的绝对目录，或将每个结果保存到各自原包所在目录。 |
| `--layout=smart` / `archive-name` / `archive-file-name` / `direct` | `smart` 按内容安排结果。`archive-name` 为 `sample.zip` 建 `sample` 文件夹。`archive-file-name` 为它建 `sample.zip` 文件夹。`direct` 把包内顶层项目直接放入目标目录，保留包内子目录结构。 |
| `--folder-name=整理结果` | 把解压结果放进自定义名称的文件夹。路径重名时会追加编号。 |
| `--folder=on` / `off` | 兼容写法，分别等同于 `--layout=archive-name` 和 `--layout=smart`。`--folder`、`--layout`、`--folder-name` 任选其一。 |
| `--code-page=编号` | 直接指定文件名编码，例如简体中文 `936`、繁体中文 `950`、日文 `932`、韩文 `949`、UTF-8 `65001`。 |
| `--rules=on` / `off` | 开启或关闭设置中的排除、删除和重命名规则。仍可用命令参数添加本次规则。 |
| `--exclude-ext=tmp` / `--exclude-name=广告` | 使用 7-Zip 提取时跳过指定扩展名或名称包含指定文字的项目。两项均可重复。 |
| `--copy-to=目录` / `off` | 将结果复制到指定绝对目录，或关闭本次复制。SmartZip 会尝试创建缺失的复制目标。 |
| `--copy-source=keep` / `delete` | 复制成功后保留或删除原解压位置中的本次产物。 |
| `--source=keep` / `delete` / `delete-if-password` | 保留外层原包、按成功条件回收原包，或只回收成功使用密码解开的原包。 |
| `--fallback=none` / `bsdtar` / `winrar` / `both` | 设置 7-Zip 失败后可用的备用引擎。`both` 先试 bsdtar，再试 WinRAR 或 UnRAR。 |
| `--parallel=0` 到 `64` | 限制本次批量解压中同时处理的外层压缩包数量。`1` 逐个处理，`0` 同时启动所有输入。 |
| `--precheck=on` / `off` | 是否在解压 20 MB 以上的压缩包前检查目标盘和临时盘剩余空间。空间不足时交互模式会询问，`--result` 等非交互模式会直接报错。 |
| `--notify=on` / `off` | 控制任务结束时的结果提示。密码或复制确认等操作仍可能需要用户参与。 |
| `--open-folder=on` / `off` | 控制成功后是否打开结果文件夹。 |
| `--mojibake=on` / `off` | 控制检测到乱码时是否自动还原文件名（无法判断时打开修复软件）。 |

已有文件或文件夹占用目标名称时，SmartZip 会使用带编号的新路径。例如在原包同目录使用 `archive-file-name`，`sample.zip` 已被原包占用，结果文件夹会叫 `sample.zip_1`。

## 压缩选项 `a`

| 选项 | 行为 |
| --- | --- |
| `--format=zip` / `7z` / `tar` | 本次使用的格式。zip 兼容性最好，7z 压缩率更高，tar 只打包不压缩。 |
| `--level=0` 到 `9` | 本次使用指定压缩级别，`0` 只打包。 |
| `--password=密码` | 用密码加密压缩包。zip 使用 AES-256；7z 可配合 `--encrypt-header` 加密文件名。 |
| `--encrypt-header=on` / `off` | 仅 7z：是否把文件名也加密。 |
| `--method=lzma2` / `zstd` / `brotli` / `lz4` / `lz5` | 仅 7z：指定压缩算法。zstd 等由内置 7-Zip ZS 提供。 |
| `--volume=100m` | 分卷大小，可用 b/k/m/g 结尾；留空不分卷。产物命名为 `资料.zip.001` 等。 |
| `--solid=on` / `off` | 仅 7z：是否使用固实压缩。 |
| `--threads=0` 到 `64` | 压缩线程数，`0` 表示自动。 |
| `--exclude-ext=tmp` / `--exclude-name=node_modules` | 压缩时跳过指定扩展名或名称包含指定文字的项目。两项均可重复。 |
| `--delete-source=on` / `off` | 压缩成功后删除源文件（7-Zip `-sdel`，不进入回收站）。 |
| `--output=目录` | 将新压缩包保存在已存在的绝对目录。 |
| `--name=delivery` | 指定压缩包基本名称，SmartZip 会附加格式后缀。使用这个选项时，多个需要单独打包的文件夹应分开调用。 |

## PowerShell 示例

从本文件所在目录运行以下命令，或把 `$smartZip` 设置为实际的 `SmartZip.exe` 绝对路径。根据用户的任务选择对应命令执行。

```powershell
$smartZip = Join-Path (Get-Location).Path 'SmartZip.exe'
$archive = 'C:\资料\待解压.zip'
$file = 'C:\资料\报告.txt'
$folder = 'C:\资料\图片'

# 智能解压，等待处理完成
Start-Process -FilePath $smartZip -ArgumentList ('x "{0}"' -f $archive) -Wait

# 在原包旁边创建同名文件夹，复制一份到指定目录
Start-Process -FilePath $smartZip -ArgumentList ('x --output=source --layout=archive-name --source=keep --copy-source=keep "--copy-to=D:\Backup" "{0}"' -f $archive) -Wait

# 改内层文件后缀并继续解压，指定输出位置，保留外层原包
$output = 'C:\Output Files'
Start-Process -FilePath $smartZip -ArgumentList ('x --nested=all --rename-ext=mp+3:zip --source=keep "--output={0}" "{1}"' -f $output, $archive) -Wait

# 用临时 ZIP 后缀处理外层文件
$download = 'C:\docs\download.mp4'
Start-Process -FilePath $smartZip -ArgumentList ('x --as-ext=zip --source=keep "{0}"' -f $download) -Wait

# 将一个文件和一个文件夹打包，等待处理完成
Start-Process -FilePath $smartZip -ArgumentList ('a --format=7z --level=7 "{0}" "{1}"' -f $file, $folder) -Wait

# 在桌面打开压缩包
Start-Process -FilePath $smartZip -ArgumentList ('o "{0}"' -f $archive)

# 在桌面选择文件名编码后解压
Start-Process -FilePath $smartZip -ArgumentList ('xc "{0}"' -f $archive)

# 检查完整性和分卷，等待检查完成
Start-Process -FilePath $smartZip -ArgumentList ('t "{0}"' -f $archive) -Wait
```

## 将多个命令串起来

`x`、`t`、`copy`、`a` 支持 `--result=文件路径`。请提供尚不存在的 `.json` 绝对路径，父目录须已存在。SmartZip 完成任务后一次性写入 UTF-8 JSON，`version` 为 `1`。启用该选项时默认关闭结果弹窗，且不弹模态确认、解锁或进度窗口：结果仍是压缩包时按跳过复制记录；受保护且未解锁的密码库会先尝试已记住凭据，否则以「密码库已锁定，无可用密码」失败并写入结果 JSON。解压可显式传 `--notify=on` 打开。

- `status` 表示整次调用的状态，可为 `ok`、`partial`、`failed`、`skipped` 或 `cancelled`。每个 `tasks` 元素也有自己的 `status`。
- `tasks[].outputs` 列出实际可供下一步使用的产物，包含自动避让重名后的路径。若解压任务复制成功，对应产物会优先返回复制路径。
- `tasks[].localOutputs` 列出仍留在本地解压或压缩位置的产物。`tasks[].copies` 列出对应的 `{ "source": "源路径", "path": "复制后的路径" }`。`errors` 和 `skips` 中的每项包含 `path` 和 `message`。
- 启用 `--result` 时，退出码 `0` 表示全部成功，`1` 表示有任务失败、跳过或取消，`2` 表示参数或输入有误，`3` 表示结果文件发布失败。

下面依次解压到原包同名文件夹、复制到备份目录、将备份重新打包。`D:\Archive` 须已存在。每一步都以实际产物作为下一步输入。

```powershell
$smartZip = Join-Path (Get-Location).Path 'SmartZip.exe'

function Invoke-SmartZipStep {
    param([string]$Action, [string[]]$Options, [string[]]$Inputs)

    $report = Join-Path ([IO.Path]::GetTempPath()) ('SmartZip-' + [guid]::NewGuid().ToString('N') + '.json')
    $arguments = @($Action) + $Options + @("--result=$report", '--') + $Inputs
    $commandLine = ($arguments | ForEach-Object { '"' + ($_ -replace '(\\+)$', '$1$1') + '"' }) -join ' '
    $process = Start-Process -FilePath $smartZip -ArgumentList $commandLine -Wait -PassThru
    if ($process.ExitCode -ne 0) {
        throw "SmartZip $Action 退出码 $($process.ExitCode)，结果文件 $report"
    }
    $data = Get-Content -LiteralPath $report -Raw -Encoding UTF8 | ConvertFrom-Json
    $data.tasks | ForEach-Object { $_.outputs }
}

$extracted = @(Invoke-SmartZipStep -Action x -Options @(
    '--output=source', '--layout=archive-name', '--copy-to=off', '--source=keep',
    '--notify=off', '--open-folder=off', '--mojibake=off'
) -Inputs @('C:\docs\sample.zip'))
$copied = @(Invoke-SmartZipStep -Action copy -Options @('--to=D:\Backup') -Inputs $extracted)
$packed = @(Invoke-SmartZipStep -Action a -Options @('--format=zip', '--output=D:\Archive', '--name=delivery') -Inputs $copied)
$packed
```

## 查找处理结果

- 解压结果依次使用 `--output` 指定的目录、SmartZip 设置中的有效目标文件夹、原压缩包所在目录。
- 新建压缩包保存到 `--output` 指定的位置，默认使用第一个输入项目所在目录。压缩格式由 `--format` 或当前设置决定。重名时，新产物会加上 `_1`、`_2` 等后缀。
- SmartZip 仍可使用现有密码库。遇到密码输入或复制确认时，可能需要用户在桌面继续。
- 用实际生成的文件或 SmartZip「任务」页中的记录确认结果。退出码 `2` 表示参数无效或输入为空，处理结果以产物和任务记录为准。
