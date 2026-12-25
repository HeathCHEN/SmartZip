# SmartZip 主程序「保守收敛整理」记录（2026-12-25）

## 范围与约束

- 基线：`origin/main` = `d65445a`（build 117，`SmartZip.ahk` 约 504 KB / 13,265 行，`ui/ArchivePreview.ahk` 4,197 行）。
- 目标：只做行为等价的去重、抽小 helper、清理确定无调用的死代码和错位注释，不改变功能、默认值、界面文案、日志/通知格式、配置键、CLI 行为、压缩/解压逻辑，不引入分层架构。
- 并行避让：`ui/ArchivePreview.ahk` 正由 item 324 的 worker 修改并会发布新版本，本次未改动该文件，也未改动 `F:\系统软件\SmartZip` 部署目录。
- 未提升 `MainVersion`/`buildVersion`（保持 `4.15.2` / build 117），版本号留给合并/发布前由协调者统一处理，避免与 item 324 的发布冲突。
- 所有等价性判断基于逐段核对两个实现的差异；每个合并项都保留原分支中真正不同的参数/文案/编码/顺序。

## 改动清单（合并前 → 合并后，行为等价依据）

1. **重复的 JSON 字符串转义实现**
   - 位置：`SmartZip.ahk` 原 `SmartZip.JsonString`（约 L5651-5660）与顶层 `CliJsonString`（约 L13255-13264）逐字符相同。
   - 现在：抽出顶层 `JsonEscape(value)`（L12744 起），`JsonString`（L5522）和 `CliJsonString` 都只做一行委托。
   - 等价依据：转义规则（`\`、`"`、控制字符 `\\uXXXX`）与空串返回 `""` 原样保留；调用点与输出不变。

2. **重复的命名互斥量 + Critical 包装**
   - 位置：`WithConfigFileLock`（原 L8939-8965）与 `SmartZip.WithTaskLogLock`（原 L8103-8129）。
   - 现在：抽出 `WithNamedMutex(mutexName, timeoutMs, timeoutMessage, action)`（L8506 起）；两个调用方分别传入原互斥量名（`Local\SmartZip.Config.` / `Local\SmartZip.Tasks.`）、原超时（15000 / 3000 ms）和原错误文案。
   - 等价依据：`CreateMutexW`、`Critical("On")`、`WaitForSingleObject`、`ReleaseMutex`、`CloseHandle`、`Critical(wasCritical)` 顺序与返回值完全一致。

3. **重复的程序自身命令行前缀拼接**
   - 位置：`SmartZip.StartTask`（L7776）、`WatchService.LaunchSettings`（L12025）、`WatchRunCommand`（L11108）、`PasswordVault.ProbeNetwork`（`PasswordVault.ahk` L347）、`SettingsPanel.Close`（`ui/SettingsPanel.ahk` L1864）。
   - 现在：抽出 `SelfExecutableCommand()`（L9010 起），编译版返回 `"<exe>"`、源码运行返回 `"<AutoHotkey>" "<script>"`；5 处改用同一 helper。
   - 等价依据：逐处核对引号、空格和 `A_IsCompiled` 分支一致。

4. **与 `ArchiveDetect` 重复的小工具/包装**
   - 位置：`SmartZip.HasFileName` / `WatchService.HasName`（与 `ArchiveDetect.HasName` 相同）、`SmartZip.JoinFileNames` ↔ `ArchiveDetect.JoinNames`、`SmartZip.BaseName` ↔ `ArchiveDetect.FileName`、`SmartZip.ArchiveSetSize` ↔ `ArchiveDetect.SetSize`、`SmartZip.IsArchiveFile` ↔ `ArchiveDetect.IsArchiveFile`。
   - 现在：统一调用 `ArchiveDetect` 实现；`SmartZip` 侧保留同名薄包装或直接替换调用点（L1870、L12031 等），删除两份重复的 `HasName`。
   - 等价依据：`JoinNames`（默认 limit=5、省略号“等 N 个”）、`FileName`、`SetSize`、`HasName`（忽略大小写）、`IsArchiveFile`（`MagicFormat != ""`）逐行一致。

