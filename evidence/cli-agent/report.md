# AI 命令行参考更新与新无头命令暴露（candidate61 / build 108）

## 改动摘要

- `packaging/SmartZip-Agent.md`（并部署到 `F:\系统软件\SmartZip\SmartZip-Agent.md`）：重写为完整 AI 命令行参考，覆盖全部公共子命令（含此前未写清的 `xhere`、`xto`、`preview`、`xc`、`o`、默认 `x`）、全部选项/默认值/行为、退出码、`--result` JSON 结构（含 `embedded`、`checks`、`listing`、`plan`/`info` 字段）、密码候选与安全注意、无头安全用法、PowerShell 示例和常见坑；同步更新 `README.md` 命令行章节。
- 新暴露公共无头只读命令：
  - `info [--result=json]`：输出版本/build/7-Zip/ini/exe 路径与版本、`vaultProtected`、命令列表等 JSON（不输出密码库内容或敏感配置值）。
  - `plan [--result=json] 路径...`：复用既有分卷归组逻辑（`BuildVolumeGroups`），输出 `selected`/`groups`/`expectedTasks`/`blockedGroups`/`items[...]` 计划 JSON。
  - `list [--password=...] [--code-page=...] [--limit=N] [--result=json] 压缩包...`：复用 `ArchivePreview` 的目录解析（含 MP4+ZIP 尾部目录、乱码编码重试），输出 `tasks[].listing`（`archive/readable/encrypted/locked/incomplete/files/folders/bytes/totalEntries/returnedEntries/truncated/entries[]`）；不弹预览窗、不写预览缓存/任务日志；对同一分卷组去重归一。
- 新选项/结果增强：
  - `x`/`xhere`/`xc`/`t`/`list` 新增 `--password=密码`（仅本次任务优先尝试，不写入任务参数存档/重试参数/结果 JSON；继续沿用上次密码、密码库/外部密码库、密码字典候选）。
  - `t --result` 的 `tasks[]` 新增 `checks` 数组（复用已完成的 `checkResults`：`path/name/ok/reason/warning/volumes/size`），通过项也可逐项读取。
  - `ui/ArchivePreview.ahk` 增加 `connection := 0` 与 `connection.pid` 空值保护、`TrySend` 连接判空，使目录解析可在无 GUI 连接下复用，同时不改变 GUI 预览行为。
- 修复：`Init` 中缺失输入路径分支因 `if FileExist(i) loop files ... else if ...` 缺少大括号导致 `else if` 未绑定的问题（现在 `copy`/`plan`/`list`/带 `--result` 等缺失路径会输出 stderr 并退出 2）。新无用命令/参数错误统一退出 2，结果文件写入失败退出 3。
- 版本：`4.14-candidate61` / build `108`（`SmartZip.ahk`、`ini.md`、`README.md`、`packaging/更新说明.txt` 同步）。

## 测试（定向，未跑全量回归）

