# SmartZip 回归测试设计（2026-12-26 重新设计）

旧回归的主要问题不是“用例少”，而是**设计不完整、入口分散、缺少开关/失败/回溯的系统性矩阵**：
过去的 `selftest.ps1` 偏重“格式 + 历史 bug 复现”，大量 UI/预览/通知脚本没有统一入口；脚本各自为政，
没有检查设置键/文档/本地化/许可/测试登记之间的契约；尤其缺少：
- 布局 × 嵌套 × 内嵌 × 分卷 × 密码 × 复制/删源 × 失败的**组合矩阵**；
- 步骤注册/排序/帧栈/提前停止/回溯语义的**引擎单测**；
- 每个设置小开关是否真正写入 ini、重开后保持、并驱动真实主流程的**UI 开关矩阵**；
- 预览自动展开内层/内藏、密码标签布局等交互回归；
- 统一 runner、分层 profile、机器可读汇总、明确 skip 条件。

本文件定义重新设计后的回归体系；测试脚本与 `tools/run-regression.ps1` 一一对应，
`tools/test-settings-contract.ps1` 会强制检查“每个 `tools/test-*.ps1` 都已登记到 runner”。

## 1. 分层设计

| 层 | Profile | 内容 | 是否交互 | 目标 |
| --- | --- | --- | --- | --- |
| L0 契约/静态 | `quick` | `test-pipeline-unit.ps1`、`test-settings-contract.ps1`、`test-pipeline-matrix.ps1`、`test-probe-policy.ps1`、`test-preview-cache-fixes.ps1` | 否 | 引擎语义、设置键/doc/本地化/许可/版本/CLI/runner 登记契约、40 项解压行为矩阵、预览内藏候选/状态文案/缓存清理单测、分卷指纹/缓存上限与旧结果缓存清理/无结果缓存写入；日常改动最快回归 |
| L1 无头核心 | `headless` | `quick` + `selftest.ps1` + `test-detect.ps1` + `test-cli-agent.ps1` + `test-embedded.ps1` + `test-rar-fallback.ps1`(需 WinRAR，否则显式 SKIPPED_PREREQ) + `test-watch-volume-pending.ps1` | 否 | 全格式解压/密码/分卷/预览计划/CLI/detect/内嵌/SFX/下载监视无头链路 |
| L2 交互界面 | `ui` | `selftest-ui.ps1`、`test-preview-auto.ps1`、`test-preview-layout.ps1`、`test-preview-cache-fixes-ui.ps1`、`test-i18n-ui.ps1`、`test-theme-icons.ps1`、`test-about-links-ui.ps1`、`test-cli-reference-ui.ps1`、`test-settings-switches-ui.ps1`、各历史下载监视 UI 页面测试、`test-item280-explorer-refresh.ps1` | 是（桌面会话/STA） | 设置窗口全部页面、开关持久化与真实行为联动、预览（只保留预计解压结构、无视图下拉/旧入口、自动内层/内藏、密码标签与点击复制、树缓存、加密无明文缓存、英文界面）、主题/图标/语言/任务列表/监视记录/资源管理器刷新 |
| L3 通知 | `notify` | `test-item317-watch-copy-notify.ps1`、`test-item318-watch-chain-ui.ps1`、`test-item301-watch-notify.ps1`、`test-item301-watch-notify-ui.ps1` | 是（允许通知） | 下载监视分阶段 toast、完成/复制通知、链路摘要、通知开关，不能静音掩盖 |
| L4 全量 | `full` | `headless` + `ui` + `notify` | 是（VM 桌面） | 发布前/大重构后的完整回归 |
| 真实素材层（独立） | 无（独立受控人工执行） | 按 `docs/realdata-testing.md` 的 checklist 抽测回收站等真实素材（主机无头 CLI + VM `SmartZipTest11` 预览/监视） | 预览/监视用例在 VM 桌面 | 真实形态/真实失败路径抽测与匿名证据沉淀；不并入日常 profile，不参与自动发布门禁 |

> **真实素材层（独立）**：入口、流程与规范见 `docs/realdata-testing.md`，不触发日常 `quick`/`headless`/`ui`/`notify`/`full`，也不参与自动发布门禁。本次 4.15.48（build 163）真实素材定向测试结果与证据见 `evidence/realdata-test-4.15.48/report.md`（摘要见 `docs/realdata-testing.md` §4）。
>
> `tools/test-settings-contract.ps1` 的 manifest 中 `covered-*` 项表示该脚本已作为 U20–U47 等用例被
> `selftest.ps1` 聚合执行，不重复跑；它们仍登记在 runner manifest 中并出现在 JSON 的 `covered` 列表。

