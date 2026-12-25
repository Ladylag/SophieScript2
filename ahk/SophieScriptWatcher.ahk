#Requires AutoHotkey v2.0
#SingleInstance Force
; SophieScript2 pixel watcher
; The addon paints the index (1-based) of the active trigger in the red channel
; of the 4x4 pixel at the very top-left of the screen (0 = no trigger).
; This script reads that pixel while WoW is the active window and presses the
; matching key. The key list MUST match SS.Bridge.Keys in Bridge.lua.

CoordMode "Pixel", "Screen"
SendMode "Event"
SetKeyDelay 10, 30

global Keys := [
	"F1", "F2", "F3", "F4", "F5", "F6", "F7", "F8", "F9", "F10", "F11", "F12",
	"SHIFT-F1", "SHIFT-F2", "SHIFT-F3", "SHIFT-F4", "SHIFT-F5", "SHIFT-F6",
	"SHIFT-F7", "SHIFT-F8", "SHIFT-F9", "SHIFT-F10", "SHIFT-F11", "SHIFT-F12",
]
global Paused := false
global LastIdx := 0
global PixelX := 2
global PixelY := 2

^!p::TogglePause()
^!q::ExitWatcher()

TogglePause() {
	global Paused := !Paused
	ShowTip(Paused ? "SophieScript: PAUSED" : "SophieScript: active")
}

ExitWatcher() {
	ExitApp
}

ShowTip(text) {
	ToolTip(text, 20, 40)
	SetTimer(() => ToolTip(), -1500)
}

Watch() {
	global Keys, Paused, LastIdx, PixelX, PixelY
	if Paused
		return
	if !WinActive("ahk_exe Wow.exe")
		return
	try
		color := PixelGetColor(PixelX, PixelY, "RGB")
	catch
		return
	r := (color >> 16) & 0xFF
	if (r < 1 || r > Keys.Length)
		return
	if (r != LastIdx) {
		LastIdx := r
		; ShowTip("trigger " r " -> " Keys[r])   ; uncomment to debug
	}
	key := Keys[r]
	if InStr(key, "SHIFT-")
		SendEvent "{Blind}+{" SubStr(key, 7) "}"
	else
		SendEvent "{Blind}{" key "}"
}

SetTimer(Watch, 50)
ShowTip("SophieScript watcher started (Ctrl+Alt+P pause)")
