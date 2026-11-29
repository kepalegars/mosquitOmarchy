-- @license MIT
-- Layout and widgets. Part of MXS Chain.

local ctx = ...
local r, TITLE, HAS_IDENT, floor, ceil = ctx.r, ctx.TITLE, ctx.HAS_IDENT, ctx.floor, ctx.ceil
local U = ctx.U
local max, min, abs, sin, cos, sqrt = ctx.max, ctx.min, ctx.abs, ctx.sin, ctx.cos, ctx.sqrt
local clamp, State, cfg, prefs, SCP, D = ctx.clamp, ctx.State, ctx.cfg, ctx.prefs, ctx.SCP, ctx.D
local px, SK, C, mix, shade, col = ctx.px, ctx.SK, ctx.C, ctx.mix, ctx.shade, ctx.col
local rect, inrect, rrect, rframe, text = ctx.rect, ctx.inrect, ctx.rrect, ctx.rframe, ctx.text
local K, draw_knob, vtext, M, button = ctx.K, ctx.draw_knob, ctx.vtext, ctx.M, ctx.button
local Drag, HIDDEN, ensure_params = ctx.Drag, ctx.HIDDEN, ctx.ensure_params
local comp_params, rack_state, selected_chain = ctx.comp_params, ctx.rack_state, ctx.selected_chain
local queue, select_only, Op, Menu = ctx.queue, ctx.select_only, ctx.Op, ctx.Menu
local Sampler = ctx.Sampler

---------------------------------------------------------------------------
-- Layout
---------------------------------------------------------------------------

State.layout_node = nil

local function macros_width(st, body_h)
  local rows = max(1, floor((body_h - 2 * D.pad - D.mtop) / D.cellh))
  local cols = ceil(st.n / rows)
  return max(px(150), cols * D.cellw + 2 * px(4)), rows, cols
end

-- space after list[i]: collapsed neighbors sit almost flush.
local function gap_after(list, i, in_rack)
  local a, b = list[i], list[i + 1]
  if a and a.meter then return D.gap + D.mtr end
  if a and b and a.collapsed and b.collapsed then return D.cgap end
  return in_rack and D.rgap or D.gap
end

