#Requires AutoHotkey v2.0
#SingleInstance Force
Persistent

; =====================================================================
;  win-move  ——  跨不同分辨率的显示器「等比搬运」窗口
;
;  鼠标直接把窗口拖到另一块屏、松手   → 自动按原占比重排（无需热键）
;  配合 AltSnap 的 Alt + 左键拖动      → 同样识别，且可从窗口任意位置抓
;  Win  + Alt + ← / →    把当前窗口按它在源屏的相对占比，搬到相邻屏幕
;  Ctrl + Alt + ← / →    同上（备用组合）
;  Ctrl + Alt + 1..9     按同等占比，搬到指定编号的屏幕
;
;  核心公式：新占屏比例 = 原占屏比例 × (目标屏缩放 ÷ 源屏缩放)
;            新尺寸 = 原尺寸 ÷ 源屏尺寸 × 目标屏尺寸 × 该缩放比
;  同缩放屏时缩放比 = 1，退化为纯等比；100%↔150% 来回搬运可逆、不漂移。
;
;  判定方式：只比对窗口矩形的前后变化，完全不看按键状态。
;  AltSnap 的钩子会把 Alt 与左键的按下状态一起吞掉（GetAsyncKeyState 读到 0），
; 任何"按键是否按下"的判据对它都不成立，只有"窗口动了没有"是可靠的。
;
;  可选参数：
;    --selftest   只打印显示器几何与一次换算样例，不动任何窗口
;    --move       1.2 秒后对当前活动窗口执行一次「搬到右屏」（自测用）
; =====================================================================

Global MIN_W      := 320          ; 最小宽度，防止缩成一条线
Global MIN_H      := 220          ; 最小高度
Global REAPPLY_MS := 160          ; DPI 切换后补刀延迟（毫秒）
Global FIX_MS     := 800          ; 越界复查延迟（毫秒）；三次补刀在 160/380/620，800 即总收尾点
Global FIX_RETRY  := 320          ; 仍越界时的第二次复查间隔（只在真越界时才排）
Global DPI_COMP   := true         ; 跨缩放屏时乘「目标缩放 ÷ 源缩放」（关掉=一律纯等比）
Global SHOW_TIP   := true         ; 是否弹气泡提示
Global DEBUG      := false        ; 是否写 _trace.log（排查时改 true，或启动加 --debug）

Global DRAG_AUTO   := true        ; 鼠标 / AltSnap 拖动跨屏后自动等比（托盘可开关）
Global DRAG_POLL   := 40          ; 轮询间隔（毫秒）
Global DRAG_SETTLE := 300         ; AltSnap 场景：停稳多久算"松手"（读不到左键时的兜底）
Global DRAG_FORCE  := 400         ; 窗口压在边界上时，最多再等多久就按"已落定"处理
Global DRAG_COOL   := 1400        ; 处理完的静默期，避免补刀动作被再次判定

; _cur：光标到过的窗口的"上一帧矩形"（每帧刷新）。
; 既是"有没有动"的判据，也是拖动的等比基准——用上一帧而不是几秒前的
; 快照，才不会把窗口刚创建、刚还原时的临时尺寸当成基准。
Global _cur := Map()

; 正在跟踪"已经发生位移"的窗口
Global _slHwnd  := 0
Global _slBaseX := 0
Global _slBaseY := 0
Global _slBaseW := 0
Global _slBaseH := 0
Global _slLastX := 0
Global _slLastY := 0
Global _slStill := 0
Global _slCool  := 0
; 这次拖动能不能读到左键状态：能读 → 松手立刻收尾；读不到（AltSnap）→ 退回停稳判定
Global _slBtn   := false

; 幂等去重：上次处理过的窗口/屏/尺寸，避免同一次拖动被反复缩放
Global _lastHwnd := 0
Global _lastMon  := 0
Global _lastW    := 0
Global _lastH    := 0

; 保持默认的 DPI 感知级别（系统级），让坐标与目标窗口处在同一虚拟坐标系里，
; 这样"占比"换算在跨不同缩放比例的屏幕时才一致。
; 若改成 Per-Monitor V2，读到的窗口矩形会被系统再缩放一次，比例会漂移。

