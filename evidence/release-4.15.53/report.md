# SmartZip 4.15.53（build 168）预览只保留「预计解压结构」与部署证据

- 日期：2026-12-27
- 分支：`HeathCHEN/cleanup-conservative`（基线 `4ba65ae` 4.15.52 / build 167）
- 依据：主人决定移除解压前预览的「包内目录」「上次实际结果」视图/入口，只保留「预计解压结构」，并发布 4.15.53（build 168）
- 被测/发布包：`Releases\SmartZip_4.15.53`
  - `SmartZip_4.15.53.zip` SHA-256：`441FA607A46AE7BF8FEEC12368A0C9004D8BAFC9EEFE72BE5A6EA6000BBDE846`
  - `SmartZip.exe` SHA-256：`460BCD070039DC479C035BD39CA7149506B87A80C075654BDD3B435E7AF99550`（FileVersion 4.15.53.0 / ProductVersion 4.15.53，buildTime 2026/12/27 18:00:00）
  - `SmartZip.Settings.exe` SHA-256：`FEC76717ABF4318E6492599A90AF8A79C5014410CA511292315ED2FEA9E4CEE8`
  - `Contextmenu.exe` SHA-256：`B0AA467084A206BA0063E55677FE8ECB00D237B4CB1B38AD719230F7B8C54736`（保持 3.5.0.0 / 4.15.0）
- 测试隔离：所有宿主与 VM 测试均走 `tools/isolate-test-env.ps1`，使用合成缓存/密码库/主密码/压缩包；真实 `%LOCALAPPDATA%\SmartZip\PreviewCache` 宿主 0→0、VM 483→483；未读取/修改主人真实配置、密码库、压缩包；未触碰/提交 `evidence/realdata-test-4.15.52/`、`setup.inf`、`setup.rpt`。

## 1. 变更内容

### 1.1 UI 变更（下拉是否保留/替换为什么）

- `ui/ToolWindows.cs` 移除 `目录视图` ComboBox 及视图切换事件；窗口顶部改为单个不可下拉的标题标签（`TextBlock`，AutomationId `PreviewViewLabel`，显示「预计解压结构」/英文「Planned extraction structure」），与目标路径同一行，布局保持协调。
- 预览仅保留「预计解压结构」一个视图，不再有「包内目录」「上次实际结果」的入口、按钮、占位或提示；状态协议去掉 `viewMode` 字段（6 项：summary/detail/hint/canView/canUnlock/canExtract）。
- 检查窗口内所有依赖 `viewMode` 的操作：搜索、全选/清除选择/解压选中（含无勾选时解压当前选中条目）、解压此文件、预览内层、直接打开、双击、右键菜单、目标路径、底部提示均只面向预计解压结构树工作；只有预计结构时行为一致且正确。
- 中英文词条同步：`LocalizationStrings.tsv` 移除不再使用的 `包内目录`/`上次实际结果`/`目录视图` 等旧词条；`LocalizationExtra.tsv` 清理旧结果缓存/解锁/实时结果提示词条并更新排除规则失败/无结构/取消探测等提示；重新生成 `ui/LocalizationStrings.ahk`（1199 条）。`SettingsWindow` 的预览菜单项提示改为「用于查看预计解压结构。」、流程步骤描述改为「投影预计解压结构」。

### 1.2 数据流清理

| 项目 | 处理 |
| --- | --- |
| 上次实际结果结果缓存 | 移除 `Tasks.RecordTaskResult`/`TaskResultVault`/`TaskResultVaultCredential` 及 `FinishTask` 调用；移除以 `PreviewActualResult*`（Text/Fits/FitText/Seal/ParseBody/Load）和 `PreviewCacheFile` 的 `pathMayBeMissing`；解压任务不再写 r1/r2 结果缓存，预览不再读取、解锁、弹窗或显示 |
| 预览内结果缓存读取与解密 | 移除 `ArchivePreview/Cache.ahk` 的 `ReadActualResult`/`UnlockedVaultCredential`/`UnlockActualResultCache`、`actualResultNotice/Locked/PromptedPath`、r2 解锁重试与 `vault=` 校验、`HistoryEvidence*` 历史结果证据分支 |
| 包内目录视图 | 移除 `viewMode=2` 的 `source` 模型/切换、缓存键 `tree2`、`statusOnly`、渲染与按钮分支；`ActionDestination` 只使用预计结构目标目录；`Flow.PreviewFlowMeta` 固定预计结构 |
| 预计解压结构 | 保留实时列目录（密码库/手动密码/解锁）、后台展开嵌套/内藏、t2 树缓存与 v2 目录缓存、分卷整组指纹、上限（0=不限制）、清理/裁剪（含旧 r1/r2/t2/v2 与 `.tmp.<pid>`，无需迁移）、加密包不写明文树/目录缓存、中英文界面 |
| 其他 | `Load` 重置 `cacheTreeUsed` 避免多源切换沿用旧缓存命中；`SettingsRuntime.PreparePreviewPasswordLibrary` 恢复 `vaultPrompted := false`；保留 TaskLog、任务记录、密码库保护、`PasswordVault.Seal/Open/Parse` 等无关功能 |

