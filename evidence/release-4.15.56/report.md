# SmartZip 4.15.56（build 171）：第三轮真实素材报告 O1/O2/O4 修复与部署证据

- 日期：2026-12-27
- 分支：`HeathCHEN/cleanup-conservative`（基线 `228d90d` / 4.15.55 build 170）
- 依据：`evidence/realdata-test-4.15.55/report.md`（Tester 第三轮）
- 发布包：`Releases\SmartZip_4.15.56`
  - `SmartZip_4.15.56.zip` SHA-256：`3E1F07F43CA9BBD2A1D9A16F2F5751879E023979010F246E9B3F9284041BABEA`
  - `SmartZip.exe` SHA-256：`58207D94C86EF391CF6C013BC7BB2A3A369A7841C81ABAED7991582BDA5E564B`（FileVersion 4.15.56.0 / ProductVersion 4.15.56，buildTime 2026/12/27 20:50:00）
  - `SmartZip.Settings.exe` SHA-256：`066F3DA6A68209D6813FF3920286EB66F1FCBC4D3A9A73EFB1A7B8773552DBA0`
  - `Contextmenu.exe` SHA-256：`B0AA467084A206BA0063E55677FE8ECB00D237B4CB1B38AD719230F7B8C54736`（保持 3.5.0.0 / 4.15.0）
- 保护：测试均走 `tools/isolate-test-env.ps1` 隔离 `LOCALAPPDATA`/`TEMP`，只用合成夹具与合成密码；未触碰主人真实密码库/压缩包/PreviewCache；UI 只在 VM `SmartZipTest11` 运行，结束清理测试根并 `Stop-VM -Save`；未提交 `setup.inf`、`setup.rpt`。

## 1. 需求与实现方式

### 1.1 O1：孤儿/损坏分卷 detect 快速拒绝（不再整文件慢扫）

- 原因：`.z01/.z02…` 等分卷扩展名文件在 `IsSplitZipPart` 校验拒绝或同目录存在完整独立主卷时不归组，`Detect` 进入通用 `EmbeddedArchive.Probe` 做整文件签名扫描；4.17GB 孤儿 `.z01`（`PK\x07\x08` 数据描述符起头）约 60 秒才返回“ZIP 偏移 4 损坏”。
- 实现（`EmbeddedArchive.ahk`）：
  - 新增 `SplitPartNameKind(name)` 识别 `.z\d\d`、`.partN.rar`、`.0\d{2,}` 数字序号卷、老式 `.[r-z]\d\d`；
  - 新增 `SplitPartHeadValid(f,size)` 判断文件头是否为有效本地文件头/主卷结构（ZIP 本地头/EOCD/ZIP64、RAR4/5、7z 魔数）；`PK\x07\x08` 数据描述符与未知头不算；
  - 新增 `SplitPartRejectInfo(path,f,size)`：分卷扩展名且头部无效时返回 `split-part` 快速拒绝原因“分卷不齐全，停止解压：缺少主卷或分卷已损坏（… 头部不是有效的本地文件头/主卷结构，疑似孤儿或损坏分卷；已跳过整文件内嵌扫描）”；对 `.z01/.z02` 仅对 PK 前缀或 ≥1MiB 文件快速拒绝，保持 `fixes-41554` P2 中与完整单包同目录的 12 字节无关文本 `.z01` 仍按普通文件（`detect` exit 0 / `single`）。
  - `Probe` 在取消检查后、尾部 ZIP 快路径/整文件扫描前调用上述快速拒绝，命中即返回 `failure="split-part"` + `reason`，文件头只读 8 字节，不做整文件扫描；真实有效分卷（PK 本地头）、浏览器重命名分卷、完整改后缀 zip（0 偏移原生整包）、复合包保持原流程。
- 实现（`ArchiveDetect.ahk`）：
  - `Detect` 对显式分卷扩展名且无效头部的文件：若未归组（如完整单包旁的孤儿 `.z01`）直接设置 `embedded.failure="split-part"`、`status="partial"`、错误与原因，跳过 `ProbeEmbeddedInfo` 慢扫；若属于按名归组的“完整”单卷组（如损坏 `.partN.rar`/`.7z.001` 第一卷），则标为不完整/损坏分卷；仅校验分卷组第一卷（后续卷是数据续段，无本地文件头）；孤儿 `.z01` 孤立时原有 `zip-split` 缺主卷快速结果保持不变。
  - `ProbeEmbeddedInfo` 映射 `split-part` 失败并保留原因。
