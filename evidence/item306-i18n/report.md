# 设置界面中英双语切换（candidate64 / build 111）

## 改动摘要

- 语言设置：新增 `[set] language=zh-CN|en`（默认 `zh-CN`）。旧配置缺少 `language` 或值无效时自动补写 `zh-CN`，其余设置保持不变；`SmartZip.exe` 新建 ini 时写入 `zh-CN`。
- 主页红框位置（右下角）新增「语言 / 简体中文 / English」分段切换卡片；「常规」页顶部也提供同样的「界面语言」入口。切换即时刷新，不重启、不丢当前页面/设置/明暗主题；保存后立即写入 ini，重启后保持。
- 统一资源方案：
  - `ui/Localization.cs`：运行时本地化核心（`T`、`ApplyTree`、`TranslateDetail`、`Attach`、模式/组合匹配）；使用 `ConditionalWeakTable` 记录原文与渲染值，支持 en↔zh 还原，200ms 计时器覆盖动态/重建控件。
  - `ui/LocalizationStrings.tsv`：核心 C# 文案 789 条；`ui/LocalizationExtra.tsv`：动态/共享/AHK 文案（含提示/状态/任务阶段/监视记录/菜单/复制指南摘要等）；`packaging/ReleaseNotes.en.txt` + 英文分类解析支持英文更新说明。
  - `ui/SettingsLocalization.cs`：语言字段、主页/常规页切换控件、语言消息处理、刷新与计时器。
  - `ui/Localization.ahk` + 自动生成的 `ui/LocalizationStrings.ahk`（`tools/update-localization.ps1` 从两份 TSV 生成）：AHK 侧 `LocTr` 与 `WatchStatusTextEnglish`，覆盖下载监视状态、托盘菜单/提示、启动/开始解压/解压完成通知、发现压缩包弹窗与右键菜单默认名称（含旧版默认名识别）。
  - `SmartZip.ahk` 将 `ini.language` 经 `SmartZipWindowConnection` 传给 WPF 设置进程、工具弹窗和 AHK 提示；`SettingsPanel.Save` 检测到语言变更后重启监视并刷新状态/菜单文案。
- 覆盖范围：设置窗口所有页面/分组/卡片/按钮/勾选/说明/提示/状态/空状态/搜索占位与英文搜索、对话框与文件选择框、任务列表列头/时间轴/文字详情、下载监视状态/记录/详情/搜索、命令行参考标题/分组/说明/复制反馈与英文复制指南（命令示例保留原样可执行）、代码页/密码/预览工具窗口静态文案与提示、提示/错误消息、`SmartZip-Agent.md` 英文版本、默认右键菜单名称。
- 布局/截断处理：英文下任务列表操作/状态列与监视记录方式/结果列增加最小宽度，窄窗 820px 英文无横向溢出，长命令换行保持。
- 文档同步：`README.md`、`ini.md`、`packaging/更新说明.txt`、`packaging/SmartZip-Agent.md`（版本号）；版本 `4.14-candidate64` / build `111`。

## 测试（定向，不跑全量回归）

1. Win11 测试机 `SmartZipTest11` 隔离工作区运行 `tools/test-i18n-ui.ps1` — **14/14 PASS**（`vm-i18n-ui.log`，STDOUT 见 `vm-i18n-console.log`）：
   - 旧 ini 缺 `language`：自动迁移 `zh-CN`，保留 `resultNotify/autoUpdate/appearance/targetDir` 等设置；中文默认首页与切换卡可见。
   - 常规页中↔英切换：标题/页面即时刷新、停留在常规页、设置和外观不变；主页红框切换控件存在并可用。
   - 英文全部 16 个页面（主页/常规/复制结果/密码库/排除与重命名/备用工具/压缩设置/缓存结构/任务与调试/下载监视/任务列表/命令行参考/关联/自定义/新增内容/关于）：可见文本 + 只读详情/路径/菜单名称值扫描，残留中文 **0**（命令示例、`简体中文` 本名、`%SmartZipDir%\日文乱码处理软件.exe` 等必要文件名除外）。
   - 任务列表：真实中文任务日志的时间轴与「文字详情」全部英文（`Read settings`、`Format detection and embedded scan`、`Extract files`、`Organize output`、`Total time`、`Success` 等），无中文残留；截图 `en-tasks-light/dark.png`、`en-tasks-textdetails-light.png`。
   - 下载监视：带中文来源的合成监视记录表格/详情/状态全部英文（`Extracted`、`Skipped`、`Encrypted archive matched password automatically`、`Silent background`、`Show extraction flow`、`Time:`/`Result:`），残留 0；AHK `WatchStatusTextEnglish` 输出的 `Disabled. Enable and save...` 状态可见。
   - 英文搜索：搜索 `password` 返回英文结果；命令行参考复制按钮英文反馈 `SmartZip call guide copied.`，剪贴板 8230 字符英文指南（含英文分组/示例说明/`detect` 摘要），不含中文指南头部/中文 `SmartZip-Agent.md` 全文。
   - 英文 820px 窄窗无横向裁剪；浅色/暗色截图与亮度采样（light 240 / dark 47），暗色下全部 16 页仍无中文残留。
   - 持久化：切换英文保存 `language=en` 且其他设置保留；关闭重启后直接为英文界面；切回中文保存 `zh-CN`；暗色下切换回中文保持当前页/暗色，重启保持中文；最终无残留 GUI/后台进程。
   - 代码页工具窗口英文：标题 `Choose or enter the code page you need`、`Common code pages`、`Code page number`、`Other code pages`、`Add/Delete/Cancel/OK`，无中文残留（截图 `en-codepage-tool-dark.png`）。
   - 截图 15 张见 `shots/`：浅/暗色英文 Home、General、Tasks、Download watch、Command line reference，窄窗 Command line reference、任务文字详情、代码页工具窗，以及中文 Home/常规（暗色）。
