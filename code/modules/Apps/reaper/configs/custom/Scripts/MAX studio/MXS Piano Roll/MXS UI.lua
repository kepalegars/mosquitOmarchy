-- @noindex
-- @license MIT
-- The look the MXS Chain, Browser, Piano Roll and Audio Editor share: colors read from the REAPER
-- theme, the drawing helpers, the cursors they draw for themselves, and the frame kept behind REAPER's
-- native dialogs; and what the Rack and the Browser share: the device scripts, the lists both edit, a
-- file written only when it changed. Loaded by each of them: dofile(<this folder> .. "MXS UI.lua").
local r = reaper
local floor, min, abs = math.floor, math.min, math.abs
local U = {}
-- What this file offers, as a number the scripts check: every MXS package brings its own copy of this
-- file to the same place, so an older package copied over a newer one leaves a script with an older
-- MXS UI.lua than it was written for. Raise it when a script starts to need something new from here.
U.API = 5

-- Another MXS script by file name: beside this one (ReaPack installs the suite in a folder of its own),
-- else in REAPER's Scripts folder (installed separately); nil when neither has it.
local DIR = debug.getinfo(1, "S").source:match("^@(.+)[/\\][^/\\]+$") or ""
function U.sibling(name)
  for _, dir in ipairs({ DIR, r.GetResourcePath() .. "/Scripts" }) do
    if r.file_exists(dir .. "/" .. name) then return dir .. "/" .. name end
  end
end

