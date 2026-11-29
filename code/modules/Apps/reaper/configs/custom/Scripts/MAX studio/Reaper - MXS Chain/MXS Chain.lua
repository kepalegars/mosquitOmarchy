-- @description MXS Chain (device view with racks)
-- @version 1.4.18
-- @author Max
-- @license MIT
-- @about
--   Shows every FX on the selected track as a horizontal row of devices.
--   Parameters are drawn as knobs inside each device and all colors follow the
--   current REAPER theme.
--
--   Racks are REAPER 7 FX containers:
--     rack     = container holding a macro JSFX and one container per chain
--     chain    = container, run "parallel with previous" so all chains get the
--                same input and are summed at unity.
--     chain    = ends with a small mixer JSFX (volume, pan, activator, solo,
--                chain-select zone)
--     macros   = JSFX sliders, linked to the mapped parameters with native
--                REAPER parameter links (they keep working without this script)
--
--   Mouse:
--     drag knob            adjust (shift/ctrl = fine), cursor is hidden while dragging
--     click power button   bypass
--     UI button            open/close the plug-in window (placed above the device)
--     drag device title    move (also into / out of rack chains)
--     double-click title   collapse / expand
--     ctrl+click title     multi-select
--     right-click          context menus
--     wheel                scroll the rack (or a device's parameter rows)
--   Keys: ctrl+G group into rack, ctrl+shift+G ungroup, delete, space, ctrl+z / ctrl+shift+z

local r = reaper
-- the look shared with the Browser, the Piano Roll and the Audio Editor (MXS UI.lua, beside this script)
local U = dofile(debug.getinfo(1, "S").source:match("^@?(.*[/\\])") .. "MXS UI.lua")
-- (an older MXS package copied over this one brings an older MXS UI.lua: said plainly, not as a nil call later)
if (U.API or 1) < 5 then
  error("MXS Chain needs a newer MXS UI.lua than the one beside it: an older MXS package was installed over it. "
    .. "Install the newest MXS package again.", 0)
end
Modal = U.Modal

local TITLE = "MXS Chain"
local EXT = "FXDeviceRack"

-- User devices live beside this script. Each file owns its JSFX and metadata;
-- the rack supplies one common UI and native parameter-link mapping layer.
SCRIPT_DIR = debug.getinfo(1, "S").source:match("^@(.+)[/\\][^/\\]+$") or ""
DeviceAPI = U.device_api(SCRIPT_DIR)

local HAS_JS = r.APIExists("JS_Window_Move") and r.APIExists("JS_Window_Find")
local HAS_WARP = r.APIExists("JS_Mouse_SetPosition")
local HAS_NAMED = r.APIExists("TrackFX_GetNamedConfigParm")
local HAS_IDENT = r.APIExists("TrackFX_GetParamFromIdent")
local HAS_TRACK2 = r.APIExists("GetSelectedTrack2")
local HAS_RACKS = HAS_NAMED and (tonumber(r.GetAppVersion():match("^(%d+)")) or 0) >= 7

local floor, ceil, max, min, abs, sin, cos, sqrt, atan, pi =
  math.floor, math.ceil, math.max, math.min, math.abs, math.sin, math.cos, math.sqrt, math.atan, math.pi

local function clamp(v, lo, hi) return v < lo and lo or (v > hi and hi or v) end

local OS = r.GetOS()
local IS_MAC = OS:match("OSX") or OS:match("mac")
-- (U.font: the font setting, else on Linux a UI font rather than DejaVu Sans, wide and blotchy when small)
local FONT = U.font()

local State = {}   -- the variables the parts of this script reassign and share

---------------------------------------------------------------------------
-- Settings / persistence
---------------------------------------------------------------------------

local function ext_bool(key, default)
  local v = r.GetExtState(EXT, key)
  if v == "" then return default end
  return v == "1"
end

-- one-time settings (Data/FX Device Rack settings.once: "key=value" lines): stored, then the file is removed
do
  local path = r.GetResourcePath() .. "/Data/FX Device Rack settings.once"
  local file = io.open(path, "r")
  if file then
    for line in file:lines() do
      local k, v = line:match("^%s*([%w_]+)%s*=%s*(.-)%s*$")
      if k then r.SetExtState(EXT, k, v, true) end
    end
    file:close()
    os.remove(path)
  end
end

local cfg = {
  max_cols = tonumber(r.GetExtState(EXT, "max_cols")) or 8,
  short_plugins = ext_bool("short_plugins", false),         -- a plug-in shown as knobs only: half its columns
  drum_hide_new = ext_bool("drum_hide_new", false),         -- new pad tracks hidden in the TCP (the mixer shows them), the MIDI bus in both
  drum_track_bus = ext_bool("drum_track_bus", false),       -- the drum rack's own track takes the keyboard
  add_custom_on = ext_bool("add_custom_on", false),
  add_browser = ext_bool("add_browser", false),            -- "+ Add FX" opens the MXS Browser
  shift_bypass = ext_bool("shift_bypass", false),          -- shift+click switches a device off (else: extends the selection)
  add_custom = r.GetExtState(EXT, "add_custom"),
  single_window = ext_bool("single_window", false),
  hide_midi = ext_bool("hide_midi", true),
  hide_cursor = ext_bool("hide_cursor", true),
  sc_expand = ext_bool("sc_expand", false),                -- a plug-in with a sidechain input: inserted with its SC panel open
  chain_rack = ext_bool("chain_rack", false),              -- an .RfxChain added comes in as a rack (Op.rack_chain)
  -- after adding a plug-in: "all" = open its window, "nojs" = except JSFX, "none" = never
  float_mode = r.GetExtState(EXT, "float_mode"),
  scale = tonumber(r.GetExtState(EXT, "scale")) or 100,   -- UI scale in percent
  text_mode = r.GetExtState(EXT, "text_mode"),             -- "black" | "white" | "gray"
  low_contrast = r.GetExtState(EXT, "low_contrast"),       -- text that reads poorly: "keep" | "bright" | "invert"
  yabridge_fix = ext_bool("yabridge_fix", false),
  knob_ring = r.GetExtState(EXT, "knob_ring"),             -- "theme" | "dark" | "bright"
  skin = r.GetExtState(EXT, "skin"),                       -- one of MXS Chain skins.lua's Skin.LIST
  multirow = ext_bool("multirow", true),                   -- wrap devices into rows when there is room
  drum_view = ext_bool("drum_view", true),                 -- show RS5k manager drum racks as a Drum Rack
  drum_unify = ext_bool("drum_unify", true),               -- Drum Rack: pad devices and the drum track's own devices together
  max_dev_w = tonumber(r.GetExtState(EXT, "max_dev_w")) or 0,  -- maximum device width in px (0 = no limit)
  sends_bar = ext_bool("sends_bar", true),                 -- quick send sliders in the top bar
  max_height = tonumber(r.GetExtState(EXT, "max_height")) or 240,
  dock_fit = ext_bool("dock_fit", true),      -- resize the docker to the rack while its tab is shown
  dock_other = tonumber(r.GetExtState(EXT, "dock_other")),
  gain_meters = ext_bool("gain_meters", true),            -- a level meter between devices
  gain_meters_rack = ext_bool("gain_meters_rack", false), -- ... also between the devices inside racks
}
if cfg.float_mode == "" then cfg.float_mode = r.GetExtState(EXT, "float_new") == "0" and "none" or "all" end
if cfg.text_mode == "" then cfg.text_mode = "black" end
if cfg.low_contrast == "" then cfg.low_contrast = "bright" end
if cfg.knob_ring == "" then cfg.knob_ring = "dark" end
-- Custom action IDs belong to each user's action list; configure one in the menu if needed.

local function save_cfg(key)
  local v = cfg[key]
  if type(v) == "boolean" then v = v and "1" or "0" end
  r.SetExtState(EXT, key, tostring(v), true)
end

-- per-FX preferences keyed by FX GUID (from before they were kept per track: read as a fallback)
local prefs = { sc_open = {}, vis_off = {}, rs5k_all = {}, folded = {} }
local PREF_MAPS = { "sc_open", "vis_off", "rs5k_all" }

-- Folded devices are kept per track in the project (P_EXT): FX loaded from one FX chain or
-- template share the file's GUIDs, so a GUID alone would fold every copy at once.
prefs.FOLD_KEY = "P_EXT:FXDR_FOLDED"
function prefs.fold_set_of(tr)
  local psc = r.GetProjectStateChangeCount(0)
  local cached = prefs.folded[tr]
  if cached and cached.psc == psc then return cached.set end
  local set = {}
  local _, s = r.GetSetMediaTrackInfo_String(tr, prefs.FOLD_KEY, "", false)
  for g in (s or ""):gmatch("{[^}]+}") do set[g] = true end
  prefs.folded[tr] = { psc = psc, set = set }
  return set
end
function prefs.fold_get(tr, guid) return tr ~= nil and prefs.fold_set_of(tr)[guid] == true end
function prefs.fold_set(tr, guid, on)
  if not tr then return end
  local set = prefs.fold_set_of(tr)
  set[guid] = on or nil
  local out = {}
  for g in pairs(set) do out[#out + 1] = g end
  table.sort(out)
  r.GetSetMediaTrackInfo_String(tr, prefs.FOLD_KEY, table.concat(out, ";"), true)
  prefs.folded[tr] = { psc = r.GetProjectStateChangeCount(0), set = set }
end

-- The sidechain panel, the display and the all-parameters view are kept per track in the project
-- as well, for the same reason; a device its track doesn't mention yet keeps what was saved for its
-- GUID before (the maps above).
prefs.FLAG_KEYS = { sc_open = "P_EXT:FXDR_SC_OPEN", vis_off = "P_EXT:FXDR_VIS_OFF", rs5k_all = "P_EXT:FXDR_VIEW_ALL" }
prefs.flags = {}
function prefs.flags_of(tr, map)
  -- (the loop reads the change count once a frame; a device asks for its flags several times a frame)
  local psc = prefs.frame_psc or r.GetProjectStateChangeCount(0)
  local cached = prefs.flags[tr]
  if not cached or cached.psc ~= psc then
    cached = { psc = psc }
    prefs.flags[tr] = cached
  end
  if not cached[map] then
    local set = {}
    local _, s = r.GetSetMediaTrackInfo_String(tr, prefs.FLAG_KEYS[map], "", false)
    for g, v in (s or ""):gmatch("({[^}]+})=(%d)") do set[g] = v == "1" end
    cached[map] = set
  end
  return cached[map]
end
function prefs.get(map, d)
  local v = d.tr and prefs.flags_of(d.tr, map)[d.guid]
  if v == nil then v = prefs[map][d.guid] end
  return v == true
end
function prefs.put(map, d, on)
  on = on and true or false
  if not d.tr then
    prefs[map][d.guid] = on or nil
    return
  end
  local set = prefs.flags_of(d.tr, map)
  set[d.guid] = on
  local out = {}
  for g, v in pairs(set) do out[#out + 1] = g .. "=" .. (v and "1" or "0") end
  table.sort(out)
  r.GetSetMediaTrackInfo_String(d.tr, prefs.FLAG_KEYS[map], table.concat(out, ";"), true)
  prefs.flags[d.tr].psc = r.GetProjectStateChangeCount(0)
end

local function load_map(key, t)
  for guid, v in r.GetExtState(EXT, key):gmatch("({[^}]+})=(%d)") do t[guid] = v == "1" end
end

-- (sorted: the same map gives the same text, so a save is skipped when nothing changed - prefs.saved)
local function save_map(key, flags)
  local out = {}
  for guid, v in pairs(flags) do out[#out + 1] = guid .. "=" .. (v and "1" or "0") end
  table.sort(out)
  local str = table.concat(out, ";")
  prefs.saved[key] = str
  r.SetExtState(EXT, key, str, true)
end

for _, k in ipairs(PREF_MAPS) do load_map(k, prefs[k]) end
prefs.saved = {}

---------------------------------------------------------------------------
-- The parts of the script, in the order they run. Each takes what it needs from ctx and adds what
-- it defines for the parts after it.
---------------------------------------------------------------------------

local ctx = {
  r = r, U = U, TITLE = TITLE, EXT = EXT, HAS_JS = HAS_JS, HAS_WARP = HAS_WARP,
  HAS_NAMED = HAS_NAMED, HAS_IDENT = HAS_IDENT, HAS_TRACK2 = HAS_TRACK2, HAS_RACKS = HAS_RACKS,
  floor = floor, ceil = ceil, max = max, min = min, abs = abs, sin = sin, cos = cos, sqrt = sqrt,
  atan = atan, pi = pi, clamp = clamp, IS_MAC = IS_MAC, FONT = FONT, State = State, cfg = cfg,
  save_cfg = save_cfg, prefs = prefs, PREF_MAPS = PREF_MAPS, save_map = save_map,
}

for _, part in ipairs({
  "jsfx", "look", "tree", "operations", "actions", "menus", "sampler", "sends",
  "widgets", "device_view", "rack_view", "drum", "compressor", "eq", "run",
}) do
  assert(loadfile(SCRIPT_DIR .. "/MXS Chain parts/" .. part .. ".lua"))(ctx)
end
