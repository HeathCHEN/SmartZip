; 无头 CLI 共用入口：info 环境/版本查询与 JSON 输出。
; 供主入口命令行与脚本/Agent 调用；不依赖 UI。

; 无头 info 命令：输出环境/版本/7-Zip/配置位置等安全元数据（不读密码库内容，不输出敏感配置值）。
CliInfo(argsArr)
{
    resultPath := ""
    i := 2
    while i <= argsArr.Length
    {
        arg := argsArr[i]
        if SubStr(arg, 1, 9) = "--result="
        {
            value := SubStr(arg, 10)
            SplitPath(value, , &parent, &ext)
            if !(value ~= 'i)^(?:[a-z]:\\|\\\\)[^"`r`n]*$') || ext != "json" || !DirExist(parent) || FileExist(value)
            {
                try FileAppend("SmartZip: --result 需要尚不存在的 .json 绝对路径，且父目录须已存在。`n", "**", "UTF-8-RAW")
                return 2
            }
            resultPath := value
        }
        else
        {
            try FileAppend("SmartZip: info 不接受位置参数或无效参数：" arg "`n", "**", "UTF-8-RAW")
            return 2
        }
        i++
    }
    zipDir := RelativePath(ini.zipDir)
    sevenZipExe := zipDir ? zipDir "\7z.exe" : ""
    sevenZipExists := sevenZipExe != "" && FileExist(sevenZipExe)
    sevenZipVersion := sevenZipExists ? ZipVersionString(sevenZipExe) : ""
    bundledExe := A_ScriptDir "\7-zip\7z.exe"
    bundledVersion := FileExist(bundledExe) ? ZipVersionString(bundledExe) : ""
    vaultProtected := false
    try vaultProtected := PasswordVault.HasSection(PasswordVault.SourceText())
    json := '{"version":' CliJsonString(MainVersion)
        . ',"build":' buildVersion
        . ',"buildTime":' CliJsonString(buileTime)
        . ',"app":' CliJsonString(app)
        . ',"executable":' CliJsonString(A_IsCompiled ? A_ScriptFullPath : A_AhkPath)
        . ',"scriptPath":' CliJsonString(A_ScriptFullPath)
        . ',"scriptDir":' CliJsonString(A_ScriptDir)
        . ',"iniPath":' CliJsonString(ini.path)
        . ',"iniExists":' (FileExist(ini.path) ? "true" : "false")
        . ',"sevenZipDir":' CliJsonString(zipDir)
        . ',"sevenZipExe":' CliJsonString(sevenZipExe)
        . ',"sevenZipExists":' (sevenZipExists ? "true" : "false")
        . ',"sevenZipVersion":' CliJsonString(sevenZipVersion)
        . ',"bundledSevenZipVersion":' CliJsonString(bundledVersion)
        . ',"vaultProtected":' (vaultProtected ? "true" : "false")
        . ',"resultVersion":1'
        . ',"commands":["x","a","copy","t","list","plan","info","detect","xhere","preview","xc","xto","o"]'
        . ',"headlessCommands":["x","a","copy","t","list","plan","info","detect","xhere"]}'
    try FileAppend(json "`n", "*", "UTF-8")
    if resultPath
    {
        writeCode := WriteResultFileAtomic(resultPath, json)
        if writeCode
            return writeCode
    }
    return 0
}

CliJsonString(value) => JsonEscape(value)

