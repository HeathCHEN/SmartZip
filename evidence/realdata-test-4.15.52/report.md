# SmartZip 4.15.52（build 167）回收站真实素材第二轮定向实测报告（匿名）

## 0. 结论先行

- **被测**：`F:\系统软件\SmartZip` 已部署版本 4.15.52 / build 167，`SmartZip.exe` SHA-256 `82E701FEF1C125C051901779B923878759A3E18B460CEAA4FEA38BA07EEB5894`，与 `Releases\SmartZip_4.15.52\SmartZip.exe` 一致；commit `4ba65ae`。
- **结果**：上轮 5 个产品问题（P1–P5）与 P6 测试删除模式均已修复并通过复测；`quick` 143/143、宿主缓存/密码库套件 26/26 + 24/24、VM 预览/密码库 UI 套件 10/10 + 10/10 全过。真实素材下发现 **1 个上轮 P3 修复残留（分卷仅主卷仍未报缺卷）+ 1 个分卷误归组新问题 + 1 个中断临时残留 + 2 个预览侧问题 + 3 个低严重度 CLI/缓存问题**（见 §5）。
- **覆盖**：A 清点/样本、B 检测/只读/错误与退出码、C 解压与边界、D 预览/密码库（VM）、E 下载监视（VM）、F 缓存/清理、G 路径/锁/跨盘/兼容；真实素材 50 项中抽测 20 个文件（含 4 个 0–1 万字节小 zip）+ 5 个目录；真实文件夹 34 文件/539,031,808B 往返哈希一致；真实 4GB 级包检测 0.1s 级、无密码失败 0.4s 级。
- **清理/保护**：未改源码/仓库文件/部署/提交；只在 `evidence/realdata-test-4.15.52/` 新增；回收站与真实缓存前后：**真实项 50→50（Δ0）、真实 PreviewCache 0→0（Δ0）**；回收站总项 131→103（测试残留 81→53，Δ-28，非本测试产生：本测试删除源全程 `SMARTZIP_TEST_PERMANENT_DELETE=1` 且 P6 单测回收站 131→131；疑似并发/他人清理残留）；VM 真实预览缓存 483→483（UI 套件 OBS）；测试后已清理 VM `C:\SmartZipTest` 并 `Stop-VM -Save`。注：测试期间另一会话并发修改了工作树 README/SmartZip.ahk/modules/ui/tools 等（mtime 17:46–17:49），并在之后重新启动了 VM；非本测试产生，本测试未触碰/回退这些改动。
- **版本与 4.15.53 决定（2026-12-27 追加）**：主人已决定下一版 4.15.53 预览只保留「预计解压结构」，移除「包内目录」和「上次实际结果」（含 r1/r2 结果缓存、结果解锁弹窗）。本轮全部实测与报告仍针对 **4.15.52（build 167，F: 哈希 82E701FE… 未变，部署尚未变成 4.15.53）**。本报告已按决定分层标注：仅属于被移除视图/结果缓存的问题标**【属将移除视图，可忽略】**；检测、解压、压缩、预计解压结构、下载监视、缓存清理等保留功能的问题继续有效。详见 §9。

## 1. 样本与环境

### 1.1 环境与匿名化
- 主机：Windows，无头 CLI；隔离 ws `E:\sz2-test\ws`（复制包内 exe + 7-zip）、合成 `SmartZip.ini`、`tools/isolate-test-env.ps1` 隔离 `LOCALAPPDATA`/`TEMP`/`TMP`；`SMARTZIP_TEST_PERMANENT_DELETE=1`。未弹主机 GUI、未启主机 watcher、未动 `F:\系统软件\SmartZip` 进程/配置、未读真实密码库/配置/真实缓存内容（仅计数）。
- VM：Hyper-V `SmartZipTest11`（Win11 26300，4 vCPU/8GB）；隔离 ws/`LOCALAPPDATA`；只用真实 SFX（308MB）与真实文件夹打包档（335MB，改名 `.zKiQp`）做真素材预览/监视；大 4.18GB MP4+ZIP64 样本传输过慢（约 3MB/s）已取消，未传入 VM。合成密码/密码库/夹具只用于 VM UI 与宿主单测，未使用主人密码。
- 证据与报告只含中性编号/元数据；真实名映射只在临时目录且已删除；`anonymization-check.txt` 扫描全部证据无真实名（CLEAN）。

