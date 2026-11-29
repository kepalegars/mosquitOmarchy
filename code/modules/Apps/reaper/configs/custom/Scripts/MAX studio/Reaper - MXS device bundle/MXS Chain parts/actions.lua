-- @license MIT
-- Sidechains, rack presets and device actions. Part of MXS Chain.

local ctx = ...
local r, U, TITLE, EXT, HAS_JS = ctx.r, ctx.U, ctx.TITLE, ctx.EXT, ctx.HAS_JS
local HAS_RACKS, floor, max, min, abs = ctx.HAS_RACKS, ctx.floor, ctx.max, ctx.min, ctx.abs
local clamp, State, cfg, prefs, JS_SC = ctx.clamp, ctx.State, ctx.cfg, ctx.prefs, ctx.JS_SC
local SCP, MX, D, px, M, Drag = ctx.SCP, ctx.MX, ctx.D, ctx.px, ctx.M, ctx.Drag
local select_track, gcp, scp, HIDDEN = ctx.select_track, ctx.gcp, ctx.scp, ctx.HIDDEN
local traverse, rstate, rack_state = ctx.traverse, ctx.rstate, ctx.rack_state
local save_rack_state, newfx, queue = ctx.save_rack_state, ctx.newfx, ctx.queue
local select_only, Op, chain_end = ctx.select_only, ctx.Op, ctx.chain_end

---------------------------------------------------------------------------
-- Sidechain (sidechain audio input on a device)
--
-- source track --receive--> spare channel pair c/c+1 of this track
--   -> FXDR Sidechain JSFX (gain, mix, EQ, listen) on pins 3/4
--   -> the plug-in's sidechain input pins 3/4
---------------------------------------------------------------------------

local SC = {}

local function map_pin(tr, addr, isout, pin, ch)
  local lo, hi = 0, 0
  if ch then
    if ch < 32 then lo = 1 << ch else hi = 1 << (ch - 32) end
  end
  r.TrackFX_SetPinMappings(tr, addr, isout and 1 or 0, pin, lo, hi)
end

function SC.channel(tr, sc) return floor(r.TrackFX_GetParam(tr, sc.addr, SCP.CH) + 0.5) end

function SC.src_track(tr, i)
  local src = r.GetTrackSendInfo_Value(tr, -1, i, "P_SRCTRACK")
  if (src == nil or type(src) == "number") and r.APIExists("BR_GetMediaTrackSendInfo_Track") then
    src = r.BR_GetMediaTrackSendInfo_Track(tr, -1, i, 0)
  end
  if src == nil or type(src) == "number" then return nil end
  return src
end

-- the receive feeding channel pair c: index, source track
function SC.receive(tr, channel)
  for i = 0, r.GetTrackNumSends(tr, -1) - 1 do
    local dst = floor(r.GetTrackSendInfo_Value(tr, -1, i, "I_DSTCHAN")) & 0x3FF
    if dst == channel then return i, SC.src_track(tr, i) end
  end
end

function SC.track_name(track)
  if track == r.GetMasterTrack(0) then return "Master" end
  local number = floor(r.GetMediaTrackInfo_Value(track, "IP_TRACKNUMBER"))
  local _, name = r.GetSetMediaTrackInfo_String(track, "P_NAME", "", false)
  return number .. " " .. (name ~= "" and name or ("Track " .. number))
end

-- Cockos compressors/gates: switch the detector to the auxiliary (or back to the main) input
function SC.auto_detector(tr, d, want)
  want = want or "aux"
  if not d.full_name:find("(Cockos)", 1, true) then return end
  for p = 0, r.TrackFX_GetNumParams(tr, d.addr) - 1 do
    local _, pn = r.TrackFX_GetParamName(tr, d.addr, p, "")
    if pn:lower():find("detector") then
      for i = 0, 40 do
        local v = i / 40
        local ok, txt = r.TrackFX_FormatParamValueNormalized(tr, d.addr, p, v, "")
        if ok and txt:lower():find(want, 1, true) then
          r.TrackFX_SetParamNormalized(tr, d.addr, p, v)
          return
        end
      end
    end
  end
end

-- the plug-in's own sidechain switch (a parameter like "Sidechain", "External SC", "Key input",
-- "Detector"...): found by name, or picked by the user (device menu, remembered per plug-in);
-- its "on" and "off" values are read from the plug-in's own value texts
SC.WORDS = { "side ?chain", "^sc$", "^sc[%s_%.]", "[%s_]sc$", "[%s_]sc[%s_]", "ext%.? ?sc", "external", "key ?input",
  "^key$", "^key[%s_]", "detector", "sc ?source", "sc ?input", "sc ?mode" }
SC.ON = { "on", "ext", "aux", "side", "key", "3", "4", "enable", "sc" }
SC.OFF = { "off", "none", "int", "main", "self", "1", "2", "disable", "no" }
function SC.pick_map()
  if not SC.PICK then
    SC.PICK = {}
    for k, v in (r.GetExtState(EXT, "sc_param") or ""):gmatch("([^|=]+)=([^|]*)") do SC.PICK[k] = v end
  end
  return SC.PICK
