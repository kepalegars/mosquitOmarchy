-- @license MIT
-- The selected track and its FX tree, parameters, rack state and the shared state. Part of MXS Chain.

local ctx = ...
local r, EXT, HAS_NAMED, HAS_IDENT = ctx.r, ctx.EXT, ctx.HAS_NAMED, ctx.HAS_IDENT
local HAS_TRACK2, HAS_RACKS, floor, max = ctx.HAS_TRACK2, ctx.HAS_RACKS, ctx.floor, ctx.max
local abs, clamp, State, cfg, prefs = ctx.abs, ctx.clamp, ctx.State, ctx.cfg, ctx.prefs
local MACRO_COUNT, Drag = ctx.MACRO_COUNT, ctx.Drag

---------------------------------------------------------------------------
-- Track
---------------------------------------------------------------------------

local lock = {}       -- { guid, tr } when locked to a track
State.last_tr = nil

local function track_by_guid(guid, project)
  project = project or 0
  local master = r.GetMasterTrack(project)
  if r.GetTrackGUID(master) == guid then return master end
  for i = 0, r.CountTracks(project) - 1 do
    local tr = r.GetTrack(project, i)
    if r.GetTrackGUID(tr) == guid then return tr end
  end
end

-- the selected track; when nothing is selected the rack keeps showing the
-- last track instead of going blank
local function current_track()
  if lock.guid then
    if not (lock.tr and r.ValidatePtr2(0, lock.tr, "MediaTrack*")) then lock.tr = track_by_guid(lock.guid) end
    if lock.tr then return lock.tr end
    lock.guid = nil
  end
  local tr
  if HAS_TRACK2 then tr = r.GetSelectedTrack2(0, 0, true) else tr = r.GetSelectedTrack(0, 0) end
  if tr then return tr end
  if State.last_tr and r.ValidatePtr2(0, State.last_tr, "MediaTrack*") then return State.last_tr end
end

local function select_track(tr)
  if not tr then return end
  if tr == r.GetMasterTrack(0) then
    if r.GetMediaTrackInfo_Value(tr, "I_SELECTED") == 0 then
      r.SetMediaTrackInfo_Value(tr, "I_SELECTED", 1)
    end
  elseif not r.IsTrackSelected(tr) then
    r.SetOnlyTrackSelected(tr)
  end
end

local function track_label(tr)
  if tr == r.GetMasterTrack(0) then return "MASTER" end
  local number = floor(r.GetMediaTrackInfo_Value(tr, "IP_TRACKNUMBER"))
  local _, name = r.GetSetMediaTrackInfo_String(tr, "P_NAME", "", false)
  if name == "" then name = "Track " .. number end
  return number .. "   " .. name
end

local function track_color(tr)
  local c = r.GetTrackColor(tr)
  if not c or c == 0 then return nil end
  local rr, gg, bb = r.ColorFromNative(c & 0xFFFFFF)
  return { rr / 255, gg / 255, bb / 255 }
end

---------------------------------------------------------------------------
-- FX tree
--
-- Every FX (including FX inside containers) is a node, cached by GUID so UI
-- state survives between frames. Nodes are re-read every frame.
-- Container addressing (REAPER 7): a child at 0-based position p of container
-- X has address 0x2000000 + X.b + (p+1) * X.place * (X.pcount+1), where b is
-- X's address without the flag, place its digit's place value and pcount the
-- size of the list X lives in.
---------------------------------------------------------------------------

