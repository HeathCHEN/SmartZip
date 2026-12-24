# SmartZip item 318：下载监视嵌套解压可见性（当前层 `.解压中` + 链路/进度开关）

版本：**4.15-candidate69（build 117）**，接在 item 317（4.15-candidate68 / build 116）之后，独立提交。

## 改动摘要

### A. 当前层 `.解压中` 标记（仅下载监视自动解压）
- `SmartZip.ahk` 新增 `WatchLayerEnter/WatchLayerLeave/WatchLayerRestore/WatchLayerRestoreActive/WatchRecycleNestedSource/WatchCleanup`：
  - 仅 `watchNotifyItem != 0`（下载监视触发的自动解压）生效；右键「智能解压」、CLI `x`、`xhere` 等普通解压完全不触发 `.解压中`、不写链路/进度。
  - 最外层仍为 `a.rar.解压中`；嵌套进入内层前先恢复外层原名，再把当前内层单卷压缩包改名为 `b.rar.解压中` → `c.rar.解压中`。文件窗口里带 `.解压中` 的始终是当前活跃处理层，同一时刻最多一个，不堆叠多个 `.解压中`，不引入 `a.rar=>b.rar` 之类链式文件名。
  - 中间层解开后沿用既有规则：7-Zip 主路径/手动密码/回退引擎成功回收 `loopPath` 前，先由 `WatchRecycleNestedSource` 把当前层从 `.解压中` 恢复原名再回收（不会把带 `.解压中` 的中间文件留在目录或回收站）；失败/取消/跳过/缺卷分卷等所有路径由 `UnZipNesting` 的 `finally` + `WatchCleanup` 保证恢复原名、不残留 `.解压中`。
  - 新增 `watchAliasPaths` 别名映射：`DisplayArchivePath()` 支持外层与嵌套层的 `marked → 原路径` 映射，输出文件夹名、冲突编号、扩展名识别、内嵌探测、嵌套/分卷判断、日志/状态标记仍按去掉 `.解压中` 的原名计算。
  - 嵌套改名/恢复/回收路径同样加入 `WatchService.ctx.ignoreNotifyKeys`，并在 `Process` 的 `DrainNotifyNow/FlushNotifyEvents` 之后统一清空，自身改名/恢复/删除事件不误清状态；`ShellNotifyRenamed` 对每层改名与恢复发送准确刷新通知。
  - 嵌套 `delSource=1` 时外层被提前恢复原名，`WatchLayerRestore` 同步把 `pendingDeleteSources` 中的占用路径改为恢复后的原名，成功后正确删除外层源包。
  - 启动/扫描仍只把 `.解压中` 当遗留，不当作新包；遗留文件（含嵌套层文件名）由既有 `RecoverInProgressFile` 安全恢复原名后重新处理。

### B. 链路/进度显示 + 独立开关（「运行与日志 → 下载监视」）
- 新增 `[set] watchShowChain`，默认 `0`（保守，不增加界面信息）；旧 ini 自动补 `0`；中英文文案/说明齐全；`WatchShowChain()` 每次读取前清缓存，保存后即时生效、**不重启 watcher**（未加入 `watchApplySettings` 的 watcher 重启触发键）。
- 开关只控制显示，不关闭当前层 `.解压中` 文件标记。
- 开启后：
  - watcher 进入/离开嵌套层、开始复制/结束时只做必要更新，原子写入 `%LOCALAPPDATA%\SmartZip\watch-progress.txt`（`active/phase/source/current/layer/chain/updated`），并同步托盘 tooltip `A_IconTip`；状态行（设置页每 2 秒刷新）实时显示 `正在解压 c.rar（第 3 层，来自 a.rar；链路 a.rar → b.rar → c.rar）`（英文 `Extracting c.rar (layer 3, from a.rar; chain a.rar → b.rar → c.rar)`）。
  - `watch-records.txt` 新增第 10 列链路（仅开启时写入，旧 8/9 列记录仍兼容）：`a.rar → b.rar → c.rar → 产物`；`WatchLogStore/WatchLogView` 解析并显示在记录详情（`链路：...`），并支持按链路搜索；关闭开关时详情/搜索均不显示链路（即使历史记录带链路）。
  - 嵌套解压的「解压完成」「复制完成」结束通知摘要附带 `链路：a.rar → b.rar → c.rar`（英文 `Chain: ...`），仅一条完成通知，不为每个中间层弹 toast/弹框。
  - 每次解压结束后清空进度文件并恢复托盘 tooltip 为「SmartZip 下载监视」。
