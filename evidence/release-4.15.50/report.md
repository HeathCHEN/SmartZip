# SmartZip 4.15.50（build 165）item 329 修复、验证与部署证据

- 日期：2026-12-27
- 分支：`HeathCHEN/cleanup-conservative`（基线 `6093406` 4.15.49）
- 目标：修复 SmartZip 预览内藏候选检查的噪音、失败原因、魔数误报确认、状态文案与预览缓存清理。
- 被测/发布包：`Releases\SmartZip_4.15.50`（`SmartZip.exe` SHA-256 `2BB5F362D07E27FB4F8D3A7B0A1DEC3DF2198A203D634E908A2BDFB02AD6A37F`，`SmartZip.Settings.exe` `F810E88AEB758827BCDF282C9031B9D3552A724CA6D8A0976B5926253E96AFBE`，`Contextmenu.exe` `B0AA467084A206BA0063E55677FE8ECB00D237B4CB1B38AD719230F7B8C54736`）
- 发布压缩包：`Releases\SmartZip_4.15.50.zip` SHA-256 `82D5961DC23E955D7CE8BA619A5A1D1B0942149A04E414777E60A744E704CDA6`
- 所有测试使用隔离目录/合成夹具/合成密码；未读取主人真实密码库或真实压缩包内容。

## 1. 各问题根因与改法

| 点 | 根因 | 改法 |
| --- | --- | --- |
| 1 候选过滤过宽 | `IsEmbeddedShape` 只排除了纯文本后缀，`.assets/.dll/.pak/.bin/.dat/.so/.resS/.docx` 等数据/系统/办公容器全部先解出到 TEMP 再扫描；旧包在合成加密固实 7z/RAR5 中把 14 个 Unity 数据文件全部入队（旧状态“已检查 12 个候选”，`step begin` 15 次）。 | 新增 `modules/PreviewProbePolicy.ahk` 统一后缀策略和文案；`IsEmbeddedShape` 排除压缩包后缀（走 archive 分支）、纯文本、数据/二进制/系统/安装器/数据库/磁盘镜像/游戏数据容器（`.assets/.dll/.pak/.bin/.dat/.msi/.exe/.sys/.img` 等）及 Office/OpenDocument/EPUB/XPS 容器；媒体/图片/PDF/未知后缀保留。`.exe/.com/.scr` 解出后仅当 `ArchiveDetect.SfxCandidate` 确认是 PE+尾部归档的自解压包才继续扫描，保留 SFX 场景。 |
| 2 “无法读取”根因 | `MaterializeProbeEntry` 的 `catch` 吞掉 `ExtractNestedArchive` 的所有异常；`TryEmbeddedExpand` 把所有未解出都计为 `unreadable`（文案统一“无法读取”）。`ProbeExtractTimeout` 只看条目大小、最低 15s，固实/加密包解单条目需先解出前序数据，大包或慢盘会超时；7-Zip 退出码/错误输出未捕获。 | `ExtractNestedArchive` 改用新增 `Run7zCaptureTimeout` 捕获 stdout/stderr/退出码（`-sccUTF-8`，不经过 cmd.exe），由 `EmbeddedProbeClassifyExtract` 区分解出超时/无法解出/解密失败/读取失败；`ProbeExtractTimeout` 额外按源包体积放宽（`Min(900, ceil(archiveSize/16MB))`）；新增只读测试钩子 `SMARTZIP_PREVIEW_PROBE_TIMEOUT_MS`；状态按真实原因分类计数并显示。 |
| 3 魔数误报 | 检查确认 `EmbeddedArchive.Probe` 已要求 ZIP 本地头+EOCD+中央目录交叉校验/ZIP64、RAR4 头 CRC16 链、RAR5 块 CRC32 链、7z 起始头 CRC32+下一头 CRC32，不是纯魔数命中。旧包“发现 1 个内藏压缩包”的合成用例中该候选确实能成功列目录/展开（`found=OK`），属真实内藏 ZIP。 | 未放宽/收紧结构确认；补充 `test-embedded.ps1` 与 `test-detect.ps1` 的 `.assets` 形态用例：仅含 PK/RAR5/7z 魔数→`no-candidate`，截断本地头→`damaged`，真实内藏 ZIP 仍按偏移/结束位置命中。 |
| 4 状态文案重复/绕口 | `SendEmbeddedResult` 先写“另有 10 个候选未完成检查（超过单次检查上限 3、无法读取 7）”，`EmbeddedSkipText` 再列 3 个对象后追加“其余 7 个候选未完成检查”，总数重复；且“超过单次检查上限 3”易被读成上限是 3。 | `EmbeddedSkipStatusSuffix` 统一输出：`已检查 N 个候选，发现/未发现…；X 个候选未检查：原因计数…；未检查对象示例（共 X 个，仅列前 3 个）：…`；无重复总数/无“其余 N 个候选未完成检查”；原因计数“受单次检查上限限制”不再像错误；`checked=0 && examined=0` 只报“未发现内藏压缩包”。中英文词条写入 `ui/LocalizationExtra.tsv` 并重建 `ui/LocalizationStrings.ahk`，通过 `LocTr` 输出。 |
| 6 缓存目录 2081 文件 | `PreviewCacheTrim` 的 `DateDiff("D", item.time, A_Now)` 参数顺序不符合 AHK v2 签名，抛错被 catch 静默吞掉 → maxFiles/maxDays/maxMB 从未生效；同时 `test-embedded.ps1`/`test-rar-fallback.ps1` 未隔离 LOCALAPPDATA，端到端 SmartZip 把 Temp 夹具结果缓存写入真实目录（2081 中 r1=1699、v2=382；Temp 路径 1583）。 | 修复 `modules/PreviewCache.ahk` 为 `DateDiff(A_Now, item.time, "Days")`，同步修复 `modules/AppMaintenance.ahk` 同类 `DateDiff` 误用；补齐两个测试脚本的 LOCALAPPDATA/TEMP 隔离；`test-probe-policy.ps1` 增加 trim 单测；隔离端到端验证 261→200。详见 `cache-investigation.txt`。 |

