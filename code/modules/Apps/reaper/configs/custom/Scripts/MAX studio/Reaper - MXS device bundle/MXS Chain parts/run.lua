-- @license MIT
-- The main frame, the keyboard and the run loop. Part of MXS Chain.

local ctx = ...
local r, U, TITLE, EXT, HAS_JS = ctx.r, ctx.U, ctx.TITLE, ctx.EXT, ctx.HAS_JS
local HAS_RACKS, floor, max, abs, clamp = ctx.HAS_RACKS, ctx.floor, ctx.max, ctx.abs, ctx.clamp
local State, cfg, prefs, GMEM = ctx.State, ctx.cfg, ctx.prefs, ctx.GMEM
local install_jsfx, D, px, update_metrics = ctx.install_jsfx, ctx.D, ctx.px, ctx.update_metrics
local C, shade, load_theme, rect, inrect = ctx.C, ctx.shade, ctx.load_theme, ctx.rect, ctx.inrect
local rrect, rframe, text, reset_knobs, M = ctx.rrect, ctx.rframe, ctx.text, ctx.reset_knobs, ctx.M
local update_mouse, Drag, Dock = ctx.update_mouse, ctx.Drag, ctx.Dock
local track_by_guid, current_track = ctx.track_by_guid, ctx.current_track
local track_label, cache, HIDDEN, traverse = ctx.track_label, ctx.cache, ctx.HIDDEN, ctx.traverse
local insert_addr, is_ancestor, rack_state = ctx.insert_addr, ctx.is_ancestor, ctx.rack_state
local save_rack_state, newfx, queue = ctx.save_rack_state, ctx.newfx, ctx.queue
local select_only, Op, chain_end, SC, SK = ctx.select_only, ctx.Op, ctx.chain_end, ctx.SC, ctx.SK
local Preset, toggle_window = ctx.Preset, ctx.toggle_window
local custom_action_name, add_fx, detect_new = ctx.custom_action_name, ctx.add_fx, ctx.detect_new
local Menu, Sampler, Sends, group_selected = ctx.Menu, ctx.Sampler, ctx.Sends, ctx.group_selected
local gap_after, draw_param, Simpler = ctx.gap_after, ctx.draw_param, ctx.Simpler
local reg_gap, draw_list, Drum, draw_topbar = ctx.reg_gap, ctx.draw_list, ctx.Drum, ctx.draw_topbar

---------------------------------------------------------------------------
-- Main frame
---------------------------------------------------------------------------

