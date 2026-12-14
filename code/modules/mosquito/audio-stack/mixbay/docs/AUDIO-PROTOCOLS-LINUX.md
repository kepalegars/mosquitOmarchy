# Mixbay — pro audio protocols report & native Linux support

**Date:** 2026-10-31  
**Scope:** everything that has been investigated, reverse-engineered, tested or
supported by Mixbay and the Linux ecosystem, to prepare an "all-in-one" tool
that maps protocols and audio systems onto Linux.  
**Status:** reference document. The implementations live in the TODOs, not in
this file.

> **This is not the Mixbay README.** It is the reference report on
> protocols / hardware / reverse engineering. The README describes how to use
> the TUI; this file describes the protocols, the interfaces and the
> architecture decisions.

> **Definition used here — "full support":** the audio stream *and* all the
> useful hardware controls (preamps, gain, 48 V, mute, routing, DSP mixer,
> monitoring) can be driven from Linux, in a stable and documented way. A
> "class compliant" box that only passes audio through is **not** full
> support, even if it works perfectly for playback/recording.

---

## 0. Executive summary

1. **Linux can do audio with almost every class-compliant USB interface.**
   The real problem is not the audio stream, it is the **control plane**:
   internal mixer, preamps, 48 V, routing, loopback, vendor DSP. That control
   plane is proprietary on most recent cards.
2. **Full support exists, but it is rare and often the result of community
   reverse engineering.** The most complete cases in 2026: Focusrite
   Scarlett/Clarett/Vocaster (kernel driver + `alsa-scarlett-gui`), Audient
   EVO 4/8, SSL 12 (`douze`), RME HDSP/HDSPe, RME Digiface USB / Fireface
   802/800 (`Openface Mixer`), Tascam US-16x08, MOTU PCI-424, Echo Audio PCI,
   M-Audio Delta / ice1712 cards, Universal Audio Apollo (`open-apollo`,
   experimental), and a few professional PCI/PCIe cards (Digigram,
   AudioScience, Merging RAVENNA).
3. **Dante has no official Linux driver.** The only practical path is
   `inferno` (an unofficial Rust implementation, user-space, with an ALSA
   plugin and PTPv1/PTPv2), plus `network-audio-controller` for control. It is
   **not** a kernel driver and it is **not** supported by Audinate.
4. **ADAT is not a software protocol.** It is an optical transport (8 channels
   at 44.1/48 kHz, 4 at 88.2/96, 2 at 176.4/192). Linux supports it if the card
   exposes the ADAT channels in ALSA. There is no enumeration, no control and
   no generic ADAT driver.
5. **The "Audio MIDI Setup" idea is good for Mixbay**, as long as it is
   translated into Linux concepts: clock domain, sync source, drift correction
   through adaptive resampling, virtual aggregate. The macOS model is simple
   because it hides resampling; Mixbay must show it without making it
   mandatory.
6. **Architecture recommendation:** Mixbay must explicitly separate the *data
   plane* (ALSA/PipeWire/JACK) and the *control plane* (USB vendor, HID, bulk,
   MIDI SysEx, HTTP, OSC, mDNS). That is what makes it possible to add Dante,
   Apollo, ADAT and the cards without rewriting the UI.

---

## 1. Method, evidence levels and caveats

This report mixes three kinds of information, deliberately kept apart:

| Level | Meaning |
|---|---|
| **Hardware verified** | tested on a real card, at least by one public source or by the Mixbay project. |
| **Upstream / kernel** | support in the Linux kernel, ALSA, FFADO or an official vendor driver. |
| **Community** | reverse engineering project, often experimental, sometimes not tested on every card. |
| **Claimed** | the vendor or the project announces support, without independent validation. |

Caveats:

- Proprietary protocols are documented here **for interoperability**.
  Reverse engineering may raise licensing, patent and warranty questions. The
  projects cited have their own licences and disclaimers.
- A card may work for audio and **lose its controls** if the firmware changes.
  "Full" support is never permanently guaranteed.
- Product names belong to their vendors. This document is not affiliated with
  any of them.

---

## 2. Layered model: what Mixbay has to model

```
┌─────────────────────────────────────────────────────────────┐
│ Applications: DAW, browser, OBS, player, live mode           │
├─────────────────────────────────────────────────────────────┤
│ Audio server: PipeWire (graph, clock, resampling) / JACK     │
├─────────────────────────────────────────────────────────────┤
│ ALSA: PCM, ctl, sequencer, UCM, profiles                     │
├─────────────────────────────────────────────────────────────┤
│ Drivers: snd-usb-audio, snd-fireface, snd-hdsp, snd-echo,    │
│           snd-ice1712, snd-asihpi, FFADO, user-space, …      │
├─────────────────────────────────────────────────────────────┤
│ Transports: USB, Thunderbolt/PCIe, FireWire, PCI/PCIe,       │
│              Ethernet (Dante/AES67/AVB), ADAT, MADI, AES3    │
├─────────────────────────────────────────────────────────────┤
│ Control plane: ALSA ctl, USB HID/bulk vendor, MIDI SysEx,    │
│                HTTP/WebSocket, TCP, OSC, mDNS                │
└─────────────────────────────────────────────────────────────┘
```

**Golden rule:** the audio stream must never depend on the control plane. A
card whose mixer is not decoded must keep doing audio (ALSA level 1) and the
UI must say so honestly. That is already Mixbay's `beta` policy.

---

## 3. Protocols and transports

### 3.1 USB Audio Class 1 / 2 (UAC1, UAC2)

- **What it is:** the standard USB class for audio. UAC1 is limited (often
  16-bit / 48 kHz, 2 channels); UAC2 handles multichannel, high sample rates,
  explicit or implicit feedback, and multiple clocks.
- **What Linux does:** `snd-usb-audio` exposes the PCMs and the standard
  controls. Class-compliant cards work without a vendor driver.
- **What is missing:** everything the vendor puts behind a vendor-specific
  interface (HID, bulk, MIDI SysEx). That is where gains, 48 V, the mixer, the
  loopback and the DSP live.
- **Known traps:** implicit feedback, short packets, `bInterval`, altsettings,
  cards that change USB configuration after a control (`device_setup`, Fast
  Track Pro), composite interfaces (audio + HID + MIDI), and cards that need an
  init sequence before audio comes out (Apollo USB, EVO capture).
- **Consequence for Mixbay:** an "ALSA level 1" backend is always possible;
  full support has to be earned interface by interface.

### 3.2 Thunderbolt (TB2, TB3, TB4)

- **What it is:** a PCIe tunnel. Thunderbolt audio cards are seen as PCIe
  devices, not as USB cards.
- **Linux:** TB3/TB4 works on most recent machines. TB2 is often **not
  enumerated** (no PCIe hotplug), even with a TB2→TB3 adapter: this is the
  limit observed by `open-apollo` on Apollo TB2. TB3/4 cards may need runtime
  PM / D3cold tweaks.
- **Examples:** Universal Audio Apollo x4/x8p (open-apollo), Apogee
  Symphony/Ensemble (no official Linux support), Focusrite Clarett
  Thunderbolt (no Linux support).
- **Consequence:** never promise "Thunderbolt = supported". PCIe enumeration,
  the TB bridge and runtime suspend have to be tested.

### 3.3 FireWire (IEEE 1394)

- **Two worlds:**
  1. the kernel drivers `snd-firewire` / `snd-fireface` for some RME cards;
  2. **FFADO**, the user-space stack for FireWire interfaces
     (DICE, BeBoB, MOTU, Echo AudioFire, Focusrite Saffire, M-Audio
     ProFire, PreSonus FireStudio, etc.).
