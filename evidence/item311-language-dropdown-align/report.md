# 语言下拉框右对齐到该行最右侧（candidate67 / build 114，item 311 补充）

按主人补充要求：设置窗口「常规 › 界面语言」的语言下拉框挪到该行最右边（右对齐，与内容卡片内其他控件右侧留白一致），不再紧贴左侧「语言」标签；同步更新自动化断言，在 Win11 VM `SmartZipTest11` 重新验证并留新截图，构建 candidate67/build 114 部署到 `F:\系统软件\SmartZip` 并恢复 watcher，随后推送提交到 `origin/main`。

## 改动摘要

- `ui/SettingsLocalization.cs`：
  - `LanguageSelector()`：`HorizontalAlignment` 由 `Left` 改为 `Right`，仍保持 `MinWidth=180`、`VerticalAlignment=Center` 及设置页统一 `ComboBox` 样式。
  - `LanguageSwitchRow()`：由横向 `StackPanel` 改为两列 `Grid`（第 1 列 `Auto` 放「语言」标签，第 2 列 `*` 放下拉框并右对齐），下拉框右边缘与同卡片其他行控件右边缘对齐。
- 版本/文档：`SmartZip.ahk` 升至 `4.14-candidate67` / build `114`（buildTime `2026/12/23 22:10:00`）；`README.md`、`ini.md`、`packaging/更新说明.txt`、`packaging/ReleaseNotes.en.txt`、`packaging/SmartZip-Agent.md` 同步；`tools/test-detect.ps1`、`tools/test-cli-agent.ps1` 版本断言更新到 candidate67/build 114。
- `tools/test-i18n-ui.ps1`：
  - 新增 `Test-LanguageRightAligned()`：取语言下拉框与同页内容卡片内右对齐开关（`为每个压缩包创建同名文件夹` / `Create a same-name folder for each archive`）的 UIA 边界矩形，断言 `|combo.Right - toggle.Right| <= 2px`、下拉框位于窗口右半区且距窗口右缘 < 120px；新增用例 `general_language_dropdown_right_aligned_zh` / `_en`。
  - 修复语言切换自动化：VM 中键盘 `SendKeys` 选择偶发不生效（导致「标题切到 English 再切回」间歇失败），改为真实路径：UIA 展开下拉框 → 找到目标选项 ListItem → 移动 VM 光标并模拟鼠标左键点击该选项 → 等待窗口标题切换（失败最多重试 5 次）。VM 连续两次完整运行均通过。
  - `Save-ScreenRegion()` 截图区域扩展为包含左侧「语言」标签到右侧下拉框的整行，便于人工核对右对齐效果。
  - 恢复脚本 UTF-8 BOM，保证 VM 内 Windows PowerShell 5.1 正确读取中文。

## VM 定向界面验证（SmartZipTest11，PowerShell Direct + 计划任务，不碰主机键鼠屏）

用 `vm-run11.ps1` 把候选包 `Releases\SmartZip_4.14-candidate67` 与更新后的 `tools/test-i18n-ui.ps1` 投递到 VM，在 `tester` 交互式会话以 `powershell.exe -NoProfile -STA` 在隔离工作区运行（合成 ini/夹具，不读真实用户数据）。

- VM 连续两次完整运行均 **22/22 PASS**、退出码 0（证据取第二次：`vm-i18n-test.log`、`vm-i18n-console.log`、`vm-exit-code.txt`）：
  - `general_language_dropdown_right_aligned_zh` PASS：`zh comboRight=1025 toggleRight=1025 rightDelta=0 comboLeft=845 windowRight=1080 rightOffset=55 onLeft=False`。
  - `general_language_dropdown_right_aligned_en` PASS：`en comboRight=1025 toggleRight=1025 rightDelta=0 comboLeft=845 windowRight=1080 rightOffset=55 onLeft=False`。
  - `general_language_dropdown_style_and_options_zh` / `_en` PASS：控件为 `ComboBox`，宽 180、高 32（与压缩格式下拉框 `refHeight=32` 一致），展开后选项 `[简体中文,English]` 齐全。
  - `language_dropdown_switch_instant_same_page_general` PASS：`zhGeneral=True enStay=True backStay=True leftCJK=0`，中→英→中→英点击切换均即时生效并停留在「常规」页。
  - `english_persisted_to_ini_preserving_other_settings` PASS：`savedEn=True resultNotify0=True appearanceLight=True`（`[set] language=en` 写回 ini，其余设置保留）。
  - `english_restart_keeps_language` PASS：重启后标题 `SmartZip Settings`、主页无浮卡、常规页下拉选中 `English`、无中文残留。
  - `chinese_switch_back_dark_preserve_and_restart` PASS：暗色下点击切回中文，`savedZh=True darkPreserved=True restartZh=True`，重启后选中 `简体中文`、主页无浮卡。
  - 其余用例（主页无浮卡中/英/明暗、16 页英文无残留、任务时间轴/文字详情、下载监视记录、英文搜索、命令行参考复制反馈/剪贴板、820px 窄窗、暗色亮度、代码页工具窗、无残留进程）全部 PASS。
