# SmartZip 主程序「保守收敛 + 按页面/职责初步分区」记录（2026-12-25）

## 基线、范围与约束

- 最终基线：`origin/main` = `fed7b08`（4.15.4 / build 119，b0cbac3/fed7b08 已含 item 324 的 7z/RAR5 预览修复）。工作分支 `HeathCHEN/cleanup-conservative` 已 rebase 到该基线。
- 目标：
  1. 保守去重、抽小 helper、清理确定零调用的死代码和错位注释，行为等价；
  2. 按界面 tab/页面入口大致分区分文件，公共核心按职责拆成独立模块文件，UI/入口只依赖公共模块；
  3. 不改变功能、默认值、界面文案、日志/通知格式、配置键、CLI 行为、压缩/解压逻辑；不新增 AI API；不部署。
- 并行避让：`ui/ArchivePreview.ahk` 由 item 324/326 的 worker 维护，本次整文件未改；`Contextmenu.ahk`、`Update.ps1`、`packaging/` 也未改。未修改 `F:\系统软件\SmartZip`。
- 版本号保持基线 `4.15.4` / build 119（未自行升版本，避免与 item 324/326 发布冲突；合并/发布前由协调者统一处理）。
- 共两个提交：
  - `b467815`：第一阶段保守去重、死代码清理、`IniCreate` 默认值迁移表驱动（见下）。
  - 第二阶段：按页面/职责拆分文件（模块/class 内 #Include 纯移动 + TaskLog/Notify 独立化），列于本文件后续章节。

## 第一阶段：保守去重与死代码清理（提交 b467815）

1. **JSON 字符串转义重复**：`SmartZip.JsonString` 与顶层 `CliJsonString` 逐字符相同 → 抽出 `modules/Util.ahk` 的 `JsonEscape(value)`，两处方法只做委托。
2. **命名互斥量 + Critical 重复**：`WithConfigFileLock` 与 `SmartZip.WithTaskLogLock` 的 CreateMutexW/Critical/Wait/Release 模板 → `modules/Util.ahk` 的 `WithNamedMutex(mutexName, timeoutMs, timeoutMessage, action)`；保留原互斥量名（`Local\SmartZip.Config.` / `Local\SmartZip.Tasks.`）、原超时（15000/3000ms）与原错误文案。
3. **自身命令行前缀重复**：`StartTask`、`WatchRunCommand`、`WatchService.LaunchSettings`、`PasswordVault.ProbeNetwork`、`SettingsPanel.Close` 的 `A_IsCompiled ? ...` → `Util.SelfExecutableCommand()`；引号/空格完全一致。
4. **与 `ArchiveDetect` 重复的小工具**：`SmartZip.HasFileName` / `WatchService.HasName`（与 `ArchiveDetect.HasName` 相同）、`JoinFileNames` ↔ `JoinNames`、`BaseName` ↔ `FileName`、`ArchiveSetSize` ↔ `SetSize`、`IsArchiveFile` ↔ `ArchiveDetect.IsArchiveFile`；删除重复实现并委托 `ArchiveDetect`。
5. **时间倒序插入排序重复**：`PreviewCacheTrim` 与 `CleanOldBackups` 相同循环 → `Util.SortByTimeDesc(arr)`。
6. **`IniCreate` 老配置默认值迁移重复分支**：原约 100 行逐项 `if ini.Read(...) = "" ini.setWrite(...)` → 按原顺序分组循环，默认值统一取 `ini.map` 已有默认表；`language` 校验、`watchDir` 单目录→多目录迁移、菜单中文默认、`mojibakeExe` 特殊处理保持原样。首次新建文件段未改。
7. **密码库 INI 节过滤重复**：`WriteExternalPasswordMetadata` 与 `WritePasswordLibrary` 相同的去 `password*` 节/保留 `[temp]` lastPass 循环 → `modules/PasswordLibrary.ahk` 的 `StripPasswordSections(original, lastPass, writeLastPass)`；调用方传 `true` / `!mode`，保留加密模式不写明文 lastPass 的差异。
8. **原子写结果/状态重复**：
   - `WriteCommandReport`、`WriteJsonResultFile`、`CliInfo --result` 三处相同临时文件+FileMove(0)+错误输出/清理 → `WriteResultFileAtomic(path, text, errorLabel)`（保留“任务结果”/“结果文件”文案、UTF-8-RAW、不覆盖已存在文件、返回码 0/3）。
   - `WatchWriteTextAtomic`、`WatchWriteStateAtomic`、`WatchService.WriteModeFile`、`RecordTaskResult` 预览缓存写入的临时文件+FileMove(1) 模板 → `WriteTextAtomic(path, text, encoding)`；保留各自 UTF-8 / UTF-8-RAW 编码。
9. **监视状态清理/溢出判断重复**：`FlushNotifyEvents` 三处溢出根判断 → `WatchService.InAnyRoot`；`ApplyNotifyPaths` removed/arrived 与 `RecoverInProgressFile` 的清标记循环 → `WatchService.ForgetPathState(key, includeOutputs)`（保留 arrived 不清 output 的差异）。
10. **其他小重复/整理**：
    - `WatchService.MarkDone/MarkDeleteFailed/Mark` 合并为 `Mark(item, status, outputs := "")`（无 outputs 不登记产物根）；`PromptExtract/PromptLater` 共用 `TakePrompt()`。
    - 幂等的 PowerShell 路径选择合并为 `Util.PowerShellExe()`。
    - `WatchInterval/WatchStable` 的 3..3600 秒钳制 → `WatchState.ClampWatchSeconds`。
    - `WatchIsInProgressPath/WatchStripInProgressSuffix` 改用已有 `WatchInProgressSuffix()`，不再硬编码 `".解压中"`。
    - `LoadUnzipSettings`/`CopyCommand` 的 `ini.<key> = "" ? default : Integer(ini.<key>)` 11 处 → `IniStore.IniIntDefault(key, default)`。
    - 把错放在 `WatchStatusTextEnglish` 上方的 `WatchSilent` 注释移回 `WatchSilent()` 前。
11. **清理零调用死代码**：`UnzipParallel`（149 行）、`RunWorker`、`ReadWorkerResult`、`WaitForDirStable`、`CollectArchiveOutputs`、`MarkArchiveSourcesSkipped`，约 312 行；`--sz-worker` / `WriteResult` / `worker` 分支保留（内部参数文档仍列出）。

## 第二阶段：按页面/职责分区与公共模块（本轮新增）

### 文件结构与依赖方向

```
SmartZip.ahk                入口：版本、组装 #Include、启动流程（vault probe / --watch / info / Setting / CLI）
├─ modules/                 共享核心模块（不依赖具体 tab/SettingsPanel/ArchivePreview/Contextmenu）
│  ├─ Util.ahk              路径/文本/编码读取/JSON/命令行/互斥量等纯工具
│  ├─ ArchiveSupport.ahk    内置扩展名、分卷编号/排序、ArchiveVolumes 兼容入口、7z 版本
│  ├─ AppMaintenance.ahk    旧备份/临时目录清理、更新锁
│  ├─ IniStore.ahk          IniText / ini / 默认值与迁移 / 配置锁（配置层）
│  ├─ FileIo.ahk            文本编码读取、原子替换与结果 JSON 写入
│  ├─ PasswordLibrary.ahk   密码库解析/修复/内外库读写/元数据（依赖 PasswordVault）
│  ├─ PreviewCache.ahk      预览缓存指纹/路径/清理
│  ├─ TaskLog.ahk           任务日志/时间轴格式化、详情与解析（独立静态类）
│  ├─ Notify.ahk            消息框级联 + 结果/检查/跳过/分卷摘要弹窗（共享通知）
│  ├─ WatchState.ahk        监视路径/记录/状态/目录列表/进程控制/状态文本
│  ├─ WatchService.ahk      下载监视状态机（实时/轮询、候选、解压调用、托盘/提示）
│  └─ Cli.ahk               无头 info 命令入口与 JSON
├─ 既有独立核心模块：ArchiveDetect.ahk（检测/分卷/列表/校验/空间预检）、
│  EmbeddedArchive.ahk（内嵌扫描/切片）、PasswordVault.ahk（保护/加密/会话）、
│  ProbeCache.ahk（字典续跑缓存）、NetworkCopy.ahk（网络复制）
├─ src/SmartZip/            SmartZip 实例方法按流程/页面入口分区（class SmartZip 内 #Include 展开）
│  ├─ EntryAndCli.ahk       启动初始化/CLI 解析/Exec/plan/list/detect/报告/并行调度
│  ├─ Common.ahk            失败/跳过/输出/阶段记录/路径引用小工具
│  ├─ SettingsRuntime.ahk   LoadUnzipSettings、预览最小密码库初始化
│  ├─ PasswordRuntime.ahk   任务密码候选/解锁/排序/保存/浏览器/口令提示
│  ├─ FallbackEngines.ahk   并发试密码、字典读取、WinRAR/UnRAR/bsdtar 回退
│  ├─ Extraction.ahk        文件处理：解压/嵌套/分卷归一/内嵌切片/输出移动布局规则
│  ├─ ArchiveCheck.ahk      「检查压缩包」t：完整性/分卷校验与进度
│  ├─ Mojibake.ahk          文件名乱码检测/修复计划/重命名
│  ├─ Copy.ahk              「复制结果」：复制编排/本地与网络复制/取消回滚/进度 UI
│  ├─ CompressOpen.ahk      「压缩设置」流程：CreateZip/CompressionArguments/o 打开
│  ├─ ProgressRun.ahk       主进度窗(Gui)/Run7z/子进程 Job/7-Zip 输出解析/回收站
│  ├─ Update.ahk            「主页/关于」更新检查与安装
│  ├─ Tasks.ahk             「任务列表/任务与调试」：任务记录/时间轴状态机/暂停/取消/日志写入 + TaskLog 薄包装
│  └─ NotifyWrappers.ahk    Notify 模块的兼容薄包装
├─ ui/
│  ├─ SettingsPanel.ahk     设置窗口 AHK 桥接入口（class SettingsPanel 壳）
│  ├─ settings/             按设置页/职责拆分的后端
│  │  ├─ Connection.ahk     Setting() 入口 + SmartZipWindowConnection 管道通信
│  │  ├─ CoreShell.ahk      __New/Poll/Dispatch/Load/Close
│  │  ├─ HomeAndGeneral.ahk 主页/常规/复制结果/规则/自定义通用保存、导入导出配置、更新/回滚、菜单名
│  │  ├─ PasswordLibrary.ahk 密码库页：解锁/保护/增删改/分类/导入导出/字典导入
│  │  ├─ Watch.ahk          下载监视页：应用设置/清状态/重启 watcher/状态刷新
│  │  ├─ ShellMenu.ahk      关联/自定义页：右键菜单/发送到/经典菜单/快捷方式注册
│  │  └─ TasksAndTools.ahk  任务列表/任务与调试/缓存页：日志与时间轴数据、任务操作、打开/清理缓存
│  ├─ ArchivePreview.ahk    解压前预览窗口（item 324/326 维护中，本次不动）
│  ├─ PopupStyle.ahk / Localization.ahk / LocalizationStrings.ahk 共享 UI 样式与本地化
│  └─ *.cs                  WPF 设置窗口（已按页面/功能拆分为部分类文件，见下表）
└─ Contextmenu.ahk          右键菜单入口（独立编译，未动）
```

依赖方向：`入口/UI 文件（SmartZip.ahk、src/SmartZip、ui/SettingsPanel、ui/settings、Contextmenu、C# 页面） → 共享核心模块（modules/* 与既有独立核心模块） → Util/ArchiveSupport`。公共核心模块不引用 `SettingsPanel`/`ArchivePreview`/`Contextmenu`；目前 `modules/WatchService.ahk` 仍在解压时实例化 `SmartZip(sevenZipDir)` 复用现有完整解压流水线（这是下一阶段抽 `ArchiveExtract` 服务时要解开的唯一反向依赖），其余核心模块均为纯函数/独立类，可脱离窗口调用。

### 实际 tab / 页面入口 ↔ 代码文件对应表

