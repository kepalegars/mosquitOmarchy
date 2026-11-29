-- Tuner: the pitch of what plays through the track (a guitar, a bass, a voice), shown in the rack as
-- the nearest note and how many cents off it is. Pitch by YIN (de Cheveigne & Kawahara, "YIN, a
-- fundamental frequency estimator for speech and music", 2002), written here from the paper: the
-- difference function, its cumulative mean normalization, the first dip under a threshold, refined
-- by a parabola through the raw difference. It runs on the audio low-passed and decimated to about
-- 12 kHz (30 Hz .. 1.5 kHz is what it looks for), a new reading every 43 ms or so.

local jsfx = [[desc:Tuner (FXDR)
//tags: tuner pitch FX Device Rack
slider1:440<400,480,0.1>Reference (Hz)
slider2:0<0,1,1{Off,On}>Mute
slider3:0<0,20000,0.0001>-Frequency
slider4:0<0,1,0.0001>-Clarity
slider5:0<0,1,0.0001>-Level
slider6:0<-24,24,0.1>Input Gain
in_pin:left input
in_pin:right input
out_pin:left output
out_pin:right output
@init
ext_noinit = 1;
D = max(1, floor(srate / 12000 + 0.5));   // decimation
SR = srate / D;
W = 1024;                                  // the window, decimated samples
MAXLAG = min(1000, ceil(SR / 30));         // lowest: 30 Hz
MINLAG = max(2, floor(SR / 1500));         // highest: 1.5 kHz
N = W + MAXLAG + 2;
RING = 0; LIN = 4096; DF = 8192; CM = 12288;
pos = 0; filled = 0; hop = 0; k = 0;
// two biquad low-passes at a third of the decimated rate (Butterworth, cascaded)
fc = SR / 3;
w0 = 2 * $pi * fc / srate; cw = cos(w0); al = sin(w0) / (2 * 0.7071);
b0 = (1 - cw) / 2 / (1 + al); b1 = (1 - cw) / (1 + al); b2 = b0;
a1 = -2 * cw / (1 + al); a2 = (1 - al) / (1 + al);
x1 = x2 = y1 = y2 = u1 = u2 = v1 = v2 = 0;
input_gain = 10 ^ (slider6 / 20);

function analyze() local(i, j, t, s, sum, run, best, found, tau, a, b, c, den, sh, lvl) (
  // the window, oldest first
  i = 0; j = (pos - N + 2 * N) % N;
  loop(N, LIN[i] = RING[j]; i += 1; j = (j + 1) % N);
  lvl = 0; i = 0; loop(W, lvl += LIN[i] * LIN[i]; i += 1); lvl = sqrt(lvl / W);
  slider5 = lvl;
  lvl < 0.002 ? ( slider3 = 0; slider4 = 0; ) : (
    // difference function and its cumulative mean normalization
    DF[0] = 0; CM[0] = 1; run = 0;
    t = 1;
    loop(MAXLAG,
      s = 0; i = 0;
      loop(W, sh = LIN[i] - LIN[i + t]; s += sh * sh; i += 1);
      DF[t] = s; run += s;
      CM[t] = run > 0 ? s * t / run : 1;
      t += 1;
    );
    // the first dip under the threshold (then down to its bottom), else the deepest one if clear enough
    found = 0; tau = MINLAG;
    while (!found && tau < MAXLAG - 1) (
      CM[tau] < 0.15 ? (
        while (tau + 1 < MAXLAG - 1 && CM[tau + 1] < CM[tau]) (tau += 1);
        found = 1;
      ) : tau += 1;
    );
    !found ? (
      best = MINLAG; t = MINLAG;
      loop(MAXLAG - 1 - MINLAG, CM[t] < CM[best] ? best = t; t += 1);
      CM[best] < 0.35 ? (tau = best; found = 1);
    );
    found ? (
      a = DF[tau - 1]; b = DF[tau]; c = DF[tau + 1];
      den = a - 2 * b + c;
      sh = den > 0 ? 0.5 * (a - c) / den : 0;
      slider3 = SR / (tau + max(-0.5, min(0.5, sh)));
      slider4 = max(0, 1 - CM[tau]);
    ) : ( slider3 = 0; slider4 = 0; );
  );
);
@slider
input_gain = 10 ^ (slider6 / 20);
@sample
// Gain changes the detector feed only. The track's audio passes through at its
// original level, apart from the explicit Mute switch below.
x = (spl0 + spl1) * 0.5 * input_gain;
y = b0 * x + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2; x2 = x1; x1 = x; y2 = y1; y1 = y;
z = b0 * y + b1 * u1 + b2 * u2 - a1 * v1 - a2 * v2; u2 = u1; u1 = y; v2 = v1; v1 = z;
(k += 1) >= D ? (
  k = 0;
  RING[pos] = z; pos = (pos + 1) % N;
  filled = min(N, filled + 1); hop += 1;
);
slider2 >= 0.5 ? (spl0 = 0; spl1 = 0);
@block
filled >= N && hop >= W / 2 ? (hop = 0; analyze());
]]

return {
  id = "tuner", name = "Tuner", category = "Utility",
  description = "A tuner for guitar, bass or anything with a pitch: the nearest note and how many cents off. Input Gain affects detection only.",
  hidden_params = { [2] = true, [3] = true, [4] = true }, view = "tuner",
  units = { [5] = "dB" },               -- (the name is short enough for its cell; the unit goes with the value)
  tuner = { ref = 0, freq = 2, clarity = 3, level = 4 },
  jsfx = jsfx,
}
