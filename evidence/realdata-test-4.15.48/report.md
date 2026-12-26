# SmartZip 4.15.48（build 163）真实回收站素材定向测试报告（匿名）

- 日期：2026-12-27
- 被测包：`Releases\SmartZip_4.15.48`（`SmartZip.exe` SHA-256 `674AD0DC927ADDEF0464F44F46BA5C6091C4CE436B27C5D593409188C7602E2B`，与 `build\SmartZip.exe` 一致）
- 主机：Windows（无头 CLI，隔离工作区 `E:\sz-realdata-test\ws` + 合成 `SmartZip.ini` + 临时 `LOCALAPPDATA`；未动 `F:\系统软件\SmartZip`，未弹 GUI，未启动主机 watcher，未改源码/仓库文件）
- VM：Hyper-V `SmartZipTest11`（Win11 26300，4 vCPU / 8GB，隔离 ini + 临时 LOCALAPPDATA；用完清理并 `Stop-VM -Save`）
- 素材：Windows 回收站真实项 46 项（18 文件 + 28 目录），另有 311 项临时/工作区测试残留（未当作真实素材，见区域 E）
- 匿名化：本报告与证据只使用中性编号与元数据；**不含真实标题、原文件名、包内清单、内容、截图**。真实名到编号的映射与副本都留在临时目录，测试后已删除；VM 截图只留在 VM 本地 `C:\SmartZipTest\out\preview-S02.png`，未复制到主机/证据。

## 1. 样本匿名清单（被测代表样本）

| 编号 | 大小 (bytes) | 实际结构/魔数 | 文件处理状态（detect/list） | 测试用途 |
| --- | ---: | --- | --- | --- |
| S01 | 747 | Windows 快捷方式（.lnk） | 非压缩包，未发现内嵌 | 非压缩包负例 |
| S02 | 323,135,316 | MZ + WinRAR SFX，RAR5 归档偏移 483,840 到文件尾 | isArchive=true, sfx=true, format=RAR5；list 可读 34 文件/8 目录/539,031,808B，encrypted=true | SFX 识别、list、x 失败、预览、watcher |
| S04 | 3,138,768,116 | PNG 头 + 尾部 ZIP（实际为 PNG+ZIP 复合，EOCD/ZIP64 在文件尾） | detect: isArchive=true, format=ZIP, embedded ZIP 偏移 321,904 end=3,138,768,116；list 可读 1 条目 3,137,959,921B encrypted=true | 改错后缀/复合负例 |
| S05 | 3,193,051,726 | ZIP（后缀为 `.解压中` 残留） | detect: ZIP, renamed/mismatch=true, embedded=false；list 460 条目（431 文件/29 目录/3,505,723,690B）encrypted=true | 残留 `.解压中` 处理 |
| S06 | 3,193,546,165 | ZIP（后缀 `.zKiQp` 改名） | detect: ZIP, renamed/mismatch=true；list 1 条目 3,193,051,726B encrypted=true | 改名 ZIP 识别/解压 |
| S08 | 3,311,268,193 | ZIP（后缀 `.解压中` 残留） | detect: ZIP, renamed/mismatch=true | 残留 `.解压中` 识别 |
| S10 | 4,173,332,480 | ZIP 分卷 `.z01` | 独立 detect: zip-split 不齐全，expected 2 present 1 missing 1；与对齐命名主卷同目录时 complete=true | 分卷 |
| S12 | 4,184,692,154 | MP4 头 + 尾部 ZIP64（EOCD64 entries=1, cdSize=75, cdOffset=4,174,601,062） | detect: isArchive=true, format=ZIP, embedded ZIP 偏移 10,074,319 end=4,184,675,755；list 失败；x 默认成功 | 伪后缀/复合、zip64 |
| S14 | 4,186,219,756 | ZIP 分卷主卷（后缀 .zip，原名带浏览器 `(01)` 后缀） | 原名：detect 为 single；与对齐命名 .z01 同目录时 zip-split complete=true（2 卷）；list 1 条目 4,185,772,652B encrypted=true | 分卷 |
| S15 | 4,212,299,694 | RAR5（原生） | detect: RAR5, embedded RAR5 偏移 0（见问题 D4）；list 报已加密需密码 | RAR5、4GB+ |
| S17 | 4,212,299,694 | RAR5（与 S15 同字节，后缀 `.r32`） | detect: RAR5, renamed/mismatch=true, splitVol=false；list 报已加密 | 改错后缀 RAR5 |
| S18 | 4,212,299,934 | RAR5（另一份 `.r32`，比 S15 大 240B） | detect: RAR5, renamed/mismatch=true | 改错后缀 RAR5 |
| S21 | 0（目录） | 0 文件空目录 | detect 目录直接内部报错（见 D1） | 空目录 |
| S23 | 目录：34 文件/9 目录/539,031,808B | 普通多文件目录 | 作为真实文件夹往返压缩/解压素材；detect 目录内部报错（D1） | 真实文件夹往返、布局/冲突 |
| S26 | 目录：1 文件 157.4MB（含 1 个 zip） | 共 1 个压缩包文件 | 目录 detect 报错（D1）；未解包 | 目录样本 |
| S38 | 目录：1,064 文件/25 目录/1,360.3MB | 多文件目录（含压缩包、exe） | 目录 detect 报错（D1）；未解包 | 目录样本 |
| trunc15m.zip | 15,728,640 | S14 前 15MB 截断 | detect: partial，embedded failure=damaged，errN=1；list partial/incomplete | 截断损坏 |
| trunc20m.rar | 20,971,520 | S15 前 20MB 截断 | detect 无 verify: status=ok/isArchive RAR5；--verify 因加密无密码失败（未报截断） | 截断损坏 |

