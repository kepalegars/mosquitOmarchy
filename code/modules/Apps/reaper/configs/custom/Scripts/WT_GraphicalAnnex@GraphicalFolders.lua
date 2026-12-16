reaper.SetExtState('WT Graphical Annex', 'requestPage', 'folders', false) -- persist false
local dir = ({reaper.get_action_context()})[2]:match('^.*[/\\]')
local cmd = reaper.AddRemoveReaScript(true, 0, dir..'WT_GraphicalAnnex.lua', true)
if cmd ~= 0 then
  if reaper.GetToggleCommandState(cmd) == 1 then reaper.Main_OnCommand(cmd, 0) end -- close if running
  reaper.Main_OnCommand(cmd, 0)
end
