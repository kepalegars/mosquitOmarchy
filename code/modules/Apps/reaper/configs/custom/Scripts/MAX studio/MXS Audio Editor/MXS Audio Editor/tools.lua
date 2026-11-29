-- How the mouse edits. With lively editing (the ≡ menu), as the Piano Roll,
-- by keys and modifiers alone:
--   B          Draw mode (tap: on / off; held: only while held) -- the Pen
--   E, held    Split: click an event to cut it there (the Piano Roll's split key)
--   Alt        off the grid while dragging, everywhere; Shift: fine values
-- The time selection: drag in the ruler, or in the lower half of an event (Event view).
-- With lively editing off, a tool palette as well, on the top bar and keys 1-5
-- (holding the number: only while held): Pointer, Time selection, Pen, Eraser, Knife.
-- What a tool does is up to the view; the time selection and the split are here.
local r = reaper
local prefs = require("prefs")
local ui = require("ui")
local view = require("timeline")
local events = require("events")

local floor, max, min, abs = math.floor, math.max, math.min, math.abs
local px, rect = ui.px, ui.rect
local C, M = ui.C, ui.M

local tools = {}

tools.LIST = {
  { id = "pointer", name = "Pointer", key = "1" },
  { id = "time", name = "Time selection", key = "2" },
  { id = "pen", name = "Pen", key = "3" },
  { id = "eraser", name = "Eraser", key = "4" },
  { id = "knife", name = "Knife", key = "5" },
}

-- the palette's tool: every session starts with the Pointer
tools.tool = "pointer"

local HOLD = 0.35          -- a key held longer than this is momentary
local hold = nil           -- { vk, char, back = restores what was, t } while B or a number is held
local VK_B, VK_E = 66, 69

-- a key held down now (js_ReaScriptAPI reads the keyboard itself; else REAPER's own)
local function held(vk, char)
  if r.APIExists("JS_VKeys_GetState") then
    local st = r.JS_VKeys_GetState(0)
    if st and #st >= vk then return st:byte(vk) ~= 0 end
  end
  return gfx.getchar(char) > 0
end

tools.free = ui.free

-- the tool in use: "knife" while E is held, "pen" in Draw mode, else the palette's (with
-- lively editing off) or "pointer"
function tools.current()
  if tools.split_held then return "knife" end
  if prefs.draw then return "pen" end
  return prefs.lively and "pointer" or tools.tool
end

-- Draw mode on / off; tools.on_draw(on) (main's) then follows -- in the Event view it zooms
-- in to the samples, and back
function tools.set_draw(on)
  if prefs.draw == on then return end
  prefs.set("draw", on)
  if tools.on_draw then tools.on_draw(on) end
end

-- B was pressed (the keyboard repeating a held B is no new press)
function tools.draw_key()
  if hold and hold.vk == VK_B then return end
  local was = prefs.draw
  hold = { vk = VK_B, char = string.byte("b"), back = function() tools.set_draw(was) end, t = r.time_precise() }
  tools.set_draw(not prefs.draw)
end

-- the number `n` (1..5) was pressed: its tool (with lively editing off)
function tools.key(n)
  local tool_def = tools.LIST[n]
  if not tool_def or prefs.lively then return end
  if hold and hold.vk == 48 + n then return end
  local was = tools.tool
  if tool_def.id ~= was then hold = { vk = 48 + n, char = 48 + n, back = function() tools.tool = was end, t = r.time_precise() } end
  tools.tool = tool_def.id
  if prefs.draw then tools.set_draw(false) end
end

-- each frame: a held key let go after HOLD switches back; E is read
function tools.update()
  tools.split_held = held(VK_E, string.byte("e"))
  if not hold then return end
  if held(hold.vk, hold.char) then return end
  if r.time_precise() - hold.t >= HOLD then hold.back() end
  hold = nil
end

---------------------------------------------------------------------------
-- The palette (lively editing off): an icon each
---------------------------------------------------------------------------

local function icon(id, x, y, size, color)
  ui.col(color)
  local cx, cy = x + size / 2, y + size / 2
  local unit = size / 16
  if id == "pointer" then
    gfx.triangle(cx - 4 * unit, cy - 6 * unit, cx - 4 * unit, cy + 5 * unit, cx + 4 * unit, cy + 2 * unit)
    gfx.line(cx, cy + 2 * unit, cx + 2 * unit, cy + 6 * unit, 1)
  elseif id == "time" then
    gfx.rect(floor(cx), floor(cy - 6 * unit), 1, floor(12 * unit) + 1, 1)
    gfx.rect(floor(cx - 3 * unit), floor(cy - 6 * unit), floor(6 * unit) + 1, 1, 1)
    gfx.rect(floor(cx - 3 * unit), floor(cy + 6 * unit), floor(6 * unit) + 1, 1, 1)
  elseif id == "pen" then
    for k = 0, 1 do gfx.line(cx - 4 * unit + k, cy + 4 * unit, cx + 4 * unit + k, cy - 4 * unit, 1) end
    gfx.triangle(cx - 6 * unit, cy + 6 * unit, cx - 5 * unit, cy + 3 * unit, cx - 3 * unit, cy + 5 * unit)
  elseif id == "eraser" then
    gfx.triangle(cx - 6 * unit, cy + 2 * unit, cx - 1 * unit, cy - 3 * unit, cx + 2 * unit, cy, cx - 3 * unit, cy + 5 * unit)
    gfx.line(cx - 1 * unit, cy - 3 * unit, cx + 3 * unit, cy - 7 * unit, 1)
    gfx.line(cx + 3 * unit, cy - 7 * unit, cx + 6 * unit, cy - 4 * unit, 1)
    gfx.line(cx + 6 * unit, cy - 4 * unit, cx + 2 * unit, cy, 1)
    gfx.rect(floor(cx - 6 * unit), floor(cy + 6 * unit), floor(12 * unit), 1, 1)
  elseif id == "knife" then
    gfx.triangle(cx - 6 * unit, cy + 6 * unit, cx + 5 * unit, cy - 5 * unit, cx + 6 * unit, cy - 3 * unit, cx - 3 * unit, cy + 6 * unit)
  end
end

-- the tool buttons from x on the top bar; returns the x after them
function tools.toolbar(x, y, h)
  local cur = tools.current()
  for k, tool_def in ipairs(tools.LIST) do
    local on = cur == tool_def.id
    if ui.button("tool:" .. tool_def.id, x, y, h, h, "", on, tool_def.name .. " tool (" .. tool_def.key .. "; held: only while held)", { k == 1, k == #tools.LIST }) then
      tools.tool = tool_def.id
      if prefs.draw and tool_def.id ~= "pen" then tools.set_draw(false) end
    end
    icon(tool_def.id, x + px(2), y + px(2), h - px(4), on and C.accent_text or C.text)
    x = x + h + 1
  end
  return x
end

---------------------------------------------------------------------------
-- The time selection
---------------------------------------------------------------------------

function tools.time_selection()
  local ts, te = r.GetSet_LoopTimeRange(false, false, 0, 0, false)
  if te > ts then return ts, te end
end
function tools.clear_time_selection() r.GetSet_LoopTimeRange(true, false, 0, 0, false) end
-- a plain click: the time selection and the razor edit areas go (as REAPER's)
function tools.clear_selections()
  tools.clear_time_selection()
  local tr = events.track()
  if tr then
    local _, s = r.GetSetMediaTrackInfo_String(tr, "P_RAZOREDITS", "", false)
    if s and s ~= "" then r.Main_OnCommand(42406, 0) end      -- Razor edit: Clear all areas
  end
end

-- start a time selection drag here (the ruler, or the lower half of an event)
function tools.press_time()
  ui.active = { id = "time", t0 = view.snap(view.x_time(M.x), ui.free()), x0 = M.x, moved = false }
end

-- the event under the mouse
local function event_under(list)
  local time = view.x_time(M.x)
  for i = #list, 1, -1 do
    local ev = list[i]
    if time >= ev.pos and time < ev.pos + ev.len then return ev end
  end
end

-- before the view draws: the Time selection tool and the split (E held, or the Knife) take
-- the press
function tools.lane(list, y, h)
  local in_lane = not ui.active and ui.inrect(M.x, M.y, view.x0, y, view.w, h)
  local tool = tools.current()
  if in_lane and tool == "time" and M.lpress then tools.press_time() end
  if in_lane and tool == "knife" and M.lpress then
    local ev = event_under(list)
    if ev then
      local time = view.snap(view.x_time(M.x), ui.free())
      events.edit("Split event", function() events.split_item(ev.item, time) end)
    end
    ui.active = { id = "swallow" }
  end
end

-- after the view: the time selection over the lane, its drag, and the split's line
function tools.overlay(list, y, h)
  local ts, te = tools.time_selection()
  if ts then
    local a, b = max(view.x0, view.time_x(ts)), min(view.x0 + view.w, view.time_x(te))
    if b > a then
      rect(a, y, b - a, h, C.accent, 0.13)
      rect(floor(a), y, 1, h, C.accent, 0.6)
      rect(floor(b), y, 1, h, C.accent, 0.6)
    end
  end
  local gesture = ui.active
  if gesture and gesture.id == "time" then
    ui.want_cursor("time")
    if not gesture.moved and abs(M.x - gesture.x0) >= 3 then gesture.moved = true end
    if gesture.moved and M.lb then
      local time = view.snap(view.x_time(M.x), ui.free())
      r.GetSet_LoopTimeRange(true, false, min(gesture.t0, time), max(gesture.t0, time), false)
    end
    if M.lrel and not gesture.moved then
      -- a click: the edit cursor, and the selections go
      tools.clear_selections()
      r.SetEditCurPos(gesture.t0, false, false)
    end
  elseif not gesture and ui.inrect(M.x, M.y, view.x0, y, view.w, h) then
    local tool = tools.current()
    if tool == "knife" then
      if event_under(list) then
        rect(floor(view.time_x(view.snap(view.x_time(M.x), ui.free()))), y, 1, h, C.accent, 0.9)
      end
      ui.status = ui.hint("Split: click an event to cut it there (Alt: off the grid)")
    elseif tool == "time" then
      ui.want_cursor("time")
      ui.status = ui.hint("Time selection: drag to select (Alt: off the grid) - click: edit cursor")
    end
  end
end

return tools