- **What FFADO does:** audio streaming and, depending on the model, part of
  the mixer. Control coverage is very uneven.
- **Traps:** TI FireWire chips recommended, power, firmware, hotplug, latency,
  and the fact that FFADO is a separate audio server (to be connected to
  PipeWire/JACK).
- **Verified examples:** MOTU 828/828mkII/828mkIII, Traveler, Focusrite
  Saffire Pro 40, M-Audio ProFire 2626, PreSonus FireStudio 26×26, Echo
  AudioFire 8, Tascam FireOne, Apogee Duet (2007), Behringer FCA1616/FCA202.
- **Consequence:** FireWire is a separate world. Mixbay must detect FFADO and
  not confuse it with ALSA.

### 3.4 PCI / PCIe

- **What it is:** direct access to the card's registers. This is the best
  ground for full support: no USB firmware, no control latency, accessible DSP
  matrices.
- **Useful kernel drivers:**
  - `snd-hdsp`, `snd-hdspm`, `snd-hdspe` (RME HDSP/HDSPe);
  - `snd-ice1712`, `snd-ice1724` (M-Audio Delta, ESI, Terratec);
  - `snd-echo` (Echo Audio PCI);
  - `snd-pcxhr`, `snd-mixart` (Digigram);
  - `snd-asihpi` (AudioScience).
- **Tools:** `hdspmixer`, `envy24control`, `echomixer`, `alsamixer`,
  `hdspeconf`, `Openface Mixer` (RayDAT).
- **Consequence:** PCI/PCIe cards are the best candidates for stable "full"
  support, but they are becoming less and less common.

### 3.5 ADAT Lightpipe

- **What it is:** an optical transport (Toslink) for 8 digital channels, with
  the clock embedded in the stream. It is **not** a control protocol.
- **Capabilities:**
  - 44.1 / 48 kHz: 8 channels;
  - 88.2 / 96 kHz: 4 channels (S/MUX);
  - 176.4 / 192 kHz: 2 channels (S/MUX II).
- **Linux:** the card exposes the ADAT channels as ALSA PCM channels. The port
  name often contains `ADAT`. No generic ADAT driver exists.
- **Clock:** ADAT can be master or slave. A bad clock choice produces clicks,
  drops or a signal that locks poorly.
- **Hardware examples:** RME Digiface USB / RayDAT / Fireface, Ferrofish
  A32 / Pulse16, Behringer ADA8200, Focusrite OctoPre, Audient ASP800/880,
  MOTU 8pre, PreSonus DP88, SSL Alpha Link, various converters.
- **Consequence for Mixbay:** ADAT must be modelled as **ports/clock
  domains**, not as a card. The UI must display the actual channel count for
  the sample rate and flag a misconfigured S/MUX.

### 3.6 S/PDIF and AES3

- **S/PDIF:** 2 channels, consumer, coaxial or optical, embedded clock,
  `iec958` in ALSA.
- **AES3 / AES/EBU:** 2 channels, professional, XLR, different levels and
  channel status, often with a separate word clock.
- **Linux:** exposed as PCM channels + `IEC958` controls. No control plane.
- **Traps:** sample rate, emphasis, copy flag, 75 Ω vs 110 Ω cables,
  S/PDIF↔AES3 conversion, and the fact that one AES channel can carry two
  channels on a single XLR.

### 3.7 MADI

- **What it is:** multichannel digital transport, optical or coaxial, with
  embedded clock. Typical capacities:
  - 64 channels at 48 kHz;
  - 32 channels at 96 kHz;
  - 16 channels at 192 kHz.
- **Linux:** the card exposes the MADI channels as PCM. No generic MADI
  driver, no enumeration.
- **Examples:** RME MADIface / RayDAT / Digiface, Ferrofish A32 / A16,
  SSL Alpha Link, DirectOut, Merging, broadcast converters.
- **Consequence:** same treatment as ADAT: ports, clock, channel count.

### 3.8 Word clock

- **What it is:** a square clock signal on BNC, distributed to every card in a
  studio. This is the *clean* way to synchronise several converters without
  resampling.
- **Linux / PipeWire:** `clock.name` lets you say that two nodes share the same
  clock; in that case PipeWire does not resample between them. It is the
  software equivalent of word clock.
- **Traps:** 75 Ω termination, cable length, star distribution, a single
  master clock, and the fact that a bad word clock is often worse than no word
  clock at all.
- **Consequence:** Mixbay must distinguish "hardware-synchronised" (word
  clock / ADAT / MADI / AES3) from "resampling-synchronised". That is exactly
  the distinction Audio MIDI Setup makes with the *Drift Correction* checkbox.

### 3.9 Dante (Audinate)

- **What it is:** audio over a proprietary IP protocol, very widespread in
  live, install, broadcast and studios. Control (routing, names, latency) goes
  through Dante Controller / Dante Domain Manager; audio goes through UDP
  flows; the clock goes through PTP.
- **Control plane:** mDNS (`5353`), services `_netaudio-arc._udp`,
  `_netaudio-cmc._udp`, `_netaudio-chan._udp` depending on the generation.
  Typical UDP ports observed: `4455`, `8700`, `4400`, `8800` (plus media ports
  allocated dynamically).
- **Clock:** PTPv1 in native Dante mode; PTPv2 when AES67 mode is enabled.
  Conflicts with NTP/chrony are a known problem.
- **Latency:** configurable classes depending on the device (0.25 / 0.5 / 1 /
  2 / 5 / 10 / 20 / 40 ms; 1 ms is the usual default). Dante Virtual
  Soundcard is quoted at 4 ms.
- **Official Linux:** **there is no Dante Virtual Soundcard for Linux**, and
  Dante Via does not exist on Linux. Audinate does not provide a Linux driver.
- **Unofficial Linux:** `inferno` (Rust, user-space) provides:
  - `inferno_aoip` (library);
  - `alsa_pcm_inferno` (ALSA PCM plugin, so visible to PipeWire/JACK);
  - `inferno2pipe` (capture to pipe/file);
  - receive and transmit, multicast, PTPv1 through a Statime fork, PTPv2
    through Statime/linuxptp, adjustable latency, channel names.
- **What `inferno` does not do:** Dante Domain Manager, part of Dante
  Controller's control, native AES67 (upstream TODO), dual-NIC
  primary/secondary, and it remains "alpha" according to its author.
- **AES67:** Dante can expose AES67 on some devices, in multicast, 48 kHz,
  with PTPv2. It is not equivalent to native Dante: no DVS/Via, no Dante
  control, and some older devices do not have it.
- **Consequence for Mixbay:** Dante is not a USB card. It is a **network
  system** to be integrated into the audio foundation, with mDNS detection,
  PTP, an ALSA plugin, and a flow UI. You have to be honest about the
  unofficial status and about the licence.

### 3.10 AES67 / RAVENNA

- **AES67:** interoperability standard for audio over IP (RTP, PTPv2,
  multicast, SAP, NMOS for control). 48 kHz is the base mode.
- **RAVENNA:** AES67 implementation used by Merging, Neumann, DirectOut, etc.
  Merging provides an official Linux ALSA driver / VAD.
- **Linux:** `aes67-linux-daemon`, PipeWire AES67, `aes67-recorder`,
  `ffmpeg`/`gstreamer` for raw RTP.
- **Dante ↔ AES67:** only possible if the Dante device enables AES67, in
  multicast, 48 kHz, with PTPv2. No Dante control, no DVS.