### 透明披露：PreviewCache 文件数变化
在补齐 `test-embedded.ps1` 隔离前的一次主机 `test-embedded` 运行使用了 4.15.50 新包，向真实 LOCALAPPDATA 写入合成夹具结果缓存并触发已修复的 `PreviewCacheTrim`，使主人 `%LOCALAPPDATA%\SmartZip\PreviewCache` 从 2081 自动裁剪为 200（保留最新 200 个；未手动删除/清空，未清理回收站）。随后已补齐隔离并复跑，缓存数保持 200（部署前后均 200）。缓存为可重建派生数据，但原 2081 个旧缓存文件无法恢复；后续正常预览会按 `previewCacheMaxFiles=200` 稳定裁剪。未读取/修改任何真实密码或压缩包内容。

## 2. 改动文件
- 核心/预览：`modules/PreviewProbePolicy.ahk`（新增）、`modules/PreviewCache.ahk`、`modules/AppMaintenance.ahk`、`SmartZip.ahk`（版本与 include）、`ui/ArchivePreview/ProbeExpand.ahk`、`ui/ArchivePreview/Probe.ahk`、`ui/ArchivePreview/Password.ahk`、`ui/ArchivePreview/Core.ahk`、`ui/ArchivePreview/LoadTree.ahk`、`ui/ArchivePreview/Cache.ahk`。
- 本地化：`ui/LocalizationExtra.tsv`、`ui/LocalizationStrings.ahk`。\n- 测试隔离：`tools/isolate-test-env.ps1`（新增）、`tools/test-*.ps1`/`selftest*.ps1`/`run-regression.ps1` 统一接入；`docs/testing-rules.md`、`docs/regression-test-plan.md` 补充“测试不得写真实预览缓存”。
- 测试：`tools/test-probe-policy.ahk`/`.ps1`（新增并登记 quick/headless/full）、`tools/test-preview-auto.ps1`、`tools/test-embedded.ps1`、`tools/test-detect.ps1`、`tools/test-rar-fallback.ps1`、`tools/run-regression.ps1`。
- 版本/文档：`README.md`、`ini.md`、`packaging/使用说明.txt`、`packaging/SmartZip-Agent.md`、`packaging/更新说明.txt`、`packaging/ReleaseNotes.en.txt`、`docs/regression-test-plan.md`、`docs/cleanup-conservative.md`、`evidence/release-4.15.50/*`。