- 实现（`src/SmartZip/Extraction.ahk`）：`ProbeEmbeddedArchive` 对 `split-part` 记录“分卷校验”步骤；`ClassifyEmbeddedFailure` 保留分卷缺主卷/损坏原因，不再改写为“无候选/内嵌包损坏”；`x` 快速失败且 0 产物。
- 测试：`test-detect.ps1` 新增 32MB 合成夹具 4 个 CASE（同目录完整主卷旁 `PK\x07\x08` + 截断本地头孤儿 `.z01`、孤立孤儿 `.z01`、非 PK 大 `.z01`/损坏 `.part01.rar`/`.7z.001` + 完整改后缀 `.z01`、`x` 孤儿 `.z01` 快速失败无产物）；`test-embedded.ps1` 新增 `orphan_split.z01` `split-part` 扫描器 CASE；O1 同夹具 4.15.55 vs 4.15.56 对比见 `o1-before-after.txt`（13385ms→333ms，同样命中旧路径“ZIP 偏移 4 损坏”）。

### 1.2 O2：英文预览 Tree UIA 名称与旧视图词条清理

- `ui/ToolWindows.cs`：预览文件树 `AutomationProperties.SetName(tree, "压缩包目录")` 改为 `"预计解压结构"`；英文界面经 `LocalizationStrings` 映射为 `Planned extraction structure`，屏幕阅读器不再读出已移除的 `Archive contents`。
- 本地化：`ui/LocalizationStrings.tsv` 移除旧 `压缩包目录 → Archive contents` 词条；将 `正在读取压缩包目录…`/`正在读取压缩包目录` 的英文统一为 `Reading archive listing…`/`Reading archive listing`（并清理重复的旧 `Reading archive directory...`）；运行 `tools/update-localization.ps1` 重建 `ui/LocalizationStrings.ahk`（1241 条，旧 key 已移除）。`ui/LocalizationExtra.tsv` 中 `压缩包目录` 均为“读取压缩包目录”正常文案，无旧视图/旧入口词条；剩余 `List archive contents (list, read-only, limit entries)` 为 CLI `list` 命令文档说明，不是预览视图或 UIA 名。
- 测试：`test-preview-cache-fixes.ahk` 旧词条移除断言加入 `压缩包目录`；`test-preview-cache-fixes-ui.ps1` 中文/英文/换包用例新增 Tree 控件 `AutomationProperties.Name` 断言（`预计解压结构` / `Planned extraction structure` 且不含 `Archive contents`/`压缩包目录`）。

### 1.3 O4：预览密码分支 UI 测试顺序/时序稳定

- 根因：`SettingsRuntime.PreparePreviewPasswordLibrary` 会把 Windows 剪贴板文本作为“上次密码”候选；前序 UI 套件在剪贴板留下可读文本后，P4 的密码库分支变成“未命中（已试 1 条）”（提示 `No match in the password library (1 tried), enter it manually or cancel.` + 弹窗），不再出现 `No password available in the library`，导致 `bothBranches=False`；产品行为本身正常（CJK=0、英文提示完整）。
- 修复（仅测试脚本 `tools/test-preview-password-ui.ps1`）：
  - 每个工作区创建/用例启动前调用 `Clear-Clipboard` 清空剪贴板，避免前序套件状态影响；不改变产品剪贴板候选逻辑；
  - `Get-PreviewWindowElement([string]$ws)` 只在本测试工作区进程的顶层窗口里查找 `PreviewViewLabel`，不再全局找窗口，避免顺序执行命中其它套件残留窗口；
  - P4 等待分别收集 `No password available in the library` 与 `No match in the password library` 两分支（最长 30s，失败时保留 `hasLibraryEmpty`/`hasDialogMiss`/`sawBoth` 诊断），最终文本稳定后再断言 CJK/提示后缀。
- 验证：VM 顺序阶段（`selftest-ui`→`i18n-ui`→`preview-cache-fixes-ui`→`preview-auto`）之后，再连续 3 次运行 `test-preview-password-ui`，每次启动前用 `Set-Clipboard` 注入合成残留文本（`AuditResidue99!` / `AnotherResidue55!` / `ThirdResidue77!`），**3/3 PASS**：每次 P4 `bothBranches=True cjk=False suffix=True windows=2 hasLibraryEmpty=True hasDialogMiss=True sawBoth=True`；P5 加密关闭 `exitMs=562/1270/558`、`leftover=0`；P5 普通 `exitMs=227/921/229`、`leftover=0`；真实 PreviewCache `483→483`。

