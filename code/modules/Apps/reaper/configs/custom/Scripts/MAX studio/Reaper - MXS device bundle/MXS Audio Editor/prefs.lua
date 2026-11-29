-- Settings kept between sessions (REAPER ExtState, section "FXAudioEditor").
-- Read them as fields; change them with prefs.set, which also saves.
local r = reaper

local SECTION = "FXAudioEditor"

local DEFAULTS = {
  grid = 0,                -- grid in quarter notes; 0 = adaptive to the zoom
  grid_adapt = 2,          -- adaptive grid width: 1 narrowest .. 5 widest
  grid_type = "straight",  -- straight / triplet
  snap = true,
  follow = false,          -- scroll with the play cursor
  amp = 1,                 -- waveform height zoom
  inspector = true,        -- the Inspector panel at the left
  draw = false,            -- Draw mode (B): the pen
  lively = true,           -- lively editing: a click on a line is a new point, dragged at once
  xfade_view = "combined", -- crossfades: "combined" (what plays, the two outlined) or "stacked"
  xf_grid = false,         -- the grid lines drawn over a crossfade too (else it hides them)
  dbl_reset = true,        -- double-click an envelope point: reset it (else delete; Ctrl: always reset)
  reaper_fades = true,     -- REAPER fade edits: the whole fade area drags (as REAPER's fade mouse modifiers say)
  xf_link = true,          -- the crossfade editor: a change on one side mirrored on the other
  xf_edge_fit = true,      -- the crossfade editor: an edge drag sets both fades to the overlap (Alt: not);
                           -- false: the other way round
  body_drag = "split",     -- dragging an event's body: "split" (upper half moves, lower half
                           -- selects time), "time" (all of it selects time), "move" (all of it moves)
  view = "event",          -- the view shown: event / stretch / onsets / gain / pan / pitch
  onset_threshold = 0.25,  -- onsets weaker than this (0..1 of the strongest) are hidden
  value_snap = true,       -- expression points lock to the value grid (Shift: free)
  split_channels = false,  -- one waveform per channel
  dock = 0,
  wnd = "",                -- "x y w h" of the floating window
}

local prefs = {}
for k, default in pairs(DEFAULTS) do
  local v = r.GetExtState(SECTION, k)
  if v == "" then
    prefs[k] = default
  elseif type(default) == "boolean" then
    prefs[k] = v == "1"
  elseif type(default) == "number" then
    prefs[k] = tonumber(v) or default
  else prefs[k] = v end
end

function prefs.set(k, v)
  prefs[k] = v
  if type(v) == "boolean" then v = v and "1" or "0" end
  r.SetExtState(SECTION, k, tostring(v), true)
end

prefs.SECTION = SECTION
return prefs
