-- @license MIT
-- Native REAPER parameter links allow one source per destination. This module
-- adds a small, audio-transparent JSFX only when a destination needs several
-- sources or an editable modulation baseline. Every source still reaches the
-- mixer through a native parameter link, so playback and rendering do not
-- depend on the rack window being open.

return function(ctx)
  local r, Mod, Op = ctx.r, ctx.Mod, ctx.Op
  local Route = { selected = nil, cache = {} }
  local INPUTS, BASE, TOTAL_SLOT, TOTAL_MIN, TOTAL_MAX, OUTPUT = 8, 24, 25, 26, 27, 28
  Route.fx_name = "JS:FX Device Rack/fxdr_mod_mixer"

  function Route.install()
    local dir = r.GetResourcePath() .. "/Effects/FX Device Rack"
    r.RecursiveCreateDirectory(dir, 0)
    local parts = { "desc:FXDR Modulation Mixer", "//tags: utility FX Device Rack",
      "// Hidden per-destination mixer. Audio and MIDI pass through unchanged." }
    for i = 1, INPUTS do parts[#parts + 1] = ("slider%d:0<0,1,0.0001>-Input %d"):format(i, i) end
    for i = 1, INPUTS do parts[#parts + 1] = ("slider%d:0<-1,1,0.0001>-Amount %d"):format(8 + i, i) end
    for i = 1, INPUTS do parts[#parts + 1] = ("slider%d:0.5<0,1,0.0001>-Anchor %d"):format(16 + i, i) end
    for _, line in ipairs({
      "slider25:0.5<0,1,0.0001>-Base", "slider26:0<0,8,1>-Total Slot",
      "slider27:0<-1,1,0.0001>-Total Minimum", "slider28:1<-1,1,0.0001>-Total Maximum",
      "slider29:0.5<0,1,0.0001>-Output",
      "in_pin:left input", "in_pin:right input", "out_pin:left output", "out_pin:right output",
      "@init", "ext_noinit = 1;", "@block",
      "while (midirecv(ofs, m1, m2, m3)) ( midisend(ofs, m1, m2, m3); );",
      "v = slider26 >= 1 ? slider27 + slider(floor(slider26 + 0.5)) * (slider28 - slider27) : slider25;",
      "i = 0;", "loop(8, v += (slider(i + 1) - slider(i + 17)) * slider(i + 9); i += 1;);",
      "v = min(1, max(0, v));",
      "abs(v - slider29) > 0.00001 ? ( slider29 = v; sliderchange(slider29); );",
    }) do parts[#parts + 1] = line end
    return ctx.U.write(dir .. "/fxdr_mod_mixer", table.concat(parts, "\n") .. "\n")
  end

  local function key(guid, param)
    return "P_EXT:FXDR_ROUTE_" .. guid:gsub("[^%w]", "") .. "_" .. param
  end
  local function cache_for(tr)
    local t = Route.cache[tr]
    if not t then
      t = {}
      Route.cache[tr] = t
    end
    return t
  end
  local function source_key(link)
    return link.guid .. ":" .. link.param
  end
  function Route.select(guid, param)
    Route.selected = guid and (guid .. ":" .. param) or nil
  end

  function Route.read(tr, target_guid, target_param)
    local k = key(target_guid, target_param)
    local _, raw = r.GetSetMediaTrackInfo_String(tr, k, "", false)
    raw = raw or ""
    local cache = cache_for(tr)
    local entry = cache[k]
    if entry and entry.raw == raw then return entry.route end
    local route
    if raw ~= "" then
      route = { target_guid = target_guid, target_param = target_param, links = {} }
      for line in raw:gmatch("[^\n]+") do
        local helper = line:match("^helper=(.+)$")
        local base = line:match("^base=([%d%.%-eE]+)$")
        local guid, param, mode, low, high, anchor =
          line:match("^link=([^,]+),(%d+),([TM]),([%d%.%-eE]+),([%d%.%-eE]+),([%d%.%-eE]+)$")
        if helper then route.helper = helper end
        if base then route.base = tonumber(base) end
        if guid then
          route.links[#route.links + 1] = { guid = guid, param = tonumber(param),
            mode = mode == "M" and "modify" or "total", low = tonumber(low),
            high = tonumber(high), anchor = tonumber(anchor) }
        end
      end
      if #route.links == 0 then route = nil end
    end
    cache[k] = { raw = raw, route = route }
    return route
  end

  function Route.save(tr, route, persist)
    local k = key(route.target_guid, route.target_param)
    local lines = { "helper=" .. (route.helper or ""),
      ("base=%.9g"):format(route.base or 0.5) }
    for _, link in ipairs(route.links) do
      lines[#lines + 1] = ("link=%s,%d,%s,%.9g,%.9g,%.9g"):format(
        link.guid, link.param, link.mode == "modify" and "M" or "T",
        link.low, link.high, link.anchor or 0.5)
    end
    local raw = #route.links > 0 and table.concat(lines, "\n") or ""
    if persist ~= false then r.GetSetMediaTrackInfo_String(tr, k, raw, true) end
    local _, stored = r.GetSetMediaTrackInfo_String(tr, k, "", false)
    cache_for(tr)[k] = { raw = persist == false and (stored or "") or raw,
      route = #route.links > 0 and route or nil }
    -- Drag frames already update the visible row; rebuild the full target
    -- scan only after the gesture commits.
    if persist ~= false then Mod.matrix_cache = {} end
  end

  function Route.find(route, guid, param)
    if not route then return nil end
    for i, link in ipairs(route.links) do
      if link.guid == guid and link.param == param then return link, i end
    end
  end
  local function copy(route)
    if not route then return nil end
    local out = { target_guid = route.target_guid, target_param = route.target_param,
      helper = route.helper, base = route.base, links = {} }
    for _, link in ipairs(route.links) do
      out.links[#out.links + 1] = { guid = link.guid, param = link.param,
        mode = link.mode, low = link.low, high = link.high, anchor = link.anchor }
    end
    return out
  end
  function Route.current(route)
    if not route then return nil end
    for _, link in ipairs(route.links) do
      if source_key(link) == Route.selected then return link end
    end
    if Route.selected then return nil end
    return route.links[#route.links]
  end
  function Route.has_total(route)
    for _, link in ipairs(route.links) do
      if link.mode == "total" then return true end
    end
    return false
  end

  function Route.helpers(tr, target)
    local out = {}
    if not target or target.kind == "modmix" then return out end
    local count = r.TrackFX_GetNumParams(tr, target.addr) or 0
    for p = 0, count - 1 do
      local mapping = Route.read(tr, target.guid, p)
      if mapping and mapping.helper then out[#out + 1] = mapping.helper end
    end
    return out
  end

  function Route.clear_target(tr, target)
    local count = r.TrackFX_GetNumParams(tr, target.addr) or 0
    for _, helper_guid in ipairs(Route.helpers(tr, target)) do
      local helper = ctx.Op.node(tr, helper_guid)
      if helper then r.TrackFX_Delete(tr, helper.addr) end
    end
    for p = 0, count - 1 do
      local mapping = Route.read(tr, target.guid, p)
      if mapping then
        mapping.links = {}
        Route.save(tr, mapping)
      end
    end
  end

  function Route.remove_source(tr, source_guid)
    ctx.traverse(tr)
    local affected = {}
    for _, target in pairs(ctx.T.nodes) do
      if target.guid ~= source_guid and target.kind == "fx" then
        local count = r.TrackFX_GetNumParams(tr, target.addr) or 0
        for p = 0, count - 1 do
          local mapping = Route.read(tr, target.guid, p)
          if mapping then
            for _, link in ipairs(mapping.links) do
              if link.guid == source_guid then
                affected[#affected + 1] = { target.guid, p, link.param }
              end
            end
          end
        end
      end
    end
    for _, item in ipairs(affected) do
      Route.unmap(tr, source_guid, item[3], item[1], item[2])
    end
  end

  -- Discover an old single native link only when the user changes its routing.
  -- This makes saved projects migrate without rewriting their FX chain on load.
  function Route.discover(tr, target_guid, target_param)
    ctx.traverse(tr)
    for _, source in pairs(ctx.T.nodes) do
      local source_param = source.kind == "macro" and 0
        or (source.extension and source.extension.output_param)
      if source_param ~= nil then
        if source.kind == "macro" then
          for p = 0, 15 do
            local native = Mod.native_link(tr, source.guid, target_guid, target_param, p)
            if native then
              return { guid = source.guid, param = p,
              mode = ctx.macro_mode and ctx.macro_mode(tr, source, p, target_guid, target_param)
                or "total",
              low = native.low, high = native.high, anchor = 0.5 }
            end
          end
        else
          local native = Mod.native_link(tr, source.guid, target_guid, target_param, source_param)
          if native then
            return { guid = source.guid, param = source_param, mode = "total",
            low = native.low, high = native.high, anchor = 0.5 }
          end
        end
      end
    end
  end

  local function disable_link(tr, node, param)
    if not node then return end
    local pre = "param." .. param .. "."
    ctx.scp(tr, node.addr, pre .. "plink.active", 0)
    local lfo = tonumber(ctx.gcp(tr, node.addr, pre .. "lfo.active") or "0") or 0
    local acs = tonumber(ctx.gcp(tr, node.addr, pre .. "acs.active") or "0") or 0
    if lfo == 0 and acs == 0 then ctx.scp(tr, node.addr, pre .. "mod.active", 0) end
  end

  function Route.apply(tr, route)
    ctx.traverse(tr)
    local target = ctx.T.nodes[route.target_guid]
    if not target then return false, "target missing" end
    if #route.links == 0 then
      local mixer = route.helper and ctx.T.nodes[route.helper]
      local dst, dp
      if mixer then dst, dp = ctx.hop_endpoint(tr, mixer.parent, target, route.target_param, false) end
      disable_link(tr, dst, dp)
      if route.helper then
        Op.delete(tr, route.helper)
        route.helper = nil
      end
      Route.save(tr, route)
      return true
    end
    if not Route.install() then return false, "cannot install modulation mixer" end
    local mixer = route.helper and ctx.T.nodes[route.helper]
    if not mixer then
      route.helper = Op.add(tr, Route.fx_name, target.parent and target.parent.guid,
        target.pos, true)
      if not route.helper then return false, "cannot add modulation mixer" end
      ctx.traverse(tr)
      mixer, target = ctx.T.nodes[route.helper], ctx.T.nodes[route.target_guid]
    end
    if not mixer or mixer.parent ~= target.parent then return false, "mixer moved away from target" end
    for slot = 1, INPUTS do
      disable_link(tr, mixer, slot - 1)
      r.TrackFX_SetParam(tr, mixer.addr, 8 + slot - 1, 0)
    end
    local total_slot, total_min, total_max = 0, 0, 1
    for slot, link in ipairs(route.links) do
      if slot > INPUTS then return false, "too many modulation sources" end
      local src, sp, dst, dp = Mod.endpoints(tr, link.guid, mixer.guid, slot - 1, true, link.param)
      if not src or not dst or not ctx.set_link(tr, dst, dp, src, sp, 1, 0) then
        return false, "source link failed"
      end
      r.TrackFX_SetParam(tr, mixer.addr, 16 + slot - 1, link.anchor or 0.5)
      if link.mode == "total" then
        total_slot, total_min, total_max = slot, link.low, link.high
      else
        r.TrackFX_SetParam(tr, mixer.addr, 8 + slot - 1, link.high - link.low)
      end
    end
    r.TrackFX_SetParam(tr, mixer.addr, BASE, route.base or 0.5)
    r.TrackFX_SetParam(tr, mixer.addr, TOTAL_SLOT, total_slot)
    r.TrackFX_SetParam(tr, mixer.addr, TOTAL_MIN, total_min)
    r.TrackFX_SetParam(tr, mixer.addr, TOTAL_MAX, total_max)
    local src, sp, dst, dp = Mod.endpoints(tr, mixer.guid, target.guid, route.target_param,
      true, OUTPUT)
    if not src or not dst or not ctx.set_link(tr, dst, dp, src, sp, 1, 0) then
      return false, "destination link failed"
    end
    Route.save(tr, route)
    return true
  end

  function Route.assign(tr, source_guid, source_param, target_guid, target_param,
      mode, low, high, persist)
    local previous = copy(Route.read(tr, target_guid, target_param))
    local route = copy(previous)
    local old_native
    if not route then
      route = { target_guid = target_guid, target_param = target_param,
        base = nil, links = {} }
      old_native = Route.discover(tr, target_guid, target_param)
      if old_native then route.links[1] = old_native end
      local target = ctx.Op.node(tr, target_guid)
      if not target then return false end
      route.base = r.TrackFX_GetParamNormalized(tr, target.addr, target_param)
    end
    local link = Route.find(route, source_guid, source_param)
    local changed_structure = not link or link.mode ~= mode
    if not link then
      if #route.links >= INPUTS and not (mode == "total" and Route.has_total(route)) then
        return false
      end
      local source = ctx.Op.node(tr, source_guid)
      if not source then return false end
      link = { guid = source_guid, param = source_param,
        anchor = r.TrackFX_GetParamNormalized(tr, source.addr, source_param) }
      route.links[#route.links + 1] = link
    end
    link.mode, link.low, link.high = mode, low, high
    local replaced_totals = {}
    if mode == "total" then
      for i = #route.links, 1, -1 do
        local prior = route.links[i]
        if prior ~= link and prior.mode == "total" then
          table.remove(route.links, i)
          replaced_totals[#replaced_totals + 1] = prior
          changed_structure = true
        end
      end
    end
    local ok, err
    if not changed_structure and route.helper then
      local mixer = ctx.Op.node(tr, route.helper)
      if mixer then
        for slot, item in ipairs(route.links) do
          if item == link then
            if mode == "modify" then
              r.TrackFX_SetParam(tr, mixer.addr, 8 + slot - 1, high - low)
            else
              r.TrackFX_SetParam(tr, mixer.addr, TOTAL_MIN, low)
              r.TrackFX_SetParam(tr, mixer.addr, TOTAL_MAX, high)
            end
            Route.save(tr, route, persist)
            Route.select(source_guid, source_param)
            return true
          end
        end
      end
    end
    ok, err = Route.apply(tr, route)
    if not ok then
      if previous then
        Route.apply(tr, previous)
      else
        if route.helper then
          local _, _, dst, dp = Mod.endpoints(tr, route.helper, target_guid,
            target_param, false, OUTPUT)
          disable_link(tr, dst, dp)
          Op.delete(tr, route.helper)
        end
        if old_native then
          local src, sp, dst, dp = Mod.endpoints(tr, old_native.guid, target_guid,
            target_param, true, old_native.param)
          if src and dst then
            ctx.set_link(tr, dst, dp, src, sp,
            old_native.high - old_native.low, old_native.low)
          end
        end
      end
      return false, err
    end
    for _, prior in ipairs(replaced_totals) do
      if ctx.drop_macro then ctx.drop_macro(tr, target_guid, target_param, prior) end
    end
    Route.select(source_guid, source_param)
    return true
  end

  function Route.unmap(tr, source_guid, source_param, target_guid, target_param)
    local previous = copy(Route.read(tr, target_guid, target_param))
    local route = copy(previous)
    local link, index = Route.find(route, source_guid, source_param)
    if not link then return false end
    table.remove(route.links, index)
    local ok, err = Route.apply(tr, route)
    if ok then
      if ctx.drop_macro then ctx.drop_macro(tr, target_guid, target_param, link) end
    elseif previous then
      Route.apply(tr, previous)
    end
    return ok, err
  end

  -- what the mixer outputs now, worked out as its @block works it out (the base, or the
  -- Total source within its range, plus each Modify source's distance from its anchor times
  -- its amount), from the sources' values: the knob's live value, whether or not REAPER is
  -- processing the track at the moment
  function Route.output(tr, route)
    if not route then return nil end
    local v = route.base or 0.5
    for _, link in ipairs(route.links) do
      if link.mode == "total" then
        local src = Op.node(tr, link.guid)
        if not src then return nil end
        v = link.low + r.TrackFX_GetParamNormalized(tr, src.addr, link.param) * (link.high - link.low)
      end
    end
    for _, link in ipairs(route.links) do
      if link.mode ~= "total" then
        local src = Op.node(tr, link.guid)
        if not src then return nil end
        v = v + (r.TrackFX_GetParamNormalized(tr, src.addr, link.param) - (link.anchor or 0.5)) * (link.high - link.low)
      end
    end
    return math.min(1, math.max(0, v))
  end

  function Route.set_base(tr, route, value, persist)
    if not route or Route.has_total(route) then return false end
    local mixer = route.helper and Op.node(tr, route.helper)
    if not mixer then return false end
    route.base = math.max(0, math.min(1, value))
    r.TrackFX_SetParam(tr, mixer.addr, BASE, route.base)
    if persist ~= false then Route.save(tr, route) end
    return true
  end

  return Route
end
