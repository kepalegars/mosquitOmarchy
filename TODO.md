# mosquitOmarchy — TODO

Single source of truth for open work. Historical detail stays in `JOURNAL.md`
and module docs; tests still owed are in `TESTING.md`.

Last reviewed: 2026-11-03.

## Now

- [x] WhatsApp opening inside a special workspace (verified 2026-12-12): the
      tray `show` moves the window off `special:whatsapp` to the monitor's
      normal `activeWorkspace`, including while the scratchpad is displayed;
      confirmed live. `special:whatsapp` is only the deliberate start-hidden
      slot (tray start / close-to-tray), never `special:scratchpad`, and it is
      left as soon as the window is shown.

## Backup / restore

- [ ] **Review VST backup/restore so it covers all plugin-adjacent data**, not
      only the plugin binaries. Today `backup_plugins_archive()` in
      `mosquitomarchy-setup.sh` archives only `VST_DIRS` under the APM plugin
      root (`vst`, `vst3`, `clap`, `lv2`).
      It misses:
      - user presets and plugin settings outside the plugin folder (native
        Linux `~/.config/<vendor>`, `~/.local/share/<vendor>`; Wine prefixes
        `drive_c/users/*/AppData/Roaming`, `Documents`, `ProgramData`,
        `Common Files`);
      - license and activation files (`.lic`, `.dat`, iLok/plugin-manager data);
      - sample libraries and content packs (Kontakt, Serum, etc.), often in
        `~/Music`, `~/Documents`, or external drives;
      - per-DAW preset/cache folders not already in `config-backup.tar.gz`
        (REAPER, Bitwig, Ableton, etc.);
      - plugins installed outside the APM root (`~/.vst`, `~/.vst3`, `~/.clap`,
        `~/.lv2`, yabridge prefixes).
      Deliverable: discover known data roots (ask the APM, then scan),
      inventory them with sizes, archive small config/preset/license data by
      default, offer large sample libraries separately (opt-in), restore to the
      original paths, warn on missing drives/conflicts, and keep secrets out of
      the repo. Update `RESTORE.md` and `TESTING.md`.
- [ ] Test the new backup/restore in a temp HOME: plugin binaries + presets +
      settings + licenses, changed plugin root, `yabridgectl sync`, large-library
      opt-in, encrypted archive.
- [x] **APM — snapshot/restore the wine prefix** (design: `apm/PREFIX-SNAPSHOTS.md`).
      The only other undo is the plugin quarantine (`~/.cache/vst-quarantine/`),
      which does not cover what a Windows installer or uninstaller changes
      *inside* the prefix: registry, `ProgramData`, `Common Files`, vendor DLLs,
      presets. Scope is filtered (`plugins`, the default) with `full` as the
      escape hatch; each archive embeds a manifest and `snapshot.log`. Landed:
      manifest-driven archive (`zstd --long=27`, fastest/smallest), size
      warning, keep-N (default 3) + 20 GB cap, manifest-aware restore with
      `.before-restore-<time>`, `prefix-backup-log` / `-estimate`, and the TUI
      (two rows under `Windows VST Plugins (Wine)`, picker, label prompt,
      estimate confirmation, list with `enter` log / `r` restore / `d` delete).
      Preferences (keep N, compression, scope) live in the Settings section
      **Prefix snapshots**. The Wine menu only offers prefixes named in the state
      log (backup picker, drive-letter cleanup, temp cleanup, move targets), so
      unrelated `~/.wine-*` prefixes and wires `environment` prefixes stay out.
      Reference: OmaVST `backend/wine_tools.py` (297 lines).
- [x] **APM — auto prefix snapshot before install** (depends on the item
      above). Settings row **Snapshot before each install: On**, default On.
      `install_plugin` takes a `before-install` snapshot right before it runs
      a Windows installer, i.e. exactly the yabridge path; native plugins never
      reach that function. A failed snapshot warns and the install continues;
      scope, compression and keep-N apply. Still open: the same snapshot before
      `uninstall_target()` runs the vendor uninstaller (the plugin quarantine
      alone does not cover registry/`ProgramData`), a short skip window for a
      multi-plugin suite, and naming the archive after the plugin. The manual
      menu row works with the toggle off.

## Audio plugin manager

