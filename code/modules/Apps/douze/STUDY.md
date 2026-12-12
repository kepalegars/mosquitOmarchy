# douze + Omarchy360 — full study and Mixbay integration plan

> Sources studied (clones from 31/10/2026):
> - `xenicle/douze` — control daemon/CLI for the SSL 12, reverse-engineered USB protocol.
> - `FenrirRhogar/omarchy360` — Omarchy plugin (bar + overlay) for that daemon.
> - `07dcolem/omarchy-target-boot` — "reboot into" plugin (used as a
>   reference for the `reboot-into-windows` module, not for audio).
>
> This report is a working document: it describes what the projects do,
> what is reusable in Mixbay, and what is not (licenses,
> dependencies, hardware limitations).

---

## 1. Executive summary

**douze** does for the SSL 12 what Mixbay does for the EVO: it makes
controllable in software what the box does not expose as standard. The difference is that
the EVO goes through a small kernel module (`evo_raw`, USB ioctl), whereas the
SSL 12 has a **second vendor-specific USB device** (`31e9:0024`) whose
protocol has been captured and decoded. douze is therefore at once:

- a **userspace driver** (pyusb/libusb) that owns the control interface,
- a **local HTTP daemon** (`127.0.0.1:1212`) that keeps state, pushes it to the
  card and serves events (meters, front-panel buttons, clock),
- a **web GUI** and a **VST3 host** (`Douze FX`) that inserts plugins into
  the PipeWire graph.

**Omarchy360** is a native Omarchy front end (QML/Quickshell) for that daemon:
strips, cue bus, monitoring, USER buttons, profiles, an "apps" page with
per-application routing and meters. It never touches USB itself: it
consumes douze's HTTP API and PipeWire for the rest.

For Mixbay, the most reusable parts are:

1. **The "first connection" onboarding layer**: a single prompt per interface
   (udev, kmod, PipeWire split, WirePlumber rule), accepted once.
2. **The PipeWire "Pro Audio" recipes**: splitting an 8-channel sink into
   four stereos, `node.passive`, `dont-reconnect`, `target.object`, and the
   WirePlumber anti-suspend rule.
3. **The udev policy**: `TAG+="uaccess"` **numbered below 73**, otherwise the rule
   is silently ignored.
4. **Omarchy360's mixer model** (strips, bus, DIR, FOLLOW, stereo links,
   per-app routing): this is pure logic, portable to Go.
5. **The reverse engineering method**: USB captures, fixtures, only
   observed writes, shadowing of write-only controls.

What is **not** reusable as is: douze's code is **AGPLv3**.
MosquitOmarchy is MIT. You can reuse the **protocol facts** (CC0) and
reimplement, or keep douze as an **external daemon** and talk to its HTTP
API — that is the recommended path for Mixbay. Omarchy360 is MIT: its UI
logic can be reused with attribution.

---

## 2. douze — actual architecture

### 2.1 Files and responsibilities