; 任意位置带 --debug 就打开跟踪日志
for a in A_Args
    if (a = "--debug")
        DEBUG := true

if (A_Args.Length > 0 && A_Args[1] = "--selftest") {
    SelfTest()
    ExitApp
}

if (A_Args.Length > 0 && A_Args[1] = "--move") {
    DEBUG := true
    Sleep(1200)
    ShiftWindow(1)
    Sleep(2500)
    ExitApp
}

if (A_Args.Length > 0 && A_Args[1] = "--to") {
    DEBUG := true
    Sleep(1200)
    JumpTo(Integer(A_Args[2]))
    Sleep(2500)
    ExitApp
}

; ---------- 热键 ----------
#!Right::ShiftWindow(1)
#!Left::ShiftWindow(-1)
^!Right::ShiftWindow(1)
^!Left::ShiftWindow(-1)

^!1::JumpTo(1)
^!2::JumpTo(2)
^!3::JumpTo(3)
^!4::JumpTo(4)
^!5::JumpTo(5)
^!6::JumpTo(6)
^!7::JumpTo(7)
^!8::JumpTo(8)
^!9::JumpTo(9)

; ---------- 托盘 ----------
A_IconTip := "win-move：窗口等比搬运"
A_TrayMenu.Delete()
A_TrayMenu.Add("拖动自动等比（开/关）", (*) => ToggleDrag())
A_TrayMenu.Add("跨缩放屏放大补偿（开/关）", (*) => ToggleComp())
A_TrayMenu.Add("暂停热键", (*) => Suspend(-1))
A_TrayMenu.Add("重新加载", (*) => Reload())
A_TrayMenu.Add()
A_TrayMenu.Add("退出",     (*) => ExitApp())
A_TrayMenu.Default := "暂停热键"

; 拖动监控：只在鼠标按下期间轮询，空闲时只读一次按键状态
SetTimer(WatchDrag, DRAG_POLL)
LogTrace("boot pid=" . ProcessExist())

TrayTip("win-move 已启动", "Win+Alt+←/→ 等比搬窗口`nCtrl+Alt+1..9 搬去指定屏", 1)
return

; =====================================================================
;  主流程
; =====================================================================

ShiftWindow(dir) {
    hwnd := WinExist("A")
    LogTrace("fire dir=" . dir . " active=" . hwnd . " title=" . WinGetTitle("A"))
    if (!hwnd || !PrepareWindow(hwnd))
        return

    WinGetPos(&x, &y, &w, &h, "ahk_id " . hwnd)
    if (w <= 0 || h <= 0)
        return

    mons := GetMonitors()
    if (mons.Length < 2) {
        Tip("只检测到 1 台显示器")
        return
    }

    si := BestMonitor(mons, x, y, w, h)
    di := NeighborMonitor(mons, si, dir)
    if (!di)
        return

    Apply(mons[si], mons[di], hwnd, x, y, w, h)
}

JumpTo(n) {
    hwnd := WinExist("A")
    if (!hwnd || !PrepareWindow(hwnd))
        return

    mons := GetMonitors()
    if (n > mons.Length) {
        Tip("没有第 " . n . " 台显示器（共 " . mons.Length . " 台）")
        return
    }

    WinGetPos(&x, &y, &w, &h, "ahk_id " . hwnd)
    if (w <= 0 || h <= 0)
        return

    si := BestMonitor(mons, x, y, w, h)
    if (si = n) {
        Tip("已经在这块屏上了")
        return
    }

    Apply(mons[si], mons[n], hwnd, x, y, w, h)
}

; 目标尺寸：先按屏占比算，再乘缩放比 k = 目标缩放 ÷ 源缩放
;   同缩放屏      k = 1     → 纯等比，与旧行为完全一致
;   100% -> 150%  k = 1.5   → 目标屏上占屏比例 ×1.5，物理上不再"缩水"变小
;   150% -> 100%  k = 0.667 → 占屏比例 ×2/3，搬回来正好还原，来回可逆
TargetSize(src, dst, pw, ph) {
    global DPI_COMP, MIN_W, MIN_H
    k := DPI_COMP ? (dst.scale / src.scale) : 1.0
    nw := Min(dst.w, Max(MIN_W, Round(pw / src.w * dst.w * k)))
    nh := Min(dst.h, Max(MIN_H, Round(ph / src.h * dst.h * k)))
    return {w: nw, h: nh, k: k}
}

