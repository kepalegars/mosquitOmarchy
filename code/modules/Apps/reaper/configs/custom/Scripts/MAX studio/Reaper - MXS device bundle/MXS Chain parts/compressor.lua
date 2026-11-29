-- @license MIT
-- The device view of the Compressor. Part of MXS Chain.

local ctx = ...
local r, floor, max, min, abs, clamp = ctx.r, ctx.floor, ctx.max, ctx.min, ctx.abs, ctx.clamp
local State, D, px, C, mix, col, rect = ctx.State, ctx.D, ctx.px, ctx.C, ctx.mix, ctx.col, ctx.rect
local inrect, rrect, text, M, button = ctx.inrect, ctx.rrect, ctx.text, ctx.M, ctx.button
local Drag, Op, Sampler, knob_cell = ctx.Drag, ctx.Op, ctx.Sampler, ctx.knob_cell

---------------------------------------------------------------------------
-- Compressor: the device view of the Compressor (FXDR) JSFX. The display (Transfer Curve or
-- Activity view, or collapsed - the switches below it), the Thresh / GR / Out meters (the threshold
-- and the output gain are dragged on them, Makeup below), Ratio / Attack / Release (A: auto) / Knee /
-- Dry/Wet, Peak / RMS / Expand, Lin / Log and Look Ahead. The sidechain panel sits on its left (SC).
---------------------------------------------------------------------------

Sampler.Comp = {
  P = { TH = 0, RA = 1, AT = 2, RE = 3, AUTO = 4, KN = 5, LA = 6, MODE = 7, ENV = 8, OUT = 9, MK = 10, DW = 11,
    SC = 12, SLOT = 13, DISP = 14, ACT = 15 },
  mt = {},                                   -- per device: meter values and the activity history
  GR_COL = { 0.98, 0.60, 0.16 },             -- gain reduction orange
  LO = -60,                                  -- the display's and meters' lowest dB
  HIST = 900,                                -- activity view: frames kept
  MCW = 42,                                  -- a meter column (Thresh / GR / Out) at 100 %
}
-- knob position <-> value (the JSFX sliders hold real values)
Sampler.Comp.CURVE = {
  -- ratio: 1 : 1 .. inf (100 = inf); 4 : 1 a little past the middle
  [1] = { def = 4, pos = function(v) return v >= 99.99 and 1 or clamp(1 - (1 / max(1, v)) ^ (1 / 1.5), 0, 1) end,
          val = function(p)
            if p >= 0.995 then return 100 end
            return min(99.9, 1 / (1 - p) ^ 1.5)
          end },
  [2] = { def = 2, pos = function(v) return clamp(math.log(max(v, 0.01) / 0.01, 10) / 5, 0, 1) end,
          val = function(p) return 0.01 * 10 ^ (5 * p) end },                      -- attack 0.01 .. 1000 ms
  [3] = { def = 50, pos = function(v) return clamp(math.log(max(v, 1)) / math.log(3000), 0, 1) end,
          val = function(p) return 3000 ^ p end },                                 -- release 1 .. 3000 ms
  [5] = { def = 6, pos = function(v) return clamp(v / 18, 0, 1) end, val = function(p) return p * 18 end },
  [11] = { def = 100, pos = function(v) return clamp(v / 100, 0, 1) end, val = function(p) return p * 100 end },
}

-- the Reverb (FXDR): Reverb device - Input Processing, Early Reflections, Global, Diffusion Network
-- and Output sections, with its toggle buttons and X-Y pads (two parameters on one pad)
Sampler.Verb = { P = { PRE = 0, LO = 1, LOF = 2, HI = 3, HIF = 4, SPIN = 5, SPR = 6, SPA = 7, SHAPE = 8, SIZE = 9,
  STEREO = 10, DECAY = 11, HS = 12, HSF = 13, HSG = 14, LS = 15, LSF = 16, LSG = 17, FRZ = 18, FLAT = 19, CUT = 20,
  DENS = 21, SCALE = 22, CHO = 23, CHR = 24, CHA = 25, REFL = 26, DIFF = 27, DW = 28, Q = 29 } }