- [ ] **Page-scoped search on every mosquito TUI page, opened with `ctrl+k`**
      (replaces `F`/`shift+F`, keeps `/` as the alias; see the shortcut audit
      below). The search filters only the rows of the page it is opened on —
      never its child pages: `ctrl+k` on the home page filters the home rows,
      not the whole tree. It matches the row label and its current value,
      `esc` clears it, the cursor jumps to the first match, the footer shows
      `n/m`, and no value is ever changed by searching. One shared widget in
      `code/lib/tui-kit`; every page that owns a list gets it, settings pages
      included. Never intercept `ctrl+k` while a text input has focus (it is
      "delete after cursor" in `bubbles/textinput`), and leave it out of
      pages without a list (log/info, runner, confirm, wizard prompts, the
      EVO card editor, the tuner). Audit: `F`/`shift+F` is today the search key
      on the main TUI's Setup, Setup-category, Addons and Backup-apps pages,
      on the APM plugin list, uninstall picker, fix-plugin picker and
      standalone picker, and on mixbay's library; `/` also works in the main
      TUI and mixbay. No TUI binds `ctrl+k` outside text inputs.
- [ ] **Audio plugin manager — architecture review** (whole feature): map
      every boundary (`backend/`, TUI screens, install/uninstall, wine prefix
      handling, quarantine, backup/restore, state files), look for duplication
      with `setup-mosquitomarchy.sh` and the VST paths, verify the
      one-source-of-truth rule for plugin roots and prefixes, check idempotence
      and rollback, and decide whether the wine tooling belongs in Python
      (OmaVST reference) or the shell.

## Audio stack

- [ ] **Mixbay — fork the whole interface and embed as much of douze/Omarchy360
      as possible**, then decline it across the maximum number of interfaces and
      extend compatibility as far as possible. The concrete first step is the
      compatibility/onboarding layer (below), not a copy of the SSL 12 UI:
      keep the driver registry as the only device boundary, add a per-interface
      "needs setup" descriptor, and let the UI render whatever the descriptor
      advertises. Long-term: a shared control abstraction (direct USB ioctl /
      ALSA / vendor HTTP daemon) so the same strips, meters and monitor section
      work for EVO, SSL 12, RME, PreSonus, ESI and future boxes.
