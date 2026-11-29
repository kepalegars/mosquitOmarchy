-- Editing commands, for the keys and the context menu. They act on the selected events
-- of `list` (the events shown) and make one undo point each.
local r = reaper
local view = require("timeline")
local events = require("events")

local commands = {}

local FINE = 1 / 16          -- a fine step: a sixteenth of the grid

-- `t` moved by `steps` grid steps in quarter notes (so tempo changes are respected)
local function grid_shift(t, steps)
  return r.TimeMap2_QNToTime(0, r.TimeMap2_timeToQN(0, t) + steps * view.grid())
end

local function with_selected(list, desc, fn)
  local sel = events.selected(list)
  if #sel == 0 then return end
  events.edit(desc, function()
    for _, ev in ipairs(sel) do fn(ev) end
  end)
end

-- Delete: with a time selection, the audio inside it, else the selected events
function commands.delete(list)
  local ts, te = r.GetSet_LoopTimeRange(false, false, 0, 0, false)
  if te > ts and commands.delete_range(list, ts, te) then return end
  local sel = events.selected(list)
  if #sel > 0 then events.edit("Delete events", function() events.delete(sel) end) end
end

-- the events across ts..te (the selected ones among them, else all) cut at its edges and the
-- pieces inside deleted; false when no event crosses it
function commands.delete_range(list, ts, te)
  local across, chosen = {}, {}
  for _, ev in ipairs(list) do
    if ev.pos < te and ev.pos + ev.len > ts then
      across[#across + 1] = ev
      if ev.sel then chosen[#chosen + 1] = ev end
    end
  end
  if #chosen == 0 then chosen = across end
  if #chosen == 0 then return false end
  events.edit("Delete time range", function()
    for _, ev in ipairs(chosen) do
      events.split_item(ev.item, te)
      local inner = events.split_item(ev.item, ts) or ev.item
      r.DeleteTrackMediaItem(r.GetMediaItem_Track(inner), inner)
    end
  end)
  return true
end

-- Ctrl+Left / Right: the edit cursor to the previous / next place worth landing on: event starts and ends, fade ends, the onsets the threshold shows, beat
-- markers, and in an envelope view its points
local ENVELOPES = { gain = "Volume", pan = "Pan", pitch = "Pitch" }
function commands.jump(list, dir)
  local prefs = require("prefs")
  local onsets = require("onsets")
  local times = {}
  local env_name = ENVELOPES[prefs.view]
  for _, ev in ipairs(list) do
    times[#times + 1] = ev.pos
    times[#times + 1] = ev.pos + ev.len
    if ev.fade_in > 0 then times[#times + 1] = ev.pos + ev.fade_in end
    if ev.fade_out > 0 then times[#times + 1] = ev.pos + ev.len - ev.fade_out end
    for _, o in ipairs(onsets.times(ev, prefs.onset_threshold)) do times[#times + 1] = o.t end
    for _, marker in ipairs(ev.markers) do times[#times + 1] = ev.pos + marker.pos / ev.rate end
    local env = env_name and r.GetTakeEnvelopeByName(ev.take, env_name)
    if env then
      for i = 0, r.CountEnvelopePoints(env) - 1 do
        local _, t = r.GetEnvelopePoint(env, i)
        local pt = ev.pos + t / ev.rate
        if pt >= ev.pos and pt <= ev.pos + ev.len then times[#times + 1] = pt end
      end
    end
  end
  local cur = r.GetCursorPosition()
  local best
  for _, time in ipairs(times) do
    if dir > 0 and time > cur + 1e-6 and (not best or time < best) then best = time end
    if dir < 0 and time < cur - 1e-6 and (not best or time > best) then best = time end
  end
  if best then r.SetEditCurPos(best, true, false) end
end

-- Ctrl+Alt+F, as the user's REAPER binds it (40916, "Item: Crossfade items within time
-- selection"): in the razor edit area, else the time selection,
-- events meeting there are crossfaded by REAPER's action; an event edge there with no
-- neighbor gets a fade over the selection instead (which the action leaves alone)
function commands.fade_selection(list)
  local tr = events.track()
  local ts, te
  if tr then
    local _, s = r.GetSetMediaTrackInfo_String(tr, "P_RAZOREDITS", "", false)
    local a, b = (s or ""):match('([%d%.%-e]+) ([%d%.%-e]+) ""')
    ts, te = tonumber(a), tonumber(b)
  end
  if not ts then
    ts, te = r.GetSet_LoopTimeRange(false, false, 0, 0, false)
    if te <= ts then return end
  end
  local inside = {}
  for _, ev in ipairs(list) do
    if ev.pos < te and ev.pos + ev.len > ts then inside[#inside + 1] = ev end
  end
  if #inside == 0 then return end
  local was_ts, was_te = r.GetSet_LoopTimeRange(false, false, 0, 0, false)
  events.edit("Fades in selection", function()
    local chosen = {}
    for _, ev in ipairs(inside) do chosen[ev] = true end
    events.select_only(list, chosen)
    if #inside > 1 then
      -- (the action works on the time selection, and not while a razor area is there: that is
      -- set aside for it and put back)
      local _, razor = r.GetSetMediaTrackInfo_String(tr, "P_RAZOREDITS", "", false)
      if razor ~= "" then r.GetSetMediaTrackInfo_String(tr, "P_RAZOREDITS", "", true) end
      r.GetSet_LoopTimeRange(true, false, ts, te, false)
      r.Main_OnCommand(40916, 0)
      r.GetSet_LoopTimeRange(true, false, was_ts, was_te, false)
      if razor ~= "" then r.GetSetMediaTrackInfo_String(tr, "P_RAZOREDITS", razor, true) end
    end
    -- the edges with no neighbor in the selection: a fade over it
    local fresh = events.list(tr)
    for _, ev in ipairs(fresh) do
      if ev.pos < te and ev.pos + ev.len > ts then
        local s0, e0 = ev.pos, ev.pos + ev.len
        local joined_start, joined_end = false, false
        for _, o in ipairs(fresh) do
          if o.item ~= ev.item then
            if o.pos < s0 and o.pos + o.len > s0 - 1e-9 and o.pos + o.len <= te + 1e-9 then joined_start = true end
            if o.pos + o.len > e0 and o.pos < e0 + 1e-9 and o.pos >= ts - 1e-9 then joined_end = true end
          end
        end
        if s0 >= ts - 1e-9 and s0 < te and not joined_start then events.set_fade_in(ev, te - s0) end
        if e0 <= te + 1e-9 and e0 > ts and not joined_end then events.set_fade_out(ev, e0 - ts) end
      end
    end
  end)
end

-- Slice in place: the selected events cut into pieces where they stay -- at their
-- onsets (those the threshold shows), at their beat markers, or on a grid of `qn` quarter
-- notes from the bar lines
function commands.slice(list, how, qn)
  local sel = events.selected(list)
  if #sel == 0 then return end
  events.edit("Slice in place", function()
    for _, ev in ipairs(sel) do
      local times = {}
      if how == "onsets" then
        for _, s in ipairs(require("onsets").times(ev, require("prefs").onset_threshold)) do times[#times + 1] = s.t end
      elseif how == "markers" then
        for _, marker in ipairs(ev.markers) do times[#times + 1] = ev.pos + marker.pos / ev.rate end
      else
        local q, q1 = r.TimeMap2_timeToQN(0, ev.pos), r.TimeMap2_timeToQN(0, ev.pos + ev.len)
        local _, bar_qn = r.TimeMap_QNToMeasures(0, q)
        q = bar_qn + math.floor((q - bar_qn) / qn + 1e-9) * qn
        while q < q1 do
          times[#times + 1] = r.TimeMap2_QNToTime(0, q)
          q = q + qn
        end
      end
      -- from the last, so the item cut stays the left part
      table.sort(times)
      for k = #times, 1, -1 do events.split_item(ev.item, times[k]) end
    end
  end)
end

-- Slice in place for a menu (ui.menu entries): the grid ones in a submenu
function commands.slice_menu(list)
  local out = {
    { "Slice at onsets", function() commands.slice(list, "onsets") end },
    { "Slice at beat markers", function() commands.slice(list, "markers") end },
    { ">Slice on the grid" },
  }
  local function grid(label, q) out[#out + 1] = { label, function() commands.slice(list, "grid", q) end } end
  out[#out + 1] = { "Bars", function()
    local number, den = r.TimeMap_GetTimeSigAtTime(0, r.GetCursorPosition())
    commands.slice(list, "grid", number * 4 / den)
  end }
  for _, d in ipairs({ 2, 4, 8, 16, 32, 64, 128 }) do grid("1/" .. d, 4 / d) end
  for _, k in ipairs({ { "T", "triplet", 2 / 3 }, { "Q", "quintuplet", 4 / 5 }, { "S", "septuplet", 4 / 7 } }) do
    out[#out + 1] = { "" }
    for _, d in ipairs({ 4, 8, 16, 32 }) do grid("1/" .. d .. k[1] .. " (" .. k[2] .. ")", 4 / d * k[3]) end
  end
  out[#out][1] = "<" .. out[#out][1]
  return out
end

function commands.select_all(list)
  local all = {}
  for _, ev in ipairs(list) do all[ev] = true end
  events.select_only(list, all)
end

function commands.deselect(list) events.select_only(list, {}) end

-- Ctrl+E: at the time selection's edges if there is one, else at the edit cursor; the
-- selected events, or with none selected, every event there
function commands.split(list)
  local ts, te = r.GetSet_LoopTimeRange(false, false, 0, 0, false)
  local at = te > ts and { ts, te } or { r.GetCursorPosition() }
  local targets = events.selected(list)
  if #targets == 0 then targets = list end
  local items = {}
  for _, ev in ipairs(targets) do items[#items + 1] = ev.item end
  events.edit("Split events", function()
    for _, cut in ipairs(at) do
      -- (the parts an earlier cut made are cut too)
      for i = 1, #items do
        local part = events.split_item(items[i], cut)
        if part then items[#items + 1] = part end
      end
    end
  end)
end

function commands.toggle_mute(list)
  local sel = events.selected(list)
  if #sel == 0 then return end
  local on = not sel[1].mute
  events.edit(on and "Mute events" or "Unmute events", function()
    for _, ev in ipairs(sel) do events.set_mute(ev, on) end
  end)
end

function commands.nudge(list, dir, fine)
  local steps = dir * (fine and FINE or 1)
  with_selected(list, "Move events", function(ev) events.move(ev, grid_shift(ev.pos, steps)) end)
end

function commands.resize(list, dir, fine)
  local steps = dir * (fine and FINE or 1)
  with_selected(list, "Event length", function(ev) events.set_end(ev, grid_shift(ev.pos + ev.len, steps)) end)
end

function commands.transpose(list, st)
  with_selected(list, "Transpose events", function(ev) events.transpose(ev, st) end)
end

function commands.gain(list, db)
  local f = 10 ^ (db / 20)
  with_selected(list, "Event gain", function(ev) events.set_gain(ev, ev.vol * f) end)
end

-- the Time menu: to the edit cursor (Shift+7 / 8 / 9 / 0)
local function at_cursor(list, desc, fn)
  local t = r.GetCursorPosition()
  with_selected(list, desc, function(ev)
    if t > ev.pos and t < ev.pos + ev.len then fn(ev, t) end
  end)
end
function commands.fade_in_to_cursor(list) at_cursor(list, "Fade in to here", function(ev, t) events.set_fade_in(ev, t - ev.pos) end) end
function commands.fade_out_from_cursor(list) at_cursor(list, "Fade out from here", function(ev, t) events.set_fade_out(ev, ev.pos + ev.len - t) end) end
function commands.start_to_cursor(list) at_cursor(list, "Set event start", function(ev, t) events.set_start(ev, t) end) end
function commands.end_to_cursor(list) at_cursor(list, "Set event end", function(ev, t) events.set_end(ev, t) end) end

-- the next / previous event (`add`: keep the ones selected)
function commands.select_step(list, dir, add)
  local sel = events.selected(list)
  if #list == 0 then return end
  local i
  if #sel == 0 then
    i = dir > 0 and 1 or #list
  else
    local edge = dir > 0 and sel[#sel] or sel[1]
    for k, ev in ipairs(list) do
      if ev == edge then i = k + dir end
    end
  end
  local ev = list[i]
  if not ev then return end
  local chosen = {}
  if add then
    for _, s in ipairs(sel) do chosen[s] = true end
  end
  chosen[ev] = true
  events.select_only(list, chosen)
end

-- Z: the selected events into view, or all of them
function commands.fit(list)
  local shown = events.selected(list)
  if #shown == 0 then shown = list end
  if #shown == 0 then return end
  local t0, t1 = math.huge, -math.huge
  for _, ev in ipairs(shown) do t0, t1 = math.min(t0, ev.pos), math.max(t1, ev.pos + ev.len) end
  view.fit(t0, t1)
end

-- the events joined (crossfaded, or touching: no gap) to the selected ones, run by run;
-- with nothing selected, those of every run -- or with `in_view`, of the runs in view
function commands.joined(list, in_view)
  local sorted = {}
  for _, ev in ipairs(list) do sorted[#sorted + 1] = ev end
  table.sort(sorted, function(a, b) return a.pos < b.pos end)
  -- the runs of joined events
  local runs, cur, cur_end = {}, nil, -math.huge
  for _, ev in ipairs(sorted) do
    if cur and ev.pos <= cur_end + 1e-4 then
      cur[#cur + 1] = ev
      cur_end = math.max(cur_end, ev.pos + ev.len)
    else
      cur = { ev }
      runs[#runs + 1] = cur
      cur_end = ev.pos + ev.len
    end
  end
  local any_sel = #events.selected(list) > 0
  local v0, v1 = view.x_time(view.x0), view.x_time(view.x0 + view.w)
  local function picked(run, by_view)
    for _, ev in ipairs(run) do
      if any_sel and ev.sel then return true end
      if by_view and ev.pos < v1 and ev.pos + ev.len > v0 then return true end
    end
    return not any_sel and not by_view
  end
  local out = {}
  for _, run in ipairs(runs) do
    if picked(run, not any_sel and in_view) then
      for _, ev in ipairs(run) do out[#out + 1] = ev end
    end
  end
  -- (nothing in view: every run)
  if #out == 0 and not any_sel and in_view then return commands.joined(list, false) end
  return out
end

-- Shift+Z: the selected events with every event joined to them -- crossfaded, or touching
-- with no gap -- into view (all of them with none selected)
function commands.fit_joined(list)
  local t0, t1 = math.huge, -math.huge
  for _, ev in ipairs(commands.joined(list)) do t0, t1 = math.min(t0, ev.pos), math.max(t1, ev.pos + ev.len) end
  if t1 > t0 then view.fit(t0, t1) end
end

-- Shift+A: as Ctrl+A, but the Shift+Z range -- everything joined to the selected (clicked)
-- event, else to what is in view
function commands.select_joined(list)
  local chosen = {}
  for _, ev in ipairs(commands.joined(list, true)) do chosen[ev] = true end
  events.select_only(list, chosen)
end

-- REAPER's own commands work on the selection, which is the editor's
local NATIVE = { duplicate = 41295, reverse = 41051 }
function commands.native(name) r.Main_OnCommand(NATIVE[name], 0) end

return commands
