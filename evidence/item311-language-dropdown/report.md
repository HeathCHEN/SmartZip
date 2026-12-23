# 移除主页语言浮卡 + 常规页界面语言下拉框（candidate66 / build 113，item 311）

按主人要求：
1. 移除主页右下角「语言」浮动卡片（白底圆角框、标题「语言」、`简体中文` / `English` 分段按钮）及相关宽度同步/专属测试代码；
2. 「常规」页「界面语言」里的并排两个按钮改为下拉选择框，复用设置页现有 zip/7z/tar 下拉框的同一套控件样式（圆角框、右侧箭头、展开列表），选项 `简体中文` / `English`；切换仍立即生效并保存到 `SmartZip.ini`，不丢当前页面、设置和外观；说明文案同步微调；
3. 构建、定向自测、部署到 `F:\系统软件\SmartZip`，并在 Win11 VM `SmartZipTest11` 中实际启动候选包验证、留截图证据。

## 改动摘要

- `ui/SettingsLocalization.cs`：
  - 删除主页语言卡 `BuildLanguageSwitch()`、纵向/横向分段按钮 `LanguageButton()` / `BuildLanguageButtonsFrame()`、`UpdateLanguageButtonWidths()` 及 `languageButtons` 字段。
  - 新增 `LanguageSelector()`：常规页「界面语言」使用 Settings 统一隐式 `ComboBox` 样式（`MinWidth=180`、`VerticalAlignment=Center`、`HorizontalAlignment=Left`），选项 `简体中文` / `English`，`AutomationProperties.Name=界面语言`（英文切换为 `Interface language`）；`SelectionChanged` 只在非 `languageRefreshing` 时调用 `SetLanguage(code, true)`，继续通过隐藏的 `languageField` 字段走原有自动保存/写回 ini 链路；`RefreshLanguageControls()` 按当前语言同步下拉选中项。
  - 文案改为「从下拉框选择设置界面语言；切换后立即生效并保存到 SmartZip.ini，不丢失当前页面、设置和外观。」（英文 `Choose the Settings language from the drop-down list. ...`）。
- `ui/SettingsNavigation.cs`：`BuildHome()` 不再追加 `BuildLanguageSwitch()`，主页无语言浮卡。
- `ui/SettingsWindow.cs`：删除 `pinButton` 字段及 `SizeChanged/Loaded` 宽度同步挂接，置顶按钮恢复为局部变量；「界面语言」说明改用 `LanguageDescription` 常量，`LanguageSwitchRow()` 渲染语言下拉框。
- `ui/Localization.cs`、`ui/LocalizationExtra.tsv`、`ui/LocalizationStrings.ahk`（经 `tools/update-localization.ps1` 重建）：删除已无引用的 `语言切换`、`切换设置界面语言`、`语言：简体中文`、`语言：English` 词条/正则，更新下拉说明文案；保留 `语言 → Language`、`界面语言 → Interface language`。
- 文档/版本：`README.md`、`ini.md`、`packaging/更新说明.txt`、`packaging/ReleaseNotes.en.txt`、`packaging/SmartZip-Agent.md` 同步；`SmartZip.ahk` 升至 `4.14-candidate66` / build `113`；`tools/test-detect.ps1`、`tools/test-cli-agent.ps1` 版本断言同步到 candidate66/build 113。
- `tools/test-i18n-ui.ps1`：
  - 移除主页语言卡布局辅助函数/断言（`Test-CardLayout`、`Test-HomeCardCombo`、`Test-GeneralLanguageRow`、`Scroll-Page`）；
  - 新增主页无语言浮卡检查（中文/英文、明暗主题，且置顶按钮仍在）；
  - 新增语言下拉框检查：控件类型为 `ComboBox`、与「压缩设置」页「压缩格式」下拉框高度一致（VM 实测 32px=32px）、选项包含 `简体中文` / `English`、展开列表后 UIA 可找到两个选项、当前选中项正确；
  - 单独截图展开列表：`zh-general-dropdown-open.png` / `en-general-dropdown-open.png`；
  - 语言切换改用键盘 HOME/DOWN/ENTER 并在失败时最多重试 5 次、按目标窗口标题确认切换成功，解决之前「标题切到 English 再切回」偶发失败（VM 连续两次完整运行均通过）；
  - 持久化/重启/暗色切回中文等用例改为通过下拉框切换并核对选中项。
  - 恢复脚本 UTF-8 BOM，保证 VM 内 Windows PowerShell 5.1 可正确读取中文文案。

## VM 定向界面验证（SmartZipTest11，PowerShell Direct + 计划任务，未碰主机键鼠屏）

使用 `win11-test-vm` 的 `vm-run11.ps1` 把候选包 `Releases\SmartZip_4.14-candidate66` 与更新后的 `tools/test-i18n-ui.ps1` 投递到 VM，在 `tester` 交互式会话以 `powershell.exe -NoProfile -STA` 运行隔离工作区测试（合成 ini/夹具，不读取真实用户数据）。