- [x] **Mixbay — first-connection onboarding prompt** (done: `compat/
      interface-onboarding.sh` is the backend, and the prompt now lives in the
      TUI's device-selection path instead of the launcher). When a compatible
      interface is opened in its panel for the first time, the TUI lists what
      it needs and offers a one-time setup (streamed in the terminal, recorded
      per interface in `~/.config/mosquitomixbay/onboarding.json`):
      - udev rule if the control endpoint is vendor-specific (TAG+="uaccess"
        must be numbered **below 73**; a 99-* rule is silently ignored),
      - `evo_raw` kernel module + EVO 8 capture rule for EVO,
      - PipeWire split of the Pro Audio 8-channel sink into stereo loopbacks
        (`ssl12.pb12` … `pb78`), with `node.passive`, `dont-reconnect` and
        `target.object` pointing at the card's serial-bearing node name,
      - WirePlumber `session.suspend-timeout-seconds = 0` for passive loopbacks,
      - service/daemon install, state and profile directory.
      The dispatcher no longer prompts before launching the TUI.
- [ ] **Mixbay — audio foundation pack** (implemented, needs hardware
      validation): `foundation/audio-foundation.sh` is applied by default by
      the installer and by the onboarding prompt. It owns seat udev access,
      WirePlumber anti-suspend/no-upmix, the EVO 8 stereo split, default
      sink/source, clock defaults when `pipewire-settings` does not own them,
      and a rate/mismatch health report. Settings → Audio foundation now lists
      cards and supports per-card **install/remove with confirmation** and a
      **default/priority card** (first card set up wins). Remaining:
      - validate the EVO 8 split and the EVO 4 Levels page on real hardware;
      - extend the per-card split/profile logic to RME, ESI, SSL 12 and beta
        cards (the generic anti-suspend/no-upmix rule already covers them).
      Decided: `--force-evo4-split` stays opt-in (2026-12-14). Its file still
      asks for `FL/FR/RL/RR`, the very mapping that broke the EVO 8 on a
      `pro-audio` node; making it the default would ship a known-fragile split.
      Revisit only after an EVO 4 test: rename the ports to `AUX0..3`, confirm,
      then decide for UCM < 1.2.16.
- [ ] **Audio foundation — full test plan** (do after the next hardware
      session):
      1. Fresh HOME, no card: `--status --json` valid; `--apply --device
         evo8` writes udev/WirePlumber/defaults, skips the split with a clear
         message, records `installed`, sets `default=evo8`.
      2. EVO 8 in Pro Audio: split file generated from the live node; six
         virtual nodes appear; `evo8_output_3_4` audio reaches output 3+4;
         `evo8_mic_1_2` captures; default sink/source set by the service.
      3. EVO 4: Levels 4 bars (IN1/2 + LP3/4, PC1/2 + LP3/4); meters move;
         no EVO 8-only path; UCM split-mono case recorded.
      4. Per-card remove: EVO 8 split/default mapping removed, shared
         WirePlumber rule kept while SSL 12/another card is installed; udev
         seat rule removed only when no EVO remains; re-install restores it.
      5. Default card: first setup becomes default; Settings → Default audio
         interface changes it; service applies the chosen sink/source at login
         and after hot-plug (manual `mixbay-audio-defaults` after connect).
      6. Rate: 48 kHz graph/device match; 96 kHz allowed does not false-flag;
         a real mismatch is flagged; `pipewire-settings` owns the clock and
         the foundation writes no `50-mixbay-audio.conf`.
      7. SSL 12: setup from Mixbay (douze/udev/service/split/plugin), native
         row online, mixer/volume/mute mapping, Open Omarchy360, remove leaves
         `~/.config/sslctl` intact.
      8. Beta: Add an audio interface scans USB, adds Quantum ES 4 as
         `demo-beta`/`online-beta`, ALSA level 1 works, Restart reverse
         engineering asks for confirmation, removal removes the beta entry.
      9. Uninstall Mixbay: foundation files/udev/default service removed,
         capture helper removed, `pipewire-settings` config untouched.
- [x] **Mixbay — architecture review** (delivered 2026-11-19:
      `mixbay/docs/ARCHITECTURE-REVIEW.md`). Follow-ups it ranked, still open:
      `setup-mosquitomixbay.sh:81` `local` outside a function aborts
      `--uninstall` after the foundation was already removed;
      `/usr/share/omarchy-platform/audio.json` overwritten and deleted without
      a backup (`audio-foundation.sh:688,1203`); `--needs` exit status inverted
      (`:1248`); four disagreeing status surfaces; `MIXBAY_CONFIG_DIR` honoured
      only by `profiles.ConfigDir`; harness `--match` uses the ALSA name while
      the harness matches USB strings; `SetRepoURL` accepts `http://`; EVO
      `LoadFrom` applies before validating and snapshot writes are not atomic.
- [x] **Mixbay — pro-audio protocol reference** (delivered 2026-10-31:
      `code/modules/mosquito/audio-stack/mixbay/docs/AUDIO-PROTOCOLS-LINUX.md`).
      It covers Dante, ADAT, MADI, AES3/S/PDIF, AES67/RAVENNA, AVB/MILAN,
      AES50/SuperMAC, Waves SoundGrid, EtherSound/CobraNet, Livewire/Q-LAN,
      SDI embedded, USB/Thunderbolt/FireWire/PCIe, macOS aggregate devices and
      drift correction, plus the native-Linux support tiers. Upkeep (keep it
      current when a card is promoted to native, fill the hardware-validation
      column after each test session, link every new backend to its upstream
      project and licence) moved to the final coherence pass.
- [x] **Mixbay — aggregate devices + drift correction** (shipped 2026-11-27:
      `mixbay/docs/AUDIO-PROTOCOLS-LINUX.md` §6 design implemented as
      `tui-go/aggregate/` + `Devices → Aggregate devices`; combine-stream,
      drift flags, multi-key selector, Live Mode lock, patchbay guard and
      `pw-mon` guard). The sync source is **detected**, not forced (no global
      `priority.driver` written): drift is ON by default, OFF when
      `clock.name` is shared. Health shown: rate, quantum, resampling and link
      flags — no reliable ppm/xruns without an extra tool, and no bit-perfect
      promise. Hardware validation remains: two USB cards with different
      clocks, then a word-clocked pair.
- [ ] **Mixbay — dedicated aggregate UI that fits every situation** (follow-up
      to the read-only `scrAggregateDetail` page). Today that page reuses the
      EVO 8 picker grid: one block per member, filled circles, and the tree
      between a card's two sides, with missing interfaces greyed. Deliverable:
      a single window that shows **all** blocks of the aggregate at once —
      outputs, inputs and the virtual `agg_*` sink/source — regardless of card
      count, group/asymmetric cards, offline members, drift flags or live vs
      saved state. Start from the EVO 8 template (card-aligned columns,
      mirrored cursors, tee/cross joints, card-aligned titles) and generalise
      it: no scrolling-dependent links, one coherent picture of the whole
      aggregate, and the same grey treatment when an interface is absent.
- [ ] **Mixbay — Dante protocol in the audio foundation** (design in
      `docs/AUDIO-PROTOCOLS-LINUX.md` §8, implementation NOT started).
      Explicit upstream: `inferno` <https://github.com/teodly/inferno>
      (GPL-3.0-or-later / AGPL-3.0, unofficial, user-space) and
      `network-audio-controller` <https://github.com/chris-ritsen/network-audio-controller>.
      Put it in `foundation/` (or a sibling `dante/` module), not in the USB
      driver registry:
      - detect Dante devices over mDNS (`_netaudio-arc._udp`,
        `_netaudio-cmc._udp`, `_netaudio-chan._udp`) and the usual UDP ports
        (4455/8700/4400/8800/5353); inspect `ethtool -T` and `/dev/ptp*`;
      - first-connection onboarding: explain that Dante is proprietary and
        that `inferno` is unofficial, then offer Install / Later;
      - install/build `inferno` + the Statime PTPv1 fork, write the network
        profile (interface, `DEVICE_ID`, `NAME`, RX/TX channels, latency),
        open the required ports, create the ALSA `inferno` PCM, split it into
        PipeWire nodes, optionally save a patchbay preset;
      - persist the profile per device and never auto-start during a live show;
      - UI must state the limits: no Dante Domain Manager, no native AES67,
        PTP/NTP conflicts, latency depends on kernel/NIC, unofficial status.
      - A Dante PCIe card (Yamaha AIC128-D, RedNet PCIe, etc.) is treated as a
        network/AES67 device, not as a USB card; do not claim a kernel driver.
- [ ] **Mixbay — Apollo native driver port** (design in
      `docs/AUDIO-PROTOCOLS-LINUX.md` §9, implementation NOT started).
      Explicit upstream: `open-apollo`
      <https://github.com/rolotrealanis98/open-apollo> (GPL-2.0, experimental).
      Do **not** reimplement the kernel module in Go. Port the whole stack as
      an optional backend:
      - vendor/pin the `ua_apollo` DKMS module, udev rules, firmware extraction
        path (`oa-assets`) and the mixer daemon (TCP 4710/4720/4721);
      - add a Mixbay driver that speaks to the daemon, maps `Spec`/`Caps`
        (preamps, 48 V, PAD, low cut, phase, monitor, DSP mixer, meters) and
        falls back to ALSA level 1 when the daemon is absent;
      - model table for every Apollo (x4, x4 Gen 2, x6, x8, x8p, x16, x16D,
        Twin X, Solo, Arrow, USB Solo/Twin) with a verified/untested column;
      - refuse Thunderbolt 2 explicitly and explain why (no PCIe enumeration);
      - handle Secure Boot/MOK, hot-unplug, power-cycle and suspend/resume;
      - "Open uaconsole" for the full console instead of duplicating it;
      - test on x4/x8p/Solo USB before calling it supported, and keep the
        experimental warning in the UI until then.
- [ ] **Mixbay — Add an audio interface / reverse engineering** (menu added,
      real harness landed: `harness/mixbay-reverse.py`, deployed as
      `mixbay-reverse`; Settings → Reverse engineering harness and the beta
      card shortcut both launch it, and **Add an audio interface** launches
      the guided mode right after storing the beta card). The harness captures
      usbmon text, discovers the card channels from PipeWire/pactl, merges
      submission/callback by URB, diffs a quiet baseline against one action per
      control, labels/stores each session, shows a final confirmation, and
      replays only captured bytes with GET/acks, `--dry-run` and an explicit
      `REPLAY` confirmation. Remaining:
      - map the universal EVO 8 model (strips, gains, 48V, mixer, meters)
        onto captured controls, and promote a beta card to native only after
        hardware verification;
      - add HID multi-byte report reconstruction and timing-accurate replay
        for cards that need it;
      - derive the smallest safe write sequence per control from the captured
        window instead of replaying the whole window;
      - persist the captured map into the driver spec and keep the "beta"
        flag until then;
      - test the harness on the Quantum ES 4 and one SSL 12/EVO capture, and
        record the exact commands in `harness/README.md`.
- [ ] **SSL 12 — native Mixbay integration** (first slice landed): native
      entry via douze (volume/mute/mixer, setup from Mixbay, Open Omarchy360).
      Remaining: preamps/48V, bus labels (Monitor/Line 3-4/HP A/HP B instead
      of MIX 1|2), meters from douze, profiles, and the EVO-style full
      surface. Keep Omarchy360 as the complete SSL 360 surface meanwhile.
- [x] EVO 4 Levels: the Levels page is now spec-driven (4 bars: IN1/2 +
      LP3/4, PC1/2 + LP3/4), the USB node is discovered from the live graph,
      and EVO 4 is no longer kicked out of the screen. Needs a real EVO 4
      check (the UCM may expose split mono nodes instead of one 4-channel node).
- [x] MixBay EVO 8: inputs 3/4 + loopback CH5/6. Cause: the `pro-audio` node
      names its ports AUX0..AUX5 and the split asked for FL/FR/FC/LFE/RL/RR,
      so every pair landed on AUX0/1. The split now names AUX0..5; a loopback
      tone reaches `evo8_loopback_capture` at full level, and a 6-channel
      capture with an AUX map shows CH1-4 live. The EU51 enable write stays
      best-effort (effect unconfirmed).
- [ ] APM: re-verify the normal single-file install success path after removing
      the abandoned batch work.
- [ ] 1j2: re-verify `setup-audio-stack.sh` `step_vst_menu` against the current
      repo state (entry name now matches; read-through left for a later pass).
- [ ] `ScaleFinder.vst3`: decide whether to restore it from
      `~/.cache/vst-quarantine/` or remove it (lost via the old CrispyTuner
      uninstaller; awaiting the user's word).
- [ ] **APM — crash watch: name the bridged plugin that killed its Wine host**
      (idea from OmaVST, not started). APM already owns the DAW launchers
      (`code/lib/wine-runtime-daw.bash` generates the REAPER, Bitwig and native
      Live wrappers), so export
      `YABRIDGE_DEBUG_FILE=$HOME/.local/state/audio-plugin-manager/yabridge.log`
      there — this covers both DAWs, whereas OmaVST only patches REAPER's
      desktop entry.
      - new core function + actions `crash-status-json` / `crash-clear-log`:
        read the newest 8 MB, keep lines containing *"The Wine host process has
        exited unexpectedly"*, take the `[<plugin>-<id>]` tag and strip the
        instance id after the last `-` (plugin names contain `-`), count per
        plugin;
      - show the count in the plugin list/detail, and add a Settings row to
        turn the log on/off and clear it;
      - document that it only works for DAWs started through the generated
        wrappers; a hand-edited launcher loses the variable.
      Reference: OmaVST `backend/crash_watch.py` (128 lines). Tests: tag with
      hyphens, missing/unknown tag, truncated log, log absent.
- [ ] **APM — real plugin details: version, vendor, size** (idea from OmaVST,
      not started). `plugin-detail` currently returns only `basename` + path.
      Add to the `Enter` popup:
      - size on disk + mtime (`du`/`stat`, no full rescan);
      - VST3: `Contents/Resources/moduleinfo.json` → `Version` and
        `Factory Info.Vendor` (`jq`; tolerate JSON5 trailing commas);
      - Windows VST2/VST3: PE `VERSIONINFO` → `ProductVersion`/`FileVersion`,
        `CompanyName`, `ProductName`. Prefer a small Go helper over bash: port
        `_pe_strings` / `_windows_binary` from OmaVST
        `backend/plugin_manager.py`, which handles the `Contents/x86_64-win`
        bundle layout, 32-bit-aligned UTF-16LE, and skips the
        `PACE Anti-Piracy` block so an iLok-wrapped plugin reports *no*
        version instead of PACE's;
      - fall back to the vendor already recorded in `known-plugins.tsv`.
      Do not promise a version for iLok/PACE-wrapped plugins; OmaVST documents
      the same limit. Tests: loose `.dll` vs `.vst3` bundle, PACE-only binary,
      moduleinfo with trailing commas, missing file.
- [ ] **APM — drop disabled/removed plugins from REAPER's cache** (idea from
      OmaVST, not started). APM writes `reaper.ini` paths but leaves stale
      entries in `~/.config/REAPER/reaper-vstplugins64.ini` (and
      `reaper-clap-linux-x86_64.ini`), so REAPER keeps listing a hidden or
      removed plugin.
      - new `reaper_forget_json` action called after uninstall, hide
        (`toggle_vst_plugin_hidden`) and native disable/remove; key = file name
        with spaces turned into underscores;
      - guard: while REAPER is running, change nothing and return *"press F5 in
        the FX browser"* (REAPER rewrites the cache on exit). Detect the real
        DAW, not Steam's `reaper` (`pgrep -x reaper`, then the
        `/proc/<pid>/exe` parent must be `REAPER`);
      - keep the cache file's mode when rewriting it.
      Reference: OmaVST `backend/reaper.py` (119 lines). Tests: key mapping,
      no-op while running, missing cache file, unrelated lines preserved.

