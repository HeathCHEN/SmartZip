; 轻量级步骤注册 + 洋葱管道 + 显式帧栈执行器。
; 只做流程编排，不依赖具体业务/UI/配置；由 SmartZip 的 ExtractionPipeline 注册步骤。
;
; step 对象: { id, order, down, up, when }
;   down/up/when 为 ctx 对象上的方法名字符串（空字符串表示无该阶段）。
;   - 按 order 升序执行 down；
;   - 当前帧的 down 全部结束后，再依次处理 frame.children 子帧（深度优先，子帧完整走完）；
;   - 子帧全部结束后，按 down 的逆序执行 up（洋葱回溯），用于恢复 .解压中/清理/复制等；
;   - frame.stop := true 会跳过当前帧剩余 down（仍执行已进入步骤的 up 与清理）；
;   - frame.isFinalize := true 的伪帧只用于任务级收尾步骤。
class Pipeline
{
    __New(name := "")
    {
        this.name := name
        this.steps := []
    }

    Add(id, order, down := "", up := "", when := "")
    {
        this.steps.Push({ id: id, order: order, down: down, up: up, when: when })
        return this
    }

    ; 为单帧生成已启用步骤（when(frame) 为真才注册），按 order 稳定排序。
    ActiveSteps(ctx, frame)
    {
        list := []
        for step in this.steps
        {
            if step.when != ""
            {
                fn := ObjBindMethod(ctx, step.when)
                if !fn.Call(frame)
                    continue
            }
            list.Push(step)
        }
        i := 2
        while i <= list.Length
        {
            cur := list[i]
            j := i - 1
            while j >= 1 && list[j].order > cur.order
            {
                list[j + 1] := list[j]
                j--
            }
            list[j + 1] := cur
            i++
        }
        return list
    }

    Run(ctx, roots)
    {
        rootList := []
        if (roots is Array)
            rootList := roots
        else
            rootList.Push(roots)
        this.Trace(ctx, "run-start")
        stack := []
        idx := rootList.Length
        while idx >= 1
        {
            stack.Push(this.NewNode(ctx, rootList[idx]))
            idx--
        }
        while stack.Length
        {
            top := stack[stack.Length]
            if top.phase = 0
            {
                if top.index <= top.steps.Length
                {
                    step := top.steps[top.index]
                    top.index++
                    this.Trace(ctx, "step-down-start", top.frame, step)
                    if step.down != ""
                        ObjBindMethod(ctx, step.down).Call(top.frame)
                    top.entered.Push(step)
                    this.Trace(ctx, "step-down-done", top.frame, step)
                    if top.frame.HasProp("stop") && top.frame.stop
                    {
                        this.Trace(ctx, "frame-stop", top.frame, step)
                        top.index := top.steps.Length + 1
                    }
                }
                else
                    top.phase := 1
            }
            else if top.phase = 1
            {
                top.phase := 2
                if top.frame.HasProp("children") && IsObject(top.frame.children) && top.frame.children.Length
                {
                    ci := top.frame.children.Length
                    while ci >= 1
                    {
                        stack.Push(this.NewNode(ctx, top.frame.children[ci]))
                        ci--
                    }
                }
            }
            else
            {
                if top.entered.Length
                {
                    step := top.entered.Pop()
                    this.Trace(ctx, "step-up-start", top.frame, step)
                    if step.up != ""
                        ObjBindMethod(ctx, step.up).Call(top.frame)
                    this.Trace(ctx, "step-up-done", top.frame, step)
                }
                else
                {
                    stack.Pop()
                    this.Trace(ctx, "frame-done", top.frame)
                }
            }
        }
        this.Trace(ctx, "run-done")
    }

    NewNode(ctx, frame)
    {
        node := { frame: frame, steps: this.ActiveSteps(ctx, frame), index: 1, phase: 0, entered: [] }
        if IsObject(ctx) && ctx.HasOwnProp("flowTraceKind") && ctx.flowTraceKind != ""
            try ctx.FlowTraceSteps(frame, node.steps)
        return node
    }

    Trace(ctx, event, frame := "", step := "")
    {
        if IsObject(ctx) && ctx.HasOwnProp("flowTraceKind") && ctx.flowTraceKind != ""
            try ctx.FlowTraceEvent(event, frame, step)
    }
}
