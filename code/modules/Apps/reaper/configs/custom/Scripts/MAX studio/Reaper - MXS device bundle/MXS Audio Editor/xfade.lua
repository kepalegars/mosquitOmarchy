-- An overlap drawn as the audio that plays there.
--   Combined (default)  one waveform: what the track plays -- REAPER's own mix of its items,
--                       fades, low-pass fades and all, before the track's FX -- with the two
--                       events over it as thin outlines (the earlier one's fade-out orange,
--                       the later one's fade-in blue), where both really play
--   Stacked             the two events one above the other, each faded (REAPER's crossfade
--                       editor's lanes)
-- The channels as the events show them: a band each when they are shown separately, else
-- the outer edge of all of them. Zoomed in to fewer than two samples a pixel the samples
-- are drawn as lines: the phasing as it plays.
-- Whether each event really plays there is tested against what the track plays: a muted
-- one, one on a lane that doesn't play, anything REAPER leaves out, isn't outlined.
--
-- How it is drawn, as DAWs draw waveforms: the audio of the overlap is read once when it
-- changes (not when the view does) and kept by time, with a pyramid of highest / lowest
-- values over blocks of 16, 256, 4096 samples; each frame draws its columns from the level
-- that fits the zoom. Scrolling and zooming read nothing and stay exactly in place; while
-- something is dragged the audio is read again at most every DRAG_EVERY.
-- Measured in REAPER 7.80: a take audio accessor reads in item time with offset and rate
-- applied but not the item's fades (they are applied here, with fades.lua's curves: exact
-- for REAPER's presets, close for other curvatures, low-pass not included); a track
-- accessor reads in project time with everything applied.
local r = reaper
local ui = require("ui")
local prefs = require("prefs")
local view = require("timeline")
local fades = require("fades")

local floor, ceil, max, min, abs = math.floor, math.ceil, math.max, math.min, math.abs
local rect, px = ui.rect, ui.px
local C = ui.C

local xfade = {}

local MAX_SUM = 1500000        -- frames the combination is read at full rate at most (beyond: what is in view)
local DETECT = 16000           -- samples the which-side-plays test reads over the overlap
local BLOCK = 16               -- the pyramid's step
local DRAG_EVERY = 0.06        -- while dragging: the combination read again at most this often
local cache = {}               -- "a:b:span" -> the overlap's state

-- `n` frames at `sr` from `t0`, a table per channel (for the play test and the samples)
local function read(acc, sr, t0, n, nch)
  local buf = r.new_array(n * nch)
  r.GetAudioAccessorSamples(acc, sr, nch, t0, n, buf)
  local samples, out = buf.table(), {}
  for c = 1, nch do out[c] = {} end
  for i = 1, n do
    local base = (i - 1) * nch
    for c = 1, nch do out[c][i] = samples[base + c] end
  end
  return out
end

-- an event's frames from project time t0, its fade (`which`) applied, per channel
local function faded(ev, which, t0, sr, n, nch)
  local acc = r.CreateTakeAudioAccessor(ev.take)
  local channels = read(acc, sr, t0 - ev.pos, n, nch)
  r.DestroyAudioAccessor(acc)
  local g0 = ev.vol * (ev.invert and -1 or 1)
  for i = 1, n do
    local time = t0 + (i - 1) / sr
    local fade = 1
    if time < ev.pos or time > ev.pos + ev.len then
      fade = 0
    elseif which == "out" and ev.fade_out > 0 then
      local u = (ev.pos + ev.len - time) / ev.fade_out
      if u < 1 then fade = fades.gain(ev.fade_out_shape, -ev.fade_out_dir, max(0, u)) end
    elseif which == "in" and ev.fade_in > 0 then
      local u = (time - ev.pos) / ev.fade_in
      if u < 1 then fade = fades.gain(ev.fade_in_shape, ev.fade_in_dir, max(0, u)) end
    end
    for c = 1, nch do channels[c][i] = channels[c][i] * fade * g0 end
  end
  return channels
end

-- the combination (what the track plays) over r0..r1 at full rate, in one pass straight into
-- a pyramid per channel: level 1 the highest / lowest of BLOCK frames, each next level of
-- BLOCK of the one before
local function sum_pyramid(tr, r0, r1, sr)
  local n = max(2, ceil((r1 - r0) * sr))
  local acc = r.CreateTrackAudioAccessor(tr)
  local buf = r.new_array(n * 2)
  r.GetAudioAccessorSamples(acc, sr, 2, r0, n, buf)
  r.DestroyAudioAccessor(acc)
  local samples = buf.table()
  local chans = {}
  for c = 1, 2 do
    local H, L, j = {}, {}, 0
    for b0 = 0, n - 1, BLOCK do
      local h, l = -2, 2
      for i = b0, min(n - 1, b0 + BLOCK - 1) do
        local v = samples[i * 2 + c]
        if v > h then h = v end
        if v < l then l = v end
      end
      j = j + 1
      H[j], L[j] = h, l
    end
    local levels = { { hi = H, lo = L } }
    local prev = levels[1]
    while #prev.hi > BLOCK do
      local hi, lo, ph, pl = {}, {}, prev.hi, prev.lo
      local count = #ph
      for k = 1, ceil(count / BLOCK) do
        local a, b = (k - 1) * BLOCK + 1, min(count, k * BLOCK)
        local h, l = ph[a], pl[a]
        for i = a + 1, b do
          if ph[i] > h then h = ph[i] end
          if pl[i] < l then l = pl[i] end
        end
        hi[k], lo[k] = h, l
      end
      prev = { hi = hi, lo = lo }
      levels[#levels + 1] = prev
    end
    chans[c] = levels
  end
  return chans, n
end

-- an overlap's combination, read the first time it is drawn (data.sum: its pyramid, data.n its frames; data.cost:
-- how long that took, which spaces the readings while something is dragged)
local function ensure_sum(data)
  if data.sum then return end
  local start = r.time_precise()
  data.sum, data.n = sum_pyramid(r.GetMediaItem_Track(data.b.item), data.r0, data.r1, data.sr)
  data.cost = r.time_precise() - start
end

-- the highest / lowest of frames f0..f1 (0-based) of a pyramid (level 1: blocks of BLOCK)
local function range(levels, f0, f1, n)
  f0, f1 = max(0, f0), min(n - 1, f1)
  if f1 < f0 then return nil end
  local lv, size = 1, BLOCK
  while levels[lv + 1] and size * BLOCK * 2 <= f1 - f0 + 1 do lv, size = lv + 1, size * BLOCK end
  local L = levels[lv]
  local h, l = -math.huge, math.huge
  for j = floor(f0 / size) + 1, floor(f1 / size) + 1 do
    local hj, lj = L.hi[j], L.lo[j]
    if hj then
      if hj > h then h = hj end
      if lj < l then l = lj end
    end
  end
  return h, l
end

local function mono(chans, n)
  local mono = {}
  for i = 1, n do
    local v = 0
    for _, s in ipairs(chans) do v = v + s[i] end
    mono[i] = v / #chans
  end
  return mono
end

-- which side plays: the track's sum fitted as a mix of the two (least squares), so the
-- track's gain, pan and pan law don't matter; a side plays when its share is clearly there
local function plays(sum, out, inn, n)
  local so, si, oo, ii, oi = 0, 0, 0, 0, 0
  for i = 1, n do
    local s_, o, v = sum[i], out[i], inn[i]
    so, si, oo, ii, oi = so + s_ * o, si + s_ * v, oo + o * o, ii + v * v, oi + o * v
  end
  local out_silent, in_silent = oo < 1e-6, ii < 1e-6
  local a, b = 0, 0
  if out_silent and not in_silent then
    b = si / ii
  elseif in_silent and not out_silent then
    a = so / oo
  elseif not out_silent then
    local det = oo * ii - oi * oi
    if abs(det) > 1e-12 then
      a, b = (so * ii - si * oi) / det, (si * oo - so * oi) / det
    else a, b = so / oo, so / oo end
  end
  return not out_silent and a > 0.2, not in_silent and b > 0.2, out_silent, in_silent
end

local function play_test(a, b, t0, t1, na, nb)
  local sr = max(100, floor(DETECT / max(1e-4, t1 - t0)))
  local n = max(2, floor((t1 - t0) * sr))
  local out, inn = faded(a, "out", t0, sr, n, na), faded(b, "in", t0, sr, n, nb)
  local acc = r.CreateTrackAudioAccessor(r.GetMediaItem_Track(b.item))
  local sum = read(acc, sr, t0, n, 2)
  r.DestroyAudioAccessor(acc)
  return plays(mono(sum, n), mono(out, n), mono(inn, n), n)
end

-- the overlap's state: the events, the combination's pyramid, which side plays
local function audio(a, b, t0, t1, span)
  local k = tostring(a.item) .. ":" .. tostring(b.item) .. ":" .. span
  local key = table.concat({ r.GetProjectStateChangeCount(0), t0, t1, a.vol, b.vol, a.fade_out, b.fade_in,
    a.fade_out_dir, b.fade_in_dir, a.fade_out_shape, b.fade_in_shape, a.pos, b.pos, a.len, b.len, a.offs, b.offs,
    a.rate, b.rate, a.fade_out_lpf and 1 or 0, b.fade_in_lpf and 1 or 0, a.mute and 1 or 0, b.mute and 1 or 0 }, ":")
  local wave = require("waveform")
  local na, nb = wave.channels(a), wave.channels(b)
  local sr = max(8000, floor(r.GetMediaSourceSampleRate(b.source) + 0.5))
  local v0, v1 = max(t0, view.x_time(view.x0)), min(t1, view.x_time(view.x0 + view.w))
  local data = cache[k]
  if data then data.a, data.b = a, b end
  local covers = data and data.r0 <= v0 + 1e-9 and data.r1 >= v1 - 1e-9
  if data and data.key == key and covers then return data end
  -- (while dragging, the last reading a little longer: drawn where it belongs in time; a long
  -- crossfade's reading takes a while (31 s: 130 ms), so it is read at most a fifth of the time)
  if data and ui.active and data.key ~= key and covers and r.time_precise() - data.at < max(DRAG_EVERY, 4 * (data.cost or 0)) then return data end
  local r0, r1 = t0, t1
  if (t1 - t0) * sr > MAX_SUM then
    local w = v1 - v0
    r0, r1 = max(t0, v0 - w), min(t1, v1 + w)
  end
  -- (from a fixed grid in project time, the pyramid's largest block: its blocks then stay where they
  -- are in time when the overlap's start moves -- read from the start itself they slid with it, and
  -- the waveform shimmered while the crossfade was dragged)
  r0 = floor(r0 * sr / BLOCK ^ 4) * BLOCK ^ 4 / sr
  -- (the combination -- what the track plays, its pyramid -- is read when it is drawn: xfade.sum. The crossfade
  -- editor's lanes draw each side alone, from REAPER's peaks, and never need it: dragging a fade there read the
  -- whole overlap's mix again every few frames for nothing)
  local nc = { key = key, at = r.time_precise(), r0 = r0, r1 = r1, sr = sr, nch = max(na, nb), na = na, nb = nb,
    a = a, b = b, t0 = t0, t1 = t1, cost = data and data.cost or 0 }
  if data and (data.key == key or ui.active) then
    nc.out_plays, nc.in_plays, nc.out_silent, nc.in_silent = data.out_plays, data.in_plays, data.out_silent, data.in_silent
  else
    nc.out_plays, nc.in_plays, nc.out_silent, nc.in_silent = play_test(a, b, t0, t1, na, nb)
  end
  cache[k] = nc
  xfade.last = nc          -- (for the tests)
  return nc
end

-- an event's peaks over x0..x1, a column a pixel (REAPER's: its fades, volume and envelopes
-- in them), per channel { hi, lo }, cached for the view
local function side_columns(data, which, x0, x1)
  local ev = which == "out" and data.a or data.b
  local nch = which == "out" and data.na or data.nb
  local key = table.concat({ data.key, x0, x1, view.qn0, view.zoom }, ":")
  data.sides = data.sides or {}
  local side = data.sides[which]
  if side and side.key == key then return side end
  local t0, t1 = view.x_time(x0), view.x_time(x1)
  local cols = max(1, floor(x1 - x0))
  local buf = r.new_array(cols * nch * 2)
  local got = floor(r.GetMediaItemTake_Peaks(ev.take, cols / (t1 - t0), t0, nch, cols, 0, buf)) & 0xFFFFF
  local samples = buf.table()
  side = { key = key, ch = {} }
  for ch = 1, nch do side.ch[ch] = { hi = {}, lo = {} } end
  for i = 1, got do
    for ch = 1, nch do
      side.ch[ch].hi[i] = samples[(i - 1) * nch + ch]
      side.ch[ch].lo[i] = samples[got * nch + (i - 1) * nch + ch]
    end
  end
  data.sides[which] = side
  return side
end

-- zoomed in to the samples: the visible frames of each signal (cached for the view)
local function samples_in_view(data, x0, x1)
  local t0, t1 = view.x_time(x0), view.x_time(x1)
  local key = table.concat({ data.key, x0, x1, view.qn0, view.zoom }, ":")
  if data.raw and data.raw.key == key then return data.raw end
  local i0 = floor(t0 * data.sr) - 1
  local f0 = i0 / data.sr
  local n = max(2, ceil((t1 - f0) * data.sr) + 2)
  -- each side as REAPER draws it (its peaks at the full rate: the fades in them, as the
  -- events' own waveforms beside the overlap); what plays from the track -- unless either
  -- side is time-stretched (a rate or stretch markers): REAPER makes new audio for those as
  -- it plays, so the sum of the sides, which runs on from the waveforms either side
  local wave = require("waveform")
  local out, inn = wave.samples(data.a, f0, data.sr, n, data.na), wave.samples(data.b, f0, data.sr, n, data.nb)
  -- (silent outside its own event: the frames read reach one past the overlap, and REAPER's
  -- peaks there are the source's, not nothing -- a tick at the overlap's edges)
  local function outside_only(chans, ev)
    for _, ch in ipairs(chans) do
      for i = 1, n do
        local t = f0 + (i - 1) / data.sr
        if t < ev.pos or t > ev.pos + ev.len then ch[i] = 0 end
      end
    end
  end
  outside_only(out, data.a)
  outside_only(inn, data.b)
  local sum
  local function stretched(ev) return ev.rate ~= 1 or r.GetTakeNumStretchMarkers(ev.take) > 0 end
  if stretched(data.a) or stretched(data.b) then
    sum = {}
    for ch = 1, 2 do
      local o, i_, t = out[min(ch, data.na)], inn[min(ch, data.nb)], {}
      for k = 1, n do t[k] = o[k] + i_[k] end
      sum[ch] = t
    end
  else
    local acc = r.CreateTrackAudioAccessor(r.GetMediaItem_Track(data.b.item))
    sum = read(acc, data.sr, f0, n, 2)
    r.DestroyAudioAccessor(acc)
  end
  data.raw = { key = key, t0 = f0, n = n, sum = sum, out = out, inn = inn }
  return data.raw
end

-- a signal's channel `ch` (a mono one's only channel stands in for each)
local function chan(t, ch) return t[min(ch, #t)] end

-- `name` ("sum", "out", "inn") of channel `ch` ("all": the outer edge of every channel) in
-- the band y..y+h over x0..x1: filled columns, or zoomed in the samples as a line;
-- `outline`: the edge alone
local function band(data, name, ch, x0, x1, y, h, amp, color, alpha, outline)
  if name == "sum" then ensure_sum(data) end
  local mid, half = y + h / 2, h / 2 * amp
  local function yv(v) return max(y, min(y + h - 1, mid - v * half)) end
  ui.col(color, alpha)
  local n_src = name == "sum" and 2 or (name == "out" and data.na or data.nb)
  local chans = {}
  if ch == "all" then
    for k = 1, n_src do chans[k] = k end
  else
    chans[1] = min(ch, n_src)
  end
  local spp = data.sr * (view.x_time(x0 + 1) - view.x_time(x0))      -- frames a pixel
  -- (zoomed in to a few blocks a pixel: the frames themselves, so a column isn't a whole
  -- pyramid block wide -- blocky -- but exactly its own frames)
  local raw = spp < BLOCK * 2 and samples_in_view(data, x0, x1) or nil
  if spp < 2 then
    -- the samples themselves, joined, cut at the overlap's edges (the frames read reach one
    -- past them); each a dot once there is room, as the events' own
    local dots = view.time_x(raw.t0 + 1 / data.sr) - view.time_x(raw.t0) >= px(5)
    for _, k in ipairs(chans) do
      local channel = chan(raw[name], k)
      local lx, ly
      for i = 1, raw.n do
        local x = view.time_x(raw.t0 + (i - 1) / data.sr)
        local yy = yv(channel[i])
        if lx and x > x0 and lx < x1 then
          local ax, ay, bx, by = lx, ly, x, yy
          if ax < x0 then
            ay = ay + (by - ay) * (x0 - ax) / (bx - ax)
            ax = x0
          end
          if bx > x1 then
            by = ay + (by - ay) * (x1 - ax) / (bx - ax)
            bx = x1
          end
          gfx.line(ax, ay, bx, by, 1)
        end
        -- (a dot only where it fits inside the overlap, as the events' own)
        if dots and not outline and x >= x0 + px(2) and x <= x1 - px(2) then gfx.circle(x, yy, px(2), true, 1) end
        lx, ly = x, yy
      end
    end
    return
  end
  -- the columns: from the frames when zoomed in close, else the combination from its
  -- pyramid and a side from REAPER's peaks
  local side = not raw and name ~= "sum" and side_columns(data, name == "out" and "out" or "in", x0, x1)
  local lh, ll
  local XS, H, L, nc = {}, {}, {}, 0        -- (the filled columns, drawn in one go after)
  for x = floor(x0), floor(x1) - 1 do
    local h_, l_
    if raw then
      local i0 = floor((view.x_time(x) - raw.t0) * data.sr) + 1
      local i1 = max(i0, floor((view.x_time(x + 1) - raw.t0) * data.sr))
      for _, k in ipairs(chans) do
        local channel = chan(raw[name], k)
        for i = max(1, i0), min(raw.n, i1) do
          local v = channel[i]
          if v then
            h_ = h_ and max(h_, v) or v
            l_ = l_ and min(l_, v) or v
          end
        end
      end
    elseif side then
      local i = x - floor(x0) + 1
      for _, k in ipairs(chans) do
        local col = side.ch[k]
        local hh, lk = col and col.hi[i], col and col.lo[i]
        if hh then
          h_ = h_ and max(h_, hh) or hh
          l_ = l_ and min(l_, lk) or lk
        end
      end
    else
      local f0 = floor((view.x_time(x) - data.r0) * data.sr)
      local f1 = max(f0, floor((view.x_time(x + 1) - data.r0) * data.sr))
      for _, k in ipairs(chans) do
        local hh, lk = range(data.sum[k], f0, f1, data.n)
        if hh then
          h_ = h_ and max(h_, hh) or hh
          l_ = l_ and min(l_, lk) or lk
        end
      end
    end
    if h_ then
      if outline then
        local hy, ly = yv(max(0, h_)), yv(min(0, l_))
        if lh then
          gfx.line(x - 1, lh, x, hy, 1)
          gfx.line(x - 1, ll, x, ly, 1)
        end
        lh, ll = hy, ly
      else
        nc = nc + 1
        XS[nc], H[nc], L[nc] = x, h_, l_
      end
    end
  end
  if nc > 0 then ui.wave_band(XS, H, L, nc, ui.wave_mid(y, h), half, y, y + h) end
end

local function channel_list(data)
  local choices = {}
  if prefs.split_channels and data.nch > 1 then
    for ch = 1, data.nch do choices[ch] = ch end
  else
    choices[1] = "all"
  end
  return choices
end

-- the overlap of a and b, over the events' bodies (top..bottom on screen)
function xfade.draw(a, b, top, bottom, amp, paint_top)
  local t0, t1 = b.pos, a.pos + a.len
  local x0 = floor(max(view.x0, view.time_x(t0)))
  local x1 = floor(min(view.x0 + view.w, view.time_x(t1)))
  if x1 - x0 < 2 then return end
  local data = audio(a, b, t0, t1, "overlap")
  local h = bottom - top
  paint_top = paint_top or top
  rect(x0, paint_top, x1 - x0, bottom - paint_top, C.event, 1)
  -- (the grid lines too, when wanted: the overlap's paint covers the event's)
  if prefs.xf_grid then view.draw_grid(top, h, x0, x1, C.grid_event, C.grid_event_bar) end
  local chans = channel_list(data)
  if prefs.xfade_view == "stacked" then
    -- the two events one above the other, each in its channels' bands
    local half = h / 2
    for k, side in ipairs({ { "out", C.xf_out, data.out_plays }, { "inn", C.xf_in, data.in_plays } }) do
      local y0 = top + (k - 1) * half
      local bh = half / #chans
      for j, ch in ipairs(chans) do
        band(data, side[1], ch, x0, x1, y0 + (j - 1) * bh, bh, amp, side[2], side[3] and 1 or 0.3)
      end
      if k == 2 then rect(x0, floor(y0), x1 - x0, 1, C.border, 1) end
    end
    return
  end
  local bh = h / #chans
  local both = data.out_plays and data.in_plays
  for j, ch in ipairs(chans) do
    local y = top + (j - 1) * bh
    band(data, "sum", ch, x0, x1, y, bh, amp, C.wave, 1)
    -- (the sides outlined only where both play: else the waveform is the one that does)
    if both then
      band(data, "out", ch, x0, x1, y, bh, amp, C.xf_out, 0.9, true)
      band(data, "inn", ch, x0, x1, y, bh, amp, C.xf_in, 0.9, true)
    end
  end
end

-- the two events over x0..x1 each in its band (the crossfade editor's lanes): `a` faded out
-- in top..top+h1, `b` faded in in top2..top2+h2. Their audio is kept for the editor's span
-- (the crossfade with room either side), read again when that or the audio changes.
-- an event's audio outside its own edges over xa..xb (REAPER's crossfade editor shows it, out of
-- bounds): its source as it is -- its volume, no fades (REAPER's item peaks reach past the
-- edges with the fades' maths still applied, so a fade change would change it)
local function outside(ev, ch_list, xa, xb, y, bh, amp, color)
  xa, xb = floor(xa), floor(xb)
  if xb - xa < 1 or ev.offline then return end
  local events = require("events")
  local s0, s1 = events.time_src(ev, view.x_time(xa)), events.time_src(ev, view.x_time(xb))
  if s1 <= s0 then return end
  local nch = max(1, min(8, floor(r.GetMediaSourceNumChannels(ev.source))))
  local cols = xb - xa
  local buf = r.new_array(cols * nch * 2)
  local got = floor(r.PCM_Source_GetPeaks(ev.source, cols / (s1 - s0), s0, nch, cols, 0, buf)) & 0xFFFFF
  if got < 1 then return end
  local samples = buf.table()
  local gain = ev.vol * (ev.invert and -1 or 1)
  ui.col(color, 0.4)
  -- (the source's channels as the event plays them: its channel mode -- REAPER's item peaks
  -- have it, the source's don't)
  local mode = ev.chan_mode or 0
  local outs = require("waveform").channels(ev)
  local function src_hi_lo(i, k)
    local function at(c)
      c = max(1, min(nch, c))
      return samples[(i - 1) * nch + c], samples[got * nch + (i - 1) * nch + c]
    end
    if mode == 2 then
      local h1, l1 = at(1)
      local h2, l2 = at(2)
      return (h1 + h2) / 2, (l1 + l2) / 2
    end
    local channel = k
    if mode == 1 then
      channel = (k == 1) and 2 or (k == 2 and 1 or k)
    elseif mode >= 67 then
      channel = mode - 66 + k - 1
    elseif mode >= 3 then channel = mode - 2 end
    return at(channel)
  end
  for j, ch in ipairs(ch_list) do
    -- ("all": every channel's outer edge in one band)
    local k0, k1 = 1, outs
    if ch ~= "all" then
      k0 = min(ch, outs)
      k1 = k0
    end
    local y0 = y + (j - 1) * bh
    local H, L = {}, {}
    for i = 1, got do
      local hi, lo = -math.huge, math.huge
      for k = k0, k1 do
        local a_, b_ = src_hi_lo(i, k)
        a_, b_ = a_ * gain, b_ * gain
        if gain < 0 then a_, b_ = b_, a_ end
        hi, lo = max(hi, a_), min(lo, b_)
      end
      H[i], L[i] = hi, lo
    end
    ui.wave_band(xa, H, L, got, ui.wave_mid(y0, bh), bh / 2 * amp, y0, y0 + bh)
  end
end

function xfade.lanes(a, b, x0, x1, top, h1, top2, h2, amp)
  x0, x1 = floor(x0), floor(x1)
  if x1 - x0 < 2 then return end
  local pad = max((a.pos + a.len - b.pos) * 0.6, 0.05)
  local data = audio(a, b, max(a.pos, b.pos - pad), min(b.pos + b.len, a.pos + a.len + pad), "editor")
  local chans = channel_list(data)
  for _, side in ipairs({ { "out", C.xf_out, top, h1, a }, { "inn", C.xf_in, top2, h2, b } }) do
    local ev = side[5]
    local bh = side[4] / #chans
    -- (within the event: as it plays, its fades in it; outside: its source, dimmed)
    local ex0, ex1 = max(x0, floor(view.time_x(ev.pos))), min(x1, floor(view.time_x(ev.pos + ev.len)))
    if ex1 - ex0 >= 2 then
      for j, ch in ipairs(chans) do band(data, side[1], ch, ex0, ex1, side[3] + (j - 1) * bh, bh, amp, side[2], 0.95) end
    end
    outside(ev, chans, x0, min(x1, ex0), side[3], bh, amp, side[2])
    outside(ev, chans, max(x0, ex1), x1, side[3], bh, amp, side[2])
  end
end

-- the status line's words for the mouse over the overlap of a and b
function xfade.hint(a, b)
  local data = cache[tostring(a.item) .. ":" .. tostring(b.item) .. ":overlap"]
  if not data then return nil end
  if data.out_plays and data.in_plays then
    return "Crossfade: what plays here - orange: the earlier event fading out, blue: the later one fading in - double-click: edit it - right-click: its menu"
  end
  if data.out_plays or data.in_plays then return "Overlap: only the " .. (data.out_plays and "earlier" or "later") .. " event plays here (the waveform is what plays)" end
  return "Overlap: nothing plays here"
end

-- forget the overlaps no longer there
function xfade.prune(list)
  local keep = {}
  for i = 1, #list - 1 do
    local p = tostring(list[i].item) .. ":" .. tostring(list[i + 1].item) .. ":"
    keep[p .. "overlap"], keep[p .. "editor"] = true, true
  end
  for k in pairs(cache) do
    if not keep[k] then cache[k] = nil end
  end
end

return xfade
