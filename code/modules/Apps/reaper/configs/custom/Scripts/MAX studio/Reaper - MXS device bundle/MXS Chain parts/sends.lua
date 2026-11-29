-- @license MIT
-- The send bar. Part of MXS Chain.

local ctx = ...
local r, U, TITLE, EXT, HAS_JS = ctx.r, ctx.U, ctx.TITLE, ctx.EXT, ctx.HAS_JS
local HAS_NAMED, HAS_RACKS, floor, abs = ctx.HAS_NAMED, ctx.HAS_RACKS, ctx.floor, ctx.abs
local clamp, FONT, State, cfg, save_cfg = ctx.clamp, ctx.FONT, ctx.State, ctx.cfg, ctx.save_cfg
local prefs, JS_MACRO, JS_GAIN, SCP = ctx.prefs, ctx.JS_MACRO, ctx.JS_GAIN, ctx.SCP
local SC_TYPES, SK, update_metrics = ctx.SC_TYPES, ctx.SK, ctx.update_metrics
local load_theme, Drag, Dock, lock = ctx.load_theme, ctx.Drag, ctx.Dock, ctx.lock
local select_track, scp, clean_name = ctx.select_track, ctx.scp, ctx.clean_name
local traverse, rebuild_all_params = ctx.traverse, ctx.rebuild_all_params
local rack_state, save_rack_state, macro_name = ctx.rack_state, ctx.save_rack_state, ctx.macro_name
local enclosing_rack, newfx, queue = ctx.enclosing_rack, ctx.newfx, ctx.queue
local select_only, Op, SC, Preset = ctx.select_only, ctx.Op, ctx.SC, ctx.Preset
local toggle_window, custom_action_id = ctx.toggle_window, ctx.custom_action_id
local custom_action_name, add_fx, Menu = ctx.custom_action_name, ctx.add_fx, ctx.Menu
local popup, Sampler = ctx.popup, ctx.Sampler

---------------------------------------------------------------------------
-- Send bar: quick sends to the destinations used most in the project
---------------------------------------------------------------------------

local Sends = { psc = -1 }

-- a new send starts silent (-inf), to be turned up
function Sends.add(tr, dest)
  local si = r.CreateTrackSend(tr, dest)
  if si and si >= 0 then r.SetTrackSendInfo_Value(tr, 0, si, "D_VOL", 0) end
  return si
end

function Sends.dest(track, send)
  local dt = r.GetTrackSendInfo_Value(track, 0, send, "P_DESTTRACK")
  if dt == nil or type(dt) == "number" then
    if r.APIExists("BR_GetMediaTrackSendInfo_Track") then dt = r.BR_GetMediaTrackSendInfo_Track(track, 0, send, 1) end
  end
  if dt == nil or type(dt) == "number" then return nil end
  return dt
end

