# SmartZip 4.15.55（build 170）最终版定向复测 + 回收站真实素材抽样回归（匿名）

## 0. 结论先行

- **被测版本**：`F:\系统软件\SmartZip` 已部署 **4.15.55 / build 170**，`SmartZip.exe` SHA-256 `913516E84ACDE2954E5F77833DF7418D093F6E6B5D44EBFFD892C99D952F95FB`，与 `Releases\SmartZip_4.15.55\SmartZip.exe` 一致；commit `228d90d`；测试期间部署未变化。
- **结论**：第二轮报告 **P1–P8 与删除源设置 UI 全部复测通过**；4.15.53 预览单视图契约、4.15.54 三选一删除源/独立中间包开关、4.15.55 通知点击深链/隐藏通知宿主均验证通过；真实素材抽样**未发现假成功、状态/计数错误、卡死、缓存误命中或数据泄漏**；未发现阻断性/中高严重度新 bug。发现 **1 个低-中性能观察（孤儿/坏 `.z01` detect 约 60s 慢扫）+ 2 个低严重度界面/本地化残留（英文 UIA Tree 仍名 `Archive contents`；CLI 错误文案仅中文）+ 1 个测试时序 flake 观察**，见 §7。
- **真实素材关键修正**：回收站现有“分卷主卷+`.z01`”（S16+S12）经 4.15.55 校验：**主卷是完整独立 ZIP（list 可读 1 条目 4,185,772,652B），`.z01` 是缺主卷的孤儿分卷**（`PK\x07\x08` 开头，缺第一卷）。4.15.52 曾按文件名误归组（即 P2 缺陷）；4.15.55 不再误归组、`.z01` 单传报缺第一卷、主卷独立可列目录——**P2 修复在真实素材上得到验证**。回收站当前没有“真实有效主卷+对应分卷”成对样本，P1 的“仅主卷缺 `.z01`”改用项目标准/浏览器重命名/EOCD 磁盘号=0 合成夹具验证（13/13 PASS）。
- **测试体系**：`run-regression quick` **7 suites / PASS=158 / FAIL=0 / SKIP=0**；`test-4.15.54-fixes.ps1` 直跑 **13/13 PASS**；VM UI 套件：预览缓存契约 10/10、设置开关 22/22、深链通知 7/7、密码分支/关闭回收 3/3（首次顺序跑 P4 时序 flake，单跑通过）；真实预览/缓存/关闭/监视抽样全部通过。
- **保护与清理**：未改源码/仓库文件/部署/提交；只新增 `evidence/realdata-test-4.15.55/`；真实回收站项 **49→49（Δ0）**、真实 PreviewCache **0→0（Δ0）**；VM 真实预览缓存 **483→483**；VM 测试区已删除并 `Stop-VM -Save`；临时目录 `E:\sz55-test`（含真实映射/副本）已删除；证据匿名扫描 CLEAN。

## 1. 版本、隔离与样本

- 版本校验：`F:\系统软件\SmartZip\SmartZip.exe` 与 `Releases\SmartZip_4.15.55\SmartZip.exe` 均 `913516E8…`，FileVersion/ProductVersion 4.15.55；`info` 无头确认 build=170。
- 隔离：宿主用 `tools/isolate-test-env.ps1` 隔离 `LOCALAPPDATA`/`TEMP`/`TMP` + 合成 `SmartZip.ini`；删除源测试全程 `SMARTZIP_TEST_PERMANENT_DELETE=1`；未读真实配置/密码库/真实缓存内容；未猜/输出主人密码（合成密码仅用于合成夹具）。
- 回收站快照（只读 Shell COM）：before/after 均 **总 49 = 真实 49 + 测试残留 0**；真实 PreviewCache **0→0**；无清理/删除回收站动作。
- 真实样本（匿名编号，本轮回收站 49 项 = 24 文件 + 25 目录；上轮残留 81 项已被外部清理，新增 S17–S24 为 C:\ 删除的 8 个 4.21GB `.r32` 副本，删除时间 17:44–20:07，非本测试产生）：
  - 文件抽样：S01–S04 微小 zip（S04 加密）；S05 308MB WinRAR SFX RAR5（内嵌 34 文件/8 目录/539,031,808B，加密）；S06 RAR5 2.08GB（加密）；S07 `.解压中` 3.19GB（431 文件/29 目录/3,505,723,690B，加密）；S09 `.zKiQp` 3.19GB；S10 `.解压中` 3.31GB；S12 `.z01` 4.17GB（`PK\x07\x08` 开头）；S14 4.18GB MP4+尾部 ZIP64（1 条目 4,173,332,480B，未加密内嵌）；S15 `.解压中` 4.18GB；S16 主卷 4.18GB（完整独立 ZIP，1 条目 4,185,772,652B，加密）；S17/S21 `.r32` 4.21GB（加密 RAR5）。
  - 目录抽样：S45 真实文件夹 34 文件/9 目录/539,031,808B（往返/预览/监视素材）；S30 空目录；S31 仅空子目录；S33 1 文件/157.4MB 含 zip。

