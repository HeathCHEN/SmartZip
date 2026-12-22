# 主页语言卡布局调整（candidate65 / build 112，item306 跟进）

针对主人对主页右下角语言卡的反馈：
1. 「简体中文」「English」两个按钮改为上下排列；
2. 按钮宽度与窗口底部「窗口置顶 / Keep window on top」按钮一样宽；
3. 「语言 / Language」标题在卡片内居中。

## 改动摘要

- `ui/SettingsLocalization.cs`：
  - 主页语言卡 `BuildLanguageSwitch()` 改为「居中标题 + 上下排列的分段按钮」；保留现有卡片圆角、分段按钮 `AppearanceSegment` 样式/选中态、工具提示与 Automation 名称；标题用 `Hint("语言")` 且 `HorizontalAlignment=Center / TextAlignment=Center`。
  - `BuildLanguageButtonsFrame(bool vertical)`：主页用纵向 StackPanel（两个按钮间距 4px），常规页保持横向分段布局但复用同一套按钮样式与宽度；按钮 `LanguageButton` 去掉了原先固定 `MinWidth=78`，改为按置顶按钮实际宽度同步。
  - `UpdateLanguageButtonWidths()`：取 `pinButton.ActualWidth` 同步设置所有语言按钮的 `Width/MinWidth`，在置顶按钮 `SizeChanged/Loaded` 及每次 `ApplyLocalizationCore()` 时刷新；中英文切换导致置顶按钮文字宽度变化时自动跟随（中文 82px、英文 154px，实测差值 0）。卡片宽度随按钮宽变化，标题始终居中；卡片仍位于主页右下角、在滚动页内，位于底部置顶按钮行之上，不覆盖置顶按钮，1000px/820px 窄窗无横向溢出。
- `ui/SettingsWindow.cs`：底部置顶按钮改为字段 `pinButton`，挂接 `SizeChanged`/`Loaded` 触发语言按钮宽度同步；其余布局不变。
- `ui/LocalizationExtra.tsv`（并重新生成 `ui/LocalizationStrings.ahk`）：补/保留 `语言切换 → Language switch`，自动化名称随英文切换；去重 Extra TSV 中重复行。
- 文档/版本：`README.md`、`ini.md`、`packaging/更新说明.txt`、`packaging/ReleaseNotes.en.txt`、`packaging/SmartZip-Agent.md` 同步；`SmartZip.ahk` 版本升至 `4.14-candidate65` / build `112`；`tools/test-detect.ps1`、`tools/test-cli-agent.ps1` 版本断言更新到 candidate65/build 112。

## 测试（定向，不跑全量回归）

1. VM `SmartZipTest11` 运行更新后的 `tools/test-i18n-ui.ps1` — **19/19 PASS**（`vm-i18n-layout-test.log`，STDOUT 见 `vm-i18n-layout-console.log`）：
   - 新增 5 项：
     - `home_language_card_layout_zh_light` PASS：1000×820 与 820×760 下按钮宽=置顶按钮宽（82/82，delta 0）、上下排列 gap=4、左右对齐 delta=0、标题中心偏差 0、卡片距置顶按钮 97/12px、右侧溢出 -30/-42（不溢出）。
     - `home_language_card_layout_en_light` PASS：1000×820 与 820×760 下按钮宽=置顶按钮宽（154/154，delta 0）、gap=4、标题中心偏差 0、距置顶按钮 12px、右侧溢出 -42。
     - `home_language_card_layout_en_dark` PASS：同上（154/154，gap=4，titleCenterDelta=0，pinGap=12，overflowR=-42）。
     - `home_language_card_layout_zh_dark` PASS：1000×820 与 820×760 下（82/82，gap=4，titleCenterDelta=0，pinGap=97/12，overflowR=-30/-42）。
     - `general_language_entry_matches_pin_width` PASS：常规页中文 82/82=pin 82、英文 154/154=pin 154，delta=0，同一行对齐。
   - 原有 14 项全部保持 PASS：旧 ini 迁移/默认中文、常规页中英即时切换并保持当前页/设置/主题、英文全部 16 页无残留中文、英文搜索、任务时间轴/文字详情、下载监视记录、命令行参考复制反馈/剪贴板、820px 窄窗、ini 持久化/重启保持、暗色主题与亮度、代码页工具窗英文、暗色切回中文并重启保持、无残留进程。
   - 截图 23 张见 `shots/`；新增主页语言卡专门截图（中文/英文 × 浅色/暗色 × 1000×820 / 820×760）：
     `zh-home-card-light-1000.png`、`zh-home-card-light-820.png`、`en-home-card-light-1000.png`、`en-home-card-light-820.png`、`zh-home-card-dark-1000.png`、`zh-home-card-dark-820.png`、`en-home-card-dark-1000.png`、`en-home-card-dark-820.png`，以及常规页 `zh-general-light.png`/`en-general-light.png`/`en-general-dark.png`/`zh-general-dark.png` 和既有全页面/任务/监视/命令行/工具窗截图。
