; SmartZip 公共核心：SmartZip.ini 读写（IniText/ini）、默认值与迁移、配置互斥锁。
; 供主入口、设置页、下载监视、密码库等所有模块共用；不依赖窗口/tab。

; 同一个配置文件的多实例读写必须共用一把命名互斥量：写端用 FileMove 原子替换，
; 读端如果不协调，恰好在替换瞬间 FileRead 会拿到 (5) 拒绝访问。以前只有写端加锁，
; 所以一次开 30 个实例时，读配置的进程会弹未捕获异常。
WithConfigFileLock(path, action)
{
    keyPath := StrLower(path)
    key := DllCall("ntdll\RtlComputeCrc32", "UInt", 0, "Str", keyPath, "UInt", StrLen(keyPath) * 2, "UInt")
    ; 首次运行可能一次写上百个默认项；30 个实例同时启动时给足等待时间。
    return WithNamedMutex("Local\SmartZip.Config." key, 15000, "配置文件暂时无法访问，请稍后重试。", action)
}

; SmartZip.ini 统一按 UTF-8（无 BOM）读写。
; AHK 自带的 IniRead/IniWrite 只对带 UTF-16 BOM 的文件按 Unicode 处理，其它文件一律按系统 ANSI
; （本机是 GBK）：读写 UTF-8 中文时会在 UTF-8/GBK 之间来回转码，GBK 表示不了的字节就变成
; 替换字符（U+FFFD）写回，SmartZip.ini 里 mojibakeExe、watchDir 和 6 个菜单名的乱码就是这样
; 逐步积累出来的。这里自己按 UTF-8 解析和写回，读的时候兼容旧的 ANSI/UTF-16 文件。
class IniText
{
    static cache := Map()

    ; 读整个文件：UTF-16/UTF-8 BOM 按对应编码；无 BOM 时先按 UTF-8 解，
    ; 只有出现替换字符（说明不是合法 UTF-8、是旧版 ANSI 写的）才回退系统 ANSI。
    ; 多实例同时运行时，另一个实例会用 FileMove 原子替换 SmartZip.ini；读也拿同一把
    ; 配置文件互斥量，替换期间不会再去读半个文件；另留短重试防杀软/同步盘临时占用。
    static Load(path)
    {
        if !path || !FileExist(path)
            return ""
        ; 写端在 ini.WithWriteLock 里已经持锁，这里是同线程可重入的。
        try return WithConfigFileLock(path, () => this.LoadLocked(path))
        catch as lockErr
        {
            ; 等锁超时也不能把“读配置”变成未捕获异常；退回短重试并留诊断记录。
            msg := FormatTime(A_Now, "yyyy/M/d H:mm:ss") " 配置锁等待失败，改为重试读取 " path " - " lockErr.Message
            OutputDebug("SmartZip: " msg)
            try FileAppend(msg "`n", A_Temp "\SmartZip-ini-read-fail.log", "UTF-8")
            return this.LoadLocked(path)
        }
    }

    static LoadLocked(path)
    {
        loop 20
        {
            try
                return this.LoadOnce(path)
            catch as err
            {
                if (A_Index >= 20)
                {
                    ; 不静默当空配置：留下可诊断的记录，调用方仍按“读不到”处理。
                    msg := FormatTime(A_Now, "yyyy/M/d H:mm:ss") " 读取配置失败 " path " - " err.Message
                    OutputDebug("SmartZip: " msg)
                    try FileAppend(msg "`n", A_Temp "\SmartZip-ini-read-fail.log", "UTF-8")
                    return ""
                }
                Sleep(10)
            }
        }
        return ""
    }