| 实际 tab / 入口 | 前端/窗口文件 | AHK 后端/流程文件 | 公共核心模块 |
|---|---|---|---|
| 主页（选择/拖入文件、快速访问、常用设置、导入导出配置、检查更新） | `ui/SettingsNavigation.cs`（BuildHome）、`ui/SettingsWindow.cs`（BuildPages 内联） | `ui/settings/HomeAndGeneral.ahk`、`src/SmartZip/EntryAndCli.ahk`、`src/SmartZip/Update.ahk`、`ui/settings/CoreShell.ahk`(Load) | `IniStore`、`AppMaintenance`、`Util`、`Notify` |
| 常规 | `ui/SettingsLocalization.cs`、`ui/SettingsWindow.cs`(BuildPages: 常规) | `ui/settings/HomeAndGeneral.ahk`(Save)、`src/SmartZip/SettingsRuntime.ahk` | `IniStore`、`Util`、`ArchiveSupport` |
| 复制结果 | `ui/SettingsWindow.cs`(BuildPages: 复制结果) | `ui/settings/HomeAndGeneral.ahk`、`src/SmartZip/Copy.ahk` | `NetworkCopy`、`IniStore`、`TaskLog` |
| 密码库 | `ui/SettingsPasswordLibrary.cs`、`ui/SettingsWindow.cs`(BuildPages: 密码库) | `ui/settings/PasswordLibrary.ahk`、`src/SmartZip/PasswordRuntime.ahk`、`src/SmartZip/FallbackEngines.ahk` | `PasswordLibrary`、`PasswordVault`、`ProbeCache`、`IniStore`、`FileIo` |
| 排除与重命名 | `ui/SettingsRuleLists.cs`、`ui/SettingsWindow.cs`(BuildPages: 排除与重命名) | `ui/settings/HomeAndGeneral.ahk`(SaveRuleSection)、`src/SmartZip/Extraction.ahk`(ExcludeArguments/RenameOutputName/FindExtensionRename) | `IniStore`、`Util` |
| 备用工具 | `ui/SettingsWindow.cs`(BuildPages: 备用工具) | `src/SmartZip/FallbackEngines.ahk`、`src/SmartZip/Extraction.ahk`(FindWinRAR/MojibakeExePath)、`src/SmartZip/Mojibake.ahk` | `EmbeddedArchive`、`ArchiveDetect`、`FileIo` |
| 压缩设置 | `ui/SettingsWindow.cs`(BuildPages: 压缩设置) | `src/SmartZip/CompressOpen.ahk`、`ui/settings/HomeAndGeneral.ahk`(Save) | `IniStore`、`ArchiveSupport`、`Util` |
| 缓存结构 | `ui/SettingsWindow.cs`(BuildPages: 缓存结构) | `ui/settings/TasksAndTools.ahk`(OpenCache/ClearCache) | `PreviewCache`、`IniStore` |
| 任务与调试 | `ui/SettingsWindow.cs`(BuildPages: 任务与调试 + BuildTasks) | `ui/settings/TasksAndTools.ahk`、`ui/settings/HomeAndGeneral.ahk`(Save)、`src/SmartZip/Tasks.ahk`、`src/SmartZip/ProgressRun.ahk` | `TaskLog`、`IniStore`、`FileIo` |
| 下载监视 | `ui/SettingsWatchFolders.cs`、`ui/WatchLogView.cs`、`ui/WatchLogStore.cs`、`ui/SettingsWindow.cs`(BuildPages: 下载监视) | `ui/settings/Watch.ahk`、`src/SmartZip/EntryAndCli.ahk`(--watch 入口) | `WatchState`、`WatchService`、`ArchiveDetect`、`PasswordVault`、`FileIo`、`PopupStyle`、`Localization` |
| 任务列表 | `ui/TaskTimelineView.cs`、`ui/ToolWindows.cs` | `ui/settings/TasksAndTools.ahk`(RenderLog/SendTimeline/Batch*/HandleTaskAction)、`src/SmartZip/Tasks.ahk` | `TaskLog`、`IniStore`、`FileIo` |
| 命令行参考 | `ui/SettingsWindow.cs`(BuildCommandPage)、`ui/` 本地化 | `modules/Cli.ahk`(info)、`src/SmartZip/EntryAndCli.ahk`、`src/SmartZip/ArchiveCheck.ahk`、`src/SmartZip/CompressOpen.ahk`、`src/SmartZip/Copy.ahk`、`src/SmartZip/Extraction.ahk` | `ArchiveDetect`、`EmbeddedArchive`、`PasswordLibrary`、`FileIo`、`TaskLog` |
| 关联（右键菜单/发送到/经典菜单） | `ui/SettingsWindow.cs`(BuildPages: 关联)、`ui/PopupStyle.ahk` | `ui/settings/ShellMenu.ahk`、`Contextmenu.ahk`（独立右键入口） | `Util`、`IniStore` |
| 自定义（图标/菜单名称/参数） | `ui/SettingsWindow.cs`(BuildPages: 自定义) | `ui/settings/ShellMenu.ahk`、`ui/settings/HomeAndGeneral.ahk`(Save) | `IniStore`、`AppMaintenance` |
| 新增内容 | `ui/SettingsReleaseNotes.cs`、`ui/Localization.cs` | `ui/settings/HomeAndGeneral.ahk`(version/update) | `AppMaintenance`、`Update.ps1` |
| 关于 | `ui/SettingsWindow.cs`(BuildPages: 关于/AboutIconButton) | `ui/settings/HomeAndGeneral.ahk`(更新/回滚)、`src/SmartZip/Update.ahk` | `AppMaintenance`、`PasswordVault`(状态) |
| 解压前预览窗口 | `ui/ArchivePreview.ahk`（item 324/326 维护中） | `src/SmartZip/EntryAndCli.ahk`(preview)、`src/SmartZip/SettingsRuntime.ahk`(PreparePreviewPasswordLibrary) | `PreviewCache`、`ArchiveDetect`、`EmbeddedArchive`、`PasswordLibrary`、`PasswordVault` |
| 主流程弹窗（进度/密码提示/复制进度/检查进度/结果通知） | `ui/PopupStyle.ahk`、`src/SmartZip/ProgressRun.ahk`、`src/SmartZip/Copy.ahk`、`src/SmartZip/ArchiveCheck.ahk` | `modules/Notify.ahk` + `src/SmartZip/NotifyWrappers.ahk` | `TaskLog`、`Localization`、`PopupStyle` |
| 右键菜单入口 | `Contextmenu.ahk`（独立编译） | 传参启动 `SmartZip.ahk` 入口 → `src/SmartZip/EntryAndCli.ahk` | `Util`、`IniStore` |
| CLI / AI Agent 入口 | —（命令行） | `SmartZip.ahk` 启动分支（`--sz-vault-probe`/`--watch`/`info`/`Setting`/`zip.Init(A_Args).Exec()`）、`src/SmartZip/EntryAndCli.ahk`(Init/ParseCommandOptions/Exec/plan/list/detect/report)、`ArchiveCheck`(t)、`CompressOpen`(a/o)、`Copy`(copy)、`Extraction`(x/xhere/xto) | `Cli`、`ArchiveDetect`、`EmbeddedArchive`、`PasswordLibrary`、`FileIo` |
| 后台下载监视进程 | `modules/WatchService.ahk` 起始 `WatchService.Run()` | `modules/WatchState.ahk` + `src/SmartZip/Extraction.ahk` 解压流水线（经 `SmartZip` 实例） | `ArchiveDetect`、`EmbeddedArchive`、`PasswordVault`、`ProbeCache` |

> C# WPF 设置窗口现有文件本来就是按页面/功能拆的：`SettingsNavigation.cs`（主页/导航/标题栏）、`SettingsLocalization.cs`（语言）、`SettingsPasswordLibrary.cs`（密码库）、`SettingsRuleLists.cs`（规则列表控件）、`SettingsWatchFolders.cs`（监视文件夹）、`TaskTimelineView.cs`（任务时间轴）、`WatchLogView.cs`/`WatchLogStore.cs`（监视记录）、`ToolWindows.cs`（预览/工具窗）、`SettingsPathCheck.cs`（路径校验）。常规/复制结果/排除与重命名/备用工具/压缩设置/缓存结构/任务与调试/下载监视/关联/自定义/关于的声明式布局仍集中在 `SettingsWindow.BuildPages`；这部分本轮未动（避免纯 UI 大改引入回归），列为下月 UI 分层项。

### 已具备的独立调用入口与暴露为稳定 API/子命令还差什么

| 模块 | 现有可独立调用入口（UI/CLI 已共用） | 还差什么才能暴露为稳定 API/子命令 |
|---|---|---|
| `ArchiveDetect` | `Volumes`、`InspectSplit`、`MagicFormat`、`ReadListing`、`EncodingSummary`、`NestedSummary`、`PrepareVerify`/`TestIntegrity`/`ApplyVerifyInfo`、`SpaceSummary`、`Detect`、`BuildVolumeGroups` | 已有 detect/list/plan/t 的 JSON 契约；需固定参数对象/返回 schema、错误码与文档（目前部分返回本地化 reason 字符串） |
| `EmbeddedArchive` | `Probe(path, cancel, progress)`、`NativeAtZero`、`NativeMagic`、`Slice`、`Rar5HeaderEncrypted` | 独立文件仍在根目录且被 `tools/test-embedded.ahk` 引用；需固定回调/内存上限语义与错误分类文档 |
| `ProbeCache` | `Open/Add/Has/Flush/Delete`、`Hash64`、`ArchiveKey` | 可独立测试；需注入数据目录与容量策略（目前读 `LOCALAPPDATA`）并定义缓存失效契约 |
| `PasswordVault` | `Parse/Seal/Open/Unlock/Derive/Matches/Read/SourceSnapshot/WithSessionUnlock` | 需把加密/会话/弹窗解锁策略拆分，避免 API 路径触发 UI；错误类型结构化 |
| `modules/PasswordLibrary.ahk` | `ReadPasswordSection/File`、`ParsePasswordLines/Library`、`WritePasswordLibrary`、`SetVaultLocation`、`RepairPasswordDatabase`、外部元数据读写 | 需显式注入配置路径（当前依赖全局 `ini` 单例）、返回结构化错误/结果、补充并发写契约 |
| `modules/IniStore.ahk` | `IniText.*`、`ini.Read/Write/Delete/ReadLoop`、`IniCreate`、`EnsureIniCoreDefaults`、`IniIntDefault` | 需把迁移逻辑与新文件默认分离、配置对象显式化（去全局单例），生成 schema 文档 |
| `modules/WatchState.ahk` | `WatchDirs/AddDir`、`WatchLoadState/SaveState`、`WatchPruneState`、`WatchStatusText`、`StartWatcher/StopWatcher`、记录读写等 | 需注入配置/数据目录；状态/记录格式已有稳定结构，可直接包装成 watch 子命令；需固定状态枚举 |
| `modules/WatchService.ahk` | `WatchService.Run/Tick/Candidate/Process/Extract` 等静态状态机入口 | 目前直接 `SmartZip(...)` 实例化解压流程并读写全局 `ini`/托盘/提示窗；抽 `ArchiveExtract` 接口并做配置注入后可成后台服务 API |
| `modules/TaskLog.ahk` | 静态 `Parse`、`ToText`、`Detail`、`Timeline`、`Total`、`FormatSize/Duration/StageStatusText/Action/IsTaskPath/CanRetryTask/CanControlTask` | 最接近可直接复用；需固定时间轴 tick/ms 单位、JSON 输出，并将 `Detail` 中的密码脱敏规则显式化 |
| `modules/Notify.ahk` | `MsgBox`、`ShowResultNotify`、`ShowCheckNotify`、`ShowFailures`、`ShowSkipsOnly`、`ShowVolumeNotices` | 属 UI 弹窗模块，不建议直接作为 API；API 模式应改为返回结构化摘要/回调 |
| `modules/FileIo.ahk` / `Util.ahk` | `ReadTextFileAuto`、`ReplaceTextFile`、`WriteTextAtomic`、`WriteResultFileAtomic`、path/JSON/quote/command helpers | 需明确编码探测/原子替换/静默失败语义；可作为内部公共库稳定 |
| `modules/PreviewCache.ahk` | `PreviewFileHash`、`PreviewCacheFile/Dir`、`PreviewCacheTrim/Clear` | 需注入配置/目录；`CacheEncode/Decode` 在 Util 中可复用 |
| `modules/Cli.ahk` | `CliInfo(argsArr)`（`info` 子命令） | 已是 CLI 入口；补 JSON schema 版本与字段稳定性说明即可 |
| `src/SmartZip/*.ahk`（`SmartZip` 实例方法） | UI 与 CLI 已共用同一套方法：`Unzip`/`CreateZip`/`CopyOutputs`/`CheckArchives`/`OpenZip`/`Exec`/`ListArchives`/`DetectArchives`/`WriteCommandReport` 等 | 仍与实例状态（任务日志、全局 `ini`、弹窗/进度窗、密码提示）耦合；下一步需拆成 `ArchiveExtractService`、`ArchiveCompressService`、`CopyService`、`CheckService`、`UpdateService` 并注入日志/通知/配置，才能暴露稳定 API/子命令 |
| `Contextmenu.ahk` | 独立 exe（命令行传参调用主程序） | 入口无需 API；保持参数兼容即可 |

## 故意没动及原因

