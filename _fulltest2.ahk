#Requires AutoHotkey v2.0
#SingleInstance Force
CoordMode("Mouse", "Screen")

EXE  := A_AhkPath   ; 用当前解释器路径，不写死机器路径
TOOL := A_ScriptDir . "\move.ahk"
LOGF := A_ScriptDir . "\_full2.log"

try FileDelete(LOGF)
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
    Log("FAIL: 没找到相邻的跨缩放屏对")
    ExitApp
}

s := mons[si]
d := mons[di]
Log(Format("src=#{1} {2}x{3} {4}   dst=#{5} {6}x{7} {8}   dstWork={9},{10}-{11},{12}"
    , si, s.w, s.h, s.scale, di, d.w, d.h, d.scale, d.l, d.t, d.r, d.b))

w0 := Round(s.w * 0.97)
h0 := Round(s.h * 0.97)
x0 := s.l + (s.w - w0) // 2
y0 := s.t + (s.h - h0) // 2

Run('"' . EXE . '" "' . TOOL . '"')
Sleep(1200)

Run("notepad.exe")
if (!WinWait("ahk_exe notepad.exe", , 6)) {
    Log("FAIL: notepad 没起来")
    ExitApp
}
Sleep(700)
nh := WinExist("ahk_exe notepad.exe")
WinActivate("ahk_id " . nh)
Sleep(300)
WinMove(x0, y0, w0, h0, "ahk_id " . nh)
Sleep(400)
WinMove(x0, y0, w0, h0, "ahk_id " . nh)
Sleep(600)

WinGetPos(&bx, &by, &bw, &bh, "ahk_id " . nh)
Log("BEFORE " . bx . "," . by . " " . bw . "x" . bh)

SendInput("{LButton up}")
Sleep(200)

gxp := ToPhys(bx + bw // 2, by + 22)
tgtp := ToPhys(d.l + d.w // 2, d.t + 120)
Log("grab=" . gxp.x . "," . gxp.y . "  drop=" . tgtp.x . "," . tgtp.y)
MouseMove(gxp.x, gxp.y, 0)
Sleep(400)
SendInput("{LButton down}")
Sleep(250)
Loop 22 {
    f := A_Index / 22
    MouseMove(Round(gxp.x + (tgtp.x - gxp.x) * f), Round(gxp.y + (tgtp.y - gxp.y) * f), 0)
    Sleep(30)
}
Sleep(250)
SendInput("{LButton up}")
Log("拖动结束")

Loop 20 {
    Sleep(200)
    WinGetPos(&ax, &ay, &aw, &ah, "ahk_id " . nh)
    over := (ax < d.l) || (ay < d.t) || (ax + aw > d.r) || (ay + ah > d.b)
    Log(Format("t={1}ms  {2},{3} {4}x{5}  超界={6}  占工作区 {7}% x {8}%"
        , A_Index * 200, ax, ay, aw, ah, over ? "是" : "否"
        , Round(aw / d.w * 100), Round(ah / d.h * 100)))
}

WinClose("ahk_id " . nh)
ExitApp
