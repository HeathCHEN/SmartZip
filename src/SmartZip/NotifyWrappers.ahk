; SmartZip 通知/弹窗薄包装：调用共享 modules/Notify.ahk，保持原方法调用入口兼容。

    MsgBoxCascade(text, title, options := "") => Notify.MsgBox(this, text, title, options)
    ShowCheckNotify() => Notify.ShowCheckNotify(this)
    ShowFailures() => Notify.ShowFailures(this)
    ShowResultNotify() => Notify.ShowResultNotify(this)
    ShowSkipsOnly() => Notify.ShowSkipsOnly(this)
    ShowVolumeNotices(notices) => Notify.ShowVolumeNotices(this, notices)

