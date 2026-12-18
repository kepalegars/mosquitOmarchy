#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
APM="$ROOT/code/modules/mosquito/audio-stack/apm"
ACTIONS="$APM/mosquito-audio-plugin-manager-actions"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

# 1. Core parts deploy (relative sourcing) and XDG state / actions paths.
(
  export HOME="$TMP/deploy-home" XDG_STATE_HOME="$TMP/deploy-state"
  unset VST_STATE_DIR APM_WINE_PREFIX MOSQUITOMARCHY_VST_PREFIX
  mkdir -p "$HOME" "$TMP/deploy"
  for f in "$APM"/apm-paths.bash "$APM"/lib-audio-plugin-manager-core.sh "$APM"/lib-audio-plugin-manager-*.sh; do
    cp "$f" "$TMP/deploy/"
  done
  # shellcheck source=/dev/null
  source "$TMP/deploy/lib-audio-plugin-manager-core.sh"
  [[ "$(apm_state_dir)" == "$TMP/deploy-state/audio-plugin-manager" ]]
  state_init
  [[ "$STATE_FILE" == "$TMP/deploy-state/audio-plugin-manager/audio-plugin-manager-state.json" ]]
  [[ -f $STATE_FILE ]]
)

(
  export HOME="$TMP/actions-home" XDG_STATE_HOME="$TMP/actions-state" XDG_CONFIG_HOME="$TMP/actions-cfg"
  unset VST_STATE_DIR APM_WINE_PREFIX MOSQUITOMARCHY_VST_PREFIX
  mkdir -p "$HOME" "$XDG_CONFIG_HOME"
  got="$(env -u VST_STATE_DIR -u APM_WINE_PREFIX -u MOSQUITOMARCHY_VST_PREFIX \
    HOME="$HOME" XDG_STATE_HOME="$XDG_STATE_HOME" XDG_CONFIG_HOME="$XDG_CONFIG_HOME" \
    bash "$ACTIONS" state-path)"
  [[ "$got" == "$TMP/actions-state/audio-plugin-manager/audio-plugin-manager-state.json" ]]
  [[ -f $got ]]

  got="$(env HOME="$HOME" VST_STATE_DIR="$TMP/actions-vst-state" XDG_CONFIG_HOME="$XDG_CONFIG_HOME" \
    bash "$ACTIONS" state-path)"
  [[ "$got" == "$TMP/actions-vst-state/audio-plugin-manager-state.json" ]]
  [[ -f $got ]]

  dirs="$(env HOME="$HOME" XDG_STATE_HOME="$XDG_STATE_HOME" XDG_CONFIG_HOME="$XDG_CONFIG_HOME" \
    APM_WINE_PREFIX="$TMP/custom-prefix" \
    bash "$ACTIONS" plugin-dirs)"
  grep -qxF "vst3"$'\t'"$TMP/custom-prefix/drive_c/Program Files/Common Files/VST3" <<<"$dirs"
  grep -qxF "lv2"$'\t'"$HOME/.lv2" <<<"$dirs"
  [[ $(wc -l <<<"$dirs") == 7 ]]

  [[ "$(env HOME="$HOME" XDG_STATE_HOME="$XDG_STATE_HOME" XDG_CONFIG_HOME="$XDG_CONFIG_HOME" \
    bash "$ACTIONS" installed-plugin-count)" == 0 ]]
  jq '.plugins["Test/One"] = {prefix:"/x",files:["/x/One.vst3"]}' \
    "$TMP/actions-state/audio-plugin-manager/audio-plugin-manager-state.json" > "$TMP/actions-state/audio-plugin-manager/tmp.json"
  mv "$TMP/actions-state/audio-plugin-manager/tmp.json" \
    "$TMP/actions-state/audio-plugin-manager/audio-plugin-manager-state.json"
  [[ "$(env HOME="$HOME" XDG_STATE_HOME="$XDG_STATE_HOME" XDG_CONFIG_HOME="$XDG_CONFIG_HOME" \
    bash "$ACTIONS" installed-plugin-count)" == 1 ]]
)