| File | Role |
|---|---|
| `tools/sslctl.py` | Control CLI: `status`, `show`, `master`, `channel`, `fader`, `route`, `48v`, `hpf`, `inst`, `phase`, `dim`, `cut`, `mono`, `alt`, `talk`, `altspk`, `loopback`, `bus`, `user`, `sync`. Keeps the logical state in `~/.config/sslctl/state.json` and compiles it into the gain matrix. |
| `tools/douze.py` | Daemon: USB handshake, 150 ms keepalive, meter reads, state restore on plug-in, HTTP API `GET /state`, `POST /api`, `GET /events` (SSE), web GUI. |
| `tools/douze.html` | Local web GUI (http://localhost:1212): mixer, monitoring, profiles, FX. |
| `tools/douzefx.py` + `fx/` | VST3 host: one process per strip, plugin chain, virtual mic/sink, one throwaway process per file for scanning. |
| `tools/install-pipewire.sh` | Finds the card's ALSA node name (contains the serial number), fills in the template and installs the WirePlumber rule. |
| `tools/sslctl.py` / `ssldecode.py` / `usbdump.py` | Protocol capture/decoding tools. |
| `PROTOCOL.md` | Reverse engineering notes, public domain CC0. |
| `captures/` | `.pcapng` captures + experiment log. |
| `systemd/douze.service` | User service, `WantedBy=graphical-session.target`. |

### 2.2 The core model: a gain matrix, not a mixer

The box has **no faders, no pans, no mutes, no solos**. It exposes a
**source → bus crosspoint gain matrix**. SSL 360 (and douze) emulates the rest
on the host side:

```
instance = 30 × layer + source_slot
layers  : 0/1 = Mix 1-2 L/R
          2/3 = Line 3-4 L/R
          4/5 = HP A L/R
          6/7 = HP B L/R
slots   : 0/1 = Playback 1-2 L/R, 2/3 = Pb 3-4, 4/5 = Pb 5-6, 6/7 = Pb 7-8,
          8–11 = Analog 1–4, 24–28 = bus returns
value   : linear gain u32 LE, 0 dB = 2^25, 0 = -∞
```

- **Mono fader**: same value in both L/R layers of the bus.
- **Stereo fader**: slot L → layer L, slot R → layer R.
- **Pan**: constant-power law, **−3 dB at center**; cell =
  level + pan.
- **Cut**: writes 0 into the channel's cells, then restores.
- **Solo**: writes 0 into the cells of all other channels, all
  layers, then restores.
- **DIR**: source at 0 dB into the target bus + sends at -∞; OFF restores.
- **FOLLOW MIX 1-2**: device boolean (sub 07, control 7); a bus that follows
  ignores its own sends **and DIR** — hence the Omarchy360 fix that
  disables FOLLOW when DIR is activated.
- **AFL**: main mix at -∞ + bus return (slots 26/27) at 0 dB, then
  restoration.

Consequence for Mixbay: the same split of "logical state → compilation into
hardware controls" is already the EVO's (MU60 shadow, snapshots). An SSL 12
driver in Mixbay should keep an identical logical state and write
the matrix, not expose non-existent "faders".

### 2.3 The USB protocol in one page

Topology: the SSL 12 is an internal Microchip hub `0424:2422` with two
devices:

| Port | VID:PID | Role |
|---|---|---|
| 1 | `31e9:0024` | "SSL Control I/F", vendor-specific, bulk EP `0x81` IN / `0x02` OUT, 64 bytes |
| 2 | `31e9:0005` | "SSL 12", UAC2 audio, `snd-usb-audio` |

- **No kernel driver** attaches to the control interface: direct libusb access.
- Frame: `ff | opcode | len | payload | checksum`, checksum =
  `(opcode + len + sum(payload)) & 0xff`.
- IN: every 64-byte USB packet starts with `31 xx`, followed by a continuous
  byte stream; you must strip the header of each chunk and
  reassemble.
- Handshake: `ff 01`, `ff 02`, `ff 05`, `ff 4b`, `ff 4e`, then 36 × `ff 13`
  (groups/LEDs), then `0x6b` (get/set parameter).
- Keepalive `0x1b` every 150 ms; meters `0x6c sub 09` ~20–25 frames/s.
- `0x6b` responses come back as `0x6c` (opcode+1).
- Continuous sets (sub 06) have no ACK; booleans (sub 04) have a
  sub 05 echo.
- `MU60` (EVO mixer) does not exist here: on the SSL 12, the matrix is readable and
  writable, but **faders/pan/mute/solo stay on the host side**.
- **Clock**: notification `0x11`, first u32 = actual device rate
  (44100, 48000, 192000 observed). douze re-reads it every 20 s, because the
  card can change rate without notifying (replugging).
- **Meters**: `0x6c sub 09`, calibrated indices (0–3 Analog, 12/13 Pb 1-2,
  14/15 Line 3-4, 16/17 HP A, 18/19 HP B, 20/21 Monitor, 22–27 Pb 3-8).
- **LEDs**: `0x13` groups indexed by **physical button** (0x0c CUT, 0x0d
  ALT, 0x0e TALK), not by function; needed when a button is reassigned.
- **No shutdown sequence**: traffic stops abruptly.

### 2.4 What is still unknown / experimental

- Some SETTINGS/clock controls (`sub 07 : 0x0d, 0x0e, 0x1f`,
  `sub 08 : 0x0a, 0x10, 0x1a`, `sub 06 : 0x08, 0x1c`) identified but not
  decoded.
- ADAT 1–8: slots and meters presumed, **never tested with an optical
  source**.
- Talkback trim/routing: fixed in firmware, not adjustable.
- Firmware 1.41 vs 1.44: a few differences (gui button, talkback meters).

---

## 3. PipeWire, Pro Audio and kHz handling

### 3.1 Why the Pro Audio profile is mandatory

The card exposes 8 playback channels **only** in the "Pro Audio" profile.
In the default duplex profile, the `pro-output-0..7` ports do not exist:
the PipeWire split creates four loopbacks that connect to nothing. This is the
first cause of "the `ssl12.pbXX` sinks never show up".

Check:

```bash
pw-link -o | grep -i solid
# should list …pro-output-0:playback_AUX0 … AUX7
pactl list cards short
```

### 3.2 The split into four stereos

`pipewire/99-ssl12-sinks.conf` is a **template**: `@SSL12_NODE@` is
replaced by the ALSA node name, which contains the serial number and therefore
differs from one machine to another.

Each pair is a `libpipewire-module-loopback`:

```ini
capture.props = {
  node.name = "ssl12.pb12"
  media.class = Audio/Sink
  audio.position = [ FL FR ]
}
playback.props = {
  node.name = "ssl12.pb12.out"
  audio.position = [ AUX0 AUX1 ]
  target.object = "<alsa_output.usb-...pro-output-0>"
  node.dont-reconnect = true
  stream.dont-remix = true
  node.passive = true
}
```

Key points:

- **`node.passive = true`**: the loopback does not force the card to stay
  active; it follows the stream.
- **`node.dont-reconnect = true`**: if the ALSA node is recreated (boot,
  hot-plug, USB reset), the loopbacks **do not reconnect on their own**.
  douze repairs at startup with `pw-link`; without a daemon, you have to do it
  by hand.
- **`stream.dont-remix = true`**: no automatic channel remix.
- **`target.object`**: the ALSA node name, not an index.
- **`media.class = Audio/Sink`** on the capture side: apps target
  `ssl12.pb12` like a normal output.

### 3.3 WirePlumber: never suspend the card

The loopbacks are passive. As soon as nothing is playing, the SSL output goes
"idle" and WirePlumber suspends it after 5 s. On the first sound, the playback
stream restarts while the capture (held by a mic FX strip) has been running
since boot: PipeWire "resyncs" on every cycle, without converging →
crackles, choppy voice.

The rule:

```ini
monitor.alsa.rules = [
  {
    matches = [
      { node.name = "~alsa_(output|input)\\.usb-Solid_State_Logic_SSL_12.*" }
    ]
    actions = {
      update-props = { session.suspend-timeout-seconds = 0 }
    }
  }
]
```

Symptom in the journal:

```
spa.alsa: hw:0,0p: follower avail:10 delay:10 target:512 thr:512, resync (64 suppressed)
```

Remedy: restart **all three units together**
(`pipewire pipewire-pulse wireplumber`), never suspend the node by hand
(it comes back with a dead channel).

### 3.4 kHz: three rates not to confuse

1. **Actual device rate**: read from notification `0x11`
   (`_clock[0]`). It is the only one that matters for detecting a mismatch.
2. **PipeWire graph rate**: `default.clock.rate` (often 48000),
   `default.clock.quantum`, `api.alsa.period-size`.
3. **ALSA stream rate**: what the client requests; ALSA may believe
   44100 while the card is at 48000.

douze compares the device rate with the host's actual rate
(`douzefx.vitesse_hote()`) and exposes `_clock_mismatch`. Omarchy360 displays
`● connected 48 kHz` + `⚠ clock mismatch`. Real case: `[48000, 48000, 44100,
192000]` while ALSA believed 44100 and `hw_ptr` advanced at
48001/s; after reopening the stream, `[44100, …]` and 44097/s.

For Mixbay, the lesson is direct: **read the actual device rate**
(when the protocol exposes it) and compare it with the graph's, instead of
assuming `pactl` tells the truth. The existing `pipewire-settings` module
(`code/modules/mosquito/audio-stack/pipewire/`) is the right place to expose
`default.clock.rate` / quantum and a per-interface mismatch warning.

### 3.5 Repairing loopbacks after hot-plug

Without a daemon:

```bash
card=$(pw-link -o | grep -oE 'alsa_output\.usb-Solid_State_Logic_SSL_12_[^:]*\.pro-output-0' | head -1)
for i in 0 1 2 3 4 5 6 7; do
  pair=$(( i / 2 )); names=(pb12 pb34 pb56 pb78)
  pw-link "ssl12.${names[$pair]}.out:output_AUX$i" "$card:playback_AUX$i"
done
```

Pitfall: `pw-link -d` **by name** disconnects all streams sharing that port
name. Use port IDs (`pw-link -lI`).

---

## 4. udev, permissions, pitfalls

### 4.1 The rule and its number

The douze repository provides `udev/99-douze.rules`:

```udev
SUBSYSTEM=="usb", ATTRS{idVendor}=="31e9", ATTRS{idProduct}=="0024", MODE="0660", GROUP="audio"
```

Omarchy360 recommends instead:

```udev
SUBSYSTEM=="usb", ATTRS{idVendor}=="31e9", ATTRS{idProduct}=="0024", TAG+="uaccess"
```

**Major pitfall**: `TAG+="uaccess"` is processed by `73-seat-late.rules`. A
`99-*` rule with uaccess **does nothing** (it is applied too late).
You need a number **< 73** (`70-douze.rules`) or use `MODE`/`GROUP`
(but then you must be in the `audio` group and log back in).

The `code/modules/Apps/douze/setup-douze.sh` module installs `70-douze.rules` with
uaccess: no group to add, no re-login.

### 4.2 The daemon owns the interface

`sslctl` and the daemon cannot talk to the card at the same time. If
`python tools/sslctl.py info` says "permission denied":

1. `lsusb | grep 31e9` → must show `31e9:0024 SSL Control I/F` (if only
   `0005` appears, the card is in a mode that hides the control interface:
   replug it).
2. `getfacl /dev/bus/usb/*/*` → the user must have the uaccess ACL.
3. The rule only applies to **events**: `udevadm control --reload`
   then replug.
4. Is the daemon running? `systemctl --user stop douze`.

### 4.3 Troubleshooting matrix (douze + Omarchy360)

| Symptom | Likely cause | Action |
|---|---|---|
| `douze offline` | daemon stopped | `systemctl --user status douze` |
| `SSL 12 not connected` | card absent/hub | check USB, direct port |
| `USBError: Access denied` | udev rule missing/too late | rule 70 + replug |
| `ssl12.pbXX` sinks missing | non-Pro Audio profile, or node name changed | switch to Pro Audio, rerun `install-pipewire.sh` |
| Card silent, "suspended" | loopbacks disconnected after hot-plug | repair with `pw-link` (IDs) |
| Clicks/choppy voice | card suspended, resync | WirePlumber rule, restart the 3 units |
| An app has no meter | unknown channel positions | `omarchy360-peaks` (pw-record + pw-link) |
| App heard but not routed | `target.object`/pair busy | check the 3 free pairs |
| DIR has no effect | FOLLOW MIX 1-2 active on the output | disable FOLLOW (Omarchy360 does it) |
| ALT button dead | ALT SPK disabled (firmware prerequisite) | enable ALT SPK |
| Plugin UI frozen | VST editor that does not return | restart the strip; douze remembers blocking editors |
| Raw mic heard | app captures the system default, not the virtual mic | `wpctl set-default <virtual>` + explicit choice in the app |
| `LD_LIBRARY_PATH` → Windows plugins dead | yabridge/Wine | do not extend, replace; the douze launcher does it |

---

## 5. Omarchy360 — what the plugin brings

### 5.1 Architecture

- `manifest.json`: `bar-widget` + `overlay`, `keepLoaded: true`.
- `Widget.qml`: three-fader icon, overlay toggle.
- `MixerOverlay.qml`: full-screen window, keyboard focus.
- `SslView.qml`: header, tabs, strips, monitoring.
- `Douze.qml`: HTTP/SSE client.
- `Ssl.js`: SSL 12 model (channels, buses, links, DIR, app targets).
- `Mixer.js`: PipeWire helpers (props, streams, peaks).
- `bin/omarchy360-route`: per-app routing via `pactl`.
- `bin/omarchy360-peaks`: `pw-record` meters for nodes that Quickshell
  cannot read.

### 5.2 The HTTP client is the part to copy

`Douze.qml` does three very clean things:

1. **Serialized command queue**: every `POST /api` returns the full
   state; two concurrent requests could display a state older
   than the card's. Hence `queue` + `busy` + `next()`.
2. **50 ms throttle** on continuous controls: only one value (the
   last) per control goes out per 50 ms slice, and we wait for the
   current command to finish.
3. **SSE** via `curl -sN --no-buffer /events`: meters ~15/s, state echoes,
   front-panel buttons, clock. Reconnect every 2 s.

This is exactly the pattern an SSL 12 driver in Mixbay should use
if it talks to the daemon: a Go client with a queue, a throttle and an event
stream, not concurrent HTTP calls.

### 5.3 The UI model (Ssl.js) is portable

- `CHANNELS`: Analog 1–4, ADAT 1–8, Play 1-2…7-8, with meter indices.
- `LINK_PAIRS`: 1-2, 3-4, ADAT in pairs; a link collapses two strips into
  one, with stereo pan.
- `BUSES`: MIX 1-2, HP A, HP B, LINE 3-4; `busOutputs()` handles the
  Line 3-4 = two monos case (`line4` extension).
- `DIR_BUS`: pb34 → line34, pb56 → hpa, pb78 → hpb; pb12 has no DIR.
- `APP_TARGETS`: SPK, HP A, HP B, L 3-4; `SPARE_PAIRS` = pb34/pb56/pb78.
- `inMainMix`, `busFollows`, `dirOn`: the routing rules are explicit
  and testable.

It is this logic, not the QML, that must be ported to Go in Mixbay.

### 5.4 The "apps" page: per-application routing

- An app plays into **one** playback pair.
- To hear it on a bus, you move the stream to a free pair
  (`pactl move-sink-input`), then the card's matrix copies that pair
  to the desired outputs (hardware, no added latency).
- Three free pairs = three apps routed separately. A fourth is
  refused.
- If the bus "follows MIX 1-2", you must first disable FOLLOW and copy the
  main mix into the bus (levels, pans, CUT) so the rest does not change.
- DIR is disabled when an app takes the pair.
- WirePlumber remembers the pair per app; the mixer state (douze) remembers
  the routing.

### 5.5 Meters: `omarchy360-peaks`

- `pw-record --raw --rate 48000 --format f32 --channels N --channel-map
  AUX0..AUXN-1 --latency 50ms`.
- Linear peak per channel, one line every ~50 ms.
- For a **stream** (not a sink/source), `pw-record` cannot target it:
  you create a `node.autoconnect=false` node and link the stream ports with
  `pw-link` (port IDs, not names), re-linking every 3 s.
- `PR_SET_PDEATHSIG` + SIGTERM: no orphaned `pw-record`.
- `pw-dump` with a 5 s timeout: a stuck tool does not freeze the meter.

Mixbay already has `meters/` (`pw-record` f32 capture + ballistics): the
"stream mode + periodic re-link" technique is the complement to add
for apps whose channel positions are unknown.

### 5.6 Security

- The douze API only listens on `127.0.0.1`.
- douze's `omarchy360` branch answers **only to the daemon's user**
  (kernel socket table check), refuses requests
  with an `Origin`/`Host` from a web page, and bounds FX racks to
  `~/.config/douze-fx/racks/`.
- The plugin never runs `sudo`: root steps are documented and
  executed once by hand.

---

## 6. Reverse engineering method (to reproduce for other interfaces)

1. **Capture USB traffic** with Wireshark + `usbmon` (or `tshark`), on the
   vendor-specific device only.
2. **Subtract the background noise**: 150 ms keepalive, meter stream ~20/s.
   Without that, the captures are unreadable.
3. **Do one action at a time** in the vendor application, name the capture
   (`04-volume-monitor`, `12-pan`, `20-bus-modes`…).
4. **Decode the framing** and verify the checksum over all messages
   (douze: 2,988 messages, 0 errors). A wrong framing shows up immediately.
5. **Identify the (control, instance) pairs** and the sub-opcodes
   (`06` continuous set, `04` boolean set, `07` modes, `08` enum).
6. **Calibrate the scales**: linear gain `2^25 × 10^(dB/20)`, constant-power
   pan −3 dB at center, meter indices by tone.
7. **Only write observed sequences**. For write-only controls
   (MU60 EVO), keep an **on-disk shadow** and never do a GET.
8. **Test with fixtures**: `efibootmgr` lists, frames, dB formulas,
   conversions. Captures become non-regression tests.
9. **Document the facts as CC0** (like `PROTOCOL.md`) so other
   projects can reuse them without copying AGPL code.

For a new interface, the first question is not "which mixer?" but
"what is the smallest set of frames that changes a parameter, and
what is the minimal state to keep on the host side?".

---

## 7. What can be integrated into Mixbay

### 7.1 "First connection" onboarding (already started)

The `code/modules/mosquito/audio-stack/mixbay/compat/interface-onboarding.sh` module
and the call in `mosquito-mixbay` lay the foundation:

- `--needs <dev>`: lists the missing steps (kmod, udev, split, service).
- `--prompt <dev>`: `gum confirm` "Set up / Later"; "Later" is not
  recorded, so the prompt comes back on the next launch.
- `--apply <dev>`: reuses the full installer (single source of truth).
- `--accept <dev>`: writes `~/.config/mosquitomixbay/onboarding.json`.
- `--status <dev>`: `ok | offline | missing: …`.

Next step: move the dispatcher's call to the **interface selection in
the TUI** (`scrDevices` screen), so the prompt appears
"when going into its panel" and not only at launch. Add a
`compat.Step` per `drivers.Spec` and make the application asynchronous with
progress.

### 7.2 Reusable recipes, per interface

| Need | douze/Omarchy360 recipe | Mixbay adaptation |
|---|---|---|
| Vendor control access | udev `TAG+="uaccess"` in `70-*` | same rule, number < 73 |
| EVO kernel control | `evo_raw` + `/dev/evo8` | already in place |
| Pro Audio split | 4 × `libpipewire-module-loopback` | generic: N pairs, template + node name |
| Anti-suspend | `session.suspend-timeout-seconds = 0` | WirePlumber rule per interface |
| User daemon | `graphical-session.target`, `PYTHONUNBUFFERED=1`, `KillMode=mixed` | same unit for a future SSL 12 daemon |
| Write-only state | JSON shadow + snapshots | already the EVO model |
| HTTP client | queue + 50 ms throttle + SSE | Go `ssl12` driver if we keep douze |
| Unknown meters | `pw-record` + `pw-link` by IDs | add to the `meters` package |
| Per-app routing | `pactl move-sink-input` + hardware matrix | "Apps" tab in Mixbay |

### 7.3 Two paths for the SSL 12 in Mixbay

**Path A — external daemon (recommended right away).**
Mixbay adds an `ssl12` `drivers.Spec` whose backend is `BackendHTTP`:
`Status()` reads `GET /state`, the setters send `POST /api`, the meters
come from `/events`. No AGPL code copied. The user installs douze
via the `douze` module (already added), Mixbay detects the daemon on
`127.0.0.1:1212` and switches to "online"; otherwise it displays DEMO.

**Path B — embedded protocol (later, if necessary).**
Reimplement the protocol in Go from `PROTOCOL.md` (CC0), without copying
the AGPL code. That is a real project (handshake, reassembled bulk IN, keepalive,
matrix, meters, clock). Only do it if the dependency on the daemon becomes
a problem (deployment, license, latency).

**Path C — UI fork.**
The "fork the whole UI" requested in the TODO is simpler than it
looks: the value is in `Ssl.js` + `Mixer.js` (MIT), not in the QML.
Porting those rules to Go and making them generic (a `MixerModel` model with
strips/bus/DIR/FOLLOW/links) makes them reusable for EVO, SSL 12, RME,
etc. Omarchy360's QML remains a visual reference, not a dependency.

### 7.4 Step-by-step plan

**P0 — already done / this pass**
- `douze` module (clone, pyusb, udev 70, service, conditional PipeWire split,
  Omarchy360 plugin, update/uninstall).
- `reboot-into-windows` module (System entry, 15 s countdown, one-shot
  BootNext, verification, reboot).
- Mixbay onboarding base (EVO) + TODO.

**P1 — make onboarding generic**
- `Spec.Compat`: list of declarative steps per interface.
- Prompt in the TUI at selection, `onboarding.json` state.
- Asynchronous application with log/progress (no blocking of the full
  installer).
- Tests: device absent, device present without kmod, device present with everything,
  "Later" then relaunch.

**P2 — SSL 12 via douze**
- `ssl12` `drivers.Spec` + HTTP backend (Path A).
- `Status()` maps strips/bus/monitor; `Caps` exposes mixer, phantom,
  monitor, gains.
- Meters via `/events` (or `pw-record` if the daemon does not provide them).
- Tests with a fake HTTP daemon (JSON fixtures) and without hardware.

**P3 — generic UI**
- Port `Ssl.js`/`Mixer.js` to Go: `MixerModel`, `Strip`, `Bus`, `Dir`,
  `Follow`, `LinkPair`, `AppRoute`.
- An "Apps" tab with `pactl`/`pw-dump`/`pw-link`.
- tui-kit theme, no QML.

---

## 8. Risks and limitations

- **Firmware**: the protocol is verified on 1.41/1.44; an SSL
  update may change controls. Captures and tests are the only protection.
- **Unofficial writes**: douze only sends observed sequences,
  but there is no vendor API. The mixer state is volatile (the card
  forgets everything on power-off); profiles live on the host side.
- **PipeWire**: restarting the units cuts apps off; loopbacks do not
  reconnect on their own after hot-plug; `pw-link -d` by name is dangerous.
- **udev**: a uaccess rule in 99 is a silent trap.
- **License**: douze = AGPLv3, Omarchy360 = MIT, mosquitOmarchy = MIT.
  Reuse the CC0 facts or go through the HTTP API; do not copy the
  AGPL code into Mixbay without changing the project's license.
- **`omarchy360` branch**: the plugin depends on extensions proposed upstream
  (PR #1) but not yet merged. The module installs the fork's branch by
  default; `--upstream` exists to test the original repository.
- **ADAT**: experimental, never validated with an optical source.
- **Memory**: the douze daemon can consume a lot (FX, web GUI); it
  is not a lightweight daemon like `evo_raw`.

---

## 9. Useful references

- `douze/README.md` — installation, `sslctl` usage, troubleshooting.
- `douze/PROTOCOL.md` — full protocol (CC0).
- `douze/captures/` — captures and experiment log.
- `douze/tools/install-pipewire.sh` — template + node name + WirePlumber.
- `douze/wireplumber/51-ssl12-no-suspend.conf` — anti-suspend rule.
- `douze/systemd/douze.service` — user unit.
- `omarchy360/README.md` — features, installation, output matrix.
- `omarchy360/Douze.qml` — HTTP/SSE client (queue, throttle).
- `omarchy360/Ssl.js` — strips/bus/DIR/FOLLOW model.
- `omarchy360/bin/omarchy360-route` — per-app routing (`pactl`).
- `omarchy360/bin/omarchy360-peaks` — `pw-record` + `pw-link` meters.
- `omarchy-target-boot/README.md` + `bin/target-boot` — BootNext security
  model (single write, verification, reboot).
