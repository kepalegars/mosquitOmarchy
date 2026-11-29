-- Waveforms. REAPER gives an item's peaks as the item plays -- after its start offset,
-- playback rate, volume and stretch markers (checked in REAPER 7.80) -- so the drawing
-- is exactly what is heard. Peaks are read for the visible part of an event, one
-- column per pixel, and kept until the project or the view changes.
local r = reaper
local ui = require("ui")
local view = require("timeline")

local floor, ceil, max, min = math.floor, math.ceil, math.max, math.min
local px = ui.px

local wave = {}
local cache = {}        -- take -> { key, xs, hi, lo }
local building = {}     -- source -> its take, while REAPER builds its peak file
local generation = 0    -- bumped to read every waveform again

-- read the peaks again on the next draw: while a drag changes what is heard (gain, rate, an
-- envelope, a marker) REAPER's project change count stands still until it is let go
function wave.invalidate() generation = generation + 1 end

-- the channels an event plays, by its channel mode (measured in REAPER 7.80; REAPER's item
-- peaks follow it): 0 as recorded, 1 the first two swapped, 2 the first two mixed to mono,
-- 3..66 one channel (mode - 2: 3 left, 4 right), 67.. a stereo pair from channel mode - 66.
-- A mono mode is drawn as one channel, as REAPER does.
function wave.channels(ev)
  local mode = ev.chan_mode or 0
  if mode >= 67 then return 2 end
  if mode >= 2 then return 1 end
  return max(1, min(8, floor(r.GetMediaSourceNumChannels(ev.source))))
end

-- peak files are built a little each frame (REAPER only reads peaks from them)
local BUILD_BUDGET = 0.004
function wave.build_step()
  local t0 = r.time_precise()
  for src, take in pairs(building) do
    -- (an item deleted or undone away meanwhile: its source is gone, so is the build)
    if not r.ValidatePtr2(0, take, "MediaItem_Take*") or r.GetMediaItemTake_Source(take) ~= src then
      building[src] = nil
    elseif r.PCM_Source_BuildPeaks(src, 1) == 0 then
      r.PCM_Source_BuildPeaks(src, 2)
      building[src] = nil
    end
    if r.time_precise() - t0 > BUILD_BUDGET then return true end
  end
  return next(building) ~= nil
end