### 1.4 O3 与证据入库范围

- O3（CLI 错误文案仅中文，`language=en` 不影响 CLI、无 `--lang`）：本轮不改，按现状在报告说明；新增发布说明也注明。
- 匿名证据入库：`evidence/realdata-test-4.15.52/`（12 文件）与 `evidence/realdata-test-4.15.55/`（15 文件）纳入提交；本 worker 复扫 28 个文件无 `setup.inf`/`setup.rpt`、无敏感路径/真实名/密码特征（`realdata-evidence-scan.txt`，两目录 tester 的 `anonymization-check.txt` 分别 12/14 行 CLEAN）。

## 2. 测试结果

### 宿主（隔离 `LOCALAPPDATA`/`TEMP`，合成夹具）

- 最终包 `pwsh .\build.ps1 -NoDeploy`：`Releases\SmartZip_4.15.56`，zip SHA-256 见上；`build.log`。
- `run-regression.ps1 -Profile quick`：**7 suites / PASS=158 / FAIL=0 / SKIP=0**（`quick-run.log`、`quick-summary.json`）：
  - pipeline-unit 9、settings-contract 31、pipeline-matrix 42、probe-policy 11、preview-cache-fixes 24、fixes-41554 13、settings-deeplink 28。
- `test-detect.ps1`：**20/20 PASS**（`detect-summary.log`），新增 O1 4 CASE 全过：
  - `detect_orphan_z01_pk0708_near_complete_main_fast_reject`：单传 146ms、主卷+分卷同传 153ms；`z01=partial/single/split-part/off0/cand0`；同目录完整主卷仍 `ok/single`；plan groups=2 不误归组；
  - `detect_orphan_z01_isolated_missing_main_still_fast`：143ms，`partial/zip-split/complete=false/missing=orphan.zip`；
  - `detect_damaged_split_parts_quick_reject_keeps_renamed_zip`：189ms，损坏 `.z01`/`.part01.rar`/`.7z.001` 均 partial；完整改后缀 `.z01` 仍 `ok/ZIP/renamed=True/emb=none`；
  - `x_orphan_z01_fast_fail_no_outputs`：519ms，`failed`、原因含“缺少主卷或分卷已损坏”、0 产物。
- `test-embedded.ps1`：扫描 **total=39 fail=0**（含 `orphan_split.z01` `failure=split-part` 0ms）、切片 20/20 可解压、入口 E2E **57/57**（`embedded-summary.log`）。
- `test-rar-fallback.ps1`：**7/7 PASS**（`rar-fallback-summary.log`）。
- `test-cli-agent.ps1`：**10/10 PASS**（`cli-agent-summary.log`，`info` version=4.15.56 build=171，7-Zip 26.05 ZS v1.5.7 R1）。
- `test-vault-priority.ps1`：**4/4 PASS**（`vault-priority-summary.log`）。
- O1 前后对比（同一 32MB 孤儿/损坏 `.z01` 夹具，旧包 `Releases\SmartZip_4.15.55` vs 新包 `Releases\SmartZip_4.15.56`）：旧 `13385ms / status=partial / embedded.failure=damaged / reason=发现疑似内嵌压缩包头但结构损坏或截断（ZIP 偏移 4）`；新 `333ms / status=partial / embedded.failure=split-part / reason=分卷不齐全，停止解压：缺少主卷或分卷已损坏（…已跳过整文件内嵌扫描）`（`o1-before-after.txt`）。

### VM Win11 `SmartZipTest11`（最终包，隔离根/合成夹具，结束清理并 `Stop-VM -Save`）

