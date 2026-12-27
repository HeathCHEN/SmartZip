## INI设置
本文对应 SmartZip 4.15.54（build 169）；默认值以首次运行生成的 `SmartZip.ini` 和程序迁移逻辑为准。

- 直接运行 `SmartZip.exe` 会弹出设置
- 推荐设置
    - 清空 `password rename delete` 节下所有内容,按需求添加
    - 在 `menu` 节下按需求启用单个右键菜单
- 源 被解压或被压缩的文件
- 目标 解压或压缩后的文件
- 值 设定的值
    - `<--->` 分为两部分,用左,右表示
    - 值为数字的不要设置为字符和负数
       - 举例 `autoRemovePass` 设为`-1,-2,-3...`会移除所有密码
- 键(key) 示例 `zipDir`
    - 以数字为名称表示其可自行增加,从`1`开始
        - 比方说密码为`1,2,3...7`,如需新增在当前节`password`添加 `8,9,10...`
    - `...` 表示其为递增
- 节(section) 示例 `[set]`
    - 名称以 `Exp` 结尾代表其为 正则表达式 示例 `[extExp]`
        - `源后缀名 ~= 值` 表示 源后缀名 匹配 值
- 如说明含有启用或禁用,则默认 `0`禁用,`1`启用
- 相对路径 `%SmartZipDir%` ,它表示`SmartZip.exe`所在的文件夹,不包含最后的`\`
- 路径里也可以使用 Windows 环境变量(如 `%SystemRoot%`、`%LOCALAPPDATA%`),程序会先展开再使用


| 键(key) | 节(section) | 版本 | 默认值 | 说明 | 示例/更多说明 |
| ------------- | ------------- | ------------- | ------------- | ------------- | ------------- |
| zipDir  | set | 2.0(0) | %SmartZipDir%\7-zip | 7-zip所在文件夹 | 必须包含 7z.exe、7zG.exe、7zFM.exe |
| nesting  | set | 2.11(9) | 1 | 启用单个内层压缩包续解 | 解出的单个文件如果是压缩包则继续解压 |
| nestingMuilt  | set | 2.11(9) | 0 | 启用结果文件夹顶层多压缩包续解 | 只检查结果文件夹顶层的压缩包；设置页已与 nesting 合并为「自动解压嵌套压缩包」一个开关，切换时同时写两项（旧配置两项不一致时打开设置页按任一开启即统一为开启） |
| partSkip  | set | 2.21(14) | 1 | 启用跳过分卷压缩包 | 只从第一卷解压，支持 .part2.rar/.002/.z02 等 |
| test  | set | 2.20(13) | 0 | 启用处于测试状态的功能 |
| autoAddPass  | set | 2.20(13) | 0 | 自动保存解压成功的密码 | 关闭时字典/后备引擎命中的密码不会写入密码库 |
| dynamicPassSort  | set | 2.20(13) | 1 | 优先尝试常用密码 | 使用次数多的密码会排在前面；0 按列表顺序 |
| autoRemovePass  | set | 2.21(14) | 0 | 自动移除密码 | 0禁用,`密码总数>值`时自动移除 |
| passProbeEnabled  | set | 4.15.28 | 1 | 密码探测总开关（关闭后不读取密码库/密码文件/字典自动尝试密码，手动输入仍可用） | 0 关闭 |
| passFiles  | passFiles | 4.15.28 | | 密码文件/字典表列表（每行一个密码；第一个文件为密码库主文件） | 支持多个文件 |
| passProbe  | set | 4.10.25 | 1 | 并发解密 | 同时启动多个 7-Zip 进程试密码；0 为逐个测试 |
| passProbeThreads  | set | 4.10.25 | 0 | 并发解密的并发数 | 0 为自动（按 CPU 核数，最多 8），1-16 为固定并发数；关闭 passProbe 时无效 |
| passDictFile  | set | 4.10.26 |  | 密码字典文件 | 每行一个密码，解压时在密码库之后尝试；支持 UTF-8/ANSI/UTF-16，最多取前 200 万条 |
| vaultPath  | set | 4.10.31 |  | 密码库文件位置 | 留空保存在 SmartZip.ini；填写后使用每行一个密码的明文文件，每次打开密码库或解压都会重新读取。不能与密码库保护同时使用 |
| resultNotify  | set | 3.5(70) | 1 | 解压结束或失败后弹框显示最终结果和处理过程 | 处理过程按解压/改名/嵌套解压/复制描述，失败详情会合并显示 |
| openFolderAfter  | set | 4.12.13 | 0 | 解压成功后打开结果文件夹 | 复制成功时打开复制位置，否则打开解压/保存位置 |
| autoUpdate  | set | 3.5(88) | 1 | 打开设置时自动检查更新 | 从 GitHub Releases 检查，下载后自动安装并重启 |
| targetDir  | set | 2.21(14) |  | 设置解压的目标目录 | 为空时为第一个文件所在的目录 |
| extractToSameNameFolder  | set | 4.12.13 | 0 | 解压到“文件名”文件夹 | 关闭（默认）时使用 smart 布局：多个顶层项目直接放入目标目录，不再额外套同名文件夹（外层和嵌套解压均如此）；开启时同名文件夹已存在自动追加 _1、_2 |
| extractPrecheck  | set | 4.12.13 | 1 | 解压前检查目标盘和临时盘空间 | 对 20 MB 以上的压缩包生效 |
| parallel  | set | 3.5(21) | 0 | 多选时同时启动的独立进程数 | 0为全部同时(不排队),1为一次一个,大于0时限制同时启动数 |
| copyTo  | set | 3.5(21) | 0 | 启用解压后复制到指定文件夹 | 复制不是移动,源文件保留 |
| copyToDir  | set | 3.5(21) |  | 复制目标文件夹 | 为空时不复制,不存在时会自动创建 |
| delAfterCopy  | set | 3.5(78) | 0 | 复制成功后删除原解压结果，只保留复制副本 | 界面「文件处理 → 复制结果」；复制失败/取消/跳过时保留解压结果；源压缩包和复制目标不受影响 |
| copyCancelCleanup  | set | 4.12.13 | 1 | 取消复制时删除本次已复制的文件 | 已覆盖的旧文件无法恢复；关闭可保留断点 |
| bsdtarFallback  | set | 4.12.13 | 1 | 7-Zip 失败时尝试 bsdtar/libarchive | 加密 RAR 会跳过 bsdtar 直接走 UnRAR/WinRAR |
| bsdtarExe  | set | 4.12.13 | %SmartZipDir%\tar.exe | bsdtar/tar.exe 路径 | 不存在时依次回退随包 tar.exe、%SystemRoot%\System32\tar.exe |
| winrarFallback  | set | 3.5(22) | 1 | 7-Zip 失败时尝试 WinRAR | 需要安装 WinRAR；按 renameExt 目标后缀并额外尝试 .zip/.rar |
| winrarDir  | set | 3.5(22) |  | WinRAR 文件夹或 WinRAR.exe 路径 | 留空自动检测注册表/Program Files |
| mojibakeFix  | set | 3.5(23) | 1 | 解压后检测文件名乱码 | 明显乱码时自动还原文件名；无法判断时调用日文乱码处理软件 |
| mojibakeExe  | set | 3.5(23) | %SmartZipDir%\日文乱码处理软件.exe | 乱码处理软件路径 | 可填 exe 或文件夹 |
| watchEnabled | set | 4.10.31 | 0 | 启用下载目录监视 | 保存后立即在后台运行，登录 Windows 时自动启动；关闭后立即停止并移除登录启动项，设置页「监听文件」下方依赖项（监视文件夹/自动解压/链路显示/系统通知/静默解压/扫描等）全部置灰不可用 |
| watchDir | set | 4.10.31 |  | 旧版监视的文件夹（单目录） | 仅兼容旧配置；启动时自动迁移到 [watchDirs] 第一条并保留原路径，新配置读写 [watchDirs] |
| 1,2,3... | watchDirs | 4.14 |  | 要监视的文件夹列表 | 每行一个路径，必须已存在；空条目忽略、重复路径去重；所有目录共享递归/自动解压/间隔/稳定时间设置，本地目录事件驱动实时触发 + 兜底扫描，网络路径降级轮询；旧版 watchDir 会自动迁移到这里 |
| watchAuto | set | 4.10.31 | 0 | 自动解压新下载的压缩包 | 0 只提示「可以解压」，1 复用右键「智能解压」完整流程自动处理（自动改名、密码库/密码表/字典、嵌套/分卷） |
| watchNotifyEnabled | set | 4.15 | 1 | 系统通知总开关 | 1 允许发送下载监视系统通知，由 watchNotifyStartup / watchNotifyExtractStart / watchNotifyExtractDone 分别控制；0 关闭全部下载监视系统通知（保留三个子开关配置，运行时一律不弹）；老配置缺字段按 1 迁移 |
| watchNotifyStartup | set | 4.15 | 1 | 下载监视启动时通知 | 1 监视后台启动时弹出系统通知「下载监视已启动」；0 不弹；老配置缺字段按 1 迁移 |
| watchNotifyExtractStart | set | 4.15 | 1 | 开始解压时通知 | 1 自动解压每个压缩包时弹出系统通知「开始解压：文件名」；0 不弹；与 watchSilent 无关，静默模式也按本开关提示 |
| watchNotifyExtractDone | set | 4.15 | 1 | 解压完成时通知 | 1 自动解压结束时弹出系统通知「解压完成：文件名」和成功/失败结果摘要（失败概要显示原因）；本次还需要自动复制时，复制结束后再单独弹一条「复制完成：文件名」通知并如实说明成功/失败/取消/跳过（两条分开提示，不合并，均由本开关控制）；0 不弹这两条完成通知；同一文件/任务各阶段最多一次，与 resultNotify 弹窗相互独立 |
| watchInProgressMark | set | 4.15 | 1 | 后缀标记解压中文件 | 1 下载监视自动解压时把当前正在解压的源文件/嵌套层临时改名为「原名.解压中」，结束/失败/取消后恢复原名；0 不修改文件名（右键与命令行本来就不加此后缀）；默认 1，老配置缺字段自动补 1；保存后即时生效，不重启 watcher |
| watchShowChain | set | 4.15 | 0 | 显示嵌套解压链路与进度 | 1 在「文件处理 → 监听文件」状态行、托盘提示、监视记录详情和完成通知摘要显示当前层与 `a.rar → b.rar → c.rar` 链路（记录第 10 列；只在进入/离开嵌套层、复制、结束时更新，不逐层弹通知）；0 不显示附加链路/进度，行为/通知与之前一致；默认 0，老配置缺字段自动补 0；保存后即时生效，不重启 watcher；只控制显示，不关闭当前层 `.解压中` 文件标记 |
| watchSilent | set | 4.14 | 1 | 下载监视静默解压 | 1 只关闭 7-Zip 进度/试密码/密码库解锁/手动密码输入/结果弹窗（不弹进度/结果窗口），不吞掉按开关开启的系统通知；0 按右键智能解压正常流程展示进度/密码提示/结果界面（继续遵循 resultNotify、hideRunSize、openFolderAfter） |
| watchRecursive | set | 4.10.31 | 1 | 同时检查监视文件夹的子文件夹 | 对所有监视文件夹生效；SmartZip 自己解压出的文件夹会被排除，避免重复解压 |
| watchInterval | set | 4.10.31 | 15 | 兜底扫描/轮询间隔（秒） | 3-3600；本地目录使用 Windows 目录变更通知实时监视，新建/改名/写入立即触发检查，此间隔用于低频兜底全量扫描和 UNC/网络路径/事件通知不可用时的降级轮询；旧配置继续有效 |
| watchStable | set | 4.10.31 | 15 | 文件稳定性等待时间（秒） | 3-3600；大小和修改时间持续不变超过此值才处理（实时监视同样等待稳定后再判定） |
| embeddedAuto | set | 4.12.11 | 1 | 自动识别压缩包格式（忽略扩展名） | 1 按内容识别 ZIP/RAR4/RAR5/7z，不看后缀；0 关闭内容扫描并明确拒绝无后缀/任意后缀的普通文件，已知压缩后缀、分卷和 --as-ext 仍可用；老配置缺字段按 1 处理 |
| appearance | set | 4.12.12 | auto | 设置窗口外观 | light 白天 / auto 自动 / dark 黑夜；auto 时 07:00-19:00 前白天、其余黑夜；缺字段或未知值按 auto |
| language | set | 4.15 | zh-CN | 设置界面语言 | zh-CN 简体中文（默认）/ en English；也可在「常规」页的「界面语言」下拉框切换，切换后立即生效并保存；缺字段或未知值按 zh-CN，旧配置自动补写 zh-CN 并保留其余设置 |
| compressFormat | set | 4.12.0 | zip | 创建压缩包格式 | zip / 7z / tar |
| compressLevel | set | 4.12.0 | 5 | 压缩级别 | 0 只打包，9 压缩率最高 |
| compressMethod | set | 4.12.0 | lzma2 | 7z 压缩方法 | lzma2 / zstd / brotli / lz4 / lz5；后几种由内置 7-Zip ZS 提供 |
| compressPassword | set | 4.12.0 |  | 压缩密码 | 明文保存；zip 使用 AES-256，7z 可同时加密文件名 |
| compressHeader | set | 4.12.0 | 1 | 7z 加密文件名 | 0 只加密内容，1 连文件名一起加密 |
| compressVolume | set | 4.12.0 |  | 分卷大小 | 例如 100m、1g；留空不分卷 |
| compressSolid | set | 4.12.0 | 0 | 7z 固实压缩 | 0 禁用，1 启用 |
| compressThreads | set | 4.12.0 | 0 | 压缩线程数 | 0 自动，1-64 固定 |
| compressDeleteSource | set | 4.12.0 | 0 | 压缩成功后删除源文件 | 使用 7-Zip 的 -sdel，不进入回收站 |
| 1,2,3... | compressExclude | 4.12.0 |  | 压缩时排除的通配符 | 例如 *.tmp、Thumbs.db、node_modules |
| delSource  | set | 2.0(0) | 0 | 删除所有解压成功的原压缩包 | 仅整次处理无错误、无跳过、无复制问题时删除外层原压缩包；设置页三选一映射：① delSource=0,delWhenHasPass=0；② delSource=1,delWhenHasPass=0；③ delSource=0,delWhenHasPass=1；旧配置 1+1 仍按删除全部执行；嵌套中间产物由 delIntermediate 独立控制 |
| delIntermediate  | set | 4.15.37 | 1 | 删除嵌套中间压缩包 | 独立开关：开（默认）回收嵌套解压产生的中间压缩包，关保留在解压结果中；不删除最外层原压缩包，与是否删除外层原压缩包互不影响 |
| delWhenHasPass  | set | 2.0(0) | 0 | 仅删除用密码解压成功的原压缩包 | 只删除确实使用密码成功解开的外层原压缩包；设置页映射为三选一的③（delSource=0, delWhenHasPass=1）；仅整次处理无错误时删除 |
| hideRunSize  | set | 2.11(9) | 10 `MB` | 源大小 `<` `值`时隐藏界面运行 | 无干扰但稍慢 `0-100ms` |
| successPercent  | set | 2.0(0) | 90 | 容忍解压不完整的最小比例（%） | 非零退出码且未取消时，解出总大小达到原包大小的该百分比仍判成功；结果等大或更大也算成功 |
| logMax  | set | 4.12.13 | 100 | 任务历史保留条数 | 超过上限时移除最早记录 |
| logLevel  | set | 2.0(0) | 0 | 操作日志等级 0-5 | 依次为 禁用日志,删除,重命名,命令行错误,命令行正确,其他 |
| cmdLog  | set | 2.11(9) | 0 | 启用命令行日志 | 启用后写入程序目录 cmdLog.txt；开启密码库保护时强制禁用 |
| compactSettings  | set | 4.12.13 | 0 | 设置窗口简洁模式 | 1 收起设置项下方说明，悬停名称查看说明 |
| previewCache  | set | 4.11.0 | 1 | 缓存压缩包结构（预览缓存） | 源包/规则/embeddedAuto 变化后自动失效 |
| previewCacheMaxMB  | set | 4.11.0 | 200 | 预览缓存占用上限（MB） | 0 不限制 |
| previewCacheMaxDays  | set | 4.11.0 | 30 | 预览缓存保留天数 | 0 不限制 |
| previewCacheMaxFiles  | set | 4.11.0 | 200 | 最多缓存多少个压缩包 | 0 不限制 |
| previewAutoProbe  | set | 4.15.11 | 1 | 预览时后台自动展开嵌套/内藏压缩包 | 关闭后预览只读当前目录 |
| previewMaxNested  | set | 4.15.11 | 30 | 预览最多自动展开压缩包数 | 最小 1 |
| previewMaxProbeCandidates  | set | 4.15.11 | 60 | 单轮最多检查候选数 | 最小 1 |
| previewMaxEmbeddedProbes  | set | 4.15.11 | 12 | 最多内藏探测数 | 0 不限制 |
| previewMaxProbeMB  | set | 4.15.11 | 10240 | 单候选探测体积上限（MB） | 最小 1 |
| previewPasswordBudgetSec  | set | 4.15.11 | 15 | 内层密码自动尝试总时长（秒） | 最小 1 |
| previewPageSize  | set | 4.15.11 | 250 | 预览每次加载条目数 | 最小 1 |
| previewMaxTreeCacheNodes  | set | 4.15.11 | 4000 | 预览树缓存最大节点数 | 最小 1 |
| icon  | set | 2.0(0) | %SmartZipDir%\SmartZip.exe（源码为 ico.ico） | 右键菜单,托盘,界面的图标 | 为空时其为 7-zip 的图标 |
| 1,2,3...  | password | 2.0(0) | 密码... | 如源有密码遍历密码,成功解压 | 按顺序遍历(把常用的添加在前面) |
| openZipName  | menu | 2.0(0) | 用7-Zip打开 | `o`右键菜单名称 |
| unZipName  | menu | 2.0(0) | 智能解压 | `x`右键菜单名称 |
| unZipToName  | menu | 4.12.13 | 解压到… | `xto` 右键菜单名称 |
| unZipHereName  | menu | 4.12.13 | 解压到当前位置 | `xhere` 右键菜单名称 |
| previewName | menu | | 解压前预览 | `preview` 右键和「发送到」菜单名称 |
| checkZipName | menu | 4.10.31 | 检查压缩包 | `t` 右键和「发送到」菜单名称 | 检查完整性，分卷缺卷时直接列出缺失的分卷文件名 |
| unZipCPName  | menu | 4.10.31 | 手动指定代码页解压 | `xc` 右键和「发送到」菜单名称 |
| panelName  | menu | 4.10.31 | 打开SmartZip控制面板 | 打开 SmartZip 设置的右键菜单名称 |
| addZipName  | menu | 2.0(0) | 压缩 | `a`右键菜单名称 | 设置页称「创建压缩包」 |
| contextMenu  | menu | 2.14(12) | 1 | 启用提示注册右键 | 只会影响注册界面的默认选中状态 |
| sendTo  | menu | 2.14(12) | 1 | 启用提示注册发送到菜单 | 两项启用一项即可显示注册界面 |
| openAdd  | 7z | 2.0(0) | .zip" -tzip -mx=0 -aou -ad | 7-zip新建压缩包默认参数 | 执行`o`时(用7-zip打开非压缩文件) |
| add  | 7z | 2.0(0) | .zip" | 旧版压缩参数（已不再使用） | 4.12.0 起由 compress* 设置生成，保留仅为兼容旧配置 |
| 1,2,3...  | ext | 2.0(0) | `zip`... | 源后缀名`=` `值`表示其为压缩包 | 会在打开或解压时判断 |
| 1,2,3...  | extExp | 2.0(0) | `^\d+$`... | 源后缀名`~=` `值`表示其可能为压缩包 | 会在解压时判断 |
| 1,2,3...  | extForOpen | 2.0(0) | `iso`... | 源后缀名`=` `值`表示其可作为压缩包打开 | 会在打开时判断 |
| 1,2,3...  | renameExt | 2.0(0) | 空（4.15.42 起默认不预置规则） | 全部嵌套解压完成后对最终产物按最长匹配后缀改名（不参与发现嵌套包） | 改成压缩格式前会检查文件内容 |
| 1,2,3...  | excludeExt | | 空 | 解压时跳过指定扩展名 | 让 7-Zip 跳过包内该扩展名（填写时省略点） |
| 1,2,3...  | excludeName | | `.DS_Store`、`__MACOSX`、`Thumbs.db` | 解压时跳过名称包含关键词的项目 |
| 1,2,3...  | renameName | 2.0(0) | 空（4.15.42 起默认不预置规则） | 全部嵌套解压完成后对最终产物名称`包含` `左`时改名 | 替换 `左` 为 `右` |
| 1,2,3...  | renameExp | 2.0(0) | 空（4.15.42 起默认不预置规则） | 全部嵌套解压完成后对最终产物名称`~=` `左`时改名 | 正则替换 |
| 1,2,3...  | deleteExp | 2.0(0) | ... | 解压后文件名`~=` `左`时删除 | 在重命名之前执行，移入回收站 |
| 1,2,3...  | unZipCheckError | 2.0(0) | `ERROR:<--->10`... | 命令行`匹配` `左` `右`次提示输入密码 | 匹配 `ERROR:` `10` 次 |
| 1,2,3...  | unZipCheckErrorExp | 2.0(0) | ... | 命令行`~=` `左` `右`次提示输入密码 | 启用`cmdLog`后可查看命令行 |
| 1,2,3...  | unZipCheckErrorContinueExP | 2.0(0) |  | 旧键，当前版本不读取 | 保留仅为兼容旧配置 |
| 1,2,3...  | unZipCheckSuccess | 2.0(0) | ... | 命令行`匹配` `左` `右`次解压 | 密码正确或无需密码 |
| 1,2,3...  | unZipCheckSuccessExp | 2.0(0) | ... | 命令行`~=` `左` `右`次解压 | 此类型可启用`cmdLog`查看内容 |
| 1,2,3...  | openZipCheckError | 2.0(0) | ... | 用于打开的判断,同上 |
| 1,2,3...  | openZipCheckErrorExp | 2.0(0) | ... | 同上 |
| 1,2,3...  | openZipCheckSuccess | 2.0(0) | ... | 同上 |
| 1,2,3...  | openZipCheckSuccessExp | 2.0(0) | ... | 同上 |
| version  | temp | 2.11(12) | 当前内部版本号 | 标识内部版本号 | 用来新增新版本ini,无需理会 |
| lastPass  | temp | 2.0(0) |  | 最后使用的密码 | 无需理会 |
| guiShow  | temp | 2.0(0) |  | GUI显示状态 | 无需理会 |
| isLoop  | temp | 2.0(0) |  | 正在解压嵌套文件 | 无需理会 |
| addDir2Pass | set | 2.14(12) | 0 | 启用把文件夹名称当作密码 | 特殊需求，一般无需理会 |
| 1,2,3...  | passwordSort | 2.20(13) | ... | 保存密码使用次数 | 无需理会 |

- 已移除/当前版本不再读取
    - ~~openZip~~
    - ~~unZip~~
    - ~~addZip~~
    - ~~muiltNesting~~（改用 `nesting` 与 `nestingMuilt`）
    - ~~deleteExt~~
    - ~~deleteName~~（改用 `deleteExp`）
    - ~~successMinSize~~
    - ~~unZipCheckErrorContinueExP~~
