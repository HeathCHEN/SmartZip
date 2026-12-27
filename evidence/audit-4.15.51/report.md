# SmartZip 4.15.51（build 166）预览 / 缓存 / 「上次实际结果」系统性复查报告

- 日期：2026-12-27
- 对象：已部署 `F:\系统软件\SmartZip\SmartZip.exe`，FileVersion `4.15.51.0` / ProductVersion `4.15.51`，SHA-256 `994C3BF0870C8147FE1210BF8912B13772FE9B3064482A3D5988AB9D4E565C33`；`SmartZip.Settings.exe` SHA-256 `996DB5D214DA45BFFCA09232C38E1B475C9ED1C6512929D20E88790C5DFA19D6`。
- 对照源码：仓库 `C:\Users\Administrator\orca\workspaces\SmartZip\cleanup-conservative`，分支 `HeathCHEN/cleanup-conservative`，HEAD `dd37875`。部署 exe 与 `Releases\SmartZip_4.15.51` 包逐字节哈希一致（`host-audit.log` `OBS|package_hash|...match=True`）。
- 测试方式：全部使用合成压缩包、合成密码/密码库、隔离 `LOCALAPPDATA`/`TEMP`；主机仅运行无头 CLI/AHK 单元（`tools/isolate-test-env.ps1` 隔离）；界面用例只在 Win11 测试机 `SmartZipTest11` 的专用测试工作区运行。未读取或修改主人真实配置、真实密码库、真实压缩包、真实 `%LOCALAPPDATA%\SmartZip\PreviewCache`（主机前后 0→0；VM `tester` 真实缓存前后 483→483 未触碰），证据无真实文件名/密码/清单。
- 结论先行：**共确认 12 个可复现问题**（P2 7 个、P3 5 个），集中在「多卷/改名来源的缓存指纹与键」「探测上限/部分树缓存复用」「多源切换后的视图与按钮状态」「r2 主密码轮换/解锁交互」「英文界面」和「0=不限制」设置语义。4.15.51 核心 r2 密封、r1 兼容、保护关闭提示、损坏/篡改忽略、清理 `preview_*.cache`、正数上限裁剪等路径复测通过。

## 1. 问题清单（按严重度）

> 复现环境均为隔离工作区；证据文件在 `evidence/audit-4.15.51/`。`vm-out/summary.log` 为 VM 实测原始 CASE 行，`host-audit.log` 为宿主隔离实测，`host-existing-vault-regression.log` 为现有 r2 回归复跑。

### P2-1 下载监视自动解压写出的「上次实际结果」缓存键在 `.解压中` 临时路径上，还原原名后预览永远命中不了
- 现象：下载监视自动解压成功后，隔离缓存目录只生成 1 个 `r1` 结果缓存，其正文 `path=` 为 `...\watchA.zip.解压中`；随后用原路径 `watchA.zip` 打开预览，落回「预计解压结构」，并显示「当前为按当前设置实时计算的预计解压结构，不是上次实际解压结果。」，看不到刚完成的上次实际结果，缓存成为永远不再命中的孤儿文件。
- 复现：VM 隔离 ini 开启 `watchEnabled=1/watchAuto=1/watchSilent=1/watchInProgressMark=1`，启动 `SmartZip.exe --watch`，把合成 `plainA.zip` 复制进隔离监视目录；等待 `DIRA\a.txt` 生成后结束 watcher，检查 `AppData\SmartZip\PreviewCache`，再 `SmartZip.exe preview watchA.zip`。证据：`vm-out/summary.log` `ui_watcher_extract_result_cache_reachable_from_preview|FAIL|... cachePathField=[path=...watchA.zip.解压中] view=[预计解压结构] liveNote=True`、截图 `vm-out/shots/audit-I-watcher-preview.png`；宿主简化复现 `host-audit.log` `watcher_marked_source_cache_mismatch_after_restore|FAIL|...bodyHasMarkedName=True cacheKeyMatchesOriginal=False`。
- 期望 vs 实际：期望 watcher 解压后的「上次实际结果」在打开原路径预览时默认显示；实际缓存键/正文都记录临时改名路径，还原后源路径不匹配。
- 根因：`modules/WatchService.ahk:1840` 把 `progress.marked`（`.解压中` 路径）传给 `Extract`，`WatchService.ahk:2322-2338` 用该路径 `zip.Init(args)`；`src/SmartZip/Tasks.ahk:357-360` 的 `RecordTaskResult` 直接用 `entry.sources[1]` 作为 `source` 计算 `PreviewFileHash`/`PreviewCacheFile`，没有走 `DisplayArchivePath`/`sourceAliasPath`，也没有去掉 `WatchInProgressSuffix()`；而 `PreviewCacheFile` 键包含路径（`modules/PreviewCache.ahk:77-87`），预览端按原路径查找（`ui/ArchivePreview/Cache.ahk:242`）。
- 建议修法：`RecordTaskResult` 使用原始源路径（优先 `DisplayArchivePath(source)`，或对 `WatchIsInProgressPath` 剥离 `.解压中` 后取 `FileGetTime/Size`；任务运行中文件仍在，可按真实文件计算指纹），缓存正文 `path=` 也写原路径；补一条 watcher→预览闭环回归。

