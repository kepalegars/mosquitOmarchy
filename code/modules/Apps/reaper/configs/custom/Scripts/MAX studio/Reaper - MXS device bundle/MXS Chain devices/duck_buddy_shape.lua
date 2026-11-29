-- Curve internals: points 1-3 keep sliders 7-12 and the meter keeps 13, so
-- projects saved before points 4-8, the segment tensions and the trigger
-- sources existed still load with their curve intact.
local hidden = {}
for i = 6, 32 do hidden[i] = true end

return {
  -- Named Loose Goose since 2026-11-07 (it was Duck Buddy). The id and the
  -- JSFX file keep the old name, so projects that use it still load; the old
  -- title is an alias, so an instance saved under it is still recognised.
  id = "duck_buddy_shape", name = "Loose Goose", category = "Rhythm",
  aliases = { "Duck Buddy Curve (FXDR)" },
  description = "MIDI, sidechain, or beat-triggered lookahead ducking with an editable recovery curve.",
  view = "curve",
  -- API v1 readers see the three original points; the rack reads `curve`.
  curve_params = { { 6, 7 }, { 8, 9 }, { 10, 11 } },
  curve = {
    points = { { 6, 7 }, { 8, 9 }, { 10, 11 }, { 13, 14 }, { 15, 16 },
      { 17, 18 }, { 19, 20 }, { 21, 22 } },
    -- one per segment: start of the shape to point 1, between points, point n
    -- to the end. Nine of them, so eight points always have a tension each.
    tension = { 23, 24, 25, 26, 27, 28, 29, 30, 31 },
    count = 32, min = 1, max = 8,
  },
  hidden_params = hidden,
  meter_param = 12, units = { [3] = "ms", [4] = "ms", [5] = "ms" },
  jsfx = [[desc:Loose Goose (FXDR)
//tags: MIDI ducking sidechain FX Device Rack
slider1:128<0,128,1>Trigger Note (128=All)
slider2:1<0,1,0.001>Depth
slider3:0.5<0.0625,8,0.0625>Length (beats)
slider4:5<0,100,0.1>Lookahead (ms)
slider5:2<0.1,100,0.1>Ramp (ms)
slider6:5<0.1,100,0.1>Smooth (ms)
slider7:0.15<0.01,0.98,0.001>-Curve X1
slider8:0.04<0,1,0.001>-Curve Y1
slider9:0.40<0.01,0.98,0.001>-Curve X2
slider10:0.38<0,1,0.001>-Curve Y2
slider11:0.75<0.01,0.98,0.001>-Curve X3
slider12:0.82<0,1,0.001>-Curve Y3
slider13:1<0,1,0.0001>-Gain meter
slider14:0.85<0,1,0.001>-Curve X4
slider15:0.90<0,1,0.001>-Curve Y4
slider16:0.88<0,1,0.001>-Curve X5
slider17:0.93<0,1,0.001>-Curve Y5
slider18:0.91<0,1,0.001>-Curve X6
slider19:0.95<0,1,0.001>-Curve Y6
slider20:0.94<0,1,0.001>-Curve X7
slider21:0.97<0,1,0.001>-Curve Y7
slider22:0.97<0,1,0.001>-Curve X8
slider23:0.99<0,1,0.001>-Curve Y8
slider24:0<-1,1,0.001>-Curve T1
slider25:0<-1,1,0.001>-Curve T2
slider26:0<-1,1,0.001>-Curve T3
slider27:0<-1,1,0.001>-Curve T4
slider28:0<-1,1,0.001>-Curve T5
slider29:0<-1,1,0.001>-Curve T6
slider30:0<-1,1,0.001>-Curve T7
slider31:0<-1,1,0.001>-Curve T8
slider32:0<-1,1,0.001>-Curve T9
slider33:3<1,8,1>-Curve Points
slider34:0<0,2,1{MIDI,Sidechain,Beat}>Trigger
slider35:-24<-60,0,0.1>Sidechain Threshold (dB)
slider36:2<0,8,1{1/64,1/32,1/16,1/8,1/4,1/2,1 Bar,2 Bars,4 Bars}>Trigger Every
in_pin:left input
in_pin:right input
in_pin:sidechain left
in_pin:sidechain right
out_pin:left output
out_pin:right output
@init
ext_noinit = 1;
phase = 2;
gain = 1;
write_pos = sample_pos = 0;
event_offsets = 200000;
event_count = 0;
PTS = 300000;      // x,y of the shape's points, (0,0) and (1,1) included
TNS = 300100;      // one tension per segment
TBL = 301000;      // the shape, sampled at 1025 points
TBL_N = 1024;
shape_sum = -1;
last_beat = -1;
last_sc = 0;
@block
event_count = event_read = 0;
while (midirecv(ofs, m1, m2, m3)) (
  (m1 & 240) == 144 && m3 > 0 && slider34 < 0.5 && event_count < 4096
    && (slider1 >= 128 || m2 == slider1) ? (
    event_offsets[event_count] = ofs;
    event_count += 1;
  );
  midisend(ofs, m1, m2, m3);
);
// "Beat": retrigger on a division of the timeline, like a dotted pattern would
slider34 >= 1.5 && (play_state & 1) ? (
  trig_beats = 0.0625 * (2 ^ slider36);
  b = floor(beat_position / trig_beats);
  b != last_beat ? (phase = 0; last_beat = b);
) : last_beat = -1;
sample_pos = 0;
delay_samples = min(99999, floor(slider4 * 0.001 * srate + 0.5));
pdc_delay = delay_samples;
pdc_bot_ch = 0;
pdc_top_ch = 2;
phase_step = tempo / (60 * srate * max(0.0625, slider3));
down_coeff = 1 - exp(-1 / (max(0.1, slider5) * 0.001 * srate));
up_coeff = 1 - exp(-1 / (max(0.1, slider6) * 0.001 * srate));
threshold = 10 ^ (slider35 / 20);
// Resample the shape only when it has moved: the points, the tensions and the
// point count, each weighted so that two different shapes do not share a sum.
sum = slider33 * 1.7
  + slider7 * 2.3 + slider8 * 3.1 + slider9 * 4.1 + slider10 * 5.3
  + slider11 * 6.7 + slider12 * 7.9 + slider14 * 9.1 + slider15 * 10.3
  + slider16 * 11.7 + slider17 * 13.1 + slider18 * 14.3 + slider19 * 15.7
  + slider20 * 17.1 + slider21 * 18.3 + slider22 * 19.7 + slider23 * 21.1
  + slider24 * 22.3 + slider25 * 23.7 + slider26 * 25.1 + slider27 * 26.3
  + slider28 * 27.7 + slider29 * 29.1 + slider30 * 30.3 + slider31 * 31.7
  + slider32 * 33.1;
sum != shape_sum ? (
  shape_sum = sum;
  np = max(1, min(8, floor(slider33 + 0.5)));
  PTS[0] = 0; PTS[1] = 0;
  // X1-X3 keep their old 0.01..0.98 range; the rack places points across the
  // whole width, so read them the way it draws them
  PTS[2] = (slider7 - 0.01) / 0.97;  PTS[3] = slider8;
  PTS[4] = (slider9 - 0.01) / 0.97;  PTS[5] = slider10;
  PTS[6] = (slider11 - 0.01) / 0.97; PTS[7] = slider12;
  PTS[8] = slider14; PTS[9] = slider15;
  PTS[10] = slider16; PTS[11] = slider17;
  PTS[12] = slider18; PTS[13] = slider19;
  PTS[14] = slider20; PTS[15] = slider21;
  PTS[16] = slider22; PTS[17] = slider23;
  PTS[(np + 1) * 2] = 1; PTS[(np + 1) * 2 + 1] = 1;
  TNS[0] = slider24; TNS[1] = slider25; TNS[2] = slider26;
  TNS[3] = slider27; TNS[4] = slider28; TNS[5] = slider29;
  TNS[6] = slider30; TNS[7] = slider31; TNS[8] = slider32;
  // left to right, so a point can never pass the one before it
  i = 1;
  loop(np,
    PTS[i * 2] = max(PTS[(i - 1) * 2] + 0.001, min(0.999, PTS[i * 2]));
    i += 1;
  );
  k = 0; s = 0;
  loop(TBL_N + 1,
    t = k / TBL_N;
    while (s < np && PTS[(s + 1) * 2] < t) (s += 1);
    x0 = PTS[s * 2]; y0 = PTS[s * 2 + 1];
    x1 = PTS[(s + 1) * 2]; y1 = PTS[(s + 1) * 2 + 1];
    u = x1 > x0 ? max(0, min(1, (t - x0) / (x1 - x0))) : 1;
    // tension bends the segment as a symmetric bow, like Ableton's: a superellipse arc,
    // x^p + (1 - y)^p = 1 (mirrored for the other way), p from 1 (straight) to 3 at full
    // tension. A power curve (u ^ 8 at full) hugged one end and shot up at the other.
    tn = TNS[s];
    pw = 3 ^ abs(tn);
    tn > 0 ? (
      bent = 1 - (1 - u ^ pw) ^ (1 / pw);
    ) : (
      bent = (1 - (1 - u) ^ pw) ^ (1 / pw);
    );
    TBL[k] = y0 + (y1 - y0) * bent;
    k += 1;
  );
);
abs(gain - slider13) > 0.0001 ? (slider13 = gain; sliderchange(slider13));
@sample
// a chord puts several notes on one offset: take them all, or the rest of the block is missed
while (event_read < event_count && event_offsets[event_read] <= sample_pos) (
  phase = 0;
  event_read += 1;
);
// "Sidechain": the rising edge of the key input, once the shape has run out
slider34 >= 0.5 && slider34 < 1.5 ? (
  sc = max(abs(spl2), abs(spl3));
  sc > threshold && last_sc <= threshold && phase >= 1 ? phase = 0;
  last_sc = sc;
);
sample_pos += 1;
phase = min(2, phase + phase_step);
curve = phase >= 1 ? 1 : TBL[floor(phase * TBL_N)];
target = 1 - slider2 * (1 - min(1, max(0, curve)));
gain += (target - gain) * (target < gain ? down_coeff : up_coeff);
buf_l = write_pos;
buf_r = 100000 + write_pos;
buf_l[0] = spl0;
buf_r[0] = spl1;
read_pos = (write_pos - delay_samples + 100000) % 100000;
read_l = read_pos;
read_r = 100000 + read_pos;
spl0 = read_l[0] * gain;
spl1 = read_r[0] * gain;
write_pos = (write_pos + 1) % 100000;
]]
}