- VM 截图 19 张见 `shots/`，关键证据：
  - `zh-general-light.png` / `en-general-light.png`：完整窗口，可见「语言」标签在左、下拉框在最右并与卡片内开关右对齐。
  - `zh-general-dropdown-open.png` / `en-general-dropdown-open.png`：整行区域截图，下拉框展开显示 `简体中文` / `English` 两项。
  - `zh-home-light.png`、`en-home-light.png`、`en-home-dark.png`：主页无语言浮卡。
  - `zh-compress-combo-reference.png`：同页现有压缩格式下拉框对照。

## 主机无头回归（不打开 GUI）

`host-detect-cli-tests.log`：
- `tools/test-detect.ps1` — 9/9 PASS（build=114、文档 candidate67）
- `tools/test-cli-agent.ps1` — 9/9 PASS（`version=4.14-candidate67 build=114`）
- 未跑全量回归（按日常改动只做定向验证）。

## 构建与部署

- 构建命令：`pwsh -File .\build.ps1 -IniSource .\packaging\ci.ini`（同时生成发布目录与 zip 并部署）；`Releases\SmartZip_4.14-candidate67` 版本 `4.14-candidate67 (build 114)`。
- 发布包 zip：`Releases\SmartZip_4.14-candidate67.zip`，SHA256 `94E6B5901C482B4020A66F5EB9EE39BF7082B0FAA9C7E3C7227BEE26829DF413`。
- 部署到 `F:\系统软件\SmartZip`（`deploy-stop.log` / `deploy-run.log` / `deploy-restore.log` / `deploy-verify.txt` / `deployed-info.json`）：
  - 部署前向 watcher PID 2800 的「SmartZip 目录监视」窗口发送 WM_CLOSE 优雅停止，剩余 0；部署后恢复 watcher PID 12936（`watch.pid=12936`、`watch-mode`：`version=1 mode=realtime realtime=2 polling=0 degraded=`）。
  - 部署的 `SmartZip.exe` SHA256 `C5FEFDD26BA37826298B0FB27F127EF7AA0045B0CF30C02DA855E2A899C24E51`、`SmartZip.Settings.exe` SHA256 `18EB8E3F36B752090354D93EF9DA1CA0BD6405381B7373A2DF25F65786551723`、`Contextmenu.exe` SHA256 `EE47FB55B3244E6DFB0BC1A19C0B42D0131281EFB46668A0FB7607AD349529D0`，以及 `SmartZip-Agent.md`、`README.md`、`ini.md`、`功能说明.md` 均与发布包一致（package_match=True）。
  - 备份目录：`F:\系统软件\SmartZip\backup_before_4.14-candidate67_20261223_221641`。
  - 主人 ini 逐键比对仅 `[temp] version '113' -> '114'`；`language=zh-CN`、`appearance=light` 及其余设置保留。
  - 恢复监视前后 `watch-state.txt`（`522D0240...C37BD2`）与 `watch-records.txt`（`881C1D97...E2E8B1`）SHA256 不变。
  - 部署后 `SmartZip.exe info --result=...` 退出 0：`version=4.14-candidate67`、`build=114`、`buildTime=2026/12/23 22:10:00`（`deployed-info.json`）。
  - 主机部署目录无任何可见测试窗口（`visible_deployed_windows=0`），主机仅保留后台 watcher 进程。