end
function SC.pick_save()
  local out = {}
  for k, v in pairs(SC.PICK) do out[#out + 1] = k .. "=" .. v end
  r.SetExtState(EXT, "sc_param", table.concat(out, "|"), true)
end
function SC.switch_param(tr, d)
  if d.scp ~= nil and d.scp_name == d.raw_name then return d.scp or nil end
  d.scp_name, d.scp = d.raw_name, false
  local picked = SC.pick_map()[Op.nowin_key(d)]
  local np = r.TrackFX_GetNumParams(tr, d.addr)
  local found
  for p = 0, np - 1 do
    local _, pn = r.TrackFX_GetParamName(tr, d.addr, p, "")
    local n = pn:lower()
    if picked then
      if pn == picked then
        found = p
        break
      end
    else
      for _, w in ipairs(SC.WORDS) do
        if n:find(w) and not n:find("gain") and not n:find("level") and not n:find("freq") and not n:find("listen")
          and not n:find("filter") and not n:find("mix") and not n:find("hp") and not n:find("lp") and not n:find("cut")
          and not n:find("eq") and not n:find("solo") then
          local ok_, step, _, _, istoggle = r.TrackFX_GetParameterStepSizes(tr, d.addr, p)
          -- a switch: on / off or a few choices, never a continuous control
          if istoggle or (ok_ and step and step > 0 and 1 / step <= 8) then
            found = p
            break
          end
        end
      end
      if found then break end
    end
  end
  if not found then return nil end
  -- its values: the texts of each step (without changing anything)
  local ok_, step, _, _, istoggle = r.TrackFX_GetParameterStepSizes(tr, d.addr, found)
  local n = (istoggle and 2) or ((ok_ and step and step > 0) and min(64, floor(1 / step + 0.5) + 1)) or 2
  local on_v, off_v
  local function score(txt, words)
    txt = txt:lower()
    for i, w in ipairs(words) do
      if #w == 1 then
        if txt:find("%f[%d]" .. w .. "%f[%D]") then return 20 - i end
      elseif txt:find(w, 1, true) then return 20 - i end
    end
    return 0
  end
  local best_on, best_off = 0, 0
  for i = 0, n - 1 do
    local v = n > 1 and i / (n - 1) or 0
    local ok2, txt = r.TrackFX_FormatParamValueNormalized(tr, d.addr, found, v, "")
    if ok2 and txt and txt ~= "" then
      local so, sf = score(txt, SC.ON), score(txt, SC.OFF)
      if txt:lower():find("off") or txt:lower():find("none") then so = 0 end
      if so > sf and so > best_on then best_on, on_v = so, v end
      if sf > so and sf > best_off then best_off, off_v = sf, v end
    end
  end
  -- the value texts must say which is which, unless it is a plain toggle with a clear name
  local _, fname = r.TrackFX_GetParamName(tr, d.addr, found, "")
  local strong = picked or fname:lower():find("side ?chain") or fname:lower():find("ext") or fname:lower():find("key")
  if not (on_v and off_v) then
    if not (strong and n == 2) then return nil end
    on_v, off_v = on_v or 1, off_v or 0
  end
  d.scp = { p = found, on = on_v, off = off_v }
  return d.scp
end

-- the plug-in follows the rack's sidechain switch: its own switch, and its sidechain pins
-- (VST3 / CLAP plug-ins without a switch turn their sidechain off when its input isn't connected)
function SC.follow(tr, fx, on, channel)
  local switch = SC.switch_param(tr, fx)
  if switch then r.TrackFX_SetParamNormalized(tr, fx.addr, switch.p, on and switch.on or switch.off) end
  if on then
    map_pin(tr, fx.addr, false, 2, channel)
    map_pin(tr, fx.addr, false, 3, channel + 1)
  elseif switch or fx.typ == "VST3" or fx.typ == "CLAP" then
    map_pin(tr, fx.addr, false, 2, nil)
    map_pin(tr, fx.addr, false, 3, nil)
  else
    -- no switch to turn off: feed its sidechain input with its own signal (= internal detection)
    map_pin(tr, fx.addr, false, 2, 0)
    map_pin(tr, fx.addr, false, 3, 1)
  end
end

-- make sure FX guid has a sidechain helper, channels and pin routing; returns helper guid, channel
function Op.sc_route(tr, guid)
  local d = Op.node(tr, guid)
  if not d or d.kind ~= "fx" then return end
  local sc_guid, sc_channel = d.sc and d.sc.guid, d.sc and SC.channel(tr, d.sc)
  local created = false
  if not sc_guid then
    local used = {}
    for _, n in pairs(State.tree.nodes) do
      if n.kind == "sc" then used[SC.channel(tr, n)] = true end
    end
    sc_channel = 2
    while used[sc_channel] do sc_channel = sc_channel + 2 end
    sc_guid = Op.add(tr, JS_SC, d.parent and d.parent.guid, d.pos)
    if not sc_guid then return end
    local sc = State.tree.nodes[sc_guid]
    r.TrackFX_SetParam(tr, sc.addr, SCP.CH, sc_channel)
    created = true
  end
  local need = sc_channel + 2
  if r.GetMediaTrackInfo_Value(tr, "I_NCHAN") < need then r.SetMediaTrackInfo_Value(tr, "I_NCHAN", need) end
  traverse(tr)
  local sc, fx = State.tree.nodes[sc_guid], State.tree.nodes[guid]
  -- containers between the track and the plug-in must carry the extra channels
  local A = fx.parent
  while A do
    if (tonumber(gcp(tr, A.addr, "container_nch") or "") or 2) < need then scp(tr, A.addr, "container_nch", need) end
    if (tonumber(gcp(tr, A.addr, "container_nch_in") or "") or 2) < need then scp(tr, A.addr, "container_nch_in", need) end
    map_pin(tr, A.addr, false, sc_channel, sc_channel)
    map_pin(tr, A.addr, false, sc_channel + 1, sc_channel + 1)
    A = A.parent
  end
  map_pin(tr, sc.addr, false, 2, sc_channel)
  map_pin(tr, sc.addr, false, 3, sc_channel + 1)
  map_pin(tr, sc.addr, true, 2, sc_channel)
  map_pin(tr, sc.addr, true, 3, sc_channel + 1)
  if sc.enabled then
    map_pin(tr, fx.addr, false, 2, sc_channel)
    map_pin(tr, fx.addr, false, 3, sc_channel + 1)
  end
  if created then
    SC.auto_detector(tr, fx)
    if fx.typ ~= "JS" then SC.follow(tr, fx, sc.enabled, sc_channel) end
  end
  return sc_guid, sc_channel
end

function Op.sc_enable(tr, guid, on)
  local sc_guid, channel = Op.sc_route(tr, guid)
  if not sc_guid then return end
  local sc, fx = State.tree.nodes[sc_guid], State.tree.nodes[guid]
  r.TrackFX_SetEnabled(tr, sc.addr, on)
  SC.follow(tr, fx, on, channel)
  -- Cockos compressors / gates: their detector input too
  SC.auto_detector(tr, fx, on and "aux" or "main")
end

-- choose the "Audio From" track (nil removes the sidechain)
function Op.sc_source(tr, guid, src)
  if not src then return Op.sc_remove(tr, guid) end
  local sc_guid, channel = Op.sc_route(tr, guid)
  if not sc_guid then return end
  local ri, old = SC.receive(tr, channel)
  local mode = ri and floor(r.GetTrackSendInfo_Value(tr, -1, ri, "I_SENDMODE")) or 0
  if ri and old ~= src then
    r.RemoveTrackSend(tr, -1, ri)
    ri = nil
  end
  if not ri then
    local si = r.CreateTrackSend(src, tr)
    if si < 0 then return end
    r.SetTrackSendInfo_Value(src, 0, si, "I_SRCCHAN", 0)
    r.SetTrackSendInfo_Value(src, 0, si, "I_DSTCHAN", channel)
    r.SetTrackSendInfo_Value(src, 0, si, "I_SENDMODE", mode)
  end
  Op.sc_enable(tr, guid, true)
end

-- delete a sidechain helper and the receive that fed it
function Op.sc_remove_helper(tr, sc_guid)
  local sc = Op.node(tr, sc_guid)
  if not sc then return end
  local c = SC.channel(tr, sc)
  local ri = SC.receive(tr, c)
  if ri then r.RemoveTrackSend(tr, -1, ri) end
  r.TrackFX_Delete(tr, sc.addr)
end

function Op.sc_remove(tr, guid)
  local d = Op.node(tr, guid)
  if not d or not d.sc then return end
  Op.sc_remove_helper(tr, d.sc.guid)
  local fx = Op.node(tr, guid)
  if fx then
    map_pin(tr, fx.addr, false, 2, 2)
    map_pin(tr, fx.addr, false, 3, 3)
    SC.auto_detector(tr, fx, "main")
  end
end

-- A sidechain is three things on a track: the helper before the plug-in, the receive that brings the source
-- track in on the helper's channels, and the plug-in's pins on those channels. TrackFX_CopyToTrack takes only
-- the plug-in to another track (a rack: its helpers too, but no receive), so a device that goes to another
-- track left its sidechain behind. What it had is noted before it goes (Op.sc_notes) and made again where it
-- arrives (Op.sc_carry): the same source track, the helper's settings, the receive's, and on or off.
SC.SEND_KEYS = { "D_VOL", "D_PAN", "B_MUTE", "B_PHASE", "B_MONO", "I_SENDMODE" }
-- the sidechains of a device and of everything in it: { { path = child positions down from it, ... } }
function Op.sc_notes(tr, d)
  local notes = {}
  local function walk(node, path)
    if node.kind == "fx" and node.sc then
      local channel = SC.channel(tr, node.sc)
      local ri, src = SC.receive(tr, channel)
      local note = { path = path, channel = channel, src = src, on = node.sc.enabled, params = {}, send = {} }
      for name, p in pairs(SCP) do
        if name ~= "CH" then note.params[p] = r.TrackFX_GetParam(tr, node.sc.addr, p) end
      end
      if ri then
        for _, key in ipairs(SC.SEND_KEYS) do note.send[key] = r.GetTrackSendInfo_Value(tr, -1, ri, key) end
      end
      notes[#notes + 1] = note
    end
    for k, child in ipairs(node.children or {}) do
      local sub = { table.unpack(path) }
      sub[#sub + 1] = k
      walk(child, sub)
    end
  end
  if d then walk(d, {}) end
  return notes
end
-- the device now on `dest` (its GUID there) gets the sidechains noted before it went
function Op.sc_carry(dest, guid, notes)
  for _, note in ipairs(notes or {}) do
    local d = Op.node(dest, guid)
    for _, k in ipairs(note.path) do d = d and d.children and d.children[k] end
    if d and d.kind == "fx" then
      local fx_guid = d.guid
      local src = note.src
      if not src or src == dest or not r.ValidatePtr2(0, src, "MediaTrack*") then
        -- no source to bring along (none was set, or it is the track it arrives on): its own signal again
        if d.sc then Op.sc_remove(dest, fx_guid) else
          map_pin(dest, d.addr, false, 2, 2)
          map_pin(dest, d.addr, false, 3, 3)
          SC.auto_detector(dest, d, "main")
        end
      else
        -- (a helper that came along in a rack keeps its channels, unless a sidechain of this track has them)
        if d.sc then
          local used = {}
          for _, n in pairs(State.tree.nodes) do
            if n.kind == "sc" and n ~= d.sc then used[SC.channel(dest, n)] = true end
          end
          local channel = SC.channel(dest, d.sc)
          if used[channel] then
            channel = 2
            while used[channel] do channel = channel + 2 end
            r.TrackFX_SetParam(dest, d.sc.addr, SCP.CH, channel)
          end
        end
        Op.sc_source(dest, fx_guid, src)
        d = Op.node(dest, fx_guid)
        if d and d.sc then
          for p, value in pairs(note.params) do r.TrackFX_SetParam(dest, d.sc.addr, p, value) end
          local ri = SC.receive(dest, SC.channel(dest, d.sc))
          if ri then
            for key, value in pairs(note.send) do r.SetTrackSendInfo_Value(dest, -1, ri, key, value) end
          end
          if not note.on then Op.sc_enable(dest, fx_guid, false) end
        end
      end
    end
  end
end
-- after a device was moved away from `tr`: the receives that fed its sidechains there, unless a sidechain
-- still on the track uses the same channels
function Op.sc_left_behind(tr, notes)
  traverse(tr)
  local used = {}
  for _, n in pairs(State.tree.nodes) do
    if n.kind == "sc" then used[SC.channel(tr, n)] = true end
  end
  for _, note in ipairs(notes or {}) do
    if note.src and not used[note.channel] then
      local ri, src = SC.receive(tr, note.channel)
      if ri and src == note.src then r.RemoveTrackSend(tr, -1, ri) end
    end
  end
end

---------------------------------------------------------------------------
-- Rack presets : the rack is saved as a normal REAPER FX
-- chain (FXChains/<name>.RfxChain, so it also shows up in the FX browser and
-- Quick Adder). Macro names, colors and mappings go into "<name>.RfxChain.fxdr".
---------------------------------------------------------------------------

local Preset = {}

function Preset.dir() return r.GetResourcePath() .. "/FXChains" end

local function chunk_lines(chunk)
  local lines = {}
  for l in (chunk .. "\n"):gmatch("(.-)\r?\n") do lines[#lines + 1] = l end
  return lines
end

-- the text of one FX (BYPASS ... <block> ... FXID ... WAK) inside a track chunk
function Preset.extract(tr, guid)
  local ok, chunk = r.GetTrackStateChunk(tr, "", false)
  if not ok then return end
  local lines = chunk_lines(chunk)
  local stack, closed = {}, {}
  for i, line in ipairs(lines) do
    local trimmed = line:match("^%s*(.-)%s*$")
    if trimmed:sub(1, 1) == "<" then
      stack[#stack + 1] = i
    elseif trimmed == ">" then
      local a = table.remove(stack)
      closed[#stack] = { a, i }
    elseif trimmed:upper() == ("FXID " .. guid):upper() then
      local blk = closed[#stack]
      if not blk then return end
      local a, b = blk[1], i
      if a > 1 and lines[a - 1]:match("^%s*BYPASS") then a = a - 1 end
      if lines[i + 1] and lines[i + 1]:match("^%s*WAK") then b = i + 1 end
      local out = {}
      for k = a, b do out[#out + 1] = lines[k] end
      return table.concat(out, "\n")
    end
  end
end

-- path of a node relative to rack R: "1.0.3" (0-based child positions)
local function rel_path(R, d)
  local parts = {}
  while d and d ~= R do
    table.insert(parts, 1, d.pos)
    d = d.parent
  end
  if d ~= R then return nil end
  return table.concat(parts, ".")
end

function Preset.save(tr, R_guid)
  local R = Op.node(tr, R_guid)
  if not R then return end
  local ok, name = Modal.inputs("Save rack preset", 1, "Preset name:,extrawidth=200", R.name)
  if not ok or name:match("^%s*$") then return end
  name = name:gsub('[\\/:%*%?"<>|]', "_")
  local text = Preset.extract(tr, R.guid)
  if not text then
    r.MB("Could not read the rack from the track.", TITLE, 0)
    return
  end
  r.RecursiveCreateDirectory(Preset.dir(), 0)
  local path = Preset.dir() .. "/" .. name .. ".RfxChain"
  local file = io.open(path, "rb")
  if file then
    file:close()
    if r.MB("A preset named \"" .. name .. "\" exists. Overwrite it?", TITLE, 4) ~= 6 then return end
  end
  -- (saved whole or not at all: a preset saved over stays as it was when the disk is full)
  local saved, why = U.save(path, text .. "\n")
  if not saved then
    r.MB("Could not write " .. path .. (why and ("\n\n" .. tostring(why)) or ""), TITLE, 0)
    return
  end
  -- macro names / colors / mappings (stored by position, GUIDs change on load)
  local st = rack_state(tr, R)
  local text = rstate.text(st, function(m) return State.tree.nodes[m.guid] and rel_path(R, State.tree.nodes[m.guid]) end,
    { "fxdr_rack=1", "m=" .. (st.macros and 1 or 0), "c=" .. (st.chains and 1 or 0), "z=" .. (st.zones and 1 or 0),
      "n=" .. st.n })
  if not U.save(path .. ".fxdr", text .. "\n") then
    r.MB("The preset's FX are saved, but not its macro names, colors and mappings: could not write\n" .. path .. ".fxdr", TITLE, 0)
    return
  end
  State.status = "Saved rack preset: " .. name
end

-- rack presets (have a .fxdr file) and other FX chains in FXChains/
function Preset.list()
  local racks, chains = {}, {}
  local i = 0
  while true do
    local fn = r.EnumerateFiles(Preset.dir(), i)
    if type(fn) ~= "string" then break end
    if fn:match("%.[Rr][Ff][Xx][Cc][Hh][Aa][Ii][Nn]$") then
      local file = io.open(Preset.dir() .. "/" .. fn .. ".fxdr", "rb")
      if file then
        file:close()
        racks[#racks + 1] = fn
      else
        chains[#chains + 1] = fn
      end
    end
    i = i + 1
  end
  table.sort(racks)
  table.sort(chains)
  return racks, chains
end

-- a menu's name for an FX chain file, and what its entry does: inserted as one undo point (a rack preset
-- then selected and shown)
function Preset.label(fn) return (fn:gsub("%.[Rr][Ff][Xx][Cc][Hh][Aa][Ii][Nn]$", "")) end
function Preset.inserter(tr, fn, rack)
  return function()
    queue(rack and "Insert rack preset" or "Insert FX chain", function()
      local g, why = Preset.insert(tr, fn)
      if why then error({ msg = Preset.label(fn) .. ": " .. why }) end
      if rack and g then
        select_only(g)
        State.reveal = g
      end
    end)
  end
end

-- insert an FX chain file at the end of the track; returns the GUID of its last FX, or nil and why not
-- (the file can't be read, or is damaged: see U.chunk_add_fx)
function Preset.insert(tr, fn)
  local file = io.open(Preset.dir() .. "/" .. fn, "rb")
  if not file then return nil, "The file can't be read." end
  local text = file:read("*a")
  file:close()
  local last
  text = text:gsub("FXID {[%x%-]+}", function()
    last = r.genGuid("")
    return "FXID " .. last
  end)
  local ok, chunk = r.GetTrackStateChunk(tr, "", false)
  if not ok then return nil, "Could not read the track." end
  local with_chain, why = U.chunk_add_fx(chunk, text)
  if not with_chain then return nil, why end
  r.SetTrackStateChunk(tr, with_chain, false)
  traverse(tr)
  -- restore the rack's macro names, colors and mappings
  local file = io.open(Preset.dir() .. "/" .. fn .. ".fxdr", "rb")
  local R = last and State.tree.nodes[last]
  if file and R and R.kind == "rack" then
    local st = { macros = true, chains = true, zones = false, n = 8, names = {}, maps = {}, colors = {}, cscroll = 0 }
    -- (a mapping's target by its path in the rack: "1.0.3")
    rstate.parse(st, file:lines(), function(pth)
      if not pth:match("^[%d%.]+$") then return nil end
      local node = R
      for pos in pth:gmatch("%d+") do node = node and node.children and node.children[tonumber(pos) + 1] end
      return node and node.guid
    end)
    rstate[tostring(tr) .. R.guid] = nil
    save_rack_state(tr, R, st)
    rstate[tostring(tr) .. R.guid] = st
  end
  if file then file:close() end
  return last
end

local function apply_solo(tr, R)
  local any = false
  for _, ch in ipairs(R.chains) do
    if ch.mixer and r.TrackFX_GetParam(tr, ch.mixer.addr, MX.SOLO) >= 0.5 then any = true end
  end
  for _, ch in ipairs(R.chains) do
    if ch.mixer then
      local solo = r.TrackFX_GetParam(tr, ch.mixer.addr, MX.SOLO) >= 0.5
      r.TrackFX_SetParam(tr, ch.mixer.addr, MX.SOLOMUTE, (any and not solo) and 1 or 0)
    end
  end
end

---------------------------------------------------------------------------
-- Device actions
---------------------------------------------------------------------------

-- Center a floating plug-in on the monitor containing its device, the first
-- time it opens. Keep the fork clear so the same button can close the window
-- again. After that first placement the window belongs to the user: REAPER
-- reopens it wherever they left it, and re-centering on every click of the fork
-- would throw that away. Which windows have been placed is remembered across
-- runs, so a position survives restarting the script or REAPER.
Drag.window_place_pending = {}
function Drag.place_window(tr, d)
  if not (HAS_JS and U.anchor_windows() and d.x and d.y) then return end
  if select(2, U.rack_list("placed_windows"))[d.guid] then
    Drag.window_place_pending[d.guid] = nil
    return
  end
  local hwnd = r.TrackFX_GetFloatingWindow(tr, d.addr)
  if not hwnd then
    Drag.window_place_pending[d.guid] = Drag.window_place_pending[d.guid]
      or { tr = tr, d = d, project = r.EnumProjects(-1, ""), since = r.time_precise() }
    return
  end
  Drag.window_place_pending[d.guid] = nil
  local _, left, top, rr, bottom = r.JS_Window_GetRect(hwnd)
  local ww, wh = abs(rr - left), abs(bottom - top)
  local fork_x, fork_y = gfx.clienttoscreen(floor(d.x + px(43)), floor(d.y + D.head / 2))
  local vl, vt, vr, vb = r.my_getViewport(0, 0, 0, 0, fork_x, fork_y, fork_x + 1, fork_y + 1, true)
  local nx = clamp(floor((vl + vr - ww) / 2), vl, max(vl, vr - ww))
  local ny = clamp(floor((vt + vb - wh) / 2), vt, max(vt, vb - wh))
  local gap = px(22)
  if fork_x >= nx - gap and fork_x <= nx + ww + gap
    and fork_y >= ny - gap and fork_y <= ny + wh + gap then
    if fork_y - wh - gap >= vt then
      ny = fork_y - wh - gap
    elseif fork_y + gap + wh <= vb then
      ny = fork_y + gap
    elseif fork_x + gap + ww <= vr then
      nx = fork_x + gap
    elseif fork_x - ww - gap >= vl then
      nx = fork_x - ww - gap
    else ny = clamp(fork_y - wh - gap, vt, max(vt, vb - wh)) end
  end
  U.mark_placed(d.guid)
  r.JS_Window_Move(hwnd, nx, ny)
end

function Drag.update_window_placement()
  local project, now = r.EnumProjects(-1, ""), r.time_precise()
  for guid, pending in pairs(Drag.window_place_pending) do
    if pending.project ~= project or now - pending.since > 5
      or not r.ValidatePtr2(project, pending.tr, "MediaTrack*")
      or r.TrackFX_GetFXGUID(pending.tr, pending.d.addr) ~= guid then
      Drag.window_place_pending[guid] = nil
    else
      Drag.place_window(pending.tr, pending.d)
    end
  end
end

-- "yabridge fix": some bridged plug-ins only apply changes with their editor open.
-- Let a knob move first, then open the editor invisibly and resend its final value.
State.Ghost = { list = {}, open_delay = 0.25 }

function State.Ghost.key(tr, guid, project)
  -- (a track that's gone -- a new project in the tab, the track deleted -- has no GUID: no entry is its)
  local ok, tg = pcall(r.GetTrackGUID, tr)
  return tostring(project or r.EnumProjects(-1, "")) .. ":" .. (ok and tg or "gone") .. ":" .. guid
end

function State.Ghost.capture_window(ghost, addr, now)
  local hwnd = ghost.hwnd or r.TrackFX_GetFloatingWindow(ghost.tr, addr)
  if not hwnd or ghost.hwnd then return end
  ghost.hwnd, ghost.ready_at = hwnd, now
  if r.APIExists("JS_Window_SetOpacity") then r.JS_Window_SetOpacity(hwnd, "ALPHA", 0) end
  local _, left, top = r.JS_Window_GetRect(hwnd)
  ghost.l, ghost.t0 = left, top
  State.Ghost.remember_home(ghost.guid, left, top)
  r.JS_Window_Move(hwnd, -30000, -30000)
  if ghost.focus then r.JS_Window_SetFocus(ghost.focus) end
  ghost.focus = nil
end

-- a plug-in run through yabridge (a Windows plug-in): its file (REAPER's fx_ident) is yabridge's
-- chainloader -- in a yabridge folder, or a small library that names it. Native plug-ins (REAPER's own,
-- the Band EQ's ReaEQ, Linux builds) take changes without their editor, and an editor opened for nothing
-- adds REAPER's own undo point to each of ours. (Read once a file, at most 512 KB.)
State.Ghost.bridged_cache = {}
function State.Ghost.bridged(tr, d)
  local ok, ident = r.TrackFX_GetNamedConfigParm(tr, d.addr, "fx_ident")
  local path = ok and ident:gsub("<.*$", "") or ""
  if path == "" then return false end
  local cached = State.Ghost.bridged_cache[path]
  if cached ~= nil then return cached end
  local yes = path:lower():find("[/\\]yabridge[/\\]") ~= nil
  if not yes then
    local file = path
    -- (a VST3 bundle: its Linux library inside)
    if path:match("%.vst3$") then
      local base = path:match("([^/\\]+)%.vst3$") or ""
      file = path .. "/Contents/x86_64-linux/" .. base .. ".so"
    end
    local f = io.open(file, "rb")
    if f then
      local head = f:read(524288) or ""
      f:close()
      yes = head:find("yabridge", 1, true) ~= nil
    end
  end
  State.Ghost.bridged_cache[path] = yes
  return yes
end

function State.Ghost.touch(tr, d)
  if not (cfg.yabridge_fix and HAS_JS) or not d or d.kind ~= "fx" or d.typ == "JS" then return end
  if not State.Ghost.bridged(tr, d) then return end
  local now = r.time_precise()
  local project = d.project or r.EnumProjects(-1, "")
  local key = State.Ghost.key(tr, d.guid, project)
  local ghost = State.Ghost.list[key]
  if State.active and State.active.drag and M.lb then return ghost end
  local prev
  if not ghost then
    if r.TrackFX_GetFloatingWindow(tr, d.addr) then return end
    prev = r.JS_Window_GetFocus()
    r.TrackFX_Show(tr, d.addr, 3)
    ghost = { project = project, tr = tr, guid = d.guid, born = now, focus = prev }
    State.Ghost.list[key] = ghost
  elseif ghost.closed then
    prev = r.JS_Window_GetFocus()
    r.TrackFX_Show(tr, d.addr, 3)
    ghost.closed, ghost.hwnd, ghost.ready_at = nil, nil, nil
    ghost.born, ghost.focus = now, prev
  end
  ghost.t = now
  State.Ghost.capture_window(ghost, d.addr, now)
  if prev then r.JS_Window_SetFocus(prev) end
  return ghost
end

function State.Ghost.queue_value(gesture, p, value)
  if not gesture then return end
  gesture.pending = gesture.pending or {}
  gesture.pending[p] = { value = value }
end

function State.Ghost.discard_value(tr, d, p)
  local gesture = State.Ghost.list[State.Ghost.key(tr, d.guid, d.project)]
  if gesture and gesture.pending then gesture.pending[p] = nil end
end

local function ghost_restore(ghost)
  if ghost.hwnd and r.JS_Window_IsWindow(ghost.hwnd) then
    -- put it back where it was so REAPER doesn't remember the off-screen position
    if ghost.l then r.JS_Window_Move(ghost.hwnd, ghost.l, ghost.t0) end
  end
end

-- Find an FX without rebuilding the current track's cached rack tree. MIDI can
-- target another track while the user is looking at this one.
function State.Ghost.find_fx(tr, guid)
  local function search(addr, depth)
    if r.TrackFX_GetFXGUID(tr, addr) == guid then return addr end
    if depth >= 16 or not HAS_RACKS then return nil end
    local count = tonumber(gcp(tr, addr, "container_count") or "") or 0
    for i = 0, count - 1 do
      local child = tonumber(gcp(tr, addr, "container_item." .. i) or "")
      if child then
        local found = search(child, depth + 1)
        if found then return found end
      end
    end
  end
  for i = 0, r.TrackFX_GetCount(tr) - 1 do
    local found = search(i, 0)
    if found then return found end
  end
end

function State.Ghost.close(tr, guid, project)
  local key = project and r.ValidatePtr2(project, tr, "MediaTrack*")
    and State.Ghost.key(tr, guid, project)
  local gesture = key and State.Ghost.list[key]
  if not gesture then
    for candidate, entry in pairs(State.Ghost.list) do
      if entry.tr == tr and entry.guid == guid and (not project or entry.project == project) then
        key, gesture = candidate, entry
        break
      end
    end
  end
  if not gesture then return end
  if gesture.closed then return end
  if gesture.pending and r.ValidatePtr2(gesture.project, gesture.tr, "MediaTrack*") then
    local addr = State.Ghost.find_fx(gesture.tr, guid)
    if addr then
      for p, pending in pairs(gesture.pending) do
        if abs(r.TrackFX_GetParamNormalized(gesture.tr, addr, p) - pending.value) > 0.0001 then
          r.TrackFX_SetParamNormalized(gesture.tr, addr, p, pending.value)
        end
      end
    end
  end
  ghost_restore(gesture)
  if r.ValidatePtr2(gesture.project, gesture.tr, "MediaTrack*") then
    local index = State.Ghost.find_fx(gesture.tr, guid)
    if index then
      -- REAPER's hidden editor is an implementation detail, not a user edit.
      -- Temporarily use its built-in preference for skipping FX-close undo
      -- points, then restore the user's preference even if closing fails.
      local ok, raw = r.get_config_var_string("fxfloat_focus")
      local flags = ok and tonumber(raw)
      if flags and r.set_config_var_string("fxfloat_focus", tostring(flags | 65536), 0) ~= 0 then
        local closed, err = pcall(r.TrackFX_Show, gesture.tr, index, 2)
        r.set_config_var_string("fxfloat_focus", raw, 0)
        if not closed then error(err) end
      else
        r.TrackFX_Show(gesture.tr, index, 2)
      end
    end
  end
  if gesture.pending and next(gesture.pending) then
    gesture.closed = true
    for _, pending in pairs(gesture.pending) do pending.match_at = nil end
  else
    State.Ghost.list[key] = nil
  end
end

-- the user wants to see a ghost window: make it a normal window again
function State.Ghost.reveal(tr, guid)
  local key = State.Ghost.key(tr, guid)
  local ghost = State.Ghost.list[key]
  if not ghost then return false end
  State.Ghost.list[key] = nil
  if ghost.closed then return false end
  ghost_restore(ghost)
  if ghost.hwnd and r.APIExists("JS_Window_SetOpacity") then r.JS_Window_SetOpacity(ghost.hwnd, "ALPHA", 1) end
  return true
end

function State.Ghost.update(tr)
  local now = r.time_precise()
  for key, gesture in pairs(State.Ghost.list) do
    if gesture.pending and r.ValidatePtr2(gesture.project, gesture.tr, "MediaTrack*") then
      local addr = State.Ghost.find_fx(gesture.tr, gesture.guid)
      if addr then
        if not gesture.closed then State.Ghost.capture_window(gesture, addr, now) end
        if gesture.ready_at or gesture.closed then
          for p, pending in pairs(gesture.pending) do
            local actual = r.TrackFX_GetParamNormalized(gesture.tr, addr, p)
            if abs(actual - pending.value) > 0.0001 then
              pending.match_at = nil
              if not pending.last_write or now - pending.last_write >= 0.1 then
                r.TrackFX_SetParamNormalized(gesture.tr, addr, p, pending.value)
                pending.last_write = now
              end
            elseif gesture.closed then
              pending.match_at = pending.match_at or now
            end
          end
        end
      else
        gesture.pending = nil
      end
    end
    if gesture.closed then
      -- The editor can restore an old value after it closes. Release the knob
      -- only after REAPER reads back the desired value for two seconds.
      local confirmed = gesture.pending and next(gesture.pending)
      if confirmed then
        for _, pending in pairs(gesture.pending) do
          if not pending.match_at or now - pending.match_at < 2 then
            confirmed = false
            break
          end
        end
      end
      if confirmed or not gesture.pending or not next(gesture.pending)
        or not r.ValidatePtr2(gesture.project, gesture.tr, "MediaTrack*") then
        State.Ghost.list[key] = nil
      end
    else
      local busy = State.active and (State.active.drag or State.active.changed) and now - gesture.t < 30
      local pending = gesture.pending and next(gesture.pending)
      local settled = not pending or (gesture.ready_at and now - gesture.ready_at >= 2)
      local expired = now - gesture.t > 4 and (settled or now - gesture.t > 8)
      if (tr and gesture.tr ~= tr and not pending)
        or (expired and not busy)
        or not r.ValidatePtr2(gesture.project, gesture.tr, "MediaTrack*") then
        State.Ghost.close(gesture.tr, gesture.guid, gesture.project)
      end
    end
  end
end

-- Where a plug-in's window was before its first hidden editor. The move off-screen can reach REAPER as the
-- window's place (a window manager clamps it to the edge of a screen, often the other one), so the next
-- time the window opens somewhere else it is put back there -- once: a window moved by hand stays.
-- Kept across sessions (FX GUIDs are unique).
State.Ghost.homes = nil
function State.Ghost.load_homes()
  if State.Ghost.homes then return end
  State.Ghost.homes = {}
  local now = os.time()
  for g, l, t, at in (r.GetExtState(EXT, "ghost_homes") or ""):gmatch("([^=;]+)=(%-?%d+),(%-?%d+),?(%d*)") do
    at = tonumber(at) or now
    if now - at < 30 * 86400 then State.Ghost.homes[g] = { l = tonumber(l), t = tonumber(t), at = at } end
  end
end
function State.Ghost.save_homes()
  local list = {}
  for g, h in pairs(State.Ghost.homes) do list[#list + 1] = { g, h } end
  table.sort(list, function(a, b) return a[2].at > b[2].at end)
  local t = {}
  for k = 1, min(#list, 64) do
    local g, h = list[k][1], list[k][2]
    t[#t + 1] = g .. "=" .. floor(h.l) .. "," .. floor(h.t) .. "," .. floor(h.at)
  end
  r.SetExtState(EXT, "ghost_homes", table.concat(t, ";"), true)
end
function State.Ghost.remember_home(guid, left, top)
  State.Ghost.load_homes()
  if State.Ghost.homes[guid] or not left or left <= -10000 or top <= -10000 then return end
  State.Ghost.homes[guid] = { l = left, t = top, at = os.time() }
  State.Ghost.save_homes()
end
-- (twice a second: each track's plug-ins by GUID; inside racks only on the track shown)
function State.Ghost.check_homes(now, shown)
  State.Ghost.load_homes()
  if not next(State.Ghost.homes) or now - (State.Ghost.homes_t or 0) < 0.5 then return end
  State.Ghost.homes_t = now
  local hidden = {}
  for _, g in pairs(State.Ghost.list) do
    if not g.closed then hidden[g.guid] = true end
  end
  local changed = false
  local function fix(t_, addr, guid)
    local h = State.Ghost.homes[guid]
    local hwnd = r.TrackFX_GetFloatingWindow(t_, addr)
    if not hwnd then return end
    local _, left, top = r.JS_Window_GetRect(hwnd)
    if left and (abs(left - h.l) > 40 or abs(top - h.t) > 40) then r.JS_Window_Move(hwnd, h.l, h.t) end
    State.Ghost.homes[guid] = nil
    changed = true
  end
  for i = 0, r.CountTracks(0) - 1 do
    local t_ = r.GetTrack(0, i)
    for k = 0, r.TrackFX_GetCount(t_) - 1 do
      local guid = r.TrackFX_GetFXGUID(t_, k)
      if guid and State.Ghost.homes[guid] and not hidden[guid] then fix(t_, k, guid) end
    end
  end
  if shown and r.ValidatePtr2(0, shown, "MediaTrack*") then
    for guid in pairs(State.Ghost.homes) do
      if not hidden[guid] then
        local addr = State.Ghost.find_fx(shown, guid)
        if addr and addr >= 0x2000000 then fix(shown, addr, guid) end
      end
    end
  end
  if changed then State.Ghost.save_homes() end
end

function State.Ghost.close_all(tr)
  for _, gesture in pairs(State.Ghost.list) do
    if (not tr or gesture.tr == tr) and (not tr or not gesture.pending or not next(gesture.pending)) then
      State.Ghost.close(gesture.tr, gesture.guid, gesture.project)
    end
  end
end

-- A manual knob drag owns its target until the plug-in has caught up. The
-- hidden editor helps bridged plug-ins, but is not the source of that target.
KnobSync = { list = {}, undo_cursor = {} }

-- A pending bridge write belongs to the edit just made. It must not replay
-- that value after REAPER restores an earlier FX state through undo.
function KnobSync.cancel_project(project)
  for key, pending in pairs(KnobSync.list) do
    if pending.project == project then KnobSync.forget(key, pending) end
  end
end

function KnobSync.observe_undo()
  if not r.APIExists("Undo_GetCurEntry") then return end
  local project = r.EnumProjects(-1, "")
  local current = r.Undo_GetCurEntry(project)
  local previous = KnobSync.undo_cursor[project]
  if previous and current < previous then KnobSync.cancel_project(project) end
  KnobSync.undo_cursor[project] = current
end

function KnobSync.key(tr, d, p)
  return State.Ghost.key(tr, d.guid, d.project) .. ":" .. p
end

function KnobSync.value(tr, d, p)
  local pending = KnobSync.list[KnobSync.key(tr, d, p)]
  return pending and pending.value
end

function KnobSync.forget(key, pending)
  KnobSync.list[key] = nil
  State.Ghost.discard_value(pending.tr,
    { guid = pending.guid, project = pending.project }, pending.p)
end

function KnobSync.discard(tr, d, p)
  local key = KnobSync.key(tr, d, p)
  local pending = KnobSync.list[key]
  if pending then KnobSync.forget(key, pending) end
end

function KnobSync.finish(tr, d, p)
  local pending = KnobSync.list[KnobSync.key(tr, d, p)]
  if pending then pending.editing, pending.matched_at = false, nil end
end

function KnobSync.claim(tr, d, p, value, ui_id, editing)
  -- A previous edit may still have a hidden-editor retry queued. Once the
  -- user supplies a new value, that retry is stale; otherwise Ghost.update()
  -- and this drag write alternate between the old and new values.
  State.Ghost.discard_value(tr, d, p)
  local key = KnobSync.key(tr, d, p)
  local pending = KnobSync.list[key] or {}
  local first_drag = not pending.editing
  pending.tr, pending.project, pending.guid, pending.p =
    tr, d.project or r.EnumProjects(-1, ""), d.guid, p
  pending.ui_id, pending.value = ui_id, value
  pending.editing, pending.matched_at = editing, nil
  pending.last_write = r.time_precise()
  pending.last_user_at = pending.last_write
  if editing and first_drag and State.active and State.active.undo_base then
    pending.undo_base = State.active.undo_base
  end
  KnobSync.list[key] = pending
end

function KnobSync.editor_focused(pending, addr)
  if not HAS_JS or not r.APIExists("JS_Window_GetFocus")
    or not r.APIExists("JS_Window_FromPoint")
    or not r.APIExists("JS_Window_IsChild") then return false end
  local ghost = State.Ghost.list[State.Ghost.key(pending.tr, pending.guid, pending.project)]
  if ghost and not ghost.closed then return false end
  local hwnd = r.TrackFX_GetFloatingWindow(pending.tr, addr)
  local focus = hwnd and r.JS_Window_GetFocus()
  if not focus or (focus ~= hwnd and not r.JS_Window_IsChild(hwnd, focus)) then return false end
  local sx, sy = r.GetMousePosition()
  local under = r.JS_Window_FromPoint(sx, sy)
  return under == hwnd or (under and r.JS_Window_IsChild(hwnd, under)) or false
end

function KnobSync.update()
  local now = r.time_precise()
  local project = r.EnumProjects(-1, "")
  for key, pending in pairs(KnobSync.list) do
    local tr = pending.tr
    if pending.project ~= project or not r.ValidatePtr2(project, tr, "MediaTrack*")
      or Op.automated(tr, pending.guid, pending.p) then
      KnobSync.forget(key, pending)
    else
      if pending.editing and (not State.active or State.active.id ~= pending.ui_id) then
        pending.editing, pending.matched_at = false, nil
      end
      local addr = State.Ghost.find_fx(tr, pending.guid)
      if not addr then
        KnobSync.forget(key, pending)
      else
        local actual = r.TrackFX_GetParamNormalized(tr, addr, pending.p)
        if abs(actual - pending.value) > 0.0001 then
          if pending.editing then
            -- The drag already sent its newest value. A bridged editor may
            -- report an earlier value while catching up; replaying on a timer
            -- during the drag makes the audible gain pulse. Retry on release.
            pending.matched_at = nil
          elseif now - pending.last_user_at >= 0.5
            and KnobSync.editor_focused(pending, addr) then
            -- A change made in the visible plug-in takes over an idle knob.
            KnobSync.forget(key, pending)
          else
            pending.matched_at = nil
            if now - pending.last_write >= 0.1 then
              r.TrackFX_SetParamNormalized(tr, addr, pending.p, pending.value)
              pending.last_write = now
            end
          end
        else
          local ghost = State.Ghost.list[State.Ghost.key(tr, pending.guid, project)]
          if pending.editing or (ghost and not ghost.closed) then
            pending.matched_at = nil
          else
            pending.matched_at = pending.matched_at or now
            if now - pending.matched_at >= 2 then KnobSync.forget(key, pending) end
          end
        end
      end
    end
  end
end

local function toggle_window(tr, d)
  if State.Ghost.reveal(tr, d.guid) then
    Drag.place_window(tr, d)
    return
  end
  if d.floating then
    r.TrackFX_Show(tr, d.addr, 2)
    return
  end
  if cfg.single_window then
    for _, node in pairs(State.tree.nodes) do
      if node ~= d and node.floating and not State.Ghost.list[State.Ghost.key(tr, node.guid)] then r.TrackFX_Show(tr, node.addr, 2) end
    end
  end
  r.TrackFX_Show(tr, d.addr, 3)
  Drag.place_window(tr, d)
end

local function custom_action_id()
  local s = cfg.add_custom or ""
  local n = tonumber(s)
  if n then return n end
  if s == "" then return 0 end
  if s:sub(1, 1) ~= "_" then s = "_" .. s end
  return r.NamedCommandLookup(s)
end

State.action_name_cache = {}
local function custom_action_name()
  local key = cfg.add_custom
  if State.action_name_cache[key] then return State.action_name_cache[key] end
  local name = key
  local id = custom_action_id()
  if id ~= 0 and r.APIExists("CF_GetCommandText") then
    local t = r.CF_GetCommandText(0, id)
    if t and t ~= "" then name = t:gsub("^Script: ", ""):gsub("%.lua$", "") end
  end
  State.action_name_cache[key] = name
  return name
end

-- shared with the MXS Browser: instruments (VSTi, VST3i, CLAPi, RS5k) go to the start of the chain
function Op.inst_first() return r.GetExtState(EXT, "inst_first") ~= "0" end
-- "the start": after the MIDI helpers that head the chain -- the MXS Piano Roll's note preview and the
-- Rack's MIDI tap -- which must come before the instrument (their notes go to what follows them).
-- The MXS Browser counts them the same way.
Op.HEAD_HELPERS = { "FX Piano Roll/fxpr_preview", "FX Device Rack/fxdr_midi_tap" }
function Op.chain_head(tr)
  local n = 0
  for i = 0, r.TrackFX_GetCount(tr) - 1 do
    local _, ident = r.TrackFX_GetNamedConfigParm(tr, i, "fx_ident")
    local helper = false
    for _, h in ipairs(Op.HEAD_HELPERS) do
      if (ident or ""):find(h, 1, true) then helper = true end
    end
    if not helper then break end
    n = n + 1
  end
  return n
end
function Op.is_inst(n)
  return n:match("^%u%w-i:") ~= nil or n:find("ReaSamplOmatic5000", 1, true) ~= nil
end

-- run the MXS Browser (or bring it to the front when it is already running)
function Op.open_browser()
  local path = U.sibling("MXS Browser.lua")
  if not path then
    r.MB("MXS Browser.lua was not found beside the MXS Chain or in\n" .. r.GetResourcePath() .. "/Scripts", TITLE, 0)
    return
  end
  local alive = tonumber(r.GetExtState("FXDeviceBrowser", "alive")) or 0
  if r.time_precise() - alive < 3 then
    r.SetExtState("FXDeviceBrowser", "focus", tostring(r.time_precise()), false)
    return
  end
  local id = r.AddRemoveReaScript(true, 0, path, true)
  if id and id ~= 0 then r.Main_OnCommand(id, 0) end
end

-- owner_guid: put the new FX into this chain/rack instead of the track's end
local function add_fx(tr, owner_guid)
  if not tr then return end
  select_track(tr)  -- add actions work on the selected track
  newfx.add_t = r.time_precise()
  newfx.add_vis = r.TrackFX_GetChainVisible(tr)
  newfx.pending = owner_guid
  if cfg.add_browser then
    Op.open_browser()
  elseif cfg.add_custom_on then
    local id = custom_action_id()
    if id == 0 then
      r.MB("Action not found:\n" .. tostring(cfg.add_custom), TITLE, 0)
      return
    end
    r.Main_OnCommand(id, 0)
  else
    r.Main_OnCommand(40271, 0) -- View: Show FX browser window
  end
end

-- Watch for FX that appear after "Add FX": move them into the target chain
-- and show only their plug-in window (not the FX chain window).
local function detect_new(tr)
  local vis = r.TrackFX_GetChainVisible(tr)
  local now = r.time_precise()
  if newfx.noflt and now < (newfx.noflt_until or 0) then
    for g in pairs(newfx.noflt) do
      local d = State.tree.nodes[g]
      if d and r.TrackFX_GetFloatingWindow(tr, d.addr) then r.TrackFX_Show(tr, d.addr, 2) end
    end
  end
  if newfx.resync or newfx.tr ~= tr then
    newfx.known = {}
    for node in pairs(State.tree.nodes) do newfx.known[node] = true end
    newfx.tr, newfx.resync = tr, false
    return
  end
  local new = {}
  for guid, node in pairs(State.tree.nodes) do
    if not newfx.known[guid] then
      new[#new + 1] = node
      newfx.known[guid] = true
    end
  end
  -- REAPER may pop up the chain window just after adding: close it again
  if now < newfx.hide_until and newfx.add_vis == -1 and vis ~= -1 then r.TrackFX_Show(tr, 0, 0) end
  if #new > 0 then
    -- added from elsewhere (the browser, REAPER's FX browser): keep the list's plug-ins windowless,
    -- and bring the new device into view
    newfx.noflt = newfx.noflt or {}
    local any
    for _, d in ipairs(new) do
      if not HIDDEN[d.kind] then
        any = d
        -- (menu: "Open plug-ins with sidechain expanded" -- its SC panel open, as the SC button opens it)
        if cfg.sc_expand and d.kind == "fx" and (d.inpins or 0) >= 4 then prefs.put("sc_open", d, true) end
        if Op.nowin(d) then
          if r.TrackFX_GetFloatingWindow(tr, d.addr) then r.TrackFX_Show(tr, d.addr, 2) end
          newfx.noflt[d.guid] = true
          newfx.noflt_until = now + 2
        end
      end
    end
    if any and now - newfx.add_t > 300 then State.reveal = any.guid end
  end
  if #new == 0 or now - newfx.add_t > 300 then return end

  newfx.add_t = 0
  table.sort(new, function(a, b) return a.addr < b.addr end)
  local owner = newfx.pending
  newfx.pending = nil
  local guids = {}
  for _, d in ipairs(new) do
    if not HIDDEN[d.kind] then guids[#guids + 1] = d.guid end
  end
  local first = Op.inst_first()
  if owner and #guids > 0 then
    queue("Insert FX into chain", function()
      for _, guid in ipairs(guids) do
        local o = Op.node(tr, owner)
        if not o then return end
        local d = State.tree.nodes[guid]
        Op.move(tr, guid, owner, (first and d and d.inst) and 0 or chain_end(o))
        Op.set(tr, guid, "parallel", 0)
      end
    end)
  elseif first and #guids > 0 then
    -- an instrument added through the rack goes to the start of the chain (after its MIDI helpers: Op.chain_head)
    local head = Op.chain_head(tr)
    local moves = {}
    for _, guid in ipairs(guids) do
      local d = State.tree.nodes[guid]
      if d and d.inst and d.parent == nil and d.pos ~= head then moves[#moves + 1] = guid end
    end
    if #moves > 0 then
      queue("Move instrument to the start", function()
        for i = #moves, 1, -1 do Op.move(tr, moves[i], nil, Op.chain_head(tr)) end
      end)
    end
  end
  if #guids > 0 then
    State.reveal = guids[#guids]
    -- never leave the FX chain window open because of an add from the rack
    newfx.hide_until = now + 1.5
    -- REAPER's "auto-float new FX" can open windows the user doesn't want: close those
    newfx.noflt, newfx.noflt_until = {}, now + 2
    for _, guid in ipairs(guids) do
      local d = State.tree.nodes[guid]
      local want = Op.want_window(d)
      if not want then newfx.noflt[guid] = true end
    end
    if newfx.add_vis == -1 and vis ~= -1 then r.TrackFX_Show(tr, 0, 0) end
    for i = #guids, 1, -1 do
      local d = State.tree.nodes[guids[i]]
      if Op.want_window(d) then
        newfx.float = guids[i]
        break
      end
    end
  end
  if #guids > 0 then select_only(guids[#guids]) end
end

ctx.SC, ctx.Preset, ctx.apply_solo, ctx.toggle_window = SC, Preset, apply_solo, toggle_window
ctx.custom_action_id, ctx.custom_action_name = custom_action_id, custom_action_name
ctx.add_fx, ctx.detect_new = add_fx, detect_new
