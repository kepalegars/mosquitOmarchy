-- A step pattern as a modulation source: no effect of its own. Its output goes
-- through the rack's mapping matrix to up to eight parameters on the track --
-- an LFO's targets, a filter, a send, anything automatable -- each with its own
-- range, so one pattern can open one parameter while it closes another. The
-- level also comes out as a control signal on channels 3/4, like the CV LFO's.
local hidden = { [21] = true }
for p = 0, 15 do hidden[p] = true end

local defaults = { 1, 0.25, 0.625, 0.25, 0.875, 0.25, 0.5, 0.125,
  1, 0.25, 0.625, 0.25, 0.75, 0.375, 0.5, 0.25 }
local lines = { "desc:StepMatrix (FXDR)", "//tags: modulation sequencer matrix CV FX Device Rack" }
for i = 1, 16 do
  lines[#lines + 1] = string.format("slider%d:%g<0,1,0.125>Step %d", i, defaults[i], i)
end
for _, line in ipairs({
  "slider17:16<1,16,1>Steps",
  "slider18:2<0,8,1{1/64,1/32,1/16,1/8,1/4,1/2,1 Bar,2 Bars,4 Bars}>Step Length",
  "slider19:0<0,1,0.001>Swing",
  "slider20:0<0,1,0.001>Glide",
  "slider21:1<0,1,0.001>Amount",
  "slider22:0<0,1,0.0001>-Output",
  "in_pin:left input", "in_pin:right input",
  "out_pin:left output", "out_pin:right output", "out_pin:CV left", "out_pin:CV right",
  "@init", "ext_noinit = 1;", "phase = 0;", "out = 0;",
  "@block",
  "step_beats = 0.0625 * (2 ^ slider18);",
  -- locked to the timeline while playing; free-running at the tempo when not
  "(play_state & 1) ? phase = beat_position / step_beats :",
  "  phase += samplesblock * tempo / (60 * srate * step_beats);",
  -- swing delays every second step by up to just under half a step
  "pair = floor(phase / 2);",
  "idx = pair * 2 + (phase - pair * 2 >= 1 + slider19 * 0.49 ? 1 : 0);",
  "step = idx % max(1, floor(slider17));",
  "target = slider(step + 1) * slider21;",
  "a = slider20 <= 0 ? 1 : 1 - exp(-samplesblock / (srate * (0.003 + slider20 * 0.5)));",
  "out += (target - out) * a;",
  "abs(out - slider22) > 0.0001 ? (slider22 = out; sliderchange(slider22));",
  "@sample",
  "spl2 = out;",
  "spl3 = out;",
}) do lines[#lines + 1] = line end

return {
  id = "step_matrix", name = "StepMatrix", category = "Modulation",
  description = "Sixteen-step pattern that modulates up to eight parameters through a mapping matrix.",
  output_param = 21, hidden_params = hidden, view = "steps", multi_map = 8, send = 20,
  step_count = { param = 16, length = 17, beats = { 0.0625, 0.125, 0.25, 0.5, 1, 2, 4, 8, 16 } },
  step_params = { first = 0, count = 16, rows = 8,
    labels = { "1", "7/8", "3/4", "5/8", "1/2", "3/8", "1/4", "1/8" } },
  jsfx = table.concat(lines, "\n")
}
