# SmartZip item 317：下载监视分开通知（解压完成/复制完成）+ 复制后删除原解压结果开关 + 复制结果页归类

版本：**4.15-candidate68（build 116）**

> 需求更新记录：首轮按主人最初要求实现过「解压完成、复制完成」合并通知（提交 `803e65f`）；随后主人改口要求改为分开弹两条，已按新要求改回分开提示并重新同步测试、i18n、文档与部署，本报告与当前 HEAD 为最终行为。

## 改动摘要

### A. 下载监视分开通知（解压完成 / 复制完成）
- 最终行为：自动解压结束时（复制开始前）先弹「解压完成：文件名」+ 成功/失败结果摘要；如果本次还需要自动复制（`copyTo=1` 且实际进入复制），复制结束后再单独弹一条「复制完成：文件名」+ 结果行，如实说明成功/失败/已取消/已跳过（两条通知分开，不合并）。
  - 成功：`解压完成：name / 结果：成功` → `复制完成：name / 结果：成功`（英文 `Extraction completed: name / Result: Success` → `Copy completed: name / Result: Success`）
  - 复制失败：`解压完成：name / 结果：成功` → `复制完成：name / 结果：失败（原因）`（英文 `Result: Failed (reason)`）
  - 复制取消：`解压完成：name / 结果：成功` → `复制完成：name / 结果：已取消`（英文 `Result: Cancelled`）
  - 复制跳过（结果仍是压缩包）：`解压完成：name / 结果：成功` → `复制完成：name / 结果：已跳过（结果仍是压缩包）`（英文 `Result: Skipped (result is still an archive)`）
  - 未开启复制（`copyTo=0`）或解压本身失败未进入复制：保持原「解压完成：文件名」文案与时机，不弹复制完成。
- `SmartZip.ahk`：
  - `CopyOutputs()` 拆为包装器 + `CopyOutputsCore()`：包装器在复制核心前触发 `WatchService.NotifyWatchExtractStage()`（复制前快照解压阶段结果），复制结束后触发 `WatchService.NotifyWatchCopyStage()`（只看本次复制新产生的失败/状态，如实得到成功/失败/取消/跳过）；触发间隔 `Sleep(250)`，避免复制极快/跳过时两条通知在 Shell 侧被顶掉。
  - `WatchService.Extract()` 接收当前监视项并传入 `zip.watchNotifyItem`，返回 `extractNotified/copyNotified` 供兜底路径判断是否需要补发；同时保留 `deletedAfterCopy` 产物路径（修复开启复制后删除时监视记录产物路径为空）。
  - `NotifyOnce` 扩展为 `started` / `done`（解压完成）/ `copy`（复制完成）三个阶段各自去重；`NotifyExtractDone` 恢复原「解压完成」文案；新增 `NotifyWatchExtractStage` / `NotifyWatchCopyStage` / `NotifyCopyDone`。
  - 开关语义：`watchNotifyStartup` 控制启动通知；`watchNotifyExtractStart` 控制开始解压通知（时机不变）；`watchNotifyExtractDone` 同时控制「解压完成」与「复制完成」两条完成类通知（关闭时两条都不弹，开始解压仍按开始开关显示）；与 `watchSilent`/`resultNotify` 相互独立（静默后台也会按开关弹 toast，展示流程的摘要弹窗仍只由 `resultNotify` 控制）。
- `ui/SettingsWindow.cs`、`ui/LocalizationStrings.tsv`、`ui/LocalizationStrings.ahk`：更新「解压完成时通知」中英文说明（明确复制后会再单独弹「复制完成」，两条不合并，均由本开关控制）。
- `ui/Localization.cs`：新增 `复制完成：` 与 `结果：已跳过（…）` 翻译模式，移除合并通知标题模式。