do
  local function logc(lo, hi)
    return { pos = function(v) return clamp(math.log(max(v, lo) / lo) / math.log(hi / lo), 0, 1) end,
    val = function(p) return lo * (hi / lo) ^ clamp(p, 0, 1) end }
  end
  local function lin(lo, hi)
    return { pos = function(v) return clamp((v - lo) / (hi - lo), 0, 1) end,
    val = function(p) return lo + (hi - lo) * clamp(p, 0, 1) end }
  end
  local function hz(v) return v >= 1000 and string.format("%.2f kHz", v / 1000) or string.format("%d Hz", floor(v + 0.5)) end
  local function ms(v) return v >= 1000 and string.format("%.2f s", v / 1000) or string.format("%.1f ms", v) end
  local function db(v) return string.format("%.1f dB", v) end
  local function pc(v) return string.format("%.0f %%", v) end
  local P = Sampler.Verb.P
  -- index -> { label, curve, default, format }
  Sampler.Verb.K = {
    [P.PRE] = { "Predelay", logc(0.5, 250), 2.5, ms }, [P.LOF] = { "Lo Cut", logc(20, 18000), 90, hz },
    [P.HIF] = { "Hi Cut", logc(20, 20000), 7500, hz }, [P.SPR] = { "Rate", logc(0.07, 1.3), 0.3, function(v) return string.format("%.2f Hz", v) end },
    [P.SPA] = { "Amount", lin(0, 55), 2, function(v) return string.format("%.1f", v) end },
    [P.SHAPE] = { "Shape", lin(0, 1), 0.5, function(v) return string.format("%.2f", v) end },
    [P.SIZE] = { "Size", logc(0.22, 500), 100, function(v) return string.format("%.1f", v) end },
    [P.STEREO] = { "Stereo", lin(0, 120), 100, function(v) return string.format("%.1f", v) end },
    [P.DECAY] = { "Decay Time", logc(200, 60000), 2000, ms },
    [P.HSF] = { "Freq", logc(20, 16000), 4500, hz }, [P.HSG] = { "Gain", lin(0.2, 1), 0.7, function(v) return string.format("%.2f", v) end },
    [P.LSF] = { "Freq", logc(20, 15000), 90, hz }, [P.LSG] = { "Gain", lin(0.2, 1), 0.75, function(v) return string.format("%.2f", v) end },
    [P.DENS] = { "Density", lin(0.1, 96), 60, pc }, [P.SCALE] = { "Scale", lin(5, 100), 50, pc },
    [P.CHR] = { "Rate", logc(0.01, 8), 0.02, function(v) return string.format("%.2f Hz", v) end },
    [P.CHA] = { "Amount", logc(0.01, 4), 0.5, function(v) return string.format("%.2f", v) end },
    [P.REFL] = { "Reflect", lin(-30, 6), 0, db, neutral = 30 / 36 }, [P.DIFF] = { "Diffuse", lin(-30, 6), 0, db, neutral = 30 / 36 },
    [P.DW] = { "Dry/Wet", lin(0, 100), 50, pc },
  }
  -- the sections and their columns of items: { "knob", p } / { "btn", p, label } / { "pad", px_, py_, label } /
  -- { "quality" } / { "frz" } (Freeze, Flat, Cut)
  Sampler.Verb.SECTIONS = {
    { "Input Processing", { { { "btn", P.LO, "Lo Cut" }, { "btn", P.HI, "Hi Cut" }, { "band" } }, { { "knob", P.PRE } } } },
    { "Early Reflections", { { { "btn", P.SPIN, "Spin" }, { "pad", P.SPR, P.SPA, "Rate/Amt" } }, { { "knob", P.SHAPE } } } },
    { "Global", { { { "quality" }, { "knob", P.SIZE } }, { { "knob", P.STEREO } } } },
    { "Diffusion Network", { { { "btn", P.HS, "Hi Shelf" }, { "pad", P.HSF, P.HSG, "Freq/Gain" } },
      { { "btn", P.LS, "Lo Shelf" }, { "pad", P.LSF, P.LSG, "Freq/Gain" } },
      { { "knob", P.DECAY }, { "frz" } }, { { "knob", P.DENS }, { "knob", P.SCALE } },
      { { "btn", P.CHO, "Chorus" }, { "pad", P.CHR, P.CHA, "Rate/Amt" } } } },
    { "Output", { { { "knob", P.REFL }, { "knob", P.DIFF } }, { { "knob", P.DW } } } },
  }
end
function Sampler.Verb.item_h(it)
  local k = it[1]
  if k == "knob" then return D.cellh end
  if k == "pad" or k == "band" then return D.cellw - px(10) + px(14) end
  if k == "frz" then return 3 * px(19) + px(2) end
  return px(16) + px(5)
