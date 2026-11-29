-- Clip colors: a palette for quick picks (the event menu, the Inspector) and the HSV maths
-- for the Inspector's own picker. Colors go to REAPER as its native item color.
local r = reaper

local floor = math.floor

local colors = {}

-- (bright, then deep)
colors.PALETTE = {
  { "Red", 0.90, 0.26, 0.26 }, { "Orange", 0.95, 0.55, 0.20 }, { "Yellow", 0.93, 0.82, 0.25 }, { "Lime", 0.62, 0.85, 0.27 },
  { "Green", 0.28, 0.72, 0.38 }, { "Teal", 0.20, 0.70, 0.65 }, { "Cyan", 0.30, 0.78, 0.92 }, { "Blue", 0.30, 0.52, 0.92 },
  { "Indigo", 0.45, 0.40, 0.88 }, { "Violet", 0.62, 0.38, 0.88 }, { "Magenta", 0.85, 0.36, 0.78 }, { "Pink", 0.95, 0.52, 0.66 },
  { "Brown", 0.62, 0.44, 0.30 }, { "Olive", 0.55, 0.56, 0.30 }, { "Slate", 0.42, 0.50, 0.58 }, { "Gray", 0.62, 0.62, 0.62 },
}

function colors.native(rr, gg, bb) return r.ColorToNative(floor(rr * 255 + 0.5), floor(gg * 255 + 0.5), floor(bb * 255 + 0.5)) end
function colors.rgb(native)
  local rr, gg, bb = r.ColorFromNative(native & 0xFFFFFF)
  return rr / 255, gg / 255, bb / 255
end

function colors.hsv_to_rgb(h, s, v)
  local i = floor(h * 6) % 6
  local f = h * 6 - floor(h * 6)
  local p, q, t = v * (1 - s), v * (1 - f * s), v * (1 - (1 - f) * s)
  if i == 0 then return v, t, p elseif i == 1 then return q, v, p elseif i == 2 then
    return p, v, t
  elseif i == 3 then return p, q, v elseif i == 4 then return t, p, v end
  return v, p, q
end
function colors.rgb_to_hsv(rr, gg, bb)
  local mx, mn = math.max(rr, gg, bb), math.min(rr, gg, bb)
  local delta = mx - mn
  local h = 0
  if delta > 0 then
    if mx == rr then
      h = ((gg - bb) / delta) % 6
    elseif mx == gg then
      h = (bb - rr) / delta + 2
    else
      h = (rr - gg) / delta + 4
    end
    h = h / 6
  end
  return h, mx > 0 and delta / mx or 0, mx
end

return colors
