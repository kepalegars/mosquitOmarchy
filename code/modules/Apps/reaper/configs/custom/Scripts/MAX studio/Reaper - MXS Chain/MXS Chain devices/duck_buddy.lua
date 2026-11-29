return {
  id = "duck_buddy", name = "SC Controller", category = "Rhythm",
  aliases = { "Duck Buddy (FXDR)" },
  description = "MIDI, beat, or sidechain-triggered volume ducking with adjustable recovery curve.",
  hidden_params = { [8] = true, [9] = true, [10] = true }, view = "wave",
  meter_param = 8, input_meter_param = 9, aux_meter_param = 10,
  jsfx = [[desc:SC Controller (FXDR)
//tags: dynamics rhythmic ducking FX Device Rack
slider1:0<0,2,1{MIDI,Sidechain 3/4,Beat}>Trigger
slider2:1<0,1,0.001>Depth
slider3:0.5<0.0625,8,0.0625>Length (beats)
slider4:1<0.1,8,0.01>Curve
slider5:2<0.1,100,0.1>Attack (ms)
slider6:5<0.1,100,0.1>Release (ms)
slider7:-24<-60,0,0.1>Sidechain Threshold (dB)
slider8:0<0,1,1{Off,On}>Retrigger
slider9:1<0,1,0.0001>-Gain meter
slider10:0<0,1,0.0001>-Input peak meter
slider11:0<0,1,0.0001>-Sidechain peak meter
in_pin:left input
in_pin:right input
in_pin:sidechain left
in_pin:sidechain right
out_pin:left output
out_pin:right output
@init
ext_noinit = 1;
phase = 2;
g = 1;
last_beat = -1;
last_sc = 0;
input_peak = aux_peak = 0;
@block
while (midirecv(ofs, m1, m2, m3)) (
  (m1 & 240) == 144 && m3 > 0 && slider1 < 0.5 && (slider8 >= 0.5 || phase >= 1) ? phase = 0;
  midisend(ofs, m1, m2, m3);
);
slider1 >= 1.5 && (play_state & 1) ? (
  b = floor(beat_position / max(0.0625, slider3));
  b != last_beat ? (phase = 0; last_beat = b);
);
step = tempo / (60 * srate * max(0.0625, slider3));
threshold = 10 ^ (slider7 / 20);
a = 1 - exp(-1 / (max(0.1, slider5) * 0.001 * srate));
f = 1 - exp(-1 / (max(0.1, slider6) * 0.001 * srate));
abs(g - slider9) > 0.0001 ? (slider9 = g; sliderchange(slider9));
abs(input_peak - slider10) > 0.0001 ? (slider10 = input_peak; sliderchange(slider10));
abs(aux_peak - slider11) > 0.0001 ? (slider11 = aux_peak; sliderchange(slider11));
input_peak = aux_peak = 0;
@sample
input_peak = max(input_peak, abs(spl0), abs(spl1));
aux_peak = max(aux_peak, abs(spl2), abs(spl3));
slider1 >= 0.5 && slider1 < 1.5 ? (
  sc = max(abs(spl2), abs(spl3));
  sc > threshold && last_sc <= threshold && (slider8 >= 0.5 || phase >= 1) ? phase = 0;
  last_sc = sc;
);
phase = min(2, phase + step);
want = phase < 1 ? 1 - slider2 * (1 - phase ^ slider4) : 1;
g += (want - g) * (want < g ? a : f);
spl0 *= g;
spl1 *= g;
]]
}