### 1.2 回收站清点（本轮 vs 上轮）
- 本轮枚举 131 项 = 真实 50 项 + 测试残留 81 项（上轮 357 = 真实 46 + 残留 311；期间主人/他人清理了 226 项残留）。
- 真实 50 项 = 20 文件 + 30 目录；其中 4 个 0–1 万字节 zip 位于 `E:\` 根、删除时间 04:14–04:15，疑似测试/临时残留（按“原位置不在 workspace/Temp”仍计为真实但单列为存疑）；真实目录含 6 个空目录/仅空子目录、多份 1.4–5.3GB 目录、34 文件真实文件夹等。
- 真实 20 文件：4 个小 zip；SFX 308MB；RAR5 2.08GB/4.21GB×4（含 `.r32`）；改名/残留 ZIP 3.19/3.31/4.18GB 共 5 个；MP4+ZIP64 4.18GB；`.z01` 4.17GB×2；分卷主卷 4.18GB（原名带 `(01)` 后缀）。**上轮 PNG+尾部 ZIP 样本已被清走**，本轮无该形态真实包。

| 编号 | 大小(bytes) | 实际结构/魔数 | 本轮用途 |
| --- | ---: | --- | --- |
| S01–S04 | 164/164/178/220 | 微小 ZIP（S04 加密） | 真实小包解压/预览/监视/缓存/权限 |
| S05 | 323,135,316 | MZ + WinRAR SFX RAR5（内嵌偏移 483,840；34 文件/8 目录/539,031,808B，加密） | SFX detect/list、预览（中/英）、watcher 失败 |
| S06 | 2,185,242,414 | RAR5 原生（加密） | detect/x 无密码失败 |
| S07 | 3,193,051,726 | ZIP `.解压中` 残留（加密） | detect/list/x 失败 |
| S08 | 3,193,546,165 | ZIP `.zKiQp` 改名（加密） | detect/list/x 失败 |
| S15 | 4,185,202,802 | ZIP `.解压中` 残留（加密） | 改名/残留识别 |
| S14 | 4,184,692,154 | MP4 + 尾部 ZIP64（1 条目 4,173,332,480B，未加密内嵌） | P2/P5、x 默认/as-ext、中断残留 |
| S16/S12 | 4,186,219,756 / 4,173,332,480 | ZIP 分卷主卷（原名含 `(01)`）+ `.z01` | P3 分卷回归、缺卷/误归组 |
| S17/S18/S19/S20 | 4.21GB | RAR5（`.r32`/`.rar`，加密） | P4 detect 快路径、x 无密码失败 |
| S21 | 目录 34 文件/9 目录/539,031,808B | 真实多文件目录 | zip/7z 往返、布局、冲突、xhere、嵌套、VM 预览/watcher 素材 |
| S34/S42/S37/S28 | 目录（空/空子目录/157MB 含 zip/284MB） | 目录样本 | P1 目录 detect、x 目录错误 |
| trunc15m / trunc20m | 15MB / 20MB | S16/S18 截断副本 | 截断检测 |

## 2. 区域 A：检测/只读/错误与退出码（主机无头）

原始观测：`cases-areaA.txt`（含 `a-detect`、`a2` 与直接补充）。

| CASE | 结果 | 细节 |
| --- | --- | --- |
| info_41552_headless | PASS | version=4.15.52 build=167；隔离 ini 与 7-zip 路径正确；7z=26.05 ZS v1.5.7 R1 |
| detect_dir_structured (S34/S42/S21) | PASS（上轮 P1 已修） | 空目录/空子目录/真实目录均 code=1、返回 JSON：top=failed、item.status=failed、isDirectory=true、含 split/embedded 对象、error“仅支持检测文件路径（输入是文件夹）”；无 AHK 崩溃 |
| detect_rar5_fast_no_embedded (S06/S18/S17/S19) | PASS（上轮 P4 已修） | 原生/改名 RAR5 `embedded.found=false`；renamed/mismatch=true；detect 0.07–0.09s（上轮 43.7s） |
| detect_mp4zip64_fast (S14) | PASS | detect 0.10s；embedded ZIP offset=10,074,319 end=4,184,675,755 |
| list_mp4zip64 (S14) | PASS（上轮 P2 已修） | code=0、ok、readable=true、encrypted=false、files=1、bytes=4,173,332,480（上轮 list 失败） |
| detect_split_grouped_original (S16+S12 原名) | PASS（P3 部分修复） | 两卷同时传入：均 isVol=true、complete=true、kind=zip-split、expected=2；plan selected=2/groups=1/expected=1/blocked=0 |
| plan_split_aligned | PASS | aligned.zip+aligned.z01：groups=1 expected=1 blocked=0 kind=zip-split |
| split_pattern_variants | PASS | 名称 `(01)/(1)/(001)/(02)`+对应 `.z01` 均能归组 complete=true/plan 1 组；`f.zip+f.z01` 正常；`g(01).zip+g.z02` 报 expected=3/missing=1/plan blocked；仅 `.z01` 报缺第一卷 |
| detect_split_mainonly_missing_z01 | **FAIL（P3 残留）** | 仅主卷（真实原名 `name(01).zip` 或 aligned.zip）时：detect 仍 kind=single/isVol=false/complete=null/missing=0；plan expected=1/blocked=0/kind=single；list code=0 正常列出 1 条目；x 进入密码/解压而不是“缺 `.z01` 立即停止”。详见 §5 P1 |
| split_pattern_overgroup | **FAIL（新）** | 合法单包 `h(01).zip`（164B 完整 zip）+ 无关 `h.z01`（文本）或 `k(01).zip` + 另一合法单包 `k.z01`：detect 均判 isVolume=true、complete=true、kind=zip-split、errors=0；plan groups=1 expected=1；x 仍能解出 h(01) 内容。详见 §5 P2 |
| detect_renamed_zip_residual (S07/S08/S15) | PASS | 均 ZIP、renamed/mismatch=true、embedded=false、0.08–0.09s；list 可读（S07 431 文件/29 目录/3,505,723,690B enc=true；S08/S15 1 条目 4.18GB enc=true） |
| detect_sfx (S05) | PASS | RAR5、sfx=true、embedded offset=483,840 end=323,135,316；list 34 文件/8 目录/539,031,808B enc=true；0.13s |
| detect_truncated_zip | PASS | trunc15m：code=1、partial、embedded failure=damaged、errN=1；list partial/incomplete |
| detect_truncated_rar5 | PASS（受限） | trunc20m：RAR5、embedded=false、status=ok；--verify 因加密返回 partial/无密码（未猜密码） |
| detect_nonarchive | PASS | 合成 plain.txt/伪 zip：isArchive=false、fakeExt 正确、embedded no-candidate |
| detect_optional_objects | PASS | tiny real zip 上 `--verify/--encoding/--deep/--precheck` 均 checked=true；verify ok |
| detect_mixed_file_and_dir | PASS | 文件+目录混合：code=1、top=partial、ok+failed；JSON 正常 |
| json_shape_and_stdout | PASS | detect/list/plan JSON 可解析、无 BOM、同时输出 stdout；字段完整 |
| error_exit_codes | PASS（文案见 §5 P7） | detect 不存在/坏选项/`--result` 已存在或相对路径均 code=2 有 stderr；info 多余参数 code=2；x 输出目录不存在/是文件 code=2；x 选项在路径后 code=2 有“选项应写在文件路径之前”；x 目录入参 code=1 status=failed（error 文案“命令行参数错误”） |
| noargs_silent | **FAIL（低）** | `detect`/`plan`/`list`/`x` 无任何位置参数：code=2，但 stdout 与 stderr 长度均为 0（无错误提示）。详见 §5 P6 |
| names_chinese_space_long_special | PASS | 中文目录+空格 `中文 空格(1).zip`、`a b(1)#%&!.zip`、192 字符文件名、233 字符深路径：detect/list/x 全部 code=0/ok；中文输出目录 x 成功 |
| xhere real folder | PASS | xhere 解出 34 文件/539,031,808B，子树哈希与原目录一致，源保留 |