- **Consequence:** AES67 is the "open standard" path for networking. Mixbay
  should support it before/alongside native Dante.

### 3.11 AVB / MILAN

- **AVB:** IEEE 802.1 family (802.1AS for time, SRP/MVRP for
  reservation, AAF/IEC 61883 for transport). **MILAN** is the
  pro interoperability profile.
- **Linux:** partial support through `libavtp`, `avb-utils`, `pipewire` and
  specific drivers. It is not Plug & Play.
- **Examples:** MOTU AVB (AVB models are also class-compliant USB, so USB
  audio works without AVB), PreSonus AVB, AVB converters.
- **Consequence:** to be dealt with later; class-compliant USB already covers
  many use cases.

### 3.12 Proprietary control planes (the real subject)

| Transport | Examples | What you find there |
|---|---|---|
| USB HID | Audient EVO/iD, some Focusrite | buttons, gains, mutes, 48 V |
| USB vendor bulk | SSL 12, RME UCX II, Apollo USB | mixer, routing, DSP, firmware |
| MIDI SysEx | RME Fireface in CC, MOTU, surfaces | mixer, presets, monitoring |
| HTTP / WebSocket | `douze` (SSL 12) | mixer, meters, profiles |
| TCP | `open-apollo` (4710/4720/4721) | console, mixer, meters |
| OSC | `fireface-control`, `oscmix` | mixer, monitoring |
| mDNS | Dante, AES67 | discovery, routing |
| ALSA ctl | kernel drivers | volumes, mutes, clock, matrix |

**Consequence:** Mixbay must have **one adapter per control family**, not one
monolithic driver per card. The current `drivers.Driver` is already that entry
point; network backends and "external daemon" backends have to be added to it.

### 3.13 MIDI

- **USB MIDI class**: standard, `snd-usb-audio` + `snd-usbmidi`.
- **ALSA sequencer**: Linux's MIDI routing layer.
- **MIDI 2.0 / UMP**: progressive support in ALSA/PipeWire.
- **Usefulness for Mixbay:** control surfaces, scene recall, device sync, and
  some vendor control planes (SysEx).
- **Not to be confused:** MIDI is not audio; it must not go in the audio
  graph, but in a separate MIDI graph.

### 3.14 Bluetooth, LE Audio, AirPlay

- **Bluetooth A2DP / HFP**: supported by PipeWire, but lossy codecs,
  independent latency and clock.
- **LE Audio / LC3**: supported by recent PipeWire, still young.
- **AirPlay / RAOP**: receivers and transmitters through `shairport-sync`,
  `raop`, etc.
- **Consequence:** these are **additional sources/sinks** for the aggregate,
  not pro interfaces. They must be displayed with their limitations (latency,
  codec, no word clock).

### 3.15 Aggregates and clock drift (cross-cutting)

See section 6 for the full analysis of Audio MIDI Setup and the Mixbay
recommendation.

---

## 4. Interfaces natively supported on Linux

### 4.1 Level A — full support (audio + control/DSP)

> "Full" here means that the project or the driver exposes the matrix, the
> preamps, the monitoring or the DSP, not just the system volume.

| Interface | Transport | What is controlled | Driver / tool | Status | Notes |
|---|---|---|---|---|---|
| **Focusrite Scarlett 1st Gen** 6i6, 8i6, 18i6, 18i8, 18i20 | USB | mixer, routing, gains, 48 V, mute, firmware | kernel `snd-usb-audio` (scarlett2) + `alsa-scarlett-gui` | verified / upstream | some 1st Gen models have limitations |
| **Focusrite Scarlett 2nd Gen** 6i6, 18i8, 18i20 | USB | same | same | verified / upstream | |
| **Focusrite Scarlett 3rd Gen** Solo, 2i2, 4i4, 8i6, 18i8, 18i20 | USB | mixer, routing, gains, 48 V, mute | same | verified / upstream | |
| **Focusrite Scarlett 4th Gen** Solo, 2i2, 4i4, 16i16, 18i16, 18i20 | USB | mixer, routing, DSP, monitor groups, firmware | kernel ≥ 6.8 + `alsa-scarlett-gui` | verified / upstream | the big 4th Gen models use a hybrid `linux-fcp` driver |
| **Focusrite Clarett USB** 2Pre, 4Pre, 8Pre | USB | mixer, routing, gains, 48 V | same | verified / upstream | |
| **Focusrite Clarett+** 2Pre, 4Pre, 8Pre | USB | same | same | verified / upstream | |
| **Focusrite Vocaster One / Two** | USB | mixer, DSP EQ/compressor, routing | same | verified / upstream | |
| **Audient EVO 4** | USB | volumes, gains, 48 V, mute, monitor blend, loopback | `evo_raw` kmod + Mixbay driver | **verified by Mixbay** | FU10/FU11/EU51/EU56/EU58/EU59/MU60 protocol |
| **Audient EVO 8** | USB | volumes, gains, 48 V, mutes, 10×4 matrix over 2 buses | `evo_raw` kmod + Mixbay driver | **verified by Mixbay** | output mute emulated (firmware) |
| **Audient iD** (iD4, iD14, iD22, iD24, iD44, iD14 MKII, …) | USB | gains, 48 V, mute, monitoring, part of the routing | `MixiD` (libusb/ImGui) | **partial** | read-back in progress; "all known iD units work to varying degrees" |
| **SSL 12** | USB UAC2 + vendor | matrix, monitoring, preamps, 48 V, loopback, routing | `douze` / `sslctl` | **protocol mapped** | a few clock settings not decoded; AGPL code, CC0 protocol |
| **RME HDSP / HDSPe** (9632, 9652, AIO, RayDAT, MADIface, …) | PCI/PCIe | full TotalMix (matrix, gains, monitoring) | `snd-hdsp` / `snd-hdspm` / `snd-hdspe` + `hdspmixer` | **verified / upstream** | RayDAT ≥ 2022: `snd-hdspe` DKMS |
| **RME Digiface USB** | USB | TotalMix-like mixer, ADAT/SPDIF, clock | kernel ≥ 6.12 + `Openface Mixer` | **verified (48 kHz)** | 4× ADAT/SPDIF |
| **RME Fireface 802** | FireWire / USB CC | mixer, routing, clock, gains, 48 V | `snd-fireface` + `Openface Mixer` | **community, not tested on a unit** | USB via MIDI SysEx |
| **RME Fireface 800** | FireWire | mixer, routing, clock, gains, 48 V | `snd-fireface` + `Openface Mixer` | **community, not tested on a unit** | |
| **RME Fireface 802 / UCX / UCX II / UFX / UFX II / UFX III / UFX+** | USB vendor / CC | full mixer in CC mode | `oscmix` (huddx01, GTK + Qt); `rme-ucx2-linux` for the UCX II vendor | **supported in CC mode** | oscmix integrated into Mixbay, started from the card menu |
| **RME Fireface UC / UCX / 400** | USB / FireWire | audio + part of the mixer | `snd-fireface`, `oscmix`, `fireface-control`, `Openface Mixer` | **partial** | coverage varies by model |
| **Tascam US-16x08** | USB | DSP mixer (EQ, comp), routing, gains | kernel ≥ 4.11 + `tascam-gtk` | **verified** | one of the few USB units with a controllable DSP |
| **MOTU PCI-424** (2408mk3, 24I/O, HD192) | PCIe | CueMix DSP, routing, gains | `motu-pci-424` / `motu424-ctl` | **experimental** | recent reverse engineering |
| **MOTU AVB** (828es, 1248, 16A, …) | USB CC / AVB | audio; unofficial CueMix 5 Linux build | `snd-usb-audio` + CueMix 5 Linux | **vendor-limited** | CueMix 5 Linux controls local and network devices, not officially supported |
| **MOTU FireWire** (828, 828mkII/III, Traveler, 896, …) | FireWire | audio + part of CueMix | FFADO | **partial** | matrix depends on the model |
| **Echo Audio PCI** (Darla, Gina, Layla, Mia, Mona) | PCI | matrix, monitoring, gains | `snd-echo` + `echomixer` | **verified / upstream** | legacy, excellent support |
| **Echo AudioFire** | FireWire | audio + part of the mixer | FFADO | **partial** | |
| **M-Audio Delta / ESI / Terratec** (ice1712/ice1724) | PCI | matrix, monitoring, gains | `snd-ice1712` / `snd-ice1724` + `envy24control` | **verified / upstream** | Delta 1010, 2496, etc. |
| **Digigram VX222e / PCXHR / Mixart** | PCI/PCIe | audio + mixer | `snd-pcxhr` / `snd-mixart` | **vendor / upstream** | official Digigram support |
| **AudioScience ASI5x00 / 6x00 / 8800** | PCI/PCIe | audio + mixer, broadcast controls | `snd-asihpi` + AudioScience driver | **vendor** | vendor driver, ALSA |
| **Universal Audio Apollo x4** | Thunderbolt 3/4 | audio, preamps, monitor, DSP mixer, meters | `open-apollo` (`ua_apollo` + daemon) | **experimental, x4 verified** | 22 ALSA channels; S/PDIF/ADAT not tested |
| **Universal Audio Apollo x8p** | Thunderbolt 3/4 | audio, 8 preamps, channel identity | `open-apollo` | **verified by owners** | other models to be tested |
| **Universal Audio Apollo Solo USB** | USB | audio, preamps, monitor | `open-apollo` USB stack | **verified v1.3** | USB init fragile depending on firmware |
| **Antelope Zen Go / Orion Studio Synergy Core** | USB | part of the controls | `Antelope-Ctl`, `zen-go-tui` | **early / experimental** | 2026 reverse engineering, not production |
| **Merging Hapi / Horus / Anubis** | Ethernet RAVENNA/AES67 | audio, routing, clock | official Merging ALSA driver / VAD | **vendor** | PTPv2, not Dante |

