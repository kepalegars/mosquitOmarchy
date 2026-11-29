-- Scale: every incoming note is given an outgoing one by a
-- 12 x 12 map (columns: the note played, counted from Base; rows: the note sent). A named scale maps
-- the notes outside it to the nearest scale note (halfway: the lower one); User is a map of your own,
-- where a note can also be removed (it is then not sent at all) and Fold brings a note mapped more
-- than six semitones away back by an octave. Transpose moves what comes out; Lowest and Range keep
-- the mapping (and Transpose) to those notes, the others pass as they are.
-- The same mapping is worked out here in Lua (map) for the rack's display and in the JSFX for the
-- notes; tests compare the two.

local NAMES = { "Major", "Minor", "Dorian", "Phrygian", "Lydian", "Mixolydian", "Locrian", "Harmonic Minor",
  "Melodic Minor", "Major Pentatonic", "Minor Pentatonic", "Blues", "Whole Tone", "Chromatic" }
local SCALES = {
  { 0, 2, 4, 5, 7, 9, 11 }, { 0, 2, 3, 5, 7, 8, 10 }, { 0, 2, 3, 5, 7, 9, 10 }, { 0, 1, 3, 5, 7, 8, 10 },
  { 0, 2, 4, 6, 7, 9, 11 }, { 0, 2, 4, 5, 7, 9, 10 }, { 0, 1, 3, 5, 6, 8, 10 }, { 0, 2, 3, 5, 7, 8, 11 },
  { 0, 2, 3, 5, 7, 9, 11 }, { 0, 2, 4, 7, 9 }, { 0, 3, 5, 7, 10 }, { 0, 3, 5, 6, 7, 10 },
  { 0, 2, 4, 6, 8, 10 }, { 0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11 },
}
local USER = #NAMES          -- the Scale value of User (0-based: after the named ones)
local P = { base = 0, scale = 1, transpose = 2, fold = 3, lowest = 4, range = 5, user = 6 }

-- the map: degree (0..11 from Base) -> outgoing degree (may leave 0..11 by folding), or nil: removed.
-- v(p) reads raw parameter values.
local function map(v)
  local out = {}
  local scale_index = math.floor(v(P.scale) + 0.5)
  if scale_index >= USER then
    for i = 0, 11 do
      local target = math.floor(v(P.user + i) + 0.5)
      if target >= 0 then
        if v(P.fold) >= 0.5 then
          if target - i > 6 then target = target - 12 elseif i - target > 6 then target = target + 12 end
        end
        out[i] = target
      end
    end
  else
    local set = {}
    for _, k in ipairs(SCALES[scale_index + 1]) do set[k] = true end
    for i = 0, 11 do
      if set[i] then
        out[i] = i
      else
        for dist = 1, 6 do
          if set[(i - dist) % 12] then
            out[i] = i - dist
            break
          end
          if set[(i + dist) % 12] then
            out[i] = i + dist
            break
          end
        end
      end
    end
  end
  return out
end

local lines = { "desc:Scale (FXDR)", "//tags: MIDI scale FX Device Rack",
  "slider1:0<0,11,1{C,C#,D,D#,E,F,F#,G,G#,A,A#,B}>Base",
  "slider2:0<0," .. USER .. ",1{" .. table.concat(NAMES, ",") .. ",User}>Scale",
  "slider3:0<-36,36,1>Transpose",
  "slider4:0<0,1,1{Off,On}>Fold",
  "slider5:0<0,127,1>Lowest",
  "slider6:128<1,128,1>Range" }
