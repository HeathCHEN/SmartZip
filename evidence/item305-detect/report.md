# 统一检测模块 + AI 无头 `detect` 命令（candidate63 / build 110）

## 改动摘要

- 新增 `ArchiveDetect.ahk` 统一检测/探测模块，收敛原分散在 `SmartZip.ahk` / `EmbeddedArchive.ahk` 的检测逻辑，原有内部流程改为调用模块（保持行为）：
  - 分卷组识别与整组完整性：`ArchiveDetect.Volumes`/`InspectSplit`/`BuildVolumeGroups`（原 `ArchiveVolumes`/`InspectSplitVolume`/`BuildVolumeGroups`；`SmartZip.ahk` 保留薄包装，解压、嵌套、检查、列目录、计划等调用统一走模块）。
  - 真实内容格式识别：`MagicFormat`/`IsArchiveFile`（含改错后缀、MP4+ZIP 尾部目录；细化 RAR4/RAR5 标签）；`SmartZip.IsArchiveFile` 改为委托模块。
  - 内嵌/隐藏压缩包探测：`ProbeEmbeddedInfo` 复用 `EmbeddedArchive.NativeAtZero`/`Probe`；`ProbeForExtraction` 收敛原 `ProbeEmbeddedArchive` 的公共决策（原生 0 偏移快路径、后缀伪装、非压缩后缀原生包），原流程日志/embedded 结果保持不变。
  - 完整性校验：`PrepareVerify`/`TestIntegrity`/`ApplyVerifyInfo` 与原 `CheckArchiveItem` 共用，保留消息/阶段/`checks` 输出。
  - 目录/编码/乱码探测：`ReadListing`/`EncodingSummary` 复用 `ArchivePreview.ReadListingFor`；列表命令改用统一 `ReadListing`。
  - 解压空间预检：`SpaceSummary` 复用 `PrecheckScan`/磁盘空间计算，原 `PrecheckExtraction` 改为调用该摘要。
- 新公共无头只读命令 `detect`：
  - 用法：`SmartZip.exe detect [--result=json] [--password=...] [--code-page=N] [--verify=on] [--encoding=on] [--precheck=on --precheck-dir=dir] [--deep=on] 路径...`
  - 始终输出 JSON 到 stdout（`--result` 同时写同一份文件）；`items[]` 按输入路径顺序逐项返回，不去重。
  - 核心字段：`isArchive`/`format`/`extensionLooksArchive`/`extensionMismatch`/`renamed`/`fakeExtension`、`split`（`isVolume`/`complete`(null)/`kind`/`first`/`presentVolumes`/`expectedVolumes`(null)/`missing`/`zero`/`reason`/`contentFormat`/`headerEncrypted`/`needsMoreVolumes`）、`embedded`（`found`/`format`/`offset`/`end`/`endKnown`/`encrypted`/`candidates`/`damaged`/`failure`/`reason`；分卷成员 `skipped-volume`；干净原生包不重复报内嵌）。
  - 可选检查：`--verify=on` 返回 `verify` 完整性摘要；`--encoding=on` 返回 `encoding` 乱码/UTF-8 自动重试结果；`--deep=on` 返回 `nested` 名称像压缩包的嵌套条目（只读、不解包）；`--precheck=on` 返回 `precheck` 预计大小/同名冲突/目标盘与临时盘空间。
  - 状态/退出码：单项/顶层 `status` 为 `ok`/`partial`/`failed`（普通文件或伪后缀也可能 `ok`，看字段；分卷不齐/内嵌损坏/`--verify` 失败/`--precheck` 不足为 `partial`；不可读等为 `failed`）；退出码 0 全部 ok，1 任一项 partial/failed，2 参数/缺失输入/非法 precheck-dir/已有 result 等，3 结果文件写入失败。
  - 不弹窗、不写任务日志、不更新上次密码/密码库/ini 设置、不把密码写入 stdout/result；`--password` 仅在内存中用于本次读取/校验。
- `ui/ArchivePreview.ahk` 构造函数初始化 `detectedCodePage`，保证无 GUI 连接时复用目录解析不报属性缺失。
- 文档同步：`packaging/SmartZip-Agent.md`（仓库 + 部署目录）新增 `detect` 命令/选项/JSON 字段示例/退出码/示例/坑并更新版本标题；设置窗口「命令行参考」页面新增「检测与探测（无头）」分组与 5 条 `detect` 示例，更新 AI 集成/结果 JSON/无头安全/串联命令提示和「复制调用指南」；`README.md`、`ini.md`、`packaging/更新说明.txt` 同步。
- 版本：`4.14-candidate63` / build `110`。

## 测试（定向，不跑全量回归）

