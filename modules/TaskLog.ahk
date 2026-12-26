; SmartZip 公共核心：任务日志/时间轴的文本格式化、详情生成与日志解析。
; 纯格式化/解析逻辑；供主流程写入/读取任务记录、设置页任务列表与日志展示共用。

class TaskLog
{
    static Action(entry)
    {
        switch entry.action
        {
            case "x": return "解压"
            case "a": return "压缩"
            case "o": return "用 7-Zip 打开"
            case "copy": return "复制"
            case "t": return "检查压缩包"
            default: return "日志"
        }
    }

    static EntryTimingStatus(entry)
    {
        switch entry.result
        {
            case "成功", "部分成功", "跳过": return "ok"
            case "失败": return "fail"
            case "已取消", "已中断": return "cancel"
            default: return "run"
        }
    }

    ; 只有本版写入“计时: 1”的任务才算有分步计时。旧日志里的 阶段/总耗时 文本
    ; 属于旧结构，不再解析成新时间轴，界面按“旧任务”显示原文和提示。
    static EntryHasTiming(entry)
    {
        return entry.HasProp("timing") && entry.timing
    }

    static FormatSize(n)
    {
        if n < 1024
            return n " 字节"
        for unit in ["KB", "MB", "GB", "TB"]
        {
            n /= 1024
            if n < 1024
                return Format("{:.2f}", n) " " unit
        }
        return Format("{:.2f}", n) " TB"
    }

    static FormatDuration(ms)
    {
        if ms < 0
            ms := 0
        if ms < 1000
            return ms " 毫秒"
        seconds := ms / 1000
        if seconds < 60
            return Format("{:.2f}", seconds) " 秒"
        minutes := Floor(seconds / 60)
        return minutes " 分 " Format("{:.1f}", seconds - minutes * 60) " 秒"
    }

    static StageStatusText(stage)
    {
        if stage.HasProp("kind") && stage.kind = "queue"
            return stage.status = "run" ? "排队中" : "排队等待"
        switch stage.status
        {
            case "ok": return "成功"
            case "fail": return "失败"
            case "cancel": return "已取消"
            case "run": return stage.kind = "wait" ? "等待输入" : "进行中"
            default: return "未测量"
        }
    }

    static IsShortenedPath(value)
    {
        return value ~= "i)^(?:<tmp>|…\\|[a-z]:\\|\\\\)[^\r\n]*$"
    }

    static IsTaskPath(path) => path ~= 'i)^(?:[a-z]:\\|\\\\)[^"`r`n]*$'

    static CanRetryTask(entry)
    {
        return entry.sources.Length && (entry.result = "失败" || entry.result = "部分成功"
            || entry.result = "已取消" || entry.result = "已中断")
    }

    static CanControlTask(entry)
    {
        return entry.HasProp("live") && entry.live && entry.result != "排队中" && entry.HasProp("controllable") && entry.controllable
    }