## Live mode

Implementation is landed; only user/hardware verification remains. See
`TESTING.md` for the manager row, the real `live-mode on` with the fence ON,
and the activation-prompt cases.

## Ableton Move / Bitwig

- [ ] Ableton Move audio-interface compatibility with Bitwig (Move ↔ Bitwig).
- [ ] **I5** — shared hardware constants used by both `src/ui.js` and
      `Controller Scripts/MoveHardware.js`, so CC numbers cannot drift.
- [ ] **I6** — logging and test setup: document `debug_log_on` + `debug.log`,
      and evaluate schwung's `tools/pytest-schwung` for scripted MIDI injection.
- [ ] **I7 (catalog)** — consider a schwung catalog PR once stable.
- [ ] **Sequencer rework (post-v0.6 priority)** — scope page-follow while
      playing, page indicator, per-step velocity/length view, note-length
      painting, swing/repeat integration, and clips shorter than a page.
- [ ] **Global Key & Scale sync** — blocked by the controller API (checked
      through API 21 / Bitwig 5.3); re-check on new releases.
- [ ] **F25 note repeat** (Shift+Step 11) with a rate menu; needs a hardware
      feel-test for timing jitter.
- [ ] Overview polish: green pulse on blocks containing playing clips.
- [ ] Drum pad sequencer: per-lane view, showing only the selected lane's notes.
- [ ] `suspend_keeps_js` + Back handling: return to the Move browser while the
      Bitwig link persists, resume on re-entry.
