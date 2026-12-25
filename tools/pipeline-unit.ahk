#Requires AutoHotkey v2.0
; Pipeline 引擎单元测试：由 tools/test-pipeline-unit.ps1 调用，只用合成数据，不接触 SmartZip 配置/用户数据。
#Include ..\modules\Pipeline.ahk

main()

class UnitCtx
{
    __New()
    {
        this.log := []
    }
    WhenTrue(frame) => true
    WhenFalse(frame) => false
    WhenFlag(frame) => frame.HasProp("flag") && frame.flag
    WhenRoot(frame) => !frame.HasProp("parent")
    WhenNormal(frame) => !(frame.HasProp("final") && frame.final)
    WhenFinal(frame) => (frame.HasProp("final") && frame.final)
    DownA(frame) => this.log.Push("down:A:" frame.name)
    UpA(frame) => this.log.Push("up:A:" frame.name)
    DownB(frame) => this.log.Push("down:B:" frame.name)
    UpB(frame) => this.log.Push("up:B:" frame.name)
    DownC(frame) => this.log.Push("down:C:" frame.name)
    UpC(frame) => this.log.Push("up:C:" frame.name)
    DownNoop(frame) => ""
    UpNoop(frame) => this.log.Push("up:noop:" frame.name)
    DownStop(frame)
    {
        this.log.Push("down:stop:" frame.name)
        frame.stop := true
    }
    AddChild(frame)
    {
        this.log.Push("down:child:" frame.name)
        frame.children.Push({ name: "kid", parent: true, children: [], stop: false, flag: false })
    }
    AddChildren(frame)
    {
        this.log.Push("down:mk:" frame.name)
        frame.children.Push({ name: "kid1", parent: true, children: [], stop: false, flag: false })
        frame.children.Push({ name: "kid2", parent: true, children: [], stop: false, flag: false })
    }
}

JoinArr(arr)
{
    out := ""
    for v in arr
        out .= (out = "" ? "" : "`n") v
    return out
}

Record(results, name, ok, detail := "")
{
    results.Push("CASE|" name "|" (ok ? "PASS" : "FAIL") "|" detail)
}

