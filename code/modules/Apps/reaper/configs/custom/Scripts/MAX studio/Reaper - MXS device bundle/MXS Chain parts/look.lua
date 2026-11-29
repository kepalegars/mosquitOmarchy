-- @license MIT
-- The window's look and input: metrics, theme colors, knobs, the mouse, knob dragging, the docker height. Part of MXS Chain.

local ctx = ...
local r, U, TITLE, EXT, HAS_JS = ctx.r, ctx.U, ctx.TITLE, ctx.EXT, ctx.HAS_JS
local HAS_WARP, floor, ceil, max, min = ctx.HAS_WARP, ctx.floor, ctx.ceil, ctx.max, ctx.min
local abs, sin, cos, sqrt, atan, pi = ctx.abs, ctx.sin, ctx.cos, ctx.sqrt, ctx.atan, ctx.pi
local clamp, IS_MAC, FONT, State, cfg = ctx.clamp, ctx.IS_MAC, ctx.FONT, ctx.State, ctx.cfg

---------------------------------------------------------------------------
-- Metrics (HiDPI aware)
---------------------------------------------------------------------------

State.scale = 1
local D = {}
local function px(v) return floor(v * State.scale + 0.5) end
local SK = assert(loadfile(SCRIPT_DIR .. "/MXS Chain skins.lua"))()({ U = U, D = D, px = px })

