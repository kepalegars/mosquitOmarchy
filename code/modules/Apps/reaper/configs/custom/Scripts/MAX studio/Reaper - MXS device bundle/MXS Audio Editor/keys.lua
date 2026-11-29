-- Keyboard shortcuts. The defaults follow the MXS Piano Roll's (our own convention). Each can be changed: the keys are kept
-- in ExtState "keys" as in the Piano Roll ("id=Key;Key|id=Key"). A key the editor doesn't
-- use goes to REAPER (MXS Keys.lua, shared with the other tools), so REAPER's own
-- shortcuts -- Space, Ctrl+Z, Ctrl+C / X / V on the selected items -- keep working.
local r = reaper
local prefs = require("prefs")
local ui = require("ui")
local view = require("timeline")
local commands = require("commands")
local tools = require("tools")

local M = ui.M
local SCRIPT_DIR = debug.getinfo(1, "S").source:match("^@?(.*[/\\])[^/\\]+[/\\][^/\\]*$")
local Keys = dofile(SCRIPT_DIR .. "MXS Keys.lua")(M)

local keys = { note = nil, close = false }   -- close: the editor is to close (Escape)

-- { id, description, default keys, run(list) }; a one-element entry heads a group
local ACTIONS = {
  { "Editing" },
  { "delete", "Delete events", { "Delete", "Backspace" }, commands.delete },
  { "select_all", "Select all events", { "Ctrl+A" }, commands.select_all },
  { "select_joined", "Select everything joined (the Shift+Z range: to the clicked event, else to what is in view)", { "Shift+A" },
    commands.select_joined },
  { "deselect", "Deselect", {}, commands.deselect },
  { "close", "Close the editor", { "Escape" }, function() keys.close = true end },
  { "duplicate", "Duplicate (after the selection)", { "Ctrl+D" }, function() commands.native("duplicate") end },
  { "split", "Split at the edit cursor / the time selection", { "Ctrl+E" }, commands.split },
  { "mute", "Mute / unmute events", { "0", "Alt+M" }, commands.toggle_mute },
  { "reverse", "Reverse (REAPER's take reverse)", { "R" }, function() commands.native("reverse") end },
  { "fade_in_here", "Fade in to the edit cursor", { "Shift+7" }, commands.fade_in_to_cursor },
  { "start_here", "Event start to the edit cursor", { "Shift+8" }, commands.start_to_cursor },
  { "end_here", "Event end to the edit cursor", { "Shift+9" }, commands.end_to_cursor },
  { "fade_out_here", "Fade out from the edit cursor", { "Shift+0" }, commands.fade_out_from_cursor },
  { "Moving" },
  { "left", "Move events left one grid step", { "Left" }, function(l) commands.nudge(l, -1) end },
  { "right", "Move events right one grid step", { "Right" }, function(l) commands.nudge(l, 1) end },
  { "left_fine", "Move events left (fine)", { "Alt+Left" }, function(l) commands.nudge(l, -1, true) end },
  { "right_fine", "Move events right (fine)", { "Alt+Right" }, function(l) commands.nudge(l, 1, true) end },
  { "longer", "Lengthen events one grid step", { "Shift+Right" }, function(l) commands.resize(l, 1) end },
  { "shorter", "Shorten events one grid step", { "Shift+Left" }, function(l) commands.resize(l, -1) end },
  { "longer_fine", "Lengthen events (fine)", { "Alt+Shift+Right" }, function(l) commands.resize(l, 1, true) end },
  { "shorter_fine", "Shorten events (fine)", { "Alt+Shift+Left" }, function(l) commands.resize(l, -1, true) end },
  { "up", "Transpose up a semitone", { "Up" }, function(l) commands.transpose(l, 1) end },
  { "down", "Transpose down a semitone", { "Down" }, function(l) commands.transpose(l, -1) end },
  { "oct_up", "Transpose up an octave", { "Shift+Up" }, function(l) commands.transpose(l, 12) end },
  { "oct_down", "Transpose down an octave", { "Shift+Down" }, function(l) commands.transpose(l, -12) end },
  { "gain_up", "Gain +6 dB", { "Alt+Up" }, function(l) commands.gain(l, 6) end },
  { "gain_down", "Gain -6 dB", { "Alt+Down" }, function(l) commands.gain(l, -6) end },
  { "gain_up_fine", "Gain +1 dB", { "Alt+Shift+Up" }, function(l) commands.gain(l, 1) end },
  { "gain_down_fine", "Gain -1 dB", { "Alt+Shift+Down" }, function(l) commands.gain(l, -1) end },
  { "Selecting" },
  { "sel_next", "Select the next event", { "Ctrl+Alt+Right" }, function(l) commands.select_step(l, 1) end },
  { "sel_prev", "Select the previous event", { "Ctrl+Alt+Left" }, function(l) commands.select_step(l, -1) end },
  { "add_next", "Add the next event to the selection", { "Ctrl+Shift+Right" }, function(l) commands.select_step(l, 1, true) end },
  { "add_prev", "Add the previous event to the selection", { "Ctrl+Shift+Left" }, function(l) commands.select_step(l, -1, true) end },
  { "Chop (no keys by default)" },
  { "slice_onsets", "Slice at onsets", {}, function(l) commands.slice(l, "onsets") end },
  { "slice_markers", "Slice at beat markers", {}, function(l) commands.slice(l, "markers") end },
  { "slice_4", "Slice on the grid: 1/4", {}, function(l) commands.slice(l, "grid", 1) end },
  { "slice_8", "Slice on the grid: 1/8", {}, function(l) commands.slice(l, "grid", 0.5) end },
  { "slice_16", "Slice on the grid: 1/16", {}, function(l) commands.slice(l, "grid", 0.25) end },
  { "slice_32", "Slice on the grid: 1/32", {}, function(l) commands.slice(l, "grid", 0.125) end },
  { "slice_8t", "Slice on the grid: 1/8 triplet", {}, function(l) commands.slice(l, "grid", 0.5 * 2 / 3) end },
  { "slice_16t", "Slice on the grid: 1/16 triplet", {}, function(l) commands.slice(l, "grid", 0.25 * 2 / 3) end },
  { "onset_markers", "Beat markers at onsets", {}, function(l) require("onset_view").beat_markers(l, false) end },
  { "onset_quantize", "Quantize onsets to the grid (beat markers)", {}, function(l) require("onset_view").beat_markers(l, true) end },
  { "onset_redetect", "Find onsets again", {}, function(l) require("onset_view").redetect(l) end },
  { "chop_repeats", "Repeats…", {}, function(l) require("chop").repeats(l) end },
  { "chop_stutter", "Stutter at the edit cursor…", {}, function(l) require("chop").stutter(l) end },
  { "chop_shuffle", "Shuffle slices", {}, function(l) require("chop").shuffle(l) end },
  { "chop_chance", "Chance (mute some)…", {}, function(l) require("chop").chance(l) end },
  { "chop_random", "Randomize pitch / gain / reverse…", {}, function(l) require("chop").randomize(l) end },
  { "chop_spread", "Spread pitch / gain…", {}, function(l) require("chop").spread(l) end },
  { "chop_quantize", "Quantize slice starts", {}, function(l) require("chop").quantize(l) end },
  { "Modes" },
  { "draw", "Draw mode on / off (held: only while held)", { "B" }, tools.draw_key },
  -- (E is read while held; the press itself must not reach REAPER)
  { "split_hold", "Split: hold, then click an event", { "E" }, function() end },
  { "fades_sel", "Fades / crossfades in the razor area or time selection (your REAPER's Ctrl+Alt+F)", { "Ctrl+Alt+F" },
    commands.fade_selection },
  { "Tools (lively editing off)" },
  { "tool_pointer", "Pointer tool (held: only while held)", { "1" }, function() tools.key(1) end },
  { "tool_time", "Time selection tool (held: only while held)", { "2" }, function() tools.key(2) end },
  { "tool_pen", "Pen tool (held: only while held)", { "3" }, function() tools.key(3) end },
  { "tool_eraser", "Eraser tool (held: only while held)", { "4" }, function() tools.key(4) end },
  { "tool_knife", "Knife tool (held: only while held)", { "5" }, function() tools.key(5) end },
  { "jump_prev", "Edit cursor to the previous relevant place (event edges, fades, onsets, markers, points)", { "Ctrl+Left" },
    function(l) commands.jump(l, -1) end },
  { "jump_next", "Edit cursor to the next relevant place", { "Ctrl+Right" }, function(l) commands.jump(l, 1) end },
  { "View" },
  { "fit", "Fit the selected events (or all) into view", { "Z" }, commands.fit },
  { "fit_joined", "Fit the selected events and all joined to them (crossfaded, no gap)", { "Shift+Z" }, commands.fit_joined },
  { "grid_finer", "Grid: finer (adaptive: narrower)", { "Ctrl+1" }, function() view.grid_step(false) end },
  { "grid_coarser", "Grid: coarser (adaptive: wider)", { "Ctrl+2" }, function() view.grid_step(true) end },
  { "triplet", "Grid: triplet", { "Ctrl+3" }, function()
      prefs.set("grid_type", prefs.grid_type == "triplet" and "straight" or "triplet")
    end },
  { "snap", "Snap to grid on / off", { "Ctrl+4" }, function() prefs.set("snap", not prefs.snap) end },
  { "grid_adaptive", "Grid: adaptive / fixed", { "Ctrl+5" }, view.grid_toggle_adaptive },
}