## 2. 统一入口与结果

```powershell
# 快速契约/矩阵（主机或测试机均可）
powershell -NoProfile -ExecutionPolicy Bypass -File tools\run-regression.ps1 `
  -Package Releases\SmartZip_4.15.8 -Profile quick -OutDir build\regression-quick

# 测试机完整回归（交互式桌面会话；脚本会串行化/暂停/恢复本机 watcher）
powershell -NoProfile -ExecutionPolicy Bypass -File C:\SmartZipCleanupTest\scripts\run-regression.ps1 `
  -Package C:\SmartZipCleanupTest\pkg -SourceRoot C:\SmartZipCleanupTest\source `
  -Profile full -OutDir C:\SmartZipCleanupTest\out\regression-full
```

- 每个 suite 有独立 `suites\<name>\suite.log`、`suite.err.log` 和子目录；
- 解析 `CASE|...|PASS/FAIL/SKIP|...`；`preview-auto` 解析 `summary.tsv` 的 `ok=True/False`；`embedded` 解析 `E2E-*`/`SLICE-*`；`theme` 解析 `name|PASS/FAIL|...`；
- **即使脚本退出码为 0，只要解析到 FAIL 行或 `ok=False` 也判失败**（防止旧脚本 catch 后仍 exit 0 掩盖失败）；
- 输出 `regression-summary.json`：每个 suite 的 exit/pass/fail/skip/耗时/日志路径与 covered 映射；
- 退出码：任何 suite 失败/超时/缺脚本 = 1；前置依赖缺失（如主机无 WinRAR）记录 `SKIPPED_PREREQ`，不伪装成通过；
- 每个 suite 之间等待 3 秒，避免 watchdog/进程/临时目录交叉影响；VM 中 watcher 测试由
  `Start-SmartZipWatchTestSession` 串行化并在结束后恢复原监视。

## 3. 新增/重设计测试内容

### 3.1 `tools/pipeline-unit.ahk` + `test-pipeline-unit.ps1`（引擎单测）
用 `tools/AutoHotkey64.exe` 直接驱动 `modules/Pipeline.ahk`，不启动 SmartZip：
1. 注册顺序按 `order` 排序，`when=false` 不注册；
2. 洋葱回溯：down 顺序、up 逆序；
3. 子帧深度优先：父帧 down → 子帧完整 down/up → 父帧 up；
4. 多子帧按 `children` 顺序依次完成；
5. `frame.stop` 跳过剩余 down，但已进入步骤的 up 仍执行；
6. 空 down 的 up-only 步骤（`copy-outputs` 模式）仍回溯；
7. 多根帧串联与 `frame.isFinalize` 伪帧作用域。

### 3.2 `tools/test-settings-contract.ps1`（L0 契约）
- 源码 `#Include` 递归可解析（入口、设置面板、预览）；
- `SmartZip.ahk` 版本/build ↔ `info` JSON ↔ exe 版本资源 ↔ README/ini.md/使用说明/Agent/中英文更新说明；
- LICENSE 保留 vvyoko 2022 + HeathCHEN 2026；README/功能说明/使用说明/Agent 保留 MIT 二次开发归属；
- 发布包必需文件、模板 ini 不含真实用户配置、内置 7-Zip ZS 26.05、包内 LICENSE 与源码一致；
- `SettingsWindow.cs` 所有静态控件 key 要么在 `IniStore.ahk` 映射、要么在规则节白名单，且出现在 `ini.md`；
  `IniStore` 所有映射 key 都在 `ini.md`；所有静态中文标签都在本地化资源；所有行为开关至少被一个测试脚本引用；
- `info.commands` 全部出现在 SmartZip-Agent 命令表；
- 所有 `tools/test-*.ps1` 都已登记进 `tools/run-regression.ps1`。