2. 主机最终包无头定向回归（`host-detect-cli-tests.log`）— **18/18 PASS**：
   - `tools/test-detect.ps1` 9/9 PASS，`tools/test-cli-agent.ps1` 9/9 PASS（含版本/文档/build=112 断言）。
3. 未跑全量回归（按任务要求）。

## 构建与部署

- 构建：`.\build.ps1 -NoDeploy -IniSource .\packaging\ci.ini`；`Releases\SmartZip_4.14-candidate65` 版本 `4.14-candidate65 (build 112)`。
- 发布包：`Releases\SmartZip_4.14-candidate65.zip` SHA256 `7180370EDD26346F3AC4776F1C02D4B2342E93BDF5E21EE844ADA83607068008`。
- 部署到 `F:\系统软件\SmartZip`（`deploy-stop.log`/`deploy-run.log`/`deploy-restore.log`/`deploy-verify.txt`）：
  - `SmartZip.exe` SHA256 `A106ACE6C97EB17BA4B979CB6483BD8CD38401E6DD8FB669839350324C2E68E2`（与包一致）。
  - `SmartZip.Settings.exe` SHA256 `228954C94C38C6BD593D818952B59A047E3F4C76A271F80DF7030C57DC5818EA`（与包一致）。
  - `Contextmenu.exe` SHA256 `C5A9C7AE9423C34F89F574C3E2C844B1DEC5C01FFB7359FFC71D4F1F4F592BE5`（与包一致）。
  - `SmartZip-Agent.md` SHA256 `5E11475124552EF6FC7AB554B3DCDA150B88788163DC0EF8EF4D9E85F530D24B`、`README.md` SHA256 `B2F3F6DCA41850880E9D4620B9694191E9E9813B0E346E03D90BC466AFE525CC`、`ini.md` SHA256 `08CFA00CE98129C43A83F4E1D39D8254011625DDD818F7869EC2EEED4682A73C`（均与包一致）。
  - 备份目录：`F:\系统软件\SmartZip\backup_before_4.14.0_20261222_225958`（旧 exe/Settings/ini 哈希见 verify）。
  - 部署前优雅停止：SmartZip 32696、Settings 41488（主人重新打开的中文设置窗口）、watcher 22912，剩余 0；部署后恢复 watcher PID `44560`（`"SmartZip.exe" --watch`），`watch.pid=44560`。
  - 主人 ini：逐键比对仅 `[temp] version 111 -> 112`；`[set] language=zh-CN`、`appearance=light` 及其余全部设置保留。
  - 恢复监视前后 `watch-state.txt`（`522D0240...C37BD2`）、`watch-records.txt`（`881C1D97...E2E8B1`）SHA256 不变；`watch-mode.txt` 为 `version=1 mode=realtime realtime=2 polling=0 degraded=`。
  - 部署后 `SmartZip.exe info` 退出 0：`version=4.14-candidate65`、`build=112`（`deployed-info.json`）。
  - 说明：部署时主人打开的设置窗口再次被优雅关闭，部署后仅恢复下载监视后台进程；重新双击 `SmartZip.exe` 即可看到新语言卡（默认中文）。

## 已知说明

- 保留原文的例外与上一轮一致：语言按钮本名「简体中文」、命令行示例、真实文件名/路径；托盘/通知/右键菜单默认名仍由同一套 AHK 词条与默认名映射覆盖。
- 上一轮完整本地化验证与部署记录见 `evidence/item306-i18n/report.md`；本轮仅针对语言卡布局、等宽/居中/窄窗/暗色与回归验证，不跑全量回归。
