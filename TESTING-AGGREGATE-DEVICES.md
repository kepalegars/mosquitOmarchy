# Test plan — Aggregate devices, drift correction & live-fence chain

**Exact purpose:** validate Mixbay's "Aggregate devices" feature
(aggregating interfaces + drift correction), **and its interactions** with
Live Mode, `pipewire-settings`, Levels Guard, the Mixbay/qpwgraph patchbay, the
audio foundation and USB hot-plug.

This plan complements `TESTING.md` (which remains the general checklist). It
covers only the following files:

- `code/modules/mosquito/audio-stack/mixbay/tui-go/aggregate/`
- `.../mixbay/tui-go/aggregate_ui.go`, `.../cli.go` (`aggregate-*`),
  `.../patchbay/graph.go` (guard `agg_*`)
- `.../mixbay/foundation/{audio-foundation.sh,mixbay-aggregate-guard}`
- `.../mixbay/setup-mosquitomixbay.sh`
- `.../live-mode/{live-mode,tui-go/settings.go,tui-go/model.go}`
- `.../pipewire/{pipewire-settings,omarchy-plugins/mosquito.pipewire/Panel.qml}`

Last revision: 2026-11-27. Tick the boxes as you go; note the date and the
machine in each section that requires hardware.

---

## 0. Prerequisites, backup and rollback

Hardware:

- at least **two USB audio interfaces** with different clocks (e.g. EVO 8
  + UGM192); a **word-clocked pair** if available for the "hardware sync"
  case;
- a microphone plugged into each interface for the input test;
- `qpwgraph` for the link removal test;
- `pw-cli`, `pw-dump`, `pw-mon`, `pw-metadata`, `jq` present (`command -v …`).

Before doing anything:

```bash
mkdir -p /tmp/opencode/aggregate-tests
cp -a "${XDG_CONFIG_HOME:-$HOME/.config}/mosquitomixbay" /tmp/opencode/aggregate-tests/mixbay-config.bak
cp -a "${XDG_CONFIG_HOME:-$HOME/.config}/live-mode" /tmp/opencode/aggregate-tests/live-mode.bak
cp -a "${XDG_CONFIG_HOME:-$HOME/.config}/pipewire/pipewire.conf.d" /tmp/opencode/aggregate-tests/pipewire-conf.bak
cp -a "${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user" /tmp/opencode/aggregate-tests/systemd-user.bak
```

Emergency exit commands (know these before you start):

```bash
mosquito-mixbay-actions aggregate-deactivate
systemctl --user stop mixbay-aggregate-guard.service mixbay-aggregate.service
live-mode off
systemctl --user restart pipewire pipewire-pulse wireplumber
```

An **active** aggregate cuts off all its member interfaces if you deactivate it
mid-session: never do that during a live test without warning.

---

## 1. Static checks (before touching the graph)

- [ ] `cd code/modules/mosquito/audio-stack/mixbay/tui-go && go test ./...`
      → all tests pass, including `aggregate/`, `patchbay/` and
      `TestAggregateRowIsProminent`.
- [ ] `cd ../live-mode/tui-go && go test ./...` → `TestAggregateLockRoundTrip`
      and `TestAggregateLockDefaultsOnAndRowNeedsMixbay` pass.
- [ ] `bash tests/mixbay-aggregate-test.sh` → a single
      `aggregate-repair` line in the fake backend log (`pw-mon` guard).
- [ ] `bash -n` on `setup-mosquitomixbay.sh`, `audio-foundation.sh`,
      `mixbay-aggregate-guard`, `live-mode`, `pipewire-settings`.
- [ ] `qmllint .../mosquito.pipewire/Panel.qml` → no errors.
- [ ] `mosquito-mixbay-actions aggregate-status-json` returns valid JSON
      with `"state": "inactive"` and `"locked": false` on a clean machine.
- [ ] `mosquito-mixbay-actions aggregate-list` returns `[]`.
- [ ] `mosquito-mixbay-actions --help` lists the `aggregate-*` actions.

---

## 2. Installation, services and uninstallation

- [ ] Run `./setup-mosquitomixbay.sh` (or `--update` depending on the module).
      Check that `~/.local/bin/mixbay-aggregate-guard` is executable.
- [ ] `systemctl --user status mixbay-aggregate.service
      mixbay-aggregate-guard.service` → both `enabled`; with no
      `active.json`, they are **inert** (`ConditionPathExists` not met),
      and the guard consumes no CPU.
- [ ] `journalctl --user -u mixbay-aggregate-guard -n 20` → no restart
      loop (`Restart=on-failure` must not be running continuously).
