# SmartZip 4.15.51（build 166）加密保存「上次实际结果」缓存、验证与部署证据

- 日期：2026-12-27
- 分支：`HeathCHEN/cleanup-conservative`（基线 `cb35c66` 4.15.50 / build 165）
- 目标：开启密码库保护时，加密/用过密码的解压任务也缓存「上次实际结果」，且缓存以密码库机制密封保存；读取/展示时自动或提示解锁，不泄露明文。
- 被测/发布包：`Releases\SmartZip_4.15.51`
  - `SmartZip_4.15.51.zip` SHA-256：`E4F60A7D64781FC52DB676E33A8AFA7EA036ACE6BE2251B0B55CA66E36775EB5`
  - `SmartZip.exe` SHA-256 `994C3BF0870C8147FE1210BF8912B13772FE9B3064482A3D5988AB9D4E565C33`（FileVersion 4.15.51.0 / ProductVersion 4.15.51）
  - `SmartZip.Settings.exe` SHA-256 `996DB5D214DA45BFFCA09232C38E1B475C9ED1C6512929D20E88790C5DFA19D6`
  - `Contextmenu.exe` SHA-256 `B0AA467084A206BA0063E55677FE8ECB00D237B4CB1B38AD719230F7B8C54736`（保持 3.5.0.0 / 4.15.0）
- 所有测试使用隔离目录/合成密码库/合成主密码/合成加密包；未读取主人真实密码库、真实压缩包、真实配置或真实 PreviewCache。

## 1. 旧行为 / 新行为

| 场景 | 旧行为（4.15.50） | 新行为（4.15.51） |
| --- | --- | --- |
| 未开密码库保护 + 用过密码的任务 | `RecordTaskResult` 直接 return，不写缓存 | 维持原状：不写缓存 |
| 开启密码库保护 + 用过密码的任务 | 同样直接 return，不写「上次实际结果」缓存 | 成功/部分成功后写 **r2 密封缓存**；使用当前解锁的密码库凭据密封；本次无可用凭据（如未解锁且未记住）时跳过写入，绝不回退明文 |
| 开启密码库保护 + 未用密码的任务 | 写 r1 明文缓存 | 维持原状 r1（不扩大改动面） |
| r1 旧缓存 | 按 r1 明文读取 | 继续兼容读取（`path=`/`hash=` 校验后解析条目） |
| r2 缓存读取 | 无 | 当前会话已解锁（本进程凭据或 `restart` 记住凭据）自动解密显示；未解锁弹出「SmartZip - 解锁密码库」提示，输错可重试，取消后不显示缓存并在界面提示「上次实际结果已加密保存，解锁密码库后可查看。」 |
| 解密失败/损坏/篡改/来源或指纹不匹配 | 无 | 优雅忽略，不崩溃、不返回任何条目/文件名；不当作明文命中 |
| `PreviewCacheTrim` | 清理 `preview_*.cache` | 同一文件名规则，r1/r2 统一按 maxMB/maxDays/maxFiles 清理 |
| 「清理预览缓存」 | 删除全部 `preview_*.cache` | 仍走 `PreviewCacheClear` 删除全部 `preview_*.cache`（覆盖 r2 结果缓存与任何树/目录缓存），清理后无其他缓存/内存路径恢复旧结果 |
| 没有可用「上次实际结果」时的提示 | 默认落到「预计解压结构」 | 仍默认落到实时计算的「预计解压结构」，但提示区明确说明「当前为按当前设置实时计算的预计解压结构，不是上次实际解压结果。」（包内目录视图类似说明） |

### 缓存格式与加密复用

- `r1`（明文，兼容保留）：
  `r1` / `path=<CacheEncode>` / `hash=<fingerprint>` / `task=` / `time=` / `rules=` / `truncated=` + `D|F<TAB>...` 条目行。
- `r2`（密封）：
  ```
  r2
  hash=<源包指纹 SHA-256>
  [passwordVault]
  version=1
  mode=<ask|restart>
  data1=<base64 分块>...
  ```
  其中 `[passwordVault]` 块直接由现有 `PasswordVault.Seal` 生成（PBKDF2-HMAC-SHA256 600000 次 + AES-256-GCM，16 字节盐/12 字节随机 nonce/16 字节认证标签，AAD=mode）；r1 正文（含源路径、任务号/时间/规则和包内文件名清单）整体作为密文内容。`PasswordVault.Seal` 每次随机 nonce，同一内容两次密封结果不同；不硬编码密钥、不把主密码/派生密钥写盘。r2 文件仅保留版本号、指纹 hash 和密文块，磁盘无源路径/包内文件名明文。
