class ArchivePreview
{
    connection := 0
    process := 0
    pageSize := 250
    ; 预览展开后的树缓存上限：节点过多时不写缓存，避免把整棵大树复制进缓存文件。
    maxTreeCacheNodes := 4000
    ; 预览后台探测上限：候选数、展开数、单个候选解出/扫描的大小上限。
    maxProbeCandidates := 60
    maxProbeTotal := 80
    maxNested := 30
    maxEmbeddedProbes := 12
    maxProbeBytes := 10737418240

    ; ---- 方法按职责拆分（#Include 在 class ArchivePreview 内展开；共享 ZIP 解析在 modules/ZipProbe.ahk）----
    #Include ArchivePreview\Core.ahk
    #Include ArchivePreview\LoadTree.ahk
    #Include ArchivePreview\Probe.ahk
    #Include ArchivePreview\ProbeExpand.ahk
    #Include ArchivePreview\Steps.ahk
    #Include ArchivePreview\Password.ahk
    #Include ArchivePreview\Polyglot.ahk
    #Include ArchivePreview\Cache.ahk
    #Include ArchivePreview\Flow.ahk
}