### 3.3 `tools/test-pipeline-matrix.ps1`（40 项无头行为矩阵）
隔离 app/ini/LOCALAPPDATA/TEMP，每个用例检查退出码、输出树、结果 JSON、临时目录无 `SmartZip-*` 残留：
- **布局（16）**：smart 单文件/单文件夹单文件/文件夹多文件/多顶层、direct、archive-name、archive-file-name、folder-name、同名开关开/关、CLI `--layout` 覆盖、嵌套同名只包外层、嵌套文件夹、旧目录/文件冲突编号；
- **嵌套（8）**：`nesting`/`nestingMuilt` 四种组合、`--nested=all` 覆盖、10 层链触发 8 层上限并保留最深包、8 层内正常；
- **内嵌（4）**：`embeddedAuto=1` 伪装 mp4 自动识别；关闭时普通伪装被拒且无产物；`--as-ext=zip` 在关闭时仍可显式解；关闭时已知 zip 仍解；
- **分卷（3）**：选后续卷归一第一卷；缺第一卷明确失败；缺中间卷明确失败，均无产物；
- **密码/目录名密码（5）**：vault 命中成功且结果 JSON 无明文密码；错误密码失败保留源；`addDir2Pass=1` 用目录名作密码成功；关闭失败；
- **删源/复制（4）**：`delSource=1` 整次成功才删源；`copyTo+delAfterCopy` 复制后删除原产物；复制失败保留原产物；`delWhenHasPass` 删除用密码解开的源；
- **规则/混合任务（1+）**：`--exclude-ext`；多输入独立任务与源删除语义（partial/1、好源删、坏源留)。

### 3.4 `tools/test-settings-switches-ui.ps1`（交互式开关矩阵）
- 打开设置窗口，逐一在对应页面/分组切换 12 个关键开关：
  `extractToSameNameFolder`、`nesting`、`nestingMuilt`、`delSource`、`delWhenHasPass`、`extractPrecheck`、`embeddedAuto`、`copyTo`、`delAfterCopy`、`previewCache`、`partSkip`、`watchShowChain`；
  每个都验证“切换即写 ini”和“切回恢复”；
- 关闭/重开设置验证 checkbox 持久化；
- 用真实 CLI 验证 UI 开关驱动主流程：
  - 同名文件夹开启 -> 输出 `multi\a.txt`；关闭 -> 输出 `a.txt` 且无 `multi` 目录；
  - 自动识别关闭 -> 伪装 `.mp4` 失败；重新开启 -> 成功；
- 与 `test-preview-layout.ps1`（布局/RAR5 `.r32` 预览）互为补充。

### 3.5 `tools/test-preview-auto.ps1` 重设计
撤销 4.15.1 的“只读预览收敛”，回归到**后台自动探测内层/内藏压缩包**并保留非交互密码策略：
- `nested-auto-probe`：4 层嵌套（外层/内层密码不同，密码库均命中）自动展开到 `final.txt`/`深层说明.txt`，不弹手动密码框，密码标签显示并复制内层密码，日志含 `source=library` 内层尝试，关闭窗口后临时目录清理为 0；
- `embedded-auto-probe`：`video.mp4` 尾部内嵌加密 ZIP 自动切片/识别/展开 `hidden-secret.txt`，自动命中密码库、标签可复制、无弹窗、关闭后无临时残留；
- `inner-manual-explicit`：内层密码库未命中时后台探测**不弹框**，仅标记需要密码；点「预览内层」才弹手动密码框，验证通过后标签显示内层密码；
- `inner-subitem-extract`：明文嵌套自动展开到 `inner-final.txt` 后可勾选子项提取；
- 其余外层次密码库命中/未知预算/错误密码拒绝/搜索/多选/复制标签测试保留；
- 同时验证密码标签与首行垂直居中（见 `outer-auto` 边界检查与截图）。

### 3.6 历史定向与下载监视
现有下载监视专项（U30–U47、`test-watch-volume-pending.ps1`、通知 toast 等）保留在 `headless`/`notify`：
- 单实例/版本接管、多目录、密码库、事件、记录、状态清理、嵌套、内容识别、保护、独立路径、
  `.解压中` 恢复、in-progress 后缀、嵌套目录事件、分卷等待、复制阶段通知、链路 UI、SFX、嵌套冲突；
- 新增/已有测试共同覆盖 `watchAuto/watchSilent/watchRecursive/watchShowChain/watchNotify*`、
  `extractToSameNameFolder`、`partSkip`、`copyTo/delAfterCopy/delSource` 在监视链路上的行为。

## 4. 开关 → 测试映射（摘要）

