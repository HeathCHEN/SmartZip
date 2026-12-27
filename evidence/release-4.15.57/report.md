# SmartZip 4.15.57（build 172）：设置页删除源/中间压缩包选项视觉重做与部署证据

- 日期：2026-12-27
- 分支：`HeathCHEN/cleanup-conservative`（基线 `4ce69f6` / 4.15.56 build 171）
- 发布包：`Releases\SmartZip_4.15.57`
  - `SmartZip_4.15.57.zip` SHA-256：`C9507B6553124F84ACBC8E0CC29F705CE9A1B43B84D6746949D4543FF0E02BCF`
  - `SmartZip.exe` SHA-256：`C042ADEBABFB05B27CC862EE924C7318B2BB0D315D02E9CD6A268B4B9A850655`（FileVersion 4.15.57.0 / ProductVersion 4.15.57，buildTime 2026/12/27 22:10:00）
  - `SmartZip.Settings.exe` SHA-256：`80CAB9434B9ACF4906992583FEFD81A7000C665C864DA0A83B857D63653E8406`
  - `Contextmenu.exe` SHA-256：`B0AA467084A206BA0063E55677FE8ECB00D237B4CB1B38AD719230F7B8C54736`（保持 3.5.0.0 / 4.15.0）
- 保护：宿主测试走 `tools/isolate-test-env.ps1` 隔离 `LOCALAPPDATA`/`TEMP`，只用合成配置与合成夹具；未触碰主人真实密码库/压缩包/PreviewCache；UI 只在 VM `SmartZipTest11` 运行，结束清理 `C:\SmartZipCleanupTest` 并 `Stop-VM -Save`；未提交 `setup.inf`、`setup.rpt`；截图仅截取右侧设置区域，不含用户名/路径。

## 1. 视觉改动：单个总开关 + 两个保留粒度选项

主人纠正：不要原生 RadioButton 三选一，改为「删除原压缩包和中间产物」一个总开关，底下两个选项「保留中间产物」「保留原压缩包」控制粒度。

- 卡片结构（`ui/SettingsWindow.cs` `DeleteSourceCard`）：
  - 总开关 `ToggleSwitch` 行：**删除原压缩包和中间产物**（主标签 14px + 13px 灰色说明，自动换行，与其它 RowCard 设置行字号/对齐/开关样式一致）；
  - 下方同卡片内两行 `ToggleSwitch` 粒度选项：**保留中间产物**、**保留原压缩包**（各有说明文字，整行可点击，关闭总开关时置灰禁用并显示关闭）；
  - 原「删除嵌套中间压缩包」独立行合并进此卡片，不再有未套模板的原生单选圆点；旧三选一卡片/标签与独立行已移除。
- 语义与 ini 映射（`delSource` / `delWhenHasPass` / `delIntermediate` 兼容，后端删除逻辑未改动）：
  - 总开关关闭 → `delSource=0, delWhenHasPass=0, delIntermediate=0`（全部保留）；
  - 总开关开启 → 默认 `delSource=1, delWhenHasPass=0, delIntermediate=1`（两类都回收）；
  - 勾选「保留中间产物」→ `delIntermediate=0`，原压缩包仍删除；
  - 勾选「保留原压缩包」→ `delSource=0, delWhenHasPass=0`，`delIntermediate=1`，只回收中间包；
  - 两个「保留」选项互斥（同时只保留一类；要全部保留请关闭总开关）；
  - 旧配置 `delWhenHasPass=1`（含旧 `1/1`、`0/1`）：总开关显示开启、「保留原压缩包」关闭、按 `delIntermediate` 显示「保留中间产物」；打开设置不改写既有 ini 值。
- 中英文本地化：`ui/LocalizationExtra.tsv` 新增 6 条词条并运行 `tools/update-localization.ps1` 重建 `ui/LocalizationStrings.ahk`（1247 条）；英文界面完整显示（i18n 套件通过）。
- 自动化测试更新：`tools/test-settings-switches-ui.ps1` 替换为总开关/粒度/互斥/旧配置不改写/说明完整显示等用例（总 26 CASE）。

### 1.1 视觉前后对比（VM 截图）

- 改前（4.15.56 build 171，原生 RadioButton 三选一 + 独立「删除嵌套中间压缩包」行）：
  - 中文：`settings-delete-source-before-zh.png`
  - 英文：`settings-delete-source-before-en.png`
