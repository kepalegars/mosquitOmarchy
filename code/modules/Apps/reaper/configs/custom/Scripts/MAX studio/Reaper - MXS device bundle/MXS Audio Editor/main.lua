-- The window: layout, the loop, the context menu.
local r = reaper
local prefs = require("prefs")
local ui = require("ui")
local view = require("timeline")
local events = require("events")
local wave = require("waveform")
local event_view = require("event_view")
local inspector = require("inspector")
local stretch_view = require("stretch_view")
local expression_view = require("expression_view")
local onset_view = require("onset_view")
local onsets = require("onsets")
local tools = require("tools")

-- the views: each edits one kind of data on the waveform
local VIEWS = {
  { id = "event", label = "Event", draw = event_view.draw, key = event_view.key },
  { id = "stretch", label = "Stretch", draw = stretch_view.draw, key = stretch_view.key },
  { id = "onsets", label = "Onsets", draw = onset_view.draw, key = onset_view.key },
  { id = "gain", label = "Gain", draw = expression_view.gain.draw, key = expression_view.gain.key, values = true },
  { id = "pan", label = "Pan", draw = expression_view.pan.draw, key = expression_view.pan.key, values = true },
  { id = "pitch", label = "Pitch", draw = expression_view.pitch.draw, key = expression_view.pitch.key, values = true },
}
-- with lively editing the Event view holds onsets and beat markers too:
-- the Stretch and Onsets views are for the other way of editing
local MERGED = { stretch = true, onsets = true }
local function current_view()
  for _, v in ipairs(VIEWS) do
    if v.id == prefs.view and not (prefs.lively and MERGED[v.id]) then return v end
  end
  return VIEWS[1]
end
local commands = require("commands")
local keys = require("keys")

local floor, max, min = math.floor, math.max, math.min
local px, rect, text = ui.px, ui.rect, ui.text
local C, D, M = ui.C, ui.D, ui.M

local TITLE = "MXS Audio Editor"
ui.TITLE = TITLE

-- what is shown: the edited track's events, read again only when the project changes
local shown = { track = nil, list = {}, psc = nil, fit = false }

