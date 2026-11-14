#Requires AutoHotkey v2.0
#SingleInstance Force

; -- Requirments --
; 1. This script uses PowerToys FancyZones for window management,
; we assume the layouts have no padding ("Space around zones" disabled)
; for exact screen-edge boundary detection.

; Check if UI access is enabled in AutoHotkey, if not try enabling it
; needed for capturing hyperkey input when an elevated app is focused.
; Make sure the script is installed for "all users"
; (winget install AutoHotkey.AutoHotkey --scope machine)
if (!A_IsCompiled && !A_IsAdmin && !InStr(A_AhkPath, "_UIA")) {
    try {
        Run '*uiAccess "' A_ScriptFullPath '"'
        ExitApp
    } catch {
        MsgBox("Warning: AutoHotkey is running without UI access, did you install AutoHotkey for all users (Program Files)?`n`nYour Hyper Key might not work in administrator windows unless you enable UI access or run the script as admin. ",
            "UI access required", "Icon!")
    }
}

; Performance optimizations
ListLines 0
KeyHistory 0
SendMode "Input"
#WinActivateForce
SetWinDelay -1

; ============================================================================
; Virtual Desktop Helper - uses public IVirtualDesktopManager API
; ============================================================================
global VDManager := ComObject("{AA509086-5CA9-4C25-8F95-589D3C07B48A}", "{A5CD92FF-29BE-454C-8D04-D82879FB3F1B}")
global VDIsWindowOnCurrentDesktop := NumGet(NumGet(VDManager.Ptr, 0, "Ptr"), 3 * A_PtrSize, "Ptr")

IsWindowOnCurrentDesktop(hwnd) {
    result := 0
    try DllCall(VDIsWindowOnCurrentDesktop, "Ptr", VDManager.Ptr, "Ptr", hwnd, "Int*", &result)
    return result
}

; ============================================================================
; CapsLock as Hyper Key
; ============================================================================
global HyperTime := 0
global HyperDown := false
global LastMinimizedHwnd := 0

; CapsLock never toggles capitals, it's only used as the Hyper key
SetCapsLockState "AlwaysOff"

*CapsLock:: {
    global HyperTime, HyperDown
    ; Ignore key auto-repeat so the tap timer starts at the first press
    if HyperDown
        return
    HyperTime := A_TickCount
    HyperDown := true
}

*CapsLock Up:: {
    global HyperTime, HyperDown, LastMinimizedHwnd
    HyperDown := false
    LastMinimizedHwnd := 0

    ; Release LWin if it was held down by a window management shortcut
    if GetKeyState("LWin")
        Send "{Blind}{LWin Up}"

    ; If no other hotkeys fired between Down and Up, it was a tap.
    ; SendEvent, not Send (SendInput): an Escape sent via SendInput from this
    ; hotkey didn't reach an active InputHook (e.g. Apple Music mode)
    if (A_PriorHotkey = "*CapsLock" && A_TickCount - HyperTime < 400)
        SendEvent "{Escape}"
}

; ============================================================================
; Recover when another program's keyboard hook cuts us off
; ============================================================================
; Low-level keyboard hooks are called newest-first, and each one must pass the
; key on to the next. Some games (e.g. RDR2) install a hook on launch that doesn't,
; so our hotkeys stop firing while the key itself still reaches Windows.
; Raw input is delivered after all hooks, and only for keys no hook blocked. Our
; hook always blocks CapsLock, so raw input only ever sees a physical CapsLock
; when we've been cut off: then reinstall the hook to put it first again. This
; happens on the CapsLock press itself, so the Hyper shortcut that follows works.
RegisterRawInputWatch() {
    ; RAWINPUTDEVICE { usUsagePage, usUsage, dwFlags, hwndTarget }
    rid := Buffer(8 + A_PtrSize, 0)
    NumPut("UShort", 0x01, "UShort", 0x06, "UInt", 0x100, rid)  ; Generic Desktop / Keyboard, RIDEV_INPUTSINK
    NumPut("Ptr", A_ScriptHwnd, rid, 8)
    DllCall("RegisterRawInputDevices", "Ptr", rid, "UInt", 1, "UInt", rid.Size)
    OnMessage(0x00FF, OnRawInput)  ; WM_INPUT
}

