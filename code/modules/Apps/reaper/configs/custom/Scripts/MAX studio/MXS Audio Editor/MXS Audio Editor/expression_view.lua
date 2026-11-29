-- The expression views, Gain, Pan and Pitch: one value drawn as points over
-- the waveform and applied to the audio before anything else. Each is the take's own
-- REAPER envelope (Volume, Pan, Pitch), made with REAPER's action on the first edit.
--   click a line            a new point there, dragged at once (lively editing; the
--                           ≡ menu turns it off: then a drag moves the line)
--   drag a point            move it, in time on the grid and in value on the value grid
--   Alt+drag a line         move it up / down (lively; else a plain drag)
--   Ctrl+Alt+drag a line    curve it (REAPER's bezier; else Alt+drag); Alt+double-click: straight
--   Alt+click a point       delete it; double-click a point: reset it (Ctrl: always; the
--                           ≡ menu's setting off: delete it), as the MXS Piano Roll's lanes
--   double-click            add a point, dragged at once while the button stays down
--   drag empty space        select the points inside; a click deselects
--   Alt while dragging      off both grids; Shift: fine values, off the value grid (time stays on its grid)
-- Draw mode (B): drag to draw, in steps a grid step wide; Alt: freehand.
-- Keys: Left / Right select the previous / next point (Shift: extend), Alt+Left / Right
-- move the selected points by the grid (Shift: a sixteenth), Up / Down change their value
-- (Shift: fine), Ctrl+A selects all of them, Delete deletes them.
-- The value grid is labeled at the lane's left; on the Pitch view the scale scrolls
-- (drag it) and zooms (wheel over it). Measured in REAPER 7.80: envelope times are take
-- time (before the playback rate), a pan of +1 is hard left, the volume envelope is
-- fader-scaled, and a pitch envelope plays past REAPER's display range ("pitchenvrange").
local r = reaper
local prefs = require("prefs")
local ui = require("ui")
local view = require("timeline")
local events = require("events")
local event_view = require("event_view")
local tools = require("tools")

local floor, max, min, abs, log = math.floor, math.max, math.min, math.abs, math.log
local px, rect, text = ui.px, ui.rect, ui.text
local C, D, M = ui.C, ui.D, ui.M

local GRAB_PX = 5
local SAMPLE_PX = 2            -- the curve is evaluated every this many pixels
local SCALE_W = 40             -- the value scale's width
local PITCH_LIMIT = 96         -- semitones either way

-- the three kinds. `value(raw)` / `raw(value)` convert between the envelope's numbers and
-- what is shown; lo / hi the axis shown (the Pitch view's change: its scale scrolls and
-- zooms); min / max what a point may be; `lines` the value grid (Pitch: worked out from
-- the zoom); `snap` its step; `coarse` / `fine` the Up / Down steps.
local KINDS = {
  gain = {
    label = "Gain", env = "Volume", action = 40693, neutral = 0, lo = -36, hi = 24, min = -150, max = 24,
    snap = 1, coarse = 2.5, fine = 0.5,
    lines = { 24, 12, 6, 0, -6, -12, -18, -24, -36 },
    value = function(raw)
      local a = r.ScaleFromEnvelopeMode(1, raw)
      return a > 0 and 20 * log(a, 10) or -150
    end,
    raw = function(v) return r.ScaleToEnvelopeMode(1, v <= -150 and 0 or 10 ^ (v / 20)) end,
    show = function(v) return v <= -150 and "-inf" or string.format("%+.1f dB", v) end,
    label_of = function(v) return v == 0 and "0" or string.format("%+d", v) end,
  },
  pan = {
    -- shown -100 % left .. +100 % right (REAPER stores +1 as left)
    label = "Pan", env = "Pan", action = 40694, neutral = 0, lo = -1, hi = 1, min = -1, max = 1,
    snap = 0.05, coarse = 0.1, fine = 0.01,
    lines = { 1, 0.5, 0, -0.5, -1 },
    value = function(raw) return -raw end,
    raw = function(v) return -v end,
    show = function(v) return v == 0 and "C" or string.format("%d%% %s", floor(abs(v) * 100 + 0.5), v < 0 and "L" or "R") end,
    label_of = function(v) return v == 0 and "C" or (v > 0 and string.format("R%d", v * 100) or string.format("L%d", -v * 100)) end,
  },
  pitch = {
    label = "Pitch", env = "Pitch", action = 41612, neutral = 0, lo = -24, hi = 24, min = -PITCH_LIMIT, max = PITCH_LIMIT,
    snap = 1, coarse = 1, fine = 0.1, zoomable = true,
    value = function(raw) return raw end,
    raw = function(v) return v end,
    show = function(v) return string.format("%+.2f st", v) end,
    label_of = function(v) return v == 0 and "0" or string.format("%+d", v) end,
  },
}

-- the pitch view's grid: every semitone where they are far enough apart, else every 12 / 6
local function pitch_lines(lo, hi, h)
  local per = h / (hi - lo)
  local step = per >= px(7) and 1 or (per * 6 >= px(14) and 6 or 12)
  local t = {}
  for v = math.ceil(lo / step) * step, hi, step do t[#t + 1] = v end
  return t
end

---------------------------------------------------------------------------
-- The envelope of an event
---------------------------------------------------------------------------

local function envelope(ev, kind) return r.GetTakeEnvelopeByName(ev.take, kind.env) end

-- an envelope can exist and be switched off (REAPER's envelope window: "Active"); then it
-- does nothing to the sound
local function active(env) return select(2, r.GetSetEnvelopeInfo_String(env, "ACTIVE", "", false)) ~= "0" end

-- the envelope to edit: made with REAPER's action (on this event alone) if there isn't one,
-- and switched on if it is off -- an edit to it should be heard
local function make_envelope(ev, kind)
  local env = envelope(ev, kind)
  if env then
    if not active(env) then r.GetSetEnvelopeInfo_String(env, "ACTIVE", "1", true) end
    return env
  end
  local was = {}
  for i = 0, r.CountSelectedMediaItems(0) - 1 do was[#was + 1] = r.GetSelectedMediaItem(0, i) end
  r.SelectAllMediaItems(0, false)
  r.SetMediaItemSelected(ev.item, true)
  r.Main_OnCommand(kind.action, 0)
  r.SetMediaItemSelected(ev.item, false)
  for _, item in ipairs(was) do r.SetMediaItemSelected(item, true) end
  return envelope(ev, kind)
end

-- its points: { i (0-based), t (project time), v (shown value), sel, shape, tension }
local function points(ev, kind, env)
  local list = {}
  if not env then return list end
  for i = 0, r.CountEnvelopePoints(env) - 1 do
    local _, t, raw, shape, tension, sel = r.GetEnvelopePoint(env, i)
    list[#list + 1] = { i = i, take_t = t, t = ev.pos + t / ev.rate, v = kind.value(raw), sel = sel, shape = shape, tension = tension }
  end
  return list
end

local function set_point(env, kind, ev, point, t, v)
  r.SetEnvelopePoint(env, point.i, (t - ev.pos) * ev.rate, kind.raw(v), point.shape, point.tension, point.sel, true)
end

---------------------------------------------------------------------------
-- The view
---------------------------------------------------------------------------

local function new_view(kind)
  local self = {}
  local wave_y, wave_h                -- the value area of the lane, set each frame
  local last_made = nil               -- { t, at }: the point a click on a line just made

  local function y_of(v) return wave_y + (kind.hi - max(kind.lo, min(kind.hi, v))) / (kind.hi - kind.lo) * wave_h end
  local function v_of(y) return kind.hi - (y - wave_y) / wave_h * (kind.hi - kind.lo) end
  local function clamp_value(v) return max(kind.min, min(kind.max, v)) end
  -- the value grid: Alt frees it (and time too); with lively editing Shift frees the value alone
  -- (fine, as the Piano Roll's lanes) while time stays on the grid
  local function snap_value(v)
    local free = ui.free() or (prefs.lively and M.shift) or false
    if prefs.value_snap == free then return clamp_value(v) end
    return clamp_value(floor(v / kind.snap + 0.5) * kind.snap)
  end

  -- the value grid and its labels
  local function draw_grid(x0, w)
    local lo, hi = kind.lo, kind.hi
    local lines = kind.lines or pitch_lines(lo, hi, wave_h)
    gfx.setfont(2)
    for _, v in ipairs(lines) do
      if v >= lo and v <= hi then
        local y = floor(y_of(v))
        rect(x0, y, w, 1, v == kind.neutral and C.grid_event_bar or C.grid_event, v == kind.neutral and 1 or 0.8)
        text(kind.label_of(v), x0 + px(3), y - px(7), px(SCALE_W) - px(6), px(14), C.faint, 4, 2)
      end
    end
  end

  -- the curve of one event, evaluated by REAPER (so every point shape is drawn as it plays)
  local function draw_curve(ev, env, points, hot_p, hot_seg)
    local x0 = max(view.x0, view.time_x(ev.pos))
    local x1 = min(view.x0 + view.w, view.time_x(ev.pos + ev.len))
    if x1 <= x0 then return end
    local lx, ly
    ui.col(hot_seg and C.accent or C.text, env and active(env) and 0.9 or 0.35)
    for x = floor(x0), floor(x1), px(SAMPLE_PX) do
      local v = kind.neutral
      if env then
        local _, raw = r.Envelope_Evaluate(env, (view.x_time(x) - ev.pos) * ev.rate, 0, 0)
        v = kind.value(raw)
      end
      local y = y_of(v)
      if lx then
        -- the area between the curve and the neutral line, lightly filled (a column each step:
        -- triangles leave hairline gaps between them)
        local ny = floor(y_of(kind.neutral))
        local cy = floor((ly + y) / 2)
        rect(lx, min(cy, ny), x - lx, abs(cy - ny), C.accent, 0.12)
        ui.col(hot_seg and C.accent or C.text, env and active(env) and 0.9 or 0.35)
        gfx.line(lx, ly, x, y, 1)
      end
      lx, ly = x, y
    end
    for _, point in ipairs(points) do
      local x = view.time_x(point.t)
      if x >= x0 - 1 and x <= x1 + 1 then
        local y = y_of(point.v)
        local radius = px(3)
        ui.col(point.sel and C.accent or C.text)
        gfx.circle(x, y, radius, point.sel or hot_p == point, 1)
        if hot_p == point and not point.sel then
          ui.col(C.accent)
          gfx.circle(x, y, radius + 1, false, 1)
        end
      end
    end
  end

  -- the point, or the line between two points (where it is drawn: curved ones too), under the mouse
  local function hit(ev, points, env)
    for _, point in ipairs(points) do
      if abs(view.time_x(point.t) - M.x) <= px(GRAB_PX) and abs(y_of(point.v) - M.y) <= px(GRAB_PX) then return point end
    end
    for k = 1, #points - 1 do
      local a, b = points[k], points[k + 1]
      local ax, bx = view.time_x(a.t), view.time_x(b.t)
      if M.x > ax and M.x < bx then
        local _, raw = r.Envelope_Evaluate(env, (view.x_time(M.x) - ev.pos) * ev.rate, 0, 0)
        if abs(y_of(kind.value(raw)) - M.y) <= px(GRAB_PX) then return nil, { a, b } end
      end
    end
  end

  local function select_points(env, points, which)
    for _, point in ipairs(points) do
      local on = which(point)
      if on ~= point.sel then
        point.sel = on
        r.SetEnvelopePoint(env, point.i, nil, nil, nil, nil, on, true)
      end
    end
  end

  local function release(gesture)
    if gesture.moved then
      r.Envelope_SortPoints(gesture.env)
      events.commit(kind.label .. " expression")
    end
  end

  -- the value of `env` at project time t in event ev, as shown
  local function value_at(ev, env, t)
    local _, raw = r.Envelope_Evaluate(env, (t - ev.pos) * ev.rate, 0, 0)
    return kind.value(raw)
  end

  -- Alt+drag a line: the tension of its left point that puts the curve's middle at `want`
  -- (REAPER's bezier isn't straight at tension 0, so the tension is searched for: the middle
  -- moves one way as the tension grows, which way depends on the segment)
  local function curve_to(gesture, want)
    local function mid_at(ten)
      r.SetEnvelopePoint(gesture.env, gesture.a.i, nil, nil, 5, ten, nil, true)
      return value_at(gesture.ev, gesture.env, gesture.mid_t)
    end
    local lo, hi = -1, 1
    local up = mid_at(hi) > mid_at(lo)
    for _ = 1, 24 do
      local mid = (lo + hi) / 2
      if (mid_at(mid) < want) == up then lo = mid else hi = mid end
    end
    mid_at((lo + hi) / 2)
  end

  -- a pen stroke from the last frame's point to the mouse: points between go, one is put at
  -- the mouse (Alt: one per grid step, held until the next -- steps)
  local function pen_to(gesture)
    local ev = gesture.ev
    local time = max(ev.pos, min(ev.pos + ev.len, view.x_time(M.x)))
    local v = snap_value(v_of(M.y))
    if gesture.steps then
      local step = view.grid()
      time = r.TimeMap2_QNToTime(0, floor(r.TimeMap2_timeToQN(0, time) / step) * step)
      time = max(ev.pos, time)
    elseif gesture.last_t and abs(view.time_x(time) - view.time_x(gesture.last_t)) < px(4) then
      return
    end
    if gesture.last_t and abs(time - gesture.last_t) < 1e-9 and gesture.last_v == v then return end
    -- what lay between goes (not the stroke's own last point)
    local a, b = min(gesture.last_t or time, time), max(gesture.last_t or time, time)
    local pts = points(ev, kind, gesture.env)
    for k = #pts, 1, -1 do
      local p = pts[k]
      local own = gesture.last_t and time ~= gesture.last_t and abs(p.t - gesture.last_t) < 1e-9
      if p.t >= a - 1e-9 and p.t <= b + 1e-9 and not own then r.DeleteEnvelopePointEx(gesture.env, -1, p.i) end
    end
    r.InsertEnvelopePoint(gesture.env, (time - ev.pos) * ev.rate, kind.raw(v), gesture.steps and 1 or 0, 0, false, false)
    r.Envelope_SortPoints(gesture.env)
    gesture.last_t, gesture.last_v, gesture.moved = time, v, true
    r.UpdateArrange()
  end

  -- an Eraser drag (the palette) from the last frame's x to the mouse: the points it crossed go
  local function erase_to(gesture, list)
    local a, b = min(gesture.last_x, M.x) - px(GRAB_PX), max(gesture.last_x, M.x) + px(GRAB_PX)
    for _, ev in ipairs(list) do
      local env = envelope(ev, kind)
      if env then
        local pts = points(ev, kind, env)
        for k = #pts, 1, -1 do
          local x = view.time_x(pts[k].t)
          if x >= a and x <= b then
            r.DeleteEnvelopePointEx(env, -1, pts[k].i)
            gesture.moved = true
          end
        end
      end
    end
    gesture.last_x = M.x
    r.UpdateArrange()
  end

  -- while a point is dragged: lines to the grid places it has landed on, and its value
  local function draw_guides(t, v)
    local x, yy = floor(view.time_x(t)), floor(y_of(v))
    rect(view.x0, yy, view.w, 1, C.accent, 0.55)
    rect(x, wave_y, 1, wave_h, C.accent, 0.55)
    local label = kind.show(v)
    gfx.setfont(2)
    local w = gfx.measurestr(label) + px(10)
    local lx = min(view.x0 + view.w - w - px(2), x + px(8))
    local ly = max(wave_y, yy - px(20))
    ui.rrect(lx, ly, w, px(16), px(3), C.panel)
    text(label, lx, ly, w, px(16), C.text, 5, 2)
  end

  function self.draw(list, y, h)
    event_view.paint(list, y, h)
    wave_y, wave_h = y + D.head + px(4), h - D.head - px(8)
    -- the waveform recedes behind the values
    rect(view.x0, y + D.head, view.w, h - D.head, C.lane, 0.45)
    draw_grid(view.x0, view.w)
    local gesture = ui.active
    local in_lane = not gesture and ui.inrect(M.x, M.y, view.x0 + px(SCALE_W), y, view.w - px(SCALE_W), h)
    local on_scale = not gesture and ui.inrect(M.x, M.y, view.x0, y + D.head, px(SCALE_W), h - D.head)
    local hover_ev, hover_p, hover_seg
    for _, ev in ipairs(list) do
      -- (an event out of view is neither drawn nor under the mouse: its points aren't read)
      if min(view.x0 + view.w, view.time_x(ev.pos + ev.len)) > max(view.x0, view.time_x(ev.pos)) then
        local env = envelope(ev, kind)
        local pts = points(ev, kind, env)
        local over = in_lane and M.x >= view.time_x(ev.pos) and M.x < view.time_x(ev.pos + ev.len)
        local point, seg
        if over then
          point, seg = hit(ev, pts, env)
          hover_ev, hover_p, hover_seg = ev, point, seg
        end
        if gesture and gesture.id == "expr" and gesture.ev.item == ev.item then point = gesture.p end
        draw_curve(ev, env, pts, point, seg)
      end
    end
    -- the pitch scale: drag to scroll, wheel to zoom
    if on_scale and kind.zoomable then
      ui.status = kind.label .. " scale: drag to scroll it, wheel to zoom"
      ui.want_cursor("size_ns")
      if M.lpress then ui.active = { id = "scale", y0 = M.y, lo = kind.lo, hi = kind.hi } end
      if M.wheel ~= 0 then
        local v = v_of(M.y)
        local span = max(2, min(kind.max - kind.min, (kind.hi - kind.lo) * 1.15 ^ (-M.wheel / 120)))
        kind.lo = max(kind.min, v - (v - kind.lo) * span / (kind.hi - kind.lo))
        kind.hi = min(kind.max, kind.lo + span)
        M.wheel = 0
      end
    end
    -- input: the Eraser and Draw mode first
    if tools.current() == "eraser" and hover_ev then
      ui.status = kind.label .. " eraser: drag across points to delete them"
      if M.lpress then
        ui.active = { id = "erase_pts", last_x = M.x, moved = false }
        erase_to(ui.active, list)
      end
      hover_ev = nil
    end
    if tools.current() == "pen" and hover_ev then
      ui.want_cursor("pen")
      ui.status = kind.label .. (prefs.lively and " draw: drag to draw, in grid steps (Alt: freehand, off the grids)"
        or " draw: drag to draw, in grid steps (Shift: freehand, off the grids)")
      if M.lpress then
        if not hover_ev.sel then events.select_only(list, { [hover_ev] = true }) end
        local env = make_envelope(hover_ev, kind)
        ui.active = { id = "pen", ev = hover_ev, env = env, steps = prefs.snap and not ui.free(), moved = false }
        pen_to(ui.active)
      end
      hover_ev = nil
    end
    -- what a press on a line does: lively, a click makes a point and Alt moves the line;
    -- else a drag moves it. Curving: Ctrl+Alt (lively) or Alt.
    local curving = prefs.lively and (M.ctrl and M.alt) or (not prefs.lively and M.alt)
    local moving_line = not curving and (not prefs.lively or M.alt)
    if hover_ev then
      local ev = hover_ev
      if hover_p then
        ui.want_cursor("open")
        ui.status = kind.label .. " " .. kind.show(hover_p.v) .. (prefs.lively and ": drag (Alt: off the grids, Shift: fine, Ctrl: in time only) - Alt+click or double-click: delete"
          or ": drag (Shift: off the grids) - double-click: delete")
      elseif hover_seg then
        ui.want_cursor(curving and "curve" or (moving_line and "updown" or "point"))
        if curving then
          ui.status = kind.label .. ": drag to curve the line - Alt+double-click: straight again"
        elseif moving_line then
          ui.status = kind.label .. ": drag the line up / down" .. (prefs.lively and "" or " - Alt+drag: curve it")
        else
          ui.status = kind.label .. ": click for a new point, dragged at once - Alt+drag: the line up / down - Ctrl+Alt+drag: curve it"
        end
      else
        ui.status = kind.label .. ": double-click to add a point - drag to select points - B: draw"
      end
      local env = envelope(ev, kind)
      if env and not active(env) then ui.status = ui.status .. "  (the envelope is off: an edit switches it on)" end
      if M.lpress then
        if not ev.sel then events.select_only(list, { [ev] = true }) end
        -- (Alt+double-click: a curved line straight again; elsewhere a point right there, off
        -- the grids -- as the Piano Roll's lanes)
        if M.dbl and M.alt and hover_seg and (hover_seg[1].shape ~= 0 or abs(hover_seg[1].tension or 0) > 1e-6) then
          events.edit("Straighten " .. kind.label:lower() .. " curve", function()
            r.SetEnvelopePoint(envelope(ev, kind), hover_seg[1].i, nil, nil, 0, 0, nil, false)
          end)
          ui.active = { id = "swallow" }
        elseif M.dbl and not hover_p then
          -- double-click: a point here, dragged at once while the button stays down (one undo
          -- point with its drag)
          local time, v = view.snap(view.x_time(M.x), ui.free()), snap_value(v_of(M.y))
          local env = make_envelope(ev, kind)
          local pts = points(ev, kind, env)
          select_points(env, pts, function() return false end)
          r.InsertEnvelopePoint(env, (time - ev.pos) * ev.rate, kind.raw(v), 0, 0, true, false)
          r.Envelope_SortPoints(env)
          local made
          for _, p in ipairs(points(ev, kind, env)) do
            if p.sel then made = p end
          end
          if made then
            ui.active = { id = "expr", ev = ev, env = env, p = made, x0 = M.x, y0 = M.y, v0 = v, t0 = time,
              from = { { p = made, t = time, v = v } }, moved = true, made = true }
          else
            ui.active = { id = "swallow" }
          end
        elseif hover_seg and curving then
          local env = make_envelope(ev, kind)
          local a, b = hover_seg[1], hover_seg[2]
          local mid_t = (a.t + b.t) / 2
          ui.active = { id = "curve", ev = ev, env = env, a = a, mid_t = mid_t, y0 = M.y,
            mid0 = value_at(ev, env, mid_t), moved = false }
        elseif hover_seg and not moving_line then
          -- lively: a point where the line is, dragged from here (one undo point with its drag)
          local env = make_envelope(ev, kind)
          local time = view.snap(view.x_time(M.x), ui.free())
          local v = value_at(ev, env, time)
          local pts = points(ev, kind, env)
          select_points(env, pts, function() return false end)
          r.InsertEnvelopePoint(env, (time - ev.pos) * ev.rate, kind.raw(v), 0, 0, true, false)
          r.Envelope_SortPoints(env)
          local made
          for _, p in ipairs(points(ev, kind, env)) do
            if p.sel then made = p end
          end
          ui.active = { id = "expr", ev = ev, env = env, p = made, x0 = M.x, y0 = M.y, v0 = v, t0 = time,
            from = { { p = made, t = time, v = v } }, moved = true, made = true }
          last_made = made and { t = made.t, at = r.time_precise() }
        elseif hover_p or hover_seg then
          local env = make_envelope(ev, kind)
          local pts = points(ev, kind, env)
          local grabbed = hover_p and { hover_p } or hover_seg
          -- the selection, as the MXS Piano Roll's lanes: Shift adds an unselected point on the
          -- press, takes a selected one out on the release if it wasn't dragged; else a click
          -- on an unselected point selects it alone (Ctrl: adds)
          local shift_off = false
          if hover_p and prefs.lively and M.shift then
            if hover_p.sel then
              shift_off = true
            else select_points(env, pts, function(p) return p.i == hover_p.i or p.sel end) end
          elseif hover_p and not hover_p.sel then
            select_points(env, pts, function(p) return p.i == hover_p.i or (M.ctrl and p.sel) end)
          end
          -- (the grabbed point as just read, selected now: a press on an unselected point
          -- drags it at once)
          if hover_p then
            for _, point in ipairs(pts) do
              if point.i == hover_p.i then hover_p = point end
            end
          end
          -- the pointer onto the point it grabbed (it then sits exactly under it)
          if hover_p and prefs.lively and r.APIExists("JS_Mouse_SetPosition") then
            local px_, py_ = floor(view.time_x(hover_p.t) + 0.5), floor(y_of(hover_p.v) + 0.5)
            if abs(M.x - px_) >= 1 or abs(M.y - py_) >= 1 then
              local sx, sy = gfx.clienttoscreen(px_, py_)
              r.JS_Mouse_SetPosition(sx, sy)
              M.x, M.y = px_, py_
            end
          end
          local from = {}
          local moving = hover_p and hover_p.sel and pts or grabbed
          for _, p in ipairs(moving) do
            if p.sel or not hover_p then from[#from + 1] = { p = p, t = p.t, v = p.v } end
          end
          ui.active = { id = "expr", ev = ev, env = env, p = hover_p, seg = hover_seg ~= nil, x0 = M.x, y0 = M.y,
            v0 = hover_p and hover_p.v or v_of(M.y), t0 = hover_p and hover_p.t, from = from, moved = false,
            alt_click = prefs.lively and M.alt and not M.shift and hover_p ~= nil, shift_off = shift_off,
            -- (a double-click on a point acts on the release, undragged: pressed twice and
            -- dragged it is a drag; the second click on a point a click just made: nothing)
            dbl = M.dbl and hover_p ~= nil and not (last_made and last_made.t == hover_p.t and r.time_precise() - last_made.at < 0.6),
            vx = M.x, vy = M.y }
        else
          ui.active = { id = "expr_marquee", ev = ev, x0 = M.x, y0 = M.y }
        end
      end
    end
    gesture = ui.active
    if gesture and gesture.id == "pen" then
      ui.want_cursor("pen")
      if M.lb then pen_to(gesture) end
      if M.lrel and gesture.moved then events.commit(kind.label .. " drawn") end
    elseif gesture and gesture.id == "erase_pts" then
      if M.lb then erase_to(gesture, list) end
      if M.lrel and gesture.moved then events.commit("Erase " .. kind.label:lower() .. " points") end
    elseif gesture and gesture.id == "curve" then
      ui.want_cursor("curve")
      if not gesture.moved and abs(M.y - gesture.y0) >= 3 then gesture.moved = true end
      if gesture.moved and M.lb then
        curve_to(gesture, gesture.mid0 + v_of(M.y) - v_of(gesture.y0))
        r.UpdateArrange()
      end
      if M.lrel and gesture.moved then events.commit("Curve " .. kind.label:lower() .. " line") end
    elseif gesture and gesture.id == "expr" then
      if not gesture.moved and (abs(M.x - gesture.x0) >= 3 or abs(M.y - gesture.y0) >= 3) then gesture.moved = true end
      -- where the mouse has moved it, as the MXS Piano Roll's lanes (lively editing):
      --   Shift        the first movement picks the axis; up / down is fine (a tenth, the pointer
      --                hidden and held) and off the value grid, sideways stays on the time grid
      --   Alt+Shift    fine and free both ways
      --   Alt          off the time grid (and the value grid)
      -- with lively editing off: Ctrl fine, Shift off both grids (the first way)
      --   Ctrl         the value locked: in time only (with Shift a tenth as fast and off the
      --                grid, with Alt off the grid)
      local fine = prefs.lively and M.shift
      local lock = prefs.lively and M.ctrl and gesture.p ~= nil
      if lock then
        if gesture.axis ~= "h" then gesture.lock_dv = gesture.dv_last or 0 end
        gesture.axis = "h"
      elseif prefs.lively and M.shift and not M.alt then
        if gesture.axis == "h" and gesture.lock_dv then gesture.axis = nil end
        if not gesture.axis and (abs(M.x - gesture.x0) > px(4) or abs(M.y - gesture.y0) > px(4)) then
          gesture.axis = abs(M.x - gesture.x0) > abs(M.y - gesture.y0) and "h" or "v"
        end
      else gesture.axis = nil end
      if not lock then gesture.lock_dv = nil end
      -- (the drag as a virtual pointer: each frame's movement added, a tenth of it while fine)
      if not gesture.vx then gesture.vx, gesture.vy = gesture.x0, gesture.y0 end
      if M.lb then
        if fine then
          local dy, dx = ui.capture_delta()
          gesture.vy = gesture.vy + dy * 0.1
          gesture.vx = gesture.vx + dx * ((M.alt or lock) and 0.1 or 1)
          gesture.fine = true
        else
          if gesture.fine then
            -- out of a fine drag: the pointer shows again, on the point
            ui.capture_end()
            gesture.fine = false
            if gesture.p and r.APIExists("JS_Mouse_SetPosition") then
              local px_, py_ = floor(view.time_x(gesture.t0 + (gesture.dt_last or 0)) + 0.5), floor(y_of(gesture.v0 + (gesture.dv_last or 0)) + 0.5)
              local sx, sy = gfx.clienttoscreen(px_, py_)
              r.JS_Mouse_SetPosition(sx, sy)
              M.x, M.y = px_, py_
            end
          else
            gesture.vy = gesture.vy + M.dy * (prefs.lively and 1 or (M.ctrl and 0.1 or 1))
            gesture.vx = gesture.vx + M.dx
          end
        end
      end
      -- the grabbed point lands on the grids; the others keep their distance to it
      local delta = (gesture.axis == "h") and (gesture.lock_dv or 0) or (snap_value(gesture.v0 + v_of(gesture.vy) - v_of(gesture.y0)) - gesture.v0)
      local dt = 0
      if gesture.p then
        if gesture.axis == "v" then
          dt = gesture.dt_last or 0
        else
          local free_t = ui.free() or (prefs.lively and M.alt) or (lock and M.shift)
          dt = view.snap(gesture.t0 + view.x_time(gesture.vx) - view.x_time(gesture.x0), free_t) - gesture.t0
        end
      end
      gesture.dt_last, gesture.dv_last = dt, delta
      local ev = gesture.ev
      local lo_t, hi_t = ev.pos, ev.pos + ev.len
      if gesture.moved and M.lb then
        for _, f in ipairs(gesture.from) do
          set_point(gesture.env, kind, ev, f.p, max(lo_t, min(hi_t, f.t + dt)), clamp_value(f.v + delta))
        end
        r.UpdateArrange()
      end
      if gesture.moved and gesture.p then draw_guides(max(lo_t, min(hi_t, gesture.t0 + dt)), clamp_value(gesture.v0 + delta)) end
      if M.lrel then
        if gesture.fine then
          ui.capture_end()
          if gesture.p and r.APIExists("JS_Mouse_SetPosition") then
            local sx, sy = gfx.clienttoscreen(floor(view.time_x(gesture.t0 + dt) + 0.5), floor(y_of(gesture.v0 + delta) + 0.5))
            r.JS_Mouse_SetPosition(sx, sy)
          end
        end
        if gesture.dbl and not gesture.moved then
          -- double-click a point: back to the neutral value (Ctrl: always), or with the setting
          -- off, delete it -- as the MXS Piano Roll's lanes
          if prefs.dbl_reset or M.ctrl then
            events.edit("Reset " .. kind.label:lower() .. " point", function()
              set_point(gesture.env, kind, gesture.ev, gesture.p, gesture.p.t, kind.neutral)
              r.Envelope_SortPoints(gesture.env)
            end)
          else
            events.edit("Delete " .. kind.label:lower() .. " point", function() r.DeleteEnvelopePointEx(gesture.env, -1, gesture.p.i) end)
          end
        elseif gesture.alt_click and not gesture.moved then
          -- Alt+click: the point goes (as in the Piano Roll's lanes)
          events.edit("Delete " .. kind.label:lower() .. " point", function() r.DeleteEnvelopePointEx(gesture.env, -1, gesture.p.i) end)
        elseif gesture.shift_off and not gesture.moved then
          -- Shift+click on a selected point: out of the selection
          r.SetEnvelopePoint(gesture.env, gesture.p.i, nil, nil, nil, nil, false, true)
          r.UpdateArrange()
        elseif gesture.made then
          r.Envelope_SortPoints(gesture.env)
          events.commit("Add " .. kind.label:lower() .. " point")
        else
          release(gesture)
        end
      end
    elseif gesture and gesture.id == "expr_marquee" then
      local a, b = min(gesture.x0, M.x), max(gesture.x0, M.x)
      local top, bot = min(gesture.y0, M.y), max(gesture.y0, M.y)
      rect(a, top, b - a, bot - top, C.accent, 0.15)
      if M.lrel then
        local env = envelope(gesture.ev, kind)
        if env then
          local pts = points(gesture.ev, kind, env)
          local moved = abs(M.x - gesture.x0) >= 3 or abs(M.y - gesture.y0) >= 3
          select_points(env, pts, function(p)
            if not moved then return false end
            local x, yy = view.time_x(p.t), y_of(p.v)
            return x >= a and x <= b and yy >= top and yy <= bot
          end)
        end
        if abs(M.x - gesture.x0) < 3 then r.SetEditCurPos(view.snap(view.x_time(M.x), ui.free()), false, false) end
        r.UpdateArrange()
      end
    elseif gesture and gesture.id == "scale" and M.lb then
      local span = gesture.hi - gesture.lo
      local lo = max(kind.min, min(kind.max - span, gesture.lo + (M.y - gesture.y0) * span / wave_h))
      kind.lo, kind.hi = lo, lo + span
    end
  end

  -- the selected events' points, with the envelope of each
  local function selected_points(list)
    local out = {}
    for _, ev in ipairs(events.selected(list)) do
      local env = envelope(ev, kind)
      for _, p in ipairs(points(ev, kind, env)) do
        out[#out + 1] = { ev = ev, env = env, p = p }
      end
    end
    return out
  end

  -- the Inspector's Point section: the selected points as its targets, and its rows. A
  -- point's position stays between its neighbors (the envelope then needs no sorting).
  function self.point_targets(list)
    local out = {}
    for _, ev in ipairs(events.selected(list)) do
      local env = envelope(ev, kind)
      local pts = points(ev, kind, env)
      for k, point in ipairs(pts) do
        if point.sel then
          out[#out + 1] = { item = tostring(env) .. ":" .. point.i, ev = ev, env = env, p = point,
            lo = pts[k - 1] and pts[k - 1].t or ev.pos, hi = pts[k + 1] and pts[k + 1].t or ev.pos + ev.len }
        end
      end
    end
    return out
  end
  self.point_rows = {
    { id = "pt_pos", label = "Position", kind = "number", step = 0.005,
      show = function(v) return r.format_timestr_pos(v, "", -1) end,
      get = function(q) return q.p.t end,
      set = function(q, t)
        q.p.t = max(q.lo, min(q.hi, t))
        set_point(q.env, kind, q.ev, q.p, q.p.t, q.p.v)
      end,
      parse = function(s) return r.parse_timestr_pos(s, -1) end },
    { id = "pt_value", label = "Value", kind = "number", step = kind.fine * 0.5, reset = kind.neutral,
      show = function(v) return kind.show(v) end,
      get = function(q) return q.p.v end,
      set = function(q, v)
        q.p.v = clamp_value(v)
        set_point(q.env, kind, q.ev, q.p, q.p.t, q.p.v)
      end,
      parse = function(s) return tonumber((s:gsub("[^%d%.%-+]", ""))) end },
  }

  function self.key(name, list)
    local all = selected_points(list)
    local chosen = {}
    for _, q in ipairs(all) do
      if q.p.sel then chosen[#chosen + 1] = q end
    end
    local function each(desc, fn)
      if #chosen == 0 then return true end
      events.edit(desc, function()
        for _, q in ipairs(chosen) do
          if not active(q.env) then r.GetSetEnvelopeInfo_String(q.env, "ACTIVE", "1", true) end
          fn(q)
        end
        for _, q in ipairs(chosen) do r.Envelope_SortPoints(q.env) end
      end)
      return true
    end
    local step = name:find("Shift+", 1, true) and kind.fine or kind.coarse
    if name == "Delete" or name == "Backspace" then
      if #chosen == 0 then return false end
      -- from the last, so the indices still to delete stay right
      events.edit("Delete " .. kind.label:lower() .. " points", function()
        for k = #chosen, 1, -1 do r.DeleteEnvelopePointEx(chosen[k].env, -1, chosen[k].p.i) end
      end)
      return true
    elseif name == "Up" or name == "Shift+Up" or name == "Down" or name == "Shift+Down" then
      local d = name:find("Up", 1, true) and step or -step
      return each(kind.label .. " points", function(q) set_point(q.env, kind, q.ev, q.p, q.p.t, clamp_value(q.p.v + d)) end)
    elseif name == "Alt+Left" or name == "Alt+Right" or name == "Alt+Shift+Left" or name == "Alt+Shift+Right" then
      local steps = (name:find("Left", 1, true) and -1 or 1) * (name:find("Shift", 1, true) and 1 / 16 or 1)
      return each("Move " .. kind.label:lower() .. " points", function(q)
        local t = r.TimeMap2_QNToTime(0, r.TimeMap2_timeToQN(0, q.p.t) + steps * view.grid())
        set_point(q.env, kind, q.ev, q.p, max(q.ev.pos, min(q.ev.pos + q.ev.len, t)), q.p.v)
      end)
    elseif name == "Ctrl+A" then
      if #all == 0 then return false end
      for _, q in ipairs(all) do
        q.p.sel = true
        r.SetEnvelopePoint(q.env, q.p.i, nil, nil, nil, nil, true, true)
      end
      r.UpdateArrange()
      return true
    elseif name == "Left" or name == "Right" or name == "Shift+Left" or name == "Shift+Right" then
      if #all == 0 then return false end
      local dir = name:find("Right", 1, true) and 1 or -1
      local first, last
      for k, q in ipairs(all) do
        if q.p.sel then
          first = first or k
          last = k
        end
      end
      local k = first and (dir > 0 and last + 1 or first - 1) or (dir > 0 and 1 or #all)
      local target = all[k]
      if not target then return true end
      local extend = name:find("Shift", 1, true) ~= nil
      for _, entry in ipairs(all) do
        local on = entry == target or (extend and entry.p.sel)
        if on ~= entry.p.sel then
          entry.p.sel = on
          r.SetEnvelopePoint(entry.env, entry.p.i, nil, nil, nil, nil, on, true)
        end
      end
      r.UpdateArrange()
      return true
    end
    return false
  end

  return self
end

local expression_view = {}
for id, kind in pairs(KINDS) do expression_view[id] = new_view(kind) end
return expression_view