- [ ] `mixbay_status` still answers `ok` and does not report the aggregate
      as missing when none is configured.
- [ ] **Uninstallation**: with an active aggregate, run
      `./setup-mosquitomixbay.sh --uninstall`. Check: module unloaded
      (`pw-dump | grep agg_` empty), units removed, guard binary removed,
      and **no errors** related to the lock even if a live was active.
- [ ] Restore from the §0 backup and rerun the setup before
      continuing.

---

## 3. Creation and activation (first case, outputs only)

TUI procedure: `mosquito-mixbay` → **Devices → Aggregate devices**.

- [ ] The row is named exactly `Aggregate devices` (not "PipeWire
      patchbay") and is **not greyed out** when `pw-cli`/`pw-dump` exist.
- [ ] Simulate the absence of `pw-cli` (`PATH` without it): the row becomes
      greyed out with `(needs pw-cli and pw-dump)`, and `n` shows a toast instead
      of opening the picker. Restore the `PATH`.
- [ ] `n` → the picker lists the `Audio/Sink`s **and** the Mixbay virtual
      sinks (`evo8_main_output`, `ssl12.pb12`), but **no** `agg_*` and no
      `:monitor`.
- [ ] Tick two interfaces with `space` (`[x]` visible), `n`, enter
      `Studio Pair`, confirm. Check
      `~/.config/mosquitomixbay/aggregate/studio-pair.json`:
      - `name: "Studio Pair"`, `display_name`, `schema_version: 1`;
      - `outputs[].drift == true`, `quality == 4`;
      - `outputs[].profile`, `card`, `device` filled in when the graph
        exposes them (EVO);
      - `fingerprint` contains sorted `node|class|channels`.
- [ ] Expected refusals: empty name, name with `/`, name `agg_...`,
      same node ticked twice, unknown node. No file created.
- [ ] `aggregate-save studio --node <sink1> --node <sink2> --display Studio`
      produces the same result; a second `aggregate-save studio` without
      `--overwrite` fails.
- [ ] `a` (or `aggregate-activate studio`) → toast "choose the new output in
      the audio panel". Check in the graph:

      ```bash
      pw-dump | jq -r '.[] | select(.type=="PipeWire:Interface:Node") | .info.props["node.name"]' | grep '^agg_'
      ```

      → `agg_studio_pair` present, no raw ID stored in the preset.
- [ ] `aggregate-status-json` → `"state": "active"`, `"active": "Studio
      Pair"`, `"links_ok": true`, `"members"` non-empty, `"rate"` consistent with
      `pw-metadata -n settings 0`.
- [ ] The Omarchy audio panel lists `Studio` as an output. Select it,
      play a test tone (`pw-play` or DAW) and confirm **sound on both interfaces**.
- [ ] `pw-dump` shows the links from the `agg_studio_pair` sink to the two
      hardware sinks; the patchbay preset has not been modified.
- [ ] `a` again (or `aggregate-deactivate`) → `agg_*` node gone,
      `active.json` removed, `aggregate-status-json` back to `inactive`, and
      sound returns to the output selected before activation.

---

## 4. Persistence and graph restart

- [ ] Reactivate the aggregate, then `systemctl --user restart
      mixbay-aggregate.service`. The `agg_*` sink is recreated only once
      (no duplicate) and `aggregate-status-json` stays `active`.
- [ ] Restart PipeWire (`systemctl --user restart pipewire
      pipewire-pulse wireplumber`): the service reloads the recipe when the
      session restarts. If the stored module ID becomes invalid,
      `aggregate-status-json` must switch to `degraded`, never report `active`
      with a missing node.
- [ ] `pw-dump | grep -c 'agg_studio_pair'` stays stable after two
      successive restarts (no stacked modules).
- [ ] Unplug a member interface, restart the service: the recipe is refused
      cleanly (`interfaces changed`) and a readable message is shown;
      no partial wiring is created.

---

## 5. Input aggregation and feedback loops

- [ ] Create an aggregate with `--input-node <source1> --input-node <source2>`.
      Check `agg_<slug>_in` in `pw-dump`, with `media.class=Audio/Source`.
- [ ] Record from both microphones via the audio panel / `pw-record`:
      both voices arrive on the virtual source.
- [ ] Try to add `agg_studio_pair:monitor` as an input member:
      immediate refusal (`an aggregate cannot contain …`). Check that no
      link creates visible feedback in `qpwgraph`.
- [ ] Try to add another `agg_*` as a member: same refusal.
- [ ] Deactivate: sink **and** source `agg_*` disappear together.

---

## 6. Mixbay patchbay: `agg_*` guard

- [ ] With the aggregate active, save a raw-links preset
      (`patchbay-save studio-links`) then apply it with `--replace`.
- [ ] Check that the `agg_studio_pair → <hardware sink>` links are
      **still present** after `--replace`, and that
      `patchbay-status-json` still marks the preset `applies: true`.
- [ ] `patchbay-save` after activation must not include the `agg_*` links
      in its `fingerprint`. Compare the JSON before/after.
- [ ] If an `agg_*` link is removed by hand, `patchbay-apply --replace`
      must not "repair" it (that is not its job): this is the §7 test.

---

## 7. qpwgraph, `pw-mon` guard and repair

- [ ] Open `qpwgraph`, remove **a single** link starting from
      `agg_studio_pair`. `aggregate-status-json` must switch to
      `"links_ok": false`, `"state": "degraded"`, reason "a link was removed".
- [ ] Without doing anything else, the link must come back within **2–5 s** (guard
      `pw-mon`). Re-check `links_ok: true` and the absence of a lasting cut
      (sound resumes on its own).
- [ ] Stop the guard (`systemctl --user stop mixbay-aggregate-guard`),
      remove a link, run `mosquito-mixbay-actions aggregate-repair`:
      `{"added":1}`; the link returns; no non-aggregate link is touched.
- [ ] `p` in the TUI opens the confirmation and shows the same result.
- [ ] Deactivate the aggregate, remove hardware links with qpwgraph:
      the guard **must not reconnect anything** (no active aggregate = no
      effect, `aggregate-repair` is a no-op).
- [ ] `journalctl --user -u mixbay-aggregate-guard` shows no infinite
      repair loop when qpwgraph is open (2 s debounce).

---

## 8. Live Mode: lock chain

### 8.1 Setting and activation

- [ ] Live Manager → row `Lock aggregate devices during live mode: on`
      by default; `←/→` then Save writes `AGGREGATE_LOCK="no"` to
      `~/.config/live-mode/settings`; restarting the manager reads `off`.
- [ ] Simulate Mixbay absent (`PATH` without `mosquito-mixbay-actions`): the row
      is greyed out with `(needs mixbay)` and stays frozen on its value.
- [ ] With `AGGREGATE_LOCK=yes`, the activation screen shows
      `Aggregate devices locked` in addition to `Mixbay output volume locked`.
- [ ] `live-mode on` → `~/.config/mosquitomixbay/aggregate/lock` exists;
      `aggregate-status-json` shows `"locked": true`.
- [ ] The following actions are **refused** (UI and CLI) with the message
      "locked by Live Mode": `aggregate-save`, `aggregate-activate`,
      `aggregate-deactivate`, `aggregate-delete`, `p` (manual repair).
      No file or module is modified.
- [ ] The recipe active before the live stays active during the live.

### 8.2 Session unlock and exit

- [ ] `A` on the Aggregate screen → confirmation →
      `~/.config/mosquitomixbay/aggregate/unlocked` created; the row becomes
      selectable again, the actions succeed.
- [ ] `A` again → immediate re-lock (the `unlocked` file
      disappears), without touching `lock`.
- [ ] modify the recipe while unlocked (e.g. activate another
      recipe), then `live-mode off`:
  - [ ] `lock` **and** `unlocked` are removed;
  - [ ] the modified recipe **stays** active (no auto-restore);
  - [ ] the log shows "aggregate devices unfrozen".
- [ ] Crash a session (`kill -9` the live-mode process) then
      `live-mode off`: the lock is still cleaned up (`is_active`
      path "already off").
- [ ] `AGGREGATE_LOCK=no`: `live-mode on` creates no lock; the actions
      remain possible during the live (expected behaviour, but a risk
      accepted by the user).

### 8.3 Patchbay during live

- [ ] With an active aggregate, `live-mode on` indeed opens mixbay + qpwgraph
      in the scratchpad; after opening, `repair_aggregate` has run
      (`aggregate-status-json` → `links_ok: true`).
- [ ] Remove a link during the live: the guard restores it **despite the
      lock** (the lock protects recipe creation/deletion, not the
      repair of an already active recipe). Document it as such.

---

## 9. `pipewire-settings` and related panel

- [ ] With an aggregate active **outside live**, `pipewire-settings show` returns
      `"aggregate_active": true`, `"aggregate_locked": true`, and
      `"aggregate": "Studio Pair"`.
- [ ] The panel shows both values greyed out and the caption
      `Locked by aggregate Studio Pair · L unlock`; Force/Remember are
      hidden.
- [ ] `L` → confirmation with the text about member drift →
      "Unlock" restores the arrows; `L` re-locks without confirmation.
- [ ] As long as the lock is in place, `pipewire-settings set-rate 96000` fails
      with "an aggregate device is active — unlock it first", even when called
      from a terminal (the backend, not just the QML).
- [ ] After unlocking with `L`, `set-rate` succeeds; all members
      follow the new rate or the `degraded` state is visible (no silent
      silence).
- [ ] `live-on` / `live-off` remain functional with an active aggregate:
      no blocking, values forced then restored normally.
- [ ] Without an aggregate, the historical behaviour (live + Move only)
      is unchanged.

---

## 10. Audio foundation, default interface and Levels Guard

- [ ] Choose a physical interface as default
      (`mixbay-audio-foundation --set-default evo8`), activate the aggregate,
      then `systemctl --user restart mixbay-audio-defaults.service`.
      The default sink **stays** `agg_studio_pair` (the script sees
      `active.json` and exits immediately).
- [ ] Deactivate the aggregate, restart the defaults service: the physical
      interface becomes the default sink again.
- [ ] Without Levels Guard installed, create and activate an aggregate: no
      row is greyed out because of a missing guard (only the native
      volume row stays frozen on *free*, historical behaviour).
- [ ] With Levels Guard installed and the aggregate selected, the volume
      keys drive the aggregate's **software volume** (normal OSD) and
      not the member interfaces' hardware. In live with
      `LOCK_OUTPUT_VOLUME=yes`, the member interfaces remain locked
      (Levels Guard behaviour unchanged).
- [ ] Check that no global `clock.name`, `priority.driver` or
      `default.clock.rate` has been written by the aggregate
      (`pw-metadata -n settings 0` identical before/after, aside from an
      explicit user action in pipewire-settings).

---

## 11. Hot-plug, node renaming and drift

- [ ] **Hot-unplug of a member during playback**: the sound of the other
      members continues; `aggregate-status-json` switches to `degraded`
      with consistent `missing`/`links_ok`; no panic, no crash of the
      TUI or the guard.
- [ ] Plug the interface back in: the aggregate **does not reactivate on its own**
      (intended behaviour). `a` (deactivate then reactivate) restores it;
      check that the multi-key picker finds the interface again despite a
      possible change of name suffix.
- [ ] Change an interface's ALSA profile (e.g. `--split on|off` EVO 4 or
      `wpctl set-profile`) to modify `device.profile.name` /
      `node.name`: the saved recipe is refused at apply with
      "interfaces changed"; after re-saving, activation works.