### P2-2 分卷包指纹只覆盖主卷，其它分卷变化/缺失不使缓存失效，预览继续显示旧树
- 现象：2+ 卷 7z 首次预览后缓存了目录树；保持 `.001` 不变（大小/mtime 不变）删除 `.002` 后再打开同一主卷预览，界面仍显示 `payload.bin` 并提示「来自预览缓存…」「内层结构来自预览缓存…本次未重新解析」，两个缓存文件 mtime/内容均未变化。若先删除 `.002` 再首次预览本应报缺卷/无法读取。
- 复现：VM 隔离工作区 `7z a -t7z -v90k splitvol.7z payload.bin` 生成 `.001/.002/.003`，预览 `.001` 生成缓存后关闭窗口，把 `.002` 移走，再预览 `.001`。证据：`vm-out/summary.log` `ui_multivolume_cache_invalidated_when_second_volume_changes|FAIL|vol1Untouched=True cachedNoticeAfterVol2Removed=True payloadStillShown=True cacheUnchanged=True treeBefore=[payload.bin] treeAfter=[payload.bin]`、截图 `vm-out/shots/audit-J-split-before.png` / `audit-J-split-after-remove-vol2.png`；宿主指纹证据 `host-audit.log` `multi_volume_second_volume_change_invalidates_fingerprint|FAIL|vol1Untouched=True hashBefore=663C7E8AF210 hashAfter=663C7E8AF210 sameCache=True`。
- 期望 vs 实际：源分卷集合任一成员变化/缺失应使目录/树/结果缓存失效；实际只指纹化 `this.path` 单个文件。
- 根因：`modules/PreviewCache.ahk:4-9` `PreviewFileHash(path)` 只读传入单文件；`PreviewCacheFile`（`77-87`）键也只含该路径+hash；调用端 `ui/ArchivePreview/LoadTree.ahk:76`、`src/SmartZip/Tasks.ahk:360`、`ui/ArchivePreview/Cache.ahk:414-416` 均按单文件计算。
- 建议修法：指纹计算前按 `ArchiveDetect.Volumes(path)`/`InspectSplit` 展开同组分卷，把各卷大小+mtime（或首尾抽样 hash）串入 `PreviewFileHash`；`PreviewCacheFile` 可保留主卷路径但 hash 覆盖全组；补分卷新增/缺失/替换回归。

### P2-3 缓存上限「填 0 表示不限制」实际失效：0 被当成未设置，回退成 200 个/30 天/200 MB
- 现象：设置页三项缓存上限说明均为「填 0 表示不限制」，但 `previewCacheMaxFiles=0`、`previewCacheMaxDays=0`、`previewCacheMaxMB=0` 均不生效：205 个小缓存被删到只剩 200；100 天前的 3 个小缓存被全部删掉；3 个 80MB 缓存被删掉 1 个（合计 240MB > 默认 200MB）。
- 复现：宿主隔离 AHK 单元调用 `PreviewCacheTrim()`（`evidence/audit-4.15.51/harness/host-helper.ahk trim-tests`），分别写 `previewCacheMaxFiles/Days/MB=0`。证据：`host-audit.log`：
  - `trim_maxFiles_zero_unlimited|FAIL|maxFiles=0 kept=200 expected=205`
  - `trim_maxDays_zero_unlimited|FAIL|maxDays=0 kept=0 expected=3`
  - `trim_maxMB_zero_unlimited|FAIL|maxMB=0 kept=2 expected=3`
  - 正数上限正常：`trim_positive_maxFiles_works|PASS|kept=2`、`trim_positive_maxDays_works|PASS|kept=0`。