OnRawInput(wParam, lParam, *) {
    global HyperTime, HyperDown
    static headerSize := 8 + 2 * A_PtrSize
    static buf := Buffer(headerSize + 16)
    size := buf.Size
    if DllCall("GetRawInputData", "Ptr", lParam, "UInt", 0x10000003, "Ptr", buf, "UInt*", &size, "UInt", headerSize, "UInt") = -1
        return
    ; RAWKEYBOARD { MakeCode, Flags, Reserved, VKey, ... }
    if (NumGet(buf, headerSize + 6, "UShort") != 0x14)  ; VK_CAPITAL
        return
    ; RAWINPUTHEADER.hDevice is 0 for injected input (e.g. SetCapsLockState), ignore it
    if !NumGet(buf, 8, "Ptr")
        return

    if (NumGet(buf, headerSize + 2, "UShort") & 1) {  ; RI_KEY_BREAK
        ; Released before the reinstalled hook could see it
        HyperDown := false
        return
    }
    if HyperDown  ; auto-repeat before the reinstall took effect
        return
    ; The reinstalled hook won't see this press, only its release, so start Hyper here
    HyperTime := A_TickCount
    HyperDown := true
    ; Deferred so this callback returns quickly and doesn't drop raw input
    SetTimer(RecoverHook, -1)
}

RecoverHook() {
    InstallKeybdHook(true, true)
    ShowOSD("Hyper key hook reinstalled", "⌨️")
    ; The press went through as a real CapsLock and toggled capitals; undo that
    SetCapsLockState "AlwaysOff"
}

RegisterRawInputWatch()

; Normalize to *.exe for process matching/launching
NormalizeExe(name) {
    SplitPath name, &exe
    return InStr(exe, ".exe") ? exe : exe ".exe"
}

; Check if window is a real app window (visible, has title, not IME)
IsRealWindow(hwnd) {
    title := WinGetTitle("ahk_id " hwnd)
    if (title = "" || InStr(title, "Default IME") || InStr(title, "MSCTFIME"))
        return false
    return WinGetStyle("ahk_id " hwnd) & 0x10000000  ; WS_VISIBLE
}

; Expand environment variables in a string (e.g. %LOCALAPPDATA%)
ExpandEnvVars(str) {
    while RegExMatch(str, "%([^%]+)%", &match)
        str := StrReplace(str, match[0], EnvGet(match[1]))
    return str
}

; Get true visual bounds of window (excluding invisible DWM drop shadows)
GetWindowVisualRect(hwnd) {
    try {
        if (WinGetMinMax("ahk_id " hwnd) = 1) {
            WinGetPos(&wx, &wy, &ww, &wh, hwnd)
            midX := wx + ww // 2
            midY := wy + wh // 2
            Loop MonitorGetCount() {
                MonitorGetWorkArea(A_Index, &mLeft, &mTop, &mRight, &mBottom)
                if (midX >= mLeft && midX <= mRight && midY >= mTop && midY <= mBottom)
                    return { left: mLeft, top: mTop, right: mRight, bottom: mBottom }
            }
        }

        rect := Buffer(16, 0)
        ; DWMWA_EXTENDED_FRAME_BOUNDS = 9
        if (DllCall("dwmapi\DwmGetWindowAttribute", "Ptr", hwnd, "UInt", 9, "Ptr", rect, "UInt", 16) = 0) {
            return {
                left: NumGet(rect, 0, "Int"),
                top: NumGet(rect, 4, "Int"),
                right: NumGet(rect, 8, "Int"),
                bottom: NumGet(rect, 12, "Int")
            }
        }
        WinGetPos(&x, &y, &w, &h, hwnd)
        return { left: x, top: y, right: x + w, bottom: y + h }
    }
    return { left: 0, top: 0, right: 0, bottom: 0 }
}