| 开关/行为 | 主覆盖 |
| --- | --- |
| extractToSameNameFolder / `--layout` / `--folder-name` | pipeline-matrix 布局 16 项、settings-switches-ui、selftest F01–F06、preview-layout |
| nesting / nestingMuilt / `--nested` | pipeline-matrix 嵌套 8 项、selftest 嵌套用例、settings-switches-ui |
| embeddedAuto / `--as-ext` | pipeline-matrix 内嵌 4 项、settings-switches-ui、selftest C14*、preview-auto |
| partSkip / 分卷归一 | pipeline-matrix 分卷、watch-volume-pending、selftest 分卷用例 |
| delSource / delWhenHasPass / copyTo / delAfterCopy | pipeline-matrix 删源/复制 4 项、item317 无头/通知、settings-switches-ui |
| addDir2Pass | pipeline-matrix 目录名密码、settings-contract 引用 |
| extractPrecheck | settings-contract、settings-switches-ui、selftest 预检 |
| previewCache / 预览 | preview-auto、preview-layout、preview-cache-fixes、preview-cache-fixes-ui、selftest U25、settings-switches-ui |
| watchShowChain / 监视通知 | item318 无头/UI、item317 copy notify、item301 notify、preview/监视 UI 测试 |
| watchAuto/watchSilent/watchRecursive 等 | selftest U30–U47、watch-volume-pending、监视 UI 测试、通知测试 |
| Pipeline 注册/回溯 | pipeline-unit、pipeline-matrix、settings-contract |

## 5. 隔离、夹具与跳过规则
- 只用合成夹具/合成密码；不读取主人真实压缩包内容、密码库、配置值；每个测试使用独立
  out 工作区/`LOCALAPPDATA`/`TEMP`；运行后清理合成临时文件；所有 `tools/test-*.ps1`、`selftest*.ps1`、`run-regression.ps1` 通过 `tools/isolate-test-env.ps1` 统一隔离 `LOCALAPPDATA`/`TEMP`，**测试不得写真实预览缓存**（`%LOCALAPPDATA%\SmartZip\PreviewCache`），测试前后真实缓存文件数/内容应保持不变；`PreviewCacheTrim` 仅在隔离目录验证；
- 下载监视测试必须经 `watch-test-session.ps1` 串行化并暂停/恢复真实 watcher；
- 需要交互桌面的测试必须在 Win11 测试机 `SmartZipTest11` 的交互式任务中运行，不在主人当前桌面跑全量；
- 明确前置依赖：`test-rar-fallback.ps1` 需要 WinRAR `Rar.exe`，缺失时 runner 记 `SKIPPED_PREREQ`；
  其他跳过必须来自脚本内的真实环境条件（如固定 RAR5 夹具无需 WinRAR）；
- 禁止“catch 后 exit 0”掩盖失败：runner 独立解析日志计数；后续脚本统一输出 `CASE|name|PASS/FAIL|detail`。
- 测试删源不得污染真实回收站：`delSource`/删源类用例只在隔离目录/VM 或合成小夹具上运行，测试负责只清理自己产生的回收站项，不得清空回收站；发现回收站被污染记为流程问题。自 4.15.49 起所有测试脚本顶部统一设置 `SMARTZIP_TEST_PERMANENT_DELETE=1`，产品删源/回收辅助函数在测试模式下永久删除；`test-pipeline-matrix.ps1` 新增 `test_del_source_fixtures_not_in_recycle_bin` 断言本次隔离目录无回收站残留。
- 真实素材测试使用隔离副本与匿名证据：只复制代表样本到隔离目录、原件只读，报告/证据只含中性编号与计数/大小/哈希/耗时等元数据，流程见 `docs/realdata-testing.md`；大素材不重复拷贝/解压。

## 6. 已知验证基线
- 4.15.7（build 122）首次注册式步骤/帧栈重构的基线回归：selftest 223 PASS / 0 FAIL / 13 SKIP，
  UI 26/26、preview-auto 21/21、定向测试全过。
- 4.15.8 完成后，重新按本设计执行 `quick`/`headless`/`ui`/`notify`（或 `full`）；结果写入
  `evidence/release-4.15.8/` 和 `docs/cleanup-conservative.md`。具体 pass/fail 以该次 JSON 汇总为准。
