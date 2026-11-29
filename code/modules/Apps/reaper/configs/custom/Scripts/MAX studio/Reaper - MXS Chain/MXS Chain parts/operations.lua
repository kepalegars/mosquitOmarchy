-- @license MIT
-- Structural operations on the FX tree. Part of MXS Chain.

local ctx = ...
local r, U, TITLE, EXT, HAS_NAMED = ctx.r, ctx.U, ctx.TITLE, ctx.EXT, ctx.HAS_NAMED
local HAS_RACKS, floor, max, min, abs = ctx.HAS_RACKS, ctx.floor, ctx.max, ctx.min, ctx.abs
local clamp, State, cfg, prefs, PREF_MAPS = ctx.clamp, ctx.State, ctx.cfg, ctx.prefs, ctx.PREF_MAPS
local save_map, JS_MACRO, JS_CHAIN, JS_SC = ctx.save_map, ctx.JS_MACRO, ctx.JS_CHAIN, ctx.JS_SC
local JS_GAIN, MACRO_COUNT, MACRO_SELECTOR = ctx.JS_GAIN, ctx.MACRO_COUNT, ctx.MACRO_SELECTOR
local MX, px, Drag, cache, gcp, scp = ctx.MX, ctx.px, ctx.Drag, ctx.cache, ctx.gcp, ctx.scp
local HIDDEN, make_chain, traverse = ctx.HIDDEN, ctx.make_chain, ctx.traverse
local insert_addr, is_ancestor, ensure_params = ctx.insert_addr, ctx.is_ancestor, ctx.ensure_params
local rstate, rack_key, rack_state = ctx.rstate, ctx.rack_key, ctx.rack_state
local save_rack_state, newfx, queue = ctx.save_rack_state, ctx.newfx, ctx.queue
local select_only = ctx.select_only

---------------------------------------------------------------------------
-- Structural operations (always re-read the tree first: addresses change)
---------------------------------------------------------------------------

local Op = {}

-- the track a selected device is on: the one it was clicked on; else the one track that has
-- that GUID (the shown one when an FX chain loaded twice put it on two); else the shown track
function Op.sel_track(device_guid, tr)
  local track = State.sel[device_guid]
  if track ~= true and track and r.ValidatePtr2(0, track, "MediaTrack*") then return track end
  local found
  for _, d in pairs(cache) do
    if d.guid == device_guid and d.tr and r.ValidatePtr2(0, d.tr, "MediaTrack*") then
      if d.tr == tr then return tr end
      found = found or d.tr
    end
  end
  return found or tr
end