; Check if cursor is currently within the visual bounds of the window
IsCursorInsideWindow(hwnd) {
    try {
        if (WinGetMinMax("ahk_id " hwnd) = -1)
            return false

        pt := Buffer(8, 0)
        DllCall("GetCursorPos", "Ptr", pt)
        curX := NumGet(pt, 0, "Int")
        curY := NumGet(pt, 4, "Int")

        vRect := GetWindowVisualRect(hwnd)
        return (curX >= vRect.left && curX <= vRect.right && curY >= vRect.top && curY <= vRect.bottom)
    }
    return false
}

; Move mouse cursor to the middle of the specified window
MoveCursorToWindowCenter(hwnd) {
    try {
        if (WinGetMinMax("ahk_id " hwnd) = -1)
            return

        Loop 10 {
            vRect := GetWindowVisualRect(hwnd)
            if (vRect.right > vRect.left && vRect.bottom > vRect.top)
                break
            Sleep 20
        }

        if (vRect.right <= vRect.left || vRect.bottom <= vRect.top)
            return

        midX := (vRect.left + vRect.right) // 2
        midY := (vRect.top + vRect.bottom) // 2

        DllCall("SetCursorPos", "Int", midX, "Int", midY)
        CoordMode("Mouse", "Screen")
        MouseMove(midX, midY, 0)
    }
}

; Navigate to target window: focus it and move cursor to middle.
; If target is already the focused window and cursor is already inside it, do nothing.
NavigateToWindow(target) {
    activeHwnd := WinActive("A")
    alreadyFocused := (activeHwnd && (activeHwnd = target))

    if (!alreadyFocused) {
        if (WinGetMinMax("ahk_id " target) = -1)
            WinRestore("ahk_id " target)
        WinActivate("ahk_id " target)
        WinWaitActive("ahk_id " target, , 0.5)
    }

    cursorInside := IsCursorInsideWindow(target)
    if !(alreadyFocused && cursorInside)
        MoveCursorToWindowCenter(target)
}

; Get the target app's real windows on the current VD in Z-order,
; and report whether any exist on another VD
FindAppWindows(exeSet, &existsOnOtherVD := false) {
    windows := []
    existsOnOtherVD := false
    hasExplorer := exeSet.Has("explorer.exe")

    DetectHiddenWindows true
    for hwnd in WinGetList() {
        try {
            winExe := StrLower(WinGetProcessName("ahk_id " hwnd))
            isMatch := exeSet.Has(winExe) || (hasExplorer && WinGetClass("ahk_id " hwnd) = "CabinetWClass")

            if (isMatch) {
                if (!IsWindowOnCurrentDesktop(hwnd))
                    existsOnOtherVD := true
                else if (IsRealWindow(hwnd))
                    windows.Push(hwnd)
            }
        }
    }
    DetectHiddenWindows false
    return windows
}