## 2. A：第二轮 P1–P8 复测

证据：`host-4.15.55-results.txt`、`fixes-41554-direct.log`、`cases-VM-real.txt`、VM 套件日志。说明：`host-4.15.55-results.txt` 中个别由本测试脚本自身断言/夹具缺陷造成的 FAIL 在 §7.4 逐条说明，不是产品失败。

| 项 | 结果 | 4.15.55 实测 |
| --- | --- | --- |
| P1 仅主卷缺 `.z01` | **PASS（合成）；真实对按新语义正确** | `test-4.15.54-fixes.ps1`：`p1_main_only_missing_z01_detect_plan_list_x` PASS（detect=1/zip-split/aligned.z01；plan=1/0；list=1/failed；x=1/“分卷不齐全，停止解压：缺少 aligned.z01”）；`p1_browser_renamed_main_only_missing_z01` PASS（浏览器 `(01)` 主卷报缺 `.z01`）；`p1_nonstandard_zero_eocd_disk_still_reports_missing_z01` PASS；`p1_browser_renamed_real_split_still_grouped_and_extracted` PASS；`p1_nonstandard_split_groups_with_real_z01` PASS。真实样本：S16 主卷单独 detect=list 完整独立（1 文件 4,185,772,652B），x 0.53s 失败“密码错误或压缩包已加密”无产物（非缺卷，符合其完整单包事实）；S12 `.z01` 单传 detect=partial/isVol=True/kind=zip-split/exp=2/pres=1/miss=1/err“分卷不齐全，停止解压：找不到第一卷（<split-base>.zip）”，plan blocked=1/expected=0；S16+S12 同传 plan groups=2、不误合成完整分卷组 |
| P2 分卷误归组 | **PASS** | 合成：完整 `h(01).zip`+文本 `h.z01`、`k(01).zip`+另一合法单包 `k.z01` 均判 single/isVol=false；plan 不合成 zip-split 组；x `h(01).zip` ok/1 output；`test-4.15.54-fixes.ps1` 两项 P2 PASS；真实 S16+S12 不再按名归组（对比：4.15.52 同两文件 detect complete=true/kind=zip-split，本轮 single/zip-split 分离——P2 修复真实生效）。真实有效双卷成功解压未做：回收站当前无成对有效主卷+z01，合成夹具覆盖（`p1_browser_renamed_real_split_still_grouped_and_extracted` PASS） |
| P3 kill 中断临时目录 | **PASS** | 真实 S14 解压 1.2s 杀进程：隔离 TEMP 遗留 `SmartZip-<pid>-...` 1 个（1 文件/2,738,880,512B）；下一次小 zip x 启动即回收，`remainingSmartZipDirs=0`；`test-4.15.54-fixes.ps1`：`p3_stale_temp_reclaim_dead_pid_and_legacy_safe` PASS（死 PID 清、活 PID 留、旧无 PID 清、新无 PID 留、无关 Temp 留）。项目脚本直跑与 quick 均 PASS |
| P4 英文预览密码提示/弹窗 | **PASS（单跑复测+真素材）** | VM `test-preview-password-ui.ps1` 单跑 3/3 PASS：P4 `bothBranches=True cjk=False suffix=True windows=2`；全英文对话与提示（无 CJK、无混语）；真实 S05 英文预览：`No password available in the library (locked, empty, or unreadable), enter it manually or cancel.`，UI CJK=0（仅归档内容文件夹名含 CJK，不计 UI）。首次顺序跑出现 P4 `bothBranches=False`（cjk=False/suffix=True），单跑即 PASS，判为测试顺序/时序 flake（§7.3）；合成/真实英文均无中文残留 |
| P5 预览关闭进程残留 | **PASS** | VM 项目套件：加密预览（密码弹窗仍开）关闭 exitMs=553/562、leftover=0；普通预览 exitMs=119/224、leftover=0；真实 S05（中/英）exitMs=632/631、leftover=0；真实文件夹归档 R1 exitMs=306、leftover=0（早关闭与正常关闭均 0 残留） |
| P6 无参数错误 | **PASS** | detect/plan/list/x 无参数：全部 exit=2、stderr=`SmartZip: 缺少输入路径或输入路径不存在。`（26 字节），stdout 空；`fixes-41554` 同样 PASS |
| P7 错误文案 | **PASS（中文）；英文仅 UI** | 中文实测：独占锁定源 x → `无法读取源压缩包：文件正被其他程序占用或权限不足`（0.10s failed/无产物）；目录入参 x → `输入是文件夹，不支持直接解压；请选择压缩包文件`（0.11s）；不可写输出由 `test-4.15.54-fixes.ps1` 验证：`无法写入输出文件夹（拒绝访问，权限不足或目标为只读）：...`；P8/项目直跑均 PASS。英文：预览/弹窗/界面英文词条复测无中文（VM i18n/密码套件）；CLI 错误文案在 `language=en` 下仍为中文（无 `--lang` 选项，见 §7.2 观察） |
| P8 失败 x 清理 `.tmp` | **PASS** | 隔离 PreviewCache 放 dead PID `.tmp.99999` 与存活本进程 PID `.tmp.<pid>`，运行失败加密 x 后：dead 删除、live 保留；项目 `p8_failed_x_cleans_stale_cache_tmp_preserves_live_pid` PASS |

