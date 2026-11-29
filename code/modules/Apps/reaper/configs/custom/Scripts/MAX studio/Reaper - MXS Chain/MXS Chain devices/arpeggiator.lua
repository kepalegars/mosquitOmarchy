-- Arpeggiator: the notes held are played one after another at Rate, each for Note Length (stepless, a
-- share of the step). Modes as other arpeggiators have them; Repeat plays the whole chord on every step.
-- Variants play each note (or the whole pattern) again, transposed. The arpeggio starts with the first note held, free of the grid.
-- `pattern` works out a pattern mode's order in Lua as the JSFX does; tests compare the two.

local MODES = { "Up", "Down", "Up/Down", "Down/Up", "Up & Down", "Down & Up", "Converge", "Diverge",
  "Pinky Up", "Thumb Up", "Play Order", "Repeat", "Random", "Random Other", "Rand Up", "Rand Down" }
local DIVS = { "1/1", "1/2", "1/2T", "1/4", "1/4T", "1/8", "1/8T", "1/16", "1/16T", "1/32", "1/32T", "1/64" }
local BEATS = { 4, 2, 4 / 3, 1, 2 / 3, 0.5, 1 / 3, 0.25, 1 / 6, 0.125, 1 / 12, 0.0625 }
local P = { rate = 0, length = 1, mode = 2, variants = 3, var1 = 4, var2 = 5, var3 = 6, velocity = 7, order = 8 }