1. `tools/test-cli-agent.ps1` — **9/9 PASS**（`test-cli-agent.log` / `console.log`，隔离工作区 + 合成夹具 + 合成密码，主机无头运行，无 GUI；`--result` 等命令均未残留 SmartZip/Settings 进程或窗口）：
   - `doc_covers_new_and_key_cli_topics`：包内 `SmartZip-Agent.md` 覆盖 `plan/list/info/xto/xhere/preview/xc/o`、`--result/--password/--limit`、`checks/listing`、静默参数、退出码与 `tasks/status`。
   - `info_stdout_json_and_result_file`：`info` 退出 0，stdout JSON 与 `--result` 文件一致且字段正确，无敏感字段/密码字样。
   - `plan_volumes_result_and_errors`：6 卷分卷组选择两卷→`groups=1, selected=2, volumeCount=6, expectedTasks=1`；缺失输入/无效选项/已有结果路径均退出 2 且 stderr 明确。
   - `list_plain_limit_polyglot_errors`：普通 ZIP 目录 `files=2/folders=1/entries=3`；`--limit=1` 截断正确；MP4+ZIP 复合文件通过尾部目录解析；无效 `--limit`/缺失输入退出 2。
   - `list_encrypted_needs_password`：头加密 7z 无密码/错密码退出 1 且 `status=failed`、错误提示加密；`--password=SynthPass61` 退出 0 且列出条目。
   - `check_checks_json_password_and_missing_volume`：`t --result` 的 `checks` 通过/加密失败/错密码/缺卷场景字段与状态正确；缺卷/不完整原因写入 `checks[0].reason`。
   - `extract_password_xhere_and_result_pipeline`：错密码 `x --result` 退出 1 且不产出文件，对密码退出 0 且产物正确；任务参数存档不含 `--password=`；`xhere` 无头直解通过；文档中的 `x → copy → a` 串联模板通过。
   - `argument_and_input_error_exit_codes`：缺失路径/无效选项/`info` 额外参数/已有 `--result` 路径均退出 2 且 stderr 明确。
   - `no_gui_windows_or_processes_left`：测试后无残留进程/窗口。
   - 样例输出见 `sample-info.json`、`sample-plan.json`、`sample-list.json`、`sample-check.json`、`sample-check-missing.json`、`sample-x-password.json`、`sample-copy.json`、`sample-archive.json`。
2. Win11 测试机 `SmartZipTest11` 仅做必要 GUI 回归（因修改了 `ArchivePreview.ahk` 的共享目录解析路径）：`tools/selftest-ui.ps1 -OnlyCase U06*`（预览切换/展开/解锁）**PASS**（`selftest-ui-U06.log`）；`-OnlyCase U10*`（预览分页）**PASS**（`selftest-ui-U10.log`）。

## 构建与部署

- 构建：`.\build.ps1 -NoDeploy -IniSource .\packaging\ci.ini`；`build` 与 `Releases\SmartZip_4.14-candidate61` 的 `SmartZip.exe`/`SmartZip.Settings.exe` 哈希一致。
- 发布包：`Releases\SmartZip_4.14-candidate61.zip` SHA256 `99E6AEC710D210C637B9DE75EBE8DFFEDBA3C1FB1BED6CB4CDA8789411163B40`。
- 部署到 `F:\系统软件\SmartZip`（`deploy-run.log`、`deploy-verify.txt`）：
  - `SmartZip.exe` SHA256 `81345F9B626D3B02B7223B71089E3E638BA92813E7027CBB0C73D684517D2237`（与包一致）。
  - `SmartZip.Settings.exe` SHA256 `35B8112C8C01103F693E544B74F271D9A30A84286CF4B5A0D02B9EE7159AFF60`（与包一致）。
  - `Contextmenu.exe` SHA256 `C5A9C7AE9423C34F89F574C3E2C844B1DEC5C01FFB7359FFC71D4F1F4F592BE5`。
  - `SmartZip-Agent.md` 部署哈希 `47DE8A1B73878E0B7813C1C1BB242ED66EF95848811943A3C1BADC52B2858C7B`，与仓库 `packaging\SmartZip-Agent.md` 一致。
  - 备份目录：`F:\系统软件\SmartZip\backup_before_4.14.0_20261222_205111`。
  - 主人 ini：仅 `[set] version 107 -> 108`，无旧 key 缺失/额外新增，其余设置保留（未输出敏感值）。
  - 部署前优雅停止真实 watcher（旧 PID 5348）及当时打开的主/设置窗口（PID 36968/25432，`deploy-stop.log` 剩余 0）；部署后恢复 watcher PID `34856`（`watcher-restored.txt`，`mode=realtime realtime=2 polling=0`），`watch-state.txt`/`watch-records.txt` 哈希前后不变，未触发真实目录解压。
  - 部署后用 `F:\系统软件\SmartZip\SmartZip.exe info` 冒烟：退出 0，`version=4.14-candidate61 build=108`，`deployed-info.json` 留证。
