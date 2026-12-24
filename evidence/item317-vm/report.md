# SmartZip item 317：下载监视合并复制通知 + 复制后删除原解压结果开关 + 复制结果页归类

版本：**4.15-candidate68（build 116）**

## 改动摘要

### A. 下载监视通知合并
- `SmartZip.ahk`：`WatchService.Extract()` 返回值新增本次复制信息（`copy.enabled/attempted/state/partialSkipped`，状态来自 `copySucceeded/copyFailed/copyWasCancelled/copyWasSkipped/mojibakeSkippedCopy`）；`Process()` 将其传给 `NotifyExtractDone(..., copyInfo)`。
- `WatchService.NotifyExtractDone()` 在本次确实走了复制时，不再弹旧「解压完成」文案，而是在复制完成/失败/取消/跳过后只弹一条合并通知，中英文同步：
  - 成功：「解压完成、复制完成：文件名」+「结果：成功」 / `Extraction completed, copy completed: ...` / `Result: Success`
  - 失败：「解压完成、复制失败：文件名」+「结果：失败（原因）」 / `Extraction completed, copy failed: ...` / `Result: Failed (reason)`
  - 取消：「解压完成、复制已取消：文件名」+「结果：已取消」 / `Extraction completed, copy cancelled: ...` / `Result: Cancelled`
  - 跳过：「解压完成、复制已跳过：文件名」+「结果：成功（已跳过复制：结果仍是压缩包）」 / `Extraction completed, copy skipped: ...` / `Result: Success (copy skipped: ...)`
- 开工通知（`watchNotifyExtractStart`）仍在解压开始时发送，时机不变；未开启复制（`copyTo=0`）或解压本身失败未进入复制时保持原「解压完成：文件名」文案与时机；仍由 `watchNotifyExtractDone` 开关、`NotifyOnce` 单次去重与语言设置控制。
- `ui/Localization.cs`：补充新通知标题/取消结果的翻译模式；`ui/LocalizationStrings.tsv` + `ui/LocalizationStrings.ahk` 更新「解压完成时通知」说明文案（中英文）。

### B. 复制后删除原解压结果（`delAfterCopy`）
- 设置页开关文案改为「复制成功后删除原解压结果，只保留复制副本」，说明写明删除原解压结果、只保留复制副本、原始压缩包仍由「常规」页决定、默认关闭、复制失败/取消/跳过时保留解压结果（中英文同步）；默认值保持 `delAfterCopy=0`。
- `SmartZip.ahk` `CopyOutputs()`：删除条件收紧为「本次复制确实成功且没有失败/取消/跳过」；删除成功后向 Windows Shell 发送 `ShellNotifyDeleted`，让资源管理器及时刷新；普通解压与下载监视自动解压共用同一流水线。
- `WatchService.Extract()`：开启 `delAfterCopy` 后产物虽被删除，仍把 `deletedAfterCopy` 中的原产物路径纳入返回值，修复监视记录/状态「产物路径」变空的问题；目标副本、原始压缩包（按 `delSource`/`delWhenHasPass`）规则不变。
- 验证结果：普通解压（`archive-name`、`direct`、多顶层产物、`delSource=1`）与下载监视两条链路复制成功后都删除原解压结果、保留目标副本；复制失败、取消、跳过时保留解压结果；`delAfterCopy=0` 时原解压结果与目标副本同时保留。

### C. 复制结果页归类
- `ui/SettingsWindow.cs`：把「复制结果」页从「解压设置」分组移到「文件处理」分组（排在「排除与重命名」之后）；页面标题、图标 `\uE8C8` 与设置项 id（`copyTo`/`copyToDir`/`delAfterCopy`/`copyCancelCleanup`）保持不变，导航/搜索定位与既有深链兼容。
- 同步更新中英文说明与 `README.md`、`packaging/功能说明.md`、`packaging/使用说明.txt`、`ini.md`、`packaging/SmartZip-Agent.md`、`packaging/更新说明.txt`、`packaging/ReleaseNotes.en.txt` 中涉及的分组位置和开关名称；更新 `tools/selftest-ui.ps1` 页面定位分组、`tools/test-i18n-ui.ps1` 页面断言、`tools/test-detect.ps1` / `tools/test-cli-agent.ps1` 版本断言。

## 测试（定向，未跑全量回归）

### 主机无头回归（隔离工作区/合成夹具）
- `tools/test-item317-copy-watch.ps1` — **8/8 PASS**（`host-item317-headless.log`）
- `tools/test-detect.ps1` — **9/9 PASS**（`host-test-detect.log`）
- `tools/test-cli-agent.ps1` — **9/9 PASS**（`host-test-cli-agent.log`）

