#Requires AutoHotkey v2.0
#SingleInstance Force
CoordMode("Mouse", "Screen")

EXE  := A_AhkPath   ; 用当前解释器路径，不写死机器路径
TOOL := A_ScriptDir . "\move.ahk"
TGT  := A_ScriptDir . "\_target.ahk"
LOGF := A_ScriptDir . "\_dpitest.log"

try FileDelete(LOGF)
try FileDelete(A_ScriptDir . "\_tgt.log")

Log(t) {
    global LOGF
    FileAppend(t . "`n", LOGF)
}

; ---------- 选两块"相邻且缩放不同"的屏：宽屏(低缩放) -> 窄屏(高缩放) ----------
mons := MonList()
si := 0, di := 0
for i, m in mons {
    for j, n in mons {
        if (i = j || m.scale = n.scale || m.w <= n.w)
            continue
        adj := ((m.r = n.l || n.r = m.l) && (Min(m.b, n.b) - Max(m.t, n.t) > 300))
            || ((m.b = n.t || n.b = m.t) && (Min(m.r, n.r) - Max(m.l, n.l) > 300))
        if (adj) {
            si := i, di := j
            break 2
        }
    }
}
if (!si) {
    Log("FAIL 找不到相邻且缩放不同的两块屏")
    ExitApp
}
s := mons[si], d := mons[di]
kk := d.scale / s.scale
Log(Format("src #{1} {2}x{3}@{4},{5} 缩放{6:.2f}   dst #{7} {8}x{9}@{10},{11} 缩放{12:.2f}   k={13:.3f}"
    , si, s.w, s.h, s.l, s.t, s.scale, di, d.w, d.h, d.l, d.t, d.scale, kk))

SendInput("{LAlt up}")
SendInput("{LButton up}")
Sleep(300)

; ---------- 启工具（已有实例则被 #SingleInstance 顶替） ----------
Run('"' . EXE . '" "' . TOOL . '"')
Sleep(1800)

; ---------- 靶窗口：源屏 60% x 50% ----------
W := Round(s.w * 0.6), H := Round(s.h * 0.5)
X := s.l + Round(s.w * 0.2), Y := s.t + Round(s.h * 0.15)
Run('"' . EXE . '" "' . TGT . '" ' . X . ' ' . Y . ' ' . W . ' ' . H)
tt := ""
Loop 30 {
    Sleep(200)
    try tt := FileRead(A_ScriptDir . "\_tgt.log")
    if (tt != "")
        break
}
if (tt = "") {
    Log("FAIL 靶窗口没起来")
    ExitApp
}
p := StrSplit(Trim(tt, "`r`n"), "`n")
hwnd := Integer(p[1])

WinGetPos(&bx, &by, &bw, &bh, "ahk_id " . hwnd)
Log(Format("BEFORE {},{} {}x{}", bx, by, bw, bh))

fails := 0

; ================= 第一程：源屏 -> 目标屏 =================
ew := Round(bw / s.w * d.w * kk)
eh := Round(bh / s.h * d.h * kk)
Log(Format("--- A: #{} -> #{}  期望 {}x{}（原占屏 {:.1f}%x{:.1f}% × k={:.2f}）"
    , si, di, ew, eh, bw / s.w * 100, bh / s.h * 100, kk))

