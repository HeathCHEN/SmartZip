class PasswordVault
{
    static cachePath := "Software\SmartZip\PasswordVaultSession-v1"
    static snapshotPath := ""
    static snapshotAt := 0
    static snapshotAge := 0
    static snapshot := 0

    ; 外部密码库：每行一个密码的明文文件。留空时密码库仍保存在 SmartZip.ini。
    static ExternalPath()
    {
        path := RelativePath(Trim(ini.vaultPath))
        if path && !(RegExMatch(path, "^[a-zA-Z]:[\\/]") || SubStr(path, 1, 2) = "\\")
            path := A_ScriptDir "\" path
        return path
    }
    static IsExternal() => this.ExternalPath() != ""
    static SourcePath() => this.IsExternal() ? this.ExternalPath() : ini.path
    static InvalidateSnapshot()
    {
        this.snapshot := 0
        this.snapshotPath := ""
        this.snapshotAt := 0
        this.snapshotAge := 0
    }
    ; 统一走带超时的探测并缓存结果：网络外部密码库在 Init/LoadUnzipSettings/设置页
    ; 不再直接同步 FileRead，避免不可达 SMB 卡住几十秒；1 秒内复用成功结果、3 秒内复用失败结果。
    static SourceSnapshot(force := false)
    {
        path := this.SourcePath()
        if !force && IsObject(this.snapshot) && this.snapshotPath = path
            && (A_TickCount - this.snapshotAt) < this.snapshotAge
            return this.snapshot
        snap := { status: "missing", text: "", attempts: 0 }
        if this.IsExternal()
            snap := this.ExternalProbe(path)
        else
        {
            loop 2
            {
                if FileExist(path)
                {
                    text := ReadTextFileAuto(path)
                    if Trim(text, " `t`r`n") != ""
                        snap := { status: "ok", text: text, attempts: A_Index }
                    else if text != "" || FileGetSize(path) = 0
                        snap := { status: "empty", text: "", attempts: A_Index }
                    else
                        snap := { status: "unreadable", text: "", attempts: A_Index }
                    if snap.status != "unreadable"
                        break
                }
                else
                {
                    snap := { status: "missing", text: "", attempts: A_Index }
                    break
                }
                Sleep(120)
            }
        }
        this.snapshot := snap
        this.snapshotPath := path
        this.snapshotAt := A_TickCount
        this.snapshotAge := snap.status = "ok" ? 1000 : 3000
        return snap
    }
    static SourceText() => this.SourceSnapshot().text

    static HasSection(text) => RegExMatch(text, "im)^[ \t]*\[passwordVault\][ \t]*\r?$") != 0

    ; 读写两侧共用的密文 base64 上限，防止写出 Parse 永远读不回的密封缓存。
    static MaxEncodedLength() => 4000000

    static Parse(text)
    {
        ; 逐行扫描 [passwordVault] 段：避免在 4MB 级大清单上使用跨段正则导致 PCRE 执行错误。
        inSection := false, versionOk := false, vmode := ""
        parts := [], encodedLen := 0
        for line in StrSplit(text, "`n", "`r")
        {
            if !inSection
            {
                if Trim(line, " `t") = "[passwordVault]"
                    inSection := true
                continue
            }
            if RegExMatch(line, "^[ \t]*\[")
                break
            if RegExMatch(line, "^version=1\s*$")
                versionOk := true
            else if RegExMatch(line, "^mode=(ask|restart)\s*$", &m)
                vmode := m[1]
            else if RegExMatch(line, "^data\d+=([A-Za-z0-9+/=]+)\s*$", &part)
            {
                parts.Push(part[1])
                encodedLen += StrLen(part[1])
            }
        }
        if !inSection
            return 0
        if !versionOk || vmode = ""
            throw Error("密码库加密格式无法读取。")
        if !parts.Length || encodedLen > this.MaxEncodedLength()
            throw Error("加密的密码库数据不完整。")
        encoded := ""
        for part in parts
            encoded .= part
        if !DllCall("crypt32\CryptStringToBinaryW", "Str", encoded, "UInt", 0, "UInt", 1,
            "Ptr", 0, "UInt*", &size := 0, "Ptr", 0, "Ptr", 0) || size <= 44
            throw Error("加密的密码库数据不完整。")
        data := Buffer(size)
        if !DllCall("crypt32\CryptStringToBinaryW", "Str", encoded, "UInt", 0, "UInt", 1,
            "Ptr", data, "UInt*", &size, "Ptr", 0, "Ptr", 0)
            throw Error("加密的密码库数据无法读取。")
        salt := Buffer(16)
        DllCall("ntdll\RtlMoveMemory", "Ptr", salt, "Ptr", data, "UPtr", salt.Size)
        return { mode: vmode, data: data, salt: salt, id: this.Id(salt) }
    }

    static Id(salt)
    {
        id := ""
        loop salt.Size
            id .= Format("{:02X}", NumGet(salt, A_Index - 1, "UChar"))
        return id
    }

    static Read() => this.Parse(this.SourceText())

    static Derive(password, salt := 0)
    {
        if !(StrLen(password) >= 1 && StrLen(password) <= 256)
            throw Error("请输入 1 到 256 个字符的解锁密码。")
        if !salt
        {
            salt := Buffer(16)
            this.RandomBytes(salt, salt.Size)
        }
        pass := Buffer(StrPut(password, "UTF-8"))
        StrPut(password, pass, "UTF-8")
        key := Buffer(32)
        provider := 0
        try
        {
            this.Check(DllCall("bcrypt\BCryptOpenAlgorithmProvider", "Ptr*", &provider, "WStr", "SHA256", "Ptr", 0, "UInt", 8, "Int"))
            this.Check(DllCall("bcrypt\BCryptDeriveKeyPBKDF2", "Ptr", provider, "Ptr", pass, "UInt", pass.Size - 1,
                "Ptr", salt, "UInt", salt.Size, "UInt64", 600000, "Ptr", key, "UInt", key.Size, "UInt", 0, "Int"))
        }
        finally
        {
            DllCall("ntdll\RtlZeroMemory", "Ptr", pass, "UPtr", pass.Size)
            if provider
                DllCall("bcrypt\BCryptCloseAlgorithmProvider", "Ptr", provider, "UInt", 0)
        }
        return { id: this.Id(salt), salt: salt, key: key }
    }

    static RandomBytes(target, size)
    {
        this.Check(DllCall("bcrypt\BCryptGenRandom", "Ptr", 0, "Ptr", target, "UInt", size, "UInt", 2, "Int"))
    }

    static Check(status)
    {
        if status != 0
            throw Error("Windows 无法完成密码库的加密操作。")
    }

    static Matches(vault, credential) => credential && credential.id = vault.id

    static Unlock(vault, password)
    {
        credential := this.Derive(password, vault.salt)
        this.Open(vault, credential)
        return credential
    }

    static Open(vault, credential)
    {
        if !this.Matches(vault, credential)
            throw Error("请先解锁密码库。")
        data := vault.data
        size := data.Size - 44
        plain := Buffer(size + 1, 0)
        try
        {
            this.Crypt(false, credential.key, data.Ptr + 44, plain, size, data.Ptr + 16, data.Ptr + 28, vault.mode)
            return StrGet(plain, "UTF-8")
        }
        finally
            DllCall("ntdll\RtlZeroMemory", "Ptr", plain, "UPtr", plain.Size)
    }

    static WithSessionUnlock(vault, action)
    {
        if vault.mode != "restart"
            return action.Call()
        mutex := DllCall("CreateMutexW", "Ptr", 0, "Int", false, "WStr", "Local\SmartZip.VaultUnlock." vault.id, "Ptr")
        if !mutex
            throw OSError()
        acquired := false
        try
        {
            while (state := DllCall("WaitForSingleObject", "Ptr", mutex, "UInt", 80, "UInt")) = 0x102
                Sleep(20)
            acquired := state = 0 || state = 0x80
            if !acquired
                throw Error("密码库暂时无法解锁，请稍后重试。")
            return action.Call()
        }
        finally
        {
            if acquired
                DllCall("ReleaseMutex", "Ptr", mutex)
            DllCall("CloseHandle", "Ptr", mutex)
        }
    }

    static Seal(text, credential, mode)
    {
        plain := Buffer(StrPut(text, "UTF-8"))
        StrPut(text, plain, "UTF-8")
        plainBytes := plain.Size - 1
        if Ceil((44 + plainBytes) / 3) * 4 > this.MaxEncodedLength()
            throw Error("加密数据超出上限，无法安全保存。")
        data := Buffer(44 + plainBytes)
        DllCall("ntdll\RtlMoveMemory", "Ptr", data, "Ptr", credential.salt, "UPtr", 16)
        this.RandomBytes(data.Ptr + 16, 12)
        try this.Crypt(true, credential.key, plain, data.Ptr + 44, plain.Size - 1, data.Ptr + 16, data.Ptr + 28, mode)
        finally DllCall("ntdll\RtlZeroMemory", "Ptr", plain, "UPtr", plain.Size)

        if !DllCall("crypt32\CryptBinaryToStringW", "Ptr", data, "UInt", data.Size, "UInt", 0x40000001,
            "Ptr", 0, "UInt*", &size := 0)
            throw Error("无法编码加密的密码库。")
        encoded := Buffer(size * 2)
        if !DllCall("crypt32\CryptBinaryToStringW", "Ptr", data, "UInt", data.Size, "UInt", 0x40000001,
            "Ptr", encoded, "UInt*", &size)
            throw Error("无法编码加密的密码库。")
        base64 := StrGet(encoded, "UTF-16")
        block := "[passwordVault]`r`nversion=1`r`nmode=" mode "`r`n"
        loop Ceil(StrLen(base64) / 1000)
            block .= "data" A_Index "=" SubStr(base64, (A_Index - 1) * 1000 + 1, 1000) "`r`n"
        return block
    }

    static Crypt(encrypt, secret, source, target, size, nonce, tag, mode)
    {
        provider := 0, key := 0
        try
        {
            this.Check(DllCall("bcrypt\BCryptOpenAlgorithmProvider", "Ptr*", &provider, "WStr", "AES", "Ptr", 0, "UInt", 0, "Int"))
            this.Check(DllCall("bcrypt\BCryptSetProperty", "Ptr", provider, "WStr", "ChainingMode", "WStr", "ChainingModeGCM",
                "UInt", 32, "UInt", 0, "Int"))
            this.Check(DllCall("bcrypt\BCryptGenerateSymmetricKey", "Ptr", provider, "Ptr*", &key,
                "Ptr", 0, "UInt", 0, "Ptr", secret, "UInt", secret.Size, "UInt", 0, "Int"))

            ; BCRYPT_AUTHENTICATED_CIPHER_MODE_INFO, including native pointer padding.
            info := Buffer(A_PtrSize = 8 ? 88 : 64, 0)
            aad := Buffer(StrPut(mode, "UTF-8"))
            StrPut(mode, aad, "UTF-8")
            NumPut("UInt", info.Size, "UInt", 1, "Ptr", nonce, "UInt", 12, info)
            NumPut("Ptr", aad.Ptr, "UInt", aad.Size - 1, info, A_PtrSize = 8 ? 24 : 16)
            NumPut("Ptr", tag, "UInt", 16, info, A_PtrSize = 8 ? 40 : 24)
            status := DllCall(encrypt ? "bcrypt\BCryptEncrypt" : "bcrypt\BCryptDecrypt", "Ptr", key, "Ptr", source, "UInt", size,
                "Ptr", info, "Ptr", 0, "UInt", 0, "Ptr", target, "UInt", size, "UInt*", &written := 0, "UInt", 0, "Int")
            if !encrypt && status = -1073700862 ; STATUS_AUTH_TAG_MISMATCH (0xC000A002)
                throw Error("解锁密码不正确，或加密文件已损坏。")
            this.Check(status)
            if written != size
                throw Error("密码库加密数据不完整。")
        }
        finally
        {
            if key
                DllCall("bcrypt\BCryptDestroyKey", "Ptr", key)
            if provider
                DllCall("bcrypt\BCryptCloseAlgorithmProvider", "Ptr", provider, "UInt", 0)
        }
    }

    static Remembered(vault)
    {
        if vault.mode != "restart"
            return 0
        key := Buffer(32), size := key.Size
        status := DllCall("advapi32\RegGetValueW", "Ptr", -2147483647, "WStr", this.cachePath, "WStr", vault.id,
            "UInt", 8, "Ptr", 0, "Ptr", key, "UInt*", &size)
        if status || size != key.Size || !DllCall("crypt32\CryptUnprotectMemory", "Ptr", key, "UInt", key.Size, "UInt", 2)
            return 0
        return { id: vault.id, salt: vault.salt, key: key }
    }

    static Cache(credential, remember)
    {
        ; Volatile HKCU storage and CRYPTPROTECTMEMORY_SAME_LOGON share an unlock only within this Windows sign-in.
        status := DllCall("advapi32\RegCreateKeyExW", "Ptr", -2147483647, "WStr", this.cachePath, "UInt", 0, "Ptr", 0,
            "UInt", 1, "UInt", 2, "Ptr", 0, "Ptr*", &handle := 0, "Ptr", 0)
        if status
            return false
        try
        {
            if !remember
                return DllCall("advapi32\RegDeleteValueW", "Ptr", handle, "WStr", credential.id) <= 2
            wrapped := Buffer(credential.key.Size)
            DllCall("ntdll\RtlMoveMemory", "Ptr", wrapped, "Ptr", credential.key, "UPtr", wrapped.Size)
            if !DllCall("crypt32\CryptProtectMemory", "Ptr", wrapped, "UInt", wrapped.Size, "UInt", 2)
            {
                DllCall("ntdll\RtlZeroMemory", "Ptr", wrapped, "UPtr", wrapped.Size)
                return false
            }
            return !DllCall("advapi32\RegSetValueExW", "Ptr", handle, "WStr", credential.id, "UInt", 0,
                "UInt", 3, "Ptr", wrapped, "UInt", wrapped.Size)
        }
        finally
            DllCall("advapi32\RegCloseKey", "Ptr", handle)
    }

    ; 外部密码库可读性探测：返回 { status, text, attempts }。
    ; status = ok / empty / missing / unreadable / timeout。
    ; 网络路径走限时子进程，本地路径直接读并重试一次。
    static ExternalProbe(path)
    {
        if !path
            return { status: "missing", text: "", attempts: 0 }
        if !this.IsNetworkPath(path)
        {
            loop 2
            {
                if FileExist(path)
                {
                    text := ReadTextFileAuto(path)
                    if Trim(text, " `t`r`n") != ""
                        return { status: "ok", text: text, attempts: A_Index }
                    if text != "" || FileGetSize(path) = 0
                        return { status: "empty", text: "", attempts: A_Index }
                }
                Sleep(120)
            }
            return { status: FileExist(path) ? "unreadable" : "missing", text: "", attempts: 2 }
        }
        last := "unreadable"
        loop 2
        {
            last := this.ProbeNetwork(path, 2500)
            if last = "empty"
                return { status: "empty", text: "", attempts: A_Index }
            if last = "ok"
            {
                text := ReadTextFileAuto(path)
                if Trim(text, " `t`r`n") != ""
                    return { status: "ok", text: text, attempts: A_Index }
                last := (text != "" || FileGetSize(path) = 0) ? "empty" : "unreadable"
                if last = "empty"
                    return { status: "empty", text: "", attempts: A_Index }
            }
            Sleep(120)
        }
        return { status: last, text: "", attempts: 2 }
    }

    static IsNetworkPath(path)
    {
        if SubStr(path, 1, 2) = "\\"
            return true
        if RegExMatch(path, "i)^[a-z]:[\\/]")
            return DllCall("GetDriveTypeW", "Str", SubStr(path, 1, 1) ":\", "UInt") = 4
        return false
    }

    ; 子进程只回写状态，父进程最多等 timeoutMs；超时就结束子进程。
    static ProbeNetwork(path, timeoutMs)
    {
        out := A_Temp "\SmartZip-vault-probe-" DllCall("GetCurrentProcessId", "UInt") "-" A_TickCount "-" Random(1000, 9999) ".txt"
        try FileDelete(out)
        exe := SelfExecutableCommand()
        cmd := exe " --sz-vault-probe --sz-vault-path=" QuoteArg(path) " --sz-vault-probe-out=" QuoteArg(out)
        pid := 0
        try Run(cmd, A_ScriptDir, "Hide", &pid)
        catch
            return "unreadable"
        if !pid
            return "unreadable"
        if !ProcessWaitClose(pid, timeoutMs / 1000)
        {
            ; 子进程可能已经写完状态但恰好在这一刻退出，ProcessWaitClose 仍可能
            ; 返回 0；先读状态文件，只有确实没有结果才按超时处理。
            early := ""
            try early := Trim(FileRead(out, "UTF-8"))
            if early
            {
                try FileDelete(out)
                return early
            }
            try ProcessClose(pid)
            try ProcessWaitClose(pid, 1)
            try FileDelete(out)
            return "timeout"
        }
        status := ""
        try status := Trim(FileRead(out, "UTF-8"))
        try FileDelete(out)
        return status ? status : "unreadable"
    }
}
