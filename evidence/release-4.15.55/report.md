# SmartZip 4.15.55（build 170）：下载监视通知点击直达任务列表、深链与部署证据

- 日期：2026-12-27
- 分支：`HeathCHEN/cleanup-conservative`（基线 `a0818a9` / 4.15.54 build 169）
- 发布包：`Releases\SmartZip_4.15.55`
  - `SmartZip_4.15.55.zip` SHA-256：`45913232A708E392E7437E7E7F14BB14FEFC14951C99718267E52463C74DB95D`
  - `SmartZip.exe` SHA-256：`913516E84ACDE2954E5F77833DF7418D093F6E6B5D44EBFFD892C99D952F95FB`（FileVersion 4.15.55.0 / ProductVersion 4.15.55，buildTime 2026/12/27 20:30:00）
  - `SmartZip.Settings.exe` SHA-256：`C97D0DDAEDA08D9F79EB4C3BDC9A09925D5407C0B9A2400F2A69014AF3698945`
  - `Contextmenu.exe` SHA-256：`B0AA467084A206BA0063E55677FE8ECB00D237B4CB1B38AD719230F7B8C54736`（保持 3.5.0.0 / 4.15.0）
- 保护：测试均走 `tools/isolate-test-env.ps1` 隔离 `LOCALAPPDATA`/`TEMP`，只用合成夹具；未触碰主人真实密码库/压缩包/PreviewCache；未提交 `setup.inf`、`setup.rpt`、`evidence/realdata-test-4.15.52` 与旧版证据；UI 只在 VM `SmartZipTest11` 运行，结束 `Stop-VM -Save`。

## 1. 需求与实现方式

### 1.1 深链入口与设置窗口页面切换

- 新增 `modules/SettingsDeepLink.ahk`（共享纯函数/约定）：规范深链参数 `--task-list`（同时兼容 `--tasks`、`/task-list`、`/tasklist`）、页面键归一（`tasks`/`task-list`/`tasklist`/`task-log`/`tasklog`/`任务列表` → `tasks`）、设置窗口启动参数拼装（`SettingsWindowCommandArgs`，空外观/语言用空引号占位）、管道 `navigate` 字段构造、`NIN_BALLOONUSERCLICK`（`0x405`/1029）判定与 `SmartZip.NavigateTaskList` 注册窗口消息名。
- `SmartZip.ahk` 主入口：在 `zip.Init(A_Args).Exec()` 之前解析 `SettingsDeepLinkPage(A_Args)`，命中时调用 `Setting("tasks")`；其它入口（无参数、右键/CLI、托盘「打开 SmartZip 设置」）仍走原路径。无参数启动设置仍默认主页。
- `ui/settings/Connection.ahk`：
  - `Setting(initialPage := "")` 复用原单实例逻辑：已有匹配 exe 的「SmartZip 设置」窗口时恢复（若最小化）/激活，并 `PostMessageW` 已注册的 `SmartZip.NavigateTaskList` 消息切换页面后退出；未打开时以目标页创建 `SettingsPanel`，并等待窗口出现后恢复/置前（`SettingsActivateWindow`，最多 3 秒，不阻断正常入口）。
  - `SmartZipWindowConnection.__New(..., initialPage)` 通过 `SettingsWindowCommandArgs` 把 `windowType / appearance / language / page` 传给 `SmartZip.Settings.exe`（原有参数位置保持兼容，空占位用 `""`）。
- `ui/settings/CoreShell.ahk`：设置窗口连接建立/加载后，若带初始页再经管道发送 `navigate tasks`（`NavigateToPage`），作为窗口构造参数之外的第二重确认。
- `ui/Program.cs`：`Main` 参数上限从 5 放宽到 6，读取 `args[5]` 为 `initialPage` 并传给 `SettingsWindow`；工具窗口模式不变。
- `ui/SettingsWindow.cs`：
  - 构造函数新增 `initialPage`，在 `AddNavigation` 之后、窗口首次显示之前调用 `NavigateToPage(initialPage)`，因此未打开设置时首帧就是「任务日志 → 任务列表」（不先闪主页）；`taskPage` 保存任务列表页引用。
  - 在 `SourceInitialized`/`ConfigureNativeFrame` 用 `HwndSource.AddHook` 挂 `SettingsWndProc`，收到 `RegisterWindowMessageW("SmartZip.NavigateTaskList")` 时切到任务列表并 `Show/Restore/Activate`（`BringToFront`）；支持最小化恢复；不新开窗口。
  - 管道 `Receive` 增加 `case "navigate"` 调用 `NavigateToPage(data[1])`。
  - 只新增页面切换/恢复逻辑，不改变设置页导航、默认主页、托盘/右键行为。

### 1.2 下载监视通知点击通道