    static Parse(block)
    {
        block := Trim(block, "`r`n `t")
        if !block
            return ""
        lines := StrSplit(block, "`n", "`r")
        entry := { time: "-", file: "（无法解析的记录）", result: "", action: "", id: "", key: "",
            codePage: "", owner: 0, token: 0, order: 0, files: 0, size: 0, options: [], sources: [], outputs: [], steps: [],
            controllable: false, start: 0, totalMs: 0, stages: [],
            submitted: 0, started: 0, finished: 0, batch: "", timing: false, pauseNote: false, endUnknown: false,
            passwordUsed: false, password: "", passwordMode: "", passwords: [] }
        if RegExMatch(lines[1], "^\[(\d{4}-\d\d-\d\d \d\d:\d\d:\d\d)\]\s*(.*)$", &m)
        {
            entry.time := m[1], entry.file := m[2]
            for i, line in lines
            {
                if (i = 1)
                    continue
                if entry.steps.Length && RegExMatch(line, "^    (.*)$", &field)
                    entry.steps[entry.steps.Length] .= "`n" field[1]
                else if RegExMatch(line, "^  - ?(.*)$", &field)
                    entry.steps.Push(field[1])
                else if RegExMatch(line, "^\s*结果[:：]\s*(.*)$", &field)
                    entry.result := field[1]
                else if RegExMatch(line, "^\s*输出[:：]\s*(\d+)\s*个文件\s*/\s*(\d+)\s*字节", &field)
                    entry.files := Integer(field[1]), entry.size := Integer(field[2])
                else if RegExMatch(line, "^  任务: ([0-9A-Fa-f-]{36}) ([xaot]|copy)$", &field)
                    entry.key := entry.id := field[1], entry.action := field[2]
                else if entry.id && RegExMatch(line, "^  进程: (\d+) (\d+)$", &field)
                    entry.owner := Integer(field[1]), entry.token := Integer(field[2])
                else if entry.id && RegExMatch(line, "^  顺序: (\d+)$", &field)
                    entry.order := Integer(field[1])
                else if entry.id && RegExMatch(line, "^  可控: 1$")
                    entry.controllable := true
                else if entry.id && RegExMatch(line, "^  代码页: (\d+)$", &field)
                    entry.codePage := field[1]
                else if entry.id && RegExMatch(line, "^  计时: 1$")
                    entry.timing := true
                else if entry.id && RegExMatch(line, "^  批次: ([0-9A-Fa-f-]{36})$", &field)
                    entry.batch := field[1]
                else if entry.id && RegExMatch(line, "^  提交: (\d+)$", &field)
                    entry.submitted := Integer(field[1])
                else if entry.id && RegExMatch(line, "^  开始: (\d+)$", &field)
                    entry.started := Integer(field[1])
                else if entry.id && RegExMatch(line, "^  结束: (\d+)$", &field)
                    entry.finished := Integer(field[1])
                else if entry.id && RegExMatch(line, "^  暂停未剔除: 1$")
                    entry.pauseNote := true
                else if entry.id && RegExMatch(line, "^  终止未知: 1$")
                    entry.endUnknown := true
                else if entry.id && RegExMatch(line, "^  总耗时: (\d+)$", &field)
                    entry.totalMs := Integer(field[1])
                else if entry.id && RegExMatch(line, "^  阶段: (\d+) (\d+) (\d+) (\d+) (ok|fail|cancel|run|unknown) ([a-z]+) (.+)$", &field)
                    entry.stages.Push({ id: Integer(field[1]), parent: Integer(field[2]), startMs: Integer(field[3]),
                        durMs: Integer(field[4]), status: field[5], kind: field[6], name: field[7] })
                else if entry.id && RegExMatch(line, '^  参数: (--[a-z-]+=[^"\x00-\x1F]+)$', &field)
                {
                    ; 旧记录里的压缩密码参数不再进入详情/重试，避免明文回放。
                    if !(field[1] ~= "i)^--password=")
                        entry.options.Push(field[1])
                }
                else if entry.id && RegExMatch(line, "^  (输入|产物): (.*)$", &field) && TaskLog.IsTaskPath(field[2])
                    (field[1] = "输入" ? entry.sources : entry.outputs).Push(field[2])
                else if entry.id && RegExMatch(line, "^  密码使用: 1$")
                    entry.passwordUsed := true
                else if entry.id && RegExMatch(line, "^  密码: (.*)$", &field)
                    entry.password := field[1]
                else if entry.id && RegExMatch(line, "^  密码模式: (ask|restart)$", &field)
                    entry.passwordMode := field[1]
                else if entry.id && RegExMatch(line, "^  密码条目: (.*)$", &field)
                {
                    parts := StrSplit(field[1], Chr(9))
                    if parts.Length >= 5
                    {
                        mode := parts.Length >= 6 ? parts[6] : ""
                        if mode = "-"
                            mode := ""
                        entry.passwords.Push({ archive: "", name: CacheDecode(parts[2]), depth: Integer(parts[3]),
                            nested: parts[4] = "1", password: CacheDecode(parts[5]), mode: mode })
                    }
                }
                else if Trim(line)
                    entry.steps.Push(Trim(line))
            }
            ; 时间轴起点统一成“提交（收到启动命令）”；没有提交字段的旧记录退回“开始”
            entry.start := entry.submitted ? entry.submitted : entry.started
            if !entry.id && TaskLog.IsTaskPath(entry.file)
                TaskLog.ReadLegacy(entry)
        }
        else
            entry.steps.Push(block)
        return entry
    }

