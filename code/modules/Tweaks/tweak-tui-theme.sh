#!/bin/bash

echo "=== Fix TUI theme ==="

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
[[ -f "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../../lib/go-build-env.bash" ]] && source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../../lib/go-build-env.bash"  # contained Go caches (no ~/go)
REPO_ROOT="$(cd "$SCRIPT_DIR/../../.." && pwd)"
BIN_DIR="$HOME/.local/bin"

if command -v omarchy >/dev/null 2>&1 && omarchy theme refresh >/dev/null 2>&1; then
  echo "Omarchy palette regenerated."
else
  echo "omarchy unavailable — palette left as is (the TUIs still re-read the current one)."
fi

rebuild_tui() { # src_dir, bin_name
  local src_dir="$1" bin_name="$2"
  if [[ ! -d "$src_dir" ]]; then
    echo "Sources not found ($src_dir) — $bin_name not rebuilt."
    return 0
  fi
  if ! command -v go >/dev/null 2>&1; then
    echo "go unavailable — $bin_name not rebuilt."
    return 0
  fi
  local tmp_out
  tmp_out="$(mktemp "$BIN_DIR/.$bin_name.XXXXXX")"
  if ! (cd "$src_dir" && go build -o "$tmp_out" .); then
    rm -f "$tmp_out"
    echo "Build failed — $bin_name left as is."
    return 0
  fi
  chmod +x "$tmp_out"
  mv -f "$tmp_out" "$BIN_DIR/$bin_name"
  echo "$bin_name rebuilt and redeployed ($BIN_DIR/$bin_name)."
}

mkdir -p "$BIN_DIR"
rebuild_tui "$REPO_ROOT/code/modules/mosquito/audio-stack/apm/tui-go" mosquito-audio-plugin-manager-tui
rebuild_tui "$REPO_ROOT/code/modules/mosquito/move-manager/tui-go" mosquito-move-manager-tui

echo "TUI theme synced with the current Omarchy theme (restart the menu if already open)."