    static LoadOnce(path)
    {
        b := Buffer(3, 0)
        f := FileOpen(path, "r")
        try
        {
            f.Pos := 0
            f.RawRead(b, 3)
        }
        finally
            f.Close()
        b0 := NumGet(b, 0, "UChar"), b1 := NumGet(b, 1, "UChar"), b2 := NumGet(b, 2, "UChar")
        if (b0 = 0xFF && b1 = 0xFE) || (b0 = 0xFE && b1 = 0xFF)
            return FileRead(path, "UTF-16")
        if (b0 = 0xEF && b1 = 0xBB && b2 = 0xBF)
            return FileRead(path, "UTF-8")
        text := FileRead(path, "UTF-8")
        if (text = "" || !InStr(text, Chr(0xFFFD)))
            return text
        return FileRead(path, "CP0")
    }

    ; 配置读得比较频繁，按“大小|修改时间”缓存，写回时清掉。
    static LoadCached(path)
    {
        stamp := ""
        try stamp := FileGetSize(path) "|" FileGetTime(path, "M")
        if (stamp != "" && this.cache.Has(path))
        {
            entry := this.cache[path]
            if (entry.stamp = stamp)
                return entry.text
        }
        text := this.Load(path)
        this.cache[path] := { stamp: stamp, text: text }
        return text
    }

    ; 其它写盘路径（ReplaceTextFile 等）改过文件后要清缓存，避免同一次运行里读到旧内容。
    static Invalidate(path)
    {
        if this.cache.Has(path)
            this.cache.Delete(path)
    }

    static Read(path, section, key, default := "")
    {
        found := 0
        value := this.Find(path, section, key, &found)
        return found ? value : default
    }

    ; 区分“键存在但值为空”和“键不存在”：旧代码用 try IniRead 判断缺失，这里保持同样语义。
    static Has(path, section, key)
    {
        found := 0
        this.Find(path, section, key, &found)
        return found != 0
    }

    static Find(path, section, key, &found)
    {
        found := 0
        text := this.LoadCached(path)
        if (text = "")
            return ""
        section := StrLower(Trim(section)), key := String(key)
        pattern := "i)^\s*" this.Escape(key) "\s*=(.*)$"
        current := ""
        for line in StrSplit(text, "`n", "`r")
        {
            if RegExMatch(line, "^\s*\[(.*?)\]\s*$", &m)
            {
                current := StrLower(Trim(m[1]))
                continue
            }
            if (current != section)
                continue
            if RegExMatch(line, pattern, &m)
            {
                found := 1
                return Trim(m[1], " `t")
            }
        }
        return ""
    }

    static Write(value, path, section, key)
    {
        lines := this.Split(path)
        this.SetValue(lines, section, key, value, false)
        this.Save(path, lines)
    }

    static Delete(path, section, key)
    {
        lines := this.Split(path)
        this.SetValue(lines, section, key, "", true)
        this.Save(path, lines)
    }

    static Split(path)
    {
        text := this.Load(path)
        return text = "" ? [] : StrSplit(text, "`n", "`r")
    }

    static SetValue(lines, section, key, value, remove)
    {
        section := Trim(section), key := String(key)
        header := 0, keyIdx := 0, current := ""
        for i, line in lines
        {
            if RegExMatch(line, "^\s*\[(.*?)\]\s*$", &m)
            {
                current := StrLower(Trim(m[1]))
                if (!header && current = StrLower(section))
                    header := i
                continue
            }
            if (!header || current != StrLower(section))
                continue
            if RegExMatch(line, "i)^\s*" this.Escape(key) "\s*=")
            {
                keyIdx := i
                break
            }
        }
        if remove
        {
            if keyIdx
                lines.RemoveAt(keyIdx)
            return
        }
        newLine := key "=" value
        if keyIdx
        {
            lines[keyIdx] := newLine
            return
        }
        if header
        {
            insertAt := header + 1
            for i, line in lines
            {
                if (i <= header)
                    continue
                if RegExMatch(line, "^\s*\[")
                    break
                if (Trim(line) != "")
                    insertAt := i + 1
            }
            lines.InsertAt(insertAt, newLine)
            return
        }
        if (lines.Length && Trim(lines[lines.Length]) != "")
            lines.Push("")
        lines.Push("[" section "]")
        lines.Push(newLine)
    }

