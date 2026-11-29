-- The horizontal axis: the view (in project quarter notes, so the grid stays regular
-- through tempo changes), the grid and snapping, zoom and scroll, and the ruler.
local r = reaper
local prefs = require("prefs")
local ui = require("ui")

local floor, max, min, log = math.floor, math.max, math.min, math.log
local px, rect, text = ui.px, ui.rect, ui.text
local C, M = ui.C, ui.M

local view = {
  qn0 = 0,       -- quarter note at the lane's left edge
  zoom = 40,     -- pixels per quarter note
  x0 = 0, w = 1, -- the lane's horizontal extent on screen
}

-- (at the closest a sample is tens of pixels wide: about 1.4 million pixels a
-- second at 44.1 kHz)
local MIN_ZOOM, MAX_ZOOM = 0.5, 1000000

function view.x(qn) return view.x0 + (qn - view.qn0) * view.zoom end
function view.qn(x) return view.qn0 + (x - view.x0) / view.zoom end
function view.time_x(t) return view.x(r.TimeMap2_timeToQN(0, t)) end
function view.x_time(x) return r.TimeMap2_QNToTime(0, view.qn(x)) end

-- zoom by `factor`, keeping what is under screen position `x` in place
function view.zoom_at(x, factor)
  local qn = view.qn(x)
  view.zoom = max(MIN_ZOOM, min(MAX_ZOOM, view.zoom * factor))
  view.qn0 = qn - (x - view.x0) / view.zoom
end

function view.scroll(pixels) view.qn0 = view.qn0 + pixels / view.zoom end

-- show project times t0..t1, with a little room either side
function view.fit(t0, t1)
  local q0, q1 = r.TimeMap2_timeToQN(0, t0), r.TimeMap2_timeToQN(0, t1)
  if q1 <= q0 then return end
  view.zoom = max(MIN_ZOOM, min(MAX_ZOOM, view.w / (q1 - q0) * 0.94))
  view.qn0 = q0 - (view.w / view.zoom - (q1 - q0)) / 2
end

-- keep project time t on screen (follow playback): page along when it leaves
function view.follow(time)
  local x = view.time_x(time)
  if x < view.x0 or x > view.x0 + view.w * 0.9 then view.qn0 = r.TimeMap2_timeToQN(0, time) - view.w * 0.05 / view.zoom end
end

---------------------------------------------------------------------------
-- Grid: fixed, or adaptive to the zoom, as in the MXS Piano Roll (after FeedTheCat's
-- "Adaptive grid", MIT): the coarsest power-of-two division of a bar whose lines stay at
-- least REAPER's minimum grid spacing ("projgridmin") times the chosen width apart.
---------------------------------------------------------------------------

local GRID_NAMES = { "Narrowest", "Narrow", "Medium", "Wide", "Widest" }
local gridmin

local function bar_qn(qn)
  local number, den = r.TimeMap_GetTimeSigAtTime(0, r.TimeMap2_QNToTime(0, qn))
  return (number and den and number > 0 and den > 0) and number * 4 / den or 4
end

function view.grid()
  local grid_len = prefs.grid
  if grid_len <= 0 then
    if not gridmin then
      local ok, v = r.get_config_var_string("projgridmin")
      gridmin = ok and tonumber(v) or 8
    end
    local k = 2 ^ (max(1, min(5, floor(prefs.grid_adapt))) - 1)
    local spacing = px(gridmin * k + k)
    local bar = bar_qn(view.qn0)
    local divs = 2 ^ floor(log(max(bar * view.zoom / spacing, 1e-6), 2))
    grid_len = max(1 / 128, min(64, bar / divs))
  end
  if prefs.grid_type == "triplet" then grid_len = grid_len * 2 / 3 end
  return grid_len
end

function view.grid_name()
  local g = view.grid()
  local name = g >= 4 and (floor(g / 4 + 0.5) .. " bar") or ("1/" .. floor(4 / g + 0.5))
  if prefs.grid <= 0 then name = name .. " (" .. GRID_NAMES[prefs.grid_adapt] .. ")" end
  return name
end

-- Ctrl+1 / Ctrl+2: finer / coarser (the adaptive grid: narrower / wider)
function view.grid_step(coarser)
  if prefs.grid <= 0 then
    prefs.set("grid_adapt", max(1, min(5, prefs.grid_adapt + (coarser and 1 or -1))))
  else
    local g = view.grid()
    if prefs.grid_type == "triplet" then g = g * 1.5 end
    prefs.set("grid", max(1 / 32, min(4, coarser and g * 2 or g / 2)))
  end
end

-- Ctrl+5: adaptive <-> fixed (the fixed grid is the one shown now)
function view.grid_toggle_adaptive()
  if prefs.grid <= 0 then
    local g = view.grid()
    if prefs.grid_type == "triplet" then g = g * 1.5 end
    prefs.set("grid", g)
  else
    prefs.set("grid", 0)
  end
end

-- a project time on the grid; `invert` flips the snap setting (Alt during a drag)
function view.snap(time, invert)
  if prefs.snap == (invert == true) then return time end
  local g = view.grid()
  return r.TimeMap2_QNToTime(0, floor(r.TimeMap2_timeToQN(0, time) / g + 0.5) * g)
end

---------------------------------------------------------------------------
-- Drawing
---------------------------------------------------------------------------