# 2. One-time migration from the old repo-checkout state store.
(
  export HOME="$TMP/mig-home" XDG_STATE_HOME="$TMP/mig-state" XDG_CONFIG_HOME="$TMP/mig-cfg"
  unset VST_STATE_DIR APM_WINE_PREFIX MOSQUITOMARCHY_VST_PREFIX
  legacy="$HOME/mosquitOmarchy/code/modules/mosquito/audio-stack/apm"
  mkdir -p "$legacy" "$XDG_CONFIG_HOME"
  machine="$(cat /etc/machine-id 2>/dev/null || hostname)"
  jq -n --arg m "$machine" '{machine:$m,plugins:{"Legacy/Plug":{prefix:"/x",files:["/x/Plug.vst3"]}},history:[]}' \
    > "$legacy/audio-plugin-manager-state.json"
  printf '{"commit":"abc"}\n' > "$legacy/yabridge-driver.json"
  printf 'build log\n' > "$legacy/yabridge-build.log"
  env -u VST_STATE_DIR -u APM_WINE_PREFIX -u MOSQUITOMARCHY_VST_PREFIX \
    HOME="$HOME" XDG_STATE_HOME="$XDG_STATE_HOME" XDG_CONFIG_HOME="$XDG_CONFIG_HOME" \
    bash "$ACTIONS" state-path >/dev/null
  new="$XDG_STATE_HOME/audio-plugin-manager/audio-plugin-manager-state.json"
  jq -e '.plugins["Legacy/Plug"]' "$new" >/dev/null || {
    echo "fail: legacy state not migrated" >&2; exit 1; }
  [[ ! -e "$legacy/audio-plugin-manager-state.json" ]]
  jq -e '.commit == "abc"' "$XDG_STATE_HOME/audio-plugin-manager/yabridge-driver.json" >/dev/null
  [[ ! -e "$legacy/yabridge-driver.json" ]]
  [[ -f "$XDG_STATE_HOME/audio-plugin-manager/yabridge-build.log" ]]
  [[ ! -e "$legacy/yabridge-build.log" ]]
)

# 3. Concurrent state mutations do not lose updates (flock).
(
  export HOME="$TMP/lock-home" XDG_STATE_HOME="$TMP/lock-state" XDG_CONFIG_HOME="$TMP/lock-cfg"
  export VST_STATE_DIR="$TMP/lock-apm-state"
  unset APM_WINE_PREFIX MOSQUITOMARCHY_VST_PREFIX
  mkdir -p "$HOME" "$XDG_CONFIG_HOME"
  env HOME="$HOME" XDG_STATE_HOME="$XDG_STATE_HOME" XDG_CONFIG_HOME="$XDG_CONFIG_HOME" \
    VST_STATE_DIR="$VST_STATE_DIR" bash "$ACTIONS" state-path >/dev/null
  pids=()
  for w in 1 2; do
    (
      export HOME="$TMP/lock-home" XDG_STATE_HOME="$TMP/lock-state" XDG_CONFIG_HOME="$TMP/lock-cfg"
      export VST_STATE_DIR="$TMP/lock-apm-state"
      unset APM_WINE_PREFIX MOSQUITOMARCHY_VST_PREFIX
      # shellcheck source=/dev/null
      source "$APM/lib-audio-plugin-manager-core.sh"
      for i in $(seq 1 15); do
        state_register_install "K${w}_${i}" "$HOME/.wine-vst" "$HOME/P${w}_${i}.vst3"
      done
    ) &
    pids+=("$!")
  done
  for pid in "${pids[@]}"; do wait "$pid"; done
  count="$(jq '.plugins | length' "$VST_STATE_DIR/audio-plugin-manager-state.json")"
  [[ $count == 30 ]] || {
    echo "fail: concurrent state writes lost updates ($count/30)" >&2; exit 1; }
)

