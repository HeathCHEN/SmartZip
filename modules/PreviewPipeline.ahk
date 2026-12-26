; 预览探测步骤注册表（解压/预览共用）：预览节点探测的注册式步骤。
; 只声明步骤顺序、上下行方法与 when 谓词；实际执行由 ArchivePreview.Pipeline.Run 完成。
PreviewProbePipelineSpec()
{
    p := Pipeline("preview-probe")
    p.Add("depth-guard", 5, "PreviewProbe_DepthGuard", "", "PreviewProbe_Always")
    p.Add("suffix-expand", 10, "PreviewProbe_Suffix", "", "PreviewProbe_WhenSuffix")
    p.Add("direct-expand", 20, "PreviewProbe_Direct", "", "PreviewProbe_WhenDirect")
    p.Add("embedded-expand", 30, "PreviewProbe_Embedded", "", "PreviewProbe_WhenEmbedded")
    p.Add("probe-cleanup", 40, "", "PreviewProbe_CleanupUp", "PreviewProbe_Always")
    return p
}
