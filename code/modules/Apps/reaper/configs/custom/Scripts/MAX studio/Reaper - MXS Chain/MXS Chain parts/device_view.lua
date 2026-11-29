-- @license MIT
-- Device drawing, and the sampler-style RS5k device. Part of MXS Chain.

local ctx = ...
local r, U, floor, ceil, max, min = ctx.r, ctx.U, ctx.floor, ctx.ceil, ctx.max, ctx.min
local abs, sin, cos, clamp, FONT, State = ctx.abs, ctx.sin, ctx.cos, ctx.clamp, ctx.FONT, ctx.State
local cfg, SCP, SC_TYPES, D, px, SK = ctx.cfg, ctx.SCP, ctx.SC_TYPES, ctx.D, ctx.px, ctx.SK
local C, mix, shade, col, rect, inrect = ctx.C, ctx.mix, ctx.shade, ctx.col, ctx.rect, ctx.inrect
local rrect, rframe, text, K, M, button = ctx.rrect, ctx.rframe, ctx.text, ctx.K, ctx.M, ctx.button
local Drag, cache, comp_params = ctx.Drag, ctx.cache, ctx.comp_params
local gain_reduction, rack_state = ctx.gain_reduction, ctx.rack_state
local save_rack_state, queue, Op, SC = ctx.save_rack_state, ctx.queue, ctx.Op, ctx.SC
local Menu, Wave, Sampler, gap_after = ctx.Menu, ctx.Wave, ctx.Sampler, ctx.gap_after
local cell_h, draw_span_handle, knob_cell = ctx.cell_h, ctx.draw_span_handle, ctx.knob_cell
local draw_titlebar, draw_collapsed = ctx.draw_titlebar, ctx.draw_collapsed

---------------------------------------------------------------------------
-- Device drawing
---------------------------------------------------------------------------

State.draw_node, State.draw_sc_panel = nil, nil