-- audio sends only (RS5k manager's MIDI bus feeds pads with MIDI-only sends)
function Sends.is_audio(t, s) return r.GetTrackSendInfo_Value(t, 0, s, "I_SRCCHAN") >= 0 end

-- tracks that belong to an RS5k manager drum rack (pads, layers, MIDI bus) are not suggested
function Sends.internal(track)
  for _, k in ipairs({ "MPLRS5KMAN_CHILD_PARENTGUID", "MPLRS5KMAN_MIDIBUS" }) do
    local ok, v = r.GetSetMediaTrackInfo_String(track, "P_EXT:" .. k, "", false)
    if ok and v ~= "" then return true end
  end
  return false
end

-- how many sends in the project go to each track
function Sends.usage()
  local psc = r.GetProjectStateChangeCount(0)
  if Sends.psc == psc and Sends.counts then return Sends.counts end
  local counts = {}
  for i = 0, r.CountTracks(0) - 1 do
    local tr = r.GetTrack(0, i)
    for s = 0, r.GetTrackNumSends(tr, 0) - 1 do
      local dt = Sends.dest(tr, s)
      if dt and Sends.is_audio(tr, s) and not Sends.internal(dt) then counts[dt] = (counts[dt] or 0) + 1 end
    end
  end
  Sends.psc, Sends.counts = psc, counts
  return counts
end

function Sends.find(tr, dest)
  for s = 0, r.GetTrackNumSends(tr, 0) - 1 do
    if Sends.dest(tr, s) == dest and r.GetTrackSendInfo_Value(tr, 0, s, "I_SRCCHAN") >= 0 then return s end
  end
end

-- send tracks: "send", "Send", "SEND", ...; "sd" as a word of its own; "aux" starting a word ("AUX", "Aux 2")
function Sends.sendish(name)
  local n = name:lower()
  return n:find("send", 1, true) ~= nil or n:find("%f[%w]sd%f[%W]") ~= nil or n:find("%f[%w]aux") ~= nil
end

-- effect / return tracks: "FX", "Fx -3", "Reverb FX", "Return A", "Rtn", "Bus FX", ...
function Sends.fxish(name)
  local n = name:lower()
  return n:find("%f[%w]fx%f[%W]") ~= nil or n:find("%f[%w]fx%d") ~= nil or n:find("return", 1, true) ~= nil
    or n:find("%f[%w]rtn%f[%W]") ~= nil
end

function Sends.num(t) return r.GetMediaTrackInfo_Value(t, "IP_TRACKNUMBER") end

-- destinations for the bar: this track's sends first, then the most used ones
function Sends.list(tr)
  local counts = Sends.usage()
  local out, seen = {}, { [tr] = true }
  for send = 0, r.GetTrackNumSends(tr, 0) - 1 do
    local dt = Sends.dest(tr, send)
    -- this track's own audio sends always show (also ones added manually to drum rack tracks)
    if dt and not seen[dt] and Sends.is_audio(tr, send) then
      seen[dt] = true
      out[#out + 1] = dt
    end
  end
  local others = {}
  for dt, count in pairs(counts) do
    if not seen[dt] and r.ValidatePtr2(0, dt, "MediaTrack*") then others[#others + 1] = { dt, count } end
  end
  table.sort(others, function(a, b)
    if a[2] ~= b[2] then return a[2] > b[2] end
    return Sends.num(a[1]) < Sends.num(b[1])
  end)
  for _, other in ipairs(others) do out[#out + 1] = other[1] end
  return out
end

function Sends.name(t)
  local _, name = r.GetSetMediaTrackInfo_String(t, "P_NAME", "", false)
  if name == "" then name = "Track " .. floor(Sends.num(t)) end
  return name
end

function Sends.menu(tr)
  local counts = Sends.usage()
  -- (tracks pinned to the top of the arrange view, unless the project overrides pinning)
  local pins_on = floor(r.GetSetProjectInfo(0, "PROJECT_TCP_UI_FLAGS", 0, false)) & 1 == 0
  local pinned, first, fxs, rest = {}, {}, {}, {}
  for i = 0, r.CountTracks(0) - 1 do
    local other = r.GetTrack(0, i)
    if other ~= tr then
      local nm = Sends.name(other)
      local send = Sends.find(tr, other)
      local item = { floor(Sends.num(other)) .. "  " .. nm .. ((counts[other] or 0) > 0 and ("   (" .. counts[other] .. ")") or ""),
        function()
          if send then r.RemoveTrackSend(tr, 0, send) else Sends.add(tr, other) end
          r.Undo_OnStateChangeEx2(0, send and "Remove send" or "Add send", 1, -1)
        end, checked = send ~= nil }
      -- pinned tracks first, then send / aux tracks, effect / return tracks, then the rest
      if pins_on and r.GetMediaTrackInfo_Value(other, "B_TCPPIN") > 0 then
        pinned[#pinned + 1] = item
      elseif Sends.sendish(nm) then
        first[#first + 1] = item
      elseif Sends.fxish(nm) then
        fxs[#fxs + 1] = item
      else rest[#rest + 1] = item end
    end
  end
  local items = {}
  for _, it in ipairs(pinned) do items[#items + 1] = it end
  for _, it in ipairs(first) do items[#items + 1] = it end
  for _, it in ipairs(fxs) do items[#items + 1] = it end
  if #pinned + #first + #fxs > 0 and #rest > 0 then items[#items + 1] = "-" end
  for _, it in ipairs(rest) do items[#items + 1] = it end
  if #items == 0 then items[1] = { "No other tracks", nil, disabled = true } end
  popup(items)
end

function Sends.item_menu(tr, dest)
  local send = Sends.find(tr, dest)
  local mode = send and floor(r.GetTrackSendInfo_Value(tr, 0, send, "I_SENDMODE")) or 0
  local function set_mode(m)
    return function()
    r.SetTrackSendInfo_Value(tr, 0, send, "I_SENDMODE", m)
    r.Undo_OnStateChangeEx2(0, "Send mode", 1, -1)
  end
  end
  popup({
    { "Post-fader", set_mode(0), checked = mode == 0, disabled = not send },
    { "Pre-fader (post-FX)", set_mode(3), checked = mode == 3 or mode == 2, disabled = not send },
    { "Pre-FX", set_mode(1), checked = mode == 1, disabled = not send },
    { "Show volume envelope", function() Sends.envelope(tr, send, "show") end, disabled = not send },
    "-",
    { send and "Remove send" or "Add send", function()
        if send then r.RemoveTrackSend(tr, 0, send) else Sends.add(tr, dest) end
        r.Undo_OnStateChangeEx2(0, send and "Remove send" or "Add send", 1, -1)
      end },
  })
end

-- The last touched send. REAPER's "last touched parameter" actions (alt+A, or a script for it) only know FX
-- parameters, so a send level set in the bar is remembered here with what REAPER called last touched then.
-- Until something else is touched, such a shortcut pressed in the Chain is for this send's volume envelope.
-- (Op.touch_param clears it: touching the same FX parameter again leaves REAPER's answer unchanged.)
local function touched_fx()
  local ok, tn, fx, p = r.GetLastTouchedFX()
  return ok and (tn .. ":" .. fx .. ":" .. p) or ""
end

function Sends.touch(tr, dest)
  State.send_touch = { tr = tr, dest = dest, fx = touched_fx() }
end

function Sends.last_touched()
  local t = State.send_touch
  if not t then return end
  if touched_fx() ~= t.fx or not (r.ValidatePtr2(0, t.tr, "MediaTrack*") and r.ValidatePtr2(0, t.dest, "MediaTrack*")) then
    State.send_touch = nil
    return
  end
  local si = Sends.find(t.tr, t.dest)
  if si then return t.tr, si end
end

-- a send's volume envelope in the arrange view. how: "show" (visible and on), "visible" (show / hide) or
-- "active" (on / bypassed; a hidden one is shown and on). A new one starts with a point at the send's level, so
-- showing it never changes what is heard.
function Sends.envelope(tr, si, how)
  local env = si and r.GetTrackSendInfo_Value(tr, 0, si, "P_ENV:<VOLENV")
  if not (env and r.ValidatePtr2(0, env, "TrackEnvelope*")) then return false end
  r.Undo_BeginBlock()
  if r.CountEnvelopePoints(env) == 0 then
    -- (first: REAPER keeps an envelope without points switched off)
    local value = r.ScaleToEnvelopeMode(r.GetEnvelopeScalingMode(env), r.GetTrackSendInfo_Value(tr, 0, si, "D_VOL"))
    r.InsertEnvelopePoint(env, 0, value, 0, 0, false, true)
    r.Envelope_SortPoints(env)
  end
  local ok, ch = r.GetEnvelopeStateChunk(env, "", false)
  if not ok then r.Undo_EndBlock("Send volume envelope", -1) return false end
  local vis = (ch:match("\nVIS (%d)") or "0") == "1"
  local act = (ch:match("\nACT (%d)") or "0") == "1"
  if how == "visible" then vis = not vis; act = act or vis
  elseif how == "active" and vis then act = not act
  else vis, act = true, true end
  ch = ch:gsub("\nVIS %d", "\nVIS " .. (vis and 1 or 0), 1):gsub("\nACT %d", "\nACT " .. (act and 1 or 0), 1)
  r.SetEnvelopeStateChunk(env, ch, false)
  r.TrackList_AdjustWindows(false)
  r.UpdateArrange()
  r.Undo_EndBlock("Send volume envelope", -1)
  return true
end

-- a key whose action is a "last touched FX parameter" envelope action, while a send is the last touched:
-- done for the send instead (true). cmd: the action from the keymap.
function Sends.env_shortcut(cmd)
  if not cmd then return false end
  local tr, si = Sends.last_touched()
  if not tr then return false end
  local id = tonumber(cmd) or r.NamedCommandLookup(cmd)
  local name = (id and id ~= 0 and r.kbd_getTextFromCmd(id, 0) or ""):lower()
  if not (name:find("envelope", 1, true) and name:find("last", 1, true)
      and (name:find("touched", 1, true) or name:find("param", 1, true))) then return false end
  local how = name:find("bypass", 1, true) and "active" or name:find("show/hide", 1, true) and "visible" or "show"
  return Sends.envelope(tr, si, how)
end

local function toggle_cfg(key)
  return function()
  cfg[key] = not cfg[key]
  save_cfg(key)
end
end

local function group_selected(tr)
  local guids = {}
  for g in pairs(State.sel) do guids[#guids + 1] = g end
  if #guids == 0 then return end
  tr = Op.sel_track(guids[1], tr)
  queue("Group devices into rack", function() Op.group(tr, guids) end)
end


-- REAPER's MIDI Arpeggiator -> the Arpeggiator device, in its place, its settings carried over: Rate (notes a
-- beat) as the nearest division, Note Length, Up / Down (Alt: the variants after the whole pattern),
-- the variants, velocity, bypass (queued: one undo point)
function Op.arp_convert(tr, d)
  local A = DeviceAPI.devices and DeviceAPI.devices.arpeggiator
  if not A then return end
  local function get(p) return r.TrackFX_GetParam(tr, d.addr, p) end
  local rate, len, mode = get(0), get(1), floor(get(2) + 0.5)
  local vals = { get(3), get(4), get(5), get(6), get(7) }
  local enabled = r.TrackFX_GetEnabled(tr, d.addr)
  local guid = Op.add(tr, A.fx_name, d.parent and d.parent.guid, d.pos, true)
  local n = guid and Op.node(tr, guid)
  if n then
    local P = A.arp.params
    local div, err = 7, math.huge
    if rate > 0 then
      for i, beat in ipairs(A.arp.beats) do
        local e = abs(math.log(beat * rate))
        if e < err then div, err = i - 1, e end
      end
    end
    r.TrackFX_SetParam(tr, n.addr, P.rate, div)
    r.TrackFX_SetParam(tr, n.addr, P.length, clamp(len * 100, 1, 100))
    r.TrackFX_SetParam(tr, n.addr, P.mode, (mode == 0 or mode == 2) and 1 or 0)
    r.TrackFX_SetParam(tr, n.addr, P.order, mode >= 2 and 1 or 0)
    r.TrackFX_SetParam(tr, n.addr, P.variants, vals[1])
    r.TrackFX_SetParam(tr, n.addr, P.var1, vals[2])
    r.TrackFX_SetParam(tr, n.addr, P.var2, vals[3])
    r.TrackFX_SetParam(tr, n.addr, P.var3, vals[4])
    r.TrackFX_SetParam(tr, n.addr, P.velocity, vals[5])
    r.TrackFX_SetEnabled(tr, n.addr, enabled)
    Op.delete(tr, d.guid)
  end
  return guid
end

function Menu.device_menu(tr, d)
  local R = d.kind == "rack" and d
  local own_w = Op.devw_map()[Op.devw_key(d)]
  local items = {
    { "Rename…", function()
        local ok, name = Modal.inputs("Rename", 1, "Name:,extrawidth=180", d.name)
        if ok then
          scp(tr, d.addr, "renamed_name", name)
          r.Undo_OnStateChangeEx2(0, "Rename FX", 2, -1)
        end
      end, disabled = not HAS_NAMED },
    "-",
    { "Bypass", function()
        r.TrackFX_SetEnabled(tr, d.addr, not d.enabled)
        r.Undo_OnStateChangeEx2(0, "Toggle FX bypass", 2, -1)
      end, checked = not d.enabled },
    { "Offline", function()
        r.TrackFX_SetOffline(tr, d.addr, not d.offline)
        r.Undo_OnStateChangeEx2(0, "Toggle FX offline", 2, -1)
      end, checked = d.offline },
    "-",
    { "Plug-in window", function() toggle_window(tr, d) end, checked = d.floating },
    { "Don't open this plug-in's window when it is added", function() U.nowin_toggle(d.full_name or d.name or "") end,
      checked = Op.nowin(d), disabled = d.kind == "rack" },
    { "Run as (separate / dedicated process)…", function()
        -- REAPER only exposes this per plug-in, in the FX browser's right-click menu
        r.MB("REAPER sets \"Run as\" per plug-in (all instances), not per device, and has no "
          .. "script API for it.\n\nThe FX browser opens now: right-click \"" .. d.name
          .. "\" there and choose Run as -> Dedicated process (or Separate process).\n\n"
          .. "Then set this device Offline and back Online (right-click menu) to reload it.", TITLE, 0)
        select_track(tr)
        r.Main_OnCommand(40271, 0) -- View: Show FX browser window
      end, disabled = d.kind ~= "fx" or d.typ == "JS" },
    { "Sidechain…", function()
        prefs.put("sc_open", d, true)
        Menu.sc_source_menu(tr, d)
      end, disabled = d.kind ~= "fx" or (d.inpins or 0) < 4 },
    { "Map " .. d.name .. " to a parameter", function() Mod.arm(d.guid, tr) end, disabled = not (d.extension and d.extension.output_param),
      checked = Mod.armed and Mod.armed.guid == d.guid },
    { "Collapse", function() prefs.fold_set(d.tr or tr, d.guid, not d.collapsed) end, checked = d.collapsed },
    { "Sampler view", function() prefs.put("rs5k_all", d, not prefs.get("rs5k_all", d)) end,
      checked = d.rs5k and not prefs.get("rs5k_all", d), disabled = not d.rs5k },
    { "Band EQ view (ReaEQ)", function() prefs.put("rs5k_all", d, not prefs.get("rs5k_all", d)) end,
      checked = d.eq8, disabled = not d.reaeq },
    { "Save as the default EQ (new Parametric and M/S EQs start like this)", function() Sampler.EQ.save_default(tr, d) end,
      disabled = not d.eq8able },
    { "Default EQ: restore layout", function() os.remove(Sampler.EQ.DEF_FILE) end,
      disabled = not d.eq8able or not r.file_exists(Sampler.EQ.DEF_FILE) },
    { "Width of " .. d.name .. (own_w and ("  (" .. (own_w > 0 and (own_w .. " px") or "as wide as it needs") .. ")")
        or "  (default)"), nil,
      sub = Op.width_items(own_w, function(v) Op.set_dev_w(d, v) end,
        (d.eq8 or d.simpler or (d.extension and d.extension.view)) and "Default (its own width)"
          or ("Default (" .. (cfg.max_dev_w > 0 and ("at most " .. cfg.max_dev_w .. " px") or "no limit") .. ", from the ≡ menu)"),
        "As wide as it needs"),
      disabled = d.kind == "rack" },
    { "Sidechain switch of this plug-in", nil, disabled = (d.inpins or 0) < 4, sub = (function()
        local items = {}
        local cur = SC.pick_map()[Op.nowin_key(d)]
        local auto = d.scp and d.scp.p
        items[#items + 1] = { "Automatic" .. (auto and "" or " (none found)"), function()
            SC.pick_map()[Op.nowin_key(d)] = nil
            d.scp = nil
            SC.pick_save()
          end, checked = cur == nil }
        items[#items + 1] = "-"
        for _, param in ipairs(d.params or {}) do
          items[#items + 1] = { param.name, function()
              SC.pick_map()[Op.nowin_key(d)] = param.name:gsub("[|=]", "")
              d.scp = nil
              SC.pick_save()
            end, checked = cur == param.name or (not cur and auto == param.p) }
        end
        return items
      end)() },
    { "Show display (meter / compressor curve / sample)", function() prefs.put("vis_off", d, not prefs.get("vis_off", d)) end,
      checked = not prefs.get("vis_off", d), disabled = not (d.fxdr_gain or d.rs5k or Drag.gr_source(tr, d)) },
    "-",
    { "Group into rack\tCtrl+G", function()
        if not State.sel[d.guid] then select_only(d.guid, d.tr) end
        group_selected(tr)
      end, disabled = not HAS_RACKS },
  }
  -- an instrument: also into a drum rack, as its first pad (not one inside a rack, nor on a drum rack already)
  if Op.is_inst(d.full_name or d.name or "") then
    local in_drum = Sampler.drum_rack_of and Sampler.drum_rack_of(tr) ~= nil
    table.insert(items, { "Group into drum rack", function() Sampler.group_drum_rack(tr, d) end,
      disabled = d.parent ~= nil or in_drum })
  end
  if d.extension and d.extension.snapshot then
    local target_guid = Mod.snapshot_info(tr, d.guid)
    local targets = {}
    for _, node in pairs(State.tree.nodes) do
      if node.guid ~= d.guid and node.kind == "fx" and not node.extension then
        local guid, label = node.guid, node.name
        targets[#targets + 1] = { label, function()
          queue("Set Snapshot Grid target", function()
            if not Mod.snapshot_bind(tr, d.guid, guid) then
              Op.stop("Could not map this plug-in to Snapshot Grid.")
            end
          end)
        end, checked = guid == target_guid }
      end
    end
    table.sort(targets, function(a, b) return a[1]:lower() < b[1]:lower() end)
    items[#items + 1] = { "Snapshot target (first eight parameters)", nil, sub = targets,
      disabled = #targets == 0 }
    items[#items + 1] = { "Capture current cell", function()
      queue("Capture Snapshot Grid cell", function()
        local slot = floor(r.TrackFX_GetParam(tr, d.addr, d.extension.snapshot.selector) + 0.5)
        Mod.snapshot_capture(tr, d.guid, slot)
      end)
    end, disabled = not target_guid }
  end
  if R then
    items[#items + 1] = { "Ungroup\tCtrl+Shift+G", function()
      queue("Ungroup rack", function() Op.ungroup(tr, R.guid) end)
    end }
    items[#items + 1] = { "Add chain", function()
      queue("Add rack chain", function()
        local chain = Op.add_chain(tr, R.guid)
        if chain then rack_state(tr, R).sel = chain end
      end)
    end }
    local st = rack_state(tr, R)
    local function shown(on, label) return on and label or nil end
    local what = {}
    for _, w in ipairs({ shown(st.macros, "macros"), shown(st.chains, "chain list"), shown(st.zones, "zones") }) do what[#what + 1] = w end
    items[#items + 1] = { "Use as default (racks open with " .. (#what > 0 and table.concat(what, ", ") or "nothing") .. " shown)", function()
      r.SetExtState(EXT, "rack_view", "m=" .. (st.macros and 1 or 0) .. ",c=" .. (st.chains and 1 or 0) .. ",z=" .. (st.zones and 1 or 0), true)
    end }
    items[#items + 1] = { "Default view: back to macros closed, chain list open", function()
      r.DeleteExtState(EXT, "rack_view", true)
    end, disabled = r.GetExtState(EXT, "rack_view") == "" }
  end
  items[#items + 1] = "-"
  items[#items + 1] = { "Duplicate", function() queue("Duplicate FX", function() Op.duplicate(tr, d.guid) end) end }
  items[#items + 1] = { "Delete", function() queue("Delete FX", function() Op.remove(tr, d.guid) end) end }
  if d.stock_arp and DeviceAPI.devices and DeviceAPI.devices.arpeggiator then
    items[#items + 1] = "-"
    items[#items + 1] = { "Convert to Arpeggiator (stepless Note Length, more modes)", function()
      queue("Convert to Arpeggiator", function() Op.arp_convert(tr, d) end)
    end }
  end
  popup(items)
end

function Menu.param_menu(tr, d, prm)
  local items = {}
  local R = enclosing_rack(d)
  local st = R and rack_state(tr, R)
  local mapping = st and st.lookup[d.guid .. ":" .. prm.p]
  local route = Route.read(tr, d.guid, prm.p)
  if route and R and R.macro then
    mapping = nil
    local chosen = Route.current(route)
    if chosen and chosen.guid == R.macro.guid then
      for _, candidate in ipairs(st.maps) do
        if candidate.guid == d.guid and candidate.p == prm.p
            and candidate.k == chosen.param + 1 then
              mapping = candidate
              break
            end
      end
    end
  end
  if d.fxdr_gain and (prm.p == 4 or prm.p == 6) then
    -- Utility: the width knob is either Width or Mid/Side
    local ms = r.TrackFX_GetParam(tr, d.addr, 5) >= 0.5
    local function set(v)
      return function()
      r.TrackFX_SetParam(tr, d.addr, 5, v)
      d.params = nil
      r.Undo_OnStateChangeEx2(0, "Gain: width mode", 2, -1)
    end
    end
    items[#items + 1] = { "Width (0 - 200 %)", set(0), checked = not ms }
    items[#items + 1] = { "Mid/Side (100M - 100S)", set(1), checked = ms }
    items[#items + 1] = "-"
  end
  for _, it in ipairs({
    { "Show track envelope", function()
        -- (an envelope already there but hidden is shown too)
        local env = r.GetFXEnvelope(tr, d.addr, prm.p, true)
        if env then r.GetSetEnvelopeInfo_String(env, "VISIBLE", "1", true) end
        r.TrackList_AdjustWindows(false)
      end },
    { "Open plug-in window", function()
      if not d.floating then toggle_window(tr, d) end
    end },
  }) do items[#items + 1] = it end
  local sources = {}
  for _, node in pairs(State.tree.nodes) do
    if node.extension and node.extension.output_param and node.guid ~= d.guid then
      local source_guid, source_name = node.guid, node.name
      local link = Mod.link(tr, source_guid, d.guid, prm.p)
      local entry = { source_name, function()
        queue("Map " .. source_name .. " to " .. prm.name, function()
          Mod.map(tr, source_guid, d.guid, prm.p,
            link and link.low or 0, link and link.high or 1,
            nil, link and link.mode or "modify")
        end)
      end, checked = link ~= nil }
      sources[#sources + 1] = entry
      if link then
        items[#items + 1] = { "Range from " .. source_name .. "…", function()
          local ok, result = Modal.inputs("Modulation range", 2, "Minimum (0-100 %):,Maximum (0-100 %):",
            string.format("%.1f,%.1f", link.low * 100, link.high * 100))
          if not ok then return end
          local lo, hi = result:match("^%s*([%d%.%-]+)%s*,%s*([%d%.%-]+)%s*$")
          lo, hi = tonumber(lo), tonumber(hi)
          if lo and hi then
            queue("Set modulation range", function()
            Mod.map(tr, source_guid, d.guid, prm.p,
              lo / 100, hi / 100, nil, link.mode or "total")
          end)
          end
        end }
        for _, mode in ipairs({ "total", "modify" }) do
          items[#items + 1] = { source_name .. ": " .. mode, function()
            queue("Set modulation to " .. mode, function()
              Mod.map(tr, source_guid, d.guid, prm.p,
                link.low, link.high, nil, mode)
            end)
          end, checked = (link.mode or "total") == mode }
        end
        items[#items + 1] = { "Unmap " .. source_name, function()
          queue("Unmap modulation", function() Mod.unmap(tr, source_guid, d.guid, prm.p) end)
        end }
      end
    end
  end
  if #sources > 0 then
    items[#items + 1] = "-"
    items[#items + 1] = { "Map from device", nil, sub = sources }
  end
  if R and HAS_RACKS then
    items[#items + 1] = "-"
    if mapping then
      items[#items + 1] = { "Macro control: Total", function()
        queue("Set macro control to Total", function()
          if Op.map(tr, R.guid, mapping.k, d.guid, prm.p, mapping.min, mapping.max, false, "total") then
            mapping.mode = "total"
            save_rack_state(tr, R, st)
          end
          if Drag.focus and Drag.focus.id == "p" .. d.guid .. ":" .. prm.p then Drag.focus = nil end
        end)
      end, checked = mapping.mode ~= "modify" }
      items[#items + 1] = { "Macro control: Modify", function()
        queue("Set macro control to Modify", function()
          if Op.map(tr, R.guid, mapping.k, d.guid, prm.p, mapping.min, mapping.max, false, "modify") then
            mapping.mode = "modify"
            save_rack_state(tr, R, st)
          end
        end)
      end, checked = mapping.mode == "modify" }
      items[#items + 1] = { "Unmap from " .. macro_name(st, mapping.k), function() Op.unmap_macro(tr, R, st, mapping) end }
      items[#items + 1] = { "Macro range…", function()
        local ok, v = Modal.inputs("Macro range", 2, "Min (%):,Max (%):",
          ("%g,%g"):format(mapping.min * 100, mapping.max * 100))
        if not ok then return end
        local a, b = v:match("^%s*([%d%.%-]+)%s*,%s*([%d%.%-]+)")
        a, b = tonumber(a), tonumber(b)
        if not (a and b) then return end
        mapping.min = clamp(a / 100, -1, 1)
        mapping.max = mapping.min + clamp((b - a) / 100, -1, 1)
        save_rack_state(tr, R, st)
        queue("Edit macro range", function()
          Op.map(tr, R.guid, mapping.k, d.guid, prm.p,
          mapping.min, mapping.max, false, mapping.mode)
        end)
      end }
      items[#items + 1] = { "Invert range", function()
        local old_min, old_max = mapping.min, mapping.max
        mapping.min = clamp(old_max, -1, 1)
        mapping.max = mapping.min + clamp(old_min - old_max, -1, 1)
        save_rack_state(tr, R, st)
        queue("Invert macro range", function()
          Op.map(tr, R.guid, mapping.k, d.guid, prm.p,
          mapping.min, mapping.max, false, mapping.mode)
        end)
      end }
    else
      local sub = {}
      for k = 1, st.n do
        sub[#sub + 1] = { macro_name(st, k), function()
          local rg = R.guid
          queue("Map to macro", function()
            Op.ensure_macros(tr, rg)
            local R2 = Op.node(tr, rg)
            if R2 then st.macros = true end
            if Op.map(tr, rg, k, d.guid, prm.p, 0, 1, true, "total") then
              st.maps[#st.maps + 1] = { k = k, guid = d.guid, p = prm.p, min = 0, max = 1 }
              if not st.names[k] then
                local count = 0
                for _, x in ipairs(st.maps) do
                  if x.k == k then count = count + 1 end
                end
                if count == 1 then st.names[k] = prm.name end
              end
              save_rack_state(tr, R2 or R, st)
            end
          end)
        end }
      end
      items[#items + 1] = { "Map to macro", nil, sub = sub }
    end
  end
  popup(items)
end

Menu.sc_source_menu = function(tr, d)
  local items = {}
  local device_guid = d.guid
  for i = 0, r.CountTracks(0) - 1 do
    local track = r.GetTrack(0, i)
    if track ~= tr then
      items[#items + 1] = { SC.track_name(track), function()
        queue("Set sidechain source", function() Op.sc_source(tr, device_guid, track) end)
        prefs.put("sc_open", d, true)
      end }
    end
  end
  if #items == 0 then items[1] = { "No other tracks", nil, disabled = true } end
  if d.sc then
    items[#items + 1] = "-"
    items[#items + 1] = { "No input (remove sidechain)", function()
      queue("Remove sidechain", function() Op.sc_remove(tr, device_guid) end)
    end }
  end
  popup(items)
end

function Menu.sc_tap_menu(tr, ri)
  local cur = floor(r.GetTrackSendInfo_Value(tr, -1, ri, "I_SENDMODE"))
  local function set(m)
    return function()
    r.SetTrackSendInfo_Value(tr, -1, ri, "I_SENDMODE", m)
    r.Undo_OnStateChangeEx2(0, "Sidechain tap point", 1, -1)
  end
  end
  popup({
    { "Pre FX", set(1), checked = cur == 1 },
    { "Post FX", set(3), checked = cur == 3 or cur == 2 },
    { "Post Mixer", set(0), checked = cur == 0 },
  })
end

function Menu.sc_type_menu(tr, d)
  local sc = d.sc
  if not sc then return end
  local cur = floor(r.TrackFX_GetParam(tr, sc.addr, SCP.TYPE) + 0.5)
  local items = {}
  for i, name in ipairs(SC_TYPES) do
    items[i] = { name, function()
      r.TrackFX_SetParam(tr, sc.addr, SCP.TYPE, i - 1)
      r.Undo_OnStateChangeEx2(0, "Sidechain EQ type", 2, -1)
    end, checked = cur == i - 1 }
  end
  popup(items)
end

function Menu.enum_menu(tr, d, param)
  local cur = r.TrackFX_GetParamNormalized(tr, d.addr, param.p)
  local R = enclosing_rack(d)
  local st = R and rack_state(tr, R)
  local mapping = st and st.lookup[d.guid .. ":" .. param.p]
  if mapping and mapping.mode ~= "modify" then return end
  local origin = mapping and { value = cur, min = mapping.min, max = mapping.max }
  local n = param.steps
  if not n or n < 2 then return end
  local labels = {}
  for i = 0, n - 1 do
    local ok, txt = r.TrackFX_FormatParamValueNormalized(tr, d.addr, param.p, i / (n - 1), "")
    -- the plug-in's own text: strip what showmenu would read as its own syntax
    if ok and txt ~= "" then txt = txt:gsub("|", "/"):gsub("^[<>#!]+", "") end
    if ok and txt ~= "" then txt = DeviceAPI.format_value(tr, d, param, i / (n - 1), txt) end
    labels[i] = (ok and txt ~= "") and txt or nil
  end
  if not labels[0] then
    -- the plug-in can't format other values: the choices are numbered, the current one shows its text
    -- (setting each one to read its text would be heard, and written to automation)
    local _, now_txt = r.TrackFX_GetFormattedParamValue(tr, d.addr, param.p, "")
    for i = 0, n - 1 do
      labels[i] = (abs(cur - i / (n - 1)) < 0.5 / (n - 1) and now_txt ~= "") and now_txt or tostring(i + 1)
    end
  end
  local items = {}
  for i = 0, n - 1 do
    local v = i / (n - 1)
    items[#items + 1] = { labels[i], function()
      if mapping then
        if not Op.macro_target_edit(tr, R, mapping, d, v, origin) then return end
        save_rack_state(tr, R, st)
      else
        r.TrackFX_SetParamNormalized(tr, d.addr, param.p, v)
      end
      r.Undo_OnStateChangeEx2(0, "Set " .. param.name, 2, -1)
    end, checked = abs(cur - v) < 0.5 / (n - 1) }
  end
  popup(items)
end

local QA = {}

-- plug-in names from REAPER's plug-in caches
function QA.load()
  QA.vst, QA.clap = {}, {}
  local res = r.GetResourcePath()
  for _, fn in ipairs({ "reaper-vstplugins64.ini", "reaper-vstplugins.ini", "reaper-vstplugins_arm64.ini" }) do
    local file = io.open(res .. "/" .. fn, "r")
    if file then
      for line in file:lines() do
        line = line:gsub("\r$", "")
        local k, v = line:match("^([^=%[]+)=(.*)$")
        -- value: "<time>,<id>,<name>" (the name itself may contain commas)
        local name = v and v:match("^[^,]*,[^,]*,(.*)$")
        if k and name and name ~= "" and not name:find("<SHELL>", 1, true) then
          QA.vst[k:lower()] = { (name:gsub("!!!.*$", "")), name:find("!!!VSTi", 1, true) ~= nil }
        end
      end
      file:close()
    end
  end
  for _, fn in ipairs({ "reaper-clap-linux-x86_64.ini", "reaper-clap-linux-aarch64.ini", "reaper-clap-win64.ini",
      "reaper-clap-macos-x86_64.ini", "reaper-clap-macos-arm64.ini" }) do
    local file = io.open(res .. "/" .. fn, "r")
    if file then
      for line in file:lines() do
        line = line:gsub("\r$", "")
        local id, flag, name = line:match("^([^=%[_][^=]*)=(%d+)|(.*)$")
        if id then QA.clap[id] = { name, flag ~= "0" } end
      end
      file:close()
    end
  end
end

-- label and TrackFX_AddByName string for an entry of the FX browser lists
-- (type 2 = JS, 3 = VST/VST3 file, 7 = CLAP id)
function QA.entry(typ, path)
  if typ == 2 then
    local base = path:match("([^/\\]+)$") or path
    return clean_name("JS: " .. base:gsub("%.jsfx$", "")), "JS:" .. path
  elseif typ == 7 then
    local c = QA.clap[path]
    if c then return clean_name("CLAP: " .. c[1]), (c[2] and "CLAPi:" or "CLAP:") .. c[1] end
  else
    path = path:gsub("<.*$", "")
    local base = path:match("([^/\\]+)$") or path
    local key = base:gsub("[^%w%.]", "_"):lower()
    local e = QA.vst[key] or QA.vst[(key:gsub("%.dll$", ".so"))] or QA.vst[(key:gsub("%.so$", ".dll"))]
    if e then
      local kind = base:lower():match("%.vst3$") and "VST3" or "VST"
      return clean_name("X: " .. e[1]), kind .. (e[2] and "i" or "") .. ":" .. e[1]
    end
  end
end

function QA.sections(path)
  local sections, cur = {}, nil
  local file = io.open(path, "r")
  if not file then return sections end
  for line in file:lines() do
    line = line:gsub("\r$", "")
    local sec = line:match("^%[(.+)%]%s*$")
    if sec then
      cur = {}
      sections[sec] = cur
    elseif cur then
      local k, v = line:match("^([^=]+)=(.*)$")
      if k then cur[k] = v end
    end
  end
  file:close()
  return sections
end

function QA.add(tr, addname, owner_guid)
  select_track(tr)
  newfx.add_t = r.time_precise()
  newfx.add_vis = r.TrackFX_GetChainVisible(tr)
  newfx.pending = owner_guid
  local at = (not owner_guid and Op.inst_first() and Op.is_inst(addname)) and (-1000 - Op.chain_head(tr)) or -1
  if r.TrackFX_AddByName(tr, addname, false, at) < 0 then
    r.MB("Could not add:\n" .. addname, TITLE, 0)
  end
end

-- right-click on "+ Add FX": favorites and the other FX browser folders, recently used, FX chains
function Menu.quick_add(tr, owner_guid)
  QA.load()
  local res = r.GetResourcePath()
  local function list_items(sec, prefix_name, prefix_type, count_key)
    local out, seen = {}, {}
    local n = tonumber(sec and sec[count_key] or "") or 0
    for i = 0, n - 1 do
      local path, typ = sec[prefix_name .. i], tonumber(sec[prefix_type .. i] or "")
      if path and typ then
        local label, addname = QA.entry(typ, path)
        if label and not seen[addname] then
          seen[addname] = true
          out[#out + 1] = { label, function() QA.add(tr, addname, owner_guid) end }
        end
      end
    end
    return out
  end
  local items = {}
  local recent = list_items(QA.sections(res .. "/reaper-recentfx.ini").Recent, "Name", "Type", "Nb")
  local folders = QA.sections(res .. "/reaper-fxfolders.ini")
  local fl = folders.Folders or {}
  local subs = {}
  for i = 0, (tonumber(fl.NbFolders or "") or 0) - 1 do
    local name, id = fl["Name" .. i], fl["Id" .. i]
    if name and id then
      local sub = list_items(folders["Folder" .. id], "Item", "Type", "Nb")
      if #sub > 0 then
        local entry = { name, nil, sub = sub }
        if name:lower():find("favorite") then
          table.insert(subs, 1, entry)
        else
          subs[#subs + 1] = entry
        end
      end
    end
  end
  for _, e in ipairs(subs) do items[#items + 1] = e end
  if #recent > 0 then items[#items + 1] = { "Recently used", nil, sub = recent } end
  local racks, chains = Preset.list()
  local fxc = {}
  for _, fn in ipairs(racks) do fxc[#fxc + 1] = { Preset.label(fn) .. "  (rack)", Preset.inserter(tr, fn, true) } end
  for _, fn in ipairs(chains) do fxc[#fxc + 1] = { Preset.label(fn), Preset.inserter(tr, fn) } end
  if #fxc > 0 and not owner_guid then items[#items + 1] = { "FX chains", nil, sub = fxc } end
  -- the rack's own devices (LFO, Envelope Follower, ...) and a new rack, into this chain
  local tools = {}
  for _, device in ipairs(DeviceAPI.list()) do
    local fx_name = device.fx_name
    tools[#tools + 1] = { device.name .. " — " .. (device.category or "Device"), function() QA.add(tr, fx_name, owner_guid) end }
  end
  if #tools > 0 then items[#items + 1] = { "Device tools", nil, sub = tools } end
  if HAS_RACKS then
    items[#items + 1] = { "Add FX Rack", function()
      queue("Add rack", function() Op.new_rack(tr, owner_guid) end)
    end }
  end
  if #items > 0 then items[#items + 1] = "-" end
  items[#items + 1] = { "MXS Browser (samples & plug-ins)…", function()
    select_track(tr)
    newfx.add_t, newfx.add_vis, newfx.pending = r.time_precise(), r.TrackFX_GetChainVisible(tr), owner_guid
    Op.open_browser()
  end }
  items[#items + 1] = { "REAPER FX browser…", function()
    local was, wb = cfg.add_custom_on, cfg.add_browser
    cfg.add_custom_on, cfg.add_browser = false, false
    add_fx(tr, owner_guid)
    cfg.add_custom_on, cfg.add_browser = was, wb
  end }
  if cfg.add_custom_on and not cfg.add_browser then
    items[#items + 1] = { custom_action_name() .. "…", function() add_fx(tr, owner_guid) end }
  end
  popup(items)
end

-- the "Insert rack preset" submenu
function Menu.preset_sub(tr)
  local racks, chains = Preset.list()
  local items = {}
  for _, fn in ipairs(racks) do items[#items + 1] = { Preset.label(fn), Preset.inserter(tr, fn, true) } end
  if #racks == 0 then items[1] = { "No rack presets yet (use the save button on a rack)", nil, disabled = true } end
  if #chains > 0 then
    local sub = {}
    for _, fn in ipairs(chains) do sub[#sub + 1] = { Preset.label(fn), Preset.inserter(tr, fn) } end
    items[#items + 1] = "-"
    items[#items + 1] = { "Other FX chains", nil, sub = sub }
  end
  return items
end

function Op.new_rack(tr, parent_guid)
  -- (at the end of the track's chain, or of a rack chain: parent_guid)
  traverse(tr)
  local parent = parent_guid and State.tree.nodes[parent_guid]
  local pos = parent and #(parent.children or {}) or r.TrackFX_GetCount(tr)
  local R = Op.add(tr, "Container", parent and parent_guid or nil, pos, true)
  if not R then Op.stop("Could not create a container (REAPER 7 is required).") end
  Op.set(tr, R, "renamed_name", "FX Rack")
  Op.add(tr, JS_MACRO, R, 0, true)
  local chain = Op.new_chain(tr, R, 1, "Chain")
  Op.fix_parallel(tr, R)
  Op.expose_macros(tr, R)
  if chain then Op.link_selector(tr, R, chain) end
  select_only(R)
  State.reveal = R
  return R
end

local function insert_named(tr, name, desc)
  queue(desc, function()
    local g = Op.add(tr, name, nil, (Op.inst_first() and Op.is_inst(name)) and Op.chain_head(tr) or r.TrackFX_GetCount(tr))
    if g then
      select_only(g)
      State.reveal = g
    end
  end)
end

function Menu.extension_items(tr)
  local items, by = {}, {}
  local order = { "Modulation", "Rhythm", "MIDI", "Utility" }
  for _, device in ipairs(DeviceAPI.list()) do
    local group = device.category or "Other"
    if not by[group] then
      by[group] = {}
      local known = false
      for _, o in ipairs(order) do
        if o == group then known = true end
      end
      if not known then order[#order + 1] = group end
    end
    by[group][#by[group] + 1] = device
  end
  -- (under a heading each, by name)
  for _, category in ipairs(order) do
    if by[category] then
      table.sort(by[category], function(a, b) return a.name:lower() < b.name:lower() end)
      if #items > 0 then items[#items + 1] = "-" end
      items[#items + 1] = { category, nil, disabled = true }
      for _, device in ipairs(by[category]) do
        local name, fx_name = device.name, device.fx_name
        items[#items + 1] = { name, function() insert_named(tr, fx_name, "Insert " .. name) end, disabled = not tr }
      end
    end
  end
  if #items == 0 then items[1] = { "No device scripts found", nil, disabled = true } end
  return items
end

-- right-click on empty space: adding plug-ins; the Rack's own devices; racks; REAPER's chain
function Menu.bg(tr)
  popup({
    { "Add FX…", function() add_fx(tr) end, disabled = not tr },
    { "MXS Browser (samples && plug-ins)…", function() Op.open_browser() end },
    "-",
    { "Band EQ", function()
        queue("Insert Band EQ", function()
          local g = Op.add(tr, "ReaEQ (Cockos)", nil, r.TrackFX_GetCount(tr), true)
          if g then
            g = Sampler.EQ.setup(tr, g) or g
            select_only(g)
            State.reveal = g
          end
        end)
      end, disabled = not tr },
    { "M/S EQ (each band: stereo, left, right, mid or side)", function()
        queue("Insert M/S EQ", function()
          local g = Op.add(tr, Sampler.EQ.FX, nil, r.TrackFX_GetCount(tr), true)
          if g then
            g = Sampler.EQ.setup(tr, g) or g
            select_only(g)
            State.reveal = g
          end
        end)
      end, disabled = not tr },
    { "Compressor", function() insert_named(tr, "JS:FX Device Rack/fxdr_comp", "Insert Compressor") end, disabled = not tr },
    { "Reverb", function() insert_named(tr, "JS:FX Device Rack/fxdr_reverb", "Insert Reverb") end, disabled = not tr },
    { "Gain (phase invert, meter)", function() insert_named(tr, JS_GAIN, "Insert Gain (FXDR)") end, disabled = not tr },
    { "Sampler (RS5K)", function() insert_named(tr, "ReaSamplOmatic5000 (Cockos)", "Insert RS5K") end, disabled = not tr },
    { "Device tools", nil, sub = Menu.extension_items(tr), disabled = not tr },
    "-",
    { "FX Rack", function() queue("Add rack", function() Op.new_rack(tr) end) end,
      disabled = not tr or not HAS_RACKS },
    { "Drum Rack (RS5K manager)", function() Sampler.add_drum_rack(tr) end, disabled = not tr },
    { "Rack preset", nil, sub = Menu.preset_sub(tr), disabled = not tr },
    { "Group selected devices into rack\tCtrl+G", function() group_selected(tr) end,
      disabled = not tr or not next(State.sel) or not HAS_RACKS },
    "-",
    { "Show REAPER FX chain", function() r.TrackFX_Show(tr, 0, 1) end, disabled = not tr },
  })
end

function Menu.main_menu(tr)
  local docked = gfx.dock(-1) & 1 == 1
  local items = {
    { "Dock window", function()
        if docked then gfx.dock(0) else gfx.dock(1 | (gfx.dock(-1) & 0xF00)) end
      end, checked = docked },
    { "Dock in docker", nil, sub = (function()
        local t, cur = {}, gfx.dock(-1)
        for i = 1, 16 do
          t[i] = { "Docker " .. i, function() gfx.dock(1 | ((i - 1) << 8)) end,
                   checked = cur & 1 == 1 and ((cur >> 8) & 0xF) == i - 1 }
        end
        return t
      end)() },
    { "Fixed rack height: the docker / window always has the device height (separate from the MIDI editor etc.)", function()
        cfg.dock_fit = not cfg.dock_fit
        save_cfg("dock_fit")
      end, checked = cfg.dock_fit and Dock.available(), disabled = not Dock.available() },
    { "Maximum device height…", function()
        local ok, v = Modal.inputs(TITLE, 1, "Max device height in pixels (100-2000):", tostring(cfg.max_height))
        v = tonumber(ok and v)
        if v then
          cfg.max_height = clamp(floor(v), 100, 2000)
          save_cfg("max_height")
        end
      end },
    { "Lock to current track", function()
        if lock.guid then
          lock.guid, lock.tr = nil, nil
        elseif tr then lock.guid, lock.tr = r.GetTrackGUID(tr), tr end
      end, checked = lock.guid ~= nil, disabled = not tr and not lock.guid },
    "-",
    { "Reload device scripts", function()
        DeviceAPI.load(SCRIPT_DIR, r)
        DeviceAPI.install(r)
        for _, err in ipairs(DeviceAPI.errors) do r.ShowConsoleMsg("MXS Chain device: " .. err .. "\n") end
        rebuild_all_params()
        Drag.TC = {}
      end },
    { "Add FX opens the REAPER FX browser", function()
        cfg.add_custom_on, cfg.add_browser = false, false
        save_cfg("add_custom_on")
        save_cfg("add_browser")
      end, checked = not cfg.add_custom_on and not cfg.add_browser },
    { "Add FX opens the MXS Browser (samples & plug-ins)", function()
        cfg.add_browser = true
        save_cfg("add_browser")
      end, checked = cfg.add_browser },
    { "Add FX runs action: " .. custom_action_name() .. "…", function()
        local ok, v = Modal.inputs("Add FX action", 1,
          "Command ID (e.g. _RS… or 40271):,extrawidth=260", cfg.add_custom)
        if not ok then return end
        v = v:match("^%s*(.-)%s*$")
        if v == "" then return end
        cfg.add_custom, cfg.add_custom_on, cfg.add_browser = v, true, false
        save_cfg("add_custom")
        save_cfg("add_custom_on")
        save_cfg("add_browser")
        if custom_action_id() == 0 then r.MB("Warning: no action found for\n" .. v, TITLE, 0) end
      end, checked = cfg.add_custom_on and not cfg.add_browser },
    { "UI font", nil, sub = (function()
        local items, cur = {}, r.GetExtState(EXT, "font")
        for _, font in ipairs({
          "", "Inter", "Source Sans 3", "Tahoma", "Verdana", "Segoe UI", "Helvetica",
          "Noto Sans", "Cantarell", "Ubuntu", "Liberation Sans", "DejaVu Sans", "Arial",
        }) do
          items[#items + 1] = { font == "" and ("Automatic (" .. FONT .. ")") or font, function()
            r.SetExtState(EXT, "font", font, true)
            r.MB("The font changes the next time the rack (and the browser) start.", TITLE, 0)
          end, checked = cur == font }
        end
        return items
      end)() },
    { "Shift+click switches a device off (instead of extending the selection)", toggle_cfg("shift_bypass"),
      checked = cfg.shift_bypass },
    { "Insert instruments (VSTi, VST3i, CLAPi, RS5K) at the start of the chain", function()
        r.SetExtState(EXT, "inst_first", Op.inst_first() and "0" or "1", true)
      end, checked = Op.inst_first() },
    { "After adding a plug-in", nil, sub = {
        { "Open its plug-in window", function()
          cfg.float_mode = "all"
          save_cfg("float_mode")
        end,
          checked = Op.float_mode() == "all" },
        { "Open its plug-in window, except JS plug-ins", function()
          cfg.float_mode = "nojs"
          save_cfg("float_mode")
        end,
          checked = Op.float_mode() == "nojs" },
        { "Don't open a window", function()
          cfg.float_mode = "none"
          save_cfg("float_mode")
        end,
          checked = Op.float_mode() == "none" },
        "-",
        { "Plug-ins that never open their window (" .. #U.rack_list("no_window") .. ")", nil,
          sub = U.nowin_menu("(also: right-click a device > Don't open this plug-in's window)") },
      } },
    "-",
    { "Center a plug-in window the first time it opens", U.anchor_windows_toggle,
      checked = U.anchor_windows() and HAS_JS, disabled = not HAS_JS },
    { "Only one plug-in window at a time", toggle_cfg("single_window"), checked = cfg.single_window },
    { "Hide mouse cursor while turning knobs", toggle_cfg("hide_cursor"),
      checked = cfg.hide_cursor and r.APIExists("JS_Mouse_SetCursor")
        and r.APIExists("JS_Mouse_LoadCursorFromFile"),
      disabled = not (r.APIExists("JS_Mouse_SetCursor") and r.APIExists("JS_Mouse_LoadCursorFromFile")) },
    { "Hide VST3 \"MIDI CC\" parameters", function()
        cfg.hide_midi = not cfg.hide_midi
        save_cfg("hide_midi")
        rebuild_all_params()
      end, checked = cfg.hide_midi },
    { "yabridge fix (open plug-ins invisibly while adjusting them)", toggle_cfg("yabridge_fix"),
      checked = cfg.yabridge_fix and HAS_JS, disabled = not HAS_JS },
    { "Skin", nil, sub = (function()
        local items = {}
        for _, k in ipairs(SK.LIST) do
          items[#items + 1] = { k[2], function()
            cfg.skin = k[1]
            save_cfg("skin")
            update_metrics()
            load_theme()
            Drag.redraw = true
          end, checked = SK.name == k[1] }
        end
        return items
      end)() },
    { "Knob ring", nil, disabled = SK.on() and not SK.derived(), sub = {
        { "Dark", function()
          cfg.knob_ring = "dark"
          save_cfg("knob_ring")
          load_theme()
        end, checked = cfg.knob_ring == "dark" },
        { "Theme", function()
          cfg.knob_ring = "theme"
          save_cfg("knob_ring")
          load_theme()
        end, checked = cfg.knob_ring == "theme" },
        { "Bright", function()
          cfg.knob_ring = "bright"
          save_cfg("knob_ring")
          load_theme()
        end, checked = cfg.knob_ring == "bright" },
      } },
    { "Wrap devices into rows when there's room", toggle_cfg("multirow"), checked = cfg.multirow },
    { "Show RS5k manager drum racks as a Drum Rack", toggle_cfg("drum_view"), checked = cfg.drum_view },
    { "Drum Rack: show pad devices and the drum track's devices together", toggle_cfg("drum_unify"),
      checked = cfg.drum_unify, disabled = not cfg.drum_view },
    { "Send bar (quick sends in the top bar)", toggle_cfg("sends_bar"), checked = cfg.sends_bar },
    { "Level meters between devices (gain inspection)", toggle_cfg("gain_meters"), checked = cfg.gain_meters },
    { "Level meters inside rack", toggle_cfg("gain_meters_rack"), checked = cfg.gain_meters_rack },
    { "Maximum plug-in width" .. (cfg.max_dev_w > 0 and ("  (" .. cfg.max_dev_w .. " px)") or "  (no limit)"), nil,
      sub = Op.width_items(cfg.max_dev_w, function(v)
        cfg.max_dev_w = v or 0
        save_cfg("max_dev_w")
      end) },
    { "Text color", nil, disabled = SK.on(), sub = {
        { "Black", function()
          cfg.text_mode = "black"
          save_cfg("text_mode")
          load_theme()
        end, checked = cfg.text_mode == "black" },
        { "White", function()
          cfg.text_mode = "white"
          save_cfg("text_mode")
          load_theme()
        end, checked = cfg.text_mode == "white" },
        { "Gray (theme)", function()
          cfg.text_mode = "gray"
          save_cfg("text_mode")
          load_theme()
        end, checked = cfg.text_mode == "gray" },
      } },
    { "Low-contrast text", nil, sub = (function()
        local items = {}
        for _, option in ipairs({ { "keep", "Keep" }, { "bright", "Bright" }, { "invert", "Invert" } }) do
          items[#items + 1] = { option[2], function()
            cfg.low_contrast = option[1]
            save_cfg("low_contrast")
            load_theme()
          end,
            checked = cfg.low_contrast == option[1] }
        end
        return items
      end)() },
    { "UI scale", nil, sub = (function()
        local items = {}
        for _, v in ipairs({ 120, 115, 110, 100, 95, 90, 85, 80, 75, 70, 60, 50 }) do
          items[#items + 1] = { v .. " %", function()
            cfg.scale = v
            save_cfg("scale")
          end, checked = cfg.scale == v }
        end
        return items
      end)() },
    { "Knob columns per device…", function()
        local ok, v = Modal.inputs(TITLE, 1, "Max knob columns (1-32):", tostring(cfg.max_cols))
        v = tonumber(ok and v)
        if v then
          cfg.max_cols = clamp(floor(v), 1, 32)
          save_cfg("max_cols")
        end
      end },
    { "Short plug-ins (knobs only: half the width)", toggle_cfg("short_plugins"), checked = cfg.short_plugins },
    { "Open plug-ins with sidechain expanded", toggle_cfg("sc_expand"), checked = cfg.sc_expand },
    { "Open .rfxchain as rack", toggle_cfg("chain_rack"), checked = cfg.chain_rack },
    { "Drum Rack", nil, sub = {
        { "Hide new RS5k tracks", toggle_cfg("drum_hide_new"), checked = cfg.drum_hide_new },
        { "Track as MIDI bus", function()
            cfg.drum_track_bus = not cfg.drum_track_bus
            save_cfg("drum_track_bus")
            -- (Drum is made later in the file than this menu: through Sampler.drum)
            local Dr = Sampler.drum
            local info = tr and Dr.scan(tr)
            if info then Dr.set_track_bus(info, cfg.drum_track_bus) end
          end, checked = cfg.drum_track_bus },
      } },
  }
  if not HAS_JS then
    items[#items + 1] = "-"
    items[#items + 1] = { "Install js_ReaScriptAPI (ReaPack) for window placement and cursor hiding",
      nil, disabled = true }
  end
  if not HAS_RACKS then
    items[#items + 1] = { "Racks need REAPER 7 or newer", nil, disabled = true }
  end
  popup(items)
end

ctx.Sends, ctx.group_selected = Sends, group_selected
