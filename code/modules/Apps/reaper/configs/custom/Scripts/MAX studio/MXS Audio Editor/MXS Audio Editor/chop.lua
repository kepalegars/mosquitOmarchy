-- Chopping, for breaks,
-- made of REAPER's own items so it plays and renders without the editor:
--   Repeats      the event restarts N times (or every rate) across its length; the curve
--                bunches them toward the start (-) or the end (+); gain and pitch ramp to an
--                end value. The settings ride on the items (P_EXT), so Repeats again on them
--                redoes the group from the original event.
--   Stutter      the grid step at the edit cursor, repeated
--   Shuffle      the selected slices keep their places, their audio is dealt out anew
--   Chance       each selected event is muted with a probability (REAPER has no per-item
--                chance: this rolls once; undo or roll again)
--   Randomize    pitch (whole semitones), gain, and reversal, within ranges
--   Spread       pitch or gain ramped from the first selected slice to the last
--   Quantize     the selected slices' starts to the grid
-- Each is one undo point. Settings asked last are offered again.
local r = reaper
local prefs = require("prefs")
local ui = require("ui")
local view = require("timeline")
local events = require("events")

local floor, max, min, abs = math.floor, math.max, math.min, math.abs

local chop = {}

local KEY = "P_EXT:FXAE_repeats"