## 3. 测试结果（旧/新对照）
- 主机 `run-regression.ps1 -Profile quick`（4 suites）：**PASS=93 / FAIL=0 / SKIP=0**（pipeline-unit 9、settings-contract 31、pipeline-matrix 42、probe-policy 11），见 `quick-summary.json`。
- `test-embedded.ps1`：`scanFail=0 slices=20 sliceFail=0 e2e=57 e2eFail=0`（新增 `unity_real_embedded.assets`、`unity_fake_magic.assets`、`unity_truncated_zip.assets` 均 PASS），见 `embedded-summary.log`。
- `test-detect.ps1`：15/15 PASS（新增 `detect_assets_fake_magic_vs_real_embedded`），见 `detect-summary.log`。
- `test-cli-agent.ps1`：10/10 PASS（version=4.15.50 build=165），见 `cli-agent-summary.log`。
- `test-rar-fallback.ps1`：7/7 PASS，见 `rar-fallback-summary.log`。
- VM `test-preview-auto.ps1`（Win11 `SmartZipTest11`，新包）：**25/25 ok=True**（原 21 + 4 新用例：unity-disguised-7z-filter、unity-disguised-rar5-filter、embedded-budget-wording、embedded-timeout-reason），见 `preview-auto-summary.tsv`。
- 旧包对照（4.15.49 运行同一脚本）：原 21 用例全部 ok=True；4 个新用例按预期失败并复现问题，见 `before-after-compare.txt` 与 `old-preview-auto-summary.tsv`：
  - 加密固实 7z/RAR5（单个伪装 PDF 内藏 ZIP，内部 14 个 `.assets/.dll/.pak/.dat/.bin/.so/.resS` 数据条目）：旧 `已检查 12 个候选，发现 1 个内藏压缩包；另有 3 个候选未完成检查…`，`step begin` 15 次（把 14 个数据文件都解出探测）；新 `已检查 1 个候选，发现 1 个内藏压缩包；密码来自密码库`，`step begin` 1 次（只检查载体）。
  - 预算文案（15 个 mp4，maxEmbeddedProbes=2）：旧 `已检查 2 个候选，未发现内藏压缩包；另有 13 个候选未完成检查（超过单次检查上限 13）；…；其余 10 个候选未完成检查`；新 `已检查 2 个候选，未发现内藏压缩包；13 个候选未检查：受单次检查上限限制 13；未检查对象示例（共 13 个，仅列前 3 个）：clip03.mp4…、clip04.mp4…、clip05.mp4…`。
  - 超时文案（`SMARTZIP_PREVIEW_PROBE_TIMEOUT_MS=1`）：旧忽略并按成功处理 `已检查 1 个候选，未发现内藏压缩包`；新 `本次没有实际检查内藏候选；1 个候选未检查：解出超时 1；未检查对象：movie.mp4 64.0 MB（解出超时）`。
- VM `test-preview-layout.ps1`（新包）：5/5 PASS，见 `preview-layout.log`。
- `test-probe-policy.ps1` 单测覆盖：候选后缀过滤、SFX 门控、解出失败分类、分类计数/对象上限/截断/预算不重复/中英文文案、本地化模板存在、`PreviewCacheTrim` maxFiles/maxDays；见 `probe-policy-summary.log`。
- 缓存端到端验证（隔离 LOCALAPPDATA）：seed 261 个缓存后运行 4.15.50 `x` → 200 个，最旧删除、最新保留；见 `cache-trim-verify.txt`。

