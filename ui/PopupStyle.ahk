; AHK 自绘弹窗（进度、监视提示、通知）的统一外观。
;
; Win11 的真实 Mica 背景只能覆盖标题栏：AHK Gui 的客户区是 GDI 自绘的，没有 WPF 那样的
; 逐像素透明合成，直接把系统背景铺到客户区会把控件一起抹掉。因此这里做两件事：
;   1. 给标题栏套上真的 DwmSetWindowAttribute（Mica / 明暗 / 圆角），和设置窗口一致；
;   2. 客户区画一层同色系、非常淡的静态竖向渐变兜底，不依赖壁纸，也不会过期或闪烁。
; 所有调用都包在 try 里，任何一步失败都退回 AHK 原来的纯色窗口，不影响弹窗功能。
class PopupStyle
{
    static windows := Map()
    static hooked := false

    ; 在 AddText 里带上这个选项，让文字背景透明，露出下面的渐变。
    ; AHK Gui 的文字默认是黑色；暗色渐变（30,30,30 → 27,27,27）上黑字几乎看不见，
    ; 所以暗色下显式给浅灰前景。亮色保持 AHK 原来的默认黑色，一个值都不改。
    static TextOptions(options := "") => options " +BackgroundTrans" (PopupStyle.Dark() ? " cF2F2F2" : "")

    static Apply(g, dark := "")
    {
        try
        {
            if dark = ""
                dark := PopupStyle.Dark()
            g.Opt("+LastFound")
            hwnd := WinExist()
            if !hwnd
                return
            PopupStyle.windows[hwnd] := dark ? 2 : 1
            if !PopupStyle.hooked
            {
                OnMessage(0x0014, ObjBindMethod(PopupStyle, "OnEraseBkgnd"))
                PopupStyle.hooked := true
            }
            backdrop := 2
            DllCall("dwmapi\DwmSetWindowAttribute", "Ptr", hwnd, "Int", 38, "Int*", backdrop, "Int", 4)
            corner := 2
            DllCall("dwmapi\DwmSetWindowAttribute", "Ptr", hwnd, "Int", 33, "Int*", corner, "Int", 4)
            immersive := dark ? 1 : 0
            DllCall("dwmapi\DwmSetWindowAttribute", "Ptr", hwnd, "Int", 20, "Int*", immersive, "Int", 4)
            DllCall("InvalidateRect", "Ptr", hwnd, "Ptr", 0, "Int", 1)
        }
        catch
        {
        }
    }

    ; 窗口销毁后清掉记录，避免句柄复用；找不到窗口时也安全。
    static Forget(g)
    {
        try
        {
            g.Opt("+LastFound")
            PopupStyle.windows.Delete(WinExist())
        }
        catch
        {
        }
    }

    static OnEraseBkgnd(wParam, lParam, msg, hwnd)
    {
        if !PopupStyle.windows.Has(hwnd)
            return
        try
        {
            dark := PopupStyle.windows[hwnd] = 2
            rect := Buffer(16)
            DllCall("GetClientRect", "Ptr", hwnd, "Ptr", rect)
            w := NumGet(rect, 8, "Int")
            h := NumGet(rect, 12, "Int")
            if (w <= 0 || h <= 0)
                return
            ; 暗色弹窗底的中性灰：不要带蓝色调，和设置窗口的黑白灰一致。
            if dark
                top := PopupStyle.Color16(30, 30, 30), bottom := PopupStyle.Color16(27, 27, 27)
            else
                top := PopupStyle.Color16(243, 244, 246), bottom := PopupStyle.Color16(237, 243, 248)
            verts := Buffer(32)
            NumPut("Int", 0, verts, 0)
            NumPut("Int", 0, verts, 4)
            NumPut("UShort", top[1], verts, 8), NumPut("UShort", top[2], verts, 10)
            NumPut("UShort", top[3], verts, 12), NumPut("UShort", 0xFFFF, verts, 14)
            NumPut("Int", w, verts, 16)
            NumPut("Int", h, verts, 20)
            NumPut("UShort", bottom[1], verts, 24), NumPut("UShort", bottom[2], verts, 26)
            NumPut("UShort", bottom[3], verts, 28), NumPut("UShort", 0xFFFF, verts, 30)
            mesh := Buffer(8)
            NumPut("UInt", 0, mesh, 0)
            NumPut("UInt", 1, mesh, 4)
            ; GRADIENT_FILL_RECT_V = 1，从顶部顶点渐变到底部顶点。
            DllCall("msimg32\GradientFill", "Ptr", wParam, "Ptr", verts, "UInt", 2, "Ptr", mesh, "UInt", 1, "UInt", 1)
            return 1
        }
        catch
        {
        }
        return 1
    }

    static Color16(r, g, b) => [r * 257, g * 257, b * 257]

    static Dark()
    {
        mode := ""
        try mode := ini.appearance
        if mode = "dark"
            return true
        if mode = "light"
            return false
        return A_Hour < 7 || A_Hour >= 19
    }
}
