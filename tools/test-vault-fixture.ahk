#Requires AutoHotkey v2.0
#Warn All, Off
; 合成密码库夹具辅助（仅测试用：生成受保护密码库节、记住/清除会话解锁）。
; 不读取真实密码库/配置/缓存。
; 模式：
;   make-vault <outFile> <master> <mode> <archivePassword>
;   remember-vault <vaultFile> <master>
;   forget-vault <vaultFile>
#Include ..\modules\Util.ahk
#Include ..\modules\IniStore.ahk
#Include ..\modules\FileIo.ahk
#Include ..\PasswordVault.ahk

if (A_Args.Length < 1)
{
    FileAppend("usage: test-vault-fixture.ahk <mode> ...`n", "*", "UTF-8")
    ExitApp(2)
}
mode := A_Args[1]
Fail(msg)
{
    FileAppend("ERROR|" msg "`n", "*", "UTF-8")
    ExitApp(1)
}

if mode = "make-vault"
{
    if A_Args.Length < 5
        Fail("make-vault needs outFile master mode archivePassword")
    outFile := A_Args[2], master := A_Args[3], vmode := A_Args[4], archivePassword := A_Args[5]
    if !(vmode = "ask" || vmode = "restart")
        Fail("invalid vault mode")
    try
    {
        library := "[password]`r`n1=" archivePassword "`r`n[passwordSort]`r`n1=1`r`n[passwordCategories]`r`nlastId=0`r`n[passwordCategory]`r`n[temp]`r`nlastPass=" archivePassword "`r`n"
        credential := PasswordVault.Derive(master)
        block := PasswordVault.Seal(library, credential, vmode)
        WriteTextAtomic(outFile, block, "UTF-8")
        if !FileExist(outFile) || !InStr(FileRead(outFile, "UTF-8"), "[passwordVault]")
            Fail("vault write failed")
    }
    catch as err
    {
        Fail("make-vault: " err.Message)
    }
    ExitApp(0)
}

if mode = "remember-vault"
{
    if A_Args.Length < 3
        Fail("remember-vault needs vaultFile master")
    try
    {
        vaultFile := A_Args[2], master := A_Args[3]
        vault := PasswordVault.Parse(FileRead(vaultFile, "UTF-8"))
        credential := PasswordVault.Unlock(vault, master)
        if !PasswordVault.Cache(credential, true)
            Fail("remember-vault cache failed")
        FileAppend("REMEMBER|ok=1`n", "*", "UTF-8")
    }
    catch as err
    {
        Fail("remember-vault: " err.Message)
    }
    ExitApp(0)
}

if mode = "forget-vault"
{
    if A_Args.Length < 2
        Fail("forget-vault needs vaultFile")
    try
    {
        vault := PasswordVault.Parse(FileRead(A_Args[2], "UTF-8"))
        if vault
            PasswordVault.Cache({ id: vault.id, salt: vault.salt, key: Buffer(32) }, false)
        FileAppend("FORGET|ok=1`n", "*", "UTF-8")
    }
    catch as err
    {
        Fail("forget-vault: " err.Message)
    }
    ExitApp(0)
}

Fail("unknown mode: " mode)