local function update_metrics()
  D.top = px(20)        -- top bar
  D.head = px(22)       -- device title bar
  D.pad = px(6)
  D.gap = px(5)
  D.rgap = max(1, px(1)) -- a single seam between a rack and its devices
  D.cellw = px(64)      -- knob cell
  D.cellh = px(64)
  D.cellh_s = px(38)    -- compact cell (switches / choosers)
  D.knob = px(13)       -- knob radius
  D.collapsed = px(20)  -- collapsed device width
  D.cgap = px(2)        -- gap between two collapsed devices
  D.minw = px(120)
  D.sb = px(10)         -- scrollbar
  D.addw = px(90)
  D.round = px(SK.round(cfg.skin))   -- corner radius (the skin's)
  D.vcol = px(18)       -- rack view-selector column
  D.chainw = px(240)    -- rack chain list
  D.zonew = px(300)     -- rack zone editor
  D.rowh = px(20)       -- chain list row
  D.mtop = px(22)       -- macro panel button row
  D.ctile = px(34)      -- "add device to chain" tile
  D.mtr = px(9)         -- level meter between devices
  D.rins = max(1, px(1)) -- one-pixel rails; never inset nested device heights
  D.rend = px(14)       -- a rack's end cap: where its chain ends
  D.rhead = px(150)     -- narrowest rack head (title, macros, chain list)
  gfx.setfont(1, FONT, px(13))
  gfx.setfont(2, FONT, px(12))
  gfx.setfont(3, FONT, px(13), string.byte("b"))
end

---------------------------------------------------------------------------
-- Theme colors
---------------------------------------------------------------------------

local C = {}

-- (MXS UI.lua: themed takes a theme color only where it stands apart from ref, but not wildly)
local theme_rgb, mix, lum, shade, themed = U.theme_rgb, U.mix, U.lum, U.shade, U.themed

local function load_theme()
  SK.set(cfg.skin)
  -- text that reads poorly on what it's on (the theme's gray panels under black text, a light switched-on
  -- color): kept, brighter or inverted, as the menu's "Low-contrast text" says (U.legible)
  local function legible()
    local m, same = cfg.low_contrast, C.dim == C.text
    C.text = U.legible(C.text, { C.device, C.header, C.button or C.device }, m)
    C.dim = same and C.text or U.legible(C.dim or C.text, { C.device }, m)
    C.field_text = U.legible(C.field_text, { C.field }, m)
    C.on_text = U.legible(C.on_text, { C.on }, m)
    C.accent_text = U.legible(C.accent_text, { C.accent }, m)
  end
  -- knob ring background (the menu's "Knob ring")
  local function knob_ring()
    if cfg.knob_ring == "bright" then
      C.knob_track, C.knob_track_hot = shade(C.device, 0.3), shade(C.device, 0.42)
    elseif cfg.knob_ring == "theme" then
      C.knob_track, C.knob_track_hot = shade(C.device, -0.24), shade(C.device, -0.1)
    else
      C.knob_track, C.knob_track_hot = shade(C.device, -0.6), shade(C.device, -0.45)
    end
  end
  if SK.palette(C) then
    if SK.derived() then knob_ring() end
    legible()
    gfx.clear = -1
    return
  end
  local bg2 = theme_rgb("col_main_bg2", { 0.2, 0.2, 0.2 })
  local text = theme_rgb("col_tcp_text", nil) or theme_rgb("genlist_fg", nil) or theme_rgb("col_main_text2", { 0.85, 0.85, 0.85 })
  local dark = lum(bg2) < 0.5
  local sign = dark and 1 or -1
  -- the space around devices: the main window color, lighter than near-black bg2,
  -- so the rack sits in the same grays as the track panels.
  local bg = themed({ "col_main_bg", "col_arrangebg" }, bg2, 0.0, 0.25, bg2)
  if abs(lum(text) - lum(bg)) < 0.3 then text = dark and { 0.88, 0.88, 0.88 } or { 0.1, 0.1, 0.1 } end

  C.bg = bg
  C.text = text
  -- device panels: the theme's track panel / mixer color (a step lighter than the background)
  C.device = themed({ "col_tr2_bg", "col_mixerbg", "col_tr1_bg", "genlist_bg" }, bg, 0.02, 0.2, shade(bg, 0.06 * sign))
  -- title bars: the selected track panel color, or a touch lighter than the device
  C.header = themed({ "selcol_tr1_bg", "selcol_tr2_bg" }, C.device, 0.04, 0.15, shade(C.device, 0.09 * sign))
  -- value fields: the theme's edit-field background (recessed)
  C.field = themed({ "col_main_editbk", "col_main_bg2" }, C.device, 0.04, 0.5, shade(C.device, -0.4 * sign))
  C.rack = mix(C.device, bg, 0.42)
  C.button = shade(C.device, 0.1 * sign)
  C.button_hover = shade(C.device, 0.2 * sign)
  knob_ring()
  C.border = mix(C.device, bg2, 0.8)
  C.rack_edge = mix(C.border, text, 0.32)
  C.rack_rail = mix(C.rack, C.border, 0.45)
  -- text: solid black, white or the theme's gray (no in-between shades)
  if cfg.text_mode == "black" then
    text = { 0.02, 0.02, 0.02 }
  elseif cfg.text_mode == "white" then text = { 1, 1, 1 } end
  C.text = text
  C.dim = text
  C.faint = mix(text, C.device, 0.55)      -- disabled / bypassed only
  -- text on the dark value fields must contrast with the field itself
  C.field_text = lum(C.field) < 0.5 and { 0.95, 0.95, 0.95 } or { 0.02, 0.02, 0.02 }
  C.field_faint = mix(C.field_text, C.field, 0.5)

  local accent = themed({ "genlist_selbg", "col_cursor", "midi_editcurs" }, C.device, 0.12, 1, { 0.95, 0.6, 0.15 })
  C.accent = accent
  C.accent_text = lum(accent) > 0.55 and { 0.08, 0.08, 0.08 } or { 1, 1, 1 }
  -- device/chain activators and switched-on buttons: the theme's toolbar button when it's on, and its text
  -- on it (U.toolbar_on; the accent without). Offline / arm, solo: colors every theme has -- the meter's
  -- clip, MIDI notes (a red, a blue without)
  local on, on_text = U.toolbar_on(C.device)
  C.on = on or accent
  C.on_text = on_text or (lum(C.on) > 0.55 and { 0.08, 0.08, 0.08 } or { 1, 1, 1 })
  C.offline = theme_rgb("col_vuclip", nil) or { 0.85, 0.3, 0.3 }
  C.solo = theme_rgb("midi_notebg", nil) or { 0.25, 0.55, 0.95 }
  if abs(C.solo[3] - accent[3]) < 0.2 and abs(C.solo[1] - accent[1]) < 0.3 then
    C.solo = themed({ "col_vutop", "col_main_resize2" }, C.device, 0.1, 1, { 0.25, 0.75, 0.6 })
  end
  C.arm = theme_rgb("col_vuclip", nil) or { 1.0, 0.36, 0.36 }  -- arm button: red
  C.map = { 0.25, 0.75, 0.35 }
  C.meter = themed({ "col_vutop", "col_vumid", "col_vubot" }, C.field, 0.1, 1, { 0.3, 0.8, 0.4 })
  legible()

  gfx.clear = -1    -- draw() paints the background: a frame that isn't drawn keeps the last picture
end

---------------------------------------------------------------------------
-- Drawing helpers
---------------------------------------------------------------------------

-- (MXS UI.lua; text's flags: 1 = h-center, 2 = right, 4 = v-center)
local col, rect, inrect, rrect, rframe, fit, text = U.col, U.rect, U.inrect, U.rrect, U.rframe, U.fit, U.text
-- A curve's line, a little smoother than gfx's own anti-aliased line: that line, then a faint second one
-- half a pixel across it (below a flat one, beside a steep one), so a shallow slope's stair steps blend and
-- the stroke reads a touch fuller. Two gfx.line calls a piece: cheap enough for every curve in the rack.
-- (On U, not a local: the main chunk is near Lua's 200 locals.)
function U.soft_line(x1, y1, x2, y2)
  gfx.line(x1, y1, x2, y2, 1)
  local a = gfx.a
  gfx.a = a * 0.38
  if math.abs(y2 - y1) > math.abs(x2 - x1) then
    gfx.line(x1 + 0.5, y1, x2 + 0.5, y2, 1)
  else gfx.line(x1, y1 + 0.5, x2, y2 + 0.5, 1) end
  gfx.a = a
end

---------------------------------------------------------------------------
-- Knobs
--
-- Knob images are rendered per pixel with analytic anti-aliasing into
-- offscreen atlases (one per visual state, one frame per value step) and then
-- blitted, so they stay smooth and cheap to draw.
---------------------------------------------------------------------------

local K = { A0 = -0.75 * pi, A1 = 0.75 * pi, FRAMES = 100,
  BUF = 20,                 -- first image buffer used for knob atlases
  NORMAL = 1, HOT = 2, DIM = 3 }
local knob = { atlas = {}, size = 0, next_buf = K.BUF + 1 }

local function reset_knobs()
  local sig = table.concat({ State.scale, SK.name, table.concat(C.device, ","), table.concat(C.accent, ","),
    table.concat(C.text, ","), table.concat(C.knob_track, ","), table.concat(C.knob_track_hot, ","),
    table.concat(C.faint, ",") }, "|")
  if sig == knob.sig then return end
  knob.sig = sig
  knob.size = 2 * D.knob + px(4)
  for _, a in pairs(knob.atlas) do gfx.setimgdim(a.buf, 0, 0) end
  knob.atlas, knob.next_buf = {}, K.BUF + 1
end

-- one atlas per visual state and arc color, created on first use
-- (neutral: a bipolar knob's center, 0..1 - its arc goes from there to the value, Gain /
-- Pan / Width knobs; nil: from the start)
local function knob_atlas(state, acc, neutral, no_needle)
  local nf = neutral and floor(clamp(neutral, 0, 1) * K.FRAMES + 0.5) or nil
  local key = state .. (acc and (":" .. table.concat(acc, ",")) or "") .. (nf and ("|n" .. nf) or "") .. (no_needle and "|ring" or "")
  local entry = knob.atlas[key]
  if not entry then
    entry = { buf = knob.next_buf, done = {}, state = state, acc = acc, nf = nf, no_needle = no_needle }
    knob.next_buf = knob.next_buf + 1
    gfx.setimgdim(entry.buf, 0, 0)
    gfx.setimgdim(entry.buf, knob.size * (K.FRAMES + 1), knob.size)
    knob.atlas[key] = entry
  end
  return entry
end

local function render_knob(atlas, frame)
  if SK.on() then return SK.render_knob(C, K, atlas, frame, knob.size, D.knob) end
  local state = atlas.state
  local v = frame / K.FRAMES
  local size = knob.size
  local c0 = size / 2
  local thick = max(2, 2.6 * State.scale)
  local hw = thick / 2
  local rc = D.knob - hw                 -- ring center line
  local nhw = max(0.8, 0.85 * State.scale)         -- needle half width
  local outer = rc + hw + 1

  local bg = C.device
  local trk = state == K.HOT and C.knob_track_hot or C.knob_track
  local value = state == K.DIM and C.faint or (atlas.acc or C.accent)
  local ndl = state == K.DIM and C.faint or C.text

  local av = K.A0 + (K.A1 - K.A0) * v
  -- the value arc: from the start, or (bipolar) from the neutral point to the value
  local an = atlas.nf and (K.A0 + (K.A1 - K.A0) * atlas.nf / K.FRAMES) or K.A0
  local va, vb = min(an, av), max(an, av)
  local has_arc = atlas.nf and frame ~= atlas.nf or (not atlas.nf and frame > 0)
  local wax, way = c0 + sin(va) * rc, c0 - cos(va) * rc
  local wbx, wby = c0 + sin(vb) * rc, c0 - cos(vb) * rc
  local s0x, s0y = c0 + sin(K.A0) * rc, c0 - cos(K.A0) * rc
  local s1x, s1y = c0 + sin(K.A1) * rc, c0 - cos(K.A1) * rc
  local vx, vy = c0 + sin(av) * rc, c0 - cos(av) * rc

  -- coverage of an arc band from angle a to b with round caps at (ax,ay) and (bx,by)
  local function arc_cov(x, y, d, ang, a, b, ax, ay, bx, by)
    local dist
    if ang >= a and ang <= b then
      dist = abs(d - rc)
    else
      local d1 = (x - ax) ^ 2 + (y - ay) ^ 2
      local d2 = (x - bx) ^ 2 + (y - by) ^ 2
      dist = sqrt(min(d1, d2))
    end
    return clamp(hw + 0.5 - dist, 0, 1)
  end

  -- needle: segment from the center towards the ring
  local nlen = rc - hw * 0.6
  local sx, sy = sin(av) * nlen, -cos(av) * nlen
  local slen2 = sx * sx + sy * sy

  local ox = frame * size
  gfx.dest = atlas.buf
  for py = 0, size - 1 do
    local y = py + 0.5
    for pxl = 0, size - 1 do
      local x = pxl + 0.5
      local dx, dy = x - c0, y - c0
      local dist = sqrt(dx * dx + dy * dy)
      local cr, cg, cb = bg[1], bg[2], bg[3]
      if dist <= outer then
        local ang = atan(dx, -dy)
        local coverage = arc_cov(x, y, dist, ang, K.A0, K.A1, s0x, s0y, s1x, s1y)
        if coverage > 0 then
          cr, cg, cb = cr + (trk[1] - cr) * coverage, cg + (trk[2] - cg) * coverage, cb + (trk[3] - cb) * coverage
        end
        if has_arc then
          coverage = arc_cov(x, y, dist, ang, va, vb, wax, way, wbx, wby)
          if coverage > 0 then
            cr, cg, cb = cr + (value[1] - cr) * coverage, cg + (value[2] - cg) * coverage, cb + (value[3] - cb) * coverage
          end
        end
        local u = clamp((dx * sx + dy * sy) / slen2, 0, 1)
        local ex, ey = dx - sx * u, dy - sy * u
        coverage = clamp(nhw + 0.5 - sqrt(ex * ex + ey * ey), 0, 1)
        if coverage > 0 and not atlas.no_needle then
          cr, cg, cb = cr + (ndl[1] - cr) * coverage, cg + (ndl[2] - cg) * coverage, cb + (ndl[3] - cb) * coverage
        end
      end
      gfx.x, gfx.y = ox + pxl, py
      gfx.setpixel(cr, cg, cb)
    end
  end
  gfx.dest = -1
end

local function draw_knob(cx, cy, v, state, acc, neutral, base)
  local frame = floor(clamp(v, 0, 1) * K.FRAMES + 0.5)
  local atlas = knob_atlas(state, acc, neutral, base ~= nil)
  if not atlas.done[frame] then
    render_knob(atlas, frame)
    atlas.done[frame] = true
  end
  local cell = knob.size
  gfx.set(1, 1, 1, 1)
  gfx.blit(atlas.buf, 1, 0, frame * cell, 0, cell, cell, floor(cx - cell / 2 + 0.5), floor(cy - cell / 2 + 0.5), cell, cell)
  if base ~= nil then
    local angle = K.A0 + (K.A1 - K.A0) * clamp(base, 0, 1)
    local length = D.knob - max(2, 2.6 * State.scale) * 0.8
    local dx, dy = sin(angle) * length, -cos(angle) * length
    col(state == K.DIM and C.faint or C.text)
    gfx.line(cx, cy, cx + dx, cy + dy, 1)
    local offset = max(0.5, 0.65 * State.scale)
    local ox, oy = cos(angle) * offset, sin(angle) * offset
    gfx.line(cx + ox, cy + oy, cx + dx + ox, cy + dy + oy, 1)
    gfx.line(cx - ox, cy - oy, cx + dx - ox, cy + dy - oy, 1)
  end
end

-- text rotated 90 degrees (collapsed devices). The text is drawn into a square
-- buffer so the rotated blit isn't clipped.
local VBUF = 10
local function vtext(label, cx, top, avail, color, bgc)
  gfx.setfont(1)
  local str = fit(label, avail)
  local tw, th = gfx.measurestr(str)
  tw, th = ceil(tw) + 2, ceil(th)
  if tw <= 2 then return end
  local L = max(tw, th)
  gfx.setimgdim(VBUF, 0, 0)
  gfx.setimgdim(VBUF, L, L)
  gfx.dest = VBUF
  local ty = floor((L - th) / 2)
  rect(0, ty, L, th, bgc)   -- only the text band: the rest must stay transparent
  col(color)
  gfx.x, gfx.y = floor((L - tw) / 2) + 1, ty
  gfx.drawstr(str)
  gfx.dest = -1
  gfx.set(1, 1, 1, 1)
  local cy = top + tw / 2
  gfx.blit(VBUF, 1, pi / 2, 0, 0, L, L, floor(cx - L / 2), floor(cy - L / 2), L, L)
end

---------------------------------------------------------------------------
-- Mouse
---------------------------------------------------------------------------

local M = { x = 0, y = 0, lb = false, rb = false, last_click = 0, lcx = 0, lcy = 0 }

function M.screen_point(sx, sy)
  local x, y = gfx.screentoclient(sx, sy)
  if x < 0 or y < 0 or x >= gfx.w or y >= gfx.h then return end
  -- A docker's host HWND may appear as a sibling of this gfx window, so the
  -- screen-to-client bounds are the reliable hit test for a focus click.
  return x, y
end

-- Double-clicks are timed on a click clock that counts at most 60 ms a frame: a frame stalled by a
-- plug-in window opening (or REAPER) must not use up the 0.45 s between the two clicks.
function M.record_click(time, x, y)
  local doubled = M.last_click > 0 and time - M.last_click < 0.45
    and abs(x - M.lcx) < 5 and abs(y - M.lcy) < 5
  M.last_click = doubled and 0 or time
  M.lcx, M.lcy = x, y
  return doubled
end

local function update_mouse()
  local cap = gfx.mouse_cap
  -- (a sample dragged out over the arrange: the window may not see the button go up out there; the
  -- physical button, as the MXS Browser does -- M.drag_out is set again each frame the drag goes on)
  if M.drag_out and r.APIExists("JS_Mouse_GetState")
    and (gfx.mouse_x < 0 or gfx.mouse_y < 0 or gfx.mouse_x >= gfx.w or gfx.mouse_y >= gfx.h) then
    cap = (cap & ~1) | (r.JS_Mouse_GetState(1) & 1)
  end
  M.drag_out = nil
  local lb, rb, mb = cap & 1 == 1, cap & 2 == 2, cap & 64 == 64
  M.mpress, M.mb = mb and not M.mb, mb
  -- (the movement from where gfx last had it: M.x / M.y may have been moved off the rack, M.elsewhere)
  M.dx, M.dy = gfx.mouse_x - (M.gx or gfx.mouse_x), gfx.mouse_y - (M.gy or gfx.mouse_y)
  M.gx, M.gy = gfx.mouse_x, gfx.mouse_y
  M.x, M.y = gfx.mouse_x, gfx.mouse_y
  M.lpress, M.lrel = lb and not M.lb, M.lb and not lb
  M.rpress = rb and not M.rb
  M.lb, M.rb = lb, rb
  M.ctrl, M.shift, M.alt = cap & 4 ~= 0, cap & 8 ~= 0, cap & 16 ~= 0
  -- The keyboard's own modifiers as well, every frame, as the MXS Piano Roll reads them. On Linux gfx
  -- often leaves Alt out of mouse_cap altogether (and brings Ctrl / Shift a moment late), so Alt+click
  -- and Alt+drag never arrived: a Loose Goose segment could not be curved nor a point Alt+clicked away.
  -- (It also covers a wheel over the window while another has the focus: gfx reports none then.)
  if r.APIExists("JS_Mouse_GetState") then
    local k = r.JS_Mouse_GetState(28) or 0
    M.ctrl, M.shift, M.alt = M.ctrl or k & 4 ~= 0, M.shift or k & 8 ~= 0, M.alt or k & 16 ~= 0
  end
  -- (a press that came while a drag was still being ended: see Drag.reconcile_button)
  if M.inject_press then
    M.inject_press = nil
    if not M.lpress then M.lpress, M.lb, M.lrel = true, true, false end
  end
  M.dbl = false
  local now = r.time_precise()
  M.clock = (M.clock or 0) + min(now - (M.clock_t or now), 0.06)
  M.clock_t = now
  -- A floating plug-in can own keyboard focus while the first physical click
  -- returns to the Rack. Some hosts consume that click before gfx.mouse_cap
  -- reports it. Remember the physical press so the next click is still a
  -- double-click; never count the same press twice when gfx catches up.
  if r.APIExists("JS_Mouse_GetState") then
    local physical = r.JS_Mouse_GetState(1) & 1 ~= 0
    if physical and not M.physical_lb then
      local sx, sy = r.GetMousePosition()
      local x, y = M.screen_point(sx, sy)
      if x then
        local now = r.time_precise()
        M.physical_click = { x = x, y = y, time = now,
          doubled = M.record_click(M.clock, x, y) }
      end
    elseif M.physical_click and r.time_precise() - M.physical_click.time > 0.3 then
      -- (kept a while after the button is up: gfx can report a quick click's press a frame or two late,
      -- after the release -- dropped then, a double-click's second press came out as a single one)
      M.physical_click = nil
    end
    M.physical_lb = physical
  end
  if M.lpress then
    local now = r.time_precise()
    local click = M.physical_click
    if click and now - click.time < 0.3
      and abs(M.x - click.x) < 5 and abs(M.y - click.y) < 5 then
      M.dbl = click.doubled
      M.physical_click = nil
    else
      M.dbl = M.record_click(M.clock, M.x, M.y)
    end
  end
  M.wheel = gfx.mouse_wheel
  gfx.mouse_wheel = 0
  M.hwheel = gfx.mouse_hwheel
  gfx.mouse_hwheel = 0
  -- Over the rack's place but not on it (M.elsewhere): no hover, no press here -- nothing in the rack
  -- lights up "through" the window on top. The rack's own presses and drags stay with it.
  if not (M.lb or M.rb or M.mb) and M.elsewhere and M.elsewhere() then
    M.x, M.y, M.dx, M.dy = -100000, -100000, 0, 0
    M.lpress, M.rpress, M.mpress, M.dbl = false, false, false, false
  end
end

-- the widget currently capturing the mouse: { id = ..., ... }
State.active = nil

local function button(id, x, y, w, h, label, on, disabled, on_col)
  local hover = not disabled and inrect(M.x, M.y, x, y, w, h) and (not State.active or State.active.id == id)
  if hover and M.lpress and not State.active then State.active = { id = id } end
  if SK.on() then
    SK.button(C, x, y, w, h, label, on, disabled, on_col, hover)
  else
    rrect(x, y, w, h, px(3), on and (on_col or C.accent) or (hover and C.button_hover or C.button))
    text(label, x, y, w, h, disabled and C.faint or (on and C.accent_text or C.text), 5, 2)
  end
  return hover and M.lrel and State.active and State.active.id == id
end

---------------------------------------------------------------------------
-- Knob dragging, style: the cursor is hidden and held in place while
-- dragging (needs js_ReaScriptAPI). When a compositor refuses pointer warping,
-- use relative movement while keeping the pointer hidden until release.
---------------------------------------------------------------------------

local Drag = { Y_SIGN = IS_MAC and -1 or 1 }

-- a chooser that opens a list: drawn as a plug-in's dropdown (a field, the value, an arrow); a click returns true
function Drag.dropdown(id, x, y, w, h, label, disabled)
  local hover = not disabled and inrect(M.x, M.y, x, y, w, h) and (not State.active or State.active.id == id)
  if hover and M.lpress and not State.active then State.active = { id = id } end
  local on = State.active and State.active.id == id
  rrect(x, y, w, h, px(2), disabled and C.button or ((hover or on) and mix(C.field, C.text, 0.1) or C.field))
  text(label, x + px(3), y, w - px(13), h, disabled and C.field_faint or C.field_text, 5, 2)
  col(disabled and C.faint or C.field_text)
  local tx, ty = x + w - px(8), y + floor(h / 2) - px(1)
  gfx.triangle(tx, ty, tx + px(5), ty, tx + floor(px(5) / 2), ty + px(3))
  return hover and M.lrel and State.active and State.active.id == id
end

-- The gfx window's handle. JS_Window_Find goes by title, so a lookup can come
-- back empty for a frame -- while docking, or when the docker owns the title --
-- and a failed lookup must not replace a handle that still works. The opposite
-- error is worse and is what rots over a long session: cursor capture gets
-- released on a window that no longer exists while the live one keeps REAPER's
-- arrow, and the knobs stop swallowing the pointer. So holders ask for the
-- handle instead of keeping one, and every handle is checked before it is used.
function Drag.valid_hwnd(h)
  if not h then return nil end
  if r.APIExists("JS_Window_IsWindow") and not r.JS_Window_IsWindow(h) then return nil end
  return h
end

function Drag.find_hwnd()
  if not HAS_JS then return end
  Drag.hwnd = Drag.valid_hwnd(r.JS_Window_Find(TITLE, true)) or Drag.valid_hwnd(Drag.hwnd)
end

function Drag.window()
  if not HAS_JS then return nil end
  if not Drag.valid_hwnd(Drag.hwnd) then Drag.find_hwnd() end
  return Drag.hwnd
end
-- the pointer over the rack's place, but not on the rack: another window on top of it (a plug-in
-- window over the docker), or a drag that began elsewhere still going -- a mouse button held that gfx
-- never saw pressed (a plug-in's knob: its cursor hidden while the pointer wanders on below)
function M.elsewhere()
  if gfx.mouse_x < 0 or gfx.mouse_y < 0 or gfx.mouse_x >= gfx.w or gfx.mouse_y >= gfx.h then return false end
  if M.physical_lb then return true end
  if not r.APIExists("JS_Window_FromPoint") then return false end
  local mine = Drag.window()
  if not mine then return false end
  local h = r.JS_Window_FromPoint(gfx.clienttoscreen(gfx.mouse_x, gfx.mouse_y))
  return h ~= nil and h ~= mine and not (r.APIExists("JS_Window_IsChild") and r.JS_Window_IsChild(mine, h))
end

-- while panning: the grab hand (U.GRAB_ROWS; WM_SETCURSOR is held so REAPER doesn't switch it back)
function Drag.grab(on)
  if on then
    if Drag.grab_h == nil then Drag.grab_h = U.cursor("fx_device_rack_grab_1x.cur", U.GRAB_ROWS, 9, 9) or false end
    if not Drag.grab_h then
      gfx.setcursor(32649, "arrange_handscroll")
      return
    end
    local h = Drag.window()
    if not Drag.grab_held and h then
      r.JS_WindowMessage_Intercept(h, "WM_SETCURSOR", false)
      Drag.grab_held, Drag.grab_hwnd = true, h
    end
    r.JS_Mouse_SetCursor(Drag.grab_h)
    Drag.grab_cursor_active = true
  else
    -- the window the intercept was taken on, not whatever the title resolves to
    -- now: docking replaces the handle, and the intercept would leak
    if Drag.grab_held and Drag.valid_hwnd(Drag.grab_hwnd) then r.JS_WindowMessage_Release(Drag.grab_hwnd, "WM_SETCURSOR") end
    Drag.grab_held, Drag.grab_hwnd = false, nil
    if Drag.grab_cursor_active then r.JS_Mouse_SetCursor(r.JS_Mouse_LoadCursor(32512)) end
    Drag.grab_cursor_active = false
  end
end

-- a fully transparent 32x32 .cur file, generated on first use
function Drag.blank_cursor()
  if Drag.blank == nil then Drag.blank = U.cursor("fx_device_rack_blank.cur", {}, 0, 0) or false end
  return Drag.blank
end

function Drag.show_cursor(dr)
  if dr then dr.hidden = false end
  if not Drag.blank_active then return end
  Drag.blank_active = false
  r.JS_Mouse_SetCursor(r.JS_Mouse_LoadCursor(32512)) -- arrow
end

--
function Drag.begin()
  if Drag.cur then Drag.finish(Drag.cur) end
  local ax, ay = r.GetMousePosition()
  local dr = { ax = ax, ay = ay, hwnd = Drag.window(),
    want_hide = cfg.hide_cursor and r.APIExists("JS_Mouse_SetCursor")
      and r.APIExists("JS_Mouse_LoadCursorFromFile"),
    want_warp = HAS_WARP and cfg.hide_cursor }
  Drag.cur = dr
  return dr
end
function Drag.hide_now(dr)
  dr.want_hide, dr.warp = false, dr.want_warp
  dr.want_warp = false
  local cur = Drag.blank_cursor()
  if cur then
    -- Reapply while dragging instead of intercepting WM_SETCURSOR. A floating
    -- plug-in can change focus/window ownership mid-drag on Linux.
    r.JS_Mouse_SetCursor(cur)
    dr.hidden = true
    Drag.blank_active = true
  end
end

function Drag.reconcile_button()
  if not Drag.cur then
    Drag.show_cursor(nil)
    return
  end
  if not HAS_JS or not r.APIExists("JS_Mouse_GetState") then return end
  local dr = Drag.cur
  local rack_focus = true
  if dr.hwnd and r.APIExists("JS_Window_GetFocus")
    and r.APIExists("JS_Window_IsChild") then
    local focus = r.JS_Window_GetFocus()
    rack_focus = not focus or focus == dr.hwnd or r.JS_Window_IsChild(dr.hwnd, focus)
    if not rack_focus then
      -- A bridged editor took focus. Never leave a hidden cursor attached to
      -- a window that no longer owns the drag.
      Drag.show_cursor(dr)
      dr.want_hide, dr.warp = false, false
      dr.fx, dr.fy = r.GetMousePosition()
    end
  end
  -- gfx saw the button go up and down again: a new click (the second of a double-click). Holding the
  -- button down through it (below) swallowed the press; end the drag now and give the press to the next frame.
  local gfx_down = gfx.mouse_cap & 1 ~= 0
  if not gfx_down then
    dr.gfx_up = true
  elseif dr.gfx_up then
    M.lrel, M.lb, M.lpress = true, false, false
    M.inject_press = true
    return
  end
  -- Use both input sources while the Rack has focus. On Wayland one global
  -- sample can be false even while gfx still owns a held button.
  local down = rack_focus and (r.JS_Mouse_GetState(1) & 1 ~= 0 or gfx.mouse_cap & 1 ~= 0)
  if down then
    dr.up_frames = 0
    M.lb, M.lrel, M.lpress = true, false, false
  else
    dr.up_frames = (dr.up_frames or 0) + 1
    if dr.up_frames < 2 then
      -- A single missed global sample must not end an in-progress drag.
      M.lb, M.lrel, M.lpress = true, false, false
    else
      M.lrel, M.lb, M.lpress = M.lrel or M.lb, false, false
    end
  end
end

-- mouse movement in screen pixels since the last call: dy (down = positive), dx
function Drag.delta(dr)
  local mx, my = r.GetMousePosition()
  local dy, dx
  if dr.want_hide then
    if mx == dr.ax and my == dr.ay then return 0, 0 end
    Drag.hide_now(dr)   -- hide on movement; warp only when the host permits it
  end
  -- (a warp the window system refuses is tried again the next frame: U.hold_delta)
  dx, dy = U.hold_delta(dr, dr.warp)
  if dr.hidden then r.JS_Mouse_SetCursor(Drag.blank) end
  return dy * Drag.Y_SIGN, dx
end

-- Range handles use the same captured, hidden cursor as knobs. Either axis
-- changes the value; Shift and Ctrl reduce sensitivity without a jump.
function Drag.range_delta(dr)
  local dy, dx = Drag.delta(dr)
  local sensitivity = M.ctrl and 0.0005 or (M.shift and 0.001 or 0.005)
  return (dx - dy) * sensitivity
end

-- the knob position whose shown value is target: the middle of the positions shown as it (a value shown
-- rounded -- "1.00" is 0.995 .. 1.005, RS5k's "-60" is -60.5 .. -59.5 -- lands on it, not on an edge);
-- num_at(norm): the shown value there. nil: target is outside the range
function Drag.norm_for(num_at, target)
  local v0, v1 = num_at(0), num_at(1)
  if not v0 or not v1 or target < min(v0, v1) - 1e-9 or target > max(v0, v1) + 1e-9 then return nil end
  local inc = v1 >= v0
  local function edge(strict)
    local lo, hi = 0, 1
    for _ = 1, 30 do
      local mid = (lo + hi) / 2
      local v = num_at(mid)
      if not v then return nil end
      local below = strict and v <= target or v < target
      if below == inc then lo = mid else hi = mid end
    end
    return (lo + hi) / 2
  end
  local a, b = edge(false), edge(true)
  return a and b and (a + b) / 2
end

-- arrow keys on the focused knob: one unit of its value (dB, %, a knob marked whole -- Transpose: 1, Shift:
-- 0.1, Alt: 0.01; whole: to the next whole value), else 1 % of its range (Shift: 0.1 %, Alt: 0.02 %)
Drag.frame = 0
function Drag.focus_step(dir, fine, finer)
  local focused = Drag.focus
  if not focused or not focused.setter then return end
  local v = focused.v or 0
  local function number(sv)
    if not sv then return nil end
    if sv:find("inf") then return sv:find("%-") and -1000 or 1000 end
    return tonumber(sv:match("[-+]?%d+%.?%d*"))
  end
  local new_value
  local sv = focused.fmt_at and focused.fmt_at(v)
  local n0 = number(sv)
  local unit = sv and (sv:find("dB") or sv:find("%%") or focused.whole)
  if n0 and unit then
    local target = n0 + dir * (finer and 0.01 or (fine and 0.1 or 1))
    if focused.whole and not fine and not finer then target = dir > 0 and floor(n0 + 1e-6) + 1 or ceil(n0 - 1e-6) - 1 end
    local inc = (number(focused.fmt_at(1)) or 0) >= (number(focused.fmt_at(0)) or 0)    -- (the value grows with the knob?)
    new_value = Drag.norm_for(function(x) return number(focused.fmt_at(x)) end, target)
    -- (past its end: the end)
    if not new_value then new_value = ((dir > 0) == inc) and 1 or 0 end
  else
    new_value = clamp(v + dir * (finer and 0.0002 or (fine and 0.001 or 0.01)), 0, 1)
  end
  new_value = clamp(new_value, 0, 1)
  focused.setter(new_value)
  -- (a held key repeats: one undo point for the run of steps, made when the keys stop - Drag.step_end)
  if Drag.step and Drag.step.id ~= focused.id then Drag.step_end(true) end
  Drag.step = { id = focused.id, setter = focused.setter, t = r.time_precise() }
  focused.v = new_value
end
function Drag.step_end(now_)
  local st = Drag.step
  if st and (now_ or r.time_precise() - st.t > 0.6 or not Drag.focus) then
    Drag.step = nil
    st.setter(nil, true)
  end
end

function Drag.finish(dr)
  if not dr then
    Drag.show_cursor(nil)
    return
  end
  if dr.warp then r.JS_Mouse_SetPosition(dr.ax, dr.ay) end
  Drag.show_cursor(dr)
  if Drag.cur == dr then Drag.cur = nil end
end

---------------------------------------------------------------------------
-- Docker height
--
-- All windows docked at the bottom (or top) of REAPER share one height
-- ("dockheight" / "dockheight_t"). So that the rack and e.g. the MIDI editor
-- can each have their own size, the rack sets the docker to its own height
-- while its tab is visible and restores the other height when another tab is
-- shown. Resizing the docker while the rack is visible changes the rack height.
-- Needs js_ReaScriptAPI (visibility) and SWS (config variables).
---------------------------------------------------------------------------

local Dock = {}

function Dock.available()
  return HAS_JS and r.APIExists("SNM_SetIntConfigVar") and r.APIExists("DockIsChildOfDock")
end

-- a floating rack window keeps the same fixed height too
function Dock.float_fit()
  if not cfg.dock_fit or gfx.dock(-1) & 1 == 1 then return end
  local want = D.top + 2 * D.gap + px(cfg.max_height) + D.sb
  local now = r.time_precise()
  if abs(gfx.h - want) > 2 and now - (Dock.ft or 0) > 0.3 then
    Dock.ft = now
    local _, wx, wy, ww = gfx.dock(-1, 0, 0, 0, 0)
    gfx.init("", ww, want, 0, wx, wy)
  end
end

function Dock.update()
  Dock.float_fit()
  if Dock.broken or not (cfg.dock_fit and Dock.available() and Drag.hwnd) then
    Dock.vis = nil
    return
  end
  if gfx.dock(-1) & 1 == 0 then
    Dock.vis = nil
    return
  end
  local index = r.DockIsChildOfDock(Drag.hwnd)
  if not index or index < 0 then return end
  local pos = r.DockGetPosition(index)
  local var = (pos == 0 and "dockheight") or (pos == 2 and "dockheight_t") or nil
  if not var then return end
  local cur = r.SNM_GetIntConfigVar(var, -1)
  if cur <= 0 then return end
  local vis = r.JS_Window_IsVisible(Drag.hwnd)
  local now = r.time_precise()
  local function set(v)
    v = floor(v + 0.5)
    if v > 60 and abs(v - cur) > 1 then
      r.SNM_SetIntConfigVar(var, v)
      r.DockWindowRefresh()
      Dock.expect, Dock.t, Dock.before = v, now, cur
    end
  end
  if Dock.expect and abs(cur - Dock.expect) <= 1 then Dock.before = nil end
  if vis then
    if not Dock.overhead or (Dock.expect == nil and Dock.vis) then Dock.overhead = max(0, cur - gfx.h) end
    local want = D.top + 2 * D.gap + px(cfg.max_height) + D.sb + Dock.overhead
    if Dock.vis ~= true then
      -- the rack tab was just shown: remember the other windows' height, apply ours
      cfg.dock_other = Dock.last_other or cfg.dock_other or cur
      r.SetExtState(EXT, "dock_other", tostring(cfg.dock_other), true)
      set(want)
    elseif Dock.expect and now - Dock.t > 0.5 and Dock.before and abs(cur - Dock.before) <= 1
      and abs(Dock.expect - Dock.before) > 1 then
      -- REAPER didn't apply the new height: stop managing the docker
      Dock.broken = true
      r.ShowConsoleMsg(TITLE .. ": this REAPER version doesn't allow scripts to resize the docker.\n")
    elseif abs(cur - want) > 2 and (not Dock.t or now - Dock.t > 0.15) then
      -- the rack has one fixed height (the device height): a docker dragged larger (or smaller)
      -- snaps back to it. Change it with "Maximum device height..."
      set(want)
    elseif not Dock.expect then
      set(want)
    end
  else
    if Dock.vis == true and cfg.dock_other then
      -- another tab (e.g. the MIDI editor) took over: give it its own height back
      set(cfg.dock_other)
      Dock.expect = nil
    elseif Dock.vis == false then
      Dock.last_other = cur
      cfg.dock_other = cur
    end
  end
  Dock.vis = vis
end

ctx.D, ctx.px, ctx.SK, ctx.update_metrics, ctx.C, ctx.mix = D, px, SK, update_metrics, C, mix
ctx.shade, ctx.load_theme, ctx.col, ctx.rect, ctx.inrect = shade, load_theme, col, rect, inrect
ctx.rrect, ctx.rframe, ctx.fit, ctx.text, ctx.K = rrect, rframe, fit, text, K
ctx.reset_knobs, ctx.draw_knob, ctx.vtext, ctx.M = reset_knobs, draw_knob, vtext, M
ctx.update_mouse, ctx.button, ctx.Drag, ctx.Dock = update_mouse, button, Drag, Dock
