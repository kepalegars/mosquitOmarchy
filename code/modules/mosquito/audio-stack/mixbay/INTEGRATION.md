# mosquitOmarchy integration — mosquitomixbay

Pattern followed: same setup as `audio-plugin-manager` (stable dispatcher +
Go binary on tui-kit + tagged Hyprland block). The module is **registered**
(`mixbay`: Setup › mosquito + menu entry + live mode patchbay slot,
default `PATCHBAY_APP=mixbay`). Without EVO hardware the bay runs in persistent
DEMO — real control still has to be validated on EVO 8 when the hardware is
there, but the integration no longer depends on it.

## 1. `mosquitomarchy-setup.sh` — MODULES + states

```bash
# MODULES+=( … )
"mixbay:mosquitomixbay — USB audio bay (EVO 8/4 full control, SSL 12 via douze, RME CC-mode cards via oscmix GTK/Qt, UGM192 ALSA level 1, beta interfaces + demo)"

# module_state(): add to the case
mixbay) st_mixbay ;;

# st_mixbay — binary + Hyprland rule. The kmod and the audio foundation are
# per interface: a clean install (no card configured) is "ok".
# This is the contract of setup-mosquitomixbay.sh --status, duplicated here because
# the orchestrator does not know the checkout path.
st_mixbay(){
  [[ -x "$BIN_DIR/mosquito-mixbay-tui" && -x "$BIN_DIR/mosquito-mixbay" ]] || { echo missing; return; }
  grep -qF "mosquito-mixbay-tui-setup" "$HOME/.config/hypr/hyprland.lua" 2>/dev/null \
    || { echo "partial:missing hyprland float rule"; return; }
  if jq -e '.devices | to_entries | any(.value.installed == true)' \
       "$HOME/.config/mosquitomixbay/foundation.json" >/dev/null 2>&1; then
    [[ -f "$HOME/.config/wireplumber/wireplumber.conf.d/50-mixbay-interfaces.conf" ]] \
      || { echo "partial:missing the audio foundation files"; return; }
  fi
  echo ok
}

# run_*: delegate to code/modules/mosquito/audio-stack/mixbay/setup-mosquitomixbay.sh -y
# module_of_path(): code/modules/mosquito/audio-stack/mixbay/*) echo mixbay ;;
```

Suggested category: audio (next to `audio` and `ableton-move-manager`).

## 2. mosquito live mode — guard + scene snapshot

Live-mode does not drive the mixer (the TUI scratchpad remains the stage tool),
it **protects** the take:

```bash
# in the pre-show hook (example): soft failure if the EVO drops out
if ! "$HOME/.local/bin/mosquito-mixbay-actions" status-json --device evo8 \
    | jq -e '.online' >/dev/null; then
  echo "live-mode: EVO 8 offline — check USB (writes are blocked)" >&2
fi

# scene snapshot (recallable):
mosquitomixbay_device=evo8 "$HOME/.local/bin/mosquito-mixbay-actions" save
# … after the show, back to the snapshot:
mosquitomixbay_device=evo8 "$HOME/.local/bin/mosquito-mixbay-actions" load
```

`save`/`load` are strict since v1.1: if the interface is absent, they fail
instead of writing the DEMO shadow. Add `--demo` only for a rehearsal that is
deliberately unplugged.

Since v1.3, native volume guarding is a separate module
(`audio-stack/levels-guard`: cloned Omarchy audio panel + `levels-guard` block
in `bindings.lua`). Mixbay alone only installs its own
shortcut. `ui.json` carries `allow_native_volume` (default true, that is
*free*; *hardware & UI exclusive* is opt-in), but the setting is only
actually blocking if `mosquito.levels-guard` is installed and enabled. A
Live Mode session with `LOCK_OUTPUT_VOLUME` (default) takes over and forces
exclusivity for the duration of the session. The
USB meter capture runs on a live EVO 8 as soon as an EVO tab is visible
(CONTROLS, MIXER or LEVELS), even if the window loses focus.

The `live-mode-watch` watchdog can poll `status-json | jq .online` and
raise a toast via the `mosquito.livemode` plugin if the interface drops out
mid-set (same pattern as the existing thermal guard).

## 3. Deliberately out of scope for v1

- RME TotalMix matrix: handled by `oscmix` (installed and launched from
  the card menu), not by Mixbay's ALSA driver.
- EVO 8 PipeWire profiles (6 channels, `analog-surround-51`): shipped by
  `50-mixbay-evo.conf` and the split watchdog (`--split on`).
- Automatic patchbay on plug-in: deliberately absent. Presets are
  saved/applied by hand (`patchbay-save` / `patchbay-apply`).
- Aggregates: explicit activation (`aggregate-activate`) only. The `pw-mon`
  guard only replays the links of an **already active** aggregate; it creates
  none on plug-in.
- Named scene `save`/`load` (`--scene NAME`): the JSON format allows it,
  the CLI does not expose it yet.
