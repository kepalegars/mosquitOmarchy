-- MXS Chain device extension API, version 1.
-- A device file returns a table with id, name, description, jsfx, and optional
-- output_param (zero-based), hidden_params, view, multi_map, and category fields.
-- The rack owns installation, drawing, and REAPER parameter links. Device files
-- own their DSP and public slider layout; they never need to edit the rack.

local API = { version = 1, devices = {}, by_desc = {}, errors = {} }

local function valid(device)
  if type(device) ~= "table" then return false, "device must return a table" end
  if type(device.id) ~= "string" or not device.id:match("^[a-z][a-z0-9_]*$") then
    return false, "id must be lowercase letters, digits, and underscores"
  end
  if type(device.name) ~= "string" or device.name == "" then return false, "name is required" end
  if type(device.jsfx) ~= "string" or not device.jsfx:match("^desc:[^\r\n]+") then
    return false, "jsfx must begin with desc:"
  end
  if device.output_param ~= nil and (type(device.output_param) ~= "number" or device.output_param < 0
      or device.output_param % 1 ~= 0) then return false, "output_param must be a zero-based integer" end
  if device.view ~= nil and device.view ~= "wave" and device.view ~= "steps" and device.view ~= "snapshots" and device.view ~= "curve"
      and device.view ~= "scale" and device.view ~= "tuner" and device.view ~= "velocity" then
    return false, "view must be wave, steps, snapshots, curve, scale, tuner, or velocity"
  end
  -- the matrix maps output_param; the view beside it only has to show that
  -- output, which a wave plot and a step grid both do
  if device.multi_map ~= nil and ((device.view ~= "wave" and device.view ~= "steps") or device.output_param == nil
      or type(device.multi_map) ~= "number" or device.multi_map % 1 ~= 0
      or device.multi_map < 1 or device.multi_map > 8) then
    return false, "multi_map requires a wave or steps view, an output_param, and 1-8 mapping slots"
  end
  return true
end

function API.register(device)
  local ok, err = valid(device)
  if not ok then return false, err end
  if API.devices[device.id] then return false, "duplicate id " .. device.id end
  device.desc = device.jsfx:match("^desc:([^\r\n]+)")
  device.fx_name = "JS:FX Device Rack/fxdr_" .. device.id
  device.hidden_params = device.hidden_params or {}
  API.devices[device.id] = device
  API.by_desc[device.desc] = device
  for _, alias in ipairs(device.aliases or {}) do API.by_desc[alias] = device end
  API.ordered = nil
  return true
end

function API.list()
  if API.ordered then return API.ordered end
  local out = {}
  for _, device in pairs(API.devices) do out[#out + 1] = device end
  table.sort(out, function(a, b) return a.name:lower() < b.name:lower() end)
  API.ordered = out
  return out
end

function API.load(script_dir, reaper_api)
  API.devices, API.by_desc, API.errors, API.ordered = {}, {}, {}, nil
  local dir = script_dir .. "/MXS Chain devices"
  local names = {}
  local i = 0
  while true do
    local name = reaper_api.EnumerateFiles(dir, i)
    if not name or name == "" then break end
    if name:match("^[a-z][a-z0-9_]*%.lua$") and name ~= "_api.lua" then
      names[#names + 1] = name
    end
    i = i + 1
  end
  table.sort(names)
  for _, name in ipairs(names) do
    local chunk, load_err = loadfile(dir .. "/" .. name)
    if not chunk then
      API.errors[#API.errors + 1] = name .. ": " .. tostring(load_err)
    else
      local ok, result = pcall(chunk)
      if not ok then
        API.errors[#API.errors + 1] = name .. ": " .. tostring(result)
      else
        local registered, reg_err = API.register(result)
        if not registered then API.errors[#API.errors + 1] = name .. ": " .. reg_err end
      end
    end
  end
  return API
end

function API.install(reaper_api)
  local dir = reaper_api.GetResourcePath() .. "/Effects/FX Device Rack"
  if reaper_api.RecursiveCreateDirectory then reaper_api.RecursiveCreateDirectory(dir, 0) end
  for _, device in ipairs(API.list()) do
    local path = dir .. "/fxdr_" .. device.id
    local file = io.open(path, "rb")
    local old = file and file:read("*a")
    if file then file:close() end
    local data = device.jsfx:gsub("\r\n", "\n") .. "\n"
    if old ~= data then
      file = io.open(path, "wb")
      if file then
        file:write(data)
        file:close()
      else
        API.errors[#API.errors + 1] = "Cannot install " .. path
      end
    end
  end
end

return API
