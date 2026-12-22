# item 301 追加：主窗口任务列表表头左上/右上圆角

## 改动摘要

- 版本 / build：`4.14-candidate60` / `build 107`。
- 新增共享工具 `ui/DataGridHeaderRounding.cs`：对 DataGrid 的 `PART_ColumnHeadersPresenter`（找不到时回退视觉树查找 `DataGridColumnHeadersPresenter`）按实际宽高设置 StreamGeometry 裁剪，只圆角表头首行顶部左右两角（6px），底部保持直角衔接表体；在 `Loaded`/`SizeChanged` 自动更新裁剪；保留默认表头模板、列宽、横向/纵向滚动、列头交互，不会影响其他表格或标题栏。
- `ui/WatchLogView.cs`：改为复用 `DataGridHeaderRounding.Attach(table)`，行为与 candidate59 一致。
- `ui/SettingsWindow.cs`：`BuildTasks()` 中创建「最近任务」DataGrid 后调用 `DataGridHeaderRounding.Attach(logTable)`；已确认任务列表 DataGrid 使用默认 DataGrid 模板（`LogTable` 样式 + `PART_ColumnHeadersPresenter`），与监视记录表同一层级，未改动其他 DataGrid。
- `build.ps1`：把 `ui\DataGridHeaderRounding.cs` 加入 WPF 设置程序编译文件列表。
- `SmartZip.ahk`：版本/构建时间更新为 `4.14-candidate60` / `107` / `2026/12/22 19:20:00`。
- 文档：`README.md`、`ini.md`、`packaging/更新说明.txt` 同步版本与说明；新增 `tools/test-item301-task-header-ui.ps1`。

## VM 定向测试（SmartZipTest11）

使用最终包 `Releases\SmartZip_4.14-candidate60`（`SmartZip.exe` SHA256 `E434F1A0F5A7AFAB35873D8614CA4205DE011AB7472351DBE1BB9F8AA71865FD`，`SmartZip.Settings.exe` SHA256 `1BE5F9CB342C0C84B36BF36DCB953B919447F84CFB214736CA6635780D97BB8A`），隔离工作区 + 合成 25 条任务日志：

1. `tools/test-item301-task-header-ui.ps1` — **3/3 PASS**（`item301-task-header-ui.log`）：
   - 浅色主题 `task_list_header_corners_light` PASS：4 个表头列（时间/输入/操作/状态）齐全、顶部对齐、表头填充 737px；左上角 cornerDiff=1、表头内部色差=3；右上角 cornerDiff=1、表头内部色差=4，左右顶部直角均已圆角并露出卡片背景。
   - 暗色主题 `task_list_header_corners_dark` PASS：左上角 cornerDiff=1 / insideDiff=2；右上角 cornerDiff=0 / insideDiff=2。
   - `task_list_body_scroll_detail_refresh` PASS：25 行任务可纵向滚动，滚动到底显示最旧任务、选中任务后切到文字详情显示内容、追加 task-26 后列表自动刷新且表头仍为 4 列。
   - 截图/放大证据：`shots/task-list-table-light.png`、`shots/task-list-table-dark.png`、`shots/task-header-light.png`、`shots/task-header-dark.png`、`shots/task-corner-top-left-light.png`、`shots/task-corner-top-right-light.png`、`shots/task-corner-top-left-dark.png`、`shots/task-corner-top-right-dark.png`、`shots/settings-task-list-light.png`。
2. 监视记录表头复跑（验证共享 helper 重构无回归）：`tools/test-item301-watch-table-header-ui.ps1` — **3/3 PASS**（`item301-table-header-ui.log`，浅色左右角 cornerDiff=0/1、insideDiff=6/5；暗色左右角 cornerDiff=1/1、insideDiff=2/2；表体滚动/详情/刷新通过）。
3. 相关任务列表 UI 用例（`tools/selftest-ui.ps1` 定向 `-OnlyCase`，未跑全量回归）：
   - `U22_task_timeline_layout` — **PASS**（`selftest-ui-U22.log`：任务列表行选择、瀑布图/文字详情、默认/窄窗/超长步骤名布局）。
   - `U19_task_password_display_by_protection` — **PASS**（`selftest-ui-U19.log`：任务列表选中、详情密码显示/保护状态）。
4. 未执行全量回归（按主人规矩只做定向测试）。

## 构建与部署

- 构建：`.\build.ps1 -NoDeploy -IniSource .\packaging\ci.ini`；`build\` 与 `Releases\SmartZip_4.14-candidate60\` 的 exe SHA256 一致。
- 发布包：`Releases\SmartZip_4.14-candidate60.zip` SHA256 `249880C59A972EFB7429C21B1F690A2C4E1AA0B5D8B7DF7F535D719F115A3DBD`。
- 部署到 `F:\系统软件\SmartZip`（`deploy-run.log`、`deploy-verify.txt`）：
  - `SmartZip.exe` SHA256 `E434F1A0F5A7AFAB35873D8614CA4205DE011AB7472351DBE1BB9F8AA71865FD`（与包一致，ProductVersion `4.14.0`）。
  - `SmartZip.Settings.exe` SHA256 `1BE5F9CB342C0C84B36BF36DCB953B919447F84CFB214736CA6635780D97BB8A`（与包一致）。
  - `Contextmenu.exe` SHA256 `C5A9C7AE9423C34F89F574C3E2C844B1DEC5C01FFB7359FFC71D4F1F4F592BE5`。
  - 备份目录：`F:\系统软件\SmartZip\backup_before_4.14.0_20261222_194007`。
  - 主人 ini：仅 `[set] version 106 -> 107`，无旧 key 缺失、无额外新增 key，其余设置保留（未输出敏感值）。
- 部署前已优雅停止真实 watcher（旧 PID 5920）和当时打开的设置窗口（PID 14928/1960，`deploy-stop.log` 剩余 0）；部署后 watcher 已恢复为 `F:\系统软件\SmartZip\SmartZip.exe --watch` PID `5348`（`watcher-restored.txt`，`mode=realtime realtime=2 polling=0`；恢复期间 explorer 同期拉起了设置主窗口 PID 36968，由该主进程拉起 watcher 占用互斥量，最终以实际 watcher PID 5348 为准），恢复前后 `watch-state.txt` / `watch-records.txt` 哈希不变，未触发真实目录自动解压。
