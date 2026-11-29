-- The Event view: the events of the track on one lane, and the Pointer tool's gestures
-- on them. With lively editing everything is here (only envelopes
-- have views of their own):
--   header                 drag: move (Alt: off the grid); its dB value: drag for gain
--   the strip under it     onsets and beat markers (warp.lua)
--   body                   drag: a time selection; inside one: move that piece
--   right-drag             a razor edit area (REAPER's own); right-click: the menu of what is
--                          under the mouse (a fade's: its shape, low-pass; a crossfade's)
--   left / right edge      drag: event start / end; the audio stays put
--   their lower part       drag: stretch the event (its playback rate)
--   just under the header  drag up / down: gain, heard and shown as it goes (Shift / Ctrl:
--                          fine; the cursor hides and stays put, as on the Rack's knobs)
--   top corners (squares)  drag: fade in / fade out
--   bottom edge, Ctrl+Alt  drag: slide the audio inside the event
--   empty space            click: edit cursor; drag: select
-- Alt while dragging: off the grid. Draw mode works as the pointer here; the Eraser (the
-- palette) deletes the events it is dragged over.
-- With lively editing off (the ≡ menu) the first way stands: the whole body moves, the edges
-- trim over their full height, Alt+drag slides the audio, Shift is off the grid.
-- Crossfades, with Ctrl+Shift held (as REAPER's crossfade editing):
--   inside an overlap      drag: move the crossfade; Alt+drag up / down: its curve
--   an overlap's edge      drag: its length
--   where two events meet  drag: make a crossfade there, centered on the join
-- A drag acts on every selected event; Ctrl+click adds to / takes from the selection.
local r = reaper
local prefs = require("prefs")
local ui = require("ui")
local view = require("timeline")
local events = require("events")
local wave = require("waveform")
local fades = require("fades")
local tools = require("tools")
local onsets = require("onsets")
local warp = require("warp")
local commands = require("commands")
local xfade = require("xfade")
local samples = require("samples")
local xfedit = require("xfedit")

local floor, ceil, max, min, abs = math.floor, math.ceil, math.max, math.min, math.abs
local px, rect, text = ui.px, ui.rect, ui.text
local C, D, M = ui.C, ui.D, ui.M

local event_view = { strip = {} }      -- strip: what the mouse is over in an event's strip

local DRAG_PX = 3              -- a press moved this far is a drag, not a click
local GAIN_DB_PER_PX = 0.25
local lane = { y = 0, h = 1 }    -- the lane, as last drawn (a fade's curve spans it under the header)
local NEAR_CURVE = 6            -- px: this near a fade curve, the mouse is on that fade
local CURVE_PER_PX = 0.006      -- Alt+drag on a fade: its curve a pixel (Shift: a tenth of it)
-- the curve's change so far: added up frame by frame, so Shift (fine) can come and go
-- mid-drag without a jump; in Ctrl+Shift crossfade editing Shift is the gesture, not fine
local function curve_drag(gesture)
  local speed = CURVE_PER_PX * ((M.shift and not M.ctrl) and 0.1 or 1)
  if not gesture.curve_d then
    gesture.curve_d = (M.y - gesture.y0) * speed
  else gesture.curve_d = gesture.curve_d + M.dy * speed end
  return gesture.curve_d
end

local function db(vol) return vol > 0 and 20 * math.log(vol, 10) or -150 end
local function vol(dbv) return 10 ^ (dbv / 20) end

-- an event's box on screen
local function box(ev, y, h)
  local x0, x1 = view.time_x(ev.pos), view.time_x(ev.pos + ev.len)
  return x0, y, max(1, x1 - x0), h
end

---------------------------------------------------------------------------
-- What the mouse is over
---------------------------------------------------------------------------

-- where an event's fade curves start at the top: right under the header, the handles
-- there too; one place for the curves, a crossfade's, their handles and a curve drag
local function fade_top(y) return y + D.head end

-- the part of an event (x, y, w, h) under the mouse
local function zone(ev, x, y, w, h)
  local wy = y + D.head
  local hs = px(4)                                       -- half a fade handle
  local fin_x = view.time_x(ev.pos + ev.fade_in)
  local fout_x = view.time_x(ev.pos + ev.len - ev.fade_out)
  local ftop = fade_top(y)
  if M.y >= ftop and M.y < ftop + 2 * hs + px(2) then
    -- (the nearer of the two handles: a long fade's handle can be past the middle)
    local din, dout = abs(M.x - fin_x), abs(M.x - fout_x)
    if din <= hs + px(1) and din <= dout then return "fade_in" end
    if dout <= hs + px(1) then return "fade_out" end
  end
  if not prefs.lively then
    -- lively editing off: the editor's first zones, as they were
    if w > 3 * D.edge then
      -- (Shift on an edge: the whole event stretched, as the user's REAPER does)
      if M.x < x + D.edge then return M.shift and "stretch_start" or "start" end
      if M.x >= x + w - D.edge then return M.shift and "stretch_end" or "end" end
    end
    if M.alt and M.y >= wy then return "slide" end
    if M.ctrl and M.shift then return "slide" end
    if M.y >= wy and M.y < wy + px(8) then return "gain" end
    if M.y >= y + h - px(8) then return "slide" end
    return "move"
  end
  local low = M.y >= wy + (y + h - wy) * 0.5
  if w > 3 * D.edge then
    -- (the lower half stretches the event; Shift anywhere on an edge too -- the user's
    -- REAPER: Shift+drag an item edge stretches it, Shift+Alt off the grid)
    if M.x < x + D.edge then return (low or M.shift) and "stretch_start" or "start" end
    if M.x >= x + w - D.edge then return (low or M.shift) and "stretch_end" or "end" end
  end
  -- Ctrl+Shift on the header or the body: the audio slides inside the event (the user's
  -- REAPER: move the item's contents; Ctrl+Shift+Alt off the grid) -- the strip keeps its own
  local slide_keys = M.ctrl and M.shift
  -- the header: moves the event; its right end (the dB value) is the gain
  if M.y < wy then
    if slide_keys then return "slide" end
    -- (the gain: just the dB value at the header's right end)
    gfx.setfont(2)
    local gw = gfx.measurestr(string.format("%+.1f dB", db(ev.vol))) + px(8)
    return (w > 3 * gw and M.x >= x + w - gw) and "gain" or "move"
  end
  -- REAPER fade edits (the ≡ menu): anywhere over a fade is the fade -- in the strip only
  -- right on the curve (the strip keeps its onsets and markers)
  local in_strip = M.y < wy + px(warp.STRIP)
  if prefs.reaper_fades then
    local time = view.x_time(M.x)
    local function near_curve(g) return abs(M.y - (y + h - 1 - g * (y + h - 1 - fade_top(y)))) <= px(5) end
    if ev.fade_in > 0 and time <= ev.pos + ev.fade_in and (not in_strip
      or near_curve(fades.gain(ev.fade_in_shape, ev.fade_in_dir, (time - ev.pos) / ev.fade_in))) then return "fade_in_area" end
    if ev.fade_out > 0 and time >= ev.pos + ev.len - ev.fade_out and (not in_strip
      or near_curve(fades.gain(ev.fade_out_shape, -ev.fade_out_dir, (ev.pos + ev.len - time) / ev.fade_out))) then return "fade_out_area" end
  end
  if in_strip then return "strip" end
  if slide_keys then return "slide" end
  if M.y >= y + h - px(8) then return "slide" end
  -- the body: as the setting says (the ≡ menu); where it moves the event, Ctrl copies it
  -- (Ctrl+Alt: off the grid), else Ctrl+Alt slides the audio
  if prefs.body_drag == "move" or (prefs.body_drag ~= "time" and not low) then return "move" end
  if M.ctrl and M.alt then return "slide" end
  local ts, te = tools.time_selection()
  local time = view.x_time(M.x)
  if ts and time >= ts and time <= te then return "range" end
  return "time"
end

-- with Ctrl+Shift: the crossfade (or the join) under the mouse, and which part of it
local function crossfade_at(list)
  local time = view.x_time(M.x)
  local tol = view.x_time(M.x + D.edge) - time            -- an edge's grab width, in time
  for i = 1, #list - 1 do
    local a, b = list[i], list[i + 1]
    local a_end = a.pos + a.len
    if b.pos < a_end then                               -- an overlap: b.pos .. a_end
      if abs(time - b.pos) <= tol then return { a = a, b = b, kind = "xf_len_l" } end
      if abs(time - a_end) <= tol then return { a = a, b = b, kind = "xf_len_r" } end
      if time > b.pos and time < a_end then return { a = a, b = b, kind = "xf_move" } end
    elseif abs(b.pos - a_end) <= tol / 2 and abs(time - a_end) <= tol then
      return { a = a, b = b, kind = "xf_make" }
    end
  end
end

-- (hover: an open hand where something can be moved; DRAG_CURSOR while it is held)
local ZONE_CURSOR = { start = "edge_l", ["end"] = "edge_r", fade_in = "fade_in", fade_out = "fade_out",
  gain = "updown", slide = "slide", move = "open", stretch_start = "stretch_l", stretch_end = "stretch_r",
  time = "time", range = "open", fade_in_area = "fade_in", fade_out_area = "fade_out",
  xf_move = "xfade", xf_len_l = "xfade_len", xf_len_r = "xfade_len", xf_make = "xfade", xf_curve = "curve" }
-- (Alt over a fade or a crossfade: its curve)
local CURVES = { fade_in_area = true, fade_out_area = true, xf_move = true }
local function zone_cursor(kind) return (M.alt and CURVES[kind]) and "curve" or ZONE_CURSOR[kind] end
local ZONE_TIP = {
  start = "Event start: drag (the audio stays where it is; Alt: off the grid) - Shift: stretch the whole event",
  ["end"] = "Event end: drag (Alt: off the grid) - Shift: stretch the whole event (Shift+Alt: off the grid)",
  fade_in = "Fade in: drag",
  fade_out = "Fade out: drag",
  gain = "Gain: drag up / down (Shift / Ctrl: fine)",
  strip = "",
  slide = "Slide the audio inside the event: drag (Alt: off the grid) - also Ctrl+Shift+drag anywhere on it (Ctrl+Shift+Alt: off the grid)",
  move = "Drag: move (Alt: off the grid) - Ctrl+drag: a copy (Ctrl+Alt: off the grid) - Shift / Ctrl+click: add to the selection - Ctrl+Shift: crossfades",
  fade_in_area = "Fade in: drag to move it (as your REAPER's fade modifiers) - Alt+drag up / down: its curve - right-click: its menu",
  fade_out_area = "Fade out: drag to move it (as your REAPER's fade modifiers) - Alt+drag up / down: its curve - right-click: its menu",
  stretch_start = "Stretch: drag the start (the audio plays faster / slower to fill the event; Alt: off the grid)",
  stretch_end = "Stretch: drag the end (the audio plays faster / slower to fill the event; Alt: off the grid)",
  time = "Drag: select a time range (Alt: off the grid) - Delete then cuts it out, Ctrl+E splits there",
  range = "Drag: move this piece of audio (it is cut out at the selection's edges)",
  xf_move = "Crossfade: drag to move it - Alt+drag up / down: its curve",
  xf_len_l = "Crossfade length: drag",
  xf_len_r = "Crossfade length: drag",
  xf_make = "Make a crossfade here: drag sideways",
}
local ZONE_UNDO = { start = "Event start", ["end"] = "Event end", fade_in = "Fade in", fade_out = "Fade out",
  gain = "Event gain", slide = "Slide audio", move = "Move events", range = "Move audio range",
  fade_in_area = "Fade in", fade_out_area = "Fade out",
  stretch_start = "Stretch event", stretch_end = "Stretch event",
  xf_move = "Move crossfade", xf_len_l = "Crossfade length", xf_len_r = "Crossfade length",
  xf_make = "Crossfade", xf_curve = "Crossfade curve" }
local DRAG_CURSOR = { move = "grab", range = "grab" }
-- the gestures after which REAPER's auto-crossfade setting applies
local REARRANGES = { move = true, start = true, ["end"] = true, range = true, stretch_start = true, stretch_end = true }

---------------------------------------------------------------------------
-- Gestures
---------------------------------------------------------------------------

-- the state each dragged event started from
local function snapshot(list)
  local out = {}
  for _, ev in ipairs(list) do
    out[#out + 1] = { ev = ev, pos = ev.pos, len = ev.len, offs = ev.offs, vol = ev.vol, rate = ev.rate,
      fade_in = ev.fade_in, fade_out = ev.fade_out, fade_in_dir = ev.fade_in_dir, fade_out_dir = ev.fade_out_dir }
  end
  return out
end
local function restore(s)
  local ev = s.ev
  ev.pos, ev.len, ev.offs, ev.fade_in, ev.fade_out = s.pos, s.len, s.offs, s.fade_in, s.fade_out
end

-- the time the mouse has moved since the press, snapped as a grid step (Alt: free)
local function drag_time(gesture, free)
  local dt = view.x_time(M.x) - view.x_time(gesture.x0)
  if free == nil then free = ui.free() end
  if prefs.snap == free then return dt end
  local step = view.grid()
  local q0 = r.TimeMap2_timeToQN(0, gesture.t0)
  local dq = floor((r.TimeMap2_timeToQN(0, gesture.t0 + dt) - q0) / step + 0.5) * step
  return r.TimeMap2_QNToTime(0, q0 + dq) - gesture.t0
end

-- the time the mouse has dragged `t0` to, on the grid unless Alt
local function dragged(gesture, t0, free)
  if free == nil then free = ui.free() end
  return view.snap(t0 + view.x_time(M.x) - view.x_time(gesture.x0), free)
end
-- (stretching: Alt is off the grid in both modes -- Shift is what started it)
local function stretch_free() return M.alt or (not M.shift and ui.free()) end

-- both fades of a crossfade cover its overlap exactly
local function fit_crossfade(a, b)
  local overlap = max(0, a.pos + a.len - b.pos)
  events.set_fade_out(a, overlap)
  events.set_fade_in(b, overlap)
end

-- one frame of a drag: every event from where it started
local function apply(gesture)
  local k = gesture.kind
  if k == "move" or k == "range" then
    -- the grabbed event's start lands on the grid; the others keep their distance to it
    local d = dragged(gesture, gesture.anchor.pos) - gesture.anchor.pos
    for _, s in ipairs(gesture.from) do events.move(s.ev, s.pos + d) end
    -- (a moved range takes its time selection along)
    if gesture.ts then r.GetSet_LoopTimeRange(true, false, gesture.ts + d, gesture.te + d, false) end
  elseif k == "stretch_end" then
    local a_end = gesture.anchor.pos + gesture.anchor.len
    local d = dragged(gesture, a_end, stretch_free()) - a_end
    for _, s in ipairs(gesture.from) do events.stretch(s.ev, s.pos, s.len + d, s) end
  elseif k == "stretch_start" then
    local d = dragged(gesture, gesture.anchor.pos, stretch_free()) - gesture.anchor.pos
    for _, s in ipairs(gesture.from) do events.stretch(s.ev, s.pos + d, s.len - d, s) end
  elseif k == "start" then
    local d = dragged(gesture, gesture.anchor.pos) - gesture.anchor.pos
    for _, s in ipairs(gesture.from) do
      restore(s)
      events.set_start(s.ev, s.pos + d)
    end
  elseif k == "end" then
    local a_end = gesture.anchor.pos + gesture.anchor.len
    local d = dragged(gesture, a_end) - a_end
    for _, s in ipairs(gesture.from) do
      restore(s)
      events.set_end(s.ev, s.pos + s.len + d)
    end
  elseif k == "slide" then
    -- (Ctrl+Shift: Alt is what takes it off the grid, in both modes)
    local dt = drag_time(gesture, (M.ctrl and M.shift) and M.alt or nil)
    for _, s in ipairs(gesture.from) do events.slide(s.ev, s.offs - dt * s.ev.rate) end
  elseif k == "gain" then
    -- the cursor hidden and held, as on the Rack's knobs; the movement added up frame by frame,
    -- so Shift / Ctrl (fine) can come and go mid-drag without a jump
    local dy = ui.capture_delta()
    if not gesture.gain_db then
      gesture.gain_db = -(M.y - gesture.y0) * GAIN_DB_PER_PX      -- (the movement up to now)
    else gesture.gain_db = gesture.gain_db - dy * GAIN_DB_PER_PX * ui.drag_speed() end
    for _, s in ipairs(gesture.from) do events.set_gain(s.ev, vol(db(s.vol) + gesture.gain_db)) end
  elseif k == "fade_in_area" or k == "fade_out_area" then
    local which = k == "fade_in_area" and "in" or "out"
    if gesture.fade_mode == "curve" then
      -- the curve runs through the pointer, up / down and sideways alike (any curvature: a
      -- custom fade, as REAPER's fade editor allows); Shift: the point it follows moves at a
      -- tenth of the mouse's speed, added up frame by frame so Shift can come and go
      local speed = (M.shift and not M.ctrl) and 0.1 or 1
      if not gesture.vx then
        gesture.vx, gesture.vy = gesture.x0 + (M.x - gesture.x0) * speed, gesture.y0 + (M.y - gesture.y0) * speed
      else gesture.vx, gesture.vy = gesture.vx + M.dx * speed, gesture.vy + M.dy * speed end
      local ev = gesture.ev
      local top, bottom = fade_top(lane.y), lane.y + lane.h - 1
      local want = max(0.001, min(0.999, (bottom - gesture.vy) / max(1, bottom - top)))
      local time = view.x_time(gesture.vx)
      local len = which == "in" and ev.fade_in or ev.fade_out
      local fraction = len > 0 and (which == "in" and (time - ev.pos) or (time - (ev.pos + ev.len - len))) / len or 0.5
      fraction = max(0.02, min(0.98, fraction))
      local shape = ev["fade_" .. which .. "_shape"]
      -- (a fade-out falls: its fade-in-sense curve read from the other end)
      local d = fades.solve(shape, want, which == "in" and fraction or 1 - fraction)
      for _, s in ipairs(gesture.from) do
        if which == "in" then
          events.set_fade_dir(s.ev, "in", d)
        else events.set_fade_dir(s.ev, "out", -d) end
      end
    else
      local dt = view.x_time(M.x) - view.x_time(gesture.x0)
      local snap = gesture.fade_snaps and not ui.free()
      for _, saved in ipairs(gesture.from) do
        if which == "in" then
          local edge = saved.pos + saved.fade_in + dt
          if snap then edge = view.snap(edge, false) end
          events.set_fade_in(saved.ev, edge - saved.pos)
        else
          local edge = saved.pos + saved.len - saved.fade_out + dt
          if snap then edge = view.snap(edge, false) end
          events.set_fade_out(saved.ev, saved.pos + saved.len - edge)
        end
      end
    end
  elseif k == "fade_in" then
    local dt = view.x_time(M.x) - view.x_time(gesture.x0)
    for _, s in ipairs(gesture.from) do events.set_fade_in(s.ev, s.fade_in + dt) end
  elseif k == "fade_out" then
    local dt = view.x_time(M.x) - view.x_time(gesture.x0)
    for _, s in ipairs(gesture.from) do events.set_fade_out(s.ev, s.fade_out - dt) end
  else
    -- crossfades: g.from holds the earlier event (a), then the later one (b)
    local sa, sb = gesture.from[1], gesture.from[2]
    local a, b = sa.ev, sb.ev
    restore(sa)
    restore(sb)
    local a_end = sa.pos + sa.len
    if k == "xf_move" then
      local d = dragged(gesture, sb.pos) - sb.pos
      events.set_end(a, a_end + d)
      events.set_start(b, sb.pos + d)
    elseif k == "xf_len_l" or k == "xf_len_r" then
      -- an overlap's edge; from its faint line Shift moves the other edge the other way (the
      -- overlap grows / shrinks around its middle), Ctrl leaves the fades as they are
      local both = gesture.line and M.shift
      local center = (sb.pos + a_end) / 2
      if k == "xf_len_l" then
        local ts = min(dragged(gesture, sb.pos), a_end - 0.001)
        if both then ts = min(ts, center - 0.0005) end
        events.set_start(b, ts)
        if both then events.set_end(a, 2 * center - ts) end
      else
        local te = max(dragged(gesture, a_end), sb.pos + 0.001)
        if both then te = max(te, center + 0.0005) end
        events.set_end(a, te)
        if both then events.set_start(b, 2 * center - te) end
      end
    elseif k == "xf_make" then
      local half = abs(view.x_time(M.x) - view.x_time(gesture.x0))
      events.set_end(a, a_end + half)
      events.set_start(b, sb.pos - half)
    elseif k == "xf_curve" then
      local d = -curve_drag(gesture)
      events.set_fade_dir(b, "in", sb.fade_in_dir + d)
      events.set_fade_dir(a, "out", sa.fade_out_dir - d)
    end
    if k ~= "xf_curve" and not (gesture.line and M.ctrl) then fit_crossfade(a, b) end
  end
  events.update_arrange()
end

-- a range drag's first move: the events across the time selection are cut at its edges,
-- and the pieces inside it are what moves
local function cut_range(list, gesture)
  local ts, te = gesture.ts, gesture.te
  local inner = {}
  for _, ev in ipairs(list) do
    if (ev.sel or ev == gesture.ev) and ev.pos < te and ev.pos + ev.len > ts then
      -- (cut at the end first: the item is then the part up to it)
      events.split_item(ev.item, te)
      inner[#inner + 1] = events.split_item(ev.item, ts) or ev.item
    end
  end
  -- the pieces, read again, are the selection and the drag's events
  local tr = events.track()
  local fresh = events.list(tr)
  local chosen, from = {}, {}
  for _, ev in ipairs(fresh) do
    for _, item in ipairs(inner) do
      if ev.item == item then
        chosen[ev] = true
        from[#from + 1] = ev
      end
    end
  end
  events.select_only(fresh, chosen)
  gesture.from = snapshot(from)
  local first = from[1]
  for _, ev in ipairs(from) do
    if ev.pos < first.pos then first = ev end
  end
  gesture.anchor = first and { pos = first.pos, len = first.len } or gesture.anchor
  gesture.cut = true
end

-- a Ctrl+drag's first move: the selected events (the grabbed one with them) copied where they
-- are; the drag then moves the copies
local function copy_selection(list, gesture)
  if not gesture.ev.sel then events.select(gesture.ev, true) end
  local made = {}
  for _, ev in ipairs(events.selected(list)) do
    made[events.copy_item(ev.item)] = ev == gesture.ev
  end
  local fresh = events.list(events.track())
  local chosen, from, anchor = {}, {}, nil
  for _, ev in ipairs(fresh) do
    if made[ev.item] ~= nil then
      chosen[ev] = true
      from[#from + 1] = ev
      if made[ev.item] then anchor = ev end
    end
  end
  events.select_only(fresh, chosen)
  gesture.from = snapshot(from)
  if anchor then gesture.anchor = { pos = anchor.pos, len = anchor.len } end
  gesture.copied = true
end

-- what a sideways drag on a fade does, as the user's REAPER mouse modifiers say for fades
-- (Preferences > Mouse modifiers > Media item fade; ids measured in REAPER 7): "len" (its
-- length; snapped for ids 20-31) or "xfade" (move the crossfade it is part of); stretching
-- and relative edge edits move the fade too; "Adjust fade curve" bends it
local FADE_MOD = {}
for id = 1, 35 do
  local snap = id >= 20 and id <= 31
  if (id >= 13 and id <= 16) or id == 35 then
    FADE_MOD[id] = { "curve", false }
  elseif id % 2 == 0 and id <= 12 or (id >= 21 and id <= 31 and id % 2 == 1) then
    FADE_MOD[id] = { "xfade", snap }
  else FADE_MOD[id] = { "len", snap } end
end
local function fade_behavior()
  local flags = (M.shift and 1 or 0) | (M.ctrl and 2 or 0) | (M.alt and 4 or 0)
  local id = tonumber((r.GetMouseModifier("MM_CTX_ITEMFADE", flags) or ""):match("^(%d+) m$") or "")
  local b = FADE_MOD[id or 1] or { "len", false }
  return b[1], b[2]
end

-- the crossfade a fade of `ev` is part of, or nil
local function crossfade_of(list, ev, which)
  for i = 1, #list - 1 do
    local a, b = list[i], list[i + 1]
    if b.pos < a.pos + a.len and ((which == "in" and b.item == ev.item) or (which == "out" and a.item == ev.item)) then
      return { a = a, b = b, kind = "xf_move" }
    end
  end
end

-- a press on an event: the selection, then the gesture
local function press(list, ev, kind)
  -- (Ctrl on the gain handle is the fine drag, not the selection)
  if kind == "gain" and not ev.sel then events.select_only(list, { [ev] = true }) end
  if kind == "time" then
    if not ev.sel and not M.ctrl then events.select_only(list, { [ev] = true }) end
    tools.press_time()
    return
  end
  if kind == "range" then
    local ts, te = tools.time_selection()
    ui.active = { id = "event", kind = "range", ev = ev, x0 = M.x, y0 = M.y, t0 = view.x_time(M.x),
      anchor = { pos = ev.pos, len = ev.len }, from = {}, moved = false, ts = ts, te = te }
    return
  end
  if M.shift and not M.ctrl and kind == "move" then
    -- Shift+click: into the selection (out again if it was in, on the release unless dragged);
    -- dragged, the selection moves
    local was = ev.sel
    if not was then
      events.select(ev, true)
      r.UpdateArrange()
    end
    ui.active = { id = "event", kind = "move", ev = ev, x0 = M.x, y0 = M.y, t0 = view.x_time(M.x),
      anchor = { pos = ev.pos, len = ev.len }, from = snapshot(events.selected(list)), moved = false,
      shift = true, shift_off = was }
    return
  end
  if M.ctrl and kind == "move" and prefs.lively then
    -- Ctrl on a move: a copy if dragged, the selection toggled if clicked
    ui.active = { id = "event", kind = "move", ev = ev, x0 = M.x, y0 = M.y, t0 = view.x_time(M.x),
      anchor = { pos = ev.pos, len = ev.len }, from = {}, moved = false, ctrl = true, copy = true }
    return
  end
  if M.ctrl and kind ~= "gain" and kind ~= "fade_in_area" and kind ~= "fade_out_area" and kind ~= "slide" then
    events.select(ev, not ev.sel)
    r.UpdateArrange()
  elseif not ev.sel then
    events.select_only(list, { [ev] = true })
  end
  if not ev.sel then return end
  ui.active = { id = "event", kind = kind, ev = ev, x0 = M.x, y0 = M.y, t0 = view.x_time(M.x),
    anchor = { pos = ev.pos, len = ev.len }, from = snapshot(events.selected(list)), moved = false, ctrl = M.ctrl }
end

-- a press on a crossfade (Ctrl+Shift): its two events
local function press_crossfade(list, xf)
  events.select_only(list, { [xf.a] = true, [xf.b] = true })
  ui.active = { id = "event", kind = xf.kind, xf = xf, ev = xf.b, x0 = M.x, y0 = M.y, t0 = view.x_time(M.x),
    from = snapshot({ xf.a, xf.b }), moved = false, line = xf.line }
end

local function release(list, gesture)
  if gesture.shift and not gesture.moved then
    -- a Shift+click: in the selection now; one that was in already goes out
    if gesture.shift_off then
      events.select(gesture.ev, false)
      r.UpdateArrange()
    end
    return
  end
  if gesture.copy and not gesture.moved then
    -- a Ctrl+click: in or out of the selection
    events.select(gesture.ev, not gesture.ev.sel)
    r.UpdateArrange()
    return
  end
  if gesture.kind == "range" and not gesture.moved then
    -- a click inside the selection: it goes (a razor area too), and the cursor lands there
    tools.clear_selections()
    events.select_only(list, { [gesture.ev] = true })
    r.SetEditCurPos(view.snap(gesture.t0, ui.free()), false, false)
    return
  end
  if gesture.moved then
    if REARRANGES[gesture.kind] then events.auto_crossfade(events.list(events.track())) end
    events.commit(gesture.copied and "Copy events" or ZONE_UNDO[gesture.kind])
  elseif not gesture.ctrl and not gesture.xf then
    -- a click: the edit cursor goes there, the time selection and razor areas go, and of
    -- several selected events, the one clicked stays
    tools.clear_selections()
    events.select_only(list, { [gesture.ev] = true })
    r.SetEditCurPos(view.snap(gesture.t0, ui.free()), false, false)
  end
end

---------------------------------------------------------------------------
-- Drawing
---------------------------------------------------------------------------

-- the header's color: the event's own, else its track's, else the theme's
local function header_color(ev)
  local native = ev.color ~= 0 and ev.color or ev.track_color
  if native == 0 then return ev.sel and C.sel or C.header end
  local cr, cg, cb = r.ColorFromNative(native & 0xFFFFFF)
  local c = { cr / 255, cg / 255, cb / 255 }
  return ev.sel and ui.mix(c, { 1, 1, 1 }, 0.25) or c
end

-- a fade's curve over x0..x1 -- the gain rising from 0 at x0 to 1 at x1 when `rising`
local function draw_fade(x0, x1, top, bottom, shape, dir_in, rising, hot)
  if x1 - x0 < 1 then return end
  local h = bottom - top
  ui.col(hot and C.accent or C.text, hot and 1 or 0.6)
  -- (a point every pixel or two over the visible part: a steep curve stays smooth)
  local a, b = max(x0, view.x0 - 2), min(x1, view.x0 + view.w + 2)
  if b <= a then return end
  local n = max(2, min(2000, ceil((b - a) / 1.5)))
  local px_, py_
  for i = 0, n do
    local x = a + (b - a) * i / n
    local t = (x - x0) / (x1 - x0)
    local y = bottom - fades.gain(shape, dir_in, rising and t or 1 - t) * h
    if px_ then gfx.line(px_, py_, x, y, 1) end
    px_, py_ = x, y
  end
end
-- the part a fade turns down (above its curve), lightly tinted -- drawn under the waveform,
-- so the waveform stays in full view and the curve line says the shape
local function shade_fade(x0, x1, top, bottom, shape, dir_in, rising, fill_top)
  if x1 - x0 < 1 then return end
  fill_top = fill_top or top
  local h = bottom - top
  -- (a column a pixel, each drawn once: translucent triangles overlap at their edges and
  -- leave seams)
  local a, b = floor(max(x0, view.x0)), floor(min(x1, view.x0 + view.w))
  ui.col(C.lane, 0.3)
  for x = a, b - 1 do
    local t = (x + 0.5 - x0) / (x1 - x0)
    local y = floor(bottom - fades.gain(shape, dir_in, rising and t or 1 - t) * h + 0.5)
    if y > fill_top then gfx.rect(x, fill_top, 1, y - fill_top, 1) end
  end
end

-- Draw mode zoomed in to a drawable file: the sample pencil draws the samples, not the waveform
local function pencil_shows(ev)
  if tools.current() ~= "pen" then return false end
  local info = samples.info(ev)
  return info and samples.drawable(ev, info, view) or false
end

local function draw_event(ev, x, y, w, h, hot)
  local wy, wh = y + D.head, h - D.head
  local sel = ev.sel
  rect(x, y, w, h, C.event, ev.mute and 0.5 or 1)
  view.draw_grid(wy, wh, x, x + w, C.grid_event, C.grid_event_bar)
  local head = header_color(ev)
  rect(x, y, w, D.head, head)
  if w > px(30) then
    gfx.setfont(2)
    local ink = (0.299 * head[1] + 0.587 * head[2] + 0.114 * head[3]) > 0.55 and { 0.05, 0.05, 0.05 } or { 0.95, 0.95, 0.95 }
    local gain = ev.vol ~= 1 and string.format("%+.1f dB", db(ev.vol)) or ""
    local gw = gain ~= "" and (gfx.measurestr(gain) + px(10)) or 0
    text(ev.name, x + px(5), y, w - px(10) - gw, D.head, ink, 4, 2)
    if gain ~= "" then text(gain, x + w - gw, y, gw - px(5), D.head, ink, 6, 2) end
  end
  -- (the fades' tint first: the waveform over it)
  local fin_x, fout_x = view.time_x(ev.pos + ev.fade_in), view.time_x(ev.pos + ev.len - ev.fade_out)
  local ftop = fade_top(y)
  shade_fade(x, fin_x, ftop, y + h - 1, ev.fade_in_shape, ev.fade_in_dir, true)
  shade_fade(fout_x, x + w - 1, ftop, y + h - 1, ev.fade_out_shape, -ev.fade_out_dir, false)
  if ev.offline then
    text("offline: " .. (r.GetMediaSourceFileName(ev.source) or ""), x + px(5), wy, w - px(10), wh, C.faint, 4, 2)
  elseif pencil_shows(ev) then
  elseif wave.draw(ev, x, wy, w, wh, ev.mute and C.faint or C.wave, prefs.amp, prefs.split_channels) == false then
    text("reading peaks…", x + px(5), wy, w - px(10), wh, C.faint, 4, 2)
  end
  -- a looped source: where it starts over
  if ev.loop then
    local src_len = r.GetMediaSourceLength(ev.source)
    if src_len > 0 then
      -- (the ones in view: a long event of a short loop has them by the ten thousand; from a mark's
      -- width left of the view, so one reaching in still shows)
      local t0 = math.max(ev.pos, view.x_time(view.x0 - px(6)))
      local t1 = math.min(ev.pos + ev.len, view.x_time(view.x0 + view.w + 1))
      local k = math.floor(events.time_src(ev, t0) / src_len) + 1
      while true do
        local t = events.src_time(ev, k * src_len)
        if t >= t1 then break end
        local lx = floor(view.time_x(t))
        for dy = wy, y + h - 1, px(6) do rect(lx, dy, 1, px(3), C.text, 0.45) end
        rect(lx, wy, px(5), 1, C.text, 0.7)
        k = k + 1
      end
    end
  end
  -- lively: the strip with onsets and beat markers (warp.lua); else the onsets as small
  -- triangles under the header (in every view)
  if prefs.lively and not ev.offline and w > px(20) and event_view.strip then
    warp.draw(ev, x, y, w, h, event_view.strip.ev == ev and event_view.strip.kind, event_view.strip.what)
  elseif not ev.offline and w > px(20) then
    local s = px(3)
    ui.col(C.onset, 0.9)
    for _, o in ipairs(onsets.times(ev, prefs.onset_threshold)) do
      local ox = floor(view.time_x(o.t))
      if ox >= view.x0 and ox <= view.x0 + view.w then gfx.triangle(ox - s, wy, ox + s, wy, ox, wy + s + 1) end
    end
  end
  draw_fade(x, fin_x, ftop, y + h - 1, ev.fade_in_shape, ev.fade_in_dir, true, hot == "fade_in")
  draw_fade(fout_x, x + w - 1, ftop, y + h - 1, ev.fade_out_shape, -ev.fade_out_dir, false, hot == "fade_out")
  -- the fade handles, at the top where the curves start: on every fade there is, and on a
  -- selected or hovered event also where there is none yet (to pull one out)
  local hs = px(4)
  if ev.fade_in > 0 or sel or hot then
    rect(floor(fin_x - hs), ftop, 2 * hs, 2 * hs, hot == "fade_in" and C.accent or C.text)
  end
  if ev.fade_out > 0 or sel or hot then
    rect(floor(fout_x - hs), ftop, 2 * hs, 2 * hs, hot == "fade_out" and C.accent or C.text)
  end
  if hot == "start" then rect(x, y, px(2), h, C.accent) end
  if hot == "end" then rect(x + w - px(2), y, px(2), h, C.accent) end
  local half = wy + floor(wh / 2)
  if hot == "stretch_start" then rect(x, half, px(2), y + h - half, C.accent) end
  if hot == "stretch_end" then rect(x + w - px(2), half, px(2), y + h - half, C.accent) end
  if hot == "gain" then rect(x, wy, w, px(1), C.accent) end
  if hot == "slide" then rect(x, y + h - px(2), w, px(2), C.accent) end
  -- its edges, clear against a neighbor or the lane: a dark line outside, a light one inside
  rect(floor(x), y, 1, h, C.edge_dark)
  rect(floor(x + w) - 1, y, 1, h, C.edge_dark)
  rect(floor(x) + 1, y, 1, h, C.edge_light)
  rect(floor(x + w) - 2, y, 1, h, C.edge_light)
  if sel then
    ui.col(C.accent)
    gfx.rect(floor(x), y, floor(w), h, 0)
  end
end

-- an overlap's two fade curves over both events (the later one shaded its fade-in
-- already), and its edges when the mouse is on it
local function draw_crossfade(a, b, y, h, hot)
  local x0, x1 = view.time_x(b.pos), view.time_x(a.pos + a.len)
  local wy, bottom = y + D.head, y + h - 1
  local top = fade_top(y)
  -- what plays there, stacked (xfade.lua) under the strip (its onsets and markers stay in
  -- view), then the two fade curves over it from the top, and their handles
  -- (in the events' own waveform band, so it runs on from theirs without a step; then the
  -- later event's strip again, its onsets and markers, over the overlap)
  if not a.offline and not b.offline then
    xfade.draw(a, b, wy, y + h, prefs.amp)
    if prefs.lively and event_view.strip then
      local bx, _, bw = box(b, y, h)
      warp.draw(b, bx, y, bw, h, event_view.strip.ev == b and event_view.strip.kind, event_view.strip.what)
    end
  end
  -- (where the two events start and end, faintly: the overlap's own edges)
  rect(floor(x0), wy, 1, h - D.head, C.text, 0.18)
  rect(floor(x1), wy, 1, h - D.head, C.text, 0.18)
  -- (each fade over its own length, which needn't be the overlap's: the curves meet the
  -- events' own where a fade reaches past the overlap)
  local a_end = a.pos + a.len
  draw_fade(view.time_x(a_end - a.fade_out), x1, top, bottom, a.fade_out_shape, -a.fade_out_dir, false, hot ~= nil)
  draw_fade(x0, view.time_x(b.pos + b.fade_in), top, bottom, b.fade_in_shape, b.fade_in_dir, true, hot ~= nil)
  local hs, hv = px(4), event_view.hover or {}
  local function handle(ev, t, zone)
    rect(floor(view.time_x(t) - hs), top, 2 * hs, 2 * hs, (hv.ev == ev and hv.zone == zone) and C.accent or C.text)
  end
  handle(a, a_end - a.fade_out, "fade_out")
  handle(b, b.pos + b.fade_in, "fade_in")
  if hot then
    rect(floor(x0), wy, 1, h - D.head, hot == "xf_len_l" and C.accent or C.text, 0.8)
    rect(floor(x1), wy, 1, h - D.head, hot == "xf_len_r" and C.accent or C.text, 0.8)
  end
end

-- marquee: select the events the dragged range touches
local function marquee(list, gesture, y, h)
  local a, b = min(gesture.x0, M.x), max(gesture.x0, M.x)
  rect(a, y, b - a, h, C.accent, 0.15)
  local t0, t1 = view.x_time(a), view.x_time(b)
  local chosen = {}
  for _, ev in ipairs(list) do
    if (gesture.ctrl and gesture.was[ev]) or (ev.pos < t1 and ev.pos + ev.len > t0) then chosen[ev] = true end
  end
  events.select_only(list, chosen)
end

---------------------------------------------------------------------------
-- Right-click: menus as REAPER's on fades and crossfades; right-drag: a razor edit area
---------------------------------------------------------------------------

local function preset_items(ev, which, desc)
  local out = {}
  local cur = fades.preset(ev["fade_" .. which .. "_shape"], which == "in" and ev.fade_in_dir or -ev.fade_out_dir)
  for _, p in ipairs(fades.PRESETS) do
    out[#out + 1] = { (cur == p and "!" or "") .. p.name, function()
      events.edit(desc, function() events.set_fade_preset(ev, which, p) end)
    end }
  end
  return out
end

local function fade_menu(ev, which)
  local name = which == "in" and "Fade in" or "Fade out"
  local items = { { "#" .. name } }
  for _, it in ipairs(preset_items(ev, which, name .. " shape")) do items[#items + 1] = it end
  local lpf = ev["fade_" .. which .. "_lpf"]
  items[#items + 1] = { "" }
  items[#items + 1] = { (lpf and "!" or "") .. "Low-pass fade (the filter opens / closes with the fade)", function()
    events.edit(name .. ": low-pass", function() events.set_fade_lpf(ev, which, not lpf) end)
  end }
  items[#items + 1] = { "Curve: straight", function()
    events.edit(name .. " curve", function() events.set_fade_dir(ev, which, 0) end)
  end }
  -- (REAPER's editor edits crossfades only: a lone fade has nothing to show there)
  local xa, xb = events.crossfade_with(events.list(events.track()), ev, which)
  if xa then
    items[#items + 1] = { "REAPER's crossfade editor…", function() events.reaper_crossfade_editor(xa, xb) end }
  else
    items[#items + 1] = { "#REAPER's crossfade editor (this fade has no crossfade)" }
  end
  items[#items + 1] = { "Remove " .. name:lower(), function()
    events.edit("Remove " .. name:lower(), function()
      if which == "in" then events.set_fade_in(ev, 0) else events.set_fade_out(ev, 0) end
    end)
  end }
  ui.menu(items)
end

local function crossfade_menu(list, a, b)
  local items = { { ">Both sides" } }
  for _, preset in ipairs(fades.PRESETS) do
    items[#items + 1] = { preset.name, function()
      events.edit("Crossfade shape", function()
        events.set_fade_preset(a, "out", preset)
        events.set_fade_preset(b, "in", preset)
      end)
    end }
  end
  items[#items][1] = "<" .. items[#items][1]
  items[#items + 1] = { ">Fade out (left)" }
  for _, it in ipairs(preset_items(a, "out", "Crossfade: fade-out shape")) do items[#items + 1] = it end
  items[#items][1] = "<" .. items[#items][1]
  items[#items + 1] = { ">Fade in (right)" }
  for _, it in ipairs(preset_items(b, "in", "Crossfade: fade-in shape")) do items[#items + 1] = it end
  items[#items][1] = "<" .. items[#items][1]
  items[#items + 1] = { "" }
  local both = a.fade_out_lpf and b.fade_in_lpf
  items[#items + 1] = { (both and "!" or "") .. "Low-pass crossfade", function()
    events.edit("Crossfade: low-pass", function()
      events.set_fade_lpf(a, "out", not both)
      events.set_fade_lpf(b, "in", not both)
    end)
  end }
  items[#items + 1] = { (a.fade_out_lpf and "!" or "") .. "Low-pass: fade out only", function()
    events.edit("Crossfade: low-pass", function() events.set_fade_lpf(a, "out", not a.fade_out_lpf) end)
  end }
  items[#items + 1] = { (b.fade_in_lpf and "!" or "") .. "Low-pass: fade in only", function()
    events.edit("Crossfade: low-pass", function() events.set_fade_lpf(b, "in", not b.fade_in_lpf) end)
  end }
  items[#items + 1] = { "" }
  items[#items + 1] = { "Edit crossfade here", function() xfedit.open(a, b) end }
  items[#items + 1] = { "REAPER's crossfade editor…", function() events.reaper_crossfade_editor(a, b) end }
  ui.menu(items)
end

-- what a right-click at the mouse is on: "xf", a, b | "fade", ev, which | "event", ev
local function right_target(list, hover_ev)
  local time = view.x_time(M.x)
  for i = 1, #list - 1 do
    local a, b = list[i], list[i + 1]
    if b.pos < a.pos + a.len and time >= b.pos and time <= a.pos + a.len then return "xf", a, b end
  end
  local ev = hover_ev
  if not ev then return nil end
  if ev.fade_in > 0 and time <= ev.pos + ev.fade_in then return "fade", ev, "in" end
  if ev.fade_out > 0 and time >= ev.pos + ev.len - ev.fade_out then return "fade", ev, "out" end
  return "event", ev
end

-- a fade's or a crossfade's menu, for the main loop
function event_view.menu(req, list)
  if req.kind == "xf" then
    crossfade_menu(list, req.a, req.b)
  elseif req.kind == "fade" then fade_menu(req.ev, req.which) end
end

-- the track's razor edit areas over its media (REAPER's P_RAZOREDITS): { t0, t1 }
local function razor_areas(tr)
  local out = {}
  if not tr then return out end
  local _, s = r.GetSetMediaTrackInfo_String(tr, "P_RAZOREDITS", "", false)
  for a, b, guid in (s or ""):gmatch('([%d%.%-e]+) ([%d%.%-e]+) "([^"]*)"') do
    if guid == "" then out[#out + 1] = { tonumber(a), tonumber(b) } end
  end
  return out
end
event_view.razor_areas = razor_areas

-- a razor edit area moved by dt with what is inside it, as REAPER's: the items split at its
-- edges (only exactly what is inside moves); where it lands, what is under it is trimmed away
-- when REAPER trims content behind (its razor option, or its media item editing option)
local function razor_move(tr, start_time, end_time, dt)
  local function items()
    local t = {}
    for i = 0, r.CountTrackMediaItems(tr) - 1 do t[#t + 1] = r.GetTrackMediaItem(tr, i) end
    return t
  end
  local function pos(it) return r.GetMediaItemInfo_Value(it, "D_POSITION"), r.GetMediaItemInfo_Value(it, "D_LENGTH") end
  local function split_at(t, keep)
    for _, it in ipairs(items()) do
      local p, l = pos(it)
      if not (keep and keep[it]) and t > p + 1e-9 and t < p + l - 1e-9 then r.SplitMediaItem(it, t) end
    end
  end
  events.edit("Move razor edit area", function()
    split_at(start_time)
    split_at(end_time)
    local moving, set = {}, {}
    for _, it in ipairs(items()) do
      local p, l = pos(it)
      if p >= start_time - 1e-9 and p + l <= end_time + 1e-9 then
        moving[#moving + 1] = it
        set[it] = true
      end
    end
    local trim = r.GetToggleCommandState(42421) == 1 or r.GetToggleCommandState(41117) == 1
    if trim then
      local d0, d1 = start_time + dt, end_time + dt
      split_at(d0, set)
      split_at(d1, set)
      for _, it in ipairs(items()) do
        local p, l = pos(it)
        if not set[it] and p >= d0 - 1e-9 and p + l <= d1 + 1e-9 then r.DeleteTrackMediaItem(tr, it) end
      end
    end
    for _, it in ipairs(moving) do r.SetMediaItemInfo_Value(it, "D_POSITION", r.GetMediaItemInfo_Value(it, "D_POSITION") + dt) end
    r.GetSetMediaTrackInfo_String(tr, "P_RAZOREDITS", string.format('%.10f %.10f ""', start_time + dt, end_time + dt), true)
  end, -1)
end
event_view.razor_move = razor_move

---------------------------------------------------------------------------
-- The sample pencil (Draw mode, zoomed in to the samples): samples.lua
---------------------------------------------------------------------------

-- the body of an event at y..y+h: below the header and the strip
local function body_of(y, h)
  local top = y + D.head + (prefs.lively and px(warp.STRIP) or 0)
  return top, y + h - top
end

local pencil_cache = {}
local pen_front = nil                  -- the item brought to the front in Draw mode (its header clicked)
-- the visible samples of `ev` (frames from the file, per channel), cached for the view
local function visible_samples(ev, info)
  local x0 = max(view.x0, view.time_x(ev.pos))
  local x1 = min(view.x0 + view.w, view.time_x(ev.pos + ev.len))
  local s0 = events.time_src(ev, view.x_time(x0))
  local s1 = events.time_src(ev, view.x_time(x1))
  local i0, i1 = floor(min(s0, s1) * info.rate) - 1, floor(max(s0, s1) * info.rate) + 2
  local key = table.concat({ info.path, i0, i1 }, ":")
  local c = pencil_cache[ev.take]
  if c and c.key == key then return c end
  local chans, first = samples.read(info, i0, i1)
  c = { key = key, chans = chans, first = first }
  pencil_cache[ev.take] = c
  return c
end

-- the bands of the channels, and a sample's place in its band
local function band(info, top, h, ch)
  local bh = h / info.nch
  return top + (ch - 1) * bh, bh
end
local function sample_x(ev, info, frame) return view.time_x(events.src_time(ev, frame / info.rate)) end

local clipped_line = wave.clipped_line

-- the samples drawn over an event's body: per channel, a line through them, the samples as
-- dots when there is room; `edits`: a stroke's samples so far, drawn in the accent color
local function draw_samples(ev, info, top, h, edits, cover_top)
  local visible = visible_samples(ev, info)
  local x0 = max(view.x0, view.time_x(ev.pos))
  local x1 = min(view.x0 + view.w, view.time_x(ev.pos + ev.len))
  -- (its background from right under the header: nothing of the Event view shows through)
  cover_top = cover_top or top
  rect(x0, cover_top, x1 - x0, top + h - cover_top, C.event, 1)
  local dots = sample_x(ev, info, 1) - sample_x(ev, info, 0) >= px(5)
  for ch = 1, info.nch do
    local by, bh = band(info, top, h, ch)
    local mid, half = by + bh / 2, bh / 2 * 0.9 * prefs.amp      -- (Alt+wheel: the height, as everywhere)
    rect(x0, floor(mid), x1 - x0, 1, C.text, 0.15)
    if ch > 1 then rect(x0, floor(by), x1 - x0, 1, C.border, 1) end
    local values = visible.chans[ch]
    local lx, ly
    for k = 1, #values do
      local frame = visible.first + k - 1
      local v = edits and edits[ch] and edits[ch][frame] or values[k]
      local x = sample_x(ev, info, frame)
      local y = mid - max(-1, min(1, v)) * half
      local edited = edits and edits[ch] and edits[ch][frame] ~= nil
      ui.col(edited and C.accent or C.wave)
      if lx and x >= x0 - 20 and lx <= x1 + 20 then clipped_line(lx, ly, x, y, by, by + bh - 1) end
      if dots and x >= x0 and x <= x1 and y >= by and y <= by + bh - 1 then gfx.circle(x, y, px(2), true, 1) end
      lx, ly = x, y
    end
  end
end

-- the channel under the mouse in an event's body, and the value there (-1..1)
local function pen_at(info, top, h)
  local ch = max(1, min(info.nch, floor((M.y - top) / (h / info.nch)) + 1))
  local by, bh = band(info, top, h, ch)
  return ch, max(-1, min(1, (by + bh / 2 - M.y) / (bh / 2 * 0.9 * prefs.amp)))
end

-- a stroke from the last frame to the mouse: every sample between gets the line's value
local function pen_to(gesture, top, h)
  local ev, info = gesture.ev, gesture.info
  local ch, v = pen_at(info, top, h)
  local frame = floor(events.time_src(ev, view.x_time(M.x)) * info.rate + 0.5)
  local chans = gesture.all and nil or { gesture.ch }
  if gesture.all then
    chans = {}
    for c = 1, info.nch do chans[c] = c end
  end
  local f0, v0 = gesture.last_frame or frame, gesture.last_v or v
  local a, b = min(f0, frame), max(f0, frame)
  for sample_index = a, b do
    local u = b > a and (sample_index - f0) / (frame - f0) or 0
    for _, c in ipairs(chans) do
      gesture.edits[c] = gesture.edits[c] or {}
      gesture.edits[c][sample_index] = v0 + (v - v0) * u
    end
  end
  gesture.last_frame, gesture.last_v = frame, v
end

-- the stroke let go: the file's copy with the samples, the take on it (one undo point)
local function pen_commit(gesture)
  if not next(gesture.edits) then return end
  local path, why = samples.write_copy(gesture.info, gesture.edits)
  if not path then
    r.ShowConsoleMsg("MXS Audio Editor: drawing samples: " .. tostring(why) .. "\n")
    return
  end
  events.edit("Draw samples", function()
    r.SetMediaItemTake_Source(gesture.ev.take, r.PCM_Source_CreateFromFile(path))
  end)
  pencil_cache[gesture.ev.take] = nil
end

-- the lane at y..y+h and its events, for every view. `hot(ev)`: the part of an event to
-- highlight, or nil; `hot_xf(a)`: the part of the crossfade after event `a`, or nil.
function event_view.paint(list, y, h, hot, hot_xf)
  rect(view.x0, y, view.w, h, C.lane)
  view.draw_grid(y, h)
  for _, ev in ipairs(list) do
    local x, ey, w, eh = box(ev, y, h)
    if x + w >= view.x0 and x <= view.x0 + view.w then draw_event(ev, x, ey, w, eh, hot and hot(ev)) end
  end
  -- the overlaps, over the events they join
  for i = 1, #list - 1 do
    local a, b = list[i], list[i + 1]
    if b.pos < a.pos + a.len then draw_crossfade(a, b, y, h, hot_xf and hot_xf(a)) end
  end
end

-- the Event view at y..y+h; returns a context-menu request when an event is right-clicked
function event_view.draw(list, y, h)
  lane.y, lane.h = y, h
  -- the crossfade editor, while it is open, has the lane to itself
  if xfedit.focus then
    local open, req = xfedit.draw(list, y, h)
    if open then return req end
  end
  local gesture = ui.active
  local in_lane = not gesture and ui.inrect(M.x, M.y, view.x0, y, view.w, h)
  local crossfade = in_lane and M.ctrl and M.shift and crossfade_at(list) or nil
  -- what the mouse is over: the topmost event (the later ones are drawn on top)
  local hover_ev, hover_zone
  if in_lane and not crossfade then
    -- (the topmost event -- the later ones are drawn on top -- but where two overlap, either
    -- one's fades: a fade handle first, then a fade -- the curve nearer the mouse)
    local under = {}
    for i = #list, 1, -1 do
      local ev = list[i]
      local x, ey, w, eh = box(ev, y, h)
      if ui.inrect(M.x, M.y, x - 1, ey, w + 2, eh) then under[#under + 1] = { ev = ev, zone = zone(ev, x, ey, w, eh) } end
    end
    -- the fade curve nearest the mouse, in both directions (a steep curve is near sideways
    -- though far up or down), any event's: it takes the mouse within NEAR_CURVE
    local near_ev, near_zone, near_d
    if prefs.reaper_fades then
      local top, bottom = fade_top(y), y + h - 1
      local best = px(NEAR_CURVE)
      local reach = px(NEAR_CURVE) + 1
      for _, ev in ipairs(list) do
        for _, which in ipairs({ "in", "out" }) do
          local len = ev["fade_" .. which]
          if len > 0 then
            local f0 = which == "in" and ev.pos or ev.pos + ev.len - len
            local fx0, fx1 = view.time_x(f0), view.time_x(f0 + len)
            if M.x >= fx0 - reach and M.x <= fx1 + reach and fx1 - fx0 >= 1 then
              local shape = ev["fade_" .. which .. "_shape"]
              local d_in = which == "in" and ev.fade_in_dir or -ev.fade_out_dir
              for x = max(fx0, M.x - reach), min(fx1, M.x + reach), 0.5 do
                local u = (x - fx0) / (fx1 - fx0)
                local cy = bottom - fades.gain(shape, d_in, which == "in" and u or 1 - u) * (bottom - top)
                local d = math.sqrt((x - M.x) ^ 2 + (cy - M.y) ^ 2)
                if d < best then best, near_ev, near_zone, near_d = d, ev, which == "in" and "fade_in_area" or "fade_out_area", d end
              end
            end
          end
        end
      end
    end
    if under[1] then
      local pick = under[1]
      local HANDLE, AREA = { fade_in = true, fade_out = true }, { fade_in_area = true, fade_out_area = true }
      for _, hit in ipairs(under) do
        if HANDLE[hit.zone] then
          pick = hit
          break
        end
      end
      -- (a fade under the mouse beats the other event's body: the earlier event's fade-out
      -- can reach past the later one's fade-in)
      if not HANDLE[pick.zone] and not AREA[pick.zone] then
        for _, u in ipairs(under) do
          if AREA[u.zone] then
            pick = u
            break
          end
        end
      end
      if not HANDLE[pick.zone] and AREA[pick.zone] then
        local top, bottom = fade_top(y), y + h - 1
        local function dist(hit)
          local e, t = hit.ev, view.x_time(M.x)
          local g
          if hit.zone == "fade_in_area" then
            g = fades.gain(e.fade_in_shape, e.fade_in_dir, (t - e.pos) / max(1e-9, e.fade_in))
          else g = fades.gain(e.fade_out_shape, -e.fade_out_dir, (e.pos + e.len - t) / max(1e-9, e.fade_out)) end
          return abs(M.y - (bottom - g * (bottom - top)))
        end
        local best = dist(pick)
        for _, u in ipairs(under) do
          if u ~= pick and AREA[u.zone] then
            local d = dist(u)
            if d < best then pick, best = u, d end
          end
        end
      end
      hover_ev, hover_zone = pick.ev, pick.zone
      -- (right on a curve: that fade -- but a fade handle, an event's edges and the gain
      -- value still come first)
      local KEEP = { fade_in = true, fade_out = true, start = true, ["end"] = true,
        stretch_start = true, stretch_end = true, gain = true }
      if near_ev and not KEEP[pick.zone] and M.y >= fade_top(y) then
        hover_ev, hover_zone = near_ev, near_zone
      end
    elseif near_ev then
      hover_ev, hover_zone = near_ev, near_zone
    end
    -- an overlap's edges (the faint lines: the later event's start, the earlier one's end) can
    -- be dragged -- where no fade is in reach: a fade curve (and a fade handle) comes first, the
    -- curves only meet the lines at their ends
    if hover_zone ~= "fade_in" and hover_zone ~= "fade_out" and M.y >= y + D.head then
      local line, line_d
      for i = 1, #list - 1 do
        local a, b = list[i], list[i + 1]
        if b.pos < a.pos + a.len then
          for _, e in ipairs({ { b.pos, "xf_len_l" }, { a.pos + a.len, "xf_len_r" } }) do
            local d = abs(M.x - view.time_x(e[1]))
            if d <= px(4) and (not line_d or d < line_d) then line, line_d = { a = a, b = b, kind = e[2], line = true }, d end
          end
        end
      end
      if line and not near_d then
        crossfade = line
        hover_ev, hover_zone = nil, nil
      end
    end
  end
  -- inside a razor edit area the area takes the mouse (as REAPER's): drag moves it with
  -- what is in it, a click clears it; a fade handle still comes first
  local razor_hit
  if in_lane and not crossfade and tools.current() ~= "pen" and hover_zone ~= "fade_in" and hover_zone ~= "fade_out" then
    local time = view.x_time(M.x)
    for _, a in ipairs(razor_areas(events.track())) do
      if time >= a[1] and time <= a[2] then razor_hit = a end
    end
  end
  if razor_hit then
    hover_ev, hover_zone = nil, nil
    ui.want_cursor("open")
    ui.status = "Razor edit area: drag to move it with what is in it (Alt / Shift: off the grid) - click: clear it"
    if M.lpress then
      ui.active = { id = "razor_move", s = razor_hit[1], e = razor_hit[2], x0 = M.x, moved = false }
    end
  end
  event_view.hover = { ev = hover_ev, zone = hover_zone }        -- (for the tests)
  event_view.strip = {}
  if hover_zone == "strip" then
    local kind, what = warp.hover(hover_ev)
    event_view.strip = { ev = hover_ev, kind = kind, what = what }
  end
  event_view.paint(list, y, h,
    function(ev)
      if ev == hover_ev then return hover_zone end
      if gesture and gesture.id == "event" and not gesture.xf and gesture.ev == ev then return gesture.kind end
    end,
    function(a)
      if crossfade and crossfade.a == a then return crossfade.kind end
      if gesture and gesture.xf and gesture.xf.a.item == a.item then return gesture.kind end
    end)
  -- the sample pencil: Draw mode over an event's body, zoomed in to its samples
  local pen = tools.current() == "pen" and not crossfade
  local g0 = ui.active
  -- (where events overlap, the one whose header was clicked last is in front -- shown and drawn
  -- on; else the later one, as everywhere)
  local front
  for _, ev in ipairs(list) do
    if ev.item == pen_front then front = ev end
  end
  if tools.current() == "pen" then
    local order = {}
    for _, ev in ipairs(list) do
      if ev ~= front then order[#order + 1] = ev end
    end
    if front then order[#order + 1] = front end
    for _, ev in ipairs(order) do
      local info = samples.info(ev)
      if pencil_shows(ev) and view.time_x(ev.pos + ev.len) >= view.x0 and view.time_x(ev.pos) <= view.x0 + view.w then
        local top, bh = body_of(y, h)
        draw_samples(ev, info, top, bh, g0 and g0.id == "pencil" and g0.ev.item == ev.item and g0.edits, y + D.head)
      end
    end
  end
  -- Draw mode: a click on an event's header brings it to the front (nothing drawn)
  if pen and not g0 and in_lane and M.y < y + D.head then
    local time = view.x_time(M.x)
    local here = {}
    for _, ev in ipairs(list) do
      if time >= ev.pos and time <= ev.pos + ev.len then here[#here + 1] = ev end
    end
    -- (two overlapping: the one not in front now -- the clicked one, else the later -- so
    -- a click swaps them)
    local now = front
    if not now or not (time >= now.pos and time <= now.pos + now.len) then now = here[#here] end
    local under = here[#here]
    for _, ev in ipairs(here) do
      if ev ~= now then under = ev end
    end
    if under and pencil_shows(under) then
      ui.want_cursor("point")
      ui.status = "Draw: click a header to bring that event to the front where events overlap"
      if M.lpress then
        pen_front = under.item
        events.select_only(list, { [under] = true })
        ui.active = { id = "swallow" }
      end
      hover_ev, hover_zone = nil, nil
    end
  end
  -- (the pencil draws on the event in front where the mouse is)
  if pen and front and hover_ev and hover_ev ~= front then
    local time = view.x_time(M.x)
    if time >= front.pos and time <= front.pos + front.len and hover_zone and hover_zone ~= "strip" then
      hover_ev = front
    end
  end
  local pen_took = false
  -- (zoomed out, or not a file the pencil can draw on: the Event view as without it, a hint after)
  local pen_hint
  local BODY = { time = true, move = true, range = true, slide = true, fade_in_area = true, fade_out_area = true }
  if pen and hover_ev and BODY[hover_zone] then
    local info, why = samples.info(hover_ev)
    local top, bh = body_of(y, h)
    if not info then
      pen_hint = "  (Draw: " .. why .. ")"
    elseif not samples.drawable(hover_ev, info, view) then
      pen_hint = "  (Draw: zoom in to the samples to draw them - Ctrl+wheel)"
    else
      pen_took = true
      ui.want_cursor("pen")
      ui.status = "Draw samples: drag over a channel to set its samples - Alt: every channel"
      if M.lpress then
        local ch = pen_at(info, top, bh)
        ui.active = { id = "pencil", ev = hover_ev, info = info, ch = ch, all = M.alt, edits = {} }
        pen_to(ui.active, top, bh)
      end
    end
  end
  gesture = ui.active
  if gesture and gesture.id == "pencil" then
    local top, bh = body_of(y, h)
    ui.want_cursor("pen")
    if M.lb then pen_to(gesture, top, bh) end
    if M.lrel then pen_commit(gesture) end
  end
  -- input (the pencil took it above)
  if pen_took then
    -- (nothing more)
  elseif tools.current() == "eraser" then
    -- the Eraser (the palette, lively editing off): every event the drag passes over goes
    if in_lane then
      ui.status = "Eraser: click or drag over events to delete them"
      if M.lpress then ui.active = { id = "erase", gone = 0 } end
    end
  elseif crossfade then
    ui.want_cursor(zone_cursor(crossfade.kind))
    ui.status = crossfade.line and ((crossfade.kind == "xf_len_l" and "The later event's start" or "The earlier event's end")
      .. ": drag (the fades fit the overlap) - Shift: both ways - Ctrl: the fades as they are - Alt: off the grid")
      or ui.hint(ZONE_TIP[crossfade.kind])
    if M.lpress then press_crossfade(list, crossfade) end
  elseif hover_ev and hover_zone == "strip" then
    if M.lpress then warp.press(list, hover_ev) end
  elseif hover_ev and M.lpress and M.dbl and hover_zone ~= "gain" then
    -- a double-click on an overlap: the crossfade editor on it
    local time = view.x_time(M.x)
    for i = 1, #list - 1 do
      local a, b = list[i], list[i + 1]
      if b.pos < a.pos + a.len and time >= b.pos and time <= a.pos + a.len then
        xfedit.open(a, b)
        ui.active = { id = "swallow" }
      end
    end
    if not ui.active then press(list, hover_ev, hover_zone) end
  elseif hover_ev then
    ui.want_cursor(zone_cursor(hover_zone))
    ui.status = ui.hint(ZONE_TIP[hover_zone] or "")
    -- over an overlap: what the waveform there is
    local time = view.x_time(M.x)
    for i = 1, #list - 1 do
      local a, b = list[i], list[i + 1]
      if b.pos < a.pos + a.len and time >= b.pos and time <= a.pos + a.len then
        ui.status = xfade.hint(a, b) or ui.status
      end
    end
    if M.lpress then press(list, hover_ev, hover_zone) end
  elseif in_lane and not razor_hit then
    ui.status = "Click: edit cursor - drag: select events (Ctrl: add)"
    if M.lpress and not ui.active then
      local was = {}
      for _, ev in ipairs(list) do was[ev] = ev.sel end
      ui.active = { id = "lane", x0 = M.x, ctrl = M.ctrl, was = was }
    end
  end

  -- the razor edit areas over the lane
  local tr = events.track()
  for _, area in ipairs(razor_areas(tr)) do
    local ax, bx = max(view.x0, view.time_x(area[1])), min(view.x0 + view.w, view.time_x(area[2]))
    if bx > ax then
      rect(ax, y, bx - ax, h, C.razor, 0.22)
      rect(floor(ax), y, 1, h, C.razor, 0.8)
      rect(floor(bx), y, 1, h, C.razor, 0.8)
    end
  end
  -- dragging a razor edit area: its new place outlined, moved on the release
  gesture = ui.active
  if gesture and gesture.id == "razor_move" then
    ui.want_cursor("grab")
    if not gesture.moved and abs(M.x - gesture.x0) >= DRAG_PX then gesture.moved = true end
    local free = M.alt or M.shift
    local dt = view.snap(gesture.s + view.x_time(M.x) - view.x_time(gesture.x0), free) - gesture.s
    if gesture.moved then
      local ax, bx = view.time_x(gesture.s + dt), view.time_x(gesture.e + dt)
      rect(ax, y, bx - ax, h, C.razor, 0.18)
      rect(floor(ax), y, 1, h, C.accent, 0.9)
      rect(floor(bx), y, 1, h, C.accent, 0.9)
    end
    if M.lrel then
      if gesture.moved and abs(dt) > 1e-9 and tr then
        razor_move(tr, gesture.s, gesture.e, dt)
      elseif not gesture.moved then
        tools.clear_selections()
        r.SetEditCurPos(view.snap(view.x_time(M.x), ui.free()), false, false)
      end
    end
  end
  -- right-drag: a razor edit area; a right-click: the menu of what is under the mouse
  if in_lane and M.rpress and not ui.active then
    ui.active = { id = "rbtn", button = "right", x0 = M.x, t0 = view.snap(view.x_time(M.x), ui.free()), ev = hover_ev }
  end
  gesture = ui.active
  if gesture and gesture.id == "rbtn" then
    if not gesture.moved and abs(M.x - gesture.x0) >= DRAG_PX then gesture.moved = true end
    if gesture.moved and M.rb and tr then
      local time = view.snap(view.x_time(M.x), ui.free())
      local a, b = min(gesture.t0, time), max(gesture.t0, time)
      if b > a then r.GetSetMediaTrackInfo_String(tr, "P_RAZOREDITS", string.format('%.10f %.10f ""', a, b), true) end
      ui.want_cursor("razor")
      ui.status = "Razor edit area (REAPER's): Delete, Ctrl+X / C / V and REAPER's razor actions work on it"
    end
    if M.rrel then
      if not gesture.moved then
        -- (the menu itself is opened by the main loop once the button is up for good: opened
        -- on the release, the same release could reach it and close it at once)
        local kind, p1, p2 = right_target(list, gesture.ev)
        ui.active = nil
        if kind == "xf" then
          return { kind = "xf", a = p1, b = p2 }
        elseif kind == "fade" then
          return { kind = "fade", ev = p1, which = p2 }
        elseif kind == "event" then return { kind = "event", ev = p1, t = view.x_time(M.x) } end
      else
        r.Undo_OnStateChangeEx2(0, "Razor edit area", 1, -1)
      end
    end
    return
  end
  if pen_hint and ui.status then ui.status = ui.status .. pen_hint end
  warp.drag(list, y, h)
  gesture = ui.active
  if gesture and gesture.id == "erase" then
    if M.lb then
      local time = view.x_time(M.x)
      for i = #list, 1, -1 do
        local ev = list[i]
        if time >= ev.pos and time < ev.pos + ev.len then
          r.DeleteTrackMediaItem(r.GetMediaItem_Track(ev.item), ev.item)
          table.remove(list, i)
          gesture.gone = gesture.gone + 1
          r.UpdateArrange()
          break
        end
      end
    end
    if M.lrel and gesture.gone > 0 then events.commit("Erase events") end
  elseif gesture and gesture.id == "event" then
    if not gesture.moved and (abs(M.x - gesture.x0) >= DRAG_PX or abs(M.y - gesture.y0) >= DRAG_PX) then
      gesture.moved = true
      if gesture.kind == "range" and not gesture.cut then cut_range(list, gesture) end
      if gesture.copy and not gesture.copied then copy_selection(list, gesture) end
      -- a fade's area: a drag moves it as REAPER's modifiers say (moving the crossfade it is
      -- part of is that gesture instead); Alt+drag bends its curve
      if (gesture.kind == "fade_in_area" or gesture.kind == "fade_out_area") and not gesture.fade_mode then
        if M.alt then
          gesture.fade_mode = "curve"
        else gesture.fade_mode, gesture.fade_snaps = fade_behavior() end
        if gesture.fade_mode == "xfade" then
          local xf = crossfade_of(list, gesture.ev, gesture.kind == "fade_in_area" and "in" or "out")
          if xf then
            gesture.kind, gesture.xf, gesture.from = "xf_move", xf, snapshot({ xf.a, xf.b })
            events.select_only(list, { [xf.a] = true, [xf.b] = true })
          else gesture.fade_mode = "len" end
        end
      end
      -- inside a crossfade: a drag moves it, Alt+drag bends its curve
      if gesture.kind == "xf_move" and M.alt then gesture.kind = "xf_curve" end
    end
    ui.want_cursor(gesture.fade_mode == "curve" and "curve" or DRAG_CURSOR[gesture.kind] or ZONE_CURSOR[gesture.kind])
    if gesture.moved and M.lb then apply(gesture) end
    if M.lrel then release(list, gesture) end
  elseif gesture and gesture.id == "lane" then
    if abs(M.x - gesture.x0) >= DRAG_PX then gesture.marquee = true end
    if gesture.marquee and M.lb then marquee(list, gesture, y, h) end
    if M.lrel and not gesture.marquee then
      if not gesture.ctrl then events.select_only(list, {}) end
      tools.clear_time_selection()
      r.SetEditCurPos(view.snap(view.x_time(M.x), ui.free()), false, false)
    end
  end
end

-- keys the Event view takes first: Delete for the selected onsets and beat markers, then the
-- audio inside the razor edit areas (cut out as a time selection's is; REAPER's own delete
-- depends on which of its panes had focus, so it isn't used)
function event_view.key(name, list)
  if xfedit.key(name) then return true end
  if name ~= "Delete" and name ~= "Backspace" then return false end
  if prefs.lively and warp.delete(list) then return true end
  local areas = razor_areas(events.track())
  if #areas == 0 then return false end
  events.edit("Delete razor edit area contents", function()
    for _, area in ipairs(areas) do
      commands.delete_range(events.list(events.track()), area[1], area[2])
    end
    r.Main_OnCommand(42406, 0)          -- Razor edit: Clear all areas
  end, -1)
  return true
end

-- the event under screen point x, y in the lane at y0..y0+h (the topmost), and its box
function event_view.event_at(list, x, y, y0, h)
  if x < view.x0 or x >= view.x0 + view.w then return nil end
  for i = #list, 1, -1 do
    local ev = list[i]
    local ex, ey, w, eh = box(ev, y0, h)
    if ui.inrect(x, y, ex, ey, w, eh) then return ev, ex, ey, w, eh end
  end
end

return event_view
