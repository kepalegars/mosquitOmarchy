return {
  id = "cv_lfo", name = "CV LFO", category = "Modulation",
  description = "Tempo-synced or free LFO with a DC control signal on channels 3/4.",
  output_param = 7, hidden_params = { [7] = true }, view = "wave", multi_map = 8, send = 4,
  time_modes = { mode = 2, hz = 1, sync = 3 },
  jsfx = [[desc:CV LFO (FXDR)
//tags: CV modulation FX Device Rack
slider1:0<0,4,1{Sine,Up,Down,Triangle,Square}>Waveform
slider2:1<0.01,20,0.01:log>Rate (Hz)
slider3:0<0,1,1{Hz,Sync}>Time Mode
slider4:1<0.0625,16,0.0625>Rate (beats)
slider5:1<0,1,0.001>Depth
slider6:0<-1,1,0.001>Offset
slider7:0<0,1,0.001>Phase
slider8:0.5<0,1,0.0001>-Output
in_pin:left input
in_pin:right input
out_pin:left output
out_pin:right output
out_pin:CV left
out_pin:CV right
@init
ext_noinit = 1;
phase = cv = 0;
@block
slider3 >= 0.5 ? (
  (play_state & 1) ? phase = beat_position / max(0.0625, slider4) :
    phase += samplesblock * tempo / (60 * srate * max(0.0625, slider4));
) : phase += samplesblock * slider2 / srate;
p = phase - floor(phase) + slider7;
p -= floor(p);
v = slider1 == 0 ? sin(2 * $pi * p) :
    slider1 == 1 ? 2 * p - 1 :
    slider1 == 2 ? 1 - 2 * p :
    slider1 == 3 ? 1 - 2 * abs(2 * p - 1) :
    p < 0.5 ? 1 : -1;
cv = min(1, max(-1, v * slider5 + slider6));
out = (cv + 1) * 0.5;
abs(out - slider8) > 0.0001 ? (slider8 = out; sliderchange(slider8));
@sample
spl2 = cv;
spl3 = cv;
]]
}
