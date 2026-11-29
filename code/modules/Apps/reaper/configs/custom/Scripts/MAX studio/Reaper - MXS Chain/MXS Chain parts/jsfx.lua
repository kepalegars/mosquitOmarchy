-- @license MIT
-- The helper JSFX MXS Chain writes into Effects/FX Device Rack/, and the parameter indices it uses
-- to talk to them.

local ctx = ...
local r, U = ctx.r, ctx.U

local JS_DIR = r.GetResourcePath() .. "/Effects/FX Device Rack"
local JS_MACRO = "JS:FX Device Rack/fxdr_macros"
local JS_CHAIN = "JS:FX Device Rack/fxdr_chain"
local JS_SC = "JS:FX Device Rack/fxdr_sidechain"
local JS_GAIN = "JS:FX Device Rack/fxdr_gain"
local GMEM = "FXDR"          -- shared memory our JSFX publish meter data to
-- sidechain JSFX parameter indices
local SCP = { GAIN = 0, MIX = 1, EQ = 2, TYPE = 3, FREQ = 4, Q = 5, EQGAIN = 6, LISTEN = 7, CH = 8 }
local SC_TYPES = { "Low Shelf", "Peak", "High Shelf", "Low Pass", "Band Pass", "High Pass" }
local MACRO_COUNT = 16
local MACRO_SELECTOR = 16          -- parameter index of the chain selector
-- chain mixer parameter indices
local MX = { VOL = 0, PAN = 1, ACT = 2, SOLO = 3, SOLOMUTE = 4, SEL = 5, ZLO = 6, ZHI = 7, FLO = 8, FHI = 9 }

