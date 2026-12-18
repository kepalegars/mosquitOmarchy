# Mixbay — full architecture review

Date: 2026-11-19. Scope: the whole
`code/modules/mosquito/audio-stack/mixbay` module — 15 749 lines of Go (5
packages), ~3 000 lines of shell, 1 000 lines of Python (harness), plus the
documentation and the card schema.

Method: reading the source code, no install/uninstall run (and therefore no
hardware claims). Points marked **verified** were re-read line by line after the
first pass.

---

## 1. Verdict

The architecture is **sound at the core** and **messy at the edges**.

The core — declarative card schema, `Driver`/`Spec`/`Caps`, demo/live policy,
pausing the render engine in blocks — is coherent, tested and correctly
oriented (no dependency cycle). It is good architecture, and it absorbs the
diversity of interfaces well.

The edges — installation, uninstallation, status, presence detection,
onboarding, shared state — are duplicated 2 to 6 times, with contradictory
rules. That is where the real bugs are, including two serious ones.

Figures in brief:

| Finding | Measurement |
|---|---|
| Go packages, acyclic dependencies | 5, clean |
| Go tests | 209 functions, 18 files, 5 packages, all green |
| Python tests (harness) | 11, without hardware |
| Distinct implementations of "the interface is plugged in" | 6 |
| Distinct implementations of "the profile is installed" | 2 (Go and shell) |
| Distinct implementations of the Mixbay health status | 4, 3 of which contradict each other |
| Sources of truth for a single state file | up to 3 writers |
| Blocking bugs found | 2 |

---

## 2. Layer map

```
                    ┌──────────────────────────────┐
   shell / systemd  │ mosquitomixbay (dispatcher)  │
                    │ mosquito-mixbay-actions      │
                    │ startup/mixbay-startup       │
                    │ watcher/{card-watcher,move}  │
                    │ compat/interface-onboarding  │
                    │ foundation/audio-foundation  │
                    └───────────────┬──────────────┘
                                    │ exec CLI (argv, no shell)
                    ┌───────────────▼──────────────┐
                    │ tui-go main (9 922 l.)       │  TUI + CLI + session policy
                    └───┬─────────┬────────┬───────┘
                        │         │        │
             ┌──────────▼──┐ ┌────▼────┐ ┌─▼─────────┐
             │ drivers     │ │ meters  │ │ patchbay  │
             │ 2 973 l.    │ │ 370 l.  │ │ 494 l.    │
             └──────┬──────┘ └─────────┘ └───────────┘
                    │
             ┌──────▼──────┐
             │ profiles    │  schema, validation, store, fetch
             │ 1 990 l.    │
             └─────────────┘

   Python: harness/mixbay-reverse.py (usbmon, capture, replay) — separate tool
```

Dependencies: `main → {drivers, meters, patchbay, profiles}`,
`drivers → profiles`, everything else → stdlib. **No cycle.** This is the most
solid point of the module, and it is documented (`profiles/spec.go:1-8`
forbids `profiles` from importing `drivers`).

### 2.1 The core: what is done well and must not be broken

- **A card is data.** Strict schema, unknown keys refused
  (`profiles/spec.go:404-467`), validation by identifier, `caps` as a
  capabilities contract, `hardware.meters` as a declarative binding.
- **`Driver` + optional interfaces** (`OutputChannelDriver`,
  `MixerMuteDriver`, `LiveReader`): each interface exposes only what it can do,
  and the rendering adapts to it.
- **The demo/live policy is a real invariant**: a demo load can never downgrade
  a live session, and an interface that disappears freezes the values
  (`session.go:30-62`). Rare and valuable.
- **Render composition through `ui.blocks`**: the cards choose their pages,
  not the code.
- **Atomic writes** for cards, metadata, patchbay presets, integrations
  (`profiles/store.go:453-479`).
- **sha256 verification** of every downloaded file, host allowlist for
  upstream cards, refusal of `..` and of invalid identifiers.

---

## 3. Blocking defects

### P0-1 — `--uninstall` is broken and destructive **verified**

`setup-mosquitomixbay.sh:81`: `local integ=…` is **outside any function**, in a
script running under `set -euo pipefail` (line 30). Bash therefore stops there
with `local: can only be used in a function` and exit code 1.

