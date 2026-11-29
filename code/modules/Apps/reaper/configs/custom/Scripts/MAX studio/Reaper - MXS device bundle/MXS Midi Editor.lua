-- @description MXS Midi Editor: choose MXS Piano Roll or REAPER's MIDI editor for MIDI items
-- @author Max
-- @license MIT
-- Main-section action: choose which MIDI editor opens MIDI items - MXS Piano Roll or REAPER's own.
-- The choice is one shared variable (ExtState "FXMidiEditor" / "editor" = "fxpr" or "native", kept
-- between sessions). These scripts read it:
--   Mouse modifier open midi and audio info.lua
--   Toggle_lastTouchedMid_2.0(MXS Piano Roll).lua
-- On a toolbar the button is lit while MXS Piano Roll is the editor. If one of the editors is open
-- when you switch, it is closed and the same take opens in the other one. The choice is saved only
-- once the switch worked; otherwise a message says why and nothing changes.

local r = reaper
local SECTION, KEY = "FXMidiEditor", "editor"
local TITLE = "MXS Midi Editor"
-- MXS Piano Roll's command ID in this installation; elsewhere it is found by its file next to this script
local PIANO_ROLL = "_RS3509e7ce0de9e975c83b53b5f12da808680e6400"

local _, script_path, section, cmd = r.get_action_context()

local function fx_command()
  local id = r.NamedCommandLookup(PIANO_ROLL)
  if id ~= 0 then return id end
  local path = (script_path:match("^(.*[/\\])") or "") .. "MXS Piano Roll.lua"
  if not r.file_exists(path) then return 0 end
  return r.AddRemoveReaScript(true, 0, path, true) or 0
end

local function fail(msg) r.MB(msg, TITLE, 0) end

-- the switch worked: the choice is saved and the toolbar button shows it
local function finish(mode)
  r.SetExtState(SECTION, KEY, mode, true)
  r.SetToggleCommandState(section, cmd, mode == "fxpr" and 1 or 0)
  r.RefreshToolbar2(section, cmd)
end

-- a window closes a moment after it is told to: wait for cond() (deferred, up to timeout s), then done(ok)
local function wait(cond, timeout, done)
  local t0 = r.time_precise()
  local function step()
    if cond() then
      done(true)
      return
    end
    if r.time_precise() - t0 > timeout then
      done(false)
      return
    end
    r.defer(step)
  end
  step()
end