- `ui/ArchivePreview.ahk`：item 324/326 正在修改并发布，整文件未动；内部重复的缓存读写结构、进程启动模板、节点字段追加等留待后续或下月分层。
- `Loging` 脱敏 vs `RedactSecrets`：两者脱敏范围不同（`Loging` 只处理 `-p`，`RedactSecrets` 还处理 `--password=`/“匹配:”），合并非等价，保留并记录。
- 网络路径判断三处（`NetworkCopy.IsRemote` / `WatchState.WatchIsNetworkPath` / `PasswordVault.IsNetworkPath`）、编码检测三处（`DictionaryEncoding` / `ReadTextFileAuto` / `IniText.LoadOnce`）、`SizeText` vs `FormatSize`：存在细微行为差异或不同输出精度，未合并。
- `WatchStatusText` / `WatchStatusTextEnglish`：结构类似但文案/本地化细节点不同，未抽公共结构。
- `IniCreate` 首次建文件默认值、`EnsureIniCoreDefaults` 与 `ini.map` 仍有重复：新建/迁移/补齐行为不同，应配合设置 schema 一起重构。
- `modules/WatchService.ahk` 中仍有提示窗/托盘 UI 代码（WatchService.ShowPrompt/Notify/SetupTray 等）和 `SmartZip(...)` 解压调用；为了保持行为等价未拆 UI/服务两层，已列下月 P1。
- C# 设置页声明式布局仍集中在 `SettingsWindow.BuildPages`/`BuildTasks`/`BuildCommandPage`；本轮只做 AHK 侧页面后端和公共模块拆分，未改 C#，避免扩大 UI 回归面。
- 模块内部剩余重复：`EmbeddedArchive` 多处相同的文件开关/结构确认模板，`ArchiveDetect` 与 `WatchService` 对 7-Zip/UnRAR 输出文本的解析仍有各自版本，`ui/WatchLogStore.cs` 旧日志解析与 AHK `WatchParseLegacyLog` 对应但跨语言；均列入遗留清单。
- 首次 `ui/SettingsPanel.ahk` 拆分后 `SettingsPanel` 方法仍通过 `#Include` 属于同一个 class；这是 AHK 项目低风险文件拆分方式，逻辑边界已按 tab/功能分开，真正独立类/服务化留在下月分层。

## 给下月分层准备的遗留问题清单（按优先级）

- **P0 抽离解压/密码/压缩/检查/复制服务**：`SmartZip` 实例方法目前混合流程、日志、通知、UI 进度、全局 `ini`。优先将 `Extraction.ahk`（含嵌套/回退引擎/并发试密码）、`CompressOpen.ahk`、`ArchiveCheck.ahk`、`Copy.ahk`、`PasswordRuntime.ahk` 抽为可注入配置/日志/通知器的服务类；UI 与 CLI 只调用服务入口。这是让 `WatchService` 不再反向依赖 `SmartZip`、以及暴露稳定 API 的关键。
- **P0 设置 schema 单一真源**：`ini.map`、`IniCreate` 新建段、`IniCreate` 迁移段、`EnsureIniCoreDefaults`、`LoadUnzipSettings`、`ui/SettingsWindow.cs`、`ui/Localization*.tsv` 仍是默认值/字段的多处来源；建议一份 schema 生成/驱动并补新包/旧配置/核心默认三种快照测试。
- **P1 配置/路径注入去全局化**：`ini` 单例在入口 `Init`，公共模块（PasswordLibrary/WatchState/PreviewCache/FileIo）直接读写；需要 `Config` 对象/路径参数注入，提供 CLI `--config=` 和 API 调用路径。
- **P1 密码库统一模型与错误模型**：`PasswordLibrary` + `PasswordVault` + 外部明文/加密块/任务 sealed 密码仍在多处转换；建议统一 `PasswordLibrary` 模型、结构化错误与原子写契约，同时消除 `ReplaceTextFile` 对 `PasswordVault.InvalidateSnapshot()` 的反向调用（当前 FileIo → PasswordVault 的依赖）。
- **P1 监视服务分层**：`WatchService` 拆成 `WatchScanner`/`WatchRunner`（状态机）与 `WatchPromptUI`（托盘/提示/系统通知），移除对 `SmartZip`、`PopupStyle` 的直接耦合；统一 `WatchLogStore.cs` 与 `WatchParseLegacyLog` 的旧日志解析规则。
- **P1 错误分类/输出解析统一**：`ClassifyEmbeddedFailure`、`DescribePasswordProbe`、`ArchiveInfo`、`AnalyzeTestOutput` 各自解析 7-Zip/WinRAR/UnRAR/bsdtar 输出；抽后端解析器与失败原因枚举，同时核对 `Loging`/`RedactSecrets` 脱敏差异。
- **P2 C# 设置页 UI 页码化**：把 `SettingsWindow.BuildPages` 内联的常规/复制结果/规则/备用工具/压缩/缓存/任务/下载监视/关联/自定义/关于分成按页 partial 文件，并把页面事件到 AHK 的消息常量集中；AHK 侧已按 tab 拆好，可一一对应。
- **P2 预览模块（item 326 收尾后）**：`ui/ArchivePreview.ahk` 仍 4.3k 行；抽出纯目录解析/缓存读写/进程控制 helper，再接入 `ArchiveExtract` 服务；避免与活跃分支冲突。
- **P2 剩余核心内重复**：`EmbeddedArchive` 文件开关/结构确认模板、`ArchiveDetect` 与 `WatchService` 的 7-Zip 文本解析、`Util`/`FileIo` 往返依赖整理、`ArchiveVolumes` 等兼容包装清理（确认无外部脚本后）。

## 构建与测试证据

- 基线核对：`git fetch origin` 后 `origin/main` = `fed7b08`（4.15.4 / build 119），本分支已 rebase 到该提交；工作区在 `HeathCHEN/cleanup-conservative`。未部署。
- 构建（未部署）：`pwsh -NoProfile -File .\build.ps1 -NoDeploy`
  - 结果：`Successfully compiled as ... build\SmartZip.exe`、`Contextmenu.exe`；`Releases\SmartZip_4.15.4`，版本 `4.15.4 (build 119)`，发布包 zip SHA256 `8E88EDF670006FFF0ED08FE757E839C2E4F494FFD4E6EF3813A3B7F14219F4B7`（测试所用 `SmartZip.exe` 与最终重建哈希同为 `BAB2D51E67E0134C7399CEEE2D505A50544BBD70F6E6A76FA25F86794D83D1C9`）。日志：`evidence/cleanup-conservative/build.log`。
- Win11 测试机 `SmartZipTest11`（隔离目录 `C:\SmartZipCleanupTest`、合成 ini/夹具/合成密码，未接触真实数据；测试通过 PowerShell Direct + `tester` 交互计划任务运行）：
  - 全量无头 `tools/selftest.ps1 -Package C:\SmartZipCleanupTest\pkg -Keep`：**TOTAL=209 PASS=196 FAIL=0 SKIP=13**，退出码 0。日志：`evidence/cleanup-conservative/final-selftest.log`（13 SKIP 均为静默模式/测试机缺少 WinRAR/Python 的既有跳过项：C27/C28/C29/C50/N42/UI_suite、N06-N08、N34-N37、empty_folder_rar）。覆盖 zip/7z/tar/gz/bz2/xz/cab、密码库与 AES/RAR 加密、嵌套、改名/排除规则、分卷、损坏包、bsdtar 兜底、复制/并行、压缩、任务记录、下载监视（多目录/事件/记录/密码/Shell 通知/嵌套缺卷）、外部密码库、解压空间预检、ProbeCache 单测、vault-priority、watch-path-trim、empty-archive、item233/234 修复等。
  - 全量界面 `tools/selftest-ui.ps1 -Package C:\SmartZipCleanupTest\pkg -Workspace ...\out\ui-ws -ScreenshotDir ...\out\ui-shots`：**26/26 PASS**，退出码 0。日志：`evidence/cleanup-conservative/final-selftest-ui.log`。覆盖设置控件/密码导出、密码库保护/重解锁/配置导入导出、任务密码提示与结果、独立解锁、预览切换展开/单文件/分页/加密缓存、代码页、CLI copy/compress/report、关闭密码库保护、更新说明、默认右键菜单、字典设置、路径状态、内置识别开关、监视多目录/路径空白、监视记录定位、外观模式/自动边界、任务密码显示、时间轴布局、UNC 路径、相对路径、关于页图标按钮。
    - 环境说明：VM 里残留的 Windows `新通知`（`ShellExperienceHost` 通知窗）会抢占前台，导致 `SetForegroundWindow` 未被允许，基线包与整理包都会在依赖前台焦点的 U01/U02/U03/U04/U05/U09 失败；在测试舞台开始时关闭该通知窗后，基线与整理包 U01 均通过，随后全量 UI 26/26 全部通过。属于测试机通知环境问题，不是产品回归；不要据此误判。
  - 解压前预览 `tools/test-preview-auto.ps1 -Root C:\SmartZipCleanupTest ...`（item 324 修复后的最新版脚本，含大 ZipCrypto/7z/RAR5 vault-hit、超预算提示、嵌套收敛、内层手动密码等）：**21/21 ok=True**，退出码 0。日志/摘要：`evidence/cleanup-conservative/final-preview-auto.log`、`final-preview-summary.tsv`。
  - A/B 行为对比（同一 `origin/main` 基线临时编译 `SmartZip.baseline.exe` vs 整理后 `SmartZip.exe`，合成夹具）：
    - 旧配置迁移 + 密码库修复后 `SmartZip.ini` 字节 SHA256 完全一致（`DDBEDE7585CF...`），退出码一致（2），`appearance=auto`/`language=zh-CN`/`watchDirs` 迁移/`version=119` 断言通过；
    - `info --result` JSON 完全一致（826 字节，exit 0）；
    - `detect --verify=on --encoding=on --precheck=on --result` JSON 完全一致（1511 字节，exit 0）；
    - `list --result` JSON 完全一致（554 字节，exit 0）；
    - `x --notify=off --open-folder=off --mojibake=off --result` 报告（路径归一后）完全一致（exit 0），解出文件 SHA256 一致。
    - 结果文件：`evidence/cleanup-conservative/final-compare-results.txt`（`TOTAL=8 FAIL=0`）。
- 说明：调试期 `selftest-ui` 首次因 VM 残留通知窗失败，已定位为测试机环境并复测通过；未修改/跳过任何产品断言或测试脚本（仅本地测试舞台增加关闭 VM 通知窗的前置步骤，未提交该舞台脚本）。

## 最终整合与部署（item 325 收尾 + item 326，4.15.5 / build 120）

- 合入 main：先将本分支 `HeathCHEN/cleanup-conservative`（`4d304f8`）快进推送到 `origin/main`（`fed7b08..4d304f8`，fast-forward）。随后把 `HeathCHEN/smartzip-embedded` 的 item 317/318 提交 `803e65f`、`a978eeb`、`6749c61` 的功能移植到新拆分结构，保留其功能、文案、配置键与行为，未简单 cherry-pick 丢弃功能。
- 317/318 移植映射（新位置）：
  - 下载监视分阶段通知（item 317）：`src/SmartZip/Copy.ahk`（`CopyOutputs` 包装器 + `CopyOutputsCore` + `NotifyWatchCopyStage` 复制前后触发、`delAfterCopy` 严格成功条件、删除后 `ShellNotifyDeleted`）；`src/SmartZip/EntryAndCli.ahk`（watchNotify 字段初始化）；`modules/WatchService.ahk`（`Extract` 传 `item`、`Process` 结算/兜底、`NotifyOnce` 增加 `copy` 阶段、`NotifyWatchExtractStage`/`NotifyWatchCopyStage`/`NotifyCopyDone`、`deletedAfterCopy` 产物保留）；`ui/Localization.cs` + `ui/LocalizationStrings.tsv/.ahk`（复制完成/已取消/已跳过文案）；`ui/SettingsWindow.cs`（复制结果页移到「文件处理」、`delAfterCopy`/通知说明文案）。
  - 嵌套当前层 `.解压中` 与链路进度（item 318）：`src/SmartZip/WatchLayers.ahk`（新增 `WatchAliasRegister/Lookup`、`WatchPrepare`、`WatchChainPublish`、`WatchLayerEnter/Restore/RestoreActive/Leave`、`WatchRecycleNestedSource`、`WatchCleanup`）；`src/SmartZip/Extraction.ahk`（3 处嵌套回收改为 `WatchRecycleNestedSource`、`UnZipNesting` 前后进入/恢复当前层、`DisplayArchivePath` 走别名映射）；`modules/WatchState.ahk`（`WatchProgressPath`、`WatchShowChain`、`WatchProgressWrite/Clear/Info/Text`、`WatchSetTrayProgress`、`WatchProgressPublish/End`、`WatchStatusProgressText`、`WatchIgnoreNotifyPath`、`WatchRecordLine/AppendRecord` 第 10 列链路、中英文状态行进度）；`modules/WatchService.ahk`（Run/Cleanup 清理进度、`Record` 链路与 `ChainRecordText`、`Process` 结束/通知链路摘要、Extract 进度/别名准备与清理、`NotifyExtractDone` 链路行）；`modules/IniStore.ahk`（`ini.map` 与 `IniCreate` 新建/迁移 `watchShowChain=0`）；`ui/SettingsWindow.cs`（下载监视页开关与日志视图联动）、`ui/WatchLogStore.cs`/`ui/WatchLogView.cs`（第 10 列链路解析/详情/搜索/开关可见性）；`ui/LocalizationStrings.tsv/.ahk`、`tools/selftest.ps1`/`selftest-ui.ps1`/`test-i18n-ui.ps1` 与新增 4 个 item317/318 测试脚本。