未逐一展开的其余真实项：多为 1–5GB 目录（含空目录 5 个、仅含空子目录 1 个）、少量大文件；按“抓大放小”只做了代表样本。

## 2. 区域 A：检测/预检/只读命令（主机无头）

原始观测：`cases-areaA.txt`、`cases-areaA-extra.txt`。

| CASE | 结果 | 细节 |
| --- | --- | --- |
| info_version_headless | PASS | 4.15.48 / build 163；隔离 ini/7-zip 路径正确；7z=26.05 ZS v1.5.7 R1；自动进入无头模式 |
| detect_rar5_renamed_r32 | PASS | S17/S18 按内容识别 RAR5（renamed/mismatch=true），split.isVolume=false（未误当分卷成员），kind=single |
| detect_rar5_native_no_embedded | FAIL | S15/S17/S18（及 trunc20m）原生 RAR5 均报 embedded.found=true、format=RAR5、offset=0，reason 写“发现内嵌/隐藏压缩包 RAR5（偏移 0，结束位置未确认）”；与文档“干净原生包 found=false”不符（D4） |
| detect_png_zip_polyglot | PASS（备注） | S04 实际是 PNG+尾部 ZIP64（不是纯 PNG）：isArchive=true、format=ZIP、embedded ZIP 偏移 321,904 end=文件尾；未按 .jpg 当纯图忽略，也未卡死 |
| detect_mp4_zip64_polyglot | PASS（备注） | S12 实际是 MP4+尾部 ZIP64：detect 正确报 embedded ZIP 偏移 10,074,319 end=4,184,675,755；不是纯坏 zip |
| detect_renamed_zip_and_residual | PASS | S06 `.zKiQp`、S05/S08 `.解压中` 均按内容识别 ZIP、renamed/mismatch=true、embedded=false；不因后缀误判 |
| detect_truncated_zip | PASS | trunc15m.zip：code=1、status=partial、embedded failure=damaged、errN=1；list partial/incomplete |
| detect_truncated_rar5 | PASS（受限） | trunc20m.rar：detect 无 --verify 仍 status=ok/RAR5；--verify 因真实包加密返回 partial/“已加密，密码库中没有可用密码”；未尝试密码，截断检测需合成明文 RAR5 补测 |
| detect_lnk_nonarchive | PASS | S01：isArchive=false、format=''、status=ok、embedded no-candidate |
| detect_sfx_exe | PASS（备注） | S02 不是普通非压缩 exe，而是 WinRAR SFX：isArchive=true、sfx=true、format=RAR5、embedded offset=483,840 end=323,135,316；文档行为一致 |
| detect_directory | FAIL | `detect --verify=off <目录>` 对空目录 S21 与真实目录 S23 均退出 1、无 stdout/无 JSON，stderr 为 `SmartZip: This value of type "Integer" has no property named "isVolume".`（D1） |
| detect_split_aligned_complete | PASS | S14/S10 对齐命名为 aligned.zip + aligned.z01 后：两卷均 isVolume=true、complete=true、kind=zip-split、expectedVolumes=2、missing=0，status=ok |
| detect_split_original_name_mismatch | FAIL | 真实原名（主卷带浏览器 `(01)` 后缀、z01 为基名）同时传入：主卷被判 single（isVol=false），z01 判 zip-split complete=false expected=2 present=1 missing=1；未合成一个分卷组（D3） |
| detect_split_main_only_missing_z01 | FAIL | 仅主卷（对齐名 aligned.zip 或真实名）时 detect 仍判 kind=single、complete=null、expectedVolumes=null，不提示缺 `.z01`；只有仅给 `.z01` 时才报 missing first volume（D3） |
| detect_split_z01_only_missing_first | PASS | 仅 aligned.z01：code=1、partial、zip-split complete=false expected=2 present=1 missing=1，error“分卷不齐全，停止解压：找不到第一卷” |
| plan_aligned_split | PASS | 对齐两卷 plan：selected=2、groups=1、expectedTasks=1、blockedGroups=0、kind=zip-split、missing=0 |
| plan_original_name_mismatch | FAIL | 真实原名两卷 plan：selected=2、groups=2、expectedTasks=1、blockedGroups=1（主卷 single + z01 阻塞），无法按 1 个分卷任务计划（D3） |
| plan_rar5_r32_single | PASS | S15.rar / S17.r32 均 selected=1、groups=1、expected=1、kind=single（不误当分卷） |
| list_rar5_encrypted | PASS | S15/S17 list 返回 failed“压缩包已加密，需要密码（可用 --password=... 或密码库）”；无密码不产出目录、不尝试猜密码 |
| list_renamed_zip | PASS | S06 list ok、readable=true、files=1、bytes=3,193,051,726、total=1、encrypted=true、locked=false |
| list_residual_zip | PASS | S05 list ok、readable=true、files=431、folders=29、bytes=3,505,723,690、total=460、encrypted=true |
| list_png_zip_polyglot | PASS | S04 list ok、1 条目 3,137,959,921B、encrypted=true |
| list_mp4_zip64 | FAIL | S12 list 返回 failed“无法读取压缩包目录（不是压缩包、格式不支持或文件已损坏）”，但 detect 已识别内嵌 ZIP64 且 x 默认可成功解出（D2） |
| list_aligned_split | PASS | aligned.zip + aligned.z01 list ok、1 条目 4,185,772,652B、encrypted=true |
| list_original_named_split | PASS（说明） | 主卷 task ok（single），z01 task failed“缺少分卷：<split-base>.zip”；与 D3 命名不匹配一致 |
| list_sfx_exe | PASS | S02 list ok、34 文件/8 目录/539,031,808B、encrypted=true |
| verify_rar5_encrypted_no_password | PASS | S15/trunc20m `detect --verify=on`：code=1、partial、ok=false、encrypted=true；错误“压缩包已加密，密码库中没有可用密码”；未用密码 |
| detect_performance_observation | 观察 | detect 4GB RAR5 约 43.7s、4GB MP4 约 42.1s、3GB PNG 约 31.6s（峰值约 25MB）；疑似全文件内嵌扫描导致，列在性能/问题 D4 |

