-- The audio being edited and every change made to it. This is the only module that
-- writes to REAPER.
--
-- An "event" is one REAPER item with an audio take; the editor
-- shows the audio items of one track. The selection is REAPER's item selection -- the
-- editor keeps no second copy of it.
--
-- Undo: an edit made in one step (a key, a menu command) is one undo point (`edit`).
-- A drag writes to REAPER as it goes, so the arrange view follows, and makes its one
-- undo point when the button is let go (`commit`); undoing it returns to before the drag.
local r = reaper
local floor = math.floor

local events = {}

local UNDO_ITEMS = 4                    -- Undo_EndBlock2 flag: item state
local MIN_LEN = 0.001                   -- the shortest an event can be made, in seconds

-- the track being edited: the first selected audio item's, else the one before
local track
function events.track()
  for i = 0, r.CountSelectedMediaItems(0) - 1 do
    local item = r.GetSelectedMediaItem(0, i)
    local take = r.GetActiveTake(item)
    if take and not r.TakeIsMIDI(take) then
      track = r.GetMediaItem_Track(item)
      return track
    end
  end
  if track and not r.ValidatePtr2(0, track, "MediaTrack*") then track = nil end
  return track
end

local function read(item)
  local take = r.GetActiveTake(item)
  if not take or r.TakeIsMIDI(take) then return nil end
  local get = function(k) return r.GetMediaItemInfo_Value(item, k) end
  local tget = function(k) return r.GetMediaItemTakeInfo_Value(take, k) end
  local source = r.GetMediaItemTake_Source(take)
  local _, name = r.GetSetMediaItemTakeInfo_String(take, "P_NAME", "", false)
  local _, _, _, reversed = r.PCM_Source_GetSectionInfo(source)
  return {
    item = item, take = take, source = source, name = name,
    pos = get("D_POSITION"), len = get("D_LENGTH"), snap = get("D_SNAPOFFSET"),
    offs = tget("D_STARTOFFS"), rate = tget("D_PLAYRATE"), pitch = tget("D_PITCH"),
    preserve_pitch = tget("B_PPITCH") == 1, pitch_mode = floor(tget("I_PITCHMODE")),
    -- the take's volume is negative when its polarity is inverted
    vol = math.abs(tget("D_VOL")), invert = tget("D_VOL") < 0, pan = tget("D_PAN"), chan_mode = floor(tget("I_CHANMODE")),
    -- an automatic crossfade's length overrides the fade's own while there is one
    fade_in = get("D_FADEINLEN_AUTO") > 0 and get("D_FADEINLEN_AUTO") or get("D_FADEINLEN"),
    fade_out = get("D_FADEOUTLEN_AUTO") > 0 and get("D_FADEOUTLEN_AUTO") or get("D_FADEOUTLEN"),
    fade_in_shape = floor(get("C_FADEINSHAPE")), fade_out_shape = floor(get("C_FADEOUTSHAPE")),
    fade_in_dir = get("D_FADEINDIR"), fade_out_dir = get("D_FADEOUTDIR"),
    -- REAPER 7's low-pass fades: the filter opens as the volume fades in, closes as it fades out
    fade_in_lpf = floor(get("I_FADELPF")) & 1 ~= 0, fade_out_lpf = floor(get("I_FADELPF")) & 2 ~= 0,
    color = floor(get("I_CUSTOMCOLOR")), track_color = floor(r.GetMediaTrackInfo_Value(r.GetMediaItem_Track(item), "I_CUSTOMCOLOR")),
    mute = get("B_MUTE") == 1, lock = get("C_LOCK") & 1 == 1, loop = get("B_LOOPSRC") == 1, reversed = reversed,
    sel = r.IsMediaItemSelected(item),
    offline = r.GetMediaSourceSampleRate(source) == 0,
    markers = events.read_markers(take),
  }
end

---------------------------------------------------------------------------
-- Time in the source. Checked in REAPER 7.80 with clicks at known source times:
-- a stretch marker pins a source time (src) to a take time (pos, before the playback
-- rate); between markers the source maps linearly, beyond the outer ones 1:1; item
-- time is take time / rate. Without markers source = take time + the start offset.
-- (With markers the start offset plays no part.)
---------------------------------------------------------------------------

