-- Onsets: where a sound starts. They are found once per
-- source file and kept on the take (P_EXT, saved with the project) in source time, so
-- they stay with the audio however the event is moved, slid or stretched. Each has a
-- strength, 0..1 against the file's strongest; the Onset Intensity Threshold dims and
-- hides the weaker ones.
--
-- Finding them: REAPER's peaks at 1 ms, the level's rise from just before to just after
-- each moment (in log terms), its local peaks above a floor, at least MIN_GAP apart,
-- placed on the loudest millisecond just after.
-- A long file is read a slice each frame.
local r = reaper
local events = require("events")

local floor, max, min, log = math.floor, math.max, math.min, math.log

local onsets = {}

local KEY = "P_EXT:FXAE_onsets"
local RATE = 1000                 -- peaks per second read
local SLICE = 4                   -- seconds of audio read per step
local BUDGET = 0.006              -- seconds of each frame the finding may take
local BEFORE, AFTER = 20, 4       -- ms of level compared: before the moment, and after it
local RISE = 0.9                  -- the least log-rise counted (about +8 dB)
local FLOOR = 0.003               -- quieter than this (about -50 dB) is never an onset
local MIN_GAP = 0.03              -- seconds between two onsets

local cache = {}                  -- take -> { file, list }
local jobs = {}                   -- source -> the finding in progress

local function file_of(source) return r.GetMediaSourceFileName(source) or "" end

