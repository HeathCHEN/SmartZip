# SmartZip 4.15.49（build 164）发布与 item 328 修复证据

- 日期：2026-12-27
- 被测/发布包：`Releases\SmartZip_4.15.49`（`SmartZip.exe` SHA-256 `B7FC97CDB9F154089CFD704267FC579647C12E7B6154EE4723B05E3936EB95E8`，与 `build\SmartZip.exe` 一致）
- 发布压缩包：`Releases\SmartZip_4.15.49.zip` SHA-256 `A0932E8D601EFA053AFB4180B59AAC51B14BBB31C3DC838B09B1405361F98752`
- 对照基线：`build\baseline-4.15.48-pkg`（4.15.48 build 163，`SmartZip.exe` SHA-256 `674AD0DC927ADDEF0464F44F46BA5C6091C4CE436B27C5D593409188C7602E2B`）

## 1. 修复内容（对应真实素材报告 §7 P1–P6）

| 编号 | 修复 | 主要改动文件 |
| --- | --- | --- |
| P1 | `detect` 对目录（空目录/普通目录）不再内部报错，返回完整 `split`/`embedded` 对象与结构化 `failed` 项、始终输出 JSON | `ArchiveDetect.ahk` |
| P2 | `list` 支持 MP4/PNG+尾部 ZIP64 复合包（普通 EOCD 字段置满、带注释、尾部附加数据；ZIP64 EOCD 按本地布局定位）；detect/list/x 结论一致 | `EmbeddedArchive.ahk`、`modules\ZipProbe.ahk`、`ArchiveDetect.ahk` |
| P3 | ZIP 分卷容错浏览器重命名主卷 `name(01).zip` / `name(1).zip`：与 `name.z01` 归为同一组（detect/plan/list/x/plan 阻塞语义统一）；仅传主卷时 detect 返回 `kind=zip-split` + `missing` 缺 `.z01`、plan 计入 `blockedGroups`/`expectedTasks=0`、x 立即停止且无产物；重命名主卷提取/列目录时用临时硬链接/符号链接别名（不复制大文件、自动清理） | `ArchiveDetect.ahk`、`src\SmartZip\EntryAndCli.ahk`、`src\SmartZip\ExtractionPipeline.ahk` |
| P4 | 原生 RAR5（含 `-hp` 头加密、改错后缀 `.r32`）detect `embedded.found=false`；原生格式与尾部 ZIP/ZIP64 走快路径，不再整文件内嵌扫描；非尾部内嵌仍分块扫描（文档如实说明） | `EmbeddedArchive.ahk`、`ArchiveDetect.ahk` |
| P5 | `--as-ext=zip` 先走统一内容检测，MP4+尾部 ZIP64 复合包与默认 x 一致提取内嵌包，不再报“这是 MP4 视频，不是压缩包” | `src\SmartZip\ExtractionPipeline.ahk` |
| P6 | 新增测试专用删除模式 `SMARTZIP_TEST_PERMANENT_DELETE=1`：测试脚本统一设置，产品删源/回收辅助函数在测试模式下永久删除（正常用户行为不变）；`test-pipeline-matrix.ps1` 新增回收站残留断言；主人现有回收站项未清理 | `modules\Util.ahk`、`src\SmartZip\ProgressRun.ahk`、`modules\WatchService.ahk`、`tools\test-*.ps1`、`tools\selftest*.ps1`、`tools\run-regression.ps1` |

## 2. 旧版对照（`before-after-compare.txt`）

- P1：旧版 detect 空目录 stderr `SmartZip: This value of type "Integer" has no property named "isVolume".`、无 JSON；新版返回结构化 failed 项。
- P2：旧版对 `.zip` 扩展的 MP4+ZIP64 复合包 `list` 退出 1「无法读取压缩包目录…」；新版 `list` 退出 0、可读 1 条目。
- P3：旧版浏览器重命名两卷 `plan` 为 `groups=2/expectedTasks=1/blocked=1`、主卷按 single；新版 `groups=1/expectedTasks=1/blocked=0/kind=zip-split`，仅主卷 `plan` 为 `blocked=1/expectedTasks=0/missing=name.z01`。完整两卷 `detect/list/x` 均通过。
- P4：旧版原生 RAR5 `-hp` detect `embedded.found=true/format=RAR5`；新版 `found=false`。
- P5：旧版 `x --as-ext=zip` 失败「这是 MP4 视频，不是压缩包（文件后缀可能被改错）」；新版成功提取内嵌文件。