## 3. B：4.15.53 预览单视图契约（只保留「预计解压结构」）

证据：`vm-preview-cache-fixes.log`、`cases-VM-real.txt`、`vm-cache55-by-sample.log`。

- 合成 UI 套件 **10/10 PASS**：仅预计视图/无视图下拉/无旧入口（zh：`viewCombo=False`、label=`预计解压结构`、`noOldEntry=True`）；换包仍预计结构；包内预览内层可用；全选/清除/解压选中/单文件操作正常；加密包解压后无结果缓存、无明文预览缓存（`cachesAfterExtract=0/cacheFiles=0/diskHits=[]`）；英文普通/探测预览 CJK=0；t2 上限变化失效且部分树不缓存；t2 重开复用；多卷第二卷变化缓存失效；OBS 真实缓存 483→483。
- 真实样本预览（VM）：S05 中/英：标签「预计解压结构」/「Planned extraction structure」，无视图下拉（仅压缩包选择 combo），无「包内目录/上次实际结果」可见入口或结果解锁弹窗；窗口 1.7s/0.62s 出窗，关闭退出 632ms/631ms、0 残留；R1 真实文件夹归档：0.42s 出窗、关闭 306ms、0 残留、预计结构显示正常；早关闭无 tmp。
- 缓存按样本隔离验证：S05（加密）中/英预览后隔离 PreviewCache **0 文件**（不写明文树/目录缓存）；R1（未加密）2 个 `preview_*.cache`（4920B，v2 树/目录缓存，无 r1/r2 结果缓存）；S01（真实小 zip）2 个 210B v2 缓存；`tmp=0`，无 `.解压中`。
- CLI 侧：成功/失败 x 前后隔离 PreviewCache 结果缓存计数 0→0（`v53_no_result_cache_written` PASS）；项目 quick 中 preview-cache-fixes 24/24 PASS。