local function refresh()
  local psc = r.GetProjectStateChangeCount(0)
  local tr = events.track()
  -- (a drag keeps its events up to date itself)
  if ui.active and ui.active.id == "event" then return end
  if tr == shown.track and psc == shown.psc then return end
  local new_track = tr ~= shown.track
  shown.track, shown.psc, shown.list = tr, psc, events.list(tr)
  wave.keep_only(shown.list)
  require("xfade").prune(shown.list)
  -- (fitted at the next draw, once the lane's width is known)
  if new_track then shown.fit = true end
end

local function menu(req)
  local list, ev, time = shown.list, req.ev, req.t
  if not ev.sel then events.select_only(list, { [ev] = true }) end
  local items = {
    { "Split here", function()
        local sel = events.selected(list)
        events.edit("Split events", function()
          for _, s in ipairs(sel) do events.split_item(s.item, time) end
        end)
      end },
    { (ev.mute and "Unmute" or "Mute") .. "\t0", function() commands.toggle_mute(list) end },
    { "Reverse\tR", function() commands.native("reverse") end },
    { "Duplicate\tCtrl+D", function() commands.native("duplicate") end },
    { "Delete\tDel", function() commands.delete(list) end },
    { "" },
    { ">Clip color" },
    { "Track's color", function()
        local sel = events.selected(list)
        events.edit("Event color", function()
          for _, s in ipairs(sel) do events.set_color(s, 0) end
        end)
      end },
    { "" },
  }
  local colors = require("colors")
  for k, swatch in ipairs(colors.PALETTE) do
    items[#items + 1] = { (k == #colors.PALETTE and "<" or "") .. swatch[1], function()
      local sel = events.selected(list)
      local native = colors.native(swatch[2], swatch[3], swatch[4])
      events.edit("Event color", function()
        for _, s in ipairs(sel) do events.set_color(s, native) end
      end)
    end }
  end
  items[#items + 1] = { "" }
  for _, e in ipairs(commands.slice_menu(list)) do items[#items + 1] = e end
  items[#items + 1] = { "" }
  for _, e in ipairs(require("chop").menu(list)) do items[#items + 1] = e end
  ui.menu(items)
end

-- an event's channel mode, as the top bar says it (nothing when it plays as recorded)
local function played_as(mode)
  if mode == 1 then return " → swapped" elseif mode == 2 then return " → Mono" elseif mode == 3 then
    return " → Left"
  elseif mode == 4 then return " → Right" elseif mode >= 67 then
    return string.format(" → channels %d/%d", mode - 66, mode - 65)
  elseif mode >= 5 then return " → channel " .. (mode - 2) end
  return ""
end

local function draw_top_bar(W)
  rect(0, 0, W, D.bar, C.panel)
  rect(0, D.bar - 1, W, 1, C.border)
  -- the track in full, then its events and the selected one's format, dimmed
  local name, info = "No audio item selected", ""
  if shown.track then
    local _, tn = r.GetTrackName(shown.track)
    name, info = tn, #shown.list .. (#shown.list == 1 and " event" or " events")
    -- the first selected event's source: its format
    local ev = events.selected(shown.list)[1]
    if ev and not ev.offline then
      local nch = floor(r.GetMediaSourceNumChannels(ev.source))
      local bits = r.APIExists("CF_GetMediaSourceBitDepth") and r.CF_GetMediaSourceBitDepth(ev.source) or 0
      info = info .. "   ·   " .. string.format("%g kHz", r.GetMediaSourceSampleRate(ev.source) / 1000)
        .. (bits > 0 and (" · " .. bits .. "-bit") or "")
        .. " · " .. (nch == 1 and "Mono" or nch == 2 and "Stereo" or (nch .. " channels")) .. played_as(ev.chan_mode or 0)
    end
  end
  local bh, by = D.bar - px(8), px(4)
  local x = W - px(6)
  -- the view menu, for what isn't worth a button of its own
  x = x - px(26)
  local menu_clicked = ui.button("viewmenu", x, by, px(26), bh, "", false, "View options")
  ui.menu_icon(x, by, px(26), bh, C.text, px)
  if menu_clicked or (ui.inrect(M.x, M.y, x, by, px(26), bh) and M.rpress and not ui.active) then
    ui.menu({
      { (prefs.split_channels and "!" or "") .. "Show channels separately", function() prefs.set("split_channels", not prefs.split_channels) end },
      { (prefs.lively and "!" or "") .. "Lively editing (a click on a line is a new point, dragged at once)",
        function() prefs.set("lively", not prefs.lively) end },
      { (prefs.dbl_reset and "!" or "") .. "Double-click an envelope point: reset it (else delete; Ctrl+double-click always resets)",
        function() prefs.set("dbl_reset", not prefs.dbl_reset) end },
      { (prefs.reaper_fades and "!" or "") .. "REAPER fade edits (drag anywhere on a fade, as REAPER's fade modifiers)",
        function() prefs.set("reaper_fades", not prefs.reaper_fades) end },
      { (prefs.xf_edge_fit and "!" or "") .. "Crossfade editor: an edge drag fits both fades to the overlap (Alt: leaves them; off: the other way round)",
        function() prefs.set("xf_edge_fit", not prefs.xf_edge_fit) end },
      { "Keyboard shortcuts…", function() keys.edit_menu() end },
      { "" },
      { ">Crossfades" },
      { (prefs.xfade_view ~= "stacked" and "!" or "") .. "Combined: what plays, each side outlined",
        function() prefs.set("xfade_view", "combined") end },
      { (prefs.xfade_view == "stacked" and "!" or "") .. "Stacked: the two events one above the other",
        function() prefs.set("xfade_view", "stacked") end },
      { "<" .. (prefs.xf_grid and "!" or "") .. "Grid lines over crossfades",
        function() prefs.set("xf_grid", not prefs.xf_grid) end },
      { ">Dragging an event's body" },
      { (prefs.body_drag == "split" and "!" or "") .. "Upper half moves, lower half selects time",
        function() prefs.set("body_drag", "split") end },
      { (prefs.body_drag == "time" and "!" or "") .. "Selects time (the header moves)",
        function() prefs.set("body_drag", "time") end },
      { "<" .. (prefs.body_drag == "move" and "!" or "") .. "Moves the event",
        function() prefs.set("body_drag", "move") end },
    }, x, by + bh)
  end
  x = x - px(4)
  -- (from the right; seg: { first, last } of a joined group -- its last segment is drawn first)
  local function btn(id, label, on, tip, seg)
    gfx.setfont(2)
    local w = gfx.measurestr(label) + px(16)
    x = x - w
    local hit = ui.button(id, x, by, w, bh, label, on, tip, seg)
    x = x - ((seg and not seg[1]) and 1 or px(6))
    return hit
  end
  if btn("follow", "Follow", prefs.follow, "Scroll with the play cursor") then prefs.set("follow", not prefs.follow) end
  if current_view().id == "onsets" or (prefs.lively and current_view().id == "event") then
    local w = px(118)
    x = x - w
    local did, amount = ui.field("threshold", x, by, w, bh, "Threshold", floor(prefs.onset_threshold * 100 + 0.5) .. " %", 0.005,
      "Onset intensity threshold: weaker onsets are hidden, and left out of split and beat markers - double-click: reset")
    if did == "drag" then
      ui.active.from = ui.active.from or prefs.onset_threshold
      prefs.set("onset_threshold", max(0, min(1, ui.active.from + amount)))
    elseif did == "reset" then
      prefs.set("onset_threshold", 0.25)
    elseif did == "type" then
      local ok, v = ui.modal_inputs("Onset threshold", 1, "Threshold (0-100 %)", tostring(floor(prefs.onset_threshold * 100 + 0.5)))
      if ok and tonumber(v) then prefs.set("onset_threshold", max(0, min(1, tonumber(v) / 100))) end
    end
    x = x - px(4)
  end
  if current_view().values and btn("value_snap", "Snap values", prefs.value_snap,
      "Points lock to the value grid: semitones, 1 dB, 5 % pan (Shift while dragging: free)") then
    prefs.set("value_snap", not prefs.value_snap)
  end
  if btn("snap", "Snap", prefs.snap, "Snap to the grid (Ctrl+4); Shift while dragging does the opposite", { false, true }) then
    prefs.set("snap", not prefs.snap)
  end
  if btn("grid", "Grid " .. view.grid_name(), false, "Grid: Ctrl+1 finer, Ctrl+2 coarser, Ctrl+3 triplet, Ctrl+5 adaptive / fixed", { true, false }) then
    view.grid_toggle_adaptive()
  end
  -- at the left: the Inspector's switch, then the track
  gfx.setfont(2)
  local iw = gfx.measurestr("Inspector") + px(16)
  if ui.button("inspector", px(6), by, iw, bh, "Inspector", prefs.inspector, "Show / hide the Inspector", prefs.lively and { true, false } or nil) then
    prefs.set("inspector", not prefs.inspector)
  end
  -- Draw mode (lively editing) or the tool palette (lively editing off), then the views
  local tx
  if prefs.lively then
    local dw = gfx.measurestr("Draw") + px(16)
    if ui.button("draw", px(6) + iw + 1, by, dw, bh, "Draw", prefs.draw, "Draw mode (B; held: only while held)", { false, true }) then
      tools.set_draw(not prefs.draw)
    end
    tx = px(6) + iw + 1 + dw + px(8)
  else
    tx = tools.toolbar(px(6) + iw + px(10), by, bh) + px(10)
  end
  -- the views: one joined strip of tabs
  local shown_views = {}
  for _, v in ipairs(VIEWS) do
    if not (prefs.lively and MERGED[v.id]) then shown_views[#shown_views + 1] = v end
  end
  for k, v in ipairs(shown_views) do
    local w = gfx.measurestr(v.label) + px(16)
    if ui.button("view:" .. v.id, tx, by, w, bh, v.label, current_view() == v, v.label .. " view", { k == 1, k == #shown_views }) then
      prefs.set("view", v.id)
    end
    tx = tx + w + 1
  end
  tx = tx + px(10)
  gfx.setfont(1)
  local nw = math.min(gfx.measurestr(name), math.max(0, x - tx - px(14)))
  text(name, tx, 0, nw, D.bar, C.text, 4, 1)
  text(info, tx + nw + px(10), 0, math.max(0, x - tx - nw - px(24)), D.bar, C.faint, 4, 1)
end

-- the selected events' bounds on the ruler, as brackets
local function draw_bounds(y, h)
  for _, ev in ipairs(events.selected(shown.list)) do
    local x0, x1 = floor(view.time_x(ev.pos)), floor(view.time_x(ev.pos + ev.len))
    local size = px(5)
    if x0 >= view.x0 and x0 <= view.x0 + view.w then
      rect(x0, y + px(2), px(2), h - px(4), C.accent)
      rect(x0, y + px(2), size, px(2), C.accent)
      rect(x0, y + h - px(4), size, px(2), C.accent)
    end
    if x1 >= view.x0 and x1 <= view.x0 + view.w then
      rect(x1 - px(2), y + px(2), px(2), h - px(4), C.accent)
      rect(x1 - size, y + px(2), size, px(2), C.accent)
      rect(x1 - size, y + h - px(4), size, px(2), C.accent)
    end
  end
end

-- the edit and play cursors over the ruler and the lane
local function cursor_line(t, c, y, h)
  local x = floor(view.time_x(t))
  if x >= view.x0 and x < view.x0 + view.w then rect(x, y, 1, h, c) end
end
local function draw_edit_cursor(y, h) cursor_line(r.GetCursorPosition(), C.edit, y, h) end
-- The play cursor is the last thing drawn (it never leaves the lane, so nothing covers it). Playing, the
-- frame without it is kept first (ui.Still): playback alone then only moves the cursor over that frame
-- (see the loop) instead of drawing the waveforms again.
local play_span = nil               -- { y, h } of the cursors in the last whole frame
local play_x = nil                  -- where the play cursor was drawn last
local function draw_play_cursor()
  if play_span and r.GetPlayState() & 1 == 1 then
    -- (where the project plays now, not the start of its audio block: MXS UI.lua, U.play_pos)
    local at = ui.play_pos()
    play_x = floor(view.time_x(at))
    cursor_line(at, C.play, play_span[1], play_span[2])
  end
end
-- (only the kept frame under the old cursor is put back: the window still shows the rest)
local function move_play_cursor()
  local parts = {}
  if play_x and play_span then
    ui.Still.put(play_x - 1, play_span[1], 3, play_span[2])
    parts[1] = { play_x - 1, play_span[1], 3, play_span[2] }
  end
  draw_play_cursor()
  -- (only these strips go to the screen, with reaper_60hz: MXS UI.lua)
  if play_x and play_span then parts[#parts + 1] = { play_x - 1, play_span[1], 3, play_span[2] } end
  ui.paint_only(parts)
end

-- the wheel, and a middle-button drag to scroll
local function wheel(y, h)
  if ui.active and ui.active.id == "pan" then
    view.scroll(-M.dx)
    ui.want_cursor("grab")
    return
  end
  if not ui.inrect(M.x, M.y, view.x0, y, view.w, h) then return end
  if M.mpress and not ui.active then ui.active = { id = "pan", button = "middle" } end
  if M.wheel ~= 0 then
    local steps = M.wheel / 120
    if M.ctrl then
      view.zoom_at(M.x, 1.2 ^ steps)
    elseif M.alt then
      prefs.set("amp", max(0.25, min(16, prefs.amp * 1.2 ^ steps)))
    else view.scroll(-steps * px(60)) end
  end
  if M.hwheel ~= 0 then view.scroll(M.hwheel / 120 * px(60)) end
end

-- Draw mode in the Event view draws samples: turned on it zooms in to where they show as dots
-- (around the mouse when it is over the lane, else the edit cursor), turned off it goes back
-- to the view it had
local draw_pps = 6                  -- pixels a sample B zooms in to: at first 6, then as far in as it
                                    -- was when B last zoomed back out
local before_draw = nil             -- { zoom } from before
-- (both ways around the mouse: the moment under it stays under it; off to a side of the
-- lane, its nearest edge)
tools.on_draw = function(on)
  if current_view().id ~= "event" then return end
  local x = max(view.x0, min(view.x0 + view.w - 1, M.x))
  -- (the mouse elsewhere -- on the Draw button, say: around the edit cursor, or the view's middle when
  -- it is out of view; around the mouse's x up there the zoom went to the lane's left edge)
  if M.y < D.bar + D.ruler or M.x < view.x0 or M.x >= view.x0 + view.w then
    local cx = view.time_x(r.GetCursorPosition())
    x = (cx >= view.x0 and cx < view.x0 + view.w) and cx or (view.x0 + view.w / 2)
  end
  local time = view.x_time(x)
  local function keep(zoom)
    local qn = r.TimeMap2_timeToQN(0, time)
    view.zoom = zoom
    view.qn0 = qn - (x - view.x0) / zoom
  end
  -- (the sample rate there: the event under it, else the first one, else 48 kHz; and the
  -- zoom that gives `pps` pixels a sample there)
  local function zoom_for(pps)
    local sr = 48000
    for _, ev in ipairs(shown.list) do
      if not ev.offline then sr = r.GetMediaSourceSampleRate(ev.source) * ev.rate end
      if time >= ev.pos and time < ev.pos + ev.len and not ev.offline then break end
    end
    local qn = r.TimeMap2_timeToQN(0, time)
    local sec_per_qn = r.TimeMap2_QNToTime(0, qn + 1) - r.TimeMap2_QNToTime(0, qn)
    return sr * pps * sec_per_qn, sr * sec_per_qn
  end
  if on then
    before_draw = { zoom = view.zoom }
    keep((zoom_for(draw_pps)))
  elseif before_draw then
    -- (how far in it was, kept: the next B zooms in that far again, wherever it is)
    local _, samples_per_qn = zoom_for(1)
    -- (no further out than drawing works: 0.8 samples a pixel, samples.lua)
    if samples_per_qn > 0 then draw_pps = max(1.25, view.zoom / samples_per_qn) end
    keep(before_draw.zoom)
    before_draw = nil
  end
end

-- a context menu waiting to be opened
local pending_menu = nil
-- gestures that change nothing heard (see draw)
local VIEW_ONLY = { pan = true, lane = true, ruler = true, time = true, rbtn = true, razor_move = true,
  expr_marquee = true, swallow = true, xfe_menu = true }
local function open_pending_menu()
  local pending = pending_menu
  if not pending then return end
  if pending.frames > 0 or M.lb or M.rb or M.mb then
    pending.frames = pending.frames - 1
    return
  end
  pending_menu = nil
  local req = pending.req
  local mx, my = M.x, M.y
  M.x, M.y = req.x or M.x, req.y or M.y
  if req.kind == "event" then menu(req) else event_view.menu(req, shown.list) end
  M.x, M.y = mx, my
end

local function draw()
  local W, H = gfx.w, gfx.h
  ui.status = nil
  rect(0, 0, W, H, C.bg)
  -- the shortcuts page covers the window while open
  if keys.page then
    ui.Still.drop()
    keys.draw_page(W, H)
    if not (M.lb or M.rb) then ui.active = nil end
    ui.apply_cursor()
    return
  end
  local status_h = px(20)
  local insp_w = prefs.inspector and min(px(220), floor(W * 0.4)) or 0
  view.x0, view.w = insp_w, W - insp_w
  local lane_y = D.bar + D.ruler
  local time_h = px(16)
  local lane_h = max(px(40), H - lane_y - status_h - time_h)
  -- (opened, or another track: as Shift+Z, the selection with everything joined to it)
  if shown.fit then
    commands.fit_joined(shown.list)
    shown.fit = false
  end
  -- (a gesture can change what is heard before the project change count moves: peaks are read
  -- again, except over gestures that only move the view, a selection or the cursor)
  if ui.active and not VIEW_ONLY[ui.active.id] then wave.invalidate() end
  if prefs.follow and r.GetPlayState() & 1 == 1 then view.follow(r.GetPlayPosition()) end
  draw_top_bar(W)
  view.draw_ruler(D.bar, D.ruler)
  draw_bounds(D.bar, D.ruler)
  tools.lane(shown.list, lane_y, lane_h)
  local req = current_view().draw(shown.list, lane_y, lane_h)
  tools.overlay(shown.list, lane_y, lane_h)
  view.draw_time_ruler(lane_y + lane_h, time_h)
  draw_edit_cursor(D.bar, D.ruler + lane_h)
  -- the Inspector after the lane: an event scrolled past the lane's left edge is drawn whole,
  -- and the panel covers what of it lies under the Inspector
  if insp_w > 0 then inspector.draw(shown.list, 0, D.bar, insp_w, H - D.bar - status_h) end
  wheel(D.bar, D.ruler + lane_h)
  -- status line: what the mouse is over, else the last key
  rect(0, H - status_h, W, status_h, C.panel)
  local note = keys.note and r.time_precise() - keys.note.t < 2 and keys.note.text
  text(ui.status or note or "", px(8), H - status_h, W - px(16), status_h, C.faint, 4, 2)
  play_span = { D.bar, D.ruler + lane_h }
  if r.GetPlayState() & 1 == 1 then ui.Still.keep() else ui.Still.drop() end
  draw_play_cursor()
  -- a menu asked for: opened a frame later, once no button is held (see pending_menu)
  if req then
    ui.active = nil
    req.x, req.y = M.x, M.y
    pending_menu = { req = req, frames = 1 }
  end
  -- a gesture lasts until the button that started it is let go
  local held_button = ui.active and ui.active.button
  local held = ui.active and (held_button == "middle" and M.mb or (held_button == "right" and M.rb) or (not held_button and M.lb))
  if not held then
    ui.active = nil
    ui.capture_end()
  end
  ui.apply_cursor()
end

---------------------------------------------------------------------------
-- Loop
---------------------------------------------------------------------------

local last_sig, last_draw = nil, 0
local PLAY_FRAME = 1 / 60 - 0.002     -- playback alone redraws this often (seconds)
local FAST_FRAME = 1 / 144 - 0.001    -- and moves the play cursor over the kept frame this often
local last_whole = 0                  -- when everything was last drawn
local was_building = false

local function frame()
  local char = gfx.getchar()
  if char < 0 then return false end
  -- (no input, nothing under way, and the last full tick was a moment ago: REAPER's thread is left alone)
  if ui.quiet_tick(char, ui.active or was_building or pending_menu or ui.menu_waiting()) then return true end
  ui.update_mouse()
  local focus_state = gfx.getchar(65536)
  if focus_state & 1 ~= 0 then ui.focused = focus_state & 2 ~= 0 end
  if ui.focused == false then
    ui.active = nil
    ui.capture_abort()
    ui.release_cursor()
    M.lb, M.rb, M.mb = false, false, false
  end
  refresh()
  tools.update()
  if char > 0 then
    keys.handle(char, shown.list, current_view())
    if keys.close then return false end
    refresh()
  end
  open_pending_menu()
  ui.open_menu()
  -- (an arrange view update a drag left waiting: shown when its time comes)
  if events.arrange_due then events.update_arrange() end
  local building = wave.build_step()
  if onsets.work() then building = true end
  -- nothing changed (mouse, keys, project, playback, settings): keep the last frame
  local playing = r.GetPlayState() & 1 == 1
  was_building = building and true or false
  -- (the mouse only while it is over the editor: moving it in the arrange view is nothing new to draw here)
  local over = M.x >= 0 and M.y >= 0 and M.x < gfx.w and M.y < gfx.h
  local sig = table.concat({ gfx.w, gfx.h, over and M.x or -1, over and M.y or -1, gfx.mouse_cap, M.wheel, M.hwheel, char,
    r.GetProjectStateChangeCount(0), r.GetCursorPosition(), prefs.grid, prefs.grid_adapt, prefs.grid_type,
    tostring(prefs.snap), tostring(prefs.follow), tostring(prefs.inspector), prefs.view, tostring(prefs.draw), tostring(prefs.lively), tostring(tools.split_held), tools.tool, prefs.body_drag, prefs.xfade_view, tostring(prefs.xf_grid), tostring(prefs.value_snap),
    tostring(prefs.split_channels), prefs.onset_threshold,
    prefs.amp, view.qn0, view.zoom }, "|")
  local now = r.time_precise()
  -- Playback alone redraws 60 times a second, not every tick (up to 240 a second with reaper_60hz), and such
  -- a frame takes its turn among the MXS scripts (MXS UI.lua); a click, drag or key never waits.
  -- Between such frames only the play cursor moves: it is drawn over the frame kept without it, 144 times a
  -- second. Everything is drawn again when the view follows, a message is up, or after a second.
  local urgent = ui.active or building or sig ~= last_sig
  local fast = not urgent and playing and not keys.page and not pending_menu and ui.Still.ok()
    and now - last_whole < ((keys.note and now - keys.note.t < 2.3) and 0.25 or 1)
  local due = urgent or now - last_draw > (fast and FAST_FRAME or playing and PLAY_FRAME or 0.5)
  if not due then ui.frame_idle("audioeditor")
  -- (a frame that only moves the play cursor costs next to nothing: it takes no turn and leaves no gap)
  elseif not urgent and not fast and not ui.frame_turn("audioeditor", now) then due = false end
  if due and fast then
    last_draw = now
    -- (following: the view moves here, and the next frame is a whole one)
    local q0 = view.qn0
    if prefs.follow then view.follow(r.GetPlayPosition()) end
    if view.qn0 == q0 then
      move_play_cursor()
    end
  elseif due then
    last_sig, last_draw, last_whole = sig, now, now
    draw()
    ui.capture_frame()
    ui.frame_done("audioeditor")
  end
  gfx.update()
  return true
end

local function save_window()
  local dock, x, y, w, h = gfx.dock(-1, 0, 0, 0, 0)
  prefs.set("dock", dock)
  if dock & 1 == 0 then prefs.set("wnd", table.concat({ floor(x), floor(y), floor(w), floor(h) }, " ")) end
end

local function run()
  local ok, alive = xpcall(frame, debug.traceback)
  if not ok then
    -- no undo block is ever left open across frames, so stopping here loses nothing; one the error
    -- interrupted, and its UI lock, are given back
    ui.release_held()
    ui.capture_abort()
    ui.release_cursor()
    r.ShowConsoleMsg(TITLE .. " stopped on an error:\n" .. tostring(alive) .. "\n")
    gfx.quit()
    return
  end
  if alive then
    r.defer(run)
    return
  end
  -- closing ourselves (Escape): keep where the window was while it still exists
  if keys.close then
    save_window()
    gfx.quit()
  end
end

local _, _, section, cmd = r.get_action_context()
r.SetToggleCommandState(section, cmd, 1)
r.RefreshToolbar2(section, cmd)
r.atexit(function()
  ui.capture_abort()
  ui.release_cursor()
  save_window()
  r.SetToggleCommandState(section, cmd, 0)
  r.RefreshToolbar2(section, cmd)
end)

local wx, wy, ww, wh = prefs.wnd:match("(-?%d+) (-?%d+) (%d+) (%d+)")
gfx.ext_retina = 1
gfx.init(TITLE, tonumber(ww) or 900, tonumber(wh) or 380, prefs.dock, tonumber(wx) or 120, tonumber(wy) or 120)
ui.S = gfx.ext_retina > 0 and gfx.ext_retina or 1
ui.update_metrics()
ui.load_theme()
run()