- 关闭时：不写进度/链路、状态行无附加进度、托盘提示保持原样、记录无第 10 列、通知正文/时机与之前一致。
- `ui/SettingsWindow.cs` 在「下载监视」页「监视下载文件夹」分组新增开关「显示嵌套解压链路与进度」；说明明确其控制链路/进度显示（状态行、托盘提示、记录详情、通知摘要），默认关闭、切换即时生效，不放在解压设置/复制结果页。`ui/WatchLogView.cs` 按开关状态显示/隐藏链路；`ui/WatchLogStore.cs` 解析第 10 列；`ui/LocalizationStrings.tsv` 新增中英文条目并用 `tools/update-localization.ps1` 重建 `LocalizationStrings.ahk`。

### C. 测试、文档、版本
- 新增 `tools/test-item318-watch-chain.ps1`（7 项，接入 `tools/selftest.ps1` U44_*）：3 层嵌套 a→b→c 依次只看到一个当前层 `.解压中`、进度层数/链路与状态行文本、记录完整链路与不重复触发、无 `=>` 文件名、成功后中间层清理与无残留、嵌套失败恢复内层原名、缺卷分卷恢复原名、CLI 普通解压不触发 `.解压中`/进度、遗留嵌套 `.解压中` 恢复并处理、`watchShowChain` 关闭/旧 ini 迁移默认 0 不显示附加信息、嵌套 `delSource=1` 删除恢复后的外层源包。
- 新增 `tools/test-item318-watch-chain-ui.ps1`（VM 交互 4 项）：设置页开关/状态行实时进度/记录详情链路/切换不重启 watcher（PID 不变）；真实 toast：开启时 3 层嵌套+自动复制只弹「开始解压/解压完成/复制完成」3 条，解压完成与复制完成均带链路摘要、不逐层弹；关闭时保持旧通知且无链路。
- 更新 `tools/test-i18n-ui.ps1`：新增中文默认关闭/迁移/切换保存/不在复制结果页，以及英文开关与说明断言（用例数 24→26）。
- 更新 `tools/test-detect.ps1`、`tools/test-cli-agent.ps1` 版本断言为 `4.15-candidate69` / build `117`。
- 另外在 VM 用显示流程模式 7zG 进度窗点击「取消」确认（UIA `取消` + `是(Y)`）验证取消嵌套第 3 层：`item318-cancel.log` — 外层 `a.zip` 记录失败原因「已取消解压或密码输入」，`c.zip.解压中 → c.zip`、`b.zip.解压中 → b.zip` 均恢复、无 `.解压中` 残留；恢复出的 `c.zip` 随后被监视按新包正常解压为 `bigout`（符合下载监视行为）。
- 文档同步：`README.md`、`packaging/功能说明.md`、`packaging/使用说明.txt`、`packaging/更新说明.txt`、`packaging/ReleaseNotes.en.txt`、`ini.md`、`packaging/SmartZip-Agent.md`。
- 版本递增：`MainVersion = 4.15-candidate69`，`buildVersion = 117`，`buileTime = 2026/12/25 03:30:00`。

## 测试结果（定向，未跑全量回归）

### Win11 测试机 SmartZipTest11（PowerShell Direct + tester 交互会话，隔离工作区/合成夹具）
- `tools/test-item318-watch-chain.ps1` — **7/7 PASS**（`item318-headless.log`，exit 0）
- `tools/test-item318-watch-chain-ui.ps1` — **4/4 PASS**（`item318-ui.log`，exit 0；含 toast 访问前置 1 项 + 设置/状态/记录 1 项 + toast 开/关 2 项）
- `tools/test-i18n-ui.ps1` — **26/26 PASS**（`i18n-ui.log`，exit 0；含新增下载监视链路开关中文/英文断言、全 16 页英文无中文残留、明暗主题、窄窗、重启保持等原用例）
- `tools/test-item301-watch-notify.ps1`（旧通知行为回归）— **14/14 PASS**（`item301-notify.log`，exit 0）
- `tools/test-item317-copy-watch.ps1`（复制结果回归）— **8/8 PASS**（`item317-headless.log`，exit 0）
- 额外取消场景 `item318-cancel.log` — **1/1 PASS**（exit 0）
- 截图：`shots/item318-toast-nested-chain-on.png`、`shots/zh-download-watch-chain-light.png`、`shots/en-download-watch-light.png`、`shots/en-download-watch-dark.png`

