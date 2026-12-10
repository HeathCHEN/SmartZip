EnsureIniCoreDefaults()
{
    ; 旧版或下载版 ini 可能只有 [set]，为缺失的列表填入默认规则。
    for section, defaults in Map("ext", ["zip", "rar", "7z", "001", "cab", "bz2", "gz", "gzip", "tar"],
        "extExp", ["^\d+$", "zi", "7", "z"], "extForOpen", ["iso", "apk", "wim", "exe"],
        "excludeName", [".DS_Store", "__MACOSX", "Thumbs.db"],
        "renameExt", ["mp+3<--->mp3", "MOV.bz2<--->zip", "MOV<--->zip", "pdf<--->rar", "7zz<--->7z",
            "jpg<--->rar", "png<--->rar", "r32<--->rar", "txt<--->rar", "gif<--->rar", "mp4<--->zip"])
    {
        ; A blank first entry is kept when a user explicitly clears the list.
        try IniRead(ini.path, section, 1)
        catch
        {
            for i, value in defaults
                ini.Write(value, i, section)
        }
    }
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
