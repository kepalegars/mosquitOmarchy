-- Drawing samples with the pencil: zoomed in to the samples, Draw mode (B) on, a
-- stroke sets the samples of the channel under it (Alt: of every channel) to where the pen
-- is -- for fixing a click by hand.
-- The samples are the source file's own (read from it, not REAPER's mix), and the edit is
-- REAPER's kind of edit: each stroke writes a copy of the file with the samples changed and
-- the take plays that copy, so the original file is never touched and undo goes back to it.
-- WAV files (16 / 24 / 32-bit, 32-bit float) only; for others the reason is shown.
local r = reaper

local floor, max, min, abs = math.floor, math.max, math.min, math.abs

local samples = {}

local MAX_PER_PX = 0.8        -- source samples a pixel at most for the pencil: each sample at least
                              -- 1.25 px wide (further out the Event view is as
                              -- without it)
local infos = {}              -- file -> info (or false, reason)

-- a WAV file's layout: rate, channels, bits, float, data offset and size; nil, reason.
-- The header is the file's own claim, and the pencil reads and writes by it, so it is checked: a block is
-- its channels times their bytes, float samples are 32-bit, and the data is no longer than the file.
local function parse(path)
  local file = io.open(path, "rb")
  if not file then return nil, "the file can't be read" end
  local function fail(why)
    file:close()
    return nil, why
  end
  local head = file:read(12)
  if not head or head:sub(1, 4) ~= "RIFF" or head:sub(9, 12) ~= "WAVE" then return fail("not a WAV file") end
  local info = {}
  while true do
    local ch = file:read(8)
    if not ch or #ch < 8 then break end
    local id, size = ch:sub(1, 4), string.unpack("<I4", ch, 5)
    local at = file:seek()
    if id == "fmt " then
      local fmt = file:read(min(size, 40)) or ""
      if #fmt < 16 then return fail("a damaged WAV header") end
      local tag, nch, rate, _, block, bits = string.unpack("<I2I2I4I4I2I2", fmt)
      if tag == 0xFFFE and #fmt >= 26 then tag = string.unpack("<I2", fmt, 25) end
      if not (tag == 1 or tag == 3) then return fail("a WAV format other than PCM / float") end
      info.float, info.nch, info.rate, info.block, info.bits = tag == 3, nch, rate, block, bits
      file:seek("set", at + size + size % 2)
    elseif id == "data" then
      info.data, info.size = at, min(size, max(0, file:seek("end") - at))
      break
    else
      file:seek("set", at + size + size % 2)
    end
  end
  file:close()
  if not (info.data and info.nch) then return nil, "no audio data found" end
  if not (info.bits == 16 or info.bits == 24 or info.bits == 32) then return nil, info.bits .. "-bit audio" end
  if info.nch < 1 or info.nch > 64 or info.rate < 1 or info.block ~= info.nch * (info.bits // 8)
      or (info.float and info.bits ~= 32) then
    return nil, "a damaged WAV header"
  end
  info.path, info.frames = path, info.size // info.block
  return info
end

-- the file of `ev` set up for drawing: info, or nil and why not
function samples.info(ev)
  if ev.offline then return nil, "the file is offline" end
  if r.GetMediaSourceParent(ev.source) or ev.reversed then return nil, "the take is a section or reversed" end
  local path = r.GetMediaSourceFileName(ev.source)
  local cached = infos[path]
  if cached == nil then
    local info, why = parse(path)
    cached = info or { why = why }
    infos[path] = cached
  end
  if cached.why then return nil, cached.why end
  return cached
end

-- source samples a pixel at the zoom now, for `ev`
function samples.per_px(ev, info, view)
  local t0 = view.x_time(view.x0)
  local t1 = view.x_time(view.x0 + 1)
  return abs(require("events").time_src(ev, t1) - require("events").time_src(ev, t0)) * info.rate
end
function samples.drawable(ev, info, view) return samples.per_px(ev, info, view) <= MAX_PER_PX end

local function decode(info, bytes, k)
  local o = (k - 1) * (info.bits // 8) + 1
  if info.float then return string.unpack("<f", bytes, o) end
  if info.bits == 16 then return string.unpack("<i2", bytes, o) / 32768 end
  if info.bits == 24 then return string.unpack("<i3", bytes, o) / 8388608 end
  return string.unpack("<i4", bytes, o) / 2147483648
end
local function encode(info, v)
  v = max(-1, min(1, v))
  if info.float then return string.pack("<f", v) end
  if info.bits == 16 then return string.pack("<i2", max(-32768, min(32767, floor(v * 32767 + 0.5)))) end
  if info.bits == 24 then return string.pack("<i3", max(-8388608, min(8388607, floor(v * 8388607 + 0.5)))) end
  return string.pack("<i4", max(-2147483648, min(2147483647, floor(v * 2147483647 + 0.5))))
end

-- frames i0..i1 (0-based) of the file, per channel: { [ch] = { values } }
function samples.read(info, i0, i1)
  i0, i1 = max(0, i0), min(info.frames - 1, i1)
  local out = {}
  for c = 1, info.nch do out[c] = {} end
  if i1 < i0 then return out, i0 end
  local file = io.open(info.path, "rb")
  if not file then return out, i0 end
  file:seek("set", info.data + i0 * info.block)
  local bytes = file:read((i1 - i0 + 1) * info.block) or ""
  file:close()
  local n = floor(#bytes / info.block)
  for i = 1, n do
    for c = 1, info.nch do out[c][i] = decode(info, bytes, (i - 1) * info.nch + c) end
  end
  return out, i0
end

-- a copy of the file with `edits` ({ [ch] = { [frame] = value } }) written into it, beside
-- the project's media; its path, or nil and why
function samples.write_copy(info, edits)
  local file = io.open(info.path, "rb")
  if not file then return nil, "the file can't be read" end
  local all = file:read("a")
  file:close()
  local parts, last = {}, 0
  -- the edits in file order
  local list = {}
  for ch, edit in pairs(edits) do
    for frame, v in pairs(edit) do
      if frame >= 0 and frame < info.frames then
        list[#list + 1] = { at = info.data + frame * info.block + (ch - 1) * (info.bits // 8), v = v }
      end
    end
  end
  table.sort(list, function(a, b) return a.at < b.at end)
  local per = info.bits // 8
  for _, e in ipairs(list) do
    parts[#parts + 1] = all:sub(last + 1, e.at)
    parts[#parts + 1] = encode(info, e.v)
    last = e.at + per
  end
  parts[#parts + 1] = all:sub(last + 1)
  -- the project's media folder (else the file's own), a name that isn't taken
  local dir = r.GetProjectPath("")
  if dir == "" then dir = info.path:match("^(.*)[/\\]") or "." end
  local base = info.path:match("([^/\\]+)%.[Ww][Aa][Vv]$") or "audio"
  base = base:gsub("%-drawn%d+$", "")
  local path
  for k = 1, 9999 do
    local name = string.format("%s/%s-drawn%d.wav", dir, base, k)
    if not r.file_exists(name) then
      path = name
      break
    end
  end
  if not path then return nil, "too many drawn copies of " .. base .. " in " .. dir end
  local file = io.open(path, "wb")
  if not file then return nil, "can't write " .. path end
  -- (a copy that did not go to disk whole is not one to play: a full disk)
  local written = file:write(table.concat(parts))
  local closed = file:close()
  if not (written and closed) then
    os.remove(path)
    return nil, "can't write " .. path .. " (is the disk full?)"
  end
  return path
end

return samples
