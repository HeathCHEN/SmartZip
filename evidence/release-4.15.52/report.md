# SmartZip 4.15.52（build 167）预览 / 缓存 /「上次实际结果」12 项修复与部署证据

- 日期：2026-12-27
- 分支：`HeathCHEN/cleanup-conservative`（基线 `dd37875` 4.15.51 / build 166）
- 依据：`evidence/audit-4.15.51/report.md` 确认的 12 个问题（P2 7 项、P3 5 项）
- 被测/发布包：`Releases\SmartZip_4.15.52`
  - `SmartZip_4.15.52.zip` SHA-256：`DB351B1036B7FFFE6C3B81A0CBDBAA14C51BD1F952841E5395D528E06D13D20C`
  - `SmartZip.exe` SHA-256 `82E701FEF1C125C051901779B923878759A3E18B460CEAA4FEA38BA07EEB5894`（FileVersion 4.15.52.0 / ProductVersion 4.15.52）
  - `SmartZip.Settings.exe` SHA-256 `22E0F87D33655F866FEB4585EF99A0216AB65CC5A8ECE1A4D9AA63A31AA85E10`
  - `Contextmenu.exe` SHA-256 `B0AA467084A206BA0063E55677FE8ECB00D237B4CB1B38AD719230F7B8C54736`（保持 3.5.0.0 / 4.15.0）
- 测试隔离：所有宿主与 VM 测试均使用合成缓存/密码库/主密码/压缩包，入口统一走 `tools/isolate-test-env.ps1`；真实 `%LOCALAPPDATA%\SmartZip\PreviewCache` 前后 0→0（宿主）与 483→483（VM）；未读取或修改主人真实配置/密码库/压缩包。

## 1. 12 项旧 / 新行为