local function selected_items()
  local items = {}
  for i = 0, r.CountSelectedMediaItems(0) - 1 do
    items[#items + 1] = r.GetSelectedMediaItem(0, i)
  end
  return items
end

local function restore_selection(items)
  r.SelectAllMediaItems(0, false)
  for _, item in ipairs(items) do
    if r.ValidatePtr2(0, item, "MediaItem*") then r.SetMediaItemSelected(item, true) end
  end
  r.UpdateArrange()
end

local function select_take_item(take)
  local item = r.GetMediaItemTake_Item(take)
  r.SelectAllMediaItems(0, false)
  r.SetMediaItemSelected(item, true)
  r.UpdateArrange()
end

local now = r.GetExtState(SECTION, KEY)
if now ~= "native" then now = "fxpr" end
local new = now == "fxpr" and "native" or "fxpr"
local fx_cmd = fx_command()
local fx_open = fx_cmd ~= 0 and r.GetToggleCommandStateEx(0, fx_cmd) == 1
local native = r.MIDIEditor_GetActive()

if new == "native" then
  if not fx_open then
    finish("native")
    return
  end
  if not (r.APIExists("JS_Window_Find") and r.APIExists("JS_WindowMessage_Post")) then
    fail("Closing MXS Piano Roll needs the js_ReaScriptAPI extension.\nNothing was changed.")
    return
  end
  local w = r.JS_Window_Find("MXS Piano Roll", true)
  if not w then
    fail("MXS Piano Roll is running, but its window wasn't found.\nNothing was changed.")
    return
  end
  local guid = r.GetExtState("FXPianoRoll", "take")
  local take = guid ~= "" and r.GetMediaItemTakeByGUID(0, guid) or nil
  if not take and r.CountSelectedMediaItems(0) == 0 then
    fail("MXS Piano Roll has no MIDI item open, and none is selected.\nNothing was changed.")
    return
  end
  local before = selected_items()
  if take and r.ValidatePtr2(0, take, "MediaItem_Take*") then select_take_item(take) end
  -- Open the target first: a failed native open leaves MXS Piano Roll running.
  r.Main_OnCommand(40153, 0) -- Item: Open in built-in MIDI editor
  wait(function() return r.MIDIEditor_GetActive() ~= nil end, 2, function(opened)
    if not opened then
      restore_selection(before)
      fail("REAPER's MIDI editor didn't open. MXS Piano Roll remains open.")
      return
    end
    local opened_native = r.MIDIEditor_GetActive()
    if not r.JS_WindowMessage_Post(w, "WM_CLOSE", 0, 0, 0, 0) then
      if opened_native and opened_native ~= native then r.MIDIEditor_OnCommand(opened_native, 2) end
      restore_selection(before)
      fail("MXS Piano Roll didn't accept the close request. The editor choice is unchanged.")
      return
    end
    wait(function() return r.GetToggleCommandStateEx(0, fx_cmd) ~= 1 end, 3, function(closed)
      if not closed then
        if opened_native and opened_native ~= native then r.MIDIEditor_OnCommand(opened_native, 2) end
        restore_selection(before)
        fail("MXS Piano Roll didn't close. The editor choice is unchanged.")
        return
      end
      restore_selection(before)
      finish("native")
    end)
  end)
else
  if fx_cmd == 0 then
    fail("MXS Piano Roll.lua wasn't found (" .. PIANO_ROLL .. ").\nThe editor stays REAPER's.")
    return
  end
  if not native then
    finish("fxpr")
    return
  end
  if not (r.APIExists("JS_Window_Find") and r.APIExists("JS_WindowMessage_Post")) then
    fail("Switching an open editor needs the js_ReaScriptAPI extension.\nNothing was changed.")
    return
  end
  local take = r.MIDIEditor_GetTake(native)
  if not take or not r.ValidatePtr2(0, take, "MediaItem_Take*") then
    fail("REAPER's MIDI editor has no valid take.\nNothing was changed.")
    return
  end
  local before = selected_items()
  local item = r.GetMediaItemTake_Item(take)
  if not r.IsMediaItemSelected(item) then
    r.SetMediaItemSelected(item, true)
    r.UpdateArrange()
  end
  local _, guid = r.GetSetMediaItemTakeInfo_String(take, "GUID", "", false)
  r.SetExtState("FXPianoRoll", "pick", guid, false)
  -- Let MXS Piano Roll bind to the take before closing the native editor.
  if not fx_open then r.Main_OnCommand(fx_cmd, 0) end
  wait(function()
    return r.GetToggleCommandStateEx(0, fx_cmd) == 1 and r.GetExtState("FXPianoRoll", "take") == guid
  end, 3, function(opened)
    if not opened then
      r.DeleteExtState("FXPianoRoll", "pick", false)
      local w = r.JS_Window_Find("MXS Piano Roll", true)
      if w and not fx_open then r.JS_WindowMessage_Post(w, "WM_CLOSE", 0, 0, 0, 0) end
      restore_selection(before)
      fail("MXS Piano Roll didn't open the edited take. REAPER's editor remains open.")
      return
    end
    r.MIDIEditor_OnCommand(native, 2) -- File: Close window
    wait(function() return r.MIDIEditor_GetActive() ~= native end, 3, function(closed)
      if not closed then
        local w = r.JS_Window_Find("MXS Piano Roll", true)
        if w then r.JS_WindowMessage_Post(w, "WM_CLOSE", 0, 0, 0, 0) end
        restore_selection(before)
        fail("REAPER's MIDI editor didn't close. The editor choice is unchanged.")
        return
      end
      restore_selection(before)
      finish("fxpr")
    end)
  end)
end
