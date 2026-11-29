-- @license MIT
-- Waveform peaks and RS5k (ReaSamplOmatic5000) sample handling for MXS Chain.

local ctx = ...
local r, U, Drag, gcp, scp, Op = ctx.r, ctx.U, ctx.Drag, ctx.gcp, ctx.scp, ctx.Op
local col = U.col
local floor, ceil, max, min, abs = math.floor, math.ceil, math.max, math.min, math.abs

---------------------------------------------------------------------------
-- Waveform peaks (for RS5k sample displays and drum pads)
---------------------------------------------------------------------------

local Wave = { cache = {}, n = 0 }

function Wave.peaks(path, cols)
  if not path or path == "" or cols < 2 then return nil end
  local key = path .. "|" .. cols
  local cached = Wave.cache[key]
  local now = r.time_precise()
  if cached ~= nil then
    if cached == false then return nil end
    if cached.build then return Wave.build(key, cached) end
    if cached.retry then Drag.live = true end     -- (asked again soon: drawn again soon)
    if not (cached.retry and now > cached.retry) then return cached end
  end
  -- (unreadable, or silent - peaks not there yet, a file still being written: asked again a few times, then left)
  local tries = (cached and cached.tries or 0) + 1
  local src = r.PCM_Source_CreateFromFile(path)
  local len = src and r.GetMediaSourceLength(src)
  if not len or len <= 0 then
    if src then r.PCM_Source_Destroy(src) end
    Wave.cache[key] = tries < 6 and { len = 0, retry = now + 0.5, tries = tries } or false
    return nil
  end
  -- (no more columns than the file has frames: zoomed in further, they are its samples)
  local frames = floor(len * (r.GetMediaSourceSampleRate(src) or 0))
  local job = { build = src, len = len, nch = max(1, r.GetMediaSourceNumChannels(src) or 1), tries = tries,
    cols = frames >= 2 and min(cols, frames) or cols, frames = frames, ready = r.PCM_Source_BuildPeaks(src, 0) == 0 }
  Wave.cache[key] = job
  return Wave.build(key, job)
end