5. **重复的时间倒序插入排序**
   - 位置：`PreviewCacheTrim`（原 L9600-9608）与 `CleanOldBackups`（原 L9663-9671）完全相同的比较/交换循环。
   - 现在：抽出 `SortByTimeDesc(arr)`（L9179 起），两处直接调用；输入数组仍是原地排序。
   - 等价依据：`StrCompare(arr[i].time, arr[i+1].time) < 0` 比较与交换逻辑相同。

6. **`IniCreate` 老配置默认值迁移的重复分支**
   - 位置：`IniCreate` 的 `if iniExist` 段原约 100 行逐项 `if ini.Read(...) = "" ini.setWrite(...)`（L10539-10640）。
   - 现在：按原写入顺序分成 3 组循环（值读取已有的 `ini.map.%key%[1]` 默认表），`language` 校验、`watchDir` 旧单目录迁移、`watchDirs`、6 个菜单中文默认和 `mojibakeExe` 特殊处理原样保留（L10161 起）。
   - 等价依据：逐项核对原键列表、默认值（均与 `ini.map` 一致）、写入顺序、空值处理与特殊分支；新文件首次创建段未改。

7. **密码库 INI 节过滤/保留规则重复**
   - 位置：`WriteExternalPasswordMetadata`（原 L9986-10031）与 `WritePasswordLibrary`（原 L10223-10296）中相同的“去 password* 节、保留 temp/lastPass、其余行原样保留”循环。
   - 现在：抽出 `StripPasswordSections(original, lastPass, writeLastPass)`（L9576 起）；调用方传 `true` / `!mode`，保留“加密模式不写明文 lastPass”的差异。
   - 等价依据：节名正则、temp 首次处理、lastPass 去除/追加与 `\r\n` 拼写完全一致。

8. **监视状态写入与结果 JSON 原子写重复**
   - 位置：`WriteCommandReport`（原 L5580-5595）、`WriteJsonResultFile`（原 L5711-5730）、`CliInfo --result`（原 L13233-13250）三处“临时文件 + FileMove(0) + 错误输出 + 清理”。
   - 现在：抽出 `WriteResultFileAtomic(path, text, errorLabel)`（L9893 起），保留 `UTF-8-RAW`、`FileMove(..., 0)`、末尾换行和错误文案（“任务结果”/“结果文件”）；`WriteCommandReport`、`WriteJsonResultFile`、`CliInfo` 改调它。
   - 位置：`WatchWriteTextAtomic`、`WatchWriteStateAtomic`、`WatchService.WriteModeFile`、`RecordTaskResult` 预览缓存写入四处的“临时文件 + FileMove(1) + 吞掉失败清理”。
   - 现在：抽出 `WriteTextAtomic(path, text, encoding)`（L9878 起），调用方保留原编码（`UTF-8-RAW` / `UTF-8`）。
   - 等价依据：临时文件命名（`path.tmp.<pid>`）、编码、覆盖标志、失败处理与返回码（0/3）逐处核对一致。

9. **下载监视状态清理/溢出判断重复**
   - 位置：`FlushNotifyEvents` 中 items/seen/content 三处相同的“是否在溢出的监视根下”循环（原 L11800-11837）；`ApplyNotifyPaths` 中 removed/arrived 两处与 `RecoverInProgressFile` 的 items/outputs/seen/content/notified 清理（原 L11905-11939、L12811-12825）。
   - 现在：新增 `WatchService.InAnyRoot(key, roots)`（L11419）和 `ForgetPathState(key, includeOutputs := true)`（L11429）；`arrived` 仍传 `false` 保留 output 标记，`removed`/遗留恢复传 `true`。
   - 等价依据：删除顺序、状态变更返回值、是否清 outputs 的差异均保持一致。

