# 设置页「命令行参考」页面更新（candidate62 / build 109）

## 改动摘要

- `ui/SettingsWindow.cs` 的「运行与日志 → 命令行参考」页面本身已更新（保留原有分组、卡片和 Hint 样式）：
  - **AI Agent 集成**：说明更新为包含无头安全用法、只读命令和最新 `SmartZip-Agent.md` 全文；保留「复制调用指南」主按钮。
  - **输出位置与命名**：新增 `xhere` 无头直解示例（含 `--notify=off --open-folder=off --mojibake=off --result=...`）。
  - **解压**：新增无头解压并写结果 JSON 示例（`--notify=off --open-folder=off --mojibake=off --result=...`）。
  - 新增 **只读查询与检查（无头）** 分组（7 条卡片）：`info`、`info --result`、`plan --result`、`list --limit --result`、`list --password`、`t --notify=off --result=...`（说明含 `checks`）、`x --password` 静默解压加密包。
  - **复制、压缩与打开**：保留复制/压缩/桌面交互示例，新增 `xto`（标注桌面交互；无头请用 `x --output`）。
  - 新增 **无头安全与结果 JSON** 分组：说明 `--result` 支持 `x/a/copy/t/list/plan/info`、自动静默、`--notify=on` 不解除静默、`status`/产物/错误/`checks`/`listing.entries`、退出码 0/1/2/3、`--password` 行为及 `o`/`preview`/`xto`/未带 `--code-page` 的 `xc` 需人工。
  - **串联命令**：提示同步包含 `--result`、`tasks[].outputs`、`status`/`errors`/`skips`/`checks` 及示例占位路径说明。
- 「复制调用指南」内容 `CopyAgentCommands` 同步更新：开头摘要包含无头安全建议、`--password`、退出码说明；遍历包含新增的只读命令数组与 `xhere`/`xto` 示例，`-Wait` 判定覆盖 `list/plan/info/xhere`；继续附带程序目录最新的 `SmartZip-Agent.md` 全文（找不到时使用内置最新摘要）；复制后仍在顶部状态条显示「已复制 SmartZip 调用指南。」。
- 文档/版本：`SmartZip.ahk` 升至 `4.14-candidate62` / build `109`（`buileTime=2026/12/22 21:04:00`）；`ini.md`、`README.md`、`packaging/更新说明.txt` 同步。

## VM 定向 UI 测试（SmartZipTest11，powershell -STA，交互桌面）

使用最终包 `Releases\SmartZip_4.14-candidate62`（`SmartZip.exe` SHA256 `AAAEE38EF97FA7EC12B4108EC279C10F116A859B1A848A447FE06DC6C47D4E2E`，`SmartZip.Settings.exe` SHA256 `E1F43AA68E798B66175C7A54C46BBF8FDF01865B14D870F39857E5034B098A3A`），隔离工作区包含最新 `SmartZip-Agent.md`、合成配置；未跑全量回归。

- 新增 `tools/test-cli-reference-ui.ps1` — **7/7 PASS**（`cli-reference-ui.log`）：
  1. `cli_reference_page_content_and_wrap_light` PASS：7 个分组标题齐全（AI Agent 集成/输出位置与命名/解压/只读查询与检查（无头）/复制、压缩与打开/无头安全与结果 JSON/串联命令）；16 项关键文案/命令（`info`、`plan`、`list --limit`、`list --password`、`t --notify=off --result`、`xhere`、`xto`、`--password=本次密码`、`--result 支持 x、a、copy、t、list、plan、info`、退出码、`tasks[].checks`、`tasks[].listing.entries`、无头参数、桌面交互限制等）全部存在；26 个 `SmartZip.exe` 示例卡片均无横向裁剪（0 clipped），其中 3 个长命令自动换行；按钮「复制调用指南」可访问名正确。
  2. `cli_reference_page_vertical_scroll` PASS：页面可纵向滚动，滚动到顶部/底部均正常显示对应分组。
  3. `cli_reference_page_narrow_wrap` PASS：窗口缩窄到 820px 后 26 个示例仍无横向溢出，12 个长命令换行显示。
  4. `cli_reference_page_search_settings` PASS：顶部「搜索设置」输入「命令行参考」可得到页面搜索结果并定位。
  5. `copy_button_feedback_and_latest_guide_content` PASS：点击复制后状态条显示「已复制 SmartZip 调用指南。」；剪贴板 25499 字符，包含新静态示例（`-ArgumentList 'info' -Wait`、`list --limit=200`、`xhere --notify=off`、`--password=示例密码`）以及最新 `SmartZip-Agent.md` 全文（20451 字符，整篇包含且尾部校验通过）。
  6. `cli_reference_page_content_and_wrap_dark` PASS：暗色主题下 7 个分组/16 项文案/26 个示例与浅色一致，0 横向裁剪，3 个长命令换行。
  7. `cli_reference_dark_copy_feedback` PASS：暗色主题下复制按钮仍可用并显示状态反馈。
- 截图证据（`shots/`）：`cli-ref-light-top.png`、`cli-ref-light-readonly.png`、`cli-ref-light-safety.png`、`cli-ref-light-bottom.png`、`cli-ref-light-copy-feedback.png`、`cli-ref-dark-top.png`、`cli-ref-dark-readonly.png`、`cli-ref-dark-safety.png`、`cli-ref-dark-bottom.png`。

## 构建与部署

- 构建：`.\build.ps1 -NoDeploy -IniSource .\packaging\ci.ini`；`build` 与 `Releases\SmartZip_4.14-candidate62` 的 exe 哈希一致。
- 发布包：`Releases\SmartZip_4.14-candidate62.zip` SHA256 `5395CA9EA98D7EDF5F49E678FA7543139E1232E6A7C0F4D22A85AA61EE28978B`。
- 部署到 `F:\系统软件\SmartZip`（`deploy-run.log`、`deploy-verify.txt`）：
  - `SmartZip.exe` SHA256 `AAAEE38EF97FA7EC12B4108EC279C10F116A859B1A848A447FE06DC6C47D4E2E`（与包一致）。
  - `SmartZip.Settings.exe` SHA256 `E1F43AA68E798B66175C7A54C46BBF8FDF01865B14D870F39857E5034B098A3A`（与包一致）。
  - `Contextmenu.exe` SHA256 `C5A9C7AE9423C34F89F574C3E2C844B1DEC5C01FFB7359FFC71D4F1F4F592BE5`。
  - `SmartZip-Agent.md` 部署哈希 `47DE8A1B73878E0B7813C1C1BB242ED66EF95848811943A3C1BADC52B2858C7B`（与仓库一致）。
  - 备份目录：`F:\系统软件\SmartZip\backup_before_4.14.0_20261222_210813`。
  - 主人 ini：仅 `[set] version 108 -> 109`，无旧 key 缺失/额外新增，其余设置保留（未输出敏感值）。
  - 部署前优雅停止真实 watcher（旧 PID 22728）及当时打开的设置/主窗口（PID 3532/24464，`deploy-stop.log` 剩余 0）；部署后恢复 watcher PID `10636`（`watcher-restored.txt`，`mode=realtime realtime=2 polling=0`），`watch-state.txt`/`watch-records.txt` 哈希前后不变，未触发真实目录解压。
