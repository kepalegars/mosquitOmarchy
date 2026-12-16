-- >>> reaper-setup >>>
-- Injected by reaper-apply-block between these markers; the copy in
-- ~/.config/hypr/hyprland.lua is overwritten, so edit this file.
--
-- REAPER reuses the "REAPER" class for its main window and every dialog, so
-- the main window is told apart by its title. No `center`: Wine computes a
-- VST3 editor's click offsets from its window position (yabridge#409), so
-- plugin windows must stay where REAPER puts them.
o.window({ class = "^REAPER$" }, { tag = "-default-opacity", float = true, opaque = true, no_blur = true })
o.window({ class = "^REAPER$", title = ".*REAPER v[0-9].*" }, { float = false, tile = true })
-- Bare Win32 message boxes map at (0,0); match only their titles so a plugin
-- editor's own name or the main window title can never match.
o.window({ class = "^REAPER$", title = "^REAPER (Query|Error|Warning|Info|Message|MsgBox|Confirm)$" }, { float = true, no_initial_focus = true, size = { 440, 200 }, move = { "cursor_x-(window_w*0.5)", "cursor_y-(window_h*0.5)" } })
-- No UI-scale keybinding: REAPER reads ui_scale once at startup and writes it
-- back on exit, so ~/.local/bin/reaper-launch runs reaper-ui-scale before exec.
-- <<< reaper-setup <<<