; Function to launch or cycle through app windows.
; newWindowOnOtherDesktop: if the app only has windows on other VDs, launch it again
; to open a new window on the current VD (e.g. Chrome) instead of showing a tooltip.
; Only use for apps that open a new window when launched while already running.
LaunchOrCycle(apps, newWindowOnOtherDesktop := false) {
    apps := (Type(apps) = "String") ? [apps] : apps

    ; Build a set of target exe names (with special cases)
    exeSet := Map()
    for app in apps {
        exe := StrLower(NormalizeExe(app))
        exeSet[(exe = "wt.exe") ? "windowsterminal.exe" : exe] := true
    }

    allWindows := FindAppWindows(exeSet, &existsOnOtherVD)

    ; No windows on current VD
    if (allWindows.Length = 0) {
        if (existsOnOtherVD && !newWindowOnOtherDesktop) {
            CoordMode("ToolTip", "Screen")
            MonitorGetWorkArea(MonitorGetPrimary(), &left, &top, &right, &bottom)
            ToolTip("App is on another desktop", left + (right - left) // 2 - 113, top + (bottom - top) // 2 + 22)
            SetTimer(() => ToolTip(), -1000)
        } else {
            try {
                Run(ExpandEnvVars(apps[1]))
                ; Wait for a window to appear on the current VD and focus it.
                ; Only windows on the current VD count, otherwise an existing window
                ; on another VD would match and activating it would switch desktops.
                deadline := A_TickCount + 3000
                while (A_TickCount < deadline) {
                    if ((windows := FindAppWindows(exeSet)).Length) {
                        hwnd := windows[1]
                        WinActivate("ahk_id " hwnd)
                        WinWaitActive("ahk_id " hwnd, , 1)
                        MoveCursorToWindowCenter(hwnd)
                        break
                    }
                    Sleep 50
                }
            }
        }
        return
    }

    ; Check if active window is one of our target apps
    activeHwnd := WinActive("A")
    activeIsTarget := false
    for hwnd in allWindows {
        if (hwnd = activeHwnd) {
            activeIsTarget := true
            break
        }
    }

    ; If active window is a target app, cycle to next; otherwise activate the most recent one
    if (activeIsTarget)
        target := allWindows[allWindows.Length]  ; Bottom of Z-order (least recent)
    else
        target := allWindows[1]  ; Top of Z-order (most recent)

    NavigateToWindow(target)
}

; ============================================================================
; Hotkey Definitions
; ============================================================================

; Disable ctrl + alt + shift + win launching office
; We need check every order of the last key, because these are all modifier keys
+!^LWin::
#^!Shift::
#^+Alt::
#!+Ctrl:: {
    Send "{Blind}{vkE8}" ; do nothing
    Return
}

; Disable all microsoft app shortcuts
^#!+::     ; Office
^#!+W::    ; Word
;^#!+T::    ; Teams
^#!+Y::    ; Yammer
^#!+O::    ; Outlook
^#!+P::    ; PowerPoint
^#!+L::    ; LinkedIn
^#!+X::    ; Excel
^#!+N::    ; OneNote
^#!+D::    ; OneDrive
{
    Return
}

ConfigFile := A_ScriptDir "\config.ini"

ReadAppConfig(key) {
    global ConfigFile
    return IniRead(ConfigFile, "Apps", key)
}

ReadAppList(key) {
    raw := ReadAppConfig(key)
    list := []
    for item in StrSplit(raw, ",") {
        trimmed := Trim(item)
        if (trimmed != "")
            list.Push(trimmed)
    }
    return list
}

VSCodePath := EnvGet("LOCALAPPDATA") "\Programs\Microsoft VS Code\Code.exe"
VisualStudioProcessName := "devenv"
terminalApps := ReadAppList("Terminal")

#HotIf HyperDown

; Hyper Key combinations
*1:: LaunchOrCycle("1Password")
*2:: LaunchOrCycle(["Chrome", "MSEdge"], true)
*3:: LaunchOrCycle([VSCodePath, VisualStudioProcessName, "Blender"], true)
*4:: LaunchOrCycle(terminalApps, true)
*5:: LaunchOrCycle(EnvGet("LOCALAPPDATA") "\Programs\Obsidian\Obsidian.exe")
; For discord the path does not match the app name,
; we need to provide both the path to "Update.exe" and "Discord"
*t:: LaunchOrCycle([EnvGet("LOCALAPPDATA") "\Discord\Update.exe --processStart Discord.exe", "Discord"])
*e:: LaunchOrCycle("explorer.exe", true)
*m:: LaunchOrCycle("Thunderbird")
*v:: LaunchOrCycle("vmware.exe")
*q:: WinClose("A")
*a:: AppleMusicMode()