## 4. 部署校验（`F:\系统软件\SmartZip`）
见 `deploy-pre.txt`、`deploy-stop.log`、`deploy-run.log`、`deploy-verify.txt`、`deployed-info.json`：
- 部署前 graceful stop：owner 运行的 watcher PID 40592、预览宿主 PID 41024、设置窗口 PID 51572 均关闭，`AFTER remaining=0`。
- 备份：`F:\系统软件\SmartZip\backup_before_4.15.50_20261227_141148`（备份 ini SHA-256 `912BCB9A...` 与部署前一致）。
- 部署文件与发布包逐文件 SHA-256 一致（`SmartZip.exe` 2BB5F362...、`SmartZip.Settings.exe` F810E88A...、`Contextmenu.exe` B0AA4670...、文档一致）。
- 版本：`SmartZip.exe` FileVersion 4.15.50.0 / ProductVersion 4.15.50；`info` exit=0，version=4.15.50 build=165 buildTime=2026/12/27 14:30:00；Contextmenu 版本保持 3.5.0.0/4.15.0。
- 主人 `SmartZip.ini` 逐键核对：key count 129→129，无缺键/新增键，仅 `temp|version` 164→165；未改其他配置值。
- 现有 7-Zip/Assets/SmartZipShell 未改动；watcher 已按原运行状态恢复（PID 42380，alive=True，`mode=realtime realtime=2 polling=0`），`watch-state.txt`/`watch-records.txt` SHA-256 部署前后完全一致；部署后可见窗口 0、部署目录进程仅 1 个 watcher。
- PreviewCache 文件数部署前后 0→0（未在部署中读写预览缓存；清理后目录为空）。

## 5. 遗留/未覆盖
- 未访问主人真实加密 RAR5 包/真实密码，故未直接重放主人那次真实包；已用合成加密固实 7z/RAR5 与强制超时复现同类链路，旧包可复现噪音/文案问题，新包通过。
- `PreviewCache` 旧 2081 文件被已修复的 trim 自动裁到 200（见上披露），无法恢复旧缓存文件；后续预览按上限自动维护。
- 其他 `tools/test-*.ps1`/`selftest*`/`run-regression` 已全部接入 `tools/isolate-test-env.ps1` 统一隔离 LOCALAPPDATA/TEMP，并在清理后全部复测真实 PreviewCache 保持 0。

## 6. 主人拍板后的缓存清理与测试隔离（补充）
- 加密包“上次实际结果”维持现状（不缓存），未改该逻辑。
- 真实 PreviewCache 清理（只删 header 的 path= 指向测试临时根的缓存；未输出/保存真实路径）：清理时剩余 200 个文件，分类全部为 r1 测试路径（orca workspaces 26、user/windows Temp 174），待删 200、保留真实/非缓存 0、非缓存 0、不可读 0；删除 200、失败 0，清理后总数 0；证据 `cache-cleanup.txt`。说明：原 2081 个文件中约 1700+ 测试残留的大部分已在此前未隔离 test-embedded 运行触发已修复 PreviewCacheTrim 时自动裁掉（2081→200，已披露）；本次按主人批准删除剩余 200 个 test-path 缓存，未删任何真实路径缓存或非缓存文件。
- 测试隔离：新增 `tools/isolate-test-env.ps1`；51 个 `tools/test-*.ps1` + 2 个 `selftest*.ps1` + `run-regression.ps1` 共 54 个入口全部接入，统一隔离 LOCALAPPDATA/TEMP/TMP；62 个 tools/*.ps1 解析 0 错；`docs/testing-rules.md`、`docs/regression-test-plan.md` 增补测试不得写真实预览缓存。
- 隔离验证（`isolation-verify.txt`）：清理后真实 PreviewCache=0；quick 93 PASS、test-embedded scanFail=0 slices=20 e2e=57、test-detect 16 PASS、test-cli-agent 10 PASS、test-rar-fallback 7 PASS、VM preview-auto 25/25、preview-layout 5/5 复跑后真实 PreviewCache 仍为 0，未新增/污染。
- 最终重建并重新部署 4.15.50（build 165）：zip SHA-256 `82D5961DC23E955D7CE8BA619A5A1D1B0942149A04E414777E60A744E704CDA6`，`SmartZip.Settings.exe` F810E88A...（发布说明更新）；`SmartZip.exe` 保持 2BB5F362...；备份 backup_before_4.15.50_20261227_141148；owner ini 129 键不变（version 165，本次重部署 changed_keys 为空）；watcher 恢复 PID 42380 alive，watch-state/records 哈希不变；PreviewCache 0→0。
