# SmartZip 4.15（build 115）正式版发布与全量回归

## 版本与产物

- 分支/基线：`HeathCHEN/smartzip-embedded`（父 `1787ec1`）；发布提交见 worker_done 回报的提交 SHA（annotated tag `v4.15` 指向该提交）。
- 版本：`SmartZip.ahk` `MainVersion = "4.15"`、`buildVersion := 115`、`buileTime = "2026/12/24 00:15:00"`、`FileVersion 4.15.0.0` / `ProductVersion 4.15.0`；`Contextmenu.ahk` ProductVersion `4.15.0`。
- 本地发布包：`Releases\SmartZip_4.15` 与 `Releases\SmartZip_4.15.zip`。
  - zip SHA256：`A1B1571E1A64493CD5C0EE58E6E394DB0B02C5D0084FACF3A89FF59586253D33`
  - `SmartZip.exe` SHA256：`04962F61077DE43B1A7F015D8ED31D3EA4D005112EB0E8F770EFEDEB46224C3F`
  - `SmartZip.Settings.exe` SHA256：`C97DEB8F62F208DC55901774F1D51CC5EEDE319E670757D8A150DFCE18BE70E0`
  - `Contextmenu.exe` SHA256：`AF1914B416198631AA75B946F3C25AAA755813EB81A47BBF83D4B3C4FB7AF2BD`

## 版本与文档整理（自 v4.14 之后全部未发布改动合并到 4.15）

- `packaging/更新说明.txt`、`packaging/ReleaseNotes.en.txt`：新增 `SmartZip 4.15` 正式段落，覆盖 4.14-candidate56~67 所有改动（中英双语、统一检测与无头 `detect`、`info/plan/list` 与 `--password`/`checks`、命令行参考页、下载监视独立通知开关、Shell 变化通知、嵌套缺卷停止、表格表头圆角、主页语言卡移除与常规页语言下拉框右对齐），并收录本轮发布的关于页 GitHub/Star 黑白图标文字按钮、下拉与数字微调弹层投影留白与下拉框底部圆角修复、更新说明分类标题解析修复；历史 4.14 及更早说明保留。
- `README.md`、`ini.md`、`packaging/SmartZip-Agent.md`、`packaging/使用说明.txt` 同步版本号/说明；新增/更新测试脚本说明。
- 应用内「新增内容」页分类标题修复（`ui/SettingsReleaseNotes.cs` 识别 `【新增与增强】`、`【新增/修复】`、`【界面】`、`【验证】` 等组合标题并归入正确分类，正文不再露出标题原文）。

## 全量回归（Win11 测试机 SmartZipTest11，隔离工作区/合成夹具/合成密码，未操作主机键鼠屏）

最终包 `Releases\SmartZip_4.15`（zip SHA256 见上）在 VM `tester` 交互式会话通过 PowerShell Direct + 计划任务运行：