## 4. C：4.15.54 删除源设置三选一与中间包独立开关

- VM 设置开关套件 **22/22 PASS**（`vm-settings-switches.log`）：三选一加载/保存（不删 0/0、删所有 1/0、仅删用密码成功 0/1）；旧 `1/1` 显示“删所有”且打开设置不改写 ini（`ini=1/1/0`）；「删除嵌套中间压缩包」独立开关/旧折叠卡片已移除；与外层删除独立切换；既有小开关矩阵（extractToSameNameFolder/embedded/previewCache/partSkip/watchShowChain）UI 立即写入、重开持久、行为驱动正常。
- 宿主后端（合成夹具；`host-4.15.55-results.txt`，全部 PASS）：
  - 模式 0/0：成功解压保留源；1/0：成功解压删除源；0/1：普通无密码成功仍保留源；0/1 + 合成密码成功：删除源；0/1 无密码/失败：保留源且无产物；全部 `SMARTZIP_TEST_PERMANENT_DELETE=1`，回收站 49→49 Δ0。
  - `delIntermediate=1`：嵌套 outer/inner `--nested=all` 成功，输出含 inner 内容（in.txt）、`inner.zip` 中间包被回收（innerZipLeft=0）、外层保留；`delIntermediate=0`：inner.zip 保留（innerZipLeft=1）；`delSource=1/delIntermediate=0`：外层删除、inner.zip 保留（语义独立）。

## 5. D：4.15.55 通知点击深链与隐藏通知宿主（VM 实测）

证据：`vm-settings-deeplink.log`、`vm-watch55-real.log`。

- `test-settings-deeplink-ui.ps1` **7/7 PASS**：
  1. `deeplink_fresh_open_first_frame_tasks` PASS：无设置窗口时 `--task-list` 首帧即任务列表（不闪主页），settingsProcs=1/windows=1。
  2. `deeplink_existing_minimized_restore_switch_single_window` PASS：正常启动默认主页；最小化后深链置前/恢复并切任务列表，仅 1 个设置进程/1 窗口、sameProc=True。
  3. `deeplink_existing_other_page_switches_to_tasks` PASS：在其它页时切到任务列表。
  4. `notification_click_opens_settings_task_list` PASS：watcher 运行中，**真实点击通知中心「开始解压/解压完成/复制完成」通知卡片** → 设置打开到任务列表；helper=True（隐藏宿主）、状态/记录已写、settingsProcs=1/windows=1。
  5. `notification_click_after_watcher_exit_opens_task_list` PASS：watcher 退出后点击旧通知仍可打开任务列表（helperStill=True）。
  6. `deeplink_without_watcher_running_opens_task_list` PASS：无 watcher 时 `--task-list` 可用。
  7. `silent_env_still_suppresses_notifications_and_host` PASS：`SMARTZIP_WATCH_TEST_SILENCE=1` 不弹通知、不启动通知宿主（helperProcs=0）。
- 隐藏通知宿主行为/风险：watcher 退出后 helper 仍保持（用于旧通知点击可达，符合设计）；本轮未验证 helper 在通知队列清空/长期空闲后的自动退出条件，也无明显窗口/焦点残留（测试中设置窗口未重复开）；属于需要长期观察的遗留风险（非缺陷）。
- watcher 自身真实抽样：见 §6（真实 S05/S04 失败、S01–S03 成功、真实文件夹归档 R1 成功、0 `.解压中`、结果缓存 0、复制 37 文件/539,031,848B）。

## 6. E：回收站真实素材抽样（检测/解压/压缩/预览/监视）

证据：`host-4.15.55-results.txt`、`cases-VM-real.txt`、`vm-watch55-real.log`。

