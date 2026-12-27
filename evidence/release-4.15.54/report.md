# SmartZip 4.15.54（build 169）：第二轮回收站真实素材问题修复、删除源设置梳理与部署证据

- 日期：2026-12-27
- 分支：`HeathCHEN/cleanup-conservative`（基线 `9619595` 4.15.53 / build 168）
- 依据：`evidence/realdata-test-4.15.52/report.md`（Tester 第二轮真实素材实测 P1–P8）+ 主人要求的「删除源压缩包设置」UI/语义梳理
- 发布包：`Releases\SmartZip_4.15.54`
  - `SmartZip_4.15.54.zip` SHA-256：`517028BEB29B57AA6F69BC5C520C206DF60BB515AC97EA05C334344D198A99C2`
  - `SmartZip.exe` SHA-256：`559E15086F6FEB842FF1D300B335E81E180C47E596E4933A07B7E982F5BC1ACE`（FileVersion 4.15.54.0 / ProductVersion 4.15.54，buildTime 2026/12/27 19:30:00）
  - `SmartZip.Settings.exe` SHA-256：`31C114D3D6041BE884AF80981A6D96D1EE1C35FB8C96D65E67A3DC92F43ECBB7`
  - `Contextmenu.exe` SHA-256：`B0AA467084A206BA0063E55677FE8ECB00D237B4CB1B38AD719230F7B8C54736`（保持 3.5.0.0 / 4.15.0）
- 保护：未触碰/未清理主人回收站（残留 81→53 仅按报告记录，策略写入 `docs/realdata-testing.md`/`docs/testing-rules.md`）；未提交 `evidence/realdata-test-4.15.52/`、`setup.inf`、`setup.rpt`；测试均走 `tools/isolate-test-env.ps1` 与合成夹具，UI 仅在 VM `SmartZipTest11` 执行并结束 `Stop-VM -Save`。

## 1. 九项问题逐条：旧行为 → 新行为与回归

