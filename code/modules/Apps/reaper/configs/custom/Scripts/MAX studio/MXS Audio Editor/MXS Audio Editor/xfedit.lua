-- The crossfade editor, in the editor's own lane (REAPER's crossfade editor is a button
-- away): the two events stacked -- the earlier one above with its fade-out, the later one
-- below with its fade-in -- each drawn as it plays there, and every part of the crossfade
-- in reach:
--   a fade's inner end (square)      drag: that fade's length alone
--   an event's edge (the overlap)    drag: the overlap's length on that side
--   a fade's curve (round handle,    drag anywhere: the curve runs through the mouse -- up /
--   or anywhere on the line)         down and sideways, the handle with it (REAPER's handle
--                                    moves both ways too; here the curve meets the pointer)
--   the strip between the lanes      drag: the whole crossfade, both edges with it; it shows
--                                    how the two line up in phase there (as REAPER's
--                                    editor does): green in phase, red canceling
--   Link                             a curve or a length changed on one side changes the
--                                    other to match (mirrored)
--   Equal power / Equal gain, each side's shape, low-pass per side, Preview (plays across
--   it), REAPER's crossfade editor, Done (or Esc, or a click outside)
-- Every drag is one undo point; nothing snaps to the grid (as in REAPER's crossfade editor).
local r = reaper
local ui = require("ui")
local prefs = require("prefs")
local view = require("timeline")
local events = require("events")
local fades = require("fades")
local xfade = require("xfade")

local floor, max, min, abs = math.floor, math.max, math.min, math.abs
local px, rect, text = ui.px, ui.rect, ui.text
local C, M = ui.C, ui.M

local xfedit = { focus = nil }      -- focus: { a = item, b = item } while editing

local GRAB = 6
local preview = nil                 -- { stop = time } while previewing
-- where each curve's handle sits along its fade (0..1, left to right); it follows a drag
local ball = { out = 0.5, ["in"] = 0.5 }

-- the two events of the focused crossfade, read fresh; nil when it is gone
local function pair(list)
  local focused = xfedit.focus
  if not focused then return nil end
  local a, b
  for _, ev in ipairs(list) do
    if ev.item == focused.a then a = ev elseif ev.item == focused.b then b = ev end
  end
  if not (a and b) or b.pos >= a.pos + a.len then return nil end
  return a, b
end

-- How the two events line up in phase across the overlap: per block, the correlation of
-- what each plays there (its take's audio, the fades left out -- the fades only scale it),
-- channels summed. +1: the same waveform (they add up), 0: unrelated, -1: opposed (they
-- cancel). Read again when the events change; while dragging at most every PHASE_EVERY.
local PHASE_EVERY = 0.06
local PHASE_MAX = 400000          -- samples read per side at most (a long overlap: a lower rate)
local phase_cache = nil
local function phase(a, b, blocks)
  local t0, t1 = b.pos, a.pos + a.len
  -- (what the phase depends on: where the two are and what they play -- not their fades. While a fade is dragged
  -- nothing here changes, so nothing is read again; else any change to the project reads it again)
  local base = table.concat({ a.pos, a.len, a.offs, a.rate, tostring(a.invert), b.pos, b.len, b.offs, b.rate,
    tostring(b.invert), tostring(a.source), tostring(b.source), blocks }, ":")
  local key = base .. ":" .. r.GetProjectStateChangeCount(0)
  local cached = phase_cache
  if cached and (cached.key == key or (ui.active and (cached.base == base or r.time_precise() - cached.at < PHASE_EVERY))) then
    return cached
  end
  if a.offline or b.offline or t1 <= t0 or blocks < 1 then return nil end
  local sr = floor(r.GetMediaSourceSampleRate(a.source) * a.rate + 0.5)
  if sr < 1 then return nil end
  local n = floor((t1 - t0) * sr)
  if n > PHASE_MAX then
    sr = max(1, floor(sr * PHASE_MAX / n))
    n = floor((t1 - t0) * sr)
  end
  if n < blocks * 4 then blocks = max(1, floor(n / 4)) end
  if n < 4 then return nil end
  local function read(ev)
    local nch = max(1, min(8, floor(r.GetMediaSourceNumChannels(ev.source))))
    local acc = r.CreateTakeAudioAccessor(ev.take)
    local buf = r.new_array(n * nch)
    r.GetAudioAccessorSamples(acc, sr, nch, t0 - ev.pos, n, buf)
    r.DestroyAudioAccessor(acc)
    local samples, out = buf.table(), {}
    -- (the accessor leaves the take's polarity out)
    local sign = ev.invert and -1 or 1
    for i = 1, n do
      local v = 0
      for ch = 1, nch do v = v + samples[(i - 1) * nch + ch] end
      out[i] = v * sign
    end
    return out
  end
  local xa, xb = read(a), read(b)
  local per = n / blocks
  local corr = {}
  local sxy, sxx, syy = 0, 0, 0
  for k = 1, blocks do
    local bxy, bxx, byy = 0, 0, 0
    for i = floor((k - 1) * per) + 1, floor(k * per) do
      local x, y = xa[i], xb[i]
      bxy, bxx, byy = bxy + x * y, bxx + x * x, byy + y * y
    end
    corr[k] = (bxx > 1e-12 and byy > 1e-12) and bxy / math.sqrt(bxx * byy) or nil
    sxy, sxx, syy = sxy + bxy, sxx + bxx, syy + byy
  end
  cached = { key = key, base = base, at = r.time_precise(), corr = corr,
    total = (sxx > 1e-12 and syy > 1e-12) and sxy / math.sqrt(sxx * syy) or nil }
  phase_cache = cached
  return cached
end
-- a correlation's color: green in phase, yellow unrelated, red opposed
local function phase_color(v)
  if v >= 0 then return { 0.95 - 0.6 * v, 0.8, 0.3 } end
  return { 0.95, 0.8 + 0.6 * v, 0.3 }
end
xfedit.phase = phase                -- (for the tests)

-- open it on the crossfade of a and b: the view on it with some room either side
function xfedit.open(a, b)
  xfedit.focus = { a = a.item, b = b.item }
  ball.out, ball["in"] = 0.5, 0.5
  local t0, t1 = b.pos, a.pos + a.len
  local pad = max((t1 - t0) * 0.6, 0.05)
  view.fit(t0 - pad, t1 + pad)
end
function xfedit.close()
  xfedit.focus = nil
  if preview then
    r.OnStopButton()
    preview = nil
  end
end

-- the fade's gain at u (0..1 along it, rising for a fade-in)
local function gain_in(ev) return function(u) return fades.gain(ev.fade_in_shape, ev.fade_in_dir, u) end end
local function gain_out(ev) return function(u) return fades.gain(ev.fade_out_shape, -ev.fade_out_dir, u) end end

-- a fade's curve over x0..x1 in the lane top..top+h: rising (fade-in) or falling
local function curve(x0, x1, top, h, gain_fn, rising, hot)
  if x1 - x0 < 1 then return end
  ui.col(hot and C.accent or C.text, hot and 1 or 0.8)
  local lx, ly
  -- (a point every pixel or two over the visible part: a steep curve stays smooth)
  local a, b = max(x0, view.x0 - 2), min(x1, view.x0 + view.w + 2)
  if b <= a then return end
  local n = max(2, min(2000, math.ceil((b - a) / 1.5)))
  for i = 0, n do
    local x = a + (b - a) * i / n
    local u = (x - x0) / (x1 - x0)
    local y = top + h - gain_fn(rising and u or 1 - u) * h
    if lx then gfx.line(lx, ly, x, y, 1) end
    lx, ly = x, y
  end
end

local solve_dir = fades.solve

local function button(id, x, y, label, on, tip)
  gfx.setfont(2)
  local w = gfx.measurestr(label) + px(14)
  local hit = ui.button("xfe:" .. id, x, y, w, px(20), label, on, tip)
  return hit, x + w + px(3)
end

local function shape_menu(ev, which, desc)
  local items = {}
  local cur = fades.preset(ev["fade_" .. which .. "_shape"], which == "in" and ev.fade_in_dir or -ev.fade_out_dir)
  for _, p in ipairs(fades.PRESETS) do
    items[#items + 1] = { (cur == p and "!" or "") .. p.name, function()
      events.edit(desc, function() events.set_fade_preset(ev, which, p) end)
    end }
  end
  ui.menu(items)
end

-- the editor at y..y+h (the lane); returns true while it is open (the Event view then draws nothing else)
function xfedit.draw(list, y, h)
  local a, b = pair(list)
  if not a then
    xfedit.close()
    return false
  end
  if preview and (r.GetPlayState() & 1 == 0 or r.GetPlayPosition() > preview.stop) then
    if r.GetPlayState() & 1 == 1 then r.OnStopButton() end
    preview = nil
  end
  local x0, x1 = view.x0, view.x0 + view.w
  rect(x0, y, view.w, h, C.lane)
  view.draw_grid(y, h)
  -- the bar
  local bar_h = px(26)
  rect(x0, y, view.w, bar_h, C.panel)
  local bx, by = x0 + px(6), y + px(3)
  local hit
  hit, bx = button("done", bx, by, "Done", false, "Back to the events (Esc)")
  if hit then
    xfedit.close()
    return false
  end
  hit, bx = button("link", bx, by, "Link", prefs.xf_link, "Link: a curve or length changed on one side changes the other to match")
  if hit then prefs.set("xf_link", not prefs.xf_link) end
  bx = bx + px(6)
  hit, bx = button("power", bx, by, "Equal power", false, "Both sides: equal power (REAPER's crossfade shape)")
  if hit then
    events.edit("Crossfade: equal power", function()
      events.set_fade_preset(a, "out", fades.PRESETS[8])
      events.set_fade_preset(b, "in", fades.PRESETS[8])
    end)
  end
  hit, bx = button("gain", bx, by, "Equal gain", false, "Both sides: linear (equal gain)")
  if hit then
    events.edit("Crossfade: equal gain", function()
      events.set_fade_preset(a, "out", fades.PRESETS[1])
      events.set_fade_preset(b, "in", fades.PRESETS[1])
    end)
  end
  bx = bx + px(6)
  local pa = fades.preset(a.fade_out_shape, -a.fade_out_dir)
  hit, bx = button("outshape", bx, by, "Out: " .. (pa and pa.name or "custom"), false, "The fade-out's shape")
  if hit then shape_menu(a, "out", "Crossfade: fade-out shape") end
  local pb = fades.preset(b.fade_in_shape, b.fade_in_dir)
  hit, bx = button("inshape", bx, by, "In: " .. (pb and pb.name or "custom"), false, "The fade-in's shape")
  if hit then shape_menu(b, "in", "Crossfade: fade-in shape") end
  bx = bx + px(6)
  hit, bx = button("lpfout", bx, by, "Low-pass out", a.fade_out_lpf, "The filter closes as the earlier event fades out (REAPER's low-pass fade)")
  if hit then events.edit("Crossfade: low-pass", function() events.set_fade_lpf(a, "out", not a.fade_out_lpf) end) end
  hit, bx = button("lpfin", bx, by, "Low-pass in", b.fade_in_lpf, "The filter opens as the later event fades in")
  if hit then events.edit("Crossfade: low-pass", function() events.set_fade_lpf(b, "in", not b.fade_in_lpf) end) end
  bx = bx + px(6)
  hit, bx = button("preview", bx, by, preview and "Stop" or "Preview", preview ~= nil, "Play across the crossfade")
  if hit then
    if preview then
      r.OnStopButton()
      preview = nil
    else
      local t0, t1 = b.pos, a.pos + a.len
      local pad = max(0.5, (t1 - t0) * 0.5)
      r.SetEditCurPos(t0 - pad, false, false)
      r.OnPlayButton()
      preview = { stop = t1 + pad }
    end
  end
  hit, bx = button("reaper", bx, by, "REAPER's editor…", false, "REAPER's own crossfade editor")
  if hit then
    events.reaper_crossfade_editor(a, b)
  end

  -- the lanes
  local top = y + bar_h + px(4)
  local mid_h = px(14)
  local lane_h = floor((y + h - top - mid_h) / 2)
  local top2 = top + lane_h + mid_h
  rect(x0, top, view.w, lane_h, C.event, 0.6)
  rect(x0, top2, view.w, lane_h, C.event, 0.6)
  xfade.lanes(a, b, x0, x1, top, lane_h, top2, lane_h, prefs.amp)
  local a_end, xa = a.pos + a.len, view.time_x(a.pos + a.len)
  local xb = view.time_x(b.pos)
  local xfo = view.time_x(a_end - a.fade_out)          -- where the fade-out starts
  local xfi = view.time_x(b.pos + b.fade_in)           -- where the fade-in ends
  -- the overlap, and the strip to move it by
  rect(xb, top, xa - xb, top2 + lane_h - top, C.accent, 0.06)
  rect(xb, top + lane_h, xa - xb, mid_h, C.accent, 0.35)
  -- (behind it: how they line up in phase, block by block)
  local sx0, sx1 = max(xb, x0), min(xa, x1)
  local ph = sx1 - sx0 >= 2 and phase(a, b, max(1, min(400, floor((xa - xb) / px(3))))) or nil
  if ph then
    local nb = #ph.corr
    for k = 1, nb do
      local v = ph.corr[k]
      local bx0, bx1 = xb + (xa - xb) * (k - 1) / nb, xb + (xa - xb) * k / nb
      if v and bx1 > sx0 and bx0 < sx1 then
        local h = max(1, floor((mid_h - 2) * abs(v)))
        rect(floor(bx0), top + lane_h + mid_h - 1 - h, max(1, floor(bx1) - floor(bx0)), h, phase_color(v), 0.75)
      end
    end
  end

  -- what the mouse is on
  local gesture = ui.active
  local hot
  if not gesture and ui.inrect(M.x, M.y, x0, top, view.w, top2 + lane_h - top) then
    local function near_x(x) return abs(M.x - x) <= px(GRAB) end
    local in_top = M.y >= top and M.y < top + lane_h
    local in_bot = M.y >= top2 and M.y < top2 + lane_h
    local bo = { xfo + (xa - xfo) * ball.out, top + lane_h - gain_out(a)(1 - ball.out) * lane_h }
    local bi = { xb + (xfi - xb) * ball["in"], top2 + lane_h - gain_in(b)(ball["in"]) * lane_h }
    -- (on a curve's line at the mouse's x)
    local function on_out()
      return xa - xfo > 1 and M.x > xfo and M.x < xa
      and abs(M.y - (top + lane_h - gain_out(a)(1 - (M.x - xfo) / (xa - xfo)) * lane_h)) <= px(GRAB)
    end
    local function on_in()
      return xfi - xb > 1 and M.x > xb and M.x < xfi
      and abs(M.y - (top2 + lane_h - gain_in(b)((M.x - xb) / (xfi - xb)) * lane_h)) <= px(GRAB)
    end
    if in_top and abs(M.x - bo[1]) <= px(GRAB) and abs(M.y - bo[2]) <= px(GRAB) then
      hot = "a_curve"
    elseif in_bot and abs(M.x - bi[1]) <= px(GRAB) and abs(M.y - bi[2]) <= px(GRAB) then
      hot = "b_curve"
    elseif in_top and near_x(xfo) then
      hot = "a_len"
    elseif in_bot and near_x(xfi) then
      hot = "b_len"
    elseif in_top and near_x(xa) then
      hot = "a_end"
    elseif in_bot and near_x(xb) then
      hot = "b_start"
    elseif in_top and on_out() then
      hot = "a_curve"
    elseif in_bot and on_in() then
      hot = "b_curve"
    elseif M.y >= top + lane_h and M.y < top2 and M.x >= xb and M.x <= xa then
      hot = "move"
    end
  end
  local active_kind = gesture and gesture.id == "xfe" and gesture.kind
  local lit = hot or active_kind
  -- the curves and the handles
  curve(xfo, xa, top, lane_h, gain_out(a), false, lit == "a_curve" or lit == "a_len")
  curve(xb, xfi, top2, lane_h, gain_in(b), true, lit == "b_curve" or lit == "b_len")
  -- (where each event starts and ends, faintly over both lanes; the edges to drag, each in its lane)
  for _, t in ipairs({ a.pos, a.pos + a.len, b.pos, b.pos + b.len }) do
    local lx = floor(view.time_x(t))
    if lx >= x0 and lx < x1 then rect(lx, top, 1, top2 + lane_h - top, C.text, 0.18) end
  end
  rect(floor(xa), top, 1, lane_h, lit == "a_end" and C.accent or C.edge_light)
  rect(floor(xb), top2, 1, lane_h, lit == "b_start" and C.accent or C.edge_light)
  local size = px(4)
  ui.col(lit == "a_len" and C.accent or C.text)
  gfx.rect(floor(xfo) - size, top, 2 * size, 2 * size, 1)
  ui.col(lit == "b_len" and C.accent or C.text)
  gfx.rect(floor(xfi) - size, top2, 2 * size, 2 * size, 1)
  ui.col(lit == "a_curve" and C.accent or C.xf_out)
  gfx.circle(xfo + (xa - xfo) * ball.out, top + lane_h - gain_out(a)(1 - ball.out) * lane_h, px(5), true, 1)
  ui.col(lit == "b_curve" and C.accent or C.xf_in)
  gfx.circle(xb + (xfi - xb) * ball["in"], top2 + lane_h - gain_in(b)(ball["in"]) * lane_h, px(5), true, 1)
  gfx.setfont(2)
  text(string.format("fade-out %.3f s", a.fade_out), x0 + px(6), top + px(2), px(160), px(14), C.faint, 4, 2)
  text(string.format("fade-in %.3f s", b.fade_in), x0 + px(6), top2 + px(2), px(160), px(14), C.faint, 4, 2)
  local label = string.format("overlap %.3f s", a_end - b.pos)
  if ph and ph.total then label = label .. string.format("  ·  phase %+.2f", ph.total) end
  gfx.setfont(2)
  local lw = min(gfx.measurestr(label) + px(8), max(0, xa - xb))
  rect(max(xb, x0), top + lane_h + 1, lw, mid_h - 2, C.panel, 0.85)
  text(label, max(xb, x0) + px(4), top + lane_h, max(px(10), xa - xb - px(8)), mid_h, C.text, 4, 2)

  local CURSOR = { a_curve = "curve", b_curve = "curve", a_len = "fade_out", b_len = "fade_in",
    a_end = "edge_r", b_start = "edge_l", move = "xfade", a_body = "grab", b_body = "grab" }
  local TIP = {
    a_curve = "Fade-out curve: drag anywhere on it, any direction (it runs through the mouse) - Alt: this side alone",
    b_curve = "Fade-in curve: drag anywhere on it, any direction (it runs through the mouse) - Alt: this side alone",
    a_len = "Fade-out length: drag - Shift: the fade-in moves by as much - Alt: this side alone",
    b_len = "Fade-in length: drag - Shift: the fade-out moves by as much - Alt: this side alone",
    a_end = "The earlier event's end: drag (fades fit the overlap) - Shift: both ways, centered - Alt: fades left as they are",
    b_start = "The later event's start: drag (fades fit the overlap) - Shift: both ways, centered - Alt: fades left as they are",
    a_body = "Move the earlier event: drag", b_body = "Move the later event: drag",
    move = "The crossfade: drag to move it - its color: how the two line up in phase (green: in phase, red: canceling)" }
  if hot then
    ui.want_cursor(CURSOR[hot])
    ui.status = TIP[hot] .. (prefs.xf_link and "  (linked)" or "")
    if M.lpress then
      ui.active = { id = "xfe", kind = hot, x0 = M.x, y0 = M.y, a = { pos = a.pos, len = a.len, fade_out = a.fade_out },
        b = { pos = b.pos, len = b.len, fade_in = b.fade_in, offs = b.offs }, moved = false }
    end
  elseif not gesture and ui.inrect(M.x, M.y, x0, top, view.w, top2 + lane_h - top) then
    ui.status = "Crossfade editor: drag the handles - Link mirrors the other side - Esc or Done: back"
    -- a lane: a click puts the edit cursor there, a drag moves that event (as REAPER's
    -- crossfade editor); Done or Esc go back
    local lane = (M.y >= top and M.y < top + lane_h) and "a_body" or ((M.y >= top2 and M.y < top2 + lane_h) and "b_body" or nil)
    if lane then
      ui.status = (lane == "a_body" and "The earlier event" or "The later event") .. ": drag to move it - click: the edit cursor here - Esc or Done: back"
      ui.want_cursor("open")
      if M.lpress then
        local ov = a.pos + a.len - b.pos
        ui.active = { id = "xfe", kind = lane, x0 = M.x, y0 = M.y, a = { pos = a.pos, len = a.len, fade_out = a.fade_out },
          b = { pos = b.pos, len = b.len, fade_in = b.fade_in, offs = b.offs }, moved = false,
          covered = abs(a.fade_out - ov) < 1e-6 and abs(b.fade_in - ov) < 1e-6 }
      end
    end
  end
  -- right-click: the upper lane its fade-out's menu, the lower its fade-in's, else the
  -- crossfade's (low-pass, shapes, ...)
  if not ui.active and M.rpress and ui.inrect(M.x, M.y, x0, top, view.w, top2 + lane_h - top) then
    ui.active = { id = "xfe_menu", button = "right" }
  end
  gesture = ui.active
  if gesture and gesture.id == "xfe_menu" then
    if M.rrel then
      ui.active = nil
      if M.y >= top and M.y < top + lane_h then return true, { kind = "fade", ev = a, which = "out" } end
      if M.y >= top2 and M.y < top2 + lane_h then return true, { kind = "fade", ev = b, which = "in" } end
      return true, { kind = "xf", a = a, b = b }
    end
    return true
  end
  if gesture and gesture.id == "xfe" then
    ui.want_cursor(CURSOR[gesture.kind])
    if not gesture.moved and (abs(M.x - gesture.x0) >= 3 or abs(M.y - gesture.y0) >= 3) then gesture.moved = true end
    if gesture.moved and M.lb then
      local time = view.x_time(M.x)          -- (no grid here, as in REAPER's crossfade editor)
      local k = gesture.kind
      local link = prefs.xf_link and not M.alt              -- (Alt: this side alone)
      if k == "a_curve" or k == "b_curve" then
        -- the curve through the mouse: where along the fade (the handle goes there) and how high
        local want = max(0.001, min(0.999, ((k == "a_curve" and top or top2) + lane_h - M.y) / lane_h))
        local fraction
        if k == "a_curve" then
          fraction = xa - xfo > 1 and (M.x - xfo) / (xa - xfo) or 0.5
        else fraction = xfi - xb > 1 and (M.x - xb) / (xfi - xb) or 0.5 end
        fraction = max(0.02, min(0.98, fraction))
        local shape = k == "a_curve" and a.fade_out_shape or b.fade_in_shape
        -- (the fade-out falls: its fade-in-sense curve read from the other end)
        local direction = solve_dir(shape, want, k == "a_curve" and 1 - fraction or fraction)
        if k == "a_curve" then
          ball.out = fraction
          if link then ball["in"] = 1 - fraction end
        else
          ball["in"] = fraction
          if link then ball.out = 1 - fraction end
        end
        if k == "a_curve" then
          events.set_fade_shape(a, "out", shape)
          events.set_fade_dir(a, "out", -direction)
          if link then
            events.set_fade_shape(b, "in", shape)
            events.set_fade_dir(b, "in", direction)
          end
        else
          events.set_fade_shape(b, "in", shape)
          events.set_fade_dir(b, "in", direction)
          if link then
            events.set_fade_shape(a, "out", shape)
            events.set_fade_dir(a, "out", -direction)
          end
        end
      elseif k == "a_len" then
        local len = max(0, gesture.a.pos + gesture.a.len - time)
        events.set_fade_out(a, len)
        -- (linked: the other the same length; Shift: the other moved by as much)
        if M.shift then
          events.set_fade_in(b, max(0, gesture.b.fade_in + len - gesture.a.fade_out))
        elseif link then events.set_fade_in(b, len) end
      elseif k == "b_len" then
        local len = max(0, time - gesture.b.pos)
        events.set_fade_in(b, len)
        if M.shift then
          events.set_fade_out(a, max(0, gesture.a.fade_out + len - gesture.b.fade_in))
        elseif link then events.set_fade_out(a, len) end
      elseif k == "a_end" or k == "b_start" then
        -- an edge moves alone; with Shift the other mirrors it (the overlap grows or shrinks
        -- both ways, centered). Both fades are set to the overlap -- with Alt they are left as
        -- they are (the ≡ menu can swap the two)
        local both = M.shift
        local fit = prefs.xf_edge_fit ~= M.alt
        local center = (gesture.b.pos + gesture.a.pos + gesture.a.len) / 2
        if k == "a_end" then
          local te = max(gesture.b.pos + 0.001, time)
          if both then te = max(center + 0.0005, te) end
          events.set_end(a, te)
          if both then events.set_start(b, 2 * center - te) end
        else
          local ts = min(gesture.a.pos + gesture.a.len - 0.001, time)
          if both then ts = min(center - 0.0005, ts) end
          events.set_start(b, ts)
          if both then events.set_end(a, 2 * center - ts) end
        end
        if fit then
          local ov = a.pos + a.len - b.pos
          events.set_fade_out(a, ov)
          events.set_fade_in(b, ov)
        else
          events.set_fade_out(a, gesture.a.fade_out)
          events.set_fade_in(b, gesture.b.fade_in)
        end
      elseif k == "a_body" or k == "b_body" then
        -- (that event moved in time, the overlap kept at least a millisecond; fades that
        -- covered the overlap keep covering it, linked)
        local delta = time - view.x_time(gesture.x0)
        if k == "a_body" then
          delta = max(delta, gesture.b.pos + 0.001 - (gesture.a.pos + gesture.a.len))
          delta = min(delta, gesture.b.pos + gesture.b.len - 0.001 - (gesture.a.pos + gesture.a.len))
          events.move(a, gesture.a.pos + delta)
        else
          delta = min(delta, gesture.a.pos + gesture.a.len - 0.001 - gesture.b.pos)
          delta = max(delta, gesture.a.pos - gesture.b.pos + 0.001)
          events.move(b, gesture.b.pos + delta)
        end
        if gesture.covered and link then
          local ov = a.pos + a.len - b.pos
          events.set_fade_out(a, ov)
          events.set_fade_in(b, ov)
        end
      elseif k == "move" then
        local d = time - view.x_time(gesture.x0)
        -- (from where they began each frame)
        events.set_end(a, gesture.a.pos + gesture.a.len + d)
        events.set_start(b, gesture.b.pos + d)
      end
      events.update_arrange()
    end
    if M.lrel and gesture.moved then events.commit("Crossfade: " .. TIP[gesture.kind]:match("^[^:]+")) end
    if M.lrel and not gesture.moved and (gesture.kind == "a_body" or gesture.kind == "b_body") then
      r.SetEditCurPos(view.x_time(M.x), false, false)
    end
  end
  return true
end

-- Esc closes it; true when it took the key
function xfedit.key(name)
  if xfedit.focus and name == "Escape" then
    xfedit.close()
    return true
  end
  return false
end

return xfedit
