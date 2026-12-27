# SmartZip 命令行说明（供 AI Agent 使用）

> 来源与许可：本仓库基于 [vvyoko/SmartZip](https://github.com/vvyoko/SmartZip) 二次开发，原始版权归 vvyoko 所有，按 MIT License 发布；本仓库的修改与新增部分版权归 HeathCHEN 及对应贡献者所有，详见仓库 LICENSE 与 README。

本文件是 SmartZip 的 **AI Agent 命令行参考**，对应版本 **4.15.58（build 173）**。请使用与本文件同目录的 `SmartZip.exe`（也可用 `SmartZip.exe info` 查询实际路径、版本与 7-Zip 信息），并将示例里的路径替换为用户要处理的实际路径。

> **无头安全原则**：AI/脚本调用解压或检查时，优先使用 `--result=<尚不存在的绝对.json路径>`，或显式传 `--notify=off --open-folder=off --mojibake=off` 关闭交互弹窗；`info`、`plan`、`list`、`detect` 始终无头。不要用 `o`、`preview`、`xto`、未带 `--code-page` 的 `xc` 做无人值守调用（它们需要桌面交互）。

## 1. 命令总览

| 操作 | 命令格式 | 无头安全 | 行为 |
| --- | --- | --- | --- |
| 智能解压（默认） | `SmartZip.exe x [选项...] "压缩包1" ["压缩包2" ...]` | 是（配合 `--notify=off`/`--result`） | 每个压缩包独立处理，同一组参数应用于所有输入；多输入会按分卷组归一并并行调度。 |
| 解压到当前位置 | `SmartZip.exe xhere [选项...] "压缩包1" [...]` | 是 | 等价于 `x --output=source --layout=direct`，直接解到原包旁边（不建同名文件夹）。 |
| 创建压缩包 | `SmartZip.exe a [选项...] "文件或文件夹" ["其他路径" ...]` | 是（配合 `--notify=off`/`--result`） | 可传多个路径；全部是文件夹时每个文件夹单独打包。 |
| 独立复制 | `SmartZip.exe copy --to=目标目录 [--result=结果.json] "源路径" [...]` | 是 | 复制指定文件或文件夹并保留源；目标不存在时尝试创建，重名自动编号。 |
| 检查压缩包 | `SmartZip.exe t [选项...] "压缩包1" [...]` | 是（配合 `--notify=off`/`--result`） | 只做完整性/分卷校验，不解压、不修改文件；`--result` 的 `tasks[].checks` 给出逐项结果。 |
| 列目录（只读） | `SmartZip.exe list [选项...] "压缩包1" [...]` | 是（始终无头） | 读取压缩包目录并输出 JSON（stdout；可用 `--result` 同时写文件），不弹预览窗、不解压。 |
| 检测与探测（只读） | `SmartZip.exe detect [选项...] "路径1" ["路径2" ...]` | 是（始终无头） | 逐路径检测真实格式/改错后缀、分卷组是否齐全/缺卷、是否包含内嵌或隐藏压缩包；可选 `--verify` 完整性校验、`--encoding` 编码/乱码探测、`--precheck` 解压空间预检、`--deep` 嵌套压缩包条目扫描；始终输出 JSON 到 stdout，可 `--result` 写文件。 |
| 分卷归一计划 | `SmartZip.exe plan [--result=结果.json] "路径1" [...]` | 是（始终无头） | 只输出“输入路径 → 分卷组 → 预期任务数”的计划 JSON，不解压、不修改文件。 |
| 环境/版本信息 | `SmartZip.exe info [--result=结果.json]` | 是（始终无头） | 输出版本、build、exe/ini/7-Zip 路径与版本、可用命令列表等 JSON；不输出密码库内容或敏感配置值。 |
| 解压前预览（GUI） | `SmartZip.exe preview [--code-page=编号] "包" [...]` | **否，需人工** | 打开 WPF 预览窗口；仅支持 `--code-page`，不支持 `--result`。 |
| 指定文件名编码解压 | `SmartZip.exe xc "包"` | **否，需人工**（带 `--code-page` 时可无头） | 弹出代码页选择窗后按 `x` 解压；无头请直接用 `x --code-page=编号`（或 `xc --code-page=编号` + 静默参数，此时不弹窗）。 |
| 解压到…（GUI） | `SmartZip.exe xto [选项...] "包" [...]` | **否，需人工** | 先弹出文件夹选择窗再按 `x` 解压；无头请用 `x --output=<已存在目录>`。 |
| 用 7-Zip 打开（GUI） | `SmartZip.exe o "路径" [...]` | **否，需人工** | 在桌面打开 7-Zip；传入普通文件/文件夹时可能先按设置创建压缩包，不是只读操作。 |

- 如果第一个参数不是上述子命令名（例如直接传 `"D:\a.zip"` 或 `--notify=off "D:\a.zip"`），按默认命令 `x` 处理。
- 方括号为可选参数。选项写在子命令后、文件路径前，格式为 `--选项=值`；路径优先使用绝对路径；含空格的值/路径用双引号包起来，例如 `"--output=C:\Output Files"`；可用 `--` 提前结束选项解析。选项写在路径之后不会被识别（会被当作额外输入路径）。
- 省略的选项沿用 `SmartZip.ini` 中的设置；命令中的选项只影响本次任务。

### 安全调用基线

```powershell
# 推荐：用 --result 读取结构化结果并自动进入静默模式
SmartZip.exe x --notify=off --open-folder=off --mojibake=off --result=C:\Temp\x-result.json "D:\Downloads\sample.zip"

# 不用 --result 时，至少显式关闭界面行为（仍可能弹密码/复制确认等交互）
SmartZip.exe x --notify=off --open-folder=off --mojibake=off --output=source --layout=archive-name "D:\Downloads\sample.zip"
```

## 2. 选项参考

### 2.1 公共选项

| 选项 | 适用命令 | 默认值 / 取值 | 行为 |
| --- | --- | --- | --- |
| `--result=<绝对.json路径>` | `x`、`a`、`copy`、`t`、`list`、`detect`、`plan`、`info` | 无 | 写入 UTF-8 JSON 结果；路径必须是尚不存在的 `.json` 绝对路径且父目录已存在（否则退出码 `2`）。对 `x`/`a`/`copy`/`t` 会自动进入静默模式（不弹进度/密码输入/密码库解锁/结果确认窗）；`--notify=on` 不会覆盖 `--result` 的静默效果。`list`/`detect`/`plan`/`info` 仍同时把 JSON 输出到 stdout。 |
| `--` | 所有命令 | — | 结束选项解析，后面的参数一律作为输入路径。 |
| `--code-page=<编号>` | `x`、`xhere`、`xc`、`preview`、`list`、`detect` | 自动检测 | 指定文件名编码，有效代码页如简体中文 `936`、繁体 `950`、日文 `932`、韩文 `949`、UTF-8 `65001`。 |
| `--password=<密码>` | `x`、`xhere`、`xc`、`t`、`list`、`detect` | 无（`a` 另有压缩密码） | 仅本次任务优先尝试的密码；不会写入任务参数存档/重试参数。解压/检查还会按现有设置继续尝试上次密码、密码库/外部密码库、密码字典。`detect` 仅在内存中使用，不写任务日志、不更新上次密码/密码库。 |

### 2.2 解压选项：`x` / `xhere` / `xc`（带 `--code-page`）

| 选项 | 取值 / 默认值 | 行为 |
| --- | --- | --- |
| `--nested=<mode>` | `off`（默认，除非 ini 开启嵌套） / `single` / `top` / `all` | `off` 只解外层；`single` 继续解压单文件内层压缩包；`top` 继续解压结果文件夹顶层的压缩包；`all` 同时开启两者；内层继续向下最多 8 层。 |
| `--as-ext=<ext>` | 扩展名，如 `zip`、`7z`、`tar.gz` | 为外层输入临时按指定后缀解压，适合改后缀/内嵌压缩包；不修改原后缀，原包回收由 `--source`/设置决定。自动识别开启时仍先按统一内容检测处理（如 MP4/PNG+尾部 ZIP/ZIP64 复合包会与默认行为一致地提取内嵌包，没有可切出的内嵌包时才按指定后缀建别名兜底）。分卷请保留原始文件名并从第一卷开始。 |
| `--rename-ext=<旧>:<新>` | 可重复，如 `--rename-ext=mp+3:zip` | 解压后把结果中指定后缀改名；改成压缩后缀时会校验内容；可与 `--nested=all` 组合。 |
| `--output=<目录>` 或 `source` | 默认：ini `targetDir`（若有效）否则各外层原包所在目录 | 保存到已存在的绝对目录（不存在会返回 `2`），或 `source` 表示各自原包所在目录。 |
| `--layout=<mode>` | `smart`（默认，或 ini 开启同名文件夹时 `archive-name`） / `archive-name` / `archive-file-name` / `direct` | `smart` 按内容安排；`archive-name` 为 `sample.zip` 建 `sample` 文件夹；`archive-file-name` 建 `sample.zip` 文件夹；`direct` 把包内顶层项目直接放入目标目录并保留包内子目录。 |
| `--folder-name=<名称>` | 有效单个名称 | 把结果放进自定义名称文件夹，重名自动追加编号；与 `--layout`/`--folder` 互斥（同时使用返回 `2`）。 |
| `--folder=on\|off` | 兼容写法 | `on` 等同 `--layout=archive-name`，`off` 等同 `--layout=smart`；与 `--layout`/`--folder-name` 互斥。 |
| `--code-page=<编号>` | 见公共选项 | 指定文件名编码，直接传给 7-Zip；不弹代码页选择窗。 |
| `--rules=on\|off` | 默认 `on` | 是否应用 ini 中的排除/删除/重命名规则；即使 `off`，本次命令行显式传入的 `--rename-ext`/`--exclude-*` 仍生效。 |
| `--exclude-ext=<ext>` / `--exclude-name=<文字>` | 均可重复；扩展名不含点，名称不能含 `*?<>:/\|` | 本次解压时让 7-Zip 跳过指定扩展名/名称包含指定文字的项目（`-x!` 规则）。 |
| `--copy-to=<绝对目录>` 或 `off` | 默认沿用 ini `copyTo`/`copyToDir` | 把解压结果复制到指定目录（可自动创建缺失目录），或 `off` 关闭本次复制。 |
| `--copy-source=keep\|delete` | 默认 `keep`（或 ini `delAfterCopy`；设置页「文件处理 → 复制结果」的「复制成功后删除原解压结果，只保留复制副本」） | 复制成功后保留或删除原解压位置中的本次产物（原解压结果），只保留复制副本；复制失败、取消或结果仍含压缩包被跳过时保留解压产物。 |
| `--source=keep\|delete\|delete-if-password` | 默认 `keep`（或 ini `delSource`/`delWhenHasPass`） | `keep` 保留外层原包；`delete` 全部成功后把原包移入回收站；`delete-if-password` 只回收成功使用密码解开的原包。 |
| `--fallback=none\|bsdtar\|winrar\|both` | 默认沿用 ini `bsdtarFallback`/`winrarFallback`（默认均开启） | 7-Zip 失败后的备用引擎；`both` 先 bsdtar 再 WinRAR/UnRAR；`none` 不兜底。 |
| `--parallel=<0..64>` | 默认 `0`（或 ini `parallel`） | 多输入 `x` 时同时处理的外层压缩包数量；`1` 逐个处理，`0` 同时启动所有输入。单输入无效果。 |
| `--precheck=on\|off` | 默认 `on`（或 ini `extractPrecheck`） | 对 20 MB 以上的外层包解压前检查目标盘/临时盘剩余空间；交互模式空间不足会询问，静默模式直接记录失败。 |
| `--notify=on\|off` | 默认 `on`（使用 `--result` 时静默） | `off` 进入静默模式（不弹进度/密码输入/密码库解锁/结果窗等）；`on` 保持交互行为（但不会解除 `--result` 的静默）。 |
| `--open-folder=on\|off` | 默认 `off`（或 ini `openFolderAfter`） | 成功后是否用资源管理器打开结果文件夹；静默模式下不打开。 |
| `--mojibake=on\|off` | 默认 `on`（或 ini `mojibakeFix`） | 是否自动修复疑似乱码文件名；交互模式无法判断时可能调用修复软件，静默/`off` 不打开外部程序。 |
| `--password=<密码>` | 无 | 本次解压优先尝试的密码（见公共选项）。 |

目标名已被占用时，SmartZip 自动使用编号路径（如 `sample.zip_1`）。`xhere` 会强制 `--output=source --layout=direct`，不要同时依赖其他输出布局选项。

### 2.3 压缩选项：`a`

| 选项 | 取值 / 默认值 | 行为 |
| --- | --- | --- |
| `--format=zip\|7z\|tar` | 默认 `zip`（或 ini `compressFormat`） | 本次压缩格式；zip 兼容性最好，7z 压缩率高，tar 只打包不压缩。 |
| `--level=<0..9>` | 默认 `5`（或 ini `compressLevel`） | 压缩级别，`0` 只打包。 |
| `--password=<密码>` | 无 | 用密码加密压缩包；zip 使用 AES-256，7z 可配合 `--encrypt-header` 加密文件名，tar 不加密。 |
| `--encrypt-header=on\|off` | 默认 `on`（或 ini `compressHeader`） | 仅 7z 且设置密码时：是否加密文件名。 |
| `--method=lzma2\|zstd\|brotli\|lz4\|lz5` | 默认 `lzma2`（或 ini `compressMethod`） | 仅 7z：压缩算法；zstd 等由随包内置 7-Zip ZS 提供。 |
| `--volume=<大小>` | 如 `100m`、`1g`、`512k`（d+ b/k/m/g） | 分卷大小；留空/不传不分卷（或沿用 ini `compressVolume`）；产物命名为 `资料.zip.001` 等。 |
| `--solid=on\|off` | 默认 `off`（或 ini `compressSolid`） | 仅 7z：是否固实压缩。 |
| `--threads=<0..64>` | 默认 `0`（自动） | 压缩线程数。 |
| `--exclude-ext=<ext>` / `--exclude-name=<文字>` | 可重复 | 压缩时跳过指定扩展名/名称包含指定文字的项目。 |
| `--delete-source=on\|off` | 默认 `off`（或 ini `compressDeleteSource`） | 压缩成功后删除源文件（7-Zip `-sdel`，**永久删除，不进回收站**）。 |
| `--output=<绝对目录>` | 默认第一个输入所在目录 | 新压缩包保存到已存在的绝对目录。 |
| `--name=<基本名称>` | 有效单个名称 | 指定压缩包基本名称，自动追加格式后缀；使用该选项时多个需要单独打包的文件夹应分开调用。 |
| `--result=<绝对.json路径>` | 无 | 输出结果 JSON 并静默运行。 |

### 2.4 复制选项：`copy`

| 选项 | 行为 |
| --- | --- |
| `--to=<绝对目录>` | 必需；复制目标目录，不存在时尝试创建，重名自动追加编号。缺少 `--to` 返回 `2`。 |
| `--result=<绝对.json路径>` | 输出结果 JSON 并静默运行。 |

### 2.5 检查选项：`t`

| 选项 | 行为 |
| --- | --- |
| `--notify=on\|off` | 控制是否弹检查结果提示；`--result` 自动静默。 |
| `--result=<绝对.json路径>` | 输出结果 JSON；`tasks[].checks` 含每个输入的检查结果（见第 4 节）。 |
| `--password=<密码>` | 本次优先尝试的密码；加密压缩包会继续尝试设置中的密码库/外部密码库/密码字典。 |

`t` 不抽取任何文件、不修改压缩包；会校验分卷是否齐全、空卷、加密、损坏等。缺卷/损坏会在 `checks[].reason` 和 `errors[].message` 里说明。

### 2.6 列目录选项：`list`

| 选项 | 行为 |
| --- | --- |
| `--password=<密码>` | 优先尝试的密码（用于需要密码读取目录的加密包）。无密码时自动尝试上次记录/密码库/密码字典。 |
| `--code-page=<编号>` | 指定文件名编码。 |
| `--limit=<0..1000000>` | 每个压缩包最多输出的 `entries` 条数；默认/`0` 不限制。计数汇总仍按完整目录统计，超限时 `truncated=true`。 |
| `--result=<绝对.json路径>` | 除 stdout 外，同时把同一份 JSON 写入该文件。 |

- 始终无头：不会弹预览窗口，也不会弹出密码输入/解锁确认；受保护且未解锁的密码库在无头模式下不会询问用户。
- 传入同一分卷组的多个分卷会自动归一并去重；传入后续分卷也会归一到第一卷。缺少任一分卷/空卷会返回失败项。
- `list` 支持普通 ZIP/7z/RAR 等以及 MP4+ZIP / PNG+ZIP 等复合文件的尾部目录（含普通 EOCD 字段置满、带注释的 ZIP64 EOCD）；格式不支持、损坏或加密且无法解锁时返回失败任务。
- 分卷 ZIP 允许主卷带浏览器重名后缀（如 `name(01).zip` / `name(1).zip` 与 `name.z01` 同目录）：同组会按一个任务归并读取目录；缺少任一分卷仍返回失败/部分提示。

### 2.7 检测与探测选项：`detect`

| 选项 | 默认值 / 取值 | 行为 |
| --- | --- | --- |
| `--result=<绝对.json路径>` | 无 | 除 stdout 外，同时把同一份检测 JSON 写入该文件（路径规则同公共选项）。 |
| `--password=<密码>` | 无 | 供 `--verify`/`--encoding`/`--deep` 读取或测试加密压缩包时优先尝试；继续沿用上次密码/密码库/字典候选。只在内存中使用，不写任务日志、不更新 `lastPass`/密码库、不进入结果 JSON。 |
| `--code-page=<编号>` | 自动 | 指定列目录/编码探测使用的文件名代码页。 |
| `--verify=on\|off` | `off` | 额外做完整性/分卷/加密校验摘要（复用 `t` 的检测逻辑），输出 `verify` 对象；失败/缺卷/无密码会写入 `errors` 并把该项置为 `partial`。 |
| `--encoding=on\|off` | `off` | 额外读取压缩包目录并探测疑似 GBK 乱码文件名；自动在必要时按 UTF-8(65001) 重试，输出 `encoding` 对象（`garbled`、`detectedCodePage`、`recommendedCodePage` 等）。 |
| `--precheck=on\|off` | `off` | 额外估算解压后大小、目标目录同名冲突数及目标盘/临时盘剩余空间，输出 `precheck` 对象；空间不足会把该项置为 `partial`（不弹窗）。 |
| `--precheck-dir=<绝对目录>` | 当前工作目录（首个输入所在目录） | `--precheck=on` 的目标目录，必须是已存在的绝对文件夹路径（否则退出码 `2`）。 |
| `--deep=on\|off` | `off` | 额外读取压缩包目录，列出名称扩展名像压缩包/分卷的嵌套条目（`nested.entries[]`，含 `path`/`name`/`extension`/`size`/`encrypted`/`formatHint`）；只按名称提示，不解包、不递归解压。 |

- `detect` 始终无头只读：不弹窗、不写任务日志、不修改输入文件；每个输入路径在 `items[]` 中按输入顺序逐项返回（不去重）。
- 目录入参（空目录或普通文件夹）不会内部报错：仍输出 JSON，对应项 `isDirectory=true`、`status="failed"`、`reason`/`errors` 说明仅支持文件路径；顶层状态按混合规则计算（如目录与普通包混合为 `partial`、退出码 `1`）。
- 核心检测覆盖：真实格式（按内容魔数/结构确认，不依赖后缀）、后缀伪装/改错后缀（`extensionMismatch`/`renamed`/`fakeExtension`）、分卷组成员与整组完整性（`split.complete`/`missing`/`zero`/`expectedVolumes`）、任意偏移的内嵌/隐藏压缩包（`embedded.format`/`offset`/`end`，如 MP4+ZIP/ZIP64、PDF+ZIP 等；干净原生包不重复报内嵌）。
- 分卷成员按整组处理，不单独扫描单卷内嵌压缩包（`embedded.failure="skipped-volume"`）；请传入完整组或合并后的包。`--deep=on` 对普通压缩包和 MP4+ZIP 尾部目录同样生效。
- 分卷命名容错：ZIP 分卷主卷被浏览器重命名为 `name(01).zip` / `name(1).zip` 时，只要同目录存在 `name.z01` 等分卷，会归为同一组（`split.first` 指向实际存在的主卷）；仅传入主卷（对齐名或重命名）时按主卷内容的分卷标记返回 `kind=zip-split`、`complete=false`、`missing` 含缺失的 `.z01`、`expectedVolumes`，并计入 `partial`/退出码 `1`，不会静默当单卷成功。
- 原生 RAR5（含 `-hp` 头加密、改错后缀 `.r32`）按原生包报告 `isArchive=true`、`format=RAR5`、`embedded.found=false`（不再误报内嵌偏移 0）。
- 大文件性能：原生格式（偏移 0 且结构确认）直接走原生路径，不做整文件内嵌扫描；MP4/PNG 等带尾部 ZIP/ZIP64 的复合包优先用尾部 EOCD/ZIP64 索引定位内嵌 ZIP（GB 级文件通常毫秒到秒级）。尾部没有 ZIP 索引、需要查找任意偏移内嵌 RAR/7z/ZIP 的大文件仍会分块扫描整个文件，可能耗时数十秒；批量处理大文件时请先用 `--verify=off` 或按格式分流。
- `detect` 的密码只用于本次读取/校验，不落盘；受保护且未解锁的密码库不会弹窗，密码库锁定时相关校验以失败原因说明。

### 2.8 分卷计划选项：`plan`

| 选项 | 行为 |
| --- | --- |
| `--result=<绝对.json路径>` | 除 stdout 外，同时把同一份计划 JSON 写入该文件。 |

- 始终无头、只读；输入路径会按 SmartZip 的分卷识别规则归组（含浏览器重命名的 ZIP 主卷与仅主卷按内容分卷标记识别缺卷），输出每组第一卷、预期任务数、缺失/空卷等，不解压、不修改文件。找不到第一卷、缺分卷或空卷的组均计入 `blockedGroups` 且 `expectedTasks=0`。
- 与 `plan` 等价的旧内部诊断参数 `--sz-plan` / `--sz-plan-out=` 仍保留，但新脚本请使用公共 `plan` 命令。

### 2.9 环境信息选项：`info`

- 无位置参数；只接受 `--result=<绝对.json路径>`。
- 输出 JSON（stdout，且 `--result` 时写同一份文件），包含 `version`、`build`、`buildTime`、`app`、`executable`、`scriptPath`、`scriptDir`、`iniPath`、`iniExists`、`sevenZipDir`、`sevenZipExe`、`sevenZipExists`、`sevenZipVersion`、`bundledSevenZipVersion`、`vaultProtected`（布尔）、`resultVersion`、`commands`、`headlessCommands`。不包含密码、密码库内容或敏感配置值。

## 3. 退出码与错误输出

| 退出码 | 含义 |
| --- | --- |
| `0` | 成功；`plan`/`info` 总是成功返回 `0`（除非参数/文件错误）；`detect` 所有项 `status=ok` 时返回 `0`（普通非压缩包文件也是 `ok`，看 `isArchive`/`embedded` 字段）；`t` 未使用 `--result` 时全部通过返回 `0`；`copy` 未使用 `--result` 时全部复制成功返回 `0`。 |
| `1` | 任务失败、部分成功、跳过或取消：`--result` 命令由结果状态决定；`t` 未用 `--result` 时有失败/取消返回 `1`；`copy` 未用 `--result` 时失败返回 `1`；`list` 任一项失败/不完整返回 `1`；`detect` 任一项 `partial`（分卷不齐/内嵌损坏/`--verify` 失败/`--precheck` 空间不足）或 `failed` 返回 `1`。**注意：`x`、`a` 不使用 `--result` 时即使处理失败也可能返回 `0`（交互模式以任务日志/界面为准），自动脚本请务必用 `--result` 判断 `status`。** |
| `2` | 参数或输入错误：无效选项、选项值不合法、缺少输入、输入路径不存在、`--result` 路径不合法/已存在、`--precheck-dir` 不存在或非绝对路径、互斥选项等。错误信息通常写入 stderr（如 `SmartZip: 无效的命令参数：...`）；带 `--result` 等情况下尽可能写出明确错误原因。 |
| `3` | 结果文件发布失败（`--result` 指定路径无法写入，如权限/占用/路径问题）；`plan`/`list`/`detect`/`info` 写文件失败也返回 `3`。 |

- `x`/`a`/`copy`/`t` 使用 `--result` 时结果由 `WriteCommandReport` 统一写入；`list`/`detect`/`plan`/`info` 无论是否使用 `--result` 都把 JSON 写到 stdout；有 `--result` 时再写文件。
- `detect` 的顶层/单项 `status`：`ok` 检测完成且未发现缺陷（普通文件/伪后缀也可能是 `ok`，以字段为准）；`partial` 检测完成但发现分卷不齐、内嵌疑似损坏、`--verify` 校验失败或 `--precheck` 空间不足；`failed` 输入不可读或非法（目录等）。顶层有 `ok`/`partial` 混合时为 `partial`，全部失败为 `failed`。
- 输出编码为 UTF-8（结果 JSON 为 UTF-8，无 BOM）。

## 4. `--result` / JSON 结果结构

### 4.1 `x`、`a`、`copy`、`t` 的通用结构

```json
{
  "version": 1,
  "command": "x | a | copy | t",
  "status": "ok | partial | failed | skipped | cancelled",
  "tasks": [
    {
      "status": "ok | partial | failed | skipped | cancelled",
      "sources": ["输入路径"],
      "outputs": ["下一步可用的实际产物路径"],
      "localOutputs": ["仍留在本地位置的产物路径"],
      "copies": [{ "source": "本地产物", "path": "复制后的路径" }],
      "errors": [{ "path": "出错路径或空字符串", "message": "失败原因" }],
      "skips": [{ "path": "跳过路径", "message": "跳过原因" }],
      "embedded": {
        "format": "zip|7z|rar|...", "offset": 0, "offsetBase": 0,
        "end": 12345, "endKnown": true, "candidates": 0,
        "damaged": false, "failure": ""
      },
      "checks": [
        { "path": "实际检查路径", "name": "文件名", "ok": true,
          "reason": "", "warning": "", "volumes": 1, "size": 285 }
      ]
    }
  ]
}
```

字段说明：

- `status`：顶层和每个任务各自的聚合状态。`ok` 全部成功；`partial` 部分成功（如多输入中部分失败，或有成功产物但同时有失败项）；`failed` 失败；`skipped` 全部跳过；`cancelled` 取消。退出码 `1` 对应非 `ok`。
- `tasks[]`：`x` 多输入通常每个分卷组一个任务（单输入一个任务）；`a`/`copy`/`t` 通常为单个任务。`t` 的多输入检查仍在同一任务里把所有输入逐项放入 `checks`；`x` 的并行子任务各自有独立 JSON 对象。
- `sources`：任务处理的输入路径。
- `outputs`：下一步可直接使用的产物路径（含自动避让重名后的实际路径）。`x` 复制成功时优先返回复制目标路径；`copy` 返回复制出的路径；`a` 返回新建的压缩包路径。
- `localOutputs`：仍留在本地解压/压缩位置的实际产物；`copies` 给出 `{source, path}` 本地源到复制目标的映射。
- `errors` / `skips`：每项 `{path, message}`；失败/跳过原因在这里，不要只依赖退出码。
- `embedded`：仅解压结果中保留压缩包/内嵌识别信息时出现，包含 `format`、`offset`、`offsetBase`、`end`（未知时为 `null`）、`endKnown`、`candidates`、`damaged`、`failure`。
- `checks`：仅 `t` 命令出现；对每个检查目标给出 `path`、`name`、`ok`、`reason`、`warning`、`volumes`（卷数）、`size`（总字节数）。通过时也会出现在 `checks` 中；失败时同时写入 `errors` 且任务/顶层 `status` 非 `ok`。
- `errors` 的 `path` 对全局错误可能为空字符串；`outputs`/`localOutputs` 对 `copy`/`t` 可能为空数组。

### 4.2 `list` 的结果结构

`list` 输出同一份 JSON 到 stdout；如传 `--result` 再写入该路径：

```json
{
  "version": 1,
  "command": "list",
  "status": "ok | partial | failed",
  "tasks": [
    {
      "status": "ok | partial | failed",
      "sources": ["输入路径"],
      "outputs": [], "localOutputs": [], "copies": [], "skips": [],
      "errors": [{ "path": "压缩包路径", "message": "无法读取原因" }],
      "listing": {
        "archive": "归一后的压缩包路径",
        "readable": true,
        "encrypted": false,
        "locked": false,
        "incomplete": false,
        "files": 2,
        "folders": 1,
        "bytes": 19,
        "totalEntries": 3,
        "returnedEntries": 3,
        "truncated": false,
        "entries": [
          { "path": "docs", "folder": true, "size": 0, "time": "2026-12-22 20:00:00", "encrypted": false },
          { "path": "docs\\a.txt", "folder": false, "size": 11, "time": "2026-12-22 20:00:00", "encrypted": false }
        ]
      }
    }
  ]
}
```

- `listing.readable` 表示目录成功读取；`locked` 表示需要密码才能读取目录；`encrypted` 表示包内条目加密（部分 ZIP/7z 允许未加密读取文件名时会 `readable=true, encrypted=true, locked=false`）；`incomplete` 表示包不完整/结束异常，此时任务 `status=partial` 且 `errors` 有提示。
- `files`/`folders`/`bytes` 按完整目录统计；`entries` 最多输出 `--limit` 条，`returnedEntries` 为实际输出条目数，`truncated` 表示是否被 `--limit` 截断。
- `entries[]` 字段：`path`（包内路径）、`folder`（是否目录）、`size`（文件字节数，目录/未知为 0）、`time`（修改时间文本，可能为空）、`encrypted`（该条目是否加密）。
- 出错（加密无法解锁、不是可识别压缩包、缺分卷、空卷等）时任务 `status=failed`（或无 `listing`），`errors[0].message` 给出原因；不完整为 `partial`。
- 顶层 `status`：全部任务 `ok` 才为 `ok`，有 `ok`/`partial` 混合为 `partial`，全部失败为 `failed`；退出码 `0`/`1` 与之一致。

### 4.3 `plan` 的结果结构

```json
{
  "selected": 2,
  "groups": 1,
  "expectedTasks": 1,
  "blockedGroups": 0,
  "items": [
    {
      "first": "D:\\a\\multi.zip.001",
      "firstExists": true,
      "kind": "numeric",
      "selectedCount": 2,
      "volumeCount": 6,
      "isFirstSelected": true,
      "missing": [],
      "zero": [],
      "setBytes": 524436,
      "expectedTasks": 1
    }
  ]
}
```

- `selected`：输入文件数；`groups`：归并后分卷组数；`expectedTasks`：可启动任务数（`firstExists=true` 且无缺失/空卷的组数）；`blockedGroups`：无法启动的组数（找不到第一卷、缺少分卷或存在空卷）。
- `kind`：分卷类型标识（如 `single`、`numeric` 等，由 ArchiveVolumes 识别）；`first`：归一后的第一卷路径；`firstExists`：第一卷是否存在；`selectedCount`：选中的该组文件数；`volumeCount`：该组总分卷数；`isFirstSelected`：选中项是否包含第一卷；`missing`/`zero`：缺失分卷/空分卷文件名数组；`setBytes`：该组总字节数；`expectedTasks`：该组预期任务数（0/1）。
- 即使存在 `blockedGroups`，只要生成了计划仍返回 `0`；输入路径不存在/参数错误返回 `2`。

### 4.4 `info` 的结果结构

说明见 2.9；`plan`、`info` 的 stdout 与 `--result` 文件内容一致（均为单个 JSON 对象，不带外层 `tasks`）。

### 4.5 `detect` 的结果结构

`detect` 始终把以下 JSON 输出到 stdout；如传 `--result` 再写同一份到文件：

```json
{
  "version": 1,
  "command": "detect",
  "status": "ok | partial | failed",
  "items": [
    {
      "status": "ok",
      "path": "D:\\Downloads\\movie.mp4",
      "name": "movie.mp4",
      "exists": true,
      "isDirectory": false,
      "size": 4513,
      "mtime": "2026-12-22 21:00:00",
      "extension": "mp4",
      "extensionLooksArchive": false,
      "extensionMismatch": true,
      "renamed": true,
      "fakeExtension": false,
      "isArchive": true,
      "format": "ZIP",
      "split": {
        "isVolume": false,
        "complete": null,
        "kind": "single",
        "first": "D:\\Downloads\\movie.mp4",
        "firstExists": true,
        "presentVolumes": 1,
        "expectedVolumes": null,
        "missing": [],
        "zero": [],
        "reason": "",
        "contentFormat": "",
        "headerEncrypted": false,
        "needsMoreVolumes": false
      },
      "embedded": {
        "found": true,
        "format": "ZIP",
        "offset": 4096,
        "end": 4513,
        "endKnown": true,
        "encrypted": false,
        "candidates": 1,
        "damaged": 0,
        "failure": "none",
        "reason": "发现内嵌/隐藏压缩包 ZIP（偏移 4096，结束 4513）"
      },
      "verify": {
        "checked": true, "ok": true, "reason": "", "warning": "",
        "encrypted": false, "corrupt": false, "invalid": false, "incomplete": false,
        "missing": [], "volumes": 1, "size": 417, "code": 0
      },
      "encoding": {
        "checked": true, "readable": true, "locked": false, "encrypted": false,
        "incomplete": false, "garbled": false, "codePage": "",
        "detectedCodePage": "", "recommendedCodePage": "", "entries": 1,
        "reason": "未发现疑似乱码文件名"
      },
      "nested": {
        "checked": true, "readable": true, "count": 1, "truncated": false,
        "entries": [
          { "path": "inner.zip", "name": "inner.zip", "extension": "zip",
            "size": 417, "encrypted": false, "formatHint": "ZIP" }
        ],
        "reason": "发现 1 个名称像压缩包的嵌套条目（仅按扩展名识别，未解包）"
      },
      "precheck": {
        "checked": true, "enough": true, "needBytes": 524288, "conflicts": 0,
        "targetDir": "D:\\Output", "targetFreeBytes": 123456789,
        "tempDir": "C:\\Users\\me\\AppData\\Local\\Temp", "tempFreeBytes": 987654321,
        "reason": ""
      },
      "reason": "压缩包（格式 ZIP）；发现内嵌/隐藏压缩包 ZIP（偏移 4096，结束 4513）；后缀 .mp4 与内容不符",
      "errors": []
    }
  ]
}
```

字段说明：

- `isArchive`：按内容可被 SmartZip 直接识别/打开（含改错后缀的原生压缩包、MP4+ZIP 尾部目录，以及 PE 可执行文件尾部带结构有效的 ZIP/RAR4/RAR5/7z 归档的自解压包）；普通文件为 `false`。`format`：真实格式标签（`ZIP`、`RAR4`、`RAR5`、`7z`、`CAB`、`xz`、`gzip`、`bzip2`、`tar`、`ISO`、`zstd`、`lz4`、`lz5`、`brotli` 等），无法识别时为空字符串。`brotli` 无魔数时沿用后缀兜底。`sfx` 表示是否为自解压可执行文件，`sfxStub` 给出识别到的存根类型（如 `WinRAR SFX`、`7-Zip SFX`、`Bandizip SFX`、`PE 自解压`）；自解压 `.exe`/`.com`/`.scr` 的 `extensionMismatch` 与 `renamed` 均为 `false`。`x`/`t` 会把自解压可执行文件直接交给 7-Zip 解压/校验，不再切出内嵌切片副本。
- `extensionLooksArchive`：后缀是否在压缩包扩展名表（含配置 + 内置）；`extensionMismatch`：后缀与内容是否不一致（改错后缀 `.mp4` 的真 ZIP、伪 `.zip` 文本都会为 `true`）；`renamed`：真压缩包但后缀不是压缩包后缀；`fakeExtension`：后缀像压缩包但内容不是可识别压缩包。
- `split`：`isVolume` 是否分卷组成员；`complete` 仅分卷成员为 `true/false`，非分卷为 `null`；`kind` 为 `single`/`rar-part`/`numeric`/`zip-split`/`rar-old`；`first` 为归一第一卷（ZIP 分卷指向实际主卷 `.zip` 路径，可能是带浏览器 `(01)`/`(1)` 后缀的重命名文件）；`presentVolumes` 为当前存在的卷数；`expectedVolumes` 为根据命名/内容能确定的期望总卷数（未知为 `null`）；`missing` 为缺失卷文件名数组（`其余分卷` 表示单卷 RAR 带卷标记但找不到同组其他卷；ZIP 仅传主卷时会列出缺失的 `.z01` 等）；`zero` 为空卷路径数组；`reason` 为不齐全原因；`contentFormat`/`headerEncrypted`/`needsMoreVolumes` 来自内容层面的分卷识别。
- `embedded`：`found` 表示在容器中发现内嵌/隐藏压缩包（任意偏移，`offset` 从 0 起算、`end` 不含在区间内、`endKnown=false` 时 `end=null`）；干净原生包 `found=false`；分卷成员跳过单独扫描（`failure="skipped-volume"`）；`failure` 可为 `none`/`no-candidate`/`damaged`/`error`/`skipped-volume`；`damaged` 为结构确认失败的可疑候选数；`encrypted` 表示识别到加密头。自解压可执行文件在 `embedded` 中报告尾部归档的 `format`/`offset`/`end`（`reason` 以「发现自解压压缩包」开头），顶层 `isArchive=true`、`sfx=true`、`reason` 以「自解压压缩包（<sfxStub>，内嵌 ...）」说明。
- `verify`（仅 `--verify=on`）：`checked=true`；`ok` 校验是否通过；`reason`/`warning` 同 `t`；`encrypted`/`corrupt`/`invalid`/`incomplete`/`missing`/`code` 为 7-Zip 校验摘要；`volumes`/`size` 整组卷数与总字节。
- `encoding`（仅 `--encoding=on`）：`readable` 目录是否可读；`locked`/`encrypted`/`incomplete` 同上；`garbled` 是否检测到疑似 GBK 乱码文件名；`codePage` 为命令行指定编码，`detectedCodePage` 为自动按 UTF-8(65001) 重试成功后的编码，`recommendedCodePage` 为建议编码；`entries` 条目数；`reason` 说明。
- `nested`（仅 `--deep=on`）：只读列目录并列出扩展名属于压缩包扩展名表的嵌套条目（`formatHint` 为按后缀推测的格式，非内容验证）；`truncated=true` 表示达到 200 条上限；不解包、不递归。
- `precheck`（仅 `--precheck=on`）：`checked` 是否估算成功（非压缩包/无法列目录/UNC 时为 `false` 并给 `reason`）；`enough` 目标盘与临时盘可用空间是否都 >= 预计大小 × 1.02；`needBytes` 预计解压字节数；`conflicts` 目标目录已存在的同名首层项数；`targetDir`/`targetFreeBytes`/`tempDir`/`tempFreeBytes`。
- 可选对象只在实际传对应开关时出现；核心 `split`/`embedded`/`reason`/`errors` 始终存在。`errors[]` 每项 `{path, message}`。

## 5. 密码相关行为

- 解压/检查/列目录/检测的密码候选顺序大致为：`--password=`（本次优先）、上次成功使用的密码、密码库/外部密码库、配置的字典文件；密码库保护开启且未解锁时，静默/无头模式只复用本次 Windows 登录已记住的解锁凭据，不会弹解锁窗口；拿不到凭据则以「密码库已锁定，无可用密码」失败（`x`/`t`/`detect --verify` 写入 `errors`，`list`/`detect` 编码探测写入失败原因）。
- `x` / `t` / `list` / `detect` 的 `--password` 只用于本次调用，不写入任务参数/重试参数和结果 JSON；但命令行本身可能被系统进程列表看到，敏感密码优先用密码库。成功解压会把密码记入任务密码记录/日志展示（受密码库保护设置影响）并更新“上次密码”，如不希望保存请设置 `autoAddPass=0` 并注意 `log.txt`/`cmdLog.txt`/`SmartZip.log` 的脱敏设置；`detect` 完全只读，不写任务日志、不更新上次密码/密码库。
- 压缩 `a --password=...` 同样不把密码放进普通任务参数和日志参数；zip 使用 AES-256，7z 可加 `--encrypt-header=on`。
- 受密码库保护的配置在无头命令中不会弹解锁窗；如密码库使用“保持解锁至 Windows 重启/注销”且本次会话已解锁，可正常使用。

## 6. 常见 PowerShell 示例

以下示例从本文件所在目录运行，或先设置 `$smartZip` 为实际 `SmartZip.exe` 绝对路径。路径按实际替换；不要把 `--result` 指向已存在的文件（需要唯一新路径，父目录须存在）。

```powershell
$smartZip = Join-Path (Get-Location).Path 'SmartZip.exe'

# 1) 查询环境/版本（JSON 同时输出到 stdout，可加 --result）
& $smartZip info

# 2) 分卷归一计划（只读）
$plan = Join-Path ([IO.Path]::GetTempPath()) ('SmartZip-plan-' + [guid]::NewGuid().ToString('N') + '.json')
& $smartZip plan "--result=$plan" 'D:\Downloads\资料.zip.001' 'D:\Downloads\资料.zip.002'
Get-Content -LiteralPath $plan -Raw -Encoding UTF8 | ConvertFrom-Json

# 3) 列目录（只读；大包建议 --limit 限制输出条数）
$list = Join-Path ([IO.Path]::GetTempPath()) ('SmartZip-list-' + [guid]::NewGuid().ToString('N') + '.json')
& $smartZip list --limit=200 "--result=$list" 'D:\Downloads\sample.zip'
$listing = (Get-Content -LiteralPath $list -Raw -Encoding UTF8 | ConvertFrom-Json).tasks[0].listing
$listing.entries | Select-Object -First 10

# 4) 加密包：传本次密码读取目录/检查/解压（示例密码仅作占位）
& $smartZip list '--password=示例密码' 'D:\Downloads\secret.7z'
& $smartZip t --notify=off '--password=示例密码' '--result=C:\Temp\check.json' 'D:\Downloads\secret.7z'

# 5) 无头解压并读取结果 JSON
$xResult = Join-Path ([IO.Path]::GetTempPath()) ('SmartZip-x-' + [guid]::NewGuid().ToString('N') + '.json')
& $smartZip x --output=source --layout=archive-name --source=keep --copy-to=off `
  --notify=off --open-folder=off --mojibake=off "--result=$xResult" 'D:\Downloads\sample.zip'
$data = Get-Content -LiteralPath $xResult -Raw -Encoding UTF8 | ConvertFrom-Json
if ($data.status -ne 'ok') { $data.tasks | ForEach-Object { $_.errors } }
$data.tasks | ForEach-Object { $_.outputs }

# 6) xhere：直接解压到原包旁边（仍用静默参数/--result）
$xhereResult = Join-Path ([IO.Path]::GetTempPath()) ('SmartZip-xhere-' + [guid]::NewGuid().ToString('N') + '.json')
& $smartZip xhere --notify=off --open-folder=off --mojibake=off "--result=$xhereResult" 'D:\Downloads\sample.zip'

# 7) 检查压缩包（结果含 checks 数组）
$tResult = Join-Path ([IO.Path]::GetTempPath()) ('SmartZip-t-' + [guid]::NewGuid().ToString('N') + '.json')
& $smartZip t --notify=off "--result=$tResult" 'D:\Downloads\sample.zip'
$check = Get-Content -LiteralPath $tResult -Raw -Encoding UTF8 | ConvertFrom-Json
$check.tasks[0].checks

# 8) 压缩/复制并串联结果
$copyResult = Join-Path ([IO.Path]::GetTempPath()) ('SmartZip-copy-' + [guid]::NewGuid().ToString('N') + '.json')
& $smartZip copy "--to=D:\Backup" "--result=$copyResult" 'D:\Downloads\sample'
$aResult = Join-Path ([IO.Path]::GetTempPath()) ('SmartZip-a-' + [guid]::NewGuid().ToString('N') + '.json')
& $smartZip a --format=7z --method=zstd --volume=100m "--output=D:\Archive" --name=delivery "--result=$aResult" 'D:\Backup\sample'

# 9) 检测/探测：真实格式、改错后缀、分卷齐全、内嵌隐藏压缩包
$detect = Join-Path ([IO.Path]::GetTempPath()) ('SmartZip-detect-' + [guid]::NewGuid().ToString('N') + '.json')
& $smartZip detect "--result=$detect" 'D:\Downloads\sample.zip' 'D:\Downloads\movie.mp4' 'D:\Downloads\资料.zip.001'
$items = (Get-Content -LiteralPath $detect -Raw -Encoding UTF8 | ConvertFrom-Json).items
$items | ForEach-Object {
    [pscustomobject]@{
        name = $_.name; status = $_.status; isArchive = $_.isArchive; format = $_.format;
        splitComplete = $_.split.complete; missing = ($_.split.missing -join ',');
        embedded = $_.embedded.found; embeddedFormat = $_.embedded.format; offset = $_.embedded.offset
    }
}

# 10) 检测 + 完整性校验 + 编码/乱码 + 嵌套条目 + 空间预检（可组合；--password 只用于本次）
$detect2 = Join-Path ([IO.Path]::GetTempPath()) ('SmartZip-detect-' + [guid]::NewGuid().ToString('N') + '.json')
& $smartZip detect --verify=on --encoding=on --deep=on --precheck=on --precheck-dir='D:\Output' `
  "--result=$detect2" 'D:\Downloads\外层.zip' 'D:\Downloads\sample.zip.001'

# 11) 桌面交互命令（仅在需要人工操作时使用，不要用于无人值守）
# SmartZip.exe preview "D:\Downloads\sample.zip"
# SmartZip.exe xc "D:\Downloads\sample.zip"
# SmartZip.exe xto "D:\Downloads\sample.zip"
# SmartZip.exe o "D:\Downloads\sample.zip"
```

### 串联模板（复制到任意脚本）

```powershell
$smartZip = 'D:\Tools\SmartZip\SmartZip.exe'

function Invoke-SmartZipStep {
    param([string]$Action, [string[]]$Options, [string[]]$Inputs)
    $report = Join-Path ([IO.Path]::GetTempPath()) ('SmartZip-' + [guid]::NewGuid().ToString('N') + '.json')
    $arguments = @($Action) + $Options + @("--result=$report", '--') + $Inputs
    $p = Start-Process -FilePath $smartZip -ArgumentList (@($arguments | ForEach-Object {
        if ($_ -match '[\s"]') { '"' + ($_ -replace '"', '\"') + '"' } else { $_ }
    }) -join ' ') -Wait -PassThru
    if ($p.ExitCode -ne 0) { throw "SmartZip $Action 退出码 $($p.ExitCode)，结果文件 $report" }
    $data = Get-Content -LiteralPath $report -Raw -Encoding UTF8 | ConvertFrom-Json
    if ($data.status -ne 'ok') { throw "SmartZip $Action 状态 $($data.status)，详情见 $report" }
    return @($data.tasks | ForEach-Object { $_.outputs })
}

$extracted = Invoke-SmartZipStep -Action x -Options @(
    '--output=source', '--layout=archive-name', '--copy-to=off', '--source=keep',
    '--notify=off', '--open-folder=off', '--mojibake=off'
) -Inputs @('C:\docs\sample.zip')
$copied = Invoke-SmartZipStep -Action copy -Options @('--to=D:\Backup') -Inputs $extracted
$packed = Invoke-SmartZipStep -Action a -Options @('--format=zip', '--output=D:\Archive', '--name=delivery') -Inputs $copied
$packed
```

## 7. 常见坑与注意事项

- **GUI 命令不要用于无头调用**：`o`、`preview`、`xto`、未带 `--code-page` 的 `xc` 会打开桌面窗口或等待点击；`o` 对普通文件/文件夹还可能先创建压缩包。需要无头时用 `x`、`xhere`、`list`、`t`、`detect`、`plan`、`info`。
- **`x` / `a` 不加 `--result` 的退出码不可靠**：它们默认按交互程序运行，失败也可能返回 `0`；请用 `--result` 检查 `status`/`errors`/`outputs`，或至少解析日志/任务。
- **`--result` 路径限制**：必须是绝对路径、`.json` 扩展名、文件尚不存在、父目录存在；重复使用已有结果路径会返回 `2`。每次调用生成唯一文件名。
- **`--result` 会自动静默**：不会再弹密码输入、密码库解锁、复制确认、结果弹窗；密码库锁定时直接失败。`--notify=on` 不会解除 `--result` 的静默。
- **选项顺序**：所有 `--选项=值` 必须放在输入路径之前；使用 `x` 的默认命令形式时，选项可以出现在最前面。
- **互斥布局选项**：`--layout`、`--folder`、`--folder-name` 只能选一个；`copy` 必须带 `--to`；`--output` 目录必须已存在（`source`/`copy-to` 例外）。
- **路径含空格**：命令行参数要整体加引号；PowerShell 用 `Start-Process -ArgumentList` 传字符串数组时 PowerShell 不负责逐个加引号，建议按模板显式拼好引号。路径末尾反斜杠在 Windows 命令行中要写成双反斜杠或避免直接截断。
- **`--password` 安全**：命令行明文可能被进程列表/终端历史/脚本记录看到；优先用密码库/外部密码库。程序不把 `--password` 写入任务参数存档和结果 JSON，但任务日志/上次密码/自动保存行为仍遵循现有设置；敏感环境请开启密码库保护并关闭 `cmdLog`。
- **乱码文件名**：已知编码用 `--code-page=编号`；自动乱码修复在交互模式可能调用外部修复程序；无头建议 `--mojibake=off` 或直接用 `--code-page` 指定正确编码。
- **分卷**：可传第一卷或任意分卷（`x`/`t`/`list`/`plan` 会按分卷组归一）；保留同组所有分卷在同一目录并使用原始文件名。ZIP 分卷主卷被浏览器重命名为 `name(01).zip`/`name(1).zip` 时，只要 `name.z01` 等同组卷在同一目录会自动归组并按实际主卷处理。缺卷/空卷会失败或在 `checks`/`errors` 中说明；仅传主卷且缺少 `.z01` 时 `detect` 报 `partial` 并列出 `missing`，`plan` 计入 `blockedGroups`，`x` 立即停止且不产生产物。
- **`list` 与 `t` 的区别**：`t` 检验完整性/分卷/加密（会尝试完整测试），`list` 只读取目录和条目元数据；预览/列目录不会解出文件。`list` 对未加密文件名但加密数据的压缩包可能仍可显示 `encrypted=true` 的条目列表。
- **`--limit` 只截断 `entries`**：`files`/`folders`/`bytes`/`totalEntries` 仍按完整目录统计；不要用 `entries.Length` 判断总数，用 `totalEntries`。
- **`plan` 只归组不验证内容**：它只做路径/分卷识别；完整性检查用 `t`，目录内容用 `list`，真正解压用 `x`。
- **`detect` 的字段语义**：普通非压缩包文件也可能 `status=ok`（检测完成），判断是否为压缩包看 `isArchive`/`format`，判断隐藏内容看 `embedded.found`，判断分卷看 `split.isVolume`/`split.complete`/`split.missing`；改错后缀看 `extensionMismatch`/`renamed`/`fakeExtension`。分卷成员不单独扫描 `embedded`（`failure="skipped-volume"`）；`--deep=on` 只按扩展名列出嵌套条目、不解包；`--encoding=on`/`--deep=on` 对加密但未提供密码的包会给出 `readable=false` 及原因（不会弹密码框）；`--precheck=on` 需要 `--precheck-dir` 为已存在绝对目录（省略时用首个输入所在目录）。`detect --password` 不写日志、不更新上次密码/密码库。
- **`info` 不暴露秘密**：只返回路径/版本/是否保护等元数据；不会读取或输出密码库/密码/压缩包内容。
- **内部参数**：`--watch`、`--sz-worker`、`--sz-result=`、`--sz-report=`、`--sz-default-dir=`、`--sz-task=`、`--sz-start=`、`--sz-batch=`、`--sz-plan`、`--sz-plan-out=`、`--sz-code-page=`、`--sz-vault-probe`、`--sz-vault-path=`、`--sz-vault-probe-out=` 属于内部进程协作/右键菜单/下载监视/测试用途，不保证跨版本兼容；脚本请使用上述公共命令/选项。
- **下载监视脚本提示**：`--watch` 后台行为由 `SmartZip.ini`（`watchEnabled`、`watchAuto`、`watchSilent`、`watchShowChain` 等）控制；下载监视全局单实例（固定互斥量 `Local\SmartZip.Watch`，最新版本接管旧版本，同版本/旧版本不重复启动，所有者元数据在 `HKCU\Software\SmartZipWatchOwner`）；`watchShowChain`（默认 0，只控制显示）开启后在下载监视状态行、托盘提示、监视记录详情/第 10 列与完成通知摘要显示嵌套链路 `a.rar → b.rar → c.rar → 产物`，不影响命令行 `x`/右键解压，也不会给普通解压产生 `.解压中` 文件标记。
- **真实数据处理**：`--source=delete` 会把外层源包移入回收站；`a --delete-source=on` 使用 7-Zip `-sdel` 永久删除源文件；不可恢复，调用前确认用户意图。