main()
{
    outFile := A_Args.Length >= 1 ? A_Args[1] : ""
    results := []

    ; 1) 注册顺序：按 order 排序，而不是添加顺序；when=false 不注册
    ctx := UnitCtx()
    p := Pipeline("order")
    p.Add("b", 20, "DownB", "UpB", "WhenTrue")
    p.Add("a", 10, "DownA", "UpA", "WhenTrue")
    p.Add("c", 30, "DownC", "UpC", "WhenFalse")
    p.Add("d", 15, "DownNoop", "UpNoop", "WhenTrue")
    p.Run(ctx, { name: "root", children: [], stop: false, flag: false })
    expected := ["down:A:root", "down:B:root", "up:B:root", "up:noop:root", "up:A:root"]
    Record(results, "order_sorted_and_when_filtered", JoinArr(ctx.log) = JoinArr(expected), JoinArr(ctx.log))

    ; 2) 洋葱回溯：down 顺序执行，up 逆序执行
    ctx := UnitCtx()
    p := Pipeline("onion")
    p.Add("a", 1, "DownA", "UpA", "WhenTrue")
    p.Add("b", 2, "DownB", "UpB", "WhenTrue")
    p.Add("c", 3, "DownC", "UpC", "WhenTrue")
    p.Run(ctx, { name: "root", children: [], stop: false, flag: false })
    expected := ["down:A:root", "down:B:root", "down:C:root", "up:C:root", "up:B:root", "up:A:root"]
    Record(results, "onion_reverse_unwind", JoinArr(ctx.log) = JoinArr(expected), JoinArr(ctx.log))

    ; 3) 显式帧栈：子帧完整走完（down+up）后才继续父帧的后续 up
    ctx := UnitCtx()
    p := Pipeline("frames")
    p.Add("a", 1, "DownA", "UpA", "WhenTrue")
    p.Add("child", 2, "AddChild", "", "WhenRoot")
    p.Add("b", 3, "DownB", "UpB", "WhenTrue")
    p.Run(ctx, { name: "root", children: [], stop: false, flag: false })
    expected := ["down:A:root", "down:child:root", "down:B:root", "down:A:kid", "down:B:kid",
        "up:B:kid", "up:A:kid", "up:B:root", "up:A:root"]
    Record(results, "child_frame_depth_first_unwind", JoinArr(ctx.log) = JoinArr(expected), JoinArr(ctx.log))

    ; 4) 多个子帧按 children 顺序依次执行，每个各自回溯
    ctx := UnitCtx()
    p := Pipeline("multi-child")
    p.Add("mk", 1, "AddChildren", "", "WhenRoot")
    p.Add("a", 2, "DownA", "UpA", "WhenTrue")
    p.Add("b", 3, "DownB", "UpB", "WhenTrue")
    p.Run(ctx, { name: "root", children: [], stop: false, flag: false })
    expected := ["down:mk:root", "down:A:root", "down:B:root",
        "down:A:kid1", "down:B:kid1", "up:B:kid1", "up:A:kid1",
        "down:A:kid2", "down:B:kid2", "up:B:kid2", "up:A:kid2",
        "up:B:root", "up:A:root"]
    Record(results, "multiple_children_sequential", JoinArr(ctx.log) = JoinArr(expected), JoinArr(ctx.log))

    ; 5) frame.stop：执行到停止步骤后跳过其余 down，但已进入步骤的 up 仍执行
    ctx := UnitCtx()
    p := Pipeline("stop")
    p.Add("a", 1, "DownA", "UpA", "WhenTrue")
    p.Add("s", 2, "DownStop", "", "WhenTrue")
    p.Add("b", 3, "DownB", "UpB", "WhenTrue")
    p.Run(ctx, { name: "root", children: [], stop: false, flag: false })
    expected := ["down:A:root", "down:stop:root", "up:A:root"]
    Record(results, "stop_skips_remaining_down_but_unwinds", JoinArr(ctx.log) = JoinArr(expected), JoinArr(ctx.log))

    ; 6) when=false 不注册：down/up 都不执行；when=true 正常注册
    ctx := UnitCtx()
    p := Pipeline("flag")
    p.Add("a", 1, "DownA", "UpA", "WhenFlag")
    p.Run(ctx, { name: "root", children: [], stop: false, flag: false })
    Record(results, "when_false_not_registered", ctx.log.Length = 0, JoinArr(ctx.log))
    ctx := UnitCtx()
    p.Run(ctx, { name: "root", children: [], stop: false, flag: true })
    expected := ["down:A:root", "up:A:root"]
    Record(results, "when_true_registered", JoinArr(ctx.log) = JoinArr(expected), JoinArr(ctx.log))

    ; 7) 空 down 但注册 up 的步骤仍会在回溯阶段执行（copy-outputs 模式）
    ctx := UnitCtx()
    p := Pipeline("up-only")
    p.Add("x", 1, "", "UpNoop", "WhenTrue")
    p.Run(ctx, { name: "root", children: [], stop: false, flag: false })
    Record(results, "up_only_step_runs_on_unwind", JoinArr(ctx.log) = "up:noop:root", JoinArr(ctx.log))

    ; 8) 多个根帧串联，且 finalize 伪帧只跑任务级步骤
    ctx := UnitCtx()
    p := Pipeline("roots")
    p.Add("normal", 1, "DownA", "UpA", "WhenNormal")
    p.Add("final", 2, "DownB", "UpB", "WhenFinal")
    p.Run(ctx, [{ name: "r1", children: [], stop: false, flag: false, final: false },
        { name: "r2", children: [], stop: false, flag: false, final: false }])
    expected := ["down:A:r1", "up:A:r1", "down:A:r2", "up:A:r2"]
    okRoots := JoinArr(ctx.log) = JoinArr(expected)
    ctx.log := []
    p.Run(ctx, { name: "fin", children: [], stop: false, flag: false, final: true })
    okFinal := JoinArr(ctx.log) = "down:B:fin`nup:B:fin"
    Record(results, "roots_sequential_and_finalize_scope", okRoots && okFinal,
        "roots=" JoinArr(ctx.log))

    passCount := 0, failCount := 0
    for line in results
    {
        if InStr(line, "|PASS|")
            passCount++
        else
            failCount++
    }
    results.Push("TOTAL=" results.Length " PASS=" passCount " FAIL=" failCount)
    if outFile != ""
    {
        try FileDelete(outFile)
        for line in results
            FileAppend(line "`n", outFile, "UTF-8")
    }
    for line in results
        FileAppend(line "`n", "*", "UTF-8")
    ExitApp(failCount ? 1 : 0)
}
