-- @license MIT
-- The EQ view, for ReaEQ (the Band EQ) and the M/S EQ. Part of MXS Chain.

local ctx = ...
local r, U, TITLE, floor, max, min = ctx.r, ctx.U, ctx.TITLE, ctx.floor, ctx.max, ctx.min
local abs, clamp, State, cfg, prefs, D = ctx.abs, ctx.clamp, ctx.State, ctx.cfg, ctx.prefs, ctx.D
local px, C, mix, col, rect, inrect = ctx.px, ctx.C, ctx.mix, ctx.col, ctx.rect, ctx.inrect
local rrect, rframe, fit, text, M = ctx.rrect, ctx.rframe, ctx.fit, ctx.text, ctx.M
local button, Drag, lock, track_by_guid = ctx.button, ctx.Drag, ctx.lock, ctx.track_by_guid
local track_label, track_color, scp = ctx.track_label, ctx.track_color, ctx.scp
local traverse, insert_addr, queue, Op = ctx.traverse, ctx.insert_addr, ctx.queue, ctx.Op
local custom_action_name, add_fx, Menu = ctx.custom_action_name, ctx.add_fx, ctx.Menu
local popup, Wave, Sampler, Sends = ctx.popup, ctx.Wave, ctx.Sampler, ctx.Sends
local knob_cell, hbar, Simpler, Drum = ctx.knob_cell, ctx.hbar, ctx.Simpler, ctx.Drum

---------------------------------------------------------------------------
-- the EQ view, for ReaEQ (the Band EQ) and the M/S EQ (response curve, draggable band
-- nodes, band switches, per-band controls). Uses REAPER's ReaEQ API
-- (TrackFX_GetEQParam / SetEQParam / ...BandEnabled), so values are set in
-- Hz / dB / octaves directly.
---------------------------------------------------------------------------

Sampler.EQ = {
  sel = {},
  -- API band types
  NAMES = { [0] = "Low Cut", [1] = "Low Shelf", [2] = "Bell", [3] = "Notch", [4] = "High Shelf", [5] = "High Cut",
    [6] = "Band Pass", [7] = "Parallel BP" },
  ORDER = { 0, 1, 2, 3, 4, 5, 6 },
  -- ReaEQ's own BANDTYPE codes for each API type (first one that reads back right wins)
  CODES = { [0] = { 4 }, [1] = { 0 }, [2] = { 8, 2, 9 }, [3] = { 6 }, [4] = { 1 }, [5] = { 3 }, [6] = { 7 }, [7] = { 10 } },
  COLORS = { { 0.93, 0.55, 0.24 }, { 0.95, 0.80, 0.25 }, { 0.62, 0.84, 0.30 }, { 0.30, 0.80, 0.55 },
    { 0.30, 0.72, 0.92 }, { 0.48, 0.55, 0.95 }, { 0.78, 0.48, 0.92 }, { 0.92, 0.42, 0.62 } },
  RANGE = 15,   -- dB shown above / below 0
  GAIN_MAX = 20,  -- band gains are limited to +-20 dB
  cache = {},
}

-- the M/S EQ: its JSFX; per band, six sliders (on, type, freq, gain, bandwidth, channel), then Output
Sampler.EQ.FX = "JS:FX Device Rack/fxdr_eq"
Sampler.EQ.CHANNELS = { [0] = "Stereo", "Left", "Right", "Mid", "Side" }