- VM 连续两次完整运行均 **20/20 PASS**，退出码 0（第二次日志：`vm-i18n-test.log`，STDOUT：`vm-i18n-console.log`，`vm-exit-code.txt`；投递器日志 `vm-run11-2.log`）：
  - `default_chinese_old_ini_migration_and_home_text` PASS：旧 ini 缺 `language` 迁移为 `zh-CN`，保留 `resultNotify=0` / `autoUpdate=0`。
  - `home_no_language_floating_card_zh_light` / `_en_light` / `_en_dark` / `_zh_dark` PASS：主页均无 `语言` 卡片/按钮/下拉框，置顶按钮仍在。
  - `general_language_dropdown_style_and_options_zh` PASS：`zh combo=ComboBox selection=简体中文 width=180 height=32 refHeight=32 items=[简体中文,English] zhGeneral=True compressComboHeight=32`。
  - `general_language_dropdown_style_and_options_en` PASS：`en combo=ComboBox selection=English width=180 height=32 refHeight=32 items=[简体中文,English] enStay=True leftCJK=0`。
  - `language_dropdown_switch_instant_same_page_general` PASS：中→英→中→英切换全程停留在「常规」页，`zhGeneral=True enStay=True backStay=True leftCJK=0`。
  - `english_persisted_to_ini_preserving_other_settings` PASS：`savedEn=True resultNotify0=True appearanceLight=True`（`[set] language=en` 写回 ini，其余设置保留）。
  - `english_restart_keeps_language` PASS：重启后标题 `SmartZip Settings`、主页无浮卡、常规页下拉选中 `English`、无中文残留。
  - `chinese_switch_back_dark_preserve_and_restart` PASS：暗色下切回中文，`savedZh=True darkPreserved=True restartZh=True`，重启后下拉选中 `简体中文`、主页无浮卡、暗色保留。
  - 其余 11 项（全 16 页英文无残留、任务时间轴/文字详情、下载监视记录、英文搜索、命令行参考复制反馈/剪贴板、820px 窄窗、暗色亮度、代码页工具窗、无残留进程等）全部 PASS。
- VM 截图 19 张见 `shots/`，其中关键证据：
  - 主页无浮卡：`zh-home-light.png`、`en-home-light.png`、`en-home-dark.png`
  - 常规页下拉框与展开列表：`zh-general-light.png`、`zh-general-dropdown-open.png`、`en-general-light.png`、`en-general-dropdown-open.png`、`zh-compress-combo-reference.png`（对照现有压缩格式下拉框）
  - 暗色/切换后：`zh-general-dark.png`、`en-general-dark.png`

## 主机无头回归（不打开 GUI）

`host-detect-cli-tests.log`：
- `tools/test-detect.ps1` — 9/9 PASS（build=113、文档 candidate66）
- `tools/test-cli-agent.ps1` — 9/9 PASS（`version=4.14-candidate66 build=113`）
- 未跑全量回归（按日常改动只做定向验证）。

## 构建与部署

- 构建命令：`pwsh -File .\build.ps1 -IniSource .\packaging\ci.ini`（同时生成发布目录与 zip 并部署）；`Releases\SmartZip_4.14-candidate66` 版本 `4.14-candidate66 (build 113)`。
- 发布包 zip：`Releases\SmartZip_4.14-candidate66.zip`，SHA256 `265DAEAEB381EB3016314F3E0BE0FA2E637872FB967318724E94A13ABFA7FA95`。
- 部署到 `F:\系统软件\SmartZip`（`deploy-stop.log` / `deploy-run.log` / `deploy-restore.log` / `deploy-verify.txt` / `deployed-info.json`）：
  - 部署前优雅停止 watcher PID 12556（向「SmartZip 目录监视」窗口发送 WM_CLOSE），剩余 0；部署后恢复 watcher PID 2252（`watch.pid=2252`，`watch-mode.txt`：`version=1 mode=realtime realtime=2 polling=0 degraded=`）。之后主人暂停主机测试进程时 watcher 被一并结束，已重新拉起最终 watcher PID 2800（`final-watch-restore.log`：`watch.pid=2800`，`watch-mode` 正常，`watch-state.txt` / `watch-records.txt` SHA256 仍不变）。
  - 部署的 `SmartZip.exe` SHA256 `23E13AA684647810C7F1B0AD9600C6DAB37A6ED4735EA0425B4D902FA4C5DB6D`、`SmartZip.Settings.exe` SHA256 `FA8D1AFA3023A90A0012DC965FC9B7352B546A931D7BE9E914C8CC4EA1B5E1AE`、`Contextmenu.exe` SHA256 `EE47FB55B3244E6DFB0BC1A19C0B42D0131281EFB46668A0FB7607AD349529D0`，以及 `SmartZip-Agent.md`、`README.md`、`ini.md`、`功能说明.md` 均与发布包一致（package_match=True）。
  - 备份目录：`F:\系统软件\SmartZip\backup_before_4.14-candidate66_20261223_215847`。
  - 主人 ini 逐键比对仅 `[temp] version '112' -> '113'`；`[set] language=zh-CN`、`appearance=light`、`resultNotify=1`、`compactSettings=1` 及其余设置全部保留。
  - 恢复监视前后 `watch-state.txt`（`522D0240...C37BD2`）与 `watch-records.txt`（`881C1D97...E2E8B1`）SHA256 不变。
  - 部署后 `SmartZip.exe info --result=...` 退出 0：`version=4.14-candidate66`、`build=113`、`buildTime=2026/12/23 21:55:00`（`deployed-info.json`）。

## 说明

- VM 测试 payload 中的候选包与部署目录 exe/文档哈希一致；截图与日志均在 VM 内产生后拷回主机。
- 语言下拉选项保留语言本名 `简体中文` / `English`，不随界面语言翻译；命令示例、真实文件名/路径等保留原样规则与上一轮一致。