    ; 写回一律 UTF-8 无 BOM；先写临时文件再替换，避免写一半把配置弄坏。
    static Save(path, lines)
    {
        text := ""
        for line in lines
            text .= line "`r`n"
        if this.cache.Has(path)
            this.cache.Delete(path)
        tmp := path ".tmp." DllCall("GetCurrentProcessId", "UInt")
        f := FileOpen(tmp, "w", "UTF-8-RAW")
        if !f
            throw OSError()
        try f.Write(text)
        finally f.Close()
        Loop 4
        {
            try
            {
                FileMove(tmp, path, 1)
                return
            }
            catch
            {
                if (A_Index = 4)
                {
                    try FileDelete(tmp)
                    throw
                }
                Sleep(15)
            }
        }
    }

    static Escape(value)
    {
        out := ""
        for ch in StrSplit(String(value))
            out .= InStr("\.^$|()[]{}*+?", ch) ? "\" ch : ch
        return out
    }
}

class ini
{
    static map := {
            zipDir: ["", "set"],
            icon: ["", "set"],
            targetDir: ["", "set"],
            extractToSameNameFolder: [0, "set"],
            delSource: [0, "set"],
            delWhenHasPass: [0, "set"],
            delIntermediate: [1, "set"],
            successPercent: [90, "set"],
            extractPrecheck: [1, "set"],
            ;开启时按文件内容识别伪装后缀的压缩包；旧配置缺字段按开启处理。
            embeddedAuto: [1, "set"],
            logLevel: [0, "set"],
            nesting: [0, "set"],
            nestingMuilt: [0, "set"],
            hideRunSize: [10, "set"],
            cmdLog: [0, "set"],
            dynamicPassSort: [1, "set"],
            passProbeEnabled: [1, "set"],
            passProbe: [1, "set"],
            passProbeThreads: [0, "set"],
            passDictFile: ["", "set"],
            vaultPath: ["", "set"],
            test: [0, "set"],
            partSkip: [0, "set"],
            autoRemovePass: [0, "set"],
            autoAddPass: [0, "set"],
            resultNotify: [1, "set"],
            compactSettings: [0, "set"],
            ;设置窗口外观：light/auto/dark，缺字段或未知值按 auto。
            appearance: ["auto", "set"],
            ;界面语言：zh-CN（简体中文，默认）/ en（English）；缺字段按简体中文。
            language: ["zh-CN", "set"],
            openFolderAfter: [0, "set"],
            autoUpdate: [1, "set"],
            parallel: [0, "set"],
            copyTo: [0, "set"],
            copyToDir: ["", "set"],
            delAfterCopy: [0, "set"],
            copyCancelCleanup: [1, "set"],
            winrarFallback: [1, "set"],
            winrarDir: ["", "set"],
            bsdtarFallback: [1, "set"],
            bsdtarExe: ["%SmartZipDir%\tar.exe", "set"],
            logMax: [100, "set"],
            previewCache: [1, "set"],
            previewCacheMaxMB: [200, "set"],
            previewCacheMaxDays: [30, "set"],
            previewCacheMaxFiles: [200, "set"],
            previewAutoProbe: [1, "set"],
            previewMaxNested: [30, "set"],
            previewMaxProbeCandidates: [60, "set"],
            previewMaxEmbeddedProbes: [12, "set"],
            previewMaxProbeMB: [10240, "set"],
            previewPasswordBudgetSec: [15, "set"],
            previewPageSize: [250, "set"],
            previewMaxTreeCacheNodes: [4000, "set"],
            mojibakeFix: [1, "set"],
            mojibakeExe: ["%SmartZipDir%\日文乱码处理软件.exe", "set"],
            watchEnabled: [0, "set"],
            watchAuto: [0, "set"],
            ; 下载监视系统通知总开关（1 开启，0 关闭全部通知）；默认开启，与 watchSilent 解耦，关闭时保留三个子开关配置。
            watchNotifyEnabled: [1, "set"],
            ; 下载监视系统通知独立开关（1 开启，0 关闭）；默认开启，均与 watchSilent 解耦。
            watchNotifyStartup: [1, "set"],
            watchNotifyExtractStart: [1, "set"],
            watchNotifyExtractDone: [1, "set"],
            ; 下载监视嵌套解压链路/进度显示开关（1 显示状态行/托盘提示/记录详情/通知摘要，0 关闭；默认 0 保守不刷屏）。
            watchShowChain: [0, "set"],
            ; 下载监视解压期间是否用 .解压中 后缀临时标记当前源文件（默认开启）。
            watchInProgressMark: [1, "set"],
            ; 下载监视解压时是否静默后台运行（1 不弹窗不显示流程，0 按右键智能解压流程展示界面）。
            watchSilent: [1, "set"],
            watchRecursive: [1, "set"],
            watchInterval: [15, "set"],
            watchStable: [15, "set"],
            compressFormat: ["zip", "set"],
            compressLevel: [5, "set"],
            compressMethod: ["lzma2", "set"],
            compressPassword: ["", "set"],
            compressHeader: [1, "set"],
            compressVolume: ["", "set"],
            compressSolid: [0, "set"],
            compressThreads: [0, "set"],
            compressDeleteSource: [0, "set"],
            openZipName: ["", "menu"],
            unZipName: ["", "menu"],
            unZipToName: ["解压到…", "menu"],
            unZipHereName: ["解压到当前位置", "menu"],
            checkZipName: ["检查压缩包", "menu"],
            previewName: ["解压前预览", "menu"],
            unZipCPName: ["", "menu"],
            panelName: ["打开SmartZip控制面板", "menu"],
            addZipName: ["", "menu"],
            add: ["", "7z"],
            openAdd: ["", "7z"],
            lastPass: ["", "temp"],
            version: [0, "temp"],
        }

