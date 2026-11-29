-- @description MXS Startup Actions: run several actions when REAPER starts
-- @author Max
-- @license MIT
-- @version 1.0.2
-- @about
--   SWS can run only one global startup action. Set THIS script as that action
--   (the "Set as SWS startup action" button does it for you) and list as many
--   actions as you like here.
--
--   * Run as the SWS startup action: runs every enabled action, in order (actions that can't be found are
--     skipped and listed in the ReaScript console). It counts as that call when it is the first run in this
--     REAPER session, it is the startup action, and nothing has been done yet (no undo history).
--   * Run by hand (e.g. from the action list): opens the editor.
--
--   The list is stored in <resource path>/Data/FX Startup Actions.txt (one action per line:
--   "1|<command id>|<name>", 1 = enabled, 0 = disabled).

local r = reaper
local TITLE = "MXS Startup Actions"
local EXT = "FXStartupActions"
local RES = r.GetResourcePath()
local LIST_FILE = RES .. "/Data/FX Startup Actions.txt"
local floor, max, min = math.floor, math.max, math.min

---------------------------------------------------------------------------
-- the list
---------------------------------------------------------------------------

local items = {}

-- a command number as the list keeps it: "_NAMED" for scripts and extensions, else the number
local function id_of(number)
  local named = r.ReverseNamedCommandLookup(number)
  return named and ("_" .. named) or tostring(number)
end
-- and back: the command number, or nil when REAPER doesn't know it
local function command(id)
  -- (a number too large to be a command, as a hand-edited list can hold, is no command)
  local number = tonumber(id)
  if number then number = math.tointeger(number) else number = r.NamedCommandLookup(id) end
  return number and number > 0 and number < 0x7FFFFFFF and number or nil
end

-- command id of another MXS script (registers it when needed): beside this one (ReaPack installs the suite
-- in a folder of its own), else in the Scripts folder
local HERE = debug.getinfo(1, "S").source:match("^@(.+)[/\\][^/\\]+$") or ""
local function script_id(name)
  local path
  for _, dir in ipairs({ HERE, RES .. "/Scripts" }) do
    if not path and r.file_exists(dir .. "/" .. name) then path = dir .. "/" .. name end
  end
  if not path then return nil end
  local id = r.AddRemoveReaScript(true, 0, path, true)
  if not id or id == 0 then return nil end
  return id_of(id)
end

-- a command ID as typed, made fit for the list: trimmed, a named one with its leading underscore. nil when it
-- can't be one (the list file keeps one action per line, its fields apart with "|")
local function typed_id(text)
  local id = text:match("^%s*(.-)%s*$")
  if id == "" or #id > 200 or id:find("[^%w_%.%-]") then return nil end
  if not tonumber(id) and id:sub(1, 1) ~= "_" then id = "_" .. id end
  return id
end

local function own_id()
  local _, _, _, cmd = r.get_action_context()
  return id_of(cmd)
end

local function action_name(id)
  local number = command(id)
  if not number then return nil end
  if r.APIExists("CF_GetCommandText") then
    local t = r.CF_GetCommandText(0, number)
    if t and t ~= "" then return t end
  end
  return nil
end

local function current_sws_startup()
  if r.APIExists("NF_GetGlobalStartupAction") then
    local ok, desc, id = r.NF_GetGlobalStartupAction()
    if ok and id and id ~= "" then
      -- named ids (scripts, extensions) always with the leading underscore
      if not tonumber(id) and id:sub(1, 1) ~= "_" then id = "_" .. id end
      return id
    end
  end
  local file = io.open(RES .. "/S&M.ini", "r")
  if not file then return nil end
  local id
  for line in file:lines() do
    local v = line:match("^GlobalStartupAction=(.*)$")
    if v and v ~= "" then id = v end
  end
  file:close()
  return id
end

local save_err      -- the last save failed: why (shown in the editor)

