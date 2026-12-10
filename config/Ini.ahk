class ini
{
    static map := {
            zipDir: ["", "set"],
            icon: ["", "set"],
            targetDir: ["", "set"],
            extractToSameNameFolder: [0, "set"],
            delSource: [0, "set"],
            delWhenHasPass: [0, "set"],
            successPercent: [90, "set"],
            extractPrecheck: [1, "set"],
            logLevel: [0, "set"],
            nesting: [0, "set"],
            nestingMuilt: [0, "set"],
            hideRunSize: [10, "set"],
            cmdLog: [0, "set"],
            dynamicPassSort: [1, "set"],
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
            mojibakeFix: [1, "set"],
            mojibakeExe: ["%SmartZipDir%\日文乱码处理软件.exe", "set"],
            watchEnabled: [0, "set"],
            watchDir: ["", "set"],
            watchAuto: [0, "set"],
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

    static Read(Key, default := "", section := "") => IniRead(this.path, section, key, default)

    static setWrite(key, value := "") => this.Write(value, key, this.map.%key%[2])

    static Write(value := "", Key := "", section := "")
        {
            static sectionSave := section
            if section
                sectionSave := section
            this.WithWriteLock(() => IniWrite(value, this.path, sectionSave, key))
        }

    static Delete(section, key)
        {
            this.WithWriteLock(() => IniDelete(this.path, section, key))
        }

    static WithWriteLock(action)
    {
        path := StrLower(this.path)
        key := DllCall("ntdll\RtlComputeCrc32", "UInt", 0, "Str", path, "UInt", StrLen(path) * 2, "UInt")
        mutex := DllCall("CreateMutexW", "Ptr", 0, "Int", false, "Str", "Local\SmartZip.Config." key, "Ptr")
        if !mutex
            throw OSError()
        wasCritical := A_IsCritical
        Critical("On")
        acquired := false
        try
        {
            state := DllCall("WaitForSingleObject", "Ptr", mutex, "UInt", 3000, "UInt")
            acquired := state = 0 || state = 0x80
            if !acquired
                throw Error("配置文件暂时无法访问，请稍后重试。")
            return action.Call()
        }
        finally
        {
            if acquired
                DllCall("ReleaseMutex", "Ptr", mutex)
            DllCall("CloseHandle", "Ptr", mutex)
            Critical(wasCritical)
        }
    }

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