| # | 问题 | 旧行为（4.15.52） | 新行为（4.15.54） | 回归证据 |
|---|---|---|---|---|
| 1 | 【中】分卷仅主卷缺 `.z01` | `detect` 判 single、plan expected=1/blocked=0、list 正常、x 进入密码/解压 | `EmbeddedArchive.ZipSplitInfo` 识别中央目录条目跨卷/压缩数据超出单卷（兼容 EOCD 磁盘号=0 的真实写入器）；`ArchiveDetect.GroupInfo` 统一分组，detect 报 `zip-split`/complete=false/expected=2/missing `.z01`；plan blocked=1/expected=0；list failed 缺 `.z01`；x 立即“分卷不齐全”停止且 0 产物；浏览器 `(01)` 主卷与 `aligned.zip` 均覆盖 | `fixes-41554-summary.log` 前 5 CASE；`detect-summary.log` split 用例 |
| 2 | 【中】分卷误归组 | 完整单包 `h(01).zip`/`k(01).zip` + 文本/另一单包 `.z01` 被判 isVolume/complete/zip-split；`h.z01` 还落入老式 RAR 卷分支 | `IsSplitZipPart` 校验 `.z01` 为 PK 分卷头且无完整 EOCD；`ZipMainLooksSplit` 校验主卷确有分卷结构；`Volumes` 仅在双向校验通过才归组；老式 RAR `.z01` 无同基名 `.rar` 时不按 RAR 卷处理；真实浏览器重命名分卷仍归组并解压（哈希一致）；旧配置/真实 (.z01 开头 `PK\x07\x08`) 兼容 | `fixes-41554-summary.log` `p1_browser_renamed_real_split_still_grouped_and_extracted`、`p2_complete_single_plus_*` |
| 3 | 【中】中断解压 3.5GB 临时目录不清理 | 只清 >7 天旧目录，kill/崩溃后的 `SmartZip-*` 残留后续一直保留 | 新临时根命名带 PID：`SmartZip-<pid>-<tick>-<rand>`；启动 `CleanupStaleTempDirs` 立即回收死 PID 的本程序命名目录（含 split/nested/archive/extract/open/pass 已知格式），旧无 PID 的 `SmartZip-<tick>-<rand>` 保守 60 分钟超时；不匹配的 Temp 文件/目录绝不触碰；C 盘旧 `SZ_*` 超 7 天且进程不存在才清 | `fixes-41554-summary.log` `p3_stale_temp_reclaim_dead_pid_and_legacy_safe`；`deploy-verify.txt` 标记 `ZipEntrySpansVolumes` 等 |
| 4 | 【低-中】英文预览密码提示混语 | 英文密码库无可用密码显示 `..., 请手动输入或取消。`，其它密码分支含动态中文 | `LocalizationExtra.tsv` 补齐密码分支静态/拼接词条，`Localization.cs` 补齐密码库尝试/超时/未命中/未确认/内层密码提示等动态模式，重建 `LocalizationStrings.ahk`（1242 条）；英文加密预览与独立密码弹窗整句英文、CJK=0 | VM `preview-password-ui.log` `p4_english_encrypted_preview_and_password_dialog_no_cjk`；`i18n-ui.log` 26/26；`preview-cache-fixes-ui-harness.log` 英文预览 CJK=0 |
| 5 | 【低-中】预览关闭宿主进程残留 | 加密包无密码库可用时自动弹独立密码弹窗，AHK 宿主阻塞在 `SmartZipWindowConnection.Prompt`；关闭预览主窗口后 SmartZip.exe + SmartZip.Settings.exe（密码弹窗）>7s 不退出 | 新增 `ArchivePreview.PromptPasswordDialog` + `PreviewShouldCancelPrompt`：等待密码弹窗时轮询主预览连接/预览进程，主窗口关闭/切换/关闭消息时立即取消；`Connection.Stop(true)` 关管道并兜底结束弹窗进程；`PollControl` 增加预览进程退出检测；弹窗关闭后宿主继续回主循环退出；普通预览无回归 | VM `preview-password-ui.log` `p5_close_encrypted_preview_reclaims_host_and_password_dialog`（3 进程 470ms 回收）、`p5_close_plain_preview_reclaims_processes`（230ms）；`preview-auto` 25/25 确认自动密码流程未破坏 |
| 6 | 【低】无参数静默退出 2 | `detect/plan/list/x` 无参数 code=2，stdout/stderr 均空 | 缺少输入路径统一向 stderr 输出 `SmartZip: 缺少输入路径或输入路径不存在。`（或 `缺少输入路径。用法：...`），退出码保持 2（与无效参数/不存在路径约定一致） | `fixes-41554-summary.log` `p6_no_input_args_exit2_with_clear_stderr`（detect/plan/list/x/x --notify=off） |
| 7 | 【低】错误文案不准 | 锁定源报“不是压缩包/已损坏”；x 目录报“命令行参数错误”；不可写输出报“程序异常：(5) 拒绝访问。” | 解压前 `PathReadable` 预检：锁定/权限不足报“无法读取源压缩包：文件正被其他程序占用或权限不足”；`x/xhere/xto` 目录入参报“输入是文件夹，不支持直接解压；请选择压缩包文件”；`FriendlyExecutionError` 将拒绝访问/占用/磁盘不足/路径不存在映射为场景化中文并保留原异常信息；补英文词条/`程序异常：` 模式；CLI 退出码与 `--result` 结构不变 | `fixes-41554-summary.log` 3 个 `p7_*` CASE；英文词条在 `LocalizationExtra.tsv`/`Localization.cs` |
| 8 | 【低】缓存 `.tmp.<pid>` 清理滞后 | 失败 x 不触发 trim，自建/遗留 `.tmp.<pid>` 要等下次成功 x/trim 才清 | 新增 `PreviewCacheCleanupTemp(includeCurrent)`；`SmartZip.ahk` 启动即清理（含本进程名残留，处理 PID 复用），`Exec` finally、预览关闭、`PreviewCacheTrim/Clear` 复用；其它 PID 若仍存活则跳过，避免误删并发预览正在写文件 | `fixes-41554-summary.log` `p8_failed_x_cleans_stale_cache_tmp_preserves_live_pid`；`preview-cache-fixes` 24/24 |
| 9 | 【主人要求】删除源设置 UI/语义 | `delSource` 折叠卡片内放 `delWhenHasPass`、`delIntermediate` 两个勾选，看起来像删除条件；`delSource=1/delWhenHasPass=0/delIntermediate=0` 时外层删、嵌套中间包却保留 | 「删除源压缩包」改为三选一单选：① 不删除原压缩包（`0/0`）；② 删除所有成功解压的原压缩包（`1/0`）；③ 仅删除用密码解压成功的原压缩包（`0/1`），隐藏字段按旧键读写兼容，旧配置 `1/1` 显示②且打开设置不改写 ini；「删除嵌套中间压缩包」移出为独立开关（默认开=回收嵌套中间包，关=保留，与外层删除互不影响）；中英文标签/说明与设置页测试同步，后端删除/CLI 语义未变 | VM `settings-switches-ui.log` 22/22（含三选一映射、独立开关、旧 1+1 显示②且不改写、无旧折叠卡片）；`selftest-ui` 26/26、`i18n-ui` 26/26；部署保留主人 `delSource=1,delWhenHasPass=0,delIntermediate=0` |