- 改后（4.15.57 build 172，总开关 + 「保留中间产物」「保留原压缩包」）：
  - 中文：`settings-delete-source-after-zh.png`
  - 英文：`settings-delete-source-after-en.png`
- 截图为同一套合成配置（`delSource=1, delWhenHasPass=0, delIntermediate=0`，即总开关开启、保留中间产物开启、保留原压缩包关闭），1496x1032 窗口、右侧设置区域裁剪；核对三项标签与说明完整显示、开关与其它设置行一致、无截断/溢出。

## 2. 测试结果

### 宿主（隔离 `LOCALAPPDATA`/`TEMP`，合成夹具）

- `pwsh .\build.ps1 -NoDeploy`：`Releases\SmartZip_4.15.57`，版本 `4.15.57 (build 172)`（`build.log`）。
- `run-regression.ps1 -Profile quick -Only settings-contract -Package Releases\SmartZip_4.15.57`：**1 suite / PASS=31 / FAIL=0 / SKIP=0**（`quick-settings-contract.log`、`quick-summary.json`）。
- 未跑全量 quick/headless/UI 套件（按主人成本要求只跑 settings-contract 相关 + VM 定向）。

### VM Win11 `SmartZipTest11`（最终包，隔离根/合成夹具，结束清理并 `Stop-VM -Save`）

- `test-settings-switches-ui.ps1`：**26/26 PASS**（`settings-switches-ui.log`）：
  - `delete_source_master_loads_default_granularity`：总开关开、保留中间产物关、保留原压缩包开（0/0/1）；
  - `delete_source_old_cards_removed`：旧 `删除源压缩包设置` / `不删除原压缩包` RadioButton / `删除嵌套中间压缩包` CheckBox 均不存在；
  - `delete_source_rows_and_descriptions_visible`：三行 CheckBox 宽 992（整行可点），三段说明完整显示宽度 939、高度 35/17/17，不越出窗口；
  - `delete_source_master_off_keeps_all_and_disables_options`：关闭总开关写 0/0/0，子选项禁用且关闭；
  - `delete_source_master_on_deletes_both_by_default`：重新开启写 1/0/1，子选项可用且关闭；
  - `delete_source_keep_intermediate_granularity`：勾选保留中间产物 → 1/0/0 且保留原压缩包保持关闭；
  - `delete_source_keep_original_granularity_mutually_exclusive`：勾选保留原压缩包 → 0/0/1，互斥取消保留中间产物，总开关保持开启；
  - `delete_source_uncheck_keep_original_deletes_originals`：取消保留原压缩包 → 1/0/1；
  - `delete_source_legacy_1_1_shows_master_without_rewriting_ini`：旧 1/1/0 显示总开关开、保留中间产物开、保留原压缩包关，ini 保持 1/1/0；
  - `delete_source_legacy_0_1_shows_master_without_rewriting_ini`：旧 0/1/0 显示总开关开、保留中间产物开、保留原压缩包关，ini 保持 0/1/0；
  - `delete_source_restore_baseline_via_granularity`：通过「保留原压缩包」恢复基线 0/0/1；
  - 原有开关矩阵（9 项 roundtrip + 同名文件夹/自动识别行为联动）全部 PASS。
- `test-i18n-ui.ps1`：**26/26 PASS**（`i18n-ui.log`、`i18n-ui-test.log`；英文全部页面无残留中文，总开关/保留选项英文完整，窄窗无溢出）。
- 截图阶段（同一 VM 阶段，旧包 4.15.56 vs 新包 4.15.57）：中/英各 2 张，见 1.1。
- VM 清理（`vm-cleanup.txt`）：删除 `C:\SmartZipCleanupTest` 后 `guest_test_root_exists_after=False`、测试进程 0、真实 PreviewCache 483→483、`Stop-VM -Save` 后 `vm_state_after_stop=Saved`。
- 覆盖说明：本轮按主人要求只跑 settings-contract + VM `settings-switches-ui` + `test-i18n-ui` + 截图，未重跑全量 `selftest`/全部 UI/notify 套件。

## 3. 部署校验（`F:\系统软件\SmartZip`）

