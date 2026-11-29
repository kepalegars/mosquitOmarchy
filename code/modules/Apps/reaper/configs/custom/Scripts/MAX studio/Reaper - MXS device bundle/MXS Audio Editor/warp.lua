-- Onsets and beat markers in the Event view's strip under the header (lively editing):
-- no view to switch to.
--   an onset (blue triangle)   click: select it; drag: it becomes a beat marker, dragged as one;
--                              Alt+drag: move the onset itself; double-click: a marker there
--   a beat marker (yellow tab) drag: as REAPER's own mouse modifiers say for stretch markers
--                              (Preferences > Mouse modifiers > Media item stretch marker), read
--                              live, so the editor follows the user's REAPER; double-click:
--                              delete it; Ctrl+click: select more; Shift+click: select every
--                              marker from the one last clicked to it
--   empty strip                double-click: a marker there; click: nothing selected
--   Delete                     the selected markers and onsets go
-- A marker dragged where no marker stays on a side has the event's edge pinned there first
-- so only the stretches next to it change.
local r = reaper
local ui = require("ui")
local prefs = require("prefs")
local view = require("timeline")
local events = require("events")
local onsets = require("onsets")

local floor, max, min, abs = math.floor, math.max, math.min, math.abs
local px, rect = ui.px, ui.rect
local C, D, M = ui.C, ui.D, ui.M

local warp = {}

warp.STRIP = 14            -- the strip's height (unscaled)
local GRAB_PX = 4
local GAP = 0.001          -- the least take time between two markers
local DRAG_PX = 3

-- REAPER's stretch-marker drag behaviors by mouse modifier id (measured in REAPER 7: the
-- names set with SetMouseModifier and the ids GetMouseModifier gave back). "ignoring
-- selection/grouping" is the same here: the editor edits one event's markers at a time.
local BEHAVIOR = {
  [1] = { "move", true }, [2] = { "move", false }, [3] = { "move", true }, [4] = { "move", false },
  [5] = { "contents" }, [6] = { "contents" },
  [7] = { "pair", true }, [8] = { "pair", false }, [9] = { "pair", true }, [10] = { "pair", false },
  [11] = { "pair_contents" }, [12] = { "pair_contents" },
  [13] = { "ripple", true }, [14] = { "ripple", false }, [15] = { "ripple", true }, [16] = { "ripple", false },
  [17] = { "ripple_contents" }, [18] = { "ripple_contents" },
  [19] = { "keep_left", true }, [20] = { "keep_left", false }, [21] = { "keep_left", true }, [22] = { "keep_left", false },
  -- (rate envelope mode: REAPER bends the rates; here the marker moves preserving the left rate)
  [23] = { "keep_left", true }, [24] = { "keep_left", false }, [25] = { "keep_left", true }, [26] = { "keep_left", false },
}
local NAMES = { move = "move it, the audio with it", contents = "move the audio under it",
  pair = "move it and the next one together", pair_contents = "move the audio under it and the next one",
  ripple = "move it and every one after it", ripple_contents = "move the audio under it and every one after it",
  keep_left = "move it, the stretch before it keeping its speed" }

-- what a drag on a marker does with the modifiers held now: behavior, snaps
function warp.behavior()
  local flags = (M.shift and 1 or 0) | (M.ctrl and 2 or 0) | (M.alt and 4 or 0)
  local id = tonumber((r.GetMouseModifier("MM_CTX_ITEMSTRETCHMARKER", flags) or ""):match("^(%d+) m$") or "")
  local b = BEHAVIOR[id or 1] or BEHAVIOR[1]
  return b[1], b[2] == true
end

---------------------------------------------------------------------------
-- Selection: markers by take position, onsets by source time (indices change)
---------------------------------------------------------------------------

-- anchor: the marker last clicked, where a Shift+click range starts
local sel_markers, sel_onsets = {}, {}
local anchor
local function marker_selected(ev, m)
  for _, sel_marker in ipairs(sel_markers) do
    if sel_marker.item == ev.item and abs(sel_marker.pos - m.pos) < 1e-7 then return true end
  end
