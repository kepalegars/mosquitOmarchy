-- @license MIT
-- Rack drawing. Part of MXS Chain.

local ctx = ...
local r, HAS_IDENT, floor, max, min = ctx.r, ctx.HAS_IDENT, ctx.floor, ctx.max, ctx.min
local abs, clamp, State, cfg, MACRO_COUNT = ctx.abs, ctx.clamp, ctx.State, ctx.cfg, ctx.MACRO_COUNT
local MACRO_SELECTOR, MX, D, px, SK, C = ctx.MACRO_SELECTOR, ctx.MX, ctx.D, ctx.px, ctx.SK, ctx.C
local mix, shade, col, rect, inrect = ctx.mix, ctx.shade, ctx.col, ctx.rect, ctx.inrect
local rrect, rframe, text, M, button = ctx.rrect, ctx.rframe, ctx.text, ctx.M, ctx.button
local Drag, scp, rack_state = ctx.Drag, ctx.scp, ctx.rack_state
local save_rack_state, PALETTE, macro_color = ctx.save_rack_state, ctx.PALETTE, ctx.macro_color
local macro_name, selected_chain, queue = ctx.macro_name, ctx.selected_chain, ctx.queue
local select_only, Op, apply_solo, add_fx = ctx.select_only, ctx.Op, ctx.apply_solo, ctx.add_fx
local Menu, popup, macros_width, knob_cell = ctx.Menu, ctx.popup, ctx.macros_width, ctx.knob_cell
local hbar, draw_titlebar, draw_collapsed = ctx.hbar, ctx.draw_titlebar, ctx.draw_collapsed
local draw_device, draw_list = ctx.draw_device, ctx.draw_list

---------------------------------------------------------------------------
-- Rack drawing
---------------------------------------------------------------------------