### 1.3 测试变更

- 删除 `tools/test-result-cache-vault.ps1`/`.ahk`、`tools/test-result-cache-vault-ui.ps1` 及 `tools/run-regression.ps1` 中对应条目（避免死测试）；新增 `tools/test-vault-fixture.ahk`（仅合成受保护密码库夹具）。
- 重写 `tools/test-preview-cache-fixes.ahk`/`.ps1`（quick/headless/full，**24 CASE**）：分卷整组指纹、上限 0/空值/正数、旧 tmp 与旧 r1/r2/t2/v2 清理/裁剪、状态策略/词条、普通/`.解压中`/受保护密码库加密解压均不写结果缓存、真实 PreviewCache 未触碰。
- 重写 `tools/test-preview-cache-fixes-ui.ps1`（ui/full，**10 CASE + OBS**）：无视图下拉/无旧入口、预计结构正常、多源切换、内层预览、全选/清除/解压选中/单文件按钮、加密包解压无结果缓存且预览无明文缓存、英文普通/探测预览 CJK=0、t2 部分不缓存与设置变更失效、t2 重开复用、多卷第二卷缺失缓存失效。
- 更新 `tools/selftest-ui.ps1`（U06/U13 不再切包内目录，改为验证预计结构标签/无下拉）、`tools/test-preview-auto.ps1`（移除未使用 `Set-View` 辅助）、`tools/test-i18n-ui.ps1`（英文界面允许固定文件名后缀 `.解压中`）。

## 2. 测试结果

### 宿主（隔离 LOCALAPPDATA/TEMP）

- `run-regression.ps1 -Profile quick`：**5 suites / PASS=117 / FAIL=0 / SKIP=0**（`quick-run.log`、`quick-summary.json`、`preview-cache-fixes-summary.log`）：
  - pipeline-unit 9、settings-contract 31、pipeline-matrix 42、probe-policy 11、preview-cache-fixes 24。
- `test-cli-agent.ps1`：**10/10 PASS**（`info` version=4.15.53 build=168，`cli-agent-summary.log`）。
- `test-vault-priority.ps1`：**4/4 PASS**（`vault-priority-summary.log`）。
- 真实 PreviewCache 宿主前后 0→0。

### VM Win11 `SmartZipTest11`（`tester` 交互桌面，独立隔离根；结束后清理并 `Stop-VM -Save`）

- `test-preview-cache-fixes-ui.ps1`：**10/10 CASE PASS + OBS `real_preview_cache_untouched|before=483 after=483`**（`preview-cache-fixes-ui-harness.log`、`ui-shots/fix-53-*.png`）：
  - `ui_only_projected_view_no_dropdown_and_no_old_entries`：无 `目录视图` ComboBox，`PreviewViewLabel`=预计解压结构，无包内目录/上次实际结果文本/提示；
  - `ui_archive_switch_keeps_projected_structure`：A/B 切换后仍为预计结构且无旧占位；
  - `ui_preview_inner_enabled_in_projected_structure`：`one.zip` 可预览内层并展开 `twoA/twoB/deepA/deepB`；
  - `ui_select_all_extract_selected_and_single_file_actions`：全选 2、清除后禁用、单文件选择后解压此文件/直接打开可用；
  - `ui_encrypted_no_result_cache_and_no_plaintext_preview_cache`：加密包 CLI 解压后缓存 0 文件；预览输入密码后树正常，缓存 0 文件且磁盘扫描无明文 token；
  - `ui_english_preview_has_no_untranslated_chinese` / `ui_english_preview_probe_has_no_untranslated_chinese`：普通/探测英文预览 CJK=0，标签为 Planned extraction structure；
  - `ui_tree_cache_invalidates_on_probe_limit_change_and_skips_partial`、`ui_tree_cache_reused_on_reopen`：limit=1 不写 t2；limit=30 写含上限字段/3 个 N 节点与 deepA/deepB 的 t2；重开命中「来自预览缓存」；
  - `ui_multivolume_cache_invalidated_when_second_volume_changes`：移除 `.002` 后不显示旧树/payload.bin，提示不完整。