| # | 问题 | 旧行为（4.15.51） | 新行为（4.15.52） | 改动位置 |
| --- | --- | --- | --- | --- |
| 1 | watcher `.解压中` 结果缓存键 | 缓存键与正文 `path=` 落在 `watchA.zip.解压中`，还原原名后预览永远命中不了 | `RecordTaskResult` 取原始源路径（`DisplayArchivePath`，并剥离 `.解压中`），用实际文件指纹计算；`PreviewCacheFile` 支持原路径暂时不存在时按已知指纹定键。还原原名后预览默认显示「上次实际结果」 | `src/SmartZip/Tasks.ahk`、`modules/PreviewCache.ahk` |
| 2 | 分卷指纹只覆盖主卷 | 只指纹化传入单个文件；删除/替换 `.002` 仍命中旧树/结果缓存 | `PreviewFileHash` 通过 `ArchiveDetect.Volumes` 展开整组：主卷原算法 + 其余各卷大小/mtime/首尾抽样 hash + 缺失卷/空卷标记；单卷保持 4.15.51 原算法兼容旧缓存 | `modules/PreviewCache.ahk` |
| 3 | 缓存上限 0=不限制失效 | `"0" || 默认` 在 AHK v2 中为假，回退 200/30/200 | 用 `IniIntDefault` 仅空值回退默认；0 表示不限制；负数按 0 处理；正数上限逻辑不变 | `modules/PreviewCache.ahk` |
| 4 | 部分探测树写 t2 且上限不在失效键 | 达到嵌套/候选上限仍写 t2；调大 `previewMaxNested` 后继续命中旧部分树 | t2 头写入 `previewAutoProbe/previewMaxNested/previewMaxProbeCandidates/previewMaxEmbeddedProbes/previewMaxProbeBytes/previewPasswordBudgetSec/previewPageSize/previewMaxTreeCacheNodes` 与 `partial=0`；读取逐项校验；达到嵌套上限/候选截断/超大跳过/损坏/超时/解出失败等不完整结果拒绝写缓存 | `ui/ArchivePreview/Cache.ahk`、`Probe.ahk` |
| 5 | 英文设置预览恒中文 | `Core.ahk` 未向预览窗口传语言，标题/控件/AHK 动态摘要恒中文 | 预览连接传 `ini.language`；补齐预览 AHK 摘要/提示/进度/探测状态/缓存/结果视图英文资源与 `LocTrFormat`；`SizeText`/`FormatBytes` 英文模式用 `B`；中文 Windows 隐藏控件自动化名 `减少/增加` 也入词表。VM `language=en` 普通预览与后台探测预览 CJK 计数均为 0 | `ui/ArchivePreview/Core.ahk`、`LoadTree.ahk`、`Probe.ahk`、`Cache.ahk`、`ui/Localization.ahk/.cs`、`LocalizationExtra.tsv`、`LocalizationStrings.ahk`、`ui/ToolWindows.cs`、`src/SmartZip/Copy.ahk` |
| 6 | 多源切换卡在空结果视图/按钮状态 | `select` 不重置窗口级 `userChoseView`，无结果包仍停在视图 3 且「智能解压」禁用；「全选」在无勾选条目时启用 | `select` 切换源包重置 `userChoseView`，无 `lastResult` 自动回落预计结构；结果视图发送 `canExtract=this.canExtract`；「全选」仅在存在可勾选条目（`EntryPath` 非空）时启用 | `ui/ArchivePreview/Core.ahk`、`LoadTree.ahk`、`ui/ToolWindows.cs` |
| 7 | r2 与主密码轮换脱节 | 轮换后当前新主密码被判错；旧主密码仍可解密旧 r2 并显示旧条目 | r2 头增加 `vault=<当前密码库盐 id>`；读取时比对当前 vault id（旧 r2 无 `vault=` 时用密文自带盐 id 比对）：不一致返回 `stale-vault`，预览显示「此缓存由旧密码库加密，已失效；请重新解压…」并回落实时结构，不再弹密码库解锁框；旧主密码不可解，不写回当前凭据。兼容同 vault 的旧 r2 | `modules/PreviewCache.ahk`、`ui/ArchivePreview/Cache.ahk`、`ui/ArchivePreview/LoadTree.ahk`、`ui/LocalizationExtra.tsv` |
| 8 | 包内目录视图「预览内层」禁用 | `isArchive` 写死 `viewMode=1`，视图 2 内层压缩包变 leaf | 条件改为 `viewMode != 3 && IsArchiveNode(node)`（渲染与后台节点替换两处） | `ui/ArchivePreview/LoadTree.ahk`、`Probe.ahk` |
| 9 | 取消 r2 解锁后二次弹同解锁框 | 取消只记 `actualResultLocked`，密码阶段 `PreparePreviewPasswordLibrary` 重置 `vaultPrompted=false` 再弹一次 | 取消/失败 r2 解锁时置 `zip.vaultPrompted=true`；预览初始化不再覆盖已有提示状态；随后直接走手动压缩包密码入口 | `ui/ArchivePreview/Cache.ahk`、`src/SmartZip/SettingsRuntime.ahk` |
| 10 | 超大 r2 写入成功但恒 corrupt | Seal 无上限，Parse 对拼接 base64 有 4,000,000 字符上限且大正文跨段正则会 PCRE 错误 | 新增 `PreviewActualResultFitText`：封存前按 2,999,000 UTF-8 字节上限裁剪条目并置 `truncated=1`（4000 条长路径样本裁剪为 3770 条并可读回）；`PasswordVault.Seal` 超限抛错拒绝写出；`PasswordVault.Parse` 改逐行扫描避免大清单正则异常，4,000,000 字符上限保持 | `modules/PreviewCache.ahk`、`PasswordVault.ahk`、`src/SmartZip/Tasks.ahk` |
| 11 | 清理/裁剪遗留 `.tmp.<pid>` | 只匹配 `preview_*.cache`，崩溃残留 `preview_*.cache.tmp.<pid>` 永不清理 | `PreviewCacheClear`/`Trim` 额外清理非当前进程的 `preview_*.cache.tmp.*`；Clear 计数包含这些文件，当前进程正在写的临时文件保留 | `modules/PreviewCache.ahk` |
| 12 | 达到嵌套上限仍写「未发现内藏压缩包」 | `probeLimit/probeSkipBig/probeDamaged/probeTruncated` 未进内藏状态；摘要只在 UI 丢弃的 progress detail | `EmbeddedSkipCounts` 合并通用 limit/size/damaged 计数；`AddDeeperCandidates` 达到嵌套上限时记数并记录对象；结构性未检查（limit/size/damaged/truncated）基础文案改为「内藏压缩包未完全检查」等并带「超过嵌套上限」计数与对象示例；`FinishProbe` 把未完全展开摘要写入主提示区 | `ui/ArchivePreview/Probe.ahk`、`Steps.ahk`、`ProbeExpand.ahk`、`ui/LocalizationExtra.tsv` |