local function sorted(list)
  local t = {}
  for _, ev in ipairs(list) do t[#t + 1] = ev end
  table.sort(t, function(a, b) return a.pos < b.pos end)
  return t
end


-- the settings asked last (prefs, as text), and a dialog for them; nil when canceled
local function ask(title, id, fields, defaults)
  local saved = r.GetExtState(prefs.SECTION, "chop_" .. id)
  local vals = {}
  for v in (saved ~= "" and saved or defaults):gmatch("[^,]+") do vals[#vals + 1] = v end
  local ok, s = ui.modal_inputs(title, #fields, table.concat(fields, ",") .. ",extrawidth=60", table.concat(vals, ","))
  if not ok then return nil end
  r.SetExtState(prefs.SECTION, "chop_" .. id, s, true)
  local out = {}
  for v in (s .. ","):gmatch("([^,]*),") do out[#out + 1] = v end
  return out
end

---------------------------------------------------------------------------
-- Repeats
---------------------------------------------------------------------------

-- the start times of n repeats over 0..len, bunched by `curve` (-1..1)
local function repeat_starts(n, len, curve)
  local e = 4 ^ (-curve)
  local t = {}
  for k = 0, n - 1 do t[#t + 1] = len * (k / n) ^ e end
  return t
end

-- the original of a repeat group, as its first item stored it: pos, len, the group's id
local function group_of(ev)
  local _, s = r.GetSetMediaItemInfo_String(ev.item, KEY, "", false)
  if s == "" then return nil end
  local id, pos, len = s:match("^(%S+) ([%d%.%-e]+) ([%d%.%-e]+)")
  return id and { id = id, pos = tonumber(pos), len = tonumber(len) }
end

-- one event into its repeats; `opt`: n (count; 0: by rate), rate (quarter notes), curve,
-- gain_end (dB), pitch_end (semitones)
local function make_repeats(ev, opt)
  local len = ev.len
  local n = opt.n
  if not n or n < 1 then
    local q0, q1 = r.TimeMap2_timeToQN(0, ev.pos), r.TimeMap2_timeToQN(0, ev.pos + len)
    n = max(1, floor((q1 - q0) / opt.rate + 1e-6))
  end
  n = min(n, 128)
  local starts = repeat_starts(n, len, opt.curve)
  local id = string.format("%08x", math.random(0, 0x7fffffff))
  local tag = string.format("%s %.10f %.10f %d %.4f %.4f %.4f", id, ev.pos, len, n, opt.curve, opt.gain_end, opt.pitch_end)
  local base_vol = r.GetMediaItemTakeInfo_Value(ev.take, "D_VOL")
  local base_pitch = r.GetMediaItemTakeInfo_Value(ev.take, "D_PITCH")
  for k = n, 1, -1 do
    local item = k == 1 and ev.item or events.copy_item(ev.item)
    local take = r.GetActiveTake(item)
    local t0 = starts[k]
    local t1 = k < n and starts[k + 1] or len
    local ratio = n > 1 and (k - 1) / (n - 1) or 0
    r.SetMediaItemInfo_Value(item, "D_POSITION", ev.pos + t0)
    r.SetMediaItemInfo_Value(item, "D_LENGTH", max(0.001, t1 - t0))
    -- every repeat starts the audio over
    r.SetMediaItemTakeInfo_Value(take, "D_STARTOFFS", ev.offs)
    r.SetMediaItemTakeInfo_Value(take, "D_VOL", base_vol * 10 ^ (opt.gain_end * ratio / 20))
    r.SetMediaItemTakeInfo_Value(take, "D_PITCH", base_pitch + opt.pitch_end * ratio)
    r.SetMediaItemInfo_Value(item, "D_FADEINLEN", 0)
    r.SetMediaItemInfo_Value(item, "D_FADEOUTLEN", 0)
    r.GetSetMediaItemInfo_String(item, KEY, tag, true)
  end
end

-- Repeats on the selected events (a repeat group: redone from its original)
function chop.repeats(list)
  local sel = sorted(events.selected(list))
  if #sel == 0 then return end
  local answers = ask("Repeats", "repeats", { "Count (0: by rate)", "Rate (1/4, 1/8, 1/16 ...)", "Curve (-1 start .. 1 end)",
    "Gain at the end (dB)", "Pitch at the end (semitones)" }, "4,1/16,0,0,0")
  if not answers then return end
  local den = tonumber((answers[2] or ""):match("1/(%d+)")) or 16
  local opt = { n = floor(tonumber(answers[1]) or 0), rate = 4 / den, curve = max(-1, min(1, tonumber(answers[3]) or 0)),
    gain_end = tonumber(answers[4]) or 0, pitch_end = tonumber(answers[5]) or 0 }
  events.edit("Repeats", function()
    -- a group already made: back to its first item at the original length, the others gone
    -- (with several of a group's items selected, the first one deletes the others: skip those)
    local done, gone = {}, {}
    for _, ev in ipairs(sel) do
      local group = not gone[ev.item] and group_of(ev)
      if group and not done[group.id] then
        done[group.id] = true
        local first
        for _, entry in ipairs(sorted(list)) do
          local og = not gone[entry.item] and group_of(entry)
          if og and og.id == group.id then
            if not first then
              first = entry
            else
              r.DeleteTrackMediaItem(r.GetMediaItem_Track(entry.item), entry.item)
              gone[entry.item] = true
            end
          end
        end
        r.SetMediaItemInfo_Value(first.item, "D_POSITION", group.pos)
        r.SetMediaItemInfo_Value(first.item, "D_LENGTH", group.len)
        first.pos, first.len = group.pos, group.len
        make_repeats(first, opt)
      elseif group == nil then
        make_repeats(ev, opt)
      end
    end
  end)
end

-- Stutter: the grid step at the edit cursor, `n` times from there
function chop.stutter(list)
  local cursor = r.GetCursorPosition()
  local ev
  for _, e in ipairs(list) do
    if cursor >= e.pos and cursor < e.pos + e.len then ev = e end
  end
  if not ev then return end
  local answers = ask("Stutter at the edit cursor", "stutter", { "Times", "Step (1/8, 1/16, 1/32 ...)", "Gain at the end (dB)", "Pitch at the end (semitones)" }, "4,1/16,0,0")
  if not answers then return end
  local den = tonumber((answers[2] or ""):match("1/(%d+)")) or 16
  local n = max(1, min(64, floor(tonumber(answers[1]) or 4)))
  local step = 4 / den
  local qn = r.TimeMap2_timeToQN(0, cursor)
  local t1 = math.min(ev.pos + ev.len, r.TimeMap2_QNToTime(0, qn + step * n))
  events.edit("Stutter", function()
    events.split_item(ev.item, t1)
    local mid = events.split_item(ev.item, cursor) or ev.item
    local e = events.list(events.track())
    for _, x in ipairs(e) do
      if x.item == mid then
        make_repeats(x, { n = n, curve = 0, gain_end = tonumber(answers[3]) or 0, pitch_end = tonumber(answers[4]) or 0 })
      end
    end
  end)
end

---------------------------------------------------------------------------
-- Slices
---------------------------------------------------------------------------

-- Shuffle: each slot gets another slice's audio (its source, start, rate, pitch, gain, reversal)
function chop.shuffle(list)
  local sel = sorted(events.selected(list))
  if #sel < 2 then return end
  local content = {}
  for _, ev in ipairs(sel) do
    content[#content + 1] = { file = r.GetMediaSourceFileName(ev.source), offs = ev.offs, rate = ev.rate,
      pitch = ev.pitch, vol = r.GetMediaItemTakeInfo_Value(ev.take, "D_VOL") }
  end
  -- a derangement where it can be: no slice keeps its own audio
  local order = {}
  for i = 1, #content do order[i] = i end
  for _ = 1, 20 do
    for i = #order, 2, -1 do
      local j = math.random(1, i)
      order[i], order[j] = order[j], order[i]
    end
    local fixed = false
    for i = 1, #order do
      if order[i] == i then fixed = true end
    end
    if not fixed then break end
  end
  events.edit("Shuffle slices", function()
    for i, ev in ipairs(sel) do
      local piece = content[order[i]]
      if piece.file ~= r.GetMediaSourceFileName(ev.source) then
        r.SetMediaItemTake_Source(ev.take, r.PCM_Source_CreateFromFile(piece.file))
      end
      r.SetMediaItemTakeInfo_Value(ev.take, "D_STARTOFFS", piece.offs)
      r.SetMediaItemTakeInfo_Value(ev.take, "D_PLAYRATE", piece.rate)
      r.SetMediaItemTakeInfo_Value(ev.take, "D_PITCH", piece.pitch)
      r.SetMediaItemTakeInfo_Value(ev.take, "D_VOL", piece.vol)
    end
  end)
end

-- Chance: each selected event plays with probability p (the others muted)
function chop.chance(list)
  local sel = events.selected(list)
  if #sel == 0 then return end
  local a = ask("Chance", "chance", { "Chance to play (%)" }, "70")
  if not a then return end
  local p = max(0, min(100, tonumber(a[1]) or 70)) / 100
  events.edit("Chance", function()
    for _, ev in ipairs(sel) do events.set_mute(ev, math.random() >= p) end
  end)
end

-- Randomize: pitch within +-st (whole semitones), gain within +-dB, reversal with a chance
function chop.randomize(list)
  local sel = events.selected(list)
  if #sel == 0 then return end
  local answers = ask("Randomize slices", "random", { "Pitch +- (semitones)", "Gain +- (dB)", "Reverse chance (%)" }, "0,0,0")
  if not answers then return end
  local st, db, rev = abs(tonumber(answers[1]) or 0), abs(tonumber(answers[2]) or 0), max(0, min(100, tonumber(answers[3]) or 0)) / 100
  events.edit("Randomize slices", function()
    local flip = {}
    for _, ev in ipairs(sel) do
      if st > 0 then events.set_pitch(ev, ev.pitch + math.random(-floor(st), floor(st))) end
      if db > 0 then events.set_gain(ev, ev.vol * 10 ^ ((math.random() * 2 - 1) * db / 20)) end
      if rev > 0 and math.random() < rev then flip[ev] = true end
    end
    -- (REAPER's take reverse works on the selection: the chosen ones alone, then back)
    if next(flip) then
      events.select_only(list, flip)
      r.Main_OnCommand(41051, 0)
      local back = {}
      for _, ev in ipairs(sel) do back[ev] = true end
      events.select_only(list, back)
    end
  end)
end

-- Spread: pitch or gain from a value on the first selected slice to one on the last
function chop.spread(list)
  local sel = sorted(events.selected(list))
  if #sel < 2 then return end
  local answers = ask("Spread across the slices", "spread", { "Pitch: first (st)", "Pitch: last (st)", "Gain: first (dB)", "Gain: last (dB)" }, "0,0,0,0")
  if not answers then return end
  local p0, p1, g0, g1 = tonumber(answers[1]) or 0, tonumber(answers[2]) or 0, tonumber(answers[3]) or 0, tonumber(answers[4]) or 0
  events.edit("Spread across slices", function()
    for i, ev in ipairs(sel) do
      local u = (i - 1) / (#sel - 1)
      if p0 ~= 0 or p1 ~= 0 then events.set_pitch(ev, p0 + (p1 - p0) * u) end
      if g0 ~= 0 or g1 ~= 0 then events.set_gain(ev, 10 ^ ((g0 + (g1 - g0) * u) / 20)) end
    end
  end)
end

-- Quantize: the selected slices' starts to the grid
function chop.quantize(list)
  local sel = events.selected(list)
  if #sel == 0 then return end
  events.edit("Quantize slices", function()
    for _, ev in ipairs(sel) do events.move(ev, view.snap(ev.pos, false)) end
  end)
end

-- the Chop submenu (ui.menu entries)
function chop.menu(list)
  return {
    { ">Chop" },
    { "Repeats…", function() chop.repeats(list) end },
    { "Stutter at the edit cursor…", function() chop.stutter(list) end },
    { "" },
    { "Shuffle slices", function() chop.shuffle(list) end },
    { "Chance (mute some)…", function() chop.chance(list) end },
    { "Randomize pitch / gain / reverse…", function() chop.randomize(list) end },
    { "Spread pitch / gain…", function() chop.spread(list) end },
    { "<Quantize slice starts", function() chop.quantize(list) end },
  }
end

return chop