- [ ] **Two unsynchronised USB interfaces**: play a tone for 10 min,
      check for absence of clicks and audible drift; note the rate and
      `resampling N/N` shown in the UI.
- [ ] **Word-clocked pair** (if available): set `"drift": false`
      in the recipe JSON for the members that share
      `clock.name`, activate, check that the stream stays stable and that
      the UI does not show "resampling" for those members.
- [ ] Never conclude bit-perfect when resampling is active.

---

## 12. Negative cases and known limitations

- [ ] Two active aggregates: the second `aggregate-activate` is refused
      ("an aggregate is already active"), no orphan module.
- [ ] Corrupted preset JSON: `aggregate-status-json` and `aggregate-list`
      return a readable error, not a crash; the TUI shows
      "Error: …" and remains usable.
- [ ] `active.json` pointing to a deleted recipe: `degraded` state with
      reason, `aggregate-deactivate` still cleans up the modules.
- [ ] Stale module IDs in `$XDG_RUNTIME_DIR/mixbay-aggregate.json`
      after a PipeWire restart: `unload-module` on an invalid ID
      does not block deactivation.
- [ ] `pw-mon` absent: the guard exits cleanly (exit 0), no restart
      loop; the aggregate remains activatable and manual `aggregate-repair`
      works.
- [ ] No ppm/xruns measurement is promised by the UI: if it shows any,
      that is a regression to fix.
- [ ] `aggregate-repair` with no active aggregate → `{"added":0}`, no effect.

---

## 13. Sign-off

- [ ] Sections 1–12 executed, date + machine noted.
- [ ] `journalctl --user -u mixbay-aggregate -u mixbay-aggregate-guard`
      with no persistent errors.
- [ ] No residual `agg_*` after the last `aggregate-deactivate`.
- [ ] §0 backup restored **only** if the test was supposed to leave
      the machine in its original state; otherwise document the final state
      (recipes created, Live Mode settings modified).
