-- Velocity: a curve from the velocity played to the one sent.
-- Lowest and Range pick the velocities worked on (Clip: the others are taken to its edge; Gate: their notes
-- aren't sent; Fixed: every note at Out Hi). Drive bends the curve up or down, Comp pulls velocities to
-- the middle (or, below 0, away from it), Out Low / Out Hi scale it (Low above Hi turns it over),
-- Random adds up to that much either way. Operation: the note-on velocity, the release velocity, or both.
-- The curve is worked out here in Lua (curve) for the rack's display and in the JSFX for the notes;
-- tests compare the two.

local P = { drive = 0, comp = 1, out_hi = 2, out_low = 3, range = 4, lowest = 5, random = 6, mode = 7,
  operation = 8, last_in = 9, last_out = 10, played = 11 }

-- the velocity sent for `vin` (1..127), without Random; nil: not sent (Gate). v(p) reads raw parameter values.
local function curve(vin, v)
  local mode = math.floor(v(P.mode) + 0.5)
  local hi_, lo_ = v(P.out_hi), v(P.out_low)
  if mode == 2 then return math.floor(hi_ + 0.5) end
  local lo = v(P.lowest)
  local top = math.min(127, lo + v(P.range))
  if vin < lo or vin > top then
    if mode == 1 then return nil end
    vin = math.max(lo, math.min(top, vin))
  end
  local x = top > lo and (vin - lo) / (top - lo) or 1
  local drive_amt, comp_amt = v(P.drive) / 64, v(P.comp) / 64
  local y = x ^ (4 ^ -drive_amt)
  local t = 2 * y - 1
  local e = comp_amt >= 0 and 1 + 3 * comp_amt or 1 / (1 - 3 * comp_amt)
  y = 0.5 + 0.5 * (t < 0 and -1 or 1) * math.abs(t) ^ e
  local o = math.floor(lo_ + y * (hi_ - lo_) + 0.5)
  return math.max(1, math.min(127, o))
end

local jsfx = table.concat({
  "desc:Velocity (FXDR)",
  "//tags: MIDI velocity FX Device Rack",
  "slider1:0<-64,64,1>Drive",
  "slider2:0<-64,64,1>Comp",
  "slider3:127<1,127,1>Out Hi",
  "slider4:1<1,127,1>Out Low",
  "slider5:127<1,127,1>Range",
  "slider6:1<1,127,1>Lowest",
  "slider7:0<0,64,1>Random",
  "slider8:0<0,2,1{Clip,Gate,Fixed}>Mode",
  "slider9:0<0,2,1{Velocity,Rel. Vel,Both}>Operation",
  "slider10:0<0,127,1>-Last In",
  "slider11:0<0,127,1>-Last Out",
  "slider12:0<0,1000000,1>-Played",
  "in_pin:left input", "in_pin:right input", "out_pin:left output", "out_pin:right output",
  "@init",
  "ext_noinit = 1;",
  "GATED = 0; i = 0; loop(2048, GATED[i] = 0; i += 1);",
  "// the velocity sent for v, with Random (gate: set when the note isn't sent)",
  "function vcurve(vin) local(lo, top, x, y, t, e, o) (",
  "  gate = 0;",
  "  mode == 2 ? ( o = floor(slider3 + 0.5); ) : (",
  "    lo = slider6; top = min(127, lo + slider5);",
  "    (vin < lo || vin > top) ? ( mode == 1 ? gate = 1; vin = max(lo, min(top, vin)); );",
  "    x = top > lo ? (vin - lo) / (top - lo) : 1;",
  "    y = x ^ (4 ^ (-slider1 / 64));",
  "    t = 2 * y - 1;",
  "    e = slider2 >= 0 ? 1 + 3 * slider2 / 64 : 1 / (1 - 3 * slider2 / 64);",
  "    y = 0.5 + 0.5 * (t < 0 ? -1 : 1) * abs(t) ^ e;",
  "    o = floor(slider4 + y * (slider3 - slider4) + 0.5);",
  "  );",
  "  slider7 > 0 ? o += floor(rand(2 * slider7 + 1)) - floor(slider7 + 0.5);",
  "  max(1, min(127, o));",
  ");",
  "@slider",
  "mode = floor(slider8 + 0.5); op = floor(slider9 + 0.5);",
  "@block",
  "while (midirecv(ofs, m1, m2, m3)) (",
  "  st = m1 & 240; k = (m1 & 15) * 128 + m2;",
  "  (st == 144 && m3 > 0) ? (",
  "    op != 1 ? (",
  "      o = vcurve(m3);",
  "      gate ? GATED[k] = 1 : (",
  "        GATED[k] = 0; midisend(ofs, m1, m2, o);",
  "        slider10 = m3; slider11 = o; slider12 += 1;",
  "      );",
  "    ) : ( GATED[k] = 0; midisend(ofs, m1, m2, m3); );",
  "  ) : (st == 128 || st == 144) ? (",
  "    // a gated note's release isn't sent either",
  "    GATED[k] ? GATED[k] = 0 : (",
  "      (st == 128 && op != 0 && m3 > 0) ? ( o = vcurve(m3); midisend(ofs, m1, m2, o); ) : midisend(ofs, m1, m2, m3);",
  "    );",
  "  ) : midisend(ofs, m1, m2, m3);",
  ");",
}, "\n")

local hidden = { [P.last_in] = true, [P.last_out] = true, [P.played] = true }

return {
  id = "velocity", name = "Velocity", category = "MIDI",
  description = "Shapes the velocities played with a curve (Drive, Comp, Out Hi / Low, Range, Random).",
  hidden_params = hidden, view = "velocity",
  velocity = { params = P, curve = curve },
  jsfx = jsfx,
}