-- The UI font: the Rack's setting, else the system's (Linux: the first of a few good sans fonts installed;
-- found once and kept in `section`'s ExtState when one is given; rescan: looked for again)
function U.font(section, rescan)
  local want = r.GetExtState("FXDeviceRack", "font")
  if want ~= "" then return want end
  local os_name = r.GetOS()
  if os_name:match("Win") then return "Segoe UI" end
  if os_name:match("OSX") or os_name:match("mac") then return "Helvetica Neue" end
  local cached = section and not rescan and r.GetExtState(section, "font_auto") or ""
  if cached ~= "" then return cached end
  local pipe = io.popen("fc-list : family 2>/dev/null")
  local list = pipe and pipe:read("*a") or ""
  if pipe then pipe:close() end
  local font = "Sans"
  for _, family in ipairs({ "Inter", "Noto Sans", "Cantarell", "Ubuntu", "Liberation Sans" }) do
    if list:find("\n" .. family .. "[,\n]") or list:find("^" .. family .. "[,\n]") then
      font = family
      break
    end
  end
  if section then r.SetExtState(section, "font_auto", font, true) end
  return font
end

-- colors: { r, g, b } in 0..1
function U.theme_rgb(key, fallback)
  local native = r.GetThemeColor(key, 0)
  if not native or native == -1 then return fallback end
  local red, green, blue = r.ColorFromNative(floor(native) & 0xFFFFFF)
  return { red / 255, green / 255, blue / 255 }
end
function U.mix(a, b, amount) return { a[1] + (b[1] - a[1]) * amount, a[2] + (b[2] - a[2]) * amount, a[3] + (b[3] - a[3]) * amount } end
function U.lum(c) return 0.299 * c[1] + 0.587 * c[2] + 0.114 * c[3] end
local function linear(channel)
  return channel <= 0.04045 and channel / 12.92 or ((channel + 0.055) / 1.055) ^ 2.4
end

local function luminance(color)
  return 0.2126 * linear(color[1]) + 0.7152 * linear(color[2]) + 0.0722 * linear(color[3])
end

-- contrast of two colors, 1 (none) .. 21 (black on white), as WCAG measures it
function U.contrast(a, b)
  local brighter, darker = luminance(a), luminance(b)
  if brighter < darker then brighter, darker = darker, brighter end
  return (brighter + 0.05) / (darker + 0.05)
end
-- text color fg made to read on all of bgs when it doesn't (under 4.5:1): mode "keep" leaves it, "bright"
-- takes it toward white until it reads (white at most), "invert" turns it black or white, the other end
-- from the backgrounds'. Only for a real gain: to where it reads, or a whole step (1:1) better.
U.READABLE = 4.5
function U.legible(fg, bgs, mode)
  local function worst(color)
    local lowest = 99
    for _, b in ipairs(bgs) do lowest = min(lowest, U.contrast(color, b)) end
    return lowest
  end
  local now = worst(fg)
  if mode == "keep" or now >= U.READABLE then return fg end
  local target
  if mode == "invert" then
    local average = 0
    for _, b in ipairs(bgs) do average = average + U.lum(b) / #bgs end
    target = average < 0.5 and { 1, 1, 1 } or { 0.02, 0.02, 0.02 }
  else
    target = { 1, 1, 1 }
    for i = 1, 19 do
      local candidate = U.mix(fg, target, i / 20)
      if worst(candidate) >= U.READABLE and U.lum(candidate) > U.lum(fg) then
        target = candidate
        break
      end
    end
  end
  local w = worst(target)
  return (w >= U.READABLE or w >= now + 1) and target or fg
end
-- Preserve the theme's text color when it reads clearly. Otherwise move it only as far as needed
-- toward the black or white endpoint that works best across the surfaces where it is used.
function U.ensure_contrast(fg, bgs, target)
  target = target or U.READABLE
  local function worst(color)
    local value = 99
    for _, bg in ipairs(bgs) do value = min(value, U.contrast(color, bg)) end
    return value
  end
  if worst(fg) >= target then return fg end
  local best, best_t, best_ratio
  for _, endpoint in ipairs({ { 0.02, 0.02, 0.02 }, { 1, 1, 1 } }) do
    local ratio = worst(endpoint)
    if ratio >= target then
      local lo, hi = 0, 1
      for _ = 1, 12 do
        local mid = (lo + hi) / 2
        if worst(U.mix(fg, endpoint, mid)) >= target then hi = mid else lo = mid end
      end
      if not best_t or hi < best_t then best, best_t, best_ratio = U.mix(fg, endpoint, hi), hi, ratio end
    elseif not best or (not best_t and ratio > best_ratio) then
      best, best_ratio = endpoint, ratio
    end
  end
  return best
end
-- positive t lightens, negative darkens
function U.shade(c, amount)
  if amount >= 0 then return U.mix(c, { 1, 1, 1 }, amount) end
  return U.mix(c, { 0, 0, 0 }, -amount)
end
-- the first of the theme's colors `keys` that stands apart from ref (but not wildly), else fallback
function U.themed(keys, ref, lo, hi, fallback)
  for _, k in ipairs(keys) do
    local color = U.theme_rgb(k, nil)
    if color then
      local distance = abs(U.lum(color) - U.lum(ref))
      if distance >= lo and distance <= hi then return color end
    end
  end
  return fallback
end

-- The palette the Browser, the Piano Roll and the Audio Editor share, into C: from the theme, the text
-- as the Rack's setting says (black, white or the theme's gray). Returns bg, text and s (1 on a dark
-- theme, -1 on a light one) for a tool's own colors.
-- The theme's toolbar button when it's on (a toggle that's on: metronome, snap, ...) -- the color of the
-- third frame of its toolbar_blank.png, and the theme's text on it (col_toolbar_text_on): the colors a
-- switched-on switch has in this theme. nil when the theme has no such image, or one that is see-through
-- there. A zipped theme's image is unpacked (unzip; tar on Windows) into the resource folder's Data, once
-- per theme file (and its size): ExtState MXS_UI/"tbon <file>|<size>" keeps the answer. Also nil when it's hardly apart from
-- ref (the panels it would be on).
U.TBON_BUF = 1023
function U.toolbar_on(ref)
  local color, text = U.toolbar_on_raw()
  if color and ref and abs(U.lum(color) - U.lum(ref)) < 0.1 then return nil end
  return color, text
end
function U.toolbar_on_raw()
  local theme = r.GetLastColorThemeFile and r.GetLastColorThemeFile() or ""
  -- (a zipped theme REAPER loaded at startup is reported as name.ReaperTheme, a file that isn't there)
  if theme ~= "" and not r.file_exists(theme) and r.file_exists(theme .. "Zip") then theme = theme .. "Zip" end
  local theme_file = theme ~= "" and io.open(theme, "rb")
  if not theme_file then return nil end
  local size = theme_file:seek("end")
  theme_file:close()
  local key = theme .. "|" .. tostring(size)
  local function text_on(on)
    local text_color = U.theme_rgb("col_toolbar_text_on", nil)
    if text_color and U.contrast(text_color, on) >= 3 then return text_color end
    return U.lum(on) > 0.55 and { 0.05, 0.05, 0.05 } or { 1, 1, 1 }
  end
  local saved = r.GetExtState("MXS_UI", "tbon " .. key)
  if r.HasExtState("MXS_UI", "tbon " .. key) then
    if saved == "" or saved == "-" then return nil end
    local color = {}
    for v in saved:gmatch("[^,]+") do color[#color + 1] = tonumber(v) end
    if #color == 3 then return color, text_on(color) end
  end
  local function remember(color)
    r.SetExtState("MXS_UI", "tbon " .. key, color and table.concat(color, ",") or "-", true)
    if color then return color, text_on(color) end
  end
  local sep = package.config:sub(1, 1)
  local win = sep == "\\"
  -- where the image is: an unpacked theme's ui_img folder beside it; a zipped one's, unpacked
  local png
  local function find(dir, depth)
    -- (REAPER keeps folder listings a while: this one may have just been unpacked)
    r.EnumerateFiles(dir, -1)
    r.EnumerateSubdirectories(dir, -1)
    local i = 0
    while true do
      local fn = r.EnumerateFiles(dir, i)
      if not fn then break end
      if fn:lower() == "toolbar_blank.png" then return dir .. sep .. fn end
      i = i + 1
    end
    if depth <= 0 then return nil end
    i = 0
    while true do
      local subdir = r.EnumerateSubdirectories(dir, i)
      if not subdir then break end
      -- (not the 150 % / 200 % copies, nor a Mac's resource forks)
      if not subdir:match("^%d+$") and subdir ~= "__MACOSX" then
        local got = find(dir .. sep .. subdir, depth - 1)
        if got then return got end
      end
      i = i + 1
    end
  end
  if theme:lower():match("%.reaperthemezip$") then
    local dir = r.GetResourcePath() .. sep .. "Data" .. sep .. "MXS theme cache"
    r.RecursiveCreateDirectory(dir, 0)
    local tmp = dir .. sep .. "unpacked"
    if win then
      os.execute('rmdir /s /q "' .. tmp .. '" 2>nul')
      r.RecursiveCreateDirectory(tmp, 0)
      r.ExecProcess('tar -xf "' .. theme .. '" -C "' .. tmp .. '" "*toolbar_blank.png"', 5000)
    else
      os.execute("rm -rf '" .. tmp:gsub("'", "'\\''") .. "'")
      r.RecursiveCreateDirectory(tmp, 0)
      os.execute("unzip -o -qq '" .. theme:gsub("'", "'\\''") .. "' '*toolbar_blank.png' -d '" .. tmp:gsub("'", "'\\''") .. "' >/dev/null 2>&1")
    end
    png = find(tmp, 2)
  else
    local file = io.open(theme, "r")
    local txt = file and file:read("a") or ""
    if file then file:close() end
    local ui_image = txt:match("\nui_img=([^\r\n]+)")
    local base = theme:match("^(.*)[/\\]") or ""
    if ui_image then png = find(base .. sep .. ui_image, 0) end
  end
  if not png then return remember(nil) end
  -- the third frame's middle, drawn on black and on white: the same both times, so it's solid there
  local buffer = U.TBON_BUF
  local dest = gfx.dest
  if gfx.loadimg(buffer, png) < 0 then return remember(nil) end
  local w, h = gfx.getimgdim(buffer)
  if w < 3 or h < 1 then
    gfx.setimgdim(buffer, 0, 0)
    return remember(nil)
  end
  local sx, sy = math.floor(w * 5 / 6), math.floor(h / 2)
  local seen = {}
  for k, back in ipairs({ 0, 1 }) do
    gfx.setimgdim(buffer - 1, 0, 0)
    gfx.setimgdim(buffer - 1, 1, 1)
    gfx.dest = buffer - 1
    gfx.set(back, back, back, 1)
    gfx.rect(0, 0, 1, 1, 1)
    gfx.a = 1
    gfx.blit(buffer, 1, 0, sx, sy, 1, 1, 0, 0, 1, 1)
    gfx.x, gfx.y = 0, 0
    seen[k] = { gfx.getpixel() }
  end
  gfx.setimgdim(buffer - 1, 0, 0)
  gfx.setimgdim(buffer, 0, 0)
  gfx.dest = dest
  local a, b = seen[1], seen[2]
  if abs(a[1] - b[1]) + abs(a[2] - b[2]) + abs(a[3] - b[3]) > 0.06 then return remember(nil) end
  local color = {}
  for i = 1, 3 do color[i] = math.floor(a[i] * 255 + 0.5) / 255 end
  return remember(color)
end
function U.palette(C)
  local bg2 = U.theme_rgb("col_main_bg2", { 0.2, 0.2, 0.2 })
  local dark = U.lum(bg2) < 0.5
  local sign = dark and 1 or -1
  local bg = U.themed({ "col_main_bg", "col_arrangebg" }, bg2, 0.0, 0.25, bg2)
  local text_mode = r.GetExtState("FXDeviceRack", "text_mode")
  local text
  if text_mode == "white" then
    text = { 1, 1, 1 }
  elseif text_mode == "gray" then
    text = U.theme_rgb("col_tcp_text", nil) or U.theme_rgb("genlist_fg", nil) or { 0.85, 0.85, 0.85 }
  else text = { 0.02, 0.02, 0.02 } end
  if abs(U.lum(text) - U.lum(bg)) < 0.12 then text = dark and { 0.9, 0.9, 0.9 } or { 0.05, 0.05, 0.05 } end
  local mix, shade, themed = U.mix, U.shade, U.themed
  C.bg = bg
  C.text = text
  C.panel = themed({ "col_tr2_bg", "col_mixerbg", "col_tr1_bg", "genlist_bg" }, bg, 0.02, 0.2, shade(bg, 0.06 * sign))
  C.header = themed({ "selcol_tr1_bg", "selcol_tr2_bg" }, C.panel, 0.04, 0.15, shade(C.panel, 0.09 * sign))
  C.field = themed({ "col_main_editbk", "col_main_bg2" }, C.panel, 0.04, 0.5, shade(C.panel, -0.4 * sign))
  C.field_text = U.lum(C.field) < 0.5 and { 0.95, 0.95, 0.95 } or { 0.02, 0.02, 0.02 }
  C.field_faint = mix(C.field_text, C.field, 0.5)
  C.button = shade(C.panel, 0.1 * sign)
  C.button_hover = shade(C.panel, 0.2 * sign)
  C.border = mix(C.panel, bg2, 0.8)
  C.faint = mix(text, C.panel, 0.5)
  C.accent = themed({ "genlist_selbg", "col_cursor" }, C.panel, 0.12, 1, { 0.95, 0.6, 0.15 })
  C.accent_text = U.lum(C.accent) > 0.55 and { 0.05, 0.05, 0.05 } or { 1, 1, 1 }
  -- (switched on: the theme's toolbar button when it's on -- U.toolbar_on -- else the accent, as in the rack)
  local on_color, on_text = U.toolbar_on(C.panel)
  C.on = on_color or C.accent
  C.on_text = on_text or (U.lum(C.on) > 0.55 and { 0.05, 0.05, 0.05 } or { 1, 1, 1 })
  C.sel = mix(C.panel, C.accent, 0.45)
  C.meter = themed({ "col_vutop" }, C.field, 0.1, 1, { 0.3, 0.8, 0.4 })
  C.played = mix(text, bg, 0.62)
  C.marker = { 1.0, 0.86, 0.2 }
  C.text = U.ensure_contrast(C.text, { C.bg, C.panel, C.header, C.button })
  -- A selected row can land between a dark panel and a light accent. Keep the accent's hue,
  -- but pull the fill toward the panel just enough for the same text to remain readable.
  if U.contrast(C.text, C.sel) < U.READABLE then
    for i = 1, 20 do
      local candidate = mix(C.sel, C.panel, i / 20)
      if U.contrast(C.text, candidate) >= U.READABLE then
        C.sel = candidate
        break
      end
    end
  end
  C.faint = U.ensure_contrast(mix(C.text, C.panel, 0.45), { C.bg, C.panel, C.button }, 3)
  C.field_text = U.ensure_contrast(C.field_text, { C.field })
  C.field_faint = U.ensure_contrast(mix(C.field_text, C.field, 0.45), { C.field }, 3)
  C.accent_text = U.ensure_contrast(C.accent_text, { C.accent })
  C.on_text = U.ensure_contrast(C.on_text, { C.on })
  C.played = U.ensure_contrast(mix(C.text, bg, 0.62), { bg }, 3)
  return bg, C.text, sign
end

-- drawing
function U.col(c, a) gfx.set(c[1], c[2], c[3], a or 1) end
function U.rect(x, y, w, h, c, a)
  U.col(c, a)
  gfx.rect(x, y, w, h, 1)
end
function U.inrect(mx, my, x, y, w, h) return mx >= x and mx < x + w and my >= y and my < y + h end
-- filled, with rounded corners (opaque colors only)
function U.rrect(x, y, w, h, radius, color)
  x, y, w, h = floor(x), floor(y), floor(w), floor(h)
  radius = min(radius, floor(w / 2), floor(h / 2))
  U.col(color)
  if radius < 1 then
    gfx.rect(x, y, w, h, 1)
    return
  end
  gfx.rect(x + radius, y, w - 2 * radius, h, 1)
  gfx.rect(x, y + radius, radius, h - 2 * radius, 1)
  gfx.rect(x + w - radius, y + radius, radius, h - 2 * radius, 1)
  local inset_radius = radius - 0.5
  gfx.circle(x + inset_radius, y + inset_radius, inset_radius, 1, 1)
  gfx.circle(x + w - 1 - inset_radius, y + inset_radius, inset_radius, 1, 1)
  gfx.circle(x + inset_radius, y + h - 1 - inset_radius, inset_radius, 1, 1)
  gfx.circle(x + w - 1 - inset_radius, y + h - 1 - inset_radius, inset_radius, 1, 1)
end
function U.rframe(x, y, w, h, radius, c)
  U.col(c)
  gfx.roundrect(floor(x), floor(y), floor(w) - 1, floor(h) - 1, radius, 1)
end
-- One segment of a button group (buttons that belong together, joined): rounded only on the group's
-- outer ends -- first: its left side (vertical: its top), last: its right side (bottom)
function U.seg_fill(x, y, w, h, radius, first, last, color, vertical)
  if not (first or last) then
    U.rect(x, y, w, h, color)
    return
  end
  U.rrect(x, y, w, h, radius, color)
  if vertical then
    if not last then U.rect(x, y + h - radius, w, radius, color) end
    if not first then U.rect(x, y, w, radius, color) end
  else
    if not last then U.rect(x + w - radius, y, radius, h, color) end
    if not first then U.rect(x, y, radius, h, color) end
  end
end
-- the menu icon (three lines: fonts don't all have "≡"), centered in x, y, w, h; px: the tool's scaling
function U.menu_icon(x, y, w, h, color, px)
  local line_width, cx, cy = px(12), floor(x + w / 2), floor(y + h / 2)
  local thickness = math.max(1, px(1.5))
  for i = -1, 1 do U.rect(cx - floor(line_width / 2), cy + i * px(4) - floor(thickness / 2), line_width, thickness, color) end
end

-- s cut to w pixels with an ellipsis (the current font); cached, as measuring is slow
local fits, nfits = {}, 0
function U.fit(text, w)
  if w <= 0 then return "" end
  if gfx.measurestr(text) <= w then return text end
  local key = gfx.getfont() .. "\0" .. w .. "\0" .. text
  if fits[key] then return fits[key] end
  local truncated = text
  while #truncated > 0 and gfx.measurestr(truncated .. "…") > w do
    local last_start = utf8.offset(truncated, -1)
    truncated = last_start and truncated:sub(1, last_start - 1) or truncated:sub(1, -2)
  end
  truncated = truncated .. "…"
  if nfits > 3000 then fits, nfits = {}, 0 end
  fits[key], nfits = truncated, nfits + 1
  return truncated
end
-- (fonts changed size: the cut texts are measured again)
function U.fit_reset() fits, nfits = {}, 0 end
-- `flags`: gfx.drawstr's (4 = vertically centered, 1 = centered, 2 = right)
function U.text(label, x, y, w, h, color, flags, font)
  gfx.setfont(font or 1)
  U.col(color)
  gfx.x, gfx.y = x, y
  gfx.drawstr(U.fit(label, w), flags or 4, x + w, y + h)
end

-- Waveforms, drawn smooth: a band of n columns, column i at xs[i] (xs a number: xs + i - 1) covering the
-- samples hi[i] .. lo[i] (drawn at mid - v * half; nil: no column there). Each column reaches the one
-- before it (a few samples a pixel read as one line, not dashes) and is at least a pixel tall (silence: a
-- line). Its end pixels are drawn by how much of them it covers where steps would show -- a short column,
-- an edge rising less than a pixel from the column before; elsewhere (dense, loud audio; a level edge) a
-- rounded end looks the same and costs one draw, not three. An end pixel almost empty or almost full is
-- rounded too (within 15 % of its brightness). One call a band, its state in locals: a column costs little
-- more than the one rectangle it used to be (a frame of 300 events drew 0.7 ms slower column by column).
local grect = gfx.rect
function U.wave_band(xs, hi, lo, n, mid, half, y0, y1)
  local alpha = gfx.a
  local step = type(xs) == "number"
  local prev_top, prev_bottom
  for i = 1, n do
    local high = hi[i]
    if not high then
      prev_top = nil
    else
      local top, bot = mid - high * half, mid - lo[i] * half
      if bot < top then top, bot = bot, top end
      local top_jump, bottom_jump = 0, 0
      local raw_top, raw_bottom = top, bot
      if prev_top then
        top_jump, bottom_jump = abs(top - prev_top), abs(bot - prev_bottom)
        if bot < prev_top then bot = prev_top elseif top > prev_bottom then top = prev_bottom end
      end
      prev_top, prev_bottom = raw_top, raw_bottom
      if bot - top < 1 then
        local center = (top + bot) * 0.5
        top, bot = center - 0.5, center + 0.5
      end
      if top < y0 then top = y0 end
      if bot > y1 then bot = y1 end
      if bot > top then
        local x = step and xs + i - 1 or xs[i]
        local top_row, bottom_row = floor(top), floor(bot)
        if top_row == bottom_row then
          gfx.a = alpha * (bot - top)
          grect(x, top_row, 1, 1, 1)
          gfx.a = alpha
        else
          local short = bot - top < 6
          local solid_first, solid_end = top_row, bottom_row                  -- the solid rows: s0 .. s1 - 1
          local top_cover, bottom_cover = top_row + 1 - top, bot - bottom_row  -- how much of the end pixels it covers
          if top_cover > 0.15 and top_cover < 0.85 and (short or (top_jump > 0.1 and top_jump < 1)) then
            gfx.a = alpha * top_cover
            grect(x, top_row, 1, 1, 1)
            gfx.a = alpha
            solid_first = top_row + 1
          elseif top_cover < 0.5 then solid_first = top_row + 1 end
          if bottom_cover > 0.15 and bottom_cover < 0.85 and (short or (bottom_jump > 0.1 and bottom_jump < 1)) then
            gfx.a = alpha * bottom_cover
            grect(x, bottom_row, 1, 1, 1)
            gfx.a = alpha
          elseif bottom_cover >= 0.5 then solid_end = bottom_row + 1 end
          if solid_end > solid_first then grect(x, solid_first, 1, solid_end - solid_first, 1) end
        end
      end
    end
  end
end
-- the middle line of a waveform band y..y+h: on a pixel's middle, so silence is one crisp line
function U.wave_mid(y, h) return floor(y + h / 2) + 0.5 end

-- A file's peaks (pk.hi / pk.lo: each column's highest and lowest, -1..1) over w pixels: the part a..b
-- (0..1) of the file, the amplitude times amp, a column a pixel; zoomed in past a column a pixel (the
-- columns are the samples by then), a line through them.
function U.draw_peaks(peaks, a, b, amp, x, y, w, h)
  local hi, lo = peaks.hi, peaks.lo
  local n = hi and #hi or 0
  if n == 0 or w < 1 or b <= a then return end
  local mid, half = U.wave_mid(y, h), h / 2 * amp
  local span = b - a
  if n * span / w < 1 then
    local function cx(i) return x + ((i - 0.5) / n - a) / span * w end
    local last_x, last_y
    for i = math.max(1, floor(a * n)), math.min(n, floor(b * n) + 2) do
      local px_ = cx(i)
      local py = math.max(y, math.min(y + h - 1, mid - (hi[i] + lo[i]) / 2 * half))
      if last_x and px_ > x and last_x < x + w then
        local from_x, from_y, to_x, to_y = last_x, last_y, px_, py
        if from_x < x then
          from_y = from_y + (to_y - from_y) * (x - from_x) / (to_x - from_x)
          from_x = x
        end
        if to_x > x + w then
          to_y = from_y + (to_y - from_y) * (x + w - from_x) / (to_x - from_x)
          to_x = x + w
        end
        gfx.line(from_x, from_y, to_x, to_y, 1)
      end
      last_x, last_y = px_, py
    end
    return
  end
  local highs, lows = {}, {}
  local cols = floor(w)
  for k = 0, cols - 1 do
    local first_peak, end_peak = (a + span * k / w) * n, (a + span * (k + 1) / w) * n
    local high, low = -2, 2
    for i = math.max(1, floor(first_peak) + 1), math.min(n, math.ceil(end_peak)) do
      if hi[i] > high then high = hi[i] end
      if lo[i] < low then low = lo[i] end
    end
    if high > -2 then highs[k + 1], lows[k + 1] = high, low end
  end
  U.wave_band(x, highs, lows, cols, mid, half, y, y + h)
end

-- A held pointer's movement (value drags: the cursor hidden and put back where the drag began, c.ax / c.ay,
-- every frame); dx, dy since the last call. A warp the window system refuses (XWayland can, now and then)
-- leaves the pointer where it is: that frame's movement is counted from there and the next frame warps
-- again -- one refusal mustn't lose the hold for the rest of the drag (the hidden pointer would run into
-- the screen's edge and stop). warp false: the movement alone.
function U.hold_delta(hold, warp)
  local mx, my = r.GetMousePosition()
  local dx, dy = mx - (hold.fx or hold.ax), my - (hold.fy or hold.ay)
  if warp and (mx ~= hold.ax or my ~= hold.ay) then
    r.JS_Mouse_SetPosition(hold.ax, hold.ay)
    hold.fx, hold.fy = r.GetMousePosition()
  else
    hold.fx, hold.fy = mx, my
  end
  return dx, dy
end

-- The mouse into M from gfx (cap: gfx.mouse_cap, or what a tool makes of it): position and movement,
-- presses and releases, the modifiers, a double-click, the wheels. Double-clicks are timed on a click
-- clock that counts at most 60 ms a frame: a frame stalled by a plug-in window opening (or REAPER) must
-- not use up the 0.45 s between the two clicks.
function U.read_mouse(mouse, cap)
  local left, right, middle = cap & 1 == 1, cap & 2 == 2, cap & 64 == 64
  mouse.mpress, mouse.mb = middle and not mouse.mb, middle
  mouse.dx, mouse.dy = gfx.mouse_x - mouse.x, gfx.mouse_y - mouse.y
  mouse.x, mouse.y = gfx.mouse_x, gfx.mouse_y
  mouse.lpress, mouse.lrel = left and not mouse.lb, mouse.lb and not left
  mouse.rpress, mouse.rrel = right and not mouse.rb, mouse.rb and not right
  mouse.lb, mouse.rb = left, right
  mouse.ctrl, mouse.shift, mouse.alt = cap & 4 ~= 0, cap & 8 ~= 0, cap & 16 ~= 0
  -- The keyboard's own modifiers too (js_ReaScriptAPI), every frame: on Linux gfx often leaves Alt out
  -- of mouse_cap altogether and brings Ctrl / Shift a moment late, so Alt+click, Alt+drag and
  -- Ctrl+Alt+drag on an envelope never arrived in the Audio Editor (the Piano Roll and the Chain read
  -- the keyboard themselves). Every tool reading the mouse through here gets it.
  if r.JS_Mouse_GetState then
    local k = r.JS_Mouse_GetState(28) or 0
    mouse.ctrl, mouse.shift, mouse.alt = mouse.ctrl or k & 4 ~= 0, mouse.shift or k & 8 ~= 0, mouse.alt or k & 16 ~= 0
  end
  mouse.dbl = false
  local now = r.time_precise()
  mouse.clock = (mouse.clock or 0) + min(now - (mouse.clock_t or now), 0.06)
  mouse.clock_t = now
  if mouse.lpress then
    local click_time = mouse.clock
    mouse.dbl = mouse.last_click > 0 and click_time - mouse.last_click < 0.45 and abs(mouse.x - mouse.lcx) < 5 and abs(mouse.y - mouse.lcy) < 5
    mouse.last_click = mouse.dbl and 0 or click_time
    mouse.lcx, mouse.lcy = mouse.x, mouse.y
  end
  mouse.wheel, mouse.hwheel = gfx.mouse_wheel, gfx.mouse_hwheel
  gfx.mouse_wheel, gfx.mouse_hwheel = 0, 0
end

---------------------------------------------------------------------------
-- Sharing REAPER's UI thread
--
-- Every MXS window runs on the one thread that also draws REAPER's arrange view and its playhead, and
-- with reaper_60hz that thread ticks up to 240 times a second. Whatever a script does in a tick, the
-- arrange view waits for. Two rules keep the thread free:
--   * U.quiet_tick: a tick without input (mouse, wheel, key), less than 1/60 s after the last full one,
--     does nothing. (REAPER by itself ticks scripts 30 times a second: nothing here needs more than 60.)
--   * U.frame_turn / U.frame_done: the frames nobody asked for by hand (playback, meters) take turns
--     between the MXS scripts: one at a time, a gap after each for REAPER's own drawing, and the script
--     that has waited longest first. A click, drag or key is never made to wait.
---------------------------------------------------------------------------

U.TICK = 1 / 60 - 0.002
-- (the tests run frames back to back and count them: there every tick is a full one, unless one asks)
U.quiet_ticks = os.getenv("FXT_RES") == nil
local quiet = {}
-- true: nothing to do this tick (the script only schedules its next one). char: this tick's gfx.getchar();
-- awake: the script is in the middle of something (a drag, a menu, a job it works on a step a tick).
function U.quiet_tick(char, awake)
  local now = r.time_precise()
  local x, y, cap = gfx.mouse_x, gfx.mouse_y, gfx.mouse_cap
  local out = x < 0 or y < 0 or x >= gfx.w or y >= gfx.h
  if U.quiet_ticks and not awake and char == 0 and cap & 67 == 0 and cap == quiet.cap and gfx.mouse_wheel == 0 and gfx.mouse_hwheel == 0
    and ((out and quiet.out) or (x == quiet.x and y == quiet.y)) and now - (quiet.t or 0) < U.TICK then
    -- (gfx reads the mouse in gfx.update: kept fresh while it is over the window, so a click or a move
    -- there is seen on the next tick; elsewhere the next full tick is soon enough)
    if not out then gfx.update() end
    return true
  end
  quiet.x, quiet.y, quiet.cap, quiet.out, quiet.t = x, y, cap, out, now
  return false
end

U.FRAME_GAP = 0.003                -- seconds left to REAPER after any script's frame
U.FRAME_WAIT = 0.1                 -- a script that has waited this long draws anyway
U.FRAME_SCRIPTS = { "chain", "browser", "pianoroll", "audioeditor" }
local turn = {}
-- May the script `name` draw a frame nobody asked for by hand now? (false: it asks again next tick)
function U.frame_turn(name, now)
  turn.since = turn.since or now
  local ok = now - turn.since > U.FRAME_WAIT
  if not ok then
    ok = now - (tonumber(r.GetExtState("MXS_frame", "t")) or 0) >= U.FRAME_GAP
    if ok then
      for _, other in ipairs(U.FRAME_SCRIPTS) do
        if other ~= name then
          -- (a script that stopped while waiting leaves its entry behind: ignored once it is old)
          local since = tonumber(r.GetExtState("MXS_frame", other))
          if since and since < turn.since and now - since < 0.25 then ok = false break end
        end
      end
    end
  end
  if not ok and not turn.posted then
    turn.posted = true
    r.SetExtState("MXS_frame", name, tostring(turn.since), false)
  end
  return ok
end
-- after every frame drawn, asked for by hand or not: the others leave the gap after it
function U.frame_done(name)
  r.SetExtState("MXS_frame", "t", tostring(r.time_precise()), false)
  if turn.posted then r.DeleteExtState("MXS_frame", name, false) end
  turn.since, turn.posted = nil, nil
end
-- no frame wanted any more (playback stopped, the meters fell silent): not waiting
function U.frame_idle(name)
  if turn.posted then r.DeleteExtState("MXS_frame", name, false) end
  turn.since, turn.posted = nil, nil
end

-- a closed hand (REAPER's hand-scroll), the cursor while panning
U.GRAB_ROWS = {
  "................",
  "................",
  "................",
  ".....XX.XX.XX...",
  "....XooXooXooXX.",
  "....XooooooooXoX",
  ".....XoooooooooX",
  "....XXoooooooooX",
  "...XoXoooooooooX",
  "...XooooooooooX.",
  "....XoooooooooX.",
  ".....XooooooooX.",
  "......XooooooX..",
  ".......XooooooX.",
  ".......XooooooX.",
  ".......XXXXXXXX.",
}

-- A cursor of our own: rows of a 16x16 drawing (X black, o white, . or nothing clear; no rows: an
-- invisible one), hot spot hx, hy. Written once to Data/<name> as a 32x32 .cur, then loaded through
-- js_ReaScriptAPI; nil without it.
function U.cursor(name, rows, hot_x, hot_y)
  if not r.APIExists("JS_Mouse_LoadCursorFromFile") then return nil end
  local dir = r.GetResourcePath() .. "/Data"
  r.RecursiveCreateDirectory(dir, 0)
  local path = dir .. "/" .. name
  local file = io.open(path, "rb")
  if file then file:close() else
    -- 32x32 monochrome, rows bottom-up: the XOR mask (white), then the AND mask (clear)
    local xor_rows, and_rows = {}, {}
    for y = 31, 0, -1 do
      local row = rows[y + 1] or ""
      local xor_bytes, and_bytes = {}, {}
      for byte = 0, 3 do
        local xor_byte, and_byte = 0, 0
        for bit = 0, 7 do
          local ch = row:sub(byte * 8 + bit + 1, byte * 8 + bit + 1)
          local mask = 1 << (7 - bit)
          if ch == "." or ch == "" then and_byte = and_byte | mask elseif ch == "o" then xor_byte = xor_byte | mask end
        end
        xor_bytes[byte + 1], and_bytes[byte + 1] = string.char(xor_byte), string.char(and_byte)
      end
      xor_rows[#xor_rows + 1], and_rows[#and_rows + 1] = table.concat(xor_bytes), table.concat(and_bytes)
    end
    file = io.open(path, "wb")
    if not file then return nil end
    file:write(string.pack("<I2I2I2", 0, 2, 1))                            -- ICONDIR (cursor)
    file:write(string.pack("<BBBBI2I2I4I4", 32, 32, 0, 0, hot_x, hot_y, 304, 22))  -- entry, hot spot
    file:write(string.pack("<I4i4i4I2I2I4I4i4i4I4I4", 40, 32, 64, 1, 1, 0, 256, 0, 0, 0, 0))
    file:write(string.pack("<I4I4", 0, 0xFFFFFF))                           -- palette: black, white
    file:write(table.concat(xor_rows))
    file:write(table.concat(and_rows))
    file:close()
  end
  return r.JS_Mouse_LoadCursorFromFile(path) or nil
end

-- Menus: items ({ label, fn, checked =, disabled =, sub = { items } }, or "-") as gfx.showmenu's string, and
-- their functions in the order of its choices
function U.menu_string(items)
  local fns, n = {}, 0
  local function build(list)
    local parts = {}
    for i, item in ipairs(list) do
      if item == "-" then
        parts[#parts + 1] = ""
      elseif item.sub then
        parts[#parts + 1] = ">" .. item[1] .. "|" .. build(item.sub)
      else
        n = n + 1
        fns[n] = item[2]
        parts[#parts + 1] = (item.disabled and "#" or "") .. (item.checked and "!" or "") .. item[1]
      end
      if i == #list and list ~= items then parts[#parts] = "<" .. parts[#parts] end
    end
    return table.concat(parts, "|")
  end
  return build(items), fns
end
-- a dropdown's menu (`at`: the dropdown, x y w h) opens from the dropdown: under it, its left edge with the
-- dropdown's, or above it when the screen has no room below (the size estimated, about 19 px a row)
function U.menu_place(str, anchor)
  gfx.x, gfx.y = anchor.x, anchor.y + anchor.h
  local os_name = r.GetOS()
  if os_name:match("OSX") or os_name:match("mac") then return end
  local rows, seps, depth = 0, 0, 0
  for tok in (str .. "|"):gmatch("(.-)|") do
    local closes = #tok:match("^<*")
    local rest = tok:sub(closes + 1):gsub("^[#!]+", "")
    if depth == 0 then
      if tok == "" then seps = seps + 1 else rows = rows + 1 end
    end
    depth = math.max(0, depth + (rest:sub(1, 1) == ">" and 1 or 0) - closes)
  end
  local menu_height = rows * 19 + seps * 8 + 8
  local sx, by_ = gfx.clienttoscreen(anchor.x, anchor.y + anchor.h)
  local _, ty_ = gfx.clienttoscreen(anchor.x, anchor.y)
  local _, view_top, _, view_bottom = r.my_getViewport(0, 0, 0, 0, sx, by_, sx + 1, by_ + 1, true)
  if view_bottom and by_ + menu_height > view_bottom and ty_ - menu_height >= view_top then
    local _, cy = gfx.screentoclient(sx, ty_ - menu_height)
    gfx.y = cy
  end
end

-- A still: the frame as far as it is drawn when keep() is called, before the one thing that moves by itself
-- (a playhead). While nothing else changes, a frame is the still put back and that one thing drawn on it
-- again: a fraction of the cost of drawing everything, so the playhead can move as often as the screen shows.
U.STILL_BUF = 1022
U.LIST_BUF = 1021      -- (the Browser's list while it is scrolled by the pixel)
U.Still = { w = 0, h = 0, valid = false }
function U.Still.keep()
  local still = U.Still
  local w, h = gfx.w, gfx.h
  if w <= 0 or h <= 0 then
    still.valid = false
    return
  end
  if w ~= still.w or h ~= still.h then
    gfx.setimgdim(U.STILL_BUF, w, h)
    still.w, still.h = w, h
  end
  local dest, alpha, mode = gfx.dest, gfx.a, gfx.mode
  gfx.dest, gfx.a, gfx.mode = U.STILL_BUF, 1, 0
  gfx.blit(-1, 1, 0, 0, 0, w, h, 0, 0, w, h)
  gfx.dest, gfx.a, gfx.mode = dest, alpha, mode
  still.valid = true
end
function U.Still.drop() U.Still.valid = false end
-- there is one, of the window as large as it is now
function U.Still.ok() return U.Still.valid and gfx.w == U.Still.w and gfx.h == U.Still.h end
-- put back: all of it, or only the rectangle given (where the moving thing was drawn: the window still shows
-- the rest of the last frame)
function U.Still.put(x, y, w, h)
  local still = U.Still
  if not U.Still.ok() then return false end
  if x then
    local x1, y1 = math.min(still.w, math.ceil(x + w)), math.min(still.h, math.ceil(y + h))
    x, y = math.max(0, math.floor(x)), math.max(0, math.floor(y))
    w, h = x1 - x, y1 - y
    if w <= 0 or h <= 0 then return true end
  else
    x, y, w, h = 0, 0, still.w, still.h
  end
  local dest, alpha, mode = gfx.dest, gfx.a, gfx.mode
  gfx.dest, gfx.a, gfx.mode = -1, 1, 0
  gfx.blit(U.STILL_BUF, 1, 0, x, y, w, h, x, y, w, h)
  gfx.dest, gfx.a, gfx.mode = dest, alpha, mode
  return true
end

-- The track whose band holds a screen point, in the arrange view or the track panel beside it, from REAPER's
-- own track positions (the band is the track's and its envelope lanes'). SWS's mouse context
-- (BR_GetMouseCursorContext_Track) counts the tracks a collapsed folder hides as if they were open: below
-- such a folder it named a track as many tracks further up, and a sample dragged there was shown and dropped
-- on that one. -> the track; false, "below" under the last track (or with none); nil above the first (the
-- master's place) or without js_ReaScriptAPI
function U.arrange_track(sx, sy)
  if not r.APIExists("JS_Window_ScreenToClient") then return nil end
  local view = r.JS_Window_FindChildByID(r.GetMainHwnd(), 1000)
  if not view then return nil end
  local _, y = r.JS_Window_ScreenToClient(view, sx, sy)
  local bottom
  for i = 0, r.CountTracks(0) - 1 do
    local track = r.GetTrack(0, i)
    local h = r.GetMediaTrackInfo_Value(track, "I_WNDH")
    if h > 0 and r.IsTrackVisible(track, false) then
      local top = r.GetMediaTrackInfo_Value(track, "I_TCPY")
      if y >= top and y < top + h then return track end
      bottom = top + h
    end
  end
  if not bottom or y >= bottom then return false, "below" end
  return nil
end

-- Where the project plays, smoothly. REAPER's own play position moves one audio block at a time (5.3 ms at
-- 256 samples) and stands still in between, so a playhead drawn from it on a 144 Hz screen moves one step in
-- some frames and two in others. Here the position is the last block's plus the time since: each new block
-- gives "position minus clock", seen a little late, so the largest of the last half second is the true one;
-- the estimate follows it gently and jumps only when playback does (a seek, a loop). It never runs ahead
-- of what REAPER reports by more than a block. Stopped, or in the tests (their clock is not the project's),
-- it is REAPER's position.
U.Play = { samples = {} }
function U.play_pos(now)
  local P = U.Play
  local pos = r.GetPlayPosition()
  if r.GetPlayState() & 1 == 0 or U.TESTING then
    P.offset, P.shown = nil, nil
    return pos
  end
  now = now or r.time_precise()
  local rate = r.Master_GetPlayRate(0)
  if rate ~= P.rate then P.offset, P.rate = nil, rate end
  -- (just started, or at another rate: from REAPER's position as it is now)
  if not P.offset then P.offset, P.target, P.samples, P.t = pos - rate * now, nil, {}, now end
  if pos ~= P.last then
    local sample = pos - rate * now
    -- (how far a block moves the position: the most the estimate may lead by)
    local step = P.last and pos - P.last or 0
    if step > 0 and step < 0.1 then P.block = P.block and P.block + (step - P.block) * 0.2 or step end
    P.last = pos
    if not P.offset or math.abs(sample - P.offset) > 0.05 then
      P.offset, P.samples = sample, {}
    end
    local list = P.samples
    list[#list + 1] = { now, sample }
    while list[1] and now - list[1][1] > 0.5 do table.remove(list, 1) end
    local best = sample
    for _, q in ipairs(list) do if q[2] > best then best = q[2] end end
    P.target = best
  end
  -- towards the target: up quickly (a block seen late pulled it down), down slowly
  local dt = math.min(0.05, math.max(0, now - (P.t or now)))
  P.t = now
  local diff = (P.target or P.offset) - P.offset
  local most = dt * (diff > 0 and 0.03 or 0.003)
  P.offset = P.offset + math.max(-most, math.min(most, diff))
  -- (the lead is only a stop for a position that stands still, an audio dropout; and no step backwards
  -- that playback did not make itself)
  local lead = math.max(P.block or 0.006, 0.012) + 0.002
  local smooth = math.max(pos, math.min(pos + lead, P.offset + rate * now))
  if P.shown and smooth < P.shown and P.shown - smooth < 0.05 and rate > 0 then smooth = P.shown end
  P.shown = smooth
  return smooth
end
U.TESTING = os.getenv("FXT_RES") ~= nil

-- A frame that drew only a few small parts (a playhead's strip, the level meters): with reaper_60hz on Linux
-- only those parts are copied to the screen, not the whole window, when they are named right before
-- gfx.update. rects: a list of { x, y, w, h }. Without the extension this does nothing.
function U.paint_only(rects)
  local hint = r.R60_PaintOnly
  if not hint or #rects > 12 then return end
  local w, h = gfx.w, gfx.h
  for _, q in ipairs(rects) do
    hint(w, h, math.floor(q[1]), math.floor(q[2]), math.ceil(q[3]) + 1, math.ceil(q[4]) + 1)
  end
end

-- A native input dialog interrupts the draw pass it is opened in, and the window shows that unfinished
-- frame behind it. The last complete frame is kept (capture, after a frame is drawn) and put back first.
U.Modal = { w = 0, h = 0, valid = false }
function U.Modal.capture()
  local modal = U.Modal
  local w, h = gfx.w, gfx.h
  if w <= 0 or h <= 0 then return end
  if w ~= modal.w or h ~= modal.h then
    gfx.setimgdim(0, w, h)
    modal.w, modal.h = w, h
  end
  local dest, alpha, mode = gfx.dest, gfx.a, gfx.mode
  gfx.dest, gfx.a, gfx.mode = 0, 1, 0
  gfx.blit(-1, 1, 0, 0, 0, w, h, 0, 0, w, h)
  gfx.dest, gfx.a, gfx.mode = dest, alpha, mode
  modal.valid = true
end
function U.Modal.before_dialog()
  local modal = U.Modal
  if not modal.valid or gfx.w ~= modal.w or gfx.h ~= modal.h then return end
  local dest, alpha, mode = gfx.dest, gfx.a, gfx.mode
  gfx.dest, gfx.a, gfx.mode = -1, 1, 0
  gfx.blit(0, 1, 0, 0, 0, modal.w, modal.h, 0, 0, modal.w, modal.h)
  gfx.dest, gfx.a, gfx.mode = dest, alpha, mode
  gfx.update()
end
function U.Modal.inputs(...)
  U.Modal.before_dialog()
  return r.GetUserInputs(...)
end

-- The Rack's device scripts (MXS Chain devices/_api.lua beside the script), loaded; without them a
-- stand-in with none
function U.device_api(script_dir)
  local chunk = loadfile(script_dir .. "/MXS Chain devices/_api.lua")
  if chunk then
    local ok, api = pcall(chunk)
    if ok and type(api) == "table" then return api.load(script_dir, r) end
  end
  return { devices = {}, by_desc = {}, list = function() return {} end, install = function() end, errors = {} }
end

-- REAPER's UI-refresh lock and its undo blocks are counted: PreventUIRefresh(1) needs its (-1) and
-- Undo_BeginBlock its Undo_EndBlock, or the arrange stops redrawing and every later edit lands in one
-- undo point, until REAPER is restarted. An error between the two halves leaves exactly that behind. So
-- the calls a script makes are counted here, and where an error is caught the script gives back what is
-- still held: U.release(), or back to the levels U.held() gave before the part that failed.
local locks, blocks = 0, 0
do
  local prevent = r.PreventUIRefresh
  r.PreventUIRefresh = function(count)
    locks = locks + count
    return prevent(count)
  end
  for _, name in ipairs({ "Undo_BeginBlock", "Undo_BeginBlock2" }) do
    local begin = r[name]
    r[name] = function(...)
      blocks = blocks + 1
      return begin(...)
    end
  end
  for _, name in ipairs({ "Undo_EndBlock", "Undo_EndBlock2" }) do
    local finish = r[name]
    r[name] = function(...)
      if blocks > 0 then blocks = blocks - 1 end
      return finish(...)
    end
  end
end
function U.held() return locks, blocks end
function U.release(to_locks, to_blocks)
  to_locks, to_blocks = to_locks or 0, to_blocks or 0
  if locks > to_locks then r.PreventUIRefresh(to_locks - locks) end
  while blocks > to_blocks do r.Undo_EndBlock("Interrupted edit", -1) end
end

-- The lines of a state chunk, and what a line does to the block depth: 1 opens a block ("<VST ..."),
-- -1 closes one (">"), 0 neither. REAPER reads a chunk line by line the same way.
local function chunk_lines(text)
  local lines = {}
  for line in (text .. "\n"):gmatch("(.-)\r?\n") do lines[#lines + 1] = line end
  return lines
end
local function block_step(line)
  local trimmed = line:match("^%s*(.-)%s*$")
  if trimmed:sub(1, 1) == "<" then return 1, trimmed end
  return trimmed == ">" and -1 or 0, trimmed
end

-- Whether a state chunk is one whole block of a kind ("TRACK"): it opens with it, and the line that
-- closes it is its last. One cut short, or one that goes on after its end, is not.
function U.chunk_whole(text, kind)
  local lines = chunk_lines((text:gsub("%s+$", "")))
  local first = lines[1] and lines[1]:match("^%s*<(%S+)")
  if first ~= kind then return false end
  local depth = 0
  for i, line in ipairs(lines) do
    depth = depth + block_step(line)
    if depth < 0 or (depth == 0 and i < #lines) then return false end
  end
  return depth == 0
end

-- A track's state chunk with the text of an FX chain file (an .RfxChain) added at the end of the track's
-- own FX chain, which is made when the track has none; nil and why when it can't be.
--
-- The file is someone else's data and goes into the middle of the track's state, so it has to stay inside
-- the FX chain: every block it opens it must close, and it must close none it did not open. A file cut
-- short, or one written to close the chain early, would otherwise take the rest of the track with it
-- (its items) or put anything at all on it.
function U.chunk_add_fx(chunk, text)
  text = text:gsub("%s+$", "")
  local depth, blocks = 0, 0
  for _, line in ipairs(chunk_lines(text)) do
    local step = block_step(line)
    depth = depth + step
    if step == 1 then blocks = blocks + 1 end
    if depth < 0 then return nil, "The FX chain file is damaged (it ends a block it did not begin)." end
  end
  if depth ~= 0 then return nil, "The FX chain file is damaged (it is cut short)." end
  if blocks == 0 then return nil, "The FX chain file has no FX in it." end

  -- the track's own <FXCHAIN (not its input FX, <FXCHAIN_REC); else where one belongs: before the input FX
  -- and the items
  local lines = chunk_lines(chunk)
  local in_chain, chain_end, before, track_end
  depth = 0
  for i, line in ipairs(lines) do
    local step, trimmed = block_step(line)
    if step == 1 then
      depth = depth + 1
      if depth == 2 and trimmed == "<FXCHAIN" and not chain_end then in_chain = true end
      if depth == 2 and not before and (trimmed:match("^<FXCHAIN_REC") or trimmed:match("^<ITEM")) then before = i end
    elseif step == -1 then
      if depth == 2 and in_chain and not chain_end then chain_end = i end
      if depth == 1 then track_end = i end
      depth = depth - 1
    end
  end
  if depth ~= 0 or not track_end then return nil, "Unexpected track data: the FX chain was not inserted." end
  if chain_end then
    table.insert(lines, chain_end, text)
  else
    table.insert(lines, before or track_end, "<FXCHAIN\nSHOW 0\nLASTSEL 0\nDOCKED 0\n" .. text .. "\n>")
  end
  return table.concat(lines, "\n")
end

-- `content` saved as `path`, whole or not at all: written beside it first, and put in its place only once
-- that is written and closed. A full disk, or a folder that can't be written to, leaves the file that was
-- there as it was (a preset saved over, a list). false and why when it could not be saved.
function U.save(path, content)
  local tmp, old = path .. ".mxs-tmp", path .. ".mxs-old"
  local file, err = io.open(tmp, "wb")
  if not file then return false, err end
  local ok, werr = file:write(content)
  local closed, cerr = file:close()
  if not ok or not closed then
    os.remove(tmp)
    return false, werr or cerr
  end
  if os.rename(tmp, path) then return true end
  -- (Windows does not rename onto a file that is there: that one is moved aside first, and back if this fails)
  os.remove(old)
  local moved = os.rename(path, old)
  local done, rerr = os.rename(tmp, path)
  if done then
    os.remove(old)
    return true
  end
  if moved then os.rename(old, path) end
  os.remove(tmp)
  return false, rerr
end

-- `content` written to `path` unless it is there already (a JSFX installed at every start); false: not written
function U.write(path, content)
  local file = io.open(path, "rb")
  local old = file and file:read("a")
  if file then file:close() end
  if old == content then return true end
  file = io.open(path, "wb")
  if not file then return false end
  file:write(content)
  file:close()
  return true
end

-- The Rack's lists the Browser edits too ("|"-joined, in its section): read again whenever they changed.
-- Items and a set of them; changed items are written back with rack_list_save.
local lists = {}
function U.rack_list(key)
  local raw = r.GetExtState("FXDeviceRack", key) or ""
  local list = lists[key]
  if not list or list.raw ~= raw then
    list = { raw = raw, items = {}, set = {} }
    for v in raw:gmatch("[^|]+") do
      list.items[#list.items + 1] = v
      list.set[v] = true
    end
    lists[key] = list
  end
  return list.items, list.set
end
function U.rack_list_save(key, items)
  lists[key] = nil
  r.SetExtState("FXDeviceRack", key, table.concat(items, "|"), true)
end

-- Plug-ins whose window never opens when they are added, by name without its "VST3:" prefix. An entry
-- matches the whole name or a part of it ("Synth" matches "Synth 7 (Vendor)").
function U.plugin_name(full) return (full:gsub("^%u%w*:%s*", "")) end
-- does a REAPER window have the keyboard focus? Under Xwayland another program's (Wayland) window is
-- invisible to REAPER, so hover tooltips showed over it, and over a minimized REAPER; with no REAPER
-- window focused the foreground window is nil
function U.reaper_focused()
  if not reaper.APIExists("JS_Window_GetForeground") then return true end
  return reaper.JS_Window_GetForeground() ~= nil
end
function U.nowin(full)
  local k = U.plugin_name(full):lower()
  for _, n in ipairs(U.rack_list("no_window")) do
    if k == n:lower() or k:find(n:lower(), 1, true) then return true end
  end
  return false
end
function U.nowin_toggle(full)
  local list, name = U.rack_list("no_window"), U.plugin_name(full)
  local k, found = name:lower(), false
  for i = #list, 1, -1 do
    if list[i]:lower() == k then
      table.remove(list, i)
      found = true
    end
  end
  if not found then list[#list + 1] = name end
  U.rack_list_save("no_window", list)
end

-- Plug-in windows already moved into place once (oldest first; the oldest are dropped past 400).
function U.mark_placed(guid)
  local list, set = U.rack_list("placed_windows")
  if set[guid] then return end
  list[#list + 1] = guid
  while #list > 400 do table.remove(list, 1) end
  U.rack_list_save("placed_windows", list)
end

-- "Center a plug-in window the first time it opens": the Rack's setting, which the Browser changes too
-- (read every time, so a change in one applies in the other while both run)
function U.anchor_windows() return r.GetExtState("FXDeviceRack", "anchor_windows") ~= "0" end
function U.anchor_windows_toggle()
  r.SetExtState("FXDeviceRack", "anchor_windows", U.anchor_windows() and "0" or "1", true)
end

-- The "Plug-ins that never open their window" submenu (the Rack's and the Browser's settings); hint: the
-- last, disabled line, where else a plug-in is added to the list
function U.nowin_menu(hint)
  local menu = {}
  for i, n in ipairs(U.rack_list("no_window")) do
    menu[#menu + 1] = { "Remove \"" .. n .. "\"", function()
      local list = U.rack_list("no_window")
      table.remove(list, i)
      U.rack_list_save("no_window", list)
    end }
  end
  if #menu > 0 then menu[#menu + 1] = "-" end
  menu[#menu + 1] = { "Add a plug-in name...", function()
      local ok, v = U.Modal.inputs("Never open the window of", 1,
        "Plug-in name (or part of it):,extrawidth=200", "")
      v = ok and v:gsub("|", ""):match("^%s*(.-)%s*$")
      if v and v ~= "" then
        local list = U.rack_list("no_window")
        list[#list + 1] = v
        U.rack_list_save("no_window", list)
      end
    end }
  if #U.rack_list("no_window") > 0 then
    menu[#menu + 1] = { "Clear the list", function() U.rack_list_save("no_window", {}) end }
  end
  menu[#menu + 1] = { hint, nil, disabled = true }
  return menu
end

return U