Apply(src, dst, hwnd, x, y, w, h) {
    global MIN_W, MIN_H, REAPPLY_MS, FIX_MS, SHOW_TIP

    relX := (x - src.l) / src.w
    relY := (y - src.t) / src.h
    relW := w / src.w
    relH := h / src.h

    sz := TargetSize(src, dst, w, h)
    nw := sz.w, nh := sz.h
    nx := Min(Max(dst.l + Round(relX * dst.w), dst.l), dst.r - nw)
    ny := Min(Max(dst.t + Round(relY * dst.h), dst.t), dst.b - nh)

    LogTrace("apply src#" . src.idx . " -> dst#" . dst.idx . "  " . nx . "," . ny . " " . nw . "x" . nh)
    WinMove(nx, ny, nw, nh, "ahk_id " . hwnd)

    ; 跨 DPI 显示器时，系统会按物理尺寸再改一次窗口尺寸，
    ; 这里分三次补刀，把窗口拉回我们算出的等比尺寸
    SetTimer(ReApply.Bind(hwnd, nx, ny, nw, nh), -REAPPLY_MS)
    SetTimer(ReApply.Bind(hwnd, nx, ny, nw, nh), -(REAPPLY_MS + 220))
    SetTimer(ReApply.Bind(hwnd, nx, ny, nw, nh), -(REAPPLY_MS + 460))
    SetTimer(FixIfSpill.Bind(hwnd, nx, ny, nw, nh, dst, 2), -FIX_MS)

    if (SHOW_TIP)
        Tip("→ 屏 " . dst.idx . "   " . nw . " × " . nh)
}

; =====================================================================
;  窗口 / 显示器工具
; =====================================================================

; 光标下可能是子控件，往上找顶层窗口（GA_ROOT = 2）
RootWindow(hwnd) {
    r := DllCall("GetAncestor", "Ptr", hwnd, "UInt", 2, "Ptr")
    return r ? r : hwnd
}

PrepareWindow(hwnd) {
    cls := WinGetClass("ahk_id " . hwnd)
    if (cls = "Progman" || cls = "WorkerW" || cls = "Shell_TrayWnd" || cls = "Shell_SecondaryTrayWnd")
        return false
    if (WinGetMinMax("ahk_id " . hwnd) != 0)      ; 最大化/最小化的窗口先还原，才有真实尺寸
        WinRestore("ahk_id " . hwnd)
    return true
}

; 逻辑工作区 + 每块屏的真实缩放比。
; 缩放比不能用 GetDpiForMonitor 读 —— 本进程是 system-DPI-aware，
; 该 API 的结果同样被 DPI 虚拟化，五块屏实测全部返回 96（100%），
; 跟真实的 1.5 完全对不上。改用「物理分辨率 ÷ 逻辑宽度」，
; 实测 2048 / 1365 = 1.5004 → 吸附到 1.5，稳定且与屏幕设置一致。
GetMonitors() {
    n := MonitorGetCount()
    list := []
    Loop n {
        i := A_Index
        MonitorGetWorkArea(i, &l, &t, &r, &b)
        MonitorGet(i, &fl, &ft, &fr, &fb)
        dev := ""
        try dev := MonitorGetName(i)
        vw := fr - fl
        vh := fb - ft
        sc := 1.0
        ps := PhysSize(dev)
        if (ps && ps.w > 0 && ps.h > 0 && vw > 0 && vh > 0) {
            ; EnumDisplaySettings 返回的是"未旋转"的物理分辨率，竖屏时宽高正好反着。
            ; 这里不去读 dmDisplayOrientation（结构体偏移容易踩错），而是把两种假设
            ; 都算一遍，取"宽比 ≈ 高比"的那一种 —— 竖屏、125%/175% 这类非整数缩放都能算对。
            e1 := Abs(ps.w / vw - ps.h / vh)                 ; 假设不旋转
            e2 := Abs(ps.h / vw - ps.w / vh)                 ; 假设转了 90°
            sc := (e2 < e1) ? ((ps.h / vw + ps.w / vh) / 2)
                            : ((ps.w / vw + ps.h / vh) / 2)
            sc := Round(sc * 4) / 4          ; 吸附到 100/125/150/175/200% 档
            if (sc < 1.0 || sc > 3.0)
                sc := 1.0
        }
        list.Push({idx: i, l: l, t: t, r: r, b: b, w: r - l, h: b - t
            , dpi: Round(sc * 96), scale: sc
            , pw: Round(vw * sc), ph: Round(vh * sc)})
    }
    return list
}

