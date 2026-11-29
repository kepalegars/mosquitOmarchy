return {
  id = "filtered_follower", name = "Filtered Follower", category = "Modulation",
  description = "Band-limited audio envelope follower with rise, fall, and curve controls.",
  output_param = 9, multi_map = 8, send = 7, hidden_params = { [9] = true }, view = "wave",
  units = { [4] = "ms", [5] = "ms" },
  jsfx = [[desc:Filtered Follower (FXDR)
//tags: audio modulation FX Device Rack
slider1:0<0,1,1{Track,Sidechain 3/4}>Source
slider2:0<-36,36,0.1>Gain (dB)
slider3:50<20,2000,1:log>High Pass (Hz)
slider4:10000<200,20000,1:log>Low Pass (Hz)
slider5:5<0.1,2000,0.1:log>Rise (ms)
slider6:200<0.1,5000,0.1:log>Fall (ms)
slider7:1<0.1,5,0.01>Curve
slider8:1<0,4,0.001>Amount
slider9:0<0,1,0.001>Floor
slider10:0<0,1,0.0001>-Output
in_pin:left input
in_pin:right input
in_pin:sidechain left
in_pin:sidechain right
out_pin:left output
out_pin:right output
@init
ext_noinit = 1;
hp_lp = lp = env = 0;
@slider
g = 10 ^ (slider2 / 20);
hpa = 1 - exp(-2 * $pi * slider3 / srate);
lpa = 1 - exp(-2 * $pi * slider4 / srate);
rise = 1 - exp(-1 / (slider5 * 0.001 * srate));
fall = 1 - exp(-1 / (slider6 * 0.001 * srate));
@sample
x = slider1 < 0.5 ? (spl0 + spl1) * 0.5 : (spl2 + spl3) * 0.5;
hp_lp += (x - hp_lp) * hpa;
x -= hp_lp;
lp += (x - lp) * lpa;
x = abs(lp) * g;
env += (x - env) * (x > env ? rise : fall);
@block
v = min(1, max(0, slider9 + (env ^ slider7) * slider8));
abs(v - slider10) > 0.0001 ? (slider10 = v; sliderchange(slider10));
]]
}