| 样本/场景 | 结果 |
| --- | --- |
| S05 SFX RAR5（加密） | detect 0.10s RAR5/embedded=true；list ok（34 文件/8 目录/539,031,808B/enc=true）；x 0.38s failed“内嵌压缩包已加密，但没有可用密码”，outputs=0，源保留；VM 预览中/英正常、退出 0 残留、加密预览 0 缓存；watcher 失败记录 encrypted_no_password、源保留 |
| S06/S17/S21 原生/改名 RAR5（加密） | detect 0.07–0.10s RAR5/embedded=false/renamed 正确；list 失败但明确“压缩包已加密，需要密码（可用 --password=... 或密码库）”；x 0.52–0.60s failed 无产物源保留；watcher 不涉及 |
| S07/S15 `.解压中`、S09 `.zKiQp`、S10 `.解压中`（加密 ZIP） | detect 0.08–0.09s ZIP/renamed=true/embedded=false；list 可读（S07 431 文件/29 目录/3,505,723,690B；S09 1 条目 3,193,051,726B；S10 3,310,755,471B；S15 4,184,692,154B）；x 0.42–0.47s failed 无产物源保留 |
| S14 MP4+尾部 ZIP64 | detect 0.09s 内嵌 ZIP；list 1 条目 4,173,332,480B 可读；P3 中断测试见 §2（无部分产物，TEMP 残留 2.74GB 被下次运行回收） |
| S16 主卷 + S12 `.z01` | 见 §0/§2：S16 完整独立（list 1 条目 4,185,772,652B、x 加密失败）；S12 孤儿 `.z01`（缺第一卷）；不误归组；孤儿 `.z01` detect 慢扫见 §7.1 |
| 真实文件夹 S45 | a zip：15.74s、351,318,307B；x 解压 2.62s，34 文件/539,031,808B，全树哈希一致；预览 R1（同内容 7z 打包改名）0.42s 出窗/306ms 退出；watcher 解压出 34 文件/539,031,808B、源保留、复制 37 文件/539,031,848B |
| 真实小 zip S01–S03 | watcher 均成功（14/14/12B 输出），源保留；预览 S01 仅写 v2 缓存 210B；S04 加密 watcher 干净失败 |
| 缓存/状态/计数 | watcher stateItems=6/records=6/无 `.解压中`/缓存 0（无结果缓存）；VM 真实 PreviewCache 483→483；宿主真实 PreviewCache 0→0；无假成功/无状态计数异常/无卡死 |

## 7. 问题与观察清单（按严重度）

**未发现高/中严重度新缺陷；第二轮 P1–P8 回归全过。** 以下为低严重度观察/残留与测试说明：

### O1（低-中，性能/UX）孤儿或损坏 `.z01` 的 detect 慢扫约 60s
- 现象：真实 S12（4.17GB 孤儿 `.z01`，`PK\x07\x08` 开头且无有效主卷）单独 detect 或与完整独立主卷 S16 同传时，每次都约 **60s** 才返回（`status=partial`，error `发现疑似内嵌压缩包头但结构损坏或截断（ZIP 偏移 4）`）；同尺寸主卷 detect 仅 0.09s。本测试在 P1 多种组合上共耗时数分钟。
- 原因线索：`IsSplitZipPart` 校验不通过（`PK\x07\x08` 前缀或分卷不合法）后进入通用内嵌扫描，对 4GB 文件做慢扫；`.z01` 无效时无快速拒绝/秒级结论。
- 影响：回收站常见“孤立 `.z01`”或损坏分卷，批量检测/plan 时会显著拖慢（每个约 1 分钟）；不造成错误结果或数据风险。
- 证据：`host-4.15.55-results.txt`（时间戳可见 20:30:33 等间隔约 60s）、`fixes-41554-direct.log`（合成有效分卷不慢；真实无效 z01 命中慢路径）。复现：对回收站真实 `.z01`（或任意 4GB 无效 `.z01`）跑 `detect --verify=off` 计时。