-- grid lines from screen x `from` to `to` (default: the lane), in `line` and, on a bar's
-- first beat, `bar` (default: the lane's colors)
function view.draw_grid(y, h, from, to, line, bar)
  from, to = max(view.x0, from or view.x0), min(view.x0 + view.w, to or view.x0 + view.w)
  -- a fixed grid zoomed far out: every second line, every fourth, ... until they are apart
  local grid_len = view.grid()
  while grid_len * view.zoom < px(4) do grid_len = grid_len * 2 end
  local q, qe = floor(view.qn(from) / grid_len) * grid_len, view.qn(to)
  while q <= qe do
    local x = floor(view.x(q))
    if x >= from and x < to then
      local beat_in_bar = r.TimeMap2_timeToBeats(0, r.TimeMap2_QNToTime(0, q))
      rect(x, y, 1, h, beat_in_bar < 1e-6 and (bar or C.grid_bar) or (line or C.grid))
    end
    q = q + grid_len
  end
end

-- the ruler: bar numbers, the time selection; a click moves the edit cursor, a drag selects time
function view.draw_ruler(y, h)
  rect(view.x0, y, view.w, h, C.panel)
  rect(view.x0, y + h - 1, view.w, 1, C.border)
  local ts, te = r.GetSet_LoopTimeRange(false, false, 0, 0, false)
  if te > ts then
    local xs, xe = max(view.x0, view.time_x(ts)), min(view.x0 + view.w, view.time_x(te))
    if xe > xs then rect(xs, y, xe - xs, h - 1, C.accent, 0.3) end
  end
  -- one label per bar, thinned out when bars get narrow; with room, each beat too ("5.2")
  local t0 = view.x_time(view.x0)
  local _, m0 = r.TimeMap2_timeToBeats(0, t0)
  local t_end = view.x_time(view.x0 + view.w)
  gfx.setfont(2)
  -- bars too narrow for a label each: every 2nd, 4th, 8th ... bar is labeled and ticked
  local bar_w = view.time_x(r.TimeMap2_beatsToTime(0, 0, m0 + 1)) - view.time_x(r.TimeMap2_beatsToTime(0, 0, m0))
  local every = 1
  while bar_w * every < gfx.measurestr(tostring(m0 + 1) .. "0") + px(10) do every = every * 2 end
  local measure = m0
  while true do
    local time = r.TimeMap2_beatsToTime(0, 0, measure)
    if time > t_end then break end
    local x = floor(view.time_x(time))
    if x >= view.x0 and measure % every == 0 then
      rect(x, y + px(9), 1, h - px(9), C.faint)
      text(tostring(measure + 1), x + px(3), y, px(40), h - px(4), C.text, 4, 2)
    end
    local number = r.TimeMap_GetTimeSigAtTime(0, time)
    local beat_w = view.time_x(r.TimeMap2_beatsToTime(0, 1, measure)) - view.time_x(time)
    if beat_w >= px(36) then
      for beat = 1, (number or 4) - 1 do
        local bx = floor(view.time_x(r.TimeMap2_beatsToTime(0, beat, measure)))
        if bx >= view.x0 and bx <= view.x0 + view.w then
          rect(bx, y + px(14), 1, h - px(14), C.faint, 0.6)
          text((measure + 1) .. "." .. (beat + 1), bx + px(3), y, px(40), h - px(4), C.faint, 4, 2)
        end
      end
    end
    measure = measure + 1
  end
  local hover = ui.inrect(M.x, M.y, view.x0, y, view.w, h)
  if hover then ui.status = ui.hint("Click: the edit cursor - drag: a time selection (Alt: off the grid)") end
  if hover and M.lpress and not ui.active then
    ui.active = { id = "ruler", x0 = M.x, t0 = view.snap(view.x_time(M.x), ui.free()) }
  end
  local gesture = ui.active
  if gesture and gesture.id == "ruler" then
    if not gesture.moved and math.abs(M.x - gesture.x0) >= 3 then gesture.moved = true end
    local time = view.snap(view.x_time(M.x), ui.free())
    if gesture.moved and M.lb then
      r.GetSet_LoopTimeRange(true, false, min(gesture.t0, time), max(gesture.t0, time), false)
    elseif M.lrel and not gesture.moved then
      r.GetSet_LoopTimeRange(true, false, 0, 0, false)
      r.SetEditCurPos(gesture.t0, false, false)
    end
  end
end

-- a time ruler (minutes:seconds) along the bottom of the lane; its step widens with the zoom
local TIME_STEPS = { 0.01, 0.02, 0.05, 0.1, 0.25, 0.5, 1, 2, 5, 10, 15, 30, 60, 120, 300, 600 }
function view.draw_time_ruler(y, h)
  rect(view.x0, y, view.w, h, C.panel)
  rect(view.x0, y, view.w, 1, C.border)
  local t0, t1 = view.x_time(view.x0), view.x_time(view.x0 + view.w)
  local per_px = (t1 - t0) / view.w
  local step = TIME_STEPS[#TIME_STEPS]
  for _, st in ipairs(TIME_STEPS) do
    if st / per_px >= px(70) then
      step = st
      break
    end
  end
  gfx.setfont(2)
  -- (each tick from its own count of steps, labeled in whole hundredths: summed steps drift, and
  -- 59.999 s read "0:60.00")
  for k = math.ceil(t0 / step), math.floor(t1 / step) do
    local time = k * step
    local x = floor(view.time_x(time))
    rect(x, y + 1, 1, px(4), C.faint)
    local cs = floor(time * 100 + 0.5)
    local label = step >= 1 and string.format("%d:%02d", cs // 6000, cs % 6000 // 100)
      or string.format("%d:%05.2f", cs // 6000, cs % 6000 / 100)
    text(label, x + px(3), y + 1, px(70), h - 1, C.faint, 4, 2)
  end
end

return view