; 显示器物理分辨率（EnumDisplaySettings 的 dmPelsWidth / dmPelsHeight）
PhysSize(dev) {
    if (dev = "")
        return 0
    buf := Buffer(220, 0)
    NumPut("ushort", 220, buf, 68)
    if (!DllCall("EnumDisplaySettingsW", "wstr", dev, "uint", 0xFFFFFFFF, "ptr", buf))
        return 0
    return {w: NumGet(buf, 172, "uint"), h: NumGet(buf, 176, "uint")}
}

; 窗口可能横跨两块屏，取重叠面积最大的那块
; 窗口是否完整落在某一块屏的工作区内；返回显示器编号，跨屏则返回 0
InsideOneRect(r) {
    static cache := 0, cacheT := 0
    now := A_TickCount
    if (!cache || now - cacheT > 500) {
        cache := GetMonitors()
        cacheT := now
    }
    for _, m in cache {
        if (r.x >= m.l && r.y >= m.t && r.x + r.w <= m.r && r.y + r.h <= m.b)
            return m.idx
    }
    return 0
}

BestMonitor(mons, x, y, w, h) {
    best := 0, bestArea := 0
    for i, m in mons {
        iw := Min(x + w, m.r) - Max(x, m.l)
        ih := Min(y + h, m.b) - Max(y, m.t)
        if (iw > 0 && ih > 0) {
            a := iw * ih
            if (a > bestArea)
                bestArea := a, best := i
        }
    }
    if (best)
        return best

    cx := x + w // 2, cy := y + h // 2
    bestD := 1.0e18
    for i, m in mons {
        dx := Max(m.l - cx, 0, cx - m.r)
        dy := Max(m.t - cy, 0, cy - m.b)
        d := dx * dx + dy * dy
        if (d < bestD)
            bestD := d, best := i
    }
    return best
}

; dir = 1 往右（左边缘更靠右的屏）；dir = -1 往左
NeighborMonitor(mons, cur, dir) {
    c := mons[cur]
    best := 0, bestD := 1.0e18, bestOv := -1.0e18

    for i, m in mons {
        if (i = cur)
            continue
        d := (dir > 0) ? (m.l - c.l) : (c.l - m.l)
        if (d <= 20)                       ; 同一列
            continue
        ov := Min(c.b, m.b) - Max(c.t, m.t)   ; 垂直重叠越多越像"隔壁"
        if (d < bestD || (d = bestD && ov > bestOv))
            bestD := d, bestOv := ov, best := i
    }
    if (best)
        return best

    ; 到边了就绕回最另一侧
    for i, m in mons {
        if (i = cur)
            continue
        if (!best || (dir > 0 ? m.l < mons[best].l : m.l > mons[best].l))
            best := i
    }
    return best
}

Tip(text) {
    ToolTip(text)
    SetTimer(() => ToolTip(), -1000)
}

ReApply(hwnd, nx, ny, nw, nh) {
    if !WinExist("ahk_id " . hwnd)
        return
    WinMove(nx, ny, nw, nh, "ahk_id " . hwnd)
    WinGetPos(&ax, &ay, &aw, &ah, "ahk_id " . hwnd)
    LogTrace("  reapply -> actual " . ax . "," . ay . " " . aw . "x" . ah)
}

LogTrace(text) {
    global DEBUG
    if (!DEBUG)
        return
    f := A_ScriptDir . "\_trace.log"
    try {
        if (FileExist(f) && FileGetSize(f) > 1048576)   ; 超过 1MB 就换新，别无限长
            FileDelete(f)
        FileAppend(A_Now . " " . text . "`n", f)
    }
}

