-- @description Cycle audio item double-click: Properties, MXS Audio Editor, ItemView
-- @author Max
-- @license MIT
-- @about Assign this Main-section action to a toolbar button. Each press chooses
--   what "Mouse modifier open midi and audio info.lua" opens for audio items.
--   The choice is saved across REAPER sessions. MIDI items keep their own choice.

local section, key = "FXAudioItemEditor", "editor"
local choices = { "properties", "fx", "itemview" }
local labels = {
  properties = "Item Properties",
  fx = "MXS Audio Editor",
  itemview = "NVSD ItemView",
}

local current = reaper.GetExtState(section, key)
local index = 1 -- An unset preference starts on Item Properties.
for i, choice in ipairs(choices) do
  if choice == current then
    index = i
    break
  end
end
local next_choice = choices[index % #choices + 1]
reaper.SetExtState(section, key, next_choice, true)

-- A lit toolbar button means a custom audio view is selected.
local _, _, action_section, command = reaper.get_action_context()
if command and command > 0 then
  reaper.SetToggleCommandState(action_section, command, next_choice == "properties" and 0 or 1)
  reaper.RefreshToolbar2(action_section, command)
end

if reaper.TrackCtl_SetToolTip then
  local x, y = reaper.GetMousePosition()
  reaper.TrackCtl_SetToolTip("Audio item double-click: " .. labels[next_choice], x + 12, y + 20, true)
end