local function draw_macros(tr, R, st, x, y, w, h)
  rrect(x, y, w, h, D.round, C.device)
  if not R.macro then
    if button("mk" .. R.guid, x + px(10), y + h / 2 - px(10), w - px(20), px(20), "Enable macros", false) then
      queue("Add rack macros", function() Op.ensure_macros(tr, R.guid) end)
    end
    return
  end
  -- button row: Map, Rand, -, +
  local bx, by, bh = x + px(4), y + px(3), D.mtop - px(6)
  if button("mm" .. R.guid, bx, by, px(40), bh, "Map", st.map_mode and Mod.blink(), false, C.map) then
    Mod.macro_map(st)
  end
  if inrect(M.x, M.y, bx, by, px(40), bh) then State.status = "Map mode: select a macro, then click parameters" end
  bx = bx + px(44)
  if button("mr" .. R.guid, bx, by, px(44), bh, "Rand", false) then
    local used = {}
    for _, map in ipairs(st.maps) do used[map.k] = true end
    for k in pairs(used) do r.TrackFX_SetParamNormalized(tr, R.macro.addr, k - 1, math.random()) end
    r.Undo_OnStateChangeEx2(0, "Randomize macros", 2, -1)
  end
  bx = bx + px(48)
  if button("m-" .. R.guid, bx, by, px(18), bh, "−", false, st.n <= 1) then
    st.n = st.n - 1
    save_rack_state(tr, R, st)
  end
  bx = bx + px(20)
  if button("m+" .. R.guid, bx, by, px(18), bh, "+", false, st.n >= MACRO_COUNT) then
    st.n = st.n + 1
    save_rack_state(tr, R, st)
  end

  local _, rows, cols = macros_width(st, h + 2 * D.pad)
  local gx = x + px(4)
  local gy = y + D.mtop
  for k = 1, st.n do
    local ci, ri = (k - 1) % cols, floor((k - 1) / cols)
    if ri < rows then
      local cx, cy = gx + ci * D.cellw, gy + ri * D.cellh
      local id = "mc" .. R.guid .. k
      local v = r.TrackFX_GetParamNormalized(tr, R.macro.addr, k - 1)
      local base, live = Mod.modulated(tr, R.macro.addr, k - 1)
      if base then v = base end
      local function touch_targets()
        for _, map in ipairs(st.maps) do
          if map.k == k then State.Ghost.touch(tr, State.tree.nodes[map.guid]) end
        end
      end
      local setter = function(new_value, commit)
        if new_value then
          if cfg.yabridge_fix and State.active and State.active.id == id and Drag.now - State.active.started >= State.Ghost.open_delay then
            touch_targets()
          end
          r.TrackFX_SetParamNormalized(tr, R.macro.addr, k - 1, new_value)
        end
        if commit then
          if cfg.yabridge_fix and State.active and State.active.id == id and State.active.changed then
            touch_targets()
            r.TrackFX_SetParamNormalized(tr, R.macro.addr, k - 1, State.active.v)
          end
          r.Undo_OnStateChangeEx2(0, "Adjust " .. macro_name(st, k), 2, -1)
        end
      end
      local fmt = function()
        return tostring(floor(r.TrackFX_GetParamNormalized(tr, R.macro.addr, k - 1) * 127 + 0.5))
      end
      -- a modulator mapped to this macro (Envelope MIDI, an LFO): as any mapped knob -- the knob is its base,
      -- the arc where it is modulated to, the depth handle and the badge (device_view.lua)
      local info, inp, can_drag
      info, inp, setter, can_drag = Drag.mapped_knob(tr, R.macro, k - 1, id, macro_name(st, k), cx, cy, nil, setter)
      if info.route or info.control then v, live = info.v, info.live end
      -- (a modulator armed -- Envelope MIDI, an LFO, in this rack or elsewhere on the track: a click maps it
      -- to this macro, device_view.lua)
      local mod_mode = Mod.armed and Mod.armed.tr == tr and Mod.armed.guid ~= R.macro.guid and "mod" or nil
      local hover, clicked = knob_cell(tr, id, cx, cy, macro_name(st, k), v, fmt, not R.enabled or info.mapped_total, setter,
        not st.map_mode and not mod_mode and can_drag, macro_color(st, k), 0, nil, nil, nil, nil, live)
      Drag.map_draw(tr, R.macro, k - 1, info, id, cx, cy, D.cellw, "knob", inp, info.v, hover)
      if hover and M.lpress and not mod_mode then Route.select(R.macro.guid, k - 1) end
      if mod_mode then Drag.map_target(tr, R.macro, k - 1, macro_name(st, k), cx, cy, D.cellw, D.cellh, hover, clicked, "mod") end
      if st.map_mode then
        rframe(cx + 1, cy + 1, D.cellw - 2, D.cellh - 2, px(3), st.map_sel == k and C.map or C.dim)
        if clicked then st.map_sel = k end
      end
      local auto = Op.macro_automated(tr, R, k)
      if auto then Op.auto_dot(cx + px(6), cy + px(7)) end
      if hover and not mod_mode then
        local count = 0
        for _, map in ipairs(st.maps) do
          if map.k == k then count = count + 1 end
        end
        State.status = macro_name(st, k) .. " (" .. count .. " mapped)" .. (auto and "  - automated" or "")
        if M.rpress and not State.active then State.menu_req = { kind = "macro", R = R, k = k } end
      end
    end
  end
end