# 4. The vendor uninstaller runs with the owning WINEPREFIX and apm_wine runtime.
(
  export HOME="$TMP/unins-home" XDG_CONFIG_HOME="$TMP/unins-cfg" XDG_CACHE_HOME="$TMP/unins-cache"
  export XDG_STATE_HOME="$TMP/unins-state" XDG_DATA_HOME="$TMP/unins-data"
  export VST_STATE_DIR="$TMP/unins-apm-state" FAKE_UNINS_LOG="$TMP/unins-wine.log"
  export APM_WINE_PREFIX="$HOME/.wine-alt"
  unset MOSQUITOMARCHY_VST_PREFIX
  mkdir -p "$HOME/.local/opt/wine-d2d1-nspa-1.0/bin" "$HOME/.cache" \
    "$XDG_CONFIG_HOME" "$XDG_DATA_HOME/applications" "$APM_WINE_PREFIX/drive_c/Program Files/Common Files/VST3/Vendor" "$TMP/unins-bin"
  vendor="$APM_WINE_PREFIX/drive_c/Program Files/Common Files/VST3/Vendor"
  printf 'plugin\n' > "$vendor/Plug.vst3"
  printf 'uninstaller\n' > "$vendor/unins000.exe"
  cat > "$HOME/.local/opt/wine-d2d1-nspa-1.0/bin/wine" <<'EOF'
#!/bin/sh
printf 'nspa WINEPREFIX=%s args=%s\n' "$WINEPREFIX" "$*" >> "$FAKE_UNINS_LOG"
EOF
  cat > "$TMP/unins-bin/wine" <<'EOF'
#!/bin/sh
printf 'system WINEPREFIX=%s args=%s\n' "$WINEPREFIX" "$*" >> "$FAKE_UNINS_LOG"
EOF
  printf '#!/bin/sh\nexit 0\n' > "$TMP/unins-bin/yabridgectl"
  printf '#!/bin/sh\nexit 0\n' > "$TMP/unins-bin/wineserver"
  printf '#!/bin/sh\nexit 1\n' > "$TMP/unins-bin/git"
  printf '#!/bin/sh\nexit 1\n' > "$TMP/unins-bin/hyprctl"
  chmod +x "$HOME/.local/opt/wine-d2d1-nspa-1.0/bin/wine" "$TMP/unins-bin/"*
  PATH="$TMP/unins-bin:$PATH" bash "$ACTIONS" uninstall-batch "vst:vst3:$vendor/Plug.vst3" >/dev/null
  grep -qF "nspa WINEPREFIX=$APM_WINE_PREFIX args=$vendor/unins000.exe /VERYSILENT /NORESTART" "$FAKE_UNINS_LOG" || {
    echo "fail: uninstaller did not run in the owning prefix with apm_wine" >&2; cat "$FAKE_UNINS_LOG" >&2; exit 1; }
  ! grep -q '^system ' "$FAKE_UNINS_LOG" || {
    echo "fail: system wine used instead of apm_wine" >&2; cat "$FAKE_UNINS_LOG" >&2; exit 1; }
  [[ ! -e "$vendor/Plug.vst3" ]]
  [[ -n "$(find "$HOME/.cache/audio-plugin-manager-quarantine" -mindepth 1 -maxdepth 1 2>/dev/null)" ]]
)

