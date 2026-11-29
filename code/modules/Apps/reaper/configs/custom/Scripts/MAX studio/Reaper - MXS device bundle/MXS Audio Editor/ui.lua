-- The look shared with the MXS Chain, Browser and Piano Roll -- the Rack's font and
-- text setting, colors from the REAPER theme -- plus the mouse, buttons, the status
-- line and the cursor. The drawing helpers are the Browser's.
local r = reaper
local prefs = require("prefs")

local floor, min, max, abs = math.floor, math.min, math.max, math.abs

local ui = {
  S = 1,            -- scale (HiDPI)
  D = {},           -- metrics
  C = {},           -- colors
  M = { x = 0, y = 0, lb = false, rb = false, mb = false, last_click = 0, lcx = 0, lcy = 0, wheel = 0, hwheel = 0 },
  active = nil,     -- the control or gesture the mouse is busy with, until the button is let go
  status = nil,     -- the status line: what the mouse is over
  cursor = nil,     -- the cursor wanted this frame
}
local C, D, M = ui.C, ui.D, ui.M
-- the look shared with the Rack, the Browser and the Piano Roll (MXS UI.lua, beside this folder)
local U = dofile(debug.getinfo(1, "S").source:match("^@?(.*[/\\])[^/\\]+[/\\][^/\\]*$") .. "MXS UI.lua")
-- (an older MXS package copied over this one brings an older MXS UI.lua: said plainly, not as a nil call later)
if (U.API or 1) < 4 then
  error("MXS Audio Editor needs a newer MXS UI.lua than the one beside it: an older MXS package was installed over it. "
    .. "Install the newest MXS package again.", 0)
end

