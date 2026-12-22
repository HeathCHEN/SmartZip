# item 301：SmartZip 下载监视通知提示 + 独立开关

## 改动摘要

- 版本 / build：`4.14-candidate58` / `build 105`（`SmartZip.ahk`：`MainVersion`、`buildVersion`、`buileTime`）。
- 新增三个下载监视系统通知独立开关（ini `[set]`，均默认 `1`，旧配置缺字段启动时自动迁移为 `1`）：
  - `watchNotifyStartup`：下载监视启动时通知（保留「下载监视已启动」toast）。
  - `watchNotifyExtractStart`：开始解压时通知（自动解压每个压缩包时显示「开始解压：文件名」）。
  - `watchNotifyExtractDone`：解压完成时通知（显示「解压完成：文件名」+ 成功/失败结果摘要，失败时带截断概要原因）。
- 复用现有 `TrayTip` 通知机制；`watchSilent=1` 只控制进度/试密码/密码库解锁/手动密码输入/结果窗口，不再吞掉按开关开启的 toast；移除旧版只在非静默模式弹的「开始自动解压 N 个压缩包」批量提示，避免与每文件开始通知重复。
- 同一文件/同一指纹的一次自动解压任务最多提示一次开始和一次完成；文件移出、改名、替换或恢复时清理通知去重记录，避免 watcher 事件重复触发刷屏。
- `resultNotify`（「任务结束后显示解压摘要」弹窗）语义保持不变：手动/右键解压与展示流程模式仍按 `resultNotify` 显示摘要窗；下载监视完成系统通知由 `watchNotifyExtractDone` 独立控制，两者协同不冲突。
- 设置页「运行与日志 → 下载监视」新增「系统通知」分组（三个开关标题/说明一眼区分），「静默后台解压」标题与说明更新为「静默后台解压（不弹进度/结果窗口）」，明确只控制交互窗口、系统通知由上方三个通知开关单独控制；监视状态行同步新文案。通知开关保存后即时生效，不重启 watcher。
- 文档：`README.md`、`ini.md`、`packaging/功能说明.md`、`packaging/使用说明.txt`、`packaging/更新说明.txt` 同步更新。
- 测试脚本：新增 `tools/test-item301-watch-notify.ps1`（真实 toast 通知矩阵与行为）、`tools/test-item301-watch-notify-ui.ps1`（设置页 UI/ini/主题）；更新 `tools/test-item264-watch-ui.ps1` 中静默标题/状态断言。

## 构建与部署

