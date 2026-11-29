-- @license MIT
-- The Drum Rack view for MPL's "RS5k manager". Part of MXS Chain.

local ctx = ...
local r, U, TITLE, HAS_JS, floor, max = ctx.r, ctx.U, ctx.TITLE, ctx.HAS_JS, ctx.floor, ctx.max
local min, abs, clamp, State, cfg, D = ctx.min, ctx.abs, ctx.clamp, ctx.State, ctx.cfg, ctx.D
local px, C, mix, shade, col, rect = ctx.px, ctx.C, ctx.mix, ctx.shade, ctx.col, ctx.rect
local inrect, rrect, rframe, text, vtext = ctx.inrect, ctx.rrect, ctx.rframe, ctx.text, ctx.vtext
local M, button, Drag, track_by_guid = ctx.M, ctx.button, ctx.Drag, ctx.track_by_guid
local select_track, gcp, scp, queue, Op = ctx.select_track, ctx.gcp, ctx.scp, ctx.queue, ctx.Op
local Menu, popup, Wave, Sampler = ctx.Menu, ctx.popup, ctx.Wave, ctx.Sampler
local knob_cell, hbar, Simpler = ctx.knob_cell, ctx.hbar, ctx.Simpler

---------------------------------------------------------------------------
-- Drum Rack view for MPL's "RS5k manager"
--
-- RS5k manager builds a drum rack out of tracks: a parent track and one child
-- track per pad (P_EXT:MPLRS5KMAN_CHILD_PARENTGUID + MPLRS5KMAN_NOTE), each with
-- its RS5k instance and effects. When such a track is selected, the rack shows
-- a DAW-style Drum Rack: pad overview, 4x4 pads,
-- an optional chain list, and the devices of the selected pad.
---------------------------------------------------------------------------

local Drum = { sel = {}, bank = {}, chains = {}, folded = {}, mode = {},
  NOTES = { "C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B" } }
Sampler.drum = Drum

function Drum.note_name(n) return Drum.NOTES[n % 12 + 1] .. (floor(n / 12) - 2) end

function Drum.ext(t, key)
  local ok, v = r.GetSetMediaTrackInfo_String(t, "P_EXT:" .. key, "", false)
  if ok and v ~= "" then return v end
end

function Drum.is_parent(t)
  return Drum.ext(t, "MPLRS5KMAN_GUIDINTERNAL") ~= nil or Drum.ext(t, "MPLRS5KMAN") ~= nil
end
-- the drum rack a pad's track belongs to (nil: not a pad)
function Drum.parent_of(t)
  local pg = Drum.ext(t, "MPLRS5KMAN_CHILD_PARENTGUID")
  return pg and track_by_guid(pg) or nil
end
-- "Pads play at their notes' pitch" (the drum rack's header menu; off: every pad plays its sample as set in its
-- sampler, whatever its note), kept with the drum rack
function Drum.pads_by_note(parent) return Drum.ext(parent, "FXDR_PADS_BY_NOTE") == "1" end