- 匹配仍按「源包路径 + 指纹」：缓存路径仍由 `PreviewCacheFile(source,"result",hash)` 计算；r2 解密后再校验正文 `path`/`hash` 与预期一致，不一致返回 `mismatch` 忽略。
- 读取 r2 时如当前会话凭据与该缓存密封盐不一致（例如密码库轮换），返回 `need-unlock` 重新提示主密码；错误主密码返回 `wrong-password`；无凭据不返回 meta/entries。

### 预览树/目录缓存评估（按原 spec 第 5 条）

- 目录缓存（`ReadCache`/`WriteCache`，v2）：`WriteCache` 在 `listing.encrypted` 时直接拒绝写入；`ReadCache` 读到 `encrypted=1` 的旧文件会删除并忽略。
- 展开树缓存（`ReadTreeCache`/`WriteTreeCache`，t2）：`WriteTreeCache` 在 `this.encrypted || this.password != "" || this.recentPasswords.Length || this.archivePasswords.Count` 时拒绝写入；`ReadTreeCache` 丢弃旧 t1 与 `encrypted=1` 的 t2。
- 因此无论保护开启还是未开启，加密/用过密码的包目前都不会写目录/展开树缓存（磁盘无包内文件名明文，也不会写缓存状态/密码）；开启保护时只写 r2 密封「上次实际结果」，未开保护维持不写明文树缓存与不写结果缓存。本轮未改树/目录缓存结构（原 spec 允许范围过大时优先完成「上次实际结果」）；后续若要让加密包也命中树缓存，建议按同一 r2 思路新增密封 `t3`/`v3`，在密码阶段验证通过后再解密/命中，避免缓存跳过密码阶段。加密包预览后缓存目录只有 r2 结果缓存（保护开）或为空（保护关），已由 VM 用例扫描验证。

### 附带修复：预览解锁后复用本次密码库凭据

- `PasswordRuntime.UnlockTaskPasswordLibrary` 优先复用本进程已解锁且 `Matches` 当前密码库的 `vaultCredential`，避免预览中先为 r2 缓存输入一次主密码、进入密码阶段又重复弹解锁框；预览缓存解锁成功也会把凭据写回 `zip.vaultCredential`（`restart` 模式按既有规则记住）。

## 2. 主人反馈核对（4.15.51 收尾）

