# item 301 追加：监视记录表格表头左上/右上圆角

## 改动摘要

- 版本 / build：`4.14-candidate59` / `build 106`。
- `ui/WatchLogView.cs`：监视记录表格的 `DataGridColumnHeadersPresenter` 在加载/尺寸变化时设置顶部两角圆角裁剪（半径 6px），只裁掉表头首行左上/右上直角；表头底部保持直角衔接表体，裁掉的区域露出表格卡片自身背景（明暗主题均不露底色/不穿帮）。保留 DataGrid 原有表头模板、列宽、滚动、列头交互与自动刷新逻辑，任务列表等其他表格不受影响。
- `SmartZip.ahk`：版本号/buid 时间更新到 `4.14-candidate59` / `106` / `2026/12/22 19:07:00`。
- 文档：`README.md`、`ini.md`、`packaging/更新说明.txt` 同步版本与说明。
- 新增定向 UI 测试 `tools/test-item301-watch-table-header-ui.ps1`。

## VM 定向测试（SmartZipTest11）

使用最终包 `Releases\SmartZip_4.14-candidate59`（`SmartZip.Settings.exe` SHA256 `C9C24F7A642C836FB73259AB8737567183B734D646705A2FC846CC9F9A715BDD`），隔离工作区 + 合成 10 条监视记录：

1. `tools/test-item301-watch-table-header-ui.ps1` — **3/3 PASS**（`item301-table-header-ui.log`）：
   - 浅色主题 `watch_table_header_corners_light` PASS：6 个表头列（时间/文件名/来源目录/方式/结果/原因）齐全、顶部对齐、表头填充宽 695px；表头填充左上角像素=卡片背景 `(251,252,253)`，表头内部 `(245,248,249)`，cornerDiff=0 / insideDiff=6；右上角 cornerDiff=1 / insideDiff=5，证明两处顶部直角已被圆角裁剪并露出卡片背景，无底色/边线穿帮。
   - 暗色主题 `watch_table_header_corners_dark` PASS：左上/右上角 cornerDiff 均为 1、表头内部色差均为 2，圆角生效且明暗主题一致。
   - `watch_table_body_scroll_detail_refresh` PASS：表体可纵向滚动、滚动到底显示最早记录、选中行详情正常、追加新记录后计数自动更新为 11 且新行显示。
   - 截图/放大证据：`shots/watch-records-table-light.png`、`shots/watch-records-table-dark.png`、`shots/table-header-light.png`、`shots/table-header-dark.png`、`shots/corner-top-left-light.png`、`shots/corner-top-right-light.png`、`shots/corner-top-left-dark.png`、`shots/corner-top-right-dark.png`。
2. 相关定向回归：
   - `tools/test-item262-watch-log-ui.ps1` — **7/7 PASS**（`item262-watch-log-ui.log`，记录区布局/选中详情复制/自动刷新/搜索/清空/旧日志兼容/单窗口入口）。
   - `tools/test-item301-watch-notify-ui.ps1` — **6/6 PASS**（`item301-notify-ui.log`，通知开关 UI/布局/ini 持久化/暗色主题）。
3. 未执行全量回归（按主人规矩只做定向测试）。

## 构建与部署

- 构建：`.\build.ps1 -NoDeploy -IniSource .\packaging\ci.ini`；`build\` 与 `Releases\SmartZip_4.14-candidate59\` 的 exe SHA256 一致。
- 发布包：`Releases\SmartZip_4.14-candidate59.zip` SHA256 `8F755DBC41D0E61E47D976EB772B49215DE717971AA3274795BE2F50D6892281`。
- 部署到 `F:\系统软件\SmartZip`（`deploy-run.log`、`deploy-verify.txt`）：
  - `SmartZip.exe` SHA256 `72DA111F83D48EABC9F5587E06FFEA36A9531E307DA63BF20EAC14D0BDD59BA2`（与包一致，ProductVersion `4.14.0`）。
  - `SmartZip.Settings.exe` SHA256 `C9C24F7A642C836FB73259AB8737567183B734D646705A2FC846CC9F9A715BDD`（与包一致）。
  - `Contextmenu.exe` SHA256 `C5A9C7AE9423C34F89F574C3E2C844B1DEC5C01FFB7359FFC71D4F1F4F592BE5`。
  - 备份目录：`F:\系统软件\SmartZip\backup_before_4.14.0_20261222_191220`。
  - 主人 ini：仅 `[set] version 105 -> 106`，无旧 key 缺失、无额外新增 key，其余设置保留（未输出敏感值）。
- 部署前已优雅停止真实 watcher（PID 11260，`deploy-stop.log` 剩余 0），部署后已恢复并核实 watcher PID `2280`（`watcher-restored.txt`，`mode=realtime realtime=2 polling=0`），恢复前后 `watch-state.txt` / `watch-records.txt` 哈希不变，未触发真实目录自动解压。