-- written to a temporary file first: the list file is replaced only once that worked (a failed save leaves
-- the old file as it was)
local function save()
  r.RecursiveCreateDirectory(RES .. "/Data", 0)
  local tmp, bak = LIST_FILE .. ".tmp", LIST_FILE .. ".bak"
  local file, err = io.open(tmp, "w")
  local ok = file ~= nil
  for _, item in ipairs(items) do
    if not ok then break end
    ok, err = file:write(item.on and "1" or "0", "|", item.id, "|", (item.name or ""):gsub("[\r\n|]", " "), "\n")
  end
  if file then
    local closed, cerr = file:close()
    if ok and not closed then ok, err = false, cerr end
  end
  -- (rename replaces the old file on Linux / macOS; on Windows it is moved aside first, and back on failure)
  if ok and not os.rename(tmp, LIST_FILE) then
    os.remove(bak)
    local moved = os.rename(LIST_FILE, bak)
    ok, err = os.rename(tmp, LIST_FILE)
    if ok then os.remove(bak) elseif moved then os.rename(bak, LIST_FILE) end
  end
  if not ok then os.remove(tmp) end
  save_err = not ok and ("Couldn't save the list: " .. tostring(err or "write failed")) or nil
  return not not ok
end

local function load()
  items = {}
  local file = io.open(LIST_FILE, "r")
  if file then
    for line in file:lines() do
      local on, id, name = line:match("^([01])|([^|]+)|(.*)$")
      if id then items[#items + 1] = { on = on == "1", id = id, name = name ~= "" and name or nil } end
    end
    file:close()
    return
  end
  -- first use: the current SWS startup action + the MXS Browser + the MXS Chain
  local me = own_id()
  local cur = current_sws_startup()
  if cur and cur ~= me then items[#items + 1] = { on = true, id = cur, name = action_name(cur) } end
  for _, s in ipairs({ { "MXS Browser.lua", "MXS Browser" }, { "MXS Chain.lua", "MXS Chain" } }) do
    local id = script_id(s[1])
    if id then items[#items + 1] = { on = true, id = id, name = s[2] } end
  end
  save()
end

-- runs the enabled actions; returns the ones that couldn't be found (skipped)
local function run_all()
  local skipped = {}
  for _, item in ipairs(items) do
    if item.on then
      local number = command(item.id)
      if number then
        r.Main_OnCommand(number, 0)
      else
        skipped[#skipped + 1] = (item.name or "?") .. " (" .. item.id .. ")"
      end
    end
  end
  return skipped
end

load()

-- run as SWS's startup action: the first run in this REAPER session, while it is the startup action and
-- nothing has been done yet (a run by hand later in a session opens the editor)
if r.GetExtState(EXT, "ran") == "" and current_sws_startup() == own_id() and not r.Undo_CanUndo2(0) then
  r.SetExtState(EXT, "ran", "1", false)
  local skipped = run_all()
  if #skipped > 0 then
    r.ShowConsoleMsg(TITLE .. ": skipped at startup (action not found):\n  " .. table.concat(skipped, "\n  ") .. "\n")
  end
  return
end
r.SetExtState(EXT, "ran", "1", false)   -- (the editor is open: later runs in this session are by hand too)

---------------------------------------------------------------------------
-- editor
---------------------------------------------------------------------------

local S = 1
local function px(v) return floor(v * S + 0.5) end
local function theme(key, def)
  local c = r.GetThemeColor(key, 0)
  if c == -1 then return def end
  local R, G, B = r.ColorFromNative(c)
  return { R / 255, G / 255, B / 255 }
end
local C = {}
local function load_theme()
  C.bg = theme("col_main_bg2", { 0.2, 0.2, 0.2 })
  C.text = theme("col_main_text2", { 0.9, 0.9, 0.9 })
  C.field = theme("col_main_editbk", { 0.12, 0.12, 0.12 })
  C.accent = theme("genlist_selbg", { 0.3, 0.5, 0.8 })
  -- the selected row's text: inverted against the selection (dark on a light one, light on a dark one)
  local la = 0.3 * C.accent[1] + 0.6 * C.accent[2] + 0.1 * C.accent[3]
  C.seltext = la > 0.5 and { 0.05, 0.05, 0.05 } or { 0.97, 0.97, 0.97 }
  C.seldim = la > 0.5 and { 0.25, 0.25, 0.25 } or { 0.8, 0.8, 0.8 }
  local l = 0.3 * C.bg[1] + 0.6 * C.bg[2] + 0.1 * C.bg[3]
  C.button = l < 0.5 and { C.bg[1] + 0.08, C.bg[2] + 0.08, C.bg[3] + 0.08 } or { C.bg[1] - 0.08, C.bg[2] - 0.08, C.bg[3] - 0.08 }
  C.hover = l < 0.5 and { C.bg[1] + 0.15, C.bg[2] + 0.15, C.bg[3] + 0.15 } or { C.bg[1] - 0.15, C.bg[2] - 0.15, C.bg[3] - 0.15 }
  C.dim = { (C.text[1] + C.bg[1]) / 2, (C.text[2] + C.bg[2]) / 2, (C.text[3] + C.bg[3]) / 2 }
  C.warn = { 0.95, 0.45, 0.35 }
  gfx.clear = floor(C.bg[1] * 255) + floor(C.bg[2] * 255) * 256 + floor(C.bg[3] * 255) * 65536
end
local function col(c) gfx.set(c[1], c[2], c[3], 1) end
local function txt(s, x, y, w, h, c, flags)
  col(c)
  gfx.x, gfx.y = x, y
  gfx.drawstr(s, flags or 4, x + w, y + h)
end

local M = { lb = false }
local sel = 1
local top = 1      -- the first row shown (the list scrolls: wheel, arrows, page up / down, home / end)
local status
local note        -- the result of the last "Run all"
local picking   -- action list prompt session

local function button(x, y, w, h, label, disabled)
  local hover = not disabled and gfx.mouse_x >= x and gfx.mouse_x < x + w and gfx.mouse_y >= y and gfx.mouse_y < y + h
  col(hover and C.hover or C.button)
  gfx.rect(x, y, w, h, 1)
  txt(label, x, y, w, h, disabled and C.dim or C.text, 5)
  return hover and M.press
end

local function set_as_startup()
  local me = own_id()
  if r.APIExists("NF_SetGlobalStartupAction") then
    if r.NF_SetGlobalStartupAction(me) then
      r.SetExtState(EXT, "ran", "1", false)   -- (set now: this session's list doesn't run on the next launch)
      r.MB("MXS Startup Actions is now the SWS global startup action.", TITLE, 0)
      return
    end
  end
  r.MB("Could not set it automatically (needs SWS 2.12+).\n\nUse \"SWS/S&M: Set global startup action\" and enter:\n" .. me,
    TITLE, 0)
end

local function draw()
  status = nil
  local W, H = gfx.w, gfx.h
  local pad, rh = px(10), px(22)
  gfx.setfont(1, "Sans", px(14))
  txt("Actions run at startup, from top to bottom:", pad, pad, W, rh, C.dim)
  local ly = pad + rh
  local lh = H - ly - px(80)
  col(C.field)
  gfx.rect(pad, ly, W - 2 * pad, lh, 1)
  local rows = max(1, floor(lh / rh))
  if M.wheel ~= 0 and gfx.mouse_y >= ly and gfx.mouse_y < ly + lh then top = top - (M.wheel > 0 and 1 or -1) * 3 end
  if M.follow then
    top = min(max(top, sel - rows + 1), sel)
    M.follow = false
  end
  top = max(1, min(top, #items - rows + 1))
  for i = top, min(#items, top + rows - 1) do
    local it = items[i]
    local y = ly + (i - top) * rh
    local over = gfx.mouse_x >= pad and gfx.mouse_x < W - pad and gfx.mouse_y >= y and gfx.mouse_y < y + rh
    if i == sel then
      col(C.accent)
      gfx.rect(pad, y, W - 2 * pad, rh, 1)
    end
    local on_sel = i == sel
    local tc, dc = on_sel and C.seltext or C.text, on_sel and C.seldim or C.dim
    -- enabled box
    col(tc)
    gfx.rect(pad + px(6), y + px(5), px(12), px(12), 0)
    if it.on then gfx.rect(pad + px(9), y + px(8), px(6), px(6), 1) end
    local found = command(it.id) ~= nil
    local name = (found and "" or "(not found) ") .. (it.name or action_name(it.id) or "")
    txt(name, pad + px(26), y, W - 2 * pad - px(200), rh, found and (it.on and tc or dc) or (on_sel and tc or C.warn))
    txt(it.id, W - pad - px(170), y, px(166), rh, dc, 6)
    if over and M.press then
      sel = i
      if gfx.mouse_x < pad + px(22) then
        it.on = not it.on
        save()
      end
    end
    if over then status = found and it.id or (it.id .. ": not found - skipped when the list runs") end
  end
  if #items > rows then
    -- where the shown rows are in the list
    local sh = max(px(10), floor(lh * rows / #items))
    col(C.dim)
    gfx.rect(W - pad - px(4), ly + floor((lh - sh) * (top - 1) / max(1, #items - rows)), px(3), sh, 1)
  end
  -- buttons
  local by = H - px(70)
  local bw = floor((W - 2 * pad - 5 * px(6)) / 6)
  local bx = pad
  local function nextb(label, disabled)
    local clicked = button(bx, by, bw, px(26), label, disabled)
    bx = bx + bw + px(6)
    return clicked
  end
  if nextb("Add…") then
    if r.APIExists("PromptForAction") then
      r.PromptForAction(1, 0, 0)
      picking = true
    else
      local ok, v = r.GetUserInputs(TITLE, 1, "Command ID (e.g. _RS... or 40001):,extrawidth=200", "")
      local id = ok and typed_id(v)
      if id then
        items[#items + 1] = { on = true, id = id, name = action_name(id) }
        save()
      elseif ok and v:find("%S") then
        r.MB("That is not a command ID. One looks like 40001 or _RS1a2b3c (Actions > Show action list, "
          .. "right-click an action > Copy selected action command ID).", TITLE, 0)
      end
    end
  end
  if nextb("Remove", not items[sel]) then
    table.remove(items, sel)
    sel = max(1, min(sel, #items))
    M.follow = true
    save()
  end
  if nextb("Up", sel <= 1) then
    items[sel], items[sel - 1] = items[sel - 1], items[sel]
    sel = sel - 1
    M.follow = true
    save()
  end
  if nextb("Down", sel >= #items) then
    items[sel], items[sel + 1] = items[sel + 1], items[sel]
    sel = sel + 1
    M.follow = true
    save()
  end
  if nextb("Run all") then
    local skipped = run_all()
    note = #skipped > 0 and ("Skipped (not found): " .. table.concat(skipped, ", ")) or "All enabled actions ran."
  end
  if nextb("Set as SWS startup action") then set_as_startup() end
  local cur = current_sws_startup()
  local me = own_id()
  txt(cur == me and "This script is the SWS startup action." or
    ("SWS startup action is currently: " .. (cur and (action_name(cur) or cur) or "none")),
    pad, H - px(36), W - 2 * pad, px(24), cur == me and C.text or C.dim)
  local line = save_err or status or note
  if line then txt(line, pad, H - px(18), W - 2 * pad, px(16), save_err and C.warn or C.dim) end
end

local function loop()
  local char = gfx.getchar()
  if char < 0 or char == 27 then
    gfx.quit()
    return
  end
  local lb = gfx.mouse_cap & 1 == 1
  M.press = lb and not M.lb
  M.lb = lb
  M.wheel = gfx.mouse_wheel
  gfx.mouse_wheel = 0
  if picking then
    local id = r.PromptForAction(0, 0, 0)
    if id > 0 then
      local sid = id_of(id)
      items[#items + 1] = { on = true, id = sid, name = action_name(sid) }
      save()
      sel = #items
      M.follow = true
    elseif id == -1 then
      picking = false
      r.PromptForAction(-1, 0, 0)
    end
  end
  -- up / down, page up / down, home / end: the selection (the list scrolls with it)
  local step = ({ [30064] = -1, [1685026670] = 1, [1885828464] = -10, [1885824110] = 10, [1752132965] = -1e9, [6647396] = 1e9 })[char]
  if step then
    sel = max(1, min(#items, sel + step))
    M.follow = true
  end
  draw()
  gfx.update()
  r.defer(loop)
end

r.atexit(function()
  if picking then r.PromptForAction(-1, 0, 0) end
end)
load_theme()
gfx.ext_retina = 1
gfx.init(TITLE, 640, 360)
S = (gfx.ext_retina and gfx.ext_retina > 0) and gfx.ext_retina or 1
loop()
