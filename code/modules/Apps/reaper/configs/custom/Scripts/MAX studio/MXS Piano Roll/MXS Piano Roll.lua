-- @description MXS Piano Roll (REAPER MIDI editor)
-- @version 0.1.14
-- @author Max
-- @license MIT
-- @about
--   A dockable piano roll for the selected MIDI item (or the take open in REAPER's MIDI editor),
--   in the look of the MXS Chain / Browser:
--
--   * Notes: draw / select / move / resize / duplicate, velocity colors, fold, scale highlight,
--     adaptive grid, snap, quantize, legato, keyboard shortcuts.
--   * Chord lane: names of the chords in the clip.
--   * Chord panel: diatonic chords of a key / scale, inversions, voicings, insert + advance.
--   * Step sequencer view: a drum-style step grid on the same take.
--   * CC lanes below the notes (velocity, any CC, pitch bend, channel pressure) - as many as
--     you like - and one lane drawn ON the piano roll if you want it there.
--   * MPE: every note on its own channel, per-note pitch / slide / pressure drawn on the notes
--     and edited in expression lanes.
--
--   Credits: the chord detection and chord name table are ported from "Lil Chordbox", and the
--   adaptive grid follows "Adaptive grid", both by Ilias-Timon Poulakis (FeedTheCat), MIT
--   licensed: their notice is in MXS licenses/FeedTheCat - MIT.txt.
--
--   Needs: js_ReaScriptAPI (optional: grab cursor, key handling), SWS (optional).

local r = reaper
-- the look shared with the Rack, the Browser and the Audio Editor (MXS UI.lua, beside this script)
local U = dofile(debug.getinfo(1, "S").source:match("^@?(.*[/\\])") .. "MXS UI.lua")
-- (an older MXS package copied over this one brings an older MXS UI.lua: said plainly, not as a nil call later)
if (U.API or 1) < 4 then
  error("MXS Piano Roll needs a newer MXS UI.lua than the one beside it: an older MXS package was installed over it. "
    .. "Install the newest MXS package again.", 0)
end
local Modal = U.Modal

local TITLE = "MXS Piano Roll"
local EXT = "FXPianoRoll"

local floor, ceil, max, min, abs = math.floor, math.ceil, math.max, math.min, math.abs
local function clamp(v, lo, hi) return v < lo and lo or (v > hi and hi or v) end

local OS = r.GetOS()
local IS_WIN = OS:match("Win") ~= nil
local FONT = U.font()
local SEP = IS_WIN and "\\" or "/"
local HAS_JS = r.APIExists("JS_Window_FromPoint")
local RES = r.GetResourcePath()

---------------------------------------------------------------------------
-- Settings
---------------------------------------------------------------------------

local function ext_get(k, default)
  local v = r.GetExtState(EXT, k)
  if v == "" then return default end
  if type(default) == "boolean" then return v == "1" end
  if type(default) == "number" then return tonumber(v) or default end
  return v
end

local cfg = {
  scale = ext_get("scale", 100),                 -- UI scale %
  grid = ext_get("grid", 0.25),                  -- grid in quarter notes (0 = adaptive)
  multi_edit = ext_get("multi_edit", false),      -- the other shown items' notes are edited too (track list: "Edit all")
  short_on_top = ext_get("short_on_top", true),   -- shorter notes drawn over longer ones (none hides behind another)
  ts_on_roll = ext_get("ts_on_roll", true),       -- the time selection shaded over the notes / lanes (else: on the ruler only)
  lively_ts = ext_get("lively_ts", true),         -- "lively" time selection: to the nearest grid line, always holds the selected notes
  grid_adapt = ext_get("grid_adapt", 2),          -- adaptive width: 1 narrowest.. 5 widest, -1 custom
  grid_custom = ext_get("grid_custom", 24),       -- adaptive, custom: the smallest spacing in pixels
  triplet = ext_get("triplet", false),
  snap = ext_get("snap", true),
  lively_env = ext_get("lively_env", false),     -- click a CC line to add a point; Alt+drag edits the line
  draw = ext_get("draw", false),                 -- pencil mode (B)
  fold = ext_get("fold", false),                 -- only rows with notes
  root = ext_get("root", 0),                     -- key: 0 = C
  scale_name = ext_get("scale_name", "Major"),
  scale_on = ext_get("scale_on", false),         -- highlight the scale
  chords = ext_get("chords", true),              -- chord lane on top
  panel = ext_get("panel", false),               -- chord panel
  transforms = ext_get("transforms", false),     -- collapsible MIDI tools on the left
  arp_open = ext_get("arp_open", false),
  warp_open = ext_get("warp_open", false),
  arp_style = ext_get("arp_style", "up"),
  arp_steps = ext_get("arp_steps", 1),
  arp_distance = ext_get("arp_distance", 0),
  arp_rate = ext_get("arp_rate", 0.125),
  arp_gate = ext_get("arp_gate", 100),
  warp_curve = ext_get("warp_curve", "ease_in"),
  warp_amount = ext_get("warp_amount", 100),
  warp_ends = ext_get("warp_ends", true),
  quick_vel = ext_get("quick_vel", 100),
  quick_rand = ext_get("quick_rand", 100),
  quick_ramp_a = ext_get("quick_ramp_a", 101),
  quick_ramp_b = ext_get("quick_ramp_b", 101),
  quick_dev = ext_get("quick_dev", 0),
  steps = ext_get("steps", false),               -- step sequencer view
  mpe = ext_get("mpe", false),
  mpe_pb = ext_get("mpe_pb", 48),                -- MPE pitch bend range (semitones)
  pb_range = ext_get("pb_range", 2),             -- normal pitch bend range for display
  pb_snap = ext_get("pb_snap", true),            -- pitch lanes lock to semitones (alt: free)
  lanes = ext_get("lanes", "vel"),               -- CC lanes below the notes, "," separated
  lane_h = ext_get("lane_h", 70),
  lane_sizes = ext_get("lane_sizes", ""),         -- heights of single lanes (drag their top edge): "key=h;..."
  overlay = ext_get("overlay", ""),              -- lane drawn on the piano roll
  overlay_edit = ext_get("overlay_edit", false),
  follow = ext_get("follow", true),              -- follow the playhead
  vel_shape = ext_get("vel_shape", "line"),       -- velocity lane, ctrl+drag: the shape drawn
  vel_period = ext_get("vel_period", 1),          -- ... repeating shapes: one cycle per this many beats
  hz_vcurve = ext_get("hz_vcurve", 0),            -- humanize: velocity curve (+ soft notes louder, - softer)
  overlap = ext_get("overlap", "moved"),          -- notes of one pitch never overlap: which gives way
                                                  -- (earlier / later / moved / stationary / delstat)
  stop_marker = ext_get("stop_marker", true),    -- the stop position stays shown; ctrl+space continues there
  cursor_invert = ext_get("cursor_invert", true), -- playhead / edit cursor: inverted over notes (always visible)
  hide_cursor_on_notes = ext_get("hide_cursor_on_notes", false), -- selecting notes hides the edit cursor on the roll
  ph_color = ext_get("ph_color", "theme"),        -- playhead color: theme / clip / custom
  ph_custom = ext_get("ph_custom", 0xFF8C1A),     -- ... the custom one (r << 16 | g << 8 | b)
  audition = ext_get("audition", true),          -- play notes when clicked / drawn
  chan = ext_get("chan", 0),                     -- channel for new notes / CCs (0-based)
  key_w = ext_get("key_w", 56),
  row_h = ext_get("row_h", 12),
  chord_type = ext_get("chord_type", 1),         -- chord panel: 1 triad, 2 7th, 3 9th, 4 sus2, 5 sus4, 6 power
  chord_inv = ext_get("chord_inv", 0),
  chord_oct = ext_get("chord_oct", 4),
  chord_len = ext_get("chord_len", 1),           -- beats
  chord_advance = ext_get("chord_advance", true),
  color_mode = ext_get("color_mode", "velocity"),  -- note colors: velocity | pitch | degree | track
  note_style = ext_get("note_style", "default"),    -- default | square | outline | line | contrast
  show_note_names = ext_get("show_note_names", true), -- show pitch labels inside notes
  filter_ch = ext_get("filter_ch", -1),          -- event filter: channel (-1 = all)
  filter_vlo = ext_get("filter_vlo", 1),         -- event filter: velocity range
  filter_vhi = ext_get("filter_vhi", 127),
  multi = ext_get("multi", true),                -- show the other selected MIDI items (multi-track editing)
  fold_scale = ext_get("fold_scale", false),      -- Fold shows the scale's rows too (the "Fold to Scale" feature)
  alt_note = ext_get("alt_note", "delete"),       -- alt on a note: "delete" (alt+shift = velocity) or "velocity"
  play_select = ext_get("play_select", true),     -- selecting notes plays them (with preview on)
  dbl_reset = ext_get("dbl_reset", true),        -- double-click a CC point / velocity stem: reset it (else: delete the point)
  curve_mode = ext_get("curve_mode", "live"),     -- alt+drag a line: "live" (bends toward the drag) | "reaper" (drag = tension)
  q_grid = ext_get("q_grid", "grid"),             -- quantize to: "grid", or a length in beats ("0.5", "0.5+t", ...)
  q_start = ext_get("q_start", true),             -- quantize the note starts
  q_end = ext_get("q_end", false),                -- quantize the note ends
  q_amount = ext_get("q_amount", 100),            -- %
  h_time = ext_get("h_time", 0),                  -- humanize: timing, % of the quantize grid
  h_vel = ext_get("h_vel", 0),                    -- humanize: velocity +/-
  hz_time = ext_get("hz_time", 10),               -- humanize dialog (H): timing, % of the grid
  hz_vel = ext_get("hz_vel", 10),                 -- humanize dialog: velocity, %
  hz_bias = ext_get("hz_bias", 0),                -- humanize dialog: timing bias (-100 early .. +100 late)
  hz_vbias = ext_get("hz_vbias", 0),              -- humanize dialog: velocity bias (-100 softer .. +100 harder)
  hz_vmin = ext_get("hz_vmin", 1),                -- humanize dialog: velocities stay in vmin .. vmax
  hz_same = ext_get("hz_same", true),             -- humanize: notes played together (all edited clips) move together
  ctrl_add_sel = ext_get("ctrl_add_sel", false),   -- Ctrl+click adds/toggles notes instead of selecting one
  hz_keep = ext_get("hz_keep", true),             -- humanize: no note moved out of its clip (start or end)
  hz_vmax = ext_get("hz_vmax", 127),
  mpe_hidden = ext_get("mpe_hidden", "mpe_pb,mpe_slide,mpe_press,"), -- MPE lanes start hidden
  mpe_expand = ext_get("mpe_expand", false),      -- MPE lanes show every note's expression (else the selected one's)
  grid_type = ext_get("grid_type", ""),           -- straight | triplet | dotted | swing
  swing = ext_get("swing", 50),                   -- swing amount, %
  note_len = ext_get("note_len", "grid"),         -- new notes: "grid", "last" or a length in beats
  key_snap = ext_get("key_snap", false),          -- notes land on the scale
  grid_style = ext_get("grid_style", "auto"),     -- grid lines: "auto" (brighter on dark backgrounds), "theme", "custom"
  grid_bright = ext_get("grid_bright", 50),       -- custom: 10 .. 100 %
  bar_shade = ext_get("bar_shade", ext_get("alternate_bars", false) and 1 or 0), -- shade every other 1 / 2 / 4 bars (0: off), on the notes and lanes
  tracklist = ext_get("tracklist", false),        -- REAPER's MIDI editor track list
}

local function save_cfg(k)
  local v = cfg[k]
  if type(v) == "boolean" then v = v and "1" or "0" end
  r.SetExtState(EXT, k, tostring(v), true)
end
-- for buttons, menus and shortcuts: a setting switched on / off, and a menu item that sets one to v
local function cfg_toggle(key)
  return function()
  cfg[key] = not cfg[key]
  save_cfg(key)
end
end
local function cfg_choice(label, key, v)
  return { label, function()
  cfg[key] = v
  save_cfg(key)
end, checked = cfg[key] == v }
end

---------------------------------------------------------------------------
-- Metrics, theme, drawing helpers and widgets (same look as the MXS Chain / Browser)
---------------------------------------------------------------------------

local S = 1
local function px(v) return floor(v * S + 0.5) end

local function update_metrics()
  gfx.setfont(1, FONT, px(13))
  gfx.setfont(2, FONT, px(11))
  gfx.setfont(3, FONT, px(13), string.byte("b"))
end

local C = {}

local theme_rgb, mix, lum, shade, themed = U.theme_rgb, U.mix, U.lum, U.shade, U.themed

local function load_theme()
  U.palette(C)
  gfx.clear = -1    -- draw() paints the background: an idle frame keeps the last picture
end

local col, rect, inrect, rrect, rframe, fit, text = U.col, U.rect, U.inrect, U.rrect, U.rframe, U.fit, U.text

---------------------------------------------------------------------------
-- Mouse / widgets
---------------------------------------------------------------------------

local M = { x = 0, y = 0, lb = false, rb = false, last_click = 0, lcx = 0, lcy = 0 }
local active, status, menu_req, pending_menu, menu_anchor, wheel_used

-- the mouse (U.read_mouse), then the keyboard's own modifiers and the split key
local function update_mouse()
  U.read_mouse(M, gfx.mouse_cap)
  local lb = M.lb
  -- the keyboard's own state too: on Linux the mouse often carries ctrl / shift / alt a moment late
  -- (a ctrl+shift+click then started as a plain click)
  if r.JS_Mouse_GetState then
    local st = r.JS_Mouse_GetState(4 | 8 | 16) or 0
    M.ctrl, M.shift, M.alt = M.ctrl or st & 4 ~= 0, M.shift or st & 8 ~= 0, M.alt or st & 16 ~= 0
  end
  -- The split tool is momentary, so read the physical E key each frame.
  -- js_ReaScriptAPI uses the virtual-key number as the Lua string index.
  local keys = r.APIExists("JS_VKeys_GetState") and r.JS_VKeys_GetState(0)
  M.split_held = keys and #keys >= 69 and keys:byte(69) ~= 0 or false
  if keys and #keys >= 16 then M.shift = M.shift or keys:byte(16) ~= 0 end
  -- A cursor warp can briefly clear the reported modifier bits. Keep an active fine drag stable
  -- across that single-frame gap, while still ending it promptly after Shift is released.
  if M.shift then
    M.shift_seen = r.time_precise()
  elseif active and active.warp and lb and r.time_precise() - (M.shift_seen or 0) < 0.05 then M.shift = true end
end

-- (seg: { first, last } -- a segment of a button group, rounded only on the group's ends: U.seg_fill)
local function button(id, x, y, w, h, label, on, disabled, on_col, seg)
  local hover = not disabled and inrect(M.x, M.y, x, y, w, h) and (not active or active.id == id)
  if hover and M.lpress and not active then active = { id = id } end
  local fill = on and (on_col or C.accent) or (hover and C.button_hover or C.button)
  if seg then
    U.seg_fill(x, y, w, h, px(3), seg[1], seg[2], fill, seg[3])
  else
    rrect(x, y, w, h, px(3), fill)
  end
  text(label, x, y, w, h, disabled and C.faint or (on and C.accent_text or C.text), 5, 2)
  return hover and M.lrel and active and active.id == id, hover
end

-- value field: drag up/down (shift = fine), double-click = reset, right-click = type a value
local function field(id, x, y, w, h, label, value, fmt, step, lo, hi, reset, setter, tip)
  local hover = inrect(M.x, M.y, x, y, w, h) and (not active or active.id == id)
  if hover and M.lpress and not active then
    if M.dbl then
      setter(reset)
      active = { id = "swallow" }
    else
      active = { id = id, v = value, acc = 0 }
    end
  end
  -- (dragging: the cursor hides and stays where it was - only the movement counts, past the screen's
  -- edge too; it shows again there on the release. Where the system won't move it: a plain drag)
  if active and active.id == id and M.lb then
    local dy = M.dy
    if HAS_JS and r.JS_Mouse_SetPosition and not active.nowarp then
      local sx, sy = r.GetMousePosition()
      if not active.ax then active.ax, active.ay = sx, sy end
      dy = sy - active.ay
      if sx ~= active.ax or sy ~= active.ay then
        r.JS_Mouse_SetPosition(active.ax, active.ay)
        local cx, cy = r.GetMousePosition()
        if cx ~= active.ax or cy ~= active.ay then active.nowarp = true end
        active.moved = true
      end
      if active.moved and not active.nowarp then M.hide_req = true end   -- (Cur.apply hides it)
    end
    if dy ~= 0 then
      active.v = clamp(active.v - dy * step * (M.shift and 0.1 or 1), lo, hi)
      setter(active.v)
    end
  end
  if hover and M.rpress and not active then
    local ok, v = Modal.inputs(label, 1, label .. ":", fmt(value))
    v = ok and tonumber((v:gsub("[^%d%.%-]", "")))
    if v then setter(clamp(v, lo, hi)) end
    active = { id = "swallow" }
  end
  rrect(x, y, w, h, px(2), (hover or (active and active.id == id)) and mix(C.field, C.text, 0.08) or C.field)
  text(fmt(value), x + px(2), y, w - px(4), h, C.field_text, 5, 2)
  if hover then status = tip or (label .. " (drag, double-click resets, right-click types a value)") end
  return hover
end


local function popup(items)
  pending_menu = { request = { kind = "popup", items = items },
    x = menu_anchor and menu_anchor.x or M.x, y = menu_anchor and menu_anchor.y or M.y, at = menu_anchor and menu_anchor.at }
end

local function popup_now(items)
  local str, fns = U.menu_string(items)
  gfx.x, gfx.y = menu_anchor and menu_anchor.x or M.x, menu_anchor and menu_anchor.y or M.y
  if menu_anchor and menu_anchor.at then U.menu_place(str, menu_anchor.at) end
  M.menu_shown_at = { gfx.x, gfx.y }   -- (for the tests; PR is declared later)
  local choice = gfx.showmenu(str)
  if choice > 0 and fns[choice] then fns[choice]() end
end


---------------------------------------------------------------------------
-- Keys the piano roll doesn't use go to REAPER (your keymap, then REAPER itself; shared with the Rack
-- and the Browser)
---------------------------------------------------------------------------

local Keys = dofile(debug.getinfo(1, "S").source:match("^@?(.*[/\\])") .. "MXS Keys.lua")(M)


---------------------------------------------------------------------------
-- The take: what is being edited
---------------------------------------------------------------------------

local PR = {
  take = nil, item = nil, track = nil, hash = nil,
  notes = {}, ccs = {}, chords = {},
  qn0 = 0, ppq_qn = 960,           -- view: left edge in project quarter notes
  zoom = 60,                       -- pixels per quarter note
  top = 84,                        -- highest visible pitch row
  sel_lane = nil,
  lock = false,
  clip = nil,                      -- copied notes
  preview = {},                    -- notes sounding for audition: pitch -> off time
  mpe_next = 1,
}
PR.NOTE_NAMES = { "C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B" }
function PR.note_name(n) return PR.NOTE_NAMES[n % 12 + 1] .. (floor(n / 12) - 2) end

-- the edited track's note names: its drum rack's pads (the MXS Chain's / RS5k manager's -- a pad is a
-- track, named by its own name), then REAPER's (a note name file loaded here or in REAPER's MIDI editor)
function PR.note_names()
  local tr = PR.track
  if not tr or not r.ValidatePtr2(0, tr, "MediaTrack*") then return {} end
  local psc = r.GetProjectStateChangeCount(0)
  local cached = PR.nn_cache
  if cached and cached.tr == tr and cached.psc == psc and cached.chan == cfg.chan then return cached.names end
  local names = {}
  for p = 0, 127 do
    local name = r.GetTrackMIDINoteNameEx(0, tr, p, cfg.chan)
    if name and name ~= "" then names[p] = name end
  end
  local function ext(t, k)
    local ok, v = r.GetSetMediaTrackInfo_String(t, "P_EXT:" .. k, "", false)
    return ok and v ~= "" and v or nil
  end
  local pguid
  if ext(tr, "MPLRS5KMAN") or ext(tr, "MPLRS5KMAN_GUIDINTERNAL") then
    pguid = r.GetTrackGUID(tr)
  elseif ext(tr, "MPLRS5KMAN_MIDIBUS") == "1" then pguid = ext(tr, "MPLRS5KMAN_CHILD_PARENTGUID") end
  if pguid then
    for i = 0, r.CountTracks(0) - 1 do
      local tr = r.GetTrack(0, i)
      if ext(tr, "MPLRS5KMAN_CHILD_PARENTGUID") == pguid and ext(tr, "MPLRS5KMAN_MIDIBUS") ~= "1"
        and ext(tr, "MPLRS5KMAN_TYPE_DEVICECHILD") ~= "1" then
        local note = tonumber(ext(tr, "MPLRS5KMAN_NOTE") or "")
        local _, name = r.GetSetMediaTrackInfo_String(tr, "P_NAME", "", false)
        if note and name ~= "" then names[note] = name end
      end
    end
  end
  PR.nn_cache = { tr = tr, psc = psc, chan = cfg.chan, names = names }
  return names
end
-- a pitch as shown: its name, else C3 and so on
function PR.label(p) return PR.note_names()[p] or PR.note_name(p) end
-- a REAPER note name file ("36 Kick" lines, # comments; CC lines skipped) onto the edited track, as
-- REAPER's MIDI editor loads one: it replaces the track's names, for every channel
function PR.load_note_names(path)
  if not PR.track then return end
  local file = path and io.open(path, "r")
  if not file then return end
  local names = {}
  for line in file:lines() do
    local n, name = line:match("^%s*(%d+)%s+(.-)%s*$")
    n = tonumber(n)
    if n and n <= 127 then names[n] = name end
  end
  file:close()
  PR.set_note_names(names, "Piano roll: load note names")
end
function PR.set_note_names(names, desc)
  r.Undo_BeginBlock2(0)
  for p = 0, 127 do r.SetTrackMIDINoteNameEx(0, PR.track, p, -1, names[p] or "") end
  r.Undo_EndBlock2(0, desc, 1)
  PR.nn_cache = nil
end
function PR.note_written(n)
  return { qs = n.qs, qe = n.qe, ch = n.ch, pitch = n.pitch,
    vel = n.vel, sel = n.sel, mute = n.mute }
end

-- the take to edit: the one in REAPER's MIDI editor if it is open, else the selected MIDI item
function PR.find_take()
  if PR.lock and PR.take and r.ValidatePtr2(0, PR.take, "MediaItem_Take*") then return PR.take end
  -- multi-track editing: a take picked by clicking one of its notes, while its item stays selected
  if PR.pick and r.ValidatePtr2(0, PR.pick, "MediaItem_Take*") and r.IsMediaItemSelected(r.GetMediaItemTake_Item(PR.pick)) then
    return PR.pick
  end
  local editor = r.MIDIEditor_GetActive()
  local tk = editor and r.MIDIEditor_GetTake(editor)
  if tk and r.ValidatePtr2(0, tk, "MediaItem_Take*") then return tk end
  for i = 0, r.CountSelectedMediaItems(0) - 1 do
    local item = r.GetSelectedMediaItem(0, i)
    local take = r.GetActiveTake(item)
    if take and r.TakeIsMIDI(take) then return take end
  end
  if PR.take and r.ValidatePtr2(0, PR.take, "MediaItem_Take*") then return PR.take end
  return nil
end

function PR.qn_of(ppq) return r.MIDI_GetProjQNFromPPQPos(PR.take, ppq) end
-- (whole ticks: REAPER truncates a fractional position while the notes are found again by the
-- rounded one -- an Alt drag off the grid lost the notes it moved)
function PR.ppq_of(qn) return floor(r.MIDI_GetPPQPosFromProjQN(PR.take, qn) + 0.5) end
-- (multi-edit: a note can belong to another take - positions in its own item's ppq)
function PR.ppq_on(n, qn) return floor(r.MIDI_GetPPQPosFromProjQN((n and n.tk) or PR.take, qn) + 0.5) end

-- read notes and CC-type events (only when the take changed: MIDI_GetHash)
function PR.load(force)
  -- while a drag edits notes / points, they are changed in place: re-reading everything every frame
  -- made dragging sluggish (the release commits and reloads once)
  if PR.hold and not force then return end
  local tk = PR.find_take()
  if tk ~= PR.take then
    PR.take, PR.hash = tk, nil
    PR.hide_edit_cursor, PR.hide_new_qn = nil, nil
    if tk then
      PR.item = r.GetMediaItemTake_Item(tk)
      PR.track = r.GetMediaItemTake_Track(tk)
      if PR.keep_view then
        -- (a click on another item's notes: that one is edited now, the view stays where it is)
        PR.keep_view = nil
      else
        -- opening / switching items: the clip fits the view (like Z) - at once, in this frame (moving the
        -- view first and fitting it later made it jump twice)
        if not PR.drawn then
          local pos = r.GetMediaItemInfo_Value(PR.item, "D_POSITION")
          PR.qn0 = r.TimeMap2_timeToQN(0, pos) - 0.5
        end
        PR.view_set = false
        PR.need_fit = true
      end
    end
  end
  if not PR.take then
    PR.notes, PR.ccs, PR.chords = {}, {}, {}
    return
  end
  local _, hash = r.MIDI_GetHash(PR.take, false, "")
  -- multi-edit: the other shown items' notes are edited too (their hashes count)
  local mts = cfg.multi_edit and PR.other_takes(true) or {}
  for _, t in ipairs(mts) do hash = hash .. "|" .. select(2, r.MIDI_GetHash(t, true, "")) end
  PR.multi_takes = mts
  if hash == PR.hash and not force then return end
  PR.hash = hash
  local _, note_count, nc = r.MIDI_CountEvts(PR.take)
  local notes = {}
  for i = 0, note_count - 1 do
    local _, sel, mute, start_ppq, end_ppq, ch, pitch, vel = r.MIDI_GetNote(PR.take, i)
    local n = { i = i, sel = sel, mute = mute, s = start_ppq, e = end_ppq, ch = ch, pitch = pitch, vel = vel,
      qs = PR.qn_of(start_ppq), qe = PR.qn_of(end_ppq) }
    n.written = PR.note_written(n)
    n.hidden = not PR.passes(n)
    notes[#notes + 1] = n
  end
  for _, take in ipairs(mts) do
    local _, count = r.MIDI_CountEvts(take)
    for i = 0, count - 1 do
      local _, sel, mute, start_ppq, end_ppq, ch, pitch, vel = r.MIDI_GetNote(take, i)
      local n = { i = i, tk = take, sel = sel, mute = mute, s = start_ppq, e = end_ppq, ch = ch, pitch = pitch, vel = vel,
        qs = r.MIDI_GetProjQNFromPPQPos(take, start_ppq), qe = r.MIDI_GetProjQNFromPPQPos(take, end_ppq) }
      n.written = PR.note_written(n)
      n.hidden = not PR.passes(n)
      notes[#notes + 1] = n
    end
  end
  -- Chords come from the notes' times, pitches and mutes alone, so a load after a selection change keeps
  -- them. What they were found from is kept as numbers (notes are changed in place between loads).
  local was, from, k, same = PR.chord_from or {}, {}, 0, true
  local function put(v)
    k = k + 1
    from[k] = v
    if same and was[k] ~= v then same = false end
  end
  for _, n in ipairs(notes) do
    put(n.s)
    put(n.e)
    put(n.qs)
    put(n.qe)
    put(n.pitch)
    put(n.mute and 1 or 0)
    put(n.tk or false)
  end
  if not same or #was ~= k then PR.chords = PR.detect_chords(notes) end
  PR.chord_from = from
  PR.notes, PR.ccs = notes, PR.read_ccs(nc)
  -- first look at a take: show its notes
  if not PR.view_set and #notes > 0 then
    local lo, hi = 127, 0
    for _, n in ipairs(notes) do lo, hi = min(lo, n.pitch), max(hi, n.pitch) end
    PR.top = min(127, floor((lo + hi) / 2) + 18)
    PR.view_set = true
  end
end

-- event filter (channel, velocity range): filtered notes are not shown or edited
function PR.passes(n)
  if cfg.filter_ch >= 0 and n.ch ~= cfg.filter_ch then return false end
  return n.vel >= cfg.filter_vlo and n.vel <= cfg.filter_vhi
end

-- the takes shown besides the edited one: the other selected MIDI items (with "show the other selected MIDI
-- items" on) and the ones the track list's eye shows. editable: without the locked ones
function PR.other_takes(editable)
  local out, seen = {}, {}
  local function add(clip)
    if not clip or seen[clip] or clip == PR.take or not r.ValidatePtr2(0, clip, "MediaItem_Take*") or not r.TakeIsMIDI(clip) then return end
    seen[clip] = true
    local g = PR.take_guid(clip)
    if PR.show[g] == false then return end
    if editable and PR.locked[g] then return end
    out[#out + 1] = clip
  end
  if cfg.multi then
    for i = 0, r.CountSelectedMediaItems(0) - 1 do
      local item = r.GetSelectedMediaItem(0, i)
      add(item and r.GetActiveTake(item))
    end
  end
  for _, tl in ipairs(next(PR.show) and PR.list_takes() or {}) do
    for _, item in ipairs(tl.items) do
      if PR.show[item.guid] then add(item.take) end
    end
  end
  return out
end

-- the other selected MIDI items (multi-track editing): their notes are shown behind the active
-- take's; a click on one of them makes that item the edited one
function PR.load_others()
  if PR.hold then return end
  local psc = r.GetProjectStateChangeCount(0)
  local now = r.time_precise()
  if PR.others_psc == psc and now - (PR.others_t or 0) < 1 then return end
  PR.others_psc, PR.others_t = psc, now
  local list = {}
  local cands, seen = {}, {}
  if cfg.multi and PR.take then
    for i = 0, r.CountSelectedMediaItems(0) - 1 do
      local item = r.GetSelectedMediaItem(0, i)
      local t = item and r.GetActiveTake(item)
      if t then cands[#cands + 1] = t end
    end
  end
  -- the track list's eyes
  for _, tl in ipairs(next(PR.show) and PR.list_takes() or {}) do
    for _, item in ipairs(tl.items) do
      if PR.show[item.guid] then cands[#cands + 1] = item.take end
    end
  end
  if PR.take then
    for _, cand in ipairs(cands) do
      local guid = not seen[cand] and PR.take_guid(cand)
      seen[cand] = true
      local edited = false
      for _, mt in ipairs(PR.multi_takes or {}) do
        if mt == cand then edited = true end
      end
      if guid and cand ~= PR.take and PR.show[guid] ~= false and r.TakeIsMIDI(cand) and not edited then
        local other = { take = cand, track = r.GetMediaItemTake_Track(cand), notes = {} }
        local _, note_count = r.MIDI_CountEvts(cand)
        for k = 0, min(note_count, 4000) - 1 do
          local _, _, mute, ss, ee, _, pitch = r.MIDI_GetNote(cand, k)
          if not mute then
            other.notes[#other.notes + 1] = { qs = r.MIDI_GetProjQNFromPPQPos(cand, ss), qe = r.MIDI_GetProjQNFromPPQPos(cand, ee), pitch = pitch }
          end
        end
        list[#list + 1] = other
      end
    end
  end
  PR.others = list
end

-- the CC events (with their shapes)
function PR.read_ccs(nc)
  if not nc then nc = select(3, r.MIDI_CountEvts(PR.take)) end
  local ccs = {}
  local shapes = r.MIDI_GetCCShape
  for i = 0, nc - 1 do
    local _, sel, mute, ppq, msg, ch, m2, m3 = r.MIDI_GetCC(PR.take, i)
    local ev = { i = i, sel = sel, mute = mute, ppq = ppq, qn = PR.qn_of(ppq), msg = msg, ch = ch, m2 = m2, m3 = m3, shape = 0 }
    if shapes then
      local _, shp, bz = shapes(PR.take, i)
      ev.shape, ev.bz = shp or 0, bz or 0
    end
    ccs[#ccs + 1] = ev
  end
  return ccs
end

-- only the CC events changed (drawing / adding points): re-read just them, not the notes and chords
function PR.reload_ccs()
  if not PR.take then return end
  PR.ccs = PR.read_ccs()
  local _, h = r.MIDI_GetHash(PR.take, false, "")
  PR.hash = h
end

-- MPE: a note's expression (pitch bend, CC74 slide, channel pressure) lives on its own
-- channel. Edited, a note gets a member channel of its own -- not the master channel, and no other note
-- overlapping it there, or its bend would bend them too -- with the expression drawn in its span.
PR.MPE_DEF = { [0xE0] = 8192, [0xD0] = 0, [0xB0] = 64 }      -- the neutral values (raw)
local function mpe_type(msg, m2) return msg == 0xE0 or msg == 0xD0 or (msg == 0xB0 and m2 == 74) end
function PR.mpe_claim(n)
  if not (cfg.mpe and n and PR.take) or n.copy then return n and n.ch end
  local tk = n.tk or PR.take
  local function busy(ch)
    if ch == cfg.chan then return true end
    for _, note in ipairs(PR.notes) do
      if note ~= n and not note.copy and (note.tk or PR.take) == tk and note.ch == ch and note.qs < n.qe - 1e-9 and note.qe > n.qs + 1e-9 then return true end
    end
    return false
  end
  if not busy(n.ch) then return n.ch end
  local to
  for k = 0, 15 do
    local ch = (PR.mpe_next + k) % 16
    if not busy(ch) then
      to = ch
      break
    end
  end
  if not to or not PR.locate_written_note(n) then return n.ch end
  PR.mpe_next = (to + 1) % 16
  local from, s0, e0 = n.ch, floor(n.s + 0.5), floor(n.e + 0.5)
  r.MIDI_SetNote(tk, n.i, nil, nil, nil, nil, to, nil, nil, true)
  -- (its expression goes with it; the master channel's stays: that is every note's)
  if from ~= cfg.chan then
    local _, _, ncc = r.MIDI_CountEvts(tk)
    for i = 0, ncc - 1 do
      local _, _, _, ppq, msg, ch, m2 = r.MIDI_GetCC(tk, i)
      if ch == from and ppq >= s0 and ppq <= e0 and mpe_type(msg, m2) then r.MIDI_SetCC(tk, i, nil, nil, nil, nil, to, nil, nil, true) end
    end
  end
  r.MIDI_Sort(tk)
  n.ch = to
  n.written = PR.note_written(n)
  PR.commit("note on its own MPE channel")
  return to
end
-- MPE: a note's own expression (its channel's pitch bend, slide and pressure over its length) goes where the
-- note goes in time -- left behind, it fell outside the note and was lost.
-- moves: { [note] = its new start in ticks }, the notes' old places still in n.s / n.e. The points are found
-- by their old places first, then moved: a point moved into another moved note's old span isn't moved twice.
function PR.mpe_carry(moves)
  if not cfg.mpe then return end
  local by_tk = {}
  for n, move in pairs(moves) do
    local s0 = floor(n.s + 0.5)
    if move ~= s0 and n.ch ~= cfg.chan then
      local tk = n.tk or PR.take
      by_tk[tk] = by_tk[tk] or {}
      table.insert(by_tk[tk], { ch = n.ch, s = s0, e = floor(n.e + 0.5), d = move - s0 })
    end
  end
  for tk, list in pairs(by_tk) do
    local _, _, ncc = r.MIDI_CountEvts(tk)
    local to = {}
    for i = 0, ncc - 1 do
      local _, _, _, ppq, msg, ch, m2 = r.MIDI_GetCC(tk, i)
      if mpe_type(msg, m2) then
        for _, m in ipairs(list) do
          if ch == m.ch and ppq >= m.s and ppq <= m.e then
            to[#to + 1] = { i, ppq + m.d }
            break
          end
        end
      end
    end
    for _, e in ipairs(to) do
      -- (setting a point's position can reset its curve to square: it keeps its own)
      local _, shape, bz = r.MIDI_GetCCShape(tk, e[1])
      r.MIDI_SetCC(tk, e[1], nil, nil, e[2], nil, nil, nil, nil, true)
      if shape then r.MIDI_SetCCShape(tk, e[1], shape, bz or 0, true) end
    end
    if #to > 0 then r.MIDI_Sort(tk) end
  end
end
-- MPE: a note's own expression (pitch bend, slide, pressure on its channel over its length), each event
-- by its time from the note's start -- to give a copy of the note the same (PR.mpe_put). nil: none (MPE
-- off, or a note on the master channel: what is there is every note's)
function PR.mpe_expr(n)
  if not cfg.mpe or n.ch == cfg.chan then return nil end
  local tk = n.tk or PR.take
  local s0, e0 = floor(n.s + 0.5), floor(n.e + 0.5)
  local q0 = r.MIDI_GetProjQNFromPPQPos(tk, s0)
  local out = {}
  local _, _, ncc = r.MIDI_CountEvts(tk)
  for i = 0, ncc - 1 do
    local _, _, _, ppq, msg, ch, m2, m3 = r.MIDI_GetCC(tk, i)
    if ch == n.ch and ppq >= s0 and ppq <= e0 and mpe_type(msg, m2) then
      local _, shape, bz = r.MIDI_GetCCShape(tk, i)
      out[#out + 1] = { dq = r.MIDI_GetProjQNFromPPQPos(tk, ppq) - q0, msg = msg, m2 = m2, m3 = m3, shape = shape, bz = bz }
    end
  end
  return out
end
-- that expression on channel ch of take tk, for a note starting at qs (each event's curve shape too)
function PR.mpe_put(tk, ch, qs, list)
  if not (list and #list > 0) then return end
  local want = {}
  for _, e in ipairs(list) do
    local ppq = floor(r.MIDI_GetPPQPosFromProjQN(tk, qs + e.dq) + 0.5)
    r.MIDI_InsertCC(tk, false, false, ppq, e.msg, ch, e.m2, e.m3)
    want[#want + 1] = { ppq = ppq, e = e }
  end
  r.MIDI_Sort(tk)
  local _, _, ncc = r.MIDI_CountEvts(tk)
  for i = 0, ncc - 1 do
    local _, _, _, ppq, msg, c, m2 = r.MIDI_GetCC(tk, i)
    if c == ch then
      for _, w in ipairs(want) do
        if w.ppq == ppq and w.e.msg == msg and (msg ~= 0xB0 or w.e.m2 == m2) and w.e.shape then
          r.MIDI_SetCCShape(tk, i, w.e.shape, w.e.bz or 0, true)
        end
      end
    end
  end
end
-- MPE: deleted notes take their expression with them (none left over on their channels for a later note to
-- pick up) -- not what another note on that channel still overlaps
function PR.mpe_drop(list)
  if not cfg.mpe then return end
  local gone, by_tk = {}, {}
  for _, n in ipairs(list) do gone[n] = true end
  for _, n in ipairs(list) do
    if n.ch ~= cfg.chan then
      local tk = n.tk or PR.take
      by_tk[tk] = by_tk[tk] or {}
      table.insert(by_tk[tk], { ch = n.ch, s = floor(n.s + 0.5), e = floor(n.e + 0.5) })
    end
  end
  for tk, spans in pairs(by_tk) do
    local _, _, ncc = r.MIDI_CountEvts(tk)
    local del = {}
    for i = 0, ncc - 1 do
      local _, _, _, ppq, msg, ch, m2 = r.MIDI_GetCC(tk, i)
      if mpe_type(msg, m2) then
        for _, span in ipairs(spans) do
          if ch == span.ch and ppq >= span.s and ppq <= span.e then
            local kept = false
            for _, note in ipairs(PR.notes) do
              if not gone[note] and (note.tk or PR.take) == tk and note.ch == ch and ppq >= note.s and ppq <= note.e then
                kept = true
                break
              end
            end
            if not kept then del[#del + 1] = i end
            break
          end
        end
      end
    end
    for k = #del, 1, -1 do r.MIDI_DeleteCC(tk, del[k]) end
  end
end
-- a note doesn't inherit what a note before it left on its channel: where that is not neutral, a
-- neutral value at the note's start (run with every commit while MPE is on)
function PR.mpe_reset(tk)
  if not (tk and r.ValidatePtr2(0, tk, "MediaItem_Take*")) then return end
  local _, note_count, ncc = r.MIDI_CountEvts(tk)
  local evs = {}         -- [ch] -> { { ppq, key, raw } } in time order
  for i = 0, ncc - 1 do
    local _, _, _, ppq, msg, ch, m2, m3 = r.MIDI_GetCC(tk, i)
    if ch ~= cfg.chan and mpe_type(msg, m2) then
      evs[ch] = evs[ch] or {}
      local raw = msg == 0xE0 and (m3 * 128 + m2) or (msg == 0xD0 and m2 or m3)
      table.insert(evs[ch], { ppq = ppq, msg = msg, raw = raw })
    end
  end
  local add = {}
  for i = 0, note_count - 1 do
    local _, _, _, start_ppq, _, ch = r.MIDI_GetNote(tk, i)
    local list = evs[ch]
    if list then
      for msg, def in pairs(PR.MPE_DEF) do
        local last, at_start
        for _, e in ipairs(list) do
          if e.msg == msg then
            if e.ppq < start_ppq - 0.5 then last = e.raw elseif e.ppq <= start_ppq + 0.5 then at_start = true end
          end
        end
        if last and last ~= def and not at_start then add[#add + 1] = { start_ppq, msg, ch, def } end
      end
    end
  end
  for _, event in ipairs(add) do
    local m2, m3 = event[4], 0
    if event[2] == 0xE0 then
      m2, m3 = event[4] & 127, (event[4] >> 7) & 127
    elseif event[2] == 0xB0 then
      m2, m3 = 74, event[4]
    end
    r.MIDI_InsertCC(tk, false, false, event[1], event[2], event[3], m2, m3)
  end
end

function PR.commit(desc)
  if not PR.take then return end
  if cfg.mpe then
    PR.mpe_reset(PR.take)
    for _, t in ipairs(PR.multi_takes or {}) do PR.mpe_reset(t) end
  end
  -- (overlaps first: sorting notes of one pitch that overlap pairs their note-ons / offs up again - REAPER
  -- merges / shortens them itself)
  PR.resolve_take_overlaps(PR.take)
  r.MIDI_Sort(PR.take)
  if PR.multi_takes and #PR.multi_takes > 0 then
    -- multi-edit: the other items' takes too, one undo step for all of them
    for _, multi_take in ipairs(PR.multi_takes) do
      if r.ValidatePtr2(0, multi_take, "MediaItem_Take*") then
        PR.resolve_take_overlaps(multi_take)
        r.MIDI_Sort(multi_take)
      end
    end
    r.Undo_OnStateChange("Piano roll: " .. desc)
  else
    r.Undo_OnStateChange_Item(0, "Piano roll: " .. desc, PR.item)
  end
  PR.sel_record("Piano roll: " .. desc)
  PR.hash = nil
end

-- item range in project QN
function PR.item_range()
  if not PR.item then return 0, 16 end
  local pos = r.GetMediaItemInfo_Value(PR.item, "D_POSITION")
  local len = r.GetMediaItemInfo_Value(PR.item, "D_LENGTH")
  return r.TimeMap2_timeToQN(0, pos), r.TimeMap2_timeToQN(0, pos + len)
end

---------------------------------------------------------------------------
-- Music: scales, chord names (detection ported from Lil Chordbox, MIT), chord building
---------------------------------------------------------------------------

PR.SCALES = {
  { "Major", { 0, 2, 4, 5, 7, 9, 11 } }, { "Minor", { 0, 2, 3, 5, 7, 8, 10 } },
  { "Dorian", { 0, 2, 3, 5, 7, 9, 10 } }, { "Phrygian", { 0, 1, 3, 5, 7, 8, 10 } },
  { "Lydian", { 0, 2, 4, 6, 7, 9, 11 } }, { "Mixolydian", { 0, 2, 4, 5, 7, 9, 10 } },
  { "Locrian", { 0, 1, 3, 5, 6, 8, 10 } }, { "Harmonic Minor", { 0, 2, 3, 5, 7, 8, 11 } },
  { "Melodic Minor", { 0, 2, 3, 5, 7, 9, 11 } }, { "Major Pentatonic", { 0, 2, 4, 7, 9 } },
  { "Minor Pentatonic", { 0, 3, 5, 7, 10 } }, { "Blues", { 0, 3, 5, 6, 7, 10 } },
}
function PR.scale()
  for _, sc in ipairs(PR.SCALES) do
    if sc[1] == cfg.scale_name then return sc[2] end
  end
  return PR.SCALES[1][2]
end
function PR.in_scale(pitch)
  local iv = (pitch - cfg.root) % 12
  for _, v in ipairs(PR.scale()) do
    if v == iv then return true end
  end
  return false
end

PR.CHORD_NAMES = {
  ["1 2"] = "m2",
  ["1 3"] = "M2",
  ["1 4"] = "m3",
  ["1 5"] = "M3",
  ["1 6"] = "P4",
  ["1 7"] = "5-",
  ["1 8"] = "5",
  ["1 9"] = "m6",
  ["1 10"] = "M6",
  ["1 11"] = "m7",
  ["1 12"] = "M7",
  ["1 13"] = "P8",
  ["1 14"] = "m9",
  ["1 15"] = "M9",
  ["1 16"] = "m10",
  ["1 17"] = "M10",
  ["1 18"] = "P11",
  ["1 19"] = "m12",
  ["1 20"] = "P12",
  ["1 21"] = "m13",
  ["1 22"] = "M13",
  ["1 23"] = "m14",
  ["1 24"] = "M14",
  ["1 5 8"] = "M",
  ["1 8 12"] = "M7(no3)",
  ["1 5 12"] = "M7(no5)",
  ["1 5 8 12"] = "M7",
  ["1 3 5 12"] = "M9(no5)",
  ["1 3 5 8 12"] = "M9",
  ["1 3 5 6 12"] = "M11(no5)",
  ["1 5 6 8 12"] = "M11(no9)",
  ["1 3 5 6 8 12"] = "M11",
  ["1 3 5 6 10 12"] = "M13(no5)",
  ["1 5 6 8 10 12"] = "M13(no9)",
  ["1 3 5 6 8 10 12"] = "M13",
  ["1 8 10"] = "6(no3)",
  ["1 5 8 10"] = "6",
  ["1 3 5 10"] = "6/9(no5)",
  ["1 3 5 8 10"] = "6/9",
  ["1 8 11"] = "7(no3)",
  ["1 5 11"] = "7(no5)",
  ["1 5 8 11"] = "7",
  ["1 3 8 11"] = "9(no3)",
  ["1 3 5 11"] = "9(no5)",
  ["1 3 5 8 11"] = "9",
  ["1 3 5 10 11"] = "13(no5)",
  ["1 5 8 10 11"] = "13(no9)",
  ["1 3 5 8 10 11"] = "13",
  ["1 5 7 11"] = "7#11(no5)",
  ["1 5 7 8 11"] = "7#11",
  ["1 3 5 7 11"] = "9#11(no5)",
  ["1 3 5 7 8 11"] = "9#11",
  ["1 2 5 11"] = "7b9(no5)",
  ["1 2 5 8 11"] = "7b9",
  ["1 2 5 7 8 11"] = "7b9#11",
  ["1 4 5 11"] = "7#9(no5)",
  ["1 4 5 8 11"] = "7#9",
  ["1 4 5 9 11"] = "7#5#9",
  ["1 4 5 7 8 11"] = "7#9#11",
  ["1 2 5 8 10 11"] = "13b9",
  ["1 3 5 7 8 10 11"] = "13#11",
  ["1 6 8"] = "sus4",
  ["1 3 8"] = "sus2",
  ["1 6 11"] = "7sus4(no5)",
  ["1 6 8 11"] = "7sus4",
  ["1 3 6 11"] = "11(no5)",
  ["1 5 6 8 11"] = "11(no9)",
  ["1 3 6 8 11"] = "11",
  ["1 4 8"] = "m",
  ["1 4 11"] = "m7(no5)",
  ["1 4 8 11"] = "m7",
  ["1 4 12"] = "m/M7(no5)",
  ["1 4 8 12"] = "m/M7",
  ["1 3 4 12"] = "m/M9(no5)",
  ["1 3 4 8 12"] = "m/M9",
  ["1 3 4 11"] = "m9(no5)",
  ["1 3 4 8 11"] = "m9",
  ["1 3 4 6 11"] = "m11(no5)",
  ["1 4 6 8 11"] = "m11(no9)",
  ["1 3 4 6 8 11"] = "m11",
  ["1 3 4 6 10 11"] = "m13(no5)",
  ["1 4 6 8 10 11"] = "m13(no9)",
  ["1 3 4 6 8 10 11"] = "m13",
  ["1 4 8 10"] = "m6",
  ["1 3 4 10"] = "m6/9(no5)",
  ["1 3 4 8 10"] = "m6/9",
  ["1 4 7"] = "dim",
  ["1 4 7 10"] = "dim7",
  ["1 4 7 11"] = "m7b5",
  ["1 2 4 8 11"] = "m7b9",
  ["1 2 4 7 11"] = "m7b5b9",
  ["1 2 4 11"] = "m7b9(no5)",
  ["1 3 4 7 11"] = "m9b5",
  ["1 3 4 6 7 11"] = "m11b5",
  ["1 3 5 7 10 11"] = "13b5",
  ["1 5 9"] = "aug",
  ["1 5 9 11"] = "aug7",
  ["1 5 9 12"] = "aug/M7",
  ["1 3 4"] = "m add9(no5)",
  ["1 3 4 8"] = "m add9",
  ["1 3 5"] = "M add9(no5)",
  ["1 3 5 8"] = "M add9",
  ["1 4 6 8"] = "m add11",
  ["1 5 6 8"] = "M add11",
  ["1 5 10 11"] = "7 add13",
}

-- (IdentifyChord / BuildChord / GetChords from Lil Chordbox, adapted to this note table)
function PR.identify(notes)
  local root = math.maxinteger
  for _, n in ipairs(notes) do
    if n.pitch < root then root = n.pitch end
  end
  local intervals = {}
  for _, n in ipairs(notes) do intervals[(n.pitch - root) % 12 + 1] = 1 end
  local count, key = 0, "1"
  for i = 2, 12 do
    if intervals[i] then
      key = key .. " " .. i
      count = count + 1
    end
  end
  if count <= 1 then
    intervals = {}
    for _, n in ipairs(notes) do
      local diff = n.pitch - root
      if diff >= 12 then
        intervals[diff % 12 + 13] = 1
      elseif diff > 0 then
        intervals = {}
        break
      end
    end
    local ck = "1"
    for i = 12, 24 do
      if intervals[i] then ck = ck .. " " .. i end
    end
    if PR.CHORD_NAMES[ck] then return ck, root end
  end
  if PR.CHORD_NAMES[key] then return key, root end
  local nums = {}
  for k in key:gmatch("%d+") do nums[#nums + 1] = tonumber(k) end
  for n = 2, #nums do
    local diff = nums[n] - nums[1]
    intervals = {}
    for i = 1, #nums do intervals[(nums[i] - diff - 1) % 12 + 1] = 1 end
    local ik = "1"
    for i = 2, 12 do
      if intervals[i] then ik = ik .. " " .. i end
    end
    if PR.CHORD_NAMES[ik] then return ik, root + diff, root end
  end
end

function PR.build_chord(notes)
  local key, root, inv = PR.identify(notes)
  if not key then return nil end
  local min_e, max_s = math.huge, -math.huge
  for _, n in ipairs(notes) do
    min_e = min(min_e, n.e)
    max_s = max(max_s, n.s)
  end
  -- two pitch classes are an interval, not a chord (a chord needs three): the lower note and the interval,
  -- "G# M3" (not "G#maj3", which reads like a major chord)
  local _, nkeys = key:gsub("%d+", "")
  if nkeys == 2 then
    local iv = PR.CHORD_NAMES[key]
    iv = ({ ["5-"] = "TT", ["5"] = "P5" })[iv] or iv
    local low = inv or root
    for _, n in ipairs(notes) do
      if n.pitch < low then low = n.pitch end
    end
    return { root = low, key = key, s = max_s, e = min_e, interval = true, name = PR.NOTE_NAMES[low % 12 + 1] .. " " .. iv }
  end
  -- names / lead sheets: C (not CM), Cmaj7, Cm7...
  local q = PR.CHORD_NAMES[key]:gsub("%(no%d+%)", "")
  if q == "M" then q = "" else q = q:gsub("^M(%d)", "maj%1") end
  return { root = root, key = key, inv = inv, s = max_s, e = min_e,
    name = PR.NOTE_NAMES[root % 12 + 1] .. q .. (inv and ("/" .. PR.NOTE_NAMES[inv % 12 + 1]) or "") }
end

-- the chords (and intervals) over time: the time is cut at every note start / end; each piece where 2+ notes
-- sound is named (Lil Chordbox's names); equal neighbors are joined, and what is left shorter than a 1/8 note
-- (notes that only just overlap) is no chord
function PR.detect_chords(all)
  -- (in project QN: multi-edit notes of other items share the time axis; TICK: a tolerance of about a tick)
  local TICK = 1 / 960
  -- the notes starting and ending at each moment, and the moments in order (plain numbers sort
  -- fast; a comparator over every start and end was most of the work in a long take)
  local starts, ends, times = {}, {}, {}
  for _, n in ipairs(all) do
    if not n.mute and n.qe > n.qs then
      local starting, ending = starts[n.qs], ends[n.qe]
      if not starting then
        starting = {}
        starts[n.qs] = starting
        if not ends[n.qs] then times[#times + 1] = n.qs end
      end
      if not ending then
        ending = {}
        ends[n.qe] = ending
        if not starts[n.qe] then times[#times + 1] = n.qe end
      end
      starting[#starting + 1], ending[#ending + 1] = n, n
    end
  end
  table.sort(times)
  local active, count = {}, 0
  local pieces = {}
  for i, time in ipairs(times) do
    -- (at the same moment: ends before starts)
    for _, n in ipairs(ends[time] or {}) do
      if active[n] then
        active[n] = nil
        count = count - 1
      end
    end
    for _, n in ipairs(starts[time] or {}) do
      active[n] = true
      count = count + 1
    end
    local t2 = times[i + 1]
    if t2 and t2 > time and count >= 2 then
      local list = {}
      for n in pairs(active) do list[#list + 1] = n end
      -- (no name for it: still a piece - it can't show, but a chord next to it can take it in)
      local c = PR.build_chord(list) or { name = false, unnamed = true }
      c.s, c.e, c.notes = time, t2, list
      pieces[#pieces + 1] = c
    end
  end
  local merged = {}
  for _, piece in ipairs(pieces) do
    local last = merged[#merged]
    if last and last.name == piece.name and piece.s <= last.e + TICK then
      last.e = max(last.e, piece.e)
      local have = {}
      for _, n in ipairs(last.notes) do have[n] = true end
      for _, n in ipairs(piece.notes) do
        if not have[n] then last.notes[#last.notes + 1] = n end
      end
    else merged[#merged + 1] = piece end
  end
  -- shorter than a 1/8: only a real (short) chord - its notes sound together for at least 80 % of each
  -- one's length - not a passing overlap of notes that mostly sound elsewhere
  local min_len = 0.5 - TICK
  for _, chord in ipairs(merged) do
    chord.keep = chord.e - chord.s >= min_len
    if chord.unnamed then
      chord.keep = false
    elseif not chord.keep then
      chord.keep = true
      for _, n in ipairs(chord.notes) do
        local len = n.qe - n.qs
        local ov = min(n.qe, chord.e) - max(n.qs, chord.s)
        if len <= 0 or ov < 0.8 * len then
          chord.keep = false
          break
        end
      end
    end
  end
  -- a short piece that is no chord of its own belongs to the chord next to it when it is only that chord
  -- starting (strummed in) / ending, plus leftovers of others: the notes in it that go on past it are all
  -- the next chord's (back from the next), or the ones that began before it all the last one's (forward)
  local function set(list)
    local t = {}
    for _, n in ipairs(list) do t[n] = true end
    return t
  end
  -- (leftovers: notes that end before the next chord proper begins / start after the last one ended)
  local nxt, nxt0
  for i = #merged, 1, -1 do
    local chord = merged[i]
    if chord.keep then
      nxt, nxt0 = chord, chord.s
    elseif nxt and chord.e >= nxt.s - TICK then
      local members, ok = set(nxt.notes), true
      for _, n in ipairs(chord.notes) do
        if n.qe > chord.e and not members[n] and n.qe > nxt0 + TICK then
          ok = false
          break
        end
      end
      if ok then nxt.s, chord.absorbed = chord.s, true else nxt = nil end
    else nxt = nil end
  end
  local prev, prev0
  for _, chord in ipairs(merged) do
    if chord.keep then
      prev, prev0 = chord, chord.e
    elseif not chord.absorbed and prev and chord.s <= prev.e + TICK then
      local members, ok = set(prev.notes), true
      for _, n in ipairs(chord.notes) do
        if n.qs < chord.s and not members[n] and n.qs < prev0 - TICK then
          ok = false
          break
        end
      end
      if ok then prev.e, chord.absorbed = chord.e, true else prev = nil end
    elseif not chord.absorbed then prev = nil end
  end
  local out = {}
  for _, c in ipairs(merged) do
    if c.keep then out[#out + 1] = c end
  end
  return out
end

-- the inversions the chord type has: one fewer than its notes (a triad two, a 7th three; power: root,
-- fifth, octave)
function PR.chord_inv_max()
  local ty = cfg.chord_type
  return #(PR.CHORD_STEPS[ty] or PR.CHORD_STEPS[6]) + ((ty == 6 or not PR.CHORD_STEPS[ty]) and 1 or 0) - 1
end
function PR.chord_inv_step(d)
  cfg.chord_inv = clamp(cfg.chord_inv + d, 0, PR.chord_inv_max())
  save_cfg("chord_inv")
end

-- chord panel: the chord on a scale degree (1..7), with type, inversion and octave
PR.CHORD_TYPES = { "Triad", "7th", "9th", "sus2", "sus4", "Power" }
-- each type's notes, as scale steps from the degree
PR.CHORD_STEPS = { { 0, 2, 4 }, { 0, 2, 4, 6 }, { 0, 2, 4, 6, 8 }, { 0, 1, 4 }, { 0, 3, 4 }, { 0, 4 } }
function PR.degree_chord(deg)
  local sc = PR.scale()
  local n = #sc
  local function note(k)    -- k-th scale step from the degree (0 = root), wrapping into octaves
    local index = deg - 1 + k
    return sc[index % n + 1] + 12 * floor(index / n)
  end
  local ty = cfg.chord_type
  local steps = PR.CHORD_STEPS[ty] or PR.CHORD_STEPS[6]
  local base = 12 * (cfg.chord_oct + 1) + cfg.root
  local pitches = {}
  for _, k in ipairs(steps) do pitches[#pitches + 1] = base + note(k) end
  if ty == 6 then pitches[#pitches + 1] = pitches[1] + 12 end
  -- inversions: move the lowest note up an octave, inv times
  for _ = 1, min(cfg.chord_inv, #pitches - 1) do
    table.sort(pitches)
    pitches[1] = pitches[1] + 12
  end
  table.sort(pitches)
  local fake = {}
  for _, p in ipairs(pitches) do fake[#fake + 1] = { pitch = p, s = 0, e = 1 } end
  local c = PR.build_chord(fake)
  return pitches, c and c.name or ""
end

-- roman numeral of a degree (upper = major / lower = minor, o = diminished, + = augmented)
function PR.degree_label(deg)
  local sc = PR.scale()
  if #sc < 7 then return tostring(deg) end
  local romans = { "I", "II", "III", "IV", "V", "VI", "VII" }
  local function st(k)
    local index = deg - 1 + k
    return sc[index % 7 + 1] + 12 * floor(index / 7)
  end
  local third, fifth = st(2) - st(0), st(4) - st(0)
  local s = romans[deg]
  if third == 3 then s = s:lower() end
  if fifth == 6 then s = s .. "°" elseif fifth == 8 then s = s .. "+" end
  return s
end

---------------------------------------------------------------------------
-- Grid and time
---------------------------------------------------------------------------

-- the grid in QN: fixed, or adaptive to the zoom.
-- Adaptive grid, after FeedTheCat's "Adaptive grid" (FTC Tools, MIT license, Ilias-Timon Poulakis): the
-- grid is the coarsest power-of-two division of a bar whose lines are still at least `spacing` pixels
-- apart; spacing = REAPER's minimum grid spacing (Preferences, "projgridmin", 8 px by default) x the width
-- + 1 px per line,
-- or a custom number of pixels
PR.ADAPT_NAMES = { "Narrowest", "Narrow", "Medium", "Wide", "Widest" }
function PR.adapt_spacing()
  if not PR.gridmin then
    local ok, v = false, nil
    if r.get_config_var_string then ok, v = r.get_config_var_string("projgridmin") end
    PR.gridmin = (ok and tonumber(v)) or 8
  end
  local m = cfg.grid_adapt
  if m == -1 then return px(cfg.grid_custom) + 1 end
  m = clamp(floor(m or 2), 1, 5)
  -- (each width doubles the spacing: one step = one grid level, so ctrl+1 / ctrl+2 always change the grid)
  local k = 2 ^ (m - 1)
  return px(PR.gridmin * k + k)
end
function PR.grid_qn()
  local grid_len = cfg.grid
  if grid_len <= 0 then
    -- (the bar from the time signature at the view's start; kept while zoom, width and bar stay the same)
    local number, den = r.TimeMap_GetTimeSigAtTime(0, r.TimeMap2_QNToTime(0, PR.qn0 or 0))
    local bar = (number and den and number > 0 and den > 0) and (number * 4 / den) or 4
    local spacing = PR.adapt_spacing()
    local key = bar .. ":" .. PR.zoom .. ":" .. spacing
    if PR.ag_key ~= key then
      local divs = 2 ^ floor(math.log(math.max(bar * PR.zoom / spacing, 1e-6), 2))
      PR.ag_key, PR.ag_g = key, clamp(bar / divs, 1 / 128, 64)
    end
    grid_len = PR.ag_g
  end
  if cfg.grid_type == "triplet" then
    grid_len = grid_len * 2 / 3
  elseif cfg.grid_type == "dotted" then
    grid_len = grid_len * 1.5
  end
  return grid_len
end
function PR.snap(qn, force)
  if not cfg.snap and not force then return qn end
  local grid = PR.grid_qn()
  if cfg.grid_type ~= "swing" then return floor(qn / grid + 0.5) * grid end
  local k0 = floor(qn / grid)
  local best, bd
  for k = k0 - 1, k0 + 2 do
    local grid_qn = PR.grid_pos(k, grid)
    if not bd or abs(grid_qn - qn) < bd then best, bd = grid_qn, abs(grid_qn - qn) end
  end
  return best
end
function PR.snap_floor(qn)
  if not cfg.snap then return qn end
  local grid = PR.grid_qn()
  if cfg.grid_type ~= "swing" then return floor(qn / grid + 1e-9) * grid end
  local k0 = floor(qn / grid)
  local best = PR.grid_pos(k0 - 1, grid)
  for k = k0 - 1, k0 + 1 do
    local grid_qn = PR.grid_pos(k, grid)
    if grid_qn <= qn + 1e-9 then best = grid_qn end
  end
  return best
end

---------------------------------------------------------------------------
-- Lanes: velocity, CCs, pitch bend, channel pressure; MPE expression of the selected note
---------------------------------------------------------------------------

PR.CC_NAMES = { [1] = "Mod Wheel", [2] = "Breath", [4] = "Foot", [7] = "Volume", [10] = "Pan", [11] = "Expression",
  [64] = "Sustain", [71] = "Resonance", [74] = "Brightness / Slide" }

function PR.lane(key)
  if key == "vel" then return { key = key, name = "Velocity", short = "Vel", lo = 1, hi = 127, vel = true } end
  if key == "pb" then return { key = key, name = "Pitch Bend", short = "PB", msg = 0xE0, lo = -8192, hi = 8191, mid = 0 } end
  if key == "cp" then return { key = key, name = "Channel Pressure", short = "Press", msg = 0xD0, lo = 0, hi = 127 } end
  if key == "mpe_pb" then return { key = key, name = "Note Pitch (MPE)", short = "Pitch", msg = 0xE0, lo = -8192, hi = 8191, mid = 0, mpe = true } end
  if key == "mpe_slide" then return { key = key, name = "Note Slide (MPE)", short = "Slide", msg = 0xB0, cc = 74, lo = 0, hi = 127, mpe = true } end
  if key == "mpe_press" then return { key = key, name = "Note Pressure (MPE)", short = "Press", msg = 0xD0, lo = 0, hi = 127, mpe = true } end
  local n = tonumber((key or ""):match("^cc:(%d+)$"))
  if n then return { key = key, name = "CC " .. n .. (PR.CC_NAMES[n] and (" " .. PR.CC_NAMES[n]) or ""), short = "CC " .. n, msg = 0xB0, cc = n, lo = 0, hi = 127 } end
end

function PR.lane_keys()
  local keys = {}
  for k in (cfg.lanes .. ","):gmatch("([^,]*),") do
    if k ~= "" and PR.lane(k) then keys[#keys + 1] = k end
  end
  -- MPE: the selected note's expression lanes replace pitch bend / pressure lanes
  if cfg.mpe then
    local have = {}
    for _, k in ipairs(keys) do have[k] = true end
    for _, k in ipairs({ "mpe_pb", "mpe_slide", "mpe_press" }) do
      if not have[k] and not (cfg.mpe_hidden .. ","):find(k .. ",", 1, true) then keys[#keys + 1] = k end
    end
  end
  return keys
end

-- a lane out of cfg.lanes (its first entry, when it is in there twice)
function PR.remove_lane(key)
  local keys, removed = {}, false
  for k in (cfg.lanes .. ","):gmatch("([^,]*),") do
    if k ~= "" and (k ~= key or removed) then
      keys[#keys + 1] = k
    elseif k == key then
      removed = true
    end
  end
  cfg.lanes = table.concat(keys, ",")
  save_cfg("lanes")
end

-- value of an event in a lane (nil = not in this lane)
function PR.ev_val(L, ev, ch)
  if L.vel then return nil end
  if ev.msg ~= L.msg then return nil end
  if ch and ev.ch ~= ch then return nil end
  if L.cc and ev.m2 ~= L.cc then return nil end
  if L.msg == 0xE0 then return (ev.m3 * 128 + ev.m2) - 8192 end
  if L.msg == 0xD0 then return ev.m2 end
  return ev.m3
end

-- a pitch lane's bend range in semitones (nil: not a pitch lane), and its values in semitones
function PR.lane_semis(L)
  if L.key == "pb" then return cfg.pb_range end
  if L.key == "mpe_pb" then return cfg.mpe_pb end
end
function PR.semi_raw(L, st) return st / PR.lane_semis(L) * (st >= 0 and 8191 or 8192) end
-- a pitch, in semitones, as an edit sets it: whole semitones while they lock ("Lock st", on by default),
-- free with Shift, Alt or Ctrl held -- in the lanes and on the roll alike
function PR.pitch_st(st)
  if cfg.pb_snap and not (M.shift or M.alt or M.ctrl) then return floor(st + 0.5) end
  return st
end
function PR.raw_semi(L, v) return v / (v >= 0 and 8191 or 8192) * PR.lane_semis(L) end

-- the note whose expression the MPE lanes show
function PR.mpe_note()
  for _, n in ipairs(PR.notes) do
    if n.sel then return n end
  end
end

function PR.insert_ev(L, ppq, v, ch)
  v = floor(clamp(v, L.lo, L.hi) + 0.5)
  if L.msg == 0xE0 then
    local u = v + 8192
    r.MIDI_InsertCC(PR.take, false, false, ppq, 0xE0, ch, u & 127, (u >> 7) & 127)
  elseif L.msg == 0xD0 then
    r.MIDI_InsertCC(PR.take, false, false, ppq, 0xD0, ch, v, 0)
  else
    r.MIDI_InsertCC(PR.take, false, false, ppq, 0xB0, ch, L.cc, v)
  end
end

-- draw a lane: events in qa..qb are replaced by the line from (qa, va) to (qb, vb)
function PR.draw_line(L, qa, va, qb, vb, ch)
  if not PR.take then return end
  if qb < qa then qa, qb, va, vb = qb, qa, vb, va end
  local pa, pb = PR.ppq_of(qa), PR.ppq_of(qb)
  -- remove what is there
  for k = #PR.ccs, 1, -1 do
    local ev = PR.ccs[k]
    if ev.ppq >= pa - 0.5 and ev.ppq <= pb + 0.5 and PR.ev_val(L, ev, ch) then r.MIDI_DeleteCC(PR.take, ev.i) end
  end
  -- one point per grid step (at least every 1/32), and the end point
  local step = min(PR.grid_qn(), 0.125)
  local q = qa
  while q < qb - 1e-6 do
    local t = (qb > qa) and (q - qa) / (qb - qa) or 0
    PR.insert_ev(L, PR.ppq_of(q), va + (vb - va) * t, ch)
    q = q + step
  end
  PR.insert_ev(L, pb, vb, ch)
  r.MIDI_Sort(PR.take)
  PR.reload_ccs()
  -- the drawn points (and the one before them) join with lines.
  local shape = PR.default_shape(L)
  if shape ~= 0 then
    local prev
    for _, ev in ipairs(PR.ccs) do
      if PR.ev_val(L, ev, ch) then
        if ev.ppq >= pa - 0.5 and ev.ppq <= pb + 0.5 then
          if prev and (prev.shape or 0) == 0 then PR.set_shape(prev, shape) end
          if ev.shape ~= shape then PR.set_shape(ev, shape) end
          prev = nil
        elseif ev.ppq < pa then prev = ev end
      end
    end
  end
end

---------------------------------------------------------------------------
-- Note edits
---------------------------------------------------------------------------

function PR.sel_notes()
  local t = {}
  for _, n in ipairs(PR.notes) do
    if n.sel then t[#t + 1] = n end
  end
  return t
end

function PR.cursor_to_selected()
  if not (cfg.hide_cursor_on_notes and PR.hide_edit_cursor) then
    PR.hide_new_qn, PR.cursor_put = nil, nil
    return
  end
  -- moved by anything else since it was put here (a click in the arrange view, a REAPER action): it
  -- stays there -- put back every frame, it snapped back at once
  local now = r.GetCursorPosition()
  if PR.cursor_put and abs(now - PR.cursor_put) > 1e-6 then
    PR.hide_edit_cursor, PR.hide_new_qn, PR.cursor_put = nil, nil, nil
    return
  end
  local first = PR.hide_new_qn or math.huge
  PR.hide_new_qn = nil
  for _, n in ipairs(PR.notes) do
    if n.sel then first = min(first, n.qs) end
  end
  if first == math.huge then
    PR.hide_edit_cursor, PR.cursor_put = nil, nil
    return
  end
  local at = r.TimeMap2_QNToTime(0, first)
  if abs(now - at) > 1e-6 then r.SetEditCurPos(at, false, false) end
  PR.cursor_put = r.GetCursorPosition()
end

function PR.set_sel(n, on)
  n.sel = on
  r.MIDI_SetNote((n.tk or PR.take), n.i, on, nil, nil, nil, nil, nil, nil, true)
  if n.written then n.written.sel = on end
end

function PR.select_only(list)
  local want = {}
  for _, n in ipairs(list or {}) do want[n] = true end
  for _, n in ipairs(PR.notes) do
    if (n.sel or false) ~= (want[n] or false) then PR.set_sel(n, want[n] or false) end
  end
end

-- MPE: each new note on its own member channel (2..16), round robin, skipping busy ones
function PR.mpe_channel(qs, qe)
  for _ = 1, 15 do
    local ch = PR.mpe_next
    PR.mpe_next = PR.mpe_next % 15 + 1
    local busy = ch == cfg.chan          -- (never the master channel)
    for _, n in ipairs(PR.notes) do
      if busy then break end
      if n.ch == ch and n.qs < qe and n.qe > qs then busy = true end
    end
    if not busy then return ch end
  end
  return PR.mpe_next
end

function PR.insert_midi_note(tk, selected, mute, start_ppq, ep, ch, pitch, vel, no_sort)
  local ok = r.MIDI_InsertNote(tk, selected, mute, start_ppq, ep, ch, pitch, vel, no_sort)
  if ok ~= false and selected and cfg.hide_cursor_on_notes then
    PR.hide_edit_cursor = true
    PR.hide_new_qn = min(PR.hide_new_qn or math.huge, r.MIDI_GetProjQNFromPPQPos(tk, start_ppq))
  end
  return ok
end

function PR.insert_note(pitch, qs, qe, vel, ch)
  if not PR.take then return end
  ch = ch or (cfg.mpe and PR.mpe_channel(qs, qe) or cfg.chan)
  PR.insert_midi_note(PR.take, true, false, PR.ppq_of(qs), PR.ppq_of(qe), ch, clamp(pitch, 0, 127), clamp(vel or 100, 1, 127), true)
end

-- keep_expr: the notes are made over (join, arpeggiate), their expression stays where it is
function PR.delete_notes(list, keep_expr)
  if not keep_expr then PR.mpe_drop(list) end
  table.sort(list, function(a, b) return a.i > b.i end)
  for _, n in ipairs(list) do r.MIDI_DeleteNote((n.tk or PR.take), n.i) end
end
function PR.delete_ccs(list)
  table.sort(list, function(a, b) return a.i > b.i end)
  for _, ev in ipairs(list) do r.MIDI_DeleteCC(PR.take, ev.i) end
end

-- ctrl+D : the selected notes - or, with none selected, the notes in the time selection - again
-- right after it; the time selection moves onto the copy (press again: the next copy, and so on)
function PR.duplicate()
  local sel = PR.sel_notes()
  local t0, t1 = r.GetSet_LoopTimeRange(false, false, 0, 0, false)
  local ts, te
  if t1 > t0 then ts, te = r.TimeMap2_timeToQN(0, t0), r.TimeMap2_timeToQN(0, t1) end
  local has_ts = ts and te and te > ts + 1e-6
  if #sel == 0 and has_ts then
    for _, n in ipairs(PR.notes) do
      if not n.hidden and n.qs >= ts - 1e-6 and n.qs < te - 1e-6 then sel[#sel + 1] = n end
    end
  end
  if #sel == 0 then return end
  local qs, qe = math.huge, -math.huge
  for _, n in ipairs(sel) do qs, qe = min(qs, n.qs), max(qe, n.qe) end
  local a, b
  if has_ts and ts <= qs + 1e-6 and te >= qs + 1e-6 then
    a, b = ts, te                         -- the time selection holds the notes: it is what repeats
  else
    local len = PR.snap(qe - qs, true)
    if len <= 0 then len = qe - qs end
    a, b = qs, qs + len
  end
  local len = b - a
  PR.select_only({})
  for _, n in ipairs(sel) do
    -- (MPE: on a channel of its own, with the note's expression)
    local ch = cfg.mpe and PR.mpe_channel(n.qs + len, n.qe + len) or n.ch
    local expr = PR.mpe_expr(n)
    PR.insert_note(n.pitch, n.qs + len, n.qe + len, n.vel, ch)
    PR.mpe_put(PR.take, ch, n.qs + len, expr)
  end
  local before = { PR.time_now() }
  PR.commit("duplicate notes")
  PR.set_time(a + len, b + len)
  PR.ts_record("Piano roll: duplicate notes", before, { a + len, b + len })
end

-- an edit that moved the time selection: remember both, so undo / redo move it back / forward.
-- REAPER does not undo selection alone.
-- Full note keys distinguish split pieces.
function PR.sel_note_key(tk, mute, start_ppq, ep, ch, pitch, vel)
  return table.concat({ tostring(tk), ch, pitch, floor(start_ppq + 0.5), floor(ep + 0.5), vel, mute and 1 or 0 }, ":")
end
-- The selection, as keys of the selected notes ("<note key>:<n>": the n-th of equal notes), and the takes'
-- notes whatever their selection (a layout, for PR.same_layout). Taken at every click and key, so it reads
-- the notes as numbers and makes keys only for the selected ones: equal notes share a start, so in a take
-- sorted by start the equal ones before a note are in its run of that start. (A take out of order: every
-- note keyed, as before.)
function PR.sel_snapshot(takes)
  local selected, layout = {}, {}
  for _, take in ipairs(takes) do
    if r.ValidatePtr2(0, take, "MediaItem_Take*") then
      local ats, keys, chosen = {}, {}, {}
      local run, sorted = 1, true
      local _, note_count = r.MIDI_CountEvts(take)
      for i = 0, note_count - 1 do
        local ok, sel, mute, start_ppq, end_ppq, ch, pitch, vel = r.MIDI_GetNote(take, i)
        if ok then
          local at, key = PR.note_event_key(ch, pitch, start_ppq, end_ppq, vel, false, mute)
          local k = #ats + 1
          if k > 1 and at ~= ats[k - 1] then
            if at < ats[k - 1] then sorted = false end
            run = k
          end
          ats[k], keys[k] = at, key
          if sel and sorted then
            local copy = 1
            for j = run, k - 1 do
              if keys[j] == key then copy = copy + 1 end
            end
            chosen[#chosen + 1] = PR.sel_note_key(take, mute, start_ppq, end_ppq, ch, pitch, vel) .. ":" .. copy
          end
        end
      end
      if sorted then
        for _, key in ipairs(chosen) do selected[key] = true end
      else
        local copies = {}
        for i = 0, note_count - 1 do
          local ok, sel, mute, start_ppq, end_ppq, ch, pitch, vel = r.MIDI_GetNote(take, i)
          if ok then
            local base = PR.sel_note_key(take, mute, start_ppq, end_ppq, ch, pitch, vel)
            copies[base] = (copies[base] or 0) + 1
            if sel then selected[base .. ":" .. copies[base]] = true end
          end
        end
      end
      layout[#layout + 1] = { tk = take, ats = ats, keys = keys }
    end
  end
  return selected, layout
end
-- whether two layouts hold the same notes, whatever their selection and order (an undo / redo is
-- followed by its selection only when the notes are back as they were)
function PR.same_layout(a, b)
  if not (a and b) then return false end
  local count, left = {}, 0
  for _, entry in ipairs(a) do
    local per_key = count[entry.tk]
    if not per_key then
      per_key = {}
      count[entry.tk] = per_key
    end
    for i = 1, #entry.ats do
      local by = per_key[entry.ats[i]]
      if not by then
        by = {}
        per_key[entry.ats[i]] = by
      end
      by[entry.keys[i]] = (by[entry.keys[i]] or 0) + 1
      left = left + 1
    end
  end
  for _, entry in ipairs(b) do
    local per_key = count[entry.tk]
    for i = 1, #entry.ats do
      local by = per_key and per_key[entry.ats[i]]
      local m = by and by[entry.keys[i]]
      if not m or m == 0 then return false end
      by[entry.keys[i]], left = m - 1, left - 1
    end
  end
  return left == 0
end
function PR.sel_takes()
  local t = { PR.take }
  for _, tk in ipairs(PR.multi_takes or {}) do
    if tk ~= PR.take then t[#t + 1] = tk end
  end
  return t
end
function PR.sel_record(desc)
  local takes = PR.sel_takes()
  local after, after_layout = PR.sel_snapshot(takes)
  PR.sel_hist = PR.sel_hist or {}
  table.insert(PR.sel_hist, { desc = desc, before = PR.sel_before or {}, after = after,
    before_layout = PR.sel_before_layout, after_layout = after_layout, takes = takes })
  if #PR.sel_hist > 100 then table.remove(PR.sel_hist, 1) end
  PR.sel_redo = {}
  PR.sel_psc = r.GetProjectStateChangeCount(0)
end
function PR.sel_apply(keys, takes)
  for _, take in ipairs(takes) do
    if r.ValidatePtr2(0, take, "MediaItem_Take*") then
      local copies = {}
      local _, note_count = r.MIDI_CountEvts(take)
      for i = 0, note_count - 1 do
        local ok, sel, mute, start_ppq, end_ppq, ch, pitch, vel = r.MIDI_GetNote(take, i)
        if ok then
          local base = PR.sel_note_key(take, mute, start_ppq, end_ppq, ch, pitch, vel)
          copies[base] = (copies[base] or 0) + 1
          local want = keys[base .. ":" .. copies[base]] or false
          if want ~= sel then r.MIDI_SetNote(take, i, want, nil, nil, nil, nil, nil, nil, true) end
        end
      end
      r.MIDI_Sort(take)
    end
  end
  PR.hash = nil
  PR.load(true)
end
-- another project (tab, or one opened in its place): the remembered steps were made there - forgotten,
-- so an undo step of the same name here can't bring back their selection / time selection
function PR.hist_check()
  local proj, fn = r.EnumProjects(-1, "")
  local key = tostring(proj) .. "|" .. (fn or "")
  if key == PR.hist_proj then return end
  PR.hist_proj = key
  PR.sel_hist, PR.sel_redo, PR.ts_hist, PR.ts_redo = nil, nil, nil, nil
end
function PR.sel_follow_undo()
  local h = PR.sel_hist
  if not h then return end
  local psc = r.GetProjectStateChangeCount(0)
  if psc == PR.sel_psc then return end
  PR.sel_psc = psc
  local top = h[#h]
  local redo = r.Undo_CanRedo2(0)
  if top and type(redo) == "string" and redo == top.desc
    and top.before_layout and PR.same_layout(select(2, PR.sel_snapshot(top.takes)), top.before_layout) then
    table.insert(PR.sel_redo, table.remove(h))
    PR.sel_apply(top.before, top.takes)
    PR.sel_psc = r.GetProjectStateChangeCount(0)
    return
  end
  local nx = PR.sel_redo and PR.sel_redo[#PR.sel_redo]
  local undo = r.Undo_CanUndo2(0)
  if nx and type(undo) == "string" and undo == nx.desc
    and nx.after_layout and PR.same_layout(select(2, PR.sel_snapshot(nx.takes)), nx.after_layout) then
    table.insert(h, table.remove(PR.sel_redo))
    PR.sel_apply(nx.after, nx.takes)
    PR.sel_psc = r.GetProjectStateChangeCount(0)
  end
end

function PR.ts_record(desc, before, after)
  before, after = before or {}, after or {}
  local same = before[1] and after[1] and math.abs(before[1] - after[1]) < 1e-6 and math.abs(before[2] - after[2]) < 1e-6
  if same or not after[1] then return end
  PR.ts_hist = PR.ts_hist or {}
  table.insert(PR.ts_hist, { desc = desc, before = before, after = after })
  if #PR.ts_hist > 50 then table.remove(PR.ts_hist, 1) end
  PR.ts_redo = {}
end

-- the time selection now (QN), or nothing
function PR.time_now()
  local t0, t1 = r.GetSet_LoopTimeRange(false, false, 0, 0, false)
  if t1 <= t0 then return nil end
  return r.TimeMap2_timeToQN(0, t0), r.TimeMap2_timeToQN(0, t1)
end
-- undo / redo of a step that moved the time selection (ctrl+D): it moves back / forward with it
function PR.ts_follow_undo()
  local h, rd = PR.ts_hist, PR.ts_redo
  if not h then return end
  -- (one step per real undo / redo: two edits with the same name must not both be taken back by one undo;
  -- our own time selection change below doesn't count as one)
  local psc = r.GetProjectStateChangeCount(0)
  if psc == PR.ts_psc then return end
  PR.ts_psc = psc
  local function same(a, b1, b2) return a and b1 and math.abs(a - b1) < 1e-4 and math.abs((select(2, PR.time_now()) or 0) - b2) < 1e-4 end
  local top = h[#h]
  if top then
    local redo = r.Undo_CanRedo2(0)
    local now_time = PR.time_now()
    if type(redo) == "string" and redo == top.desc and same(now_time, top.after[1], top.after[2]) then
      if top.before[1] then PR.set_time(top.before[1], top.before[2]) else PR.set_time(0, 0) end
      table.insert(rd, table.remove(h))
      PR.ts_psc = r.GetProjectStateChangeCount(0)
      return
    end
  end
  local nx = rd and rd[#rd]
  if nx then
    local undo = r.Undo_CanUndo2(0)
    local now_time = PR.time_now()
    local b = nx.before
    local at_before = (b[1] == nil and now_time == nil) or (b[1] and now_time and same(now_time, b[1], b[2]))
    if type(undo) == "string" and undo == nx.desc and at_before then
      PR.set_time(nx.after[1], nx.after[2])
      table.insert(h, table.remove(rd))
      PR.ts_psc = r.GetProjectStateChangeCount(0)
    end
  end
end

function PR.copy()
  local sel = PR.sel_notes()
  if #sel == 0 then return end
  local qs = math.huge
  for _, n in ipairs(sel) do qs = min(qs, n.qs) end
  PR.clip = {}
  for _, n in ipairs(sel) do
    PR.clip[#PR.clip + 1] = { pitch = n.pitch, ds = n.qs - qs, de = n.qe - qs, vel = n.vel, ch = n.ch, expr = PR.mpe_expr(n) }
  end
end

-- paste at the edit cursor
function PR.paste()
  if not PR.clip or not PR.take then return end
  local at = PR.snap(r.TimeMap2_timeToQN(0, r.GetCursorPosition()))
  PR.select_only({})
  for _, c in ipairs(PR.clip) do
    local ch = cfg.mpe and PR.mpe_channel(at + c.ds, at + c.de) or c.ch
    PR.insert_note(c.pitch, at + c.ds, at + c.de, c.vel, ch)
    if cfg.mpe then PR.mpe_put(PR.take, ch, at + c.ds, c.expr) end
  end
  PR.commit("paste notes")
end

-- the quantize grid : the current grid, a length, or a length and its triplet
PR.Q_GRIDS = { { "grid", "Current grid" }, { "swing", "Swing (current grid)" }, { "1", "1/4" }, { "0.5", "1/8" }, { "0.5t", "1/8T" }, { "0.5+t", "1/8 + 1/8T" },
  { "0.25", "1/16" }, { "0.25t", "1/16T" }, { "0.25+t", "1/16 + 1/16T" }, { "0.125", "1/32" } }
function PR.q_snap(q, kind)
  kind = kind or cfg.q_grid
  if kind == "grid" then return PR.snap(q, true), PR.grid_qn() end
  if kind == "swing" then
    local grid, best, bd = PR.grid_qn()
    for k = floor(q / grid) - 1, floor(q / grid) + 2 do
      local at = PR.grid_pos(k, grid, "swing")
      if not bd or abs(at - q) < bd then best, bd = at, abs(at - q) end
    end
    return best, grid
  end
  local base, suffix = tostring(kind):match("^([%d%.]+)(.*)$")
  base = tonumber(base) or 0.25
  local function to(g) return floor(q / g + 0.5) * g end
  if suffix == "t" then return to(base * 2 / 3), base * 2 / 3 end
  if suffix == "+t" then
    local a, b = to(base), to(base * 2 / 3)
    return (abs(a - q) <= abs(b - q)) and a or b, base * 2 / 3
  end
  return to(base), base
end

-- quantize (ctrl+U: with the settings of ctrl+shift+U): starts and / or ends to the grid by the amount,
-- Humanize, both kinds: notes at the same start and pitch in edited clips get one random
-- offset when cfg.hz_same (within 0.01 quarter notes); different chord pitches stay independent.
-- With cfg.hz_keep a group's timing offset is
-- held so every note in it still starts at or after its clip's start and ends by its end (the tightest
-- note decides, so the group stays together; a note already outside isn't pushed further out).
-- starts(n): a note's start before the offset; -> { [note] = group }, groups = { { notes } }
function PR.hz_groups(list, starts)
  local order = {}
  for _, n in ipairs(list) do order[#order + 1] = n end
  table.sort(order, function(a, b) return starts(a) < starts(b) end)
  local of, groups, anchor, pitches = {}, {}, nil, {}
  for _, n in ipairs(order) do
    if not anchor or starts(n) - anchor > 0.01 then anchor, pitches = starts(n), {} end
    -- A unison in another edited clip shares the change. Different pitches in a
    -- chord retain their own timing and velocity variation.
    local group = cfg.hz_same and pitches[n.pitch] or nil
    if not group then
      group = {}
      groups[#groups + 1] = group
      pitches[n.pitch] = group
    end
    group[#group + 1] = n
    of[n] = group
  end
  return of, groups
end
-- the timing offsets a group of notes can take and stay in their clips: lo .. hi (qn); qs/qe(n): before
function PR.hz_room(group, qs, qe)
  local lo, hi = -math.huge, math.huge
  if not cfg.hz_keep then return lo, hi end
  for _, n in ipairs(group) do
    local it = n.tk and r.GetMediaItemTake_Item(n.tk) or PR.item
    if it then
      local pos = r.GetMediaItemInfo_Value(it, "D_POSITION")
      local cs, ce = r.TimeMap2_timeToQN(0, pos), r.TimeMap2_timeToQN(0, pos + r.GetMediaItemInfo_Value(it, "D_LENGTH"))
      lo = max(lo, min(0, cs - qs(n)))
      hi = min(hi, max(0, ce - qe(n)))
    end
  end
  if lo > hi then return 0, 0 end
  return lo, hi
end

-- then humanize (timing in % of the grid, velocity +/-)
function PR.quantize(strength)
  local amt = strength or (cfg.q_amount / 100)
  local list = PR.sel_notes()
  if #list == 0 then
    for _, n in ipairs(PR.notes) do
      if not n.hidden then list[#list + 1] = n end
    end
  end
  local edits = {}
  for _, n in ipairs(list) do
    local ns, ne = n.qs, n.qe
    local _, grid = PR.q_snap(n.qs)
    if cfg.q_start then ns = n.qs + (PR.q_snap(n.qs) - n.qs) * amt end
    if cfg.q_end then
      ne = n.qe + (PR.q_snap(n.qe) - n.qe) * amt
    else ne = n.qe + (ns - n.qs) end              -- (only the start: the note keeps its length)
    if ne <= ns + 1 / 128 then ne = ns + max(1 / 128, grid * 0.25) end
    edits[n] = { qs = ns, qe = ne, vel = n.vel, g = grid }
  end
  if cfg.h_time > 0 or cfg.h_vel > 0 then
    local _, groups = PR.hz_groups(list, function(n) return n.qs end)
    for _, grp in ipairs(groups) do
      local e1 = edits[grp[1]]
      local offset = cfg.h_time > 0 and (math.random() * 2 - 1) * cfg.h_time / 100 * e1.g or 0
      local lo, hi = PR.hz_room(grp, function(n) return edits[n].qs end, function(n) return edits[n].qe end)
      offset = clamp(offset, lo, hi)
      local dv = cfg.h_vel > 0 and (math.random() * 2 - 1) * cfg.h_vel or 0
      for _, n in ipairs(grp) do
        local e = edits[n]
        e.qs, e.qe = e.qs + offset, e.qe + offset
        if cfg.h_vel > 0 then e.vel = clamp(floor(n.vel + dv + 0.5), 1, 127) end
      end
    end
  end
  for _, edit in pairs(edits) do edit.g = nil end
  PR.write_edits(edits)
  PR.commit((cfg.h_time > 0 or cfg.h_vel > 0) and "quantize + humanize" or "quantize")
end

-- each selected note lasts until the next one starts, the last until the end of the clip
function PR.legato()
  -- each selected note reaches the start of the next later (shown) note, selected or not;
  -- with several selected notes, only the selection counts.
  local list = PR.sel_notes()
  local pool = list
  if #list <= 1 then
    pool = {}
    for _, n in ipairs(PR.notes) do
      if not n.hidden then pool[#pool + 1] = n end
    end
  end
  local edits = {}
  for _, n in ipairs(list) do
    local nq
    for _, m in ipairs(pool) do
      if m.qs > n.qs + 1e-6 and (not nq or m.qs < nq) then nq = m.qs end
    end
    -- the last one: to the end of its clip (multi-edit: its own clip); a looped clip's loop, not the
    -- item's end (past the source, the note would make the loop as long as the item)
    local tk = n.tk or PR.take
    local it = not nq and tk and r.GetMediaItemTake_Item(tk)
    if it then
      local pos = r.GetMediaItemInfo_Value(it, "D_POSITION")
      nq = r.TimeMap2_timeToQN(0, pos + r.GetMediaItemInfo_Value(it, "D_LENGTH"))
      local slen, in_qn = r.GetMediaSourceLength(r.GetMediaItemTake_Source(tk))
      if r.GetMediaItemInfo_Value(it, "B_LOOPSRC") == 1 and in_qn then
        local q0 = r.TimeMap2_timeToQN(0, pos)
        local tpq = (r.MIDI_GetPPQPosFromProjQN(tk, q0 + 1) - r.MIDI_GetPPQPosFromProjQN(tk, q0)) / r.GetMediaItemTakeInfo_Value(tk, "D_PLAYRATE")
        nq = min(nq, r.MIDI_GetProjQNFromPPQPos(tk, slen * tpq))
      end
    end
    if nq and nq > n.qs + 1e-6 then edits[n] = { qe = nq } end
  end
  PR.write_edits(edits)
  PR.commit("legato")
end

function PR.transpose(semis)
  local sel = PR.sel_notes()
  local edits = {}
  for _, n in ipairs(sel) do edits[n] = { pitch = clamp(n.pitch + semis, 0, 127) } end
  -- (a pitch written onto an overlapping note of that pitch is paired up anew by REAPER at once - the
  -- notes merge or vanish: the safe write makes room first)
  PR.write_edits(edits)
  PR.commit("transpose")
  -- the notes are heard where they went (arrow up / down, shift: an octave), like a drag to another pitch
  local k, heard = 0, {}
  for _, n in ipairs(sel) do
    if k >= 8 then break end
    if not heard[n.ch * 128 + n.pitch] then
      heard[n.ch * 128 + n.pitch] = true
      PR.audition(n.pitch, n.vel, n.ch, k > 0)
      k = k + 1
    end
  end
end

function PR.nudge(qn)
  local edits = {}
  for _, n in ipairs(PR.sel_notes()) do edits[n] = { qs = n.qs + qn, qe = n.qe + qn } end
  PR.write_edits(edits)
  PR.commit("move notes")
end

function PR.toggle_mute()
  local sel = PR.sel_notes()
  if #sel == 0 then return end
  local m = not sel[1].mute
  for _, n in ipairs(sel) do r.MIDI_SetNote((n.tk or PR.take), n.i, nil, m, nil, nil, nil, nil, nil, true) end
  PR.commit(m and "mute notes" or "unmute notes")
end

-- insert a chord (chord panel) at qn; returns the end
function PR.insert_chord(pitches, qn, len, vel)
  PR.select_only({})
  for _, pitch in ipairs(pitches) do PR.insert_note(pitch, qn, qn + len, vel or 100) end
  PR.commit("insert chord")
  return qn + len
end

---------------------------------------------------------------------------
-- Audition: only the edited item's track hears the note. A small helper JSFX at the start of that
-- track's FX chain plays what the piano roll sends it (through gmem); MIDI passes through, nothing
-- needs to be armed, and other armed tracks stay quiet (the virtual keyboard reached all of them).
---------------------------------------------------------------------------

PR.PV_JS = "JS:FX Piano Roll/fxpr_preview"
PR.PV_NAME = "Note Preview (FX Piano Roll)"
PR.pv_slots = {}
PR.pv_added = {}      -- track GUID -> true: the helper was added there (once while Preview is on)

function PR.install_preview()
  local dir = RES .. SEP .. "Effects" .. SEP .. "FX Piano Roll"
  r.RecursiveCreateDirectory(dir, 0)
  local src = [[
desc:Note Preview (FX Piano Roll)
//tags: MIDI utility FX Piano Roll
// Plays the MXS Piano Roll's note previews on this track only (sent through gmem, one slot per
// track). Incoming MIDI passes through; the audio is untouched.
options:gmem=FXPR
slider1:0<0,999,1>-Slot
in_pin:none
out_pin:none
@init
ext_noinit = 1;
base = slider1 * 256; rd = gmem[base];
@slider
base = slider1 * 256; rd = gmem[base];
@block
while (midirecv(ofs, m1, m2, m3)) ( midisend(ofs, m1, m2, m3); );
slider1 >= 1 ? (
  wr = gmem[base];
  wr - rd > 80 ? rd = wr - 80;
  wr < rd ? rd = wr;
  while (rd < wr) (
    i = base + 1 + (rd % 80) * 3;
    midisend(0, gmem[i], gmem[i + 1], gmem[i + 2]);
    rd += 1;
  );
);
]]
  local path = dir .. SEP .. "fxpr_preview"
  local file = io.open(path, "rb")
  local old = file and file:read("*a")
  if file then file:close() end
  if old ~= src then
    file = io.open(path, "wb")
    if file then
      file:write(src)
      file:close()
    end
  end
  -- (gmem_* exist only for scripts: APIExists() doesn't know them - check the functions themselves)
  if r.gmem_attach then r.gmem_attach("FXPR") end
end

-- the helper on a track: made when the track is first edited with Preview on (one undo point), at the start
-- of the chain so the instrument gets it. Removed or undone since: not made again until Preview is switched on again (the preview files
-- play instead) - each click would add an undo point. It must come before the first instrument (its notes
-- go to what follows it): found after one -- an instrument added "first" lands ahead of it -- it is moved to
-- just before that instrument (one undo point), so MIDI effects placed before it stay there.
function PR.preview_slot(tr)
  if not (tr and r.ValidatePtr2(0, tr, "MediaTrack*") and r.gmem_write and r.gmem_read) then return nil end
  local now = r.time_precise()
  local cached = PR.pv_slots[tr]
  if cached and now - cached.t < 2 then return cached.slot end
  local index
  for i = 0, r.TrackFX_GetCount(tr) - 1 do
    local _, name = r.TrackFX_GetFXName(tr, i, "")
    if name:find(PR.PV_NAME, 1, true) then
      index = i
      break
    end
  end
  local guid = r.GetTrackGUID(tr)
  -- the latch is for a helper that was added and then removed or undone: don't
  -- fight that. A failed add never added one, so it must not latch -- it would
  -- leave the track without a helper for the rest of the session.
  if not index and PR.pv_added[guid] then
    PR.pv_slots[tr] = { t = now }
    return nil
  end
  if not index then
    r.Undo_BeginBlock()
    r.PreventUIRefresh(1)
    index = r.TrackFX_AddByName(tr, PR.PV_JS, false, -1000)
    if index and index >= 0 then
      r.TrackFX_Show(tr, index, 2)      -- (never a window for it)
      r.TrackFX_SetParam(tr, index, 0, math.random(1, 999))
    end
    r.PreventUIRefresh(-1)
    r.Undo_EndBlock("Piano roll: note preview helper on the track", -1)
    if not index or index < 0 then
      -- (the JSFX is missing or could not be loaded: try again in a few seconds,
      -- not every frame -- each attempt opens an undo block)
      PR.pv_slots[tr] = { t = now + 4 }
      return nil
    end
    PR.pv_added[guid] = true
  end
  local inst = r.TrackFX_GetInstrument(tr)
  if inst >= 0 and inst < index then
    r.Undo_BeginBlock()
    r.TrackFX_CopyToTrack(tr, index, tr, inst, true)
    r.Undo_EndBlock("Piano roll: note preview helper before the instrument", -1)
    index = inst
  end
  local slot = floor(r.TrackFX_GetParam(tr, index, 0) + 0.5)
  if slot < 1 then
    slot = math.random(1, 999)
    r.TrackFX_SetParam(tr, index, 0, slot)
  end
  PR.pv_slots[tr] = { t = now, slot = slot }
  return slot
end

-- one MIDI message to a track's helper (or, without one, the virtual keyboard)
function PR.pv_send(tr, st, d1, d2)
  local slot = PR.preview_slot(tr)
  if not slot then
    r.StuffMIDIMessage(0, st, d1, d2)
    return
  end
  local base = slot * 256
  local count = floor(r.gmem_read(base) or 0)
  local i = base + 1 + (count % 80) * 3
  r.gmem_write(i, st)
  r.gmem_write(i + 1, d1)
  r.gmem_write(i + 2, d2)
  r.gmem_write(base, count + 1)
end

PR.PV_RING = 0.3      -- a note rings this long after the mouse is let go
PR.PV_MIN = 0.5       -- and sounds at least this long
-- once: a pitch this gesture already holds is left sounding, not started again (a selection reaching one
-- note after another of the same pitch). In any case a pitch is started once a frame: several selected notes
-- of one pitch, started together, each cut the one before to its release, and the releases phased.
function PR.audition(pitch, vel, ch, keep_others, once)
  if not cfg.audition then return end
  ch = ch or cfg.chan
  local key = ch * 128 + pitch
  local tr = PR.track
  if not (tr and r.ValidatePtr2(0, tr, "MediaTrack*")) then return end
  vel = clamp(vel or 100, 1, 127)
  -- live (like REAPER's piano roll): a silent looping preview keeps the track running (armed or not)
  -- and the notes go to it through the helper at the start of its chain, as real note-on / note-off:
  -- the instrument starts and releases them normally (no preview is ever cut off: no clicks)
  if PR.pv_ok() and PR.preview_slot(tr) and PR.keep_alive(tr) then
    local now = r.time_precise()
    local old = PR.preview[key]
    if old and old.live and old.tr == tr and (old.frame == PR.frame or (once and old.hold)) then
      old.t = max(old.t, now + PR.PV_MIN)
      old.hold = old.hold or M.lb or M.rb
      return
    end
    if old and old.live then PR.pv_send(old.tr, 0x80 + ch, pitch, 0) end
    -- dragging a note to another pitch: the pitch before stops (shortly, no click) - a scrub keeps them
    if not keep_others then
      for k, e in pairs(PR.preview) do
        if e.live and e.hold and k ~= key and e.frame ~= PR.frame then
          e.hold = false
          e.t = min(e.t, now + 0.12)
        end
      end
    end
    PR.pv_send(tr, 0x90 + ch, pitch, vel)
    PR.preview[key] = { t = now + PR.PV_MIN, on = now, tr = tr, hold = M.lb or M.rb, live = true, frame = PR.frame }
    PR.live = true
    PR.route("live: real note-on / note-off into the track (helper + keep-alive)")
    return
  end
  PR.live = false
  PR.route(PR.pv_ok() and ("SWS preview files (no helper: " .. (r.gmem_write and "removed, or it couldn't be added - Preview off and on adds it" or "no gmem") .. ")")
    or "REAPER's virtual keyboard (no SWS: the track must be armed + monitored)")
  if PR.pv_ok() then
    -- the notes of one moment are played together (one preview: a new preview cuts the last one);
    -- with the mouse held they sound until it is let go, like in REAPER's piano roll
    PR.pv_batch = PR.pv_batch or {}
    PR.pv_batch[#PR.pv_batch + 1] = { ch = ch, pitch = pitch, vel = vel }
    PR.pv_batch_hold = PR.pv_batch_hold or M.lb or M.rb
    PR.pv_batch_keep = PR.pv_batch_keep or keep_others
    PR.preview[key] = { t = r.time_precise() + 0.4, cf = true }
    return
  end
  local old = PR.preview[key]
  if old and not old.cf and old.frame == PR.frame then return end
  if old and not old.cf then PR.pv_send(old.tr, 0x80 + ch, pitch, 0) end
  PR.pv_send(tr, 0x90 + ch, pitch, vel)
  PR.preview[key] = { t = r.time_precise() + 0.35, tr = tr, frame = PR.frame }
end

function PR.route(txt)
  if PR.route_txt ~= txt then PR.route_txt, PR.route_t = txt, r.time_precise() end
end

function PR.pv_ok()
  return r.APIExists("CF_CreatePreview") and r.APIExists("CF_Preview_SetOutputTrack") and r.APIExists("CF_Preview_Stop")
end

-- a preview as a tiny MIDI file (cached): note-offs for the notes still sounding from the last one,
-- the new notes, their note-offs after dur, then a silent tail. The tail matters: an unarmed track is
-- only processed while a preview feeds it, so a preview that just stopped cut the instrument's
-- release off (clicks); with the tail the release rings out, like in REAPER's piano roll
PR.PV_TAIL = 1.5
PR.pv_src = {}
function PR.pv_dir() return RES .. SEP .. "Data" .. SEP .. "FX Piano Roll preview" end
function PR.pv_file(offs, ons, dur, tail)
  local dir = PR.pv_dir()
  local function key(list, tag)
    local parts = {}
    for _, n in ipairs(list) do
      n.vq = clamp(floor((n.vel or 100) / 8 + 0.5) * 8, 1, 127)       -- (16 velocity steps are plenty)
      parts[#parts + 1] = n.ch .. "_" .. n.pitch .. (tag and "" or ("_" .. n.vq))
    end
    table.sort(parts)
    return table.concat(parts, "-")
  end
  local path = dir .. SEP .. "p" .. key(ons) .. "x" .. key(offs, true) .. "_" .. floor(dur * 1000 + 0.5) .. "_" .. floor(tail * 1000 + 0.5) .. ".mid"
  if #path > 200 then
    -- (big chords: a hash of the name instead)
    local h1, h2 = 5381, 0
    for i = 1, #path do
      local c = path:byte(i)
      h1 = (h1 * 33 + c) % 4294967296
      h2 = (h2 * 131 + c) % 4294967291
    end
    path = dir .. SEP .. string.format("h%08x%08x.mid", h1, h2)
  end
  local file = io.open(path, "rb")
  if file then
    file:close()
    return path
  end
  r.RecursiveCreateDirectory(dir, 0)
  local function vlq(v)
    local b_ = { string.char(v & 0x7F) }
    v = v >> 7
    while v > 0 do
      table.insert(b_, 1, string.char(0x80 | (v & 0x7F)))
      v = v >> 7
    end
    return table.concat(b_)
  end
  -- 120 bpm, 960 ticks per beat: 1920 ticks a second
  local on_t = (#ons > 0) and max(1, floor(dur * 1920 + 0.5)) or 0
  local tail_t = max(1, floor(tail * 1920 + 0.5))
  local ev = { "\0\255\81\3\7\161\32" }
  -- the notes start 10 ms in: a MIDI preview sends "all notes off" (CC 123) when it starts (and the last
  -- one when it is stopped), in the same block - notes at 0 came before it and were cut at once (measured)
  if #ons > 0 or #offs > 0 then ev[#ev + 1] = vlq(20) .. string.char(0x8F, 0, 0) end
  for _, n in ipairs(offs) do ev[#ev + 1] = "\0" .. string.char(0x80 | n.ch, n.pitch, 0) end
  for _, n in ipairs(ons) do ev[#ev + 1] = "\0" .. string.char(0x90 | n.ch, n.pitch, n.vq) end
  for k, n in ipairs(ons) do ev[#ev + 1] = (k == 1 and vlq(on_t) or "\0") .. string.char(0x80 | n.ch, n.pitch, 0) end
  -- the tail: the file goes on (silent) so the track keeps being processed while the sound decays
  if #ons == 0 and #offs == 0 then
    -- (an empty file could count as zero length: a harmless note-off - note 0, channel 16, never on -
    -- marks its end)
    ev[#ev + 1] = vlq(tail_t) .. string.char(0x8F, 0, 0)
    ev[#ev + 1] = "\0\255\47\0"
  else
    ev[#ev + 1] = vlq(tail_t) .. "\255\47\0"
  end
  local trk = table.concat(ev)
  file = io.open(path, "wb")
  if not file then return nil end
  file:write("MThd", string.pack(">I4I2I2I2", 6, 0, 1, 960), "MTrk", string.pack(">I4", #trk), trk)
  file:close()
  return path
end

-- play a preview INTO a track (SWS preview, like the Media Explorer's preview through a track): its
-- instrument sounds, armed or not, and no other track hears it
function PR.pv_play(tr, offs, ons, dur, tail)
  local path = PR.pv_file(offs, ons, dur, tail)
  if not path then return false end
  local src = PR.pv_src[path]
  if not src then
    src = r.PCM_Source_CreateFromFile(path)
    if not src then return false end
    PR.pv_src[path] = src
    PR.pv_src_n = (PR.pv_src_n or 0) + 1
  end
  local pv = r.CF_CreatePreview(src)
  if not pv then return false end
  r.CF_Preview_SetOutputTrack(pv, 0, tr)
  r.CF_Preview_Play(pv)
  return pv
end

-- the one preview playing (a preview that reached its end has freed itself: only stop a running one)
function PR.pv_stop()
  local c = PR.pv_cur
  PR.pv_cur = nil
  if c and r.time_precise() < c.ends - 0.05 then r.CF_Preview_Stop(c.pv) end
  return c
end
-- the notes still sounding from the last preview (to release them in the next one)
function PR.pv_sounding(preview)
  if preview and (preview.hold or r.time_precise() < preview.off_at) then return preview.notes end
  return {}
end
-- the track is kept running by a silent preview while notes are previewed: a second of silence (audio,
-- looping). Not MIDI: a MIDI preview sends "all notes off" (CC 123, all channels) to the track when it
-- starts (and at every loop) - in the same block as the notes that started it, which cut them at once
-- (measured: the first notes after a pause were killed, e.g. the first chord of a scrub or a marquee)
PR.KEEP_LEN = 1200
function PR.silence_src()
  if PR.silence then return PR.silence end
  local path = PR.pv_dir() .. SEP .. "silence.wav"
  if not r.file_exists(path) then
    r.RecursiveCreateDirectory(PR.pv_dir(), 0)
    local sr, n = 44100, 44100
    local file = io.open(path, "wb")
    if not file then return nil end
    file:write("RIFF", string.pack("<I4", 36 + n * 2), "WAVEfmt ", string.pack("<I4I2I2I4I4I2I2", 16, 1, 1, sr, sr * 2, 2, 16),
      "data", string.pack("<I4", n * 2), string.rep("\0", n * 2))
    file:close()
  end
  PR.silence = r.PCM_Source_CreateFromFile(path)
  return PR.silence
end
-- Is a preview still ours? CF hands back false for a handle it has dropped, and
-- it drops them on its own: switching project tab, a change of audio device, or
-- any script calling CF_Preview_StopAll stops every preview at once. Nothing
-- tells us, so the handle has to be asked.
function PR.pv_alive(pv)
  if not pv then return false end
  if not r.APIExists("CF_Preview_GetValue") then return true end
  return (r.CF_Preview_GetValue(pv, "D_POSITION")) and true or false
end

function PR.keep_alive(tr)
  local now = r.time_precise()
  local k = PR.keep
  -- A keep-alive that has been stopped behind our back still looks running: its
  -- end is never, so it is reused forever, and the notes go to a track REAPER
  -- is not processing -- silence, with the preview reporting that it is live.
  -- The idle timeout below cannot clear it either, because the transport keeps
  -- it marked busy, so it stays dead for the rest of the session. Ask first.
  if k and not PR.pv_alive(k.pv) then PR.keep, k = nil, nil end
  if k and k.tr == tr and not r.ValidatePtr2(0, k.tr, "MediaTrack*") then PR.keep, k = nil, nil end
  if k and k.tr == tr and now < k.ends - 30 then
    k.last = now
    return true
  end
  if k then PR.keep_stop() end
  local src = PR.silence_src()
  local pv = src and r.CF_CreatePreview(src)
  if pv then
    r.CF_Preview_SetOutputTrack(pv, 0, tr)
    r.CF_Preview_SetValue(pv, "B_LOOP", 1)
    r.CF_Preview_Play(pv)
    PR.keep = { pv = pv, tr = tr, last = now, ends = math.huge }
    return true
  end
  -- (no audio source: the long silent MIDI preview)
  pv = PR.pv_play(tr, {}, {}, 0, PR.KEEP_LEN)
  if not pv then return false end
  PR.keep = { pv = pv, tr = tr, last = now, ends = now + PR.KEEP_LEN }
  return true
end
function PR.keep_stop()
  local k = PR.keep
  PR.keep = nil
  if not k then return end
  -- its notes first
  for key, e in pairs(PR.preview) do
    if e.live and e.tr == k.tr then
      PR.pv_send(e.tr, 0x80 + floor(key / 128), key % 128, 0)
      PR.preview[key] = nil
    end
  end
  r.CF_Preview_Stop(k.pv)
end

-- let go: the held notes are released (note-offs), the sound decays during the tail
function PR.pv_release()
  local preview = PR.pv_cur
  if not preview then return end
  local offs = PR.pv_sounding(preview)
  PR.pv_stop()
  if #offs > 0 and PR.track and r.ValidatePtr2(0, PR.track, "MediaTrack*") then
    local pv = PR.pv_play(PR.track, offs, {}, 0, PR.PV_TAIL)
    if pv then PR.pv_cur = { pv = pv, ends = r.time_precise() + PR.PV_TAIL, off_at = 0, notes = {}, keys = {} } end
  end
end

function PR.audition_update()
  local now = r.time_precise()
  if cfg.audition ~= PR.pv_on then
    PR.pv_on = cfg.audition
    if cfg.audition then PR.pv_added, PR.pv_slots, PR.pv_track = {}, {}, nil end
  end
  -- the helper is set up when a track becomes the edited one (Preview on), so its undo point comes before
  -- the edits there - made at the first note heard, it came after that edit, and undo took it back first
  if cfg.audition and PR.track ~= PR.pv_track then
    PR.pv_track = PR.track
    if PR.track and PR.pv_ok() then PR.preview_slot(PR.track) end
  end
  -- this frame's notes: one preview (the last one's notes released in it)
  local batch = PR.pv_batch
  if batch and #batch > 0 and PR.track and r.ValidatePtr2(0, PR.track, "MediaTrack*") then
    local hold = PR.pv_batch_hold
    local dur = hold and 30 or 0.45
    local seen, list = {}, {}
    -- keep: the notes sounding go on - a new preview stops the last one (and its notes), so they are in it again
    if PR.pv_batch_keep then
      for _, n in ipairs(PR.pv_sounding(PR.pv_cur)) do
        local k = n.ch * 128 + n.pitch
        if not seen[k] and #list < 16 then
          seen[k] = true
          list[#list + 1] = n
        end
      end
    end
    for _, n in ipairs(batch) do
      local k = n.ch * 128 + n.pitch
      if not seen[k] and #list < 16 then
        seen[k] = true
        list[#list + 1] = n
      end
    end
    local offs = PR.pv_sounding(PR.pv_cur)
    PR.pv_stop()
    local pv = PR.pv_play(PR.track, offs, list, dur, PR.PV_TAIL)
    if pv then PR.pv_cur = { pv = pv, ends = now + dur + PR.PV_TAIL, off_at = now + dur, hold = hold, keys = seen, notes = list } end
  end
  PR.pv_batch, PR.pv_batch_hold, PR.pv_batch_keep = nil, nil, nil
  -- a held preview: until the mouse is let go
  if PR.pv_cur and PR.pv_cur.hold then
    if not (M.lb or M.rb) then
      PR.pv_release()
    else
      for k in pairs(PR.pv_cur.keys) do
        if PR.preview[k] then PR.preview[k].t = now + 0.2 end
      end
    end
  end
  PR.frame = (PR.frame or 0) + 1
  for key, entry in pairs(PR.preview) do
    if entry.live and entry.hold then
      if M.lb or M.rb then
        entry.t = max(entry.t, now + 0.05)         -- held: sounds while the mouse is down
      else
        -- let go: it rings a little longer (and at least PR.PV_MIN in all), then the note-off
        entry.hold = false
        entry.t = max(now + PR.PV_RING, (entry.on or now) + PR.PV_MIN)
      end
    end
    if not entry.hold and now > entry.t then
      if not entry.cf then PR.pv_send(entry.tr, 0x80 + floor(key / 128), key % 128, 0) end
      PR.preview[key] = nil
    end
  end
  -- the keep-alive preview: stopped once everything has been silent for a while (the tails are done)
  -- and never while REAPER plays (stopping a preview can send "all notes off" to the track)
  if PR.keep then
    local playing = r.GetPlayState() & 1 == 1
    if next(PR.preview) or playing then
      PR.keep.last = now
    elseif now - PR.keep.last > 8 then PR.keep_stop() end
  end
  -- the cached preview sources (one per chord / length): freed once none of them plays (a preview doesn't
  -- own its source; the running ones are PR.pv_cur and a MIDI keep-alive)
  if (PR.pv_src_n or 0) > 32 and not (PR.pv_cur and now < PR.pv_cur.ends) and not (PR.keep and PR.keep.ends ~= math.huge) then
    for _, src in pairs(PR.pv_src) do r.PCM_Source_Destroy(src) end
    PR.pv_src, PR.pv_src_n = {}, 0
  end
end

---------------------------------------------------------------------------
-- Layout
---------------------------------------------------------------------------

local Lay = {}

function Lay.compute()
  local W, H = gfx.w, gfx.h
  Lay.tb_h = px(26)
  Lay.chord_h = cfg.chords and px(18) or 0
  Lay.ruler_h = px(20)
  Lay.name_w = next(PR.note_names()) and px(96) or 0
  Lay.key_w = px(cfg.key_w) + Lay.name_w
  Lay.panel_w = cfg.panel and min(px(230), floor(W * 0.4)) or 0
  Lay.tl_w = cfg.tracklist and min(px(230), floor(W * 0.3)) or 0
  Lay.bb_h = px(48)
  Lay.bb_y = H - Lay.bb_h
  Lay.rh = max(px(5), px(cfg.row_h))
  local keys = PR.lane_keys()
  Lay.lanes = keys
  -- each lane its own height (drag its top edge), else the default; together at most 75 % of the window
  local sizes = {}
  for k, v in cfg.lane_sizes:gmatch("([^;=]+)=(%d+)") do sizes[k] = tonumber(v) end
  Lay.lane_size = sizes
  local hs, lanes_total = {}, 0
  for i, k in ipairs(keys) do
    hs[i] = px(sizes[k] or cfg.lane_h)
    lanes_total = lanes_total + hs[i]
  end
  local top = Lay.tb_h + Lay.chord_h + Lay.ruler_h
  local avail = H - top - px(28) - Lay.bb_h
  if lanes_total > avail * 0.75 and lanes_total > 0 then
    local f = avail * 0.75 / lanes_total
    lanes_total = 0
    for i = 1, #hs do
      hs[i] = max(px(24), floor(hs[i] * f))
      lanes_total = lanes_total + hs[i]
    end
  end
  Lay.lane_hs = hs
  Lay.lane_h = hs[1] or px(cfg.lane_h)
  Lay.lanes_total = lanes_total
  Lay.transform_w = cfg.transforms and min(px(206), floor(W * 0.28)) or 0
  local side = Lay.transform_w + Lay.panel_w + Lay.tl_w
  local budget = max(0, W - Lay.key_w - px(100))
  if side > budget and side > 0 then
    local scale = budget / side
    Lay.transform_w = floor(Lay.transform_w * scale)
    Lay.panel_w = floor(Lay.panel_w * scale)
    Lay.tl_w = floor(Lay.tl_w * scale)
  end
  Lay.nx = Lay.transform_w + Lay.key_w
  Lay.nw = W - Lay.transform_w - Lay.key_w - Lay.panel_w - Lay.tl_w
  Lay.ny = top
  Lay.nh = max(px(40), H - top - lanes_total - px(24) - Lay.bb_h)
  Lay.ly = Lay.ny + Lay.nh + px(4)
  Lay.lane_ys = {}
  local yy = Lay.ly
  for i = 1, #hs do
    Lay.lane_ys[i] = yy
    yy = yy + hs[i]
  end
  -- the rows shown: all pitches high to low, or (fold / steps) only the ones in use
  local rows = {}
  if cfg.fold or cfg.steps then
    local used = {}
    for _, n in ipairs(PR.notes) do used[n.pitch] = true end
    if cfg.steps then
      for p = 36, 51 do used[p] = true end
    end       -- a drum kit's 16 pads
    if cfg.scale_on and cfg.fold and cfg.fold_scale then
      for p = 0, 127 do
        if PR.in_scale(p) and p >= 24 and p <= 108 then used[p] = true end
      end
    end
    for p = 127, 0, -1 do
      if used[p] then rows[#rows + 1] = p end
    end
    if #rows == 0 then
      for p = 72, 48, -1 do rows[#rows + 1] = p end
    end
  else
    for p = 127, 0, -1 do rows[#rows + 1] = p end
  end
  Lay.rows = rows
  Lay.row_of = {}
  for i, row in ipairs(rows) do Lay.row_of[row] = i end
  if cfg.steps then Lay.rh = max(Lay.rh, px(18)) end
  -- scroll: PR.row_off = index of the top row (float), kept in range
  local vis = Lay.nh / Lay.rh
  if not PR.row_off or PR.fold_was ~= (cfg.fold or cfg.steps) then
    -- switching fold keeps the rows in view: folded, all of them fit (when they can); unfolded,
    -- the view centers on the notes again
    PR.fold_was = cfg.fold or cfg.steps
    if cfg.fold or cfg.steps then
      PR.row_off = max(0, (#rows - vis) / 2)
    else
      local lo, hi = 127, 0
      for _, n in ipairs(PR.notes) do lo, hi = min(lo, n.pitch), max(hi, n.pitch) end
      local mid = hi >= lo and floor((lo + hi) / 2) or 60
      PR.row_off = (Lay.row_of[mid] or 1) - 1 - vis / 2
    end
  end
  PR.row_off = clamp(PR.row_off, 0, max(0, #rows - vis))
  Lay.time()
end

-- the vertical grid, once per frame: grid lines and bars in view (everything that draws them reads these)
function Lay.time()
  local grid = PR.grid_qn()
  local nx, nw = Lay.nx, Lay.nw
  local q0, q1 = Lay.qn(nx), Lay.qn(nx + nw)
  local vl = {}
  local k = floor(q0 / grid) - 1
  local guard = 0
  while guard < 4000 do
    guard = guard + 1
    local grid_qn = PR.grid_pos(k, grid)
    if grid_qn > q1 then break end
    local x = Lay.x(grid_qn)
    if x >= nx and x < nx + nw then vl[#vl + 1] = { x = floor(x), beat = abs(grid_qn - floor(grid_qn + 0.5)) < 1e-6 } end
    k = k + 1
  end
  local bars = {}
  local mi = floor(r.TimeMap_QNToMeasures(0, q0)) - 1
  guard = 0
  while guard < 2000 do
    guard = guard + 1
    local _, qs, qe = r.TimeMap_GetMeasureInfo(0, mi)
    if qs > q1 then break end
    bars[#bars + 1] = { x = Lay.x(qs), qs = qs, qe = qe, mi = mi }
    mi = mi + 1
  end
  Lay.vl, Lay.bars = vl, bars
  -- the time selection in QN (read once)
  local ts, te = r.GetSet_LoopTimeRange(false, false, 0, 0, false)
  Lay.ts, Lay.te = nil, nil
  if te > ts then Lay.ts, Lay.te = r.TimeMap2_timeToQN(0, ts), r.TimeMap2_timeToQN(0, te) end
end

function Lay.x(qn) return Lay.nx + (qn - PR.qn0) * PR.zoom end
function Lay.qn(x) return PR.qn0 + (x - Lay.nx) / PR.zoom end
function Lay.y_row(i) return Lay.ny + (i - 1 - PR.row_off) * Lay.rh end
function Lay.y(pitch)
  local i = Lay.row_of[pitch]
  return i and Lay.y_row(i) or nil
end
function Lay.pitch_at(y)
  local i = floor((y - Lay.ny) / Lay.rh + PR.row_off) + 1
  return Lay.rows[clamp(i, 1, #Lay.rows)]
end

---------------------------------------------------------------------------
-- Drawing + mouse
---------------------------------------------------------------------------

if cfg.grid_type == "" then cfg.grid_type = cfg.triplet and "triplet" or "straight" end
local Draw = {}
local Bind = {}     -- keyboard shortcuts (all editable)

---------------------------------------------------------------------------
-- Mouse cursors: pen (draw), grab (pan) as own cursor files; size / move / hand are standard
---------------------------------------------------------------------------

local Cur = { want = nil, held = false, files = {} }
Cur.BITMAPS = {
  none = { hot = { 0, 0 }, rows = {} },          -- (all transparent: the cursor hidden during a fine drag)
  pen = { hot = { 0, 14 }, rows = {
    "............XX..", "...........XooX.", "..........XoooX.", ".........XoooX..", "........XoooX...", ".......XoooX....",
    "......XoooX.....", ".....XoooX......", "....XoooX.......", "...XoooX........", "..XXooX.........", "..XXXX..........",
    ".XXX............", ".XX.............", "X...............", "................" } },
  copy = { hot = { 0, 0 }, rows = {
    "X...............", "XX..............", "XoX.............", "XooX............", "XoooX...........", "XooooX..........",
    "XoooooX.........", "XooooooX........", "XoooooooX.......", "XooooXXXX..XXX..", "XooXoX.....XoX..", "XoX.XoX..XXXoXXX",
    "XX..XoX..XoooooX", "X....XoX.XXXoXXX", ".....XoX...XoX..", "......XX...XXX.." } },
  vresize = { hot = { 6, 7 }, rows = { "......X.........", ".....XoX........", "....XoooX.......", "...XoooooX......", "..XXXXoXXXX.....", ".....XoX........", "..XXXXXXXXX.....", "..XoooooooX.....", "..XXXXXXXXX.....", ".....XoX........", "..XXXXoXXXX.....", "...XoooooX......", "....XoooX.......", ".....XoX........", "......X.........", "................" } },
  hresize = { hot = { 7, 6 }, rows = { "................", "................", "....X.XXX.X.....", "...XX.XoX.XX....", "..XoX.XoX.XoX...", ".XooXXXoXXXooX..", "XoooooXoXoooooX.", ".XooXXXoXXXooX..", "..XoX.XoX.XoX...", "...XX.XoX.XX....", "....X.XXX.X.....", "................", "................", "................", "................", "................" } },
  move = { hot = { 6, 6 }, rows = { "......X.........", ".....XoX........", "....XoooX.......", "...XXXoXXX......", "..XX..o..XX.....", ".XoX..o..XoX....", "XooooooooooooX..", ".XoX..o..XoX....", "..XX..o..XX.....", "...XXXoXXX......", "....XoooX.......", ".....XoX........", "......X.........", "................", "................", "................" } },
  -- the meeting point of two notes (REAPER's size-border cursor)
  join = { hot = { 7, 8 }, rows = {
    "XXXXXXX..XXXXXXX", "ooooooXXXXoooooo", "XXXXXXoXXoXXXXXX", ".....XoXXoX.....", "..XXXXoXXoXXXX..", ".XXoXXoXXoXXoXX.",
    "XXooXXXXXXXXooXX", "XooooooooooooooX", "XooooooooooooooX", "XXooXXXXXXXXooXX", ".XXoXXoXXoXXoXX.", "..XXXXoXXoXXXX..",
    ".....XoXXoX.....", "XXXXXXoXXoXXXXXX", "ooooooXXXXoooooo", "XXXXXXX..XXXXXXX" } },
  grab = { hot = { 9, 9 }, rows = {
    "................", "................", "................", ".....XX.XX.XX...", "....XooXooXooXX.", "....XooooooooXoX",
    ".....XoooooooooX", "....XXoooooooooX", "...XoXoooooooooX", "...XooooooooooX.", "....XoooooooooX.", ".....XooooooooX.",
    "......XooooooX..", ".......XooooooX.", ".......XooooooX.", ".......XXXXXXXX." } },
}
-- our own drawings as cursors (MXS UI.lua writes them once)
function Cur.file(name)
  if Cur.files[name] == nil then
    local bm = Cur.BITMAPS[name]
    Cur.files[name] = HAS_JS and U.cursor("fx_piano_roll_" .. name .. "_1x.cur", bm.rows, bm.hot[1], bm.hot[2]) or false
  end
  return Cur.files[name]
end
function Cur.set(kind) Cur.want = kind end
-- applied once per frame, after drawing
-- REAPER's own cursor names: a custom cursor in REAPER/Cursors (or the theme) is used when there is one,
-- else the standard cursor (or for pen / grab / copy: our drawing)
Cur.NAMES = {
  size_l = { "midi_noteedge_left", 32644 }, size_r = { "midi_noteedge_right", 32644 },
  clip_l = { "arrange_leftresize", 32644 }, clip_r = { "arrange_rightresize", 32644 },
  move = { "arrange_move", 32646 }, vel = { "midi_move_vert", 32645 }, marquee = { "arrange_marquee", 32512 },
  pen = { "arrange_pencil", 32649 }, grab = { "arrange_handscroll", 32646 }, copy = { "midi_dd_copy", 32646 },
  hand = { nil, 32649 }, vresize = { "arrange_bottomresize", 32645 }, hmove = { nil, 32644 }, join = { nil, 32644 },
}
Cur.user = {}
function Cur.user_file(name)
  Cur.ufiles = Cur.ufiles or {}
  local h = Cur.ufiles[name]
  if h == nil then
    h = (HAS_JS and r.APIExists("JS_Mouse_LoadCursorFromFile"))
      and r.JS_Mouse_LoadCursorFromFile(RES .. SEP .. "Cursors" .. SEP .. name .. ".cur") or false
    Cur.ufiles[name] = h
  end
  return h or nil
end
function Cur.has_user(name)
  if not name then return false end
  local user_choice = Cur.user[name]
  if user_choice == nil then
    local file = io.open(RES .. SEP .. "Cursors" .. SEP .. name .. ".cur", "rb")
    user_choice = file ~= nil
    if file then file:close() end
    Cur.user[name] = user_choice
  end
  return user_choice
end

-- the cursor for this frame; when it changes without the mouse moving (a key: B, alt, ...) it is set
-- at once (else the window only takes it on the next mouse move)
-- Whether the pointer is on this window: not on one in front of it (a plug-in's window, a dialog), and not on
-- another tab of the docker while this one is hidden behind it. gfx reports the mouse inside the window's
-- rectangle in all of these, and a cursor set through js_ReaScriptAPI is the pointer's everywhere: without
-- this check the piano roll kept putting its pen or hand on whatever window was really there, every frame it
-- drew, and that window's own cursor never came back.
function Cur.over_us()
  if not (HAS_JS and r.APIExists("JS_Window_FromPoint") and r.APIExists("JS_Window_Find")) then return true end
  local mine = r.JS_Window_Find(TITLE, true)
  if not mine then return true end
  local under = r.JS_Window_FromPoint(gfx.clienttoscreen(gfx.mouse_x, gfx.mouse_y))
  if not under then return false end
  return under == mine or (r.APIExists("JS_Window_IsChild") and r.JS_Window_IsChild(mine, under)) or false
end

function Cur.apply()
  -- (a dialog is open: the piano roll drawn under it doesn't set the cursor - only the dialog does, else
  -- the two would swap it every frame and a hidden cursor would flicker)
  if Cur.suppress then
    Cur.want, Cur.hide = nil, nil
    return
  end
  -- (another window is under the pointer: its cursor is its own. A drag that began here keeps ours.)
  if not active and (Cur.want or Cur.hide or M.hide_req) and not Cur.over_us() then
    Cur.want, Cur.hide, M.hide_req = nil, nil, nil
  end
  local k = (Cur.hide or M.hide_req) and "none" or Cur.want
  Cur.apply_raw(k)
  if HAS_JS and k ~= Cur.last_k then
    Cur.last_k = k
    if k ~= "none" and M.dx == 0 and M.dy == 0 and r.JS_Mouse_SetPosition and inrect(M.x, M.y, 0, 0, gfx.w, gfx.h) then
      local sx, sy = r.GetMousePosition()
      r.JS_Mouse_SetPosition(sx, sy)
    end
  end
end
-- our drawings stand in where REAPER on Linux shows a plain arrow for the standard cursors
Cur.OWN = { pen = "pen", grab = "grab", copy = "copy", vresize = "vresize", vel = "vresize", size_l = "hresize",
  size_r = "hresize", clip_l = "hresize", clip_r = "hresize", move = "move", none = "none", hmove = "hresize", join = "join" }
function Cur.apply_raw(k)
  Cur.want, Cur.hide, M.hide_req = nil, nil, nil
  local name = k and Cur.NAMES[k]
  local own = k and Cur.OWN[k]
  -- a cursor of yours in REAPER/Cursors (by REAPER's name) is loaded from there (asking REAPER for it by
  -- name fell back to the standard cursor: an arrow on Linux), else our drawing
  local custom
  if name and name[1] and Cur.has_user(name[1]) then custom = Cur.user_file(name[1]) end
  if not custom and own then custom = Cur.file(own) end
  if custom then
    -- the window: found again every second (docking / undocking makes a new one)
    local now = r.time_precise()
    if HAS_JS and (not Cur.hwnd or now - (Cur.hwnd_t or 0) > 1) then
      local h = r.JS_Window_Find(TITLE, true)
      Cur.hwnd_t = now
      if h ~= Cur.hwnd then
        if Cur.held and Cur.hwnd and (not r.APIExists("JS_Window_IsWindow") or r.JS_Window_IsWindow(Cur.hwnd)) then
          r.JS_WindowMessage_Release(Cur.hwnd, "WM_SETCURSOR")
        end
        Cur.held = false
        Cur.hwnd = h
      end
    end
    if Cur.hwnd and not Cur.held then
      r.JS_WindowMessage_Intercept(Cur.hwnd, "WM_SETCURSOR", false)
      Cur.held = true
    end
    r.JS_Mouse_SetCursor(custom)
    Cur.was_custom = true
    return
  end
  if Cur.held then
    if Cur.hwnd and (not r.APIExists("JS_Window_IsWindow") or r.JS_Window_IsWindow(Cur.hwnd)) then
      r.JS_WindowMessage_Release(Cur.hwnd, "WM_SETCURSOR")
    end
    Cur.held = false
  end
  local id = (name and name[2]) or (k == "size" and 32644) or 32512
  if name and name[1] then gfx.setcursor(name[2], name[1]) else gfx.setcursor(id) end
  -- (from one of ours back to a standard one: set it now too)
  if Cur.was_custom and HAS_JS and r.JS_Mouse_LoadCursor then r.JS_Mouse_SetCursor(r.JS_Mouse_LoadCursor(id)) end
  Cur.was_custom = false
end

-- clip a horizontal / vertical segment to the notes area (nothing bleeds into the keyboard)
function Lay.seg(x1, y1, x2, y2)
  local a, b = Lay.nx, Lay.nx + Lay.nw
  if x1 > x2 then x1, x2, y1, y2 = x2, x1, y2, y1 end
  if x2 < a or x1 > b then return end
  if x1 < a then
    if x2 ~= x1 then y1 = y1 + (y2 - y1) * (a - x1) / (x2 - x1) end
    x1 = a
  end
  if x2 > b then
    if x2 ~= x1 then y2 = y1 + (y2 - y1) * (b - x1) / (x2 - x1) end
    x2 = b
  end
  gfx.line(x1, y1, x2, y2, 1)
end

-- a segment clipped to the notes area, both ways: a line leaving the view leaves it, never runs along its edge
function Lay.seg_box(x1, y1, x2, y2)
  local t0, t1, dx, dy = 0, 1, x2 - x1, y2 - y1
  for _, edge in ipairs({ { -dx, x1 - Lay.nx }, { dx, Lay.nx + Lay.nw - x1 }, { -dy, y1 - Lay.ny }, { dy, Lay.ny + Lay.nh - y1 } }) do
    local p_, q_ = edge[1], edge[2]
    if p_ == 0 then
      if q_ < 0 then return end
    else
      local t = q_ / p_
      if p_ < 0 then
        if t > t1 then return elseif t > t0 then t0 = t end
      else
        if t < t0 then return elseif t < t1 then t1 = t end
      end
    end
  end
  gfx.line(x1 + t0 * dx, y1 + t0 * dy, x1 + t1 * dx, y1 + t1 * dy, 1)
end

-- note colors: velocity, pitch class, scale degree, or the track color
function Draw.hsv(h, s, v)
  local i = floor(h * 6) % 6
  local f = h * 6 - floor(h * 6)
  local p, q, t = v * (1 - s), v * (1 - f * s), v * (1 - (1 - f) * s)
  local rgb = ({ { v, t, p }, { q, v, p }, { p, v, t }, { p, q, v }, { t, p, v }, { v, p, q } })[i + 1]
  return rgb
end
-- a take's clip color : its item's own color, else its take's, else its track's (the edited one by default;
-- multi-edit: every note gets the color of its own clip)
function Draw.clip_color(tk)
  tk = tk or PR.take
  if not tk or not r.ValidatePtr2(0, tk, "MediaItem_Take*") then return Draw.track_color(PR.track) end
  local key = "clip:" .. tostring(tk)
  local hit = Draw.tc and Draw.tc[key]
  if hit then return hit end
  local it = r.GetMediaItemTake_Item(tk)
  local cc = floor(r.GetMediaItemInfo_Value(it, "I_CUSTOMCOLOR"))
  if cc & 0x1000000 == 0 then cc = floor(r.GetMediaItemTakeInfo_Value(tk, "I_CUSTOMCOLOR")) end
  local color
  if cc & 0x1000000 ~= 0 then
    local rr, gg, bb = r.ColorFromNative(cc & 0xFFFFFF)
    color = { rr / 255, gg / 255, bb / 255 }
  else
    color = Draw.track_color(r.GetMediaItemTake_Track(tk))
  end
  if Draw.tc then Draw.tc[key] = color end
  return color
end

-- clip colors (a palette to pick from; MXS Chain's track color menu has the same: Menu.PALETTE)
Draw.PALETTE = { { 1.00, 0.58, 0.65 }, { 1.00, 0.65, 0.16 }, { 0.80, 0.60, 0.15 }, { 0.97, 0.96, 0.49 }, { 0.75, 0.98, 0.25 },
  { 0.11, 1.00, 0.18 }, { 0.15, 1.00, 0.66 }, { 0.36, 1.00, 0.91 }, { 0.55, 0.77, 1.00 }, { 0.33, 0.50, 0.89 },
  { 0.57, 0.65, 1.00 }, { 0.85, 0.42, 0.89 }, { 0.90, 0.33, 0.62 }, { 1.00, 0.36, 0.25 }, { 0.98, 0.98, 0.98 },
  { 0.62, 0.62, 0.62 } }
function PR.set_clip_color(color, item, take)
  item, take = item or PR.item, take or (item and r.GetActiveTake(item)) or PR.take
  if not item then return end
  local v = 0
  if color then v = r.ColorToNative(floor(color[1] * 255 + 0.5), floor(color[2] * 255 + 0.5), floor(color[3] * 255 + 0.5)) | 0x1000000 end
  r.SetMediaItemInfo_Value(item, "I_CUSTOMCOLOR", v)
  if take then r.SetMediaItemTakeInfo_Value(take, "I_CUSTOMCOLOR", 0) end
  r.UpdateArrange()
  r.Undo_OnStateChange_Item(0, "Piano roll: clip color", item)
end
-- a track's color (nil: REAPER's default, no own color)
function PR.set_track_color(tr, color)
  if not tr then return end
  if color then
    r.SetTrackColor(tr, r.ColorToNative(floor(color[1] * 255 + 0.5), floor(color[2] * 255 + 0.5), floor(color[3] * 255 + 0.5)))
  else r.SetMediaTrackInfo_Value(tr, "I_CUSTOMCOLOR", 0) end
  r.TrackList_AdjustWindows(false)
  r.UpdateArrange()
  r.Undo_OnStateChangeEx2(0, "Piano roll: track color", 1, -1)
end

function Draw.track_color(tr)
  if not tr then return C.accent end
  local hit = Draw.tc and Draw.tc[tr]
  if hit then return hit end
  local color = C.accent
  local tc = r.GetTrackColor(tr)
  if tc and tc ~= 0 then
    local rr, gg, bb = r.ColorFromNative(tc & 0xFFFFFF)
    color = { rr / 255, gg / 255, bb / 255 }
  end
  if Draw.tc then Draw.tc[tr] = color end
  return color
end
function Draw.note_color(n, tr)
  local memo = Draw.ncm
  if n.mute then
    if not memo then return mix(C.field, C.faint, 0.5) end
    memo.mute = memo.mute or mix(C.field, C.faint, 0.5)
    return memo.mute
  end
  local mode = cfg.color_mode
  local base
  if mode == "pitch" then
    base = Draw.hsv((n.pitch % 12) / 12, 0.55, 0.95)
  elseif mode == "degree" then
    local sc = PR.scale()
    local iv = (n.pitch - cfg.root) % 12
    local deg
    for k, v in ipairs(sc) do
      if v == iv then deg = k end
    end
    base = deg and Draw.hsv((deg - 1) / #sc, 0.6, 0.95) or { 0.45, 0.45, 0.45 }
  elseif mode == "track" then
    -- (its own track: multi-edit shows notes of other tracks)
    base = Draw.track_color(tr or (n.tk and r.GetMediaItemTake_Track(n.tk)) or PR.track)
  else
    -- velocity / clip: its own clip's color
    base = tr and Draw.track_color(tr) or Draw.clip_color(n.tk)
  end
  local color = base
  -- (clip: the clip color as it is; velocity / track: quiet notes fade)
  if mode == "velocity" or mode == "track" then
    -- (one color per base color, velocity and selection in a frame: worked out for every note of a
    -- dense view it was a large part of the redraw)
    local k = n.vel * 2 + (n.sel and 1 or 0)
    local shades = memo and memo[base]
    if shades and shades[k] then return shades[k] end
    -- velocity: quiet notes fade towards the background.
    color = mix(C.field, base, 0.35 + 0.65 * (n.vel / 127))
    if n.sel then color = shade(color, 0.25) end
    if memo then
      if not shades then
        shades = {}
        memo[base] = shades
      end
      shades[k] = color
    end
    return color
  end
  if n.sel then color = shade(color, 0.25) end
  return color
end

function Draw.note_shape(x, y, w, h, color)
  if cfg.note_style == "square" then
    rect(x, y, w, h, color)
  else rrect(x, y, w, h, px(2), color) end
  if cfg.note_style == "outline" then
    local edge = lum(color) > 0.25 and shade(color, -0.7) or shade(color, 0.9)
    rframe(x, y, w, h, px(2), edge)
  elseif cfg.note_style == "contrast" then
    local edge_w = min(px(2), max(1, w - px(3)))
    local edge = lum(color) > 0.52 and shade(color, -0.42) or shade(color, 0.55)
    rect(x + w - edge_w - px(1), y + px(1), edge_w, max(1, h - px(2)), edge)
  elseif cfg.note_style == "line" and w > px(12) and h > px(6) then
    local line_x, line_y = x + px(4), y + max(px(2), floor(h * 0.38))
    local line_w = min(floor(w * 0.72), w - px(8))
    if line_w > 0 then rect(line_x, line_y, line_w, px(1), shade(color, 0.65), 0.9) end
  end
end

-- piano keyboard: real key shapes (black keys shorter, on top of the white keys);
-- in fold / step mode the rows are just named
function Draw.keyboard()
  local w, x0 = Lay.key_w, Lay.transform_w
  local ny, nh = Lay.ny, Lay.nh
  rect(x0, ny, w, nh, C.panel)
  -- the note names' column (when the track has any), the keys right of it
  local names, nw_ = PR.note_names(), Lay.name_w or 0
  local nx0 = x0
  x0, w = x0 + nw_, w - nw_
  local first = floor(PR.row_off) + 1
  local last = min(#Lay.rows, first + ceil(nh / Lay.rh) + 1)
  local BLACK = { [1] = true, [3] = true, [6] = true, [8] = true, [10] = true }
  local folded = cfg.fold or cfg.steps
  local hover_p
  if inrect(M.x, M.y, nx0, ny, w + nw_, nh) then hover_p = Lay.pitch_at(M.y) end
  local white, white_hi = { 0.93, 0.93, 0.93 }, mix({ 0.93, 0.93, 0.93 }, C.accent, 0.45)
  local black, black_hi = { 0.1, 0.1, 0.1 }, mix({ 0.1, 0.1, 0.1 }, C.accent, 0.6)
  for i = first, last do
    local note_pitch = Lay.rows[i]
    local y = Lay.y_row(i)
    local is_black = BLACK[note_pitch % 12]
    local sounding = PR.preview[cfg.chan * 128 + note_pitch] ~= nil or PR.midi_in[note_pitch] ~= nil
    if nw_ > 0 then
      local hl = note_pitch == hover_p or sounding
      rect(nx0, y, nw_, Lay.rh - 1, hl and mix(C.panel, C.accent, 0.35) or (is_black and shade(C.panel, -0.06) or C.panel))
      if names[note_pitch] and Lay.rh >= px(8) then text(names[note_pitch], nx0 + px(4), y, nw_ - px(6), Lay.rh, C.text, 4, 2) end
    end
    if folded then
      local c = is_black and black or white
      if note_pitch == hover_p or sounding then c = is_black and black_hi or white_hi end
      rect(x0, y, w - 1, Lay.rh - 1, c)
      text(nw_ > 0 and PR.note_name(note_pitch) or PR.label(note_pitch), x0 + px(4), y, w - px(8), Lay.rh, is_black and { 0.85, 0.85, 0.85 } or { 0.1, 0.1, 0.1 }, 4, 2)
    else
      -- the white key part (black rows: the white keys run behind the black key)
      local wc = white
      if not is_black and (note_pitch == hover_p or sounding) then wc = white_hi end
      rect(x0, y, w - 1, Lay.rh, wc)
      if is_black then
        -- a white neighbor shows to the right of the black key
        local nb = (note_pitch == hover_p) and note_pitch or nil
        rect(x0, y + 1, floor(w * 0.6), Lay.rh - 2, (sounding or nb) and black_hi or black)
      else
        -- separators where two white keys meet without a black key between: E|F and B|C
        if note_pitch % 12 == 5 or note_pitch % 12 == 0 then rect(x0, y + Lay.rh - 1, w - 1, 1, { 0.55, 0.55, 0.55 }) end
        if note_pitch % 12 == 0 and not cfg.scale_on then
          text(PR.note_name(note_pitch), x0 + floor(w * 0.6), y, w - floor(w * 0.6) - px(3), Lay.rh, { 0.25, 0.25, 0.25 }, 6, 2)
        end
      end
      -- with the scale on: its notes are named on the keys, the root stands out
      if cfg.scale_on and PR.in_scale(note_pitch) and Lay.rh >= px(9) then
        local root = (note_pitch - cfg.root) % 12 == 0
        local tc = is_black and { 0.8, 0.8, 0.8 } or { 0.3, 0.3, 0.3 }
        local name = PR.note_name(note_pitch)
        -- the label's right edge: on the black key itself, or at the end of a white key
        local right = is_black and (floor(w * 0.6) - px(3)) or (w - px(8))
        local left = is_black and px(2) or floor(w * 0.6)
        text(name, x0 + left, y, right - left, Lay.rh, tc, 6, 2)
        if root then
          -- the root: its name underlined
          gfx.setfont(2)
          local tw, th = gfx.measurestr(name)
          tw = min(tw, right - left)
          rect(x0 + right - tw, floor(y + Lay.rh / 2 + th / 2), tw, 1, tc)
        end
      end
    end
    if note_pitch == hover_p then
      Cur.set("hand")
      status = (names[note_pitch] and (names[note_pitch] .. "  ") or "") .. PR.note_name(note_pitch) .. " (" .. note_pitch .. ")"
      if M.lpress and not active then
        active = { id = "kbd", p = note_pitch }
        PR.audition(note_pitch, 100)
        local list = M.shift and PR.sel_notes() or {}
        for _, n in ipairs(PR.notes) do
          if n.pitch == note_pitch and not n.hidden then list[#list + 1] = n end
        end
        PR.select_only(list)
      end
    end
  end
  rect(x0 + w - 1, ny, 1, nh, C.border)
  if nw_ > 0 then rect(x0 - 1, ny, 1, nh, C.border) end
end

-- the note grid: rows, grid lines, item range, notes, cursors
function Draw.grid()
  local nx, ny, nw, nh = Lay.nx, Lay.ny, Lay.nw, Lay.nh
  rect(nx, ny, nw, nh, C.bg)
  local first = floor(PR.row_off) + 1
  local last = min(#Lay.rows, first + ceil(nh / Lay.rh) + 1)
  local BLACK = { [1] = true, [3] = true, [6] = true, [8] = true, [10] = true }
  for i = first, last do
    local pitch = Lay.rows[i]
    local y = Lay.y_row(i)
    local color = BLACK[pitch % 12] and shade(C.bg, -0.06) or shade(C.bg, 0.03)
    -- (with the scale shown, the piano's own shading steps back so the scale reads clearly)
    if cfg.scale_on then color = BLACK[pitch % 12] and shade(C.bg, -0.03) or shade(C.bg, 0.01) end
    rect(nx, y, nw, Lay.rh, color)
    -- the scale : the piano's rows stay; each scale note gets a stripe in the clip color on top,
    -- the root a stronger one (color mode "scale degree": each degree its own color)
    if cfg.scale_on and PR.in_scale(pitch) then
      local sc_c = Draw.clip_color()
      if cfg.color_mode == "degree" then
        local sc, iv, deg = PR.scale(), (pitch - cfg.root) % 12, nil
        for k, v in ipairs(sc) do
          if v == iv then deg = k end
        end
        if deg then sc_c = Draw.hsv((deg - 1) / #sc, 0.6, 0.95) end
      end
      rect(nx, y, nw, Lay.rh - 1, sc_c, 0.17)
    end
    rect(nx, y + Lay.rh - 1, nw, 1, C.border, (pitch % 12 == 0) and 0.9 or 0.35)
  end
  Draw.vgrid(ny, nh, 0.45)
  -- outside the item: darker.
  local is, ie = PR.item_range()
  local xs, xe = Lay.x(is), Lay.x(ie)
  if xs > nx then rect(nx, ny, min(nw, xs - nx), nh, { 0, 0, 0 }, 0.25) end
  if xe < nx + nw then rect(max(nx, xe), ny, nx + nw - max(nx, xe), nh, { 0, 0, 0 }, 0.25) end
  -- the other selected MIDI items (multi-track editing): their notes behind, in their track color
  for _, other in ipairs(PR.others or {}) do
    local oc = Draw.track_color(other.track)
    for _, n in ipairs(other.notes) do
      local y = Lay.y(n.pitch)
      if y and y + Lay.rh > ny and y < ny + nh then
        local x0, x1 = Lay.x(n.qs), Lay.x(n.qe)
        if x1 > nx and x0 < nx + nw then
          local cx0, cx1 = floor(max(x0, nx) + 0.5), floor(min(x1, nx + nw) + 0.5)   -- (whole pixels: a moving start doesn't shake the end)
          rect(cx0, y + 2, max(2, cx1 - cx0 - 1), Lay.rh - 4, oc, 0.35)
          col(oc, 0.8)
          gfx.rect(floor(cx0), floor(y + 2), floor(max(2, cx1 - cx0 - 1)), floor(Lay.rh - 4), 0)
        end
      end
    end
  end
end

-- fit the view to the clip (Z): the whole item in time, its notes vertically
function PR.fit()
  local is, ie = PR.item_range()
  if ie <= is then return end
  PR.zoom = clamp(Lay.nw / (ie - is) * 0.96, px(4), px(2000))
  PR.qn0 = is - (Lay.nw * 0.02) / PR.zoom
  local lo, hi = 127, 0
  for _, n in ipairs(PR.notes) do
    if not n.hidden then lo, hi = min(lo, n.pitch), max(hi, n.pitch) end
  end
  if hi < lo then lo, hi = 48, 72 end
  local rows_needed = hi - lo + 3
  cfg.row_h = clamp(floor(Lay.nh / rows_needed / S), 6, 24)
  save_cfg("row_h")
  Lay.compute()
  -- the notes centered vertically
  local ia, ib = Lay.row_of[hi], Lay.row_of[lo]
  if not (ia and ib) then ia, ib = 1, #Lay.rows end
  local mid = (ia + ib) / 2 - 0.5
  PR.row_off = clamp(mid - Lay.nh / Lay.rh / 2, 0, max(0, #Lay.rows - Lay.nh / Lay.rh))
end

-- ruler: bars, the clip's start / end (drag to extend or shorten it), time selection, loop indicator
function Draw.ruler()
  local y, h = Lay.tb_h + Lay.chord_h, Lay.ruler_h
  local nx, nw = Lay.nx, Lay.nw
  local is, ie = PR.item_range()
  local xs, xe = Lay.x(is), Lay.x(ie)
  local _, loop_end = PR.loop_range(PR.take)
  local xl0 = loop_end and Lay.x(loop_end)
  rect(0, y, gfx.w, h, C.panel)
  rect(0, y + h - 1, gfx.w, 1, C.border)
  -- time selection (REAPER's), selected time
  if Lay.ts then
    local xs, xe = max(nx, Lay.x(Lay.ts)), min(nx + nw, Lay.x(Lay.te))
    if xe > xs then rect(xs, y, xe - xs, h - 1, C.accent, 0.3) end
  end
  for _, bar in ipairs(Lay.bars) do
    local x = bar.x
    if x >= nx then
      rect(x, y + px(8), 1, h - px(8), C.faint)
      if PR.zoom * (bar.qe - bar.qs) > px(30) or bar.mi % 4 == 0 then
        local label = tostring(bar.mi + 1)
        local left, right = x + px(3), x + px(3) + gfx.measurestr(label)
        local function overlaps_handle(hx)
          return hx >= nx - px(6) and hx <= nx + nw + px(6)
            and left <= hx + px(6) and right >= hx - px(6)
        end
        if not (overlaps_handle(xs) or overlaps_handle(xe) or (xl0 and overlaps_handle(xl0))) then
          text(label, left, y, px(40), h, C.text, 4, 2)
        end
      end
    end
  end
  Draw.stretch_markers(y, h)
  -- the clip: start / end handles, loop. A looped clip longer than its loop: the bar is the loop (its start
  -- to its end, strong) and what repeats it to the clip's end (faint); the main end handle is the loop's end
  -- (dragged: the loop's length), a small one the clip's end
  local looped = PR.item and r.GetMediaItemInfo_Value(PR.item, "B_LOOPSRC") == 1
  local ls, le = PR.loop_range(PR.take)
  local by = y + h - px(5)
  local function bar(qa, qb, color, alpha)
    local xa, xb = max(nx, Lay.x(qa)), min(nx + nw, Lay.x(qb))
    if xb > xa then rect(xa, by, xb - xa, px(4), color, alpha) end
  end
  if le then
    bar(max(ls, is), le, C.on, 0.9)
    bar(le, ie, C.on, 0.35)
  elseif xe > nx and xs < nx + nw then
    bar(is, ie, looped and C.on or C.faint, looped and 0.9 or 0.6)
  end
  local function handle(x, id, tip, small)
    if x < nx - px(6) or x > nx + nw + px(6) then return false end
    local hover = inrect(M.x, M.y, x - px(5), y, px(10), h) and (not active or active.id == id)
    local lit = hover or (active and active.id == id)
    col(lit and C.text or (small and C.faint or C.on))
    local sz = small and px(3) or px(5)
    gfx.triangle(x, by - (small and px(4) or px(6)), x - sz, by + px(3), x + sz, by + px(3))
    if hover then
      status = tip
      Cur.set(id == "clipstart" and "clip_l" or "clip_r")
    end
    return hover
  end
  local xl = le and Lay.x(le)
  local hs = handle(xs, "clipstart", "Clip start - drag to move it (the notes stay where they are)")
  -- (the loop's end before the clip's: when both are close, the loop's end is the one taken)
  local hl = xl and handle(xl, "loopend", "Loop end - drag to change the loop's length (the clip repeats it to its end)")
  local he = not hl and handle(xe, "clipend", le and "Clip end - drag to extend or shorten the clip (it repeats the loop)"
    or "Clip end - drag to extend or shorten the clip", le ~= nil)
  local hover = inrect(M.x, M.y, nx, y, nw, h)
  if hover and M.lpress and not active then
    PR.hide_edit_cursor = nil
    if hl then
      active = { id = "loopend", base = ls }
    elseif he then
      active = { id = "clipend" }
    elseif hs then
      active = { id = "clipstart" }
    else
      active = { id = "ruler", q0 = Lay.qn(M.x), x0 = M.x }
      if not M.shift then
        local cq = M.alt and Lay.qn(M.x) or PR.snap(Lay.qn(M.x))
        r.SetEditCurPos(r.TimeMap2_QNToTime(0, cq), false, false)
      end
    end
  end
  if active and active.id == "loopend" and PR.take then
    Cur.set("clip_r")
    if M.lb then
      if M.x > nx + nw - px(8) then PR.qn0 = PR.qn0 + max(1 / 64, (M.x - nx - nw + px(8)) / PR.zoom * 0.12) end
      local q = M.alt and Lay.qn(M.x) or PR.snap(Lay.qn(M.x), true)
      local want = max(1 / 64, q - active.base)
      if abs(want - (active.len or -1)) > 1e-6 then
        local got = PR.set_loop_len(PR.take, active.base, want)
        if got then
          active.len, active.changed = want, true
          PR.hash = nil
          r.UpdateArrange()
          status = ("Loop: %g beats"):format(floor(got * 1000 + 0.5) / 1000)
        end
      end
    end
    if M.lrel and active.changed then r.Undo_OnStateChange_Item(0, "Piano roll: loop length", PR.item) end
  end
  if active and (active.id == "clipend" or active.id == "clipstart") and PR.item then
    Cur.set(active.id == "clipstart" and "clip_l" or "clip_r")
    if M.lb then
      -- Pan while dragging past the viewport so the left boundary can be
      -- extended without first zooming out. MIDI_SetItemExtents keeps note times.
      if active.id == "clipstart" and M.x < nx + px(8) then
        PR.qn0 = PR.qn0 - max(1 / 64, (nx + px(8) - M.x) / PR.zoom * 0.12)
      elseif active.id == "clipend" and M.x > nx + nw - px(8) then
        PR.qn0 = PR.qn0 + max(1 / 64, (M.x - nx - nw + px(8)) / PR.zoom * 0.12)
      end
      local q = M.alt and Lay.qn(M.x) or PR.snap(Lay.qn(M.x), true)
      q = max(0, q)
      local ok = false
      if active.id == "clipend" and q > is + 1e-3 and abs(q - ie) > 1e-6 then
        ok = r.MIDI_SetItemExtents(PR.item, is, q)
      elseif active.id == "clipstart" and q < ie - 1e-3 and abs(q - is) > 1e-6 then
        ok = r.MIDI_SetItemExtents(PR.item, q, ie)
      end
      if ok then
        active.changed = true
        PR.hash = nil
        r.UpdateArrange()
      end
    end
    if M.lrel and active.changed then r.Undo_OnStateChange_Item(0, "Piano roll: clip length", PR.item) end
  end
  if active and active.id == "ruler" then
    local q = M.alt and Lay.qn(M.x) or PR.snap(Lay.qn(M.x))
    if M.lb and abs(M.x - active.x0) > px(3) then
      local anchor = M.alt and active.q0 or PR.snap(active.q0)
      local qa, qb = min(anchor, q), max(anchor, q)
      if qb > qa and (qa ~= active.qa or qb ~= active.qb) then
        active.qa, active.qb = qa, qb
        PR.set_time(qa, qb)
        -- the notes in the selected time are selected with it (all pitches); the time stays as dragged
        local list = {}
        for _, n in ipairs(PR.notes) do
          if not n.hidden and n.qs < qb - 1e-6 and n.qe > qa + 1e-6 then list[#list + 1] = n end
        end
        PR.select_only(list)
      end
      active.moved = true
    end
    if M.lrel and not active.moved then
      r.SetEditCurPos(r.TimeMap2_QNToTime(0, q), false, false)
      r.GetSet_LoopTimeRange(true, false, 0, 0, false)    -- a click clears the time selection
    end
  end
end

-- the time selection across the notes and lanes
-- selects time with the notes: a click on empty space selects that grid cell, a marquee its range
function PR.set_time(qa, qb)
  if qb <= qa then
    r.GetSet_LoopTimeRange(true, false, 0, 0, false)
    Lay.ts, Lay.te = nil, nil
    return
  end
  r.GetSet_LoopTimeRange(true, false, r.TimeMap2_QNToTime(0, qa), r.TimeMap2_QNToTime(0, qb), false)
  Lay.ts, Lay.te = qa, qb          -- (drawn this very frame)
end

-- Note Stretch markers: a pair under the ruler, by default at the start of the first selected note and
-- the start of the last one (whatever the time selection), when 2+ notes are selected. Drag one: the selected
-- notes stretch / compress between them (to the grid; alt: free; past the other one the order mirrors).
-- Shift+drag: only the marker moves (a new anchor), with a line down the notes, snapping to the grid and to
-- note starts / ends (alt: free)
function PR.stretch_anchors()
  local sel = PR.sel_notes()
  if #sel < 2 then
    PR.anch = nil
    return nil
  end
  local a, b, last_end = math.huge, -math.huge, -math.huge
  local sig = {}
  -- (keyed by where the notes are now - also mid-drag, before REAPER has them: the markers move with them)
  for _, n in ipairs(sel) do
    a, b, last_end = min(a, n.qs), max(b, n.qs), max(last_end, n.qe)
    sig[#sig + 1] = n.ch .. ":" .. n.pitch .. ":" .. string.format("%.6f:%.6f", n.qs, n.qe)
  end
  if b - a < 1e-6 then b = last_end end      -- (all starting together - a chord: to its end)
  local key = table.concat(sig, "|")
  if PR.anch and PR.anch.key == key then return PR.anch end
  PR.anch = { key = key, a = a, b = b }
  return PR.anch
end

function Draw.stretch_markers(y, h)
  local nx, nw = Lay.nx, Lay.nw
  local an = (active and active.id == "smark") and PR.anch or PR.stretch_anchors()
  if not an then return end
  local my = y + h - px(9)
  for _, which in ipairs({ "a", "b" }) do
    local q = an[which]
    local x = floor(Lay.x(q) + 0.5)
    if x >= nx - px(5) and x <= nx + nw + px(5) then
      local on = active and active.id == "smark" and active.which == which
      local hover = inrect(M.x, M.y, x - px(5), y + px(3), px(10), h - px(3)) and (not active or on)
      -- a small flag pointing down
      local color = (hover or on) and C.text or mix(C.text, C.panel, 0.35)
      col({ 0.1, 0.1, 0.1 }, 0.7)
      gfx.rect(x - px(4), my - 1, px(9), px(6), 1)
      col(color)
      gfx.rect(x - px(3), my, px(7), px(4), 1)
      gfx.triangle(x - px(3), my + px(4), x + px(3), my + px(4), x, my + px(7))
      if hover and not active then
        status = "Note stretch marker - drag: stretch the selected notes (shift: move only the marker, alt: off the grid)"
        Cur.set("hmove")
      end
      if hover and M.lpress and not active then
        local orig = {}
        for _, n in ipairs(PR.sel_notes()) do orig[n] = { qs = n.qs, qe = n.qe, pitch = n.pitch, vel = n.vel } end
        active = { id = "smark", which = which, A = an.a, B = an.b, orig = orig, x0 = M.x, shift = M.shift, ts0 = { PR.time_now() } }
      end
    end
  end
  if not (active and active.id == "smark") then return end
  local gesture = active
  Cur.set("hmove")
  if M.lb and abs(M.x - gesture.x0) > px(2) then gesture.moved = true end
  if M.lb and gesture.moved then
    if M.x < nx + px(8) then
      PR.qn0 = PR.qn0 - max(1 / 64, (nx + px(8) - M.x) / PR.zoom * 0.12)
    elseif M.x > nx + nw - px(8) then
      PR.qn0 = PR.qn0 + max(1 / 64, (M.x - nx - nw + px(8)) / PR.zoom * 0.12)
    end
    local q = Lay.qn(M.x)
    if not M.alt then q = PR.snap(q, true) end
    if gesture.shift then
      -- shift: the anchor moves, the notes stay; it snaps to note starts / ends too (within 8 px), with a line
      -- down the notes to line it up (alt: free)
      if not M.alt then
        local raw, best, bd = Lay.qn(M.x), nil, px(8)
        for _, n in ipairs(PR.notes) do
          if not n.hidden then
            for _, e in ipairs({ n.qs, n.qe }) do
              local d = abs(Lay.x(e) - Lay.x(raw))
              if d < bd then best, bd = e, d end
            end
          end
        end
        if best then q = best end
      end
      PR.anch[gesture.which] = q
      local gx = floor(Lay.x(q) + 0.5)
      if gx >= Lay.nx and gx <= Lay.nx + Lay.nw then rect(gx, Lay.ny, 1, Lay.nh, C.text, 0.65) end
      status = "Stretch marker at " .. string.format("%.2f", q)
    else
      local A, B = gesture.A, gesture.B
      local A2, B2 = A, B
      if gesture.which == "a" then A2 = q else B2 = q end
      if abs(B2 - A2) < 1e-3 then B2 = A2 + ((B > A) and 1e-3 or -1e-3) end
      local factor = (B2 - A2) / (B - A)
      if factor ~= gesture.wkey then
        gesture.wkey = factor
        for n, o in pairs(gesture.orig) do
          local s_, e_ = A2 + (o.qs - A) * factor, A2 + (o.qe - A) * factor
          if s_ > e_ then s_, e_ = e_, s_ end
          n.qs, n.qe = s_, e_
        end
        gesture.dirty = true
        local ta, tb = math.huge, -math.huge
        for n in pairs(gesture.orig) do ta, tb = min(ta, n.qs), max(tb, n.qe) end
        if tb > ta then PR.set_time(ta, tb) end
        PR.anch.a, PR.anch.b = A2, B2
      end
      if gesture.dirty and r.time_precise() - (gesture.wt or 0) > 0.15 then PR.flush_drag(gesture) end
      status = string.format("Stretch x%.2f%s", abs(factor), factor < 0 and " (mirrored)" or "")
    end
  end
  if M.lrel and gesture.moved and not gesture.shift then
    PR.flush_drag(gesture, true)
    PR.commit("stretch notes")
    PR.ts_record("Piano roll: stretch notes", gesture.ts0, { PR.time_now() })
    PR.anch = nil
  end
end

function Draw.time_sel(y, h)
  if not Lay.ts or not cfg.ts_on_roll then return end
  local nx, nw = Lay.nx, Lay.nw
  local xs, xe = max(nx, Lay.x(Lay.ts)), min(nx + nw, Lay.x(Lay.te))
  if xe > xs then
    rect(xs, y, xe - xs, h, { 1, 1, 1 }, 0.035)
    rect(xs, y, 1, h, C.accent, 0.3)
    rect(xe, y, 1, h, C.accent, 0.3)
  end
end

-- vertical grid lines (grid, beats, bars) in a strip
-- the grid lines' colors (bar, beat, finer): auto = they stand out from the background however dark or
-- light it is (on a dark one brighter grays); theme = REAPER's MIDI editor grid colors; custom = a brightness
function Draw.grid_cols()
  local key = cfg.grid_style .. ":" .. tostring(cfg.grid_bright) .. ":" .. table.concat(C.bg, ",")
  if Draw.gc_key == key then return Draw.gc end
  local bar, beat, sub
  if cfg.grid_style == "theme" then
    bar = theme_rgb("midi_grid1", nil)
    beat = theme_rgb("midi_grid2", nil)
    sub = theme_rgb("midi_grid3", nil)
  end
  if not (bar and beat and sub) then
    local dark = lum(C.bg) < 0.5
    local k = cfg.grid_style == "custom" and clamp(cfg.grid_bright, 5, 100) / 50 or 1
    -- (how far from the background: more on very dark ones, where thin lines vanish)
    local boost = dark and (1 + clamp((0.25 - lum(C.bg)) * 3, 0, 0.6)) or 1
    local to = dark and { 1, 1, 1 } or { 0, 0, 0 }
    bar = mix(C.bg, to, clamp(0.30 * k * boost, 0, 1))
    beat = mix(C.bg, to, clamp(0.17 * k * boost, 0, 1))
    sub = mix(C.bg, to, clamp(0.09 * k * boost, 0, 1))
  end
  Draw.gc_key, Draw.gc = key, { bar = bar, beat = beat, sub = sub }
  return Draw.gc
end

-- alternating background: every other bar (or every other two / four bars) a little darker
function Draw.bar_shade(y, h)
  local n = cfg.bar_shade
  if n < 1 then return end
  local nx, nw = Lay.nx, Lay.nw
  for _, bar in ipairs(Lay.bars) do
    if floor(bar.mi / n) % 2 == 1 then
      local a, b = max(nx, Lay.x(bar.qs)), min(nx + nw, Lay.x(bar.qe))
      -- (a block of several bars is one band: its bars are drawn next to each other, no seams)
      if b > a then rect(a, y, b - a, h, { 0, 0, 0 }, 0.11) end
    end
  end
end

function Draw.vgrid(y, h, bar_a)
  Draw.bar_shade(y, h)
  local gc = Draw.grid_cols()
  for _, l in ipairs(Lay.vl) do rect(l.x, y, 1, h, l.beat and gc.beat or gc.sub, 1) end
  local nx, nw = Lay.nx, Lay.nw
  for _, b in ipairs(Lay.bars) do
    if b.x >= nx and b.x < nx + nw then rect(b.x, y, 1, h, gc.bar, 1) end
  end
end

-- set an event's value / position (lane units)
function PR.set_ev(L, ev, ppq, v)
  v = floor(clamp(v, L.lo, L.hi) + 0.5)
  local m2, m3 = ev.m2, ev.m3
  if L.msg == 0xE0 then
    local u = v + 8192
    m2, m3 = u & 127, (u >> 7) & 127
  elseif L.msg == 0xD0 then
    m2 = v
  else m3 = v end
  r.MIDI_SetCC(PR.take, ev.i, nil, nil, ppq, nil, nil, m2, m3, true)
  -- (setting an event can reset its curve shape to square: it keeps its own)
  if ev.shape and r.MIDI_SetCCShape then r.MIDI_SetCCShape(PR.take, ev.i, ev.shape, ev.bz or 0, true) end
  ev.m2, ev.m3 = m2, m3
  if ppq then ev.ppq, ev.qn = ppq, PR.qn_of(ppq) end
end

function PR.sel_ccs()
  local t = {}
  for _, ev in ipairs(PR.ccs) do
    if ev.sel then t[#t + 1] = ev end
  end
  return t
end
function PR.select_ccs(list)
  local want = {}
  for _, ev in ipairs(list) do want[ev] = true end
  for _, ev in ipairs(PR.ccs) do
    if (ev.sel or false) ~= (want[ev] or false) then
      ev.sel = want[ev] or false
      r.MIDI_SetCC(PR.take, ev.i, ev.sel, nil, nil, nil, nil, nil, nil, true)
    end
  end
end

-- REAPER's bezier (measured with Envelope_Evaluate, exact to 1e-5): a cubic bezier from (0, 0) to (1, 1) with
-- the control points (1/4 + 3/4 tz, 1/8 (1 - tz)) and (3/4 + 1/4 tz, 7/8 (1 - tz)); +1 = slow start, -1 the
-- same curve turned around
function PR.bezier_f(tz, t)
  if tz < 0 then return 1 - PR.bezier_f(-tz, 1 - t) end
  local x1, y1, x2, y2 = 0.25 + 0.75 * tz, 0.125 * (1 - tz), 0.75 + 0.25 * tz, 0.875 * (1 - tz)
  local lo, hi = 0, 1
  for _ = 1, 30 do
    local s = (lo + hi) / 2
    local u = 1 - s
    if 3 * x1 * s * u * u + 3 * x2 * s * s * u + s * s * s < t then lo = s else hi = s end
  end
  local s = (lo + hi) / 2
  local u = 1 - s
  return 3 * y1 * s * u * u + 3 * y2 * s * s * u + s * s * s
end

-- REAPER's CC shapes (0..5): how a point's value runs to the next point
PR.CC_SHAPE_NAMES = { "Square (steps)", "Linear (lines)", "Slow start / end", "Fast start", "Fast end", "Bezier" }
function PR.shape_f(shape, tension, t)
  if shape == 1 then
    return t
  elseif shape == 2 then
    return t * t * (3 - 2 * t)                  -- slow start / end
  elseif shape == 3 then
    return 1 - (1 - t) ^ 3                      -- fast start
  elseif shape == 4 then
    return t ^ 3                                -- fast end
  elseif shape == 5 then
    return PR.bezier_f(clamp(tension or 0, -1, 1), clamp(t, 0, 1))
  end
  return 0                                                           -- square: holds, then jumps
end

-- new points: lines, except switch CCs (sustain, portamento, sostenuto, soft, legato, hold 2)
function PR.default_shape(L)
  if L.msg == 0xB0 and L.cc and L.cc >= 64 and L.cc <= 69 then return 0 end
  return 1
end

function PR.set_shape(ev, shape)
  if not r.MIDI_SetCCShape then return end
  r.MIDI_SetCCShape(PR.take, ev.i, shape, 0, true)
  ev.shape, ev.bz = shape, 0
end

-- a lane's value when nothing is set (the gray line): pitch bend / MPE pitch: center, slide 64, the
-- controllers with a known default theirs, else 0
PR.CC_DEFAULT = { [7] = 100, [8] = 64, [10] = 64, [11] = 127, [74] = 64 }
function PR.lane_default(L)
  if L.mid then return L.mid end
  if L.key == "mpe_slide" then return 64 end
  if L.cc and PR.CC_DEFAULT[L.cc] then return PR.CC_DEFAULT[L.cc] end
  return L.lo or 0
end

-- the lane's value just before / after a time (its default where nothing is set)
function PR.cc_value_at(L, ch, q, after)
  local best, bq
  for _, ev in ipairs(PR.ccs) do
    local v = PR.ev_val(L, ev, ch)
    if v then
      if after then
        if ev.qn > q + 1e-6 and (not bq or ev.qn < bq) then best, bq = v, ev.qn end
      else
        if ev.qn < q - 1e-6 and (not bq or ev.qn > bq) then best, bq = v, ev.qn end
      end
    end
  end
  return best or PR.lane_default(L)
end

-- Insert Shape: one cycle of a shape over a..b, scaled to the lane's range (ramps / ADSR join
-- the value before / after); what was in a..b is replaced
PR.SHAPES = { { "sine", "Sine" }, { "tri", "Triangle" }, { "saw", "Sawtooth" }, { "isaw", "Inverse sawtooth" }, { "square", "Square" },
  "-", { "rup", "Ramp up (from the value before)" }, { "rdown", "Ramp down (from the value before)" },
  { "rupto", "Ramp up (to the value after)" }, { "rdownto", "Ramp down (to the value after)" }, { "adsr", "ADSR" } }
function PR.cc_insert_shape(L, ch, a, b, kind)
  if not PR.take or b <= a then return end
  local span = L.hi - L.lo
  local ub = (PR.cc_value_at(L, ch, a, false) - L.lo) / span
  local ua = (PR.cc_value_at(L, ch, b, true) - L.lo) / span
  local tick = (b - a) / 4096
  local points = {}           -- { f = 0..1 (or an exact q), u = 0..1, shape }
  local function P(f, u, shape, q) points[#points + 1] = { q = q or (a + f * (b - a)), u = clamp(u, 0, 1), shape = shape } end
  if kind == "sine" then
    -- 5 points, the quarters curved (fast start towards a peak, fast end away from it): a sine
    P(0, 0.5, 3)
    P(0.25, 1, 4)
    P(0.5, 0.5, 3)
    P(0.75, 0, 4)
    P(1, 0.5, 1)
  elseif kind == "tri" then
    P(0, 0, 1)
    P(0.5, 1, 1)
    P(1, 0, 1)
  elseif kind == "saw" then
    P(0, 0, 1)
    P(1, 1, 0, b - tick)
    P(1, 0, 1)
  elseif kind == "isaw" then
    P(0, 1, 1)
    P(1, 0, 0, b - tick)
    P(1, 1, 1)
  elseif kind == "square" then
    P(0, 1, 0)
    P(0.5, 0, 0)
    P(1, 1, 0, b - tick)
    P(1, ua, 1)
  elseif kind == "rup" then
    P(0, ub, 1)
    P(1, 1, 1)
  elseif kind == "rdown" then
    P(0, ub, 1)
    P(1, 0, 1)
  elseif kind == "rupto" then
    P(0, 0, 1)
    P(1, ua, 1)
  elseif kind == "rdownto" then
    P(0, 1, 1)
    P(1, ua, 1)
  elseif kind == "adsr" then
    P(0, ub, 1)
    P(0.12, 1, 1)
    P(0.32, 0.6, 1)
    P(0.8, 0.6, 1)
    P(1, ua, 1)
  end
  -- out with the old, in with the new
  local del = {}
  for _, ev in ipairs(PR.ccs) do
    if PR.ev_val(L, ev, ch) and ev.qn >= a - 1e-6 and ev.qn <= b + 1e-6 then del[#del + 1] = ev end
  end
  PR.delete_ccs(del)
  local want = {}
  for _, p_ in ipairs(points) do
    local ppq = PR.ppq_of(p_.q)
    PR.insert_ev(L, ppq, L.lo + p_.u * span, ch or cfg.chan)
    want[#want + 1] = { ppq = ppq, shape = p_.shape }
  end
  r.MIDI_Sort(PR.take)
  PR.reload_ccs()
  for _, ev in ipairs(PR.ccs) do
    if PR.ev_val(L, ev, ch) then
      for _, w in ipairs(want) do
        if abs(ev.ppq - w.ppq) < 0.6 then
          PR.set_shape(ev, w.shape)
          break
        end
      end
    end
  end
  PR.commit("insert shape")
end

-- the channel the ordinary lanes show / edit: MPE: the master channel (each note's own bends are its
-- expression, not the lane's); a channel filter: that one; else all
function PR.lane_ch()
  if cfg.mpe then return cfg.chan end
  if cfg.filter_ch >= 0 then return cfg.filter_ch end
  return nil
end

-- a lane's events as screen points (sorted by time)
function Draw.cc_points(L, ch, mn, vy)
  local evs = {}
  for _, ev in ipairs(PR.ccs) do
    local v = PR.ev_val(L, ev, ch)
    if v and (not L.mpe or (mn and ev.ppq >= mn.s and ev.ppq <= mn.e)) then
      evs[#evs + 1] = { ev = ev, x = Lay.x(ev.qn), y = vy(v), v = v }
    end
  end
  return evs
end

-- the curve through the points, with each point's shape; the last value holds to x_end
function Draw.cc_curve(evs, x_end, color, alpha)
  col(color, alpha)
  local x_lo, x_hi = Lay.nx, Lay.nx + Lay.nw
  -- the curve as vertices; vertices in the same pixel column become one vertical line (thousands of
  -- points zoomed out cost no more than the window is wide)
  local gx, gy0, gy1, gfirst, glast
  local lx, ly
  local function flush()
    if not gx then return end
    if lx then Lay.seg(lx, ly, gx, gfirst) end
    if gy1 > gy0 then Lay.seg(gx, gy0, gx, gy1) end
    lx, ly = gx, glast
    gx = nil
  end
  local function vert(x, y)
    if x < x_lo - 1 then
      lx, ly = x, y
      return
    end
    local col_ = floor(x)
    if gx and col_ == gx then
      if y < gy0 then gy0 = y end
      if y > gy1 then gy1 = y end
      glast = y
    else
      flush()
      gx, gy0, gy1, gfirst, glast = col_, y, y, y, y
    end
  end
  -- before the first point the line holds its value from the clip's start
  local first = evs[1]
  if first and first.x > x_lo then
    local cs = Lay.x((PR.item_range()))
    if first.x > cs then Lay.seg(max(x_lo, cs), first.y, first.x, first.y) end
  end
  for k, point in ipairs(evs) do
    local nx_ = evs[k + 1]
    if point.x > x_hi then break end
    if nx_ and nx_.x < x_lo then
      lx, ly = nil, nil
    else
      vert(point.x, point.y)
      if nx_ then
        local shp = point.ev.shape or 0
        if shp == 0 then
          vert(nx_.x, point.y)
        elseif shp ~= 1 then
          local n = clamp(floor((nx_.x - point.x) / px(4)), 1, 48)
          for s = 1, n - 1 do
            local t = s / n
            vert(point.x + (nx_.x - point.x) * t, point.y + (nx_.y - point.y) * PR.shape_f(shp, point.ev.bz, t))
          end
        end
      else
        vert(min(x_end, x_hi), point.y)
      end
    end
  end
  flush()
end

-- the curve's height at x (to tell a click on the line from a click on empty space)
function Draw.cc_y_at(evs, x)
  local prev
  for _, point in ipairs(evs) do
    if point.x > x then
      if not prev then return nil end
      local shp = prev.ev.shape or 0
      if shp == 0 then return prev.y end
      local t = (x - prev.x) / max(1e-9, point.x - prev.x)
      return prev.y + (point.y - prev.y) * PR.shape_f(shp, prev.ev.bz, t)
    end
    prev = point
  end
  return prev and prev.y
end

-- a CC area: a lane below the notes, or the lane shown ON the roll. Editing:
-- click a point = select (shift: add) and drag the selection; click on empty space = a new point
-- (dragged while held); alt+click or double-click a point = delete it; right-drag = marquee
-- (right-click alone = lane menu); B = draw mode (freehand, shift: line); alt = no grid.
-- With lively envelope editing, line movement starts with Alt (Ctrl+Alt curves it).
-- The velocity lane: drag a stem, right-drag = select notes, draw mode = paint.
-- a pitch lane's value grid: a line per semitone (every 2nd, 3rd, 6th or 12th where they
-- would crowd), octaves stronger, labeled at the left where there is room
function Draw.semitone_grid(L, ax, ay, aw, ah, vy)
  local range = PR.lane_semis(L)
  local per = (ah - px(4)) / (2 * range)
  local step = 1
  for _, k in ipairs({ 1, 2, 3, 6, 12, 24 }) do
    step = k
    if per * k >= px(4) then break end
  end
  local label_step = step
  for _, k in ipairs({ 1, 2, 3, 6, 12, 24, 48 }) do
    if k >= step and k % step == 0 then
      label_step = k
      if per * k >= px(11) then break end
    end
  end
  gfx.setfont(2)
  for st = -floor(range / step) * step, range, step do
    local y = floor(vy(PR.semi_raw(L, st)) + 0.5)
    local strong = st % 12 == 0
    rect(ax, y, aw, 1, mix(C.panel, C.text, st == 0 and 0.3 or (strong and 0.17 or 0.08)))
    if st % label_step == 0 and st ~= range and st ~= -range then
      text(st == 0 and "0" or string.format("%+d", st), ax + px(3), y - px(6), px(30), px(12), C.faint, 4, 2)
    end
  end
end

-- o: { ch = MPE channel, mn = MPE note, overlay = drawn on the roll, edit = takes the mouse }
function Draw.cc_area(L, id, ax, ay, aw, ah, opts)
  local W = ax + aw
  local mn, ch = opts.mn, opts.ch
  local function vy(v) return ay + ah - px(2) - (v - L.lo) / (L.hi - L.lo) * (ah - px(4)) end
  local function yv(yy) return clamp(L.lo + (ay + ah - px(2) - yy) / (ah - px(4)) * (L.hi - L.lo), L.lo, L.hi) end
  local line_c = opts.overlay and C.marker or C.accent
  local evs = {}
  -- Slide / Pressure on the roll: every note's curve, full height ("big")
  local big = opts.overlay and L.mpe and L.key ~= "mpe_pb"
  -- a lane that hasn't been touched: a gray line at its default value (big: the note under the mouse's
  -- ghost, solid -- the others dashed)
  local function gray_line()
    local dv = PR.lane_default(L)
    if big then col(C.marker, 1) else col(mix(C.text, C.bg, 0.45), opts.overlay and 0.6 or 1) end
    local cs, ce = PR.item_range()
    if L.mpe and mn then cs, ce = mn.qs, mn.qe end          -- (a note's expression: over the note)
    local x0, x1 = max(ax, Lay.x(cs)), min(W, Lay.x(ce))
    if x1 > x0 then gfx.line(x0, vy(dv), x1, vy(dv), 1) end
  end
  -- MPE expanded: every note's expression in its own span, the others dimmed. Slide / Pressure on the roll
  -- ("big") always: each note's curve, a note without points a ghost at the default, to click
  if L.mpe and (big or (cfg.mpe_expand and not opts.overlay)) then
    for _, n in ipairs(PR.notes) do
      if n ~= mn and not n.hidden and not n.copy and (big or n.ch ~= cfg.chan) and Lay.x(n.qe) >= ax and Lay.x(n.qs) <= W then
        local points = {}
        if n.ch ~= cfg.chan then
          for _, ev in ipairs(PR.ccs) do
            local v = ev.ch == n.ch and ev.ppq >= n.s and ev.ppq <= n.e and PR.ev_val(L, ev, n.ch)
            if v then points[#points + 1] = { Lay.x(ev.qn), vy(v) } end
          end
        end
        if #points > 0 then
          col(big and opts.edit and C.marker or Draw.note_color(n), big and 0.85 or 0.55)   -- (edited on the roll: as Pitch's)
          local px0, py0 = max(ax, Lay.x(n.qs)), points[1][2]
          for _, pt in ipairs(points) do
            gfx.line(px0, py0, pt[1], pt[2], 1)
            px0, py0 = pt[1], pt[2]
          end
          gfx.line(px0, py0, min(W, Lay.x(n.qe)), py0, 1)
        elseif big then
          -- (a dashed ghost at the default, as the pitch ghosts)
          col(C.marker, 0.8)
          local dy, xa, xb, dash = vy(PR.lane_default(L)), max(ax, Lay.x(n.qs)), min(W, Lay.x(n.qe)), px(4)
          for xx = xa, xb - 1, 2 * dash do gfx.line(xx, dy, min(xx + dash, xb), dy, 1) end
        end
      end
    end
  end
  if L.mpe and not mn then
    -- (on the roll every note has its own line: no lane-wide one)
    if not opts.overlay then gray_line() end
  elseif L.vel then
    -- louder stems first: in a chord the softer ones stand in front, so every note's dot shows
    -- (last frame's order while it holds the same notes and is still in order: sorting every note
    -- every frame was the largest part of a dense view's redraw)
    local list, stamp = {}, (PR.vel_stamp or 0) + 1
    PR.vel_stamp = stamp
    for _, n in ipairs(PR.view_notes()) do
      if not n.hidden then
        list[#list + 1] = n
        n.vel_in = stamp
      end
    end
    local last = PR.vel_order
    if last and #last == #list then
      for i, n in ipairs(last) do
        local b = last[i + 1]
        if n.vel_in ~= stamp or (b and (b.vel > n.vel or (b.vel == n.vel and n.sel and not b.sel))) then
          last = nil
          break
        end
      end
    else last = nil end
    if last then
      list = last
    else
      table.sort(list, function(a, b)
      if a.vel ~= b.vel then return a.vel > b.vel end
      return (not a.sel) and b.sel
    end)
    end
    PR.vel_order = list
    for _, n in ipairs(list) do
      local x = Lay.x(n.qs)
      if x >= ax and x <= W then
        local color = opts.overlay and C.marker or Draw.note_color(n)
        local y = vy(n.vel)
        -- (down to the lane's floor: the lane's area is inset 3 px, which left a bare strip below every stem)
        rect(x, y, max(2, px(2)), ay + ah + (opts.overlay and 0 or px(3)) - y, color, opts.overlay and 0.45 or 1)
        if not opts.overlay then
          -- a dot on top, like the points of the other lanes
          col(n.sel and C.text or color)
          gfx.circle(x + max(2, px(2)) / 2 - 0.5, y, px(n.sel and 3 or 2.5), 1, 1)
        end
      end
    end
  else
    if PR.lane_semis(L) and not opts.overlay then Draw.semitone_grid(L, ax, ay, aw, ah, vy) end
    evs = Draw.cc_points(L, ch, mn, vy)
    if #evs == 0 then gray_line() end
    Draw.cc_curve(evs, L.mpe and Lay.x(mn.qe) or W, line_c, opts.overlay and (opts.edit and 0.95 or 0.6) or 1)
    -- the points: hidden where they are packed closer than 6 px (the line shows them), selected ones always
    local lastx, lasty = -1e9, -1e9
    for _, point in ipairs(evs) do
      if point.x >= ax and point.x <= W then
        if point.ev.sel or point.x - lastx >= px(6) or abs(point.y - lasty) >= px(6) then
          col(point.ev.sel and C.text or line_c, opts.overlay and not opts.edit and 0.6 or 1)
          gfx.circle(point.x, point.y, px(point.ev.sel and 3 or 2), 1, 1)
          if not point.ev.sel then lastx, lasty = point.x, point.y end
        end
      elseif point.x > W then break end
    end
    if L.mpe and mn and not opts.overlay then
      local x0, x1 = Lay.x(mn.qs), Lay.x(mn.qe)
      if x0 >= ax then rect(x0, ay, 1, ah, C.accent, 0.6) end
      if x1 >= ax and x1 <= W then rect(x1, ay, 1, ah, C.accent, 0.6) end
    end
  end
  if not opts.edit or (opts.overlay and L.vel) then return end

  -- mouse : a point = select / drag it; the line between two points =
  -- lively: click and immediately drag a new point, Alt+drag the segment; regular: drag the
  -- segment and double-click to add a point; empty space =
  -- marquee; double-click = add a point; alt+click / double-click a point = delete; B = draw mode
  local mine = active and active.li == id
  -- (points at the very top / bottom can be grabbed a little past the area's edges)
  local hover = inrect(M.x, M.y, ax, ay - px(3), aw, ah + px(6)) and (not active or mine)
  local function snapq(q) return M.alt and q or PR.snap(q) end
  local mid_v = L.mid or (L.msg == 0xB0 and 64 or (L.msg == 0xD0 and 64 or nil))
  -- A small magnetic center for coarse edits; fine edits and an Alt-started drag remain exact.
  -- a pitch lane locks to whole semitones instead (PR.pitch_st; Shift, Alt or Ctrl: free)
  local semis = PR.lane_semis(L)
  local function center(v)
    if semis and not (mine and active.alt_drag) then return PR.semi_raw(L, PR.pitch_st(PR.raw_semi(L, v))) end
    if M.alt or M.shift or (mine and active.alt_drag) then return v end
    if mid_v and abs(vy(v) - vy(mid_v)) <= px(3) then return mid_v end
    return v
  end
  local function fmt_v(v)
    if semis then
      local st = PR.raw_semi(L, v)
      return abs(st - floor(st + 0.5)) < 0.005 and string.format("%+d st", floor(st + 0.5)) or string.format("%+.2f st", st)
    end
    v = floor(v + 0.5)
    if L.msg == 0xE0 then return string.format("%+d", v) end
    return tostring(v)
  end
  local near, nd
  for _, ev in ipairs(evs) do
    local dx_, dy_ = abs(ev.x - M.x), abs(ev.y - M.y)
    if dx_ <= px(6) and dy_ <= px(7) then
      local d = dx_ * dx_ + dy_ * dy_
      if not nd or d < nd then near, nd = ev, d end
    end
  end
  -- a time selection over the lane gets handles - top / bottom center: scale the values, left /
  -- right center: stretch in time, corners: skew (shift: fine, alt: mirror on the opposite handle)
  local hs, hh
  local inside_pts = false
  if Lay.ts and Lay.te then
    for _, e in ipairs(evs) do
      if e.ev.qn >= Lay.ts - 1e-6 and e.ev.qn <= Lay.te + 1e-6 then
        inside_pts = true
        break
      end
    end
  end
  -- (only when the selection holds some of this lane's points: there is something to transform)
  if not L.vel and not cfg.draw and inside_pts and (not L.mpe or mn) then
    local x0, x1 = Lay.x(Lay.ts), Lay.x(Lay.te)
    if x1 > ax and x0 < W then
      local yT, yB = ay + px(2), ay + ah - px(2)
      local xm, ym = (x0 + x1) / 2, (yT + yB) / 2
      hs = { tl = { x0, yT }, tc = { xm, yT }, tr = { x1, yT }, ml = { x0, ym }, mr = { x1, ym }, bl = { x0, yB }, bc = { xm, yB }, br = { x1, yB } }
      local over = inrect(M.x, M.y, x0 - px(6), ay - px(3), x1 - x0 + px(12), ah + px(6))
      if over or (mine and active and active.tx) then
        hs.show = true
        if not active then
          for k, h_ in pairs(hs) do
            if type(h_) == "table" and abs(M.x - h_[1]) <= px(6) and abs(M.y - h_[2]) <= px(6) then hh = k end
          end
        end
      end
    end
  end
  -- a point under the mouse comes first - except one right on the selection's edge (the handles are there)
  if near and hh and not (abs(near.ev.qn - Lay.ts) < 1e-4 or abs(near.ev.qn - Lay.te) < 1e-4) then hh = nil end
  if hh then near = nil end
  -- the segment under the mouse: the points left and right of it (after the last point: the hold)
  local seg_a, seg_b
  if not L.vel and not near and #evs > 0 then
    for k, ev in ipairs(evs) do
      if ev.x <= M.x then seg_a, seg_b = k, evs[k + 1] and k + 1 or nil end
    end
    -- (the distance to the line itself, not just above / below it: steep lines are as easy to grab)
    if seg_a or evs[1] then
      local R, best, bx = px(8), nil, nil
      for dx = -R, R, max(1, floor(px(1))) do
        local cy = Draw.cc_y_at(evs, M.x + dx)
        if cy then
          local d = dx * dx + (cy - M.y) ^ 2
          if not best or d < best then best, bx = d, M.x + dx end
        end
      end
      seg_a, seg_b = nil, nil
      if best and best <= R * R then
        for k, ev in ipairs(evs) do
          if ev.x <= bx then seg_a, seg_b = k, evs[k + 1] and k + 1 or nil end
        end
      end
    end
  end
  -- the handles: small squares (the hovered / dragged one bright); while dragging, the reshaped frame
  if hs and hs.show then
    local gesture = mine and active and active.tx and active
    if gesture then
      local function Y(u) return ay + ah - px(2) - u * (ah - px(4)) end
      local nx0, nx1 = Lay.x(gesture.nq0), Lay.x(gesture.nq1)
      col(C.accent, 0.9)
      gfx.line(nx0, Y(gesture.Tl), nx1, Y(gesture.Tr), 1)
      gfx.line(nx0, Y(gesture.Bl), nx1, Y(gesture.Br), 1)
      gfx.line(nx0, Y(gesture.Tl), nx0, Y(gesture.Bl), 1)
      gfx.line(nx1, Y(gesture.Tr), nx1, Y(gesture.Br), 1)
    end
    for k, h_ in pairs(hs) do
      if type(h_) == "table" then
        local on = k == hh or (gesture and gesture.tx == k)
        local sz = on and px(4) or px(3)
        rect(h_[1] - sz, h_[2] - sz, 2 * sz, 2 * sz, on and C.text or C.accent)
      end
    end
  end
  if hh and hover and not active then
    Cur.set((hh == "ml" or hh == "mr") and "hresize" or "vresize")
    status = ({ tc = "Scale the selected values (from the top)", bc = "Scale the selected values (from the bottom)",
      ml = "Stretch the selection in time (left edge)", mr = "Stretch the selection in time (right edge)" })[hh]
      or "Skew: this corner scales its end of the selection"
    status = L.name .. ": " .. status .. " - shift: fine, alt: mirror on the opposite handle"
  end
  if hover and not active and not L.vel and not hh then
    -- hover: the point grows, the segment is drawn thicker
    if near then
      col(C.text)
      gfx.circle(near.x, near.y, px(4), 0, 1)
    elseif seg_a and not cfg.draw then
      local a, b = evs[seg_a], seg_b and evs[seg_b]
      col(line_c)
      if b then
        if (a.ev.shape or 0) == 0 then
          Lay.seg(a.x, a.y - 1, b.x, a.y - 1)
        else
          local n = 24
          local px0, py0 = a.x, a.y
          for s_ = 1, n do
            local t = s_ / n
            local xx, yy = a.x + (b.x - a.x) * t, a.y + (b.y - a.y) * PR.shape_f(a.ev.shape or 0, a.ev.bz, t)
            Lay.seg(px0, py0 - 1, xx, yy - 1)
            px0, py0 = xx, yy
          end
        end
      else
        Lay.seg(a.x, a.y - 1, W, a.y - 1)
      end
    end
  end
  if hover and not active and not hh then
    if cfg.draw then Cur.set("pen") elseif near then
      Cur.set("move")
    elseif seg_a and (not cfg.lively_env or M.alt) then Cur.set("vel") end
    -- (the value only: no instructions)
    status = L.name .. ": " .. (near and not L.vel and fmt_v(near.v) or fmt_v(yv(M.y)))
  end
  local blocked = L.mpe and not mn
  if blocked and hover and not active then status = L.name .. ": select a note to see and edit its expression" end
  -- a new point at q (selected), joined to its neighbors with lines
  local function add_point(q, v)
    local nq = q
    if L.mpe and mn then nq = clamp(nq, mn.qs, mn.qe) end
    local nppq = PR.ppq_of(nq)
    PR.select_ccs({})
    PR.insert_ev(L, nppq, v, ch or cfg.chan)
    r.MIDI_Sort(PR.take)
    PR.reload_ccs()
    local shape = PR.default_shape(L)
    local prev
    for _, ev in ipairs(PR.ccs) do
      if PR.ev_val(L, ev, ch) then
        if abs(ev.ppq - nppq) < 1 then
          PR.select_ccs({ ev })
          PR.set_shape(ev, shape)
          if prev and shape ~= 0 and (prev.shape or 0) == 0 then PR.set_shape(prev, shape) end
          return ev
        end
        prev = ev
      end
    end
  end
  local function grab_selection(q)
    local group = {}
    for _, ev in ipairs(PR.ccs) do
      if ev.sel and PR.ev_val(L, ev, ch) then group[#group + 1] = { ev = ev, q = ev.qn, v = PR.ev_val(L, ev, ch) } end
    end
    return group
  end
  -- (velocity lane + ctrl: the line, also over a handle)
  if hover and hh and M.lpress and not active and not blocked and not (L.vel and M.ctrl) then
    local q0, q1 = Lay.ts, Lay.te
    for _, qq in ipairs({ q0, q1 }) do
      local has = false
      for _, e in ipairs(evs) do
        if abs(e.ev.qn - qq) < 1e-4 then has = true end
      end
      local cy = Draw.cc_y_at(evs, Lay.x(qq))
      if not has and cy then PR.insert_ev(L, PR.ppq_of(qq), yv(cy), ch or cfg.chan) end
    end
    r.MIDI_Sort(PR.take)
    PR.reload_ccs()
    local points = {}
    for _, ev in ipairs(PR.ccs) do
      local v = PR.ev_val(L, ev, ch)
      if v and ev.qn >= q0 - 1e-6 and ev.qn <= q1 + 1e-6 then
        local shp = PR.default_shape(L)
        if (ev.shape or 0) == 0 and shp ~= 0 and ev.qn < q1 - 1e-6 then PR.set_shape(ev, shp) end
        points[#points + 1] = { ev = ev, q = ev.qn, u = (v - L.lo) / (L.hi - L.lo) }
      end
    end
    active = { id = "lane", li = id, tx = hh, pts = points, q0 = q0, q1 = q1, nq0 = q0, nq1 = q1, ly = M.y, acc = 0,
      Tl = 1, Tr = 1, Bl = 0, Br = 0 }
  end
  -- a click in a lane (not on a handle) clears the time selection, (a drag on empty space
  -- then makes a new one when it is let go)
  if hover and M.lpress and not active and not blocked and Lay.ts then PR.set_time(0, 0) end
  if hover and M.lpress and not active and not blocked then
    local q = Lay.qn(M.x)
    if L.vel then
      -- the stem: nearest in time, and of a chord the one whose dot is nearest the mouse
      local best, bd
      for _, n in ipairs(PR.notes) do
        if not n.hidden then
          local dx_ = abs(Lay.x(n.qs) - M.x)
          if dx_ <= px(6) then
            local d = dx_ * 4 + abs(vy(n.vel) - M.y)
            if not bd or d < bd then best, bd = n, d end
          end
        end
      end
      if M.ctrl and not M.dbl and not cfg.draw then
        -- ctrl+drag : a line - the velocities under it follow it (the shape: lane menu)
        active = { id = "lane", li = id, velline = true, x0 = M.x, v0 = yv(M.y), orig = {}, rnd = {} }
      elseif best and not cfg.draw and M.dbl and (cfg.dbl_reset or M.ctrl) then
        -- double-click a stem: the velocity back to 100 (the selection's, when it is part of it)
        local group = best.sel and PR.sel_notes() or { best }
        for _, n in ipairs(group) do r.MIDI_SetNote((n.tk or PR.take), n.i, nil, nil, nil, nil, nil, nil, 100, true) end
        PR.commit("reset velocity")
        active = { id = "swallow" }
      elseif best and not cfg.draw then
        local group = best.sel and PR.sel_notes() or { best }
        local orig = {}
        for _, n in ipairs(group) do orig[n] = n.vel end
        active = { id = "lane", li = id, vel = true, group = group, orig = orig, y0 = M.y, acc = 0, grab = best }
      elseif cfg.draw then
        active = { id = "lane", li = id, velpaint = true, lx = M.x, lv = yv(M.y) }
      else
        active = { id = "lane", li = id, marq = true, left = true, x0 = M.x, y0 = M.y, add = M.shift }
      end
    elseif cfg.draw then
      local v0 = center(yv(M.y))
      active = { id = "lane", li = id, draw = true, q0 = snapq(q), v0 = v0, lq = snapq(q), lv = v0, line = M.shift, ch = ch or cfg.chan }
    elseif near and M.dbl and not M.alt and (cfg.dbl_reset or M.ctrl) then
      -- double-click (ctrl+double-click: always): the point back to the lane's default value
      PR.set_ev(L, near.ev, nil, PR.lane_default(L))
      PR.commit("reset CC point")
      active = { id = "swallow" }
    elseif near and M.dbl then
      -- double-click: delete that point (only that one, also when others are selected); alt+click deletes
      -- it on the release (below) - pressed with alt it can still be dragged
      r.MIDI_DeleteCC(PR.take, near.ev.i)
      PR.commit("delete CC point")
      active = { id = "swallow" }
    elseif seg_a and M.alt and M.dbl and evs[seg_a] and (evs[seg_a].ev.shape or 0) >= 2 then
      -- alt+double-click on a curved segment: straight again
      PR.set_shape(evs[seg_a].ev, 1)
      PR.commit("straighten CC curve")
      active = { id = "swallow" }
    elseif M.alt and M.dbl then
      -- alt+double-click on the line / empty space: a point
      add_point(snapq(q), yv(M.y))
      PR.commit("add CC point")
      active = { id = "swallow" }
    elseif seg_a and M.dbl and not M.alt then
      if cfg.lively_env then
        active = { id = "swallow" }     -- the first click already put a point there
      else
        local cy = Draw.cc_y_at(evs, M.x)
        local ev = add_point(snapq(q), cy and yv(cy) or center(yv(M.y)))
        active = { id = "lane", li = id, move = true, group = grab_selection(q), q0 = q, y0 = M.y,
          x0 = M.x, ly = M.y, fv = 0, anchor = ev, changed = ev ~= nil }
      end
    elseif near then
      -- shift: an unselected point joins the selection on the press (a drag then moves them all); a
      -- selected one leaves it on the release - only if it wasn't dragged (shift+drag moves it again)
      local shift_off = false
      if M.shift then
        if not near.ev.sel then
          near.ev.sel = true
          r.MIDI_SetCC(PR.take, near.ev.i, true, nil, nil, nil, nil, nil, nil, true)
        else shift_off = true end
      elseif not near.ev.sel then PR.select_ccs({ near.ev }) end
      -- the mouse snaps onto the point it grabbed (it then sits exactly under the cursor)
      if r.JS_Mouse_SetPosition and (abs(M.x - near.x) >= 1 or abs(M.y - near.y) >= 1) then
        local sx, sy = gfx.clienttoscreen(floor(near.x + 0.5), floor(near.y + 0.5))
        r.JS_Mouse_SetPosition(sx, sy)
        M.x, M.y = floor(near.x + 0.5), floor(near.y + 0.5)
      end
      q = near.ev.qn
      active = { id = "lane", li = id, move = true, group = grab_selection(q), q0 = q, y0 = M.y, x0 = M.x, ly = M.y, fv = 0, anchor = near.ev,
        alt_del = M.alt and not M.shift, shift_off = shift_off }
    elseif seg_a then
      -- on the line: lively click = an immediately draggable point; otherwise drag the segment
      if cfg.lively_env and not M.alt then
        local cy = Draw.cc_y_at(evs, M.x)
        local ev = add_point(snapq(q), cy and yv(cy) or center(yv(M.y)))
        active = { id = "lane", li = id, move = true, group = grab_selection(q), q0 = q, y0 = M.y,
          x0 = M.x, ly = M.y, fv = 0, anchor = ev, changed = ev ~= nil }
      else
        local a, b = evs[seg_a], seg_b and evs[seg_b]
        local points = { a.ev }
        if b then points[2] = b.ev end
        -- a segment inside the selection moves the whole selection
        if a.ev.sel and (not b or b.ev.sel) then points = PR.sel_ccs() end
        local group = {}
        for _, ev in ipairs(points) do
          if PR.ev_val(L, ev, ch) then group[#group + 1] = { ev = ev, q = ev.qn, v = PR.ev_val(L, ev, ch) } end
        end
        active = { id = "lane", li = id, seg = true, has_b = b ~= nil, group = group, a = a.ev, q = q, y0 = M.y, x0 = M.x, ly = M.y,
          fv = 0, tz = ((a.ev.shape or 0) == 5) and (a.ev.bz or 0) or 0, up = b and b.y < a.y, flat = b and abs(b.y - a.y) < 1,
          alt_click = M.alt, alt_drag = cfg.lively_env and M.alt,
          curve_drag = cfg.lively_env and M.alt and M.ctrl }
      end
    elseif M.dbl then
      local ev = add_point(snapq(q), center(yv(M.y)))
      active = { id = "lane", li = id, move = true, group = grab_selection(q), q0 = q, y0 = M.y, x0 = M.x, changed = ev ~= nil, ly = M.y, fv = 0 }
    elseif #evs == 0 then
      -- an empty lane: a click is a first point (near the middle line: on it; alt: no snap)
      local ev = add_point(snapq(q), center(yv(M.y)))
      active = { id = "lane", li = id, move = true, group = grab_selection(q), q0 = q, y0 = M.y, x0 = M.x, changed = ev ~= nil, ly = M.y, fv = 0 }
    else
      -- empty space: marquee
      if not M.shift then PR.select_ccs({}) end
      active = { id = "lane", li = id, marq = true, left = true, x0 = M.x, y0 = M.y, add = M.shift }
    end
  end
  -- right-drag: marquee (points, or notes by their stems in the velocity lane)
  if hover and M.rpress and not active and not blocked then
    active = { id = "lane", li = id, marq = true, x0 = M.x, y0 = M.y, add = M.shift, pt = near and near.ev, rq = Lay.qn(M.x) }
  end
  if mine and active.marq then
    if (active.left and M.lb) or (not active.left and M.rb) then
      -- the marquee stays inside its area
      local mx, my = clamp(M.x, ax, ax + aw), clamp(M.y, ay, ay + ah)
      local x0, y0 = min(active.x0, mx), min(active.y0, my)
      local w, h = abs(mx - active.x0), abs(my - active.y0)
      active.moved = active.moved or w > px(3) or h > px(3)
      if active.moved then
        Cur.set("marquee")
        rect(x0, y0, w, h, C.accent, 0.15)
        rframe(x0, y0, w, h, 0, C.accent)
        if L.vel then
          local list = active.add and PR.sel_notes() or {}
          for _, n in ipairs(PR.notes) do
            local x = Lay.x(n.qs)
            if not n.hidden and x >= x0 and x <= x0 + w and vy(n.vel) >= y0 and vy(n.vel) <= y0 + h then list[#list + 1] = n end
          end
          PR.select_only(list)
        else
          local list = active.add and PR.sel_ccs() or {}
          for _, e in ipairs(evs) do
            if e.x >= x0 and e.x <= x0 + w and e.y >= y0 and e.y <= y0 + h then list[#list + 1] = e.ev end
          end
          PR.select_ccs(list)
        end
        status = "Select: " .. (L.vel and #PR.sel_notes() or #PR.sel_ccs()) .. " - then Delete (or alt+click one of them) to remove"
      end
    else
      if not active.moved and not active.left then menu_req = { kind = "lanemenu", key = L.key, ch = ch, ev = active.pt, q = active.rq } end
      -- a drag on the lane selects its time too : the handles then shape what's in it
      if active.moved and not L.vel then
        local qa, qb = Lay.qn(min(active.x0, M.x)), Lay.qn(max(active.x0, M.x))
        qa, qb = PR.snap(qa, true), PR.snap(qb, true)
        if qb > qa then PR.set_time(qa, qb) end
      end
      active = nil
    end
  end
  local label     -- the value next to the mouse while dragging
  if mine and active and M.lb and not active.marq then
    -- Keep the hidden cursor hidden even on frames with no movement or a transient modifier-state miss.
    if active.warp and M.shift then Cur.hide = true end
    if active.seg and active.alt_drag then Cur.set(active.curve_drag and "vresize" or "vel") end
    local q, v = Lay.qn(M.x), yv(M.y)
    if L.mpe and mn then q = clamp(q, mn.qs, mn.qe) end
    if active.vel then
      -- (shift: fine - the cursor hides and stays put, only its movement counts, a tenth; let go of
      -- shift or the button and it shows again, on the grabbed note's dot)
      local gesture = active
      Cur.set("vel")
      local d_px = M.dy
      if M.shift and HAS_JS and r.JS_Mouse_SetPosition then
        local sx, sy = r.GetMousePosition()
        if not gesture.warp then
          gesture.warp = { sx = sx, sy = sy }
          d_px = 0
        else
          d_px = (sy - gesture.warp.sy) * 0.1
          if sx ~= gesture.warp.sx or sy ~= gesture.warp.sy then r.JS_Mouse_SetPosition(gesture.warp.sx, gesture.warp.sy) end
        end
        Cur.hide = true
      else
        if gesture.warp then
          Draw.vel_unwarp(gesture, vy)
          d_px = 0
        end
        if M.shift then d_px = d_px * 0.1 end
      end
      gesture.acc = gesture.acc - d_px / (ah - px(4)) * 127
      for _, n in ipairs(gesture.group) do
        local new_value = clamp(floor(gesture.orig[n] + gesture.acc + 0.5), 1, 127)
        if new_value ~= n.vel then
          r.MIDI_SetNote((n.tk or PR.take), n.i, nil, nil, nil, nil, nil, nil, new_value, true)
          n.vel = new_value
        end
      end
      gesture.changed, gesture.moved_any = true, true
      label = "Velocity " .. (gesture.grab or gesture.group[1]).vel
    elseif active.velline then
      Cur.set("pen")
      Draw.vel_line(active, v, ax, aw, vy)
      label = string.format("%d \xe2\x86\x92 %d", floor(active.v0 + 0.5), floor(v + 0.5))
    elseif active.velpaint then
      -- draw mode : the velocities follow the mouse - every note passed since the last frame gets
      -- the value of the stroke where it is
      Cur.set("pen")
      local gesture = active
      local xa, xb = min(gesture.lx, M.x), max(gesture.lx, M.x)
      for _, n in ipairs(PR.notes) do
        local x = not n.hidden and Lay.x(n.qs)
        if x and x >= xa - px(2) and x <= xb + px(2) then
          local t = xb > xa and clamp((x - gesture.lx) / (M.x - gesture.lx), 0, 1) or 1
          local new_value = clamp(floor(gesture.lv + (v - gesture.lv) * t + 0.5), 1, 127)
          if new_value ~= n.vel then
            r.MIDI_SetNote((n.tk or PR.take), n.i, nil, nil, nil, nil, nil, nil, new_value, true)
            n.vel = new_value
          end
          gesture.changed = true
        end
      end
      gesture.lx, gesture.lv = M.x, v
      label = "Velocity " .. floor(v + 0.5)
    elseif active.draw then
      Cur.set("pen")
      q, v = snapq(q), center(v)
      if active.line then
        active.lq, active.lv = q, v   -- drawn on release
        col(C.marker)
        Lay.seg(Lay.x(active.q0), vy(active.v0), Lay.x(q), vy(v))
      elseif abs(q - active.lq) * PR.zoom >= 1 or M.dy ~= 0 then
        PR.draw_line(L, active.lq, active.lv, q, v, active.ch)
        active.lq, active.lv, active.changed = q, v, true
      end
      label = fmt_v(v)
    elseif active.tx then
      local gesture = active
      local k = gesture.tx
      Cur.set((k == "ml" or k == "mr") and "hresize" or "vresize")
      if k == "ml" or k == "mr" then
        -- stretch in time: the dragged edge follows the mouse (to the grid; ctrl: off), alt: the other mirrors
        local qq = M.ctrl and Lay.qn(M.x) or PR.snap(Lay.qn(M.x), true)
        if k == "mr" then
          gesture.nq1 = max(gesture.q0 + 1 / 64, qq)
          gesture.nq0 = M.alt and min(gesture.nq1 - 1 / 64, gesture.q0 - (gesture.nq1 - gesture.q1)) or gesture.q0
        else
          gesture.nq0 = min(gesture.q1 - 1 / 64, qq)
          gesture.nq1 = M.alt and max(gesture.nq0 + 1 / 64, gesture.q1 + (gesture.q0 - gesture.nq0)) or gesture.q1
        end
        label = string.format("%.2f beats", gesture.nq1 - gesture.nq0)
      else
        -- scale / skew: the frame's top and bottom at both ends (0..1 of the lane)
        gesture.acc = gesture.acc + (gesture.ly - M.y) * (M.shift and 0.1 or 1)
        gesture.ly = M.y
        local du = gesture.acc / (ah - px(4))
        local function cl(v_) return clamp(v_, 0, 1) end
        if k == "tc" then
          gesture.Tl, gesture.Tr = cl(1 + du), cl(1 + du)
          if M.alt then
            gesture.Bl, gesture.Br = cl(-du), cl(-du)
          else
            gesture.Bl, gesture.Br = 0, 0
          end
        elseif k == "bc" then
          gesture.Bl, gesture.Br = cl(du), cl(du)
          if M.alt then
            gesture.Tl, gesture.Tr = cl(1 - du), cl(1 - du)
          else
            gesture.Tl, gesture.Tr = 1, 1
          end
        elseif k == "tl" then
          gesture.Tl = cl(1 + du)
          gesture.Bl = M.alt and cl(-du) or 0
        elseif k == "tr" then
          gesture.Tr = cl(1 + du)
          gesture.Br = M.alt and cl(-du) or 0
        elseif k == "bl" then
          gesture.Bl = cl(du)
          gesture.Tl = M.alt and cl(1 - du) or 1
        elseif k == "br" then
          gesture.Br = cl(du)
          gesture.Tr = M.alt and cl(1 - du) or 1
        end
        label = string.format("%d %%", floor(((k:sub(1, 1) == "t") and (k == "tr" and gesture.Tr or gesture.Tl) or (1 - ((k == "br") and gesture.Br or gesture.Bl))) * 100 + 0.5))
      end
      r.PreventUIRefresh(1)
      for _, p_ in ipairs(gesture.pts) do
        local f = (gesture.q1 > gesture.q0) and (p_.q - gesture.q0) / (gesture.q1 - gesture.q0) or 0
        local T, B = gesture.Tl + (gesture.Tr - gesture.Tl) * f, gesture.Bl + (gesture.Br - gesture.Bl) * f
        local u = B + p_.u * (T - B)
        PR.set_ev(L, p_.ev, PR.ppq_of(gesture.nq0 + f * (gesture.nq1 - gesture.nq0)), L.lo + u * (L.hi - L.lo))
      end
      r.PreventUIRefresh(-1)
      gesture.changed, gesture.moved_any = true, true
    elseif active.seg and (not cfg.lively_env or active.alt_drag)
      and (active.dragged or active.warp or abs(M.y - active.y0) > px(2) or abs(M.x - active.x0) > px(2)) then
      Cur.set("vel")
      local my = Draw.fine_y(active, L, ch, mn, vy)
      local step = (active.ly - my) * (M.shift and 0.1 or 1)     -- shift: fine
      active.ly = my
      local curving = cfg.lively_env and active.curve_drag or (not cfg.lively_env and M.alt)
      if curving and active.has_b and active.flat and cfg.curve_mode ~= "reaper" then
        label = "A flat line can't be curved"
      elseif curving and active.has_b then
        -- Ctrl+Alt in lively mode (Alt in legacy mode): bend the segment (REAPER's bezier curve).
        -- it bends toward the drag - up = bulges up, down = bulges down, whichever way the line
        -- runs, flipping through straight. REAPER: up / down = the curve's own tension (+ / -).
        Cur.set("vresize")
        local dir = cfg.curve_mode == "reaper" and 1 or (active.up and -1 or 1)
        active.tz = clamp(active.tz + step / px(80) * dir, -1, 1)
        if r.MIDI_SetCCShape and active.tz ~= active.a.bz then
          r.MIDI_SetCCShape(PR.take, active.a.i, 5, active.tz, true)
          active.a.shape, active.a.bz = 5, active.tz
        end
        label = string.format("Curve %+d %%", floor(active.tz * 100 + 0.5))
      else
        active.fv = active.fv + step
        local delta = active.fv / (ah - px(4)) * (L.hi - L.lo)
        local g1 = active.group[1]
        if g1 then delta = center(g1.v + delta) - g1.v end
        local key = string.format("%.3f", floor(delta + 0.5))
        if key ~= active.wkey then
          active.wkey = key
          r.PreventUIRefresh(1)
          for _, g in ipairs(active.group) do PR.set_ev(L, g.ev, nil, g.v + delta) end
          r.PreventUIRefresh(-1)
        end
        label = g1 and fmt_v(clamp(g1.v + delta, L.lo, L.hi)) or ""
      end
      active.changed, active.moved_any, active.dragged = true, true, true
    elseif active.move and #active.group > 0 and (active.warp or abs(M.x - active.x0) > px(2) or abs(M.y - active.y0) > px(2)) then
      Cur.set("move")
      local anchor_note = active.group[1]
      for _, g_ in ipairs(active.group) do
        if g_.ev == active.anchor then anchor_note = g_ end
      end
      -- Shift alone keeps the existing axis gesture. Alt+Shift gives fine, free movement
      -- in both directions and bypasses the time grid.
      if M.shift and not M.alt then
        if not active.axis and (abs(M.x - active.x0) > px(4) or abs(M.y - active.y0) > px(4)) then
          active.axis = abs(M.x - active.x0) > abs(M.y - active.y0) and "h" or "v"
        end
      else active.axis = nil end
      local my, mx
      if active.axis == "v" or not M.shift or M.alt then
        my, mx = Draw.fine_y(active, L, ch, mn, vy)
      else
        my, mx = M.y, M.x
      end
      local mq = Lay.qn(mx or M.x)
      if L.mpe and mn then mq = clamp(mq, mn.qs, mn.qe) end
      local dq = M.alt and (mq - active.q0) or (PR.snap(anchor_note.q + (mq - active.q0)) - anchor_note.q)
      if active.axis == "v" then dq = active.dq_last or 0 end
      if active.axis ~= "h" then active.fv = active.fv + (active.ly - my) * (M.shift and 0.1 or 1) end
      active.dq_last = dq
      active.ly = my
      -- the thin line where the point is
      local gx = Lay.x(anchor_note.q + dq)
      rect(gx, ay, 1, ah, C.text, 0.45)
      local delta = active.fv / (ah - px(4)) * (L.hi - L.lo)
      delta = center(anchor_note.v + delta) - anchor_note.v
      local key = string.format("%.6f|%.3f", dq, floor(delta + 0.5))
      if key ~= active.wkey then
        active.wkey = key
        r.PreventUIRefresh(1)
        for _, g in ipairs(active.group) do PR.set_ev(L, g.ev, PR.ppq_of(g.q + dq), g.v + delta) end
        r.PreventUIRefresh(-1)
      end
      active.changed, active.moved_any = true, true
      label = fmt_v(clamp(anchor_note.v + delta, L.lo, L.hi))
    end
  end
  if label and active then active.label = { text = label, W = W, ay = ay, ah = ah } end
  Draw.cc_label(label and active and active.label)
  if mine and active and M.lrel and active.tx then
    local gesture = active
    if gesture.nq0 ~= gesture.q0 or gesture.nq1 ~= gesture.q1 then
      local mineset = {}
      for _, p_ in ipairs(gesture.pts) do mineset[p_.ev] = true end
      local del = {}
      for _, ev in ipairs(PR.ccs) do
        if not mineset[ev] and PR.ev_val(L, ev, ch) and ev.qn > gesture.nq0 + 1e-6 and ev.qn < gesture.nq1 - 1e-6 then del[#del + 1] = ev end
      end
      PR.delete_ccs(del)
      PR.set_time(gesture.nq0, gesture.nq1)
    end
    if gesture.changed then PR.commit("transform " .. L.name) end
  end
  if mine and active and M.lrel then
    if active.vel and active.warp then Draw.vel_unwarp(active, vy) end
    if active.draw and active.line then
      PR.draw_line(L, active.q0, active.v0, active.lq, active.lv, active.ch)
      active.changed = true
    end
    if active.warp then Draw.fine_end(active, L, ch, mn, vy) end
    if active.shift_off and not active.moved_any and active.anchor then
      -- shift+click on a selected point (no drag): it leaves the selection
      active.anchor.sel = false
      r.MIDI_SetCC(PR.take, active.anchor.i, false, nil, nil, nil, nil, nil, nil, true)
    end
    if active.alt_del and not active.moved_any and active.anchor then
      -- alt+click (pressed and let go without dragging): delete just that point
      r.MIDI_DeleteCC(PR.take, active.anchor.i)
      PR.commit("delete CC point")
      active.changed = false
    end
    if active.changed then PR.commit("edit " .. L.name) end
  end
end

-- shift while dragging a point / line up and down (fine values), : the cursor hides and the mouse
-- isn't stopped by the screen's edge - it is put back every frame and only its movement counts. Returns
-- the (virtual) mouse y to use; let go of shift or the button and the cursor shows again, on the dot
function Draw.fine_y(gesture, L, ch, mn, vy)
  if not (M.shift and M.lb and HAS_JS and r.JS_Mouse_SetPosition) then
    if gesture.warp then
      Draw.fine_end(gesture, L, ch, mn, vy)
      gesture.ly = M.y
    end
    return M.y, M.x
  end
  local sx, sy = r.GetMousePosition()
  local w = gesture.warp
  if not w then
    gesture.warp = { sx = sx, sy = sy, vy = M.y, vx = M.x, cx = M.x }
    Cur.hide = true
    return M.y, M.x
  end
  w.vy = w.vy + (sy - w.sy)
  w.vx = w.vx + (sx - w.sx) * (M.alt and 0.1 or 1)
  if sx ~= w.sx or sy ~= w.sy then r.JS_Mouse_SetPosition(w.sx, w.sy) end
  Cur.hide = true
  return w.vy, w.vx
end
-- the end of a fine drag: the cursor appears on the dragged point (a line: on it, where it was grabbed)
function Draw.fine_end(gesture, L, ch, mn, vy)
  local w = gesture.warp
  gesture.warp = nil
  if not (w and HAS_JS and r.JS_Mouse_SetPosition) then return end
  local x, y
  if gesture.move and gesture.anchor then
    local v = PR.ev_val(L, gesture.anchor, ch)
    if v then x, y = Lay.x(gesture.anchor.qn), vy(v) end
  else
    x = w.cx
    y = Draw.cc_y_at(Draw.cc_points(L, ch, mn, vy), x)
  end
  if not (x and y) then return end
  local sx, sy = gfx.clienttoscreen(floor(x + 0.5), floor(y + 0.5))
  r.JS_Mouse_SetPosition(sx, sy)
  M.x, M.y = floor(x + 0.5), floor(y + 0.5)
end

-- the end of a fine (shift) velocity drag: the cursor shows again, on the grabbed note's dot
function Draw.vel_unwarp(gesture, vy)
  gesture.warp = nil
  local n = gesture.grab or gesture.group[1]
  if not (n and HAS_JS and r.JS_Mouse_SetPosition) then return end
  local x, y = floor(Lay.x(n.qs) + 0.5), floor(vy(n.vel) + 0.5)
  local sx, sy = gfx.clienttoscreen(x, y)
  r.JS_Mouse_SetPosition(sx, sy)
  M.x, M.y = x, y
end

-- velocity shapes (ctrl+drag in the velocity lane): t = 0..1 along the line,
-- dq = beats from its start; the repeating ones go between the two ends, one cycle per cfg.vel_period
PR.VEL_SHAPES = {
  { "line", "Line" }, { "ease_in", "Curve: slow start" }, { "ease_out", "Curve: fast start" }, { "scurve", "S-curve" },
  { "sine", "Sine (repeats)" }, { "triangle", "Triangle (repeats)" }, { "square", "Square (repeats)" },
  { "saw", "Saw (repeats)" }, { "random", "Random (between the ends)" },
}
function PR.vel_shape(shape, t, v0, v1, dq, rnd)
  local per = max(1 / 64, cfg.vel_period or 1)
  local ph = dq / per + 1e-4     -- (a note right at a cycle's start counts into it)
  local fr = ph - floor(ph)
  local k
  if shape == "ease_in" then
    k = t * t
  elseif shape == "ease_out" then
    k = 1 - (1 - t) * (1 - t)
  elseif shape == "scurve" then
    k = t * t * (3 - 2 * t)
  elseif shape == "sine" then
    k = 0.5 - 0.5 * math.cos(2 * math.pi * ph)
  elseif shape == "triangle" then
    k = 1 - abs(1 - 2 * fr)
  elseif shape == "square" then
    k = fr < 0.5 and 0 or 1
  elseif shape == "saw" then
    k = fr
  elseif shape == "random" then
    k = rnd or 0.5
  else k = t end
  return v0 + (v1 - v0) * k
end
-- ctrl+drag: the notes under the line (the selected ones, when there are) take its shape's value; notes it
-- leaves get theirs back. The shape shows as a dotted line.
function Draw.vel_line(gesture, v, ax, aw, vy)
  local x0, x1 = gesture.x0, M.x
  local lo, hi = min(x0, x1), max(x0, x1)
  local q0 = M.alt and Lay.qn(x0) or PR.snap(Lay.qn(x0))   -- (the cycles start on the grid; alt: exactly)
  local only_sel = #PR.sel_notes() > 0
  for _, n in ipairs(PR.notes) do
    if not n.hidden and (not only_sel or n.sel) then
      local x = Lay.x(n.qs)
      if hi - lo >= 1 and x >= lo - 0.5 and x <= hi + 0.5 then
        if gesture.orig[n] == nil then gesture.orig[n] = n.vel end
        if gesture.rnd[n] == nil then gesture.rnd[n] = math.random() end
        local t = clamp((x - x0) / (x1 - x0), 0, 1)
        local new_value = clamp(floor(PR.vel_shape(cfg.vel_shape, t, gesture.v0, v, n.qs - q0, gesture.rnd[n]) + 0.5), 1, 127)
        if new_value ~= n.vel then
          r.MIDI_SetNote((n.tk or PR.take), n.i, nil, nil, nil, nil, nil, nil, new_value, true)
          n.vel = new_value
        end
        gesture.changed = true
      elseif gesture.orig[n] ~= nil then
        r.MIDI_SetNote((n.tk or PR.take), n.i, nil, nil, nil, nil, nil, nil, gesture.orig[n], true)
        n.vel = gesture.orig[n]
        gesture.orig[n] = nil
      end
    end
  end
  -- the dotted line
  col(C.text, 0.85)
  local step = max(3, px(4))
  local xx = max(lo, ax)
  while xx <= min(hi, ax + aw) do
    local t = hi > lo and (xx - x0) / (x1 - x0) or 0
    local yy = vy(clamp(PR.vel_shape(cfg.vel_shape == "random" and "line" or cfg.vel_shape, t, gesture.v0, v, Lay.qn(xx) - q0), 1, 127))
    gfx.rect(floor(xx), floor(yy), max(1, px(1.5)), max(1, px(1.5)), 1)
    xx = xx + step
  end
end

-- the value next to the mouse while dragging a CC point / segment
function Draw.cc_label(label)
  if not label then return end
  gfx.setfont(2)
  local tw = gfx.measurestr(label.text) + px(10)
  local lx, ly_ = min(M.x + px(12), label.W - tw), clamp(M.y - px(18), label.ay, label.ay + label.ah - px(16))
  rrect(lx, ly_, tw, px(16), px(3), C.header)
  text(label.text, lx + px(5), ly_, tw - px(10), px(16), C.text, 4, 2)
end

-- the lanes' own heights back into cfg.lane_sizes ("key=px;...")
function Lay.store_sizes()
  local out = {}
  for k, v in pairs(Lay.lane_size) do out[#out + 1] = k .. "=" .. v end
  cfg.lane_sizes = table.concat(out, ";")
end

-- CC lanes below the notes
function Draw.lanes()
  local W = Lay.nx + Lay.nw
  local x0 = Lay.transform_w
  local y = Lay.ly
  -- below the piano roll: its last row is drawn whole (keys, grid rows, notes), so one cut off at the bottom
  -- edge reaches past it -- under the lanes and the "+ Lane" button it showed. The strip starts clean.
  local below = Lay.ny + Lay.nh
  rect(x0, below, W - x0, gfx.h - Lay.bb_h - below, C.bg)
  -- the selected note's MPE lanes need it; no other lane reads it
  local mn
  for _, key in ipairs(Lay.lanes) do
    if PR.lane(key).mpe then
      mn = PR.mpe_note()
      break
    end
  end
  -- the dividers take the mouse first: the one above each lane changes its height
  if not active and M.lpress then
    for li, key in ipairs(Lay.lanes) do
      local ly = Lay.lane_ys[li]
      if inrect(M.x, M.y, x0, ly - px(5), W - x0, px(6)) then
        if M.dbl then
          active = { id = "swallow" }
          Lay.lane_size[key] = nil
          Lay.store_sizes()
          save_cfg("lane_sizes")
        else
          active = { id = "laneh" .. key, y0 = M.y, h0 = Lay.lane_hs[li] / S }
        end
        break
      end
    end
  end
  for li, key in ipairs(Lay.lanes) do
    local L = PR.lane(key)
    local ly, lh = Lay.lane_ys[li], Lay.lane_hs[li] - px(2)
    rect(x0, ly, W - x0, lh, C.panel)
    rect(Lay.nx, ly, Lay.nw, lh, C.bg)
    -- the divider above each lane (the first one: under the notes): drag = the lane's height
    local did = "laneh" .. key
    local dhv = inrect(M.x, M.y, x0, ly - px(5), W - x0, px(6)) and (not active or active.id == did)
    rect(x0, ly - px(2), W - x0, px(2), (dhv or (active and active.id == did)) and mix(C.bg, C.accent, 0.7) or mix(C.bg, C.text, 0.2))
    if dhv and not active then
      Cur.set("vresize")
      status = L.name .. ": drag to change the lane's height (double-click: default)"
    end
    if active and active.id == did then
      Cur.set("vresize")
      if M.lb then
        Lay.lane_size[key] = floor(clamp(active.h0 + (active.y0 - M.y) / S, 24, 600) + 0.5)
        Lay.store_sizes()
        status = L.name .. ": " .. Lay.lane_size[key] .. " px"
      end
      if M.lrel then save_cfg("lane_sizes") end
    end
    Draw.vgrid(ly, lh)
    Draw.time_sel(ly, lh)
    -- header: lane name (click: change), right-click: remove
    local on_roll = cfg.overlay == key and cfg.overlay_edit
    -- the triangle : show this lane on the roll (to edit it there); click again: back down
    local tw_ = px(12)
    local tx, ty = x0 + Lay.key_w - tw_ - px(3), ly + px(4)
    -- (every lane, MPE ones too: Pitch on the notes' rows, Slide and Pressure full height, a curve a note)
    local thv = inrect(M.x, M.y, tx - px(2), ty - px(2), tw_ + px(4), tw_ + px(4)) and not active
    col(on_roll and C.accent or (thv and C.text or C.faint))
    if on_roll then
      gfx.triangle(tx, ty + px(2), tx + tw_, ty + px(2), tx + tw_ / 2, ty + tw_ - px(2))
    else gfx.triangle(tx, ty + tw_ - px(2), tx + tw_, ty + tw_ - px(2), tx + tw_ / 2, ty + px(2)) end
    if thv then
      status = on_roll and (L.name .. " is on the roll - click: back down") or ("Show " .. L.name .. " on the roll (edit it there)")
      if M.lpress then
        active = { id = "swallow" }
        if on_roll then
          cfg.overlay, cfg.overlay_edit = "", false
        else cfg.overlay, cfg.overlay_edit = key, true end
        save_cfg("overlay")
        save_cfg("overlay_edit")
      end
    end
    -- the name in full when there is room: one line, or two (the lanes are tall); else short ("PB")
    gfx.setfont(2)
    local full = L.name:gsub(" %(MPE%)", "")
    -- the "-": removes the lane (not velocity; MPE lanes: switched off, back with MPE in the + Lane menu)
    -- (under the triangle, at the header's bottom right: the name keeps its room; a short lane: beside it)
    local mw_ = px(12)
    local can_remove = not L.vel
    local low = lh >= px(36)
    local mx_ = low and (x0 + Lay.key_w - mw_ - px(3)) or (tx - px(4) - mw_)
    local my_ = low and (ly + lh - mw_ - px(4)) or ty
    local mhv = can_remove and inrect(M.x, M.y, mx_ - px(2), my_ - px(2), mw_ + px(4), mw_ + px(4)) and not active
    if can_remove then
      col(mhv and C.text or C.faint)
      gfx.rect(floor(mx_ + px(2)), floor(my_ + mw_ / 2 - px(1)), mw_ - px(4), max(2, px(2)), 1)
    end
    -- the name: click = change the lane (not at the edges: they are for the height / the triangle / the "-")
    local hv_h = inrect(M.x, M.y, x0, ly + px(4), (can_remove and not low and mx_ or tx) - x0 - px(3), lh - px(9)) and not thv and not mhv
    if mhv then
      status = "Remove the " .. L.name .. " lane"
      if M.lpress then
        active = { id = "swallow" }
        if L.mpe then
          if cfg.mpe_hidden == "none" then cfg.mpe_hidden = "" end
          cfg.mpe_hidden = cfg.mpe_hidden .. key .. ","
          save_cfg("mpe_hidden")
        else
          PR.remove_lane(key)
        end
        if cfg.overlay == key then
          cfg.overlay, cfg.overlay_edit = "", false
          save_cfg("overlay")
          save_cfg("overlay_edit")
        end
      end
    end
    local room = ((can_remove and not low and mx_) or tx) - x0 - px(8)
    local l1, l2
    if gfx.measurestr(full) <= room then
      l1 = full
    elseif lh >= px(34) then
      -- two lines: the split that fits, the first line as long as possible
      local words = {}
      for w_ in full:gmatch("%S+") do words[#words + 1] = w_ end
      for k = #words - 1, 1, -1 do
        local a_, b_ = table.concat(words, " ", 1, k), table.concat(words, " ", k + 1)
        if gfx.measurestr(a_) <= room and gfx.measurestr(b_) <= room then
          l1, l2 = a_, b_
          break
        end
      end
    end
    if not l1 then l1 = L.short or L.name end
    text(l1, x0 + px(4), ly + px(2), room + px(2), px(14), C.text, 4, 2)
    if l2 then text(l2, x0 + px(4), ly + px(15), room + px(2), px(14), C.text, 4, 2) end
    local mpe_y = ly + (l2 and px(29) or px(16))
    if L.mpe and mpe_y + px(12) <= ly + lh - px(2) then
      -- "MPE": click to show every note's expression in the lane (expanded), or the selected note's only
      local mh = inrect(M.x, M.y, x0 + px(2), mpe_y, px(64), px(12)) and not active
      text(cfg.mpe_expand and "MPE: all" or "MPE: note", x0 + px(4), mpe_y, Lay.key_w - px(6), px(12), mh and C.text or C.faint, 4, 2)
      if mh then
        status = cfg.mpe_expand and "Showing every note's expression - click: the selected note's only"
        or "Showing the selected note's expression - click: every note's"
      end
      if mh and M.lpress then
        active = { id = "swallow" }
        cfg.mpe_expand = not cfg.mpe_expand
        save_cfg("mpe_expand")
      end
    end
    if hv_h then status = L.name .. " - click: change lane, right-click: remove" end
    if hv_h and M.lpress and not active then
      active = { id = "swallow" }
      menu_req = { kind = "lanetype", li = li }
    end
    if hv_h and M.rpress and not active and not L.mpe then menu_req = { kind = "laneremove", li = li } end
    local function vy(v) return ly + lh - px(2) - (v - L.lo) / (L.hi - L.lo) * (lh - px(4)) end
    local mv = L.mid or ((L.msg == 0xB0 or L.msg == 0xD0) and 64 or nil)
    if mv then rect(Lay.nx, vy(mv), Lay.nw, 1, C.border, L.mid and 1 or 0.5) end
    -- (a press in an MPE lane: the note first gets a channel of its own)
    if L.mpe and mn and M.lpress and not active and inrect(M.x, M.y, Lay.nx, ly + px(3), Lay.nw, lh - px(6)) then PR.mpe_claim(mn) end
    local lane_o = { ch = L.mpe and (mn and mn.ch or nil) or PR.lane_ch(), mn = mn, edit = true }
    if on_roll then
      -- it is on the roll now: the lane just says so
      text(L.name .. " is shown on the roll - the triangle brings it back", Lay.nx + px(8), ly, Lay.nw - px(16), lh, C.faint, 4, 2)
      goto next_lane
    end
    -- (its editing area stays clear of the dividers)
    Draw.cc_area(L, li, Lay.nx, ly + px(3), Lay.nw, lh - px(6), lane_o)
    if active and active.id == "lane" and active.li == li and (active.move or active.seg or active.vel) and M.lb then
      -- redraw it with the values the drag just set (the label / marquee are drawn by the first pass)
      rect(Lay.nx, ly, Lay.nw, lh, C.bg)
      Draw.vgrid(ly, lh)
      Draw.time_sel(ly, lh)
      if mv then rect(Lay.nx, vy(mv), Lay.nw, 1, C.border, L.mid and 1 or 0.5) end
      lane_o.edit = false
      Draw.cc_area(L, li, Lay.nx, ly + px(3), Lay.nw, lh - px(6), lane_o)
      Draw.cc_label(active.label)
    end
    ::next_lane::
  end
  -- "+ Lane" under the lane headers
  local by = Lay.ly + Lay.lanes_total
  if by + px(18) <= gfx.h then
    if button("addlane", x0 + px(3), by, Lay.key_w - px(6), px(16), "+ Lane", false) then menu_req = { kind = "addlane" } end
    if inrect(M.x, M.y, x0 + px(3), by, Lay.key_w - px(6), px(16)) then status = "Add a CC lane (velocity, any CC, pitch bend, pressure)" end
  end
end


-- the grid's k-th line (straight, triplet and dotted are just other step sizes; swing delays every
-- second line)
function PR.grid_pos(k, grid, kind)
  if (kind or cfg.grid_type) ~= "swing" then return k * grid end
  local pair = floor(k / 2)
  return pair * 2 * grid + ((k % 2 == 1) and grid * (1 + clamp(cfg.swing, -100, 100) / 200) or 0)
end

-- length of a new note: the grid, the last one used, or a fixed length
function PR.new_len(grid)
  local nl = cfg.note_len
  if nl == "last" then return PR.last_len or grid end
  if type(nl) == "number" and nl > 0 then return nl end
  return grid
end

-- key snap: pitches land on the scale (the nearest scale note, the lower one on a tie)
function PR.key_pitch(pitch)
  if not cfg.key_snap or PR.in_scale(pitch) then return pitch end
  for d = 1, 6 do
    if PR.in_scale(pitch - d) then return pitch - d end
    if PR.in_scale(pitch + d) then return pitch + d end
  end
  return pitch
end

---------------------------------------------------------------------------
-- Track list (REAPER's MIDI editor track list): every MIDI item, by track; the eye shows its notes
-- behind the edited item's, the lock keeps it from being edited, a click edits it
---------------------------------------------------------------------------

PR.show, PR.locked = {}, {}

function PR.take_guid(t)
  local _, g = r.GetSetMediaItemTakeInfo_String(t, "GUID", "", false)
  return g
end

function PR.list_takes()
  local psc = r.GetProjectStateChangeCount(0)
  if PR.tl_psc == psc and PR.tl then return PR.tl end
  PR.tl_psc = psc
  local out = {}
  for ti = 0, r.CountTracks(0) - 1 do
    local tr = r.GetTrack(0, ti)
    local items = {}
    for ii = 0, r.CountTrackMediaItems(tr) - 1 do
      local it = r.GetTrackMediaItem(tr, ii)
      local tk = r.GetActiveTake(it)
      if tk and r.TakeIsMIDI(tk) then
        local _, nm = r.GetSetMediaItemTakeInfo_String(tk, "P_NAME", "", false)
        local pos = r.GetMediaItemInfo_Value(it, "D_POSITION")
        items[#items + 1] = { take = tk, item = it, track = tr, guid = PR.take_guid(tk),
          name = (nm ~= "" and nm or "MIDI") .. " (" .. r.format_timestr_pos(pos, "", 2) .. ")" }
      end
    end
    if #items > 0 then
      local _, tn = r.GetSetMediaTrackInfo_String(tr, "P_NAME", "", false)
      out[#out + 1] = { track = tr, num = ti + 1, name = tn ~= "" and tn or ("Track " .. (ti + 1)), items = items }
    end
  end
  PR.tl = out
  return out
end

-- edit another take (from the track list / the item menu): its item joins the selection so it stays
-- how = "switch" (the track list / the item menu): a real switch - only that item is selected and edited, and
-- it fits the view; how = "pick" (a click on another shown item's notes): that one is edited, the others stay
-- shown and the view stays
function PR.edit_take(tk, how)
  if not tk or not r.ValidatePtr2(0, tk, "MediaItem_Take*") or PR.locked[PR.take_guid(tk)] then return end
  local it = r.GetMediaItemTake_Item(tk)
  if how == "pick" then
    PR.keep_view = true
    if it and not r.IsMediaItemSelected(it) then r.SetMediaItemSelected(it, true) end
  elseif it then
    r.SelectAllMediaItems(0, false)
    r.SetMediaItemSelected(it, true)
  end
  r.UpdateArrange()
  PR.pick = tk
  PR.load(true)
  PR.others_psc = nil
end

-- a clip's name (its take's, as REAPER shows it on the item): only the clip, never its track
function PR.rename_clip(tk)
  tk = tk or PR.take
  if not tk or not r.ValidatePtr2(0, tk, "MediaItem_Take*") then return end
  local _, cur = r.GetSetMediaItemTakeInfo_String(tk, "P_NAME", "", false)
  local ok, name = Modal.inputs("Rename clip", 1, "Name:,separator=\n,extrawidth=160", cur)
  if not ok or not name or name == cur then return end
  r.GetSetMediaItemTakeInfo_String(tk, "P_NAME", name, true)
  r.UpdateArrange()
  r.Undo_OnStateChange_Item(0, "Piano roll: rename clip", r.GetMediaItemTake_Item(tk))
  PR.tl_psc = nil
end
-- several clips edited at once, each where it is in time: ctrl+click adds / removes one,
-- shift+click takes every clip from the last clicked one to this one (in the list's order); they are
-- selected in REAPER and shown, and multi-edit turns on
function PR.tl_select(list, entry, how, shown)
  local flat, ia, ib = {}, nil, nil
  for _, group in ipairs(list) do
    for _, x in ipairs(group.items) do
      flat[#flat + 1] = x
      if x.guid == (PR.tl_anchor or PR.take_guid(PR.take)) then ia = #flat end
      if x == entry then ib = #flat end
    end
  end
  local function set(x, on)
    if x.take == PR.take then return end
    r.SetMediaItemSelected(x.item, on)
    PR.show[x.guid] = on
  end
  if how == "range" and ia and ib then
    local a, b = min(ia, ib), max(ia, ib)
    for i, x in ipairs(flat) do set(x, i >= a and i <= b) end
  else
    set(entry, not shown)
    PR.tl_anchor = entry.guid
  end
  r.UpdateArrange()
  if not cfg.multi_edit then
    cfg.multi_edit = true
    save_cfg("multi_edit")
  end
  PR.hash = nil
  PR.others_psc = nil
end
function PR.rename_track(tr)
  if not tr then return end
  local _, cur = r.GetSetMediaTrackInfo_String(tr, "P_NAME", "", false)
  local ok, name = Modal.inputs("Rename track", 1, "Name:,separator=\n,extrawidth=160", cur)
  if not ok or not name or name == cur then return end
  r.GetSetMediaTrackInfo_String(tr, "P_NAME", name, true)
  r.Undo_OnStateChangeEx2(0, "Piano roll: rename track", 1, -1)
  PR.tl_psc = nil
end

function Draw.tracklist()
  PR.tl_hover = nil
  if not cfg.tracklist then return end
  local x, y = Lay.nx + Lay.nw + Lay.panel_w, Lay.tb_h
  local w, h = Lay.tl_w, Lay.bb_y - Lay.tb_h
  local rh = px(18)
  rect(x, y, w, h, C.panel)
  rect(x, y, 1, h, C.border)
  -- column header (like REAPER's track list): name | show | lock
  local cw = px(20)
  local ex, lx = x + w - 2 * cw - px(2), x + w - cw - px(2)
  rect(x + 1, y, w - 1, rh + px(2), shade(C.panel, -0.08))
  rect(x + 1, y + rh + px(2), w - 1, 1, C.border)
  text("Track / item", x + px(8), y + px(1), w - 3 * cw, rh, C.faint, 4, 2)
  -- multi-edit: the shown items' notes are edited together with the edited one's
  do
    local bw = px(56)
    local bx = ex - bw - px(4)
    local hover = inrect(M.x, M.y, bx, y + px(2), bw, rh - px(2)) and not active
    rrect(bx, y + px(2), bw, rh - px(2), px(3), cfg.multi_edit and C.accent or (hover and mix(C.panel, C.text, 0.15) or shade(C.panel, 0.06)))
    text("Edit all", bx, y + px(2), bw, rh - px(2), cfg.multi_edit and C.accent_text or C.text, 5, 2)
    if hover then
      status = cfg.multi_edit and "Multi-edit on: the notes of all shown items can be edited together"
      or "Multi-edit: edit the notes of all shown items together (selected items, eyes)"
    end
    if hover and M.lpress then
      active = { id = "swallow" }
      cfg.multi_edit = not cfg.multi_edit
      save_cfg("multi_edit")
      PR.hash = nil
      PR.others_psc = nil
    end
  end
  rect(ex, y + px(3), 1, rh - px(4), C.border, 0.6)
  rect(lx, y + px(3), 1, rh - px(4), C.border, 0.6)
  -- flat icons: an eye (show the notes) and a padlock (no editing)
  local function eye(cx, cy, on)
    col(on and C.accent or C.faint, on and 1 or 0.7)
    gfx.arc(cx, cy + px(3), px(5), -1.1, 1.1, 1)
    gfx.arc(cx, cy - px(3), px(5), math.pi - 1.1, math.pi + 1.1, 1)
    if on then gfx.circle(cx, cy, px(1.5), 1, 1) end
  end
  local function lock(cx, cy, on)
    col(on and C.accent or C.faint, on and 1 or 0.7)
    gfx.rect(floor(cx - px(4)), floor(cy - px(1)), px(8), px(6), on and 1 or 0)
    if on then
      gfx.arc(cx, cy - px(1), px(3), -1.57, 1.57, 1)
    else
      gfx.arc(cx + px(2), cy - px(1), px(3), -1.57, 0.6, 1)
    end
  end
  eye(ex + cw / 2, y + px(1) + rh / 2, true)
  lock(lx + cw / 2, y + px(1) + rh / 2, true)
  local top = y + rh + px(3)
  local yy = top - (PR.tl_scroll or 0)
  local list = PR.list_takes()
  PR.tl_fold = PR.tl_fold or {}
  local row_i = 0
  local function row_bg(ry, cur, hv)
    row_i = row_i + 1
    local c = (row_i % 2 == 0) and shade(C.panel, -0.03) or C.panel
    if cur then c = C.sel elseif hv then c = mix(c, C.text, 0.06) end
    rect(x + 1, ry, w - 1, rh, c)
    if cur then rect(x + 1, ry, px(2), rh, C.accent) end
    rect(x + 1, ry + rh - 1, w - 1, 1, C.border, 0.35)
  end
  local function in_view(ry) return ry >= top and ry + rh <= y + h end
  for _, group in ipairs(list) do
    local tg = r.GetTrackGUID(group.track)
    local folded = PR.tl_fold[tg]
    if in_view(yy) then
      local hover = inrect(M.x, M.y, x, yy, w, rh) and not active
      row_bg(yy, false, hover)
      -- fold arrow, track color + number, name (bold)
      col(C.text, 0.8)
      local ax_, ay_ = x + px(9), yy + rh / 2
      if folded then
        gfx.triangle(ax_ - px(2), ay_ - px(4), ax_ - px(2), ay_ + px(4), ax_ + px(3), ay_)
      else gfx.triangle(ax_ - px(4), ay_ - px(2), ax_ + px(4), ay_ - px(2), ax_, ay_ + px(3)) end
      local tc = Draw.track_color(group.track)
      rrect(x + px(17), yy + px(3), px(20), rh - px(6), px(2), tc)
      text(tostring(group.num), x + px(17), yy, px(20), rh, lum(tc) > 0.55 and { 0.05, 0.05, 0.05 } or { 1, 1, 1 }, 5, 2)
      text(group.name, x + px(42), yy, ex - x - px(46), rh, C.text, 4, 3)
      -- the track's eye / lock: all its items
      local all_shown, all_locked = true, true
      for _, item in ipairs(group.items) do
        if not (item.take == PR.take or PR.show[item.guid]) then all_shown = false end
        if not PR.locked[item.guid] then all_locked = false end
      end
      eye(ex + cw / 2, yy + rh / 2, all_shown)
      lock(lx + cw / 2, yy + rh / 2, all_locked)
      if hover and (M.rpress or (M.lpress and M.x >= x + px(17) and M.x < x + px(37))) then
        -- its color: right-click the row, or click the colored number
        active = { id = "swallow" }
        menu_req = { kind = "clipcolor", track = group.track }
        hover = false
      end
      if hover then
        if M.x >= lx then
          status = "Lock / unlock all of this track's items"
        elseif M.x >= ex then
          status = "Show / hide all of this track's items"
        elseif M.x >= x + px(17) and M.x < x + px(37) then
          status = "Track color"
        else status = "Click: fold / unfold - double-click: rename - right-click: track color" end
        if M.lpress then
          active = { id = "swallow" }
          if M.dbl and M.x < ex then
            PR.tl_fold[tg] = folded or nil
            PR.rename_track(group.track)
          elseif M.x >= lx then
            for _, item in ipairs(group.items) do PR.locked[item.guid] = (not all_locked) or nil end
          elseif M.x >= ex then
            for _, item in ipairs(group.items) do
              if item.take ~= PR.take then PR.show[item.guid] = not all_shown end
            end
            PR.others_psc = nil
          else PR.tl_fold[tg] = not folded or nil end
        end
      end
    end
    yy = yy + rh
    if not folded then
      for _, entry in ipairs(group.items) do
        if in_view(yy) then
          local cur = entry.take == PR.take
          local shown = cur or (PR.show[entry.guid] == true) or (PR.show[entry.guid] == nil and cfg.multi and r.IsMediaItemSelected(entry.item))
          local hover = inrect(M.x, M.y, x, yy, w, rh) and not active
          if hover and M.rpress then
            active = { id = "swallow" }
            menu_req = { kind = "clipcolor", item = entry.item, take = entry.take }
          end
          row_bg(yy, cur, hover)
          -- the clip's color, a small MIDI glyph, the item's name and position
          rect(x + px(17), yy + px(4), px(4), rh - px(8), Draw.clip_color(entry.take))
          col(cur and C.text or C.faint)
          for k = 0, 2 do gfx.rect(x + px(24) + k * px(3), floor(yy + rh / 2 - px(1) - (k % 2) * px(2)), px(2), px(2), 1) end
          local nm, pos = entry.name:match("^(.-) %((.-)%)$")
          text(nm or entry.name, x + px(36), yy, ex - x - px(84), rh, (cur or shown) and C.text or C.faint, 4, 2)
          if pos then text(pos, ex - px(48), yy, px(44), rh, C.faint, 6, 2) end
          eye(ex + cw / 2, yy + rh / 2, shown)
          lock(lx + cw / 2, yy + rh / 2, PR.locked[entry.guid])
          if hover then
            if M.x >= lx then
              status = PR.locked[entry.guid] and "Unlock: its notes can be edited" or "Lock: its notes can't be edited"
            elseif M.x >= ex then
              status = cur and "The edited item (always shown)" or "Show its notes behind the edited item's"
            else
              PR.tl_hover = entry.take
              status = (cur and "Edited now" or (PR.locked[entry.guid] and "Locked (click the lock to edit it)" or "Click: edit this item"))
                .. " - ctrl+click: add / remove, shift+click: from the last clicked to here - double-click / Ctrl+R: rename"
            end
            if M.lpress then
              active = { id = "swallow" }
              if M.x >= lx then
                PR.locked[entry.guid] = not PR.locked[entry.guid] or nil
              elseif M.x >= ex then
                if not cur then
                  PR.show[entry.guid] = not shown
                  PR.others_psc = nil
                end
              elseif M.dbl and not (M.ctrl or M.shift) then
                PR.rename_clip(entry.take)
              elseif M.ctrl or M.shift then
                PR.tl_select(list, entry, M.shift and "range" or "toggle", shown)
              else
                PR.tl_anchor = entry.guid
                if not cur then PR.edit_take(entry.take, "switch") end
              end
            end
          end
        end
        yy = yy + rh
      end
    end
  end
  local total = yy + (PR.tl_scroll or 0) - top
  if M.wheel ~= 0 and inrect(M.x, M.y, x, y, w, h) then
    PR.tl_scroll = clamp((PR.tl_scroll or 0) - M.wheel / 120 * rh * 3, 0, max(0, total - (h - rh)))
    wheel_used = true
  end
end

---------------------------------------------------------------------------
-- Bottom bar (REAPER's MIDI editor): transport, grid, note length, key snap, colors, item, channel
---------------------------------------------------------------------------

function Draw.transport_icon(kind, cx, cy, color)
  col(color)
  local size = px(5)
  if kind == "start" then
    gfx.rect(floor(cx - size), floor(cy - size), px(2), 2 * size, 1)
    gfx.triangle(cx + size, cy - size, cx + size, cy + size, cx - size + px(2), cy)
  elseif kind == "play" then
    gfx.triangle(cx - size + px(1), cy - size, cx - size + px(1), cy + size, cx + size, cy)
  elseif kind == "pause" then
    gfx.rect(floor(cx - size + px(1)), floor(cy - size), px(3), 2 * size, 1)
    gfx.rect(floor(cx + px(1)), floor(cy - size), px(3), 2 * size, 1)
  elseif kind == "stop" then
    gfx.rect(floor(cx - size + px(1)), floor(cy - size + px(1)), 2 * size - px(2), 2 * size - px(2), 1)
  elseif kind == "end" then
    gfx.triangle(cx - size, cy - size, cx - size, cy + size, cx + size - px(2), cy)
    gfx.rect(floor(cx + size - px(2)), floor(cy - size), px(2), 2 * size, 1)
  elseif kind == "repeat" then
    gfx.roundrect(floor(cx - size), floor(cy - size + px(2)), 2 * size, 2 * size - px(4), px(2), 1)
    gfx.triangle(cx + px(1), cy - size - px(1), cx + px(1), cy - size + px(5), cx + px(4), cy - size + px(2))
  end
end

PR.NOTE_LENS = { { "grid", "Grid" }, { "last", "Last used" }, { 1 / 16, "1/64" }, { 0.125, "1/32" }, { 0.25, "1/16" },
  { 0.5, "1/8" }, { 1, "1/4" }, { 2, "1/2" }, { 4, "1 bar" } }

-- The quick strip edits selected notes, or visible notes when none are selected.
function PR.quick_velocity(kind)
  if not PR.take then return end
  local list = PR.sel_notes()
  if #list == 0 then
    for _, n in ipairs(PR.notes) do
      if not n.hidden then list[#list + 1] = n end
    end
  end
  if #list == 0 then return end
  local a, b = math.huge, -math.huge
  for _, n in ipairs(list) do a, b = min(a, n.qs), max(b, n.qs) end
  local changed = false
  for _, n in ipairs(list) do
    local v
    if kind == "set" then
      v = cfg.quick_vel
    elseif kind == "random" then
      v = math.random(1, clamp(floor(cfg.quick_rand + 0.5), 1, 127))
    elseif kind == "ramp" then
      local t = b > a and (n.qs - a) / (b - a) or 0
      v = cfg.quick_ramp_a + (cfg.quick_ramp_b - cfg.quick_ramp_a) * t
    elseif kind == "deviation" then v = n.vel + math.random(-cfg.quick_dev, cfg.quick_dev) end
    v = clamp(floor(v + 0.5), 1, 127)
    if v ~= n.vel then
      r.MIDI_SetNote(n.tk or PR.take, n.i, nil, nil, nil, nil, nil, nil, v, true)
      n.vel, changed = v, true
    end
  end
  if changed then PR.commit("velocity " .. kind) end
end

function Draw.bottombar()
  local W = gfx.w
  local y, h = Lay.bb_y + px(22), px(26)
  local left = Lay.transform_w + px(3)
  rect(0, Lay.bb_y, W, Lay.bb_h, C.panel)
  rect(0, Lay.bb_y, W, 1, C.border)
  local qx, qy, qh = left, Lay.bb_y + px(2), px(18)
  gfx.setfont(2)
  local function quick(id, label, kind, value, key, width, tip)
    local bw = px(70)
    local clicked, hover = button(id, qx, qy, bw, qh, label, false)
    if clicked then PR.quick_velocity(kind) end
    if hover then status = tip end
    qx = qx + bw + px(3)
    field(id .. "value", qx, qy, width, qh, label, cfg[key], function(v) return tostring(floor(v + 0.5)) end,
      0.3, kind == "deviation" and 0 or 1, 127, value,
      function(v)
        cfg[key] = floor(v + 0.5)
        save_cfg(key)
      end, tip .. "; drag or right-click to enter")
    qx = qx + width + px(10)
  end
  quick("qvel", "Velocity", "set", 100, "quick_vel", px(36), "Set note velocity")
  quick("qrand", "Randomize", "random", 100, "quick_rand", px(36), "Random velocity from 1 to this value")
  quick("qramp", "Ramp", "ramp", 101, "quick_ramp_a", px(36), "Ramp velocity from this value to the next")
  field("qrampend", qx, qy, px(36), qh, "Ramp end", cfg.quick_ramp_b, function(v) return tostring(floor(v + 0.5)) end,
    0.3, 1, 127, 101, function(v)
      cfg.quick_ramp_b = floor(v + 0.5)
      save_cfg("quick_ramp_b")
    end,
    "Ramp end velocity; drag or right-click to enter")
  qx = qx + px(46)
  quick("qdev", "Deviation", "deviation", 0, "quick_dev", px(36), "Random deviation around each note's velocity")
  rect(0, y, W, 1, C.border)
  local x, by, bh = left, y + px(4), h - px(8)
  gfx.setfont(2)
  -- (the transport: one joined group, `first` / `last` its ends)
  local function ibtn(id, kind, on, tip, fn, first, last)
    local clicked, hover = button(id, x, by, px(24), bh, "", on, false, nil, { first, last })
    Draw.transport_icon(kind, x + px(12), by + bh / 2, on and C.accent_text or C.text)
    if clicked then fn() end
    if hover then status = tip end
    x = x + px(24) + 1
  end
  -- (the left side only as far as the right side's controls: the last ones go first)
  local limit = W - px(6) - px(120) - px(160) - px(86)
  local function fits(w) return x + w <= limit end
  local function lbl(s_)
    local tw = gfx.measurestr(s_)
    if not fits(tw + px(6)) then return end
    text(s_, x, y, tw + px(4), h, C.faint, 4, 2)
    x = x + tw + px(6)
  end
  local function drop(id, label, w, tip, fn)
    if not fits(w) then return end
    local clicked, hover = button(id, x, by, w, bh, "", false)
    text(label, x + px(6), by, w - px(18), bh, C.text, 4, 2)
    col(C.text)
    local tx, ty = x + w - px(11), by + floor(bh / 2) - px(1)
    gfx.triangle(tx, ty, tx + px(6), ty, tx + px(3), ty + px(3))
    if clicked or (hover and M.rpress and not active) then
      fn()
      if menu_req then menu_req.at = { x = x, y = by, w = w, h = bh } end
    end
    if hover then status = tip end
    x = x + w + px(5)
  end
  local ps = r.GetPlayState()
  local is, ie = PR.item_range()
  ibtn("bbstart", "start", false, "Go to the start of the clip", function() r.SetEditCurPos(r.TimeMap2_QNToTime(0, is), true, true) end, true)
  ibtn("bbplay", "play", ps & 1 == 1 and ps & 2 == 0, "Play", function() r.Main_OnCommand(1007, 0) end)
  ibtn("bbpause", "pause", ps & 2 == 2, "Pause", function() r.Main_OnCommand(1008, 0) end)
  ibtn("bbstop", "stop", false, "Stop", function() r.Main_OnCommand(1016, 0) end)
  ibtn("bbend", "end", false, "Go to the end of the clip", function() r.SetEditCurPos(r.TimeMap2_QNToTime(0, ie), true, true) end)
  ibtn("bbrep", "repeat", r.GetToggleCommandState(1068) == 1, "Repeat (loop playback)", function() r.Main_OnCommand(1068, 0) end, false, true)
  x = x + px(12)
  lbl("Grid:")
  local gname = cfg.grid <= 0 and (cfg.grid_adapt == -1 and "Adaptive" or (PR.ADAPT_NAMES[cfg.grid_adapt] or "Adaptive")) or ("1/" .. floor(4 / cfg.grid + 0.5))
  if cfg.grid >= 4 then gname = floor(cfg.grid / 4) .. " bar" end
  drop("bbgrid", gname, px(84), "Grid size", function() menu_req = { kind = "grid" } end)
  local gt = cfg.grid_type or "straight"
  drop("bbgtype", gt == "swing" and ("swing " .. floor(cfg.swing) .. "%") or gt, px(84), "Straight / triplet / dotted / swing (right-click on swing: amount)", function() menu_req = { kind = "gridtype" } end)
  lbl("Notes:")
  local nl = "Grid"
  for _, e in ipairs(PR.NOTE_LENS) do
    if e[1] == cfg.note_len then nl = e[2] end
  end
  drop("bbnlen", nl, px(84), "Length of new notes", function() menu_req = { kind = "notelen" } end)
  -- key snap: a checkbox
  if fits(px(84)) then
    local ks_hv = inrect(M.x, M.y, x, by, px(78), bh) and not active
    rrect(x, by + floor((bh - px(12)) / 2), px(12), px(12), px(2), cfg.key_snap and C.accent or C.field)
    if cfg.key_snap then
      col(C.accent_text)
      gfx.line(x + px(3), by + bh / 2, x + px(5), by + bh / 2 + px(3))
      gfx.line(x + px(5), by + bh / 2 + px(3), x + px(9), by + bh / 2 - px(3))
    end
    text("Key snap", x + px(16), y, px(70), h, cfg.scale_on and C.text or C.faint, 4, 2)
    if ks_hv then status = "Key snap: new and moved notes land on the scale (" .. PR.NOTE_NAMES[cfg.root + 1] .. " " .. cfg.scale_name .. ")" end
    if ks_hv and M.lpress then
      active = { id = "swallow" }
      cfg.key_snap = not cfg.key_snap
      save_cfg("key_snap")
    end
    x = x + px(84)
  end
  lbl("Color:")
  local cm = ({ velocity = "Velocity", pitch = "Pitch", degree = "Scale degree", track = "Track", clip = "Clip" })[cfg.color_mode] or "Velocity"
  drop("bbcol", cm, px(110), "Note colors", function() menu_req = { kind = "colors" } end)
  -- right side: track list toggle, the edited item, the channel
  local rx = W - px(6)
  local chw, itw = px(120), px(160)
  x = rx - chw
  drop("bbch", cfg.filter_ch < 0 and "All channels" or ("Channel " .. (cfg.filter_ch + 1)), chw, "Channel: show / edit one channel (new notes go there too)", function() menu_req = { kind = "chanfilter" } end)
  x = rx - chw - itw - px(5)
  local tn = "No item"
  if PR.track then
    local _, n = r.GetSetMediaTrackInfo_String(PR.track, "P_NAME", "", false)
    tn = n ~= "" and n or ("Track " .. floor(r.GetMediaTrackInfo_Value(PR.track, "IP_TRACKNUMBER")))
  end
  drop("bbitem", tn, itw, "The edited item (and the other MIDI items to show / edit)", function() menu_req = { kind = "takes" } end)
  x = rx - chw - itw - px(80)
  local clicked, hover = button("bbtl", x, by, px(64), bh, "Tracks", cfg.tracklist)
  if clicked then
    cfg.tracklist = not cfg.tracklist
    save_cfg("tracklist")
  end
  if hover then status = "Track list: all MIDI items, by track (show / lock / edit)" end
end

-- Quantize settings + humanize, over the piano roll
PR.Q_KEYS = { "q_grid", "swing", "q_start", "q_end", "q_amount", "h_time", "h_vel" }
function Draw.qdlg()
  local dialog = PR.qdlg
  local W, H = gfx.w, gfx.h
  rect(0, 0, W, H, { 0, 0, 0 }, 0.45)
  local w, h = px(320), px(296)
  local x, y = floor((W - w) / 2), floor((H - h) / 2)
  rrect(x, y, w, h, px(5), C.panel)
  rframe(x, y, w, h, px(5), C.border)
  gfx.setfont(3)
  text("Quantize Settings", x + px(14), y + px(8), w - px(28), px(20), C.text, 4, 3)
  gfx.setfont(2)
  local lx, cx = x + px(14), x + px(120)
  local cw = w - px(134)
  local yy = y + px(40)
  local bh = px(22)
  -- quantize to
  text("Quantize to", lx, yy, px(100), bh, C.text, 4, 2)
  local gname = "Current grid"
  for _, e in ipairs(PR.Q_GRIDS) do
    if e[1] == cfg.q_grid then gname = e[2] end
  end
  local qopen = button("qgrid", cx, yy, cw, bh, gname, false)
  col(C.text)                                -- (its arrow, drawn: the font has no ▾)
  gfx.triangle(cx + cw - px(14), yy + bh / 2 - px(2), cx + cw - px(6), yy + bh / 2 - px(2), cx + cw - px(10), yy + bh / 2 + px(2))
  if qopen then
    local items = {}
    for _, e in ipairs(PR.Q_GRIDS) do items[#items + 1] = { e[2], function() cfg.q_grid = e[1] end, checked = cfg.q_grid == e[1] } end
    popup(items)
  end
  yy = yy + bh + px(8)
  text("Swing", lx, yy, px(100), bh, C.text, 4, 2)
  field("qswing", cx, yy, cw, bh, "Swing", cfg.swing, function(v) return string.format("%d %%", floor(v + 0.5)) end,
    1, -100, 100, 50, function(v) cfg.swing = floor(v + 0.5) end,
    "Swing amount for Swing (current grid); 0 gives straight timing")
  yy = yy + bh + px(8)
  -- adjust note: start / end
  text("Adjust note", lx, yy, px(100), bh, C.text, 4, 2)
  local half = floor((cw - px(6)) / 2)
  if button("qstart", cx, yy, half, bh, "Start", cfg.q_start) then cfg.q_start = not cfg.q_start end
  if button("qend", cx + half + px(6), yy, half, bh, "End", cfg.q_end) then cfg.q_end = not cfg.q_end end
  yy = yy + bh + px(8)
  -- amount
  text("Amount", lx, yy, px(100), bh, C.text, 4, 2)
  field("qamt", cx, yy, cw, bh, "Amount", cfg.q_amount, function(v) return string.format("%d %%", floor(v + 0.5)) end, 1, 0, 100, 100,
    function(v) cfg.q_amount = floor(v + 0.5) end, "Amount: how far the notes move to the grid (drag, double-click: 100 %)")
  yy = yy + bh + px(14)
  -- humanize
  rect(lx, yy - px(6), w - px(28), 1, C.border)
  text("Humanize", lx, yy, px(100), bh, C.faint, 4, 3)
  yy = yy + bh
  text("Timing", lx, yy, px(100), bh, C.text, 4, 2)
  field("htime", cx, yy, cw, bh, "Timing", cfg.h_time, function(v) return string.format("+/- %d %% of the grid", floor(v + 0.5)) end, 0.5, 0, 50, 0,
    function(v) cfg.h_time = floor(v + 0.5) end, "Humanize timing: random offsets up to this much of the grid (drag, double-click: off)")
  yy = yy + bh + px(6)
  text("Velocity", lx, yy, px(100), bh, C.text, 4, 2)
  field("hvel", cx, yy, cw, bh, "Velocity", cfg.h_vel, function(v) return string.format("+/- %d", floor(v + 0.5)) end, 0.3, 0, 40, 0,
    function(v) cfg.h_vel = floor(v + 0.5) end, "Humanize velocity: random changes up to this much (drag, double-click: off)")
  -- OK / Cancel
  local by = y + h - bh - px(12)
  if not dialog.saved then
    dialog.saved = {}
    for _, k in ipairs(PR.Q_KEYS) do dialog.saved[k] = cfg[k] end
  end
  if button("qok", x + w - px(172), by, px(76), bh, "OK", true) then
    Draw.qdlg_close(true)
    return
  end
  if button("qcancel", x + w - px(90), by, px(76), bh, "Cancel", false) then
    Draw.qdlg_close(false)
    return
  end
  local n = #PR.sel_notes()
  text(n > 0 and (n .. " selected notes") or "all notes", lx, by, px(110), bh, C.faint, 4, 2)
  if (M.lrel or not M.lb) then active = nil end
  Cur.apply()
end
-- OK: the settings kept and the notes quantized; Cancel: the settings back as they were
function Draw.qdlg_close(apply)
  if apply then
    for _, k in ipairs(PR.Q_KEYS) do save_cfg(k) end
    PR.quantize()
  else
    for k, v in pairs(PR.qdlg.saved or {}) do cfg[k] = v end
  end
  PR.qdlg = nil
end
function Draw.qdlg_key(c)
  if c == 27 then Draw.qdlg_close(false) elseif c == 13 then Draw.qdlg_close(true) end
end

-- Humanize (H, like REAPER's MIDI editor dialog): timing (% of the grid), velocity (%), timing bias
-- (later / earlier), new random seed; the notes show the result live, OK keeps it, Cancel / Esc doesn't
function PR.hdlg_open()
  if not PR.take then return end
  local list = PR.sel_notes()
  if #list == 0 then
    for _, n in ipairs(PR.notes) do
      if not n.hidden then list[#list + 1] = n end
    end
  end
  if #list == 0 then return end
  local dialog = { list = list, orig = {}, rnd = {} }
  for _, n in ipairs(list) do dialog.orig[n] = { qs = n.qs, qe = n.qe, vel = n.vel } end
  -- (a random pair per note; matching pitch and start across clips take the first one's)
  function dialog.reseed()
    for _, n in ipairs(dialog.list) do dialog.rnd[n] = { math.random() * 2 - 1, math.random() * 2 - 1 } end
  end
  dialog.reseed()
  PR.hdlg = dialog
end
function PR.hdlg_apply(dialog)
  local grid = PR.grid_qn()
  local bias = clamp(cfg.hz_bias / 100, -1, 1)
  local of, groups = PR.hz_groups(dialog.list, function(n) return dialog.orig[n].qs end)
  local gdq = {}
  for _, grp in ipairs(groups) do
    local u = dialog.rnd[grp[1]]
    local t = u[1] * (1 - abs(bias)) + bias              -- (bias: the random offsets lean later / earlier)
    local lo, hi = PR.hz_room(grp, function(n) return dialog.orig[n].qs end, function(n) return dialog.orig[n].qe end)
    gdq[grp] = clamp(t * cfg.hz_time / 100 * grid, lo, hi)
  end
  for _, n in ipairs(dialog.list) do
    local orig_note, random = dialog.orig[n], dialog.rnd[of[n][1]]
    local dq = gdq[of[n]]
    n.qs, n.qe = orig_note.qs + dq, orig_note.qe + dq
    -- velocity: random by up to the spread (% of 127), leaning softer / harder by the bias, kept in range
    local vb = clamp(cfg.hz_vbias / 100, -1, 1)
    local vu = random[2] * (1 - abs(vb)) + vb
    local lo_, hi_ = min(cfg.hz_vmin, cfg.hz_vmax), max(cfg.hz_vmin, cfg.hz_vmax)
    local nvel = orig_note.vel + vu * cfg.hz_vel / 100 * 127
    -- the curve: + lifts the softer velocities (and compresses), - lowers them (expands)
    if cfg.hz_vcurve ~= 0 then
      local x_ = clamp(nvel / 127, 0, 1)
      nvel = 127 * x_ ^ (2 ^ (-cfg.hz_vcurve / 50))
    end
    n.vel = clamp(floor(nvel + 0.5), max(1, lo_), min(127, hi_))
  end
end
PR.HZ_KEYS = { "hz_time", "hz_bias", "hz_vel", "hz_vbias", "hz_vcurve", "hz_vmin", "hz_vmax" }
function PR.hdlg_close(ok)
  local dialog = PR.hdlg
  PR.hdlg = nil
  if not dialog then return end
  if ok then
    for _, k in ipairs(PR.HZ_KEYS) do save_cfg(k) end
    PR.hdlg_apply(dialog)
    local moved = {}
    for _, n in ipairs(dialog.list) do moved[n] = dialog.orig[n] or true end
    if PR.write_safe(PR.overlap_resolve(PR.notes, function(n) return n.sel end, 1e-6), moved) then
      PR.commit("humanize")
    end
  else
    for _, k in ipairs(PR.HZ_KEYS) do
      if dialog.saved then cfg[k] = dialog.saved[k] end
    end
    for n, o in pairs(dialog.orig) do n.qs, n.qe, n.vel = o.qs, o.qe, o.vel end
  end
  PR.load(true)
end
function Draw.hdlg()
  local dialog = PR.hdlg
  if not dialog.saved then
    dialog.saved = {}
    for _, k in ipairs(PR.HZ_KEYS) do dialog.saved[k] = cfg[k] end
  end
  PR.hdlg_apply(dialog)
  local W, H = gfx.w, gfx.h
  rect(0, 0, W, H, { 0, 0, 0 }, 0.25)
  local w, h = px(320), px(384)
  local x, y = floor((W - w) / 2), floor((H - h) / 2)
  rrect(x, y, w, h, px(5), C.panel)
  rframe(x, y, w, h, px(5), C.border)
  gfx.setfont(3)
  text("Humanize Notes", x + px(14), y + px(8), w - px(28), px(20), C.text, 4, 3)
  gfx.setfont(2)
  local lx, cx = x + px(14), x + px(120)
  local cw = w - px(134)
  local yy = y + px(40)
  local bh = px(22)
  local function row(label, id, value, fmt, step, lo, hi, reset, key, tip)
    text(label, lx, yy, px(100), bh, C.text, 4, 2)
    field(id, cx, yy, cw, bh, label, value, fmt, step, lo, hi, reset, function(v) cfg[key] = floor(v + 0.5) end, tip)
    yy = yy + bh + px(6)
  end
  local function lean(a, b)
    return function(v)
    v = floor(v + 0.5)
    return v == 0 and "centered" or (v > 0 and string.format("%d %% %s", v, b) or string.format("%d %% %s", -v, a))
  end
  end
  row("Timing", "hztime", cfg.hz_time, function(v) return string.format("%d %% of the grid", floor(v + 0.5)) end, 0.5, 0, 100, 0, "hz_time",
    "Timing: random offsets up to this much of the grid (drag, double-click: off)")
  row("Timing bias", "hzbias", cfg.hz_bias, lean("earlier", "later"), 1, -100, 100, 0, "hz_bias",
    "Timing bias: right = the notes lean later, left = earlier (drag, double-click: centered)")
  yy = yy + px(4)
  rect(lx, yy - px(5), w - px(28), 1, C.border)
  row("Velocity spread", "hzvel", cfg.hz_vel, function(v) return string.format("+/- %d %%", floor(v + 0.5)) end, 0.5, 0, 100, 0, "hz_vel",
    "Velocity spread: random changes up to this much (% of the velocity range; drag, double-click: off)")
  row("Velocity bias", "hzvbias", cfg.hz_vbias, lean("softer", "harder"), 1, -100, 100, 0, "hz_vbias",
    "Velocity bias: right = the changes lean harder, left = softer (drag, double-click: centered)")
  row("Velocity curve", "hzvcurve", cfg.hz_vcurve, function(v)
      v = floor(v + 0.5)
      return v == 0 and "straight" or (v > 0 and string.format("+%d (soft notes louder)", v) or string.format("%d (soft notes softer)", v))
    end, 1, -100, 100, 0, "hz_vcurve",
    "Velocity curve: + lifts the softer velocities toward the louder ones, - pushes them down (drag, double-click: straight)")
  row("Lowest velocity", "hzvmin", cfg.hz_vmin, function(v) return tostring(floor(v + 0.5)) end, 0.5, 1, 127, 1, "hz_vmin",
    "Lowest velocity the notes can get (drag, double-click: 1)")
  row("Highest velocity", "hzvmax", cfg.hz_vmax, function(v) return tostring(floor(v + 0.5)) end, 0.5, 1, 127, 127, "hz_vmax",
    "Highest velocity the notes can get (drag, double-click: 127)")
  -- the two options (on by default)
  local function check(key, label, tip)
    local hover = inrect(M.x, M.y, lx, yy, w - px(28), bh) and not active
    rrect(lx, yy + floor((bh - px(12)) / 2), px(12), px(12), px(2), cfg[key] and C.accent or C.field)
    if cfg[key] then
      col(C.accent_text)
      gfx.line(lx + px(3), yy + bh / 2, lx + px(5), yy + bh / 2 + px(3))
      gfx.line(lx + px(5), yy + bh / 2 + px(3), lx + px(9), yy + bh / 2 - px(3))
    end
    text(label, lx + px(18), yy, w - px(46), bh, C.text, 4, 2)
    if hover then status = tip end
    if hover and M.lpress then
      active = { id = "swallow" }
      cfg[key] = not cfg[key]
      save_cfg(key)
    end
    yy = yy + bh + px(4)
  end
  yy = yy + px(4)
  rect(lx, yy - px(5), w - px(28), 1, C.border)
  check("hz_same", "Same note across clips", "Notes at the same time and pitch in edited clips move and change alike; chord pitches keep their spread")
  check("hz_keep", "Keep notes in the clip", "No note is moved to start before its clip or end after it (it can still move the other way)")
  yy = yy + px(4)
  if button("hzseed", lx, yy, px(140), bh, "New random seed", false) then dialog.reseed() end
  local by = y + h - bh - px(12)
  if button("hzok", x + w - px(172), by, px(76), bh, "OK", true) then
    PR.hdlg_close(true)
    return
  end
  if button("hzcancel", x + w - px(90), by, px(76), bh, "Cancel", false) then
    PR.hdlg_close(false)
    return
  end
  text(#dialog.list .. (PR.sel_notes()[1] and " selected notes" or " notes"), lx, by, px(110), bh, C.faint, 4, 2)
  if (M.lrel or not M.lb) then active = nil end
  Cur.apply()
end
function Draw.hdlg_key(c)
  if c == 27 then PR.hdlg_close(false) elseif c == 13 then PR.hdlg_close(true) end
end

-- a headphones icon
function Draw.headphones(cx, cy, color)
  col(color)
  local rr = px(6)
  local px0, py0
  for k = 0, 12 do
    local a = math.pi + k / 12 * math.pi
    local xx, yy = cx + math.cos(a) * rr, cy + px(1) + math.sin(a) * rr
    if px0 then gfx.line(px0, py0, xx, yy, 1) end
    px0, py0 = xx, yy
  end
  gfx.rect(floor(cx - rr - px(1)), floor(cy + px(1)), px(3), px(5), 1)
  gfx.rect(floor(cx + rr - px(1)), floor(cy + px(1)), px(3), px(5), 1)
end

-- toolbar: mode switches clip view, plus REAPER's grid / snap
function Draw.toolbar(W)
  local h = Lay.tb_h
  rect(0, 0, W, h, C.panel)
  rect(0, h - 1, W, 1, C.border)
  local x, y, bh = px(6), px(4), h - px(8)
  -- Buttons that belong together are drawn as one group: joined, rounded only at its ends, a hairline
  -- between them, a gap after. An item: { id, label, on, tip, fn, w = width, on_col, rclick = fn on a
  -- right-click, press = fn on a press, icon = fn(x, y, w, h, color) drawn on it }
  local function group(items)
    gfx.setfont(2)
    for k, item in ipairs(items) do
      local w = item.w or (gfx.measurestr(item.label) + px(14))
      local hit = inrect(M.x, M.y, x, y, w, bh)
      if hit and M.lpress and item.press then item.press() end
      local clicked, hover = button(item.id, x, y, w, bh, item.label, item.on, false, item.on_col, { k == 1, k == #items })
      if item.icon then item.icon(x, y, w, bh, item.on and C.accent_text or C.text) end
      if clicked and item.fn then item.fn() end
      if hover then status = item.tip end
      if hit and M.rpress and item.rclick and not active then item.rclick() end
      x = x + w + 1
    end
    x = x - 1 + px(8)
  end
  -- the clip: its color (click to change it), its track and its name
  if PR.take then
    local sw = px(14)
    local sy = floor((h - sw) / 2)
    local hover = inrect(M.x, M.y, x, sy, sw, sw) and not active
    rrect(x, sy, sw, sw, px(3), Draw.clip_color())
    if hover then
      rframe(x, sy, sw, sw, px(3), C.text)
      status = "Clip color (click to change)"
    end
    if hover and M.lpress then
      active = { id = "swallow" }
      menu_req = { kind = "clipcolor" }
    end
    x = x + sw + px(7)
    local _, tn = r.GetSetMediaItemTakeInfo_String(PR.take, "P_NAME", "", false)
    local _, trn = r.GetSetMediaTrackInfo_String(PR.track, "P_NAME", "", false)
    tn = tn ~= "" and tn or "MIDI"
    -- (the track dimmed, the clip in full; together at most the room they always had)
    gfx.setfont(3)
    local room = px(150)
    if trn ~= "" then
      local tw = min(gfx.measurestr(trn), floor(room * 0.45))
      text(trn, x, 0, tw, h, C.faint, 4, 3)
      -- (a chevron between them, drawn)
      local cx, cy = x + tw + px(6), floor(h / 2)
      col(C.faint)
      gfx.line(cx, cy - px(3), cx + px(3), cy, 1)
      gfx.line(cx + px(3), cy, cx, cy + px(3), 1)
      text(tn, x + tw + px(14), 0, room - tw - px(14), h, C.text, 4, 3)
    else
      text(tn, x, 0, room, h, C.text, 4, 3)
    end
  else
    text("No MIDI item", x, 0, px(150), h, C.faint, 4, 3)
  end
  x = x + px(158)
  if PR.track and r.ValidatePtr2(0, PR.track, "MediaTrack*") then
    -- the track's mute and solo
    local tr = PR.track
    local muted = r.GetMediaTrackInfo_Value(tr, "B_MUTE") == 1
    local solo = r.GetMediaTrackInfo_Value(tr, "I_SOLO") > 0
    group({
      { id = "tmute", label = "M", w = px(22), on = muted, on_col = { 0.95, 0.35, 0.3 },
        tip = muted and "Unmute the track" or "Mute the track",
        fn = function()
          r.SetMediaTrackInfo_Value(tr, "B_MUTE", muted and 0 or 1)
          r.Undo_OnStateChangeEx2(0, muted and "Unmute track" or "Mute track", 1, -1)
        end },
      { id = "tsolo", label = "S", w = px(22), on = solo, on_col = { 0.95, 0.8, 0.2 },
        tip = solo and "Unsolo the track" or "Solo the track, only it (ctrl+click: add it to the soloed ones)",
        press = function() PR.solo_add = M.ctrl end,      -- (ctrl as it was pressed)
        fn = function()
          if solo then
            r.SetMediaTrackInfo_Value(tr, "I_SOLO", 0)
          else
            if not (M.ctrl or PR.solo_add) then
              for i = 0, r.CountTracks(0) - 1 do
                local t = r.GetTrack(0, i)
                if t ~= tr and r.GetMediaTrackInfo_Value(t, "I_SOLO") > 0 then r.SetMediaTrackInfo_Value(t, "I_SOLO", 0) end
              end
            end
            r.SetMediaTrackInfo_Value(tr, "I_SOLO", 1)
          end
          r.Undo_OnStateChangeEx2(0, solo and "Unsolo track" or "Solo track", 1, -1)
        end },
    })
  end
  group({
    { id = "tdraw", label = "Draw", on = cfg.draw, tip = "Draw mode (B): click to add notes, drag to paint", fn = cfg_toggle("draw") },
    { id = "ttrans", label = "Transform", on = cfg.transforms, tip = "Show or hide MIDI transform tools on the left", fn = cfg_toggle("transforms") },
    -- preview : hear notes while adding / editing them - M
    { id = "tprev", label = "", w = px(28), on = cfg.audition, fn = cfg_toggle("audition"),
      tip = "Preview (M): hear the notes while adding and editing them (only the edited track hears it)",
      icon = function(bx, by, bw, bh_, c) Draw.headphones(bx + bw / 2, by + bh_ / 2, c) end },
  })
  group({
    { id = "tsnap", label = "Snap", on = cfg.snap, tip = "Snap to grid (hold alt while dragging = no snap)", fn = cfg_toggle("snap") },
    { id = "tfold", label = "Fold", on = cfg.fold, tip = "Fold: only the rows with notes (Fold to scale: in the scale menu)", fn = cfg_toggle("fold") },
    { id = "tscale", label = PR.NOTE_NAMES[cfg.root + 1] .. " " .. cfg.scale_name, on = cfg.scale_on,
      tip = "Scale: highlight it (right-click: key / scale)", fn = cfg_toggle("scale_on"),
      rclick = function() menu_req = { kind = "scale" } end },
  })
  group({
    { id = "tchl", label = "Chords", on = cfg.chords, tip = "Chord lane: the chords in the clip (like Lil Chordbox)", fn = cfg_toggle("chords") },
    { id = "tpan", label = "Chord Panel", on = cfg.panel, tip = "Chord panel: diatonic chords to insert", fn = cfg_toggle("panel") },
    { id = "tstep", label = "Steps", on = cfg.steps, tip = "Step sequencer view", fn = cfg_toggle("steps") },
  })
  -- MPE and the expression on the roll; "Lock st" only while a pitch lane is open
  local pitch_lane = cfg.overlay == "pb"
  for _, k in ipairs(PR.lane_keys()) do
    if k == "pb" or k == "mpe_pb" then pitch_lane = true end
  end
  local ov = cfg.overlay ~= "" and PR.lane(cfg.overlay)
  local expr = {}
  if pitch_lane then
    expr[#expr + 1] = { id = "tpbsnap", label = "Lock st", on = cfg.pb_snap, fn = cfg_toggle("pb_snap"),
      tip = "Pitch bend and MPE pitch lock to whole semitones (alt while editing: free)" }
  end
  expr[#expr + 1] = { id = "tmpe", label = "MPE", on = cfg.mpe, fn = cfg_toggle("mpe"),
    tip = "MPE: every new note on its own channel; per-note pitch / slide / pressure lanes" }
  expr[#expr + 1] = { id = "tov", label = ov and ("On roll: " .. ov.name) or "On roll: -", on = ov and true or false,
    tip = "Show a CC lane ON the piano roll (right-click: edit it there)", fn = function() menu_req = { kind = "overlay" } end,
    rclick = ov and function()
      cfg.overlay_edit = not cfg.overlay_edit
      save_cfg("overlay_edit")
    end or nil }
  group(expr)
  local looped = PR.item and r.GetMediaItemInfo_Value(PR.item, "B_LOOPSRC") == 1
  group({
    { id = "tq", label = "Quantize", tip = "Quantize the selected notes (all if none) - ctrl+U; right-click / ctrl+shift+U: settings",
      fn = function() PR.quantize() end, rclick = function() PR.qdlg = {} end },
    { id = "tleg", label = "Legato", tip = "Legato: each selected note lasts until the next", fn = function() PR.legato() end },
    { id = "tfit", label = "Fit", tip = "Fit the clip into view (Z)", fn = function() PR.fit() end },
    { id = "tloop", label = "Loop", on = looped,
      tip = "Loop the clip (the item repeats its notes when extended); drag the clip end in the ruler to extend it",
      fn = function()
        if PR.item then
          r.SetMediaItemInfo_Value(PR.item, "B_LOOPSRC", looped and 0 or 1)
          r.UpdateArrange()
          r.Undo_OnStateChange_Item(0, "Piano roll: clip loop", PR.item)
        end
      end },
  })
  local filt = cfg.filter_ch >= 0 or cfg.filter_vlo > 1 or cfg.filter_vhi < 127
  group({ { id = "tfilt", label = "Filter", on = filt, tip = "Event filter: channel, velocity range", fn = function() menu_req = { kind = "filter" } end } })
  -- menu
  local mx = W - px(30)
  local opened, menu_hover = button("tmenu", mx, y, px(24), bh, "", false)
  U.menu_icon(mx, y, px(24), bh, C.text, px)
  if opened or (menu_hover and M.rpress and not active) then menu_req = { kind = "main" } end
end

-- chord lane (Lil Chordbox): chord names over their time
function Draw.chord_lane()
  if not cfg.chords then return end
  local y, h = Lay.tb_h, Lay.chord_h
  rect(Lay.nx, y, Lay.nw, h, C.panel)
  text("Chords", Lay.transform_w + px(6), y, Lay.key_w - px(8), h, C.faint, 4, 2)
  -- (the chords over the view, a pixel's leeway each side: a long take has thousands)
  local q0, q1 = Lay.qn(Lay.nx) - 1 / PR.zoom, Lay.qn(Lay.nx + Lay.nw) + 1 / PR.zoom
  for _, chord in ipairs(PR.chords) do
    local x0, x1 = Lay.nx + Lay.nw, Lay.nx
    if chord.e >= q0 and chord.s <= q1 then x0, x1 = Lay.x(chord.s), Lay.x(chord.e) end
    if x1 > Lay.nx and x0 < Lay.nx + Lay.nw then
      local cx0, cx1 = max(x0, Lay.nx), min(x1, Lay.nx + Lay.nw)
      rrect(cx0 + 1, y + px(2), cx1 - cx0 - 2, h - px(4), px(3), C.header)
      text(chord.name, cx0 + px(4), y, cx1 - cx0 - px(6), h, C.text, 4, 2)
      if inrect(M.x, M.y, cx0, y, cx1 - cx0, h) then status = (chord.interval and "Interval: " or "Chord: ") .. chord.name .. " (click: select its notes)" end
      if inrect(M.x, M.y, cx0, y, cx1 - cx0, h) and M.lpress and not active then
        active = { id = "swallow" }
        local list = {}
        for _, n in ipairs(PR.notes) do
          if n.qs < chord.e and n.qe > chord.s and not n.mute then list[#list + 1] = n end
        end
        PR.select_only(list)
      end
    end
  end
end

-- per-note MPE pitch (pitch bend on the note's channel) as a line on the note
function Draw.mpe_curve(n, x0, x1, y)
  -- per-note pitch only means something on a channel of its own: a note on the master channel, or
  -- sharing its channel with another overlapping note, would show the channel's pitch bend instead
  if PR.mpe_shared_hash ~= PR.hash then
    PR.mpe_shared_hash, PR.mpe_shared = PR.hash, {}
    local by = {}
    for _, note in ipairs(PR.notes) do
      by[note.ch] = by[note.ch] or {}
      table.insert(by[note.ch], note)
    end
    for _, list in pairs(by) do
      table.sort(list, function(a, b) return a.qs < b.qs end)
      for i = 2, #list do
        if list[i].qs < list[i - 1].qe - 1e-6 then
          PR.mpe_shared[list[i]] = true
          PR.mpe_shared[list[i - 1]] = true
        end
      end
    end
  end
  local own = n.ch ~= cfg.chan and not PR.mpe_shared[n]
  local edit = cfg.overlay == "mpe_pb" and cfg.overlay_edit and (n.tk or PR.take) == PR.take
  local points = {}
  if own then
    for _, ev in ipairs(PR.ccs) do
      if ev.msg == 0xE0 and ev.ch == n.ch and ev.ppq >= n.s and ev.ppq <= n.e then
        points[#points + 1] = { Lay.x(ev.qn), ((ev.m3 * 128 + ev.m2) - 8192) / 8192 * cfg.mpe_pb, ev }
      end
    end
  end
  -- (being edited on the roll, every note has a line to click: a note without pitch points its flat
  -- one, a ghost -- else only an envelope dragged out of the lane below could be edited here)
  if #points == 0 and not edit then return end
  local mid = y + Lay.rh / 2
  local drag = active and active.id == "mpe_note_point" and active.note == n and active
  if drag then
    if M.lb then
      local q = clamp(M.alt and Lay.qn(M.x) or PR.snap(Lay.qn(M.x)), n.qs, n.qe)
      local st = PR.pitch_st(clamp((mid - M.y) / Lay.rh, -cfg.mpe_pb, cfg.mpe_pb))
      local L = PR.lane("mpe_pb")
      PR.set_ev(L, drag.ev, PR.ppq_on(n, q), PR.semi_raw(L, st))
      drag.changed = true
    elseif M.lrel then
      if drag.changed then PR.commit("edit note pitch") end
      active = nil
    end
  end
  -- (editing on the roll: in its marker color, over the notes -- a note without points a dashed ghost
  -- through its middle, to click; else subdued, behind them -- Draw.notes)
  local line_c = edit and C.marker or mix(Draw.note_color(n), C.faint, 0.6)
  local line_a = edit and 0.95 or 0.6
  col(line_c, line_a)
  local px0, py0 = x0, mid
  local on_point = false
  local function inside(xx, yy) return inrect(xx, yy, Lay.nx, Lay.ny, Lay.nw + 1, Lay.nh + 1) end
  if #points == 0 then
    local dash = px(4)
    for xx = x0, x1 - 1, 2 * dash do Lay.seg_box(xx, mid, min(xx + dash, x1), mid) end
  end
  for _, point in ipairs(points) do
    local yy = mid - point[2] * Lay.rh
    Lay.seg_box(px0, py0, point[1], yy)
    if edit and inside(point[1], yy) then
      local hit = abs(M.x - point[1]) <= px(6) and abs(M.y - yy) <= px(6)
      on_point = on_point or hit
      col(hit and C.text or C.accent)
      gfx.circle(point[1], yy, px(hit and 4 or 2.5), 1, 1)
      if hit and M.lpress and not active then
        active = { id = "mpe_note_point", note = n, ev = point[3] }
        status = "Drag this note's pitch point (Alt: free timing)"
      end
      col(line_c, line_a)
    end
    px0, py0 = point[1], yy
  end
  if #points > 0 then Lay.seg_box(px0, py0, x1, py0) end
  -- the line itself: a press on it is a new point there, dragged at once (the note's own channel first)
  if not edit or on_point or active or M.x < max(x0, Lay.nx) or M.x > min(x1, Lay.nx + Lay.nw) then return end
  local ly = py0
  local lx0, ly0 = x0, mid
  for _, point in ipairs(points) do
    local yy = mid - point[2] * Lay.rh
    if M.x <= point[1] then
      ly = point[1] > lx0 and ly0 + (yy - ly0) * (M.x - lx0) / (point[1] - lx0) or yy
      break
    end
    lx0, ly0 = point[1], yy
  end
  if abs(M.y - ly) > px(4) or not inside(M.x, M.y) then return end
  col(C.accent)
  Lay.seg_box(max(x0, M.x - px(12)), ly, min(x1, M.x + px(12)), ly)
  status = "Note pitch: click to add a point here and drag it (Alt: free timing)"
  if not M.lpress then return end
  local before = n.ch
  local ch = PR.mpe_claim(n)
  -- (no channel free: the pitch can't be the note's alone)
  if ch == cfg.chan or (not own and ch == before) then return end
  local L = PR.lane("mpe_pb")
  local q = clamp(M.alt and Lay.qn(M.x) or PR.snap(Lay.qn(M.x)), n.qs, n.qe)
  local ppq = PR.ppq_on(n, q)
  PR.insert_ev(L, ppq, PR.semi_raw(L, PR.pitch_st(clamp((mid - M.y) / Lay.rh, -cfg.mpe_pb, cfg.mpe_pb))), ch)
  r.MIDI_Sort(PR.take)
  PR.reload_ccs()
  for _, ev in ipairs(PR.ccs) do
    if ev.msg == 0xE0 and ev.ch == ch and abs(ev.ppq - ppq) < 1 then
      active = { id = "mpe_note_point", note = n, ev = ev, changed = true }
      break
    end
  end
end

-- The notes over the view's time span (a pixel's leeway each side), in the take's order. A frame
-- draws only these -- the notes, their velocity stems, the cursor over them -- so it costs what is
-- in view, not the whole take. Read from the notes' positions as they are (a drag moves them in
-- place); `fresh` reads them again within a frame (after a drag has moved them).
function PR.view_notes(fresh)
  if PR.vis_frame == Draw.frame and not fresh then return PR.vis end
  local q0, q1 = Lay.qn(Lay.nx) - 1 / PR.zoom, Lay.qn(Lay.nx + Lay.nw) + 1 / PR.zoom
  local vis = {}
  for _, n in ipairs(PR.notes) do
    if n.qe >= q0 and n.qs <= q1 then vis[#vis + 1] = n end
  end
  PR.vis, PR.vis_frame = vis, Draw.frame
  return vis
end

-- A looped clip longer than its source plays the source again and again: the take holds the notes once.
-- -> the loop's length and the first pass's start, the clip's start and end (all in quarter notes), or nil
-- when nothing repeats
function PR.loop_of(tk)
  if not (tk and r.ValidatePtr2(0, tk, "MediaItem_Take*")) then return nil end
  local it = r.GetMediaItemTake_Item(tk)
  if r.GetMediaItemInfo_Value(it, "B_LOOPSRC") ~= 1 then return nil end
  local slen, in_qn = r.GetMediaSourceLength(r.GetMediaItemTake_Source(tk))
  if not in_qn or slen <= 0 then return nil end
  local rate = r.GetMediaItemTakeInfo_Value(tk, "D_PLAYRATE")
  local len = slen / (rate > 0 and rate or 1)
  local base = r.MIDI_GetProjQNFromPPQPos(tk, 0)
  local pos = r.GetMediaItemInfo_Value(it, "D_POSITION")
  local q0, q1 = r.TimeMap2_timeToQN(0, pos), r.TimeMap2_timeToQN(0, pos + r.GetMediaItemInfo_Value(it, "D_LENGTH"))
  if len < 1e-3 or base + len >= q1 - 1e-6 then return nil end
  return len, base, q0, q1
end
-- A looped clip's loop on the ruler: its start and end (quarter notes, the pass the clip starts in), or nil
-- when the clip is not looped or not longer than its loop
function PR.loop_range(tk)
  local len, base = PR.loop_of(tk)
  if not len then return nil end
  return base, base + len
end
-- The loop's length (= the source's): its last event, "all notes off", is where the source ends. Not shorter
-- than its notes reach (an event can't move past that end). -> the length it got, or nil
function PR.set_loop_len(tk, base, new_len)
  local ok, buf = r.MIDI_GetAllEvts(tk, "")
  if not ok or #buf < 9 then return nil end
  local events, pos = {}, 1
  while pos <= #buf do
    local off, flags, msg, nxt = string.unpack("i4Bs4", buf, pos)
    events[#events + 1] = { off, flags, msg }
    pos = nxt
  end
  local last = events[#events]
  if last[3] ~= "\xB0\x7B\x00" then return nil end
  local before = 0
  for i = 1, #events - 1 do before = before + events[i][1] end
  local want = floor(r.MIDI_GetPPQPosFromProjQN(tk, base + new_len) - r.MIDI_GetPPQPosFromProjQN(tk, base) + 0.5)
  want = max(want, before + 1)
  if want == before + last[1] then return new_len end
  last[1] = want - before
  local parts = {}
  for i, e in ipairs(events) do parts[i] = string.pack("i4Bs4", e[1], e[2], e[3]) end
  if not r.MIDI_SetAllEvts(tk, table.concat(parts)) then return nil end
  return r.MIDI_GetProjQNFromPPQPos(tk, want) - base
end

-- the later passes of a looped clip: the notes again where they sound, paler (they are the first pass's
-- notes: edited there), and a line where each pass starts. Drawn before the notes themselves.
function Draw.loop_repeats()
  local nx, ny, nw, nh = Lay.nx, Lay.ny, Lay.nw, Lay.nh
  local vq0, vq1 = Lay.qn(nx), Lay.qn(nx + nw)
  local by_take, takes = {}, {}
  for _, n in ipairs(PR.notes) do
    local tk = n.tk or PR.take
    if tk and not n.hidden then
      local list = by_take[tk]
      if not list then
        list = {}
        by_take[tk], takes[#takes + 1] = list, tk
      end
      list[#list + 1] = n
    end
  end
  if PR.take and not by_take[PR.take] then by_take[PR.take], takes[#takes + 1] = {}, PR.take end
  local drawn = 0
  for _, tk in ipairs(takes) do
    local len, base, q0, q1 = PR.loop_of(tk)
    if len then
      local last = min(vq1, q1)
      for k = max(1, floor((vq0 - base) / len)), floor((last - base) / len) do
        local start = base + k * len
        local sx = Lay.x(start)
        if start > q0 and start < q1 and sx >= nx and sx < nx + nw then rect(floor(sx), ny, 1, nh, C.on, 0.35) end
        for _, n in ipairs(by_take[tk]) do
          -- (what the source holds: a note is cut where the source ends, and where the clip does)
          local qs, qe = n.qs + k * len, min(n.qe, base + len) + k * len
          qe = min(qe, q1)
          if n.qs < base + len - 1e-6 and n.qs >= base - 1e-6 and qs >= q0 - 1e-6 and qe > vq0 and qs < last and qe > qs then
            local y = Lay.row_of[n.pitch] and Lay.y(n.pitch)
            if y and y + Lay.rh > ny and y < ny + nh then
              local x0, x1 = floor(max(Lay.x(qs), nx) + 0.5), floor(min(Lay.x(qe), nx + nw) + 0.5)
              if x1 > x0 then
                Draw.note_shape(x0, y + 1, max(2, x1 - x0 - 1), Lay.rh - 2, mix(Draw.note_color(n), C.bg, 0.6))
                drawn = drawn + 1
              end
            end
          end
        end
        if drawn > 20000 then return end
      end
    end
  end
end

function Draw.notes()
  local nx, ny, nw, nh = Lay.nx, Lay.ny, Lay.nw, Lay.nh
  local hover_note, hover_edge
  -- drawing order: other notes, selected notes, the ones being edited (velocity / move) on top
  local editing = {}
  if active and active.orig and (active.id == "nedit") then
    for n in pairs(active.orig) do editing[n] = true end
  end
  if active and active.group and active.id == "lane" and active.vel then
    for _, n in ipairs(active.group) do editing[n] = true end
  end
  local order, se, top = {}, {}, {}
  local stamp = (PR.draw_stamp or 0) + 1
  PR.draw_stamp = stamp
  for _, n in ipairs(PR.view_notes(true)) do
    n.drawn_in = stamp
    if editing[n] then
      top[#top + 1] = n
      n.drawn_as = 3
    elseif n.sel then
      se[#se + 1] = n
      n.drawn_as = 2
    else
      order[#order + 1] = n
      n.drawn_as = 1
    end
  end
  -- shorter notes on top: drawn after the longer ones (the mouse finds the one drawn last, the short one)
  -- (last frame's order while it still holds the same notes, still longest first: sorting thousands
  -- of notes every frame was a fifth of a dense view's redraw)
  if cfg.short_on_top then
    local function longest_first(a, b) return (a.qe - a.qs) > (b.qe - b.qs) end
    local function sorted(list, as, last)
      if last and #last == #list then
        local prev = math.huge
        for _, n in ipairs(last) do
          local len = n.qe - n.qs
          if n.drawn_in ~= stamp or n.drawn_as ~= as or len > prev then
            last = nil
            break
          end
          prev = len
        end
        if last then return last end
      end
      table.sort(list, longest_first)
      return list
    end
    PR.drawn_order, PR.drawn_sel = sorted(order, 1, PR.drawn_order), sorted(se, 2, PR.drawn_sel)
    order, se = PR.drawn_order, PR.drawn_sel
  end
  -- (a new list: the sorted ones are kept for the next frame)
  local all = {}
  for _, n in ipairs(order) do all[#all + 1] = n end
  for _, n in ipairs(se) do all[#all + 1] = n end
  for _, n in ipairs(top) do all[#all + 1] = n end
  order = all
  -- ctrl+drag (copy): the originals show where they were, as the real notes
  if active and active.id == "nedit" and active.kind == "move" and active.moved and M.ctrl then
    for n, orig_note in pairs(active.orig) do
      local y = Lay.y(orig_note.pitch)
      if y and y + Lay.rh > ny and y < ny + nh then
        local x0, x1 = max(nx, Lay.x(orig_note.qs)), min(nx + nw, Lay.x(orig_note.qe))
        if x1 > x0 then
          local c = Draw.note_color({ pitch = orig_note.pitch, vel = orig_note.vel, mute = n.mute })
          Draw.note_shape(x0, y + 1, max(2, x1 - x0 - 1), Lay.rh - 2, c)
          if cfg.show_note_names and Lay.rh >= px(11) and x1 - x0 > px(26) then
            text(PR.label(orig_note.pitch), x0 + px(3), y, x1 - x0 - px(5), Lay.rh, lum(c) > 0.55 and { 0.05, 0.05, 0.05 } or { 0.95, 0.95, 0.95 }, 4, 2)
          end
        end
      end
    end
  end
  -- while notes are moved / resized: the notes they overlap show shortened / gone (what the release does)
  -- (the same while strumming, and with the humanize dialog's preview: nothing is written until the end,
  -- so going back shows the notes as they were)
  local plan
  if active and active.id == "nedit" and active.moved and active.kind ~= "vel" then
    plan = PR.overlap_plan(active)
  elseif active and active.id == "strum" then
    plan = PR.overlap_plan(active)
  elseif PR.hdlg then plan = PR.overlap_resolve(PR.notes, function(n) return n.sel end, 1e-6) end
  local after_end
  -- a note's place: its row's top and its x span, nil when it is out of view (or going)
  local function place(n)
    local pl = plan and plan[n]
    local y = not n.hidden and pl ~= "del" and Lay.y(n.pitch)
    if not (y and y + Lay.rh > ny and y < ny + nh) then return nil end
    local x0, x1 = Lay.x(type(pl) == "table" and pl.qs or n.qs), Lay.x(type(pl) == "table" and pl.qe or n.qe)
    if x1 > nx and x0 < nx + nw then return y, x0, x1 end
  end
  -- MPE pitch: behind the notes, subdued; edited on the roll, all of it over them (after the notes)
  local mpe_on_top = cfg.mpe and cfg.overlay == "mpe_pb" and cfg.overlay_edit
  if cfg.mpe and not mpe_on_top then
    for _, n in ipairs(order) do
      local y, x0, x1 = place(n)
      if y then Draw.mpe_curve(n, x0, x1, y) end
    end
  end
  -- the spans drawn so far (to outline a note drawn over another), by pitch and 32 px of the view:
  -- two shown notes that overlap do so somewhere in the view, so they share a cell there
  local drawn_at, none = {}, {}
  for _, n in ipairs(order) do
    local y, x0, x1 = place(n)
    if y then
      local cx0, cx1 = floor(max(x0, nx) + 0.5), floor(min(x1, nx + nw) + 0.5)   -- (whole pixels: a moving start doesn't shake the end)
      local color = Draw.note_color(n)
      Draw.note_shape(cx0, y + 1, max(2, cx1 - cx0 - 1), Lay.rh - 2, color)
      -- on top of another note of its pitch: a dark outline, so it can be told apart
      local k0, k1 = floor(max(x0, nx) / 32) * 128 + n.pitch, floor(min(x1, nx + nw) / 32) * 128 + n.pitch
      local over
      for k = k0, k1, 128 do
        for _, sp in ipairs(drawn_at[k] or none) do
          if sp[1] < x1 and sp[2] > x0 then
            over = true
            break
          end
        end
        if over then break end
      end
      if over then rframe(cx0, y + 1, max(2, cx1 - cx0 - 1), Lay.rh - 2, px(2), shade(color, -0.55)) end
      local span = { x0, x1 }
      for k = k0, k1, 128 do
        local spans = drawn_at[k]
        if spans then spans[#spans + 1] = span else drawn_at[k] = { span } end
      end
      if n.sel then
        -- selected: a white frame, 2 px (seen at a glance, also on light notes: a dark line inside it)
        local fw, fh = max(2, cx1 - cx0 - 1), Lay.rh - 2
        rframe(cx0, y + 1, fw, fh, px(2), { 1, 1, 1 })
        rframe(cx0 + 1, y + 2, fw - 2, fh - 2, px(2), { 1, 1, 1 })
        if fw > 6 and fh > 6 then
          col({ 0, 0, 0 }, 0.35)
          gfx.roundrect(floor(cx0 + 2), floor(y + 3), floor(fw - 4) - 1, floor(fh - 4) - 1, px(1), 1)
        end
      end
      if cfg.show_note_names and Lay.rh >= px(11) and cx1 - cx0 > px(26) then
        text(PR.label(n.pitch), cx0 + px(3), y, cx1 - cx0 - px(5), Lay.rh, lum(color) > 0.55 and { 0.05, 0.05, 0.05 } or { 0.95, 0.95, 0.95 }, 4, 2)
      end
      if inrect(M.x, M.y, x0, y, x1 - x0, Lay.rh) and inrect(M.x, M.y, nx, ny, nw, nh) then
        hover_note = n
        -- the edges, as REAPER's MIDI editor (measured): min(9 px, a quarter of the note) at each
        -- end; the end's last half joins when this note is selected and a selected note starts right
        -- there (PR.join_at): the end and the start that meet move together
        local w_ = x1 - x0
        local edge = min(px(9), w_ / 4)
        if M.x >= x1 - edge then
          hover_edge = (M.x >= x1 - edge / 2 and PR.join_at(n)) and "j" or "r"
        elseif M.x <= x0 + edge then hover_edge = "l" else hover_edge = nil end
      elseif not hover_note and M.x > x1 - 1 and M.x <= x1 + px(7) and M.y >= y and M.y < y + Lay.rh
        and inrect(M.x, M.y, nx, ny, nw, nh) then
        -- just after a note's end: its end, to make it longer / shorter
        after_end = n
      end
    end
  end
  if mpe_on_top then
    for _, n in ipairs(order) do
      local y, x0, x1 = place(n)
      if y then Draw.mpe_curve(n, x0, x1, y) end
    end
  end
  -- (the zone after a note's end counts only where no note is under the mouse)
  if not hover_note and after_end then hover_note, hover_edge = after_end, "r" end
  return hover_note, hover_edge
end

-- a selected note's end where another selected note starts (any pitch): that time, else nil
PR.JOIN_EPS = 0.5 / 960
function PR.join_at(n)
  if not n.sel then return nil end
  for _, note in ipairs(PR.notes) do
    if note ~= n and note.sel and not note.hidden and (note.tk or PR.take) == (n.tk or PR.take) and abs(note.qs - n.qe) < PR.JOIN_EPS then
      return n.qe
    end
  end
end

-- the lane drawn on the piano roll (scaled to the notes area)
function Draw.overlay()
  local L = cfg.overlay ~= "" and PR.lane(cfg.overlay)
  if not L then return end
  local edit = cfg.overlay_edit and not cfg.steps
  -- a triangle sends it back down to its lane (it takes the click before the editing does)
  local tw_ = px(10)
  local tx, ty = Lay.nx + px(6), Lay.ny + px(4)
  local thv = inrect(M.x, M.y, tx - px(2), ty - px(2), tw_ + px(4), tw_ + px(4)) and not active
  if thv then
    status = "Back down (" .. L.name .. " leaves the roll)"
    if M.lpress then
      active = { id = "swallow" }
      cfg.overlay, cfg.overlay_edit = "", false
      save_cfg("overlay")
      save_cfg("overlay_edit")
      return
    end
  end
  local mn = L.mpe and PR.mpe_note() or nil
  -- Slide / Pressure on the roll: every note's curve, full height; the one nearest the mouse is the one
  -- edited (and kept for a drag it began), else the selected note's
  local big, near = L.mpe and L.key ~= "mpe_pb", nil
  if big then
    if active and active.id == "lane" and active.li == "ov" then
      mn = PR.ov_note or mn
    else
      near = PR.mpe_nearest(L, Lay.ny, Lay.nh)
      mn = near or mn
    end
    PR.ov_note = mn
  end
  -- MPE on the roll: the notes stay editable. A pitch point under the mouse is the point's (Draw.mpe_curve
  -- takes it first), a curve near it (Slide / Pressure) the curve's, a note under it the note's; only empty
  -- space is this lane's -- and a drag it began. In Draw mode the lane takes every press (no note goes)
  local area_edit = edit
  if L.mpe and edit and not active and PR.hover_prev and not near and not cfg.draw then area_edit = false end
  if L.mpe and mn and area_edit and M.lpress and not active and
      inrect(M.x, M.y, Lay.nx, Lay.ny, Lay.nw, Lay.nh) then PR.mpe_claim(mn) end
  -- (Pitch: on the notes' rows, Draw.mpe_curve -- drawn here too, it was a second curve in another scale)
  if L.key ~= "mpe_pb" then
    Draw.cc_area(L, "ov", Lay.nx, Lay.ny, Lay.nw, Lay.nh,
      { overlay = true, edit = area_edit, ch = L.mpe and mn and mn.ch or PR.lane_ch(), mn = mn })
  end
  col(thv and C.text or C.marker)
  gfx.triangle(tx, ty + px(1), tx + tw_, ty + px(1), tx + tw_ / 2, ty + tw_ - px(1))
  text(L.name .. (edit and "  (editing on the roll)" or ""), tx + tw_ + px(6), Lay.ny + px(2), px(360), px(14), C.marker, 4, 2)
end

-- Slide / Pressure on the roll (y0, h: the notes area): the note under the mouse's time whose curve passes
-- nearest it (within 8 px), a note without points by its default
function PR.mpe_nearest(L, y0, h)
  local function vy(v) return y0 + h - px(2) - (v - L.lo) / (L.hi - L.lo) * (h - px(4)) end
  local best, bd = nil, px(8)
  for _, n in ipairs(PR.view_notes()) do
    if not n.hidden and not n.copy and Lay.x(n.qs) <= M.x and Lay.x(n.qe) >= M.x then
      local yy = vy(PR.lane_default(L))
      if n.ch ~= cfg.chan then
        local evs = Draw.cc_points(L, n.ch, n, vy)
        if #evs > 0 then yy = Draw.cc_y_at(evs, M.x) or evs[1].y end
      end
      local d = abs(yy - M.y)
      if d <= bd then best, bd = n, d end
    end
  end
  return best
end

-- the pads' notes: [pitch][k] = the first note (in the take's order) starting in step k (is + k * g).
-- Once per frame: a scan of every note for every cell cost steps x rows x notes
function PR.step_cells(is, grid)
  local cells = {}
  for _, n in ipairs(PR.notes) do
    local by = cells[n.pitch]
    if not by then
      by = {}
      cells[n.pitch] = by
    end
    local kc = floor((n.qs - is) / grid)
    for k = kc - 1, kc + 1 do
      local q = is + k * grid
      if n.qs >= q - 1e-6 and n.qs < q + grid - 1e-6 then
        if not by[k] then by[k] = n end
        break
      end
    end
  end
  return cells
end

-- the step sequencer: rows of pads x steps of the grid (inside the item)
function Draw.steps()
  local nx, ny, nw, nh = Lay.nx, Lay.ny, Lay.nw, Lay.nh
  local grid = PR.grid_qn()
  local is, ie = PR.item_range()
  if M.rpress and inrect(M.x, M.y, nx, ny, nw, nh) and not active then
    active = { id = "stepselect", marq = true, x0 = M.x, y0 = M.y,
      base = M.shift and PR.sel_snapshot(PR.sel_takes()) or {} }
  end
  local first = floor(PR.row_off) + 1
  local last = min(#Lay.rows, first + ceil(nh / Lay.rh) + 1)
  -- from the first step in view (counted from the item start, so a long clip is drawn past its
  -- 512th step); the cap only guards a view zoomed far out
  local k0 = max(0, floor((Lay.qn(nx) - is) / grid))
  local q = is + k0 * grid
  local steps = 0
  local cells, cells_of, cells_n
  while q < ie - 1e-6 and steps < 512 and Lay.x(q) < nx + nw do
    local x0, x1 = Lay.x(q), Lay.x(q + grid)
    if x1 > nx then
      local beat_n = floor((q - is) / grid + 0.5)
      for i = first, last do
        local pitch = Lay.rows[i]
        local y = Lay.y_row(i)
        if cells_of ~= PR.notes or cells_n ~= #PR.notes then cells, cells_of, cells_n = PR.step_cells(is, grid), PR.notes, #PR.notes end
        local on = cells[pitch] and cells[pitch][k0 + steps]
        local cell = (math.floor(beat_n / 4) % 2 == 0) and shade(C.bg, 0.06) or shade(C.bg, 0.0)
        local color = on and Draw.note_color(on) or cell
        rrect(x0 + 1, y + 1, x1 - x0 - 2, Lay.rh - 2, px(2), color)
        if on then
          if on.sel then rframe(x0 + 1, y + 1, x1 - x0 - 2, Lay.rh - 2, px(1), { 1, 1, 1 }) end
          -- velocity as a bar inside the step
          local vh = (Lay.rh - px(6)) * on.vel / 127
          rect(x0 + px(3), y + Lay.rh - px(3) - vh, px(3), vh, C.text, 0.7)
        end
        if inrect(M.x, M.y, x0, y, x1 - x0, Lay.rh) and inrect(M.x, M.y, nx, ny, nw, nh) then
          status = PR.note_name(pitch) .. "  step " .. (beat_n + 1) .. (on and string.format("  vel %d - click: off, drag up/down: velocity", on.vel) or " - click: on")
          if M.lpress and not active then
            if on then
              active = { id = "stepvel", n = on, y0 = M.y, v0 = on.vel, moved = false }
            else
              PR.select_only({})
              PR.insert_note(pitch, q, q + grid, 100, cfg.mpe and nil or cfg.chan)
              PR.audition(pitch, 100)
              PR.commit("step on")
              active = { id = "steppaint", on = true }
            end
          end
        end
      end
    end
    steps = steps + 1
    q = is + (k0 + steps) * grid
  end
  if active and active.id == "stepselect" then
    local sx = clamp(M.x, nx, nx + nw - 1)
    local sy = clamp(M.y, ny, ny + nh - 1)
    local xa, xb = min(active.x0, sx), max(active.x0, sx)
    local ya, yb = min(active.y0, sy), max(active.y0, sy)
    if abs(sx - active.x0) > px(3) or abs(sy - active.y0) > px(3) then active.dragged = true end
    if active.dragged then
      rect(xa, ya, max(1, xb - xa), max(1, yb - ya), C.accent, 0.15)
      rframe(xa, ya, max(1, xb - xa), max(1, yb - ya), 0, C.accent)
      local qa = is + floor((Lay.qn(xa) - is) / grid) * grid
      local qb = is + (floor((Lay.qn(xb) - is) / grid) + 1) * grid
      qa, qb = max(is, qa), min(ie, qb)
      if yb - ya < px(2) then
        local row = Lay.y(Lay.pitch_at(active.y0))
        ya, yb = row or ya, (row or ya) + Lay.rh
      end
      local list, copies = {}, {}
      for _, n in ipairs(PR.notes) do
        local key = PR.sel_note_key(n.tk or PR.take, n.mute, n.s, n.e, n.ch, n.pitch, n.vel)
        copies[key] = (copies[key] or 0) + 1
        local row = not n.hidden and Lay.y(n.pitch)
        if active.base[key .. ":" .. copies[key]] or (row and n.qs >= qa - 1e-6 and n.qs < qb - 1e-6
          and row < yb and row + Lay.rh > ya) then list[#list + 1] = n end
      end
      PR.select_only(list)
      status = "Select steps" .. (M.shift and " (add)" or "")
    elseif not M.rb then
      menu_req = { kind = "notes" }
    end
  end
  if active and active.id == "stepvel" then
    local n = active.n
    if M.lb and abs(M.y - active.y0) > px(3) then
      active.moved = true
      local v = clamp(floor(active.v0 - (M.y - active.y0) * 0.8 + 0.5), 1, 127)
      r.MIDI_SetNote((n.tk or PR.take), n.i, nil, nil, nil, nil, nil, nil, v, true)
      n.vel = v
      status = "Velocity " .. v
    end
    if M.lrel then
      if not active.moved then
        PR.delete_notes({ n })
        PR.commit("step off")
      else PR.commit("step velocity") end
    end
  end
end

function Draw.transforms()
  if not cfg.transforms then return end
  local w, y = Lay.transform_w, Lay.tb_h
  if w < px(100) then return end
  rect(0, y, w, Lay.bb_y - y, C.panel)
  rect(w - 1, y, 1, Lay.bb_y - y, C.border)
  local x, cw, yy, bh = px(8), w - px(16), y + px(8), px(20)
  gfx.setfont(2)
  text("MIDI Transform", x, yy, cw, bh, C.text, 4, 3)
  yy = yy + bh + px(4)
  -- (seg: { first, last } of a joined, vertical group of tools)
  local function tool(id, label, tip, fn, seg)
    local clicked, hover = button(id, x, yy, cw, bh, label, false, not PR.take, nil, seg and { seg[1], seg[2], true })
    if clicked then fn() end
    if hover then status = tip end
    yy = yy + bh + (seg and not seg[2] and 1 or px(4))
  end
  local tools = {
    { "trquant", "Quantize", "Quantize selected notes (or all visible notes)", function() PR.quantize() end },
    { "trhuman", "Humanize...", "Humanize note timing and velocity", function() PR.hdlg_open() end },
    { "trsplit", "Split / Chop on grid", "Chop selected notes on the grid, or split at a time selection", function() PR.split() end },
    { "trjoin", "Join", "Join selected notes of the same pitch and channel", function() PR.join() end },
    { "trlegato", "Legato", "Extend selected notes to the next note", function() PR.legato() end },
    { "trreverse", "Reverse", "Reverse selected notes in time", function() PR.reverse() end },
  }
  for k, t in ipairs(tools) do tool(t[1], t[2], t[3], t[4], { k == 1, k == #tools }) end
  -- a section's heading, as the Audio Editor's Inspector draws them: a triangle (drawn: the font has no
  -- ▸ / ▾) and the name; click: open / close
  local function section(id, name, key)
    yy = yy + px(5)
    local open = cfg[key]
    local hover = inrect(M.x, M.y, x, yy, cw, bh) and (not active or active.id == id)
    if hover then rrect(x, yy, cw, bh, px(3), C.button) end
    col(hover and C.text or C.faint)
    local tx, ty = x + px(6), yy + floor(bh / 2)
    if open then
      gfx.triangle(tx, ty - px(2), tx + px(8), ty - px(2), tx + px(4), ty + px(3))
    else gfx.triangle(tx + px(1), ty - px(4), tx + px(1), ty + px(4), tx + px(6), ty) end
    text(name, x + px(18), yy, cw - px(20), bh, open and C.text or C.faint, 4, 3)
    if hover and M.lpress and not active then active = { id = id } end
    if hover and M.lrel and active and active.id == id then
      cfg[key] = not open
      save_cfg(key)
    end
    yy = yy + bh + px(4)
    return cfg[key]
  end
  local function value(id, label, key, lo, hi, reset, step, on_set)
    text(label, x, yy, cw - px(55), bh, C.text, 4, 2)
    field(id, x + cw - px(52), yy, px(52), bh, label, cfg[key], function(v) return tostring(floor(v + 0.5)) end,
      step or 0.3, lo, hi, reset, function(v)
        cfg[key] = floor(v + 0.5)
        save_cfg(key)
        if on_set then on_set() end
      end)
    yy = yy + bh + px(4)
  end
  if section("trarphead", "Arpeggiate", "arp_open") then
    tool("trarpstyle", cfg.arp_style == "down" and "Down" or (cfg.arp_style == "updown" and "Up / Down" or "Up"),
      "Arpeggio direction", function()
        popup({
          cfg_choice("Up", "arp_style", "up"),
          cfg_choice("Down", "arp_style", "down"),
          cfg_choice("Up / Down", "arp_style", "updown"),
        })
      end)
    value("trarpsteps", "Steps", "arp_steps", 1, 16, 1)
    value("trarpdist", "Distance (st)", "arp_distance", -24, 24, 0)
    tool("trarprate", "Rate: 1/" .. floor(4 / cfg.arp_rate + 0.5), "Arpeggio note spacing", function()
      local rates = {}
      for _, v in ipairs({ 1, 0.5, 0.25, 0.125, 0.0625 }) do
        rates[#rates + 1] = { "1/" .. floor(4 / v + 0.5), function()
          cfg.arp_rate = v
          save_cfg("arp_rate")
        end,
          checked = cfg.arp_rate == v }
      end
      popup(rates)
    end)
    value("trarpgate", "Gate %", "arp_gate", 10, 100, 100)
    tool("trarpapply", "Apply Arpeggiate", "Turn selected notes into an arpeggio", function() PR.arpeggiate() end)
  end
  if section("trwarphead", "Time Warp", "warp_open") then
    local names = { ease_in = "Slow start", ease_out = "Fast start", scurve = "S-curve" }
    tool("trcurve", names[cfg.warp_curve] or "Slow start",
      "Choose a curve: Slow start packs early notes; Fast start packs late notes; S-curve packs notes near both ends", function()
      popup({
        { "Slow start", function()
          cfg.warp_curve = "ease_in"
          save_cfg("warp_curve")
          PR.warp_changed()
        end, checked = cfg.warp_curve == "ease_in" },
        { "Fast start", function()
          cfg.warp_curve = "ease_out"
          save_cfg("warp_curve")
          PR.warp_changed()
        end, checked = cfg.warp_curve == "ease_out" },
        { "S-curve", function()
          cfg.warp_curve = "scurve"
          save_cfg("warp_curve")
          PR.warp_changed()
        end, checked = cfg.warp_curve == "scurve" },
      })
    end)
    value("tramount", "Amount %", "warp_amount", 0, 100, 100, 0.4, PR.warp_changed)
    local clicked = button("trends", x, yy, cw, bh, cfg.warp_ends and "Warp note ends: On" or "Warp note ends: Off", cfg.warp_ends)
    if clicked then
      cfg.warp_ends = not cfg.warp_ends
      save_cfg("warp_ends")
      PR.warp_changed()
    end
    yy = yy + bh + px(4)
    tool("trapply", "Apply Time Warp", "Warp the selected notes again (the curve, Amount and ends already apply as you change them, one undo step each)", function() PR.warp_notes() end)
  end
end

-- chord panel: key, scale, chord type, inversion, octave, length; 7 degrees
function Draw.panel()
  if not cfg.panel then return end
  local x0 = Lay.nx + Lay.nw
  local w = Lay.panel_w
  local y = Lay.tb_h
  local h = Lay.bb_y - y
  rect(x0, y, w, h, C.panel)
  rect(x0, y, 1, h, C.border)
  local pad = px(8)
  local x = x0 + pad
  local cw = w - 2 * pad
  local yy = y + pad
  local bh = px(20)
  text("Chord Panel", x, yy, cw, px(16), C.text, 4, 3)
  yy = yy + px(20)
  -- (pairs that belong together joined: key and scale, type and length, inversion -/+, octave -/+)
  local half = floor((cw - 1) / 2)
  local x2 = x + half + 1
  if button("pkey", x, yy, half, bh, "Key: " .. PR.NOTE_NAMES[cfg.root + 1], false, false, nil, { true, false }) then
    menu_req = { kind = "root", at = { x = x, y = yy, w = half, h = bh } }
  end
  if button("psc", x2, yy, cw - half - 1, bh, cfg.scale_name, false, false, nil, { false, true }) then
    menu_req = { kind = "scalename", at = { x = x2, y = yy, w = cw - half - 1, h = bh } }
  end
  yy = yy + bh + px(4)
  if button("pty", x, yy, half, bh, PR.CHORD_TYPES[cfg.chord_type], false, false, nil, { true, false }) then
    menu_req = { kind = "chordtype", at = { x = x, y = yy, w = half, h = bh } }
  end
  if button("plen", x2, yy, cw - half - 1, bh, "Length: " .. (cfg.chord_len >= 1 and (cfg.chord_len .. " beat" .. (cfg.chord_len > 1 and "s" or "")) or ("1/" .. floor(4 / cfg.chord_len + 0.5))), false, false, nil, { false, true }) then
    menu_req = { kind = "chordlen", at = { x = x2, y = yy, w = cw - half - 1, h = bh } }
  end
  yy = yy + bh + px(4)
  local quarter = floor((cw - px(6) - 2) / 4)
  local xo = x + 2 * quarter + 1 + px(6)
  -- (no more inversions than the chord has: a type with fewer notes takes the inversion down with it)
  local inv_max = PR.chord_inv_max()
  if cfg.chord_inv > inv_max then
    cfg.chord_inv = inv_max
    save_cfg("chord_inv")
  end
  if button("pinv-", x, yy, quarter, bh, "Inv -", false, cfg.chord_inv <= 0, nil, { true, false }) then PR.chord_inv_step(-1) end
  if button("pinv+", x + quarter + 1, yy, quarter, bh, "Inv +", false, cfg.chord_inv >= inv_max, nil, { false, true }) then PR.chord_inv_step(1) end
  if button("poct-", xo, yy, quarter, bh, "Oct -", false, false, nil, { true, false }) then
    cfg.chord_oct = max(0, cfg.chord_oct - 1)
    save_cfg("chord_oct")
  end
  if button("poct+", xo + quarter + 1, yy, x + cw - xo - quarter - 1, bh, "Oct +", false, false, nil, { false, true }) then
    cfg.chord_oct = min(8, cfg.chord_oct + 1)
    save_cfg("chord_oct")
  end
  yy = yy + bh + px(2)
  text(string.format("Inversion %d   Octave %d", cfg.chord_inv, cfg.chord_oct), x, yy, cw, px(14), C.faint, 4, 2)
  yy = yy + px(16)
  if button("padv", x, yy, cw, bh, "Insert + advance cursor", cfg.chord_advance) then
    cfg.chord_advance = not cfg.chord_advance
    save_cfg("chord_advance")
  end
  yy = yy + bh + px(8)
  local sc = PR.scale()
  -- (the scale's chords: one joined list)
  for deg = 1, #sc do
    local pitches, name = PR.degree_chord(deg)
    local lbl = PR.degree_label(deg) .. "   " .. name
    local last = deg == #sc or yy + px(27) > gfx.h - px(30)
    local clicked, hover = button("pdeg" .. deg, x, yy, cw, px(26), lbl, false, false, nil, { deg == 1, last, true })
    if hover then status = "Insert " .. name .. " at the edit cursor (right-click: just listen)" end
    if hover and M.rpress then
      for _, pitch in ipairs(pitches) do PR.audition(pitch, 90) end
    end
    if clicked and PR.take then
      for _, pitch in ipairs(pitches) do PR.audition(pitch, 90) end
      local at = PR.snap(r.TimeMap2_timeToQN(0, r.GetCursorPosition()), true)
      local e = PR.insert_chord(pitches, at, cfg.chord_len, 100)
      if cfg.chord_advance then r.SetEditCurPos(r.TimeMap2_QNToTime(0, e), false, false) end
    end
    yy = yy + px(26) + 1
    if last then break end
  end
end

-- the playhead's color: the theme's, the clip's, or your own
function Draw.playhead_color()
  if cfg.ph_color == "clip" then return Draw.clip_color() end
  if cfg.ph_color == "custom" then
    local v = floor(tonumber(cfg.ph_custom) or 0)
    return { ((v >> 16) & 255) / 255, ((v >> 8) & 255) / 255, (v & 255) / 255 }
  end
  return C.on
end
-- where a cursor line crosses a note it is drawn in the note's inverted color (so it shows on any note)
function Draw.cursor_over_notes(x, w)
  if not cfg.cursor_invert or cfg.steps then return end
  local q = Lay.qn(x + w / 2)
  for _, n in ipairs(PR.view_notes()) do
    if not n.hidden and n.qs <= q and n.qe > q then
      local y = Lay.row_of[n.pitch] and Lay.y(n.pitch)
      if y and y + Lay.rh > Lay.ny and y < Lay.ny + Lay.nh then
        local c = Draw.note_color(n)
        local y0, y1 = max(y + 1, Lay.ny), min(y + Lay.rh - 1, Lay.ny + Lay.nh)
        if y1 > y0 then rect(floor(x), floor(y0), w, floor(y1 - y0), { 1 - c[1], 1 - c[2], 1 - c[3] }) end
      end
    end
  end
end

-- edit cursor + play cursor
function Draw.cursors()
  local nx, nw = Lay.nx, Lay.nw
  -- (down to the end of the CC lanes: not over the footer)
  local top = Lay.tb_h + Lay.chord_h
  local bot = min(Lay.bb_y, Lay.lanes_total > 0 and Lay.ly + Lay.lanes_total or Lay.ny + Lay.nh)
  local ec = Lay.x(r.TimeMap2_timeToQN(0, r.GetCursorPosition()))
  local hidden = cfg.hide_cursor_on_notes and PR.hide_edit_cursor
  -- (where lines are drawn this time: the loop puts the kept frame back under them before the next)
  PR.cursor_xs = { ec }
  if not hidden and ec >= nx and ec <= nx + nw then
    rect(ec, top, 1, bot - top, C.text, 0.6)
    Draw.cursor_over_notes(ec, 1)
  end
  -- the keys held on your MIDI keyboard: a short white streak in their rows, after the edit cursor (playing:
  -- after the playhead)
  if next(PR.midi_in) then
    local sx = r.GetPlayState() & 1 == 1 and Lay.x(r.TimeMap2_timeToQN(0, U.play_pos())) or ec
    if sx >= nx - px(4) and sx <= nx + nw then
      for p in pairs(PR.midi_in) do
        local y = Lay.row_of[p] and Lay.y(p)
        if y and y + Lay.rh > Lay.ny and y < Lay.ny + Lay.nh then
          rect(floor(sx) + 1, floor(y) + 1, max(3, px(3)), Lay.rh - 2, { 1, 1, 1 }, 0.95)
        end
      end
    end
  end
  if r.GetPlayState() & 1 == 1 then
    -- follow: from the start of playback, until you scroll / zoom yourself (then the view stays yours
    -- until playback starts again)
    if not PR.was_playing then
      PR.follow_ref, PR.follow_off = { PR.qn0, PR.zoom }, false
    elseif PR.follow_ref and (abs(PR.qn0 - PR.follow_ref[1]) > 1e-9 or abs(PR.zoom - PR.follow_ref[2]) > 1e-9) then
      PR.follow_off = true
    end
    PR.left_off, PR.was_playing = r.GetPlayPosition(), true
    -- (drawn where the project plays now, not at the start of its audio block: MXS UI.lua, U.play_pos)
    local pq = r.TimeMap2_timeToQN(0, U.play_pos())
    local pxp = Lay.x(pq)
    PR.cursor_xs[2] = pxp
    if pxp >= nx and pxp <= nx + nw then
      rect(pxp, top, max(1, px(1)), bot - top, Draw.playhead_color())
      Draw.cursor_over_notes(pxp, max(1, px(1)))
    end
    -- follow: page along with playback
    --
    local hold = false
    if r.GetSetRepeat(-1) == 1 then
      local l0, l1 = r.GetSet_LoopTimeRange(false, true, 0, 0, false)
      if l0 and l1 and l1 > l0 then
        local le = Lay.x(r.TimeMap2_timeToQN(0, l1))
        if le <= nx + nw + 1 and pxp <= le + 1 then hold = true end
      end
    end
    -- (the view turns the page only when the playhead reaches its right edge - or is behind it -
    -- and the playhead then starts at the left)
    -- (only while the playhead is in the clip -- past it the page would be empty -- and while REAPER's
    -- own follow is on too: View: Toggle auto-view-scroll during playback)
    local is, ie = PR.item_range()
    local in_clip = is and pq >= is and pq < ie
    if cfg.follow and r.GetToggleCommandState(40036) == 1 and in_clip and not PR.follow_off and not active
      and ((pxp >= nx + nw and not hold) or pxp < nx) then PR.qn0 = pq - 1 / PR.zoom end
    PR.follow_ref = { PR.qn0, PR.zoom }
  else
    if PR.was_playing then
      -- just stopped: where the edit cursor is now (ctrl+space continues only if it hasn't moved since)
      PR.was_playing, PR.stop_cursor = false, r.GetCursorPosition()
    end
    -- the playhead stays where it stopped (dimmer) until a click moves the insert marker
    local sp = PR.stop_pos()
    if sp and not hidden then
      local sx = Lay.x(r.TimeMap2_timeToQN(0, sp))
      if sx >= nx and sx <= nx + nw and abs(sx - ec) >= 1 then rect(sx, top, max(1, px(1)), bot - top, Draw.playhead_color(), 0.45) end
    end
  end
end
---------------------------------------------------------------------------
-- Mouse in the notes area: select, move (ctrl: copy), resize, marquee, draw, velocity (alt+drag),
-- double-click: add / delete; draw mode (B): click adds, click on a note deletes, drag paints
---------------------------------------------------------------------------

-- strum: the grabbed note moves by the drag, the note of the stack farthest from it in pitch stays, and
-- the notes between follow in proportion to their pitch (REAPER's arpeggiate / chordize stretch). On the
-- note's body the notes move (lengths kept); on its start / end edge only the starts / ends are strummed.
-- The stack: the selected notes (when the grabbed one is one of them), else the chord it is part of.
function Draw.strum_begin(n, edge)
  local group, sel = {}, PR.sel_notes()
  if n.sel and #sel >= 2 then
    group = sel
  else
    local tk = n.tk or PR.take
    for _, note in ipairs(PR.notes) do
      if not note.hidden and (note.tk or PR.take) == tk and abs(note.qs - n.qs) <= 0.25 + 1e-9 and note.qs < n.qe and note.qe > n.qs then group[#group + 1] = note end
    end
    PR.select_only(group)
  end
  local pivot, far = n.pitch, -1
  for _, o in ipairs(group) do
    local dp = abs(o.pitch - n.pitch)
    if dp > far or (dp == far and o.pitch < pivot) then far, pivot = dp, o.pitch end
  end
  local orig = {}
  for _, o in ipairs(group) do orig[o] = { qs = o.qs, qe = o.qe } end
  active = { id = "strum", n = n, edge = edge, group = group, orig = orig, pivot = pivot, x0 = M.x }
end
function Draw.strum_drag()
  local gesture = active
  local dq = Lay.qn(M.x) - Lay.qn(gesture.x0)
  local span = gesture.n.pitch - gesture.pivot
  local mn = 1 / 128
  for _, note in ipairs(gesture.group) do
    local og = gesture.orig[note]
    local off = dq * (span ~= 0 and (note.pitch - gesture.pivot) / span or 1)
    if gesture.edge == "l" then
      note.qs, note.qe = min(og.qs + off, og.qe - mn), og.qe
    elseif gesture.edge == "r" then
      note.qs, note.qe = og.qs, max(og.qe + off, og.qs + mn)
    else note.qs, note.qe = og.qs + off, og.qe + off end
  end
  Cur.set(gesture.edge == "l" and "size_l" or (gesture.edge == "r" and "size_r" or "move"))
  status = string.format("Strum %s: %+.3f beats (%d notes)", gesture.edge == "l" and "starts" or (gesture.edge == "r" and "ends" or "notes"), dq, #gesture.group)
  if M.lrel or not M.lb then
    if abs(dq) > 1e-9 then
      if PR.write_safe(PR.overlap_plan(gesture), gesture.orig) then
        PR.commit("strum")
      else PR.load(true) end
    end
    active = nil
  end
end

function Draw.split_preview(cut)
  local x = floor(Lay.x(cut) + 0.5)
  if x < Lay.nx or x >= Lay.nx + Lay.nw then return end
  local y, bottom = floor(Lay.ny), floor(Lay.ny + Lay.nh)
  local dot, gap = max(2, floor(px(2))), max(2, floor(px(3)))
  while y < bottom do
    rect(x, y, max(1, floor(px(1))), min(dot, bottom - y), C.accent)
    y = y + dot + gap
  end
end

function Draw.notes_input(hover_note, hover_edge)
  local nx, ny, nw, nh = Lay.nx, Lay.ny, Lay.nw, Lay.nh
  local inside = inrect(M.x, M.y, nx, ny, nw, nh)
  local q = Lay.qn(M.x)
  local pitch = Lay.pitch_at(M.y)
  local grid = PR.grid_qn()
  -- the CC lane on the roll, when it is being edited there (Draw.overlay takes the mouse)
  local ovL = cfg.overlay_edit and cfg.overlay ~= "" and PR.lane(cfg.overlay)
  -- (MPE lanes on the roll leave the notes editable -- not in Draw mode: a press there draws, it deletes no note)
  if ovL and not ovL.vel and (not ovL.mpe or cfg.draw) then return end
  if inside and not active then
    if hover_note then
      -- (just the note: no instructions)
      status = string.format("%s  vel %d  ch %d", PR.note_name(hover_note.pitch), hover_note.vel, hover_note.ch + 1)
      if hover_edge then
        Cur.set(hover_edge == "l" and "size_l" or (hover_edge == "j" and "join" or "size_r"))
      elseif cfg.draw then Cur.set("pen") end
    else
      if cfg.draw then Cur.set("pen") end
    end
  end
  -- multi-track: a click on another selected item's note makes that item the edited one
  if inside and M.lpress and not active and not hover_note and PR.others and #PR.others > 0 then
    for _, other in ipairs(PR.others) do
      for _, n in ipairs(other.notes) do
        local yy = Lay.y(n.pitch)
        if yy and M.y >= yy and M.y < yy + Lay.rh and q >= n.qs and q < n.qe and not PR.locked[PR.take_guid(other.take)] then
          PR.edit_take(other.take, "pick")
          active = { id = "swallow" }
          return
        end
      end
    end
  end
  -- ctrl+shift+click: hear every note at that point; keep holding and move = scrub through the chords
  if inside and M.lpress and not active and M.ctrl and M.shift and not M.alt then
    active = { id = "chordscrub", keys = {} }
  elseif inside and active and M.lb and M.ctrl and M.shift and not M.alt and not active.moved and not active.dragged
    and (active.id == "marq" or (active.id == "nedit" and active.kind ~= "vel")) and abs(M.x - (active.x0 or M.x)) < px(4) then
    -- (ctrl + shift came a moment after the click: it is the scrub after all)
    active = { id = "chordscrub", keys = {} }
  end
  if active and active.id == "chordscrub" then
    if M.lb then
      -- REAPER's scrub: the play cursor follows the mouse
      if abs(M.x - (active.lx or -1)) >= 1 then
        active.lx = M.x
        r.SetEditCurPos(r.TimeMap2_QNToTime(0, q), false, false)
      end
      local now = r.time_precise()
      local was = cfg.audition
      cfg.audition = true
      -- the notes under the mouse; when they change, the whole new set plays (held until let go)
      local keys, here, k = {}, {}, 0
      for _, n in ipairs(PR.notes) do
        if not n.hidden and not n.mute and n.qs <= q + 1e-9 and n.qe > q + 1e-9 and k < 12 then
          local key = n.ch * 128 + n.pitch
          keys[key] = true
          k = k + 1
          here[#here + 1] = n
        end
      end
      local changed = false
      for key in pairs(keys) do
        if not active.keys[key] then changed = true end
      end
      for key in pairs(active.keys) do
        if not keys[key] then changed = true end
      end
      if changed and PR.live then
        -- live: notes that left the cursor stop, new ones start, the others keep sounding
        for key in pairs(active.keys) do
          if not keys[key] and PR.preview[key] then
            PR.pv_send(PR.preview[key].tr, 0x80 + floor(key / 128), key % 128, 0)
            PR.preview[key] = nil
          end
        end
        for _, n in ipairs(here) do
          if not active.keys[n.ch * 128 + n.pitch] then PR.audition(n.pitch, n.vel, n.ch, true) end
        end
      elseif changed then
        if #here == 0 then PR.pv_release() end
        for _, n in ipairs(here) do PR.audition(n.pitch, n.vel, n.ch) end
      end
      cfg.audition = was
      active.keys = keys
      status = k > 0 and ("Playing the " .. k .. " notes here - move to scrub") or "No notes here"
    end
    return
  end
  -- chopping (ctrl+E, ctrl still held): press on a note and drag up / down = more / fewer parts
  if PR.chop then
    if inside and M.lpress and not active and hover_note then
      active = { id = "chopdrag", y0 = M.y, n0 = PR.chop.n or PR.chop.parts or 1 }
    end
    if active and active.id == "chopdrag" then
      Cur.set("vresize")
      local steps = floor((active.y0 - M.y) / px(12))
      local n = M.shift and max(1, floor(active.n0 * 2 ^ steps)) or max(1, active.n0 + steps)
      if n ~= PR.chop.n then
        PR.chop.n = n - 1
        PR.chop_step(1)
      end
      status = "Chop: " .. PR.chop.n .. " parts (drag up / down, one part at a time)"
      if M.lrel or not M.lb then active = nil end
      return
    end
  end
  -- Hold E to place a split. A horizontal drag adjusts one note's cut;
  -- drawing vertically cuts every crossed note at the same position.
  if inside and M.split_held and not active then
    Cur.set("pen")
    status = "Split notes: click or draw across notes (grid; Alt: free)"
    Draw.split_preview(M.alt and q or PR.snap(q, true))
    if M.lpress then active = { id = "split", note = hover_note, x0 = M.x, y0 = M.y } end
  end
  if active and active.id == "split" then
    local cut = M.alt and q or PR.snap(q, true)
    local y0, y1 = min(active.y0, M.y), max(active.y0, M.y)
    if y1 - y0 < px(3) then
      local row = Lay.y(active.note and active.note.pitch or pitch)
      y0, y1 = row or M.y, (row or M.y) + Lay.rh
    end
    Draw.split_preview(cut)
    Cur.set("pen")
    status = string.format("Split at %.3f beats%s", cut, M.alt and " (free)" or " (grid)")
    if M.lrel or not M.lb then
      local targets = {}
      if active.note and abs(M.y - active.y0) < px(3) then
        targets[1] = active.note
      else
        for _, n in ipairs(PR.notes) do
          local row = not n.hidden and Lay.y(n.pitch)
          if row and row < y1 and row + Lay.rh > y0 then targets[#targets + 1] = n end
        end
      end
      PR.split_at(cut, targets)
      active = nil
    end
    return
  end
  -- ctrl+alt+drag on a note: strum (REAPER's "stretch notes (arpeggiate)")
  if inside and M.lpress and not active and M.ctrl and M.alt and hover_note then Draw.strum_begin(hover_note, hover_edge == "j" and "r" or hover_edge) end
  if active and active.id == "strum" then
    Draw.strum_drag()
    return
  end
  if inside and M.lpress and not active then
    local n = hover_note
    -- a new note under the mouse, selected and heard
    local function add_note()
      local qs = M.alt and q or PR.snap_floor(q)
      PR.select_only({})
      local kp = PR.key_pitch(pitch)
      PR.insert_note(kp, qs, qs + PR.new_len(grid), PR.last_vel or 100)
      PR.audition(kp, PR.last_vel or 100)
      PR.commit("add note")
      return qs, kp
    end
    if cfg.draw then
      if n then
        PR.delete_notes({ n })
        PR.commit("delete note")
        active = { id = "swallow" }
      else
        local qs, kp = add_note()
        active = { id = "ndraw", last = qs, pitch = kp }
      end
    elseif M.dbl then
      active = { id = "swallow" }
      if n then
        PR.delete_notes({ n })
        PR.commit("delete note")
      else
        local qs, kp = add_note()
        PR.load(true)
        -- keep holding and drag: the new note's end follows the mouse
        local next_note
        for _, note in ipairs(PR.notes) do
          if note.pitch == kp and abs(note.qs - qs) < 1e-4 then next_note = note end
        end
        if next_note then
          active = { id = "nedit", kind = "grow", group = { next_note }, orig = { [next_note] = { qs = next_note.qs, qe = next_note.qe, pitch = next_note.pitch, vel = next_note.vel } },
            q0 = q, p0 = pitch, x0 = M.x, y0 = M.y, anchor = next_note, moved = false }
        end
      end
    elseif n and M.alt and not M.shift and cfg.alt_note ~= "velocity" then
      -- alt+click: delete the note; keep holding and sweep over notes to delete them too
      PR.delete_notes({ n })
      PR.load(true)
      active = { id = "erase", changed = true }
    elseif n then
      if cfg.hide_cursor_on_notes then PR.hide_edit_cursor = true end
      local was_sel = n.sel
      local ctrl_add = cfg.ctrl_add_sel and M.ctrl and not M.alt and not M.shift
      -- shift: added on the press (a drag moves it with the others), removed on the release (if not dragged)
      if M.shift and not M.alt then
        if not n.sel then PR.set_sel(n, true) end
      elseif ctrl_add then
        if not n.sel then PR.set_sel(n, true) end
      elseif not n.sel then PR.select_only({ n }) end
      PR.play_sel({ n })
      local group = n.sel and PR.sel_notes() or { n }
      local orig = {}
      for _, o in ipairs(group) do orig[o] = { qs = o.qs, qe = o.qe, pitch = o.pitch, vel = o.vel } end
      -- velocity: alt (alt+shift: fine) when alt is bound to velocity, else alt+shift; also ctrl+shift
      local velk = (M.ctrl and M.shift) or (M.alt and (cfg.alt_note == "velocity" or M.shift))
      -- a note's edge is always its length, the body with alt: velocity
      local kind = (hover_edge == "r" and "right") or (hover_edge == "l" and "left") or (hover_edge == "j" and "join")
        or (velk and "vel" or "move")
      -- alt (velocity) on the body: decided by the drag : up / down = velocity (shift: fine), sideways = move
      -- (off the grid); ctrl+shift stays velocity
      if kind == "vel" and M.alt then kind = "altpend" end
      -- shift + the edge of a note in a selection of several: the selection stretches / compresses in
      -- proportion, around its other end (Note Stretch: snapped to the grid, alt: free; past the
      -- other end the order mirrors)
      -- (shift+alt: the same, off the grid)
      if M.shift and not M.ctrl and hover_edge and n.sel and #group >= 2 then
        kind = hover_edge == "l" and "stretch_l" or "stretch_r"
      end
      -- the selected notes' time is selected right on the press
      local ta, tb = math.huge, -math.huge
      for _, o in ipairs(PR.sel_notes()) do ta, tb = min(ta, o.qs), max(tb, o.qe) end
      -- a stretch scales the selection (Note Stretch markers sit at "the beginning and end of the
      -- selection"): the selected time, when it holds all the selected notes (a marquee's range), else the notes
      local stretch_span
      if kind == "stretch_r" or kind == "stretch_l" then
        if Lay.ts and Lay.te and Lay.ts <= ta + 1e-6 and Lay.te >= tb - 1e-6 then
          stretch_span = { Lay.ts, Lay.te }
        else stretch_span = { ta, tb } end
        ta, tb = stretch_span[1], stretch_span[2]
      end
      if tb > ta then PR.set_time(ta, tb) end
      active = { id = "nedit", kind = kind, group = group, orig = orig, q0 = q, p0 = pitch, x0 = M.x, y0 = M.y,
        anchor = n, ctrl_toggle = ctrl_add and was_sel, moved = false, ts0 = { PR.time_now() },
        fine_ok = M.alt and cfg.alt_note == "velocity", vfine = M.shift and M.alt and cfg.alt_note == "velocity", vy0 = M.y, vdv0 = 0,
        shift_off = M.shift and not M.alt and not M.ctrl and was_sel, add_mod = M.shift or ctrl_add, span = stretch_span,
        switch_to = n.tk }      -- (multi-edit: a note of another item - that item becomes the edited one on the release)
      PR.cuts_apply(active)
    else
      PR.hide_edit_cursor = nil
      if not M.shift then PR.select_only({}) end
      -- Move on press so the old cursor is never shown during a held click.
      if not M.shift then
        local cq = M.alt and q or PR.snap(q)
        r.SetEditCurPos(r.TimeMap2_QNToTime(0, cq), false, false)
      end
      -- (shift: the notes selected now stay selected - kept by what they are, not as objects: selecting
      -- reloads the notes, and the old objects would be lost)
      local bkeys = {}
      if M.shift then
        for _, n in ipairs(PR.sel_notes()) do bkeys[n.ch .. ":" .. n.pitch .. ":" .. n.s] = true end
      end
      -- (shift: the selected time stays too - the marquee's time is added to it)
      active = { id = "marq", x0 = M.x, y0 = M.y, bkeys = bkeys, base = {}, shift = M.shift,
        ts_base = M.shift and Lay.ts and Lay.te and Lay.te > Lay.ts and { Lay.ts, Lay.te } or nil }
    end
  end
  if not active then return end
  -- painting notes in draw mode
  if active.id == "ndraw" and M.lb then
    Cur.set("pen")
    local qs = M.alt and q or PR.snap_floor(q)
    if qs ~= active.last and qs >= active.last then
      PR.insert_note(active.pitch, qs, qs + PR.new_len(grid), PR.last_vel or 100)
      active.last = qs
      active.changed = true
    end
  end
  if active.id == "ndraw" and M.lrel and active.changed then PR.commit("draw notes") end
  -- moving / resizing / velocity
  if active.id == "nedit" then
    local nosnap = M.alt and active.kind ~= "vel"
    if M.lb and (abs(M.x - active.x0) > px(3) or abs(M.y - active.y0) > px(3)) then
      active.moved = true
      if active.kind == "altpend" then
        active.kind = abs(M.y - active.y0) > abs(M.x - active.x0) and "vel" or "move"
        nosnap = M.alt and active.kind ~= "vel"
      end
    end
    if M.lb and active.moved then
      Cur.set(active.kind == "move" and "move" or (active.kind == "vel" and "vel") or (active.kind == "join" and "join")
        or ((active.kind == "left" or active.kind == "stretch_l") and "size_l" or "size_r"))
      local anchor_note = active.orig[active.anchor]
      if active.kind == "vel" then
        -- (alt bound to velocity: shift = fine, about 1 per 8 px, counted from where shift was pressed; with
        -- alt = delete, alt+shift is the velocity drag itself)
        local fine = M.shift and active.fine_ok
        if fine ~= active.vfine then
          active.vfine, active.vy0, active.vdv0 = fine, M.y, active.vdv or 0
        end
        local delta
        active.vdv = (active.vdv0 or 0) + ((active.vy0 or active.y0) - M.y) * (fine and 0.12 or 0.6)
        delta = floor(active.vdv + 0.5)
        for n, orig_note in pairs(active.orig) do
          local v = clamp(orig_note.vel + delta, 1, 127)
          if v ~= n.vel then
            n.vel = v
            active.dirty = true
          end
        end
        status = "Velocity " .. active.anchor.vel
      else
        local dq = q - active.q0
        if active.kind == "move" then
          -- snap the anchor note's start to the grid
          local ns = nosnap and (anchor_note.qs + dq) or PR.snap(anchor_note.qs + dq)
          dq = ns - anchor_note.qs
          local dp = cfg.fold and 0 or (pitch - active.p0)
          if cfg.fold or cfg.steps then
            -- in a folded view move along the visible rows
            local i0, i1 = Lay.row_of[active.p0], Lay.row_of[pitch]
            dp = (i0 and i1) and (Lay.rows[i1] - Lay.rows[i0]) or 0
          end
          -- key snap: the dragged note lands on the scale (the others move with it)
          if cfg.key_snap and dp ~= 0 then dp = PR.key_pitch(anchor_note.pitch + dp) - anchor_note.pitch end
          -- ctrl held (at any time while dragging): the originals stay, shown as outlines - copies are
          -- made when the mouse is released with ctrl still down
          if M.ctrl then Cur.set("copy") end
          -- written only when the snapped position changes (moving inside a grid cell costs nothing)
          local key = string.format("%.6f|%d", dq, dp)
          if key ~= active.wkey then
            active.wkey = key
            for n, o in pairs(active.orig) do n.qs, n.qe, n.pitch = o.qs + dq, o.qe + dq, clamp(o.pitch + dp, 0, 127) end
            active.dirty = true
          end
          if dp ~= active.last_dp then
            active.last_dp = dp
            PR.audition(active.anchor.pitch, active.anchor.vel, active.anchor.ch)
          end
          status = string.format("Move %+.2f beats %+d semitones", dq, dp)
        elseif active.kind == "grow" then
          -- a new note being drawn out: from its start to the mouse (to the grid), at least one grid step
          local ne = nosnap and q or PR.snap(q)
          local e = max(anchor_note.qs + (nosnap and 0.01 or grid), ne)
          if e ~= active.anchor.qe then
            active.anchor.qe = e
            active.dirty = true
          end
          status = string.format("Length %.2f beats", e - anchor_note.qs)
        elseif active.kind == "stretch_r" or active.kind == "stretch_l" then
          local a0, b0 = math.huge, -math.huge
          for _, o in pairs(active.orig) do a0, b0 = min(a0, o.qs), max(b0, o.qe) end
          if active.span then a0, b0 = active.span[1], active.span[2] end
          local right = active.kind == "stretch_r"
          local A = right and a0 or b0                      -- the end that stays
          local E0 = right and b0 or a0                     -- the end that is dragged
          local E = E0 + dq
          if not nosnap then E = PR.snap(E) end
          local span0 = E0 - A
          local factor = (E - A) / span0
          if abs(factor) < 0.02 then factor = factor < 0 and -0.02 or 0.02 end   -- (never squeezed to nothing)
          if factor ~= active.wkey then
            active.wkey = factor
            for n, o in pairs(active.orig) do
              local s_, e_ = A + (o.qs - A) * factor, A + (o.qe - A) * factor
              if s_ > e_ then s_, e_ = e_, s_ end           -- (mirrored: the notes turn around)
              n.qs, n.qe = s_, e_
            end
            active.dirty = true
            -- the selected time is stretched with them (it stays the stretched range)
            PR.set_time(min(A, A + span0 * factor), max(A, A + span0 * factor))
          end
          status = string.format("Stretch x%.2f%s", abs(factor), factor < 0 and " (mirrored)" or "")
        elseif active.kind == "right" then
          local ne = nosnap and (anchor_note.qe + dq) or PR.snap(anchor_note.qe + dq)
          local delta = ne - anchor_note.qe
          if delta ~= active.wkey then
            active.wkey = delta
            for n, o in pairs(active.orig) do n.qe = max(o.qs + (nosnap and 0.01 or grid * 0.25), o.qe + delta) end
            active.dirty = true
          end
          PR.last_len = active.anchor.qe - active.anchor.qs
        elseif active.kind == "join" then
          -- where the selected notes meet: the ends there and the starts there move together (to the
          -- grid; alt: free), none shorter than the least length
          local J = anchor_note.qe
          local nj = nosnap and (J + dq) or PR.snap(J + dq)
          local mn = nosnap and 0.01 or grid * 0.25
          local lo, hi = -math.huge, math.huge
          for _, o in pairs(active.orig) do
            if abs(o.qe - J) < PR.JOIN_EPS then lo = max(lo, o.qs + mn) end
            if abs(o.qs - J) < PR.JOIN_EPS then hi = min(hi, o.qe - mn) end
          end
          if lo <= hi then nj = clamp(nj, lo, hi) end
          if nj ~= active.wkey then
            active.wkey = nj
            for n, o in pairs(active.orig) do
              if abs(o.qe - J) < PR.JOIN_EPS then n.qe = nj end
              if abs(o.qs - J) < PR.JOIN_EPS then n.qs = nj end
            end
            active.dirty = true
          end
          status = string.format("Notes meet at %+.2f beats", nj - J)
        elseif active.kind == "left" then
          local ns = nosnap and (anchor_note.qs + dq) or PR.snap(anchor_note.qs + dq)
          local d = ns - anchor_note.qs
          if d ~= active.wkey then
            active.wkey = d
            for n, o in pairs(active.orig) do n.qs = min(o.qe - (nosnap and 0.01 or grid * 0.25), o.qs + d) end
            active.dirty = true
          end
        end
      end
    end
    -- the time selection is the edited notes' span, live
    local stretching = active.kind == "stretch_r" or active.kind == "stretch_l"
    if M.lb and active.moved and active.kind ~= "vel" and not stretching then PR.follow_time(active) end
    if M.lb and active.dirty and r.time_precise() - (active.wt or 0) > 0.15 then PR.flush_drag(active) end
    if M.lrel then
      local copy = active.moved and active.kind == "move" and M.ctrl
      local copies
      if copy then
        -- released with ctrl: copies stay where the notes were
        copies = {}
        for n2, o in pairs(active.orig) do
          copies[#copies + 1] = { copy = true, qs = o.qs, qe = o.qe, pitch = o.pitch, vel = o.vel, ch = n2.ch, mute = n2.mute, tk = n2.tk,
            src = n2 }
        end
      end
      local written = true
      if active.dirty or (active.moved and active.kind ~= "vel") then written = PR.flush_drag(active, true, copies) end
      if active.moved and written then
        if active.kind == "vel" then PR.last_vel = active.anchor.vel end
        local desc = active.kind == "vel" and "note velocity" or (active.kind == "move" and (copy and "copy notes" or "move notes")
          or ((active.kind == "stretch_r" or active.kind == "stretch_l") and "stretch notes" or "note length"))
        PR.commit(desc)
        if PR.cuts then PR.cuts.sig = PR.sel_sig() end
        -- the time selection moved with the notes: undo / redo put it back / forward too
        if not stretching then PR.follow_time(active) end
        PR.ts_record("Piano roll: " .. desc, active.ts0, { PR.time_now() })
      elseif not written then
        status = "Could not place the note there; stopped to protect the other notes"
        PR.load(true)
      elseif active.ctrl_toggle or active.shift_off then
        PR.set_sel(active.anchor, false)    -- ctrl / shift+click on a selected note: deselect it
      elseif not active.add_mod and not M.shift and #active.group > 1 then
        PR.select_only({ active.anchor })   -- a click (no drag) on a selected note selects just it
      end
      -- the selected notes' time span is the selected time - after a stretch: the stretched range
      if not (stretching and active.moved) then
        local qa, qb = math.huge, -math.huge
        for _, n in ipairs(PR.sel_notes()) do qa, qb = min(qa, n.qs), max(qb, n.qe) end
        if qb > qa then PR.set_time(qa, qb) end
      end
      if active.anchor then PR.last_len = active.anchor.qe - active.anchor.qs end
      -- multi-edit: clicked / edited a note of another item: that item is the edited one now (its name, track,
      -- lanes), the view stays and the others stay editable
      if active.switch_to and r.ValidatePtr2(0, active.switch_to, "MediaItem_Take*") then PR.edit_take(active.switch_to, "pick") end
      -- (cuts put back for a drag that didn't happen: the notes as REAPER has them)
      if active.cuts_applied and not (active.moved and written) then PR.load(true) end
    end
  end
  -- alt-sweep: delete the notes the mouse passes over
  if active.id == "erase" then
    Cur.set("hand")
    if M.lb and inside and not M.lpress and (M.dx ~= 0 or M.dy ~= 0) then
      for _, note in ipairs(PR.notes) do
        local yy = not note.hidden and Lay.y(note.pitch)
        if yy and M.y >= yy and M.y < yy + Lay.rh and q >= note.qs and q < note.qe then
          PR.delete_notes({ note })
          PR.load(true)
          break
        end
      end
    end
    if M.lrel then PR.commit("delete notes") end
  end
  -- marquee
  if active.id == "marq" then
    Cur.set("marquee")
    local x0, y0 = min(active.x0, M.x), min(active.y0, M.y)
    local w, h = abs(M.x - active.x0), abs(M.y - active.y0)
    rect(x0, y0, w, h, C.accent, 0.15)
    rframe(x0, y0, w, h, 0, C.accent)
    -- the notes that were selected before (shift), as they are now
    active.base = {}
    for _, n in ipairs(PR.notes) do
      if active.bkeys and active.bkeys[n.ch .. ":" .. n.pitch .. ":" .. n.s] then active.base[#active.base + 1] = n end
    end
    if M.lb and (w > px(3) or h > px(3)) then
      local qa, qb = Lay.qn(x0), Lay.qn(x0 + w)
      -- the marquee's time range (to the grid; alt: exactly) is the selected time; shift: it also takes
      -- in the notes that were selected already
      local ta, tb = qa, qb
      if not M.alt then
        if cfg.lively_ts then
          -- lively : a side counts into the next grid cell only past that cell's middle
          ta, tb = floor(qa / grid + 0.5) * grid, floor(qb / grid + 0.5) * grid
        else
          ta, tb = floor(qa / grid + 1e-9) * grid, ceil(qb / grid - 1e-9) * grid
        end
      end
      for _, n in ipairs(active.base) do ta, tb = min(ta, n.qs), max(tb, n.qe) end
      if active.ts_base then ta, tb = min(ta, active.ts_base[1]), max(tb, active.ts_base[2]) end
      active.lively_t = { ta, tb }
      PR.set_time(ta, tb)
      local list = {}
      for _, n in ipairs(active.base) do list[#list + 1] = n end
      active.heard = active.heard or {}
      local new = {}
      for _, n in ipairs(PR.notes) do
        local y = not n.hidden and Lay.y(n.pitch)
        if y and n.qs < qb and n.qe > qa and y + Lay.rh > y0 and y < y0 + h then
          list[#list + 1] = n
          local key = n.ch * 128 + n.pitch
          if not active.heard[key] then
            active.heard[key] = true
            new[#new + 1] = n
          end
        end
      end
      PR.select_only(list)
      PR.play_sel(new, true)
      active.dragged = true
      -- lively: the selected time always holds the selected notes, whole
      if cfg.lively_ts and #list > 0 then
        local ta2, tb2 = active.lively_t[1], active.lively_t[2]
        for _, n in ipairs(list) do ta2, tb2 = min(ta2, n.qs), max(tb2, n.qe) end
        if tb2 > ta2 then PR.set_time(ta2, tb2) end
      end
    end
    -- (released: the dragged time stays selected, - the notes it encloses are selected with it,
    -- the time doesn't jump to their span; ctrl+D repeats that time)
    if M.lrel and not active.dragged and (M.shift or active.shift) then
      -- shift+click on empty space: the time selection grows to the clicked grid cell (alt: exactly there);
      -- without one, it goes from the edit cursor
      local cq = Lay.qn(active.x0)
      local a_, b_ = cq, cq
      if not M.alt then a_, b_ = floor(cq / grid + 1e-9) * grid, (floor(cq / grid + 1e-9) + 1) * grid end
      if Lay.ts and Lay.te then
        PR.set_time(min(Lay.ts, a_), max(Lay.te, b_))
      else
        local ec = r.TimeMap2_timeToQN(0, r.GetCursorPosition())
        if cq >= ec then PR.set_time(ec, max(b_, ec)) else PR.set_time(a_, ec) end
      end
    elseif M.lrel and not active.dragged then
      -- a click on empty space: the play cursor goes there, no time selection
      local cq = M.alt and Lay.qn(active.x0) or PR.snap(Lay.qn(active.x0))
      r.SetEditCurPos(r.TimeMap2_QNToTime(0, cq), false, false)
      r.GetSet_LoopTimeRange(true, false, 0, 0, false)
    end
  end
end

---------------------------------------------------------------------------
-- Menus
---------------------------------------------------------------------------

local Menu = {}

function Menu.run(menu)
  if menu.kind == "grid" then
    local items = {}
    -- adaptive : its widths; then the fixed sizes
    for k, name in ipairs(PR.ADAPT_NAMES) do
      items[#items + 1] = { "Adaptive: " .. name .. (k == 1 and "\tctrl+1 / ctrl+2" or ""), function()
          cfg.grid, cfg.grid_adapt = 0, k
          save_cfg("grid")
          save_cfg("grid_adapt")
        end, checked = cfg.grid <= 0 and cfg.grid_adapt == k }
    end
    items[#items + 1] = { "Adaptive: custom spacing (" .. cfg.grid_custom .. " px)...", function()
        local ok_, v = Modal.inputs("Adaptive grid", 1, "Smallest line spacing (pixels):", tostring(cfg.grid_custom))
        v = ok_ and tonumber(v)
        if v and v >= 4 then
          cfg.grid, cfg.grid_adapt, cfg.grid_custom = 0, -1, floor(v)
          save_cfg("grid")
          save_cfg("grid_adapt")
          save_cfg("grid_custom")
        end
      end, checked = cfg.grid <= 0 and cfg.grid_adapt == -1 }
    items[#items + 1] = "-"
    for _, gd in ipairs({ { 4, "1 bar (4/4)" }, { 2, "1/2" }, { 1, "1/4" }, { 0.5, "1/8" }, { 0.25, "1/16" }, { 0.125, "1/32" },
      { 1 / 16, "1/64" } }) do
      items[#items + 1] = cfg_choice(gd[2], "grid", gd[1])
    end
    items[#items + 1] = { "Adaptive / fixed\tctrl+5", function() PR.grid_toggle_adaptive() end }
    items[#items + 1] = "-"
    items[#items + 1] = { "Triplet", function()
        cfg.grid_type = cfg.grid_type == "triplet" and "straight" or "triplet"
        save_cfg("grid_type")
      end, checked = cfg.grid_type == "triplet" }
    items[#items + 1] = { "Snap to grid", cfg_toggle("snap"), checked = cfg.snap }
    popup(items)
  elseif menu.kind == "clipcolor" then
    local names = { "Salmon", "Orange", "Ochre", "Lemon", "Lime", "Green", "Mint", "Aqua", "Sky", "Blue", "Lavender",
      "Violet", "Magenta", "Red", "White", "Gray" }
    local items = {}
    -- (m.item: an item from the track list; m.track: a track's color instead)
    local function apply(color)
      if menu.track then
        PR.set_track_color(menu.track, color)
      else
        PR.set_clip_color(color, menu.item, menu.take)
      end
    end
    if menu.track then
      items[#items + 1] = { "Track color", nil, disabled = true }
    else
      items[#items + 1] = { "Clip color", nil, disabled = true }
    end
    for i, c in ipairs(Draw.PALETTE) do items[#items + 1] = { names[i], function() apply(c) end } end
    items[#items + 1] = "-"
    items[#items + 1] = { "Custom...", function()
        if r.APIExists("GR_SelectColor") then
          local ok, nc = r.GR_SelectColor(r.GetMainHwnd())
          if ok and ok ~= 0 and nc then
            local rr, gg, bb = r.ColorFromNative(nc)
            apply({ rr / 255, gg / 255, bb / 255 })
          end
        end
      end }
    items[#items + 1] = { menu.track and "Default (no own color)" or "Track color (no own color)", function() apply(nil) end }
    popup(items)
  elseif menu.kind == "gridtype" then
    local function set(v)
      return function()
      cfg.grid_type = v
      save_cfg("grid_type")
    end
    end
    local gt = cfg.grid_type ~= "" and cfg.grid_type or "straight"
    popup({
      { "Straight", set("straight"), checked = gt == "straight" },
      { "Triplet", set("triplet"), checked = gt == "triplet" },
      { "Dotted", set("dotted"), checked = gt == "dotted" },
      { "Swing", set("swing"), checked = gt == "swing" },
      { "Swing amount (" .. floor(cfg.swing) .. " %)...", function()
          local ok, v = Modal.inputs("Swing", 1, "Swing (-100..100 %):", tostring(floor(cfg.swing)))
          v = ok and tonumber(v)
          if v then
            cfg.swing = clamp(v, -100, 100)
            save_cfg("swing")
            cfg.grid_type = "swing"
            save_cfg("grid_type")
          end
        end },
    })
  elseif menu.kind == "notelen" then
    local items = {}
    for _, e in ipairs(PR.NOTE_LENS) do
      items[#items + 1] = cfg_choice(e[2], "note_len", e[1])
    end
    popup(items)
  elseif menu.kind == "chanfilter" then
    local items = { { "All channels", function()
      cfg.filter_ch = -1
      save_cfg("filter_ch")
      PR.hash = nil
    end, checked = cfg.filter_ch < 0 } }
    for ch = 0, 15 do
      items[#items + 1] = { "Channel " .. (ch + 1), function()
          cfg.filter_ch, cfg.chan = ch, ch
          save_cfg("filter_ch")
          save_cfg("chan")
          PR.hash = nil
        end, checked = cfg.filter_ch == ch }
    end
    popup(items)
  elseif menu.kind == "scale" or menu.kind == "root" or menu.kind == "scalename" then
    local items = {}
    if menu.kind ~= "scalename" then
      local sub = {}
      for i, name in ipairs(PR.NOTE_NAMES) do sub[#sub + 1] = cfg_choice(name, "root", i - 1) end
      if menu.kind == "root" then
        popup(sub)
        return
      end
      items[#items + 1] = { "Key", nil, sub = sub }
    end
    local sub2 = {}
    for _, sc in ipairs(PR.SCALES) do sub2[#sub2 + 1] = cfg_choice(sc[1], "scale_name", sc[1]) end
    if menu.kind == "scalename" then
      popup(sub2)
      return
    end
    items[#items + 1] = { "Scale", nil, sub = sub2 }
    items[#items + 1] = { "Highlight the scale", cfg_toggle("scale_on"), checked = cfg.scale_on }
    items[#items + 1] = { "Fold to scale (Fold also shows the scale's rows)", cfg_toggle("fold_scale"),
      checked = cfg.fold_scale }
    popup(items)
  elseif menu.kind == "chordtype" then
    local items = {}
    for i, name in ipairs(PR.CHORD_TYPES) do items[i] = cfg_choice(name, "chord_type", i) end
    popup(items)
  elseif menu.kind == "chordlen" then
    local items = {}
    for _, l in ipairs({ { 0.25, "1/16" }, { 0.5, "1/8" }, { 1, "1 beat" }, { 2, "2 beats" }, { 4, "1 bar" }, { 8, "2 bars" } }) do
      items[#items + 1] = cfg_choice(l[2], "chord_len", l[1])
    end
    popup(items)
  elseif menu.kind == "addlane" or menu.kind == "lanetype" or menu.kind == "overlay" then
    local function pick(key)
      if menu.kind == "overlay" then
        cfg.overlay = key
        save_cfg("overlay")
        return
      end
      local keys = {}
      for k in (cfg.lanes .. ","):gmatch("([^,]*),") do
        if k ~= "" then keys[#keys + 1] = k end
      end
      if menu.kind == "addlane" then
        keys[#keys + 1] = key
      else
        local cur = Lay.lanes[menu.li]
        for i, k in ipairs(keys) do
          if k == cur then keys[i] = key end
        end
      end
      cfg.lanes = table.concat(keys, ",")
      save_cfg("lanes")
    end
    -- the lanes that have events: a dot, and a submenu of just those
    local used = {}
    if #PR.notes > 0 then used.vel = true end
    for _, ev in ipairs(PR.ccs) do
      if ev.msg == 0xB0 then
        used["cc:" .. ev.m2] = true
      elseif ev.msg == 0xE0 then
        used.pb = true
      elseif ev.msg == 0xD0 then
        used.cp = true
      end
    end
    local cur = menu.kind == "overlay" and cfg.overlay or (menu.kind == "lanetype" and Lay.lanes[menu.li])
    local function lbl(key, name) return name .. (used[key] and "  \xe2\x80\xa2" or "") end
    local function it(key, name) return { lbl(key, name), function() pick(key) end, checked = cur == key } end
    local items = {}
    local with = {}
    if used.vel then with[#with + 1] = it("vel", "Velocity") end
    if used.pb then with[#with + 1] = it("pb", "Pitch Bend") end
    if used.cp then with[#with + 1] = it("cp", "Channel Pressure") end
    for n = 0, 127 do
      if used["cc:" .. n] then with[#with + 1] = it("cc:" .. n, "CC " .. n .. (PR.CC_NAMES[n] and (" " .. PR.CC_NAMES[n]) or "")) end
    end
    items[#items + 1] = { "Lanes with events", nil, sub = #with > 0 and with or { { "(none)", nil, disabled = true } } }
    items[#items + 1] = "-"
    if menu.kind == "overlay" then items[#items + 1] = { "None", function() pick("") end, checked = cfg.overlay == "" } end
    items[#items + 1] = it("vel", "Velocity")
    items[#items + 1] = it("pb", "Pitch Bend")
    items[#items + 1] = it("cp", "Channel Pressure")
    for _, n in ipairs({ 1, 2, 7, 10, 11, 64, 71, 74 }) do items[#items + 1] = it("cc:" .. n, "CC " .. n .. " " .. (PR.CC_NAMES[n] or "")) end
    local more = {}
    for base = 0, 127, 16 do
      local sub, any = {}, false
      for n = base, base + 15 do
        sub[#sub + 1] = it("cc:" .. n, "CC " .. n .. (PR.CC_NAMES[n] and (" " .. PR.CC_NAMES[n]) or ""))
        any = any or used["cc:" .. n]
      end
      more[#more + 1] = { "CC " .. base .. "-" .. (base + 15) .. (any and "  \xe2\x80\xa2" or ""), nil, sub = sub }
    end
    items[#items + 1] = { "All CCs", nil, sub = more }
    if menu.kind == "addlane" and cfg.mpe then
      local mpe = {}
      local names = { mpe_pb = "Pitch", mpe_slide = "Slide", mpe_press = "Pressure" }
      for _, key in ipairs({ "mpe_pb", "mpe_slide", "mpe_press" }) do
        -- (a lane is shown or hidden; "none": nothing hidden)
        mpe[#mpe + 1] = { names[key], function()
          local shown = not cfg.mpe_hidden:find(key .. ",", 1, true)
          if cfg.mpe_hidden == "none" then cfg.mpe_hidden = "" end
          if shown then
            cfg.mpe_hidden = cfg.mpe_hidden .. key .. ","
          else cfg.mpe_hidden = (cfg.mpe_hidden:gsub(key .. ",", "")) end
          if cfg.mpe_hidden == "" then cfg.mpe_hidden = "none" end
          save_cfg("mpe_hidden")
        end, checked = not cfg.mpe_hidden:find(key .. ",", 1, true) }
      end
      mpe[#mpe + 1] = "-"
      mpe[#mpe + 1] = { "All", function()
        cfg.mpe_hidden = "none"
        save_cfg("mpe_hidden")
      end }
      items[#items + 1] = "-"
      items[#items + 1] = { "MPE", nil, sub = mpe }
    end
    if menu.kind == "overlay" then
      items[#items + 1] = "-"
      items[#items + 1] = { "Edit it on the roll (instead of notes)", cfg_toggle("overlay_edit"),
        checked = cfg.overlay_edit, disabled = cfg.overlay == "" }
    end
    popup(items)
  elseif menu.kind == "filter" then
    local chs = { { "All channels", function()
      cfg.filter_ch = -1
      save_cfg("filter_ch")
      PR.hash = nil
    end, checked = cfg.filter_ch < 0 } }
    for ch = 0, 15 do
      chs[#chs + 1] = { "Channel " .. (ch + 1), function()
      cfg.filter_ch = ch
      save_cfg("filter_ch")
      PR.hash = nil
    end, checked = cfg.filter_ch == ch }
    end
    popup({
      { "Channel", nil, sub = chs },
      { string.format("Velocity range (%d - %d)...", cfg.filter_vlo, cfg.filter_vhi), function()
          local ok, v = Modal.inputs("Event filter", 2, "Lowest velocity:,Highest velocity:", cfg.filter_vlo .. "," .. cfg.filter_vhi)
          if ok then
            local a, b = v:match("(%d+),(%d+)")
            if a then
              cfg.filter_vlo, cfg.filter_vhi = clamp(tonumber(a), 1, 127), clamp(tonumber(b), 1, 127)
              save_cfg("filter_vlo")
              save_cfg("filter_vhi")
              PR.hash = nil
            end
          end
        end },
      "-",
      { "Reset the filter", function()
          cfg.filter_ch, cfg.filter_vlo, cfg.filter_vhi = -1, 1, 127
          save_cfg("filter_ch")
          save_cfg("filter_vlo")
          save_cfg("filter_vhi")
          PR.hash = nil
        end },
    })
  elseif menu.kind == "colors" then
    local function setc(v)
      return function()
      cfg.color_mode = v
      save_cfg("color_mode")
    end
    end
    popup({
      { "Velocity", setc("velocity"), checked = cfg.color_mode == "velocity" },
      { "Pitch class (12 colors)", setc("pitch"), checked = cfg.color_mode == "pitch" },
      { "Scale degree (colored scale; out of scale = gray)", setc("degree"), checked = cfg.color_mode == "degree" },
      { "Track color", setc("track"), checked = cfg.color_mode == "track" },
      { "Clip color (no velocity shading)", setc("clip"), checked = cfg.color_mode == "clip" },
    })
  elseif menu.kind == "takes" then
    local items = { { "Show the other selected MIDI items", function()
      cfg.multi = not cfg.multi
      save_cfg("multi")
      PR.others_psc = nil
    end, checked = cfg.multi }, "-" }
    local function tname(t)
      local _, n = r.GetSetMediaItemTakeInfo_String(t, "P_NAME", "", false)
      local _, tn = r.GetSetMediaTrackInfo_String(r.GetMediaItemTake_Track(t), "P_NAME", "", false)
      return (tn ~= "" and tn or "Track") .. " - " .. (n ~= "" and n or "MIDI")
    end
    if PR.take then items[#items + 1] = { "Editing: " .. tname(PR.take), nil, disabled = true } end
    for _, o in ipairs(PR.others or {}) do
      items[#items + 1] = { "Edit " .. tname(o.take), function() PR.edit_take(o.take, "switch") end }
    end
    items[#items + 1] = "-"
    items[#items + 1] = { "Track list (all MIDI items)", cfg_toggle("tracklist"), checked = cfg.tracklist }
    popup(items)
  elseif menu.kind == "lanemenu" then
    local key = menu.key or Lay.lanes[menu.li]
    local L = PR.lane(key)
    local shapes = {}
    for i, name in ipairs(PR.CC_SHAPE_NAMES) do
      shapes[#shapes + 1] = { name, function()
          for _, ev in ipairs(PR.sel_ccs()) do PR.set_shape(ev, i - 1) end
          PR.commit("CC shape")
        end }
    end
    local items = {}
    local ev = menu.ev
    -- on a point: its value (edit / reset), delete, its line's shape
    if ev and not L.vel then
      local v = PR.ev_val(L, ev, menu.ch) or PR.lane_default(L)
      local group = ev.sel and PR.sel_ccs() or { ev }
      items[#items + 1] = { "Edit value... (" .. floor(v + 0.5) .. ")", function()
          local ok_, t = Modal.inputs(L.name, 1, "Value (" .. L.lo .. " .. " .. L.hi .. "):", tostring(floor(v + 0.5)))
          local new_value = ok_ and tonumber(t)
          if new_value then
            for _, e in ipairs(group) do PR.set_ev(L, e, nil, new_value) end
            PR.commit("CC value")
          end
        end }
      items[#items + 1] = { "Reset value (" .. floor(PR.lane_default(L) + 0.5) .. ")", function()
          for _, e in ipairs(group) do PR.set_ev(L, e, nil, PR.lane_default(L)) end
          PR.commit("reset CC value")
        end }
      items[#items + 1] = { "Delete " .. (#group > 1 and (#group .. " points") or "point"), function()
          PR.delete_ccs(group)
          PR.commit("delete CC point")
        end }
      local pshapes = {}
      for i, name in ipairs(PR.CC_SHAPE_NAMES) do
        pshapes[#pshapes + 1] = { name, function()
            for _, e in ipairs(group) do PR.set_shape(e, i - 1) end
            PR.commit("CC shape")
          end, checked = (ev.shape or 0) == i - 1 }
      end
      items[#items + 1] = { "Line to the next point", nil, sub = pshapes }
      items[#items + 1] = "-"
    end
    -- Insert Shape: into the time selection (else the bar under the mouse)
    if not L.vel then
      local a, b, where = Lay.ts, Lay.te, "the time selection"
      if not (a and b and b > a) then
        a, b, where = nil, nil, "this bar"
        for _, bar in ipairs(Lay.bars or {}) do
          if menu.q and menu.q >= bar.qs and menu.q < bar.qe then a, b = bar.qs, bar.qe end
        end
      end
      local sub = {}
      for _, sh in ipairs(PR.SHAPES) do
        if sh == "-" then
          sub[#sub + 1] = "-"
        else sub[#sub + 1] = { sh[2], function() PR.cc_insert_shape(L, menu.ch, a, b, sh[1]) end } end
      end
      items[#items + 1] = { "Insert shape (in " .. where .. ")", nil, sub = sub, disabled = not a }
      items[#items + 1] = "-"
    end
    for _, it in ipairs({
      { "Shape of the selected points", nil, sub = shapes, disabled = L.vel or #PR.sel_ccs() == 0 },
      { "Select all points", function()
          local list = {}
          for _, ev in ipairs(PR.ccs) do
            if PR.ev_val(L, ev) then list[#list + 1] = ev end
          end
          PR.select_ccs(list)
        end, disabled = L.vel },
      { "Delete selected points\tdel", function()
          local sc = PR.sel_ccs()
          PR.delete_ccs(sc)
          PR.commit("delete CC points")
        end, disabled = #PR.sel_ccs() == 0 },
      { "Draw mode (B)", cfg_toggle("draw"), checked = cfg.draw },
      { "Lively envelope editing (Alt+drag; Alt+Shift for fine values)", function()
          cfg.lively_env = not cfg.lively_env
          save_cfg("lively_env")
      end, checked = cfg.lively_env },
      { "Ctrl+drag velocity shape", nil, sub = (function()
          local items = {}
          for _, e in ipairs(PR.VEL_SHAPES) do
            items[#items + 1] = cfg_choice(e[2], "vel_shape", e[1])
          end
          items[#items + 1] = "-"
          for _, pv in ipairs({ { 0.25, "1/16" }, { 0.5, "1/8" }, { 1, "1/4 (a beat)" }, { 2, "1/2" }, { 4, "1 bar" } }) do
            items[#items + 1] = { "Repeats every " .. pv[2], function()
              cfg.vel_period = pv[1]
              save_cfg("vel_period")
            end,
              checked = abs((cfg.vel_period or 1) - pv[1]) < 1e-9 }
          end
          return items
        end)(), disabled = not L.vel },
      { "Curving a line (" .. (cfg.lively_env and "Ctrl+Alt+drag" or "Alt+drag") .. ")", nil, sub = {
          { "Bend toward the drag, passing through straight", function()
            cfg.curve_mode = "live"
            save_cfg("curve_mode")
          end,
            checked = cfg.curve_mode ~= "reaper" },
          { "REAPER: dragging up / down sets the curve's tension", function()
            cfg.curve_mode = "reaper"
            save_cfg("curve_mode")
          end,
            checked = cfg.curve_mode == "reaper" },
        }, disabled = L.vel },
    }) do items[#items + 1] = it end
    popup(items)
  elseif menu.kind == "laneremove" then
    popup({ { "Remove this lane", function() PR.remove_lane(Lay.lanes[menu.li]) end } })
  elseif menu.kind == "notes" then
    local sel = #PR.sel_notes() > 0
    popup({
      { "Quantize\tctrl+U", function() PR.quantize() end },
      { "Quantize 50 %", function() PR.quantize(0.5) end },
      { "Quantize settings...\tctrl+shift+U", function() PR.qdlg = {} end },
      { "Legato", function() PR.legato() end, disabled = not sel },
      { "Split / chop on grid\tctrl+E", function() PR.split() end },
      { "Join\tctrl+J", function() PR.join() end, disabled = not sel },
      { "Time Warp", function() PR.warp_notes() end, disabled = not sel },
      { "Duplicate\tctrl+D", function() PR.duplicate() end, disabled = not sel },
      { "Mute / unmute\t0", function() PR.toggle_mute() end, disabled = not sel },
      { "Transpose octave up\tshift+up", function() PR.transpose(12) end, disabled = not sel },
      { "Transpose octave down\tshift+down", function() PR.transpose(-12) end, disabled = not sel },
      "-",
      { "Select all\tctrl+A", function() PR.select_only(PR.notes) end },
      { "Delete\tdel", function()
        PR.delete_notes(PR.sel_notes())
        PR.commit("delete notes")
      end, disabled = not sel },
      "-",
      -- (off: the grid it shows now stays, fixed -- as ctrl+5)
      { "Adaptive grid\tctrl+5", function() PR.grid_toggle_adaptive() end, checked = cfg.grid <= 0 },
      { "Grid", nil, sub = (function()
          local items = {}
          for k, name in ipairs(PR.ADAPT_NAMES) do
            items[#items + 1] = { "Adaptive: " .. name, function()
              cfg.grid, cfg.grid_adapt = 0, k
              save_cfg("grid")
              save_cfg("grid_adapt")
            end,
              checked = cfg.grid <= 0 and cfg.grid_adapt == k }
          end
          items[#items + 1] = "-"
          for _, gd in ipairs({ { 1, "1/4" }, { 0.5, "1/8" }, { 0.25, "1/16" }, { 0.125, "1/32" } }) do
            items[#items + 1] = cfg_choice(gd[2], "grid", gd[1])
          end
          return items
        end)() },
    })
  elseif menu.kind == "main" then
    local docked = gfx.dock(-1) & 1 == 1
    popup({
      { "Dock window", function()
          if docked then gfx.dock(0) else
            for i = 0, 15 do
              if r.DockGetPosition(i) == 0 then
                gfx.dock(1 | (i << 8))
                return
              end
            end
            gfx.dock(1)
          end
        end, checked = docked },
      { "Lock to this MIDI item", function() PR.lock = not PR.lock end, checked = PR.lock },
      { "MIDI transform panel", cfg_toggle("transforms"), checked = cfg.transforms },
      { "Follow playhead", cfg_toggle("follow"), checked = cfg.follow },
      { "Selecting notes hides the edit cursor", function()
          cfg.hide_cursor_on_notes = not cfg.hide_cursor_on_notes
          if not cfg.hide_cursor_on_notes then PR.hide_edit_cursor = nil end
          save_cfg("hide_cursor_on_notes")
        end, checked = cfg.hide_cursor_on_notes },
      { "Invert playhead / edit cursor over notes", cfg_toggle("cursor_invert"), checked = cfg.cursor_invert },
      { "Playhead color", nil, sub = {
        cfg_choice("Follow theme", "ph_color", "theme"),
        cfg_choice("Follow clip color", "ph_color", "clip"),
        { "Custom...", function()
          if r.APIExists("GR_SelectColor") then
            local ok, nc = r.GR_SelectColor(r.GetMainHwnd())
            if ok and ok ~= 0 and nc then
              local rr, gg, bb = r.ColorFromNative(nc)
              cfg.ph_custom = (rr << 16) | (gg << 8) | bb
              save_cfg("ph_custom")
              cfg.ph_color = "custom"
              save_cfg("ph_color")
            end
          else
            local ok, v = Modal.inputs("Playhead color", 1, "Color (hex RRGGBB):", string.format("%06X", floor(tonumber(cfg.ph_custom) or 0)))
            local n = ok and tonumber((v or ""):gsub("#", ""), 16)
            if n then
              cfg.ph_custom = n
              save_cfg("ph_custom")
              cfg.ph_color = "custom"
              save_cfg("ph_color")
            end
          end
        end, checked = cfg.ph_color == "custom" },
      } },
      { "Overlap", nil, sub = (function()
        local items = {}
        for _, e in ipairs({ { "earlier", "Cut earlier note" }, { "earlier_x", "Cut earlier note (except singular: dragging ends to the right)" },
          { "later", "Cut later note" }, { "moved", "Cut moved note" },
          { "stationary", "Cut stationary note" }, { "delstat", "Delete stationary note" } }) do
          items[#items + 1] = cfg_choice(e[2], "overlap", e[1])
        end
        return items
      end)() },
      { "Keep stop position (ctrl+space continues there)", cfg_toggle("stop_marker"), checked = cfg.stop_marker },
      { "Shorter notes are always displayed on top", cfg_toggle("short_on_top"),
        checked = cfg.short_on_top },
      { "Ctrl also adds to selection", function()
          cfg.ctrl_add_sel = not cfg.ctrl_add_sel
          save_cfg("ctrl_add_sel")
        end, checked = cfg.ctrl_add_sel },
      { "Note style", nil, sub = {
        cfg_choice("Default", "note_style", "default"),
        cfg_choice("Square", "note_style", "square"),
        cfg_choice("Outlined", "note_style", "outline"),
        cfg_choice("Line", "note_style", "line"),
        cfg_choice("Contrast", "note_style", "contrast"),
      } },
      { "Show note names on notes", function()
          cfg.show_note_names = not cfg.show_note_names
          save_cfg("show_note_names")
        end, checked = cfg.show_note_names },
      { "Note names (this track)", nil, sub = (function()
          -- REAPER's note name files (MIDINoteNames), as its MIDI editor loads them
          local dir = r.GetResourcePath() .. "/MIDINoteNames"
          local items = {}
          local i = 0
          while true do
            local file = r.EnumerateFiles(dir, i)
            if not file or file == "" then break end
            if file:lower():match("%.txt$") then
              items[#items + 1] = { file:gsub("%.txt$", ""), function() PR.load_note_names(dir .. "/" .. file) end }
            end
            i = i + 1
          end
          table.sort(items, function(a, b) return a[1]:lower() < b[1]:lower() end)
          if #items > 0 then items[#items + 1] = "-" end
          items[#items + 1] = { "Load from file...", function()
              local ok, path = r.GetUserFileNameForRead(dir .. "/", "Load note names", ".txt")
              if ok then PR.load_note_names(path) end
            end }
          items[#items + 1] = { "Clear note names", function() PR.set_note_names({}, "Piano roll: clear note names") end,
            disabled = not PR.track }
          return items
        end)() },
      { "Lively time selection (to the nearest grid line; always holds the selected notes)", function()
          cfg.lively_ts = not cfg.lively_ts
          save_cfg("lively_ts")
      end, checked = cfg.lively_ts },
      { "Lively envelope editing (Alt+drag; Alt+Shift for fine values)", function()
          cfg.lively_env = not cfg.lively_env
          save_cfg("lively_env")
      end, checked = cfg.lively_env },
      { "Show the time selection on the notes and lanes (off: on the ruler only)", function()
          cfg.ts_on_roll = not cfg.ts_on_roll
          save_cfg("ts_on_roll")
      end, checked = cfg.ts_on_roll },
      { "Grid lines", nil, sub = (function()
          local items = {
            cfg_choice("Auto (brighter on dark backgrounds)", "grid_style", "auto"),
            { "Follow the theme (REAPER's MIDI editor grid colors)", function()
              cfg.grid_style = "theme"
              save_cfg("grid_style")
            end,
              checked = cfg.grid_style == "theme" },
            "-",
          }
          for _, v in ipairs({ 20, 35, 50, 70, 100 }) do
            items[#items + 1] = { "Custom: " .. v .. " %", function()
              cfg.grid_style = "custom"
              cfg.grid_bright = v
              save_cfg("grid_style")
              save_cfg("grid_bright")
            end,
              checked = cfg.grid_style == "custom" and cfg.grid_bright == v }
          end
          return items
        end)() },
      { "Alternate dark and bright bars", nil, sub = (function()
          local t = {}
          for _, o in ipairs({ { 0, "Off" }, { 1, "Every bar" }, { 2, "Every 2 bars" }, { 4, "Every 4 bars" } }) do
            t[#t + 1] = cfg_choice(o[2], "bar_shade", o[1])
          end
          return t
        end)() },
      { "Preview: hear notes while editing (M) - only the edited track hears it", cfg_toggle("audition"),
        checked = cfg.audition },
      { "Selecting notes plays them", cfg_toggle("play_select"),
        checked = cfg.play_select, disabled = not cfg.audition },
      { "Double-click a CC point / velocity: reset it (else delete; ctrl+double-click always resets)", function()
          cfg.dbl_reset = not cfg.dbl_reset
          save_cfg("dbl_reset")
        end, checked = cfg.dbl_reset },
      { "Alt on a note", nil, sub = {
          { "Alt+click deletes it, alt+shift+drag changes its velocity (REAPER)", function()
            cfg.alt_note = "delete"
            save_cfg("alt_note")
          end,
            checked = cfg.alt_note ~= "velocity" },
          { "Alt+drag changes its velocity", function()
            cfg.alt_note = "velocity"
            save_cfg("alt_note")
          end,
            checked = cfg.alt_note == "velocity" },
        } },
      { "Keyboard shortcuts...", function() Bind.open() end },
      "-",
      { "Channel for new notes", nil, sub = (function()
          local t = {}
          for ch = 0, 15 do t[#t + 1] = cfg_choice("Channel " .. (ch + 1), "chan", ch) end
          return t
        end)() },
      { "MPE pitch bend range", nil, sub = (function()
          local t = {}
          for _, v in ipairs({ 2, 12, 24, 48, 96 }) do t[#t + 1] = cfg_choice(v .. " semitones", "mpe_pb", v) end
          return t
        end)() },
      "-",
      { "Open in REAPER's MIDI editor", function()
        if PR.item then
          r.SetMediaItemSelected(PR.item, true)
          r.Main_OnCommand(40153, 0)
        end
      end,
        disabled = not PR.item },
      { "UI scale", nil, sub = (function()
          local t = {}
          for _, v in ipairs({ 125, 110, 100, 90, 80 }) do t[#t + 1] = cfg_choice(v .. " %", "scale", v) end
          return t
        end)() },
    })
  end
end

-- Open a native menu only after its initiating button has been released and
-- one neutral frame has passed. Otherwise that release can dismiss the menu.
function Menu.present()
  if menu_req then
    pending_menu = { request = menu_req, x = M.x, y = M.y, at = menu_req.at }
    menu_req, active = nil, nil
  end
  local pending = pending_menu
  if not pending then return end
  if M.lb or M.rb or M.mb then
    pending.release_waited = false
    return
  end
  if not pending.release_waited then
    pending.release_waited = true
    return
  end
  pending_menu = nil
  menu_anchor = pending
  if pending.request.kind == "popup" then popup_now(pending.request.items) else Menu.run(pending.request) end
  menu_anchor = nil
end

---------------------------------------------------------------------------
-- Note commands for the shortcuts
---------------------------------------------------------------------------

-- selecting notes plays them (preview on + the option in the menu); at most 8 at once. keep: the notes
-- already sounding go on (a marquee reaches a chord's notes over several frames: each one joins in)
function PR.play_sel(list, keep)
  if not (cfg.play_select and cfg.audition) then return end
  -- (each pitch once: eight different ones at most)
  local heard, count = {}, 0
  for _, n in ipairs(list) do
    local key = n.ch * 128 + n.pitch
    if not heard[key] then
      if count >= 8 then break end
      heard[key], count = true, count + 1
      PR.audition(n.pitch, n.vel, n.ch, keep, true)
    end
  end
end

-- transport keys:
--   space: play from the insert marker (the edit cursor) / stop - the edit cursor stays where playback
--          started (whatever REAPER's "move edit cursor on stop" says); the time selection stays
--   ctrl+space: "Keep stop position" on : the stop position stays shown (a line, until a click
--          moves the edit cursor) and ctrl+space continues from it - after a click, from the edit
--          cursor; while playing it stops. Off: plays from the edit cursor (playing: starts again there).
--   shift+space: play from the start of the clip (the edit cursor moves there)
-- (PR.left_off: where the playhead was last seen while playing - kept by Draw.cursors every frame;
-- PR.stop_cursor: the edit cursor right after the stop - a different one means it was clicked since)
function PR.stop_keep()
  local cur = r.GetCursorPosition()
  if r.GetPlayState() & 1 == 1 then PR.left_off = r.GetPlayPosition() end
  r.OnStopButton()
  r.SetEditCurPos(cur, false, false)
  PR.was_playing, PR.stop_cursor = false, r.GetCursorPosition()
end
-- the stop position, while it still counts (stopped, and the edit cursor not moved since)
function PR.stop_pos()
  if not cfg.stop_marker or not PR.left_off or not PR.stop_cursor then return nil end
  if r.GetPlayState() & 1 == 1 then return nil end
  if abs(r.GetCursorPosition() - PR.stop_cursor) > 1e-6 then return nil end
  return PR.left_off
end
function PR.play_stop()
  if r.GetPlayState() & 1 == 1 then PR.stop_keep() else r.OnPlayButton() end
end
function PR.play_continue()
  if not cfg.stop_marker then
    -- always from the edit cursor (playing: starts again there)
    local cur = r.GetCursorPosition()
    if r.GetPlayState() & 3 ~= 0 then r.OnStopButton() end
    r.SetEditCurPos(cur, false, false)
    r.OnPlayButton()
    return
  end
  if r.GetPlayState() & 1 == 1 then
    PR.stop_keep()
    return
  end
  local cur = r.GetCursorPosition()
  local from = PR.stop_pos()
  if r.GetPlayState() & 2 ~= 0 then r.OnStopButton() end
  if from then r.SetEditCurPos(from, false, false) end
  r.OnPlayButton()
  r.SetEditCurPos(cur, false, false)
end
function PR.play_start()
  if r.GetPlayState() & 3 ~= 0 then r.OnStopButton() end
  local is = PR.item_range()
  r.SetEditCurPos(r.TimeMap2_QNToTime(0, is), false, false)   -- (the edit cursor goes to the start too)
  r.OnPlayButton()
end

-- a note drag changes the notes on screen at once; REAPER gets them a few times a second (the arrange
-- view follows) and at the release (writing every frame made the drag lag behind the mouse)
-- notes of one pitch never overlap : what the edited notes do to the others. A note they cover
-- the start of goes ("overwritten"), one they overlap later on is shortened to end where they start.
-- -> { [note] = "del" | new end (qn) }, or nil when nothing overlaps. (REAPER can't hold overlapping notes
-- of a pitch either: its note-ons and -offs pair up again - notes merged, shortened or vanished)
-- Notes of one pitch (in one item, whatever their channel) never overlap. Which one gives way is a setting
-- (cfg.overlap): "earlier" - the earlier note ends where the later starts; "later" - the later note
-- starts where the earlier ends; "moved" / "stationary" - the edited / the other one is cut (its end,
-- or its start when it is the later one); "delstat" - the other one goes. (Moved = the edited notes:
-- dragged, or the selected ones of an edit; when both or neither are: as "earlier".) A note cut to
-- nothing goes. One rule for everything: drags (shown while dragging), and every commit (quantize,
-- humanize, strum, legato, chop, ...).
-- list: notes { qs, qe, pitch, ch, tk }; moved(n): true for edited ones; eps: the smallest length.
-- -> { [note] = "del" | { qs, qe } } for the notes that change, or nil
function PR.overlap_resolve(list, moved, eps, mode)
  mode = mode or cfg.overlap
  if mode == "earlier_x" then mode = "earlier" end     -- (the exception is the drag's: PR.overlap_plan)
  -- by take, then pitch
  local groups = {}
  for _, n in ipairs(list) do
    local tk = n.tk or PR.take or false
    local by_pitch = groups[tk]
    if not by_pitch then
      by_pitch = {}
      groups[tk] = by_pitch
    end
    local g = by_pitch[n.pitch]
    if not g then
      g = {}
      by_pitch[n.pitch] = g
    end
    g[#g + 1] = { n = n, qs = n.qs, qe = n.qe, m = moved(n) and true or false }
  end
  local plan
  for _, by_pitch in pairs(groups) do
    for _, group in pairs(by_pitch) do
    -- (a group already in order of its starts, none of them before an earlier note has ended: nothing
    -- in it overlaps, so nothing in it changes -- as a commit finds almost every pitch)
    local apart, last_end = true, group[1].qe
    for k = 2, #group do
      if group[k].qs < group[k - 1].qs or group[k].qs < last_end - eps then
        apart = false
        break
      end
      last_end = max(last_end, group[k].qe)
    end
    if #group > 1 and not apart then
      -- (equal starts: the moved note counts as the later one)
      table.sort(group, function(x, y)
        if abs(x.qs - y.qs) > eps then return x.qs < y.qs end
        return (not x.m) and y.m
      end)
      -- the earliest start from each place in the list on. Starts only ever move later here, so once
      -- that is past a note's end nothing after it can overlap the note: its scan stops there.
      local first, lo = {}, math.huge
      for k = #group, 1, -1 do
        lo = min(lo, group[k].qs)
        first[k] = lo
      end
      for _ = 1, 4 do
        local changed = false
        for i = 1, #group do
          local a = group[i]
          if not a.del then
            for j = i + 1, #group do
              if first[j] >= a.qe - eps then break end
              local b = group[j]
              if not b.del and not a.del and b.qs < a.qe - eps and b.qe > a.qs + eps then
                local one = a.m ~= b.m                      -- exactly one of them was edited
                local victim, del = a, false
                if mode == "later" then
                  victim = b
                elseif mode == "moved" and one then
                  victim = a.m and a or b
                elseif mode == "stationary" and one then
                  victim = a.m and b or a
                elseif mode == "delstat" and one then victim, del = (a.m and b or a), true end
                if del then
                  victim.del = true
                elseif victim == a then
                  a.qe = b.qs
                  if a.qe - a.qs < eps then a.del = true end
                else
                  b.qs = a.qe
                  if b.qe - b.qs < eps then b.del = true end
                end
                victim.changed, changed = true, true
              end
            end
          end
        end
        if not changed then break end
      end
      for _, e in ipairs(group) do
        if e.changed then
          plan = plan or {}
          plan[e.n] = e.del and "del" or { qs = e.qs, qe = e.qe }
        end
      end
    end
  end
  end
  return plan
end
-- a drag's plan: the dragged notes are the moved ones (copies of ctrl+drag stay where the notes were)
function PR.overlap_plan(gesture, extra)
  local list = {}
  for _, n in ipairs(PR.notes) do list[#list + 1] = n end
  for _, o in ipairs(extra or {}) do list[#list + 1] = o end
  -- "earlier, except singular": dragging notes' ends to the right, the later notes give way instead
  local mode = cfg.overlap
  if mode == "earlier_x" then
    mode = (gesture.kind == "right" or gesture.kind == "grow" or gesture.kind == "stretch_r") and "stationary" or "earlier"
  end
  return PR.overlap_resolve(list, function(n) return gesture.orig[n] ~= nil end, 1e-6, mode)
end
-- after any edit (PR.commit): what still overlaps in a take is resolved (the selected notes = the moved)
function PR.resolve_take_overlaps(tk)
  if not (tk and r.ValidatePtr2(0, tk, "MediaItem_Take*")) then return end
  local _, note_count = r.MIDI_CountEvts(tk)
  -- (the usual case, nothing overlapping, is seen in one pass: notes in order of their starts, none
  -- starting before the earlier notes of its pitch have ended -- PR.overlap_resolve would change nothing)
  local ends, last_s, apart = {}, -math.huge, true
  for i = 0, note_count - 1 do
    local _, _, _, start_ppq, end_ppq, _, pitch = r.MIDI_GetNote(tk, i)
    local e = ends[pitch]
    if start_ppq < last_s or (e and start_ppq < e - 0.5) then
      apart = false
      break
    end
    last_s, ends[pitch] = start_ppq, e and max(e, end_ppq) or end_ppq
  end
  if apart then return end
  local list = {}
  for i = 0, note_count - 1 do
    local _, sel, _, start_ppq, end_ppq, ch, pitch = r.MIDI_GetNote(tk, i)
    list[#list + 1] = { i = i, sel = sel, qs = start_ppq, qe = end_ppq, ch = ch, pitch = pitch, tk = tk }
  end
  local plan = PR.overlap_resolve(list, function(n) return n.sel end, 0.5)   -- (a one-tick overlap counts)
  if not plan then return end
  local del = {}
  for n, v in pairs(plan) do
    if v == "del" then
      del[#del + 1] = n.i
    else r.MIDI_SetNote(tk, n.i, nil, nil, floor(v.qs + 0.5), floor(v.qe + 0.5), nil, nil, nil, true) end
  end
  table.sort(del, function(x, y) return x > y end)
  for _, i in ipairs(del) do r.MIDI_DeleteNote(tk, i) end
end

-- the time selection = the span of the selected notes and the ones being edited (exact: no grid)
function PR.follow_time(gesture)
  local qa, qb = math.huge, -math.huge
  for _, n in ipairs(PR.notes) do
    if n.sel or (gesture and gesture.orig and gesture.orig[n]) then qa, qb = min(qa, n.qs), max(qb, n.qe) end
  end
  if qb > qa and (math.abs(qa - (Lay.ts or -1)) > 1e-9 or math.abs(qb - (Lay.te or -1)) > 1e-9) then PR.set_time(qa, qb) end
end

-- write a drag to the take. While dragging only a state without overlaps is written (else the notes stay
-- where they were last written - the view shows the drag); final (the release): the overlapped notes are
-- shortened / removed first, copies (ctrl) are made, then the edited notes are written
-- Cuts stay undoable while the moved notes stay selected: what a drag shortened or
-- removed is kept at its full length in PR.cuts, and the next drag of the same selection starts from
-- there -- move back, and the notes are whole again. Another selection (or an undo) ends it.
function PR.sel_sig()
  local keys, takes = {}, { PR.take }
  for _, t in ipairs(PR.multi_takes or {}) do takes[#takes + 1] = t end
  for _, take in ipairs(takes) do
    if take and r.ValidatePtr2(0, take, "MediaItem_Take*") then
      local _, nn = r.MIDI_CountEvts(take)
      for i = 0, nn - 1 do
        local _, sel, _, start_ppq, end_ppq, ch, pitch = r.MIDI_GetNote(take, i)
        if sel then keys[#keys + 1] = table.concat({ tostring(take), ch, pitch, floor(start_ppq + 0.5), floor(end_ppq + 0.5) }, ":") end
      end
    end
  end
  table.sort(keys)
  return table.concat(keys, "|")
end
-- at a drag's press: the cut notes back to their full length (in memory: the release writes them),
-- the removed ones back as notes to be inserted (n.copy)
function PR.cuts_apply(gesture)
  local cuts_state = PR.cuts
  if not cuts_state or cuts_state.take ~= PR.take or cuts_state.sig ~= PR.sel_sig() then
    PR.cuts = nil
    return
  end
  local used = {}
  for _, rec in ipairs(cuts_state.recs) do
    if rec.s then
      for _, n in ipairs(PR.notes) do
        if not used[n] and (n.tk or PR.take) == rec.tk and n.ch == rec.ch and n.pitch == rec.pitch
          and floor(n.s + 0.5) == rec.s and floor(n.e + 0.5) == rec.e then
          used[n] = true
          n.qs, n.qe = rec.full[1], rec.full[2]
          if gesture.orig[n] then
            gesture.orig[n].qs, gesture.orig[n].qe = rec.full[1], rec.full[2]
          else
            gesture.restore = gesture.restore or {}
            gesture.restore[n] = true
          end
          break
        end
      end
    else
      local g = { copy = true, ghost = true, tk = rec.tk ~= PR.take and rec.tk or nil, ch = rec.ch, pitch = rec.pitch,
        vel = rec.vel, mute = rec.mute, qs = rec.full[1], qe = rec.full[2] }
      PR.notes[#PR.notes + 1] = g
      gesture.ghosts = gesture.ghosts or {}
      gesture.ghosts[#gesture.ghosts + 1] = g
    end
  end
  gesture.cuts_applied = true
end
-- at the release: what this drag cut (full length, and where it ends up in ticks; nil: removed)
function PR.cuts_record(plan)
  local recs = {}
  for n, v in pairs(plan or {}) do
    if not n.copy or n.ghost then
      local rec = { tk = n.tk or PR.take, ch = n.ch, pitch = n.pitch, vel = n.vel, mute = n.mute, full = { n.qs, n.qe } }
      if v ~= "del" then rec.s, rec.e = PR.ppq_on(n, v.qs), PR.ppq_on(n, v.qe) end
      if v == "del" or abs(v.qs - n.qs) > 1e-9 or abs(v.qe - n.qe) > 1e-9 then recs[#recs + 1] = rec end
    end
  end
  PR.cuts = #recs > 0 and { take = PR.take, recs = recs } or nil
end

function PR.flush_drag(gesture, final, copies)
  gesture.dirty, gesture.wt = false, r.time_precise()
  if not (PR.take and r.ValidatePtr2(0, PR.take, "MediaItem_Take*")) then return end
  local plan = PR.overlap_plan(gesture, copies)
  -- (restored notes are only written at the release)
  if (plan or gesture.cuts_applied) and not final then
    gesture.dirty = true
    return
  end
  local grow = {}
  if final then
    PR.cuts_record(plan)
    -- restored notes (REAPER has them cut): written last, once the moved notes are where they go -- grown
    -- any earlier, a note of their pitch could still be in the way, and REAPER would pair the two anew
    for n in pairs(gesture.restore or {}) do
      local v = plan and plan[n]
      if v ~= "del" then
        grow[#grow + 1] = { n = n, tk = n.tk or PR.take, s = floor(n.s + 0.5), e = floor(n.e + 0.5),
          qs = v and v.qs or n.qs, qe = v and v.qe or n.qe }
        if plan then plan[n] = nil end
      end
    end
    if plan and not next(plan) then plan = nil end
    if gesture.ghosts then
      copies = copies or {}
      for _, ghost in ipairs(gesture.ghosts) do copies[#copies + 1] = ghost end
    end
  end
  r.PreventUIRefresh(1)
  for o, v in pairs(plan or {}) do
    if o.copy and type(v) == "table" then o.qs, o.qe = v.qs, v.qe end
  end
  -- (MPE: a copy's expression read before its note's own goes with the note -- PR.mpe_carry)
  for _, o in ipairs(copies or {}) do
    if o.src then o.expr = PR.mpe_expr(o.src) end
  end
  if not PR.write_safe(plan, gesture.orig, copies) then
    gesture.dirty = true
    PR.cuts = nil
    r.PreventUIRefresh(-1)
    return false
  end
  for _, grown in ipairs(grow) do
    local _, note_count = r.MIDI_CountEvts(grown.tk)
    for i = 0, note_count - 1 do
      local _, _, _, start_ppq, end_ppq, ch, pitch = r.MIDI_GetNote(grown.tk, i)
      if ch == grown.n.ch and pitch == grown.n.pitch and floor(start_ppq + 0.5) == grown.s and floor(end_ppq + 0.5) == grown.e then
        r.MIDI_SetNote(grown.tk, i, nil, nil, PR.ppq_on(grown.n, grown.qs), PR.ppq_on(grown.n, grown.qe), nil, nil, nil, true)
        break
      end
    end
  end
  for _, copy in ipairs(copies or {}) do
    if not (plan and plan[copy] == "del") then
      -- (MPE: a copy of a note on a channel of its own -- the note may still overlap it -- with its expression)
      if copy.expr then copy.ch = PR.mpe_channel(copy.qs, copy.qe) end
      PR.insert_midi_note(copy.tk or PR.take, false, copy.mute, PR.ppq_on(copy, copy.qs), PR.ppq_on(copy, copy.qe), copy.ch, copy.pitch, copy.vel, true)
      if copy.expr then PR.mpe_put(copy.tk or PR.take, copy.ch, copy.qs, copy.expr) end
    end
  end
  r.PreventUIRefresh(-1)
  return true
end

-- A note's identity as REAPER holds it: its start in ticks, and everything else in one integer (channel
-- under 16, pitch and velocity under 128), so two identities are equal exactly when every field is.
function PR.note_event_key(ch, pitch, s, e, vel, sel, mute)
  return floor(s + 0.5), (((floor(e + 0.5) * 16 + ch) * 128 + pitch) * 128 + vel) * 4 + (sel and 2 or 0) + (mute and 1 or 0)
end

-- The notes of a take by identity, to find them again after a write moved the indices; equal notes
-- are handed out in their order (PR.index_take)
function PR.note_index(tk)
  local by = {}
  local _, count = r.MIDI_CountEvts(tk)
  for i = 0, count - 1 do
    local _, sel, mute, start_ppq, end_ppq, ch, pitch, vel = r.MIDI_GetNote(tk, i)
    local at, key = PR.note_event_key(ch, pitch, start_ppq, end_ppq, vel, sel, mute)
    local keys = by[at]
    if not keys then
      keys = {}
      by[at] = keys
    end
    local have = keys[key]
    if have == nil then
      keys[key] = i
    elseif type(have) == "table" then
      have[#have + 1] = i
    else keys[key] = { have, i } end
  end
  return by
end
function PR.index_take(by, at, key)
  local keys = by[at]
  local have = keys and keys[key]
  if type(have) == "table" then
    local i = table.remove(have, 1)
    if #have == 0 then keys[key] = nil end
    return i
  end
  if have ~= nil then keys[key] = nil end
  return have
end

-- A note index is only a position in REAPER's current sorted list. Keep the last
-- written note in project time so an item-boundary change or a sort cannot make
-- an old index point at an unrelated note.
function PR.locate_written_note(n)
  local tk, w = n.tk or PR.take, n.written
  if not (tk and w) then return false end
  local w_at, w_key = PR.note_event_key(w.ch, w.pitch, PR.ppq_on(n, w.qs), PR.ppq_on(n, w.qe),
    w.vel, w.sel, w.mute)
  local function matches(i)
    if i == nil then return false end
    local ok, sel, mute, start_ppq, end_ppq, ch, pitch, vel = r.MIDI_GetNote(tk, i)
    if not ok then return false end
    local at, key = PR.note_event_key(ch, pitch, start_ppq, end_ppq, vel, sel, mute)
    return at == w_at and key == w_key
  end
  if matches(n.i) then return true end
  local _, count = r.MIDI_CountEvts(tk)
  local found
  for i = 0, count - 1 do
    if matches(i) then
      if found then return false end -- two indistinguishable notes: never guess
      found = i
    end
  end
  if found then
    n.i = found
    return true
  end
  return false
end

-- Rebuild note indices after a safe write. Pitch edits replace MIDI events, which can shift every
-- later index; keeping the old indices makes the next live-drag flush edit a different note.
function PR.refresh_note_indices(takes)
  local index = {}
  for _, take in ipairs(takes) do index[take] = PR.note_index(take) end
  local keep = {}
  for _, n in ipairs(PR.notes) do
    local tk = n.tk or PR.take
    local by = index[tk]
    if not by then
      keep[#keep + 1] = n
    else
      local i = PR.index_take(by, PR.note_event_key(n.ch, n.pitch, PR.ppq_on(n, n.qs), PR.ppq_on(n, n.qe), n.vel, n.sel, n.mute))
      if i then
        local _, sel, mute, start_ppq, end_ppq, ch, pitch, vel = r.MIDI_GetNote(tk, i)
        n.i, n.sel, n.mute, n.s, n.e, n.ch, n.pitch, n.vel = i, sel, mute, start_ppq, end_ppq, ch, pitch, vel
        n.qs, n.qe = r.MIDI_GetProjQNFromPPQPos(tk, start_ppq), r.MIDI_GetProjQNFromPPQPos(tk, end_ppq)
        n.written = PR.note_written(n)
        keep[#keep + 1] = n
      else
        -- A removed note must never keep an index that may now belong to another note.
        n.i = nil
      end
    end
  end
  PR.notes = keep
end

-- write edited notes (moved: { [note] = its old values, or true }: their n.qs / qe / pitch / vel go to the
-- take) and what gives way to them (plan, from PR.overlap_resolve) in an order in which two notes of one
-- pitch never overlap on the way - REAPER pairs a pitch's note-ons and -offs up anew when they do, and the
-- notes then merge into one, take each other's ends or vanish: 1) the notes that give way, shortened (the
-- ones that go are parked far away), 2) the edited notes - in the direction they moved, so they don't run
-- into each other either, 3) the parked ones are deleted
function PR.write_safe(plan, moved, extra)
  local tracked = {}
  for n in pairs(moved) do tracked[n] = true end
  for n in pairs(plan or {}) do
    if not moved[n] and not n.copy then tracked[n] = true end
  end
  for n in pairs(tracked) do
    if not PR.locate_written_note(n) then return false end
  end
  for n, v in pairs(plan or {}) do
    if not moved[n] and not n.copy and type(v) == "table"
      and (PR.ppq_on(n, v.qs) < 0 or PR.ppq_on(n, v.qe) < 0) then
      return false -- MIDI_SetNote would silently ignore the negative edge.
    end
  end
  -- MIDI_SetNote ignores a negative start position. For a note left of the
  -- item's playable edge, replace its MIDI event instead of moving the item.
  -- Keep the original source while crossing that edge so a rejected insert
  -- cannot remove the note or change another one.
  local snapshots
  for n in pairs(moved) do
    local v = plan and plan[n]
    local start_qs = type(v) == "table" and v.qs or n.qs
    if PR.ppq_on(n, start_qs) < 0 then
      snapshots = {}
      local affected = {}
      for o in pairs(tracked) do affected[o.tk or PR.take] = true end
      for _, o in ipairs(extra or {}) do affected[o.tk or PR.take] = true end
      for tk in pairs(affected) do
        local ok, data = r.MIDI_GetAllEvts(tk)
        if not ok then return false end
        snapshots[tk] = data
      end
      break
    end
  end
  local function abort()
    for tk, data in pairs(snapshots or {}) do
      r.MIDI_SetAllEvts(tk, data)
      r.MIDI_Sort(tk)
    end
    return false
  end
  -- (the edited notes as they are in the take right now - a drag writes them on the way, so their old
  -- values needn't be what is there; found again by this after the deletions and the sort)
  local now_key = {}
  for n in pairs(moved) do
    local tk = n.tk or PR.take
    local ok, sel, mute, start_ppq, end_ppq, ch, pitch, vel = r.MIDI_GetNote(tk, n.i)
    if ok then
      local at, key = PR.note_event_key(ch, pitch, start_ppq, end_ppq, vel, sel, mute)
      now_key[n] = { tk = tk, at = at, key = key }
    end
  end
  local takes, tkset = {}, {}
  local function use(tk)
    if not tkset[tk] then
      tkset[tk] = true
      takes[#takes + 1] = tk
    end
  end
  -- 1) what gives way: shortened (their starts stay: the notes keep their order) or deleted, then sorted
  local del = {}
  for note, v in pairs(plan or {}) do
    if not moved[note] and not note.copy then
      local tk = note.tk or PR.take
      use(tk)
      if v == "del" then
        del[#del + 1] = note
      else
        r.MIDI_SetNote(tk, note.i, nil, nil, PR.ppq_on(note, v.qs), PR.ppq_on(note, v.qe), nil, nil, nil, true)
        note.qs, note.qe = v.qs, v.qe
      end
    end
  end
  table.sort(del, function(x, y)
    if (x.tk or PR.take) ~= (y.tk or PR.take) then return tostring(x.tk or PR.take) < tostring(y.tk or PR.take) end
    return x.i > y.i
  end)
  for _, o in ipairs(del) do r.MIDI_DeleteNote(o.tk or PR.take, o.i) end
  for n in pairs(moved) do use(n.tk or PR.take) end
  for _, take in ipairs(takes) do r.MIDI_Sort(take) end
  -- 2) the edited notes, found again by what they were (the deletions moved the indices)
  local where = {}
  for _, take in ipairs(takes) do where[take] = PR.note_index(take) end
  local list, shift = {}, 0
  for n, old in pairs(moved) do
    local old_note = type(old) == "table" and old or {}
    local saved = now_key[n]
    local index = saved and where[saved.tk] and PR.index_take(where[saved.tk], saved.at, saved.key)
    if index ~= nil then
      n.i = index
      list[#list + 1] = n
      if old_note.qs then shift = shift + (n.qs - old_note.qs) end
    end
  end
  -- (in the direction they moved, so they don't run into each other on the way)
  table.sort(list, function(x, y)
    if shift > 0 then return x.qs > y.qs end
    return x.qs < y.qs
  end)
  -- (a note that changes pitch is taken out and inserted anew where it goes: REAPER pairs a pitch change up
  -- at once, before the new position - with a note of that pitch where it was, the two merge / vanish)
  local gone, anew = {}, {}
  for _, n in ipairs(list) do
    local v = plan and plan[n]
    if v == "del" then
      gone[#gone + 1] = n
    else
      if type(v) == "table" then n.qs, n.qe = v.qs, v.qe end
      local tk = n.tk or PR.take
      local _, sel, mute, _, _, ch, pitch = r.MIDI_GetNote(tk, n.i)
      if pitch ~= n.pitch or PR.ppq_on(n, n.qs) < 0 then
        gone[#gone + 1] = n
        anew[#anew + 1] = { tk = tk, sel = sel, mute = mute, ch = ch, n = n }
      else
        r.MIDI_SetNote(tk, n.i, nil, nil, PR.ppq_on(n, n.qs), PR.ppq_on(n, n.qe), nil, nil, n.vel, true)
      end
    end
  end
  table.sort(gone, function(x, y) return x.i > y.i end)
  for _, n in ipairs(gone) do r.MIDI_DeleteNote(n.tk or PR.take, n.i) end
  for _, a in ipairs(anew) do
    local n = a.n
    if PR.insert_midi_note(a.tk, a.sel, a.mute, PR.ppq_on(n, n.qs), PR.ppq_on(n, n.qe), a.ch, n.pitch, n.vel, true) == false then
      return abort()
    end
  end
  for _, take in ipairs(takes) do r.MIDI_Sort(take) end
  if snapshots then
    for n in pairs(moved) do
      if PR.ppq_on(n, n.qs) < 0 and not (plan and plan[n] == "del") then
        local tk = n.tk or PR.take
        local w_at, w_key = PR.note_event_key(n.ch, n.pitch, PR.ppq_on(n, n.qs), PR.ppq_on(n, n.qe),
          n.vel, n.sel, n.mute)
        local found = false
        local _, count = r.MIDI_CountEvts(tk)
        for i = 0, count - 1 do
          local ok, sel, mute, start_ppq, end_ppq, ch, pitch, vel = r.MIDI_GetNote(tk, i)
          local at, key
          if ok then at, key = PR.note_event_key(ch, pitch, start_ppq, end_ppq, vel, sel, mute) end
          if at == w_at and key == w_key then
            found = true
            break
          end
        end
        if not found then return abort() end
      end
    end
  end
  -- (MPE: each moved note's expression with it; its old place still in n.s until the indices are read)
  local moves = {}
  for n in pairs(moved) do
    if not (plan and plan[n] == "del") then moves[n] = PR.ppq_on(n, n.qs) end
  end
  PR.mpe_carry(moves)
  PR.refresh_note_indices(takes)
  return true
end

-- an edit of notes (quantize, nudge, transpose, ...): edits[note] = its new { qs, qe, pitch, vel } (left out:
-- unchanged), written the safe way - what it overlaps gives way first (cfg.overlap), as after a drag
function PR.write_edits(edits, extra, mode)
  local moved = {}
  for n, edit in pairs(edits) do
    moved[n] = { qs = n.qs, qe = n.qe, pitch = n.pitch, vel = n.vel }
    n.qs, n.qe, n.pitch, n.vel = edit.qs or n.qs, edit.qe or n.qe, edit.pitch or n.pitch, edit.vel or n.vel
  end
  if not next(moved) then return end
  local list = {}
  for _, n in ipairs(PR.notes) do list[#list + 1] = n end
  for _, n in ipairs(extra or {}) do list[#list + 1] = n end
  local plan = PR.overlap_resolve(list, function(n) return moved[n] ~= nil end, 1e-6, mode)
  for n, v in pairs(plan or {}) do
    if n.copy and type(v) == "table" then n.qs, n.qe = v.qs, v.qe end
  end
  if not PR.write_safe(plan, moved, extra) then
    for n, old in pairs(moved) do n.qs, n.qe, n.pitch, n.vel = old.qs, old.qe, old.pitch, old.vel end
    return false
  end
  for _, n in ipairs(extra or {}) do
    if not (plan and plan[n] == "del") then
      PR.insert_midi_note(n.tk or PR.take, n.sel or false, n.mute or false,
        PR.ppq_on(n, n.qs), PR.ppq_on(n, n.qe), n.ch, n.pitch, n.vel, true)
    end
  end
  return true
end

-- the notes in time order (shown ones)
function PR.time_order()
  local visible = {}
  for _, n in ipairs(PR.notes) do
    if not n.hidden then visible[#visible + 1] = n end
  end
  table.sort(visible, function(a, b)
    if abs(a.qs - b.qs) > 1e-9 then return a.qs < b.qs end
    return a.pitch < b.pitch
  end)
  return visible
end

-- select the next / previous note in time (add: keep the selection)
function PR.select_step(dir, add)
  local ordered = PR.time_order()
  if #ordered == 0 then return end
  local sel = PR.sel_notes()
  local pick
  if #sel == 0 then
    pick = dir > 0 and ordered[1] or ordered[#ordered]
  else
    local ref = sel[1]
    for _, n in ipairs(sel) do
      if (dir > 0 and n.qs > ref.qs) or (dir < 0 and n.qs < ref.qs) then ref = n end
    end
    local index
    for i, n in ipairs(ordered) do
      if n == ref then index = i end
    end
    pick = index and ordered[clamp(index + dir, 1, #ordered)]
  end
  if not pick then return end
  local list = add and sel or {}
  list[#list + 1] = pick
  PR.select_only(list)
  PR.play_sel({ pick })
end

-- select the nearest note with a higher / lower pitch (same pitch: the next / previous one of it)
function PR.select_pitch(dir, add, same)
  local sel = PR.sel_notes()
  local ref = sel[#sel]
  if not ref then
    PR.select_step(1, false)
    return
  end
  local best, bd
  for _, n in ipairs(PR.notes) do
    if not n.hidden and n ~= ref then
      local ok
      if same then
        ok = n.pitch == ref.pitch and (dir > 0 and n.qs > ref.qs + 1e-9 or dir < 0 and n.qs < ref.qs - 1e-9)
      else ok = (dir > 0 and n.pitch > ref.pitch) or (dir < 0 and n.pitch < ref.pitch) end
      if ok then
        local d = same and abs(n.qs - ref.qs) or (abs(n.pitch - ref.pitch) * 100 + abs(n.qs - ref.qs))
        if not bd or d < bd then best, bd = n, d end
      end
    end
  end
  if not best then return end
  local list = add and sel or {}
  list[#list + 1] = best
  PR.select_only(list)
  PR.play_sel({ best })
end

function PR.lengthen(dq)
  local sel = PR.sel_notes()
  if #sel == 0 then return end
  local edits = {}
  for _, n in ipairs(sel) do edits[n] = { qe = max(n.qs + 1 / 64, n.qe + dq) } end
  PR.write_edits(edits)
  PR.commit(dq > 0 and "lengthen notes" or "shorten notes")
end

function PR.vel_step(delta)
  local sel = PR.sel_notes()
  if #sel == 0 then return end
  for _, n in ipairs(sel) do
    r.MIDI_SetNote((n.tk or PR.take), n.i, nil, nil, nil, nil, nil, nil, clamp(n.vel + delta, 1, 127), true)
  end
  PR.commit("note velocity")
end

-- Keep the whole adjustable chop in one undo step.
function PR.chop_begin()
  if PR.chop then return end      -- (the key repeating while held: still the same chop)
  local sel = PR.sel_notes()
  if #sel == 0 then return end
  -- Start at the grid, which is where an even split belongs: the note is cut at
  -- the grid lines inside it. Up / Down and the drag then add or take away one
  -- part from that count -- three where the grid gave two or four, for triplets
  -- and the other odd divisions.
  local chop_state = { orig = {}, made = {}, n = nil, started = r.time_precise() }
  for _, n in ipairs(sel) do
    local tk = n.tk or PR.take
    chop_state.orig[#chop_state.orig + 1] = { tk = tk, qs = n.qs, qe = n.qe, ch = n.ch, pitch = n.pitch, vel = n.vel, mute = n.mute }
    chop_state.made[#chop_state.made + 1] = { tk = tk, ch = n.ch, pitch = n.pitch, sp = n.s, ep = n.e,
      vel = n.vel, mute = n.mute }
  end
  PR.chop = chop_state
  PR.chop_apply(chop_state)
  -- nothing inside the note to cut at (it is shorter than the grid): halve it,
  -- so the shortcut always does something and Up / Down starts from two
  if (chop_state.parts or 1) < 2 then
    chop_state.n = 2
    PR.chop_apply(chop_state)
  end
end
-- the parts of a note: at the grid lines inside it, or c.n equal parts
function PR.chop_parts(chop, note)
  local cuts = { note.qs }
  if chop.n then
    for k = 1, chop.n - 1 do cuts[#cuts + 1] = note.qs + (note.qe - note.qs) * k / chop.n end
  else
    local grid = PR.grid_qn()
    local q = (floor(note.qs / grid + 1e-6) + 1) * grid
    while q < note.qe - 1e-6 do
      cuts[#cuts + 1] = q
      q = q + grid
    end
  end
  cuts[#cuts + 1] = note.qe
  return cuts
end
function PR.chop_apply(chop)
  r.PreventUIRefresh(1)
  -- what the last step made goes (the first time: the notes themselves), then the new parts
  local want = {}
  for _, m in ipairs(chop.made) do
    local key = PR.sel_note_key(m.tk, m.mute, m.sp, m.ep, m.ch, m.pitch, m.vel)
    want[key] = (want[key] or 0) + 1
  end
  local takes = {}
  for _, o in ipairs(chop.orig) do takes[o.tk] = true end
  for take in pairs(takes) do
    local _, note_count = r.MIDI_CountEvts(take)
    for i = note_count - 1, 0, -1 do
      local ok, sel, mute, start_ppq, end_ppq, ch, pitch, vel = r.MIDI_GetNote(take, i)
      if ok and sel then
        local key = PR.sel_note_key(take, mute, start_ppq, end_ppq, ch, pitch, vel)
        if (want[key] or 0) > 0 then
          r.MIDI_DeleteNote(take, i)
          want[key] = want[key] - 1
        end
      end
    end
  end
  chop.made = {}
  local parts = 0
  for _, orig_note in ipairs(chop.orig) do
    local cuts = PR.chop_parts(chop, orig_note)
    parts = max(parts, #cuts - 1)
    for k = 1, #cuts - 1 do
      local start_ppq = floor(r.MIDI_GetPPQPosFromProjQN(orig_note.tk, cuts[k]) + 0.5)
      local ep = floor(r.MIDI_GetPPQPosFromProjQN(orig_note.tk, cuts[k + 1]) + 0.5)
      if ep > start_ppq then
        PR.insert_midi_note(orig_note.tk, true, orig_note.mute or false, start_ppq, ep, orig_note.ch, orig_note.pitch, orig_note.vel, true)
        chop.made[#chop.made + 1] = { tk = orig_note.tk, ch = orig_note.ch, pitch = orig_note.pitch, sp = start_ppq, ep = ep,
          vel = orig_note.vel, mute = orig_note.mute }
      end
    end
  end
  for take in pairs(takes) do r.MIDI_Sort(take) end
  r.PreventUIRefresh(-1)
  chop.parts = parts
  PR.hash = nil
  PR.load(true)
  PR.bind_note = chop.n and ("Chop: " .. chop.n .. " parts") or "Chop: at the grid"
end
function PR.chop_step(dir, double)
  local chop_state = PR.chop
  if not chop_state then return end
  local n = chop_state.n or chop_state.parts or 1
  if double then n = dir > 0 and n * 2 or max(1, floor(n / 2)) else n = max(1, n + dir) end
  n = min(n, 128)
  if n == chop_state.n then return end
  chop_state.n = n
  PR.chop_apply(chop_state)
  Bind.last = { t = r.time_precise(), text = PR.bind_note }
end
function PR.chop_end()
  if PR.chop then
    PR.chop = nil
    PR.commit("chop notes")
  end
end

function PR.split_shortcut()
  if #PR.sel_notes() > 0 then PR.chop_begin() else PR.split() end
end

-- Build all pieces before writing. A single safe write keeps note indices
-- stable when several cuts affect the same pitch or multiple takes.
function PR.split_notes(list, cuts_for_note)
  local edits, extra = {}, {}
  for _, n in ipairs(list) do
    if not n.hidden then
      local cuts = {}
      for _, q in ipairs(cuts_for_note(n)) do
        if q > n.qs + 1e-6 and q < n.qe - 1e-6 then cuts[#cuts + 1] = q end
      end
      table.sort(cuts)
      local unique = {}
      for _, cut in ipairs(cuts) do
        if #unique == 0 or cut - unique[#unique] > 1e-6 then unique[#unique + 1] = cut end
      end
      if #unique > 0 then
        edits[n] = { qe = unique[1] }
        for i, q in ipairs(unique) do
          extra[#extra + 1] = { tk = n.tk, qs = q, qe = unique[i + 1] or n.qe, ch = n.ch, pitch = n.pitch,
            vel = n.vel, sel = n.sel, mute = n.mute, copy = true }
        end
      end
    end
  end
  if not next(edits) then return false end
  PR.write_edits(edits, extra)
  PR.commit("split notes")
  return true
end

function PR.split_at(q, list)
  return PR.split_notes(list or PR.notes, function() return { q } end)
end

-- Ctrl+E: chop selected notes on grid; with a separate time selection split
-- at its edges; without either, split notes crossing the edit cursor.
function PR.split()
  local sel = PR.sel_notes()
  local list = #sel > 0 and sel or PR.notes
  local ts, te = PR.time_now()
  local span_a, span_b = math.huge, -math.huge
  for _, n in ipairs(sel) do span_a, span_b = min(span_a, n.qs), max(span_b, n.qe) end
  local time_range = ts and te and te > ts + 1e-6
    and (#sel == 0 or abs(ts - span_a) > 1e-6 or abs(te - span_b) > 1e-6)
  if time_range then
    PR.split_notes(list, function() return { ts, te } end)
  elseif #sel > 0 then
    local grid = PR.grid_qn()
    PR.split_notes(sel, function(n)
      local cuts, q = {}, (floor(n.qs / grid + 1e-6) + 1) * grid
      while q < n.qe - 1e-6 and #cuts < 128 do
        cuts[#cuts + 1] = q
        q = q + grid
      end
      return cuts
    end)
  else
    PR.split_at(r.TimeMap2_timeToQN(0, r.GetCursorPosition()), list)
  end
end

-- join: the selected notes of each pitch become one note, from the first start to the last end
function PR.join()
  local by = {}
  for _, n in ipairs(PR.sel_notes()) do
    local k = tostring(n.tk or PR.take) .. ":" .. n.ch .. ":" .. n.pitch -- keep MIDI channels distinct
    by[k] = by[k] or {}
    table.insert(by[k], n)
  end
  local del, groups = {}, {}
  for _, list in pairs(by) do
    if #list > 1 then
      table.sort(list, function(a, b) return a.qs < b.qs end)
      local e = list[1].qe
      for i = 2, #list do
        e = max(e, list[i].qe)
        del[#del + 1] = list[i]
      end
      groups[#groups + 1] = { tk = list[1].tk or PR.take, ch = list[1].ch, pitch = list[1].pitch, qs = list[1].qs, qe = e }
    end
  end
  if #groups > 0 then
    -- Delete the joined-away notes before extending their survivor; otherwise the temporary overlap can
    -- make REAPER pair the same-pitch note events together before the deletion reaches MIDI_Sort.
    PR.delete_notes(del, true)
    for _, tk in pairs(PR.sel_takes()) do
      if r.ValidatePtr2(0, tk, "MediaItem_Take*") then r.MIDI_Sort(tk) end
    end
    PR.load(true)
    local edits = {}
    for _, group in ipairs(groups) do
      for _, n in ipairs(PR.notes) do
        if (n.tk or PR.take) == group.tk and n.sel and n.ch == group.ch and n.pitch == group.pitch and abs(n.qs - group.qs) < 1e-6 then
          edits[n] = { qe = group.qe }
          break
        end
      end
    end
    PR.write_edits(edits)
    PR.commit("join notes")
  end
end

-- reverse : the selected notes mirrored in their time span
function PR.reverse()
  local sel = PR.sel_notes()
  if #sel == 0 then return end
  local a, b = math.huge, -math.huge
  for _, n in ipairs(sel) do a, b = min(a, n.qs), max(b, n.qe) end
  local edits = {}
  for _, n in ipairs(sel) do edits[n] = { qs = a + b - n.qe, qe = a + b - n.qs } end
  PR.write_edits(edits)
  PR.commit("reverse notes")
end

-- Time Warp: the selected notes' starts (and ends) are mapped through a speed curve; the span's two
-- boundaries stay fixed. Slow start packs the early notes and spreads the late ones, Fast start the
-- opposite, S-curve both ends close and the middle wide; Amount blends from the original timing (0 %)
-- to the whole curve (100 %). It applies live: changing Amount, the curve or the
-- ends warps the notes at once (one undo step per change), always from the timing the notes had when
-- the session began -- so Amount 30 and then 60 is a warp of 60 %, not 30 % and then 60 % more. A new
-- session (Apply Time Warp, another selection, an undo) starts from the notes as they are.
function PR.warp_apply(fresh)
  local list = PR.sel_notes()
  if #list < 2 then
    status = "Select at least two notes to change their spacing"
    return false
  end
  -- (a note by its start, not its end: written, a warped note that overlaps the next of its pitch is
  -- trimmed, and by its end the session lost it -- every change then warped the warped notes again)
  local function key(n) return table.concat({ tostring(n.tk or PR.take), n.ch, n.pitch, floor(n.s + 0.5) }, ":") end
  local wp, orig = not fresh and PR.wp, {}
  if wp then
    for _, n in ipairs(list) do
      orig[n] = wp[key(n)]
      if not orig[n] then
        wp = nil
        break
      end
    end
  end
  if not wp then
    if cfg.warp_amount <= 0 then
      status = "Increase Time Warp Amount above 0 %"
      return false
    end
    for _, n in ipairs(list) do orig[n] = { qs = n.qs, qe = n.qe } end
  end
  local a, b = math.huge, -math.huge
  for _, n in ipairs(list) do a, b = min(a, orig[n].qs), max(b, orig[n].qe) end
  if b <= a + 1e-6 then return false end
  local amount = clamp(cfg.warp_amount / 100, 0, 1)
  local function warp(q)
    local t = clamp((q - a) / (b - a), 0, 1)
    local curve
    if cfg.warp_curve == "ease_out" then
      curve = 1 - (1 - t) ^ 2
    elseif cfg.warp_curve == "scurve" then
      curve = t * t * (3 - 2 * t)
    else curve = t * t end
    return a + (b - a) * (t + (curve - t) * amount)
  end
  local edits, session = {}, {}
  for _, n in ipairs(list) do
    local orig_note = orig[n]
    local qs = warp(orig_note.qs)
    local qe = cfg.warp_ends and warp(orig_note.qe) or qs + (orig_note.qe - orig_note.qs)
    -- Keep a valid note even when a tight curve maps its ends to one PPQ tick.
    qe = max(qe, qs + 1 / 960)
    if abs(qs - n.qs) > 1e-6 or abs(qe - n.qe) > 1e-6 then edits[n] = { qs = qs, qe = qe } end
    session[table.concat({ tostring(n.tk or PR.take), n.ch, n.pitch, PR.ppq_on(n, qs) }, ":")] = orig_note
  end
  if next(edits) and not PR.write_edits(edits) then
    PR.load(true)
    PR.wp = nil
    return false
  end
  PR.wp = session
  return next(edits) ~= nil
end
-- "Apply Time Warp" and the menu entry: warp what is there now (a new session)
function PR.warp_notes()
  if PR.warp_apply(true) then PR.commit("time warp") end
end
-- a change of Amount / the curve / the ends: applied while it is dragged (a few times a second), and
-- committed as one undo step when it is let go
function PR.warp_changed()
  PR.warp_req = PR.warp_req or {}
  PR.warp_req.dirty = true
end
function PR.warp_tick()
  local w = PR.warp_req
  if not w then return end
  local now = r.time_precise()
  if active and active.id == "tramount" then
    if w.dirty and now - (w.t or 0) > 0.12 then w.dirty, w.t, w.moved = false, now, PR.warp_apply(false) or w.moved end
    return
  end
  PR.warp_req = nil
  if PR.warp_apply(false) or w.moved then PR.commit("time warp") end
end

function PR.arpeggiate()
  local sel = PR.sel_notes()
  if #sel == 0 then return end
  local groups, pending = {}, {}
  for _, n in ipairs(sel) do
    local tk = n.tk or PR.take
    local key = tostring(tk) .. ":" .. n.ch
    local group = groups[key]
    if not group then
      group = { tk = tk, ch = n.ch, notes = {}, pitches = {} }
      groups[key] = group
    end
    group.notes[#group.notes + 1] = n
    group.pitches[n.pitch] = n
  end
  local rate = clamp(cfg.arp_rate, 1 / 64, 4)
  local steps = clamp(floor(cfg.arp_steps), 1, 16)
  for _, group in pairs(groups) do
    local first, last, pitches = math.huge, -math.huge, {}
    for _, n in ipairs(group.notes) do first, last = min(first, n.qs), max(last, n.qe) end
    for pitch in pairs(group.pitches) do pitches[#pitches + 1] = pitch end
    table.sort(pitches)
    if cfg.arp_style == "down" then
      local reversed = {}
      for i = #pitches, 1, -1 do reversed[#reversed + 1] = pitches[i] end
      pitches = reversed
    elseif cfg.arp_style == "updown" and #pitches > 2 then
      for i = #pitches - 1, 2, -1 do pitches[#pitches + 1] = pitches[i] end
    end
    local count = min(2048, ceil((last - first) / rate - 1e-9))
    for i = 0, count - 1 do
      local source_pitch = pitches[i % #pitches + 1]
      local source = group.pitches[source_pitch]
      local pitch = clamp(source_pitch + (floor(i / #pitches) % steps) * cfg.arp_distance, 0, 127)
      local qs = first + i * rate
      local qe = min(last, qs + rate * cfg.arp_gate / 100)
      if qe > qs + 1 / 960 then
        pending[#pending + 1] = { tk = group.tk, ch = group.ch, pitch = pitch, vel = source.vel,
          mute = source.mute, qs = qs, qe = qe }
      end
    end
  end
  if #pending == 0 then return end
  PR.delete_notes(sel, true)
  for _, n in ipairs(pending) do
    PR.insert_midi_note(n.tk, true, n.mute,
      PR.ppq_on(n, n.qs), PR.ppq_on(n, n.qe),
      n.ch, n.pitch, n.vel, true)
  end
  PR.commit("arpeggiate")
end

-- remove overlaps: a note ends where the next note of its pitch starts
function PR.fix_overlaps()
  local sel = PR.sel_notes()
  local list = #sel > 0 and sel or PR.notes
  local by = {}
  for _, n in ipairs(PR.notes) do
    local k = tostring(n.tk or PR.take) .. ":" .. n.pitch   -- (any channel, one item)
    by[k] = by[k] or {}
    table.insert(by[k], n)
  end
  local mine = {}
  for _, n in ipairs(list) do mine[n] = true end
  local edits = {}
  for _, notes in pairs(by) do
    table.sort(notes, function(a, b) return a.qs < b.qs end)
    for i = 1, #notes - 1 do
      local n, nx_ = notes[i], notes[i + 1]
      if mine[n] and n.qe > nx_.qs + 1e-6 and nx_.qs > n.qs + 1e-6 then
        edits[n] = { qe = nx_.qs }
      end
    end
  end
  if next(edits) then
    PR.write_edits(edits, nil, "earlier")
    PR.commit("remove overlaps")
  end
end

-- the chord built on a note: in the scale (when it's on and the note is in it) stacked in its thirds,
-- else the chord type's intervals over a major / dominant shape
function PR.chord_on(pitch)
  local steps = PR.CHORD_STEPS[cfg.chord_type] or PR.CHORD_STEPS[1]
  local sc = PR.scale()
  local iv = (pitch - cfg.root) % 12
  local deg
  for k, v in ipairs(sc) do
    if v == iv then deg = k end
  end
  local out = {}
  if cfg.scale_on and deg and #sc >= 5 then
    for _, k in ipairs(steps) do
      local index = deg - 1 + k
      out[#out + 1] = pitch + (sc[index % #sc + 1] + 12 * floor(index / #sc)) - sc[deg]
    end
  else
    local semis = ({ { 0, 4, 7 }, { 0, 4, 7, 10 }, { 0, 4, 7, 10, 14 }, { 0, 2, 7 }, { 0, 5, 7 }, { 0, 7 } })[cfg.chord_type] or { 0, 4, 7 }
    for _, semi in ipairs(semis) do out[#out + 1] = pitch + semi end
  end
  if cfg.chord_type == 6 then out[#out + 1] = pitch + 12 end
  return out
end

-- chordify: every selected note becomes the chord built on it
function PR.chordify()
  local sel = PR.sel_notes()
  if #sel == 0 then return end
  local have = {}
  for _, n in ipairs(PR.notes) do have[n.ch * 1e6 + n.pitch * 1e3 + floor(n.qs * 64 + 0.5)] = true end
  for _, n in ipairs(sel) do
    for _, chord_pitch in ipairs(PR.chord_on(n.pitch)) do
      local k = n.ch * 1e6 + chord_pitch * 1e3 + floor(n.qs * 64 + 0.5)
      if chord_pitch ~= n.pitch and chord_pitch <= 127 and not have[k] then
        PR.insert_midi_note(n.tk or PR.take, true, n.mute, PR.ppq_on(n, n.qs), PR.ppq_on(n, n.qe), n.ch, chord_pitch, n.vel, true)
        have[k] = true
      end
    end
  end
  PR.commit("chordify")
end

-- the scale chord of a degree (chord panel): play it, or insert it at the edit cursor
function PR.play_degree(deg)
  if deg > #PR.scale() then return end
  local pitches = PR.degree_chord(deg)
  local was = cfg.audition
  cfg.audition = true
  for _, pitch in ipairs(pitches) do PR.audition(pitch, 90) end
  cfg.audition = was
end
function PR.insert_degree(deg)
  if deg > #PR.scale() or not PR.take then return end
  local pitches = PR.degree_chord(deg)
  for _, pitch in ipairs(pitches) do PR.audition(pitch, 90) end
  local at = PR.snap(r.TimeMap2_timeToQN(0, r.GetCursorPosition()), true)
  local e = PR.insert_chord(pitches, at, cfg.chord_len, 100)
  if cfg.chord_advance then r.SetEditCurPos(r.TimeMap2_QNToTime(0, e), false, false) end
end

function PR.grid_mul(factor)
  -- adaptive : ctrl+1 / ctrl+2 make the adaptive grid narrower / wider
  if cfg.grid <= 0 then
    if cfg.grid_adapt == -1 then cfg.grid_adapt = 2 end
    cfg.grid_adapt = clamp((cfg.grid_adapt or 2) + (factor > 1 and 1 or -1), 1, 5)
    save_cfg("grid_adapt")
    local grid = PR.grid_qn()
    PR.bind_note = "Grid: " .. PR.ADAPT_NAMES[cfg.grid_adapt] .. " (" .. (grid >= 4 and (floor(grid / 4 + 0.5) .. " bar") or ("1/" .. floor(4 / grid + 0.5))) .. ")"
    return
  end
  local grid_len = PR.grid_qn()
  if cfg.grid_type == "triplet" then
    grid_len = grid_len * 1.5
  elseif cfg.grid_type == "dotted" then
    grid_len = grid_len / 1.5
  end
  cfg.grid = clamp(grid_len * factor, 1 / 32, 4)
  save_cfg("grid")
end

-- ctrl+5 : adaptive <-> fixed - the fixed grid is the one the adaptive grid shows now
function PR.grid_toggle_adaptive()
  if cfg.grid <= 0 then
    local grid_len = PR.grid_qn()
    if cfg.grid_type == "triplet" then
      grid_len = grid_len * 1.5
    elseif cfg.grid_type == "dotted" then
      grid_len = grid_len / 1.5
    end
    cfg.grid = grid_len
  else
    cfg.grid = 0
  end
  save_cfg("grid")
end

-- fit in time only (X)
function PR.fit_time()
  local is, ie = PR.item_range()
  if ie <= is then return end
  PR.zoom = clamp(Lay.nw / (ie - is) * 0.96, px(4), px(2000))
  PR.qn0 = is - (Lay.nw * 0.02) / PR.zoom
end

function PR.delete_sel()
  local sel, sc = PR.sel_notes(), PR.sel_ccs()
  if #sel > 0 then PR.delete_notes(sel) end
  PR.delete_ccs(sc)
  if #sel > 0 or #sc > 0 then PR.commit("delete") end
end

---------------------------------------------------------------------------
-- Shortcuts: commands can be reassigned from the Keyboard Shortcuts menu.
-- Defaults follow the REAPER MIDI editor keymap this was made with.
-- Keys unused by the piano roll pass through to REAPER (undo, play, save, ...).
---------------------------------------------------------------------------

Bind.ACTIONS = {
  { "Editing" },
  { "delete", "Delete notes / CC points", { "Delete", "Backspace" }, PR.delete_sel },
  { "select_all", "Select all notes", { "Ctrl+A" }, function()
      local all = {}
      for _, n in ipairs(PR.notes) do
        if not n.hidden then all[#all + 1] = n end
      end
      PR.select_only(all)
    end },
  { "close", "Close the piano roll", { "Escape" }, function() PR.close = true end },
  { "deselect", "Deselect", {}, function()
    PR.select_only({})
    PR.select_ccs({})
  end },
  { "duplicate", "Duplicate (after the selection)", { "Ctrl+D" }, function() PR.duplicate() end },
  { "copy", "Copy", { "Ctrl+C" }, function() PR.copy() end },
  { "cut", "Cut", { "Ctrl+X" }, function()
      local sel = PR.sel_notes()
      PR.copy()
      if #sel > 0 then
        PR.delete_notes(sel)
        PR.commit("cut notes")
      end
    end },
  { "paste", "Paste (at the edit cursor)", { "Ctrl+V" }, function() PR.paste() end },
  { "mute", "Mute / unmute notes", { "0", "Alt+M" }, function() PR.toggle_mute() end },
  { "quantize", "Quantize (with the quantize settings)", { "Ctrl+U", "Q" }, function() PR.quantize() end },
  { "quantize_settings", "Quantize settings (+ humanize)", { "Ctrl+Shift+U" }, function() PR.qdlg = {} end },
  { "humanize", "Humanize notes... (like REAPER's)", { "H", "Ctrl+H" }, function() PR.hdlg_open() end },
  { "legato", "Legato", { "Alt+L", "Ctrl+L" }, function() PR.legato() end },
  { "split", "Chop selected notes on the grid (hold Ctrl+E: Up/Down adds or removes a part); otherwise split at the cursor", { "Ctrl+E" }, PR.split_shortcut },
  { "chop", "Chop selected notes on the grid (hold Ctrl+Shift+E: Up/Down adds or removes a part)", { "Ctrl+Shift+E" }, PR.chop_begin },
  { "join", "Join notes (consolidate)", { "Ctrl+J" }, PR.join },
  { "reverse", "Reverse notes", { "R" }, PR.reverse },
  { "overlaps", "Remove overlaps", { "Alt+A" }, PR.fix_overlaps },
  { "Moving" },
  { "up", "Move notes up a semitone", { "Up" }, function() PR.transpose(1) end },
  { "down", "Move notes down a semitone", { "Down" }, function() PR.transpose(-1) end },
  { "oct_up", "Move notes up an octave", { "Shift+Up" }, function() PR.transpose(12) end },
  { "oct_down", "Move notes down an octave", { "Shift+Down" }, function() PR.transpose(-12) end },
  { "left", "Move notes left one grid step", { "Left" }, function() PR.nudge(-PR.grid_qn()) end },
  { "right", "Move notes right one grid step", { "Right" }, function() PR.nudge(PR.grid_qn()) end },
  { "left_fine", "Move notes left (fine)", { "Alt+Left" }, function() PR.nudge(-1 / 128) end },
  { "right_fine", "Move notes right (fine)", { "Alt+Right" }, function() PR.nudge(1 / 128) end },
  { "longer", "Lengthen notes one grid step", { "Shift+Right" }, function() PR.lengthen(PR.grid_qn()) end },
  { "shorter", "Shorten notes one grid step", { "Shift+Left" }, function() PR.lengthen(-PR.grid_qn()) end },
  { "longer_fine", "Lengthen notes (fine)", { "Alt+Shift+Right" }, function() PR.lengthen(1 / 128) end },
  { "shorter_fine", "Shorten notes (fine)", { "Alt+Shift+Left" }, function() PR.lengthen(-1 / 128) end },
  { "vel_up", "Velocity +10", { "Alt+Up" }, function() PR.vel_step(10) end },
  { "vel_down", "Velocity -10", { "Alt+Down" }, function() PR.vel_step(-10) end },
  { "Selecting" },
  { "sel_next", "Select the next note", { "Ctrl+Alt+Right" }, function() PR.select_step(1, false) end },
  { "sel_prev", "Select the previous note", { "Ctrl+Alt+Left" }, function() PR.select_step(-1, false) end },
  { "add_next", "Add the next note to the selection", { "Ctrl+Shift+Right" }, function() PR.select_step(1, true) end },
  { "add_prev", "Add the previous note to the selection", { "Ctrl+Shift+Left" }, function() PR.select_step(-1, true) end },
  { "sel_same_next", "Select the next note of the same pitch", { "Ctrl+Right" }, function() PR.select_pitch(1, false, true) end },
  { "rename_clip", "Rename the clip (the one under the mouse in the track list, else the edited one)", { "Ctrl+R" }, function() PR.rename_clip(PR.tl_hover) end },
  { "sel_same_prev", "Select the previous note of the same pitch", { "Ctrl+Left" }, function() PR.select_pitch(-1, false, true) end },
  { "sel_higher", "Select the next higher note", { "Ctrl+Up" }, function() PR.select_pitch(1, false) end },
  { "sel_lower", "Select the next lower note", { "Ctrl+Down" }, function() PR.select_pitch(-1, false) end },
  { "add_higher", "Add the next higher note to the selection", { "Ctrl+Shift+Up" }, function() PR.select_pitch(1, true) end },
  { "add_lower", "Add the next lower note to the selection", { "Ctrl+Shift+Down" }, function() PR.select_pitch(-1, true) end },
  { "Chords" },
  { "chordify", "Chordify (each selected note becomes its chord)", { "Ctrl+Shift+C" }, PR.chordify },
}
for d = 1, 7 do
  Bind.ACTIONS[#Bind.ACTIONS + 1] = { "play" .. d, "Play scale chord " .. d, { tostring(d) }, function() PR.play_degree(d) end }
end
for d = 1, 7 do
  Bind.ACTIONS[#Bind.ACTIONS + 1] = { "insert" .. d, "Insert scale chord " .. d .. " at the edit cursor", { "Shift+" .. d }, function() PR.insert_degree(d) end }
end
for _, action in ipairs({
  { "chord_inv_up", "Chord panel: next inversion", {}, function() PR.chord_inv_step(1) end },
  { "chord_inv_down", "Chord panel: previous inversion", {}, function() PR.chord_inv_step(-1) end },
  { "chord_oct_up", "Chord panel: octave up", {}, function()
    cfg.chord_oct = min(8, cfg.chord_oct + 1)
    save_cfg("chord_oct")
  end },
  { "chord_oct_down", "Chord panel: octave down", {}, function()
    cfg.chord_oct = max(0, cfg.chord_oct - 1)
    save_cfg("chord_oct")
  end },
  { "Transport" },
  { "play_stop", "Play / stop (plays from the edit cursor, stopping leaves it there)", { "Space" }, function() PR.play_stop() end },
  { "play_start", "Play from the start of the clip", { "Shift+Space" }, function() PR.play_start() end },
  { "play_continue", "Continue from where playback stopped / stop", { "Ctrl+Space" }, function() PR.play_continue() end },
  { "View" },
  { "fit", "Fit the clip into view", { "Z" }, function() PR.fit() end },
  { "fit_time", "Fit the clip in time", { "X" }, PR.fit_time },
  { "draw", "Draw mode (pen)", { "B" }, cfg_toggle("draw") },
  { "preview", "Preview: hear notes while editing (headphones)", { "M" }, cfg_toggle("audition") },
  { "fold", "Fold", {}, cfg_toggle("fold") },
  { "scale", "Highlight the scale", {}, cfg_toggle("scale_on") },
  { "steps", "Step sequencer view", {}, cfg_toggle("steps") },
  { "panel", "Chord panel", {}, cfg_toggle("panel") },
  { "chord_lane", "Chord lane", {}, cfg_toggle("chords") },
  { "snap", "Snap to grid", {}, cfg_toggle("snap") },
  { "grid_x2", "Grid: twice as coarse", { "Ctrl+2" }, function() PR.grid_mul(2) end },
  { "grid_half", "Grid: twice as fine", { "Ctrl+1" }, function() PR.grid_mul(0.5) end },
  { "triplet", "Grid: triplet", { "Ctrl+3" }, function()
      cfg.grid_type = cfg.grid_type == "triplet" and "straight" or "triplet"
      save_cfg("grid_type")
    end },
  { "snap_toggle", "Snap to grid on / off", { "Ctrl+4" }, cfg_toggle("snap") },
  { "grid_fixed", "Grid: adaptive / fixed", { "Ctrl+5" }, function() PR.grid_toggle_adaptive() end },
  { "tracklist", "Track list", {}, cfg_toggle("tracklist") },
  { "key_snap", "Key snap (notes on the scale)", {}, cfg_toggle("key_snap") },
  { "shortcuts", "Keyboard shortcuts (this list)", {}, function() Bind.open() end },
}) do Bind.ACTIONS[#Bind.ACTIONS + 1] = action end

Bind.EXT_KEY = "keys"
Bind.page = nil

-- the keys of an action: the user's (saved), or the defaults
function Bind.load()
  Bind.user = {}
  local stored = r.GetExtState(EXT, Bind.EXT_KEY)
  for id, keys in stored:gmatch("([%w_]+)=([^|]*)") do
    local t = {}
    for k in keys:gmatch("[^;]+") do t[#t + 1] = k end
    Bind.user[id] = t
  end
  Bind.map, Bind.by_id = {}, {}
  for _, a in ipairs(Bind.ACTIONS) do
    if a[2] then
      Bind.by_id[a[1]] = a
      for _, k in ipairs(Bind.keys(a[1])) do Bind.map[k:lower()] = a end
    end
  end
end
function Bind.keys(id)
  if Bind.user and Bind.user[id] then return Bind.user[id] end
  local a = Bind.by_id and Bind.by_id[id]
  return a and a[3] or {}
end
function Bind.save()
  local out = {}
  for id, keys in pairs(Bind.user) do out[#out + 1] = id .. "=" .. table.concat(keys, ";") end
  table.sort(out)
  r.SetExtState(EXT, Bind.EXT_KEY, table.concat(out, "|"), true)
  Bind.load()
end
function Bind.set(id, keys)
  -- a key belongs to one command: take it away from the others
  for _, k in ipairs(keys) do
    local other = Bind.map[k:lower()]
    if other and other[1] ~= id then
      local left = {}
      for _, ok_ in ipairs(Bind.keys(other[1])) do
        if ok_:lower() ~= k:lower() then left[#left + 1] = ok_ end
      end
      Bind.user[other[1]] = left
      Bind.msg = k .. " was taken from \"" .. other[2] .. "\""
    end
  end
  Bind.user[id] = keys
  Bind.save()
end

Bind.VK_NAMES = {
  [46] = "Delete", [45] = "Insert", [36] = "Home", [35] = "End", [33] = "PageUp", [34] = "PageDown",
  [37] = "Left", [38] = "Up", [39] = "Right", [40] = "Down", [8] = "Backspace", [9] = "Tab", [13] = "Enter",
  [27] = "Escape", [32] = "Space", [186] = ";", [187] = "=", [188] = ",", [189] = "-", [190] = ".", [191] = "/",
  [192] = "`", [219] = "[", [220] = "\\", [221] = "]", [222] = "'",
}
-- the key that was pressed, by its physical key (shift+digit on any layout: the digit)
function Bind.vk(key)
  if key > 256 and key < 512 then key = key - 256 end           -- alt+letter
  local vk = Keys.vk(Keys.normalize(key))
  local letter_or_digit = vk and ((vk >= 48 and vk <= 57) or (vk >= 65 and vk <= 90))
  if (M.shift or not vk) and not letter_or_digit and not Keys.special[key] and r.APIExists("JS_VKeys_GetState") then
    local st = r.JS_VKeys_GetState(0)
    if st and #st >= 222 then
      for k = 48, 57 do
        if st:byte(k) ~= 0 then return k end
      end
      for k = 186, 222 do
        if st:byte(k) ~= 0 and Bind.VK_NAMES[k] then return k end
      end
    end
  end
  return vk
end
-- "Ctrl+Alt+Shift+Key"
function Bind.key_name(key)
  if key > 256 and key < 512 then M.alt = true end     -- alt+letter arrives as letter + 256
  local vk = Bind.vk(key)
  if not vk then return nil end
  local name = Bind.VK_NAMES[vk]
  if not name then
    if (vk >= 48 and vk <= 57) or (vk >= 65 and vk <= 90) then
      name = string.char(vk)
    elseif vk >= 112 and vk <= 123 then
      name = "F" .. (vk - 111)
    else return nil end
  end
  return (M.ctrl and "Ctrl+" or "") .. (M.alt and "Alt+" or "") .. (M.shift and "Shift+" or "") .. name
end

-- a key press: the bound command, else REAPER
function Bind.handle(key)
  Keys.read_mods()
  local name = Bind.key_name(key)
  local key_state = r.APIExists("JS_VKeys_GetState")
  if PR.chop and (M.split_held or not key_state)
    and (name == "Ctrl+Up" or name == "Ctrl+Down" or name == "Ctrl+Shift+Up" or name == "Ctrl+Shift+Down") then
    PR.chop_step(name:find("Up", 1, true) and 1 or -1, M.shift)
    return
  end
  if PR.chop and name ~= "Ctrl+E" and name ~= "Ctrl+Shift+E" then PR.chop_end() end
  if PR.qdlg then
    Draw.qdlg_key(key)
    return
  end
  if PR.hdlg then
    Draw.hdlg_key(key)
    return
  end
  if not Bind.map then Bind.load() end
  if Bind.page then
    Bind.page_key(key)
    return
  end
  -- E is the momentary split tool; Ctrl+E and Ctrl+Shift+E remain commands.
  if name == "E" or name == "Alt+E" or name == "Shift+E" or name == "Alt+Shift+E" then return end
  local action = name and Bind.map[name:lower()]
  if action then
    PR.bind_note = nil
    action[4]()
    -- (an action can say what it did: "Grid: Narrow")
    Bind.last = { t = r.time_precise(), text = name .. ": " .. (PR.bind_note or action[2]) }
  else
    local undo_key = name == "Ctrl+Z" or name == "Ctrl+Shift+Z" or name == "Ctrl+Y"
    local psc = undo_key and r.GetProjectStateChangeCount(0)
    Keys.forward(Keys.normalize(key > 256 and key < 512 and key - 256 or key))
    -- Forwarded undo may finish next frame.
    -- Wait before drawing restored MIDI.
    if undo_key then PR.undo_pending = { psc = psc, deadline = r.time_precise() + 0.15 } end
  end
end

-- the shortcut list (drawn over the piano roll)
function Bind.open()
  if not Bind.map then Bind.load() end
  Bind.page = { scroll = 0 }
end
function Bind.page_key(key)
  local pg = Bind.page
  if not pg.capture then
    -- (typing searches; Esc clears the search, then closes the page)
    local typed = pg.query or ""
    if key == 27 then
      if typed ~= "" then pg.query = "" else Bind.page = nil end
    elseif key == 8 then
      pg.query = typed:sub(1, -2)
    elseif key >= 32 and key < 127 then pg.query = typed .. string.char(key) end
    pg.scroll = 0
    return
  end
  if key == 27 then
    pg.capture = nil
    return
  end
  local name = Bind.key_name(key)
  if not name then return end
  local cur = {}
  if pg.add then
    for _, k in ipairs(Bind.keys(pg.capture)) do
      if k:lower() ~= name:lower() then cur[#cur + 1] = k end
    end
  end
  cur[#cur + 1] = name
  Bind.msg = nil
  Bind.set(pg.capture, cur)
  pg.capture, pg.add = nil, nil
end
function Bind.draw()
  local pg = Bind.page
  local W, H = gfx.w, gfx.h
  rect(0, 0, W, H, C.bg)
  local top = px(40)
  rect(0, 0, W, top, C.panel)
  gfx.setfont(3)
  text("Keyboard shortcuts", px(10), 0, px(300), top, C.text, 4, 3)
  gfx.setfont(2)
  if button("kbclose", W - px(80), px(8), px(70), px(24), "Close", false) then
    Bind.page = nil
    return
  end
  if button("kbreset", W - px(200), px(8), px(110), px(24), "Reset all", false) then
    if r.MB("Reset every shortcut to its default?", "Piano roll", 1) == 1 then
      Bind.user = {}
      Bind.save()
    end
  end
  -- the search: typed (no click needed), a command's name or its keys; Backspace, Esc clears it
  local typed = pg.query or ""
  local sx, sw = px(190), px(220)
  rrect(sx, px(8), sw, px(24), px(3), C.field)
  text(typed ~= "" and typed or "Search commands and keys", sx + px(8), px(8), sw - px(16), px(24), typed ~= "" and C.field_text or C.field_faint, 4, 2)
  local hint = pg.capture and ("Press the new shortcut for \"" .. Bind.by_id[pg.capture][2] .. "\"  (Esc: cancel)")
    or (Bind.msg or "Click a command's keys to change them - right-click: add a key, clear, default. Unused keys go to REAPER.")
  text(hint, sx + sw + px(12), 0, W - sx - sw - px(232), top, pg.capture and C.accent or C.faint, 4, 2)
  -- (what shows: the commands that match, a section's heading with them)
  typed = typed:lower()
  local function match(a)
    if typed == "" then return true end
    return a[2]:lower():find(typed, 1, true) ~= nil or table.concat(Bind.keys(a[1]), " "):lower():find(typed, 1, true) ~= nil
  end
  local shown, head = {}, nil
  for _, action in ipairs(Bind.ACTIONS) do
    if not action[2] then
      head = action
    elseif match(action) then
      if head then
        shown[#shown + 1] = head
        head = nil
      end
      shown[#shown + 1] = action
    end
  end
  -- rows
  local rh = px(22)
  local y0 = top + px(6) - pg.scroll
  local y = y0
  local kx = max(px(330), floor(W * 0.45))
  if #shown == 0 then text("No command or key matches \"" .. (pg.query or "") .. "\"", px(20), y, W - px(40), rh, C.faint, 4, 2) end
  for _, action in ipairs(shown) do
    if not action[2] then
      y = y + px(6)
      if y > top - rh and y < H then
        gfx.setfont(3)
        text(action[1], px(10), y, px(300), rh, C.accent, 4, 3)
        gfx.setfont(2)
      end
      y = y + rh
    else
      if y > top - rh and y < H then
        local hover = inrect(M.x, M.y, 0, y, W, rh) and M.y > top
        if hover or pg.capture == action[1] then rect(0, y, W, rh, C.panel) end
        text(action[2], px(20), y, kx - px(30), rh, C.text, 4, 2)
        local keys = Bind.keys(action[1])
        local ks = #keys > 0 and table.concat(keys, ",  ") or "-"
        if pg.capture == action[1] then ks = (pg.add and (ks .. ",  ") or "") .. "..." end
        rrect(kx, y + px(2), W - kx - px(14), rh - px(4), px(3), pg.capture == action[1] and C.accent or C.field)
        text(ks, kx + px(6), y, W - kx - px(26), rh, pg.capture == action[1] and C.accent_text or C.field_text, 4, 2)
        local custom = Bind.user[action[1]] ~= nil
        if custom then text("changed", W - px(80), y, px(60), rh, C.faint, 6, 2) end
        if hover and M.lpress and not active then
          active = { id = "swallow" }
          pg.capture, pg.add = action[1], false
        end
        if hover and M.rpress and not active then
          active = { id = "swallow" }
          local id = action[1]
          popup({
            { "Add another key...", function() pg.capture, pg.add = id, true end },
            { "Clear (no key)", function() Bind.set(id, {}) end, disabled = #keys == 0 },
            { "Back to the default (" .. (#action[3] > 0 and table.concat(action[3], ", ") or "none") .. ")", function()
              Bind.user[id] = nil
              Bind.save()
            end,
              disabled = not custom },
          })
        end
      end
      y = y + rh
    end
  end
  local total = y - y0
  local maxs = max(0, total - (H - top - px(10)))
  if M.wheel ~= 0 then pg.scroll = clamp(pg.scroll - M.wheel / 120 * rh * 3, 0, maxs) end
  pg.scroll = clamp(pg.scroll, 0, maxs)
  if (M.lrel or not M.lb) then active = nil end
end

local function handle_key(c) Bind.handle(c) end

---------------------------------------------------------------------------
-- Main
---------------------------------------------------------------------------

local Tip = { text = nil, t = 0, shown = false }
function Tip.update(st)
  local now = r.time_precise()
  local inside = M.x >= 0 and M.y >= 0 and M.x < gfx.w and M.y < gfx.h and U.reaper_focused()
  if not inside or active or (st and st == Tip.notice) then st = nil end
  if st ~= Tip.text or abs(M.dx or 0) + abs(M.dy or 0) > 0 then
    if Tip.shown and st ~= Tip.text then r.TrackCtl_SetToolTip("", 0, 0, true) end
    if st ~= Tip.text then Tip.shown = false end
    Tip.text, Tip.t = st, now
    return
  end
  if st and not Tip.shown and now - Tip.t > 0.6 then
    local sx, sy = r.GetMousePosition()
    r.TrackCtl_SetToolTip(st, sx + 14, sy + 20, true)
    Tip.shown = true
  end
end

-- the status line, over the bottom of the notes
function Draw.status()
  PR.status_box = nil
  if not status then return end
  local W, H = gfx.w, gfx.h
  gfx.setfont(2)
  local sx, sy = Lay.nx + px(4), Lay.ly + Lay.lanes_total
  if sy + px(17) > H then sx, sy = Lay.nx + px(4), H - px(20) end
  local tw = min(W - sx - px(6), gfx.measurestr(status) + px(12))
  rrect(sx, sy, tw, px(17), px(3), C.header)
  text(status, sx + px(6), sy, tw - px(12), px(17), C.text, 4, 2)
  PR.status_box = { sx - 1, sy - 1, tw + 2, px(17) + 2 }
end

local function draw()
  status, menu_req, wheel_used = nil, nil, false
  -- the last forwarded shortcut, for 2 s (so you can see a key reached the script and what REAPER did)
  if Keys.last and r.time_precise() - Keys.last.t < 2 then status = "Key: " .. Keys.last.text end
  if Bind.last and r.time_precise() - Bind.last.t < 1.5 then status = Bind.last.text end
  if PR.route_t and r.time_precise() - PR.route_t < 4 then status = "Preview: " .. PR.route_txt end
  -- (these notices show at once in the bar at the bottom - never again later as a tooltip at the mouse)
  Tip.notice = status
  if Bind.page then
    Bind.draw()
    Cur.apply()
    return
  end
  local W, H = gfx.w, gfx.h
  -- middle-drag (or ctrl+alt+drag) pans in time and pitch
  -- (ctrl+alt on a note: strum instead - the note under the mouse in the last frame)
  local over_cc_lane = Lay.ly and inrect(M.x, M.y, Lay.nx, Lay.ly, Lay.nw, Lay.lanes_total)
  if not active and (M.mpress or (M.lpress and M.ctrl and M.alt and not PR.hover_prev
    and not (cfg.lively_env and over_cc_lane))) then
    active = { id = "pan", x0 = M.x, y0 = M.y, q0 = PR.qn0, r0 = PR.row_off }
  end
  PR.hold = active and (active.id == "nedit" or active.id == "strum" or active.id == "smark" or active.id == "mpe_note_point" or (active.id == "lane" and (active.move or active.vel or active.seg or active.tx))) or nil
  PR.load()
  PR.load_others()
  if active and active.id == "pan" and Lay.rh then
    Cur.set("grab")
    PR.qn0 = active.q0 - (M.x - active.x0) / PR.zoom
    PR.row_off = clamp(active.r0 - (M.y - active.y0) / Lay.rh, 0, max(0, #Lay.rows - Lay.nh / Lay.rh))
  end
  Lay.compute()
  if PR.need_fit and PR.take then
    PR.need_fit = nil
    PR.fit()
  end
  Draw.frame = (Draw.frame or 0) + 1
  Draw.tc = {}     -- track colors, per frame
  Draw.ncm = {}    -- note colors, per frame (their base colors are the ones above)
  rect(0, 0, W, H, C.bg)
  Draw.toolbar(W)
  if not PR.take then
    text("Select a MIDI item (or open one in REAPER's MIDI editor)", 0, Lay.tb_h, W, H - Lay.tb_h, C.faint, 5, 1)
    Draw.transforms()
    Draw.panel()
    Draw.tracklist()
    Draw.bottombar()
    Menu.present()
    if (M.lrel or not M.lb) and not (active and active.id == "pan" and M.mb) then active = nil end
    Cur.apply()
    return
  end
  Draw.chord_lane()
  Draw.keyboard()
  Draw.grid()
  local hover_note, hover_edge
  -- a note drag is applied before the notes are drawn: they are pinned to the mouse, not a frame behind
  local predrag = not cfg.steps and active and active.id == "nedit"
  if predrag then Draw.notes_input(nil, nil) end
  if cfg.steps then
    Draw.steps()
  else
    Draw.loop_repeats()
    hover_note, hover_edge = Draw.notes()
  end
  PR.hover_prev = hover_note
  Draw.time_sel(Lay.ny, Lay.nh)
  Draw.overlay()
  if not cfg.steps and not predrag then Draw.notes_input(hover_note, hover_edge) end
  -- (the ruler after the notes' input: its time selection shows this frame's, never the last one)
  Draw.ruler()
  Draw.lanes()
  Draw.transforms()
  PR.warp_tick()
  Draw.panel()
  Draw.tracklist()
  Draw.bottombar()
  PR.cursor_to_selected()
  -- (playing: the frame so far is kept, and playback alone then only moves the playhead over it -- the loop)
  if r.GetPlayState() & 1 == 1 and not cfg.steps then
    U.Still.keep()
    PR.still_view = PR.qn0
  else
    U.Still.drop()
  end
  Draw.cursors()
  -- wheel: rows; shift: time; ctrl: zoom time (at the mouse); alt: row height; ctrl+alt: swing
  if M.wheel ~= 0 and not wheel_used and inrect(M.x, M.y, 0, Lay.ny, Lay.nx + Lay.nw, gfx.h - Lay.ny) then
    local steps = M.wheel / 120
    if M.ctrl and M.alt then
      -- as REAPER's MIDI editor (measured): 2 % a notch, -100..100 %; with swing off, the first notch
      -- turns it on at the amount it had
      cfg.swing = clamp(cfg.swing + 2 * steps, -100, 100)
      save_cfg("swing")
      if cfg.grid_type ~= "swing" then
        cfg.grid_type = "swing"
        save_cfg("grid_type")
      end
      status = ("Swing %d %%"):format(floor(cfg.swing + 0.5))
    elseif M.ctrl then
      local q = Lay.qn(M.x)
      PR.zoom = clamp(PR.zoom * (1.15 ^ steps), px(4), px(2000))
      PR.qn0 = q - (M.x - Lay.nx) / PR.zoom
    elseif M.alt then
      -- vertical zoom around the row under the mouse, in proportion : ~20 % per notch
      local i_at = (M.y - Lay.ny) / Lay.rh + PR.row_off
      local nh_ = clamp(cfg.row_h * (1.2 ^ steps), 5, 48)
      if math.abs(nh_ - cfg.row_h) < 1 then nh_ = cfg.row_h + (steps > 0 and 1 or -1) end
      cfg.row_h = clamp(floor(nh_ + 0.5), 5, 48)
      save_cfg("row_h")
      local nrh = max(px(5), px(cfg.row_h))
      PR.row_off = max(0, i_at - (M.y - Lay.ny) / nrh)
    elseif M.shift then
      PR.qn0 = PR.qn0 - steps * 40 / PR.zoom
    else
      PR.row_off = PR.row_off - steps * 3
    end
  end
  if inrect(M.x, M.y, Lay.nx, Lay.ny, Lay.nw, Lay.nh) and M.rpress and not active and not cfg.overlay_edit then menu_req = { kind = "notes" } end
  Draw.status()
  Menu.present()
  if (M.lrel or not M.lb) and not (active and ((active.id == "pan" and M.mb) or (active.marq and M.rb))) then active = nil end
  -- the mouse cursor is decided fresh every frame (so it can never stay stuck)
  if not inrect(M.x, M.y, 0, 0, gfx.w, gfx.h) and not active then Cur.want = nil end
  Cur.apply()
end

local _, _, section, cmd = r.get_action_context()
r.SetToggleCommandState(section, cmd, 1)
r.RefreshToolbar2(section, cmd)

local function save_window()
  local dock, wx, wy, ww, wh = gfx.dock(-1, 0, 0, 0, 0)
  r.SetExtState(EXT, "dock", tostring(dock), true)
  if dock & 1 == 0 then r.SetExtState(EXT, "wnd", string.format("%d %d %d %d", wx, wy, ww, wh), true) end
end

-- MIDI input (your keyboard): the keys held now light up on the piano keys, and show as short white
-- streaks right after the edit cursor (the playhead while playing) in their rows,.
-- PR.midi_in[pitch] = number of held notes of that pitch (any channel); control-only devices don't count.
PR.midi_in, PR.midi_in_ver = {}, 0
function PR.poll_midi_in()
  if not r.MIDI_GetRecentInputEvent then return end
  local new = {}
  local newest
  for i = 0, 255 do
    local seq, buf, _, dev = r.MIDI_GetRecentInputEvent(i)
    if not seq or seq == 0 then break end
    if i == 0 then newest = seq end
    if not PR.midi_seq or seq <= PR.midi_seq then break end
    if (dev or 0) & 0x10000 == 0 then new[#new + 1] = buf end
  end
  -- (the first look: from now on, not the old history - an empty history starts at 0)
  if not PR.midi_seq then
    PR.midi_seq = newest or 0
    return
  end
  if newest then PR.midi_seq = math.max(PR.midi_seq, newest) end
  if #new == 0 then return end
  for k = #new, 1, -1 do                      -- (oldest first)
    local bytes = new[k]
    if #bytes >= 3 then
      local st, d1, d2 = bytes:byte(1), bytes:byte(2), bytes:byte(3)
      local kind = st & 0xF0
      if kind == 0x90 and d2 > 0 then
        PR.midi_in[d1] = (PR.midi_in[d1] or 0) + 1
      elseif kind == 0x80 or (kind == 0x90 and d2 == 0) then
        local c = (PR.midi_in[d1] or 0) - 1
        PR.midi_in[d1] = c > 0 and c or nil
      elseif kind == 0xB0 and (d1 == 120 or d1 == 123) then PR.midi_in = {} end
    end
  end
  PR.midi_in_ver = PR.midi_in_ver + 1
end

-- the editor switch ("MXS Midi Editor.lua"): the take edited here is published
-- (ExtState "take", this session), and a take it hands over ("pick") is the one edited
function PR.handover()
  local pk = r.GetExtState(EXT, "pick")
  if pk ~= "" then
    r.DeleteExtState(EXT, "pick", false)
    local tk = r.GetMediaItemTakeByGUID(0, pk)
    if tk then PR.pick, PR.hash = tk, nil end
  end
  if PR.take ~= PR.pub_take then
    PR.pub_take = PR.take
    r.SetExtState(EXT, "take", PR.take and r.ValidatePtr2(0, PR.take, "MediaItem_Take*") and PR.take_guid(PR.take) or "", false)
  end
end

function PR.check_take()
  if PR.take and not r.ValidatePtr2(0, PR.take, "MediaItem_Take*") then
    PR.take, PR.item, PR.track, PR.hash, PR.pick = nil, nil, nil, nil, nil
    PR.notes, PR.ccs, PR.chords, PR.others = {}, {}, {}, {}
    active = nil
    PR.hold = nil
    PR.hdlg = nil
    PR.load(true)
  end
end

local last_slow = 0
PR.PLAY_FRAME = 1 / 60 - 0.002     -- playback alone redraws this often (seconds): see the loop
PR.FAST_FRAME = 1 / 144 - 0.001    -- and moves the playhead over the kept frame this often
PR.STILL_MAX = 1                   -- a kept frame is used this long (seconds), then everything is drawn again
local function loop()
  local char = gfx.getchar()
  if char < 0 then return end
  -- (no input, nothing under way, and the last full tick was a moment ago: REAPER's thread is left alone)
  if not PR.close and U.quiet_tick(char, active or pending_menu or next(PR.preview) ~= nil or Bind.page
      or PR.qdlg or PR.hdlg or PR.chop or PR.undo_pending) then
    r.defer(PR.run_safe)
    return
  end
  -- (closed by its shortcut, Esc by default: where the window was is kept, as when REAPER closes it)
  if PR.close then
    save_window()
    gfx.quit()
    return
  end
  local scale = (gfx.ext_retina > 0 and gfx.ext_retina or 1) * cfg.scale / 100
  if scale ~= S then
    S = scale
    U.fit_reset()
    update_metrics()
  end
  local now = r.time_precise()
  if now - last_slow > 1 then
    last_slow = now
    load_theme()
    save_window()
    PR.gridmin = nil
  end   -- (preferences may change)
  PR.hist_check()
  PR.ts_follow_undo()
  PR.sel_follow_undo()
  -- the edited take can disappear (split, glued, deleted, undone): forget it before anything uses it
  -- (again after a key: one passed on to REAPER can glue / heal the item)
  PR.check_take()
  PR.handover()
  PR.poll_midi_in()
  update_mouse()
  -- The draw cache can lag MIDI. (The wheel only moves the view: it never starts an edit.)
  if not active and not PR.chop and not PR.hdlg and not PR.qdlg
    and (char > 0 or M.lpress or M.rpress or M.mpress) then
    PR.sel_before, PR.sel_before_layout = PR.sel_snapshot(PR.sel_takes())
  end
  if PR.chop and not (active and active.id == "chopdrag") then
    local key_state = r.APIExists("JS_VKeys_GetState")
    if not M.ctrl or (key_state and not M.split_held and now - PR.chop.started > 0.08) then PR.chop_end() end
  end
  if char > 0 then
    handle_key(char)
    PR.check_take()
    PR.ts_follow_undo()
    PR.sel_follow_undo()
  end
  if PR.undo_pending then
    local pending = PR.undo_pending
    if r.GetProjectStateChangeCount(0) == pending.psc and now < pending.deadline then
      PR.audition_update()
      r.defer(PR.run_safe)
      return
    end
    PR.undo_pending = nil
  end
  -- nothing changed (mouse, keys, project, MIDI, playback, window): keep the last frame
  local ps = r.GetPlayState()
  -- (the mouse only while it is over the piano roll: moving it in the arrange view is nothing new to draw here)
  local over = M.x >= 0 and M.y >= 0 and M.x < gfx.w and M.y < gfx.h
  local sig = table.concat({ gfx.w, gfx.h, over and M.x or -1, over and M.y or -1, gfx.mouse_cap, M.alt and 1 or 0, M.shift and 1 or 0, M.wheel, char, r.GetProjectStateChangeCount(0),
    r.GetCursorPosition(), ps, PR.midi_in_ver, M.split_held and 1 or 0, gfx.getchar(65536),
    PR.take and select(2, r.MIDI_GetHash(PR.take, false, "")) or "", S }, "|")
  -- (settings too: anything that changes cfg redraws)
  local cv = {}
  for k, v in pairs(cfg) do cv[#cv + 1] = tostring(v) end
  sig = sig .. table.concat(cv, ",")
  -- Playback alone redraws 60 times a second, not every tick: with reaper_60hz a tick comes up to 240 times
  -- a second, and a whole piano roll in each took REAPER's arrange view and playhead most of their thread.
  -- Such a frame also takes its turn among the MXS scripts (MXS UI.lua); a click, drag or key never waits.
  -- Between such frames only the playhead moves: the last frame is kept without it (U.Still, in draw) and the
  -- playhead drawn over that, 144 times a second, however many notes there are. Everything is drawn again
  -- when the page turns, a held key shows, a message is up (its time may be over), or after a second.
  local urgent = active or pending_menu or next(PR.preview) ~= nil or Bind.page or sig ~= PR.sig
  local playing = ps & 1 == 1 or cfg.follow and ps ~= 0
  local notice = (Keys.last and now - Keys.last.t < 2.3) or (Bind.last and now - Bind.last.t < 1.8)
    or (PR.route_t and now - PR.route_t < 4.3)
  local fast = not urgent and ps & 1 == 1 and not (PR.qdlg or PR.hdlg) and U.Still.ok() and PR.still_view == PR.qn0
    and not next(PR.midi_in) and now - (PR.full_drawn or 0) < (notice and 0.25 or PR.STILL_MAX)
  local due = urgent or now - (PR.drawn or 0) > (fast and PR.FAST_FRAME or playing and PR.PLAY_FRAME or 0.5)
  if PR.qdlg or PR.hdlg then due = true
  elseif not due then U.frame_idle("pianoroll")
  -- (a frame that only moves the playhead costs next to nothing: it takes no turn and leaves no gap)
  elseif not urgent and not fast and not U.frame_turn("pianoroll", now) then due = false end
  local drew = true
  if PR.qdlg or PR.hdlg then
    local keep = {}
    for k, v in pairs(M) do keep[k] = v end
    M.x, M.y, M.lpress, M.lrel, M.rpress, M.lb, M.rb, M.mb, M.mpress, M.dbl, M.wheel = -1e4, -1e4, false, false, false, false, false, false, false, false, 0
    local a0 = active
    active = nil
    Cur.suppress = true
    draw()
    Cur.suppress = nil
    for k, v in pairs(keep) do M[k] = v end
    active = a0
    status = nil
    if PR.qdlg then Draw.qdlg() else Draw.hdlg() end
    PR.sig = nil
  elseif due and fast then
    PR.drawn, PR.fast_frame = now, true
    -- (only under the lines and the status line: the rest of the window still shows the last frame)
    local wide = max(1, px(1)) + 4
    local parts = {}
    for _, x in pairs(PR.cursor_xs or {}) do
      U.Still.put(x - 2, 0, wide, gfx.h)
      parts[#parts + 1] = { x - 2, 0, wide, gfx.h }
    end
    local box = PR.status_box
    if box then
      U.Still.put(box[1], box[2], box[3], box[4])
      parts[#parts + 1] = box
    end
    Draw.cursors()
    Draw.status()
    -- (only these strips go to the screen, with reaper_60hz: MXS UI.lua)
    for _, x in pairs(PR.cursor_xs or {}) do parts[#parts + 1] = { x - 2, 0, wide, gfx.h } end
    U.paint_only(parts)
  elseif due then
    PR.sig, PR.drawn, PR.full_drawn = sig, now, now
    draw()
    -- a click shows at once (the note / button reacts on the press, not one frame later)
    if (M.lpress or M.lrel or M.rpress) and not (menu_req or pending_menu) then
      M.lpress, M.lrel, M.rpress, M.dbl, M.mpress, M.wheel, M.dx, M.dy = false, false, false, false, false, 0, 0, 0
      draw()
    end
  else
    drew = false
  end
  Tip.update(status)
  PR.audition_update()
  -- (a frame not drawn left the window as the last capture has it)
  if drew and PR.fast_frame then
    PR.fast_frame = nil
  elseif drew then
    Modal.capture()
    U.frame_done("pianoroll")
  end
  gfx.update()
  r.defer(PR.run_safe)
end

-- errors are shown and written to Data/FX Piano Roll error.log instead of silently stopping
function PR.run_safe()
  local ok, err = xpcall(loop, debug.traceback)
  if ok then return end
  U.release()
  Cur.apply_raw(nil)
  local msg = TITLE .. " stopped because of an error:\n\n" .. tostring(err)
  r.ShowConsoleMsg(msg .. "\n")
  local file = io.open(RES .. "/Data/FX Piano Roll error.log", "a")
  if file then
    file:write(os.date("%Y-%m-%d %H:%M:%S "), msg, "\n\n")
    file:close()
  end
  r.MB(msg:sub(1, 1500) .. "\n\n(Also written to Data/FX Piano Roll error.log)", TITLE, 0)
end

r.atexit(function()
  Cur.apply_raw(nil)
  r.DeleteExtState(EXT, "take", false)
  for key, e in pairs(PR.preview) do
    if not e.cf then PR.pv_send(e.tr, 0x80 + floor(key / 128), key % 128, 0) end
  end
  if PR.pv_cur then PR.pv_release() end
  if PR.keep then
    r.CF_Preview_Stop(PR.keep.pv)
    PR.keep = nil
  end
  save_window()
  r.SetToggleCommandState(section, cmd, 0)
  r.RefreshToolbar2(section, cmd)
  gfx.quit()
end)

local function init()
  local dock = tonumber(r.GetExtState(EXT, "dock"))
  if not dock then
    dock = 0
    for i = 0, 15 do
      if r.DockGetPosition(i) == 0 then
        dock = 1 | (i << 8)
        break
      end
    end
  end
  local wx, wy, ww, wh = r.GetExtState(EXT, "wnd"):match("(-?%d+) (-?%d+) (%d+) (%d+)")
  gfx.ext_retina = 1
  gfx.init(TITLE, tonumber(ww) or 1100, tonumber(wh) or 520, dock, tonumber(wx) or 100, tonumber(wy) or 100)
  S = (gfx.ext_retina > 0 and gfx.ext_retina or 1) * cfg.scale / 100
  update_metrics()
  load_theme()
  PR.install_preview()
  -- (preview files are made as needed: the ones from earlier sessions go - listed first, then removed:
  -- REAPER caches the listing, so a removed name can come back)
  local old = {}
  r.EnumerateFiles(PR.pv_dir(), -1)
  for i = 0, 100000 do
    local fn = r.EnumerateFiles(PR.pv_dir(), i)
    if not fn then break end
    if fn:match("%.mid$") then old[#old + 1] = fn end
  end
  for _, fn in ipairs(old) do os.remove(PR.pv_dir() .. SEP .. fn) end
  PR.handover()       -- (a take handed over by the editor switch: the first one shown)
  PR.load(true)
end

if FXPR_EXPOSE then
  FXPR_EXPOSE({ M = M, update_mouse = update_mouse, PR = PR, Lay = Lay, cfg = cfg, Draw = Draw, Bind = Bind, Cur = Cur,
  Menu = Menu, px = px, request_menu = function(m) menu_req = m end })
end -- test hook

init()
PR.run_safe()
