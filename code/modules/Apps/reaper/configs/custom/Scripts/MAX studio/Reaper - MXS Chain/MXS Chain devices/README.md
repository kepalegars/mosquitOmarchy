# MXS Chain device scripts

Each `.lua` file in this folder is one device. The rack and browser discover the files when they start. In the rack, choose **Add device tool**; in the browser, choose **Rack Devices**. Use **Reload device scripts** in the rack menu (or **Rescan** in the browser) after adding or editing a file.

The rack installs each device's embedded JSFX into REAPER's `Effects/MXS Chain` folder. The JSFX keeps processing audio, MIDI, and modulation while the rack window is closed. Mappings use REAPER's parameter links and are saved with the project. A device file is the source for both its entry and its DSP; do not edit the generated JSFX file.

## Minimal device

Save this as `pulse.lua`:

```lua
return {
  id = "pulse",                         -- lowercase; file and id should match
  name = "Pulse",
  category = "Modulation",
  description = "A simple pulse modulator.",
  output_param = 1,                    -- zero-based JSFX slider index
  hidden_params = { [1] = true },      -- hide the output from the knob grid
  view = "wave",                      -- wave, steps, snapshots, curve, or omit
  multi_map = 8,                       -- optional eight-target range matrix
  send = 4,                            -- optional: the parameter that sets how much is sent (shown in %)
  jsfx = [[desc:Pulse (FXDR)
slider1:1<0.1,20,0.1>Rate (Hz)
slider2:0<0,1,0.0001>-Output
in_pin:left input
in_pin:right input
out_pin:left output
out_pin:right output
@init
ext_noinit = 1;
phase = 0;
@block
phase += samplesblock * slider1 / srate;
v = phase - floor(phase) < 0.5 ? 1 : 0;
abs(v - slider2) > 0.0001 ? (slider2 = v; sliderchange(slider2));
]]
}
```

Click **Map** in the device display, then click a parameter on the same track. The parameter's right-click menu offers the mapping range and unmap actions. The output slider must stay between 0 and 1. Keep its index stable after release: REAPER projects and automation refer to parameter numbers.

For a modulator with several destinations, set `multi_map = 8` (with `view = "wave"` or `view = "steps"`). The display's **≡** button opens a matrix of up to eight native REAPER parameter links. Each row has its own minimum and maximum output values; drag either percentage, or double-click it to type an exact value. **×** removes that mapping. The matrix reads the native links when opened, including mappings made before the matrix existed.

`view = "steps"` displays a grid when the descriptor includes `step_params = { first = 0, count = 16, rows = 4, labels = { ... } }`. The first sixteen JSFX parameters then hold the step values. Add `lanes = true` to use one on/off slider for every cell, ordered row by row. `view = "scale"` and `view = "tuner"` are the views of the two devices of those names. `view = "wave"` plots `output_param` or `meter_param` without reading DSP memory from the UI. Optional `input_meter_param` and `aux_meter_param` add two more traces. Use the ordinary parameter grid for the rest of the controls. A custom device can omit a view and still be inserted and automated.

`view = "curve"` with `curve_params = { { x1, y1 }, { x2, y2 }, { x3, y3 } }` draws draggable points backed by ordinary zero-based JSFX parameters. The first and last points are fixed at `(0, 0)` and `(1, 1)`. Add `curve = { points = { { x1, y1 }, ... }, tension = { t1, ... }, count = c, min = 1, max = 8 }` for a variable number of points: click open space to add one, Ctrl+click a point to remove it, and Alt+drag a segment to bend it. `count` is a raw slider holding how many points are in use, and `tension` holds one raw -1..1 slider per segment (one more than `max`); the DSP should bend a segment as `u ^ (2 ^ (3 * tension))` so the sound matches the drawing. `time_modes = { mode = 2, hz = 1, sync = 3 }` shows the relevant rate control for a Hz/Sync switch, formats Sync as musical divisions, and snaps manual Sync adjustments to standard divisions. `step_count = { param = 16, length = 17, beats = { 0.0625, ... } }` shows a step count with the length it spans, as `16 (1 Bar)` or `7 (7/8)`; `beats` gives the length in beats of each Step Length choice. `units = { [0] = "ms" }` moves a unit from the parameter name to the displayed value. `param_layout = "row"` places parameters in reading order. `aliases = { "Older description (FXDR)" }` keeps older instances recognized after a device is renamed. Parameter indices stay stable for saved automation.

The loader validates IDs, names, and JSFX descriptions and reports broken files in REAPER's console. IDs must be unique. Device files execute as Lua, so add only scripts you trust.

## Included tools

- **LFO, Wave Sculptor, CV LFO**: free or beat-synced oscillators. CV LFO writes bipolar DC to track channels 3/4, which you can route to suitable CV hardware.
- **Envelope MIDI**: note-triggered ADSR; put it before the instrument whose MIDI should trigger it.
- **Envelope Follower, Filtered Follower**: track or 3/4 sidechain audio envelope; use the rack's sidechain routing for an external source.
- **SC Controller**: MIDI, beat, or 3/4 sidechain-triggered volume ducking (the original Duck Buddy, before the curve).
- **Loose Goose** (formerly Duck Buddy): MIDI, sidechain (3/4), or beat-triggered gain ducking with an editable curve of up to eight points with bendable segments, lookahead, ramp, and smoothing. Beat mode retriggers on a division from 1/64 to 4 bars. The curve edits like the Piano Roll's envelope lanes: drag a point (Shift: fine), click open space to add one, Alt+click or double-click a point to remove it, Alt+drag a segment to bend it, Alt+double-click to straighten it.
- **Step Mod, Trance Gate, Step FX**: click cells to program modulation or audio effects. Step FX has independent Gate, Repeat, Filter, and Crush lanes. Step Length is a musical division; Steps shows the length the pattern spans.
- **StepMatrix**: a sixteen-step pattern with no effect of its own. Map it through the **≡** matrix to up to eight parameters on the track, each with its own range, or use its level on channels 3/4.
- **Scale**: maps every incoming note to a scale: Base, a named scale (notes outside it go to the nearest scale note, the lower one at a tie) or User (click the 12 x 12 map: a column per note played, the row it becomes; a lit cell removes the note), Transpose, Fold (User), Lowest and Range.
- **Tuner**: the nearest note and how many cents off for what plays through the track (a guitar, a bass, a voice), against a Reference pitch; Mute silences the track while tuning. Pitch detection is YIN, written from the paper.
- **Snapshot Grid**: choose a target plug-in in the device menu. It captures the target's first eight displayed parameters. Click a cell to recall it; Ctrl+click captures the current values. The 64 cells and eight outputs are stored in the project. Each value has 12-bit resolution. The Snapshot selector is a normal automatable JSFX parameter.

Roar Key Control is intentionally not included in this release.