# 5. Partial vendor-name homonyms keep unrelated files and state keys.
(
  export HOME="$TMP/hom-home" XDG_CONFIG_HOME="$TMP/hom-cfg" XDG_CACHE_HOME="$TMP/hom-cache"
  export XDG_STATE_HOME="$TMP/hom-state" XDG_DATA_HOME="$TMP/hom-data"
  export VST_STATE_DIR="$TMP/hom-apm-state" APM_WINE_PREFIX="$HOME/.wine-vst"
  unset MOSQUITOMARCHY_VST_PREFIX
  mkdir -p "$HOME" "$XDG_CONFIG_HOME" "$XDG_DATA_HOME/applications" "$APM_WINE_PREFIX/drive_c/Program Files/Common Files/VST3"
  bash "$ACTIONS" state-path >/dev/null
  state="$VST_STATE_DIR/audio-plugin-manager-state.json"
  vst3="$APM_WINE_PREFIX/drive_c/Program Files/Common Files/VST3"

  artdir="$vst3/Art"; arturia="$vst3/Arturia"
  mkdir -p "$artdir" "$arturia"
  printf 'art\n' > "$artdir/Art.vst3"
  printf 'arturia\n' > "$arturia/Arturia.vst3"
  jq --arg p "$APM_WINE_PREFIX" \
    '.plugins["Art/Art"]={prefix:$p,files:[$p+"/drive_c/Program Files/Common Files/VST3/Art/Art.vst3"]}
     | .plugins["Arturia/Arturia"]={prefix:$p,files:[$p+"/drive_c/Program Files/Common Files/VST3/Arturia/Arturia.vst3"]}' \
    "$state" > "$state.tmp" && mv "$state.tmp" "$state"
  PATH="$TMP/unins-bin:$PATH" bash "$ACTIONS" uninstall-batch "win:$artdir" >/dev/null
  [[ ! -e "$artdir/Art.vst3" ]]
  [[ -e "$arturia/Arturia.vst3" ]] || { echo "fail: partial vendor homonym file removed" >&2; exit 1; }
  jq -e '.plugins["Arturia/Arturia"] and (.plugins["Art/Art"] | not)' "$state" >/dev/null || {
    echo "fail: partial vendor homonym state key removed" >&2; exit 1; }

  mkdir -p "$vst3/VendorA" "$vst3/VendorB"
  printf 'a\n' > "$vst3/VendorA/Shared.vst3"
  printf 'b\n' > "$vst3/VendorB/Shared.vst3"
  jq --arg p "$APM_WINE_PREFIX" \
    '.plugins["VendorA/Shared"]={prefix:$p,files:[$p+"/drive_c/Program Files/Common Files/VST3/VendorA/Shared.vst3"]}
     | .plugins["VendorB/Shared"]={prefix:$p,files:[$p+"/drive_c/Program Files/Common Files/VST3/VendorB/Shared.vst3"]}' \
    "$state" > "$state.tmp" && mv "$state.tmp" "$state"
  PATH="$TMP/unins-bin:$PATH" bash "$ACTIONS" uninstall-batch "vst:vst3:$vst3/VendorA/Shared.vst3" >/dev/null
  [[ ! -e "$vst3/VendorA/Shared.vst3" ]]
  [[ -e "$vst3/VendorB/Shared.vst3" ]] || { echo "fail: same-basename plugin in another vendor removed" >&2; exit 1; }
  jq -e '.plugins["VendorB/Shared"] and (.plugins["VendorA/Shared"] | not)' "$state" >/dev/null || {
    echo "fail: same-basename state key in another vendor removed" >&2; exit 1; }
)