### 1.1 设置页三选一映射与兼容细节

| 界面选项 | ini 映射 | 旧配置读取显示 | 行为 |
|---|---|---|---|
| ① 不删除原压缩包 | `delSource=0, delWhenHasPass=0` | 0/0 → ① | 保留外层原包 |
| ② 删除所有成功解压的原压缩包 | `delSource=1, delWhenHasPass=0` | 1/0 或 1/1 → ②（1/1 加载时不改写） | 外层成功解压即回收（无论是否加密） |
| ③ 仅删除用密码解压成功的原压缩包 | `delSource=0, delWhenHasPass=1` | 0/1 → ③ | 仅使用密码成功解压的外层包回收 |
| 删除嵌套中间压缩包（独立开关） | `delIntermediate=1`（默认开）/`0` | 0 显示关闭、1 显示开启 | 只影响嵌套中间压缩包是否回收，不改外层删除决策 |

## 2. 测试结果

### 宿主（隔离 LOCALAPPDATA/TEMP，合成夹具/缓存/密码）

- `run-regression.ps1 -Profile quick`：**6 suites / PASS=130 / FAIL=0 / SKIP=0**（`quick-run.log`、`quick-summary.json`）：
  - pipeline-unit 9、settings-contract 31、pipeline-matrix 42、probe-policy 11、preview-cache-fixes 24、fixes-41554 13。
- `test-detect.ps1`：**16/16 PASS**（`detect-summary.log`，含既有分卷/目录/复合包/内嵌快路径与 P1 回归）。
- `test-cli-agent.ps1`：**10/10 PASS**（`cli-agent-summary.log`，`info` version=4.15.54 build=169）。
- `test-vault-priority.ps1`：**4/4 PASS**（`vault-priority-summary.log`）。
- 新增 `tools/test-4.15.54-fixes.ps1`（quick/headless/full，13 CASE）：P1 仅主卷缺 `.z01`（标准/浏览器 `(01)`/EOCD 磁盘号=0 跨卷）、P2 误归组文本/另一单包/真实浏览器分卷、P6 无参数、P7 锁定源/目录/不可写输出、P8 失败 x 启动清理 `.tmp`、P3 死 PID/活 PID/旧目录/无关 Temp 安全回收，全部 PASS。

### VM Win11 `SmartZipTest11`（tester 交互桌面，隔离根，结束 `Stop-VM -Save`）

- `test-settings-switches-ui.ps1`：**22/22 PASS**（`settings-switches-ui.log`）：三选一初始/映射/旧 1+1 不改写、独立开关、旧折叠卡片移除、原有小开关矩阵与行为联动。
- `test-preview-password-ui.ps1`：**3/3 CASE PASS + OBS 483→483**（`preview-password-ui.log`、`preview-password-ui-harness.log`）：
  - 英文加密预览密码库无可用密码提示 + 独立密码弹窗说明均为英文（`No password available in the library...` / `No match in the password library...`，CJK=0，无 `请手动输入` 等混语）；
  - 关闭加密预览（密码弹窗仍开）3 个进程 470ms 退出、0 残留；普通预览 230ms 退出、0 残留。
- `test-preview-cache-fixes-ui.ps1`：**10/10 CASE PASS + OBS 483→483**（`preview-cache-fixes-ui-harness.log`）。
- `test-preview-layout.ps1`：**5/5 PASS**（`preview-layout.log`）。
- `test-preview-auto.ps1`：**25/25 ok=True**（`preview-auto-summary.tsv/.json`、`preview-auto-harness.log`）。
- `selftest-ui.ps1`：**26/26 PASS**（`selftest-ui.log`）。
- `test-i18n-ui.ps1`：**26/26 PASS**（`i18n-ui.log`，含英文所有页面无残留中文检查）。

## 3. 部署校验（`F:\系统软件\SmartZip`）