; =====================================================================
;  拖动自动等比：鼠标把窗口拖到另一块屏，松手即按原占比重排
; =====================================================================

WatchDrag() {
    global DRAG_AUTO, DRAG_POLL, DRAG_SETTLE, DRAG_COOL, DRAG_FORCE
    global _cur, _slHwnd, _slBaseX, _slBaseY, _slBaseW, _slBaseH
    global _slLastX, _slLastY, _slStill, _slCool, _lastHwnd, _slBtn

    if (!DRAG_AUTO)
        return

    now := A_TickCount

    ; 光标下的窗口纳入观察。AltSnap 拖动时会盖一层自己的预览窗在光标下，
    ; 所以每个窗口留 3 秒观察期，预览层挡一下也不至于丢线索。
    MouseGetPos(&cx, &cy, &uh)
    if (uh) {
        h := RootWindow(uh)
        if (h && !SkipWindow(h) && !_cur.Has(h) && _cur.Count < 32) {
            r := RectOf(h)
            if (r)
                _cur[h] := r
        }
    }

    ; 过期条目清掉
    dead := []
    for h, r in _cur
        if (h != _slHwnd && now - r.t > 3000)
            dead.Push(h)
    for h in dead
        _cur.Delete(h)

    ; ---------- 正在跟踪某扇窗的位移 ----------
    if (_slHwnd) {
        h := _slHwnd
        r := RectOf(h)
        if (!r) {
            _slHwnd := 0
            return
        }
        _cur[h] := r                       ; 观察值照常刷新，基准不动

        ; 普通拖动：左键状态可读，松手那一帧就收尾（延迟 ≤ 一个轮询周期）
        ; AltSnap：钩子把左键按下吞掉，这里永远读不到，只能靠下面"停稳"判定
        btn := GetKeyState("LButton", "P")
        if (btn)
            _slBtn := true
        else if (_slBtn) {
            LogTrace("release " . h . " at " . r.x . "," . r.y)
            if (FinishDragFrom(h, _slBaseX, _slBaseY, _slBaseW, _slBaseH, true)) {
                _slHwnd := 0
                _slBtn := false
                _slCool := now + DRAG_COOL
            }
            return
        }

        if (r.x = _slLastX && r.y = _slLastY) {
            _slStill += DRAG_POLL
            if (_slStill >= DRAG_SETTLE) {
                LogTrace("settle " . h . " at " . r.x . "," . r.y . " still=" . _slStill)
                force := (_slStill >= DRAG_FORCE)
                if (FinishDragFrom(h, _slBaseX, _slBaseY, _slBaseW, _slBaseH, force)) {
                    _slHwnd := 0
                    _slCool := now + DRAG_COOL
                }
            }
        } else {
            _slStill := 0
            _slLastX := r.x
            _slLastY := r.y
        }
        return
    }

    ; ---------- 静默期：只刷新观察值 ----------
    if (now < _slCool) {
        for h, r in _cur {
            nr := RectOf(h)
            if (nr)
                _cur[h] := nr
        }
        return
    }

    ; ---------- 找刚发生位移的窗口 ----------
    for h, r in _cur {
        nr := RectOf(h)
        if (!nr) {
            dead.Push(h)
            continue
        }
        if (nr.x != r.x || nr.y != r.y) {
            if (!Eligible(h)) {
                _cur[h] := nr
                continue
            }
            LogTrace("move start " . h . " base=" . r.x . "," . r.y . " " . r.w . "x" . r.h
                . " -> " . nr.x . "," . nr.y)
            _slHwnd  := h
            _slBaseX := r.x
            _slBaseY := r.y
            _slBaseW := r.w
            _slBaseH := r.h
            _slLastX := nr.x
            _slLastY := nr.y
            _slStill := 0
            _slBtn  := GetKeyState("LButton", "P") ? true : false
            _lastHwnd := 0                 ; 新的一次拖动，清掉上次的幂等缓存
        }
        _cur[h] := nr
    }
}