# 6. An installer that rewrites an existing plugin file is detected as an upgrade.
(
  export HOME="$TMP/up-home" XDG_CONFIG_HOME="$TMP/up-cfg" XDG_CACHE_HOME="$TMP/up-cache"
  export XDG_STATE_HOME="$TMP/up-state" XDG_DATA_HOME="$TMP/up-data"
  export VST_STATE_DIR="$TMP/up-apm-state" FAKE_WINE_LOG="$TMP/up-wine.log" YABRIDGECTL_LOG="$TMP/up-yabridge.log"
  unset APM_WINE_PREFIX MOSQUITOMARCHY_VST_PREFIX
  mkdir -p "$HOME" "$XDG_CONFIG_HOME" "$XDG_DATA_HOME/applications" "$TMP/up-bin"
  prefix="$HOME/.wine-vst"
  plugin="$prefix/drive_c/Program Files/Common Files/VST3/Hidden/Rebuilt.vst3"
  mkdir -p "$(dirname "$plugin")"
  printf 'old build\n' > "$plugin"
  cat > "$TMP/up-bin/wine" <<'EOF'
#!/bin/sh
printf 'wine %s\n' "$*" >> "$FAKE_WINE_LOG"
p="$WINEPREFIX/drive_c/Program Files/Common Files/VST3/Hidden/Rebuilt.vst3"
printf 'new upgraded build\n' > "$p"
EOF
  printf '#!/bin/sh\nexit 0\n' > "$TMP/up-bin/yabridgectl"
  printf '#!/bin/sh\nexit 0\n' > "$TMP/up-bin/wineserver"
  printf '#!/bin/sh\nexit 1\n' > "$TMP/up-bin/hyprctl"
  chmod +x "$TMP/up-bin/"*
  printf 'installer\n' > "$TMP/up-installer.exe"
  out="$(PATH="$TMP/up-bin:$PATH" bash "$ACTIONS" install "$TMP/up-installer.exe" "$prefix" 2>&1)" || {
    echo "fail: upgrade install failed" >&2; printf '%s\n' "$out" >&2; exit 1; }
  grep -qF 'updated: Rebuilt.vst3' <<<"$out" || {
    echo "fail: rewritten file not reported as upgrade: $out" >&2; exit 1; }
  jq -e --arg f "$plugin" '.plugins["Hidden/Rebuilt"].files | index($f) != null' \
    "$VST_STATE_DIR/audio-plugin-manager-state.json" >/dev/null || {
    echo "fail: upgraded plugin not tracked" >&2; exit 1; }
)

# 7. Snapshot retention keeps the newest N per prefix, independently per prefix.
(
  export HOME="$TMP/prune-home" XDG_CONFIG_HOME="$TMP/prune-cfg" XDG_STATE_HOME="$TMP/prune-state"
  export APM_PREFIX_BACKUP_DIR="$TMP/prune-backups" BACKUP_KEEP=2
  unset VST_STATE_DIR APM_WINE_PREFIX MOSQUITOMARCHY_VST_PREFIX
  mkdir -p "$HOME" "$XDG_CONFIG_HOME" "$APM_PREFIX_BACKUP_DIR"
  # shellcheck source=/dev/null
  source "$APM/lib-audio-plugin-manager-core.sh"
  mk_snap() {
    local name="$1" prefix="$2" label="$3"
    printf 'x' > "$APM_PREFIX_BACKUP_DIR/$name.tar.zst"
    jq -nc --arg prefix "$prefix" --arg label "$label" \
      '{prefix:$prefix,label:$label,entries:[]}' > "$APM_PREFIX_BACKUP_DIR/$name.json"
  }
  for n in 1 2 3 4; do
    mk_snap ".wine-a-2026010$n-000000-a$n" "$HOME/.wine-a" "a$n"
  done
  for n in 1 2; do
    mk_snap ".wine-b-2026010$n-000000-b$n" "$HOME/.wine-b" "b$n"
  done
  prefix_backup_prune "$APM_PREFIX_BACKUP_DIR/.wine-a-20260104-000000-a4.tar.zst" >/dev/null 2>&1
  [[ $(find "$APM_PREFIX_BACKUP_DIR" -maxdepth 1 -name '.wine-a-*.tar.zst' | wc -l) == 2 ]] || {
    echo "fail: per-prefix retention kept the wrong count for .wine-a" >&2; exit 1; }
  [[ -f "$APM_PREFIX_BACKUP_DIR/.wine-a-20260104-000000-a4.tar.zst" ]]
  [[ -f "$APM_PREFIX_BACKUP_DIR/.wine-a-20260103-000000-a3.tar.zst" ]]
  [[ $(find "$APM_PREFIX_BACKUP_DIR" -maxdepth 1 -name '.wine-b-*.tar.zst' | wc -l) == 2 ]] || {
    echo "fail: pruning .wine-a touched .wine-b retention" >&2; exit 1; }
)

echo 'ok: core parts, XDG state, migration, locking, uninstaller prefix, exact matching, upgrade detection and retention hold'