    static __Get(Key, Params)
        {
            if this.map.HasProp(key)
                return this.Read(key, this.map.%key%[1], this.map.%key%[2])
        }

    static Init(path) => this.path := path

    static mojibakeExe => this.Read("mojibakeExe", , "set") || this.map.mojibakeExe[1]

    static Read(Key, default := "", section := "")
    {
        value := IniText.Read(this.path, section, Key, default)
        ; 旧版 ANSI/UTF-8 混写可能留下替换字符（U+FFFD）或“锟斤拷”这类乱码，
        ; 读到就直接回退默认值，避免设置页继续显示乱码。
        if (value != "" && (InStr(value, Chr(0xFFFD)) || InStr(value, "锟斤拷")))
            return default
        return value
    }

    static setWrite(key, value := "") => this.Write(value, key, this.map.%key%[2])

    static Write(value := "", Key := "", section := "")
        {
            static sectionSave := section
            if section
                sectionSave := section
            this.WithWriteLock(() => IniText.Write(value, this.path, sectionSave, key))
        }

    static Delete(section, key)
        {
            this.WithWriteLock(() => IniText.Delete(this.path, section, key))
        }

    static WithWriteLock(action) => WithConfigFileLock(this.path, action)

    static ReadLoop(Section, arrMap, lower := false, twoVar := false)
    {
        loop
        {
            if !(var := this.Read(A_Index, , Section))
                break

            if lower
                var := StrLower(var)

            if Type(arrMap) = "Array"
                arrMap.Push(var)
            else if Type(arrMap) = "Map"
            {
                if twoVar
                    arrMap[RegExReplace(var, "<--->.*")] := RegExReplace(var, ".+<--->")
                else
                    arrMap[var] := true
            }
        }
        if Type(arrMap) = "Array"
        {
            loop
            {
                if arrMap.Length < A_Index
                    break

                var := arrMap[A_Index]
                temp := []
                for i in arrMap
                    if var = i
                        temp.Push(A_Index)

                temp.RemoveAt(1)
                loop temp.Length
                    arrMap.RemoveAt(temp[temp.Length - A_Index + 1])
            }
        }
    }
}