; 读窗口矩形；窗口没了返回 0
RectOf(id) {
    if (!id || !WinExist("ahk_id " . id))
        return 0
    WinGetPos(&x, &y, &w, &h, "ahk_id " . id)
    if (w <= 0 || h <= 0)
        return 0
    return {x: x, y: y, w: w, h: h, t: A_TickCount}
}

; 桌面/任务栏/预览层/工具窗，一律不参与
SkipWindow(id) {
    cls := WinGetClass("ahk_id " . id)
    if (cls = "Progman" || cls = "WorkerW" || cls = "Shell_TrayWnd" || cls = "Shell_SecondaryTrayWnd")
        return true
    if (InStr(cls, "AltSnap"))
        return true
    ex := WinGetExStyle("ahk_id " . id)
    if (ex & 0x80000)          ; WS_EX_LAYERED —— AltSnap 预览层这类
        return true
    if (ex & 0x80)             ; WS_EX_TOOLWINDOW
        return true
    return false
}

Eligible(hwnd) {
    cls := WinGetClass("ahk_id " . hwnd)
    if (cls = "Progman" || cls = "WorkerW" || cls = "Shell_TrayWnd" || cls = "Shell_SecondaryTrayWnd")
        return false
    if (WinGetMinMax("ahk_id " . hwnd) != 0)
        return false
    return true
}

; 以"拖动前"的矩形 sx,sy,sw,sh 作为比例基准，判断是否换了屏。
; 返回 true = 本次判定可以收尾（已处理 / 明确放弃）
; 返回 false = 还没确认落定（窗口压在两块屏之间，或比目标屏还宽），再等等
FinishDragFrom(hwnd, sx, sy, sw, sh, force := false) {
    global _lastHwnd, _lastMon, _lastW, _lastH

    LogTrace("finish> hwnd=" . hwnd . " exist=" . (WinExist("ahk_id " . hwnd) ? 1 : 0))
    if (!hwnd || !WinExist("ahk_id " . hwnd))
        return true
    if (WinGetMinMax("ahk_id " . hwnd) != 0) {
        LogTrace("finish> 已最大化,跳过")
        return true
    }

    WinGetPos(&x, &y, &w, &h, "ahk_id " . hwnd)
    LogTrace("finish> pos " . x . "," . y . " " . w . "x" . h . " base " . sx . "," . sy . " " . sw . "x" . sh)
    if (w <= 0 || h <= 0)
        return true
    if (x = sx && y = sy) {
        LogTrace("finish: 位置未变")
        return true
    }

    mons := GetMonitors()
    sm := BestMonitor(mons, sx, sy, sw, sh)
    dm := BestMonitor(mons, x, y, w, h)
    if (!sm || !dm || sm = dm) {
        ; 中心没换屏，但尺寸被明显放大（≥25%）——典型是应用收到 DPI 切换后
        ; 自己按物理像素放大了一次。这种窗口会一直越界留着，必须还原。
        if (sm && (w > sw * 1.25 || h > sh * 1.25)) {
            m := mons[sm]
            nx2 := Min(Max(sx, m.l), Max(m.l, m.r - sw))
            ny2 := Min(Max(sy, m.t), Max(m.t, m.b - sh))
            LogTrace("finish: 同屏但被放大 " . w . "x" . h . " → 还原 " . sw . "x" . sh)
            WinMove(nx2, ny2, sw, sh, "ahk_id " . hwnd)
        } else
            LogTrace("finish: 同屏 sm=" . sm . " dm=" . dm)
        return true
    }

    ; 落定判据：窗口要"完整落在某一块屏内"才算真的搬过去了。
    ; 压在边界上时动手，等于拿"半在屏上"的中间态去换算，比例必然歪——
    ; 这正是"移到边界附近、再全部推进去就比例不对"的根源。
    ; 例外：窗口本身比目标屏还宽时永远装不下，于是给一段更长的确认期
    ; （force = 停稳超过 1.2 秒），到点仍然按干净的基准算，只是会被收拢到屏内。
    dstm := mons[dm]
    fits := (w <= dstm.w && h <= dstm.h)
    cx := x + w // 2
    cy := y + h // 2
    inCenter := (cx >= dstm.l && cx < dstm.r && cy >= dstm.t && cy < dstm.b)
    ; 装得下 → 必须真的整块进去；装不下（窗口比目标屏还宽/高）→ 中心进去就算数，
    ; 否则这种窗口永远等不到"完整落入"，白白拖慢 1 秒多
    if (!force && !InsideOneRect({x: x, y: y, w: w, h: h}) && !(!fits && inCenter)) {
        LogTrace("wait 尚未完整落入某块屏 " . x . "," . y . " " . w . "x" . h)
        return false
    }

    ; 幂等：同一窗口、同一目标屏、已是上次算出的尺寸，不再重复处理
    if (_lastHwnd = hwnd && _lastMon = mons[dm].idx && Abs(_lastW - w) <= 2 && Abs(_lastH - h) <= 2) {
        LogTrace("skip 已按该比例处理过")
        return true
    }

    ; 位置锚点：沿用"光标抓在窗口内的相对位置"，缩放后那一点仍然在光标下，
    ; 这样窗口变大变小都不会让手下那个点跑掉（感觉上就是"鼠标没移位"）
    sz := TargetSize(mons[sm], mons[dm], sw, sh)
    MouseGetPos(&mxc, &myc)
    ap := AnchorPos(x, y, w, h, mxc, myc, sz.w, sz.h)
    DragApply(mons[sm], mons[dm], hwnd, sw, sh, ap.x, ap.y)
    return true
}

