-- @license MIT
-- The menus of MXS Chain.

local ctx = ...
local r, U, TITLE, clamp, M, Drag = ctx.r, ctx.U, ctx.TITLE, ctx.clamp, ctx.M, ctx.Drag
local track_by_guid, cache, Ghost, Op = ctx.track_by_guid, ctx.cache, ctx.State.Ghost, ctx.Op
local floor, min, abs = math.floor, math.min, math.abs

local Menu = {}

-- items: { label, fn, checked=, disabled=, sub = {items} } or "-"
Menu.Midi = { bindings = {}, loaded = {}, widgets = {}, targets = {}, legacy = {},
  pending_restores = {}, menu_control = nil }
local function popup(items)
  -- A right-click on a knob or value bar adds its MIDI-listen submenu to that control's menu.
  local control = Menu.Midi.menu_control
  Menu.Midi.menu_control = nil
  if control then
    items[#items + 1] = "-"
    items[#items + 1] = { "Listen to MIDI", nil, sub = Menu.Midi.menu_items(control) }
  end
  local menu_str, fns = U.menu_string(items)
  -- A popup is dismissed again at once by anything that leaves it without the
  -- pointer or the keyboard: a captured pointer (hidden, and parked at the
  -- anchor of a drag somewhere else on screen), a held grab-hand cursor, or
  -- another window owning the focus. End all three, so every menu opens under
  -- the same conditions as a right-click on the background does.
  if Drag.cur then Drag.finish(Drag.cur) end
  Drag.grab(false)
  local hwnd = Drag.window()
  if hwnd and r.APIExists("JS_Window_SetFocus")
    and not (r.APIExists("JS_Window_GetFocus") and r.JS_Window_GetFocus() == hwnd) then
    r.JS_Window_SetFocus(hwnd)
  end
  -- at the pointer, not at the last position gfx reported: the two differ after
  -- a captured drag, and a menu that opens away from the pointer reads the
  -- click that follows as a click outside itself.
  gfx.x, gfx.y = M.x, M.y
  local sx, sy = r.GetMousePosition()
  if sx then
    local cx, cy = gfx.screentoclient(sx, sy)
    if cx and cy and cx >= 0 and cy >= 0 and cx < gfx.w and cy < gfx.h then gfx.x, gfx.y = cx, cy end
  end
  -- a dropdown's menu opens from the dropdown (U.menu_place)
  if Drag.menu_at then U.menu_place(menu_str, Drag.menu_at) end
  Drag.menu_at = nil
  Drag.menu_shown_at = { gfx.x, gfx.y }   -- (for the tests)
  local choice = gfx.showmenu(menu_str)
  if choice > 0 and fns[choice] then fns[choice]() end
  -- Menus block drawing; discard the pre-menu hover.
  Drag.midi_cursor = false
  if not Drag.cur then gfx.setcursor(32512) end
  Drag.live = true
end

-- A pass-through JSFX tap reads a track's MIDI stream, including MIDI item playback on unarmed tracks.
Menu.Midi.ext = "FXDR_MIDI"
Menu.Midi.base = 100000
Menu.Midi.note_all = 128
Menu.Midi.queue_size = 32
Menu.Midi.slot_stride = 162

function Menu.Midi.slot_base(slot)
  return Menu.Midi.base + slot * Menu.Midi.slot_stride
end

function Menu.Midi.control_id(track, id)
  return "t" .. r.GetTrackGUID(track) .. ":" .. id
end

function Menu.Midi.legacy_value(id)
  local _, old_id = id:match("^t({[^}]+}):(.+)$")
  if not old_id then return "" end
  local _, value = r.GetProjExtState(0, Menu.Midi.ext, old_id)
  if value == "" then return "" end
  -- Old keys identify neither the destination track nor the project they were
  -- created in. Never activate one implicitly, even if only one FX matches.
  Menu.Midi.legacy[id] = old_id
  return ""
end

function Menu.Midi.widget_for(id)
  if Menu.Midi.widgets[id] then return Menu.Midi.widgets[id] end
  local track_guid, fx_guid, param = id:match("^[tT]({[^}]+}):[pP]({[^}]+}):(%d+)$")
  if not param then return nil end
  local target = Menu.Midi.targets[id]
  if not target or target.project ~= Menu.Midi.project
    or not r.ValidatePtr2(target.project, target.tr, "MediaTrack*") then
    local track = track_by_guid(track_guid, Menu.Midi.project)
    if not track then
      Menu.Midi.targets[id] = nil
      return nil
    end
    target = { project = Menu.Midi.project, tr = track, guid = fx_guid,
      p = tonumber(param), kind = "fx" }
    Menu.Midi.targets[id] = target
  end
  if not target.addr or r.TrackFX_GetFXGUID(target.tr, target.addr) ~= fx_guid then
    target.addr = Ghost.find_fx(target.tr, fx_guid)
    if not target.addr then return nil end
    local _, name = r.TrackFX_GetFXName(target.tr, target.addr, "")
    target.typ = name:match("^JS:") and "JS" or "VST"
  end
  if target.p >= r.TrackFX_GetNumParams(target.tr, target.addr) then return nil end
  return { value = r.TrackFX_GetParamNormalized(target.tr, target.addr, target.p), set = function(value)
    local preparing = Ghost.touch(target.tr, target)
    if not r.TrackFX_SetParamNormalized(target.tr, target.addr, target.p, value) then return false end
    if preparing then return min(preparing.born + 5, (preparing.ready_at or r.time_precise()) + 0.75) end
  end }
end

function Menu.Midi.mode(binding)
  if binding.mode then return binding.mode end
  if binding.kind == 2 then return 3 end
  return 1 -- Existing note mappings controlled pitch; keep that behavior.
end

function Menu.Midi.defaults(binding)
  binding.mode = Menu.Midi.mode(binding)
  -- Older note listeners could retain a learned channel even though this menu
  -- offered no channel selector. Read every channel on the selected source track.
  if binding.mode == 1 or binding.mode == 2 then binding.channel = 0 end
  binding.channel = floor(clamp(binding.channel or 0, 0, 16))
  binding.note_filter = binding.note_filter or Menu.Midi.note_all
  binding.in_min = binding.in_min == nil and 0 or binding.in_min
  binding.in_max = binding.in_max == nil and 127 or binding.in_max
  binding.out_min = binding.out_min == nil and 0 or binding.out_min
  binding.out_max = binding.out_max == nil and 1 or binding.out_max
  binding.curve = binding.curve or 1
  binding.curve_amount = binding.curve_amount == nil and (binding.curve == 1 and 0 or 1) or binding.curve_amount
  binding.mode = floor(clamp(binding.mode, 1, 3))
  binding.note_filter = (binding.note_filter == Menu.Midi.note_all
    or (binding.note_filter >= 48 and binding.note_filter <= 71)) and binding.note_filter or Menu.Midi.note_all
  binding.in_min, binding.in_max = clamp(binding.in_min, 0, 127), clamp(binding.in_max, 0, 127)
  if binding.in_min == binding.in_max then binding.in_min, binding.in_max = 0, 127 end
  binding.out_min, binding.out_max = clamp(binding.out_min, 0, 1), clamp(binding.out_max, 0, 1)
  binding.curve = floor(clamp(binding.curve, 1, 4))
  binding.curve_amount = clamp(binding.curve_amount, 0, 1)
  binding.bipolar = binding.bipolar == true
  if binding.anchor ~= nil then binding.anchor = clamp(binding.anchor, 0, 1) end
  if binding.bi_span ~= nil then binding.bi_span = clamp(binding.bi_span, -1, 1) end
  binding.uni_span = clamp(binding.uni_span or (binding.out_max - binding.out_min), -1, 1)
end

function Menu.Midi.serialize(binding)
  Menu.Midi.defaults(binding)
  return ("%s|%d|%d|%d|%d|%d|%d|%.6f|%.6f|%.6f|%.6f|%d|%.6f|%s|%d|%s|%.6f"):format(
    binding.track, binding.slot, binding.kind or 0, binding.number or 0, binding.channel or 0,
    binding.mode, binding.note_filter, binding.in_min, binding.in_max,
    binding.out_min, binding.out_max, binding.curve, binding.curve_amount,
    binding.anchor and ("%.6f"):format(binding.anchor) or "", binding.bipolar and 1 or 0,
    binding.bi_span and ("%.6f"):format(binding.bi_span) or "", binding.uni_span)
end

function Menu.Midi.parse(value)
  local fields = {}
  for part in (value .. "|"):gmatch("(.-)|") do fields[#fields + 1] = part end
  local guid, slot = fields[1], tonumber(fields[2])
  if not guid or not guid:match("^{[^}]+}$") or not slot then return nil end
  local binding = { track = guid, slot = slot, kind = tonumber(fields[3]) or 0,
    number = tonumber(fields[4]) or 0, channel = tonumber(fields[5]) or 0 }
  if #fields >= 12 then
    binding.mode, binding.note_filter = tonumber(fields[6]), tonumber(fields[7])
    binding.in_min, binding.in_max = tonumber(fields[8]), tonumber(fields[9])
    binding.out_min, binding.out_max = tonumber(fields[10]), tonumber(fields[11])
    binding.curve = tonumber(fields[12])
    binding.curve_amount = tonumber(fields[13])
    binding.anchor = tonumber(fields[14])
    binding.bipolar = tonumber(fields[15]) == 1
    binding.bi_span = tonumber(fields[16])
    binding.uni_span = tonumber(fields[17])
  end
  Menu.Midi.defaults(binding)
  return binding
end

function Menu.Midi.changed(id, binding)
  Menu.Midi.save(id, binding, true)
  local widget = Menu.Midi.widgets[id]
  if not widget then return end
  if binding.mode ~= 3 then
    binding.held = binding.held or {}
    Menu.Midi.refresh_notes(binding, widget)
  elseif binding.held then
    binding.held, binding.last_raw = nil, nil
    Menu.Midi.send(binding, widget, binding.anchor)
  elseif binding.last_raw ~= nil then
    Menu.Midi.send(binding, widget, Menu.Midi.curve_value(binding, binding.last_raw))
  end
end

-- MIDI changes the output; anchor remains the manually set base.
function Menu.Midi.output_bounds(binding)
  local center = binding.anchor or binding.out_min
  if binding.bipolar then
    local span = binding.bi_span or (binding.out_max - binding.out_min)
    return center - span / 2, center + span / 2
  end
  return center, center + (binding.uni_span or (binding.out_max - binding.out_min))
end

function Menu.Midi.toggle_direction(id, binding, value)
  if not binding.bipolar then
    if binding.anchor == nil then binding.anchor = clamp(value or (binding.out_min + binding.out_max) / 2, 0, 1) end
    if binding.bi_span == nil then binding.bi_span = binding.uni_span end
  end
  binding.bipolar = not binding.bipolar
  Menu.Midi.changed(id, binding)
end

function Menu.Midi.edit_mapping(id)
  local binding = Menu.Midi.get(id)
  if not binding then return end
  Menu.Midi.defaults(binding)
  local bipolar = binding.bipolar
  local output_a = binding.anchor or binding.out_min
  local output_b = bipolar and (binding.bi_span or binding.uni_span) or clamp(output_a + binding.uni_span, 0, 1)
  local labels = bipolar and "Base %:,Signed span %:" or "Output start (base) %:,Output end %:"
  local ok, values = Modal.inputs("MIDI mapping", 6,
    "In min (0-127):,In max (0-127):," .. labels .. ",Curve (1 Lin/2 In/3 Out/4 S):,Curve amount %:",
    ("%g,%g,%.2f,%.2f,%d,%.2f"):format(binding.in_min, binding.in_max,
      output_a * 100, output_b * 100, binding.curve, binding.curve_amount * 100))
  if not ok then return end
  local fields = {}
  for value in (values .. ","):gmatch("(.-),") do fields[#fields + 1] = value end
  if #fields ~= 6 then
    r.MB("Enter all six mapping values.", TITLE, 0)
    return
  end
  local in_min, in_max, out_a, out_b, curve, amount = table.unpack(fields)
  in_min, in_max, out_a, out_b, curve, amount = tonumber(in_min), tonumber(in_max),
    tonumber(out_a), tonumber(out_b), tonumber(curve), tonumber(amount)
  if not in_min or not in_max or not out_a or not out_b or not curve or not amount
    or in_min < 0 or in_min > 127 or in_max < 0 or in_max > 127 or in_min == in_max
    or out_a < 0 or out_a > 100 or out_b < (bipolar and -100 or 0) or out_b > 100
    or curve ~= floor(curve) or curve < 1 or curve > 4 or amount < 0 or amount > 100 then
    r.MB(bipolar and "Use inputs from 0 to 127, center from 0 to 100, signed span from -100 to 100, curve 1 to 4, and curve amount from 0 to 100."
      or "Use inputs from 0 to 127, output values from 0 to 100, curve 1 to 4, and curve amount from 0 to 100.", TITLE, 0)
    return
  end
  binding.in_min, binding.in_max = in_min, in_max
  binding.anchor = out_a / 100
  if bipolar then
    binding.bi_span = out_b / 100
  else
    binding.out_min, binding.out_max = out_a / 100, out_b / 100
    binding.uni_span = (out_b - out_a) / 100
  end
  if curve ~= binding.curve and amount / 100 == binding.curve_amount then
    amount = curve == 1 and 0 or 100
  end
  binding.curve, binding.curve_amount = curve, amount / 100
  Menu.Midi.changed(id, binding)
end

function Menu.Midi.curve_value(binding, value)
  local x = clamp((value - binding.in_min) / (binding.in_max - binding.in_min), 0, 1)
  local shaped = x
  if binding.curve == 2 then
    shaped = x * x
  elseif binding.curve == 3 then
    shaped = 1 - (1 - x) * (1 - x)
  elseif binding.curve == 4 then shaped = x * x * (3 - 2 * x) end
  x = x + binding.curve_amount * (shaped - x)
  local lo, hi = Menu.Midi.output_bounds(binding)
  return clamp(lo + x * (hi - lo), 0, 1)
end

function Menu.Midi.is_tap(track, index)
  local _, name = r.TrackFX_GetFXName(track, index, "")
  name = (name or ""):lower()
  return name:find("fxdr midi tap", 1, true) or name:find("fxdr_midi_tap", 1, true)
end

function Menu.Midi.is_current_tap(track, index)
  local _, name = r.TrackFX_GetFXName(track, index, "")
  name = (name or ""):lower()
  return name:find("fxdr midi tap v2", 1, true)
    or name:find("fxdr_midi_tap_v2", 1, true)
end

function Menu.Midi.tap_slot(track, index)
  if not Menu.Midi.is_tap(track, index) then return nil end
  local slot = floor(r.TrackFX_GetParam(track, index, 0) + 0.5)
  return slot >= 1 and slot <= 2048 and slot or nil
end

function Menu.Midi.ensure_tap(track)
  local existing_fx, existing_slot
  local old = {}
  for i = 0, r.TrackFX_GetCount(track) - 1 do
    if Menu.Midi.is_current_tap(track, i) then
      existing_fx, existing_slot = i, Menu.Midi.tap_slot(track, i)
    elseif Menu.Midi.is_tap(track, i) then
      old[#old + 1] = i
    end
  end
  -- An existing JSFX instance may keep its old compiled code after the file
  -- changes. Replace the old tap with the versioned note-off-aware effect.
  for i = #old, 1, -1 do r.TrackFX_Delete(track, old[i]) end
  if #old > 0 and existing_fx then
    existing_fx = nil
    for i = 0, r.TrackFX_GetCount(track) - 1 do
      if Menu.Midi.is_current_tap(track, i) then
        existing_fx = i
        break
      end
    end
  end
  local used = {}
  -- gmem is shared by all open projects. Every tap therefore needs a slot
  -- unique across the whole REAPER instance, not just the active project.
  local project_index = 0
  while true do
    local project = r.EnumProjects(project_index, "")
    if not project then break end
    for i = -1, r.CountTracks(project) - 1 do
      local t = i < 0 and r.GetMasterTrack(project) or r.GetTrack(project, i)
      for fx = 0, r.TrackFX_GetCount(t) - 1 do
        local slot = Menu.Midi.tap_slot(t, fx)
        if slot and not (t == track and fx == existing_fx) then used[slot] = true end
      end
    end
    project_index = project_index + 1
  end
  if existing_fx and existing_slot and not used[existing_slot] then
    r.TrackFX_SetEnabled(track, existing_fx, true)
    return existing_slot
  end
  local slot
  for i = 1, 2048 do
    if not used[i] then
      slot = i
      break
    end
  end
  if not slot then return nil end
  local fx = existing_fx or r.TrackFX_AddByName(track, "JS:FX Device Rack/fxdr_midi_tap_v2", false, -1000)
  if fx < 0 then return nil end
  r.TrackFX_SetEnabled(track, fx, true)
  r.TrackFX_SetParam(track, fx, 0, slot)
  local base = Menu.Midi.slot_base(slot)
  for i = 0, Menu.Midi.slot_stride - 1 do r.gmem_write(base + i, 0) end
  r.TrackList_AdjustWindows(false)
  Menu.Midi.skip_poll_once = true
  return slot
end

function Menu.Midi.restore_all()
  local open = false
  for i = 0, 1024 do
    local project = r.EnumProjects(i, "")
    if not project then break end
    if project == Menu.Midi.project then
      open = true
      break
    end
  end
  if not open then return end
  for id, binding in pairs(Menu.Midi.bindings) do
    if binding.anchor and binding.last_output
      and abs(binding.last_output - binding.anchor) > 0.0001 then
      local widget = Menu.Midi.widget_for(id)
      if widget and widget.set then
        local retry = widget.set(binding.anchor, false, true)
        if type(retry) == "number" then
          Menu.Midi.pending_restores[#Menu.Midi.pending_restores + 1] = {
            widget = widget, value = binding.anchor, until_time = retry,
            limit = r.time_precise() + 5,
          }
        end
      end
    end
  end
end

function Menu.Midi.poll_restores()
  local now = r.time_precise()
  for i = #Menu.Midi.pending_restores, 1, -1 do
    local pending = Menu.Midi.pending_restores[i]
    local retry = pending.widget.set(pending.value, false, true)
    if type(retry) ~= "number" or now >= pending.limit then
      table.remove(Menu.Midi.pending_restores, i)
    else
      pending.until_time = min(retry, pending.limit)
      if now >= pending.until_time then table.remove(Menu.Midi.pending_restores, i) end
    end
  end
end

function Menu.Midi.ensure_project()
  local project = r.EnumProjects(-1, "")
  if Menu.Midi.project ~= project then
    if Menu.Midi.project then Menu.Midi.restore_all() end
    -- FX and track pointers may be reused after a tab closes. Keep visual and
    -- automation caches within the project they describe.
    cache, Op.AUTO, Drag.TC = {}, {}, {}
    Menu.Midi.project, Menu.Midi.bindings, Menu.Midi.loaded = project, {}, {}
    Menu.Midi.targets, Menu.Midi.legacy = {}, {}
    local state = r.GetPlayState()
    Menu.Midi.playing = state & 1 ~= 0 and state & 2 == 0
    local seq = type(r.MIDI_GetRecentInputEvent) == "function" and r.MIDI_GetRecentInputEvent(0) or 0
    Menu.Midi.input_seq = seq or 0
    local ids, index = {}, 0
    while true do
      local ok, id = r.EnumProjExtState(0, Menu.Midi.ext, index)
      if not ok then break end
      local track_guid, fx_guid, param = id:match("^[tT]({[^}]+}):[pP]({[^}]+}):(%d+)$")
      if param then ids[#ids + 1] = "t" .. track_guid .. ":p" .. fx_guid .. ":" .. param end
      index = index + 1
    end
    for _, id in ipairs(ids) do Menu.Midi.get(id) end
  end
end

function Menu.Midi.get(id)
  if not Menu.Midi.loaded[id] then
    local _, value = r.GetProjExtState(0, Menu.Midi.ext, id)
    if value == "" then value = Menu.Midi.legacy_value(id) end
    local binding = Menu.Midi.parse(value)
    if binding then
      Menu.Midi.bindings[id] = binding
      local source = track_by_guid(binding.track)
      local actual = source and Menu.Midi.ensure_tap(source)
      if actual and actual ~= binding.slot then
        binding.slot = actual
        binding.seq = floor(r.gmem_read(Menu.Midi.slot_base(actual)) or 0)
        Menu.Midi.save(id, binding)
      end
    else
      -- Upgrade mappings saved by the earlier hardware-CC-only implementation.
      local old_guid, old_cc, old_channel = value:match("^({[^}]+})|([^|]+)|([^|]+)$")
      local source = old_guid and track_by_guid(old_guid)
      local actual = source and Menu.Midi.ensure_tap(source)
      if actual then
        local cc = tonumber(old_cc)
        local binding = { track = old_guid, slot = actual, kind = cc and 2 or 0,
          number = cc or 0, channel = tonumber(old_channel) or 0, mode = cc and 3 or 1,
          seq = floor(r.gmem_read(Menu.Midi.slot_base(actual)) or 0) }
        Menu.Midi.save(id, binding)
      end
    end
    Menu.Midi.loaded[id] = true
  end
  return Menu.Midi.bindings[id]
end

function Menu.Midi.save(id, binding, commit)
  Menu.Midi.ensure_project()
  Menu.Midi.bindings[id] = binding
  Menu.Midi.loaded[id] = true
  if binding then
    r.SetProjExtState(0, Menu.Midi.ext, id, Menu.Midi.serialize(binding))
    local old_id = Menu.Midi.legacy[id]
    if old_id then
      r.SetProjExtState(0, Menu.Midi.ext, old_id, "")
      Menu.Midi.legacy[id] = nil
    end
  else
    r.SetProjExtState(0, Menu.Midi.ext, id, "")
    Menu.Midi.targets[id] = nil
  end
  if commit then
    r.Undo_OnStateChangeEx2(0, "MXS Chain: MIDI listener", 2, -1)
    Menu.Midi.skip_poll_once = true
    if type(r.MIDI_GetRecentInputEvent) == "function" then
      local seq = r.MIDI_GetRecentInputEvent(0)
      Menu.Midi.input_seq = seq or 0
    end
  end
  Drag.live = true
end

function Menu.Midi.register(id, value, setter, ui_id)
  if not id then return end
  local binding = Menu.Midi.get(id)
  if binding and binding.anchor == nil then
    binding.anchor = clamp(value, 0, 1)
    Menu.Midi.save(id, binding)
  end
  local widget = { value = clamp(value, 0, 1), set = setter, ui_id = ui_id }
  Menu.Midi.widgets[id] = widget
  if binding and binding.mode ~= 3 and not binding.held then
    binding.held = {}
    if abs(value - binding.anchor) > 0.0001 then Menu.Midi.send(binding, widget, binding.anchor) end
  end
end

function Menu.Midi.send(binding, widget, value)
  local retry_until = widget.set(value, false, true)
  if retry_until == false then return end
  widget.value, binding.last_output = value, value
  binding.retry_until = type(retry_until) == "number" and retry_until or nil
  Drag.live = true
end

function Menu.Midi.base_setter(id, binding, host_set)
  return function(value, commit)
    local widget = Menu.Midi.widgets[id] or { set = host_set }
    if value ~= nil then
      binding.anchor = clamp(value, 0, 1)
      if binding.last_raw ~= nil then
        Menu.Midi.send(binding, widget, Menu.Midi.curve_value(binding, binding.last_raw))
      else
        host_set(value)
      end
    end
    if commit then
      Menu.Midi.save(id, binding)
      host_set(nil, true, true)
      if binding.last_raw ~= nil then
        Menu.Midi.send(binding, widget, Menu.Midi.curve_value(binding, binding.last_raw))
      end
    end
  end
end

function Menu.Midi.menu_items(id)
  Menu.Midi.ensure_project()
  local binding = Menu.Midi.get(id)
  if binding then Menu.Midi.defaults(binding) end
  local items = {
    { "Read pitch", function()
      if binding then
        binding.mode, binding.kind, binding.channel = 1, 1, 0
        Menu.Midi.changed(id, binding)
      end
    end, checked = binding and binding.mode == 1, disabled = not binding },
    { "Read velocity", function()
      if binding then
        binding.mode, binding.kind, binding.channel = 2, 1, 0
        Menu.Midi.changed(id, binding)
      end
    end, checked = binding and binding.mode == 2, disabled = not binding },
    { "Read CC value", function()
      if binding then
        binding.mode, binding.kind, binding.channel, binding.number = 3, 0, 0, -1
        Menu.Midi.changed(id, binding)
      end
    end, checked = binding and binding.mode == 3, disabled = not binding },
    "-",
  }
  local old_id = not binding and Menu.Midi.legacy[id]
  local _, previous = r.GetProjExtState(0, Menu.Midi.ext, old_id or "")
  if old_id and previous ~= "" then
    items[#items + 1] = { "Restore previous mapping here", function()
      local recovered = Menu.Midi.parse(previous)
      local source = recovered and track_by_guid(recovered.track)
      local slot = source and Menu.Midi.ensure_tap(source)
      if not slot then
        r.MB("The previous MIDI source track is unavailable.", TITLE, 0)
        return
      end
      recovered.slot, recovered.seq = slot, floor(r.gmem_read(Menu.Midi.slot_base(slot)) or 0)
      Menu.Midi.save(id, recovered, true)
    end }
    items[#items + 1] = "-"
  end
  if binding and binding.mode == 2 then
    local names = { "C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B" }
    local note_items = { { "All notes", function()
      binding.note_filter = Menu.Midi.note_all
      Menu.Midi.changed(id, binding)
    end, checked = binding.note_filter == Menu.Midi.note_all } }
    for note = 48, 71 do
      local selected_note = note
      local label = names[note % 12 + 1] .. (floor(note / 12) - 1) .. " (" .. note .. ")"
      note_items[#note_items + 1] = { label, function()
        binding.note_filter = selected_note
        Menu.Midi.changed(id, binding)
      end, checked = binding.note_filter == note }
    end
    items[#items + 1] = { "Velocity note", nil, sub = note_items }
  end
  if binding and binding.mode == 3 then
    local channels = { { "All channels", function()
      binding.channel = 0
      Menu.Midi.changed(id, binding)
    end, checked = binding.channel == 0 } }
    for channel = 1, 16 do
      local selected = channel
      channels[#channels + 1] = { "Channel " .. channel, function()
        binding.channel = selected
        Menu.Midi.changed(id, binding)
      end, checked = binding.channel == channel }
    end
    items[#items + 1] = { "CC channel: " .. (binding.channel == 0 and "All" or binding.channel), nil, sub = channels }
  end
  items[#items + 1] = { "Bidirectional (Alt+Shift+click)", function()
    if binding then
      local widget = Menu.Midi.widgets[id]
      Menu.Midi.toggle_direction(id, binding, widget and widget.value)
    end
  end, checked = binding and binding.bipolar, disabled = not binding }
  items[#items + 1] = { "Mapping settings…", function() Menu.Midi.edit_mapping(id) end, disabled = not binding }
  items[#items + 1] = "-"
  items[#items + 1] = { "Listen to track", nil, disabled = true }
  for i = 0, r.CountTracks(0) - 1 do
    local track = r.GetTrack(0, i)
    local guid = r.GetTrackGUID(track)
    local track_guid = guid
    local label = "Track " .. floor(r.GetMediaTrackInfo_Value(track, "IP_TRACKNUMBER"))
    local _, name = r.GetSetMediaTrackInfo_String(track, "P_NAME", "", false)
    if name ~= "" then label = label .. " — " .. name end
    if binding and binding.track == guid then label = label .. "  (listening)" end
    items[#items + 1] = { label, function()
      local slot = Menu.Midi.ensure_tap(track)
      if not slot then
        r.MB("MXS Chain could not add the MIDI listener to " .. label .. ".", TITLE, 0)
        return
      end
      local base = binding and binding.anchor or (Menu.Midi.widgets[id] and Menu.Midi.widgets[id].value) or 0
      Menu.Midi.save(id, { track = track_guid, slot = slot, kind = 1, number = Menu.Midi.note_all,
        channel = 0, mode = 1, note_filter = Menu.Midi.note_all,
        in_min = 0, in_max = 127, out_min = 0, out_max = 1, curve = 1,
        anchor = base, uni_span = 1 - base,
        seq = floor(r.gmem_read(Menu.Midi.slot_base(slot)) or 0) }, true)
    end, checked = binding and binding.track == guid }
  end
  if r.CountTracks(0) == 0 then items[#items + 1] = { "No tracks", nil, disabled = true } end
  items[#items + 1] = "-"
  items[#items + 1] = { "Stop listening", function()
    local widget = Menu.Midi.widgets[id]
    if widget and binding.anchor ~= nil then widget.set(binding.anchor, false, true) end
    Menu.Midi.save(id, nil, true)
    if Drag.focus and Drag.focus.id == (widget and widget.ui_id or id) then Drag.focus = nil end
    Drag.midi_cursor = false
  end, disabled = not binding }
  return items
end

function Menu.Midi.input_matches(track, dev, channel)
  local input = floor(r.GetMediaTrackInfo_Value(track, "I_RECINPUT"))
  if input < 0 or input & 4096 == 0 then return false end
  local wanted_dev, wanted_channel = (input >> 5) & 127, input & 31
  return (wanted_dev == 63 or wanted_dev == dev)
    and (wanted_channel == 0 or wanted_channel == channel)
end

function Menu.Midi.refresh_notes(binding, widget)
  local raw
  for i = #(binding.held or {}), 1, -1 do
    local note = binding.held[i]
    if (binding.channel == 0 or note.channel == binding.channel)
      and (binding.mode == 1 or binding.note_filter == Menu.Midi.note_all or note.number == binding.note_filter) then
      raw = binding.mode == 1 and note.number or note.velocity
      break
    end
  end
  binding.last_raw = raw
  Menu.Midi.send(binding, widget, raw ~= nil and Menu.Midi.curve_value(binding, raw) or binding.anchor)
end

function Menu.Midi.apply(id, binding, widget, kind, number, value, channel, origin)
  Menu.Midi.defaults(binding)
  if binding.channel ~= 0 and channel ~= binding.channel then return end
  if binding.mode == 3 then
    if kind ~= 2 then return end
    if binding.kind == 0 or binding.number < 0 then
      binding.kind, binding.number = 2, number
      Menu.Midi.save(id, binding)
    end
    if number == binding.number then
      binding.last_raw = value
      Menu.Midi.send(binding, widget, Menu.Midi.curve_value(binding, value))
    end
    return
  end

  origin = origin or "tap"
  local held = binding.held or {}
  binding.held = held
  if kind == 1 then
    if binding.mode == 2 and binding.note_filter ~= Menu.Midi.note_all and number ~= binding.note_filter then return end
    -- Separate capture paths keep duplicate input/tap events balanced.
    if #held >= 4096 then table.remove(held, 1) end
    held[#held + 1] = { number = number, velocity = value, channel = channel, origin = origin }
  elseif kind == 3 then
    local released
    for i, note in ipairs(held) do
      if note.number == number and note.channel == channel and note.origin == origin then
        table.remove(held, i)
        released = true
        break
      end
    end
    if not released then return end
  elseif kind == 2 and (number == 120 or number == 123) then
    for i = #held, 1, -1 do
      if held[i].channel == channel and held[i].origin == origin then table.remove(held, i) end
    end
  else
    return
  end
  -- Last-note priority falls back to the previous held note, then the base.
  Menu.Midi.refresh_notes(binding, widget)
end

function Menu.Midi.source_active(binding)
  local source = binding.source
  if not source or not r.ValidatePtr2(Menu.Midi.project, source, "MediaTrack*")
    or r.GetTrackGUID(source) ~= binding.track then
    source = track_by_guid(binding.track, Menu.Midi.project)
    binding.source, binding.source_fx = source, nil
  end
  if not source then return false end
  local fx = binding.source_fx
  if fx and Menu.Midi.is_current_tap(source, fx)
    and Menu.Midi.tap_slot(source, fx) == binding.slot then return true end
  for i = 0, r.TrackFX_GetCount(source) - 1 do
    if Menu.Midi.is_current_tap(source, i) and Menu.Midi.tap_slot(source, i) == binding.slot then
      binding.source_fx = i
      return true
    end
  end
  binding.source_fx = nil
  return false
end

function Menu.Midi.poll()
  Menu.Midi.poll_restores()
  if Menu.Midi.skip_poll_once then
    Menu.Midi.skip_poll_once = nil
    return
  end
  Menu.Midi.ensure_project()
  local play_state = r.GetPlayState()
  local playing = play_state & 1 ~= 0 and play_state & 2 == 0
  local stopped = Menu.Midi.playing and not playing
  Menu.Midi.playing = playing
  for id, binding in pairs(Menu.Midi.bindings) do
    local widget = Menu.Midi.widget_for(id)
    local source_active = binding and Menu.Midi.source_active(binding)
    if binding and not source_active then
      binding.held = {}
      if widget and widget.set and (binding.last_raw ~= nil
        or binding.last_output and binding.anchor
          and abs(binding.last_output - binding.anchor) > 0.0001) then
        Menu.Midi.refresh_notes(binding, widget)
      end
    end
    if source_active and widget and widget.set then
      if binding.anchor == nil then
        binding.anchor = widget.value
        Menu.Midi.save(id, binding)
      end
      if binding.mode ~= 3 and not binding.held then
        binding.held = {}
        if abs(widget.value - binding.anchor) > 0.0001 then Menu.Midi.send(binding, widget, binding.anchor) end
      end
      local base = Menu.Midi.slot_base(binding.slot)
      local latest = floor(r.gmem_read(base) or 0)
      if binding.seq == nil then binding.seq = latest end
      local lost_events = latest < binding.seq or latest - binding.seq > Menu.Midi.queue_size
      if stopped and binding.mode ~= 3 then
        binding.seq = latest
      elseif latest < binding.seq then
        binding.seq = 0
      elseif latest - binding.seq > Menu.Midi.queue_size then
        binding.seq = latest - Menu.Midi.queue_size
      end
      if (stopped or lost_events) and binding.mode ~= 3 then
        binding.held = {}
        Menu.Midi.refresh_notes(binding, widget)
      end
      while binding.seq < latest do
        local event_seq = binding.seq + 1
        local event_slot = base + 1 + ((event_seq - 1) % Menu.Midi.queue_size) * 5
        local marker = floor(r.gmem_read(event_slot) or 0)
        if marker ~= event_seq * 2 + 2 then break end
        local kind = floor(r.gmem_read(event_slot + 1) or 0)
        local number = floor(r.gmem_read(event_slot + 2) or 0)
        local value = floor(r.gmem_read(event_slot + 3) or 0)
        local channel = floor(r.gmem_read(event_slot + 4) or 0)
        if marker == floor(r.gmem_read(event_slot) or 0) then
          binding.seq = event_seq
          Menu.Midi.apply(id, binding, widget, kind, number, value, channel)
        else
          break
        end
      end
      if binding.retry_until and binding.last_output ~= nil then
        Menu.Midi.send(binding, widget, binding.last_output)
        if binding.retry_until and r.time_precise() >= binding.retry_until then binding.retry_until = nil end
      end
    end
  end
  if type(r.MIDI_GetRecentInputEvent) ~= "function" then return end
  local events = {}
  for i = 0, 127 do
    local seq, msg, _, dev = r.MIDI_GetRecentInputEvent(i)
    if not seq or seq == 0 then break end
    if Menu.Midi.input_seq and seq <= Menu.Midi.input_seq then break end
    events[#events + 1] = { seq = seq, msg = msg, dev = dev & 0xFFFF }
  end
  if not Menu.Midi.input_seq then
    if events[1] then Menu.Midi.input_seq = events[1].seq end
    return
  end
  if events[1] then Menu.Midi.input_seq = events[1].seq end
  for i = #events, 1, -1 do
    local event = events[i]
    local status, a, b = event.msg:byte(1, 3)
    if status then
      local kind, number, value
      if status & 0xF0 == 0x90 and b and b > 0 then
        kind, number, value = 1, a, b
      elseif (status & 0xF0 == 0x80 or status & 0xF0 == 0x90) and b then
        kind, number, value = 3, a, b
      elseif status & 0xF0 == 0xB0 and b then kind, number, value = 2, a, b end
      if kind then
        local channel = (status & 0x0F) + 1
        for id, binding in pairs(Menu.Midi.bindings) do
          local widget = Menu.Midi.widget_for(id)
          local source = binding and track_by_guid(binding.track)
          if binding and source and widget and widget.set and Menu.Midi.input_matches(source, event.dev, channel) then
            Menu.Midi.apply(id, binding, widget, kind, number, value, channel, "input:" .. event.dev)
          end
        end
      end
    end
  end
end

ctx.Menu, ctx.popup = Menu, popup