local function draw()
  prefs.frame_psc = r.GetProjectStateChangeCount(0)
  Drag.watch = { gr = {}, slots = {}, fns = {} }
  State.status, State.menu_req, State.wheel_used = nil, nil, false
  Drag.midi_cursor = false
  Menu.Midi.ensure_project()
  Menu.Midi.widgets, Menu.Midi.menu_control = {}, nil
  Op.neutral_n = 0
  rect(0, 0, gfx.w, gfx.h, C.bg)
  -- the focused knob: a click elsewhere (a knob's press takes it again), or the window losing the
  -- keyboard focus, lets it go; so does a knob that isn't drawn any more
  Drag.frame = Drag.frame + 1
  Drag.pressed_focus = M.lpress and Drag.focus or nil
  if Drag.focus and (M.lpress or M.rpress or (Drag.focus.frame or Drag.frame) < Drag.frame - 2) then Drag.focus = nil end
  State.gaps, State.drops = {}, {}
  -- middle-drag or ctrl+alt+drag pans the rack (grab-and-drag like a hand tool)
  if not State.active and (M.mpress or (M.lpress and M.ctrl and M.alt)) and not (M.mpress and Simpler.pan_at(M.x, M.y)) then
    State.active = { id = "pan", x0 = M.x, sx0 = State.scroll_x }
  end
  Simpler.zones = {}
  if State.active and State.active.id == "pan" then
    Drag.grab(true)  -- closed hand
    State.scroll_x = State.active.sx0 - (M.x - State.active.x0)
    State.status = "Scrolling"
  end

  local sel_tr = current_track()
  local drum = cfg.drum_view and sel_tr and Drum.scan(sel_tr) or nil
  local tr = sel_tr
  local drum_label
  local second, T2, sroot
  if drum then
    local pg = drum.guid
    local pad = drum.pads[Drum.sel[pg]]
    local pad_tr = pad and pad.tr or nil
    -- pad: the selected pad's devices; track: the drum track's own devices; both: pad devices, then track devices
    local mode = cfg.drum_unify and "both" or (Drum.mode[pg] or "pad")
    if mode == "pad" then
      tr = pad_tr
    elseif mode == "track" then
      tr = drum.parent
    else
      tr = drum.parent
      second = pad_tr
    end
    drum_label = track_label(drum.parent) .. (mode == "track" and "" or
      ("   >   " .. Drum.chain_label(pad, Drum.sel[pg])))
  end
  if tr ~= State.last_tr then
    -- a new track opens at the end of its chain (clamped to the real end below); a drum rack
    -- opens at its pads
    State.scroll_x = 1e9
    State.sel, State.sel_primary, Drag.focus = {}, nil, nil
    if Mod.armed and Mod.armed.tr ~= tr and Mod.armed.tr ~= second then Mod.armed = nil end
    if State.last_tr and r.ValidatePtr2(0, State.last_tr, "MediaTrack*") then
      traverse(State.last_tr)
      State.Ghost.close_all(State.last_tr)
    end
  end
  State.last_tr = tr

  if second then
    Drag.traverse_cached(second)
    T2 = { nodes = State.tree.nodes, root = State.tree.root, n = State.tree.n }
  end
  if tr then
    Drag.traverse_cached(tr)
    detect_new(tr)
  else
    State.tree.nodes, State.tree.root, State.tree.n = {}, {}, 0
  end

  -- layout
  local rack_h = gfx.h - D.top - D.sb
  local dev_y = D.top + D.gap
  -- devices always have the set height (minimum = maximum); a smaller window cuts them off
  -- instead of squashing them (with "docker follows the rack" the docker is sized to fit)
  local dev_h = max(D.head + px(30), px(cfg.max_height))
  local root = {}
  for _, d in ipairs(State.tree.root) do
    if not HIDDEN[d.kind] then root[#root + 1] = d end
  end
  local content = 0
  for i, d in ipairs(root) do
    State.layout_node(tr, d, dev_h)
    content = content + d.w + gap_after(root, i)
  end
  local add_w = #root == 0 and px(220) or D.addw
  local lead_w = drum and (Drum.width(drum, dev_h) + D.gap) or 0
  -- the selected pad's devices (drum view "both"): own tree, own track, drawn inside the
  -- drum rack's frame at the same height as a rack's chain (the chain's name is in the top bar);
  -- folding the drum rack hides them
  local second_w = 0
  local pad_h = dev_h
  if T2 and drum and Drum.folded[drum.guid] then T2, second = nil, nil end
  if T2 then
    sroot = {}
    for _, d in ipairs(T2.root) do
      if not HIDDEN[d.kind] then sroot[#sroot + 1] = d end
    end
    local Tp = State.tree
    State.tree = T2
    for i, d in ipairs(sroot) do
      State.layout_node(second, d, pad_h)
      second_w = second_w + d.w + gap_after(sroot, i)
    end
    State.tree = Tp
    -- (+ the end cap, as a rack's)
    second_w = second_w + D.ctile + D.gap + px(14) + D.rend
  end
  lead_w = lead_w + second_w
  local tail_w = add_w
  local content_w = D.gap + lead_w + content + tail_w + D.gap + px(160)

  -- several rows of devices when the window is tall enough and everything fits
  local row_h = dev_h + D.gap
  local rows_fit = floor((gfx.h - D.top - D.gap) / row_h)
  local place
  local rows_w = 0
  if cfg.multirow and tr and not drum and rows_fit >= 2 and content_w > gfx.w then
    -- wrap at the window edge; a device wider than the window gets a row of its own
    -- and all rows scroll sideways together
    local avail_w = gfx.w - 2 * D.gap
    local rows, xx = 1, 0
    place = {}
    for i, d in ipairs(root) do
      if xx > 0 and xx + d.w > avail_w then rows, xx = rows + 1, 0 end
      place[i] = { x = D.gap + xx, y = dev_y + (rows - 1) * row_h }
      xx = xx + d.w + gap_after(root, i)
      rows_w = max(rows_w, xx)
    end
    -- the add tile wraps too, unless its row is already wider than the window
    if xx > 0 and xx <= avail_w and xx + tail_w > avail_w then rows, xx = rows + 1, 0 end
    place.add = { x = D.gap + xx, y = dev_y + (rows - 1) * row_h }
    rows_w = max(rows_w, xx + tail_w)
    if rows > rows_fit or rows == 1 then place = nil end
  end

  local max_scroll = max(0, (place and (rows_w + 2 * D.gap) or content_w) - gfx.w)
  State.scroll_x = clamp(State.scroll_x, 0, max_scroll)
  if place then content_w = rows_w + 2 * D.gap end

  -- devices
  local x = D.gap - State.scroll_x
  local drum_x0 = x
  local group_w
  if drum then
    -- DAW-style: the drum rack and its selected chain are one device; the chain sits in a
    -- recessed lane inside it (the same look nests for racks inside racks)
    Drum.grouped = T2 ~= nil
    if T2 then
      group_w = Drum.width(drum, dev_h) + D.gap + second_w - px(14) - D.gap + px(6)
      rrect(drum_x0, dev_y, group_w, dev_h, D.round, C.rack)
    end
    Drum.draw(drum, x, dev_y, dev_h)
    x = x + Drum.width(drum, dev_h) + D.gap
  end
  if T2 then
    local area_x = x - px(4)
    local area_w = drum_x0 + group_w - px(4) - area_x
    rrect(area_x, dev_y, area_w, dev_h, D.round, shade(C.rack, -0.05))
    local py = dev_y
    local Tp = State.tree
    State.tree, Drag.gap_tr = T2, second
    x = draw_list(second, sroot, nil, T2.n, x, py, pad_h, {}, 0)
    -- add-to-pad tile
    local tid = "padadd"
    local hover = inrect(M.x, M.y, x, py, D.ctile, pad_h) and (not State.active or State.active.id == tid)
    rrect(x, py, D.ctile, pad_h, D.round, hover and C.device or C.bg)
    rframe(x, py, D.ctile, pad_h, D.round, hover and C.accent or C.button)
    text("+", x, py, D.ctile, pad_h, hover and C.text or C.dim, 5, 3)
    if hover then State.status = "Add FX to this pad (right-click: quick add)" end
    if hover and M.lpress and not State.active then State.active = { id = tid } end
    if hover and M.lrel and State.active and State.active.id == tid then add_fx(second) end
    if hover and M.rpress and not State.active then State.menu_req = { kind = "quickadd", tr = second } end
    x = x + D.ctile + D.gap
    State.tree, Drag.gap_tr = Tp, nil
  end
  if drum then
    if group_w then
      -- where the drum rack's head ends and where the drum rack ends, as a rack shows them: an edge after
      -- the head, the recessed end cap with its slot, and the frame (blue while the drum rack is selected)
      rect(drum_x0 + Drum.width(drum, dev_h), dev_y, 1, dev_h, C.rack_edge)
      local ex = drum_x0 + group_w - D.rend
      if SK.on() then
        SK.rack_end(C, ex, dev_y, D.rend, dev_h)
      else
        rect(ex, dev_y, D.rend, dev_h, C.rack_rail)
        rect(ex, dev_y, 1, dev_h, C.rack_edge)
        local slot_w, slot_h = max(2, px(4)), max(px(12), floor(dev_h / 3))
        rrect(ex + floor((D.rend - slot_w) / 2), dev_y + floor((dev_h - slot_h) / 2), slot_w, slot_h, max(1, px(2)),
          shade(C.rack_rail, -0.4))
      end
      if inrect(M.x, M.y, ex, dev_y, D.rend, dev_h) and not State.active then State.status = "End of the drum rack" end
      local selected = Drum.hsel and Drum.hsel[drum.guid]
      rframe(drum_x0, dev_y, group_w, dev_h, D.round, selected and C.accent or C.border)
      x = x + D.rend
    end
    x = x + px(14) - (T2 and 0 or px(10))
  end
  if tr and place then
    for i, d in ipairs(root) do
      local pl = place[i]
      local dx = pl.x - State.scroll_x
      reg_gap(nil, d.sc and d.sc.pos or d.pos, dx - D.gap / 2, pl.y, dev_h, 0)
      if dx + d.w > 0 and dx < gfx.w then State.draw_node(tr, d, dx, pl.y, dev_h, {}, 0) else d.x = dx end
      if d.meter then Drag.meter_draw(tr, d, dx + d.w, pl.y, dev_h) end
    end
    reg_gap(nil, State.tree.n, place.add.x - State.scroll_x - D.gap / 2, place.add.y, dev_h, 0)
    x, dev_y = place.add.x - State.scroll_x, place.add.y
  elseif tr then
    x = draw_list(tr, root, nil, State.tree.n, x, dev_y, dev_h, {}, 0)
  end

  -- "add FX" tile
  if tr then
    local hover = inrect(M.x, M.y, x, dev_y, add_w, dev_h) and (not State.active or State.active.id == "add")
    -- the empty space after the chain is a drop area too
    local rest_x = x + add_w + D.gap
    local rest = gfx.w - rest_x
    if #root > 0 and rest > px(120) and (Drag.ext_hover or (State.active and State.active.kind == "move" and State.active.moved)) then
      rframe(rest_x, dev_y, rest - D.gap, dev_h, D.round, C.button)
      text("Drop audio effects here", rest_x, dev_y, rest - D.gap, dev_h, C.dim, 5, 2)
    end
    if hover then rrect(x, dev_y, add_w, dev_h, D.round, C.device) end
    rframe(x, dev_y, add_w, dev_h, D.round, hover and C.accent or C.button)
    local label = #root == 0 and "Drop or add audio effects here" or "+ Add FX"
    text(label, x, dev_y, add_w, dev_h, hover and C.text or C.dim, 5, 2)
    if hover and M.lpress and not State.active then State.active = { id = "add" } end
    if hover and M.lrel and State.active and State.active.id == "add" then add_fx(tr) end
    if hover and M.rpress and not State.active then State.menu_req = { kind = "quickadd" } end
    if hover and cfg.add_custom_on then State.status = "Add FX: " .. custom_action_name() end
  elseif drum then
    text("Drop a sample on a pad to create or fill it; use the fork to open RS5k manager", x, D.top, max(px(200), gfx.w - x),
      rack_h, C.dim, 5, 1)
  else
    text("No track selected", 0, D.top, gfx.w, rack_h, C.dim, 5, 1)
  end

  -- scroll a newly added device fully into view; waits while moves are queued (an instrument is
  -- added at the end and then moved to the start: revealing it before the move scrolled it away)
  if State.reveal and tr and #State.ops == 0 then
    local d = State.tree.nodes[State.reveal]
    if d and d.x then
      State.reveal = nil
      local right = d.x + d.w + D.gap
      -- the last one: + Add FX and the end cap too
      if d.parent == nil and State.tree.root and d == State.tree.root[#State.tree.root] then right = right + D.addw + D.gap end
      if right > gfx.w then State.scroll_x = clamp(State.scroll_x + right - gfx.w, 0, max_scroll) end
      -- the left edge wins when the device is wider than the window
      if d.x - D.gap < 0 then State.scroll_x = clamp(State.scroll_x + d.x - D.gap, 0, max_scroll) end
    elseif not d then
      State.reveal = nil
    end
  end

  -- a newly added plug-in: show just its window, placed above its device
  if newfx.float and tr then
    local d = State.tree.nodes[newfx.float]
    newfx.float = nil
    if d then
      if cfg.single_window then
        for _, node in pairs(State.tree.nodes) do
          if node ~= d and node.floating then r.TrackFX_Show(tr, node.addr, 2) end
        end
      end
      r.TrackFX_Show(tr, d.addr, 3)
      Drag.place_window(tr, d)
    end
  end

  -- something dragged in from the MXS Browser: the same blue insertion line
  if Drag.ext_hover and tr then
    Drag.indicator(Drag.nearest_gap(Drag.ext_hover.x, Drag.ext_hover.y))
  elseif not (State.active and State.active.kind == "move" and State.active.moved) then
    Drag.ind = nil
  end

  -- (the name at the cursor goes when the drag ends: dropped, canceled or back in the window)
  if Drag.out_tip and not (State.active and State.active.kind == "move" and State.active.moved and M.lb) then
    Drag.out_tip = nil
    r.TrackCtl_SetToolTip("", 0, 0, true)
  end
  -- drag-to-move feedback
  if State.active and State.active.kind == "move" and tr then
    if not State.active.moved and (abs(M.x - State.active.x0) > px(5) or abs(M.y - State.active.y0) > px(5)) then
      State.active.moved = true
    end
    if State.active.ctrl_toggle and M.lrel and not State.active.moved then
      local g = State.active.d.guid
      State.sel[g] = not State.sel[g] and (State.active.d.tr or true) or nil
      State.sel_primary = g
    end
    if State.active.moved and M.ctrl then State.status = "Copy: release with Ctrl held to drop a copy here" end
    if State.active.moved then
      local src = State.active.d
      local best, bd
      local dropped
      -- outside the rack window: drop onto a track in the arrange / mixer
      local outside = M.x < 0 or M.y < 0 or M.x >= gfx.w or M.y >= gfx.h
      local dest_tr, dest_empty
      if outside then
        local sx, sy = r.GetMousePosition()
        local area
        dest_tr, area = Drag.track_at(sx, sy)
        if dest_tr == (src.tr or tr) then dest_tr = nil end
        dest_empty = not dest_tr and area == "empty"
        State.status = dest_tr and ("Drop on " .. SC.track_name(dest_tr) .. ": move  (hold Ctrl to copy)")
          or dest_empty and "Drop here to move the device to a new track (Ctrl: copy)"
          or "Drag onto a track to move the device there (Ctrl: copy)"
        -- the device name(s) at the cursor, like a drag from the MXS Browser (several: the first + ...)
        local names = {}
        if State.sel[src.guid] then
          for g in pairs(State.sel) do
            local nd = State.tree.nodes and State.tree.nodes[g]
            if nd and nd ~= src then names[#names + 1] = nd.name end
          end
        end
        local txt = (src.name or "") .. (#names > 0 and (", " .. names[1] .. (#names > 1 and ", ..." or "")) or "")
        if M.ctrl then txt = txt .. "  (copy)" end
        if dest_tr then
          txt = txt .. "  ->  " .. SC.track_name(dest_tr)
        elseif dest_empty then
          txt = txt .. "  ->  new track"
        end
        local key = txt .. sx .. ":" .. sy
        if key ~= Drag.out_tip then
          Drag.out_tip = key
          r.TrackCtl_SetToolTip(txt, sx + 18, sy + 14, true)
        end
      elseif Drag.out_tip then
        Drag.out_tip = nil
        r.TrackCtl_SetToolTip("", 0, 0, true)
      end
      for _, drop in ipairs(State.drops) do
        if inrect(M.x, M.y, drop.x, drop.y, drop.w, drop.h) and drop.R ~= src and not is_ancestor(src, drop.R) then
          dropped = { R = drop.R }
          for _, row in ipairs(drop.rows) do
            if M.y >= row.y and M.y < row.y + row.h then dropped.ch = row.ch end
          end
          if dropped.ch and (dropped.ch.bare or dropped.ch.node == src) then dropped = nil end
          if dropped then
            if dropped.ch then
              local row
              for _, rw in ipairs(drop.rows) do
                if rw.ch == dropped.ch then row = rw end
              end
              rframe(drop.x + 1, row.y, drop.w - 2, row.h, px(3), C.accent)
              State.status = "Drop to add to " .. (dropped.ch.series and "the chain" or dropped.ch.node.name)
            else
              rframe(drop.x + 1, drop.y, drop.w - 2, drop.h, px(3), C.accent)
              State.status = "Drop to create a new chain"
            end
          end
        end
      end
      local last_key, last_d = State.active.gap_key, nil
      for _, gap in ipairs(dropped and {} or State.gaps) do
        if M.y >= gap.y and M.y <= gap.y + gap.h and not (gap.owner and is_ancestor(src, gap.owner)) then
          local dist = abs(M.x - gap.x) - gap.depth * px(2)
          local key = (gap.owner and gap.owner.guid or "") .. ":" .. gap.pos .. ":" .. tostring(gap.tr)
          gap.key = key
          if key == last_key then last_d = dist end
          if not bd or dist < bd then best, bd = gap, dist end
        end
      end
      -- hysteresis: stay on the current gap until another one is clearly closer (no flicker
      -- between two narrow folded devices)
      if best and last_d and best.key ~= last_key and last_d - bd < px(8) then
        for _, g in ipairs(State.gaps) do
          if g.key == last_key then
            best = g
            break
          end
        end
      end
      State.active.gap_key = best and best.key
      Drag.indicator(not outside and best or nil)
      Drag.edge_scroll()
      if outside then
        best, dropped = nil, nil
        if M.lrel and (dest_tr or dest_empty) then
          local fx_guid, copy, dt, st_ = src.guid, M.ctrl, dest_tr, src.tr or tr
          queue(copy and "Copy FX to track" or "Move FX to track", function()
            if not dt then
              -- empty space: a new track for it
              r.InsertTrackAtIndex(r.CountTracks(0), true)
              dt = r.GetTrack(0, r.CountTracks(0) - 1)
            end
            local group = State.sel[fx_guid] and Op.ordered_sel() or { fx_guid }
            for _, gg in ipairs(group) do Op.to_track(st_, gg, dt, copy) end
          end)
        end
      end
      if M.lrel and dropped then
        local fx_guid, rg, ch = src.guid, dropped.R.guid, dropped.ch
        local st = rack_state(tr, dropped.R)
        if ch then
          local og = ch.node.guid
          local cp = M.ctrl
          queue(cp and "Copy FX into chain" or "Move FX into chain", function()
            local owner = Op.node(tr, og)
            if owner then
              if cp then
                Op.copy_device(tr, fx_guid, og, chain_end(owner))
              else
                Op.move_device(tr, fx_guid, og, chain_end(owner))
              end
            end
          end)
          st.sel = ch.guid
        else
          queue("Create chain from device", function()
            local chain = Op.chain_from_device(tr, rg, fx_guid)
            if chain then
              st.sel = chain
              local R2 = Op.node(tr, rg)
              if R2 then save_rack_state(tr, R2, st) end
            end
          end)
        end
      elseif M.lrel and best then
        local fx_guid, og, pos = src.guid, best.owner and best.owner.guid, best.pos
        local same_track = (best.tr or tr) == (src.tr or tr)
        local cp = M.ctrl
        local group = State.sel[src.guid] and Op.ordered_sel() or { src.guid }
        if #group > 1 and same_track then
          local dt_ = best.tr or tr
          queue((cp and "Copy " or "Move ") .. #group .. " FX", function() Op.move_many(dt_, group, og, pos, cp) end)
        elseif cp or not (same_track and best.owner == src.parent and (pos == src.pos or pos == src.pos + 1)) then
          local st_, dt_ = src.tr or tr, best.tr or tr
          if st_ ~= dt_ then
            queue(cp and "Copy FX to track" or "Move FX to track", function() Op.to_track(st_, fx_guid, dt_, cp) end)
          elseif cp then
            queue("Copy FX", function()
              local c = Op.copy_device(dt_, fx_guid, og, pos)
              if c then select_only(c) end
            end)
          else
            queue("Move FX", function() Op.move_device(dt_, fx_guid, og, pos) end)
          end
        end
      end
    end
  end

  if State.active and State.active.chain and tr then Drag.chain_drag(tr, State.active) end

  -- horizontal scrollbar
  local sb_y = gfx.h - D.sb
  if max_scroll > 0 then
    local thumb_w = max(px(30), gfx.w * gfx.w / content_w)
    local thumb_x = State.scroll_x / max_scroll * (gfx.w - thumb_w)
    local hover = inrect(M.x, M.y, 0, sb_y, gfx.w, D.sb) and (not State.active or State.active.id == "sb")
    rrect(thumb_x + px(2), sb_y + px(2), thumb_w - px(4), D.sb - px(4), px(2),
      (hover or (State.active and State.active.id == "sb")) and C.dim or C.button_hover)
    if hover and M.lpress and not State.active then
      local grab = (M.x >= thumb_x and M.x < thumb_x + thumb_w) and (M.x - thumb_x) or thumb_w / 2
      State.active = { id = "sb", grab = grab }
    end
    if State.active and State.active.id == "sb" and M.lb then
      State.scroll_x = clamp((M.x - State.active.grab) / (gfx.w - thumb_w) * max_scroll, 0, max_scroll)
    end
  end

  draw_topbar(tr, drum_label, drum)

  -- clicking empty space deselects
  if M.lpress and not State.active and M.y > D.top then
    State.sel, State.sel_primary = {}, nil
    State.active = { id = "empty" }
  end

  -- background right-click
  if M.rpress and not State.menu_req and not State.active then State.menu_req = { kind = "bg" } end

  -- wheel scrolls the rack
  if not State.wheel_used then
    local dw = M.hwheel ~= 0 and M.hwheel or -M.wheel
    if dw ~= 0 then State.scroll_x = clamp(State.scroll_x + dw / 120 * px(60), 0, max_scroll) end
  end

  -- context menus (blocking, so run them last)
  -- a menu right after a hidden plugin window was opened (Ghost.touch, the first touch of a plug-in's
  -- parameter) waits a moment: that window takes the keyboard focus when it appears, and a menu open
  -- by then closes again at once. Then the focus comes back here and the menu opens.
  local menu_ghost = State.menu_req and State.menu_req.d and State.menu_req.d.tr
    and State.Ghost.list[State.Ghost.key(State.menu_req.d.tr, State.menu_req.d.guid)]
  if menu_ghost and menu_ghost.born and r.time_precise() - menu_ghost.born < 0.6 then
    Drag.menu_wait = { m = State.menu_req, at = menu_ghost.born + 0.6 }
    State.menu_req = nil
  end
  if not State.menu_req and Drag.menu_wait and r.time_precise() >= Drag.menu_wait.at then
    State.menu_req = Drag.menu_wait.m
    Drag.menu_wait = nil
    if HAS_JS and Drag.hwnd then r.JS_Window_SetFocus(Drag.hwnd) end
  end
  if State.menu_req then
    Drag.pending_menu = { request = State.menu_req, midi_control = Menu.Midi.menu_control }
    State.menu_req = nil
  end
  if Drag.pending_menu then
    if M.lb or M.rb or M.mb then
      Drag.pending_menu.release_waited = false
    elseif not Drag.pending_menu.release_waited then
      Drag.pending_menu.release_waited = true
    else
      State.menu_req = Drag.pending_menu.request
      Menu.Midi.menu_control = Drag.pending_menu.midi_control
      Drag.pending_menu = nil
    end
  end
  if State.menu_req then
    State.active = nil
    local req = State.menu_req
    local trk = tr
    local mt = (req.d and req.d.tr) or (req.R and req.R.tr) or req.tr or tr
    if mt and mt ~= tr and r.ValidatePtr2(0, mt, "MediaTrack*") then
      tr = mt
      traverse(mt)
    end
    Drag.menu_at = req.at
    if req.kind == "device" then
      Menu.device_menu(tr, req.d)
    elseif req.kind == "param" then
      Menu.param_menu(tr, req.d, req.prm)
    elseif req.kind == "macro" then
      Menu.macro_menu(tr, req.R, req.k)
    elseif req.kind == "chain" then
      Menu.chain_menu(tr, req.R, req.ch)
    elseif req.kind == "enum" then
      Menu.enum_menu(tr, req.d, req.prm)
    elseif req.kind == "quickadd" then
      Menu.quick_add(tr, req.owner)
    elseif req.kind == "selmap" then
      Menu.selmap(tr, req.R)
    elseif req.kind == "pad" then
      Menu.pad(req.info, req.note)
    elseif req.kind == "choke" then
      Drum.choke_menu(req.info, req.note)
    elseif req.kind == "sample" then
      Menu.sample(req.path)
    elseif req.kind == "eqtype" then
      Sampler.EQ.type_menu(tr, req.d, req.n)
    elseif req.kind == "eqchan" then
      Sampler.EQ.chan_menu(tr, req.d, req.n)
    elseif req.kind == "spitch" then
      Menu.spitch(tr, req.d, req.path)
    elseif req.kind == "scsrc" then
      Menu.sc_source_menu(tr, req.d)
    elseif req.kind == "sctap" then
      Menu.sc_tap_menu(tr, req.ri)
    elseif req.kind == "sctype" then
      Menu.sc_type_menu(tr, req.d)
    elseif req.kind == "bg" then
      Menu.bg(tr)
    elseif req.kind == "sliceby" then
      Menu.sliceby(tr, req.d)
    elseif req.kind == "slicediv" then
      Menu.slicediv(tr, req.d)
    elseif req.kind == "sendadd" then
      Sends.menu(tr)
    elseif req.kind == "arminput" then
      Menu.arm_input(req.tr or tr)
    elseif req.kind == "trackcolor" then
      Menu.track_color(tr)
    elseif req.kind == "versions" then
      Menu.versions(tr)
    elseif req.kind == "drumhead" then
      Menu.drum_head(req.info)
    elseif req.kind == "senditem" then
      Sends.item_menu(tr, req.dest)
    elseif req.kind == "complook" or req.kind == "verbq" then
      Menu.choice(tr, req.d, req.kind)
    elseif req.kind == "presetsave" then
      Preset.save(tr, req.guid)
    else Menu.main_menu(tr) end
    Drag.menu_at = nil
    if tr ~= trk then
      tr = trk
      if tr then traverse(tr) end
    end
  end

  -- a knob grabbed on another device selects that device (Ctrl+click keeps the selection as it is)
  if M.lpress and not M.ctrl and State.active and type(State.active.id) == "string" then
    local g = State.active.id:match("^p(%b{}):%d+$")
    local d = g and State.tree.nodes[g]
    if d and not State.sel[g] then select_only(g, d.tr or tr) end
  end
  if State.active and State.active.id == "paint" and (M.lrel or not M.lb) then
    Drag.end_paint()
  end
  if (M.lrel or not M.lb) and not (State.active and (State.active.id == "pan" or State.active.middle) and M.mb) then
    if State.active and (State.active.id == "pan" or State.active.middle or State.active.grab) then
      Drag.grab(false)
      gfx.setcursor(32512)
    end
    State.active = nil
  end
  -- never leave the cursor hidden if a drag ended some other way
  if Drag.cur and not (State.active and State.active.drag == Drag.cur) then Drag.finish(Drag.cur) end

  -- structural edits
  prefs.frame_psc = nil
  if #State.ops > 0 then
    local list = State.ops
    State.ops = {}
    for k, op in ipairs(list) do
      r.Undo_BeginBlock()
      r.PreventUIRefresh(1)
      local locks, blocks = U.held()
      local ok, err = pcall(op.fn)
      -- (an edit that failed inside a block of its own: that block and its UI lock are given back)
      if not ok then U.release(locks, blocks) end
      -- the level meters follow the edit inside the same undo point
      if ok and k == #list and tr and Op.meters_plan(tr) then ok, err = pcall(Op.sync_meters, tr) end
      -- Meter slot IDs are project state. Assign them before closing this undo
      -- block so the maintenance write cannot become a later Ctrl+Z target.
      if ok then ok, err = pcall(Op.fix_meter_slots) end
      r.PreventUIRefresh(-1)
      r.Undo_EndBlock(op.desc, -1)
      if not ok and type(err) == "table" and err.msg then
        r.MB(err.msg, TITLE, 0)
      elseif not ok then r.ShowConsoleMsg(TITLE .. ": " .. tostring(err) .. "\n") end
    end
    if tr then traverse(tr) end
    newfx.resync = true
    Drag.TC = {}
  end
  State.ops = {}
  -- (not while the hand is held: setting the arrow here made it flicker with the hand every frame)
  if not Drag.cur and not (State.active and State.active.id == "pan") and not Drag.grab_cursor_active then
    local wc = Drag.want_cur
    if wc then
      gfx.setcursor(wc[1], wc[2])
    else
      gfx.setcursor(Drag.midi_cursor and 32645 or 32512)
    end
  end
  Drag.want_cur = nil
end

---------------------------------------------------------------------------
-- Keyboard
--
-- The rack handles its own keys (ctrl+G, ctrl+shift+G, delete). Everything
-- else is forwarded to REAPER: the key is looked up in the user's keymap
-- (reaper-kb.ini, main section) and that action is run, so e.g. a custom
-- shift+tab binding does the same thing as in the arrange view.
---------------------------------------------------------------------------

-- keys the script doesn't use go to REAPER (shared with the Rack / Piano Roll / Browser)
local Keys = dofile(SCRIPT_DIR .. "/MXS Keys.lua")(M)

function KnobSync.latest_pending_edit(project)
  local newest
  for _, pending in pairs(KnobSync.list) do
    if pending.project == project and pending.undo_base
      and (not newest or pending.last_user_at > newest.last_user_at) then
      newest = pending
    end
  end
  return newest
end

function KnobSync.pending_edit_ready(pending)
  if r.Undo_GetCurEntry(pending.project) <= pending.undo_base then return false end
  local addr = State.Ghost.find_fx(pending.tr, pending.guid)
  return addr and abs(r.TrackFX_GetParamNormalized(pending.tr, addr, pending.p)
    - pending.value) <= 0.0001
end

function KnobSync.forward_queued_undo()
  local ctrl, shift, alt = M.ctrl, M.shift, M.alt
  M.ctrl, M.shift, M.alt = true, false, false
  Keys.forward(26)
  M.ctrl, M.shift, M.alt = ctrl, shift, alt
end

function KnobSync.process_queued_undo()
  local request = KnobSync.queued_undo
  if not request then return end
  local pending = KnobSync.list[request.key]
  if not pending or not r.ValidatePtr2(request.project, pending.tr, "MediaTrack*") then
    KnobSync.queued_undo = nil
    return
  end
  if KnobSync.pending_edit_ready(pending) then
    KnobSync.queued_undo = nil
    KnobSync.cancel_project(request.project)
    KnobSync.forward_queued_undo()
  elseif r.time_precise() - request.at > 5 then
    KnobSync.queued_undo = nil
    Keys.last = { text = "Plug-in has not confirmed the edit; undo was not sent", t = r.time_precise() }
  end
end


local function handle_key(char)
  Keys.read_mods()
  char = Keys.normalize(char)
  if Drag.focus then
    if char == 30064 or char == 1685026670 then
      Drag.focus_step(char == 30064 and 1 or -1, M.shift, M.alt)
      return
    end
    if char == 27 then
      Drag.focus = nil
      return
    end
  end
  local tr = State.last_tr
  if char == 7 and tr and HAS_RACKS and M.ctrl then  -- ctrl+G / ctrl+shift+G
    if M.shift then
      local g = State.sel_primary
      local d = g and State.tree.nodes[g]
      if d and d.kind == "rack" then queue("Ungroup rack", function() Op.ungroup(tr, g) end) end
    else
      group_selected(tr)
    end
  elseif char == 18 and M.ctrl and not M.shift and Drum.last and Drum.sel[Drum.last.guid] and Drum.last.pads[Drum.sel[Drum.last.guid]] then
    Drum.rename_pad(Drum.last, Drum.sel[Drum.last.guid])           -- ctrl+R: rename the selected pad
  elseif char == 4 and M.ctrl and tr and next(State.sel) then  -- ctrl+D: duplicate
    Op.duplicate_selected(tr)
  elseif (char == 6579564 or (char == 8 and not M.ctrl)) and tr and next(State.sel) then  -- delete / backspace: delete selected devices
    local guids = {}
    for g in pairs(State.sel) do guids[#guids + 1] = g end
    queue("Delete FX", function()
      for _, guid in ipairs(guids) do
        local gt = Op.sel_track(guid, tr)
        Op.remove(gt, guid)
        tr = gt
      end
    end)
    State.sel, State.sel_primary = {}, nil
  elseif char == 48 and not (M.ctrl or M.shift or M.alt) and tr and next(State.sel) then  -- 0: switch the selected devices off / on
    -- (any of them on -> all off, else all on)
    local guids, any_on = {}, false
    for guid in pairs(State.sel) do
      local gt = Op.sel_track(guid, tr)
      local d = Op.node(gt, guid)
      if d then
        guids[#guids + 1] = { gt, guid }
        any_on = any_on or r.TrackFX_GetEnabled(gt, d.addr)
      end
    end
    queue("Toggle FX bypass", function()
      for _, guid in ipairs(guids) do
        local d = Op.node(guid[1], guid[2])
        if d then r.TrackFX_SetEnabled(guid[1], d.addr, not any_on) end
      end
    end)
  elseif M.ctrl and char == 26 and not M.shift and not M.alt then
    local project = r.EnumProjects(-1, "")
    local pending = KnobSync.latest_pending_edit(project)
    if pending and not KnobSync.pending_edit_ready(pending) then
      KnobSync.queued_undo = { project = project, key = KnobSync.key(pending.tr,
        { guid = pending.guid, project = project }, pending.p), at = r.time_precise() }
    else
      KnobSync.cancel_project(project)
      Keys.forward(char)
    end
  elseif not Sends.env_shortcut(Keys.command(char)) then
    Keys.forward(char)
  end
end

---------------------------------------------------------------------------
-- Run
---------------------------------------------------------------------------

local _, _, section, cmd = r.get_action_context()
r.SetToggleCommandState(section, cmd, 1)
r.RefreshToolbar2(section, cmd)

local function save_window()
  local dock, wx, wy, ww, wh = gfx.dock(-1, 0, 0, 0, 0)
  r.SetExtState(EXT, "dock", tostring(dock), true)
  if dock & 1 == 0 then
    r.SetExtState(EXT, "wnd", string.format("%d %d %d %d", wx, wy, ww, wh), true)
  end
end

local function init()
  install_jsfx()
  Route.install()
  for _, err in ipairs(DeviceAPI.errors) do r.ShowConsoleMsg("MXS Chain device: " .. err .. "\n") end
  r.gmem_attach(GMEM)
  local dock = tonumber(r.GetExtState(EXT, "dock")) or 1
  local wx, wy, ww, wh = r.GetExtState(EXT, "wnd"):match("(-?%d+) (-?%d+) (%d+) (%d+)")
  gfx.ext_retina = 1
  gfx.init(TITLE, tonumber(ww) or 900, tonumber(wh) or 240, dock, tonumber(wx) or 200, tonumber(wy) or 200)
  State.scale = (gfx.ext_retina > 0 and gfx.ext_retina or 1) * cfg.scale / 100
  update_metrics()
  load_theme()
  reset_knobs()
  Drag.find_hwnd()
end

local last_slow = 0

-- Reading the whole FX tree is the most expensive thing per frame. Re-read it only when the
-- project changed (REAPER's state counter), after our own edits, or every half second; in
-- between only the cheap, fast-changing bits (plug-in window open, bypass) are refreshed.
Drag.TC = {}
function Drag.traverse_cached(tr)
  local psc = r.GetProjectStateChangeCount(0)
  local now = r.time_precise()
  local cached = Drag.TC[tr]
  if cached and cached.psc == psc and now - cached.t < 0.5 and not newfx.resync and r.TrackFX_GetCount(tr) == cached.count then
    State.tree.nodes, State.tree.root, State.tree.n = cached.nodes, cached.root, cached.n
    for guid, node in pairs(State.tree.nodes) do
      node.floating = r.TrackFX_GetFloatingWindow(tr, node.addr) ~= nil
        and not State.Ghost.list[State.Ghost.key(tr, guid)]
      node.enabled = r.TrackFX_GetEnabled(tr, node.addr)
      node.offline = r.TrackFX_GetOffline(tr, node.addr)
      node.collapsed = prefs.fold_get(tr, guid)
      node.x = nil
    end
    return
  end
  traverse(tr)
  Drag.TC[tr] = { psc = psc, t = now, nodes = State.tree.nodes, root = State.tree.root, n = State.tree.n, count = r.TrackFX_GetCount(tr) }
end

-- the drop indicator glides to its new place instead of jumping
Drag.ind = nil
function Drag.indicator(gap)
  if not gap then
    Drag.ind = nil
    return
  end
  -- (straight at the new place: no sliding between gaps)
  local ind = { x = gap.x, y = gap.y, h = gap.h }
  Drag.ind = ind
  rrect(ind.x - px(1), ind.y, px(3), ind.h, px(1), C.accent)
end

-- a chain dragged from its rack's list: within the list it moves there; on a gap a new rack
-- forms there with it; on another track (outside the window) a new rack there. Ctrl: a copy
function Drag.chain_drag(tr, gesture)
  if not gesture.moved and (abs(M.x - gesture.x0) > px(5) or abs(M.y - gesture.y0) > px(5)) then gesture.moved = true end
  local CN = gesture.moved and State.tree.nodes[gesture.chain]
  local R = CN and State.tree.nodes[gesture.rack]
  if not (CN and R) then return end
  local copy = M.ctrl
  Drag.want_cur = copy and { 32646, "arrange_dd_copy" } or { 32646, "arrange_move" }
  local outside = M.x < 0 or M.y < 0 or M.x >= gfx.w or M.y >= gfx.h
  if outside then
    local sx, sy = r.GetMousePosition()
    local dest = Drag.track_at(sx, sy)
    if dest == tr then dest = nil end
    State.status = dest and ("Drop on " .. SC.track_name(dest) .. ": a new rack there with this chain (Ctrl: copy)")
      or "Drag onto a track: a new rack there with this chain (Ctrl: copy)"
    if M.lrel and dest then
      queue(copy and "Copy chain to track" or "Move chain to track", function() Op.chain_to_track(tr, gesture.rack, gesture.chain, dest, copy) end)
    end
    return
  end
  for _, drop in ipairs(State.drops) do
    if drop.R.guid == gesture.rack and inrect(M.x, M.y, drop.x, drop.y - D.rowh, drop.w, drop.h + D.rowh) then
      local pos, ly = nil, drop.y
      for _, row in ipairs(drop.rows) do
        if not pos and M.y < row.y + row.h / 2 then pos, ly = row.ch.node.pos, row.y end
        if not pos then ly = row.y + row.h end
      end
      local last = drop.rows[#drop.rows]
      pos = pos or (last and last.ch.node.pos + 1) or R.count
      if copy or not (pos == CN.pos or pos == CN.pos + 1) then
        rect(drop.x + px(2), ly - 1, drop.w - px(4), 2, C.accent)
        State.status = copy and "Drop: a copy of the chain here" or "Drop: the chain moves here"
        if M.lrel then
          queue(copy and "Copy chain" or "Move chain", function() Op.chain_reorder(tr, gesture.rack, gesture.chain, pos, copy) end)
        end
      end
      return
    end
  end
  local best, bd
  for _, g in ipairs(State.gaps) do
    if M.y >= g.y and M.y <= g.y + g.h and (g.tr or tr) == tr and g.owner ~= CN and not (g.owner and is_ancestor(CN, g.owner)) then
      local dist = abs(M.x - g.x) - g.depth * px(2)
      if not bd or dist < bd then best, bd = g, dist end
    end
  end
  Drag.indicator(best)
  Drag.edge_scroll()
  if best then
    State.status = copy and "Drop: a new rack here with a copy of the chain" or "Drop: a new rack here with the chain"
    if M.lrel then
      local og, pos = best.owner and best.owner.guid, best.pos
      queue(copy and "Copy chain to new rack" or "Move chain to new rack", function() Op.chain_out(tr, gesture.rack, gesture.chain, og, pos, copy) end)
    end
  end
end

-- auto-scroll while dragging near the window edges: faster the closer to the edge
function Drag.edge_scroll()
  local zone = px(48)
  local v = 0
  if M.x < zone then
    v = -(1 - max(0, M.x) / zone)
  elseif M.x > gfx.w - zone then
    v = 1 - max(0, gfx.w - M.x) / zone
  end
  if v ~= 0 then State.scroll_x = max(0, State.scroll_x + v * px(26)) end
end

-- the track under a screen point: track panel, mixer, or the track's lane in the arrange.
-- GetTrackFromPoint misses the arrange lanes, so also ask GetThingFromPoint / SWS.
-- Returns track, or nil + "empty" over empty arrange / track-panel space.
function Drag.track_at(sx, sy)
  local track = r.GetTrackFromPoint(sx, sy)
  if track then return track end
  local empty = false
  if r.APIExists("GetThingFromPoint") then
    local th, info = r.GetThingFromPoint(sx, sy)
    if th then return th end
    info = info or ""
    if info:find("^arrange") or info:find("^tcp") or info:find("^mcp") or info:find("^spacer") then empty = true end
  end
  if r.APIExists("BR_GetMouseCursorContext") then
    local win = r.BR_GetMouseCursorContext()
    local bt = r.BR_GetMouseCursorContext_Track()
    if bt then return bt end
    if win == "arrange" or win == "tcp" or win == "mcp" then empty = true end
  end
  return nil, empty and "empty" or nil
end

-- the insertion point for something dropped at x, y (same rule as moving a device)
function Drag.nearest_gap(x, y)
  local best, bdist
  for _, g in ipairs(State.gaps) do
    local dist = abs(x - g.x) + ((y >= g.y and y <= g.y + g.h) and 0 or 100000) - g.depth * px(2)
    if not bdist or dist < bdist then best, bdist = g, dist end
  end
  return best
end

-- REAPER's mixer FX slots use a native drag payload, so gfx.getdropfile()
-- cannot see them. Observe the drag at its FX-slot origin, retain the focused
-- FX GUID, then copy that exact instance at the rack's insertion gap. Master
-- FX use track index -1 in GetTouchedOrFocusedFX.
-- the FX list of REAPER's FX chain window (a list control), or a window inside it
function Drag.is_fx_list(h)
  if not (h and r.APIExists("JS_Window_GetClassName")) then return false end
  return r.JS_Window_GetClassName(h) == "SysListView32"
end
-- another window in front of the rack at this screen point
function M.elsewhere_at(sx, sy)
  if not r.APIExists("JS_Window_FromPoint") then return false end
  local mine = Drag.window()
  if not mine then return false end
  local h = r.JS_Window_FromPoint(sx, sy)
  return h ~= nil and h ~= mine and not (r.APIExists("JS_Window_IsChild") and r.JS_Window_IsChild(mine, h))
end

function Drag.native_fx_poll()
  if not (HAS_JS and r.APIExists("JS_Mouse_GetState") and r.APIExists("GetTouchedOrFocusedFX")) then return end
  local down = r.JS_Mouse_GetState(1) & 1 ~= 0
  local sx, sy = r.GetMousePosition()
  if down and not Drag.native_down then
    local cx, cy = gfx.screentoclient(sx, sy)
    if not inrect(cx, cy, 0, 0, gfx.w, gfx.h) then
      local tr, info = r.GetTrackFromPoint(sx, sy)
      local thing_track, thing = r.GetThingFromPoint(sx, sy)
      tr = tr or thing_track
      local mixer_slot = tr and thing_track == tr and type(thing) == "string"
        and thing:match("^mcp%.fx")
      -- (REAPER says "the track's FX" for all of its FX chain window and for a plug-in's own floating
      -- window. A drag starts only on the FX list: a knob turned in a plug-in's window that ends over the
      -- rack is not a plug-in dropped on it -- it inserted a copy of that plug-in on every release)
      local on_list = info == 2 and Drag.is_fx_list(r.JS_Window_FromPoint(sx, sy))
      if tr and (on_list or mixer_slot) then
        local drag = { tr = tr, sx = sx, sy = sy }
        -- REAPER reports the actual slot as e.g. "mcp.fxlist 4 fx:4".
        -- Capture it before native DnD takes the mouse away from the mixer;
        -- a previously focused editor may be a *different* FX.
        local index = mixer_slot and tonumber(thing:match("fx:(%d+)"))
        if index and index < r.TrackFX_GetCount(tr) then
          drag.guid = r.TrackFX_GetFXGUID(tr, index)
          drag.exact = drag.guid and drag.guid ~= ""
        end
        Drag.native_fx = drag
      end
    end
  end
  Drag.native_down = down
  local drag = Drag.native_fx
  if not drag then return end
  if down then
    local ok, track_index, item_index, _, fx_index = r.GetTouchedOrFocusedFX(1)
    local focused_track = ok and (track_index == -1 and r.GetMasterTrack(0) or r.GetTrack(0, track_index))
    if not drag.exact and focused_track == drag.tr and item_index == -1 and fx_index and fx_index >= 0 then
      local guid = r.TrackFX_GetFXGUID(drag.tr, fx_index)
      if guid and guid ~= "" then drag.guid = guid end
    end
    local cx, cy = gfx.screentoclient(sx, sy)
    if drag.guid and inrect(cx, cy, 0, 0, gfx.w, gfx.h) then
      Drag.native_preview = { kind = "fx", x = cx, y = cy }
    else Drag.native_preview = nil end
  else
    local cx, cy = gfx.screentoclient(sx, sy)
    -- (let go on the rack itself, not on a window in front of it)
    if drag.guid and abs(sx - drag.sx) + abs(sy - drag.sy) > 8
      and inrect(cx, cy, 0, 0, gfx.w, gfx.h) and not M.elsewhere_at(sx, sy) then
      Drag.native_drop = { tr = drag.tr, guid = drag.guid, x = cx, y = cy }
    end
    Drag.native_fx, Drag.native_preview = nil, nil
  end
end

-- native tooltips: the status text of what's under the mouse, after a short hover
Drag.tip = { text = nil, t = 0, shown = false }
function Drag.tooltip(st)
  local tp = Drag.tip
  local now = r.time_precise()
  local inside = gfx.mouse_x >= 0 and gfx.mouse_y >= 0 and gfx.mouse_x < gfx.w and gfx.mouse_y < gfx.h
  -- (another window over / next to the rack, e.g. the piano roll in the same docker: not inside)
  if inside and HAS_JS and Drag.hwnd and r.APIExists("JS_Window_FromPoint") then
    local h = r.JS_Window_FromPoint(r.GetMousePosition())
    if h and h ~= Drag.hwnd and not (r.APIExists("JS_Window_IsChild") and r.JS_Window_IsChild(Drag.hwnd, h)) then inside = false end
  end
  if inside and not U.reaper_focused() then inside = false end
  if not inside or (State.active and State.active.id ~= "swallow") then st = nil end
  if st ~= tp.text or abs(M.dx or 0) + abs(M.dy or 0) > 0 then
    if tp.shown then r.TrackCtl_SetToolTip("", 0, 0, true) end
    tp.shown = false
    tp.text, tp.t = st, now
    return
  end
  if st and not tp.shown and now - tp.t > 0.6 then
    local sx, sy = r.GetMousePosition()
    r.TrackCtl_SetToolTip(st, sx + 14, sy + 20, true)
    tp.shown = true
  end
end

-- a click anywhere outside the rack (arrange, TCP, mixer, other windows) clears the device selection;
-- clicks inside the plug-in windows of the selected devices keep it
Drag.out_down = false
function Drag.outside_check()
  if not (HAS_JS and r.APIExists("JS_Mouse_GetState")) then return end
  local down = r.JS_Mouse_GetState(3) & 3 ~= 0
  local press = down and not Drag.out_down
  Drag.out_down = down
  if not press or not next(State.sel) then return end
  local sx, sy = r.GetMousePosition()
  local cx, cy = gfx.screentoclient(sx, sy)
  local h = r.JS_Window_FromPoint(sx, sy)
  -- The screen-to-client hit test is authoritative for this gfx window. Dockers can report
  -- a sibling/host HWND for a click that is visibly inside the Rack, so requiring the HWND
  -- tree to agree here spuriously clears device selection when clicking a parameter.
  if cx >= 0 and cy >= 0 and cx < gfx.w and cy < gfx.h then return end
  if State.last_tr and r.ValidatePtr2(0, State.last_tr, "MediaTrack*") then
    for g in pairs(State.sel) do
      local d = State.tree.nodes[g]
      local fw = d and r.TrackFX_GetFloatingWindow(State.last_tr, d.addr)
      if fw and h and (h == fw or r.JS_Window_IsChild(fw, h)) then return end
    end
  end
  State.sel, State.sel_primary, Drag.focus = {}, nil, nil
end

local function loop()
  local char = gfx.getchar()
  if char < 0 then return end
  -- (no input, and the last full tick was a moment ago: nothing to do, REAPER's thread is left alone)
  if U.quiet_tick(char, Drag.awake) then
    r.defer(Drag.run_safe)
    return
  end
  Drag.now = r.time_precise()
  Op.PSC = r.GetProjectStateChangeCount(0)
  KnobSync.observe_undo()

  local scale = (gfx.ext_retina > 0 and gfx.ext_retina or 1) * cfg.scale / 100
  if scale ~= State.scale then
    State.scale = scale
    U.fit_reset()
    update_metrics()
    reset_knobs()
  end

  local now = r.time_precise()
  if now - last_slow > 1 then
    last_slow = now
    load_theme()        -- picks up theme switches and theme-adjuster tweaks
    reset_knobs()       -- re-renders knob images only if the colors changed
    Drag.find_hwnd()    -- the window handle can change when docking/undocking
    save_window()
    Op.save_prefs()
    State.action_name_cache = {}
  end

  update_mouse()
  Drag.native_fx_poll()
  Drag.reconcile_button()
  -- A dock change, modal plug-in or missed mouse-up must never leave the
  -- hand cursor installed on the desktop after panning stops.
  if Drag.grab_held or Drag.grab_cursor_active then
    local focus = r.APIExists("JS_Window_GetFocus") and r.JS_Window_GetFocus()
    local h = Drag.window()
    local owns_focus = not focus or (h and (focus == h or (r.APIExists("JS_Window_IsChild") and r.JS_Window_IsChild(h, focus))))
    -- (a pan: the rack's, or a sampler display's middle-drag; held with whichever button began it. The
    -- hand also stays for a drag that holds it, as moving a sample's region: active.grab)
    local panning = State.active and (State.active.id == "pan" or State.active.middle)
    local holding = panning or (State.active and State.active.grab)
    if not owns_focus and panning then State.active = nil end
    if not (holding and (M.lb or M.mb) and owns_focus) then Drag.grab(false) end
  end
  -- audio files dropped on the window (from the file manager / Media Explorer)
  M.drop = nil
  local okd, fn = gfx.getdropfile(0)
  if okd and okd > 0 and fn and fn ~= "" then
    M.drop = { file = fn, x = gfx.mouse_x, y = gfx.mouse_y }
    gfx.getdropfile(-1)
  end
  -- drops from the MXS Browser (sent through ExtState, screen coordinates)
  local ext_fx
  local bd = r.GetExtState("FXDeviceRack", "drop")
  if bd ~= "" then
    r.DeleteExtState("FXDeviceRack", "drop", false)
    local kind, data, sx, sy = bd:match("^([^\t]*)\t([^\t]*)\t([%-%d%.]+)\t([%-%d%.]+)")
    if kind then
      local cx, cy = gfx.screentoclient(tonumber(sx), tonumber(sy))
      local fields = {}
      for v in (bd .. "\t"):gmatch("([^\t]*)\t") do fields[#fields + 1] = v end
      local s0, s1 = tonumber(fields[6] or ""), tonumber(fields[7] or "")
      -- a razor selection from the browser becomes the RS5k's sample start / end, the preview's pitch its
      -- transpose
      local semis = tonumber(fields[9] or "")
      local ranged = s0 and s1 and (s0 > 0 or s1 < 1)
      Sampler.range = (ranged or semis) and { data, ranged and s0 or 0, ranged and s1 or 1, pitch = semis } or nil
      local slices
      if fields[8] and fields[8] ~= "" then
        slices = {}
        for v in fields[8]:gmatch("[^,]+") do slices[#slices + 1] = tonumber(v) end
        if #slices < 2 then slices = nil end
      end
      if kind == "file" then
        M.drop = { file = data, x = cx, y = cy, ext = true, slices = slices }
      elseif kind == "fx" or kind == "chain" then ext_fx = { name = data, x = cx, y = cy } end
    end
  end
  if Drag.native_drop then
    ext_fx = { source = Drag.native_drop, x = Drag.native_drop.x, y = Drag.native_drop.y }
    Drag.native_drop = nil
  end
  -- an .RfxChain the MXS Browser put on a track: "<track guid>\t<file>\t<its FX guids, comma-separated>"
  local rn = r.GetExtState(EXT, "rack_new")
  if rn ~= "" then
    r.DeleteExtState(EXT, "rack_new", false)
    local tg, path, list = rn:match("^([^\t]*)\t([^\t]*)\t(.*)$")
    local track = tg and track_by_guid(tg)
    if track and cfg.chain_rack then
      local gs = {}
      for g in list:gmatch("[^,]+") do gs[#gs + 1] = g end
      queue("Open FX chain as rack", function()
        local g = Op.rack_chain(track, gs, path)
        if g then State.reveal = g end
      end)
    end
  end
  -- a sample dropped on RS5k manager's window (from the MXS Browser): onto RS5k manager's selected
  -- pad of that drum rack (a new pad if it is empty), else the first free pad from C1
  local da = r.GetExtState("FXDeviceRack", "drumadd")
  if da ~= "" then
    r.DeleteExtState("FXDeviceRack", "drumadd", false)
    local file, tg = da:match("^([^\t]+)\t([^\t]+)")
    local track = tg and track_by_guid(tg)
    if track then
      local info = Drum.scan(track)
      local parent = info and info.parent or track
      local note = tonumber(Drum.ext(parent, "MPLRS5KMAN_LASTACTIVENOTE") or "")
      if not note or note < 0 or note > 127 then
        note = nil
        for n = 36, 127 do
          if not (info and info.pads[n]) then
            note = n
            break
          end
        end
      end
      if note then
        local pad = info and info.pads[note]
        queue("Drop on RS5k manager", function()
          if pad and pad.rs then
            Sampler.set(pad.tr, pad.rs, file, false)
          else
            Drum.add_pad(parent, note, file, true)
          end
          Drum.cache = nil
        end)
      end
    end
  end
  -- insert requests from the MXS Browser (double-click / Enter on one of the rack's devices)
  local cm = r.GetExtState("FXDeviceRack", "cmd")
  if cm ~= "" then
    r.DeleteExtState("FXDeviceRack", "cmd", false)
    local what, tg = cm:match("^insert\t([^\t]+)\t(.+)$")
    local track = tg and track_by_guid(tg)
    if track then
      queue("Insert " .. (({ EQ8 = "Band EQ", MSEQ = "M/S EQ" })[what] or what), function()
        local guid
        if what == "EQ8" or what == "MSEQ" then
          guid = Op.add(track, what == "MSEQ" and Sampler.EQ.FX or "ReaEQ (Cockos)", nil, r.TrackFX_GetCount(track), true)
          if guid then guid = Sampler.EQ.setup(track, guid) or guid end
        elseif what == "RACK" then
          guid = Op.new_rack(track)
        end
        if guid then
          select_only(guid)
          State.reveal = guid
        end
      end)
    end
  end
  if char > 0 then handle_key(char) end
  Drag.step_end()
  -- level meters after changes made elsewhere (REAPER's FX window, the browser, switching tracks);
  -- never right after undoing our own meter edit (that would fight the undo)
  local m_on = tostring(cfg.gain_meters) .. tostring(cfg.gain_meters_rack)
  if State.last_tr and (Drag.m_psc ~= Op.PSC or Drag.m_tr ~= State.last_tr or Drag.m_on ~= m_on) and #State.ops == 0 and not State.active then
    Drag.m_psc, Drag.m_tr, Drag.m_on = Op.PSC, State.last_tr, m_on
    local redo = r.Undo_CanRedo2(0)
    if type(redo) ~= "string" then redo = "" end
    if not redo:find("level meters", 1, true) and r.ValidatePtr2(0, State.last_tr, "MediaTrack*") and Op.meters_plan(State.last_tr) then
      local t = State.last_tr
      queue("MXS Chain: level meters", function() Op.sync_meters(t) end)
    end
  end
  Drag.keylast = Keys.last   -- (draw() is defined before Keys: it reads it from here)
  Drag.outside_check()
  -- the MXS Browser is dragging something over this window: show where it would go
  local hv = r.GetExtState("FXDeviceRack", "hover")
  Drag.ext_hover = nil
  if hv ~= "" then
    local kind, hx, hy, ht = hv:match("^([^\t]*)\t([%-%d%.]+)\t([%-%d%.]+)\t([%d%.]+)")
    if kind and r.time_precise() - tonumber(ht) < 0.4 then
      local cx, cy = gfx.screentoclient(tonumber(hx), tonumber(hy))
      if cx >= 0 and cy >= 0 and cx < gfx.w and cy < gfx.h then Drag.ext_hover = { kind = kind, x = cx, y = cy } end
    end
  end
  if Drag.native_preview then Drag.ext_hover = Drag.native_preview end
  -- displays and playback use every defer; static racks still refresh after 0.1 s.
  -- (the mouse only while it is over the rack: moving it in the arrange view is nothing new to draw here,
  -- and redrawing for it took REAPER's UI thread from the arrange view while scrolling)
  local over = gfx.mouse_x >= 0 and gfx.mouse_y >= 0 and gfx.mouse_x < gfx.w and gfx.mouse_y < gfx.h
  local sig = table.concat({ gfx.w, gfx.h, over and gfx.mouse_x or -1, over and gfx.mouse_y or -1, gfx.mouse_cap, gfx.getchar(65536), Op.PSC,
    r.GetPlayState(), tostring((current_track())), State.scroll_x, State.scale, hv, tostring(Drag.native_preview) }, "|")
  -- (a press, release or double-click this tick, even one only the global mouse state saw: it is
  -- handled while drawing, so a frame not drawn would lose it)
  local busy = State.active or Drag.pending_menu or char ~= 0 or M.wheel ~= 0 or M.hwheel ~= 0 or #State.ops > 0 or M.drop or ext_fx or Drag.redraw
    or M.lpress or M.lrel or M.rpress or M.mpress or M.dbl
    or Drag.menu_wait or State.reveal or newfx.float or now < (newfx.noflt_until or 0) or now < newfx.hide_until or Drag.cur
  -- (meters and playback alone: at most about 30 frames a second. REAPER's arrange view and playhead share
  -- the thread these frames take, and with reaper_60hz it runs 144 times a second or more: a whole rack
  -- 60 times a second kept it under that)
  local every = Drag.fast and 0 or (Drag.live or r.GetPlayState() & 1 == 1) and 1 / 30 - 0.001 or 0.1
  -- (a meter showing a level: every tick is looked at, so its frames can come 120 times a second)
  Drag.awake = (busy or Drag.meters_live) and true or false
  local urgent = busy or sig ~= Drag.sig
  local due = urgent or now - (Drag.drawn or 0) >= every or Drag.live_changed()
  -- (a frame only the meters or the clock ask for takes its turn among the MXS scripts: MXS UI.lua)
  -- (between such frames the meters between devices get frames of their own: Drag.meter_frame, widgets.lua)
  local meters = not due and Drag.meter_due(now)
  if not due and not meters then U.frame_idle("chain")
  -- (the meters' own frames cost next to nothing: they take no turn and leave no gap)
  elseif not urgent and not meters and not U.frame_turn("chain", now) then due = false end
  local drew = false
  if meters then
    drew = true
    Drag.meter_frame(now)
  elseif due then
    drew = true
    Drag.sig, Drag.drawn, Drag.live, Drag.fast = sig, now, false, false
    Drag.meter_spots = {}
    draw()
    -- a click shows at once (a device lights up on the press, not one frame later)
    if M.lpress or M.lrel or M.rpress or M.mpress then Drag.redraw = true end
    if Drag.redraw and not Drag.pending_menu then
      -- the layout moved while drawing (a device grew): draw the settled frame right away
      Drag.redraw = false
      M.lpress, M.lrel, M.rpress, M.dbl, M.mpress, M.wheel, M.hwheel = false, false, false, false, false, 0, 0
      Drag.meter_spots = {}
      draw()
    end
    if Drag.pending_menu then Drag.redraw = false end
    Drag.meter_spots_check()
    U.frame_done("chain")
  end
  -- Poll on every defer tick, even when a static rack only redraws ten times a second.
  Menu.Midi.poll()
  Drag.tooltip(State.status)
  -- not taken by a pad / sample display: insert at the nearest gap (an audio file becomes an RS5k)
  local pend = ext_fx or (M.drop and Sampler.AUDIO[(M.drop.file:match("%.([^.]+)$") or ""):lower()] and M.drop)
  if pend and State.last_tr then
    local best = Drag.nearest_gap(pend.x, pend.y)
    local track = (best and best.tr) or State.last_tr
    local og, pos = best and best.owner and best.owner.guid, best and best.pos or r.TrackFX_GetCount(track)
    local name, file, source = pend.name, pend.file, pend.source
    queue(source and "Copy mixer FX to rack" or (name and "Insert FX" or "Insert sample"), function()
      local new_guid
      if source then
        local src = r.ValidatePtr2(0, source.tr, "MediaTrack*") and Op.node(source.tr, source.guid)
        if src then
          local source_addr = src.addr
          traverse(track)
          local owner = og and State.tree.nodes[og]
          if not og or owner then
            local sidechains = source.tr ~= track and Op.sc_notes(source.tr, src) or {}
            traverse(track)
            owner = og and State.tree.nodes[og]
            r.TrackFX_CopyToTrack(source.tr, source_addr, track, insert_addr(owner, pos), false)
            traverse(track)
            local list = owner and State.tree.nodes[og] and State.tree.nodes[og].children or State.tree.root
            new_guid = list and list[pos + 1] and list[pos + 1].guid
            -- (its sidechain comes along: Op.sc_carry)
            if new_guid and #sidechains > 0 then Op.sc_carry(track, new_guid, sidechains) end
          end
        end
      elseif name == "FXDR:EQ8" or name == "FXDR:MSEQ" then
        -- the browser's Band EQ (a ReaEQ set up as one) and M/S EQ
        new_guid = Op.add(track, name == "FXDR:MSEQ" and Sampler.EQ.FX or "ReaEQ (Cockos)", og, pos, true)
        if new_guid then new_guid = Sampler.EQ.setup(track, new_guid) or new_guid end
      elseif name == "FXDR:RACK" then
        new_guid = Op.new_rack(track)
        if new_guid then Op.move_device(track, new_guid, og, pos) end
      elseif name and name:lower():match("%.rfxchain$") then
        -- an FX chain: every FX it brings, as a rack when that's on (Op.rack_chain)
        traverse(track)
        local before = {}
        for k in pairs(State.tree.nodes) do before[k] = true end
        -- (REAPER loads a chain by its name in the FXChains folder, not by a full path -- the MXS Browser sends one)
        local base = (r.GetResourcePath() .. "/FXChains/"):gsub("\\", "/")
        local rel = name:gsub("\\", "/")
        if rel:sub(1, #base):lower() == base:lower() then
          rel = rel:sub(#base + 1)
        else
          rel = name
        end
        new_guid = Op.add(track, rel, og, pos, false)
        traverse(track)
        local added = {}
        for k in pairs(State.tree.nodes) do
          if not before[k] then added[#added + 1] = k end
        end
        new_guid = Op.rack_chain(track, added, name) or new_guid
      else
        new_guid = Op.add(track, name or "ReaSamplOmatic5000 (Cockos)", og, pos, file ~= nil)
      end
      if new_guid then
        if file then
          local d = Op.node(track, new_guid)
          if d then Sampler.set(track, d.addr, file) end
        end
        select_only(new_guid)
        State.reveal = new_guid
      end
    end)
    -- runs at the end of the next frame, like every other structural edit
  end
  M.drop = nil
  KnobSync.update()
  State.Ghost.update(State.last_tr)
  if HAS_JS then State.Ghost.check_homes(r.time_precise(), State.last_tr) end
  Drag.update_window_placement()
  KnobSync.process_queued_undo()
  Dock.update()
  -- (a frame not drawn left the window as the last capture has it)
  if drew and not meters then Modal.capture() end
  gfx.update()
  if Drag.ui_toggle then
    local request = Drag.ui_toggle
    if request.paint_frames > 0 then
      request.paint_frames = request.paint_frames - 1
    else
      Drag.ui_toggle = nil
      if r.ValidatePtr2(0, request.tr, "MediaTrack*") then
        if request.ctrl then
          r.TrackFX_Show(request.tr, request.addr, 1)
        else toggle_window(request.tr, request.device) end
      end
    end
  end
  r.defer(Drag.run_safe)
end

-- errors are shown and written to Data/FX Device Rack error.log instead of silently stopping the script
function Drag.run_safe()
  local ok, err = xpcall(loop, debug.traceback)
  if ok then return end
  U.release()
  Drag.finish(Drag.cur)
  Drag.grab(false)
  Drag.cancel_paint()
  local msg = TITLE .. " stopped because of an error:\n\n" .. tostring(err)
  r.ShowConsoleMsg(msg .. "\n")
  local file = io.open(r.GetResourcePath() .. "/Data/FX Device Rack error.log", "a")
  if file then
    file:write(os.date("%Y-%m-%d %H:%M:%S "), msg, "\n\n")
    file:close()
  end
  r.MB(msg:sub(1, 1500) .. "\n\n(Also written to Data/FX Device Rack error.log)", TITLE, 0)
end

r.atexit(function()
  Drag.finish(Drag.cur)
  Drag.grab(false)
  Menu.Midi.restore_all()
  Drag.cancel_paint()
  Drag.step_end(true)
  State.Ghost.close_all()
  if cfg.dock_fit and cfg.dock_other then r.SetExtState(EXT, "dock_other", tostring(cfg.dock_other), true) end
  save_window()
  Op.save_prefs(true)
  r.SetToggleCommandState(section, cmd, 0)
  r.RefreshToolbar2(section, cmd)
  gfx.quit()
end)

if FXDR_EXPOSE then
  FXDR_EXPOSE({ nodes = function() return State.tree.nodes end, status = function() return State.status end, knobsync = KnobSync, sel = function() return State.sel end, scroll = function() return State.scroll_x end,
  set_scroll = function(v) State.scroll_x = v end, ghost = State.Ghost, cache = cache, op = Op, cfg = cfg, sc = SC,
  sampler = Sampler, simpler = Simpler, drum = Drum, menu = Menu, drag = Drag, prefs = prefs,
  devices = DeviceAPI, mod = Mod, rack_state = rack_state, save_rack_state = save_rack_state, preset = Preset, newfx = newfx,
  draw_param = draw_param, mouse = M, update_mouse = update_mouse, sends = Sends,
  clear_active = function() State.active = nil end, load_theme = load_theme, colors = function() return C end, drops = function() return State.drops end, gaps = function() return State.gaps end })
end -- test hook

init()
Drag.run_safe()