for i = 0, 11 do
  lines[#lines + 1] = ("slider%d:%d<-1,11,1>-User %d"):format(P.user + i + 1, i, i + 1)
end
for _, l in ipairs({ "in_pin:left input", "in_pin:right input", "out_pin:left output", "out_pin:right output",
  "@init", "ext_noinit = 1;",
  "SC = 1000; MAP = 2000; OUT = 3000; CNT = 6000;",
  "i = 0; loop(2048, OUT[i] = -2; CNT[i] = 0; i += 1);" }) do lines[#lines + 1] = l end
-- the scales as 12 flags each
for scale_no, list in ipairs(SCALES) do
  local flags = {}
  for k = 0, 11 do flags[k] = 0 end
  for _, k in ipairs(list) do flags[k] = 1 end
  local t = {}
  for k = 0, 11 do t[#t + 1] = ("SC[%d] = %d;"):format((scale_no - 1) * 12 + k, flags[k]) end
  lines[#lines + 1] = table.concat(t, " ")
end
for _, line in ipairs({
  -- MAP: degree -> outgoing degree, -100: removed (as map above)
  "function build() local(i, o, d, found) (",
  "  base = floor(slider1 + 0.5); scl = floor(slider2 + 0.5);   // (EEL names ignore case: not sc, that is SC)",
  "  i = 0;",
  "  loop(12,",
  "    scl >= " .. USER .. " ? (",
  "      o = floor(slider(" .. (P.user + 1) .. " + i) + 0.5);",
  "      o < 0 ? (MAP[i] = -100) : (",
  "        slider4 >= 0.5 ? ( o - i > 6 ? (o -= 12) : i - o > 6 ? (o += 12); );",
  "        MAP[i] = o;",
  "      );",
  "    ) : (",
  "      SC[scl * 12 + i] ? (MAP[i] = i) : (",
  "        d = 1; found = 0;",
  "        while (!found && d <= 6) (",
  "          SC[scl * 12 + (i - d + 12) % 12] ? (MAP[i] = i - d; found = 1) :",
  "          SC[scl * 12 + (i + d) % 12] ? (MAP[i] = i + d; found = 1);",
  "          d += 1;",
  "        );",
  "      );",
  "    );",
  "    i += 1;",
  "  );",
  ");",
  -- a note -> the note sent, -1: none. Lowest / Range: only those notes are mapped (and transposed).
  -- (EEL's % is an integer remainder that is not positive for negative values: kept positive here)
  "function mapnote(p) local(rel, o) (",
  "  p < slider5 || p >= slider5 + slider6 ? p : (",
  "    rel = (p - base + 120) % 12;",
  "    o = MAP[rel];",
  "    o < -50 ? -1 : (",
  "      o = p - rel + o + floor(slider3 + 0.5);",
  "      o < 0 || o > 127 ? -1 : o;",
  "    );",
  "  );",
  ");",
  "build();",
  "@slider",
  "build();",
  "@block",
  -- a note-off goes to the note its note-on went to (even after the map changed); two notes mapped to
  -- one keep it on until both are released
  "while (midirecv(ofs, m1, m2, m3)) (",
  "  st = m1 & 240; k = (m1 & 15) * 128 + m2;",
  "  st == 144 && m3 > 0 ? (",
  "    o = mapnote(m2); OUT[k] = o;",
  "    o >= 0 ? ( CNT[(m1 & 15) * 128 + o] += 1; midisend(ofs, m1, o, m3); );",
  "  ) : st == 128 || st == 144 ? (",
  "    o = OUT[k]; o == -2 ? o = mapnote(m2);",
  "    OUT[k] = -2;",
  "    o >= 0 ? (",
  "      CNT[(m1 & 15) * 128 + o] = max(0, CNT[(m1 & 15) * 128 + o] - 1);",
  "      CNT[(m1 & 15) * 128 + o] == 0 ? midisend(ofs, m1, o, m3);",
  "    );",
  "  ) : st == 160 ? (",
  "    o = OUT[k]; o == -2 ? o = mapnote(m2);",
  "    o >= 0 ? midisend(ofs, m1, o, m3);",
  "  ) : midisend(ofs, m1, m2, m3);",
  ");",
}) do lines[#lines + 1] = line end

local hidden = {}
for i = 0, 11 do hidden[P.user + i] = true end

return {
  id = "scale", name = "Scale", category = "MIDI",
  description = "Maps every incoming note to a scale (or a map of your own), ",
  hidden_params = hidden, view = "scale",
  scale = { params = P, user = USER, names = NAMES, map = map },
  jsfx = table.concat(lines, "\n"),
}