## 3. 区域 B：解压/布局/嵌套/边界（主机无头）

原始观测：`cases-areaB.txt`。

| CASE | 结果 | 细节 |
| --- | --- | --- |
| extract_mp4zip_default & as_ext | PASS（上轮 P5 已修） | S14 默认 6.17s / `--as-ext=zip` 7.94s，均 ok、outputs=1、1 文件 4,173,332,480B；上轮默认 48.9s、as-ext 失败 |
| extract_encrypted_clean_fail | PASS | S06/S18/S17/S07/S08/S15/S05 无密码 x：0.38–0.44s failed、outputs=0、source kept、临时残留 delta=0；错误文案为加密/无密码 |
| extract_directory_clean_fail | PASS（文案 P7） | x 目录 + --result：code=1、failed、outputs=0；错误“解压失败（命令行参数错误）” |
| extract_real_folder_zip_roundtrip | PASS | S21 真实文件夹 → zip：12.76s、峰值 23.9MB、zip 351,318,307B；解压 2.63s、峰值 25.1MB、34 文件/539,031,808B、全树哈希一致 |
| conflict_and_layouts | PASS | 同目录二次解压生成 `rt_1`；`direct`（34/539,031,808 hash match）、`archive-file-name`（hash match）、`--folder-name=customname`（hash match）、`xhere`（hash match） |
| 7z_zstd_roundtrip | PASS | a 7z zstd 0.81s；x 1.18s；全树哈希一致 |
| nested_off_and_all | PASS | outer.zip(inner.zip+note) `--nested=off` 仅解外层（inner.zip 保留）；`--nested=all` 展开 inner.zip，最终 35 文件/539,031,820B（34 真实文件+note）且无 `.解压中` 残留 |
| synthetic_split_full | PASS | 7z 生成 3 卷 `vol.zip.001/.002/.003`：detect numeric complete=true expected=3；plan groups=1 expected=1 blocked=0；x ok 且 data.bin 哈希一致 |
| synthetic_split_missing | PASS | 缺中间卷：detect partial expected=3 present=2 missing=1；plan expected=0 blocked=1 missing=1；x code=1 status=failed err“分卷不齐全，停止解压…”，outputs=0，结果 JSON 存在；仅 `.002` 同样 failed/找不到第一卷/outputs=0 |
| zip64_over4g_create | PASS | 合成 4.3GB 零文件 → zip 4.8MB（4.75s）；detect 0.11s ZIP、embedded=false；list 1 条目 bytes=4,300,000,000；x 3.28s 还原 4,300,000,000B 精确一致 |
| readonly_source | PASS | 只读属性源 zip：x ok、outputs=1、源保留 |
| locked_source | PASS（文案 P7） | 独占锁定源：0.3s failed、outputs=0、无崩溃；错误误报“无法读取压缩包（不是压缩包、格式不支持或文件已损坏）” |
| nonwritable_output | PASS（文案 P7） | ACL 拒绝写目标目录：code=1 failed outputs=0；错误“程序异常：(5) 拒绝访问。” |
| long_output_path | PASS | 输出目录路径 217 字符：x ok、outputs=1 |
| interrupt_x | PASS（残留见 §5 P3） | 抽取 S14 途中 1.5s 杀进程：无输出产物、无 result JSON、源保留；但隔离 TEMP 留下 `SmartZip-<id>` 目录（2 项、3,499,098,112B） |
| P6_test_permanent_delete | PASS（上轮 P6 已修） | `SMARTZIP_TEST_PERMANENT_DELETE=1` + `--source=delete` 合成包：status=ok、源被永久删除（srcExists=False）、回收站 131→131 Δ0 |