- 版本与文档：`MainVersion = "4.15.5"`、`buildVersion = 120`、`FileVersion 4.15.5.0`、`ProductVersion 4.15.5`、`buileTime = "2026/12/25 23:30:00"`；更新 `README.md`、`ini.md`、`packaging/功能说明.md`、`packaging/使用说明.txt`、`packaging/SmartZip-Agent.md`、`packaging/更新说明.txt`、`packaging/ReleaseNotes.en.txt`（保留 4.15.1-4.15.4 历史，新增 4.15.5 段落）；重新生成 `ui/LocalizationStrings.ahk`（941 条，含 item 317/318 与 item 324 的 Extra 词条）；更新 `tools/test-detect.ps1`、`tools/test-cli-agent.ps1` 版本断言为 build 120。
- 构建与测试（Win11 测试机 `SmartZipTest11`，隔离目录/合成夹具/合成密码）：
  - 构建：`pwsh -NoProfile -File .\build.ps1 -NoDeploy` → `Releases\SmartZip_4.15.5`，版本 `4.15.5 (build 120)`，zip SHA256 `B01178B99A4AA9C6DDE0D9A4CEE4F788EA3178DFC5426EF0E671CE573B6FAA59`，`SmartZip.exe` SHA256 `D61A495579514D5C77ADB4F45DEB946F9869D84F18B1965A71E1A320D11080AA`（测试所用包与最终包 exe 哈希一致）。
  - 全量无头 `tools/selftest.ps1`：**TOTAL=224 PASS=211 FAIL=0 SKIP=13**（含 U43 item317 8 项、U44 item318 7 项）。
  - 全量界面 `tools/selftest-ui.ps1`：**26/26 PASS**（首跑 U14 因外部读 ini 与原子替换撞车偶发 `ReadAllText` 拒绝访问一次，重跑 26/26 全绿）。
  - 预览 `tools/test-preview-auto.ps1`（item 324 最新版）：**21/21 ok=True**。
  - 定向：`test-item317-copy-watch.ps1` **8/8 PASS**；`test-item317-watch-copy-notify.ps1` **9/9 PASS**（真实 toast）；`test-item318-watch-chain.ps1` **7/7 PASS**；`test-item318-watch-chain-ui.ps1` **4/4 PASS**（真实 toast + 设置/状态/记录）；`test-i18n-ui.ps1` **26/26 PASS**；`test-item301-watch-notify.ps1` **14/14 PASS**。证据日志：`evidence/release-4.15.5/final-*.log`、`final-preview-summary.tsv`。
  - 编译产物功能标记核对：`SmartZip.exe` 含 `watchShowChain`(4)、`NotifyWatchCopyStage`(5)、`NotifyCopyDone`(3)、`WatchLayerEnter`(2)、`WatchProgressPath`(4)、`VerifyPasswordFor`(4)、`Run7zStreamProbe`(2)、`StreamConfirmsMatch`(2)、`RunBoundedEntryTest`(3)；`SmartZip.Settings.exe` 含 `watchShowChain`(5)、`ShowChainVisible`(1)、`RefreshChainVisibility`(1)。
- 部署到 `F:\系统软件\SmartZip`：
  - 部署前优雅关闭当时打开的设置窗口与正在运行的 watcher（`stop-real-smartzip.ps1`，AFTER remaining=0）；备份 `F:\系统软件\SmartZip\backup_before_4.15.5_20261226_000348`（含部署前 `SmartZip.exe`/`SmartZip.Settings.exe`/`Contextmenu.exe`/`SmartZip.ini` 等，备份 ini SHA256 与部署前一致 `68B811735AEB60FC3BCBEB384C7B594DE8BD05831A8C42B005D767F7225B0B29`）。
  - 部署后哈希与版本核对（均 `package_match=True`）：`SmartZip.exe` `D61A495579514D5C77ADB4F45DEB946F9869D84F18B1965A71E1A320D11080AA`（FileVersion `4.15.5.0` / ProductVersion `4.15.5`）；`SmartZip.Settings.exe` `6EA579981E6348FCF275E541AE3EF322D3EBB4BEE6444125430C9DF913944A05`；`Contextmenu.exe` `B0AA467084A206BA0063E55677FE8ECB00D237B4CB1B38AD719230F7B8C54736`（版本保持 FileVersion `3.5.0.0` / ProductVersion `4.15.0`，与既有发布惯例一致）；README/ini/功能说明/SmartZip-Agent 与包一致；现有 7-Zip 26.05 ZS 保留。
  - 主人 `SmartZip.ini` 逐键核对：key count 122 → 122，无缺失/无新增键，**仅** `temp|version` 119 → 120（`watchShowChain=0` 原已存在）；`deployed-info.json` 显示 `version=4.15.5`、`build=120`、`buildTime=2026/12/25 23:30:00`，`info` 退出码 0。
  - watcher 恢复：部署后已按部署前运行状态恢复 `"F:\系统软件\SmartZip\SmartZip.exe" --watch`（PID `11240`，`watch.pid=11240`；`watch-mode.txt`：`version=1 mode=realtime realtime=2 polling=0 degraded=`）；`watch-state.txt` 与 `watch-records.txt` 的 SHA256 与部署前一致（未误处理主人真实下载目录）；部署目录仅 1 个后台 watcher、可见窗口 0。证据：`evidence/release-4.15.5/deploy-pre.txt`、`deploy-stop.log`、`deploy-verify.txt`、`watcher-restored.txt`、`deployed-info.json`。


## 4.15.6 后续修复：重构后链路回归对比（2026-12-26）

4.15.5 部署后主人反馈「反复解压/子任务被当成独立任务」「开关没开还被原文件名文件夹包住」「RAR5 `.r32` 无法预览」，同时有另一个会话在同一 worktree 做了第一轮修复。本轮按旧流程逐条对比链路并收尾：

- **下载监视嵌套中间层链路（旧流程对比）**：旧版 4.15.4 在解压外层包时，嵌套内层由 `UnZipNesting` 处理；4.15.5 加入 item 318 当前层 `.解压中` 后，内层压缩包（以及恢复 `.解压中` 遇同名冲突另存的 `_1` 文件）留在监视目录，被递归扫描当成新下载再开任务，形成「子任务独立/反复解压/生成 `_1/_2/_3` 文件夹」循环。修复：`WatchLayers` 记录当前任务产生的全部嵌套中间层（`WatchIntermediateTrack/Cleanup`），恢复 `.解压中` 时登记实际恢复路径（含 `_1` 唯一名）并屏蔽目录事件，成功结束统一回收；失败/部分完成保留的内层产物在 `WatchService` 登记为产物根，不再被扫描重触发；`WatchRecord`/`WatchCleanup` 链路同步补齐。
- **开关与输出布局链路（旧流程对比）**：`smart` 布局在 4.10.5 起对多个顶层项目默认用压缩包名建文件夹，导致关闭「为每个压缩包创建同名文件夹」时仍出现原文件名文件夹（嵌套解压也套一层）。修复：关闭开关时 `smart` 的多个顶层项目直接放进目标目录（保留包内自带文件夹结构；外层和嵌套解压都不额外套同名文件夹），只有开关开启时按压缩包名创建并收纳嵌套产物；`ArchivePreview.PlanOutput` 预览预计结果同步。相关旧测试按新默认行为更新（多顶层夹具改为直接产物；单顶层文件夹语义保留）。
- **预览与分卷识别链路（旧流程对比）**：`ArchiveDetect.Volumes` 对 `.r00/.r01/.../.r32` 老式 RAR4 卷命名不区分内容，把实际是 RAR5 单卷的 `.r32` 判成缺 30 多个老卷；`preview` 在 `partSkip=1` 下直接报「这是后续分卷。请从第一卷预览」而无法打开。修复：文件内容为 RAR5 魔数时跳过老式 RAR4 文件名分组，按 RAR5 内容/内置卷号或单卷处理；`detect` 报 `split.isVolume=false, kind=single`，`preview` 正常打开并提示密码；`x`/下载监视同样按单卷处理。新增 `tools/test-preview-layout.ps1` 用 RAR5 合成夹具改名 `.r32` 实测交互式预览窗口列出条目。
- **监视单实例、所有者元数据与测试会话链路**：4.15.5 与本机测试/多副本可能并行多个 watcher，且测试 watcher 会把合成文件名弹到桌面通知中心。修复：固定全局互斥量 `Local\SmartZip.Watch` + `HKCU\Software\SmartZipWatchOwner` 记录版本/PID/路径，新版本可接管旧版本，同/旧版本不重复启动；所有者键改到独立稳定键（原 `HKCU\Software\SmartZip` 会被 `PasswordVault` 的 volatile 会话缓存变成易失父键，稳定的 `WatchOwner` 子键写入失败 1021）；测试统一 `watch-test-session.ps1`/`watch-test-watchdog.ps1` 串行暂停/恢复真实监视，测试 watcher 默认静音（toast 专项才 `-AllowNotifications`）。
- **附带 WIP 整理**：SFX 自解压识别（PE overlay ZIP/RAR4/RAR5/7z）、下载分卷等待/补齐续解（`modules/WatchVolumes.ahk` + `ArchiveDetect` 内容卷元数据/`InspectRar5Set`）、新增 U45-U47 无头测试与定向测试；`test-watch-volume-pending` 按默认 smart 多顶层直接输出更新。

### 4.15.6 验证与部署
- Win11 VM `selftest.ps1`：**TOTAL=236 PASS=223 FAIL=0 SKIP=13**；`selftest-ui.ps1` **26/26**；`test-preview-auto.ps1` **21/21**。
- 定向：`test-preview-layout.ps1` **5/5**（多顶层默认不套文件夹、开关开启套文件夹、嵌套不额外套、`.r32` detect 单卷、交互式预览列出条目）；`test-watch-volume-pending.ps1` **5/5**；`test-item327-sfx.ps1` **5/5**；`test-watch-single-instance.ps1` **5/5**；`test-watch-nested-collision.ps1` **2/2**；`test-item317-copy-watch.ps1` **8/8**。
- 构建：`Releases\SmartZip_4.15.6`，版本 `4.15.6 (build 121)`，zip SHA256 `17063B33235EFF19D3136F67802FE4025BAA284F47896AF5A44CF9F23E64B391`；`SmartZip.exe` SHA256 `D26F67EE984B48D6A6FF9534C99F0EB32C846726D9C1D0B379716CD783F040DB`。
- 部署到 `F:\系统软件\SmartZip`：备份 `backup_before_4.15.6_20261226_021659`；部署后 `SmartZip.exe` FileVersion `4.15.6.0` / ProductVersion `4.15.6`，`SmartZip.Settings.exe`/`Contextmenu.exe`/文档哈希与包一致；主人 `SmartZip.ini` 逐键核对仅 `temp|version` 120→121，无新增/缺失（key count 124 前后一致，`watchShowChain` 原已存在）；部署前 watcher 已被前一轮修复停掉，部署后按 `watchEnabled=1` 启动 PID 3904（`mode=realtime realtime=2 polling=0`），并把旧版本遗留的 `E:\Downloads\C6576` 登记为输出根，避免旧 `.r32/zip` 残留被新 watcher 再次当成新下载（watch-records 哈希部署前后一致；旧 `_1.zip` 文件保留未删除）。`deploy-verify.txt` 的 `post_start_bad_c6576_extract_lines=2` 是部署前 02:05 的旧日志行，02:17 新 watcher 启动后未再处理 C6576，详见 `deploy-note.txt`。


## 4.15.7 主流程架构重构：注册式步骤 + 帧栈回溯（2026-12-26）

按主人提出的方向，把「开关驱动的深嵌套解压」从集中式 `if/else` 改成注册机制 + 洋葱回溯：