- 期望 vs 实际：0 应表示不限制；实际回退默认值。原因是 AHK v2 中字符串 `"0"` 在 `||` 布尔上下文中为假（已用 `tools/AutoHotkey64.exe` 实测 `"0" || 200` 得 `200`）。
- 根因：`modules/PreviewCache.ahk:220-222` 三行 `Integer(ini.Read(...) || 200/30/200)`；正确写法应先判断空字符串再转整数。
- 建议修法：`raw := ini.Read(key, "", "set"); value := raw = "" ? default : Integer(raw)`（或写公共 `IniIntOr` helper），并补 0 值三限回归。

### P2-4 部分预览树被写入 t2 缓存且探测上限设置不在失效键中，调大上限后仍永远复用不完整树
- 现象：`previewMaxNested=1` 预览 `outer( pack / one.zip( twoA.zip, twoB.zip ) )`，实际只展开 `one.zip`，`twoA.zip/twoB.zip` 达到嵌套上限被跳过；`FinishProbe` 仍把该部分树写成 t2（仅 1 个 `N` 节点），状态还写成「未发现内藏压缩包」。关闭后把 `previewMaxNested` 改成 30 重开，命中旧 t2（mtime 不变、提示「来自预览缓存」），仍不展开 `twoA/twoB`，不出现 `deepA.txt/deepB.txt`。
- 复现：VM 隔离工作区按上述嵌套夹具预览两次；证据：`vm-out/summary.log` `ui_tree_cache_invalidates_on_probe_limit_change_and_skips_partial|FAIL|t2=preview_22229276.cache nNodesLimit1=1 headerHasLimitFields=False tree1HasDeep=False tree1=[one.zip,twoA.zip,twoB.zip] cacheMtimeUnchangedAfterLimit30=True cachedNotice=True tree2HasDeep=False tree2=[one.zip,twoA.zip,twoB.zip]`，截图 `audit-D-limit1.png` / `audit-D-after-limit30.png`；t2 原文 `state=none / text=未发现内藏压缩包`（VM 缓存检查）。
- 期望 vs 实际：探测上限/预算变化应使树缓存失效；因上限/超时/损坏/截断而未完成的树不应作为完整结果长期缓存（或至少记录上限参数并区分状态文案）。
- 根因：`ui/ArchivePreview/Cache.ahk:178-180` 头只写 `path/hash/rules/embeddedAuto/view/encrypted/time/state/text`，读取校验（`71-80`）不含 `previewMaxNested/previewMaxProbeCandidates/previewMaxEmbeddedProbes/previewMaxProbeMB/previewAutoProbe/previewPasswordBudgetSec`；`WriteTreeCache` 拒绝条件（`156-158`）只排除 `historyEvidenceUsed/probePasswordBlocked/probeEmbeddedPasswordSkipped/probeDiskSkipped`，没有排除 `probeLimit/probeSkipBig/probeTruncated/probeDamaged` 及内藏 timeout/auth/extract/unreadable 跳过；`ui/ArchivePreview/Probe.ahk:668-707` 无条件 `WriteTreeCache()`。
- 建议修法：把相关探测设置纳入缓存头并参与命中比较；凡 `probeLimit>0/probeTruncated/probeSkipBig>0/内藏跳过计数>0/存在超时或损坏` 时标记 partial（不写缓存或写 partial 标志仅供本次显示、下次重试）；补设置变更与部分树重试回归。

