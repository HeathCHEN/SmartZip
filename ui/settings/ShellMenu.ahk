; 设置页后端分区（ShellMenu.ahk）：SmartZip 设置窗口对应页面/功能的 AHK 桥接逻辑。
; 由 ui/SettingsPanel.ahk 的 class SettingsPanel 通过 #Include 组成；只调用公共核心模块。

    RegisterMenu(args)
    {
        sendTo := args[2] = "sendto"
        menuPath := A_ScriptDir "\Contextmenu"
        if !sendTo
        {
            if FileExist(menuPath ".ahk")
                menuPath := '"' A_AhkPath '" "' menuPath '.ahk" '
            else
                menuPath := '"' menuPath '.exe" '
        }
        selected := []
        any := false
        for i, key in this.menuKeys
        {
            if !args.Has(i + 2)
                break
            selected.Push(args[i + 2] = "1")
            any := any || selected[i]
        }
        if sendTo
        {
            for i, key in this.menuKeys
            {
                if i > selected.Length
                    break
                command := this.menuCommands[i]
                link := this.ShortcutPath(ini.%key%)
                if selected[i] && !this.IsShortcutRegistered(link, command)
                    FileCreateShortcut(A_ScriptFullPath, link, , command)
                else if !selected[i]
                    try FileDelete(link)
            }
            this.Send("notice", (any ? "已注册" : "已删除") "发送到菜单")
            return
        }

        fileRoot := "HKCU\SOFTWARE\Classes\*\shell\SmartZip"
        folderRoot := "HKCU\SOFTWARE\Classes\Directory\shell\SmartZip"

        ; 改动前导出相关键，写一份可直接 reg import 的回滚脚本
        backupDir := this.BackupMenuRegistry()

        fileExists := this.RegKeyExists(fileRoot)
        folderExists := this.RegKeyExists(folderRoot)
        fileOwned := fileExists && this.SmartZipMenuRoot(fileRoot)
        folderOwned := folderExists && this.SmartZipMenuRoot(folderRoot)

        ; 升级时清掉旧版平铺菜单项；只删能确认属于 SmartZip 的键，第三方同名项一律保留
        removed := []
        for path in this.legacyMenuRegistry
        {
            full := "HKCU\SOFTWARE\Classes\" path
            if this.LegacyMenuKeyOwned(full)
            {
                try
                {
                    RegDeleteKey(full)
                    removed.Push(path)
                }
            }
        }

        ; 只重建确认属于 SmartZip 的当前根键，避免误删/重写第三方同名项
        if fileOwned
            try RegDeleteKey(fileRoot)
        if folderOwned
            try RegDeleteKey(folderRoot)
        ini.Write(1, "contextMenuApplied", "menu")
        if !any
        {
            msg := "已删除 SmartZip 静态右键子菜单。"
            if this.ShellPackageInstalled()
                msg .= "Windows 11 一级菜单包仍会在文件菜单提供 SmartZip 入口。"
            if backupDir
                msg .= "注册表备份：" backupDir
            this.Send("notice", msg)
            return
        }

        ; 同名根键存在但归属证据不足时，原样保留，不覆盖第三方级联。
        conflicts := []
        writeFile := true
        writeFolder := true
        if fileExists && !fileOwned
        {
            writeFile := false
            conflicts.Push("*\shell\SmartZip")
        }
        if folderExists && !folderOwned
        {
            writeFolder := false
            conflicts.Push("Directory\shell\SmartZip")
        }

        ; 装了 Windows 11 一级菜单包时，文件项由 MSIX 的 IExplorerCommand 提供；
        ; 静态文件子菜单再用 LegacyDisable 隐藏，避免「显示更多选项」里出现两份。
        packageInstalled := this.ShellPackageInstalled()
        icon := FileExist(candidate := RelativePath(ini.icon)) ? candidate : ""
        if writeFile
            this.WriteMenuRoot(fileRoot, icon, packageInstalled)
        if writeFolder
            this.WriteMenuRoot(folderRoot, icon, false)
        for i, key in this.menuKeys
        {
            if i > selected.Length || !selected[i]
                continue
            command := this.menuCommands[i]
            if command && !FileExist(A_ScriptDir "\Contextmenu.ahk") && !FileExist(A_ScriptDir "\Contextmenu.exe")
                throw Error("找不到右键菜单程序。")
            label := this.LocalizedMenuLabel(i, ini.%key%)
            invoke := command ? menuPath command : '"' A_ScriptFullPath '"'
            if command = "preview"
                invoke .= ' "%1"'
            if writeFile
                this.WriteMenuItem(fileRoot, this.menuVerbs[i], label, icon, invoke)
            ; 「用 7-Zip 打开」「创建压缩包」「打开设置」对文件夹同样适用
            if writeFolder && (i = 1 || i = 3 || i = 5)
                this.WriteMenuItem(folderRoot, this.menuVerbs[i], label, icon, invoke)
        }
        if writeFile && packageInstalled
            msg := "已更新 SmartZip 右键设置。Windows 11 一级菜单包已安装：文件项由它提供，静态文件子菜单已隐藏；目录项保留静态 SmartZip 子菜单，「显示更多选项」里也只有一份。"
        else if writeFile
            msg := "已更新 SmartZip 右键子菜单。Windows 10 直接显示在一级菜单；Windows 11 默认在「显示更多选项」里，可在上方启用经典菜单。"
        else
            msg := "文件级联未改写：同名 SmartZip 菜单键不属于本程序，已原样保留。"
        if backupDir
            msg .= " 注册表备份：" backupDir
        this.Send("notice", msg)
        if removed.Length
            this.Send("notice", "已清理旧版 SmartZip 菜单项：" this.JoinText(removed, "、"))
        if conflicts.Length
            this.Send("notice", "同名 SmartZip 右键键归属不明或属于其他程序，已保留未改写：" this.JoinText(conflicts, "、"))
    }

    ; 导出当前 SmartZip 菜单相关键，返回备份目录；即使原本没有键也会建目录并生成回滚脚本
    BackupMenuRegistry()
    {
        keys := []
        keys.Push("HKCU\SOFTWARE\Classes\*\shell\SmartZip")
        keys.Push("HKCU\SOFTWARE\Classes\Directory\shell\SmartZip")
        for path in this.legacyMenuRegistry
            keys.Push("HKCU\SOFTWARE\Classes\" path)

        existing := []
        for key in keys
            if this.RegKeyExists(key)
                existing.Push(key)

        stamp := FormatTime(A_Now, "yyyyMMdd-HHmmss")
        dir := A_ScriptDir "\backup\menu-" stamp
        try DirCreate(dir)
        catch as err
            throw Error("无法创建注册表备份目录：" err.Message)
        restore := []
        restore.Push("@echo off")
        restore.Push("chcp 65001 >nul")
        restore.Push("REM Restore SmartZip context menu registry keys captured before applying.")
        ; reg import 只合并、不会删除后来新增的值（例如 LegacyDisable），
        ; 回滚时先把这些已知键整个删掉，再导入当时存在的备份。
        for key in keys
            restore.Push('reg delete "' key '" /f >nul 2>&1')
        for key in existing
        {
            name := RegExReplace(SubStr(key, InStr(key, "Classes\") + 8), '[\\*?/:"<>|]', "_")
            file := dir "\" name ".reg"
            if RunWait('reg.exe export "' key '" "' file '" /y', , "Hide") != 0
                throw Error("注册表备份失败：" key)
            restore.Push('reg import "' file '"')
        }
        FileAppend(this.JoinText(restore, "`r`n"), dir "\restore-menu.cmd", "UTF-8")
        return dir
    }

    JoinText(items, sep := "、")
    {
        out := ""
        for item in items
            out .= (out ? sep : "") item
        return out
    }

    RegKeyExists(key)
    {
        return RunWait('reg.exe query "' key '"', , "Hide") = 0
    }

    ; 组合归属判定：历史键名只是候选，不能单独证明。
    ; 还必须同时有产品路径/元数据（目录段含 SmartZip、或当前程序目录）和历史子命令结构。
    SmartZipMenuRoot(root)
    {
        if !this.RegKeyExists(root)
            return false
        ; 固定键名是已知注册标识之一
        if !(root ~= "i)\\shell\\SmartZip$")
            return false
        ; 历史子命令结构（已知 verb + command 有产品路径证据）
        if !this.HistoricalMenuStructure(root)
            return false
        return true
    }

    ; 产品路径/元数据证据必须同时满足：
    ;   1) 可执行文件名是已知本产品程序（SmartZip.exe / Contextmenu.exe / SmartZip.Settings.exe）；
    ;   2) 路径目录符合 SmartZip 产品目录规则（当前程序目录、SmartZip、SmartZip_4.0、LegacySmartZip 等），
    ;      不是“目录名里碰巧含 smartzip”就算（SmartZipViewer 判模糊）。
    ; 参数、%1、显示名、图标文字、单独 exe 文件名都不参与判断；模糊或缺失即保留。
    ProductPathEvidence(text)
    {
        if !text
            return false
        path := text
        if RegExMatch(text, '^\s*"([^"]+)"', &m)
            path := m[1]
        else if RegExMatch(text, '^\s*([^\s]+)', &m)
            path := m[1]
        path := RegExReplace(path, ',\d+$', "")
        SplitPath(path, &name, &dir)
        if !this.IsKnownSmartZipExe(name)
            return false

        lowDir := StrLower(RTrim(dir, "\"))
        appDir := StrLower(RTrim(A_ScriptDir, "\"))
        appPrefix := appDir "\"
        if (lowDir = appDir || InStr(lowDir, appPrefix) = 1)
            return true
        for segment in StrSplit(lowDir, "\")
            if this.IsSmartZipProductDir(segment)
                return true
        return false
    }

    IsKnownSmartZipExe(name)
    {
        low := StrLower(name)
        return low = "smartzip.exe" || low = "contextmenu.exe" || low = "smartzip.settings.exe"
    }

    ; 合理的产品目录名：SmartZip、SmartZip_4.0、SmartZip-4.0、SmartZip 4.0、LegacySmartZip 等。
    ; SmartZipViewer / SmartZipTools / SmartZip2 这类后面直接跟字母或数字的判模糊。
    IsSmartZipProductDir(segment)
    {
        if (segment = "")
            return false
        if (segment = "%smartzipdir%")
            return true
        if RegExMatch(segment, 'i)^smartzip(?:$|[ _.\-])')
            return true
        if RegExMatch(segment, 'i)smartzip$')
            return true
        return false
    }

    ; 历史子命令结构：至少一个已知 verb，且它的 command 有产品路径证据。
    HistoricalMenuStructure(root)
    {
        for verb in this.menuVerbs
        {
            sub := root "\shell\" verb
            if !this.RegKeyExists(sub)
                continue
            cmd := ""
            try cmd := RegRead(sub "\command")
            if this.ProductPathEvidence(cmd)
                return true
        }
        return false
    }

    ; 旧版平铺键：已知键名 + 命令/图标里的产品路径证据，两者都满足才清理。
    LegacyMenuKeyOwned(root)
    {
        if !this.RegKeyExists(root)
            return false
        for sub in ["", "\command"]
        {
            try cmd := RegRead(root sub)
            catch
                continue
            if this.ProductPathEvidence(cmd)
                return true
        }
        try
        {
            if this.ProductPathEvidence(RegRead(root, "Icon"))
                return true
        }
        return false
    }

    ; 只看活跃的包注册（Package/ClassIndex 里的 SmartZip.Shell_* 子键）；
    ; marker 在 Windows 设置卸载后可能残留，不能作为“包仍存在”的依据。
    ShellPackageInstalled()
    {
        for hive in ["HKCU", "HKLM"]
        {
            classIndex := hive "\Software\Classes\PackagedCom\ClassIndex\" this.shellPackageClsid
            if this.RegKeyExists(classIndex)
            {
                try
                {
                    Loop Reg, classIndex, "K"
                        if InStr(A_LoopRegName, "SmartZip.Shell_") = 1
                            return true
                }
            }
            try
            {
                Loop Reg, hive "\Software\Classes\PackagedCom\Package", "K"
                    if InStr(A_LoopRegName, "SmartZip.Shell_") = 1
                        return true
            }
        }
        return false
    }

    WriteMenuRoot(root, icon, hidden := false)
    {
        RegWrite("SmartZip", "REG_SZ", root, "MUIVerb")
        RegWrite("", "REG_SZ", root, "SubCommands")
        if icon
            RegWrite(icon, "REG_SZ", root, "Icon")
        ; LegacyDisable 让这套静态级联在经典菜单里隐藏；文件项交给 MSIX 提供
        if hidden
            RegWrite("", "REG_SZ", root, "LegacyDisable")
        else
            try RegDelete(root, "LegacyDisable")
    }

    WriteMenuItem(root, verb, label, icon, invoke)
    {
        path := root "\shell\" verb
        RegWrite(label, "REG_SZ", path, "MUIVerb")
        RegWrite(label, "REG_SZ", path)
        if icon
            RegWrite(icon, "REG_SZ", path, "Icon")
        RegWrite(invoke, "REG_SZ", path "\command")
    }

    ClassicMenuActive()
    {
        try RegRead("HKCU\Software\Classes\CLSID\" this.classicMenuClsid[1] "\InprocServer32")
        catch
            return false
        return true
    }

    ApplyClassicMenu(enable)
    {
        for id in this.classicMenuClsid
        {
            root := "HKCU\Software\Classes\CLSID\" id
            if enable
                RegWrite("", "REG_SZ", root "\InprocServer32")
            else
                try RegDeleteKey(root)
        }
        this.Send("classic-menu-status", enable ? "1" : "0")
        try
        {
            DllCall("shell32\SHChangeNotify", "Int", 0x08000000, "UInt", 0, "Ptr", 0, "Ptr", 0)
            ProcessClose("explorer.exe")
            ProcessWaitClose("explorer.exe", 5)
            Sleep(600)
            Run("explorer.exe")
        }
        catch as err
        {
            this.Send("notice", "已保存经典菜单设置，但重启资源管理器失败：" err.Message)
            return
        }
        this.Send("notice", enable ? "已切换为经典右键菜单，资源管理器已重启。" : "已恢复 Windows 11 默认右键菜单，资源管理器已重启。")
    }

    ShortcutPath(name) => A_StartMenu "\..\SendTo\" name ".lnk"

    IsShortcutRegistered(path, command)
    {
        if !FileExist(path)
            return false
        try FileGetShortcut(path, &target, , &args)
        catch
            return false
        return target = A_ScriptFullPath && args = command
    }