## 4. 区域 C/D/F/G：预览、监视、缓存与兼容

观测：`cases-VM.txt`、`cases-extras.txt`、`host-*.log`、`vm-ui-*.log`。

### 4.1 预览（VM，真实样本 + 合成密码库 UI 套件）
- 真实 SFX S05（加密）：中文预览 1.10s 出窗、5.4s 出首树、树项 2、按钮 21/启用 15、峰值 84.6MB、关闭正常；默认视图「预计解压结构」；提示含实时计算说明；提示加密/密码；视图下拉含「预计解压结构/包内目录/上次实际结果」；隔离预览缓存 2 文件、tmp=0。
- 真实文件夹归档 R1（335MB，改名 `.zKiQp`）：0.45s 出窗、4.62s 出首树、树项 3、按钮 22/启用 16、峰值 80.9MB；默认预计结构、实时提示；视图 3 项；早关闭（250ms）无残留进程、tmp=0。
- **英文预览混语**：S05 英文界面出现 `"No password available in the library (locked, empty, or unreadable), 请手动输入或取消。"`（仅 UI 未译片段；归档内容名不纳入统计）。合成 UI 套件的英文用例 CJK=0，未覆盖该密码库无可用密码分支。
- **关闭后进程残留**：S05 中/英与 R1 关闭窗口后 1s/2s/4s 轮询仍见 SmartZip.exe + SmartZip.Settings.exe 共 2 个（R1 在 1.8s 时 2–3 个），>7s 仍在，脚本手动结束；早关闭（未加载完成）残留 0。未确认是否更长空闲超时会退出。
- 合成 UI 套件（VM）：`test-preview-cache-fixes-ui.ps1` **10/10 PASS**（其中换包重置视图/按钮、包内目录预览内层、取消 r2 解锁、轮换旧 r2、保护关 r2、watcher 结果缓存命中上次实际结果、多卷结果/包内目录缓存失效等用例**【属将移除视图，可忽略】**；英文预览/探测 CJK=0、树缓存上限变化失效且部分树不缓存、真实预览缓存 483→483 仍与保留功能/缓存清理相关）；`test-result-cache-vault-ui.ps1` **10/10 PASS**（全部围绕 r2 加密结果缓存/解锁/上次实际结果/清理 r2，**【属将移除视图，可忽略】**；其中“清理后实时结构提示/无明文树缓存/真实预览缓存未触碰”思路可保留参考）。
- 宿主 `test-preview-cache-fixes.ps1` **26/26 PASS**、`test-result-cache-vault.ps1` **24/24 PASS**（含真实缓存 0→0）。其中分卷指纹/r2 轮换/结果缓存/“.解压中”缓存键等结果缓存相关用例**【属将移除视图，可忽略】**；缓存上限 0/裁剪/清理 `.tmp.<pid>`/树缓存策略/真实缓存未触碰仍属保留的缓存清理范围。

