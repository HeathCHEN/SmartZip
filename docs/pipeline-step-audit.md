# 流程 Step 注册审计（4.15.13）

目的：流程页只能展示 **实际注册到 Pipeline 的步骤**，不能另写一套 ini 推断步骤。
本文件记录逐条走实际代码后的审计结果，以及仍需留在复合步骤内部的动作。

## 解压流程（Pipeline("extract")，ExtractionPipeline.ahk）

| 注册步骤 | 作用 |
| --- | --- |
| nested-mark | 嵌套帧入栈/出栈、中间单卷包回收（up） |
| watch-layer | 下载监视层路径标记/恢复（up） |
| frame-setup | 创建临时目录/工作目录、退出清理（up） |
| volume-preflight | 分卷归一、缺卷/未下完等待、RAR5 .r32 单卷判定 |
| content-gate | embeddedAuto=0 时的后缀门禁 |
| precheck | 20MB+ 空间/同名预检 |
| exclude-rules | 重新生成 7-Zip excludeExt/excludeName 参数 |
| archive-scan | --as-ext 别名、内嵌扫描/切片、扫描取消 |
| extract-list | 7-Zip 列目录与加密/不可读检测 |
| password-probe | 密码库/字典/自动并发或顺序尝试策略 |
| embedded-extract | 7-Zip x 实际解压/手动密码 7zG 输入验证、源删除调度 |
| fallback-engines | bsdtar / WinRAR 回退重试 |
| extract-classify | 产物检查、空包成功、失败归类、临时清理 |
| output-rules | deleteExp 回收、renameExt/renameName/renameExp 改名、清空目录 |
| layout-direct / layout-folder / layout-smart | 按当前布局注册其中之一（重名编号/同名文件夹/智能布局） |
| nested-expand | 按 nesting/nestingMuilt 压入子帧 |
| copy-watch-before / copy-watch-after | 下载监视复制前/后通知（up） |
| copy-outputs | 自动复制核心（复制确认、复制传输/进度、取消清理） |
| copy-delete-originals | 复制成功后按 delAfterCopy 删除解压产物 |
| finalize-maintain | 维护密码使用记录 |
| mojibake-auto | 乱码检测与自动还原 |
| mojibake-tool | 日文乱码处理软件兜底与自动关闭 |
| finalize-mojibake | 无工具路径时的延迟复制兜底 |
| finalize-delete-sources | 全部成功后按 delSource/delWhenHasPass 删除源文件 |

仍属于复合步骤内部的动作（同一个开关/步骤语义，不再单独注册）：
- `copy-outputs` 内部：结果仍像压缩包的复制确认、本地/网络传输与进度条、取消时清理已写入目的地（由 `copyCancelCleanup` 控制）。
- `embedded-extract` 内部：成功后立即调度源删除/监视回收内层；手输密码使用 7zG。
- `volume-preflight` / `nested-mark` 内部：下载监视分卷 pending/completed 通知与中间包回收（已有 detail）。

## 预览流程（Pipeline("preview-session") + Pipeline("preview-probe")）

| 注册步骤 | 作用 |
| --- | --- |
| preview-connect | 建立设置窗口连接、发送归档列表、初始化预览状态 |
| preview-load | 读取目录/编码探测/复合 ZIP 尾部/排除与重命名规则投影/树渲染 |
| preview-probe-plan | 缓存命中、外层密码门、历史/预计结构模型、候选与阶段计划、自动探测开关 |
| preview-password | 外层/内层密码库、解锁、手动输入、自动尝试预算 |
| preview-node-probe | 逐节点执行 preview-probe 步骤 |
| preview-close | 停止探测、断开连接、清理临时目录 |
| depth-guard | 深度/数量/体积限制（previewMaxNested 等） |
| suffix-expand | 按改名/后缀规则尝试展开 |
| direct-expand | 按当前后缀展开 |
| embedded-expand | 内藏压缩包切片/内容探测 |
| probe-cleanup | up 回溯清理探测临时切片/别名目录 |

嵌套预览关系：`suffix-expand` / `direct-expand` / `embedded-expand` 每展开一层内层或内藏包，就把该层写入树/缓存并进入下一嵌套预览帧（`depth` 递增，重复同一 `preview-probe` 注册流程）；这与解压流程的嵌套解压帧一一对应，共用 `nesting`/`nestingMuilt`/`embeddedAuto` 与排除/重命名/删除规则投影，受 `previewMaxNested`、`previewMaxProbeCandidates`、`previewMaxEmbeddedProbes`、`previewMaxProbeMB` 限制；预览只投影结构，不实际解压/复制/删除。

仍属于复合步骤内部的动作：
- `preview-load` 内部：目录解析（7-Zip/复合 ZIP 尾部）、编码探测重试、缓存读写、规则投影、分页 tree 渲染。
- `preview-probe-plan` 内部：缓存命中分支、外层密码阶段入口、历史证据、候选收集/阶段划分。
- 逐节点 `suffix-expand/direct-expand/embedded-expand` 内部：具体 7-Zip listing/temp slice/password verify 由 ArchivePreview 子方法执行。

## 监听流水线（真实执行的 Pipeline("watch-session") + Pipeline("watch-cycle")）

WatchService.Run 用 `Pipeline("watch-session")` 执行会话：`watch-startup`（down 启动/上下文/状态）→ `watch-settings` → `watch-loop`（循环运行扫描周期）→ `watch-cleanup`（up 回溯清理/断开句柄/释放锁）。
每次循环用 `Pipeline("watch-cycle")` 执行：`watch-notify-sync` → `watch-notify-flush` → `watch-prune` → `watch-scan` → `watch-recover` → `watch-pending-volumes` → `watch-stable` → `watch-prompt` → `watch-dispatch` → `watch-after` → `watch-wait` → `watch-cycle-cleanup`（up 回溯清空本轮扫描临时状态）。步骤处理器均为 WatchService 静态方法，由 Pipeline.ActiveSteps/Pipeline.Run 实际调度。

监听到文件时 `watch-dispatch` 调用现有 `Process(item)`，内部继续执行解压 `Pipeline("extract")`；监听流水线页面把这份被监视文件的解压流程（`嵌套解压帧`、`复制结果`、`任务收尾帧`）嵌套展示在扫描周期帧内，并一并显示解压 Pipeline 注册表里的监视钩子（`watch-layer`、`copy-watch-before/after`）。

## 任务外壳（不属于 Unzip Pipeline，由 EntryAndCli/Tasks 负责）
- 配置读取（LoadUnzipSettings）、并行任务调度（parallel）、结果通知（resultNotify）、打开结果文件夹（openFolderAfter）、结果 JSON/日志写入。它们不是压缩包帧步骤，因此不注册进解压帧 Pipeline。

## 防漏规则
1. 新增一个可开关的处理阶段时，先在 Pipeline 注册 step 并写 when 谓词，再实现 down/up 处理器。
2. 流程页只从 `BuildExtractionPipeline()`、`PreviewSessionPipelineSpec()`、`PreviewProbePipelineSpec()` 的 steps 生成，不在 FlowTrace 中手写 step 清单。
3. `tools/test-settings-contract.ps1` 校验关键注册表 step ID 与上述生成方式。