- 新增 `modules/WatchNotifyHost.ahk`，在主入口 `ini.Init` 之前提供隐藏通知宿主模式：`SmartZip.exe --watch-notify <队列目录>`。
- **watcher 侧**：`WatchTrayTip(text, title)` 保持原签名、标题/正文/开关与 `SMARTZIP_WATCH_TEST_SILENCE=1` 静音逻辑：
  1. 静音时直接返回（不写队列、不启动宿主）；
  2. 否则把标题/正文编码写入 `%LOCALAPPDATA%\SmartZip\watch-notify\<exe路径哈希>\<tick>-<seq>.txt`（临时文件 + 原子改名，按文件名保证顺序），并按需拉起单实例宿主（`Local\SmartZip.WatchNotify.<队列哈希>` 互斥量）；
  3. 入队/启动失败时回退为原 `TrayTip(text, title, 1)`，watcher 自身也注册 `OnMessage(0x404, WatchTrayMessage)` 以兼容回退路径。
- **宿主侧**：
  - 不初始化/迁移 ini、不触碰 PreviewCache；无可见窗口、无控制台、无可见托盘图标。
  - 通过 `Shell_NotifyIconW` 注册一个 `NIS_HIDDEN` 隐藏托盘图标（`uID=1`、回调消息 `0x404`、提示文本「SmartZip 下载监视」），使用与原来一致的 `NIF_INFO` + `NIIF_INFO` 展示通知；标题/正文/中英文文案/图标信息与原 `TrayTip` 一致（现有真实 toast 套件全部通过）。
  - `OnMessage(0x404, WatchTrayMessage)` 仅在 `lParam = 0x405`（`NIN_BALLOONUSERCLICK`）时触发；其他显示/隐藏/超时回调不动作，关闭/忽略通知不影响原行为；不重复弹通知。
  - 点击后 `WatchOpenTaskListSettings()` 调 `AllowSetForegroundWindow(-1)` 并启动 `SmartZip.exe --task-list`，进入上述深链（窗口未开→首帧任务列表；已开→置前/恢复并切页）。
  - 宿主在 watcher 退出后继续存活，所以通知中心里的旧通知仍可点击打开任务列表；watcher 未运行时 `SmartZip.exe --task-list` 本身也可用。
  - 宿主异常经 `OnError` 记日志并安静退出（不弹 AHK 错误框）；看到安装目录 `.smartzip_updating` 时退出以配合自动更新，队列目录连续缺失 30 秒后退出；部署停止脚本可优雅/兜底结束该隐藏宿主。
- 技术选型理由：使用托盘气泡 `NIN_BALLOONUSERCLICK` + 隐藏通知宿主，不注册全局协议、不改注册表/系统设置；相比直接让 watcher 拥有通知，额外隐藏宿主保证 watcher 退出后旧通知仍可点击；相比 WinRT Toast/协议激活，不依赖应用模型注册与额外系统设置，Win10/11 兼容性与现有通知通道一致。

## 2. 测试结果

### 宿主（隔离 LOCALAPPDATA/TEMP，合成夹具）

- 最终包 `pwsh .\build.ps1 -NoDeploy`：`Releases\SmartZip_4.15.55`，`SmartZip.exe` 与 `SmartZip.Settings.exe` 编译成功，zip SHA-256 见上；`evidence/release-4.15.55/build.log`。
- `run-regression.ps1 -Profile quick`：**7 suites / PASS=158 / FAIL=0 / SKIP=0**（`quick-run.log`、`quick-summary.json`）：
  - pipeline-unit 9、settings-contract 31、pipeline-matrix 42、probe-policy 11、preview-cache-fixes 24、fixes-41554 13、新增 settings-deeplink 28。
- 新增 `tools/test-settings-deeplink.ps1`（+ `tools/settings-deeplink-unit.ahk`，登记 quick/headless/full）：纯函数单元 8 CASE（深链参数、页面键、启动参数占位、管道 `navigate` 字段、0x405 判定）+ 源码契约 20 CASE（主入口/连接层/C# 六参数与首帧切页/注册窗口消息/管道 navigate/通知宿主队列与持久化/静默与文案开关不变）全部 PASS（`settings-deeplink-summary.log`）。
- `test-cli-agent.ps1`：**10/10 PASS**（`cli-agent-summary.log`，`info` version=4.15.55 build=170）。
- `test-vault-priority.ps1`：**4/4 PASS**（`vault-priority-summary.log`）。

### VM Win11 `SmartZipTest11`（tester 交互桌面，隔离根/合成夹具，结束 `Stop-VM -Save`）

