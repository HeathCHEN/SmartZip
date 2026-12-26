; SmartZip 流程分区（ProgressRun.ahk）：由 SmartZip.ahk 的 class SmartZip 通过 #Include 组成。

    Gui()
    {
        this.guiShow := true
        DetectHiddenWindows(1)

        g := Gui("+LastFound")
        DllCall("RegisterShellHookWindow", "UInt", WinExist())
        msgNum := DllCall("RegisterWindowMessage", "Str", "SHELLHOOK")
        OnMessage(msgNum, ShellMessage)

        g.SetFont(, "Segoe UI")
        g.BackColor := "FFFFFF"

        已用时间1 := g.Add("text", "w100"), 已用时间2 := leftVaule()
        总大小1 := rightTitle(), 总大小2 := rightVaule()

        剩余时间1 := leftTitle(), 剩余时间2 := leftVaule()
        速度1 := rightTitle(), 速度2 := rightVaule()

        文件1 := leftTitle(), 文件2 := leftVaule()
        已处理1 := rightTitle(), 已处理2 := rightVaule()

        leftTitle(), 文件3 := leftVaule()
        压缩后大小1 := rightTitle(), 压缩后大小2 := rightVaule()

        总进度1 := leftTitle(), 总进度2 := leftVaule()
        压缩率1 := rightTitle(), 压缩率2 := rightVaule()

        g.Add("text", "h1 w1")

        处理1 := g.Add("text", "xs w500")
        if this.to = "x"
            处理2 := g.Add("text", "w500")
        处理3 := g.Add("text", "w500")
        进度 := g.Add("Progress", "w500 h20")

        leftTitle() => g.Add("text", "xs w100")
        leftVaule() => g.Add("text", "yp w100 x120 Right")
        rightTitle() => g.Add("text", "yp w100 x300")
        rightVaule() => g.Add("text", "yp w100 x420 Right")

        g.Add("text")

        g.AddButton("w100 x10", "显示原始界面").OnEvent("Click", ButtonShowHide)
        暂停 := g.AddButton("x300 w100 yp")
        暂停.OnEvent("Click", ButtonPause)
        取消 := g.AddButton("w100 yp")
        取消.OnEvent("Click", ButtonCance)

        g.OnEvent("Close", Close)
        g.OnEvent("Escape", Close)

        sub() => "ahk_pid " this.pid
        g.Show("AutoSize")

        Close(*)
        {
            this.wasCancelled := true
            if ProcessExist(this.pid)
                ProcessClose(this.pid), ProcessWaitClose(this.pid)
            if this.HasOwnProp("temp")
                this.RecycleItem(this.temp, A_LineNumber, true)
            if !this.setShow
                ExitApp(this.commandReportPath || this.childReportPath ? 1 : 255)
            OnMessage(msgNum, ShellMessage, 0), g.Destroy()
        }

        ButtonShowHide(GuiCtrlObj, *)
        {
            DetectHiddenWindows(0)
            if !ProcessExist(this.pid)
                return

            if WinExist(sub())
                WinHide(sub()), GuiCtrlObj.Text := "显示原始界面"
            else
                WinShow(sub()), WinActivate(sub()), GuiCtrlObj.Text := "隐藏原始界面"
        }

        ButtonPause(GuiCtrlObj, Info)
        {
            DetectHiddenWindows(1)
            if !WinExist(sub())
                return

            textSave := GuiCtrlObj.Text
            ControlClick("Button2", sub())
            ShellMessage
            while WinExist(sub()) && GuiCtrlObj.Text = textSave
                ControlClick("Button2", sub()), Sleep(500), ShellMessage()
        }

        ButtonCance(GuiCtrlObj, Info)
        {
            DetectHiddenWindows(1)
            if !WinExist(sub())
                return
            ControlClick("Button3", sub())
            ShellMessage
            while WinExist(sub()) && !InStr(WinGetText(sub()), "否(&N)")
                ControlClick("Button3", sub()), Sleep(500)

            WinWaitActive(sub())
            WinWaitClose
            num := 0
            loop 5
                if !WinExist(sub())
                    num++

            if num = 5
                Close
        }

        DetectError()
        {
            DetectHiddenWindows(0)
            if WinExist(sub())
                return
            else
                WinShow(sub())
        }

        ShellMessage(wParam := 6, *)
        {
            ListLines(0)
            DetectHiddenWindows(1)
            static timeSave := A_TickCount

            if !this.isRunning
                Close()

            if A_TickCount - timeSave < 50 || wParam != 6 || !WinExist(sub())
                return

            IsChanged(总进度1, "总进度:")
            , IsChanged(总进度2, this.index "\" this.arr.Length)
            try
            {
                if g.Title != WinGetTitle(sub())
                    g.Title := WinGetTitle(sub())

                arr := StrSplit(WinGetText(sub()), "`n")
                for i in arr
                {
                    if InStr(i, "您真的要取消吗")
                        return
                    arr[A_Index] := SubStr(i, 1, -1)
                }

                IsChanged(进度, RegExReplace(g.Title, "(.+ )?(\d+)%.+", "$2"))
                , IsChanged(暂停, arr[2], 1)
                , IsChanged(取消, arr[3], 1)

                , IsChanged(已用时间1, arr[4])
                , IsChanged(剩余时间1, arr[5])
                , IsChanged(文件1, arr[6])

                ; IsChanged(发生错误, arr[7])

                IsChanged(总大小1, arr[8])
                , IsChanged(速度1, arr[9])
                , IsChanged(已处理1, arr[10])
                , IsChanged(压缩后大小1, arr[11])
                , IsChanged(压缩率1, arr[12])

                , IsChanged(已用时间2, arr[13])
                , IsChanged(剩余时间2, arr[14])
                , IsChanged(文件2, arr[15])

                index := 16

                if this.to = "a"
                    IsChanged(文件3, arr[index++ ])

                if IsNumber(arr[index++ ])	;发生错误
                    DetectError()	; IsChanged(发生错误2, arr[index -1])
                else
                    index--

                IsChanged(总大小2, arr[index++ ])	;16
                , IsChanged(速度2, arr[index++ ])	;17
                , IsChanged(已处理2, arr[index++ ])	;18
                , IsChanged(压缩后大小2, arr[index++ ])	;19
                , IsChanged(压缩率2, arr[index++ ])	;20

                , IsChanged(处理1, arr[index++ ])	;21

                index++
                if this.to = "x"
                    IsChanged(处理2, arr[index - 1])	;22

                IsChanged(处理3, arr[index])	;23
            }
            timeSave := A_TickCount
            ListLines(1)
            IsChanged(obj, value, text := 0)
            {
                if !text
                {
                    if obj.Value != value
                        obj.Value := value
                } else if obj.Text != value
                    obj.Text := value
            }
        }
    }

    Run7z(is7z := false, xa := "x", path := "", args := "", hide := false, log := true, linenum := "")
    {
        ; 解压时自动确认 7-Zip 的警告/收尾提示，避免 7zG 停在带「关闭」按钮的完成窗口；
        ; 密码输入框不是 Yes/No 查询，仍会正常弹出。
        if xa = "x"
            args .= " -y"
        runStage := this.StageBegin(xa = "x" ? "实际解压" : "压缩", "group")
        if this.HasOwnProp("manualPasswordPending") && this.manualPasswordPending
        {
            this.DeleteProp("manualPasswordPending")
            this.BeginManualPasswordStages()
        }
        this.pid := ""
        this.cmdHide := false
        ; 静默模式没有地方处理 7zG 的弹窗/密码框，统一改用 7z.exe 控制台版，
        ; 避免 CLI/后台任务卡在 GUI 交互上。
        silent := this.SilentMode()
        use7z := is7z || silent
        if !use7z
            SetTimer(WinGetPID, 10)
        else if !this.guiShow
            this.cmdHide := true
        ;解压引擎直接写进 7zG 窗口标题，不再单独弹一个悬浮提示
        if !use7z
            SetTimer(EngineTitle, 10)
        if use7z
        {
            ; 静默模式自己启动 7z.exe 并立刻加入 job：即使刚启动就被外部强杀，
            ; 也不会留下控制台版 7z 子进程。
            pid := 0
            try
                Run(QuoteArg(this.7z) " " xa " " QuoteArg(path) " " args, , (hide || silent) ? "hide" : "", &pid)
            catch
                pid := 0
            if pid
            {
                this.AssignPidToKillJob(pid)
                h := this.OpenProcessForWait(pid)
                while ProcessExist(pid)
                {
                    WatchService.PumpNotify()
                    Sleep(30)
                }
                this.exitCode := h ? this.ProcessExitCode(h) : 0
                if h
                    DllCall("CloseHandle", "Ptr", h)
            }
            else
                this.exitCode := -1
        }
        else
        {
            jobTimer := ObjBindMethod(this, "AssignChildProcessesToKillJob")
            prepTimer := ObjBindMethod(this, "ClosePrepWhen7zGVisible")
            SetTimer(jobTimer, 100)
            SetTimer(prepTimer, 100)
            pid := 0
            try
                Run(QuoteArg(this.7zG) " " xa " " QuoteArg(path) " " args, , hide ? "hide" : "", &pid)
            catch
                pid := 0
            ; 记下 7zG 的 PID：密码框检测靠它，不再用 WMI 猜进程
            this.pid := pid
            if pid
            {
                this.AssignPidToKillJob(pid)
                h := this.OpenProcessForWait(pid)
                while ProcessExist(pid)
                {
                    WatchService.PumpNotify()
                    Sleep(30)
                }
                this.exitCode := h ? this.ProcessExitCode(h) : 0
                if h
                    DllCall("CloseHandle", "Ptr", h)
            }
            else
                this.exitCode := -1
            ; 7zG 一退出就结束“继续解压”的计时，后续清理不再算进解压耗时
            this.FinishManualPasswordStages()
            SetTimer(prepTimer, 0)
            SetTimer(jobTimer, 0)
            this.AssignChildProcessesToKillJob()
            SetTimer(EngineTitle, 0)
            this.ClosePrepStatus()
        }

        SetTimer(WinGetPID, 0)
        if !use7z
            WinGetPID()
        if log
            this.Loging('[' this.exitCode '] ' (xa = 'x' ? "解压" : "压缩") " <--> " path, linenum)
        this.StageEnd(runStage, this.exitCode = 0 ? "ok" : (this.wasCancelled ? "cancel" : "fail"), "退出码 " this.exitCode)

        WinGetPID()
        {
            ; 只认当前进程的直接子 7zG：不用 WMI + WinWait，避免 7zG 退出后每个计时器
            ; 空等 3 秒，把 RunWait 返回和任务总耗时拖长几十秒。
            static tries := 0
            pids := this.ChildProcessIds("7zG.exe")
            if !pids.Length
            {
                if ++tries > 300
                    SetTimer(WinGetPID, 0)
                return
            }
            tries := 0
            DetectHiddenWindows(1)
            this.pid := pids[1]
            if this.to = "x" && this.excludeArgs
            {
                while (!GetSize())
                {
                    if A_TickCount - this.now > 1000
                        break
                }
                if RegExMatch(GetSize(), "(.+) MB$", &size)
                    this.currentSize := size[1] * 1024 * 1024
            }
            SetTimer(WinGetPID, 0)

            GetSize()
            {
                size := ""
                try
                    size := ControlGetText("Static15", "ahk_pid " this.pid)
                return size
            }
        }

        EngineTitle()
        {
            if !this.pid
                return
            DetectHiddenWindows(1)
            try
            {
                if !(hwnd := WinExist("ahk_pid " this.pid))
                    return
                suffix := " · 7-Zip（7zG）"
                title := WinGetTitle(hwnd)
                if !InStr(title, suffix)
                    WinSetTitle(title suffix, hwnd)
            }
        }
    }

    ; 大文件识别/预检/扫描阶段的早期可见状态。NoActivate 避免抢焦点，
    ; 扫描结束或进入 7zG 前由 ClosePrepStatus() 关闭。
    ShowPrepStatus(text)
    {
        if this.prepGui
        {
            this.SetPrepStatus(text)
            return
        }
        try
        {
            g := Gui("+AlwaysOnTop -MinimizeBox -MaximizeBox", "SmartZip - 正在准备")
            g.SetFont("s10")
            this.prepText := g.AddText(PopupStyle.TextOptions("w460"), text)
            this.prepGui := g
            PopupStyle.Apply(g)
            g.Show("AutoSize Center NoActivate")
            Sleep(50)
        }
        catch
        {
            this.prepGui := ""
            this.prepText := ""
        }
    }

    SetPrepStatus(text)
    {
        if !this.prepGui
            return
        try
        {
            this.prepText.Value := text
            Sleep(20)
        }
    }

    ClosePrepStatus()
    {
        if !this.prepGui
            return
        PopupStyle.Forget(this.prepGui)
        try this.prepGui.Destroy()
        this.prepGui := ""
        this.prepText := ""
    }

    ; 7zG 的进度/密码窗口真正可见后再收起准备状态，避免中间出现一段空白。
    ClosePrepWhen7zGVisible()
    {
        if !this.prepGui
            return
        hwnd := WinExist("ahk_exe 7zG.exe")
        if hwnd && DllCall("IsWindowVisible", "Ptr", hwnd)
            this.ClosePrepStatus()
    }

    ; 让解压子进程随 SmartZip 一起结束：Windows Job Object + KILL_ON_JOB_CLOSE。
    ; 正常失败、外部强杀 SmartZip、UI 取消都不会把 7z/7zG/UnRAR 留在系统里。
    EnsureKillJob()
    {
        static job := 0
        if job
            return job
        job := DllCall("CreateJobObjectW", "Ptr", 0, "Ptr", 0, "Ptr")
        if !job
            return 0
        ; JOBOBJECT_EXTENDED_LIMIT_INFORMATION：x64 144 字节 / x86 112 字节，
        ; LimitFlags 在偏移 16（PerProcessUserTimeLimit + PerJobUserTimeLimit 之后）。
        size := A_PtrSize = 8 ? 144 : 112
        info := Buffer(size, 0)
        NumPut("UInt", 0x2000, info, 16)   ; JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE
        if !DllCall("SetInformationJobObject", "Ptr", job, "Int", 9, "Ptr", info.Ptr, "UInt", size)
        {
            DllCall("CloseHandle", "Ptr", job)
            job := 0
        }
        return job
    }

    AssignPidToKillJob(pid)
    {
        if !pid
            return false
        job := this.EnsureKillJob()
        if !job
            return false
        ; PROCESS_TERMINATE(0x0001) | PROCESS_SET_QUOTA(0x0100)
        h := DllCall("OpenProcess", "UInt", 0x0001 | 0x0100, "Int", false, "UInt", pid, "Ptr")
        if !h
            return false
        ok := DllCall("AssignProcessToJobObject", "Ptr", job, "Ptr", h)
        DllCall("CloseHandle", "Ptr", h)
        return ok
    }

    OpenProcessForWait(pid)
    {
        if !pid
            return 0
        ; SYNCHRONIZE(0x00100000) | PROCESS_QUERY_LIMITED_INFORMATION(0x1000)
        return DllCall("OpenProcess", "UInt", 0x00100000 | 0x1000, "Int", false, "UInt", pid, "Ptr")
    }

    ProcessExitCode(h)
    {
        code := -1
        if h && DllCall("GetExitCodeProcess", "Ptr", h, "UIntP", &code)
            return code
        return -1
    }

    ; 只认当前 SmartZip 进程的直接子进程，避免把系统里其它 7z 进程拉进 job。
    AssignChildProcessesToKillJob()
    {
        ; 用 ToolHelp 直接枚子进程，不再走 WMI：WMI 偶尔会阻塞数秒，拖长任务结束时间。
        for name in ["7z.exe", "7zG.exe", "UnRAR.exe", "WinRAR.exe", "tar.exe"]
            for pid in this.ChildProcessIds(name)
                this.AssignPidToKillJob(pid)
    }

    RecycleItem(souce, lineNum, delete := false)
    {
        try
        {
            if delete || TestPermanentDeleteMode()
                DirExist(souce) ? DirDelete(souce, 1) : FileDelete(souce)
            else
                FileRecycle(souce)
            this.Loging(souce, lineNum, 1)
        }
    }

    ; delSource 删除源文件：按完整路径逐个删除并检查结果；失败时记录清晰日志/失败项，
    ; 不静默吞掉，也不把残留源文件当成已完成。
    DeleteSourceAfterExtract(src, lineNum)
    {
        if !src
            return false
        displaySrc := WatchStripInProgressSuffix(src)
        if !FileExist(src)
            return true
        permanent := TestPermanentDeleteMode()
        reason := ""
        try
        {
            if permanent
                FileDelete(src)
            else
                FileRecycle(src)
        }
        catch as err
            reason := err.Message
        if FileExist(src)
        {
            if !reason
                reason := "未知错误"
            reason := (permanent ? "永久删除失败（测试删除模式；文件被占用或权限不足）："
                : "回收站操作失败（文件被占用、权限不足或回收站不可用）：") reason
            this.sourceDeleteFailures.Push({ file: displaySrc, reason: reason })
            this.AddStep("删除源文件失败: " displaySrc " / " reason)
            this.AddFailure(displaySrc, "解压完成但删除源文件失败：" reason)
            try WatchLog("删除源文件失败: " displaySrc " / " reason)
            return false
        }
        this.deletedSources.Push(displaySrc)
        this.Loging(displaySrc, lineNum, 1)
        ShellNotifyDeleted(src)
        try WatchLog("已删除源文件: " displaySrc)
        return true
    }

    ;启动进程并丢弃输出，用于只需要退出码的探测（不经过 cmd.exe）。
    RunQuiet(cmdLine)
    {
        this.RunCmd(cmdLine, "CP0", (*) => "")
        return this.cmdExitCode
    }

    ;https://www.autohotkey.com/boards/viewtopic.php?t=93944
    RunCmd(CmdLine, Codepage := "CP0", fn := "") {
        this.cmdExitCode := -1
        DllCall("CreatePipe", "PtrP", &hPipeR := 0, "PtrP", &hPipeW := 0, "Ptr", 0, "Int", 0)
        , DllCall("SetHandleInformation", "Ptr", hPipeW, "Int", 1, "Int", 1)
        , DllCall("SetNamedPipeHandleState", "Ptr", hPipeR, "UIntP", &PIPE_NOWAIT := 1, "Ptr", 0, "Ptr", 0)

        , P8 := (A_PtrSize = 8)
        , SI := Buffer(P8 ? 104 : 68, 0)	; STARTUPINFO structure
        , NumPut("UInt", P8 ? 104 : 68, SI)	; size of STARTUPINFO
        , NumPut("UInt", STARTF_USESTDHANDLES := 0x100, SI, P8 ? 60 : 44)	; dwFlags
        , NumPut("Ptr", hPipeW, SI, P8 ? 88 : 60)	; hStdOutput
        , NumPut("Ptr", hPipeW, SI, P8 ? 96 : 64)	; hStdError
        , PI := Buffer(P8 ? 24 : 16)	; PROCESS_INFORMATION structure

        If !DllCall("CreateProcess", "Ptr", 0, "Str", CmdLine, "Ptr", 0, "Int", 0, "Int", True, "Int", 0x08000000 | DllCall("GetPriorityClass", "Ptr", -1, "UInt"), "Int", 0
            , "Ptr", 0, "Ptr", SI.ptr, "Ptr", PI.ptr)
            Return Format("{1:}", "", -1, DllCall("CloseHandle", "Ptr", hPipeW), DllCall("CloseHandle", "Ptr", hPipeR))

        DllCall("CloseHandle", "Ptr", hPipeW)
        , this.CMDPID := NumGet(PI, P8 ? 16 : 8, "UInt")
        , File := FileOpen(hPipeR, "h", Codepage)
        , LineNum := 1, sOutput := ""

        if this.CMDPID
            this.AssignPidToKillJob(this.CMDPID)

        pumpTick := A_TickCount
        While (this.CMDPID + DllCall("Sleep", "Int", 0)) && DllCall("PeekNamedPipe", "Ptr", hPipeR, "Ptr", 0, "Int", 0, "Ptr", 0, "Ptr", 0, "Ptr", 0)
        {
            ; 监视进程在阻塞命令（列目录/预检/探针）期间也持续排空目录变更通知，避免事件丢失。
            if (A_TickCount - pumpTick) >= 20
            {
                pumpTick := A_TickCount
                WatchService.PumpNotify()
            }
            While this.CMDPID && !File.AtEOF
                Line := File.ReadLine(), sOutput .= fn ? Fn.Call(LineNum++ , Line) : this.CheckCMD(LineNum++ , Line)
        }

        this.CMDPID := 0
        hProcess := NumGet(PI, 0, "Ptr")
        hThread := NumGet(PI, A_PtrSize, "Ptr")

        if hProcess
        {
            code := 0
            DllCall("GetExitCodeProcess", "Ptr", hProcess, "UIntP", &code, "Int")
            this.cmdExitCode := code
        }
        DllCall("CloseHandle", "Ptr", hProcess)
        DllCall("CloseHandle", "Ptr", hThread)
        DllCall("CloseHandle", "Ptr", hPipeR)

        Return sOutput
    }

    CheckCMD(what := "unZip", line := "")
    {
        static check, checkSave := "", whatSave := what, cmdArgs

        if Type(what) = "String"
        {
            if !checkSave
            {
                ; checkSave := { error: Map(), errorExp: Map(), errorrContinueExp: Map(), success: Map(), successExp: Map() }
                checkSave := { error: Map(), errorExp: Map(), success: Map(), successExp: Map() }
                ini.ReadLoop(what "CheckError", checkSave.error, , true)
                ini.ReadLoop(what "CheckErrorExp", checkSave.errorExp, , true)
                ; ini.ReadLoop(what "CheckErrorContinueExp", checkSave.errorrContinueExp, , true)
                ini.ReadLoop(what "CheckSuccess", checkSave.success, , true)
                ini.ReadLoop(what "CheckSuccessExp", checkSave.successExp, , true)
            }
            check := {}
            for i in checkSave.OwnProps()
                check.%i% := checkSave.%i%.Clone()

            this.isCmdReturn := false
            this.error := true
            cmdArgs := line
            if this.cmdLog
                this.testLog .= '`n#####`n' cmdArgs '`n'

            this.RunCmd(cmdArgs)

        } else if line
        {
            if this.isCmdReturn
                return

            if this.cmdLog
                this.testLog .= "[" what "] " line '`n'

            if what = "unZip"
            {
                if InStr(line, "Cannot open the file as archive") || InStr(line, "Unexpected end of archive")
                    this.SetFail("无法读取压缩包（不是压缩包、格式不支持或文件已损坏）")
                else if InStr(line, "Wrong password?")
                    this.SetFail("密码错误或压缩包已加密")
                else if InStr(line, "Data Error") || InStr(line, "CRC Failed")
                    this.SetFail("压缩包数据损坏（CRC 校验失败）")
                if InStr(line, "ERROR")
                    this.lastErrorLine := Trim(line)
            }

            ; for i in check.errorrContinueExp
            ;     if line ~= i && --check.errorrContinueExp[i] < 1
            ;         return (this.continue := true, LogAndReturn(1, A_LineNumber))

            for i in check.error
                if InStr(line, i) && --check.error[i] < 1
                    return LogAndReturn(2, A_LineNumber)

            for i in check.errorExp
                if line ~= i && --check.errorExp[i] < 1
                    return LogAndReturn(3, A_LineNumber)

            for i in check.success
                if InStr(line, i) && --check.success[i] < 1
                    return LogAndReturn(4, A_LineNumber)

            for i in check.successExp
                if line ~= i && --check.successExp[i] < 1
                    return LogAndReturn(5, A_LineNumber)

            if whatSave = "unZip" && (line ~= "^ +[1-9]+%") && !(line ~= "^ +[1-9]+%.+Open$" || line ~= "^ +[1-9]+%$")
                return LogAndReturn(6, A_LineNumber)

            LogAndReturn(num, lineNum)
            {
                this.isCmdReturn := true
                ProcessClose(this.CMDPID), ProcessWaitClose(this.CMDPID)
                this.CMDPID := 0
                if num < 4
                    this.error := 1
                else
                    this.error := 0
                this.Loging(cmdArgs "`n[" what '] ' line, lineNum, this.error ? 3 : 4)
            }
        }
    }

