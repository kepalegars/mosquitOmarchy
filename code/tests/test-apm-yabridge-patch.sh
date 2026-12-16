#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

export HOME="$TMP/home"
mkdir -p "$HOME"
export YABRIDGE_PATCH_DIR="$TMP/patches"
export YABRIDGE_STATE="$TMP/yabridge-driver.json"
mkdir -p "$YABRIDGE_PATCH_DIR"

# shellcheck source=/dev/null
source "$ROOT/code/modules/mosquito/audio-stack/apm/lib-audio-plugin-manager-core.sh"

[[ $(yabridge_patch_id) == none ]] || { echo "fail: no patch dir should hash to none" >&2; exit 1; }

printf 'diff --git a/f b/f\n' > "$YABRIDGE_PATCH_DIR/1.patch"
id1="$(yabridge_patch_id)"
[[ $id1 != none ]] || { echo "fail: patch id still none" >&2; exit 1; }
printf 'index 1..2\n' >> "$YABRIDGE_PATCH_DIR/1.patch"
id2="$(yabridge_patch_id)"
[[ $id1 != "$id2" ]] || { echo "fail: patch id ignored the change" >&2; exit 1; }

yabridge_write_state deadbeef
[[ $(jq -r '.patch' "$YABRIDGE_STATE") == "$id2" ]] || { echo "fail: state did not record patch id" >&2; exit 1; }
[[ $(yabridge_patch_state) == "$id2" ]] || { echo "fail: state patch id not read back" >&2; exit 1; }

# A patch that applies is applied; one that doesn't is skipped, not fatal.
git init -q "$TMP/src"
git -C "$TMP/src" config user.email test@example.com
git -C "$TMP/src" config user.name test
printf 'one\n' > "$TMP/src/file.txt"
git -C "$TMP/src" add file.txt
git -C "$TMP/src" commit -qm init
cat > "$TMP/patches/fix.patch" <<'EOF'
diff --git a/file.txt b/file.txt
index 5626abf..f719efd 100644
--- a/file.txt
+++ b/file.txt
@@ -1 +1 @@
-one
+two
EOF
printf 'this is not a patch\n' > "$TMP/patches/broken.patch"
YABRIDGE_SRC="$TMP/src" yabridge_apply_patches >/dev/null 2>&1 || {
  echo "fail: apply_patches returned non-zero on a broken patch" >&2; exit 1; }
grep -qx two "$TMP/src/file.txt" || { echo "fail: valid patch not applied" >&2; exit 1; }

echo "ok: yabridge local patches are hashed, recorded and applied"
