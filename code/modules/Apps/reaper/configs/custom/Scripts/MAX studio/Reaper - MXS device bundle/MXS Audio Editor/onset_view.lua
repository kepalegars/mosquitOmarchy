-- The Onsets view: where each sound in the audio starts, found once and
-- kept with the take. The Threshold (top bar) hides the weaker ones; what is shown is
-- what the commands use.
--   double-click an event   add an onset there
--   drag an onset           move it, free (an onset marks the audio, not the grid; Shift: fine)
--   double-click an onset   delete it; or click it and press Delete
--   right-click             split at the onsets, beat markers at them, find them again
-- Draw mode (B), or the Pen: a click adds an onset. Alt+click an onset: delete it. The
-- Eraser: drag across onsets to delete them.
local r = reaper
local ui = require("ui")
local view = require("timeline")
local events = require("events")
local event_view = require("event_view")
local onsets = require("onsets")
local prefs = require("prefs")
local tools = require("tools")

local floor, max, min, abs = math.floor, math.max, math.min, math.abs
local px, rect = ui.px, ui.rect
local C, D, M = ui.C, ui.D, ui.M

local onset_view = {}

local GRAB_PX = 4
local GAP = 0.001             -- the least take time between two beat markers made from onsets

-- the clicked onset: its event's item and its source time
local picked = nil

-- the shown onsets of `ev`: { t, o } in project time
local function shown(ev) return onsets.times(ev, prefs.onset_threshold) end

local function onset_at(ev)
  for _, s in ipairs(shown(ev)) do
    if abs(M.x - view.time_x(s.t)) <= px(GRAB_PX) then return s.o end
  end
end