-- the columns of `ev` between project times t0 and t1: screen x, the highest and lowest
-- sample of all its channels under each column (hi, lo), and of each channel (ch[c].hi, .lo).
-- Read on the view's pixel grid, a column a pixel: a waveform that stays where it is reads the
-- same peaks every frame while an edge or a crossfade is dragged (read from the event's start,
-- the columns slid by a fraction of a pixel and the waveform shimmered). The pixels the event
-- only partly covers, its first and last, are read on their own, over the part it covers.
local function columns(ev, t0, t1)
  local key = table.concat({ r.GetProjectStateChangeCount(0), generation, t0, t1, view.qn0, view.zoom, view.x0 }, ":")
  local cached = cache[ev.take]
  if cached and cached.key == key then return cached end
  local nch = wave.channels(ev)
  local xa, xb = view.time_x(t0), view.time_x(t1)
  local p0, p1 = ceil(xa), floor(xb)
  local spans = {}                 -- { from, to, first pixel, columns }
  if p1 < p0 then
    spans[1] = { t0, t1, floor(xa), 1 }
  else
    -- (an edge pixel the event covers a hair of is left out)
    if p0 - xa > 1e-3 then spans[#spans + 1] = { t0, view.x_time(p0), p0 - 1, 1 } end
    if p1 > p0 then spans[#spans + 1] = { view.x_time(p0), view.x_time(p1), p0, p1 - p0 } end
    if xb - p1 > 1e-3 then spans[#spans + 1] = { view.x_time(p1), t1, p1, 1 } end
  end
  local xs, hi, lo, chans = {}, {}, {}, {}
  for ch = 1, nch do chans[ch] = { hi = {}, lo = {} } end
  for _, span in ipairs(spans) do
    local cols = span[4]
    local buf = r.new_array(cols * nch * 2)
    local got = floor(r.GetMediaItemTake_Peaks(ev.take, cols / (span[2] - span[1]), span[1], nch, cols, 0, buf)) & 0xFFFFF
    if got == 0 then
      if r.PCM_Source_BuildPeaks(ev.source, 0) ~= 0 then building[ev.source] = ev.take end
      return nil
    end
    local samples = buf.table()
    local mins = got * nch          -- the minima follow all the maxima
    for i = 1, got do
      local h, l = -1, 1
      for ch = 1, nch do
        local k = (i - 1) * nch + ch
        local ch_hi, ch_lo = samples[k], samples[mins + k]
        local cc = chans[ch]
        cc.hi[#cc.hi + 1], cc.lo[#cc.lo + 1] = ch_hi, ch_lo
        if ch_hi > h then h = ch_hi end
        if ch_lo < l then l = ch_lo end
      end
      xs[#xs + 1], hi[#hi + 1], lo[#lo + 1] = span[3] + i - 1, h, l
    end
  end
  cached = { key = key, xs = xs, hi = hi, lo = lo, ch = chans }
  cache[ev.take] = cached
  return cached
end

-- one band of columns: the waveform between y and y + h (drawn smooth: ui.wave_band)
local function band(xs, hi, lo, y, h, amp)
  ui.wave_band(xs, hi, lo, #xs, ui.wave_mid(y, h), h / 2 * amp, y, y + h)
end

-- Zoomed in past one sample a pixel the samples themselves (wave.samples: as REAPER draws
-- the item, its fades in them) joined by lines, each sample a dot once there is room
local DOT_PX = 5
local scache = {}
-- a line cut to the band y0..y1 (Alt+wheel can take samples past it), true to its slope
local function clipped_line(xa, ya, xb, yb, y0, y1)
  if (ya < y0 and yb < y0) or (ya > y1 and yb > y1) then return end
  local function cut(xp, yp, xq, yq)
    local yc = yp < y0 and y0 or yp > y1 and y1 or yp
    if yc == yp then return xp, yp end
    return xp + (xq - xp) * (yc - yp) / (yq - yp), yc
  end
  local ax, ay = cut(xa, ya, xb, yb)
  local bx, by = cut(xb, yb, xa, ya)
  gfx.line(ax, ay, bx, by, 1)
end
wave.clipped_line = clipped_line

-- `n` frames of `ev` at `sr` from project time t0, per channel, as heard:
--   played as it is (rate 1, no stretch markers): REAPER's item peaks at the full rate --
--   fades, volume, polarity and channel mode in them, the same as the track's output
--   sample for sample (measured);
--   time-stretched: REAPER makes new audio as it plays (its peaks then are coarse blocks,
--   not samples), read from the take in fixed chunks -- each from the same place every time,
--   with a little pre-roll -- so it looks the same at every zoom and scroll (a read from
--   anywhere else comes out a little shifted); its fades, volume and polarity applied here
--   (the take's reading has its channel mode but not those).
local CHUNK, PRE = 0.25, 0.05          -- s: a chunk's length and its pre-roll
local chunks = {}                      -- take -> { key, [k] = { per channel } }
local function stretched(ev) return ev.rate ~= 1 or r.GetTakeNumStretchMarkers(ev.take) > 0 end
local function chunk(ev, k, sr, nch)
  local key = table.concat({ r.GetProjectStateChangeCount(0), generation, sr, nch, ev.offs, ev.rate, ev.pos }, ":")
  local cached = chunks[ev.take]
  if not (cached and cached.key == key) then
    cached = { key = key }
    chunks[ev.take] = cached
  end
  if cached[k] then return cached[k] end
  local pre = floor(PRE * sr)
  local n = floor(CHUNK * sr) + 2
  local acc = r.CreateTakeAudioAccessor(ev.take)
  local buf = r.new_array((n + pre) * nch)
  r.GetAudioAccessorSamples(acc, sr, nch, k * CHUNK - pre / sr, n + pre, buf)
  r.DestroyAudioAccessor(acc)
  local samples, out = buf.table(), {}
  for ch = 1, nch do
    local s_ = {}
    for i = 1, n do s_[i] = samples[(pre + i - 1) * nch + ch] end
    out[ch] = s_
  end
  cached[k] = out
  -- (the latest 24, 6 s: walked along a long take at this zoom, they would pile up by the 100 MB)
  cached.order = cached.order or {}
  cached.order[#cached.order + 1] = k
  if #cached.order > 24 then cached[table.remove(cached.order, 1)] = nil end
  return out
end
function wave.samples(ev, t0, sr, n, nch)
  if not stretched(ev) then
    local buf = r.new_array(n * nch * 2)
    local got = floor(r.GetMediaItemTake_Peaks(ev.take, sr, t0, nch, n, 0, buf)) & 0xFFFFF
    local samples, chans = buf.table(), {}
    for ch = 1, nch do
      local mono = {}
      for i = 1, n do
        if i <= got then
          mono[i] = (samples[(i - 1) * nch + ch] + samples[got * nch + (i - 1) * nch + ch]) / 2
        else
          mono[i] = 0
        end
      end
      chans[ch] = mono
    end
    return chans
  end
  local fades = require("fades")
  local level = ev.vol * (ev.invert and -1 or 1)
  local chans = {}
  for ch = 1, nch do chans[ch] = {} end
  for i = 1, n do
    local time = t0 + (i - 1) / sr
    local it = time - ev.pos                                  -- (item time)
    local v = 0
    if it >= 0 and it <= ev.len then
      local k = floor(it / CHUNK)
      local chunk_data = chunk(ev, k, sr, nch)
      local j = floor((it - k * CHUNK) * sr + 0.5) + 1
      local f = level
      if ev.fade_in > 0 and it < ev.fade_in then f = f * fades.gain(ev.fade_in_shape, ev.fade_in_dir, it / ev.fade_in) end
      local left = ev.len - it
      if ev.fade_out > 0 and left < ev.fade_out then f = f * fades.gain(ev.fade_out_shape, -ev.fade_out_dir, left / ev.fade_out) end
      for ch = 1, nch do chans[ch][i] = (chunk_data[ch][j] or 0) * f end
    else
      for ch = 1, nch do chans[ch][i] = 0 end
    end
  end
  return chans
end

local function draw_samples(ev, t0, t1, y, h, color, amp, split)
  local sr = max(1, floor(r.GetMediaSourceSampleRate(ev.source) * ev.rate + 0.5))
  local nch = wave.channels(ev)
  -- (played as it is, the samples where the source has them -- counted from the event's start,
  -- a start dragged by a fraction of a sample read slightly different values every frame)
  local base = stretched(ev) and ev.pos or ev.pos - ev.offs
  local i0 = floor((t0 - base) * sr) - 1
  local i1 = ceil((t1 - base) * sr) + 1
  local n = max(2, i1 - i0 + 1)
  local key = table.concat({ r.GetProjectStateChangeCount(0), generation, i0, n, sr, base }, ":")
  local cached = scache[ev.take]
  if not (cached and cached.key == key) then
    cached = { key = key, chans = wave.samples(ev, base + i0 / sr, sr, n, nch) }
    scache[ev.take] = cached
  end
  local bands = (split and nch > 1) and nch or 1
  local bh = h / bands
  local step = view.time_x(ev.pos + 1 / sr) - view.time_x(ev.pos)
  local dots = step >= px(DOT_PX)
  ui.col(color)
  for ch = 1, nch do
    local by = y + (bands > 1 and (ch - 1) * bh or 0)
    local mid, half = by + bh / 2, bh / 2 * amp
    local channel = cached.chans[ch]
    local lx, ly
    -- (the frames read reach one past the event's edges: the line is cut there)
    local ex0, ex1 = view.time_x(ev.pos), view.time_x(ev.pos + ev.len)
    for i = 1, n do
      local x = view.time_x(base + (i0 + i - 1) / sr)
      local yy = mid - channel[i] * half
      if lx and x > ex0 and lx < ex1 then
        local ax, ay, bx, by_ = lx, ly, x, yy
        if ax < ex0 then
          ay = ay + (by_ - ay) * (ex0 - ax) / (bx - ax)
          ax = ex0
        end
        if bx > ex1 then
          by_ = ay + (by_ - ay) * (ex1 - ax) / (bx - ax)
          bx = ex1
        end
        clipped_line(ax, ay, bx, by_, by, by + bh - 1)
      end
      -- (a dot only where it fits inside the event: one on its edge would stick out past it)
      if dots and yy >= by and yy <= by + bh - 1 and x >= ex0 + px(2) and x <= ex1 - px(2) then gfx.circle(x, yy, px(2), true, 1) end
      lx, ly = x, yy
    end
  end
  return true
end

-- draw `ev`'s waveform into the box x..x+w, y..y+h; `amp` zooms its height; `split`: each
-- channel in a band of its own. false: no peaks yet (REAPER is building them)
function wave.draw(ev, x, y, w, h, color, amp, split)
  local t0 = max(ev.pos, view.x_time(max(x, view.x0)))
  local t1 = min(ev.pos + ev.len, view.x_time(min(x + w, view.x0 + view.w)))
  local cols = ceil(view.time_x(t1) - view.time_x(t0))
  if cols < 1 then return true end
  -- (past one sample a pixel: the samples, not peaks)
  if not ev.offline and r.GetMediaSourceSampleRate(ev.source) * ev.rate * (t1 - t0) < cols then
    return draw_samples(ev, t0, t1, y, h, color, amp, split)
  end
  local cols = columns(ev, t0, t1)
  if not cols then return false end
  ui.col(color)
  if split and #cols.ch > 1 then
    local bh = h / #cols.ch
    for k, ch in ipairs(cols.ch) do band(cols.xs, ch.hi, ch.lo, floor(y + (k - 1) * bh), floor(bh), amp) end
  else
    band(cols.xs, cols.hi, cols.lo, y, h, amp)
  end
  return true
end

-- forget the peaks of takes no longer shown
function wave.keep_only(list)
  local shown = {}
  for _, ev in ipairs(list) do shown[ev.take] = true end
  for take in pairs(cache) do
    if not shown[take] then cache[take] = nil end
  end
  for take in pairs(scache) do
    if not shown[take] then scache[take] = nil end
  end
  for take in pairs(chunks) do
    if not shown[take] then chunks[take] = nil end
  end
end

return wave
