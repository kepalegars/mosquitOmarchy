return {
  id = "wave_sculptor", name = "Wave Sculptor", category = "Modulation",
  description = "Two blended oscillators with waveform folding and tempo sync.",
  output_param = 10, multi_map = 8, send = 9, hidden_params = { [10] = true }, view = "wave",
  time_modes = { mode = 2, hz = 1, sync = 3 },
  jsfx = [[desc:Wave Sculptor (FXDR)
//tags: modulation FX Device Rack
slider1:0<0,4,1{Sine,Triangle,Saw,Square,Random}>Main Wave
slider2:2<0.01,40,0.01:log>Main Rate (Hz)
slider3:0<0,1,1{Hz,Sync}>Main Time
slider4:1<0.0625,16,0.0625>Main Rate (beats)
slider5:0.5<0,1,0.001>Blend
slider6:0.5<0.01,40,0.01:log>Second Rate (Hz)
slider7:0<0,4,1{Sine,Triangle,Saw,Square,Random}>Second Wave
slider8:0<0,1,0.001>Fold
slider9:0<0,1,0.001>Phase
slider10:1<0,1,0.001>Depth
slider11:0.5<0,1,0.0001>-Output
in_pin:left input
in_pin:right input
out_pin:left output
out_pin:right output
@init
ext_noinit = 1;
p1 = p2 = 0;
seed1 = seed2 = 0.5;
c1 = c2 = -1;
function wav(p, mode, seed) local(v) (
  mode == 0 ? v = 0.5 + 0.5 * sin(2 * $pi * p) :
  mode == 1 ? v = 1 - abs(2 * p - 1) :
  mode == 2 ? v = p :
  mode == 3 ? v = p < 0.5 ? 1 : 0 :
  v = seed;
  v;
);
@block
slider3 >= 0.5 ? (
  (play_state & 1) ? p1 = beat_position / max(0.0625, slider4) :
    p1 += samplesblock * tempo / (60 * srate * max(0.0625, slider4));
) : p1 += samplesblock * slider2 / srate;
p2 += samplesblock * slider6 / srate;
new1 = floor(p1); new2 = floor(p2);
new1 != c1 ? (c1 = new1; seed1 = rand(1));
new2 != c2 ? (c2 = new2; seed2 = rand(1));
a = wav(p1 - floor(p1), slider1, seed1);
b = wav(p2 - floor(p2) + slider9 - floor(p2 - floor(p2) + slider9), slider7, seed2);
v = a * (1 - slider5) + b * slider5;
// EEL's % is an integer modulo, which would turn the fold into a square
x = v * (1 + slider8 * 3);
folded = abs(x - 2 * floor(x / 2) - 1);
v = v * (1 - slider8) + folded * slider8;
v = min(1, max(0, 0.5 + (v - 0.5) * slider10));
abs(v - slider11) > 0.0001 ? (slider11 = v; sliderchange(slider11));
]]
}