- 顺序阶段（`run.cmd`）：`dismiss-toast` → `selftest-ui` → `i18n-ui` → `preview-cache-fixes-ui` → `preview-auto` → 清剪贴板注入残留后连续 3 次 `preview-password-ui`；`vm-run.log`。说明：该顺序阶段中前 4 个套件全部通过；密码 UI 脚本本轮新增的 2 行说明注释误写成 AHK 分号 `;`（PowerShell 当作命令执行）导致该阶段 3 次运行报测试脚本错误（非产品失败），同时首轮 `i18n-ui` 因英文 release notes 新段落夹带中文词条失败；两处均为测试/文案问题，已分别改为 `#` 注释和纯英文 release notes、重建 Settings exe 后复跑：`i18n-ui`/`preview-cache-fixes-ui`/`preview-auto`/`selftest-ui` 在最终包顺序阶段全绿，密码 UI 用修正后的脚本单独 VM 阶段复跑 3/3 PASS。
  - `selftest-ui.ps1`：**26/26 PASS**（`selftest-ui.log`）。
  - `test-i18n-ui.ps1`：**26/26 PASS**（`i18n-ui.log`；英文全部页面/新增内容页 CJK=0）。
  - `test-preview-cache-fixes-ui.ps1`：**10/10 PASS + OBS 真实 PreviewCache 483→483**（`preview-cache-fixes-ui.log`/`preview-cache-fixes-ui-harness.log`）：中文 `ui_only_projected_view_no_dropdown_and_no_old_entries` `label=[预计解压结构] treeControlName=[预计解压结构]`；换包 `treeControlName=[预计解压结构]`；英文 `ui_english_preview_has_no_untranslated_chinese` `cjkCount=0 label=[Planned extraction structure] treeControlName=[Planned extraction structure]`。
  - `test-preview-auto.ps1`：**25/25 ok=True**（`preview-auto-summary.tsv`、`preview-auto-summary.json`、`preview-auto-harness.log`）。
- `test-preview-password-ui.ps1`（修正脚本后，在 VM 上连续 3 次，每次先注入合成剪贴板残留）：**3/3 PASS**（`preview-password-ui-1/2/3.log`、`preview-password-ui-1/2/3-harness.log`、`vm-preview-password-ui-run.log`）：
  1. `p4_english_encrypted_preview_and_password_dialog_no_cjk`：PASS，`windowReady=True bothBranches=True cjk=False suffix=True windows=2 hasLibraryEmpty=True hasDialogMiss=True sawBoth=True`；
  2. `p5_close_encrypted_preview_reclaims_host_and_password_dialog`：PASS，`exitMs=562/1270/558 leftover=0`；
  3. `p5_close_plain_preview_reclaims_processes`：PASS，`exitMs=227/921/229 leftover=0`；
  4. `OBS|real_preview_cache_untouched|before=483 after=483`。
- VM 清理（`vm-cleanup.txt`）：删除 `C:\SmartZipCleanupTest` 后 `guest_test_root_exists_after=False`、测试进程 0、真实 PreviewCache `483→483`、`Stop-VM -Save` 后 `vm_state_after_stop=Saved`。
- 覆盖说明：本轮按较小改动执行 quick + 相关定向（detect/embedded/rar-fallback/fixes-41554/cli/vault）与 VM 预览密码/缓存契约/自动预览/界面自测/多语言；未重跑全量 `selftest`/全部 UI/notify 套件；`preview-layout` 未重跑（O1 不改变有效 `.r32`/分卷预览路径，多卷预览缓存由 `preview-cache-fixes-ui` 覆盖）。英文 release notes 修改仅影响 `SmartZip.Settings.exe` 内嵌文案，最终包哈希与部署校验以第 0 节为准。

## 3. 部署校验（`F:\系统软件\SmartZip`）