-- the stored onsets of a take: "file\nsrc:strength:made src:strength:made ...", where made = 1
-- for an onset someone placed (kept when the onsets are found again)
local function load(take)
  local _, stored = r.GetSetMediaItemTakeInfo_String(take, KEY, "", false)
  local file, rest = stored:match("^(.-)\n(.*)$")
  if not file then return nil end
  local list = {}
  for src, strength, made in rest:gmatch("([%d%.%-e]+):([%d%.e]+):(%d)") do
    list[#list + 1] = { src = tonumber(src), strength = tonumber(strength), made = made == "1" }
  end
  table.sort(list, function(a, b) return a.src < b.src end)
  return { file = file, list = list }
end

local function store(take, file, list)
  local t = {}
  for _, o in ipairs(list) do t[#t + 1] = string.format("%.5f:%.3f:%d", o.src, o.strength, o.made and 1 or 0) end
  r.GetSetMediaItemTakeInfo_String(take, KEY, file .. "\n" .. table.concat(t, " "), true)
  cache[take] = nil
end

-- the level envelope of `source` from `t0`, `n` ms long: the loudest channel per ms
local function level(source, t0, n)
  local nch = max(1, min(8, floor(r.GetMediaSourceNumChannels(source))))
  local buf = r.new_array(n * nch * 2)
  local got = floor(r.PCM_Source_GetPeaks(source, RATE, t0, nch, n, 0, buf)) & 0xFFFFF
  local samples, env = buf.table(), {}
  local mins = got * nch
  for i = 1, got do
    local v = 0
    for ch = 1, nch do
      local k = (i - 1) * nch + ch
      v = max(v, math.abs(samples[k]), math.abs(samples[mins + k]))
    end
    env[i] = v
  end
  return env, got
end

-- the rises in a slice of level `env` (got ms from job.pos), added to job.found
local function scan(job, env, got)
  -- the level from the end of the last slice comes first, so the comparison runs across
  local all = job.tail
  local base = job.pos - #all / RATE
  for i = 1, got do all[#all + 1] = env[i] end
  for i = BEFORE + 1, #all - AFTER do
    local before, after = 0, 0
    for k = i - BEFORE, i - 1 do before = before + all[k] end
    before = before / BEFORE
    local at = i
    for k = i, i + AFTER - 1 do
      if all[k] > after then after, at = all[k], k end
    end
    local rise = after > FLOOR and log((after + 1e-4) / (before + 1e-4)) or 0
    if rise > RISE then
      local time = base + (at - 1) / RATE
      local last = job.found[#job.found]
      if last and time - last.src < MIN_GAP then
        if rise > last.rise then last.src, last.rise = time, rise end
      else
        job.found[#job.found + 1] = { src = time, rise = rise }
      end
    end
  end
  -- keep the last stretch for the next slice's comparison
  job.tail = {}
  for i = max(1, #all - BEFORE - AFTER + 1), #all do job.tail[#job.tail + 1] = all[i] end
  job.pos = job.pos + got / RATE
end

-- the finished list: strengths against the strongest, and the ones placed by hand kept
-- over any found within MIN_GAP of them
local function finish(job)
  local top = 0
  for _, o in ipairs(job.found) do top = max(top, o.rise) end
  local list = {}
  for _, o in ipairs(job.found) do list[#list + 1] = { src = o.src, strength = top > 0 and o.rise / top or 1 } end
  for _, k in ipairs(job.keep or {}) do
    for i = #list, 1, -1 do
      if math.abs(list[i].src - k.src) < MIN_GAP then table.remove(list, i) end
    end
    list[#list + 1] = k
  end
  table.sort(list, function(a, b) return a.src < b.src end)
  return list
end

-- one step of finding a source's onsets; returns the list when finished
local function step(job)
  local t_start = r.time_precise()
  while r.time_precise() - t_start < BUDGET do
    local n = floor(min(SLICE, job.len - job.pos) * RATE)
    if n < 1 then return finish(job) end
    local env, got = level(job.source, job.pos, n)
    if got == 0 then
      -- no peaks yet: build them, a little each frame
      if r.PCM_Source_BuildPeaks(job.source, 0) == 0 then return finish(job) end
      while r.PCM_Source_BuildPeaks(job.source, 1) ~= 0 do
        if r.time_precise() - t_start > BUDGET then return nil end
      end
      r.PCM_Source_BuildPeaks(job.source, 2)
      return nil
    end
    scan(job, env, got)
  end
  return nil
end

-- the onsets of an event, sorted by source time: { src, strength, made }; nil while they
-- are still being found (the finding then goes on in the background: onsets.work)
function onsets.of(ev)
  local file = file_of(ev.source)
  -- read again after any change to the project (an undo may have changed them)
  local psc = r.GetProjectStateChangeCount(0)
  local cached = cache[ev.take]
  if not cached or cached.file ~= file or cached.psc ~= psc then
    cached = load(ev.take)
    if cached and cached.file == file then
      cached.psc = psc
      cache[ev.take] = cached
    else
      cached = nil
    end
  end
  if cached then return cached.list end
  if not jobs[ev.source] then
    jobs[ev.source] = { source = ev.source, len = r.GetMediaSourceLength(ev.source), pos = 0, tail = {}, found = {},
      takes = {} }
  end
  jobs[ev.source].takes[ev.take] = file
  return nil
end

-- the source a finding reads, through a take that still has it: an item can be deleted or
-- undone away while its onsets are being found (nil: none is left, the finding stops)
local function live_source(job)
  for take, file in pairs(job.takes) do
    if r.ValidatePtr2(0, take, "MediaItem_Take*") then
      local src = r.GetMediaItemTake_Source(take)
      if src and file_of(src) == file then return src end
    end
    job.takes[take] = nil
  end
end

-- a step of every finding in progress; true while there is more to do
function onsets.work()
  for source, job in pairs(jobs) do
    job.source = live_source(job)
    if not job.source then
      jobs[source] = nil
      return true
    end
    local list = step(job)
    if list then
      for take, file in pairs(job.takes) do
        if r.ValidatePtr2(0, take, "MediaItem_Take*") then store(take, file, list) end
      end
      jobs[source] = nil
    end
    return true
  end
  return false
end

-- change an event's onsets (the editor's edits); one undo point is the caller's
function onsets.set(ev, list)
  table.sort(list, function(a, b) return a.src < b.src end)
  store(ev.take, file_of(ev.source), list)
end

-- find them again (keeping the ones placed by hand)
function onsets.redetect(ev)
  local kept = {}
  for _, o in ipairs(onsets.of(ev) or {}) do
    if o.made then kept[#kept + 1] = o end
  end
  r.GetSetMediaItemTakeInfo_String(ev.take, KEY, "", true)
  cache[ev.take] = nil
  jobs[ev.source] = nil
  onsets.of(ev)
  jobs[ev.source].keep = kept
end

-- the onsets of `ev` at or above `threshold`, as project times inside the event
function onsets.times(ev, threshold)
  local out = {}
  for _, o in ipairs(onsets.of(ev) or {}) do
    if o.strength >= threshold then
      local t = events.src_time(ev, o.src)
      if t > ev.pos and t < ev.pos + ev.len then out[#out + 1] = { t = t, o = o } end
    end
  end
  return out
end

return onsets