10. **监视状态对象写入与提示窗关闭重复**
    - `WatchService.Mark` / `MarkDone` / `MarkDeleteFailed`（原 L12956-12982）合并为 `Mark(item, status, outputs := "")`（L12466）：无 outputs 时 `output` 为空且不登记产物根，有 outputs 时同样先 `AddOutputRoot` 再 `WatchSaveState`。
    - `WatchService.PromptExtract` / `PromptLater`（原 L13045-13071）的关闭提示窗逻辑抽出 `TakePrompt()`（L12544）。
    - `PasswordVault` 与 `SettingsPanel` 的回滚/更新 PowerShell 路径选择合并为 `PowerShellExe()`（L9015 起）。
    - `WatchInterval()` / `WatchStable()` 的 3..3600 秒钳制合并为 `ClampWatchSeconds(value)`（L10935 起）。
    - `WatchIsInProgressPath` / `WatchStripInProgressSuffix` 改用已有的 `WatchInProgressSuffix()`，不再硬编码 `".解压中"`。
    - `LoadUnzipSettings` / `CopyCommand` 的 `ini.<key> = "" ? default : Integer(ini.<key>)` 11 处合并为 `IniIntDefault(key, default)`（L10014 起），缺键/空值回退默认值语义不变。
    - 把错放在 `WatchStatusTextEnglish` 上方的 `WatchSilent` 说明注释移回 `WatchSilent()` 前（纯注释移动）。

11. **清理确定零调用的死代码（全仓 grep 与 AHK 方法/字符串调用检索均无引用）**
    - `SmartZip.UnzipParallel`（原 L6173-6321，149 行）、`RunWorker`（原 L6323-6344）、`ReadWorkerResult`（原 L6346-6413）、`WaitForDirStable`（原 L2991-3014）、`CollectArchiveOutputs`（原 L4885-4910）、`MarkArchiveSourcesSkipped`（原 L4945-4967），共约 312 行。
    - 保留 `--sz-worker`、`WriteResult`、`worker` 分支等内部协议代码，因为 `README`/`SmartZip-Agent.md` 把 `--sz-worker` 列为内部参数，外部脚本仍可能直接调用。

## 故意没动及原因