-- the onsets of `ev` with `fn` applied to a copy of its list, as one undo point
local function change(ev, desc, fn)
  local list = {}
  for _, o in ipairs(onsets.of(ev) or {}) do list[#list + 1] = { src = o.src, strength = o.strength, made = o.made } end
  events.edit(desc, function()
    fn(list)
    onsets.set(ev, list)
  end)
end

local function same(a, b) return abs(a.src - b.src) < 1e-6 end

---------------------------------------------------------------------------
-- What the onsets are for
---------------------------------------------------------------------------

-- split the selected events at their shown onsets
function onset_view.split(list)
  local sel = events.selected(list)
  events.edit("Split at onsets", function()
    for _, ev in ipairs(sel) do
      local times = shown(ev)
      -- from the last, so the item split stays the left part
      for k = #times, 1, -1 do events.split_item(ev.item, times[k].t) end
    end
  end)
end

-- a beat marker at each shown onset of the selected events; on the grid, the audio moves
-- so each onset falls on its nearest grid line
function onset_view.beat_markers(list, quantize)
  local sel = events.selected(list)
  events.edit(quantize and "Quantize onsets" or "Beat markers at onsets", function()
    for _, ev in ipairs(sel) do
      -- all positions first: each marker added changes the mapping
      local want, last = {}, -math.huge
      for _, onset in ipairs(shown(ev)) do
        local t = quantize and view.snap(onset.t, false) or onset.t
        local pos = (t - ev.pos) * ev.rate
        if pos > last + GAP and pos > 0 and pos < ev.len * ev.rate then
          want[#want + 1] = { pos = pos, src = onset.o.src }
          last = pos
        end
      end
      -- the event's ends stay where they play now
      if quantize and #want > 0 then
        local p_end = ev.len * ev.rate
        table.insert(want, 1, { pos = 0, src = events.time_src(ev, ev.pos) })
        want[#want + 1] = { pos = p_end, src = events.time_src(ev, ev.pos + ev.len) }
      end
      for _, mark in ipairs(want) do
        local dup = false
        for _, marker in ipairs(ev.markers) do
          if abs(marker.pos - mark.pos) < GAP then dup = true end
        end
        if not dup then events.add_marker(ev, mark.pos, mark.src) end
      end
    end
  end)
end

function onset_view.redetect(list)
  for _, ev in ipairs(events.selected(list)) do onsets.redetect(ev) end
end

local function menu(list)
  local items = {
    { "Split at onsets", function() onset_view.split(list) end },
    { "Beat markers at onsets", function() onset_view.beat_markers(list, false) end },
    { "Quantize onsets to the grid", function() onset_view.beat_markers(list, true) end },
    { "" },
    { "Find onsets again", function() onset_view.redetect(list) end },
  }
  ui.menu(items)
end

---------------------------------------------------------------------------
-- Drawing and input
---------------------------------------------------------------------------

local function draw_onsets(ev, y, h, hot)
  local list = onsets.of(ev)
  local x0, x1 = view.time_x(ev.pos), view.time_x(ev.pos + ev.len)
  local top, bottom = y + D.head, y + h
  if not list then
    ui.text("Finding onsets…", max(x0, view.x0) + px(6), top, px(160), px(16), C.faint, 4, 2)
    return
  end
  local th = prefs.onset_threshold
  for _, point in ipairs(list) do
    if point.strength >= th then
      local x = floor(view.time_x(events.src_time(ev, point.src)))
      if x > x0 and x < x1 and x >= view.x0 and x <= view.x0 + view.w then
        local sel = picked and picked.item == ev.item and same(picked, point)
        local lit = sel or (hot and same(hot, point))
        -- the stronger, the clearer
        local a = 0.35 + 0.55 * (th < 1 and (point.strength - th) / (1 - th) or 1)
        rect(x, top, 1, bottom - top, lit and C.accent or C.onset, lit and 1 or a)
        local s = px(4)
        rect(x - s, bottom - px(10), s * 2 + 1, px(8), lit and C.accent or C.onset_handle, 1)
      end
    end
  end
end

-- the Onsets view at y..y+h; returns a context-menu request (handled here: nil)
function onset_view.draw(list, y, h)
  local gesture = ui.active
  local ev = not gesture and event_view.event_at(list, M.x, M.y, y, h) or nil
  local hot = ev and onset_at(ev)
  event_view.paint(list, y, h)
  for _, e in ipairs(list) do
    if view.time_x(e.pos + e.len) >= view.x0 and view.time_x(e.pos) <= view.x0 + view.w then
      local is_hot = (e == ev and hot) or (gesture and gesture.id == "onset" and gesture.ev.item == e.item and gesture.o) or nil
      draw_onsets(e, y, h, is_hot)
    end
  end
  if ev then
    if hot then
      ui.want_cursor("marker")
      ui.status = string.format("Onset, strength %d %%: drag to move it (Shift: fine) - Alt+click or double-click: delete - right-click: split, beat markers",
        floor(hot.strength * 100 + 0.5))
    else
      ui.status = "Double-click: add an onset - right-click: split at onsets, beat markers at them, find them again"
    end
    local tool = tools.current()
    if tool == "pen" then ui.status = "Draw: click to add an onset" end
    if tool == "eraser" then ui.status = "Eraser: drag across onsets to delete them" end
    if M.lpress and tool == "pen" then
      local src = events.time_src(ev, view.snap(view.x_time(M.x), ui.free()))
      change(ev, "Add onset", function(l) l[#l + 1] = { src = src, strength = 1, made = true } end)
      ui.active = { id = "swallow" }
    elseif M.lpress and tool == "eraser" then
      ui.active = { id = "erase_onsets", gone = {} }
    elseif M.lpress then
      if not ev.sel then events.select_only(list, { [ev] = true }) end
      if M.dbl then
        if hot then
          change(ev, "Delete onset", function(l)
            for i = #l, 1, -1 do
              if same(l[i], hot) then table.remove(l, i) end
            end
          end)
          picked = nil
        else
          local src = events.time_src(ev, view.x_time(M.x))
          change(ev, "Add onset", function(l) l[#l + 1] = { src = src, strength = 1, made = true } end)
        end
        ui.active = { id = "swallow" }
      elseif hot then
        picked = { item = ev.item, src = hot.src }
        ui.active = { id = "onset", ev = ev, o = hot, x0 = M.x, t0 = events.src_time(ev, hot.src), fx = M.x - M.dx, alt = M.alt }
      else
        picked = nil
      end
    end
    if M.rpress then
      if not ev.sel then events.select_only(list, { [ev] = true }) end
      menu(list)
    end
  end
  gesture = ui.active
  if gesture and gesture.id == "erase_onsets" then
    -- (collected while dragging, deleted as one undo point when let go)
    if M.lb then
      for _, e in ipairs(list) do
        local o = onset_at(e)
        if o then gesture.gone[#gesture.gone + 1] = { ev = e, o = o } end
      end
    end
    for _, x in ipairs(gesture.gone) do rect(floor(view.time_x(events.src_time(x.ev, x.o.src))), y, 1, h, C.lane, 0.9) end
    if M.lrel and #gesture.gone > 0 then
      events.edit("Erase onsets", function()
        local by = {}
        for _, x in ipairs(gesture.gone) do
          by[x.ev] = by[x.ev] or {}
          by[x.ev][#by[x.ev] + 1] = x.o
        end
        for ev, os_name in pairs(by) do
          local keep = {}
          for _, onset in ipairs(onsets.of(ev) or {}) do
            local hit = false
            for _, d in ipairs(os_name) do
              if same(onset, d) then hit = true end
            end
            if not hit then keep[#keep + 1] = { src = onset.src, strength = onset.strength, made = onset.made } end
          end
          onsets.set(ev, keep)
        end
      end)
    end
  elseif gesture and gesture.id == "onset" then
    ui.want_cursor("marker")
    if not gesture.moved and abs(M.x - gesture.x0) >= 3 then gesture.moved = true end
    -- where it goes: the mouse's movement, a tenth of it with Shift (fine)
    if M.lb then gesture.fx = gesture.fx + M.dx * (M.shift and 0.1 or 1) end
    local time = max(gesture.ev.pos, min(gesture.ev.pos + gesture.ev.len, gesture.t0 + view.x_time(gesture.fx) - view.x_time(gesture.x0)))
    if M.lrel and gesture.moved then
      local src = events.time_src(gesture.ev, time)
      change(gesture.ev, "Move onset", function(l)
        for _, o in ipairs(l) do
          if same(o, gesture.o) then o.src, o.made = src, true end
        end
      end)
      picked = { item = gesture.ev.item, src = src }
    elseif M.lrel and gesture.alt then
      -- Alt+click: the onset goes
      change(gesture.ev, "Delete onset", function(l)
        for i = #l, 1, -1 do
          if same(l[i], gesture.o) then table.remove(l, i) end
        end
      end)
      picked = nil
    elseif gesture.moved then
      rect(floor(view.time_x(time)), y, 1, h, C.accent, 0.8)
    end
  end
end

-- keys this view takes before the editor's own
function onset_view.key(name, list)
  if name ~= "Delete" and name ~= "Backspace" or not picked then return false end
  for _, ev in ipairs(list) do
    if ev.item == picked.item then
      change(ev, "Delete onset", function(l)
        for i = #l, 1, -1 do
          if same(l[i], picked) then table.remove(l, i) end
        end
      end)
      picked = nil
      return true
    end
  end
  return false
end

return onset_view
