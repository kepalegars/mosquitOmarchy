-- Fade shapes. A REAPER fade is a shape number plus a curvature ("dir", -1..1). Its
-- seven fade-shape actions (41514-41519, 41836) set both together; these are those
-- presets, plus shape 7, the equal-power shape REAPER gives a crossfade. A fade-out uses
-- the opposite curvature sign to a fade-in, as the actions do (measured: a fade-out is
-- the fade-in curve of the opposite curvature, run backwards).
local fades = {}

local abs = math.abs

fades.PRESETS = {
  { name = "Linear", shape = 0, dir = 0 },
  { name = "Slight convex", shape = 1, dir = 0 },
  { name = "Slight concave", shape = 2, dir = 1 },
  { name = "Sharp convex", shape = 3, dir = -1 },
  { name = "Sharp concave", shape = 4, dir = 1 },
  { name = "Slight S-curve", shape = 5, dir = 0 },
  { name = "Sharp S-curve", shape = 6, dir = 0 },
  { name = "Equal power", shape = 7, dir = 0 },
}

-- the preset a fade is, given its shape and the fade-in curvature; nil for another curvature
function fades.preset(shape, dir_in)
  for _, p in ipairs(fades.PRESETS) do
    if p.shape == shape and abs(p.dir - dir_in) < 1e-6 then return p end
  end
end

-- a fade-in's gain at t (0..1): REAPER's own curve for any shape and curvature, measured
-- in REAPER 7.80 from what plays. Shapes 0-4 are blends (by the curvature) of their curve
-- with a power curve -- exact; shape 1 below 0, the S-curves and equal power have no formula that fits,
-- so their measured curves (fade_table.lua) are read between, within 0.002. One curve
-- for every curvature, so a curve dragged through a preset doesn't jump to it.
local TABLE = nil
local function rows()
  if TABLE then return TABLE end
  local raw = require("fade_table")
  local function parse(sv)
    local t = {}
    for n in sv:gmatch("%d+") do t[#t + 1] = tonumber(n) / 10000 end
    return t
  end
  TABLE = { s1_neg = parse(raw.s1_neg) }
  TABLE.s1_neg.sqrt = true
  for _, shape in ipairs({ 5, 6, 7 }) do
    TABLE[shape] = {}
    for i, sv in ipairs(raw[shape]) do
      TABLE[shape][i] = parse(sv)
      TABLE[shape][i].sqrt = raw.sqrt[shape]
    end
  end
  return TABLE
end
-- a measured curve at t (65 points, read between)
local function along(curve, t)
  local x = (curve.sqrt and math.sqrt(t) or t) * 64
  local i = math.min(63, math.floor(x))
  local f = x - i
  return curve[i + 1] * (1 - f) + curve[i + 2] * f
end

function fades.gain(shape, dir_in, t)
  t = math.max(0, math.min(1, t))
  local direction = math.max(-1, math.min(1, dir_in))
  if shape == 0 or shape == 3 or shape == 4 then
    if direction >= 0 then return (1 - direction) * t + direction * t ^ 4 end
    return (1 + direction) * t - direction * (1 - (1 - t) ^ 4)
  elseif shape == 2 then
    if direction >= 0 then return (1 - direction) * t + direction * t * t end
    return (1 + direction) * t - direction * (1 - (1 - t) ^ 2)
  elseif shape == 1 then
    local base = 1 - (1 - t) ^ 2
    if direction >= 0 then return (1 - direction) * base + direction * t ^ 4 end
    return (1 + direction) * base - direction * along(rows().s1_neg, t)
  end
  local list = rows()[shape]
  if not list then return t end
  -- (between the two measured curvatures either side, 0.05 apart)
  local x = (direction + 1) * 20
  local i = math.min(39, math.floor(x))
  local f = x - i
  return along(list[i + 1], t) * (1 - f) + along(list[i + 2], t) * f
end

-- the curvature (fade-in sense) that puts the fade-in curve of `shape` at gain `want` at u
-- (0..1 along it); the end of the range when no curvature reaches it
function fades.solve(shape, want, u)
  local lo, hi = -1, 1
  local up = fades.gain(shape, 1, u) > fades.gain(shape, -1, u)
  for _ = 1, 30 do
    local mid = (lo + hi) / 2
    if (fades.gain(shape, mid, u) < want) == up then lo = mid else hi = mid end
  end
  return (lo + hi) / 2
end

return fades
