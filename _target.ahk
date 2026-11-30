#Requires AutoHotkey v2.0
#SingleInstance Force
CoordMode("Mouse", "Screen")

; AHK 启动时已建主窗口，进程 DPI 感知已锁定，这里改不动；
; 保持 system-aware，与工具进程同坐标系，便于对照测量


; 拖拽测试用的"靶窗口"，由独立进程持有，
; 这样才能被另一个进程真实拖动（同进程拖自己的窗口会把模态移动循环卡住）
;
; 带 4 个参数 x,y,w,h 时按参数定位；不带参数则落在 1 号屏 60%x50%

if (A_Args.Length >= 4) {
    X := Integer(A_Args[1]), Y := Integer(A_Args[2])
    W := Integer(A_Args[3]), H := Integer(A_Args[4])
} else {
    MonitorGetWorkArea(1, &sl, &st, &sr, &sb)
    sw := sr - sl, sh := sb - st
    W := Round(sw * 0.6), H := Round(sh * 0.5)
    X := sl + Round(sw * 0.2), Y := st + Round(sh * 0.15)
}

g := Gui("+AlwaysOnTop", "drag-target")
g.Show("w" . W . " h" . H)
WinMove(X, Y, W, H, "ahk_id " . g.Hwnd)
Sleep(300)
WinGetPos(&bx, &by, &bw, &bh, "ahk_id " . g.Hwnd)
FileAppend(g.Hwnd . "`n" . bx . "," . by . "," . bw . "," . bh . "`n", A_ScriptDir . "\_tgt.log")
WinActivate("ahk_id " . g.Hwnd)

Sleep(25000)
ExitApp