### 安全属性保持

- r2 仍由 `PasswordVault.Seal`（PBKDF2-HMAC-SHA256 600000 + AES-256-GCM，16 字节盐/12 字节随机 nonce/16 字节 tag）密封；`vault=` 头只含非秘密盐标识，密文格式、随机 nonce、AAD 未弱化；磁盘扫描仍无源路径/包内文件名/主密码/压缩包密码明文。
- 未开保护不写密码任务缓存；保护开启但无可用凭据仍跳过写入绝不明文回退；加密/用过密码的包继续拒绝写 t2/v2 明文树/目录缓存；旧 `r1` 明文兼容；保护关闭时旧 r2 仍优雅提示无法解密且不泄露。
- `PasswordVault.Parse` 逐行解析保持原有 `version=1/mode=ask|restart/dataN` 校验与 4,000,000 base64 上限；旧密码库文件读取路径经现有 `test-result-cache-vault` 24/24 回归验证。

## 2. 改动文件

- 产品：`modules/PreviewCache.ahk`、`PasswordVault.ahk`、`src/SmartZip/Tasks.ahk`、`src/SmartZip/SettingsRuntime.ahk`、`src/SmartZip/Copy.ahk`、`ui/ArchivePreview/Core.ahk`、`LoadTree.ahk`、`Cache.ahk`、`Probe.ahk`、`ProbeExpand.ahk`、`Steps.ahk`、`ui/Localization.ahk`、`ui/Localization.cs`、`ui/LocalizationExtra.tsv`、`ui/LocalizationStrings.ahk`、`ui/ToolWindows.cs`。
- 版本/文档：`SmartZip.ahk`（4.15.52 / build 167 / 4.15.52.0）、`README.md`、`ini.md`、`packaging/使用说明.txt`、`packaging/SmartZip-Agent.md`、`packaging/更新说明.txt`、`packaging/ReleaseNotes.en.txt`、`docs/cleanup-conservative.md`、`docs/regression-test-plan.md`。
- 测试：新增 `tools/test-preview-cache-fixes.ahk`、`tools/test-preview-cache-fixes.ps1`（登记 quick/headless/full，26 CASE）、`tools/test-preview-cache-fixes-ui.ps1`（登记 ui/full，10 CASE）；`tools/run-regression.ps1` 登记两个套件。
- 证据：`evidence/release-4.15.52/*`（含 `deploy-4.15.52.ps1`、部署校验、宿主/VM 汇总与原日志、`ui-shots/*.png`）。

## 3. 测试结果

### 宿主（隔离 `LOCALAPPDATA`/`TEMP`）

- `run-regression.ps1 -Profile quick`：**6 suites / PASS=143 / FAIL=0 / SKIP=0**（`quick-run.log`、`quick-summary.json`）：
  - pipeline-unit 9、settings-contract 31、pipeline-matrix 42、probe-policy 11、result-cache-vault 24、新增 preview-cache-fixes 26。
