return {
  id = "envelope_midi", name = "Envelope MIDI", category = "Modulation",
  description = "MIDI note-triggered ADSR envelope mapped to plug-in parameters.",
  output_param = 6, multi_map = 8, send = 4, hidden_params = { [6] = true }, view = "wave",
  units = { [0] = "ms", [1] = "ms", [3] = "ms" }, param_layout = "row",
  jsfx = [[desc:Envelope MIDI (FXDR)
//tags: MIDI modulation FX Device Rack
slider1:5<0.1,10000,0.1:log>Attack (ms)
slider2:333<0.1,10000,0.1:log>Decay (ms)
slider3:0.6<0,1,0.001>Sustain
slider4:333<0.1,10000,0.1:log>Release (ms)
slider5:1<0,1,0.001>Amount
slider6:1<0,1,0.001>Velocity Amount
slider7:0<0,1,0.0001>-Output
in_pin:none
out_pin:none
@init
ext_noinit = 1;
stage = level = held_count = velocity = 0;
release_start = 0;
i = 0;
loop(2048, held[i] = 0; i += 1;);
last_play_state = 0;
function advance(n) local(dt) (
  dt = n / srate;
  stage == 1 ? (
    level = min(1, level + dt * 1000 / max(0.1, slider1));
    level >= 1 ? stage = 2;
  ) : stage == 2 ? (
    level = max(slider3, level - dt * 1000 * (1 - slider3) / max(0.1, slider2));
    level <= slider3 ? stage = 3;
  ) : stage == 3 ? level = slider3 : stage == 4 ? (
    level = max(0, level - dt * 1000 * release_start / max(0.1, slider4));
    level <= 0 ? stage = 0;
  );
);
@block
last_play_state && !(play_state & 1) ? (
  i = 0;
  loop(2048, held[i] = 0; i += 1;);
  held_count = 0;
  stage = 4;
  release_start = level;
);
last_play_state = play_state & 1;
last_ofs = 0;
while (midirecv(ofs, m1, m2, m3)) (
  advance(max(0, ofs - last_ofs));
  last_ofs = ofs;
  st = m1 & 240;
  note_index = (m1 & 15) * 128 + m2;
  st == 144 && m3 > 0 ? (
    held[note_index] += 1;
    held_count += 1;
    velocity = m3 / 127;
    stage = 1;
  ) : (st == 128 || (st == 144 && m3 == 0)) ? (   // (EEL: && doesn't bind tighter than ||)
    held[note_index] > 0 ? (
      held[note_index] -= 1;
      held_count = max(0, held_count - 1);
      held_count == 0 ? (stage = 4; release_start = level);
    );
  ) : st == 176 && (m2 == 120 || m2 == 123) ? (
    i = 0;
    loop(2048, held[i] = 0; i += 1;);
    held_count = 0;
    stage = 4;
    release_start = level;
  );
  midisend(ofs, m1, m2, m3);
);
advance(max(0, samplesblock - last_ofs));
v = min(1, max(0, level * slider5 * (1 - slider6 + slider6 * velocity)));
abs(v - slider7) > 0.0001 ? (slider7 = v; sliderchange(slider7));
]]
}