1. 主机隔离工作区 `tools/test-detect.ps1` — **9/9 PASS**（`host-detect-test.log` / `host-detect-console.log`）：
   - `doc_covers_detect_command_and_schema`：包内 `SmartZip-Agent.md` 覆盖 `detect`、`--verify/--encoding/--precheck/--precheck-dir/--deep`、`expectedVolumes`、`skipped-volume`、`extensionMismatch`、`items[]` 等。
   - `info_lists_detect`：`info` build=110，`commands`/`headlessCommands` 含 `detect`。
   - `detect_core_formats_suffix_and_embedded`：普通 ZIP、改错后缀 `.mp4` 真 ZIP、伪 `.zip` 文本、普通文本、4096 偏移 MP4+ZIP、2.5MB 大偏移+64KB 外尾部内嵌 ZIP 均正确识别；退出 0。
   - `detect_split_complete_missing_onlyfirst_zero`：完整 6 卷（含选后续 `.003` 归一到第一卷）、缺中间卷（`missing=gap.zip.003`、`expectedVolumes=6`、partial）、仅首卷（partial、`expectedVolumes=null`、分卷不齐全）、空卷（partial、分卷为空）。
   - `detect_batch_result_and_exit_codes`：批量 6 路径顺序正确、`--result` 与 stdout 一致；缺失输入/无效选项/不存在 `--precheck-dir`/已有 `--result` 均退出 2，拒绝写入目录退出 3 且 stderr 说明。
   - `detect_verify_encoding_deep_precheck`：`--verify` 通过/无密码加密失败/缺卷失败/带密码通过；`--encoding` 普通包无乱码、mojibake 文件名 `garbled=true`、加密无密码不可读、带密码可读、`--code-page=936` 回显；`--deep` 列出 `inner.zip` 条目（size/formatHint）；`--precheck` 空间足够/同名冲突计数/目标目录回显。
   - `detect_password_not_persisted_no_task_log`：全新工作区跑 `--verify --encoding --deep --precheck --password=...`，ini 非空配置不变、无 `SmartZip.log`/`log.txt`/`cmdLog.txt`、无新文件、stdout/result 不含密码、无 `lastPass`/`[password]`。
   - `internal_extract_nested_split_check_list_precheck_regression`：内部流程回归通过——MP4+ZIP 尾部目录自动解压（结果 embedded 偏移 4096 + 日志偏移）、改错后缀 `.mp4` 解压、`outer.zip -> inner.zip` 嵌套解压、缺中间卷/仅首卷即停并给出分卷原因、21MB 随机包触发 `--precheck` 预检解压、`t --result` checks（缺卷/普通包/加密密码）、`list`（普通包/MP4+ZIP 尾部目录/缺卷失败）。
   - `no_gui_or_background_processes_left`：无残留进程。
2. 上一轮 CLI 回归 `tools/test-cli-agent.ps1`（按新版本/文档更新 build 110 与 detect 覆盖）— **9/9 PASS**（`host-cli-agent-regression.log`）。
3. Win11 测试机 `SmartZipTest11`：
   - `tools/test-detect.ps1` 同脚本 VM 运行 — **9/9 PASS**（`vm-detect-test.log`；含内部流程回归）。
   - `tools/test-cli-reference-ui.ps1` 定向 UI 测试 — **7/7 PASS**（`vm-cli-reference-ui.log`）：浅/暗主题 8 个分组/22 项文案/31 个命令示例无横向裁剪、长命令换行、820px 窄窗 15 个换行、纵向滚动、搜索设置、复制按钮反馈与剪贴板 34842 字符（含 28667 字符最新 `SmartZip-Agent.md` 全文与 detect 示例）、暗色复制反馈；截图见 `shots/`（含 `cli-ref-light-detect.png`、`cli-ref-dark-detect.png`、安全说明/复制反馈等）。
- 样例输出：`sample-detect-batch.json`、`sample-detect-clean.json`、`sample-x-movie.json`、`sample-x-nested.json`、`sample-check.json`。

## 构建与部署

- 构建：`.\build.ps1 -NoDeploy -IniSource .\packaging\ci.ini`；`build` 与 `Releases\SmartZip_4.14-candidate63` exe 哈希一致。
- 发布包：`Releases\SmartZip_4.14-candidate63.zip` SHA256 `220E41FB7353A6D67A676B231B2FFDEFBB1B3E821216493ED9072A23528A0126`。
- 部署到 `F:\系统软件\SmartZip`（`deploy-run.log`、`deploy-verify.txt`）：
  - `SmartZip.exe` SHA256 `3C6B45E1ECED9A9220A418D705577F613711FE530B1E71C3662E20E593A49844`（与包一致）。
  - `SmartZip.Settings.exe` SHA256 `1C8C5F3766DF4569A2D73BA0462496F1ED954AAE3013D23A8D704A60E001147F`（与包一致）。
  - `Contextmenu.exe` SHA256 `C5A9C7AE9423C34F89F574C3E2C844B1DEC5C01FFB7359FFC71D4F1F4F592BE5`。
  - `SmartZip-Agent.md` SHA256 `1FBC75641C3B7899D26F8F1A42DB8BAEFBE0CB1B624BAB9B1E1D6EB9D93B6704`（与仓库一致）。
  - 备份目录：`F:\系统软件\SmartZip\backup_before_4.14.0_20261222_212640`。
  - 主人 ini：仅 `[set] version 109 -> 110`，无旧 key 缺失/额外新增，其余设置保留。
  - 部署前优雅停止真实 watcher（旧 PID 10636，当时无打开的设置窗口；`deploy-stop.log` 剩余 0）；部署后恢复 watcher PID `16676`（`watcher-restored.txt`，`mode=realtime realtime=2 polling=0`），`watch-state.txt`/`watch-records.txt` 哈希前后不变。
  - 部署后 `F:\系统软件\SmartZip\SmartZip.exe info` 冒烟：退出 0，`version=4.14-candidate63 build=110`，`headlessCommands` 含 `detect`（`deployed-info.json`）。
