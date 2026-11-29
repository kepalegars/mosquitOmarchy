-- @description MXS Browser: search (Ctrl+F)
-- @author Max
-- @license MIT
-- @about
--   Bind your search shortcut (Ctrl+F) to this action instead of the browser itself.
--   It opens the MXS Browser if it isn't running, and otherwise switches the running
--   browser to "All results" with the search field active. It finishes immediately, so REAPER
--   never asks to terminate / start a new instance, whatever was remembered for the browser.
local r = reaper
local alive = tonumber(r.GetExtState("FXDeviceBrowser", "alive"))  -- the browser's heartbeat (every second)
if alive and r.time_precise() - alive < 3 then
  r.SetExtState("FXDeviceBrowser", "focus", "search", false)
else
  -- beside this script (ReaPack installs the suite in a folder of its own), else in the Scripts folder
  local here = debug.getinfo(1, "S").source:match("^@(.+)[/\\][^/\\]+$") or ""
  local path = here .. "/MXS Browser.lua"
  if not r.file_exists(path) then path = r.GetResourcePath() .. "/Scripts/MXS Browser.lua" end
  local id = r.AddRemoveReaScript(true, 0, path, true)
  if id and id ~= 0 then r.Main_OnCommand(id, 0) end
end