end
-- every marker of `ev` from the anchor to `m` (just `m` without an anchor in this event)
local function select_range(ev, mark)
  sel_markers, sel_onsets = {}, {}
  if not anchor or anchor.item ~= ev.item then
    sel_markers[1] = { item = ev.item, pos = mark.pos }
    anchor = { item = ev.item, pos = mark.pos }
    return
  end
  local lo, hi = min(anchor.pos, mark.pos), max(anchor.pos, mark.pos)
  for _, marker in ipairs(ev.markers) do
    if marker.pos >= lo - 1e-7 and marker.pos <= hi + 1e-7 then sel_markers[#sel_markers + 1] = { item = ev.item, pos = marker.pos } end
  end
end
local function onset_selected(ev, o)
  for _, sel_onset in ipairs(sel_onsets) do
    if sel_onset.item == ev.item and abs(sel_onset.src - o.src) < 1e-7 then return true end
  end
end
function warp.deselect() sel_markers, sel_onsets = {}, {} end

-- (the marker helpers the Stretch view shares)
local function marker_x(ev, m) return view.time_x(ev.pos + m.pos / ev.rate) end
local function index_of(ev, pos)
  for i, marker in ipairs(ev.markers) do
    if abs(marker.pos - pos) < 1e-7 then return i end
  end
end
-- a marker at take time `pos` playing source `src` (the source there now when nil); its index
local function add(ev, pos, src)
  if index_of(ev, pos) then return index_of(ev, pos) end
  events.add_marker(ev, pos, src or events.time_src(ev, ev.pos + pos / ev.rate))
  return index_of(ev, pos)
end
-- the event's edges pinned where no marker stays on a side of `pos`
local function pin_around(ev, pos)
  local left, right
  for _, marker in ipairs(ev.markers) do
    if marker.pos < pos - GAP then left = true elseif marker.pos > pos + GAP then right = true end
  end
  if not left then add(ev, 0) end
  if not right then add(ev, ev.len * ev.rate) end
end
-- each stretch's speed, where it isn't the source's own, along the bottom of y..y+h
local function rate_labels(ev, y, h)
  gfx.setfont(2)
  for k = 2, #ev.markers do
    local a, b = ev.markers[k - 1], ev.markers[k]
    local rate = (b.src - a.src) / (b.pos - a.pos) * ev.rate
    if abs(rate - 1) > 0.005 then
      local ax, bx = marker_x(ev, a), marker_x(ev, b)
      if bx - ax > px(40) then
        ui.text(string.format("×%.2f", rate), ax + px(4), y + h - px(18), bx - ax - px(8), px(14), C.faint, 4, 2)
      end
    end
  end
end
warp.marker_x, warp.index_of, warp.add, warp.pin_around, warp.rate_labels = marker_x, index_of, add, pin_around, rate_labels

-- what is under the mouse in the strip of `ev`: "marker", i | "onset", { t, o }
local function hit(ev)
  for i, marker in ipairs(ev.markers) do
    if abs(M.x - marker_x(ev, marker)) <= px(GRAB_PX) then return "marker", i end
  end
  for _, s in ipairs(onsets.times(ev, prefs.onset_threshold)) do
    if abs(M.x - view.time_x(s.t)) <= px(GRAB_PX) then return "onset", s end
  end
end

---------------------------------------------------------------------------
-- A marker drag
---------------------------------------------------------------------------

-- the markers the behavior moves (indices) and how: "pos" (with the audio) or "src" (the audio)
local function moving(ev, i, how)
  local n = #ev.markers
  if how == "pair" or how == "pair_contents" then
    local j = i < n and i + 1 or i - 1
    return j >= 1 and { min(i, j), max(i, j) } or { i }
  elseif how == "ripple" or how == "ripple_contents" then
    local t = {}
    for k = i, n do t[#t + 1] = k end
    return t
  end
  -- (the other selected markers of the event move along with a plain move)
  if how == "move" then
    local t = { i }
    for k, marker in ipairs(ev.markers) do
      if k ~= i and marker_selected(ev, marker) then t[#t + 1] = k end
    end
    table.sort(t)
    return t
  end
  return { i }
end

-- the first movement: edges pinned (for the behaviors that stretch), then what moves
local function prepare(gesture)
  local ev = gesture.ev
  local how = gesture.how
  if how == "move" or how == "pair" or how == "keep_left" then
    pin_around(ev, gesture.pos0)
  elseif how == "ripple" then
    local left = false
    for _, marker in ipairs(ev.markers) do
      if marker.pos < gesture.pos0 - GAP then left = true end
    end
    if not left then add(ev, 0) end
  end
  local i = index_of(ev, gesture.pos0)
  gesture.from = {}
  local index = moving(ev, i, how)
  local set = {}
  for _, k in ipairs(index) do
    local p = ev.markers[k].pos
    set[k] = true
    gesture.from[#gesture.from + 1] = { pos = p, src = ev.markers[k].src, now = p,
      anchor = anchor and anchor.item == ev.item and abs(anchor.pos - p) < 1e-7 }
  end
  gesture.still = {}
  for k, marker in ipairs(ev.markers) do
    if not set[k] then gesture.still[#gesture.still + 1] = { pos = marker.pos, src = marker.src } end
  end
  local left = nil
  for _, marker in ipairs(ev.markers) do
    if marker.pos < gesture.pos0 - GAP then left = marker end
  end
  gesture.left = left and { pos = left.pos, src = left.src }
end

local function apply(gesture)
  local ev = gesture.ev
  local how = gesture.how
  local contents = how == "contents" or how == "pair_contents" or how == "ripple_contents"
  if contents then
    -- the audio under the markers: their source moments change, the markers stay
    local ds = -(view.x_time(M.x) - view.x_time(gesture.x0)) * ev.rate
    for _, f in ipairs(gesture.from) do
      local i = index_of(ev, f.pos)
      if i then events.set_marker(ev, i, f.pos, f.src + ds) end
    end
  else
    local time = ev.pos + gesture.pos0 / ev.rate + view.x_time(M.x) - view.x_time(gesture.x0)
    if gesture.snaps then time = view.snap(time, false) end
    local delta = (time - ev.pos) * ev.rate - gesture.pos0
    -- none passes a marker that stays
    for _, moved in ipairs(gesture.from) do
      for _, other in ipairs(gesture.still) do
        if other.pos < moved.pos then
          delta = max(delta, other.pos + GAP - moved.pos)
        else
          delta = min(delta, other.pos - GAP - moved.pos)
        end
      end
    end
    for _, moved in ipairs(gesture.from) do
      local i = index_of(ev, moved.now)
      if i then
        local src = moved.src
        if how == "keep_left" and abs(moved.pos - gesture.pos0) < 1e-9 then
          -- the stretch before it keeps its speed: the audio at the marker follows
          if gesture.left then
            src = gesture.left.src + (moved.src - gesture.left.src) / (moved.pos - gesture.left.pos) * (moved.pos + delta - gesture.left.pos)
          else src = moved.src + delta end
        end
        events.set_marker(ev, i, moved.pos + delta, src)
        moved.now = moved.pos + delta
      end
    end
    sel_markers = {}
    for _, f in ipairs(gesture.from) do
      sel_markers[#sel_markers + 1] = { item = ev.item, pos = f.now }
      if f.anchor then anchor.pos = f.now end
    end
  end
  r.UpdateArrange()
end

---------------------------------------------------------------------------
-- Drawing
---------------------------------------------------------------------------

-- the strip of an event: its onsets, its markers (a tab each, a line through the waveform)
function warp.draw(ev, x, y, w, h, hot_kind, hot)
  local top = y + D.head
  local strip = px(warp.STRIP)
  local x0, x1 = max(view.x0, x), min(view.x0 + view.w, x + w)
  -- onsets: triangles in the strip; selected ones lit
  local size = px(4)
  for _, point in ipairs(onsets.times(ev, prefs.onset_threshold)) do
    local ox = floor(view.time_x(point.t))
    if ox >= x0 and ox <= x1 then
      local lit = onset_selected(ev, point.o) or (hot_kind == "onset" and hot and abs(hot.o.src - point.o.src) < 1e-9)
      ui.col(lit and C.accent or C.onset, lit and 1 or 0.9)
      gfx.triangle(ox - size, top + px(2), ox + size, top + px(2), ox, top + px(2) + size + 2)
      if lit then rect(ox, top + px(2), 1, h - D.head - px(2), C.accent, 0.5) end
    end
  end
  -- markers
  local ts = px(5)
  for i, mark in ipairs(ev.markers) do
    local mx = floor(marker_x(ev, mark))
    if mx >= x0 and mx <= x1 then
      local lit = marker_selected(ev, mark) or (hot_kind == "marker" and hot == i)
      local c = lit and C.accent or C.marker
      rect(mx, top + strip, 1, h - D.head - strip, c, lit and 0.9 or 0.6)
      ui.col(c)
      gfx.rect(mx - ts, top + px(1), 2 * ts + 1, strip - px(5), 1)
      gfx.triangle(mx - ts, top + strip - px(4), mx + ts, top + strip - px(4), mx, top + strip)
    end
  end
  rate_labels(ev, y, h)
end

---------------------------------------------------------------------------
-- Input
---------------------------------------------------------------------------

-- the mouse over the strip of `ev`: what's there (for drawing), and the status line
function warp.hover(ev)
  local kind, what = hit(ev)
  if kind == "marker" then
    local how, snaps = warp.behavior()
    ui.want_cursor("point")
    ui.status = "Beat marker: drag: " .. NAMES[how] .. (snaps and "" or " (off the grid)")
      .. " - as your REAPER's mouse modifiers - double-click: delete - Ctrl+click: select more - Shift+click: select up to it"
  elseif kind == "onset" then
    ui.want_cursor("point")
    ui.status = "Onset: click to select - drag: a beat marker there, moved - Alt+drag: move the onset - double-click: a marker"
  else
    ui.status = "Double-click: a beat marker here"
  end
  return kind, what
end

-- a press in the strip of `ev` (list: the events shown)
function warp.press(list, ev)
  local kind, what = hit(ev)
  if not ev.sel then events.select_only(list, { [ev] = true }) end
  if M.dbl then
    if kind == "marker" then
      events.edit("Delete beat marker", function() events.delete_marker(ev, what) end)
      sel_markers = {}
    else
      local pos = kind == "onset" and (what.t - ev.pos) * ev.rate or (view.x_time(M.x) - ev.pos) * ev.rate
      local src = kind == "onset" and what.o.src or nil
      events.edit("Add beat marker", function() add(ev, pos, src) end)
    end
    ui.active = { id = "swallow" }
    return
  end
  if kind == "marker" then
    local marker = ev.markers[what]
    if M.ctrl and not M.alt and not M.shift and marker_selected(ev, marker) then
      -- (Ctrl+click on a selected marker takes it from the selection)
      for k, sel_marker in ipairs(sel_markers) do
        if sel_marker.item == ev.item and abs(sel_marker.pos - marker.pos) < 1e-7 then
          table.remove(sel_markers, k)
          break
        end
      end
    elseif M.ctrl and not M.alt and not M.shift then
      sel_markers[#sel_markers + 1] = { item = ev.item, pos = marker.pos }
    elseif not M.shift and not marker_selected(ev, marker) then
      sel_markers, sel_onsets = { { item = ev.item, pos = marker.pos } }, {}
    end
    -- (a Shift press changes the selection on its release, if it didn't move)
    if not M.shift then anchor = { item = ev.item, pos = marker.pos } end
    local how, snaps = warp.behavior()
    ui.active = { id = "warp_marker", ev = ev, pos0 = marker.pos, x0 = M.x, how = how, snaps = snaps and prefs.snap, moved = false,
      extend = M.shift and not M.ctrl and not M.alt }
  elseif kind == "onset" then
    ui.active = { id = "warp_onset", ev = ev, s = what, x0 = M.x, fx = M.x - M.dx, alt = M.alt, ctrl = M.ctrl, moved = false }
  else
    warp.deselect()
    ui.active = { id = "swallow" }
  end
end

-- the drag, every frame while it lasts
function warp.drag(list, y, h)
  local gesture = ui.active
  if not gesture then return end
  if gesture.id == "warp_marker" then
    ui.want_cursor("marker")
    if not gesture.moved and abs(M.x - gesture.x0) >= DRAG_PX then
      gesture.moved = true
      local m = gesture.ev.markers[index_of(gesture.ev, gesture.pos0) or 0]
      if gesture.extend and m and not marker_selected(gesture.ev, m) then
        sel_markers, sel_onsets = { { item = gesture.ev.item, pos = m.pos } }, {}
        anchor = { item = gesture.ev.item, pos = m.pos }
      end
      prepare(gesture)
    end
    if gesture.moved and (M.lb or M.lrel) then apply(gesture) end
    if M.lrel and gesture.moved then
      events.commit("Beat marker: " .. NAMES[gesture.how])
    elseif M.lrel and gesture.extend then
      local m = gesture.ev.markers[index_of(gesture.ev, gesture.pos0) or 0]
      if m then select_range(gesture.ev, m) end
    end
  elseif gesture.id == "warp_onset" then
    ui.want_cursor("grab")
    local ev = gesture.ev
    if not gesture.moved and abs(M.x - gesture.x0) >= DRAG_PX then
      gesture.moved = true
      if not gesture.alt then
        -- it becomes a beat marker, which the drag then moves (as REAPER's modifiers say)
        local pos = (gesture.s.t - ev.pos) * ev.rate
        add(ev, pos, gesture.s.o.src)
        sel_markers, sel_onsets = { { item = ev.item, pos = pos } }, {}
        local how, snaps = warp.behavior()
        if how == "contents" or how == "pair_contents" or how == "ripple_contents" then how, snaps = "move", true end
        ui.active = { id = "warp_marker", ev = ev, pos0 = pos, x0 = gesture.x0, how = how, snaps = snaps and prefs.snap,
          moved = true, made = true }
        prepare(ui.active)
        apply(ui.active)
        return
      end
    end
    if gesture.alt then
      -- Alt: the onset itself moves (free: it marks the audio, not the grid; Shift: fine)
      if M.lb then gesture.fx = gesture.fx + M.dx * (M.shift and 0.1 or 1) end
      local time = max(ev.pos, min(ev.pos + ev.len, gesture.s.t + view.x_time(gesture.fx) - view.x_time(gesture.x0)))
      if gesture.moved then rect(floor(view.time_x(time)), y, 1, h, C.accent, 0.8) end
      if M.lrel and gesture.moved then
        local src = events.time_src(ev, time)
        local list_ = {}
        for _, o in ipairs(onsets.of(ev) or {}) do
          local c = { src = o.src, strength = o.strength, made = o.made }
          if abs(o.src - gesture.s.o.src) < 1e-9 then c.src, c.made = src, true end
          list_[#list_ + 1] = c
        end
        events.edit("Move onset", function() onsets.set(ev, list_) end)
        sel_onsets = { { item = ev.item, src = src } }
      end
    end
    if M.lrel and not gesture.moved then
      -- a click: the onset is selected (Ctrl: added)
      if not gesture.ctrl then sel_markers, sel_onsets = {}, {} end
      sel_onsets[#sel_onsets + 1] = { item = ev.item, src = gesture.s.o.src }
    end
  end
end

-- Delete: the selected markers and onsets; true when there were any
function warp.delete(list)
  if #sel_markers == 0 and #sel_onsets == 0 then return false end
  events.edit("Delete beat markers and onsets", function()
    for _, ev in ipairs(list) do
      for i = #ev.markers, 1, -1 do
        if marker_selected(ev, ev.markers[i]) then events.delete_marker(ev, i) end
      end
      local any = false
      for _, sel_onset in ipairs(sel_onsets) do
        if sel_onset.item == ev.item then any = true end
      end
      if any then
        local keep = {}
        for _, o in ipairs(onsets.of(ev) or {}) do
          if not onset_selected(ev, o) then keep[#keep + 1] = { src = o.src, strength = o.strength, made = o.made } end
        end
        onsets.set(ev, keep)
      end
    end
  end)
  warp.deselect()
  return true
end

return warp
