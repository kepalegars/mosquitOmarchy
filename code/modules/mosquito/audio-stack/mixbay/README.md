# mosquitomixbay

USB-audio control bay for mosquitOmarchy — one TUI for the interfaces.
EVO 8 first: the interface mirrors evotui (vanzaho/audient-evo-py).

## Reference documentation

The full protocols / hardware / reverse engineering report is in
[`docs/AUDIO-PROTOCOLS-LINUX.md`](docs/AUDIO-PROTOCOLS-LINUX.md): Dante,
ADAT, MADI, AES3/S/PDIF, AES67/RAVENNA, AVB, AES50/SuperMAC, SoundGrid,
EtherSound/CobraNet, Livewire/Q-LAN, SDI, USB/Thunderbolt/FireWire/PCIe,
the list of natively supported interfaces (full support vs audio only),
and the "Audio MIDI Setup" study (aggregate devices + drift correction).

Upstream projects explicitly followed (sourced, not copied):

- [`rolotrealanis98/open-apollo`](https://github.com/rolotrealanis98/open-apollo)
  — Apollo Thunderbolt/USB driver, mixer daemon, console (GPL-2.0,
  experimental). Full port in TODO.
- [`teodly/inferno`](https://github.com/teodly/inferno) — unofficial Dante
  implementation, ALSA + PTP plugin (GPL-3.0/AGPL-3.0). To be integrated into
  the audio foundation, not into the USB driver registry.
- [`xenicle/douze`](https://github.com/xenicle/douze) — SSL 12 (already used).
- [`TheOnlyJoey/MixiD`](https://github.com/TheOnlyJoey/MixiD) — Audient iD.
- [`geoffreybennett/alsa-scarlett-gui`](https://github.com/geoffreybennett/alsa-scarlett-gui)
  — Focusrite Scarlett/Clarett/Vocaster.
- [`thomas-nelson23/Openface-Mixer`](https://github.com/thomas-nelson23/Openface-Mixer)
  — RME Digiface USB / Fireface 802/800 / RayDAT.
- [`huddx01/oscmix`](https://github.com/huddx01/oscmix) — RME Fireface
  802/UCX/UCX II/UFX/UFX II/UFX III/UFX+ in CC mode: SysEx engine + GTK mixer
  and Qt UI (fork of `michaelforney/oscmix`).

| Interface | Backend | Status |
|---|---|---|
| Audient EVO 8 | `evo_raw` kmod (`/dev/evo8` ioctl) | **full control**: volumes, gains 0…58 dB (card scale; FU11/ALSA -8…50), mutes, 48V, 10×4 loopback mixer on 2 buses (MIX 1\|2, MIX 3\|4) — **v1.0.0** |
| Audient EVO 4 | same protocol | full control + monitor blend, Levels 4 channels — **v1.0.0** |
| Solid State Logic SSL 12 | douze (local HTTP) | master volumes, mutes, mixer/sends, full setup from Mixbay; preamps/48V and full SSL 360 surface via Omarchy360 — **v0.1.0** |
| RME Fireface 802 / UCX / UCX II / UFX / UFX II / UFX III / UFX+ | oscmix (huddx01, CC mode) | no controls in the TUI: the card menu lists **Open web UI**, **Open GTK mixer**, **Open Qt UI**, **Set up / repair oscmix**. All gains, 48 V, levels and routing live in oscmix — **v1.0.0** (cards in `cards/rme/`) |
| ESI UGM192 | ALSA | dedicated EVO-style panel: output volume (0…-64 dB) + real mute, 2 IN / 2 OUT meters; GAIN, MONITOR and 48V stay hardware — **v1.0.0** |
| PreSonus Quantum ES 4 | ALSA (community profile) | **reverse engineering test base**, not native: profile in the repository, or added via Settings → Add an audio interface, `beta` flag, volume/mute only |
| Other USB interfaces | ALSA level 1 (beta) | added via Settings → Add an audio interface; `offline-beta`/`online-beta` flag until natively supported |

Without hardware (or without the kmod), each driver serves a **persistent DEMO
state** (same JSON): the TUI, the CLI and the live-mode rehearsals work
unplugged. The demo respects the hardware capabilities: an ALSA box only
exposes volumes and mutes there, never gain, 48V or the mixer.

## Community profiles (mosquito mixbay profiles)

Interface definitions are no longer hard-coded in Mixbay: each
card is a JSON profile. The
[`mosquito mixbay profiles`](https://github.com/kepalegars/mosquito-mixbay-profiles)
repository is the source of truth; five cards (`evo8`, `evo4`, `ugm192`,
`fireface-ucx2`, `ssl12`) are also bundled in the binary as
offline bootstrap. They are copied into the local store on first
launch and become ordinary profiles: everything is uninstallable, and
reinstallable from the repository.

- **Repository check**: Mixbay compares `index.json` against the installed
  interfaces on first opening **Settings** (once per session),
  then only on `r`. Offline, nothing is offered and the local
  profiles keep working.
- **One file per card**: `profiles-import` downloads only the
  selected `card.json` (captures stay in the repository), verifies its
  `sha256`, validates it, then writes it atomically.
- **Signed index**: `index.json.sig` (Ed25519) is verified before any
  card or integration is trusted; an unsigned index is refused, except for a
  loopback mirror. See `docs/SECURITY.md`.
- **No more "built-in" card**: a bundled card is uninstalled like
  any other (`.removed` marker, it does not come back at startup) and
  returns to the **Available** tab to be reinstalled.
- **Local layout replaced cleanly**: if the card has a
  `user/layout.json` and the repository profile is going to replace it, Mixbay asks
  for confirmation and backs up the old layout to
  `~/.local/share/mosquitomixbay/backups/<id>-<date>.json` before erasing it.
  The repository layout then becomes the main one, with no duplicate.
- **PR-ready export**: `profiles-export` flattens the effective card
  (upstream + overrides), strips serial numbers and bus/dev paths from
  distilled captures, and writes `cards/<id>/`, `index.json`, `README.md`,
  `PR.md`.
- **Setup and foundation per card**: a card can declare two
  optional fields in `spec`:
  ```json
  "setup": "oscmix",
  "foundation": { "sink": "HiFi__Line5__sink", "source": "Fireface" }
  ```
  `setup` picks a known integration of the binary (`oscmix` for RME
  in CC mode, `evo-raw` for the kmod + EVO capture, `douze` for the
  SSL 12; absent = none). The integration files come from the profiles
  repository (`integrations/<name>/`, each file verified by sha256) and
  are placed in `~/.local/share/mosquitomixbay/integrations/`, then launched
  **after** the download. None of this ships with
  mosquitOmarchy: no profile, no kmod. `foundation` provides the
  PipeWire node fragments for the default sink/source; absent = the `match`
  from `connected-interfaces.json` (the default). Neither a free command nor a free URL is
  accepted: validation rejects everything else.
  The audio foundation is only applied after the card's **first connection**;
  a plain download only installs the card's setup.
- **Declared meters**: a card can describe its USB streams without code:
  ```json
  "hardware": { "meters": {
    "node": "Quantum ES 4",
    "capture": ["IN1", "IN2", "IN3", "IN4"],
    "playback": ["OUT1", "OUT2"],
    "floor_db": -48
  } }
  ```
  `node` is a fragment of the PipeWire name (case and `_`/`-`/spaces ignored),
  `capture`/`playback` give the labels in channel order (their
  count is the number of channels), `floor_db` the bottom of the scale (default
  -60). A declared binding is authoritative: if the node is absent, the
  card has no meters instead of borrowing another one's. Absent =
  historical EVO/UGM discovery. Meters only have a place in a
  composition that declares `levelsColumns`.

Local storage: `~/.config/mosquitomixbay/cards/<id>/` with
`upstream/card.json`, `user/layout.json` (hollow UI override),
`captures/` and `_meta.json`. Precedence:
`upstream < user/layout.json`.

UI override without touching the profile: `~/.config/mosquitomixbay/cards/<id>/user/layout.json`
contains only the keys to change (objects merge, arrays
replace):

```json
{ "preset": "auto", "blocks": ["controlsGrid", "statusBar"] }
```

Available presets: `evo8`, `evo4`, `ugm192`, `single-pair`, `move`, `auto`.
The preset keeps the input model (`evo8`/`evo4`: control grid,
`ugm192`/`single-pair`: a single control, `move`: meters only); `blocks`
chooses the pages actually drawn in that model. An `auto` card that
declares `controlsGrid`/`mixerGrid` (SSL 12) therefore uses the grid, an
`auto` card with `controlsSingle` the single-control panel, and a card with no
controls or mixer (RME, driven by its own UI) keeps the menu of its openers.
The known blocks: `tabBar`, `controlsGrid`, `controlsSingle`, `mixerGrid`,
`levelsColumns`, `statusBar`, `help`. Without `blocks`, the preset falls back to its
historical composition.

Commands (`mosquito-mixbay-actions …`): `profiles-index`,
`profiles-import ID… [--all]`, `profiles-export [ID…] [--to DIR]`,
`profiles-list-local`, `profiles-validate FILE|DIR…`, `profiles-remove ID…`,
`profiles-set-url URL` (mirror repository).
The TUI exposes the rest in **Settings → Audio interface profiles**:
**Installed** tab (`←/→`), `tab` selects, `enter` updates, `e`
exports the selection, `D` uninstalls (summary + confirmation), `i`
shows the details (installed/repository versions, credits), `r` rechecks the repository.
The **Available** tab lists the repository cards that are not installed: `tab` to
select several, `enter` installs them, `O` opens the repository page.
A fixed square marks installed cards that are behind on version. `D` removes
the card's setup but keeps oscmix as long as another installed RME card
still uses it; uninstalling the last RME removes it completely.

The old `beta-devices.json` is migrated once to a local profile
(`source: local`) and then archived as `beta-devices.json.migrated`.

Duplicates: if a card added by the scan (`beta-…`) and a downloaded profile
have the same name, the library shows it and offers to remove the old
entry; **Skip** leaves both in place. The rest of the profiles work
(composable UI blocks, USB/HID interpreter, declarative meters) is listed in
[`TODO-PROFILES.md`](TODO-PROFILES.md).

## EVO protocol

Go port of [vanzaho/audient-evo-py](https://github.com/vanzaho/audient-evo-py)
(public domain, main reference — interface to replicate):
FU10 volume, FU11 gains, EU51 capture enable (EVO 8, best-effort), EU56
monitor (EVO 4), EU58 mutes/48V, EU59 mute (EVO 4), MU60 loopback
**write-only** (software shadow shared with evoctl, compatible with
`~/.config/audient-evo-py/<dev>/`).
Quirks respected: 4 full bytes
on EU58/59, never a GET on MU60, EU56 only CS=0 CN=0, output
pairs grouped on odd CNs, gains in 1-based CN.

Other inspirations: `soerenbnoergaard/evoctl` (EVO8 matrix),
`vijay-prema/audient-evo-linux-tools`, `hoskere/audient-evo8-rp2350-arduino`
(EVO 8 encoding table), `michaelforney/oscmix` and
`ismail-bahloul/TuxMix` (daemon/client split, scenes, mock backend),
`oudeis01/linux-fireface-mixer` (submix selection — here the
MIX 1|2 / MIX 3|4 selector).

## Interface: what comes from evotui, what mixbay adds

The EVO 4/8 screen is a faithful port of `evotui.py`: same frames, glyphs,
sliders, bus line and shortcuts. What is **shared with upstream**:

- the `~/.config/audient-evo-py/<evo4|evo8>/` path — the name comes from the
  upstream project, written in Python. mixbay reuses it as is so that `evoctl` and
  the bay read/write the same state (historical weight, not a dependency);
- `.mixer-state.json`: shadow of MU60 (write-only), keys `inputN` /
  `outputX_Y`, `@bus` suffix for MIX 3|4;
- the control targets (FU10/FU11/EU56/EU58/EU59/MU60) and the USB quirks.

What **mixbay adds**:

- batched transfers on a single fd per batch: an isolated `SET_CUR` per transfer
  caused USB STALLs ("broken pipe") during bursts;
- **EVO 8 output mute emulated**: the firmware *rejects* the documented EU58
  CS=2 selector (`SET_CUR wValue=0x0204 wIndex=0x3a00` → "broken pipe").
  mixbay then lowers the output to `VolMin` via FU10 (which always responds) and
  remembers the previous level in `.output-mute.json` to restore it on
  un-mute. The EVO 4 keeps its real hardware mute (EU59);
- full named snapshots (controls **and** mixer, all buses);
- save picker: the `+ new preset…` entry always last (the cursor
  becomes `+`) and `r` renames the selected file (`Enter` confirms, `Esc`
  cancels);
- `default.json` preset read-only, always at the top of the picker: saving
  under that name is refused and forces a new name;
- `A` Artist Mix: OFF links OUT 1|2 and OUT 3|4 (same mix, independent output
  volumes);
- `O` toggles mono/stereo on the pair under the cursor: inputs link
  only 1|2 and 3|4 (a single gain/mute, **two separate meters**), outputs
  split into one block per channel with independent volume and mute.
  FU10 cannot move one half of a pair without the other: per-channel
  volume therefore goes through the PipeWire sink gain, based on the FU10 of the
  loudest channel. Each layout keeps its own values: switching back to
  mono/stereo restores that layout's settings;
- `r` resets the parameter under the cursor to its default (input gain **0 dB**,
  output volume to the **minimum**, monitor 50); `R` resets the active page to
  its default after confirmation: CONTROLS resets gains to **0 dB**, output
  volumes to the **minimum** (`VolMin`) and outputs **to stereo**
  (mono trims are cleared) without ever touching the mixer; MIXER resets
  the selected Artist Mix bus (both buses linked when Artist Mix is OFF).
  Only MIX 1|2 reopens `PC 1|2 → OUT 1|2` at **0 dB**; MIX 3|4 returns to
  **silence (-128 dB)** so the program is not copied into OUT 3|4;
- neutral defaults: input gains 0 dB, **output volume at the minimum**
  (`VolMin`: a reset must not be able to send a loud level to the monitors), input pans
  centered, stereo sources -100/+100, and the factory route
  `PC 1|2 → OUT 1|2` open at **0 dB**; the other crosspoints are
  closed;
- chrome in **white text**: rounded frames, PAN / VOL / gains labels and the bus
  line use the theme's `bright_foreground`, no longer `muted`
  (green on achraf67) or `dark_foreground` (warm grey);
- CONTROLS / MIXER / LEVELS tabs (EVO 8): white text in both states,
  the active one on an accent block (like the Close buttons); both frame lines
  (below the tabs, above the shortcuts) are accent; in front of
  `Audient EVO 8/4`, a filled dot blinks between accent and white when
  the interface is connected, and a hollow accent dot stays solid when it
  is absent;
- `[m]` (lowercase) and `[48V]` indicators, the state only changing the
  colour (red on, yellow 48V active, dimmed white off);
- **USB meters**: each control card (IN, OUT, mixer sources) carries
  a thin level bar and a peak marker. The signal read is the card's USB
  monitor, never the analog OUT level (the EVO does not expose one);
- **clip**: as soon as a channel reaches ~0 dBFS, the last segment of the volume
  fader (controls and mixer) and the top of the level bar (mini-bars and
  LEVELS tab) turn red for **2 s** after the last clip. The
  threshold (0.99 linear) and the duration are shared in `meters/`: every
  card that draws these blocks benefits without an extra profile field;
- **LEVELS** tab (`Tab` from MIXER): 12 vertical dBFS meters, the 6
  capture channels (IN1-4, LP5/6) and the 6 playback channels (PC1-4, LP5/6),
  with a peak marker, `Space` to reset the peaks and `p` to
  freeze the display; `Tab`/`Esc` return to CONTROLS;
- values received from the hardware (gain, volume, monitor) glide over ~220 ms
  after each 500 ms poll; a local write (wheel/keyboard/TUI)
  is displayed immediately, without animation;
- the save picker's name field has a **moving blinking caret**
  (`←/→`, `Home/End`, `Del`), including during a rename.

The vertical bar at the start of the bus line (`╘`) is not a separator:
it marks the start of the bus when input 1 is routed to it. The bus line
starts at the same column as the line under the tabs and always stays
accent. The small vertical marks in the line (`╦` downward, `╧` upward)
come from evotui: each marks a strip whose volume actually feeds
the bus. A strip at `VolMin` stays a plain `═`; these marks are therefore
not decorative. The two titles `MIX 1|2` and `MIX 3|4` are always
visible and start at the same column: the unselected title reserves the
`▶` cell, even without a triangle. With **Artist Mix** active, the selected
bus is in **bold accent** and preceded by `▶`: `MIX 1|2` is a continuous
horizontal line, with no fork; `MIX 3|4` stops right at the `╗` fork,
then goes down to `╚` and its label. The other title stays **white**, with no
triangle. Artist Mix inactive (linked buses) shows both branches, the `╦` fork
and both accent labels with `▶`, aligned. The shortcut legend
follows the state: `artist mix: on` / `off`.

The cards touch the separator **at the top**; under the last card, one
line stays free before the shortcuts separator for notifications
(`artist mix: on/off`, save, error), which can no longer overwrite the
borders.

## Usage

```bash
./setup-mosquitomixbay.sh            # installs the TUI, the dispatchers and the watcher
./setup-mosquitomixbay.sh --from-release  # same, from the latest signed release (needs mixbay-update)
./setup-mosquitomixbay.sh --status   # missing | partial:… | ok
mixbay-update --check                # is a newer signed release available?
mixbay-update                        # install it; the signature is verified first
mixbay-integration list              # integrations declared by the signed index
mosquito-mixbay                      # the TUI (single interface)
mosquito-mixbay-actions devices-json
mosquito-mixbay-actions status-json --device evo8
mosquito-mixbay-actions set volume -20 --device evo8
mosquito-mixbay-actions set gain 30 -t input3
mosquito-mixbay-actions set mute 1 -t output1
mosquito-mixbay-actions set phantom 0 -t input1
mosquito-mixbay-actions mixer input1 --volume -6 --pan -20
mosquito-mixbay-actions reset-defaults --device evo8
mosquito-mixbay-actions save | load --device evo8
```

The base setup stays **clean**: it applies neither the audio foundation nor a
card's integrations, and touches neither `ui.json` nor the installed profiles.
Reinstalling or updating Mixbay over an existing installation therefore
keeps the settings and the profiles. The foundation is a **per-interface**
step, applied from Settings → Audio foundation or on first
plug-in (the first-connection prompt) — never by the installer.

A card's first setup applies its default preset (controls + factory
matrix) and then never overwrites the user's levels again. Omarchy's audio
widget shows **one entry per direction** (`EVO 8`) by default: the other
split nodes stay internal to Mixbay and are hidden via
`/usr/share/omarchy-platform/audio.json`.

Settings → Audio foundation: `s` on an EVO interface toggles `split on/off`
(shown after the Hz). This setting **only** concerns the audio panel: the
split nodes exist only while the card is connected (watcher service
`mixbay-evo8-split.service`), so no PipeWire restart. OFF (default) =
one stereo entry per direction; ON = all stereo pairs (main, 3+4, loopback,
mics). After the toggle, Mixbay offers to restart the Omarchy shell to
refresh the panel.

The EVO foundation (not the base installer) also installs
`/etc/udev/rules.d/99-evo8-capture.rules` and
`/usr/local/lib/mosquitomixbay/evo8-capture-enable.py`: on each connection,
EU51 is requested (best-effort, Enable write-only); its exact effect is
unconfirmed. The Go driver also sends it once per process.

Writes (`set`, `mixer`, `save`, `load`) are **strict**: with the card
absent, they fail instead of writing the DEMO shadow. `--demo` is
the explicit opt-out. `status-json` stays read-only; on EVO, `--live` returns
only the hardware reading and fails if the card is absent.

In foot, zoom is set at the terminal, not in the TUI:
`Ctrl++` / `Ctrl+=` zooms in, `Ctrl+-` zooms out, `Ctrl+0` resets.

TUI: devices → EVO screen (CONTROLS / MIXER / LEVELS on EVO 8). EVO shortcuts — the arrow keys
alone move, modifiers set the selected value:

- `←` / `→` or `h` / `l`: change column (CONTROLS) or source (MIXER);
  `↑` / `↓` or `j` / `k`: change row. Moving from one column to
  the other keeps the row index;
- `Ctrl` + `←` / `→` (or `Ctrl+h` / `Ctrl+l`): volume, gain and monitor **±5**,
  pans **±25**;
- `Ctrl+Shift` + `←` / `→`: volume, gain and monitor **±1**, pans **±5**;
- digits then `Enter` to enter a value;
- `m` mute (controls: the output; mixer: the source return, PC included —
  the output master is not touched), `M` selects the bus
  (mixer), `P` 48V, `O` mono/stereo, `Space` next parameter in the mixer;
- `r` resets the parameter to its default, `R` resets the active page to its
  default (CONTROLS: controls only; MIXER: active Artist Mix bus, or both buses
  linked when Artist Mix is OFF), `A` Artist Mix;
- `Tab` cycles CONTROLS → MIXER → LEVELS (EVO 8) → CONTROLS; on LEVELS,
  `Space` resets the peaks, `p` freezes the display, `Esc`/`Tab` goes back;
- `s` saves (`+ new preset` for a new name, `r` to rename), `o` loads
  (same picker: `r` renames, `d` deletes after confirmation; `default` is
  protected), `Esc` goes back, `q` quits.

Values are re-read from the card every **500 ms** while the window
is focused (terminal focus reporting, DECSET 1004, compatible with foot/kitty/
wezterm/alacritty/VTE/xterm). A change made on the EVO 8 therefore appears
in the TUI without a keypress, with a short display ramp. The MU60 mixer being
*write-only*, only gains, volumes, mutes and 48V come from the hardware; the
matrix remains the shared on-disk shadow (evoctl changes are re-read).
Meters are captured as long as an EVO 8 tab (CONTROLS, MIXER or LEVELS)
is visible, even if the window loses focus; capture stops when leaving
the tab or the application. EVO 4 and DEMO have no meters. If a real session loses the
card, the last values are frozen, the dot turns hollow and writes
are refused until the interface returns; the next poll re-enables
writes as soon as the card responds. A manual refresh during
disconnection **never** switches the screen to DEMO.

48V toggles immediately (like evotui). On EVO 4 the loopback bus is
single (`MIX 3|4`, USB capture CH3/4); on EVO 8 both buses are named
`MIX 1|2` and `MIX 3|4`. The Settings screen filters out disconnected
interfaces and offers **Audio interface output volume controls** (default: *free*),
adjustable only when the `mosquito.levels-guard` plugin
is installed and enabled; without it the line is greyed out and frozen on *free*,
since nothing blocks the native keys. The script version is pinned at the top left.

Three different volumes must not be confused:

- **CONTROLS** shows the output *masters*, the ones set by the EVO's large
  physical knobs (`FU10`);
- **MIXER** shows the *sends* from each source to the selected bus (`M`
  changes bus): inputs then playback. The playback labels are the Audient
  mixer's, `PC 1|2`, `PC 3|4` and `LOOP 5|6` (on EVO 4: `PC 1|2`,
  `LOOP 3|4`); these are not output masters;
- the `MIX 1|2` / `MIX 3|4` choice only changes the sends' target bus.

## "First connection" welcome (compat)

An interface that needs a one-time system step (EVO: `evo_raw` module
and capture udev rule) is offered when `mosquito-mixbay` starts, rather than
silently left in DEMO:

```bash
mosquito-mixbay-compat --status evo8   # ok | offline | missing: …
mosquito-mixbay-compat --needs evo8    # exit 1 + the list of missing steps (0 = ready)
mosquito-mixbay-compat --prompt evo8   # Set up / Later (gum)
mosquito-mixbay-compat --apply evo8    # applies the deployed audio foundation
mosquito-mixbay-compat --accept evo8   # stop asking for this interface
```

"Later" is **not** recorded: the prompt comes back on the next launch
until accepted (`~/.config/mosquitomixbay/onboarding.json`). The prompt
only appears if the interface is actually plugged in.

## RME — oscmix (huddx01)

[`huddx01/oscmix`](https://github.com/huddx01/oscmix) (MIT) is the fork of
`michaelforney/oscmix` that controls the Fireface **802, UCX, UCX II, UFX,
UFX II, UFX III and UFX+** in Class Compliant mode. It provides the engine
(`oscmix` + `alsaseqio`/`alsarawio`) and two interfaces: **GTK** (built
locally) and **Qt** (AppImage published with the nightly builds).

- **Cards**: all in `cards/rme/` of the profiles repository, same contract:
  `backend: "alsa"` (presence only), `setup: "oscmix"`, all
  capabilities at `false`. Mixbay therefore shows **no controls**: the card's
  menu lists `Open web UI`, `Open GTK mixer`, `Open Qt UI`,
  `Set up / repair oscmix`.
- **Web UI**: <https://huddx01.github.io/oscmix/>, Web MIDI direct to the
  card — no AppImage or engine required. On first launch it registers
  as an Omarchy app "OscMix Web (TotalMix)" (`omarchy-webapp-install`, SUPER+SPACE entry) and opens a
  dedicated Chromium profile where MIDI sysex is already allowed: no permission
  prompt on the first fader movement.
- **GTK**: opens even without a card (offline mode with device
  selector). If no Fireface is detected, Mixbay notifies it
  ("CC mode may be off") instead of refusing.
- **Qt**: the AppImage is a preview build that upstream only attaches to
  some nightlies; the line is greyed out ("not published upstream yet")
  as long as it does not exist, and comes back as soon as it is downloaded.
- **Installation**: automatic when a Fireface profile is installed.
  The `oscmix` integration is downloaded from the profiles repository into
  `~/.local/share/mosquitomixbay/integrations/oscmix/` (files verified by
  sha256), then `setup-oscmix.sh` is run. It does **not** ship with
  mosquitOmarchy. Manually:
  `bash ~/.local/share/mosquitomixbay/integrations/oscmix/setup-oscmix.sh -y`
  (`--qt`, `--status`, `--uninstall`). The script installs the build
  dependencies (pacman), clones the `dev` commit pinned in
  `~/.local/share/mosquitomixbay/oscmix`, builds
  `oscmix`/`alsaseqio`/`alsarawio`/`oscmix-gtk`, places the binaries and
  launchers in `~/.local/bin` (+ GSettings schemas in
  `~/.local/lib/oscmix/gtk`). It also downloads the Qt AppImage when the
  nightly release publishes one.
- **Direct update**: RME cards declare `spec.upstream`. `r`
  also compares this direct URL; an update outside the index is offered
  with a warning (low incompatibility risk, uninstall then
  reinstall in case of trouble).
- **No service**: nothing starts at boot, nothing latches onto the card
  when it is unplugged. `mixbay-oscmix-gtk` finds the ALSA sequencer client,
  starts the engine on the default OSC ports, opens the mixer and
  stops the engine it started on close. `mixbay-oscmix-qt` launches
  the AppImage (it embeds its own MIDI bridge).
- **First connection**: `mosquito-mixbay-compat` offers the prompt; "Later"
  is not remembered.
- **Setup / repair**: run under `script`, so the full transcript is kept
  in `~/.config/mosquitomixbay/logs/` and offered in the end pop-up
  ("See log"), on success as on failure.
- The audio foundation does **not** modify the card: it only lays down the shared
  system base (PipeWire/WirePlumber). The EVO-specific udev/audio panel
  rules are not installed for a lone RME.
- **Class Compliant** mode is mandatory (SETUP on the unit). If the
  launcher does not find the card, check `aconnect -l`: the client must
  be named `Fireface ...` (in driver mode `2a39:3f82`, Linux does not see it).

`oudeis01/linux-fireface-mixer` is not used: it targets the Fireface 400 over
FireWire via `snd-fireface-ctl-service`, not the CC-mode cards over USB.

## Reverse engineering harness (usbmon)

The real harness is `mixbay-reverse` (deployed by the installer):

```bash
mixbay-reverse list
mixbay-reverse capture --guided --name "PreSonus Quantum ES 4" --match "Quantum ES"
mixbay-reverse sessions
mixbay-reverse show gain:input1
mixbay-reverse replay --label gain:input1 --dry-run
mixbay-reverse replay --label gain:input1 --yes
```

It captures `usbmon`, discovers the card's channels (PipeWire/pactl), then
walks control by control: silent baseline, **one** action, diff,
save. A final summary returns to the main menu.
Replay sends back **only** the captured bytes, in order, with the
intermediate GETs/acks; `--dry-run` and a `REPLAY` confirmation are
mandatory. See [`harness/README.md`](harness/README.md).

TUI: **Settings → Add an audio interface**, and on a beta card
**Restart reverse engineering**. **Add an audio interface** launches
the guided mode right after the card is added: channel discovery, steps,
final confirmation, back to the home screen. Capture requires sudo (usbmon); the
replay uses `pyusb` and the udev permissions. A beta card stays beta as long as
the mapping has not been validated on hardware.

The `compat/interface-onboarding.sh` module also documents the reusable
recipes for future interfaces: udev rule `TAG+="uaccess"`
**numbered below 73**, PipeWire split of a Pro Audio sink into stereo
pairs, WirePlumber anti-suspend rule, user service. The SSL 12
(douze) is the pilot case; see `code/modules/Apps/douze/STUDY.md`.

## What is the split?

A multichannel box (EVO 8: 6 USB channels, SSL 12: 8 in Pro Audio) appears
in PipeWire as **a single device** with 6/8 channels. A stereo application
playing to it often ends up spread over the surround channels, and
it is impossible to say "Spotify on output 3-4, the DAW on 1-2, the
click on headphone A".

The **split** cuts that single stream into several **virtual stereo
devices**:

- `evo8_main_output` → channels 1/2
- `evo8_output_3_4` → channels 3/4
- `evo8_loopback_output` → channels 5/6 (loopback)
- `evo8_mic_1_2`, `evo8_mic_3_4`, `evo8_loopback_capture` on the capture side

This split is created by the `mixbay-evo8-split.service` user service
when the card is connected, and destroyed on unplug: an absent EVO 8 no
longer leaves a phantom `evo8_main_output` in the audio panel.

From the Audient EVO 8 manual:

> Pressing the Volume Control 1 button will adjust the volume of the 1+2 speaker
> outputs or the first headphone output and pressing the Volume Control 2 will
> allow you to separately adjust the volume for Speaker Outputs 3+4 or the
> second headphone output.

> Artist Mix — EVO 8 allows you to have a different mix being sent to Outputs 3+4
> … using the main speakers (Outputs 1 + 2) and having an artist using headphones
> (Outputs 3+4) with both listening to separate mixes.

Each application then targets the pair it is meant to hear, and the card's
hardware mixer does the final routing. Without the split, you cannot route
cleanly per application; with it, routing stays in the card (no
added software latency).

The split is **not** an audio quality change: it is only a stereo
view of the USB channels. It does not replace the mixer, it feeds it.

## Limitations

- **Beta cards are not natively supported.** They run in
  ALSA level 1 (volume/mute), with the `offline-beta`/`online-beta` flag. The
  universal EVO 8 model (strips, gains, 48V, mixer) is only applied after
  reverse engineering and validation of each control. Nothing is
  promised until the card has gone native.
- **No embedded DSP / plugin hosting in the interface.** Mixbay
  controls routing, volumes and the mixer on the host side; it does not load
  VSTs into a card and does not drive manufacturer DSPs (UAD Apollo type,
  Antelope, etc.). Plugins stay on the DAW/host side.
- **No firmware update, no manufacturer app.** Reverse engineering relies
  on what the card exposes over USB; purely firmware
  features stay out of reach until proven otherwise.
- **SSL 12**: Mixbay exposes master volumes, mutes and the mixer via douze. The
  preamps, 48V, full monitoring and the USER buttons stay in
  Omarchy360 (douze); the "Open Omarchy360 mixer" button leads there. The full
  setup (udev, service, split, plugin) is done from Mixbay.
- **No forced profile/rate.** The audio pack respects `pipewire-settings` and
  reports a mismatch rather than changing a rate under a live
  session.
- **ESI UGM192**: only the USB Feature Unit is controllable (output volume and
  mute). The GAIN, MONITOR and 48V buttons are wired to the hardware: they
  emit no usable HID report and are therefore neither read nor written by
  Mixbay. The meters show the USB streams, not the button states.
- **ADAT / talkback trim / undecoded features**: experimental or absent
  depending on the card; see douze's protocol notes for the SSL 12.
- **Reverse engineering**: the real harness is `mixbay-reverse` (usbmon,
  baseline/action diff, replay with GETs/acks, `--dry-run`). The known pitfalls
  remain read-modify-write sequences, timing and multi-byte HID
  reports; a beta card can stay beta indefinitely until
  hardware validation.

## Audio foundation (default pack)

Mixbay installs a conservative audio base for **all supported
interfaces**, starting with the EVO 8. It does not replace the mixer: it
makes the PipeWire graph predictable underneath.

```bash
mixbay-audio-foundation --status          # readable state
mixbay-audio-foundation --status --json   # for the TUI / scripts
mixbay-audio-foundation --needs evo8      # exit 1 + what is missing (0 = ready)
mixbay-audio-foundation --setup --device ID  # card-specific setup, without the base
mixbay-audio-foundation --apply [--restart]
mixbay-audio-foundation --remove
```

The foundation is only applied to a card that has **already been connected once** (present
in `connected-interfaces.json`): a merely downloaded profile has no node to
match yet. Downloading only runs the card-specific setup
(`spec.setup`), never the base.

What it lays down:

- **udev**: `70-mixbay-evo.rules` with `TAG+="uaccess"` for `/dev/evo4` and
  `/dev/evo8` — access without the `dialout` group or a re-login — plus the EVO 8
  capture helper (EU51);
- **WirePlumber**: `50-mixbay-interfaces.conf`, anti-suspend
  (`session.suspend-timeout-seconds = 0`), `node.pause-on-idle = false`,
  `channelmix.upmix = false` for Audient / RME / ESI / PreSonus / SSL 12;
- **EVO 8**: split of the 6-channel USB node into stereo — `evo8_main_output`,
  `evo8_output_3_4`, `evo8_loopback_output`, `evo8_mic_1_2`,
  `evo8_mic_3_4`, `evo8_loopback_capture` — built from the real node name
  (card serial), not a hard-coded name; the streams target the pro-audio ports
  by name (`AUX0..AUX5`), since FL/FR/FC/LFE/RL/RR would all land on AUX0/1;
- **EVO 4**: left to ALSA UCM ≥ 1.2.16 (stereo output + split captures
  already correct). A 4-channel split exists as an opt-in
  (`--force-evo4-split`) for systems without UCM;
- **per-card defaults**: each card provides its default sink/source —
  EVO 8 → `evo8_main_output` + `evo8_mic_1_2`, UCX II → `HiFi__Line5__sink`
  + `Fireface`, EVO 4 → its split. A downloaded card can declare
  `spec.foundation`; without it, its connection log `match` serves as the
  fragment. Written at login via `mixbay-audio-defaults.service`;
- **kHz**: if `pipewire-settings` already manages the clock
  (`90-mosquitomarchy-pipewire.conf`), the pack does not touch it. Otherwise it writes
  `50-mixbay-audio.conf` (48 kHz default, 44.1–192 kHz allowed,
  quantum 1024). `--status` compares the graph frequency to the device's
  and reports a **mismatch**.

The TUI exposes the same state in **Settings → Audio foundation**: list of
already connected cards, install/remove per card with confirmation, choice of the
default/priority card, and reset of the connection log. Applying or
removing briefly restarts PipeWire (warning in the confirmation).

The EVO 4 and the EVO 8 now share the same **LEVELS** screen: the bars
are generated from the `Spec` (IN1-4 + LP5/6 and PC1-4 + LP5/6 on EVO 8;
IN1/2 + LP3/4 and PC1/2 + LP3/4 on EVO 4), and the USB nodes are discovered
in the live graph.

### Settings

- **Levels Guard absent**: the page shows a warning
  (`Levels Guard is not installed`) when neither the helper nor the plugin exists:
  some Mixbay features cannot work without it, and installing it
  is recommended for clean operation.
- **Listed interfaces**: `Only connected` (default), `All supported`,
  `Only used` (cards already seen in the connection log).
- **Launch Mixbay at startup** and **Launch Mixbay in scratchpad**: active by
  default at install. The first adds the line `o.launch_on_start` in
  `~/.config/hypr/autostart.lua` **and** enables `mixbay-autostart.service`
  (reliable paths when the Lua event does not fire at login); `--run` is
  protected by `flock`, so both paths launch only one TUI. The
  second parks the TUI in
  `special:scratchpad` (usual Omarchy toggle) **immediately**:
  `mixbay-startup --place` moves the already-open window, without waiting for the
  next login. `--run` also reuses an existing instance instead of
  launching a second one.
- **Let Mixbay handle external windows**: active by default. When Mixbay
  opens an external GUI (oscmix GTK/Qt/web): if the TUI is in the
  scratchpad, the new window goes to the smallest empty workspace on
  the focused screen (Omarchy gives a block of ten per screen) and takes
  focus; otherwise Mixbay is parked in the scratchpad **before** the
  launch, silently: the GUI tiles normally on the active workspace
  and keeps focus, with a notification reminding of `SUPER + S`.
  Disabled, Mixbay launches the GUI without touching the windows.
- **Detect plugged interfaces** (active by default): the watcher follows
  PipeWire events (`pactl subscribe`), without periodic polling. A
  supported card plugged in while Mixbay is open opens the same
  confirmation as the library, naming it, when its profile is missing.
  A profile that is merely behind on version does not trigger this prompt.
- **Notify when an interface is connected** (active by default): the
  watcher installed by the setup sends a `Mixbay` notification even when
  the TUI is closed. An **unsupported** card is also reported, as
  such (`Not supported by Mixbay yet.`), with no install offer.
  The text is the same whether Mixbay is open or not: title
  `<card> connected`, `Install it` button when the profile is missing, otherwise
  `Open UI & Use it` (which picks the card as the interface and opens the
  profile's default UI). They fade away on their own after a few seconds:
  the Omarchy shell shows **critical** notifications until they are
  closed, so these notices use normal priority, except when
  **Keep notifications on screen** is enabled. The systemd
  `mixbay-card-watcher.service` (user) stays active between sessions.
- **Notify when an interface is disconnected** (active by default): same
  watcher, for unplugging. Independent of the option above; a
  removed card sends `<card> disconnected.` The Move keeps its
  `Go back` action when a rate has been pinned (also persistent). Greyed out when
  detection or the watcher is off.
- **Card watcher**: `Always on` (default), `Only when Mixbay is open`, or
  `Off`. In `Off`, the two options above are greyed out and shown
  `off`; their values are kept and return on re-enabling.
- **Aggregate devices** (category right after the watcher): a single option, **Aggregate output volume controls**, modelled on the interfaces' one — aggregates selected in Levels Guard only, `free` by default, frozen without Levels Guard. Creation stays on `n` in the aggregate list.
- **Levels Guard**: if the plugin is installed but its panel has disappeared
  from the Omarchy bar (shell.json restored, shell reloaded, clone
  deleted), the watcher sends a `Levels Guard needs repair` notification
  with `Repair now` and `Stop asking` — at every startup, when the bar or
  the plugin changes, and on the transition from `ok` to partial. A totally
  absent Levels Guard is never reported here: the Settings page explains what
  cannot work without it. `Stop asking` creates
  `~/.config/mosquitomixbay/levels-guard-off` (delete it to re-enable
  the reminders).
- **Audio foundation**: list of already connected cards, install/remove per
  card with confirmation, choice of the default/priority card, and
  **Reset connection history** (the separate log
  `~/.config/mosquitomixbay/connected-interfaces.json`).
- **Add an audio interface**: scan of non-native USB cards, beta addition,
  and the `mixbay-reverse` harness (usbmon) to capture/label/replay.

## Aggregate devices

An aggregate is a **local recipe** that turns several interfaces into a
single virtual output (and optionally a single input) via
`libpipewire-module-combine-stream`. Enabling writes only these modules
into a drop-in `~/.config/pipewire/pipewire.conf.d/zz-mixbay-aggregate.conf`,
then restarts the audio stack in a controlled way (see below); no global
clock is forced, no audio daemon is added.

- `Devices → Aggregate devices`: the menu lists the recipes then the raw
  links in two sections aligned like **Audio interface profiles**. Each
  recipe shows `[■ online]  n out / m in` when it is active and all
  its members are in the graph, `[offline]  n out / m in` when it is
  active but a member is missing (greyed line), and `[deactivated]  n out / m
  in` when it is disabled. The badge takes the old `active` column
  and the separate status line (name, `active`, Hz, resampling) has been removed.
  `n` opens **Pick the interfaces to aggregate**: **Inputs on the left, Outputs on
  the right**. Each card is a **folder** collapsed by default; `enter` on
  the header collapses/expands it, `tab` checks the whole card on one side, `tab` on a
  block checks only that block. The blocks are the channels themselves (`1`, `2`,
  `3`, `4`) and `Loopback`, with short, stable names derived from the node
  name, so identical online and offline. `S` links the block's stereo pair
  (`1↔2`, `3↔4`): checking one channel checks the other, and linked blocks are
  prefixed `~`. `r` renames the block (empty = automatic name). The card's raw
  Pro node is hidden at creation as soon as its split loops exist
  (they carry the same channels); an older recipe that still contains it
  shows it as `Pro 1/2`.
  The selection, open folders and links are saved in
  `~/.config/mosquitomixbay/aggregate/draft.json`: they survive a
  Mixbay restart, and only `c` or a successful creation clears them. Manual
  names live in `labels.json`, shared by all recipes.
  `enter` on a recipe opens a read-only page, same grid as
  creation but limited to that recipe's blocks and their links; a block
  whose interface is disconnected is greyed out, along with its line. This page
  changes nothing: `enter` only acts on **Back** to leave, and neither `enter` nor
  `a` enables/disables there. Enabling and disabling stay in
  the list (`a`).
- `Settings → Aggregate devices` (after **Interface watcher**) contains a
  single option, modelled on **Audio interface output volume controls**:
  **Aggregate output volume controls: free / hardware & UI exclusive**. It only
  concerns the aggregates selected in Levels Guard, requires Levels
  Guard (otherwise `free` frozen with `(always free without Levels Guard)`) and
  behaves like its model when Live Mode locks the output. Both sides of the same card are aligned first of all, even if
  that breaks alphabetical order between cards; an asymmetric block keeps its
  lines, grouped by card, never interleaved. The tree appears **only where
  it connects**: at least one validated input and one validated output are needed. It is
  offered when one direction is already validated and the cursor hovers over a
  cell of the other column, then stays displayed when both are validated;
  it reorganizes as links are made. No tree for a card with
  only one side (HDMI). The line starts from the input's dot, joins the
  vertical spine, crosses a central bar of fixed length, then retraces the path
  mirrored toward the output. A validated link is in the accent colour. A
  hover suggestion places the bar on its own line: its grey line therefore
  always goes from the dot to the bar, never further and never interrupted in the void.
  Each glyph carries a branch for each line that reaches it: a bar
  line that is also a branch is a `┬`/`┴` or a `┼`, never a corner
  without arms, and the junctions close even when both sides do not
  share any line. The column width is computed from the blocks,
  so it does not move when a folder collapses or expands; the output
  line only lengthens to the output under the cursor.
  The boxes become dots `○`/`●` as in the other TUIs: on the
  input side the dot is to the right of the text with the `◀` cursor to its right; on the
  output side the `▶` cursor is to the left of the dot; a single space separates each
  dot from its word; the column titles align with the text (`Inputs`
  against the end of the labels, `Outputs` on their first letter), including
  for a line whose other side is empty. A folder header carries
  `▸`/`▾` and the `selected/total` count for its side.
  Cards with both sides are shown before the one-sided cards
  (HDMI after Quantum ES 4). The cursor highlights only the active cell,
  never the whole line. `j/k` or `↑/↓` change line (the `Back` line is
  reachable), `h` or `←/→` switch column, `enter` collapses/expands a
  folder (or asks for a name on a block), `tab` checks/unchecks, `S` links or
  unlinks the `1↔2`/`3↔4` stereo pair, `r` renames a block, `c` clears the
  selection and the view, and `enter`/`l` ask for a name or go back
  on `Back`. The selector shows the same labels as the audio panel
  (`alc257 analog`, etc.) and **always excludes Superwhisper**.
- `a` enables/disables the selected recipe. Enabling (re)writes the
  drop-in `zz-mixbay-aggregate.conf`, then runs
  `systemctl --user restart pipewire pipewire-pulse wireplumber` and waits for
  the `agg_<slug>` node to appear (15 s max). It is a brief but
  deliberate audio cut: it is the only reliable way to load `combine-stream` into the
  real daemon with per-member resampling. The enable and
  disable confirmations explicitly warn about the restart and the audio cut.
  A failure (config refused, node absent) restores the previous file and
  restarts the stack; never a
  half-loaded aggregate. The `agg_<slug>` sink then appears in the Omarchy audio
  panel as a normal output, and choosing that output is up to
  the user. Disabling first removes the drop-in, restarts, then
  erases `active.json`; a crash in between is therefore repaired at login.
- Each member has its drift correction (`resample.quality`, default 4) except
  when it shares a `clock.name` with the master (`resample.disable`). The
  rate/quantum and whether resampling is active are displayed; no
  bit-perfect is promised.
- One active aggregate at a time. The drop-in is re-read by PipeWire on each
  login; `mixbay-aggregate.service` then regenerates the file from
  `active.json` (so a modified recipe or a deleted drop-in repairs itself) and
  re-registers the expected links. `mixbay-aggregate-guard.service` listens to
  `pw-mon` (events, never polling) and replays the links that a graph
  editor may have removed — without ever disconnecting any. Enabling starts the
  guard and disabling stops it, even for an aggregate created after login.
- `p` repairs manually, `d` deletes a recipe, `L` shows the available
  lock action (`unlock` or `re-lock`) and disappears when Live Mode
  does not lock aggregates.
- `~/.config/mosquitomixbay/aggregate/` contains the recipes, `active.json` and
  the lock files; the drop-in lives in
  `~/.config/pipewire/pipewire.conf.d/` and the expected links in
  `$XDG_RUNTIME_DIR/mixbay-aggregate.json` (no module IDs anymore).

```bash
mosquito-mixbay-actions aggregate-status-json
mosquito-mixbay-actions aggregate-save studio --node <sink> --node <sink2> --input-node <source>
mosquito-mixbay-actions aggregate-activate studio
mosquito-mixbay-actions aggregate-deactivate
mosquito-mixbay-actions aggregate-repair
```

Targeting uses a **multi-key selector** (`device.name`,
`api.alsa.card`, `device.profile.name`, `node.name` as a last resort), not a
node name alone: an ALSA/UCM profile change does not make the recipe
silent. After activation, the graph is re-read to check that each member
really received a stream; otherwise the aggregate is `degraded`, never silently
`active`. A member can never be a monitor or another aggregate.

## Live safety and links between modules

- Live Mode `AGGREGATE_LOCK` (default on) writes a lock that **every** mutating
  `aggregate-*` command checks before writing. The UI greys out lines with
  `(locked by Live Mode)`. The active recipe is never restored at the
  end of the session: an explicit unlock followed by a change survives.
- The **pipewire-settings** panel exposes `aggregate_active` /
  `aggregate_locked` and locks rate/quantum while an aggregate is active
  (unlock `L` with confirmation). Its backend also refuses a direct
  `set-rate` while the lock is set.
- Mixbay's patchbay ignores `agg_*` links: `patchbay-apply --replace`
  cannot unplug an aggregate. qpwgraph, on the other hand, remains free: that is the role
  of the guard and of `aggregate-repair`.
- Levels Guard does not recognize `agg_` nodes: an aggregate's volume stays
  software and adjustable, even live. This is deliberate.

## PipeWire patchbay (raw links)

The mixer and the patchbay are two **separate** layers: the mixer chooses what
each channel contains (gains, sends, bus), the patchbay chooses which PipeWire
nodes are connected to each other. Changing one does not change the other.

Raw links remain accessible at the bottom of the **Aggregate devices** screen.

The patchbay is **explicit**: nothing is applied automatically on
plug-in or at startup. `qpwgraph` remains the graph editor; mixbay
only knows how to save the current hardware wiring and restore it.

```bash
mosquito-mixbay-actions patchbay-status-json        # nodes, links, presets
mosquito-mixbay-actions patchbay-save studio        # current wiring → preset
mosquito-mixbay-actions patchbay-apply studio       # adds the missing links
mosquito-mixbay-actions patchbay-apply studio --replace  # also removes the extra
```

A preset only contains the links touching a hardware audio interface and
the fingerprint of the interfaces used (name, class, channels). If the interface
changes, the apply is refused rather than wiring halfway. By default the apply
**adds** without ever cutting an existing link; `--replace` only removes
hardware links absent from the preset, never purely software links.

In the TUI, raw link presets are at the bottom of **Aggregate devices**,
prefixed `link: `; `enter` applies. Reading is on demand (`r`), with no
background monitoring. `s` asks for a name and **only creates**: an empty or
already-taken name is refused, never overwritten. The `patchbay-save` CLI keeps its
explicit overwrite. Neither a "Refresh" button nor a "Save current wiring" line:
the `r` / `s` shortcuts are enough.

## Native volume guard (Levels Guard module)

The guard lives in the sibling **Levels Guard** module, not in Mixbay. Installing
Mixbay alone touches neither Omarchy's audio panel nor the media keys.

- Omarchy audio panel: patched clone `mosquito.levels-guard`, installed in
  `~/.config/omarchy/plugins/` from the upstream panel, with Omarchy
  validation and backup of `shell.json` (`shell.json.levels-guard.bak`);
- media keys: block marked `levels-guard` in
  `~/.config/hypr/bindings.lua`, which delegates to Omarchy as soon as the default
  interface is no longer managed by Mixbay.

On a managed interface, the panel replaces the slider with a full, non-adjustable
bar (100 %), with no button; the input peak meter stays real.

The **Audio interface output volume controls** setting (Settings) writes
`allow_native_volume` in `ui.json`; the panel re-reads it live. `free`
lets the keys and the other surfaces drive the volume; *hardware &
UI exclusive* reserves the hardware volume for Mixbay. It is greyed out and frozen on
*free* as long as `mosquito.levels-guard` is not active (nothing blocks the
native keys then). During a Live Mode session where `LOCK_OUTPUT_VOLUME`
is active (default), Live Mode takes over: `allow_native_volume` switches to `false`
(the previous value is restored on deactivation) and the line is
greyed out on *hardware & UI exclusive* with `(locked by Live Mode)`. When it is
active and the interface
selected on the output is managed by Mixbay, the volume keys drive its
hardware volume (in 5 dB steps, ±1 dB with ALT) and the mute via
`mosquito-mixbay-actions`, with the OSD showing the resulting level. On a managed
interface, the panel shows the maximum volume icon. The panel subtitle
gives the current PipeWire clock (`48kHz / 1024spls`, refreshed while the
panel is open) instead of the old mood labels. The guard only blocks those
surfaces: direct `pactl`/`wpctl` and applications are never
intercepted. With *hardware & UI exclusive*, a blocked key still shows
the OSD with its icon and 100 %, but the level bar empty (0 %).
If the upstream panel changes,
the update refuses to refresh the clone (delete the folder, or
reinstall Levels Guard, to start over from upstream).

## Files

```
mosquitomixbay/
  mosquito-mixbay            dispatcher (TUI if tty, foot otherwise)
  mosquito-mixbay-actions    non-interactive backend (scripts, live-mode)
  setup-mosquitomixbay.sh    installer (Go build + Hyprland + foundation)
  compat/                    first-connection welcome (udev/kmod/split)
  foundation/                default audio pack (udev, WP, split, kHz)
  harness/                   mixbay-reverse (usbmon capture/diff/replay) + tests
  docs/                      AUDIO-PROTOCOLS-LINUX.md (reference report)
  tui-go/                    single binary (TUI + CLI) on tui-kit
    drivers/                 Driver iface: evo.go, alsa.go (+ tests)
    meters/                  pw-record f32 capture + ballistics (+ tests)
    patchbay/                pw-dump graph, link presets (+ tests)
    aggregate/               recipes, selectors, combine-stream modules (+ tests)
    ui_blocks.go betaui.go library_ui.go foundation_ui.go setup_ui.go aggregate_ui.go
    profiles_cli.go session.go view.go evo_tui.go ugm_tui.go move_tui.go
    evo_anim.go meters_ui.go patchbay_ui.go ui_openers.go cli.go model.go main.go
  README.md  INTEGRATION.md
../levels-guard/            separate module (Omarchy panel + media keys)
```

On-disk state: `~/.config/mosquitomixbay/ui.json` (display filter +
`allow_native_volume`), `~/.config/audient-evo-py/<dev>/` (shadow `.mixer-state.json`
shared with evoctl, `config.json`, the named snapshots and `.output-mute.json`
for the emulated output mute — the `default` preset does not exist on disk, it
is provided by the binary and protected), `~/.config/mosquitomixbay/<dev>/demo.json`
(DEMO), `~/.config/mosquitomixbay/pipewire/<preset>.json` (patchbay),
`~/.config/mosquitomixbay/aggregate/` (aggregates + live lock),
`~/.config/mosquitomixbay/cards/<id>/` (profiles), `foundation.json` +
`connected-interfaces.json` (audio foundation, written by the shell),
`onboarding.json` (first plug-in), `reverse/` (usbmon harness),
`profiles.json` + `~/.cache/mosquitomixbay/profiles-index.json` (repository).
