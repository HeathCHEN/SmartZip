## INI设置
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
- 键(key) 示例 `7zipDir`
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
| 7zipDir  | set | 2.0(0) | %SmartZipDir%\7-zip | 7-zip所在文件夹
| muiltNesting  | set | 2.11(9) | 0 | 启用多文件嵌套解压 | 单文件嵌套总是会被解压
| partSkip  | set | 2.21(14) | 1 | 启用跳过分卷压缩包 | 跳过非第一卷,支持 .part2.rar/.002/.z02 等
| test  | set | 2.20(13) | 0 | 启用处于测试状态的功能
| autoAddPass  | set | 2.20(13) | 0 | 自动新增使用过的密码
| dynamicPassSort  | set | 2.20(13) | 0 | 密码动态排序 | 使用次数多的密码会排在前面
| autoRemovePass  | set | 2.21(14) | 0 | 自动移除密码 | 0禁用,`密码总数>值`时自动移除
| passProbe  | set | 4.10.25 | 1 | 并发试密码 | 同时启动多个 7-Zip 进程试密码；0 为逐个测试
| passProbeThreads  | set | 4.10.25 | 0 | 并发试密码的并发数 | 0 为自动（按 CPU 核数，最多 8），1-16 为固定并发数；关闭 passProbe 时无效
| passDictFile  | set | 4.10.26 |  | 密码字典文件 | 每行一个密码，解压时在密码库之后尝试；支持 UTF-8/ANSI/UTF-16，最多取前 200 万条
| vaultPath  | set | 4.10.31 |  | 密码库文件位置 | 留空保存在 SmartZip.ini；填写后使用每行一个密码的明文文件，每次打开密码库或解压都会重新读取。不能与密码库保护同时使用
| resultNotify  | set | 3.5(70) | 1 | 解压结束或失败后弹框显示最终结果和处理过程 | 处理过程按解压/改名/嵌套解压/复制描述，失败详情会合并显示
| autoUpdate  | set | 3.5(88) | 1 | 启动时自动检查更新 | 从 GitHub Releases 检查，下载后自动安装并重启
| targetDir  | set | 2.21(14) |  | 设置解压的目标目录 | 为空时为第一个文件所在的目录
| parallel  | set | 3.5(21) | 0 | 多选时同时启动的独立进程数 | 0为全部同时(不排队),1为一次一个,大于0时限制同时启动数
| copyTo  | set | 3.5(21) | 0 | 启用解压后复制到指定文件夹 | 复制不是移动,源文件保留
| copyToDir  | set | 3.5(21) |  | 复制目标文件夹 | 为空时不复制,不存在时会自动创建
| delAfterCopy  | set | 3.5(78) | 0 | 复制成功后删除解压产物 | 源压缩包和复制目标不受影响
| winrarFallback  | set | 3.5(22) | 1 | 7-Zip 失败时尝试 WinRAR | 需要安装 WinRAR；按 renameExt 目标后缀并额外尝试 .zip/.rar
| winrarDir  | set | 3.5(22) |  | WinRAR 文件夹或 WinRAR.exe 路径 | 留空自动检测注册表/Program Files
| mojibakeFix  | set | 3.5(23) | 1 | 解压后检测文件名乱码 | 明显乱码时自动还原文件名；无法判断时调用日文乱码处理软件
| mojibakeExe  | set | 3.5(23) | %SmartZipDir%\日文乱码处理软件.exe | 乱码处理软件路径 | 可填 exe 或文件夹
| watchEnabled | set | 4.10.31 | 0 | 启用下载目录监视 | 保存后立即在后台运行，登录 Windows 时自动启动
| watchDir | set | 4.10.31 |  | 旧版监视的文件夹（单目录） | 仅兼容旧配置；启动时自动迁移到 [watchDirs] 第一条并保留原路径，新配置读写 [watchDirs]
| 1,2,3... | watchDirs | 4.14 |  | 要监视的文件夹列表 | 每行一个路径，必须已存在；空条目忽略、重复路径去重；所有目录都会轮询，旧版 watchDir 会自动迁移到这里
| watchAuto | set | 4.10.31 | 0 | 自动解压新下载的压缩包 | 0 只提示「可以解压」，1 复用右键「智能解压」完整流程自动处理（自动改名、密码库/密码表/字典、嵌套/分卷）
| watchSilent | set | 4.14 | 1 | 下载监视静默后台解压 | 1 静默后台解压（不弹窗、不显示流程）；0 按右键智能解压正常流程展示进度/密码提示/结果界面（继续遵循 resultNotify、hideRunSize、openFolderAfter）
| watchRecursive | set | 4.10.31 | 1 | 同时检查监视文件夹的子文件夹 | 对所有监视文件夹生效；SmartZip 自己解压出的文件夹会被排除，避免重复解压
| watchInterval | set | 4.10.31 | 15 | 兜底扫描/轮询间隔（秒） | 3-3600；本地目录使用 Windows 目录变更通知实时监视，新建/改名/写入立即触发检查，此间隔用于低频兜底全量扫描和 UNC/网络路径/事件通知不可用时的降级轮询；旧配置继续有效
| watchStable | set | 4.10.31 | 15 | 文件稳定多久才算下载完成（秒） | 3-3600；大小和修改时间持续不变超过此值才处理（实时监视同样等待稳定后再判定）
| embeddedAuto | set | 4.12.11 | 1 | 自动识别后缀伪装的压缩包 | 1 按内容识别 ZIP/RAR4/RAR5/7z，不看后缀；0 关闭内容扫描并明确拒绝无后缀/任意后缀的普通文件，已知压缩后缀、分卷和 --as-ext 仍可用；老配置缺字段按 1 处理
| appearance | set | 4.12.12 | auto | 设置窗口外观 | light 白天 / auto 自动 / dark 黑夜；auto 时 07:00-19:00 前白天、其余黑夜；缺字段或未知值按 auto
| compressFormat | set | 4.12.0 | zip | 创建压缩包格式 | zip / 7z / tar
| compressLevel | set | 4.12.0 | 5 | 压缩级别 | 0 只打包，9 压缩率最高
| compressMethod | set | 4.12.0 | lzma2 | 7z 压缩方法 | lzma2 / zstd / brotli / lz4 / lz5；后几种由内置 7-Zip ZS 提供
| compressPassword | set | 4.12.0 |  | 压缩密码 | 明文保存；zip 使用 AES-256，7z 可同时加密文件名
| compressHeader | set | 4.12.0 | 1 | 7z 加密文件名 | 0 只加密内容，1 连文件名一起加密
| compressVolume | set | 4.12.0 |  | 分卷大小 | 例如 100m、1g；留空不分卷
| compressSolid | set | 4.12.0 | 0 | 7z 固实压缩 | 0 禁用，1 启用
| compressThreads | set | 4.12.0 | 0 | 压缩线程数 | 0 自动，1-64 固定
| compressDeleteSource | set | 4.12.0 | 0 | 压缩成功后删除源文件 | 使用 7-Zip 的 -sdel，不进入回收站
| 1,2,3... | compressExclude | 4.12.0 |  | 压缩时排除的通配符 | 例如 *.tmp、Thumbs.db、node_modules
| delSource  | set | 2.0(0) | 0 | 启用解压成功删除源文件 | 仅整次处理无错误、无跳过、无复制问题时删除；嵌套压缩包总是会被删除
| delWhenHasPass  | set | 2.0(0) | 0 | 启用源包含密码时解压成功删除源文件 | 此项不必启用`delSource`；仅整次处理无错误时删除
| hideRunSize  | set | 2.11(9) | 10 `MB` | 源大小 `<` `值`时隐藏界面运行 | 无干扰但稍慢 `0-100ms`
| successPercent  | set | 2.0(0) | 10 `MB` | 判断是否解压成功 | `源大小 - 目标大小 > 源大小 * 10%`
| successMinSize  | set | 2.12(10) | 10 `KB` | 判断是否解压成功 | `源大小 < 10kb` (可测试压缩只有一个链接的txt比较大小)
| logLevel  | set | 2.0(0) | 5 | 操作日志等级 0-5 | 依次为 禁用日志,删除,重命名,命令行错误,命令行正确,其他
| cmdLog  | set | 2.11(9) | 0 | 启用测试日志 | 启用可在当前目录查看 __SmartZipCmdLog.txt
| icon  | set | 2.0(0) | %SmartZipDir%\ico.ico | 右键菜单,托盘,界面的图标 | 为空时其为 7-zip 的图标
| 1,2,3...  | password | 2.0(0) | 密码... | 如源有密码遍历密码,成功解压 | 按顺序遍历(把常用的添加在前面)
| openZipName  | menu | 2.0(0) | 用7-Zip打开 | `o`右键菜单名称
| unZipName  | menu | 2.0(0) | 智能解压 | `x`右键菜单名称
| previewName | menu | | 解压前预览 | `preview` 右键和「发送到」菜单名称
| checkZipName | menu | 4.10.31 | 检查压缩包 | `t` 右键和「发送到」菜单名称 | 检查完整性，分卷缺卷时直接列出缺失的分卷文件名
| addZipName  | menu | 2.0(0) | 压缩 | `a`右键菜单名称
| contextMenu  | menu | 2.14(12) | 1 | 启用提示注册右键 | 只会影响注册界面的默认选中状态
| sendTo  | menu | 2.14(12) | 1 | 启用提示注册发送到菜单 | 两项启用一项即可显示注册界面
| openAdd  | 7z | 2.0(0) | .zip" -tzip -mx=0 -aou -ad | 7-zip新建压缩包默认参数 | 执行`o`时(用7-zip打开非压缩文件)
| add  | 7z | 2.0(0) | .zip" | 旧版压缩参数（已不再使用） | 4.12.0 起由 compress* 设置生成，保留仅为兼容旧配置
| 1,2,3...  | ext | 2.0(0) | `zip`... | 源后缀名`=` `值`表示其为压缩包 | 会在打开或解压时判断
| 1,2,3...  | extExp | 2.0(0) | `^\d+$`... | 源后缀名`~=` `值`表示其可能为压缩包 | 会在解压时判断
| 1,2,3...  | extForOpen | 2.0(0) | `iso`... | 源后缀名`=` `值`表示其可作为压缩包打开 | 会在打开时判断
| 1,2,3...  | renameExt | 2.0(0) | mp+3 → mp3，MOV.bz2、MOV、mp4 → zip，7zz → 7z，pdf、jpg、png、r32、txt、gif → rar | 解压后按最长匹配后缀改名 | 改成压缩格式前会检查文件内容
| 1,2,3...  | excludeName | | `.DS_Store`、`__MACOSX`、`Thumbs.db` | 解压时跳过名称包含关键词的项目 |
| 1,2,3...  | renameName | 2.0(0) | `666666<--->`... | 解压后文件名`包含` `左`时改名 | 替换 `666666` 为 空
| 1,2,3...  | renameExp | 2.0(0) | `^[ 	]+<--->`... | 解压后文件名`~=` `左`时改名 | 替换 文件名首部空白字符 为 空
| 1,2,3...  | deleteExt | 2.0(0) | ... | 解压后文件后缀名`=` `左`时删除
| 1,2,3...  | deleteName | 2.0(0) | ... | 解压后文件后名`包含` `左`时删除
| 1,2,3...  | deleteExp | 2.0(0) | ... | 解压后文件名`~=` `左`时删除
| 1,2,3...  | unZipCheckError | 2.0(0) | `ERROR:<--->10`... | 命令行`匹配` `左` `右`次提示输入密码 | 匹配 `ERROR:` `10` 次
| 1,2,3...  | unZipCheckErrorExp | 2.0(0) | ... | 命令行`~=` `左` `右`次提示输入密码 | 启用`cmdLog`后可查看命令行
| 1,2,3...  | unZipCheckErrorContinueExP | 2.0(0) |  | 命令行`~=` `左` `右`次跳过此项 | 它不是压缩包
| 1,2,3...  | unZipCheckSuccess | 2.0(0) | ... | 命令行`匹配` `左` `右`次解压 | 密码正确或无需密码
| 1,2,3...  | unZipCheckSuccessExp | 2.0(0) | ... | 命令行`~=` `左` `右`次解压 | 此类型可启用`cmdLog`查看内容
| 1,2,3...  | openZipCheckError | 2.0(0) | ... | 用于打开的判断,同上
| 1,2,3...  | openZipCheckErrorExp | 2.0(0) | ... | 同上
| 1,2,3...  | openZipCheckSuccess | 2.0(0) | ... | 同上
| 1,2,3...  | openZipCheckSuccessExp | 2.0(0) | ... | 同上
| version  | temp | 2.11(12) | 当前内部版本号 | 标识内部版本号 | 用来新增新版本ini,无需理会
| lastPass  | temp | 2.0(0) |  | 最后使用的密码 | 无需理会
| guiShow  | temp | 2.0(0) |  | GUI显示状态 | 无需理会
| isLoop  | temp | 2.0(0) |  | 正在解压嵌套文件 | 无需理会
| addDir2Pass | personalized | 2.14(12) | 0 | 启用把文件夹名称当作密码 | 此节一般是特殊需求,一般无需理会
| 1,2,3...  | passwordSort | 2.20(13) | ... | 保存密码使用次数 | 无需理会

- 已移除
    - ~~openZip~~
    - ~~unZip~~
    - ~~addZip~~
- 待移除
    - successMinSize
    - unZipCheckErrorContinueExP