### 4.2 下载监视（VM 隔离）
- 真实样本：S05.exe（真实 SFX 加密）state=failed/record failed、reason=encrypted_no_password、源保留、无产物；S04.zip（真实加密小 zip）同样干净失败；S01/S02/S03（真实小 zip）state=done、源保留（delSource=0）、产物存在。
- 合成：ok.zip、outer.zip、inner.zip、split.zip.001 均 done；无 `.解压中` 残留（inProgressLeft=0）；隔离 watch 复制目录有 10 文件/1,580,303B；watcher 状态 10 项、记录 9 条；预览结果缓存命中：watch 解压后的 S01.zip 打开预览默认「上次实际结果」（3.39s 出窗）**【此缓存命中项属将移除的『上次实际结果』视图，可忽略；watcher 本身解压/记录/复制/无残留仍为保留功能】**。
- 限度：outer 嵌套是否在监视内展开未单独断言（inner.zip 同时作为独立夹具存在）；通知 toast 未验证（通知关闭）。

### 4.3 缓存/清理与跨盘/锁（宿主）
- maxFiles=2：连续解压 3 个真实小 zip → 缓存保留 2（裁剪生效）；maxFiles=0：不再按数量裁剪（3 个不同路径缓存保留）；路径变化（复制到 C: 盘后解压）→ 新缓存键，缓存数 +1（不共用旧键）。
- tmp 残留：人为放 `preview_deadbeef.cache.tmp.99999` 后跑一个失败加密 zip，tmp 仍在；下一次成功 x/trim 后 tmp 清零（清理不是每次立即发生，见 §5 P8）。
- 真实主机 PreviewCache 全程 0→0；VM 真实 PreviewCache 483→483。
- 只读源、锁定源、不可写输出、长/中文/空格/特殊路径结果见 §3。

### 4.4 测试体系自检
- 同包 `tools\run-regression.ps1 -Profile quick`：6 suites（pipeline-unit 9、settings-contract 31、pipeline-matrix 42、probe-policy 11、result-cache-vault 24、preview-cache-fixes 26），**PASS=143 / FAIL=0 / SKIP=0**。

## 5. 问题清单（按严重度）

### P1（中）上轮 P3 修复残留：仅主卷缺 `.z01` 仍不报缺卷、不阻塞、不立即停
- 用例：真实分卷主卷（原名带 `(01)` 后缀，或对齐改名 aligned.zip）单独传入（`.z01` 不在同目录）。
- 期望（4.15.49 修复说明）：detect 返回 `kind=zip-split` + `missing` 缺 `.z01`；plan 计入 `blockedGroups`/`expectedTasks=0`；x 立即停止且无产物。
- 实际：detect `kind=single`、`isVol=false`、`complete=null`、`missing=0`；plan `expectedTasks=1`/`blockedGroups=0`/`kind=single`；list 正常列出 1 条目；x 未报缺卷，走到密码/解压失败（“压缩包已加密/密码库中没有可用密码”）。
- 对照：两卷同时传入（原名或对齐名）分组/plan 正常；仅 `.z01` 传入能报缺第一卷。说明缺卷检测只覆盖“仅后续卷/或同目录有卷”场景，主卷单独时未推断。
- 影响：用户只拿到主卷（或 `.z01` 丢失/未下载）时，detect/plan/list 全部显示正常，自动化会按单任务启动，不能提前提示缺卷；加密情况下错误还指向密码，误导排查。
- 证据：`cases-areaA.txt`（`DET-SPLIT|orig-mainonly`、`PLAN-SPLIT|orig-mainonly`、`CASE|p3_plan_mainonly_missing_original_*|FAIL`、`detect_split_mainonly_reports_missing`/`LIST-MAINONLY`、`X|orig-mainonly-x`、`split_pattern e(01).zip`）。复现：拷贝真实 S14/S16 分卷主卷单文件到空目录 → `detect`/`plan`/`list`/`x`。

### P2（中）分卷误归组：完整单包 `name(01).zip` + 无关 `name.z01` 被判为完整分卷组
- 用例（合成，无需真实数据）：完整有效 zip 命名 `h(01).zip` + 同目录无关文本 `h.z01`；以及 `k(01).zip`（合法单包）+ `k.z01`（另一合法单包）。
- 期望：`h`/`k` 是完整单包（kind=single），不因存在同名 `.z01` 就变成分卷组；至少应校验 `.z01` 的分卷头/与主卷的匹配关系。
- 实际：detect 对两个文件均返回 `isVolume=true`、`complete=true`、`kind=zip-split`、`errors=0`；plan `groups=1/expectedTasks=1/blockedGroups=0`；list 读取 main 显示 1 文件；x 对 `h(01).zip` 仍解出 1 文件/14B（未报错）。
- 影响：P3 名称容错只按文件名匹配、未验证 `.z01` 内容；真实环境里下载目录/备份目录常有同名残留 `.z01`，会把普通 `(01)` 单包误报为完整分卷（误导计划/状态）；若 `.z01` 是旧版/损坏卷，后续行为不可预期。
- 证据：`cases-areaA.txt`（`OVERGROUP`、`OVERGROUP2`、`LIST-OVER2`、`X-OVERGROUP`、`CASE|split_pattern_overgroup|FAIL`）。复现：复制同一小 zip 为 `h(01).zip`，写文本 `h.z01` → `detect`/`plan` 两个文件。