local map = {}
local user = {}             -- the user's own keys, by action id
local function load()
  user, map = {}, {}
  for id, ks in r.GetExtState(prefs.SECTION, "keys"):gmatch("([%w_]+)=([^|]*)") do
    local t = {}
    for k in ks:gmatch("[^;]+") do t[#t + 1] = k end
    user[id] = t
  end
  for _, a in ipairs(ACTIONS) do
    if a[2] then
      for _, k in ipairs(user[a[1]] or a[3]) do map[k:lower()] = a end
    end
  end
end
load()

local VK_NAMES = {
  [46] = "Delete", [45] = "Insert", [36] = "Home", [35] = "End", [33] = "PageUp", [34] = "PageDown",
  [37] = "Left", [38] = "Up", [39] = "Right", [40] = "Down", [8] = "Backspace", [9] = "Tab", [13] = "Enter",
  [27] = "Escape", [32] = "Space", [186] = ";", [187] = "=", [188] = ",", [189] = "-", [190] = ".", [191] = "/",
  [192] = "`", [219] = "[", [220] = "\\", [221] = "]", [222] = "'",
}

-- the pressed key by its physical key (Shift+digit on any layout: the digit), as the Piano Roll reads it
local function vk_of(key)
  if key > 256 and key < 512 then key = key - 256 end           -- Alt+letter
  local vk = Keys.vk(Keys.normalize(key))
  local letter_or_digit = vk and ((vk >= 48 and vk <= 57) or (vk >= 65 and vk <= 90))
  if (M.shift or not vk) and not letter_or_digit and not Keys.special[key] and r.APIExists("JS_VKeys_GetState") then
    local st = r.JS_VKeys_GetState(0)
    if st and #st >= 222 then
      for k = 48, 57 do
        if st:byte(k) ~= 0 then return k end
      end
      for k = 186, 222 do
        if st:byte(k) ~= 0 and VK_NAMES[k] then return k end
      end
    end
  end
  return vk
end

-- "Ctrl+Alt+Shift+Key"
local function key_name(key)
  if key > 256 and key < 512 then M.alt = true end           -- Alt+letter arrives as letter + 256
  local vk = vk_of(key)
  if not vk then return nil end
  local name = VK_NAMES[vk]
  if not name then
    if (vk >= 48 and vk <= 57) or (vk >= 65 and vk <= 90) then
      name = string.char(vk)
    elseif vk >= 112 and vk <= 123 then
      name = "F" .. (vk - 111)
    else return nil end
  end
  return (M.ctrl and "Ctrl+" or "") .. (M.alt and "Alt+" or "") .. (M.shift and "Shift+" or "") .. name
end

---------------------------------------------------------------------------
-- The shortcuts page (the ≡ menu), as the Piano Roll's: every command and its keys, over the
-- whole window. Click a command's keys and press the new key; right-click: add another key,
-- clear, back to the default. A key belongs to one command (taken from the other, which is
-- said). Kept in ExtState "keys" ("id=Key;Key|id=Key").
---------------------------------------------------------------------------

keys.page = nil             -- { scroll, capture = id, add = bool } while open
local msg = nil             -- what the last change did ("Ctrl+E was taken from ...")
local by_id = {}
for _, a in ipairs(ACTIONS) do
  if a[2] then by_id[a[1]] = a end
end

local function save()
  local parts = {}
  for id, list in pairs(user) do parts[#parts + 1] = id .. "=" .. table.concat(list, ";") end
  table.sort(parts)
  r.SetExtState(prefs.SECTION, "keys", table.concat(parts, "|"), true)
  load()
end
local function keys_of(id) return user[id] or by_id[id][3] end
local function set(id, list)
  for _, k in ipairs(list) do
    local other = map[k:lower()]
    if other and other[1] ~= id then
      local left = {}
      for _, ok in ipairs(keys_of(other[1])) do
        if ok:lower() ~= k:lower() then left[#left + 1] = ok end
      end
      user[other[1]] = left
      msg = k .. " was taken from \"" .. other[2] .. "\""
    end
  end
  user[id] = list
  save()
end

function keys.edit_menu()
  keys.page = { scroll = 0 }
  msg = nil
end

local function page_key(key)
  local pg = keys.page
  if not pg.capture then
    if key == 27 then keys.page = nil end
    return
  end
  if key == 27 then
    pg.capture = nil
    return
  end
  local name = key_name(key)
  if not name then return end
  local list = {}
  if pg.add then
    for _, k in ipairs(keys_of(pg.capture)) do
      if k:lower() ~= name:lower() then list[#list + 1] = k end
    end
  end
  list[#list + 1] = name
  msg = nil
  set(pg.capture, list)
  pg.capture, pg.add = nil, nil
end

function keys.draw_page(W, H)
  local pg = keys.page
  local C, px, text = ui.C, ui.px, ui.text
  ui.rect(0, 0, W, H, C.bg)
  local top = px(40)
  ui.rect(0, 0, W, top, C.panel)
  text("Keyboard shortcuts", px(10), 0, px(300), top, C.text, 4, 3)
  if ui.button("kb:close", W - px(80), px(8), px(70), px(24), "Close", false) then
    keys.page = nil
    return
  end
  if ui.button("kb:reset", W - px(200), px(8), px(110), px(24), "Reset all", false) then
    if r.MB("Reset every shortcut to its default?", "MXS Audio Editor", 1) == 1 then
      user = {}
      save()
    end
  end
  local hint = pg.capture and ("Press the new shortcut for \"" .. by_id[pg.capture][2] .. "\"  (Esc: cancel)")
    or (msg or "Click a command's keys to change them - right-click: add a key, clear, default. Unused keys go to REAPER.")
  text(hint, px(320), 0, W - px(540), top, pg.capture and C.accent or C.faint, 4, 2)
  local rh = px(22)
  local y0 = top + px(6) - pg.scroll
  local y = y0
  local kx = math.max(px(330), math.floor(W * 0.45))
  for _, action in ipairs(ACTIONS) do
    if not action[2] then
      y = y + px(6)
      if y > top - rh and y < H then text(action[1], px(10), y, px(400), rh, C.accent, 4, 3) end
      y = y + rh
    else
      if y > top - rh and y < H then
        local hover = ui.inrect(M.x, M.y, 0, y, W, rh) and M.y > top
        if hover or pg.capture == action[1] then ui.rect(0, y, W, rh, C.panel) end
        text(action[2], px(20), y, kx - px(30), rh, C.text, 4, 2)
        local ks = keys_of(action[1])
        local shown = #ks > 0 and table.concat(ks, ",  ") or "-"
        if pg.capture == action[1] then shown = (pg.add and (shown .. ",  ") or "") .. "..." end
        ui.rrect(kx, y + px(2), W - kx - px(14), rh - px(4), px(3), pg.capture == action[1] and C.accent or C.field)
        text(shown, kx + px(6), y, W - kx - px(26), rh, pg.capture == action[1] and C.accent_text or C.text, 4, 2)
        local custom = user[action[1]] ~= nil
        if custom then text("changed", W - px(80), y, px(60), rh, C.faint, 6, 2) end
        if hover and M.lpress and not ui.active then
          ui.active = { id = "swallow" }
          pg.capture, pg.add = action[1], false
        end
        if hover and M.rpress and not ui.active then
          ui.active = { id = "swallow", button = "right" }
          local id = action[1]
          ui.menu({
            { "Add another key…", function() pg.capture, pg.add = id, true end },
            { (#ks == 0 and "#" or "") .. "Clear (no key)", function() set(id, {}) end },
            { (custom and "" or "#") .. "Back to the default (" .. (#action[3] > 0 and table.concat(action[3], ", ") or "none") .. ")",
              function()
                user[id] = nil
                save()
              end },
          })
        end
      end
      y = y + rh
    end
  end
  local most = math.max(0, (y - y0) - (H - top - px(10)))
  if M.wheel ~= 0 then pg.scroll = pg.scroll - M.wheel / 120 * rh * 3 end
  pg.scroll = math.max(0, math.min(most, pg.scroll))
end

-- a key press: the shortcuts page's while open, else the current view's (`shown.key`), else
-- the bound command on `list`, else REAPER
function keys.handle(code, list, shown)
  Keys.read_mods()
  if keys.page then
    page_key(code)
    return
  end
  local name = key_name(code)
  if name and shown and shown.key and shown.key(name, list) then
    keys.note = { text = name, t = r.time_precise() }
    return
  end
  local action = name and map[name:lower()]
  if action then
    action[4](list)
    keys.note = { text = name .. ": " .. action[2], t = r.time_precise() }
  else
    Keys.forward(Keys.normalize(code > 256 and code < 512 and code - 256 or code))
    if Keys.last then keys.note = Keys.last end
  end
end

return keys
