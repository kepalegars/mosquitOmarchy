-- @description MXS Piano Roll: open or close it for the selected MIDI item
-- @author Max
-- @license MIT
-- Main-section action: toggle MXS Piano Roll for the selected MIDI item.
-- MXS Piano Roll reads the selected MIDI item directly. Closing it uses the
-- installed js_ReaScriptAPI extension; the native-editor close steps from
-- the original script are preserved.

-- MXS Piano Roll's command ID in this installation; elsewhere it is found by its file next to this script
local CUSTOM_EDITOR = "_RS3509e7ce0de9e975c83b53b5f12da808680e6400"

-- which editor: MXS Piano Roll or REAPER's own (set by "MXS Midi Editor.lua")
if reaper.GetExtState("FXMidiEditor", "editor") == "native" then
  if reaper.MIDIEditor_GetActive() then
    reaper.Main_OnCommand(40716, 0)
    reaper.MIDIEditor_LastFocused_OnCommand(2, false)
    return
  end
  local item = reaper.GetSelectedMediaItem(0, 0)
  local take = item and reaper.GetActiveTake(item)
  if take and reaper.TakeIsMIDI(take) then reaper.Main_OnCommand(40153, 0) end -- Item: Open in built-in MIDI editor
  return
end

local editor_command = reaper.NamedCommandLookup(CUSTOM_EDITOR)
if editor_command == 0 then
  local _, script_path = reaper.get_action_context()
  local path = (script_path:match("^(.*[/\\])") or "") .. "MXS Piano Roll.lua"
  if reaper.file_exists(path) then editor_command = reaper.AddRemoveReaScript(true, 0, path, true) or 0 end
end
if editor_command == 0 then
  reaper.ShowMessageBox("Custom MIDI editor action was not found:\n" .. CUSTOM_EDITOR,
    "Toggle custom MIDI editor", 0)
  return
end

-- MXS Piano Roll marks its action as on while its window is running.
if reaper.GetToggleCommandStateEx(0, editor_command) == 1 then
  if reaper.APIExists("JS_Window_Find") and
      reaper.APIExists("JS_WindowMessage_Post") then
    local window = reaper.JS_Window_Find("MXS Piano Roll", true)
    if window and reaper.JS_WindowMessage_Post(window, "WM_CLOSE", 0, 0, 0, 0) then
      return
    end
  end
  reaper.ShowMessageBox("MXS Piano Roll is running, but its window could not be closed.\n" ..
    "Check that js_ReaScriptAPI is installed and the window title is 'MXS Piano Roll'.",
    "Toggle custom MIDI editor", 0)
  return
end

-- Preserve the close behavior of the original script for a native editor.
if reaper.MIDIEditor_GetActive() then
  reaper.Main_OnCommand(40716, 0)
  reaper.MIDIEditor_LastFocused_OnCommand(2, false)
  return
end

local item = reaper.GetSelectedMediaItem(0, 0)
if not item then return end
local take = reaper.GetActiveTake(item)
if not take or not reaper.TakeIsMIDI(take) then return end

reaper.Main_OnCommand(editor_command, 0)