### P3（中）强制中断解压遗留多 GB 临时目录且后续不清理
- 用例：解压 S14（4.18GB MP4+ZIP64）约 1.5s 后杀进程（对应取消/崩溃/关机）。
- 现象：输出目录空、无 result JSON、源保留；但隔离 `TEMP` 留下 `SmartZip-<id>` 目录，含 2 项（1 子目录）共 **3,499,098,112B（约 3.5GB）**；后续多次 x（大包/小包）`tempDelta=0`，该目录一直保留；只有人工清理才释放。
- 影响：中断/强杀/崩溃会遗留数 GB 临时占用，重复发生可耗尽磁盘；启动/下次运行未发现清理陈旧 `SmartZip-*` 临时目录。
- 证据：`cases-areaB.txt`（`INTERRUPT`、`INTERRUPT-TEMP-RESIDUE`；隔离 TEMP 实际统计）。复现：对 S14 x 中途 kill，检查隔离 TEMP。

### P4（低-中）英文预览混入未翻译中文（密码库无可用密码提示）
> **4.15.53 范围标注**：该提示出现在加密 SFX 预览的“压缩包/密码库”阶段（无 r2 结果缓存、非上次实际结果解锁弹窗）；若 4.15.53 只保留「预计解压结构」但仍对加密包显示此密码库提示，则仍需修；若该提示随被移除的解锁/结果流程一并删除，则可忽略（请在 4.15.53 上确认此分支是否仍存在）。
- 用例：VM `language=en`，打开真实加密 SFX S05 预览（无可用密码库/未解锁）。
- 现象：界面英文中夹 `"请手动输入或取消。"`：完整为 `No password available in the library (locked, empty, or unreadable), 请手动输入或取消。`；其余英文正常（Preview before extraction / Preview / Directory view / Extract selected / Enter password 等）；按钮/视图正常。合成 UI 套件英文场景 CJK=0，未覆盖此分支。
- 期望：英文界面该提示整句英文（或拆分词条全部翻译）。
- 证据：`cases-VM.txt`（`CASE|preview_english_untranslated_string|FAIL`）。复现：VM 隔离 `language=en`，`SmartZip.exe preview <加密包>` 触发无密码提示。

### P5（低-中）预览窗口关闭后宿主进程残留（≥7s 未退出）
> **4.15.53 范围标注**：属于将保留的「预计解压结构」预览主窗口行为（S05 与 R1 在默认预计解压结构下均观察到；早关闭 0 残留），**保留有效**。
- 用例：VM 预览真实 S05（加密）中/英、R1（真实文件夹归档），用 UIA `WindowPattern.Close()` 关闭窗口。
- 现象：窗口消失后 SmartZip.exe 与 SmartZip.Settings.exe 2 个进程在 1s/2s/4s 采样仍在（R1 在 1.8s 时 2–3 个），>7s 仍在，需手动结束；提前关闭（250ms，未加载完成）残留 0。未确认是否更长时间空闲后自动退出。
- 影响：若不会自动退出，反复预览会遗留宿主进程/内存（80–85MB/次）；若为宿主复用/超时设计，建议在文档/测试中明确并在退出时回收。
- 证据：`cases-VM.txt`（`CASE|preview_close_process_lingering|FAIL`）。复现：VM 打开预览加密 SFX 或真实归档，关闭后轮询 `Get-Process SmartZip,SmartZip.Settings`。

### P6（低）缺少输入参数时静默退出 2，无任何错误信息
- 用例：`SmartZip.exe detect` / `plan` / `list` / `x`（无位置参数）/ `x --notify=off`。
- 现象：exit code=2；stdout 与 stderr 均为空（0 字节）；自动化/用户无法从输出判断原因。其他参数错误（不存在路径、坏选项、`--result` 非法）均有清晰 stderr。
- 期望：至少 stderr/usage 提示“缺少输入路径”。
- 证据：`cases-areaA.txt`（`ERR|detect-noargs`、`plan-noargs`、`list-noargs`、`x-noinput`）、`cases-extras.txt`（`NOARGS|detect/list|stderrLen=0`）。