Everything before that has already run — including
`foundation/audio-foundation.sh --remove` (lines 78-79), which **erases
`foundation.json`, the udev file, and `/usr/share/omarchy-platform/audio.json`**.
Everything after it never runs: binaries, the watcher's systemd unit, the
Hyprland block, the EVO 8 capture rule.

Net result of an uninstall: the audio foundation is torn down and Mixbay is
still installed. The callers mask the failure (`setup-audio-stack.sh:95`,
`mosquitomarchy-setup.sh --uninstall`).

### P0-2 — `/usr/share/omarchy-platform/audio.json` is overwritten then deleted without a backup **verified**

`foundation/audio-foundation.sh:688` runs `mq_sudo install -D` on a file
belonging to the Omarchy platform, and `:1203-1206` `rm`s it unconditionally.
No `backup_file()` (which exists and is used for PipeWire/WirePlumber), no
ownership check, no refusal when the file does not come from Mixbay. So
`remove_all` erases a system file that Mixbay did not create.

---

## 4. First-rank defects

### P1-1 — `--needs` returns the inverted status **verified**

`foundation/audio-foundation.sh:1248`: `return $(( miss == 0 ))` while
`miss = 1` means "something is missing". So the command exits **0 when steps
are missing** and **1 when everything is ready** — the opposite of
`mosquito-mixbay-compat --needs` (`compat:249`) and of all the other modes.

That breaks nothing today only because the only caller ignores the return code
(`compat:87`, `|| true`). The next `if ! mixbay-audio-foundation --needs …`
will be wrong.

### P1-2 — Three health contracts that contradict each other **verified**

| Source | Rule |
|---|---|
| `setup-mosquitomixbay.sh:49-71` | binaries + Hyprland rule + `50-mixbay-interfaces.conf` |
| `mosquitomarchy-setup.sh:996-1007` | same binaries + Hyprland rule + `50-mixbay-interfaces.conf`, **kmod ignored** |
| `foundation/audio-foundation.sh:489-596` | per-card state, PipeWire nodes, services |
| TUI `foundation_ui.go:37-49` | reads the previous shell |

Yet a clean installation **does not apply** the foundation
(`setup-mosquitomixbay.sh:295-307`, deliberate). So
`mosquitomarchy-setup.sh --status` prints `partial:missing audio foundation`
on a correct installation. Neither a user nor a script can trust any of the
answers.

### P1-3 — `MIXBAY_CONFIG_DIR` is only half honoured **verified**

Only `profiles.ConfigDir` (`store.go:41-48`) reads the variable. Still wired to
`$HOME`: `drivers/alsa.go:121,346,357`, `drivers/connections.go:23`,
`patchbay/preset.go:27`, `model.go:362-365`, and the uninstall in
`library_ui.go:194` (variable) versus `:197` (hard-coded `$HOME`) — both in
the same function. Any non-standard installation or test writes into two roots.

### P1-4 — The harness and the TUI do not speak the same language

- The TUI passes `--match <alsa.card_name>` (`betaui.go:60-64,277`);
  `mixbay-reverse.py:201-208` compares that pattern against the **USB** fields
  (product/manufacturer/serial). Any card whose ALSA name is not a substring of
  the USB name dies at `:209-210`.
- The guidance infers 1..16 inputs/outputs from `sample_specification`
  (`:243-245,312-319`), whereas the beta card it creates declares 2 inputs /
  1 output pair and `caps {volume,mute}` (`profiles/store.go:388-393`). So the
  wizard offers controls that the driver will never be able to drive.
- `propose` (TODO-PROFILES §2) does not exist.

### P1-5 — Deployment is not self-contained

`setup-mosquitomixbay.sh:134,146` bakes the checkout path into
`mosquito-mixbay-compat` and `mixbay-audio-foundation`. Deleting or moving the
checkout breaks the deployed helpers, the split's systemd unit
(`foundation:748-749`) and every path that calls back into the repo
(`compat:162,179`). "Installed" does not mean "installed".

### P1-6 — The Hyprland block is written with an unprotected `sed`

`setup-mosquitomixbay.sh:270-279` deletes a `sed` range then re-adds it. But
`code/lib/hypr-tui.sh:36-38` exists precisely for that and documents that
"this repo has already been bitten by sed ranges running to EOF". A malformed
end marker wipes the end of `hyprland.lua`.

### P1-7 — The trust root can be downgraded to HTTP