### P2-5 英文界面设置对预览窗口无效，预览窗口恒为中文
- 现象：`[set] language=en` 时设置窗口/提示框为英文，但预览窗口仍是中文：实测一个普通嵌套包预览窗口可见文本含 29 条中文（`SmartZip - 解压前预览`、`预计解压结构`、`包内目录`、`上次实际结果`、`解压选中`、`目标路径`、`目录视图`、`正在读取…` 等）。
- 复现：VM 隔离工作区 `language=en`，`SmartZip.exe preview nestedLimit.zip`，UIA 收集全部 Name/Text。证据：`vm-out/summary.log` `ui_english_preview_has_no_untranslated_chinese|FAIL|cjkCount=29 samples=[...]`、截图 `vm-out/shots/audit-H-english-preview.png`。
- 期望 vs 实际：预览窗口跟随 `language=en`；实际启动参数缺少语言。
- 根因：`ui/ArchivePreview/Core.ahk:129` 只传了外观：`SmartZipWindowConnection(ExecutablePath(), "preview", ini.appearance)`，未传第 4 个 `language` 参数；`ui/settings/Connection.ahk:72-78` 仅在 `language != ""` 时追加参数，`ui/Program.cs:24` 用 `args.Length > 4 ? args[4] : ""` 取语言，缺参时退回中文。对比设置窗口 `ui/settings/CoreShell.ahk:8` 与 Prompt `Connection.ahk:156` 都传了 `ini.language`。
- 建议修法：`Core.ahk:129` 改为 `SmartZipWindowConnection(ExecutablePath(), "preview", ini.appearance, ini.language)`；修完需重新截图核对预览内所有 AHK 状态/提示词条是否都有英文翻译（本地化字典覆盖）。

### P2-6 多源预览切换压缩包后卡在空的「上次实际结果」视图，「智能解压」被禁用
- 现象：同一预览窗口打开 A（有 r1 上次实际结果）和 B（无结果）。A 默认「上次实际结果」；用户手动切到「预计解压结构」再切回「上次实际结果」后，在顶部压缩包下拉切到 B，视图仍停在「上次实际结果」，树只显示占位「暂无上次实际解压记录」，「智能解压」按钮禁用（`extract.IsEnabled=false`），没有回落到 B 的实时预计结构。另外只要处于「上次实际结果」视图，即使有结果，「智能解压」也是禁用；「全选」按钮启用但该视图没有勾选框。
- 复现：VM 隔离工作区先 CLI 解压 `plainA.zip` 生成 r1，再 `SmartZip.exe preview plainA.zip plainB.zip`；手动切换视图两次后用下拉选 `plainB.zip`。证据：`vm-out/summary.log` `ui_archive_switch_after_manual_view_falls_back_to_live_structure|FAIL|archA_view=[上次实际结果] treeA=[DIRA\,a.txt,a2.txt] extractEnabledInResult=False selectAllEnabledInResult=True switch1=True switch2=True archiveSwitchB=True viewB=[上次实际结果] treeB=[暂无上次实际解压记录] extractEnabledB=False placeholder=True`、截图 `audit-B-view3-archiveA.png` / `audit-B-after-switch-B.png`。
- 期望 vs 实际：切换源包后视图应回到该包的默认视图（无「上次实际结果」时回落「预计解压结构」），或至少结果视图不应禁用主解压按钮；实际沿用窗口级手动标记 `userChoseView`，卡在空结果视图。
- 根因：`ui/ArchivePreview/Core.ahk:207-213` 的 `select` 分支未重置 `userChoseView`（仅初始化 `142` 与手动 view `216` 设置）；`ui/ArchivePreview/LoadTree.ahk:79-86` 仅在 `!userChoseView` 时才执行 `lastResult` 为空则 `viewMode=3 → 1` 的回落；`ShowTree` 结果视图固定发送 `canExtract=false`（`LoadTree.ahk:346`），客户端 `ui/ToolWindows.cs:1020` 直接禁用「智能解压」。
- 建议修法：`select` 时按包重置视图偏好或无条件在无 `lastResult` 时从视图 3 回落到 1；结果视图保留「智能解压」可用（或在 UI 明确说明只读并提供切回提示），并同步处理「全选」可用状态。