local function install_jsfx()
  local macros = { "desc:FXDR Macros", "//tags: utility FX Device Rack", "// Macro controls for FX Device Rack racks." }
  for i = 1, MACRO_COUNT do macros[#macros + 1] = ("slider%d:0<0,127,0.01>Macro %d"):format(i, i) end
  macros[#macros + 1] = "slider17:0<0,127,1>Chain Selector"
  macros[#macros + 1] = "slider18:0<0,16,1>-Chain Selector Macro"
  for _, line in ipairs({ "in_pin:left input", "in_pin:right input", "out_pin:left output", "out_pin:right output",
    "@init", "ext_noinit = 1;",
    "@block",
    "// chain selector mapped to a macro: follow it",
    "slider18 >= 1 ? ( v = floor(slider(slider18) + 0.5); v != slider17 ? ( slider17 = v; sliderchange(slider17); ); );",
  }) do macros[#macros + 1] = line end

  local chain = [[
desc:FXDR Chain Mixer
//tags: utility FX Device Rack
// Chain volume / pan / activator / solo / chain-select zone for FX Device Rack racks.
slider1:0<-70,6,0.1>Volume (dB)
slider2:0<-50,50,1>Pan
slider3:1<0,1,1{Off,On}>Chain Activator
slider4:0<0,1,1{Off,On}>Solo
slider5:0<0,1,1{No,Yes}>-Muted by Solo
slider6:0<0,127,1>-Chain Selector
slider7:0<0,127,1>-Zone Low
slider8:127<0,127,1>-Zone High
slider9:0<0,127,1>-Fade Low
slider10:0<0,127,1>-Fade High
in_pin:left input
in_pin:right input
out_pin:left output
out_pin:right output
@init
gl = gr = 1;
@block
g = slider1 <= -70 ? 0 : 10 ^ (slider1 / 20);
(slider3 < 0.5 || slider5 >= 0.5) ? g = 0;
s = slider6; lo = slider7; hi = slider8;
z = 1;
s < lo || s > hi ? z = 0 : (
  slider9 > 0 && s < lo + slider9 ? z = (s - lo + 1) / (slider9 + 1);
  slider10 > 0 && s > hi - slider10 ? z = min(z, (hi - s + 1) / (slider10 + 1));
);
tgl = g * z * (slider2 > 0 ? 1 - slider2 / 50 : 1);
tgr = g * z * (slider2 < 0 ? 1 + slider2 / 50 : 1);
k = 1 - exp(-1 / (0.005 * srate));
@sample
gl += (tgl - gl) * k;
gr += (tgr - gr) * k;
spl0 *= gl;
spl1 *= gr;
]]
  r.RecursiveCreateDirectory(JS_DIR, 0)
  local function write(name, content) U.write(JS_DIR .. "/" .. name, content) end
  -- the meter slot the Gain, the Meter and the Compressor claim in gmem (their @init and @block parts):
  -- one of their own, taken over from an instance that has been gone for a second
  local function claim(n, owner_base, beat_base)
    local sl = "slider" .. n
    return ([[%s < 1 ? ( %s = floor(rand(3998)) + 1; sliderchange(%s); );
slot_owner = floor(rand(1000000000)) + 1;
slot_owner_base = %d; slot_heartbeat_base = %d;
]]):format(sl, sl, sl, owner_base, beat_base), ([[slot_now = time_precise();
slot = floor(%s + 0.5);
(slot < 1 || slot > 3998 || (gmem[slot_owner_base + slot] != slot_owner && gmem[slot_heartbeat_base + slot] > slot_now - 1)) ? (
  slot = floor(rand(3998)) + 1;
  attempts = 0;
  while (gmem[slot_heartbeat_base + slot] > slot_now - 1 && attempts < 3998) ( slot = slot %% 3998 + 1; attempts += 1; );
  %s = slot; sliderchange(%s);
);
gmem[slot_owner_base + slot] = slot_owner;
gmem[slot_heartbeat_base + slot] = slot_now;
]]):format(sl, sl, sl)
  end
  local gain_init, gain_block = claim(4, 70000, 74000)
  local comp_init, comp_block = claim(14, 80000, 84000)
  local meter_init, meter_block = claim(1, 70000, 74000)
  -- choke groups for drum racks: a note in a group cuts the other notes of that group
  local choke = { "desc:FXDR Choke Groups", "//tags: MIDI drum choke FX Device Rack",
    "// One slider per MIDI note: its choke group (0 = none). A note-on in a group sends note-offs to the",
    "// ringing notes of the group (itself too: a one-shot played again starts over, it doesn't stack); note-offs",
    "// of grouped notes are dropped, so one-shots ring until choked." }
  for n = 0, 127 do choke[#choke + 1] = ("slider%d:0<0,16,1>-Note %d choke group"):format(n + 1, n) end
  for _, line in ipairs({ "in_pin:none", "out_pin:none", "@init", "ext_noinit = 1;", "ring = 0;", "@block",
    "while (midirecv(ofs, m1, m2, m3)) (",
    "  st = m1 & 0xF0; ch = m1 & 0x0F;",
    "  st == 0x90 && m3 > 0 ? (",
    "    g = slider(m2 + 1);",
    "    g > 0 ? (",
    "      i = 0;",
    "      loop(128, ring[i] && slider(i + 1) == g ? ( midisend(ofs, 0x80 | ch, i, 0); ring[i] = 0; ); i += 1; );",
    "      ring[m2] = 1;",
    "    );",
    "    midisend(ofs, m1, m2, m3);",
    "  ) : (st == 0x80 || st == 0x90) && slider(m2 + 1) > 0 ? (",
    "    0;",
    "  ) : midisend(ofs, m1, m2, m3);",
    ");" }) do choke[#choke + 1] = line end
  write("fxdr_choke", table.concat(choke, "\n") .. "\n")
  -- a drum rack pad that holds an instrument other than RS5k ("Group into drum rack"): the pad's track
  -- gets all the MIDI bus's notes, so this lets only the pad's own note through, played as another note
  -- (an instrument sounds at its own pitch, so a pad on C1 plays the synth's middle C by default)
  write("fxdr_pad_note", [[
desc:FXDR Pad Note
//tags: MIDI drum utility FX Device Rack
// Only the pad's note reaches the instrument, sent on as "Play as". Other MIDI (CC, pitch bend) passes.
slider1:36<0,127,1>Pad note
slider2:60<0,127,1>Play as
in_pin:none
out_pin:none
@init
ext_noinit = 1;
@block
while (midirecv(ofs, m1, m2, m3)) (
  st = m1 & 0xF0;
  (st == 0x80 || st == 0x90 || st == 0xA0) ? (
    m2 == slider1 ? midisend(ofs, m1, slider2, m3);
  ) : midisend(ofs, m1, m2, m3);
);
]])
  -- a drum rack's pad preview: the Rack's play buttons send their notes through gmem (one slot per drum
  -- rack, from 500000 on); placed at the start of the MIDI bus, they reach the pads as the keyboard does
  write("fxdr_pad_preview", [[
desc:FXDR Pad Preview
//tags: MIDI utility FX Device Rack
// Plays the MXS Chain's pad previews into this track (a drum rack's MIDI bus). MIDI passes through.
options:gmem=FXDR
slider1:0<0,999,1>-Slot
in_pin:none
out_pin:none
@init
ext_noinit = 1;
base = 500000 + slider1 * 256; rd = gmem[base];
@slider
base = 500000 + slider1 * 256; rd = gmem[base];
// Also plays what the drum rack's own track forwards (FXDR MIDI Forward, "track as MIDI bus"; from 2000000
// on, 1024 a slot: a ring of 80 x message + its time on the timeline), each at its time while playing (the
// forwarding track may be processed ahead of time), and counts every note-on it passes per note at +768 (the
// Rack lights the pads by them, empty ones too).
fb = 2000000 + slider1 * 1024; frd = gmem[fb]; npend = 0; PEND = 10000;
@block
fb = 2000000 + slider1 * 1024;
function act(st, nn, vel) ( (st & 0xF0) == 0x90 && vel > 0 && slider1 >= 1 ? gmem[fb + 768 + (nn & 127)] += 1; );
while (midirecv(ofs, m1, m2, m3)) ( act(m1, m2, m3); midisend(ofs, m1, m2, m3); );
slider1 >= 1 ? (
  wr = gmem[base];
  wr - rd > 80 ? rd = wr - 80;
  wr < rd ? rd = wr;
  while (rd < wr) (
    i = base + 1 + (rd % 80) * 3;
    act(gmem[i], gmem[i + 1], gmem[i + 2]);
    midisend(0, gmem[i], gmem[i + 1], gmem[i + 2]);
    rd += 1;
  );
  fwr = gmem[fb];
  fwr - frd > 80 ? frd = fwr - 80;
  fwr < frd ? frd = fwr;
  while (frd < fwr) (
    i = fb + 1 + (frd % 80) * 4;
    npend < 256 ? ( j = PEND + npend * 4; j[0] = gmem[i]; j[1] = gmem[i + 1]; j[2] = gmem[i + 2]; j[3] = gmem[i + 3]; npend += 1; );
    frd += 1;
  );
  // due now (or no time: live, stopped): out at its offset in this block; later ones wait
  playing = play_state & 1;
  k = 0; keep = 0;
  while (k < npend) (
    j = PEND + k * 4;
    off = (playing && j[3] >= 0) ? floor((j[3] - play_position) * srate + 0.5) : 0;
    off < samplesblock || !playing || off > srate * 2 ? (
      act(j[0], j[1], j[2]);
      midisend(max(0, min(samplesblock - 1, off)), j[0], j[1], j[2]);
    ) : (
      q = PEND + keep * 4; q[0] = j[0]; q[1] = j[1]; q[2] = j[2]; q[3] = j[3]; keep += 1;
    );
    k += 1;
  );
  npend = keep;
);
]])
  -- "track as MIDI bus": at the end of each pad's chain, the MIDI stops (else it goes up to the drum rack's
  -- track with the pad's audio, and is forwarded to the bus again: a loop)
  write("fxdr_midi_stop", [[
desc:FXDR MIDI Stop
//tags: MIDI utility FX Device Rack
// The MIDI ends here: nothing goes on to the parent track (audio passes).
in_pin:left input
in_pin:right input
out_pin:left output
out_pin:right output
@block
while (midirecv(ofs, m1, m2, m3)) ( 0; );
]])
  -- "track as MIDI bus": on the drum rack's own track, its MIDI (the keyboard, its clips) on to the MIDI bus --
  -- a send from a folder to its own children doesn't play (a loop)
  write("fxdr_midi_fwd", [[
desc:FXDR MIDI Forward
//tags: MIDI utility FX Device Rack
// On a drum rack's track: the MIDI it gets (the keyboard, its clips) goes on to the drum rack's MIDI bus,
// to its FXDR Pad Preview (gmem, the same slot). MIDI passes through.
options:gmem=FXDR
slider1:0<0,999,1>-Slot
in_pin:none
out_pin:none
// What the bus plays comes back up to this track (a folder hears its children's MIDI, the pads pass it on):
// a message this track forwarded that comes back within four blocks (20 ms at least) is that echo, not forwarded again.
// Each goes with its time on the timeline while playing (this track may be processed ahead of the bus).
@init
now = 0;
@block
fb = 2000000 + slider1 * 1024;
while (midirecv(ofs, m1, m2, m3)) (
  k = 1000 + (m1 & 127) * 128 + (m2 & 127);
  t = now + ofs;
  // (k[0]: the time it was last forwarded, + 1 -- 0 is "never")
  slider1 >= 1 && !(k[0] > 0 && t + 1 - k[0] <= max(samplesblock * 4, srate * 0.02)) ? (
    w = gmem[fb];
    i = fb + 1 + (w % 80) * 4;
    gmem[i] = m1; gmem[i + 1] = m2; gmem[i + 2] = m3;
    gmem[i + 3] = (play_state & 1) ? play_position + ofs / srate : -1;
    gmem[fb] = w + 1;
    k[0] = t + 1;
  );
  midisend(ofs, m1, m2, m3);
);
now += samplesblock;
]])
  write("fxdr_macros", table.concat(macros, "\n") .. "\n")
  write("fxdr_chain", chain)
  write("fxdr_gain", [[
desc:Gain (FXDR)
//tags: utility gain FX Device Rack
// Clean, smoothed gain (-inf..+24 dB) with phase invert, stereo width (0..200 %) or mid/side
// balance, and an output meter.
// "%" shows the gain as linear amplitude (100 % = 0 dB).
options:gmem=FXDR
slider1:0<0,1,1{Off,On}>Phase
slider2:0<-72,24,0.01>Gain
slider3:0<0,1,1{dB,%}>mode
slider4:0<0,4000,1>-Meter Slot
slider5:100<0,200,1>Width
slider6:0<0,1,1{Width,Mid/Side}>-Width mode
slider7:0<-100,100,1>Mid/Side
in_pin:left input
in_pin:right input
out_pin:left output
out_pin:right output
@init
]] .. gain_init .. [[
g = tg;
mg = 1; sg = 1;
@slider
tg = slider2 <= -72 ? 0 : 10 ^ (slider2 / 20);
slider1 >= 0.5 ? tg = -tg;
slider6 < 0.5 ? (
  tmg = 1; tsg = slider5 / 100;
) : (
  v = slider7 / 100;                 // (left: the mid alone at -100, right: the side alone at +100)
  tsg = v < 0 ? 1 + v : 1;
  tmg = v > 0 ? 1 - v : 1;
);
@block
k = 1 - exp(-1 / (0.005 * srate));
]] .. gain_block .. [[
base = 1000 + slider4 * 2;
@sample
g += (tg - g) * k;
mg += (tmg - mg) * k;
sg += (tsg - sg) * k;
mid = (spl0 + spl1) * 0.5 * mg;
side = (spl0 - spl1) * 0.5 * sg;
spl0 = (mid + side) * g;
spl1 = (mid - side) * g;
a = abs(spl0); a > gmem[base] ? gmem[base] = a;
a = abs(spl1); a > gmem[base + 1] ? gmem[base + 1] = a;
]])
  -- FXDR reverb uses the Sampler.Verb device view.
  write("fxdr_reverb", [==[
desc:Reverb (FXDR)
//tags: reverb FX Device Rack
// Reverb controls include: input Lo / Hi Cut, predelay, early reflections (Shape, Spin),
// a diffusion network (8-line feedback delay network after input diffusers: Size, Decay, Density,
// Scale, Hi / Lo shelf damping, Chorus, Freeze / Flat / Cut), Stereo width, Reflect / Diffuse levels,
// Dry/Wet and Quality (Eco: no modulation; Normal: Spin and Chorus; High: the Chorus at full depth).
slider1:2.5<0.5,250,0.01>Predelay (ms)
slider2:1<0,1,1{Off,On}>Lo Cut
slider3:90<20,18000,1>Lo Cut Freq (Hz)
slider4:1<0,1,1{Off,On}>Hi Cut
slider5:7500<20,20000,1>Hi Cut Freq (Hz)
slider6:1<0,1,1{Off,On}>Spin
slider7:0.3<0.07,1.3,0.001>Spin Rate (Hz)
slider8:2<0,55,0.01>Spin Amount
slider9:0.5<0,1,0.001>Shape
slider10:100<0.22,500,0.01>Size
slider11:100<0,120,0.1>Stereo
slider12:2000<200,60000,1>Decay Time (ms)
slider13:1<0,1,1{Off,On}>Hi Shelf
slider14:4500<20,16000,1>Hi Shelf Freq (Hz)
slider15:0.7<0.2,1,0.001>Hi Shelf Gain
slider16:1<0,1,1{Off,On}>Lo Shelf
slider17:90<20,15000,1>Lo Shelf Freq (Hz)
slider18:0.75<0.2,1,0.001>Lo Shelf Gain
slider19:0<0,1,1{Off,On}>Freeze
slider20:1<0,1,1{Off,On}>Flat
slider21:1<0,1,1{Off,On}>Cut
slider22:60<0.1,96,0.1>Density (%)
slider23:50<5,100,0.1>Scale (%)
slider24:1<0,1,1{Off,On}>Chorus
slider25:0.02<0.01,8,0.001>Chorus Rate (Hz)
slider26:0.5<0.01,4,0.001>Chorus Amount
slider27:0<-30,6,0.1>Reflect (dB)
slider28:0<-30,6,0.1>Diffuse (dB)
slider29:50<0,100,0.1>Dry/Wet (%)
slider30:1<0,2,1{Eco,Normal,High}>Quality
in_pin:left input
in_pin:right input
out_pin:left output
out_pin:right output
@init
// memory: predelay + early reflections (stereo), 8 input allpasses, 8 delay lines
PDN = ceil(0.9 * srate) + 8;
APN = ceil(0.025 * srate) + 4;
LN = ceil(0.42 * srate) + 8;
pdL = 0; pdR = PDN;
ap0 = 2 * PDN;
fdn0 = ap0 + 8 * APN;
memset(0, 0, fdn0 + 8 * LN);
pdw = 0; apw = 0; fw = 0;
// tap times (ms at size 100) and line lengths (ms at size 100)
ert = fdn0 + 8 * LN + 16; ert[0] = 3.1; ert[1] = 7.3; ert[2] = 11.9; ert[3] = 17.3; ert[4] = 23.9; ert[5] = 31.1; ert[6] = 39.7; ert[7] = 49.3;
lnm = ert + 8; lnm[0] = 31.7; lnm[1] = 37.3; lnm[2] = 41.9; lnm[3] = 47.3; lnm[4] = 53.9; lnm[5] = 59.1; lnm[6] = 67.7; lnm[7] = 73.3;
apm = lnm + 8; apm[0] = 4.77; apm[1] = 3.59; apm[2] = 12.73; apm[3] = 9.31; apm[4] = 5.13; apm[5] = 3.97; apm[6] = 11.87; apm[7] = 8.63;
len = apm + 8; gl = len + 8; hs = gl + 8; ls = hs + 8; o = ls + 8; apl = o + 8; ergain = apl + 8;
memset(len, 0, 64);
lcL = lcR = hcL = hcR = lcL2 = lcR2 = hcL2 = hcR2 = 0;
cph = 0; sph = 0;
hh = ergain + 8;
// read with linear interpolation, d samples back
function rd(base, n, w, d) local(pos, i0, fr, va, vb) (
  pos = w - d; pos < 0 ? (pos += n);
  i0 = floor(pos); fr = pos - i0;
  va = base[i0]; vb = base[(i0 + 1) % n];
  va + (vb - va) * fr;
);
@slider
pd = max(1, slider1 * 0.001 * srate);
sz = slider10 / 100;
i = 0; loop(8,
  len[i] = max(2, min(LN - 8, lnm[i] * sz * 0.001 * srate));
  apl[i] = max(1, min(APN - 2, apm[i] * slider23 / 50 * 0.001 * srate));
  i += 1;
);
t60 = slider12 * 0.001 * 1.16;   // (calibrated: the measured RT60 matches the Decay Time)
i = 0; loop(8, gl[i] = 10 ^ (-3 * len[i] / (t60 * srate)); i += 1; );
apg = slider22 / 100 * 0.72;
// one-pole coefficients
a_lc = 1 - exp(-2 * $pi * slider3 / srate);
a_hc = 1 - exp(-2 * $pi * min(slider5, srate * 0.45) / srate);
a_hs = 1 - exp(-2 * $pi * min(slider14, srate * 0.45) / srate);
a_ls = 1 - exp(-2 * $pi * slider17 / srate);
// early reflections: gains fall faster with Shape
i = 0; loop(8, ergain[i] = exp(-i * (0.08 + slider9 * 0.55)) * 0.35; i += 1; );
er_sz = 0.35 + 0.65 * min(sz, 3.7);
refl = 10 ^ (slider27 / 20);
diff = 10 ^ (slider28 / 20);
wet = slider29 / 100;
st = slider11 / 100;
frz = slider19 >= 0.5;
flat_ = frz && slider20 >= 0.5;
cutin = frz && slider21 >= 0.5;
q = floor(slider30 + 0.5);
cho = slider24 >= 0.5 && q > 0;
spin = slider6 >= 0.5 && q > 0;
ch_d = slider26 * 0.001 * srate;
ch_w = 2 * $pi * slider25 / srate;
sp_d = slider8 * 0.0004 * srate;
sp_w = 2 * $pi * slider7 / srate;
@sample
xl = spl0; xr = spl1;
// input filters (12 dB / oct: two one-poles)
slider2 >= 0.5 ? (
  lcL += a_lc * (xl - lcL); xl -= lcL; lcL2 += a_lc * (xl - lcL2); xl -= lcL2;
  lcR += a_lc * (xr - lcR); xr -= lcR; lcR2 += a_lc * (xr - lcR2); xr -= lcR2;
);
slider4 >= 0.5 ? (
  hcL += a_hc * (xl - hcL); hcL2 += a_hc * (hcL - hcL2); xl = hcL2;
  hcR += a_hc * (xr - hcR); hcR2 += a_hc * (hcR - hcR2); xr = hcR2;
);
cutin ? ( xl = 0; xr = 0; );
// predelay buffer (the early reflections tap it too)
pdL[pdw] = xl; pdR[pdw] = xr;
pl = rd(pdL, PDN, pdw, pd); pr = rd(pdR, PDN, pdw, pd);
// early reflections
sph += sp_w; sph > 2 * $pi ? (sph -= 2 * $pi);
erl = 0; err = 0;
i = 0; loop(8,
  dt = pd + ert[i] * er_sz * 0.001 * srate;
  spin ? (dt += sp_d * (1 + sin(sph + i * 0.785)));
  dt = min(dt, PDN - 4);
  (i & 1) ? (
    erl += ergain[i] * rd(pdR, PDN, pdw, dt) * 0.6; err += ergain[i] * rd(pdL, PDN, pdw, dt);
  ) : (
    erl += ergain[i] * rd(pdL, PDN, pdw, dt); err += ergain[i] * rd(pdR, PDN, pdw, dt) * 0.6;
  );
  i += 1;
);
pdw += 1; pdw >= PDN ? (pdw = 0);
// input diffusion: 4 allpasses per side (Density = their feedback, Scale = their lengths)
tl = pl + erl * (1 - slider9) * 0.5; tr_ = pr + err * (1 - slider9) * 0.5;
i = 0; loop(4,
  b = ap0 + i * APN;
  pos = apw - apl[i]; pos < 0 ? (pos += APN);
  dly = b[pos];
  v = tl - apg * dly; tl = dly + apg * v; b[apw] = v;
  b = ap0 + (i + 4) * APN;
  pos = apw - apl[i + 4]; pos < 0 ? (pos += APN);
  dly = b[pos];
  v = tr_ - apg * dly; tr_ = dly + apg * v; b[apw] = v;
  i += 1;
);
apw += 1; apw >= APN ? (apw = 0);
// the delay network: read (chorus modulates the lengths), damp, mix (Hadamard), feed back
cph += ch_w; cph > 2 * $pi ? (cph -= 2 * $pi);
i = 0; loop(8,
  d = len[i];
  // (frozen: whole-sample, unmodulated lengths - nothing is lost, the sound holds)
  frz ? (d = floor(d)) : cho ? (d += ch_d * (1 + sin(cph + i * 0.785)) * (q == 2 ? 1 : 0.6));
  v = rd(fdn0 + i * LN, LN, fw, d);
  !flat_ ? (
    slider13 >= 0.5 ? ( hs[i] += a_hs * (v - hs[i]); v = hs[i] + slider15 * (v - hs[i]); );
    slider16 >= 0.5 ? ( ls[i] += a_ls * (v - ls[i]); v = (v - ls[i]) + slider18 * ls[i]; );
  );
  o[i] = v;
  i += 1;
);
// 8-point Hadamard (butterflies), normalized
a0 = o[0] + o[1]; a1 = o[0] - o[1]; a2 = o[2] + o[3]; a3 = o[2] - o[3];
a4 = o[4] + o[5]; a5 = o[4] - o[5]; a6 = o[6] + o[7]; a7 = o[6] - o[7];
b0 = a0 + a2; b1 = a1 + a3; b2 = a0 - a2; b3 = a1 - a3;
b4 = a4 + a6; b5 = a5 + a7; b6 = a4 - a6; b7 = a5 - a7;
h0 = b0 + b4; h1 = b1 + b5; h2 = b2 + b6; h3 = b3 + b7;
h4 = b0 - b4; h5 = b1 - b5; h6 = b2 - b6; h7 = b3 - b7;
hh[0] = h0; hh[1] = h1; hh[2] = h2; hh[3] = h3; hh[4] = h4; hh[5] = h5; hh[6] = h6; hh[7] = h7;
k = 0.35355339;
inl = tl * 0.5; inr = tr_ * 0.5;
i = 0; loop(8,
  hv = hh[i] * k;
  g = (frz ? 1 : gl[i]);
  (fdn0 + i * LN)[fw] = hv * g + ((i & 1) ? inr : inl);
  i += 1;
);
fw += 1; fw >= LN ? (fw = 0);
dl = (o[0] - o[3] + o[4] - o[7]) * 0.5;
dr = (o[1] - o[2] + o[5] - o[6]) * 0.5;
// output: stereo width, levels, dry / wet
wl = erl * refl + dl * diff; wr = err * refl + dr * diff;
m = (wl + wr) * 0.5; sd = (wl - wr) * 0.5 * st;
wl = m + sd; wr = m - sd;
spl0 = spl0 * (1 - wet) + wl * wet;
spl1 = spl1 * (1 - wet) + wr * wet;
]==])
  -- the Compressor: after Compressor (its device view: Sampler.Comp)
  write("fxdr_comp", [==[
desc:Compressor (FXDR)
//tags: dynamics compressor FX Device Rack
// Compressor controls include: Peak / RMS / Expand, Lin / Log envelope, soft knee,
// look-ahead (0 / 1 / 10 ms, latency reported to REAPER), auto release, makeup, dry/wet, and a
// sidechain input on pins 3/4 (fed by the MXS Chain's sidechain panel: source, gain, mix, EQ,
// listen). Stereo-linked. Meters go to the MXS Chain through gmem.
options:gmem=FXDR
slider1:0<-70,0,0.01>Threshold (dB)
slider2:4<1,100,0.01>Ratio
slider3:2<0.01,1000,0.01>Attack (ms)
slider4:50<1,3000,0.1>Release (ms)
slider5:0<0,1,1{Off,On}>Auto Release
slider6:6<0,18,0.1>Knee (dB)
slider7:1<0,2,1{0 ms,1 ms,10 ms}>Look Ahead
slider8:0<0,2,1{Peak,RMS,Expand}>Mode
slider9:1<0,1,1{Lin,Log}>Envelope
slider10:0<-36,36,0.01>Output (dB)
slider11:0<0,1,1{Off,On}>Makeup
slider12:100<0,100,0.1>Dry/Wet (%)
slider13:0<0,1,1{Off,On}>Sidechain
slider14:0<0,4000,1>-Meter Slot
slider15:1<0,2,1{Collapsed,Transfer Curve,Activity}>-Display
slider16:0<0,1,1{GR,Output}>-Activity Shows
in_pin:left input
in_pin:right input
in_pin:sidechain left
in_pin:sidechain right
out_pin:left output
out_pin:right output
@init
]==] .. comp_init .. [==[
BUF = 8192; bufl = 0; bufr = BUF; wp = 0;
e1 = e2 = 0; ms = 0; lastenv = -1;
// the static curve: the gain change (dB) for a level x (dB) - soft knee: a quadratic over thr +- knee/2
function gc(x) local(over, g) (
  over = x - thr;
  g = 0;
  knee > 0 && abs(over) <= knee / 2 ? (
    g = slope * (over + knee / 2) * (over + knee / 2) / (2 * knee);
  ) : over > 0 ? (
    g = slope * over;
  );
  g;
);
// one envelope step towards t: attack while moving away from neutral n, else release
function sm(v, t, n, att, rel) ( abs(t - n) > abs(v - n) ? t + att * (v - t) : t + rel * (v - t); );
@slider
thr = slider1;
ra = slider2 >= 99.99 ? 1000000000 : max(1, slider2);   // (inf : 1 - EEL2 has no 1e9 notation)
// Expand: 1 : 1 .. 1 : 2 (every dB above the threshold comes out as up to 2 dB)
slope = slider8 >= 1.5 ? (1 - 1 / ra) : (1 / ra - 1);
knee = slider6;
aA = exp(-1 / (max(slider3, 0.01) * 0.001 * srate));
aR = exp(-1 / (max(slider4, 1) * 0.001 * srate));
// auto release: a fast stage for short peaks and a slow one that builds up under sustained compression
aRF = exp(-1 / (0.04 * srate)); aSA = exp(-1 / (0.2 * srate)); aSR = exp(-1 / (1.2 * srate));
aRMS = exp(-1 / (0.01 * srate));
logenv = slider9 >= 0.5;
logenv != lastenv ? ( neu = logenv ? 1 : 0; e1 = e2 = neu; lastenv = logenv; );
L = slider7 < 0.5 ? 0 : slider7 < 1.5 ? floor(0.001 * srate + 0.5) : floor(0.01 * srate + 0.5);
pdc_delay = L; pdc_bot_ch = 0; pdc_top_ch = 2;
mk = slider11 >= 0.5 ? -gc(0) : 0;
og = 10 ^ ((slider10 + mk) / 20);
wet = slider12 / 100;
@block
]==] .. comp_block .. [==[
base = 20000 + slider14 * 8;
gmem[base + 5] += 1;
@sample
sc = slider13 >= 0.5;
dl = sc ? spl2 : spl0; dr = sc ? spl3 : spl1;
slider8 >= 0.5 && slider8 < 1.5 ? (
  ms = (dl * dl + dr * dr) * 0.5 * (1 - aRMS) + ms * aRMS;
  lv = sqrt(ms);
) : (
  lv = max(abs(dl), abs(dr));
);
xdb = 20 * log10(max(lv, 0.0000001));
g = gc(xdb);
t = logenv ? 10 ^ (g / 20) : g;
slider5 >= 0.5 ? (
  e1 = sm(e1, t, neu, aA, aRF);
  e2 = sm(e2, e1, neu, aSA, aSR);
  e = abs(e1 - neu) > abs(e2 - neu) ? e1 : e2;
) : (
  e1 = sm(e1, t, neu, aA, aR);
  e = e1;
);
gdb = logenv ? 20 * log10(max(e, 0.0000001)) : e;
// the audio, delayed by the look-ahead (the detector sees it coming)
bufl[wp] = spl0; bufr[wp] = spl1;
rp = wp - L; rp < 0 ? rp += BUF;
xl = bufl[rp]; xr = bufr[rp];
wp += 1; wp >= BUF ? wp = 0;
gl = 10 ^ (gdb / 20) * og;
spl0 = xl * (1 - wet) + xl * gl * wet;
spl1 = xr * (1 - wet) + xr * gl * wet;
// meters (the rack reads and clears them): detector level, output, reduction, boost, input, now
lv > gmem[base] ? gmem[base] = lv;
a = max(abs(spl0), abs(spl1)); a > gmem[base + 1] ? gmem[base + 1] = a;
-gdb > gmem[base + 2] ? gmem[base + 2] = -gdb;
gdb > gmem[base + 3] ? gmem[base + 3] = gdb;
gmem[base + 4] = gdb;
a = max(abs(xl), abs(xr)); a > gmem[base + 6] ? gmem[base + 6] = a;
]==])
  -- the M/S EQ: eight bands as the Band EQ's (ReaEQ's filters, as Sampler.EQ.coefs works them out:
  -- the view draws what it hears), each on both channels, one of them, the mid or the side
  local eq = { "desc:M/S EQ (FXDR)", "//tags: equalizer EQ mid side FX Device Rack" }
  local plan = { { 0, 30, false }, { 1, 80, true }, { 2, 200, true }, { 2, 500, true }, { 2, 1000, true },
    { 2, 2500, true }, { 4, 6000, true }, { 5, 18000, false } }
  for band = 0, 7 do
    local s0, pl = band * 6 + 1, plan[band + 1]
    eq[#eq + 1] = ("slider%d:%d<0,1,1{Off,On}>%d On"):format(s0, pl[3] and 1 or 0, band + 1)
    eq[#eq + 1] = ("slider%d:%d<0,6,1{Low Cut,Low Shelf,Bell,Notch,High Shelf,High Cut,Band Pass}>%d Type"):format(s0 + 1, pl[1], band + 1)
    eq[#eq + 1] = ("slider%d:%d<20,20000,0:log>%d Freq"):format(s0 + 2, pl[2], band + 1)
    eq[#eq + 1] = ("slider%d:0<-20,20,0>%d Gain"):format(s0 + 3, band + 1)
    eq[#eq + 1] = ("slider%d:1.9<0.01,8,0>%d Bandwidth"):format(s0 + 4, band + 1)
    eq[#eq + 1] = ("slider%d:0<0,4,1{Stereo,Left,Right,Mid,Side}>%d Channel"):format(s0 + 5, band + 1)
  end
  eq[#eq + 1] = "slider49:0<-24,24,0>Output"
  eq[#eq + 1] = [==[
in_pin:left input
in_pin:right input
out_pin:left output
out_pin:right output
@init
CF = 0;     // per band: b0 b1 b2 a1 a2 (divided by a0)  (EEL names ignore case: no c, z or k may be these)
ST = 100;   // per band: two states for each of two channels
memset(ST, 0, 32);
fs_ = 0;
function coefs(k, bt, f, g, bw) local(w0, cs, sn, A, S, alpha, sq, X, y, b0, b1, b2, a0, a1, a2) (
  f = max(10, min(f, srate * 0.499)); w0 = 2 * $pi * f / srate; cs = cos(w0); sn = sin(w0);
  A = 10 ^ (g / 40); bw = max(0.01, min(8, bw));
  (bt == 1 || bt == 4) ? (
    S = min(1.2, 1 / (bw * bw));
    alpha = sn / 2 * sqrt(max(0, (A + 1 / A) * (1 / S - 1) + 2)); sq = 2 * sqrt(A) * alpha;
    bt == 1 ? (
      b0 = A * ((A + 1) - (A - 1) * cs + sq); b1 = 2 * A * ((A - 1) - (A + 1) * cs); b2 = A * ((A + 1) - (A - 1) * cs - sq);
      a0 = (A + 1) + (A - 1) * cs + sq; a1 = -2 * ((A - 1) + (A + 1) * cs); a2 = (A + 1) + (A - 1) * cs - sq;
    ) : (
      b0 = A * ((A + 1) + (A - 1) * cs + sq); b1 = -2 * A * ((A - 1) + (A + 1) * cs); b2 = A * ((A + 1) + (A - 1) * cs - sq);
      a0 = (A + 1) - (A - 1) * cs + sq; a1 = 2 * ((A - 1) - (A + 1) * cs); a2 = (A + 1) - (A - 1) * cs - sq;
    );
  ) : (
    X = w0 < $pi / 2 ? w0 / sn : $pi / 2;
    y = log(2) / 2 * bw * X; alpha = sn * (exp(y) - exp(-y)) / 2;
    bt == 2 ? ( b0 = 1 + alpha * A; b1 = -2 * cs; b2 = 1 - alpha * A; a0 = 1 + alpha / A; a1 = -2 * cs; a2 = 1 - alpha / A; ) :
    bt == 5 ? ( b0 = (1 - cs) / 2; b1 = 1 - cs; b2 = (1 - cs) / 2; a0 = 1 + alpha; a1 = -2 * cs; a2 = 1 - alpha; ) :
    bt == 0 ? ( b0 = (1 + cs) / 2; b1 = -(1 + cs); b2 = (1 + cs) / 2; a0 = 1 + alpha; a1 = -2 * cs; a2 = 1 - alpha; ) :
    bt == 3 ? ( b0 = 1; b1 = -2 * cs; b2 = 1; a0 = 1 + alpha; a1 = -2 * cs; a2 = 1 - alpha; ) :
    ( b0 = alpha; b1 = 0; b2 = -alpha; a0 = 1 + alpha; a1 = -2 * cs; a2 = 1 - alpha; );
  );
  CF[k] = b0 / a0; CF[k + 1] = b1 / a0; CF[k + 2] = b2 / a0; CF[k + 3] = a1 / a0; CF[k + 4] = a2 / a0;
);
function setup() local(b, s, bt) (
  b = 0;
  loop(8,
    s = b * 6;
    ON[b] = slider(s + 1) >= 0.5;
    bt = floor(slider(s + 2) + 0.5);
    coefs(b * 5, bt, slider(s + 3), (bt == 1 || bt == 2 || bt == 4) ? slider(s + 4) : 0, slider(s + 5));
    // (a band moved to another channel starts from silence there)
    floor(slider(s + 6) + 0.5) != CH[b] ? memset(ST + b * 4, 0, 4);
    CH[b] = floor(slider(s + 6) + 0.5);
    b += 1;
  );
  og = 10 ^ (slider49 / 20);
  fs_ = srate;
);
ON = 200; CH = 220;
// one sample through the filter at coefficients ki, state si (transposed direct form II)
function bq(x, ki, si) local(y) ( y = CF[ki] * x + ST[si]; ST[si] = CF[ki + 1] * x - CF[ki + 3] * y + ST[si + 1]; ST[si + 1] = CF[ki + 2] * x - CF[ki + 4] * y; y; );
setup();
@slider
setup();
@block
srate != fs_ ? setup();
@sample
l = spl0; r = spl1;
b = 0;
loop(8,
  ON[b] ? (
    k = b * 5;
    chn = CH[b];
    chn == 0 ? ( l = bq(l, k, b * 4); r = bq(r, k, b * 4 + 2); ) :
    chn == 1 ? ( l = bq(l, k, b * 4); ) :
    chn == 2 ? ( r = bq(r, k, b * 4 + 2); ) :
    ( m = (l + r) * 0.5; sd = (l - r) * 0.5;
      chn == 3 ? (m = bq(m, k, b * 4)) : (sd = bq(sd, k, b * 4));
      l = m + sd; r = m - sd; );
  );
  b += 1;
);
spl0 = l * og; spl1 = r * og;
]==]
  write("fxdr_eq", table.concat(eq, "\n") .. "\n")
  write("fxdr_meter", [[
desc:FXDR Meter
//tags: utility FX Device Rack
// The level between two devices (MXS Chain): passes the audio unchanged and publishes its
// peaks through gmem.
options:gmem=FXDR
slider1:0<0,4000,1>-Meter Slot
in_pin:left input
in_pin:right input
out_pin:left output
out_pin:right output
@init
]] .. meter_init .. [[
@block
]] .. meter_block .. [[
base = 1000 + slider1 * 2;
@sample
a = abs(spl0); a > gmem[base] ? gmem[base] = a;
a = abs(spl1); a > gmem[base + 1] ? gmem[base + 1] = a;
]])
  write("fxdr_midi_tap_v2", [[
desc:FXDR MIDI Tap v2
//tags: utility MIDI FX Device Rack
// Pass-through MIDI tap used by MXS Chain's per-track MIDI listener.
options:gmem=FXDR
slider1:1<1,2048,1>-MIDI tap slot
in_pin:left input
in_pin:right input
out_pin:left output
out_pin:right output
@block
base = 100000 + floor(slider1 + 0.5) * 162;
while (midirecv(ofs, m1, m2, m3)) (
  st = m1 & 0xF0;
  typ = 0;
  number = value = 0;
  // Keep note and velocity separate so the rack can map either dimension.
  st == 0x90 && m3 > 0 ? ( typ = 1; number = m2; value = m3; ) :
  (st == 0x80 || st == 0x90) ? ( typ = 3; number = m2; value = m3; ) :
  st == 0xB0 ? ( typ = 2; number = m2; value = m3; );
  typ > 0 ? (
    event_seq = floor(gmem[base]) + 1;
    event_slot = base + 1 + ((event_seq - 1) % 32) * 5;
    gmem[event_slot] = event_seq * 2 + 1; // odd marker means this queue entry is being written
    gmem[event_slot + 1] = typ;
    gmem[event_slot + 2] = number;
    gmem[event_slot + 3] = value;
    gmem[event_slot + 4] = (m1 & 0x0F) + 1;
    gmem[event_slot] = event_seq * 2 + 2;
    gmem[base] = event_seq;
  );
  midisend(ofs, m1, m2, m3);
);
]])
  write("fxdr_sidechain", [[
desc:FXDR Sidechain
//tags: utility FX Device Rack
// Sidechain input conditioning (gain, mix, EQ, listen) for MXS Chain,
// placed right before the plug-in whose sidechain input it feeds.
slider1:0<-36,24,0.1>Gain (dB)
slider2:100<0,100,1>Mix (%)
slider3:0<0,1,1{Off,On}>EQ
slider4:4<0,5,1{Low Shelf,Peak,High Shelf,Low Pass,Band Pass,High Pass}>EQ Type
slider5:0.233<0,1,0.001>EQ Frequency (log)
slider6:0.377<0,1,0.001>EQ Q (log)
slider7:0<-15,15,0.1>EQ Gain (dB)
slider8:0<0,1,1{Off,On}>Listen
slider9:2<2,62,2>-Sidechain Channel
in_pin:main L
in_pin:main R
in_pin:sidechain L
in_pin:sidechain R
out_pin:main L
out_pin:main R
out_pin:sidechain L
out_pin:sidechain R
@init
function coefs() local(A w0 cs sn al a0 f q) (
  A = 10 ^ (slider7 / 40);
  f = min(20 * 1000 ^ slider5, srate * 0.45);
  q = 0.1 * 180 ^ slider6;
  w0 = 2 * $pi * f / srate; cs = cos(w0); sn = sin(w0); al = sn / (2 * q);
  slider4 < 0.5 ? (
    b0 = A*((A+1)-(A-1)*cs+2*sqrt(A)*al); b1 = 2*A*((A-1)-(A+1)*cs); b2 = A*((A+1)-(A-1)*cs-2*sqrt(A)*al);
    a0 = (A+1)+(A-1)*cs+2*sqrt(A)*al; a1 = -2*((A-1)+(A+1)*cs); a2 = (A+1)+(A-1)*cs-2*sqrt(A)*al;
  ) : slider4 < 1.5 ? (
    b0 = 1+al*A; b1 = -2*cs; b2 = 1-al*A; a0 = 1+al/A; a1 = -2*cs; a2 = 1-al/A;
  ) : slider4 < 2.5 ? (
    b0 = A*((A+1)+(A-1)*cs+2*sqrt(A)*al); b1 = -2*A*((A-1)+(A+1)*cs); b2 = A*((A+1)+(A-1)*cs-2*sqrt(A)*al);
    a0 = (A+1)-(A-1)*cs+2*sqrt(A)*al; a1 = 2*((A-1)-(A+1)*cs); a2 = (A+1)-(A-1)*cs-2*sqrt(A)*al;
  ) : slider4 < 3.5 ? (
    b0 = (1-cs)/2; b1 = 1-cs; b2 = (1-cs)/2; a0 = 1+al; a1 = -2*cs; a2 = 1-al;
  ) : slider4 < 4.5 ? (
    b0 = al; b1 = 0; b2 = -al; a0 = 1+al; a1 = -2*cs; a2 = 1-al;
  ) : (
    b0 = (1+cs)/2; b1 = -(1+cs); b2 = (1+cs)/2; a0 = 1+al; a1 = -2*cs; a2 = 1-al;
  );
  b0 /= a0; b1 /= a0; b2 /= a0; a1 /= a0; a2 /= a0;
);
coefs();
@slider
coefs();
g = slider1 <= -36 ? 0 : 10 ^ (slider1 / 20);
mx = slider2 / 100;
@sample
sl = spl2 * g; sr = spl3 * g;
slider3 >= 0.5 ? (
  yl = b0*sl + b1*xl1 + b2*xl2 - a1*yl1 - a2*yl2; xl2 = xl1; xl1 = sl; yl2 = yl1; yl1 = yl; sl = yl;
  yr = b0*sr + b1*xr1 + b2*xr2 - a1*yr1 - a2*yr2; xr2 = xr1; xr1 = sr; yr2 = yr1; yr1 = yr; sr = yr;
);
sl = sl * mx + spl0 * (1 - mx);
sr = sr * mx + spl1 * (1 - mx);
spl2 = sl; spl3 = sr;
slider8 >= 0.5 ? (spl0 = sl; spl1 = sr);
  ]])
  DeviceAPI.install(r)
end

ctx.JS_MACRO, ctx.JS_CHAIN, ctx.JS_SC, ctx.JS_GAIN = JS_MACRO, JS_CHAIN, JS_SC, JS_GAIN
ctx.GMEM, ctx.SCP, ctx.SC_TYPES, ctx.MACRO_COUNT = GMEM, SCP, SC_TYPES, MACRO_COUNT
ctx.MACRO_SELECTOR, ctx.MX, ctx.install_jsfx = MACRO_SELECTOR, MX, install_jsfx
