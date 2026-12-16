-- @description MXS Browser
-- @version 1.0.21
-- @author Max.Studio and my friend Claude
-- @license GPL-3.0-only
-- @about
--   Dockable browser, categories and sample preview
--   waveform, transport, volume, pitch, rate, pitch lock, tempo match
--
--   Sources: REAPER's plug-in caches (VST, VST3, CLAP, JS), the FX browser's
--   folders (Favorites etc.), FX chains, track templates, the Media Explorer
--   databases (with their BPM / key metadata) and folders you add.
--
--   Credits: the pitch detection (zero-crossing "FTC" and FFT algorithms, file
--   name / metadata parsing) and tuner behavior are adapted from "MX Tuner"
--   by Ilias-Timon Poulakis (FeedTheCat), MIT licensed; its notice is below.
--   Unified search for FX, chains and templates is inspired by "Quick Adder 2"
--   by Neutronic, GNU GPL v3. The full license is in MXS licenses/GPL-3.0.txt.
--
--   Requires: SWS (preview), js_ReaScriptAPI (folder dialog, drag & drop).
--
--   Mouse:  click = select (and preview), double-click / Enter = load,
--           drag onto a track / the arrange / the MXS Chain = insert there
--   Waveform: click = play from there, drag = take a part out, right-drag = select a part,
--           wheel / Ctrl+Left/Right = move the selection along (and play it), Ctrl+wheel = zoom
--   Keys:   up/down = select, Enter on a folder = open / close it, Alt+up/down = the sidebar's entries,
--           left/right = fold/unfold or jump between transients,
--           Ctrl+Left = skip one transient backward during preview, Enter = load,
--           type anywhere to search, Esc = clear search, space = preview

--[=[
MX Tuner license notice (for the adapted pitch-detection and tuner portions):

MIT License

Copyright (c) 2020 iliaspoulakis

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
]=]

local r = reaper
local TITLE = "MXS Browser"
local EXT = "FXDeviceBrowser"
local RACK = "FXDeviceRack"   -- the Rack's ExtState section (shared settings, insert / drop requests)

local floor, ceil, max, min, abs = math.floor, math.ceil, math.max, math.min, math.abs
local function clamp(v, lo, hi) return v < lo and lo or (v > hi and hi or v) end

local OS = r.GetOS()
local IS_WIN = OS:match("Win") ~= nil
local IS_MAC = OS:match("OSX") ~= nil or OS:match("mac") ~= nil
local SEP = IS_WIN and "\\" or "/"
local HAS_SWS = r.APIExists("CF_CreatePreview")
local HAS_JS = r.APIExists("JS_Window_FromPoint")
local RES = r.GetResourcePath()
local SCRIPT_DIR = debug.getinfo(1, "S").source:match("^@(.+)[/\\][^/\\]+$") or ""
-- the look shared with the Rack, the Piano Roll and the Audio Editor (MXS UI.lua)
local U = dofile(SCRIPT_DIR .. "/MXS UI.lua")
-- (an older MXS package copied over this one brings an older MXS UI.lua: said plainly, not as a nil call later)
if (U.API or 1) < 5 then
  error("MXS Browser needs a newer MXS UI.lua than the one beside it: an older MXS package was installed over it. "
    .. "Install the newest MXS package again.", 0)
end
local Modal = U.Modal
local DeviceAPI = U.device_api(SCRIPT_DIR)

-- the Chain, where the Browser starts it from: its devices need it, so they are listed only when it is there
local NEEDS_CHAIN = "needs the MXS Chain (MXS Chain.lua is not installed beside the Browser or in REAPER's Scripts folder)"
local function chain_installed() return U.sibling("MXS Chain.lua") ~= nil end

local FONT = U.font(EXT)      -- (the fc-list result kept)

------------------------------------------------------------------
-- Settings
------------------------------------------------------------------

local function ext_get(k, default)
  local v = r.GetExtState(EXT, k)
  if v == "" then return default end
  if type(default) == "boolean" then return v == "1" end
  if type(default) == "number" then return tonumber(v) or default end
  return v
end

local cfg = {
  side_w = ext_get("side_w", 170),
  autoplay = ext_get("autoplay", true),
  loop = ext_get("loop", false),
  vol_db = ext_get("vol_db", -6),
  pitch = ext_get("pitch", 0),
  rate = ext_get("rate", 1),
  ppitch = ext_get("ppitch", true),           -- pitch lock
  sync = ext_get("sync", false),              -- tempo match
  sync_mult = ext_get("sync_mult", 1),        -- 1, 2 or 0.5
  sub = ext_get("sub", true),                 -- search subfolders
  through_track = ext_get("through_track", false),
  format_order = ext_get("format_order", "CLAP,VST3,VST"),  -- a plug-in in several formats: this one first
  midi_preview = ext_get("midi_preview", "armed"),     -- MIDI files: "armed" (an armed MIDI track, else a sine) or "sine"
  insert_settings = ext_get("insert_settings", true),
  key_restart = ext_get("key_restart", false),  -- a key clicked while the preview plays starts it again too
  in_time = ext_get("in_time", true),           -- while the project plays: a synced loop starts in time with the bar
  pitch_mode = ext_get("pitch_mode", 3),      -- 1 free, 2 quarter, 3 semitone
  rate_mode = ext_get("rate_mode", 0),        -- 1 = transpose by rate
  algo = ext_get("algo", 2),                  -- 1 FTC, 2 FFT
  algo_window = ext_get("algo_window", 1),    -- seconds
  parse_meta = ext_get("parse_meta", true),
  parse_name = ext_get("parse_name", true),
  places = ext_get("places", ""),             -- folders, "|"-separated
  scale = ext_get("scale", 100),
  dim_played = ext_get("dim_played", true),
  align = ext_get("align", true),             -- snap offset at marker
  tr_amt = ext_get("tr_amt", 50),             -- transient sensitivity
  scripts_in_all = ext_get("scripts_in_all", true),
  tempo_prompt = ext_get("tempo_prompt", false),
  stretch = ext_get("stretch", -1),           -- I_PITCHMODE; -1 default
  played_scope = ext_get("played_scope", "project"), -- global / project / session / search
  filters_open = ext_get("filters_open", false),     -- the search filters' panel (its header always shows)
  index = ext_get("index", true),                    -- the places listed in the background, for searching
  stop_on_leave = ext_get("stop_on_leave", true),    -- a click outside the browser stops the sample's preview
}

local function save_cfg(k)
  local v = cfg[k]
  if type(v) == "boolean" then v = v and "1" or "0" end
  r.SetExtState(EXT, k, tostring(v), true)
end
-- for buttons and menus: a setting switched on / off (then after()), and a menu item that sets one to v
local function toggle(k, after)
  return function()
  cfg[k] = not cfg[k]
  save_cfg(k)
  if after then after() end
end
end
local function choice(label, k, v)
  return { label, function()
  cfg[k] = v
  save_cfg(k)
end, checked = cfg[k] == v }
end