### P2-7 r2 缓存与密码库主密码轮换脱节：界面要求当前主密码却判错，旧主密码仍可解密旧缓存
- 现象：用主密码 A 生成 r2 后，关闭保护并用新主密码 B 重新开启（新盐/新 vault id）。打开预览时弹「SmartZip - 解锁密码库」要求输入密码库解锁密码；输入当前主密码 B 被判「解锁密码不正确，请重试」；再输入旧主密码 A 反而成功解密并显示旧 r2 条目。旧 r2 不会自动失效，且界面提示误导用户以为要用当前密码库密码。
- 复现：宿主 AHK 单测 + VM UI（纯明文源包避免压缩包密码干扰）。证据：`host-audit.log` `rotation_session_credential_status|need-unlock`、`rotation_current_master_password_status|wrong-password`、`rotation_old_master_password_status|ok entries=1`、`rotation_current_master_rejected_old_master_decrypts|PASS|...`；`vm-out/summary.log` `ui_rotated_vault_current_master_works_for_old_r2|FAIL|wrongRejected=True oldMasterDecrypted=True flow=[prompt1:cache-unlock;prompt2:wrong-current-master] tokenShown=True`、截图 `audit-F-current-master-rejected.png` / `audit-F-old-master-decrypted.png`。
- 期望 vs 实际：主密码轮换后旧 r2 应被识别为旧密码库缓存并给出明确提示/忽略（或要求旧主密码并说明），不应把当前主密码判成「不正确」；旧密码不应在用户不知情时继续成为缓存解密口令。另：`UnlockActualResultCache` 成功后把旧盐派生的 credential 写回 `zip.vaultCredential`（`Cache.ahk:328`），之后解压密码阶段 `Matches` 当前 vault 失败，会再次弹解锁框。
- 根因：r2 复用 `PasswordVault.Seal`（`modules/PreviewCache.ahk:114-117`）只写缓存自带盐，`PreviewActualResultLoad`（`186-212`）用缓存自带盐 `PasswordVault.Derive(password, vault.salt)` 派生并校验 `Matches(vault, credential)`（盐 id 相同就通过）；`ui/ArchivePreview/Cache.ahk:303-342` 的提示文案固定为当前密码库解锁；没有保存/校验当前 vault 身份或版本。
- 建议修法：r2 头增加当前 vault id（或 generation），读取时先比对当前密码库 id；不一致时直接提示「此缓存由旧密码库加密，已失效/需重新解压」并不再拿当前密码库提示框试密码；旧缓存按新上限淘汰。若需兼容旧主密码，必须单独明确提示且不要把旧凭据写回当前任务凭据。

