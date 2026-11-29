# Ableton Live — three independent installs

This module folder holds **three separate ways to run Ableton Live**. They can
be installed side by side; Setup groups them under `Apps → Ableton`.

| Setup row | What it installs | Work / install folder | Menu entry |
|---|---|---|---|
| `ableton-native` | **Ableton Live Suite 12.4.7 only**, from the [velkajelka/linux-native-ableton](https://github.com/velkajelka/linux-native-ableton) project (Push 3 recovery image's native Linux build + Windows Suite content) | `~/.local/share/ableton-live-12` | `Ableton Live 12 (Native)` |
| `ableton-wires-wl` (v1.0.0) | Any Live edition through the Wires **Wayland (WL)** runtime, with shared VST links and the optional Move patch | `Works/Ableton-WL` | `Ableton Live 12 (WL)` |
| `ableton-wires-x11` (v1.6.0) | Same, through the Wires **X11/XWayland** runtime | `Works/Ableton-X11` | `Ableton Live 12 (X11)` |

Both Wires variants live in `wires/`, share the downloaded Ableton zip and the
R2R patch, but keep their own runtime archive, prefix and desktop files. The
patch always runs under X11/XWayland, never WL. Install prompts are skipped;
the Work name is fixed per variant and the icon shows the Live edition.

- [Native setup + the two 12.4.7 archives](native/README.md)
- [Wires setup, patches and downloads](wires/README.md)

Large installers are never in git. `./bootstrap.sh` files them out of
`~/Downloads`; the native module also downloads its own two archives if they
are missing.