-- a pattern mode's notes in order, for the notes held (ascending) and as played (`played`); nil for the
-- modes that choose as they go (Repeat, the Random ones)
local function pattern(mode, held, played)
  local n, order = #held, {}
  local function add(i) order[#order + 1] = held[i] end
  if mode == 0 then
    for i = 1, n do add(i) end
  elseif mode == 1 then
    for i = n, 1, -1 do add(i) end
  elseif mode == 2 then
    for i = 1, n do add(i) end
    for i = n - 1, 2, -1 do add(i) end
  elseif mode == 3 then
    for i = n, 1, -1 do add(i) end
    for i = 2, n - 1 do add(i) end
  elseif mode == 4 then
    for i = 1, n do add(i) end
    for i = n, 1, -1 do add(i) end
  elseif mode == 5 then
    for i = n, 1, -1 do add(i) end
    for i = 1, n do add(i) end
  elseif mode == 6 or mode == 7 then
    local lo, hi = 1, n
    while lo <= hi do
      add(lo)
      if lo < hi then add(hi) end
      lo, hi = lo + 1, hi - 1
    end
    if mode == 7 then
      local r_ = {}
      for i = #order, 1, -1 do r_[#r_ + 1] = order[i] end
      order = r_
    end
  elseif mode == 8 then
    if n == 1 then
      add(1)
    else
      for i = 1, n - 1 do
        add(i)
        add(n)
      end
    end
  elseif mode == 9 then
    if n == 1 then
      add(1)
    else
      for i = 2, n do
        add(1)
        add(i)
      end
    end
  elseif mode == 10 then
    for i = 1, #played do order[i] = played[i] end
  else return nil end
  return order
end

local jsfx = table.concat({
  "desc:Arpeggiator (FXDR)",
  "//tags: MIDI arpeggiator FX Device Rack",
  "slider1:7<0,11,1{" .. table.concat(DIVS, ",") .. "}>Rate",
  "slider2:50<1,100,0>Note Length",
  "slider3:1<0,15,1{" .. table.concat(MODES, ",") .. "}>Mode",
  "slider4:0<0,3,1{None,1,2,3}>Variants",
  "slider5:12<-64,64,1>Variant 1",
  "slider6:-12<-64,64,1>Variant 2",
  "slider7:24<-64,64,1>Variant 3",
  "slider8:0<0,127,1>Velocity (0 = played)",
  "slider9:0<0,1,1{Each Note,Whole Pattern}>Variant Order",
  "in_pin:left input", "in_pin:right input", "out_pin:left output", "out_pin:right output",
  "@init",
  "ext_noinit = 1;",
  -- HELD: velocity of each held note (0: not held); HCH: its channel; ORD: held notes as played;
  -- SRT: held notes ascending; PTN: the pattern (notes); SND: the notes sounding (channel + 1); SNL: their list
  "HELD = 0; HCH = 200; ORD = 400; SRT = 600; PTN = 800; SND = 1200; SNL = 1400; BTS = 1600;",
  "i = 0; loop(128, HELD[i] = 0; SND[i] = 0; i += 1);",
  "lastb = -1; nord = 0; nh = 0; plen = 0; ns = 0; running = 0; phase = 0; pos = 0; vi = 0; ridx = -1; rcnt = 0; dirty = 1;",
  "BTS[0] = 4; BTS[1] = 2; BTS[2] = 4/3; BTS[3] = 1; BTS[4] = 2/3; BTS[5] = 0.5; BTS[6] = 1/3; BTS[7] = 0.25;",
  "BTS[8] = 1/6; BTS[9] = 0.125; BTS[10] = 1/12; BTS[11] = 0.0625;",
  "function add(k) ( PTN[plen] = SRT[k]; plen += 1; );",
  "function rebuild() local(i, lo, hi, t) (",
  "  nh = 0; i = 0; loop(128, HELD[i] > 0 ? ( SRT[nh] = i; nh += 1; ); i += 1);",
  "  plen = 0;",
  "  md == 0 ? ( i = 0; loop(nh, add(i); i += 1); ) :",
  "  md == 1 ? ( i = nh - 1; loop(nh, add(i); i -= 1); ) :",
  "  md == 2 ? ( i = 0; loop(nh, add(i); i += 1); i = nh - 2; loop(max(0, nh - 2), add(i); i -= 1); ) :",
  "  md == 3 ? ( i = nh - 1; loop(nh, add(i); i -= 1); i = 1; loop(max(0, nh - 2), add(i); i += 1); ) :",
  "  md == 4 ? ( i = 0; loop(nh, add(i); i += 1); i = nh - 1; loop(nh, add(i); i -= 1); ) :",
  "  md == 5 ? ( i = nh - 1; loop(nh, add(i); i -= 1); i = 0; loop(nh, add(i); i += 1); ) :",
  "  (md == 6 || md == 7) ? (",
  "    lo = 0; hi = nh - 1;",
  "    while (lo <= hi) ( add(lo); lo < hi ? add(hi); lo += 1; hi -= 1; );",
  "    md == 7 ? ( lo = 0; hi = plen - 1; while (lo < hi) ( t = PTN[lo]; PTN[lo] = PTN[hi]; PTN[hi] = t; lo += 1; hi -= 1; ); );",
  "  ) :",
  "  md == 8 ? ( nh == 1 ? add(0) : ( i = 0; loop(nh - 1, add(i); add(nh - 1); i += 1); ); ) :",
  "  md == 9 ? ( nh == 1 ? add(0) : ( i = 1; loop(nh - 1, add(0); add(i); i += 1); ); ) :",
  "  md == 10 ? ( i = 0; loop(nord, PTN[plen] = ORD[i]; plen += 1; i += 1); ) :",
  "  md == 13 ? (",
  "    // Random Other: every note once, in a new order each time round",
  "    i = 0; loop(nh, PTN[i] = SRT[i]; i += 1); plen = nh;",
  "    i = plen - 1; while (i > 0) ( lo = floor(rand(i + 1)); t = PTN[i]; PTN[i] = PTN[lo]; PTN[lo] = t; i -= 1; );",
  "  );",
  "  pos = plen > 0 ? pos % plen : 0;",
  "  // the pattern goes on from the note last played (a chord's notes arriving one after another, a note added)",
  "  (lastb >= 0 && plen > 0 && md != 13) ? (",
  "    i = 0; lo = -1;",
  "    loop(plen, t = (pos - 1 + i + plen) % plen; (lo < 0 && PTN[t] == lastb) ? lo = t; i += 1);",
  "    lo >= 0 ? pos = (lo + 1) % plen;",
  "  );",
  "  ridx >= nh ? ridx = nh - 1;",
  "  dirty = 0;",
  ");",
  "function offs(o) local(i, k) (",
  "  i = 0; loop(ns, k = SNL[i]; SND[k] > 0 ? midisend(o, 0x80 | (SND[k] - 1), k, 0); SND[k] = 0; i += 1);",
  "  ns = 0;",
  ");",
  "function on(o, b, k) local(v) (",
  "  (k >= 0 && k < 128 && SND[k] == 0) ? (",
  "    v = vel > 0 ? vel : HELD[b];",
  "    midisend(o, 0x90 | HCH[b], k, max(1, min(127, v)));",
  "    SND[k] = HCH[b] + 1; SNL[ns] = k; ns += 1;",
  "  );",
  ");",
  "// the next base note (or, Repeat, -1: the chord); wrapped: a time round the pattern is done",
  "function base() local(b) (",
  "  wrapped = 0;",
  "  md == 11 ? ( b = -1; wrapped = 1; ) :",
  "  md == 12 ? ( b = SRT[floor(rand(nh))]; rcnt += 1; rcnt >= nh ? ( rcnt = 0; wrapped = 1; ); ) :",
  "  md == 14 ? ( ridx += 1 + ((nh > 2 && rand(1) < 0.5) ? 1 : 0); ridx >= nh ? ( ridx -= nh; wrapped = 1; ); b = SRT[ridx]; ) :",
  "  md == 15 ? ( ridx < 0 ? ridx = nh; ridx -= 1 + ((nh > 2 && rand(1) < 0.5) ? 1 : 0); ridx < 0 ? ( ridx += nh; wrapped = 1; ); b = SRT[ridx]; ) :",
  "  ( b = PTN[pos]; lastb = b; pos += 1; pos >= plen ? ( pos = 0; wrapped = 1; md == 13 ? dirty = 1; ); );",
  "  b;",
  ");",
  "function step(o) local(b, d, i) (",
  "  dirty ? rebuild();",
  "  vorder == 0 ? (",
  "    vi == 0 ? cur = base();",
  "    d = vi == 1 ? v1 : vi == 2 ? v2 : vi == 3 ? v3 : 0;",
  "    vi += 1; vi > nvar ? vi = 0;",
  "  ) : (",
  "    cur = base();",
  "    d = vi == 1 ? v1 : vi == 2 ? v2 : vi == 3 ? v3 : 0;",
  "    wrapped ? ( vi += 1; vi > nvar ? vi = 0; );",
  "  );",
  "  cur < 0 ? ( i = 0; loop(nh, on(o, SRT[i], SRT[i] + d); i += 1); ) : on(o, cur, cur + d);",
  ");",
  "// run the arpeggio from sample t to sample `target` of this block",
  "function run_to(target) local(t_off, t_step, o) (",
  "  (running && dinc > 0) ? (",
  "    while (",
  "      t_off = (ns > 0 && phase < gate) ? t + (gate - phase) / dinc : 1000000000;",
  "      t_step = t + (1 - phase) / dinc;",
  "      // (to the sample: a step that falls on an event's sample comes after it, however the phase has rounded)",
  "      (t_off <= t_step && floor(t_off + 0.5) < target) ? (",
  "        offs(max(0, floor(t_off + 0.5))); phase = gate; t = t_off; 1;",
  "      ) : floor(t_step + 0.5) < target ? (",
  "        o = max(0, floor(t_step + 0.5)); offs(o); step(o); phase = 0; t = t_step; 1;",
  "      ) : 0;",
  "    );",
  "    phase += (target - t) * dinc;",
  "  );",
  "  t = target;",
  ");",
  "@slider",
  "md = floor(slider3 + 0.5); nvar = floor(slider4 + 0.5); vorder = floor(slider9 + 0.5);   // (not ord: EEL names ignore case, that is ORD)",
  "v1 = floor(slider5 + 0.5); v2 = floor(slider6 + 0.5); v3 = floor(slider7 + 0.5); vel = floor(slider8 + 0.5);",
  "gate = max(0.01, min(1, slider2 / 100));",
  "dirty = 1; vi > nvar ? vi = 0;",
  "@block",
  "dinc = tempo / 60 / BTS[max(0, min(11, floor(slider1 + 0.5)))] / srate;",
  "t = 0;",
  "while (midirecv(ofs, m1, m2, m3)) (",
  "  run_to(ofs);",
  "  st = m1 & 240;",
  "  (st == 144 && m3 > 0) ? (",
  "    HELD[m2] == 0 ? (",
  "      HELD[m2] = m3; HCH[m2] = m1 & 15; ORD[nord] = m2; nord += 1; dirty = 1;",
  "      !running ? ( running = 1; phase = 1; pos = 0; vi = 0; ridx = -1; rcnt = 0; lastb = -1; );",
  "    );",
  "  ) : (st == 128 || st == 144) ? (",
  "    HELD[m2] > 0 ? (",
  "      HELD[m2] = 0; dirty = 1;",
  "      i = 0; j = 0; loop(nord, ORD[i] != m2 ? ( ORD[j] = ORD[i]; j += 1; ); i += 1); nord = j;",
  "      nord == 0 ? ( offs(ofs); running = 0; );",
  "    );",
  "  ) : (st == 176 && (m2 == 123 || m2 == 120)) ? (",
  "    // all notes off: nothing is held",
  "    i = 0; loop(128, HELD[i] = 0; i += 1); nord = 0; dirty = 1; offs(ofs); running = 0;",
  "    midisend(ofs, m1, m2, m3);",
  "  ) : midisend(ofs, m1, m2, m3);",
  ");",
  "run_to(samplesblock);",
}, "\n")

return {
  id = "arpeggiator", name = "Arpeggiator", category = "MIDI",
  description = "Plays the notes held one after another: Up, Down, Converge, Pinky Up, Repeat (the chord), Random and more.",
  units = { [P.length] = "%" },
  arp = { params = P, modes = MODES, divs = DIVS, beats = BEATS, pattern = pattern },
  jsfx = jsfx,
}