### P7（低）错误文案/归类不准确（3 处）
1. 锁定/被占用源文件：x 0.3s failed 无产物（行为正确），但错误写成“无法读取压缩包（不是压缩包、格式不支持或文件已损坏）”，应为共享冲突/无法读取输入。
2. 输入是目录：`x --result` 返回 failed，error 写“解压失败（命令行参数错误）”，应为“输入是文件夹/不支持”。
3. 输出目录不可写（ACL）：failed 行为正确，但 error 为原始“程序异常：(5) 拒绝访问。”；建议统一友好提示。
- 证据：`cases-areaB.txt`（`LOCKED`、`DENY-OUT`、`X-DIR`）。

### P8（低/观察）缓存 `.tmp.<pid>` 残留清理滞后
- 用例：在隔离 PreviewCache 放入 `preview_deadbeef.cache.tmp.99999`，随后运行一次失败的加密 zip x；tmp 仍在；紧接着成功 x/trim 后 tmp=0（`CACHE-X|unl-S01|tmp=0`）。
- 期望：清理/裁剪至少在每次程序启动或退出时执行；失败命令不触发裁剪可接受，但建议启动即清理陈旧 tmp。
- 证据：`cases-extras.txt`（`TMP-RESIDUAL`、`CACHE-X|c4`、`unl-S01`）。