`profiles/fetch.go:98-111` (`SetRepoURL`) accepts `http://`, and it is exposed
on the CLI (`profiles_cli.go:209-221`). The bytes are indeed verified with
sha256, but **against the same index**: a man in the middle serving index +
files consistently gets through. Those files are then `.sh`/`.py` executed with
the user's privileges, sudo prompts included (`setup_ui.go:38`,
`library_ui.go:216`, `:144`). The intent is already there (`ValidUpstreamURL`
pins the host); what is missing is mandatory `https`.

### P1-8 — EVO presets are applied before being validated, and are not atomic

`drivers/evo.go:1439-1542`: `LoadFrom` applies outputs then inputs then
monitor, **then** validates the mixer block (`SetMixerKey` fails at
`:1587-1602`). A hand-edited preset therefore leaves the interface half
restored. The snapshot/shadow writes (`evo.go:1307-1309,1363-1365`) use
`os.WriteFile`, not the atomic helper — the most precious file on the EVO path
is the least protected.

---

## 5. Duplication: one concept, several truths

| Concept | Implementations | Proposed truth |
|---|---|---|
| "interface plugged in" | foundation `evo_present`/`native_online`/`alsa_card_present` (`361-443`), compat `usb_present` (`45-66`), Go `drivers/evo.go:191-210`, Go `drivers/alsa.go:76-108`, watcher `152-156`, move-audio `59-76` | a single probe, exposed by `spec.Probe()` |
| "profile installed" | shell `state_installed`/`native_installed` (`197-200,465-473`), Go `profiles.Effective/Installed` | the Go store; the shell only reads |
| name → identifier | `foundation:66-75,258-270`, `fetch.go:575-638`, `profiles_cli.go:313-338`, `duplicates.go:19-55`, harness `:526-532` | `profiles.Match()`, 1 function |
| health status | 4 surfaces (§P1-2) | `setup-mosquitomixbay.sh --status` alone, delegated to from the others |
| "what is missing" | `foundation:1213-1249` vs `compat:74-125` — and **different contents** (compat adds the capture rule missing on the foundation side) | a single `--needs` |
| default UI | `startup:280-306` vs `ui_openers.go:15-19,44-89` — the shell can open a Qt UI that the Controls page hides | `ui_openers.go` |
| "Mixbay is open" | dispatcher `pgrep -f` (`:25-37`), watcher `:47-54`, Go pidfiles | one pidfile, one helper |
| bitrate reading | `move-audio:125-138` vs `foundation:413-423` | one function |
| default card | `startup:311-319`, `foundation:1260-1270`, generated service `:846-901` | `--set-default` |
| PipeWire node names | `foundation:846-901` (hard-coded) vs `profiles/cards/*.json` (`spec.foundation`) | the data |
| "native cards" list | `betaui.go:104-116` (Go strings) vs the profile store | the store |
| PipeWire split rules | `foundation:9-24,744-800`, `README:489-527`, `compat:22-24`, card JSON | the card |

**Root consequence:** `betaui.go:104-116` contradicts the claim "a card is
data" (`profiles/spec.go:1-8`). Adding a native interface requires changing Go
code, whereas the profile store was precisely designed to avoid that.

---

## 6. Ownership of state files

| Path | Writers | Readers | Verdict |
|---|---|---|---|
| `~/.config/mosquitomixbay/cards/<id>/…` | `profiles/store.go` | foundation, compat, startup | **conflict**: `library_ui.go:194` `rm -rf`s what `profiles` owns |
| `connected-interfaces.json` | foundation `:312,342`, `library_ui.go:197-201` (jq) | `drivers/connections.go`, `profiles_cli.go:341` | **3 writers** |
| `ui.json` | `model.go:413-421` (non-atomic) | startup, watcher, levels-guard | one writer, risky write |
| `foundation.json` | foundation | setup, TUI | clean (except `state_init:193-195` which rewrites everything on an unexpected shape) |
| `~/.config/audient-evo-py/<id>/…` | `drivers/evo.go` | **and** `evo_tui.go:1387-1409` (scan, delete, rename) | **conflict** |
| `move-audio-state` | `move-audio`, watcher (append) | watcher, move-audio, `store.go:530` (delete) | **3 writers, no lock** |
| `90-mosquitomarchy-pipewire.conf` | pipewire-settings module | foundation `:600` ("do not touch" guard) | **opposite rules**: `move-audio:173-178` moves it |
| `99-evo8-capture.rules` + helper | foundation `:730-733` | compat `:80` | removed by `setup:102-106`, **never** by `remove_all` |
| `/usr/share/omarchy-platform/audio.json` | foundation `:688` | Omarchy panel | **P0-2** |
| `mosquito-mixbay.pid` / `mosquito-mixbay-tui.pid` | dispatcher / Go | watcher / startup | two pidfiles, only one removed on uninstall |

