; SmartZip 流程分区（CompressOpen.ahk）：由 SmartZip.ahk 的 class SmartZip 通过 #Include 组成。

    OpenZip()
    {
        SplitPath(this.arr[1], , &dir, &ext, &nameNoExt)

        if !this.muilt
        {
            extForOpen := Map()
            ini.ReadLoop("extForOpen", extForOpen, true)

            path := ' "' this.arr[1] '" '

            If DirExist(this.arr[1])
                this.error := true
            else if (this.IsArchive(ext) || extForOpen.Has(ext))
                this.error := false
            else
            {
                if this.logLevel
                    this.log .= '`n#####`n' this.arr[1] '`n'
                this.CheckCMD("openZip", '"' this.7z '" l ' path)
            }

            if !this.error
            {
                Run('"' this.7zFM '"' path, , , &pid)
                this.Loging("打开 <--> " path, A_LineNumber)
            }
        }

        if this.muilt || this.error
        {
            args := ini.openAdd
            zipName := this.muilt ? StrReplace(RegExReplace(A_WorkingDir, ".+\\"), ":") : DirExist(this.arr[1]) ? RegExReplace(this.arr[1], ".+\\") : nameNoExt
            ext := RegExReplace(args, '(.+?)".*', "$1")
            this.CompressTo(this.AUO(zipName, ext), ext, args this.TaskPaths(this.arr))
        }
    }

    CreateZip()
    {
        SplitPath(this.arr[1], , , , &nameNoExt)

        count := 0
        for i in this.arr
            if DirExist(i)
                count++
        hideBool := IsHide()

        values := this.commandOptions.values
        sourceDir := A_WorkingDir
        if values.Has("output")
            SetWorkingDir(values["output"])
        customName := values.Get("name", "")
        if customName && count = this.arr.Length && count > 1
            throw ValueError("指定压缩包名称时，请单独压缩每个文件夹。")

        format := StrLower(values.Get("format", ini.compressFormat || "zip"))
        if !InStr("|zip|7z|tar|", "|" format "|")
            throw ValueError("--format 支持 zip、7z 或 tar。")
        args := this.CompressionArguments(format, values)
        ; 开启密码库保护时，先把本任务使用的 CLI/设置密码纳入任务密码记录：
        ; 交互模式可解锁密码库后 sealed 保存；静默模式只复用已记住凭据，绝不弹窗。
        if this.vaultProtected && values.Get("password", ini.compressPassword || "") != ""
        {
            if this.SilentMode()
            {
                ; 静默模式只复用已记住凭据来 sealed 保存任务密码，不能弹解锁窗口。
                vault := 0
                try vault := PasswordVault.Read()
                catch
                    vault := 0
                if vault
                {
                    credential := PasswordVault.Remembered(vault)
                    if credential
                    {
                        try
                        {
                            PasswordVault.Open(vault, credential)
                            this.vaultCredential := credential
                        }
                        catch
                            this.vaultCredential := 0
                    }
                }
            }
            else
            {
                vault := 0
                try vault := PasswordVault.Read()
                catch as err
                    MsgBox(err.Message, "SmartZip - 密码库", "Icon!")
                if IsObject(vault) && vault
                {
                    try PasswordVault.WithSessionUnlock(vault, () => this.UnlockTaskPasswordLibrary(vault))
                    catch as err
                        MsgBox(err.Message, "SmartZip - 密码库", "Icon!")
                }
            }
        }
        ext := "." format

        if count = this.arr.Length	;全是文件夹,单独添加
        {
            for i in this.arr
            {
                if this.wasCancelled
                    break
                hideBool := IsHide(i)
                if count > 1 && !hideBool && !this.guiShow
                    this.Gui
                zipName := this.AUO(customName ? customName : RegExReplace(i, ".*\\"), ext)
                this.temp := zipName ext
                this.index := A_Index
                this.CompressTo(zipName, ext, args " " QuoteArg(RTrim(i, "\") "\*"), hideBool, hideBool || count > 1)

            }
            return

        } else if this.arr.Length = 1	;单个文件
            this.CompressTo(this.AUO(customName ? customName : nameNoExt, ext), ext, args this.TaskPaths(this.arr), hideBool, hideBool)
        else	;文件文件夹混合
            this.CompressTo(this.AUO(customName ? customName : RegExReplace(sourceDir, ".+\\"), ext), ext, args this.TaskPaths(this.arr), hideBool, hideBool)

        IsHide(dir := "")
        {
            countSzie := 0
            if dir
            {
                loop files dir "\*.*", "RDF"
                    if (countSzie += A_LoopFileSizeMB) > this.hideRunSize
                        return false
                return true
            }

            for i in this.arr
            {
                if DirExist(i)
                {
                    loop files i "\*.*", "RDF"
                        if (countSzie += A_LoopFileSizeMB) > this.hideRunSize
                            return false
                } else
                    countSzie += FileGetSize(i, "M")
                if countSzie > this.hideRunSize
                    return false
            }
            return true
        }
    }

    ;根据设置和命令行参数生成 7-Zip 的压缩参数（不含输入路径）。
    CompressionArguments(format, values)
    {
        password := values.Get("password", ini.compressPassword || "")
        if format = "tar" && password != ""
            throw ValueError("tar 格式不支持密码，请改用 zip 或 7z。")
        if password != ""
            this.taskPassword := password

        args := " -t" format
        level := values.Get("level", ini.compressLevel)
        if level != ""
        {
            if !(level ~= "^[0-9]$")
                throw ValueError("压缩级别需要 0 到 9 的整数。")
            args .= " -mx=" level
        }
        if password != ""
        {
            args .= " " QuoteArg("-p" password)
            if format = "zip"
                args .= " -mem=AES256"
        }
        if format = "7z"
        {
            encryptHeader := values.Get("encrypt-header", ini.compressHeader ? "on" : "off")
            if password != "" && encryptHeader = "on"
                args .= " -mhe=on"
            method := StrLower(values.Get("method", ini.compressMethod || "lzma2"))
            if !(method ~= "^[a-z0-9]+$")
                throw ValueError("压缩方法只能包含字母和数字。")
            if method != "lzma2"
                args .= " -m0=" method
            solid := values.Get("solid", ini.compressSolid ? "on" : "off")
            args .= solid = "on" ? " -ms=on" : " -ms=off"
        }
        threads := Integer(values.Get("threads", ini.compressThreads || 0))
        if threads > 0
            args .= " -mmt=" threads
        volume := StrLower(values.Get("volume", ini.compressVolume || ""))
        if volume != ""
        {
            if !(volume ~= "^\d{1,6}[bkmg]?$")
                throw ValueError("分卷大小需要类似 100m、1g 的格式。")
            args .= " -v" volume
        }
        patterns := []
        ini.ReadLoop("compressExclude", patterns)
        for pattern in patterns
            if pattern != ""
                args .= " " QuoteArg("-x!" pattern)
        ;命令行 --exclude-ext / --exclude-name 已经在解析时转成了带引号的 -x! 参数
        for exclude in this.commandOptions.excludes
            args .= " " exclude
        if values.Get("delete-source", ini.compressDeleteSource ? "on" : "off") = "on"
            args .= " -sdel"
        return args
    }

    CompressTo(base, ext, args, isConsole := false, hide := false)
    {
        ;args 形如 -tzip ...；扩展名由这里拼接，路径统一交给 QuoteArg。
        archive := base ext
        tail := args
        if SubStr(tail, 1, StrLen(ext) + 1) = ext '"'
            tail := SubStr(tail, StrLen(ext) + 2)
        this.Run7z(isConsole, "a", archive, tail, hide, , A_LineNumber)
        path := archive
        if this.exitCode = 255
            this.wasCancelled := true
        else if this.exitCode <= 1 && (FileExist(path) || FileExist(path ".001"))
        {
            if FileExist(path)
                this.AddOutput(path)
            else
                ;分卷压缩只把第一卷作为产物，后续卷交给解压时自动识别。
                this.AddOutput(path ".001")
            if this.exitCode
                this.AddFailure(path, "压缩完成，但 7-Zip 报告有文件未能完整添加")
        }
        else
            this.AddFailure(path, "未能创建压缩包（7-Zip 退出码 " this.exitCode "）")
    }