证据：`deploy-pre.txt`、`deploy-stop.log`、`deploy-run.log`、`deploy-verify.txt`、`deployed-info.json`、`watch-log-after-tail.txt`、`vm-cleanup.txt`。
- 优雅停止：部署前运行的 watcher（PID 13484）、任务列表窗口（PID 33496 + Settings 43636）、隐藏通知宿主（PID 47308）经 `stop-real-smartzip.ps1` 正常关闭，`AFTER remaining=0`。
- 备份：`F:\系统软件\SmartZip\backup_before_4.15.57_20261227_221439`（含原 `SmartZip.exe`/`SmartZip.Settings.exe`/`Contextmenu.exe`/`SmartZip.ini`/文档；备份 ini SHA-256 `68DF7C7C3C1F2E9BCFAB2D3C753A987B127093EEBF9AC2E110E4E0914788C9BD` 与部署前一致）。
- 文件与版本：部署文件逐文件 SHA-256 与包一致（`package_match=True`）：SmartZip.exe `C042ADEB…`、SmartZip.Settings.exe `80CAB943…`、Contextmenu.exe `B0AA4670…`、README/ini.md/功能说明/SmartZip-Agent 全部一致；SmartZip.exe FileVersion `4.15.57.0` / ProductVersion `4.15.57`；Contextmenu 保持 `3.5.0.0` / `4.15.0`；`info` 退出码 0，`version=4.15.57 build=172 buildTime=2026/12/27 22:10:00`。
- 主人 `SmartZip.ini` 逐键核对：129→129 键，无缺键/新增键，仅 `temp|version` 171→172；保留 `delSource=1,delWhenHasPass=0,delIntermediate=0` 与通知开关 `watchNotifyEnabled=1,watchNotifyStartup=1,watchNotifyExtractStart=1,watchNotifyExtractDone=1`；未改动其它键、未读取/写入密码值。
- watcher 与隐藏通知宿主：恢复 watcher PID **51380**（alive，`watch-mode=version=1 mode=realtime realtime=2 polling=0 degraded=`）；启动通知按机制拉起隐藏通知宿主 PID **7288**（`--watch-notify "C:\Users\Administrator\AppData\Local\SmartZip\watch-notify\E314EB07"`）；`deployed_process_count=2`（watcher=1、notify host=1）、`visible_deployed_windows=0`。
- 数据保护：`watch-state.txt`/`watch-records.txt` SHA-256 部署前后完全一致；真实 PreviewCache 文件数 `0→0`；`watch-notify` 队列目录 1 个。
- 编译产物标记：`SmartZip.exe` 含 `MainVersion`(11)、`delIntermediate`(8)、`delSource`(14)、`delWhenHasPass`(12)；`SmartZip.Settings.exe` 含 `SmartZip 4.15.57`(2)、`删除原压缩包和中间产物`(2)、`保留中间产物`(4)、`保留原压缩包`(9)、`Keep intermediate archives`(4)。

## 4. 限制与风险

- 新界面不再暴露旧「仅删除用密码解压成功的原压缩包」（`delWhenHasPass=1, delSource=0`）独立入口；旧配置加载时按总开关开启 + 保留原压缩包关闭显示且不主动改写，原密码限定删除行为继续生效；用户主动切换原压缩包保留选项或总开关后写回规范组合。
- 总开关开启时两个「保留」选项互斥，不能同时保留两类；要全部保留需关闭总开关（关闭时三个删除键写 0）。
- 本轮未跑全量 `selftest`/`headless`/UI/notify 套件；后端删除/ini 读写逻辑未改动，行为联动仅覆盖既有 CLI 同名文件夹/自动识别用例与 settings-contract 31 项。
- 旧 `delWhenHasPass=1` 配置若在界面中先关闭再开启总开关，会按默认删除两类写回（规范化），属于用户主动操作触发。

## 5. 证据文件

- `report.md`（本报告）
- `settings-delete-source-before-zh.png`、`settings-delete-source-before-en.png`
- `settings-delete-source-after-zh.png`、`settings-delete-source-after-en.png`
- `build.log`、`quick-settings-contract.log`、`quick-summary.json`
- `settings-switches-ui.log`、`i18n-ui.log`、`i18n-ui-test.log`
- `vm-run.log`、`vm-cleanup.txt`
- `deploy-pre.txt`、`deploy-stop.log`、`deploy-run.log`、`deploy-verify.txt`、`deployed-info.json`、`watch-log-after-tail.txt`
- `deploy-4.15.57.ps1`、`stop-real-smartzip.ps1`