-- a queued edit that can't be done: it stops, and its message shows once its undo block is closed
-- (no dialog inside an undo block / while the UI doesn't refresh)
function Op.stop(msg) error({ msg = msg }) end
-- a parameter's neutral point (0..1), when it has one: its value text reads 0 there with negative values
-- on one side and positive on the other (dB, %, pan L / R, mid / side S / M), or 100 % for a width.
-- Found once per parameter (by halving), false when there is none; at most 8 new ones a frame (a big
-- plug-in's knobs get theirs over a few frames instead of stopping one)
Op.neutral_cache, Op.neutral_n = {}, 0
function Op.value_num(sv)
  if not sv or sv == "" then return nil end
  local text = sv:lower()
  if text:find("inf") then return text:find("%-") and -1e9 or 1e9 end
  if text:match("^%s*c%s*$") or text:find("center") or text:find("centre") then return 0 end
  local n = tonumber(text:match("[-+]?%d+%.?%d*"))
  if not n then return nil end
  if text:match("%d%s*l") or text:match("%d%s*s%s*$") then
    n = -abs(n)
  elseif text:match("%d%s*r") or text:match("%d%s*m%s*$") then n = abs(n) end
  return n
end
function Op.param_neutral(tr, d, p, name)
  local key = (d.guid or "") .. ":" .. p
  local cached = Op.neutral_cache[key]
  if cached ~= nil then return cached or nil end
  if Op.neutral_n >= 8 then
    Drag.live = true
    return nil
  end
  Op.neutral_n = Op.neutral_n + 1
  local function at(new_value)
    local _, sv = r.TrackFX_FormatParamValueNormalized(tr, d.addr, p, new_value, "")
    return sv
  end
  local s0, s1 = at(0), at(1)
  local n0, n1 = Op.value_num(s0), Op.value_num(s1)
  local target
  if n0 and n1 then
    local lo, hi = min(n0, n1), max(n0, n1)
    local nl = (name or ""):lower()
    -- (-inf at an end: only a level is bipolar - a threshold isn't)
    local level = nl:find("gain") or nl:find("vol") or nl:find("level") or nl:find("out") or nl:find("trim")
    if nl:find("width") and lo < 100 and hi > 100 then
      target = 100
    elseif lo < 0 and hi > 0 and (abs(lo) < 1e8 or level) then target = 0 end
  end
  local res = false
  if target then
    local a, b = 0, 1
    local up = n1 > n0
    for _ = 1, 24 do
      local m = (a + b) / 2
      local name = Op.value_num(at(m)) or target
      if (name < target) == up then a = m else b = m end
    end
    local m = (a + b) / 2
    local name = Op.value_num(at(m))
    if name and abs(name - target) <= max(0.051, abs(target) * 0.01) and m > 0.001 and m < 0.999 then res = m end
  end
  Op.neutral_cache[key] = res
  return res or nil
end

-- make a parameter REAPER's "last touched" one (no value change, no undo point)
function Op.touch_param(tr, fx, p)
  if not tr or not fx or not p then return end
  State.send_touch = nil
  local value = r.TrackFX_GetParamNormalized(tr, fx, p)
  if r.TrackFX_BeginParamEdit then r.TrackFX_BeginParamEdit(tr, fx, p) end
  r.TrackFX_SetParamNormalized(tr, fx, p, value)
  if r.TrackFX_EndParamEdit then r.TrackFX_EndParamEdit(tr, fx, p) end
end

function Op.node(tr, guid)
  traverse(tr)
  return State.tree.nodes[guid]
end

-- plug-ins whose window never opens when they are added (MXS UI.lua; the Browser edits the same list)
function Op.nowin_key(d) return U.plugin_name(d.full_name or d.name or ""):lower() end
function Op.nowin(d) return d ~= nil and U.nowin(d.full_name or d.name or "") end
-- maximum width of a device: its plug-in's own (right-click the header), else the global one
-- (≡ menu); 0 = no limit
function Op.devw_map()
  if not Op.DEVW then
    Op.DEVW = {}
    for k, v in (r.GetExtState(EXT, "dev_w") or ""):gmatch("([^|=]+)=(%d+)") do Op.DEVW[k] = tonumber(v) end
  end
  return Op.DEVW
end
function Op.dev_w(d)
  local own = Op.devw_map()[Op.devw_key(d)]
  if own then return own end
  return cfg.max_dev_w
end
-- (by plug-in, across projects; a ReaEQ shown as the Band EQ, and the M/S EQ, have widths of their own)
function Op.devw_key(d) return d.fxeq and "ms eq" or (d.eq8 and "eq eight" or Op.nowin_key(d)) end
function Op.set_dev_w(d, v)
  Op.devw_map()[Op.devw_key(d)] = v
  local out = {}
  for k, x in pairs(Op.DEVW) do out[#out + 1] = k:gsub("[|=]", "") .. "=" .. floor(x) end
  r.SetExtState(EXT, "dev_w", table.concat(out, "|"), true)
end
-- the width choices (menus): sizes in px at 100 %
Op.WIDTHS = { 300, 400, 500, 600, 800, 1000, 1200 }
function Op.width_items(cur, set, default_label, natural_label)
  local items = {}
  if default_label then items[#items + 1] = { default_label, function() set(nil) end, checked = cur == nil } end
  items[#items + 1] = { natural_label or "No limit", function() set(0) end, checked = cur == 0 }
  for _, w in ipairs(Op.WIDTHS) do items[#items + 1] = { w .. " px", function() set(w) end, checked = cur == w } end
  local custom = cur and cur > 0
  for _, w in ipairs(Op.WIDTHS) do
    if cur == w then custom = false end
  end
  items[#items + 1] = { "Custom..." .. (custom and ("  (" .. cur .. " px)") or ""), function()
      local ok, v = Modal.inputs(TITLE, 1, (natural_label and "Width" or "Maximum width") .. " in px (0 = " .. (natural_label or "no limit"):lower() .. "):", tostring(cur or 0))
      v = tonumber(ok and v)
      if v then set(v <= 0 and 0 or clamp(floor(v), 150, 4000)) end
    end, checked = custom }
  return items
end

-- level meters between devices: the first change needed (nil = in order)
function Op.meters_plan(tr, all)
  traverse(tr)
  -- (between the track's devices by default; inside racks only when asked for). The first change,
  -- or with `all` every change the chain needs as it is now
  local found = {}
  local function scan(list, allow)
    for i, x in ipairs(list) do
      local action
      if x.kind == "meter" then
        if not (allow and i > 1 and not HIDDEN[list[i - 1].kind]) then action = { del = x.guid } end
      elseif not HIDDEN[x.kind] and allow then
        local nx_ = list[i + 1]
        if not (nx_ and nx_.kind == "meter") then action = { add = true, parent = x.parent and x.parent.guid, pos = x.pos + 1 } end
      end
      if action then
        found[#found + 1] = action
        if not all then return true end
      elseif x.children and scan(x.children, cfg.gain_meters_rack and not x.parallel_rack) and not all then
        return true
      end
    end
  end
  scan(State.tree.root, cfg.gain_meters)
  if all then return found end
  return found[1]
end
-- gmem meter slots are unique across open projects: Gain and Meter share one range (1000 + 2 x slot), the
-- Compressor has its own (20000 + 8 x slot). Copies (duplicates, racks, presets, other tracks) keep their
-- slot: those get a new one. (By the plug-ins' own names - a renamed device still counts.)
Op.SLOT_FX = { { "Gain (FXDR)", "gm", 3 }, { "FXDR Meter", "gm", 0 }, { "Compressor (FXDR)", "comp", 13 } }
-- fn(track, addr) for every FX of a project (its master too), containers' FX included
function Op.each_fx(proj, fn)
  local function walk(track, addr)
    fn(track, addr)
    for i = 0, (HAS_RACKS and tonumber(gcp(track, addr, "container_count") or "") or 0) - 1 do
      local ca = tonumber(gcp(track, addr, "container_item." .. i) or "")
      if ca then walk(track, ca) end
    end
  end
  for i = -1, r.CountTracks(proj) - 1 do
    local t = i < 0 and r.GetMasterTrack(proj) or r.GetTrack(proj, i)
    for f = 0, r.TrackFX_GetCount(t) - 1 do walk(t, f) end
  end
end
function Op.fix_meter_slots()
  local used, fix = { gm = {}, comp = {} }, {}
  local current = r.EnumProjects(-1, "")
  local function scan(proj, repair)
    Op.each_fx(proj, function(track, addr)
      local name = (HAS_NAMED and gcp(track, addr, "fx_name")) or select(2, r.TrackFX_GetFXName(track, addr, ""))
      for _, k in ipairs(Op.SLOT_FX) do
        if name:find(k[1], 1, true) then
          local sl = floor(r.TrackFX_GetParam(track, addr, k[3]) + 0.5)
          if sl >= 1 and not used[k[2]][sl] then
            used[k[2]][sl] = true
          elseif repair then
            fix[#fix + 1] = { track, addr, k }
          end
          break
        end
      end
    end)
  end
  local pi = 0
  while true do
    local proj = r.EnumProjects(pi, "")
    if not proj then break end
    if proj ~= current then scan(proj, false) end
    pi = pi + 1
  end
  scan(current, true)
  for _, x in ipairs(fix) do
    local k, sl = x[3], nil
    repeat sl = math.random(1, 3998) until not used[k[2]][sl]
    used[k[2]][sl] = true
    r.TrackFX_SetParam(x[1], x[2], k[3], sl)
  end
end

-- every FX GUID in the open projects (tabs), containers included
function Op.open_fx_guids()
  local set = {}
  local pi = 0
  while true do
    local proj = r.EnumProjects(pi, "")
    if not proj then break end
    Op.each_fx(proj, function(t, addr)
      local g = r.TrackFX_GetFXGUID(t, addr)
      if g then set[g] = true end
    end)
    pi = pi + 1
  end
  return set
end
-- the GUID-keyed fallback maps (sidechain panel, display, view) are saved when they changed; a map
-- grown past 300 entries loses those of FX that are in none of the open projects (deleted ones)
function Op.save_prefs(force)
  local open
  for _, k in ipairs(PREF_MAPS) do
    local flags, out = prefs[k], {}
    for g, v in pairs(flags) do out[#out + 1] = g .. "=" .. (v and "1" or "0") end
    table.sort(out)
    if force or table.concat(out, ";") ~= prefs.saved[k] then
      if #out > 300 then
        open = open or Op.open_fx_guids()
        for g in pairs(flags) do
          if not open[g] then flags[g] = nil end
        end
      end
      save_map(k, flags)
    end
  end
end

function Op.sync_meters(tr)
  -- the meters missing between the track's own devices go in at once, the last first (an insert moves
  -- nothing before it); the rest (removals, meters inside racks) one change at a time
  local plan = Op.meters_plan(tr, true)
  for k = #plan, 1, -1 do
    local action = plan[k]
    if action.add and not action.parent and r.TrackFX_AddByName(tr, "JS:FX Device Rack/fxdr_meter", false, -1000 - action.pos) >= 0 then
      if r.TrackFX_GetFloatingWindow(tr, action.pos) then r.TrackFX_Show(tr, action.pos, 2) end
      newfx.noflt = newfx.noflt or {}
      newfx.noflt[r.TrackFX_GetFXGUID(tr, action.pos) or ""] = true
      newfx.noflt_until = r.time_precise() + 2
    end
  end
  for _ = 1, 400 do
    local action = Op.meters_plan(tr)
    if not action then break end
    if action.del then
      Op.delete(tr, action.del)
    else
      Op.add(tr, "JS:FX Device Rack/fxdr_meter", action.parent, action.pos, true)
    end
  end
end

-- does a newly added plug-in get its window? (the "After adding a plug-in" setting and the list)
function Op.float_mode()
  local m = r.GetExtState(EXT, "float_mode")
  if m ~= "" then cfg.float_mode = m end
  return cfg.float_mode
end
function Op.want_window(d)
  if not d or Op.nowin(d) then return false end
  -- (the setting as it is now: the MXS Browser can change it too)
  local m = r.GetExtState(EXT, "float_mode")
  if m ~= "" then cfg.float_mode = m end
  return cfg.float_mode == "all" or (cfg.float_mode == "nojs" and d.typ ~= "JS")
end

-- automated parameters : "fxguid:param" of every FX envelope with
-- points or automation items, per track, rebuilt when the project changes
Op.AUTO = {}
function Op.automated(tr, guid, p)
  if not tr then return false end
  local psc = Op.PSC or r.GetProjectStateChangeCount(0)
  local auto = Op.AUTO[tr]
  if not auto or auto.psc ~= psc then
    auto = { psc = psc, set = {} }
    Op.AUTO[tr] = auto
    for i = 0, r.CountTrackEnvelopes(tr) - 1 do
      local env = r.GetTrackEnvelope(tr, i)
      local _, fxi, pi = r.Envelope_GetParentTrack(env)
      if fxi and fxi >= 0 and pi and pi >= 0 then
        local ok, enabled = r.GetSetEnvelopeInfo_String(env, "ACTIVE", "", false)
        local n = r.CountEnvelopePoints(env) + (r.CountAutomationItems and r.CountAutomationItems(env) or 0)
        local g = ok and enabled == "1" and n > 0 and r.TrackFX_GetFXGUID(tr, fxi)
        if g then
          auto.set[g .. ":" .. floor(pi)] = true
          auto.set[g] = true
        end
      end
    end
  end
  return auto.set[guid .. ":" .. p] == true
end
-- a macro is automated on the macro JSFX itself, or (usually) on the rack container's exposed parameter
function Op.macro_automated(tr, R, k)
  if not R.macro then return false end
  if Op.automated(tr, R.macro.guid, k - 1) then return true end
  if not (Op.AUTO[tr] and Op.AUTO[tr].set[R.guid]) then return false end
  local index = tonumber(gcp(tr, R.addr, "container_map.get." .. R.macro.pos .. "." .. (k - 1)) or "")
  return index ~= nil and Op.automated(tr, R.guid, floor(index))
end
function Op.auto_dot(x, y)
  gfx.set(0.95, 0.27, 0.22, 1)
  gfx.circle(x, y, max(2, px(2.5)), 1, 1)
end

-- add an FX at position pos of parent (nil = track), returns its GUID
function Op.add(tr, name, parent_guid, pos, quiet)
  traverse(tr)
  local parent = parent_guid and State.tree.nodes[parent_guid]
  if parent_guid and not parent then return end
  local ret = r.TrackFX_AddByName(tr, name, false, -1000 - insert_addr(parent, pos))
  if ret < 0 then return end
  traverse(tr)
  local list = parent and parent.children or State.tree.root
  local d = list and list[pos + 1]
  if d then
    -- REAPER may auto-float new FX: helpers never get a window, others follow the setting
    local want = not quiet and not HIDDEN[d.kind] and d.kind ~= "rack" and Op.want_window(d)
    if not want then
      if r.TrackFX_GetFloatingWindow(tr, d.addr) then r.TrackFX_Show(tr, d.addr, 2) end
      newfx.noflt = newfx.noflt or {}
      newfx.noflt[d.guid] = true
      newfx.noflt_until = r.time_precise() + 2
    end
  end
  return d and d.guid
end

function Op.set(tr, guid, key, v)
  local d = Op.node(tr, guid)
  if d then scp(tr, d.addr, key, v) end
end

-- move FX guid into owner (nil = track) at position pos (insert-before index)
function Op.move(tr, guid, owner_guid, pos)
  traverse(tr)
  local src = State.tree.nodes[guid]
  local owner = owner_guid and State.tree.nodes[owner_guid]
  if not src or (owner_guid and not owner) then return end
  if owner and is_ancestor(src, owner) then return end
  local modulation_helpers = Route and Route.helpers(tr, src) or nil
  local dest = pos
  if src.parent == owner then
    if pos > src.pos then dest = pos - 1 end
    if dest == src.pos then return end
  end
  local sc_guid = src.sc and src.sc.guid
  r.TrackFX_CopyToTrack(tr, src.addr, tr, insert_addr(owner, dest), true)
  traverse(tr)
  if sc_guid then
    local sc, d = State.tree.nodes[sc_guid], State.tree.nodes[guid]
    if sc and d and not (sc.parent == d.parent and sc.pos == d.pos - 1) then
      local p = d.pos
      if sc.parent == d.parent and sc.pos < d.pos then p = d.pos - 1 end
      r.TrackFX_CopyToTrack(tr, sc.addr, tr, insert_addr(d.parent, p), true)
      traverse(tr)
    end
    if Op.sc_route then Op.sc_route(tr, guid) end
  end
  if modulation_helpers then
    for _, helper_guid in ipairs(modulation_helpers) do
      local moved = Op.node(tr, guid)
      if moved and Op.node(tr, helper_guid) then
        Op.move(tr, helper_guid, moved.parent and moved.parent.guid, moved.pos)
      end
    end
  end
end

function Op.delete(tr, guid)
  local d = Op.node(tr, guid)
  if not d then return end
  if Route and d.kind ~= "modmix" then
    Route.remove_source(tr, guid)
    d = Op.node(tr, guid)
    if not d then return end
    Route.clear_target(tr, d)
    d = Op.node(tr, guid)
    if not d then return end
  end
  local sc_guid = d.sc and d.sc.guid
  r.TrackFX_Delete(tr, d.addr)
  if sc_guid and Op.sc_remove_helper then Op.sc_remove_helper(tr, sc_guid) end
end

-- a device deleted, and the rack it was in set right again (its chains' parallel flags)
function Op.remove(tr, guid)
  local d = Op.node(tr, guid)
  local pg = d and d.parent and d.parent.guid
  Op.delete(tr, guid)
  if pg then
    local P = Op.node(tr, pg)
    if P and P.kind == "rack" then Op.fix_parallel(tr, pg) end
  end
end

-- first chain runs in series after the macros, the others in parallel with it
function Op.fix_parallel(tr, R_guid)
  local R = Op.node(tr, R_guid)
  if not R or R.kind ~= "rack" then return end
  if R.macro and R.macro.parallel ~= 0 then scp(tr, R.macro.addr, "parallel", 0) end
  if not R.parallel_rack then return end
  for i, ch in ipairs(R.chains) do
    local want = i == 1 and 0 or 1
    if ch.node.parallel ~= want then scp(tr, ch.node.addr, "parallel", want) end
  end
end

-- expose the macros as automatable parameters of the rack container
function Op.expose_macros(tr, R_guid)
  local R = Op.node(tr, R_guid)
  if not (R and R.macro) then return end
  for k = 0, MACRO_COUNT - 1 do
    local index = gcp(tr, R.addr, "container_map.add." .. R.macro.pos .. "." .. k)
    if index then scp(tr, R.addr, "param." .. index .. ".container_map.aliased_name", "Macro " .. (k + 1)) end
  end
  local index = gcp(tr, R.addr, "container_map.add." .. R.macro.pos .. "." .. MACRO_SELECTOR)
  if index then scp(tr, R.addr, "param." .. index .. ".container_map.aliased_name", "Chain Selector") end
end

function Op.ensure_macros(tr, R_guid)
  local R = Op.node(tr, R_guid)
  if not R or R.macro then return end
  Op.add(tr, JS_MACRO, R_guid, 0)
  Op.fix_parallel(tr, R_guid)
  Op.expose_macros(tr, R_guid)
end

-- Walk a parameter up through container mappings until it is a parameter of
-- a direct child of rack R; returns that child and the parameter index there.
local function hop_endpoint(tr, R, node, p, create)
  local cur, cp = node, p
  while cur.parent and cur.parent ~= R do
    local par = cur.parent
    local v = gcp(tr, par.addr, (create and "container_map.add." or "container_map.get.") .. cur.pos .. "." .. cp)
    cp = tonumber(v or "")
    if not cp then return end
    cur = par
  end
  if cur.parent ~= R then return end
  return cur, cp
end

local function set_link(tr, node, p, macro, macro_param, scale, offset)
  local pre = "param." .. p .. "."
  if not scp(tr, node.addr, pre .. "plink.effect", macro.pos)
      or not scp(tr, node.addr, pre .. "plink.param", macro_param)
      or not scp(tr, node.addr, pre .. "plink.scale", scale)
      or not scp(tr, node.addr, pre .. "plink.offset", offset)
      or not scp(tr, node.addr, pre .. "mod.baseline", 0)
      or not scp(tr, node.addr, pre .. "plink.active", 1)
      or not scp(tr, node.addr, pre .. "mod.active", 1) then return false end
  return true
end

-- Device modulation uses the same native REAPER links as rack macros. Hoist
-- both endpoints through container parameter maps to their nearest shared
-- chain, so the connection survives closing the rack, rendering, and undo.
Mod = { armed = nil, matrix_open = {}, matrix_cache = {} }

-- One Map at a time: arming a modulator's Map (or a rack's macro Map mode) turns every other
-- one off; armed again, it turns itself off (it stops listening for a parameter)
function Mod.arm(guid, tr)
  local was = Mod.armed and Mod.armed.guid == guid and Mod.armed.tr == tr
  Mod.armed = nil
  for _, st in pairs(rstate) do
    if type(st) == "table" then
      st.map_mode = false
      st.map_sel = nil
    end
  end
  if not was then Mod.armed = { guid = guid, tr = tr, mode = "modify" } end
end
function Mod.macro_map(st)
  local on = not st.map_mode
  Mod.armed = nil
  for _, other in pairs(rstate) do
    if type(other) == "table" then
      other.map_mode = false
      other.map_sel = nil
    end
  end
  st.map_mode = on
end
-- an armed Map blinks while it waits for a parameter
function Mod.blink() return math.floor(reaper.time_precise() * 3) % 2 == 0 end

-- REAPER's own modulation of a parameter (its LFO, audio control signal or parameter
-- link -- a macro, the matrix, a modulator device): the base value the knob is set to
-- (mod.baseline) and the live value it is modulated to (what the parameter reads).
-- nil when nothing modulates it. Whether, and from which base, is read again every
-- half second; the live value every frame.
Mod.native_cache = {}
function Mod.modulated(tr, addr, p)
  local key = tostring(tr) .. ":" .. addr .. ":" .. p
  local cached = Mod.native_cache[key]
  if not cached or Drag.now - cached.at > 0.5 then
    local pre = "param." .. p .. "."
    local function on(k) return tonumber(gcp(tr, addr, pre .. k) or "0") == 1 end
    local active = on("mod.active") and (on("lfo.active") or on("acs.active") or on("plink.active"))
    cached = { at = Drag.now, base = active and tonumber(gcp(tr, addr, pre .. "mod.baseline") or "") or nil }
    Mod.native_cache[key] = cached
  end
  if not cached.base then return nil end
  return cached.base, r.TrackFX_GetParamNormalized(tr, addr, p)
end

function Mod.endpoints(tr, source_guid, target_guid, target_param, create, source_param)
  traverse(tr)
  local source, target = State.tree.nodes[source_guid], State.tree.nodes[target_guid]
  if not (source and (source_param ~= nil or source.extension and source.extension.output_param ~= nil) and target)
      or source == target then return end
  local parent_set = { [false] = true }
  local ancestor = source.parent
  while ancestor do
    parent_set[ancestor.guid] = ancestor
    ancestor = ancestor.parent
  end
  ancestor = target.parent
  while ancestor and not parent_set[ancestor.guid] do ancestor = ancestor.parent end
  local common = ancestor
  local src, sp = hop_endpoint(tr, common, source, source_param or source.extension.output_param, create)
  local dst, dp = hop_endpoint(tr, common, target, target_param, create)
  return src, sp, dst, dp
end

function Mod.map(tr, source_guid, target_guid, target_param, low, high, source_param, mode, persist)
  local source = Op.node(tr, source_guid)
  if source and source.extension and source.extension.output_param ~= nil
      and source_param == nil and mode then
    if source.extension.multi_map and not Mod.link(tr, source_guid, target_guid, target_param)
        and #Mod.targets(tr, source_guid, true) >= source.extension.multi_map then return false end
    return Route.assign(tr, source_guid, source.extension.output_param,
      target_guid, target_param, mode, low or 0, high or 1, persist)
  end
  traverse(tr)
  if source and source.extension and source.extension.multi_map
      and not Mod.link(tr, source_guid, target_guid, target_param, source_param) then
    if #Mod.targets(tr, source_guid, true) >= source.extension.multi_map then return false end
  end
  local src, sp, dst, dp = Mod.endpoints(tr, source_guid, target_guid, target_param, true, source_param)
  if not (src and dst) then return false end
  local pre = "param." .. dp .. "."
  if tonumber(gcp(tr, dst.addr, pre .. "plink.active") or "0") == 1 then
    local linked_effect = tonumber(gcp(tr, dst.addr, pre .. "plink.effect") or "-1")
    local linked_param = tonumber(gcp(tr, dst.addr, pre .. "plink.param") or "-1")
    if linked_effect ~= src.pos or linked_param ~= sp then return false end
  end
  low, high = clamp(low or 0, 0, 1), clamp(high or 1, 0, 1)
  local ok = set_link(tr, dst, dp, src, sp, high - low, low)
  if ok then
    local cached = Mod.matrix_cache[source_guid]
    local found = false
    if cached and cached.tr == tr then
      for _, row in ipairs(cached.rows) do
        if row.guid == target_guid and row.p == target_param then
          row.low, row.high = low, high
          found = true
          break
        end
      end
    end
    if not found then Mod.matrix_cache[source_guid] = nil end
  end
  return ok
end

function Mod.native_link(tr, source_guid, target_guid, target_param, source_param)
  local src, sp, dst, dp = Mod.endpoints(tr, source_guid, target_guid, target_param, false, source_param)
  if not (src and dst) then return nil end
  local pre = "param." .. dp .. "."
  if tonumber(gcp(tr, dst.addr, pre .. "plink.active") or "0") ~= 1
      or tonumber(gcp(tr, dst.addr, pre .. "plink.effect") or "-1") ~= src.pos
      or tonumber(gcp(tr, dst.addr, pre .. "plink.param") or "-1") ~= sp then return nil end
  local scale = tonumber(gcp(tr, dst.addr, pre .. "plink.scale") or "1") or 1
  local offset = tonumber(gcp(tr, dst.addr, pre .. "plink.offset") or "0") or 0
  return { low = offset, high = offset + scale, dst = dst, param = dp }
end

function Mod.link(tr, source_guid, target_guid, target_param, source_param)
  if Route then
    local route = Route.read(tr, target_guid, target_param)
    local source = State.tree.nodes[source_guid] or Op.node(tr, source_guid)
    local sp = source_param or (source and source.extension and source.extension.output_param)
    local link = sp and Route.find(route, source_guid, sp)
    if link and route.helper and Op.node(tr, route.helper) then
      return { low = link.low, high = link.high, mode = link.mode, route = route,
        source = link, target_param = target_param }
    end
  end
  return Mod.native_link(tr, source_guid, target_guid, target_param, source_param)
end

function Mod.any_native_link(tr, node, param)
  local cur, cp = node, param
  while cur and cp do
    if tonumber(gcp(tr, cur.addr, "param." .. cp .. ".plink.active") or "0") == 1 then
      return true
    end
    local parent = cur.parent
    if not parent then break end
    cp = tonumber(gcp(tr, parent.addr,
      "container_map.get." .. cur.pos .. "." .. cp) or "")
    cur = parent
  end
  return false
end

-- The native REAPER links are authoritative. Discover them when the matrix
-- opens, so older projects and mappings made through the parameter menu appear
-- without a second, potentially stale registry in project state.
function Mod.targets(tr, source_guid, force)
  local cached = Mod.matrix_cache[source_guid]
  if cached and cached.tr == tr and not force then return cached.rows end
  traverse(tr)
  local rows = {}
  for guid, node in pairs(State.tree.nodes) do
    if guid ~= source_guid and node.kind == "fx" and not node.offline then
      ensure_params(tr, node)
      for _, param in ipairs(node.params or {}) do
        if param.kind ~= "readout" then
          local link = Mod.link(tr, source_guid, guid, param.p)
          if link then
            rows[#rows + 1] = { guid = guid, p = param.p, node = node,
              name = node.name .. " / " .. param.name, low = link.low, high = link.high,
              mode = link.mode or "total" }
          end
        end
      end
    end
  end
  table.sort(rows, function(a, b)
    if a.node.addr ~= b.node.addr then return a.node.addr < b.node.addr end
    return a.p < b.p
  end)
  Mod.matrix_cache[source_guid] = { rows = rows, tr = tr }
  return rows
end

function Mod.unmap(tr, source_guid, target_guid, target_param, source_param)
  if Route then
    local route = Route.read(tr, target_guid, target_param)
    local source = State.tree.nodes[source_guid] or Op.node(tr, source_guid)
    local sp = source_param or (source and source.extension and source.extension.output_param)
    if sp and Route.find(route, source_guid, sp) then
      return Route.unmap(tr, source_guid, sp, target_guid, target_param)
    end
  end
  local link = Mod.link(tr, source_guid, target_guid, target_param, source_param)
  if not link then return false end
  local pre = "param." .. link.param .. "."
  scp(tr, link.dst.addr, pre .. "plink.active", 0)
  -- Keep other REAPER modulation sources enabled if the user combined them.
  local lfo = tonumber(gcp(tr, link.dst.addr, pre .. "lfo.active") or "0") or 0
  local acs = tonumber(gcp(tr, link.dst.addr, pre .. "acs.active") or "0") or 0
  if lfo == 0 and acs == 0 then scp(tr, link.dst.addr, pre .. "mod.active", 0) end
  Mod.matrix_cache[source_guid] = nil
  return true
end

Route = assert(loadfile(SCRIPT_DIR .. "/MXS Chain routing.lua"))()({
  r = r, U = U, Mod = Mod, Op = Op, T = State.tree, traverse = traverse, gcp = gcp, scp = scp,
  set_link = set_link, hop_endpoint = hop_endpoint,
  macro_mode = function(tr, source, source_param, target_guid, target_param)
    local rack = source.parent
    if rack and rack.kind == "rack" then
      for _, m in ipairs(rack_state(tr, rack).maps) do
        if m.guid == target_guid and m.p == target_param and m.k == source_param + 1 then
          return m.mode
        end
      end
    end
    return "total"
  end,
  drop_macro = function(tr, target_guid, target_param, link)
    local source = Op.node(tr, link.guid)
    local rack = source and source.parent
    if not rack or rack.kind ~= "rack" or source.kind ~= "macro" then return end
    local st = rack_state(tr, rack)
    for i = #st.maps, 1, -1 do
      local m = st.maps[i]
      if m.guid == target_guid and m.p == target_param and m.k == link.param + 1 then
        table.remove(st.maps, i)
      end
    end
    save_rack_state(tr, rack, st)
  end,
})

function Mod.snapshot_key(guid)
  return "P_EXT:FXDR_SNAPSHOT_" .. guid:gsub("[^%w]", "")
end

function Mod.snapshot_info(tr, source_guid)
  local _, value = r.GetSetMediaTrackInfo_String(tr, Mod.snapshot_key(source_guid), "", false)
  local guid, params = (value or ""):match("^([^|]+)|([%d,]+)$")
  if not guid then return nil end
  local out = {}
  for p in params:gmatch("%d+") do out[#out + 1] = tonumber(p) end
  return guid, out
end

function Mod.snapshot_capture(tr, source_guid, slot)
  local target_guid, params = Mod.snapshot_info(tr, source_guid)
  if not target_guid then return false end
  traverse(tr)
  local source, target = State.tree.nodes[source_guid], State.tree.nodes[target_guid]
  if not (source and source.extension and source.extension.snapshot and target) then return false end
  local first = source.extension.snapshot.packed_first
  for half = 0, 1 do
    local packed = 0
    for lane = 0, 3 do
      local p = params[half * 4 + lane + 1]
      local v = p and r.TrackFX_GetParamNormalized(tr, target.addr, p) or 0
      packed = packed + floor(clamp(v, 0, 1) * 4095 + 0.5) * 4096 ^ lane
    end
    r.TrackFX_SetParam(tr, source.addr, first + slot * 2 + half, packed)
  end
  return true
end

function Mod.snapshot_bind(tr, source_guid, target_guid)
  traverse(tr)
  local source, target = State.tree.nodes[source_guid], State.tree.nodes[target_guid]
  if not (source and source.extension and source.extension.snapshot and target) then return false end
  ensure_params(tr, target)
  local params = {}
  for _, param in ipairs(target.params) do
    if param.kind ~= "readout" then params[#params + 1] = param.p end
    if #params == 8 then break end
  end
  if #params == 0 then return false end
  local old_guid, old_params = Mod.snapshot_info(tr, source_guid)
  if old_guid then
    for lane, old_param in ipairs(old_params) do
      Mod.unmap(tr, source_guid, old_guid, old_param,
        source.extension.snapshot.output_first + lane - 1)
    end
  end
  local info = target_guid .. "|" .. table.concat(params, ",")
  r.GetSetMediaTrackInfo_String(tr, Mod.snapshot_key(source_guid), info, true)
  local slot = floor(r.TrackFX_GetParam(tr, source.addr, source.extension.snapshot.selector) + 0.5)
  Mod.snapshot_capture(tr, source_guid, slot)
  for lane, param in ipairs(params) do
    local value = r.TrackFX_GetParamNormalized(tr, target.addr, param)
    r.TrackFX_SetParamNormalized(tr, source.addr,
      source.extension.snapshot.output_first + lane - 1, value)
    if not Mod.map(tr, source_guid, target_guid, param, 0, 1,
        source.extension.snapshot.output_first + lane - 1) then return false end
  end
  return true
end

function Op.unselect_chain(chain)
  for _, device in ipairs(chain.devices) do
    if State.sel[device.guid] then
      State.sel[device.guid] = nil
      if State.sel_primary == device.guid then State.sel_primary = nil end
    end
    for _, sub in ipairs(device.chains or {}) do Op.unselect_chain(sub) end
  end
end

-- feed the rack's chain selector into a chain's mixer zone
function Op.link_selector(tr, R_guid, chain_guid)
  local R = Op.node(tr, R_guid)
  local C = State.tree.nodes[chain_guid]
  if not (R and R.macro and C and C.is_container) then return end
  local ch = make_chain(C)
  if not ch.mixer then return end
  local cur, cp = hop_endpoint(tr, R, ch.mixer, MX.SEL, true)
  if cur then set_link(tr, cur, cp, R.macro, MACRO_SELECTOR, 1, 0) end
end

function Op.link_all_selectors(tr, R_guid)
  local R = Op.node(tr, R_guid)
  if not (R and R.parallel_rack) then return end
  local gs = {}
  for _, ch in ipairs(R.chains) do
    if not ch.bare then gs[#gs + 1] = ch.guid end
  end
  for _, g in ipairs(gs) do Op.link_selector(tr, R_guid, g) end
end

-- new chain container (with mixer) at pos in rack R, returns its GUID
function Op.new_chain(tr, R_guid, pos, name)
  local cg = Op.add(tr, "Container", R_guid, pos)
  if not cg then return end
  Op.add(tr, JS_CHAIN, cg, 0)
  Op.set(tr, cg, "renamed_name", name)
  return cg
end

local function chain_end(C)
  for _, x in ipairs(C.children or {}) do
    if x.kind == "mixer" then return x.pos end
  end
  return C.count
end

function Op.map(tr, R_guid, k, tguid, p, mn, mx, sync_macro, mode)
  traverse(tr)
  local R, target = State.tree.nodes[R_guid], State.tree.nodes[tguid]
  if not (R and R.macro and target) then return false end
  if mode or Route and Route.read(tr, tguid, p) then
    return Route.assign(tr, R.macro.guid, k - 1, tguid, p,
      mode or "total", mn, mx)
  end
  local cur, cp = hop_endpoint(tr, R, target, p, true)
  if not cur then return false end
  if sync_macro and mx ~= mn then
    local v = r.TrackFX_GetParamNormalized(tr, target.addr, p)
    r.TrackFX_SetParamNormalized(tr, R.macro.addr, k - 1, clamp((v - mn) / (mx - mn), 0, 1))
  end
  local scale = clamp(mx - mn, -1, 1)
  mn = clamp(mn, -1, 1)
  return set_link(tr, cur, cp, R.macro, k - 1, scale, mn)
end

-- A saved mapping is only authoritative while REAPER's native parameter link
-- still points at its macro. Direct writes to a linked target can disable it.
function Op.macro_link(tr, R, mapping, target)
  if not (R and R.macro and mapping and target) then return false end
  if Route and target.guid then
    local route = Route.read(tr, target.guid, mapping.p)
    if Route.find(route, R.macro.guid, mapping.k - 1) and route.helper
      and Op.node(tr, route.helper) then return true end
  end
  local cur, cp = hop_endpoint(tr, R, target, mapping.p, false)
  if not cur then return false end
  local pre = "param." .. cp .. "."
  local function number(key) return tonumber(gcp(tr, cur.addr, pre .. key) or "") end
  return number("plink.active") == 1 and number("mod.active") == 1
    and number("plink.effect") == R.macro.pos and number("plink.param") == mapping.k - 1
end

-- Move the link itself when a mapped knob is in Modify mode. Never write the
-- target parameter: REAPER interprets that as overriding its native link.
function Op.macro_range(tr, R, mapping, target, mn, mx)
  if not (R and R.macro and mapping and target) then return false end
  if Route and target.guid and Route.read(tr, target.guid, mapping.p) then
    local ok = Route.assign(tr, R.macro.guid, mapping.k - 1, target.guid, mapping.p,
      mapping.mode == "modify" and "modify" or "total", mn, mx)
    if ok then mapping.min, mapping.max = mn, mx end
    return ok
  end
  local cur, cp = hop_endpoint(tr, R, target, mapping.p, false)
  local scale = clamp(mx - mn, -1, 1)
  mn = clamp(mn, -1, 1)
  if not cur then return false end
  if Op.macro_link(tr, R, mapping, target) then
    local pre = "param." .. cp .. "."
    if not scp(tr, cur.addr, pre .. "plink.scale", scale)
      or not scp(tr, cur.addr, pre .. "plink.offset", mn) then return false end
  elseif not set_link(tr, cur, cp, R.macro, mapping.k - 1, scale, mn) then return false end
  mapping.min, mapping.max = mn, mn + scale
  return true
end

function Op.macro_target_edit(tr, R, mapping, target, value, origin)
  if not mapping or mapping.mode ~= "modify" then return false end
  if Route and target.guid then
    local route = Route.read(tr, target.guid, mapping.p)
    if route then return Route.set_base(tr, route, value) end
  end
  local delta = clamp(value, 0, 1) - origin.value
  return Op.macro_range(tr, R, mapping, target, origin.min + delta, origin.max + delta)
end

function Op.unmap(tr, R_guid, tguid, p)
  traverse(tr)
  local R, target = State.tree.nodes[R_guid], State.tree.nodes[tguid]
  if not (R and target) then return end
  if Route and R.macro then
    local route = Route.read(tr, tguid, p)
    if route then
      for _, link in ipairs(route.links) do
        if link.guid == R.macro.guid then
          return Route.unmap(tr, link.guid, link.param, tguid, p)
        end
      end
    end
  end
  local cur, cp = hop_endpoint(tr, R, target, p, false)
  if cur then scp(tr, cur.addr, "param." .. cp .. ".plink.active", 0) end
end

-- a macro mapping m of rack R taken away (its link at the end of the frame, its entry in the rack state now)
function Op.unmap_macro(tr, R, st, mapping)
  queue("Unmap macro", function() Op.unmap(tr, R.guid, mapping.guid, mapping.p) end)
  for i, x in ipairs(st.maps) do
    if x == mapping then
      table.remove(st.maps, i)
      break
    end
  end
  save_rack_state(tr, R, st)
end

function Op.group(tr, guids)
  traverse(tr)
  local nodes = {}
  for _, guid in ipairs(guids) do
    local d = State.tree.nodes[guid]
    if d and not HIDDEN[d.kind] then nodes[#nodes + 1] = d end
  end
  if #nodes == 0 then return end
  local P = nodes[1].parent
  for _, node in ipairs(nodes) do
    if node.parent ~= P then Op.stop("Only devices in the same chain can be grouped.") end
  end
  if P and P.kind == "rack" and P.parallel_rack then
    Op.stop("These are rack chains; select devices inside a chain to group them.")
  end
  table.sort(nodes, function(a, b) return a.pos < b.pos end)
  local order, helper_of = {}, {}
  for i, node in ipairs(nodes) do
    order[i] = node.guid
    -- (a sidechained device: its helper, the FX right before it, goes into the rack with it. The rack is made
    -- between the two, which is where the device stopped being its helper's)
    helper_of[node.guid] = node.sc and node.sc.guid
  end
  local pg = P and P.guid

  local R_guid = Op.add(tr, "Container", pg, nodes[1].pos)
  if not R_guid then Op.stop("Could not create a container (REAPER 7 is required).") end
  Op.set(tr, R_guid, "renamed_name", "FX Rack")
  Op.add(tr, JS_MACRO, R_guid, 0)
  local chain = Op.new_chain(tr, R_guid, 1, "Chain")
  if not chain then return end
  for _, g in ipairs(order) do
    local C = Op.node(tr, chain)
    Op.move(tr, g, chain, chain_end(C))
    Op.set(tr, g, "parallel", 0)
    if helper_of[g] and Op.node(tr, helper_of[g]) then
      Op.move(tr, helper_of[g], chain, Op.node(tr, g).pos)
      Op.set(tr, helper_of[g], "parallel", 0)
      Op.sc_route(tr, g)       -- (the rack carries the sidechain's channels in to it)
    end
  end
  Op.fix_parallel(tr, R_guid)
  Op.expose_macros(tr, R_guid)
  Op.link_selector(tr, R_guid, chain)
  select_only(R_guid)
  return R_guid
end

-- an .RfxChain just added (guids: its new FX), as a rack named after the file -- ≡ "Open .rfxchain as
-- rack". Its devices at the top (a container in it keeps its own); a chain that is one rack already (a
-- saved rack preset) stays as it is. -> the rack's guid
function Op.rack_chain(tr, guids, path)
  if not cfg.chain_rack or #guids == 0 then return end
  traverse(tr)
  local new, top = {}, {}
  for _, guid in ipairs(guids) do new[guid] = true end
  -- (inside one of them -- any level up: a rack's chain is a node of its own -- it stays where it is)
  local function inside(d)
    local p = d.parent
    while p do
      if new[p.guid] then return true end
      p = p.parent
    end
  end
  for _, guid in ipairs(guids) do
    local d = State.tree.nodes[guid]
    if d and not HIDDEN[d.kind] and not inside(d) then top[#top + 1] = guid end
  end
  if #top == 0 then return end
  if #top == 1 and State.tree.nodes[top[1]].kind == "rack" then return top[1] end
  local R = Op.group(tr, top)
  local name = path and path:match("([^/\\]+)%.[Rr][Ff][Xx][Cc][Hh][Aa][Ii][Nn]$")
  if R and name then Op.set(tr, R, "renamed_name", name) end
  return R
end

function Op.ungroup(tr, R_guid)
  local R = Op.node(tr, R_guid)
  if not R or R.kind ~= "rack" then return end
  if #R.chains > 1 then
    Op.stop("Only racks with a single chain can be ungrouped.\nDelete the other chains first.")
  end
  local devs = {}
  for i, d in ipairs(R.chains[1] and R.chains[1].devices or {}) do devs[i] = d.guid end
  local pg = R.parent and R.parent.guid
  for _, g in ipairs(devs) do
    local R2 = Op.node(tr, R_guid)
    Op.move(tr, g, pg, R2.pos)
  end
  r.GetSetMediaTrackInfo_String(tr, rack_key(R), "", true)
  Op.delete(tr, R_guid)
  if pg then
    local P = Op.node(tr, pg)
    if P and P.parent and P.parent.kind == "rack" then Op.fix_parallel(tr, P.parent.guid) end
  end
  rstate[tostring(tr) .. R_guid] = nil
end

-- turn a single-chain (series) rack into a chain container so more chains can be added
function Op.wrap_series(tr, R_guid)
  local R = Op.node(tr, R_guid)
  if not R or R.parallel_rack then return end
  local devs = {}
  for i, d in ipairs(R.chains[1].devices) do devs[i] = d.guid end
  local chain = Op.new_chain(tr, R_guid, R.count, "Chain 1")
  if not chain then return end
  for _, g in ipairs(devs) do
    local C = Op.node(tr, chain)
    Op.move(tr, g, chain, chain_end(C))
    Op.set(tr, g, "parallel", 0)
  end
  return chain
end

function Op.add_chain(tr, R_guid)
  local R = Op.node(tr, R_guid)
  if not R then return end
  if not R.parallel_rack and #R.chains[1].devices > 0 then Op.wrap_series(tr, R_guid) end
  R = Op.node(tr, R_guid)
  local n = R.parallel_rack and #R.chains or 0
  local chain = Op.new_chain(tr, R_guid, R.count, "Chain " .. (n + 1))
  Op.fix_parallel(tr, R_guid)
  if chain then Op.link_selector(tr, R_guid, chain) end
  return chain
end

-- dropping a device into the chain list creates a new chain with it
function Op.chain_from_device(tr, R_guid, guid)
  local d = Op.node(tr, guid)
  if not d then return end
  local name = d.name
  local old_parent = d.parent and d.parent.guid
  local chain = Op.add_chain(tr, R_guid)
  if not chain then return end
  local C = Op.node(tr, chain)
  Op.move(tr, guid, chain, chain_end(C))
  Op.set(tr, guid, "parallel", 0)
  Op.set(tr, chain, "renamed_name", name)
  if old_parent and old_parent ~= R_guid then
    local P = State.tree.nodes[old_parent]
    if P and P.kind == "rack" then Op.fix_parallel(tr, old_parent) end
  end
  Op.fix_parallel(tr, R_guid)
  return chain
end

-- a rack's chain dragged out to (owner, pos): a new rack there holding it (or a copy). The only chain: the rack goes
function Op.chain_out(tr, R_guid, cg, og, pos, copy)
  local R = Op.node(tr, R_guid)
  if not R then return end
  if not copy and #R.chains == 1 then
    Op.move_device(tr, R_guid, og, pos)
    return R_guid
  end
  local NR = Op.add(tr, "Container", og, pos)
  if not NR then return end
  Op.set(tr, NR, "renamed_name", R.name)
  Op.add(tr, JS_MACRO, NR, 0)
  local ng = cg
  if copy then ng = Op.copy_device(tr, cg, NR, 1) else Op.move(tr, cg, NR, 1) end
  if not ng then return end
  Op.fix_parallel(tr, NR)
  Op.fix_parallel(tr, R_guid)
  Op.expose_macros(tr, NR)
  Op.link_selector(tr, NR, ng)
  select_only(NR)
  return NR
end

function Op.chain_to_track(tr, R_guid, cg, dest, copy)
  traverse(tr)
  local NR = Op.chain_out(tr, R_guid, cg, nil, #State.tree.root, copy)
  if NR then Op.to_track(tr, NR, dest, false) end
end

function Op.chain_reorder(tr, R_guid, cg, pos, copy)
  if copy then
    local c = Op.copy_device(tr, cg, R_guid, pos)
    if c then Op.link_selector(tr, R_guid, c) end
  else
    Op.move(tr, cg, R_guid, pos)
  end
  Op.fix_parallel(tr, R_guid)
end

-- move (or copy) a device to the end of another track's FX chain
function Op.to_track(tr, guid, dest, copy)
  local d = Op.node(tr, guid)
  if not d or not dest then return end
  local key = d.kind == "rack" and rack_key(d)
  -- (its sidechain, and those of the plug-ins in a rack: made again on the other track, Op.sc_carry)
  local sidechains = Op.sc_notes(tr, d)
  if not copy and d.sc then
    Op.sc_remove(tr, guid)
    d = Op.node(tr, guid)
  end
  local n = r.TrackFX_GetCount(dest)
  r.TrackFX_CopyToTrack(tr, d.addr, dest, n, not copy)
  scp(dest, n, "parallel", 0)
  local arrived = r.TrackFX_GetFXGUID(dest, n)
  if key then
    -- keep the rack's macro/zone settings
    local _, st = r.GetSetMediaTrackInfo_String(tr, key, "", false)
    local nguid = r.TrackFX_GetFXGUID(dest, n)
    if st ~= "" and nguid then
      r.GetSetMediaTrackInfo_String(dest, "P_EXT:FXDR" .. nguid:gsub("[{}]", ""), st, true)
    end
    if not copy then r.GetSetMediaTrackInfo_String(tr, key, "", true) end
  end
  if #sidechains > 0 and arrived then
    Op.sc_carry(dest, arrived, sidechains)
    if not copy then Op.sc_left_behind(tr, sidechains) end
  end
  if not copy and d.parent and d.parent.kind == "rack" then Op.fix_parallel(tr, d.parent.guid) end
end

function Op.wrap_bare(tr, R_guid, fx_guid)
  local fx_node = Op.node(tr, fx_guid)
  if not fx_node then return end
  local chain = Op.new_chain(tr, R_guid, fx_node.pos, fx_node.name)
  if not chain then return end
  Op.move(tr, fx_guid, chain, 0)
  Op.set(tr, fx_guid, "parallel", 0)
  Op.fix_parallel(tr, R_guid)
  Op.link_selector(tr, R_guid, chain)
  return chain
end

function Op.duplicate(tr, guid)
  local d = Op.node(tr, guid)
  if not d then return end
  r.TrackFX_CopyToTrack(tr, d.addr, tr, insert_addr(d.parent, d.pos + 1), false)
end

-- Plug-ins don't tell REAPER their default values, so the first reset of a plug-in type loads a
-- fresh instance on a hidden temporary track, reads all its values and removes it again. The
-- result is kept in Data/FXDR parameter defaults.txt, so that only happens once per plug-in.
Op.pdef = { db = nil, file = r.GetResourcePath() .. "/Data/FXDR parameter defaults.txt" }

function Op.pdef_name(tr, d)
  if d.fxdr_gain then return JS_GAIN end
  if d.kind == "sc" then return JS_SC end
  if d.typ == "JS" then
    local ident = gcp(tr, d.addr, "fx_ident") or ""
    local eff = r.GetResourcePath() .. "/Effects/"
    if ident:sub(1, #eff) == eff then ident = ident:sub(#eff + 1) end
    if ident ~= "" then return "JS:" .. ident end
  end
  return d.full_name
end

function Op.param_defaults(tr, d)
  local P = Op.pdef
  if not P.db then
    P.db = {}
    local defaults_file = io.open(P.file, "r")
    if defaults_file then
      for line in defaults_file:lines() do
        local k, vals = line:match("^(.-)\t(.*)$")
        if k then
          local t = {}
          for v in vals:gmatch("%S+") do t[#t + 1] = tonumber(v) or false end
          P.db[k] = t
        end
      end
      defaults_file:close()
    end
  end
  local name = Op.pdef_name(tr, d)
  if not name or name == "" then return nil end
  if P.db[name] ~= nil then return P.db[name] or nil end
  r.PreventUIRefresh(1)
  local index = r.CountTracks(0)
  r.InsertTrackAtIndex(index, false)
  local tt = r.GetTrack(0, index)
  r.SetMediaTrackInfo_Value(tt, "B_SHOWINTCP", 0)
  r.SetMediaTrackInfo_Value(tt, "B_SHOWINMIXER", 0)
  local i = r.TrackFX_AddByName(tt, name, false, -1)
  local defaults
  if i >= 0 then
    r.TrackFX_Show(tt, i, 2)
    defaults = {}
    for p = 0, r.TrackFX_GetNumParams(tt, i) - 1 do defaults[p + 1] = r.TrackFX_GetParamNormalized(tt, i, p) end
  end
  r.DeleteTrack(tt)
  r.PreventUIRefresh(-1)
  if not defaults then
    P.db[name] = false
    return nil
  end     -- (not loadable: not tried again this session)
  P.db[name] = defaults
  r.RecursiveCreateDirectory(r.GetResourcePath() .. "/Data", 0)
  local defaults_file = io.open(P.file, "a")
  if defaults_file then
    local parts = {}
    for k, v in ipairs(defaults) do parts[k] = string.format("%.6g", v) end
    defaults_file:write(name:gsub("[\t\n]", " "), "\t", table.concat(parts, " "), "\n")
    defaults_file:close()
  end
  return defaults
end

-- double-click on a knob: the plug-in's default value for it
function Op.reset_param(tr, d, p, label)
  r.Undo_BeginBlock()
  local t = Op.param_defaults(tr, d)
  local v = t and t[p + 1]
  if v then r.TrackFX_SetParamNormalized(tr, d.addr, p, v) end
  r.Undo_EndBlock("Reset " .. (label or "parameter"), -1)
end

-- Track versions: whole states of a track -- its
-- FX, items, envelopes, volume and pan -- kept in the project with the track (P_EXT). One is the active one:
-- the track as it is. Switching keeps the active one's edits (it is saved first), then loads the other; "Save
-- as new version" keeps the track as it is as a version and goes on in a copy. The track stays itself: its
-- GUID, name, color, folder, arm / input, selection and height are never taken from a version.
-- (kept as they are now, never taken from a version: what the track is, where it is, and mixing actions --
-- arm, mute, solo)
Op.VER_KEEP = { TRACKID = true, NAME = true, PEAKCOL = true, ISBUS = true, REC = true, SEL = true, TRACKHEIGHT = true,
  SHOWINMIX = true, BUSCOMP = true, MUTESOLO = true }
-- the versions of a track: { active = id, list = { { id =, name = } } }
function Op.ver_read(tr)
  local _, stored = r.GetSetMediaTrackInfo_String(tr, "P_EXT:FXDR_VER", "", false)
  local v = { active = tonumber(stored:match("^active=(%d+)")), list = {}, next = tonumber(stored:match("next=(%d+)")) or 1 }
  for id, name in stored:gmatch("\n(%d+)\t([^\n]*)") do
    local nm, kind = name:match("^(.-)\t(%u)$")
    v.list[#v.list + 1] = { id = tonumber(id), name = nm or name, group = kind == "G" }
  end
  return v
end
function Op.ver_write(tr, v)
  local t = { ("active=%d next=%d"):format(v.active or 0, v.next or 1) }
  for _, e in ipairs(v.list) do t[#t + 1] = e.id .. "\t" .. e.name:gsub("[\t\n]", " ") .. (e.group and "\tG" or "") end
  r.GetSetMediaTrackInfo_String(tr, "P_EXT:FXDR_VER", #v.list > 0 and table.concat(t, "\n") or "", true)
end
-- a track's state chunk without the versions it keeps (they are no part of a version): the chunk, and
-- the lines that hold them
function Op.ver_split(ch)
  local out, store, depth, ext, skip = {}, {}, 0, nil, nil
  for line in (ch:gsub("\r", "") .. "\n"):gmatch("(.-)\n") do
    local trimmed = line:match("^%s*(.-)%s*$")
    local opens, closes = trimmed:sub(1, 1) == "<", trimmed == ">"
    if skip then
      store[#store + 1] = line
      if opens then
        depth = depth + 1
      elseif closes then
        depth = depth - 1
        if depth < skip then skip = nil end
      end
    elseif ext and depth == ext and (trimmed:match("^FXDR_VER") or trimmed:match("^<BIN FXDR_VER")) then
      store[#store + 1] = line
      if opens then
        depth = depth + 1
        skip = depth
      end
    else
      out[#out + 1] = line
      if opens then
        depth = depth + 1
        if trimmed:match("^<EXT") then ext = depth end
      elseif closes then
        if ext == depth then ext = nil end
        depth = depth - 1
      end
    end
  end
  while #out > 0 and out[#out] == "" do out[#out] = nil end
  return table.concat(out, "\n") .. "\n", store
end
-- a version's chunk made the track's: the track's own identity lines and its versions put back in
function Op.ver_merge(version, current)
  local cur, store = Op.ver_split(current)
  local keep, depth = {}, 0
  for line in cur:gmatch("(.-)\n") do
    local t = line:match("^%s*(.-)%s*$")
    if depth == 1 then
      local k = t:match("^(%S+)")
      if k and Op.VER_KEEP[k] and not keep[k] then keep[k] = line end
    end
    if t:sub(1, 1) == "<" then depth = depth + 1 elseif t == ">" then depth = depth - 1 end
  end
  local out, used, has_ext = {}, {}, false
  depth = 0
  local lines = {}
  for line in Op.ver_split(version):gmatch("(.-)\n") do lines[#lines + 1] = line end
  for i, line in ipairs(lines) do
    local trimmed = line:match("^%s*(.-)%s*$")
    local k = depth == 1 and trimmed:match("^(%S+)")
    if k and Op.VER_KEEP[k] then
      if keep[k] and not used[k] then
        out[#out + 1] = keep[k]
        used[k] = true
      end
    elseif depth == 1 and i == #lines and trimmed == ">" then
      -- the end of the track: what the version lacks of the track's own lines, and its versions
      for kk, l in pairs(keep) do
        if not used[kk] then table.insert(out, 2, l) end
      end
      if #store > 0 and not has_ext then
        out[#out + 1] = "<EXT"
        for _, l in ipairs(store) do out[#out + 1] = l end
        out[#out + 1] = ">"
      end
      out[#out + 1] = line
    else
      out[#out + 1] = line
      if depth == 1 and trimmed:match("^<EXT") and #store > 0 then
        has_ext = true
        for _, l in ipairs(store) do out[#out + 1] = l end
      end
    end
    if trimmed:sub(1, 1) == "<" then depth = depth + 1 elseif trimmed == ">" then depth = depth - 1 end
  end
  return table.concat(out, "\n") .. "\n"
end
-- A receive in a track's chunk names its source by track number ("AUXRECV 3 ..."), which changes when tracks
-- move or come and go: a version keeps the source's GUID instead, and gets its number back when it is restored
-- (a source that is gone: the receive is left out, with the envelopes that follow it).
function Op.ver_recv_encode(ch)
  return (ch:gsub("\n(%s*)AUXRECV (%d+) ", function(sp, index)
    local src = r.GetTrack(0, tonumber(index))
    return "\n" .. sp .. "AUXRECV " .. (src and r.GetTrackGUID(src) or index) .. " "
  end))
end
function Op.ver_recv_decode(ch, index_of)
  local out, drop = {}, nil
  for line in (ch .. "\n"):gmatch("(.-)\n") do
    local trimmed = line:match("^%s*(.-)%s*$")
    if drop then
      -- (a dropped receive's envelopes: the <AUX...ENV blocks right after it)
      if drop.depth == 0 and not trimmed:match("^<AUX") then
        drop = nil
      else
        if trimmed:sub(1, 1) == "<" then
          drop.depth = drop.depth + 1
        elseif trimmed == ">" then
          drop.depth = drop.depth - 1
        end
      end
    end
    if not drop then
      local indent, guid, rest = line:match("^(%s*)AUXRECV (%b{}) (.*)$")
      if guid then
        local index = index_of(guid)
        if index then
          out[#out + 1] = indent .. "AUXRECV " .. index .. " " .. rest
        else drop = { depth = 0 } end
      else out[#out + 1] = line end
    end
  end
  while #out > 0 and out[#out] == "" do out[#out] = nil end
  return table.concat(out, "\n") .. "\n"
end
function Op.ver_index_of()
  local m = {}
  for i = 0, r.CountTracks(0) - 1 do m[r.GetTrackGUID(r.GetTrack(0, i))] = i end
  return function(g) return m[g] end, m
end
-- a drum rack (RS5k manager's mark): its versions hold its whole folder -- its MIDI bus, pads and layers
function Op.ver_group(tr)
  for _, k in ipairs({ "MPLRS5KMAN_GUIDINTERNAL", "MPLRS5KMAN" }) do
    local ok, v = r.GetSetMediaTrackInfo_String(tr, "P_EXT:" .. k, "", false)
    if ok and v ~= "" then return true end
  end
  return false
end
-- a pad, layer or MIDI bus: its drum rack's track (versions are the drum rack's); else the track itself
function Op.ver_owner(tr)
  if not (tr and r.ValidatePtr2(0, tr, "MediaTrack*")) then return tr end
  local ok, pg = r.GetSetMediaTrackInfo_String(tr, "P_EXT:MPLRS5KMAN_CHILD_PARENTGUID", "", false)
  if ok and pg ~= "" then
    for i = 0, r.CountTracks(0) - 1 do
      local tr = r.GetTrack(0, i)
      local ok2, g = r.GetSetMediaTrackInfo_String(tr, "P_EXT:MPLRS5KMAN_GUIDINTERNAL", "", false)
      if (ok2 and g == pg) or r.GetTrackGUID(tr) == pg then return tr end
    end
  end
  return tr
end
-- the tracks of a folder (all levels) after its parent, and the folder's net depth change (parent included)
function Op.ver_folder(tr)
  local kids = {}
  local pd = r.GetMediaTrackInfo_Value(tr, "I_FOLDERDEPTH")
  local total = pd
  if pd >= 1 then
    local level, i = pd, floor(r.GetMediaTrackInfo_Value(tr, "IP_TRACKNUMBER"))
    while level > 0 and i < r.CountTracks(0) do
      local tr = r.GetTrack(0, i)
      local d = r.GetMediaTrackInfo_Value(tr, "I_FOLDERDEPTH")
      kids[#kids + 1] = tr
      level, total = level + d, total + d
      i = i + 1
    end
  end
  return kids, total
end
Op.VER_SEP = "\n<<FXDR NEXT TRACK>>\n"
Op.VER_SENDS = "<<FXDR SENDS>>\n"
Op.SEND_KEYS = { "B_MUTE", "B_PHASE", "B_MONO", "D_VOL", "D_PAN", "D_PANLAW", "I_SENDMODE", "I_AUTOMODE", "I_SRCCHAN", "I_DSTCHAN",
  "I_MIDIFLAGS" }
-- a send's automation: its volume, pan and mute envelopes (those with points or automation items), as chunks (hex)
Op.SEND_ENVS = { "VOLENV", "PANENV", "MUTEENV" }
function Op.hex(sx) return (sx:gsub(".", function(c) return string.format("%02x", c:byte()) end)) end
function Op.unhex(h) return (h:gsub("%x%x", function(x) return string.char(tonumber(x, 16)) end)) end
-- The sends from a version's tracks to other tracks are kept on those other tracks, so a track's own chunk
-- doesn't have them: a version keeps them (source, destination, settings, automation) and makes them again.
function Op.ver_sends_capture(inside)
  local sends = {}
  for i = 0, r.CountTracks(0) - 1 do
    local dest = r.GetTrack(0, i)
    if not inside[dest] then
      for k = 0, r.GetTrackNumSends(dest, -1) - 1 do
        local src = r.GetTrackSendInfo_Value(dest, -1, k, "P_SRCTRACK")
        if src and inside[src] then
          local v, envs = {}, {}
          for _, key in ipairs(Op.SEND_KEYS) do v[#v + 1] = key .. "=" .. string.format("%.10g", r.GetTrackSendInfo_Value(dest, -1, k, key)) end
          for _, ek in ipairs(Op.SEND_ENVS) do
            local env = r.GetTrackSendInfo_Value(dest, -1, k, "P_ENV:<" .. ek)
            if env and r.ValidatePtr2(0, env, "TrackEnvelope*") and (r.CountEnvelopePoints(env) > 0
              or (r.CountAutomationItems and r.CountAutomationItems(env) > 0)) then
              local ok, ch = r.GetEnvelopeStateChunk(env, "", false)
              if ok then envs[#envs + 1] = ek .. ":" .. Op.hex(ch) end
            end
          end
          sends[#sends + 1] = r.GetTrackGUID(src) .. "\t" .. r.GetTrackGUID(dest) .. "\t" .. table.concat(v, ",") .. "\t" .. table.concat(envs, ";")
        end
      end
    end
  end
  return #sends > 0 and table.concat(sends, "\n") or "-"
end
function Op.ver_sends_parse(text)
  local list = {}
  for line in (text or ""):gmatch("[^\n]+") do
    local src, dest, vals, envs = line:match("^(%b{})\t(%b{})\t([^\t]*)\t?(.*)$")
    if src then
      local e = { src = src, dest = dest, v = {}, env = {} }
      for key, value in vals:gmatch("([%u_]+)=([^,]+)") do e.v[key] = tonumber(value) end
      for ek, hx in envs:gmatch("(%u+):(%x+)") do e.env[ek] = Op.unhex(hx) end
      list[#list + 1] = e
    end
  end
  return list
end
-- (the sends the version's tracks have now to tracks outside them are removed first: the version's are the ones it
-- had. Sends between its own tracks -- the MIDI bus's to the pads -- are in their chunks, and stay.)
function Op.ver_sends_restore(list, tracks)
  local inside = {}
  for _, track in ipairs(tracks) do inside[track] = true end
  for _, track in ipairs(tracks) do
    if r.ValidatePtr2(0, track, "MediaTrack*") then
      for k = r.GetTrackNumSends(track, 0) - 1, 0, -1 do
        if not inside[r.GetTrackSendInfo_Value(track, 0, k, "P_DESTTRACK")] then r.RemoveTrackSend(track, 0, k) end
      end
    end
  end
  local _, map = Op.ver_index_of()
  for _, entry in ipairs(list) do
    local si_, di = map[entry.src], map[entry.dest]
    local src, dest = si_ and r.GetTrack(0, si_), di and r.GetTrack(0, di)
    if src and dest and dest ~= src then
      local si = r.CreateTrackSend(src, dest)
      if si >= 0 then
        for key, value in pairs(entry.v) do r.SetTrackSendInfo_Value(src, 0, si, key, value) end
        -- (its automation: the envelope made, then given the version's chunk)
        for ek, ch in pairs(entry.env) do
          local env = r.GetTrackSendInfo_Value(src, 0, si, "P_ENV:<" .. ek)
          if env and r.ValidatePtr2(0, env, "TrackEnvelope*") then r.SetEnvelopeStateChunk(env, ch, false) end
        end
      end
    end
  end
end
function Op.ver_store(tr, id, group)
  local _, ch = r.GetTrackStateChunk(tr, "", false)
  r.GetSetMediaTrackInfo_String(tr, "P_EXT:FXDR_VER_" .. id, Op.ver_recv_encode((Op.ver_split(ch))), true)
  local inside = { [tr] = true }
  if group then
    -- (the pads keep their own versions inside: no nesting -- the drum rack's are on its own track)
    local parts = {}
    for _, t in ipairs((Op.ver_folder(tr))) do
      inside[t] = true
      local _, c = r.GetTrackStateChunk(t, "", false)
      parts[#parts + 1] = Op.ver_recv_encode(c)
    end
    r.GetSetMediaTrackInfo_String(tr, "P_EXT:FXDR_VERK_" .. id, #parts > 0 and table.concat(parts, Op.VER_SEP) or "-", true)
  end
  r.GetSetMediaTrackInfo_String(tr, "P_EXT:FXDR_VERS_" .. id, Op.ver_sends_capture(inside), true)
end
-- a version's folder as kept (Op.ver_store): the sends kept ahead of the tracks by older versions (or nil), and
-- each track's chunk
function Op.ver_folder_parts(payload)
  local old_sends
  if payload:sub(1, #Op.VER_SENDS) == Op.VER_SENDS then
    local cut = payload:find(Op.VER_SEP, 1, true)
    old_sends = payload:sub(#Op.VER_SENDS + 1, (cut or #payload + 1) - 1)
    payload = cut and payload:sub(cut + #Op.VER_SEP) or "-"
  end
  local chunks = {}
  if payload ~= "-" then
    for part in (payload .. Op.VER_SEP):gmatch("(.-)" .. Op.VER_SEP:gsub("%p", "%%%0")) do chunks[#chunks + 1] = part end
  end
  return chunks, old_sends
end
-- Whether a version's data is whole: its track's chunk, and those of its folder. A version is kept in the
-- project file, and switching to it replaces the track (a drum rack's whole folder) with it: one cut short
-- or changed by hand would replace them with what is left of it.
function Op.ver_whole(want, payload)
  if not U.chunk_whole(want, "TRACK") then return false end
  for _, chunk in ipairs(payload and Op.ver_folder_parts(payload) or {}) do
    if not U.chunk_whole(chunk, "TRACK") then return false end
  end
  return true
end
-- a drum rack's folder made a version's: its tracks replaced by the version's (they keep their GUIDs, so the
-- pads still belong to it), receives found again by GUID; the sends its tracks had to tracks outside made again;
-- the folder's net depth kept, so no track below changes folder; the drum rack's track selected
function Op.ver_restore_folder(tr, payload)
  local kids, total = Op.ver_folder(tr)
  -- (a version saved with its sends ahead of its tracks: those sends)
  local chunks, old_sends = Op.ver_folder_parts(payload)
  for k = #kids, 1, -1 do r.DeleteTrack(kids[k]) end
  local at = floor(r.GetMediaTrackInfo_Value(tr, "IP_TRACKNUMBER"))
  for k = 1, #chunks do r.InsertTrackAtIndex(at + k - 1, false) end
  -- (the tracks' numbers as they will be: the new ones have the GUIDs in their chunks)
  local _, map = Op.ver_index_of()
  for k, chunk in ipairs(chunks) do
    local g = chunk:match("\n%s*TRACKID (%b{})")
    if g then map[g] = at + k - 1 end
  end
  local function index_of(g) return map[g] end
  for k, chunk in ipairs(chunks) do r.SetTrackStateChunk(r.GetTrack(0, at + k - 1), Op.ver_recv_decode(chunk, index_of), false) end
  -- the folder: the parent opens it (if the version has tracks), the last track closes it as before
  if #chunks == 0 then
    r.SetMediaTrackInfo_Value(tr, "I_FOLDERDEPTH", total)
  else
    r.SetMediaTrackInfo_Value(tr, "I_FOLDERDEPTH", 1)
    local sum = 0
    for k = 1, #chunks - 1 do sum = sum + r.GetMediaTrackInfo_Value(r.GetTrack(0, at + k - 1), "I_FOLDERDEPTH") end
    r.SetMediaTrackInfo_Value(r.GetTrack(0, at + #chunks - 1), "I_FOLDERDEPTH", total - 1 - sum)
  end
  local made = {}
  for k = 1, #chunks do made[#made + 1] = r.GetTrack(0, at + k - 1) end
  return index_of, made, old_sends
end
-- keep the track as it is as a version (the first time: two -- the track as it was, and the copy you go on in).
-- A drum rack's: its whole folder.
function Op.ver_new(tr, name)
  tr = Op.ver_owner(tr)
  local group = Op.ver_group(tr)
  r.Undo_BeginBlock2(0)
  local v = Op.ver_read(tr)
  if #v.list == 0 then
    -- the first save: the track as it is is Version 1 (the next save makes Version 2)
    v.list[1], v.active, v.next = { id = 1, name = name or "Version 1", group = group }, 1, 2
    Op.ver_write(tr, v)
    Op.ver_store(tr, 1, group)
    r.Undo_EndBlock2(0, group and "Save drum rack version" or "Save track version", -1)
    return
  end
  local act
  for _, e in ipairs(v.list) do
    if e.id == v.active then act = e end
  end
  Op.ver_store(tr, v.active, act and act.group)
  local id = v.next
  v.list[#v.list + 1] = { id = id, name = name or ("Version " .. id), group = group }
  v.active, v.next = id, id + 1
  Op.ver_write(tr, v)
  Op.ver_store(tr, id, group)
  r.Undo_EndBlock2(0, group and "Save drum rack version" or "Save track version", -1)
end
function Op.ver_switch(tr, id)
  tr = Op.ver_owner(tr)
  local v = Op.ver_read(tr)
  if not v.active or id == v.active then return end
  local _, want = r.GetSetMediaTrackInfo_String(tr, "P_EXT:FXDR_VER_" .. id, "", false)
  if want == "" then return end
  local target, act
  for _, e in ipairs(v.list) do
    if e.id == id then target = e end
    if e.id == v.active then act = e end
  end
  local payload
  if target and target.group then
    payload = select(2, r.GetSetMediaTrackInfo_String(tr, "P_EXT:FXDR_VERK_" .. id, "", false))
    if payload == "" then payload = nil end             -- (its folder wasn't kept: the drum rack's track alone)
  end
  if not Op.ver_whole(want, payload) then
    r.MB("\"" .. (target and target.name or tostring(id)) .. "\" can't be opened: its data in the project is damaged. "
      .. "The track was left as it is.", TITLE, 0)
    return
  end
  r.Undo_BeginBlock2(0)
  r.PreventUIRefresh(1)
  Op.ver_store(tr, v.active, act and act.group)        -- (the active version keeps its edits)
  v.active = id
  Op.ver_write(tr, v)
  local _, sends = r.GetSetMediaTrackInfo_String(tr, "P_EXT:FXDR_VERS_" .. id, "", false)
  local index_of, made, old_sends
  if payload then
    index_of, made, old_sends = Op.ver_restore_folder(tr, payload)
  else
    index_of = Op.ver_index_of()
  end
  local _, cur = r.GetTrackStateChunk(tr, "", false)
  local depth = r.GetMediaTrackInfo_Value(tr, "I_FOLDERDEPTH")
  r.SetTrackStateChunk(tr, Op.ver_merge(Op.ver_recv_decode(want, index_of), cur), false)
  r.SetMediaTrackInfo_Value(tr, "I_FOLDERDEPTH", depth)      -- (as the folder was just made)
  -- its sends to other tracks, as the version had them (a version from before they were kept: left as they are)
  if sends == "" then sends = old_sends end
  if sends and sends ~= "" then
    local tracks = { tr }
    for _, t in ipairs(made or {}) do tracks[#tracks + 1] = t end
    Op.ver_sends_restore(Op.ver_sends_parse(sends ~= "-" and sends or ""), tracks)
  end
  if payload then
    r.SetOnlyTrackSelected(tr)
    State.last_tr = tr
  end
  r.PreventUIRefresh(-1)
  r.TrackList_AdjustWindows(false)
  r.UpdateArrange()
  r.Undo_EndBlock2(0, (payload and "Drum rack version: " or "Track version: ") .. (target and target.name or id), -1)
end
function Op.ver_rename(tr, id, name)
  tr = Op.ver_owner(tr)
  local v = Op.ver_read(tr)
  for _, e in ipairs(v.list) do
    if e.id == id then e.name = name end
  end
  Op.ver_write(tr, v)
  r.Undo_OnStateChangeEx2(0, "Rename track version", 1, -1)
end
-- (never the active one: the track is it)
function Op.ver_delete(tr, id)
  tr = Op.ver_owner(tr)
  local v = Op.ver_read(tr)
  if id == v.active then return end
  for i, e in ipairs(v.list) do
    if e.id == id then
      table.remove(v.list, i)
      break
    end
  end
  r.Undo_BeginBlock2(0)
  r.GetSetMediaTrackInfo_String(tr, "P_EXT:FXDR_VER_" .. id, "", true)
  r.GetSetMediaTrackInfo_String(tr, "P_EXT:FXDR_VERK_" .. id, "", true)
  r.GetSetMediaTrackInfo_String(tr, "P_EXT:FXDR_VERS_" .. id, "", true)
  -- (one left: that is the track itself -- no versions any more)
  if #v.list <= 1 then
    if v.list[1] then
      r.GetSetMediaTrackInfo_String(tr, "P_EXT:FXDR_VER_" .. v.list[1].id, "", true)
      r.GetSetMediaTrackInfo_String(tr, "P_EXT:FXDR_VERK_" .. v.list[1].id, "", true)
      r.GetSetMediaTrackInfo_String(tr, "P_EXT:FXDR_VERS_" .. v.list[1].id, "", true)
    end
    v.list, v.active = {}, nil
  end
  Op.ver_write(tr, v)
  r.Undo_EndBlock2(0, "Delete track version", -1)
end
function Op.ver_name(tr)
  local v = Op.ver_read(Op.ver_owner(tr))
  for _, e in ipairs(v.list) do
    if e.id == v.active then return e.name end
  end
end

-- duplicate a device into owner (nil = track) at pos; returns the copy's GUID
function Op.copy_device(tr, guid, owner_guid, pos)
  traverse(tr)
  local src = State.tree.nodes[guid]
  local owner = owner_guid and State.tree.nodes[owner_guid]
  if not src or (owner_guid and not owner) then return end
  -- (its sidechain -- and those of the plug-ins in a rack -- noted first: TrackFX_CopyToTrack copies the plug-in
  -- alone, not the helper before it, nor a receive. The copy gets its own: the same source, the helper's and
  -- the receive's settings, on or off -- on channels of its own, so the two don't process one signal twice)
  local sidechains = Op.sc_notes and Op.sc_notes(tr, src) or {}
  r.TrackFX_CopyToTrack(tr, src.addr, tr, insert_addr(owner, pos), false)
  traverse(tr)
  local list = owner and owner.children or State.tree.root
  local c = list and list[pos + 1]
  if not c then return end
  Op.set(tr, c.guid, "parallel", 0)
  if owner and owner.kind == "rack" then Op.fix_parallel(tr, owner_guid) end
  local copy = c.guid
  if #sidechains > 0 then
    Op.sc_carry(tr, copy, sidechains)
    traverse(tr)
  end
  return copy
end

-- the selected devices in chain order (a selected rack carries its contents)
function Op.ordered_sel()
  local out = {}
  local function walk(list)
    for _, d in ipairs(list) do
      if State.sel[d.guid] and not HIDDEN[d.kind] then
        out[#out + 1] = d.guid
      elseif d.children then walk(d.children) end
    end
  end
  walk(State.tree.root)
  return out
end

-- move (or copy) several devices to owner / pos, keeping their order
function Op.move_many(tr, guids, og, pos, copy)
  local at = pos
  for _, guid in ipairs(guids) do
    local n = Op.node(tr, guid)
    local owner = og and Op.node(tr, og)
    if n and not (owner and is_ancestor(n, owner)) then
      if copy then
        if Op.copy_device(tr, guid, og, at) then at = at + 1 end
      else
        Op.move_device(tr, guid, og, at)
        local m = Op.node(tr, guid)
        if m then at = m.pos + 1 end
      end
    end
  end
end

-- ctrl+D: each selected device gets a copy right after itself
function Op.duplicate_selected(tr)
  local list = {}
  for g in pairs(State.sel) do
    local d = State.tree.nodes[g]
    if d and not HIDDEN[d.kind] then list[#list + 1] = g end
  end
  if #list == 0 then return end
  queue("Duplicate FX", function()
    local new = {}
    for _, device_guid in ipairs(list) do
      local d = Op.node(tr, device_guid)
      if d then
        local c = Op.copy_device(tr, device_guid, d.parent and d.parent.guid, d.pos + 1)
        if c then
          new[c] = true
          State.reveal = c
        end
      end
    end
    if next(new) then
      State.sel = new
      State.sel_primary = next(new)
    end
  end)
end

-- move a device and keep parallel flags consistent
function Op.move_device(tr, guid, owner_guid, pos)
  local d = Op.node(tr, guid)
  if not d then return end
  local old_parent = d.parent and d.parent.guid
  Op.move(tr, guid, owner_guid, pos)
  Op.set(tr, guid, "parallel", 0)
  if old_parent then
    local P = State.tree.nodes[old_parent]
    if P and P.kind == "rack" then Op.fix_parallel(tr, old_parent) end
  end
end

ctx.Op, ctx.chain_end = Op, chain_end