Missing rule, and the most profitable one to establish: **one path, one owning
package, everything else goes through its API.**

---

## 7. Trust and security

Real defences, to be kept: index validation before use, sha256 per file,
refusal of `..`/`/` everywhere (identifiers, presets, integrations), 4 MiB
limit and 15 s timeout, `exec.Command` in argv everywhere except two deliberate
`bash -c` with correct escaping (`setup_ui.go:34-37`), profile export that
redacts capture metadata.

Remaining risks, in order:

1. **HTTP accepted** (§P1-7).
2. **douze is an unauthenticated local control surface**
   (`drivers/douze.go:32,119-168`): `http://127.0.0.1:1212`, no token.
   Any local process can change gain/phantom; `Probe()` is only a GET.
3. **Helpers resolved through `PATH`**, some of them with sudo
   (`mixbay-audio-foundation`, `mixbay-startup`, `pactl`, `amixer`) —
   `foundation_ui.go:39`, `drivers/alsa.go:115`, `betaui.go:85`.
4. **The shell uninstall is the least verified path**:
   `library_ui.go:183-217` builds a `rm -rf` + `jq` script, with `set +e`
   (every error swallowed) and `jq` optional.
5. `_meta.json` recomputes the sha256 over the re-encoded structure
   (`fetch.go:345-351`): the field no longer means "the bytes that were
   verified".
6. Write errors ignored in the persistence paths
   (`alsa.go:149-156,345-349`, `evo.go:406-408,726-728,789-791,1307-1309`):
   a failed save is reported as successful.

---

## 8. Idempotence and rollback

| Component | Re-apply | Backup | Symmetric removal |
|---|---|---|---|
| setup (binaries) | yes, but `cp` over live scripts (`:123,156,167,180,230`) and `bash -n` **after** replacement | no | **no (P0-1)** |
| setup (Hyprland) | yes | n/a | yes, same fragile `sed` (§P1-6) |
| foundation `--apply` | yes (guards, presets only once) | configs/units only | per card yes; `remove_all` forgets the capture (P1-2/P0-2) |
| startup | yes | n/a | yes (`--remove`) |
| compat | yes for `record`; `apply` reruns **the whole installer** (`:179`) from the TUI launch path | `onboarding.json` | n/a |
| move-audio | yes (`switched()`) | moves the PW config | yes, but overwrites a concurrent write |
| watcher | yes | n/a | unit removed by setup only |

