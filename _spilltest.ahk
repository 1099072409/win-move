#Requires AutoHotkey v2.0
#SingleInstance Force
CoordMode("Mouse", "Screen")

EXE  := A_AhkPath   ; 用当前解释器路径，不写死机器路径
TOOL := A_ScriptDir . "\move.ahk"
TGT  := A_ScriptDir . "\_target.ahk"
LOGF := A_ScriptDir . "\_spill.log"

try FileDelete(LOGF)
try FileDelete(A_ScriptDir . "\_tgt.log")
try FileDelete(A_ScriptDir . "\_trace.log")

Log(t) {
    global LOGF
    FileAppend(t . "`n", LOGF)
}

OnError(ErrHandler)
ErrHandler(err, mode) {
    global LOGF
    FileAppend("ERR: " . err.Message . " | what=" . err.What . " | line=" . err.Line . "`n", LOGF)
    return 1
}

PhysSize(dev) {
    buf := Buffer(220, 0)
    NumPut("ushort", 220, buf, 68)
    if (!DllCall("EnumDisplaySettingsW", "wstr", dev, "uint", 0xFFFFFFFF, "ptr", buf))
        return 0
    return {w: NumGet(buf, 172, "uint"), h: NumGet(buf, 176, "uint")}
}

MonList() {
    out := []
    Loop MonitorGetCount() {
        i := A_Index
        MonitorGetWorkArea(i, &l, &t, &r, &b)
        MonitorGet(i, &fl, &ft, &fr, &fb)
        dev := ""
        try dev := MonitorGetName(i)
        sc := 1.0
        ps := PhysSize(dev)
        if (ps && ps.w > 0 && (fr - fl) > 0) {
            sc := Round(ps.w / (fr - fl) * 4) / 4
            if (sc < 1.0)
                sc := 1.0
        }
        out.Push({idx: i, l: l, t: t, r: r, b: b, w: r - l, h: b - t, scale: sc})
    }
    return out
}

ToPhys(vx, vy) {
    global mons
    for _, m in mons
        if (vx >= m.l && vx < m.r && vy >= m.t && vy < m.b)
            return {x: Round(m.l + (vx - m.l) * m.scale), y: Round(m.t + (vy - m.t) * m.scale)}
    return {x: vx, y: vy}
}

mons := MonList()
si := 0, di := 0
for i, a in mons {
    for j, b in mons {
        if (i = j || a.scale = b.scale)
            continue
        adj := ((a.r = b.l || b.r = a.l) && (Min(a.b, b.b) - Max(a.t, b.t) > 200))
            || ((a.b = b.t || b.t = a.b) && (Min(a.r, b.r) - Max(a.l, b.l) > 200))
        if (adj && a.w > b.w) {
            si := i, di := j
            break 2
        }
    }
}
if (!si) {
    Log("FAIL: 没有跨缩放相邻屏对")
    ExitApp
}

s := mons[si]
d := mons[di]
w0 := Round(s.w * 0.6)
h0 := Round(s.h * 0.5)
x0 := s.l + Round(s.w * 0.2)
y0 := s.t + Round(s.h * 0.15)

Run('"' . EXE . '" "' . TOOL . '"')
Sleep(1200)
Run('"' . EXE . '" "' . TGT . '" ' . x0 . ' ' . y0 . ' ' . w0 . ' ' . h0)

txt := ""
Loop 30 {
    Sleep(150)
    try txt := FileRead(A_ScriptDir . "\_tgt.log")
    if (txt != "")
        break
}
pv := StrSplit(Trim(txt, "`r`n"), "`n")
hwnd := Integer(pv[1])
rr := StrSplit(pv[2], ",")
bx := Integer(rr[1]), by := Integer(rr[2]), bw := Integer(rr[3]), bh := Integer(rr[4])
Log("BEFORE " . bx . "," . by . " " . bw . "x" . bh . "   dstWork=" . d.l . "," . d.t . "-" . d.r . "," . d.b)

SendInput("{LButton up}")
Sleep(200)
gxp := ToPhys(bx + bw // 2, by + 25)
tgtp := ToPhys(d.l + d.w // 2, d.t + 150)
cxp := ToPhys(bx + bw // 2, by + bh // 2)
MouseMove(cxp.x, cxp.y, 0)
Sleep(300)
Click()
Sleep(500)
MouseMove(gxp.x, gxp.y, 0)
Sleep(250)
SendInput("{LButton down}")
Sleep(400)
MouseMove(gxp.x + 10, gxp.y + 6, 0)
Sleep(120)
Loop 22 {
    f := A_Index / 22
    MouseMove(Round(gxp.x + (tgtp.x - gxp.x) * f), Round(gxp.y + (tgtp.y - gxp.y) * f), 0)
    Sleep(30)
}
Sleep(200)
SendInput("{LButton up}")

; 等工具动作完成（尺寸变小）
t0 := A_TickCount
Loop 40 {
    Sleep(50)
    WinGetPos(&ax, &ay, &aw, &ah, "ahk_id " . hwnd)
    if (Abs(aw - bw) > 8 || Abs(ah - bh) > 8)
        break
}
tAct := A_TickCount - t0
WinGetPos(&ax, &ay, &aw, &ah, "ahk_id " . hwnd)
Log(Format("动作完成 +{1}ms  {2},{3} {4}x{5}", tAct, ax, ay, aw, ah))

; 模拟应用自己按物理像素再放大 1.5 倍（会越出目标屏）
Sleep(600)
WinMove(ax, ay, Round(aw * 1.5), Round(ah * 1.5), "ahk_id " . hwnd)
WinGetPos(&bx2, &by2, &bw2, &bh2, "ahk_id " . hwnd)
Log(Format("模拟膨胀 -> {1},{2} {3}x{4}  越界={5}"
    , bx2, by2, bw2, bh2, ((bx2 < d.l) || (by2 < d.t) || (bx2 + bw2 > d.r) || (by2 + bh2 > d.b)) ? "是" : "否"))

ok := 0
Loop 20 {
    Sleep(100)
    WinGetPos(&cx, &cy, &cw, &ch, "ahk_id " . hwnd)
    over := (cx < d.l) || (cy < d.t) || (cx + cw > d.r) || (cy + ch > d.b)
    Log(Format("t+{1}ms  {2},{3} {4}x{5}  越界={6}", A_Index * 100, cx, cy, cw, ch, over ? "是" : "否"))
    if (!over && Abs(cw - aw) <= 4 && Abs(ch - ah) <= 4)
        ok := 1
}
Log("RESULT " . (ok ? "PASS 已拉回" : "FAIL 仍在越界"))
ExitApp