- **通用引擎 `modules/Pipeline.ahk`**：`Add(id, order, down, up, when)` 注册步骤；`ActiveSteps(ctx, frame)` 按 `when(frame)` 过滤并按 `order` 稳定排序；`Run(ctx, roots)` 用显式帧栈执行：当前帧全部 `down` → 子帧（深度优先）→ 当前帧按 `down` 逆序执行 `up`；`frame.stop` 可在预检/失败时提前停止后续 `down` 但仍回溯已进入步骤；`frame.isFinalize` 伪帧执行任务级收尾步骤。
- **解压步骤注册表 `src/SmartZip/ExtractionPipeline.ahk`**：步骤为 `nested-mark`（order 1，嵌套帧进入/结束/中间层回收）、`watch-layer`（order 2，仅 `watchNotifyItem` 时注册，进入/恢复当前层 `.解压中`）、`frame-setup`（10，临时目录/工作目录/清理）、`volume-preflight`（12，分卷归一/缺卷/等待）、`content-gate`（14，仅 `!embeddedAuto` 注册）、`precheck`（16，仅 `extractPrecheck` 注册）、`embedded-extract`（20，内嵌识别/切片/引擎解压/失败分类）、三个互斥布局步骤 `layout-direct`/`layout-folder`/`layout-smart`（30，由 `outputLayout`/`extractToSameNameFolder`/`--layout` 决定注册哪个）、`nested-expand`（32，按 `nesting`/`nestingMuilt` 注册，校验候选并压入子帧）、`copy-outputs`（40，仅 `copyTo` 且非嵌套帧注册，回溯阶段复制）、任务级收尾 `finalize-maintain`/`finalize-mojibake`/`finalize-delete-sources`（100/110/120，仅非 worker 注册）。
- **嵌套不再递归调用 `Unzip`**：`nested-expand` 完成原 `UnZipNesting` 的后缀/内容识别、分卷齐全性、去重、8 层上限校验后，创建子帧放入 `frame.children`；子帧依次执行自己的步骤栈并回溯，父帧在子帧全部结束后才执行回溯（复制/清理/恢复），因此 `.解压中` 当前层与中间层回收顺序由栈保证。
- **下载监视只是触发者**：`WatchService.Extract` 仍准备 `watchNotifyItem`/`WatchPrepare` 并调用 `Zip.Exec()`；Pipeline 仅因 `watchNotifyItem` 注册 `watch-layer` 步骤，复用统一解压主流程。
- **行为保持**：`Extraction.ahk` 仍保留原 `ExtractWithZipx`（7-Zip/密码库/回退引擎核心）、`AfterUnzip`、`MoveDirectOutputs`、输出/分卷/清理辅助函数；本轮只把编排、布局选择、嵌套递归与收尾迁移到步骤，内部算法未重写。`Unzip` 现在只负责构造根帧并调用 `RunExtractionFrames`。
- **来源/许可注明**：`LICENSE` 增加 `Copyright (c) 2026 HeathCHEN (modifications and additions)` 并保留原 `Copyright (c) 2022 vvyoko`；README 项目来源与许可证、功能说明「二开说明」、使用说明、SmartZip-Agent 均明确本仓库是基于 vvyoko/SmartZip 的 MIT 二次开发版本（衍生作品），并说明原始版权、本仓库新增/重构范围与第三方组件许可（7-Zip 等另有自身许可）。架构重构属于深度改写，不改变 MIT 归属/署名义务。
### 4.15.7 验证与部署
- Win11 VM：`selftest.ps1` **TOTAL=236 PASS=223 FAIL=0 SKIP=13**；`selftest-ui.ps1` **26/26**；`test-preview-auto.ps1` **21/21**；定向 `test-preview-layout.ps1` **5/5**、`test-watch-volume-pending.ps1` **5/5**、`test-item318-watch-chain.ps1` **7/7**、`test-item317-copy-watch.ps1` **8/8**、`test-item327-sfx.ps1` **5/5**、`test-watch-single-instance.ps1` **5/5**、`test-watch-nested-collision.ps1` **2/2** 全部通过；证据见 `evidence/release-4.15.7/`。
- 构建 `Releases\\SmartZip_4.15.7`，版本 `4.15.7 (build 122)`，zip SHA256 `6834EA3285807B68D04FADCE3F931D854DB580151BBDB8EB1C4858D72D6FDDF6`；`SmartZip.exe` SHA256 `1B0D2A8312CAC31BDA02B52749D5519FB039A3FA24699944147694392BE2D605`（FileVersion `4.15.7.0` / ProductVersion `4.15.7`），`SmartZip.Settings.exe` SHA256 `58A6A1FC997319D35443F0BD0C7E7C7800718B114ECFD90D40270E455683C769`。
- 部署到 `F:\\系统软件\\SmartZip`：备份 `backup_before_4.15.7_20261226_030840`；逐键核对主人 `SmartZip.ini` key count 125→125、仅 `temp|version` 121→122、无新增/缺失；7-Zip 保持 26.05 ZS；watcher 原在运行（PID 3904），部署后恢复为 PID 51148（`mode=realtime realtime=2 polling=0`），watch-state/watch-records 哈希前后一致，启动后无新的 C6576 误触发（`post_start_bad_c6576_extract_lines=0`）；部署目录 1 个 watcher、可见窗口 0。
## 部署状态

已按主人/协调者要求部署到 `F:\系统软件\SmartZip`（版本 `4.15.5` / build `120`），部署前已备份并逐键核对主人 `SmartZip.ini` 仅迁移 `version=119→120`；watcher 已恢复且 watch-state/watch-records 哈希未变。最终提交已推送到 `origin/main`（提交 SHA 见回报）。

## 4.15.50（item 329）：预览内藏候选收敛、失败原因、状态文案与缓存清理

- 预览内藏候选：新增 `modules/PreviewProbePolicy.ahk`（共享纯函数）；`IsEmbeddedShape` 仅保留媒体/图片/文档/未知后缀等合理载体，数据/安装器/系统/Office/EPUB 容器与压缩包后缀不再当内藏候选；`.exe/.com/.scr` 仅在解出后通过 `ArchiveDetect.SfxCandidate` 确认是 PE+尾部归档的自解压包才继续扫描。
- 解出失败原因：`ExtractNestedArchive` 改用 `Run7zCaptureTimeout` 捕获 stdout/stderr/退出码，区分解出超时、无法解出、解密失败、临时盘不足、结构损坏、无法读取；固实/加密包按源包体积放宽超时；`SMARTZIP_PREVIEW_PROBE_TIMEOUT_MS` 供测试验证超时文案。
- 内藏判定：`EmbeddedArchive.Probe` 继续以完整头/尾/中央目录/CRC 结构确认为准；新增 `.assets` 形态伪魔数（no-candidate）、截断本地头（damaged）与真实内藏 ZIP（命中）用例，未发现纯魔数误报。
- 状态文案：`EmbeddedSkipStatusSuffix` 统一生成“已检查 N 个候选…；X 个候选未检查：原因计数…；未检查对象示例（共 X 个，仅列前 3 个）：…”；去掉重复总数与“其余 N 个候选未完成检查”，中英文词条加入 `LocalizationExtra.tsv`/`LocalizationStrings.ahk` 并经 `LocTr` 输出。
- 缓存清理：`PreviewCacheTrim` 的 `DateDiff` 参数顺序错误导致 maxFiles/maxDays/maxMB 从未生效、缓存无限增长；同步修复 `AppMaintenance.UpdateLockActive` 同类问题。旧缓存文件未手动删除；后续正常预览会按上限自动清理。
- 测试隔离：`test-embedded.ps1`/`test-rar-fallback.ps1` 补齐隔离 `LOCALAPPDATA`/`TEMP`，避免测试里的 SmartZip.exe 写真实预览缓存。
- 验证：quick（pipeline-unit/settings-contract/pipeline-matrix/probe-policy 共 93 PASS）、`test-embedded`（scanFail=0 slices=20 e2e=57）、`test-detect`（16 PASS）、`test-cli-agent`（10 PASS）、`test-rar-fallback`（7 PASS）、VM `test-preview-auto`（25/25，含加密固实 7z/RAR5、预算与超时文案）与 `test-preview-layout`（5/5）；证据见 `evidence/release-4.15.50/`。
- 补充（主人拍板）：预览缓存测试残留清理 + 测试隔离；新增 `tools/isolate-test-env.ps1`，所有 `tools/test-*.ps1`、`selftest*`、`run-regression.ps1` 入口统一隔离 `LOCALAPPDATA`/`TEMP`；真实 `%LOCALAPPDATA%\SmartZip\PreviewCache` 仅按主人批准只删除 path= 指向测试临时根的缓存（保留真实路径与非缓存文件），清理与隔离验证见 `evidence/release-4.15.50/cache-cleanup.txt`、`isolation-verify.txt`；`docs/testing-rules.md`/`docs/regression-test-plan.md` 已补“测试不得写真实预览缓存”。

## 4.15.51（build 166）：密码库保护开启时加密缓存「上次实际结果」

- 背景：4.12.14-candidate41 / build 87 起，`RecordTaskResult` 对 `passwordUsed` 的 x 任务直接 return，不写「上次实际结果」缓存；主人 12-27 决定开启密码库保护时允许缓存但必须密封保存。
- 缓存格式：保留旧 `r1` 明文（未用密码任务/旧文件兼容）；开启保护且用过密码的任务写 `r2`：文件头仅 `r2` + `hash=<源包指纹>` + `[passwordVault]` 块，`[passwordVault]` 块复用 `PasswordVault.Seal`（PBKDF2-HMAC-SHA256 600000 + AES-256-GCM，随机 16 字节盐/nonce，AAD=mode），r1 正文（源路径、任务号/时间/规则、包内文件名清单）整体加密。仍按「源包路径+指纹」计算缓存文件名并在解密后校验 `path`/`hash`；`PreviewCacheTrim` 按现有 `preview_*.cache` 上限统一裁剪 r1/r2。
- 写入（`src/SmartZip/Tasks.ahk`）：`RecordTaskResult` 读取实时保护状态；未开保护且 `passwordUsed` 保持不写；开启保护且 `passwordUsed` 用本次任务已解锁凭据（其次当前登录会话记住凭据）调用 `PreviewActualResultSeal` 写 r2；无可用凭据时跳过写入，绝不回退明文。开启保护但未用密码的任务维持 r1。
- 读取/展示（`modules/PreviewCache.ahk` + `ui/ArchivePreview/Cache.ahk`/`LoadTree.ahk`/`Core.ahk`）：`PreviewActualResultLoad` 统一处理 r1/r2；r2 先尝试本进程/会话已解锁凭据自动解密，无凭据返回 `need-unlock`；预览弹出「SmartZip - 解锁密码库」提示（中英文词条入 `LocalizationExtra.tsv`，重建 `LocalizationStrings.ahk` 1099 条），输错重试，取消后不显示缓存并在提示区显示「上次实际结果已加密保存，解锁密码库后可查看。」；`corrupt/wrong-password/mismatch` 均不返回 meta/条目、不崩溃。解锁成功后把凭据写回 `zip.vaultCredential`（restart 模式按既有规则记住），`PasswordRuntime.UnlockTaskPasswordLibrary` 复用同一凭据，避免预览中重复弹密码库解锁框。没有可用「上次实际结果」时，提示区明确写明「当前为按当前设置实时计算的预计解压结构，不是上次实际解压结果。」（包内目录视图类似），避免与上次结果混淆。
- 主人反馈核对：4.15.50 现象根因是 passwordUsed 不写结果缓存，预览无上次结果时默认显示现场用密码库密码列的预计结构（非缓存，清理缓存不影响）；4.15.51 保护开启+用密码解压后重新打开默认显示 r2 上次实际结果（VM 真实合成解压→预览端到端验证通过）。设置页「清理预览缓存」走 `PreviewCacheClear` 删除全部 `preview_*.cache`（r2 结果缓存同命名），清理后重开只显示实时预计结构，无其他缓存/内存路径恢复旧结果（单测 r1/r2/t2/v2 4 文件清空 + VM 实测清理后 remain=0）。主人实际配置是外部明文密码库（保护未开启，外部模式不能开保护），加密缓存仅在开启密码库保护后生效。
- 预览树/目录缓存评估（原 spec 第 5 条）：`WriteCache`（v2）与 `WriteTreeCache`（t2）已对加密/用过密码的包拒绝写入（保护开/关都不写明文树/目录缓存），旧 t1/encrypted v2 读取即清理忽略；开启保护时只写 r2 密封结果缓存，后续可按同一密封/解锁机制扩展 `t3/v3`（需在密码阶段验证后命中，避免绕过密码）。VM 端扫描验证：保护开加密包预览后缓存目录只有 r2 结果缓存、无 t2/v2/明文 token；清理后与保护关加密包预览缓存目录 0 文件、无明文 token。
- 测试：新增 `tools/test-result-cache-vault.ahk`/`.ps1`（quick/headless/full，24 CASE：合成加密包密码库命中+保护开 → r2、磁盘 UTF-8/UTF-16 扫描无明文文件名/源路径/密码、解锁读回；保护开无凭据跳过；保护关不写；普通任务 r1；无凭据/错密码/损坏/篡改/r1 兼容/trim/清理缓存）与 `tools/test-result-cache-vault-ui.ps1`（ui/full，VM 10 CASE：解锁提示/错密码重试/自动解锁密码阶段并显示、取消引导、会话记住自动解密、真实解压 r2→预览默认上次实际结果、清理缓存后显示实时预计结构与文案、保护开/关加密包预览无明文树缓存）。所有入口走 `tools/isolate-test-env.ps1`；宿主 quick **5 suites PASS=117 FAIL=0**，`test-cli-agent` 10/10（version 4.15.51 build 166），`test-vault-priority` 4/4；VM `SmartZipTest11` 新 UI 10/10、`test-preview-auto` 25/25、`test-preview-layout` 5/5。证据见 `evidence/release-4.15.51/`。
- 构建与部署（follow-up 最终重建）：`Releases\SmartZip_4.15.51`，zip SHA-256 `E4F60A7D64781FC52DB676E33A8AFA7EA036ACE6BE2251B0B55CA66E36775EB5`；`SmartZip.exe` `994C3BF0...`（4.15.51.0/4.15.51）、`SmartZip.Settings.exe` `996DB5D2...`。部署 `F:\系统软件\SmartZip`：备份 `backup_before_4.15.51_20261227_153101`；主人 ini 129 键不变、无键值变化（version 已为 166）；watcher 恢复 PID 26916（realtime、alive），watch-state/records 哈希前后一致；PreviewCache 0→0。