function events.read_markers(take)
  local list = {}
  for i = 0, r.GetTakeNumStretchMarkers(take) - 1 do
    local _, pos, src = r.GetTakeStretchMarker(take, i)
    list[#list + 1] = { pos = pos, src = src }
  end
  return list
end

-- take time <-> source time, through the markers
local function through(markers, v, from, to, offs)
  local n = #markers
  if n == 0 then return from == "pos" and v + offs or v - offs end
  if v <= markers[1][from] or n == 1 then return markers[1][to] + (v - markers[1][from]) end
  for i = 1, n - 1 do
    local a, b = markers[i], markers[i + 1]
    if v <= b[from] then return a[to] + (v - a[from]) * (b[to] - a[to]) / (b[from] - a[from]) end
  end
  return markers[n][to] + (v - markers[n][from])
end

-- the project time a moment of the event's source plays at, and back
function events.src_time(ev, src) return ev.pos + through(ev.markers, src, "src", "pos", ev.offs) / ev.rate end
function events.time_src(ev, t) return through(ev.markers, (t - ev.pos) * ev.rate, "pos", "src", ev.offs) end

-- Stretch markers (beat markers), in take time. Each change re-reads them,
-- REAPER keeps them in order.
function events.add_marker(ev, take_pos, src)
  r.SetTakeStretchMarker(ev.take, -1, take_pos, src)
  ev.markers = events.read_markers(ev.take)
end
function events.set_marker(ev, i, take_pos, src)
  r.SetTakeStretchMarker(ev.take, i - 1, take_pos, src)
  ev.markers = events.read_markers(ev.take)
end
function events.delete_marker(ev, i)
  r.DeleteTakeStretchMarkers(ev.take, i - 1)
  ev.markers = events.read_markers(ev.take)
end

-- the audio events on `tr`, in time order
function events.list(tr)
  local list = {}
  if not tr then return list end
  for i = 0, r.CountTrackMediaItems(tr) - 1 do
    local ev = read(r.GetTrackMediaItem(tr, i))
    if ev then list[#list + 1] = ev end
  end
  table.sort(list, function(a, b) return a.pos < b.pos end)
  return list
end

---------------------------------------------------------------------------
-- Undo
---------------------------------------------------------------------------

-- an error in fn still closes the block and the refresh lock (left open, REAPER stops redrawing
-- and folds the next undo point into this one), then goes on to main's handler
-- (REAPER 7.83's undo blocks don't see a fade's shape or curvature change -- its length, yes: a
-- block that set one makes its point outright)
local curve_set = false
local function curve_point(desc)
  if curve_set then
    r.Undo_OnStateChange2(0, desc)
    curve_set = false
  end
end

function events.edit(desc, fn, flags)
  r.Undo_BeginBlock2(0)
  r.PreventUIRefresh(1)
  local ok, err = xpcall(fn, debug.traceback)
  r.PreventUIRefresh(-1)
  r.UpdateArrange()
  curve_point(desc)
  r.Undo_EndBlock2(0, desc, flags or UNDO_ITEMS)
  if not ok then error(err, 0) end
end

function events.commit(desc)
  events.update_arrange(true)
  r.Undo_BeginBlock2(0)
  curve_point(desc)
  r.Undo_EndBlock2(0, desc, UNDO_ITEMS)
end

-- REAPER reads what it plays ahead of time (its media buffer, 1.2 s by default): a new pitch, rate or algorithm on
-- an event that is playing is heard only once that has played out. Playing on from where it is now -- a seek to
-- the play position -- has it heard at once (the edit cursor stays where it was). Only when one of `list` plays
-- now or within the next two seconds; `every`: not again sooner than that (while a value is dragged)
local played_at = 0
function events.play_changes(list, every)
  if r.GetPlayState() & 1 == 0 then return false end
  local now = r.time_precise()
  if every and now - played_at < every then return false end
  local pos = r.GetPlayPosition2()
  local near = false
  for _, ev in ipairs(list) do
    if ev.pos and ev.len and ev.pos < pos + 2 and ev.pos + ev.len > pos then near = true break end
  end
  if not near then return false end
  played_at = now
  local cursor = r.GetCursorPosition()
  r.SetEditCurPos(pos, false, true)
  r.SetEditCurPos(cursor, false, false)
  return true
end

-- REAPER's arrange view shown again after a change. While something is dragged, at most every ARRANGE_EVERY:
-- each time it is all of the arrange view that is painted again (in a big project, many milliseconds), and the
-- editor's own frames came no faster than that. What is left waiting is shown on a later tick
-- (events.arrange_due, main.lua) and with the release (events.commit). (MXS_AE_ARRANGE_EVERY: tests)
local ARRANGE_EVERY = tonumber(os.getenv("MXS_AE_ARRANGE_EVERY") or "") or 1 / 30
local arranged_at = 0
events.arrange_due = false
function events.update_arrange(force)
  local now = r.time_precise()
  if not force and now - arranged_at < ARRANGE_EVERY then
    events.arrange_due = true
    return
  end
  arranged_at, events.arrange_due = now, false
  r.UpdateArrange()
end

---------------------------------------------------------------------------
-- Changes to one event (REAPER and the event's table, together)
---------------------------------------------------------------------------

local function set(ev, key, field, value)
  r.SetMediaItemInfo_Value(ev.item, key, value)
  ev[field] = value
end
local function tset(ev, key, field, value)
  r.SetMediaItemTakeInfo_Value(ev.take, key, value)
  ev[field] = value
end

function events.move(ev, pos) set(ev, "D_POSITION", "pos", math.max(0, pos)) end

-- the right edge to `t` (the audio stays where it is)
function events.set_end(ev, t)
  set(ev, "D_LENGTH", "len", math.max(MIN_LEN, t - ev.pos))
  set(ev, "D_FADEOUTLEN", "fade_out", math.min(ev.fade_out, ev.len))
end

-- the left edge to `t` (the audio stays where it is: the take's start moves with the edge)
function events.set_start(ev, t)
  t = math.max(0, math.min(t, ev.pos + ev.len - MIN_LEN))
  local shift = t - ev.pos
  tset(ev, "D_STARTOFFS", "offs", ev.offs + shift * ev.rate)
  set(ev, "D_LENGTH", "len", ev.len - shift)
  set(ev, "D_POSITION", "pos", t)
  set(ev, "D_FADEINLEN", "fade_in", math.min(ev.fade_in, ev.len))
end

-- stretched to pos..pos+len from how it was (`from`: pos, len, rate): the playback rate
-- changes so the same audio fills the new length (beat markers and the take's envelopes are
-- in take time, so they stretch with it)
function events.stretch(ev, pos, len, from)
  len = math.max(MIN_LEN, len)
  local rate = math.max(0.01, math.min(100, from.rate * from.len / len))
  len = from.rate * from.len / rate
  tset(ev, "D_PLAYRATE", "rate", rate)
  set(ev, "D_POSITION", "pos", math.max(0, pos))
  set(ev, "D_LENGTH", "len", len)
end

-- the audio inside the event, slid: `offs` is the take's start offset in source seconds
function events.slide(ev, offs) tset(ev, "D_STARTOFFS", "offs", offs) end

function events.set_gain(ev, vol)
  ev.vol = math.max(0, vol)
  r.SetMediaItemTakeInfo_Value(ev.take, "D_VOL", ev.invert and -ev.vol or ev.vol)
end

function events.set_invert(ev, on)
  ev.invert = on
  r.SetMediaItemTakeInfo_Value(ev.take, "D_VOL", on and -ev.vol or ev.vol)
end

-- (a fade set by hand replaces an automatic crossfade's length)
function events.set_fade_in(ev, len)
  r.SetMediaItemInfo_Value(ev.item, "D_FADEINLEN_AUTO", 0)
  set(ev, "D_FADEINLEN", "fade_in", math.max(0, math.min(len, ev.len - ev.fade_out)))
end
function events.set_fade_out(ev, len)
  r.SetMediaItemInfo_Value(ev.item, "D_FADEOUTLEN_AUTO", 0)
  set(ev, "D_FADEOUTLEN", "fade_out", math.max(0, math.min(len, ev.len - ev.fade_in)))
end

function events.set_pan(ev, pan) tset(ev, "D_PAN", "pan", math.max(-1, math.min(1, pan))) end
function events.set_pitch(ev, st) tset(ev, "D_PITCH", "pitch", st) end
-- Keep the same source span when changing playback speed in the inspector.
-- Otherwise a faster take runs out of audio while the item keeps its old length.
function events.set_rate(ev, rate)
  local source_len = ev.len * ev.rate
  rate = math.max(0.01, math.min(100, source_len / MIN_LEN, rate))
  tset(ev, "D_PLAYRATE", "rate", rate)
  events.set_end(ev, ev.pos + source_len / rate)
  if ev.fade_in > ev.len then set(ev, "D_FADEINLEN", "fade_in", ev.len) end
end
function events.set_preserve_pitch(ev, on)
  tset(ev, "B_PPITCH", "preserve_pitch", on and 1 or 0)
  ev.preserve_pitch = on
end
function events.set_pitch_mode(ev, mode) tset(ev, "I_PITCHMODE", "pitch_mode", mode) end
function events.set_chan_mode(ev, mode) tset(ev, "I_CHANMODE", "chan_mode", mode) end
function events.set_snap(ev, t) set(ev, "D_SNAPOFFSET", "snap", math.max(0, math.min(t, ev.len))) end
local function curve(ev, key, field, value)
  set(ev, key, field, value)
  curve_set = true
end
function events.set_fade_shape(ev, which, shape)
  if which == "in" then
    curve(ev, "C_FADEINSHAPE", "fade_in_shape", shape)
  else
    curve(ev, "C_FADEOUTSHAPE", "fade_out_shape", shape)
  end
end
-- a fades.PRESETS entry: its shape and curvature, as REAPER's fade-shape actions set them
-- (a fade-out takes the opposite curvature)
function events.set_fade_preset(ev, which, preset)
  if which == "in" then
    curve(ev, "C_FADEINSHAPE", "fade_in_shape", preset.shape)
    curve(ev, "D_FADEINDIR", "fade_in_dir", preset.dir)
  else
    curve(ev, "C_FADEOUTSHAPE", "fade_out_shape", preset.shape)
    curve(ev, "D_FADEOUTDIR", "fade_out_dir", -preset.dir)
  end
end
function events.set_fade_lpf(ev, which, on)
  local bit = which == "in" and 1 or 2
  local v = floor(r.GetMediaItemInfo_Value(ev.item, "I_FADELPF"))
  v = on and (v | bit) or (v & ~bit)
  r.SetMediaItemInfo_Value(ev.item, "I_FADELPF", v)
  ev["fade_" .. which .. "_lpf"] = on
end
function events.set_fade_dir(ev, which, dir)
  dir = math.max(-1, math.min(1, dir))
  if which == "in" then
    curve(ev, "D_FADEINDIR", "fade_in_dir", dir)
  else
    curve(ev, "D_FADEOUTDIR", "fade_out_dir", dir)
  end
end

-- REAPER's "Auto-crossfade media items when editing" (40041), for edits made here: while it
-- is on, events that overlap get the automatic crossfade REAPER gives them in the arrange
-- view (its *_AUTO lengths; measured with "Crossfade any overlapping items")
local AUTO_CROSSFADE = 40041
function events.auto_crossfade(list)
  if r.GetToggleCommandState(AUTO_CROSSFADE) ~= 1 or #list == 0 then return end
  r.SetMediaItemInfo_Value(list[1].item, "D_FADEINLEN_AUTO", 0)
  for i, a in ipairs(list) do
    local b = list[i + 1]
    local overlap = b and math.max(0, math.min(a.pos + a.len, b.pos + b.len) - b.pos) or 0
    r.SetMediaItemInfo_Value(a.item, "D_FADEOUTLEN_AUTO", overlap)
    if b then r.SetMediaItemInfo_Value(b.item, "D_FADEINLEN_AUTO", overlap) end
  end
end
-- `color`: a native color, or 0 for none (the track's)
function events.set_color(ev, color) set(ev, "I_CUSTOMCOLOR", "color", color ~= 0 and (color | 0x1000000) or 0) end
function events.set_name(ev, name)
  r.GetSetMediaItemTakeInfo_String(ev.take, "P_NAME", name, true)
  ev.name = name
end
local function flag(ev, key, field, on)
  r.SetMediaItemInfo_Value(ev.item, key, on and 1 or 0)
  ev[field] = on
end
function events.set_lock(ev, on) flag(ev, "C_LOCK", "lock", on) end
function events.set_loop(ev, on) flag(ev, "B_LOOPSRC", "loop", on) end

function events.set_mute(ev, on)
  r.SetMediaItemInfo_Value(ev.item, "B_MUTE", on and 1 or 0)
  ev.mute = on
end

-- semitones on the take (Up / Down)
function events.transpose(ev, st) tset(ev, "D_PITCH", "pitch", ev.pitch + st) end

---------------------------------------------------------------------------
-- Selection (REAPER's)
---------------------------------------------------------------------------

function events.select(ev, on)
  r.SetMediaItemSelected(ev.item, on)
  ev.sel = on
end

-- select exactly the events in the set `chosen` ({ [ev] = true }) among `list`
function events.select_only(list, chosen)
  r.PreventUIRefresh(1)
  for _, ev in ipairs(list) do events.select(ev, chosen[ev] == true) end
  r.PreventUIRefresh(-1)
  r.UpdateArrange()
end

-- the crossfade `ev`'s fade (`which`: "in" / "out") is part of: the earlier and the later
-- event, or nil
function events.crossfade_with(list, ev, which)
  for i = 1, #list - 1 do
    local a, b = list[i], list[i + 1]
    if b.pos < a.pos + a.len and ((which == "in" and b.item == ev.item) or (which == "out" and a.item == ev.item)) then
      return a, b
    end
  end
end

-- REAPER's crossfade editor on a and b. It edits the selected crossfade, and shows nothing
-- for a fade with no crossfade; 41827 toggles it, so when it is open already it follows the
-- selection and is only brought to the front.
function events.reaper_crossfade_editor(a, b)
  r.PreventUIRefresh(1)
  r.SelectAllMediaItems(0, false)
  r.SetMediaItemSelected(a.item, true)
  r.SetMediaItemSelected(b.item, true)
  r.PreventUIRefresh(-1)
  r.UpdateArrange()
  if r.GetToggleCommandState(41827) ~= 1 then
    r.Main_OnCommand(41827, 0)
    return
  end
  local h = r.APIExists("JS_Window_Find") and r.JS_Window_Find("Crossfade Editor", false)
  if h then r.JS_Window_SetForeground(h) end
end

function events.selected(list)
  local out = {}
  for _, ev in ipairs(list) do
    if ev.sel then out[#out + 1] = ev end
  end
  return out
end

---------------------------------------------------------------------------
-- Several events at once
---------------------------------------------------------------------------

-- split `item` at time `t` if `t` falls inside it; returns the right-hand part
-- a copy of `item` on its track (new GUIDs: REAPER makes them for chunks without)
function events.copy_item(item)
  local _, chunk = r.GetItemStateChunk(item, "", false)
  chunk = chunk:gsub("\n%s*IGUID {[^}]*}", ""):gsub("\n%s*GUID {[^}]*}", "")
  local new = r.AddMediaItemToTrack(r.GetMediaItem_Track(item))
  r.SetItemStateChunk(new, chunk, false)
  return new
end

function events.split_item(item, t)
  local pos = r.GetMediaItemInfo_Value(item, "D_POSITION")
  local len = r.GetMediaItemInfo_Value(item, "D_LENGTH")
  if t > pos + MIN_LEN and t < pos + len - MIN_LEN then return r.SplitMediaItem(item, t) end
end

function events.delete(list)
  for _, ev in ipairs(list) do r.DeleteTrackMediaItem(r.GetMediaItem_Track(ev.item), ev.item) end
end

return events