2. 主机最终包无头定向回归（`host-detect-cli-tests.log`）— **18/18 PASS**：
   - `tools/test-detect.ps1` 9/9 PASS（版本/文档/`info` 断言更新到 candidate64/build111；detect 格式/分卷/内嵌/错误退出码/无残留等）。
   - `tools/test-cli-agent.ps1` 9/9 PASS（info/build111、plan、list、t、x/--password/xhere/result、错误退出码等）。
3. 未跑全量回归（按任务要求）。

## 构建与部署

- 构建：`.\build.ps1 -NoDeploy -IniSource .\packaging\ci.ini`；`Releases\SmartZip_4.14-candidate64\SmartZip.exe` / `SmartZip.Settings.exe` / `Contextmenu.exe` 构建成功，版本 `4.14-candidate64 (build 111)`。
- 发布包：`Releases\SmartZip_4.14-candidate64.zip` SHA256 `7B2AB528EC72CB108BDC9A63847A00903548CA3B619EDB9E3C7D42C383286E6C`。
- 部署到 `F:\系统软件\SmartZip`（`deploy-run.log`、`deploy-stop.log`、`deploy-restore.log`、`deploy-verify.txt`）：
  - `SmartZip.exe` SHA256 `8855213866D8354738DD3F867BCC72FA252E7A3E45F41BFF64AE64738BC07DE2`（与包一致）。
  - `SmartZip.Settings.exe` SHA256 `AC40592CFD24F78C280409419BEB24280F761539D66A5742015E251145218B74`（与包一致）。
  - `Contextmenu.exe` SHA256 `C5A9C7AE9423C34F89F574C3E2C844B1DEC5C01FFB7359FFC71D4F1F4F592BE5`（与包一致）。
  - `SmartZip-Agent.md` SHA256 `93A882717F4E8BE62D6E28F7D03567AE37D4D44E027C6B97D446FD55A1F37D1A`（与仓库一致）；`README.md`/`ini.md` 同包一致。
  - 备份目录：`F:\系统软件\SmartZip\backup_before_4.14.0_20261222_221743`（含旧 exe/Settings/ini，旧 exe 哈希与部署前一致）。
  - 部署前优雅停止：SmartZip 主进程 15908、Settings 18184（当时主人设置窗口打开）、watcher 26512，剩余 0；部署后恢复 watcher PID `37704`（`\"SmartZip.exe\" --watch`），`watch.pid=37704`。
  - 主人 ini：仅新增 `[set] language=zh-CN` 与 `[temp] version 110 -> 111`；逐键比对无其他新增/删除/变更，其余设置完整保留。
  - 恢复监视前后 `watch-state.txt`（`522D0240...C37BD2`）与 `watch-records.txt`（`881C1D97...E2E8B1`）SHA256 不变；`watch-mode.txt` 为 `version=1 mode=realtime realtime=2 polling=0 degraded=`。
  - 部署后 `F:\系统软件\SmartZip\SmartZip.exe info` 冒烟退出 0：`version=4.14-candidate64`、`build=111`、`commands`/`headlessCommands` 正常（`deployed-info.json`）。
  - 说明：部署时主人原来打开的设置窗口已优雅关闭，部署后仅恢复下载监视后台进程；主人重新双击 `SmartZip.exe` 即可打开中文（默认）设置窗口。

## 已知说明/例外

- 保留原文的例外：语言切换控件中的本名「简体中文」、命令行参考/复制指南里的命令示例（含示例中文路径/占位符，保持可执行）、真实程序文件名（如 `%SmartZipDir%\日文乱码处理软件.exe`）、监视记录中的真实文件/目录路径。
- `SmartZip-Agent.md` 仍为中文全文（仓库内容未改写），英文模式下复制指南改为英文摘要 + 说明，不再附带中文全文；中文模式仍附带最新全文。
- 托盘菜单/系统通知/右键菜单默认名已接入同一套 `LocTr`/默认名映射并随包编译；本次自动化覆盖了设置页英文、AHK 英文监视状态与英文默认菜单名称显示，未额外自动点击真实托盘图标/系统 toast/写注册表右键菜单（按不跑全量回归范围）。
