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
      The only other undo is the plugin quarantine (`~/.cache/audio-plugin-manager-quarantine/`),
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
- [x] **APM — auto prefix snapshot before install and uninstall** (depends on
      the item above). Settings rows **Snapshot before each install: On**
      (default On) and **Snapshot before each uninstall: Off** (default Off).
      `install_plugin` takes a `before-install` snapshot right before it runs
      a Windows installer; `uninstall_target` takes a
      `before-uninstall-<plugin>` snapshot right before it runs the vendor
      uninstaller, takes one snapshot per prefix for the whole multi-plugin
      batch, and names the archive after the plugin. Native plugins never
      reach either path. A failed snapshot warns and the install/uninstall
      continues; scope, compression and keep-N apply. The manual menu row
      works with the toggles off.

## Audio plugin manager

- [x] **Page-scoped search on every mosquito TUI page, opened with `ctrl+k`**
      (done 2026-12-16). `tui-kit.Picker` owns search (`WithSearchItems`,
      `WithSearchState`); every list page hosts wire `ctrl+k` + `/` with
      `WithSearchItems` and `carrySearch`, matching label and value, `esc`
      clears, cursor jumps to first match, footer `n/m`, legend always shown
      when searchable, text inputs keep `ctrl+k`. `F`/`shift+F` removed.
      Mixbay EVO preset load picker has its own search (save picker has the
      name field; the EVO card editor and aggregate matrix stay unsearched).
- [x] **Audio plugin manager — architecture review** (whole feature; done
      2026-12-17/18). Verdict: keep the shell (OmaVST's Python does not apply).
      Landed: shared `apm-paths.bash` (prefix/VST/state/quarantine/backup paths,
      `APM_WINE_PREFIX` == `MOSQUITOMARCHY_VST_PREFIX`) sourced by the core,
      setup scripts, `setup-yabridge`/`setup-audio-plugin-manager` (foundation
      delegated via `--packages`), `wine-runtime-daw` and
      `mosquitomarchy-setup.sh`; core split into 6 sourced parts; state moved to
      XDG state with one-time migration, atomic writes and `flock`; uninstaller
      runs with the owning `WINEPREFIX` and `apm_wine`; `before_state` upgrades
      tracked; one quarantine tree (legacy still emptied); exact-key uninstall
      matching; snapshot retention per prefix; new `actions state-path`,
      `plugin-dirs`, `installed-plugin-count`; `code/tests/test-apm-refactor.sh`.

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
      `mixbay/docs/ARCHITECTURE-REVIEW.md`; follow-up 2026-12-13 closed the
      first 12 items, and a 2026-12-18 read-only re-review checked the current
      code). Fixed in current code: `--uninstall`, platform audio backup,
      `SetRepoURL` https, status delegation, patchbay rollback, EVO validation
      + atomic writes, harness/`propose`, named interfaces, single scanner.
      The 2026-12-18 pass (see `ARCHITECTURE-REVIEW.md` §13) also closed the
      XDG/`MIXBAY_CONFIG_DIR` split, `--needs` unification, hermetic startup
      tests, redirect-guarded HTTPS, explicit prerelease refusal, transactional
      release install, integration/deploy atomicity, aggregate lock/runtime
      rollback, self-contained deployment, safe Hyprland strip, and profile
      card-dir ownership. Still open: douze driver tests (invalid `mixOut` not
      rejected), hardware validation, and the cross-language presence-probe
      duplication between shell helpers and Go drivers.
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
- [x] APM: re-verify the normal single-file install success path after removing
      the abandoned batch work (verified 2026-12-16:
      `code/tests/test-apm-single-install.sh` drives `install FILE PREFIX` with
      faked wine/git/hyprctl/yabridgectl: prefix created, pre-install snapshot,
      plugin tracked in the state log, one `yabridgectl sync`, `installed-plugin`
      reported, and `install-many` stays unknown).
- [ ] 1j2: re-verify `setup-audio-stack.sh` `step_vst_menu` against the current
      repo state (entry name now matches; read-through left for a later pass).
