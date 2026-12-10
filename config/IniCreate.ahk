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
        ini.setWrite("autoAddPass", 0)
        ini.setWrite("resultNotify", 1)
        ini.setWrite("openFolderAfter", 0)
        ini.setWrite("autoUpdate", 1)
        ini.setWrite("dynamicPassSort", 1)
        ini.setWrite("passProbe", 1)
        ini.setWrite("passProbeThreads", 0)
        ini.setWrite("passDictFile")
        ini.setWrite("vaultPath")
        ini.setWrite("autoRemovePass", 0)
        ini.setWrite("targetDir")
        ini.setWrite("test", 0)
        ini.setWrite("successPercent", 90)
        ini.setWrite("extractPrecheck", 1)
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
        ini.setWrite("mojibakeFix", 1)
        ini.setWrite("watchEnabled", 0)
        ini.setWrite("watchDir")
        ini.setWrite("watchAuto", 0)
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

        ini.Write("666666<--->", 1, "renameName")

        ini.Write("^[ 	]+<--->", 1, "renameExp")
        ini.Write("[ 	]+$<--->", 2)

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
        if ini.Read("resultNotify", , "set") = ""
            ini.setWrite("resultNotify", 1)
        if ini.Read("successPercent", , "set") = ""
            ini.setWrite("successPercent", 90)
        if ini.Read("openFolderAfter", , "set") = ""
            ini.setWrite("openFolderAfter", 0)
        if ini.Read("autoUpdate", , "set") = ""
            ini.setWrite("autoUpdate", 1)
        if ini.Read("parallel", , "set") = ""
            ini.setWrite("parallel", 0)
        if ini.Read("copyTo", , "set") = ""
            ini.setWrite("copyTo", 0)
        if ini.Read("copyToDir", , "set") = ""
            ini.setWrite("copyToDir")
        if ini.Read("delAfterCopy", , "set") = ""
            ini.setWrite("delAfterCopy", 0)
        if ini.Read("copyCancelCleanup", , "set") = ""
            ini.setWrite("copyCancelCleanup", 1)
        if ini.Read("winrarFallback", , "set") = ""
            ini.setWrite("winrarFallback", 1)
        if ini.Read("winrarDir", , "set") = ""
            ini.setWrite("winrarDir")
        if ini.Read("bsdtarFallback", , "set") = ""
            ini.setWrite("bsdtarFallback", 1)
        if ini.Read("bsdtarExe", , "set") = ""
            ini.setWrite("bsdtarExe", "%SmartZipDir%\tar.exe")
        if ini.Read("logMax", , "set") = ""
            ini.setWrite("logMax", 100)
        if ini.Read("previewCache", , "set") = ""
            ini.setWrite("previewCache", 1)
        if ini.Read("previewCacheMaxMB", , "set") = ""
            ini.setWrite("previewCacheMaxMB", 200)
        if ini.Read("previewCacheMaxDays", , "set") = ""
            ini.setWrite("previewCacheMaxDays", 30)
        if ini.Read("previewCacheMaxFiles", , "set") = ""
            ini.setWrite("previewCacheMaxFiles", 200)
        if ini.Read("mojibakeFix", , "set") = ""
            ini.setWrite("mojibakeFix", 1)
        if ini.Read("watchEnabled", , "set") = ""
            ini.setWrite("watchEnabled", 0)
        if ini.Read("watchDir", , "set") = ""
            ini.setWrite("watchDir")
        if ini.Read("watchAuto", , "set") = ""
            ini.setWrite("watchAuto", 0)
        if ini.Read("watchRecursive", , "set") = ""
            ini.setWrite("watchRecursive", 1)
        if ini.Read("watchInterval", , "set") = ""
            ini.setWrite("watchInterval", 15)
        if ini.Read("watchStable", , "set") = ""
            ini.setWrite("watchStable", 15)
        if ini.Read("openZipName", , "menu") = ""
            ini.setWrite("openZipName", "用7-Zip打开")
        if ini.Read("unZipName", , "menu") = ""
            ini.setWrite("unZipName", "智能解压")
        if ini.Read("checkZipName", , "menu") = ""
            ini.setWrite("checkZipName", "检查压缩包")
        if ini.Read("unZipCPName", , "menu") = ""
            ini.setWrite("unZipCPName", "手动指定代码页解压")
        if ini.Read("addZipName", , "menu") = ""
            ini.setWrite("addZipName", "压缩")
        if ini.Read("panelName", , "menu") = ""
            ini.setWrite("panelName", "打开SmartZip控制面板")
        mi := ini.Read("mojibakeExe", , "set")
        mi2 := ToSmartZipPath(mi)
        ; 旧配置可能把随包程序名存成了问号或 Unicode 替换字符。
        if RegExMatch(mi2, "i)^%SmartZipDir%\\([^\\]+)\.exe$", &toolName)
            && (InStr(toolName[1], "?") || (InStr(toolName[1], "��") && !FileExist(RelativePath(mi2))))
            ini.setWrite("mojibakeExe")
        else if mi2 != mi
            ini.setWrite("mojibakeExe", mi2)
    }

    EnsureIniCoreDefaults()

    if !iniExist || version != buildVersion
        ini.setWrite("version", buildVersion)
}