### O2（低，可访问性/文案残留）英文预览 UIA 树仍名为 `Archive contents`
- 现象：4.15.55 英文预览 S05 的可见界面只有 `Planned extraction structure` 标签/无视图下拉/无旧入口，但 UI Automation 的 Tree 控件 Name 仍为 `Archive contents`（已移除的「包内目录」英文旧词条）；中文预览未见旧词条；可见 UI 文本/项目英文套件 CJK=0。
- 影响：屏幕阅读器/无障碍树仍会读出已移除视图名；普通 UI 不可见；不影响功能。
- 证据：`cases-VM-real.txt`（`CHECK|tokensMatched=Archive contents|type=ControlType.Tree`）。修复建议：Tree 的 AutomationProperties.Name 改为当前「预计解压结构 / Planned extraction structure」或移除旧名。

### O3（低，CLI 本地化）CLI 错误文案仅中文，`language=en` 不影响 CLI
- 现象：对 `ws-en`（ini `language=en`）执行锁定源/目录入参 x，CLI stderr/错误仍为中文（`无法读取源压缩包…`、`输入是文件夹…`，CJK=23/21）；无 `--lang` 选项（文档未提供 CLI 语言切换）。英文词条仅作用于 GUI/预览/弹窗（VM 英文套件 CJK=0）。
- 说明：4.15.54 发布说明的 P7 英文改动为补充本地化词条；若产品仅要求 GUI 中英，则 CLI 中文属现状，不是回归；若要求 CLI 中英，则需补 CLI 本地化。建议在文档中明确。
- 证据：`host-4.15.55-results.txt`（`P7-EN`、`p7_english_error_messages_no_cjk` 为脚本按“中英都要英文”断言而标 FAIL）；中文 P7 全部 PASS。

### O4（低，测试稳定性）`test-preview-password-ui.ps1` P4 顺序执行时序 flake
- 现象：4 个 VM UI 套件顺序连跑时，P4 第一次 `bothBranches=False`（`windowReady=True cjk=False suffix=True`，英文对话与提示已完整）；单独重跑同一套件 **3/3 PASS**（`bothBranches=True cjk=False`），真实 S05 英文预览同样通过。怀疑前序套件留下窗口/焦点或等待 15s 内的时序竞争；不涉及中文泄漏/功能失败。
- 证据：`vm-pwui-sequential.log`（首次 FAIL）与 `vm-pwui-rerun.log`（单跑 PASS）。建议测试增加窗口清理/重试或等待两分支同时稳定的判定。

### 7.4 本测试脚本自身的无效 FAIL（非产品问题，已在证据中保留原始行）
- `p2_real_pair_not_falsely_grouped_as_split` / `p1_real_z01_only_not_grouped_no_output`：脚本把“`.z01` 单传应判非分卷”写死；实际 4.15.55 对 `.z01` 单传正确报 `kind=zip-split/exp=2/miss=1`（缺第一卷），且未与完整主卷误归组（plan groups=2）——脚本断言错误，产品行为正确。
- `p3_reclaims_old_nopid_keeps_fresh_live_and_unrelated`：脚本自造旧无 PID 目录名 `SmartZip-12345-old` 未命中产品命名/回收规则；项目 `p3_stale_temp_reclaim_dead_pid_and_legacy_safe` 用规范夹具 PASS，且本轮 kill 后死 PID 目录下次运行即回收 PASS。
- `p7_nonwritable_output_message_friendly`：脚本 ACL 拒绝加在了另一个未使用的目录，x 输出目录未受限因此成功；项目 P7 `p7_nonwritable_output_reports_friendly_reason` PASS（`无法写入输出文件夹（拒绝访问，权限不足或目标为只读）`）。
- `p7_english_error_messages_no_cjk`：见 O3（CLI 本身无英文输出，属范围/预期差异）。

## 8. 覆盖与缺口