- 4.15.48（build 163）真实素材定向测试基线（匿名报告与证据见 `evidence/realdata-test-4.15.48/report.md`，流程见 `docs/realdata-testing.md`）：
  - 同包 `quick` 重跑 81/81 PASS（pipeline-unit 9、settings-contract 31、pipeline-matrix 41），与既有 `quick-summary.json` 一致；
  - 真实文件夹（34 文件/539,031,808B）zip 往返全文件树哈希一致，冲突自动编号与 `direct`/`archive-file-name` 布局通过；
  - 真实 SFX（308MB）在 VM 预览（约 4s 打开、显示加密/密码标识、可正常关闭无残留）与隔离下载监视（按内容识别、加密无密码干净失败、源保留、无 `.解压中` 残留、写入 state/record）通过；
  - 发现产品问题 P1–P5 与流程问题 P6（P1 detect 目录入参报错、P2 MP4+ZIP64 复合 list 失败、P3 浏览器 `(01)` 分卷命名/仅主卷缺卷提示、P4 原生 RAR5 `embedded` 误报与大文件内嵌扫描耗时、P5 `--as-ext` 与默认行为不一致、P6 历史 `delSource` 回归污染真实回收站 311 项），详见 evidence 报告；
  - 缺口用例（后续修复时应补进 `headless` 合成夹具）：`detect` 目录入参、MP4+ZIP64 复合 `list`（及预览）、浏览器 `(01)` 分卷命名与仅主卷缺 `.z01` 提示、原生 RAR5 `embedded=false`、`--as-ext` 与默认行为一致性；另 >4GB 新建 zip64、3–4GB 大包 VM 预览/watcher、以及加密/RAR5/分卷真实成功解压仍为空缺，继续由合成夹具与后续专项覆盖。
  - 4.15.49（build 164）已修复 P1–P5 产品问题与 P6 测试删源回收站污染，合成回归用例补入 `test-detect.ps1`、`test-cli-agent.ps1`、`test-pipeline-matrix.ps1`；修复与部署证据见 `evidence/release-4.15.49/`。真实大包加密成功解压、>4GB 新建 zip64、VM 大包预览/watcher 等缺口仍保留。
  - 4.15.50（build 165）预览内藏候选收窄（数据/安装器/系统/Office/EPUB 容器不再逐条解出扫描，SFX 仍按 PE+overlay 识别）、解出失败按超时/解出失败/解密失败/无法读取分类并按源包体积放宽固实包超时、状态文案去重及中英文同步、`PreviewCacheTrim` DateDiff 参数修复；新增 `test-probe-policy.ps1`（已登记 quick/headless/full）与 `test-embedded`/`test-detect`/`test-preview-auto` 合成用例，证据见 `evidence/release-4.15.50/`。
  - 4.15.51（build 166）开启密码库保护时缓存加密/用过密码任务的「上次实际结果」为 r2 密封格式（复用 `PasswordVault.Seal/Open` 的 PBKDF2 + AES-256-GCM），未开保护仍不写明文缓存；预览自动/提示解锁后显示、取消给出解锁引导、损坏/错密码优雅忽略、旧 r1 兼容、r1/r2 统一 trim；新增 `test-result-cache-vault.ps1`（quick/headless/full）与 `test-result-cache-vault-ui.ps1`（ui/full），证据见 `evidence/release-4.15.51/`。
  - 4.15.52（build 167）修复 4.15.51 复查确认的 12 项预览/缓存/上次实际结果问题：watcher `.解压中` 结果缓存原路径键、分卷整组指纹、缓存上限 0=不限制、t2 探测设置入头与不完整树不缓存、预览英文界面、多源切换视图/按钮状态、r2 绑定 vault id 与轮换失效、包内目录预览内层、取消 r2 解锁不重复弹框、超大 r2 写入前裁剪与 Parse 逐行扫描、清理残留 `.tmp.<pid>`、嵌套上限状态文案；新增 `test-preview-cache-fixes.ps1`（quick/headless/full，26 CASE）与 `test-preview-cache-fixes-ui.ps1`（ui/full，10 CASE），证据见 `evidence/release-4.15.52/`。
  - 4.15.53（build 168）按主人决定移除预览「包内目录」「上次实际结果」两个视图与入口，只保留「预计解压结构」（不再显示视图下拉框，改为不可下拉标题标签）；移除 `RecordTaskResult` 结果缓存 r1/r2 读写、密码库解锁/重试弹窗与 `PreviewActualResult*` 低层函数，删除 `test-result-cache-vault.ps1/.ahk`、`test-result-cache-vault-ui.ps1`，改写 `test-preview-cache-fixes.ps1/.ahk`（分卷指纹、缓存上限、清理/裁剪含旧 r1/r2/t2/v2、解压不写结果缓存、状态/词条）与 `test-preview-cache-fixes-ui.ps1`（单一预计结构、无下拉/旧入口、多源切换、内层预览、全选/解压选中、树缓存写入/失效/复用、英文、加密包无明文/无结果缓存、多卷失效），保留 `tools/test-vault-fixture.ahk` 供受保护密码库合成夹具使用；证据见 `evidence/release-4.15.53/`。
  - 4.15.54（build 169）修复 4.15.52 第二轮真实素材报告问题：新增 `test-4.15.54-fixes.ps1`（quick/headless/full，13 CASE：仅主卷缺 `.z01`（含 EOCD 磁盘号=0 跨卷结构）的 detect/plan/list/x、真实浏览器重命名分卷仍归组、完整单包+无关 `.z01` 不误归组、无参数 exit 2+stderr、锁定源/目录入参/不可写输出文案、缓存 `.tmp` 失败路径清理、陈旧临时目录安全回收）；新增 VM `test-preview-password-ui.ps1`（ui/full：英文加密预览密码提示与密码弹窗 CJK=0、关闭加密预览回收宿主+密码弹窗、普通预览关闭回收）；更新 `test-settings-switches-ui.ps1` 覆盖删除源压缩包三选一单选、旧配置 1+1 显示 ② 不改写 ini、`delIntermediate` 独立开关；证据见 `evidence/release-4.15.54/`。
  - 4.15.55（build 170）下载监视系统通知点击直达任务列表：新增 `test-settings-deeplink.ps1`（quick/headless/full，宿主纯函数 + 契约：`--task-list` 参数解析、设置页键/启动参数占位/管道 `navigate` 字段、`SmartZip.NavigateTaskList` 注册消息与 C# 页面切换、0x404/NIN_BALLOONUSERCLICK、隐藏通知宿主队列/持久化/更新锁退出）与 VM `test-settings-deeplink-ui.ps1`（ui/full：首帧直达任务列表不闪主页、已打开最小化恢复置前切页且单窗口、正常启动仍主页、真实点击通知中心卡片打开任务列表、watcher 退出后点击旧通知仍可打开、watcher 未运行时深链可用、测试静音不启动宿主）；证据见 `evidence/release-4.15.55/`。
  - 4.15.56（build 171）修复 4.15.55 第三轮真实素材报告 O1/O2/O4（O3 CLI 英文保留现状）：`test-detect.ps1` 新增 4 个快速拒绝/保持改后缀 zip 用例（32MB 孤儿 `.z01` PK\x07\x08 起头同目录完整主卷/孤立缺主卷/损坏 `.partN.rar` `.7z.001`/完整改后缀 `.z01`，以及 `x` 快速失败无产物），`test-embedded.ps1` 新增 `orphan_split.z01` `split-part` 用例；`test-preview-cache-fixes-ui.ps1` 中文/英文用例新增 Tree 控件 `AutomationProperties.Name` 断言（`预计解压结构` / `Planned extraction structure`，无 `Archive contents`/`压缩包目录`）；`test-preview-cache-fixes.ahk` 将 `压缩包目录` 列入旧词条移除断言；`test-preview-password-ui.ps1` 启动前清空剪贴板、窗口定位限定工作区进程、分别等待密码库无可用/弹窗未命中两分支并保留诊断，修复顺序跑 P4 因前序套件剪贴板残留导致分支变化的 flake；证据见 `evidence/release-4.15.56/`。

- 4.15.57（build 172）设置页删除源/中间压缩包改为总开关 + 保留粒度：`tools/test-settings-switches-ui.ps1` 更新（26 CASE：总开关/两个保留选项互斥与映射、旧 1/1 与 0/1 显示且不改写 ini、说明文字完整显示、原有开关矩阵与行为联动）；`tools/test-i18n-ui.ps1` 覆盖新增中英词条；`ui/LocalizationStrings.ahk` 由 `tools/update-localization.ps1` 重建；VM 同阶段用 4.15.56 旧包与 4.15.57 新包截取中/英文设置区域截图核对，证据见 `evidence/release-4.15.57/`。