## 3. 区域 B：解压（主机无头 CLI，隔离输出）

原始观测：`cases-areaB.txt`、`cases-areaB-timing.txt`；输出产物只按文件数/字节数/树哈希校验，不读取/展示清单。

| CASE | 结果 | 细节 |
| --- | --- | --- |
| extract_rar5_encrypted_no_password | PASS | S15.rar：0.6s 失败“密码错误或压缩包已加密”，code=1、status=failed、outputs=0，源保留；未尝试任何密码 |
| extract_r32_renamed_encrypted | PASS（备注） | S17.r32：同样 failed、outputs=0；耗时 44.5s，错误为“内嵌压缩包已加密，但没有可用密码”（与 .rar 错误文字/耗时不一致，因走了内嵌扫描路径）；未解出、源保留 |
| extract_split_aligned_full_encrypted | PASS（受限） | aligned.zip+z01 同目录：识别分卷后因加密失败（“密码错误或压缩包已加密”），outputs=0，源保留；因真实分卷加密，**成功解压分卷的真实数据验证缺失**（由合成分卷夹具回归覆盖） |
| extract_split_missing_z01 | PASS（受限） | 对齐主卷 alone 与真实名主卷 alone 都在 0.6–0.7s 内失败“密码错误或压缩包已加密”、outputs=0；因加密先失败，无法确认缺 z01 时是否会“立即停且无产物”（D3 已记录仅主卷不报缺卷） |
| extract_z01_only_missing_first | PASS | aligned.z01 单独输入：失败“分卷不齐全，停止解压：找不到第一卷”，outputs=0，无产物 |
| extract_renamed_zip_encrypted | PASS | S06.zKiQp：失败“内嵌压缩包已加密，但没有可用密码”，outputs=0，源保留；未误当普通文件跳过 |
| extract_residual_zip_encrypted | PASS | S05.解压中：失败“内嵌压缩包已加密，但没有可用密码”，outputs=0；不因 `.解压中` 后缀崩溃或误删 |
| extract_png_jpg_default | PASS | S04.jpg 默认：failed、outputs=0、无产物（“内嵌压缩包已加密，但没有可用密码”），未把 PNG 当普通图像直接忽略、未误删；耗时 34.3s（内嵌扫描） |
| extract_png_jpg_as_ext_zip | PASS | S04.jpg --as-ext=zip：failed“无法读取压缩包（不是压缩包、格式不支持或文件已损坏）”，outputs=0 |
| extract_mp4zip_default | PASS | S12.zip 默认：**成功**提取内嵌 ZIP64 中 1 个文件（4,173,332,480B），status=ok、outputs=1；耗时 48.9s、峰值约 25.3MB；未误删源 |
| extract_mp4zip_as_ext_zip | FAIL（不一致） | S12.zip `--as-ext=zip`：failed“这是 MP4 视频，不是压缩包（文件后缀可能被改错）”；与默认自动识别内嵌 ZIP 并成功提取的行为相反（D5） |
| extract_sfx_encrypted | PASS | S02.exe：failed“内嵌压缩包已加密，但没有可用密码”，outputs=0，源保留 |
| extract_lnk_nonarchive | PASS（提示语） | S01：failed“未发现可用的内嵌压缩包（无候选）”，outputs=0；非压缩包没有产物/不崩溃，但错误文案像在找内嵌包 |
| roundtrip_folder_compress_zip | PASS | S23（34 文件/9 目录/539,031,808B）→ zip：ok、12.84s、峰值约 23MB、产物 335MB，源保留 |
| roundtrip_folder_extract_verify | PASS | 解压该 zip：2.7s、峰值约 24.4MB、34 文件/539,031,808B；与原目录**全文件树哈希一致**（路径+每个文件 SHA-256） |
| roundtrip_conflict_rename | PASS | 同一输出目录再次解压：ok，新目录 `rt_1`（自动编号），不与已有 `rt` 冲突 |
| roundtrip_layout_direct | PASS | --layout=direct：ok、34 文件/539,031,808B，直接落在目标目录下（保留包内顶层目录） |
| roundtrip_layout_archive_file_name | PASS | --layout=archive-file-name：ok、输出目录名 `rt.zip`、34 文件/539,031,808B |
| real_zip64_create_gt4g | 未测 | 真实 >4GB 新压缩（zip64 创建）未做（时间/磁盘预算；真实 >4GB zip64/RAR5 只做了读取/检测/失败路径）；列为缺口 |