; 读取 [set] 整数开关：缺字段或空值回退 default，其余按 Integer 解析（与旧写法等价）。
IniIntDefault(key, default := 0, section := "set")
{
    value := ini.Read(key, "", section)
    return value = "" ? default : Integer(value)
}

IniCreate()
{
    iniExist := FileExist(ini.path)
    version := ini.version
    VersionsCompare(num) => !iniExist || version < num

    if !iniExist
    {
        ini.setWrite("zipDir", "%SmartZipDir%\7-zip")
        ini.setWrite("icon", A_IsCompiled ? "%SmartZipDir%\SmartZip.exe" : "%SmartZipDir%\ico.ico")
        ini.setWrite("nesting", 1)
        ini.setWrite("nestingMuilt", 0)
        ini.setWrite("partSkip", 1)
        ini.setWrite("delSource", 0)
        ini.setWrite("delWhenHasPass", 0)
        ini.setWrite("delIntermediate", 1)
        ini.setWrite("autoAddPass", 0)
        ini.setWrite("resultNotify", 1)
        ini.setWrite("openFolderAfter", 0)
        ini.setWrite("autoUpdate", 1)
        ini.setWrite("dynamicPassSort", 1)
        ini.setWrite("passProbeEnabled", 1)
        ini.setWrite("passProbe", 1)
        ini.setWrite("passProbeThreads", 0)
        ini.setWrite("passDictFile")
        ini.setWrite("vaultPath")
        ini.setWrite("autoRemovePass", 0)
        ini.setWrite("targetDir")
        ini.setWrite("test", 0)
        ini.setWrite("successPercent", 90)
        ini.setWrite("extractPrecheck", 1)
        ini.setWrite("embeddedAuto", 1)
        ini.setWrite("appearance", "auto")
        ini.setWrite("language", "zh-CN")
        ini.setWrite("logLevel", 0)
        ini.setWrite("cmdLog", 0)
        ini.setWrite("hideRunSize", ini.map.hideRunSize[1])
        ini.setWrite("parallel", 0)
        ini.setWrite("copyTo", 0)
        ini.setWrite("copyToDir")
        ini.setWrite("delAfterCopy", 0)
        ini.setWrite("copyCancelCleanup", 1)
        ini.setWrite("winrarFallback", 1)
        ini.setWrite("winrarDir")
        ini.setWrite("bsdtarFallback", 1)
        ini.setWrite("bsdtarExe", "%SmartZipDir%\tar.exe")
        ini.setWrite("logMax", 100)
        ini.setWrite("previewCache", 1)
        ini.setWrite("previewCacheMaxMB", 200)
        ini.setWrite("previewCacheMaxDays", 30)
        ini.setWrite("previewCacheMaxFiles", 200)
        ini.setWrite("previewAutoProbe", 1)
        ini.setWrite("previewMaxNested", 30)
        ini.setWrite("previewMaxProbeCandidates", 60)
        ini.setWrite("previewMaxEmbeddedProbes", 12)
        ini.setWrite("previewMaxProbeMB", 10240)
        ini.setWrite("previewPasswordBudgetSec", 15)
        ini.setWrite("previewPageSize", 250)
        ini.setWrite("previewMaxTreeCacheNodes", 4000)
        ini.setWrite("mojibakeFix", 1)
        ini.setWrite("watchEnabled", 0)
        ini.Write("", "watchDir", "set")
        ini.Write(, 1, "watchDirs")
        ini.setWrite("watchAuto", 0)
        ini.setWrite("watchNotifyEnabled", 1)
        ini.setWrite("watchNotifyStartup", 1)
        ini.setWrite("watchNotifyExtractStart", 1)
        ini.setWrite("watchNotifyExtractDone", 1)
        ini.setWrite("watchShowChain", 0)
        ini.setWrite("watchInProgressMark", 1)
        ini.setWrite("watchSilent", 1)
        ini.setWrite("watchRecursive", 1)
        ini.setWrite("watchInterval", 15)
        ini.setWrite("watchStable", 15)
        ini.setWrite("compressFormat", "zip")
        ini.setWrite("compressLevel", 5)
        ini.setWrite("compressMethod", "lzma2")
        ini.setWrite("compressPassword")
        ini.setWrite("compressHeader", 1)
        ini.setWrite("compressVolume")
        ini.setWrite("compressSolid", 0)
        ini.setWrite("compressThreads", 0)
        ini.setWrite("compressDeleteSource", 0)

        ini.Write(0, "addDir2Pass", "set")

        ini.Write(, 1, "password")

        ini.setWrite("openZipName", "用7-Zip打开")
        ini.setWrite("unZipName", "智能解压")
        ini.setWrite("unZipToName", "解压到…")
        ini.setWrite("unZipHereName", "解压到当前位置")
        ini.setWrite("checkZipName", "检查压缩包")
        ini.setWrite("unZipCPName", "手动指定代码页解压")
        ini.setWrite("panelName", "打开SmartZip控制面板")
        ini.setWrite("addZipName", "压缩")

        ini.Write("zip", 1, "ext")
        ini.Write("rar", 2)
        ini.Write("7z", 3)
        ini.Write("001", 4)
        ini.Write("cab", 5)
        ini.Write("bz2", 6)
        ini.Write("gz", 7)
        ini.Write("gzip", 8)
        ini.Write("tar", 9)

        ini.Write("^\d+$", 1, "extExp")
        ini.Write("zi", 2)
        ini.Write("7", 3)
        ini.Write("z", 4)

        ini.Write("iso", 1, "extForOpen")
        ini.Write("apk", 2)
        ini.Write("wim", 3)
        ini.Write("exe", 4)

        ; 默认不预置任何改名规则（最终产物改名完全由用户配置）。
        ini.Write(, 1, "renameExt")
        ini.Write(, 1, "renameName")
        ini.Write(, 1, "renameExp")

        ini.Write(, 1, "excludeExt")

        ini.Write(, 1, "deleteExp")

        ini.setWrite("openAdd", '.zip" -tzip -mx=0 -aou -ad')
        ini.setWrite("add", '.zip"')

        ini.Write("Wrong password<--->1", 1, "unZipCheckError")
        ini.Write("Cannot open encrypted archive<--->1", 2)
        ini.Write("No files to process<--->1", 3)
        ini.Write("ERROR:<--->10", 4)

        ini.Write(, 1, "unZipCheckErrorExp")

        ; ini.Write("Errors: 1<--->1", 1, "unZipCheckErrorContinueExP")
        ; ini.Write("Data Error :<--->1", 2)
        ; ini.Write("Cannot open the file as archive<--->1", 3)

        ini.Write("Everything is Ok<--->1", 1, "unZipCheckSuccess")

        ini.Write(, 1, "unZipCheckSuccessExp")

        ini.Write("Errors: 1<--->1", 1, "openZipCheckError")
        ini.Write("ERROR:<--->1", 2)

        ini.Write(, 1, "openZipCheckErrorExp")

        ini.Write("Enter password (will not be echoed):<--->1", 1, "openZipCheckSuccess")	;需要输入密码则可能是压缩文件

        ini.Write("\d*-\d*-\d* *\d*:\d*:\d* *\d* *\d* *(\d*) files(, (\d*) folders)?<--->1", 1, "openZipCheckSuccessExp")	;多少个文件多少个文件夹则可能是压缩文件
    }

    if iniExist
    {
        ; 4.12.11 起新增开关 embeddedAuto 默认开启；设置窗口外观（light/auto/dark）缺字段时迁移为 auto。
        ; 老配置缺失的标量默认项统一按 ini.map 的默认值补齐，写入顺序与历史逐项迁移一致。
        for key in ["resultNotify", "embeddedAuto", "appearance"]
            if ini.Read(key, , "set") = ""
                ini.setWrite(key, ini.map.%key%[1])
        ; 界面语言（zh-CN/en）：老配置缺字段或未知值按简体中文迁移。
        if ini.Read("language", , "set") = "" || !(RegExMatch(StrLower(ini.Read("language", , "set")), "^(zh-cn|zh|en|en-us|en-gb|english)$"))
            ini.setWrite("language", "zh-CN")
        for key in ["passProbeEnabled", "successPercent", "openFolderAfter", "autoUpdate", "parallel", "copyTo", "copyToDir",
            "delAfterCopy", "copyCancelCleanup", "winrarFallback", "winrarDir", "bsdtarFallback", "bsdtarExe",
            "logMax", "previewCache", "previewCacheMaxMB", "previewCacheMaxDays", "previewCacheMaxFiles",
        "previewAutoProbe", "previewMaxNested", "previewMaxProbeCandidates", "previewMaxEmbeddedProbes",
        "previewMaxProbeMB", "previewPasswordBudgetSec", "previewPageSize", "previewMaxTreeCacheNodes",
            "mojibakeFix", "watchEnabled", "delIntermediate"]
            if ini.Read(key, , "set") = ""
                ini.setWrite(key, ini.map.%key%[1])
        if ini.Read("watchDir", , "set") = ""
            ini.Write("", "watchDir", "set")
        ; 新增下载监视系统通知独立开关默认开启；链路显示开关保守默认 0；静默选项保持原有的后台静默行为。
        for key in ["watchAuto", "watchNotifyEnabled", "watchNotifyStartup", "watchNotifyExtractStart", "watchNotifyExtractDone",
            "watchShowChain", "watchInProgressMark", "watchSilent", "watchRecursive", "watchInterval", "watchStable"]
            if ini.Read(key, , "set") = ""
                ini.setWrite(key, ini.map.%key%[1])
        ; 旧版单密码库文件/单字典文件迁移到统一列表 [passFiles]。
        if !IniText.Has(ini.path, "passFiles", 1)
        {
            passSeed := []
            for key in ["vaultPath", "passDictFile"]
            {
                raw := TrimPathText(ini.Read(key, "", "set"))
                if raw != ""
                    passSeed.Push(raw)
            }
            for i, raw in passSeed
                ini.Write(raw, i, "passFiles")
        }
        ; 旧版单目录 watchDir 自动迁移到多目录 [watchDirs]，保留用户原路径。
        if !IniText.Has(ini.path, "watchDirs", 1)
        {
            legacyWatchDir := TrimPathText(ini.Read("watchDir", "", "set"))
            if legacyWatchDir != ""
            {
                ini.Write(legacyWatchDir, 1, "watchDirs")
                ini.Write("", "watchDir", "set")
            }
        }
        for pair in [["openZipName", "用7-Zip打开"], ["unZipName", "智能解压"], ["checkZipName", "检查压缩包"],
            ["unZipCPName", "手动指定代码页解压"], ["addZipName", "压缩"], ["panelName", "打开SmartZip控制面板"]]
            if ini.Read(pair[1], , "menu") = ""
                ini.setWrite(pair[1], pair[2])
        mi := ini.Read("mojibakeExe", , "set")
        mi2 := ToSmartZipPath(mi)
        ; 旧配置可能把随包程序名存成了问号或 Unicode 替换字符。
        if RegExMatch(mi2, "i)^%SmartZipDir%\\([^\\]+)\.exe$", &toolName)
            && (InStr(toolName[1], "?") || (InStr(toolName[1], "��") && !FileExist(RelativePath(mi2))))
            ini.setWrite("mojibakeExe")
        else if mi2 != mi
            ini.setWrite("mojibakeExe", mi2)
    }

    ; 4.15.42 起默认不再预置改名规则；旧配置仅当带有旧版本号且仍精确等于旧默认集合时清空，保留用户自定义规则。
    ; 没有 version 的初始/外部配置文件不执行清理，避免误删用户手写的同名规则。
    versionRaw := ini.Read("version", "", "temp")
    if versionRaw != "" && Integer(versionRaw) < 157
    {
        if OldRenameSectionIsDefault("renameExt", ["mp+3<--->mp3", "MOV.bz2<--->zip", "MOV<--->zip", "pdf<--->rar",
            "7zz<--->7z", "jpg<--->rar", "png<--->rar", "r32<--->rar", "txt<--->rar", "gif<--->rar", "mp4<--->zip"])
            ClearRenameSection("renameExt")
        if OldRenameSectionIsDefault("renameName", ["666666<--->"])
            ClearRenameSection("renameName")
        if OldRenameSectionIsDefault("renameExp", ["^[ 	]+<--->", "[ 	]+$<--->"])
            ClearRenameSection("renameExp")
    }

    EnsureIniCoreDefaults()

    if !iniExist || version != buildVersion
        ini.setWrite("version", buildVersion)
}

