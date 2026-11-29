-- @noindex
-- @license MIT
-- Key forwarding shared by the MXS Chain, MXS Browser and MXS Piano Roll: a key the script
-- doesn't use goes to REAPER - its keymap (SWS: REAPER's own lookup), else the main window.
-- M: the script's mouse table (ctrl / shift / alt are kept up to date in it).
return function(M)
  local r = reaper
  local HAS_JS = r.APIExists("JS_Window_FromPoint")
  local Keys = { map = {}, loaded = 0 }

  -- REAPER defaults that are not listed in reaper-kb.ini unless overridden
  Keys.defaults = {
    ["1:32"] = 40044,      -- space: play/stop
    ["9:90"] = 40029,      -- ctrl+z: undo
    ["13:90"] = 40030,     -- ctrl+shift+z: redo
    ["9:83"] = 40026,      -- ctrl+s: save project
    ["13:83"] = 40022,     -- ctrl+shift+s: save as
    ["1:13"] = 40073,      -- enter: play/pause
    ["9:89"] = 40030,      -- ctrl+y: redo
    ["9:78"] = 40023,      -- ctrl+n: new project
    ["9:79"] = 40025,      -- ctrl+o: open project
    ["9:82"] = 1013,       -- ctrl+r: record
    ["1:36"] = 40042,      -- home: go to start of project
    ["1:35"] = 40043,      -- end: go to end of project
  }

  -- the real modifier state: gfx.mouse_cap doesn't always carry it for key presses (Linux)
  function Keys.read_mods()
    if r.APIExists("JS_Mouse_GetState") then
      local modifiers = r.JS_Mouse_GetState(4 | 8 | 16) or 0
      local cap = gfx.mouse_cap
      M.ctrl = modifiers & 4 ~= 0 or cap & 4 ~= 0
      M.shift = modifiers & 8 ~= 0 or cap & 8 ~= 0
      M.alt = modifiers & 16 ~= 0 or cap & 16 ~= 0
    end
  end

  -- ctrl+letter arrives as 1..26 or as the letter itself, depending on the platform: make it 1..26
  function Keys.normalize(code)
    if M.ctrl then
      if code >= 97 and code <= 122 then return code - 96 end
      if code >= 65 and code <= 90 then return code - 64 end
    end
    return code
  end

  function Keys.load()
    Keys.map, Keys.loaded = {}, r.time_precise()
    local file = io.open(r.GetResourcePath() .. "/reaper-kb.ini", "r")
    if not file then return end
    for line in file:lines() do
      local mods, key, cmd, sect = line:match("^KEY (%d+) (%d+) (%S+) (%d+)")
      if mods and sect == "0" then Keys.map[mods .. ":" .. key] = cmd end
    end
    file:close()
  end

  -- gfx.getchar() special key codes -> Windows virtual key codes (REAPER uses these on all platforms)
  Keys.special = {
    [6579564] = 46, [6909555] = 45, [1752132965] = 36, [6647396] = 35, [1885828464] = 33, [1885824110] = 34,
    [1818584692] = 37, [30064] = 38, [1919379572] = 39, [1685026670] = 40,
    [8] = 8, [9] = 9, [13] = 13, [27] = 27, [32] = 32,
  }
  for i = 1, 12 do  -- f1..f12
    local code = 0
    for letter in ("f" .. i):gmatch(".") do code = code * 256 + letter:byte() end
    Keys.special[code] = 111 + i
  end
  -- US layout punctuation (unshifted and shifted) -> virtual key
  Keys.punct = {
    [";"] = 186, [":"] = 186, ["="] = 187, ["+"] = 187, [","] = 188, ["<"] = 188, ["-"] = 189, ["_"] = 189,
    ["."] = 190, [">"] = 190, ["/"] = 191, ["?"] = 191, ["`"] = 192, ["~"] = 192, ["["] = 219, ["{"] = 219,
    ["\\"] = 220, ["|"] = 220, ["]"] = 221, ["}"] = 221, ["'"] = 222, ['"'] = 222,
    ["!"] = 49, ["@"] = 50, ["#"] = 51, ["$"] = 52, ["%"] = 53, ["^"] = 54, ["&"] = 55, ["*"] = 56, ["("] = 57, [")"] = 48,
  }

  function Keys.vk(code)
    if Keys.special[code] then return Keys.special[code] end
    if code >= 1 and code <= 26 and M.ctrl then return 64 + code end           -- ctrl+letter
    if code >= 97 and code <= 122 then return code - 32 end                     -- a-z
    if (code >= 65 and code <= 90) or (code >= 48 and code <= 57) then return code end -- A-Z, 0-9
    if code > 32 and code < 127 then return Keys.punct[string.char(code)] end
  end

  -- a readable name for a key (shown when it is forwarded)
  function Keys.name(code, vk)
    local label = ""
    if M.ctrl then label = label .. "Ctrl+" end
    if M.alt then label = label .. "Alt+" end
    if M.shift then label = label .. "Shift+" end
    if vk and vk >= 65 and vk <= 90 then return label .. string.char(vk) end
    if vk and vk >= 48 and vk <= 57 then return label .. string.char(vk) end
    if vk and vk >= 112 and vk <= 123 then return label .. "F" .. (vk - 111) end
    return label .. (vk and ("key " .. vk) or ("char " .. code))
  end

  -- the action the keymap (reaper-kb.ini, main section) or REAPER's common defaults give this key, or nil
  function Keys.command(code)
    if not Keys.ready or r.time_precise() - Keys.loaded > 5 then
      Keys.load()
      Keys.ready = true
    end
    local vk, cmd = Keys.vk(code), nil
    if vk then
      local mods = 1 | (M.shift and 4 or 0) | (M.ctrl and 8 or 0) | (M.alt and 16 or 0)
      local key = mods .. ":" .. vk
      cmd = Keys.map[key] or Keys.defaults[key]
    end
    if not cmd and code > 32 and code < 127 then cmd = Keys.map["0:" .. code] end  -- character bindings
    return cmd
  end

  function Keys.forward(code)
    local vk = Keys.vk(code)
    -- 1) SWS: REAPER runs the action it has for this shortcut (its own keymap lookup: defaults,
    --    overrides, scripts, custom actions), as if the key was pressed in the main window
    if vk and r.APIExists("CF_SendActionShortcut") then
      local mods = (M.ctrl and 4 or 0) | (M.shift and 8 or 0) | (M.alt and 16 or 0)
      local ok = r.CF_SendActionShortcut(r.GetMainHwnd(), 0, vk, mods)
      Keys.last = { text = Keys.name(code, vk) .. (ok and " -> REAPER" or " -> REAPER (no action for it)"), t = r.time_precise() }
      if ok then return end
    end
    -- 2) the keymap file (reaper-kb.ini) + REAPER's common defaults
    local cmd = Keys.command(code)
    if cmd then
      local id = tonumber(cmd) or r.NamedCommandLookup(cmd)
      if id and id ~= 0 then
        r.Main_OnCommand(id, 0)
        Keys.last = { text = Keys.name(code, vk) .. " -> " .. tostring(cmd), t = r.time_precise() }
        return
      end
    end
    -- 3) unknown to us: hand the key press itself to REAPER's main window
    if vk and HAS_JS and r.APIExists("JS_WindowMessage_Post") then
      local main = r.GetMainHwnd()
      r.JS_WindowMessage_Post(main, "WM_KEYDOWN", vk, 0, 0, 0)
      r.JS_WindowMessage_Post(main, "WM_KEYUP", vk, 0, 0, 0)
      Keys.last = { text = Keys.name(code, vk) .. " -> REAPER main window", t = r.time_precise() }
      return
    end
    if HAS_JS then r.JS_Window_SetFocus(r.GetMainHwnd()) end
  end
  return Keys
end