加密限制说明：真实 RAR5、SFX、分卷 ZIP、改名/残留 ZIP、PNG+ZIP 均带加密（list encrypted=true 或 x/verify 报已加密）；按铁律**没有尝试主人密码/合成猜测**，都验证了“无密码时干净失败、无产物、源保留”。真实大包的成功解压只覆盖了未加密的 S12 内嵌 ZIP64 文件与 S23 文件夹往返；加密成功路径、RAR5 成功解压、分卷成功解压需合成夹具（现有 quick/headless 回归覆盖）。

## 4. 区域 C：预览/UI（只在 VM SmartZipTest11）

原始观测：`cases-VM.txt`。VM 仅传输了 308MB 的真实 SFX 样本（S02，传输 22.6s）；3–4GB 样本因 PowerShell Direct 传输速度（约 14MB/s）与 VM 磁盘/时间预算未拷入，故大包预览未在 VM 覆盖（缺口）。

| CASE | 结果 | 细节 |
| --- | --- | --- |
| preview_S02_open_time | PASS | 隔离工作区启动 `preview`：约 3.95s 出现预览窗口，4.75s 出现首批树/条目；无错误弹窗/卡死 |
| preview_S02_content_flags | PASS | 界面提示加密/密码（enc=加密,密码），可见树项（UIA TreeItem=2，受预览控件/折叠影响），启用按钮 16 个；进程峰值约 82.1MB |
| preview_S02_responsive_close | PASS | 1.2s 内正常关闭窗口，无残留 SmartZip/SmartZip.Settings 进程 |
| preview_big_3g_samples | 未测 | S06/S12（3–4GB）未拷入 VM；大包预览响应/超时/内存未验证（缺口，建议后续用 VM 本地已有盘或更快通道补测） |