证据：`deploy-pre.txt`、`deploy-stop.log`、`deploy-run.log`、`deploy-verify.txt`、`deployed-info.json`、`watch-log-after-tail.txt`、`vm-cleanup.txt`。
- 优雅停止：部署前无部署目录进程，`stop-real-smartzip.ps1` `AFTER remaining=0`。
- 备份：`F:\系统软件\SmartZip\backup_before_4.15.56_20261227_211316`（含原 `SmartZip.exe`/`SmartZip.Settings.exe`/`Contextmenu.exe`/`SmartZip.ini`/文档；备份 ini SHA-256 `614F7240CBD1D9B49F5721A2AFCA2A7319F688589E8683C6FB8AD0CEB10A3C62` 与部署前一致）。
- 文件与版本：部署文件与包逐文件 SHA-256 一致（`package_match=True`）：SmartZip.exe `58207D94…`、SmartZip.Settings.exe `066F3DA6…`、Contextmenu.exe `B0AA4670…`、README/ini.md/功能说明/SmartZip-Agent 全部一致；SmartZip.exe FileVersion `4.15.56.0` / ProductVersion `4.15.56`；Contextmenu 保持 `3.5.0.0` / `4.15.0`；`info` 退出码 0，`version=4.15.56 build=171 buildTime=2026/12/27 20:50:00`。
- 主人 `SmartZip.ini` 逐键核对：129→129 键，无缺键/新增键，仅 `temp|version` 170→171；保留 `delSource=1,delWhenHasPass=0,delIntermediate=0` 与通知开关 `watchNotifyEnabled=1,watchNotifyStartup=1,watchNotifyExtractStart=1,watchNotifyExtractDone=1`；未改动其它键、未读取/写入密码值。
- watcher 与隐藏通知宿主：部署前 watcher 未运行（`watcher_running_before=False`），按 `watchEnabled=1` 恢复 watcher PID **49988**（alive，`watch-mode=version=1 mode=realtime realtime=2 polling=0 degraded=`）；启动通知按机制拉起隐藏通知宿主 PID **10084**（`--watch-notify "C:\Users\Administrator\AppData\Local\SmartZip\watch-notify\E314EB07"`）；`deployed_process_count=2`（watcher=1、notify host=1）、`visible_deployed_windows=0`。
- 数据保护：`watch-state.txt`/`watch-records.txt` SHA-256 部署前后完全一致；真实 PreviewCache 文件数 `0→0`；`watch-notify` 队列目录 1 个。
- 编译产物标记：`SmartZip.exe` 含 `SplitPartRejectInfo`(5)、`SplitPartHeadValid`(2)、`SplitPartNameKind`(2)、`split-part`(7)、`缺少主卷或分卷已损坏`(4)、`分卷校验`(2)；`SmartZip.Settings.exe` 含 `SmartZip 4.15.56`(2)、`预计解压结构`(16)、`Planned extraction structure`(5)。

## 4. 限制与风险

- **O1 适用条件**：快速拒绝针对“显式分卷扩展名 + 头部不是有效本地文件头/主卷结构”（PK\x07\x08 数据描述符、未知头等）以及按名归组但无效头的首卷；真实有效分卷（PK 本地头/RAR/7z 主卷结构）、浏览器重命名分卷、完整改后缀 zip、复合包保持原识别/解压流程。头部是合法本地文件头但结构损坏/截断的 `.z01` 与完整单包同目录时仍走原有通用识别（未在本次范围内改变，避免误伤合法分卷/改后缀包）；4.17GB 真实孤儿样本本轮没有重拷复测，采用 32MB 同形态（PK\x07\x08 + 截断本地头 + 重复填充）对比与 `split-part` 逻辑验证。
- **O3 仍在**：CLI 错误文案仍为中文，`language=en` 只作用于 GUI/预览/弹窗；本版未添加 `--lang`。发布说明和 `docs/realdata-testing.md` 已注明现状。
- **O4 根因在产品行为**：`PreparePreviewPasswordLibrary` 继续把剪贴板文本视为“上次密码”候选（既有功能）；测试通过清空剪贴板隔离前序状态，用户若在剪贴板保留文本，加密预览可能多试一条候选并显示“未命中（已试 1 条）”，属现行设计，不在本轮改动。
- **测试范围**：未跑全量 `selftest`/`full` UI/notify 套件；相关受影响套件全部通过，证据见 `evidence/release-4.15.56/`。

## 5. 证据文件

- `report.md`（本报告）
- `build.log`、`quick-run.log`、`quick-summary.json`
- `detect-summary.log`、`embedded-summary.log`、`rar-fallback-summary.log`、`cli-agent-summary.log`、`vault-priority-summary.log`
- `o1-before-after.txt`、`realdata-evidence-scan.txt`
- `selftest-ui.log`、`i18n-ui.log`、`preview-cache-fixes-ui.log`、`preview-cache-fixes-ui-harness.log`
- `preview-auto-summary.tsv`、`preview-auto-summary.json`、`preview-auto-harness.log`
- `preview-password-ui-1.log`、`preview-password-ui-2.log`、`preview-password-ui-3.log`、`preview-password-ui-1/2/3-harness.log`
- `vm-run.log`、`vm-preview-password-ui-run.log`、`vm-cleanup.txt`
- `deploy-pre.txt`、`deploy-stop.log`、`deploy-run.log`、`deploy-verify.txt`、`deployed-info.json`、`watch-log-after-tail.txt`
- `deploy-4.15.56.ps1`、`stop-real-smartzip.ps1`