### P9（流程）回收站测试残留仍存在；过滤规则需覆盖根目录测试残留
- 本轮 131 项：真实 50 + 残留 81（workspace/Temp 来源）；另有 4 个 0–1 万字节 zip 原位置在 `E:\` 根、删除时间 04:14–04:15，按当前过滤算作“真实”但更像测试/临时残留。
- 测试期间回收站总数 131→103（残留 81→53，-28）：本测试未删真实项、未清回收站、P6 单测 131→131；疑似并发/他人清理。真实项 50→50、真实缓存 0→0。
- 建议：回归/真实测试删源继续强制 `SMARTZIP_TEST_PERMANENT_DELETE=1`；清理脚本只按“测试自身记录路径”清理历史残留；测试临时目录不要放 `E:\`/`C:\` 根后删进回收站；真实素材统计把 0–1KB 且位于盘符根、删除时间聚集的 zip 标为存疑而非真实素材。

### 非缺陷/已修复（对照上轮）
- 上轮 P1/P2/P4/P5 与 P3 双卷归组、P6 测试删除模式全部复测通过（见 §2–§3）。
- 真实文件夹 zip/7z 往返、布局/冲突/xhere/嵌套/合成分卷/4GB+ zip64 创建、只读/长路径/中文路径均通过。
- 上轮报告中“S02.exe 为普通非压缩负例”不再适用：本轮 S05 确认为 WinRAR SFX；上轮 PNG+尾部 ZIP 真实样本已被清走，本轮无此形态真实样本（合成 UI 套件仍覆盖相关预览/缓存）。

## 6. 覆盖与缺口
- 已覆盖：真实样本分类/检测/list/plan/verify/--as-ext/错误退出码/中文长路径；加密无密码失败；真实文件夹打包往返与布局；真实/合成分卷；嵌套；冲突；只读/锁定/不可写/中断；4GB+ zip64 创建与解压；预览真实 SFX/真实文件夹归档 + 合成密码库 UI 全流程；VM watcher 真实失败/成功/复制/缓存命中；缓存裁剪/0 不限/跨盘键/tmp 清理；宿主 quick 与缓存/密码库套件。
- 缺口/未做：
  - 真实大包（3–4GB）VM 预览/监视未做（S14 传输 ~3MB/s 太慢取消；改用 308MB SFX 与 335MB 真实文件夹归档；大包预览/监视由合成 UI 套件与宿主真实 CLI 覆盖）；
  - 真实加密包成功解压/密码命中未做（按铁律不猜密码；合成套件覆盖）；
  - 真实分卷成功解压（真实卷加密）未做；合成 numeric 分卷成功/缺卷覆盖；真实 `(01)` 分卷双卷仅 detect/plan/list 验证；
  - 取消/中断只有 kill 模拟，未测 GUI 取消；`partSkip` 仅按默认验证（仅 `.z01`/仅 `.002` 被阻塞/报缺第一卷）；
  - 真实预览关闭残留是否无限期未确认（仅观测 >7s）；
  - 通知 toast（VM 通知关闭，仅状态/记录/复制/缓存）；
  - 跨盘移动在预览层缓存命中的独立验证未做（宿主验证了路径变化生成新缓存键 + 合成 UI 套件覆盖多卷/换包/清缓存失效）。

## 7. 清理与前后计数证明
- 宿主：未改仓库已跟踪文件、未部署、未提交；本测试只新增 `evidence/realdata-test-4.15.52/`。测试期间另一并发会话修改了工作树（`README.md`、`SmartZip.ahk`、`docs/*`、`modules/PreviewCache.ahk`、`src/SmartZip/*`、`ui/*`、`tools/*` 等，mtime 17:46–17:49，另有 tools 下两个旧测试文件被删除/重构），非本测试操作；本测试未写入、未回退这些文件。既有未跟踪 `setup.inf`/`setup.rpt` 同样未动。
- 回收站（Shell COM 只读计数）：before 总 131 / 真实 50 / 残留 81；after 总 103 / 真实 50 / 残留 53；真实项 Δ0，真实 PreviewCache 0→0（`snapshot-before.json`、`snapshot-after.json`）。总项 -28 为外部/并发清理测试残留，非本测试操作（本测试无删真实源；P6 专项 131→131 Δ0）。
- VM：真实预览缓存 483→483；结束时清理 `C:\SmartZipTest` 测试副本/工作区/隔离缓存，`Stop-VM -Save`；未在 VM 保留真实文件名证据/截图到主机。
- 临时目录 `E:\sz2-test` 测试副本/映射/原始结果已删除。

## 8. 证据文件（本目录，全部匿名）
- `report.md`（本报告）
- `cases-areaA.txt`（检测/只读/错误/命名/P3/P2 观测）
- `cases-areaB.txt`（解压/往返/布局/嵌套/边界/中断/P6）
- `cases-extras.txt`（缓存/跨盘/无参数/套件摘要/quick 摘要）
- `cases-VM.txt`（预览/监视/UI 套件匿名观测）
- `vm-ui-preview-cache-fixes.log`、`vm-ui-result-cache-vault.log`（VM 合成 UI 套件 CASE 日志，合成夹具）
- `host-preview-cache-fixes.log`、`host-result-cache-vault.log`（宿主定向套件日志）
- `quick-regression-rerun.json`
- `snapshot-before.json`、`snapshot-after.json`
- `anonymization-check.txt`（证据真实名扫描结果）

## 9. 与 4.15.53 移除视图决定的对应（2026-12-27 追加）

- 测试版本：本轮仍为 **4.15.52 / build 167**（F: `SmartZip.exe` SHA-256 `82E701FE…`，核对时部署未变为 4.15.53）；未在 4.15.53 上重跑。
- **属将移除视图，可忽略（仅属于「包内目录」「上次实际结果」/r1/r2 结果缓存/结果解锁弹窗）**：
  - `test-result-cache-vault-ui.ps1` 10 项全部（r2 落盘/解锁/取消/自动解密/轮换/保护关/清理 r2/上次实际结果/无明文结果树缓存中与 r2 相关部分）；
  - `test-preview-cache-fixes-ui.ps1` 中：换包后回落/结果视图按钮、包内目录预览内层、取消 r2 解锁、轮换旧 r2、保护关 r2、watcher 结果缓存命中默认上次实际结果、多卷结果/包内目录缓存失效；
  - 宿主 `test-result-cache-vault.ps1` 24 项、`test-preview-cache-fixes.ps1` 中分卷结果指纹/r2 轮换/结果缓存/`.解压中`结果缓存键等结果缓存用例；
  - VM watcher 的“预览命中上次实际结果（3.39s）”项；
  - 预览视图下拉中的「包内目录」「上次实际结果」选项与视图切换用例。
- **保留有效（会保留的功能）**：
  - 产品问题：P1 仅主卷缺 `.z01`（detect/plan/list/x）、P2 分卷误归组（`(01).zip`+无关 `.z01`）、P3 中断遗留 3.5GB TEMP、P5 预览关闭宿主进程残留（预计解压结构下）、P6 无参数静默 exit 2、P7 错误文案不准、P8 缓存 `.tmp` 清理滞后；P4 英文密码库提示需在 4.15.53 确认是否仍显示（仍显示则保留有效，若随解锁/结果流程删除则忽略）。
  - 通过项：检测/list/plan/verify/--as-ext、目录 detect、RAR5 快路径、MP4+ZIP64 list/x、分卷双卷归组与缺卷（合成）、真实文件夹 zip/7z 往返与全部布局/冲突/xhere、嵌套、合成分卷、4GB+ zip64 创建/解压、中文/空格/长路径、只读/锁定/不可写/中断行为、加密无密码干净失败、预计解压结构真实预览打开/关闭/早关闭/无 tmp 残留、下载监视真实/合成成功率/失败记录/源保留/无 `.解压中`/复制/状态记录、缓存上限 0/裁剪/清 tmp/清理缓存/树缓存上限失效、真实缓存未触碰、quick 143/143。
- 建议 4.15.53 落地后复测范围：P1/P2/P3/P5/P6/P7/P8 修复项 + 预计解压结构（真实加密/真实文件夹归档/中文英文/关闭进程）+ 下载监视 + 缓存清理；被移除视图相关套件应同步下线/改写成新契约，不再作为门禁。