- 已覆盖：4.15.48/4.15.52 已修项（目录 detect、MP4+ZIP64 list/x、RAR5 快路径、--as-ext、加密快失败、分卷/嵌套/布局/冲突/往返/4GB+ 等由 quick 158 + 真实抽样覆盖）无退化；P1–P8 回归；4.15.53 单视图/无结果缓存/无明文缓存/树缓存/清理；4.15.54 三选一删除源 UI+后端三模式+中间包开关独立；4.15.55 深链/真实通知点击/最小化/其它页/无 watcher/旧通知/静默/隐藏宿主；真实样本检测/list/加密干净失败/真实文件夹往返/预览/监视/缓存。
- 缺口/未做：
  - 真实有效成对分卷（主卷+`.z01`）成功解压未做：回收站当前无成对有效样本（S16 独立完整、S12 孤儿），由合成夹具 `p1_browser_renamed_real_split_still_grouped_and_extracted` 覆盖；建议真实素材保留一套未加密有效分卷做回归。
  - 真实加密包成功解压/密码命中按铁律未做（合成覆盖）；真实分卷缺卷的正向测试使用合成夹具。
  - 4.18GB S14 未在 VM 预览/监视（沿用上轮 3MB/s 传输限制；用 308MB SFX 与 335MB 真实文件夹归档替代）；真实大包预览/监视由合成 UI 与宿主真实 CLI 覆盖。
  - 4.15.55 通知只在通知中心真实点击；系统 Toast 弹窗样式/声音/焦点抢占未逐项验证；隐藏通知宿主长期空闲退出未验证。
  - CLI 英文错误文案未提供（O3）；通知/系统托盘/开机自启等非本轮范围未做全量 GUI 回归（按定向规矩）。
  - 真实素材缺少 PNG+尾部 ZIP 形态（沿用上轮已被清走），MP4+ZIP64 与 `(01)` 独立主卷/孤儿 z01 已覆盖。

## 9. 清理与前后计数证明

- 宿主：未改源码/跟踪文件/部署/提交；仅新增 `evidence/realdata-test-4.15.55/`（`git status` 仅该目录与既有未跟踪 `setup.inf`/`setup.rpt`）。
- 回收站：before **总 49 / 真实 49 / 残留 0** → after **49/49/0**（总 Δ0、真实 Δ0）；真实 PreviewCache **0→0**；见 `snapshot-before.json`/`snapshot-after.json`。本测试所有删除源均在 `SMARTZIP_TEST_PERMANENT_DELETE=1` 下执行（P6/删除源合成测试），无真实文件被删/移入回收站。
- VM：清理 `C:\SmartZipTest` 全部测试副本/工作区/隔离缓存/真实归档，确认无残留测试进程；真实 PreviewCache 483→483；`Stop-VM -Save`（Saved）。
- 临时目录：`E:\sz55-test`（含真实名映射、真实副本、大文件拷贝、合成夹具）已整体删除并确认不存在。
- 证据匿名：全部证据真实名扫描 CLEAN（`anonymization-check.txt`）；原始真实名映射仅存于已删除临时目录；真实文件夹内容名未写入证据（`cases-VM-real.txt` 已省略并注明）。

## 10. 证据文件（本目录，全匿名）

- `report.md`（本报告）
- `host-4.15.55-results.txt`（宿主 P1–P8/删除源/真实抽样原始观测，真实名已替换）
- `fixes-41554-direct.log`（`test-4.15.54-fixes.ps1` 直跑 13 CASE）
- `quick-regression-4.15.55.json`（quick 7 suites/158 PASS）
- `vm-preview-cache-fixes.log`（4.15.53 预览契约 UI 10/10）
- `vm-settings-switches.log`（4.15.54 删除源/开关 UI 22/22）
- `vm-settings-deeplink.log`（4.15.55 深链/真实通知点击 UI 7/7）
- `vm-pwui-sequential.log`、`vm-pwui-rerun.log`（P4/P5 顺序 flake 与单跑 3/3）
- `cases-VM-real.txt`（真实预览/缓存/关闭/旧词条/监视匿名观测）
- `vm-watch55-real.log`（真实样本 watcher 结果）
- `vm-cache55-by-sample.log`（按样本隔离预览缓存写入）
- `snapshot-before.json`、`snapshot-after.json`
- `anonymization-check.txt`