- [x] **APM — crash watch: name the bridged plugin that killed its Wine host**
      (idea from OmaVST, done). APM already owns the DAW launchers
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
- [x] **APM — real plugin details: version, vendor, size** (idea from OmaVST,
      done). `plugin-detail` returns `basename`, path, version, vendor, size
      and mtime:
      - size on disk + mtime (`du`/`stat`, no full rescan);
      - VST3: `Contents/Resources/moduleinfo.json` → `Version` and
        `Factory Info.Vendor` (tolerates JSON5 trailing commas);
      - Windows VST2/VST3: PE `VERSIONINFO` → `ProductVersion`/`FileVersion`,
        `CompanyName`, `ProductName`, parsed by the Go TUI's `--plugin-meta`
        mode (`tui-go/pluginmeta.go`), which handles the
        `Contents/x86_64-win` bundle layout and skips `PACE Anti-Piracy`
        blocks so an iLok-wrapped plugin reports *no* version instead of
        PACE's;
      - falls back to the vendor recorded in `known-plugins.tsv`.
      iLok/PACE-wrapped plugins still report no version (documented limit).
      Tests: `tui-go/pluginmeta_test.go` and
      `code/tests/test-apm-plugin-detail.sh`.
- [x] **APM — drop disabled/removed plugins from REAPER's cache** (idea from
      OmaVST, done). APM writes `reaper.ini` paths but leaves stale entries in
      `~/.config/REAPER/reaper-vstplugins64.ini` (and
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

## Project hygiene / regression

- [x] **Uniform scrolling in every mosquito TUI** (done 2026-12-16). The two
      `navpicker.go` page-key overrides are gone, so pgup/pgdn, b/f, u/d page
      in the main TUI and move-manager like everywhere else. `tui-kit/scroll.go`
      holds the one scroll hint reused by Info, InfoConfirm, Runner, Confirm and
      Picker (full help lists paging and jumps). `Confirm.SetSize` caps the
      dialog to the terminal, scrolls its message with ↑/↓, pgup/pgdn, g/G and
      keeps the No/Yes buttons on screen; every host sizes it on each update.
      Info, InfoConfirm and Runner bind home/end/g/G. Every app starts with
      `tea.WithMouseCellMotion()`, and Picker/Confirm/Info/Runner scroll on the
      wheel. Runner no longer yanks a live log back to the bottom while it is
      scrolled up. Covered by `tui-kit/scroll_test.go` (key map per widget,
      short-terminal Confirm, wheel). Still hand-rolled, left as is: mixbay's
      EVO preset picker (`fileScroll`, ↑/↓/j/k plus tab/shift+tab), which is a
      card editor rather than a tui-kit list.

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
- [ ] **Security audit review of ALL mosquitOmarchy** (machine + repo HEAD +
      git history). The old audit at `6a759f0` is a stale checklist (324+
      commits behind), not a valid current audit; re-verify targeted findings
      and cover what changed since:
      - re-check C1 live-mode sudoers (`/etc/sudoers.d/live-mode` grants
        NOPASSWD on the user-owned `~/.local/bin/live-mode-root`, with
        `env_keep` and `thermal-cap *`): decide documented single-user trust
        vs. hardening (root-owned helper, narrower grants);
      - inspect `/etc/sudoers.d/` as root (`sudo visudo -c`) for C2 legacy
        `battery-management`/ultra-save residue and remove it;
      - fix C3 `code/modules/mosquito/move-manager/99-ableton-move.rules`
        and its installed copy `/etc/udev/rules.d/99-ableton-move.rules`:
        currently inert (`/home/mosquito/...` does not exist) but `RUN+=` on a
        user-writable path is a privesc pattern; use a root-owned helper or
        user/systemd mechanism;
      - audit the new uncommitted `code/lib/elevate.bash` sudo shim and
        `code/tests/test-elevate-helper-sudo-shim.sh`;
      - review newer surfaces absent from the old audit: Mixbay release
        signing/key rotation and profiles-index trust, live-mode sudo hardening
        (`harden-sudo`), systemd user units/timers, udev rules, polkit/pkexec
        usage, secrets/tokens in files and env, `mq_sudo`/`run_root` call
        sites, file permissions, and installers' trust boundaries;
      - scan the full git history for personal email/paths, Ableton
        licence-bypass patches, `vcruntime140_1.dll`, large binaries, and other
        material that must not be public; plan history rewrite/clean root
        before any public release;
      - record findings with evidence (`file:line` at current HEAD + machine
        state), severity, and concrete fixes in a dated audit document.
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