    static ReadLegacy(entry)
    {
        entry.action := "x"
        entry.sources.Push(entry.file)
        SplitPath(entry.file, , &dir)
        ; 旧日志只知道步骤中的路径，若日志记有复制清理，则只采用移动结果。
        moved := [], copied := [], copyCancelled := false
        for step in entry.steps
        {
            if InStr(step, "复制已取消:") = 1
                copyCancelled := true
            if !RegExMatch(step, "^(移动|复制): ([^\r\n]+)$", &m)
                continue
            path := InStr(m[2], "…\") = 1 ? dir SubStr(m[2], 2) : m[2]
            if TaskLog.IsTaskPath(path)
                (m[1] = "复制" ? copied : moved).Push(path)
        }
        entry.outputs := !copyCancelled && copied.Length ? copied : moved
    }

    ; 反复出现的长路径缩成 …\  / <tmp>\，只留文件名，便于阅读
    static ShortenStep(zip, text, base)
    {
        if base
            text := StrReplace(text, base "\", "…\")
        text := RegExReplace(text, "[A-Za-z]:.SZ_\d+_\d+_\d+", "<tmp>")
        if zip.HasOwnProp("7z") && zip.7z
            text := StrReplace(text, zip.7z, "7z.exe")
        if zip.HasOwnProp("winrarExe") && zip.winrarExe
            text := StrReplace(text, zip.winrarExe, "WinRAR.exe")
        if zip.HasOwnProp("bsdtarExe") && zip.bsdtarExe
            text := StrReplace(text, zip.bsdtarExe, "tar.exe")
        return text
    }

    static FormatTaskStep(zip, entry, step)
    {
        SplitPath(entry.file, , &baseDir)
        step := RegExReplace(step, "^\d\d:\d\d(?::\d\d)? ", "")
        step := StrReplace(step, "`r`n", "`n")
        return "  - " StrReplace(TaskLog.ShortenStep(zip, step, baseDir), "`n", "`n    ")
    }

    ; 把底层日志行换成用户能看懂的说明，并合并重复的移动/删除记录。
    static FormatTaskSteps(zip, entry, baseDir)
    {
        steps := [], prevMove := "", prevDeleted := "", prevRename := ""
        for raw in entry.steps
        {
            value := TaskLog.ShortenStep(zip, StrReplace(raw, "`r`n", "`n"), baseDir)
            value := RegExReplace(value, "^\d\d:\d\d(?::\d\d)? ", "")
            moveTarget := prevMove, deletedCopy := prevDeleted, renameTarget := prevRename
            prevMove := "", prevDeleted := "", prevRename := ""
            if RegExMatch(value, "^\[(-?\d+)\] (解压|压缩) <--> (.+)$", &m)
                steps.Push((m[1] = "0") ? (m[2] "完成: " m[3]) : (m[2] "未成功（返回值 " m[1] "）: " m[3]))
            else if RegExMatch(value, "^7-Zip 探测: (.+)$", &m)
                steps.Push("检查压缩包: " m[1])
            else if RegExMatch(value, "^输出: (\d+) 个文件 / (\d+) 字节$", &m)
                steps.Push("解压出 " m[1] " 个文件（" TaskLog.FormatSize(m[2]) "）")
            else if RegExMatch(value, "^嵌套: (.+)$", &m)
                steps.Push("开始解压里面的压缩包: " m[1])
            else if RegExMatch(value, "^解压嵌套 <--> (.+)$", &m)
                steps.Push("里面的压缩包解压完成: " m[1])
            else if RegExMatch(value, "^可能是分卷包\s*<--> (.+)$", &m)
                steps.Push("可能是分卷包: " m[1])
            else if RegExMatch(value, "^打开 <--> (.+)$", &m)
                steps.Push("打开: " m[1])
            else if RegExMatch(value, "^(.+) <--> (.+)$", &m)
            {
                if (renameTarget && m[2] = renameTarget)
                    continue
                prevMove := m[2]
                steps.Push("移动: " m[1] " → " m[2])
            }
            else if RegExMatch(value, "^移动: (.+)$", &m)
            {
                if (moveTarget && m[1] = moveTarget)
                    continue
                steps.Push(value)
            }
            else if RegExMatch(value, "^复制后删除: (.+)$", &m)
            {
                prevDeleted := m[1]
                steps.Push("删除本地副本: " m[1])
            }
            else if RegExMatch(value, "^(?:renameExt|按规则改名): (.+?) -> (.+)$", &m)
            {
                prevRename := m[2]
                steps.Push("按规则改名: " m[1] " → " m[2])
            }
            else if RegExMatch(value, "^删除: (.+)（匹配 deleteExp）$", &m)
                steps.Push("删除: " m[1] "（命中排除规则）")
            else if zip.IsShortenedPath(value)
            {
                if (deletedCopy && value = deletedCopy)
                    continue
                if (value = "<tmp>")
                    steps.Push("清理临时目录")
                else if (InStr(value, "<tmp>\") = 1)
                    steps.Push("清理: " value)
                else
                    steps.Push("删除: " value)
            }
            else
                steps.Push(value)
        }
        for i, step in steps
        {
            step := StrReplace(step, "<tmp>", "临时目录")
            steps[i] := StrReplace(step, "…\", "压缩包所在目录\")
        }
        return steps
    }

    ; 保留原来的文本块格式，任务字段放在步骤之前。
    static ToText(zip, entry)
    {
        text := "[" entry.time "] " entry.file "`n"
        text .= "  结果: " (entry.result ? entry.result : "成功") "`n"
        if entry.id
        {
            text .= "  任务: " entry.id " " entry.action "`n"
            if entry.HasProp("timing") && entry.timing
                text .= "  计时: 1`n"
            if entry.HasProp("batch") && entry.batch
                text .= "  批次: " entry.batch "`n"
            submitted := entry.HasProp("submitted") ? entry.submitted : 0
            started := entry.HasProp("started") ? entry.started : 0
            finished := entry.HasProp("finished") ? entry.finished : 0
            if submitted
                text .= "  提交: " submitted "`n"
            if started
                text .= "  开始: " started "`n"
            if finished
                text .= "  结束: " finished "`n"
            totalMs := entry.HasProp("totalMs") ? entry.totalMs : 0
            if !totalMs && (entry.result = "进行中" || entry.result = "排队中")
                totalMs := zip.TaskElapsed(entry)
            if totalMs
                text .= "  总耗时: " totalMs "`n"
            if entry.HasProp("pauseNote") && entry.pauseNote
                text .= "  暂停未剔除: 1`n"
            if entry.HasProp("endUnknown") && entry.endUnknown
                text .= "  终止未知: 1`n"
            if entry.HasProp("stages") && entry.stages.Length
                for stage in entry.stages
                {
                    ; 解析出来的记录是 startMs/durMs；本进程内的阶段记录是 QPC 的 start/end
                    if stage.HasProp("startMs")
                    {
                        startMs := stage.startMs
                        durMs := stage.durMs
                    }
                    else
                    {
                        startMs := zip.StageOffsetMs(entry, stage.start)
                        endTicks := stage.end ? stage.end : zip.ClockNow()
                        durMs := Max(0, zip.ClockMs(endTicks - stage.start))
                    }
                    text .= "  阶段: " stage.id " " stage.parent " " startMs " " durMs " "
                        . stage.status " " stage.kind " " StrReplace(StrReplace(stage.name, "`r", " "), "`n", " ") "`n"
                }
            if entry.result = "进行中" || entry.result = "排队中"
                text .= "  进程: " entry.owner " " entry.token "`n  顺序: " entry.order "`n"
            if entry.controllable
                text .= "  可控: 1`n"
            if entry.codePage
                text .= "  代码页: " entry.codePage "`n"
            if entry.passwordUsed
                text .= "  密码使用: 1`n"
            if entry.password
                text .= "  密码: " entry.password "`n"
            if entry.passwordMode
                text .= "  密码模式: " entry.passwordMode "`n"
            if entry.HasProp("passwords")
            {
                for index, rec in entry.passwords
                    text .= "  密码条目: " index "`t" CacheEncode(rec.HasProp("name") ? rec.name : "")
                        . "`t" (rec.HasProp("depth") ? rec.depth : 0)
                        . "`t" ((rec.HasProp("nested") && rec.nested) ? 1 : 0)
                        . "`t" CacheEncode(rec.password)
                        . "`t" ((rec.HasProp("mode") && rec.mode) ? rec.mode : "-") "`n"
            }
            for option in entry.options
                if !(option ~= "i)^--password=")
                    text .= "  参数: " option "`n"
            for path in entry.sources
                text .= "  输入: " path "`n"
            for path in entry.outputs
                text .= "  产物: " path "`n"
        }
        if entry.files
            text .= "  输出: " entry.files " 个文件 / " entry.size " 字节`n"
        for step in entry.steps
            text .= TaskLog.FormatTaskStep(zip, entry, step) "`n"
        return RTrim(text, "`r`n")
    }

    static Detail(zip, entry)
    {
        s := "时间: " entry.time "`n操作: " TaskLog.Action(entry) "`n状态: " (entry.result ? entry.result : "成功")
        if entry.HasProp("totalMs") && entry.totalMs
            s .= "`n总耗时: " TaskLog.FormatDuration(entry.totalMs)
        if !TaskLog.EntryHasTiming(entry)
            s .= "`n无分步计时数据（旧任务）"
        else
        {
            s .= "`n计时起点: 收到启动命令后开始（点击到首次打点之前未计入；MSIX 入口时间不纳入）"
            if entry.HasProp("batch") && entry.batch
                s .= "`n批次: " entry.batch
            if entry.HasProp("pauseNote") && entry.pauseNote
                s .= "`n计时说明: 暂停期间未单独剔除，阶段耗时含暂停"
            if entry.HasProp("endUnknown") && entry.endUnknown
                s .= "`n结束时间未知: 进程被强制结束，阶段的结束时间只到最后一次记录到的事件"
        }
        if zip.IsVaultProtectedNow()
        {
            if (entry.password || entry.passwordUsed)
                s .= "`n密码: ***"
        }
        else if entry.password
        {
            ; 未开保护且不是旧版加密记录时直接显示明文。
            s .= "`n密码: " (entry.passwordMode ? "***" : entry.password)
        }
        else if entry.passwordUsed
            s .= "`n密码: ***"
        if entry.HasProp("passwords") && entry.passwords.Length
        {
            protectedNow := zip.IsVaultProtectedNow()
            for index, rec in entry.passwords
            {
                name := rec.HasProp("name") ? rec.name : ""
                label := (rec.HasProp("nested") && rec.nested) ? "嵌套第 " (rec.HasProp("depth") ? rec.depth : 0) " 层" : "外层"
                if name != ""
                    label .= " " name
                value := "***"
                if !protectedNow && !(rec.HasProp("mode") && rec.mode) && rec.password != ""
                    value := rec.password
                s .= "`n密码: " label " = " value
            }
        }
        for option in entry.options
            if !(option ~= "i)^--password=")
                s .= "`n参数: " option
        for path in entry.sources.Length ? entry.sources : [entry.file]
            s .= "`n输入: " path
        for path in entry.outputs
            s .= "`n产物: " path
        if entry.files
            s .= "`n输出: " entry.files " 个文件 / " TaskLog.FormatSize(entry.size) "（" entry.size " 字节）"
        if entry.HasProp("stages") && entry.stages.Length
        {
            s .= "`n`n耗时分解（共 " entry.stages.Length " 项" (entry.HasProp("totalMs") && entry.totalMs ? "，任务总耗时 " TaskLog.FormatDuration(entry.totalMs) : "") "）"
            depths := Map()
            for stage in entry.stages
                depths[stage.id] := (stage.parent && depths.Has(stage.parent)) ? depths[stage.parent] + 1 : 0
            for stage in entry.stages
            {
                depth := depths.Has(stage.id) ? depths[stage.id] : 0
                pad := ""
                loop depth
                    pad .= "    "
                if stage.HasProp("durMs")
                    measure := stage.status = "unknown" ? "未测量" : TaskLog.FormatDuration(stage.durMs)
                else
                {
                    endTicks := stage.end ? stage.end : zip.ClockNow()
                    measure := TaskLog.FormatDuration(Max(0, zip.ClockMs(endTicks - stage.start)))
                }
                s .= "`n" pad "- " stage.name " · " measure " · " TaskLog.StageStatusText(stage)
            }
        }
        if entry.steps.Length
        {
            SplitPath(entry.file, , &baseDir)
            steps := TaskLog.FormatTaskSteps(zip, entry, baseDir)
            s .= "`n`n处理步骤（" steps.Length " 项）"
            for i, step in steps
                s .= "`n" i ". " StrReplace(step, "`n", "`n    ")
        }
        return s
    }

    ; 设置窗口瀑布图数据：统一成活记录 id/parent/name/startMs/durMs/status/kind
    static Timeline(zip, entry)
    {
        stages := []
        if entry.HasProp("stages") && entry.stages.Length
        {
            for stage in entry.stages
            {
                if stage.HasProp("startMs")
                    stages.Push(stage)
                else
                    stages.Push({ id: stage.id, parent: stage.parent, name: stage.name,
                        startMs: zip.StageOffsetMs(entry, stage.start),
                        durMs: Max(0, zip.ClockMs((stage.end ? stage.end : zip.ClockNow()) - stage.start)),
                        status: stage.status, kind: stage.kind })
            }
        }
        ; 旧任务没有结构化阶段：不回放/解析旧文本，由界面提示“无分步计时数据”
        return stages
    }

    static Total(zip, entry)
    {
        total := entry.HasProp("totalMs") ? entry.totalMs : 0
        ; 强杀/异常退出：终止时间未知，总耗时只能给到下界——取已记录事件的最大结束位置，
        ; 不把轮询发现进程退出的时刻当成精确终点。
        if entry.HasProp("endUnknown") && entry.endUnknown
        {
            last := 0
            if entry.HasProp("stages")
                for stage in entry.stages
                    if stage.HasProp("startMs")
                        last := Max(last, stage.startMs + stage.durMs)
            return Max(total, last)
        }
        if total
            return total
        return (entry.result = "进行中" || entry.result = "排队中") ? zip.TaskElapsed(entry) : 0
    }
}