DragTo(hwnd, d.l + d.w // 2, d.t + (d.h - bh) // 2 + 25)
Sleep(2600)
WinGetPos(&ax, &ay, &aw, &ah, "ahk_id " . hwnd)
okA := (Abs(aw - ew) <= 6 && Abs(ah - eh) <= 6)
Log(Format("A AFTER {},{} {}x{}  占目标屏 {:.1f}%x{:.1f}%  {}", ax, ay, aw, ah
    , aw / d.w * 100, ah / d.h * 100, okA ? "PASS" : "FAIL"))
if (!okA)
    fails++

; 等工具把新基准登记下来（RefreshBase 在动作后 1.6s）
Sleep(2200)

; ================= 第二程：搬回来，验证可逆 =================
ew2 := Round(aw / d.w * s.w * (s.scale / d.scale))
eh2 := Round(ah / d.h * s.h * (s.scale / d.scale))
Log(Format("--- B: #{} -> #{}  期望 {}x{}（应回到最初的 {}x{}）", di, si, ew2, eh2, bw, bh))

DragTo(hwnd, s.l + s.w // 2, s.t + (s.h - ah) // 2 + 25)
Sleep(2600)
WinGetPos(&bx2, &by2, &bw2, &bh2, "ahk_id " . hwnd)
okB := (Abs(bw2 - bw) <= 6 && Abs(bh2 - bh) <= 6)
Log(Format("B AFTER {},{} {}x{}  原 {}x{}  {}", bx2, by2, bw2, bh2, bw, bh, okB ? "PASS" : "FAIL"))
if (!okB)
    fails++

; ================= 第三程：中途停在边界上 900ms 再推进去 =================
; 这就是用户报的"移到边界附近已经算上缩放、再全部推进去比例就不对"的场景：
; 停下时窗口压在两块屏上（未完整落入），工具必须"等"，而不是拿中间态去算。
WinGetPos(&cx3, &cy3, &cw3, &ch3, "ahk_id " . hwnd)
ew3 := Round(cw3 / s.w * d.w * kk)
eh3 := Round(ch3 / s.h * d.h * kk)
Log(Format("--- C: 基准 {}x{}  停在边界 900ms 后再推进  期望 {}x{}", cw3, ch3, ew3, eh3))

DragPause(hwnd, 3200, 967, 900, 3242, 967)
Sleep(2600)
WinGetPos(&ex3, &ey3, &ew3b, &eh3b, "ahk_id " . hwnd)
okC := (Abs(ew3b - ew3) <= 6 && Abs(eh3b - eh3) <= 6)
Log(Format("C AFTER {},{} {}x{}  占目标屏 {:.1f}%x{:.1f}%  {}", ex3, ey3, ew3b, eh3b
    , ew3b / d.w * 100, eh3b / d.h * 100, okC ? "PASS" : "FAIL"))
if (!okC)
    fails++

Log("RESULT " . (fails ? "FAIL " . fails : "PASS"))
ExitApp

; ---------- 拖标题栏到指定光标位置 ----------
DragTo(id, tx, ty) {
    global mons
    WinGetPos(&x, &y, &w, &h, "ahk_id " . id)
    ; 先点客户区把窗口激活（首次点击常被系统吃掉用于激活）
    p := ToPhys(x + w // 2, y + h // 2)
    MouseMove(p.x, p.y, 0)
    Sleep(200)
    Click()
    Sleep(450)
    WinGetPos(&x, &y, &w, &h, "ahk_id " . id)
    gx := x + w // 2
    gy := y + 25
    p := ToPhys(gx, gy)
    MouseMove(p.x, p.y, 0)
    Sleep(350)
    SendInput("{LButton down}")
    Sleep(250)
    Log(Format("  grab {} at {},{} -> {},{}", id, gx, gy, tx, ty))
    Loop 24 {
        f := A_Index / 24
        p := ToPhys(Round(gx + (tx - gx) * f), Round(gy + (ty - gy) * f))
        MouseMove(p.x, p.y, 0)
        Sleep(40)
    }
    Sleep(150)
    SendInput("{LButton up}")
    Sleep(200)
    WinGetPos(&qx, &qy, &qw, &qh, "ahk_id " . id)
    Log(Format("  released at {},{} {}x{}", qx, qy, qw, qh))
}

; ---------- 显示器清单（缩放出 物理分辨率 ÷ 逻辑宽度） ----------
MonList() {
    list := []
    Loop MonitorGetCount() {
        MonitorGetWorkArea(A_Index, &l, &t, &r, &b)
        MonitorGet(A_Index, &fl, &ft, &fr, &fb)
        dev := ""
        try dev := MonitorGetName(A_Index)
        sc := 1.0
        ps := PhysSize(dev)
        if (ps && ps.w > 0 && fr - fl > 0) {
            sc := Round(ps.w / (fr - fl) * 4) / 4
            if (sc < 1.0)
                sc := 1.0
        }
        list.Push({idx: A_Index, l: l, t: t, r: r, b: b, w: r - l, h: b - t, scale: sc})
    }
    return list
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

; 虚拟坐标 -> SetCursorPos 需要的物理坐标
; （AHK 在这台机器上的 MouseMove 不做 DPI 换算了，必须自己乘缩放比）
ToPhys(vx, vy) {
    global mons
    for _, m in mons {
        if (vx >= m.l && vx < m.r && vy >= m.t && vy < m.b)
            return {x: Round(m.l + (vx - m.l) * m.scale), y: Round(m.t + (vy - m.t) * m.scale)}
    }
    return {x: vx, y: vy}
}

; 拖到 (mx,my) 停 ms 毫秒，再继续拖到 (tx,ty) 松手
DragPause(id, mx, my, hold, tx, ty) {
    WinGetPos(&x, &y, &w, &h, "ahk_id " . id)
    p := ToPhys(x + w // 2, y + h // 2)
    MouseMove(p.x, p.y, 0)
    Sleep(200)
    Click()
    Sleep(450)
    WinGetPos(&x, &y, &w, &h, "ahk_id " . id)
    gx := x + w // 2
    gy := y + 25
    p := ToPhys(gx, gy)
    MouseMove(p.x, p.y, 0)
    Sleep(350)
    SendInput("{LButton down}")
    Sleep(250)
    Loop 16 {
        f := A_Index / 16
        p := ToPhys(Round(gx + (mx - gx) * f), Round(gy + (my - gy) * f))
        MouseMove(p.x, p.y, 0)
        Sleep(40)
    }
    Sleep(hold)
    WinGetPos(&hx, &hy, &hw, &hh, "ahk_id " . id)
    Log(Format("  paused at {},{} {}x{}  (hold {}ms)", hx, hy, hw, hh, hold))
    Loop 8 {
        f := A_Index / 8
        p := ToPhys(Round(mx + (tx - mx) * f), Round(my + (ty - my) * f))
        MouseMove(p.x, p.y, 0)
        Sleep(40)
    }
    Sleep(150)
    SendInput("{LButton up}")
    Sleep(200)
    WinGetPos(&qx, &qy, &qw, &qh, "ahk_id " . id)
    Log(Format("  released at {},{} {}x{}", qx, qy, qw, qh))
}