; 让"抓住的那一点"在缩放前后都停在光标下面
; 光标不在窗口内（例如拖到一半就松手落空）时退回左上角锚点
AnchorPos(x, y, w, h, cx, cy, nw, nh) {
    if (w > 0 && h > 0 && cx > x && cx < x + w && cy > y && cy < y + h) {
        rx := (cx - x) / w
        ry := (cy - y) / h
        return {x: Round(cx - rx * nw), y: Round(cy - ry * nh)}
    }
    return {x: x, y: y}
}

; 以"拖动前"的尺寸算占比，以"松手时"的位置为锚点，重排到目标屏
DragApply(src, dst, hwnd, pw, ph, dx, dy) {
    global MIN_W, MIN_H, REAPPLY_MS, FIX_MS, SHOW_TIP, DPI_COMP
    global _lastHwnd, _lastMon, _lastW, _lastH

    ; 尺寸规则见 TargetSize：先按屏占比算，再乘 k = 目标缩放 ÷ 源缩放。
    ; 位置以"松手处"为锚点，只做边界收拢。
    sz := TargetSize(src, dst, pw, ph)
    nw := sz.w, nh := sz.h
    mode := (Abs(sz.k - 1.0) < 0.001) ? "等比" : Format("等比×{:.2f}", sz.k)
    nx := Min(Max(dx, dst.l), dst.r - nw)
    ny := Min(Max(dy, dst.t), dst.b - nh)

    LogTrace(Format("drag {}->{} {}  缩放{:.2f}->{:.2f}  原占屏{:.1f}%x{:.1f}%  ->  {},{},{}x{}  新占屏{:.1f}%x{:.1f}%"
        , src.idx, dst.idx, mode, src.scale, dst.scale
        , pw / src.w * 100, ph / src.h * 100
        , nx, ny, nw, nh, nw / dst.w * 100, nh / dst.h * 100))
    WinMove(nx, ny, nw, nh, "ahk_id " . hwnd)

    _lastHwnd := hwnd, _lastMon := dst.idx, _lastW := nw, _lastH := nh

    SetTimer(ReApply.Bind(hwnd, nx, ny, nw, nh), -REAPPLY_MS)
    SetTimer(ReApply.Bind(hwnd, nx, ny, nw, nh), -(REAPPLY_MS + 220))
    SetTimer(ReApply.Bind(hwnd, nx, ny, nw, nh), -(REAPPLY_MS + 460))
    SetTimer(FixIfSpill.Bind(hwnd, nx, ny, nw, nh, dst, 2), -FIX_MS)

    if (SHOW_TIP)
        Tip("拖动 → 屏 " . dst.idx . "   " . nw . " × " . nh)
}