证据：`deploy-pre.txt`、`deploy-run.log`、`deploy-stop.log`、`deploy-verify.txt`、`deployed-info.json`、`watch-log-after-tail.txt`。
- 优雅停止：部署前运行中的 watcher（`--watch`）经 `stop-real-smartzip.ps1` 正常关闭，AFTER remaining=0。
- 备份：`F:\系统软件\SmartZip\backup_before_4.15.54_20261227_192716`（4.15.53 的 SmartZip.exe/Settings/Contextmenu/文档与部署前 `SmartZip.ini`，备份 ini SHA-256 `A1EE4E5039F5C210CEC8050C40EF301A797FE9F9ED943E46E896148869876E74` 与部署前一致；另保留同内容 `backup_before_4.15.54_20261227_192645`）。
- 部署文件与包逐文件 SHA-256 一致（`package_match=True`）：SmartZip.exe `559E1508...`、SmartZip.Settings.exe `31C114D3...`、Contextmenu.exe `B0AA4670...`、README/ini.md/功能说明/SmartZip-Agent 全部一致。
- 版本：SmartZip.exe FileVersion 4.15.54.0 / ProductVersion 4.15.54；`info` exit=0 version=4.15.54 build=169 buildTime=2026/12/27 19:30:00；Contextmenu 保持 3.5.0.0/4.15.0。
- 主人 `SmartZip.ini` 逐键核对：129→129 键，无缺键/新增键，仅 `temp|version` 由 168 迁移为 169；保留主人既有删除语义值 `delSource=1, delWhenHasPass=0, delIntermediate=0`（新界面显示 ② 与中间包关闭，不误改既有配置）。
- watcher 恢复：新 PID **38580**（alive=True，`mode=realtime realtime=2 polling=0 degraded=`）；`watch-state.txt`/`watch-records.txt` SHA-256 前后完全一致；部署目录仅 1 个 watcher 进程、可见窗口 0。
- 真实 PreviewCache 文件数部署前后 0→0；既有 7-Zip/Assets/其他文件未改动；编译产物标记：`ZipEntrySpansVolumes`(2)、`IsSplitZipPart`(2)、`PreviewCacheCleanupTemp`(6)、`FriendlyExecutionError`(2)、`PromptPasswordDialog`(3)、`PreviewShouldCancelPrompt`(2)、`TreeCacheProbeSettings`(3)、`PreviewCacheTrim`(4)、`ReadTreeCache`(2)、`WriteTreeCache`(2)，旧 `PreviewActualResult`/`RecordTaskResult`/`TaskResultVault`/`ReadActualResult`/`UnlockActualResultCache` 均 0；`SmartZip.Settings.exe` 含 `SmartZip 4.15.54`(2)、`删除源压缩包`(13)、`删除嵌套中间压缩包`(2)、`不删除原压缩包`(1)。

## 4. 遗留与风险

- P1 对 EOCD 磁盘号异常为 0 的 3 卷以上压缩包只能凭跨卷结构推断至少缺 `.z01`（expectedVolumes 报 2），标准写入器（磁盘号>0）仍给出准确缺失卷清单；此类异常包仍会 `blocked` 并拒绝启动解压。
- P3 旧版无 PID 命名目录按 60 分钟超时回收；新版本死 PID 目录立即回收；若 PID 被无关存活进程复用，为安全会保留该目录直到该进程退出。
- P5 取消密码弹窗依赖预览主窗口管道断开/进程退出；极端情况 `Stop(true)` 在关管道后最多等待 2 秒再结束弹窗进程。真实 308MB/4GB 大包未在 VM 重跑，由合成加密/普通预览与既有 preview-auto 25 项覆盖。
- P7 对未预期的其它系统异常仍显示 `程序异常：原消息`（英文 `Program error: ...`），只把常见文件系统错误映射为友好原因。
- 设置页仅映射三种规范组合；旧配置 `1/1` 读取显示 ② 且不主动改写，用户切换选项时才写回规范组合。
- 回收站历史测试残留 81→53 未清理/未恢复，按报告与主人要求只记录现状与过滤策略；真实素材大包成功解压/真实分卷成功解压仍受铁律限制未在真实私有数据上执行。

## 5. 证据文件

- `report.md`（本报告）
- `build.log`、`quick-run.log`、`quick-summary.json`、`fixes-41554-summary.log`
- `detect-summary.log`、`cli-agent-summary.log`、`vault-priority-summary.log`
- `settings-switches-ui.log`、`preview-password-ui.log`、`preview-password-ui-harness.log`
- `preview-cache-fixes-ui-harness.log`、`preview-cache-fixes-ui-summary.log`、`preview-layout.log`
- `preview-auto-summary.tsv`、`preview-auto-summary.json`、`preview-auto-harness.log`
- `selftest-ui.log`、`i18n-ui.log`、`vm-run.log`
- `deploy-pre.txt`、`deploy-run.log`、`deploy-stop.log`、`deploy-verify.txt`、`deployed-info.json`、`watch-log-after-tail.txt`
- `deploy-4.15.54.ps1`、`stop-real-smartzip.ps1`