1. **4.15.50 现象根因**：4.15.50（及 build 87 起安全加固）对 `passwordUsed` 的任务结果不写缓存，所以打开加密包预览时没有「上次实际结果」，默认落到「预计解压结构」；该结构是用密码库密码现场列包内条目/按规则算出来的（条目少所以秒开），不是缓存，因此清理预览缓存不影响它。4.15.51 在**开启密码库保护**且用密码解压成功后写 r2 封存结果，下次打开同一包预览在已解锁会话自动解密并默认显示「上次实际结果」（`ui_protected_extract_r2_cache_preview_defaults_to_last_actual_result` 覆盖：真实合成解压 → 生成 r2 → 打开预览无解锁框 → 默认「上次实际结果」且显示上次解压产物提示）。**前提**：主人当前实际配置是外部明文密码库（保护未开启，外部明文模式不能开启保护），所以 4.15.51 的加密结果缓存仅在开启密码库保护后生效；保护未开启时仍按原行为不写 `passwordUsed` 缓存，继续显示实时「预计解压结构」。
2. **清理预览缓存**：设置页 `ClearCache()` 调用 `PreviewCacheClear()`，遍历 `PreviewCacheDir()\preview_*.cache` 删除全部文件；r2 结果缓存沿用同一 `preview_<CRC>.cache` 命名，任何树/目录缓存也在同一目录同一模式。缓存读取每次 `Load()` 都先重置 `lastResult`/提示并从磁盘读，无进程内或第二缓存路径恢复旧结果。验证：AHK 单测创建 r1/r2/t2/v2 四个 `preview_*.cache`，`PreviewCacheClear` 返回 4 且剩余 0；VM UI 用例在真实 r2 结果缓存生成后调用同一 `PreviewCacheClear` 入口删除（`ui_clear_preview_cache_removes_r2_result_cache` PASS），重新打开同一包不再显示旧结果（见下条）。
3. **树/目录缓存**：见 §1 评估——开启保护时加密/用过密码的包仍不写目录/展开树缓存（未实现密封树缓存，避免范围过大/绕过密码阶段），因此磁盘不会出现包内文件名明文，也不会出现明文密码；未开启保护维持不写明文树/目录缓存。验证：`ui_protected_preview_writes_no_plaintext_tree_or_listing_cache`、`ui_protected_encrypted_preview_after_clear_writes_no_plaintext_tree_cache`、`ui_unprotected_encrypted_preview_no_plaintext_tree_cache_and_live_wording` 均对隔离缓存目录做文件清单+UTF-8/UTF-16LE 明文 token 扫描，结果无明文且无 t2/v2 缓存（保护开时仅 r2 结果缓存，清理后/保护关时为 0 个缓存文件）。
4. **无可用上次实际结果时的文案**：新增两条本地化提示（已入 `ui/LocalizationExtra.tsv` 并重建 `ui/LocalizationStrings.ahk` 1099 条）：`当前为按当前设置实时计算的预计解压结构，不是上次实际解压结果。` / `当前为实时读取的包内目录，不是上次实际解压结果。`；无 `lastResult` 时在预览提示区显示，避免被误当成上次结果。VM 用例 `ui_after_clear_shows_live_projected_structure_with_clear_wording` 与 `ui_unprotected_encrypted_preview_no_plaintext_tree_cache_and_live_wording` 验证清理后/未开保护时显示该文案且不出现「上次实际解压产物」提示（截图 `ui-shots/ui-e2e-live-projected-structure.png`、`ui-unprotected-live-structure.png`）。
5. **隔离前提**：全部新测试只使用隔离 LOCALAPPDATA/TEMP 的「保护开启」与「保护未开启」两种合成配置，未触碰主人真实密码库、真实配置、真实压缩包或真实 PreviewCache；真实 PreviewCache 前后计数 0→0。

## 3. 改动文件

- 产品：`modules/PreviewCache.ahk`（r2 生成/解析/校验/解锁状态函数 `PreviewActualResultText/Seal/ParseBody/Load`）、`src/SmartZip/Tasks.ahk`（`RecordTaskResult` 按保护状态写 r1/r2 + `TaskResultVault/TaskResultVaultCredential`）、`src/SmartZip/PasswordRuntime.ahk`（复用已解锁凭据）、`ui/ArchivePreview/Cache.ahk`（`ReadActualResult/UnlockedVaultCredential/UnlockActualResultCache`）、`ui/ArchivePreview/Core.ahk`、`ui/ArchivePreview/LoadTree.ahk`（解锁提示/占位/提示条 + 实时预计结构/包内目录提示）、`ui/LocalizationExtra.tsv`、`ui/LocalizationStrings.ahk`（6 条中英文提示，1099 条）。
- 版本/文档：`SmartZip.ahk`（4.15.51 / build 166 / 4.15.51.0）、`README.md`、`ini.md`、`packaging/使用说明.txt`、`packaging/SmartZip-Agent.md`、`packaging/功能说明.md`、`packaging/更新说明.txt`、`packaging/ReleaseNotes.en.txt`、`docs/cleanup-conservative.md`、`docs/regression-test-plan.md`。
- 测试：新增 `tools/test-result-cache-vault.ahk`、`tools/test-result-cache-vault.ps1`（登记 quick/headless/full）、`tools/test-result-cache-vault-ui.ps1`（登记 ui/full）；`tools/run-regression.ps1`。
- 证据：`evidence/release-4.15.51/*`（含 `deploy-4.15.51.ps1`、`disk-scan.txt`、`ui-shots/*`）。

## 4. 测试结果（宿主 + Win11 VM SmartZipTest11，均为隔离环境）