### P3-1 在「包内目录」视图选中内层压缩包时「预览内层」被禁用，双击变成直接打开
- 现象：`previewAutoProbe=1` 未自动展开的内层包（或关闭自动探测）在「预计解压结构」视图类型为 `archive`，「预览内层」可用；切到「包内目录」后同一 `one.zip` 变成普通 `leaf`，选中后「预览内层」禁用，状态栏提示文案不含“可预览内层”，右键菜单也没有「预览内层」，双击执行「直接打开」。
- 复现：VM 隔离工作区 `previewAutoProbe=0`，预览 `nestedLimit.zip`，选 `one.zip`（视图 1 按钮可用），切到「包内目录」展开 `pack\` 再选 `one.zip`。证据：`vm-out/summary.log` `ui_preview_inner_enabled_in_archive_view|FAIL|view1Tree=[one.zip] view1PreviewInner=True switchedView2=True view2Tree=[pack\,one.zip] foundInnerInView2=True view2PreviewInner=False fileStatus=[已选择：one.zip（可用「解压选中」或「解压此文件」解压，也可直接打开）]`、截图 `audit-C-inner-view2.png`。
- 期望 vs 实际：包内目录同样应可对压缩包条目「预览内层」；实际仅 `viewMode=1` 标记 archive。
- 根因：`ui/ArchivePreview/LoadTree.ahk:378` 与 `ui/ArchivePreview/Probe.ahk:951` 都写死 `this.viewMode = 1` 才设置 `isArchive`；客户端 `ui/ToolWindows.cs:760-763` 按 `IsArchive` 启用按钮、`1218-1223` 按 `IsArchive` 添加右键菜单。
- 建议修法：`isArchive` 条件改为 `this.viewMode != 3 && this.IsArchiveNode(node)`（并确认壳层内层条目 path 存在时可用；缓存树内层节点无 path 时自然禁用）。

### P3-2 取消 r2 缓存解锁后立即再次弹出同一密码库解锁框（加密源包）
- 现象：加密包 + r2 结果缓存 + 保护开启未解锁。打开预览先弹「SmartZip - 解锁密码库」（说明「上次实际结果已加密保存…」）；点取消后紧接着又弹一个同标题框（说明「解锁后，SmartZip 会尝试密码库中的记录。取消可跳过密码库。」），取消后才弹「输入压缩包密码」。用户刚拒绝解锁同一密码库，却被再次强制询问。
- 复现：VM `enc.7z` + `vault ask` + r2 缓存，记录弹窗序列。证据：`vm-out/summary.log` `ui_cancel_cache_unlock_does_not_reprompt_same_vault|FAIL|firstSeen=True secondSeen=True secondDesc=[SmartZip - 解锁密码库 ... 解锁后，SmartZip 会尝试密码库中的记录。取消可跳过密码库。 ...] nextDialog=[manual-archive-password] noLeak=True notice=True`、截图 `audit-E-first-unlock-prompt.png` / `audit-E-second-unlock-prompt.png` / `audit-E-manual-archive-password.png`。
- 根因：`ui/ArchivePreview/Cache.ahk:248-262` 取消/失败只置 `actualResultLocked/actualResultNotice`，没有把「本窗口用户已取消密码库解锁」记入 `zip.vaultPrompted` 等后续密码阶段读取的状态；`LoadTree.ahk:100-123` 仍在锁定目录后返回，`StartProbe`（`Probe.ahk:33-38`）触发 `BeginPasswordStage`，`src/SmartZip/PasswordRuntime.ahk:68-126` 的 `EnsureTaskPasswordLibrary` 因 `vaultPrompted=false` 再弹一次。
- 建议修法：缓存解锁取消时同步设置本窗口的 vault 跳过标记/只读提示（或让 `EnsureTaskPasswordLibrary` 复用缓存解锁阶段的取消结果），避免连续两次同一解锁框；保留手动「输入密码预览」入口。

### P3-3 超大 r2 清单写入成功但读取恒为「损坏」：Seal 无上限，Parse 有 400 万 base64 字符上限
- 现象：`RecordTaskResult` 最多写 4000 条目；当路径很长（本用例 4000 条 × 260 个中文字符）时 r2 文件约 4.29MB，写入成功且无报错，但之后用正确主密码读取得到 `corrupt`，条目全部不可见，用户只看到没有上次实际结果。
- 复现：宿主 AHK 单测 `r2-oversize`：构造 4000 条长中文路径条目生成 r2 并写入，调用 `PreviewActualResultLoad`。证据：`host-audit.log` `oversize_body_chars|1102063`、`oversize_cache_file_bytes|4288492`、`oversize_load_status|corrupt`、`oversize_r2_written_but_unreadable|PASS|... loadStatus=corrupt`。
- 期望 vs 实际：写入前应保证读得回（限制条目路径总大小/截断并标记 truncated，或提高/分块 Parse 上限）；实际写入无保护、读取静默当损坏忽略。
- 根因：`modules/PreviewCache.ahk:186-190` 调 `PasswordVault.Parse`，`PasswordVault.ahk:81` 对拼接后的 base64 设 `StrLen(encoded) > 4000000` 抛错；`src/SmartZip/Tasks.ahk:363-413` 写 r2 前不检查尺寸；`PreviewCache.ahk:103-117` Seal 不限长。
- 建议修法：r2 写入前估算密文规模，超限时减少条目并置 `truncated=1`（或采用分块 data 段/提高读取上限并对 r2 与密码库分别设限）；把「写后必可读」补成单测。

### P3-4 清理预览缓存/裁剪不清理中断残留的 `preview_*.cache.tmp.<pid>` 临时文件
- 现象：隔离缓存目录同时存在 `preview_0000AAAA.cache` 与崩溃/中断残留的 `preview_0000AAAA.cache.tmp.1234`；调用设置页同一入口 `PreviewCacheClear()` 返回 `cleared=1` 并提示「已清理 1 个预览缓存文件。」，但 `.tmp.1234` 仍留在 `PreviewCache` 目录；`PreviewCacheTrim()` 同样只匹配 `preview_*.cache`。
- 复现：宿主隔离单测 `host-helper.ahk trim-tests` 第 6 步。证据：`host-audit.log` `clear_leaves_tmp_residue|cleared=1 tmpLeft=1 tmpName=preview_*.cache.tmp.<pid>`。
- 根因：`modules/PreviewCache.ahk:224`、`248` 只用 `loop files dir "\preview_*.cache"`；写入临时名由 `ui/ArchivePreview/Cache.ahk:189/423` 生成 `file ".tmp." pid`，正常 finally 删除，异常退出后会残留且永不清理。
- 建议修法：`PreviewCacheClear`/`Trim` 额外匹配 `preview_*.cache.tmp.*`（可只清理超过一定时长或非当前进程的残留）；清空提示数量包含这些文件。

### P3-5 达到嵌套展开上限时状态文案仍写「未发现内藏压缩包」，不提示已越限/截断
- 现象：`previewMaxNested=1` 预览含 3 层嵌套的包，`probeLimit` 命中 2 次（`twoA.zip/twoB.zip` 未展开），但最终写进缓存/展示的内藏状态是 `state=none / text=未发现内藏压缩包`，主提示区也只有「预计结构按当前解压设置计算；嵌套包会在后台逐步展开…」，没有任何“达到上限/部分未检查”的提示（`FinishProbe` 的 detail 只发到 `progress` 事件的 detail 字段，客户端 `ShowProbeProgress` 对非 bytes/activity 直接忽略）。
- 证据：VM `ws-nestedcache` t2 原文 `state=none`、`text=未发现内藏压缩包`；`vm-out/summary.log` case D `nNodesLimit1=1 tree1=[one.zip,twoA.zip,twoB.zip]`；代码见 `ui/ArchivePreview/Probe.ahk:293-360`、`668-707` 与 `ui/ToolWindows.cs:984-1004`。
- 根因：`SendEmbeddedResult`（`Probe.ahk:293-360`）只按内藏候选计数 `probeEmbeddedExamined/Checked/Found` 与内藏跳过 map 生成文本，`probeLimit`/`probeSkipBig`/`probeDamaged` 等通用探测计数未进入内藏状态与 `EmbeddedSkipStatusSuffix`；嵌套上限只在 `FinishProbe` 拼给 progress detail。
- 建议修法：`EmbeddedSkipStatusSuffix` 或其调用方把 `probeLimit/probeSkipBig/probeDamaged/probeTruncated` 纳入越限/未检查原因与对象示例；`FinishProbe` 的摘要也应同步进 `hint`，而不是只走被 UI 丢弃的 progress detail。

### 附加代码观察（本轮未单独做 UI 回归，建议补测）
- 手输错误压缩包密码后，内联密码提示行被立即清空：`ui/ArchivePreview/LoadTree.ahk:112-124` 设置 `ShowPasswordEntry("密码未能打开目录，请重新输入。")` 后 `Load` 的 `finally`（`199-200`）因 `this.password != ""` 又发送 `password 0 0 0 ""`，把输入行/提示清掉；用户只能从 `detail` 文本和底部「输入密码预览」按钮看到错误（仍可恢复，影响较小）。建议 `finally` 只在密码已成功/不需要密码时收起，或不要覆盖刚发送的错误提示。

## 2. 已确认正常的关键路径

- **部署包一致性**：部署 exe 与 `Releases\SmartZip_4.15.51` 哈希一致（`994C3BF0...`），版本 `4.15.51 build 166`。
- **r2 密封结果缓存核心链路（现有 24 项回归在部署包上复跑 24/24 PASS，`host-existing-vault-regression.log`）**：
  - 开启保护 + 密码库命中解压加密包 → 仅产生 1 个 `r2` 缓存，磁盘扫描无包内文件名/源路径/压缩包密码/主密码明文；
  - 无凭据 `need-unlock` 不返回 meta；错误主密码 `wrong-password`；正确主密码/会话凭据自动解密读取全量条目；来源/指纹不匹配 `mismatch`；
  - 保护开启且当前未解锁的任务用 `--password` 仍可解压但缓存数 0（绝不退化明文）；未开保护 + 用过密码不写缓存；保护开启 + 未用密码仍写 `r1`；
  - 旧 `r1` 明文兼容；坏 base64/未知头/空文件/篡改密文优雅忽略；`PreviewCacheClear` 清空 r1/r2/t2/v2 四类文件；正数 `maxFiles/maxDays/maxMB` 裁剪正常；主机真实 `PreviewCache` 0→0。
- **正常解压→任务记录→r1 闭环（宿主独立实测）**：隔离 CLI `x` 普通 zip 成功写入 `r1`，缓存条目与输出文件一致，`task=` 与 `SmartZip.log` 任务记录 ID 一致（`host-audit.log` `normal_extract_writes_r1_matching_outputs|PASS`）。
- **保护关闭后的旧 r2（VM 实测）**：显示「上次实际结果已加密保存，但当前密码库保护未开启，无法解密。」，不泄露任何缓存条目，并回落到实时预计结构且提示「不是上次实际解压结果」（`vm-out/summary.log` case G `PASS`，截图 `audit-G-protection-off-r2.png`）。
- **加密包预览缓存隔离（VM 实测）**：加密包 + r2 解锁取消后缓存目录只有 1 个 `r2` 文件，无 t2/v2 明文树/目录缓存、无 token 泄漏（VM 缓存扫描 `ws-dupUnlock|...|r2|plainTokens=False`；`vm-out/summary.log` case E `noLeak=True`）。
- **单文件包装文件夹的预计结构与实际解压一致（VM 实测）**：`pack\only.txt` 无论是否开启「解压到同名文件夹」，预览树与实际解压产物一致（均按单文件规则展开为 `only.txt` 或 `singleFolder\only.txt`）；详见 `vm-out/summary.log` case A 原始实际/预览结构输出（注：A2 行 `FAIL` 是断言脚本比较方式问题——原始 `actualTop=[singleFolder\] actualChild=[only.txt] previewAll=[singleFolder\,only.txt]` 实际一致）。
- **预览窗口关闭清理**：VM 11 组预览会话结束后无残留 `SmartZip/SmartZip.Settings/7z/7zG` 进程，隔离工作区无 `SmartZip-nested-* / SmartZip-open-* / SmartZip-extract-*` 临时目录。
- **设置变更失效的已有覆盖**：`PreviewRulesKey`（`extractToSameNameFolder/nesting/nestingMuilt/exclude*/rename*/deleteExp`）与 `embeddedAuto` 已写入/校验 t2/v2 缓存头（`ui/ArchivePreview/Cache.ahk:71-80,178-180`）；本轮未发现规则变更误命中（未逐条规则排列组合重跑，见缺口）。

## 3. 未覆盖缺口

- 真实大包（GB 级加密 RAR5/ZIP）在部署版上的预览耗时/内存/取消响应未重新实测（按铁律未使用主人真实素材）；本轮仅覆盖小型合成包与既有 `test-preview-auto` 25 项基线（同包哈希）。
- 并发写/竞争（同包多窗口同时预览写 v2/t2、同时 trim/clear）、写缓存过程中断电/崩溃/磁盘满的原子性未做压力测试；只验证了残留 `.tmp` 文件现象。
- 结果缓存「同源不同目标目录」「部分成功任务」「多输出+改名交互」「删除源/复制后产物」只做了代码走查与普通单目标闭环，未逐场景实测。
- r2 解锁取消后关闭再重开（新窗口重新提示一次）未单独 UI 复现；「每窗口每包只提示一次」按代码阅读确认。
- 英文界面只验证了预览窗口普通包一个场景；修复语言参数后，预览内 AHK 动态状态/提示/密码文案是否全部有英文词条需要重新截图全量核对。
- r2 超大清单边界只测了 4.29MB 失败样本，未测阈值附近的截断/分块方案；`previewPasswordBudgetSec/previewPageSize/previewMaxTreeCacheNodes` 变更对 t2 的影响与 P2-4 同类，未分别实测。

## 4. 证据索引

| 证据 | 内容 |
| --- | --- |
| `evidence/audit-4.15.51/host-audit.log` | 宿主隔离：部署包哈希、`PreviewCacheTrim` 0 值三限、多卷指纹、正常 r1 闭环、`.解压中` 键错位、r2 轮换/超大清单、真实 PreviewCache 未触碰 |
| `evidence/audit-4.15.51/host-existing-vault-regression.log` | 现有 `tools/test-result-cache-vault.ps1` 在部署包上复跑 24/24 PASS |
| `evidence/audit-4.15.51/vm-out/summary.log` | VM 实测 11 个 CASE 原始结果（A–J 及缓存未触碰） |
| `evidence/audit-4.15.51/vm-out/console.log`、`harness.log` | VM 运行过程日志 |
| `evidence/audit-4.15.51/vm-out/shots/audit-*.png` | 各复现场景截图（全部合成素材/中性命名） |
| `evidence/audit-4.15.51/harness/host-audit.ps1`、`host-helper.ahk` | 宿主隔离复现脚本与 AHK helper |
| `evidence/audit-4.15.51/harness/audit-ui.ps1`、`ui-common.ps1`、`run-vm-audit.ps1` | VM 界面复现脚本与投递脚本（均使用 `isolate-test-env.ps1`/隔离工作区） |