ToggleDrag() {
    global DRAG_AUTO
    DRAG_AUTO := !DRAG_AUTO
    Tip("拖动自动等比：" . (DRAG_AUTO ? "已开" : "已关"))
}

; 越界复查：有些应用（尤其是自己处理 WM_DPICHANGED 的）会在我们设完尺寸之后
; 再按物理像素放大一次，结果窗口超出整块屏。这里在动作后延时复查，
; 只要真越出目标屏就拉回我们算好的矩形，最多补两次。
; 只看"越界"不看"尺寸不符"——用户自己拉大窗口不该被强行改回去。
FixIfSpill(hwnd, tx, ty, tw, th, mon, left) {
    global FIX_RETRY
    if (!WinExist("ahk_id " . hwnd))
        return
    WinGetPos(&x, &y, &w, &h, "ahk_id " . hwnd)
    if (w <= 0 || h <= 0)
        return
    spill := (x < mon.l || y < mon.t || x + w > mon.r || y + h > mon.b)
    if (!spill)
        return
    ; 中心已经不在目标屏上了 → 用户自己把它挪走了，不要抢回来
    cxx := x + w // 2
    cyy := y + h // 2
    if (cxx < mon.l || cxx >= mon.r || cyy < mon.t || cyy >= mon.b)
        return
    LogTrace("fix 越界 " . x . "," . y . " " . w . "x" . h . " -> " . tx . "," . ty . " " . tw . "x" . th)
    WinMove(tx, ty, tw, th, "ahk_id " . hwnd)
    if (left > 1)
        SetTimer(FixIfSpill.Bind(hwnd, tx, ty, tw, th, mon, left - 1), -FIX_RETRY)
}

ToggleComp() {
    global DPI_COMP
    DPI_COMP := !DPI_COMP
    Tip("跨缩放屏放大补偿：" . (DPI_COMP ? "已开（占比 × 目标缩放/源缩放）" : "已关（一律纯等比）"))
}

; =====================================================================
;  自检：只打印几何计算，不动任何窗口
; =====================================================================

SelfTest() {
    out := ""
    mons := GetMonitors()
    out .= "显示器数量: " . mons.Length . "`n"
    for i, m in mons
        out .= Format("  #{1}  工作区 {2},{3} {4}x{5}  缩放 {6:.2f}  物理 {7}x{8}`n"
            , i, m.l, m.t, m.w, m.h, m.scale, m.pw, m.ph)
    if (mons.Length < 2) {
        out .= "只有一台显示器，无法演示跨屏换算。`n"
        FileAppend(out, "*")
        return
    }

    ; 逐对验证：以 60% x 50% 的样例窗口跨屏，检查是否等于「占比 × 缩放比」
    fails := 0
    out .= "`n── 跨屏换算（样例窗口 = 源屏 60% x 50%）──`n"
    for _, a in mons {
        sw := Round(a.w * 0.6)
        sh := Round(a.h * 0.5)
        for _, b in mons {
            if (a.idx = b.idx)
                continue
            sz := TargetSize(a, b, sw, sh)
            wantW := Round(sw / a.w * b.w * sz.k)
            wantH := Round(sh / a.h * b.h * sz.k)
            hitW := (wantW > b.w)
            hitH := (wantH > b.h)
            ok := (hitW || Abs(sz.w - wantW) <= 1) && (hitH || Abs(sz.h - wantH) <= 1)
            if (!ok)
                fails++
            out .= Format("  #{1}->#{2}  k={3:.2f}  {4}x{5} -> {6}x{7}   占屏 {8:.1f}%x{9:.1f}%（原 {10:.1f}%x{11:.1f}%）  {12}{13}`n"
                , a.idx, b.idx, sz.k, sw, sh, sz.w, sz.h
                , sz.w / b.w * 100, sz.h / b.h * 100
                , sw / a.w * 100, sh / a.h * 100
                , ok ? "ok" : "FAIL", (hitW || hitH) ? " (触限)" : "")
        }
    }
    out .= "判定: " . (fails ? "FAIL " . fails . " 处" : "PASS") . "`n"
    FileAppend(out, "*")
}
