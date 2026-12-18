#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
APM="$ROOT/code/modules/mosquito/audio-stack/apm"
ACTIONS="$APM/mosquito-audio-plugin-manager-actions"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

# --plugin-meta is grafted into the existing TUI binary (no extra binary).
(cd "$APM/tui-go" && go build -o "$TMP/mosquito-audio-plugin-manager-tui" .)

export HOME="$TMP/home" VST_STATE_DIR="$TMP/state"
unset XDG_CONFIG_HOME XDG_DATA_HOME XDG_CACHE_HOME XDG_STATE_HOME APM_TUI_BIN
mkdir -p "$HOME/.local/state/audio-plugin-manager" "$HOME/.config" "$VST_STATE_DIR"
export APM_TUI_BIN="$TMP/mosquito-audio-plugin-manager-tui"

python3 - "$TMP" <<'PY'
import os, struct, sys
tmp = sys.argv[1]

def u16z(s):
    return s.encode('utf-16le') + b'\0\0'

def pack(wval, wtype, key, val, children=()):
    b = bytearray(6)
    struct.pack_into('<HH', b, 2, wval, wtype)
    b += u16z(key)
    while len(b) % 4:
        b.append(0)
    b += val
    while len(b) % 4:
        b.append(0)
    for i, ch in enumerate(children):
        if i:
            while len(b) % 4:
                b.append(0)
        b += ch
    struct.pack_into('<H', b, 0, len(b))
    return bytes(b)

def entry(key, val):
    return pack(len(val.encode('utf-16le')) // 2, 1, key, val.encode('utf-16le'))

def pe(company, version):
    table = pack(0, 1, '040904b0', b'', [entry('CompanyName', company), entry('ProductVersion', version)])
    sfi = pack(0, 1, 'StringFileInfo', b'', [table])
    ver = pack(52, 0, 'VS_VERSION_INFO', b'\0' * 52, [sfi])
    raw_off, res_rva, pe_off, opt_size, data_off = 0x400, 0x1000, 0x40, 240, 88
    res = bytearray(data_off + len(ver))
    struct.pack_into('<HH', res, 12, 0, 1)
    struct.pack_into('<II', res, 16, 16, 0x80000000 | 24)
    struct.pack_into('<HH', res, 24 + 12, 0, 1)
    struct.pack_into('<II', res, 24 + 16, 1, 0x80000000 | 48)
    struct.pack_into('<HH', res, 48 + 12, 0, 1)
    struct.pack_into('<II', res, 48 + 16, 0x409, 72)
    struct.pack_into('<II', res, 72, res_rva + data_off, len(ver))
    res[data_off:] = ver
    b = bytearray(raw_off + len(res))
    b[0:2] = b'MZ'
    struct.pack_into('<I', b, 0x3c, pe_off)
    b[pe_off:pe_off + 4] = b'PE\0\0'
    coff = pe_off + 4
    struct.pack_into('<HH', b, coff, 0x8664, 1)
    struct.pack_into('<H', b, coff + 16, opt_size)
    opt = coff + 20
    struct.pack_into('<H', b, opt, 0x20b)
    struct.pack_into('<II', b, opt + 112 + 16, res_rva, len(res))
    sec = opt + opt_size
    b[sec:sec + 5] = b'.rsrc'
    struct.pack_into('<IIII', b, sec + 8, len(res), res_rva, len(res), raw_off)
    b[raw_off:] = res
    return bytes(b)

def write(path, data):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, 'wb') as f:
        f.write(data)

write(os.path.join(tmp, 'loose', 'Serum 2.dll'), pe('Xfer Records', '2.0.5'))
write(os.path.join(tmp, 'pace', 'Serum 2.dll'), pe('PACE Anti-Piracy', '9.9.9'))
write(os.path.join(tmp, 'Bundle.vst3', 'Contents', 'x86_64-win', 'Bundle.vst3'), pe('Bundle Co', '7.8.9'))
mi = os.path.join(tmp, 'Native.vst3', 'Contents', 'Resources', 'moduleinfo.json')
os.makedirs(os.path.dirname(mi), exist_ok=True)
with open(mi, 'w') as f:
    f.write('{\n  "Version": "1.2.3",\n  "Factory Info": { "Vendor": "Bar Co", },\n  "Classes": [ { "Name": "Native", } ],\n}\n')
PY

detail_text() {
  "$ACTIONS" plugin-detail "$1" | jq -r '.text'
}

# Loose DLL: PE VERSIONINFO + size + mtime.
text="$(detail_text "vst:vst2:$TMP/loose/Serum 2.dll")"
grep -qF 'Version: 2.0.5' <<<"$text" || { echo "fail: loose dll version: $text" >&2; exit 1; }
grep -qF 'Vendor: Xfer Records' <<<"$text" || { echo "fail: loose dll vendor: $text" >&2; exit 1; }
grep -qE '^Size: [0-9]' <<<"$text" || { echo "fail: loose dll size: $text" >&2; exit 1; }
grep -qE '^Modified: [0-9]{4}-[0-9]{2}-[0-9]{2} ' <<<"$text" || { echo "fail: loose dll mtime: $text" >&2; exit 1; }
grep -qF 'Wine host crashes: 0' <<<"$text" || { echo "fail: loose dll crashes: $text" >&2; exit 1; }

# Windows VST3 bundle: Contents/x86_64-win binary.
text="$(detail_text "native:$TMP/Bundle.vst3")"
grep -qF 'Version: 7.8.9' <<<"$text" || { echo "fail: vst3 bundle version: $text" >&2; exit 1; }
grep -qF 'Vendor: Bundle Co' <<<"$text" || { echo "fail: vst3 bundle vendor: $text" >&2; exit 1; }

# Native VST3: moduleinfo.json with JSON5 trailing commas.
text="$(detail_text "native:$TMP/Native.vst3")"
grep -qF 'Version: 1.2.3' <<<"$text" || { echo "fail: moduleinfo version: $text" >&2; exit 1; }
grep -qF 'Vendor: Bar Co' <<<"$text" || { echo "fail: moduleinfo vendor: $text" >&2; exit 1; }

# PACE-only binary: never report PACE's version; vendor falls back to known-plugins.tsv.
text="$(detail_text "vst:vst2:$TMP/pace/Serum 2.dll")"
grep -qF 'Version:' <<<"$text" && { echo "fail: PACE version leaked: $text" >&2; exit 1; }
grep -qF '9.9.9' <<<"$text" && { echo "fail: PACE version leaked: $text" >&2; exit 1; }
grep -qF 'Vendor: Xfer Records' <<<"$text" || { echo "fail: PACE vendor fallback: $text" >&2; exit 1; }

# Missing file: no metadata lines, still shows path and crashes.
text="$(detail_text "vst:vst2:$TMP/NoSuchPlugin.dll")"
grep -qF "$TMP/NoSuchPlugin.dll" <<<"$text" || { echo "fail: missing path: $text" >&2; exit 1; }
grep -qF 'Wine host crashes: 0' <<<"$text" || { echo "fail: missing crashes: $text" >&2; exit 1; }
if grep -qE '^(Version|Vendor|Size|Modified):' <<<"$text"; then
  echo "fail: missing file metadata: $text" >&2; exit 1
fi

echo 'ok: plugin-detail reports version/vendor/size/mtime, skips PACE version, and handles missing files'
