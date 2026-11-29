-- The Inspector: the selected events' properties, at the editor's left.
-- Each row is one property, described once below (how to read, show, step, reset and
-- write it); the panel draws and edits every row the same way. Sections fold away, and
-- "More…" opens REAPER's Item Properties for what is not here.
--
-- With several events selected a drag moves each one's value by the same amount from
-- where it was; typing, a reset or a menu sets them all to the same value.
local r = reaper
local prefs = require("prefs")
local ui = require("ui")
local events = require("events")
local fades = require("fades")
local colors = require("colors")

local floor, max, min, log = math.floor, math.max, math.min, math.log
local px, rect, text = ui.px, ui.rect, ui.text
local C, M = ui.C, ui.M

local inspector = {}

local function db(v) return v > 0 and 20 * log(v, 10) or -150 end
local function time_str(t) return r.format_timestr_pos(t, "", -1) end
local function len_str(t, at) return r.format_timestr_len(t, "", at, -1) end

local CHANNELS = { [0] = "Normal", "Reverse stereo", "Mono (L+R)", "Left", "Right" }

-- REAPER's stretch / pitch algorithms: { name, { sub-mode names } } by mode number
local algorithms
local function algorithm_list()
  if algorithms then return algorithms end
  algorithms = {}
  for mode_no = 0, 63 do
    local ok, name = r.EnumPitchShiftModes(mode_no)
    if not ok then break end
    if name then                                       -- (retired modes have no name)
      local subs = {}
      for s = 0, 255 do
        local sub = r.EnumPitchShiftSubModes(mode_no, s)
        if not sub then break end
        subs[#subs + 1] = sub
      end
      algorithms[#algorithms + 1] = { mode = mode_no, name = name, subs = subs }
    end
  end
  return algorithms
end
local function algorithm_name(v)
  if v < 0 then return "Project default" end
  for _, a in ipairs(algorithm_list()) do
    if a.mode == v >> 16 then return a.name end
  end
  return "?"
end

-- the fade-shape presets, as a menu's options
local function preset_options()
  local t = {}
  for _, p in ipairs(fades.PRESETS) do t[#t + 1] = { p.name, p } end
  return t
end

-- a fade's rows: length, shape (a REAPER preset: shape and curvature together), curve
local function fade_rows(which)
  return { id = "fade_" .. which, label = "Length", kind = "number", step = 0.005, reset = 0,
    show = function(v) return string.format("%.3f s", v) end,
    get = function(ev) return ev["fade_" .. which] end,
    set = which == "in" and events.set_fade_in or events.set_fade_out, parse = tonumber }
end
-- the fade-in curvature of a fade (a fade-out's is stored with the opposite sign)
local function dir_in(ev, which) return which == "in" and ev.fade_in_dir or -ev.fade_out_dir end
-- A fade's Curve as shown: + bows the curve up (louder sooner), - down, so dragging the value up
-- lifts the curve -- the opposite sign to REAPER's curvature, whose + bows a fade-in down.
local function shown_curve(ev, which) return 0 - dir_in(ev, which) end      -- (0 - d: never "-0.00")
local function set_shown_curve(ev, which, v) events.set_fade_dir(ev, which, which == "in" and -v or v) end
local function shape_row(which)
  return { id = "fade_" .. which .. "_shape", label = which == "in" and "Fade-in shape" or "Fade-out shape", kind = "menu",
    get = function(ev)
      local p = fades.preset(ev["fade_" .. which .. "_shape"], dir_in(ev, which))
      return p and p.name or "Custom curve"
    end,
    show = function(v) return v end,
    set = function(ev, preset) events.set_fade_preset(ev, which, preset) end,
    options = preset_options }
end
local function curve_row(which)
  return { id = "fade_" .. which .. "_dir", label = "Curve", kind = "number", step = 0.01, reset = 0,
    show = function(v) return string.format("%+.2f", v) end,
    get = function(ev) return shown_curve(ev, which) end,
    set = function(ev, v) set_shown_curve(ev, which, v) end, parse = tonumber }
end

-- the rows (LAYOUT places them); kind: number / toggle / menu / text / color
local ROWS = {
  { id = "name", label = "Name", kind = "text", get = function(ev) return ev.name end, set = events.set_name },
  { id = "color", label = "Color", kind = "color" },
  { id = "mute", label = "Mute", kind = "toggle", get = function(ev) return ev.mute end, set = events.set_mute },
  { id = "lock", label = "Lock", kind = "toggle", get = function(ev) return ev.lock end, set = events.set_lock },
  { id = "pos", label = "Start", kind = "number", step = 0.01, show = time_str,
    get = function(ev) return ev.pos end, set = events.move,
    parse = function(s) return r.parse_timestr_pos(s, -1) end },
  { id = "len", label = "Length", kind = "number", step = 0.01, show = function(v, ev) return len_str(v, ev.pos) end,
    get = function(ev) return ev.len end, set = function(ev, v) events.set_end(ev, ev.pos + max(0.001, v)) end,
    parse = function(s, ev) return r.parse_timestr_len(s, ev.pos, -1) end },
  { id = "offs", label = "In source", kind = "number", step = 0.01, reset = 0,
    show = function(v) return string.format("%.3f s", v) end,
    get = function(ev) return ev.offs end, set = events.slide, parse = tonumber },
  { id = "snap", label = "Snap", tip = "Snap offset: the point in the event that snaps to the grid", kind = "number", step = 0.01, reset = 0,
    show = function(v) return string.format("%.3f s", v) end,
    get = function(ev) return ev.snap end, set = events.set_snap, parse = tonumber },
  { id = "loop", label = "Loop source", kind = "toggle", get = function(ev) return ev.loop end, set = events.set_loop },
  { id = "gain", label = "Gain", kind = "number", step = 0.25, reset = 0, relative = true,
    show = function(v) return v <= -150 and "-inf dB" or string.format("%+.1f dB", v) end,
    get = function(ev) return db(ev.vol) end, set = function(ev, v) events.set_gain(ev, 10 ^ (v / 20)) end,
    parse = function(s) return tonumber((s:gsub("dB", ""))) end },
  { id = "pan", label = "Pan", kind = "number", step = 0.01, reset = 0, relative = true,
    show = function(v) return v == 0 and "Center" or string.format("%d%% %s", floor(math.abs(v) * 100 + 0.5), v < 0 and "L" or "R") end,
    get = function(ev) return ev.pan end, set = events.set_pan,
    parse = function(s)
      local n = tonumber((s:gsub("%%", "")))
      return n and n / 100
    end },
  { id = "invert", label = "Invert polarity", kind = "toggle", get = function(ev) return ev.invert end, set = events.set_invert },
  { id = "chan", label = "Channels", kind = "menu", get = function(ev) return ev.chan_mode end,
    show = function(v) return CHANNELS[v] or ("Mode " .. v) end, set = events.set_chan_mode,
    options = function()
      local t = {}
      for v = 0, #CHANNELS do t[#t + 1] = { CHANNELS[v], v } end
      return t
    end },
  -- (dragged in whole semitones; Ctrl: octaves; Alt: free; Shift: free and fine)
  { id = "pitch", label = "Pitch", kind = "number", step = 0.05, reset = 0, relative = true,
    tip = "Pitch: drag up / down in semitones (Ctrl: octaves, Alt: free and slower, Shift: free and fine) - double-click: reset - right-click: type",
    speed = function() return M.shift and 0.1 or (M.alt and 0.5 or (M.ctrl and 4 or 1)) end,  -- (Alt: half speed, Shift: a tenth)
    quantize = function(v0, amount)
      if M.alt or M.shift then return v0 + amount end
      if M.ctrl then return v0 + floor(amount / 12 + 0.5) * 12 end
      return v0 + floor(amount + 0.5)                -- (whole steps from each event's own value)
    end,
    show = function(v) return string.format("%+.2f st", v) end,
    get = function(ev) return ev.pitch end, set = events.set_pitch, parse = tonumber },
  { id = "rate", label = "Rate", kind = "number", step = 0.005, reset = 1, relative = true,
    show = function(v) return string.format("%.3f×", v) end,
    get = function(ev) return ev.rate end, set = events.set_rate, parse = tonumber },
  { id = "ppitch", label = "Preserve pitch", kind = "toggle", get = function(ev) return ev.preserve_pitch end,
    set = events.set_preserve_pitch },
  { id = "algo", label = "Algorithm", kind = "menu", get = function(ev) return ev.pitch_mode end,
    show = algorithm_name, set = events.set_pitch_mode,
    options = function()
      local options = { { "Project default", -1 } }
      for _, a in ipairs(algorithm_list()) do
        local subs = {}
        for i, s in ipairs(a.subs) do subs[#subs + 1] = { s, (a.mode << 16) | (i - 1) } end
        options[#options + 1] = { a.name, nil, subs }
      end
      return options
    end },
  { id = "reverse", label = "Reverse", kind = "toggle", get = function(ev) return ev.reversed end, native = 41051 },
  fade_rows("in"),
  shape_row("in"),
  curve_row("in"),
  { id = "fade_in_lpf", label = "Low-pass", tip = "Low-pass fade: the filter opens with the fade-in (REAPER's)", kind = "toggle", get = function(ev) return ev.fade_in_lpf end,
    set = function(ev, on) events.set_fade_lpf(ev, "in", on) end },
  fade_rows("out"),
  shape_row("out"),
  curve_row("out"),
  { id = "fade_out_lpf", label = "Low-pass", tip = "Low-pass fade: the filter closes with the fade-out (REAPER's)", kind = "toggle", get = function(ev) return ev.fade_out_lpf end,
    set = function(ev, on) events.set_fade_lpf(ev, "out", on) end },
}

-- how the rows are laid out: { head = section }, a row id (full width), two ids (side by
-- side, half width each), { sub = "in" / "out" } (a fade's own small heading, its curve
-- drawn beside it)
local LAYOUT = {
  { head = "Event" }, "name", "color", { "mute", "lock" },
  { head = "Time" }, { "pos", "len" }, { "offs", "snap" }, "loop",
  { head = "Level" }, { "gain", "pan" }, { "invert", "chan" },
  { head = "Pitch and rate" }, { "pitch", "rate" }, { "ppitch", "reverse" }, "algo",
  { head = "Fades" }, { fades = true },
}
local BY_ID = {}
for _, row in ipairs(ROWS) do
  if row.id then BY_ID[row.id] = row end
end

-- sections folded away, kept as "Time,Fades"
local folded = {}
for s in (r.GetExtState(prefs.SECTION, "inspector_folded")):gmatch("[^,]+") do folded[s] = true end
local function fold(section)
  folded[section] = not folded[section] or nil
  local t = {}
  for s in pairs(folded) do t[#t + 1] = s end
  r.SetExtState(prefs.SECTION, "inspector_folded", table.concat(t, ","), true)
end

local scroll = 0

-- the value every selected event shares, or nil when they differ
local function shared(row, sel)
  local v = row.get(sel[1])
  for i = 2, #sel do
    if row.get(sel[i]) ~= v then return nil end
  end
  return v
end

-- the rows whose change REAPER only plays once its read-ahead has played out: heard at once instead
local HEARD = { pitch = true, rate = true, ppitch = true, algo = true, algo_opt = true }
local function set_all(sel, row, value, desc)
  events.edit(desc, function()
    for _, ev in ipairs(sel) do row.set(ev, value) end
  end)
  if HEARD[row.id] or (row.id or ""):find("^algo") then events.play_changes(sel) end
end

-- a menu of { label, value[, sub-entries] }; returns the picked value. `current`, the
-- value or the label shown now, is ticked.
local function pick(options, current, fn, at)
  local labels, values = {}, {}
  local function add(list, last_level)
    for i, option in ipairs(list) do
      local closing = last_level and i == #list
      if option[3] then
        labels[#labels + 1] = ">" .. option[1]
        add(option[3], true)
      else
        labels[#labels + 1] = ((option[2] == current or option[1] == current) and "!" or "") .. (closing and "<" or "") .. option[1]
        values[#values + 1] = option[2]
      end
    end
  end
  add(options, false)
  ui.showmenu(table.concat(labels, "|"), function(i)
    if values[i] ~= nil then fn(values[i]) end
  end, at)
end

-- the Color row: a click opens the picker under it (inspector.color_open)
inspector.color_open = false
local function color_swatch(x, y, w, h, sel)
  local shared_color = shared({ get = function(ev) return ev.color end }, sel)
  local hover = ui.inrect(M.x, M.y, x, y, w, h) and not ui.active
  ui.rrect(x, y, w, h, px(3), (hover or inspector.color_open) and C.button_hover or C.button)
  text("Color", x + px(6), y, w / 2, h, C.faint, 4, 2)
  local sx, sw = x + w / 2, w / 2 - px(6)
  if shared_color and shared_color ~= 0 then
    rect(sx, y + px(4), sw, h - px(8), { colors.rgb(shared_color) })
  else
    text(shared_color and "Track's" or "mixed", sx, y, sw, h, C.text, 6, 2)
  end
  if hover then ui.status = "Color: click for the picker - right-click: the track's color" end
  if hover and M.lpress then
    inspector.color_open = not inspector.color_open
    ui.active = { id = "swallow" }
  elseif hover and M.rpress then
    set_all(sel, { set = events.set_color }, 0, "Event color")
  end
end

-- the picker under the Color row: a saturation / brightness square, a hue bar, the palette
-- and the track's color; dragging shows it on the events as it goes (one undo point when let go)
local picker = { h = 0, s = 0.7, v = 0.85 }
local function color_picker(x, y, w, sel)
  local shared_color = shared({ get = function(ev) return ev.color end }, sel)
  local gesture = ui.active
  if not (gesture and gesture.id == "insp:pick") and shared_color and shared_color ~= 0 then picker.h, picker.s, picker.v = colors.rgb_to_hsv(colors.rgb(shared_color)) end
  local sq_h, bar_h, sw = px(70), px(10), floor((w - px(7) * 1) / 8)
  -- the square: saturation across, brightness up (in steps, so it draws quickly)
  local steps = 16
  local cw, ch = w / steps, sq_h / steps
  for i = 0, steps - 1 do
    for j = 0, steps - 1 do
      local rr, gg, bb = colors.hsv_to_rgb(picker.h, (i + 0.5) / steps, 1 - (j + 0.5) / steps)
      rect(floor(x + i * cw), floor(y + j * ch), math.ceil(cw), math.ceil(ch), { rr, gg, bb })
    end
  end
  local mx_, my_ = x + picker.s * w, y + (1 - picker.v) * sq_h
  ui.col({ 1, 1, 1 })
  gfx.circle(mx_, my_, px(4), false, 1)
  ui.col({ 0, 0, 0 })
  gfx.circle(mx_, my_, px(5), false, 1)
  -- the hue bar
  local hy = y + sq_h + px(4)
  for i = 0, 35 do
    local rr, gg, bb = colors.hsv_to_rgb(i / 36, 1, 1)
    rect(floor(x + i * w / 36), hy, math.ceil(w / 36), bar_h, { rr, gg, bb })
  end
  rect(floor(x + picker.h * w) - 1, hy - px(1), 2, bar_h + px(2), { 1, 1, 1 })
  -- the palette, then the track's color
  local py = hy + bar_h + px(5)
  for k, swatch in ipairs(colors.PALETTE) do
    local px_, py_ = x + ((k - 1) % 8) * (sw + px(1)), py + floor((k - 1) / 8) * (px(14) + px(1))
    rect(px_, py_, sw, px(14), { swatch[2], swatch[3], swatch[4] })
    if ui.inrect(M.x, M.y, px_, py_, sw, px(14)) and not ui.active then
      ui.status = swatch[1]
      if M.lpress then
        set_all(sel, { set = events.set_color }, colors.native(swatch[2], swatch[3], swatch[4]), "Event color")
        ui.active = { id = "swallow" }
      end
    end
  end
  local ty = py + 2 * (px(14) + px(1)) + px(2)
  if ui.button("insp:trackcolor", x, ty, w, px(18), "Track's color", shared_color == 0) then
    set_all(sel, { set = events.set_color }, 0, "Event color")
  end
  -- dragging in the square or the bar
  if not ui.active and M.lpress then
    if ui.inrect(M.x, M.y, x, y, w, sq_h) then
      ui.active = { id = "insp:pick", part = "sv" }
    elseif ui.inrect(M.x, M.y, x, hy, w, bar_h) then ui.active = { id = "insp:pick", part = "h" } end
  end
  gesture = ui.active
  if gesture and gesture.id == "insp:pick" then
    if M.lb then
      if gesture.part == "sv" then
        picker.s = math.max(0, math.min(1, (M.x - x) / w))
        picker.v = math.max(0, math.min(1, 1 - (M.y - y) / sq_h))
      else
        picker.h = math.max(0, math.min(0.999, (M.x - x) / w))
        if picker.s < 0.05 then picker.s = 0.7 end
      end
      local native = colors.native(colors.hsv_to_rgb(picker.h, picker.s, picker.v))
      for _, ev in ipairs(sel) do events.set_color(ev, native) end
      r.UpdateArrange()
      gesture.changed = true
    end
    if M.lrel and gesture.changed then events.commit("Event color") end
  end
  return ty + px(18) + px(4) - y
end

-- a fade's curve across bw pixels: its gain at the middle of each column (cols) and at every half
-- pixel (pts), kept while the fade and the width stay (a picture is drawn on every frame of a drag)
local curves, ncurves = {}, 0
local function curve(shape, direction, which, bw)
  local key = string.format("%a %a %s %a", shape, direction, which, bw)
  local cached = curves[key]
  if cached then return cached end
  local function gain_at(p) return fades.gain(shape, direction, which == "in" and p or 1 - p) end
  cached = { cols = {}, pts = {} }
  for k = 0, floor(bw) - 1 do cached.cols[k + 1] = gain_at((k + 0.5) / bw) end
  for k = 0, bw * 2 do cached.pts[k + 1] = gain_at(k / (bw * 2)) end
  if ncurves >= 64 then curves, ncurves = {}, 0 end
  curves[key], ncurves = cached, ncurves + 1
  return cached
end
-- the curve's line over bx, by, bw, bh (in the color set): in each pixel column the gains it passes
-- through there, a little over a pixel thick, its ends by coverage (ui.wave_band) -- smooth at any slope
local function curve_line(cached, bx, by, bw, bh)
  local H, L = {}, {}
  local pad = 0.6 / bh
  for k = 0, floor(bw) - 1 do
    local lo_, hi_ = math.huge, -math.huge
    for j = 2 * k + 1, math.min(#cached.pts, 2 * k + 3) do
      local g = cached.pts[j]
      if g < lo_ then lo_ = g end
      if g > hi_ then hi_ = g end
    end
    H[k + 1], L[k + 1] = hi_ + pad, lo_ - pad
  end
  ui.wave_band(bx, H, L, floor(bw), by + bh, bh, by - 2, by + bh + 2)
end

-- A fade's picture, to edit by hand: its curve over the box, the area under it filled;
-- dragged, the curve runs through the pointer (up / down and sideways, as on the lane);
-- double-click: straight. `pick(t)`: the event of target t whose fade it is.
local ball = {}                       -- where each picture's handle sits along the fade (0..1)
local function fade_picture(id, x, y, w, h, targets, which, pick)
  local function fade_of(t)
    local ev = pick(t)
    return ev, ev["fade_" .. which .. "_shape"], which == "in" and ev.fade_in_dir or -ev.fade_out_dir
  end
  local _, shape, direction = fade_of(targets[1])
  for k = 2, #targets do
    local _, s2, d2 = fade_of(targets[k])
    if s2 ~= shape or d2 ~= direction then
      shape = nil
      break
    end
  end
  local hover = ui.inrect(M.x, M.y, x, y, w, h) and (not ui.active or ui.active.id == id)
  local busy = ui.active and ui.active.id == id
  ui.rrect(x, y, w, h, px(3), (hover or busy) and C.button_hover or C.field)
  if not shape then
    text("mixed", x, y, w, h, C.faint, 5, 2)
    return
  end
  local pad = px(4)
  local bx, by, bw, bh = x + pad, y + pad, w - 2 * pad, h - 2 * pad
  local function gain_at(p) return fades.gain(shape, direction, which == "in" and p or 1 - p) end
  -- (the area under the curve, a column a pixel -- its top pixel by how much of it is under the
  -- curve, so the edge is smooth -- then the curve a point every half pixel)
  local cv = curve(shape, direction, which, bw)
  local fill = busy and 0.3 or 0.18
  ui.col(C.accent, fill)
  for column = 0, floor(bw) - 1 do
    local yy = by + bh - cv.cols[column + 1] * bh
    local full = math.ceil(yy)
    if full > yy then
      gfx.a = fill * (full - yy)
      gfx.rect(bx + column, full - 1, 1, 1, 1)
      gfx.a = fill
    end
    if by + bh > full then gfx.rect(bx + column, full, 1, by + bh - full, 1) end
  end
  ui.col((hover or busy) and C.accent or C.text, 0.95)
  curve_line(cv, bx, by, bw, bh)
  local bp = ball[id] or 0.5
  ui.col((hover or busy) and C.accent or C.text)
  gfx.circle(bx + bp * bw, by + bh - gain_at(bp) * bh, px(3), true, 1)
  if hover and not busy then
    ui.status = (which == "in" and "Fade-in" or "Fade-out") .. " curve: drag it, any direction (it runs through the mouse; Shift / Ctrl / Alt: slowly) - double-click: straight"
    ui.want_cursor("curve")
  end
  if hover and M.lpress and not ui.active then
    if M.dbl then
      events.edit("Fade curve", function()
        for _, target in ipairs(targets) do events.set_fade_dir(pick(target), which, 0) end
      end)
      ui.active = { id = "swallow" }
      return
    end
    ui.active = { id = id }
    busy = true
  end
  if busy then
    ui.want_cursor("curve")
    local gesture = ui.active
    -- Shift / Ctrl / Alt: slowly (Ctrl a tenth, the others a fifth) -- from then on the curve follows the
    -- mouse's movement, not the mouse, the cursor hidden and held (ui.capture_delta). Pressed with one
    -- held, it starts from the curve as it is (on it, under the mouse): no jump to the mouse first.
    if M.lb and not gesture.fine and (M.shift or M.ctrl or M.alt) then
      local vy = M.y
      if M.lpress then vy = by + bh - gain_at(max(0.02, min(0.98, (M.x - bx) / bw))) * bh end
      gesture.fine, gesture.vx, gesture.vy = true, M.x, vy
    end
    local mx_, my_ = M.x, M.y
    if gesture.fine and M.lb then
      local dy, dx = ui.capture_delta()
      local k = M.ctrl and 0.1 or ((M.shift or M.alt) and 0.2 or 1)
      gesture.vx, gesture.vy = max(bx, min(bx + bw, gesture.vx + dx * k)), max(by, min(by + bh, gesture.vy + dy * k))
      mx_, my_ = gesture.vx, gesture.vy
    end
    if M.lb then
      local ball_pos = max(0.02, min(0.98, (mx_ - bx) / bw))
      local want = max(0.001, min(0.999, (by + bh - my_) / bh))
      ball[id] = ball_pos
      local dn = fades.solve(shape, want, which == "in" and ball_pos or 1 - ball_pos)
      for _, target in ipairs(targets) do events.set_fade_dir(pick(target), which, which == "in" and dn or -dn) end
      ui.active.changed = true
      r.UpdateArrange()
    end
    if M.lrel and gesture.fine then
      -- (the cursor shows again on the handle, where the slow drag left it)
      local bp2 = ball[id] or 0.5
      ui.capture_end_at(bx + bp2 * bw, by + bh - gain_at(bp2) * bh)
    end
    if M.lrel and gesture.changed then events.commit("Fade curve") end
  end
end

-- one row for `targets` (events, or crossfades) at fx, yy
local function draw_row(row, targets, fx, yy, fw, rh, compact)
  local id = "insp:" .. row.id
  local v = row.get and shared(row, targets)          -- (the color swatch reads its own)
  if row.kind == "color" then
    color_swatch(fx, yy, fw, rh, targets)
  elseif row.kind == "toggle" then
    local label = row.label .. (v == nil and (compact and " *" or "  (mixed)") or "")
    if ui.toggle(id, fx, yy, fw, rh, label, v == true, row.tip and (row.tip .. (v == nil and " (mixed)" or ""))) then
      if row.native then
        r.Main_OnCommand(row.native, 0)
      else set_all(targets, row, not v, row.label) end
    end
  elseif row.kind == "menu" then
    local shown = v ~= nil and row.show(v) or "mixed"
    local full = row.label .. ":  " .. shown
    gfx.setfont(2)
    -- (half width: the label too where it fits, else the value alone -- the tip says which)
    local label = (not compact or gfx.measurestr(full) <= fw - px(12)) and full or shown
    if ui.button(id, fx, yy, fw, rh, label, false, row.label .. ": " .. shown) then
      pick(row.options(), v, function(picked) set_all(targets, row, picked, row.label) end, { x = fx, y = yy, w = fw, h = rh })
    end
  elseif row.kind == "text" then
    if ui.button(id, fx, yy, fw, rh, v or "(mixed)", false, row.label .. ": click to rename") then
      local ok, s = ui.modal_inputs(row.label, 1, row.label .. ":,extrawidth=200", v or "")
      if ok then set_all(targets, row, s, "Rename events") end
    end
  else
    -- (several that differ: "mixed"; while dragged, the change each one gets -- "+5.00 st")
    local shown
    local g_ = ui.active
    if v ~= nil then
      shown = row.show(v, targets[1])
    elseif g_ and g_.id == id and g_.from and g_.from[targets[1].item] then
      local d = row.get(targets[1]) - g_.from[targets[1].item]
      shown = row.show(d, targets[1])
      if d > 0 and shown:sub(1, 1) ~= "+" then shown = "+" .. shown end
    else shown = "mixed" end
    local tip = row.tip and (row.speed and row.tip or (row.tip .. " - drag up / down (Shift / Ctrl: fine) - double-click: reset - right-click: type"))
    local what, amount = ui.field(id, fx, yy, fw, rh, row.label, shown, row.step, tip, row.speed)
    if what == "drag" then
      -- each target's value when the drag began, by its item: the events are read
      -- again whenever the project changes, which a drag does every frame
      local gesture = ui.active
      gesture.from = gesture.from or {}
      for _, target in ipairs(targets) do
        gesture.from[target.item] = gesture.from[target.item] or row.get(target)
        local v0 = gesture.from[target.item]
        row.set(target, row.quantize and row.quantize(v0, amount) or (v0 + amount))
      end
      r.UpdateArrange()
      -- (heard while it is dragged: a few times a second)
      if HEARD[row.id] then events.play_changes(targets, 0.25) end
    elseif what == "done" then
      events.commit(row.label)
      if HEARD[row.id] then events.play_changes(targets) end
    elseif what == "reset" and row.reset then
      set_all(targets, row, row.reset, row.label)
    elseif what == "type" then
      -- (several that differ: the typed value is a change to each -- "-4 dB" takes 4 dB off
      -- every one; all the same: it is the value)
      local ok, input = ui.modal_inputs(row.label, 1, row.label .. ((v == nil and row.relative) and " (a change to each):" or ":"), v ~= nil and row.show(v, targets[1]) or "")
      local value = ok and row.parse(input, targets[1])
      if value and v == nil and row.relative then
        local from = {}
        for _, target in ipairs(targets) do from[target] = row.get(target) end
        events.edit(row.label, function()
          for _, target in ipairs(targets) do row.set(target, from[target] + value) end
        end)
      elseif value then set_all(targets, row, value, row.label) end
    end
  end
end

-- Crossfades: two events in a row that overlap, at least one of them selected. Each
-- is { a = the earlier event, b = the later one, item = a.item }.
local function crossfades(list)
  local out = {}
  for i = 1, #list - 1 do
    local a, b = list[i], list[i + 1]
    if (a.sel or b.sel) and b.pos < a.pos + a.len then out[#out + 1] = { a = a, b = b, item = a.item } end
  end
  return out
end
local function overlap(xf) return xf.a.pos + xf.a.len - xf.b.pos end
-- the crossfade's length to `len`, around its middle; both fades cover it exactly
local function set_overlap(crossfade, len)
  local mid = crossfade.b.pos + overlap(crossfade) / 2
  len = max(0.001, len)
  events.set_end(crossfade.a, mid + len / 2)
  events.set_start(crossfade.b, mid - len / 2)
  events.set_fade_out(crossfade.a, len)
  events.set_fade_in(crossfade.b, len)
end
local XF_ROWS = {
  { id = "xf_len", label = "Length", kind = "number", step = 0.005,
    show = function(v) return string.format("%.3f s", v) end, get = overlap, set = set_overlap, parse = tonumber },
  { id = "xf_pos", label = "Position", kind = "number", step = 0.005,
    show = time_str, get = function(xf) return xf.b.pos + overlap(xf) / 2 end,
    set = function(xf, mid)
      local len = overlap(xf)
      events.set_end(xf.a, mid + len / 2)
      events.set_start(xf.b, mid - len / 2)
    end,
    parse = function(s) return r.parse_timestr_pos(s, -1) end },
  { id = "xf_shape", label = "Crossfade shape", kind = "menu",
    get = function(xf)
      local p = fades.preset(xf.b.fade_in_shape, xf.b.fade_in_dir)
      return p and p.name or "Custom curve"
    end,
    show = function(v) return v end,
    set = function(xf, p)
      events.set_fade_preset(xf.a, "out", p)
      events.set_fade_preset(xf.b, "in", p)
    end,
    options = preset_options },
  { id = "xf_curve", label = "Curve", kind = "number", step = 0.01, reset = 0,
    show = function(v) return string.format("%+.2f", v) end, get = function(xf) return shown_curve(xf.b, "in") end,
    set = function(xf, v)
      set_shown_curve(xf.b, "in", v)
      set_shown_curve(xf.a, "out", v)
    end, parse = tonumber },
  { id = "xf_lpf", label = "Low-pass", tip = "Low-pass crossfade: both sides filtered with their fades", kind = "toggle",
    get = function(xf) return xf.a.fade_out_lpf and xf.b.fade_in_lpf end,
    set = function(xf, on)
      events.set_fade_lpf(xf.a, "out", on)
      events.set_fade_lpf(xf.b, "in", on)
    end },
}

-- each side of a crossfade on its own (as REAPER's crossfade editor): the earlier event's
-- fade-out and the later one's fade-in, each its length, shape, curve and low-pass
local function side_rows(side)
  local which = side == "a" and "out" or "in"
  local tag = side == "a" and "Out" or "In"
  local function ev(xf) return xf[side] end
  return {
    { id = "xf" .. side .. "_len", label = "Length", kind = "number", step = 0.005, reset = nil,
      show = function(v) return string.format("%.3f s", v) end,
      get = function(xf) return ev(xf)["fade_" .. which] end,
      set = function(xf, v)
        if which == "in" then
          events.set_fade_in(ev(xf), v)
        else
          events.set_fade_out(ev(xf), v)
        end
      end,
      parse = tonumber },
    { id = "xf" .. side .. "_shape", label = tag .. " shape", kind = "menu",
      get = function(xf)
        local p = fades.preset(ev(xf)["fade_" .. which .. "_shape"], dir_in(ev(xf), which))
        return p and p.name or "Custom curve"
      end,
      show = function(v) return v end,
      set = function(xf, p) events.set_fade_preset(ev(xf), which, p) end,
      options = preset_options },
    { id = "xf" .. side .. "_dir", label = "Curve", kind = "number", step = 0.01, reset = 0,
      show = function(v) return string.format("%+.2f", v) end, get = function(xf) return shown_curve(ev(xf), which) end,
      set = function(xf, v) set_shown_curve(ev(xf), which, v) end, parse = tonumber },
    { id = "xf" .. side .. "_lpf", label = "Low-pass", kind = "toggle",
      get = function(xf) return ev(xf)["fade_" .. which .. "_lpf"] end,
      set = function(xf, on) events.set_fade_lpf(ev(xf), which, on) end },
  }
end
for _, row in ipairs(side_rows("a")) do XF_ROWS[#XF_ROWS + 1] = row end
for _, row in ipairs(side_rows("b")) do XF_ROWS[#XF_ROWS + 1] = row end
local XF_BY_ID = {}
for _, row in ipairs(XF_ROWS) do XF_BY_ID[row.id] = row end
-- each side of a crossfade shown (else folded away)
local side_open = r.GetExtState(prefs.SECTION, "inspector_sides") == "1"

-- the panel in x..x+w, y..y+h, for the selected events of `list`
function inspector.draw(list, x, y, w, h)
  rect(x, y, w, h, C.panel)
  rect(x + w - 1, y, 1, h, C.border)
  local sel = events.selected(list)
  if #sel == 0 then
    text("Select an event to see its properties", x + px(8), y + px(6), w - px(16), px(18), C.faint, 4, 2)
    return
  end
  local rh, gap, pad = px(20), px(2), px(6)
  local fx, fw = x + pad, w - 2 * pad
  gfx.setfont(2)
  local yy = y + px(4) - scroll
  local function visible() return yy + rh > y and yy < y + h end
  text(#sel == 1 and "1 event" or (#sel .. " events"), fx, yy, fw, rh, C.text, 4, 3)
  yy = yy + rh
  -- a section's heading; returns whether it is open
  local function heading(section)
    yy = yy + px(4)
    if visible() then
      local hover = ui.inrect(M.x, M.y, x, yy, w, rh) and not ui.active
      ui.col(hover and C.text or C.faint)
      local tx, ty = fx + px(2), yy + floor(rh / 2)
      if folded[section] then
        gfx.triangle(tx, ty - px(4), tx, ty + px(4), tx + px(5), ty)
      else gfx.triangle(tx - px(2), ty - px(2), tx + px(6), ty - px(2), tx + px(2), ty + px(3)) end
      text(section, fx + px(12), yy, w, rh, hover and C.text or C.faint, 4, 2)
      if hover and M.lpress then
        ui.active = { id = "insp:fold" }
        fold(section)
      end
    end
    yy = yy + rh
    return not folded[section]
  end
  -- the selected expression points first, in the Gain / Pan / Pitch views
  local expr = require("expression_view")[prefs.view]
  local points = expr and expr.point_targets(list) or {}
  if #points > 0 and heading("Point") then
    for _, row in ipairs(expr.point_rows) do
      if visible() then draw_row(row, points, fx, yy, fw, rh) end
      yy = yy + rh + gap
    end
  end
  local half = floor((fw - gap) / 2)
  -- one layout entry: a row, or two side by side
  local function item(entry, targets, rows)
    if type(entry) == "string" then
      if visible() then draw_row(rows[entry], targets, fx, yy, fw, rh) end
      yy = yy + rh + gap
      if entry == "color" and inspector.color_open then yy = yy + color_picker(fx, yy, fw, targets) end
    else
      if visible() then
        draw_row(rows[entry[1]], targets, fx, yy, half, rh, true)
        draw_row(rows[entry[2]], targets, fx + half + gap, yy, fw - half - gap, rh, true)
      end
      yy = yy + rh + gap
    end
  end
  -- two fades side by side in time order, each its picture, then length, curve, shape and
  -- low-pass below it
  local function fade_columns(targets, rows, cols)
    local col_w = { half, fw - half - gap }
    local col_x = { fx, fx + half + gap }
    if visible() then
      for k, c in ipairs(cols) do text(c.title, col_x[k] + px(2), yy, col_w[k], rh, C.faint, 4, 2) end
    end
    yy = yy + rh
    local ph = px(46)
    if yy + ph > y and yy < y + h then
      for k, c in ipairs(cols) do fade_picture("insp:pic:" .. c.ids[1], col_x[k], yy, col_w[k], ph, targets, c.which, c.pick) end
    end
    yy = yy + ph + gap
    for r_ = 1, 4 do
      if visible() then
        for k, c in ipairs(cols) do draw_row(rows[c.ids[r_]], targets, col_x[k], yy, col_w[k], rh, true) end
      end
      yy = yy + rh + gap
    end
  end
  local function own(t) return t end
  local open = true
  for _, entry in ipairs(LAYOUT) do
    if type(entry) == "table" and entry.head then
      open = heading(entry.head)
    elseif open then
      if type(entry) == "table" and entry.fades then
        fade_columns(sel, BY_ID, {
          { title = "Fade in", which = "in", pick = own, ids = { "fade_in", "fade_in_dir", "fade_in_shape", "fade_in_lpf" } },
          { title = "Fade out", which = "out", pick = own, ids = { "fade_out", "fade_out_dir", "fade_out_shape", "fade_out_lpf" } },
        })
      else item(entry, sel, BY_ID) end
    end
  end
  -- the crossfades: the editors first, then what both sides share, then each side (folded
  -- away until wanted)
  local xfs = crossfades(list)
  if #xfs > 0 and heading("Crossfade") then
    if visible() then
      if ui.button("insp:xfhere", fx, yy, half, rh, "Edit here", false, "The crossfade editor in this window") then
        require("xfedit").open(xfs[1].a, xfs[1].b)
      end
      if ui.button("insp:xfedit", fx + half + gap, yy, fw - half - gap, rh, "REAPER's…", false, "REAPER's crossfade editor for this crossfade") then
        events.reaper_crossfade_editor(xfs[1].a, xfs[1].b)
      end
    end
    yy = yy + rh + gap
    -- (the crossfade at a glance: both curves; a click opens it in the editor here)
    local gh = px(40)
    if yy + gh > y and yy < y + h then
      local crossfade = xfs[1]
      local hover = ui.inrect(M.x, M.y, fx, yy, fw, gh) and not ui.active
      ui.rrect(fx, yy, fw, gh, px(3), hover and C.button_hover or C.field)
      local pad = px(4)
      local bx, by, bw, bh = fx + pad, yy + pad, fw - 2 * pad, gh - 2 * pad
      for _, side in ipairs({ { crossfade.a, "out", C.xf_out }, { crossfade.b, "in", C.xf_in } }) do
        local ev, which = side[1], side[2]
        local shape = ev["fade_" .. which .. "_shape"]
        local d = which == "in" and ev.fade_in_dir or -ev.fade_out_dir
        ui.col(side[3], 0.95)
        curve_line(curve(shape, d, which, bw), bx, by, bw, bh)
      end
      if hover then
        ui.status = "The crossfade: click to edit it here"
        if M.lpress then
          ui.active = { id = "swallow" }
          require("xfedit").open(crossfade.a, crossfade.b)
        end
      end
    end
    yy = yy + gh + gap
    item({ "xf_len", "xf_pos" }, xfs, XF_BY_ID)
    item({ "xf_shape", "xf_curve" }, xfs, XF_BY_ID)
    item("xf_lpf", xfs, XF_BY_ID)
    -- each side on its own: a small fold of its own (folded until opened)
    if visible() then
      local hover = ui.inrect(M.x, M.y, fx, yy, fw, rh) and not ui.active
      local opened = side_open
      ui.col(hover and C.text or C.faint)
      local tx, ty = fx + px(4), yy + floor(rh / 2)
      if not opened then
        gfx.triangle(tx, ty - px(3), tx, ty + px(3), tx + px(4), ty)
      else gfx.triangle(tx - px(1), ty - px(2), tx + px(5), ty - px(2), tx + px(2), ty + px(2)) end
      text("Each side", fx + px(12), yy, fw, rh, hover and C.text or C.faint, 4, 2)
      if hover and M.lpress then
        ui.active = { id = "insp:fold" }
        side_open = not side_open
        r.SetExtState(prefs.SECTION, "inspector_sides", side_open and "1" or "0", true)
      end
    end
    yy = yy + rh
    if side_open then
      fade_columns(xfs, XF_BY_ID, {
        { title = "Out (earlier)", which = "out", pick = function(xf) return xf.a end, ids = { "xfa_len", "xfa_dir", "xfa_shape", "xfa_lpf" } },
        { title = "In (later)", which = "in", pick = function(xf) return xf.b end, ids = { "xfb_len", "xfb_dir", "xfb_shape", "xfb_lpf" } },
      })
    end
  end
  yy = yy + px(6)
  if visible() and ui.button("insp:more", fx, yy, fw, rh, "More…", false, "REAPER's Item Properties, for everything else") then
    r.Main_OnCommand(41589, 0)
  end
  yy = yy + rh + px(6)
  -- scroll when it doesn't fit
  local total = yy + scroll - y
  if ui.inrect(M.x, M.y, x, y, w, h) and M.wheel ~= 0 then
    scroll = max(0, min(max(0, total - h), scroll - M.wheel / 120 * rh * 3))
    M.wheel = 0
  end
end

return inspector