- 宿主 `run-regression.ps1 -Profile quick`：**5 suites / PASS=117 / FAIL=0 / SKIP=0**（pipeline-unit 9、settings-contract 31、pipeline-matrix 42、probe-policy 11、新增 result-cache-vault 24），见 `quick-run.log`、`quick-summary.json`。
- 新增 `test-result-cache-vault.ps1`（宿主，隔离 LOCALAPPDATA/TEMP）：**24/24 CASE PASS**，含：
  - 合成密码库（mode=restart，remember 当前会话凭据）+ 合成加密 7z（`-mhe=on`）静默解压成功 → 生成唯一 r2 结果缓存；磁盘二进制/UTF-8/UTF-16LE 扫描无包内文件名、源包名、主密码、压缩包密码明文；解锁后读出完整条目（见 `result-cache-vault-summary.log`、`disk-scan.txt`）。
  - 开启保护但当前会话未解锁时用 `--password` 仍可解压，但缓存数 0（绝不写明文回退）。
  - 未开启保护时用过密码的任务缓存数 0；开启保护但未用密码的普通任务仍写 r1。
  - AHK 单测：r2 无明文/随机 nonce；无凭据 `need-unlock`（无 meta）；错主密码 `wrong-password`；正确主密码读全量 meta+条目；会话凭据自动解密；来源/指纹不匹配 `mismatch`；旧 r1 明文兼容；损坏（坏 base64/未知格式/空文件/篡改密文）优雅忽略；`PreviewCacheTrim` 对 r1/r2 混合缓存按 maxFiles=3 正常裁剪；`PreviewCacheClear` 删除 r1/r2/t2/v2 四个 `preview_*.cache` 后剩余 0；真实 PreviewCache 前后计数 0→0。
- `test-cli-agent.ps1`：**10/10 PASS**（info version=4.15.51 build=166），见 `cli-agent-summary.log`。
- `test-vault-priority.ps1`：**4/4 PASS**（密码库优先/试错续跑未回归），见 `vault-priority-summary.log`。
- VM `SmartZipTest11`（`tester` 交互桌面，独立隔离根）：
  - 新增 `test-result-cache-vault-ui.ps1`：**10/10 CASE PASS**，见 `result-cache-vault-ui-harness.log` 与 `ui-shots/*.png`：
    - 加密结果缓存落盘为 r2 且不解密不显示；
    - 打开加密包预览先弹「SmartZip - 解锁密码库」并显示「上次实际结果已加密保存…」引导，解锁前树/文本无缓存文件名；输错主密码重试提示「解锁密码不正确…」；输入正确主密码后自动用同一凭据解除压缩包密码阶段（无额外密码框）并显示「上次实际结果」缓存条目；
    - 取消解锁：不显示缓存条目，界面保留解锁引导提示；
    - `restart` 模式当前会话已 Remember：不弹解锁框，自动解密显示缓存结果；
    - **真实合成解压 → r2 → 预览默认「上次实际结果」**（无解锁框、显示上次解压产物提示、预览前后缓存目录只有 r2 且无明文树/目录缓存）；
    - **清理缓存**（同一 `PreviewCacheClear` 入口）删除 r2 结果缓存后剩余 0；重新打开同一加密包不再显示旧结果，而显示实时「预计解压结构」并明确提示「不是上次实际解压结果」；清理后该加密包预览仍不写明文树/目录缓存；
    - **未开启保护**的加密包预览同样显示实时「预计解压结构」+「不是上次实际解压结果」提示，缓存目录 0 个 `preview_*.cache`、无明文树/目录缓存。
  - `test-preview-auto.ps1`：**25/25 ok=True**（`preview-auto-summary.tsv`、`preview-auto-summary.json`、`preview-auto-harness.log`）。说明：开发过程中此前一次运行出现过既有 UI 自动化时序波动（非本次改动路径），最终构建复跑 25/25 全绿。
  - `test-preview-layout.ps1`：**5/5 PASS**（`preview-layout.log`）。
- 隔离核对：所有新增测试入口均调用 `tools/isolate-test-env.ps1` 的 `Initialize-TestIsolation`，LOCALAPPDATA/TEMP/TMP 指向本次隔离根；`test-result-cache-vault.ps1` 核对真实 `%LOCALAPPDATA%\SmartZip\PreviewCache` 文件数前后 0→0。合成测试使用 HKCU 易失会话缓存键 `Software\SmartZip\PasswordVaultSession-v1` 下随机合成 vault id 的临时值来模拟「当前会话已解锁」，结束时用 `forget-vault` 删除该合成值；不接触真实密码库段/真实 vault id 的值。

