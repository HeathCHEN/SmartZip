; ===== 分卷识别：只依赖文件名和同目录文件，不读取压缩包内容 =====
PadNumber(number, width)
{
    text := "" number
    while StrLen(text) < width
        text := "0" text
    return text
}

SortNumbers(items)
{
    if items.Length < 2
        return items
    loop items.Length - 1
    {
        index := A_Index
        while index >= 1 && items[index] > items[index + 1]
        {
            value := items[index], items[index] := items[index + 1], items[index + 1] := value
            index--
        }
    }
    return items
}

VolumeSetSignature(volumes, missing)
{
    text := ""
    for path in volumes
        text .= StrLower(path) "|" FileGetSize(path) "|" FileGetTime(path, "M") Chr(10)
    for name in missing
        text .= "missing|" StrLower(name) Chr(10)
    crc := DllCall("ntdll\RtlComputeCrc32", "UInt", 0, "Str", text, "UInt", StrLen(text) * 2, "UInt")
    return Format("{:08X}", crc & 0xFFFFFFFF)
}

MakeVolumeSet(first, volumes, missing, zero, kind)
{
    exists := FileExist(first)
    return { first: first, firstExists: exists, isFirst: false, volumes: volumes,
        missing: missing, zero: zero, kind: kind,
        complete: (exists && !missing.Length && !zero.Length),
        signature: VolumeSetSignature(volumes, missing) }
}

VolumeSetFinish(path, first, volumes, missing, kind)
{
    zero := []
    for volumePath in volumes
        if FileGetSize(volumePath) = 0
            zero.Push(volumePath)
    info := MakeVolumeSet(first, volumes, missing, zero, kind)
    info.isFirst := StrLower(path) = StrLower(first)
    return info
}

ArchiveVolumes(path)
{
    SplitPath(path, &name, &dir)
    if !dir
        dir := A_WorkingDir
    low := StrLower(name)

    ; 1) 资料.part01.rar / 资料.part1.rar
    if RegExMatch(name, "i)^(.*)\.part(\d+)\.rar$", &m)
    {
        prefix := m[1], selected := Integer(m[2])
        found := Map(), widths := Map()
        loop files dir "\*.rar", "F"
        {
            if RegExMatch(A_LoopFileName, "i)^(.*)\.part(\d+)\.rar$", &f) && StrLower(f[1]) = StrLower(prefix)
            {
                index := Integer(f[2])
                found[index] := A_LoopFileFullPath
                widths[index] := StrLen(f[2])
            }
        }
        found[selected] := path
        widths[selected] := StrLen(m[2])
        numbers := []
        for index, volumePath in found
            numbers.Push(index)
        SortNumbers(numbers)
        lowIndex := numbers[1]
        width := widths.Has(lowIndex) ? widths[lowIndex] : StrLen(m[2])
        maxIndex := numbers[numbers.Length]
        missing := []
        loop maxIndex
            if !found.Has(A_Index)
                missing.Push(prefix ".part" PadNumber(A_Index, width) ".rar")
        first := found.Has(1) ? found[1] : dir "\" prefix ".part" PadNumber(1, width) ".rar"
        volumes := []
        for index in numbers
            volumes.Push(found[index])
        return VolumeSetFinish(path, first, volumes, missing, "rar-part")
    }

    ; 2) 资料.7z.001 / 资料.001
    if RegExMatch(name, "i)^(.*)\.(0\d{2,})$", &m)
    {
        prefix := m[1], width := StrLen(m[2]), selected := Integer(m[2])
        found := Map()
        loop files dir "\*.*", "F"
        {
            if RegExMatch(A_LoopFileName, "i)^(.*)\.(0\d{2,})$", &f)
                && StrLower(f[1]) = StrLower(prefix) && StrLen(f[2]) = width
                found[Integer(f[2])] := A_LoopFileFullPath
        }
        found[selected] := path
        numbers := []
        for index, volumePath in found
            numbers.Push(index)
        SortNumbers(numbers)
        maxIndex := numbers[numbers.Length]
        missing := []
        loop maxIndex
            if !found.Has(A_Index)
                missing.Push(prefix "." PadNumber(A_Index, width))
        first := found.Has(1) ? found[1] : dir "\" prefix "." PadNumber(1, width)
        volumes := []
        for index in numbers
            volumes.Push(found[index])
        return VolumeSetFinish(path, first, volumes, missing, "numeric")
    }

    ; 3) 资料.zip + 资料.z01 / 资料.z02
    if low ~= "\.zip$" || RegExMatch(name, "i)^(.*)\.z\d\d$", &zm)
    {
        base := low ~= "\.zip$" ? SubStr(name, 1, -4) : zm[1]
        found := Map()
        loop files dir "\*.z*", "F"
        {
            if RegExMatch(A_LoopFileName, "i)^(.*)\.z(\d\d)$", &f) && StrLower(f[1]) = StrLower(base)
                found[Integer(f[2])] := A_LoopFileFullPath
        }
        if found.Count || !(low ~= "\.zip$")
        {
            first := dir "\" base ".zip"
            numbers := []
            for index, volumePath in found
                numbers.Push(index)
            SortNumbers(numbers)
            missing := []
            if !FileExist(first)
                missing.Push(base ".zip")
            if numbers.Length
            {
                maxIndex := numbers[numbers.Length]
                loop maxIndex
                    if !found.Has(A_Index)
                        missing.Push(base ".z" PadNumber(A_Index, 2))
            }
            volumes := []
            if FileExist(first)
                volumes.Push(first)
            for index in numbers
                volumes.Push(found[index])
            return VolumeSetFinish(path, first, volumes, missing, "zip-split")
        }
    }

    ; 4) 老式 RAR：资料.rar + 资料.r00、资料.r01…（必要时 s00…）
    if low ~= "\.rar$" || RegExMatch(name, "i)^(.*)\.([r-z])\d\d$", &rm)
    {
        base := low ~= "\.rar$" ? SubStr(name, 1, -4) : rm[1]
        found := Map()
        loop files dir "\*.*", "F"
        {
            if RegExMatch(A_LoopFileName, "i)^(.*)\.([r-z])(\d\d)$", &f) && StrLower(f[1]) = StrLower(base)
            {
                key := 1 + (Ord(StrLower(f[2])) - 114) * 100 + Integer(f[3])
                found[key] := A_LoopFileFullPath
            }
        }
        if found.Count
        {
            first := dir "\" base ".rar"
            numbers := []
            for key, volumePath in found
                numbers.Push(key)
            SortNumbers(numbers)
            missing := []
            if !FileExist(first)
                missing.Push(base ".rar")
            maxKey := numbers[numbers.Length]
            loop maxKey
            {
                key := A_Index
                if found.Has(key)
                    continue
                index := key - 1
                letter := Chr(114 + index // 100)
                missing.Push(base "." letter PadNumber(Mod(index, 100), 2))
            }
            volumes := []
            if FileExist(first)
                volumes.Push(first)
            for key in numbers
                volumes.Push(found[key])
            return VolumeSetFinish(path, first, volumes, missing, "rar-old")
        }
    }

    ; 5) 单卷
    volumes := [path]
    zero := FileGetSize(path) = 0 ? [path] : []
    info := MakeVolumeSet(path, volumes, [], zero, "single")
    info.isFirst := true
    return info
}
