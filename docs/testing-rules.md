# SmartZip 测试约定

本文件记录团队在 SmartZip 上做验证时的硬性约定。与个人习惯冲突时以本文件为准。

## 1. 真实用户数据

- **不得读取真实用户密码、密码库内容做测试。**
  - 解锁/加密类测试一律使用**合成密码**和**独立加密夹具**（自己用 7-Zip/UnRAR 等生成的包）。
  - 确需用真实密码验证时，必须先征得主人明确同意；测试中只允许在进程内存里使用，不写入命令行、环境变量、日志、ini、缓存、报告或提交；测试后不得扩散、不得再次读取。
  - 测试结束核对：日志、ini、工作区日志、报告、命令行均不含明文。
- 不读取或输出真实压缩包内容、文件清单、密码库路径值做展示；需要时只用哈希/元数据判断。
- 测试产生的临时文件放隔离目录，结束后清理；不修改源包、不把探测结果写入真实预览缓存或旧结果缓存。
- **真实素材（回收站等）测试以主人明确同意为前提，流程见 `docs/realdata-testing.md`**：原件一律只读（不修改、不移动、不从回收站恢复或改名），只使用复制到隔离目录的中性命名副本；测试报告与证据必须匿名化，只保留中性编号与计数/大小/哈希/耗时/状态等元数据，不得出现真实标题、原文件名、包内清单、内容或截图；结果 JSON/日志含真实路径或清单时只提取中性字段，不整份入库。
- **不得把测试夹具删进真实回收站**：`delSource`/删源类测试必须使用隔离目录/VM 或可自清理的合成小夹具，测试负责只清理自己产生的回收站项，不得清空回收站；不得对真实素材大副本启用删源。测试脚本统一设置 `SMARTZIP_TEST_PERMANENT_DELETE=1`（见各 `tools/test-*.ps1` 顶部与 `tools/run-regression.ps1`），产品在测试专用删除模式下把删源/回收操作改为永久删除，不改变主人正常使用时的回收站行为；`test-pipeline-matrix.ps1` 会校验本次测试隔离目录没有回收站残留。运行 quick/headless 后回收站项数应与运行前一致。历史测试残留（如 4.15.52 实测残留 81→53 项）只记录数量与来源分布，不代为批量清理/恢复；真实素材统计把 0–1 万字节且位于盘符根目录、删除时间聚集的 zip 标为存疑而非真实素材。
- 大素材不重复拷贝/解压：只抽测代表样本，控制磁盘与时间占用，测试后及时清理大产物与隔离副本。
- **测试不得写真实预览缓存**：所有 `tools/test-*.ps1`、`tools/selftest*.ps1`、`tools/run-regression.ps1` 入口统一调用 `tools/isolate-test-env.ps1` 的 `Initialize-TestIsolation`，把 `LOCALAPPDATA`/`TEMP`/`TMP` 指向隔离目录；测试里的 SmartZip.exe 不得向真实 `%LOCALAPPDATA%\SmartZip\PreviewCache` 写入、修改或删除缓存文件。`PreviewCacheTrim` 的裁剪行为只在隔离目录验证；测试前后核对真实 PreviewCache 文件数/内容保持不变（测试本身不得清理真实缓存）。

## 2. 测试范围与统一入口

- 回归测试体系见 `docs/regression-test-plan.md`；统一入口是 `tools/run-regression.ps1`（profile：`quick`/`headless`/`ui`/`notify`/`full`）。每个 `tools/test-*.ps1` 必须登记在 runner manifest 中，`tools/test-settings-contract.ps1` 会强制检查。
- 日常改动先跑 `quick`（管道单测/设置契约/40 项解压行为矩阵）；涉及界面、预览、开关的改动加跑对应 UI 定向/`ui` profile；发布前或大重构后跑 `headless`/`full`。
- 只有主人明确要求「发布前做全量回归」时才跑全量；例行部署不触发全量。构建和安装后保留必要的冒烟；已跑过的结果可复用。
- runner 会独立解析每个子测试日志；脚本退出码 0 但存在 FAIL 行或 `ok=False` 仍判失败；缺少 WinRAR 等前置依赖时显式记录 `SKIPPED_PREREQ`，不得伪装通过。
- 真实素材测试是独立层，见 `docs/realdata-testing.md`：不触发日常 `quick`/`headless`/`ui`/`notify`/`full`，也不参与自动发布门禁。

## 3. 构建与交付

- 构建前后核对 `build/` 与 `Releases/` 的 exe 哈希/时间戳一致；候选包用合成 ini，不带真实用户配置。
- 不推送、不合并、不改正式安装，除非协调者明确授权。
- 提交前 `git status` 确认没有临时文件、日志或密码残留。

## 4. 共享车道

- 同一工作区同时只允许一个执行者构建；构建前确认没有其他 worker 在同一 worktree 跑构建，避免 `build/`、`Releases/` 的 exe 哈希被并发覆盖。

## 5. 下载监视测试与单实例

- SmartZip 下载监视是全局单实例（固定互斥量 `Local\SmartZip.Watch`，最新版本接管旧版本，同版本/旧版本不重复启动）。测试不得再通过独立互斥量并行启动多个 watcher。
- 所有会启动/操作真实 watcher 或打开设置页监视功能的测试脚本必须调用 `Start-SmartZipWatchTestSession`（见 `tools/watch-test-session.ps1`）：它串行化 watcher 测试、暂停当前正在运行的监视进程，并在测试进程退出后由 watchdog 停掉残留 watcher、恢复原监视进程。`tools/selftest.ps1` 启动的独立用例继承 `SMARTZIP_WATCH_TEST_SESSION`，不要自行再次接管。
- 运行 watcher 测试期间本机监视会短暂暂停并在结束后恢复；不要在主人正在等待下载自动解压时运行长时间 watcher/UI 套件，优先在测试机/虚拟机执行全量回归。测试结束确认只剩恢复后的一个监视进程。
- 测试占用会话默认设置 `SMARTZIP_WATCH_TEST_SILENCE=1`，产品 `WatchTrayTip` 会跳过测试 watcher 的启动/开始解压/解压完成/复制完成等托盘和系统通知，禁止把合成测试文件名（如 `trim.zip`、`busy.KQ`）弹进主人的桌面通知中心；个别专门验证真实 toast 的脚本才传 `-AllowNotifications` 显式放开。watchdog 恢复正式监视进程前会清除该变量，保证正式下载仍有正常通知。