**Level A conclusion:** about twenty families, not hundreds of models. The
rest of the market is either class-compliant without a DSP, or proprietary and
not decoded.

### 4.2 Level B — audio only, class-compliant (no DSP control)

These interfaces usually work **plug and play** for the audio stream, but
their vendor mixer/preamps cannot be driven from Linux (or only through
workarounds). This is the bulk of the market.

| Family | Representative models | Notes |
|---|---|---|
| **Behringer** | UMC22, UM2, UMC202HD, UMC204HD, UMC404HD, UMC1820, UMC1204USB, XR18, X32 USB | class-compliant; no vendor DSP; the X32 has its own mixer protocol (network/MIDI), not a card DSP |
| **Steinberg** | UR12, UR22, UR22C, UR44, UR44C, UR816C | class-compliant; `dspMixFx` does not exist on Linux |
| **Yamaha** | AG03, AG06, AG06MK2, MG-XU | class-compliant; internal DSP not controllable |
| **Roland** | Rubix 22/24/44, Octa-Capture, Tri-Capture, UA-25EX | class-compliant depending on the model; some need quirks |
| **Zoom** | U-22, U-44, UAC-2, UAC-8, L-8, LiveTrak L-12 | class-compliant; no DSP control |
| **Tascam** | US-2x2, US-4x4, US-122L, US-144, US-42B, Model 12/16/24 | class-compliant; the US-16x08 is the full exception |
| **PreSonus** | AudioBox USB 96, Studio 24c, Studio 68c, Quantum ES 4, ioStation 24C | class-compliant; Universal Control is not available; the Quantum ES 4 is the Mixbay beta base |
| **MOTU** | M2, M4, M6 | class-compliant; no CueMix |
| **Native Instruments** | Komplete Audio 1/2/6 | class-compliant |
| **Arturia** | MiniFuse 1/2/4 | class-compliant; hardware loopback |
| **SSL** | SSL 2, SSL 2+ | class-compliant; no DSP matrix (the SSL 12 is the full case) |
| **Audient** | iD in class-compliant mode | audio only, without MixiD |
| **RME** | Babyface / Babyface Pro / UCX in CC mode | audio only; TotalMix not exposed |
| **Apogee** | Duet (depending on the generation), ONE (older) | variable support; often macOS-first |
| **Prism Sound** | Titan, Atlas, Lyra | class-compliant for audio; limited controls |
| **Ferrofish** | A32, Pulse16, A16 | ADAT/MADI, no DSP control from Linux |
| **Cranborne Audio** | 500R8, 500ADAT | class-compliant; hardware monitoring |
| **SPL** | Crimson, Marc One | class-compliant |
| **M-Audio** | M-Track Solo/Duo/2x2, AIR 192 | class-compliant |
| **iConnectivity** | iConnectAudio4+, PlayAUDIO | class-compliant |
| **Rode** | Rodecaster, AI-1 | class-compliant |
| **Mackie** | Onyx, ProFX | class-compliant depending on the model |
| **Alesis** | iO2, MultiMix | class-compliant |
| **Pioneer DJ / Reloop / Hercules** | DJ controllers and cards | audio often class-compliant, MIDI/HID control separate |
| **USB mics, webcams, headsets, HDMI/DisplayPort** | — | standard UAC; no DSP |

**Important:** "class-compliant" does not guarantee 100% stability. Kernel
quirks are many: implicit feedback, cards that do not wake up after suspend,
locked sample rate, incorrect channel mapping, etc.

### 4.3 Level C — partial, experimental, or dependent on a daemon

| Case | Why |
|---|---|
| **RME Fireface 802 / UCX / UCX II / UFX / UFX II / UFX III / UFX+** | oscmix (huddx01) in Class Compliant mode; GTK or Qt GUI started from the card menu |
| **RME Fireface 802/800 via Openface** | documented protocol, not yet validated on every unit |
| **MOTU PCI-424** | recent reverse engineering, `motu424-ctl` |
| **UA Apollo (models other than x4/x8p/Solo)** | same advertised register map, but untested; TB2 not supported |
| **Antelope** | partial control, no full DSP |
| **SSL 12** | a few clock/settings controls not decoded |
| **Audient iD** | read-back and some switches/meters in progress |
| **Focusrite Clarett Thunderbolt** | no Linux support (TB) |
| **Lynx AES16/AES16e** | no ALSA; historical OSS4 for some |
| **Metric Halo 3d** | announced/limited Linux support, to be verified |
| **Avid / Digidesign** | Mbox 2 / Digi 003 through FFADO/quirks, obsolete support |
| **Pro Tools HD / HDX** | no native Linux support |
| **UAD-2 DSP cards** | these are not audio interfaces; no Linux driver |

### 4.4 Level D — not supported (to be documented as such)

- Apollo Thunderbolt 2 (Apollo Twin/8/16/Quad/Duo): Linux does not enumerate
  TB2 PCIe in most configurations.
- Apogee Symphony / Ensemble Thunderbolt: no Linux driver.
- Focusrite Clarett Thunderbolt: no Linux driver.
- Lynx Aurora(n) / Hilo: no ALSA driver (except class-compliant, to be
  verified).
- Most vendor DSPs that are "cloud" or "FPGA" based with no public protocol.
- Cards whose firmware requires online activation or a vendor account.

