package main

import (
	"encoding/binary"
	"os"
	"path/filepath"
	"testing"
	"unicode/utf16"
)

func testUTF16Z(s string) []byte {
	units := utf16.Encode([]rune(s))
	out := make([]byte, 0, len(units)*2+2)
	for _, u := range units {
		out = binary.LittleEndian.AppendUint16(out, u)
	}
	return append(out, 0, 0)
}

func testPackVKBlock(wValLen, wType uint16, key string, value []byte, children ...[]byte) []byte {
	b := make([]byte, 6)
	binary.LittleEndian.PutUint16(b[2:], wValLen)
	binary.LittleEndian.PutUint16(b[4:], wType)
	b = append(b, testUTF16Z(key)...)
	for len(b)%4 != 0 {
		b = append(b, 0)
	}
	b = append(b, value...)
	for len(b)%4 != 0 {
		b = append(b, 0)
	}
	for i, ch := range children {
		if i > 0 {
			for len(b)%4 != 0 {
				b = append(b, 0)
			}
		}
		b = append(b, ch...)
	}
	binary.LittleEndian.PutUint16(b[0:], uint16(len(b)))
	return b
}

func testVersionEntry(key, val string) []byte {
	units := utf16.Encode([]rune(val))
	raw := make([]byte, 0, len(units)*2)
	for _, u := range units {
		raw = binary.LittleEndian.AppendUint16(raw, u)
	}
	return testPackVKBlock(uint16(len(units)), 1, key, raw)
}

func testVersionResource(company, productVersion string) []byte {
	entries := [][]byte{
		testVersionEntry("CompanyName", company),
		testVersionEntry("ProductVersion", productVersion),
	}
	table := testPackVKBlock(0, 1, "040904b0", nil, entries...)
	sfi := testPackVKBlock(0, 1, "StringFileInfo", nil, table)
	return testPackVKBlock(52, 0, "VS_VERSION_INFO", make([]byte, 52), sfi)
}

func testPEWithVersion(company, productVersion string) []byte {
	ver := testVersionResource(company, productVersion)
	const (
		peOff    = 0x40
		rawOff   = 0x400
		resRVA   = 0x1000
		optSize  = 240
		dataOff  = 88
		hdrStart = peOff + 4 + 20 + optSize + 40
	)
	res := make([]byte, dataOff+len(ver))
	// root dir -> type 16 -> name 1 -> lang 0x409 -> data entry
	binary.LittleEndian.PutUint16(res[12:], 0)
	binary.LittleEndian.PutUint16(res[14:], 1)
	binary.LittleEndian.PutUint32(res[16:], 16)
	binary.LittleEndian.PutUint32(res[20:], 0x80000000|24)
	binary.LittleEndian.PutUint16(res[24+12:], 0)
	binary.LittleEndian.PutUint16(res[24+14:], 1)
	binary.LittleEndian.PutUint32(res[24+16:], 1)
	binary.LittleEndian.PutUint32(res[24+20:], 0x80000000|48)
	binary.LittleEndian.PutUint16(res[48+12:], 0)
	binary.LittleEndian.PutUint16(res[48+14:], 1)
	binary.LittleEndian.PutUint32(res[48+16:], 0x409)
	binary.LittleEndian.PutUint32(res[48+20:], 72)
	binary.LittleEndian.PutUint32(res[72:], resRVA+dataOff)
	binary.LittleEndian.PutUint32(res[76:], uint32(len(ver)))
	copy(res[dataOff:], ver)

	b := make([]byte, rawOff+len(res))
	b[0], b[1] = 'M', 'Z'
	binary.LittleEndian.PutUint32(b[0x3c:], peOff)
	copy(b[peOff:], "PE\x00\x00")
	coff := peOff + 4
	binary.LittleEndian.PutUint16(b[coff+0:], 0x8664)
	binary.LittleEndian.PutUint16(b[coff+2:], 1)
	binary.LittleEndian.PutUint16(b[coff+16:], optSize)
	opt := coff + 20
	binary.LittleEndian.PutUint16(b[opt:], 0x20b)
	binary.LittleEndian.PutUint32(b[opt+112+16:], resRVA)
	binary.LittleEndian.PutUint32(b[opt+112+20:], uint32(len(res)))
	sec := opt + optSize
	copy(b[sec:], ".rsrc")
	binary.LittleEndian.PutUint32(b[sec+8:], uint32(len(res)))
	binary.LittleEndian.PutUint32(b[sec+12:], resRVA)
	binary.LittleEndian.PutUint32(b[sec+16:], uint32(len(res)))
	binary.LittleEndian.PutUint32(b[sec+20:], rawOff)
	if hdrStart > rawOff {
		panic("headers overlap raw data")
	}
	copy(b[rawOff:], res)
	return b
}

func TestPluginMetaLooseDLL(t *testing.T) {
	dir := t.TempDir()
	p := filepath.Join(dir, "Loose.dll")
	if err := os.WriteFile(p, testPEWithVersion("Acme Audio", "2.3.4"), 0644); err != nil {
		t.Fatal(err)
	}
	got := collectPluginMeta(p)
	if got.Version != "2.3.4" || got.Vendor != "Acme Audio" {
		t.Fatalf("loose dll meta = %+v", got)
	}
}

func TestPluginMetaVST3BundleWindowsBinary(t *testing.T) {
	dir := t.TempDir()
	bundle := filepath.Join(dir, "Bundle.vst3")
	win := filepath.Join(bundle, "Contents", "x86_64-win")
	if err := os.MkdirAll(win, 0755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(win, "Bundle.vst3"), testPEWithVersion("Bundle Co", "7.8.9"), 0644); err != nil {
		t.Fatal(err)
	}
	got := collectPluginMeta(bundle)
	if got.Version != "7.8.9" || got.Vendor != "Bundle Co" {
		t.Fatalf("vst3 bundle meta = %+v", got)
	}
}

func TestPluginMetaPACEOnlyBinary(t *testing.T) {
	dir := t.TempDir()
	p := filepath.Join(dir, "Wrapped.dll")
	if err := os.WriteFile(p, testPEWithVersion("PACE Anti-Piracy", "9.9.9"), 0644); err != nil {
		t.Fatal(err)
	}
	got := collectPluginMeta(p)
	if got.Version != "" || got.Vendor != "" {
		t.Fatalf("PACE-wrapped meta = %+v, want empty", got)
	}
}

func TestPluginMetaModuleInfoTrailingCommas(t *testing.T) {
	dir := t.TempDir()
	bundle := filepath.Join(dir, "Native.vst3")
	resDir := filepath.Join(bundle, "Contents", "Resources")
	if err := os.MkdirAll(resDir, 0755); err != nil {
		t.Fatal(err)
	}
	info := `{
  "Name": "Native",
  "Version": "1.2.3",
  "Factory Info": {
    "Vendor": "Bar Co",
    "E-Mail": "a, }",
    "Flags": {
      "Unicode": true,
    },
  },
  "Classes": [
    { "Name": "Native", },
  ],
}`
	if err := os.WriteFile(filepath.Join(resDir, "moduleinfo.json"), []byte(info), 0644); err != nil {
		t.Fatal(err)
	}
	got := collectPluginMeta(bundle)
	if got.Version != "1.2.3" || got.Vendor != "Bar Co" {
		t.Fatalf("moduleinfo meta = %+v", got)
	}
}

func TestPluginMetaMissingFile(t *testing.T) {
	got := collectPluginMeta(filepath.Join(t.TempDir(), "Missing.dll"))
	if got.Version != "" || got.Vendor != "" {
		t.Fatalf("missing file meta = %+v, want empty", got)
	}
}