-- the drum rack (parent + pads) for the selected track, if it belongs to one
function Drum.scan(sel_tr)
  if not sel_tr then return nil end
  local psc = r.GetProjectStateChangeCount(0)
  local cached = Drum.cache
  if cached and cached.psc == psc and cached.sel == sel_tr and cached.mpl == Drum.mpl_open() then return cached.info end
  local parent
  if Drum.is_parent(sel_tr) then
    parent = sel_tr
  else
    local pg = Drum.ext(sel_tr, "MPLRS5KMAN_CHILD_PARENTGUID")
    if pg then parent = track_by_guid(pg) end
  end
  -- RS5k manager is open on a track without pads yet: an empty drum rack (drop samples on its pads)
  if not parent and Drum.mpl_open() and r.TrackFX_GetCount(sel_tr) == 0 then parent = sel_tr end
  local info
  if parent then
    local pguid = r.GetTrackGUID(parent)
    info = { parent = parent, guid = pguid, pads = {}, notes = {} }
    for i = 0, r.CountTracks(0) - 1 do
      local track = r.GetTrack(0, i)
      if Drum.ext(track, "MPLRS5KMAN_CHILD_PARENTGUID") == pguid and Drum.ext(track, "MPLRS5KMAN_MIDIBUS") ~= "1"
        and Drum.ext(track, "MPLRS5KMAN_TYPE_DEVICECHILD") ~= "1" then
        local note = tonumber(Drum.ext(track, "MPLRS5KMAN_NOTE") or "")
        if note and not info.pads[note] then
          local rs = Sampler.find(track)
          info.pads[note] = { tr = track, note = note, multi = Drum.ext(track, "MPLRS5KMAN_TYPE_DEVICE") == "1",
            rs = rs, file = rs and Sampler.file(track, rs) or nil }
          info.notes[#info.notes + 1] = note
        end
      end
    end
    table.sort(info.notes)
    -- selecting a pad's track (or one of its layers) selects that pad
    if sel_tr ~= parent then
      local n = tonumber(Drum.ext(sel_tr, "MPLRS5KMAN_NOTE") or "")
      if n and (not cached or cached.sel ~= sel_tr) then Drum.sel[pguid] = n end
    end
    if not Drum.sel[pguid] then Drum.sel[pguid] = info.notes[1] or 36 end
    if not Drum.bank[pguid] then
      local n = Drum.sel[pguid]
      Drum.bank[pguid] = (n >= 36 and n <= 51) and 36 or clamp(floor(n / 4) * 4 - 4, 0, 112)
    end
  end
  Drum.cache = { psc = psc, sel = sel_tr, info = info, mpl = Drum.mpl_open() }
  return info
end

-- choke groups: an FXDR Choke Groups JSFX on the track whose MIDI feeds the pads (MIDI bus / parent)
Drum.CHOKE = "JS:FX Device Rack/fxdr_choke"

function Drum.midi_src(info)
  for _, n in ipairs(info.notes) do
    local t = info.pads[n].tr
    for i = 0, r.GetTrackNumSends(t, -1) - 1 do
      local srcch = r.GetTrackSendInfo_Value(t, -1, i, "I_SRCCHAN")
      local st = r.GetTrackSendInfo_Value(t, -1, i, "P_SRCTRACK")
      if type(st) ~= "number" and srcch < 0 then return st end
    end
  end
  return info.parent
end

function Drum.choke_fx(info, create)
  local src = Drum.midi_src(info)
  for i = 0, r.TrackFX_GetCount(src) - 1 do
    local _, name = r.TrackFX_GetFXName(src, i, "")
    if name:find("FXDR Choke", 1, true) then return src, i end
  end
  if not create then return src, nil end
  -- (after the pad preview, if there is one: the play buttons' notes are choked too)
  local after = 0
  for i = 0, r.TrackFX_GetCount(src) - 1 do
    if select(2, r.TrackFX_GetFXName(src, i, "")):find("FXDR Pad Preview", 1, true) then after = i + 1 end
  end
  local i = r.TrackFX_AddByName(src, Drum.CHOKE, false, -1000 - after)
  if i < 0 then return src, nil end
  r.TrackFX_Show(src, i, 2)
  return src, i
end

function Drum.get_choke(info, note)
  local cached = Drum.chokec
  if not (cached and cached.psc == r.GetProjectStateChangeCount(0) and cached.guid == info.guid) then
    cached = { psc = r.GetProjectStateChangeCount(0), guid = info.guid, v = {} }
    local src, i = Drum.choke_fx(info, false)
    if i then
      for n = 0, 127 do cached.v[n] = floor(r.TrackFX_GetParam(src, i, n) + 0.5) end
    end
    Drum.chokec = cached
  end
  return cached.v[note] or 0
end

function Drum.set_choke(info, note, group)
  r.Undo_BeginBlock()
  local src, i = Drum.choke_fx(info, group > 0)
  if i then
    r.TrackFX_SetParam(src, i, note, group)
    -- choking needs RS5k to listen to note-offs
    local pad = info.pads[note]
    if pad and pad.rs and group > 0 then r.TrackFX_SetParamNormalized(pad.tr, pad.rs, 11, 1) end
  end
  Drum.chokec = nil
  r.Undo_EndBlock("Choke group", -1)
end

function Drum.choke_menu(info, note)
  local cur = Drum.get_choke(info, note)
  local items = { { "No choke group", function() Drum.set_choke(info, note, 0) end, checked = cur == 0 }, "-" }
  for g = 1, 16 do
    items[#items + 1] = { "Choke group " .. g, function() Drum.set_choke(info, note, g) end, checked = cur == g }
  end
  popup(items)
end

function Drum.pad_name(pad)
  local _, name = r.GetSetMediaTrackInfo_String(pad.tr, "P_NAME", "", false)
  if pad.multi then return "Multi" end
  return name ~= "" and name or Drum.note_name(pad.note)
end

-- "13-hit Kick  (C1)"; a pad without a name is just its note
function Drum.chain_label(pad, note)
  local nn = Drum.note_name(note or 36)
  local name = pad and Drum.pad_name(pad)
  return (name and name ~= nn) and (name .. "  (" .. nn .. ")") or nn
end

function Drum.manager_action()
  if Drum.cmd ~= nil then return Drum.cmd end
  Drum.cmd = false
  local file = io.open(r.GetResourcePath() .. "/reaper-kb.ini", "r")
  if file then
    for line in file:lines() do
      local id = line:match('^SCR %d+ %d+ (%S+) "[^"]*mpl_RS5k manager')
      if id then
        Drum.cmd = r.NamedCommandLookup("_" .. id)
        break
      end
    end
    file:close()
  end
  return Drum.cmd
end

function Drum.open_manager(parent)
  select_track(parent)
  local id = Drum.manager_action()
  if id and id ~= 0 then
    r.Main_OnCommand(id, 0)
    Drum.mpl_t = nil
  elseif r.APIExists("ReaPack_BrowsePackages") then
    -- (not installed: ReaPack has no dependencies, so it is offered here -- from MPL's repository)
    if r.MB("MPL's \"RS5k manager\" is not installed. Open ReaPack to install it?\n\n"
      .. "(It is in the \"MPL Scripts\" repository.)", TITLE, 4) == 6 then r.ReaPack_BrowsePackages("RS5k manager") end
  else r.MB("MPL's \"RS5k manager\" script was not found in the action list (install it with ReaPack).", TITLE, 0) end
end
-- its window closed again (the fork's second click)
-- (its window closed as by its own close button -- it then ends itself. Found by its title; else the one
-- ReaImGui window without a title; else its action run again, which ends it -- REAPER may ask how)
function Drum.close_manager()
  Drum.mpl_t = nil
  local h = HAS_JS and (r.JS_Window_Find("RS5K manager", false) or r.JS_Window_Find("RS5k manager", false))
  if not h and HAS_JS and r.APIExists("JS_Window_ArrayAllTop") then
    local arr = r.new_array({}, 256)
    r.JS_Window_ArrayAllTop(arr)
    local found = {}
    for _, a in ipairs(arr.table()) do
      local w = r.JS_Window_HandleFromAddress(a)
      local cls = w and r.JS_Window_GetClassName(w) or ""
      if cls:lower():find("imgui", 1, true) and (r.JS_Window_GetTitle(w) or "") == "" and r.JS_Window_IsVisible(w) then found[#found + 1] = w end
    end
    if #found == 1 then h = found[1] end
  end
  if h then
    r.JS_WindowMessage_Post(h, "WM_CLOSE", 0, 0, 0, 0)
    return
  end
  local id = Drum.manager_action()
  if id and id ~= 0 then r.Main_OnCommand(id, 0) end
end

-- MPL's RS5k manager window is open (it edits the selected track's drum rack, also an empty one)
function Drum.mpl_open()
  local now = r.time_precise()
  if Drum.mpl_t and now - Drum.mpl_t < 0.25 then return Drum.mpl_win end
  Drum.mpl_t = now
  -- (it sets its action's toggle state while it runs: that, not its window -- a ReaImGui window "##RS5K manager"
  -- has no title to find it by)
  local id = Drum.manager_action()
  if id and id ~= 0 then
    Drum.mpl_win = r.GetToggleCommandStateEx(0, id) == 1
  else Drum.mpl_win = HAS_JS and (r.JS_Window_Find("RS5K manager", false) or r.JS_Window_Find("RS5k manager", false)) ~= nil end
  return Drum.mpl_win
end

-- a pad moved to another note (dragged onto another pad or chain row): its tracks (layers too) get the note, their
-- RS5k its range, and its choke group goes with it; a pad on the other note swaps places with it. The name is the
-- pad track's own, so it comes along.
function Drum.move_pad(info, a, b)
  if a == b or not info.pads[a] then return end
  local parent = info.parent
  local pguid = Drum.ext(parent, "MPLRS5KMAN_GUIDINTERNAL") or r.GetTrackGUID(parent)
  local A, B = {}, {}
  for i = 0, r.CountTracks(0) - 1 do
    local tr = r.GetTrack(0, i)
    if Drum.ext(tr, "MPLRS5KMAN_CHILD_PARENTGUID") == pguid then
      local n = tonumber(Drum.ext(tr, "MPLRS5KMAN_NOTE") or "")
      if n == a then A[#A + 1] = tr elseif n == b then B[#B + 1] = tr end
    end
  end
  local function renote(track, from, to)
    r.GetSetMediaTrackInfo_String(track, "P_EXT:MPLRS5KMAN_NOTE", tostring(to), true)
    for k = 0, r.TrackFX_GetCount(track) - 1 do
      -- (by its original name: RS5k manager names it after the pad)
      local _, orig = r.TrackFX_GetNamedConfigParm(track, k, "original_name")
      if (orig ~= "" and orig or select(2, r.TrackFX_GetFXName(track, k, ""))):find("ReaSamplOmatic", 1, true) then
        local s0, s1 = r.TrackFX_GetParamNormalized(track, k, 3), r.TrackFX_GetParamNormalized(track, k, 4)
        if abs(s0 * 127 - from) < 0.5 and abs(s1 * 127 - from) < 0.5 then
          r.TrackFX_SetParamNormalized(track, k, 3, to / 127)
          r.TrackFX_SetParamNormalized(track, k, 4, to / 127)
        end
      end
    end
  end
  r.Undo_BeginBlock()
  r.PreventUIRefresh(1)
  for _, t in ipairs(A) do renote(t, a, b) end
  for _, t in ipairs(B) do renote(t, b, a) end
  local src, ci = Drum.choke_fx(info, false)
  if ci then
    local ga, gb = r.TrackFX_GetParam(src, ci, a), r.TrackFX_GetParam(src, ci, b)
    r.TrackFX_SetParam(src, ci, a, gb)
    r.TrackFX_SetParam(src, ci, b, ga)
    Drum.chokec = nil
  end
  r.PreventUIRefresh(-1)
  r.Undo_EndBlock("Drum Rack: move pad " .. Drum.note_name(a) .. " to " .. Drum.note_name(b), -1)
  Drum.sel[info.guid] = b
  Drum.cache = nil
end
function Drum.rename_pad(info, n)
  local pad = info and info.pads[n]
  if not pad then return end
  local _, name = r.GetSetMediaTrackInfo_String(pad.tr, "P_NAME", "", false)
  local ok, v = Modal.inputs("Rename pad", 1, "Name:,extrawidth=150", name)
  if ok then
    r.GetSetMediaTrackInfo_String(pad.tr, "P_NAME", v, true)
    r.Undo_OnStateChangeEx2(0, "Rename pad", 1, -1)
  end
end

-- the drum rack's MIDI bus, for its parent or one of its pads: the track that takes the keyboard (the pads
-- get it from there by sends; MIDI can't go into the parent itself -- a send from a folder to its own
-- children is a loop)
function Drum.bus_of(track)
  if not track then return nil end
  local pguid = Drum.ext(track, "MPLRS5KMAN_CHILD_PARENTGUID")
  if not pguid and Drum.is_parent(track) then pguid = Drum.ext(track, "MPLRS5KMAN_GUIDINTERNAL") or r.GetTrackGUID(track) end
  if not pguid then return nil end
  if Drum.ext(track, "MPLRS5KMAN_MIDIBUS") == "1" then return track end
  for i = 0, r.CountTracks(0) - 1 do
    local b = r.GetTrack(0, i)
    if Drum.ext(b, "MPLRS5KMAN_MIDIBUS") == "1" and Drum.ext(b, "MPLRS5KMAN_CHILD_PARENTGUID") == pguid then return b end
  end
end

-- "track as MIDI bus": the drum rack's own track takes the keyboard (and plays its clips) instead of the MIDI
-- bus. A send from a folder to its children doesn't play (measured), so an FXDR MIDI Forward at the start of
-- its chain hands the MIDI to the bus's FXDR Pad Preview (gmem); the bus stays armed with no input, monitored,
-- recording nothing -- processed live, so it works without the Rack running -- and hidden. Off: the bus as
-- RS5k manager makes it (all MIDI inputs, shown).
Drum.FWD = "JS:FX Device Rack/fxdr_midi_fwd"
function Drum.forwarder(parent)
  for i = 0, r.TrackFX_GetCount(parent) - 1 do
    if select(2, r.TrackFX_GetFXName(parent, i, "")):find("FXDR MIDI Forward", 1, true) then return i end
  end
end
function Drum.set_track_bus(info, on)
  local parent = info.parent
  local bus = Drum.bus_of(parent)
  if not bus then return end                 -- (no pad yet: the first pad's bus is made so)
  r.Undo_BeginBlock()
  r.PreventUIRefresh(1)
  local fwd_fx = Drum.forwarder(parent)
  if on then
    local slot = Drum.pv_slot(bus)
    if not fwd_fx then
      fwd_fx = r.TrackFX_AddByName(parent, Drum.FWD, false, -1000)
      if fwd_fx >= 0 then r.TrackFX_Show(parent, fwd_fx, 2) end
    end
    if fwd_fx and fwd_fx >= 0 and slot then r.TrackFX_SetParam(parent, fwd_fx, 0, slot) end
    r.SetMediaTrackInfo_Value(bus, "I_RECINPUT", -1)
    r.SetMediaTrackInfo_Value(bus, "I_RECMODE", 2)
    r.SetMediaTrackInfo_Value(bus, "I_RECMON", 1)
    r.SetMediaTrackInfo_Value(bus, "I_RECARM", 1)
    r.SetMediaTrackInfo_Value(bus, "B_SHOWINTCP", 0)
    r.SetMediaTrackInfo_Value(bus, "B_SHOWINMIXER", 0)
    if r.GetMediaTrackInfo_Value(parent, "I_RECINPUT") < 4096 then r.SetMediaTrackInfo_Value(parent, "I_RECINPUT", 4096 + (63 << 5)) end
    r.SetMediaTrackInfo_Value(parent, "I_RECMON", 1)
    Drum.no_midi_up(parent, bus, true)
  else
    if fwd_fx then r.TrackFX_Delete(parent, fwd_fx) end
    Drum.no_midi_up(parent, bus, false)
    r.SetMediaTrackInfo_Value(bus, "I_RECINPUT", 4096 + (63 << 5))
    r.SetMediaTrackInfo_Value(bus, "I_RECMODE", 0)
    r.SetMediaTrackInfo_Value(bus, "B_SHOWINTCP", 1)
    r.SetMediaTrackInfo_Value(bus, "B_SHOWINMIXER", 1)
  end
  r.PreventUIRefresh(-1)
  r.TrackList_AdjustWindows(false)
  r.Undo_EndBlock(on and "Drum Rack: its track as the MIDI bus" or "Drum Rack: the MIDI bus takes the keyboard", -1)
  Drum.cache = nil
end
-- "track as MIDI bus" can't loop: nothing it forwards comes back up to the drum rack's track. The bus (MIDI only)
-- doesn't send to it, and each pad's MIDI ends after its instrument (an FXDR MIDI Stop last in its chain); a folder
-- otherwise gets its children's MIDI with their audio. (The forwarder's echo test alone depended on timing.)
Drum.STOP = "JS:FX Device Rack/fxdr_midi_stop"
function Drum.no_midi_up(parent, bus, on)
  r.SetMediaTrackInfo_Value(bus, "B_MAINSEND", on and 0 or 1)
  local pguid = Drum.ext(bus, "MPLRS5KMAN_CHILD_PARENTGUID")
  for i = 0, r.CountTracks(0) - 1 do
    local tr = r.GetTrack(0, i)
    if tr ~= bus and pguid and Drum.ext(tr, "MPLRS5KMAN_CHILD_PARENTGUID") == pguid then
      local stop
      for k = 0, r.TrackFX_GetCount(tr) - 1 do
        if select(2, r.TrackFX_GetFXName(tr, k, "")):find("FXDR MIDI Stop", 1, true) then stop = k end
      end
      if on and not stop then
        local k = r.TrackFX_AddByName(tr, Drum.STOP, false, -1)
        if k >= 0 then r.TrackFX_Show(tr, k, 2) end
      elseif on and stop ~= r.TrackFX_GetCount(tr) - 1 then
        r.TrackFX_CopyToTrack(tr, stop, tr, r.TrackFX_GetCount(tr) - 1, true)      -- (it must be last)
      elseif not on and stop then
        r.TrackFX_Delete(tr, stop)
      end
    end
  end
end
-- a drum rack in "track as MIDI bus" made before that (or since changed): put right when it is shown
function Drum.secure(info)
  local psc = r.GetProjectStateChangeCount(0)
  if Drum.secured == psc then return end
  Drum.secured = psc
  local parent = info.parent
  local bus = Drum.bus_of(parent)
  if not (bus and Drum.forwarder(parent)) then return end
  local need = r.GetMediaTrackInfo_Value(bus, "B_MAINSEND") ~= 0
  if not need then
    for _, pad in pairs(info.pads) do
      local last = r.TrackFX_GetCount(pad.tr) - 1
      if last < 0 or not select(2, r.TrackFX_GetFXName(pad.tr, last, "")):find("FXDR MIDI Stop", 1, true) then
        need = true
        break
      end
    end
  end
  if need then
    r.Undo_BeginBlock()
    r.PreventUIRefresh(1)
    Drum.no_midi_up(parent, bus, true)
    r.PreventUIRefresh(-1)
    r.Undo_EndBlock("Drum Rack: no MIDI back up to its track", -1)
    Drum.secured = r.GetProjectStateChangeCount(0)
  end
end

-- the track that takes the keyboard for a drum rack (its parent or a pad): the parent with "track as MIDI bus",
-- else the bus; nil: not a drum rack
function Drum.input_track(track)
  local bus = Drum.bus_of(track)
  if not bus then return nil end
  local pguid = Drum.ext(bus, "MPLRS5KMAN_CHILD_PARENTGUID")
  local parent = pguid and track_by_guid(pguid)
  if parent and Drum.forwarder(parent) then return parent end
  return bus
end

-- a track becomes a drum rack's parent the way RS5k manager marks it
-- the pad's play button: a one-note MIDI file played (SWS preview) into the pad's own track -- its RS5k plays it
-- with all its settings, nothing has to be armed (the virtual keyboard reached only an armed, monitored track
-- with that input). The note is held a second, then a silent tail lets it ring out. false: no SWS
function Drum.audition(tr, n)
  if not (r.APIExists("CF_CreatePreview") and r.APIExists("CF_Preview_SetOutputTrack")) then return false end
  local dir = r.GetResourcePath() .. "/Data/FX Device Rack preview"
  -- (v2: the note 10 ms in. A preview starts with "all notes off" on every channel, at the same moment as a
  -- note at its very start; a plug-in before the instrument that passes MIDI on itself -- Envelope MIDI, the
  -- modulation mixer -- hands both on in that order, and the note was cut off before it sounded)
  local path = dir .. "/pad" .. n .. "-v2.mid"
  if not r.file_exists(path) then
    r.RecursiveCreateDirectory(dir, 0)
    -- format 0, 960 ticks a beat at 120 BPM: note on 20 ticks (10 ms) in, its note-off 1 s later, the end 3 s in
    local function u32(v) return string.char((v >> 24) & 255, (v >> 16) & 255, (v >> 8) & 255, v & 255) end
    local function vlq(v)
      local bytes = string.char(v & 127)
      v = v >> 7
      while v > 0 do
        bytes = string.char((v & 127) | 128) .. bytes
        v = v >> 7
      end
      return bytes
    end
    local trk = vlq(0) .. "\255\81\3" .. string.char(7, 161, 32) .. vlq(20) .. string.char(0x90, n, 100)
      .. vlq(1920) .. string.char(0x80, n, 0) .. vlq(3820) .. "\255\47\0"
    local file = io.open(path, "wb")
    if not file then return false end
    file:write("MThd", u32(6), "\0\0\0\1\3\192", "MTrk", u32(#trk), trk)
    file:close()
  end
  local src = r.PCM_Source_CreateFromFile(path)
  local pv = src and r.CF_CreatePreview(src)
  if not pv then return false end
  r.CF_Preview_SetOutputTrack(pv, 0, tr)
  r.CF_Preview_Play(pv)
  return true
end

-- live pad notes (as Piano Roll's note preview): a helper at the start of the drum rack's MIDI bus plays what
-- the play buttons send it (gmem), and a silent looping preview keeps the bus running (an unarmed track is
-- only processed while something feeds it), so a note sounds within an audio block and is held while the
-- button is -- not a preview of a file started for each click (late the first time, cut off the next)
Drum.PV = "JS:FX Device Rack/fxdr_pad_preview"
function Drum.pv_slot(bus)
  for i = 0, r.TrackFX_GetCount(bus) - 1 do
    local _, name = r.TrackFX_GetFXName(bus, i, "")
    if name:find("FXDR Pad Preview", 1, true) then
      -- (first on the bus: before the choke groups, which must see its notes)
      if i > 0 then
        r.TrackFX_CopyToTrack(bus, i, bus, 0, true)
        i = 0
      end
      local slot = floor(r.TrackFX_GetParam(bus, i, 0) + 0.5)
      if slot < 1 then
        slot = math.random(1, 999)
        r.TrackFX_SetParam(bus, i, 0, slot)
      end
      return slot
    end
  end
  r.Undo_BeginBlock()
  r.PreventUIRefresh(1)
  local i = r.TrackFX_AddByName(bus, Drum.PV, false, -1000)      -- (first: the choke groups after it see its notes)
  local slot
  if i >= 0 then
    r.TrackFX_Show(bus, i, 2)
    slot = math.random(1, 999)
    r.TrackFX_SetParam(bus, i, 0, slot)
  end
  r.PreventUIRefresh(-1)
  r.Undo_EndBlock("Drum Rack: pad preview on the MIDI bus", -1)
  return slot
end
function Drum.keep_alive(bus)
  local now = r.time_precise()
  local k = Drum.keep
  if k and (k.tr ~= bus or not r.CF_Preview_GetValue(k.pv, "D_POSITION")) then
    r.CF_Preview_Stop(k.pv)
    Drum.keep, k = nil, nil
  end
  if k then
    k.last = now
    return true
  end
  local path = r.GetResourcePath() .. "/Data/FX Device Rack preview/silence.wav"
  if not r.file_exists(path) then
    r.RecursiveCreateDirectory(r.GetResourcePath() .. "/Data/FX Device Rack preview", 0)
    -- 1 s of 16-bit mono silence at 44.1 kHz
    local function u32(v) return string.char(v & 255, (v >> 8) & 255, (v >> 16) & 255, (v >> 24) & 255) end
    local file = io.open(path, "wb")
    if not file then return false end
    file:write("RIFF", u32(36 + 88200), "WAVEfmt ", u32(16), "\1\0\1\0", u32(44100), u32(88200), "\2\0\16\0", "data", u32(88200), string.rep("\0", 88200))
    file:close()
  end
  local src = r.PCM_Source_CreateFromFile(path)
  local pv = src and r.CF_CreatePreview(src)
  if not pv then return false end
  r.CF_Preview_SetOutputTrack(pv, 0, bus)
  r.CF_Preview_SetValue(pv, "B_LOOP", 1)
  r.CF_Preview_Play(pv)
  Drum.keep = { pv = pv, tr = bus, last = now }
  return true
end
-- (stopped half a minute after the last note)
function Drum.keep_idle()
  local k = Drum.keep
  if k and r.time_precise() - k.last > 30 and not Drum.held then
    r.CF_Preview_Stop(k.pv)
    Drum.keep = nil
  end
end
function Drum.live_note(info, n, on)
  if not (r.gmem_write and r.APIExists("CF_CreatePreview") and r.APIExists("CF_Preview_SetOutputTrack")) then return false end
  local bus = Drum.bus_of(info.parent)
  if not bus then return false end
  local slot = Drum.pv_slot(bus)
  if not slot or not Drum.keep_alive(bus) then return false end
  local base = 500000 + slot * 256
  local count = floor(r.gmem_read(base) or 0)
  local i = base + 1 + (count % 80) * 3
  r.gmem_write(i, on and 0x90 or 0x80)
  r.gmem_write(i + 1, n)
  r.gmem_write(i + 2, on and 100 or 0)
  r.gmem_write(base, count + 1)
  return true
end

-- a pad lit while its track sounds (its meter: the keyboard, a sequencer or the play button); when it starts
-- sounding, its start is kept (the playhead). (Read at most every 10 ms: the pads and the sampler both ask.)
function Drum.level(tr)
  Drum.lv, Drum.lvt, Drum.onset = Drum.lv or {}, Drum.lvt or {}, Drum.onset or {}
  local now = r.time_precise()
  if Drum.lvt[tr] and now - Drum.lvt[tr] < 0.01 then return Drum.lv[tr] or 0 end
  Drum.lvt[tr] = now
  local peak = max(r.Track_GetPeakInfo(tr, 0), r.Track_GetPeakInfo(tr, 1))
  local was = Drum.lv[tr] or 0
  if peak > 0.01 and (was < 0.003 or peak > was * 2.5) then Drum.onset[tr] = now end
  local v = max(peak, was * 0.8)
  Drum.lv[tr] = v > 0.003 and v or nil
  if not Drum.lv[tr] then Drum.onset[tr] = nil end
  return v
end
-- how lit each note of a drum rack is (0..1): a note played (the MIDI its bus helper counts -- an empty pad
-- too) lights it at once, its pad's sound keeps it lit, and it fades out over a quarter second after
Drum.glow = {}
function Drum.glows(info)
  local pg = info.guid
  local glow_state = Drum.glow[pg] or { v = {}, t = r.time_precise(), act = {} }
  Drum.glow[pg] = glow_state
  local now = r.time_precise()
  local dt = min(0.25, now - glow_state.t)
  glow_state.t = now
  local fade = math.exp(-dt / 0.12)
  local bus = Drum.bus_of(info.parent)
  local slot = bus and r.gmem_read and Drum.pv_slot(bus)
  if slot then
    local ab = 2000000 + slot * 1024 + 768
    for n = 0, 127 do
      local c = r.gmem_read(ab + n)
      if glow_state.act[n] and c ~= glow_state.act[n] then glow_state.v[n] = 1 end
      glow_state.act[n] = c
    end
  end
  local out = {}
  for n = 0, 127 do
    local v = (glow_state.v[n] or 0) * fade
    local pad = info.pads[n]
    if pad and pad.tr and r.ValidatePtr2(0, pad.tr, "MediaTrack*") then v = max(v, min(1, Drum.level(pad.tr) * 3)) end
    glow_state.v[n] = v > 0.02 and v or nil
    if glow_state.v[n] then
      out[n] = v
      Drag.live = true
    end
  end
  return out
end

-- where the pad's sample is playing, as a fraction of the file (from its start offset, at its pitch); nil: not
Drum.slen = {}
function Drum.playhead(tr, fx, file)
  local t0 = Drum.onset and Drum.onset[tr]
  if not t0 or not fx or not file or file == "" then return nil end
  local len = Drum.slen[file]
  if not len then
    local src = r.PCM_Source_CreateFromFile(file)
    len = src and r.GetMediaSourceLength(src) or 0
    if src then r.PCM_Source_Destroy(src) end
    Drum.slen[file] = len
  end
  if len <= 0 then return nil end
  local s0, s1 = r.TrackFX_GetParamNormalized(tr, fx, 13), r.TrackFX_GetParamNormalized(tr, fx, 14)
  local _, semis = r.TrackFX_GetFormattedParamValue(tr, fx, 15, "")
  local rate = 2 ^ ((tonumber(semis) or 0) / 12)
  local f = s0 + (r.time_precise() - t0) * rate / len
  if f > s1 then return nil end
  return f
end

function Drum.make_parent(track)
  if Drum.is_parent(track) then return end
  r.GetSetMediaTrackInfo_String(track, "P_EXT:MPLRS5KMAN_GUIDINTERNAL", r.GetTrackGUID(track), true)
  r.GetSetMediaTrackInfo_String(track, "P_EXT:MPLRS5KMAN_VERSION", "4.83", true)
  Drum.cache = nil
end

-- a drum rack's MIDI bus, made (as RS5k manager makes it) if it has none: the first track in the parent's folder,
-- taking all MIDI input (armed, monitored) and sending it to the pads -- so an empty drum rack takes the
-- keyboard too (its notes light the pads to be). "Track as MIDI bus": the drum rack's own track takes it instead.
function Drum.make_bus(parent)
  local bus = Drum.bus_of(parent)
  if bus then return bus end
  Drum.make_parent(parent)
  local pguid = Drum.ext(parent, "MPLRS5KMAN_GUIDINTERNAL") or r.GetTrackGUID(parent)
  local function ext(t, k, v) r.GetSetMediaTrackInfo_String(t, "P_EXT:" .. k, tostring(v), true) end
  local pidx = floor(r.GetMediaTrackInfo_Value(parent, "IP_TRACKNUMBER")) - 1
  local depth = r.GetMediaTrackInfo_Value(parent, "I_FOLDERDEPTH")
  r.PreventUIRefresh(1)
  r.InsertTrackAtIndex(pidx + 1, false)
  bus = r.GetTrack(0, pidx + 1)
  r.GetSetMediaTrackInfo_String(bus, "P_NAME", "MIDI bus", true)
  r.SetMediaTrackInfo_Value(bus, "I_RECMON", 1)
  r.SetMediaTrackInfo_Value(bus, "I_RECARM", 1)
  r.SetMediaTrackInfo_Value(bus, "I_RECMODE", 0)
  r.SetMediaTrackInfo_Value(bus, "I_RECINPUT", 4096 + 0 + (63 << 5))
  if depth < 1 then
    -- (the parent wasn't a folder yet: the bus is its one child, ending it where the parent ended)
    r.SetMediaTrackInfo_Value(parent, "I_FOLDERDEPTH", 1)
    r.SetMediaTrackInfo_Value(bus, "I_FOLDERDEPTH", depth - 1)
  end
  ext(bus, "MPLRS5KMAN_CHILD_PARENTGUID", pguid)
  ext(bus, "MPLRS5KMAN_MIDIBUS", 1)
  ext(bus, "MPLRS5KMAN_VERSION", "4.83")
  if cfg.drum_hide_new then
    r.SetMediaTrackInfo_Value(bus, "B_SHOWINTCP", 0)
    r.SetMediaTrackInfo_Value(bus, "B_SHOWINMIXER", 0)
  end
  if cfg.drum_track_bus then Drum.set_track_bus({ parent = parent }, true) end
  r.PreventUIRefresh(-1)
  r.TrackList_AdjustWindows(false)
  Drum.cache = nil
  return bus
end

-- a new pad (note) with a sample, built like RS5k manager builds one, so it takes it as its own: a child
-- track in the parent's folder (sorted by note, before the MIDI bus) with an RS5k on that note, marked
-- with RS5k manager's track data, fed by a MIDI send from the MIDI bus (made if there is none)
-- `move` (Group into drum rack): { src = track, addr = fx index, name = pad name, rs5k = bool } -- that
-- instrument is moved onto the new pad instead of a new RS5k with `file`
function Drum.add_pad(parent, note, file, in_undo_block, move)
  Drum.make_parent(parent)
  local pguid = r.GetTrackGUID(parent)
  local function ext(t, k, v) r.GetSetMediaTrackInfo_String(t, "P_EXT:" .. k, tostring(v), true) end
  local pidx = floor(r.GetMediaTrackInfo_Value(parent, "IP_TRACKNUMBER")) - 1
  -- the parent's folder: its tracks, the MIDI bus, the pad after the new note
  local bus, before
  local depth, i = r.GetMediaTrackInfo_Value(parent, "I_FOLDERDEPTH"), pidx + 1
  if depth >= 1 then
    local level = 1
    while i < r.CountTracks(0) and level > 0 do
      local tr = r.GetTrack(0, i)
      if Drum.ext(tr, "MPLRS5KMAN_CHILD_PARENTGUID") == pguid then
        if Drum.ext(tr, "MPLRS5KMAN_MIDIBUS") == "1" then
          bus = bus or tr
        else
          local n = tonumber(Drum.ext(tr, "MPLRS5KMAN_NOTE") or "")
          if n and n > note and not before then before = tr end
        end
      end
      level = level + r.GetMediaTrackInfo_Value(tr, "I_FOLDERDEPTH")
      i = i + 1
    end
  end
  if not in_undo_block then
    r.Undo_BeginBlock()
    r.PreventUIRefresh(1)
  end
  if not bus then bus = Drum.make_bus(parent) end
  -- the pad track: before the next note's pad, else right before the MIDI bus (both inside the folder)
  local at = floor(r.GetMediaTrackInfo_Value(before or bus, "IP_TRACKNUMBER")) - 1
  r.InsertTrackAtIndex(at, false)
  local tr = r.GetTrack(0, at)
  r.GetSetMediaTrackInfo_String(tr, "P_NAME", move and move.name or Sampler.base(file), true)
  -- (from the track list only: a pad is an audio track, the mixer shows it)
  if cfg.drum_hide_new then r.SetMediaTrackInfo_Value(tr, "B_SHOWINTCP", 0) end
  local fx
  if move then
    local old_guid = r.TrackFX_GetFXGUID(move.src, move.addr)
    r.TrackFX_CopyToTrack(move.src, move.addr, tr, 0, true)
    fx = 0
    -- (the sampler's own settings -- its mode, slices, ... -- kept on its track: they go with it)
    local new_guid = r.TrackFX_GetFXGUID(tr, fx)
    if old_guid and new_guid then
      local old_key = Simpler.key({ guid = old_guid })
      local ok, v = r.GetSetMediaTrackInfo_String(move.src, old_key, "", false)
      if ok and v ~= "" then
        r.GetSetMediaTrackInfo_String(tr, Simpler.key({ guid = new_guid }), v, true)
        r.GetSetMediaTrackInfo_String(move.src, old_key, "", true)
      end
      if Simpler.st[old_guid] then Simpler.st[new_guid] = Simpler.st[old_guid] end
    end
    if move.rs5k then
      r.TrackFX_SetParamNormalized(tr, fx, 3, note / 127)
      r.TrackFX_SetParamNormalized(tr, fx, 4, note / 127)
      -- the pad's note plays what the sampler played on its root (C3): following the keys, the pitch for
      -- the range's start note is that pitch now (else, from -60 at note 0, a pad played five octaves down)
      if move.pitch then
        local P = Simpler.P
        if Drum.pads_by_note(parent) then move.pitch = move.pitch + note - 60 end
        Simpler.set_units(tr, { addr = fx }, P.PSTART, move.pitch)
        if gcp(tr, fx, "MODE") == "0" then Simpler.set_units(tr, { addr = fx }, P.PEND, move.pitch) end
      end
    else
      -- the pad's note only, played as middle C (FXDR Pad Note), ahead of the instrument
      local nf = r.TrackFX_AddByName(tr, Drum.PAD_NOTE, false, -1000)
      if nf >= 0 then
        r.TrackFX_Show(tr, nf, 2)
        r.TrackFX_SetParam(tr, nf, 0, note)
        r.TrackFX_SetParam(tr, nf, 1, Drum.pads_by_note(parent) and note or 60)
        fx = nf + 1
      end
    end
    ext(tr, "MPLRS5KMAN_CHILD_INSTR_FXGUID", r.TrackFX_GetFXGUID(tr, fx))
  else fx = r.TrackFX_AddByName(tr, "ReaSamplOmatic5000 (Cockos)", false, -1000) end
  if not move and fx >= 0 then
    r.TrackFX_Show(tr, fx, 2)
    scp(tr, fx, "FILE0", file)
    scp(tr, fx, "DONE", "")
    r.TrackFX_SetParamNormalized(tr, fx, 3, note / 127)     -- note range start
    r.TrackFX_SetParamNormalized(tr, fx, 4, note / 127)     -- note range end
    r.TrackFX_SetParamNormalized(tr, fx, 2, 0)              -- gain for minimum velocity
    ext(tr, "MPLRS5KMAN_CHILD_INSTR_FXGUID", r.TrackFX_GetFXGUID(tr, fx))
    Sampler.apply_range(tr, fx, file)
  end
  Sampler.range = nil
  ext(tr, "MPLRS5KMAN_CHILD_PARENTGUID", pguid)
  ext(tr, "MPLRS5KMAN_TYPE_REGCHILD", 1)
  ext(tr, "MPLRS5KMAN_NOTE", note)
  ext(tr, "MPLRS5KMAN_VERSION", "4.83")
  ext(tr, "MPLRS5KMAN_TSADD", os.time())
  -- MIDI from the bus (no audio)
  local si = r.CreateTrackSend(bus, tr)
  if si >= 0 then
    r.SetTrackSendInfo_Value(bus, 0, si, "I_SRCCHAN", -1)
    r.SetTrackSendInfo_Value(bus, 0, si, "I_MIDIFLAGS", 0)
  end
  if Drum.forwarder(parent) then Drum.no_midi_up(parent, bus, true) end
  if not in_undo_block then
    r.PreventUIRefresh(-1)
    r.Undo_EndBlock("Drum Rack: new pad " .. Drum.note_name(note) .. " (" .. (move and move.name or Sampler.base(file)) .. ")", -1)
  end
  Drum.cache = nil
  return tr, fx
end

-- "Add Drum Rack": the selected track becomes an (empty) drum rack (RS5k manager opens from its fork)
-- (Sampler.add_drum_rack: the menus are defined before the Drum table)
function Drum.add_rack(track)
  if not track then return end
  r.Undo_BeginBlock()
  Drum.make_parent(track)
  Drum.make_bus(track)
  r.Undo_EndBlock("Add Drum Rack", -1)
  cfg.drum_view = true
end
Sampler.add_drum_rack = Drum.add_rack

-- "Group into drum rack" (an instrument's device menu): as Group into rack makes a rack around a plug-in,
-- this makes the instrument's track a drum rack and moves the instrument onto its first pad (C1). The
-- effects after it stay on the drum rack's track, where they now act on every pad together. An RS5k is a
-- pad as it is (its note range set to the pad); any other instrument gets FXDR Pad Note in front of it.
Drum.PAD_NOTE = "JS:FX Device Rack/fxdr_pad_note"
Drum.FIRST_NOTE = 36
-- the pitch (semitones) an RS5k plays its root note C3 at, as its mode has it; nil: the note doesn't pitch it
function Drum.root_pitch(tr, fx)
  local mode = gcp(tr, fx, "MODE")
  if mode ~= "0" and mode ~= "2" then return nil end
  local P = Simpler.P
  local function semis(p) return tonumber((select(2, r.TrackFX_GetFormattedParamValue(tr, fx, p, "")) or ""):match("[%-%+]?%d+%.?%d*")) end
  local lo = floor(r.TrackFX_GetParamNormalized(tr, fx, P.NOTE_LO) * 127 + 0.5)
  local hi = floor(r.TrackFX_GetParamNormalized(tr, fx, P.NOTE_HI) * 127 + 0.5)
  local p0 = semis(P.PSTART)
  if not p0 then return nil end
  if mode == "2" then return p0 + (60 - lo) end
  local p1 = semis(P.PEND) or p0
  if hi <= lo then return p0 end
  return p0 + (p1 - p0) * (min(max(60, lo), hi) - lo) / (hi - lo)
end
function Drum.group_instrument(tr, d)
  if not (tr and d and d.addr) or d.parent or Drum.scan(tr) then return end
  local guid = r.TrackFX_GetFXGUID(tr, d.addr)
  local rs5k = d.rs5k or (d.full_name or ""):find("ReaSamplOmatic5000", 1, true) ~= nil
  local pitch = rs5k and Drum.root_pitch(tr, d.addr) or nil
  r.Undo_BeginBlock()
  r.PreventUIRefresh(1)
  Drum.add_rack(tr)
  -- (made a drum rack, the track may have the MIDI forwarder first in its chain now -- "Track as MIDI bus":
  -- the instrument is found again by its GUID, or the forwarder went onto the pad and the instrument stayed)
  local addr
  for i = 0, r.TrackFX_GetCount(tr) - 1 do
    if r.TrackFX_GetFXGUID(tr, i) == guid then addr = i break end
  end
  if not addr then
    r.PreventUIRefresh(-1)
    r.Undo_EndBlock("Group into drum rack", -1)
    return
  end
  Drum.add_pad(tr, Drum.FIRST_NOTE, nil, true,
    { src = tr, addr = addr, name = d.name or "Instrument", rs5k = rs5k, pitch = pitch })
  r.PreventUIRefresh(-1)
  r.TrackList_AdjustWindows(false)
  r.Undo_EndBlock("Group into drum rack: " .. (d.name or "instrument"), -1)
  Drum.cache = nil
  cfg.drum_view = true
end
Sampler.group_drum_rack = Drum.group_instrument
Sampler.drum_rack_of = Drum.scan

function Drum.metrics(dev_h)
  local body = dev_h - D.head - 2 * D.pad
  local ph = max(px(30), floor(body / 4))
  local pw = max(px(52), floor(ph * 1.3))
  return ph, pw, body
end

function Drum.width(info, dev_h)
  if Drum.folded[info.guid] then return D.collapsed end
  local _, pw = Drum.metrics(dev_h)
  local w = D.vcol + D.pad + px(14) + D.gap + 4 * pw + D.pad
  if Drum.chains[info.guid] then w = w + D.gap + D.chainw end
  return w
end

-- small square pad button (M / play / S)
function Drum.btn(id, x, y, size, label, on, on_col)
  local hover = inrect(M.x, M.y, x, y, size, size) and (not State.active or State.active.id == id)
  if hover and M.lpress and not State.active then State.active = { id = id } end
  rrect(x, y, size, size, px(2), on and on_col or (hover and C.button_hover or C.button))
  if label == "play" then
    col(on and C.on_text or C.text)
    local cx, cy = x + size / 2, y + size / 2
    gfx.triangle(cx - px(3), cy - px(4), cx - px(3), cy + px(4), cx + px(4), cy)
  else
    text(label, x, y, size, size, on and C.on_text or C.text, 5, 2)
  end
  return hover, hover and M.lrel and State.active and State.active.id == id
end

function Drum.draw(info, x, y, h)
  local pg = info.guid
  local w = Drum.width(info, h)
  local parent = info.parent
  local muted = r.GetMediaTrackInfo_Value(parent, "B_MUTE") >= 0.5
  local name_col = muted and C.faint or C.text

  if Drum.folded[pg] then
    rrect(x, y, w, h, D.round, C.header)
    local cx = x + w / 2
    col(muted and C.field or C.on)
    gfx.circle(cx, y + px(10), px(5), 1, 1)
    local fid = "dfold" .. pg
    local hover = inrect(M.x, M.y, x, y + px(16), w, h - px(16)) and (not State.active or State.active.id == fid)
    if hover and M.lpress and not State.active then State.active = { id = fid } end
    if hover and M.lrel and State.active and State.active.id == fid then Drum.folded[pg] = nil end
    vtext("Drum Rack", cx, y + px(24), h - px(30), name_col, C.header)
    rframe(x, y, w, h, D.round, C.border)
    return w
  end

  -- (selected: its header as a selected device's; a device selected instead takes it)
  Drum.hsel = Drum.hsel or {}
  if next(State.sel) then Drum.hsel = {} end
  local hb = Drum.hsel[pg] and mix(C.header, C.accent, 0.3) or C.header
  rrect(x, y, w, h, D.round, C.rack)
  rrect(x, y, w, D.head, D.round, hb)
  rect(x, y + D.head - D.round, w, D.round, hb)
  -- title bar: activator, manager, name (double-click folds)
  local cy = y + D.head / 2
  local aid = "dact" .. pg
  local ah = inrect(M.x, M.y, x + px(3), cy - px(8), px(16), px(16)) and (not State.active or State.active.id == aid)
  if ah and M.lpress and not State.active then State.active = { id = aid } end
  if ah and M.lrel and State.active and State.active.id == aid then
    r.SetMediaTrackInfo_Value(parent, "B_MUTE", muted and 0 or 1)
    r.Undo_OnStateChangeEx2(0, "Toggle drum rack", 1, -1)
  end
  if ah then State.status = "Drum Rack activator (mutes the drum rack track)" end
  col(muted and C.field or C.on)
  gfx.circle(x + px(11), cy, px(5), 1, 1)
  local wid = "dman" .. pg
  local wh = inrect(M.x, M.y, x + px(22), cy - px(7), px(14), px(14)) and (not State.active or State.active.id == wid)
  -- the fork: lit while RS5k manager is open (and from the click until it is), as a plug-in's
  local man_open = Drum.mpl_open()
  Drum.man_pending = Drum.man_pending or {}
  local pend = Drum.man_pending[pg]
  if pend and (r.time_precise() > pend.until_t or man_open == pend.target) then
    Drum.man_pending[pg] = nil
    pend = nil
  end
  if wh and M.lpress and not State.active then State.active = { id = wid } end
  if wh and M.lrel and State.active and State.active.id == wid then
    Drum.man_pending[pg] = { target = not man_open, until_t = r.time_precise() + 3 }
    if man_open then Drum.close_manager() else Drum.open_manager(parent) end
  end
  if wh then State.status = man_open and "Close RS5k manager" or "Open RS5k manager (load samples, layers, sequencer)" end
  local fx_, fy_, fs = x + px(22), cy - px(7), px(14)
  local lit = (pend and pend.target) or (not pend and man_open) or (State.active and State.active.id == wid)
  if lit then
    rrect(fx_, fy_, fs, fs, px(2), C.accent)
    col(C.accent_text)
  else
    if wh then rframe(fx_, fy_, fs, fs, px(2), mix(C.header, C.text, 0.45)) end
    col(wh and C.text or C.dim)
  end
  Drag.draw_fork_icon(fx_, fy_)
  local _, pname = r.GetSetMediaTrackInfo_String(parent, "P_NAME", "", false)
  text(pname ~= "" and pname or "Drum Rack", x + px(41), y, w - px(45), D.head, name_col, 4, 3)
  -- the header: click selects the drum rack, double-click folds it, right-click: its menu
  if inrect(M.x, M.y, x + px(39), y, w - px(39), D.head) then
    State.status = "Drum Rack - click: select; double-click: fold it with the pad's devices; right-click: menu"
    if M.lpress and M.dbl and not State.active then
      Drum.folded[pg] = true
      State.active = { id = "swallow" }
    elseif M.lpress and not State.active then
      State.sel, State.sel_primary = {}, nil
      Drum.hsel = { [pg] = true }
      State.active = { id = "dhead" .. pg }
    end
    if M.rpress and not State.active and not State.menu_req then State.menu_req = { kind = "drumhead", info = info } end
  end

  local by, bh = y + D.head, h - D.head
  -- view selector column: chain list toggle
  if button("dvc" .. pg, x + px(2), by + px(4), D.vcol - px(3), px(17), "C", Drum.chains[pg]) then
    Drum.chains[pg] = not Drum.chains[pg] or nil
  end
  if inrect(M.x, M.y, x + px(2), by + px(4), D.vcol - px(3), px(17)) then State.status = "Show / hide the chain list" end

  local ph, pw = Drum.metrics(h)
  local gx = x + D.vcol + D.pad + px(14) + D.gap
  local gy = by + D.pad
  local bank = Drum.bank[pg] or 36

  -- pad overview: 32 rows of 4 notes (bottom = note 0), visible area outlined
  local ox, ow, oh = x + D.vcol + D.pad, px(14), 4 * ph
  rrect(ox, gy, ow, oh, px(2), C.field)
  local rowh = oh / 32
  Drum.keep_idle()
  Drum.last = info
  if State.active and State.active.dpad and State.active.dpad.pg == pg and M.lb and not State.active.dpad.moved
    and (abs(M.x - State.active.dpad.x0) > px(5) or abs(M.y - State.active.dpad.y0) > px(5)) then State.active.dpad.moved = true end
  if Drum.is_parent(info.parent) and not Drum.bus_of(info.parent) then
    r.Undo_BeginBlock()
    Drum.make_bus(info.parent)
    r.Undo_EndBlock("Drum Rack: its MIDI bus", -1)
  end
  Drum.secure(info)
  local lit = Drum.glows(info)
  for row = 0, 31 do
    for k = 0, 3 do
      local nn = row * 4 + k
      local cx_, cy_, cw_, ch_ = ox + px(2) + k * (ow - px(4)) / 4, gy + oh - (row + 1) * rowh + 0.5, max(1, (ow - px(4)) / 4 - 1), max(1, rowh - 1)
      if info.pads[nn] then rect(cx_, cy_, cw_, ch_, C.accent, 0.9) end
      -- (a played note lights its cell, a pad or not)
      -- (a sounding pad: the theme's accent, lifted so it shows on any theme's pads)
      if lit[nn] then rect(cx_, cy_, cw_, ch_, mix(C.accent, { 1, 1, 1 }, 0.45), lit[nn]) end
    end
  end
  local vy = gy + oh - (bank / 4 + 4) * rowh
  rframe(ox, vy, ow, 4 * rowh + 1, px(1), C.text)
  local oid = "dov" .. pg
  local oh_ = inrect(M.x, M.y, ox, gy, ow, oh) and (not State.active or State.active.id == oid)
  if oh_ and M.lpress and not State.active then State.active = { id = oid } end
  if State.active and State.active.id == oid and M.lb then
    local row = floor((gy + oh - M.y) / rowh)
    Drum.bank[pg] = clamp((row - 2) * 4, 0, 112)
  end
  if oh_ then State.status = "Pad overview: click or drag to show other pads" end
  if inrect(M.x, M.y, gx, gy, 4 * pw, oh) and M.wheel ~= 0 then
    Drum.bank[pg] = clamp(bank + (M.wheel > 0 and 4 or -4), 0, 112)
    State.wheel_used = true
  end

  -- 4 x 4 pads, lowest note bottom-left
  local selected = Drum.sel[pg]
  for row = 0, 3 do
    for c4 = 0, 3 do
      local n = bank + row * 4 + c4
      local pxx, pyy = gx + c4 * pw, gy + (3 - row) * ph
      local pad = info.pads[n]
      local is_sel = n == selected
      local pid = "pad" .. pg .. n
      local bg = pad and C.header or C.device
      if is_sel then bg = mix(bg, C.accent, 0.35) end
      local hover = inrect(M.x, M.y, pxx + 1, pyy + 1, pw - 2, ph - 2) and (not State.active or State.active.id == pid)
      rrect(pxx + 1, pyy + 1, pw - 2, ph - 2, px(3), hover and shade(bg, 0.06) or bg)
      -- sounding: lit by its level
      if lit[n] then rect(pxx + px(2), pyy + px(2), pw - px(4), ph - px(4), mix(C.accent, { 1, 1, 1 }, 0.45), 0.6 * lit[n]) end
      if is_sel then rframe(pxx + 1, pyy + 1, pw - 2, ph - 2, px(3), C.accent) end
      text(pad and Drum.pad_name(pad) or Drum.note_name(n), pxx + px(4), pyy + px(2), pw - px(8), px(13),
        pad and C.text or C.faint, 0, 2)
      local size = min(px(14), floor((pw - px(10)) / 3))
      local bxx, byy = pxx + px(3), pyy + ph - size - px(3)
      -- the pad's sample as a small waveform
      if pad and pad.file and pad.file ~= "" then
        local wy0, wy1 = pyy + px(15), byy - px(2)
        if wy1 - wy0 >= px(6) then
          Wave.draw(Wave.peaks(pad.file, Wave.cols(pw - px(10), 1)), pxx + px(5), wy0, pw - px(10), wy1 - wy0,
            is_sel and C.text or C.dim, 0.75)
          local ph_ = lit[n] and Drum.playhead(pad.tr, pad.rs, pad.file)
          if ph_ then rect(pxx + px(5) + floor((pw - px(10)) * ph_), wy0, max(1, px(1)), wy1 - wy0, C.text) end
        end
      end
      -- drop an audio file on a pad to load it
      if M.drop and inrect(M.drop.x, M.drop.y, pxx, pyy, pw, ph) and M.drop.slices and pad and pad.rs then
        -- ctrl+shift drop from the browser: one slice per pad, from this pad upwards
        -- (one undo step; empty pads on the way are made like RS5k manager makes them)
        local sl, file, pads, parent, n0 = M.drop.slices, M.drop.file, info.pads, info.parent, n
        local pitch = Sampler.range and Sampler.range.pitch
        queue("Drum Rack: slices to pads", function()
          local done = 0
          for k = 1, #sl - 1 do
            local note = n0 + k - 1
            if note > 127 then break end
            local pk = pads[note]
            -- (each slice at the preview's pitch: its part is set below)
            Sampler.range = pitch and { file, 0, 1, pitch = pitch } or nil
            local t_, rs_
            if pk and pk.rs then
              t_, rs_ = pk.tr, pk.rs
              Sampler.set(t_, rs_, file, false)
            else t_, rs_ = Drum.add_pad(parent, note, file, true) end
            if not (t_ and rs_ and rs_ >= 0) then break end
            r.TrackFX_SetParamNormalized(t_, rs_, 13, sl[k])
            r.TrackFX_SetParamNormalized(t_, rs_, 14, sl[k + 1])
            done = done + 1
          end
          Drum.cache = nil
          if done < #sl - 1 then
            Op.stop(done .. " of " .. (#sl - 1) .. " slices placed: " .. (n0 + done > 127 and
              ("the last pad is " .. Drum.note_name(127) .. " (note 127).") or "a pad could not be loaded."))
          end
        end)
        Drum.sel[pg] = n
        M.drop = nil
      end
      if M.drop and inrect(M.drop.x, M.drop.y, pxx, pyy, pw, ph) then
        if pad and pad.rs then
          Sampler.set(pad.tr, pad.rs, M.drop.file)
        else
          Drum.add_pad(info.parent, n, M.drop.file)     -- an empty pad: a new one (RS5k manager's way)
        end
        Drum.sel[pg] = n
        M.drop = nil
      end
      local over_btn = false
      if pad and ph >= px(34) then
        local m_on = r.GetMediaTrackInfo_Value(pad.tr, "B_MUTE") >= 0.5
        local h1, c1 = Drum.btn("pm" .. pg .. n, bxx, byy, size, "M", m_on, C.on)
        if c1 then
          r.SetMediaTrackInfo_Value(pad.tr, "B_MUTE", m_on and 0 or 1)
          r.Undo_OnStateChangeEx2(0, "Mute pad", 1, -1)
        end
        local h2 = Drum.btn("pp" .. pg .. n, bxx + size + px(2), byy, size, "play", State.active and State.active.id == "pp" .. pg .. n, C.accent)
        if h2 and M.lpress then
          -- (the pad's sampler view follows the note: Simpler.note)
          if Drum.live_note(info, n, true) then
            Drum.held = { info = info, n = n }
            Simpler.note(pad.tr, n, true, true)
          elseif Drum.audition(pad.tr, n) then
            Simpler.note_held(pad.tr, n, 1)
          else
            Drum.vkb = n
            r.StuffMIDIMessage(0, 0x90, n, 100)
          end
        end
        if State.active and State.active.id == "pp" .. pg .. n and M.lrel then
          if Drum.held and Drum.held.n == n then
            Drum.live_note(info, n, false)
            Drum.held = nil
            Simpler.note(pad.tr, n, false, true)
          end
          if Drum.vkb == n then
            Drum.vkb = nil
            r.StuffMIDIMessage(0, 0x80, n, 0)
          end
        end
        local s_on = r.GetMediaTrackInfo_Value(pad.tr, "I_SOLO") > 0
        local h3, c3 = Drum.btn("ps" .. pg .. n, bxx + 2 * (size + px(2)), byy, size, "S", s_on, C.solo)
        if c3 then
          r.CSurf_OnSoloChange(pad.tr, s_on and 0 or 1)
          r.Undo_OnStateChangeEx2(0, "Solo pad", 1, -1)
        end
        over_btn = h1 or h2 or h3
        if h1 then State.status = "Mute pad" elseif h2 then
          State.status = "Preview pad (plays " .. Drum.note_name(n) .. ")"
        elseif h3 then State.status = "Solo pad" end
      end
      -- (a pad being dragged: dropped on this one, it moves here)
      local dragging = State.active and State.active.dpad and State.active.dpad.pg == pg and State.active.dpad.moved
      if dragging and inrect(M.x, M.y, pxx + 1, pyy + 1, pw - 2, ph - 2) then
        rframe(pxx + 1, pyy + 1, pw - 2, ph - 2, px(3), C.text)
        if M.lrel and State.active.dpad.n ~= n then Drum.move_pad(info, State.active.dpad.n, n) end
      end
      if hover and not over_btn then
        if M.lpress and not State.active then
          State.active = { id = pid, dpad = pad and { pg = pg, n = n, x0 = M.x, y0 = M.y } or nil }
          Drum.sel[pg] = n
        end
        State.status = (pad and (Drum.pad_name(pad) .. "  -  ") or "Empty pad  -  ") .. Drum.note_name(n) .. " (note " .. n .. ")"
          .. (pad and "  -  drag to move it; Ctrl+R: rename" or "")
        if M.rpress and not State.active then State.menu_req = { kind = "pad", info = info, note = n } end
      end
    end
  end

  -- chain list: one row per pad
  if Drum.chains[pg] then
    local cx = gx + 4 * pw + D.gap
    local cw, rh = D.chainw, D.rowh
    rrect(cx, gy, cw, oh, D.round, C.device)
    text("Chains", cx + px(6), gy, cw - px(12), rh, C.dim, 4, 2)
    text("Choke", cx + cw - px(4) - px(34) - px(4) - px(52) - px(4) - px(24) - px(10), gy, px(44), rh, C.dim, 5, 2)
    local visible = max(1, floor((oh - rh) / rh))
    Drum.cscroll = clamp(Drum.cscroll or 0, 0, max(0, #info.notes - visible))
    if M.wheel ~= 0 and inrect(M.x, M.y, cx, gy, cw, oh) then
      Drum.cscroll = clamp(Drum.cscroll + (M.wheel > 0 and -1 or 1), 0, max(0, #info.notes - visible))
      State.wheel_used = true
    end
    for i = 1 + Drum.cscroll, min(#info.notes, Drum.cscroll + visible) do
      local n = info.notes[#info.notes - i + 1]          -- (the highest note at the top, the lowest at the bottom)
      local pad = info.pads[n]
      local ry = gy + rh + (i - 1 - Drum.cscroll) * rh
      if n == selected then rect(cx + 1, ry, cw - 2, rh, mix(C.device, C.accent, 0.25)) end
      local track = pad.tr
      local m_on = r.GetMediaTrackInfo_Value(track, "B_MUTE") >= 0.5
      local ax, ay, as = cx + px(5), ry + floor((rh - px(12)) / 2), px(12)
      local mh = inrect(M.x, M.y, ax, ay, as, as) or (State.active and State.active.id == "paint" and inrect(M.x, M.y, ax, ry, as, rh))
      Drag.paint("dcm" .. pg .. n, mh and (not State.active or State.active.id == "paint"), not m_on, function(v)
        r.SetMediaTrackInfo_Value(track, "B_MUTE", v and 0 or 1)
      end, "Pad activator", 1)
      Drum.btn("dcm" .. pg .. n, ax, ay, as, "", Drag.paint_value("dcm" .. pg .. n, not m_on), C.on)
      if mh then State.status = "Pad activator (drag across rows to switch several)" end
      local pxr = cx + cw - px(4) - px(34)
      local vx = pxr - px(4) - px(52)
      -- choke group
      local chx = vx - px(4) - px(24)
      local chv = Drum.get_choke(info, n)
      if button("dck" .. pg .. n, chx, ry + px(3), px(24), rh - px(6), chv > 0 and tostring(chv) or "-", chv > 0) then
        State.menu_req = { kind = "choke", info = info, note = n }
      end
      if inrect(M.x, M.y, chx, ry, px(24), rh) then
        State.status = "Choke group" .. (chv > 0 and (" " .. chv) or ": none") .. " - pads in the same group cut each other off"
      end
      local nx_ = chx - px(4) - px(30)
      local db = 20 * math.log(max(1e-6, r.GetMediaTrackInfo_Value(track, "D_VOL")), 10)
      local vl = db <= -69.95 and "-inf" or string.format("%.1f", db)
      local vh = hbar(track, "dcv" .. pg .. n, vx, ry + px(3), px(52), rh - px(6), (clamp(db, -70, 6) + 70) / 76, vl, false,
        function(new_value, commit)
          if new_value then
            local d2 = new_value * 76 - 70
            r.SetMediaTrackInfo_Value(track, "D_VOL", d2 <= -69.95 and 0 or 10 ^ (d2 / 20))
          end
          if commit then r.Undo_OnStateChangeEx2(0, "Pad volume", 1, -1) end
        end, 70 / 76)
      local pan = r.GetMediaTrackInfo_Value(track, "D_PAN")
      local pl = abs(pan) < 0.005 and "C" or (string.format("%d", floor(abs(pan) * 50 + 0.5)) .. (pan < 0 and "L" or "R"))
      local phv = hbar(track, "dcp" .. pg .. n, pxr, ry + px(3), px(34), rh - px(6), (pan + 1) / 2, pl, true,
        function(new_value, commit)
          if new_value then r.SetMediaTrackInfo_Value(track, "D_PAN", new_value * 2 - 1) end
          if commit then r.Undo_OnStateChangeEx2(0, "Pad pan", 1, -1) end
        end, 0.5)
      text(Drum.note_name(n), nx_, ry, px(30), rh, C.dim, 5, 2)
      local lx = ax + as + px(5)
      text(Drum.pad_name(pad), lx, ry, nx_ - lx - px(2), rh, m_on and C.faint or C.text, 4, 2)
      if inrect(M.x, M.y, lx, ry, nx_ - lx, rh) and not (State.active and State.active.dpad and State.active.dpad.moved) then
        State.status = Drum.pad_name(pad) .. " (" .. Drum.note_name(n) .. ")  -  drag onto another pad or row to move it; Ctrl+R: rename"
      end
      if inrect(M.x, M.y, lx, ry, nx_ - lx, rh) and M.lpress and not State.active then
        State.active = { id = "dcr" .. pg .. n, dpad = { pg = pg, n = n, x0 = M.x, y0 = M.y } }
        Drum.sel[pg] = n
      end
      -- (a pad being dragged, dropped on this row: it moves to this row's note)
      if State.active and State.active.dpad and State.active.dpad.pg == pg and State.active.dpad.moved and inrect(M.x, M.y, cx, ry, cw, rh) then
        rframe(cx + 1, ry, cw - 2, rh, px(2), C.text)
        if M.lrel and State.active.dpad.n ~= n then Drum.move_pad(info, State.active.dpad.n, n) end
      end
      if vh then State.status = "Pad volume " .. vl .. " dB" elseif phv then State.status = "Pad pan " .. pl end
    end
  end

  -- the pad being dragged: its name with the mouse
  if State.active and State.active.dpad and State.active.dpad.pg == pg and State.active.dpad.moved and info.pads[State.active.dpad.n] then
    gfx.setfont(1)
    local name = Drum.pad_name(info.pads[State.active.dpad.n])
    local tw = gfx.measurestr(name) + px(12)
    rrect(M.x + px(10), M.y + px(6), tw, px(18), px(3), mix(C.header, C.accent, 0.35))
    text(name, M.x + px(10), M.y + px(6), tw, px(18), C.text, 5, 2)
    State.status = "Move " .. name .. ": drop it on a pad or a chain row (a pad there swaps places)"
    Drag.live = true
  end
  if inrect(M.x, M.y, x, y, w, h) and M.lpress and not State.active then State.active = { id = "drumbody" } end
  if not Drum.grouped then rframe(x, y, w, h, D.round, C.border) end
  return w
end

-- the Drum Rack's header
function Menu.drum_head(info)
  local open = Drum.mpl_open()
  popup({
    { open and "Close RS5k manager" or "Open RS5k manager", function()
        if open then Drum.close_manager() else Drum.open_manager(info.parent) end
      end },
    { "Rename drum rack…", function()
        local _, cur = r.GetSetMediaTrackInfo_String(info.parent, "P_NAME", "", false)
        local ok, v = Modal.inputs("Drum Rack", 1, "Name:,extrawidth=120", cur)
        if ok then
          r.GetSetMediaTrackInfo_String(info.parent, "P_NAME", v, true)
          r.Undo_OnStateChangeEx2(0, "Rename drum rack", 1, -1)
        end
      end },
    { "Fold (with the pad's devices)", function() Drum.folded[info.guid] = true end },
    "-",
    { "Pads play at their notes' pitch (else each its sample as set)", function()
        Drum.set_pads_by_note(info, not Drum.pads_by_note(info.parent))
      end, checked = Drum.pads_by_note(info.parent) },
  })
end

-- every pad pitched by its note (on: a pad on C1 plays two octaves under the sample as set) or as set (off):
-- a sampler on one key moves its root by the note's distance from C3, an instrument's FXDR Pad Note sends
-- the pad's own note instead of middle C
function Drum.set_pads_by_note(info, on)
  if Drum.pads_by_note(info.parent) == on then return end
  r.Undo_BeginBlock()
  r.GetSetMediaTrackInfo_String(info.parent, "P_EXT:FXDR_PADS_BY_NOTE", on and "1" or "", true)
  local P = Simpler.P
  for n, pad in pairs(info.pads) do
    if pad.rs and gcp(pad.tr, pad.rs, "MODE") == "2" then
      local lo = floor(r.TrackFX_GetParamNormalized(pad.tr, pad.rs, P.NOTE_LO) * 127 + 0.5)
      local hi = floor(r.TrackFX_GetParamNormalized(pad.tr, pad.rs, P.NOTE_HI) * 127 + 0.5)
      local cur = tonumber((select(2, r.TrackFX_GetFormattedParamValue(pad.tr, pad.rs, P.PSTART, "")) or ""):match("[%-%+]?%d+%.?%d*"))
      if lo == hi and cur then Simpler.set_units(pad.tr, { addr = pad.rs }, P.PSTART, cur + (on and 1 or -1) * (lo - 60)) end
    end
    for i = 0, r.TrackFX_GetCount(pad.tr) - 1 do
      if select(2, r.TrackFX_GetFXName(pad.tr, i, "")):find("FXDR Pad Note", 1, true) then
        r.TrackFX_SetParam(pad.tr, i, 1, on and n or 60)
      end
    end
  end
  r.Undo_EndBlock(on and "Drum rack: pads play at their notes' pitch" or "Drum rack: pads play their samples as set", -1)
  Drum.cache = nil
end

function Menu.pad(info, n)
  local pad = info.pads[n]
  local items = {
    { "Open RS5k manager", function() Drum.open_manager(info.parent) end },
  }
  if pad then
    items[#items + 1] = "-"
    items[#items + 1] = { "Rename pad…\tCtrl+R", function() Drum.rename_pad(info, n) end }
    items[#items + 1] = { "Select pad track", function() r.SetOnlyTrackSelected(pad.tr) end }
    local cg = Drum.get_choke(info, n)
    local sub = { { "None", function() Drum.set_choke(info, n, 0) end, checked = cg == 0 } }
    for g = 1, 16 do sub[#sub + 1] = { "Group " .. g, function() Drum.set_choke(info, n, g) end, checked = cg == g } end
    items[#items + 1] = { "Choke group" .. (cg > 0 and (" (" .. cg .. ")") or ""), nil, sub = sub }
    if pad.rs then
      items[#items + 1] = { "Load sample…", function() Sampler.browse(pad.tr, pad.rs) end }
      items[#items + 1] = { "Next sample in folder", function() Sampler.step(pad.tr, pad.rs, 1) end }
      items[#items + 1] = { "Previous sample in folder", function() Sampler.step(pad.tr, pad.rs, -1) end }
    end
    items[#items + 1] = { "Show RS5k window", function()
      for i = 0, r.TrackFX_GetCount(pad.tr) - 1 do
        local _, name = r.TrackFX_GetFXName(pad.tr, i, "")
        if name:find("ReaSamplOmatic5000", 1, true) or name:find("RS5K", 1, true) then
          r.TrackFX_Show(pad.tr, i, 3)
          break
        end
      end
    end }
  end
  popup(items)
end

-- RS5k parameter indices (stable across versions)
Simpler.P = { VOL = 0, PAN = 1, NOTE_LO = 3, NOTE_HI = 4, VOICES = 8, ATTACK = 9, RELEASE = 10, OBEY = 11, LOOP = 12,
  START = 13, ENDP = 14, PITCH = 15, PSTART = 5, PEND = 6 }

function Simpler.key(d) return "P_EXT:FXDRSL" .. d.guid:gsub("[{}]", "") end

function Simpler.state(tr, d)
  local state = Simpler.st[d.guid]
  if state then return state end
  state = { by = 1, sens = 50, div = 2, reg = 8, man = {} }
  local ok, str = r.GetSetMediaTrackInfo_String(tr, Simpler.key(d), "", false)
  if ok and str ~= "" then
    for k, v in str:gmatch("(%w+)=([^;]*)") do
      if k == "mode" then
        state.mode = v
      elseif k == "by" then
        state.by = tonumber(v) or 1
      elseif k == "sens" then
        state.sens = tonumber(v) or 50
      elseif k == "div" then
        state.div = tonumber(v) or 2
      elseif k == "reg" then
        state.reg = tonumber(v) or 8
      elseif k == "man" then
        for p in v:gmatch("[%d%.]+") do state.man[#state.man + 1] = tonumber(p) end
      elseif k == "pv" then
        state.prev = v
      elseif k == "ck" then
        state.choke = v ~= "0"
      elseif k == "kc" or k == "ko" then
        local f = {}
        for x in (v .. ","):gmatch("([^,]*),") do f[#f + 1] = tonumber(x) end
        if f[1] and f[2] then state[k] = { att = f[1], rel = f[2], loop = f[3], voices = f[4], ps = f[5] } end
      end
    end
  end
  -- (a 1-Shot from before it followed the keys -- RS5k's mode that ignores the note: pitched by them now)
  if state.mode == "oneshot" and gcp(tr, d.addr, "MODE") == "1" then Simpler.key_root(tr, d) end
  if not state.mode then
    local mode = tonumber(gcp(tr, d.addr, "MODE") or "") or 2
    local obey = r.TrackFX_GetParamNormalized(tr, d.addr, Simpler.P.OBEY) >= 0.5
    state.mode = (mode == 1 and not obey) and "oneshot" or "classic"
    -- (read off RS5k, not chosen: its settings aren't kept as the mode's own when it is left)
    state.auto = true
    -- a new, empty sampler starts as 1-Shot is: one voice, following the keys
    if state.mode == "oneshot" and (Sampler.file(tr, d.addr) or "") == "" then
      Simpler.set_units(tr, d, Simpler.P.VOICES, 1)
      Simpler.key_root(tr, d)
      state.auto = nil
      Simpler.st[d.guid] = state
      Simpler.save(tr, d, state)
    end
  end
  Simpler.st[d.guid] = state
  return state
end

function Simpler.save(tr, d, state)
  local man = {}
  for i, p in ipairs(state.man) do man[i] = string.format("%.5f", p) end
  local function keep(k)
    local v = state[k]
    local function n(x) return x and ("%.6f"):format(x) or "" end
    return v and (";%s=%s,%s,%s,%s,%s"):format(k, n(v.att), n(v.rel), v.loop and tostring(v.loop) or "", n(v.voices), n(v.ps)) or ""
  end
  r.GetSetMediaTrackInfo_String(tr, Simpler.key(d), ("mode=%s;by=%d;sens=%d;div=%d;reg=%d;man=%s"):format(
    state.mode, state.by, state.sens, state.div, state.reg, table.concat(man, ",")) .. (state.prev and (";pv=" .. state.prev) or "")
    .. (state.choke == false and ";ck=0" or "")
    .. keep("kc") .. keep("ko"), true)
  Simpler.slcache = {}
end

-- Classic and 1-Shot share RS5k's attack and release (1-Shot: its fade in / out), its loop switch and its
-- voices (1-Shot: one, as Ableton's -- a note played again cuts the last): each mode keeps its own (kc, ko),
-- put back when it is chosen again. Slice changes nothing in RS5k: leaving
-- it, the settings are the mode it came from (prev).
function Simpler.set_mode(tr, d, state, mode)
  local P = Simpler.P
  local function norm(p) return r.TrackFX_GetParamNormalized(tr, d.addr, p) end
  local function set(p, v) r.TrackFX_SetParamNormalized(tr, d.addr, p, v) end
  local left = state.mode == "slice" and state.prev or state.mode
  -- (notes of another mode, played or still queued: no playheads here)
  Simpler.notes[r.GetTrackGUID(tr)], Simpler.polled[r.GetTrackGUID(tr)] = nil, nil
  if left == "classic" then
    state.kc = { att = norm(P.ATTACK), rel = norm(P.RELEASE), loop = norm(P.LOOP) >= 0.5 and 1 or 0, voices = norm(P.VOICES),
      ps = norm(P.PSTART) }
  elseif left == "oneshot" then state.ko = { att = norm(P.ATTACK), rel = norm(P.RELEASE), voices = not state.auto and norm(P.VOICES) or nil } end
  state.auto = nil
  if mode == "slice" then
    if state.mode ~= "slice" then state.prev = state.mode end
    state.mode = "slice"
    Simpler.save(tr, d, state)
    return
  end
  state.mode = mode
  if mode == "classic" then
    scp(tr, d.addr, "MODE", 2)
    set(P.OBEY, 1)
    local k = state.kc
    if k then
      set(P.ATTACK, k.att)
      set(P.RELEASE, k.rel)
      set(P.LOOP, k.loop or 0)
    end
    -- (its own root back: 1-Shot's is C3)
    if k and k.ps then set(P.PSTART, k.ps) end
    -- (on one key -- a drum rack's pad -- it plays the sample as set there, as 1-Shot does: a root kept from a
    -- whole keyboard would play the pad octaves off)
    local lo = floor(norm(P.NOTE_LO) * 127 + 0.5)
    if lo == floor(norm(P.NOTE_HI) * 127 + 0.5) then Simpler.set_units(tr, d, P.PSTART, Simpler.root_pitch(tr, lo, lo)) end
    -- (voices: Classic's own, else RS5k's 8 -- not 1-Shot's one)
    if k and k.voices then
      set(P.VOICES, k.voices)
    elseif left == "oneshot" then
      Simpler.set_units(tr, d, P.VOICES, 8)
    end
  elseif mode == "oneshot" then
    -- (pitched by the key, as Classic: Simpler.key_root)
    Simpler.key_root(tr, d)
    set(P.OBEY, 0)
    set(P.LOOP, 0)
    -- (the first time: no fades, the whole region plays)
    local k = state.ko or { att = 0, rel = 0 }
    set(P.ATTACK, k.att)
    set(P.RELEASE, k.rel)
    if k.voices then set(P.VOICES, k.voices) else Simpler.set_units(tr, d, P.VOICES, 1) end
  end
  Simpler.save(tr, d, state)
  r.Undo_OnStateChangeEx2(0, "Sampler mode", 2, -1)
end

-- 1-Shot follows the keys as Ableton's Simpler does (Warp off): C3 plays the sample at its own pitch; a
-- sampler that takes one key only (a drum rack's pad) plays it so on that key -- a pad sends C3 to its Simpler.
-- RS5k's note-pitched mode: a note n plays at "pitch for start note" + n - the range's low note (semitones).
function Simpler.key_root(tr, d)
  local P = Simpler.P
  scp(tr, d.addr, "MODE", 2)
  local lo = floor(r.TrackFX_GetParamNormalized(tr, d.addr, P.NOTE_LO) * 127 + 0.5)
  local hi = floor(r.TrackFX_GetParamNormalized(tr, d.addr, P.NOTE_HI) * 127 + 0.5)
  Simpler.set_units(tr, d, P.PSTART, Simpler.root_pitch(tr, lo, hi))
end
-- the pitch for the range's start note: C3 plays the sample as set, so lo - 60; a sampler on one key only (a drum
-- rack's pad) plays the sample as set on that key (0) -- unless its drum rack pitches its pads by their notes
function Simpler.root_pitch(tr, lo, hi)
  if lo ~= hi then return lo - 60 end
  local parent = Drum.parent_of(tr)
  if parent and Drum.pads_by_note(parent) then return lo - 60 end
  return 0
end

-- a sample loaded into a 1-Shot still in RS5k's mode that ignores the note: following the keys
function Sampler.on_load(tr, addr)
  local g = r.TrackFX_GetFXGUID(tr, addr)
  local s = g and Simpler.st[g]
  if s and s.mode == "oneshot" and gcp(tr, addr, "MODE") == "1" then Simpler.key_root(tr, { guid = g, addr = addr }) end
end

-- 1-Shot's fades (fade in, fade out: RS5k's attack and release), for slices: they play as one-shots
function Simpler.oneshot_fades(tr, d, state)
  local P = Simpler.P
  if state.mode == "oneshot" or (state.mode == "slice" and state.prev == "oneshot") then
    return r.TrackFX_GetParamNormalized(tr, d.addr, P.ATTACK), r.TrackFX_GetParamNormalized(tr, d.addr, P.RELEASE)
  end
  return state.ko and state.ko.att or 0, state.ko and state.ko.rel or 0
end

-- onset detection on a fine peak envelope: a sharp rise above the recent minimum
function Simpler.transients(pk, len, sens, s0, s1)
  local n = #pk
  if n < 8 then return {} end
  local env = {}
  -- peak-hold with ~25 ms release so low notes don't dip at every zero crossing
  local rel = math.exp(-len / (n * 0.025))
  local hold = 0
  for i = 1, n do
    hold = max(pk[i], hold * rel)
    env[i] = 20 * math.log(max(hold, 1e-5), 10)
  end
  local rise = 3 + (100 - sens) / 100 * 15            -- dB needed: 3 (sensitive) .. 18 (strict)
  local gate = -48 + (100 - sens) / 100 * 18          -- ignore rises in near-silence
  local look = max(1, floor(n * 0.012 / len))         -- compare with the last ~12 ms
  local gap = max(1, floor(n * 0.045 / len))          -- at least ~45 ms between slices
  local out, last = {}, -gap
  local i0, i1 = max(look + 1, floor(s0 * n) + 1), min(n, floor(s1 * n))
  for i = i0, i1 do
    local lo = math.huge
    for k = i - look, i - 1 do
      if env[k] < lo then lo = env[k] end
    end
    if env[i] - lo >= rise and env[i] > gate and i - last >= gap then
      out[#out + 1] = (i - 1 - floor(look / 2)) / n
      last = i
    end
  end
  return out
end

-- a middle-press on a zoomed-in sample display (as drawn last frame) pans it, not the rack
function Simpler.pan_at(x, y)
  for _, zone in ipairs(Simpler.zones) do
    if inrect(x, y, zone[1], zone[2], zone[3], zone[4]) then
      State.active = { id = "smpan" .. zone[5], x0 = x, middle = true }
      return true
    end
  end
  return false
end

-- Alt while moving the sample's start: the transient nearest to v (0..1 of the file), started from the
-- last zero crossing before its sound -- the sample begins on silence, without a click. v when there is none.
function Simpler.snap_start(path, v, sens)
  local fine = Wave.peaks(path, 4000)
  if not (fine and fine.hi and fine.len > 0) then return v end
  local key = path .. "|" .. (sens or 50)
  local list = Simpler.tcache[key]
  if not list then
    list = Simpler.transients(fine, fine.len, sens or 50, 0, 1)
    Simpler.tcache[key] = list
  end
  local best
  for _, p in ipairs(list) do
    if not best or abs(p - v) < abs(best - v) then best = p end
  end
  return best and Simpler.zero_before(path, best, fine.len) or v
end
-- where the sound of the transient at p (0..1 of a file len s long) begins, back to the zero crossing
-- before it: the first sample from 5 ms before p on that reaches a tenth of the loudest around it, then
-- the last sign change at or before that sample (its quieter side)
function Simpler.zero_before(path, p, len)
  local key = path .. "|" .. p
  if Simpler.zcache[key] then return Simpler.zcache[key] end
  local out = p
  local src = r.PCM_Source_CreateFromFile(path)
  local sr = src and r.GetMediaSourceSampleRate(src) or 0
  if sr > 0 then
    local nch = max(1, r.GetMediaSourceNumChannels(src) or 1)
    local time = p * len
    local t0 = max(0, time - 0.03)
    local n = floor((min(len, time + 0.03) - t0) * sr)
    local buf = r.new_array(max(1, n) * nch * 2)
    -- (peaks at the full rate are the samples themselves: every channel's, summed)
    local got = n > 2 and floor(r.PCM_Source_GetPeaks(src, sr, t0, nch, n, 0, buf) or 0) & 0xFFFFF or 0
    local samples, x, loud = buf.table(), {}, 0
    for i = 1, got do
      local v = 0
      for ch = 1, nch do v = v + (samples[(i - 1) * nch + ch] + samples[got * nch + (i - 1) * nch + ch]) / 2 end
      x[i] = v
      if abs(v) > loud then loud = abs(v) end
    end
    local on
    for i = max(1, floor((time - t0 - 0.005) * sr) + 1), got do
      if abs(x[i]) >= loud * 0.1 and loud > 0 then
        on = i
        break
      end
    end
    for i = on or 0, 2, -1 do
      if x[i] == 0 or (x[i] > 0) ~= (x[i - 1] > 0) then
        local z = abs(x[i - 1]) < abs(x[i]) and i - 1 or i
        out = (t0 + (z - 1) / sr) / len
        break
      end
    end
  end
  if src then r.PCM_Source_Destroy(src) end
  Simpler.zcache[key] = out
  return out
end

-- slice positions (0..1 within the whole file), always starting at the sample start
function Simpler.slices(tr, d, state, path, s0, s1)
  local number, den = r.TimeMap_GetTimeSigAtTime(0, r.GetCursorPosition())
  local key = table.concat({ path, state.by, state.sens, state.div, state.reg, table.concat(state.man, ","), string.format("%.4f%.4f", s0, s1), number, den,
    r.Master_GetTempo() }, "|")
  local cached = Simpler.slcache[d.guid]
  if cached and cached.key == key then return cached.list end
  local list = { s0 }
  local fine = Wave.peaks(path, 4000)
  local len = fine and fine.len or 1
  if state.by == 1 and fine then
    for _, p in ipairs(Simpler.transients(fine, len, state.sens, s0, s1)) do
      if p > list[#list] + 0.002 and p < s1 then list[#list + 1] = p end
    end
  elseif state.by == 2 then
    -- (the bar of the time signature at the edit cursor)
    local qn_bar = (number and den and number > 0 and den > 0) and number * 4 / den or 4
    local step = 60 / r.Master_GetTempo() * qn_bar * Simpler.DIVS[state.div][2] / len
    local p = s0 + step
    while p < s1 - step * 0.25 and #list < 128 do
      list[#list + 1] = p
      p = p + step
    end
  elseif state.by == 3 then
    for k = 1, state.reg - 1 do list[#list + 1] = s0 + (s1 - s0) * k / state.reg end
  else
    local man = {}
    for _, p in ipairs(state.man) do
      if p > s0 and p < s1 then man[#man + 1] = p end
    end
    table.sort(man)
    for _, p in ipairs(man) do list[#list + 1] = p end
  end
  while #list > 64 do table.remove(list) end
  if state.by == 1 and not (fine and #fine > 0) then return list end     -- (the peaks are still being built)
  Simpler.slcache[d.guid] = { key = key, list = list }
  return list
end

-- Slice to Drum Rack (as Ableton's): the track becomes a drum rack with a pad per slice from C1 up -- each a
-- one-shot RS5k on its part of the sample, with 1-Shot's fades and the sampler's volume / pan / transpose --
-- and the sampler goes. The slices share a choke group: one sounds at a time, played again it starts over.
-- A pad already on a note takes its slice. Called in an undo block (queue).
function Op.slice_to_drum(tr, guid, list, s1)
  local d = Op.node(tr, guid)
  if not d then return end
  -- (a sampler in Slice mode: its container goes with it)
  local wrap = d.parent and d.parent.slicer_src == d and d.parent.guid
  local path = Sampler.file(tr, d.addr)
  if not path or path == "" or #list == 0 then return end
  local P = Simpler.P
  local keep = {}
  for _, p in ipairs({ P.VOL, P.PAN, P.PITCH }) do keep[p] = r.TrackFX_GetParamNormalized(tr, d.addr, p) end
  keep[P.ATTACK], keep[P.RELEASE] = Simpler.oneshot_fades(tr, d, Simpler.state(tr, d))
  Drum.make_parent(tr)
  Drum.make_bus(tr)
  Drum.cache = nil
  local info = Drum.scan(tr)
  local notes = {}
  for i, slice_pos in ipairs(list) do
    local note = 35 + i
    if note > 127 then break end
    local pad = info and info.pads[note]
    local t_, rs_
    if pad and pad.rs then
      t_, rs_ = pad.tr, pad.rs
      Sampler.set(t_, rs_, path, false)
    else t_, rs_ = Drum.add_pad(tr, note, path, true) end
    if t_ and rs_ and rs_ >= 0 then
      scp(t_, rs_, "MODE", 1)
      r.TrackFX_SetParamNormalized(t_, rs_, P.START, slice_pos)
      r.TrackFX_SetParamNormalized(t_, rs_, P.ENDP, list[i + 1] or s1)
      r.TrackFX_SetParamNormalized(t_, rs_, P.LOOP, 0)
      r.TrackFX_SetParamNormalized(t_, rs_, P.OBEY, 1)       -- (a choke is a note-off)
      for k, v in pairs(keep) do r.TrackFX_SetParamNormalized(t_, rs_, k, v) end
      r.GetSetMediaTrackInfo_String(t_, "P_NAME", "Slice " .. i .. " (" .. Drum.note_name(note) .. ")", true)
      notes[#notes + 1] = note
    end
  end
  if wrap then
    r.GetSetMediaTrackInfo_String(tr, Simpler.slicer_key(wrap), "", true)
    Op.delete(tr, wrap)
  else Op.delete(tr, guid) end
  Drum.cache = nil
  info = Drum.scan(tr)
  -- the choke group: the first one no other note of this drum rack uses
  local src, ci = Drum.choke_fx(info, true)
  if ci then
    local used = {}
    for n = 0, 127 do used[floor(r.TrackFX_GetParam(src, ci, n) + 0.5)] = true end
    local g = 1
    while used[g] and g < 16 do g = g + 1 end
    for _, n in ipairs(notes) do r.TrackFX_SetParam(src, ci, n, g) end
  end
  Drum.cache, Drum.chokec = nil, nil
  return #notes
end

-- Slice mode, playable: the sampler goes into a container (marked on the track: P_EXT:FXDRSLC<container>
-- = the sampler's GUID), bypassed there -- it keeps the sample, the region, the slicing and the settings,
-- and the rack shows the container as it (read_node) -- followed by a choke group and an RS5k per slice:
-- one-shots from C1 up with the sampler's volume / pan / transpose and 1-Shot's fades. Choke (the default,
-- as Ableton's Mono slicing): one slice at a time, played again it starts over; off: they overlap, each to
-- its end. The choke group is REAPER's own MIDI Choke Group JSFX, so the slices play as they should in a
-- REAPER without this rack (MIDI channel 1). Leaving Slice mode takes the sampler out again. Called in an
-- undo block (queue).
Simpler.CHOKE = "JS:midi/midi_choke_group"
function Simpler.slicer_key(guid) return "P_EXT:FXDRSLC" .. guid:gsub("[{}]", "") end
function Op.to_slicer(tr, guid)
  local d = Op.node(tr, guid)
  if not d or not d.rs5k or d.slicer_src or (d.parent and d.parent.slicer_src) then return end
  if Simpler.state(tr, d).mode ~= "slice" then return end     -- (left Slice mode before this ran)
  local R = Op.add(tr, "Container", d.parent and d.parent.guid, d.pos, true)
  if not R then Op.stop("Could not create a container (REAPER 7 is required).") end
  Op.set(tr, R, "renamed_name", Sampler.base(Sampler.file(tr, d.addr) or "") .. " (slices)")
  r.GetSetMediaTrackInfo_String(tr, Simpler.slicer_key(R), guid, true)
  Op.move(tr, guid, R, 0)
  local src = Op.node(tr, guid)
  if src then r.TrackFX_SetEnabled(tr, src.addr, false) end
  Op.add(tr, Simpler.CHOKE, R, 1, true)
  Simpler.sync_slicer(tr, R)
  return R
end
function Op.from_slicer(tr, R_guid)
  local R = Op.node(tr, R_guid)
  local src = R and R.slicer_src
  if not src then return end
  local src_guid, on = src.guid, R.enabled ~= false
  r.GetSetMediaTrackInfo_String(tr, Simpler.slicer_key(R_guid), "", true)
  Op.move(tr, src_guid, R.parent and R.parent.guid, R.pos)
  local d = Op.node(tr, src_guid)
  if d then r.TrackFX_SetEnabled(tr, d.addr, on) end
  Op.delete(tr, R_guid)
  return src_guid
end
-- the slice RS5ks of a slicer container (in order) and its choke group (REAPER's; the rack's own in a
-- container made before)
function Simpler.slicer_parts(R)
  local list, choke = {}, nil
  for _, c in ipairs(R.children or {}) do
    if c.kind == "choke" or c.full_name:find("MIDI Choke Group", 1, true) then
      choke = c
    elseif c.rs5k and c ~= R.slicer_src then list[#list + 1] = c end
  end
  return list, choke
end
-- the slicing of the sampler (at most C1..G9: 92 slices), its file and sample end
function Simpler.slicer_list(tr, src)
  local path = Sampler.file(tr, src.addr) or ""
  local s1 = r.TrackFX_GetParamNormalized(tr, src.addr, Simpler.P.ENDP)
  if path == "" then return {}, path, s1 end
  local list = Simpler.slices(tr, src, Simpler.state(tr, src), path,
    r.TrackFX_GetParamNormalized(tr, src.addr, Simpler.P.START), s1) or {}
  while #list > 92 do table.remove(list) end
  return list, path, s1
end
-- as many slice RS5ks as slices (structure: in an undo block), then their settings
function Simpler.sync_slicer(tr, R_guid)
  local R = Op.node(tr, R_guid)
  if not (R and R.slicer_src) then return end
  local n = #Simpler.slicer_list(tr, R.slicer_src)
  local have = Simpler.slicer_parts(R)
  for i = #have, n + 1, -1 do Op.delete(tr, have[i].guid) end
  for _ = #have + 1, n do
    local R2 = Op.node(tr, R_guid)
    Op.add(tr, "ReaSamplOmatic5000 (Cockos)", R_guid, R2.count, true)
  end
  Simpler.slicer_sig[R_guid] = nil
  Simpler.slicer_update(tr, Op.node(tr, R_guid))
end
-- the slices' settings from the sampler, written only when something changed (false: the number of
-- slice RS5ks differs -- Simpler.sync_slicer, queued, fixes that)
Simpler.slicer_sig = {}
function Simpler.slicer_update(tr, R)
  local src = R.slicer_src
  local P = Simpler.P
  local function n_(addr, p) return r.TrackFX_GetParamNormalized(tr, addr, p) end
  local list, path, s1 = Simpler.slicer_list(tr, src)
  local parts, choke = Simpler.slicer_parts(R)
  if #parts ~= #list then return false end
  local st = Simpler.state(tr, src)
  local att, rel = Simpler.oneshot_fades(tr, src, st)
  local choked = st.choke ~= false
  -- (choked: the group's note-off ends a slice, so they listen to note-offs; else each plays to its end)
  local common = { [P.VOL] = n_(src.addr, P.VOL), [P.PAN] = n_(src.addr, P.PAN), [P.PITCH] = n_(src.addr, P.PITCH),
    [P.ATTACK] = att, [P.RELEASE] = rel, [P.OBEY] = choked and 1 or 0, [P.LOOP] = 0, [P.VOICES] = 0 }
  local sig = path .. "|" .. s1 .. "|" .. table.concat(list, ",")
  for p = 0, 15 do
    if common[p] then sig = sig .. "|" .. common[p] end
  end
  sig = sig .. (choked and "|ck" or "")
  if Simpler.slicer_sig[R.guid] == sig then return true end
  Simpler.slicer_sig[R.guid] = sig
  for i, part in ipairs(parts) do
    if (gcp(tr, part.addr, "FILE0") or "") ~= path then
      scp(tr, part.addr, "FILE0", path)
      scp(tr, part.addr, "DONE", "")
    end
    if (gcp(tr, part.addr, "MODE") or "") ~= "1" then scp(tr, part.addr, "MODE", 1) end
    local want = { [P.NOTE_LO] = (35 + i) / 127, [P.NOTE_HI] = (35 + i) / 127, [P.START] = list[i], [P.ENDP] = list[i + 1] or s1 }
    for p, v in pairs(common) do want[p] = v end
    for p, v in pairs(want) do
      if abs(n_(part.addr, p) - v) > 1e-6 then r.TrackFX_SetParamNormalized(tr, part.addr, p, v) end
    end
  end
  if choke then
    if choke.kind == "choke" then
      for note = 0, 127 do
        local g = (note >= 36 and note < 36 + #list) and 1 or 0
        if floor(r.TrackFX_GetParam(tr, choke.addr, note) + 0.5) ~= g then r.TrackFX_SetParam(tr, choke.addr, note, g) end
      end
    else
      -- (REAPER's: channel 1, the notes from C1, as many as slices)
      r.TrackFX_SetParam(tr, choke.addr, 0, 1)
      r.TrackFX_SetParam(tr, choke.addr, 1, 36)
      r.TrackFX_SetParam(tr, choke.addr, 2, max(1, #list))
    end
    if r.TrackFX_GetEnabled(tr, choke.addr) ~= choked then r.TrackFX_SetEnabled(tr, choke.addr, choked) end
  end
  return true
end

function Simpler.knob(tr, d, p, label, x, y, fmt_override)
  if not p then return end
  local id = "spk" .. d.guid .. p
  local v = r.TrackFX_GetParamNormalized(tr, d.addr, p)
  local fmt = fmt_override or function()
    local _, s = r.TrackFX_GetFormattedParamValue(tr, d.addr, p, "")
    return s
  end
  local setter = function(new_value, commit)
    if new_value then
      if cfg.yabridge_fix and State.active and State.active.id == id and Drag.now - State.active.started >= State.Ghost.open_delay then
        State.Ghost.touch(tr, d)
      end
      r.TrackFX_SetParamNormalized(tr, d.addr, p, new_value)
    end
    if commit then
      if cfg.yabridge_fix and State.active and State.active.id == id and State.active.changed then
        -- (what the parameter is at now: a knob that snaps -- Transpose -- isn't at the drag's own value)
        local now_v = r.TrackFX_GetParamNormalized(tr, d.addr, p)
        State.Ghost.touch(tr, d)
        r.TrackFX_SetParamNormalized(tr, d.addr, p, now_v)
      end
      r.Undo_OnStateChangeEx2(0, "Adjust " .. label, 2, -1)
    end
  end
  -- mapped (a macro, Envelope MIDI, an LFO): as in the plain view -- the knob is the base, the arc where it
  -- is modulated to, the depth handle and the badge (Drag.mapped_knob, device_view.lua)
  local info, inp, can_drag
  info, inp, setter, can_drag = Drag.mapped_knob(tr, d, p, id, label, x, y, Drag.rack_at and Drag.rack_at[d.guid], setter)
  local mapped = info.route or info.control
  v = info.v
  local function num_at(new_value)
    local _, sv = r.TrackFX_FormatParamValueNormalized(tr, d.addr, p, new_value, "")
    return tonumber((sv or ""):match("[%-%+]?%d+%.?%d*"))
  end
  -- Transpose: whole semitones while dragged (Ctrl / Alt: in between; a typed value as it is), the arrow
  -- keys a semitone (Shift: 0.1)
  local whole = p == Simpler.P.PITCH
  if whole then
    local free = setter
    -- (the drag's own value runs on unsnapped -- a slow drag still gets to the next semitone; Ctrl / Alt
    -- pressed on the way go on from the semitone it shows, not from there)
    setter = function(new_value, commit)
      local gesture = State.active
      if new_value and gesture and gesture.id == id and gesture.drag and not Drag.typing then
        if not (M.ctrl or M.alt) then
          local n = num_at(new_value)
          gesture.snap_raw = new_value
          if n then new_value = Drag.norm_for(num_at, floor(n + 0.5)) or new_value end
        elseif gesture.snap_raw then
          new_value = clamp((mapped and info.v or r.TrackFX_GetParamNormalized(tr, d.addr, p)) + new_value - gesture.snap_raw, 0, 1)
          gesture.v, gesture.snap_raw = new_value, nil
        end
      end
      free(new_value, commit)
    end
  end
  -- (an armed device or the rack's Map mode: a click maps this knob, it is not turned)
  local map_mode, map_rack, map_state = Drag.map_mode(tr, d)
  local hover, clicked = knob_cell(tr, id, x, y, label, v, fmt, not d.enabled or info.mapped_total, setter, can_drag and not map_mode, nil,
    not mapped and function() Op.reset_param(tr, d, p, label) end or nil,
    not mapped and function() Op.touch_param(tr, d.addr, p) end or nil, function(new_value)
      local _, sv = r.TrackFX_FormatParamValueNormalized(tr, d.addr, p, new_value, "")
      return sv
    end, nil, info.live)
  if whole and Drag.focus and Drag.focus.id == id then Drag.focus.whole = true end
  if hover then
    State.status = info.mapped_total and (label .. ": controlled in Total mode")
      or info.mapped_modify and (label .. ": drag to move its base; the blue dot sets the range   (Alt+Shift+click: one way / both ways)")
      or (label .. ":  " .. fmt() .. (whole and "   (whole semitones; Ctrl / Alt: in between; arrows: 1, Shift: 0.1, Alt: 0.01)" or "")
      .. "   (double-click: default)")
  end
  Drag.map_draw(tr, d, p, info, id, x, y, D.cellw, "knob", inp, info.v, hover)
  Drag.map_target(tr, d, p, label, x, y, D.cellw, D.cellh, hover, clicked, map_mode, map_rack, map_state)
end

Simpler.page, Simpler.pitch = {}, {}

-- A parameter as a small field: its name and value on one line, dragged up / down like a knob (Shift / Ctrl:
-- finer), double-click: its default. Classic mode shows Start and End this way, two to a knob's place: both are
-- also the flags on the waveform.
function Simpler.field(tr, d, p, label, x, y, w, h)
  if not p then return end
  local id = "spf" .. d.guid .. p
  local v = r.TrackFX_GetParamNormalized(tr, d.addr, p)
  local hover = inrect(M.x, M.y, x, y, w, h) and (not State.active or State.active.id == id)
  -- (an armed device or the rack's Map mode: a click maps this field)
  local map_mode, map_rack, map_state = Drag.map_mode(tr, d)
  local map_clicked = map_mode and Drag.map_click(id, hover)
  if hover and M.lpress and not State.active then
    if M.dbl then
      Op.reset_param(tr, d, p, label)
      State.active = { id = "swallow" }
    else
      Op.touch_param(tr, d.addr, p)
      State.active = { id = id, v = v, started = Drag.now, drag = Drag.begin() }
    end
  end
  local on = State.active and State.active.id == id
  if on and State.active.drag and (M.lb or M.lrel) then
    local dy = Drag.delta(State.active.drag)
    if dy ~= 0 then
      local sens = M.ctrl and 0.0005 or (M.shift and 0.001 or 0.005)
      State.active.v = clamp(State.active.v - dy * sens, 0, 1)
      r.TrackFX_SetParamNormalized(tr, d.addr, p, State.active.v)
      State.active.changed = true
    end
    if M.lrel then
      Drag.finish(State.active.drag)
      if State.active.changed then r.Undo_OnStateChangeEx2(0, "Adjust " .. label, 2, -1) end
    end
  end
  -- (where in the sample, in whole percent: it fits beside the name; the exact value is in the status line)
  local nv = r.TrackFX_GetParamNormalized(tr, d.addr, p)
  local _, exact = r.TrackFX_GetFormattedParamValue(tr, d.addr, p, "")
  rrect(x, y, w, h, px(2), (hover or on) and mix(C.field, C.text, 0.1) or C.field)
  text(label, x + px(4), y, w - px(8), h, d.enabled and C.dim or C.faint, 4, 2)
  text(string.format("%.0f%%", nv * 100), x + px(4), y, w - px(8), h, d.enabled and C.field_text or C.field_faint, 6, 2)
  if hover then
    State.status = label .. ":  " .. string.format("%.2f %% of the sample", nv * 100) .. "   (drag up / down; Shift: finer; double-click: default)"
  end
  Drag.map_target(tr, d, p, label, x, y, w, h, hover, map_clicked, map_mode, map_rack, map_state)
end

-- The sample's root note: "Detect" finds it, then shows it (a click: tune to it, or detect again)
function Simpler.root_button(tr, d, path, x, y, w, h)
  local pi_ = Simpler.pitch[d.guid]
  if pi_ and pi_.path ~= path then
    pi_ = nil
    Simpler.pitch[d.guid] = nil
  end
  local label = "Detect"
  if pi_ and pi_.f then
    local midi = 69 + 12 * math.log(pi_.f / 440, 2)
    local n = floor(midi + 0.5)
    pi_.note, pi_.cents = n, floor((midi - n) * 100 + 0.5)
    label = Drum.note_name(n) .. (pi_.cents ~= 0 and string.format(" %+d", pi_.cents) or "")
  elseif pi_ then label = "?" end
  if button("sdet" .. d.guid, x, y, w, h, label, pi_ and pi_.f ~= nil, path == "") then
    State.menu_req = { kind = "spitch", d = d, path = path, tr = tr, at = { x = x, y = y, w = w, h = h } }
  end
  if inrect(M.x, M.y, x, y, w, h) then
    State.status = pi_ and pi_.f and string.format("Root %s (%.1f Hz, %+d cents) - click to tune or detect again",
      Drum.note_name(pi_.note), pi_.f, pi_.cents) or "Detect the sample's pitch (root note)"
  end
end

-- The loop: RS5k plays it from the start plus "Loop start offset" (0..30 s of the file, from the sample
-- start) to the sample end, with "Crossfade loop length" (0..1 s). Positions here are 0..1 of the file
-- (len: its length in seconds); a loop shorter than 2 ms would sound as a pitched buzz.
Simpler.LOOP_MAX = 30
function Simpler.loop_start(tr, d, s0, s1, len)
  local sp = Sampler.params(d)
  if not sp.lp or len <= 0 then return s0 end
  return min(s0 + r.TrackFX_GetParamNormalized(tr, d.addr, sp.lp) * Simpler.LOOP_MAX / len, s1)
end
-- the crossfade in seconds (its 0..1 s range makes the normalized value the time), at most half the loop
function Simpler.loop_fade(tr, d, ls, s1, len)
  local sp = Sampler.params(d)
  return sp.xf and min(r.TrackFX_GetParamNormalized(tr, d.addr, sp.xf), (s1 - ls) * len / 2) or 0
end
function Simpler.loop_ok(ls, s0, s1, len) return ls >= s0 and (s1 - ls) * len >= 0.002 end
function Simpler.set_loop_start(tr, d, v, s0, s1, len)
  local sp = Sampler.params(d)
  if not sp.lp or len <= 0 then return end
  v = clamp(v, s0, max(s0, s1 - 0.002 / len))
  r.TrackFX_SetParamNormalized(tr, d.addr, sp.lp, clamp((v - s0) * len / Simpler.LOOP_MAX, 0, 1))
end

-- Playheads: where each sounding note is in the sample. RS5k doesn't tell, so the notes reaching the
-- track are followed -- through the track's MIDI tap when it has one (it sees every note, items' too),
-- else the live MIDI input the armed, monitored track takes, and the sampler's own Play -- and run
-- forward at the note's speed, round the loop, until its release ends.
Simpler.notes, Simpler.taps, Simpler.polled, Simpler.input = {}, {}, {}, {}
function Simpler.note(tr, n, on, synthetic)
  if synthetic and Simpler.tap_of(tr) then return end      -- (the tap sees it)
  local guid = r.GetTrackGUID(tr)
  local list = Simpler.notes[guid] or {}
  Simpler.notes[guid] = list
  local now = r.time_precise()
  for i = #list, 1, -1 do
    local v = list[i]
    if (v.off and now - v.off > 10) or now - v.on > 120 then table.remove(list, i) end
  end
  if on then
    list[#list + 1] = { n = n, on = now }
    while #list > 16 do table.remove(list, 1) end
  else
    for _, v in ipairs(list) do
      if v.n == n and not v.off then v.off = now end
    end
  end
end
-- the track's MIDI tap slot (looked for again every second)
function Simpler.tap_of(tr)
  local guid = r.GetTrackGUID(tr)
  local tap = Simpler.taps[guid]
  local now = r.time_precise()
  if not tap or now - tap.t > 1 then
    tap = { t = now }
    for i = 0, r.TrackFX_GetCount(tr) - 1 do
      if Menu.Midi.is_current_tap(tr, i) then
        tap.slot = Menu.Midi.tap_slot(tr, i)
        break
      end
    end
    Simpler.taps[guid] = tap
  end
  return tap.slot
end
-- the live MIDI inputs' new note events, once a frame (oldest first; the first look only starts the count)
function Simpler.read_input()
  local now = Drag.now or r.time_precise()
  if Simpler.input_t == now or type(r.MIDI_GetRecentInputEvent) ~= "function" then return end
  Simpler.input_t = now
  local newest = r.MIDI_GetRecentInputEvent(0) or 0
  if not Simpler.input_seq then
    Simpler.input_seq = newest
    return
  end
  local fresh = {}
  for i = 0, 63 do
    local seq, msg, _, dev = r.MIDI_GetRecentInputEvent(i)
    if not seq or seq == 0 or seq <= Simpler.input_seq then break end
    local st, a, b = msg:byte(1, 3)
    local hi = st and st & 0xF0
    if b and (hi == 0x90 or hi == 0x80) then
      fresh[#fresh + 1] = { seq = seq, n = a, on = hi == 0x90 and b > 0, dev = dev & 0xFFFF, ch = (st & 0x0F) + 1 }
    end
  end
  Simpler.input_seq = max(Simpler.input_seq, newest)
  for i = #fresh, 1, -1 do Simpler.input[#Simpler.input + 1] = fresh[i] end
  while #Simpler.input > 64 do table.remove(Simpler.input, 1) end
end
-- this track's new notes, once a frame
function Simpler.poll(tr)
  local guid = r.GetTrackGUID(tr)
  local now = Drag.now or r.time_precise()
  local st = Simpler.polled[guid] or {}
  Simpler.polled[guid] = st
  -- (a click draws a second frame in the same tick: looked at in that one too, not "missed")
  if st.t == now then
    st.frame = Drag.frame or 0
    return
  end
  -- (not looked at in the last drawn frame -- another view, another track: its notes since are old news,
  -- their note-offs maybe gone from the queues; start over from now rather than replay them. Frames the
  -- rack skips while nothing changes don't count.)
  local stale = st.frame ~= (Drag.frame or 0) - 1
  st.t, st.frame = now, Drag.frame or 0
  if stale then
    st.seq, st.iseq, st.slot = nil, nil, nil
    Simpler.notes[guid] = nil
  end
  local slot = Simpler.tap_of(tr)
  if slot then
    local base = 100000 + slot * 162
    local latest = floor(r.gmem_read(base) or 0)
    if st.slot ~= slot or not st.seq or latest < st.seq then
      st.slot, st.seq = slot, latest
      return
    end
    for seq = max(st.seq + 1, latest - 31), latest do
      local entry = base + 1 + ((seq - 1) % 32) * 5
      if floor(r.gmem_read(entry) or 0) == seq * 2 + 2 then
        local typ, n = floor(r.gmem_read(entry + 1) or 0), floor(r.gmem_read(entry + 2) or 0)
        if typ == 1 then
          Simpler.note(tr, n, true)
        elseif typ == 3 then
          Simpler.note(tr, n, false)
        end
      end
    end
    st.seq = latest
    return
  end
  Simpler.read_input()
  if not st.iseq then
    st.iseq = Simpler.input_seq or 0
    return
  end
  local live = r.GetMediaTrackInfo_Value(tr, "I_RECARM") >= 0.5 and r.GetMediaTrackInfo_Value(tr, "I_RECMON") > 0
  for _, e in ipairs(Simpler.input) do
    if e.seq > st.iseq then
      st.iseq = e.seq
      if live and Menu.Midi.input_matches(tr, e.dev, e.ch) then Simpler.note(tr, e.n, e.on) end
    end
  end
end
-- where a drop lands: a track in the arrange (or its track panel) and the time under the mouse (snapped as
-- snapping is), or below the tracks (a new track); nil: not on the arrange. As the MXS Browser finds it:
-- SWS knows the place; js_ReaScriptAPI the track (the time: the edit cursor).
function Simpler.target(sx, sy)
  if r.APIExists("BR_GetMouseCursorContext") then
    local window, segment = r.BR_GetMouseCursorContext()
    if window ~= "arrange" and window ~= "tcp" then return nil end
    local pos = window == "arrange" and r.BR_GetMouseCursorContext_Position() or nil
    if pos and pos < 0 then pos = nil end
    if pos and r.GetToggleCommandState(1157) == 1 then pos = r.SnapToGrid(0, pos) end
    -- (the track from REAPER's track positions: SWS's is wrong below a collapsed folder)
    local found, where = U.arrange_track(sx, sy)
    if found then return { tr = found, pos = pos } end
    if where == "below" then return { new = true, pos = pos } end
    if found == false or HAS_JS then return nil end
    local track = r.BR_GetMouseCursorContext_Track()
    if track and (segment == "track" or segment == "envelope") then return { tr = track, pos = pos } end
    if not track and segment == "empty" then return { new = true, pos = pos } end
    return nil
  end
  if not HAS_JS then return nil end
  local tv = r.JS_Window_FindChildByID(r.GetMainHwnd(), 1000)
  if not tv or r.JS_Window_FromPoint(sx, sy) ~= tv then return nil end
  local t = r.GetTrackFromPoint(sx, sy)
  return t and { tr = t } or { new = true }
end
-- the part a..b (0..1 of the file) as an item on the target's track, at its time (else the edit cursor)
function Simpler.drop_item(path, a, b, tg)
  local track = tg.tr
  if not track or not r.ValidatePtr2(0, track, "MediaTrack*") then
    r.InsertTrackAtIndex(r.CountTracks(0), true)
    track = r.GetTrack(0, r.CountTracks(0) - 1)
  end
  local src = r.PCM_Source_CreateFromFile(path)
  local len = src and r.GetMediaSourceLength(src) or 0
  if len <= 0 then return end
  local item = r.AddMediaItemToTrack(track)
  local take = r.AddTakeToMediaItem(item)
  r.SetMediaItemTake_Source(take, src)
  r.SetMediaItemTakeInfo_Value(take, "D_STARTOFFS", a * len)
  r.GetSetMediaItemTakeInfo_String(take, "P_NAME", Sampler.base(path), true)
  r.SetMediaItemInfo_Value(item, "D_POSITION", tg.pos or r.GetCursorPosition())
  r.SetMediaItemInfo_Value(item, "D_LENGTH", (b - a) * len)
  r.UpdateArrange()
  return item
end
-- "Show in browser": the MXS Browser reveals the file (started if it isn't running); without it, REAPER's
-- Media Explorer
function Simpler.browser_path() return U.sibling("MXS Browser.lua") end
function Simpler.show_in_browser(path)
  if not Simpler.browser_path() then
    r.OpenMediaExplorer(path, false)
    return
  end
  r.SetExtState("FXDeviceBrowser", "reveal", path, false)
  local alive = tonumber(r.GetExtState("FXDeviceBrowser", "alive")) or 0
  if r.time_precise() - alive >= 3 then
    local id = r.AddRemoveReaScript(true, 0, Simpler.browser_path(), true)
    if id and id ~= 0 then r.Main_OnCommand(id, 0) end
  end
end
function Menu.sample(path)
  local br = Simpler.browser_path() ~= nil
  local items = { { br and "Show in MXS Browser" or "Show in Media Explorer", function() Simpler.show_in_browser(path) end } }
  if br then items[#items + 1] = { "Show in Media Explorer", function() r.OpenMediaExplorer(path, false) end } end
  items[#items + 1] = { "Copy path", function() r.CF_SetClipboard(path) end, disabled = not r.APIExists("CF_SetClipboard") }
  popup(items)
end

-- Slice mode's playhead: the latest note on a slice (one at a time), from its start at the sampler's
-- transpose (slices play as one-shots, to their end)
Simpler.pending = {}
function Simpler.slice_heads(tr, d, list, s1, len)
  local notes = Simpler.notes[r.GetTrackGUID(tr)]
  if not notes or #list == 0 or len <= 0 then return {} end
  local last
  for _, v in ipairs(notes) do
    if v.n >= 36 and v.n < 36 + #list then last = v end
  end
  if not last then return {} end
  local _, formatted = r.TrackFX_GetFormattedParamValue(tr, d.addr, Simpler.P.PITCH, "")
  local speed = 2 ^ ((tonumber((formatted or ""):match("[%-%+]?%d+%.?%d*")) or 0) / 12)
  local i = last.n - 35
  local p = list[i] * len + (r.time_precise() - last.on) * speed
  return p < (list[i + 1] or s1) * len and { p / len } or {}
end
-- the sampler's Play: the note that plays the sample at its own pitch, held a second (Drum.audition)
function Simpler.play(tr, d)
  local P = Simpler.P
  local nlo = floor(r.TrackFX_GetParamNormalized(tr, d.addr, P.NOTE_LO) * 127 + 0.5)
  local nhi = floor(r.TrackFX_GetParamNormalized(tr, d.addr, P.NOTE_HI) * 127 + 0.5)
  local n = nlo
  if (tonumber(gcp(tr, d.addr, "MODE") or "") or 2) ~= 1 then
    local _, formatted = r.TrackFX_GetFormattedParamValue(tr, d.addr, 5, "")
    n = clamp(nlo - floor((tonumber((formatted or ""):match("[%-%+]?%d+%.?%d*")) or 0) + 0.5), nlo, nhi)
  end
  if not Drum.audition(tr, n) then return false end
  Simpler.note_held(tr, n, 1)
  return true
end
-- a note we send, held for secs (Drum.audition's MIDI file: a second)
function Simpler.note_held(tr, n, secs)
  if Simpler.tap_of(tr) then return end
  Simpler.note(tr, n, true)
  local list = Simpler.notes[r.GetTrackGUID(tr)]
  list[#list].off = r.time_precise() + secs
end
-- something new for this track's playheads (wakes an idle frame: Drag.watch.fns)
function Simpler.poll_pending(tr)
  local slot = Simpler.tap_of(tr)
  if slot then
    local st = Simpler.polled[r.GetTrackGUID(tr)]
    return not st or floor(r.gmem_read(100000 + slot * 162) or 0) ~= st.seq
  end
  return type(r.MIDI_GetRecentInputEvent) == "function" and (r.MIDI_GetRecentInputEvent(0) or 0) ~= (Simpler.input_seq or 0)
end
-- the playheads of this RS5k's sounding notes (0..1 of the file). The note's speed: "Note (semitone
-- shifted)" plays the lowest note of the range at "Pitch for start note" and each note above a semitone
-- higher; "Sample (ignores MIDI note)" plays every note at the sample's own pitch; then Pitch adjust.
function Simpler.playheads(tr, d, s0, s1, len, ls, looping)
  local list = Simpler.notes[r.GetTrackGUID(tr)]
  if not list or #list == 0 or len <= 0 then return {} end
  local P = Simpler.P
  local function norm(p) return r.TrackFX_GetParamNormalized(tr, d.addr, p) end
  local function number(p)
    local _, formatted = r.TrackFX_GetFormattedParamValue(tr, d.addr, p, "")
    return tonumber((formatted or ""):match("[%-%+]?%d+%.?%d*")) or 0
  end
  local nlo, nhi = floor(norm(P.NOTE_LO) * 127 + 0.5), floor(norm(P.NOTE_HI) * 127 + 0.5)
  local by_note = (tonumber(gcp(tr, d.addr, "MODE") or "") or 2) ~= 1
  local pstart, adj = number(5), number(P.PITCH)
  local obey = norm(P.OBEY) >= 0.5
  local rel = number(P.RELEASE) / 1000
  local now = r.time_precise()
  local loop_start, loop_end = ls * len, s1 * len
  local fade = looping and Simpler.loop_fade(tr, d, ls, s1, len) or 0
  -- (one voice: a note cuts the one before it -- only the latest in the range sounds)
  local mono = number(P.VOICES) <= 1
  local last
  if mono then
    for _, v in ipairs(list) do
      if v.n >= nlo and v.n <= nhi then last = v end
    end
  end
  local out = {}
  for _, v in ipairs(list) do
    if v.n >= nlo and v.n <= nhi and (not mono or v == last) and not (obey and v.off and now > v.off + rel) then
      local speed = 2 ^(((by_note and (pstart + v.n - nlo) or 0) + adj) / 12)
      local p = s0 * len + (now - v.on) * speed
      -- (round the loop: after the crossfade it plays on from loop start + fade)
      if p >= loop_end and looping and obey and loop_end - loop_start - fade > 1e-4 then p = loop_start + fade + (p - loop_end) % (loop_end - loop_start - fade) end
      if p < loop_end then out[#out + 1] = p / len end
    end
  end
  return out
end

-- RS5k parameter index by (part of) its name
function Simpler.pidx(d, pat)
  for _, param in ipairs(d.params or {}) do
    if param.name:lower():find(pat, 1, true) then return param.p end
  end
end

-- set a parameter to a value given in its display units (semitones, ...): RS5k's mapping isn't linear,
-- so search the normalized value whose formatted text matches
function Simpler.set_units(tr, d, p, target)
  local new_value = Drag.norm_for(function(v)
    local _, f = r.TrackFX_FormatParamValueNormalized(tr, d.addr, p, v, "")
    return tonumber((f or ""):match("[%-%+]?%d+%.?%d*"))
  end, target)
  if new_value then r.TrackFX_SetParamNormalized(tr, d.addr, p, new_value) end
end

-- root pitch of the sample: YIN-style difference function on ~0.4 s after the loudest point
function Simpler.detect_pitch(path)
  local audio = Sampler.audio_open(path, 120)
  if not audio then return nil end
  local nch, BS = audio.nch, Sampler.BLOCK
  -- the loudest point (a block at a time), then ~0.4 s after it read again
  local peak, pi = 0, 1
  for pos = 0, audio.total - 1, BS do
    local n = min(BS, audio.total - pos)
    local block = Sampler.audio_read(audio, pos, n)
    for fr = 1, n do
      local v = 0
      for ch = 1, nch do v = v + (block[(fr - 1) * nch + ch] or 0) end
      v = abs(v / nch)
      if v > peak then peak, pi = v, pos + fr end
    end
  end
  local sr = audio.sr
  if peak < 1e-4 then
    Sampler.audio_close(audio)
    return nil
  end
  local rate = sr / 4
  local start = pi + floor(sr * 0.03)
  local need = floor(rate * 0.4)
  local mono = {}           -- (from frame `start` on: mono[1] is that frame)
  local n = max(0, min(need * 4 + 3, audio.total - start + 1))
  if n > 0 then
    local t = Sampler.audio_read(audio, start - 1, n)
    for fr = 1, n do
      local v = 0
      for ch = 1, nch do v = v + (t[(fr - 1) * nch + ch] or 0) end
      mono[fr] = v / nch
    end
  end
  Sampler.audio_close(audio)
  -- downsample by 4 (box filter): enough for 30 Hz .. 2 kHz
  local ds = {}
  for i = 0, need - 1 do
    local j = 1 + i * 4
    if j + 3 > #mono then break end
    ds[#ds + 1] = (mono[j] + mono[j + 1] + mono[j + 2] + mono[j + 3]) / 4
  end
  local tmin, tmax = max(2, floor(rate / 2000)), floor(rate / 30)
  local W = #ds - tmax
  if W < tmax then return nil end
  local dsum, cm = 0, {}
  for tau = 1, tmax do
    local acc = 0
    for j = 1, W do
      local e = ds[j] - ds[j + tau]
      acc = acc + e * e
    end
    dsum = dsum + acc
    cm[tau] = acc * tau / max(dsum, 1e-12)
  end
  local best
  for tau = tmin, tmax - 1 do
    if cm[tau] < 0.15 and cm[tau] <= cm[tau - 1] and cm[tau] <= cm[tau + 1] then
      best = tau
      break
    end
  end
  if not best then
    local mv = math.huge
    for tau = tmin, tmax do
      if cm[tau] < mv then mv, best = cm[tau], tau end
    end
    if mv > 0.5 then return nil end
  end
  local a, b, c = cm[best - 1] or cm[best], cm[best], cm[best + 1] or cm[best]
  local den = a - 2 * b + c
  local t = best + (den ~= 0 and (a - c) / (2 * den) or 0)
  return rate / t
end

-- classic: { looping, len } -- its loop's Length and Fade and Pan come here (its main row has the root note)
function Simpler.extras(tr, d, path, kx, ky, maxx, classic)
  local cw = D.cellw
  -- root note (detect pitch) + tune
  if not classic then
    text("Root", kx, ky, cw, px(13), C.dim, 5, 2)
    Simpler.root_button(tr, d, path, kx + px(4), ky + px(16), cw - px(8), px(18))
    kx = kx + cw
  end
  local P = Simpler.P
  local items = {
    { Simpler.pidx(d, "max voices"), "Voices" },
    { Simpler.pidx(d, "minimum velocity"), "Vel Min" },
    { Simpler.pidx(d, "maximum velocity"), "Vel Max" },
    { Simpler.pidx(d, "pitchbend"), "Bend" },
    { Simpler.pidx(d, "probability"), "Chance" },
    { Simpler.pidx(d, "round"), "Round-robin" },
    { P.NOTE_LO, "Key Lo" }, { P.NOTE_HI, "Key Hi" },
  }
  -- note-offs: gate (on) or one-shot (off)
  if kx + cw <= maxx then
    local on = r.TrackFX_GetParamNormalized(tr, d.addr, P.OBEY) >= 0.5
    text("Note-off", kx, ky, cw, px(13), C.dim, 5, 2)
    if button("sobey" .. d.guid, kx + px(8), ky + px(18), cw - px(16), px(18), on and "Obey" or "Ignore", on, false, C.on) then
      r.TrackFX_SetParamNormalized(tr, d.addr, P.OBEY, on and 0 or 1)
      r.Undo_OnStateChangeEx2(0, "Obey note-offs", 2, -1)
    end
    if inrect(M.x, M.y, kx, ky, cw, px(36)) then State.status = "Obey note-offs (needed for choke groups and loops)" end
    kx = kx + cw
  end
  if classic then
    local sp = Sampler.params(d)
    if sp.lp and kx + cw <= maxx then
      Simpler.length_knob(tr, d, kx, ky, classic.looping, classic.len)
      kx = kx + cw
    end
    if sp.xf and kx + cw <= maxx then
      Simpler.knob(tr, d, sp.xf, "Fade", kx, ky, function()
        return string.format("%.0f ms", r.TrackFX_GetParamNormalized(tr, d.addr, sp.xf) * 1000)
      end)
      kx = kx + cw
    end
    if kx + cw <= maxx then
      Simpler.knob(tr, d, P.PAN, "Pan", kx, ky)
      kx = kx + cw
    end
  end
  for _, item in ipairs(items) do
    if kx + cw > maxx then break end
    if item[1] then
      Simpler.knob(tr, d, item[1], item[2], kx, ky)
      kx = kx + cw
    end
  end
end

function Menu.spitch(tr, d, path)
  local pi_ = Simpler.pitch[d.guid]
  local function detect()
    Simpler.pitch[d.guid] = { path = path, f = Simpler.detect_pitch(path) }
    if not Simpler.pitch[d.guid].f then r.MB("No clear pitch found in this sample.", TITLE, 0) end
  end
  if not (pi_ and pi_.f) then
    detect()
    return
  end
  local P = Simpler.P
  popup({
    { "Tune: cancel the " .. string.format("%+d", pi_.cents) .. " cents", function()
        local _, cur = r.TrackFX_GetFormattedParamValue(tr, d.addr, P.PITCH, "")
        local semis = tonumber((cur or ""):match("[%-%+]?%d+%.?%d*")) or 0
        Simpler.set_units(tr, d, P.PITCH, semis - pi_.cents / 100)
        pi_.f = pi_.f * 2 ^ (-pi_.cents / 1200)
        r.Undo_OnStateChangeEx2(0, "Tune sample", 2, -1)
      end, disabled = pi_.cents == 0 },
    { "Transpose the root to C", function()
        local _, cur = r.TrackFX_GetFormattedParamValue(tr, d.addr, P.PITCH, "")
        local semis = tonumber((cur or ""):match("[%-%+]?%d+%.?%d*")) or 0
        local up = (12 - pi_.note % 12) % 12
        if up > 6 then up = up - 12 end
        Simpler.set_units(tr, d, P.PITCH, semis + up - pi_.cents / 100)
        Simpler.pitch[d.guid] = nil
        r.Undo_OnStateChangeEx2(0, "Transpose sample", 2, -1)
      end },
    "-",
    { "Detect again", detect },
  })
end

ctx.Drum = Drum