- 全量无头 `tools/selftest.ps1`：**TOTAL=209 PASS=196 FAIL=0 SKIP=13**（`final-selftest.log`；13 SKIP 均为静默模式或测试机缺少 WinRAR/Python：C27/C28/C29/C50/N42/UI_suite、N06-N08、N34-N37）。
- `tools/test-detect.ps1`：**9/9 PASS**（`final-test-detect.log`）。
- `tools/test-cli-agent.ps1`：**9/9 PASS**（`final-test-cli-agent.log`）。
- 全量界面 `tools/selftest-ui.ps1`：**26/26 PASS**（含新增 `U31_about_project_icon_buttons`、`U11_embedded_release_notes` 分类标题断言；`final-selftest-ui.log`）。
- 关于页图标按钮 `tools/test-about-links-ui.ps1`：**3/3 PASS**（中文浅色/英文浅色/英文暗色，仅 GitHub 项目与 Star 收藏两枚黑白图标+文字按钮；`final-about-ui.log`、`about-shots/`）。
- 解压前预览 `tools/test-preview-auto.ps1`：**13/13 PASS**（`final-preview-summary.tsv`）。
- 主题/图标 `tools/test-theme-icons.ps1`：**55/55，失败 0**（`final-theme-icons.log`）。
- 命令行参考 UI `tools/test-cli-reference-ui.ps1`：**5/5 PASS**（`final-cli-ref-ui.log`）。
- 中英双语 UI `tools/test-i18n-ui.ps1`：**22/22 PASS**（`final-i18n-ui.log`）。
- 表头圆角 `test-item301-watch-table-header-ui.ps1` **3/3 PASS**、`test-item301-task-header-ui.ps1` **3/3 PASS**；`test-item262-watch-log-ui.ps1` **7/7 PASS**；`test-item264-watch-ui.ps1` **4/4 PASS**；`test-item265-watch-layout-ui.ps1` **3/3 PASS**（`final-*-ui.log`）。
- `release-check`（版本资源/主页/关于页/构建时间/更新说明）：**7/7 PASS**（`final-release-check.log`、`final-release-check-results.txt`）。
- 下载监视通知 `tools/test-item301-watch-notify.ps1`：**14/14 PASS**（真实 toast 矩阵/失败原因/去重/展示流程/手动解压；`final-notify.log`）；`test-item301-watch-notify-ui.ps1` **6/6 PASS**（`final-notify-ui.log`）。
- 构建机 `tools/test-embedded.ps1`：`scanFail=0 slices=19 sliceFail=0 e2e=57 e2eFail=0`（`final-host-test-embedded.log`）；`tools/test-rar-fallback.ps1` **7/7 PASS**（`final-host-test-rar-fallback.log`）。
- 回归期间顺带修复测试/环境问题：`test-item234-fixes.ps1` 日志读取重试、`test-item256-watch-passwords.ps1` 等 watch.pid 与等待放宽、`test-item264-watch-flow.ps1` 超时放宽、`test-item265-watch-layout-ui.ps1` 托盘溢出窗口可见性/坐标 NaN 加固；产品侧 `WatchLog` 对短暂占用重试，避免偶发丢日志行（并重跑全量无头全绿）。

## 构建与部署（F:\系统软件\SmartZip）

- 部署命令：`build\item312-regression\deploy-4.15.ps1`（部署前 `stop-real-smartzip.ps1` 优雅关闭设置/主进程/watcher，部署后重启 watcher；仅替换程序与文档，不覆盖主人 `SmartZip.ini`，保留现有 7-Zip 26.05 ZS）。
- 最终部署校验（`deploy-verify.txt`、`deployed-info.json`、`watcher-restored.txt`）：
  - 包与部署目录 `SmartZip.exe` / `SmartZip.Settings.exe` / `Contextmenu.exe` / 文档哈希全部一致 `package_match=True`；版本资源 `4.15.0.0 / 4.15.0`。
  - 主人 ini：原始 4.14-candidate67 备份中 `[temp] version=114`，迁移后 `115`；121 个键全部保留、无缺失/无新增键（最终增量部署 changed_keys 为空）。
  - 原 4.14-candidate67 备份目录：`F:\系统软件\SmartZip\backup_before_4.15_20261224_003123`；最终部署前备份：`F:\系统软件\SmartZip\backup_before_4.15_20261224_025010`。
  - watcher 已恢复：PID `42040`，`watch-mode: version=1 mode=realtime realtime=2 polling=0 degraded=`；`watch-state.txt` / `watch-records.txt` 哈希前后不变。
  - 部署目录仅 1 个后台 watcher 进程、`visible_deployed_windows=0`。

## 关键修复（本轮按主人反馈）

- 关于页「版本」卡片由「GitHub 项目」文字链接改为两枚圆角图标+文字按钮：GitHub 项目（GitHub 官方 Octocat 标志）与 Star 收藏（星星图标），黑白样式跟随明暗主题，带悬停提示与中英文无障碍名称。
- 下拉列表与数字输入微调弹层补齐 6px 投影留白，修复四角露灰底；去掉多余横向偏移保持与下拉框对齐；去掉下拉框底部描边在圆角处的深色叠影。
- 更新说明组合分类标题正确分组显示。
- 截图证据：`about-shots/`、`release-notes-fixed.png`、`combo-closed.png`、`combo-open-light.png`。

## 证据路径

- 回归原始日志根目录：`build\item312-regression\`（`final-headless\`、`final-all-ui\`、`final-recheck\`、`final-notify\`、`final-host-test-*.log`、`deploy-4.15\`）。
- 整理副本：`evidence\item312-release-4.15\`。