---

## 5. Catalogue of reverse engineering / support projects

### 5.1 Universal Audio Apollo — `open-apollo`

- **Source:** <https://github.com/rolotrealanis98/open-apollo> (GPL-2.0)
- **What it is:** Linux kernel driver `ua_apollo` for Apollo Thunderbolt, plus
  a user-space stack for Apollo USB, a mixer daemon, and a native console
  `uaconsole`.
- **Architecture:**
  - `driver/`: PCIe module, DMA, ALSA, DSP ring buffer, preamps;
  - `mixer-engine/`: Python daemon, TCP 4710 (console), 4720 (mixer),
    4721 (optional WebSocket);
  - `console-rs/`: `uaconsole`, a reconstruction of UAD Console;
  - `oa-assets`: extracts firmware/DSP/art from **your** UAD installation;
  - `tools/uausb/`: USB init for Apollo Solo.
- **Verified models:** Apollo x4 (TB3), Apollo x8p (by owners), Apollo Solo
  USB (v1.3). The other x6/x8/x16/Twin/Solo TB/Arrow are "needs testing".
- **What works:** duplex audio, all sample rates, preamps (gain, 48 V, PAD,
  low cut, phase, mic/line), monitor (volume, mute, dim, mono, headphones,
  talkback), meters, DSP mixer (faders, pan, sends, solo, mute), virtual
  PipeWire I/O.
- **What is missing:** talkback routing, virtual/monitor loopback, parts of
  the console, multi-device, digital I/O (S/PDIF/ADAT) and external clock
  untested, suspend/resume untested, experimental plugin hosting.
- **Constraints:** Secure Boot (DKMS signing), firmware extracted from a UAD
  installation, hot-unplug, TB2 card not supported, the Firefox Snap can crash
  with WebRTC.
- **For Mixbay:** do not reimplement the driver. Integrate `open-apollo` as an
  external backend (TCP daemon) + installation onboarding. See TODO.

### 5.2 Dante — `inferno`

- **Source:** <https://github.com/teodly/inferno> (mirror of
  <https://gitlab.com/lumifaza/inferno>), GPL-3.0-or-later or AGPL-3.0.
- **What it is:** unofficial implementation of Dante in Rust, entirely
  user-space.
- **Components:**
  - `inferno_aoip`: library;
  - `alsa_pcm_inferno`: ALSA PCM plugin (the Linux "Dante Virtual
    Soundcard");
  - `inferno2pipe`: capture to pipe/file;
  - `searchfire`: Dante-compatible mDNS;
  - `usrvclock`: clock reception.
- **Clock:** PTPv1 through a Statime fork (required for native Dante), PTPv2
  through Statime/linuxptp. Known NTP conflicts; `CLOCK_PATH` can point to
  `/dev/ptp0` for hardware timestamping.
- **Tested with:** Audinate AVIO (AES3, DAI2, DIOUSBC), Klark Teknik DN32-DANTE
  (X32), Behringer Aoip-Dante (Wing Rack), Soundcraft Vi2000/Vi3000, Allen &
  Heath SQ-5/SQ-6/Qu-5D, Yamaha Dante-MY16-AUD, RIVAGE PM3, DSP-RX, ESI
  planet 22c, Dante Via (macOS/Windows), DVS (Windows).
- **What is missing:** DDM, full Dante Controller-style control, AES67,
  dual-NIC primary/secondary, an API for hot channel changes.
- **Latency:** adjustable through `RX_LATENCY_NS` / `TX_LATENCY_NS`, depends
  on the kernel and the NIC; hardware timestamping recommended.
- **Ports:** 4455, 8700, 4400, 8800, 5353 (plus dynamic media ports).
- **For Mixbay:** this is the Dante building block of the audio foundation. See
  TODO.

### 5.3 SSL 12 — `douze`

- **Source:** <https://github.com/xenicle/douze> (AGPL-3.0 code, CC0-1.0
  protocol).
- **What it is:** complete reverse engineering of the SSL 12 protocol,
  `sslctl` CLI, web GUI `http://localhost:1212`, `Douze FX` VST3 host.
- **Controlled:** gain matrix, monitoring (dim/cut/mono/alt/talk), preamps
  (48 V, HPF, inst, polarity), loopback, clock readback, assignable front
  buttons, faders/pans/mutes/solos/profiles (emulated on the software side).
- **Not decoded:** a few SETTINGS/clock controls.
- **PipeWire integration:** the 8-channel sink is split into 4 stereo pairs
  (`ssl12.pb12`…), WirePlumber anti-suspend, node names based on the serial
  number.
- **For Mixbay:** already integrated through the douze backend; the report
  suggests aligning the capabilities model with the full protocol (preamps,
  48 V, monitoring) rather than keeping those controls in Omarchy360.

### 5.4 Audient iD — `MixiD`

- **Source:** <https://github.com/TheOnlyJoey/MixiD> (MIT)
- **What it is:** Linux control panel for the iD units, libusb + GLFW +
  ImGui.
- **Status:** all known USB iD units are recognised; the protocol is "mostly
  understood"; read-back, VU meters and some switches/modes are still in
  progress.
- **Constraint:** udev rule on vendor `2708` (group `audio`/`plugdev`), the app
  must take the device exclusively.
- **For Mixbay:** an "Audient iD" backend distinct from the EVO; do not mix the
  protocols. MixiD is a good mapping reference.

### 5.5 Focusrite — `alsa-scarlett-gui`

- **Source:** <https://github.com/geoffreybennett/alsa-scarlett-gui>
  (GPL-3.0)
- **What it is:** GTK4 GUI for the ALSA controls exposed by the Focusrite
  kernel driver. It is the equivalent of Focusrite Control / Scarlett
  MixControl / Vocaster Hub.
- **Coverage:** Scarlett 1st/2nd/3rd/4th Gen, Clarett USB/Clarett+,
  Vocaster One/Two; drag & drop routing, matrix mixer, EQ/compressor
  (Vocaster), monitor groups, presets, meters, firmware.
- **Kernel:** `sound/usb/mixer_scarlett2.c` (and `linux-fcp` for the big
  4th Gen units).
- **For Mixbay:** this is the "kernel driver + GUI" model to imitate. Mixbay
  can drive the ALSA controls directly (no need to reimplement the driver) and
  offer a unified view.

### 5.6 RME — `Openface Mixer`, `oscmix` (huddx01), `rme-ucx2-linux`

- **Openface Mixer:** <https://github.com/thomas-nelson23/Openface-Mixer>
  (MIT). TotalMix-like for Digiface USB, Fireface 802 (FireWire/USB CC),
  Fireface 800 (FireWire), HDSPe RayDAT. Engine that restores the mix at
  login. Some models are not yet validated on a unit.
- **oscmix (huddx01):** <https://github.com/huddx01/oscmix> (MIT).
  Fork of `michaelforney/oscmix` (ISC, register map + SysEx, protocol
  reference) which covers 802, UCX, UCX II, UFX, UFX II, UFX III and UFX+ in CC
  mode, with a GTK mixer and a Qt UI. This is the backend chosen for Mixbay,
  pinned to the `dev` commit `4ef2783`. No service: the interface is started on
  demand.
- **rme-ucx2-linux:** <https://github.com/yonie/rme-ucx2-linux> (MIT).
  User-space driver for the UCX II in vendor-specific mode: 20 in / 24 out,
  float32, 44.1–192 kHz, stereo PipeWire bridge, registers and meters.
  PoC, not production.
