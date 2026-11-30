#Requires AutoHotkey v2.0
#SingleInstance Force
CoordMode("Mouse", "Screen")

out := "A_ScreenDPI=" . A_ScreenDPI . "`n"
try {
    ctx := DllCall("GetThreadDpiAwarenessContext", "Ptr")
    aw := DllCall("GetAwarenessFromDpiAwarenessContext", "Int", ctx, "Int")
    out .= "awareness=" . aw . "   (0=unaware 1=system 2=permonitor)`n"
}

n := MonitorGetCount()
out .= "count=" . n . "`n"
Loop n {
    i := A_Index
    MonitorGet(i, &l, &t, &r, &b)
    MonitorGetWorkArea(i, &wl, &wt, &wr, &wb)
    dev := ""
    try dev := MonitorGetName(i)
    out .= "#" . i . "  bounds=" . l . "," . t . " " . (r - l) . "x" . (b - t)
    out .= "  work=" . (wr - wl) . "x" . (wb - wt) . "  dev=" . dev . "`n"
    ps := PhysSize(dev)
    if (ps)
        out .= "    phys=" . ps.w . "x" . ps.h
            . "  scaleW=" . Format("{:.4f}", ps.w / (r - l))
            . "  scaleH=" . Format("{:.4f}", ps.h / (b - t)) . "`n"
    else
        out .= "    phys=?`n"
    dp := MonDpi(wl, wt, wr, wb)
    out .= "    dpi=" . dp . "  scaleDpi=" . Format("{:.4f}", dp / 96) . "`n"
}
FileAppend(out, A_ScriptDir . "\_dpi.log")
FileAppend(out, "*")
ExitApp

PhysSize(dev) {
    if (dev = "")
        return 0
    buf := Buffer(220, 0)
    NumPut("ushort", 220, buf, 68)
    if (!DllCall("EnumDisplaySettingsW", "wstr", dev, "uint", 0xFFFFFFFF, "ptr", buf))
        return 0
    return { w: NumGet(buf, 172, "uint"), h: NumGet(buf, 176, "uint") }
}

MonDpi(wl, wt, wr, wb) {
    cx := (wl + wr) // 2
    cy := (wt + wb) // 2
    p := (cy << 32) | (cx & 0xFFFFFFFF)
    hm := DllCall("MonitorFromPoint", "int64", p, "uint", 2, "ptr")
    dx := 0
    dy := 0
    if (DllCall("Shcore.dll\GetDpiForMonitor", "ptr", hm, "int", 0, "uint*", &dx, "uint*", &dy) != 0)
        return 0
    return dx
}