; Window Management, Hyper + h/j/k/l maps to Win + arrow keys
MoveZone(dir) {
    try {
        hwnd := WinGetID("A")
        vRect := GetWindowVisualRect(hwnd)

        midX := (vRect.left + vRect.right) // 2
        midY := (vRect.top + vRect.bottom) // 2
        foundMonitor := false
        Loop MonitorGetCount() {
            MonitorGetWorkArea(A_Index, &mLeft, &mTop, &mRight, &mBottom)
            if (midX >= mLeft && midX <= mRight && midY >= mTop && midY <= mBottom) {
                foundMonitor := true
                break
            }
        }

        ; Only block cycling if the window is visibly within a known monitor
        ; If it is off-screen, allow the shortcut through so it can snap back
        if foundMonitor {
            if (dir = "Right" && vRect.right >= mRight)
                return
            if (dir = "Left" && vRect.left <= mLeft)
                return
        }

        if !GetKeyState("LWin")
            Send "{Blind}{LWin Down}"
        Send "{Blind}{" dir "}"
    }
}

MoveDownOrMinimize() {
    global LastMinimizedHwnd
    ; Only allow one minimize per Hyper key press
    if (LastMinimizedHwnd != 0)
        return

    try {
        if !WinExist("A") || !IsRealWindow(WinGetID("A"))
            return
        hwnd := WinGetID("A")

        ; If window is currently maximized, restore it back to its normal zone
        if (WinGetMinMax("ahk_id " hwnd) = 1) {
            WinRestore("ahk_id " hwnd)
            return
        }

        vRect := GetWindowVisualRect(hwnd)
        midX := (vRect.left + vRect.right) // 2
        midY := (vRect.top + vRect.bottom) // 2
        foundMonitor := false
        Loop MonitorGetCount() {
            MonitorGetWorkArea(A_Index, &mLeft, &mTop, &mRight, &mBottom)
            if (midX >= mLeft && midX <= mRight && midY >= mTop && midY <= mBottom) {
                foundMonitor := true
                break
            }
        }

        ; In multi-row layouts: if window is in an upper row, move it DOWN
        if (foundMonitor && vRect.bottom < mBottom) {
            if !GetKeyState("LWin")
                Send "{Blind}{LWin Down}"
            Send "{Blind}{Down}"
            return
        }

        ; Otherwise, window is at bottom of the monitor (or single-row layout): MINIMIZE
        if GetKeyState("LWin")
            Send "{Blind}{LWin Up}"
        LastMinimizedHwnd := hwnd
        WinMinimize("ahk_id " hwnd)
    }
}

MoveUpOrUnminimize() {
    global LastMinimizedHwnd
    ; Unminimizing only works during the same Hyper hold where a window was minimized
    if (LastMinimizedHwnd != 0) {
        if WinExist("ahk_id " LastMinimizedHwnd) && (WinGetMinMax("ahk_id " LastMinimizedHwnd) = -1) {
            WinRestore("ahk_id " LastMinimizedHwnd)
            WinActivate("ahk_id " LastMinimizedHwnd)
            if GetKeyState("LWin")
                Send "{Blind}{LWin Up}"
            LastMinimizedHwnd := 0
            return
        }
        LastMinimizedHwnd := 0
    }

    try {
        if !WinExist("A") || !IsRealWindow(WinGetID("A"))
            return
        hwnd := WinGetID("A")
        vRect := GetWindowVisualRect(hwnd)
        midX := (vRect.left + vRect.right) // 2
        midY := (vRect.top + vRect.bottom) // 2
        foundMonitor := false
        Loop MonitorGetCount() {
            MonitorGetWorkArea(A_Index, &mLeft, &mTop, &mRight, &mBottom)
            if (midX >= mLeft && midX <= mRight && midY >= mTop && midY <= mBottom) {
                foundMonitor := true
                break
            }
        }

        ; In multi-row layouts: if window is in a lower row, move it UP
        if (foundMonitor && vRect.top > mTop) {
            if !GetKeyState("LWin")
                Send "{Blind}{LWin Down}"
            Send "{Blind}{Up}"
            return
        }

        ; If at the top row and not maximized, maximize
        if (WinGetMinMax("ahk_id " hwnd) = 0)
            WinMaximize("ahk_id " hwnd)
    }
}

*h:: MoveZone("Left")
*j:: MoveDownOrMinimize()
*k:: MoveUpOrUnminimize()
*l:: MoveZone("Right")

#HotIf

#Include apple-music.ahk