function Menu.macro_menu(tr, R, k)
  local st = rack_state(tr, R)
  local colors = { { "Default (theme)", function()
    st.colors[k] = nil
    save_rack_state(tr, R, st)
  end,
    checked = not st.colors[k] } }
  for i, c in ipairs(PALETTE) do
    colors[#colors + 1] = { c[1], function()
      st.colors[k] = i
      save_rack_state(tr, R, st)
    end, checked = st.colors[k] == i }
  end
  local items = {
    { "Rename…", function()
        local ok, v = Modal.inputs("Rename macro", 1, "Name:,extrawidth=120", macro_name(st, k))
        if ok then
          st.names[k] = v ~= "" and v or nil
          save_rack_state(tr, R, st)
        end
      end },
    { "Color", nil, sub = colors },
    "-",
  }
  local any = false
  for _, map in ipairs(st.maps) do
    if map.k == k then
      any = true
      local d = State.tree.nodes[map.guid]
      local pname = "?"
      if d then
        local _, pn = r.TrackFX_GetParamName(tr, d.addr, map.p, "")
        pname = d.name .. ": " .. pn
      end
      items[#items + 1] = { "Unmap " .. pname, function() Op.unmap_macro(tr, R, st, map) end }
    end
  end
  if not any then items[#items + 1] = { "No parameters mapped (use Map, or right-click a parameter)", nil, disabled = true } end
  popup(items)
end

function Menu.chain_menu(tr, R, ch)
  local st = rack_state(tr, R)
  local items = {
    { "Rename…", function()
        local ok, v = Modal.inputs("Rename chain", 1, "Name:,extrawidth=120", ch.node.name)
        if ok then
          scp(tr, ch.node.addr, "renamed_name", v)
          r.Undo_OnStateChangeEx2(0, "Rename chain", 2, -1)
        end
      end, disabled = ch.series },
    { "Duplicate", function()
        queue("Duplicate chain", function()
          Op.duplicate(tr, ch.guid)
          Op.fix_parallel(tr, R.guid)
        end)
      end, disabled = ch.series },
    { "Delete", function()
        queue("Delete chain", function()
          Op.delete(tr, ch.guid)
          Op.fix_parallel(tr, R.guid)
        end)
      end, disabled = ch.series },
    "-",
    { "Wrap in chain (enables volume/pan)", function()
        queue("Wrap FX in chain", function()
          local cg = Op.wrap_bare(tr, R.guid, ch.guid)
          if cg then st.sel = cg end
        end)
      end, disabled = not ch.bare },
    { "Add chain", function()
        queue("Add rack chain", function()
          local chain = Op.add_chain(tr, R.guid)
          if chain then
            st.sel = chain
            save_rack_state(tr, R, st)
          end
        end)
      end },
  }
  popup(items)
end

local function chain_display_name(ch, i)
  if ch.series then return "Chain" end
  local n = ch.node.name
  if not ch.bare and not ch.node.renamed then n = "Chain " .. i end
  return n
end

local function draw_chainlist(tr, R, st, x, y, w, h)
  rrect(x, y, w, h, D.round, C.device)
  local rh = D.rowh
  text("Chains", x + px(6), y, w - px(40), rh, C.dim, 4, 2)
  local aid = "ca+" .. R.guid
  if button(aid, x + w - px(22), y + px(2), px(18), rh - px(4), "+", false) then
    queue("Add rack chain", function()
      local chain = Op.add_chain(tr, R.guid)
      if chain then
        st.sel = chain
        save_rack_state(tr, R, st)
      end
    end)
  end
  if inrect(M.x, M.y, x + w - px(22), y, px(18), rh) then State.status = "Add chain" end

  local list_y, list_h = y + rh, h - rh
  local visible = max(1, floor(list_h / rh))
  local drop = { R = R, x = x, y = list_y, w = w, h = list_h, rows = {} }
  State.drops[#State.drops + 1] = drop
  local nrows = #R.chains
  st.cscroll = clamp(st.cscroll, 0, max(0, nrows - visible))
  if M.wheel ~= 0 and inrect(M.x, M.y, x, list_y, w, list_h) and nrows > visible then
    st.cscroll = clamp(st.cscroll + (M.wheel > 0 and -1 or 1), 0, nrows - visible)
    State.wheel_used = true
  end
  local cur = selected_chain(R, st)
  for i = 1 + st.cscroll, min(nrows, st.cscroll + visible) do
    local ch = R.chains[i]
    local ry = list_y + (i - 1 - st.cscroll) * rh
    drop.rows[#drop.rows + 1] = { ch = ch, y = ry, h = rh }
    local is_sel = ch == cur
    if is_sel then rect(x + 1, ry, w - 2, rh, mix(C.device, C.accent, 0.25)) end
    local mx = ch.mixer
    local rid = "cr" .. ch.guid

    -- activator
    local act = mx and r.TrackFX_GetParam(tr, mx.addr, MX.ACT) >= 0.5
    if ch.bare then act = ch.node.enabled end
    local ax, ay, as = x + px(5), ry + floor((rh - px(12)) / 2), px(12)
    local aid2 = "cact" .. ch.guid
    local ahover = inrect(M.x, M.y, ax, ay, as, as) and (not State.active or State.active.id == aid2)
    if ahover and M.lpress and not State.active then State.active = { id = aid2 } end
    if ahover and M.lrel and State.active and State.active.id == aid2 then
      if mx then
        r.TrackFX_SetParam(tr, mx.addr, MX.ACT, act and 0 or 1)
      elseif ch.bare then r.TrackFX_SetEnabled(tr, ch.node.addr, not act) end
      r.Undo_OnStateChangeEx2(0, "Toggle chain activator", 2, -1)
    end
    if ahover then State.status = "Chain activator" end
    if SK.on() then
      SK.power(C, ax + as / 2, ay + as / 2, px(5), act, ahover)
    elseif act then
      rrect(ax, ay, as, as, px(2), (mx and C.on) or C.dim)
    else rframe(ax, ay, as, as, px(2), ahover and C.text or C.dim) end
    if mx and Op.automated(tr, mx.guid, MX.ACT) then Op.auto_dot(ax + as - px(1), ay + px(1)) end
    if ch.bare and HAS_IDENT then
      local p = r.TrackFX_GetParamFromIdent(tr, ch.node.addr, ":bypass")
      if p and p >= 0 and Op.automated(tr, ch.node.guid, p) then
        Op.auto_dot(ax + as - px(1), ay + px(1))
      end
    end

    -- solo, volume, pan (right aligned)
    local px_ = x + w - px(4) - px(34)
    local vx = px_ - px(4) - px(58)
    local sx = vx - px(4) - px(16)
    local bh = rh - px(6)
    if mx then
      local solo = r.TrackFX_GetParam(tr, mx.addr, MX.SOLO) >= 0.5
      if button("cs" .. ch.guid, sx, ry + px(3), px(16), bh, "S", solo, false, C.solo) then
        r.TrackFX_SetParam(tr, mx.addr, MX.SOLO, solo and 0 or 1)
        apply_solo(tr, R)
        r.Undo_OnStateChangeEx2(0, "Solo chain", 2, -1)
      end
      if Op.automated(tr, mx.guid, MX.SOLO) then Op.auto_dot(sx + px(15), ry + px(3)) end
      local db = r.TrackFX_GetParam(tr, mx.addr, MX.VOL)
      local vlabel = db <= -69.95 and "-inf" or string.format("%.1f", db)
      local vh = hbar(tr, "cv" .. ch.guid, vx, ry + px(3), px(58), bh, (db + 70) / 76, vlabel, false,
        function(new_value, commit)
          if new_value then r.TrackFX_SetParam(tr, mx.addr, MX.VOL, new_value * 76 - 70) end
          if commit then r.Undo_OnStateChangeEx2(0, "Chain volume", 2, -1) end
        end, 70 / 76)
      if vh then State.status = "Chain volume " .. vlabel .. " dB (double-click: 0 dB)" end
      local pan = r.TrackFX_GetParam(tr, mx.addr, MX.PAN)
      local plabel = abs(pan) < 0.5 and "C" or (string.format("%d", abs(pan)) .. (pan < 0 and "L" or "R"))
      local ph = hbar(tr, "cp" .. ch.guid, px_, ry + px(3), px(34), bh, (pan + 50) / 100, plabel, true,
        function(new_value, commit)
          if new_value then r.TrackFX_SetParam(tr, mx.addr, MX.PAN, floor(new_value * 100 - 50 + 0.5)) end
          if commit then r.Undo_OnStateChangeEx2(0, "Chain pan", 2, -1) end
        end, 0.5)
      if ph then State.status = "Chain pan " .. plabel .. " (double-click: center)" end
    elseif not ch.series then
      text("no mixer", vx, ry, px_ + px(34) - vx, rh, C.dim, 5, 2)
    end

    -- name (click selects, double-click renames)
    local nx = ax + as + px(5)
    local nw = sx - nx - px(4)
    text(chain_display_name(ch, i), nx, ry, nw, rh, (act or ch.series) and C.text or C.dim, 4, 2)
    local nhover = inrect(M.x, M.y, nx, ry, nw, rh)
    if nhover and M.lpress and not State.active then
      State.active = { id = rid, chain = not ch.series and not ch.bare and ch.guid, rack = R.guid, x0 = M.x, y0 = M.y }
      st.sel = ch.guid
      save_rack_state(tr, R, st)
      if M.dbl and not ch.series then
        local ok, v = Modal.inputs("Rename chain", 1, "Name:,extrawidth=120", chain_display_name(ch, i))
        if ok then
          scp(tr, ch.node.addr, "renamed_name", v)
          r.Undo_OnStateChangeEx2(0, "Rename chain", 2, -1)
        end
      end
    end
    if inrect(M.x, M.y, x, ry, w, rh) and M.rpress and not State.active then
      State.menu_req = { kind = "chain", R = R, ch = ch }
    end
  end

  -- empty space below the chains: double-click adds a chain
  local rows_end = list_y + (min(nrows, st.cscroll + visible) - st.cscroll) * rh
  if inrect(M.x, M.y, x, rows_end, w, list_y + list_h - rows_end) and M.lpress and not State.active then
    State.active = { id = "cl_empty" }
    if M.dbl then
      queue("Add rack chain", function()
        local chain = Op.add_chain(tr, R.guid)
        if chain then
          st.sel = chain
          local R2 = Op.node(tr, R.guid)
          if R2 then save_rack_state(tr, R2, st) end
        end
      end)
    end
  end
  if inrect(M.x, M.y, x, rows_end, w, list_y + list_h - rows_end) and not State.active then
    State.status = "Double-click to add a chain, or drop a device here"
  end
end

local MACRO_SELMAP = 17      -- macro JSFX parameter: macro that drives the chain selector (0 = none)

local function draw_zones(tr, R, st, x, y, w, h)
  rrect(x, y, w, h, D.round, C.device)
  local rh = D.rowh
  local zx, zw = x + px(6), w - px(12)
  local function X(v) return zx + v / 128 * zw end
  local function V(mx_) return clamp((mx_ - zx) / zw * 128, 0, 127) end

  if not R.macro then
    if button("zm" .. R.guid, x + px(8), y + h / 2 - px(10), w - px(16), px(20), "Enable zones", false) then
      queue("Add rack macros", function()
        Op.ensure_macros(tr, R.guid)
        Op.link_all_selectors(tr, R.guid)
      end)
    end
    return
  end

  -- ruler + chain selector
  local selmap = floor(r.TrackFX_GetParam(tr, R.macro.addr, MACRO_SELMAP) + 0.5)
  local selv = r.TrackFX_GetParamNormalized(tr, R.macro.addr, MACRO_SELECTOR) * 127
  if selmap >= 1 then selv = r.TrackFX_GetParamNormalized(tr, R.macro.addr, selmap - 1) * 127 end
  rect(zx, y + rh - px(5), zw, 1, C.dim)
  for t = 0, 127, 8 do rect(X(t), y + rh - px(t % 32 == 0 and 9 or 7), 1, px(t % 32 == 0 and 5 or 3), C.dim) end
  local sid = "zsel" .. R.guid
  local shover = inrect(M.x, M.y, zx - px(4), y, zw + px(8), rh) and (not State.active or State.active.id == sid)
  if shover and M.lpress and not State.active then State.active = { id = sid } end
  if State.active and State.active.id == sid then
    if M.lb then
      local v = floor(V(M.x) + 0.5)
      -- when mapped, moving the selector moves its macro
      r.TrackFX_SetParamNormalized(tr, R.macro.addr, selmap >= 1 and selmap - 1 or MACRO_SELECTOR, v / 127)
      selv = v
      State.active.changed = true
    end
    if M.lrel and State.active.changed then r.Undo_OnStateChangeEx2(0, "Chain selector", 2, -1) end
  end
  if shover or (State.active and State.active.id == sid) then Drag.want_cur = { 32644 } end
  if shover then
    State.status = ("Chain selector: %d%s   (right-click: map to macro)"):format(floor(selv + 0.5),
      selmap >= 1 and ("  - " .. macro_name(st, selmap)) or "")
    if M.rpress and not State.active then State.menu_req = { kind = "selmap", R = R } end
  end
  local sxp = floor(X(selv + 0.5))
  col(selmap >= 1 and (macro_color(st, selmap) or C.map) or C.accent)
  gfx.triangle(sxp - px(5), y + px(3), sxp + px(5), y + px(3), sxp, y + px(10))
  gfx.line(sxp - px(5), y + px(3), sxp, y + px(10), 1)
  gfx.line(sxp + px(5), y + px(3), sxp, y + px(10), 1)

  local list_y = y + rh
  local visible = max(1, floor((h - rh) / rh))
  for i = 1 + st.cscroll, min(#R.chains, st.cscroll + visible) do
    local ch = R.chains[i]
    local ry = list_y + (i - 1 - st.cscroll) * rh
    local mx = ch.mixer
    if mx then
      local lo = r.TrackFX_GetParam(tr, mx.addr, MX.ZLO)
      local hi = r.TrackFX_GetParam(tr, mx.addr, MX.ZHI)
      local flo = r.TrackFX_GetParam(tr, mx.addr, MX.FLO)
      local fhi = r.TrackFX_GetParam(tr, mx.addr, MX.FHI)
      -- a narrow upper fade section and the lower main zone
      local ftop, fh = ry + px(2), px(5)
      local mtop = ftop + fh + px(1)
      local mh = ry + rh - px(2) - mtop
      local bx0, bx1 = floor(X(lo) + 0.5), floor(X(hi + 1) + 0.5)
      local zid = "zone" .. ch.guid
      local hover = inrect(M.x, M.y, bx0 - px(5), ry, bx1 - bx0 + px(10), rh) and (not State.active or State.active.id == zid)
      local mode
      if hover and not State.active then
        local p0, p1 = X(lo + flo), X(hi + 1 - fhi)
        if M.y < mtop then
          mode = abs(M.x - p0) <= abs(M.x - p1) and "flo" or "fhi"
        elseif M.x < bx0 + px(5) then
          mode = "lo"
        elseif M.x > bx1 - px(5) then
          mode = "hi"
        else mode = "move" end
      elseif State.active and State.active.id == zid then mode = State.active.mode end
      if mode then
        Drag.want_cur = ({ lo = { 32644, "arrange_leftresize" }, hi = { 32644, "arrange_rightresize" },
          flo = { 32644, "arrange_fadein" }, fhi = { 32644, "arrange_fadeout" }, move = { 32646, "arrange_move" } })[mode]
      end
      if hover and M.lpress and not State.active then
        State.active = { id = zid, mode = mode, x0 = M.x, lo = lo, hi = hi, flo = flo, fhi = fhi }
      end
      if State.active and State.active.id == zid then
        if M.lb then
          local delta = floor((M.x - State.active.x0) / zw * 128 + 0.5)
          local gesture = State.active
          local nlo, nhi, nflo, nfhi = gesture.lo, gesture.hi, gesture.flo, gesture.fhi
          if gesture.mode == "move" then
            delta = clamp(delta, -gesture.lo, 127 - gesture.hi)
            nlo, nhi = gesture.lo + delta, gesture.hi + delta
          elseif gesture.mode == "lo" then
            nlo = clamp(gesture.lo + delta, 0, gesture.hi)
          elseif gesture.mode == "hi" then
            nhi = clamp(gesture.hi + delta, gesture.lo, 127)
          elseif gesture.mode == "flo" then
            nflo = clamp(gesture.flo + delta, 0, gesture.hi - gesture.lo - gesture.fhi)
          elseif gesture.mode == "fhi" then nfhi = clamp(gesture.fhi - delta, 0, gesture.hi - gesture.lo - gesture.flo) end
          nflo = min(nflo, nhi - nlo)
          nfhi = min(nfhi, nhi - nlo - nflo)
          r.TrackFX_SetParam(tr, mx.addr, MX.ZLO, nlo)
          r.TrackFX_SetParam(tr, mx.addr, MX.ZHI, nhi)
          r.TrackFX_SetParam(tr, mx.addr, MX.FLO, nflo)
          r.TrackFX_SetParam(tr, mx.addr, MX.FHI, nfhi)
          lo, hi, flo, fhi = nlo, nhi, nflo, nfhi
          bx0, bx1 = floor(X(lo) + 0.5), floor(X(hi + 1) + 0.5)
          State.active.changed = true
        end
        if M.lrel and State.active.changed then r.Undo_OnStateChangeEx2(0, "Chain zone", 2, -1) end
      end
      if hover then
        State.status = ("Zone %d-%d   fade in %d / out %d   (drag the top bar's edges for fades)"):format(lo, hi, flo, fhi)
      end
      local on = hover or (State.active and State.active.id == zid)
      local zc = on and mix(C.accent, C.text, 0.25) or C.accent
      bx1 = max(bx1, bx0 + 1)
      rect(bx0, mtop, bx1 - bx0, mh, zc, 0.45)
      if on then
        rect(bx0, mtop, 1, mh, C.text, 0.7)
        rect(bx1 - 1, mtop, 1, mh, C.text, 0.7)
      end
      -- the fades: each column as high as the slope there, its top pixel by the remainder (antialiased)
      local p0, p1 = X(lo + flo), X(hi + 1 - fhi)
      local base = ftop + fh
      rect(bx0, base - 1, bx1 - bx0, 1, zc, 0.5)
      local run
      for xx = bx0, bx1 do
        local fraction = 0
        if xx < bx1 then
          local c = xx + 0.5
          fraction = min(1, p0 > bx0 and (c - bx0) / (p0 - bx0) or 1, p1 < bx1 and (bx1 - c) / (bx1 - p1) or 1)
        end
        if fraction >= 1 then
          run = run or xx
        else
          if run then
            rect(run, ftop, xx - run, fh, zc, 0.9)
            run = nil
          end
          if fraction > 0 then
            local hh = fraction * fh
            local full = floor(hh)
            if full > 0 then rect(xx, base - full, 1, full, zc, 0.9) end
            if hh > full then rect(xx, base - full - 1, 1, 1, zc, 0.9 * (hh - full)) end
          end
        end
      end
      -- where a fade reaches full (its apex): a brighter tick the fade bar's height
      local apex = mix(zc, { 1, 1, 1 }, 0.55)
      if flo > 0 then rect(clamp(floor(p0 + 0.5), bx0, bx1 - 1), ftop, 1, fh, apex, 0.95) end
      if fhi > 0 then rect(clamp(floor(p1 + 0.5) - 1, bx0, bx1 - 1), ftop, 1, fh, apex, 0.95) end
    end
  end
  rect(sxp, list_y, 1, h - rh, C.accent, 0.8)
end

function Menu.selmap(tr, R)
  local st = rack_state(tr, R)
  if not R.macro then return end
  local cur = floor(r.TrackFX_GetParam(tr, R.macro.addr, MACRO_SELMAP) + 0.5)
  local items = { { "Not mapped", function()
      r.TrackFX_SetParam(tr, R.macro.addr, MACRO_SELMAP, 0)
      r.Undo_OnStateChangeEx2(0, "Unmap chain selector", 2, -1)
    end, checked = cur == 0 }, "-" }
  for k = 1, st.n do
    items[#items + 1] = { "Map to " .. macro_name(st, k), function()
      -- the macro takes over the selector's current position
      local selv = r.TrackFX_GetParamNormalized(tr, R.macro.addr, MACRO_SELECTOR)
      r.TrackFX_SetParamNormalized(tr, R.macro.addr, k - 1, selv)
      r.TrackFX_SetParam(tr, R.macro.addr, MACRO_SELMAP, k)
      r.Undo_OnStateChangeEx2(0, "Map chain selector to macro", 2, -1)
    end, checked = cur == k }
  end
  popup(items)
end

local function draw_rack(tr, R, x, y, h, ctx, depth)
  local st = rack_state(tr, R)
  local w = R.w
  local selected = State.sel[R.guid]
  local hb = selected and mix(C.header, C.accent, 0.3) or C.header
  local name_col = R.offline and C.offline or (R.enabled and C.text or C.faint)
  if R.collapsed then
    draw_collapsed(tr, R, x, y, w, h, hb, name_col, selected)
    return
  end

  local hw = min(R.hw or w, w)
  local bg = (depth or 0) > 0 and shade(C.rack, -0.025 * min(depth, 4)) or C.rack
  -- the frame: its color shows around and between the chain's devices
  rrect(x, y, w, h, D.round, bg)
  draw_titlebar(tr, R, x, y, hw, hb, name_col)
  rect(x + hw, y, 1, h, C.rack_edge)
  -- The end cap and shared top/bottom strokes mark where this rack (its chain) ends: a recessed
  -- column with a slot down its middle
  local ex = x + w - D.rend
  if SK.on() then
    SK.rack_end(C, ex, y, D.rend, h)
  else
    rect(ex, y, D.rend, h, C.rack_rail)
    rect(ex, y, 1, h, C.rack_edge)
    local slot_w, slot_h = max(2, px(4)), max(px(12), floor(h / 3))
    rrect(ex + floor((D.rend - slot_w) / 2), y + floor((h - slot_h) / 2), slot_w, slot_h, max(1, px(2)), shade(C.rack_rail, -0.4))
  end

  local by, bh = y + D.head, h - D.head
  -- view selector column
  local vx = x + px(2)
  local views = { { "m", "M", "Macros" }, { "c", "C", "Chain list" } }
  if R.parallel_rack then views[#views + 1] = { "z", "Z", "Chain select zones" } end
  for i, v in ipairs(views) do
    local key = ({ m = "macros", c = "chains", z = "zones" })[v[1]]
    local vy = by + px(4) + (i - 1) * (SK.on() and px(17) or px(20))
    local vid = "v" .. v[1] .. R.guid
    local clicked
    if SK.on() then
      local hover = inrect(M.x, M.y, vx, vy, D.vcol - px(3), px(17)) and (not State.active or State.active.id == vid)
      if hover and M.lpress and not State.active then State.active = { id = vid } end
      SK.view_button(C, key, vx, vy, D.vcol - px(3), px(17), st[key], hover, i == 1, i == #views)
      clicked = hover and M.lrel and State.active and State.active.id == vid
    else
      clicked = button(vid, vx, vy, D.vcol - px(3), px(17), v[2], st[key])
    end
    if clicked then
      st[key] = not st[key]
      save_rack_state(tr, R, st)
      if key == "zones" and st.zones then
        queue("Link chain selector", function()
          Op.ensure_macros(tr, R.guid)
          Op.link_all_selectors(tr, R.guid)
        end)
      end
    end
    if inrect(M.x, M.y, vx, vy, D.vcol - px(3), px(17)) then State.status = "Show / hide " .. v[3] end
  end

  local cx = x + D.vcol + D.pad
  local iy, ih = by + D.pad, bh - 2 * D.pad
  if st.macros then
    local mw = macros_width(st, bh)
    draw_macros(tr, R, st, cx, iy, mw, ih)
    cx = cx + mw + D.gap
  end
  if st.chains then
    draw_chainlist(tr, R, st, cx, iy, D.chainw, ih)
    cx = cx + D.chainw + D.gap
  end
  if st.zones and R.parallel_rack then
    draw_zones(tr, R, st, cx, iy, D.zonew, ih)
    cx = cx + D.zonew + D.gap
  end

  local ch = selected_chain(R, st)
  -- (nothing selected in the chains not shown: switched back, nothing is still selected; Delete takes nothing unseen)
  for _, chain in ipairs(R.chains) do
    if chain ~= ch then Op.unselect_chain(chain) end
  end
  local inner_ctx = { rack = R }
  -- The chain's devices sit directly beside the head, at the same height.
  cx, iy, ih = x + hw + D.rgap, y, h
  if ch then
    if ch.bare then
      State.draw_node(tr, ch.node, cx, iy, ih, inner_ctx, depth + 1)
    else
      local owner = ch.node
      cx = draw_list(tr, ch.devices, owner, ch.insert_end, cx, iy, ih, inner_ctx, depth + 1)
      -- add-to-chain tile
      local tid = "ct" .. ch.guid
      local hover = inrect(M.x, M.y, cx, iy, D.ctile, ih) and (not State.active or State.active.id == tid)
      rrect(cx, iy, D.ctile, ih, D.round, hover and C.device or C.rack)
      rframe(cx, iy, D.ctile, ih, D.round, hover and C.accent or C.button)
      text("+", cx, iy, D.ctile, ih, hover and C.text or C.dim, 5, 3)
      if hover then State.status = "Add FX to this chain" end
      if hover and M.lpress and not State.active then State.active = { id = tid } end
      if hover and M.lrel and State.active and State.active.id == tid then add_fx(tr, owner.guid) end
      if hover and M.rpress and not State.active then State.menu_req = { kind = "quickadd", owner = owner.guid } end
    end
  end

  rect(x + hw, y, w - hw, D.rins, C.rack_edge)
  rect(x + hw, y + h - D.rins, w - hw, D.rins, C.rack_edge)

  -- the head's body, the frame between devices and the end bracket select the rack
  local on_rack = inrect(M.x, M.y, x, by, hw, bh) or inrect(M.x, M.y, x + hw, y, w - hw, h)
  if on_rack and M.lpress and not State.active then
    State.active = { id = "body" }
    if not M.ctrl then select_only(R.guid) end
  end
  if on_rack and M.rpress and not State.active and not State.menu_req then
    State.menu_req = { kind = "device", d = R }
  end
  if inrect(M.x, M.y, x + w - D.rend, y, D.rend, h) and not State.active then State.status = "End of " .. R.name end
  -- off: the head below its title, and the chain at its full height (washed from the title down, folded
  -- devices in it kept an undimmed strip across their tops)
  if Drag.paint_value("pw" .. R.guid, R.enabled) == false then
    Drag.dim_disabled_device(R, x, y, hw, h)
    rect(x + hw + 1, y + 1, max(0, w - hw - 1 - D.rend), h - 2, C.device, 0.62)
  end
  SK.outline(C, x, y, w, h, selected, C.rack_edge)
end

State.draw_node = function(tr, d, x, y, h, ctx, depth)
  -- (the rack a device is drawn in: for mapping a macro to a control of its own view, Drag.map_mode)
  Drag.rack_at = Drag.rack_at or {}
  Drag.rack_at[d.guid] = ctx and ctx.rack or nil
  d.ry, d.rh = y, h   -- the device block (drag-painting on/off over it)
  if not d.w or d.h ~= h then State.layout_node(tr, d, h) end
  d.x, d.y = x, y
  if d.kind == "rack" then
    draw_rack(tr, d, x, y, h, ctx, depth)
  else draw_device(tr, d, x, y, h, ctx) end
end