## 5. 部署校验（`F:\系统软件\SmartZip`）

见 `deploy-pre.txt`、`deploy-stop.log`、`deploy-run.log`、`deploy-verify.txt`、`deployed-info.json`、`watch-log-after-tail.txt`：
- 部署前优雅关闭：原 watcher PID 55196 关闭，`AFTER remaining=0`；部署前没有遗留可见预览/设置窗口。
- 备份：`F:\系统软件\SmartZip\backup_before_4.15.51_20261227_153101`（备份 ini SHA-256 与部署前一致 `E6CA0B7AB1E31117BC3115E6D1E64CD6571E68599CB62C5970BF4A9D2BB7DABF`）。
- 部署文件与发布包逐文件 SHA-256 一致（`SmartZip.exe` `994C3BF0...`、`SmartZip.Settings.exe` `996DB5D2...`、`Contextmenu.exe` `B0AA4670...`、README/ini/功能说明/SmartZip-Agent 全部 `package_match=True`）。
- 版本：`SmartZip.exe` FileVersion 4.15.51.0 / ProductVersion 4.15.51；`info --result` exit=0，version=4.15.51 build=166 buildTime=2026/12/27 15:30:00；Contextmenu 保持 3.5.0.0 / 4.15.0。
- 主人 `SmartZip.ini` 逐键核对：key count 129→129，无缺键/新增键，无键值变化（`owner_ini_changed_keys=`，`temp|version` 已为 166）；未改其他配置值。
- watcher 恢复：PID 26916（alive=True，`mode=realtime realtime=2 polling=0 degraded=`），`watch-state.txt`/`watch-records.txt` SHA-256 部署前后完全一致；部署目录进程仅 1 个 watcher、可见窗口 0。
- PreviewCache 真实文件数部署前后 0→0；现有 7-Zip/Assets/SmartZipShell 未改动。
- 编译产物标记核对：`SmartZip.exe` 含 `PreviewActualResultLoad`(3)、`PreviewActualResultSeal`(2)、`PreviewActualResultText`(2)、`TaskResultVaultCredential`(2)、`PreviewActualResultParseBody`(3)、`PreviewCacheTrim`(5)；`SmartZip.Settings.exe` 含 `SmartZip 4.15.51` 与新提示词条。

## 6. 遗留/风险

- 若创建 r2 缓存后又关闭密码库保护，或修改/轮换密码库主密码（盐变化），旧 r2 缓存无法用当前密码库自动解密：预览会优雅忽略并提示/不显示，不会泄露；缓存最终由 `PreviewCacheTrim` 按上限淘汰。当前不会在预览中提供「用旧主密码单独解旧缓存」入口。
- 开启保护但没有可用密码库凭据（例如跳过解锁后手动/`--password` 解压）时直接跳过 r2 写入，不落明文也不在收尾阶段弹解锁框；这是有意的安全取舍，后续如需缓存需在任务开始/解锁阶段保证凭据可用。
- 未用密码的任务在开启保护时仍维持旧的 r1 明文结果缓存（本次按「未用过密码维持现状」最小改动）；若要求保护开启时所有结果缓存都密封，可后续统一把非密码任务也切到 r2 路径。
- 预览目录/展开树缓存对加密/用过密码的包仍不缓存（保护开/关均不写明文，见 §1 评估）；后续可按 r2 同一加密/解锁机制扩展 `t3/v3`（需确保不跳过密码阶段）。
- r2 复用 `PasswordVault.Parse` 的 4MB base64 上限；结果条目上限 4000 通常远低于该值，但极端超长路径清单若超过上限，读取会被当作损坏忽略（不崩溃），后续可加写入前大小保护或分块格式。
- 主人当前实际配置是外部明文密码库（保护未开启，外部明文模式不能开启保护）；本版加密缓存仅在开启密码库保护后生效。
- VM `test-preview-auto.ps1` 既有 UI 自动化偶发时序波动；本次最终构建 25/25 全绿，复跑结果已留档。