- 新增 `tools/test-settings-deeplink-ui.ps1`（登记 ui/full）：**7/7 PASS**（`settings-deeplink-ui.log`、`ui-shots/`、`vm-run.log`）：
  1. `deeplink_fresh_open_first_frame_tasks`：无设置窗口时 `--task-list` 首帧即任务列表（`first=tasks observed=[tasks]`，从未出现主页），设置窗口/进程各 1。
  2. `deeplink_existing_minimized_restore_switch_single_window`：无参数启动仍默认主页；最小化后 `--task-list` 恢复/置前（`fg=True`）、切到任务列表，设置窗口/进程保持同一个（`sameProc=True singleHost=True`），`--task-list` 进程退出码 0。
  3. `deeplink_existing_other_page_switches_to_tasks`：已打开设置切到「监听文件」后 `--task-list` 切回任务列表，仍单窗口。
  4. `notification_click_opens_settings_task_list`：合成 zip 触发「开始解压/解压完成/复制完成」通知（watchNotifyStartup/Start/Done=1，copyTo=1），隐藏宿主运行；清空旧通知后真实点击 Win11 通知中心最新卡片，设置窗口打开并落在任务列表，单窗口。
  5. `notification_click_after_watcher_exit_opens_task_list`：全新 watcher 弹出启动通知后强杀 watcher；宿主仍存活，点击通知中心卡片仍打开设置到任务列表。
  6. `deeplink_without_watcher_running_opens_task_list`：无 watcher/宿主进程时 `--task-list` 正常打开任务列表。
  7. `silent_env_still_suppresses_notifications_and_host`：`SMARTZIP_WATCH_TEST_SILENCE=1` 时不启动通知宿主（helperProcs=0）。
- 既有 VM 套件（最终包）：
  - `test-settings-switches-ui.ps1`：**22/22 PASS**（`settings-switches-ui.log`）。
  - `test-preview-cache-fixes-ui.ps1`：**10/10 PASS + OBS 真实 PreviewCache 483→483**（`preview-cache-fixes-ui-summary.log`、`preview-cache-fixes-ui-harness.log`）。
  - `test-preview-layout.ps1`：**5/5 PASS**（`preview-layout.log`）。
  - `test-preview-auto.ps1`：**25/25 ok=True**（`preview-auto-summary.tsv`、`preview-auto-summary.json`、`preview-auto-harness.log`）。
  - `selftest-ui.ps1`：**26/26 PASS**（`selftest-ui.log`）。说明：该套件在连续 VM 舞台中首次运行出现 U01/U02/U03/U04/U05/U09 依赖前台焦点的用例失败，`dismiss.log` 显示 Windows「新通知」窗（`ShellExperienceHost`）抢占前台；按既有测试机环境处理先运行 `dismiss-toast.ps1` 关闭该通知窗后重跑 **26/26 PASS**（`vm-selftest-ui-rerun.log`、`vm-selftest-ui-dismiss.log`），为测试机通知环境问题而非产品回归。
  - `test-i18n-ui.ps1`：**26/26 PASS**（`i18n-ui.log`）。
  - 受影响的通知真实 toast 套件：`test-item301-watch-notify.ps1` **14/14 PASS**（`notify-watch.log`，含三开关 8 组合、失败摘要、去重、静默/resultNotify 协同）、`test-item317-watch-copy-notify.ps1` **9 PASS**（`notify-copy.log`，分阶段解压/复制通知、取消/跳过/英文/开关）、`test-item318-watch-chain-ui.ps1` **4 PASS**（`notify-chain.log`，链路开关/状态/记录/3 层链路通知不逐层刷屏）。

## 3. 部署校验（`F:\系统软件\SmartZip`）

