#Requires AutoHotkey v2.0
#SingleInstance Force
CoordMode("Mouse", "Screen")

; AltSnap 拖动的"响应延迟"与"鼠标移位"测量
;   阶段 0：不启动工具，只让 AltSnap 拖 → 得到鼠标移位的基线（判断移位是不是 AltSnap 自己的）
;   阶段 1：启动工具，AltSnap 拖 → 延迟 + 移位
;   阶段 2：启动工具，原生拖标题栏 → 延迟

EXE  := A_AhkPath   ; 用当前解释器路径，不写死机器路径
TOOL := A_ScriptDir . "\move.ahk"
TGT  := A_ScriptDir . "\_target.ahk"
LOGF := A_ScriptDir . "\_altspeed.log"
TGTL := A_ScriptDir . "\_tgt.log"

try FileDelete(LOGF)
try FileDelete(TGTL)

Say(t) {
    global LOGF
    FileAppend(t . "`n", LOGF)
}

; ---------------- 显示器：逻辑矩形 + 真实缩放 ----------------
MonList() {
    out := []
    n := MonitorGetCount()
    Loop n {
        i := A_Index
        MonitorGetWorkArea(i, &l, &t, &r, &b)
        MonitorGet(i, &fl, &ft, &fr, &fb)
        dev := ""
        try dev := MonitorGetName(i)
        vw := fr - fl
        sc := 1.0
        ps := PhysSize(dev)
        if (ps && ps.w > 0 && vw > 0) {
            sc := Round(ps.w / vw * 4) / 4
            if (sc < 1.0)
                sc := 1.0
        }
        out.Push({idx: i, l: l, t: t, r: r, b: b, w: r - l, h: b - t, scale: sc})
    }
    return out
}

PhysSize(dev) {
    if (dev = "")
        return 0
    buf := Buffer(220, 0)
    NumPut("ushort", 220, buf, 68)
    if (!DllCall("EnumDisplaySettingsW", "wstr", dev, "uint", 0xFFFFFFFF, "ptr", buf))
        return 0
    return {w: NumGet(buf, 172, "uint"), h: NumGet(buf, 176, "uint")}
}

; ---------------- 起一个靶窗口，返回 hwnd 与初始矩形 ----------------
NewTarget(x, y, w, h) {
    global EXE, TGT, TGTL
    try FileDelete(TGTL)
    Run(Format('"{1}" "{2}" {3} {4} {5} {6}', EXE, TGT, x, y, w, h))
    txt := ""
    Loop 40 {
        Sleep(150)
        try txt := FileRead(TGTL)
        if (txt != "")
            break
    }
    if (txt = "")
        return 0
    ln := StrSplit(Trim(txt, "`r`n"), "`n")
    rc := StrSplit(ln[2], ",")
    return {hwnd: Integer(ln[1]), x: Integer(rc[1]), y: Integer(rc[2]), w: Integer(rc[3]), h: Integer(rc[4])}
}

; 等窗口尺寸变化，返回毫秒；超时返回 -1
WaitResize(hwnd, w0, h0, t0, limit) {
    Loop {
        if (!WinExist("ahk_id " . hwnd))
            return -1
        WinGetPos(&ax, &ay, &aw, &ah, "ahk_id " . hwnd)
        if (Abs(aw - w0) > 6 || Abs(ah - h0) > 6)
            return A_TickCount - t0
        if (A_TickCount - t0 > limit)
            return -1
        Sleep(10)
    }
}

; AltSnap 式拖动：Alt + 左键从客户区中间拖到 (tx,ty)
AltDrag(hwnd, tx, ty) {
    WinGetPos(&x, &y, &w, &h, "ahk_id " . hwnd)
    gx := x + w // 2
    gy := y + h // 2
    WinActivate("ahk_id " . hwnd)
    Sleep(350)
    MouseMove(gx, gy, 0)
    Sleep(250)
    SendInput("{LAlt down}")
    Sleep(200)
    SendInput("{LButton down}")
    Sleep(200)
    Loop 20 {
        f := A_Index / 20
        MouseMove(Round(gx + (tx - gx) * f), Round(gy + (ty - gy) * f), 0)
        Sleep(25)
    }
    Sleep(120)
    MouseGetPos(&ux, &uy)
    WinGetPos(&bx, &by, &bw, &bh, "ahk_id " . hwnd)
    t0 := A_TickCount
    SendInput("{LButton up}")
    Sleep(80)
    SendInput("{LAlt up}")
    return {t0: t0, ux: ux, uy: uy, bw: bw, bh: bh}
}