### B. 复制后删除原解压结果（`delAfterCopy`）
- 「文件处理 → 复制结果」页开关文案改为「复制成功后删除原解压结果，只保留复制副本」，说明写明删除原解压结果、只保留复制副本、原始压缩包仍由「常规」页决定、默认关闭、复制失败/取消/跳过保留解压结果（中英文同步）；默认值保持 `delAfterCopy=0`。
- `SmartZip.ahk` `CopyOutputsCore()`：删除条件收紧为「本次复制确实成功且没有失败/取消/跳过」；删除成功后发送 `ShellNotifyDeleted` 刷新资源管理器；普通解压与下载监视共用同一流水线。
- 验证结果：普通解压（`archive-name`、`direct`、多顶层产物、`delSource=1`）与下载监视两条链路复制成功后删除原解压结果、保留目标副本；复制失败、取消、跳过保留解压结果；`delAfterCopy=0` 同时保留原解压结果与副本。

### C. 复制结果页归类
- `ui/SettingsWindow.cs`：「复制结果」页从「解压设置」移到「文件处理」分组（排在「排除与重命名」之后）；页面标题、图标 `\uE8C8`、设置项 id（`copyTo`/`copyToDir`/`delAfterCopy`/`copyCancelCleanup`）不变，导航/搜索定位与既有深链兼容。
- 同步更新 README、`packaging/功能说明.md`、`packaging/使用说明.txt`、`ini.md`、`packaging/SmartZip-Agent.md`、`packaging/更新说明.txt`、`packaging/ReleaseNotes.en.txt`；更新 `tools/selftest-ui.ps1` 页面定位分组、`tools/test-i18n-ui.ps1` 页面与开关断言、`tools/test-detect.ps1`/`tools/test-cli-agent.ps1` 版本断言。

## 测试（定向，未跑全量回归）

### 主机无头回归（隔离工作区/合成夹具）
- `tools/test-item317-copy-watch.ps1` — **8/8 PASS**（`host-item317-headless.log`）
- `tools/test-detect.ps1` — **9/9 PASS**（`host-test-detect.log`）
- `tools/test-cli-agent.ps1` — **9/9 PASS**（`host-test-cli-agent.log`）

### Win11 测试机 SmartZipTest11（PowerShell Direct + tester 交互会话，隔离工作区/合成夹具）
- `tools/test-item317-copy-watch.ps1` — **8/8 PASS**（`item317-headless.log`，exit 0；监视用例已按用例隔离 LOCALAPPDATA）
- `tools/test-item317-watch-copy-notify.ps1`（真实 toast）— **9/9 PASS**（`item317-notify.log`，exit 0；1 项前置 toast 访问 + 8 项行为用例）：
  - 复制成功：只收到开始 + 解压完成 + 复制完成三条独立通知；`解压完成：copyok.zip / 结果：成功` 与 `复制完成：copyok.zip / 结果：成功`，无合并文案，解压完成时间不晚于复制完成；原解压结果保留（delAfterCopy=0）
  - 复制失败：`解压完成：copyfail.zip / 结果：成功` + `复制完成：copyfail.zip / 结果：失败（已启用复制到文件夹，但目标文件夹为空）`，解压结果保留
  - 复制+删除成功：两条独立通知；目标副本保留、监视目录原解压结果删除、源压缩包保留、记录产物路径保留
  - 复制跳过：`解压完成：copy-skip.zip / 结果：成功` + `复制完成：copy-skip.zip / 结果：已跳过（结果仍是压缩包）`，原结果保留
  - 英文界面：四/三条通知标题 `SmartZip Download Watch`，`Extraction completed: copyen.zip / Result: Success` + `Copy completed: copyen.zip / Result: Success`
  - 未开启复制：只有开始 + 原 `解压完成：nocopy.zip / 结果：成功`，无复制完成通知
  - 展示流程模式取消复制窗口：开始 + `解压完成：cancelcopy.zip / 结果：成功` + `复制完成：cancelcopy.zip / 结果：已取消`，原解压结果保留
  - `watchNotifyExtractDone=0`：开始通知仍显示，解压完成与复制完成两条都不弹；复制本身仍执行
- `tools/test-i18n-ui.ps1` — **24/24 PASS**（`i18n-ui.log`，exit 0），含新增断言：
  - `copy_results_page_in_file_processing_zh`：复制结果在「文件处理」分组、不在「解压设置」；新开关文案/说明可见、默认关闭、切换写入 ini（1/0）
  - `copy_results_page_in_file_processing_en`：英文页在 `File processing` 分组、英文开关文案与说明、无中文残留
  - 全 16 页英文无残留、明暗主题、英文搜索、重启保持等原用例全部通过