-- the peaks of a file: built a slice per frame (a long file doesn't stop the rack), then read once.
-- Until then the job itself stands in (its length, no columns)
function Wave.build(key, job)
  local src, cols, nch, len = job.build, job.cols, job.nch, job.len
  if not job.ready then
    local t0 = r.time_precise()
    repeat
      if r.PCM_Source_BuildPeaks(src, 1) == 0 then
        job.ready = true
        break
      end
    until r.time_precise() - t0 > 0.015
    Drag.live = true
    if not job.ready then return job end
    r.PCM_Source_BuildPeaks(src, 2)
  end
  local buf = r.new_array(cols * nch * 2)
  local ret = r.PCM_Source_GetPeaks(src, cols / len, 0, nch, cols, 0, buf)
  local count = floor(ret or 0) & 0xFFFFF
  local samples = buf.table()
  -- each column: the loudest of its channels (out[i], for the transients), and its highest and lowest
  -- sample (hi / lo, for the drawing)
  local out = { len = len, tries = job.tries, frames = job.frames, hi = {}, lo = {} }
  for i = 1, cols do
    local m, h, l = 0, 0, 0
    if i <= count then
      h, l = -1, 1
      for ch = 1, nch do
        local hi = samples[(i - 1) * nch + ch] or 0
        local lo = samples[cols * nch + (i - 1) * nch + ch] or 0
        m = max(m, abs(hi), abs(lo))
        if hi > h then h = hi end
        if lo < l then l = lo end
      end
    end
    out[i], out.hi[i], out.lo[i] = m, h, l
  end
  r.PCM_Source_Destroy(src)
  local peak = 0
  for i = 1, cols do
    if out[i] > peak then peak = out[i] end
  end
  if (count == 0 or peak == 0) and job.tries < 6 then out.retry = r.time_precise() + 0.4 end
  if Wave.n > 300 then
    for k, c in pairs(Wave.cache) do
      if c and c.build and k ~= key then r.PCM_Source_Destroy(c.build) end
    end
    Wave.cache, Wave.n = {}, 0
  end
  Wave.cache[key], Wave.n = out, Wave.n + 1
  return out
end

-- the part a..b (0..1 of the file) of peaks, over w px, the amplitude times amp (drawn smooth: U.draw_peaks)
function Wave.draw_range(pk, a, b, amp, x, y, w, h, c, alpha)
  if not (pk and pk.hi) then return end
  col(c, alpha)
  U.draw_peaks(pk, a, b, amp, x, y, w, h)
end
function Wave.draw(pk, x, y, w, h, c, a) Wave.draw_range(pk, 0, 1, 1, x, y, w, h, c, a) end
-- the columns to ask for to show the part `span` (0..1) of a file over w px: about one a pixel, in
-- doublings (so they are reused while zooming), at most one a frame (deeper in, the samples are drawn)
function Wave.cols(w, span) return max(2, floor(w * 2 ^ math.ceil(math.log(1 / max(span, 1e-6), 2) - 1e-9))) end

---------------------------------------------------------------------------
-- RS5k (ReaSamplOmatic5000) sample handling
---------------------------------------------------------------------------

local Sampler = { AUDIO = { wav = true, aif = true, aiff = true, flac = true, mp3 = true, ogg = true, opus = true, wv = true } }

function Sampler.file(t, addr) return gcp(t, addr, "FILE0") end

function Sampler.base(p) return ((p:match("([^/\\]+)$") or p):gsub("%.[^.]*$", "")) end

-- index of the RS5k instance on a track (RS5k manager stores its GUID on pad tracks)
function Sampler.find(track)
  local ok, guid = r.GetSetMediaTrackInfo_String(track, "P_EXT:MPLRS5KMAN_CHILD_INSTR_FXGUID", "", false)
  local n = r.TrackFX_GetCount(track)
  if ok and guid ~= "" then
    for i = 0, n - 1 do
      if r.TrackFX_GetFXGUID(track, i) == guid then return i end
    end
  end
  for i = 0, n - 1 do
    local name = gcp(track, i, "fx_name") or select(2, r.TrackFX_GetFXName(track, i, ""))
    if name:find("ReaSamplOmatic5000", 1, true) then return i end
  end
end

-- what came with a sample dropped from the MXS Browser (Sampler.range: { file, start, end, pitch = semitones }):
-- its part of the file, and the pitch the browser played it at as the sampler's transpose. Used once.
function Sampler.apply_range(track, addr, path)
  local rg = Sampler.range
  Sampler.range = nil
  if not (rg and rg[1] == path) then return end
  r.TrackFX_SetParamNormalized(track, addr, 13, rg[2])
  r.TrackFX_SetParamNormalized(track, addr, 14, rg[3])
  if rg.pitch then Sampler.set_semis(track, addr, 15, rg.pitch) end
end
-- an RS5k parameter set to a value in its own units (semitones for the pitch): found by its display
function Sampler.set_semis(track, addr, p, target)
  local function at(v)
    local _, f = r.TrackFX_FormatParamValueNormalized(track, addr, p, v, "")
    return tonumber((f or ""):match("[%-%+]?%d+%.?%d*"))
  end
  local v0, v1 = at(0), at(1)
  if not (v0 and v1) or v0 == v1 then return end
  local lo, hi = 0, 1
  for _ = 1, 40 do
    local mid = (lo + hi) / 2
    local v = at(mid)
    if not v then return end
    if (v < target) == (v1 > v0) then lo = mid else hi = mid end
  end
  r.TrackFX_SetParamNormalized(track, addr, p, (lo + hi) / 2)
end

function Sampler.set(track, addr, path, record_undo)
  if not path or path == "" then return end
  local old = gcp(track, addr, "FILE0") or ""
  scp(track, addr, "FILE0", path)
  scp(track, addr, "DONE", "")
  Sampler.apply_range(track, addr, path)
  -- pad tracks that were named after their sample follow the new one
  local ok, note = r.GetSetMediaTrackInfo_String(track, "P_EXT:MPLRS5KMAN_NOTE", "", false)
  local _, name = r.GetSetMediaTrackInfo_String(track, "P_NAME", "", false)
  if ok and note ~= "" and (name == "" or (old ~= "" and name == Sampler.base(old))) then
    r.GetSetMediaTrackInfo_String(track, "P_NAME", Sampler.base(path), true)
  end
  if Sampler.on_load then Sampler.on_load(track, addr) end
  if record_undo ~= false then r.Undo_OnStateChangeEx2(0, "Load sample: " .. Sampler.base(path), -1, -1) end
end

-- next / previous audio file in the sample's folder
function Sampler.step(track, addr, dir)
  local cur = Sampler.file(track, addr)
  if not cur or cur == "" then return end
  local folder, sep = cur:match("^(.*)([/\\])[^/\\]*$")
  if not folder then return end
  local files, i = {}, 0
  while true do
    local file = r.EnumerateFiles(folder, i)
    if type(file) ~= "string" then break end
    local ext = (file:match("%.([^.]+)$") or ""):lower()
    if Sampler.AUDIO[ext] then files[#files + 1] = file end
    i = i + 1
  end
  if #files == 0 then return end
  table.sort(files, function(a, b) return a:lower() < b:lower() end)
  local cur_name = cur:match("[^/\\]+$")
  local index = 1
  for k, file in ipairs(files) do
    if file == cur_name then index = k end
  end
  Sampler.set(track, addr, folder .. sep .. files[(index - 1 + dir) % #files + 1])
end

-- reversed copies live in Data/FXDR reversed; map.txt remembers which original they came from
-- (copies written before v2 read their audio wrongly: they are only used to find the way back)
function Sampler.rev_dir() return r.GetResourcePath() .. "/Data/FXDR reversed/v2" end
function Sampler.rev_map()
  if Sampler.revm then return Sampler.revm, Sampler.revold end
  local new_map, old = {}, {}
  for k, dir in ipairs({ Sampler.rev_dir(), r.GetResourcePath() .. "/Data/FXDR reversed" }) do
    local file = io.open(dir .. "/map.txt", "r")
    if file then
      for line in file:lines() do
        local a, b = line:match("^(.-)\t(.+)$")
        if a then (k == 1 and new_map or old)[a] = b end
      end
      file:close()
    end
  end
  Sampler.revm, Sampler.revold = new_map, old
  return new_map, old
end
function Sampler.rev_of(path)
  if not path or path == "" then return nil end
  local m, old = Sampler.rev_map()
  return m[path] or old[path]
end

-- raw audio of a file, through an audio accessor on a temporary (hidden) take, read a block at a time
-- (interleaved samples) - a long file is never held in memory whole. Works for every format REAPER reads.
Sampler.BLOCK = 16384
Sampler.REVERSE_MAX_SECONDS = 120
function Sampler.audio_open(path, max_len)
  local src = r.PCM_Source_CreateFromFile(path)
  if not src then return nil end
  local sr = r.GetMediaSourceSampleRate(src)
  local nch = max(1, floor(r.GetMediaSourceNumChannels(src) or 1))
  local len = r.GetMediaSourceLength(src)
  if not sr or sr <= 0 or not len or len <= 0 or len > (max_len or 1200) then
    r.PCM_Source_Destroy(src)
    return nil
  end
  r.PreventUIRefresh(1)
  local index = r.CountTracks(0)
  r.InsertTrackAtIndex(index, false)
  local tt = r.GetTrack(0, index)
  r.SetMediaTrackInfo_Value(tt, "B_SHOWINTCP", 0)
  r.SetMediaTrackInfo_Value(tt, "B_SHOWINMIXER", 0)
  local it = r.AddMediaItemToTrack(tt)
  local tk = r.AddTakeToMediaItem(it)
  r.SetMediaItemTake_Source(tk, src)
  r.SetMediaItemInfo_Value(it, "D_POSITION", 0)
  r.SetMediaItemInfo_Value(it, "D_LENGTH", len)
  return { acc = r.CreateTakeAudioAccessor(tk), tt = tt, sr = sr, nch = nch, total = floor(len * sr + 0.5) }
end
-- n frames from frame pos: { interleaved values }
function Sampler.audio_read(a, pos, n)
  local buf = r.new_array(n * a.nch)
  r.GetAudioAccessorSamples(a.acc, a.sr, a.nch, pos / a.sr, n, buf)
  return buf.table()
end
function Sampler.audio_close(audio)
  r.DestroyAudioAccessor(audio.acc)
  r.DeleteTrack(audio.tt)
  r.PreventUIRefresh(-1)
end

-- write a reversed 32-bit float WAV of a file (the blocks from the last one back, each one backwards)
function Sampler.write_reversed(path, out)
  local audio = Sampler.audio_open(path, Sampler.REVERSE_MAX_SECONDS)
  if not audio then return false end
  local file = audio.total > 0 and io.open(out, "wb")
  if not file then
    Sampler.audio_close(audio)
    return false
  end
  local nch, BS = audio.nch, Sampler.BLOCK
  local bytes = audio.total * nch * 4
  -- (every write checked: a disk that fills up must not leave half a sample behind as the reversed one)
  local written = file:write("RIFF", string.pack("<I4", 36 + bytes), "WAVE", "fmt ",
    string.pack("<I4I2I2I4I4I2I2", 16, 3, nch, floor(audio.sr), floor(audio.sr) * nch * 4, nch * 4, 32), "data", string.pack("<I4", bytes))
  local vals, fmt = {}, "<" .. string.rep("f", 4096)
  for bi = ceil(audio.total / BS) - 1, 0, -1 do
    if not written then break end
    local pos = bi * BS
    local count = min(BS, audio.total - pos)
    local samples = Sampler.audio_read(audio, pos, count)
    for fr = count, 1, -1 do
      local offset = (fr - 1) * nch
      for ch = 1, nch do
        vals[#vals + 1] = samples[offset + ch] or 0
        if #vals == 4096 then
          written = written and file:write(string.pack(fmt, table.unpack(vals)))
          vals = {}
        end
      end
    end
  end
  if written and #vals > 0 then written = file:write(string.pack("<" .. string.rep("f", #vals), table.unpack(vals))) end
  Sampler.audio_close(audio)
  local closed = file:close()
  if written and closed then return true end
  os.remove(out)
  return false
end

-- Simpler's Rev: swap between the sample and a reversed copy (start / end flip with it)
function Sampler.reverse(track, addr)
  local path = Sampler.file(track, addr)
  if not path or path == "" then return end
  local s0 = r.TrackFX_GetParamNormalized(track, addr, 13)
  local s1 = r.TrackFX_GetParamNormalized(track, addr, 14)
  -- a reversed copy goes back to its original; an original reuses (or writes) its reversed copy
  local target = Sampler.rev_of(path)
  if not target then
    for rev, orig in pairs(Sampler.rev_map()) do
      local f = orig == path and io.open(rev, "rb")
      if f then
        f:close()
        target = rev
        break
      end
    end
  end
  if not target then
    local dir = Sampler.rev_dir()
    r.RecursiveCreateDirectory(dir, 0)
    local base = Sampler.base(path):gsub("[^%w%-_ ().]", "_")
    local n = 0
    while true do
      target = dir .. "/" .. base .. " (rev)" .. (n > 0 and (" " .. n) or "") .. ".wav"
      local file = io.open(target, "rb")
      if not file then break end
      file:close()
      n = n + 1
    end
    if not Sampler.write_reversed(path, target) then
      Op.stop("Could not reverse (the sample must be no longer than " .. Sampler.REVERSE_MAX_SECONDS .. " seconds):\n" .. path)
    end
    local file = io.open(dir .. "/map.txt", "a")
    if file then
      file:write(target, "\t", path, "\n")
      file:close()
    end
    Sampler.revm = nil
  end
  Sampler.set(track, addr, target)
  r.TrackFX_SetParamNormalized(track, addr, 13, 1 - s1)
  r.TrackFX_SetParamNormalized(track, addr, 14, 1 - s0)
end

function Sampler.browse(t, addr)
  local ok, fn = r.GetUserFileNameForRead(Sampler.file(t, addr) or "", "Load sample", "wav")
  if ok then Sampler.set(t, addr, fn) end
end

-- RS5k parameters used by the sample display, found by name
function Sampler.params(d)
  if not d.sp then
    d.sp = {}
    for _, param in ipairs(d.params or {}) do
      local n = param.name:lower()
      if not d.sp.st and n:find("sample start") then d.sp.st = param.p end
      if not d.sp.en and n:find("sample end") then d.sp.en = param.p end
      if not d.sp.lp and n:find("loop start") then d.sp.lp = param.p end
      if not d.sp.xf and n:find("crossfade loop") then d.sp.xf = param.p end
      if not d.sp.decay and n:find("^decay") then d.sp.decay = param.p end
      if not d.sp.sustain and n:find("^sustain") then d.sp.sustain = param.p end
    end
  end
  return d.sp
end

ctx.Wave, ctx.Sampler = Wave, Sampler