-- the bands of a ReaEQ (or the M/S EQ), in band order: { bt = api type, bi = index of that type, pf, pg,
-- pq = params; the M/S EQ's also pon (on), pc (channel) }
function Sampler.EQ.bands(tr, d)
  local E = Sampler.EQ
  local np = r.TrackFX_GetNumParams(tr, d.addr)
  local cached = E.cache[d.guid]
  local now = r.time_precise()
  if cached and cached.np == np and now - cached.t < 0.3 then return cached.list, cached.master end
  if d.fxeq then
    local list = {}
    for b = 0, 7 do
      local p0 = b * 6
      list[b + 1] = { bt = floor(r.TrackFX_GetParam(tr, d.addr, p0 + 1) + 0.5), bi = b, n = b + 1,
        pon = p0, pf = p0 + 2, pg = p0 + 3, pq = p0 + 4, pc = p0 + 5 }
    end
    E.cache[d.guid] = { np = np, t = now, list = list, master = 48 }
    return list, 48
  end
  local list, by, master = {}, {}, nil
  for p = 0, np - 1 do
    local ok, bt, bi, pt = r.TrackFX_GetEQParam(tr, d.addr, p)
    if ok == true and bt and bi and pt then
      if bt < 0 then
        master = master or p
      else
        local key = bt .. ":" .. bi
        local band = by[key]
        if not band then
          band = { bt = bt, bi = bi, n = #list + 1 }
          by[key] = band
          list[#list + 1] = band
        end
        if pt == 0 then
          band.pf = p
        elseif pt == 1 then
          band.pg = p
        elseif pt == 2 then
          band.pq = p
        end
      end
    end
  end
  E.cache[d.guid] = { np = np, t = now, list = list, master = master }
  return list, master
end

-- ReaEQ's filters, measured from ReaEQ itself (its plug-in run on impulses, 0.000 dB error at
-- 44.1 and 48 kHz for every type): RBJ biquads with the bandwidth in octaves, where
--   * the bandwidth warp w0/sin(w0) is capped at pi/2 (above fs/4),
--   * shelves use the RBJ shelf slope S = 1/bandwidth^2, at most 1.2.
-- The curve uses the project's sample rate.
function Sampler.EQ.fs()
  local E = Sampler.EQ
  local now = r.time_precise()
  if E.fs_v and now - (E.fs_t or 0) < 2 then return E.fs_v end
  local fs = r.GetSetProjectInfo(0, "PROJECT_SRATE", 0, false)
  if not fs or fs < 8000 or r.GetSetProjectInfo(0, "PROJECT_SRATE_USE", 0, false) == 0 then
    local ok, v = r.GetAudioDeviceInfo("SRATE", "")
    fs = ok and tonumber(v) or fs
  end
  if not fs or fs < 8000 then fs = 48000 end
  E.fs_v, E.fs_t = fs, now
  return fs
end

function Sampler.EQ.coefs(bt, f, g, bw)
  local fs = Sampler.EQ.fs()
  f = clamp(f or 1000, 10, fs * 0.499)
  local w0 = 2 * math.pi * f / fs
  local cs, sn = math.cos(w0), math.sin(w0)
  local A = 10 ^ ((g or 0) / 40)
  bw = clamp(bw or 1, 0.01, 8)
  local b0, b1, b2, a0, a1, a2
  if bt == 1 or bt == 4 then
    local S = min(1.2, 1 / (bw * bw))
    local alpha = sn / 2 * math.sqrt(max(0, (A + 1 / A) * (1 / S - 1) + 2))
    local sq = 2 * math.sqrt(A) * alpha
    if bt == 1 then
      b0, b1, b2 = A * ((A + 1) - (A - 1) * cs + sq), 2 * A * ((A - 1) - (A + 1) * cs), A * ((A + 1) - (A - 1) * cs - sq)
      a0, a1, a2 = (A + 1) + (A - 1) * cs + sq, -2 * ((A - 1) + (A + 1) * cs), (A + 1) + (A - 1) * cs - sq
    else
      b0, b1, b2 = A * ((A + 1) + (A - 1) * cs + sq), -2 * A * ((A - 1) + (A + 1) * cs), A * ((A + 1) + (A - 1) * cs - sq)
      a0, a1, a2 = (A + 1) - (A - 1) * cs + sq, 2 * ((A - 1) - (A + 1) * cs), (A + 1) - (A - 1) * cs - sq
    end
    return { b0, b1, b2, a0, a1, a2, fs }
  end
  local X = (w0 < math.pi / 2) and (w0 / sn) or (math.pi / 2)
  local y = math.log(2) / 2 * bw * X
  local alpha = sn * (math.exp(y) - math.exp(-y)) / 2
  if bt == 2 then
    b0, b1, b2, a0, a1, a2 = 1 + alpha * A, -2 * cs, 1 - alpha * A, 1 + alpha / A, -2 * cs, 1 - alpha / A
  elseif bt == 5 then
    b0, b1, b2, a0, a1, a2 = (1 - cs) / 2, 1 - cs, (1 - cs) / 2, 1 + alpha, -2 * cs, 1 - alpha
  elseif bt == 0 then
    b0, b1, b2, a0, a1, a2 = (1 + cs) / 2, -(1 + cs), (1 + cs) / 2, 1 + alpha, -2 * cs, 1 - alpha
  elseif bt == 3 then
    b0, b1, b2, a0, a1, a2 = 1, -2 * cs, 1, 1 + alpha, -2 * cs, 1 - alpha
  else
    b0, b1, b2, a0, a1, a2 = alpha, 0, -alpha, 1 + alpha, -2 * cs, 1 - alpha
  end
  return { b0, b1, b2, a0, a1, a2, fs }
end

function Sampler.EQ.mag_db(coefs, f)
  local w = 2 * math.pi * f / (coefs[7] or 48000)
  local cr, ci, c2r, c2i = math.cos(w), -math.sin(w), math.cos(2 * w), -math.sin(2 * w)
  local nr, ni = coefs[1] + coefs[2] * cr + coefs[3] * c2r, coefs[2] * ci + coefs[3] * c2i
  local dr, di = coefs[4] + coefs[5] * cr + coefs[6] * c2r, coefs[5] * ci + coefs[6] * c2i
  local m2 = (nr * nr + ni * ni) / max(1e-20, dr * dr + di * di)
  return 10 * math.log(max(m2, 1e-20), 10)
end

function Sampler.EQ.band_on(tr, d, b)
  if d.fxeq then return r.TrackFX_GetParam(tr, d.addr, b.pon) >= 0.5 end
  return r.TrackFX_GetEQBandEnabled(tr, d.addr, b.bt, b.bi) == true
end

-- change a band's filter type (BANDTYPEx with ReaEQ's own codes; verified by reading back)
function Sampler.EQ.set_enabled(tr, d, band, enabled)
  if d.fxeq then
    r.TrackFX_SetParam(tr, d.addr, band.pon, enabled and 1 or 0)
    return
  end
  r.TrackFX_SetEQBandEnabled(tr, d.addr, band.bt, band.bi, enabled)
  -- REAPER does not record this API change in Undo by itself. Reapply an
  -- unchanged ReaEQ parameter so the enclosing block captures the FX state.
  local p = band.pf or 0
  r.TrackFX_SetParamNormalized(tr, d.addr, p, r.TrackFX_GetParamNormalized(tr, d.addr, p))
end

function Sampler.EQ.set_type(tr, d, band_n, bt)
  local E = Sampler.EQ
  local list = E.bands(tr, d)
  local band = list[band_n]
  if not band then return false end
  if d.fxeq then
    r.TrackFX_SetParam(tr, d.addr, band.pon + 1, bt)
    E.cache[d.guid] = nil
    return true
  end
  for _, code in ipairs(E.CODES[bt] or {}) do
    scp(tr, d.addr, "BANDTYPE" .. (band_n - 1), tostring(code))
    E.cache[d.guid] = nil
    local ok, nbt = r.TrackFX_GetEQParam(tr, d.addr, band.pf or ((band_n - 1) * 3))
    if ok == true and nbt == bt then return true end
  end
  return false
end

function Sampler.EQ.type_menu(tr, d, band_n)
  local E = Sampler.EQ
  local list = E.bands(tr, d)
  local band = list[band_n]
  if not band then return end
  local items = {}
  for _, bt in ipairs(E.ORDER) do
    items[#items + 1] = { E.NAMES[bt], function()
      r.Undo_BeginBlock()
      local ok = E.set_type(tr, d, band_n, bt)
      r.Undo_EndBlock("EQ band type", -1)
      if not ok then r.MB("ReaEQ didn't accept that band type here.", TITLE, 0) end
    end, checked = band.bt == bt }
  end
  items[#items + 1] = "-"
  local on = E.band_on(tr, d, band)
  items[#items + 1] = { on and "Switch band off" or "Switch band on", function()
    r.Undo_BeginBlock2(0)
    E.set_enabled(tr, d, band, not on)
    r.Undo_EndBlock2(0, "EQ band on/off", 2)
  end }
  popup(items)
end

-- the M/S EQ: what a band works on
function Sampler.EQ.chan_menu(tr, d, band_n)
  local E = Sampler.EQ
  local band = E.bands(tr, d)[band_n]
  if not (band and band.pc) then return end
  local cur = floor(r.TrackFX_GetParam(tr, d.addr, band.pc) + 0.5)
  local items = {}
  for c = 0, 4 do
    items[#items + 1] = { E.CHANNELS[c], function()
      r.TrackFX_SetParam(tr, d.addr, band.pc, c)
      r.Undo_OnStateChangeEx2(0, "EQ band channel", 2, -1)
    end, checked = cur == c }
  end
  popup(items)
end

-- Values: ReaEQ's own normalized parameters, converted with a table built once from
-- ReaEQ's formatting (normalized -> Hz / dB / octaves). Reading and writing the raw
-- normalized values keeps dragging smooth: no rounding of display text, no unit guessing.
Sampler.EQ.maps = {}
function Sampler.EQ.parse(text)
  text = text or ""
  if text:find("inf") then return -150 end
  local v = tonumber(text:match("[%-%+]?%d+%.?%d*"))
  if v and text:lower():find("k") then v = v * 1000 end
  return v
end

function Sampler.EQ.map(tr, d, p, pt)
  local E = Sampler.EQ
  local map = E.maps[pt]
  if map then return map end
  local N = 200
  map = {}
  for i = 0, N do
    local _, s = r.TrackFX_FormatParamValueNormalized(tr, d.addr, p, i / N, "")
    map[i + 1] = E.parse(s) or (i > 0 and map[i]) or 0
  end
  map.up = map[N + 1] >= map[1]
  -- frequencies are exponential: interpolate them in the log domain (exact between table points)
  if pt == 0 and map[1] > 0 then
    map.log = true
    for i = 1, N + 1 do map[i] = math.log(max(map[i], 1e-3)) end
  end
  -- the display text is rounded (e.g. "1.0kHz" for 1000..1049 Hz): when the table follows a
  -- straight line (in the log domain for frequency) within that rounding, use the exact line
  local a0, a1 = map[1], map[N + 1]
  local dev = 0
  for i = 0, N do dev = max(dev, abs(map[i + 1] - (a0 + (a1 - a0) * i / N))) end
  local tol = (pt == 0) and 0.06 or (abs(a1 - a0) * 0.01 + 0.06)
  if dev <= tol then
    for i = 0, N do map[i + 1] = a0 + (a1 - a0) * i / N end
  end
  E.maps[pt] = map
  return map
end

-- normalized -> value
function Sampler.EQ.to_val(map, new_value)
  local N = #map - 1
  local x = clamp(new_value, 0, 1) * N
  local i = floor(x)
  local v
  if i >= N then v = map[N + 1] else v = map[i + 1] + (map[i + 2] - map[i + 1]) * (x - i) end
  return map.log and math.exp(v) or v
end

-- value -> normalized (the table is monotonic)
function Sampler.EQ.to_norm(map, v)
  if map.log then v = math.log(max(v, 1e-3)) end
  local N = #map - 1
  local lo, hi = 1, N + 1
  local function less(a, b)
    if map.up then return a < b else return a > b end
  end
  if not less(map[1], v) then return 0 end
  if not less(v, map[N + 1]) then return 1 end
  while hi - lo > 1 do
    local mid = floor((lo + hi) / 2)
    if less(map[mid], v) then lo = mid else hi = mid end
  end
  local a, b = map[lo], map[hi]
  local t = (b ~= a) and (v - a) / (b - a) or 0
  return ((lo - 1) + clamp(t, 0, 1)) / N
end

-- a band parameter in display units / set from display units
function Sampler.EQ.get(tr, d, p, pt)
  if not p then return nil end
  -- (its sliders are in dB / octaves; the frequency, a log slider, reaches the API as its natural log)
  if d.fxeq then
    local v = r.TrackFX_GetParam(tr, d.addr, p)
    return pt == 0 and math.exp(v) or v
  end
  return Sampler.EQ.to_val(Sampler.EQ.map(tr, d, p, pt), r.TrackFX_GetParamNormalized(tr, d.addr, p))
end
function Sampler.EQ.set(tr, d, p, pt, v)
  if not p then return end
  if d.fxeq then
    local lim = ({ [0] = { 20, 20000 }, [1] = { -20, 20 }, [2] = { 0.01, 8 } })[pt]
    if lim then v = clamp(v, lim[1], lim[2]) end
    r.TrackFX_SetParam(tr, d.addr, p, pt == 0 and math.log(v) or v)
    return
  end
  r.TrackFX_SetParamNormalized(tr, d.addr, p, Sampler.EQ.to_norm(Sampler.EQ.map(tr, d, p, pt), v))
end

-- the gain-type filters (Scale and Adaptive Q apply to these)
function Sampler.EQ.has_gain(bt) return bt == 1 or bt == 2 or bt == 4 end

-- Q <-> bandwidth in octaves
function Sampler.EQ.q_of(bw)
  bw = clamp(bw or 1, 0.01, 8)
  local p = 2 ^ bw
  return math.sqrt(p) / (p - 1)
end
function Sampler.EQ.bw_of(q)
  local x = 1 / (2 * clamp(q, 0.05, 40))
  return 2 / math.log(2) * math.log(x + math.sqrt(x * x + 1))
end

-- Adaptive Q (the Q grows with the boost or cut, like classic analog EQs): effective Q = your Q x (1 + |gain| / 12 dB), so a 12 dB boost
-- doubles it and the band gets narrower the more it boosts / cuts
function Sampler.EQ.adapt(g) return 1 + abs(g or 0) / 12 end

-- per device (track P_EXT): scale | unscaled gains | adaptive | your Qs
function Sampler.EQ.state(tr, d)
  local key = "P_EXT:FXDREQ" .. d.guid:gsub("[{}]", "")
  local _, raw = r.GetSetMediaTrackInfo_String(tr, key, "", false)
  local st = { key = key, scale = 1, base = {}, adaptive = false, qbase = {} }
  local parts = {}
  for v in (raw .. "|"):gmatch("([^|]*)|") do parts[#parts + 1] = v end
  if parts[1] and tonumber(parts[1]) then
    st.scale = tonumber(parts[1])
    local i = 0
    for v in ((parts[2] or "") .. ","):gmatch("([^,]*),") do
      i = i + 1
      st.base[i] = tonumber(v)
    end
    st.adaptive = parts[3] == "1"
    i = 0
    for v in ((parts[4] or "") .. ","):gmatch("([^,]*),") do
      i = i + 1
      st.qbase[i] = tonumber(v)
    end
  end
  return st
end
function Sampler.EQ.save_state(tr, st)
  local gains, qs = {}, {}
  for i = 1, 16 do
    gains[i] = st.base[i] and string.format("%.4f", st.base[i]) or ""
    qs[i] = st.qbase[i] and string.format("%.4f", st.qbase[i]) or ""
  end
  r.GetSetMediaTrackInfo_String(tr, st.key, string.format("%.4f", st.scale) .. "|" .. table.concat(gains, ",") .. "|" ..
    (st.adaptive and "1" or "0") .. "|" .. table.concat(qs, ","), true)
end

-- set the scale: every gain band follows its unscaled gain
function Sampler.EQ.set_scale(tr, d, scale)
  local E = Sampler.EQ
  local st = E.state(tr, d)
  local list = E.bands(tr, d)
  for i, band in ipairs(list) do
    if band.pg and E.has_gain(band.bt) then
      local g = E.get(tr, d, band.pg, 1)
      if not st.base[i] or (abs(st.scale) > 0.01 and abs(g - st.base[i] * st.scale) > 0.05) then
        st.base[i] = abs(st.scale) > 0.01 and g / st.scale or g
      end
      E.set(tr, d, band.pg, 1, clamp(st.base[i] * scale, -E.GAIN_MAX, E.GAIN_MAX))
    end
  end
  st.scale = scale
  E.save_state(tr, st)
end

-- a band's gain set by hand: remember its unscaled value
function Sampler.EQ.set_gain(tr, d, band_n, band, g)
  local E = Sampler.EQ
  E.set(tr, d, band.pg, 1, g)
  local st = E.state(tr, d)
  if abs(st.scale - 1) > 1e-6 or st.base[band_n] then
    st.base[band_n] = abs(st.scale) > 0.01 and g / st.scale or g
    E.save_state(tr, st)
  end
end

-- a band's Q set by hand (with Adaptive Q: that is the Q at 0 dB)
function Sampler.EQ.set_q(tr, d, band_n, band, q)
  local E = Sampler.EQ
  local st = E.state(tr, d)
  local g = E.has_gain(band.bt) and (E.get(tr, d, band.pg, 1) or 0) or 0
  if st.adaptive and E.has_gain(band.bt) then
    st.qbase[band_n] = q
    E.save_state(tr, st)
    q = q * E.adapt(g)
  end
  E.set(tr, d, band.pq, 2, E.bw_of(q))
end

-- with Adaptive Q on: keep each gain band's Q at qbase x adapt(gain), whatever changed the gain
function Sampler.EQ.apply_adaptive(tr, d, st, list)
  local E = Sampler.EQ
  local changed = false
  st.lastg = st.lastg or {}
  E.lastg = E.lastg or {}
  local lastg = E.lastg[d.guid] or {}
  E.lastg[d.guid] = lastg
  for i, band in ipairs(list) do
    if band.pq and band.pg and E.has_gain(band.bt) then
      local g = E.get(tr, d, band.pg, 1) or 0
      local qa = E.q_of(E.get(tr, d, band.pq, 2))
      if not st.qbase[i] then
        st.qbase[i] = qa / E.adapt(g)
        changed = true
      elseif lastg[i] and abs(g - lastg[i]) < 0.01 and abs(qa - st.qbase[i] * E.adapt(g)) > 0.02 * qa then
        st.qbase[i] = qa / E.adapt(g)
        changed = true   -- the Q was changed elsewhere (ReaEQ's window)
      end
      local want = st.qbase[i] * E.adapt(g)
      if abs(qa - want) > 0.005 * want then E.set(tr, d, band.pq, 2, E.bw_of(want)) end
      lastg[i] = g
    end
  end
  if changed then E.save_state(tr, st) end
end

-- the default Band EQ
Sampler.EQ.PLAN = { { 0, 30, 0, 0.71, false }, { 1, 80, 0, 0.71, true }, { 2, 200, 0, 0.71, true },
  { 2, 500, 0, 0.71, true }, { 2, 1000, 0, 0.71, true }, { 2, 2500, 0, 0.71, true }, { 4, 6000, 0, 0.71, true },
  { 5, 18000, 0, 0.71, false } }
Sampler.EQ.DEF_FILE = r.GetResourcePath() .. "/Data/FXDR Band EQ default.txt"

function Sampler.EQ.default_plan()
  local file = io.open(Sampler.EQ.DEF_FILE, "r")
  if not file then return Sampler.EQ.PLAN, nil end
  local plan, extra = {}, { scale = 1, adaptive = false }
  for line in file:lines() do
    local bt, fr, g, q, on = line:match("^band ([%d]+) ([%d%.]+) ([%-%d%.]+) ([%d%.]+) ([01])")
    if bt then plan[#plan + 1] = { tonumber(bt), tonumber(fr), tonumber(g), tonumber(q), on == "1" } end
    local sc = line:match("^scale ([%-%d%.]+)")
    if sc then extra.scale = tonumber(sc) end
    if line:match("^adaptive 1") then extra.adaptive = true end
  end
  file:close()
  if #plan == 0 then return Sampler.EQ.PLAN, nil end
  return plan, extra
end

function Sampler.EQ.save_default(tr, d)
  local E = Sampler.EQ
  local list = E.bands(tr, d)
  local st = E.state(tr, d)
  r.RecursiveCreateDirectory(r.GetResourcePath() .. "/Data", 0)
  local lines = { "# MXS Chain: the default EQ (type freq gain Q on)\n" }
  for i, band in ipairs(list) do
    local g = E.has_gain(band.bt) and (E.get(tr, d, band.pg, 1) or 0) or 0
    if st.base[i] and abs(st.scale) > 0.01 then g = st.base[i] end
    local q = (st.adaptive and st.qbase[i]) or E.q_of(E.get(tr, d, band.pq, 2))
    lines[#lines + 1] = string.format("band %d %.3f %.3f %.4f %d\n", band.bt, E.get(tr, d, band.pf, 0) or 1000, g, q,
      E.band_on(tr, d, band) and 1 or 0)
  end
  lines[#lines + 1] = string.format("scale %.4f\n", st.scale)
  lines[#lines + 1] = "adaptive " .. (st.adaptive and "1" or "0") .. "\n"
  if not U.save(E.DEF_FILE, table.concat(lines)) then
    r.MB("Could not write " .. E.DEF_FILE, TITLE, 0)
    return
  end
  r.MB("Saved: new Band EQs and M/S EQs start like this one.\n\n" .. E.DEF_FILE, TITLE, 0)
end

-- ReaEQ's bands live only in its saved state (REAPER 7.8 has no way to add one through the API: setting
-- BANDTYPE<count> does nothing). The state, decoded: int version, int band count, then 33 bytes per band
-- (int type, int enabled, double freq, double gain, double bandwidth, byte), then a trailer; REAPER's
-- 60-byte header before it holds the state's length (offset 48). Bands are added there.
Sampler.EQ.B64 = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
function Sampler.EQ.b64dec(text)
  text = text:gsub("[^%w%+/=]", "")
  local out, bits, nb = {}, 0, 0
  for i = 1, #text do
    local letter = text:sub(i, i)
    if letter == "=" then break end
    bits = (bits << 6) | (Sampler.EQ.B64:find(letter, 1, true) - 1)
    nb = nb + 6
    if nb >= 8 then
      nb = nb - 8
      out[#out + 1] = string.char((bits >> nb) & 0xFF)
    end
  end
  return table.concat(out)
end
function Sampler.EQ.b64enc(bytes)
  local out = {}
  for i = 1, #bytes, 3 do
    local a, b, c = bytes:byte(i, i + 2)
    local n = (a << 16) | ((b or 0) << 8) | (c or 0)
    out[#out + 1] = Sampler.EQ.B64:sub((n >> 18) + 1, (n >> 18) + 1) .. Sampler.EQ.B64:sub(((n >> 12) & 63) + 1, ((n >> 12) & 63) + 1)
      .. (b and Sampler.EQ.B64:sub(((n >> 6) & 63) + 1, ((n >> 6) & 63) + 1) or "=") .. (c and Sampler.EQ.B64:sub((n & 63) + 1, (n & 63) + 1) or "=")
  end
  return table.concat(out)
end
-- the first ReaEQ on track t gets n bands (new ones: bells at 1 kHz, set up afterwards). true if done
function Sampler.EQ.chunk_bands(track, n)
  local ok, ch = r.GetTrackStateChunk(track, "", false)
  if not ok then return false end
  local s0, e0 = ch:find('<VST "VST: ReaEQ[^\n]*\n')
  if not s0 then return false end
  local e1 = ch:find("\n>", e0, true)
  if not e1 then return false end
  local lines = {}
  for l in (ch:sub(e0 + 1, e1 - 1) .. "\n"):gmatch("([^\n]*)\n") do lines[#lines + 1] = l end
  if #lines < 3 then return false end
  local hdr = Sampler.EQ.b64dec(lines[1])
  local parts = {}
  for i = 2, #lines - 1 do parts[#parts + 1] = Sampler.EQ.b64dec(lines[i]) end
  local data = table.concat(parts)
  if #hdr < 52 or string.unpack("<i4", hdr, 49) ~= #data or #data < 8 then return false end
  local count = string.unpack("<i4", data, 5)
  -- (a state that says it holds more bands than it has room for is not one to add to)
  if count < 0 or #data < 8 + count * 33 then return false end
  if count >= n then return true end
  local rec = {}
  for _ = count + 1, n do rec[#rec + 1] = string.pack("<i4i4dddB", 8, 1, 1000, 1, 2, 1) end
  local at = 8 + count * 33
  local nd = data:sub(1, 4) .. string.pack("<i4", n) .. data:sub(9, at) .. table.concat(rec) .. data:sub(at + 1)
  local nh = hdr:sub(1, 48) .. string.pack("<i4", #nd) .. hdr:sub(53)
  local body = Sampler.EQ.b64enc(nh) .. "\n" .. Sampler.EQ.b64enc(nd) .. "\n" .. lines[#lines]
  return r.SetTrackStateChunk(track, ch:sub(1, e0) .. body .. ch:sub(e1), false)
end
-- give a ReaEQ n bands where it is: it goes to a temporary track for the edit (only that track reloads -
-- the other plug-ins on its track keep running) and comes back to its place. Returns its GUID there
function Sampler.EQ.grow(tr, guid, n)
  -- (only where track chunks can be read: else nothing is moved)
  local okc, chk = r.GetTrackStateChunk(tr, "", false)
  if not okc or type(chk) ~= "string" or chk == "" then return nil end
  traverse(tr)
  local d = State.tree.nodes[guid]
  if not d then return nil end
  local parent, pos = d.parent, d.pos
  local index = r.CountTracks(0)
  r.PreventUIRefresh(1)
  r.InsertTrackAtIndex(index, false)
  local tmp = r.GetTrack(0, index)
  r.TrackFX_CopyToTrack(tr, d.addr, tmp, 0, true)
  local ok = r.TrackFX_GetCount(tmp) == 1 and Sampler.EQ.chunk_bands(tmp, n)
  traverse(tr)
  local back = parent and State.tree.nodes[parent.guid] or nil
  r.TrackFX_CopyToTrack(tmp, 0, tr, insert_addr(back, pos), true)
  r.DeleteTrack(tmp)
  r.PreventUIRefresh(-1)
  traverse(tr)
  local list = back and back.children or State.tree.root
  local nd_ = list and list[pos + 1]
  Sampler.EQ.cache[guid] = nil
  return nd_ and nd_.guid, ok
end

-- set up a ReaEQ as Band EQ, all at once: the bands it lacks are added, then all are configured (the
-- default layout, or the one saved with "Save as default Band EQ")
Sampler.EQ.pending = {}
function Sampler.EQ.setup(tr, guid)
  local E = Sampler.EQ
  local d = Op.node(tr, guid)
  if not d then return end
  local plan, extra = E.default_plan()
  E.cache[d.guid] = nil
  if d.fxeq then
    -- (eight bands already: the plan's first eight, each on both channels)
    E.pending[guid] = { tr = tr, plan = plan, extra = extra, tries = 1000 }
    E.step_setup(tr, d)
    return guid
  end
  if #E.bands(tr, d) < #plan then
    local ng = E.grow(tr, guid, #plan)
    if ng then guid = ng end
    d = Op.node(tr, guid)
    if not d then return end
  end
  scp(tr, d.addr, "renamed_name", "Band EQ")
  E.cache[d.guid] = nil
  -- (all bands there: configured now; else - no track chunks - the old way: one band asked for per frame)
  local tries = #E.bands(tr, d) >= #plan and 1000 or 0
  E.pending[guid] = { tr = tr, plan = plan, extra = extra, tries = tries }
  E.step_setup(tr, d)
  return guid
end

function Sampler.EQ.step_setup(tr, d)
  local E = Sampler.EQ
  local job = E.pending[d.guid]
  if not job then return end
  E.cache[d.guid] = nil
  local list = E.bands(tr, d)
  local plan = job.plan
  if #list < #plan and job.tries < 40 then
    -- ask for one more band (index = the current count), then look again next frame
    job.tries = job.tries + 1
    scp(tr, d.addr, "BANDTYPE" .. #list, tostring(E.CODES[plan[#list + 1][1]][1]))
    E.cache[d.guid] = nil
    if #E.bands(tr, d) == #list then return end
    list = E.bands(tr, d)
    if #list < #plan then return end
  end
  E.pending[d.guid] = nil
  for i, pl in ipairs(plan) do
    list = E.bands(tr, d)
    if not list[i] then break end
    if list[i].bt ~= pl[1] then E.set_type(tr, d, i, pl[1]) end
    list = E.bands(tr, d)
    local band = list[i]
    if band then
      E.set(tr, d, band.pf, 0, pl[2])
      if band.pg then E.set(tr, d, band.pg, 1, pl[3] or 0) end
      if band.pq then E.set(tr, d, band.pq, 2, E.bw_of((pl[1] == 0 or pl[1] == 5) and 0.71 or (pl[4] or 0.71))) end
      E.set_enabled(tr, d, band, pl[5])
      if band.pc then r.TrackFX_SetParam(tr, d.addr, band.pc, 0) end
    end
  end
  local st = E.state(tr, d)
  st.adaptive = job.extra and job.extra.adaptive or false
  st.scale, st.base, st.qbase = 1, {}, {}
  E.save_state(tr, st)
  if job.extra and job.extra.scale and abs(job.extra.scale - 1) > 1e-6 then E.set_scale(tr, d, job.extra.scale) end
  E.cache[d.guid] = nil
end

Sampler.EQ.repaired = {}
function Sampler.EQ.draw(tr, d, x, y, w, h)
  local E = Sampler.EQ
  if E.pending[d.guid] then
    E.step_setup(tr, d)
    Drag.live = true
  end
  local list, master = E.bands(tr, d)
  -- a Band EQ left with fewer bands (the old setup could stop at ReaEQ's 5): made whole, once, with the
  -- default layout (one undo step)
  -- (only one the old setup left: ReaEQ's 5 bands with band 1 the default low cut at 30 Hz - a ReaEQ turned
  -- into a Band EQ view by hand keeps its own bands)
  local broken = not d.fxeq and #list == 5 and list[1].bt == 0 and list[1].pf and math.abs((E.get(tr, d, list[1].pf, 0) or 0) - 30) < 1
  if broken and not E.pending[d.guid] and not E.repaired[d.guid] then
    E.repaired[d.guid] = true
    local g = d.guid
    queue("Band EQ: all 8 bands", function()
      r.Undo_BeginBlock()
      E.setup(tr, g)
      r.Undo_EndBlock("Band EQ: all 8 bands", -1)
    end)
  end
  local st = E.state(tr, d)
  if st.adaptive then E.apply_adaptive(tr, d, st, list) end
  local pad = px(6)
  local ctrl_h = D.cellh + px(26)
  local lab_w = px(22)   -- dB labels on the right,
  local dx, dy, dw, dh = x + pad, y + pad, w - 2 * pad - lab_w, max(px(40), h - 2 * pad - ctrl_h)
  local R = E.RANGE
  local lf0, lf1 = math.log(20), math.log(20000)
  local function x_of_freq(f) return dx + dw * (math.log(clamp(f, 20, 20000)) - lf0) / (lf1 - lf0) end
  local function fx_(px_) return math.exp(lf0 + clamp((px_ - dx) / dw, 0, 1) * (lf1 - lf0)) end
  local function yg(g) return dy + dh / 2 - clamp(g, -R * 1.2, R * 1.2) / R * (dh / 2 - px(6)) end
  local function gy(py) return clamp((dy + dh / 2 - py) / (dh / 2 - px(6)) * R, -E.GAIN_MAX, E.GAIN_MAX) end
  rrect(dx, dy, dw + lab_w, dh, px(3), C.field)
  -- log frequency grid 20 Hz.. 20 kHz: every 1-9 x decade, decades brighter
  local dec = 10
  while dec <= 10000 do
    for k = 1, 9 do
      local f = dec * k
      if f >= 20 and f <= 20000 then rect(x_of_freq(f), dy, 1, dh, C.field_text, k == 1 and 0.17 or 0.06) end
    end
    dec = dec * 10
  end
  rect(x_of_freq(20000) - 1, dy, 1, dh, C.field_text, 0.17)
  for _, g in ipairs({ -12, -6, 0, 6, 12 }) do
    rect(dx, yg(g), dw, 1, C.field_text, g == 0 and 0.22 or 0.07)
    text(g > 0 and ("+" .. g) or tostring(g), dx + dw + px(1), yg(g) - px(6), lab_w - px(2), px(12), C.field_faint, 6, 2)
  end
  for _, tick in ipairs({ { 20, "20" }, { 50, "50" }, { 100, "100" }, { 200, "200" }, { 500, "500" }, { 1000, "1k" },
    { 2000, "2k" }, { 5000, "5k" }, { 10000, "10k" }, { 20000, "20k" } }) do
    local tx_ = x_of_freq(tick[1])
    gfx.setfont(2)
    local tw = gfx.measurestr(tick[2])
    text(tick[2], clamp(tx_ - tw / 2, dx + px(2), dx + dw - tw - px(2)), dy + dh - px(13), tw + px(2), px(12), C.field_faint, 4, 2)
  end
  -- bands: values, filters
  local bands = {}
  for i, band in ipairs(list) do
    local f = E.get(tr, d, band.pf, 0) or 1000
    local g = E.has_gain(band.bt) and (E.get(tr, d, band.pg, 1) or 0) or 0
    local bw = E.get(tr, d, band.pq, 2) or 1
    local on = E.band_on(tr, d, band)
    local ch = band.pc and floor(r.TrackFX_GetParam(tr, d.addr, band.pc) + 0.5) or 0
    bands[i] = { b = band, f = f, g = g, bw = bw, q = E.q_of(bw), on = on, c = E.coefs(band.bt, f, g, bw), ch = ch }
    -- bands without gain (cuts, notch, band pass): the dot's height shows the Q,
    -- (20 log10 Q = a cut filter's level at its frequency, so the dot sits on the curve)
    bands[i].dg = E.has_gain(band.bt) and g or 20 * math.log(max(bands[i].q, 0.01), 10)
  end
  -- summed response (its sums kept until a band, the sample rate or the width changes: working them out
  -- is most of the device's frame, and the curve is drawn every frame while meters move)
  local col_c = d.enabled and C.accent or C.faint
  local step = max(1, px(2))
  local parts = { dw, step }
  for _, band in ipairs(bands) do
    parts[#parts + 1] = band.on and string.format("%d:%.6g:%.6g:%.6g:%s", band.b.bt, band.f, band.g, band.bw, tostring(band.c[7])) or "-"
  end
  local key = table.concat(parts, "|")
  E.curves = E.curves or {}
  local curve = E.curves[d.guid]
  if not curve or curve.key ~= key then
    curve = { key = key, sums = {} }
    for xx = dx, dx + dw, step do
      local f = fx_(xx)
      local sum = 0
      for _, band in ipairs(bands) do
        if band.on then sum = sum + E.mag_db(band.c, f) end
      end
      curve.sums[#curve.sums + 1] = sum
    end
    E.curves[d.guid] = curve
  end
  local prev
  local i = 0
  for xx = dx, dx + dw, step do
    i = i + 1
    local yy = yg(curve.sums[i] or 0)
    local y0 = yg(0)
    if yy < y0 then
      rect(xx, yy, step, y0 - yy, col_c, 0.16)
    else
      rect(xx, y0, step, yy - y0, col_c, 0.16)
    end
    if prev then
      col(col_c)
      U.soft_line(xx - step, prev, xx, yy)
    end
    prev = yy
  end
  -- nodes (numbers centered in their dot)
  local sel = E.sel[d.guid] or 1
  local drag = State.active and State.active.id == "eqn" .. d.guid and State.active
  local hover_n
  if not State.active then
    local best
    for i, band in ipairs(bands) do
      local dd = (M.x - x_of_freq(band.f)) ^ 2 + (M.y - yg(band.dg)) ^ 2
      if i == sel then dd = dd - px(3) ^ 2 end   -- overlapping dots: the selected band wins
      if dd <= px(10) ^ 2 and (not best or dd < best) then hover_n, best = i, dd end
    end
  end
  -- draw order: the selected (and hovered) dot last, so it is never hidden under another one
  local order = {}
  for i = 1, #bands do
    if i ~= sel and i ~= hover_n then order[#order + 1] = i end
  end
  if hover_n and hover_n ~= sel then order[#order + 1] = hover_n end
  if bands[sel] then order[#order + 1] = sel end
  gfx.setfont(2)
  for _, i in ipairs(order) do
    local bb = bands[i]
    local nx, ny = floor(x_of_freq(bb.f) + 0.5), floor(yg(bb.dg) + 0.5)
    local color = E.COLORS[(i - 1) % 8 + 1]
    if not bb.on then color = mix(color, C.field, 0.6) end
    local hot = i == sel or i == hover_n or (drag and drag.n == i)
    local radius = px(hot and 8 or 7)
    col(color)
    gfx.circle(nx, ny, radius, 1, 1)
    if i == sel then
      col(C.text)
      gfx.circle(nx, ny, radius + 1, 0, 1)
    end
    local s_ = tostring(i)
    local tw, th = gfx.measurestr(s_)
    col({ 0.05, 0.05, 0.05 })
    gfx.x, gfx.y = floor(nx - tw / 2 + 0.5), floor(ny - th / 2 + 0.5)
    gfx.drawstr(s_)
  end
  -- node interaction: drag (relative, shift = fine) = frequency / gain, wheel = Q,
  -- double-click = on / off, right-click = filter type
  if hover_n then
    local bb = bands[hover_n]
    State.status = string.format("Band %d  %s  %.0f Hz  %+.1f dB  Q %.2f  -  drag (shift: fine)%s, wheel: Q, double-click: on/off, right-click: type",
      hover_n, E.NAMES[bb.b.bt] or "", bb.f, bb.g, bb.q, E.has_gain(bb.b.bt) and "" or ": up / down = Q")
    if M.lpress then
      E.sel[d.guid] = hover_n
      if M.dbl then
        r.Undo_BeginBlock2(0)
        E.set_enabled(tr, d, bb.b, not bb.on)
        r.Undo_EndBlock2(0, "EQ band on/off", 2)
        State.active = { id = "swallow" }
      else
        State.active = { id = "eqn" .. d.guid, n = hover_n, lx = M.x, ly = M.y, ax = x_of_freq(bb.f), ay = yg(bb.g), qdb = bb.dg }
      end
    end
    if M.rpress then
      E.sel[d.guid] = hover_n
      State.menu_req = { kind = "eqtype", d = d, n = hover_n }
    end
    if M.wheel ~= 0 and bb.b.pq then
      -- wheel up = narrower (higher Q)
      local q = (st.adaptive and E.has_gain(bb.b.bt) and st.qbase[hover_n]) or bb.q
      E.set_q(tr, d, hover_n, bb.b, clamp(q * (M.wheel > 0 and 1.22 or 1 / 1.22), 0.1, 18))
      State.wheel_used = true
    end
  end
  if drag then
    local bb = bands[drag.n]
    -- (the wheel while holding a band: its Q too, not the rack scrolling)
    if bb and M.wheel ~= 0 and bb.b.pq then
      local q = (st.adaptive and E.has_gain(bb.b.bt) and st.qbase[drag.n]) or bb.q
      E.set_q(tr, d, drag.n, bb.b, clamp(q * (M.wheel > 0 and 1.22 or 1 / 1.22), 0.1, 18))
      State.wheel_used = true
    end
    if bb and M.lb and (M.x ~= drag.lx or M.y ~= drag.ly) then
      local k = M.shift and 0.2 or 1
      drag.ax = clamp(drag.ax + (M.x - drag.lx) * k, dx, dx + dw)
      drag.ay = clamp(drag.ay + (M.y - drag.ly) * k, dy, dy + dh)
      local ddy = M.y - drag.ly
      drag.lx, drag.ly = M.x, M.y
      E.set(tr, d, bb.b.pf, 0, fx_(drag.ax))
      if E.has_gain(bb.b.bt) then
        if bb.b.pg then E.set_gain(tr, d, drag.n, bb.b, gy(drag.ay)) end
      elseif bb.b.pq then
        -- no gain: up / down = Q (up = more resonance / narrower)
        drag.qdb = clamp(drag.qdb - ddy * k * R / (dh / 2 - px(6)), -20, 25.1)
        E.set_q(tr, d, drag.n, bb.b, clamp(10 ^ (drag.qdb / 20), 0.1, 18))
      end
      drag.changed = true
    end
    if M.lrel and drag.changed then r.Undo_OnStateChangeEx2(0, "EQ band", 2, -1) end
    if bb then State.status = string.format("Band %d: %.0f Hz  %+.1f dB  Q %.2f", drag.n, bb.f, bb.g, bb.q) end
  end
  -- band switches (more than fit: a scrolling row, arrows at its ends, the wheel over it)
  local sy = dy + dh + px(4)
  local bw_ = min(px(34), floor((dw - px(4) * 7) / 8))
  local nb, step = #bands, bw_ + px(4)
  local first, shown_n, rx = 0, nb, dx
  if nb * step - px(4) > dw then
    local aw_ = px(14)
    rx = dx + aw_ + px(4)
    shown_n = max(1, floor((dw - 2 * (aw_ + px(4)) + px(4)) / step))
    E.bscroll, E.bsel = E.bscroll or {}, E.bsel or {}
    first = E.bscroll[d.guid] or 0
    if E.bsel[d.guid] ~= sel then
      E.bsel[d.guid] = sel
      if sel - 1 < first then
        first = sel - 1
      elseif sel > first + shown_n then
        first = sel - shown_n
      end
    end
    if M.wheel ~= 0 and inrect(M.x, M.y, dx, sy, dw, px(18)) then
      first = first + (M.wheel > 0 and -1 or 1)
      State.wheel_used = true
    end
    first = clamp(first, 0, nb - shown_n)
    if button("eqbl" .. d.guid, dx, sy, aw_, px(18), "‹", false, first == 0) then first = max(0, first - shown_n) end
    if button("eqbr" .. d.guid, rx + shown_n * step - px(4) + px(4), sy, aw_, px(18), "›", false, first >= nb - shown_n) then
      first = min(nb - shown_n, first + shown_n)
    end
    E.bscroll[d.guid] = first
  end
  for i, band in ipairs(bands) do
    if i <= first or i > first + shown_n then goto next_band end
    local bx = rx + (i - 1 - first) * step
    local color = E.COLORS[(i - 1) % 8 + 1]
    local id = "eqsw" .. d.guid .. i
    local hover = inrect(M.x, M.y, bx, sy, bw_, px(18)) and (not State.active or State.active.id == "paint")
    Drag.paint(id, hover, band.on, function(v)
      E.set_enabled(tr, d, band.b, v)
      E.sel[d.guid] = i
    end, "EQ band on/off", 2)
    local shown = Drag.paint_value(id, band.on)
    rrect(bx, sy, bw_, px(18), px(3), shown and color or C.button)
    if i == sel then rframe(bx, sy, bw_, px(18), px(3), C.text) end
    text(tostring(i) .. (band.ch > 0 and (" " .. E.CHANNELS[band.ch]:sub(1, 1)) or ""), bx, sy, bw_, px(18), shown and { 0.05, 0.05, 0.05 } or C.dim, 5, 2)
    if hover then
      State.status = string.format("Band %d (%s%s): click = on / off, right-click = filter type", i, E.NAMES[band.b.bt] or "",
      band.b.pc and (", " .. E.CHANNELS[band.ch]) or "")
    end
    if hover and M.rpress and not State.active then
      E.sel[d.guid] = i
      State.menu_req = { kind = "eqtype", d = d, n = i }
    end
    ::next_band::
  end
  -- Adaptive Q switch (right of the band switches)
  local ax_ = (shown_n < nb and (rx + shown_n * step + px(14) + px(4)) or (dx + nb * step)) + px(8)
  local aw = px(76)
  if ax_ + aw <= dx + dw + lab_w then
    if button("eqad" .. d.guid, ax_, sy, aw, px(18), "Adaptive Q", st.adaptive) then
      st.adaptive = not st.adaptive
      if st.adaptive then
        -- the current Qs become the Qs at 0 dB
        st.qbase = {}
        for i, band in ipairs(bands) do
          if E.has_gain(band.b.bt) then st.qbase[i] = band.q / E.adapt(band.g) end
        end
      end
      E.save_state(tr, st)
      r.Undo_OnStateChangeEx2(0, "EQ adaptive Q", 2, -1)
    end
    if inrect(M.x, M.y, ax_, sy, aw, px(18)) then
      State.status = "Adaptive Q: the more a band boosts or cuts, the narrower it gets (like analog EQs)"
    end
  end
  -- the selected band's controls, Scale and Output
  local ky = sy + px(22)
  local kx = dx
  local bb = bands[sel]
  local cw = D.cellw
  if bb then
    text("Type", kx, ky, cw, px(13), C.dim, 5, 2)
    if Drag.dropdown("eqty" .. d.guid, kx + px(4), ky + px(16), cw - px(8), px(18), E.NAMES[bb.b.bt] or "?") then
      State.menu_req = { kind = "eqtype", d = d, n = sel, at = { x = kx + px(4), y = ky + px(16), w = cw - px(8), h = px(18) } }
    end
    kx = kx + cw
    if bb.b.pc and kx + cw <= dx + dw - 2 * cw then
      text("Channel", kx, ky, cw, px(13), C.dim, 5, 2)
      if Drag.dropdown("eqch" .. d.guid, kx + px(4), ky + px(16), cw - px(8), px(18), E.CHANNELS[bb.ch] or "?") then
        State.menu_req = { kind = "eqchan", d = d, n = sel, at = { x = kx + px(4), y = ky + px(16), w = cw - px(8), h = px(18) } }
      end
      if inrect(M.x, M.y, kx, ky, cw, D.cellh) then State.status = "Band " .. sel .. " works on: " .. (E.CHANNELS[bb.ch] or "?") end
      kx = kx + cw
    end
    if bb.b.pf and kx + cw <= dx + dw - 2 * cw then
      -- (the M/S EQ's frequency to one decimal; ReaEQ formats its own)
      Simpler.knob(tr, d, bb.b.pf, "Freq", kx, ky, d.fxeq and function() return string.format("%.1f Hz", E.get(tr, d, bb.b.pf, 0) or 0) end or nil)
      kx = kx + cw
    end
    -- Gain: -20 .. +20 dB (ReaEQ's own parameter would go down to -inf)
    if bb.b.pg and E.has_gain(bb.b.bt) and kx + cw <= dx + dw - 2 * cw then
      local GR = E.GAIN_MAX
      knob_cell(tr, "eqg" .. d.guid .. sel, kx, ky, "Gain", (clamp(bb.g, -GR, GR) + GR) / (2 * GR),
        function() return string.format("%+.1f dB", bb.g) end, not d.enabled, function(v, commit)
          if v then E.set_gain(tr, d, sel, bb.b, v * 2 * GR - GR) end
          if commit then r.Undo_OnStateChangeEx2(0, "EQ gain", 2, -1) end
        end, true, nil, function()
          E.set_gain(tr, d, sel, bb.b, 0)
          r.Undo_OnStateChangeEx2(0, "EQ gain", 2, -1)
        end, nil, nil, 0.5)
      if inrect(M.x, M.y, kx, ky, cw, D.cellh) then State.status = string.format("Gain %+.1f dB (-20 .. +20) - double-click: 0 dB", bb.g) end
      kx = kx + cw
    end
    -- Q : 0.10.. 18, turning right = narrower; with Adaptive Q it is the Q at 0 dB
    if bb.b.pq and kx + cw <= dx + dw - 2 * cw then
      local qmin, qmax = 0.1, 18
      local q = (st.adaptive and E.has_gain(bb.b.bt) and st.qbase[sel]) or bb.q
      local new_value = (math.log(clamp(q, qmin, qmax)) - math.log(qmin)) / (math.log(qmax) - math.log(qmin))
      knob_cell(tr, "eqq" .. d.guid .. sel, kx, ky, st.adaptive and "Q (0 dB)" or "Q", new_value, function() return string.format("%.2f", q) end,
        not d.enabled, function(v, commit)
          if v then E.set_q(tr, d, sel, bb.b, math.exp(math.log(qmin) + v * (math.log(qmax) - math.log(qmin)))) end
          if commit then r.Undo_OnStateChangeEx2(0, "EQ Q", 2, -1) end
        end, true, nil, function()
          E.set_q(tr, d, sel, bb.b, 0.71)
          r.Undo_OnStateChangeEx2(0, "EQ Q", 2, -1)
        end)
      if inrect(M.x, M.y, kx, ky, cw, D.cellh) then
        State.status = string.format("Q %.2f (right = narrower)%s - double-click: 0.71", q, st.adaptive and ", Adaptive Q: this is the Q at 0 dB" or "")
      end
      kx = kx + cw
    end
  end
  -- Scale: -200 %.. 200 %, all gains follow
  local sx = dx + dw + lab_w - 2 * cw
  if sx >= kx then
    knob_cell(tr, "eqsc" .. d.guid, sx, ky, "Scale", (st.scale + 2) / 4, function() return string.format("%d %%", floor(st.scale * 100 + 0.5)) end,
      not d.enabled, function(new_value, commit)
        if new_value then E.set_scale(tr, d, new_value * 4 - 2) end
        if commit then r.Undo_OnStateChangeEx2(0, "EQ scale", 2, -1) end
      end, true, nil, function()
        E.set_scale(tr, d, 1)
        r.Undo_OnStateChangeEx2(0, "EQ scale", 2, -1)
      end)
    if inrect(M.x, M.y, sx, ky, cw, D.cellh) then
      State.status = "Scale: all band gains together (100 % = as set, 0 % = flat, negative = inverted) - double-click: 100 %"
    end
  end
  if master then Simpler.knob(tr, d, master, "Output", dx + dw + lab_w - cw, ky) end
end

function Simpler.draw(tr, d, x, y, w, h)
  -- (a sampler in Slice mode is its container: the sampler inside is drawn, on as the container is)
  local slicer = d.slicer_src and d or nil
  if slicer then
    d = slicer.slicer_src
    d.enabled = slicer.enabled
  end
  local sim = Simpler.state(tr, d)
  -- (a container whose sampler isn't in Slice mode -- the mode changed before the container was made --
  -- would keep it bypassed: it is taken out)
  if slicer and sim.mode ~= "slice" and not Simpler.pending[slicer.guid] then
    Simpler.pending[slicer.guid] = true
    local sg = slicer.guid
    queue("Sampler mode", function()
      Simpler.pending[sg] = nil
      Op.from_slicer(tr, sg)
    end)
  end
  local P = Simpler.P
  local path = Sampler.file(tr, d.addr) or ""
  local pad = px(6)
  local tabs_h, knob_h = px(20), D.cellh
  local wx, wy, ww = x + pad, y + pad, w - 2 * pad
  -- a second row of controls (root / detect pitch, voices, velocity, ...) when there is room,
  -- otherwise a "More" button flips the row
  local two = sim.mode ~= "slice" and h - 2 * pad - tabs_h - 2 * knob_h - px(8) >= px(56)
  local wh = max(px(40), h - 2 * pad - tabs_h - knob_h - px(4) - (two and (knob_h + px(4)) or 0))
  -- ---------- sample display
  rrect(wx, wy, ww, wh, px(3), C.field)
  local s0 = r.TrackFX_GetParamNormalized(tr, d.addr, P.START)
  local s1 = r.TrackFX_GetParamNormalized(tr, d.addr, P.ENDP)
  -- the view: the part of the sample shown (Ctrl+wheel zooms, a sideways wheel pans) and the amplitude (Alt+wheel)
  Simpler.view = Simpler.view or {}
  local V = Simpler.view[d.guid]
  if not V or V.path ~= path then
    V = { a = 0, b = 1, amp = 1, path = path }
    Simpler.view[d.guid] = V
  end
  local span = V.b - V.a
  local function X(v) return wx + ww * (v - V.a) / span end
  local function U(px_) return V.a + clamp((px_ - wx) / ww, 0, 1) * span end
  local over_wave = inrect(M.x, M.y, wx, wy, ww, wh)
  if over_wave and path ~= "" and (M.wheel ~= 0 or M.hwheel ~= 0) and (M.ctrl or M.alt or ((M.hwheel ~= 0 or M.shift) and span < 1)) then
    if M.alt and M.wheel ~= 0 then
      V.amp = clamp(V.amp * 1.25 ^ (M.wheel / 120), 1, 32)
    elseif M.ctrl and M.wheel ~= 0 then
      -- around the pointer: the sample under it stays under it
      local u = U(M.x)
      local f = 1.25 ^ (-M.wheel / 120)
      local ns = clamp(span * f, 0.002, 1)
      local na = clamp(u - (u - V.a) * ns / span, 0, 1 - ns)
      V.a, V.b = na, na + ns
    else
      -- sideways: the horizontal wheel, or Shift+wheel (up: earlier, as the Audio Editor's wheel)
      local dw = M.hwheel ~= 0 and M.hwheel or -M.wheel
      local na = clamp(V.a + dw / 120 * span * 0.1, 0, 1 - span)
      V.a, V.b = na, na + span
    end
    span = V.b - V.a
    State.wheel_used = true
  end
  -- a middle-drag pans it while zoomed in (the rack's own pan takes the press here: Simpler.pan_at)
  if span < 0.999 then Simpler.zones[#Simpler.zones + 1] = { wx, wy, ww, wh, d.guid } end
  if State.active and State.active.id == "smpan" .. d.guid then
    State.active.a0 = State.active.a0 or V.a
    local na = clamp(State.active.a0 - (M.x - State.active.x0) / ww * span, 0, 1 - span)
    V.a, V.b = na, na + span
    State.active.grab = true
    Drag.grab(true)
    State.status = "Scrolling the sample"
  end
  local pk = path ~= "" and Wave.peaks(path, min(1 << 18, Wave.cols(ww - px(2), span))) or nil
  if pk then
    Wave.draw_range(pk, V.a, V.b, V.amp, wx + px(1), wy + px(4), ww - px(2), wh - px(8), d.enabled and C.accent or C.faint, 0.95)
    local l0, r1 = clamp(X(s0), wx, wx + ww), clamp(X(s1), wx, wx + ww)
    rect(wx, wy, l0 - wx, wh, C.field, 0.7)
    rect(r1, wy, wx + ww - r1, wh, C.field, 0.7)
    if span < 0.999 or V.amp > 1.001 then
      text((span < 0.999 and string.format("%.0fx", 1 / span) or "") .. (V.amp > 1.001 and string.format("  amp %.1fx", V.amp) or ""),
        wx + px(4), wy + px(2), ww - px(8), px(12), C.field_faint, 6, 2)
    end
  else
    text(path == "" and "Drop a sample here" or "Can't read the sample", wx, wy, ww, wh, C.field_faint, 5, 2)
  end
  -- (the file's length in seconds; RS5k loops only when it also obeys note-offs)
  local len = pk and pk.len or 0
  local looping = sim.mode == "classic" and r.TrackFX_GetParamNormalized(tr, d.addr, P.LOOP) >= 0.5
    and r.TrackFX_GetParamNormalized(tr, d.addr, P.OBEY) >= 0.5
  local on_flag = false
  -- the markers: a neutral gray, darker than the wave so they stand out on it (hover / drag: lighter)
  local MK, MK_hot = mix(C.field_text, C.field, 0.55), C.field_text
  -- slices
  local slices
  if sim.mode == "slice" and path ~= "" then
    slices = Simpler.slices(tr, d, sim, path, s0, s1)
    -- the slices play through the container: kept in step (a Slice mode from before: given one)
    local key = slicer and slicer.guid or d.guid
    if not Simpler.pending[key] and not (slicer and Simpler.slicer_update(tr, slicer)) then
      Simpler.pending[key] = true
      local g = d.guid
      queue("Slices", function()
        Simpler.pending[key] = nil
        if slicer then Simpler.sync_slicer(tr, key) else Op.to_slicer(tr, g) end
      end)
    end
    gfx.setfont(2)
    -- a slice's marker (its number or its line; the first is the sample start): dragged, it moves -- the
    -- slicing becomes manual, as the slices are now; double-clicked, the slice's own RS5k opens in REAPER's
    -- window (its pitch, envelope, ...)
    local parts = slicer and Simpler.slicer_parts(slicer)
    for i, slice in ipairs(slices) do
      local sx = X(slice)
      local id = "ssl" .. d.guid .. i
      local hover = (inrect(M.x, M.y, sx, wy, px(16), px(14)) or inrect(M.x, M.y, sx - px(3), wy, px(6), wh))
        and (not State.active or State.active.id == id)
      if hover then on_flag = true end
      if hover and M.lpress and not State.active then
        if M.dbl and parts and parts[i] then
          r.TrackFX_Show(tr, parts[i].addr, 3)
          State.active = { id = "swallow" }
        else State.active = { id = id } end
      end
      if State.active and State.active.id == id and M.lb and not M.lpress and M.dx ~= 0 then
        local new_value = clamp(U(M.x), i > 1 and slices[i - 1] + 0.002 or 0, (slices[i + 1] or s1) - 0.002)
        if i == 1 then
          r.TrackFX_SetParamNormalized(tr, d.addr, P.START, new_value)
        else
          if not State.active.changed then
            sim.by, sim.man = 4, {}
            for k = 2, #slices do sim.man[k - 1] = slices[k] end
          end
          sim.man[i - 1] = new_value
        end
        State.active.changed = true
      end
      if State.active and State.active.id == id and M.lrel and State.active.changed then
        Simpler.save(tr, d, sim)
        r.Undo_OnStateChangeEx2(0, i == 1 and "Sample start" or "Slice marker", 2, -1)
      end
      local color = (hover or (State.active and State.active.id == id)) and MK_hot or MK
      rect(sx, wy, 1, wh, color, i == 1 and 1 or 0.8)
      rrect(sx, wy + 1, px(16), px(12), px(2), color)
      text(tostring(i), sx, wy + 1, px(16), px(12), C.field, 5, 2)
      if hover then
        Drag.want_cur = { 32644 }
        State.status = "Slice " .. i .. " (" .. Drum.note_name(35 + i) .. ") - drag to move it" .. (i > 1 and sim.by ~= 4
          and " (the slicing becomes manual)" or "") .. (parts and parts[i] and ", double-click: its RS5k" or "")
      end
    end
    -- manual slicing: double-click adds a marker, right-click on one removes it
    if sim.by == 4 and inrect(M.x, M.y, wx, wy + px(14), ww, wh - px(14)) and not State.active then
      local v = U(M.x)
      if M.lpress and M.dbl then
        sim.man[#sim.man + 1] = v
        Simpler.save(tr, d, sim)
        State.active = { id = "swallow" }
      elseif M.rpress then
        for i, slice_pos in ipairs(sim.man) do
          if abs(X(slice_pos) - M.x) < px(6) then
            table.remove(sim.man, i)
            Simpler.save(tr, d, sim)
            State.active = { id = "swallow" }
            break
          end
        end
      end
      if not on_flag then State.status = "Manual slicing: double-click to add a slice, right-click a slice to remove it" end
    end
    -- inside a slice: drag it out onto a track in the arrange
    if over_wave and not on_flag and not State.active and M.lpress and not M.dbl then
      for i, slice in ipairs(slices) do
        local q = slices[i + 1] or s1
        if M.x >= X(slice) and M.x < X(q) then
          State.active = { id = "sout" .. d.guid, a = slice, b = q, path = path, label = "slice " .. i, x0 = M.x, y0 = M.y }
          break
        end
      end
    end
  elseif looping and len > 0 then
    -- the loop (classic): shaded from its start to the sample end, a bar along the top with a handle to
    -- drag its start, and the crossfade's two halves: RS5k fades the loop's end out while it fades in as
    -- much again from the loop start, then plays on from there
    local ls = Simpler.loop_start(tr, d, s0, s1, len)
    if not Simpler.loop_ok(ls, s0, s1, len) then
      -- (a start past the end -- an old value, or the end dragged over it -- loops a sliver: the whole region)
      Simpler.set_loop_start(tr, d, s0, s0, s1, len)
      ls = Simpler.loop_start(tr, d, s0, s1, len)
    end
    local lx, ex = X(ls), X(s1)
    local id = "slp" .. d.guid
    local bar = px(5)
    -- (its handle is along the top: below it, the start flag can be under the same pixel)
    local hover = path ~= "" and inrect(M.x, M.y, lx - px(5), wy, px(12), px(14)) and (not State.active or State.active.id == id)
    if hover then on_flag = true end
    if hover and M.lpress and not State.active and not M.dbl then State.active = { id = id, v = ls } end
    if State.active and State.active.id == id then
      if M.lb then
        local fine = M.ctrl and 0.1 or (M.shift and 0.2 or nil)
        if fine or State.active.fine then
          State.active.fine = true
          if not M.lpress then State.active.v = State.active.v + M.dx * (fine or 1) / ww * span end
        else State.active.v = U(M.x) end
        Simpler.set_loop_start(tr, d, State.active.v, s0, s1, len)
        State.active.changed = true
        ls = Simpler.loop_start(tr, d, s0, s1, len)
        lx = X(ls)
      end
      if M.lrel and State.active.changed then r.Undo_OnStateChangeEx2(0, "Loop start", 2, -1) end
    end
    local l0, l1 = clamp(lx, wx, wx + ww), clamp(ex, wx, wx + ww)
    if l1 > l0 then
      rect(l0, wy, l1 - l0, wh, MK_hot, 0.06)
      rect(l0, wy, l1 - l0, bar, MK)
    end
    local fade = Simpler.loop_fade(tr, d, ls, s1, len)
    if fade > 0 then
      -- fade out before the end, fade in after the loop start: a line each, the part turned down darker
      local fo, fi = clamp(X(s1 - fade / len), wx, wx + ww), clamp(X(ls + fade / len), wx, wx + ww)
      col(C.field, 0.45)
      gfx.triangle(fo, wy + bar, l1, wy + bar, l1, wy + wh)
      gfx.triangle(l0, wy + bar, fi, wy + bar, l0, wy + wh)
      col(MK)
      gfx.line(fo, wy + bar, l1, wy + wh - 1, 1)
      gfx.line(l0, wy + wh - 1, fi, wy + bar, 1)
    end
    local color = (hover or (State.active and State.active.id == id)) and MK_hot or MK
    if hover or (State.active and State.active.id == id) then Drag.want_cur = { 32644 } end
    if lx >= wx - 1 and lx <= wx + ww + 1 then
      rect(lx, wy, max(1, px(1)), wh, color)
      col(color)
      gfx.triangle(lx, wy, lx + px(7), wy, lx, wy + px(7))
    end
    if hover then
      State.status = string.format("Loop start %.1f %% - the loop plays from here to the end while the note is held,"
        .. " %.0f ms long - drag (Shift / Ctrl: slowly)", ls * 100, (s1 - ls) * len * 1000)
    end
  end
  -- start / end flags
  for k, param in ipairs({ P.START, P.ENDP }) do
    local v = r.TrackFX_GetParamNormalized(tr, d.addr, param)
    local mx_ = X(v)
    local id = "smk" .. d.guid .. k
    local shown_ = mx_ >= wx - 1 and mx_ <= wx + ww + 1
    local hover = shown_ and inrect(M.x, M.y, mx_ - px(5), wy, px(10), wh) and (not State.active or State.active.id == id)
    if hover then on_flag = true end
    if hover and M.lpress and not State.active and not M.dbl then State.active = { id = id, v = v } end
    if State.active and State.active.id == id then
      if M.lb then
        -- Shift / Ctrl: slowly (a fifth / a tenth; the flag then follows the mouse's movement for the
        -- rest of the drag); Alt on the start: the nearest transient, from silence (Simpler.snap_start)
        local fine = M.ctrl and 0.1 or (M.shift and 0.2 or nil)
        if fine or State.active.fine then
          State.active.fine = true
          if not M.lpress then State.active.v = State.active.v + M.dx * (fine or 1) / ww * span end
        else State.active.v = U(M.x) end
        local new_value = State.active.v
        if k == 1 and M.alt then new_value = Simpler.snap_start(path, new_value, sim.sens) end
        if k == 1 then new_value = min(new_value, s1 - 0.001) else new_value = max(new_value, s0 + 0.001) end
        -- (the loop keeps its place in the sample: RS5k counts its start from the sample start)
        if k == 1 and looping and len > 0 then State.active.ls = State.active.ls or Simpler.loop_start(tr, d, s0, s1, len) end
        r.TrackFX_SetParamNormalized(tr, d.addr, param, new_value)
        if State.active.ls then Simpler.set_loop_start(tr, d, max(State.active.ls, new_value), new_value, s1, len) end
        State.active.changed = true
      end
      if M.lrel and State.active.changed then r.Undo_OnStateChangeEx2(0, k == 1 and "Sample start" or "Sample end", 2, -1) end
    end
    local color = (hover or (State.active and State.active.id == id)) and MK_hot or MK
    if shown_ then
      rect(mx_, wy, max(1, px(1)), wh, color)
      col(color)
      if k == 1 then
        gfx.triangle(mx_, wy + wh, mx_ + px(7), wy + wh, mx_, wy + wh - px(7))
      else gfx.triangle(mx_, wy + wh, mx_ - px(7), wy + wh, mx_, wy + wh - px(7)) end
    end
    if hover or (State.active and State.active.id == id) then Drag.want_cur = { 32644 } end
    if hover then
      State.status = (k == 1 and "Start " or "End ") .. string.format("%.1f %%", v * 100)
      .. " - drag (Shift / Ctrl: slowly" .. (k == 1 and ", Alt: on a transient)" or ")")
    end
  end
  -- between the flags: a drag moves both, the length kept
  local mid_id = "smv" .. d.guid
  local in_mid = path ~= "" and sim.mode ~= "slice" and not on_flag and over_wave and M.x > X(s0) and M.x < X(s1)
  if in_mid and (not State.active or State.active.id == mid_id) then
    State.status = "Drag: move the start and the end together (Shift / Ctrl: slowly, Alt: the start on a transient)"
      .. " - Ctrl+wheel: zoom, Alt+wheel: amplitude, Shift+wheel / middle-drag: scroll"
    if M.lpress and not State.active and not M.dbl then State.active = { id = mid_id, x0 = M.x, a = s0, b = s1, dx = 0 } end
  end
  if State.active and State.active.id == mid_id then
    if M.lb then
      -- (the mouse's movement, a fifth with Shift, a tenth with Ctrl; Alt: the start on the nearest
      -- transient, from the silence before it -- Simpler.snap_start)
      if not M.lpress then State.active.dx = State.active.dx + M.dx * (M.ctrl and 0.1 or (M.shift and 0.2 or 1)) end
      local len = State.active.b - State.active.a
      local na = State.active.a + State.active.dx / ww * span
      if M.alt then na = Simpler.snap_start(path, na, sim.sens) end
      na = clamp(na, 0, 1 - len)
      r.TrackFX_SetParamNormalized(tr, d.addr, P.START, na)
      r.TrackFX_SetParamNormalized(tr, d.addr, P.ENDP, na + len)
      State.active.changed = State.active.changed or abs(na - State.active.a) > 1e-9
      State.active.grab = true
      Drag.grab(true)
    end
    if M.lrel and State.active.changed then r.Undo_OnStateChangeEx2(0, "Sample start and end", 2, -1) end
  end
  -- a sample's part dragged out (its name: the region; Slice mode: a slice), dropped on the arrange
  if State.active and State.active.id == "sout" .. d.guid then
    State.active.out = State.active.out or abs(M.x - State.active.x0) + abs(M.y - State.active.y0) > px(4)
    if State.active.out then
      M.drag_out = true
      Drag.want_cur = { 32649 }
      State.status = "Drop the " .. State.active.label .. " on a track in the arrange (below the tracks: on a new one)"
    end
    if M.lrel and State.active.out then
      local inside = gfx.mouse_x >= 0 and gfx.mouse_y >= 0 and gfx.mouse_x < gfx.w and gfx.mouse_y < gfx.h
      local tg = not inside and Simpler.target(r.GetMousePosition())
      if tg then
        local a = State.active
        queue("Sample to the arrange", function() Simpler.drop_item(a.path, a.a, a.b, tg) end)
      end
    end
  end
  -- right-click: the sample's menu (show it in the browser, ...)
  if over_wave and M.rpress and not State.active and not State.menu_req and path ~= "" then State.menu_req = { kind = "sample", path = path } end
  -- playheads: a line where each sounding note is (redrawn every frame while one plays; a new note
  -- wakes an idle frame)
  if len > 0 and (sim.mode ~= "slice" or (slicer and slices)) then
    Simpler.poll(tr)
    local ls = looping and Simpler.loop_start(tr, d, s0, s1, len) or s0
    local heads = sim.mode == "slice" and Simpler.slice_heads(tr, d, slices, s1, len)
      or Simpler.playheads(tr, d, s0, s1, len, ls, looping)
    for _, head in ipairs(heads) do
      local hx = X(head)
      if hx >= wx and hx <= wx + ww then
        rect(floor(hx), wy, max(1, px(1.5)), wh, C.text, 0.95)
        col(C.text)
        gfx.triangle(hx - px(4), wy, hx + px(4), wy, hx, wy + px(5))
      end
    end
    if #heads > 0 then
      Drag.live = true
    else
      local f = Drag.watch.fns
      f[#f + 1] = function() return Simpler.poll_pending(tr) end
    end
  end
  -- drop a file on the display
  if M.drop and inrect(M.drop.x, M.drop.y, x, y, w, h) then
    Sampler.set(tr, d.addr, M.drop.file)
    M.drop = nil
  end

  -- ---------- mode tabs + sample name / browse
  local ty = wy + wh + px(4)
  local tx = wx
  for _, mode_item in ipairs({ { "classic", "Classic" }, { "oneshot", "1-Shot" }, { "slice", "Slice" } }) do
    local bw = px(mode_item[1] == "classic" and 52 or 44)
    if button("smode" .. d.guid .. mode_item[1], tx, ty, bw, tabs_h, mode_item[2], sim.mode == mode_item[1]) and sim.mode ~= mode_item[1] then
      Simpler.set_mode(tr, d, sim, mode_item[1])
      -- Slice plays through its container; leaving it takes the sampler out again
      local g, sg = d.guid, slicer and slicer.guid
      if mode_item[1] == "slice" then
        queue("Slice mode", function() Op.to_slicer(tr, g) end)
      elseif sg then queue("Sampler mode", function() Op.from_slicer(tr, sg) end) end
    end
    tx = tx + bw + px(2)
  end
  tx = tx + px(8)
  local rx = wx + ww
  rx = rx - px(30)
  if button("sall" .. d.guid, rx, ty, px(30), tabs_h, "All", false, slicer ~= nil) then prefs.put("rs5k_all", d, true) end
  if inrect(M.x, M.y, rx, ty, px(30), tabs_h) then State.status = "Show all RS5k parameters (the title bar's Sampler button comes back)" end
  rx = rx - px(38)
  local can_play = path ~= "" and r.APIExists("CF_CreatePreview")
  if button("splay" .. d.guid, rx, ty, px(36), tabs_h, "Play", false, not can_play) then Simpler.play(tr, d) end
  if inrect(M.x, M.y, rx, ty, px(36), tabs_h) then
    State.status = can_play and "Play the sample at its own pitch for a second, through this track"
      or (path == "" and "No sample" or "Play needs SWS")
  end
  rx = rx - px(34)
  local is_rev = Sampler.rev_of(path) ~= nil
  if button("srev" .. d.guid, rx, ty, px(32), tabs_h, "Rev", is_rev, path == "") then
    local g = d.guid
    queue("Reverse sample", function()
      local n = Op.node(tr, g)
      if n then Sampler.reverse(tr, n.addr) end
    end)
  end
  if inrect(M.x, M.y, rx, ty, px(32), tabs_h) then
    State.status = is_rev and "Reversed - click to play the original again" or "Reverse the sample (writes a reversed copy)"
  end
  local page2 = not two and Simpler.page[d.guid]
  if not two and sim.mode ~= "slice" then
    rx = rx - px(40)
    if button("smore" .. d.guid, rx, ty, px(38), tabs_h, "More", page2) then Simpler.page[d.guid] = not page2 or nil end
    if inrect(M.x, M.y, rx, ty, px(38), tabs_h) then State.status = sim.mode == "classic" and "More controls: the loop's length and crossfade, pan, note-offs, voices, velocity, pitch bend"
      or "More controls: root / detect pitch, voices, velocity, pitch bend" end
  end
  rx = rx - px(22)
  if button("sbrw" .. d.guid, rx, ty, px(20), tabs_h, "…", false) then Sampler.browse(tr, d.addr) end
  rx = rx - px(22)
  if button("snext" .. d.guid, rx, ty, px(20), tabs_h, ">", false, path == "") then Sampler.step(tr, d.addr, 1) end
  rx = rx - px(22)
  if button("sprev" .. d.guid, rx, ty, px(20), tabs_h, "<", false, path == "") then Sampler.step(tr, d.addr, -1) end
  text(path ~= "" and Sampler.base(path) or "(no sample)", tx, ty, rx - tx - px(4), tabs_h, C.text, 4, 2)
  if inrect(M.x, M.y, tx, ty, rx - tx, tabs_h) then
    State.status = path ~= "" and (path .. "  -  drag it onto a track to use it there") or "Drop an audio file here"
    if path ~= "" and M.lpress and not State.active then
      State.active = { id = "sout" .. d.guid, a = s0, b = s1, path = path, label = "sample", x0 = M.x, y0 = M.y }
    end
  end

  -- ---------- controls row (per mode, like Simpler)
  local ky = ty + tabs_h + px(4)
  local kx = wx
  local cw = D.cellw
  local sampler_params = Sampler.params(d)
  if sim.mode == "slice" then
    -- Slice by chooser
    local sid = "sby" .. d.guid
    text("Slice by", kx, ky, cw + px(20), px(13), C.dim, 5, 2)
    if Drag.dropdown(sid, kx + px(4), ky + px(16), cw + px(12), px(18), Simpler.BY[sim.by]) then
      State.menu_req = { kind = "sliceby", d = d, tr = tr, at = { x = kx + px(4), y = ky + px(16), w = cw + px(12), h = px(18) } }
    end
    kx = kx + cw + px(24)
    -- the setting for that method
    if sim.by == 1 then
      local v = sim.sens / 100
      knob_cell(tr, "ssens" .. d.guid, kx, ky, "Sensitivity", v, function() return sim.sens .. " %" end, false,
        function(new_value, commit)
          if new_value then sim.sens = floor(new_value * 100 + 0.5) end
          if commit then Simpler.save(tr, d, sim) end
        end, true,
        nil, 0.5)
    elseif sim.by == 2 then
      text("Division", kx, ky, cw, px(13), C.dim, 5, 2)
      if Drag.dropdown("sdiv" .. d.guid, kx + px(6), ky + px(16), cw - px(12), px(18), Simpler.DIVS[sim.div][1]) then
        State.menu_req = { kind = "slicediv", d = d, tr = tr, at = { x = kx + px(6), y = ky + px(16), w = cw - px(12), h = px(18) } }
      end
    elseif sim.by == 3 then
      knob_cell(tr, "sreg" .. d.guid, kx, ky, "Regions", (sim.reg - 2) / 62, function() return tostring(sim.reg) end, false,
        function(new_value, commit)
          if new_value then sim.reg = floor(2 + new_value * 62 + 0.5) end
          if commit then Simpler.save(tr, d, sim) end
        end, true,
        nil, 6 / 62)
    else
      text("Manual", kx, ky, cw, px(13), C.dim, 5, 2)
      text(#sim.man .. " markers", kx, ky + px(16), cw, px(18), C.text, 5, 2)
    end
    kx = kx + cw + px(8)
    text(((slices and #slices) or 0) .. " slices", kx, ky, cw + px(20), px(13), C.dim, 5, 2)
    text("C1 - " .. Drum.note_name(35 + max(1, (slices and #slices) or 1)), kx, ky + px(16), cw + px(20), px(18), C.text, 5, 2)
    kx = kx + cw + px(28)
    -- choke: one slice at a time (as Ableton's Mono slicing) or overlapping
    local choked = sim.choke ~= false
    if button("schoke" .. d.guid, kx, ky + px(14), px(56), px(22), "Choke", choked, false) then
      sim.choke = not choked
      Simpler.save(tr, d, sim)
      r.Undo_OnStateChangeEx2(0, "Slices choke", 2, -1)
    end
    if inrect(M.x, M.y, kx, ky + px(14), px(56), px(22)) then
      State.status = choked and "Choke: one slice at a time, played again it starts over - click: they overlap, each to its end"
        or "No choke: slices overlap, each plays to its end - click: one slice at a time"
    end
    kx = kx + px(64)
    if button("s2rack" .. d.guid, kx, ky + px(14), px(124), px(22), "Slice to Drum Rack", false, not slices or #slices == 0) then
      local g, list = d.guid, slices
      queue("Slice to Drum Rack", function() Op.slice_to_drum(tr, g, list, s1) end)
    end
    if inrect(M.x, M.y, kx, ky + px(14), px(124), px(22)) then
      State.status = "Make this track a drum rack: a pad per slice from C1 up, one slice at a time (the sampler is replaced)"
    end
  elseif page2 then
    Simpler.extras(tr, d, path, kx, ky, wx + ww, sim.mode == "classic" and { looping = looping, len = len })
  else
    if two then Simpler.extras(tr, d, path, kx, ky + knob_h + px(4), wx + ww, sim.mode == "classic" and { looping = looping, len = len }) end
    local list
    if sim.mode == "classic" then
      -- (eight to the device's own width: Start and End as two small fields, Loop and the root note in one
      -- place; the loop's Length and Fade, and Pan, on More)
      list = { { "startend", "Start" }, { "loop", "Loop" },
        { P.ATTACK, "Attack" }, { sampler_params.decay, "Decay" }, { sampler_params.sustain, "Sustain" }, { P.RELEASE, "Release" },
        { P.PITCH, "Transpose" }, { P.VOL, "Volume" } }
    else
      list = { { P.START, "Start" }, { P.ENDP, "End" }, { P.ATTACK, "Fade In" }, { P.RELEASE, "Fade Out" },
        { P.PITCH, "Transpose" }, { P.VOL, "Volume" }, { P.PAN, "Pan" } }
    end
    for _, it in ipairs(list) do
      if kx + cw > wx + ww then break end
      if it[1] == "startend" then
        local fh = px(22)
        Simpler.field(tr, d, P.START, "Start", kx + px(2), ky + px(6), cw - px(4), fh)
        Simpler.field(tr, d, P.ENDP, "End", kx + px(2), ky + px(6) + fh + px(6), cw - px(4), fh)
        kx = kx + cw
      elseif it[1] == "loop" then
        -- the loop switch and, under it, the root note (Detect)
        local on = r.TrackFX_GetParamNormalized(tr, d.addr, P.LOOP) >= 0.5
        local fh = px(22)
        if button("sloop" .. d.guid, kx + px(4), ky + px(6), cw - px(8), fh, on and "Loop on" or "Loop", on, false, C.on) then
          r.TrackFX_SetParamNormalized(tr, d.addr, P.LOOP, on and 0 or 1)
          if not on then r.TrackFX_SetParamNormalized(tr, d.addr, P.OBEY, 1) end  -- RS5k loops need note-offs
          r.Undo_OnStateChangeEx2(0, "Loop", 2, -1)
        end
        if inrect(M.x, M.y, kx + px(4), ky + px(6), cw - px(8), fh) then
          State.status = (on and "Looping - click: plays once" or "Click: loop the sample while the key is held")
            .. "   (its length and crossfade: More, or the handle on the waveform)"
        end
        Simpler.root_button(tr, d, path, kx + px(4), ky + px(6) + fh + px(6), cw - px(8), fh)
        kx = kx + cw
      elseif it[1] then
        Simpler.knob(tr, d, it[1], it[2], kx, ky, it[1] == sampler_params.xf and function()
          return string.format("%.0f ms", r.TrackFX_GetParamNormalized(tr, d.addr, sampler_params.xf) * 1000)
        end or nil)
        kx = kx + cw
      end
    end
  end
end

-- the loop's length: how much of the region loops, from its end (100 %: all of it), as the loop handle on
-- the display (len: the sample's length in seconds)
function Simpler.length_knob(tr, d, kx, ky, looping, len)
  local P = Simpler.P
  local function cur()
    local a, b = r.TrackFX_GetParamNormalized(tr, d.addr, P.START), r.TrackFX_GetParamNormalized(tr, d.addr, P.ENDP)
    return a, b, b > a and (b - Simpler.loop_start(tr, d, a, b, len)) / (b - a) or 1
  end
  local _, _, lv = cur()
  knob_cell(tr, "slen" .. d.guid, kx, ky, "Length", lv, function()
      local _, _, v = cur()
      return string.format("%.0f %%", v * 100)
    end, not (looping and d.enabled), function(new_value, commit)
      if new_value and len > 0 then
        local a, b = cur()
        Simpler.set_loop_start(tr, d, b - new_value * (b - a), a, b, len)
      end
      if commit then r.Undo_OnStateChangeEx2(0, "Loop length", 2, -1) end
    end, true, nil, 1)
  if inrect(M.x, M.y, kx, ky, D.cellw, D.cellh) then
    local a, b, v = cur()
    State.status = string.format("Loop length: %.0f %% of the sample, back from its end (%.0f ms)", v * 100, v * (b - a) * len * 1000)
  end
end

function Menu.sliceby(tr, d)
  local sim = Simpler.state(tr, d)
  local items = {}
  for i, n in ipairs(Simpler.BY) do
    items[i] = { n, function()
      sim.by = i
      Simpler.save(tr, d, sim)
    end, checked = sim.by == i }
  end
  popup(items)
end

-- the track's record input (I_RECINPUT: <0 none; 4096 = MIDI, low 5 bits the channel (0 = all),
-- next 7 bits the device (63 = all, 62 = virtual keyboard; REAPER 7 numbers devices past 63 too);
-- else the first audio channel, +1024 stereo, +2048 multichannel)
-- Resample: the track records another track's sound, which reaches it by a send we made: the send
-- leaves the source after its FX, before its fader / mute (so a muted source still records), and this
-- track records what comes in - before its own FX (record: output, pre-fx), so its FX and its mute
-- don't change the recording and work on it afterwards. Monitoring goes off.
-- (P_EXT:FXDR_RESAMPLE = the source track's GUID)
Menu.RESAMPLE_EXT = "P_EXT:FXDR_RESAMPLE"
function Menu.resample_src(tr)
  local ok, g = r.GetSetMediaTrackInfo_String(tr, Menu.RESAMPLE_EXT, "", false)
  if not ok or g == "" then return nil end
  local mode = r.GetMediaTrackInfo_Value(tr, "I_RECMODE")
  if mode ~= 1 and mode ~= 3 then return nil end
  return track_by_guid(g)
end
function Menu.resample_clear(tr)
  local ok, guid = r.GetSetMediaTrackInfo_String(tr, Menu.RESAMPLE_EXT, "", false)
  if not ok or guid == "" then return end
  for i = r.GetTrackNumSends(tr, -1) - 1, 0, -1 do
    local src = r.GetTrackSendInfo_Value(tr, -1, i, "P_SRCTRACK")
    if src and r.GetTrackGUID(src) == guid then r.RemoveTrackSend(tr, -1, i) end
  end
  r.GetSetMediaTrackInfo_String(tr, Menu.RESAMPLE_EXT, "", true)
  local mode = r.GetMediaTrackInfo_Value(tr, "I_RECMODE")
  if mode == 1 or mode == 3 then r.SetMediaTrackInfo_Value(tr, "I_RECMODE", 0) end
  r.SetMediaTrackInfo_Value(tr, "I_RECMODE_FLAGS", 0)
end
function Menu.resample_set(tr, src)
  Menu.resample_clear(tr)
  local have
  for i = 0, r.GetTrackNumSends(tr, -1) - 1 do
    if r.GetTrackSendInfo_Value(tr, -1, i, "P_SRCTRACK") == src then have = true end
  end
  if not have then
    local si = r.CreateTrackSend(src, tr)
    if si >= 0 then r.SetTrackSendInfo_Value(src, 0, si, "I_SENDMODE", 3) end  -- post-fx, pre-fader (mute)
  end
  r.GetSetMediaTrackInfo_String(tr, Menu.RESAMPLE_EXT, r.GetTrackGUID(src), true)
  r.SetMediaTrackInfo_Value(tr, "I_RECMODE", 3)         -- record: output (stereo, latency compensated)
  r.SetMediaTrackInfo_Value(tr, "I_RECMODE_FLAGS", 1)   -- ... before this track's FX (= its input)
  r.SetMediaTrackInfo_Value(tr, "I_RECMON", 0)          -- monitoring off
end

-- a MIDI input REAPER shows: present and with a real name (REAPER keeps empty slots named "MIDI Input N")
function Menu.midi_inputs()
  local list, seen = {}, {}
  for i = 0, min(127, r.GetNumMIDIInputs() - 1) do
    if i ~= 62 and i ~= 63 then
      local ok, name = r.GetMIDIInputName(i, "")
      if ok and name ~= "" and not name:match("^MIDI Input %d+$") and not seen[name] then
        seen[name] = true
        list[#list + 1] = { i, name }
      end
    end
  end
  return list
end

function Menu.input_name(tr)
  local src = Menu.resample_src(tr)
  if src then return "Resample: " .. track_label(src) end
  local v = floor(r.GetMediaTrackInfo_Value(tr, "I_RECINPUT"))
  if v < 0 then return "no input" end
  if v & 4096 ~= 0 then
    local ch, dev = v & 31, (v >> 5) & 127
    local name = dev == 63 and "All MIDI inputs" or (dev == 62 and "Virtual MIDI keyboard")
    if not name then
      local _, n = r.GetMIDIInputName(dev, "")
      name = (n ~= "" and n) or ("MIDI " .. (dev + 1))
    end
    return name .. (ch == 0 and "" or (", ch " .. ch))
  end
  local a = v & 1023
  local function name(i) return r.GetInputChannelName(i) or ("In " .. (i + 1)) end
  if v & 2048 ~= 0 then return "Multichannel from " .. name(a) end
  if v & 1024 ~= 0 then return name(a) .. " / " .. name(a + 1) end
  return name(a)
end

function Menu.arm_input(tr)
  local cur = floor(r.GetMediaTrackInfo_Value(tr, "I_RECINPUT"))
  local rsrc = Menu.resample_src(tr)
  if rsrc then cur = -2 end   -- nothing else checked
  local function set(v, what)
    return function()
      Menu.resample_clear(tr)
      r.SetMediaTrackInfo_Value(tr, "I_RECINPUT", v)
      if v >= 0 and v & 4096 ~= 0 then
        -- a MIDI input: record the MIDI (not the audio output), and hear it when armed
        r.SetMediaTrackInfo_Value(tr, "I_RECMODE", 0)
        if r.GetMediaTrackInfo_Value(tr, "I_RECMON") == 0 then r.SetMediaTrackInfo_Value(tr, "I_RECMON", 1) end
      end
      r.Undo_OnStateChangeEx2(0, "Track input: " .. what, 1, -1)
    end
  end
  -- the device (MIDI From) and the channel are chosen separately
  local is_midi = cur >= 0 and cur & 4096 ~= 0
  local cdev, cch = is_midi and ((cur >> 5) & 127) or 63, is_midi and (cur & 31) or 0
  local function dev_item(dev, name)
    return { name, set(4096 + (dev << 5) + cch, name), checked = is_midi and cdev == dev }
  end
  local midi = { dev_item(63, "All MIDI inputs"), "-" }
  for _, d in ipairs(Menu.midi_inputs()) do midi[#midi + 1] = dev_item(d[1], d[2]) end
  midi[#midi + 1] = dev_item(62, "Virtual MIDI keyboard")
  local chans = {}
  for ch = 0, 16 do
    chans[#chans + 1] = { ch == 0 and "All channels" or ("Channel " .. ch),
      set(4096 + (cdev << 5) + ch, ch == 0 and "all MIDI channels" or ("MIDI channel " .. ch)), checked = is_midi and cch == ch }
    if ch == 0 then chans[#chans + 1] = "-" end
  end
  local n = r.GetNumAudioInputs()
  local mono, stereo = {}, {}
  for i = 0, n - 1 do
    local a = r.GetInputChannelName(i) or ("In " .. (i + 1))
    mono[#mono + 1] = { a, set(i, a), checked = cur == i }
    if i + 1 < n then
      local s = a .. " / " .. (r.GetInputChannelName(i + 1) or ("In " .. (i + 2)))
      stereo[#stereo + 1] = { s, set(1024 + i, s), checked = cur == 1024 + i }
    end
  end
  if #mono == 0 then mono[1] = { "(no audio inputs)", nil, disabled = true } end
  if #stereo == 0 then stereo[1] = { "(no stereo inputs)", nil, disabled = true } end
  -- Resample > track: record that track's output here (routed by a send)
  local res = {}
  for i = 0, r.CountTracks(0) - 1 do
    local track = r.GetTrack(0, i)
    if track ~= tr then
      res[#res + 1] = { track_label(track), function()
        Menu.resample_set(tr, track)
        r.Undo_OnStateChangeEx2(0, "Track input: resample " .. track_label(track), 1, -1)
      end, checked = rsrc == track }
    end
  end
  if #res == 0 then res[1] = { "(no other tracks)", nil, disabled = true } end
  local armed = r.GetMediaTrackInfo_Value(tr, "I_RECARM") >= 0.5
  local mon = floor(r.GetMediaTrackInfo_Value(tr, "I_RECMON"))
  local function monset(v)
    return function()
    r.SetMediaTrackInfo_Value(tr, "I_RECMON", v)
    r.Undo_OnStateChangeEx2(0, "Track input monitoring", 1, -1)
  end
  end
  popup({
    { "Input: " .. Menu.input_name(tr), nil, disabled = true },
    "-",
    { "MIDI", nil, sub = midi },
    { "MIDI channel", nil, sub = chans },
    { "Audio (mono)", nil, sub = mono },
    { "Audio (stereo)", nil, sub = stereo },
    { "Resample", nil, sub = res },
    { "No input", set(-1, "none"), checked = cur == -1 },
    "-",
    { "Monitoring", nil, sub = {
      { "Off", monset(0), checked = mon == 0 },
      { "On", monset(1), checked = mon == 1 },
      { "Auto (not when playing)", monset(2), checked = mon == 2 },
    } },
    { armed and "Disarm track" or "Arm track", function()
      r.SetMediaTrackInfo_Value(tr, "I_RECARM", armed and 0 or 1)
      r.Undo_OnStateChangeEx2(0, armed and "Disarm track" or "Arm track", 1, -1)
    end },
  })
end

-- the track's color: clip colors (same palette as MXS Piano Roll), custom, or none
Menu.PALETTE = {
  { "Salmon", 1.00, 0.58, 0.65 }, { "Orange", 1.00, 0.65, 0.16 }, { "Ochre", 0.80, 0.60, 0.15 }, { "Lemon", 0.97, 0.96, 0.49 },
  { "Lime", 0.75, 0.98, 0.25 }, { "Green", 0.11, 1.00, 0.18 }, { "Mint", 0.15, 1.00, 0.66 }, { "Aqua", 0.36, 1.00, 0.91 },
  { "Sky", 0.55, 0.77, 1.00 }, { "Blue", 0.33, 0.50, 0.89 }, { "Lavender", 0.57, 0.65, 1.00 }, { "Violet", 0.85, 0.42, 0.89 },
  { "Magenta", 0.90, 0.33, 0.62 }, { "Red", 1.00, 0.36, 0.25 }, { "White", 0.98, 0.98, 0.98 }, { "Gray", 0.62, 0.62, 0.62 },
}
function Menu.versions(tr)
  tr = Op.ver_owner(tr)                       -- (a pad or the MIDI bus: its drum rack's versions)
  local v = Op.ver_read(tr)
  local items = { { Op.ver_group(tr) and "Drum Rack versions (the whole drum rack)" or "Track versions", nil, disabled = true } }
  for _, e in ipairs(v.list) do
    items[#items + 1] = { e.name, function() Op.ver_switch(tr, e.id) end, checked = e.id == v.active }
  end
  if #v.list == 0 then items[#items + 1] = { "No versions yet", nil, disabled = true } end
  items[#items + 1] = "-"
  items[#items + 1] = { "Save as new version", function() Op.ver_new(tr) end }
  local cur = Op.ver_name(tr)
  items[#items + 1] = { "Rename this version...", function()
      local ok, name = Modal.inputs("Track version", 1, "Name:,extrawidth=120", cur or "")
      if ok and name ~= "" then Op.ver_rename(tr, v.active, name) end
    end, disabled = not cur }
  local others = {}
  for _, e in ipairs(v.list) do
    if e.id ~= v.active then others[#others + 1] = { e.name, function() Op.ver_delete(tr, e.id) end } end
  end
  items[#items + 1] = { "Delete a version", nil, sub = others, disabled = #others == 0 }
  if #others == 0 then items[#items].sub = nil end
  popup(items)
end

function Menu.track_color(tr)
  local function apply(rr, gg, bb)
    if rr then
      r.SetTrackColor(tr, r.ColorToNative(floor(rr * 255 + 0.5), floor(gg * 255 + 0.5), floor(bb * 255 + 0.5)))
    else r.SetMediaTrackInfo_Value(tr, "I_CUSTOMCOLOR", 0) end
    r.TrackList_AdjustWindows(false)
    r.UpdateArrange()
    r.Undo_OnStateChangeEx2(0, "Track color", 1, -1)
  end
  local cur = r.GetTrackColor(tr)
  local items = { { "Track color", nil, disabled = true } }
  for _, c in ipairs(Menu.PALETTE) do
    local nat = r.ColorToNative(floor(c[2] * 255 + 0.5), floor(c[3] * 255 + 0.5), floor(c[4] * 255 + 0.5))
    items[#items + 1] = { c[1], function() apply(c[2], c[3], c[4]) end, checked = cur ~= 0 and (cur & 0xFFFFFF) == nat }
  end
  items[#items + 1] = "-"
  items[#items + 1] = { "Custom...", function()
    if r.APIExists("GR_SelectColor") then
      local ok, nc = r.GR_SelectColor(r.GetMainHwnd())
      if ok and ok ~= 0 and nc then
        local rr, gg, bb = r.ColorFromNative(nc)
        apply(rr / 255, gg / 255, bb / 255)
      end
    else
      r.SetOnlyTrackSelected(tr)
      r.Main_OnCommand(40360, 0)   -- Track: Set to custom color...
    end
  end }
  items[#items + 1] = { "Default (no own color)", function() apply(nil) end, checked = cur == 0 }
  popup(items)
end

-- the Compressor's Look Ahead / the Reverb's Quality chooser
function Menu.choice(tr, d, kind)
  local param, names, undo
  if kind == "complook" then
    param, names, undo = Sampler.Comp.P.LA, { "0 ms", "1 ms", "10 ms" }, "Look Ahead"
  else param, names, undo = Sampler.Verb.P.Q, { "Eco", "Normal", "High" }, "Reverb: quality" end
  local cur = floor(r.TrackFX_GetParam(tr, d.addr, param) + 0.5)
  local items = {}
  for i, name in ipairs(names) do
    items[i] = { name, function()
      r.Undo_BeginBlock2(0)
      r.TrackFX_SetParam(tr, d.addr, param, i - 1)
      r.Undo_EndBlock2(0, undo, 2)
    end,
      checked = cur == i - 1 }
  end
  popup(items)
end

function Menu.slicediv(tr, d)
  local sim = Simpler.state(tr, d)
  local items = {}
  for i, dv in ipairs(Simpler.DIVS) do
    items[i] = { dv[1], function()
      sim.div = i
      Simpler.save(tr, d, sim)
    end, checked = sim.div == i }
  end
  popup(items)
end

local function draw_menu_icon(x, y, w, h, hover)
  if hover then rrect(x, y, w, h, px(3), C.button_hover) end
  U.menu_icon(x, y, w, h, hover and C.text or C.dim, px)
end

-- quick send sliders: track color, name (click: mute the send), level (drag; creates the send)
function Sends.bar(tr, x, y, xmax, h)
  x = x + px(10)
  if xmax - x < px(60) then return x end
  rect(x, y + px(1), 1, h - px(2), C.border)
  rect(x + 1, y + px(1), 1, h - px(2), C.button)
  x = x + px(10)
  if button("sendadd", x, y, px(46), h, "Send", false) then State.menu_req = { kind = "sendadd", at = { x = x, y = y, w = px(46), h = h } } end
  if inrect(M.x, M.y, x, y, px(46), h) then
    if not State.active or State.active.id == "sendadd" then rframe(x, y, px(46), h, px(3), C.text) end
    State.status = "Add / remove sends (pinned, send and aux tracks first)"
  end
  x = x + px(50)
  local item_w = px(130)
  for _, dt in ipairs(Sends.list(tr)) do
    if x + item_w > xmax then break end
    local send = Sends.find(tr, dt)
    local tc = track_color(dt) or C.accent
    rrect(x, y + px(2), px(4), h - px(4), px(1), tc)
    local nm = Sends.name(dt)
    local muted = send and r.GetTrackSendInfo_Value(tr, 0, send, "B_MUTE") >= 0.5
    local key = r.GetTrackGUID(tr) .. ":" .. r.GetTrackGUID(dt)
    local nid = "sendnm" .. key
    local nx, nw = x + px(7), px(54)
    local nh = inrect(M.x, M.y, nx, y, nw, h) and (not State.active or State.active.id == nid)
    if nh and M.lpress and not State.active then State.active = { id = nid } end
    if nh and M.lrel and State.active and State.active.id == nid and send then
      r.SetTrackSendInfo_Value(tr, 0, send, "B_MUTE", muted and 0 or 1)
      r.Undo_OnStateChangeEx2(0, "Mute send", 1, -1)
    end
    text(nm, nx, y, nw, h, (send and not muted) and C.text or C.faint, 4, 2)
    local db = send and 20 * math.log(max(1e-7, r.GetTrackSendInfo_Value(tr, 0, send, "D_VOL")), 10) or -70
    local label = not send and "off" or (db <= -69.95 and "-inf" or string.format("%.1f", db))
    local hv = hbar(tr, "sendv" .. key, x + px(62), y + px(1), px(64), h - px(2), send and (clamp(db, -70, 6) + 70) / 76 or 0,
      label, false, function(new_value, commit)
        local si = Sends.find(tr, dt)
        if new_value then
          if not si then si = r.CreateTrackSend(tr, dt) end
          if si and si >= 0 then
            local d2 = new_value * 76 - 70
            r.SetTrackSendInfo_Value(tr, 0, si, "D_VOL", d2 <= -69.95 and 0 or 10 ^ (d2 / 20))
            Sends.touch(tr, dt)
          end
        end
        if commit then r.Undo_OnStateChangeEx2(0, "Send level", 1, -1) end
      end, 70 / 76, false, muted and C.faint or tc)
    if hv or nh then
      State.status = "Send to " .. nm .. ": " .. label .. (send and " dB   (click name: mute, right-click: options)"
        or "   (drag to create the send)")
      if M.rpress and not State.active then State.menu_req = { kind = "senditem", dest = dt } end
    end
    x = x + item_w + px(6)
  end
  return x
end

local function draw_topbar(tr, label_override, drum)
  rect(0, 0, gfx.w, D.top, C.header)
  rect(0, D.top - 1, gfx.w, 1, C.border)
  -- (the buttons centered above the bar's border line: px(6) can round apart from twice px(3))
  local by = px(3)
  local bh = D.top - 1 - 2 * by
  local bx = gfx.w - px(4) - px(24)
  local mhover = inrect(M.x, M.y, bx, by, px(24), bh) and not State.active
  draw_menu_icon(bx, by, px(24), bh, mhover)
  if mhover and (M.lpress or M.rpress) then State.menu_req = { kind = "main" } end

  bx = bx - px(4) - px(48)
  if button("addfx", bx, by, px(48), bh, "+ FX", false, not tr) then add_fx(tr) end
  if tr and inrect(M.x, M.y, bx, by, px(48), bh) and not State.active then rframe(bx, by, px(48), bh, px(3), C.text) end
  if tr and inrect(M.x, M.y, bx, by, px(48), bh) and M.rpress and not State.active then State.menu_req = { kind = "quickadd" } end
  if inrect(M.x, M.y, bx, by, px(48), bh) and cfg.add_custom_on then State.status = "Add FX: " .. custom_action_name() end
  bx = bx - px(4) - px(40)
  if button("lock", bx, by, px(40), bh, "Lock", lock.guid ~= nil, not tr and not lock.guid) then
    if lock.guid then
      lock.guid, lock.tr = nil, nil
    else
      lock.guid, lock.tr = r.GetTrackGUID(tr), tr
    end
  end
  if (tr or lock.guid) and inrect(M.x, M.y, bx, by, px(40), bh) and not State.active then rframe(bx, by, px(40), bh, px(3), C.text) end

  local lx = px(6)
  if tr then
    -- track activator (mute) and solo
    local muted = r.GetMediaTrackInfo_Value(tr, "B_MUTE") >= 0.5
    local tcol = track_color(tr) or C.accent
    -- (the activator, solo and arm: squares as tall as the bar's buttons, on their rows)
    local sq = bh
    local aw, sw, sx, sy = sq, sq, lx, by
    local ahover = inrect(M.x, M.y, lx, sy, aw, sw) and (not State.active or State.active.id == "tmute")
    if ahover and M.lpress and not State.active then State.active = { id = "tmute" } end
    if ahover and M.lrel and State.active and State.active.id == "tmute" then
      r.SetMediaTrackInfo_Value(tr, "B_MUTE", muted and 0 or 1)
      r.Undo_OnStateChangeEx2(0, muted and "Unmute track" or "Mute track", 1, -1)
      muted = not muted
    end
    if ahover and M.rpress and not State.active then State.menu_req = { kind = "trackcolor" } end
    if ahover then State.status = (muted and "Track is muted (click to unmute)" or "Track activator (click to mute)") .. "   (right-click: color)" end
    if muted then
      rframe(sx, sy, sw, sw, px(2), ahover and C.text or C.dim)
    else
      rrect(sx, sy, sw, sw, px(2), ahover and mix(tcol, { 1, 1, 1 }, 0.25) or tcol)
      if ahover then rframe(sx, sy, sw, sw, px(2), C.text) end
    end
    local mute_env = r.GetTrackEnvelopeByName(tr, "Mute")
    if mute_env then
      local ok, enabled = r.GetSetEnvelopeInfo_String(mute_env, "ACTIVE", "", false)
      if ok and enabled == "1" and r.CountEnvelopePoints(mute_env)
          + (r.CountAutomationItems and r.CountAutomationItems(mute_env) or 0) > 0 then
        Op.auto_dot(sx + sw - px(1), sy + px(1))
      end
    end
    lx = lx + aw + px(3)

    local solo = r.GetMediaTrackInfo_Value(tr, "I_SOLO") > 0
    local shover = tr ~= r.GetMasterTrack(0) and inrect(M.x, M.y, lx, by, sq, bh) and (not State.active or State.active.id == "tsolo")
    if button("tsolo", lx, by, sq, bh, "S", solo, tr == r.GetMasterTrack(0), shover and mix(C.solo, { 1, 1, 1 }, 0.25) or C.solo) then
      r.CSurf_OnSoloChange(tr, solo and 0 or 1)
      r.Undo_OnStateChangeEx2(0, "Solo track", 1, -1)
    end
    if shover then rframe(lx, by, sq, bh, px(3), C.text) end
    if inrect(M.x, M.y, lx, by, sq, bh) then State.status = "Solo track" end
    lx = lx + sq + px(3)

    -- arm (click: record arm; right-click: the input, MIDI device or audio channels). A drum rack (its parent
    -- or a pad): its MIDI bus, the track that takes the keyboard
    if tr ~= r.GetMasterTrack(0) then
      local atr = Drum.input_track(tr) or tr
      local armed = r.GetMediaTrackInfo_Value(atr, "I_RECARM") >= 0.5
      local rhover = inrect(M.x, M.y, lx, by, sq, bh) and (not State.active or State.active.id == "tarm")
      if rhover and M.lpress and not State.active then State.active = { id = "tarm" } end
      if rhover and M.lrel and State.active and State.active.id == "tarm" then
        r.SetMediaTrackInfo_Value(atr, "I_RECARM", armed and 0 or 1)
        r.Undo_OnStateChangeEx2(0, (armed and "Disarm " or "Arm ") .. (atr ~= tr and "drum rack (MIDI bus)" or "track"), 1, -1)
        armed = not armed
      end
      if rhover and M.rpress and not State.active then State.menu_req = { kind = "arminput", tr = atr } end
      rrect(lx, by, sq, bh, px(2), armed and (rhover and mix(C.arm, { 1, 1, 1 }, 0.25) or C.arm) or (rhover and C.button_hover or C.button))
      if rhover then rframe(lx, by, sq, bh, px(2), C.text) end
      col(armed and C.on_text or (rhover and C.text or C.dim))
      gfx.circle(lx + sq / 2 - 0.5, by + bh / 2 - 0.5, max(2, px(3.5)), 1, 1)
      if rhover then
        State.status = (armed and "Armed" or (atr ~= tr and "Arm the drum rack" or "Arm track")) .. (atr ~= tr and " (its MIDI bus)" or "")
        .. ": " .. Menu.input_name(atr) .. "   (right-click: input)"
      end
      lx = lx + sq
    end
    lx = lx + px(8)

    gfx.setfont(3)
    local label = fit(label_override or track_label(tr), max(0, min(px(260), bx - lx - px(140))))
    -- (a drum rack's name is its parent's: the versions are of the whole drum rack)
    local vtr = drum and drum.parent or (not label_override and tr)
    vtr = vtr and vtr ~= r.GetMasterTrack(0) and r.ValidatePtr2(0, vtr, "MediaTrack*") and vtr or nil
    local vname = vtr and Op.ver_name(vtr)
    local lw = gfx.measurestr(label)
    -- the name: click for the track's versions
    local nhover = vtr and inrect(M.x, M.y, lx, 0, lw, D.top) and (not State.active or State.active.id == "tname")
    if nhover and M.lpress and not State.active then State.active = { id = "tname" } end
    if nhover and M.lrel and State.active and State.active.id == "tname" and not State.menu_req then State.menu_req = { kind = "versions", tr = vtr, at = { x = lx, y = 0, w = lw, h = D.top } } end
    if nhover then State.status = (drum and "Drum Rack versions" or "Track versions") .. (vname and (": " .. vname) or "") .. (drum and " (click: save the drum rack as a version, or switch)" or " (click: save the track as a version, or switch)") end
    text(label, lx, 0, bx - lx, D.top, nhover and C.accent or C.text, 4, 3)
    lx = lx + lw + px(14)
    if vname then
      gfx.setfont(2)
      local vl = fit(vname, px(120))
      text(vl, lx - px(8), 0, px(130), D.top, C.dim, 4, 2)
      lx = lx + gfx.measurestr(vl) + px(8)
      gfx.setfont(3)
    end
  end
  if drum and not cfg.drum_unify then
    local pg = drum.guid
    local mode = Drum.mode[pg] or "pad"
    if button("dmpad", lx, by, px(40), bh, "Pad", mode == "pad") then Drum.mode[pg] = "pad" end
    if inrect(M.x, M.y, lx, by, px(40), bh) then State.status = "Show the selected pad's devices" end
    lx = lx + px(42)
    if button("dmtrk", lx, by, px(48), bh, "Track", mode == "track") then Drum.mode[pg] = "track" end
    if inrect(M.x, M.y, lx, by, px(48), bh) then State.status = "Show the drum track's own devices" end
    lx = lx + px(56)
  end
  if cfg.sends_bar and tr and tr ~= r.GetMasterTrack(0) then
    lx = Sends.bar(tr, lx, by, bx - px(170), bh) + px(6)
  end
  local right = bx - px(8)
  local hint = Drag.keylast and r.time_precise() - Drag.keylast.t < 2
    and ("Key: " .. Drag.keylast.text)
  local hint_w = 0
  if hint then
    gfx.setfont(2)
    hint_w = min(gfx.measurestr(hint), max(0, right - lx))
  end
  if State.status and right > lx then
    text(State.status, lx, 0, max(0, right - lx - (hint and hint_w + px(8) or 0)),
      D.top, C.dim, 4, 2)
  end
  if hint and hint_w > 0 then text(hint, right - hint_w, 0, hint_w, D.top, C.dim, 6, 2) end
end

ctx.draw_topbar = draw_topbar