截图 `preview-S02.png` 只在 VM 本地 `C:\SmartZipTest\out\`，未入库。

## 5. 区域 D：下载监视（VM 隔离）

原始观测：`cases-VM.txt`。VM 隔离目录、隔离 LOCALAPPDATA、`delSource=0`、`watchAuto=1`、`watchSilent=1`、通知关闭；主机正式 watcher/目录未触碰。

| CASE | 结果 | 细节 |
| --- | --- | --- |
| watch_S02_recognize_fail_record | PASS | 真实 SFX 样本（S02）放入隔离监视目录：6.1s 内按内容识别并尝试；state=failed、record=failed、reason=加密/无密码；源文件保留、无产物、`inProgressLeft=0`（无 `.解压中` 残留）、state 1 条/记录 1 条 |
| watch_real_success_extract | 未测 | 未用未加密的真实大包做 watcher 成功自动解压（S12 4GB 未传入 VM）；合成夹具的 watcher 成功链路由回归测试覆盖（缺口） |

## 6. 区域 E：测试体系自检与回收站残留分析

| CASE | 结果 | 细节 |
| --- | --- | --- |
| quick_regression_rerun | PASS | 本机对 `Releases\SmartZip_4.15.48` 重跑 `tools\run-regression.ps1 -Profile quick`：3 suites（pipeline-unit 9、settings-contract 31、pipeline-matrix 41），PASS=81 / FAIL=0 / SKIP=0；结果 `quick-regression-rerun.json` |
| existing_quick_summary | PASS | 复用 `evidence\release-4.15.48\quick-summary.json`（2026-12-27 03:41:49，同包）：81 pass / 0 fail，与本轮重跑一致 |
| recycle_bin_census | PASS | Shell 枚举回收站：共 357 项；真实 46 项（18 文件 + 28 目录），非真实/测试残留 311 项 |
| recycle_test_residue_analysis | PASS（流程问题） | 311 项残留：266 项原位置在 `*orca\workspaces*`、45 项在 `*\Temp\*`；267 个 .zip + 28 目录 + 9 个 `.解压中` + 2 个 .mp4 + 001/002/003 分卷，总大小仅约 0.1MB；是历史回归测试 `delSource` 删除源夹具/中间标记产生的真实回收站污染 |
| real_inprogress_residue | PASS（观察） | 真实 46 项中有 5 个约 3.0–4.2GB 的 `.解压中` 文件（含与改名 ZIP 同大小的重复项）和 2 份重复大包，说明大包 watcher 异常中断/手动删除曾留下 `.解压中` 残留；本次未清空回收站、未恢复/改名原件 |

## 7. 问题清单（按严重度）

### P1（中）：`detect` 对目录直接内部报错，不返回结构化 failed 项
- 复现：`SmartZip.exe detect --verify=off "<任意目录>"`（空目录 S21、真实目录 S23 均可）
- 现象：exit 1，stdout 空、无 JSON；stderr `SmartZip: This value of type "Integer" has no property named "isVolume".`
- 影响：文档（SmartZip-Agent.md §2.7/§4.5）说 detect 对目录返回 failed 项/errors；实际脚本会拿不到 JSON、自动化流程中断；空文件夹/普通文件夹无法被正常检测/跳过。
- 类型：产品缺陷（CLI 健壮性）。证据：`cases-areaA-extra.txt`。

### P2（中）：`list` 无法读取 MP4+ZIP64 复合包，但 `detect` 可识别且 `x` 可成功解出
- 用例：S12（4.18GB，MP4+尾部 ZIP64；EOCD64 entries=1、cdSize=75、cdOffset=4,174,601,062）
- 现象：`detect` 报 embedded ZIP 偏移 10,074,319 end=4,184,675,755；`list --limit=1` 返回 failed“无法读取压缩包目录（不是压缩包、格式不支持或文件已损坏）”；`x` 默认成功（输出 1 文件 4,173,332,480B，48.9s）。
- 影响：文档称 `list` 支持 MP4+ZIP 尾部目录；预览/管理/自动流程若依赖 list 会认为该真实复合包不可读，与检测/解压结论矛盾；可能是 ZIP64 复合偏移读取未支持。
- 类型：产品缺陷（命令行为不一致）。证据：`cases-areaA.txt`、`cases-areaA-extra.txt`、`cases-areaB-timing.txt`。

### P3（中）：分卷识别绑定“主卷基名精确一致”，浏览器重命名后的真实分卷不归组；仅主卷不报缺 `.z01`
- 用例：真实 S14（原名带 `(01)` 后缀）+ S10（基名 `.z01`）；对齐改名后对照。
- 现象：真实原名 `detect` 主卷=single、z01=缺卷（expected 2 missing 1）；`plan` 两卷得到 groups=2、expectedTasks=1、blockedGroups=1；对齐改名 aligned.zip/aligned.z01 后 complete=true、plan groups=1 expected=1。仅给主卷（对齐或原名）时 detect 仍报 single/complete=null、plan expected=1，不提示缺 `.z01`；只有给 `.z01` 才报缺第一卷。
- 影响：现实下载常出现 `name(01).zip` + `name.z01`；按计划执行会尝试当单包处理或卡住 z01，无法给出“缺卷立即停”的准确计划；仅选中主卷时用户无任何缺卷提示。
- 类型：产品缺陷/能力缺口（分卷命名容错与缺卷识别）。证据：`cases-areaA-extra.txt`。

### P4（低-中）：原生 RAR5 被 detect 误报为“内嵌 RAR5（偏移 0）”；多 GB 文件 detect/x 内嵌扫描耗时 30–45s
- 现象：S15/S17/S18（4.21GB 原生 RAR5）及 trunc20m 均 `embedded.found=true, format=RAR5, offset=0`，reason “发现内嵌/隐藏压缩包 RAR5（偏移 0，结束位置未确认）”；文档说干净原生包 found=false。detect 4GB RAR5=43.7s、4GB MP4=42.1s、3GB PNG=31.6s（25MB）；x 对改名 .r32 失败耗时 44.5s、对 PNG 失败 34.3s，而 .rar 失败 0.6s。
- 影响：自动化可能把普通原生 RAR5 当“内嵌包”二次处理/展示错误提示；大文件检测/失败路径明显慢，影响回收站清理/批量场景。
- 类型：产品缺陷（检测语义）+ 性能观察。证据：`cases-areaA.txt`、`cases-areaB-timing.txt`。

### P5（低）：`--as-ext=zip` 与默认行为对 MP4+ZIP 复合包相反
- 现象：S12 默认 x 成功提取内嵌 ZIP64 文件；`--as-ext=zip` 却失败“这是 MP4 视频，不是压缩包”。
- 影响：文档说 --as-ext 适合改错后缀/内嵌包，但显式指定反而拒绝；同一输入两种结果，脚本行为难以预期。
- 类型：产品缺陷（参数语义不一致）。

### P6（流程，中）：回归测试把删除源夹具丢进真实回收站，留下 311 项残留；真实回收站还有 5 个 3GB 级 `.解压中`
- 证据：311 项非真实残留中 266 项来自 orca workspaces、45 项来自 Temp；267 个 .zip（总 0.1MB）、9 个 `.解压中`、28 目录、001/002/003 分卷、2 个 .mp4。真实项中 5 个 `.解压中` 约 3.0–3.2GB（含重复大包），与 watcher 中断/手动删除残留相符。
- 影响：污染用户回收站、干扰真实素材排查；空目录/重复大包/.解压中残留让“真实项”识别需要额外过滤。
- 建议：见 §8。

### 非缺陷但需记录的事实
- S02.exe 不是普通非压缩 exe，而是 WinRAR SFX RAR5；S04.jpg 是 PNG+尾部 ZIP；S12.zip 是 MP4+尾部 ZIP64。任务初期的“纯负例”假设需在文档化流程里改为“先看魔数/嵌套，再判类别”。
- 多个真实大包均为加密（RAR5/SFX/分卷 ZIP/改名 ZIP/残留 ZIP/PNG+ZIP）；按铁律未尝试密码，无密码失败路径均干净（无产物、源保留）；成功解压路径仅验证了 S23 文件夹往返与 S12 内嵌未加密文件。
- `x` 对 S01.lnk 的失败提示“未发现可用的内嵌压缩包（无候选）”与“不是压缩包”相比略偏题。

## 8. 给仓库文档用的「流程梳理要点」

### 8.1 测试分层与入口
1. L0 `quick`（主机可跑，`tools\run-regression.ps1 -Profile quick`）：pipeline-unit 9 + settings-contract 31 + pipeline-matrix 41；本轮重跑 81/81，和既有 `quick-summary.json` 一致。适合改动后/部署后最小冒烟。
2. L1 `headless`：quick + selftest + test-detect + test-cli-agent + test-embedded + rar-fallback（需 WinRAR 显式 SKIP 标记）+ watch-volume-pending；涉及检测/list/plan/CLI 的改动应至少跑 `test-detect.ps1`、`test-cli-agent.ps1`（本轮问题 D1/D2/D3 正属于此层，但现有合成夹具未覆盖“目录入参/MP4+ZIP64/浏览器重命名分卷”）。
3. L2 `ui`（只在 VM）：预览/设置/任务列表等；预览真实大包需先在 VM 本机准备数据或改传输方式（当前 PowerShell Direct 约 14MB/s，3GB 约 4 分钟）。
4. L4 `full`：发布前/大重构后，且仅主人明确要求时跑；日常与例行部署不触发全量。
5. **真实素材层（本报告新增）**：建议定位为“独立、周期/发布前或主人指定时执行”，不并入 quick/headless；因为素材私密、体积大、加密多，必须人工/受控执行。

### 8.2 真实素材测试步骤（可复制流程）
1. **枚举与分类（只读）**：Shell COM `Namespace(10)` 取 Name/原位置/删除日期/大小/类型/`.Path`；按原位置过滤 `*orca\workspaces*`、`*\Temp\*` 等测试残留；真实文件与测试残留分别统计（中性编号 S01…）。映射表只存临时目录，不进仓库。
2. **副本与命名**：只复制需要的代表样本到 `E:\sz-realdata-test\`；用中性文件名/编号（保留扩展名或分卷命名模式以便测试分卷）；原件只读；分卷测试同时准备“原始命名”和“对齐命名”两套以区分产品识别与命名容错。
3. **隔离运行**：复制 `SmartZip.exe` + `7-zip` 到临时 ws，写合成 ini（`zipDir` 指向 ws 内 7-zip、`delSource=0`、`autoAddPass=0`、`passDictFile=`、`vaultPath=`、`watchEnabled=0`、`cmdLog=0`、`embeddedAuto=1` 等），临时 `LOCALAPPDATA`；主机绝不弹 GUI/不启真实 watcher/不杀正式进程；预览/监视只在 VM。
4. **只读先行**：`info` → `detect`（含 `--verify/--deep/--precheck` 按需）→ `plan` → `list`（`--limit=1`/小 limit，只取计数/大小/加密/状态，不打印/不入库条目清单）→ `t`；再按需 `x`/`a`/`copy`。
5. **校验与匿名**：产物只记文件数/字节/树哈希/耗时/峰值内存；报告不得出现真实名/标题/清单/截图；证据文件落盘前用映射表和特征词扫描确认无泄漏；结果 JSON 留临时目录、不整份入库（含真实路径/条目）。
6. **加密与失败**：真实加密包一律不猜密码、不读真实密码库，只验证无密码失败是否干净、源是否保留；成功/密码/分卷/截断路径用合成夹具补测。
7. **清理**：逐用例删大产物；结束删除 `E:\sz-realdata-test` 大副本/映射；VM 删除大 fixture/工作区（截图可只留 VM 本地），`Stop-VM -Save`；确认 `git status` 只有新增 evidence 目录。

### 8.3 隔离/匿名化/清理规范
- 原件只读；测试副本/输出集中在 `E:\sz-realdata-test`；禁止对真实大副本使用 `--source=delete`/`delSource=1`/`a --delete-source=on`（避免再污染回收站）；删源/复制删源只用合成小夹具（隔离目录/VM）。
- 日志/ini/结果 JSON 可能含真实路径或密文；只提取中性字段进证据；证据提交前扫描真实文件名/标题（本报告已扫描，未发现真实名）。
- 大文件传输先测速与空间：VM 29GB 可用空间下，7GB 传输+4GB 解压会逼近磁盘上限；优先本机已有样本或小样本（SFX 308MB 22.6s 可接受）。

### 8.4 本次发现的流程缺口与建议
1. **回收站残留治理**：回归测试 `delSource` 不应直接删到主机真实回收站。建议测试脚本统一用 VM/独立用户配置或提供“测试用删除后端”（可注入的回收站/隔离目录），或在测试结束时按“测试自身记录的路径”只清理自己产生的 `$R` 项（不可清空回收站）；同时给 `.解压中` 残留（尤其大包 watcher 崩溃/手动删除）加恢复提示与可审计的回收站残留检查。
2. **检测层补用例**：`detect` 目录入参、原生 RAR5 embedded=false、MP4+ZIP64 复合 `list`/预览、浏览器 `(01)` 分卷命名/仅主卷缺卷提示、`--as-ext` 与默认行为一致性，应各加合成/半合成夹具进 headless；本次 4 个真实问题都能用小型合成夹具复现（无需真实私密素材）。
3. **性能预算**：对 >1GB 文件，detect/x 的内嵌扫描应有上限/提示或先按已知格式快速判定；4GB RAR5 检测 43s、失败路径 30–45s 对“批量清理回收站”体验不佳；建议把扫描耗时/阶段写进结果并在文档给出大文件预期。
4. **真实素材测试常态化但不污染回收站**：可保留一份“真实素材匿名元数据清单流程”（Shell 枚举+编号+去重+过滤测试残留），每次只抽 1–2 个大文件 + 1 个真实文件夹往返 + 1 个 VM 预览/监视样本；其余走合成夹具，避免重复拷贝/解压数 GB。
5. **预览/监视的大包 VM 传输**：当前 PS Direct 传输慢；建议在 VM 内保留一份受控的测试大文件（中性命名，测试完清理），或使用主机→VM 挂载/共享只读 VHD 的方式，避免每次拷 3–4GB。

## 9. 证据文件（本目录，全部匿名）
- `report.md`（本报告）
- `cases-areaA.txt`、`cases-areaA-extra.txt`（区域 A 全部观测/对齐全分卷/目录/verify/技术说明）
- `cases-areaB.txt`、`cases-areaB-timing.txt`（区域 B 结果摘要与耗时/峰值）
- `cases-VM.txt`（区域 C 预览 + 区域 D watcher，VM 匿名观测）
- `quick-regression-rerun.json`（本轮 quick 81/81；既有 `evidence\release-4.15.48\quick-summary.json` 保留复用）
- `anonymization-check.txt`（证据落盘前真实名扫描结果）

未入库：真实素材副本、原文件名映射、原始结果 JSON、VM 截图（均在测试后清理或留 VM 本地）。
