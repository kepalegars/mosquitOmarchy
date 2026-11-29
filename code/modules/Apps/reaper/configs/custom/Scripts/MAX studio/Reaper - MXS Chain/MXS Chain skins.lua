-- @license MIT
-- MXS Chain shipment themes: Theme I and Theme II.
return function(ctx)
  local U, D, px = ctx.U, ctx.D, ctx.px
  local floor, max, min, abs, sqrt, sin, cos, atan, pi = math.floor, math.max, math.min, math.abs, math.sqrt, math.sin, math.cos, math.atan, math.pi
  local col, rect, mix = U.col, U.rect, U.mix
  local function clamp(v, a, b) return v < a and a or (v > b and b or v) end

  local Skin = { name = "browser", LIST = { { "browser", "Theme I" }, { "browser_tb", "Theme II" } } }

  -- shaded: gradients and dark outlines (else flat fills with lighter rims); round: corner radius (else 4);
  -- knob: its indicator
  local STYLE = {
    -- flat: the MXS Browser's buttons (filled with the accent when on, no outline)
    -- (plain knobs with a thin value ring, and the bare power sign for on/off)
    browser = { shaded = false, flat = true, btn = 3, knob = "plain", power = "symbol", thick = 2.4, inset = 3.4 },
  }
  STYLE.browser_tb = STYLE.browser
  local st = STYLE.browser

  -- skins whose palette comes from the REAPER theme, as the Browser's does (MXS UI.lua's U.palette)
  local DERIVED = {
    browser = function(C)
      U.palette(C)
      C.device = C.panel
      C.rack = mix(C.panel, C.bg, 0.42)
      C.button_bot, C.hl, C.rim = C.button, C.button_hover, C.border
      C.rack_edge = mix(C.border, C.text, 0.32)
      C.rack_rail = mix(C.rack, C.border, 0.45)
      C.dim = mix(C.text, C.panel, 0.2)
      -- switched on: the accent, as the Browser's selected rows and buttons
      C.on, C.on_text = C.accent, C.accent_text
      C.knob_track, C.knob_track_hot = C.field, mix(C.field, C.text, 0.12)
      C.knob_body, C.knob_edge = C.button, C.border
      C.solo, C.arm, C.map, C.offline = { 0.25, 0.55, 0.95 }, { 1.0, 0.36, 0.36 }, { 0.25, 0.75, 0.35 }, { 0.85, 0.3, 0.3 }
      C.faint = mix(C.text, C.device, 0.55)
    end,
  }
  -- the same in the theme's toolbar button when it's on (U.toolbar_on: R Live's orange, another theme's own)
  -- where the Browser skin has the accent -- switches, buttons, rings; the accent where the theme has none, or
  -- one about the panels' gray
  DERIVED.browser_tb = function(C)
    DERIVED.browser(C)
    local on, on_text = U.toolbar_on(C.device)
    if on then C.on, C.on_text, C.accent, C.accent_text = on, on_text, on, on_text end
  end

  function Skin.set(name)
    Skin.name = DERIVED[name] and name or "browser"
    st = STYLE[Skin.name]
  end
  function Skin.on() return Skin.name ~= "" end
  -- a skin whose palette comes from the REAPER theme (the Browser skins): theme settings such as the
  -- knob ring apply to it as to the theme-derived look
  function Skin.derived() return DERIVED[Skin.name] ~= nil end
  -- the slide switch (Browser skins) is wider than the round power button: a device title makes room for it
  function Skin.switch() return Skin.on() and st.power == "switch" end
  -- a skin's corner radius, by name (asked before the skin is set: the metrics come first)
  function Skin.round(name) return (STYLE[name] or {}).round or 4 end
  -- the title's text flags (centered or left; see U.text)
  function Skin.title_flags() return st.center and 5 or 4 end

  -- the selected theme's palette into C
  function Skin.palette(C)
    DERIVED[Skin.name](C)
    return true
  end

  -- a filled rounded box shaded from ct (top) to cb (bottom)
  function Skin.grad(x, y, w, h, radius, ct, cb)
    x, y, w, h = floor(x), floor(y), floor(w), floor(h)
    radius = min(radius, floor(w / 2), floor(h / 2))
    if h <= 1 or (ct[1] == cb[1] and ct[2] == cb[2] and ct[3] == cb[3]) then
      U.rrect(x, y, w, h, radius, ct)
      return
    end
    local function at(t) return mix(ct, cb, t) end
    if radius >= 1 then
      local r1 = radius - 0.5
      col(at(r1 / h))
      gfx.circle(x + r1, y + r1, r1, 1, 1)
      gfx.circle(x + w - 1 - r1, y + r1, r1, 1, 1)
      col(at((h - 1 - r1) / h))
      gfx.circle(x + r1, y + h - 1 - r1, r1, 1, 1)
      gfx.circle(x + w - 1 - r1, y + h - 1 - r1, r1, 1, 1)
    end
    local dr, dg, db = (cb[1] - ct[1]) / h, (cb[2] - ct[2]) / h, (cb[3] - ct[3]) / h
    gfx.gradrect(x + radius, y, w - 2 * radius, h, ct[1], ct[2], ct[3], 1, 0, 0, 0, 0, dr, dg, db, 0)
    if radius >= 1 and h > 2 * radius then
      local c0 = at(radius / h)
      gfx.gradrect(x, y + radius, radius, h - 2 * radius, c0[1], c0[2], c0[3], 1, 0, 0, 0, 0, dr, dg, db, 0)
      gfx.gradrect(x + w - radius, y + radius, radius, h - 2 * radius, c0[1], c0[2], c0[3], 1, 0, 0, 0, 0, dr, dg, db, 0)
    end
  end

  function Skin.button(C, x, y, w, h, label, on, disabled, on_col, hover)
    local radius = min(px(st.btn), floor(h / 2), floor(w / 2))
    if st.flat then
      local color = on_col or C.accent
      U.rrect(x, y, w, h, radius, on and color or (hover and C.button_hover or C.button))
      U.text(label, x, y, w, h, disabled and C.faint
        or (on and (U.lum(color) > 0.55 and { 0.05, 0.05, 0.05 } or { 1, 1, 1 }) or C.text), 5, 2)
    elseif st.shaded then
      if on then
        local color = on_col or C.accent
        Skin.grad(x, y, w, h, radius, U.shade(color, 0.12), U.shade(color, -0.18))
      else
        Skin.grad(x, y, w, h, radius, hover and U.shade(C.button_hover, 0.05) or C.button, hover and C.button_hover or C.button_bot)
      end
      U.rframe(x, y, w, h, radius, C.border)
      U.text(label, x, y, w, h, disabled and C.faint or (on and (on_col and U.lum(on_col) > 0.55 and C.on_text or { 1, 1, 1 }) or C.text), 5, 2)
    else
      local color = on_col or C.accent
      U.rrect(x, y, w, h, radius, on and mix(C.button, color, 0.22) or (hover and C.button_hover or C.button))
      U.rframe(x, y, w, h, radius, on and color or (hover and mix(C.rim, C.text, 0.25) or C.rim))
      U.text(label, x, y, w, h, disabled and C.faint or (on and U.shade(color, 0.25) or C.text), 5, 2)
    end
  end

  -- the power symbol: a ring open at the top and a bar through the gap, drawn per pixel (shaded skins: on a
  -- round shaded button)
  function Skin.power(C, cx, cy, radius, on, hover)
    if st.power == "switch" then
      -- a slide switch: the accent with the knob at the right when on, an empty track with it at the left
      local w, h = 2 * radius + px(5), 2 * floor(radius * 0.65 + 0.5) + 1
      local x, y = floor(cx - w / 2 + 0.5), floor(cy - h / 2 + 0.5)
      U.rrect(x, y, w, h, floor(h / 2), on and (hover and U.shade(C.accent, 0.15) or C.accent) or C.field)
      if not on then U.rframe(x, y, w, h, floor(h / 2), hover and C.text or C.rim) end
      local kr = h / 2 - max(1, px(1.5))
      local kx = on and (x + w - h / 2) or (x + h / 2)
      col(on and C.accent_text or (hover and C.text or C.dim))
      gfx.circle(kx - 0.5, y + h / 2 - 0.5, kr, 1, 1)
      return
    end
    local color = on and (hover and U.shade(C.on, 0.3) or C.on) or (hover and C.text or C.faint)
    cx, cy = floor(cx) + 0.5, floor(cy) + 0.5
    local br = radius + px(2.5)
    local thickness = max(1.15, 1.25 * px(100) / 100)
    -- the ring's radius, its gap (half the angle, from the top) and the bar's ends; "symbol" is the bare sign:
    -- a larger ring with a narrower gap, its bar from above the ring down to the center
    local rr, gap, top = radius * 0.72, pi * 0.26, -radius * 0.95
    local bot = -rr * 0.12
    if st.power == "symbol" then
      rr = radius * 0.9
      gap, top, bot = pi * 0.16, -rr * 1.35, -rr * 0.05
    end
    local x0, y0, n = floor(cx - br - 1), floor(cy - br - 1), floor(2 * br + 3)
    local bt, bb = C.button, C.button_bot or C.button
    for py = y0, y0 + n do
      for pxl = x0, x0 + n do
        local dx, dy = pxl + 0.5 - cx, py + 0.5 - cy
        local dist = sqrt(dx * dx + dy * dy)
        if st.shaded then
          local a = clamp(br + 0.5 - dist, 0, 1)
          if a > 0 then
            local e = clamp(br - 0.5 - dist, 0, 1)
            local g = clamp((dy / br + 1) / 2, 0, 1)
            gfx.set(C.border[1], C.border[2], C.border[3], a)
            gfx.rect(pxl, py, 1, 1, 1)
            gfx.set(bt[1] + (bb[1] - bt[1]) * g, bt[2] + (bb[2] - bt[2]) * g, bt[3] + (bb[3] - bt[3]) * g, e)
            gfx.rect(pxl, py, 1, 1, 1)
          end
        end
        local cov = 0
        if abs(atan(dx, -dy)) > gap then cov = clamp(thickness / 2 + 0.5 - abs(dist - rr), 0, 1) end
        local yy = clamp(dy, top, bot)
        cov = max(cov, clamp(thickness / 2 + 0.5 - sqrt(dx * dx + (dy - yy) ^ 2), 0, 1))
        if cov > 0 then
          gfx.set(color[1], color[2], color[3], cov)
          gfx.rect(pxl, py, 1, 1, 1)
        end
      end
    end
  end

  -- fold chevron (down: unfolded, right: folded)
  function Skin.chevron(cx, cy, folded, color)
    col(color)
    local arm = px(3)
    for offset = 0, 0.6, 0.6 do
      if folded then
        gfx.line(cx - arm / 2 + offset, cy - arm, cx + arm / 2 + offset, cy, 1)
        gfx.line(cx + arm / 2 + offset, cy, cx - arm / 2 + offset, cy + arm, 1)
      else
        gfx.line(cx - arm, cy - arm / 2 + offset, cx, cy + arm / 2 + offset, 1)
        gfx.line(cx, cy + arm / 2 + offset, cx + arm, cy - arm / 2 + offset, 1)
      end
    end
  end

  -- a device's title bar background (hb: the header color, already tinted when selected)
  function Skin.header(C, x, y, w, h, hb, selected)
    if st.shaded then
      local top = selected and hb or C.header
      Skin.grad(x, y, w, h, D.round, top, selected and U.shade(hb, -0.12) or C.header_bot)
      rect(x, y + h - D.round, w, D.round, selected and U.shade(hb, -0.12) or C.header_bot)
      rect(x + px(2), y + 1, w - px(4), 1, selected and U.shade(hb, 0.15) or C.hl)
    else
      U.rrect(x, y, w, h, D.round, hb)
      rect(x, y + h - D.round, w, D.round, hb)
    end
  end

  -- the outline of a device or rack (plain: the theme-derived edge color)
  function Skin.outline(C, x, y, w, h, selected, plain)
    if Skin.name == "" then
      U.rframe(x, y, w, h, D.round, selected and C.accent or plain)
    elseif not st.shaded then
      U.rframe(x, y, w, h, D.round, selected and C.accent or C.rim)
    else
      U.rframe(x, y, w, h, D.round, selected and C.accent or C.border)
      if selected then U.rframe(x + 1, y + 1, w - 2, h - 2, max(1, D.round - 1), mix(C.accent, C.device, 0.4)) end
    end
  end

  -- a rack's end: a closing bracket
  function Skin.rack_end(C, ex, y, w, h)
    if st.shaded then
      Skin.grad(ex, y, w, h, 0, C.header, C.header_bot)
      rect(ex, y, 1, h, C.border)
      rect(ex + 1, y + 1, 1, h - 2, C.hl)
    else
      rect(ex, y, w, h, C.rack)
      local bw = max(2, px(3))
      U.rrect(ex + floor((w - bw) / 2), y + px(6), bw, h - px(12), max(1, px(1)), C.rim)
    end
  end

  -- the rack's view switches (macros, chain list, zones), joined top to bottom, an icon each
  function Skin.view_button(C, key, x, y, w, h, on, hover, first, last)
    local radius = px(3)
    local base = on and mix(C.button, C.accent, st.flat and 1 or (st.shaded and 0.75 or 0.25)) or (hover and C.button_hover or C.button)
    U.seg_fill(x, y, w, h, radius, first, last, base, true)
    if not last then rect(x, y + h - 1, w, 1, st.shaded and C.border or C.rim) end
    local color = on and (st.shaded and { 1, 1, 1 } or (st.flat and C.accent_text or C.accent)) or (hover and C.text or C.dim)
    col(color)
    local cx, cy = x + w / 2, y + h / 2
    if key == "macros" then
      gfx.circle(cx, cy, px(4), 0, 1)
      gfx.line(cx, cy, cx + px(2.5), cy - px(2.5), 1)
    elseif key == "chains" then
      for i = -1, 1 do
        local yy = floor(cy + i * px(3.5))
        gfx.rect(floor(cx - px(5)), yy, max(1, px(2)), max(1, px(1.5)), 1)
        gfx.rect(floor(cx - px(2)), yy, px(7), max(1, px(1.5)), 1)
      end
    else
      gfx.rect(floor(cx - px(5)), floor(cy - px(3)), px(7), max(1, px(2)), 1)
      gfx.rect(floor(cx - px(2)), floor(cy + px(1)), px(7), max(1, px(2)), 1)
    end
  end

  -- a plain knob (browser): a flat disc with a one-pixel edge and a line from near the center to the edge,
  -- inside a thin ring that shows how far it is turned (from the start, or a bipolar knob's center)
  function Skin.plain_knob(C, K, atlas, frame, size, R, v, c0, S_)
    local thick = max(1.4, 1.6 * S_)
    local hw, rc = thick / 2, R - thick / 2
    local body = R - thick - 2 * S_
    local fill = atlas.state == K.HOT and C.button_hover or C.knob_body
    local ind = atlas.state == K.DIM and C.faint or C.text
    local trk = atlas.state == K.HOT and C.knob_track_hot or C.knob_track
    local value = atlas.state == K.DIM and C.faint or (atlas.acc or C.accent)
    local av = K.A0 + (K.A1 - K.A0) * v
    local an = atlas.nf and (K.A0 + (K.A1 - K.A0) * atlas.nf / K.FRAMES) or K.A0
    local va, vb = min(an, av), max(an, av)
    local has_arc = atlas.nf and frame ~= atlas.nf or (not atlas.nf and frame > 0)
    local ix, iy = sin(av), -cos(av)
    local n0, n1 = body * 0.15, body - 1.5 * S_
    local nhw = max(0.8, 0.95 * S_)
    local bg, edge = C.device, C.knob_edge
    local ox = frame * size
    gfx.dest = atlas.buf
    for py = 0, size - 1 do
      for pxl = 0, size - 1 do
        local dx, dy = pxl + 0.5 - c0, py + 0.5 - c0
        local dist = sqrt(dx * dx + dy * dy)
        local cr, cg, cb = bg[1], bg[2], bg[3]
        local function over(c, t)
          if t > 0 then cr, cg, cb = cr + (c[1] - cr) * t, cg + (c[2] - cg) * t, cb + (c[3] - cb) * t end
        end
        local ring = clamp(hw + 0.5 - abs(dist - rc), 0, 1)
        if ring > 0 then
          local ang = atan(dx, -dy)
          if ang >= K.A0 and ang <= K.A1 then over(trk, ring) end
          if has_arc and ang >= va and ang <= vb then over(value, ring) end
        end
        over(edge, clamp(body + 0.5 - dist, 0, 1))
        local inner = clamp(body - 0.5 * S_ - 0.5 - dist, 0, 1)
        over(fill, inner)
        if not atlas.no_needle then
          local u = clamp(dx * ix + dy * iy, n0, n1)
          local ex, ey = dx - ix * u, dy - iy * u
          over(ind, clamp(nhw + 0.5 - sqrt(ex * ex + ey * ey), 0, 1) * inner)
        end
        gfx.x, gfx.y = ox + pxl, py
        gfx.setpixel(cr, cg, cb)
      end
    end
    gfx.dest = -1
  end

  -- one knob frame into the atlas buffer (a: its atlas; see the Chain's knob_atlas)
  function Skin.render_knob(C, K, atlas, frame, size, R)
    local v = frame / K.FRAMES
    local c0 = size / 2
    local S_ = px(100) / 100
    if st.knob == "plain" then return Skin.plain_knob(C, K, atlas, frame, size, R, v, c0, S_) end
    local night = st.knob == "dot"
    local thick = max(st.thick * 0.8, st.thick * S_)
    local hw = thick / 2
    local rc = R - hw
    local body = R - st.inset * S_
    local trk = atlas.state == K.HOT and C.knob_track_hot or C.knob_track
    local value = atlas.state == K.DIM and C.faint or (atlas.acc or (night and C.accent or C.on))
    local ind = atlas.state == K.DIM and C.faint or (night and (atlas.acc or C.accent) or { 0.97, 0.97, 0.98 })
    local bg = C.device
    local av = K.A0 + (K.A1 - K.A0) * v
    local an = atlas.nf and (K.A0 + (K.A1 - K.A0) * atlas.nf / K.FRAMES) or K.A0
    local va, vb = min(an, av), max(an, av)
    local has_arc = atlas.nf and frame ~= atlas.nf or (not atlas.nf and frame > 0)
    local ix, iy = sin(av), -cos(av)
    local dot_r, dot_d = 1.5 * S_ + 0.3, body * 0.62
    local dx0, dy0 = ix * dot_d, iy * dot_d
    local n0, n1 = st.knob == "tick" and body * 0.5 or body * 0.2, body - 1.0 * S_
    local nhw = max(0.7, 0.8 * S_)
    local bt, bb = C.knob_body, C.knob_body_bot or C.knob_body
    local edge = C.knob_edge
    local ox = frame * size
    gfx.dest = atlas.buf
    for py = 0, size - 1 do
      local y = py + 0.5
      for pxl = 0, size - 1 do
        local x = pxl + 0.5
        local dx, dy = x - c0, y - c0
        local dist = sqrt(dx * dx + dy * dy)
        local cr, cg, cb = bg[1], bg[2], bg[3]
        local function over(c, t)
          if t > 0 then cr, cg, cb = cr + (c[1] - cr) * t, cg + (c[2] - cg) * t, cb + (c[3] - cb) * t end
        end
        if dist <= R + 1 then
          local ang = atan(dx, -dy)
          local ring = clamp(hw + 0.5 - abs(dist - rc), 0, 1)
          if ring > 0 then
            if ang >= K.A0 and ang <= K.A1 then over(trk, ring) end
            if has_arc and ang >= va and ang <= vb then over(value, ring) end
          end
          local t = clamp(body + 0.5 - dist, 0, 1)
          if t > 0 then
            local gradient = clamp((dy / body + 1) / 2, 0, 1)
            over(st.sheen and mix(edge, C.hl, clamp(-dy / body, 0, 1) * 0.9) or edge, t)
            local inner = clamp(body - 0.5 - dist, 0, 1)
            over({ bt[1] + (bb[1] - bt[1]) * gradient, bt[2] + (bb[2] - bt[2]) * gradient, bt[3] + (bb[3] - bt[3]) * gradient }, inner)
            if not atlas.no_needle then
              if night then
                local ex, ey = dx - dx0, dy - dy0
                over(ind, clamp(dot_r + 0.5 - sqrt(ex * ex + ey * ey), 0, 1) * inner)
              else
                local u = clamp(dx * ix + dy * iy, n0, n1)
                local ex, ey = dx - ix * u, dy - iy * u
                over(ind, clamp(nhw + 0.5 - sqrt(ex * ex + ey * ey), 0, 1) * inner)
              end
            end
          end
        end
        gfx.x, gfx.y = ox + pxl, py
        gfx.setpixel(cr, cg, cb)
      end
    end
    gfx.dest = -1
  end

  return Skin
end