- 新增 `test-preview-cache-fixes.ps1`（26/26 PASS，`preview-cache-fixes-summary.log`）覆盖：
  - 分卷指纹：第二卷内容/大小/mtime/第三卷变化均失效、第二卷缺失失效、从任一成员进入均覆盖整组、单卷指纹与旧算法一致（6 例）；
  - 缓存上限：maxFiles/maxDays/maxMB=0 均不限制、空值回退默认 200、正数上限生效（6 例）；
  - 清理/裁剪：Clear 删除 cache+tmp 且 cleared=2、Trim 删除旧残留 tmp 同时保留正常缓存与当前进程 tmp（2 例）；
  - r2 轮换：`vault=` 头写入、同 vault 正确/错误密码、轮换后旧主密码/新主密码/新凭据均 `stale-vault` 无 meta、无 `vault=` 旧 r2 同 vault 可读/轮换失效（4 例）；
  - 超大 r2：裁剪到上限并 truncated、写后可读回（3770 条）、直接 Seal 超限拒绝（3 例）；
  - 状态策略与本地化：limit/size 未检查计数+对象示例、新增中文/英文模板存在（3 例）；
  - `.解压中` 源路径：CLI 解压后 r1 缓存键与 `path=` 均为还原后的原路径、正文无 `.解压中`（1 例）；
  - 真实 PreviewCache 未触碰 before=0 after=0（1 例）。
- `test-cli-agent.ps1`：**10/10 PASS**（`info` version=4.15.52 build=167，`cli-agent-summary.log`）。
- `test-vault-priority.ps1`：**4/4 PASS**（`vault-priority-summary.log`）。

### VM Win11 `SmartZipTest11`（`tester` 交互桌面，独立隔离根 C:\SmartZipCleanupTest）

- 新增 `test-preview-cache-fixes-ui.ps1`：**10/10 CASE PASS**（`preview-cache-fixes-ui-harness.log`、`ui-shots/fix-*.png`）：
  - `ui_archive_switch_after_manual_view_falls_back_to_live_structure`：A 默认上次结果、结果视图「智能解压」启用、「全选」禁用；手动切视图后切 B 回落预计结构并显示 `b.txt`；
  - `ui_preview_inner_enabled_in_archive_view`：预计结构和包内目录视图内层 `one.zip` 均启用「预览内层」并提示可预览内层；
  - `ui_tree_cache_invalidates_on_probe_limit_change_and_skips_partial`：`previewMaxNested=1` 时无 t2（partialNotCached=True）且提示「超过嵌套上限」；改 30 后重新探测并写出含 `previewMaxNested=30` 等头字段、3 个 N 节点与 `deepA.txt/deepB.txt` 的 t2；
  - `ui_cancel_cache_unlock_does_not_reprompt_same_vault`：取消 r2 解锁后不再弹同解锁框，直接进入手动压缩包密码框，无 token 泄漏、保留加密保存提示；
  - `ui_rotated_vault_old_r2_invalidated_with_notice`：轮换后打开旧 r2 无解锁框、无 token、提示旧密码库缓存已失效、回落实时预计结构；
  - `ui_r2_cache_with_protection_off_shows_locked_notice`：保护关闭旧 r2 仍提示无法解密并回落实时结构；
  - `ui_english_preview_has_no_untranslated_chinese` 与 `ui_english_preview_probe_has_no_untranslated_chinese`：`language=en` 普通预览与后台探测预览 CJK 计数均为 0；
  - `ui_watcher_extract_result_cache_reachable_from_preview`：watch 自动解压后缓存键/`path=` 为原路径、无 `.解压中`、预览默认显示上次实际结果且无实时结构提示；
  - `ui_multivolume_cache_invalidated_when_second_volume_changes`：移除 `.002` 后不显示旧缓存树/不显示 `payload.bin`，提示压缩包不完整；
  - `OBS|real_preview_cache_untouched|before=483 after=483`。
- 既有 `test-result-cache-vault-ui.ps1`：**10/10 CASE PASS**（`result-cache-vault-ui-harness.log`）。
- 既有 `test-preview-auto.ps1`：**25/25 ok=True**（`preview-auto-summary.tsv/.json`）。
- 既有 `test-preview-layout.ps1`：**5/5 PASS**（`preview-layout.log`）。

## 4. 部署校验（`F:\系统软件\SmartZip`）