- `ui/ArchivePreview.ahk`：item 324 正在修改并会发布，整文件未动；看到的机会（缓存读取/写入的重复结构、多处相同的进程启动/关闭模板、节点字段追加重复）留待 item 324 收尾后或下月分层处理。
- `Loging` 的脱敏与 `RedactSecrets`：`Loging` 只对 `-p` 脱敏，`RedactSecrets` 还处理 `--password=` 和“匹配:”行；合并会改变日志内容，非严格等价，保持原样并记录。
- `NetworkCopy.IsRemote` / `WatchIsNetworkPath` / `PasswordVault.IsNetworkPath`：三处网络路径判断对 `//`、`\\?\`、相对路径/映射盘回退的处理有细微差异，未合并。
- `DictionaryEncoding` / `ReadTextFileAuto` / `IniText.LoadOnce`：三处编码检测的 BOM/UTF-16 启发式和回退策略不同，未合并。
- `SizeText` 与 `FormatSize`：小数位和单位不同（`SizeText` 保留 1 位，`FormatSize` 2 位），各自用于不同界面/日志文本，保留。
- `WatchStatusText` / `WatchStatusTextEnglish`：结构相似但文案不同且含本地化细节，只移动了错位注释，未抽公共结构。
- `IniCreate` 首次建文件默认值、`EnsureIniCoreDefaults` 与 `ini.map` 默认值仍有重复：新建/迁移/补齐行为不同，需要配合设置 schema 一起重构，本轮未扩大改动面。
- `ui/` 其他共享代码（只扫描未改）：
  - `ui/WatchLogStore.cs` 的旧日志解析与 AHK `WatchParseLegacyLog` 规则对应但分属两个进程/语言，留给下月统一格式定义；
  - C# UI 存在 `ToolWindows.cs` / `WatchLogView.cs` 的 `ApplyFilter`、`Card`、`ToolButton` 类似辅助，`SettingsBackdrop.cs` / `SettingsNavigation.cs` 的 `CaptionButton` 类似辅助，`SettingsPathCheck.cs` 大量相似的无效路径返回分支；均为界面代码，改动需补 UI 回归，本轮不动。
- 未改 `ArchiveDetect.ahk` / `EmbeddedArchive.ahk` / `ProbeCache.ahk` 内部（重复的文件开关块、7-Zip/UnRAR 输出版式解析等），仅在主程序侧改为复用 `ArchiveDetect` 已有静态 helper。

## 给下月分层准备的遗留问题清单（按优先级）

- **P0 拆分 `SmartZip` 大类**：`SmartZip.ahk` 仍约 8.3k 行，`class SmartZip` 同时承担 CLI 参数解析、配置读取/迁移、解压编排、密码探测、任务日志/时间轴、输出整理、下载监视（顶层 `Watch*` + `WatchService` 约 1.7k 行）与 JSON 报告。建议先按边界拆出：设置/配置层、解压服务（含密码探测与回退引擎）、任务存储（log/timeline/result）、监视服务（状态/事件/记录）、报告写出层，`SmartZip.ahk` 只留入口和装配。
- **P0 设置 schema 单一真源**：默认值/迁移目前分散在 `ini.map`、`IniCreate` 新建段、`IniCreate` 迁移段、`EnsureIniCoreDefaults`、`LoadUnzipSettings`、`ui/SettingsWindow.cs` 字段列表、`ui/Localization*.tsv`。建议用一份 schema（键、默认值、分区、迁移版本、是否隐藏）生成/驱动这些位置，并补“新建 ini / 旧 ini 迁移 / 核心默认补齐”三类快照测试，避免默认值漂移。
- **P1 下载监视收敛为独立模块**：把顶层 `Watch*` 路径/记录/状态 helper 与 `WatchService` 收进独立 `class WatchStore`/`WatchRunner`，去掉对全局 `ini`/`SmartZip` 的直接依赖（通过参数/回调注入），并统一 C# `WatchLogStore.cs` 的旧日志解析规则。
- **P1 密码库与密码库元数据统一模型**：内部 INI、外部明文、加密块（`PasswordVault.ahk`）目前有三套解析/写回入口；建议收敛为 `PasswordLibrary` 模型 + 单个原子写回函数，明确 `lastPass`/分类/使用次数的持久化边界。
- **P1 错误分类/输出解析统一**：`ClassifyEmbeddedFailure`、`DescribePasswordProbe`、`ArchiveInfo`、`AnalyzeTestOutput` 各自解析 7-Zip/WinRAR/UnRAR/bsdtar 文本；建议抽后端输出解析器并统一失败原因枚举/本地化 key；同步核对 `Loging` 与 `RedactSecrets` 的脱敏差异（当前有行为不一致风险）。
- **P2 路径/编码 helper 归位**：`TrimPathText`/`RelativePath`/`WatchNormalizePath`/`GetFullPathText`、三种编码检测、三种网络路径判断各自语义不同但命名相近，下月统一分层时给出明确命名与单测，避免误合并。
- **P2 UI 桥接与生成物**：`ui/SettingsPanel.ahk` ↔ C# `SettingsWindow.cs` 的消息协议、`Localization*.tsv` → `LocalizationStrings.ahk`/`Localization.cs` 的生成链路建议显式化并补校验脚本；C# 内重复的小控件/过滤辅助可随 UI 层一起收敛。
- **P2 预览模块（item 324 完成后）**：`ui/ArchivePreview.ahk` 仍 4.3k 行，含缓存格式、ZIP 尾部解析、进程控制、探测状态机；建议先抽出纯函数 helper 与缓存读写层，再进入主程序分层。

## 构建与测试证据

（见下节，测试运行后补充）

## 部署状态

未部署。未改动 `F:\系统软件\SmartZip`，等待协调者与 item 324 的发布统一安排。