- [ ] Aftertouch → channel pressure to Bitwig NoteInput.
- [ ] Java port of the controller script only if JS API 18 becomes a limiter.
- [ ] v0.6 hardware feedback: decide/fix the icon LED row (user reports dim-only,
      not RGB), the Shift+Capture conflict with Schwung Skipback, and the dim
      notes in the per-pad sequencer (user wants them hidden, and nudging should
      address only the selected note).
- Historical detail: `code/modules/mosquito/move-manager/move-bitwig/HISTORY.md`.

## System modules

- [ ] mx-master: run `./mosquitomarchy-setup.sh` and pick `mx-master` (or
      `sudo bash code/modules/Plugins/mx-master/mx-master.sh`), then verify logiops
      and the thumb-gesture button on the real device (pending user sudo/live
      check).

## Project hygiene / regression

- [ ] **Uniform scrolling in every mosquito TUI** (audit 2026-12-15; no code
      changed yet — this is the report, do not redo the reading). Scrollable
      surfaces and who implements them:
      - `tui-kit` `Info`, `InfoConfirm`, `Runner`: `bubbles/viewport`.
      - `tui-kit` `Confirm` list: hand-rolled `listTop` window.
      - `tui-kit` `Picker`/`FolderTree`: `bubbles/list` paginator.
      - mixbay EVO preset picker: hand-rolled `fileScroll`.
      Vertical movement is the one uniform thing: `↑/↓` and `j/k` work on all
      of them (and on `LogRecap`, which is an `Info`). Everything else differs:
      - `PgUp/PgDn`, `b/f`, `u/d` move **one row** in the main TUI and
        move-manager because `code/main tui/go/navpicker.go:48-64` and
        `code/modules/mosquito/move-manager/tui-go/navpicker.go:33-49`
        override them. APM, mixbay, live-mode and nautilus use the raw Picker
        and page normally.
      - `home/end/g/G`: absent from Info/InfoConfirm/Runner (viewport v1.0.0
        binds none), `home/end` only in Confirm, all four in Picker.
      - `h`/`l` are not scrolling: Info closes, InfoConfirm cancels/submits,
        Picker cancels/folds/selects. Pressing `h` to "page left" leaves the
        screen.
      - The mouse wheel never arrives: no app enables
        `tea.WithMouseCellMotion`.
      - `Runner` calls `SetContent`+`GotoBottom` on every output line
        (`runner.go:163-165`), so a live log cannot be scrolled until the
        command stops writing.
      - `Confirm` only scrolls its list, never its message, and has no
        `SetSize`; the hosts guess the row count with three formulas
        (`h-10` capped 14 in the main TUI, `h-14` min 3 in APM, fixed 8
        elsewhere), so `FrameScreen` can clip the No/Yes buttons on a short
        terminal.
      - Hints under-report: Info said only `↑/↓` (now `↑/↓ or j/k`),
        InfoConfirm and Runner never mention scrolling, Picker omits paging
        and home/end.
      - Filter mode on the main TUI search pages and mixbay's library turns
        `j/k/h/l/q/g/G` into typed text with no warning.
      - EVO preset picker: `↑/↓`/`j/k` only; `tab`/`shift+tab` also step,
        unlisted.
      Fix order: (1) drop the page-key override in both `navpicker.go` so the
      two biggest apps page like the rest; (2) one shared scroll-hint string in
      `tui-kit` reused by Info/InfoConfirm/Runner/Picker; (3) `Confirm.SetSize`
      plus a scrolling message; (4) add `home/end/g/G` to the viewport widgets;
      (5) opt into mouse wheel. Tests: one key-map test per widget and a
      short-terminal Confirm test (buttons must stay reachable).