- **fireface-control / linux-fireface-mixer:** OSC/GUI alternatives for the
  Fireface.
- **For Mixbay:** the RME backend is `oscmix` (huddx01) in Class
  Compliant mode, installed and started from the card menu; the report
  recommends talking to existing daemons/protocols rather than duplicating
  TotalMix. `rme-ucx2-linux` remains a vendor-specific PoC.

### 5.7 MOTU — `motu-pci-424`, CueMix 5 Linux, FFADO

- **motu-pci-424:** <https://github.com/devfrp/Linux-motu-pci-424>.
  `motu424-ctl`, the CueMix FX equivalent for PCI-424 cards.
- **CueMix 5 Linux:** unofficial build provided by MOTU, controls local and
  network devices; not officially supported.
- **FFADO:** <https://ffado.org/> for MOTU FireWire.
- **For Mixbay:** detect the transport (PCI vs FireWire vs USB) and pick the
  backend; do not assume that "MOTU" implies a single protocol.

### 5.8 Tascam — `tascam-gtk`

- **Source:** <https://github.com/onkelDead/tascam-gtk> (GPL).
- **What it is:** control of the US-16x08's DSP mixer through the kernel's
  ALSA controls (supported since Linux 4.11).
- **For Mixbay:** excellent candidate for a "Tascam DSP" backend; the
  US-16x08 is one of the few USB units with a fully controllable DSP.

### 5.9 Other useful building blocks

| Project | Role | Link |
|---|---|---|
| `snd-firewire-ctl-services` | FireWire control (Fireface 802/800) | <https://github.com/alsa-project/snd-firewire-ctl-services> |
| FFADO | FireWire stack | <https://ffado.org/> |
| `network-audio-controller` | Dante control from the CLI | <https://github.com/chris-ritsen/network-audio-controller> |
| `aes67-linux-daemon` | AES67 | <https://github.com/bondagit/aes67-linux-daemon> |
| PipeWire AES67 | native PipeWire AES67 | <https://gitlab.freedesktop.org/pipewire/pipewire/-/wikis/AES67> |
| Statime | PTPv1/v2 | <https://github.com/pendulum-project/statime> |
| `searchlight` / `searchfire` | mDNS | <https://github.com/WilliamVenner/searchlight> |
| `wycliffe` | first documented Dante reception | <https://github.com/jsharkey/wycliffe> |
| `audient-evo-py` | reference EVO protocol | <https://github.com/vanzaho/audient-evo-py> |
| `evoctl` | EVO 8 matrix | <https://github.com/soerenbnoergaard/evoctl> |
| `audient-evo-linux-tools` | EVO tools | <https://github.com/vijay-prema/audient-evo-linux-tools> |
| `evo8-rp2350-arduino` | EVO 8 encoding table | <https://github.com/hoskere/audient-evo8-rp2350-arduino> |
| `TuxMix` / `oscmix` | daemon/client separation, scenes | <https://github.com/ismail-bahloul/TuxMix> |
| `Antelope-Ctl` | Antelope control | <https://github.com/diafebus/Antelope-Ctl> |
| `zen-go-tui` | Zen Go control | <https://github.com/ryodeushii/zen-go-tui> |
| `linux-fcp` | Focusrite 4th Gen big driver | <https://github.com/geoffreybennett/linux-fcp> |

---

## 6. Audio MIDI Setup (macOS): aggregates and drift correction

### 6.1 What Audio MIDI Setup does

- Lists audio and MIDI devices.
- Lets you create an **Aggregate Device**: several interfaces seen as a single
  multichannel card.
