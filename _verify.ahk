#Requires AutoHotkey v2.0
#SingleInstance Force

; end-to-end: hotkey path (Ctrl+Alt+3) on a real window
;
; 在 Git Bash 里带开关调用本文件时，必须加 MSYS_NO_PATHCONV=1，
; 否则 /ErrorStdOut 会被 MSYS 改写成 C:/Users/.../ErrorStdOut 这类路径，
; AHK 会把它当成脚本名，弹出 "Script file not found"。
;   MSYS_NO_PATHCONV=1 AutoHotkey64.exe /ErrorStdOut /validate _verify.ahk
EXE  := A_AhkPath   ; 用当前解释器路径，不写死机器路径
MAIN := "C:\JSONG_AI\tools\win-move\move.ahk"
LOGFILE := "C:\JSONG_AI\tools\win-move\_verify.log"
try FileDelete(LOGFILE)

Run('"' . EXE . '" "' . MAIN . '"')
Sleep(1800)
n := 0
try {
    for p in ComObjGet("winmgmts:").ExecQuery("Select CommandLine from Win32_Process where Name='AutoHotkey64.exe'")
        if (p.CommandLine && InStr(p.CommandLine, "move.ahk"))
            n += 1
}
FileAppend("move.ahk running instances=" . n . "`n", LOGFILE)

MonitorGetWorkArea(1, &sl, &st, &sr, &sb)
sw := sr - sl, sh := sb - st
w := Round(sw * 0.6), h := Round(sh * 0.5)
x := sl + Round(sw * 0.2), y := st + Round(sh * 0.15)

g := Gui("+AlwaysOnTop", "win-move verify")
g.Show("w" . w . " h" . h)
hwnd := g.Hwnd
WinMove(x, y, w, h, "ahk_id " . hwnd)
Sleep(300)
WinActivate("ahk_id " . hwnd)
Sleep(600)

WinGetPos(&bx, &by, &bw, &bh, "ahk_id " . hwnd)
FileAppend("BEFORE " . bx . "," . by . " " . bw . "x" . bh . "`n", LOGFILE)

SendLevel(10)
Send("^!3")
Sleep(1400)

WinGetPos(&nx, &ny, &nw, &nh, "ahk_id " . hwnd)
MonitorGetWorkArea(3, &dl, &dt, &dr, &db)
dw := dr - dl, dh := db - dt
ex := dl + Round(((bx - sl) / sw) * dw)
ey := dt + Round(((by - st) / sh) * dh)
ew := Round((bw / sw) * dw), eh := Round((bh / sh) * dh)
ok := (Abs(nw - ew) <= 4 && Abs(nh - eh) <= 4 && Abs(nx - ex) <= 4 && Abs(ny - ey) <= 4)

FileAppend("AFTER  " . nx . "," . ny . " " . nw . "x" . nh . "`n", LOGFILE)
FileAppend("EXPECT " . ex . "," . ey . " " . ew . "x" . eh . "`n", LOGFILE)
FileAppend("HOTKEY " . (ok ? "PASS" : "FAIL") . "`n", LOGFILE)

g.Destroy()
Sleep(300)
FileAppend("---done---`n", LOGFILE)
ExitApp
