#Requires AutoHotkey v2.0
; ProbeCache 单元测试：精确集合、布隆过滤器、自动转换、容量重置、删除。
; 由 tools\selftest.ps1 调用，成功时输出 PASS 并返回 0。
#Include ..\ProbeCache.ahk

failures := ""
Check(ok, name)
{
    global failures
    if ok
        return
    failures .= name "`n"
    FileAppend("FAIL " name "`n", "*")
}

ProbeCache.baseDir := A_Temp "\sz-probe-unit-" DllCall("GetCurrentProcessId", "UInt")
try DirDelete(ProbeCache.baseDir, 1)

; 1) 精确模式往返
c := ProbeCache.Open("unit1", 100)
Check(c.mode = "exact", "exact mode")
hAlpha := ProbeCache.Hash64("alpha")
ProbeCache.Add(c, hAlpha)
Check(ProbeCache.Has(c, hAlpha), "exact hit")
Check(!ProbeCache.Has(c, ProbeCache.Hash64("beta")), "exact miss")
ProbeCache.Flush(c)
c := ProbeCache.Open("unit1", 100)
Check(c.mode = "exact" && ProbeCache.Has(c, hAlpha), "exact persisted")

; 2) 超过阈值自动布隆
ProbeCache.BloomThreshold := 5
c := ProbeCache.Open("unit2", 1000)
Check(c.mode = "bloom", "auto bloom")
loop 500
    ProbeCache.Add(c, ProbeCache.Hash64("p" A_Index))
Check(ProbeCache.Has(c, ProbeCache.Hash64("p321")), "bloom hit")
Check(!ProbeCache.Has(c, ProbeCache.Hash64("zzz")), "bloom miss")
ProbeCache.Flush(c)
c := ProbeCache.Open("unit2", 1000)
Check(c.mode = "bloom" && ProbeCache.Has(c, ProbeCache.Hash64("p499")), "bloom persisted")

; 3) 精确集合随密码库变大自动转布隆
c := ProbeCache.Open("unit3", 3)
hConvert := ProbeCache.Hash64("convert-me")
ProbeCache.Add(c, hConvert)
ProbeCache.Flush(c)
c := ProbeCache.Open("unit3", 1000)
Check(c.mode = "bloom", "convert to bloom")
Check(ProbeCache.Has(c, hConvert), "convert keeps data")

; 4) 容量不足时重置
c := ProbeCache.Open("unit2", 5000)
Check(c.count = 0, "capacity reset")

; 5) 删除
ProbeCache.Delete(c)
Check(!FileExist(c.path), "delete")

try DirDelete(ProbeCache.baseDir, 1)
if !failures
    FileAppend("PASS`n", "*")
ExitApp(failures ? 1 : 0)