; 原生拖动：抓标题栏
TitleDrag(hwnd, tx, ty) {
    WinGetPos(&x, &y, &w, &h, "ahk_id " . hwnd)
    gx := x + w // 2
    gy := y + 20
    WinActivate("ahk_id " . hwnd)
    Sleep(350)
    MouseMove(gx, gy, 0)
    Sleep(250)
    SendInput("{LButton down}")
    Sleep(200)
    Loop 20 {
        f := A_Index / 20
        MouseMove(Round(gx + (tx - gx) * f), Round(gy + (ty - gy) * f), 0)
        Sleep(25)
    }
    Sleep(120)
    MouseGetPos(&ux, &uy)
    WinGetPos(&bx, &by, &bw, &bh, "ahk_id " . hwnd)
    t0 := A_TickCount
    SendInput("{LButton up}")
    return {t0: t0, ux: ux, uy: uy, bw: bw, bh: bh}
}

; ---------------- 选源屏 / 目标屏 ----------------
mons := MonList()
src := 0, dst := 0
for i, m in mons {
    for j, n in mons {
        if (i = j || m.scale = n.scale)
            continue
        adj := (m.r = n.l || n.r = m.l) && (Min(m.b, n.b) - Max(m.t, n.t) > 200)
        if (adj && m.w > n.w) {
            src := i, dst := j
            break 2
        }
    }
}
if (!src || !dst) {
    Say("FAIL: 找不到相邻且缩放不同的两块屏")
    ExitApp
}
s := mons[src], d := mons[dst]
Say(Format("src=#{} {}x{}@ {},{} scale{:.2f}   dst=#{} {}x{}@ {},{} scale{:.2f}"
    , src, s.w, s.h, s.l, s.t, s.scale, dst, d.w, d.h, d.l, d.t, d.scale))

w0 := Round(s.w * 0.6), h0 := Round(s.h * 0.5)
x0 := s.l + Round(s.w * 0.2), y0 := s.t + Round(s.h * 0.15)
; 目标光标点：两块屏都在这个点上交集，避免 DPI 坐标陷阱影响判定
tx := d.l + d.w // 2
ty := d.t + d.h // 2

; ================= 阶段 0：不启动工具 =================
Say("`n=== 阶段0：仅 AltSnap（工具未启动） ===")
t0 := NewTarget(x0, y0, w0, h0)
if (!t0) {
    Say("FAIL: 靶窗口没起来")
    ExitApp
}
Say(Format("靶窗口 {}  {}x{} @ {},{}", t0.hwnd, t0.w, t0.h, t0.x, t0.y))
r := AltDrag(t0.hwnd, tx, ty)
Sleep(1800)
MouseGetPos(&sx1, &sy1)
WinGetPos(&ax, &ay, &aw, &ah, "ahk_id " . t0.hwnd)
Say(Format("松手时鼠标 {},{}  →  1.8s 后 {},{}   位移 Δ{},{}"
    , r.ux, r.uy, sx1, sy1, sx1 - r.ux, sy1 - r.uy))
Say(Format("窗口 {}x{} -> {}x{} @ {},{}", r.bw, r.bh, aw, ah, ax, ay))
WinClose("ahk_id " . t0.hwnd)
Sleep(600)

; ================= 阶段 1：启动工具 + AltSnap =================
Say("`n=== 阶段1：AltSnap（工具已启动） ===")
Run('"' . EXE . '" "' . TOOL . '"')
Sleep(1800)

t1 := NewTarget(x0, y0, w0, h0)
if (!t1) {
    Say("FAIL: 靶窗口没起来")
    ExitApp
}
Sleep(400)
r := AltDrag(t1.hwnd, tx, ty)
lat := WaitResize(t1.hwnd, r.bw, r.bh, r.t0, 3000)
Sleep(2000)
MouseGetPos(&sx2, &sy2)
WinGetPos(&ax, &ay, &aw, &ah, "ahk_id " . t1.hwnd)
Say(Format("反应延迟 {} ms   尺寸 {}x{} -> {}x{}", lat, r.bw, r.bh, aw, ah))
Say(Format("松手时鼠标 {},{}  →  2.0s 后 {},{}   位移 Δ{},{}"
    , r.ux, r.uy, sx2, sy2, sx2 - r.ux, sy2 - r.uy))
WinClose("ahk_id " . t1.hwnd)
Sleep(2500)

; ================= 阶段 2：原生拖标题栏 =================
Say("`n=== 阶段2：原生拖标题栏（工具已启动） ===")
t2 := NewTarget(x0, y0, w0, h0)
if (!t2) {
    Say("FAIL: 靶窗口没起来")
    ExitApp
}
Sleep(400)
r := TitleDrag(t2.hwnd, tx, ty)
lat := WaitResize(t2.hwnd, r.bw, r.bh, r.t0, 3000)
Sleep(1500)
WinGetPos(&ax, &ay, &aw, &ah, "ahk_id " . t2.hwnd)
Say(Format("反应延迟 {} ms   尺寸 {}x{} -> {}x{}", lat, r.bw, r.bh, aw, ah))
WinClose("ahk_id " . t2.hwnd)

Say("`nDONE")
ExitApp
