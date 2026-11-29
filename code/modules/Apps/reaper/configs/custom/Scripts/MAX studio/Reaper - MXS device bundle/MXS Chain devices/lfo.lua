return {
  id = "lfo", name = "LFO", category = "Modulation",
  description = "Map a free or tempo-synced oscillator to plug-in parameters.",
  output_param = 11, hidden_params = { [11] = true }, view = "wave", multi_map = 8, send = 4,
  time_modes = { mode = 2, hz = 1, sync = 3 },
  jsfx = [[desc:LFO (FXDR)
//tags: modulation FX Device Rack
slider1:0<0,8,1{Sine,Up,Down,Triangle,Square,Random,Bin,Stray,Glider}>Waveform
slider2:1<0.01,40,0.01:log>Rate (Hz)
slider3:0<0,1,1{Hz,Sync}>Time Mode
slider4:1<0.0625,16,0.0625>Rate (beats)
slider5:1<0,1,0.001>Depth
slider6:0<-1,1,0.001>Offset
slider7:0<0,1,0.001>Phase
slider8:0<0,1,1{Run,Hold}>Hold
slider9:0<0,1,0.001>Jitter
slider10:0<0,1,0.001>Smooth
slider11:0<0,24,1>Steps
slider12:0.5<0,1,0.0001>-Output
in_pin:left input
in_pin:right input
out_pin:left output
out_pin:right output
@init
ext_noinit = 1;
phase = held = 0;
seed = 0.25;
next_seed = rand(1);   // (the first cycle takes it: Random would start at 0)
prev_cycle = -1;
out = 0.5;
function wave(p, mode) local(v) (
  mode == 0 ? v = 0.5 + 0.5 * sin(2 * $pi * p) :
  mode == 1 ? v = p :
  mode == 2 ? v = 1 - p :
  mode == 3 ? v = 1 - abs(2 * p - 1) :
  mode == 4 ? v = p < 0.5 ? 1 : 0 :
  mode == 5 ? v = seed :
  mode == 6 ? v = seed >= 0.5 ? 1 : 0 :
  mode == 7 ? v = 0.5 + 0.5 * sin(2 * $pi * p) * seed :
              v = seed + (next_seed - seed) * p;
  v;
);
@block
slider8 < 0.5 ? (
  slider3 >= 0.5 ? (
    (play_state & 1) ? phase = beat_position / max(0.0625, slider4) :
      phase += samplesblock * tempo / (60 * srate * max(0.0625, slider4));
  ) : phase += samplesblock * slider2 / srate;
);
cycle = floor(phase);
p = phase - cycle + slider7;
p -= floor(p);
cycle != prev_cycle ? (
  prev_cycle = cycle;
  seed = next_seed;
  next_seed = rand(1);
);
slider11 >= 2 ? p = floor(p * slider11) / slider11;
v = wave(p, slider1);
slider9 > 0 ? v = min(1, max(0, v + (rand(1) - 0.5) * slider9));
target = min(1, max(0, 0.5 + (v - 0.5) * slider5 + slider6 * 0.5));
alpha = slider10 <= 0 ? 1 : 1 - exp(-samplesblock / (srate * (0.003 + slider10 * 0.4)));
out += (target - out) * alpha;
abs(out - slider12) > 0.0001 ? (slider12 = out; sliderchange(slider12));
]]
}