### 主机无头定向回归（隔离工作区/合成夹具）
- `tools/test-item318-watch-chain.ps1` — **7/7 PASS**（`host-item318-headless.log`）
- `tools/test-detect.ps1` — **9/9 PASS**（`host-test-detect.log`）
- `tools/test-cli-agent.ps1` — **9/9 PASS**（`host-test-cli-agent.log`）
- `tools/test-item275-watch-inprogress-suffix.ps1` — **5/5 PASS**
- `tools/test-item266-watch-nested.ps1` — **4/4 PASS**

## 构建与部署
- 构建包：`Releases\SmartZip_4.15-candidate69`，zip `Releases\SmartZip_4.15-candidate69.zip` SHA256 `476FDC08B0E8B3585F86320EBE61B98A81A6F904C9382422EA3F219DE9A150C7`。
- 部署前状态：`F:\系统软件\SmartZip` 当时没有存活的 SmartZip 进程（`watch.pid` 残留旧 PID 66252 已不存在，`BeforeProcesses=[]`）；脚本仍执行了检测/优雅停止逻辑（`remainingWatchers=0`）。
- 先备份：`F:\系统软件\SmartZip\backup_before_4.15-candidate69_20261225_024351`（含部署前 `SmartZip.exe`、`SmartZip.Settings.exe`、`Contextmenu.exe`、`SmartZip.ini`，备份校验 `BackupVerified=true`）。
- 部署方式：部署已由 VM 测试过的最终包（deploy-only，避免重新编译改变 Settings exe 哈希）；`PackageMatchAll=true`（SmartZip.exe / SmartZip.Settings.exe / Contextmenu.exe / README.md / ini.md / 功能说明.md / SmartZip-Agent.md 全部与包一致）。`SmartZip.exe info`：`version=4.15-candidate69`、`build=117`、`buildTime=2026/12/25 03:30:00`。
  - `SmartZip.exe` SHA256 `9B407DCA120D52775E99333DB76F726368DA7BB4FE077317051486C8FB08AE76`
  - `SmartZip.Settings.exe` SHA256 `1728DC180374968908E7E3E4D9B44133B4E0474925F3B396CFECCA567EFC984D`
- 主人 `SmartZip.ini`：仅自动补新键 `watchShowChain=0` 与 `[temp] version` 116→117，其余用户值全部保留（`IniOtherValuesPreserved=true`、`unexpectedIniKeys=[]`）。
- 部署后恢复 watcher：PID **77956**，命令行 `"F:\系统软件\SmartZip\SmartZip.exe" --watch`，`watch-mode.txt`：`version=1 mode=realtime realtime=2 polling=0 degraded=`；`watch-state.txt` 与 `watch-records.txt` 的 SHA256 与部署前一致（未误处理主人真实下载目录）。
- 证据文件：`deploy-verify.json`、`deploy-verify.txt`、`deploy-console-final.log`、`deployed-info.json`。

## 未做 / 风险
- 按要求只做定向验证，未跑全量回归（`selftest.ps1` / `selftest-ui.ps1` 全量）。
- 嵌套时采用「只标当前正在解压层」策略：进入内层前先恢复外层原名，因此外层等待内层期间文件窗口只显示内层 `.解压中`（同一时刻最多一个），符合需求允许的范围。
- 托盘 tooltip 与状态行/进度文件由同一段 `WatchProgressText` 生成，headless 验证了进度文件与日志文案、UI 验证了状态行实时文本；未额外用 Shell 托盘 API 读取 `A_IconTip` 原文。
- 取消场景在 VM 交互桌面用 7zG「取消」+确认对话框验证；取消后被恢复的中间包 `c.zip` 被 watcher 当作新下载包再次自动解压为最终产物，这是监视目录中恢复未完成中间包后的预期处理行为。
- 本次部署时发现部署前 watcher 已不在运行（旧 pid 文件过期），部署后已重新拉起并确认 realtime；如需保持与主人原会话一致请留意。
