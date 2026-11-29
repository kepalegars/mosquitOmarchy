local hidden = { [20] = true }
for p = 0, 15 do hidden[p] = true end
local sliders = { "desc:Trance Gate (FXDR)", "//tags: rhythmic gate FX Device Rack" }
for i = 1, 16 do
  sliders[#sliders + 1] = string.format("slider%d:%d<0,1,0.125>Step %d", i, i % 4 == 0 and 0 or 1, i)
end
for _, line in ipairs({
  "slider17:16<1,16,1>Steps",
  -- A musical division, not a beat count. The old slider was 0.0625..4 in
  -- 0.0625 steps, which the rack classified as a 64-choice enum: the dropdown
  -- listed every sixty-fourth of a beat and was unusable. Nine named divisions
  -- instead; the DSP converts with 0.0625 * 2^index, so index 2 is the 1/16
  -- this defaulted to before.
  "slider18:2<0,8,1{1/64,1/32,1/16,1/8,1/4,1/2,1 Bar,2 Bars,4 Bars}>Step Length",
  "slider19:1<0,1,0.001>Depth",
  "slider20:5<0.1,100,0.1>Smooth (ms)",
  "slider21:1<0,1,0.0001>-Gate meter",
  "in_pin:left input", "in_pin:right input", "out_pin:left output", "out_pin:right output",
  "@init", "ext_noinit = 1;", "g = 1;", "@block",
  "beat = beat_position;",
  "beat_step = tempo / (60 * srate);",
  "step_beats = 0.0625 * (2 ^ slider18);",
  "a = 1 - exp(-1 / (max(0.1, slider20) * 0.001 * srate));",
  "abs(g - slider21) > 0.0001 ? (slider21 = g; sliderchange(slider21));",
  "@sample",
  "step = floor(beat / step_beats) % max(1, floor(slider17));",
  "target = 1 - slider19 * (1 - slider(step + 1));",
  "g += (target - g) * a;",
  "spl0 *= g; spl1 *= g;",
  "beat += beat_step;",
}) do sliders[#sliders + 1] = line end
return {
  id = "trance_gate", name = "Trance Gate", category = "Rhythm",
  description = "Sixteen-step volume gate with variable levels and smoothing.",
  hidden_params = hidden, meter_param = 20, view = "steps",
  units = { [19] = "ms" },
  -- Steps reads as a count and the span it covers ("16 (1 Bar)"); `beats`
  -- maps the Step Length choices above to beats so the rack can add them up.
  step_count = { param = 16, length = 17, beats = { 0.0625, 0.125, 0.25, 0.5, 1, 2, 4, 8, 16 } },
  step_params = { first = 0, count = 16, rows = 8,
    labels = { "1", "7/8", "3/4", "5/8", "1/2", "3/8", "1/4", "1/8" } },
  jsfx = table.concat(sliders, "\n")
}