- `tools/test-item301-watch-notify.ps1`（旧通知行为回归）— **14/14 PASS**（`item301-notify.log`，exit 0）：8 种通知开关组合、失败摘要、去重、静默/resultNotify 协同、手动解压无监视通知
- 截图见 `shots/`：`item317-toast-copy-success.png`、`item317-toast-copy-fail.png`、`item317-toast-copy-del.png`、`item317-toast-copy-en.png`、`item317-toast-copy-cancel.png`、`zh-copy-results-light.png`、`en-copy-results-light.png`、`zh-general-light.png`、`en-general-light.png`、`en-download-watch-light.png`、`zh-home-light.png`

## 构建与部署

- 构建：`pwsh -NoProfile -File .\build.ps1 -IniSource .\packaging\ci.ini -SkipTest`；发布包 `Releases\SmartZip_4.15-candidate68`，zip `Releases\SmartZip_4.15-candidate68.zip` SHA256 `C540516AAC2D6F070DE2B8CEBBFB1FF5AD19BE35FB98609853461E69DE8818FF`。
- 部署到 `F:\系统软件\SmartZip`（`deploy-console-final.log`、`deploy-verify.json`）：
  - 部署前优雅停止 watcher（向「SmartZip 目录监视」窗口发 `WM_CLOSE`），部署后恢复 watcher（最终 PID `66252`，`"F:\系统软件\SmartZip\SmartZip.exe" --watch`）。
  - 恢复后 `watch-mode.txt`：`version=1 mode=realtime realtime=2 polling=0 degraded=`；`watch-state.txt` 与 `watch-records.txt` 的 SHA256 与部署前一致（未误处理主人真实监视目录文件）。
  - 备份目录（均在 `F:\系统软件\SmartZip\`）：`backup_before_4.15-candidate68_20261225_011856`（最初 4.15 build115 原始 exe/ini）、`backup_before_4.15-candidate68_20261225_011935`（首轮候选包）、`backup_before_4.15-candidate68_20261225_015023`（本次最终部署前首轮合并通知候选包）。
  - 主人真实 `SmartZip.ini`：仅 `[temp] version` 由 `115` 迁移为 `116`，其余键值全部保留；`copyTo=1`、`copyToDir=D:\UNCHARTED Legacy of Thieves Collection\ASMR`、`delAfterCopy=0` 未改动，删除开关留给主人自行在「文件处理 → 复制结果」开启。
  - 部署文件与发布包哈希一致（`PackageMatchAll=True`）：`SmartZip.exe` `0E91FD06521F09D4547DEC8DD63F50889CFCB1E08CD7C12937A21C803A74BFFC`、`SmartZip.Settings.exe` `9D310D4C077FFD7255C49BCABFBE641B6A013B88E13C70D42D5B82EA273F42DF`、`Contextmenu.exe` `2887805CEB75556AF05744B7046ED064CB91957512D2C56E3B8B21BE494A36F1`；`SmartZip.exe info` 返回 `version=4.15-candidate68`、`build=116`、`buildTime=2026/12/25 02:00:00`。
  - 说明：部署时为替换 exe 优雅关闭了主人当时打开的设置窗口（未重新打开），恢复的只有下载监视后台进程；重新双击 `SmartZip.exe` 即可看到新的「文件处理 → 复制结果」页面。

## 未做 / 风险

- 按要求只做定向验证，未跑全量回归（`selftest.ps1` / `selftest-ui.ps1` 全量）。
- 复制前先弹「解压完成」后为保证复制极快/跳过时两条通知都在 Shell 中独立出现，会在进入复制前等待约 250ms；不影响普通解压，对下载监视自动复制任务的耗时增加可忽略。
- 历史遗留说明：`tools/get-release-notes.ps1` 按 `SmartZip <MainVersion>` 精确匹配标题，而 candidate 版本说明沿用历史格式 `SmartZip 4.15-candidate68（build 116）`，该脚本仅用于正式版本校验；正式发版时仍按既有流程改为正式版本标题。