function Mod.draw_matrix(tr, d, x, y, w, h)
  local ext = d.extension
  local rows = Mod.targets(tr, d.guid)
  rrect(x + px(2), y + px(3), w - px(5), h - px(6), px(3), C.field)
  text("Mappings " .. #rows .. "/" .. ext.multi_map, x + px(7), y + px(5), w - px(83), px(17), C.text, 4, 2)
  if button("matrixrefresh:" .. d.guid, x + w - px(68), y + px(5), px(17), px(17),
      "↻", false) then Mod.targets(tr, d.guid, true) end
  if inrect(M.x, M.y, x + w - px(68), y + px(5), px(17), px(17)) then
    State.status = "Refresh mappings changed outside the rack"
  end
  local armed = Mod.armed and Mod.armed.guid == d.guid and Mod.armed.tr == tr
  if button("matrixadd:" .. d.guid, x + w - px(48), y + px(5), px(40), px(17),
      "Map", armed and Mod.blink(), #rows >= ext.multi_map and not armed) then
    Mod.arm(d.guid, tr)
  end
  local row_h = max(px(16), floor((h - px(29)) / ext.multi_map))
  local top = y + px(25)
  local label_w = max(px(65), w - px(134))
  local field_w = px(38)
  local function range_field(row, key, fx, fy)
    local id = "matrix:" .. d.guid .. ":" .. row.guid .. ":" .. row.p .. ":" .. key
    local value = row[key]
    local hover = inrect(M.x, M.y, fx, fy, field_w, row_h - px(2))
      and (not State.active or State.active.id == id)
    if hover and M.lpress and not State.active then
      if M.dbl then
        local ok, input = Modal.inputs(ext.name .. " mapping " .. key, 1, "Percent (0 to 100):",
          string.format("%.1f", value * 100))
        local new_value = ok and tonumber(input)
        if new_value then
          new_value = clamp(new_value / 100, 0, 1)
          local lo, hi = row.low, row.high
          if key == "low" then lo = new_value else hi = new_value end
          if Mod.map(tr, d.guid, row.guid, row.p, lo, hi, nil, row.mode) then
            row.low, row.high = lo, hi
            r.Undo_OnStateChangeEx2(0, "Set " .. ext.name .. " mapping range", -1, -1)
          end
        end
        State.active = { id = "swallow" }
      else
        State.active = { id = id, initial = value, current = value, drag = Drag.begin() }
      end
    end
    if State.active and State.active.id == id and (M.lb or M.lrel) then
      State.active.current = clamp(State.active.current + Drag.range_delta(State.active.drag), 0, 1)
      local new_value = State.active.current
      local lo, hi = row.low, row.high
      if key == "low" then lo = new_value else hi = new_value end
      if abs(new_value - row[key]) > 0.0001 and Mod.map(tr, d.guid, row.guid, row.p,
          lo, hi, nil, row.mode, false) then
        row.low, row.high = lo, hi
        State.active.changed = true
      end
      if M.lrel and State.active.changed then
        local committed = Route.read(tr, row.guid, row.p)
        if committed then Route.save(tr, committed) end
        r.Undo_OnStateChangeEx2(0, "Adjust " .. ext.name .. " mapping range", -1, -1)
      end
      if M.lrel then Drag.finish(State.active.drag) end
    end
    rrect(fx, fy, field_w, row_h - px(2), px(2), hover and C.button_hover or C.button)
    local fraction = clamp(row[key], 0, 1)
    rect(fx, fy + row_h - px(4), field_w * fraction, px(2), C.accent)
    text(string.format("%d%%", floor(row[key] * 100 + 0.5)), fx, fy, field_w, row_h - px(2), C.text, 5, 2)
    if hover then
      State.status = key == "low" and (ext.name .. " minimum: drag or double-click to type")
      or (ext.name .. " maximum: drag or double-click to type")
    end
  end
  for slot = 1, ext.multi_map do
    local yy = top + (slot - 1) * row_h
    local row = rows[slot]
    if row then
      text(row.name, x + px(7), yy, label_w - px(2), row_h - px(2), C.text, 4, 2)
      if inrect(M.x, M.y, x + px(7), yy, label_w - px(2), row_h - px(2))
          and M.lpress and not State.active then
        Route.select(d.guid, ext.output_param)
        State.active = { id = "matrixselect:" .. d.guid }
      end
      local fx = x + px(7) + label_w
      range_field(row, "low", fx, yy)
      range_field(row, "high", fx + field_w + px(2), yy)
      if button("matrixmode:" .. d.guid .. ":" .. slot,
          fx + 2 * field_w + px(4), yy, px(20), row_h - px(2),
          row.mode == "modify" and "M" or "T", row.mode == "modify") then
        local next_mode = row.mode == "modify" and "total" or "modify"
        if Mod.map(tr, d.guid, row.guid, row.p, row.low, row.high, nil, next_mode) then
          row.mode = next_mode
          r.Undo_OnStateChangeEx2(0, "Set " .. ext.name .. " mapping to " .. next_mode, -1, -1)
        end
      end
      if button("matrixdel:" .. d.guid .. ":" .. slot,
          fx + 2 * field_w + px(27), yy, px(17), row_h - px(2), "×", false) then
        if Mod.unmap(tr, d.guid, row.guid, row.p) then
          r.Undo_OnStateChangeEx2(0, "Remove " .. ext.name .. " mapping", -1, -1)
        end
      end
    else
      text(slot .. ".  Map a parameter", x + px(7), yy, w - px(14), row_h - px(2), C.faint, 4, 2)
    end
  end
end

function draw_extension_panel(tr, d, x, y, w, h)
  local ext = d.extension
  if not ext then return end
  if ext.output_param and inrect(M.x, M.y, x, y, w, h) and M.lpress then
    Route.select(d.guid, ext.output_param)
  end
  local view_w = ext.multi_map and Mod.matrix_open[d.guid] and w - px(254) or w
  local pad = px(7)
  local gx, gy = x + pad, y + px(28)
  local gw, gh = view_w - pad * 2, max(px(35), h - px(35))
  rrect(x + px(3), y + px(3), view_w - px(6), h - px(6), px(3), C.field)
  text(ext.name, x + pad, y + px(4), view_w - pad * 2, px(16), C.text, 4, 2)
  if ext.multi_map then
    local mopen = button("matrixopen:" .. d.guid, x + view_w - px(81), y + px(5), px(28), px(17), "", Mod.matrix_open[d.guid])
    U.menu_icon(x + view_w - px(81), y + px(5), px(28), px(17), Mod.matrix_open[d.guid] and C.accent_text or C.text, px)
    if mopen then
      Mod.matrix_open[d.guid] = not Mod.matrix_open[d.guid]
      if Mod.matrix_open[d.guid] then Mod.matrix_cache[d.guid] = nil end
      d.h = nil
    end
    if inrect(M.x, M.y, x + view_w - px(81), y + px(5), px(28), px(17)) then
      State.status = "Show or hide " .. ext.name .. "'s mappings (up to " .. ext.multi_map .. ", each with its own range)"
    end
  end
  if ext.output_param then
    local map_id = "extmap:" .. d.guid
    local armed = Mod.armed and Mod.armed.guid == d.guid and Mod.armed.tr == tr
    if button(map_id, x + view_w - px(49), y + px(5), px(42), px(17), "Map", armed and Mod.blink(), false) then
      Mod.arm(d.guid, tr)
    end
    -- (a control under the mouse says what a click on it maps: that stays)
    if armed and not (State.status and State.status:find("^Click to map")) then State.status = "Click a parameter on this track to map " .. ext.name .. " to it" end
  end
  if ext.view == "curve" and (ext.curve or ext.curve_params) then
    -- A device with `curve` has a variable number of points and a tension per
    -- segment; one with only the v1 `curve_params` has a fixed three.
    local cv = ext.curve
    local pair_list = (cv and cv.points) or ext.curve_params
    local pt_max = min(cv and cv.max or #pair_list, #pair_list)
    local n = #pair_list
    if cv then
      n = clamp(floor(r.TrackFX_GetParam(tr, d.addr, cv.count) + 0.5), cv.min or 1, pt_max)
    end
    local function point_at(i)
      return r.TrackFX_GetParamNormalized(tr, d.addr, pair_list[i][1]),
        r.TrackFX_GetParamNormalized(tr, d.addr, pair_list[i][2])
    end
    local function set_point(i, nx, ny)
      if not pair_list[i] then return end
      r.TrackFX_SetParamNormalized(tr, d.addr, pair_list[i][1], clamp(nx, 0, 1))
      r.TrackFX_SetParamNormalized(tr, d.addr, pair_list[i][2], clamp(ny, 0, 1))
    end
    -- tension is a raw -1..1 slider: 0 is a straight segment
    local function tension_at(i)
      if not (cv and cv.tension and cv.tension[i]) then return 0 end
      return clamp(r.TrackFX_GetParam(tr, d.addr, cv.tension[i]), -1, 1)
    end
    local function set_tension(i, k)
      if not (cv and cv.tension and cv.tension[i]) then return end
      r.TrackFX_SetParam(tr, d.addr, cv.tension[i], clamp(k, -1, 1))
    end
    -- the same bend the DSP applies (duck_buddy_shape.lua), so the drawing is the sound: a symmetric
    -- bow, as Ableton's, a superellipse arc x^p + (1 - y)^p = 1 (mirrored for a negative tension),
    -- p = 3 ^ |k|: 1 is straight, 3 at full tension
    local function bend(t, k)
      if abs(k) < 0.001 then return t end
      local p = 3 ^ abs(k)
      if k > 0 then return 1 - (1 - t ^ p) ^ (1 / p) end
      return (1 - (1 - t) ^ p) ^ (1 / p)
    end

    rect(gx, gy, gw, gh, C.bg2 or C.bg)
    col(C.border)
    gfx.line(gx, gy + gh / 2, gx + gw, gy + gh / 2)
    -- (0,0) and (1,1) close the shape and are not draggable
    local points = { { 0, 0 } }
    for i = 1, n do
      local nx, ny = point_at(i)
      points[#points + 1] = { nx, ny }
    end
    points[#points + 1] = { 1, 1 }

    local in_graph = inrect(M.x, M.y, gx, gy, gw, gh)
    -- which segment the pointer is over, by x
    local hover_seg
    if in_graph then
      local pos = (M.x - gx) / gw
      for i = 1, #points - 1 do
        if pos >= points[i][1] and pos <= points[i + 1][1] then
          hover_seg = i
          break
        end
      end
      hover_seg = hover_seg or #points - 1
    end

    -- The shape as one line on screen. A bent segment is cut until every piece is under 2 px: the bend is
    -- steep at one end (t ^ 8 at full tension), so even steps put a straight edge and a corner there.
    local line = {}
    for i = 1, #points - 1 do
      local a, b = points[i], points[i + 1]
      local k = tension_at(i)
      local function at(t)
        return gx + (a[1] + (b[1] - a[1]) * t) * gw, gy + (1 - (a[2] + (b[2] - a[2]) * bend(t, k))) * gh
      end
      local x0, y0 = at(0)
      if i == 1 then line[1] = { x0, y0 } end
      if abs(k) < 0.001 then
        local x1, y1 = at(1)
        line[#line + 1] = { x1, y1 }
      else
        local function cut(t0, x0_, y0_, t1, depth)
          local x1, y1 = at(t1)
          if depth < 12 and (abs(x1 - x0_) > 2 or abs(y1 - y0_) > 2) then
            local tm = (t0 + t1) / 2
            local xm, ym = cut(t0, x0_, y0_, tm, depth + 1)
            return cut(tm, xm, ym, t1, depth + 1)
          end
          line[#line + 1] = { x1, y1 }
          return x1, y1
        end
        cut(0, x0, y0, 1, 0)
      end
    end
    -- a faint fill under it, down to the floor (the gain the shape lets through): a 1 px column per pixel,
    -- side by side, so no two overlap (triangles per piece doubled up at their shared edges: stripes)
    local floor_y = gy + gh
    col(C.accent, 0.10)
    local j = 1
    for xc = floor(gx), floor(gx + gw) - 1 do
      local cx_ = xc + 0.5
      while j < #line - 1 and line[j + 1][1] < cx_ do j = j + 1 end
      local p1, p2 = line[j], line[j + 1]
      local yc = p2[1] > p1[1] and p1[2] + (p2[2] - p1[2]) * (cx_ - p1[1]) / (p2[1] - p1[1]) or p2[2]
      if yc < floor_y then gfx.rect(xc, yc, 1, floor_y - yc, 1) end
    end
    col(C.accent)
    for k = 1, #line - 1 do U.soft_line(line[k][1], line[k][2], line[k + 1][1], line[k + 1][2]) end

    -- Mouse, as on the MXS Piano Roll's envelope lanes (its default mode):
    --   drag a point = move it (Shift: fine)       click open space = a new point, dragged at once
    --   Alt+click a point = delete it              double-click a point = delete it
    --   Alt+drag a segment = bend it (Shift: fine), toward the drag
    --   Alt+double-click a bent segment = straight again
    -- Ctrl+click still deletes a point, as it did before.
    local function remove_point(i)
      local tens = {}
      for t = 1, n + 1 do tens[t] = tension_at(t) end
      -- the points after it move down, and the segment that followed it takes
      -- over, so the rest of the shape keeps its bends
      for t = i, n - 1 do set_point(t, points[t + 2][1], points[t + 2][2]) end
      for t = i, n do set_tension(t, tens[t + 1]) end
      r.TrackFX_SetParam(tr, d.addr, cv.count, n - 1)
      r.Undo_OnStateChangeEx2(0, "Remove " .. ext.name .. " point", 2, -1)
    end
    local can_remove = cv and n > (cv.min or 1)

    local hover_point
    for i = 1, n do
      local pt = points[i + 1]
      local hx, hy = gx + pt[1] * gw, gy + (1 - pt[2]) * gh
      local hover = abs(M.x - hx) <= px(7) and abs(M.y - hy) <= px(7)
      if hover then hover_point = i end
      -- a ring of the ground round each point, so the line stops short of it rather than running into it
      local radius = px(hover and 5 or 4)
      col(C.bg2 or C.bg)
      gfx.circle(hx, hy, radius + px(1.5), 1, 1)
      col(C.accent)
      gfx.circle(hx, hy, radius, 1, 1)
    end

    if hover_point and M.lpress and not State.active then
      local i = hover_point
      local id = "curve:" .. d.guid .. ":" .. i
      if M.dbl and M.curve_new == id then
        -- the second click of a double-click on open space: the first one put
        -- this point here, and it stays
        State.active = { id = "curveskip" }
      elseif can_remove and (M.ctrl or (M.dbl and not M.alt)) then
        remove_point(i)
        State.active = { id = "curveskip" }
      else
        -- with Alt it can still be dragged; let go without moving and it is deleted
        State.active = { id = id, changed = false, vx = M.x, vy = M.y, lx = M.x, ly = M.y, x0 = M.x, y0 = M.y,
          alt_del = M.alt and can_remove and not M.shift }
      end
    end
    if M.lpress then M.curve_new = nil end
    for i = 1, n do
      local id = "curve:" .. d.guid .. ":" .. i
      if State.active and State.active.id == id and (M.lb or M.lrel) then
        -- Shift: a tenth of the mouse's movement, from wherever the drag is
        local factor = M.shift and 0.1 or 1
        State.active.vx = State.active.vx + (M.x - State.active.lx) * factor
        State.active.vy = State.active.vy + (M.y - State.active.ly) * factor
        State.active.lx, State.active.ly = M.x, M.y
        if not State.active.moved and (abs(M.x - State.active.x0) > px(2) or abs(M.y - State.active.y0) > px(2)) then State.active.moved = true end
        if State.active.moved then
          local lo = (points[i] or { 0, 0 })[1] + 0.002
          local hi = (points[i + 2] or { 1, 1 })[1] - 0.002
          set_point(i, clamp((State.active.vx - gx) / gw, min(lo, hi), max(lo, hi)), clamp(1 - (State.active.vy - gy) / gh, 0, 1))
          State.active.changed = true
        end
        if M.lrel then
          if State.active.alt_del and not State.active.moved then
            remove_point(i)
          elseif State.active.changed then
            r.Undo_OnStateChangeEx2(0, State.active.undo or ("Edit " .. ext.name .. " curve"), 2, -1)
          end
        end
      end
    end

    if cv and cv.tension then
      local tid = hover_seg and ("curvet:" .. d.guid .. ":" .. hover_seg)
      if in_graph and M.alt and M.lpress and not State.active and tid and not hover_point then
        if M.dbl then
          -- Alt+double-click: the segment straight again
          if abs(tension_at(hover_seg)) > 0.0005 then
            set_tension(hover_seg, 0)
            r.Undo_OnStateChangeEx2(0, "Straighten " .. ext.name .. " segment", 2, -1)
          end
          State.active = { id = "curveskip" }
        else
          -- it bends toward the drag: up bulges up, down bulges down, whichever
          -- way the segment runs (a rising segment bends down as its tension grows)
          local a, b = points[hover_seg], points[hover_seg + 1]
          State.active = { id = tid, ly = M.y, k = tension_at(hover_seg), dir = (b and a and b[2] < a[2]) and -1 or 1 }
        end
      end
      -- (a plain prefix test: a GUID's "-" is a pattern character, so find("^curvet:" .. guid) never
      -- matched, and an Alt+drag on a segment was taken but never bent it)
      local tprefix = "curvet:" .. d.guid .. ":"
      local curving = State.active and type(State.active.id) == "string" and State.active.id:sub(1, #tprefix) == tprefix
      -- the up / down cursor while Alt is over a segment, and while one is being curved
      if curving or (in_graph and M.alt and not hover_point and not State.active) then
        Drag.want_cur = { 32645, "curve_fadeinout_l_r" }
      end
      if curving then
        local seg = tonumber(State.active.id:match(":(%d+)$"))
        if seg and (M.lb or M.lrel) then
          local dy = (M.y - State.active.ly) * (M.shift and 0.1 or 1)
          State.active.ly = M.y
          State.active.k = clamp(State.active.k + dy / px(60) * State.active.dir, -1, 1)
          set_tension(seg, State.active.k)
          State.active.bent = State.active.bent or dy ~= 0
          if M.lrel and State.active.bent then r.Undo_OnStateChangeEx2(0, "Curve " .. ext.name .. " segment", 2, -1) end
        end
      end
    end

    -- a click on open space adds a point there, and drags it straight away
    if cv and in_graph and M.lpress and not State.active and not M.alt and not hover_point and n < pt_max then
      local nx = clamp((M.x - gx) / gw, 0.002, 0.998)
      local ny = clamp(1 - (M.y - gy) / gh, 0, 1)
      local j = 1
      while j <= n and points[j + 1][1] < nx do j = j + 1 end
      local tens = {}
      for t = 1, n + 1 do tens[t] = tension_at(t) end
      for t = n, j, -1 do set_point(t + 1, points[t + 1][1], points[t + 1][2]) end
      -- the segment the point lands in becomes two, both keeping its bend
      for t = n + 1, j, -1 do set_tension(t + 1, tens[t]) end
      set_tension(j, tens[j])
      set_point(j, nx, ny)
      r.TrackFX_SetParam(tr, d.addr, cv.count, n + 1)
      -- (one undo step for the click and the drag that follows it, on release)
      local id = "curve:" .. d.guid .. ":" .. j
      State.active = { id = id, changed = true, moved = true, undo = "Add " .. ext.name .. " point",
        vx = M.x, vy = M.y, lx = M.x, ly = M.y, x0 = M.x, y0 = M.y }
      M.curve_new = id
    end

    if in_graph then
      if State.active and type(State.active.id) == "string" and State.active.id:find("^curvet:") then
        State.status = string.format("Curve %+d %%", floor((State.active.k or 0) * 100 + 0.5))
      elseif M.alt and hover_point and can_remove then
        State.status = "Alt+click removes this point (drag still moves it)"
      elseif M.alt and cv and cv.tension then
        State.status = "Alt+drag up or down to curve this segment - Alt+double-click: straight again"
      elseif hover_point then
        State.status = cv and "Drag the point (Shift: fine) - Alt+click or double-click removes it" or "Drag a curve point to shape the ducking"
      elseif cv then
        State.status = n < pt_max and "Click to add a point - Alt+drag a segment to curve it"
        or "All " .. pt_max .. " points are in use - Alt+click one to remove it"
      else State.status = "Drag a curve point to shape the ducking" end
    end
  elseif ext.view == "snapshots" and ext.snapshot then
    local selected = floor(r.TrackFX_GetParam(tr, d.addr, ext.snapshot.selector) + 0.5)
    local target_guid = Mod.snapshot_info(tr, d.guid)
    local target = target_guid and State.tree.nodes[target_guid]
    text(target and target.name or "Choose a target in the device menu", gx, gy - px(9), gw, px(13), C.dim, 4, 2)
    local gap = px(2)
    local cw, ch = (gw - gap * 7) / 8, (gh - gap * 7) / 8
    for slot = 0, 63 do
      local xx = gx + (slot % 8) * (cw + gap)
      local yy = gy + floor(slot / 8) * (ch + gap)
      local on = selected == slot
      rrect(xx, yy, cw, ch, px(2), on and C.accent or C.button)
      if inrect(M.x, M.y, xx, yy, cw, ch) then
        State.status = M.ctrl and "Capture current plug-in values in this cell"
          or "Recall cell " .. (slot + 1) .. " (Ctrl+click to capture)"
        if M.lpress and not State.active then
          if M.ctrl and target then
            queue("Capture Snapshot Grid cell", function() Mod.snapshot_capture(tr, d.guid, slot) end)
          else
            r.TrackFX_SetParam(tr, d.addr, ext.snapshot.selector, slot)
            r.Undo_OnStateChangeEx2(0, "Recall Snapshot Grid cell", 2, -1)
          end
          State.active = { id = "snapshot:" .. d.guid }
        end
      end
    end
  elseif ext.view == "scale" and ext.scale then
    -- the Scale map: a column for each note played (from Base, left to right), the note it becomes
    -- lit in its row (from the bottom); the black keys' rows and columns darker. A click edits the map
    -- (as User: a named scale's map is taken over first); a click on the lit cell removes the note.
    local S = ext.scale
    local function v(p) return r.TrackFX_GetParam(tr, d.addr, p) end
    local mapped = S.map(v)
    local base = math.floor(v(S.params.base) + 0.5)
    local NN = { "C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B" }
    local BK = { [1] = true, [3] = true, [6] = true, [8] = true, [10] = true }
    local cs = floor(min(gw / 12, gh / 12))
    local ox, oy = gx + floor((gw - cs * 12) / 2), gy + floor((gh - cs * 12) / 2)
    for column = 0, 11 do
      for row = 0, 11 do
        local cx, cy = ox + column * cs, oy + (11 - row) * cs
        local dark = BK[(base + column) % 12] or BK[(base + row) % 12]
        local lit = mapped[column] and mapped[column] % 12 == row
        rect(cx + 1, cy + 1, cs - 1, cs - 1, lit and C.accent or (dark and shade(C.button, -0.25) or C.button))
        if inrect(M.x, M.y, cx, cy, cs, cs) and not State.active then
          State.status = NN[(base + column) % 12 + 1] .. " played: " .. (mapped[column] and (mapped[column] % 12 == row and ("sent as " .. NN[(base + mapped[column]) % 12 + 1] .. " - click: remove it")
            or ("click: send it as " .. NN[(base + row) % 12 + 1])) or ("removed - click: send it as " .. NN[(base + row) % 12 + 1]))
          if M.lpress then
            State.active = { id = "extscale:" .. d.guid }
            if math.floor(v(S.params.scale) + 0.5) < S.user then
              for i = 0, 11 do r.TrackFX_SetParam(tr, d.addr, S.params.user + i, mapped[i] and mapped[i] % 12 or -1) end
              r.TrackFX_SetParam(tr, d.addr, S.params.scale, S.user)
            end
            r.TrackFX_SetParam(tr, d.addr, S.params.user + column, lit and -1 or row)
            r.Undo_OnStateChangeEx2(0, "Edit " .. ext.name .. " map", 2, -1)
          end
        end
      end
    end
  elseif ext.view == "velocity" and ext.velocity then
    -- the Velocity display: the velocity played (left to right) against the one sent (bottom to top);
    -- outside Lowest..Range dimmed (Gate: cut out), Random a band around the curve, the notes just played
    -- as dots that fade
    local V = ext.velocity
    local P = V.params
    local function v(p) return r.TrackFX_GetParam(tr, d.addr, p) end
    local size = floor(min(gw, gh))
    local ox, oy = gx + floor((gw - size) / 2), gy + floor((gh - size) / 2)
    local function X(vin) return ox + (vin - 1) / 126 * (size - 1) end
    local function Y(vo) return oy + (1 - (vo - 1) / 126) * (size - 1) end
    rect(ox, oy, size, size, shade(C.field, -0.15))
    for k = 1, 3 do
      rect(ox + floor(size * k / 4), oy, 1, size, shade(C.field, 0.06))
      rect(ox, oy + floor(size * k / 4), size, 1, shade(C.field, 0.06))
    end
    local mode = floor(v(P.mode) + 0.5)
    local lo = v(P.lowest)
    local top = min(127, lo + v(P.range))
    if mode ~= 2 then
      local dim = mode == 1 and shade(C.field, -0.4) or shade(C.field, -0.28)
      if lo > 1 then rect(ox, oy, floor(X(lo) - ox), size, dim) end
      if top < 127 then
        local tx = floor(X(top)) + 1
        rect(tx, oy, ox + size - tx, size, dim)
      end
    end
    local rnd = v(P.random)
    local prev
    for vin = 1, 127 do
      local out = V.curve(vin, v)
      if out then
        local x_ = floor(X(vin))
        if rnd > 0 then
          local a_, b_ = Y(min(127, out + rnd)), Y(max(1, out - rnd))
          gfx.set(C.accent[1], C.accent[2], C.accent[3], 0.18)
          gfx.rect(x_, floor(a_), max(1, ceil(X(vin + 1) - x_)), max(1, floor(b_ - a_)), 1)
        end
        col(C.accent)
        if prev then U.soft_line(prev[1], prev[2], X(vin), Y(out)) end
        prev = { X(vin), Y(out) }
      else prev = nil end
    end
    -- the notes played (the JSFX reports the last one and a count)
    V.dots = V.dots or {}
    local dots = V.dots[d.guid] or { n = v(P.played) }
    V.dots[d.guid] = dots
    local now = r.time_precise()
    local n_ = v(P.played)
    if n_ ~= dots.n then
      dots.n = n_
      dots[#dots + 1] = { v(P.last_in), v(P.last_out), now }
      if #dots > 24 then table.remove(dots, 1) end
    end
    for i = #dots, 1, -1 do
      local dt_ = dots[i]
      local a_ = 1 - (now - dt_[3]) / 1.5
      if a_ <= 0 then
        table.remove(dots, i)
      else
        gfx.set(C.text[1], C.text[2], C.text[3], a_)
        gfx.circle(X(dt_[1]), Y(dt_[2]), max(2, px(3)), true, true)
        Drag.live = true
      end
    end
    if inrect(M.x, M.y, ox, oy, size, size) then
      local vin = clamp(floor((M.x - ox) / max(1, size - 1) * 126 + 1.5), 1, 127)
      local o = V.curve(vin, v)
      State.status = "Velocity " .. vin .. " is sent as " .. (o and (o .. (rnd > 0 and (" (+/- " .. floor(rnd + 0.5) .. ")") or "")) or "nothing (Gate)")
    end
  elseif ext.view == "tuner" and ext.tuner then
    -- The detector reports in blocks. Ease the display between updates and
    -- fade it continuously when the input falls below the detector threshold.
    local P = ext.tuner
    local frequency = r.TrackFX_GetParam(tr, d.addr, P.freq)
    local clar = r.TrackFX_GetParam(tr, d.addr, P.clarity)
    local ref = r.TrackFX_GetParam(tr, d.addr, P.ref)
    local now = Drag.now or r.time_precise()
    local tuner = d.tun or {}
    d.tun = tuner
    local dt = clamp(now - (tuner.frame_at or now), 0, 0.1)
    tuner.frame_at = now
    local valid = frequency > 0 and clar > 0.5 and ref > 0
    if valid then
      local midi = 69 + 12 * math.log(frequency / ref, 2)
      local n = floor(midi + 0.5)
      local c = (midi - n) * 100
      if tuner.n == n and tuner.c then tuner.c = tuner.c + (c - tuner.c) * (1 - math.exp(-dt / 0.08)) else tuner.c = c end
      tuner.n, tuner.f, tuner.at = n, frequency, now
    end
    local fade_time = valid and 0.06 or 0.48
    tuner.alpha = clamp((tuner.alpha or 0) + ((valid and 1 or 0) - (tuner.alpha or 0)) * (1 - math.exp(-dt / fade_time)), 0, 1)
    Drag.live = true
    local NN = { "C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B" }
    local shown = tuner.n and tuner.alpha > 0.015
    rect(gx, gy, gw, gh, C.bg2 or C.bg)
    local bar_y, bar_h = gy + gh - px(18), px(10)
    local cx = gx + gw / 2
    -- the scale: -50 .. +50 cents, a tick every 10
    for k = -5, 5 do rect(floor(cx + k * (gw - px(16)) / 10), bar_y - px(k % 5 == 0 and 4 or 2), 1, px(k % 5 == 0 and 4 or 2), C.faint) end
    rect(gx + px(8), bar_y, gw - px(16), bar_h, C.button)
    if shown then
      local good = math.abs(tuner.c) <= 3
      local tc = good and { 0.35, 0.85, 0.45 } or C.accent
      local xx = cx + clamp(tuner.c, -50, 50) / 100 * (gw - px(16))
      rect(floor(min(cx, xx)), bar_y, max(px(2), floor(math.abs(xx - cx))), bar_h, tc, tuner.alpha)
      rect(floor(xx) - 1, bar_y - px(3), px(3), bar_h + px(6), C.text, tuner.alpha)
      gfx.setfont(9, FONT, px(30), string.byte("b"))
      text(NN[tuner.n % 12 + 1] .. (floor(tuner.n / 12) - 1), gx, gy, gw, gh - px(30), mix(C.faint, good and tc or C.text, tuner.alpha), 5, 9)
      text(("%+.1f cents   %.2f Hz"):format(tuner.c, tuner.f), gx, bar_y - px(22), gw, px(14), mix(C.faint, C.dim, tuner.alpha), 5, 2)
    else
      text("Play a note", gx, gy, gw, gh - px(30), C.faint, 5, 2)
    end
    rect(floor(cx), bar_y - px(2), 1, bar_h + px(4), C.text)
  elseif ext.view == "steps" and ext.step_params then
    local count, rows, first = ext.step_params.count or 16, ext.step_params.rows or 4, ext.step_params.first or 0
    local labels = ext.step_params.labels or {}
    local label_w = px(43)
    local cw = (gw - label_w) / count
    local rh = gh / rows
    for row = 1, rows do
      local yy = gy + (row - 1) * rh
      text(labels[row] or tostring(row), gx, yy, label_w - px(2), rh, C.dim, 4, 2)
      for step = 1, count do
        local xx = gx + label_w + (step - 1) * cw
        local param = first + step - 1 + (ext.step_params.lanes and (row - 1) * count or 0)
        local value = r.TrackFX_GetParamNormalized(tr, d.addr, param)
        -- level rows run top to bottom from full to the lowest step, the way their
        -- labels read ("1", "7/8" ... "1/8"): the top row is a value of 1
        local level = (rows - row + 1) / rows
        local selected = ext.step_params.lanes and value >= 0.5 or math.floor(value * rows + 0.5) == rows - row + 1
        rrect(xx + px(1), yy + px(1), max(1, cw - px(2)), max(1, rh - px(2)), px(2),
          selected and C.accent or C.button)
        if inrect(M.x, M.y, xx, yy, cw, rh) and M.lpress and not State.active then
          r.TrackFX_SetParamNormalized(tr, d.addr, param,
            selected and 0 or (ext.step_params.lanes and 1 or level))
          -- (held and dragged along the row: the steps passed are set the same way -- on at this row's level,
          -- or off where they are on in this row; one undo point with the release)
          State.active = { id = "extstep:" .. d.guid, row = row, on = not selected, done = { [step] = true } }
        end
      end
    end
    local act = State.active
    if act and act.id == "extstep:" .. d.guid and act.row then
      if M.lb then
        local step = floor((M.x - gx - label_w) / cw) + 1
        if step >= 1 and step <= count and not act.done[step] then
          act.done[step] = true
          local row = act.row
          local param = first + step - 1 + (ext.step_params.lanes and (row - 1) * count or 0)
          local value = r.TrackFX_GetParamNormalized(tr, d.addr, param)
          local selected = ext.step_params.lanes and value >= 0.5 or floor(value * rows + 0.5) == rows - row + 1
          if act.on and not selected then
            r.TrackFX_SetParamNormalized(tr, d.addr, param, ext.step_params.lanes and 1 or (rows - row + 1) / rows)
          elseif not act.on and selected then
            r.TrackFX_SetParamNormalized(tr, d.addr, param, 0)
          end
        end
      end
      if M.lrel or not M.lb then
        local n = 0
        for _ in pairs(act.done) do n = n + 1 end
        r.Undo_OnStateChangeEx2(0, "Edit " .. ext.name .. (n > 1 and " steps" or " step"), 2, -1)
        act.row = nil
      end
    end
  else
    -- Display the actual JSFX output, including changes made by automation.
    local output = ext.output_param or ext.meter_param
    local value = output and r.TrackFX_GetParamNormalized(tr, d.addr, output) or 0
    d.ext_history = d.ext_history or {}
    local hist = d.ext_history
    if not d.ext_last_t or Drag.now - d.ext_last_t > 0.025 then
      hist[#hist + 1] = value
      if #hist > 90 then table.remove(hist, 1) end
      if ext.input_meter_param then
        d.ext_input_history = d.ext_input_history or {}
        local input_hist = d.ext_input_history
        input_hist[#input_hist + 1] = r.TrackFX_GetParamNormalized(tr, d.addr, ext.input_meter_param)
        if #input_hist > 90 then table.remove(input_hist, 1) end
      end
      if ext.aux_meter_param then
        d.ext_aux_history = d.ext_aux_history or {}
        local aux_hist = d.ext_aux_history
        aux_hist[#aux_hist + 1] = r.TrackFX_GetParamNormalized(tr, d.addr, ext.aux_meter_param)
        if #aux_hist > 90 then table.remove(aux_hist, 1) end
      end
      d.ext_last_t = Drag.now
    end
    rect(gx, gy, gw, gh, C.bg2 or C.bg)
    col(C.border)
    gfx.line(gx, gy + gh / 2, gx + gw, gy + gh / 2)
    local function plot(history, color)
      if not history then return end
      col(color)
      local last_x, last_y
      for i = 1, #history do
        local xx = gx + (i - 1) * gw / 89
        local yy = gy + (1 - clamp(history[i], 0, 1)) * gh
        if last_x then U.soft_line(last_x, last_y, xx, yy) end
        last_x, last_y = xx, yy
      end
    end
    plot(d.ext_input_history, C.on)
    plot(d.ext_aux_history, C.faint)
    plot(hist, C.accent)
  end
  if ext.multi_map and view_w < w then
    Mod.draw_matrix(tr, d, x + view_w, y, w - view_w, h)
  end
end

---------------------------------------------------------------------------
-- A parameter's mappings, for the plain view's knobs and the devices' own views (the sampler, the rack's
-- macros) alike: what it is mapped to (a macro of its rack R, a modulator through the modulation mixer, a
-- link of REAPER's own), the depth handle and the Modify / Total badge, and the range ring.
---------------------------------------------------------------------------

function Drag.map_info(tr, d, p, R)
  local st = R and rack_state(tr, R)
  local route = Route.read(tr, d.guid, p)
  local selected_link = Route.current(route)
  if not selected_link and Route.selected then
    local source_guid, source_param = Route.selected:match("^(.-):(%d+)$")
    source_param = tonumber(source_param)
    if source_guid and source_param then
      local native = Mod.native_link(tr, source_guid, d.guid, p, source_param)
      if native then
        selected_link = { guid = source_guid, param = source_param,
        mode = "total", low = native.low, high = native.high, anchor = 0.5 }
      end
    end
  end
  local mapping = st and st.lookup[d.guid .. ":" .. p]
  if route then
    mapping = nil
    if selected_link and R and R.macro and selected_link.guid == R.macro.guid then
      for _, candidate in ipairs(st.maps) do
        if candidate.guid == d.guid and candidate.p == p
            and candidate.k == selected_link.param + 1 then
              mapping = candidate
              break
            end
      end
    end
  end
  local control = selected_link or mapping
  local info = { R = R, st = st, route = route, selected_link = selected_link, mapping = mapping, control = control,
    map_mode = st and st.map_mode, mod_mode = Mod.armed and Mod.armed.tr == tr and Mod.armed.guid ~= d.guid }
  info.mapped_modify = control and control.mode == "modify"
  info.mapped_total = route and Route.has_total(route)
    or (control and not info.mapped_modify)
    or (not route and not info.mapped_modify and Mod.any_native_link(tr, d, p))
  info.v = route and not Route.has_total(route) and route.base
    or r.TrackFX_GetParamNormalized(tr, d.addr, p)
  -- modulated: the knob at its base, the arc to where it is now (as for a MIDI-controlled knob). Through
  -- the Rack's modulation mixer (macros and devices in Modify mode): the mixer's output, worked out from its
  -- sources; otherwise REAPER's own modulation of the parameter
  if route and not Route.has_total(route) then
    info.live = Route.output(tr, route)
  elseif not mapping then
    local base, now_v = Mod.modulated(tr, d.addr, p)
    if base then info.v, info.live = base, now_v end
  end
  return info
end

-- the knob turned while it is mapped: its base (Modify) moves, not the parameter itself
function Drag.map_set(tr, d, p, info, id, new_value)
  local route, mapping = info.route, info.mapping
  if route then
    return Route.set_base(tr, route, new_value,
    not (State.active and State.active.id == id and M.lb))
  end
  if not mapping then return false end
  local origin = State.active and State.active.id == id and State.active.macro_origin
  if not origin then
    origin = { value = info.v, min = mapping.min, max = mapping.max }
    if State.active and State.active.id == id then State.active.macro_origin = origin end
  end
  return Op.macro_target_edit(tr, info.R, mapping, d, new_value, origin)
end
-- a setter for a knob that may be mapped: the base when it is, else plain(new_value, commit)
function Drag.map_setter(tr, d, p, info, id, label, plain)
  if not (info.route or info.control) then return plain end
  return function(new_value, commit)
    if new_value ~= nil then return Drag.map_set(tr, d, p, info, id, new_value) end
    if commit and (info.mapped_modify or info.route and not info.mapped_total) then
      if info.route then Route.save(tr, info.route) end
      if info.mapping then save_rack_state(tr, info.R, info.st) end
      r.Undo_OnStateChangeEx2(0, "Modify mapping: " .. label, -1, -1)
    end
    return info.mapped_modify
  end
end

-- the badge (top right: which source, Modify / Total -- a click switches) and the depth handle (top left of
-- a knob: dragged, the range): their presses, before the control itself is drawn
function Drag.map_input(tr, d, p, info, id, x, y, cw, kind)
  local control, mapping, R, st, selected_link, route = info.control, info.mapping, info.R, info.st, info.selected_link, info.route
  local mapped_modify, map_mode, mod_mode, v = info.mapped_modify, info.map_mode, info.mod_mode, info.v
  local inp = { mode_id = "macromode:" .. id, span_id = "macrospan:" .. id }
  local badge_w = px(23)
  inp.badge_x, inp.badge_y, inp.badge_w = x + cw - badge_w - px(2), y + px(1), badge_w
  local mode_hover = control and not map_mode and not mod_mode
    and inrect(M.x, M.y, inp.badge_x, inp.badge_y, badge_w, px(12))
  if mode_hover and M.lpress and not State.active then State.active = { id = inp.mode_id } end
  if State.active and State.active.id == inp.mode_id and M.lrel and mode_hover then
    local next_mode = mapped_modify and "total" or "modify"
    queue("Set mapping to " .. next_mode, function()
      local lo, hi = control.low or control.min, control.high or control.max
      local ok
      if mapping and R and R.macro then
        ok = Op.map(tr, R.guid, mapping.k, d.guid, p, lo, hi, false, next_mode)
        if ok then
          mapping.mode = next_mode
          save_rack_state(tr, R, st)
        end
      elseif selected_link then
        ok = Mod.map(tr, selected_link.guid, d.guid, p,
          lo, hi, nil, next_mode)
      end
      if ok then
        if next_mode == "total" and Drag.focus and Drag.focus.id == id then Drag.focus = nil end
      end
    end)
  end
  local knob_x, knob_y = x + cw / 2, y + px(17) + D.knob
  -- Match the blue MIDI handle on rack macros: upper-left of a knob,
  -- or the left edge of a compact switch/chooser.
  inp.span_x = kind == "knob" and knob_x - D.knob - px(2) or x + px(5)
  inp.span_y = kind == "knob" and knob_y - D.knob + px(1) or y + px(23)
  local span_hover = mapped_modify and control and not map_mode and not mod_mode
    and (M.x - inp.span_x)^2 + (M.y - inp.span_y)^2 <= px(6)^2
  if span_hover and M.lpress and not State.active then
    local lo, hi = control.low or control.min, control.high or control.max
    local source = selected_link and Op.node(tr, selected_link.guid)
      or (mapping and R and R.macro)
    State.active = { id = inp.span_id, start_min = lo,
      start_scale = hi - lo, start_value = v,
      source_value = source and r.TrackFX_GetParamNormalized(tr, source.addr,
        selected_link and selected_link.param or mapping.k - 1) or 0.5,
      scale = hi - lo, drag = Drag.begin() }
  end
  if State.active and State.active.id == inp.span_id and (M.lb or M.lrel) then
    State.active.scale = clamp(State.active.scale + Drag.range_delta(State.active.drag), -1, 1)
    local scale = State.active.scale
    local mn = route and State.active.start_min
      or State.active.start_value - State.active.source_value * scale
    local current_lo, current_hi = control.low or control.min, control.high or control.max
    if abs(current_lo - mn) > 0.0001 or abs(current_hi - (mn + scale)) > 0.0001 then
      if route and selected_link then
        if Route.assign(tr, selected_link.guid, selected_link.param, d.guid, p,
            "modify", mn, mn + scale, false) then
          selected_link.low, selected_link.high = mn, mn + scale
          if mapping then mapping.min, mapping.max = mn, mn + scale end
        end
      elseif mapping then
        Op.macro_range(tr, R, mapping, d, mn, mn + scale)
      end
    end
    State.active.changed = abs(scale - State.active.start_scale) > 0.0001
    if M.lrel and State.active.changed then
      if route then
        local committed = Route.read(tr, d.guid, p)
        if committed then Route.save(tr, committed) end
      end
      if mapping then save_rack_state(tr, R, st) end
      r.Undo_OnStateChangeEx2(0, "Adjust macro modulation range", -1, -1)
    end
    if M.lrel then Drag.finish(State.active.drag) end
  end
  -- Alt+Shift+click: the range one way only from where the knob is set, or both ways (as a MIDI-controlled
  -- knob). The modulator's value the knob sits at its base at: 0 (one way), or the middle (both ways)
  local link = route and selected_link and Route.find(route, selected_link.guid, selected_link.param)
  if link and mapped_modify and not map_mode and not mod_mode and M.lpress and M.alt and M.shift and not State.active
      and inrect(M.x, M.y, x, y, cw, D.cellh) then
    link.anchor = abs((link.anchor or 0.5) - 0.5) < 0.01 and 0 or 0.5
    selected_link.anchor = link.anchor
    Route.apply(tr, route)
    Route.save(tr, route)
    r.Undo_OnStateChangeEx2(0, link.anchor == 0 and "Modulation: one way" or "Modulation: both ways", -1, -1)
    State.active = { id = "swallow" }
    State.status = link.anchor == 0 and "Modulation one way from where the knob is set (Alt+Shift+click: both ways)"
      or "Modulation both ways around where the knob is set (Alt+Shift+click: one way)"
  end
  inp.mode_hover, inp.span_hover = mode_hover, span_hover
  return inp
end

-- A ring just outside a knob from value lo to hi: drawn as the knob's own arc is (look.lua, render_knob),
-- antialiased a pixel at a time, round at its ends, around the same center (the knob is placed on whole
-- pixels: so is the ring's center).
function Drag.knob_ring(cx, cy, lo, hi, color, alpha)
  lo, hi = clamp(min(lo, hi), 0, 1), clamp(max(lo, hi), 0, 1)
  local a0, a1 = K.A0 + (K.A1 - K.A0) * lo, K.A0 + (K.A1 - K.A0) * hi
  local size = 2 * D.knob + px(4)
  local ox, oy = floor(cx - size / 2 + 0.5), floor(cy - size / 2 + 0.5)
  local c0x, c0y = ox + size / 2, oy + size / 2
  local hw = max(0.7, 0.75 * State.scale)                      -- half its width
  local rc = D.knob + max(1.5, 1.6 * State.scale) + hw          -- its center line: a gap outside the knob's own
  local ax, ay = c0x + sin(a0) * rc, c0y - cos(a0) * rc
  local bx, by = c0x + sin(a1) * rc, c0y - cos(a1) * rc
  local reach = rc + hw + 1
  alpha = alpha or 1
  for py = floor(c0y - reach), ceil(c0y + reach) do
    local yy = py + 0.5
    for pxl = floor(c0x - reach), ceil(c0x + reach) do
      local xx = pxl + 0.5
      local dx, dy = xx - c0x, yy - c0y
      local dist = math.sqrt(dx * dx + dy * dy)
      if dist <= reach and dist >= rc - hw - 1 then
        local ang = math.atan(dx, -dy)
        local gap
        if ang >= a0 and ang <= a1 then
          gap = abs(dist - rc)
        else
          gap = math.sqrt(min((xx - ax) ^ 2 + (yy - ay) ^ 2, (xx - bx) ^ 2 + (yy - by) ^ 2))
        end
        local coverage = clamp(hw + 0.5 - gap, 0, 1)
        if coverage > 0.02 then
          gfx.set(color[1], color[2], color[3], coverage * alpha)
          gfx.rect(pxl, py, 1, 1, 1)
        end
      end
    end
  end
  gfx.a = 1
end

-- the other sources' ranges (faint), the selected one's range and its depth handle, and the badge: shown
-- while the control is hovered or its mapping adjusted (it says which source a drag changes)
-- (warp: the knob's position for a parameter value, for a knob drawn on a curve -- the compressor's)
function Drag.map_draw(tr, d, p, info, id, x, y, cw, kind, inp, v, hover, warp)
  local route, selected_link, control, mapping = info.route, info.selected_link, info.control, info.mapping
  local function ring(lo, hi, color)
    if warp then lo, hi = warp(clamp(lo, 0, 1)), warp(clamp(hi, 0, 1)) end
    Drag.knob_ring(x + cw / 2, y + px(17) + D.knob, lo, hi, color)
  end
  local mapped_modify = info.mapped_modify
  if route and kind == "knob" then
    for _, other in ipairs(route.links) do
      if other ~= selected_link and other.mode == "modify" then
        local amount = other.high - other.low
        ring(v - (other.anchor or 0.5) * amount, v + (1 - (other.anchor or 0.5)) * amount, C.faint)
      end
    end
  end
  local adjusting = State.active and (State.active.id == inp.span_id or State.active.id == inp.mode_id or State.active.id == id)
  if mapped_modify then
    local range_lo, range_hi = control.low or control.min, control.high or control.max
    if route and selected_link then
      local amount = range_hi - range_lo
      range_lo, range_hi = v - (selected_link.anchor or 0.5) * amount,
        v + (1 - (selected_link.anchor or 0.5)) * amount
    end
    if kind == "knob" then
      ring(range_lo, range_hi, C.accent)
    else
      local bx, by, bw, bh = x + px(6), y + px(15), cw - px(12), px(17)
      local lo = clamp(min(range_lo, range_hi), 0, 1)
      local hi = clamp(max(range_lo, range_hi), 0, 1)
      rect(bx + bw * lo, by + bh - px(2), max(px(1), bw * (hi - lo)), px(2), C.accent)
    end
    draw_span_handle(inp.span_x, inp.span_y, max(px(3), 3), abs(range_hi - range_lo),
      inp.span_hover or (State.active and State.active.id == inp.span_id), true)
  end
  if control and (hover or adjusting or inp.mode_hover) then
    rrect(inp.badge_x, inp.badge_y, inp.badge_w, px(12), px(2), mapped_modify and C.accent or C.map)
    text((mapping and tostring(mapping.k) or "L") .. (mapped_modify and "M" or "T"),
      inp.badge_x, inp.badge_y, inp.badge_w, px(12),
      { 0.05, 0.05, 0.05 }, 5, 2)
  end
  if control then
    if inp.mode_hover then
      State.status = (mapping and ("Macro " .. mapping.k) or "Modulator")
      .. ": " .. (mapped_modify and "Modify" or "Total") .. " (click to switch)"
    end
    if inp.span_hover or State.active and State.active.id == inp.span_id then
      State.status = "Drag the blue dot to change the modulation's depth   (Alt+Shift+click the knob: one way / both ways)"
    end
  end
end

-- The same for a knob drawn on a curve of the parameter's own values (the compressor's, the reverb's):
-- pos(value) is the knob's position for a value, val(pos) the value for a position. -> as mapped_knob, and
-- the knob's base and live positions and the warp for map_draw.
function Drag.mapped_curve_knob(tr, d, p, id, label, x, y, R, pos, val, plain_setter)
  local _, mn, mx = r.TrackFX_GetParamEx(tr, d.addr, p)
  local span = (mx or 1) - (mn or 0)
  if abs(span) < 1e-12 then span = 1 end
  mn = mn or 0
  local function value_of(norm) return mn + norm * span end
  local info = Drag.map_info(tr, d, p, R)
  local inp = Drag.map_input(tr, d, p, info, id, x, y, D.cellw, "knob")
  local setter = plain_setter
  if info.route or info.control then
    local mapped = Drag.map_setter(tr, d, p, info, id, label, plain_setter)
    setter = function(new_pos, commit)
      if new_pos ~= nil then return mapped(clamp((val(new_pos) - mn) / span, 0, 1)) end
      return mapped(nil, commit)
    end
  end
  local base_pos = (info.route or info.control) and pos(value_of(info.v)) or nil
  local live_pos = info.live and pos(value_of(info.live)) or nil
  local can_drag = not info.map_mode and not info.mod_mode and not info.mapped_total
  return info, inp, setter, can_drag, base_pos, live_pos, function(norm) return pos(value_of(norm)) end
end

-- A knob of a device's own view (the sampler, the compressor, the reverb, a rack's macros) that may be
-- mapped, as the plain view's knobs are: info (Drag.map_info) and the badge / handle input run before
-- knob_cell, map_draw after it; the knob's value and its setter come from here.
function Drag.mapped_knob(tr, d, p, id, label, x, y, R, plain_setter)
  local info = Drag.map_info(tr, d, p, R)
  local inp = Drag.map_input(tr, d, p, info, id, x, y, D.cellw, "knob")
  local setter = Drag.map_setter(tr, d, p, info, id, label, plain_setter)
  local can_drag = not info.map_mode and not info.mod_mode and not info.mapped_total
  return info, inp, setter, can_drag
end

local function draw_param(tr, d, prm, x, y, ctx, ch)
  local id = "p" .. d.guid .. ":" .. prm.p
  local R = ctx.rack
  -- (what the parameter is mapped to, and where it is: shared with the devices' own views, Drag.map_info)
  local info = Drag.map_info(tr, d, prm.p, R)
  local st, route, selected_link, mapping, control = info.st, info.route, info.selected_link, info.mapping, info.control
  local map_mode, mod_mode = info.map_mode, info.mod_mode
  local mapped_modify, mapped_total = info.mapped_modify, info.mapped_total
  local v, live = info.v, info.live
  if mapping and R and R.macro and not mapping.repair_queued and Drag.now >= (mapping.next_check or 0) then
    mapping.next_check = Drag.now + 0.5
    if not Op.macro_link(tr, R, mapping, d) then
      mapping.repair_queued = true
      queue("Restore macro mapping", function()
        Op.map(tr, R.guid, mapping.k, d.guid, prm.p,
          mapping.min, mapping.max, false, mapping.mode)
        mapping.repair_queued = nil
      end)
    end
  end
  -- the Gain's own texts, for any value of its parameter (the knob asks for values it moves to as well)
  local function gain_text(value)
      if prm.p == 1 then
        if value <= -71.995 then return "-inf dB" end
        if r.TrackFX_GetParam(tr, d.addr, 2) >= 0.5 then
          return string.format("%.1f %%", 100 * 10 ^ (value / 20))
        end
        -- (a hair under 0 dB, as a drag passes it, reads 0.00 -- not "-0.00")
        if abs(value) < 0.005 then value = 0 end
        return string.format("%.2f dB", value)
      elseif prm.p == 0 then
        return value >= 0.5 and "On" or "Off"
      elseif prm.p == 2 then
        return value >= 0.5 and "%" or "dB"
      elseif prm.p == 4 then
        return string.format("%d %%", floor(value + 0.5))
      elseif prm.p == 6 then
        local v = floor(value + 0.5)
        return v < 0 and (-v .. "M") or (v > 0 and (v .. "S") or "0")
      end
  end
  local function fmt()
    if d.fxdr_gain then
      local t_ = gain_text(r.TrackFX_GetParam(tr, d.addr, prm.p))
      if t_ then return t_ end
    end
    -- the plug-in is asked for its text only when the value moved (or every 0.4 s, for texts that
    -- depend on other parameters): asking every frame can be slow with big plug-ins
    d.fv = d.fv or {}
    local fc = d.fv[prm.p]
    if fc and fc.v == v and Drag.now - fc.t < 0.4 then return fc.s end
    local _, fv
    if (route and not Route.has_total(route)) or live then
      _, fv = r.TrackFX_FormatParamValueNormalized(tr, d.addr, prm.p, v, "")
    else
      _, fv = r.TrackFX_GetFormattedParamValue(tr, d.addr, prm.p, "")
    end
    fv = fv ~= "" and fv or string.format("%.2f", v)
    fv = DeviceAPI.format_value(tr, d, prm, v, fv)
    d.fv[prm.p] = { v = v, t = Drag.now, s = fv }
    return fv
  end

  local cw = D.cellw
  ch = ch or D.cellh
  local hover_cell = inrect(M.x, M.y, x, y, cw, ch) and not State.active
  local kind = prm.kind or "knob"
  if kind == "enum" and not prm.steps then kind = "knob" end
  if kind == "readout" then
    text(prm.name, x + px(2), y + px(1), cw - px(4), px(13), C.dim, 5, 2)
    local bw, bh = cw - px(12), px(17)
    local bx, by = x + floor((cw - bw) / 2), y + px(15)
    rrect(bx, by, bw, bh, px(2), C.field)
    text(fmt(), bx + px(3), by, bw - px(6), bh, C.field_text, 5, 2)
    if hover_cell then State.status = prm.name .. ": " .. fmt() end
    return
  end
  local inp = Drag.map_input(tr, d, prm.p, info, id, x, y, cw, kind)
  local mode_hover, span_hover = inp.mode_hover, inp.span_hover
  -- (a parameter doesn't select its device - only the title bar does; a click counts as touching it, so
  -- REAPER's "last touched FX parameter" actions - e.g. alt+A, show its envelope - get it)
  if hover_cell and M.lpress and not route and not control and not mod_mode and not mode_hover and not span_hover
      and not (kind == "knob" and M.alt and M.shift and Menu.Midi.get(Menu.Midi.control_id(tr, id))) then
    Op.touch_param(tr, d.addr, prm.p)
  end
  if hover_cell and M.rpress then State.menu_req = { kind = "param", d = d, prm = prm } end

  local function set_mapped_value(new_value) return Drag.map_set(tr, d, prm.p, info, id, new_value) end

  local hover, clicked, _, badge_hover
  local dim = not d.enabled or mapped_total
  if kind ~= "knob" then
    -- compact switch / chooser: name on top, value box below
    hover = inrect(M.x, M.y, x, y, cw, ch) and (not State.active or State.active.id == id)
    if hover and M.lpress and not State.active then State.active = { id = id, acc = 0 } end
    local on = State.active and State.active.id == id
    if on and kind == "enum" and not map_mode and not mod_mode and not mapped_total and M.lb and M.dy ~= 0 then
      -- drag up/down steps through the choices
      State.active.acc = State.active.acc - M.dy
      local stepv = 1 / (prm.steps - 1)
      while abs(State.active.acc) >= px(10) do
        local dir = State.active.acc > 0 and 1 or -1
        State.active.acc = State.active.acc - dir * px(10)
        v = clamp(v + dir * stepv, 0, 1)
        if route or control then
          State.active.changed = set_mapped_value(v) or State.active.changed
        else
          State.Ghost.touch(tr, d)
          r.TrackFX_SetParamNormalized(tr, d.addr, prm.p, v)
          State.active.changed = true
        end
      end
    end
    if on and M.lrel then
      if State.active.changed then
        if mapping then save_rack_state(tr, R, st) end
        r.Undo_OnStateChangeEx2(0, "Adjust " .. prm.name, 2, -1)
      elseif hover then
        if map_mode or mod_mode then
          clicked = true
        elseif kind == "toggle" and not mapped_total then
          if route or control then
            if set_mapped_value(v >= 0.5 and 0 or 1) then save_rack_state(tr, R, st) end
          else
            State.Ghost.touch(tr, d)
            r.TrackFX_SetParamNormalized(tr, d.addr, prm.p, v >= 0.5 and 0 or 1)
          end
          r.Undo_OnStateChangeEx2(0, "Toggle " .. prm.name, 2, -1)
          v = 1 - v
        elseif not mapped_total then
          State.menu_req = { kind = "enum", d = d, prm = prm, at = { x = x + floor(px(12) / 2), y = y + px(15), w = cw - px(12), h = px(17) } }
        end
      end
    end
    text(prm.name, x + px(2), y + px(1), cw - px(4), px(13), dim and C.faint or ((hover or on) and C.text or C.dim), 5, 2)
    local bw, bh = cw - px(12), px(17)
    local bx, by = x + floor((cw - bw) / 2), y + px(15)
    if kind == "toggle" then
      local lit = v >= 0.5
      rrect(bx, by, bw, bh, px(2), dim and C.button or
        (lit and C.on or ((hover or on) and C.button_hover or C.button)))
      text(fmt(), bx + px(2), by, bw - px(4), bh,
        dim and C.faint or (lit and C.on_text or C.text), 5, 2)
    else
      rrect(bx, by, bw, bh, px(2), dim and C.button or
        (((hover or on) and not dim) and mix(C.field, C.text, 0.1) or C.field))
      text(fmt(), bx + px(3), by, bw - px(13), bh, dim and C.field_faint or C.field_text, 5, 2)
      col(dim and C.faint or C.field_text)
      local tx, ty = bx + bw - px(8), by + floor(bh / 2) - px(1)
      gfx.triangle(tx, ty, tx + px(5), ty, tx + floor(px(5) / 2), ty + px(3))
    end
  else
    -- Keep the destination fixed if a project switch reuses this FX GUID in
    -- the visible cache while a MIDI value is still being restored.
    local target = { project = Menu.Midi.project, addr = d.addr,
      guid = d.guid, kind = "fx", typ = d.typ }
    local automated = Op.automated(tr, d.guid, prm.p)
    if automated then
      State.Ghost.discard_value(tr, target, prm.p)
      KnobSync.discard(tr, target, prm.p)
    end
    if route or control then
      State.Ghost.discard_value(tr, target, prm.p)
      KnobSync.discard(tr, target, prm.p)
      if mapped_total and Drag.focus and Drag.focus.id == id then Drag.focus = nil end
    end
    local pending = not automated and not route and not control
      and KnobSync.value(tr, target, prm.p)
    local formatted_at = function(new_value)
      if d.fxdr_gain then
        local _, mn, mx = r.TrackFX_GetParamEx(tr, d.addr, prm.p)
        local t_ = gain_text(mn + new_value * (mx - mn))
        if t_ then return t_ end
      end
      local _, sv = r.TrackFX_FormatParamValueNormalized(tr, d.addr, prm.p, new_value, "")
      return DeviceAPI.format_value(tr, d, prm, new_value, sv)
    end
    local setter = function(new_value, commit, modulation)
      if new_value then new_value = DeviceAPI.snap_beat(tr, d, prm, new_value) end
      if route or control then
        if new_value ~= nil then return set_mapped_value(new_value) end
        if commit then
          if mapped_modify or route and not mapped_total then
            if route then Route.save(tr, route) end
            if mapping then save_rack_state(tr, R, st) end
            r.Undo_OnStateChangeEx2(0, "Modify mapping: " .. prm.name, -1, -1)
          end
        end
        return mapped_modify
      end
      local preparing
      if new_value then
        if not r.ValidatePtr2(target.project, tr, "MediaTrack*") then return false end
        if r.TrackFX_GetFXGUID(tr, target.addr) ~= target.guid then
          local addr = State.Ghost.find_fx(tr, target.guid)
          if not addr then return false end
          target.addr = addr
        end
        local dragging = State.active and State.active.id == id
        if dragging and not modulation and State.active.undo_base == nil
          and r.APIExists("Undo_GetCurEntry") then
          State.active.undo_base = r.Undo_GetCurEntry(target.project)
        end
        if modulation and not dragging then
          State.Ghost.discard_value(tr, target, prm.p)
          KnobSync.discard(tr, target, prm.p)
          preparing = State.Ghost.touch(tr, target)
        end
        -- (modulated by REAPER itself -- its LFO, audio signal or a link: the knob is its
        -- baseline; the parameter's own value is what the modulation makes of it as it plays)
        local mod_base = not modulation and Mod.modulated(tr, target.addr, prm.p)
        if mod_base then
          r.TrackFX_SetNamedConfigParm(tr, target.addr, "param." .. prm.p .. ".mod.baseline", string.format("%.6f", new_value))
          Mod.native_cache[tostring(tr) .. ":" .. target.addr .. ":" .. prm.p] = nil
        elseif not r.TrackFX_SetParamNormalized(tr, target.addr, prm.p, new_value) then return false end
        if not modulation and not automated then
          KnobSync.claim(tr, target, prm.p, new_value, id, dragging)
        end
        if preparing and not modulation and not automated then
          State.Ghost.queue_value(preparing, prm.p, new_value)
        end
      end
      if commit then
        local native_undo = false
        if cfg.yabridge_fix and State.active and State.active.id == id and (State.active.changed or State.active.edit_on_click) then
          local final = State.active.v
          local ghost = State.Ghost.touch(tr, target)
          if not modulation then
            r.TrackFX_SetParamNormalized(tr, target.addr, prm.p, final)
            if not automated then KnobSync.claim(tr, target, prm.p, final, id, false) end
            if not automated then State.Ghost.queue_value(ghost, prm.p, final) end
            -- With an editor open, REAPER records the actual plug-in change
            -- when the plug-in accepts it. A snapshot here can still contain
            -- the old value while a bridged plug-in is catching up.
            native_undo = ghost ~= nil or r.TrackFX_GetFloatingWindow(tr, target.addr) ~= nil
          end
        end
        if modulation then KnobSync.finish(tr, target, prm.p) end
        if not native_undo then
          r.Undo_OnStateChangeEx2(0, "Adjust " .. prm.name, 2, -1)
        end
      end
      -- Editors can acknowledge a value before their audio processor is ready.
      if modulation and preparing then
        return min(preparing.born + 5, (preparing.ready_at or r.time_precise()) + 0.75)
      end
    end
    hover, clicked, _, badge_hover = knob_cell(tr, id, x, y, prm.name, pending or v,
      pending and function() return formatted_at(pending) end or fmt, dim, setter,
      not map_mode and not mod_mode and not mapped_total, nil,
      -- reset: as a turn of the knob to the default (Op.reset_param on its own was undone by the value KnobSync
      -- still held from the last drag, and never reached a bridged plug-in's editor)
      not route and not control and function()
        local defaults = Op.param_defaults(tr, d)
        local default = defaults and defaults[prm.p + 1]
        if not default then return end
        State.Ghost.discard_value(tr, target, prm.p)
        KnobSync.discard(tr, target, prm.p)
        setter(default)
        local g = State.Ghost.touch(tr, target)
        if g then State.Ghost.queue_value(g, prm.p, default) end
        r.Undo_OnStateChangeEx2(0, "Reset " .. prm.name, 2, -1)
      end or nil,
      nil, formatted_at,
      Op.param_neutral(tr, d, prm.p, prm.name), live)
  end
  if hover then
    State.status = mod_mode and ("Click to map " .. (cache[tostring(Mod.armed.tr) .. Mod.armed.guid] and cache[tostring(Mod.armed.tr) .. Mod.armed.guid].name or "device")
      .. " to " .. prm.name) or mapped_total and
      (prm.name .. ": controlled in Total mode")
      or mapped_modify and (prm.name .. ": drag to move its macro base; blue dot adjusts range")
      or (prm.name .. ":  " .. fmt() .. "   (click value again: enter; double-click knob: default)")
  end
  if badge_hover and not M.lpress then State.status = "Drag the blue MIDI handle vertically to adjust its range; right-click for mapping settings" end

  if mod_mode and clicked then
    local source_guid, source_mode = Mod.armed.guid, Mod.armed.mode or "modify"
    queue("Map device modulation", function()
      if not Mod.map(tr, source_guid, d.guid, prm.p, 0, 1, nil, source_mode) then
        Op.stop("Could not map this parameter. Keep the source and target on the same track.")
      end
    end)
    Mod.armed = nil
  end

  -- macro mapping
  if map_mode and clicked and not mod_mode then
    local k = st.map_sel
    if not k then
      State.status = "Select a macro first, then click parameters to map them"
    elseif mapping and mapping.k == k then
      Op.unmap_macro(tr, R, st, mapping)
    else
      local rg = R.guid
      queue("Map to macro", function()
        if Op.map(tr, rg, k, d.guid, prm.p, 0, 1, true, "total") then
          st.maps[#st.maps + 1] = { k = k, guid = d.guid, p = prm.p, min = 0, max = 1 }
          save_rack_state(tr, R, st)
        end
      end)
    end
  end
  if map_mode then
    rframe(x + 1, y + 1, cw - 2, ch - 2, px(3), mapping and C.map or C.dim)
  end
  Drag.map_draw(tr, d, prm.p, info, id, x, y, cw, kind, inp, v, hover or hover_cell)
  -- automated: a red dot
  if Op.automated(tr, d.guid, prm.p) then
    Op.auto_dot(x + px(6), y + px(7))
    if hover then State.status = State.status .. "   - automated" end
  end
end

-- A control in a device's own view (the sampler's knobs and fields, the compressor's, the reverb's) as
-- something to map to, as the knobs of the plain view are: while a device is armed ("Map ... to a
-- parameter": Envelope MIDI, an LFO, ...) or the rack's Map mode is on, a click on it maps it instead of
-- turning it. map_mode says which ("mod" / "macro", with the rack and its state), before the control is
-- drawn (it must not start a drag then); map_target frames the control and acts on the click.
function Drag.map_mode(tr, d)
  if Mod.armed and Mod.armed.tr == tr and Mod.armed.guid ~= d.guid then return "mod" end
  local R = Drag.rack_at and Drag.rack_at[d.guid]
  local st = R and rack_state(tr, R)
  if st and st.map_mode then return "macro", R, st end
end
-- (for a control that is not a knob cell: pressed and let go on it)
function Drag.map_click(id, hover)
  if hover and M.lpress and not State.active then State.active = { id = id } end
  return hover and M.lrel and State.active ~= nil and State.active.id == id
end
function Drag.map_target(tr, d, p, name, x, y, w, h, hover, clicked, mode, R, st)
  if not mode then return end
  local mapping = mode == "macro" and st.lookup[d.guid .. ":" .. p] or nil
  rframe(x + 1, y + 1, w - 2, h - 2, px(3), mapping and C.map or C.dim)
  if mode == "mod" then
    local source = cache[tostring(Mod.armed.tr) .. Mod.armed.guid]
    if hover then State.status = "Click to map " .. (source and source.name or "device") .. " to " .. name end
    if clicked then
      local source_guid, source_mode = Mod.armed.guid, Mod.armed.mode or "modify"
      queue("Map device modulation", function()
        if not Mod.map(tr, source_guid, d.guid, p, 0, 1, nil, source_mode) then
          Op.stop("Could not map this parameter. Keep the source and target on the same track.")
        end
      end)
      Mod.armed = nil
    end
    return
  end
  local k = st.map_sel
  if hover then
    State.status = not k and "Select a macro first, then click parameters to map them"
      or (mapping and mapping.k == k) and ("Click to unmap " .. name) or ("Click to map " .. name .. " to the macro")
  end
  if not clicked or not k then return end
  if mapping and mapping.k == k then
    Op.unmap_macro(tr, R, st, mapping)
  else
    local rg = R.guid
    queue("Map to macro", function()
      if Op.map(tr, rg, k, d.guid, p, 0, 1, true, "total") then
        st.maps[#st.maps + 1] = { k = k, guid = d.guid, p = p, min = 0, max = 1 }
        save_rack_state(tr, R, st)
      end
    end)
  end
end

local function sc_knob(tr, d, sc, p, label, fmt, x, y)
  local v = r.TrackFX_GetParamNormalized(tr, sc.addr, p)
  local setter = function(new_value, commit)
    if new_value then r.TrackFX_SetParamNormalized(tr, sc.addr, p, new_value) end
    if commit then r.Undo_OnStateChangeEx2(0, "Sidechain " .. label, 2, -1) end
  end
  local hover = knob_cell(tr, "sck" .. d.guid .. p, x, y, label, v, function()
    return fmt(r.TrackFX_GetParam(tr, sc.addr, p))
  end, not sc.enabled, setter, true, nil, function() Op.reset_param(tr, sc, p, "sidechain " .. label) end)
  if hover then State.status = "Sidechain " .. label .. ": " .. fmt(r.TrackFX_GetParam(tr, sc.addr, p)) end
end

State.draw_sc_panel = function(tr, d, x, y, w, h)
  rect(x + w - 1, y + px(6), 1, h - px(12), C.border)
  local sc = d.sc
  local on = sc and sc.enabled
  local sc_channel = sc and SC.channel(tr, sc)
  local ri, src
  if sc_channel then ri, src = SC.receive(tr, sc_channel) end
  local bx, bw, bh = x + px(6), px(110), px(18)
  local yy = y + px(5)

  if button("scon" .. d.guid, bx, yy, px(66), bh, "Sidechain", on, false) then
    if not src then
      State.menu_req = { kind = "scsrc", d = d }
    else
      local g = d.guid
      queue(on and "Disable sidechain" or "Enable sidechain", function() Op.sc_enable(tr, g, not on) end)
    end
  end
  if inrect(M.x, M.y, bx, yy, px(66), bh) then State.status = "External sidechain on/off" end
  local listen = sc and r.TrackFX_GetParam(tr, sc.addr, SCP.LISTEN) >= 0.5
  if button("scl" .. d.guid, bx + px(70), yy, px(40), bh, "Listen", listen, not sc, C.solo) then
    r.TrackFX_SetParam(tr, sc.addr, SCP.LISTEN, listen and 0 or 1)
    r.Undo_OnStateChangeEx2(0, "Sidechain listen", 2, -1)
  end
  if inrect(M.x, M.y, bx + px(70), yy, px(40), bh) then State.status = "Listen: hear the sidechain signal instead of the output" end
  yy = yy + bh + px(4)

  text("Audio From", bx, yy, bw, px(13), C.dim, 4, 2)
  yy = yy + px(13)
  if Drag.dropdown("scs" .. d.guid, bx, yy, bw, bh, src and SC.track_name(src) or "No input") then
    State.menu_req = { kind = "scsrc", d = d, at = { x = bx, y = yy, w = bw, h = bh } }
  end
  yy = yy + bh + px(3)
  local mode = ri and floor(r.GetTrackSendInfo_Value(tr, -1, ri, "I_SENDMODE")) or 0
  local tap = ({ [0] = "Post Mixer", [1] = "Pre FX", [2] = "Post FX", [3] = "Post FX" })[mode] or "Post Mixer"
  if Drag.dropdown("sct" .. d.guid, bx, yy, bw, bh, tap, not ri) then State.menu_req = { kind = "sctap", d = d, ri = ri, at = { x = bx, y = yy, w = bw, h = bh } } end
  if inrect(M.x, M.y, bx, yy, bw, bh) then State.status = "Where the source track's signal is taken from" end
  yy = yy + bh + px(4)

  local eq = sc and r.TrackFX_GetParam(tr, sc.addr, SCP.EQ) >= 0.5
  if button("sce" .. d.guid, bx, yy, px(30), bh, "EQ", eq, not sc) then
    r.TrackFX_SetParam(tr, sc.addr, SCP.EQ, eq and 0 or 1)
    r.Undo_OnStateChangeEx2(0, "Sidechain EQ", 2, -1)
  end
  local ty = sc and floor(r.TrackFX_GetParam(tr, sc.addr, SCP.TYPE) + 0.5) or 4
  if Drag.dropdown("scty" .. d.guid, bx + px(34), yy, bw - px(34), bh, SC_TYPES[ty + 1] or "?", not (sc and eq)) then
    State.menu_req = { kind = "sctype", d = d, at = { x = bx + px(34), y = yy, w = bw - px(34), h = bh } }
  end

  if not sc then return end
  local knobs = {
    { SCP.GAIN, "Gain", function(v) return v <= -35.95 and "-inf dB" or string.format("%.1f dB", v) end },
    { SCP.MIX, "Mix", function(v) return string.format("%d %%", floor(v + 0.5)) end },
  }
  if eq then
    knobs[#knobs + 1] = { SCP.FREQ, "Freq", function(v)
      local f = 20 * 1000 ^ v
      return f >= 1000 and string.format("%.2f kHz", f / 1000) or string.format("%d Hz", floor(f + 0.5))
    end }
    knobs[#knobs + 1] = { SCP.Q, "Q", function(v) return string.format("%.2f", 0.1 * 180 ^ v) end }
    if ty <= 2 then
      knobs[#knobs + 1] = { SCP.EQGAIN, "EQ Gain", function(v) return string.format("%.1f dB", v) end }
    end
  end
  local kx, ky = x + px(122), y + D.pad
  local rows = max(1, d.rows)
  for i, k in ipairs(knobs) do
    local ci, rr = floor((i - 1) / rows), (i - 1) % rows
    sc_knob(tr, d, sc, k[1], k[2], k[3], kx + ci * D.cellw, ky + rr * D.cellh)
  end
end

local function db_of(a) return a > 0 and 20 * math.log(a, 10) or -150 end

-- stereo output meter (FXDR Gain publishes peaks through gmem)
local function draw_meter(tr, d, x, y, w, h)
  local slot = floor(r.TrackFX_GetParam(tr, d.addr, 3) + 0.5)
  d.mt = Drag.meter_read(d.mt, slot, 20, r.time_precise())
  local top, bot = y + px(8), y + h - px(8)
  local function Y(db) return bot - (clamp(db, -60, 6) + 60) / 66 * (bot - top) end
  local bw = px(6)
  for ch = 1, 2 do
    local bx = x + px(6) + (ch - 1) * (bw + px(3))
    rect(bx, top, bw, bot - top, C.field)
    local lv = d.mt[ch]
    if lv > -60 then
      local yy = Y(lv)
      rect(bx, yy, bw, bot - yy, lv > 0 and C.offline or C.meter)
    end
    local hy = Y(d.mt[ch + 2])
    if d.mt[ch + 2] > -60 then rect(bx, hy, bw, max(1, px(1)), C.text) end
  end
  -- 0 dB tick
  rect(x + px(4), Y(0), bw * 2 + px(7), 1, C.dim)
  if inrect(M.x, M.y, x, y, w, h) then
    State.status = string.format("Output peak  L %.1f dB   R %.1f dB", max(-99, d.mt[3]), max(-99, d.mt[4]))
  end
end

local function num_of(tr, d, p)
  local _, s = r.TrackFX_GetFormattedParamValue(tr, d.addr, p, "")
  if s:lower():find("inf") then return s:find("-", 1, true) and -150 or 1e9 end
  return tonumber(s:match("%-?%d+%.?%d*") or "")
end

-- compressor transfer curve + gain reduction meter
local function draw_comp(tr, d, x, y, w, h)
  local cp = comp_params(d)
  local th = num_of(tr, d, cp.th) or 0
  local ra = max(1, num_of(tr, d, cp.ra) or 1)
  local kn = cp.kn and max(0, num_of(tr, d, cp.kn) or 0) or 0
  local gr = gain_reduction(tr, d) or 0
  Drag.watch_gr(tr, d, gr)
  local sz = d.vis_size
  local bx, by = x + px(6), y + floor((h - sz) / 2)
  rrect(bx, by, sz, sz, px(2), C.field)
  local function P(db) return (clamp(db, -60, 0) + 60) / 60 * sz end
  -- grid
  for g = -48, -12, 12 do
    rect(bx + P(g), by, 1, sz, C.device, 0.6)
    rect(bx, by + sz - P(g), sz, 1, C.device, 0.6)
  end
  -- curve
  local function curve(i)
    local output
    if kn > 0 and 2 * abs(i - th) <= kn then
      output = i + (1 / ra - 1) * (i - th + kn / 2) ^ 2 / (2 * kn)
    elseif i > th then
      output = th + (i - th) / ra
    else
      output = i
    end
    return output
  end
  col(C.accent)
  local lx, ly
  for k = 0, 40 do
    local i = -60 + 60 * k / 40
    local px_, py_ = bx + P(i), by + sz - P(curve(i))
    if lx then
      gfx.line(lx, ly, px_, py_, 1)
      gfx.line(lx, ly + 1, px_, py_ + 1, 1)
    end
    lx, ly = px_, py_
  end
  -- threshold marker
  if th > -60 and th < 0 then rect(bx + P(th), by + sz - px(4), 1, px(4), C.text) end
  -- gain reduction meter
  local gx, gw = bx + sz + px(8), px(8)
  rect(gx, by, gw, sz, C.field)
  local gh = clamp(gr / 24, 0, 1) * sz
  if gh > 0 then rect(gx, by, gw, gh, C.on) end
  text(string.format("%.1f", -gr), gx - px(14), by + sz + px(1), gw + px(28), px(13), C.dim, 1, 2)
  if inrect(M.x, M.y, x, y, w, h) then
    State.status = string.format("Threshold %.1f dB   Ratio %.1f:1   Gain reduction %.1f dB", th, ra, gr)
  end
end

-- a gain reduction meter on its own
function Drag.gr_draw(tr, d, x, y, w, h)
  local gr = gain_reduction(tr, d) or 0
  Drag.watch_gr(tr, d, gr)
  local top, bot = y + px(10), y + h - px(22)
  local gx, gw = x + px(8), px(10)
  rect(gx, top, gw, bot - top, C.field)
  local function Y(db) return top + clamp(db / 24, 0, 1) * (bot - top) end
  -- peak hold for a moment (fast compressors flicker otherwise)
  local now = Drag.now or r.time_precise()
  if gr >= (d.gr_hold or 0) or now - (d.gr_ht or 0) > 1 then d.gr_hold, d.gr_ht = gr, now end
  if gr > 0.05 then rect(gx, top, gw, Y(gr) - top, C.on) end
  if (d.gr_hold or 0) > 0.05 then
    rect(gx, Y(d.gr_hold), gw, 1, C.text)
    Drag.live = true
  end
  for _, t in ipairs({ 0, 6, 12, 24 }) do
    rect(gx + gw, Y(t), px(3), 1, C.dim)
    text(tostring(t == 0 and 0 or -t), gx + gw + px(6), Y(t) - px(6), px(22), px(12), C.dim, 4, 2)
  end
  text(string.format("%.1f", -gr), x, bot + px(4), w, px(13), C.dim, 1, 2)
  if inrect(M.x, M.y, x, y, w, h) then State.status = string.format("Gain reduction %.1f dB", gr) end
end

-- Simpler-style sample display for RS5k: waveform, start/end markers (drag),
-- sample name, previous / next / browse, and drag & drop of audio files
function Sampler.draw(tr, d, x, y, w, h)
  local path = Sampler.file(tr, d.addr) or ""
  local sampler_params = Sampler.params(d)
  local bx, by, bw = x + px(6), y + px(6), w - px(12)
  local bh = h - px(12) - px(22)
  rrect(bx, by, bw, bh, px(2), C.field)
  local pk = path ~= "" and Wave.peaks(path, Wave.cols(bw - px(2), 1)) or nil
  local s0 = sampler_params.st and r.TrackFX_GetParamNormalized(tr, d.addr, sampler_params.st) or 0
  local s1 = sampler_params.en and r.TrackFX_GetParamNormalized(tr, d.addr, sampler_params.en) or 1
  if pk then
    Wave.draw(pk, bx + px(1), by + px(3), bw - px(2), bh - px(6), d.enabled and C.accent or C.faint, 0.95)
    -- dim what is outside start..end
    rect(bx, by, bw * s0, bh, C.field, 0.65)
    rect(bx + bw * s1, by, bw * (1 - s1), bh, C.field, 0.65)
    if sampler_params.lp then
      local lv = r.TrackFX_GetParamNormalized(tr, d.addr, sampler_params.lp)
      local lx = bx + bw * (s0 + (s1 - s0) * lv)
      rect(lx, by, 1, bh, C.text, 0.35)
    end
    -- the playhead while it sounds (a drum rack pad, or any RS5k; Drum comes later in the file)
    local Dr = Sampler.drum
    if Dr and Dr.level(tr) > 0.003 then
      local ph_ = Dr.playhead(tr, d.addr, path)
      if ph_ then
        rect(bx + floor(bw * ph_), by, max(1, px(1)), bh, C.text)
        Drag.live = true
      end
    end
  else
    text(path == "" and "Drop a sample here" or "Can't read the sample", bx, by, bw, bh, C.field_faint, 5, 2)
  end
  -- start / end markers
  for k, p in ipairs({ sampler_params.st, sampler_params.en }) do
    if p then
      local v = r.TrackFX_GetParamNormalized(tr, d.addr, p)
      local mx_ = bx + bw * v
      local id = "smk" .. d.guid .. k
      local hover = inrect(M.x, M.y, mx_ - px(4), by, px(8), bh) and (not State.active or State.active.id == id)
      if hover and M.lpress and not State.active then State.active = { id = id } end
      if State.active and State.active.id == id then
        if M.lb then
          local new_value = clamp((M.x - bx) / bw, 0, 1)
          if k == 1 then new_value = min(new_value, s1) else new_value = max(new_value, s0) end
          r.TrackFX_SetParamNormalized(tr, d.addr, p, new_value)
          State.active.changed = true
        end
        if M.lrel and State.active.changed then r.Undo_OnStateChangeEx2(0, k == 1 and "Sample start" or "Sample end", 2, -1) end
      end
      local c = (hover or (State.active and State.active.id == id)) and C.text or C.on
      rect(mx_, by, max(1, px(1)), bh, c)
      if k == 1 then
        gfx.triangle(mx_, by, mx_ + px(6), by, mx_, by + px(6))
      else gfx.triangle(mx_, by, mx_ - px(6), by, mx_, by + px(6)) end
      if hover then State.status = (k == 1 and "Sample start " or "Sample end ") .. string.format("%.1f %%", v * 100) end
    end
  end
  -- name + previous / next / browse
  local ry = by + bh + px(4)
  local bs = px(18)
  if button("sprev" .. d.guid, bx, ry, bs, bs, "<", false, path == "") then Sampler.step(tr, d.addr, -1) end
  if button("snext" .. d.guid, bx + bs + px(2), ry, bs, bs, ">", false, path == "") then Sampler.step(tr, d.addr, 1) end
  if button("sbrw" .. d.guid, bx + bw - bs, ry, bs, bs, "…", false) then Sampler.browse(tr, d.addr) end
  local nx = bx + 2 * (bs + px(2)) + px(2)
  text(path ~= "" and Sampler.base(path) or "(no sample)", nx, ry, bx + bw - bs - px(4) - nx, bs, C.text, 4, 2)
  if inrect(M.x, M.y, bx, ry, bw, bs) then
    State.status = path ~= "" and path or "Drop an audio file on the device, or use … to browse"
  end
end

---------------------------------------------------------------------------
-- Sampler-style RS5k device
--
--   Classic : pitched by the played note, respects note-offs (RS5k MODE 2)
--   1-Shot  : plays the whole sample at its own pitch (RS5k MODE 1, no note-offs)
--   Slice   : marks slices by Transient / Beat / Region / Manual; "Slice to Rack"
--             builds a rack with one RS5k per slice, mapped from C1 upwards
--
---------------------------------------------------------------------------

local Simpler = { st = {}, slcache = {}, tcache = {}, zcache = {}, zones = {}, BY = { "Transient", "Beat", "Region", "Manual" },
  DIVS = { { "1/32", 1 / 32 }, { "1/16", 1 / 16 }, { "1/8", 1 / 8 }, { "1/4", 1 / 4 }, { "1/2", 1 / 2 },
           { "1 Bar", 1 }, { "2 Bars", 2 } } }
function Drag.dim_disabled_device(d, x, y, w, h)
  if Drag.paint_value("pw" .. d.guid, d.enabled) == false then
    -- The header already dims its own label and icons. Wash only the body;
    -- covering part of the header clipped at the fold triangle.
    if h > D.head then rect(x, y + D.head, w, h - D.head, C.device, 0.62) end
  end
end
local function draw_device(tr, d, x, y, h, ctx)
  local w = d.w
  if State.keep_right and State.keep_right.guid == d.guid then
    -- the sidechain panel grows the device to the left: scroll so the SC button stays put
    local nx = max(0, State.scroll_x + (x + w) - State.keep_right.right)
    if nx ~= State.scroll_x then
      State.scroll_x = nx
      Drag.redraw = true
    end
    State.keep_right = nil
  end
  local selected = State.sel[d.guid]
  local hb = selected and mix(C.header, C.accent, 0.3) or C.header
  local name_col = d.offline and C.offline or (d.enabled and C.text or C.faint)

  if d.collapsed then
    draw_collapsed(tr, d, x, y, w, h, hb, name_col, selected)
    return
  end

  rrect(x, y, w, h, D.round, C.device)
  draw_titlebar(tr, d, x, y, w, hb, name_col)
  rect(x, y + D.head, w, 1, C.border)

  local by, bht = y + D.head + 1, h - D.head - 1
  -- a view of its own: the reverb, the compressor (its sidechain panel at the left), the EQ, the sampler
  if d.averb_view or d.acomp_view or d.eq8 or d.simpler then
    if d.averb_view then
      Sampler.Verb.draw(tr, d, x, by, w, bht)
    elseif d.acomp_view then
      local scw = d.scw or 0
      if scw > 0 then State.draw_sc_panel(tr, d, x, by, scw, bht) end
      Sampler.Comp.draw(tr, d, x + scw, by, w - scw, bht)
    elseif d.eq8 then
      Sampler.EQ.draw(tr, d, x, by, w, bht)
    else Simpler.draw(tr, d, x, by, w, bht) end
    if inrect(M.x, M.y, x, by, w, bht) and M.lpress and not State.active then
      State.active = { id = "body" }   -- (the body doesn't select the device: its title bar does)
    end
    if inrect(M.x, M.y, x, by, w, bht) and M.rpress and not State.active and not State.menu_req then
      State.menu_req = { kind = "device", d = d }
    end
    Drag.dim_disabled_device(d, x, y, w, h)
    SK.outline(C, x, y, w, h, selected, C.border)
    return
  end
  local scw = d.scw or 0
  if scw > 0 and not d.offline then State.draw_sc_panel(tr, d, x, by, scw, bht) end
  if d.vis_kind == "comp" and not d.offline then draw_comp(tr, d, x + scw, by, d.visw, bht) end
  if d.vis_kind == "extension" and not d.offline then
    draw_extension_panel(tr, d, x + scw, by, d.visw, bht)
  end
  if d.vis_kind == "sampler" and not d.offline then Sampler.draw(tr, d, x + scw, by, d.visw, bht) end
  if d.vis_kind == "gr" and not d.offline then Drag.gr_draw(tr, d, x + scw, by, d.visw, bht) end
  if M.drop and d.rs5k and inrect(M.drop.x, M.drop.y, x, y, w, h) then
    Sampler.set(tr, d.addr, M.drop.file)
    M.drop = nil
  end
  if (d.meterw or 0) > 0 and not d.offline then draw_meter(tr, d, x + w - d.meterw, by, d.meterw, bht) end
  scw = scw + (d.visw or 0)
  local mw = d.meterw or 0
  if d.offline then
    text("Offline", x, by, w, bht, C.offline, 5, 1)
  elseif #d.display_params == 0 then
    text("No parameters", x + scw, by, w - scw, bht, C.dim, 5, 2)
  else
    local extra = d.max_scroll > 0 and px(8) or 0
    local gx = x + scw + floor((w - scw - mw - d.cols * D.cellw - extra) / 2)
    local gy = by + D.pad
    if d.flow then
      for i, param in ipairs(d.display_params) do
        local f = d.flow[i]
        draw_param(tr, d, param, gx + f.col * D.cellw, gy + f.y, ctx, f.h)
      end
    else
      for ri = 0, d.rows - 1 do
        for ci = 0, d.cols - 1 do
          local param = d.display_params[(ri + d.scroll) * d.cols + ci + 1]
          if param then draw_param(tr, d, param, gx + ci * D.cellw, gy + ri * D.cellh, ctx, cell_h(param)) end
        end
      end
    end
    -- parameter row scrollbar (draggable)
    if d.max_scroll > 0 then
      local sx, sh = x + w - px(8), bht - 2 * D.pad
      local th = max(px(14), sh * d.rows / d.total_rows)
      local ty = gy + (sh - th) * d.scroll / d.max_scroll
      local sid = "ps" .. d.guid
      local hover = inrect(M.x, M.y, sx - px(2), gy, px(9), sh) and (not State.active or State.active.id == sid)
      if hover and M.lpress and not State.active then
        local grab = (M.y >= ty and M.y < ty + th) and (M.y - ty) or th / 2
        State.active = { id = sid, grab = grab }
      end
      local dragging = State.active and State.active.id == sid
      if dragging and M.lb then
        local f = clamp((M.y - State.active.grab - gy) / max(1, sh - th), 0, 1)
        d.scroll = floor(f * d.max_scroll + 0.5)
        ty = gy + (sh - th) * d.scroll / d.max_scroll
      end
      rrect(sx, gy, px(5), sh, px(2), C.knob_track)
      rrect(sx, ty, px(5), th, px(2), (hover or dragging) and C.text or C.dim)
      if M.wheel ~= 0 and inrect(M.x, M.y, x, by, w, bht) then
        d.scroll = clamp(d.scroll + (M.wheel > 0 and -1 or 1), 0, d.max_scroll)
        State.wheel_used = true
      end
    end
    if inrect(M.x, M.y, x, by, w, bht) and M.lpress and not State.active then
      State.active = { id = "body" }   -- (the body doesn't select the device: its title bar does)
    end
  end
  if inrect(M.x, M.y, x, by, w, bht) and M.rpress and not State.active and not State.menu_req then
    State.menu_req = { kind = "device", d = d }
  end

  Drag.dim_disabled_device(d, x, y, w, h)
  SK.outline(C, x, y, w, h, selected, C.border)
end

-- (Drag.gap_tr: the track of the gaps registered now - nil: the shown one; the drum pad's while drawing it)
local function reg_gap(owner, pos, x, y, h, depth)
  State.gaps[#State.gaps + 1] = { owner = owner, pos = pos, x = x, y = y, h = h, depth = depth, tr = Drag.gap_tr }
end

-- draw a horizontal list of devices; returns the x after the last one
local function draw_list(tr, list, owner, end_pos, x, y, h, ctx, depth)
  local in_rack = ctx and ctx.rack ~= nil
  local prev_gap = in_rack and D.rgap or D.gap
  for i, d in ipairs(list) do
    if not d.w or d.h ~= h then State.layout_node(tr, d, h) end
    reg_gap(owner, d.sc and d.sc.pos or d.pos, x - prev_gap / 2, y, h, depth)
    if x + d.w > 0 and x < gfx.w then State.draw_node(tr, d, x, y, h, ctx, depth) else d.x = x end
    if d.meter and x + d.w < gfx.w then Drag.meter_draw(tr, d, x + d.w, y, h) end
    prev_gap = gap_after(list, i, in_rack)
    x = x + d.w + prev_gap
  end
  reg_gap(owner, end_pos, x - (in_rack and D.rgap or D.gap) / 2, y, h, depth)
  return x
end

ctx.draw_param, ctx.Simpler, ctx.draw_device = draw_param, Simpler, draw_device
ctx.reg_gap, ctx.draw_list = reg_gap, draw_list