end
-- lay out (and draw, when x is given): returns the width
function Sampler.Verb.layout(tr, d, x, y, h)
  local V, P = Sampler.Verb, Sampler.Verb.P
  local draw_ = x ~= nil
  local title_h = px(15)
  local avail = h - 2 * D.pad - title_h
  local cw = D.cellw
  local cx = (x or 0) + D.pad
  local function get(p) return r.TrackFX_GetParam(tr, d.addr, p) end
  local function set(p, v, undo)
    r.TrackFX_SetParam(tr, d.addr, p, v)
    if undo then r.Undo_OnStateChangeEx2(0, undo, 2, -1) end
  end
  local dim = not d.enabled
  for si, sec in ipairs(V.SECTIONS) do
    local sx = cx
    -- columns (a column too tall for the body goes on in the next one)
    local cols = {}
    for _, colm in ipairs(sec[2]) do
      local cur, used = {}, 0
      for _, it in ipairs(colm) do
        local ih = V.item_h(it)
        if used + ih > avail and #cur > 0 then
          cols[#cols + 1] = cur
          cur, used = {}, 0
        end
        cur[#cur + 1] = it
        used = used + ih
      end
      cols[#cols + 1] = cur
    end
    if draw_ then
      gfx.setfont(1)
      text(sec[1], sx, y + D.pad - px(2), #cols * cw, title_h, C.dim, 4, 2)
    end
    for _, colm in ipairs(cols) do
      -- the column's height used to the full: its pads grow into what is left (square, up to 1.6 cells), a
      -- column without a pad spreads its items out over it
      local used, npads = 0, 0
      for _, it in ipairs(colm) do
        used = used + V.item_h(it)
        if it[1] == "pad" or it[1] == "band" then npads = npads + 1 end
      end
      local extra = max(0, avail - used)
      local side = cw - px(10)
      if npads > 0 then
        side = min(floor(cw * 1.6), side + floor(extra / npads))
        extra = max(0, extra - (side - (cw - px(10))) * npads)
      end
      local colw = max(cw, side + px(10))
      local gap = floor(extra / (#colm + 1))
      local kx_ = cx + floor((colw - cw) / 2)       -- (a knob or button in a wider column: in its middle)
      local iy = y + D.pad + title_h + gap
      for _, it in ipairs(colm) do
        local k = it[1]
        if draw_ then
          if k == "knob" then
            local kd = V.K[it[2]]
            local param = it[2]
            local v = get(param)
            -- (an armed device or the rack's Map mode: a click maps the knob, device_view.lua)
            local map_mode, map_rack, map_state = Drag.map_mode(tr, d)
            -- (mapped: as any mapped knob -- its base, the arc to where it is modulated, the handle, device_view.lua)
            local kid = "rv" .. d.guid .. param
            local info, inp, k_setter, can_drag, base_pos, live_pos, warp = Drag.mapped_curve_knob(tr, d, param, kid, kd[1], kx_, iy,
              map_rack, kd[2].pos, kd[2].val, function(new_value, commit)
                if new_value then set(param, kd[2].val(new_value)) end
                if commit then r.Undo_OnStateChangeEx2(0, "Reverb: " .. kd[1], 2, -1) end
              end)
            local k_hover, k_clicked = knob_cell(tr, kid, kx_, iy, kd[1], base_pos or kd[2].pos(v), function() return kd[4](get(param)) end, dim or info.mapped_total,
              k_setter, not map_mode and can_drag, nil, function() set(param, kd[3], "Reverb: reset " .. kd[1]) end, function() Op.touch_param(tr, d.addr, param) end,
              function(new_value) return kd[4](kd[2].val(new_value)) end, kd.neutral, live_pos)
            if inrect(M.x, M.y, kx_, iy, cw, D.cellh) then State.status = kd[1] .. ": " .. kd[4](v) .. "   (double-click: default)" end
            Drag.map_draw(tr, d, param, info, kid, kx_, iy, D.cellw, "knob", inp, info.v, k_hover, warp)
            Drag.map_target(tr, d, param, kd[1], kx_, iy, D.cellw, D.cellh, k_hover, k_clicked, map_mode, map_rack, map_state)
          elseif k == "btn" then
            local on = get(it[2]) >= 0.5
            if button("rvb" .. d.guid .. it[2], cx + px(4), iy + px(2), colw - px(8), px(16), it[3], on, dim) then
              set(it[2], on and 0 or 1, "Reverb: " .. it[3])
            end
          elseif k == "quality" then
            local q = floor(get(P.Q) + 0.5)
            local names = { [0] = "Eco", "Normal", "High" }
            if Drag.dropdown("rvq" .. d.guid, cx + px(4), iy + px(2), colw - px(8), px(16), names[q], dim) then
              State.menu_req = { kind = "verbq", d = d, at = { x = cx + px(4), y = iy + px(2), w = colw - px(8), h = px(16) } }
            end
            if inrect(M.x, M.y, cx, iy, colw, px(20)) then State.status = "Quality: Eco (no modulation), Normal (Spin and Chorus), High (the Chorus at full depth)" end
          elseif k == "frz" then
            -- Freeze, Flat, Cut: one under the other
            for j, entry in ipairs({ { P.FRZ, "Freeze", "Freeze: the tail holds forever" }, { P.FLAT, "Flat", "Flat: frozen, the shelves don't color it" },
              { P.CUT, "Cut", "Cut: frozen, nothing new comes in" } }) do
              local by_ = iy + px(2) + (j - 1) * px(19)
              local on = get(entry[1]) >= 0.5
              if button("rvf" .. d.guid .. entry[1], cx + px(4), by_, colw - px(8), px(16), entry[2], on, dim) then set(entry[1], on and 0 or 1, "Reverb: " .. entry[2]) end
              if inrect(M.x, M.y, cx + px(4), by_, colw - px(8), px(16)) then State.status = entry[3] end
            end
          elseif k == "band" then
            V.band(tr, d, cx + px(5), iy + px(1), side, side, dim)
          elseif k == "pad" then
            V.pad(tr, d, cx + px(5), iy + px(1), side, side, it[2], it[3], it[4], dim)
          end
        end
        iy = iy + V.item_h(it) + ((k == "pad" or k == "band") and (side - (cw - px(10))) or 0) + gap
      end
      cx = cx + colw
    end
    -- a line between the sections
    if draw_ and si < #V.SECTIONS then rect(cx + px(2), y + D.pad, 1, h - 2 * D.pad, C.border) end
    cx = cx + px(5)
  end
  return cx - (x or 0) + D.pad - px(5)
end
-- an X-Y pad: x = one parameter, y = another (drag: both; double-click: both back to their defaults)
function Sampler.Verb.pad(tr, d, x, y, w, h, px_, py_, label, dim)
  local V = Sampler.Verb
  local kx, ky = V.K[px_], V.K[py_]
  local vx, vy = r.TrackFX_GetParam(tr, d.addr, px_), r.TrackFX_GetParam(tr, d.addr, py_)
  local nx, ny = kx[2].pos(vx), ky[2].pos(vy)
  local id = "rvp" .. d.guid .. px_
  local hover = inrect(M.x, M.y, x, y, w, h) and (not State.active or State.active.id == id)
  if hover and M.lpress and not State.active then
    if M.dbl then
      r.TrackFX_SetParam(tr, d.addr, px_, kx[3])
      r.TrackFX_SetParam(tr, d.addr, py_, ky[3])
      r.Undo_OnStateChangeEx2(0, "Reverb: reset " .. label, 2, -1)
      State.active = { id = "swallow" }
    else
      State.active = { id = id }
      Op.touch_param(tr, d.addr, px_)
    end
  end
  if State.active and State.active.id == id and M.lb then
    nx, ny = clamp((M.x - x) / w, 0, 1), clamp(1 - (M.y - y) / h, 0, 1)
    r.TrackFX_SetParam(tr, d.addr, px_, kx[2].val(nx))
    r.TrackFX_SetParam(tr, d.addr, py_, ky[2].val(ny))
    State.active.changed = true
  end
  if State.active and State.active.id == id and M.lrel and State.active.changed then r.Undo_OnStateChangeEx2(0, "Reverb: " .. label, 2, -1) end
  rrect(x, y, w, h, px(2), C.field)
  for k = 1, 3 do
    rect(x + floor(w * k / 4), y, 1, h, C.device, 0.6)
    rect(x, y + floor(h * k / 4), w, 1, C.device, 0.6)
  end
  local dx, dy = x + nx * w, y + (1 - ny) * h
  col(dim and C.faint or ((hover or (State.active and State.active.id == id)) and C.text or C.accent))
  gfx.circle(dx, dy, px(3), 1, 1)
  gfx.setfont(1)
  text(label, x - px(4), y + h, w + px(8), px(14), C.dim, 5, 2)
  if hover then State.status = kx[1] .. " " .. kx[4](vx) .. ", " .. ky[1] .. " " .. ky[4](vy) .. "   (drag; double-click: defaults)" end
end
-- the input filter's pad : the band between Lo Cut and Hi Cut - its center
-- and its width in octaves; drawn as the band over the frequencies
function Sampler.Verb.band(tr, d, x, y, w, h, dim)
  local P = Sampler.Verb.P
  local lo, hi = r.TrackFX_GetParam(tr, d.addr, P.LOF), r.TrackFX_GetParam(tr, d.addr, P.HIF)
  local LF, HF, WMIN, WMAX = 50, 18000, 0.5, 9
  local cf = math.sqrt(lo * hi)
  local wd = math.log(max(hi, lo * 1.01) / lo, 2)
  local function fx_(f) return clamp(math.log(f / LF) / math.log(HF / LF), 0, 1) end
  local nx, ny = fx_(cf), clamp((wd - WMIN) / (WMAX - WMIN), 0, 1)
  local id = "rvband" .. d.guid
  local hover = inrect(M.x, M.y, x, y, w, h) and (not State.active or State.active.id == id)
  local function apply(c, wo)
    local l, h2 = c / 2 ^ (wo / 2), c * 2 ^ (wo / 2)
    r.TrackFX_SetParam(tr, d.addr, P.LOF, clamp(l, 20, 18000))
    r.TrackFX_SetParam(tr, d.addr, P.HIF, clamp(h2, 20, 20000))
  end
  if hover and M.lpress and not State.active then
    if M.dbl then
      apply(math.sqrt(90 * 7500), math.log(7500 / 90, 2))
      r.Undo_OnStateChangeEx2(0, "Reverb: reset input filter", 2, -1)
      State.active = { id = "swallow" }
    else
      State.active = { id = id }
      Op.touch_param(tr, d.addr, P.LOF)
    end
  end
  if State.active and State.active.id == id and M.lb then
    nx, ny = clamp((M.x - x) / w, 0, 1), clamp(1 - (M.y - y) / h, 0, 1)
    apply(LF * (HF / LF) ^ nx, WMIN + (WMAX - WMIN) * ny)
    State.active.changed = true
    lo, hi = r.TrackFX_GetParam(tr, d.addr, P.LOF), r.TrackFX_GetParam(tr, d.addr, P.HIF)
  end
  if State.active and State.active.id == id and M.lrel and State.active.changed then r.Undo_OnStateChangeEx2(0, "Reverb: input filter", 2, -1) end
  rrect(x, y, w, h, px(2), C.field)
  -- the band (where the filters let through), the active edges brighter
  local lo_on = r.TrackFX_GetParam(tr, d.addr, P.LO) >= 0.5
  local hi_on = r.TrackFX_GetParam(tr, d.addr, P.HI) >= 0.5
  local bx0 = lo_on and x + fx_(lo) * w or x
  local bx1 = hi_on and x + fx_(hi) * w or x + w
  if bx1 > bx0 then rect(floor(bx0), y + px(2), max(1, floor(bx1 - bx0)), h - px(4), C.accent, dim and 0.15 or 0.3) end
  if lo_on then rect(floor(bx0), y, 1, h, C.accent, dim and 0.4 or 1) end
  if hi_on then rect(floor(bx1), y, 1, h, C.accent, dim and 0.4 or 1) end
  col(dim and C.faint or ((hover or (State.active and State.active.id == id)) and C.text or C.accent))
  gfx.circle(x + nx * w, y + (1 - ny) * h, px(3), 1, 1)
  gfx.setfont(1)
  text("Freq/Width", x - px(4), y + h, w + px(8), px(14), C.dim, 5, 2)
  local K = Sampler.Verb.K
  if hover then State.status = string.format("Input filter: %s .. %s (%.1f octaves)   (drag; double-click: default)", K[P.LOF][4](lo), K[P.HIF][4](hi), math.log(hi / lo, 2)) end
end
function Sampler.Verb.width(tr, d, body_h) return Sampler.Verb.layout(tr, d, nil, 0, body_h) end
function Sampler.Verb.draw(tr, d, x, y, w, h) Sampler.Verb.layout(tr, d, x, y, h) end

-- its width for a body height
-- layout: the display (its view switches and the Peak / RMS / Expand + Lin / Log buttons under it),
-- the knobs, then the Thresh / GR / Out meters with Makeup on the right
function Sampler.Comp.disp_w(disp, body_h)
  if disp == 0 then return Sampler.Comp.modes_below(body_h) and px(18) or (px(18) + px(4) + px(56)) end
  local dh = body_h - 2 * D.pad - 2 * px(19)
  return clamp(floor(dh * 1.35), px(172), px(240))
end
function Sampler.Comp.width(tr, d, body_h)
  local Cm = Sampler.Comp
  local disp = floor(r.TrackFX_GetParam(tr, d.addr, Cm.P.DISP) + 0.5)
  return D.pad + Cm.disp_w(disp, body_h - 1) + px(8) + Cm.knob_cols(body_h) * D.cellw + px(6) + 3 * px(Cm.MCW) + D.pad
end

-- knobs: Ratio, Attack, Release / Knee, Dry/Wet, Look Ahead in 3 columns over 2 rows, or 6 in a row when low
function Sampler.Comp.knob_cols(body_h)
  return (body_h - 2 * D.pad >= 2 * D.cellh) and 3 or 6
end
-- collapsed display: Peak / RMS / Expand and Lin / Log go under the knobs when they fit there
function Sampler.Comp.modes_below(body_h)
  return body_h - 2 * D.pad >= 2 * D.cellh + 2 * px(16) + px(10)
end

-- the meters (once per frame): peaks since the last read (the JSFX keeps maxima, we clear them). Drawn
-- again while one of them shows something; else the first new peak in gmem brings the next frame (Drag.watch)
function Sampler.Comp.meters(tr, d)
  local Cm = Sampler.Comp
  local meter = Cm.mt[d.guid]
  if not meter then
    meter = { hist = {}, n = 0, det = Cm.LO, inp = Cm.LO, out = Cm.LO, gr = 0, grh = 0 }
    Cm.mt[d.guid] = meter
  end
  local now = Drag.now or r.time_precise()
  if meter.t == now then return meter end
  local dt = meter.t and min(0.2, now - meter.t) or 0
  meter.t = now
  local slot = floor(r.TrackFX_GetParam(tr, d.addr, Cm.P.SLOT) + 0.5)
  if slot < 1 then return meter end
  local base = 20000 + slot * 8
  local function take(i)
    local v = r.gmem_read(base + i) or 0
    r.gmem_write(base + i, 0)
    return v
  end
  local function db(v) return v > 1e-7 and 20 * math.log(v, 10) or -140 end
  local det, out, red, boost, inp = take(0), take(1), take(2), take(3), take(6)
  local count = r.gmem_read(base + 5) or 0
  meter.alive = count ~= meter.cnt
  meter.cnt = count
  if not meter.alive then det, out, red, boost, inp = 0, 0, 0, 0, 0 end
  -- meters fall back slowly (peaks show),
  local fall = 40 * dt
  meter.det = max(db(det), meter.det - fall)
  meter.inp = max(db(inp), meter.inp - fall)
  meter.out = max(db(out), meter.out - fall)
  local reduction = red > 0.01 and red or (boost > 0.01 and -boost or 0)
  if reduction >= 0 then meter.gr = max(reduction, meter.gr - fall) else meter.gr = min(reduction, meter.gr + fall) end
  -- the activity view's history: one entry per frame
  meter.n = meter.n + 1
  meter.hist[meter.n % Cm.HIST] = { i = db(inp), g = reduction, o = db(out), d = db(det) }   -- (a ring: the oldest is overwritten)
  if meter.det > Cm.LO or meter.inp > Cm.LO or meter.out > Cm.LO or abs(meter.gr) > 0.01 then
    Drag.live = true
  else
    local s = Drag.watch.slots
    s[#s + 1], s[#s + 2], s[#s + 3] = base, base + 1, base + 6
  end
  return meter
end

-- the static curve's gain change (dB) at a level i (dB): the JSFX's own
function Sampler.Comp.gc(i, th, ra, kn, mode)
  local slope = mode == 2 and (1 - 1 / ra) or (1 / ra - 1)
  local over = i - th
  if kn > 0 and math.abs(over) <= kn / 2 then return slope * (over + kn / 2) ^ 2 / (2 * kn) end
  if over > 0 then return slope * over end
  return 0
end

-- drag the threshold (vertical: on the Thresh meter / the activity view; horizontal: the transfer curve)
function Sampler.Comp.th_drag(tr, d, id, hover, th, dbpp, horiz)
  local P = Sampler.Comp.P
  if hover and M.lpress and not State.active then
    if M.dbl then
      r.TrackFX_SetParam(tr, d.addr, P.TH, 0)
      r.Undo_OnStateChangeEx2(0, "Reset Threshold", 2, -1)
      State.active = { id = "swallow" }
    else
      State.active = { id = id, v = th, drag = Drag.begin() }
    end
  end
  if State.active and State.active.id == id then
    if M.lb and State.active.drag then
      local dy, dx = Drag.delta(State.active.drag)
      local mv = horiz and dx or -dy
      if mv ~= 0 then
        State.active.v = clamp(State.active.v + mv * dbpp * (M.shift and 0.1 or 1), -70, 0)
        r.TrackFX_SetParam(tr, d.addr, P.TH, State.active.v)
        State.active.changed = true
      end
    end
    if M.lrel then
      Drag.finish(State.active.drag)
      if State.active.changed then r.Undo_OnStateChangeEx2(0, "Adjust Threshold", 2, -1) end
    end
    return true
  end
  return hover
end

function Sampler.Comp.fmt_db(v) return (v <= -69.99 and "-inf" or string.format("%.1f", v)) .. " dB" end

function Sampler.Comp.draw(tr, d, x, y, w, h)
  local Cm, P = Sampler.Comp, Sampler.Comp.P
  local function get(p) return r.TrackFX_GetParam(tr, d.addr, p) end
  local function set(p, v, undo)
    r.TrackFX_SetParam(tr, d.addr, p, v)
    if undo then r.Undo_OnStateChangeEx2(0, undo, 2, -1) end
  end
  local meter_state = Cm.meters(tr, d)
  local th, ra, kn = get(P.TH), get(P.RA), get(P.KN)
  if ra >= 99.99 then ra = 1e9 end
  local mode = floor(get(P.MODE) + 0.5)
  local disp = floor(get(P.DISP) + 0.5)
  local pad = D.pad
  local top, bot = y + pad, y + h - pad
  local sw_h = px(16)                       -- a row of switches under the display (two rows: view, mode)
  local dh = bot - top - 2 * (sw_h + px(3))
  local tx = x + pad                        -- the Thresh meter's column (left of the display)
  local ix = tx + px(Cm.MCW)
  local dw_all = Cm.disp_w(disp, h)
  local dw = disp == 0 and px(18) or dw_all
  local light, dark = mix(C.text, C.field, 0.45), mix(C.text, C.field, 0.72)
  local LO = Cm.LO

  -- 1) the display
  if disp == 1 then
    -- Transfer Curve: input level across, output level up; the knee as two dotted lines at the threshold
    rrect(ix, top, dw, dh, px(2), C.field)
    local function X(db) return ix + (clamp(db, LO, 0) - LO) / -LO * dw end
    local function Y(db) return top + dh - (clamp(db, LO, 0) - LO) / -LO * dh end
    for g = -48, -12, 12 do
      rect(floor(X(g)), top, 1, dh, C.device, 0.7)
      rect(ix, floor(Y(g)), dw, 1, C.device, 0.7)
    end
    -- 1:1 for reference
    col(C.device, 0.9)
    gfx.line(X(LO), Y(LO), X(0), Y(0), 1)
    if kn > 0 then
      for _, k in ipairs({ th - kn / 2, th + kn / 2 }) do
        if k > LO and k < 0 then
          local xx = floor(X(k))
          for yy = top + px(2), top + dh - px(2), px(4) do rect(xx, yy, 1, px(2), C.dim, 0.8) end
        end
      end
    end
    -- the curve
    col(C.accent)
    local lx, ly
    local n = max(24, floor(dw / px(2)))
    for k = 0, n do
      local i = LO + -LO * k / n
      local output = i + Cm.gc(i, th, ra, kn, mode)
      local px_, py_ = X(i), Y(output)
      if lx then
        gfx.line(lx, ly, px_, py_, 1)
        gfx.line(lx, ly + 1, px_, py_ + 1, 1)
      end
      lx, ly = px_, py_
    end
    -- the threshold: a handle on the curve (drag it sideways)
    local tx_, ty_ = X(th), Y(th + Cm.gc(th, th, ra, kn, mode))
    local hov = inrect(M.x, M.y, ix, top, dw, dh) and (not State.active or State.active.id == "cth" .. d.guid)
    local hot = Cm.th_drag(tr, d, "cth" .. d.guid, hov and math.abs(M.x - tx_) < px(14), th, -LO / dw, true)
    rect(floor(tx_), top, 1, dh, C.text, hot and 0.5 or 0.25)
    col(hot and C.text or C.accent)
    gfx.circle(tx_, ty_, px(3), 1, 1)
    -- where the signal is now
    if meter_state.alive and meter_state.det > LO then
      col(C.text)
      gfx.circle(X(meter_state.det), Y(meter_state.det + Cm.gc(meter_state.det, th, ra, kn, mode)), px(2), 1, 1)
    end
    if hov then State.status = "Threshold " .. Sampler.Comp.fmt_db(th) .. " - drag the line sideways" end
  elseif disp == 2 then
    Drag.fast = true      -- (its history moves one column per frame: drawn every frame)
    -- Activity: the input (light gray) over time, with the gain reduction (orange, from the top) or
    -- the output (darker gray); the threshold as a line (drag it up / down)
    rrect(ix, top, dw, dh, px(2), C.field)
    local function Y(db) return top + dh - (clamp(db, LO, 0) - LO) / -LO * dh end
    local show_out = get(P.ACT) >= 0.5
    for g = -48, -12, 12 do rect(ix, floor(Y(g)), dw, 1, C.device, 0.6) end
    local n = floor(dw) - 2
    for k = 0, n do
      local entry = meter_state.hist[(meter_state.n - k) % Cm.HIST]
      if not entry or meter_state.n - k <= 0 then break end
      local xx = ix + dw - 1 - k
      local yi = Y(entry.i)
      if yi < top + dh then rect(xx, yi, 1, top + dh - yi, light, 0.55) end
      if show_out then
        local yo = Y(entry.o)
        if yo < top + dh then rect(xx, yo, 1, top + dh - yo, dark, 0.9) end
      elseif entry.g > 0.05 then
        rect(xx, top, 1, min(dh, entry.g / -LO * dh), Cm.GR_COL, 0.9)
      end
    end
    local ty_ = Y(th)
    local hov = inrect(M.x, M.y, ix, top, dw, dh) and (not State.active or State.active.id == "ath" .. d.guid)
    local hot = Cm.th_drag(tr, d, "ath" .. d.guid, hov and math.abs(M.y - ty_) < px(8), th, -LO / dh, false)
    rect(ix, floor(ty_), dw, 1, hot and C.text or C.accent)
    if hov then State.status = "Threshold " .. Sampler.Comp.fmt_db(th) .. " - drag the line up / down" end
    -- GR / Out
    local bw = px(28)
    if button("cgr" .. d.guid, ix + dw - 2 * bw - px(3), top + dh + px(3), bw, sw_h, "GR", not show_out, false, Cm.GR_COL) then set(P.ACT, 0, "Activity: gain reduction") end
    if button("cout" .. d.guid, ix + dw - bw, top + dh + px(3), bw, sw_h, "Out", show_out, false, dark) then set(P.ACT, 1, "Activity: output") end
  end
  -- the display switches : collapsed / transfer curve / activity
  do
    local bw, by_ = px(18), top + dh + px(3)
    local icons = { [0] = "coll", "curve", "act" }
    for k = 0, 2 do
      local bx_ = disp == 0 and ix or (ix + k * (bw + px(2)))
      local byy = disp == 0 and (top + k * (sw_h + px(3))) or by_
      do
        local id = "cdisp" .. d.guid .. k
        local hov = inrect(M.x, M.y, bx_, byy, bw, sw_h) and (not State.active or State.active.id == id)
        if hov and M.lpress and not State.active then State.active = { id = id } end
        local on = disp == k
        rrect(bx_, byy, bw, sw_h, px(3), on and C.accent or (hov and C.button_hover or C.button))
        local color = on and C.accent_text or C.text
        col(color)
        local cx, cy = bx_ + bw / 2, byy + sw_h / 2
        if icons[k] == "coll" then
          gfx.rect(floor(cx - px(1)), floor(cy - px(4)), px(2), px(8), 1)
        elseif icons[k] == "curve" then
          gfx.line(cx - px(5), cy + px(4), cx, cy - px(1), 1)
          gfx.line(cx, cy - px(1), cx + px(5), cy - px(3), 1)
        else
          local lx, ly = cx - px(6), cy
          for s = 1, 6 do
            local nx, ny = cx - px(6) + s * px(2), cy + ((s % 2 == 0) and -px(4) or px(3)) * (s / 6)
            gfx.line(lx, ly, nx, ny, 1)
            lx, ly = nx, ny
          end
        end
        if hov and M.lrel and State.active and State.active.id == id then set(P.DISP, k, "Compressor display") end
        if hov then State.status = ({ [0] = "Collapsed", "Transfer Curve", "Activity view" })[k] end
      end
    end
  end

  -- Peak / RMS / Expand and Lin / Log
  do
    local lg = get(P.ENV) >= 0.5
    local function modes(bx_, by_, bw_, vertical, lin_only)
      for k, name in ipairs(lin_only and {} or { "Peak", "RMS", "Expand" }) do
        local w_ = vertical and bw_ or (k == 3 and px(42) or px(34))
        if button("cmode" .. d.guid .. k, bx_, by_, w_, sw_h, name, mode == k - 1) then set(P.MODE, k - 1, "Compressor mode") end
        if vertical then by_ = by_ + sw_h + px(3) else bx_ = bx_ + w_ + px(2) end
      end
      if vertical then by_ = by_ + px(4) elseif not lin_only then bx_ = bx_ + px(6) end
      local lw = vertical and floor((bw_ - px(2)) / 2) or px(28)
      if button("clin" .. d.guid, bx_, by_, lw, sw_h, "Lin", not lg) then set(P.ENV, 0, "Envelope") end
      if button("clog" .. d.guid, bx_ + lw + px(2), by_, lw, sw_h, "Log", lg) then set(P.ENV, 1, "Envelope") end
      if inrect(M.x, M.y, bx_, by_, 2 * lw + px(2), sw_h) then
        State.status = lg and "Log: strongly compressed peaks release faster (smoother)" or "Lin: attack and release alone set the speed"
      end
    end
    if disp == 0 and Cm.modes_below(h) then
      -- two rows under the knobs: Peak / RMS / Expand, then Lin / Log
      local bx_, by_ = ix + dw_all + px(8) + px(4), top + 2 * D.cellh + px(4)
      for k, name in ipairs({ "Peak", "RMS", "Expand" }) do
        local w_ = k == 3 and px(46) or px(38)
        if button("cmode" .. d.guid .. k, bx_, by_, w_, sw_h, name, mode == k - 1) then set(P.MODE, k - 1, "Compressor mode") end
        bx_ = bx_ + w_ + px(2)
      end
      modes(ix + dw_all + px(8) + px(4), by_ + sw_h + px(3), 0, false, true)
    elseif disp == 0 then
      modes(ix + px(22), top, px(56), true)
    else modes(ix, top + dh + sw_h + px(6), dw, false) end
  end

  -- the knobs: Ratio, Attack, Release (A: auto) / Knee, Dry/Wet, Look Ahead
  local kx0 = ix + dw_all + px(8)
  local cols = Cm.knob_cols(h)
  local auto = get(P.AUTO) >= 0.5
  local knobs = {
    { P.RA, "Ratio", function()
        local v = get(P.RA)
        if mode == 2 then return string.format("1 : %.2f", 2 - 1 / max(1, v >= 99.99 and 1e9 or v)) end
        return v >= 99.99 and "inf : 1" or string.format("%.2f : 1", v)
      end },
    { P.AT, "Attack", function()
      local v = get(P.AT)
      return string.format(v < 10 and "%.2f ms" or (v < 100 and "%.1f ms" or "%.0f ms"), v)
    end },
    { P.RE, "Release", function()
        if auto then return "Auto" end
        local v = get(P.RE)
        return string.format(v < 100 and "%.1f ms" or "%.0f ms", v)
      end },
    { P.KN, "Knee", function() return string.format("%.1f dB", get(P.KN)) end },
    { P.DW, "Dry/Wet", function() return string.format("%.0f %%", get(P.DW)) end },
    { P.LA, "Look Ahead" },
  }
  for i, k in ipairs(knobs) do
    local c_, r_ = (i - 1) % cols, floor((i - 1) / cols)
    local kx, ky = kx0 + c_ * D.cellw, top + r_ * D.cellh
    if k[1] == P.LA then
      -- Look Ahead: a chooser, (0 / 1 / 10 ms)
      local la = floor(get(P.LA) + 0.5)
      text("Look Ahead", kx + px(2), ky + px(1), D.cellw - px(4), px(14), C.dim, 5, 2)
      if Drag.dropdown("cla" .. d.guid, kx + px(6), ky + px(22), D.cellw - px(12), px(18), ({ "0 ms", "1 ms", "10 ms" })[la + 1]) then
        State.menu_req = { kind = "complook", d = d, at = { x = kx + px(6), y = ky + px(22), w = D.cellw - px(12), h = px(18) } }     -- (at the end of the frame: the device is drawn whole behind it)
      end
      if inrect(M.x, M.y, kx, ky, D.cellw, px(44)) then State.status = "Look ahead: the audio is delayed so the compressor sees peaks coming (REAPER compensates)" end
    else
      local cv = Cm.CURVE[k[1]]
      local map_mode, map_rack, map_state = Drag.map_mode(tr, d)
      -- (mapped: as any mapped knob -- its base, the arc to where it is modulated, the handle, device_view.lua)
      local kid = "ck" .. d.guid .. k[1]
      local info, inp, k_setter, can_drag, base_pos, live_pos, warp = Drag.mapped_curve_knob(tr, d, k[1], kid, k[2], kx, ky,
        map_rack, cv.pos, cv.val, function(new_value, commit)
          if new_value then r.TrackFX_SetParam(tr, d.addr, k[1], cv.val(new_value)) end
          if commit then r.Undo_OnStateChangeEx2(0, "Adjust " .. k[2], 2, -1) end
        end)
      local mapped = info.route or info.control
      local hov, k_clicked = knob_cell(tr, kid, kx, ky, k[2], base_pos or cv.pos(get(k[1])), k[3], not d.enabled or (k[1] == P.RE and auto) or info.mapped_total,
        k_setter, not map_mode and can_drag, nil, not mapped and function() set(k[1], cv.def, "Reset " .. k[2]) end or nil,
        not mapped and function() Op.touch_param(tr, d.addr, k[1]) end or nil, nil, nil, live_pos)
      if hov then State.status = k[2] .. ":  " .. k[3]() end
      Drag.map_draw(tr, d, k[1], info, kid, kx, ky, D.cellw, "knob", inp, info.v, hov, warp)
      Drag.map_target(tr, d, k[1], k[2], kx, ky, D.cellw, D.cellh, hov, k_clicked, map_mode, map_rack, map_state)
      if k[1] == P.RE then
        -- A: auto release
        local ax, ay = kx + D.cellw - px(17), ky + px(16)
        if button("cauto" .. d.guid, ax, ay, px(15), px(14), "A", auto) then set(P.AUTO, auto and 0 or 1, "Auto Release") end
        if inrect(M.x, M.y, ax, ay, px(15), px(14)) then State.status = "Auto release: the release follows the material" end
      end
    end
  end

  -- the meters: Thresh (the detector level, the threshold on it) left of the display; GR and Out (the
  -- output, its gain on it) on the right with Makeup under them
  local mx = kx0 + cols * D.cellw + px(6)
  local mcw = px(Cm.MCW)
  local mtop, mbot = top + px(15), bot - px(36)
  local mh = mbot - mtop
  local function MY(db) return mtop + (6 - clamp(db, LO, 6)) / (6 - LO) * mh end
  local function meter(cx0, label, db, fill)
    local cx = cx0 + mcw / 2
    text(label, cx0, top, mcw, px(13), C.dim, 5, 2)
    local bx_, bw_ = floor(cx - px(4)), px(8)
    rect(bx_, mtop, bw_, mh, C.field)
    if db and db > LO then
      local yy = MY(db)
      rect(bx_, yy, bw_, mbot - yy, db > 0 and C.offline or (fill or C.meter))
    end
    return cx, bx_, bw_
  end
  local _, bx0 = meter(tx, "Thresh", meter_state.alive and meter_state.det or nil)
  local ty_ = MY(th)
  col(C.text)
  gfx.triangle(bx0 - px(5), ty_ - px(4), bx0 - px(5), ty_ + px(4), bx0 - 1, ty_)
  rect(bx0, floor(ty_), px(8), 1, C.text)
  local hv0 = inrect(M.x, M.y, tx, mtop - px(4), mcw, mh + px(8)) and (not State.active or State.active.id == "mth" .. d.guid)
  Cm.th_drag(tr, d, "mth" .. d.guid, hv0, th, (6 - LO) / mh, false)
  text(Sampler.Comp.fmt_db(th), tx - px(4), mbot + px(3), mcw + px(8), px(13), C.text, 5, 2)
  if hv0 then State.status = "Threshold " .. Sampler.Comp.fmt_db(th) end
  do
    local k = 0
    local cx = mx + k * mcw + mcw / 2
    text("GR", mx + k * mcw, top, mcw, px(13), C.dim, 5, 2)
    local bx_, bw_ = floor(cx - px(4)), px(8)
    rect(bx_, mtop, bw_, mh, C.field)
    local reduction = meter_state.gr or 0
    if reduction > 0.05 then
      rect(bx_, mtop, bw_, clamp(reduction / 24, 0, 1) * mh, Cm.GR_COL)
    elseif reduction < -0.05 then rect(bx_, mtop, bw_, clamp(-reduction / 24, 0, 1) * mh, C.meter) end
    for _, t in ipairs({ 6, 12, 18 }) do rect(bx_ + bw_, floor(mtop + t / 24 * mh), px(2), 1, C.dim) end
    text(string.format("%.1f", -reduction), mx + k * mcw - px(2), mbot + px(3), mcw + px(4), px(13), C.dim, 5, 2)
    if inrect(M.x, M.y, mx + k * mcw, mtop, mcw, mh) then State.status = string.format("Gain reduction %.1f dB", reduction) end
  end
  local og = get(P.OUT)
  local _, bx2 = meter(mx + mcw, "Out", meter_state.alive and meter_state.out or nil)
  local function GY(v) return mtop + (36 - clamp(v, -36, 36)) / 72 * mh end
  local gy_ = GY(og)
  col(C.text)
  gfx.triangle(bx2 + px(8) + px(4), gy_ - px(4), bx2 + px(8) + px(4), gy_ + px(4), bx2 + px(8), gy_)
  do
    local id = "mout" .. d.guid
    local hover = inrect(M.x, M.y, mx + mcw, mtop - px(4), mcw, mh + px(8)) and (not State.active or State.active.id == id)
    if hover and M.lpress and not State.active then
      if M.dbl then
        set(P.OUT, 0, "Reset Output")
        State.active = { id = "swallow" }
      else State.active = { id = id, v = og, drag = Drag.begin() } end
    end
    if State.active and State.active.id == id then
      if M.lb and State.active.drag then
        local dy = Drag.delta(State.active.drag)
        if dy ~= 0 then
          State.active.v = clamp(State.active.v - dy * 72 / mh * (M.shift and 0.1 or 1), -36, 36)
          set(P.OUT, State.active.v)
          State.active.changed = true
        end
      end
      if M.lrel then
        Drag.finish(State.active.drag)
        if State.active.changed then r.Undo_OnStateChangeEx2(0, "Adjust Output", 2, -1) end
      end
    end
    if hover then State.status = string.format("Output %.2f dB", og) end
  end
  text(string.format("%.1f dB", og), mx + mcw - px(4), mbot + px(3), mcw + px(8), px(13), C.text, 5, 2)
  local mk = get(P.MK) >= 0.5
  if button("cmk" .. d.guid, mx + px(2), bot - px(16), 2 * mcw - px(4), px(16), "Makeup", mk) then set(P.MK, mk and 0 or 1, "Makeup") end
  if inrect(M.x, M.y, mx + px(2), bot - px(16), 2 * mcw - px(4), px(16)) then
    State.status = string.format("Makeup: the output follows threshold and ratio (%+.1f dB)", -Cm.gc(0, th, ra, kn, mode))
  end
end