证据：`deploy-pre.txt`、`deploy-stop.log`、`deploy-run.log`、`deploy-verify.txt`、`deployed-info.json`、`watch-log-after-tail.txt`。
- 部署前优雅关闭：无运行中部署目录进程（`BEFORE:` 空，`AFTER remaining=0`）；`watch.pid` 残留 26916 已失效（`watcher_running_before=False`），按 `SmartZip.ini` 的 `watchEnabled` 在部署后启动 watcher。
- 备份：`F:\系统软件\SmartZip\backup_before_4.15.52_20261227_170229`；备份 ini SHA-256 `B23E5F07708B61D41D2857A2BA3BCD628603FF0E90323F63FFEAD481CF206108` 与部署前一致。
- 部署文件与发布包逐文件 SHA-256 一致：`SmartZip.exe` `82E701FE...`、`SmartZip.Settings.exe` `22E0F87D...`、`Contextmenu.exe` `B0AA4670...`、README/ini.md/功能说明/SmartZip-Agent 全部 `package_match=True`。
- 版本：`SmartZip.exe` FileVersion 4.15.52.0 / ProductVersion 4.15.52；`info` exit=0 version=4.15.52 build=167 buildTime=2026/12/27 16:55:00；Contextmenu 保持 3.5.0.0 / 4.15.0。
- 主人 `SmartZip.ini` 逐键核对：129→129 键，无缺键/新增键，仅 `temp|version` 由 166 迁移为 167；备份与部署前哈希一致校验通过；未改其他配置值。
- watcher 恢复：新 PID **26920**（alive=True，`mode=realtime realtime=2 polling=0 degraded=`）；`watch-state.txt`/`watch-records.txt` SHA-256 前后完全一致；部署目录仅 1 个 watcher 进程、可见窗口 0。
- 真实 PreviewCache 文件数部署前后 0→0；现有 7-Zip/Assets/SmartZipShell 未改动。
- 编译产物标记核对：`SmartZip.exe` 含 `PreviewActualResultLoad`(3)、`PreviewActualResultSeal`(2)、`PreviewActualResultText`(3)、`TaskResultVaultCredential`(2)、`PreviewCacheTrim`(5)、`PreviewActualResultParseBody`(3)、`PreviewActualResultFitText`(2)、`TreeCacheProbeSettings`(3)、`PreviewCacheTempResidual`(3)；`SmartZip.Settings.exe` 含 `SmartZip 4.15.52`(2)、`上次实际结果已加密保存`(4)、`此缓存由旧密码库加密`(1)。

## 5. 遗留/风险

- 4.15.51 生成的旧 r2 未携带 `vault=` 头：同 vault 仍可解密读取（向后兼容）；主密码轮换后通过密文自带盐 id 判定 `stale-vault` 并忽略，但文件不会立刻删除，由 `PreviewCacheTrim` 按上限淘汰；期间打开预览会显示「此缓存由旧密码库加密，已失效…」提示直到重新解压生成新结果。
- 超大清单写入前裁剪到 2,999,000 UTF-8 字节（样本 4000 条裁剪到 3770 条并标 `truncated=1`），极端情况下失去尾部条目；超过该上限的 `PasswordVault.Seal` 调用（含极少数超大密码库/极端清单）会直接拒绝写入，需要分块格式才能保留更多条目。
- 多卷路径缓存键仍以打开的主卷路径为 key（hash 覆盖整组）；从 `.002` 打开且 `partSkip=0` 时会生成该路径自己的缓存，与 `.001` 不共用（`partSkip=1` 默认禁止后续卷预览）。
- 英文翻译已覆盖预览主流程、结果视图、探测/后台进度、解锁/取消与常见错误文案并通过两个 VM 场景 CJK=0；极少见失败分支（如外部网络密码库超时、7z 异常诊断追加文本）仍可能夹杂未翻译动态片段，后续可继续补词条。
- VM 测试工作目录（`build/vm-41552-final/work`）含合成夹具与测试日志，属构建临时产物（`build/` 已 gitignore）；未使用主人真实素材。