## 4.15.52（build 167）：预览 / 缓存 /「上次实际结果」12 项复查修复

- 修复 `evidence/audit-4.15.51/report.md` 确认的 12 项问题：
  1. `RecordTaskResult` 取 `DisplayArchivePath` 并剥离 `.解压中` 后缀，结果缓存键与正文 `path=` 落到还原后的原路径；`PreviewCacheFile` 支持原路径暂时不存在时按已知指纹定键。
  2. `PreviewFileHash` 经 `ArchiveDetect.Volumes` 覆盖分卷整组（后续卷大小/mtime/首尾抽样、缺失/空卷），单卷保持旧算法；任一成员变化/缺失都使树/结果缓存失效。
  3. `PreviewCacheTrim` 上限用 `IniIntDefault`，0 真正不限制，仅空值回退默认 200/30/200。
  4. t2 头加入 `previewAutoProbe/previewMaxNested/previewMaxProbeCandidates/previewMaxEmbeddedProbes/previewMaxProbeBytes/previewPasswordBudgetSec/previewPageSize/previewMaxTreeCacheNodes` 与 `partial=0` 并参与命中校验；嵌套/候选上限、截断、超大跳过、损坏、超时、解出失败等不完整探测结果不写 t2。
  5. 预览连接传 `ini.language`；补齐预览 AHK 动态摘要/提示/进度/状态/缓存文案英文资源与 `LocTrFormat`；`SizeText/FormatBytes` 英文用 `B`；隐藏控件自动化名 `减少/增加` 入词表；VM `language=en` 普通/后台探测预览 CJK=0。
  6. 切换源包重置 `userChoseView`，无上次结果回落预计结构；结果视图保留「智能解压」可用；无可勾选条目时禁用「全选」。
  7. r2 头绑定 `vault=<当前密码库 id>`，读取按当前 vault id 校验；主密码轮换后旧 r2 返回 `stale-vault`，预览提示旧缓存失效并回落实时结构，不再误判当前主密码/不再允许旧主密码解密；同 vault 旧 r2 兼容。
  8. 「包内目录」视图内层压缩包按 `viewMode != 3 && IsArchiveNode(node)` 标记 archive，可「预览内层」/双击预览内层。
  9. 取消/失败 r2 解锁置 `zip.vaultPrompted=true`，`PreparePreviewPasswordLibrary` 不再覆盖已有状态，后续密码阶段不二次弹同解锁框。
  10. 新增 `PreviewActualResultFitText` 在 r2 封存前按 2,999,000 UTF-8 字节上限裁剪并置 `truncated=1`（4000 条样本→3770 条可读回）；`PasswordVault.Seal` 超限拒绝；`PasswordVault.Parse` 改逐行扫描避免大清单 PCRE 错误并保留 4,000,000 base64 上限。
  11. `PreviewCacheClear/Trim` 额外清理非当前进程的 `preview_*.cache.tmp.*`，Clear 计数包含残留。
  12. `EmbeddedSkipCounts` 合并 `probeLimit/probeSkipBig/probeDamaged` 计数；`AddDeeperCandidates` 越限记数与对象示例；结构性未检查改为「内藏压缩包未完全检查」/「仍有候选未检查」+ 原因/对象；`FinishProbe` 摘要写入主提示区。
- 测试：新增 `tools/test-preview-cache-fixes.ahk/.ps1`（quick/headless/full，26 CASE）与 `tools/test-preview-cache-fixes-ui.ps1`（ui/full，10 CASE）。宿主 quick **6 suites PASS=143 FAIL=0**，`test-cli-agent` 10/10（version 4.15.52 build 167），`test-vault-priority` 4/4；VM `SmartZipTest11` 新 UI 10/10、`test-result-cache-vault-ui` 10/10、`test-preview-auto` 25/25、`test-preview-layout` 5/5；真实 PreviewCache 宿主 0→0、VM 483→483。
- 构建与部署：`Releases\SmartZip_4.15.52`，zip SHA-256 `DB351B1036B7FFFE6C3B81A0CBDBAA14C51BD1F952841E5395D528E06D13D20C`；`SmartZip.exe` `82E701FE...`（4.15.52.0/4.15.52）、`SmartZip.Settings.exe` `22E0F87D...`。部署 `F:\系统软件\SmartZip`：备份 `backup_before_4.15.52_20261227_170229`；主人 ini 129 键不变、仅 `temp|version` 166→167；部署前 watcher 未运行（残留 pid 26916 失效），按 `watchEnabled` 启动 watcher PID **26920**（realtime、alive），watch-state/records 哈希前后一致；PreviewCache 0→0。证据见 `evidence/release-4.15.52/`。

## 4.15.53（build 168）：预览只保留「预计解压结构」，移除「包内目录」「上次实际结果」

- 主人决定：预览窗口视图下拉里的「包内目录」「上次实际结果」两项不再保留；只留「预计解压结构」，且只剩一项时不再留单选项下拉框。
- UI（`ui/ToolWindows.cs`）：移除 `目录视图` ComboBox 与 `view` 切换消息/事件，改为不可下拉的 `TextBlock` 标签（AutomationId `PreviewViewLabel`，中/英文「预计解压结构 / Planned extraction structure」）；状态协议去掉 `viewMode` 字段（现为 summary/detail/hint/canView/canUnlock/canExtract 6 项）；搜索、全选/清除选择/解压选中、解压此文件/预览内层/直接打开、双击/右键菜单、目标路径显示与底部提示全部只围绕预计结构树工作。
- 数据流收敛（`ui/ArchivePreview/*`、`src/SmartZip/Tasks.ahk`、`modules/PreviewCache.ahk`、`src/SmartZip/SettingsRuntime.ahk`）：
  - 移除 `RecordTaskResult` 调用与 `RecordTaskResult`/`TaskResultVault`/`TaskResultVaultCredential`；移除 `PreviewActualResult*` 低层函数（Text/Fits/FitText/Seal/ParseBody/Load）与 `PreviewCacheFile` 的 `pathMayBeMissing` 参数；解压任务不再写 r1/r2 结果缓存，预览不再读取/解锁/弹窗/展示。
  - 移除 `ArchivePreview/Cache.ahk` 的 `ReadActualResult`/`UnlockedVaultCredential`/`UnlockActualResultCache` 及 r2 解锁重试、`vault=` 校验、`actualResultNotice/Locked/PromptedPath`；`LoadTree`/`Core` 移除 `lastResult`/`userChoseView`/`viewMode`/`statusOnly` 及「包内目录」`source` 视图分支；`Probe`/`ProbeExpand` 移除 `HistoryEvidence*` 历史结果证据分支；`Flow.PreviewFlowMeta` 固定显示预计解压结构；`Load` 每次重置 `cacheTreeUsed` 避免多源切换沿用旧树缓存命中状态。
  - 保留并继续保证预计结构核心：实时列目录（密码库/手动密码/解锁流程）、后台展开嵌套/内藏、t2 树缓存与 v2 目录缓存、分卷整组指纹、缓存上限（0=不限制）、清理/裁剪（含旧 r1/r2/t2/v2 与 `.tmp.<pid>` 残留，不要求迁移旧缓存）、加密包不写明文树/目录缓存、中英文界面。
  - `SettingsRuntime.PreparePreviewPasswordLibrary` 恢复 `vaultPrompted := false`（不再为 r2 解锁保留状态）；`SettingsWindow` 的预览菜单项提示改为「用于查看预计解压结构。」、流程步骤描述改为「投影预计解压结构」；清理预览相关旧词条/按钮/提示并重建 `ui/LocalizationStrings.ahk`（1199 条），旧 `包内目录`/`上次实际结果`/`目录视图` 等词条已移除。
- 测试：
  - 删除 `tools/test-result-cache-vault.ps1`/`.ahk`、`tools/test-result-cache-vault-ui.ps1` 及 `tools/run-regression.ps1` 对应条目；新增 `tools/test-vault-fixture.ahk`（仅生成/记住/忘记合成受保护密码库夹具）。
  - 重写 `tools/test-preview-cache-fixes.ahk`/`.ps1`（quick/headless/full，24 CASE）：分卷整组指纹 6、上限 0/空值/正数 6、清理/裁剪旧 tmp 与旧 r1/r2/t2/v2 4、嵌套上限/状态文案与旧词条移除 4、普通/`.解压中`/受保护密码库加密解压均不写结果缓存 3、真实 PreviewCache 未触碰 1。
  - 重写 `tools/test-preview-cache-fixes-ui.ps1`（ui/full，10 CASE + OBS）：单一预计结构无视图下拉/旧入口、多源切换、内层预览、全选/清除/解压选中/单文件按钮、加密包解压无结果缓存且预览无明文缓存、英文预览（普通/探测）CJK=0、t2 部分不缓存与设置变更失效、t2 重开复用、多卷第二卷缺失缓存失效。
  - 更新 `tools/selftest-ui.ps1`（U06/U13 去除视图下拉/包内目录切换，改验证预计结构标签与无下拉）、`tools/test-preview-auto.ps1`（移除未使用的目录视图 `Set-View` 辅助）、`tools/test-i18n-ui.ps1`（英文界面允许引用固定文件名后缀 `.解压中`）。
- 验证（最终包）：宿主 `quick` **5 suites / PASS=117 / FAIL=0 / SKIP=0**（pipeline-unit 9、settings-contract 31、pipeline-matrix 42、probe-policy 11、preview-cache-fixes 24）；`test-cli-agent` **10/10**（info version=4.15.53 build=168）；`test-vault-priority` **4/4**；真实 PreviewCache 宿主 0→0。VM `SmartZipTest11`（隔离根、合成夹具）：`test-preview-cache-fixes-ui` **10/10 + OBS**、`test-preview-layout` **5/5**、`test-preview-auto` **25/25**、`selftest-ui` **26/26**、`test-i18n-ui` **26/26**；VM 真实 PreviewCache 483→483。首跑曾出现测试脚本自身问题（标签查找用错类名、英文断言匹配到树无障碍名、内层按钮返回 void、i18n 历史更新说明里的 `.解压中` 被当成未翻译中文），修正测试后最终全绿，无产品回归；测试结束清理 VM 测试目录并 `Stop-VM -Save`。
- 构建与部署：`Releases\SmartZip_4.15.53`，zip SHA-256 `441FA607A46AE7BF8FEEC12368A0C9004D8BAFC9EEFE72BE5A6EA6000BBDE846`；`SmartZip.exe` `460BCD070039DC479C035BD39CA7149506B87A80C075654BDD3B435E7AF99550`（4.15.53.0/4.15.53，buildTime 2026/12/27 18:00:00）、`SmartZip.Settings.exe` `FEC76717ABF4318E6492599A90AF8A79C5014410CA511292315ED2FEA9E4CEE8`、`Contextmenu.exe` `B0AA4670...`。部署 `F:\系统软件\SmartZip`：优雅关闭原 watcher/settings，备份 `backup_before_4.15.53_20261227_183852`（备份 ini SHA-256 与部署前一致 `9F7D7DE2...`）；部署文件逐文件哈希与包一致；主人 `SmartZip.ini` 129 键不变、无新增/缺失，仅 `temp|version` 167→168；watcher 恢复 PID **46960**（realtime，alive），watch-state/records 哈希前后一致；真实 PreviewCache 0→0，部署目录 1 个 watcher、可见窗口 0；编译产物含新标记且不含 `PreviewActualResult`/`RecordTaskResult`/`TaskResultVault`/`ReadActualResult`/`UnlockActualResultCache`。证据见 `evidence/release-4.15.53/`。

