; SmartZip 公共核心：文本编码读取、原子替换/结果 JSON 写入。
; 供配置/密码库/任务日志/下载监视/CLI 结果共用。

ReplaceUtf8TextFile(path, contents) => ReplaceTextFile(path, contents)

; 先写临时文件再替换；用于监视状态/缓存等可容忍失败、不需要配置锁的落盘路径。
WriteTextAtomic(path, text, encoding := "UTF-8")
{
    temp := path ".tmp." DllCall("GetCurrentProcessId", "UInt")
    try
    {
        out := FileOpen(temp, "w", encoding)
        try out.Write(text)
        finally out.Close()
        FileMove(temp, path, 1)
    }
    catch
        try FileDelete(temp)
}

; 无头 --result/子进程报告 JSON：只创建新文件（不覆盖已存在文件），失败时写回 JSON 格式错误。
WriteResultFileAtomic(path, text, errorLabel := "结果文件")
{
    temp := path ".tmp." DllCall("GetCurrentProcessId", "UInt")
    try
    {
        out := FileOpen(temp, "w", "UTF-8-RAW")
        try out.Write(text "`n")
        finally out.Close()
        FileMove(temp, path, 0)
        return 0
    }
    catch as err
    {
        try FileAppend("SmartZip: 无法写入" errorLabel "：" err.Message "`n", "**", "UTF-8-RAW")
        return 3
    }
    finally
    {
        if FileExist(temp)
            try FileDelete(temp)
    }
}

; 持锁状态下的原子替换；只对瞬时占用重试，持续失败仍然抛出，让调用方看到错误。
MoveFileWithRetry(source, target)
{
    loop 20
    {
        try
        {
            FileMove(source, target, 1)
            return
        }
        catch as err
        {
            if (A_Index >= 20)
                throw err
            Sleep(25)
        }
    }
}

ReplaceTextFile(path, contents, encoding := "UTF-8")
{
    tmp := path ".tmp." DllCall("GetCurrentProcessId", "UInt")
    try
    {
        f := FileOpen(tmp, "w", encoding)
        try f.Write(contents)
        finally f.Close()
        IniText.Invalidate(path)
        ; 目标文件可能正被另一个实例/设置窗口读取，替换与读共用同一把配置文件锁；
        ; 锁内再短重试，兜住外部程序（杀软/同步盘）的瞬时占用。
        WithConfigFileLock(path, () => MoveFileWithRetry(tmp, path))
        ; 密码库/配置文件写入后清掉来源探测缓存，避免同一次运行读到旧密码库内容。
        PasswordVault.InvalidateSnapshot()
    }
    finally
        if FileExist(tmp)
            try FileDelete(tmp)
}