- [ ] **Create the remote per-module repos** (monorepo canonical + generated
      mirrors): add `modules.json` (module id → path → remote → tag prefix),
      `code/lib/modules-sync.sh` (`git subtree split -P <path> -b
      sync/<id>` then push), and a GitHub Actions workflow on tags. Create the
      `mosquitOmarchy-<module>` repositories with `gh repo create`, push the
      mirrors, and document that the monorepo is the source of truth. Do not
      use submodules for code that also lives in the monorepo.

- [ ] Run regression tests 3.1–3.7 and 3.10 against the current repo state
      (commands and checks in `TESTING.md`).
- [x] 3.7 Zen config follow-up (verified 2026-12-12): the seed ships
      `keepassxc-browser@keepassxc.org.xpi`, and the KeePassXC module enables
      `[Browser] Enabled=true` and installs the Firefox/Zen native-messaging
      manifest (`~/.mozilla/native-messaging-hosts/`). No KeePassXC preferences
      live in `extension-settings.json`, so no seed refresh was needed.
- [x] 3.10 TUI colors auto-adapt (shipped): `tui-kit/theme.go` reads
      `~/.local/state/omarchy/current/theme/colors.toml`, builds the accents
      and styles from it, and `ThemeWatchCmd` re-applies on theme changes; used
      by the main TUI and by the Mixbay TUI.
- [ ] End-of-session review: list commit candidates, ask before any `git push`,
      tidy the README, confirm remaining `sudo` steps (udev rule + Chromium
      policy for the Move module).
- [ ] FINAL full project clean & coherence pass (do last): naming coherence,
      docs-vs-code accuracy, dead code, conventions, `bash -n`/`shellcheck`,
      `.gitignore`, and the deferred `Omarchy_Custom_Scripts_*` →
      `mosquitOmarchy_*` marker rename with a live migration. Also keep
      `mixbay/docs/AUDIO-PROTOCOLS-LINUX.md` current: hardware-validation
      column after each test session, upstream project + licence link for every
      new backend, a card's row updated when it is promoted to native. Produce
      a short report and get sign-off before pushing.

## Dropped / not planned

- `install-many` — abandoned (2026-10-28). The parked action and its README
  section were removed; do not revive it.
- OmaVST-style **bar widget + local HTTP API** — not planned. The API only
  exists so OmaVST's QML panel can talk to its Python daemon; the APM already
  has a TUI and a non-interactive `-actions` backend, so it would add a daemon
  and a network surface (token, Origin checks, loopback binding) for no
  feature. Revisit only if an Omarchy bar widget is explicitly wanted.
