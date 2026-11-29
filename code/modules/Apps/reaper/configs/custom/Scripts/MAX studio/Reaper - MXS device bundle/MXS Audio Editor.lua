-- @description MXS Audio Editor
-- @version 0.1.12
-- @author Max
-- @license MIT
-- @about
--   An audio editor in the look of the MXS Chain, Browser and
--   Piano Roll. It shows the audio items of the selected item's track: move, start / end, slide,
--   gain, fades, split, mute, reverse, duplicate, with snapping to an adaptive grid.
--   The research behind it and the feature plan: "MXS Audio Editor - research and plan.md".
--
--   Needs: js_ReaScriptAPI (key handling), SWS (passing keys on to REAPER) - both optional.

local dir = debug.getinfo(1, "S").source:match("^@?(.*[/\\])")
package.path = dir .. "MXS Audio Editor/?.lua;" .. package.path
require("main")