## 4.15.54（build 169）：第二轮真实素材报告 P1–P8 修复与删除源设置梳理

- 依据 `evidence/realdata-test-4.15.52/report.md`（Tester 第二轮回收站真实素材实测），修复 8 个产品问题并完成主人要求的删除源压缩包 UI/语义梳理：
  1. **P1 分卷仅主卷缺 `.z01`**：`EmbeddedArchive.ZipSplitInfo` 在 EOCD 磁盘号异常为 0 时也会检查中央目录条目跨卷/压缩数据超出单卷大小；`ArchiveDetect.GroupInfo` 统一 detect/plan/list/group 的分卷组解析；`list` 走同一组信息，主卷单独时 detect 报 `zip-split` 缺 `.z01`、plan blocked=1/expected=0、list failed、x 立即停止且无产物。
  2. **P2 分卷误归组**：`IsSplitZipPart` 校验 `.z01` 分卷头（PK 本地头/数据描述符且不是完整单包），`ZipMainLooksSplit` 校验主卷确有分卷结构；完整单包 `name(01).zip` + 文本/另一单包 `name.z01` 不再归组；同时排除 `h.z01` 被老式 RAR `[r-z]\d\d` 分支误判为第 800+ 卷（无同基名 `.rar` 时不按老式 RAR 处理 `.z01`）。真实浏览器重命名分卷（`name(01).zip`+`name.z01`）仍归组并可解压。
  3. **P3 中断临时目录**：新解压临时根命名带 PID（`SmartZip-<pid>-<tick>-<rand>`）；启动 `CleanupStaleTempDirs` 立即回收死 PID 的本程序命名目录，旧无 PID 目录按 60 分钟超时回收；仅匹配本程序命名格式，不触碰其它 Temp 内容；C 盘旧 `SZ_*` 保留超 7 天且进程不在时回收。
  4. **P4 英文预览混语**：`LocalizationExtra.tsv` 补全密码提示/分支英文词条，`Localization.cs` 补全密码库尝试/计数/超时/未命中/未确认/提示描述等动态模式，`update-localization.ps1` 重建 `LocalizationStrings.ahk`（1242 条）；VM 英文加密预览与独立密码弹窗 CJK=0。
  5. **P5 预览关闭进程残留**：根因是加密包密码库无可用密码时 AHK 自动启动独立密码弹窗进程并阻塞在 `SmartZipWindowConnection.Prompt`，关闭预览主窗口后宿主+密码弹窗残留；新增 `ArchivePreview.PromptPasswordDialog` 轮询主预览连接（`PreviewShouldCancelPrompt`），主窗口关闭/切换时取消并关闭密码弹窗（`Stop(true)` 兜底），`PollControl` 增加预览进程退出检测；VM 实测关闭加密预览（密码弹窗仍开）470ms 回收宿主+弹窗、普通预览 230ms 回收。
  6. **P6 无参数静默退出**：`detect/plan/list/x` 无输入（含 `x --notify=off`）输出 `SmartZip: 缺少输入路径或输入路径不存在。` 到 stderr，退出码保持 2（参数/输入错误）。
  7. **P7 错误文案**：源文件不可读预检（共享冲突/权限）→“无法读取源压缩包：文件正被其他程序占用或权限不足”；目录入参拒绝→“输入是文件夹，不支持直接解压；请选择压缩包文件”；未捕获系统异常经 `FriendlyExecutionError` 映射为“无法写入输出文件夹（拒绝访问，权限不足或目标为只读）”等中文原因；补英文词条与 `程序异常：` 模式。
  8. **P8 缓存 `.tmp` 清理**：新增 `PreviewCacheCleanupTemp(includeCurrent)`，启动（`SmartZip.ahk`）与失败/异常收尾（`Exec` finally、预览关闭、`Trim/Clear`）清理本进程/死 PID 残留，跳过仍存活其它进程 PID 的临时文件。
  9. **删除源设置 UI/语义**：`SettingsWindow.cs` 将外层删除改为三选一单选（① 不删除原压缩包=0/0；② 删除所有成功解压的原压缩包=1/0；③ 仅删除用密码解压成功的原压缩包=0/1），保留隐藏 `delSource`/`delWhenHasPass` 字段兼容读写，旧配置 1+1 显示②且加载不改写 ini；「删除嵌套中间压缩包」（`delIntermediate`）移出为独立开关，默认开启，与是否删除外层原包互不影响；同步中英文文案和 `test-settings-switches-ui.ps1`。
- 测试：宿主 `quick` **6 suites / PASS=130 / FAIL=0 / SKIP=0**（pipeline-unit 9、settings-contract 31、pipeline-matrix 42、probe-policy 11、preview-cache-fixes 24、fixes-41554 13）；`test-detect` 16/16、`test-cli-agent` 10/10、`test-vault-priority` 4/4。VM `SmartZipTest11`（隔离根、合成夹具）：`test-settings-switches-ui` 22/22、`test-preview-password-ui` 3/3（OBS 真实缓存 483→483）、`test-preview-cache-fixes-ui` 10/10（OBS 483→483）、`test-preview-layout` 5/5、`test-preview-auto` 25/25、`selftest-ui` 26/26、`i18n-ui` 26/26；全部 exit=0。
- 构建与部署：`Releases\SmartZip_4.15.54`，zip SHA-256 `517028BEB29B57AA6F69BC5C520C206DF60BB515AC97EA05C334344D198A99C2`；`SmartZip.exe` `559E15086F6FEB842FF1D300B335E81E180C47E596E4933A07B7E982F5BC1ACE`（4.15.54.0/4.15.54，buildTime 2026/12/27 19:30:00）、`SmartZip.Settings.exe` `31C114D3D6041BE884AF80981A6D96D1EE1C35FB8C96D65E67A3DC92F43ECBB7`、`Contextmenu.exe` `B0AA4670...`。部署 `F:\系统软件\SmartZip`：优雅停止原 watcher，备份 `backup_before_4.15.54_20261227_192716`（备份为 4.15.53 程序与部署前 ini，SHA-256 `A1EE4E50...`）；部署文件逐文件 hash 与包一致；主人 `SmartZip.ini` 129 键不变、仅 `temp|version` 168→169，保留主人语义值 `delSource=1,delWhenHasPass=0,delIntermediate=0`；watcher 恢复 PID **38580**（realtime，alive），watch-state/records 哈希前后一致；真实 PreviewCache 0→0，部署目录 1 个 watcher、可见窗口 0。回收站历史残留未清理（按报告记录 81→53，仅更新过滤/清理策略到 `docs/realdata-testing.md`/`docs/testing-rules.md`）。证据见 `evidence/release-4.15.54/`。

## 4.15.55（build 170）：下载监视通知点击直达任务列表、深链与隐藏通知宿主

- 需求：点击下载监视「开始解压 / 解压完成 / 复制完成」（及同一 `WatchTrayTip` 通道的启动/暂停/扫描等）系统通知，直接打开 SmartZip 设置并定位到「任务日志 → 任务列表」；已打开（含最小化）时置前/恢复切页、不重复开窗；watcher 退出或未运行时点击旧通知/深链同样可用；不改其它入口默认行为。
- 深链：新增 `modules/SettingsDeepLink.ahk` 约定参数 `--task-list`、页面键 `tasks`、`SmartZip.NavigateTaskList` 注册窗口消息与设置窗口启动参数；`SmartZip.ahk` 在 `zip.Init` 前解析深链并调用 `Setting("tasks")`；`Setting()` 复用单实例，已有窗口恢复/置前后 `PostMessageW` 注册消息切页，未打开时把目标页作为第 6 个参数传给 `SmartZip.Settings.exe` 并等待窗口置前；`ui/Program.cs` 接收 `args[5]`，`ui/SettingsWindow.cs` 在窗口首次显示前选任务列表页（首帧即目标页）、通过 `HwndSource` 钩子处理注册消息并 `BringToFront`、`Receive` 处理管道 `navigate` 命令；`CoreShell` 加载后也经管道补发 `navigate`。
- 通知点击通道：新增隐藏通知宿主 `SmartZip.exe --watch-notify <队列>`（`modules/WatchNotifyHost.ahk`，在加载/迁移 ini 之前运行）：
  - watcher `WatchTrayTip(text, title)` 保持标题/正文/开关/`SMARTZIP_WATCH_TEST_SILENCE` 静音不变；非静音时把通知写入 `%LOCALAPPDATA%\SmartZip\watch-notify\<exe哈希>` 队列并确保宿主单实例运行（失败回退原 `TrayTip`）；watcher 同时注册 `OnMessage(0x404, WatchTrayMessage)` 兼容回退。
  - 宿主用 `Shell_NotifyIconW` 注册 `NIS_HIDDEN` 隐藏图标（无可见托盘图标/窗口/控制台），以 `NIF_INFO` + `NIIF_INFO` 显示同一标题/正文；`OnMessage(0x404)` 仅 `lParam=0x405`（`NIN_BALLOONUSERCLICK`）触发 `AllowSetForegroundWindow` + 运行 `SmartZip.exe --task-list`；宿主在 watcher 退出后继续存在，故通知中心里的旧通知点击仍可打开任务列表；宿主异常安静退出、见 `.smartzip_updating` 或队列目录缺失 30 秒退出；不注册全局协议、不改注册表/系统设置。
- 测试：宿主 `quick` **7 suites / PASS=158 / FAIL=0**（新增 `test-settings-deeplink.ps1` 28 CASE：深链参数/页面键/启动参数/管道字段/注册消息/宿主队列与持久化契约；其余 130 项原有通过）；`test-cli-agent` 10/10（4.15.55 build 170）、`test-vault-priority` 4/4。VM `SmartZipTest11`（合成夹具/隔离根）：新增 `test-settings-deeplink-ui.ps1` **7/7 PASS**（首帧任务列表不闪主页、正常启动仍主页、已打开最小化恢复置前切页单窗口、其它页切回、真实点击通知中心打开任务列表、watcher 退出后点击旧通知仍打开、watcher 未运行深链可用、测试静音不启动宿主）；`settings-switches-ui` 22/22、`preview-cache-fixes-ui` 10/10（OBS 483→483）、`preview-layout` 5/5、`preview-auto` 25/25、`selftest-ui` 26/26（首跑因 VM 通知窗抢占前台失败，按既有环境处理关闭通知窗后重跑全过）、`i18n-ui` 26/26；受影响真实 toast 套件 `test-item301-watch-notify` 14/14、`test-item317-watch-copy-notify` 9/9、`test-item318-watch-chain-ui` 4/4 全部通过。
- 构建与部署：`Releases\SmartZip_4.15.55`，zip SHA-256 `45913232A708E392E7437E7E7F14BB14FEFC14951C99718267E52463C74DB95D`；`SmartZip.exe` `913516E84ACDE2954E5F77833DF7418D093F6E6B5D44EBFFD892C99D952F95FB`（4.15.55.0/4.15.55，buildTime 2026/12/27 20:30:00）、`SmartZip.Settings.exe` `C97D0DDAEDA08D9F79EB4C3BDC9A09925D5407C0B9A2400F2A69014AF3698945`、`Contextmenu.exe` `B0AA4670...`。部署 `F:\系统软件\SmartZip`：优雅关闭部署前打开的设置窗口与 watcher，备份 `backup_before_4.15.55_20261227_201605`（备份 ini SHA-256 `6BE1E301...` 与部署前一致）；逐文件 hash 与包一致；主人 `SmartZip.ini` 129 键不变、仅 `temp|version` 169→170，保留 `delSource=1,delWhenHasPass=0,delIntermediate=0` 与通知开关；watcher 恢复 PID **53408**（realtime，alive）并由启动通知拉起隐藏通知宿主 PID **34296**（`deployed_process_count=2`、watcher=1、notify host=1、可见窗口 0）；watch-state/records 哈希前后一致；真实 PreviewCache 0→0。证据见 `evidence/release-4.15.55/`。

## 4.15.56（build 171）：第三轮真实素材报告 O1/O2/O4 修复与发布