-- (the last complete frame, put back behind REAPER's native dialogs)
ui.capture_frame, ui.modal_inputs = U.Modal.capture, U.Modal.inputs
ui.Still = U.Still
ui.paint_only = U.paint_only
ui.play_pos = U.play_pos
-- (REAPER's UI thread shared with the arrange view and the other MXS scripts: MXS UI.lua)
ui.quiet_tick, ui.frame_turn, ui.frame_done, ui.frame_idle = U.quiet_tick, U.frame_turn, U.frame_done, U.frame_idle
-- (what an error left held of REAPER's UI lock and undo blocks, given back: MXS UI.lua)
ui.release_held = U.release
-- (waveform columns drawn smooth: MXS UI.lua)
ui.wave_band, ui.wave_mid = U.wave_band, U.wave_mid
ui.menu_icon = U.menu_icon

function ui.px(v) return floor(v * ui.S + 0.5) end
local px = ui.px

local FONT = U.font(prefs.SECTION)      -- (the fc-list result kept)

function ui.update_metrics()
  D.row = px(19)
  D.bar = px(28)       -- the top bar
  D.ruler = px(22)
  D.head = px(19)      -- an event's header strip
  D.edge = px(5)       -- grab width of an event's edge
  D.pad = px(6)
  gfx.setfont(1, FONT, px(13))
  gfx.setfont(2, FONT, px(11))
  gfx.setfont(3, FONT, px(13), string.byte("b"))
end

---------------------------------------------------------------------------
-- Colors: the Browser's theme reading
---------------------------------------------------------------------------

local theme_rgb, mix, lum, shade, themed = U.theme_rgb, U.mix, U.lum, U.shade, U.themed
ui.mix = mix

function ui.load_theme()
  local bg, text, sign = U.palette(C)
  -- the editor's own
  C.lane = shade(bg, -0.12 * sign)
  C.event = C.panel
  C.wave = mix(text, C.panel, 0.25)
  C.grid = mix(C.lane, text, 0.08)
  C.grid_bar = mix(C.lane, text, 0.18)
  C.grid_event = mix(C.event, text, 0.07)       -- over an event's body
  C.grid_event_bar = mix(C.event, text, 0.15)
  C.edge_dark = shade(C.lane, -0.55)            -- an event's edges
  C.edge_light = mix(text, C.event, 0.55)
  C.razor = mix(text, { 1, 1, 1 }, 0.5)          -- razor edit areas, light as REAPER's
  C.xf_out = { 1.0, 0.62, 0.3 }                  -- a crossfade's two sides: the earlier event's (warm)
  C.xf_in = { 0.4, 0.7, 1.0 }                    -- and the later one's (cool)
  C.marker = { 1.0, 0.86, 0.2 }                  -- beat markers: yellow, as the Piano Roll's markers
  C.onset = mix({ 0.3, 0.6, 1 }, text, 0.15)    -- onsets: blue
  C.onset_handle = mix(text, C.panel, 0.1)
  C.play = theme_rgb("playcursor_color", { 0.3, 0.8, 0.3 })
  C.edit = theme_rgb("col_cursor", { 0.9, 0.2, 0.2 })
  -- (draw() paints the background itself: a frame not drawn, or one that only moves the play cursor, keeps the
  -- last picture)
  gfx.clear = -1
end

---------------------------------------------------------------------------
-- Drawing
---------------------------------------------------------------------------

ui.col, ui.rect, ui.inrect, ui.rrect, ui.text = U.col, U.rect, U.inrect, U.rrect, U.text
local col = ui.col

---------------------------------------------------------------------------
-- Mouse
---------------------------------------------------------------------------

-- (U.read_mouse: the click clock)
function ui.update_mouse() U.read_mouse(M, gfx.mouse_cap) end

-- a button; returns true when clicked (pressed and released over it). seg: { first, last } -- a segment
-- of a button group, rounded only on the group's ends (U.seg_fill)
function ui.button(id, x, y, w, h, label, on, tip, seg)
  local hover = ui.inrect(M.x, M.y, x, y, w, h) and (not ui.active or ui.active.id == id)
  if hover and M.lpress and not ui.active then ui.active = { id = id } end
  local fill = on and C.accent or (hover and C.button_hover or C.button)
  if seg then
    U.seg_fill(x, y, w, h, px(3), seg[1], seg[2], fill)
  else
    ui.rrect(x, y, w, h, px(3), fill)
  end
  ui.text(label, x, y, w, h, on and C.accent_text or C.text, 5, 2)
  if hover and tip then ui.status = tip end
  return hover and M.lrel and ui.active ~= nil and ui.active.id == id
end

-- A value field. Drag up / down to change it (Shift / Ctrl: fine; the cursor hides and stays
-- put, as on the Rack's knobs), double-click to reset it,
-- right-click to type it. It says what happened, and the caller does it:
--   "drag", amount   -- the drag so far, in value units (from where it started)
--   "done"           -- a drag that changed something ended
--   "reset" / "type"
function ui.field(id, x, y, w, h, label, shown, step, tip, speed)
  local hover = ui.inrect(M.x, M.y, x, y, w, h) and (not ui.active or ui.active.id == id)
  local busy = ui.active and ui.active.id == id
  ui.rrect(x, y, w, h, px(3), (hover or busy) and C.button_hover or C.button)
  -- (the value as wide as it needs, the label the rest: a narrow field keeps both)
  gfx.setfont(2)
  local vw = min(w - px(12), gfx.measurestr(shown) + 1)
  ui.text(label, x + px(6), y, max(0, w - vw - px(16)), h, C.faint, 4, 2)
  ui.text(shown, x + w - px(6) - vw, y, vw, h, C.text, 6, 2)
  -- (the arrow over it: the field itself says it is one; while dragged, the cursor is hidden)
  if hover then
    ui.status = tip or (label .. ": drag up / down (Shift / Ctrl: fine) - double-click: reset - right-click: type")
  end
  if hover and M.rpress and not ui.active then return "type" end
  if hover and M.lpress and not ui.active then
    if M.dbl then return "reset" end
    ui.active = { id = id, y0 = M.y, amount = 0, moved = false }
    return
  end
  if busy then
    local gesture = ui.active
    if M.lb then
      local dy = ui.capture_delta()
      if dy ~= 0 then
        gesture.amount = gesture.amount - dy * step * (speed and speed() or ui.drag_speed())
        gesture.moved = true
        return "drag", gesture.amount
      end
    end
    if M.lrel and gesture.moved then return "done" end
  end
end

-- a toggle with its label; returns true when clicked
function ui.toggle(id, x, y, w, h, label, on, tip)
  local hover = ui.inrect(M.x, M.y, x, y, w, h) and (not ui.active or ui.active.id == id)
  if hover and M.lpress and not ui.active then ui.active = { id = id } end
  local b = h - px(8)
  ui.rrect(x + px(6), y + px(4), b, b, px(2), on and C.accent or C.field)
  ui.text(label, x + px(6) + b + px(6), y, w - b - px(12), h, on and C.text or C.faint, 4, 2)
  if hover and tip then ui.status = tip end
  return hover and M.lrel and ui.active ~= nil and ui.active.id == id
end

-- a menu at x, y (default: the mouse): entries { label, fn }; "" is a separator, ">Name"
-- opens a submenu and a label starting "<" is its last entry; "!" first marks an entry
-- checked. Runs the picked entry's fn.
-- It opens from ui.open_menu() a frame later, once no button is held: opened on the frame
-- of a click, the click's release can reach the menu and close it at once (seen on Linux).
local queued = nil
function ui.menu(entries, x, y)
  queued = { entries = entries, x = x or M.x, y = y or M.y, frames = 1 }
end
-- a raw gfx.showmenu string at the mouse, later as ui.menu; `fn(i)` gets the pick (0: none). `at`, a
-- dropdown's box { x, y, w, h }: the menu opens from it instead
function ui.showmenu(str, fn, at)
  queued = { str = str, fn = fn, x = M.x, y = M.y, frames = 1, at = at }
end
-- (a menu is waiting to open: the loop keeps ticking in full until it has)
function ui.menu_waiting() return queued ~= nil end
function ui.open_menu()
  local menu = queued
  if not menu then return end
  if menu.frames > 0 or M.lb or M.rb or M.mb then
    menu.frames = menu.frames - 1
    return
  end
  queued = nil
  gfx.x, gfx.y = menu.x, menu.y
  -- (a dropdown's menu opens from the dropdown)
  if menu.at and menu.str then U.menu_place(menu.str, menu.at) end
  ui.menu_shown_at = { gfx.x, gfx.y }   -- (for the tests)
  if menu.str then
    menu.fn(gfx.showmenu(menu.str))
    return
  end
  local labels, fns = {}, {}
  for _, entry in ipairs(menu.entries) do
    labels[#labels + 1] = entry[1]
    -- (gfx.showmenu counts neither separators nor submenu headers)
    if entry[1] ~= "" and entry[1]:sub(1, 1) ~= ">" then fns[#fns + 1] = entry[2] or false end
  end
  local pick = gfx.showmenu(table.concat(labels, "|"))
  if fns[pick] then fns[pick]() end
end

-- the modifier that takes a drag off the grid: Alt with lively editing (the Piano Roll's),
-- Shift without it (the editor's first way, kept as it was); and its name, for hints
function ui.free()
  if prefs.lively then return M.alt end
  return M.shift
end
function ui.hint(hint)
  if prefs.lively then return hint end
  hint = hint:gsub("Alt: off the grid", "Shift: off the grid"):gsub("Alt: off it", "Shift: off it")
  return (hint:gsub("Ctrl%+Alt%+drag anywhere", "Alt+drag anywhere"))
end

---------------------------------------------------------------------------
-- Value drags as the Rack's knobs: the cursor is hidden and held where the drag began (it
-- comes back there when let go); Shift: a fifth of the speed, Ctrl: a tenth. A warp the window
-- system refuses (XWayland can) is tried again the next frame (U.hold_delta).
---------------------------------------------------------------------------

local HAS_JS_CURSOR = r.APIExists("JS_Mouse_SetCursor") and r.APIExists("JS_Mouse_LoadCursorFromFile")
local HAS_WARP = r.APIExists("JS_Mouse_SetPosition")
local capture = nil
ui.no_capture = false      -- (tests drive the mouse themselves)

-- the Rack's blank cursor file (made here if the Rack hasn't yet)
local blank
local function blank_cursor()
  if blank == nil then blank = HAS_JS_CURSOR and U.cursor("fx_device_rack_blank.cur", {}, 0, 0) or false end
  return blank
end

-- the speed of a value drag now: Shift a fifth, Ctrl a tenth
function ui.drag_speed() return M.ctrl and 0.1 or (M.shift and 0.2 or 1) end

-- a value drag's movement this frame in pixels (dy: down is positive), the cursor hidden and
-- held from the first movement on
function ui.capture_delta()
  if ui.no_capture or not HAS_JS_CURSOR then return M.dy, M.dx end
  local mx, my = r.GetMousePosition()
  if not capture then
    capture = { ax = mx, ay = my, warp = HAS_WARP }
    return 0, 0
  end
  local cap = capture
  if not cap.hidden then
    if mx == cap.ax and my == cap.ay then return 0, 0 end
    local cur = blank_cursor()
    if cur then
      r.JS_Mouse_SetCursor(cur)
      cap.hidden = true
    end
  end
  local dx, dy = U.hold_delta(cap, cap.warp)
  if cap.hidden then r.JS_Mouse_SetCursor(blank) end
  return dy, dx
end

-- the drag ended: the cursor back where it began, and shown
function ui.capture_end(restore_position)
  local c = capture
  if not c then return end
  capture = nil
  if restore_position ~= false and c.warp and c.hidden then r.JS_Mouse_SetPosition(c.ax, c.ay) end
  if c.hidden then r.JS_Mouse_SetCursor(r.JS_Mouse_LoadCursor(32512)) end
end
-- the drag ended away from where it began (a slow drag moved a handle): the cursor shown at client x, y
function ui.capture_end_at(x, y)
  local c = capture
  if not c then return end
  ui.capture_end(false)
  if c.warp and c.hidden then r.JS_Mouse_SetPosition(gfx.clienttoscreen(floor(x + 0.5), floor(y + 0.5))) end
end
-- Focus loss is not a normal mouse-up: never warp the pointer back into a
-- window the user has already left.
function ui.capture_abort() ui.capture_end(false) end
function ui.capturing() return capture ~= nil and capture.hidden end

---------------------------------------------------------------------------
-- Cursor: wanted fresh every frame, so it can never stay stuck
---------------------------------------------------------------------------

local CURSORS = { arrow = 32512, size_we = 32644, size_ns = 32645, move = 32646, hand = 32649 }

-- Our own cursors (REAPER on Linux shows a plain arrow for the standard hand cursors), drawn
-- as the MXS Piano Roll draws its: 16x16, X outline, o fill, . clear; written once as a .cur
-- and set through js_ReaScriptAPI. Without it, the nearest standard cursor.
local BITMAPS = {
  open = { hot = { 8, 8 }, rows = {               -- something to grab: an open hand
    "......XX........", "...XXXooXXX.....", "..XooXooXooX....", "..XooXooXooXXX..", "..XooXooXooXooX.",
    "..XooXooXooXooX.", "XXXooooooooXooX.", "XooXoooooooooooX", "XoooXooooooooooX", ".XoooooooooooooX",
    "..XoooooooooooX.", "..XooooooooooX..", "...XoooooooooX..", "....XoooooooX...", "....XoooooooX...", "....XXXXXXXXX..." } },
  grab = { hot = { 9, 9 }, rows = {               -- holding it: the Piano Roll's grab hand
    "................", "................", "................", ".....XX.XX.XX...", "....XooXooXooXX.", "....XooooooooXoX",
    ".....XoooooooooX", "....XXoooooooooX", "...XoXoooooooooX", "...XooooooooooX.", "....XoooooooooX.", ".....XooooooooX.",
    "......XooooooX..", ".......XooooooX.", ".......XooooooX.", ".......XXXXXXXX." } },
  point = { hot = { 5, 0 }, rows = {              -- something to click: a pointing hand
    ".....XX.........", "....XooX........", "....XooX........", "....XooX........", "....XooXXX......",
    "....XooXooXXX...", "....XooXooXooXX.", ".XX.XooXooXooXoX", "XooXXooooooooXoX", "XoooXoooooooooX.",
    ".XoooooooooooooX", "..XooooooooooooX", "...XoooooooooooX", "....XooooooooooX", ".....XooooooooX.", ".....XXXXXXXXXX." } },
}
local files = {}
local function cursor_file(name)
  if files[name] == nil then
    local bm = BITMAPS[name]
    files[name] = HAS_JS_CURSOR and U.cursor("fx_audio_editor_" .. name .. ".cur", bm.rows, bm.hot[1], bm.hot[2]) or false
  end
  return files[name]
end
local FALLBACK = { open = 32646, grab = 32646, point = 32649, edge_l = 32644, edge_r = 32644, stretch_l = 32644,
  stretch_r = 32644, time = 32513, razor = 32513, fade = 32644, xfade = 32644, curve = 32645, updown = 32645,
  slide = 32644, marker = 32644, pen = 32512, eraser = 32512, marquee = 32512, fade_in = 32644, fade_out = 32644,
  xfade_len = 32644 }

-- The cursors REAPER shows for the same things, by REAPER's own names: the user's version
-- in REAPER's Cursors folder first (as REAPER itself prefers it), then REAPER's built-in
-- one, then our drawings / the standard cursors. (Only REAPER's names: other files in that
-- folder are not REAPER's, and may be any size.)
local NAMED = {
  open = { "hand" }, grab = { "arrange_move", "hand" }, point = { "HeDa_pointinghand", "hand" },
  edge_l = { "arrange_leftresize", "border_left" }, edge_r = { "arrange_rightresize", "border_right" },
  stretch_l = { "arrange_leftstretch" }, stretch_r = { "arrange_rightstretch" },
  time = { "time_item_sel", "ibeam" }, razor = { "razor" },
  fade_in = { "arrange_fadein", "curve_fadein" }, fade_out = { "arrange_fadeout", "curve_fadeout" },
  fade = { "adjustfade2" }, xfade = { "xfade_move" }, xfade_len = { "fade_width" },
  curve = { "curve_fadeinout_l_r" }, updown = { "sm_up_down", "vertical_drag" },
  slide = { "arrowslip" }, marker = { "sm_left_right" }, pen = { "env_pencil" },
  eraser = { "eraser" }, marquee = { "arrange_marquee", "marquee_sel" },
}
local named_cache = {}
local function named_file(kind)
  if named_cache[kind] ~= nil then return named_cache[kind] end
  named_cache[kind] = false
  if not (NAMED[kind] and HAS_JS_CURSOR) then return false end
  local dirs = { r.GetResourcePath() .. "/Cursors/", r.GetExePath() .. "/Resources/" }
  for _, name in ipairs(NAMED[kind]) do
    for _, dir in ipairs(dirs) do
      local path = dir .. name .. ".cur"
      local file = io.open(path, "rb")
      if file then
        file:close()
        local h = r.JS_Mouse_LoadCursorFromFile(path)
        if h then
          named_cache[kind] = h
          return h
        end
      end
    end
  end
  return false
end

ui.TITLE = nil          -- the window's title (main sets it), to find the window for our cursors
local own = { hwnd = nil, held = false, t = 0 }
function ui.want_cursor(kind) ui.cursor = kind end
-- our window (found again every second: docking makes a new one)
local function own_window()
  if not r.APIExists("JS_Window_Find") then return nil end
  local now = r.time_precise()
  if not own.hwnd or now - own.t > 1 then
    local h = r.JS_Window_Find(ui.TITLE or "", true)
    own.t = now
    if h ~= own.hwnd then
      if own.held and own.hwnd and (not r.APIExists("JS_Window_IsWindow") or r.JS_Window_IsWindow(own.hwnd)) then
        r.JS_WindowMessage_Release(own.hwnd, "WM_SETCURSOR")
      end
      own.held, own.hwnd = false, h
    end
  end
  return own.hwnd
end

-- is the mouse over our window (not another one in front of it, such as REAPER's crossfade
-- editor)? our cursors are set for the whole screen, so only then
local function mouse_over_us()
  local hwnd = own_window()
  if not U.reaper_focused() then return false end
  if not (hwnd and r.APIExists("JS_Window_FromPoint")) then return true end
  local w = r.JS_Window_FromPoint(r.GetMousePosition())
  if not w then return false end
  return w == hwnd or (r.APIExists("JS_Window_IsChild") and r.JS_Window_IsChild(hwnd, w))
end

function ui.apply_cursor()
  if ui.focused == false then
    ui.cursor = nil
    ui.release_cursor()
    return
  end
  if ui.capturing() then
    ui.cursor = nil
    return
  end
  local k = ui.cursor or "arrow"
  ui.cursor = nil
  if not mouse_over_us() then
    -- another window is under the mouse: its cursor is its own
    if own.held and own.hwnd then r.JS_WindowMessage_Release(own.hwnd, "WM_SETCURSOR") end
    if own.custom and r.APIExists("JS_Mouse_LoadCursor") then
      r.JS_Mouse_SetCursor(r.JS_Mouse_LoadCursor(32512))
    end
    own.held, own.custom = false, false
    return
  end
  local custom = named_file(k) or (BITMAPS[k] and cursor_file(k))
  local hwnd = own_window()
  if custom and hwnd then
    -- its WM_SETCURSOR held so REAPER doesn't put the arrow back
    if not own.held then
      r.JS_WindowMessage_Intercept(hwnd, "WM_SETCURSOR", false)
      own.held = true
    end
    r.JS_Mouse_SetCursor(custom)
    own.custom = true
    return
  end
  if own.held then
    if own.hwnd then r.JS_WindowMessage_Release(own.hwnd, "WM_SETCURSOR") end
    own.held = false
  end
  local id = CURSORS[k] or FALLBACK[k] or 32512
  gfx.setcursor(id)
  if own.custom and r.APIExists("JS_Mouse_LoadCursor") then r.JS_Mouse_SetCursor(r.JS_Mouse_LoadCursor(id)) end
  own.custom = false
end
-- (the script ends: REAPER's own cursor handling back)
function ui.release_cursor()
  if own.held and own.hwnd and (not r.APIExists("JS_Window_IsWindow") or r.JS_Window_IsWindow(own.hwnd)) then
    r.JS_WindowMessage_Release(own.hwnd, "WM_SETCURSOR")
  end
  if own.custom and r.APIExists("JS_Mouse_LoadCursor") then
    r.JS_Mouse_SetCursor(r.JS_Mouse_LoadCursor(32512))
  end
  own.held, own.custom = false, false
end

return ui