- `test-preview-layout.ps1`：**5/5 PASS**（`preview-layout.log`）。
- `test-preview-auto.ps1`：**25/25 ok=True**（`preview-auto-summary.tsv/.json`、`preview-auto-harness.log`）。
- `selftest-ui.ps1`：**26/26 PASS**（含 U06/U13/U25，`selftest-ui.log`）。
- `test-i18n-ui.ps1`：**26/26 PASS**（`i18n-ui.log`）。
- 说明：首轮 VM 自测中有 4 类测试脚本自身问题（`Find-Element` 用错类名、英文断言匹配到树无障碍名、`预览内层` 按钮 `Invoke()` 返回 void、i18n 把英文更新说明里的固定后缀 `.解压中` 当作未翻译中文），修正测试脚本后最终全绿；无产品回归。

## 3. 部署校验（`F:\系统软件\SmartZip`）

证据：`deploy-pre.txt`、`deploy-run.log`、`deploy-verify.txt`、`deployed-info.json`、`watch-log-after-tail.txt`。
- 部署前优雅关闭：原 watcher PID 48048、主宿主 PID 53288、设置窗口 PID 39932 均正常关闭（`AFTER remaining=0`）。
- 备份：`F:\系统软件\SmartZip\backup_before_4.15.53_20261227_183852`；备份 ini SHA-256 `9F7D7DE2DAEE48BC16D39B8D4FB0AFCC18D186B3428BC783DEE0594A478CD07F` 与部署前一致。
- 部署文件与发布包逐文件 SHA-256 一致：`SmartZip.exe` `460BCD07...`、`SmartZip.Settings.exe` `FEC76717...`、`Contextmenu.exe` `B0AA4670...`、README/ini.md/功能说明/SmartZip-Agent 全部 `package_match=True`。
- 版本：`SmartZip.exe` FileVersion 4.15.53.0 / ProductVersion 4.15.53；`info` exit=0 version=4.15.53 build=168 buildTime=2026/12/27 18:00:00；Contextmenu 保持 3.5.0.0 / 4.15.0。
- 主人 `SmartZip.ini` 逐键核对：129→129 键，无缺键/新增键，仅 `temp|version` 由 167 迁移为 168；未改其他配置值。
- watcher 恢复：新 PID **46960**（alive=True，`mode=realtime realtime=2 polling=0 degraded=`）；`watch-state.txt`/`watch-records.txt` SHA-256 前后完全一致；部署目录仅 1 个 watcher 进程、可见窗口 0。
- 真实 PreviewCache 文件数部署前后 0→0；现有 7-Zip/Assets/其他文件未改动。
- 编译产物标记核对：`SmartZip.exe` 含 `TreeCacheProbeSettings`(3)、`PreviewCacheTrim`(4)、`PreviewCacheTempResidual`(3)、`PreviewFileHash`(3)、`PreviewCacheDir`(7)、`ReadTreeCache`(2)、`WriteTreeCache`(2)；不含 `PreviewActualResult`/`RecordTaskResult`/`TaskResultVault`/`ReadActualResult`/`UnlockActualResultCache`（均 0）；`SmartZip.Settings.exe` 含 `SmartZip 4.15.53`(2)、`预计解压结构`(15)。

## 4. 遗留/风险

- 已彻底移除「上次实际结果」结果缓存写入/读取/解密与低层 `PreviewActualResult*` 函数；磁盘上既有的旧 r1/r2 缓存文件不再读取，会在 `PreviewCacheTrim`/`PreviewCacheClear` 时按原有规则删除（不迁移）；旧 view2 树缓存同样只作为孤立 `preview_*.cache` 被清理。
- 预览只支持单一预计结构；若后续需要重新引入其他视图，需要重新设计状态协议、缓存键与 UI 选择器，不能再沿用旧视图分支。
- 未改动 `docs/realdata-testing.md` 引用与 `evidence/realdata-test-4.15.52/`（Tester 正在使用），仅在常规 docs 中记录本次预览收敛。
- VM 测试工作目录已清理并 `Stop-VM -Save`；宿主 `build/` 下的临时测试产物未提交（`build/` 已 gitignore）。