OldRenameSectionIsDefault(section, expected)
{
    actual := []
    loop 64
    {
        if !IniText.Has(ini.path, section, A_Index)
            break
        actual.Push(StrLower(Trim(ini.Read(A_Index, , section))))
    }
    if actual.Length != expected.Length
        return false
    expectedSet := Map()
    for value in expected
        expectedSet[StrLower(value)] := true
    for value in actual
    {
        if !expectedSet.Has(value)
            return false
        expectedSet.Delete(value)
    }
    return expectedSet.Count = 0
}

ClearRenameSection(section)
{
    keys := []
    loop 64
        if IniText.Has(ini.path, section, A_Index)
            keys.Push(A_Index)
    for key in keys
        ini.Delete(section, key)
    ini.Write(, 1, section)
}

EnsureIniCoreDefaults()
{
    ; 旧版或下载版 ini 可能只有 [set]，为缺失的列表填入默认规则。
    for section, defaults in Map("ext", ["zip", "rar", "7z", "001", "cab", "bz2", "gz", "gzip", "tar"],
        "extExp", ["^\d+$", "zi", "7", "z"], "extForOpen", ["iso", "apk", "wim", "exe"],
        "excludeName", [".DS_Store", "__MACOSX", "Thumbs.db"])
    {
        ; A blank first entry is kept when a user explicitly clears the list.
        if !IniText.Has(ini.path, section, 1)
        {
            for i, value in defaults
                ini.Write(value, i, section)
        }
    }
    for section in ["renameExt", "renameName", "renameExp"]
        if !IniText.Has(ini.path, section, 1)
            ini.Write(, 1, section)
    if ini.Read(1, , "unZipCheckError") = ""
    {
        for i, e in ["Wrong password<--->1", "Cannot open encrypted archive<--->1", "No files to process<--->1", "ERROR:<--->10"]
            ini.Write(e, i, "unZipCheckError")
    }
    if ini.Read(1, , "unZipCheckSuccess") = ""
        ini.Write("Everything is Ok<--->1", 1, "unZipCheckSuccess")
    if ini.Read(1, , "openZipCheckError") = ""
    {
        ini.Write("Errors: 1<--->1", 1, "openZipCheckError")
        ini.Write("ERROR:<--->1", 2, "openZipCheckError")
    }
    if ini.Read("add", , "7z") = ""
        ini.Write('.zip"', "add", "7z")
    if ini.Read("openAdd", , "7z") = ""
        ini.Write('.zip" -tzip -mx=0 -aou -ad', "openAdd", "7z")

    if ini.Read(1, , "openZipCheckSuccess") = ""
    {
        ini.Write("Enter password (will not be echoed):<--->1", 1, "openZipCheckSuccess")
        ini.Write("\d*-\d*-\d* *\d*:\d*:\d* *\d* *\d* *(\d*) files(, (\d*) folders)?<--->1", 2, "openZipCheckSuccess")
    }
}