Two doc claims are false and must go: `foundation/README.md:41-43` ("setup
applies the foundation, both surfaces agree") and `INTEGRATION.md:20-29`
(stale `st_mixbay` snippet that regresses the status if copied).

---

## 9. Test coverage

209 Go tests (18 files) + 11 Python tests. Good coverage of the model, the
render geometry, the EVO computation, schema validation, the store, the
verified downloads.

Assumed holes, all on the hardware/process side:

- EVO ioctl transport, `pactl` sink/trim, real `amixer`, `pw-record` process
  handling, `pw-dump`/`pw-link` on failure;
- **zero tests** on the douze driver;
- library uninstall script (`library_ui.go:183-217`);
- `patchbay.Apply` on partial failure (no rollback: `preset.go:162-203`);
- meters `Engine.Start/Stop`;
- and the two invariants that would have caught §P1-4: "the pattern passed to
  the harness does resolve the device" and "the guided steps never exceed the
  card's `Spec`".

Only one debt marker in the whole Go code (`profiles/fetch.go:438-439`), no
`TODO`/`FIXME`: the known gaps are **undocumented**, not absent.

Since the review, tests were added for the patchbay rollback, the Go
uninstall, the `connected-interfaces.json` prune, EVO `LoadFrom` validation,
the harness device resolution (an ALSA name cannot hide a VID/PID match) and
the caps-bounded guided steps. The douze driver, `pactl`/`amixer`/`pw-record`
and meters remain hardware-only.

---

## 10. Plan to restore order

In decreasing value/effort order. None of these points requires a rewrite.

1. **Fix `--uninstall`** (`setup-mosquitomixbay.sh:81`) — 1 line. Do the
   uninstall first, then the foundation, or at the very least move `local`
   into a function. The rest of the block is correct.
2. **Back up `/usr/share/omarchy-platform/audio.json`** before writing and only
   delete it if it is ours (marker). Use `backup_file()`.
3. **Invert `--needs`** (`foundation:1248`): `return $(( miss == 0 ))` returns
   1 when everything is ready. Write `(( miss == 0 ))` (status 0 = ready) or
   `return "$miss"`.
4. **A single status**: `mosquitomarchy-setup.sh:st_mixbay` and the TUI
   delegate to `setup-mosquitomixbay.sh --status`; the latter becomes the only
   contract. Fix `INTEGRATION.md` and `foundation/README.md` in the same
   pass.
5. **A state-root helper** (`profiles.ConfigDir` exported) used by the 6
   places in §P1-3.
6. **Mandatory `https`** in `SetRepoURL`, or an explicit refusal with a
   message.
7. **Remove the shell uninstall script** (`library_ui.go:183-217`) in favour of
   `profiles.Remove` + a Go edit of the connection log. Removes the `rm -rf`,
   the `jq`, the `set +e` and two ownership conflicts in one go.
8. **Align the harness with the schema**: pass it the USB name (or accept
   both), derive the steps from `Spec` instead of `pactl`, and move `propose`
   into the Go validator.
9. **Atomic EVO writes** + a `LoadFrom` that validates before applying.
10. **Name the preset interfaces** (`PresetDriver`, `ResetDriver`) in
    `drivers/types.go` instead of the anonymous assertions (`evo_tui.go:2906,2919,2933`,
    `cli.go:144`).
11. **Rollback for `patchbay.Apply`**: log the links removed/added and revert
    on failure.
12. **A single card scanner**: delete the hard-coded "native" list
    (`betaui.go:104-116`) and read the store.

Points deliberately out of scope: aggregates, Dante, Apollo, full native
SSL 12, capture downloads, `index.json` signing — these are features, not
architecture defects, and they are already tracked in `TODO.md` /
`TODO-PROFILES.md`.

---

## 12. Follow-up status (2026-12-13)

**All twelve items of §10 are now closed.** Items 1, 2, 3, 5, 6, 9 and 10 were
closed first; the next pass closed 4, 7, 11, 12 and the `propose` half of 8;
this pass closed the rest of 8 and re-verified 9 and 10:

- **4 — one status surface:** `st_mixbay` now calls
  `setup-mosquitomixbay.sh --status`; the duplicated body is gone from
  `mosquitomarchy-setup.sh` and `INTEGRATION.md`. The foundation's
  `--status --json` stays the per-card runtime detail the TUI displays.
- **7 — no shell uninstall:** the `rm -rf` + `jq` + `set +e` script is gone;
  `profiles.Remove` owns the card directory and prunes
  `connected-interfaces.json` itself. The TUI still calls the foundation only
  for its own `--remove`.
- **11 — patchbay rollback:** `patchbay.Apply` records every link it added or
  removed and reverts them in reverse order on a failed command; an incomplete
  rollback is reported with the links it could not restore. Covered by two
  tests.
- **12 — one card scanner:** the hard-coded "native" list is deleted; the
  scanner reads `profiles.NativeCards()`/`LocalCards()` and matches by USB
  VID/PID, then by display/card-match.
- **8 — harness/schema alignment:** `profiles.Propose` +
  `mosquito-mixbay-tui profiles-propose` draft and validate a card from a
  capture directory, and `mixbay-reverse propose` is a thin wrapper around it.
  The TUI hands the harness VID/PID and the card's caps, so guided steps cannot
  exceed `Spec`. `--match` names the ALSA/PipeWire card and is no longer a USB
  needle (it stays a best-effort fallback when it is the only identifier), so
  an ALSA name can no longer hide a VID/PID match.
- **9 — EVO presets:** `LoadFrom` parses and validates every mixer source
  before it opens the device or writes a control, and every snapshot/shadow
  write goes through the atomic helper. Covered by a test that asserts the
  output volume does not move when validation fails.
- **10 — named interfaces:** `PresetDriver`, `ResetDriver`,
  `MixerBusResetDriver` and `ControlsResetDriver` now replace the anonymous
  assertions in `evo_tui.go`, `cli.go` and the tests.

---

## 11. Not verified

No installation, uninstallation or `--apply` was run; no hardware. The EVO 8
claims (channels 3/4, split), SSL 12 (meters absent), UCM split-mono and the
order of the default services remain to be validated on a machine. The
rendering (`evo_tui.go`, `view.go`) was only re-read along its state and key
paths, not line by line. `docs/AUDIO-PROTOCOLS-LINUX.md` (1 000 lines) was only
checked for its structure and for the sections that duplicate the code.

---

## 13. Addendum (2026-12-18)

A read-only re-review of the code after §12 found the first twelve items still
closed, plus a set of remaining defects from §4–§9. This pass fixed them
(except the douze driver, explicitly deferred):

- **One config/data root** (`§P1-3`): `config.Dir()` now resolves
  `MIXBAY_CONFIG_DIR`, then `XDG_CONFIG_HOME`, then `~/.config/mosquitomixbay`;
  `profiles` uses `XDG_DATA_HOME` for backups, integrations and exports;
  `drivers/evo.go` demo files and `cmd/releasesig` default key follow
  `config.Dir()`. Shell helpers (`setup-mosquitomixbay.sh`,
  `foundation/audio-foundation.sh`, `compat/interface-onboarding.sh`,
  `startup/mixbay-startup`, `watcher/mixbay-card-watcher`,
  `watcher/move-audio`, generated `mixbay-audio-defaults`) resolve
  `MIXBAY_CONFIG_DIR`/`XDG_CONFIG_HOME` and `XDG_DATA_HOME` consistently;
  `harness/mixbay-reverse.py` stores sessions under the same config root.
- **`--needs` contract** (`§P1-1`): exit 0 = ready, exit 1 + missing steps on
  stdout for foundation and compat; `compat_ui.go` only prompts on exit 1;
  READMEs updated. Foundation's `card_setup` no longer exits the script under
  `set -e` when a profile is not installed yet.
- **HTTP trust** (`§P1-7`): release and profiles clients enforce a 10-hop
  redirect limit and re-validate every hop (`https`, `http` loopback only),
  including when a custom client is supplied; profiles `get()` also validates
  the initial URL. `findRelease` now refuses an explicit prerelease as well as
  a draft.
- **Rollback and atomicity** (`§8`): release binary replacement is staged,
  backs up existing binaries, refuses non-regular destinations, rolls back on
  a failed rename or failed `release.json` write; `EnsureIntegration`
  downloads and verifies every file before writing, writes each with its final
  mode atomically, and restores previous files on failure; `deployCard`
  restores upstream/meta/removed state if metadata writing fails, and
  `DeployCard` preserves the existing index revision; aggregate lock/unlock
  markers are written atomically and `Activate` rolls back on `writeRuntime`
  failure; `remove_all` and the foundation connection log write atomically.
- **Validation and ownership** (`§5`, `§6`): profile index validation rejects
  hidden/dot path segments and hidden integration files; `libraryIndexCmd`
  reuses the fetched index instead of double-fetching `index.json`; the
  foundation's `remove_device` no longer `rm -rf`s profile-owned card
  directories; `connected-interfaces.json` is written only atomically by the
  foundation (detection/reset) and `profiles.Remove` (prune removed IDs).
- **Deployment** (`§P1-5`, `§P1-6`): deployed `mosquito-mixbay-compat` and
  `mixbay-audio-foundation` are copied as-is and resolve the checkout at
  runtime through `mosquitomarchy-actions` / their own location;
  `mixbay-setup-ssl12` resolves `setup-douze.sh` at runtime too; the Hyprland
  control block is removed by a strict marker parser that leaves the file
  untouched on incomplete markers.
- **Tests**: Go tests cover the new paths (redirect rejection, prerelease
  refusal, transactional release rollback, hidden index paths, integration
  all-or-nothing, card rollback and revision, aggregate lock/runtime
  rollback, compat exit-code contract, config precedence); startup shell tests
  isolate `XDG_STATE_HOME`/`XDG_CONFIG_HOME`/`XDG_DATA_HOME`, and Go packages
  clear ambient XDG variables in `TestMain`.

Still open: the douze driver (deferred at the user's request — invalid
`mixOut` and its tests), hardware validation as listed in §11, and the
cross-language "interface plugged in" probe duplication between the shell
helpers and Go drivers, which remains structural rather than a behavioural
bug.