## 3. 性能对照（`perf-compare.txt`，主机合成 4GB/3GB 随机数据）

| 场景 | 4.15.48 旧版 | 4.15.49 新版 |
| --- | ---: | ---: |
| detect 4GB RAR5 `-hp` | 44,803 ms | 93 ms |
| x 失败路径 4GB `.r32` 改名 RAR5 | 45,645 ms | 455 ms |
| detect 4GB MP4+尾部 ZIP64 | 44,652 ms | 97 ms |
| detect 3GB PNG+尾部加密 ZIP64 | 33,540 ms | 97 ms |
| x 失败路径 3GB PNG+加密 ZIP64 | 33,773 ms | 473 ms |

说明：GB 级带尾部 ZIP/ZIP64 的复合包走尾部索引快路径；尾部无 ZIP 索引、需在任意偏移查找内嵌 RAR/7z/ZIP 的大文件仍会分块扫描（可能在慢盘/机械盘耗时数十秒），已在 `SmartZip-Agent.md` 说明。PNG+加密内嵌 ZIP 失败路径仍需切片到临时目录后由 7-Zip 报密码失败，耗时取决于临时盘写入速度。

## 4. 测试结果（最终包 `Releases\SmartZip_4.15.49`）

- `quick`（`quick-summary.json`）：3 suites，PASS=82 / FAIL=0 / SKIP=0（pipeline-unit 9、settings-contract 31、pipeline-matrix 42；matrix 含新增 `test_del_source_fixtures_not_in_recycle_bin`）。
- `test-detect.ps1`（`detect-summary.log`）：15 PASS / 0 FAIL（新增 P1 目录、P2/P5 ZIP64 复合包、P3 浏览器重命名/仅主卷缺卷、P4 RAR5/快路径用例）。
- `test-cli-agent.ps1`（`cli-agent-summary.log`）：10 PASS / 0 FAIL（新增 list MP4+ZIP64、`--as-ext=zip` 与默认一致用例）。
- `test-embedded.ps1`（`embedded-summary.log`）：scanFail=0，slices=19 sliceFail=0，e2e=57 e2eFail=0。
- `test-rar-fallback.ps1`（`rar-fallback-summary.log`）：7 PASS / 0 FAIL。
- 定向 watcher/删源套件（`targeted-watcher-summary.log`）：item274（含删源失败路径）、item275、item281、item317、item318、item327 全部 PASS。
- 回收站项数（`recycle-check.txt`）：测试与部署全程前后均为 **361**，delta=0，未新增/清理任何回收站项；主人原有 311 项历史测试残留与真实项保持不动，留主人决定。

## 5. 部署校验（`deploy-verify.txt` / `deploy-pre.txt`）

- 目标：`F:\系统软件\SmartZip`；先优雅停止设置窗口、主程序与 watcher（`deploy-stop.log` AFTER remaining=0）。
- 备份：`F:\系统软件\SmartZip\backup_before_4.15.49_20261227_050748`（含旧 exe、ini 等；备份 ini SHA-256 与部署前一致）。
- 部署文件 SHA-256 与发布包一致（`SmartZip.exe`/`SmartZip.Settings.exe`/`Contextmenu.exe`/文档）。
- `SmartZip.exe` ProductVersion=4.15.49、FileVersion=4.15.49.0；`info` JSON version=4.15.49/build=164。
- 主人 `SmartZip.ini` 仅程序迁移键 `temp|version` 变化（`[temp] version` 163→164，见 deploy-pre/deploy-verify），键数量保持 129，无删键/新增键；未手动改主人配置值。
- watcher 恢复运行（PID 9072，alive=True，mode=realtime），可见窗口数 0；`watch-state.txt`/`watch-records.txt` 哈希前后一致，未动主人监视数据。

## 6. 遗留/未覆盖

- 真实大包的加密成功解压、>4GB 新建 zip64、3–4GB 大包 VM 预览/watcher、真实分卷/RAR5 加密成功路径仍为缺口（按真实素材测试规范不猜密码，由合成夹具覆盖；本次未跑 VM UI/watcher UI 套件，改动不涉及界面布局）。
- 311 项历史回收站测试残留按要求未清理，留主人决定。
- 原生 `-hp` RAR5 改错后缀 `.r32` 失败文案仍走内嵌加密提示（耗时已降到秒级）；未改变现有错误分类测试契约。
