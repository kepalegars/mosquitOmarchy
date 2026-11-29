-- The Stretch view: beat markers on REAPER's
-- stretch markers. A marker pins a moment of the audio to a time; between markers the audio
-- plays faster or slower:
--   hover an onset (the small triangles along the top)   a gray marker shows there:
--       drag it              it becomes a beat marker, dragged (the audio stretches)
--       Ctrl+drag            the onsets either side get markers too: only that stretch moves
--       double-click         it becomes a beat marker
--   drag a marker            move it, the audio with it (on the grid; Alt: off it)
--   Shift+drag a marker      move the audio under it; the marker stays
--   Ctrl+click a marker      add it to / take it from the selection (dragged together)
--   Shift+click a marker     select every marker from the last one clicked to it
--   double-click a marker    delete it; or select it and press Delete
--   drag anywhere else       a new marker there, dragged: the markers either side (or the
--                            event's edges) stay, so only that stretch moves
--   double-click elsewhere   a marker there
--   Ctrl+I                   a marker at the edit cursor; Ctrl+U: the onsets to the grid
-- Draw mode (B), or the Pen: a click adds a marker. The Eraser: drag across markers to delete them.
local r = reaper
local ui = require("ui")
local prefs = require("prefs")
local view = require("timeline")
local events = require("events")
local event_view = require("event_view")
local onsets = require("onsets")
local tools = require("tools")
local warp = require("warp")

local floor, max, min, abs = math.floor, math.max, math.min, math.abs
local px, rect = ui.px, ui.rect
local C, D, M = ui.C, ui.D, ui.M

local stretch_view = {}

local GRAB_PX = 4             -- how near a marker or onset counts as on it
local GAP = 0.001             -- the least take time between two markers
local DRAG_PX = 3

-- the selected markers: { item, pos } (take time; markers keep their order, not their index);
-- anchor: the marker last clicked, where a Shift+click range starts
local selected = {}
local anchor

local marker_x, index_of, add, pin_around = warp.marker_x, warp.index_of, warp.add, warp.pin_around
local function is_selected(ev, m)
  for _, s in ipairs(selected) do
    if s.item == ev.item and abs(s.pos - m.pos) < 1e-7 then return true end
  end
  return false
end
local function select_only(ev, m)
  selected = m and { { item = ev.item, pos = m.pos } } or {}
  anchor = m and { item = ev.item, pos = m.pos } or nil
end
-- every marker of `ev` from the anchor to `m` (just `m` without an anchor in this event)
local function select_range(ev, mark)
  if not anchor or anchor.item ~= ev.item then
    select_only(ev, mark)
    return
  end
  local lo, hi = min(anchor.pos, mark.pos), max(anchor.pos, mark.pos)
  selected = {}
  for _, marker in ipairs(ev.markers) do
    if marker.pos >= lo - 1e-7 and marker.pos <= hi + 1e-7 then selected[#selected + 1] = { item = ev.item, pos = marker.pos } end
  end
end
local function toggle(ev, marker)
  anchor = { item = ev.item, pos = marker.pos }
  for k, s in ipairs(selected) do
    if s.item == ev.item and abs(s.pos - marker.pos) < 1e-7 then
      table.remove(selected, k)
      return
    end
  end
  selected[#selected + 1] = { item = ev.item, pos = marker.pos }
end

-- the marker of `ev` under the mouse, by index
local function marker_at(ev)
  for i, marker in ipairs(ev.markers) do
    if abs(M.x - marker_x(ev, marker)) <= px(GRAB_PX) then return i end
  end
end

-- the shown onset of `ev` under the mouse: { t, o }, and the shown ones either side
local function onset_at(ev)
  local shown = onsets.times(ev, prefs.onset_threshold)
  for k, s in ipairs(shown) do
    if abs(M.x - view.time_x(s.t)) <= px(GRAB_PX) then return s, shown[k - 1], shown[k + 1] end
  end
end

-- the take time at the mouse, for `ev` (on the grid unless Alt)
local function mouse_take_pos(ev, snap)
  local t = snap and view.snap(view.x_time(M.x), ui.free()) or view.x_time(M.x)
  return (t - ev.pos) * ev.rate
end

---------------------------------------------------------------------------
-- Dragging
---------------------------------------------------------------------------

-- one frame of a marker drag: the grabbed marker lands on the grid, the other selected ones
-- of its event keep their distance; none passes a marker that stays
local function apply(gesture)
  local ev = gesture.ev
  if gesture.audio then
    -- the audio under the marker: its source moment changes, the marker stays
    local marker = ev.markers[gesture.i]
    if not marker then return end
    local prev, nxt = ev.markers[gesture.i - 1], ev.markers[gesture.i + 1]
    local src = gesture.src0 - (view.x_time(M.x) - view.x_time(gesture.x0)) * ev.rate
    if prev then src = max(src, prev.src + GAP) end
    if nxt then src = min(src, nxt.src - GAP) end
    events.set_marker(ev, gesture.i, marker.pos, src)
  else
    local want = (view.snap(ev.pos + gesture.pos0 / ev.rate + view.x_time(M.x) - view.x_time(gesture.x0), ui.free()) - ev.pos) * ev.rate
    local delta = want - gesture.pos0
    for _, moved in ipairs(gesture.from) do
      local lo, hi = -math.huge, math.huge
      for _, o in ipairs(gesture.still) do
        if o.pos < moved.pos then lo = max(lo, o.pos + GAP) else hi = min(hi, o.pos - GAP) end
      end
      delta = max(lo - moved.pos, min(hi - moved.pos, delta))
    end
    for _, moved in ipairs(gesture.from) do
      local i = index_of(ev, moved.now)
      if i then
        events.set_marker(ev, i, moved.pos + delta, moved.src)
        moved.now = moved.pos + delta
      end
    end
    gesture.i = index_of(ev, gesture.pos0 + delta) or gesture.i
    -- (the selection follows its markers)
    selected = {}
    for _, f in ipairs(gesture.from) do
      selected[#selected + 1] = { item = ev.item, pos = f.now }
      if f.anchor then anchor.pos = f.now end
    end
  end
  r.UpdateArrange()
end

-- start dragging marker i of `ev` (with the event's other selected markers, unless `audio`)
-- (`extend`: a Shift press, a range selection if it ends without moving)
local function grab(ev, i, audio, made, extend)
  local marker = ev.markers[i]
  ui.active = { id = "marker", ev = ev, i = i, x0 = M.x, pos0 = marker.pos, src0 = marker.src, audio = audio,
    moved = false, made = made, extend = extend }
end

-- a marker drag's first movement: the event's edges are pinned where no marker stays on a
-- side, so only the stretches next to it change; then what
-- moves and what stays
local function prepare(gesture)
  local ev = gesture.ev
  if gesture.extend and not gesture.audio and not is_selected(ev, ev.markers[gesture.i]) then select_only(ev, ev.markers[gesture.i]) end
  if not gesture.audio then pin_around(ev, gesture.pos0) end
  gesture.i = index_of(ev, gesture.pos0) or gesture.i
  gesture.from, gesture.still = {}, {}
  for _, marker in ipairs(ev.markers) do
    if abs(marker.pos - gesture.pos0) < 1e-7 or (not gesture.audio and is_selected(ev, marker)) then
      gesture.from[#gesture.from + 1] = { pos = marker.pos, src = marker.src, now = marker.pos,
        anchor = anchor and anchor.item == ev.item and abs(anchor.pos - marker.pos) < 1e-7 }
    else gesture.still[#gesture.still + 1] = { pos = marker.pos } end
  end
end

---------------------------------------------------------------------------
-- Drawing
---------------------------------------------------------------------------

-- a marker: a line through the waveform and a tab at the top (dashed: one an onset offers)
local function draw_marker(x, y, h, c, a, offered)
  local top = y + D.head
  if offered then
    for dy = top, y + h - 1, px(6) do rect(x, dy, 1, px(3), c, a) end
  else
    rect(x, top, 1, h - D.head, c, a)
  end
  local s = px(5)
  ui.col(c, offered and a or 1)
  gfx.rect(x - s, top, 2 * s + 1, px(7), 1)
  gfx.triangle(x - s, top + px(7), x + s, top + px(7), x, top + px(11))
end

local function draw_markers(ev, y, h, hot_i)
  local x0, x1 = view.time_x(ev.pos), view.time_x(ev.pos + ev.len)
  warp.rate_labels(ev, y, h)
  for i, mark in ipairs(ev.markers) do
    local x = floor(marker_x(ev, mark))
    if x >= max(view.x0, x0) and x <= min(view.x0 + view.w, x1) then
      local lit = hot_i == i or is_selected(ev, mark)
      draw_marker(x, y, h, lit and C.accent or C.marker, lit and 1 or 0.85)
    end
  end
end

---------------------------------------------------------------------------
-- The view
---------------------------------------------------------------------------

function stretch_view.draw(list, y, h)
  local gesture = ui.active
  local ev = not gesture and event_view.event_at(list, M.x, M.y, y, h) or nil
  local hot_i = ev and marker_at(ev)
  local offered, before, after
  if ev and not hot_i then offered, before, after = onset_at(ev) end
  event_view.paint(list, y, h)
  for _, e in ipairs(list) do
    if view.time_x(e.pos + e.len) >= view.x0 and view.time_x(e.pos) <= view.x0 + view.w then
      local hot = (e == ev and hot_i) or (gesture and gesture.id == "marker" and gesture.ev.item == e.item and gesture.i) or nil
      draw_markers(e, y, h, hot)
    end
  end
  if offered then draw_marker(floor(view.time_x(offered.t)), y, h, C.text, 0.6, true) end
  local drawing = tools.current() == "pen"
  if ev then
    if hot_i then
      ui.want_cursor("marker")
      ui.status = prefs.lively and "Beat marker: drag to move it with the audio (Alt: off the grid) - Shift+drag: the audio under it - Ctrl+click: select more - Shift+click: select up to it - double-click: delete"
        or "Beat marker: drag to move it with the audio (Shift: off the grid) - Alt+drag: the audio under it - Ctrl+click: select more - Shift+click: select up to it - double-click: delete"
    elseif offered then
      ui.want_cursor("marker")
      ui.status = "Onset: drag to make it a beat marker and move it - Ctrl+drag: pin the onsets either side too - double-click: just the marker"
    elseif drawing then
      ui.status = "Draw: click to add a beat marker"
    else
      ui.status = "Drag: a beat marker here, moved (only this stretch changes) - double-click: a marker - Ctrl+I: at the edit cursor - Ctrl+U: onsets to the grid"
    end
    if tools.current() == "eraser" then ui.status = "Eraser: drag across beat markers to delete them" end
    if M.lpress and tools.current() == "eraser" then
      ui.active = { id = "erase_markers", gone = 0 }
    elseif M.lpress then
      if not ev.sel then events.select_only(list, { [ev] = true }) end
      if drawing and not hot_i then
        local pos = mouse_take_pos(ev, true)
        events.edit("Add beat marker", function() add(ev, pos) end)
        ui.active = { id = "swallow" }
      elseif M.dbl then
        if hot_i then
          events.edit("Delete beat marker", function() events.delete_marker(ev, hot_i) end)
          selected = {}
        else
          local pos = offered and (offered.t - ev.pos) * ev.rate or mouse_take_pos(ev, false)
          local src = offered and offered.o.src or nil
          events.edit("Add beat marker", function() add(ev, pos, src) end)
        end
        ui.active = { id = "swallow" }
      elseif hot_i then
        local marker = ev.markers[hot_i]
        if M.ctrl then
          toggle(ev, marker)
        elseif not M.shift then
          -- (a selected one keeps the selection, to drag it together; either way the range
          -- of a later Shift+click starts here)
          if is_selected(ev, marker) then
            anchor = { item = ev.item, pos = marker.pos }
          else
            select_only(ev, marker)
          end
        end
        -- (the audio under it: Shift; with lively editing off, Alt as at first. Shift without
        -- moving: a range selection, on the release)
        grab(ev, hot_i, prefs.lively and M.shift or (not prefs.lively and M.alt), false, M.shift and not M.ctrl)
      else
        -- (the marker is made on the first movement: a plain click makes nothing)
        ui.active = { id = "new_marker", ev = ev, x0 = M.x, offered = offered, before = before, after = after,
          ctrl = M.ctrl, pos = offered and (offered.t - ev.pos) * ev.rate or mouse_take_pos(ev, false) }
      end
    end
  end
  gesture = ui.active
  if gesture and gesture.id == "erase_markers" then
    if M.lb then
      for _, ev in ipairs(list) do
        local i = marker_at(ev)
        if i then
          events.delete_marker(ev, i)
          gesture.gone = gesture.gone + 1
          r.UpdateArrange()
        end
      end
    end
    if M.lrel and gesture.gone > 0 then events.commit("Erase beat markers") end
  end
  if gesture and gesture.id == "new_marker" then
    ui.want_cursor("marker")
    if abs(M.x - gesture.x0) >= DRAG_PX and M.lb then
      local event, pos = gesture.ev, gesture.pos
      if gesture.offered and gesture.ctrl then
        -- Ctrl: the onsets either side get markers too
        for _, s in ipairs({ gesture.before, gesture.after }) do
          if s then add(event, (s.t - event.pos) * event.rate, s.o.src) end
        end
      end
      local i = add(event, pos, gesture.offered and gesture.offered.o.src or nil)
      if i then
        select_only(event, event.markers[i])
        local x0 = gesture.x0
        grab(event, i, false, true)
        gesture = ui.active
        gesture.x0 = x0                -- (dragged from the press, so the first pixels count too)
      end
    elseif M.lrel then
      selected = {}
      r.SetEditCurPos(view.snap(view.x_time(gesture.x0), ui.free()), false, false)
    end
  end
  if gesture and gesture.id == "marker" then
    ui.want_cursor("marker")
    if not gesture.moved and (gesture.made or abs(M.x - gesture.x0) >= DRAG_PX) then
      gesture.moved = true
      prepare(gesture)
    end
    if gesture.moved and (M.lb or M.lrel) then apply(gesture) end
    if M.lrel and gesture.moved then
      events.commit(gesture.audio and "Move audio under beat marker" or (gesture.made and "Stretch audio" or "Move beat marker"))
    elseif M.lrel and gesture.extend then
      local m = gesture.ev.markers[gesture.i]
      if m then select_range(gesture.ev, m) end
    end
  end
end

-- keys this view takes before the editor's own
function stretch_view.key(name, list)
  if name == "Ctrl+I" then
    local cursor = r.GetCursorPosition()
    for _, ev in ipairs(list) do
      if cursor > ev.pos and cursor < ev.pos + ev.len then
        events.edit("Add beat marker", function() add(ev, (cursor - ev.pos) * ev.rate) end)
        break
      end
    end
    return true
  end
  if name == "Ctrl+U" then
    require("onset_view").beat_markers(list, true)
    return true
  end
  if (name ~= "Delete" and name ~= "Backspace") or #selected == 0 then return false end
  events.edit("Delete beat markers", function()
    for _, ev in ipairs(list) do
      for i = #ev.markers, 1, -1 do
        if is_selected(ev, ev.markers[i]) then events.delete_marker(ev, i) end
      end
    end
  end)
  selected = {}
  return true
end

return stretch_view
