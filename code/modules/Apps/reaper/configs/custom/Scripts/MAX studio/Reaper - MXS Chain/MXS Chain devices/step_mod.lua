local hidden = { [21] = true }
for i = 0, 15 do hidden[i] = true end
return {
  id = "step_mod", name = "Step Mod", category = "Modulation",
  description = "Sixteen tempo-synced modulation steps with swing and smoothing.",
  output_param = 21, multi_map = 8, send = 20, hidden_params = hidden, view = "steps",
  step_params = { first = 0, count = 16, rows = 8,
    labels = { "1", "7/8", "3/4", "5/8", "1/2", "3/8", "1/4", "1/8" } },
  jsfx = [[desc:Step Mod (FXDR)
//tags: modulation sequencer FX Device Rack
slider1:0<0,1,0.125>Step 1
slider2:1<0,1,0.125>Step 2
slider3:0.5<0,1,0.125>Step 3
slider4:1<0,1,0.125>Step 4
slider5:0<0,1,0.125>Step 5
slider6:1<0,1,0.125>Step 6
slider7:0.5<0,1,0.125>Step 7
slider8:1<0,1,0.125>Step 8
slider9:0<0,1,0.125>Step 9
slider10:1<0,1,0.125>Step 10
slider11:0.5<0,1,0.125>Step 11
slider12:1<0,1,0.125>Step 12
slider13:0<0,1,0.125>Step 13
slider14:1<0,1,0.125>Step 14
slider15:0.5<0,1,0.125>Step 15
slider16:1<0,1,0.125>Step 16
slider17:16<1,16,1>Steps
slider18:0.25<0.0625,4,0.0625>Step Length (beats)
slider19:0<0,1,0.001>Swing
slider20:0<0,1,0.001>Smooth
slider21:1<0,1,0.001>Amount
slider22:0<0,1,0.0001>-Output
in_pin:left input
in_pin:right input
out_pin:left output
out_pin:right output
@init
ext_noinit = 1;
phase = 0;
out = 0;
@block
(play_state & 1) ? phase = beat_position / max(0.0625, slider18) :
  phase += samplesblock * tempo / (60 * srate * max(0.0625, slider18));
pair = floor(phase / 2);
idx = pair * 2 + (phase - pair * 2 >= 1 + slider19 * 0.49 ? 1 : 0);
step = idx % max(1, floor(slider17));
v = slider(step + 1);
target = 0.5 + (v - 0.5) * slider21;
a = slider20 <= 0 ? 1 : 1 - exp(-samplesblock / (srate * (0.003 + slider20 * 0.5)));
out += (target - out) * a;
abs(out - slider22) > 0.0001 ? (slider22 = out; sliderchange(slider22));
]]
}