- Picks a **Sync Source** (the aggregate's master clock).
- Shows a common sample rate and a **Drift Correction** checkbox per member.
- Lets you play to several outputs at once (Multi-Output).

### 6.2 What drift correction really is

Each interface has its own crystal. Even at a nominal 48 000 Hz, two cards run
at slightly different speeds (a few ppm to a few tens of ppm). Without
synchronisation:

- one card produces more samples than the other;
- buffers drain or overflow;
- you hear clicks, jumps, phase drift;
- over a long session, time alignment is lost.

**Drift correction** (or *resampling*) inserts an adaptive sample rate
converter on each unsynchronised member, so that its stream matches the master
clock. macOS does this automatically, with a quality and a latency chosen by
the system.

### 6.3 Advantages

- **Using heterogeneous interfaces** without word clock.
- **Adding I/O progressively** (a 2-channel card + an 8-channel card = 10).
- **Reusing existing hardware**, including cards with no clock input.
- **Simple mental model**: one sync source, a few checkboxes.
- **No word clock cabling**, so fewer termination problems.

### 6.4 Limits and costs

- **It is not bit-perfect**: resampling = digital processing.
- **Extra latency and CPU**, especially at high quality.
- **Quality depends on the resampler** (PipeWire: adaptive sinc, quality 0–14,
  default 4).
- **A badly configured aggregate is unstable**: wrong master, different sample
  rates, devices that sleep, hotplug.
- **Does not replace word clock** when precision and phase matter (critical
  multitrack, broadcast, measurements).
- **Adds debugging complexity**: you have to see ppm, xruns, actual rates.

### 6.5 Linux equivalents

| macOS concept | Linux equivalent |
|---|---|
| Aggregate Device | `libpipewire-module-combine-stream` (virtual sink/source) + loopbacks, or a JACK profile with `alsa_in`/`alsa_out` |
| Sync Source | PipeWire "driver" node (`priority.driver`) / `clock.name` |
| Drift Correction | PipeWire adaptive resampler (enabled by default when the clocks differ); `resample.disable` to forbid it; `clock.name` to say "same clock, no resampling" |
| Sample Rate | `default.clock.rate`, `node.force-rate`, `audio.allowed-rates` |
| Multi-Output | `combine-stream` in sink mode, or several loopbacks |
| Channel map | `audio.position`, `combine.audio.position`, `stream.dont-remix` |
| Latency | `node.latency`, `combine.latency-compensate`, `target.delay.sec` |

**Important PipeWire detail:** `priority.driver` picks the node that drives the
graph. The adaptive resampler is applied to the other nodes. `clock.name` lets
you declare that two nodes share the same clock (word clock) and that they must
**not** be resampled against each other. That is exactly macOS's "hardware
sync" vs "drift correction" distinction.

### 6.6 Should it be integrated into Mixbay?

**Yes, but not as a copy of the macOS UI.** Recommendation:

1. **Create a "Clock domain" concept** in Mixbay: each card has a clock, an
   actual rate, a source (internal, word clock, ADAT, MADI, AES3, Dante PTP,
   USB feedback). The UI shows who is master and who is resampled.
2. **"Aggregate" screen**: card selection, sync source, sample rate, drift
   correction per member (on/off), target latency, channel mapping, virtual
   device name, saveable profile.
3. **By default, correction enabled** for members not hardware-synchronised;
   disabled when `clock.name` is identical or word clock is detected.
4. **Show health**: estimated ppm, xruns, actual rate, added latency,
   resampler quality. Do not hide resampling.
5. **Leave the advanced graph to qpwgraph**: Mixbay offers the "simple"
   aggregate; qpwgraph remains the fine routing editor.
6. **Do not write an audio server**: use PipeWire
   (`combine-stream`, `loopback`, `clock.name`, `priority.driver`). It is the
   only way to stay maintainable and benefit from the fixes.
7. **Test with two USB cards with different clocks**, then with two
   word-clocked cards: the behaviour must be different and visible.

**Advantages for Mixbay:** this is the feature that turns "a card controller"
into an "all-in-one audio bay". **Risk:** promising bit-perfect while
resampling; you have to be explicit.

**Verdict:** integrate it, as a priority after the foundation and before
Dante/Apollo, because it is cross-cutting and useful to every user.

---

## 7. Current state of Mixbay (verified in the repo)

### 7.0 Tracked hardware identifiers

| Card | USB VID:PID | Backend |
|---|---|---|
| Audient EVO 8 | `2708:0007` | `evo_raw` kmod (`/dev/evo8`, ioctl) |
| Audient EVO 4 | `2708:0006` | `evo_raw` kmod (`/dev/evo4`, ioctl) |
| Solid State Logic SSL 12 | `31e9:0005` (audio) / `31e9:0024` (control) | `douze` HTTP 1212 |
| RME Fireface (802, UCX, UCX II, UFX, UFX II, UFX III, UFX+) | `2a39:3fd9` (CC) / `2a39:3f82` (Windows) | oscmix (huddx01, USB MIDI SysEx through the ALSA sequencer) |
| ESI UGM192 | `0a51:0019` | ALSA level 1 |
| PreSonus Quantum ES 4 | `194f:010d` | ALSA level 1 (beta) |

### 7.1 EVO 4 / EVO 8

- **Protocol:** port of `vanzaho/audient-evo-py` (public domain).
- **Targets:** FU10 volume, FU11 gains, EU56 monitor (EVO 4), EU58 mutes/48 V,
  EU59 mute (EVO 4), MU60 write-only loopback.
- **Quirks honoured:** 4 full bytes on EU58/59, never a GET on MU60, EU56 only
  with CS=0 CN=0, output pairs grouped on odd CNs, gains in 1-based CNs.
- **EVO 8 6-channel capture:** native; no vendor init was what silenced 3+4 and
  the loopback. The `pro-audio` profile names its ports `AUX0..AUX5`; a split
  that asks for FL/FR/FC/LFE/RL/RR silently lands every pair on AUX0/1, so
  inputs 3+4 and the loopback read and write the first pair only. The split
  therefore names `AUX0..5` explicitly. Verified: a tone on the loopback pair
  reaches `evo8_loopback_capture` at full level, and a condenser mic on input 3
  or 4 records on the matching `evo8_mic_3_4` channel. The EU51 `selector 0 = 1`
  write stays best-effort (udev helper + driver once per process); its exact
  effect is unconfirmed.
- **EVO 8 output mute emulated:** the firmware rejects the EU58 CS=2 selector;
  Mixbay lowers the output to `VolMin` through FU10 and remembers the previous
  level.
- **Persistent DEMO:** without hardware, the state is simulated and persistent;
  strict writes fail instead of writing the shadow.
- **PipeWire split:** 6 USB channels → 3 stereo sinks + 3 stereo sources.
- **Meters:** USB capture, not the analogue output level.
- **Status:** full EVO 4/8 support, validated on EVO 8 (and EVO 4 depending on
  the tests available).

### 7.2 SSL 12

- **Backend:** `douze` (local HTTP 1212).
- **Controlled:** master volumes, mutes, mixer/sends, full setup from Mixbay.
- **Remains in Omarchy360:** preamps, 48 V, full monitoring, USER buttons.
- **Status:** partial native (v0.1.0), the full protocol is documented by
  `douze`.

### 7.3 RME Fireface / ESI UGM192

- **RME:** `oscmix` (huddx01, GTK + Qt) in Class Compliant mode; installed from
  the card menu and started on demand. The audio foundation does not modify the
  card (udev/WirePlumber/PipeWire base only).
- **ESI UGM192:** ALSA level 1 (volumes/mutes), no DSP.
- **Status:** RME cards v1.0.0 through oscmix; UGM192 v1.0.0. The TotalMix
  matrix is carried by oscmix, not by Mixbay's ALSA driver.

### 7.4 PreSonus Quantum ES 4

- **Status:** beta, reverse engineering test base; ALSA level 1
  (volume/mute), no gain/48 V/mixer.
- **Goal:** promote it to native after capture and validation.

### 7.5 Audio foundation

- **udev**: `TAG+="uaccess"` for the EVO, EU51 capture rule.
- **WirePlumber**: anti-suspend, `node.pause-on-idle=false`,
  `channelmix.upmix=false` for Audient/RME/ESI/PreSonus/SSL.
- **EVO 8 split**: stereo nodes generated from the actual graph, no hard-coded
  name.
- **Defaults**: sink/source at login.
- **Clock**: 48 kHz by default, 44.1–192 allowed, quantum 1024, unless
  `pipewire-settings` already manages the clock. Mismatch is reported, never
  forced.

### 7.6 Patchbay and aggregates

- **Explicit patchbay**: nothing is applied automatically on plug-in.
- **Presets**: hardware links + interface fingerprint; apply refuses if the
  fingerprint has changed, and ignores the `agg_*` links of an active
  aggregate.
- **UI**: Devices → **Aggregate devices**, with the raw links at the bottom of
  the screen.
- **Aggregates**: `combine-stream` loads a virtual sink `agg_<slug>` (and
  optionally a source), one stream per card, drift correction per member.
  Activation through `pw-cli` without restarting the graph; persistence through
  a user service; `pw-mon` guard to replay links deleted by qpwgraph.
- **Selection**: `device.name` + `api.alsa.card` + `device.profile.name` +
  `node.name`, with a post-load graph verification.

### 7.7 Reverse engineering harness (implemented)

`harness/mixbay-reverse.py`, deployed as `~/.local/bin/mixbay-reverse`:

- captures the usbmon text API (`/sys/kernel/debug/usb/usbmon/<bus>u`);
- discovers the card's channels (PipeWire/pactl) then advances control by
  control in `--guided` mode;
- merges submission/callback by URB ID;
- captures a silent baseline then an action;
- diff: new transfer, or same request with a different payload; identical
  polling is ignored;
- stores `meta.json`, `baseline.jsonl`, `action.jsonl`, `candidates.jsonl`,
  `capture.txt`, `map.json` under `~/.config/mosquitomixbay/reverse/`;
- replays control/bulk/interrupt, only the captured bytes, in order, with
  GET/acks, `--dry-run`, `REPLAY` confirmation, `--verify`;
- integrated into the TUI: Add an audio interface (guided capture right after
  adding), and beta card → Restart reverse engineering.

Current limits: no multi-byte HID reconstruction, no sub-millisecond timing, no
automatic beta → native promotion, no PCIe Thunderbolt (usbmon does not see
it). See `harness/README.md`.

### 7.8 What is not done yet

- EVO 8/EVO 4 validation on all UCM/kernel combinations.
- Extending splits/profiles to RME, ESI, SSL 12, beta cards.
- Automatic mapping of captured controls to the EVO 8 model, and
  beta → native promotion after validation.
- Full Apollo, Dante, aggregate/drift support.
- Non-regression tests on real hardware.

---

## 8. Dante integration in Mixbay — design (no implementation)

### 8.1 Why in the audio foundation, not in the driver registry

Dante is not a USB card: it is a network system. It has to live in
`foundation/` (or a sibling `dante/` module) because it touches:

- the network interface and PTP;
- UDP ports / the firewall;
- a user-space daemon and an ALSA plugin;
- the PipeWire split and profiles;
- the "first connection" onboarding.

`drivers.Driver` can expose a `dante` backend for the UI, but installation and
clocking belong to the foundation.

### 8.2 Detection

- mDNS: `avahi-browse -rt _netaudio-arc._udp`,
  `_netaudio-cmc._udp`, `_netaudio-chan._udp`.
- Network cards: `ethtool -T <iface>` for hardware timestamping;
  check that `/dev/ptp*` exists.
- Ports: 4455, 8700, 4400, 8800, 5353.
- Do not confuse this with a Dante USB device (some cards also expose audio
  over class-compliant USB).

### 8.3 First-connection flow (proposed)

1. Detect a Dante device and show an explicit screen:
   "Dante is a proprietary protocol; Linux has no official driver.
   Mixbay uses `inferno`, an unofficial implementation."
2. Offer **Install** / **Later** (like the EVO onboarding).
3. If Install:
   - check Rust/Cargo or use a packaged binary;
   - build `inferno` (or install the package);
   - install the Statime fork for PTPv1;
   - write the network config (interface, `DEVICE_ID`, `NAME`, channels,
     latency);
   - open the UDP ports;
   - create the `inferno` ALSA PCM;
   - create the PipeWire/split nodes;
   - offer a patchbay preset.
4. Persist the profile per device (name, IP, channels, latency, interface).
5. Never restart automatically during a live show without confirmation.

### 8.4 Limits to show in the UI

- Unofficial / not supported by Audinate.
- No DDM.
- No native AES67 (except through the device's AES67 mode + PTPv2).
- PTPv1 required for native Dante; possible NTP conflicts.
- Latency dependant on the kernel/NIC.
- Some older devices or DVS/Dante Via may not be compatible.

---

## 9. Apollo integration in Mixbay — design (no implementation)

### 9.1 Principle

Do not rewrite `open-apollo` in Go. Integrate it as an **optional external
stack**:

- `open-apollo` provides the `ua_apollo` module, the mixer daemon (TCP
  4710/4720) and `uaconsole`.
- Mixbay provides: detection, onboarding, guided installation, a `Driver`
  backend that talks to the daemon, strip/control mapping, and an ALSA
  fallback if the daemon is not there.
- The Mixbay UI must not duplicate the full console: it exposes the useful
  controls (preamps, monitor, mixer, meters) and an "Open uaconsole" button for
  the advanced features.

### 9.2 What has to be carried over / wired in

- Apollo model table (USB/PCI ID, channels, preamps, particularities).
- Transport detection (TB3/4 vs USB) and explicit refusal of TB2.
- DKMS installation + Secure Boot (MOK) + firmware extracted from the user's
  UAD installation.
- udev / permissions.
- Daemon client (state, writes, meters).
- Mapping to Mixbay's `Spec`/`Caps`.
- Hot-unplug and power cycle handling.
- Per-model tests, using `open-apollo`'s status matrix.

### 9.3 Risks

- Experimental project, only one really verified card (x4) + x8p/Solo USB.
- Firmware and art extracted from a UAD installation: dependency on a
  Windows/VM installation.
- Secure Boot, kernel updates, possible crash.
- Do not promise "Apollo supported" without a model and a firmware version.

---

## 10. Recommended roadmap

| Priority | Workstream | Why |
|---|---|---|
| P0 | UI finishing touches (done): no DEMO note on the home screen, "No interfaces connected" line, version glued to the name in Audio foundation | immediate comfort |
| P1 | This report + sourced TODOs (`open-apollo`, `inferno`) | decision base |
| P2 | Aggregate devices + drift correction (design validated here, implementation to be done) | cross-cutting feature, inspired by Audio MIDI Setup |
| P3 | Dante through `inferno` in the audio foundation | covers live/install |
| P4 | Apollo through `open-apollo` (daemon backend) | covers the UA studio |
| P5 | Reverse engineering harness (done: `mixbay-reverse` usbmon), automatic beta → native mapping still to do | makes it possible to extend support |
| P6 | Full RME (oscmix/Openface), MOTU, Tascam, Antelope support | broadens the catalogue |

**Definition of done for "full support":**

- stable audio at every supported sample rate;
- all the useful hardware controls exposed and tested;
- meters and clock readback;
- hotplug and suspend/resume;
- persistent state and restoration;
- automated tests + validation on real hardware;
- documentation of the protocol and the licence;
- clean ALSA fallback if control fails.

---

## 11. Main sources

- ALSA SoundCard Matrix: <https://www.alsa-project.org/main/index.php/Matrix:Main>
- Arch Wiki Professional audio/Hardware:
  <https://wiki.archlinux.org/title/Professional_audio/Hardware>
- PipeWire properties (resampler, clock.name, priority.driver):
  <https://docs.pipewire.org/page_man_pipewire-props_7.html>
- PipeWire combine-stream:
  <https://docs.pipewire.org/page_module_combine_stream.html>
- PipeWire loopback:
  <https://docs.pipewire.org/page_module_loopback.html>
- Apple Audio MIDI Setup — aggregate device:
  <https://support.apple.com/guide/audio-midi-setup/combine-audio-devices-into-a-single-aggregate-device-ams6e21c3f61/mac>
- Apple Audio MIDI Setup — aggregate settings / drift correction:
  <https://support.apple.com/guide/audio-midi-setup/set-aggregate-device-settings-ams094c7edb4/mac>
- `open-apollo`: <https://github.com/rolotrealanis98/open-apollo>
- `inferno`: <https://github.com/teodly/inferno>
- `douze`: <https://github.com/xenicle/douze>
- `MixiD`: <https://github.com/TheOnlyJoey/MixiD>
- `alsa-scarlett-gui`: <https://github.com/geoffreybennett/alsa-scarlett-gui>
- `Openface Mixer`: <https://github.com/thomas-nelson23/Openface-Mixer>
- `rme-ucx2-linux`: <https://github.com/yonie/rme-ucx2-linux>
- `oscmix` (huddx01): <https://github.com/huddx01/oscmix>
- `oscmix` (upstream): <https://github.com/michaelforney/oscmix>
- `motu-pci-424`: <https://github.com/devfrp/Linux-motu-pci-424>
- `tascam-gtk`: <https://github.com/onkelDead/tascam-gtk>
- FFADO: <https://ffado.org/>
- `snd-firewire-ctl-services`:
  <https://github.com/alsa-project/snd-firewire-ctl-services>
- `network-audio-controller`:
  <https://github.com/chris-ritsen/network-audio-controller>
- `aes67-linux-daemon`: <https://github.com/bondagit/aes67-linux-daemon>
- Merging RAVENNA / VAD: <https://www.merging.com/support/downloads>
- AudioScience Linux drivers:
  <https://www.audioscience.com/internet/download/linux_drivers.htm>
- Digigram VX222e support: <https://www.digigram.com/support/discontinued-products/discontinued-sound-cards/vx222e-support/>
- Focusrite Linux compatibility (official, limited):
  <https://support.focusrite.com/hc/en-gb/articles/208530735-Is-my-Focusrite-Product-compatible-with-Linux>
- MOTU other platforms / CueMix 5 Linux:
  <https://motu.com/en-us/other-platforms/>

---

## 12. Licence and caution notes

- `open-apollo`: GPL-2.0; does not redistribute Universal Audio files; reads
  the user's UAD installation.
- `inferno`: GPL-3.0-or-later or AGPL-3.0; Dante uses technologies patented by
  Audinate; the author recommends consulting a lawyer for commercial use or
  binary distribution.
- `douze`: AGPL-3.0 code, CC0 protocol; the protocol was deliberately released
  so that it can end up in a kernel driver or another tool.
- `MixiD`: MIT.
- `alsa-scarlett-gui`: GPL-3.0.
- `Openface Mixer`: MIT.
- USB captures and protocols must be treated as interoperability facts; never
  send invented frames to a firmware.