- 构建：`.\build.ps1 -NoDeploy -IniSource .\packaging\ci.ini`；`build\` 与 `Releases\SmartZip_4.14-candidate58\` 的 `SmartZip.exe`/`SmartZip.Settings.exe`/`Contextmenu.exe` SHA256 一致。
- 最终发布包：`Releases\SmartZip_4.14-candidate58`；`Releases\SmartZip_4.14-candidate58.zip` SHA256 `5F244C3C4F2B00CDABBB663EA9319095940CB7FCA47A1B3584DE685CB5566EF4`。
- 部署到 `F:\系统软件\SmartZip`（见 `deploy-run.log`、`deploy-verify.txt`）：
  - `SmartZip.exe` SHA256 `09D3F0F90DD9525DDDEEAC6CA52B7FE7A9725BEC901407F69BAE0F465D1C3B92`，ProductVersion `4.14.0`，与测试包一致。
  - `SmartZip.Settings.exe` SHA256 `FECEA6550D3C268C10FE3FF394A6EC2C6FF78A80A417D80E14F045F4A9E20CBF`。
  - `Contextmenu.exe` SHA256 `C5A9C7AE9423C34F89F574C3E2C844B1DEC5C01FFB7359FFC71D4F1F4F592BE5`。
  - 备份目录：`F:\系统软件\SmartZip\backup_before_4.14.0_20261222_190434`（含旧三个 exe、Update.ps1、SmartZip.ini）。
  - 保留主人现有 ini：仅 `[set] version 104 -> 105` 并补齐三个新通知 key=1（`iniOldKeyCount=117 newKeyCount=120`，无旧 key 缺失），`watchEnabled=1`、`watchAuto=1`、`watchSilent=1` 等原值保留（详见 `deploy-verify.txt`，未输出敏感值）。
- 部署前按约定优雅停止真实 watcher 与设置窗口（`deploy-stop.log`，剩余 0；`deploy-pre.txt` 记录旧进程 PID 1636/39044/31492 与旧哈希）。
- 部署后恢复真实 watcher（`watcher-restored.txt`）：PID `11260`，`watch.pid=11260`，`F:\系统软件\SmartZip\SmartZip.exe --watch`，`watch-mode.txt` 为 `mode=realtime realtime=2 polling=0`；恢复前后 `watch-state.txt` / `watch-records.txt` 哈希不变，未触发真实目录自动解压。

## VM 定向测试（SmartZipTest11）

所有 GUI/通知验证均在 Hyper-V Win11 VM `SmartZipTest11` 的 `tester` 交互会话内使用隔离工作区、隔离 `LOCALAPPDATA` 及合成夹具/合成密码完成，未操作主机键鼠屏，未接触主人真实下载/监视目录。VM 原先 `ToastEnabled=0`，已开启 Windows 通知（`PushNotifications\ToastEnabled=1`、`NOC_GLOBAL_SETTING_TOASTS_ENABLED=1`）并重启 VM 以验证真实 toast。

1. `tools/test-item301-watch-notify.ps1` — **14/14 PASS**（`item301-notify.log`，最终 `SmartZip.exe` 哈希 `09D3…3B92`）：
   - 前置：`UserNotificationListener` 授权 `Allowed`，`ToastEnabled=1`。
   - 三个通知开关全部 8 种组合（全程 `watchSilent=1`、`resultNotify=1`）：启动/开始解压/解压完成 toast 严格按各自开关出现或不出现；内容含文件名与「结果：成功」；每次组合新增通知数与预期一致且 watcher 无可见 UI 窗口；记录方式为「静默后台」。
   - 加密失败包（合成密码夹具）：开始解压 + 解压完成 toast，正文「结果：失败（密码错误或压缩包已损坏…）」含原因概要；无 UI 窗口。
   - 重复触碰目录事件：仅 1 条记录，开始/完成各 1 条通知，不刷屏。
   - 展示流程模式 `resultNotify=0`：不弹「SmartZip - 解压结果通知」窗，开始/完成 toast 仍出现。
   - 展示流程模式 `resultNotify=1`：摘要窗照常弹出并可关闭，开始/完成 toast 同时存在。
   - 手动 `SmartZip.exe x`：`resultNotify=1` 弹摘要窗、`resultNotify=0` 不弹，且均不产生下载监视 toast。
2. `tools/test-item301-watch-notify-ui.ps1` — **6/6 PASS**（`item301-notify-ui.log`，使用最终 `SmartZip.Settings.exe` 哈希 `FECEA…20CBF`）：
   - 旧 ini 缺失三个新 key，升级后自动补为 `1`，原有 `watchSilent=1`、`resultNotify=0`、`appearance=light` 等保留。
   - 三个开关无障碍名称准确、默认开启、说明文案包含与静默/resultNotify 的区分；静默开关新标题/说明含「只控制解压交互窗口」「系统通知由上方三个通知开关单独控制…不会被静默模式吞掉」。
   - 布局：四个复选框均在窗口内、互不重叠；截图见 `shots/settings-watch-notify-top.png`、`shots/settings-watch-notify-silent.png`、`shots/settings-watch-notify-dark.png`。
   - 切换三个通知开关写入 ini，watcher PID 不变（不重启）；重开设置后状态持久化；状态行显示「静默后台解压（不弹进度/结果窗口）」。
   - 暗色主题下控件状态/可读性/窗口内布局正常。
3. 相关定向 UI 回归 `tools/test-item264-watch-ui.ps1` — **4/4 PASS**（`item264-watch-ui.log`，静默标题/状态断言已更新为新文案；展示流程/静默模式真实解压行为通过）。
4. 未执行全量回归（按主人规矩只做定向测试）。

## 证据文件

- 通知行为测试输出：`evidence/item301/item301-notify.log`
- 设置页 UI 测试输出：`evidence/item301/item301-notify-ui.log`
- 相关 UI 回归输出：`evidence/item301/item264-watch-ui.log`
- 真实 toast 截图：`shots/toast-startup-example.png`、`shots/toast-extract-start-example.png`、`shots/toast-extract-done-example.png`
- 摘要窗与完成 toast 共存截图：`shots/result-dialog-toast-coexist.png`
- 设置页截图：`shots/settings-watch-notify-top.png`、`shots/settings-watch-notify-silent.png`、`shots/settings-watch-notify-dark.png`
- 部署/恢复记录：`deploy-pre.txt`、`deploy-stop.log`、`deploy-run.log`、`deploy-verify.txt`、`watcher-restored.txt`

## 风险与遗留

- VM 的 `test-item265-watch-layout-ui.ps1` 定向复跑中布局/记录两用例通过，托盘菜单用例因测试机此前多次重启 Explorer/清理托盘图标留下的环境状态未弹出菜单（本次未改托盘菜单，且 item264-ui 已覆盖状态/记录路径）；未作为本次改动阻塞项。
- 真实主机 watcher 已恢复，但部署时关闭的主人设置窗口没有自动重新打开；watcher 恢复启动时按默认 `watchNotifyStartup=1` 会正常显示一次「下载监视已启动」toast。
- VM 开启系统通知与测试进程的隔离 `LOCALAPPDATA` 仅用于测试；生产代码未读取真实密码/下载内容，证据日志不含敏感配置值。
