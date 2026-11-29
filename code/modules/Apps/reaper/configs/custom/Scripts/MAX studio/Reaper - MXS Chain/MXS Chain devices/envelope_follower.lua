return {
  id = "envelope_follower", name = "Envelope Follower", category = "Modulation",
  description = "Follow track or sidechain amplitude and map it to plug-in parameters.",
  output_param = 6, multi_map = 8, send = 4, hidden_params = { [6] = true }, view = "wave",
  units = { [1] = "ms", [2] = "ms" },
  jsfx = [[desc:Envelope Follower (FXDR)
//tags: audio modulation FX Device Rack
slider1:0<-36,36,0.1>Input Gain (dB)
slider2:10<0.1,2000,0.1:log>Rise (ms)
slider3:100<0.1,5000,0.1:log>Fall (ms)
slider4:0<0,1,1{Track,Sidechain 3/4}>Source
slider5:1<0,4,0.001>Amount
slider6:0<0,1,0.001>Floor
slider7:0<0,1,0.0001>-Output
in_pin:left input
in_pin:right input
in_pin:sidechain left
in_pin:sidechain right
out_pin:left output
out_pin:right output
@init
ext_noinit = 1;
env = 0;
@slider
gain = 10 ^ (slider1 / 20);
a = 1 - exp(-1 / (max(0.1, slider2) * 0.001 * srate));
f = 1 - exp(-1 / (max(0.1, slider3) * 0.001 * srate));
@sample
v = slider4 < 0.5 ? max(abs(spl0), abs(spl1)) : max(abs(spl2), abs(spl3));
v *= gain;
env += (v - env) * (v > env ? a : f);
@block
v = min(1, max(0, slider6 + env * slider5));
abs(v - slider7) > 0.0001 ? (slider7 = v; sliderchange(slider7));
]]
}
