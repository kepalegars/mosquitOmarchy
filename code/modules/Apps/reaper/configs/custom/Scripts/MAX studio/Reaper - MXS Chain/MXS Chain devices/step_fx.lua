-- Each lane has sixteen independent on/off cells. This Lua file is the
-- editable source for one generated JSFX effect.
local labels = { "Gate", "Repeat", "Filter", "Crush" }
local lines = { "desc:Step FX (FXDR)", "//tags: rhythmic multi effect FX Device Rack" }
local hidden = {}
for lane = 0, 3 do
  for step = 0, 15 do
    local n = lane * 16 + step + 1
    lines[#lines + 1] = string.format("slider%d:0<0,1,1>-%s %d", n, labels[lane + 1], step + 1)
    hidden[n - 1] = true
  end
end
for _, line in ipairs({
  "slider65:16<1,16,1>Steps",
  -- A musical division, not a beat count -- see the note in trance_gate.lua.
  -- The old 0.0625..2 slider read as a 32-choice enum and listed every
  -- thirty-second of a beat. Index 2 is the 1/16 this defaulted to.
  "slider66:2<0,8,1{1/64,1/32,1/16,1/8,1/4,1/2,1 Bar,2 Bars,4 Bars}>Step Length",
  "slider67:1<0,1,0.001>Mix",
  "in_pin:left input", "in_pin:right input", "out_pin:left output", "out_pin:right output",
  "@init", "ext_noinit = 1;", "writepos = 0;", "bufL = 100; bufR = 32900;",
  "fl = fr = 0;", "gate = 1;", "@block",
  "beat = beat_position;",
  "beat_step = tempo / (60 * srate);",
  "step_beats = 0.0625 * (2 ^ slider66);",
  "step_samples = max(8, min(32760, floor(step_beats * 60 * srate / tempo)));",
  "smooth = 1 - exp(-1 / (0.003 * srate));",
  "@sample",
  "step = floor(beat / step_beats) % max(1, floor(slider65));",
  "phase = beat / step_beats - floor(beat / step_beats);",
  "do_gate = slider(1 + step) >= 0.5;",
  "do_repeat = slider(17 + step) >= 0.5;",
  "do_filter = slider(33 + step) >= 0.5;",
  "do_crush = slider(49 + step) >= 0.5;",
  "left = spl0; right = spl1;",
  "bufL[writepos] = left; bufR[writepos] = right;",
  "do_repeat ? (",
  "  lag = max(1, floor(step_samples * 0.25));",
  "  readpos = (writepos - lag + 32768) % 32768;",
  "  left = bufL[readpos]; right = bufR[readpos];",
  ");",
  "do_filter ? (",
  "  coef = 1 - exp(-2 * $pi * 500 / srate);",
  "  fl += (left - fl) * coef; fr += (right - fr) * coef;",
  "  left = fl; right = fr;",
  ");",
  "do_crush ? (",
  "  left = floor(left * 16 + 0.5) / 16;",
  "  right = floor(right * 16 + 0.5) / 16;",
  ");",
  "gate += ((do_gate && phase >= 0.5 ? 0 : 1) - gate) * smooth;",
  "left *= gate; right *= gate;",
  "spl0 = spl0 * (1 - slider67) + left * slider67;",
  "spl1 = spl1 * (1 - slider67) + right * slider67;",
  "writepos = (writepos + 1) % 32768;",
  "beat += beat_step;",
}) do lines[#lines + 1] = line end

return {
  id = "step_fx", name = "Step FX", category = "Rhythm",
  description = "Sixteen-step effects sequencer with independent gate, repeat, filter, and crush lanes.",
  hidden_params = hidden, view = "steps",
  -- Steps reads as a count and the span it covers ("16 (1 Bar)"); `beats`
  -- maps the Step Length choices above to beats so the rack can add them up.
  step_count = { param = 64, length = 65, beats = { 0.0625, 0.125, 0.25, 0.5, 1, 2, 4, 8, 16 } },
  step_params = { first = 0, count = 16, rows = 4, lanes = true, labels = labels },
  jsfx = table.concat(lines, "\n")
}