证据：`deploy-pre.txt`、`deploy-stop.log`、`deploy-run.log`、`deploy-verify.txt`、`deployed-info.json`、`watch-log-after-tail.txt`（脱敏）。
- 优雅停止：部署前存在打开的设置窗口（host PID 31740 + Settings PID 14044）与 watcher PID 19012，经 `stop-real-smartzip.ps1` 全部优雅关闭，`AFTER remaining=0`。
- 备份：`F:\系统软件\SmartZip\backup_before_4.15.55_20261227_201605`（含原 `SmartZip.exe`/`SmartZip.Settings.exe`/`Contextmenu.exe`/`SmartZip.ini`/文档，备份 ini SHA-256 `6BE1E3015A460119C223067A5DA402E290D604269613A5F30BE3364463581135` 与部署前一致）。
- 部署文件与包逐文件 SHA-256 一致（`package_match=True`）：SmartZip.exe `913516E8...`、SmartZip.Settings.exe `C97D0DDA...`、Contextmenu.exe `B0AA4670...`、README/ini.md/功能说明/SmartZip-Agent 全部一致。
- 版本：SmartZip.exe FileVersion `4.15.55.0` / ProductVersion `4.15.55`；Contextmenu 保持 `3.5.0.0` / `4.15.0`；`info` exit=0 version=4.15.55 build=170 buildTime=2026/12/27 20:30:00。
- 主人 `SmartZip.ini` 逐键核对：129→129 键，无缺键/新增键，仅 `temp|version` 由 169 迁移为 170；保留 `delSource=1,delWhenHasPass=0,delIntermediate=0` 与通知开关 `watchNotifyEnabled=1,watchNotifyStartup=1,watchNotifyExtractStart=1,watchNotifyExtractDone=1`。
- watcher 恢复：新 PID **53408**（alive=True，`mode=realtime realtime=2 polling=0 degraded=`）；同时由启动通知拉起隐藏通知宿主 PID **34296**（`--watch-notify "C:\Users\Administrator\AppData\Local\SmartZip\watch-notify\E314EB07"`）；`deployed_process_count=2`（1 个 watcher + 1 个隐藏通知宿主），`visible_deployed_windows=0`。
- 数据保护：`watch-state.txt`/`watch-records.txt` SHA-256 部署前后完全一致；真实 PreviewCache 文件数 0→0；`watch-notify` 队列目录 1 个（按 exe 哈希分组）。
- 编译产物标记：`SmartZip.exe` 含 `SettingsDeepLinkTaskListArg`(2)、`SettingsDeepLinkPage`(2)、`WatchNotificationHost`(2)、`WatchNotifyPublish`(2)、`--task-list`(2)、`SmartZip.NavigateTaskList`(1)、`watch-notify`(16)、`NIS_HIDDEN`(3)、`Shell_NotifyIconW`(3)；`SmartZip.Settings.exe` 含 `SmartZip 4.15.55`(2)、`NavigateTaskListMessageName`(1)、`NavigateToPage`(1)、`BringToFront`(1)、`任务列表`(23)、`settings-deeplink`(2)。

## 4. 限制与风险

- **额外隐藏通知宿主进程**：为保证 watcher 退出/未运行时点击通知仍能打开任务列表，通知由 `SmartZip.exe --watch-notify <队列>` 隐藏进程显示（无可见窗口/控制台/托盘图标；托盘菜单仍是 watcher 自身图标）。该进程在 watcher 退出后按需保留；会在注销、看到 `.smartzip_updating` 或队列目录缺失 30 秒后退出；部署停止脚本已支持关闭；已运行的未更新旧通知若宿主被外部强杀，点击不会再触发（需下一次通知重新拉起宿主）。
- 通知通过文件队列（约 50ms 轮询）交给宿主显示，比原进程内 `TrayTip` 略有延迟，但现有真实 toast 套件（开关/顺序/去重/分阶段/链路）全部通过。
- 自定义 `Shell_NotifyIcon(NIF_INFO)` 保持原标题/正文/信息图标与业务开关，但消息框样式由 Windows 决定；已验证 Win11 通知中心点击（含 watcher 退出后）能收到 `lParam=1029` 并打开任务列表，Win10 仅按 Windows 标准托盘气泡回调实现、未在 Win10 实机回归。
- 通知中心同一应用的旧通知较多时 Windows 会分组/折叠（测试中先清空历史通知再点击最新卡片）；这不影响新通知点击链路。
- 首帧不闪主页以 UIA 首次观测到的页面为 `tasks` 且在窗口出现期间从未观测到 `home` 验证，未做逐帧截图分析。
- 自动化点击验证为 VM 内真实点击 Win11 通知中心最新卡片坐标（清空旧通知后），不是主人在真实桌面上的人工点击；主人在本次部署后可通过真实下载触发通知并点击确认。
- 首次连续 VM 测试中 `selftest-ui` 因 Windows 通知窗抢占前台失败，按既有测试机处理关闭通知窗后 26/26 通过，详见第 2 节。

## 5. 证据文件

- `report.md`（本报告）
- `build.log`、`quick-run.log`、`quick-summary.json`、`settings-deeplink-summary.log`
- `cli-agent-summary.log`、`vault-priority-summary.log`
- `settings-deeplink-ui.log`、`settings-switches-ui.log`、`preview-cache-fixes-ui-summary.log`、`preview-cache-fixes-ui-harness.log`
- `preview-layout.log`、`preview-auto-summary.tsv`、`preview-auto-summary.json`、`preview-auto-harness.log`
- `selftest-ui.log`、`i18n-ui.log`、`vm-run.log`、`vm-selftest-ui-rerun.log`、`vm-selftest-ui-dismiss.log`
- `notify-watch.log`、`notify-copy.log`、`notify-chain.log`
- `ui-shots/`（设置深链首帧、最小化恢复切页、通知中心点击前后等截图）
- `deploy-pre.txt`、`deploy-stop.log`、`deploy-run.log`、`deploy-verify.txt`、`deployed-info.json`、`watch-log-after-tail.txt`（脱敏）
- `deploy-4.15.55.ps1`、`stop-real-smartzip.ps1`