- 依据 `evidence/realdata-test-4.15.55/report.md`（Tester 第三轮回收站真实素材复测），修复 O1/O2/O4；O3（CLI 错误文案仅中文、无 `--lang`）按现状保留并在报告说明。
  1. **O1 孤儿/损坏分卷 detect 慢扫**：`EmbeddedArchive` 新增 `SplitPartNameKind`（`.z01/.z02…`、`.partN.rar`、`.NNN` 数字序号卷、老式 `.r00/.s00…`）、`SplitPartHeadValid`（合法 ZIP 本地头/EOCD/ZIP64、RAR4/5、7z 主卷结构）与 `SplitPartRejectInfo`；`Probe` 在取消检查后、整文件快路径/扫描前快速返回 `failure=split-part` 与“缺少主卷或分卷已损坏”原因，不再对 `PK\x07\x08` 数据描述符起头或损坏分卷做整文件内嵌扫描。`ArchiveDetect.Detect` 对显式分卷名且无效头部的文件直接返回 `status=partial`（孤儿/损坏分卷）或把无效头的“完整”单卷组（如损坏 `.partN.rar`/`.7z.001` 第一卷）标为不完整；仅在分卷组第一卷校验头部（后续卷是数据续段）；非 PK 小文件 `.z01`（P2 回归中的无关文本）保持原普通文件判定，避免破坏 `fixes-41554`；真实有效分卷、浏览器重命名分卷、完整改后缀 zip（0 偏移原生整包）、复合包行为不变。解压侧 `ProbeEmbeddedArchive`/`ClassifyEmbeddedFailure` 保留 `split-part` 原因并写“分卷校验”步骤，失败无产物。
  2. **O2 英文预览树 UIA 名称**：`ui/ToolWindows.cs` 文件树 `AutomationProperties.SetName` 由旧 `压缩包目录` 改为当前唯一视图 `预计解压结构`（英文经词条映射为 `Planned extraction structure`）；`ui/LocalizationStrings.tsv` 移除旧 `压缩包目录 -> Archive contents` 词条并把读取压缩包目录相关英文统一为 `Reading archive listing…`/`Reading archive listing`，`update-localization.ps1` 重建 `ui/LocalizationStrings.ahk`；`test-preview-cache-fixes.ahk` 旧词条移除断言加入 `压缩包目录`；`test-preview-cache-fixes-ui.ps1` 中/英文用例新增 Tree 控件 Name 断言。剩余 `List archive contents (list, read-only, limit entries)` 为 CLI `list` 命令文档说明，不是预览视图/UIA 名。
  3. **O4 预览密码 UI 测试顺序 flake**：根因是 `PreparePreviewPasswordLibrary` 会把剪贴板文本作为“上次密码”候选，前序 UI 套件残留剪贴板使密码库分支从“无可用密码”变为“未命中（已试 1 条）”，`bothBranches` 断言缺 `No password available in the library`；修复 `test-preview-password-ui.ps1`：每个工作区/用例启动前清空剪贴板、预览与弹窗定位限定本测试工作区进程窗口（不再全局找 `PreviewViewLabel`）、分别等待 `No password available in the library` 与 `No match in the password library` 两分支并输出缺失诊断；不改变产品剪贴板候选行为。
- 宿主验证（最终包 `Releases\SmartZip_4.15.56`，隔离 `LOCALAPPDATA`/`TEMP`）：`run-regression quick` **7 suites / PASS=158 / FAIL=0 / SKIP=0**；`test-detect` **20/20**（新增 4 CASE：同目录完整主卷旁 PK\x07\x08 孤儿 `.z01` detect 139–148ms、孤立 `.z01` 缺主卷 143ms、损坏 `.partN.rar`/`.7z.001`/非 PK 大 `.z01` + 改后缀完整 zip 189ms、`x` 孤儿 `.z01` 519ms 快速失败 0 产物）；`test-embedded` 扫描 **total=39 fail=0**（新增 `orphan_split.z01` `failure=split-part` 0ms）、切片 20/20、E2E **57/57**；`test-rar-fallback` **7/7**；`test-cli-agent` **10/10**（version 4.15.56 build 171，7-Zip 26.05 ZS v1.5.7 R1）；`test-vault-priority` **4/4**。O1 同夹具前后对比：4.15.55 32MB 孤儿/损坏 `.z01` `detect` 13385ms / `embedded.failure=damaged` / “ZIP 偏移 4 损坏”，4.15.56 333ms / `split-part` / 分卷缺主卷或损坏（`o1-before-after.txt`）。
- VM `SmartZipTest11`（最终包，隔离根/合成夹具；结束后清理 `C:\SmartZipCleanupTest`、真实 PreviewCache 483→483、无测试进程并 `Stop-VM -Save`=Saved）：`selftest-ui` **26/26 PASS**、`test-i18n-ui` **26/26 PASS**（英文新增内容页无中文残留）、`test-preview-cache-fixes-ui` **10/10 PASS**（中文/英文 Tree 控件 Name 分别为 `预计解压结构` / `Planned extraction structure`，OBS 缓存 483→483）、`test-preview-auto` **25/25 ok=True**；`test-preview-password-ui` 在顺序阶段后（修正测试脚本注释 `;`→`#` 的 PS5 解析错误后）连续 3 次、每次启动前 `Set-Clipboard` 注入合成残留文本，**3/3 PASS**（P4 each `bothBranches=True cjk=False suffix=True windows=2 hasLibraryEmpty=True hasDialogMiss=True sawBoth=True`；P5 加密关闭 exitMs=562/1270/558 leftover=0；P5 普通 exitMs=227/921/229 leftover=0；OBS 缓存 483→483），见 `evidence/release-4.15.56/`。覆盖说明：本轮按“小改动相关+quick”，未重跑全量 selftest/headless/全部 UI/notify 套件；O1 影响面由 quick+detect+embedded+rar-fallback 覆盖，O2 由 preview-cache-fixes-ui+i18n-ui+selftest-ui 覆盖，O4 由密码 UI 连续运行覆盖。
- 构建与部署：`Releases\SmartZip_4.15.56`，zip SHA-256 `3E1F07F43CA9BBD2A1D9A16F2F5751879E023979010F246E9B3F9284041BABEA`；`SmartZip.exe` `58207D94C86EF391CF6C013BC7BB2A3A369A7841C81ABAED7991582BDA5E564B`（FileVersion 4.15.56.0 / ProductVersion 4.15.56，buildTime 2026/12/27 20:50:00）、`SmartZip.Settings.exe` `066F3DA6A68209D6813FF3920286EB66F1FCBC4D3A9A73EFB1A7B8773552DBA0`、`Contextmenu.exe` `B0AA4670...`（保持 3.5.0.0/4.15.0）。部署 `F:\系统软件\SmartZip`：部署前 watcher 未运行，`stop-real-smartzip.ps1` AFTER remaining=0；备份 `backup_before_4.15.56_20261227_211316`（备份 ini SHA-256 `614F7240CBD1D9B49F5721A2AFCA2A7319F688589E8683C6FB8AD0CEB10A3C62` 与部署前一致）；部署文件逐文件哈希与包一致；主人 `SmartZip.ini` 129 键不变、无缺键/新增，仅 `temp|version` 170→171，保留 `delSource=1,delWhenHasPass=0,delIntermediate=0` 及通知开关 `watchNotifyEnabled=1,watchNotifyStartup=1,watchNotifyExtractStart=1,watchNotifyExtractDone=1`；按 `watchEnabled=1` 恢复 watcher PID **49988**（alive，`mode=realtime realtime=2 polling=0 degraded=`），启动通知按机制拉起隐藏通知宿主 PID **10084**（`--watch-notify ...`），`deployed_process_count=2`（watcher=1、notify=1）、`visible_deployed_windows=0`；watch-state/watch-records 哈希前后一致；真实 PreviewCache 0→0；`info` 退出码 0 version=4.15.56 build=171；编译产物标记 `SplitPartRejectInfo`(5)/`SplitPartHeadValid`(2)/`SplitPartNameKind`(2)/`split-part`(7)/`缺少主卷或分卷已损坏`(4)/`分卷校验`(2)，Settings exe 含 `SmartZip 4.15.56`(2)/`预计解压结构`(16)/`Planned extraction structure`(5)。证据见 `evidence/release-4.15.56/`。
## 4.15.57（build 172）：设置页删除源/中间压缩包选项改为总开关 + 保留粒度

- 背景：4.15.54 的「删除源压缩包」三选一原生 WPF RadioButton 被主人反馈视觉不统一；按主人纠正改为回到「总开关 + 下方粒度选项」的结构：总开关「删除原压缩包和中间产物」，下方两个选项「保留中间产物」「保留原压缩包」（均用与其它设置行一致的 ToggleSwitch 行）。
- 映射（`delSource`/`delWhenHasPass`/`delIntermediate` 兼容不变）：
  - 总开关关闭：三项写 0（`0/0/0`，全部保留），两个子选项置灰禁用且显示关闭；
  - 总开关开启：默认两类都删除（`delSource=1,delWhenHasPass=0,delIntermediate=1`）；
  - 勾选「保留中间产物」：`delIntermediate=0`，保留中间包，原压缩包仍删除；
  - 勾选「保留原压缩包」：`delSource=0,delWhenHasPass=0`，只回收中间产物；两个「保留」选项互斥（同时只保留一类），要全部保留需关闭总开关；
  - 旧配置 `delSource=1,delWhenHasPass=1` 与 `0/1`：总开关显示开启、「保留原压缩包」关闭、按 `delIntermediate` 显示「保留中间产物」，打开设置不改写既有 ini；后端删除逻辑未改。
- 代码与测试：`ui/SettingsWindow.cs` 重写 `DeleteSourceCard`（隐藏兼容字段 `delSource`/`delWhenHasPass`/`delIntermediate` + 三个可见 ToggleSwitch，加载/保存时同步）；`ui/LocalizationExtra.tsv` 新增中英词条并运行 `tools/update-localization.ps1` 重建 `ui/LocalizationStrings.ahk`（1247 条）；`tools/test-settings-switches-ui.ps1` 将原三选一用例替换为总开关/粒度/互斥/旧配置不改写用例（总 26 CASE）。
- 宿主验证：`run-regression.ps1 -Profile quick -Only settings-contract -Package Releases\SmartZip_4.15.57` → **1 suite / PASS=31 / FAIL=0**（`evidence/release-4.15.57/quick-settings-contract.log`、`quick-summary.json`）。
- VM `SmartZipTest11`（最终包，隔离根/合成配置；结束后清理 `C:\SmartZipCleanupTest`、真实 PreviewCache 483→483、无测试进程并 `Stop-VM -Save`=Saved）：`test-settings-switches-ui.ps1` **26/26 PASS**（总开关加载默认粒度、旧卡片移除、三行说明完整显示、总开关关/开映射、保留中间/保留原互斥与基线恢复、旧 1/1 与 0/1 不改写 ini、原有开关矩阵与行为联动）；`test-i18n-ui.ps1` **26/26 PASS**（中英文界面无残留中文，新增词条完整）；同次阶段用 4.15.56 旧包与 4.15.57 新包各截取中/英文设置区域截图核对（`evidence/release-4.15.57/settings-delete-source-before-zh.png` / `before-en.png` / `after-zh.png` / `after-en.png`）。
- 构建与部署：`Releases\SmartZip_4.15.57`，zip SHA-256 `C9507B6553124F84ACBC8E0CC29F705CE9A1B43B84D6746949D4543FF0E02BCF`；`SmartZip.exe` `C042ADEBABFB05B27CC862EE924C7318B2BB0D315D02E9CD6A268B4B9A850655`（FileVersion 4.15.57.0 / ProductVersion 4.15.57，buildTime 2026/12/27 22:10:00）、`SmartZip.Settings.exe` `80CAB9434B9ACF4906992583FEFD81A7000C665C864DA0A83B857D63653E8406`、`Contextmenu.exe` `B0AA4670...`（保持 3.5.0.0/4.15.0）。部署 `F:\系统软件\SmartZip`：优雅关闭部署前打开的设置窗口/任务列表窗口/watcher/通知宿主，`AFTER remaining=0`；备份 `backup_before_4.15.57_20261227_221439`（备份 ini SHA-256 `68DF7C7C3C1F2E9BCFAB2D3C753A987B127093EEBF9AC2E110E4E0914788C9BD` 与部署前一致）；部署文件逐文件哈希与包一致；主人 `SmartZip.ini` 129 键不变、无缺键/新增，仅 `temp|version` 171→172，保留 `delSource=1,delWhenHasPass=0,delIntermediate=0` 与通知开关 `watchNotifyEnabled=1,watchNotifyStartup=1,watchNotifyExtractStart=1,watchNotifyExtractDone=1`；恢复 watcher PID **51380**（alive，`mode=realtime realtime=2 polling=0 degraded=`）与隐藏通知宿主 PID **7288**（`--watch-notify ...`），`deployed_process_count=2`（watcher=1、notify=1）、`visible_deployed_windows=0`；watch-state/watch-records 哈希前后一致；真实 PreviewCache 0→0；`info` 退出码 0 version=4.15.57 build=172；Settings exe 标记 `SmartZip 4.15.57`(2)/`删除原压缩包和中间产物`(2)/`保留中间产物`(4)/`保留原压缩包`(9)/`Keep intermediate archives`(4)。证据见 `evidence/release-4.15.57/`。