-- A meter's levels (L, R, then their held peaks, in dB) from what its JSFX published in gmem since the last
-- frame (slot: the JSFX's meter slot): instant attack, a fall of `fall` dB a second, a peak held 1.5 s.
-- A new meter starts silent.
-- (quiet: read between whole frames, see Drag.meter_frame -- what the next whole frame watches stays as it is)
function Drag.meter_read(mt, slot, fall, now, quiet)
  mt = mt or { -150, -150, -150, -150, t = now }
  local dt = now - mt.t
  mt.t = now
  if slot >= 1 then
    for ch = 1, 2 do
      local i = 1000 + slot * 2 + ch - 1
      local pk = r.gmem_read(i) or 0
      r.gmem_write(i, 0)
      local cur = max(pk > 0 and 20 * math.log(pk, 10) or -150, mt[ch] - fall * dt)
      mt[ch] = cur
      if cur > mt[ch + 2] or now - (mt["h" .. ch] or 0) > 1.5 then mt[ch + 2], mt["h" .. ch] = cur, now end
    end
    if not quiet then Drag.watch_meter(mt, 1000 + slot * 2) end
  end
  return mt
end

-- a meter's bars: where they are, then the bars themselves (L / R, the held peaks, the 0 dB line)
local function meter_box(x, y, h)
  local cx = x + floor(D.gap / 2 + D.mtr / 2)
  return cx, y + px(14), y + h - px(14), max(2, px(2))
end
function Drag.meter_bars(mt, x, y, h)
  local cx, top, bot, bw = meter_box(x, y, h)
  local function Y(db) return bot - (clamp(db, -60, 6) + 60) / 66 * (bot - top) end
  for ch = 1, 2 do
    local bx = cx - bw - px(1) + (ch - 1) * (bw + px(1))
    rect(bx, top, bw, bot - top, C.field)
    local lv = mt[ch]
    if lv > -60 then
      local yy = Y(lv)
      rect(bx, yy, bw, bot - yy, lv > 0 and C.offline or C.meter)
    end
    if mt[ch + 2] > -60 then rect(bx, Y(mt[ch + 2]), bw, 1, C.text) end
  end
  rect(cx - bw - px(2), Y(0), 2 * bw + px(3), 1, C.dim)
end

-- the level meter in the gap after a device: L / R peak bars, hover = the values
function Drag.meter_draw(tr, d, x, y, h)
  local meter_fx = d.meter
  if not meter_fx then return end
  local slot = floor(r.TrackFX_GetParam(tr, meter_fx.addr, 0) + 0.5)
  meter_fx.mt = Drag.meter_read(meter_fx.mt, slot, 24, Drag.now or r.time_precise())
  Drag.meter_bars(meter_fx.mt, x, y, h)
  local spots = Drag.meter_spots
  if spots then spots[#spots + 1] = { tr = tr, fx = meter_fx, slot = slot, x = x, y = y, h = h } end
  if inrect(M.x, M.y, x, y, D.gap + D.mtr, h) and not State.active then
    State.status = string.format("Level after %s:  L %.1f dB   R %.1f dB (peak)", d.name, max(-99, meter_fx.mt[3]), max(-99, meter_fx.mt[4]))
  end
end

-- Between whole frames (30 a second while something sounds) the meters alone are drawn again, up to 120 times
-- a second in all: their bars only, which costs next to nothing, so they move smoothly without the whole
-- rack being drawn that often. (While a meter shows a level the loop runs on every tick for this: run.lua.) A whole frame notes where it drew each meter (Drag.meter_spots); afterwards
-- meter_spots_check keeps the ones whose bars are really on the screen: every pixel down a bar must be one of
-- the bars' own colors, so a meter under anything drawn later (a rack's head, a menu's frame) or cut off by
-- the window's edge is left to the whole frames.
Drag.METER_FRAME = 1 / 120 - 0.001
function Drag.meter_spots_check()
  local spots, live = Drag.meter_spots or {}, false
  local colors = { C.field, C.meter, C.offline, C.text, C.dim }
  local dest = gfx.dest
  gfx.dest = -1
  for _, spot in ipairs(spots) do
    local cx, top, bot, bw = meter_box(spot.x, spot.y, spot.h)
    local bx = cx - bw - px(1)
    local ok = bx - 1 >= 0 and bx + 2 * bw + px(3) < gfx.w and top >= 0 and bot <= gfx.h and bot - top > 8
    local step = max(3, floor((bot - top) / 24))
    local yy = top
    while ok and yy < bot do
      for _, sx in ipairs({ bx, bx + bw + px(1) + bw - 1 }) do
        gfx.x, gfx.y = sx, yy
        local pr, pg, pb = gfx.getpixel()
        local known = false
        for _, c in ipairs(colors) do
          if abs(pr - c[1]) < 0.012 and abs(pg - c[2]) < 0.012 and abs(pb - c[3]) < 0.012 then known = true break end
        end
        if not known then ok = false end
      end
      yy = yy + step
    end
    spot.ok = ok
    local mt = spot.fx.mt
    if ok and mt and (mt[1] > -60 or mt[2] > -60 or mt[3] > -60 or mt[4] > -60) then live = true end
  end
  gfx.dest = dest
  Drag.meters_live = live
end
-- the meters want a frame of their own now
function Drag.meter_due(now)
  return Drag.meters_live and now - (Drag.drawn or 0) >= Drag.METER_FRAME and now - (Drag.meter_drawn or 0) >= Drag.METER_FRAME
end
function Drag.meter_frame(now)
  Drag.meter_drawn = now
  local parts = {}
  for _, spot in ipairs(Drag.meter_spots or {}) do
    if spot.ok and r.ValidatePtr2(0, spot.tr, "MediaTrack*") then
      spot.fx.mt = Drag.meter_read(spot.fx.mt, spot.slot, 24, now, true)
      Drag.meter_bars(spot.fx.mt, spot.x, spot.y, spot.h)
      local cx, top, bot, bw = meter_box(spot.x, spot.y, spot.h)
      parts[#parts + 1] = { cx - bw - px(2) - 1, top - 1, 2 * bw + px(3) + 2, bot - top + 2 }
    end
  end
  -- (only the bars go to the screen: MXS UI.lua)
  U.paint_only(parts)
end

-- A rack's children use the full device height. Borders share their top and bottom pixels,
-- so nesting any number of racks does not progressively shrink the devices inside.
local function layout_rack(tr, R, h)
  local st = rack_state(tr, R)
  local body_h = h - D.head
  local hw = D.vcol + D.pad
  if st.macros then hw = hw + macros_width(st, body_h) + D.gap end
  if st.chains then hw = hw + D.chainw + D.gap end
  if st.zones and R.parallel_rack then hw = hw + D.zonew + D.gap end
  if st.macros or st.chains or (st.zones and R.parallel_rack) then
    R.hw = max(D.rhead, hw + D.pad - D.gap)
  else
    -- no panel in the head: as wide as its title needs (switch, fork, name, save button), no wider than
    -- with a panel -- not the empty width a panel would fill
    gfx.setfont(3)
    local title = px(41) + gfx.measurestr(R.name or "") + px(28)
    R.hw = clamp(title, hw + D.pad - D.gap, D.rhead)
  end
  local w = R.hw + D.rgap
  local ch = selected_chain(R, st)
  if ch then
    for i, device in ipairs(ch.devices) do
      State.layout_node(tr, device, h)
      w = w + device.w + gap_after(ch.devices, i, true)
    end
    if not ch.bare then w = w + D.ctile + D.rgap end
  end
  R.w = max(D.minw, w + D.rend)
end

local function cell_h(param) return (param.kind or "knob") == "knob" and D.cellh or D.cellh_s end

-- a device drawn as a view of its own (the EQ, the sampler, the reverb, the compressor): w wide, no knob grid
function Drag.own_view(d, w)
  d.visw, d.meterw, d.vis_kind = 0, 0, nil
  d.flow, d.cols, d.max_scroll, d.scroll, d.total_rows = nil, 0, 0, 0, 1
  d.w = w
end

local function layout_device(tr, d, h)
  ensure_params(tr, d)
  d.display_params = d.params
  local tm = d.extension and d.extension.time_modes
  -- `mode` and `hz` are optional: a device whose time control is ALWAYS musical
  -- (Trance Gate, Step FX) declares only `sync`, and then there is no alternate
  -- parameter to hide -- it still formats as 1/8, 1 Bar and snaps when dragged.
  if tm and tm.mode and tm.hz then
    local sync = r.TrackFX_GetParam(tr, d.addr, tm.mode) >= 0.5
    d.display_params = {}
    for _, param in ipairs(d.params) do
      if param.p ~= (sync and tm.hz or tm.sync) then
        d.display_params[#d.display_params + 1] = param
      end
    end
  end
  -- width: a plug-in's own (right-click the header: its width, wider or narrower), else the ≡ menu's
  -- maximum -- which a device with a view of its own (the EQs, the sampler, the device tools) ignores
  local own
  local custom = d.extension and d.extension.view
  local mdw
  local body_h = h - D.head
  local avail = body_h - 2 * D.pad
  local n = #d.display_params
  d.rows = max(1, floor(avail / D.cellh))
  -- RS5k: Simpler-style device
  d.simpler = d.rs5k and not prefs.get("rs5k_all", d) and not prefs.get("vis_off", d) and not d.offline
  -- the EQ view: every ReaEQ (its bands as it has them) and the M/S EQ; the device menu switches to the knobs
  d.eq8able = d.fxeq or d.reaeq or false
  d.eq8 = d.eq8able and not prefs.get("rs5k_all", d) and not prefs.get("vis_off", d) and not d.offline
  own = Op.devw_map()[Op.devw_key(d)]
  -- (the sampler's "All" isn't held to the maximum plug-in width either: RS5k's parameters would be squeezed
  -- into a column. An EQ switched to its knobs is a plain plug-in again.)
  local all_of_view = d.rs5k and prefs.get("rs5k_all", d)
  mdw = own or ((custom or all_of_view) and 0 or cfg.max_dev_w)
  if d.eq8 then
    d.scw = 0
    Drag.own_view(d, (own and own > 0) and max(px(300), px(own)) or px(560))
    return
  end
  if d.simpler then
    d.scw = 0
    Drag.own_view(d, (own and own > 0) and max(px(260), px(own)) or px(620))
    return
  end
  -- side panels: sidechain, display (compressor curve / sample), meter
  d.scw = 0
  if prefs.get("sc_open", d) and (d.inpins or 0) >= 4 then
    local nk = 2
    if d.sc and r.TrackFX_GetParam(tr, d.sc.addr, SCP.EQ) >= 0.5 then
      local ty = floor(r.TrackFX_GetParam(tr, d.sc.addr, SCP.TYPE) + 0.5)
      nk = nk + ((ty <= 2) and 3 or 2)
    end
    if not d.sc then nk = 0 end
    d.sc_cols = nk > 0 and ceil(nk / d.rows) or 0
    d.scw = px(122) + d.sc_cols * D.cellw + D.pad
  end
  -- FXDR reverb view
  d.averb_view = d.averb and not prefs.get("rs5k_all", d) and not prefs.get("vis_off", d) and not d.offline
  if d.averb_view then
    Drag.own_view(d, Sampler.Verb.width(tr, d, body_h))
    return
  end
  -- FXDR compressor view: the sidechain panel sits on the left
  d.acomp_view = d.acomp and not prefs.get("rs5k_all", d) and not prefs.get("vis_off", d) and not d.offline
  if d.acomp_view then
    Drag.own_view(d, d.scw + Sampler.Comp.width(tr, d, body_h))
    return
  end
  d.visw, d.meterw, d.vis_kind = 0, 0, nil
  if not prefs.get("vis_off", d) then
    if d.extension and d.extension.view then
      d.visw, d.vis_kind = px(d.extension.view == "steps" and 280
        or (d.extension.view == "snapshots" and 218 or (d.extension.view == "curve" and 245
        or ((d.extension.view == "scale" or d.extension.view == "velocity") and 214 or 178)))), "extension"
      if d.extension.multi_map and Mod.matrix_open[d.guid] then d.visw = d.visw + px(254) end
    elseif d.fxdr_gain then
      d.meterw = px(30)
    elseif d.rs5k then
      d.visw, d.vis_kind = px(250), "sampler"
    elseif Drag.gr_source(tr, d) and comp_params(d) then
      d.vis_size = clamp(avail - px(18), px(60), px(150))
      d.visw, d.vis_kind = d.vis_size + px(34), "comp"
    elseif Drag.gr_source(tr, d) then
      -- reports gain reduction, but no threshold / ratio to draw a curve from: just the meter
      d.visw, d.vis_kind = px(44), "gr"
    end
  end
  -- maximum width per device (menu): smaller display, fewer columns, the rest scrolls
  local maxc = cfg.max_cols
  if mdw > 0 and d.visw > 0 then
    local room = px(mdw) - (d.scw + d.meterw + 2 * D.pad + px(8) + D.cellw)
    if d.vis_kind == "sampler" then
      d.visw = clamp(room, px(120), d.visw)
    elseif d.vis_kind == "comp" then
      d.vis_size = clamp(room - px(34), px(60), d.vis_size)
      d.visw = d.vis_size + px(34)
    end
  end
  if mdw > 0 then
    local fixed = d.scw + d.visw + d.meterw + 2 * D.pad + px(8)
    maxc = max(1, min(maxc, floor((px(mdw) - fixed) / D.cellw)))
  end
  -- DAW style: fill each column top to bottom, switches/choosers take half height
  local flow, col_i, cy = {}, 0, 0
  for i, param in ipairs(d.display_params) do
    local ch = cell_h(param)
    if d.extension and d.extension.param_layout == "row" then
      local row_cols = min(maxc, 4)
      flow[i] = { col = (i - 1) % row_cols, y = floor((i - 1) / row_cols) * D.cellh, h = ch }
      col_i = max(col_i, flow[i].col)
    else
      if cy > 0 and cy + ch > avail then col_i, cy = col_i + 1, 0 end
      flow[i] = { col = col_i, y = cy, h = ch }
      cy = cy + ch
    end
  end
  local flow_cols = n > 0 and col_i + 1 or 1
  -- short plug-ins: a device that is knobs only (no view of its own) gets half its columns; the rest scrolls
  if cfg.short_plugins and d.visw == 0 and d.scw == 0 and d.meterw == 0 and flow_cols > 1 then
    maxc = max(1, min(maxc, ceil(flow_cols / 2)))
  end
  if flow_cols <= maxc then
    d.flow, d.cols, d.total_rows, d.max_scroll, d.scroll = flow, flow_cols, d.rows, 0, 0
  else
    -- too many parameters: fixed grid with vertical scrolling
    d.flow = nil
    d.cols = clamp(ceil(n / d.rows), 1, maxc)
    d.total_rows = ceil(n / d.cols)
    d.max_scroll = max(0, d.total_rows - d.rows)
    d.scroll = clamp(d.scroll, 0, d.max_scroll)
  end
  local extra = d.max_scroll > 0 and px(8) or 0
  d.w = max(D.minw, d.scw + d.visw + d.cols * D.cellw + 2 * D.pad + extra + d.meterw)
  if own and own > 0 then d.w = max(D.minw, px(own)) end
end

State.layout_node = function(tr, d, h)
  d.h = h
  if d.collapsed then
    d.w = D.collapsed
  elseif d.kind == "rack" then
    layout_rack(tr, d, h)
  else layout_device(tr, d, h) end
end

---------------------------------------------------------------------------
-- Widgets
---------------------------------------------------------------------------

function Drag.input_number(text, default_unit)
  local number, suffix = tostring(text or ""):gsub(",", "."):match("^%s*([+-]?%d*%.?%d+)%s*(.-)%s*$")
  local value = tonumber(number)
  if not value then return nil end
  local unit = (suffix ~= "" and suffix or default_unit or ""):lower():gsub("%s+", "")
  local scale = 1
  if unit == "khz" then
    unit, scale = "hz", 1000
  elseif unit == "mhz" then
    unit, scale = "hz", 1000000
  elseif unit == "ms" then
    unit, scale = "s", 0.001
  elseif unit == "us" or unit == "µs" then unit, scale = "s", 0.000001 end
  return value * scale, unit, suffix
end

function Drag.input_value(current, display, fmt_at, typed)
  if typed:match("^%s*(.-)%s*$") == tostring(display):match("^%s*(.-)%s*$") then return current end
  local displayed, unit, display_suffix = Drag.input_number(display)
  local wanted, wanted_unit, suffix = Drag.input_number(typed, display_suffix)
  if not wanted then return nil end
  if suffix == "%" and unit ~= "%" then return clamp(wanted / 100, 0, 1) end
  if not fmt_at or not displayed or wanted_unit ~= unit then return nil end
  local low_norm, high_norm = 0, 1
  local low, low_unit = Drag.input_number(fmt_at(low_norm))
  local high, high_unit = Drag.input_number(fmt_at(high_norm))
  -- Some plug-ins display "-inf" at the end of an otherwise numeric range.
  for i = 1, 64 do
    if low then break end
    low_norm = i / 64
    low, low_unit = Drag.input_number(fmt_at(low_norm))
  end
  for i = 63, 0, -1 do
    if high then break end
    high_norm = i / 64
    high, high_unit = Drag.input_number(fmt_at(high_norm))
  end
  if not low or not high or low_unit ~= unit or high_unit ~= unit or low == high then return nil end
  local rising = high > low
  local previous = low
  for i = 1, 8 do
    local sample, sample_unit = Drag.input_number(fmt_at(low_norm + (high_norm - low_norm) * i / 8))
    if not sample or sample_unit ~= unit or (rising and sample < previous) or (not rising and sample > previous) then
      return nil
    end
    previous = sample
  end
  if (rising and wanted <= low) or (not rising and wanted >= low) then return low_norm end
  if (rising and wanted >= high) or (not rising and wanted <= high) then return high_norm end
  local lo, hi = low_norm, high_norm
  for _ = 1, 30 do
    local mid = (lo + hi) / 2
    local sample = Drag.input_number(fmt_at(mid))
    if not sample then return nil end
    if (sample < wanted) == rising then lo = mid else hi = mid end
  end
  local candidate = hi
  if Drag.input_number(fmt_at(candidate)) == wanted then
    -- Use the middle of a rounded display step, not its lower edge.
    local step_lo, step_hi = candidate, high_norm
    for _ = 1, 30 do
      local mid = (step_lo + step_hi) / 2
      local sample = Drag.input_number(fmt_at(mid))
      if not sample then break end
      if (rising and sample <= wanted) or (not rising and sample >= wanted) then
        step_lo = mid
      else
        step_hi = mid
      end
    end
    candidate = (candidate + step_lo) / 2
  end
  return abs(candidate - current) < 1e-8 and current or candidate
end

function Drag.input_prompt(label, value, display, fmt_at, setter)
  local numeric = fmt_at and Drag.input_number(display)
  local initial = numeric and display or string.format("%.2f %%", value * 100)
  local ok, typed = Modal.inputs("Set " .. label, 1, "Value (or 0-100%):,extrawidth=180", initial)
  if not ok then return false end
  local new_value = Drag.input_value(value, display, fmt_at, typed)
  if not new_value then
    local percent = Drag.input_number(typed)
    if typed:match("%%%s*$") then new_value = percent and clamp(percent / 100, 0, 1) end
  end
  if not new_value then
    r.MB("Enter a value in the displayed units, or a percentage from 0 to 100.", TITLE, 0)
    return false
  end
  if abs(new_value - value) > 1e-8 then
    -- (typed: as typed -- a knob that snaps while dragged doesn't snap this)
    Drag.typing = true
    local took = setter(new_value)
    Drag.typing = nil
    if took ~= false then
      if State.active then State.active.v = new_value end
      setter(nil, true)
    end
  end
  return true
end

-- The depth handle at a control's upper left, for a MIDI binding and a macro
-- mapping alike: a ring whose inside fills with the depth, and up / down arrows
-- while hovered (both for a span that reaches either side of the value).
local function draw_span_handle(hx, hy, radius, depth, hover, bipolar)
  col(hover and C.text or C.accent)
  gfx.circle(hx, hy, radius, false, 1)
  if depth > 0.04 then gfx.circle(hx, hy, max(1, radius * min(1, depth) * 0.55), true, 1) end
  if hover then
    col(C.text)
    gfx.line(hx, hy - px(2), hx, hy + px(2), 1)
    gfx.triangle(hx - px(1.5), hy - px(1), hx + px(1.5), hy - px(1), hx, hy - px(3))
    if bipolar then
      gfx.triangle(hx - px(1.5), hy + px(1), hx + px(1.5), hy + px(1), hx, hy + px(3))
    end
  end
end

-- knob cell: label, knob, value. Returns hover, clicked (pressed+released without dragging), the value text, and
-- whether the mouse is on its MIDI handle
-- (touch: called on the press - makes the parameter REAPER's last touched one; fmt_at(norm): the value
-- text at another position, for arrow-key steps in the value's own units)
-- A clicked knob keeps focus (corner marks around it): arrow keys adjust it until another click, Esc,
-- or the focused control is no longer drawn. Brief focus changes from plug-in windows do not clear it.
-- `live`: the value REAPER's own modulation has the parameter at now (Mod.modulated);
-- the needle shows `v`, the base, and the arc runs from it to `live`
local function knob_cell(tr, id, x, y, label, v, fmt, dim, setter, can_drag, acc, reset, touch, fmt_at, neutral, live)
  -- (modulated: how far the modulation takes it from where it is set -- kept while the knob
  -- is dragged, so the ring follows the knob)
  local mod_offset = live and (live - v) or nil
  local midi_id = Menu.Midi.control_id(tr, id)
  local cw, ch = D.cellw, D.cellh
  local cx, cy = x + cw / 2, y + px(17) + D.knob
  local value_y = cy + D.knob + px(2)
  local value_hover = inrect(M.x, M.y, x + px(1), value_y, cw - px(2), px(14))
  local hover = inrect(M.x, M.y, x, y, cw, ch) and (not State.active or State.active.id == id)
  Menu.Midi.register(midi_id, v, setter, id)
  local binding = Menu.Midi.get(midi_id)
  local output_v = v
  if binding then
    Menu.Midi.defaults(binding)
    v = binding.anchor or v
    setter = Menu.Midi.base_setter(midi_id, binding, setter)
  end
  local badge_id = "midispan:" .. midi_id
  local badge_x, badge_y = cx - D.knob - px(2), cy - D.knob + px(1)
  local badge_r = max(px(3), 3)
  local badge_hover = binding and (M.x - badge_x)^2 + (M.y - badge_y)^2 <= (badge_r + px(2))^2
  if (badge_hover and not State.active) or (State.active and State.active.id == badge_id) then
    Drag.midi_cursor = true
  end
  if binding and M.lpress and M.alt and M.shift and not State.active and (hover or badge_hover) then
    Menu.Midi.toggle_direction(midi_id, binding, v)
    State.active = { id = "swallow" }
  end
  if badge_hover and M.lpress and not State.active then
    if touch then touch() end
    local span = binding.bipolar and (binding.bi_span or binding.uni_span) or binding.uni_span
    State.active = { id = badge_id, midi_id = midi_id, midi_amount = span,
      current = span, drag = Drag.begin() }
  end
  if State.active and State.active.id == badge_id and binding then
    if M.lb or M.lrel then
      State.active.current = clamp(State.active.current + Drag.range_delta(State.active.drag), -1, 1)
      local amount = State.active.current
      if binding.bipolar then binding.bi_span = amount else binding.uni_span = amount end
      State.active.changed = abs(amount - State.active.midi_amount) > 0.0001
      if binding.last_raw ~= nil then
        Menu.Midi.send(binding, Menu.Midi.widgets[midi_id], Menu.Midi.curve_value(binding, binding.last_raw))
      end
      if M.lrel then
        Drag.finish(State.active.drag)
        if State.active.changed then Menu.Midi.changed(midi_id, binding) end
        local lo, hi = Menu.Midi.output_bounds(binding)
        State.status = "MIDI range: " .. floor(clamp(lo, 0, 1) * 100 + 0.5) .. "–"
          .. floor(clamp(hi, 0, 1) * 100 + 0.5) .. "%"
      else
        State.status = "Drag the MIDI handle vertically to adjust the modulation depth"
      end
    end
  end
  if hover and M.rpress and not State.active then Menu.Midi.menu_control = midi_id end
  if hover and M.lpress and not State.active and touch then touch() end
  if hover and M.lpress and not State.active then
    if M.dbl and reset ~= nil and can_drag and not value_hover then
      -- double-click: back to the default value
      if type(reset) == "function" then
        reset()
        if binding then
          binding.anchor, binding.last_raw, binding.last_output, binding.retry_until = nil, nil, nil, nil
          Menu.Midi.save(midi_id, binding)
          Menu.Midi.skip_poll_once = true
        end
      else
        setter(reset)
        setter(nil, true)
      end
      State.active = { id = "swallow" }
    else
      local previous = Drag.pressed_focus
      State.active = { id = id, v = v, started = Drag.now,
        edit_on_click = can_drag and value_hover and previous and previous.midi_id == midi_id }
      if can_drag then State.active.drag = Drag.begin() end
    end
    if can_drag then Drag.focus = { id = id, midi_id = midi_id } end
  end
  local focused = Drag.focus and Drag.focus.id == id
  if focused then
    local f = Drag.focus
    f.v, f.setter, f.fmt_at, f.frame, f.label = State.active and State.active.id == id and State.active.v or v, setter, fmt_at, Drag.frame, label
  end
  local on = State.active and State.active.id == id
  local clicked = false
  if on then
    if State.active.drag and (M.lb or M.lrel) then
      local dy = Drag.delta(State.active.drag)
      if dy ~= 0 then
        local sens = M.ctrl and 0.0005 or (M.shift and 0.001 or 0.005)
        State.active.v = clamp(State.active.v - dy * sens, 0, 1)
        setter(State.active.v)
        State.active.changed = true
        v = State.active.v
      end
    end
    if M.lrel then
      Drag.finish(State.active.drag)
      if State.active.changed then
        setter(nil, true)
      elseif hover and State.active.edit_on_click then
        Drag.input_prompt(label, v, fmt(), fmt_at, setter)
      else clicked = hover end
    end
  end
  if on and State.active.changed then v = State.active.v end
  local fv = on and State.active.changed and fmt_at and fmt_at(State.active.v) or fmt()
  text(label, x + px(2), y + px(1), cw - px(4), px(14), dim and C.faint or ((hover or on) and C.text or C.dim), 5, 2)
  if on and State.active.changed then output_v = binding and binding.last_output or v end
  local shown, base = v, nil
  if binding then shown, base = output_v, v end
  -- modulated (a macro, a modulator, REAPER's own modulation): as a MIDI-controlled knob -- the needle stays
  -- where the knob is set, the arc shows where the modulation takes it now
  if mod_offset and not binding and abs(mod_offset) > 1e-4 then shown, base = clamp(v + mod_offset, 0, 1), v end
  draw_knob(cx, cy, shown, dim and K.DIM or ((hover or on) and K.HOT or K.NORMAL), acc, base or neutral, base)
  if binding then
    -- The thin arc shows the MIDI output span; the handle adjusts its depth.
    -- (the same ring, at the same distance, as a macro's range around a mapped knob)
    local bound_lo, bound_hi = Menu.Midi.output_bounds(binding)
    local lo, hi = clamp(min(bound_lo, bound_hi), 0, 1), clamp(max(bound_lo, bound_hi), 0, 1)
    local a0, a1 = K.A0 + (K.A1 - K.A0) * lo, K.A0 + (K.A1 - K.A0) * hi
    local radius = D.knob + px(4)
    local steps = max(2, ceil((a1 - a0) * radius / 2))
    col(C.accent)
    local last_x, last_y
    for i = 0, steps do
      local a = a0 + (a1 - a0) * i / steps
      local ax, ay = cx + sin(a) * radius, cy - cos(a) * radius
      if last_x then gfx.line(last_x, last_y, ax, ay, 1) end
      last_x, last_y = ax, ay
    end
    local depth = abs(binding.bipolar and (binding.bi_span or binding.uni_span) or binding.uni_span)
    draw_span_handle(badge_x, badge_y, badge_r, depth, badge_hover, binding.bipolar)
  end
  -- the focused knob : corner marks around its cell
  if focused then
    local x0, y0, x1, y1 = x + px(1), y + px(1), x + cw - px(2), y + ch - px(2)
    local L_, thickness = px(5), max(1, px(1))
    col(C.text)
    for _, c in ipairs({ { x0, y0, 1, 1 }, { x1, y0, -1, 1 }, { x0, y1, 1, -1 }, { x1, y1, -1, -1 } }) do
      local cx_, cy_, sx, sy = c[1], c[2], c[3], c[4]
      gfx.rect(sx > 0 and cx_ or cx_ - L_ + thickness, cy_ - (sy > 0 and 0 or thickness - 1), L_, thickness, 1)
      gfx.rect(cx_ - (sx > 0 and 0 or thickness - 1), sy > 0 and cy_ or cy_ - L_ + thickness, thickness, L_, 1)
    end
  end
  text(fv, x + px(1), value_y, cw - px(2), px(14), dim and C.faint or C.text, 5, 2)
  return hover or on, clicked, fv, badge_hover
end

-- horizontal value bar (chain volume / pan), relative drag, double-click resets
local function hbar(tr, id, x, y, w, h, norm, label, bipolar, setter, reset, disabled, fill)
  local midi_id = Menu.Midi.control_id(tr, id)
  local hover = not disabled and inrect(M.x, M.y, x, y, w, h) and (not State.active or State.active.id == id)
  if not disabled then Menu.Midi.register(midi_id, norm, setter, id) end
  local binding = not disabled and Menu.Midi.get(midi_id)
  local base = binding and binding.anchor or norm
  if binding then setter = Menu.Midi.base_setter(midi_id, binding, setter) end
  if hover and M.rpress and not State.active then Menu.Midi.menu_control = midi_id end
  if hover and M.lpress and not State.active then
    if M.dbl and reset then
      setter(reset)
      setter(nil, true)
      State.active = { id = "swallow" }
    else
      State.active = { id = id, v = base, drag = Drag.begin() }
    end
  end
  local on = State.active and State.active.id == id
  if on and State.active.drag then
    if M.lb then
      local dy, dx = Drag.delta(State.active.drag)
      local move = dx - dy
      if move ~= 0 then
        local sens = M.ctrl and 0.0005 or (M.shift and 0.001 or 0.005)
        State.active.v = clamp(State.active.v + move * sens, 0, 1)
        setter(State.active.v)
        State.active.changed = true
        norm = binding and binding.last_output or State.active.v
      end
    end
    if M.lrel then
      Drag.finish(State.active.drag)
      if State.active.changed then setter(nil, true) end
    end
  end
  -- value field: recessed box with a fill, slider fields
  rrect(x, y, w, h, px(2), (hover or on) and mix(C.field, C.text, 0.08) or C.field)
  local fc = disabled and C.faint or (fill or C.accent)
  if bipolar then
    local cx, vx = x + w / 2, x + norm * w
    if abs(vx - cx) >= 1 then rect(min(cx, vx), y + 1, abs(vx - cx), h - 2, fc, 0.55) end
  else
    rect(x + 1, y + 1, max(0, norm * (w - 2)), h - 2, fc, 0.6)
  end
  text(label, x, y, w, h, disabled and C.field_faint or C.field_text, 5, 2)
  return hover or on
end

-- toggles you can "paint": press one, drag across others, they all get the same state
-- (flags: what the undo point holds - 2 = FX (bypass, EQ bands), 1 = track settings (mute))
function Drag.paint(key, hit, on, apply, undo, flags)
  if hit and M.lpress and not State.active then
    -- REAPER closes undo blocks between deferred frames. Keep a visual preview
    -- and apply the whole gesture in one frame when the mouse is released.
    State.active = { id = "paint", target = not on, done = { [key] = true }, values = {}, changes = {}, undo = undo, flags = flags }
    State.active.values[key] = State.active.target
    local target = State.active.target
    State.active.changes[1] = function() apply(target) end
    return true
  end
  if State.active and State.active.id == "paint" and M.lb and hit and not State.active.done[key] then
    State.active.done[key] = true
    if on ~= State.active.target then
      State.active.values[key] = State.active.target
      local target = State.active.target
      State.active.changes[#State.active.changes + 1] = function() apply(target) end
    end
    return true
  end
end

function Drag.end_paint()
  if State.active and State.active.id == "paint" then
    local paint = State.active
    State.active = nil
    if #paint.changes > 0 then
      r.Undo_BeginBlock2(0)
      for _, change in ipairs(paint.changes) do change() end
      r.Undo_EndBlock2(0, paint.undo or "Toggle", paint.flags or -1)
    end
  end
end

function Drag.paint_value(key, original)
  if State.active and State.active.id == "paint" and State.active.values[key] ~= nil then return State.active.values[key] end
  return original
end

function Drag.cancel_paint()
  if State.active and State.active.id == "paint" then State.active = nil end
end

local function draw_power(tr, d, cx, cy)
  local radius, hw, hh = px(5), px(16), px(16)
  if SK.switch() and not d.collapsed then radius, hw, hh = px(7), px(26), px(18) end
  local hx, hy = cx - hw / 2, cy - hh / 2
  local hover = inrect(M.x, M.y, hx, hy, hw, hh) and (not State.active or State.active.id == "paint")
  -- while painting, the whole height of the button row counts (folded devices sit side by side)
  -- (a rack's block holds its chain's devices: only its head counts, or a click on a device's power inside
  -- it switched the rack too)
  local band = State.active and State.active.id == "paint" and (inrect(M.x, M.y, hx, hy - px(8), hw, hh + px(16))
    or (d.ry and d.x and inrect(M.x, M.y, d.x, d.ry, d.kind == "rack" and not d.collapsed and min(d.hw or d.w, d.w) or d.w, d.rh)))
  Drag.paint("pw" .. d.guid, hover or band, d.enabled, function(v)
    r.TrackFX_SetEnabled(tr, d.addr, v)
    d.enabled = v
  end, "Toggle FX bypass", 2)
  local shown = Drag.paint_value("pw" .. d.guid, d.enabled)
  if hover then State.status = shown and "Device activator: on (click to bypass)" or "Device activator: off" end
  if SK.on() then
    SK.power(C, cx, cy, radius, shown, hover)
  elseif shown then
    col(hover and shade(C.on, 0.34) or C.on)
    gfx.circle(cx, cy, radius, 1, 1)
  else
    col(C.field)
    gfx.circle(cx, cy, radius, 1, 1)
    col(hover and C.text or C.dim)
    gfx.circle(cx, cy, radius, 0, 1)
  end
  if HAS_IDENT then
    local p = r.TrackFX_GetParamFromIdent(tr, d.addr, ":bypass")
    if p and p >= 0 and Op.automated(tr, d.guid, p) then
      Op.auto_dot(cx + px(7), cy - px(6))
    end
  end
end

-- small fold triangle (right: folded; a folded device's -- an unfolded one folds by double-click)
local function fold_button(d, x, y, folded)
  local id = "fold" .. d.guid
  local size = px(12)
  local hover = inrect(M.x, M.y, x, y, size, size) and (not State.active or State.active.id == id)
  if hover and M.lpress and not State.active then State.active = { id = id } end
  if hover and M.lrel and State.active and State.active.id == id then prefs.fold_set(d.tr, d.guid, not folded) end
  if hover then State.status = folded and "Show device" or "Fold device" end
  local fc = State.active and State.active.id == id and C.accent or (hover and C.text or C.dim)
  col(fc)
  local cx, cy = x + size / 2, y + size / 2
  if SK.on() then
    SK.chevron(cx, cy, folded, fc)
  elseif folded then
    gfx.triangle(cx - px(2), cy - px(4), cx - px(2), cy + px(4), cx + px(3), cy)
  else
    gfx.triangle(cx - px(4), cy - px(2), cx + px(4), cy - px(2), cx, cy + px(3))
  end
end

-- A fork in a 14 px tile, leaning: the handle bottom left, three tines up to the right, the outer ones curving
-- into the neck. Its pixels' coverage (anti-aliased, every point on a pixel diagonal so the tines stay apart
-- small) is worked out once per size and drawn in the current color.
Drag.fork_masks = {}
-- strokes, upright, in 14ths of the tile: x from the fork's axis, y down it, half width; then turned 45 degrees
-- about y = 7, at 0.9 of the size and nudged down left (the tines are the heavy end) to sit in the middle
Drag.FORK = {
  { -3.4, 1.0, -3.4, 4.4, 0.42 }, { 0, 0.6, 0, 7.2, 0.42 }, { 3.4, 1.0, 3.4, 4.4, 0.42 },     -- tines
  { -3.4, 4.4, -1.87, 6.5, 0.6 }, { 3.4, 4.4, 1.87, 6.5, 0.6 },                              -- the head
  { -1.87, 6.5, 0, 7.4, 0.6 }, { 1.87, 6.5, 0, 7.4, 0.6 },
  { 0, 7.2, 0, 13.2, 0.85 },                                                                -- handle
}
function Drag.fork_mask(size)
  local mask = Drag.fork_masks[size]
  if mask then return mask end
  mask = {}
  local k, center, q = size / 14 * 0.9, size / 2, sqrt(0.5)
  local function at(x_, y_)
    local dx, dy = x_ * k, (y_ - 7) * k
    local tx, ty = center + (dx - dy) * q - 0.55 * size / 14, center + (dx + dy) * q + 0.55 * size / 14
    local e = (floor(tx + ty + 0.5) - (tx + ty)) / 2
    return tx + e, ty + e
  end
  local segs = {}
  for i, sg in ipairs(Drag.FORK) do
    local ax, ay = at(sg[1], sg[2])
    local bx, by = at(sg[3], sg[4])
    segs[i] = { ax, ay, bx - ax, by - ay, max(0.5, sg[5] * k) + 0.5 }
  end
  for py = 0, size - 1 do
    for pxl = 0, size - 1 do
      local x_, y_ = pxl + 0.5, py + 0.5
      local cov = 0
      for _, sg in ipairs(segs) do
        local ax, ay, dx, dy = sg[1], sg[2], sg[3], sg[4]
        local l2 = dx * dx + dy * dy
        local t = l2 > 0 and clamp(((x_ - ax) * dx + (y_ - ay) * dy) / l2, 0, 1) or 0
        local ex, ey = x_ - (ax + dx * t), y_ - (ay + dy * t)
        cov = max(cov, clamp(sg[5] - sqrt(ex * ex + ey * ey), 0, 1))
      end
      if cov > 0.03 then
        mask[#mask + 1] = pxl
        mask[#mask + 1] = py
        mask[#mask + 1] = cov
      end
    end
  end
  Drag.fork_masks[size] = mask
  return mask
end
function Drag.draw_fork_icon(x, y)
  local mask = Drag.fork_mask(px(14))
  local alpha = gfx.a
  x, y = floor(x), floor(y)
  for i = 1, #mask, 3 do
    gfx.a = alpha * mask[i + 2]
    gfx.rect(x + mask[i], y + mask[i + 1], 1, 1, 1)
  end
  gfx.a = alpha
end

-- opens the plug-in window; ctrl+click opens the FX chain
local function fx_window_button(tr, d, x, y)
  local id = "ui" .. d.guid
  local size = px(14)
  local hover = not d.offline and inrect(M.x, M.y, x, y, size, size) and (not State.active or State.active.id == id)
  if hover and M.lpress and not State.active then
    State.active = { id = id }
    -- Light the fork on mouse down, before the plug-in starts opening.
    Drag.ui_pending = Drag.ui_pending or {}
    Drag.ui_pending[d.guid] = { target = M.ctrl or not d.floating, until_time = r.time_precise() + 2 }
  end
  if hover and M.lrel and State.active and State.active.id == id then
    Drag.ui_pending[d.guid] = { target = M.ctrl or not d.floating, until_time = r.time_precise() + 2 }
    Drag.ui_toggle = { tr = tr, guid = d.guid, addr = d.addr, ctrl = M.ctrl, device = d, paint_frames = 1 }
  end
  if hover then State.status = "Show / hide the plug-in window (ctrl+click: FX chain window)" end
  local pending = Drag.ui_pending and Drag.ui_pending[d.guid]
  if pending and r.time_precise() > pending.until_time then
    Drag.ui_pending[d.guid] = nil
    pending = nil
  end
  local lit = (pending and pending.target) or d.floating
  if lit or (State.active and State.active.id == id) then
    -- (its window open: the accent's tile, legible on selected headers too)
    rrect(x, y, size, size, px(2), C.accent)
    col(C.accent_text)
  else
    if hover then rframe(x, y, size, size, px(2), mix(C.header, C.text, 0.45)) end
    col(C.dim)
  end
  Drag.draw_fork_icon(x, y)
end

-- title bar interaction: select, ctrl+click multi-select, double-click
-- collapse, drag to move, right-click menu
local function header_input(d, x, y, w, h)
  local id = "h" .. d.guid
  local hover = inrect(M.x, M.y, x, y, w, h)
  if hover and M.lpress and not State.active then
    if M.alt and not M.ctrl and not M.shift then
      -- alt+click: remove the device (like alt+click in REAPER's FX chain)
      local g, dt = d.guid, d.tr or State.last_tr
      queue("Delete FX", function() Op.remove(dt, g) end)
      State.sel[g] = nil
      State.active = { id = "swallow" }
    elseif M.shift and not M.ctrl and cfg.shift_bypass then
      -- shift+click: switch the device off / on (opt-in)
      r.TrackFX_SetEnabled(d.tr or State.last_tr, d.addr, not d.enabled)
      d.enabled = not d.enabled
      r.Undo_OnStateChangeEx2(0, "Toggle FX bypass", 2, -1)
      State.active = { id = "swallow" }
    elseif M.ctrl and not M.shift then
      -- ctrl+click: add to / remove from the selection; ctrl+drag: copy (see the drop)
      State.active = { id = id, kind = "move", x0 = M.x, y0 = M.y, d = d, ctrl_toggle = true }
    elseif M.shift and State.sel_primary and State.tree.nodes[State.sel_primary] and State.tree.nodes[State.sel_primary].parent == d.parent then
      -- select everything between the last clicked device and this one
      local a, b = State.tree.nodes[State.sel_primary].pos, d.pos
      if a > b then a, b = b, a end
      State.sel = {}
      for _, x in ipairs(d.parent and d.parent.children or State.tree.root) do
        if x.pos >= a and x.pos <= b and not HIDDEN[x.kind] then State.sel[x.guid] = x.tr or true end
      end
      State.active = { id = "swallow" }
    elseif M.dbl then
      prefs.fold_set(d.tr, d.guid, not d.collapsed)
      State.active = { id = "swallow" }
    else
      if not State.sel[d.guid] then select_only(d.guid, d.tr) end
      State.sel_primary = d.guid
      State.active = { id = id, kind = "move", x0 = M.x, y0 = M.y, d = d }
    end
  end
  if hover and M.rpress and not State.active then State.menu_req = { kind = "device", d = d } end
  if hover and not State.active then State.status = d.full_name end
end

-- title bar with power, UI button and name (double-click folds; the fold triangle that was here:
-- backups/20261104-fold-button); returns the name area right edge
local function draw_titlebar(tr, d, x, y, w, hb, name_col, extra_w)
  if SK.on() then
    SK.header(C, x, y, w, D.head, hb, State.sel[d.guid])
  else
    rrect(x, y, w, D.head, D.round, hb)
    rect(x, y + D.head - D.round, w, D.round, hb)
  end
  local cy = y + D.head / 2
  local switch = SK.switch()
  draw_power(tr, d, x + px(switch and 16 or 11), cy)
  fx_window_button(tr, d, x + px(switch and 33 or 22), floor(cy - px(7)))

  local rx = x + w - px(4)
  if d.kind == "rack" then
    -- save rack as preset
    local size = px(14)
    rx = rx - size
    local bx, by = rx, floor(cy - size / 2)
    local id = "save" .. d.guid
    local hover = inrect(M.x, M.y, bx, by, size, size) and (not State.active or State.active.id == id)
    if hover and M.lpress and not State.active then State.active = { id = id } end
    if hover and M.lrel and State.active and State.active.id == id then
      local g = d.guid
      State.menu_req = { kind = "presetsave", guid = g, tr = tr }   -- (a dialog: at the end of the frame, no undo point)
    end
    if hover then State.status = "Save rack as preset (FXChains folder)" end
    col(hover and C.text or C.dim)
    gfx.rect(bx + px(1), by + px(1), size - px(2), size - px(2), 0)
    gfx.rect(bx + px(4), by + px(1), size - px(8), px(4), 1)
    gfx.rect(bx + px(3), by + size - px(6), size - px(6), px(4), 0)
    rx = rx - px(4)
  end
  if d.kind == "fx" and d.delta_param then
    local size, bh = px(18), D.head - px(8)
    rx = rx - size
    local bx, by = rx, floor(cy - bh / 2)
    local on = r.TrackFX_GetParamNormalized(tr, d.addr, d.delta_param) >= 0.5
    if button("delta" .. d.guid, bx, by, size, bh, "Δ", on, d.offline) then
      if r.TrackFX_SetParamNormalized(tr, d.addr, d.delta_param, on and 0 or 1) then
        r.Undo_OnStateChangeEx2(0, "Toggle FX delta solo", 2, -1)
      end
    end
    if inrect(M.x, M.y, bx, by, size, bh) then
      State.status = "Delta solo: hear the difference between dry and wet"
    end
    rx = rx - px(3)
  end
  if (d.rs5k or d.eq8able or d.acomp or d.averb) and prefs.get("rs5k_all", d) then
    local bh = D.head - px(8)
    rx = rx - px(50)
    if button("ssimp" .. d.guid, rx, y + px(4), px(50), bh, d.rs5k and "Sampler" or (d.acomp and "Comp" or (d.averb and "Reverb" or "EQ")), false) then prefs.put("rs5k_all", d, false) end
    if inrect(M.x, M.y, rx, y + px(4), px(50), bh) then
      State.status = d.rs5k and "Back to the sampler view (waveform, modes, slicing)" or (d.acomp and "Back to the Compressor view" or
        (d.averb and "Back to the Reverb view" or (d.fxeq and "Back to the M/S EQ view" or "Back to the Band EQ view")))
    end
    rx = rx - px(3)
  elseif d.eq8 or d.acomp_view or d.averb_view then
    local bh = D.head - px(8)
    rx = rx - px(30)
    if button("eqall" .. d.guid, rx, y + px(4), px(30), bh, "All", false) then prefs.put("rs5k_all", d, true) end
    if inrect(M.x, M.y, rx, y + px(4), px(30), bh) then State.status = (d.acomp_view or d.averb_view) and "Show all its parameters" or "Show all ReaEQ parameters" end
    rx = rx - px(3)
  end
  if d.kind == "fx" and (d.inpins or 0) >= 4 then
    local bh = D.head - px(8)
    rx = rx - px(24)
    local sc_on = d.sc and d.sc.enabled
    if button("scb" .. d.guid, rx, y + px(4), px(24), bh, "SC", sc_on or prefs.get("sc_open", d), d.offline,
      sc_on and C.accent or C.button_hover) then
      prefs.put("sc_open", d, not prefs.get("sc_open", d))
      State.keep_right = { guid = d.guid, right = x + w }
    end
    if inrect(M.x, M.y, rx, y + px(4), px(24), bh) then
      State.status = sc_on and "Sidechain is on - click to show / hide its settings" or "Show sidechain settings"
    end
    rx = rx - px(3)
  end

  local nx = x + px(switch and 52 or 41)
  local nw = rx - nx - px(2) - (extra_w or 0)
  text(d.name, nx, y, nw, D.head, name_col, SK.title_flags(), 3)
  header_input(d, nx - px(2), y, rx - nx - (extra_w or 0), D.head)
  -- The title's small buttons also belong to the device's context area.
  if inrect(M.x, M.y, x, y, w, D.head) and M.rpress and not State.active and not State.menu_req then
    State.menu_req = { kind = "device", d = d }
  end
  return nx + nw
end

local function draw_collapsed(tr, d, x, y, w, h, hb, name_col, selected)
  rrect(x, y, w, h, D.round, hb)
  local cx = x + w / 2
  draw_power(tr, d, cx, y + px(10))
  fold_button(d, floor(cx - px(6)), y + px(19), true)
  local bottom = y + h - px(20)
  fx_window_button(tr, d, floor(cx - px(7)), bottom + px(3))
  header_input(d, x, y + px(32), w, bottom - y - px(34))
  vtext(d.name, cx, y + px(34), bottom - y - px(38), name_col, hb)
  -- A folded device has no body. Its already muted label shows bypass without
  -- laying a horizontal header mask across the vertical controls.
  SK.outline(C, x, y, w, h, selected, C.border)
end

ctx.macros_width, ctx.gap_after, ctx.cell_h = macros_width, gap_after, cell_h
ctx.draw_span_handle, ctx.knob_cell, ctx.hbar = draw_span_handle, knob_cell, hbar
ctx.draw_titlebar, ctx.draw_collapsed = draw_titlebar, draw_collapsed
