#Requires AutoHotkey v2.0
; 内嵌压缩包扫描器单测：读取清单，逐项核对 Probe() 的 found/format/offset/end/candidates/failure，
; 并可选产出切片。
; 用法：
;   AutoHotkey64.exe test-embedded.ahk <素材目录> <清单文件> [切片输出目录]
; 清单每行（TAB 分隔）：文件名或绝对路径、期望格式(ZIP/RAR4/RAR5/7z 或 -)、期望偏移、
;   期望结束位置（-1 表示不核对）、[期望失败分类]、[期望候选数（-1 表示不核对）]
; 以 ; 或 # 开头的行、空行忽略。输出 CASE|名称|PASS/FAIL|详情，全部通过时退出码 0。
#Include ..\EmbeddedArchive.ahk

if (A_Args.Length < 2)
{
    FileAppend("usage: test-embedded.ahk <dir> <manifest> [sliceDir]`n", "*", "UTF-8")
    ExitApp(2)
}
dir := RTrim(A_Args[1], "\")
manifest := A_Args[2]
sliceDir := A_Args.Length >= 3 ? RTrim(A_Args[3], "\") : ""
if (sliceDir && !DirExist(sliceDir))
    try DirCreate(sliceDir)

if !FileExist(manifest)
{
    FileAppend("manifest missing: " manifest "`n", "*", "UTF-8")
    ExitApp(2)
}

IsAbsolutePath(path) => path ~= "^[a-zA-Z]:\\" || SubStr(path, 1, 2) = "\\\\"

fail := 0
total := 0
sliceIndex := 0
for line in StrSplit(FileRead(manifest, "UTF-8"), "`n", "`r")
{
    line := Trim(line)
    if (line = "" || SubStr(line, 1, 1) = ";" || SubStr(line, 1, 1) = "#")
        continue
    fields := StrSplit(line, "`t")
    if (fields.Length < 4)
    {
        FileAppend("CASE|manifest|FAIL|字段不足: " line "`n", "*", "UTF-8")
        fail++
        continue
    }
    name := fields[1]
    wantFormat := fields[2]
    wantOffset := Integer(fields[3])
    wantEnd := fields[4] = "-" ? -1 : Integer(fields[4])
    wantFailure := fields.Length >= 5 ? fields[5] : ""
    wantCandidates := fields.Length >= 6 ? Integer(fields[6]) : -1
    maxMs := fields.Length >= 7 ? Integer(fields[7]) : 10000
    path := IsAbsolutePath(name) ? name : dir "\" name
    total++

    started := A_TickCount
    probe := EmbeddedArchive.Probe(path)
    elapsed := A_TickCount - started
    ok := false
    detail := ""
    if (maxMs > 0 && elapsed > maxMs)
    {
        ok := false
        detail := "耗时 " elapsed "ms 超过上限 " maxMs "ms"
        FileAppend("CASE|" name "|FAIL|" detail "`n", "*", "UTF-8")
        fail++
        continue
    }
    if (wantFormat = "-")
    {
        ok := !probe.found
        detail := "未识别 failure=" probe.failure " offset=" probe.offset " ms=" elapsed
        if (wantFailure != "" && probe.failure != wantFailure)
        {
            ok := false
            detail .= "（期望 failure=" wantFailure "）"
        }
        if (wantOffset >= 0 && probe.offset != wantOffset)
        {
            ok := false
            detail .= "（期望 offset=" wantOffset "）"
        }
    }
    else if probe.found
    {
        ok := (probe.format = wantFormat && probe.offset = wantOffset)
        if (wantEnd >= 0 && probe.end != wantEnd)
            ok := false
        if (wantCandidates >= 0 && probe.candidates != wantCandidates)
            ok := false
        detail := probe.format " offset=" probe.offset " end=" probe.end
            . " endKnown=" (probe.HasOwnProp("endKnown") ? probe.endKnown : true)
            . " candidates=" probe.candidates " damaged=" probe.damaged " ms=" elapsed
        if !ok
            detail .= "（期望 " wantFormat " offset=" wantOffset
                . (wantEnd >= 0 ? " end=" wantEnd : "")
                . (wantCandidates >= 0 ? " candidates=" wantCandidates : "") "）"
    }
    else
    {
        detail := "未识别 failure=" probe.failure " offset=" probe.offset " ms=" elapsed
            . "（期望 " wantFormat " offset=" wantOffset "）"
    }

    FileAppend("CASE|" name "|" (ok ? "PASS" : "FAIL") "|" detail "`n", "*", "UTF-8")
    if !ok
        fail++

    if (sliceDir && probe.found && !IsAbsolutePath(name)
        && (!probe.HasOwnProp("endKnown") || probe.endKnown))
    {
        sliceIndex++
        ; 切片文件名只用 ASCII：避免测试脚本的控制台编码影响路径
        sliceName := Format("slice_{:04}.{}", sliceIndex, probe.ext)
        slicePath := sliceDir "\" sliceName
        if EmbeddedArchive.Slice(path, probe.offset, probe.end, slicePath)
            FileAppend("SLICE|" slicePath "|" probe.format "|" probe.offset "|" probe.end "|"
                (InStr(name, "embedded_pw") || InStr(name, "enc") || InStr(name, "_hp") ? "pw" : InStr(name, "embedded_empty") ? "empty" : "plain") "`n", "*", "UTF-8")
        else
        {
            FileAppend("CASE|" name "|FAIL|切片失败`n", "*", "UTF-8")
            fail++
        }
    }
}

; NativeAtZero 快路径：合法 ZIP（含 ZIP64 正常字段）必须命中，不能退化成整文件扫描。
; 回归点：ZIP64 在中央目录和普通 EOCD 之间多了 56B EOCD + 20B 定位器，
; 旧实现用 EOCD-cdSize-cdOff 推起点会误判，导致大 ZIP 走 40 秒以上的全文件 Probe。
for nativeName in ["normal.zip", "zip64_normal_fields.zip"]
{
    nativePath := dir "\" nativeName
    if !FileExist(nativePath)
        continue
    total++
    started := A_TickCount
    nativeInfo := EmbeddedArchive.NativeAtZero(nativePath)
    nativeMs := A_TickCount - started
    ok := IsObject(nativeInfo) && nativeInfo.offset = 0
        && nativeInfo.end = FileGetSize(nativePath) && nativeMs <= 1000
    FileAppend("CASE|__native_zero_" nativeName "|" (ok ? "PASS" : "FAIL") "|"
        (IsObject(nativeInfo) ? nativeInfo.format " offset=" nativeInfo.offset " end=" nativeInfo.end : "none")
        . " ms=" nativeMs "`n", "*", "UTF-8")
    if !ok
        fail++
}

; 取消路径：回调立即返回 true 时，扫描和切片都必须马上退出，不能读完整个文件。
cancelTarget := dir "\perf_fakeheads.bin"
if FileExist(cancelTarget)
{
    total++
    started := A_TickCount
    cancelProbe := EmbeddedArchive.Probe(cancelTarget, (*) => true)
    cancelMs := A_TickCount - started
    ok := cancelProbe.cancelled && !cancelProbe.found && cancelMs <= 500
    FileAppend("CASE|__cancel_probe__|" (ok ? "PASS" : "FAIL") "|cancelled=" cancelProbe.cancelled " ms=" cancelMs "`n", "*", "UTF-8")
    if !ok
        fail++
    if sliceDir
    {
        total++
        cancelSlice := sliceDir "\cancel_slice.tmp"
        try FileDelete(cancelSlice)
        started := A_TickCount
        cancelSliceOk := EmbeddedArchive.Slice(cancelTarget, 0, 1048576, cancelSlice, (*) => true)
        cancelSliceMs := A_TickCount - started
        ok := !cancelSliceOk && cancelSliceMs <= 500
        try FileDelete(cancelSlice)
        FileAppend("CASE|__cancel_slice__|" (ok ? "PASS" : "FAIL") "|sliceReturned=" cancelSliceOk " ms=" cancelSliceMs "`n", "*", "UTF-8")
        if !ok
            fail++
    }
    ; 切片写失败要保留底层错误（这里用不存在的目标目录稳定触发）
    total++
    badDest := A_Temp "\sz_no_such_dir_" A_TickCount "\x.bin"
    badOk := EmbeddedArchive.Slice(cancelTarget, 0, 1024, badDest)
    badErr := EmbeddedArchive.LastSliceError
    ok := !badOk && badErr != ""
    FileAppend("CASE|__slice_error__|" (ok ? "PASS" : "FAIL") "|error=" badErr "`n", "*", "UTF-8")
    if !ok
        fail++
}

FileAppend("SUMMARY|total=" total " fail=" fail "`n", "*", "UTF-8")
ExitApp(fail ? 1 : 0)