---------------------------------------------------------------------------
-- Metrics & theme (the Rack's look)
---------------------------------------------------------------------------

local S = 1
local D = {}
local function px(v) return floor(v * S + 0.5) end

local function update_metrics()
  D.row = px(19)
  D.search = px(24)
  D.pad = px(6)
  D.ind = px(14)
  gfx.setfont(1, FONT, px(13))
  gfx.setfont(2, FONT, px(11))
  gfx.setfont(3, FONT, px(13), string.byte("b"))
end

local C = {}

local theme_rgb, mix, lum, shade, themed = U.theme_rgb, U.mix, U.lum, U.shade, U.themed

local function load_theme()
  local bg = U.palette(C)
  gfx.clear = floor(bg[1] * 255) + floor(bg[2] * 255) * 256 + floor(bg[3] * 255) * 65536
end

local col, rect, inrect, rrect, rframe, fit, text = U.col, U.rect, U.inrect, U.rrect, U.rframe, U.fit, U.text

----------------------------------------------------------------------
-- Mouse / widgets
----------------------------------------------------------------------

local M = { x = 0, y = 0, lb = false, rb = false, last_click = 0, lcx = 0, lcy = 0 }
-- UI interaction state; only status and menu requests reset each frame.
local UI = { active = nil, status = nil, menu_req = nil, flash = nil, had_focus = false }

-- (U.read_mouse: the click clock)
local function update_mouse()
  local cap = gfx.mouse_cap
  -- The browser loses window focus while a row is dragged over the arrange or another window.
  -- Keep tracking the physical buttons globally so the release commits the outside drop.
  if UI.active and UI.active.row and UI.active.drag and r.APIExists("JS_Mouse_GetState") then
    local outside = gfx.mouse_x < 0 or gfx.mouse_y < 0 or gfx.mouse_x >= gfx.w or gfx.mouse_y >= gfx.h
    if outside then
      local state = r.JS_Mouse_GetState(3) or 0
      cap = (cap & ~3) | (state & 3)
    end
  end
  if UI.active and UI.active.field and r.APIExists("JS_Mouse_GetState") then
    -- A fast move can briefly leave the gfx window before the pointer is
    -- recentered. Keep the held drag alive using the physical button state.
    cap = cap | ((r.JS_Mouse_GetState(1 | 4 | 8 | 16) or 0) & (1 | 4 | 8 | 16))
  end
  U.read_mouse(M, cap)
  if UI.active and UI.active.field and UI.field_delta then
    local field_dy = UI.field_delta()
    if field_dy then M.dy = field_dy end
  end
end

local function button(id, x, y, w, h, label, on, disabled, on_col)
  local hover = not disabled and inrect(M.x, M.y, x, y, w, h) and (not UI.active or UI.active.id == id)
  if hover and M.lpress and not UI.active then UI.active = { id = id } end
  rrect(x, y, w, h, px(3), on and (on_col or C.accent) or (hover and C.button_hover or C.button))
  text(label, x, y, w, h, disabled and C.faint or (on and C.accent_text or C.text), 5, 2)
  return hover and M.lrel and UI.active and UI.active.id == id, hover
end

-- drag; dbl-click reset; right-click types
local function field(id, x, y, w, h, label, value, fmt, step, lo, hi, reset, setter, tip)
  local hover = inrect(M.x, M.y, x, y, w, h) and (not UI.active or UI.active.id == id)
  if hover and M.lpress and not UI.active then
    if M.dbl then
      setter(reset)
      UI.active = { id = "swallow" }
    else
      UI.active = { id = id, field = true, v = value, shown = value }
      if UI.begin_field_drag then UI.begin_field_drag() end
    end
  end
  if UI.active and UI.active.id == id and M.lb then
    local drag = UI.active
    if M.dy ~= 0 then
      drag.v = clamp(drag.v - M.dy * step * (M.shift and 0.1 or 1) * (M.ctrl and 0.1 or 1), lo, hi)
      drag.moved = true
    end
    local shown = id == "ppitch" and not (M.alt or M.shift or M.ctrl) and floor(drag.v + 0.5) or drag.v
    if drag.moved and shown ~= drag.shown then
      drag.shown = shown
      setter(shown)
    end
  end
  if hover and M.rpress and not UI.active then
    local ok, v = Modal.inputs(label, 1, label .. ":", fmt(value))
    v = ok and tonumber((v:gsub("[^%d%.%-]", "")))
    if v then setter(clamp(v, lo, hi)) end
    UI.active = { id = "swallow" }
  end
  rrect(x, y, w, h, px(2), (hover or (UI.active and UI.active.id == id)) and mix(C.field, C.text, 0.08) or C.field)
  text(fmt(value), x + px(2), y, w - px(4), h, C.field_text, 5, 2)
  if hover then UI.status = tip or (label .. " (drag, double-click resets, right-click types a value)") end
  return hover
end

---------------------------------------------------------------------------
-- Data: plug-ins, FX folders, FX chains, track templates, media databases
---------------------------------------------------------------------------

-- "Synth (Vendor) (64 out)" -> "Synth (Vendor)"
local function strip_io(s)
  return (s:gsub("%s*%(%d+%s*out%)%s*$", ""):gsub("%s*%(%d+%->%d+ch%)%s*$", ""):gsub("%s*%(%d+ch%)%s*$", "")
    :gsub("%s*%(mono%)%s*$", ""))
end
local function clean_name(s)
  local t = strip_io(s):gsub("^%u%w*:%s*", "", 1):gsub("%s*%b()%s*$", "", 1)
  return t ~= "" and t or s
end
local function vendor_of(s) return strip_io(s):match("%(([^()]*)%)%s*$") or "Other" end

local function read_lines(path)
  local file = io.open(path, "r")
  if not file then return function() return nil end, function() end end
  local function close()
    if file then
      file:close()
      file = nil
    end
  end
  local function next_line()
    if not file then return nil end
    local l = file:read("*l")
    if not l then
      close()
      return nil
    end
    return (l:gsub("\r$", ""))
  end
  return next_line, close
end

--text, or nil + why

local function read_file(path)
  local file, _, code = io.open(path, "rb")
  if not file then return nil, code == 2 and "missing" or "unreadable" end
  local s = file:read("*a")
  file:close()
  if not s then return nil, "unreadable" end
  return s
end

-- temp file, checked; old kept as .bak
local function write_file_safe(path, content)
  local tmp = path .. ".fxdb-tmp"
  local file = io.open(tmp, "wb")
  if not file then return false end
  local ok = file:write(content)
  file:close()
  if not ok or read_file(tmp) ~= content then
    os.remove(tmp)
    return false
  end
  local old = read_file(path)
  if old then
    local b = io.open(path .. ".bak", "wb")
    if b then
      b:write(old)
      b:close()
    end
  end
  if os.rename(tmp, path) then return true end
  -- (Windows can't rename onto an existing file)
  os.remove(path)
  if os.rename(tmp, path) then return true end
  if old then
    local back = io.open(path, "wb")
    if back then
      back:write(old)
      back:close()
    end
  end
  os.remove(tmp)
  return false
end

local Data = {}
Data.sample_favorites = {}
Data.favorite_set = {}
function Data.load_sample_favorites()
  Data.sample_favorites, Data.favorite_set = {}, {}
  for path in r.GetExtState(EXT, "sample_favorites"):gmatch("[^\n]+") do
    if not Data.favorite_set[path] then
      Data.sample_favorites[#Data.sample_favorites + 1] = path
      Data.favorite_set[path] = true
    end
  end
end
function Data.toggle_sample_favorite(path)
  if Data.favorite_set[path] then
    for i, sample_favorite in ipairs(Data.sample_favorites) do
      if sample_favorite == path then
        table.remove(Data.sample_favorites, i)
        break
      end
    end
  else
    Data.sample_favorites[#Data.sample_favorites + 1] = path
  end
  Data.favorite_set[path] = not Data.favorite_set[path]
  r.SetExtState(EXT, "sample_favorites", table.concat(Data.sample_favorites, "\n"), true)
end

-- Hidden: plug-ins, scripts and files left out of every list, search and collection until they are
-- unhidden (the Hidden collection shows them). A plug-in by the name REAPER adds it by, else by path.
Data.hidden, Data.hidden_list, Data.hidden_ver = {}, {}, 0
function Data.hide_key(item)
  if not item then return nil end
  if item.add then return "fx:" .. item.add end
  if item.path then return "file:" .. item.path end
end
function Data.is_hidden(item)
  local k = Data.hide_key(item)
  return k ~= nil and Data.hidden[k] == true
end
function Data.load_hidden()
  Data.hidden, Data.hidden_list = {}, {}
  for k in r.GetExtState(EXT, "hidden"):gmatch("[^\n]+") do
    if not Data.hidden[k] then
      Data.hidden[k] = true
      Data.hidden_list[#Data.hidden_list + 1] = k
    end
  end
  Data.hidden_ver = Data.hidden_ver + 1
end
function Data.set_hidden(item, on)
  local k = Data.hide_key(item)
  if not k or (Data.hidden[k] == true) == on then return end
  if on then
    Data.hidden_list[#Data.hidden_list + 1] = k
  else
    for i, q in ipairs(Data.hidden_list) do
      if q == k then
        table.remove(Data.hidden_list, i)
        break
      end
    end
  end
  Data.hidden[k] = on or nil
  r.SetExtState(EXT, "hidden", table.concat(Data.hidden_list, "\n"), true)
  Data.hidden_ver = Data.hidden_ver + 1
end

local function collect_vst_plugins(list, by_key)
  for _, fn in ipairs({ "reaper-vstplugins64.ini", "reaper-vstplugins.ini", "reaper-vstplugins_arm64.ini" }) do
    for line in read_lines(RES .. SEP .. fn) do
      local k, v = line:match("^([^=%[]+)=(.*)$")
      local nm = v and v:match("^[^,]*,[^,]*,(.*)$")
      if k and nm and nm ~= "" and not nm:find("<SHELL>", 1, true) then
        local inst = nm:find("!!!VSTi", 1, true) ~= nil
        nm = nm:gsub("!!!.*$", "")
        local typ = k:lower():match("%.vst3$") and "VST3" or "VST"
        local p = { name = clean_name("X: " .. nm), full = nm, typ = typ, inst = inst, vendor = vendor_of(nm),
          add = typ .. (inst and "i" or "") .. ":" .. nm, kind = "fx", fkey = k }
        list[#list + 1] = p
        by_key[k:lower()] = p
      end
    end
  end
end

local function collect_clap_plugins(list, clap)
  for _, fn in ipairs({ "reaper-clap-linux-x86_64.ini", "reaper-clap-linux-aarch64.ini", "reaper-clap-win64.ini",
      "reaper-clap-macos-x86_64.ini", "reaper-clap-macos-arm64.ini" }) do
    for line in read_lines(RES .. SEP .. fn) do
      local id, flag, nm = line:match("^([^=%[_][^=]*)=(%d+)|(.*)$")
      if id then
        local inst = flag ~= "0"
        local p = { name = clean_name("X: " .. nm), full = nm, typ = "CLAP", inst = inst, vendor = vendor_of(nm),
          add = (inst and "CLAPi:" or "CLAP:") .. nm, kind = "fx", clap_id = id }
        list[#list + 1] = p
        clap[id] = p
      end
    end
  end
end

local function collect_js_plugins(list, by_key)
  for line in read_lines(RES .. SEP .. "reaper-jsfx.ini") do
    local path, desc = line:match('^NAME%s+"?([^"]-)"?%s+"(.*)"$')
    if path and desc and not DeviceAPI.by_desc[desc] then
      local p = { name = clean_name(desc), full = desc, typ = "JS", inst = false,
        vendor = path:match("^(.-)[/\\][^/\\]+$") or "Cockos",
        add = "JS:" .. path, kind = "fx", js_path = path }
      list[#list + 1] = p
      by_key["js:" .. path:lower()] = p
    end
  end
end

local function collect_rack_devices(list)
  -- the Rack's devices (FXDR: built by it); none without the Chain (they would do nothing)
  if not chain_installed() then return end
  for _, dev in ipairs({
    { "Band EQ", "FXDR:EQ8", "8-band EQ with response curve, built on ReaEQ" },
    { "M/S EQ", "FXDR:MSEQ", "8-band EQ with response curve; each band on stereo, left, right, mid or side" },
    { "Compressor", "JS:FX Device Rack/fxdr_comp", "Compressor: transfer curve, activity view, sidechain" },
    { "Reverb", "JS:FX Device Rack/fxdr_reverb", "Reverb: early reflections, diffusion network, freeze" },
    { "FX Rack", "FXDR:RACK", "Parallel chains, macros, chain selector" },
    { "Sampler (RS5K)", "ReaSamplOmatic5000 (Cockos)", "Sampler view of ReaSamplOmatic5000", true },
  }) do
    list[#list + 1] = { name = dev[1], full = dev[3], typ = "Device", inst = dev[4] or false, vendor = "MXS Chain",
      add = dev[2], kind = "fx", device = true }
  end
  for _, device in ipairs(DeviceAPI.list()) do
    list[#list + 1] = { name = device.name, full = device.description or device.name,
      typ = "Device", inst = false, vendor = "MXS Chain", add = device.fx_name,
      kind = "fx", device = true }
  end
end

-- nicknames: your own name for a plug-in (all its formats), searched with its name and shown after it
-- in brackets. Kept for every project.
function Data.nick_key(p) return (p.name or ""):lower() end
function Data.nicks()
  if not Data.nick_map then
    Data.nick_map = {}
    for k, v in (r.GetExtState(EXT, "nicknames") or ""):gmatch("([^|=]+)=([^|]*)") do Data.nick_map[k] = v end
  end
  return Data.nick_map
end
function Data.nick(p) return p and p.typ and Data.nicks()[Data.nick_key(p)] end
function Data.set_nick(plugin, nick)
  nick = nick and nick:gsub("[|=]", ""):match("^%s*(.-)%s*$") or ""
  Data.nicks()[Data.nick_key(plugin):gsub("[|=]", "")] = nick ~= "" and nick or nil
  local t = {}
  for k, v in pairs(Data.nick_map) do t[#t + 1] = k .. "=" .. v end
  table.sort(t)
  r.SetExtState(EXT, "nicknames", table.concat(t, "|"), true)
end

-- one plug-in in several formats: the formats in the order set in the ≡ menu (CLAP, VST3, VST by default)
Data.FORMAT_ORDERS = { "CLAP,VST3,VST", "VST3,CLAP,VST", "VST3,VST,CLAP", "VST,VST3,CLAP" }
function Data.format_rank(typ)
  local i = 0
  for t in (cfg.format_order .. ","):gmatch("([^,]+),") do
    i = i + 1
    if t == typ then return i end
  end
  return i + 1
end
function Data.plugin_less(a, b)
  local na, nb = a.name:lower(), b.name:lower()
  if na ~= nb then return na < nb end
  local ra, rb = Data.format_rank(a.typ), Data.format_rank(b.typ)
  if ra ~= rb then return ra < rb end
  return (a.add or "") < (b.add or "")
end
function Data.load_plugins()
  local list, by_key, clap = {}, {}, {}
  collect_vst_plugins(list, by_key)
  collect_clap_plugins(list, clap)
  collect_js_plugins(list, by_key)
  collect_rack_devices(list)
  table.sort(list, Data.plugin_less)
  Data.plugins, Data.by_key, Data.clap = list, by_key, clap
end

-- ReaScripts (reaper-kb.ini SCR lines)
Data.SECTIONS = { ["0"] = "Main", ["32060"] = "MIDI editor", ["32061"] = "MIDI event list", ["32062"] = "MIDI inline",
  ["32063"] = "Media Explorer" }
function Data.load_scripts()
  local list, seen = {}, {}
  local root = RES .. SEP .. "Scripts" .. SEP
  for line in read_lines(RES .. SEP .. "reaper-kb.ini") do
    local sec, id, desc, path = line:match('^SCR %d+ (%d+) (%S+) "(.-)" "(.-)"')
    if sec and Data.SECTIONS[sec] and not seen[sec .. id] then
      local full = (path:match("^/") or path:match("^%a:[/\\]") or path:match("^\\\\")) and path or root .. path
      -- (action lists keep entries from other machines)
      local file = io.open(full, "r")
      if file then
        file:close()
        seen[sec .. id] = true
        local rel = full:sub(1, #root) == root and full:sub(#root + 1) or full
        list[#list + 1] = { kind = "script", name = (desc:gsub("^Custom:%s*", ""):gsub("%.[%a]+$", "")), full = desc,
          path = full, id = "_" .. id, section = tonumber(sec), sect_name = Data.SECTIONS[sec],
          vendor = rel:match("^(.*)[/\\][^/\\]+$") or "Scripts" }
      end
    end
  end
  table.sort(list, function(a, b) return a.name:lower() < b.name:lower() end)
  Data.scripts = list
end

-- Collections = REAPER's FX folders (reaper-fxfolders.ini). Items: VST / VST3 by file (type 3), JS by
-- path (2), CLAP by id (7).
local FXF = RES .. SEP .. "reaper-fxfolders.ini"

function Data.folder_item(plugin)
  if plugin.clap_id then return plugin.clap_id, 7 end
  if plugin.js_path then return plugin.js_path, 2 end
  if plugin.add:match("^JS:") then return plugin.add:sub(4), 2 end
  if plugin.fkey then return plugin.fkey, 3 end
end

-- folder item -> plug-in (.dll / .so alike)
function Data.resolve(item, typ)
  if typ == 2 then return Data.by_key["js:" .. item:lower()] end
  if typ == 7 then return Data.clap[item] end
  -- (a plug-in out of a shell, Serum2.vst3<691258006: listed with its number, so that is tried first)
  local sub = item:match("<.*$") or ""
  local key = ((item:gsub("<.*$", "")):match("([^/\\]+)$") or item):gsub("[^%w%.]", "_"):lower()
  for _, k in ipairs({ key, (key:gsub("%.dll$", ".so")), (key:gsub("%.so$", ".dll")) }) do
    local p = sub ~= "" and Data.by_key[k .. sub:lower()] or Data.by_key[k]
    if p then return p end
  end
end

-- sections, in file order
local function fxf_parse(text)
  local secs, by = {}, {}
  for line in (text .. "\n"):gmatch("(.-)\r?\n") do
    local name = line:match("^%[(.+)%]%s*$")
    if name then
      local sec = { name = name, keys = {}, vals = {} }
      secs[#secs + 1] = sec
      by[name] = sec
    elseif #secs > 0 then
      local k, v = line:match("^([^=]+)=(.*)$")
      if k then
        local sec = secs[#secs]
        if sec.vals[k] == nil then sec.keys[#sec.keys + 1] = k end
        sec.vals[k] = v
      end
    end
  end
  return secs, by
end
local function fxf_text(secs)
  local out = {}
  for _, sec in ipairs(secs) do
    out[#out + 1] = "[" .. sec.name .. "]"
    for _, k in ipairs(sec.keys) do out[#out + 1] = k .. "=" .. sec.vals[k] end
    out[#out + 1] = ""
  end
  return table.concat(out, "\n")
end
local function fxf_set(sec, k, v)
  if sec.vals[k] == nil then sec.keys[#sec.keys + 1] = k end
  sec.vals[k] = v
end

-- a collection's section (create: before [Folders])
local function fxf_folder(secs, by, fname, create)
  local fl = by.Folders
  if not fl then
    if not create then return nil end
    fl = { name = "Folders", keys = {}, vals = {} }
    secs[#secs + 1] = fl
    by.Folders = fl
  end
  local nf = tonumber(fl.vals.NbFolders or "") or 0
  local id
  for i = 0, nf - 1 do
    if fl.vals["Name" .. i] == fname then id = fl.vals["Id" .. i] end
  end
  if not id then
    if not create then return nil end
    local used, nid = {}, 0
    for i = 0, nf - 1 do used[tostring(fl.vals["Id" .. i])] = true end
    while used[tostring(nid)] do nid = nid + 1 end
    id = tostring(nid)
    fxf_set(fl, "Id" .. nf, id)
    fxf_set(fl, "Name" .. nf, fname)
    fxf_set(fl, "NbFolders", tostring(nf + 1))
  end
  local sec = by["Folder" .. id]
  if not sec and create then
    sec = { name = "Folder" .. id, keys = {}, vals = {} }
    local at = #secs + 1
    for i, section in ipairs(secs) do
      if section == fl then at = i end
    end
    table.insert(secs, at, sec)
    by[sec.name] = sec
  end
  return sec
end
local function fxf_items(sec)
  local t = {}
  for i = 0, (tonumber(sec.vals.Nb or "") or 0) - 1 do
    local it = sec.vals["Item" .. i]
    if it then t[#t + 1] = { it, tonumber(sec.vals["Type" .. i] or "") or 3 } end
  end
  return t
end
local function fxf_set_items(sec, items)
  local keys, vals = {}, {}
  for _, k in ipairs(sec.keys) do
    if not (k:match("^Item%d+$") or k:match("^Type%d+$") or k == "Nb") then
      keys[#keys + 1] = k
      vals[k] = sec.vals[k]
    end
  end
  sec.keys, sec.vals = keys, vals
  for i, item in ipairs(items) do
    fxf_set(sec, "Item" .. (i - 1), item[1])
    fxf_set(sec, "Type" .. (i - 1), tostring(item[2]))
  end
  fxf_set(sec, "Nb", tostring(#items))
end

-- REAPER keeps its FX folders in memory and writes them out when they change in its FX browser, which
-- drops edits made to the file until REAPER restarts (it reads the file then). So the edits of this
-- session are journaled (in memory: gone with the session) and re-applied to whatever the file holds
-- on every read, and a write only ever adds them to the file as it is now - never an older copy.

local function journal()
  local t = {}
  for l in r.GetExtState(EXT, "fxf_journal"):gmatch("[^\n]+") do
    local op, folder, item, typ = l:match("^(%a+)\t(.-)\t(.-)\t(%d+)$")
    if op then t[#t + 1] = { op = op, folder = folder, item = item, typ = tonumber(typ) } end
  end
  return t
end
local function journal_add(edit)
  local lines = {}
  for _, x in ipairs(journal()) do
    -- (a collection moved again: only where it went last counts)
    if not (x.folder == edit.folder and (x.item == edit.item or x.op == "mov" and edit.op == "mov")) then lines[#lines + 1] = table.concat({ x.op, x.folder, x.item, x.typ }, "\t") end
  end
  lines[#lines + 1] = table.concat({ edit.op, edit.folder, edit.item, edit.typ }, "\t")
  r.SetExtState(EXT, "fxf_journal", table.concat(lines, "\n"), false)
end
-- a collection's names in [Folders]: its index there, or nil
local function fxf_index(by, fname)
  local fl = by.Folders
  for i = 0, (fl and tonumber(fl.vals.NbFolders or "") or 0) - 1 do
    if fl.vals["Name" .. i] == fname then return i end
  end
end
-- a collection to the place before another in [Folders] (before: nil, or not there: to the end)
local function fxf_move(by, fname, before)
  local fl = by.Folders
  local at = fxf_index(by, fname)
  if not at or fname == before then return false end
  local order = {}
  for i = 0, tonumber(fl.vals.NbFolders) - 1 do order[#order + 1] = { fl.vals["Name" .. i], fl.vals["Id" .. i] } end
  local moved = table.remove(order, at + 1)
  local to = #order + 1
  for i, f in ipairs(order) do
    if f[1] == before then to = i end
  end
  if to == at + 1 then return false end
  table.insert(order, to, moved)
  for i, f in ipairs(order) do fl.vals["Name" .. (i - 1)], fl.vals["Id" .. (i - 1)] = f[1], f[2] end
  return true
end

-- Edits: "add" / "del" an item, "new" collection (folder), "ren" folder to item, "mov" folder to before
-- item ("": the end). An edit made before a rename names the collection as it was then; where the file
-- already has the new name, it follows it (else it would make the old one anew).
local function fxf_apply(secs, by, edits)
  local changed = false
  local function now_named(name, i)
    if fxf_index(by, name) then return name end
    for j = i + 1, #edits do
      local x = edits[j]
      if x.op == "ren" and x.folder == name and fxf_index(by, x.item) then name = x.item end
    end
    return name
  end
  for i, edit in ipairs(edits) do
    local fname = now_named(edit.folder, i)
    if edit.op == "mov" then
      if fxf_move(by, fname, edit.item ~= "" and now_named(edit.item, i) or nil) then changed = true end
    elseif edit.op == "ren" then
      local at = fxf_index(by, edit.folder)
      if at and not fxf_index(by, edit.item) then
        by.Folders.vals["Name" .. at] = edit.item
        changed = true
      end
    elseif edit.op == "new" then
      if not fxf_index(by, fname) then
        fxf_folder(secs, by, fname, true)
        changed = true
      end
    end
    local sec = (edit.op == "add" or edit.op == "del") and fxf_folder(secs, by, fname, edit.op == "add")
    if sec then
      local items, at = fxf_items(sec), nil
      for i, it in ipairs(items) do
        if it[1] == edit.item then at = i end
      end
      if edit.op == "add" and not at then
        items[#items + 1] = { edit.item, edit.typ }
        fxf_set_items(sec, items)
        changed = true
      elseif edit.op == "del" and at then
        table.remove(items, at)
        fxf_set_items(sec, items)
        changed = true
      end
    end
  end
  return changed
end

-- -> ok, err, sections, by name (unreadable: no sections, nothing written)
function Data.fxf_update(edits)
  local text, err = read_file(FXF)
  if not text and err == "unreadable" then return false, "Can't read reaper-fxfolders.ini" end
  local secs, by = fxf_parse(text or "")
  local all = journal()
  for _, e in ipairs(edits or {}) do all[#all + 1] = e end
  if fxf_apply(secs, by, all) and not write_file_safe(FXF, fxf_text(secs)) then
    return false, "Can't write reaper-fxfolders.ini (unchanged)", secs, by
  end
  for _, e in ipairs(edits or {}) do journal_add(e) end
  return true, nil, secs, by
end

function Data.load_folders()
  local _, err, secs, by = Data.fxf_update()
  Data.folders, Data.fxf_error = {}, err
  if not secs then return end
  local fl = by.Folders
  for i = 0, (fl and tonumber(fl.vals.NbFolders or "") or 0) - 1 do
    local name, id = fl.vals["Name" .. i], fl.vals["Id" .. i]
    local sec = id and by["Folder" .. id]
    if name and sec then
      local entry = { name = name, items = {}, raw = {} }
      for _, it in ipairs(fxf_items(sec)) do
        local p = Data.resolve(it[1], it[2])
        if p then
          entry.items[#entry.items + 1] = p
          entry.raw[#entry.raw + 1] = { item = it[1], typ = it[2], p = p }
        end
      end
      if name:lower():find("favorite") then
        table.insert(Data.folders, 1, entry)
      else
        Data.folders[#Data.folders + 1] = entry
      end
    end
  end
  -- the plug-in favorites: what any collection named Favorites holds (REAPER's own Favorites folder)
  Data.fav_fx, Data.fav_folder = {}, nil
  for _, folder in ipairs(Data.folders) do
    if folder.name:lower():find("favorite") then
      Data.fav_folder = Data.fav_folder or folder.name
      for _, item in ipairs(folder.items) do Data.fav_fx[item] = true end
    end
  end
end

function Data.add_to_folder(fname, plugin)
  local item, typ = Data.folder_item(plugin)
  if not item then return false, "This plug-in can't go into a collection" end
  return Data.fxf_update({ { op = "add", folder = fname, item = item, typ = typ } })
end

-- a new collection / a collection renamed (REAPER's FX folders); -> ok, err
function Data.new_folder(fname)
  return Data.fxf_update({ { op = "new", folder = fname, item = "", typ = 0 } })
end
function Data.rename_folder(old, new)
  return Data.fxf_update({ { op = "ren", folder = old, item = new, typ = 0 } })
end
-- a collection moved to before another (nil: to the end)
function Data.move_folder(name, before)
  return Data.fxf_update({ { op = "mov", folder = name, item = before or "", typ = 0 } })
end

function Data.remove_from_folder(fname, plugin)
  local edits = {}
  for _, entry in ipairs(Data.folders) do
    if entry.name == fname then
      for _, x in ipairs(entry.raw) do
        if x.p == plugin then edits[#edits + 1] = { op = "del", folder = fname, item = x.item, typ = x.typ } end
      end
    end
  end
  if #edits == 0 then return false, "Not in " .. fname end
  return Data.fxf_update(edits)
end

-- REAPER caches directory listings: each folder is re-read once per rescan
local Dir = { gen = 1, read = {} }
local function list_dir(dir)
  if Dir.read[dir] ~= Dir.gen then
    Dir.read[dir] = Dir.gen
    r.EnumerateSubdirectories(dir, -1)
    r.EnumerateFiles(dir, -1)
  end
  local dirs, files = {}, {}
  local i = 0
  while true do
    local d = r.EnumerateSubdirectories(dir, i)
    if type(d) ~= "string" then break end
    if d:sub(1, 1) ~= "." then dirs[#dirs + 1] = d end
    i = i + 1
  end
  i = 0
  while true do
    local file = r.EnumerateFiles(dir, i)
    if type(file) ~= "string" then break end
    files[#files + 1] = file
    i = i + 1
  end
  table.sort(dirs, function(a, b) return a:lower() < b:lower() end)
  table.sort(files, function(a, b) return a:lower() < b:lower() end)
  return dirs, files
end

local AUDIO = { wav = true, aif = true, aiff = true, flac = true, mp3 = true, ogg = true, opus = true, wv = true, mid = true,
  midi = true, rex = true, rx2 = true, m4a = true, caf = true }
local function ext_of(f) return (f:match("%.([^.]+)$") or ""):lower() end
-- Only these are opened as media. A Media Explorer database also lists presets,
-- MusicXML, projects..., and asking REAPER for a source of a MusicXML file runs
-- its importer, which stops with an error dialog when the file isn't a score.
local function is_audio(path) return AUDIO[ext_of(path)] == true end
-- plug-in presets: in a Media Explorer database beside the samples, but not audio
local PRESET_EXT = { fxp = true, fxb = true, vstpreset = true, nksf = true, aupreset = true, adg = true, adv = true }
local function base_of(p) return ((p:match("([^/\\]+)$") or p):gsub("%.[^.]*$", "")) end

-- Media Explorer databases. (Their names come from reaper.ini on disk, which REAPER writes on
-- exit / saving settings: a shortcut renamed just now shows after that and a Rescan.)
function Data.load_dbs()
  local in_sec = false
  local sc, sct = {}, {}
  for line in read_lines(RES .. SEP .. "reaper.ini") do
    local sec = line:match("^%[(.+)%]")
    if sec then
      in_sec = sec == "reaper_sexplorer"
    elseif in_sec then
      local i, v = line:match("^Shortcut(%d+)=(.*)$")
      if i then sc[tonumber(i)] = v end
      local j, t = line:match("^ShortcutT(%d+)=(.*)$")
      if j then sct[tonumber(j)] = t end
    end
  end
  local names = {}
  for i, v in pairs(sc) do
    if v:match("%.ReaperFileList$") and sct[i] then names[v] = sct[i] end
  end
  local dbs = {}
  local dir = RES .. SEP .. "MediaDB"
  local _, files = list_dir(dir)
  for _, f in ipairs(files) do
    if f:match("%.ReaperFileList$") then
      dbs[#dbs + 1] = { file = dir .. SEP .. f, name = names[f] or ("DB: " .. f:gsub("%.ReaperFileList$", "")) }
    end
  end
  table.sort(dbs, function(a, b) return a.name:lower() < b.name:lower() end)
  Data.dbs = dbs
end

-- Places: your own folders
local Places = {}
local function place_name_key(id)
  return "place_name_" .. id:gsub(".", function(c) return string.format("%02x", c:byte()) end)
end
function Places.label(id, original)
  local name = r.GetExtState(EXT, place_name_key(id))
  return name ~= "" and name or original
end
function Places.rename(id, name, original)
  local key = place_name_key(id)
  if name == original then
    r.DeleteExtState(EXT, key, true)
  else r.SetExtState(EXT, key, name, true) end
end
function Places.list()
  local t = {}
  for p in cfg.places:gmatch("[^|]+") do t[#t + 1] = p end
  return t
end
function Places.add(path)
  if path == "" then return false end
  if path:find("|", 1, true) then
    r.MB("Folders with \"|\" in their path can't be added.", TITLE, 0)
    return false
  end
  local list = Places.list()
  for _, p in ipairs(list) do
    if p == path then return true end
  end
  list[#list + 1] = path
  cfg.places = table.concat(list, "|")
  save_cfg("places")
  return true
end
function Places.remove(path)
  local keep = {}
  for _, p in ipairs(Places.list()) do
    if p ~= path then keep[#keep + 1] = p end
  end
  cfg.places = table.concat(keep, "|")
  save_cfg("places")
  r.DeleteExtState(EXT, place_name_key("place:" .. path), true)
end

---------------------------------------------------------------------------
-- Background jobs (a few ms per frame, newest first)
---------------------------------------------------------------------------

local Job = { list = {}, order = {}, cleanup = {}, t0 = 0, budget = 0.008 }

-- Jobs are keyed coroutines. Replacing a search stops its old coroutine; step()
-- resumes newer jobs first and gives all jobs one shared frame budget.
-- yield when the frame's time is up
function Job.pause()
  if coroutine.isyieldable() and r.time_precise() - Job.t0 > Job.budget then coroutine.yield() end
end
function Job.start(key, fn, cleanup)
  if Job.list[key] then return end
  Job.list[key] = coroutine.create(fn)
  Job.cleanup[key] = cleanup
  for i = #Job.order, 1, -1 do
    if Job.order[i] == key then table.remove(Job.order, i) end
  end
  table.insert(Job.order, 1, key)
end
function Job.stop(key)
  Job.list[key] = nil
  local cleanup = Job.cleanup[key]
  Job.cleanup[key] = nil
  if cleanup then cleanup() end
end
-- REAPER: calls taking a reaper.array (PCM_Source_GetPeaks, ...) return nothing inside a coroutine.
-- The coroutine yields a function; job_resume runs it on the main thread and sends its result back.
function Job.main(fn)
  if not coroutine.isyieldable() then return fn() end
  return coroutine.yield(fn)
end
local function job_resume(key)
  local co = Job.list[key]
  local res = { coroutine.resume(co) }
  while res[1] and type(res[2]) == "function" and coroutine.status(co) == "suspended" do
    res = { coroutine.resume(co, res[2]()) }
  end
  if not res[1] then r.ShowConsoleMsg(TITLE .. " (" .. key .. "): " .. tostring(res[2]) .. "\n") end
  if coroutine.status(co) == "dead" and Job.list[key] == co then Job.stop(key) end
end

-- peaks as a Lua table: count, values (maxima, then minima)
local function get_peaks(src, rate, start, nch, count)
  return Job.main(function()
    local buf = r.new_array(count * nch * 2)
    local ret = r.PCM_Source_GetPeaks(src, rate, start, nch, count, 0, buf)
    return floor(ret or 0) & 0xFFFFF, buf.table()
  end)
end
function Job.step()
  Job.t0 = r.time_precise()
  local keep = {}
  for _, key in ipairs(Job.order) do
    if Job.list[key] then
      if r.time_precise() - Job.t0 < Job.budget then job_resume(key) end
      if Job.list[key] then keep[#keep + 1] = key end
    end
  end
  Job.order = keep
end
-- Synchronous callers use the same job body but temporarily remove the frame budget.
function Job.finish(key)
  local budget = Job.budget
  Job.budget = math.huge
  while Job.list[key] do job_resume(key) end
  Job.budget = budget
end

---------------------------------------------------------------------------
-- The index: every file a search would walk the folders for (the places, the FX chains, the track
-- templates), listed once in the background, a little per frame, and kept in Data/MXS Browser index.txt.
-- A search then reads the list instead of the disk. The list from the last session answers at once
-- while the folders are read again; a folder not listed yet is walked as before.
---------------------------------------------------------------------------

local Index = { roots = {}, co = nil, loaded = false, t0 = 0, budget = 0.003,
  file = RES .. SEP .. "Data" .. SEP .. "MXS Browser index.txt", exts = { rfxchain = true, rtracktemplate = true } }
for e in pairs(AUDIO) do Index.exts[e] = true end

function Index.dirs()
  local t = { RES .. SEP .. "FXChains", RES .. SEP .. "TrackTemplates" }
  for _, p in ipairs(Places.list()) do t[#t + 1] = p end
  return t
end
local function index_pause()
  if r.time_precise() - Index.t0 > Index.budget then coroutine.yield() end
end
local function index_walk(dir, depth, out)
  local dirs, files = list_dir(dir)
  local names = {}
  for _, f in ipairs(files) do
    if Index.exts[ext_of(f)] and not f:find("[\r\n]") then names[#names + 1] = f end
  end
  if #names > 0 then out[#out + 1] = { dir = dir, depth = depth, names = names } end
  index_pause()
  if depth < 10 then
    for _, d in ipairs(dirs) do index_walk(dir .. SEP .. d, depth + 1, out) end
  end
end
-- R <root> / D <depth> <folder> / N <name>, tab-separated
function Index.load()
  local next_line, close = read_lines(Index.file)
  if next_line() ~= "MXS Browser index 1" then
    close()
    return
  end
  local roots, out, names, n = {}, nil, nil, 0
  for line in next_line do
    local kind, rest = line:sub(1, 1), line:sub(3)
    if kind == "R" then
      out = {}
      roots[rest] = out
    elseif kind == "D" and out then
      local depth, dir = rest:match("^(%d+)\t(.*)$")
      if depth then
        names = {}
        out[#out + 1] = { dir = dir, depth = tonumber(depth), names = names }
      end
    elseif kind == "N" and names then
      names[#names + 1] = rest
    end
    n = n + 1
    if n % 500 == 0 then index_pause() end
  end
  -- (folders read meanwhile are newer than the file)
  for root, list in pairs(roots) do Index.roots[root] = Index.roots[root] or list end
end
function Index.save()
  local tmp = Index.file .. ".tmp"
  local file = io.open(tmp, "wb")
  if not file then return end
  local ok = file:write("MXS Browser index 1\n")
  for root, out in pairs(Index.roots) do
    ok = ok and file:write("R\t", root, "\n")
    for _, d in ipairs(out) do
      ok = ok and file:write("D\t", d.depth, "\t", d.dir, "\n", "N\t", table.concat(d.names, "\nN\t"), "\n")
      index_pause()
    end
  end
  file:close()
  if not ok then
    os.remove(tmp)
    return
  end
  if not os.rename(tmp, Index.file) then
    -- (Windows can't rename onto an existing file)
    os.remove(Index.file)
    if not os.rename(tmp, Index.file) then os.remove(tmp) end
  end
end
-- (again from the start: the browser opens, Rescan, a place added or removed, the setting switched)
-- The Media Explorer databases (MediaDB/*.ReaperFileList: 50 MB and half a million lines here). A search
-- used to read each one again, line by line, a few ms a frame: seconds until the samples showed. Each is
-- now read once in the background into one string in memory, a line for each file:
--   <what a search looks at: the file's name, title, description, genre, in lower case> TAB <where its
--   record starts in the database> NEWLINE
-- and a search scans that string for its longest word (a plain find: milliseconds for all of them), checks
-- the other words on the lines found and reads only those files' records from the database. The strings are
-- kept in Data/MXS Browser db <name>.txt and read back at the next start, while the database is as long
-- as it was. A database not read yet is searched as before.
Index.dbs = {}
local function db_line_starts(blob)
  local offs, n, pos = {}, 0, 1
  while pos <= #blob do
    n = n + 1
    offs[n] = pos
    pos = (blob:find("\n", pos, true) or #blob) + 1
    if n % 20000 == 0 then index_pause() end
  end
  offs[n + 1] = #blob + 1
  return offs, n
end
local function db_cache_name(file)
  return RES .. SEP .. "Data" .. SEP .. "MXS Browser db " .. (file:match("([^/\\]+)%.ReaperFileList$") or "x") .. ".txt"
end
local function db_hay(name, data)
  local hay = name
  if data then
    hay = hay .. " " .. (data:match('"t:([^"]*)"') or data:match("%st:(%S+)") or "") .. " " ..
      (data:match('"d:([^"]*)"') or "") .. " " .. (data:match('"g:([^"]*)"') or data:match("%sg:(%S+)") or "")
  end
  return (hay:gsub("[\t\r\n]", " ")):lower()
end
function Index.db_build(file, size)
  local f = io.open(file, "rb")
  if not f then return nil end
  local text = f:read("a") or ""
  f:close()
  if #text ~= size then return nil end
  local parts, n, pos, len, lines = {}, 0, 1, #text, 0
  local name, off                      -- a file waiting for its DATA line
  local function put(data)
    n = n + 1
    parts[n] = db_hay(name, data) .. "\t" .. off .. "\n"
    name = nil
  end
  while pos <= len do
    local e = text:find("\n", pos, true) or len + 1
    local c = text:byte(pos)
    if c == 70 then                    -- FILE "path" ...
      if name then put(nil) end
      local _, e2, path = text:find('^FILE "(.-)"', pos)
      -- (paths from another operating system cannot be used here)
      if e2 and e2 < e and IS_WIN == (path:match("^%a:[\\/]") ~= nil or path:match("^\\\\") ~= nil) then
        name, off = path:match("([^/\\]+)$") or "", pos - 1
      end
    elseif c == 68 and name and text:find("^DATA", pos) then
      put((text:sub(pos, e - 1):gsub("\r$", "")))
    elseif name then
      put(nil)
    end
    pos = e + 1
    lines = lines + 1
    if lines % 500 == 0 then index_pause() end
  end
  if name then put(nil) end
  text = nil
  local blob = table.concat(parts)
  local tmp = db_cache_name(file) .. ".tmp"
  local out = io.open(tmp, "wb")
  if out then
    local ok = out:write("MXS Browser db 1\t", size, "\n", blob)
    out:close()
    os.remove(db_cache_name(file))
    if not ok or not os.rename(tmp, db_cache_name(file)) then os.remove(tmp) end
  end
  return blob
end
function Index.db_load(file)
  local f = io.open(file, "rb")
  if not f then
    Index.dbs[file] = nil
    return
  end
  local size = f:seek("end")
  f:close()
  local have = Index.dbs[file]
  if have and have.size == size then return end
  local blob
  local c = io.open(db_cache_name(file), "rb")
  if c then
    local head = c:read("*l")
    if head == "MXS Browser db 1\t" .. size then blob = c:read("a") end
    c:close()
  end
  index_pause()
  blob = blob or Index.db_build(file, size)
  if not blob then return end
  local offs, n = db_line_starts(blob)
  Index.dbs[file] = { size = size, blob = blob, offs = offs, n = n }
end
function Index.db(file) return cfg.index and Index.dbs[file] or nil end
-- a file's record in the database: its path, and what its DATA line says
local function db_record(f, off)
  f:seek("set", off)
  local l1, l2 = f:read("*l"), f:read("*l")
  local path = l1 and l1:match('^FILE "(.-)"')
  if not path then return nil end
  local data = l2 and l2:match("^DATA") and l2:gsub("\r$", "")
  if not data then return path end
  local len
  local l = data:match("%sl:([%d:%.]+)")
  if l then
    len = 0
    for part in l:gmatch("[^:]+") do len = len * 60 + (tonumber(part) or 0) end
  end
  return path, { bpm = tonumber(data:match("%sp:([%d%.]+)") or ""), key = data:match("%sk:(%S+)"), len = len }
end
-- terms: lower-case words, all of which a file's line must hold
function Index.db_search(file, db, terms, matches, add_file, full, set_close, pause)
  local key = terms[1]
  for _, w in ipairs(terms) do if #w > #key then key = w end end
  local blob, offs, n = db.blob, db.offs, db.n
  local f
  local pos, seen = 1, 0
  while true do
    local a = blob:find(key, pos, true)
    if not a then break end
    local lo, hi = 1, n
    while lo < hi do
      local mid = (lo + hi + 1) // 2
      if offs[mid] <= a then lo = mid else hi = mid - 1 end
    end
    local hay, off = blob:sub(offs[lo], offs[lo + 1] - 2):match("^(.*)\t(%d+)$")
    if hay and matches(hay, terms) then
      if not f then
        f = io.open(file, "rb")
        if not f then break end
        set_close(function() if f then f:close() f = nil end end)
      end
      local path, extra = db_record(f, tonumber(off))
      if path then add_file(path, extra) end
      if full() then break end
    end
    pos = offs[lo + 1]
    seen = seen + 1
    if seen % 40 == 0 then pause() end
  end
  if f then f:close() f = nil end
  set_close(nil)
end

function Index.start()
  Index.co = nil
  if not cfg.index then
    Index.roots, Index.dbs = {}, {}
    return
  end
  Index.co = coroutine.create(function()
    if not Index.loaded then
      Index.loaded = true
      Index.load()
    end
    local want = {}
    for _, root in ipairs(Index.dirs()) do
      want[root] = true
      local out = {}
      index_walk(root, 0, out)
      Index.roots[root] = out
    end
    for root in pairs(Index.roots) do
      if not want[root] then Index.roots[root] = nil end
    end
    Index.save()
    -- the databases: the small ones first, so most are searched from memory soonest
    local files, sizes = {}, {}
    for _, db in ipairs(Data.dbs or {}) do
      local f = io.open(db.file, "rb")
      if f then
        files[#files + 1], sizes[db.file] = db.file, f:seek("end")
        f:close()
      end
    end
    table.sort(files, function(a, b) return sizes[a] < sizes[b] end)
    for file in pairs(Index.dbs) do
      if not sizes[file] then Index.dbs[file] = nil end
    end
    for _, file in ipairs(files) do Index.db_load(file) end
  end)
end
-- a few ms of it a frame; the window isn't redrawn for it
function Index.step()
  local co = Index.co
  if not co then return end
  Index.t0 = r.time_precise()
  local ok, err = coroutine.resume(co)
  if not ok then r.ShowConsoleMsg(TITLE .. " (index): " .. tostring(err) .. "\n") end
  if Index.co == co and coroutine.status(co) == "dead" then Index.co = nil end
end
-- a folder's listed files: nil while it has no list (the search walks it)
function Index.of(dir) return cfg.index and Index.roots[dir] or nil end

---------------------------------------------------------------------------
-- Pitch detection (ported from MX Tuner by FeedTheCat, MIT license)
---------------------------------------------------------------------------

local Tuner = { names = { "A", "A#", "B", "C", "C#", "D", "D#", "E", "F", "F#", "G", "G#" } }

function Tuner.semis_to_a(f) return 12 * math.log(f / 440) / math.log(2) % 12 end

function Tuner.min_semis(f1, f2, offs)
  local dist = Tuner.semis_to_a(f2) - Tuner.semis_to_a(f1) + offs
  dist = dist < 0 and dist % 12 - 12 or dist % 12
  if dist > 6 or dist > 2 and f1 > 4400 then dist = dist - 12 end
  if dist < -6 or dist < -2 and f1 < 60 then dist = dist + 12 end
  return dist
end

function Tuner.freq_to_name(f, offs)
  local dist = Tuner.semis_to_a(f) + (offs or 0)
  return Tuner.names[floor(dist + 0.5) % 12 + 1]
end

function Tuner.name_to_freq(name)
  if not name then return end
  local flats = { Db = "C#", Eb = "D#", Gb = "F#", Ab = "G#", Bb = "A#" }
  name = flats[name] or name
  for i, n in ipairs(Tuner.names) do
    if name == n then return 440 * math.exp((i - 1) * math.log(2) / 12) end
  end
end

local function approx_peak_time(src, len)
  local rate = 1000
  local count, samples = get_peaks(src, rate, 0, 1, math.ceil(rate * len))
  if count == 0 then return 0 end
  local mi, mv = 0, 0
  for i = 1, count do
    local v = abs(samples[i])
    if v > mv then mi, mv = i, v end
  end
  return mi / count * len
end

local function analysis_window(src)
  local len = r.GetMediaSourceLength(src)
  if len == 0 then return end
  len = min(len, 100)
  local win = min(len, cfg.algo_window)
  local soffs = clamp(approx_peak_time(src, len) - win / 5, 0, len - win)
  return soffs, win
end

function Tuner.pitch_ftc(file)
  if not is_audio(file) then return end
  local src = r.PCM_Source_CreateFromFileEx(file, true)
  if not src then return end
  local soffs, len = analysis_window(src)
  if not soffs then
    r.PCM_Source_Destroy(src)
    return
  end
  local rate = r.GetMediaSourceSampleRate(src)
  local count, samples = get_peaks(src, rate, soffs, 1, min(math.ceil(len * rate), 2 ^ 19))
  r.PCM_Source_Destroy(src)
  if count == 0 then return end
  local window_size = rate
  local peak_thres = 0.25
  local epos = min(window_size, count)
  local spos = max(epos - window_size, 1)
  local zcross, peak, pslz = {}, 0, 0
  for i = spos, epos do
    if i % 4096 == 0 then Job.pause() end
    local value = samples[i]
    local va = value < 0 and -value or value
    if va > peak then peak = va end
    if va > pslz then pslz = va end
    local new_value = samples[i + 1]
    if new_value then
      local is_lo = value < 0 and new_value >= 0
      local is_hi = value > 0 and new_value <= 0
      if is_lo or is_hi then
        if pslz > peak * peak_thres then
          local pos = i + value / (value - new_value)
          zcross[#zcross + 1] = { pos = pos, is_hi = is_hi, peak = pslz }
        end
        pslz = 0
      end
    end
  end
  local cands = {}
  local overlaps = min(#zcross // 2, 18)
  for m = overlaps - 2, 0, -2 do
    local bins, max_len, max_w = {}, 0, 0
    Job.pause()
    for i = 1, #zcross - (m + 2) do
      for n = m + 1, m + 2 do
        if zcross[i].is_hi == zcross[i + n].is_hi then
          local l = floor(zcross[i + n].pos - zcross[i].pos + 0.5)
          local w = (bins[l] or 0) + zcross[i].peak + zcross[i + n].peak
          bins[l] = w
          if w > max_w then max_len, max_w = l, w end
        end
      end
    end
    if max_w > 0 then
      local prev, nxt = bins[max_len - 1] or 0, bins[max_len + 1] or 0
      cands[#cands + 1] = { len = max_len + (nxt - prev) / (max_w + prev + nxt), weight = max_w }
    end
  end
  local best, bw = nil, 0
  for c = 1, #cands do
    local cc = cands[c]
    for e = 1, c - 1 do
      local pc = cands[e]
      local factor = pc.len / cc.len
      local fr = floor(factor + 0.5)
      local diff = abs(factor - fr)
      if factor > 0.5 and diff < 0.1 then
        cc.new_weight = (cc.new_weight or cc.weight) + (pc.new_weight or pc.weight) / fr
        if not cc.diff or diff < cc.diff then cc.new_len = (pc.new_len or pc.len) / fr end
      end
    end
    local w = cc.new_weight or cc.weight
    if w > bw then bw, best = w, cc end
  end
  return best and (rate / (best.new_len or best.len))
end

function Tuner.pitch_fft(file)
  if not is_audio(file) then return end
  local src = r.PCM_Source_CreateFromFileEx(file, true)
  if not src then return end
  local soffs, len = analysis_window(src)
  if not soffs then
    r.PCM_Source_Destroy(src)
    return
  end
  local rate = r.GetMediaSourceSampleRate(src)
  local want = min(math.ceil(len * rate), 2 ^ 19)
  local window_size = 2 ^ 15
  local count, buffer = Job.main(function()
    local buf = r.new_array(max(window_size, want) * 2)
    local n = floor(r.PCM_Source_GetPeaks(src, rate, soffs, 1, want, 0, buf) or 0) & 0xfffff
    if n > 0 then
      buf.clear(0, n - 1)
      buf.fft(window_size, true)
    end
    return n, buf.table()
  end)
  r.PCM_Source_Destroy(src)
  if count == 0 then return end
  for i = 1, window_size do
    local re, im = buffer[i], buffer[window_size * 2 - i]
    buffer[i] = re * re + im * im
  end
  local mv, mi = 0, nil
  for i = 1, window_size do
    local v = abs(buffer[i])
    if v > mv then mi, mv = i, v end
  end
  if not mi then return end
  local limit = window_size // 500
  for h = 7, 2, -1 do
    local i = mi // h
    if mi - i > limit and buffer[i] ^ 0.5 > mv ^ 0.5 * (0.05 * h) then mi = i end
  end
  local prev, nxt = buffer[mi - 1], buffer[mi + 1]
  if prev and nxt then mi = mi + (nxt - prev) / (2 * (2 * mv - prev - nxt)) end
  return mi * rate / window_size / 4
end

function Tuner.pitch_from_name(file)
  local pre, note, add, post = "([%s_[(-.])", "([CDEFGAB][#b]?)", "(%d?m?[Mmdas]?[aiduM]?[jnmds]?o?r?%d*)", "([%s_[(-.])"
  local name = file:match("([^\\/]+)$") or file
  local found, flen
  for whole, _, n in name:gmatch("(" .. pre .. note .. add .. post .. ")") do
    if not flen or #whole >= flen then found, flen = n, #whole end
  end
  if not found then found = name:match("^" .. note .. add .. post) end
  return Tuner.name_to_freq(found)
end

function Tuner.pitch_from_key(key)
  if not key or key == "" then return end
  key = key:gsub("%d", ""):gsub("m.*$", ""):gsub("%s.*$", "")
  return Tuner.name_to_freq(key)
end

---------------------------------------------------------------------------
-- Sample info: BPM / key
---------------------------------------------------------------------------

local Info = { cache = {} }

-- The tempo a file name gives: "120bpm", "bpm 120", else a number standing alone between separators or at
-- either end -- the last three-digit one from 60 to 200 ("KSHMR_Shaker_Loop_27_130": 130, a sample's number
-- before it left out), or a two-digit one from 60 in the name of a loop ("Guitar_Loop_80_03_C": 80; in a
-- one-shot's name such a number is as likely its number). nil: none
function Info.name_bpm(name)
  local b = tonumber(name:match("(%d%d%d?)%s*[Bb][Pp][Mm]") or name:match("[Bb][Pp][Mm]%s*[_%-]?%s*(%d%d%d?)"))
  if b and b >= 50 and b <= 250 then return b end
  local loopish = name:lower():find("loop", 1, true) ~= nil
  local three, two
  for tok in name:gmatch("[^_%s%-%.%(%)%[%],]+") do
    local v = tonumber(tok)
    if tok:match("^%d%d%d$") and v >= 60 and v <= 200 then three = v
    elseif loopish and tok:match("^%d%d$") and v >= 60 then two = two or v end
  end
  return three or two
end

-- MIDI files are read here, not opened as media: REAPER gives a MIDI source no sample rate or channels and
-- its length in quarter notes. The notes (in seconds, at the file's own tempo), its length and first tempo.
function Info.is_midi(path)
  local e = ext_of(path)
  return e == "mid" or e == "midi"
end
Info.MIDI_MAX_BYTES = 8 * 1024 * 1024    -- (a MIDI file is kilobytes; more than this is not read for a preview)
function Info.read_midi(path)
  local file = io.open(path, "rb")
  if not file then return end
  local size = file:seek("end")
  file:seek("set")
  local bytes = size <= Info.MIDI_MAX_BYTES and file:read("a") or ""
  file:close()
  if bytes:sub(1, 4) ~= "MThd" then return end
  local function u16(i) return bytes:byte(i) * 256 + bytes:byte(i + 1) end
  local function u32(i) return u16(i) * 65536 + u16(i + 2) end
  local ntr, div = u16(11), u16(13)
  if div >= 0x8000 or div == 0 then return end           -- (SMPTE time: not handled)
  local pos, tempos, raw, end_tick = 9 + u32(5), {}, {}, 0
  for _ = 1, ntr do
    if bytes:sub(pos, pos + 3) ~= "MTrk" then break end
    local i, stop = pos + 8, pos + 8 + u32(pos + 4)
    local tick, run, open = 0, nil, {}
    local function vlq()
      local v, next_byte = 0, 128
      while next_byte >= 128 and i < stop do
        next_byte = bytes:byte(i)
        i = i + 1
        v = v * 128 + (next_byte & 127)
      end
      return v
    end
    while i < stop do
      tick = tick + vlq()
      local st = bytes:byte(i)
      if st == 0xFF then
        local typ = bytes:byte(i + 1)
        i = i + 2
        local l = vlq()
        if typ == 0x51 and l == 3 then tempos[#tempos + 1] = { tick, (bytes:byte(i) * 256 + bytes:byte(i + 1)) * 256 + bytes:byte(i + 2) } end
        i = typ == 0x2F and stop or i + l
      elseif st == 0xF0 or st == 0xF7 then
        i = i + 1
        i = i + vlq()
      else
        if st >= 0x80 then
          run = st
          i = i + 1
        end
        if not run then break end
        local hi = run & 0xF0
        local d1, d2 = bytes:byte(i), (hi ~= 0xC0 and hi ~= 0xD0) and bytes:byte(i + 1) or 0
        i = i + ((hi ~= 0xC0 and hi ~= 0xD0) and 2 or 1)
        local k = (run & 15) * 128 + d1
        if hi == 0x90 and d2 > 0 then
          open[k] = open[k] or {}
          table.insert(open[k], tick)
        elseif hi == 0x80 or hi == 0x90 then
          local t0 = open[k] and table.remove(open[k], 1)
          if t0 then raw[#raw + 1] = { t0, tick, d1 } end
        end
      end
    end
    end_tick = max(end_tick, tick)
    pos = stop
  end
  table.sort(tempos, function(a, b) return a[1] < b[1] end)
  -- the tempo map as stretches { from tick, seconds until there, microseconds a beat }: the time of a tick is
  -- looked up in it (walking the tempos for every note took a file of many tempos and many notes minutes)
  local map = { { 0, 0, 500000 } }
  for _, tempo in ipairs(tempos) do
    local last = map[#map]
    map[#map + 1] = { tempo[1], last[2] + (tempo[1] - last[1]) / div * last[3] / 1e6, tempo[2] }
  end
  local function sec(ticks)
    -- the last stretch that starts before this tick
    local lo, hi = 1, #map
    while lo < hi do
      local mid = (lo + hi + 1) // 2
      if map[mid][1] < ticks then lo = mid else hi = mid - 1 end
    end
    local at = map[lo]
    return at[2] + (ticks - at[1]) / div * at[3] / 1e6
  end
  local midi = { notes = {}, lo = 127, hi = 0 }
  for _, n in ipairs(raw) do
    midi.notes[#midi.notes + 1] = { sec(n[1]), sec(n[2]), n[3] }
    midi.lo, midi.hi = min(midi.lo, n[3]), max(midi.hi, n[3])
  end
  table.sort(midi.notes, function(a, b) return a[1] < b[1] end)
  midi.len = sec(end_tick)
  midi.bpm = tempos[1] and floor(60e6 / tempos[1][2] * 100 + 0.5) / 100 or nil
  return midi
end

function Info.get(item)
  local path = item.path
  local cached = Info.cache[path]
  if cached then return cached end
  cached = { bpm = item.bpm, key = item.key, len = item.len }
  if Info.is_midi(path) then
    local ok, m = pcall(Info.read_midi, path)
    cached.midi = ok and m or nil
    if cached.midi then cached.len, cached.bpm = cached.midi.len, cached.bpm or cached.midi.bpm end
  end
  local src = is_audio(path) and not cached.midi and r.PCM_Source_CreateFromFile(path)
  if src then
    cached.len = r.GetMediaSourceLength(src)
    cached.srate = r.GetMediaSourceSampleRate(src)
    cached.nch = r.GetMediaSourceNumChannels(src)
    if r.APIExists("GetMediaFileMetadata") then
      if not cached.bpm then
        for _, k in ipairs({ "Generic:BPM", "XMP:dm/tempo", "ID3:TBPM", "VORBIS:BPM", "RIFF:IBPM", "ACID:BPM" }) do
          local found, v = r.GetMediaFileMetadata(src, k)
          if found == 1 and (tonumber(v) or 0) > 0 then
            cached.bpm = tonumber(v)
            break
          end
        end
      end
      if not cached.key then
        for _, k in ipairs({ "Generic:KEY", "XMP:dm/key", "ID3:TKEY", "VORBIS:KEY", "RIFF:IKEY" }) do
          local found, v = r.GetMediaFileMetadata(src, k)
          if found == 1 and v ~= "" then
            cached.key = v
            break
          end
        end
      end
    end
    r.PCM_Source_Destroy(src)
  end
  if not cached.bpm then cached.bpm = Info.name_bpm(base_of(path)) end
  Info.cache[path] = cached
  return cached
end

---------------------------------------------------------------------------
-- Played samples (drawn dimmed)
---------------------------------------------------------------------------

local Played = { set = {}, file = RES .. SEP .. "Data" .. SEP .. "FXDeviceBrowser_played.txt", loaded = false }

function Played.load()
  Played.loaded = true
  local f = io.open(Played.file, "r")
  if not f then return end
  for line in f:lines() do
    if line ~= "" then Played.set[line] = true end
  end
  f:close()
end

-- scopes: global / project / session (per tab) / search (from the first letter typed
-- into an empty search field until the field is empty again)
Played.per = {}
Played.search = {}
function Played.store()
  local scope = cfg.played_scope
  if scope == "search" then return Played.search, nil end
  if scope ~= "project" and scope ~= "session" then
    if not Played.loaded then Played.load() end
    return Played.set, nil
  end
  local proj, fn = r.EnumProjects(-1)
  local key = scope .. ":" .. tostring(proj)
  local st = Played.per[key]
  -- (another project in that tab: its file -- and, as a new project in the same tab is the same project, with the
  -- same master track, to REAPER and two unsaved ones share their empty file name, a mark of ours kept in the
  -- project's extension data, which a new project starts without. Writing it doesn't make a project unsaved)
  local _, mark = r.GetProjExtState(proj, "FXDeviceBrowser", "played_tab")
  if mark == "" then
    Played.marks = (Played.marks or 0) + 1
    mark = string.format("%.0f-%d", r.time_precise() * 1000, Played.marks)
    r.SetProjExtState(proj, "FXDeviceBrowser", "played_tab", mark)
  end
  local id = (fn or "") .. "|" .. mark
  if st and st.id ~= id then st = nil end
  if not st then
    st = { set = {}, fn = fn or "", id = id }
    if scope == "project" then
      local _, txt = r.GetProjExtState(proj, "FXDeviceBrowser", "played")
      for l in (txt or ""):gmatch("[^\n]+") do st.set[l] = true end
    end
    Played.per[key] = st
  end
  return st.set, proj
end

-- per project: written along with the next real change, so previewing alone doesn't make the
-- project "unsaved"
function Played.flush()
  local proj = Played.pending
  if not (proj and r.ValidatePtr(proj, "ReaProject*")) then
    Played.pending = nil
    return
  end
  if r.IsProjectDirty(proj) == 0 then return end
  local st = Played.per["project:" .. tostring(proj)]
  if st then
    local t = {}
    for k in pairs(st.set) do t[#t + 1] = k end
    r.SetProjExtState(proj, "FXDeviceBrowser", "played", table.concat(t, "\n"))
  end
  Played.pending = nil
end

function Played.mark(path)
  local set, proj = Played.store()
  if set[path] then return end
  set[path] = true
  if cfg.played_scope == "project" then
    Played.pending = proj
    Played.flush()
  elseif cfg.played_scope ~= "session" and cfg.played_scope ~= "search" then
    local f = io.open(Played.file, "a")
    if f then
      f:write(path, "\n")
      f:close()
    end
  end
end

function Played.clear()
  local set, proj = Played.store()
  for k in pairs(set) do set[k] = nil end
  if cfg.played_scope == "project" then
    r.SetProjExtState(proj, "FXDeviceBrowser", "played", "")
    Played.pending = nil
  elseif cfg.played_scope ~= "session" and cfg.played_scope ~= "search" then
    local f = io.open(Played.file, "w")
    if f then f:close() end
  end
end

---------------------------------------------------------------------------
-- Transients, razor selection, alignment marker
---------------------------------------------------------------------------

local Tr = { cache = {}, n = 0 }
local NONE = {}

-- 1 ms peak envelope from a WAV / AIFF
function Tr.parse(file, max_len)
  local hdr = file:read(12)
  if not hdr or #hdr < 12 then return nil end
  local riff, form = hdr:sub(1, 4), hdr:sub(9, 12)
  local big = riff == "FORM"
  if not ((riff == "RIFF" and form == "WAVE") or (big and (form == "AIFF" or form == "AIFC"))) then return nil end
  local E = big and ">" or "<"
  local fmt, nch, sr, bits, data_pos, data_len
  while true do
    local ch = file:read(8)
    if not ch or #ch < 8 then break end
    local id, sz = ch:sub(1, 4), string.unpack(E .. "I4", ch, 5)
    local here = file:seek()
    if id == "fmt " then
      local b = file:read(min(sz, 40))
      if not b or #b < 16 then return nil end
      fmt, nch, sr = string.unpack("<I2I2I4", b)
      bits = string.unpack("<I2", b, 15)
      if fmt == 0xFFFE and #b >= 26 then fmt = string.unpack("<I2", b, 25) end
    elseif id == "COMM" then
      local chunk = file:read(min(sz, 26))
      if not chunk or #chunk < 18 then return nil end
      nch = string.unpack(">I2", chunk)
      bits = string.unpack(">I2", chunk, 7)
      -- 80-bit extended sample rate
      local ex, hi = string.unpack(">I2I4", chunk, 9)
      sr = hi * 2.0 ^ (ex - 16383 - 31)
      fmt = 1
      if form == "AIFC" and #chunk >= 22 then
        local ct = chunk:sub(19, 22)
        if ct == "fl32" or ct == "FL32" then
          fmt = 3
        elseif ct ~= "NONE" and ct ~= "twos" then
          fmt = -1
        end
      end
    elseif id == "data" then
      data_pos, data_len = here, sz
    elseif id == "SSND" then data_pos, data_len = here + 8, sz - 8 end
    if data_pos and nch then break end
    file:seek("set", here + sz + (sz % 2))
  end
  if not (data_pos and nch and nch > 0 and sr and sr > 0 and bits) or (fmt ~= 1 and fmt ~= 3) then return nil end
  -- (a header that claims thousands of channels would have every block below unpack millions of values)
  if nch > 64 then return nil end
  local bps = bits // 8
  local code
  if fmt == 3 then
    code = bps == 8 and "d" or "f"
  else code = ({ big and "b" or "B", "i2", "i3", "i4" })[bps] end
  if not code or bps < 1 then return nil end
  local scale = fmt == 3 and 1 or 2 ^ (bits - 1)
  local step = max(1, floor(sr / 1000))
  local frames = min(floor(data_len / (bps * nch)), floor(max_len * sr))
  file:seek("set", data_pos)
  local env, bin_max, in_bin = {}, 0, 0
  local per = 2048
  local pat = E .. string.rep(code, per * nch)
  local done = 0
  while done < frames do
    Job.pause()
    local n = min(per, frames - done)
    local raw = file:read(n * nch * bps)
    if not raw or #raw < n * nch * bps then break end
    local vals = { string.unpack(n == per and pat or (E .. string.rep(code, n * nch)), raw) }
    local unsigned8 = fmt == 1 and bps == 1 and not big  -- 8-bit WAV is unsigned
    local k = 0
    for _ = 1, n do
      for _ = 1, nch do
        k = k + 1
        local v = vals[k]
        if unsigned8 then v = v - 128 end
        if v < 0 then v = -v end
        if v > bin_max then bin_max = v end
      end
      in_bin = in_bin + 1
      if in_bin >= step then
        env[#env + 1] = bin_max / scale
        bin_max, in_bin = 0, 0
      end
    end
    done = done + n
  end
  if #env < 8 then return nil end
  return env, sr / step
end

function Tr.envelope(path, max_len)
  if not is_audio(path) then return nil end
  local file = io.open(path, "rb")
  if file then
    -- (unparsable: the PCM path below)
    local ok, env, rate = pcall(Tr.parse, file, max_len)
    file:close()
    if ok and env then return env, rate end
  end
  local src = r.PCM_Source_CreateFromFile(path)
  if not src then return nil end
  local sr = r.GetMediaSourceSampleRate(src)
  local nch = max(1, floor(r.GetMediaSourceNumChannels(src) or 1))
  local len = r.GetMediaSourceLength(src)
  if not sr or sr <= 0 or not len or len <= 0 then
    r.PCM_Source_Destroy(src)
    return nil
  end
  len = min(len, max_len)
  local total = floor(len * sr)
  local step = max(1, floor(sr / 1000))
  local env, pos, BS = {}, 0, 16384
  local bin, binmax = 1, 0
  local cnt_in_bin = 0
  while pos < total do
    Job.pause()
    local count, samples = get_peaks(src, sr, pos / sr, nch, min(BS, total - pos))
    if count <= 0 then break end
    for i = 1, count * nch do
      local v = samples[i]
      if v < 0 then v = -v end
      if v > binmax then binmax = v end
      cnt_in_bin = cnt_in_bin + 1
      if cnt_in_bin >= step * nch then
        env[bin] = binmax
        bin = bin + 1
        binmax, cnt_in_bin = 0, 0
      end
    end
    pos = pos + count
  end
  r.PCM_Source_Destroy(src)
  if cnt_in_bin > 0 then env[bin] = binmax end
  return env, sr / step
end

-- onsets in seconds
function Tr.analyze(path)
  local out = {}
  local env, rate = Tr.envelope(path, 120)
  if not env or #env < 8 then return out end
  -- peak-hold with a 25 ms release: low notes (kicks, bass) would otherwise dip at every zero
  -- crossing and look like a new attack each cycle
  local rel = math.exp(-1 / (rate * 0.025))
  local hold = 0
  for i = 1, #env do
    hold = max(env[i], hold * rel)
    env[i] = hold
  end
  local peak = -120
  for i = 1, #env do
    env[i] = 20 * math.log(max(env[i], 1e-6), 10)
    if env[i] > peak then peak = env[i] end
  end
  peak = max(-60, peak)
  -- 0 = only big hits (12 dB rise, top 20 dB), 50 = default (6 dB, 40 dB), 100 = everything (2 dB, 60 dB)
  local amount = clamp(cfg.tr_amt, 0, 100) / 100
  local rise = amount <= 0.5 and (12 - 12 * amount) or (6 - 8 * (amount - 0.5))
  local gate = peak - (20 + 40 * amount)
  local look = max(2, floor(rate * 0.015))
  local min_gap = max(1, floor(rate * 0.040))
  local last = -min_gap
  for i = 2, #env do
    if env[i] > gate and i - last >= min_gap then
      local lo, lk = math.huge, i
      for k = max(1, i - look), i - 1 do
        if env[k] < lo then lo, lk = env[k], k end
      end
      if env[i] - lo >= rise then
        -- (the rise's start, 1 ms pre-roll)
        local j = lk + 1
        while j < i and env[j] - lo < 3 do j = j + 1 end
        out[#out + 1] = max(0, (j - 2) / rate)
        last = i
      end
    end
  end
  -- loud start: onset at 0
  if env[1] > gate and (not out[1] or out[1] > 0.02) then table.insert(out, 1, 0) end
  return out
end

-- background; NONE until done (wait: now)
function Tr.get(path, wait)
  if Info.is_midi(path) then
    local cached = Info.cache[path]
    if not (cached and cached.midi) then return NONE end
    if not cached.onsets then
      cached.onsets = {}
      for _, n in ipairs(cached.midi.notes) do
        if #cached.onsets == 0 or n[1] - cached.onsets[#cached.onsets] > 0.01 then cached.onsets[#cached.onsets + 1] = n[1] end
      end
    end
    return cached.onsets
  end
  local key = path .. "|" .. floor(cfg.tr_amt)
  if Tr.cache[key] then return Tr.cache[key] end
  local jk = "tr " .. key
  Job.start(jk, function()
    local ok, out = pcall(Tr.analyze, path)
    if Tr.n > 100 then Tr.cache, Tr.n = {}, 0 end
    Tr.cache[key], Tr.n = ok and out or {}, Tr.n + 1
  end)
  if wait then Job.finish(jk) end
  return Tr.cache[key] or NONE
end

-- A loop's tempo when neither its metadata nor its name gives one: the whole beats its length can be (1 to 64,
-- whole bars first) at a tempo from 70 to 180, the one its transients fall on a sixteenth grid best -- the end
-- snapped, the length is exactly those beats. Only for what is named as a loop and is 1.5 to 64 seconds long
-- (a one-shot isn't stretched to a tempo). -> bpm, true (estimated); nil
function Info.estimate_bpm(item, info)
  if info.midi or not info.len or info.len < 1.5 or info.len > 64 then return nil end
  local name = base_of(item.path):lower()
  if not (name:find("loop", 1, true) or name:find("groove", 1, true) or name:find("break", 1, true)) then return nil end
  local trs = Tr.get(item.path)
  local best, best_score
  for _, beats in ipairs({ 4, 8, 16, 32, 64, 2, 1, 12, 24, 6, 3 }) do
    local bpm = 60 * beats / info.len
    if bpm >= 70 and bpm <= 180 then
      local step = 15 / bpm                    -- a sixteenth, in seconds
      local off = 0
      for _, t in ipairs(trs) do
        local k = t / step
        off = off + abs(k - floor(k + 0.5))
      end
      -- (on the grid: 0; whole bars a little better than other beat counts, a tempo near 120 than a far one)
      local score = (#trs > 0 and off / #trs or 0) + (beats % 4 == 0 and 0 or 0.08) + abs(math.log(bpm / 120, 2)) * 0.05
      if not best_score or score < best_score then best, best_score = bpm, score end
    end
  end
  return best and floor(best * 100 + 0.5) / 100 or nil
end
-- the tempo a sample is played and inserted to: its metadata's or name's, else (a loop) estimated.
-- -> bpm or nil, whether it was estimated
function Info.bpm(item)
  local info = Info.get(item)
  if info.bpm and info.bpm > 0 then return info.bpm, false end
  if info.bpm_est == nil then
    -- (once its transients are in: read again until then)
    local est = Info.estimate_bpm(item, info)
    if est and next(Tr.get(item.path)) then info.bpm_est = est end
    return est, est ~= nil
  end
  return info.bpm_est or nil, info.bpm_est ~= nil
end

-- next / previous transient; skip_previous steps over the marker that Left would reach.
function Tr.next(path, time, dir, skip_previous)
  local list = Tr.get(path)
  if dir > 0 then
    for _, x in ipairs(list) do
      if x > time + 0.005 then return x end
    end
    return nil
  end
  for i = #list, 1, -1 do
    if list[i] < time - 0.12 then return list[i - (skip_previous and 1 or 0)] or 0 end
  end
  return 0
end

function Tr.nearest(path, time, tol)
  local best, bd
  for _, x in ipairs(Tr.get(path)) do
    local d = abs(x - time)
    if d <= tol and (not bd or d < bd) then best, bd = x, d end
  end
  return best
end

-- razor selection (s) and marker
local Rz = { path = nil, a = nil, b = nil, snap = nil }

function Rz.clear() Rz.a, Rz.b = nil, nil end
function Rz.has(path) return path ~= nil and Rz.path == path and Rz.a ~= nil and Rz.b - Rz.a > 0.001 end
function Rz.range(path, len)
  if Rz.has(path) then return Rz.a, Rz.b end
  return 0, len
end
function Rz.set_file(path)
  if Rz.path ~= path then Rz.path, Rz.a, Rz.b, Rz.snap = path, nil, nil, nil end
end

-- alignment marker: by hand, else the first transient
function Rz.snap_time(path, len, wait)
  local a, b = Rz.range(path, len)
  if Rz.path == path and Rz.snap and Rz.snap >= a and Rz.snap <= b then return Rz.snap, true end
  for _, x in ipairs(Tr.get(path, wait)) do
    if x >= a - 0.002 and x < b then return max(a, x), false end
  end
  return a, false
end

-- the transient-to-transient segment around t
function Rz.segment(path, time, len)
  local a, b = 0, len
  for _, x in ipairs(Tr.get(path)) do
    if x <= time then
      a = x
    else
      b = x
      break
    end
  end
  return a, b
end

-- The selection moved a step (dir 1: right, -1: left). One from transient to transient goes to the next part
-- as many transients long; one set freely moves by its own length. -> whether it moved
function Rz.move(path, len, dir)
  if not Rz.has(path) or not len or len <= 0 then return false end
  local edges = { 0 }
  for _, x in ipairs(Tr.get(path)) do
    if x > edges[#edges] + 0.0005 and x < len - 0.0005 then edges[#edges + 1] = x end
  end
  edges[#edges + 1] = len
  local function edge(t)
    for i, e in ipairs(edges) do
      if abs(e - t) <= 0.002 then return i end
    end
  end
  local i, j = edge(Rz.a), edge(Rz.b)
  local a, b
  if i and j then
    if i + dir < 1 or j + dir > #edges then return false end
    a, b = edges[i + dir], edges[j + dir]
  else
    local size = Rz.b - Rz.a
    a = clamp(Rz.a + size * dir, 0, len - size)
    b = a + size
    if abs(a - Rz.a) < 0.0005 then return false end
  end
  Rz.a, Rz.b, Rz.snap = a, b, nil
  return true
end

-- The waveform's view: the part of the file it shows, as fractions a..b of it (Ctrl+wheel zooms). Back to the
-- whole file with another file.
local Wv = { path = nil, a = 0, b = 1, acc = 0 }
function Wv.set_file(path)
  if Wv.path ~= path then Wv.path, Wv.a, Wv.b, Wv.acc = path, 0, 1, 0 end
end
-- zoomed in (steps > 0) or out around fraction f of the file
function Wv.zoom(steps, f, len)
  local span = Wv.b - Wv.a
  local least = min(1, max(0.02 / max(len, 0.001), 0.0005))
  local new = clamp(span * 0.8 ^ steps, least, 1)
  local a = f - (f - Wv.a) * new / span
  Wv.a = clamp(a, 0, 1 - new)
  Wv.b = Wv.a + new
end
-- the view moved so that a..b (fractions) is in it
function Wv.show(a, b)
  local span = Wv.b - Wv.a
  if span >= 1 then return end
  if b - a > span then a, b = a, a + span end
  if a < Wv.a then Wv.a = a elseif b > Wv.b then Wv.a = b - span end
  Wv.a = clamp(Wv.a, 0, 1 - span)
  Wv.b = Wv.a + span
end

---------------------------------------------------------------------------
-- Preview (SWS CF_Preview)
---------------------------------------------------------------------------

local Pv = { file = nil, playing = false, paused = false, pos = 0 }
local Tn = { locked = nil, detected = nil, mode_src = nil, bypass = false, last_file = nil }

function Pv.tempo_rate(item)
  if not cfg.sync or not item then return 1 end
  local bpm = Info.bpm(item)
  if not bpm or bpm <= 0 then return 1 end
  return r.Master_GetTempo() / bpm * cfg.sync_mult
end

-- tuner lock's semitones (MX Tuner)
function Pv.tuner_shift(rate)
  if not (Tn.locked and Tn.detected) then return 0, false end
  local locked = Tuner.name_to_freq(Tn.locked)
  if not locked then return 0, false end
  local offs = 0
  if cfg.rate_mode == 0 and not cfg.ppitch then offs = -12 * math.log(rate, 2) end
  local dist = Tuner.min_semis(Tn.detected, locked, offs - cfg.pitch)
  if cfg.pitch_mode == 2 then dist = floor(2 * dist + 0.5) / 2 end
  if cfg.pitch_mode == 3 then dist = floor(dist + 0.5) end
  return dist, cfg.rate_mode == 1
end

-- preview / insert values
function Pv.values(item)
  local rate = cfg.rate * Pv.tempo_rate(item)
  local pitch = cfg.pitch
  local shift, by_rate = Pv.tuner_shift(rate)
  local ppitch = cfg.ppitch
  if by_rate then
    rate = rate * 2 ^ (shift / 12)
    ppitch = false
  else
    pitch = pitch + shift
  end
  return rate, pitch, ppitch
end

function Pv.apply()
  if not (Pv.p and Pv.item) then return end
  local rate, pitch, ppitch = Pv.values(Pv.item)
  r.CF_Preview_SetValue(Pv.p, "D_VOLUME", cfg.vol_db <= -60 and 0 or 10 ^ (cfg.vol_db / 20))
  r.CF_Preview_SetValue(Pv.p, "D_PLAYRATE", clamp(rate, 0.01, 100))
  r.CF_Preview_SetValue(Pv.p, "D_PITCH", pitch)
  r.CF_Preview_SetValue(Pv.p, "B_PPITCH", ppitch and 1 or 0)
  r.CF_Preview_SetValue(Pv.p, "I_PITCHMODE", tonumber(cfg.stretch) or -1)   -- (the stretch algorithm)
  r.CF_Preview_SetValue(Pv.p, "B_LOOP", (cfg.loop and not Rz.has(Pv.file)) and 1 or 0)
end

function Pv.set_pitch(value)
  value = clamp(value, -24, 24)
  if value == cfg.pitch then return end
  cfg.pitch = value
  save_cfg("pitch")
  Pv.apply()
end

-- A MIDI file has to play through an instrument: as REAPER's Media Explorer, through a record-armed track
-- with a MIDI input (the instrument you play); else (or with "MIDI: sine") a hidden track of the Browser's own
-- with ReaSynth (a plain sine), removed again when the preview stops.
function Pv.midi_track()
  if cfg.midi_preview ~= "sine" then
    for i = 0, r.CountTracks(0) - 1 do
      local tr = r.GetTrack(0, i)
      if r.GetMediaTrackInfo_Value(tr, "I_RECARM") == 1 and r.GetMediaTrackInfo_Value(tr, "I_RECINPUT") >= 4096 then return tr end
    end
  end
  if Pv.sine_tr and r.ValidatePtr2(0, Pv.sine_tr, "MediaTrack*") then return Pv.sine_tr end
  r.PreventUIRefresh(1)
  r.InsertTrackAtIndex(r.CountTracks(0), false)
  local tr = r.GetTrack(0, r.CountTracks(0) - 1)
  r.GetSetMediaTrackInfo_String(tr, "P_NAME", "MXS Browser: MIDI preview", true)
  r.SetMediaTrackInfo_Value(tr, "B_SHOWINTCP", 0)
  r.SetMediaTrackInfo_Value(tr, "B_SHOWINMIXER", 0)
  r.TrackFX_AddByName(tr, "ReaSynth (Cockos)", false, -1)
  r.PreventUIRefresh(-1)
  Pv.sine_tr = tr
  return tr
end
function Pv.release_sine()
  local tr = Pv.sine_tr
  Pv.sine_tr = nil
  if tr and r.ValidatePtr2(0, tr, "MediaTrack*") then
    r.PreventUIRefresh(1)
    r.DeleteTrack(tr)
    r.PreventUIRefresh(-1)
  end
end

function Pv.stop(keep_pos)
  if Pv.p then r.CF_Preview_Stop(Pv.p) end
  Pv.release_sine()
  Pv.p = nil
  if Pv.src then r.PCM_Source_Destroy(Pv.src) end
  Pv.src = nil
  Pv.playing = false
  if not keep_pos then Pv.pos, Pv.paused = 0, false end
end

-- Why a file gives REAPER nothing to play. REAPER opens these without an error,
-- as zero seconds of audio, so the preview was silent with no word as to why.
local function unplayable_reason(path)
  local file = io.open(path, "rb")
  if not file then return "the file is missing (moved or deleted since it was indexed)" end
  local head = file:read(4096) or ""
  file:close()
  local ext = ext_of(path)
  if PRESET_EXT[ext] then return "it is a plug-in preset, not audio: load it in its plug-in" end
  if not is_audio(path) then return "it is not an audio file" end
  if head:sub(1, 4) == "FORM" and head:sub(9, 12) == "AIFC" then
    -- AIFF-C names its compression in the COMM chunk, 22 bytes in
    local i = head:find("COMM", 13, true)
    local comp = i and head:sub(i + 26, i + 29)
    if comp == "able" then return "it is compressed with a codec only its maker's software can play (a pack sample)" end
    if comp then return "REAPER cannot decode its AIFF-C compression (\"" .. comp .. "\")" end
  end
  return "REAPER cannot decode it"
end

function Pv.play(item, pos)
  if not HAS_SWS or not item or not item.path then return end
  Pv.stop(true)
  if not is_audio(item.path) then
    UI.flash = { text = "Can't preview " .. (item.path:match("([^/\\]+)$") or item.path) .. ": " .. unplayable_reason(item.path),
      t = r.time_precise() }
    return
  end
  local src = r.PCM_Source_CreateFromFile(item.path)
  if not src then return end
  if (r.GetMediaSourceLength(src) or 0) <= 0 and (r.GetMediaSourceSampleRate(src) or 0) <= 0 then
    r.PCM_Source_Destroy(src)
    UI.flash = { text = "Can't preview " .. (item.path:match("([^/\\]+)$") or item.path) .. ": " .. unplayable_reason(item.path),
      t = r.time_precise() }
    return
  end
  Pv.src, Pv.item, Pv.file = src, item, item.path
  Pv.p = r.CF_CreatePreview(src)
  if not Pv.p then
    r.PCM_Source_Destroy(src)
    Pv.src = nil
    return
  end
  local out_tr = cfg.through_track and r.GetSelectedTrack(0, 0)
  if Info.is_midi(item.path) and not out_tr then out_tr = Pv.midi_track() end
  if out_tr then r.CF_Preview_SetOutputTrack(Pv.p, 0, out_tr) end
  Pv.apply()
  local from_start = not pos or pos == 0 or (Rz.has(item.path) and pos == Rz.a)
  if Rz.has(item.path) and (not pos or pos < Rz.a or pos >= Rz.b) then pos = Rz.a end
  if from_start then pos = (pos or 0) + Pv.in_time_offset(item) end
  r.CF_Preview_SetValue(Pv.p, "D_POSITION", pos or 0)
  r.CF_Preview_Play(Pv.p)
  Pv.playing, Pv.paused = true, false
  Played.mark(item.path)
end

-- Started while the project plays, a loop synced to its tempo starts in time with it: its start sits on beat 1
-- of the bar, as if it had started there and kept looping, so it plays at once from the matching point -- not
-- wherever the click happened to land. A one-shot (no tempo) starts from its start. -> seconds into the sample
-- (the selection's) to start at; 0 when not so
function Pv.in_time_offset(item)
  if not (cfg.in_time and cfg.sync) or r.GetPlayState() & 1 == 0 then return 0 end
  local bpm = Info.bpm(item)
  if not bpm then return 0 end
  local a, b = Rz.range(item.path, Info.get(item).len or 0)
  local span = b - a
  if span <= 0 then return 0 end
  -- (the position the next audio block plays: the preview starts with it)
  local now = r.GetPlayPosition2()
  local _, measure = r.TimeMap2_timeToBeats(0, now)
  local bar_start = r.TimeMap2_beatsToTime(0, 0, measure)
  local rate = Pv.values(item)
  return ((now - bar_start) * rate) % span
end

-- from the selection's start
function Pv.replay(item)
  if item then Pv.play(item, Rz.has(item.path) and Rz.a or 0) end
end

-- transient jump while playing, else replay
function Pv.step(item, dir, skip_previous)
  if not item then return end
  if Pv.playing and Pv.file == item.path then
    local time = Tr.next(item.path, Pv.position(), dir, skip_previous)
    if Rz.has(item.path) and time and (time < Rz.a or time >= Rz.b) then time = dir > 0 and nil or Rz.a end
    if time then
      r.CF_Preview_SetValue(Pv.p, "D_POSITION", time)
      Pv.pos = time
    else
      Pv.stop()
    end
  else
    Pv.replay(item)
  end
end

function Pv.toggle(item)
  if Pv.playing then Pv.stop() else Pv.play(item, Pv.paused and Pv.pos or 0) end
end

function Pv.pause()
  if Pv.playing then
    Pv.pos = Pv.position()
    Pv.stop(true)
    Pv.paused = true
  elseif Pv.paused and Pv.item then
    Pv.play(Pv.item, Pv.pos)
  end
end

function Pv.position()
  if not Pv.p then return Pv.pos end
  local ok, v = r.CF_Preview_GetValue(Pv.p, "D_POSITION")
  if ok then Pv.pos = v end
  return Pv.pos
end

-- (SWS destroys the preview at its end)
function Pv.update()
  if not Pv.p then return end
  local ok, pos = r.CF_Preview_GetValue(Pv.p, "D_POSITION")
  if not ok then
    Pv.p = nil
    Pv.release_sine()
    if Pv.src then r.PCM_Source_Destroy(Pv.src) end
    Pv.src, Pv.playing, Pv.pos = nil, false, 0
    return
  end
  Pv.pos = pos
  -- (a selection limits playback)
  if Rz.has(Pv.file) and pos >= Rz.b then
    if cfg.loop then
      r.CF_Preview_SetValue(Pv.p, "D_POSITION", Rz.a)
      Pv.pos = Rz.a
    else
      Pv.stop()
    end
  end
end

---------------------------------------------------------------------------
-- Tuner: metadata, file name, then algorithm
---------------------------------------------------------------------------

function Tn.detect(item)
  Tn.detected, Tn.mode_src, Tn.req = nil, nil, item and item.path
  Job.stop("pitch")
  if not Tn.req then return end
  local path = Tn.req
  if not Tn.bypass then
    local freq = cfg.parse_meta and Tuner.pitch_from_key(Info.get(item).key)
    if freq then
      Tn.detected, Tn.mode_src = freq, "metadata"
      return
    end
    freq = cfg.parse_name and Tuner.pitch_from_name(path)
    if freq then
      Tn.detected, Tn.mode_src = freq, "file name"
      return
    end
  end
  if ext_of(path) == "mid" or ext_of(path) == "midi" then return end
  local ftc = cfg.algo == 1
  Job.start("pitch", function()
    local ok, f = pcall(ftc and Tuner.pitch_ftc or Tuner.pitch_fft, path)
    if ok and f and f > 0 and Tn.req == path then
      Tn.detected, Tn.mode_src = f, ftc and "FTC algorithm" or "FFT algorithm"
      Pv.apply()
    end
  end)
end

-- key shown, with the pitch shift
function Tn.current_name(item)
  if not Tn.detected then return nil end
  local rate, pitch, ppitch = Pv.values(item)
  local offs = pitch + ((not ppitch) and 12 * math.log(rate, 2) or 0)
  return Tuner.freq_to_name(Tn.detected, offs)
end

---------------------------------------------------------------------------
-- Waveform peaks
---------------------------------------------------------------------------

local Wave = { cache = {}, n = 0 }
function Wave.build(path, cols)
  if not is_audio(path) then return nil end
  local src = r.PCM_Source_CreateFromFile(path)
  if not src then return nil end
  local len = r.GetMediaSourceLength(src)
  local nch = max(1, r.GetMediaSourceNumChannels(src) or 1)
  if not len or len <= 0 then
    r.PCM_Source_Destroy(src)
    return nil
  end
  if r.PCM_Source_BuildPeaks(src, 0) ~= 0 then
    local g = 0
    while r.PCM_Source_BuildPeaks(src, 1) ~= 0 and g < 5000 do
      g = g + 1
      Job.pause()
    end
    r.PCM_Source_BuildPeaks(src, 2)
  end
  local count, samples = get_peaks(src, cols / len, 0, nch, cols)
  r.PCM_Source_Destroy(src)
  -- each column: the loudest of its channels (out[i]), and its highest and lowest sample (hi / lo, drawn)
  local out = { len = len, hi = {}, lo = {} }
  for i = 1, cols do
    local m, h, l = 0, 0, 0
    if i <= count then
      h, l = -1, 1
      for ch = 1, nch do
        local hi, lo = samples[(i - 1) * nch + ch] or 0, samples[cols * nch + (i - 1) * nch + ch] or 0
        m = max(m, abs(hi), abs(lo))
        if hi > h then h = hi end
        if lo < l then l = lo end
      end
    end
    out[i], out.hi[i], out.lo[i] = m, h, l
  end
  return out
end
-- Background peaks may be requested by the UI before they are ready. Failed builds retry after two seconds.
function Wave.peaks(path, cols, wait)
  if not path or cols < 2 then return nil end
  local key = path .. "|" .. cols
  local cached = Wave.cache[key]
  if cached and (cached.len or r.time_precise() < cached.retry) then return cached.len and cached or nil end
  local jk = "wave " .. key
  Job.start(jk, function()
    local ok, out = pcall(Wave.build, path, cols)
    if Wave.n > 200 then Wave.cache, Wave.n = {}, 0 end
    Wave.cache[key], Wave.n = (ok and out) or { retry = r.time_precise() + 2 }, Wave.n + 1
  end)
  if wait then Job.finish(jk) end
  cached = Wave.cache[key]
  return cached and cached.len and cached or nil
end
-- (drawn smooth, a column a pixel: U.draw_peaks)
function Wave.draw(pk, x, y, w, h, color, alpha, a, b)
  if not (pk and pk.hi) then return end
  col(color, alpha)
  U.draw_peaks(pk, a or 0, b or 1, 1, x, y, w, h)
end

------------------------------------------------------------------------
-- Sidebar: Collections / Categories / Places
------------------------------------------------------------------------

local Side = { sel = nil, scroll = 0 }

function Side.build()
  local col_e, cat_e, place_e = {}, {}, {}
  col_e[#col_e + 1] = { id = "sample_favorites", label = "Sample Favorites", kind = "sample_favorites", icon = "favorite" }
  for _, f in ipairs(Data.folders) do
    -- (Favorites: the same star as Sample Favorites)
    col_e[#col_e + 1] = { id = "folder:" .. f.name, label = f.name, kind = "list", items = f.items, folder = f.name,
      icon = f.name:lower():find("favorite") and "favorite" or "star" }
  end
  col_e[#col_e + 1] = { id = "hidden", label = "Hidden", kind = "hidden", icon = "hidden" }
  local function plug(filter)
    local t = {}
    for _, plugin in ipairs(Data.plugins) do
      if filter(plugin) then t[#t + 1] = plugin end
    end
    return t
  end
  cat_e = {
    { id = "all", label = "All results", kind = "all", icon = "search" },
    { id = "plugins", label = "Plug-ins", kind = "vendors", items = Data.plugins, icon = "plug" },
    { id = "inst", label = "Instruments", kind = "vendors", items = plug(function(p) return p.inst end), icon = "plug" },
    { id = "fx", label = "Audio Effects", kind = "vendors", items = plug(function(p) return not p.inst end), icon = "plug" },
    { id = "vst3", label = "VST3", kind = "vendors", items = plug(function(p) return p.typ == "VST3" end), icon = "plug" },
    { id = "vst", label = "VST", kind = "vendors", items = plug(function(p) return p.typ == "VST" end), icon = "plug" },
    { id = "clap", label = "CLAP", kind = "vendors", items = plug(function(p) return p.typ == "CLAP" end), icon = "plug" },
    { id = "js", label = "JS", kind = "vendors", items = plug(function(p) return p.typ == "JS" end), icon = "plug" },
    { id = "scripts", label = "Scripts", kind = "vendors", items = Data.scripts or {}, icon = "script" },
    { id = "devices", label = "Rack Devices", kind = "list", items = plug(function(p) return p.device end), icon = "plug" },
    { id = "chains", label = "FX Chains", kind = "dir", root = RES .. SEP .. "FXChains", exts = { rfxchain = true }, icon = "chain" },
    { id = "templates", label = "Track Templates", kind = "dir", root = RES .. SEP .. "TrackTemplates",
      exts = { rtracktemplate = true }, icon = "chain" },
  }
  for _, db in ipairs(Data.dbs) do
    local id = "db:" .. db.file
    place_e[#place_e + 1] = { id = id, label = Places.label(id, db.name), original_label = db.name,
      kind = "db", db = db.file, icon = "db", rename_id = id }
  end
  for _, p in ipairs(Places.list()) do
    local id = "place:" .. p
    local name = p:match("([^/\\]+)[/\\]?$") or p
    place_e[#place_e + 1] = { id = id, label = Places.label(id, name), original_label = name,
      kind = "dir", root = p, exts = AUDIO, icon = "dir", user = true, rename_id = id }
  end
  local proj = r.GetProjectPath("")
  if proj ~= "" then
    place_e[#place_e + 1] = { id = "project", label = Places.label("project", "Current Project"),
      original_label = "Current Project", kind = "dir", root = proj, exts = AUDIO, icon = "dir", rename_id = "project" }
  end
  -- "Open location in browser" on a file no place holds: its folder, for this session only
  if Side.location then place_e[#place_e + 1] = Side.location end
  place_e[#place_e + 1] = { id = "addplace", label = "Add Folder…", kind = "action", icon = "add" }
  Side.sections = { { title = "Collections", entries = col_e, add = true }, { title = "Categories", entries = cat_e },
    { title = "Places", entries = place_e } }
  Side.by_id = {}
  for _, section in ipairs(Side.sections) do
    for _, entry in ipairs(section.entries) do Side.by_id[entry.id] = entry end
  end
  local last = r.GetExtState(EXT, "side_sel")
  Side.sel = Side.by_id[last] or Side.by_id["plugins"]
end

---------------------------------------------------------------------
-- Content list and search
---------------------------------------------------------------------

local List = { rows = {}, sel = 1, scroll = 0, open = {}, query = "", focus = false, results = nil }

-- a row's favorite: true / false, or nil for what can't be one (plug-ins: the Favorites collection; samples:
-- Sample Favorites)
function List.is_fav(row)
  if row.kind == "fx" and row.item and Data.folder_item(row.item) then return Data.fav_fx and Data.fav_fx[row.item] == true end
  if row.kind == "file" and row.path then return Data.favorite_set[row.path] == true end
  return nil
end


local function plugin_row(plugin, depth)
  if plugin.kind == "script" then
    return { kind = "script", label = plugin.name, info = plugin.section ~= 0 and plugin.sect_name or "", item = plugin, depth = depth }
  end
  return { kind = "fx", label = plugin.name, info = plugin.typ .. (plugin.inst and " instrument" or ""), item = plugin, depth = depth }
end

local function file_kind(path)
  local e = ext_of(path)
  if e == "rfxchain" then return "chain" end
  if e == "rtracktemplate" then return "template" end
  return "file"
end

function List.build_tree()
  local side = Side.sel
  local rows = {}
  if not side then
    List.rows = rows
    return
  end
  if side.kind == "sample_favorites" then
    for _, path in ipairs(Data.sample_favorites) do
      rows[#rows + 1] = { kind = "file", label = path:match("([^/\\]+)$") or path,
        path = path, item = { path = path }, depth = 0 }
    end
  elseif side.kind == "hidden" then
    local by_add, by_path = {}, {}
    for _, plugin in ipairs(Data.plugins) do by_add[plugin.add] = plugin end
    for _, p in ipairs(Data.scripts or {}) do by_path[p.path] = p end
    for _, k in ipairs(Data.hidden_list) do
      local add, path = k:match("^fx:(.+)$"), k:match("^file:(.+)$")
      if add and by_add[add] then
        rows[#rows + 1] = plugin_row(by_add[add], 0)
      elseif path and by_path[path] then
        rows[#rows + 1] = plugin_row(by_path[path], 0)
      elseif path then
        rows[#rows + 1] = { kind = file_kind(path), label = path:match("([^/\\]+)$") or path, path = path,
          item = { path = path }, depth = 0 }
      end
    end
    if #rows == 0 then rows[#rows + 1] = { kind = "note", label = "Nothing hidden (right-click an item: Hide)", depth = 0 } end
  elseif side.kind == "list" then
    for _, item in ipairs(side.items) do
      if not Data.is_hidden(item) then rows[#rows + 1] = plugin_row(item, 0) end
    end
  elseif side.kind == "vendors" then
    local by, order = {}, {}
    local label = {}
    for _, item in ipairs(side.items) do
      local v = item.vendor:lower()   -- "DADA LIFE" and "Dada Life" are one vendor
      if not Data.is_hidden(item) then
        if not by[v] then
          by[v] = {}
          order[#order + 1] = v
          label[v] = item.vendor
        end
        table.insert(by[v], item)
      end
    end
    table.sort(order)
    for _, v in ipairs(order) do
      local key = side.id .. "|" .. v
      rows[#rows + 1] = { kind = "group", label = label[v], key = key, depth = 0, info = tostring(#by[v]) }
      if List.open[key] then
        for _, p in ipairs(by[v]) do rows[#rows + 1] = plugin_row(p, 1) end
      end
    end
  elseif side.kind == "dir" or side.kind == "db" then
    local roots = {}
    if side.kind == "dir" then
      roots = { side.root }
    else
      local next_line, close_db = read_lines(side.db)
      for line in next_line do
        local p = line:match('^PATH "(.*)"')
        if p then
          roots[#roots + 1] = (p:gsub("[/\\]$", ""))
        elseif line:match("^FILE") then
          break
        end
      end
      close_db()
    end
    local exts = side.exts or AUDIO
    local function add_dir(dir, depth)
      local dirs, files = list_dir(dir)
      for _, d in ipairs(dirs) do
        local full = dir .. SEP .. d
        rows[#rows + 1] = { kind = "dir", label = d, path = full, depth = depth }
        if List.open[full] then add_dir(full, depth + 1) end
      end
      for _, file in ipairs(files) do
        if exts[ext_of(file)] then
          local full = dir .. SEP .. file
          rows[#rows + 1] = { kind = file_kind(full), label = file, path = full, depth = depth, item = { path = full } }
        end
      end
    end
    for _, root in ipairs(roots) do
      if #roots > 1 or side.kind == "db" then
        local ok = r.EnumerateFiles(root, 0) or r.EnumerateSubdirectories(root, 0)
        rows[#rows + 1] = { kind = "dir", label = root, path = root, depth = 0, missing = not ok }
        if List.open[root] and ok then add_dir(root, 1) end
      else
        add_dir(root, 0)
      end
    end
    if side.kind == "db" then
      rows[#rows + 1] = { kind = "note", label = "Type to search this database (" .. side.label .. ")", depth = 0 }
    end
  elseif side.kind == "all" then
    rows[#rows + 1] = { kind = "note", label = "Type to search plug-ins, FX chains, templates and samples", depth = 0 }
  end
  List.rows = rows
end

-- search: plug-ins at once, files / databases as a job
local Search = {}

-- (after Search: a sample unstarred in Sample Favorites leaves the list at once)
function List.toggle_fav(row)
  if row.kind == "file" then
    Data.toggle_sample_favorite(row.path)
    if Side.sel and Side.sel.id == "sample_favorites" then Search.start() end
    return
  end
  local ok, err
  if Data.fav_fx[row.item] then
    for _, folder in ipairs(Data.folders) do
      if folder.name:lower():find("favorite") then
        for _, q in ipairs(folder.items) do
          if q == row.item then ok, err = Data.remove_from_folder(folder.name, row.item) end
        end
      end
    end
  else
    ok, err = Data.add_to_folder(Data.fav_folder or "Favorites", row.item)
  end
  local keep = Side.sel and Side.sel.id
  Data.load_folders()
  Side.build()
  if keep and Side.by_id[keep] then Side.sel = Side.by_id[keep] end
  Search.start()
  if not ok and err then r.MB(err, TITLE, 0) end
end

local function terms_of(q)
  local t = {}
  for w in q:lower():gmatch("%S+") do t[#t + 1] = w end
  return t
end
local function matches(text, terms)
  text = text:lower()
  for _, w in ipairs(terms) do
    if not text:find(w, 1, true) then return false end
  end
  return true
end

local function search_jobs(side)
  local jobs = {}
  if side.kind == "dir" then jobs[#jobs + 1] = { dir = side.root, exts = side.exts, sub = cfg.sub or side.id == "chains" or side.id == "templates" } end
  if side.kind == "db" then jobs[#jobs + 1] = { db = side.db } end
  if side.kind == "all" then
    jobs[#jobs + 1] = { dir = RES .. SEP .. "FXChains", exts = { rfxchain = true }, sub = true }
    jobs[#jobs + 1] = { dir = RES .. SEP .. "TrackTemplates", exts = { rtracktemplate = true }, sub = true }
    for _, p in ipairs(Places.list()) do jobs[#jobs + 1] = { dir = p, exts = AUDIO, sub = true } end
    for _, db in ipairs(Data.dbs) do jobs[#jobs + 1] = { db = db.file } end
  end
  return jobs
end

local function search_database(path, terms, add_file, full, set_close)
  local last_path, n = nil, 0
  local function flush(data)
    if not last_path then return end
    local hay = last_path:match("([^/\\]+)$") or ""
    local extra
    if data then
      hay = hay .. " " .. (data:match('"t:([^"]*)"') or data:match("%st:(%S+)") or "") .. " " ..
        (data:match('"d:([^"]*)"') or "") .. " " .. (data:match('"g:([^"]*)"') or data:match("%sg:(%S+)") or "")
      -- length as h:m:s.ms, m:s.ms or s.ms
      local len
      local l = data:match("%sl:([%d:%.]+)")
      if l then
        len = 0
        for part in l:gmatch("[^:]+") do len = len * 60 + (tonumber(part) or 0) end
      end
      extra = { bpm = tonumber(data:match("%sp:([%d%.]+)") or ""), key = data:match("%sk:(%S+)"), len = len }
    end
    if matches(hay, terms) then add_file(last_path, extra) end
    last_path = nil
  end
  local next_line, close_db = read_lines(path)
  set_close(close_db)
  for line in next_line do
    n = n + 1
    if n % 400 == 0 then Job.pause() end
    local path = line:match('^FILE "(.-)"')
    if path then
      flush()
      -- Media Explorer paths from another operating system cannot be used here.
      if IS_WIN == (path:match("^%a:[\\/]") ~= nil or path:match("^\\\\") ~= nil) then last_path = path end
    elseif line:match("^DATA") then
      flush(line)
    end
    if full() then break end
  end
  close_db()
  set_close(nil)
  flush()
end

function Search.start()
  List.results = nil
  Job.stop("search")
  local typed = List.query
  if (typed == "") ~= (Played.last_query_empty ~= false) then Played.search = {} end
  Played.last_query_empty = typed == ""
  if typed == "" then
    List.build_tree()
    return
  end
  local terms = terms_of(typed)
  local side = Side.sel
  local res = {}
  List.results = res
  local function add(row)
    if #res < 3000 then res[#res + 1] = row end
  end
  if side.kind == "hidden" then
    List.build_tree()
    for _, row in ipairs(List.rows) do
      if row.item and matches(row.label, terms) then add(row) end
    end
    return
  end
  if side.kind == "sample_favorites" then
    for _, path in ipairs(Data.sample_favorites) do
      local name = path:match("([^/\\]+)$") or path
      if matches(name, terms) then add({ kind = "file", label = name, path = path, item = { path = path }, depth = 0 }) end
    end
    return
  end
  -- plug-ins
  local plist
  if side.kind == "list" or side.kind == "vendors" then
    plist = side.items
  elseif side.kind == "all" then plist = Data.plugins end
  if plist then
    for _, p in ipairs(plist) do
      if matches(p.name .. " " .. p.vendor .. " " .. (p.typ or "script") .. " " .. (Data.nick(p) or ""), terms) then add(plugin_row(p, 0)) end
    end
  end
  -- favorites on top (in their order otherwise); a favorite sample found later joins them
  local favs, rest = {}, {}
  for _, row in ipairs(res) do
    if List.is_fav(row) then
      favs[#favs + 1] = row
    else
      rest[#rest + 1] = row
    end
  end
  for i = 1, #res do res[i] = nil end
  for _, row in ipairs(favs) do res[#res + 1] = row end
  for _, row in ipairs(rest) do res[#res + 1] = row end
  local nfav = #favs
  if side.kind == "all" and cfg.scripts_in_all then
    for _, p in ipairs(Data.scripts or {}) do
      if matches(p.name .. " " .. p.vendor .. " script", terms) then add(plugin_row(p, 0)) end
    end
  end
  -- files (a job)
  local jobs = search_jobs(side)
  if #jobs == 0 then return end
  local close_db
  Job.start("search", function()
    local seen = {}
    local function add_file(path, extra)
      if seen[path] or #res >= 3000 then return end
      seen[path] = true
      local row = { kind = file_kind(path), label = path:match("([^/\\]+)$") or path, path = path, depth = 0,
        item = { path = path, bpm = extra and extra.bpm, key = extra and extra.key, len = extra and extra.len } }
      if extra and (extra.bpm or extra.key) then
        row.info = (extra.bpm and (floor(extra.bpm + 0.5) .. " BPM") or "") .. (extra.key and ("  " .. extra.key) or "")
      end
      if Data.favorite_set[path] then
        nfav = nfav + 1
        table.insert(res, nfav, row)
      else
        res[#res + 1] = row
      end
    end
    local function walk(dir, exts, sub, depth)
      local dirs, files = list_dir(dir)
      for _, file in ipairs(files) do
        if exts[ext_of(file)] and matches(file, terms) then add_file(dir .. SEP .. file) end
      end
      Job.pause()
      if sub and depth < 10 then
        for _, d in ipairs(dirs) do walk(dir .. SEP .. d, exts, sub, depth + 1) end
      end
    end
    for _, job in ipairs(jobs) do
      if #res >= 3000 then break end
      local listed = job.dir and Index.of(job.dir)
      if listed then
        -- (from the index: no disk)
        local exts = job.exts or AUDIO
        for _, d in ipairs(listed) do
          if job.sub or d.depth == 0 then
            for _, file in ipairs(d.names) do
              if exts[ext_of(file)] and matches(file, terms) then add_file(d.dir .. SEP .. file) end
            end
            Job.pause()
            if #res >= 3000 then break end
          end
        end
      elseif job.dir then
        walk(job.dir, job.exts or AUDIO, job.sub, 0)
      else
        local dbi = Index.db(job.db)
        if dbi then
          Index.db_search(job.db, dbi, terms, matches, add_file, function() return #res >= 3000 end,
            function(close) close_db = close end, Job.pause)
        else
          search_database(job.db, terms, add_file, function() return #res >= 3000 end,
            function(close) close_db = close end)
        end
      end
    end
  end, function()
    -- A canceled coroutine may be paused midway through a database file.
    if close_db then close_db() end
  end)
end


---------------------------------------------------------------------------
-- Filters and sorting: a panel of tag groups under
-- the search field (its header always shown, the tags folded away behind a
-- triangle), and a bar of columns to sort the list by. They work on whatever
-- the list shows -- search results, a collection, a folder tree (where each
-- folder's own files are filtered and sorted, and the folders stay put).
-- Nothing is filtered or sorted until a tag or a column is chosen.
-- Within a group a click picks that tag alone and Ctrl+click adds one;
-- groups narrow each other. A result with no value for a group in use
-- (a sample with no known key, under a Key filter) is left out.
---------------------------------------------------------------------------

local Flt = { on = {}, sort = nil, desc = false, ver = 0, cache = nil, len_done = nil }

local TYPE_ORDER = { "Sample", "MIDI", "Preset", "Plug-in", "Script", "FX chain", "Template", "Other" }
local KEYS = { "C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B" }
local KEY_INDEX = {}
for i, k in ipairs(KEYS) do KEY_INDEX[k] = i end
local SHARPS = { Db = "C#", Eb = "D#", Gb = "F#", Ab = "G#", Bb = "A#", Cb = "B", Fb = "E", ["E#"] = "F", ["B#"] = "C" }
local TEMPO = { "Under 90", "90-110", "110-130", "130-150", "Over 150" }
local LENGTH = { "Under 1 s", "1-4 s", "4-30 s", "Over 30 s" }

local function type_of(row)
  if row.kind == "fx" then return "Plug-in" end
  if row.kind == "script" then return "Script" end
  if row.kind == "chain" then return "FX chain" end
  if row.kind == "template" then return "Template" end
  local e = ext_of(row.path or "")
  if e == "mid" or e == "midi" then return "MIDI" end
  if PRESET_EXT[e] then return "Preset" end
  if AUDIO[e] then return "Sample" end
  return "Other"
end

-- "F#m", "C", "Bb minor", "Ebmaj" -> "F#m", "C", "A#m", "D#"; anything else nil.
-- `need_mode`: a bare root ("C") is not enough (a file name's last word).
function Flt.parse_key(text, need_mode)
  if not text or text == "" then return nil end
  local root, acc, rest = text:match("^%s*([A-Ga-g])([#b]?)[%s_%-]*(.-)%s*$")
  if not root then return nil end
  root = root:upper() .. acc
  root = SHARPS[root] or root
  if not KEY_INDEX[root] then return nil end
  local low = rest:lower()
  if rest == "m" or low == "min" or low == "minor" then return root .. "m" end
  if rest == "" and need_mode then return nil end
  if rest == "" or rest == "M" or low == "maj" or low == "major" then return root end
  return nil
end

-- the tempo a file name gives (as Info.get reads it)
local function name_bpm(name) return Info.name_bpm(name) end

-- the key a file name gives: a word like "Fmin", "F#m" or "Ebmaj" anywhere, or a
-- bare root as the last word of a loop's name ("Guitar_80_03_C") -- a bare
-- letter anywhere else is as likely to be "Kick A".
local function name_key(name, has_bpm)
  local words = {}
  for w in name:gmatch("[^%s_%-%.%(%)%[%]]+") do words[#words + 1] = w end
  for _, w in ipairs(words) do
    if w:match("^[A-G]") then
      local k = Flt.parse_key(w, true)
      if k then return k end
    end
  end
  local last = words[#words]
  if has_bpm and last and last:match("^[A-G][#b]?$") then return Flt.parse_key(last) end
  return nil
end

local function bucket(v, edges, labels)
  for i, edge in ipairs(edges) do
    if v < edge then return labels[i] end
  end
  return labels[#labels]
end
local function tempo_tag(bpm) return bpm and bucket(bpm, { 90, 110, 130, 150 }, TEMPO) end
local function length_tag(len) return len and len > 0 and bucket(len, { 1, 4, 30 }, LENGTH) or nil end

-- what the filters know about a result (kept on the row)
function Flt.meta(row)
  local meta = row.flt
  if meta then return meta end
  local it = row.item or {}
  meta = { type = type_of(row), bpm = it.bpm, key = Flt.parse_key(it.key), len = it.len }
  if row.path and (row.kind == "file" or row.kind == "chain" or row.kind == "template") then
    meta.ext = ext_of(row.path):upper()
  end
  if row.kind == "file" and row.path then
    local name = base_of(row.path)
    meta.bpm = meta.bpm or name_bpm(name)
    meta.key = meta.key or name_key(name, meta.bpm ~= nil)
    local c = Info.cache[row.path]
    if c then
      meta.len = meta.len or c.len
      meta.bpm = meta.bpm or c.bpm
      meta.key = meta.key or Flt.parse_key(c.key)
    end
  end
  row.flt = meta
  return meta
end

Flt.groups = {
  { id = "type", label = "Type", tag = function(m) return m.type end, order = TYPE_ORDER },
  { id = "format", label = "Format", tag = function(m) return m.ext end },
  { id = "key", label = "Key", tag = function(m) return m.key end,
    rank = function(t) return (KEY_INDEX[t:gsub("m$", "")] or 99) + (t:match("m$") and 12 or 0) end },
  { id = "tempo", label = "Tempo", tag = function(m) return tempo_tag(m.bpm) end, order = TEMPO },
  { id = "length", label = "Length", tag = function(m) return length_tag(m.len) end, order = LENGTH, always = true },
}

Flt.columns = {
  { id = "name", label = "Name" },
  { id = "type", label = "Type" },
  { id = "key", label = "Key" },
  { id = "bpm", label = "BPM" },
  { id = "length", label = "Length" },
}

function Flt.count()
  local n = 0
  for _, sel in pairs(Flt.on) do
    for _ in pairs(sel) do n = n + 1 end
  end
  return n
end
function Flt.active() return Flt.sort ~= nil or next(Flt.on) ~= nil end

function Flt.changed()
  Flt.ver = Flt.ver + 1
  List.sel, List.scroll = 1, 0
end

-- a click picks the tag alone (or, picked alone already, drops it); Ctrl+click adds or removes it
function Flt.toggle(gid, tag, add)
  local sel = Flt.on[gid] or {}
  if add then
    sel[tag] = not sel[tag] or nil
  else
    local only = sel[tag] and next(sel, next(sel)) == nil
    sel = {}
    if not only then sel[tag] = true end
  end
  Flt.on[gid] = next(sel) and sel or nil
  Flt.changed()
end

-- a column click: ascending, then descending, then back to the results as found
function Flt.sort_by(id)
  if Flt.sort ~= id then
    Flt.sort, Flt.desc = id, false
  elseif not Flt.desc then
    Flt.desc = true
  else Flt.sort, Flt.desc = nil, false end
  Flt.changed()
end

function Flt.clear()
  Flt.on, Flt.sort, Flt.desc = {}, nil, false
  Flt.changed()
end

local function passes(row)
  local row_meta = Flt.meta(row)
  for _, group in ipairs(Flt.groups) do
    local sel = Flt.on[group.id]
    if sel then
      local t = group.tag(row_meta)
      if not (t and sel[t]) then return false end
    end
  end
  return true
end

local function sort_value(row, id)
  local row_meta = Flt.meta(row)
  if id == "name" then return (row.label or ""):lower() end
  if id == "type" then
    for i, t in ipairs(TYPE_ORDER) do
      if t == row_meta.type then return i end
    end
    return 99
  end
  if id == "key" then return row_meta.key and Flt.groups[3].rank(row_meta.key) or nil end
  if id == "bpm" then return row_meta.bpm end
  if id == "length" then return row_meta.len and row_meta.len > 0 and row_meta.len or nil end
end

-- rows the filters never hide or move: folders, vendor groups, notes
local function fixed(row) return row.kind == "dir" or row.kind == "group" or row.kind == "note" end

-- the list as shown: filtered, then sorted (unknown values last either way).
-- A tree is taken run by run -- the files of one folder, the plug-ins of one
-- vendor -- so each is filtered and sorted in its place; a flat list is one run.
-- what is hidden left out (but in the Hidden collection)
function List.unhidden(src)
  if #Data.hidden_list == 0 or (Side.sel and Side.sel.kind == "hidden") then return src end
  local cached = List.hid_cache
  if cached and cached.src == src and cached.n == #src and cached.ver == Data.hidden_ver then return cached.rows end
  local rows = {}
  for _, row in ipairs(src) do
    if not (row.item and Data.is_hidden(row.item)) then rows[#rows + 1] = row end
  end
  List.hid_cache = { src = src, n = #src, ver = Data.hidden_ver, rows = rows }
  return rows
end
function List.shown()
  local src = List.unhidden(List.results or List.rows)
  if not Flt.active() then return src end
  local v = Flt.cache
  if v and v.res == src and v.n == #src and v.ver == Flt.ver then return v.rows end
  local id, desc = Flt.sort, Flt.desc
  local function sorted(run)
    if not id then return run end
    local key = {}
    for _, row in ipairs(run) do key[row] = sort_value(row, id) end
    table.sort(run, function(a, b)
      local ka, kb = key[a], key[b]
      if ka == nil or kb == nil then
        if ka ~= nil then return true end
        if kb ~= nil then return false end
        return a.flt_i < b.flt_i
      end
      if ka == kb then
        local na, nb = (a.label or ""):lower(), (b.label or ""):lower()
        if na ~= nb then return na < nb end
        return a.flt_i < b.flt_i
      end
      if desc then return ka > kb end
      return ka < kb
    end)
    return run
  end
  local rows, run, run_depth = {}, {}, nil
  local function flush()
    for _, row in ipairs(sorted(run)) do rows[#rows + 1] = row end
    run, run_depth = {}, nil
  end
  for i, row in ipairs(src) do
    if fixed(row) then
      flush()
      rows[#rows + 1] = row
    else
      if run_depth and row.depth ~= run_depth then flush() end
      run_depth = row.depth
      row.flt_i = i
      if passes(row) then run[#run + 1] = row end
    end
  end
  flush()
  Flt.cache = { res = src, n = #src, ver = Flt.ver, rows = rows }
  return rows
end

-- what the sorted column says about a row, in place of its usual info
function Flt.info(row)
  local id = Flt.sort
  if not id or id == "name" then return nil end
  local row_meta = Flt.meta(row)
  if id == "type" then return row_meta.ext and (row_meta.type .. "  " .. row_meta.ext) or row_meta.type end
  if id == "key" then return row_meta.key or "" end
  if id == "bpm" then return row_meta.bpm and (string.format("%g", floor(row_meta.bpm * 10 + 0.5) / 10) .. " BPM") or "" end
  if id == "length" then
    if not row_meta.len or row_meta.len <= 0 then return "" end
    if row_meta.len < 60 then return string.format("%.1f s", row_meta.len) end
    return string.format("%d:%02d", floor(row_meta.len / 60), floor(row_meta.len % 60))
  end
end

-- Lengths a folder's files don't come with are measured (a background job)
-- only once a Length filter or sort asks for them.
function Flt.measure()
  local res = List.results or List.rows
  if not res or not (Flt.sort == "length" or Flt.on.length) then return end
  local done = Flt.len_done
  if done and done.res == res and done.n == #res then return end
  if Job.list.fltlen then return end
  Job.start("fltlen", function()
    local n = #res
    for i = 1, n do
      if (List.results or List.rows) ~= res then return end
      local row = res[i]
      local row_meta = Flt.meta(row)
      if row.kind == "file" and row_meta.len == nil and row.item and is_audio(row.path) then
        local c = Job.main(function() return Info.get(row.item) end)
        row_meta.len = c.len or 0
        row_meta.bpm = row_meta.bpm or c.bpm
        row_meta.key = row_meta.key or Flt.parse_key(c.key)
        Flt.ver = Flt.ver + 1
      end
      Job.pause()
    end
    Flt.len_done = { res = res, n = n }
  end)
end


---------------------------------------------------------------------------
-- Loading into the project
---------------------------------------------------------------------------

local Load = {}

-- the Rack's setting
function Load.inst_first() return r.GetExtState(RACK, "inst_first") ~= "0" end
-- "the start of the chain" for an instrument: after the MIDI helpers that head it -- the MXS Piano
-- Roll's note preview and the Rack's MIDI tap -- which must come before the instrument (their notes
-- go to what follows them); counted as the Rack counts them
Load.HEAD_HELPERS = { "FX Piano Roll/fxpr_preview", "FX Device Rack/fxdr_midi_tap" }
function Load.chain_head(track)
  local n = 0
  for i = 0, r.TrackFX_GetCount(track) - 1 do
    local _, ident = r.TrackFX_GetNamedConfigParm(track, i, "fx_ident")
    local helper = false
    for _, h in ipairs(Load.HEAD_HELPERS) do
      if (ident or ""):find(h, 1, true) then helper = true end
    end
    if not helper then break end
    n = n + 1
  end
  return n
end

-- selected track, else a new one
local function target_track(new)
  local tr = not new and r.GetSelectedTrack(0, 0)
  if tr then return tr end
  r.InsertTrackAtIndex(r.CountTracks(0), true)
  tr = r.GetTrack(0, r.CountTracks(0) - 1)
  r.SetOnlyTrackSelected(tr)
  return tr
end

local function track_name(tr)
  local _, tn = r.GetSetMediaTrackInfo_String(tr, "P_NAME", "", false)
  return tn ~= "" and tn or ("Track " .. floor(r.GetMediaTrackInfo_Value(tr, "IP_TRACKNUMBER")))
end

-- an .RfxChain at the end of the track's FX chain, with new FX GUIDs (the Rack tells FX apart by
-- them; TrackFX_AddByName would keep the file's). -> error text or nil
function Load.chain(tr, path)
  local textc = read_file(path)
  if not textc then return "Can't read " .. path end
  local ids = {}
  textc = textc:gsub("FXID {[%x%-]+}", function()
    local g = r.genGuid("")
    ids[#ids + 1] = g
    return "FXID " .. g
  end):gsub("%s+$", "")
  local ok, chunk = r.GetTrackStateChunk(tr, "", false)
  if not ok then return "Can't read the track" end
  -- (a damaged file is refused: U.chunk_add_fx)
  local with_chain, why = U.chunk_add_fx(chunk, textc)
  if not with_chain then return why end
  r.SetTrackStateChunk(tr, with_chain, false)
  -- the MXS Chain's "Open .rfxchain as rack": it groups these into a rack named after the file
  if r.GetExtState("FXDeviceRack", "chain_rack") == "1" then
    r.SetExtState("FXDeviceRack", "rack_new", r.GetTrackGUID(tr) .. "\t" .. path .. "\t" .. table.concat(ids, ","), false)
  end
end

-- (built directly: no "embedded tempo" prompt)
function Load.new_item(track, path)
  local src = r.PCM_Source_CreateFromFile(path)
  if not src then return nil end
  local it = r.AddMediaItemToTrack(track)
  local take = r.AddTakeToMediaItem(it)
  r.SetMediaItemTake_Source(take, src)
  r.GetSetMediaItemTakeInfo_String(take, "P_NAME", path:match("([^/\\]+)$") or path, true)
  r.SetMediaItemInfo_Value(it, "D_LENGTH", r.GetMediaSourceLength(src) or 1)
  r.SetMediaItemSelected(it, true)
  return it
end

-- part a .. b at rate / pitch; its point `offs` s in lands on `at`
-- `beat`: a beat's length in the file (synced to the tempo): the length a whole number of beats when it is within
-- 6 % of a beat of one -- a loop a few samples longer than its beats otherwise drifts a little more each time it
-- is repeated
function Load.shape_item(it, a, b, rate, pitch, ppitch, at, offs, beat)
  local take = r.GetActiveTake(it)
  if take then
    r.SetMediaItemTakeInfo_Value(take, "D_STARTOFFS", a)
    if (tonumber(cfg.stretch) or -1) >= 0 then r.SetMediaItemTakeInfo_Value(take, "I_PITCHMODE", tonumber(cfg.stretch)) end
    if rate ~= 1 or pitch ~= 0 then
      r.SetMediaItemTakeInfo_Value(take, "D_PLAYRATE", rate)
      r.SetMediaItemTakeInfo_Value(take, "D_PITCH", pitch)
      r.SetMediaItemTakeInfo_Value(take, "B_PPITCH", ppitch and 1 or 0)
    end
  end
  local len = b - a
  if beat and beat > 0 then
    local beats = len / beat
    local whole = floor(beats + 0.5)
    if whole >= 1 and abs(beats - whole) <= 0.06 then len = whole * beat end
  end
  r.SetMediaItemInfo_Value(it, "D_LENGTH", len / rate)
  r.SetMediaItemInfo_Value(it, "D_SNAPOFFSET", offs)
  r.SetMediaItemInfo_Value(it, "D_POSITION", max(0, at - offs))
  r.UpdateItemInProject(it)
end

-- transients inside a .. b
function Load.cuts(path, a, b)
  local cuts = {}
  for _, t in ipairs(Tr.get(path, true)) do
    if t > a + 0.005 and t < b - 0.005 then cuts[#cuts + 1] = t end
  end
  return cuts
end

local function insert_media_with_reaper(tr, path, at, cur)
  -- InsertMedia may use REAPER's prompt and active selection; put both back afterwards.
  local sel = {}
  for i = 0, r.CountSelectedTracks(0) - 1 do sel[#sel + 1] = r.GetSelectedTrack(0, i) end
  if tr then r.SetOnlyTrackSelected(tr) end
  r.SetEditCurPos(at, false, false)
  r.SelectAllMediaItems(0, false)
  r.InsertMedia(path, tr and 0 or 1)
  local item = r.GetSelectedMediaItem(0, 0)
  if tr then
    r.Main_OnCommand(40297, 0)   -- Track: Unselect all tracks
    for _, t in ipairs(sel) do
      if r.ValidatePtr2(0, t, "MediaTrack*") then r.SetTrackSelected(t, true) end
    end
  end
  r.SetEditCurPos(cur, false, false)
  return item
end

-- the razor selection (or file) at the preview's rate / pitch, its marker at pos / the edit cursor.
-- mode (drop keys): markers (shift), split (ctrl), spread = a track per slice (ctrl+shift), raw (alt)
-- -> what happened
function Load.media(tr, path, pos, item_for_settings, mode)
  local cur = r.GetCursorPosition()
  local at = pos or cur
  local it, result
  local midi = ext_of(path) == "mid" or ext_of(path) == "midi"
  if (cfg.tempo_prompt and not (mode.split or mode.spread or mode.markers)) or midi or not tr then
    it = insert_media_with_reaper(tr, path, at, cur)
  else
    r.SelectAllMediaItems(0, false)
    it = Load.new_item(tr, path)
  end
  if it then
    local take = r.GetActiveTake(it)
    local rate, pitch, ppitch = 1, 0, false
    if cfg.insert_settings and item_for_settings and not mode.raw then rate, pitch, ppitch = Pv.values(item_for_settings) end
    local src_len = r.GetMediaItemInfo_Value(it, "D_LENGTH")
    if take then
      local src = r.GetMediaItemTake_Source(take)
      if src then src_len = r.GetMediaSourceLength(src) or src_len end
    end
    local a, b = Rz.range(path, src_len)
    local snap = cfg.align and Rz.snap_time(path, src_len, true) or a
    local cuts = (mode.split or mode.spread or mode.markers) and Load.cuts(path, a, b) or {}
    if mode.spread and #cuts > 0 and tr and not midi then
      -- slice 1 here, the others on new tracks below
      local bounds = { a }
      for _, cut in ipairs(cuts) do bounds[#bounds + 1] = cut end
      bounds[#bounds + 1] = b
      local first_offs = (snap > a and snap < bounds[2]) and (snap - a) / rate or 0
      Load.shape_item(it, a, bounds[2], rate, pitch, ppitch, at, first_offs)
      local base = floor(r.GetMediaTrackInfo_Value(tr, "IP_TRACKNUMBER"))   -- 1-based
      local name = (path:match("([^/\\]+)$") or path):gsub("%.[^.]*$", "")
      for k = 2, #bounds - 1 do
        r.InsertTrackAtIndex(base + k - 2, true)
        local nt = r.GetTrack(0, base + k - 2)
        r.GetSetMediaTrackInfo_String(nt, "P_NAME", name .. " " .. k, true)
        local ni = Load.new_item(nt, path)
        if ni then Load.shape_item(ni, bounds[k], bounds[k + 1], rate, pitch, ppitch, at, 0) end
      end
      result = (#bounds - 1) .. " slices on " .. (#bounds - 1) .. " tracks"
    else
      -- (synced: the end on a whole beat)
      local beat
      if cfg.sync and cfg.insert_settings and item_for_settings and not mode.raw and not (mode.split or mode.markers) then
        local bpm = Info.bpm(item_for_settings)
        beat = bpm and bpm > 0 and 60 / bpm or nil
      end
      Load.shape_item(it, a, b, rate, pitch, ppitch, at, max(0, (snap - a) / rate), beat)
      local start = r.GetMediaItemInfo_Value(it, "D_POSITION")
      if mode.markers and take and #cuts > 0 then
        for _, cut in ipairs(cuts) do r.SetTakeStretchMarker(take, -1, (cut - a) / rate, cut) end
        result = "stretch markers at " .. #cuts .. " transients"
      end
      if mode.split and #cuts > 0 then
        local piece, n = it, 1
        for _, cut in ipairs(cuts) do
          local right = r.SplitMediaItem(piece, start + (cut - a) / rate)
          if right then piece, n = right, n + 1 end
        end
        result = "split into " .. n .. " slices"
      end
    end
    if mode.raw then result = (result and (result .. ", ") or "") .. "unwarped" end
  end
  return result
end

-- Windows: the command line that selects `path` in Explorer, for r.ExecProcess. ExecProcess starts the
-- program itself, so no cmd.exe reads the line: a folder named %TEMP% or "A & B" stays what it is (through
-- os.execute, cmd put the variable's value in its place and Explorer opened somewhere else). nil for what no
-- Windows path can be (a quote, a control character): nothing is run then. `root`: the Windows folder.
function Load.reveal_command(path, root)
  path = path:gsub("/", "\\")
  path = path:gsub("\\+$", "")
  if path == "" or path:find('["%c]') then return nil end
  local explorer = "explorer.exe"
  if root and root ~= "" and not root:find('["%c]') then explorer = '"' .. root:gsub("\\+$", "") .. '\\explorer.exe"' end
  return explorer .. ' /select,"' .. path .. '"'
end

-- in the file manager, selected
function Load.reveal(path)
  local function quote(s) return "'" .. s:gsub("'", "'\\''") .. "'" end
  if IS_WIN then
    local command = Load.reveal_command(path, os.getenv("SystemRoot"))
    if command then r.ExecProcess(command, -1) end     -- (-1: not waited for)
  elseif IS_MAC then
    os.execute("open -R " .. quote(path) .. " &")
  else
    -- freedesktop FileManager1 selects it; else the folder opens
    local uri = "file://" .. path:gsub("[^%w%-%._~/]", function(c) return string.format("%%%02X", c:byte()) end)
    local dir = path:match("^(.*)/[^/]*$") or path
    os.execute("(dbus-send --session --print-reply --dest=org.freedesktop.FileManager1 /org/freedesktop/FileManager1 "
      .. "org.freedesktop.FileManager1.ShowItems array:string:" .. quote(uri) .. " string:'' >/dev/null 2>&1 || xdg-open "
      .. quote(dir) .. " >/dev/null 2>&1) &")
  end
end

function Load.run_script(script)
  local cmd = r.NamedCommandLookup(script.id)
  if not cmd or cmd == 0 then
    r.MB("Not found in the action list:\n" .. script.full, TITLE, 0)
    return
  end
  if script.section == 0 then
    r.Main_OnCommand(cmd, 0)
  elseif script.section >= 32060 and script.section <= 32062 then
    local editor = r.MIDIEditor_GetActive()
    if editor then
      r.MIDIEditor_OnCommand(editor, cmd)
    else
      r.MB("Open a MIDI editor to run this script.", TITLE, 0)
    end
  else
    r.MB("This script belongs to the " .. script.sect_name .. " section; run it from there.", TITLE, 0)
  end
end

-- start the Rack (action looked up once)
function Load.ensure_rack()
  if Load.rack_cmd == nil then
    Load.rack_cmd = false
    if chain_installed() then
      local id = r.AddRemoveReaScript(true, 0, U.sibling("MXS Chain.lua"), false)
      Load.rack_cmd = id ~= 0 and id
    end
  end
  if Load.rack_cmd and r.GetToggleCommandState(Load.rack_cmd) ~= 1 then r.Main_OnCommand(Load.rack_cmd, 0) end
end

-- plug-in windows: the Rack's settings
function Load.float_mode()
  local m = r.GetExtState(RACK, "float_mode")
  if m == "all" or m == "nojs" or m == "none" then return m end
  return r.GetExtState(RACK, "float_new") == "0" and "none" or "all"
end
function Load.want_window(item)
  if not item or U.nowin(item.full or item.name or "") then return false end
  local m = Load.float_mode()
  return m == "all" or (m == "nojs" and item.typ ~= "JS")
end

-- every plug-in insert; FXDR: via the Rack -> error or nil
function Load.fx(track, item)
  -- (a device kept in the favorites or the recent list from when the Chain was there)
  if (item.device or item.add:match("^FXDR:")) and not chain_installed() then return NEEDS_CHAIN end
  if item.add:match("^FXDR:") then
    Load.ensure_rack()
    r.SetExtState(RACK, "cmd", "insert\t" .. item.add:sub(6) .. "\t" .. r.GetTrackGUID(track), false)
    return nil
  end
  local index = r.TrackFX_AddByName(track, item.add, false, (item.inst and Load.inst_first()) and (-1000 - Load.chain_head(track)) or -1)
  if index < 0 then return "Could not add " .. item.add end
  if Load.want_window(item) then
    r.TrackFX_Show(track, index, 3)
    Load.watch_window(track, r.TrackFX_GetFXGUID(track, index))
  end
end

-- A plug-in window opened by an add: REAPER puts it at the top of the screen. It is moved to the middle (a
-- little right of it, a little above) of the monitor REAPER is on, the first time it opens, and cascaded when
-- another plug-in window is already there; afterwards it is the user's (REAPER reopens it where they left
-- it). The Rack's setting ("Center a plug-in window the first time it opens") and its list of placed windows.
Load.place_wait = {}
function Load.watch_window(tr, guid)
  if not (HAS_JS and guid and U.anchor_windows()) then return end
  if select(2, U.rack_list("placed_windows"))[guid] then return end
  Load.place_wait[guid] = { tr = tr, since = r.time_precise() }
end
-- where a window of this size goes: the middle, a little right and up, clear of other plug-in windows
function Load.window_spot(ww, wh)
  local _, ml, mt, mr, mb = r.JS_Window_GetRect(r.GetMainHwnd())
  local vl, vt, vr, vb = r.JS_Window_GetViewportFromRect(ml, mt, mr, mb, true)
  local x = floor((vl + vr - ww) / 2 + (vr - vl) * 0.06)
  local y = floor((vt + vb - wh) / 2 - (vb - vt) * 0.04)
  local others = {}
  for ti = 0, r.CountTracks(0) - 1 do
    local tr = r.GetTrack(0, ti)
    for fi = 0, r.TrackFX_GetCount(tr) - 1 do
      local w = r.TrackFX_GetFloatingWindow(tr, fi)
      if w then
        local _, left, top = r.JS_Window_GetRect(w)
        others[#others + 1] = { left, top }
      end
    end
  end
  for _ = 1, 12 do
    local clash = false
    for _, other in ipairs(others) do
      if abs(other[1] - x) < 16 and abs(other[2] - y) < 16 then clash = true end
    end
    if not clash then break end
    x, y = x + 30, y + 30
  end
  return max(vl, min(x, vr - ww)), max(vt, min(y, vb - wh))
end
function Load.place_step()
  local now = r.time_precise()
  for guid, w in pairs(Load.place_wait) do
    local fx
    if r.ValidatePtr2(0, w.tr, "MediaTrack*") then
      for fi = 0, r.TrackFX_GetCount(w.tr) - 1 do
        if r.TrackFX_GetFXGUID(w.tr, fi) == guid then
          fx = fi
          break
        end
      end
    end
    local hwnd = fx and r.TrackFX_GetFloatingWindow(w.tr, fx)
    if not fx or now - w.since > 8 then
      Load.place_wait[guid] = nil
    elseif hwnd then
      local _, left, top, rr, bottom = r.JS_Window_GetRect(hwnd)
      local ww, wh = abs(rr - left), abs(bottom - top)
      -- (a bridged plug-in's window is first a small stub: wait until it has its size)
      if ww > 120 and wh > 80 then
        local x, y = Load.window_spot(ww, wh)
        r.JS_Window_Move(hwnd, x, y)
        U.mark_placed(guid)
        Load.place_wait[guid] = nil
      end
    end
  end
end

-- (REAPER: after the selected track)
function Load.template(tr, path)
  if tr then r.SetOnlyTrackSelected(tr) end
  r.Main_openProject(path)
  return tr and ("after " .. track_name(tr)) or nil
end

-- o: tr, pos, mode, new_track -> result text
-- A plug-in or FX chain may block REAPER while it loads. Show the system wait
-- cursor before starting that synchronous call, then restore the arrow.
function Load.busy_cursor(on, desktop)
  local cursor = on and 32514 or 32512
  -- A browser click owns only the gfx window. For a drop over REAPER's arrange,
  -- also set the desktop cursor, then restore it when that load finishes.
  gfx.setcursor(cursor)
  if (desktop or (not on and Load.desktop_cursor_busy))
      and r.APIExists("JS_Mouse_SetCursor") and r.APIExists("JS_Mouse_LoadCursor") then
    local handle = r.JS_Mouse_LoadCursor(cursor)
    if handle then r.JS_Mouse_SetCursor(handle) end
  end
  Load.desktop_cursor_busy = on and desktop or false
  Load.cursor_busy = on
end

function Load.row(row, opts)
  opts = opts or {}
  local k = row and row.kind
  if (k == "fx" or k == "chain") and not opts.now then
    if Load.pending then return end
    opts.now = true
    Load.pending = { row = row, o = opts, frames = 0 }
    UI.flash = { text = "Loading " .. (row.label or "plug-in") .. "...", t = r.time_precise() }
    Load.busy_cursor(true, opts.desktop_cursor)
    return
  end
  if k == "script" then
    Load.run_script(row.item)
    return
  end
  if k ~= "fx" and k ~= "chain" and k ~= "template" and k ~= "file" then return end
  -- (a sample placed -- on a track, in a rack, in a sampler: its preview is done)
  if k == "file" and (Pv.playing or Pv.paused) then Pv.stop() end
  local tr = opts.tr
  if not tr and not opts.new_track and (k == "fx" or k == "chain") then Load.ensure_rack() end
  -- (Rack devices: the Rack's own undo point)
  local sel = r.GetSelectedTrack(0, 0)
  if k == "fx" and row.item.add:match("^FXDR:") and not opts.new_track and (tr or sel) then
    return nil, Load.fx(tr or sel, row.item)
  end
  r.Undo_BeginBlock()
  r.PreventUIRefresh(1)
  local ok, err, result = xpcall(function()
    if opts.new_track then tr = target_track(true) end
    local load_err, load_result
    if k == "fx" then
      load_err = Load.fx(tr or target_track(false), row.item)
    elseif k == "chain" then
      load_err = Load.chain(tr or target_track(false), row.path)
    elseif k == "template" then
      load_result = Load.template(tr, row.path)
    else load_result = Load.media(tr or sel, row.path, opts.pos, row.item, opts.mode or {}) end
    return load_err, load_result
  end, debug.traceback)
  -- Always balance these REAPER calls, including when an insertion raises an error.
  r.PreventUIRefresh(-1)
  r.UpdateArrange()
  r.Undo_EndBlock("Browser: load " .. (row.label or ""), -1)
  if not ok then error(err, 0) end
  if err and not opts.now then r.MB(err, TITLE, 0) end
  return result, err
end

function Load.step()
  if next(Load.place_wait) then Load.place_step() end
  local pending_load = Load.pending
  if not pending_load then return end
  Load.busy_cursor(true, pending_load.o.desktop_cursor)
  pending_load.frames = pending_load.frames + 1
  if pending_load.frames < 3 then return end     -- let the wait cursor reach the screen first
  Load.pending = nil
  local ok, _, err = xpcall(function() return Load.row(pending_load.row, pending_load.o) end, debug.traceback)
  Load.busy_cursor(false)
  if not ok then error(_, 0) end
  local tr = pending_load.o.tr or r.GetSelectedTrack(0, 0)
  UI.flash = { text = err and ("Could not add " .. (pending_load.row.label or "plug-in") .. ": " .. err)
    or ("Added " .. (pending_load.row.label or "") .. (tr and r.ValidatePtr2(0, tr, "MediaTrack*") and (" to " .. track_name(tr)) or "")),
    t = r.time_precise() }
end

-- the keys now (mouse events may not carry them)
function Load.mods()
  local st = r.APIExists("JS_Mouse_GetState") and (r.JS_Mouse_GetState(4 | 8 | 16) or 0) or 0
  local cap = gfx.mouse_cap
  return st & 4 ~= 0 or cap & 4 ~= 0, st & 8 ~= 0 or cap & 8 ~= 0, st & 16 ~= 0 or cap & 16 ~= 0
end

-- drag ghost on the arrange, else a tooltip
function Load.gh_hide()
  if Load.gh_bmp then
    if Load.gh_tv then r.JS_Composite_Unlink(Load.gh_tv, Load.gh_bmp, true) end
    r.JS_LICE_DestroyBitmap(Load.gh_bmp)
  end
  Load.gh_bmp, Load.gh_key = nil, nil
end
-- drag leftovers
function Load.drag_done()
  Load.gh_hide()
  if Load.tip_key then
    r.TrackCtl_SetToolTip("", 0, 0, true)
    Load.tip_key = nil
  end
  r.DeleteExtState(RACK, "hover", false)
end
-- JS resources (exit / error)
function Load.free()
  if Load.cursor_busy then Load.busy_cursor(false) end
  Load.drag_done()
  if Load.lfont then r.JS_LICE_DestroyFont(Load.lfont) end
  if Load.gfont then r.JS_GDI_DeleteObject(Load.gfont) end
  Load.lfont, Load.gfont = nil, nil
end

function Load.gh_tip(text)
  local sx, sy = r.GetMousePosition()
  local key = (text or "") .. sx .. ":" .. sy
  if key == Load.tip_key then return end
  Load.tip_key = key
  r.TrackCtl_SetToolTip(text or "", sx + 18, sy + 14, true)
end

-- a drop's target: { tr, pos }, { new = true, pos } below the tracks, or nil (anywhere else)
function Load.target(sx, sy)
  if r.APIExists("BR_GetMouseCursorContext") then
    local window, segment = r.BR_GetMouseCursorContext()
    if window ~= "arrange" and window ~= "tcp" then return nil end
    local pos = window == "arrange" and r.BR_GetMouseCursorContext_Position() or nil
    if pos and pos < 0 then pos = nil end
    if pos and r.GetToggleCommandState(1157) == 1 then pos = r.SnapToGrid(0, pos) end
    -- (the track from REAPER's track positions: SWS's is wrong below a collapsed folder)
    local tr, where = U.arrange_track(sx, sy)
    if tr then return { tr = tr, pos = pos } end
    if where == "below" then return { new = true, pos = pos } end
    if tr == false or HAS_JS then return nil end
    tr = r.BR_GetMouseCursorContext_Track()
    if tr and (segment == "track" or segment == "envelope") then return { tr = tr, pos = pos } end
    if not tr and segment == "empty" then return { new = true, pos = pos } end
    return nil
  end
  if not HAS_JS then return nil end
  local tv = r.JS_Window_FindChildByID(r.GetMainHwnd(), 1000)
  if not tv or r.JS_Window_FromPoint(sx, sy) ~= tv then return nil end
  local tr = r.GetTrackFromPoint(sx, sy)
  return tr and { tr = tr } or { new = true }
end

-- Render the already computed arrange ghost into the JS bitmap.
local function draw_ghost_bitmap(tv, x, y, w, h, row, pk, a, len, cut_l, zoom, rate)
  local bmp = Load.gh_bmp
  local ac = C.accent or { 0.3, 0.6, 1 }
  local rgb = (floor(ac[1] * 255) << 16) | (floor(ac[2] * 255) << 8) | floor(ac[3] * 255)
  r.JS_LICE_Clear(bmp, 0x70000000 | rgb)
  local n = #pk
  local mid = h / 2
  for px_ = 0, w - 1 do
    local time = a + (px_ + cut_l) / zoom * rate
    local i = floor(time / len * n) + 1
    local m = pk[i] or 0
    if m > 0 then
      local hh = max(1, floor(m * (h - 4) / 2))
      r.JS_LICE_Line(bmp, px_, mid - hh, px_, mid + hh, 0xE0FFFFFF, 1, "COPY", false)
    end
  end
  r.JS_LICE_FillRect(bmp, 0, 0, w, 1, 0xFF000000 | rgb, 1, "COPY")
  r.JS_LICE_FillRect(bmp, 0, h - 1, w, 1, 0xFF000000 | rgb, 1, "COPY")
  r.JS_LICE_FillRect(bmp, 0, 0, 1, h, 0xFF000000 | rgb, 1, "COPY")
  r.JS_LICE_FillRect(bmp, w - 1, 0, 1, h, 0xFF000000 | rgb, 1, "COPY")
  -- (JS_LICE_DrawChar can't be called from Lua - its "char" argument has no Lua type - so a LICE font
  -- draws the name; any failure just leaves it out)
  if h >= 12 and r.APIExists("JS_LICE_DrawText") and r.APIExists("JS_LICE_CreateFont") then
    pcall(function()
      if not Load.gfont then
        Load.gfont = r.JS_GDI_CreateFont(12, 400, 0, false, false, false, "Sans")
        Load.lfont = r.JS_LICE_CreateFont()
        r.JS_LICE_SetFontFromGDI(Load.lfont, Load.gfont, "")
        r.JS_LICE_SetFontColor(Load.lfont, 0xFFFFFFFF)
      end
      local name = row.label or ""
      r.JS_LICE_FillRect(bmp, 1, 1, w - 2, 13, 0xA0000000, 1, "COPY")
      r.JS_LICE_DrawText(bmp, Load.lfont, name, #name, 4, 1, w - 2, 14)
    end)
  end
  r.JS_Composite(tv, x, y, w, h, bmp, 0, 0, w, h, true)
end

function Load.gh_update(row)
  local ok = HAS_JS and row.kind == "file" and r.APIExists("JS_Composite") and r.APIExists("JS_LICE_CreateBitmap")
    and r.APIExists("BR_GetMouseCursorContext")
  local tv = ok and (Load.gh_tv or r.JS_Window_FindChildByID(r.GetMainHwnd(), 1000))
  Load.gh_tv = tv or Load.gh_tv
  local sx, sy = r.GetMousePosition()
  local function off()
    Load.gh_hide()
    Load.gh_tip(row.label)
  end
  if not tv or r.JS_Window_FromPoint(sx, sy) ~= tv then
    off()
    return
  end
  local pk = Wave.peaks(row.path, 128)
  local len = pk and pk.len
  if not len or len <= 0 then
    off()
    return
  end
  local rate = 1
  if cfg.insert_settings and row.item then rate = Pv.values(row.item) or 1 end
  local a, b = Rz.range(row.path, len)
  local snap = cfg.align and Rz.snap_time(row.path, len) or a
  local tg = Load.target(sx, sy)
  if not (tg and tg.pos) then
    off()
    return
  end
  local pos, tr = tg.pos, tg.tr
  local start = pos - max(0, (snap - a) / rate)
  local dur = (b - a) / rate
  local zoom = r.GetHZoomLevel()
  local v0 = r.GetSet_ArrangeView2(0, false, 0, 0)
  local _, cl, ct, cr, cb = r.JS_Window_GetClientRect(tv)
  local cw, chh = abs(cr - cl), abs(cb - ct)
  local x = floor((start - v0) * zoom + 0.5)
  local w = max(4, floor(dur * zoom + 0.5))
  local y, h
  if tr then
    y = floor(r.GetMediaTrackInfo_Value(tr, "I_TCPY"))
    h = floor(r.GetMediaTrackInfo_Value(tr, "I_TCPH"))
  else
    -- (below the tracks)
    local n = r.CountTracks(0)
    local last = n > 0 and r.GetTrack(0, n - 1)
    y = last and floor(r.GetMediaTrackInfo_Value(last, "I_TCPY") + r.GetMediaTrackInfo_Value(last, "I_WNDH")) or 0
    h = 56
  end
  local cut_l = max(0, -x)
  x, w = x + cut_l, w - cut_l
  w = min(w, cw - x)
  if y < 0 then
    h = h + y
    y = 0
  end
  h = min(h, chh - y)
  if w < 2 or h < 4 then
    off()
    return
  end
  Load.gh_tip(nil)
  local key = table.concat({ x, y, w, h, row.path, a, b, cut_l }, "|")
  if key == Load.gh_key then
    -- REAPER repaints what the playhead passes, over the ghost: while it plays, the ghost goes back on
    if Load.gh_bmp and r.GetPlayState() & 1 == 1 then r.JS_Composite(tv, x, y, w, h, Load.gh_bmp, 0, 0, w, h, true) end
    return
  end
  Load.gh_key = key
  if Load.gh_bmp and (Load.gh_w ~= w or Load.gh_h ~= h) then
    Load.gh_hide()
    Load.gh_key = key
  end
  if not Load.gh_bmp then
    Load.gh_bmp = r.JS_LICE_CreateBitmap(true, w, h)
    Load.gh_w, Load.gh_h = w, h
  end
  draw_ghost_bitmap(tv, x, y, w, h, row, pk, a, len, cut_l, zoom, rate)
end

-- JS_Window_FromPoint may hit a child window, so walk parents to find the Rack.
local function drop_on_external_window(row, sx, sy, ctrl, shift)
  if HAS_JS then
    local h = r.JS_Window_FromPoint(sx, sy)
    for _ = 1, 5 do
      if not h then break end
      local title = r.JS_Window_GetTitle(h) or ""
      if row.kind == "file" and title:lower():find("rs5k manager", 1, true) then
        -- (RS5k manager takes only system drops: the Rack makes the pad)
        Load.ensure_rack()
        local track = r.GetSelectedTrack(0, 0)
        if track then
          r.SetExtState(RACK, "drumadd", table.concat({ row.path, r.GetTrackGUID(track), r.time_precise() }, "\t"), false)
          UI.flash = { text = "Dropped " .. (row.label or "") .. " on RS5k manager's selected pad", t = r.time_precise() }
        else
          UI.flash = { text = "Select the drum rack's track first", t = r.time_precise() }
        end
        return true
      end
      if title == "MXS Chain" then
        local data = row.kind == "fx" and row.item.add or row.path
        local s0, s1 = 0, 1
        local spread = ""
        if row.kind == "file" then
          local pk = Wave.peaks(row.path, 64, true)
          local len = pk and pk.len
          if len and len > 0 then
            local a, b = Rz.range(row.path, len)
            s0, s1 = a / len, b / len
            -- (ctrl+shift: slices on this pad and the next)
            if ctrl and shift then
              local list = { string.format("%.6f", s0) }
              for _, t in ipairs(Load.cuts(row.path, a, b)) do list[#list + 1] = string.format("%.6f", t / len) end
              list[#list + 1] = string.format("%.6f", s1)
              spread = table.concat(list, ",")
            end
          end
        end
        -- the pitch the preview plays it at ("Insert samples with the preview's rate / pitch"): its pitch, and
        -- a rate that isn't kept from changing the pitch (a sampler can't stretch: it plays faster higher)
        local semis = ""
        if row.kind == "file" and cfg.insert_settings and row.item then
          local rate, pitch, ppitch = Pv.values(row.item)
          local total = (pitch or 0) + ((not ppitch and rate and rate > 0) and 12 * math.log(rate, 2) or 0)
          if abs(total) > 0.005 then semis = string.format("%.4f", total) end
        end
        r.SetExtState(RACK, "drop", table.concat({ row.kind, data, sx, sy, r.time_precise(),
          string.format("%.6f", s0), string.format("%.6f", s1), spread, semis }, "\t"), false)
        UI.flash = { text = spread ~= "" and ("Spreading " .. select(2, spread:gsub(",", ",")) .. " slices over the pads")
          or ("Dropped " .. (row.label or "") .. " on the MXS Chain"), t = r.time_precise() }
        return true
      end
      h = r.JS_Window_GetParent(h)
    end
  end
  return false
end

function Load.drop(row)
  -- a sample dragged out is placed: its preview stops (play or a click on it plays it again)
  if row.path and (Pv.playing or Pv.paused) then Pv.stop() end
  local sx, sy = r.GetMousePosition()
  local ctrl, shift, alt = Load.mods()
  if drop_on_external_window(row, sx, sy, ctrl, shift) then return end
  local tg = Load.target(sx, sy)
  if not tg or (row.kind == "file" and tg.tr == r.GetMasterTrack(0)) then
    UI.flash = { text = "Not dropped: drop on a track, the arrange or the MXS Chain", t = r.time_precise() }
    return
  end
  local mode = row.kind == "file" and { markers = shift and not ctrl, split = ctrl and not shift, spread = ctrl and shift,
    raw = alt } or nil
  local result = Load.row(row, { tr = tg.tr, pos = tg.pos, mode = mode, new_track = tg.new, desktop_cursor = true })
  if Load.pending then return end
  local what = row.label or "item"
  if row.kind == "file" and Rz.has(row.path) then what = string.format("%s [%.2f - %.2f s]", what, Rz.a, Rz.b) end
  local where
  if row.kind == "template" then
    where = result and (" " .. result) or ""
  else
    where = (tg.tr and (" on " .. track_name(tg.tr)) or " on a new track")
      .. (tg.pos and (" at " .. r.format_timestr_pos(tg.pos, "", -1)) or "")
    if result then where = where .. "  (" .. result .. ")" end
  end
  UI.flash = { text = "Inserted " .. what .. where, t = r.time_precise() }
end

---------------------------------------------------------------------
-- Drawing
---------------------------------------------------------------------

local function icon(kind, x, y, s, color)
  col(color)
  local cx, cy = x + s / 2, y + s / 2
  if kind == "dir" or kind == "group" then
    gfx.rect(x + 1, y + s * 0.3, s - 2, s * 0.55, 0)
    gfx.rect(x + 1, y + s * 0.2, s * 0.4, s * 0.15, 1)
  elseif kind == "file" then
    for i = 0, 4 do
      local hh = ({ 0.3, 0.7, 0.45, 0.85, 0.35 })[i + 1] * s
      gfx.rect(x + 1 + i * (s - 2) / 5, cy - hh / 2, max(1, (s - 2) / 5 - 1), hh, 1)
    end
  elseif kind == "fx" or kind == "plug" then
    gfx.rect(x + 2, y + s * 0.25, s - 4, s * 0.5, 0)
    gfx.rect(x + s * 0.3, y + s * 0.1, 1, s * 0.15, 1)
    gfx.rect(x + s * 0.65, y + s * 0.1, 1, s * 0.15, 1)
  elseif kind == "chain" or kind == "template" then
    gfx.circle(x + s * 0.35, cy, s * 0.2, 0, 1)
    gfx.circle(x + s * 0.65, cy, s * 0.2, 0, 1)
  elseif kind == "script" then
    -- page with a folded corner
    gfx.line(x + 2, y + 1, x + s - 5, y + 1)
    gfx.line(x + s - 5, y + 1, x + s - 2, y + 4)
    gfx.line(x + s - 2, y + 4, x + s - 2, y + s - 1)
    gfx.line(x + s - 2, y + s - 1, x + 2, y + s - 1)
    gfx.line(x + 2, y + s - 1, x + 2, y + 1)
    gfx.rect(x + 4, y + s * 0.45, s - 8, 1, 1)
    gfx.rect(x + 4, y + s * 0.7, s * 0.4, 1, 1)
  elseif kind == "star" then
    gfx.triangle(cx, y + 1, x + s - 2, y + s - 2, x + 1, y + s * 0.4)
    gfx.triangle(cx, y + 1, x + 1, y + s - 2, x + s - 2, y + s * 0.4)
  elseif kind == "favorite" then
    -- a five-pointed star: the inner pentagon, then a point on each of its sides
    -- (gfx.triangle fills convex shapes only, and a star is not one)
    local ro, ri, ox, oy, ix_, iy_ = s * 0.5, s * 0.21, {}, {}, {}, {}
    local sy = cy + s * 0.06
    for k = 0, 4 do
      local a = -math.pi / 2 + k * 2 * math.pi / 5
      ox[k], oy[k] = cx + ro * math.cos(a), sy + ro * math.sin(a)
      ix_[k], iy_[k] = cx + ri * math.cos(a + math.pi / 5), sy + ri * math.sin(a + math.pi / 5)
    end
    gfx.triangle(ix_[0], iy_[0], ix_[1], iy_[1], ix_[2], iy_[2], ix_[3], iy_[3], ix_[4], iy_[4])
    for k = 0, 4 do gfx.triangle(ox[k], oy[k], ix_[(k + 4) % 5], iy_[(k + 4) % 5], ix_[k], iy_[k]) end
  elseif kind == "db" then
    gfx.rect(x + 2, y + 2, s - 4, s - 4, 0)
    gfx.rect(x + 2, y + s * 0.45, s - 4, 1, 1)
  elseif kind == "hidden" then
    -- an eye, struck through
    gfx.arc(cx, cy + s * 0.25, s * 0.45, -1.1, 1.1, 1)
    gfx.arc(cx, cy - s * 0.25, s * 0.45, math.pi - 1.1, math.pi + 1.1, 1)
    gfx.circle(cx, cy, s * 0.12, 1, 1)
    gfx.line(x + 1, y + s - 2, x + s - 2, y + 1, 1)
  elseif kind == "search" then
    gfx.circle(x + s * 0.42, y + s * 0.42, s * 0.28, 0, 1)
    gfx.line(x + s * 0.62, y + s * 0.62, x + s - 2, y + s - 2, 1)
  elseif kind == "add" then
    -- whole pixels on the box's own center, as thick as the other icons' strokes.
    -- (Two-pixel bars on a half-pixel center came out a lopsided blob at 1x.)
    local thickness = max(1, px(1))
    local len = s - 2 * px(2)
    if (len - thickness) % 2 == 1 then len = len - 1 end
    local ox, oy = x + floor((s - len) / 2), y + floor((s - len) / 2)
    local c, cy_ = x + floor((s - thickness) / 2), y + floor((s - thickness) / 2)
    gfx.rect(c, oy, thickness, len, 1)
    gfx.rect(ox, cy_, len, thickness, 1)
  end
end

local function select_side(side)
  if side.kind == "action" then
    local folder
    if HAS_JS then
      local ok, f = r.JS_Dialog_BrowseForFolder("Add a folder to Places", "")
      folder = ok == 1 and f or nil
    else
      local ok, f = Modal.inputs("Add folder", 1, "Folder path:,extrawidth=300", "")
      folder = ok and f or nil
    end
    if folder and Places.add(folder) then
      Index.start()
      Side.build()
      Side.sel = Side.by_id["place:" .. folder] or Side.sel
    end
  else
    Side.sel = side
  end
  r.SetExtState(EXT, "side_sel", Side.sel.id, true)
  List.sel, List.scroll = 1, 0
  Search.start()
end

-- The sidebar entry whose folder tree holds `path`, and the folder its tree starts at:
-- the deepest of the Places, the Media Explorer databases' folders and the
-- current project. nil when none holds it.
local function place_holding(path)
  local function under(root)
    if not root or root == "" then return false end
    root = root:gsub("[/\\]$", "")
    local a, b = path:sub(1, #root + 1), root .. SEP
    if IS_WIN then a, b = a:lower(), b:lower() end
    return a == b
  end
  local best, best_root
  for _, sec in ipairs(Side.sections) do
    for _, entry in ipairs(sec.entries) do
      local roots = {}
      if entry.kind == "dir" and entry.exts ~= nil and entry.id ~= "chains" and entry.id ~= "templates" then
        roots = { entry.root }
      elseif entry.kind == "db" then
        local next_line, close_db = read_lines(entry.db)
        for line in next_line do
          local p = line:match('^PATH "(.*)"')
          if p then
            roots[#roots + 1] = (p:gsub("[/\\]$", ""))
          elseif line:match("^FILE") then
            break
          end
        end
        close_db()
      end
      for _, root in ipairs(roots) do
        if under(root) and (not best_root or #root > #best_root) then best, best_root = entry, root end
      end
    end
  end
  return best, best_root and best_root:gsub("[/\\]$", "")
end

-- "Open location in browser": the file's folder in the browser, unfolded down
-- to the file, which is selected and scrolled to.
local function reveal_in_browser(path)
  local dir = path:match("^(.*)[/\\][^/\\]*$")
  if not dir then return end
  local side, root = place_holding(path)
  if not side then
    local name = dir:match("([^/\\]+)$") or dir
    Side.location = { id = "location", label = "Location: " .. name, kind = "dir", root = dir, exts = AUDIO, icon = "dir" }
    Side.build()
    side, root = Side.by_id["location"], dir
  end
  Side.sel = side
  r.SetExtState(EXT, "side_sel", side.id, true)
  -- a database lists its folders as rows of their own, so its root unfolds too
  if side.kind == "db" then List.open[root] = true end
  local cur = root
  for part in path:sub(#root + 2):gmatch("[^/\\]+") do
    cur = cur .. SEP .. part
    if cur ~= path then List.open[cur] = true end
  end
  List.query, List.all = "", false
  Search.start()
  for i, row in ipairs(List.rows) do
    if row.path == path then
      List.sel = i
      List.scroll = max(0, i - floor((List.visible or 10) / 2))
      return
    end
  end
  UI.flash = { text = "Opened its folder: " .. (path:match("([^/\\]+)$") or path) .. " is not a type this list shows",
    t = r.time_precise() }
end

-- the browser's window to the front (docked: its docker tab shown)
local function bring_forward()
  if not HAS_JS then return end
  local h = r.JS_Window_Find(TITLE, true)
  if not h then return end
  if r.APIExists("DockWindowActivate") and gfx.dock(-1) & 1 == 1 then r.DockWindowActivate(h) end
  r.JS_Window_SetForeground(h)
  r.JS_Window_SetFocus(h)
end

-- a collection's name, asked for (trimmed; not one there is already); nil: cancelled
local function collection_name(title, current)
  local ok, name = Modal.inputs(title, 1, "Name:,extrawidth=180", current or "")
  name = ok and name:match("^%s*(.-)%s*$") or nil
  if not name or name == "" or name == current then return nil end
  for _, folder in ipairs(Data.folders) do
    if folder.name == name then
      r.MB("There is a collection named \"" .. name .. "\" already.", TITLE, 0)
      return nil
    end
  end
  return name
end
-- (selected afterwards, as it is shown after the folders are read again)
local function show_collection(name)
  r.SetExtState(EXT, "side_sel", "folder:" .. name, true)
  Data.load_folders()
  Side.build()
  Search.start()
end
function Side.new_collection()
  local name = collection_name("New collection", "")
  if not name then return end
  local ok, err = Data.new_folder(name)
  if not ok then
    r.MB(err, TITLE, 0)
    return
  end
  show_collection(name)
end
function Side.rename_collection(side)
  local name = collection_name("Rename collection", side.folder)
  if not name then return end
  local ok, err = Data.rename_folder(side.folder, name)
  if not ok then
    r.MB(err, TITLE, 0)
    return
  end
  if Side.sel == side then
    show_collection(name)
  else
    Data.load_folders()
    Side.build()
  end
end

local DRAG_PX = 6   -- a press moved this far is a drag

-- a plug-in dropped on a collection: added once, the list and the sidebar read again
function Side.drop_plugin(row, fname)
  local inside = false
  for _, folder in ipairs(Data.folders) do
    if folder.name == fname then
      for _, q in ipairs(folder.items) do
        if q == row.item then inside = true end
      end
    end
  end
  if inside then
    UI.flash = { text = row.label .. " is already in " .. fname, t = r.time_precise() }
    return
  end
  local ok, err = Data.add_to_folder(fname, row.item)
  local keep = Side.sel and Side.sel.id
  Data.load_folders()
  Side.build()
  if keep and Side.by_id[keep] then Side.sel = Side.by_id[keep] end
  Search.start()
  UI.flash = { text = ok and ("Added " .. row.label .. " to " .. fname) or err, t = r.time_precise() }
  if not ok and err then r.MB(err, TITLE, 0) end
end

local function draw_side(x, y, w, h)
  Side.drop_tip = nil
  rect(x, y, w, h, C.panel)
  local rh = D.row
  local yy = y + px(4) - Side.scroll
  local total = 0
  for _, sec in ipairs(Side.sections) do
    if yy + rh > y and yy < y + h then
      text(sec.title, x + px(8), yy, w - px(10), rh, C.faint, 4, 3)
      -- Collections: a "+" for a new one (REAPER's FX folders)
      if sec.add then
        local bx = x + w - px(22)
        local hover = inrect(M.x, M.y, bx - px(2), yy, px(18), rh) and not UI.active
        icon("add", bx, yy + px(4), px(11), hover and C.text or C.faint)
        if hover then UI.status = "New collection" end
        if hover and M.lpress then
          UI.active = { id = "side" }
          UI.menu_req = { kind = "newcollection" }
        end
      end
    end
    yy = yy + rh
    total = total + rh
    -- a collection dragged up or down: the one it would go before (nil: after the last), and where its
    -- line goes (the Favorites stay first, Sample Favorites and Hidden where they are)
    local drag = UI.active and UI.active.id == "side" and UI.active.coll
    local before, line_y
    -- a plug-in dragged from the list goes into the collection it is let go on (collections of plug-ins
    -- only: Sample Favorites and Hidden take none)
    local plug = UI.active and UI.active.drag and UI.active.row
    plug = plug and plug.kind == "fx" and plug.item and Data.folder_item(plug.item) and plug or nil
    for _, entry in ipairs(sec.entries) do
      -- (where the entry Alt+Up / Down chose is, on screen or not)
      if Side.reveal == entry then Side.reveal_top = yy - (y + px(4) - Side.scroll) end
      local movable = entry.folder and entry.icon ~= "favorite"
      if drag and movable and not before then
        if M.y < yy + rh / 2 then before = entry end
        line_y = before and yy or yy + rh
      end
      if yy + rh > y and yy < y + h then
        local on = Side.sel == entry
        local hover = inrect(M.x, M.y, x, yy, w, rh) and not UI.active
        if on then rect(x, yy, w, rh, C.sel) elseif hover then rect(x, yy, w, rh, C.button) end
        icon(entry.icon, x + px(10), yy + px(4), px(11), on and C.text or C.faint)
        text(entry.label, x + px(26), yy, w - px(30), rh, C.text, 4, 1)
        if hover and M.lpress then
          UI.active = { id = "side", coll = movable and entry or nil, y0 = M.y }
          select_side(entry)
        end
        if plug and entry.folder and inrect(M.x, M.y, x, yy, w, rh) then
          rect(x, yy, w, rh, C.button)
          rect(x, yy, max(2, px(2)), rh, C.accent)
          icon(entry.icon, x + px(10), yy + px(4), px(11), C.text)
          text(entry.label, x + px(26), yy, w - px(30), rh, C.text, 4, 1)
          Side.drop_tip = "Add " .. plug.label .. " to " .. entry.folder
          if M.lrel then Side.drop_plugin(plug, entry.folder) end
        end
        if hover and M.rpress and entry.rename_id then UI.menu_req = { kind = "place", e = entry } end
        if hover and M.rpress and entry.folder then UI.menu_req = { kind = "collection", e = entry } end
        -- The label is already visible in the sidebar. A native tooltip for it
        -- can escape the small browser window and cover the MIDI editor below.
        if hover then UI.status = entry.root or entry.db end
      end
      yy = yy + rh
      total = total + rh
    end
    if line_y then
      local gesture = UI.active
      gesture.moving = gesture.moving or abs(M.y - gesture.y0) > px(DRAG_PX)
      if gesture.moving then
        if line_y >= y and line_y <= y + h then rect(x + px(6), line_y - 1, w - px(12), max(2, px(2)), C.accent) end
        UI.status = "Move " .. drag.label
        if M.lrel then
          local ok, err = Data.move_folder(drag.folder, before and before.folder)
          if not ok then r.MB(err, TITLE, 0) end
          Data.load_folders()
          Side.build()
        end
      end
    end
    yy = yy + px(6)
    total = total + px(6)
  end
  if inrect(M.x, M.y, x, y, w, h) and M.wheel ~= 0 then
    Side.scroll = clamp(Side.scroll - M.wheel / 120 * rh * 3, 0, max(0, total - h + px(10)))
  end
  -- the entry Alt+Up / Down chose, scrolled into view
  if Side.reveal then
    local top = Side.reveal_top
    if top then
      if top < Side.scroll then
        Side.scroll = top
      elseif top + rh > Side.scroll + h - px(8) then
        Side.scroll = top + rh - h + px(8)
      end
      Side.scroll = clamp(Side.scroll, 0, max(0, total - h + px(10)))
    end
    Side.reveal, Side.reveal_top = nil, nil
  end
end

local function draw_search(x, y, w, h)
  local id = "search"
  -- clicking elsewhere leaves it
  if M.lpress and not inrect(M.x, M.y, x, y, w, h) then List.focus, List.all = false, false end
  local over_clear = List.query ~= "" and inrect(M.x, M.y, x + w - px(24), y, px(24), h)
  local hover = inrect(M.x, M.y, x, y, w, h) and not UI.active and not over_clear
  if hover and M.lpress then
    List.focus = true
    UI.active = { id = id }
  end
  rrect(x, y, w, h, px(3), C.field)
  if List.focus then rframe(x, y, w, h, px(3), C.accent) end
  icon("search", x + px(6), y + px(6), h - px(12), C.field_faint)
  local typed = List.query
  local shown = typed ~= "" and typed or (List.focus and "" or ("Search " .. (Side.sel and Side.sel.label or "")))
  if List.all and typed ~= "" then
    gfx.setfont(1)
    rect(x + h - px(1), y + px(4), min(w - h - px(24), gfx.measurestr(typed) + px(3)), h - px(8), C.accent, 0.55)
  end
  local avail = w - h - px(26)
  if typed ~= "" then
    -- (a long query: its end)
    gfx.setfont(1)
    local shown_q = typed
    while #shown_q > 1 and gfx.measurestr(shown_q) > avail do shown_q = shown_q:sub((utf8.offset(shown_q, 2) or 2)) end
    col(C.field_text)
    local _, th = gfx.measurestr("Ag")
    gfx.x, gfx.y = x + h, floor(y + (h - th) / 2)
    gfx.drawstr(shown_q)
  else
    text(shown, x + h, y, avail, h, C.field_faint, 4, 1)
    gfx.x = x + h
  end
  if List.focus and floor(r.time_precise() * 2) % 2 == 0 then
    rect(floor(gfx.x) + px(1), y + px(5), max(1, px(1)), h - px(10), C.field_text)
  end
  if typed ~= "" then
    if button("clr", x + w - px(22), y + px(3), px(18), h - px(6), "x", false) then
      List.query, List.all = "", false
      Search.start()
    end
    if over_clear then UI.status = "Clear the search" end
  end
  if Job.list.search then text("…", x + w - px(40), y, px(16), h, C.field_text, 5, 1) end
end

-- The filters under the search field (see Flt): the tag groups when the panel
-- is open (the triangle beside the search field opens it), then the columns to
-- sort by, with the result count and Clear at their right while anything is
-- picked. Laid out and drawn by one function, so the height reserved for it is
-- the height it draws in. Returns that height; draws only when `draw` is set.
function Flt.layout(x, y, w, draw)
  local res = List.results or List.rows
  local yy = y
  gfx.setfont(2)
  if cfg.filters_open then
    -- only tags some row has (and any already picked)
    local present = {}
    for _, group in ipairs(Flt.groups) do present[group.id] = {} end
    local any_file = false
    for _, row in ipairs(res) do
      local m = Flt.meta(row)
      if row.kind == "file" then any_file = true end
      for _, group in ipairs(Flt.groups) do
        local t = group.tag(m)
        if t then present[group.id][t] = true end
      end
    end
    local lw = px(50)
    local ch, gap = px(17), px(3)
    yy = yy + px(2)
    for _, group in ipairs(Flt.groups) do
      local tags = {}
      if group.order then
        for _, t in ipairs(group.order) do
          if present[group.id][t] or (Flt.on[group.id] and Flt.on[group.id][t]) or (group.always and any_file) then tags[#tags + 1] = t end
        end
      else
        local set = {}
        for t in pairs(present[group.id]) do set[t] = true end
        for t in pairs(Flt.on[group.id] or {}) do set[t] = true end
        for t in pairs(set) do tags[#tags + 1] = t end
        table.sort(tags, function(a, b)
          if group.rank then return group.rank(a) < group.rank(b) end
          return a < b
        end)
      end
      if #tags > 0 then
        if draw then text(group.label, x + px(4), yy, lw - px(4), ch, C.faint, 4, 2) end
        local cx = x + lw
        for _, tag in ipairs(tags) do
          gfx.setfont(2)
          local cw = gfx.measurestr(tag) + px(12)
          if cx + cw > x + w and cx > x + lw then cx, yy = x + lw, yy + ch + gap end
          if draw then
            local on = Flt.on[group.id] and Flt.on[group.id][tag]
            if button("flt:" .. group.id .. ":" .. tag, cx, yy, cw, ch, tag, on) then Flt.toggle(group.id, tag, M.ctrl) end
          end
          cx = cx + cw + gap
        end
        yy = yy + ch + gap
      end
    end
    yy = yy + px(2)
  end
  -- the columns: a click sorts by one, again reverses it, a third time leaves the order
  -- as found. Each column keeps its width whether sorted or not: the arrow has its own
  -- room after the name, and the name keeps its weight.
  local sh = px(18)
  if draw then
    rect(x, yy, w, sh, C.panel)
    local cx = x + px(4)
    local tri = px(5)
    for _, column in ipairs(Flt.columns) do
      gfx.setfont(2)
      local tw = gfx.measurestr(column.label)
      local cw = tw + tri + px(14)
      local on = Flt.sort == column.id
      local id = "fltcol:" .. column.id
      local hover = inrect(M.x, M.y, cx, yy, cw, sh) and (not UI.active or UI.active.id == id)
      if hover and M.lpress and not UI.active then UI.active = { id = id } end
      if hover and M.lrel and UI.active and UI.active.id == id then Flt.sort_by(column.id) end
      text(column.label, cx + px(4), yy, tw + px(2), sh, (on or hover) and C.text or C.faint, 4, 2)
      if on then
        col(C.text)
        local ax, ay = cx + px(4) + tw + px(4), yy + floor(sh / 2)
        if Flt.desc then
          gfx.triangle(ax, ay - px(1), ax + tri, ay - px(1), ax + floor(tri / 2), ay + px(2))
        else gfx.triangle(ax, ay + px(2), ax + tri, ay + px(2), ax + floor(tri / 2), ay - px(1)) end
      end
      cx = cx + cw
    end
    -- at the right: what is shown of the rows, and Clear
    local right = x + w - px(10)
    if Flt.active() then
      if button("fltclr", right - px(40), yy + px(1), px(40), sh - px(2), "Clear", false) then Flt.clear() end
      right = right - px(46)
      local function items(rows)
        local k = 0
        for _, row in ipairs(rows) do
          if not fixed(row) then k = k + 1 end
        end
        return k
      end
      local count = items(List.shown()) .. " of " .. items(res)
      if Job.list.fltlen then count = "measuring…  " .. count end
      if right - cx > gfx.measurestr(count) + px(6) then text(count, cx, yy, right - cx - px(4), sh, C.faint, 6, 2) end
    end
  end
  yy = yy + sh
  return yy - y
end

local function draw_list_row(row, i, x, y, w, rh, n, visible, played)
  local yy = y + (i - List.scroll - 1) * rh - (List.shift or 0)
  local on = i == List.sel
  local hover = inrect(M.x, M.y, x, yy, w - px(8), rh) and (not UI.active or (UI.active.id == "row" and UI.active.i == i))
  local loading = Load.pending and Load.pending.row == row
  if on or loading then
    rect(x, yy, w, rh, C.sel)
  elseif hover and not UI.active then
    rect(x, yy, w, rh, C.panel)
  end
  local ix = x + px(6) + (row.depth or 0) * D.ind
  if row.kind == "dir" or row.kind == "group" then
    local open = List.open[row.path or row.key]
    col(C.faint)
    if open then
      gfx.triangle(ix, yy + px(7), ix + px(8), yy + px(7), ix + px(4), yy + px(12))
    else gfx.triangle(ix + px(2), yy + px(5), ix + px(2), yy + px(13), ix + px(7), yy + px(9)) end
  end
  if row.kind ~= "note" then icon(row.kind, ix + px(11), yy + px(4), px(11), row.missing and C.faint or C.text) end
  -- the favorite star, left of the icon: lit for a favorite, faint on a hovered row
  local fav = List.is_fav(row)
  if fav ~= nil then
    local star_hover = inrect(M.x, M.y, ix - px(2), yy, px(12), rh) and not UI.active
    if fav or hover then icon("favorite", ix - px(1), yy + px(4), px(10), fav and C.accent or (star_hover and C.text or C.faint)) end
    if star_hover then
      UI.status = fav and "Remove from favorites" or (row.kind == "fx" and "Add to favorites" or "Add to Sample Favorites")
      if M.lpress then
        List.toggle_fav(row)
        UI.active = { id = "star" }
        return false
      end
    end
  end
  local info = Flt.info(row) or row.info or ""
  gfx.setfont(2)
  local iw = loading and px(90) or (info ~= "" and min(px(120), gfx.measurestr(info) + px(8)) or 0)
  local sbw = n > visible and px(10) or 0
  local lc = (row.kind == "note" or row.missing) and C.faint or C.text
  if played and row.kind == "file" and played[row.path] and not on then lc = C.played end
  local lw = x + w - ix - px(31) - iw - sbw
  local nick = row.kind == "fx" and Data.nick(row.item)
  text(row.label, ix + px(27), yy, lw, rh, lc, 4, 1)
  if nick then
    -- (its nickname after it, in brackets, darker)
    gfx.setfont(1)
    local nw = gfx.measurestr(fit(row.label, lw)) + px(5)
    if lw - nw > px(20) then text("(" .. nick .. ")", ix + px(27) + nw, yy, lw - nw, rh, C.faint, 4, 1) end
  end
  if loading then
    text("Loading...", x + w - px(90) - sbw, yy, px(84), rh, C.accent_text, 6, 2)
  elseif iw > 0 then text(info, x + w - iw - px(6) - sbw, yy, iw, rh, C.faint, 6, 2) end
  return hover
end

local function handle_list_row(row, i, hover)
  if hover and M.lpress and not UI.active then
    List.sel = i
    UI.active = { id = "row", i = i, x0 = M.x, y0 = M.y, row = row }
    if row.kind == "dir" or row.kind == "group" then
      local k = row.path or row.key
      List.open[k] = not List.open[k] or nil
      if not List.results then List.build_tree() end
    elseif M.dbl then
      Load.row(row)
      -- The second click has been consumed by loading. A slow plug-in may move
      -- focus before release; it must not turn into a drag/drop insertion.
      UI.active = { id = "swallow" }
    elseif row.kind == "file" then
      List.on_select(row)
    end
  end
  if hover and M.rpress and not UI.active then
    List.sel = i
    UI.menu_req = { kind = "row", row = row }
  end
  if hover and not UI.active then
    UI.status = row.kind == "script" and ("Script: " .. row.item.path .. "  (double-click / Enter runs it)")
      or row.path or (row.item and row.item.full) or row.label
  end
end

-- Scrollbar input and rendering stay together.
local function draw_list_scrollbar(x, y, w, h, n, visible)
  if n > visible then
    local sx = x + w - px(6)
    local th = max(px(16), h * visible / n)
    local ty = y + (h - th) * List.scroll / max(1, n - visible)
    local sid = "lsb"
    local hover = inrect(M.x, M.y, sx - px(2), y, px(8), h) and (not UI.active or UI.active.id == sid)
    if hover and M.lpress and not UI.active then UI.active = { id = sid, grab = (M.y >= ty and M.y < ty + th) and (M.y - ty) or th / 2 } end
    if UI.active and UI.active.id == sid and M.lb then
      List.scroll = floor(clamp((M.y - UI.active.grab - y) / max(1, h - th), 0, 1) * (n - visible) + 0.5)
    end
    rrect(sx, ty, px(4), th, px(2), (hover or (UI.active and UI.active.id == sid)) and C.text or C.faint)
  end
end

-- A row drag can continue after the cursor leaves the browser window.
local function update_list_drag()
  if UI.active and UI.active.row then
    if not UI.active.drag and (abs(M.x - UI.active.x0) > px(DRAG_PX) or abs(M.y - UI.active.y0) > px(DRAG_PX))
      and UI.active.row.kind ~= "dir" and UI.active.row.kind ~= "group" and UI.active.row.kind ~= "note"
      and UI.active.row.kind ~= "script" then
      UI.active.drag = true
    end
    if UI.active.drag then
      local outside = M.x < 0 or M.y < 0 or M.x >= gfx.w or M.y >= gfx.h
      if not outside then
        rrect(M.x + px(10), M.y - px(9), px(180), px(18), px(3), C.accent)
        local lbl = UI.active.row.label
        if UI.active.id == "rzdrag" then lbl = string.format("%s  [%.2f - %.2f s]", lbl, Rz.a or 0, Rz.b or 0) end
        text(lbl, M.x + px(14), M.y - px(9), px(172), px(18), C.accent_text, 4, 2)
      end
      UI.status = outside and (UI.active.row.kind == "file"
        and "Drop: Shift = keep transients, Ctrl = split at them, Ctrl+Shift = one slice per track / pad, Alt = unwarped"
        or "Drop on a track, the arrange or the MXS Chain")
        or Side.drop_tip or (UI.active.row.kind == "fx" and "Drag out of the browser to insert, or onto a collection")
        or "Drag out of the browser to insert"
      if outside and not M.lrel then
        local sx, sy = r.GetMousePosition()
        r.SetExtState(RACK, "hover", table.concat({ UI.active.row.kind, sx, sy, r.time_precise() }, "\t"), false)
        Load.gh_update(UI.active.row)
      elseif Load.gh_bmp or Load.tip_key then
        Load.drag_done()
      end
      if M.lrel then Load.drag_done() end
      if M.lrel and outside then Load.drop(UI.active.row) end
    end
  end
end

local function draw_list(x, y, w, h)
  rect(x, y, w, h, C.bg)
  local rows = List.shown()
  local rh = D.row
  local n = #rows
  local visible = floor(h / rh)
  List.visible = visible
  local played = cfg.dim_played and Played.store()
  List.sel = clamp(List.sel, 1, max(1, n))
  List.scroll = clamp(List.scroll, 0, max(0, n - visible))
  if inrect(M.x, M.y, x, y, w, h) and M.wheel ~= 0 then
    List.scroll = clamp(List.scroll - floor(M.wheel / 40), 0, max(0, n - visible))
  end
  -- A middle-button drag scrolls by the pixel: List.shift is how far the top row is pushed up past the
  -- list's edge. Anything else that scrolls (the wheel, the keys, the scrollbar) goes back to whole rows.
  if List.scroll ~= List.shift_at or List.scroll >= n - visible then List.shift = 0 end
  List.shift_at = List.scroll
  local shift = List.shift or 0
  local dest, my = gfx.dest, M.y
  if shift ~= 0 then
    -- (the rows cut off at the top and the bottom: drawn on a picture of their own, and only the list's
    -- part of it copied; the mouse counts only inside the list)
    if List.buf_w ~= gfx.w or List.buf_h ~= gfx.h then
      List.buf_w, List.buf_h = gfx.w, gfx.h
      gfx.setimgdim(U.LIST_BUF, gfx.w, gfx.h)
    end
    gfx.dest = U.LIST_BUF
    rect(x, y - rh, w, h + 2 * rh, C.bg)
    if my < y or my >= y + h then M.y = -1e5 end
  end
  for i = List.scroll + 1, min(n, List.scroll + visible + (shift ~= 0 and 1 or 0)) do
    local row = rows[i]
    local hover = draw_list_row(row, i, x, y, w, rh, n, visible, played)
    handle_list_row(row, i, hover)
  end
  if shift ~= 0 then
    M.y = my
    local alpha, mode = gfx.a, gfx.mode
    gfx.dest, gfx.a, gfx.mode = dest, 1, 0
    gfx.blit(U.LIST_BUF, 1, 0, x, y, w, h, x, y, w, h)
    gfx.a, gfx.mode = alpha, mode
  end
  draw_list_scrollbar(x, y, w, h, n, visible)
  update_list_drag()
end
-- tuner and auto-preview
function List.on_select(row)
  if row.kind ~= "file" then return end
  if Tn.last_file ~= row.path then
    Tn.last_file = row.path
    Tn.detect(row.item)
  end
  List.pv_item = row.item
  if cfg.autoplay then Pv.play(row.item, 0) else Pv.stop() end
end

local function piano(x, y, w, h, item)
  local naturals = { "C", "D", "E", "F", "G", "A", "B" }
  local sharps = { C = "C#", D = "D#", F = "F#", G = "G#", A = "A#" }
  local kw = w / 7
  local cur = item and Tn.current_name(item)
  local hovered
  local function key_col(name, base)
    if Tn.locked == name then return C.on end
    if cur == name then return C.accent end
    return base
  end
  -- black keys are hit-tested first
  local blacks = {}
  for i, n in ipairs(naturals) do
    if sharps[n] then
      blacks[#blacks + 1] = { name = sharps[n], x = x + i * kw - kw * 0.3, w = kw * 0.6, h = h * 0.58 }
    end
  end
  for _, black in ipairs(blacks) do
    if inrect(M.x, M.y, black.x, y, black.w, black.h) then hovered = black.name end
  end
  for i, n in ipairs(naturals) do
    local kx = x + (i - 1) * kw
    if not hovered and inrect(M.x, M.y, kx, y, kw, h) then hovered = n end
    local c = key_col(n, { 0.9, 0.9, 0.9 })
    if hovered == n and c[1] > 0.85 and c ~= C.on and c ~= C.accent then c = { 0.78, 0.78, 0.78 } end
    rrect(kx + 1, y, kw - 2, h, px(2), c)
    text(n, kx, y + h - px(15), kw, px(14), { 0.15, 0.15, 0.15 }, 5, 2)
  end
  for _, black in ipairs(blacks) do
    local c = key_col(black.name, { 0.12, 0.12, 0.12 })
    if hovered == black.name and c[1] < 0.2 then c = { 0.3, 0.3, 0.3 } end
    rrect(black.x, y, black.w, black.h, px(2), c)
  end
  if hovered then
    local playing = (Pv.playing or Pv.paused) and item and Pv.file == item.path
    UI.status = (not playing and item) and ("Play it in " .. hovered .. " from the start (previews stay in this key)")
      or (Tn.locked == hovered) and ("Unlock " .. hovered)
      or ("Lock previews to " .. hovered .. " (samples are transposed to this key)")
    if M.lpress and not UI.active then
      UI.active = { id = "piano" }
      local playing = (Pv.playing or Pv.paused) and item and Pv.file == item.path
      if playing then
        -- while it plays: transposed where it is (the locked key clicked again: its own key again); "start it
        -- again" in the menu: from the start as well
        Tn.locked = Tn.locked ~= hovered and hovered or nil
        Pv.apply()
        if cfg.key_restart then Pv.replay(item) end
      elseif item then
        -- stopped: that key, from the start (the selection's)
        Tn.locked = hovered
        Pv.replay(item)
      else
        Tn.locked = Tn.locked ~= hovered and hovered or nil
      end
    end
  end
  if inrect(M.x, M.y, x, y, w, h) and M.rpress and not UI.active then UI.menu_req = { kind = "tuner" } end
end

-- controls: { w, draw(x, y, w), gap }
function Pv.controls(item, info)
  local bh = px(20)
  local buttons = {}
  local function add(w, fn, gap) buttons[#buttons + 1] = { w = w, draw = fn, gap = gap } end
  local function btn(id, label, on, fn, tip, w, gap, disabled)
    w = w or px(24)
    add(w, function(bx, by, draw_w)
      local clicked, hover = button(id, bx, by, draw_w, bh, label, on, disabled)
      if clicked then fn() end
      if hover then UI.status = tip end
    end, gap)
  end
  local function labeled(label, lw, fw, gap, fn)
    add(lw + fw, function(bx, by, draw_w)
      text(label, bx, by, lw, bh, mix(C.faint, C.text, 0.3), 4, 2)
      fn(bx + lw, by, draw_w - lw)
    end, gap)
  end
  gfx.setfont(2)
  local function lw(sx) return gfx.measurestr(sx) + px(6) end
  btn("pstart", "|<", false, function() Pv.play(item, 0) end, "Play from the start", nil, nil, not item)
  btn("pplay", ">", Pv.playing, function() Pv.toggle(item) end, "Play / stop (space)", nil, nil, not item)
  btn("ppause", "||", Pv.paused, function() Pv.pause() end, "Pause", nil, nil, not item)
  btn("pstop", "■", false, function() Pv.stop() end, "Stop", nil, nil, not item)
  for i = 1, #buttons do buttons[i].group = "transport" end
  btn("ploop", "Loop", cfg.loop, toggle("loop", Pv.apply), "Loop the preview", px(38))
  btn("pauto", "Auto", cfg.autoplay, toggle("autoplay"),
    "Preview automatically when a sample is selected", px(38))
  for i = 5, #buttons do buttons[i].group = "preview" end
  local volume_from = #buttons + 1
  labeled("Vol", lw("Vol"), px(58), px(4), function(bx, by, fw)
    field("pvol", bx, by, fw, bh, "Volume", cfg.vol_db, function(v) return v <= -60 and "-inf dB" or string.format("%.1f dB", v) end,
      0.25, -60, 12, 0, function(v)
        cfg.vol_db = v
        save_cfg("vol_db")
        Pv.apply()
      end)
  end)
  add(px(36), function(bx, by, draw_w)
    for ch = 0, 1 do
      local ok, pk = false, 0
      if Pv.p and r.APIExists("CF_Preview_GetPeak") then ok, pk = r.CF_Preview_GetPeak(Pv.p, ch) end
      local v = ok and clamp((20 * math.log(max(pk, 1e-6), 10) + 60) / 66, 0, 1) or 0
      rect(bx, by + px(2) + ch * px(9), draw_w, px(7), C.field)
      rect(bx, by + px(2) + ch * px(9), draw_w * v, px(7), C.meter)
    end
  end)
  for i = volume_from, #buttons do buttons[i].group = "volume" end
  labeled("Pitch", lw("Pitch"), px(64), px(8), function(bx, by, fw)
    field("ppitch", bx, by, fw, bh, "Pitch", cfg.pitch, function(v) return string.format("%+.2f st", v) end, 0.05, -24, 24, 0,
      Pv.set_pitch, "Pitch in semitones (drag, Shift/Ctrl = fine, double-click = 0)")
  end)
  buttons[#buttons].group = "pitch"
  local rate_from = #buttons + 1
  labeled("Rate", lw("Rate"), px(50), px(4), function(bx, by, fw)
    field("prate", bx, by, fw, bh, "Rate", cfg.rate, function(v) return string.format("%.3f", v) end, 0.005, 0.25, 4, 1,
      function(v)
        cfg.rate = v
        save_cfg("rate")
        Pv.apply()
      end, "Playback rate (drag, double-click = 1.0)")
  end)
  btn("plock", "Lock", cfg.ppitch, toggle("ppitch", Pv.apply),
    "Pitch lock: preserve pitch when changing the rate", px(40), px(8))
  for i = rate_from, #buttons do buttons[i].group = "rate" end
  buttons[rate_from].break_before = true
  labeled("Transients", lw("Transients"), px(40), px(8), function(bx, by, fw)
    field("ptrs", bx, by, fw, bh, "Transient sensitivity", cfg.tr_amt, function(v) return string.format("%d", v) end, 0.5,
      0, 100, 50, function(v)
        cfg.tr_amt = floor(v + 0.5)
        save_cfg("tr_amt")
      end,
      "Transient detection sensitivity (drag; double-click = 50, the default)")
  end)
  buttons[#buttons].group = "transients"
  local sync_from = #buttons + 1
  btn("psync", "Sync", cfg.sync, toggle("sync", Pv.apply),
    "Tempo match: play at the project tempo (" .. string.format("%g", r.Master_GetTempo()) .. " BPM)", px(40), px(8))
  for _, multiple in ipairs({ { 0.5, "x½" }, { 1, "x1" }, { 2, "x2" } }) do
    btn("pm" .. multiple[1], multiple[2], cfg.sync and cfg.sync_mult == multiple[1], function()
      cfg.sync_mult = multiple[1]
      cfg.sync = true
      save_cfg("sync_mult")
      save_cfg("sync")
      Pv.apply()
    end, "Tempo match at " .. multiple[2] .. " speed", px(30))
  end
  -- (Sync wraps with its speeds)
  for i = sync_from, #buttons do buttons[i].group = "sync" end
  -- the tempo readout keeps its place while Sync is off or no sample is picked, at one width, so that
  -- nothing in its row moves when Sync is clicked
  do
    local shown = item and cfg.sync
    local bpm, est = nil, false
    if shown then bpm, est = Info.bpm(item) end
    local s_ = bpm and ((est and "~" or "") .. string.format("%g", floor(bpm * 10 + 0.5) / 10) .. " → " ..
      string.format("%g", r.Master_GetTempo() * cfg.sync_mult) .. " BPM") or "no BPM"
    add(max(gfx.measurestr(s_), gfx.measurestr("~000.0 → 000.0 BPM")) + px(6), function(bx, by, draw_w)
      if shown then text(s_, bx, by, draw_w, bh, bpm and C.text or C.faint, 4, 2) end
    end, px(4))
    buttons[#buttons].group = "tempo-readout"
    buttons[#buttons].hidden = not shown
  end
  return buttons
end

-- -> items (x, y set), height
function Pv.layout(items, x, y, w)
  local bh, gap, section_gap = px(20), px(3), px(12)
  local cx, cy = x, y
  local rows = { y }
  for i, item in ipairs(items) do
    local section = i == 1 or items[i - 1].group ~= item.group
    local row_gap = (cx > x) and (section and section_gap or gap + (item.gap or 0)) or 0
    -- (an empty place that would start a row of its own takes none)
    if item.hidden and cx > x and cx + row_gap + item.w > x + w then
      item.w, item.group, row_gap, section = 0, nil, 0, false
    end
    if item.break_before and cx > x then
      cx, cy, row_gap = x, cy + bh + px(6), 0
      rows[#rows + 1] = cy
    end
    -- Keep each setting with its related controls when a row wraps.
    if section and item.group and cx > x then
      local gw = item.w
      local j = i + 1
      while items[j] and items[j].group == item.group do
        gw = gw + gap + (items[j].gap or 0) + items[j].w
        j = j + 1
      end
      if cx + row_gap + gw > x + w and gw <= w then
        cx, cy, row_gap = x, cy + bh + px(6), 0
        rows[#rows + 1] = cy
      end
    end
    if cx > x and cx + row_gap + item.w > x + w then
      cx, cy, row_gap = x, cy + bh + px(6), 0
      rows[#rows + 1] = cy
    end
    item.x, item.y = cx + row_gap, cy
    cx = cx + row_gap + item.w
  end
  -- Distribute spare width within each completed row. Preserve the measured
  -- gaps and each control's relative size; only the hit areas and fields grow.
  local first = 1
  while first <= #items do
    local last = first
    while last < #items and items[last + 1].y == items[first].y do last = last + 1 end
    local used = items[last].x + items[last].w - x
    local spare = w - used
    if spare > 0 then
      local bases, total = {}, 0
      for i = first, last do
        bases[i] = { x = items[i].x, w = items[i].w }
        total = total + items[i].w
      end
      local next_x, cumulative, assigned = x, 0, 0
      for i = first, last do
        local old = bases[i]
        local old_gap = i == first and 0 or old.x - bases[i - 1].x - bases[i - 1].w
        cumulative = cumulative + old.w
        local target = floor(spare * cumulative / total + 0.5)
        items[i].x = next_x + old_gap
        items[i].w = old.w + target - assigned
        next_x = items[i].x + items[i].w
        assigned = target
      end
    end
    first = last + 1
  end
  items.rows = rows
  return items, (cy - y) + (#items > 0 and (bh + px(6)) or 0)
end

local function draw_preview_header(item, info, x, y, w, pad)
  -- title line
  local title = item and (base_of(item.path)) or "No sample selected"
  local title_x, title_y = x + pad, y + px(3)
  local title_w, title_h = w * 0.5 - pad, px(16)
  local title_hover = item and inrect(M.x, M.y, title_x, title_y, title_w, title_h)
    and (not UI.active or UI.active.id == "preview-title")
  if title_hover and M.lpress and not UI.active then
    -- Use the same drop path as a file row, including its drag ghost and
    -- track/rack targeting. The name can still be clicked without inserting.
    UI.active = { id = "preview-title", x0 = M.x, y0 = M.y,
      row = { kind = "file", label = title, path = item.path, item = item } }
  end
  if title_hover and not (UI.active and UI.active.drag) then
    UI.status = "Drag the sample name onto a track, the arrange, or the MXS Chain"
  end
  local meta = {}
  if info.len then meta[#meta + 1] = string.format("%d:%05.2f", floor(info.len / 60), info.len % 60) end
  do
    local bpm, est = nil, false
    if item then bpm, est = Info.bpm(item) end
    if bpm then meta[#meta + 1] = (est and "~" or "") .. string.format("%g BPM", floor(bpm * 10 + 0.5) / 10) end
  end
  if info.key then meta[#meta + 1] = info.key end
  if info.midi then meta[#meta + 1] = #info.midi.notes .. " notes" end
  if info.srate then meta[#meta + 1] = string.format("%g kHz", info.srate / 1000) end
  if info.nch then meta[#meta + 1] = info.nch == 1 and "mono" or (info.nch == 2 and "stereo" or (info.nch .. " ch")) end
  text(title, title_x, title_y, title_w, title_h, title_hover and C.accent or C.text, 4, 3)
  text(table.concat(meta, "  ·  "), x + w * 0.5, y + px(3), w * 0.5 - pad, px(16), C.faint, 6, 2)
end

-- Handle selection and drag state after rendering the current waveform frame.
local function handle_waveform_input(item, view)
  local len, wx, wy, ww, wh = view.len, view.wx, view.wy, view.ww, view.wh
  local tx, xt, tol = view.tx, view.xt, view.tol
  local snap, manual, a0, sxm = view.snap, view.manual, view.a0, view.sxm
  local over = inrect(M.x, M.y, wx, wy, ww, wh) and (not UI.active)
  local near_marker = cfg.align and over and abs(M.x - sxm) <= px(4) and M.y < wy + px(12)
  -- (a left drag never changes the selection: it takes it out. Right-drag selects)
  local inside = Rz.has(item.path) and over and M.x >= tx(Rz.a) and M.x <= tx(Rz.b)
  if over then
    UI.status = near_marker and ("Alignment marker: " .. floor((snap - a0) * 1000 + 0.5) ..
      " ms after the start - drag to move, double-click to reset" .. (manual and "" or " (auto: first transient)"))
      or inside and "Drag the selection out to the arrange / rack - click to play - wheel / Ctrl+Left/Right: move it - Ctrl+wheel: zoom"
      or "Click: play from here - drag: take the part between two transients out - right-drag: select - Ctrl+wheel: zoom"
  end
  -- the wheel: Ctrl zooms (up: in), else it moves the selection (down: right) and plays it; with none, a zoomed
  -- view scrolls
  if inrect(M.x, M.y, wx, wy, ww, wh) and M.wheel ~= 0 and not view.midi then
    Wv.acc = Wv.acc + M.wheel
    local steps = Wv.acc >= 0 and floor(Wv.acc / 120) or -floor(-Wv.acc / 120)
    Wv.acc = Wv.acc - steps * 120
    if steps ~= 0 then
      if M.ctrl then
        Wv.zoom(steps, xt(M.x) / len, len)
      elseif Rz.has(item.path) then
        local dir = steps < 0 and 1 or -1
        local moved = false
        for _ = 1, abs(steps) do moved = Rz.move(item.path, len, dir) or moved end
        if moved then
          Wv.show(Rz.a / len, Rz.b / len)
          Pv.replay(item)
        end
      elseif Wv.b - Wv.a < 1 then
        local span = Wv.b - Wv.a
        Wv.a = clamp(Wv.a - steps * span * 0.25, 0, 1 - span)
        Wv.b = Wv.a + span
      end
    end
  end
  local function snapped(t) return (not (M.shift or M.alt) and Tr.nearest(item.path, t, tol)) or t end
  local function drag_row() return { kind = "file", label = base_of(item.path), path = item.path, item = item } end
  if over and M.lpress then
    if near_marker then
      if M.dbl then Rz.snap = nil else UI.active = { id = "rzmark" } end
    elseif M.dbl then
      Rz.a, Rz.b = Rz.segment(item.path, xt(M.x), len)
      Rz.snap = nil
      Pv.replay(item)
      UI.active = { id = "wave" }
    elseif inside then
      UI.active = { id = "rzdrag", x0 = M.x, y0 = M.y, t = xt(M.x), row = drag_row() }
    else
      -- (drag: the segment under the mouse)
      UI.active = { id = "segdrag", x0 = M.x, y0 = M.y, t = xt(M.x) }
    end
  end
  -- right-drag selects; right-click: menu
  if over and M.rpress then UI.active = { id = "rzsel", x0 = M.x, t0 = snapped(xt(M.x)) } end
  if UI.active and UI.active.id == "rzmark" and M.lb then Rz.snap = clamp(snapped(xt(M.x)), Rz.range(item.path, len)) end
  if UI.active and UI.active.id == "segdrag" then
    if M.lb and (abs(M.x - UI.active.x0) > px(DRAG_PX) or abs(M.y - UI.active.y0) > px(DRAG_PX)) then
      Rz.a, Rz.b = Rz.segment(item.path, UI.active.t, len)
      Rz.snap = nil
      UI.active = { id = "rzdrag", x0 = UI.active.x0, y0 = UI.active.y0, t = UI.active.t, row = drag_row(), drag = true }
    elseif M.lrel then
      Rz.clear()
      Pv.play(item, UI.active.t)
    end
  end
  if UI.active and UI.active.id == "rzsel" then
    if M.rb and abs(M.x - UI.active.x0) > px(3) then
      local t = snapped(xt(M.x))
      Rz.a, Rz.b = min(UI.active.t0, t), max(UI.active.t0, t)
      UI.active.moved = true
    elseif not M.rb then
      if UI.active.moved then
        Pv.replay(item)
      else UI.menu_req = { kind = "wave", item = item, len = len, t = xt(M.x) } end
      UI.active = nil
    end
  end
  if UI.active and UI.active.id == "rzdrag" and not UI.active.drag and M.lb
    and (abs(M.x - UI.active.x0) > px(DRAG_PX) or abs(M.y - UI.active.y0) > px(DRAG_PX)) then
    UI.active.drag = true
  end
  if UI.active and UI.active.id == "rzdrag" and M.lrel and not UI.active.drag then Pv.play(item, UI.active.t) end
end

local function draw_preview_waveform(item, info, x, y, w, pad)
  -- waveform: click = play from there, drag = razor selection (snaps to transients, shift = free),
  -- double-click = the segment between two transients, drag a selection = take that part out,
  -- yellow dashed line = alignment marker (snap offset) that lands on the drop position / cursor
  local wy, wh = y + px(21), px(50)
  local wx, ww = x + pad, w - 2 * pad
  rrect(wx, wy, ww, wh, px(3), C.field)
  if item then
    Rz.set_file(item.path)
    Wv.set_file(item.path)
    if info.midi then Wv.a, Wv.b = 0, 1 end
    local pk = not info.midi and Wave.peaks(item.path, max(2, ww - px(2)))
    -- (zoomed in: finer peaks, in steps of twice as many so a zoom doesn't build them anew each time; the
    -- whole file's until they are there)
    local span = Wv.b - Wv.a
    if pk and span < 0.99 then
      local cols = max(2, ww - px(2))
      while cols * span < ww - px(2) and cols < 1048576 do cols = cols * 2 end
      pk = Wave.peaks(item.path, cols) or pk
    end
    local len = (pk and pk.len) or info.len
    if info.midi and len and len > 0 then
      -- a MIDI file: its notes, as a small piano roll
      local midi_info, ny, nh = info.midi, wy + px(3), wh - px(6)
      local span = max(6, midi_info.hi - midi_info.lo + 1)
      local lo = midi_info.lo - floor((span - (midi_info.hi - midi_info.lo + 1)) / 2)
      local rh = nh / span
      for _, n in ipairs(midi_info.notes) do
        local x0 = floor(wx + px(1) + (ww - px(2)) * clamp(n[1] / len, 0, 1))
        local x1 = floor(wx + px(1) + (ww - px(2)) * clamp(n[2] / len, 0, 1))
        local y0 = floor(ny + nh - (n[3] - lo + 1) * rh)
        rect(x0, y0, max(1, x1 - x0 - 1), max(1, floor(rh) - (rh >= 4 and 1 or 0)), C.accent, 0.9)
      end
    else
      Wave.draw(pk, wx + px(1), wy + px(3), ww - px(2), wh - px(6), C.accent, 0.9, Wv.a, Wv.b)
    end
    if len and len > 0 then
      -- (the view: Wv.a..Wv.b of the file; tx unclamped, cx kept to the waveform, shown: in it)
      local va, vspan = Wv.a, Wv.b - Wv.a
      local function tx(t) return wx + ww * (t / len - va) / vspan end
      local function cx(t) return clamp(tx(t), wx, wx + ww) end
      local function shown(t) local xx = tx(t) return xx >= wx and xx <= wx + ww end
      local function xt(px_) return len * clamp(va + (px_ - wx) / ww * vspan, 0, 1) end
      local tol = len * vspan * px(6) / ww
      Wv.box = { wx, wy, ww, wh, len }
      local trs = Tr.get(item.path)
      -- transient ticks
      for _, tr in ipairs(trs) do
        if shown(tr) then
          local xx = tx(tr)
          rect(xx, wy, 1, wh, C.field_text, 0.18)
          gfx.set(C.field_text[1], C.field_text[2], C.field_text[3], 0.6)
          gfx.triangle(xx - px(3), wy + wh, xx + px(3), wy + wh, xx, wy + wh - px(4))
        end
      end
      -- selection
      if Rz.has(item.path) then
        local x0, x1 = cx(Rz.a), cx(Rz.b)
        rect(wx, wy, x0 - wx, wh, C.field, 0.55)
        rect(x1, wy, wx + ww - x1, wh, C.field, 0.55)
        rect(x0, wy, x1 - x0, wh, C.accent, 0.18)
        if shown(Rz.a) then rect(x0, wy, 1, wh, C.accent) end
        if shown(Rz.b) then rect(x1 - 1, wy, 1, wh, C.accent) end
      end
      -- alignment marker
      local snap, manual = Rz.snap_time(item.path, len)
      local a0 = Rz.range(item.path, len)
      local sxm = tx(snap)
      if cfg.align and shown(snap) then
        for yy = wy, wy + wh - 1, px(6) do rect(sxm, yy, max(1, px(1)), px(3), C.marker) end
        gfx.triangle(sxm - px(4), wy, sxm + px(4), wy, sxm, wy + px(5))
        local ms = floor((snap - a0) * 1000 + 0.5)
        if ms > 0 then text(tostring(ms), sxm + px(4), wy + px(1), px(40), px(12), C.marker, 4, 2) end
      end
      -- playhead
      if (Pv.playing or Pv.paused) and Pv.file == item.path and shown(Pv.position()) then
        rect(tx(Pv.position()), wy, max(1, px(1)), wh, C.text)
      end

      handle_waveform_input(item, {
        len = len, wx = wx, wy = wy, ww = ww, wh = wh,
        tx = cx, xt = xt, tol = tol, snap = snap, manual = manual, a0 = a0, sxm = sxm, midi = info.midi,
      })
    end
  end
  return wy, wh, wx
end

local function draw_preview_tuner(item, x, y, w, h, pad, wy, wh, ctl_h)
  -- tuner: key, lock, source
  local py = wy + wh + px(5) + ctl_h
  local ph = y + h - py - pad
  if ph < px(24) then return end
  local srcw = px(38)
  local det = Tn.detected and Tuner.freq_to_name(Tn.detected) or "-"
  local src_lbl = Tn.mode_src == "metadata" and "meta" or (Tn.mode_src == "file name" and "name" or (Tn.mode_src and "algo" or ""))
  local clicked, hover = button("tsrc", x + pad, py, srcw, ph, "", Tn.bypass, not item)
  text(det, x + pad, py + ph / 2 - px(15), srcw, px(16), Tn.bypass and C.on_text or C.text, 5, 3)
  text(src_lbl, x + pad, py + ph / 2 + px(1), srcw, px(14), Tn.bypass and C.on_text or C.faint, 5, 2)
  if clicked and item then
    Tn.bypass = not Tn.bypass
    Tn.detect(item)
    Pv.apply()
  end
  if hover then
    UI.status = (Tn.mode_src and ("Detected " .. det .. " via " .. Tn.mode_src) or "No key detected") ..
      " - click to " .. (Tn.bypass and "use metadata / file name again" or "force the pitch algorithm")
  end
  piano(x + pad + srcw + px(4), py, w - 2 * pad - srcw - px(4), ph, item)
end

local function draw_preview(x, y, w, h, item, ctrls, ctl_h)
  rect(x, y, w, h, C.panel)
  rect(x, y, w, 1, C.border)
  local pad = D.pad
  local info = item and Info.get(item) or {}
  draw_preview_header(item, info, x, y, w, pad)
  local wy, wh, wx = draw_preview_waveform(item, info, x, y, w, pad)
  local controls_y = wy + wh + px(5)
  for _, c in ipairs(ctrls) do
    c.draw(c.x + wx, c.y + controls_y, c.w)
  end
  draw_preview_tuner(item, x, y, w, h, pad, wy, wh, ctl_h)
end

-------------------------------------------------------------------------
-- Menus
-------------------------------------------------------------------------

local function popup(items)
  local str, fns = U.menu_string(items)
  gfx.x, gfx.y = UI.menu_anchor and UI.menu_anchor.x or M.x, UI.menu_anchor and UI.menu_anchor.y or M.y
  local choice = gfx.showmenu(str)
  if choice > 0 and fns[choice] then fns[choice]() end
end

local Menu = {}

function Menu.tuner_items()
  local function setv(k, v)
    return function()
    cfg[k] = v
    save_cfg(k)
    if Pv.item then Tn.detect(Pv.item) end
    Pv.apply()
  end
  end
  return {
    { "Pitch: continuous", setv("pitch_mode", 1), checked = cfg.pitch_mode == 1 },
    { "Pitch: quarter tones", setv("pitch_mode", 2), checked = cfg.pitch_mode == 2 },
    { "Pitch: semitones", setv("pitch_mode", 3), checked = cfg.pitch_mode == 3 },
    "-",
    { "Transpose with rate instead of pitch", setv("rate_mode", cfg.rate_mode == 1 and 0 or 1), checked = cfg.rate_mode == 1 },
    "-",
    { "Algorithm: FFT", setv("algo", 2), checked = cfg.algo == 2 },
    { "Algorithm: FTC (zero crossings)", setv("algo", 1), checked = cfg.algo == 1 },
    { "Analysis window…", function()
        local ok, v = Modal.inputs("Pitch detection", 1, "Window in seconds (0.1 - 10):", tostring(cfg.algo_window))
        v = tonumber(ok and v)
        if v then
          cfg.algo_window = clamp(v, 0.1, 10)
          save_cfg("algo_window")
          if Pv.item then Tn.detect(Pv.item) end
        end
      end },
    "-",
    { "Read key from metadata", toggle("parse_meta", function()
      if Pv.item then Tn.detect(Pv.item) end
    end), checked = cfg.parse_meta },
    { "Read key from the file name", toggle("parse_name", function()
      if Pv.item then Tn.detect(Pv.item) end
    end), checked = cfg.parse_name },
    "-",
    { "Unlock key", function()
      Tn.locked = nil
      Pv.apply()
    end, disabled = not Tn.locked },
  }
end

-- REAPER's stretch / pitch modes
function Menu.stretch_sub()
  local cur = tonumber(cfg.stretch) or -1
  local function set(v)
    return function()
    cfg.stretch = v
    save_cfg("stretch")
    Pv.apply()
  end
  end
  local items = { { "Project default", set(-1), checked = cur < 0 }, "-" }
  for i = 0, 63 do
    local ok, name = r.EnumPitchShiftModes(i)
    if not ok then break end
    if name and name ~= "" then
      local subs = {}
      for k = 0, 63 do
        local sn = r.EnumPitchShiftSubModes(i, k)
        if not sn then break end
        local v = (i << 16) | k
        subs[#subs + 1] = { sn, set(v), checked = cur == v }
      end
      items[#items + 1] = { name .. ((cur >= 0 and (cur >> 16) == i) and "  *" or ""), nil, sub = subs }
    end
  end
  return items
end

function Menu.wave(item, len, time)
  local has = Rz.has(item.path)
  popup({
    { "Play selection / play from the start\tshift+space", function() Pv.replay(item) end },
    { "Select between transients here", function()
        Rz.a, Rz.b = Rz.segment(item.path, time, len)
        Rz.snap = nil
      end },
    { "Clear selection", function()
      Rz.clear()
      Pv.apply()
    end, disabled = not has },
    "-",
    { "Insert " .. (has and "selection" or "sample") .. " at the edit cursor (selected track)", function()
        local res = Load.row({ kind = "file", label = base_of(item.path), path = item.path, item = item })
        if res then UI.flash = { text = res, t = r.time_precise() } end
      end },
    "-",
    { IS_MAC and "Open location in Finder" or IS_WIN and "Open location in Explorer" or "Open location in file manager",
      function() Load.reveal(item.path) end },
    { "Open location in browser", function() reveal_in_browser(item.path) end },
    "-",
    { "Place the alignment marker here", function() Rz.snap = clamp(time, Rz.range(item.path, len)) end },
    { "Alignment marker: first transient (auto)", function() Rz.snap = nil end, checked = Rz.snap == nil },
    { "Align the marker to the drop position / edit cursor (snap offset)", toggle("align"), checked = cfg.align },
    "-",
    { "Stretch / pitch algorithm (preview and insert)", nil, sub = Menu.stretch_sub() },
    { "Transient sensitivity", nil, sub = {
        choice("Low (25)", "tr_amt", 25),
        choice("Default (50)", "tr_amt", 50),
        choice("High (75)", "tr_amt", 75),
      } },
  })
end

local function add_collection_menu_items(row, items)
  -- collections (REAPER's FX folders)
  if Data.folder_item(row.item) then
    local function refresh(ok, err, msg)
      local keep = Side.sel and Side.sel.id
      Data.load_folders()
      Side.build()
      if keep and Side.by_id[keep] then Side.sel = Side.by_id[keep] end
      Search.start()
      UI.flash = { text = ok and msg or err, t = r.time_precise() }
      if not ok then r.MB(err, TITLE, 0) end
    end
    local sub = {}
    for _, folder in ipairs(Data.folders) do
      local inside = false
      for _, q in ipairs(folder.items) do
        if q == row.item then inside = true end
      end
      sub[#sub + 1] = { folder.name, function()
          local ok, err = Data.add_to_folder(folder.name, row.item)
          refresh(ok, err, "Added " .. row.label .. " to " .. folder.name)
        end, checked = inside, disabled = inside }
    end
    if #sub > 0 then sub[#sub + 1] = "-" end
    sub[#sub + 1] = { "New collection...", function()
        local ok_, name = Modal.inputs("New collection", 1, "Name:,extrawidth=120", "")
        name = ok_ and name:match("^%s*(.-)%s*$") or ""
        if name ~= "" then
          local ok, err = Data.add_to_folder(name, row.item)
          refresh(ok, err, "Added " .. row.label .. " to the new collection " .. name)
        end
      end }
    items[#items + 1] = "-"
    items[#items + 1] = { "Add to collection", nil, sub = sub }
    local cur = Side.sel and Side.sel.id and Side.sel.id:match("^folder:(.+)$")
    if cur then
      items[#items + 1] = { "Remove from " .. cur, function()
          local ok, err = Data.remove_from_folder(cur, row.item)
          refresh(ok, err, "Removed " .. row.label .. " from " .. cur)
        end }
    end
  end
end

-- Hide / Unhide, for a row with something behind it
function Menu.hide_entry(row)
  local hidden = Data.is_hidden(row.item)
  return { hidden and "Unhide" or "Hide (from every list, search and collection; see Hidden)", function()
      Data.set_hidden(row.item, not hidden)
      Search.start()
      UI.flash = { text = (hidden and "Unhid " or "Hid ") .. row.label, t = r.time_precise() }
    end }
end

function Menu.row(row)
  local items = {}
  if row.kind == "script" then
    popup({
      Menu.hide_entry(row),
      "-",
      { "Run", function() Load.run_script(row.item) end },
      { "Copy command ID (" .. row.item.id .. ")", function()
          if r.APIExists("CF_SetClipboard") then r.CF_SetClipboard(row.item.id) end
        end, disabled = not r.APIExists("CF_SetClipboard") },
      { "Copy script path", function()
          if r.APIExists("CF_SetClipboard") then r.CF_SetClipboard(row.item.path) end
        end, disabled = not r.APIExists("CF_SetClipboard") },
    })
    return
  end
  if row.kind ~= "dir" and row.kind ~= "group" and row.kind ~= "note" then
    items[#items + 1] = { "Load (on the selected track)", function() Load.row(row) end }
    if row.kind == "fx" then
      items[#items + 1] = { "Load on a new track", function() Load.row(row, { new_track = true }) end }
      local nick = Data.nick(row.item)
      items[#items + 1] = { "Nickname..." .. (nick and ("  (" .. nick .. ")") or ""), function()
          local ok, v = Modal.inputs("Nickname for " .. row.item.name, 1, "Nickname:,extrawidth=120", nick or "")
          if ok then
            Data.set_nick(row.item, v)
            Search.start()
          end
        end }
      if nick then
        items[#items + 1] = { "Remove nickname", function()
        Data.set_nick(row.item, nil)
        Search.start()
      end }
      end
      items[#items + 1] = { "Never open this plug-in's window when it is added (shared with the rack)", function()
          U.nowin_toggle(row.item.full or row.item.name or "")
        end, checked = U.nowin(row.item.full or row.item.name or "") }
      add_collection_menu_items(row, items)
    end
    if row.item then
      items[#items + 1] = "-"
      items[#items + 1] = Menu.hide_entry(row)
    end
  end
  if row.path then
    if row.kind == "file" then
      items[#items + 1] = { Data.favorite_set[row.path] and "Remove from Sample Favorites" or "Add to Sample Favorites", function()
        Data.toggle_sample_favorite(row.path)
        if Side.sel and Side.sel.id == "sample_favorites" then Search.start() end
      end }
    end
    items[#items + 1] = { "Show in Media Explorer", function() r.OpenMediaExplorer(row.path, false) end,
      disabled = row.kind ~= "file" }
    items[#items + 1] = { "Show in file manager", function() Load.reveal(row.path) end }
    items[#items + 1] = { "Copy path", function()
      if r.APIExists("CF_SetClipboard") then r.CF_SetClipboard(row.path) end
    end, disabled = not r.APIExists("CF_SetClipboard") }
    if row.kind == "dir" then
      items[#items + 1] = { "Add to Places", function()
        if Places.add(row.path) then
          Side.build()
          Index.start()
        end
      end }
    end
  end
  if #items > 0 then popup(items) end
end

function Menu.main()
  local docked = gfx.dock(-1) & 1 == 1
  popup({
    { "Dock window", function()
        if docked then
          gfx.dock(0)
          return
        end
        -- (a side docker first)
        for i = 0, 15 do
          local p = r.DockGetPosition(i)
          if p == 1 or p == 3 then
            gfx.dock(1 | (i << 8))
            return
          end
        end
        gfx.dock(1)
      end, checked = docked },
    "-",
    { "Search subfolders", toggle("sub", Search.start), checked = cfg.sub },
    { "Index the folders in the background (search without reading the disk)", toggle("index", function()
        Index.start()
        Search.start()
      end), checked = cfg.index },
    { "Rescan plug-ins, folders and databases", function()
        Dir.gen = Dir.gen + 1
        Index.start()
        FONT = U.font(EXT, true)
        update_metrics()
        DeviceAPI.load(SCRIPT_DIR, r)
        DeviceAPI.install(r)
        Data.load_plugins()
        Data.load_scripts()
        Data.load_folders()
        Data.load_dbs()
        Side.build()
        Search.start()
      end },
    "-",
    { "Preview through the selected track (with its FX)", toggle("through_track"), checked = cfg.through_track },
    { "MIDI files: through an armed MIDI track (else a sine)", function()
      cfg.midi_preview = "armed"
      save_cfg("midi_preview")
    end,
      checked = cfg.midi_preview ~= "sine" },
    choice("MIDI files: always a sine", "midi_preview", "sine"),
    { "Dim samples that were already played", toggle("dim_played"), checked = cfg.dim_played },
    { "Forget played samples (" .. (({ project = "this project", session = "this session", search = "this search" })[cfg.played_scope] or "all") .. ")",
      function() Played.clear() end },
    { "Stop the preview when you click outside the browser", toggle("stop_on_leave"), checked = cfg.stop_on_leave },
    { "Show scripts in \"All results\"", toggle("scripts_in_all", Search.start), checked = cfg.scripts_in_all },
    { "Played samples (dimmed)", nil, sub = {
        { "Remembered across all projects", function()
          cfg.played_scope = "global"
          save_cfg("played_scope")
        end,
          checked = cfg.played_scope ~= "project" and cfg.played_scope ~= "session" and cfg.played_scope ~= "search" },
        { "Per project (saved with the project)", function()
          cfg.played_scope = "project"
          save_cfg("played_scope")
        end,
          checked = cfg.played_scope == "project" },
        { "Per session (forgotten when the project / REAPER closes; each open project its own)", function()
            cfg.played_scope = "session"
            save_cfg("played_scope")
        end, checked = cfg.played_scope == "session" },
        { "Per search (forgotten when the search is cleared)", function()
            cfg.played_scope = "search"
            save_cfg("played_scope")
        end, checked = cfg.played_scope == "search" },
        "-",
        { "Forget played samples (" .. (({ project = "this project", session = "this session", search = "this search" })[cfg.played_scope] or "all") .. ")",
          function() Played.clear() end },
      } },
    { "Stretch / pitch algorithm (preview and insert)", nil, sub = Menu.stretch_sub() },
    -- (shared with the MXS Chain; off: the plug-in stays closed until you open it)
    { "Open plug-in after adding", function()
        r.SetExtState(RACK, "float_mode", Load.float_mode() == "none" and "all" or "none", true)
      end, checked = Load.float_mode() ~= "none" },
    { "   except JS plug-ins", function()
        r.SetExtState(RACK, "float_mode", Load.float_mode() == "nojs" and "all" or "nojs", true)
      end, checked = Load.float_mode() == "nojs", disabled = Load.float_mode() == "none" },
    { "Plug-ins that never open their window (" .. #U.rack_list("no_window") .. ")", nil,
      sub = U.nowin_menu("(also: right-click a plug-in > Never open this plug-in's window)") },
    { "Center a plug-in window the first time it opens", U.anchor_windows_toggle,
      checked = U.anchor_windows() and HAS_JS, disabled = not HAS_JS },
    { "Align inserted samples at their marker / first transient (snap offset)", toggle("align"), checked = cfg.align },
    { "Plug-in formats: which first", nil, sub = (function()
        local items = {}
        for _, order in ipairs(Data.FORMAT_ORDERS) do
          items[#items + 1] = { order:gsub(",", ", ") .. (order == "CLAP,VST3,VST" and "  (default)" or ""), function()
              cfg.format_order = order
              save_cfg("format_order")
              Data.load_plugins()
              Data.load_folders()
              Side.build()
              Search.start()
            end, checked = cfg.format_order == order }
        end
        return items
      end)() },
    { "Insert instruments (VSTi, VST3i, CLAPi, RS5K) at the start of the chain", function()
        r.SetExtState(RACK, "inst_first", Load.inst_first() and "0" or "1", true)
      end, checked = Load.inst_first() },
    { "Insert samples with the preview's rate / pitch", toggle("insert_settings"), checked = cfg.insert_settings },
    { "Keyboard: a key clicked while the sample plays starts it again (else: transposed where it is)",
      toggle("key_restart"), checked = cfg.key_restart },
    { "While the project plays, a synced loop starts in time with the bar (its start on beat 1)", toggle("in_time"), checked = cfg.in_time },
    { "Ask how to import files with embedded tempo (REAPER's prompt)", toggle("tempo_prompt"), checked = cfg.tempo_prompt },
    "-",
    { "UI scale", nil, sub = (function()
        local t = {}
        for _, v in ipairs({ 120, 110, 100, 90, 80, 70 }) do
          t[#t + 1] = choice(v .. " %", "scale", v)
        end
        return t
      end)() },
    { "Tuner", nil, sub = Menu.tuner_items() },
  })
end

--------------------------------------------------------------------------
-- Keyboard
--------------------------------------------------------------------------

-- Keys the browser doesn't use go to REAPER (MXS Keys.lua, shared with the other tools)
local Keys = dofile(SCRIPT_DIR .. "/MXS Keys.lua")(M)


-- a typed character's codepoint, or nil for a special key (gfx.getchar packs those as short ASCII
-- names: 'up' = 30064, 'f1' ..; unicode comes as 'u' << 24 | codepoint)
local function typed(key)
  if key >> 24 == 0x75 then return key & 0xFFFFFF end
  if key < 32 or key == 127 then return nil end
  if key < 256 then return key end
  if Keys.special[key] then return nil end
  local x = key
  while x > 0 do
    local b = x & 0xFF
    if not ((b >= 0x61 and b <= 0x7A) or (b >= 0x30 and b <= 0x39)) then return key end
    x = x >> 8
  end
  return nil
end

local function move_selection(rows, dir)
  if dir < 0 then
    List.sel = max(1, List.sel - 1)
  else List.sel = min(#rows, List.sel + 1) end
  List.focus = false
  if rows[List.sel] then List.on_select(rows[List.sel]) end
end

-- Alt+Up / Down: the sidebar's entry above or below, through Collections, Categories and Places
-- (not "Add Folder...", which asks for one).
local function step_side(dir)
  local all, at = {}, 0
  for _, sec in ipairs(Side.sections or {}) do
    for _, entry in ipairs(sec.entries) do
      if entry.kind ~= "action" then
        all[#all + 1] = entry
        if entry == Side.sel then at = #all end
      end
    end
  end
  if #all == 0 then return end
  local to = all[clamp(at == 0 and 1 or at + dir, 1, #all)]
  if to ~= Side.sel then
    select_side(to)
    Side.reveal = to
  end
end

local function focus_search()
  -- Ctrl+F while focused switches to all results.
  if List.focus then
    local all = Side.by_id["all"]
    if all and Side.sel ~= all then
      Side.sel = all
      r.SetExtState(EXT, "side_sel", all.id, true)
      List.sel, List.scroll = 1, 0
      Search.start()
    end
  end
  List.focus, List.all = true, List.query ~= ""
end

local function backspace_search(key)
  if List.query == "" then return end
  if List.all then
    List.query = ""
  elseif M.ctrl or key == 127 then
    -- Ctrl+Backspace removes the last word.
    List.query = List.query:gsub("%s+$", ""):gsub("[^%s]+$", "")
  else
    local o = utf8.offset(List.query, -1)
    List.query = o and List.query:sub(1, o - 1) or ""
  end
  Search.start()
end

local function keep_selection_visible()
  local visible = List.visible or 1
  if List.sel <= List.scroll then List.scroll = List.sel - 1 end
  if List.sel > List.scroll + visible then List.scroll = List.sel - visible end
end

local function handle_key(c)
  Keys.read_mods()
  c = Keys.normalize(c)
  local rows = List.shown()
  local cur = rows[List.sel]
  local pv_item = (cur and cur.kind == "file" and cur.item) or List.pv_item
  local pitch_item = (Pv.item and (Pv.playing or Pv.paused) and Pv.item)
    or (cur and cur.kind == "file" and cur.item)
  -- the file the waveform's selection is on (the one shown)
  local sel_item
  for _, it in ipairs({ List.pv_item or false, pv_item or false, Pv.item or false }) do
    if it and it.path and Rz.has(it.path) and not sel_item then sel_item = it end
  end
  if (c == 30064 or c == 1685026670) and pitch_item and (M.ctrl or M.shift) and not M.alt then
    Pv.set_pitch(cfg.pitch + (c == 30064 and 1 or -1) * (M.shift and 12 or 1))
  elseif (c == 30064 or c == 1685026670) and M.alt and not M.ctrl and not M.shift then
    step_side(c == 30064 and -1 or 1)
  elseif c == 30064 then          -- up
    move_selection(rows, -1)
  elseif c == 1685026670 then -- down
    move_selection(rows, 1)
  elseif (c == 1818584692 or c == 1919379572) and M.ctrl and not M.shift and not M.alt and sel_item then
    -- Ctrl+Left / Right with a selection: it moves a part along, and plays
    local len = Info.get(sel_item).len
    if Rz.move(sel_item.path, len, c == 1919379572 and 1 or -1) then
      if Wv.path == sel_item.path then Wv.show(Rz.a / len, Rz.b / len) end
      Pv.replay(sel_item)
    end
  elseif c == 1818584692 and M.ctrl and not M.shift and not M.alt and Pv.playing and Pv.item then
    -- Skip the marker Left would reach, using the active preview even if another row is selected.
    Pv.step(Pv.item, -1, true)
  elseif c == 1818584692 and M.shift and not M.ctrl and not M.alt then
    Pv.replay(pv_item)
  elseif c == 1919379572 or c == 1818584692 then
    local dir = c == 1919379572 and 1 or -1
    if cur and (cur.kind == "dir" or cur.kind == "group") then
      List.open[cur.path or cur.key] = dir > 0 or nil
      if not List.results then List.build_tree() end
    elseif cur and cur.kind == "file" then
      -- (transient jump / replay)
      Pv.step(cur.item, dir)
    end
  elseif c == 32 and M.shift then
    Pv.replay(pv_item)
  elseif c == 13 and cur and (cur.kind == "dir" or cur.kind == "group") then
    -- (a folder: Enter opens or closes it, as a click does; the arrows only move)
    local k = cur.path or cur.key
    List.open[k] = not List.open[k] or nil
    if not List.results then List.build_tree() end
  elseif c == 13 then
    Load.row(rows[List.sel])
  elseif c == 27 then
    if List.query ~= "" then
      List.query = ""
      Search.start()
    end
    List.focus = false
  elseif c == 6 and M.ctrl then
    focus_search()
    return
  elseif c == 1 and M.ctrl then  -- ctrl+A: select the whole search text
    List.focus, List.all = true, List.query ~= ""
    return
  elseif c == 8 or c == 127 then
    backspace_search(c)
  elseif c == 32 and not List.focus then
    -- (space: pause / play)
    if Pv.playing or (Pv.paused and pv_item and Pv.file == pv_item.path) then
      Pv.pause()
    else
      Pv.play(pv_item, Rz.has(pv_item and pv_item.path) and Rz.a or 0)
    end
  elseif List.focus and typed(c) and not M.ctrl and not M.alt then
    if List.all then List.query = "" end
    List.query = List.query .. utf8.char(typed(c))
    Search.start()
    List.sel, List.scroll = 1, 0
  else
    Keys.forward(c)
  end
  List.all = false
  keep_selection_visible()
end

--------------------------------------------------------------------------
-- Main
------------------------------------------------------------------------

-- grab hand while panning (U.GRAB_ROWS)
local Grab = {}

-- This window's handle, checked before use and re-found when it has gone. A
-- handle kept from an earlier dock state is the long-session failure: the
-- cursor intercept gets released on a window that no longer exists, the live
-- one keeps REAPER's arrow, and the number fields stop swallowing the pointer.
-- A failed lookup never replaces a handle that still works -- JS_Window_Find
-- goes by title, and that can come back empty for a frame while docking.
function Grab.valid(h)
  if not h then return nil end
  if r.APIExists("JS_Window_IsWindow") and not r.JS_Window_IsWindow(h) then return nil end
  return h
end

function Grab.window()
  if not HAS_JS then return nil end
  if not Grab.valid(Grab.hwnd) then
    Grab.hwnd = Grab.valid(r.JS_Window_Find(TITLE, true)) or nil
  end
  return Grab.hwnd
end

-- (WM_SETCURSOR held so REAPER doesn't switch it back)
function Grab.set(on)
  if on then
    if Grab.h == nil then Grab.h = HAS_JS and U.cursor("fx_device_browser_grab_1x.cur", U.GRAB_ROWS, 9, 9) or false end
    if not Grab.h then
      gfx.setcursor(32649, "arrange_handscroll")
      return
    end
    local h = Grab.window()
    if not Grab.held and h then
      r.JS_WindowMessage_Intercept(h, "WM_SETCURSOR", false)
      Grab.held, Grab.held_hwnd = true, h
    end
    r.JS_Mouse_SetCursor(Grab.h)
    Grab.cursor_active = true
  else
    -- the window the intercept was taken on, not whatever the title resolves to
    -- now: docking replaces the handle, and the intercept would leak
    if Grab.held and Grab.valid(Grab.held_hwnd) then r.JS_WindowMessage_Release(Grab.held_hwnd, "WM_SETCURSOR") end
    Grab.held, Grab.held_hwnd = false, nil
    if Grab.cursor_active then r.JS_Mouse_SetCursor(r.JS_Mouse_LoadCursor(32512)) end
    Grab.cursor_active = false
  end
end

-- Keep the pointer at its starting position while a number is dragged. The
-- movement comes from screen coordinates, so the browser never runs out of
-- room at an edge. Release the cursor on every exit path, including focus loss.
function UI.begin_field_drag()
  if not (HAS_JS and r.APIExists("JS_Mouse_SetPosition") and r.APIExists("JS_Mouse_SetCursor")) then return end
  UI.field_x, UI.field_y = r.GetMousePosition()
  if not UI.field_x then return end
  if UI.field_cursor == nil then
    UI.field_cursor = U.cursor("fx_device_browser_blank_1x.cur", {}, 9, 9) or false
  end
  if UI.field_cursor then r.JS_Mouse_SetCursor(UI.field_cursor) end
end

function UI.field_delta()
  if not UI.field_x then return nil end
  if not M.lb then return 0 end
  local x, y = r.GetMousePosition()
  if not x then return 0 end
  -- Hold the pointer only while this window owns the keyboard focus. A plug-in
  -- editor opening mid-drag takes it, and warping the pointer under a window
  -- that no longer owns the drag strands it; when focus comes back, so does
  -- the capture, instead of the arrow staying up for the rest of the drag.
  local h = Grab.window()
  if h and r.APIExists("JS_Window_GetFocus") and r.APIExists("JS_Window_IsChild") then
    local focus = r.JS_Window_GetFocus()
    if focus and focus ~= h and not r.JS_Window_IsChild(h, focus) then
      UI.end_field_drag()
      UI.active = nil
      return 0
    end
  end
  local dy = y - UI.field_y
  if x ~= UI.field_x or dy ~= 0 then r.JS_Mouse_SetPosition(UI.field_x, UI.field_y) end
  if UI.field_cursor then r.JS_Mouse_SetCursor(UI.field_cursor) end
  return dy
end

function UI.end_field_drag()
  if UI.field_x and r.APIExists("JS_Mouse_SetCursor") then
    r.JS_Mouse_SetCursor(r.JS_Mouse_LoadCursor(32512))
  end
  UI.field_x, UI.field_y = nil, nil
end

-- status text as a tooltip
local Tip = { text = nil, t = 0, shown = false }
function Tip.update(st)
  local now = r.time_precise()
  local inside = M.x >= 0 and M.y >= 0 and M.x < gfx.w and M.y < gfx.h
  local hwnd = inside and Grab.window()
  if hwnd then
    local hovered = r.JS_Window_FromPoint(r.GetMousePosition())
    if hovered and hovered ~= hwnd
        and not (r.APIExists("JS_Window_IsChild") and r.JS_Window_IsChild(hwnd, hovered)) then
      inside = false
    end
  end
  if inside and not U.reaper_focused() then inside = false end
  if not inside or (UI.active and UI.active.id ~= "row") then st = nil end
  if st ~= Tip.text or abs(M.dx or 0) + abs(M.dy or 0) > 0 then
    if Tip.shown then r.TrackCtl_SetToolTip("", 0, 0, true) end
    Tip.shown = false
    Tip.text, Tip.t = st, now
    return
  end
  if st and not Tip.shown and now - Tip.t > 0.6 then
    local sx, sy = r.GetMousePosition()
    r.TrackCtl_SetToolTip(st, sx + 14, sy + 20, true)
    Tip.shown = true
  end
end

local function update_pan()
  -- middle / ctrl+alt drag scrolls
  if not UI.active and (M.mpress or (M.lpress and M.ctrl and M.alt)) then
    UI.active = { id = "pan", y0 = M.y, side = M.x < px(cfg.side_w) and gfx.w >= px(340),
      l0 = List.scroll * D.row + (List.shift or 0), s0 = Side.scroll }
  end
  if UI.active and UI.active.id == "pan" then
    Grab.set(true)
    local dy = M.y - UI.active.y0
    if UI.active.side then
      Side.scroll = max(0, UI.active.s0 - dy)
    else
      -- (the list: by the pixel -- draw_list keeps it inside the rows there are)
      local top = max(0, UI.active.l0 - dy)
      List.scroll = floor(top / D.row)
      List.shift, List.shift_at = top - List.scroll * D.row, List.scroll
    end
    UI.status = "Scrolling"
  end
end

local function draw_navigation(W, H, pv_h, side_w, narrow, top)
  -- sidebar
  if not narrow then
    draw_side(0, 0, side_w, H - pv_h)
    -- resize handle
    local hid = "sidew"
    local hh = inrect(M.x, M.y, side_w - px(3), 0, px(6), H - pv_h) and (not UI.active or UI.active.id == hid)
    if hh and M.lpress and not UI.active then UI.active = { id = hid } end
    if UI.active and UI.active.id == hid and M.lb then cfg.side_w = clamp(floor(M.x / S), 110, 600) end
    if UI.active and UI.active.id == hid and M.lrel then save_cfg("side_w") end
    rect(side_w - 1, 0, 1, H - pv_h, C.border)
  end
  local lx = side_w + px(6)
  local lw = W - lx - px(6)
  -- narrow: the sidebar as a menu
  if narrow then
    local bw = px(110)
    local clicked, hovered = button("sidemenu", lx, top, bw, D.search, Side.sel and Side.sel.label or "Browse", false)
    if clicked or (hovered and M.rpress and not UI.active) then
      local items = {}
      for _, sec in ipairs(Side.sections) do
        items[#items + 1] = { sec.title, nil, disabled = true }
        for _, entry in ipairs(sec.entries) do items[#items + 1] = { "   " .. entry.label, function() select_side(entry) end, checked = Side.sel == entry } end
      end
      UI.menu_req = { kind = "items", items = items }
    end
    lx, lw = lx + bw + px(4), lw - bw - px(4)
  end
  return lx, lw
end

local function show_pending_menu()
  -- A popup opened on the right-button press/release can consume that same
  -- release and immediately dismiss itself. Wait one frame after release.
  if UI.menu_req then
    UI.pending_menu = UI.menu_req
    UI.pending_menu.x, UI.pending_menu.y = M.x, M.y
  end
  local menu = UI.pending_menu
  if not menu then return end
  if Tip.shown then
    r.TrackCtl_SetToolTip("", 0, 0, true)
    Tip.shown = false
  end
  Tip.text = nil
  if M.lb or M.rb or M.mb then
    menu.release_waited = false
    return
  end
  if not menu.release_waited then
    menu.release_waited = true
    return
  end
  UI.pending_menu = nil
  UI.active = nil
  UI.menu_anchor = menu
  if menu.kind == "main" then
    Menu.main()
  elseif menu.kind == "items" then
    popup(menu.items)
  elseif menu.kind == "row" then
    Menu.row(menu.row)
  elseif menu.kind == "tuner" then
    popup(Menu.tuner_items())
  elseif menu.kind == "wave" then
    Menu.wave(menu.item, menu.len, menu.t)
  elseif menu.kind == "newcollection" then
    Side.new_collection()
  elseif menu.kind == "collection" then
    popup({ { "Rename…", function() Side.rename_collection(menu.e) end } })
  elseif menu.kind == "place" then
      local side = menu.e
      local items = { { "Rename…", function()
        local ok, name = Modal.inputs("Rename place", 1, "Name:,extrawidth=180", side.label)
        if not ok then return end
        name = name:match("^%s*(.-)%s*$")
        if name == "" then
          r.MB("Enter a name for this place.", TITLE, 0)
          return
        end
        Places.rename(side.rename_id, name, side.original_label)
        Side.build()
      end } }
      if side.label ~= side.original_label then
        items[#items + 1] = { "Reset name", function()
          Places.rename(side.rename_id, side.original_label, side.original_label)
          Side.build()
        end }
      end
      if side.user then
        items[#items + 1] = "-"
        items[#items + 1] = { "Remove from Places", function()
          Places.remove(side.root)
          Index.start()
          Side.build()
          Search.start()
        end }
      end
      popup(items)
  end
  UI.menu_anchor = nil
end

local function draw()
  UI.status, UI.menu_req = nil, nil
  -- the last forwarded key, 2 s
  if Keys.last and r.time_precise() - Keys.last.t < 2 then UI.status = "Key: " .. Keys.last.text end
  update_pan()
  local W, H = gfx.w, gfx.h
  local rows_ = List.shown()
  -- (the last previewed sample stays shown)
  local pv_item = List.pv_item or (rows_[List.sel] and rows_[List.sel].kind == "file" and rows_[List.sel].item) or nil
  local pv_h = 0
  local ctrls, ctl_h
  if HAS_SWS then
    ctrls, ctl_h = Pv.layout(Pv.controls(pv_item, pv_item and Info.get(pv_item) or {}), 0, 0, W - 2 * D.pad)
    pv_h = min(px(21) + px(50) + px(5) + ctl_h + px(58) + D.pad, floor(H * 0.75))
  end
  local narrow = W < px(340)
  local side_w = narrow and 0 or clamp(px(cfg.side_w), px(110), floor(W * 0.5))
  local top = px(4)
  local lx, lw = draw_navigation(W, H, pv_h, side_w, narrow, top)
  draw_search(lx, top, lw - px(54), D.search)
  -- the filters' triangle: lit while any tag is picked
  local fb = button("fltopen", lx + lw - px(50), top, px(20), D.search, "", Flt.count() > 0)
  if fb then
    cfg.filters_open = not cfg.filters_open
    save_cfg("filters_open")
  end
  do
    col(Flt.count() > 0 and C.accent_text or C.text)
    local tx, ty = lx + lw - px(40), top + floor(D.search / 2)
    if cfg.filters_open then
      gfx.triangle(tx - px(4), ty - px(2), tx + px(4), ty - px(2), tx, ty + px(2))
    else gfx.triangle(tx - px(2), ty - px(4), tx - px(2), ty + px(4), tx + px(2), ty) end
  end
  if inrect(M.x, M.y, lx + lw - px(50), top, px(20), D.search) then
    UI.status = (cfg.filters_open and "Hide" or "Show") .. " the filters (type, format, key, tempo, length)"
  end
  -- menu button
  local mb, menu_hover = button("menu", lx + lw - px(26), top, px(26), D.search, "", false)
  U.menu_icon(lx + lw - px(26), top, px(26), D.search, C.text, px)        -- (drawn: the font has no "≡")
  if mb or (menu_hover and M.rpress and not UI.active) then UI.menu_req = { kind = "main" } end
  -- the filters, then the list
  local list_x, list_w = narrow and px(6) or lx - px(6), narrow and W - px(12) or lw + px(12)
  local list_y = top + D.search + px(4)
  Flt.measure()
  local flt_h = Flt.layout(list_x, list_y, list_w, false)
  if flt_h > 0 then Flt.layout(list_x, list_y, list_w, true) end
  local list_h = H - pv_h - top - D.search - px(8) - flt_h
  draw_list(list_x, list_y + flt_h, list_w, list_h)
  -- preview panel
  if pv_h > 0 then
    draw_preview(0, H - pv_h, W, pv_h, pv_item, ctrls, ctl_h)
  else
    text("Install SWS for sample previews", 0, H - px(20), W, px(20), C.faint, 5, 2)
  end
  Load.step()
  -- status line; a drop result wins 2.5 s
  if UI.flash and r.time_precise() - UI.flash.t < 2.5 then UI.status = UI.flash.text end
  if UI.status then
    gfx.setfont(2)
    local tw = min(W - px(12), gfx.measurestr(UI.status) + px(12))
    local sy = H - pv_h - px(20)
    rrect(px(6), sy, tw, px(17), px(3), C.header)
    text(UI.status, px(12), sy, tw - px(12), px(17), C.text, 4, 2)
  end
  show_pending_menu()
  if (M.lrel or not M.lb) and not (UI.active and ((UI.active.id == "pan" and M.mb) or (UI.active.id == "rzsel" and M.rb))) then
    if UI.active and UI.active.id == "pan" then
      Grab.set(false)
      gfx.setcursor(32512)
    end
    if UI.active and UI.active.field then UI.end_field_drag() end
    UI.active = nil
  end
end

local _, _, section, cmd = r.get_action_context()
r.SetToggleCommandState(section, cmd, 1)
r.RefreshToolbar2(section, cmd)

local function save_window()
  local dock, wx, wy, ww, wh = gfx.dock(-1, 0, 0, 0, 0)
  r.SetExtState(EXT, "dock", tostring(dock), true)
  if dock & 1 == 0 then r.SetExtState(EXT, "wnd", string.format("%d %d %d %d", wx, wy, ww, wh), true) end
end

local last_slow = 0
local drawn_sig, drawn_at = nil, 0
local instance = tostring(r.time_precise()) .. ":" .. tostring(math.random(1, 1e9))
r.SetExtState(EXT, "instance", instance, false)

-- a mouse press that started outside the browser window, seen on this tick (js_ReaScriptAPI)
local Leave = { down = false }
function Leave.check()
  if not r.APIExists("JS_Mouse_GetState") then return false end
  local down = (r.JS_Mouse_GetState(1 | 2 | 64) or 0) ~= 0
  local was = Leave.down
  Leave.down = down
  if not down or was then return false end
  local sx, sy = r.GetMousePosition()
  local x0, y0 = gfx.clienttoscreen(0, 0)
  local x1, y1 = gfx.clienttoscreen(gfx.w, gfx.h)
  return not (sx >= math.min(x0, x1) and sx < math.max(x0, x1) and sy >= math.min(y0, y1) and sy < math.max(y0, y1))
end

local function loop()
  if r.GetExtState(EXT, "instance") ~= instance then
    UI.end_field_drag()
    gfx.quit()
    return
  end  -- a new browser took over
  local char = gfx.getchar()
  if char < 0 then
    UI.end_field_drag()
    return
  end
  -- (no input, nothing under way, and the last full tick was a moment ago: REAPER's thread is left alone)
  if U.quiet_tick(char, UI.awake) then
    r.defer(Load.run_safe)
    return
  end
  local scale = (gfx.ext_retina > 0 and gfx.ext_retina or 1) * cfg.scale / 100
  if scale ~= S then
    S = scale
    U.fit_reset()
    update_metrics()
  end
  local now = r.time_precise()
  -- focus lost: leave search, stop preview
  local wf = gfx.getchar(65536)
  if wf & 1 == 1 then
    local has = wf & 2 ~= 0
    if UI.had_focus and not has then
      if UI.active and UI.active.field then
        UI.end_field_drag()
        UI.active = nil
      end
      if UI.active and UI.active.id == "pan" then UI.active = nil end
      if Grab.held or Grab.cursor_active then Grab.set(false) end
      List.focus, List.all = false, false
      if cfg.stop_on_leave and not (UI.active and UI.active.row) then Pv.stop() end
    end
    UI.had_focus = has
  end
  -- A click elsewhere (the arrange view, another window) stops the preview. Docked, the browser does not
  -- always hear that it lost the focus (REAPER's own window keeps it), so the mouse is asked: a press that
  -- starts outside the browser. (A sample dragged out was pressed inside: it goes on.)
  local outside_press = Leave.check()
  if outside_press and cfg.stop_on_leave and Pv.playing and not (UI.active and UI.active.row) then
    Pv.stop()
  end
  if now - last_slow > 1 then
    last_slow = now
    load_theme()
    save_window()
    Played.flush()
    r.SetExtState(EXT, "alive", tostring(now), false)
  end
  local fq = r.GetExtState(EXT, "focus")
  if fq ~= "" then
    r.DeleteExtState(EXT, "focus", false)
    bring_forward()
    -- "search" (the Ctrl+F launcher): all results, the old text selected so typing replaces it;
    -- anything else (Add FX from the rack): the plug-ins
    Side.sel = Side.by_id[fq == "search" and "all" or "plugins"] or Side.sel
    r.SetExtState(EXT, "side_sel", Side.sel.id, true)
    List.focus, List.all = true, fq == "search" and List.query ~= ""
    UI.had_focus = false
    List.sel, List.scroll = 1, 0
    Search.start()
  end
  -- "Show in MXS Browser" from the rack's sampler: that file, in its folder (the rack starts the browser
  -- when it isn't running)
  local rv = r.GetExtState(EXT, "reveal")
  if rv ~= "" then
    r.DeleteExtState(EXT, "reveal", false)
    bring_forward()
    reveal_in_browser(rv)
  end
  update_mouse()
  if char > 0 then handle_key(char) end
  Job.step()
  Index.step()
  Pv.update()
  -- nothing new (input, a job, the preview, a timed message, the caret's blink): the last frame stays
  local busy = char > 0 or fq ~= "" or rv ~= "" or M.lb or M.rb or M.mb or M.lrel or M.rrel or M.wheel ~= 0 or UI.active
    or UI.pending_menu or Load.pending or next(Load.place_wait) or next(Job.order) or Pv.p or Load.gh_bmp
    or Load.tip_key or (UI.flash and now - UI.flash.t < 2.6) or (Keys.last and now - Keys.last.t < 2.1)
  -- (the mouse only while it is over the browser: moving it in the arrange view is nothing new to draw here)
  local over = M.x >= 0 and M.y >= 0 and M.x < gfx.w and M.y < gfx.h
  local sig = table.concat({ gfx.w, gfx.h, over and M.x or -1, over and M.y or -1, gfx.mouse_cap, S, tostring(UI.had_focus), tostring(List.focus),
    List.focus and floor(now * 2) % 2 or 0, r.GetProjectStateChangeCount(0) }, "|")
  UI.awake = busy and true or false
  if busy or sig ~= drawn_sig or now - drawn_at > 0.25 then
    drawn_sig, drawn_at = sig, now
    draw()
    Modal.capture()
    U.frame_done("browser")
  end
  -- (a drag that ended some other way: focus lost, ...)
  if (Load.gh_bmp or Load.tip_key) and not (UI.active and UI.active.drag) then Load.drag_done() end
  Tip.update(UI.status)
  gfx.update()
  r.defer(Load.run_safe)
end

-- errors: shown and logged
function Load.run_safe()
  local ok, err = xpcall(loop, debug.traceback)
  if ok then return end
  U.release()
  UI.end_field_drag()
  Grab.set(false)
  Load.free()
  Pv.stop()
  local msg = TITLE .. " stopped because of an error:\n\n" .. tostring(err)
  r.ShowConsoleMsg(msg .. "\n")
  local file = io.open(r.GetResourcePath() .. "/Data/FX Device Browser error.log", "a")
  if file then
    file:write(os.date("%Y-%m-%d %H:%M:%S "), msg, "\n\n")
    file:close()
  end
  r.MB(msg:sub(1, 1500) .. "\n\n(Also written to Data/FX Device Browser error.log)", TITLE, 0)
end

r.atexit(function()
  UI.end_field_drag()
  Grab.set(false)
  Pv.stop()
  if Tip.shown then r.TrackCtl_SetToolTip("", 0, 0, true) end
  Load.free()
  Played.flush()
  if r.GetExtState(EXT, "instance") == instance then
    -- (a newer browser owns them otherwise)
    r.DeleteExtState(EXT, "alive", false)
    save_window()
    r.SetToggleCommandState(section, cmd, 0)
    r.RefreshToolbar2(section, cmd)
  end
  gfx.quit()
end)

-- (run again, "always new instance": the new browser takes over, the old one closes)

local function init()
  local dock = tonumber(r.GetExtState(EXT, "dock"))
  if not dock then
    dock = 0
    for i = 0, 15 do
      local p = r.DockGetPosition(i)
      if p == 1 then
        dock = 1 | (i << 8)
        break
      end
    end
  end
  local wx, wy, ww, wh = r.GetExtState(EXT, "wnd"):match("(-?%d+) (-?%d+) (%d+) (%d+)")
  gfx.ext_retina = 1
  gfx.init(TITLE, tonumber(ww) or 520, tonumber(wh) or 720, dock, tonumber(wx) or 100, tonumber(wy) or 100)
  S = (gfx.ext_retina > 0 and gfx.ext_retina or 1) * cfg.scale / 100
  update_metrics()
  load_theme()
  DeviceAPI.install(r)
  for _, err in ipairs(DeviceAPI.errors) do r.ShowConsoleMsg("MXS Browser device: " .. err .. "\n") end
  Data.load_plugins()
  Data.load_scripts()
  Data.load_folders()
  Data.load_dbs()
  Data.load_sample_favorites()
  Data.load_hidden()
  Side.build()
  Index.start()
  -- opened: searching all results
  Side.sel = Side.by_id["all"] or Side.sel
  List.build_tree()
  List.focus = true
  if HAS_JS then
    local h = r.JS_Window_Find(TITLE, true)
    if h then r.JS_Window_SetFocus(h) end
  end
end

if FXDB_EXPOSE then -- test harness hook
  FXDB_EXPOSE({ Menu = Menu, Info = Info, Tr = Tr, cfg = cfg, M = M, update_mouse = update_mouse, Data = Data, Side = Side,
    List = List, Search = Search, Load = Load, Pv = Pv, Tn = Tn, Tuner = Tuner, UI = UI, Keys = Keys,
    show_pending_menu = show_pending_menu, handle_key = handle_key, Played = Played, Rz = Rz, Job = Job,
    Places = Places, Wave = Wave, Flt = Flt, reveal_in_browser = reveal_in_browser, Leave = Leave,
    handle_list_row = handle_list_row, update_list_drag = update_list_drag, Index = Index, Wv = Wv })
end

init()
Load.run_safe()