### Win11 测试机 SmartZipTest11（PowerShell Direct + tester 交互会话，隔离工作区/合成夹具）
- `tools/test-item317-copy-watch.ps1` — **8/8 PASS**（`item317-headless.log`，exit 0）
- `tools/test-item317-watch-copy-notify.ps1`（真实 toast）— **8/8 PASS**（`item317-notify.log`，exit 0）：
  - 复制成功只弹一条合并通知「解压完成、复制完成：copyok.zip / 结果：成功」，无旧「解压完成：」文案；原解压结果保留（delAfterCopy=0）
  - 复制失败「解压完成、复制失败：copyfail.zip / 结果：失败（目标文件夹为空）」，解压结果保留
  - 复制+删除成功「解压完成、复制完成」，目标副本保留、监视目录原解压结果删除、源压缩包保留、记录产物路径保留
  - 结果仍是压缩包被跳过「解压完成、复制已跳过：copy-skip.zip / 结果：成功（已跳过复制：结果仍是压缩包）」，原结果保留
  - 英文界面通知标题 `SmartZip Download Watch` 与合并文案 `Extraction completed, copy completed: copyen.zip / Result: Success`
  - 未开启复制保持原「解压完成：nocopy.zip / 结果：成功」
  - 展示流程模式取消复制窗口后「解压完成、复制已取消：cancelcopy.zip / 结果：已取消」，原解压结果保留
- `tools/test-i18n-ui.ps1` — **24/24 PASS**（`i18n-ui.log`，exit 0），含新增断言：
  - `copy_results_page_in_file_processing_zh`：复制结果在「文件处理」分组、不在「解压设置」；新开关文案/说明可见、默认关闭、切换写入 ini（1/0）
  - `copy_results_page_in_file_processing_en`：英文页在 `File processing` 分组、英文开关文案与说明、无中文残留
  - 全 16 页英文无残留、明暗主题、英文搜索、重启保持等原用例全部通过
- `tools/test-item301-watch-notify.ps1`（旧通知行为回归）— **14/14 PASS**（`item301-notify.log`，exit 0）：8 种通知开关组合、失败摘要、去重、静默/resultNotify 协同、手动解压无监视通知
- 截图见 `shots/`：`item317-toast-copy-success.png`、`item317-toast-copy-fail.png`、`item317-toast-copy-del.png`、`item317-toast-copy-en.png`、`item317-toast-copy-cancel.png`、`zh-copy-results-light.png`、`en-copy-results-light.png`、`zh-general-light.png`、`en-general-light.png`、`en-download-watch-light.png`、`zh-home-light.png`

## 构建与部署

- 构建：`pwsh -NoProfile -File .\build.ps1 -IniSource .\packaging\ci.ini -SkipTest`；发布包 `Releases\SmartZip_4.15-candidate68`，zip `Releases\SmartZip_4.15-candidate68.zip` SHA256 `A6501E2AC2469B8736EA26C3B96BBFF5F16E7102AEFA86A9F85B371783444A09`。
- 部署到 `F:\系统软件\SmartZip`（`deploy-console.log`、`deploy-console-final.log`、`deploy-verify.json`）：
  - 部署前优雅停止 watcher（向「SmartZip 目录监视」窗口发 `WM_CLOSE`），并优雅关闭当时打开的设置窗口（PID 25184）与主进程（PID 26168）；部署后恢复 watcher（最终 PID `49840`，`"F:\系统软件\SmartZip\SmartZip.exe" --watch`）。
  - 恢复后 `watch-mode.txt`：`version=1 mode=realtime realtime=2 polling=0 degraded=`；`watch-state.txt` 与 `watch-records.txt` 的 SHA256 与部署前一致（未误处理主人真实监视目录文件）。
  - 备份目录：`F:\系统软件\SmartZip\backup_before_4.15-candidate68_20261225_011856`（首次部署前原始 4.15 build115 exe/ini）、`F:\系统软件\SmartZip\backup_before_4.15-candidate68_20261225_011935`（最终部署前候选包 exe/ini）；原始 ini 不纳入仓库证据，仅保留在部署机备份目录及本地忽略目录 `build/item317-deploy/`。
  - 主人真实 `SmartZip.ini`：仅 `[temp] version` 由 `115` 迁移为 `116`（首次部署），其余键值全部保留；`copyTo=1`、`copyToDir=D:\UNCHARTED Legacy of Thieves Collection\ASMR`、`delAfterCopy=0` 未被改动，删除开关留给主人自行在「文件处理 → 复制结果」开启。
  - 部署文件与发布包哈希一致（`PackageMatchAll=True`），`SmartZip.exe info` 返回 `version=4.15-candidate68`、`build=116`、`buildTime=2026/12/25 02:00:00`。
  - 说明：部署时为替换 exe 优雅关闭了主人当时打开的设置窗口（未重新打开），恢复的只有下载监视后台进程；重新双击 `SmartZip.exe` 即可看到新的「文件处理 → 复制结果」页面。

## 未做 / 风险

- 按要求只做定向验证，未跑全量回归（`selftest.ps1` / `selftest-ui.ps1` 全量）。
- 合并通知取消了「提前单独弹解压完成」的旧行为：仅当本次确实进入复制流程（`copyTo=1` 且本次有可复制产物）时生效；复制前失败/无产物/未开启复制仍保持旧文案。
- 历史遗留说明：`tools/get-release-notes.ps1` 按 `SmartZip <MainVersion>` 精确匹配标题，而 candidate 版本说明沿用历史格式 `SmartZip 4.15-candidate68（build 116）`，该脚本仅用于正式版本校验；正式发版时仍按既有流程改为正式版本标题。