local cache = {}                       -- track .. guid -> node (an FX chain or template loaded twice repeats its FXIDs)
State.Ghost = nil                            -- (yabridge fix, below: its hidden windows aren't "floating")
State.tree = { nodes = {}, root = {}, n = 0 }

local function gcp(tr, addr, key)
  local ok, v = r.TrackFX_GetNamedConfigParm(tr, addr, key)
  if ok then return v end
end

local function scp(tr, addr, key, v)
  return r.TrackFX_SetNamedConfigParm(tr, addr, key, tostring(v))
end

-- "VST3: EQ 3 (Vendor)" -> "EQ 3"
local function clean_name(full)
  local t = full:gsub("^%u%w*:%s*", "", 1):gsub("%s*%b()%s*$", "", 1)
  return t ~= "" and t or full
end

-- names older versions gave their devices, shown as they are called now (the project keeps the old one)
-- (in T: the main chunk is at Lua's limit of 200 locals)
State.tree.OLD_NAMES = { { "^Audio Effect Rack", "FX Rack" }, { "^Parametric EQ", "Band EQ" }, { "^EQ Eight", "Band EQ" } }
function State.tree.current_name(n)
  for _, o in ipairs(State.tree.OLD_NAMES) do
    local m, k = n:gsub(o[1], o[2], 1)
    if k > 0 then return m end
  end
  return n
end

local function read_node(tr, addr, parent, pos, b, place, pcount)
  local guid = r.TrackFX_GetFXGUID(tr, addr) or ("#" .. addr)
  local ck = tostring(tr) .. guid
  local d = cache[ck]
  if not d then
    d = { guid = guid, scroll = 0 }
    cache[ck] = d
  end
  d.addr, d.parent, d.pos, d.b, d.place, d.pcount = addr, parent, pos, b, place, pcount
  d.tr = tr
  d.x = nil

  local _, name = r.TrackFX_GetFXName(tr, addr, "")
  if d.raw_name ~= name then
    d.raw_name = name
    local orig, renamed, typ = name, false, ""
    if HAS_NAMED then
      local o = gcp(tr, addr, "fx_name")
      if o and o ~= "" then orig = o end
      local rn = gcp(tr, addr, "renamed_name")
      renamed = rn ~= nil and rn ~= ""
      typ = gcp(tr, addr, "fx_type") or ""
    end
    if typ == "" then typ = orig:match("^(%u%w*):") or "" end
    d.inst = typ:match("i$") ~= nil or orig:match("^%u%w-i:") ~= nil or orig:find("ReaSamplOmatic5000", 1, true) ~= nil
    d.typ = typ:gsub("i$", "")  -- VST3i -> VST3
    d.renamed = renamed
    d.name = renamed and State.tree.current_name(name) or clean_name(name)
    d.full_name = orig
    d.np = nil
    local _, ip = r.TrackFX_GetIOSize(tr, addr)
    d.inpins = tonumber(ip) or 0
  end
  d.sc = nil
  d.extension = nil
  for _, extension in ipairs(DeviceAPI.list()) do
    if d.full_name:find(extension.desc, 1, true) then
      d.extension = extension
      break
    end
    for _, alias in ipairs(extension.aliases or {}) do
      if d.full_name:find(alias, 1, true) then
        d.extension = extension
        break
      end
    end
    if d.extension then break end
  end
  if d.extension and not d.renamed then d.name = d.extension.name end

  d.enabled = r.TrackFX_GetEnabled(tr, addr)
  d.offline = r.TrackFX_GetOffline(tr, addr)
  d.collapsed = prefs.fold_get(tr, guid)
  d.floating = r.TrackFX_GetFloatingWindow(tr, addr) ~= nil
    and not (State.Ghost and State.Ghost.list[State.Ghost.key(tr, guid)])
  d.parallel = HAS_NAMED and tonumber(gcp(tr, addr, "parallel") or "0") or 0

  local cnt = HAS_RACKS and tonumber(gcp(tr, addr, "container_count") or "")
  if cnt then
    d.is_container, d.count, d.children = true, cnt, {}
    local cplace = place * (pcount + 1)
    for k = 0, cnt - 1 do
      local cb = b + (k + 1) * cplace
      local caddr = tonumber(gcp(tr, addr, "container_item." .. k) or "") or (0x2000000 + cb)
      d.children[k + 1] = read_node(tr, caddr, d, k, cb, cplace, cnt)
    end
  else
    d.is_container, d.count, d.children = false, 0, nil
  end

  if d.full_name:find("FXDR Macros", 1, true) then
    d.kind = "macro"
  elseif d.full_name:find("FXDR Sidechain", 1, true) then
    d.kind = "sc"
  elseif d.full_name:find("Gain (FXDR)", 1, true) then
    d.kind = "fx"
    d.fxdr_gain = true
  elseif d.full_name:find("Compressor (FXDR)", 1, true) then
    d.kind = "fx"
    d.acomp = true
  elseif d.full_name:find("Reverb (FXDR)", 1, true) then
    d.kind = "fx"
    d.averb = true
  elseif d.full_name:find("ReaSamplOmatic5000", 1, true) then
    d.kind = "fx"
    d.rs5k = true
  elseif d.full_name:find("M/S EQ (FXDR)", 1, true) then
    d.kind = "fx"
    d.fxeq = true
  elseif d.full_name:find("ReaEQ", 1, true) then
    d.kind = "fx"
    d.reaeq = true
  elseif d.full_name:find("FXDR Chain Mixer", 1, true) then
    d.kind = "mixer"
  elseif d.full_name:find("FXDR Choke", 1, true) then
    d.kind = "choke"
  elseif d.full_name:find("FXDR Pad Preview", 1, true) then
    d.kind = "padpv"
  elseif d.full_name:find("FXDR MIDI Forward", 1, true) then
    d.kind = "midifwd"
  elseif d.full_name:find("FXDR MIDI Stop", 1, true) then
    d.kind = "midistop"
  elseif d.full_name:find("FXDR Meter", 1, true) then
    d.kind = "meter"
  elseif d.full_name:find("FXDR Modulation Mixer", 1, true) then
    d.kind = "modmix"
  elseif d.full_name:find("Note Preview (FX Piano Roll)", 1, true) then
    d.kind = "pvhelper"
  elseif d.is_container then
    d.kind = "rack"
  else d.kind = "fx" end

  -- a sampler in Slice mode: its container (the sampler, bypassed, then an RS5k per slice) is shown as that
  -- one sampler (Simpler.draw draws its source; moving, deleting and switching it off take the container)
  if d.is_container then
    local ok, src = r.GetSetMediaTrackInfo_String(tr, "P_EXT:FXDRSLC" .. guid:gsub("[{}]", ""), "", false)
    if ok and src ~= "" then
      for _, c in ipairs(d.children) do
        if c.guid == src and c.rs5k then d.kind, d.rs5k, d.slicer_src = "fx", true, c end
      end
    end
  end

  State.tree.nodes[guid] = d
  return d
end

-- helper FX that are part of the rack machinery and never shown as devices
local HIDDEN = { macro = true, mixer = true, sc = true, choke = true, padpv = true, midifwd = true, midistop = true, meter = true, pvhelper = true,
  modmix = true }

local function make_chain(container)
  if container.is_container then
    local devs, mixer = {}, nil
    for _, x in ipairs(container.children) do
      if x.kind == "mixer" then mixer = x elseif not HIDDEN[x.kind] then devs[#devs + 1] = x end
    end
    return { node = container, guid = container.guid, devices = devs, mixer = mixer,
             insert_end = mixer and mixer.pos or container.count }
  end
  return { node = container, guid = container.guid, devices = { container }, bare = true }
end

-- A container is shown as a rack. If all its children (after the first) run in
-- parallel, each child is a chain; otherwise the whole container is one chain.
local function classify(R)
  R.macro = nil
  local others = {}
  for _, child in ipairs(R.children) do
    if child.kind == "macro" then
      if not R.macro then R.macro = child end
    elseif not HIDDEN[child.kind] then
      others[#others + 1] = child
    end
  end
  -- parallel if the children are run "parallel with previous", or if they are
  -- all chain containers made by this script (flags get fixed up afterwards)
  local par = #others >= 2
  for i = 2, #others do
    if others[i].parallel == 0 then
      par = false
      break
    end
  end
  if not par and #others >= 1 then
    par = true
    for _, other in ipairs(others) do
      local has_mixer = false
      for _, x in ipairs(other.children or {}) do
        if x.kind == "mixer" then has_mixer = true end
      end
      if not has_mixer then
        par = false
        break
      end
    end
  end
  R.chains = {}
  R.parallel_rack = par
  if par then
    for i, other in ipairs(others) do R.chains[i] = make_chain(other) end
  else
    R.chains[1] = { node = R, guid = R.guid .. ":series", devices = others, series = true, insert_end = R.count }
  end
end

-- a sidechain JSFX belongs to the FX right after it
local function attach_sc(list)
  for i, x in ipairs(list) do
    if x.kind == "sc" and list[i + 1] and list[i + 1].kind == "fx" then list[i + 1].sc = x end
    if x.children then attach_sc(x.children) end
  end
end

local function traverse(tr)
  State.tree.nodes, State.tree.root = {}, {}
  local n = r.TrackFX_GetCount(tr)
  State.tree.n = n
  for i = 0, n - 1 do State.tree.root[i + 1] = read_node(tr, i, nil, i, i + 1, 1, n) end
  attach_sc(State.tree.root)
  for _, node in pairs(State.tree.nodes) do
    if node.kind == "rack" then classify(node) end
  end
  -- a level meter right after a device belongs to it
  local function link(list)
    for i, x in ipairs(list) do
      x.meter = nil
      if x.kind == "meter" and i > 1 and not HIDDEN[list[i - 1].kind] then list[i - 1].meter = x end
      if x.children then link(x.children) end
    end
  end
  link(State.tree.root)
end

local function insert_addr(parent, p)
  if not parent then return p end
  return 0x2000000 + parent.b + (p + 1) * parent.place * (parent.pcount + 1)
end

local function is_ancestor(ancestor, d)
  while d do
    if d == ancestor then return true end
    d = d.parent
  end
  return false
end

---------------------------------------------------------------------------
-- Parameters
---------------------------------------------------------------------------

-- VST3 plug-ins often expose hundreds of placeholder "MIDI CC" parameters
local function is_midi_filler(d, name)
  return d.typ == "VST3" and (name == "MIDI" or name:match("^MIDI CC") ~= nil or name:match("^MIDI %d") ~= nil)
end

local function build_params(tr, d)
  local i = d.addr
  local skip = {}
  local wet, delta = -1, -1
  if HAS_IDENT then
    wet = r.TrackFX_GetParamFromIdent(tr, i, ":wet")
    delta = r.TrackFX_GetParamFromIdent(tr, i, ":delta")
    skip[wet] = true
    skip[r.TrackFX_GetParamFromIdent(tr, i, ":bypass")] = true
    skip[delta] = true
  else
    for p = max(0, d.np - 3), d.np - 1 do
      local _, pn = r.TrackFX_GetParamName(tr, i, p, "")
      if pn == "Wet" then
        wet = p
        skip[p] = true
      elseif pn == "Delta" then
        delta = p
        skip[p] = true
      elseif pn == "Bypass" then skip[p] = true end
    end
  end
  d.delta_param = delta >= 0 and delta or nil
  d.params = {}
  d.cp, d.sp = nil, nil
  -- REAPER's own MIDI Arpeggiator: its Note Length (steps of 0.1) a knob, stepless
  local _, ident = r.TrackFX_GetNamedConfigParm(tr, i, "fx_ident")
  local stock_arp = (ident or ""):match("midi[/\\]midi_arp$") ~= nil
  d.stock_arp = stock_arp
  for p = 0, d.np - 1 do
    if not skip[p] then
      local _, pn = r.TrackFX_GetParamName(tr, i, p, "")
      local gain_skip = d.fxdr_gain and (pn:find("Meter Slot") or pn == "Width mode"
        or (pn == "Width" and r.TrackFX_GetParam(tr, i, 5) >= 0.5) or (pn == "Mid/Side" and r.TrackFX_GetParam(tr, i, 5) < 0.5))
      local extension_hidden = d.extension and d.extension.hidden_params[p]
      if not (cfg.hide_midi and is_midi_filler(d, pn)) and not gain_skip and not extension_hidden then
        local ok, step, _, _, istoggle = r.TrackFX_GetParameterStepSizes(tr, i, p)
        local read_only = pn:lower():match("%(%s*read[%s%-]*only%s*%)") ~= nil
        local unit = d.extension and d.extension.units and d.extension.units[p]
        if unit then pn = pn:gsub("%s*%([Mm][Ss]%)", "") end
        local param = { p = p, name = read_only and pn:gsub("%s*%([Rr][Ee][Aa][Dd][%s%-]*[Oo][Nn][Ll][Yy]%)", "") or pn,
          kind = read_only and "readout" or "knob" }
        if read_only then
          -- Value displays are informative, not editable controls.
        elseif ok and istoggle then
          param.kind, param.toggle = "toggle", true
        elseif ok and step and step > 0 then
          local _, mn, mx = r.TrackFX_GetParamEx(tr, i, p)
          local n = floor((mx - mn) / step + 0.5) + 1
          if n >= 2 and n <= 64 and not (stock_arp and pn == "Note Length") then param.kind, param.steps = "enum", n end
        end
        d.params[#d.params + 1] = param
      end
    end
  end
  -- (a modulation device only sends its output to parameters: no audio to mix, no Dry/Wet)
  local modulator = d.extension and d.extension.category == "Modulation"
  if wet and wet >= 0 and not d.fxdr_gain and not modulator then d.params[#d.params + 1] = { p = wet, name = "Dry/Wet", kind = "knob" } end
end

local function ensure_params(tr, d)
  -- the parameter count rarely changes: check it twice a second, not every frame
  local now = r.time_precise()
  if d.params and d.np and now - (d.np_t or 0) < 0.5 then return end
  d.np_t = now
  local np = r.TrackFX_GetNumParams(tr, d.addr)
  if d.np ~= np or not d.params then
    d.np = np
    build_params(tr, d)
  end
end

-- a musical length in beats, named: "1 Bar", "2 Bars", "1/8", "7/8"
function DeviceAPI.beats_label(beats)
  if beats >= 4 and abs(beats / 4 - floor(beats / 4 + 0.5)) < 0.001 then
    local bars = floor(beats / 4 + 0.5)
    return bars .. (bars == 1 and " Bar" or " Bars")
  end
  local numerator = floor(beats * 16 + 0.5)
  local denominator = 64
  while numerator > 0 and numerator % 2 == 0 and denominator % 2 == 0 do
    numerator, denominator = floor(numerator / 2), floor(denominator / 2)
  end
  return numerator .. "/" .. denominator
end

function DeviceAPI.format_value(tr, d, prm, normalized, formatted)
  local ext = d.extension
  if not ext then return formatted end
  local tm = ext.time_modes
  if tm and prm.p == tm.sync then
    local _, lo, hi = r.TrackFX_GetParamEx(tr, d.addr, prm.p)
    return DeviceAPI.beats_label(lo + normalized * (hi - lo))
  end
  -- A step count, shown with the length it spans: "16 (1 Bar)", "7 (7/8)". The
  -- count stays a count -- that is what lets a pattern run in 7/8 or 5/4 -- and
  -- the span comes from the Step Length parameter beside it.
  local sc = ext.step_count
  if sc and prm.p == sc.param and sc.beats then
    local _, lo, hi = r.TrackFX_GetParamEx(tr, d.addr, prm.p)
    local steps = floor(lo + normalized * (hi - lo) + 0.5)
    local index = floor(r.TrackFX_GetParam(tr, d.addr, sc.length) + 0.5)
    local beats = sc.beats[index + 1]
    if steps >= 1 and beats then
      return steps .. " (" .. DeviceAPI.beats_label(steps * beats) .. ")"
    end
  end
  -- how much of a modulator's output is sent (its `send` parameter): a percentage
  if ext.send == prm.p then
    local _, lo, hi = r.TrackFX_GetParamEx(tr, d.addr, prm.p)
    return string.format("%.0f %%", (lo + normalized * (hi - lo)) * 100)
  end
  local unit = ext.units and ext.units[prm.p]
  if unit and not formatted:lower():find(unit:lower(), 1, true) then return formatted .. " " .. unit end
  return formatted
end

function DeviceAPI.snap_beat(tr, d, param, normalized)
  local tm = d.extension and d.extension.time_modes
  if not tm or param.p ~= tm.sync then return normalized end
  local _, lo, hi = r.TrackFX_GetParamEx(tr, d.addr, param.p)
  local beats = lo + normalized * (hi - lo)
  local choices = { 0.0625, 0.125, 0.25, 0.5, 1, 2, 4, 8, 16 }
  local nearest, error = choices[1], math.huge
  for _, choice in ipairs(choices) do
    local e = abs(math.log(beats / choice))
    if e < error then nearest, error = choice, e end
  end
  return clamp((nearest - lo) / (hi - lo), 0, 1)
end

-- compressor parameters (threshold / ratio / knee) found by name; cached per parameter build
local function comp_params(d)
  if d.cp == nil then
    d.cp = false
    local found = {}
    for _, param in ipairs(d.params or {}) do
      local n = param.name:lower()
      if not found.th and n:find("thresh") then found.th = param.p end
      if not found.ra and n:find("ratio") then found.ra = param.p end
      if not found.kn and n:find("knee") then found.kn = param.p end
    end
    if found.th and found.ra then d.cp = found end
  end
  return d.cp
end

-- where a plug-in reports its gain reduction: "api" (to REAPER: ReaComp, ReaXcomp, JSFX and plug-ins
-- that support REAPER's gain reduction reporting, the same that REAPER's own meters show), { p = param }
-- (a gain-reduction meter parameter of its own: "Gain Reduction", "GR", "Reduction", ...), or false.
-- Layout and menus only need to know that it does; the value is read when the meter is drawn.
function Drag.gr_source(tr, d)
  if not HAS_NAMED or d.kind ~= "fx" or d.fxdr_gain then return nil end
  if d.gr_name ~= d.raw_name then d.gr_name, d.gr_src, d.gr_tries = d.raw_name, nil, 0 end
  local now = Drag.now or r.time_precise()
  -- some plug-ins only report once audio runs: not found yet = ask again every 3 s (10 times)
  if d.gr_src == nil or (d.gr_src == false and now - (d.gr_t or 0) > 3 and (d.gr_tries or 0) < 10) then
    d.gr_t, d.gr_tries = now, (d.gr_tries or 0) + 1
    if tonumber(gcp(tr, d.addr, "GainReduction_dB") or "") then
      d.gr_src = "api"
    else
      d.gr_src = false
      for _, param in ipairs(d.params or {}) do
        local n = param.name:lower()
        if n:find("gain ?reduction") or n:find("^gr$") or n:find("^gr[%s_]") or n:find("[%s_]gr$") or n == "reduction"
          or n:find("^reduction") or n:find("gr meter") then
          d.gr_src = { p = param.p }
          break
        end
      end
    end
  end
  return d.gr_src
end

-- the gain reduction in dB (positive), if the plug-in reports it
local function gain_reduction(tr, d)
  local src = Drag.gr_source(tr, d)
  if src == "api" then
    local v = tonumber(gcp(tr, d.addr, "GainReduction_dB") or "")
    return v and abs(v) or 0
  elseif src then
    local _, formatted = r.TrackFX_GetFormattedParamValue(tr, d.addr, src.p, "")
    local v = tonumber((formatted or ""):match("[-+]?%d+%.?%d*"))
    if not v then v = r.TrackFX_GetParam(tr, d.addr, src.p) end
    v = v and abs(v) or 0
    return v > 60 and 0 or v      -- (-inf / -150 dB placeholders = no reduction)
  end
  return nil
end

-- Meters and gain reduction move with the audio. Each registers what it showed as it is drawn; a frame
-- that would show nothing new isn't drawn: Drag.live_changed() looks without drawing. (A meter still
-- falling or holding a peak redraws every frame; at its floor it waits for a new peak.)
Drag.watch = { gr = {}, slots = {}, fns = {} }
function Drag.watch_gr(tr, d, v)
  local g = Drag.watch.gr
  g[#g + 1] = { tr = tr, d = d, v = v }
end
function Drag.watch_meter(mt, first_slot)
  if mt[1] > -60 or mt[2] > -60 or mt[3] > -60 or mt[4] > -60 then
    Drag.live = true
    return
  end
  local s = Drag.watch.slots
  s[#s + 1], s[#s + 2] = first_slot, first_slot + 1
end
function Drag.live_changed()
  for _, g in ipairs(Drag.watch.gr) do
    if r.ValidatePtr2(0, g.tr, "MediaTrack*") and (gain_reduction(g.tr, g.d) or 0) ~= g.v then return true end
  end
  -- (a peak only counts when a meter would show it: they end at -60 dB. Reverbs, synths and filters can
  -- leave a level far below that, 1e-16 and the like, which would otherwise redraw every tick for good)
  for _, i in ipairs(Drag.watch.slots) do
    if (r.gmem_read(i) or 0) > 0.001 then return true end
  end
  -- (anything else that changes with the audio: true when it has something new to show)
  for _, f in ipairs(Drag.watch.fns or {}) do
    if f() then return true end
  end
  return false
end

local function rebuild_all_params()
  for _, d in pairs(cache) do d.np = nil end
end

---------------------------------------------------------------------------
-- Rack state (stored in the project, per rack, as track P_EXT data)
---------------------------------------------------------------------------

local rstate = {}

local function rack_key(R) return "P_EXT:FXDR" .. R.guid:gsub("[{}]", "") end

local function build_lookup(st)
  st.lookup = {}
  for _, map in ipairs(st.maps) do st.lookup[map.guid .. ":" .. map.p] = map end
end

-- how a rack opens when it has no view state of its own: macros closed, chains open, unless
-- the user saved other defaults (rack header right-click > Use this view as the default)
rstate.view_default = function()
  local v = r.GetExtState(EXT, "rack_view")
  return { macros = v:match("m=1") ~= nil, chains = not v:match("c=0"), zones = v:match("z=1") ~= nil }
end

-- A rack's state as text (in the project, and beside a rack preset): `head`'s lines, then its macro names,
-- colors and mappings, a mapping's target as ref(m) gives it (nil: left out)
function rstate.text(st, ref, head)
  local out = head
  for i = 1, MACRO_COUNT do
    if st.names[i] then out[#out + 1] = "name=" .. i .. "," .. st.names[i]:gsub("\n", " ") end
    if st.colors and st.colors[i] then out[#out + 1] = "color=" .. i .. "," .. st.colors[i] end
  end
  for _, map in ipairs(st.maps) do
    local x = ref(map)
    if x then
      out[#out + 1] = ("map=%d,%s,%d,%.6g,%.6g,%s"):format(map.k, x, map.p, map.min, map.max, map.mode == "modify" and "M" or "T")
    end
  end
  return table.concat(out, "\n")
end
-- ... and read back into st from `lines` (an iterator), a mapping's target found by resolve(text) (nil: left out)
function rstate.parse(st, lines, resolve)
  for line in lines do
    local k, v = line:match("^(%w+)=(.*)$")
    if k == "m" then
      st.macros = v == "1"
    elseif k == "c" then
      st.chains = v == "1"
    elseif k == "z" then
      st.zones = v == "1"
    elseif k == "n" then
      st.n = clamp(tonumber(v) or 8, 1, MACRO_COUNT)
    elseif k == "sel" then
      st.sel = v
    elseif k == "name" then
      local i, name = v:match("^(%d+),(.*)$")
      if i then st.names[tonumber(i)] = name end
    elseif k == "color" then
      local i, ci = v:match("^(%d+),(%d+)$")
      if i then st.colors[tonumber(i)] = tonumber(ci) end
    elseif k == "map" then
      local mk, x, p, mn, mx, mode = v:match("^(%d+),([^,]+),(%d+),([%d%.%-e]+),([%d%.%-e]+),([TM])$")
      if not mk then mk, x, p, mn, mx = v:match("^(%d+),([^,]+),(%d+),([%d%.%-e]+),([%d%.%-e]+)$") end
      local g = mk and resolve(x)
      if g then
        st.maps[#st.maps + 1] = { k = tonumber(mk), guid = g, p = tonumber(p), min = tonumber(mn), max = tonumber(mx),
          mode = mode == "M" and "modify" or "total" }
      end
    end
  end
end

-- (per track and rack: the same FXID on two tracks must not share macro names and mappings)
local function rack_state(tr, R)
  local st = rstate[tostring(tr) .. R.guid]
  if st then return st end
  local defaults = rstate.view_default()
  st = { macros = defaults.macros, chains = defaults.chains, zones = defaults.zones, n = 8, names = {}, maps = {}, colors = {}, cscroll = 0 }
  local ok, s = r.GetSetMediaTrackInfo_String(tr, rack_key(R), "", false)
  if ok and s ~= "" then rstate.parse(st, s:gmatch("[^\n]+"), function(g) return g end) end
  build_lookup(st)
  rstate[tostring(tr) .. R.guid] = st
  return st
end

local function save_rack_state(tr, R, st)
  r.GetSetMediaTrackInfo_String(tr, rack_key(R), rstate.text(st, function(m) return m.guid end,
    { "m=" .. (st.macros and 1 or 0), "c=" .. (st.chains and 1 or 0), "z=" .. (st.zones and 1 or 0),
      "n=" .. st.n, "sel=" .. (st.sel or "") }), true)
  build_lookup(st)
end

-- the macros' color palette
local PALETTE = {
  { "Red", { 0.95, 0.33, 0.33 } }, { "Orange", { 1.0, 0.6, 0.2 } }, { "Gold", { 0.85, 0.68, 0.25 } },
  { "Yellow", { 1.0, 0.92, 0.35 } }, { "Lime", { 0.72, 0.92, 0.33 } }, { "Green", { 0.35, 0.82, 0.4 } },
  { "Aqua", { 0.3, 0.88, 0.75 } }, { "Sky", { 0.45, 0.82, 1.0 } }, { "Blue", { 0.38, 0.55, 1.0 } },
  { "Violet", { 0.62, 0.48, 1.0 } }, { "Magenta", { 0.9, 0.45, 0.95 } }, { "Pink", { 1.0, 0.6, 0.72 } },
  { "Gray", { 0.72, 0.72, 0.72 } },
}

local function macro_color(st, k)
  local i = st.colors and st.colors[k]
  return i and PALETTE[i] and PALETTE[i][2] or nil
end

local function macro_name(st, k)
  return st.names[k] or ("Macro " .. k)
end

local function selected_chain(R, st)
  for _, ch in ipairs(R.chains) do
    if ch.guid == st.sel then return ch end
  end
  return R.chains[1]
end

-- nearest rack enclosing a node (nil at track level)
local function enclosing_rack(d)
  local ancestor = d.parent
  while ancestor do
    if ancestor.kind == "rack" and (ancestor.macro or not ancestor.parent or ancestor.parent.kind ~= "rack" or not ancestor.parent.parallel_rack) then
      return ancestor
    end
    ancestor = ancestor.parent
  end
end

---------------------------------------------------------------------------
-- State
---------------------------------------------------------------------------

State.scroll_x = 0
State.sel = {}        -- selected device GUIDs -> the track the device was clicked on, or true
State.sel_primary = nil
State.status = nil          -- text shown in the top bar (hovered parameter etc.)
State.menu_req = nil        -- deferred context menu request
State.wheel_used = nil
State.ops = {}        -- structural edits, run at the end of the frame
State.gaps = {}       -- drop positions registered while drawing
State.drops = {}      -- chain lists that accept dropped devices
local newfx = { known = {}, add_t = 0, hide_until = 0 }
State.keep_right = nil    -- { guid, right }: keep this device's right edge in place after it grows
State.reveal = nil        -- GUID of a device to scroll into view (newly added)

local function queue(desc, fn) State.ops[#State.ops + 1] = { desc = desc, fn = fn } end

local function select_only(guid, tr)
  State.sel = { [guid] = tr or true }
  State.sel_primary = guid
end

ctx.lock, ctx.track_by_guid, ctx.current_track = lock, track_by_guid, current_track
ctx.select_track, ctx.track_label, ctx.track_color = select_track, track_label, track_color
ctx.cache, ctx.gcp, ctx.scp, ctx.clean_name, ctx.HIDDEN = cache, gcp, scp, clean_name, HIDDEN
ctx.make_chain, ctx.traverse, ctx.insert_addr = make_chain, traverse, insert_addr
ctx.is_ancestor, ctx.ensure_params, ctx.comp_params = is_ancestor, ensure_params, comp_params
ctx.gain_reduction, ctx.rebuild_all_params, ctx.rstate = gain_reduction, rebuild_all_params, rstate
ctx.rack_key, ctx.rack_state, ctx.save_rack_state = rack_key, rack_state, save_rack_state
ctx.PALETTE, ctx.macro_color, ctx.macro_name = PALETTE, macro_color, macro_name
ctx.selected_chain, ctx.enclosing_rack, ctx.newfx = selected_chain, enclosing_rack, newfx
ctx.queue, ctx.select_only = queue, select_only
