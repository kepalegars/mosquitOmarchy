package main

import (
	"encoding/binary"
	"encoding/json"
	"os"
	"path/filepath"
	"strings"
	"unicode/utf16"
)

type pluginMeta struct {
	Version string `json:"version"`
	Vendor  string `json:"vendor"`
}

func runPluginMeta(path string) error {
	meta := collectPluginMeta(path)
	return json.NewEncoder(os.Stdout).Encode(meta)
}

func collectPluginMeta(path string) pluginMeta {
	var meta pluginMeta
	if mi := findModuleInfo(path); mi != "" {
		meta.Version, meta.Vendor = readModuleInfo(mi)
	}
	if win := findWindowsBinary(path); win != "" {
		version, vendor := windowsVersionInfo(win)
		if meta.Version == "" {
			meta.Version = version
		}
		if meta.Vendor == "" {
			meta.Vendor = vendor
		}
	}
	return meta
}

func findModuleInfo(path string) string {
	p, err := filepath.Abs(path)
	if err != nil {
		return ""
	}
	cur := p
	if info, statErr := os.Stat(p); statErr == nil && !info.IsDir() {
		cur = filepath.Dir(p)
	}
	for i := 0; i < 8; i++ {
		if strings.HasSuffix(strings.ToLower(cur), ".vst3") {
			cand := filepath.Join(cur, "Contents", "Resources", "moduleinfo.json")
			if fi, err := os.Stat(cand); err == nil && !fi.IsDir() {
				return cand
			}
		}
		parent := filepath.Dir(cur)
		if parent == cur {
			break
		}
		cur = parent
	}
	return ""
}

func readModuleInfo(path string) (version, vendor string) {
	raw, err := os.ReadFile(path)
	if err != nil {
		return "", ""
	}
	raw = []byte(strings.TrimPrefix(string(raw), "\ufeff"))
	var doc struct {
		Version string `json:"Version"`
		Factory struct {
			Vendor string `json:"Vendor"`
		} `json:"Factory Info"`
	}
	if err := json.Unmarshal(stripTrailingCommas(raw), &doc); err != nil {
		return "", ""
	}
	return strings.TrimSpace(doc.Version), strings.TrimSpace(doc.Factory.Vendor)
}

func stripTrailingCommas(src []byte) []byte {
	out := make([]byte, 0, len(src))
	inString, escaped := false, false
	for i := 0; i < len(src); i++ {
		c := src[i]
		if inString {
			out = append(out, c)
			if escaped {
				escaped = false
			} else if c == '\\' {
				escaped = true
			} else if c == '"' {
				inString = false
			}
			continue
		}
		if c == '"' {
			inString = true
			out = append(out, c)
			continue
		}
		if c == ',' {
			j := i + 1
			for j < len(src) && (src[j] == ' ' || src[j] == '\t' || src[j] == '\r' || src[j] == '\n') {
				j++
			}
			if j < len(src) && (src[j] == '}' || src[j] == ']') {
				continue
			}
		}
		out = append(out, c)
	}
	return out
}

func hasPEMagic(path string) bool {
	f, err := os.Open(path)
	if err != nil {
		return false
	}
	defer f.Close()
	var hdr [2]byte
	if _, err := f.Read(hdr[:]); err != nil {
		return false
	}
	return hdr[0] == 'M' && hdr[1] == 'Z'
}

func findWindowsBinary(path string) string {
	info, err := os.Stat(path)
	if err == nil && !info.IsDir() {
		if hasPEMagic(path) {
			return path
		}
		return ""
	}
	if err != nil || !info.IsDir() {
		return ""
	}
	for _, sub := range []string{"Contents/x86_64-win", "Contents/x86-win"} {
		dir := filepath.Join(path, filepath.FromSlash(sub))
		entries, err := os.ReadDir(dir)
		if err != nil {
			continue
		}
		for _, ent := range entries {
			p := filepath.Join(dir, ent.Name())
			st, err := os.Stat(p)
			if err != nil || st.IsDir() {
				continue
			}
			low := strings.ToLower(ent.Name())
			if (strings.HasSuffix(low, ".vst3") || strings.HasSuffix(low, ".dll")) && hasPEMagic(p) {
				return p
			}
		}
	}
	return ""
}

func windowsVersionInfo(path string) (version, vendor string) {
	b, err := os.ReadFile(path)
	if err != nil {
		return "", ""
	}
	for _, block := range peVersionStrings(b) {
		company := strings.TrimSpace(block["CompanyName"])
		product := strings.TrimSpace(block["ProductName"])
		if strings.Contains(company, "PACE Anti-Piracy") || strings.Contains(product, "PACE Anti-Piracy") {
			continue
		}
		if vendor == "" {
			vendor = company
		}
		if version == "" {
			version = strings.TrimSpace(block["ProductVersion"])
			if version == "" {
				version = strings.TrimSpace(block["FileVersion"])
			}
		}
	}
	return version, vendor
}

func peVersionStrings(b []byte) []map[string]string {
	if len(b) < 0x40 || b[0] != 'M' || b[1] != 'Z' {
		return nil
	}
	e := int(binary.LittleEndian.Uint32(b[0x3c:]))
	if e < 0 || e+24 > len(b) || string(b[e:e+4]) != "PE\x00\x00" {
		return nil
	}
	coff := e + 4
	nsec := int(binary.LittleEndian.Uint16(b[coff+2:]))
	optSize := int(binary.LittleEndian.Uint16(b[coff+16:]))
	opt := coff + 20
	if optSize < 2 || opt+optSize > len(b) {
		return nil
	}
	var ddOff int
	switch binary.LittleEndian.Uint16(b[opt:]) {
	case 0x10b:
		ddOff = opt + 96
	case 0x20b:
		ddOff = opt + 112
	default:
		return nil
	}
	if ddOff+16 > opt+optSize || ddOff+16 > len(b) {
		return nil
	}
	resRVA := binary.LittleEndian.Uint32(b[ddOff+16:])
	if resRVA == 0 {
		return nil
	}
	type section struct{ va, vs, rawOff, rawSize uint32 }
	secs := make([]section, 0, nsec)
	secOff := opt + optSize
	for i := 0; i < nsec; i++ {
		off := secOff + i*40
		if off+40 > len(b) {
			break
		}
		secs = append(secs, section{
			va:      binary.LittleEndian.Uint32(b[off+12:]),
			vs:      binary.LittleEndian.Uint32(b[off+8:]),
			rawSize: binary.LittleEndian.Uint32(b[off+16:]),
			rawOff:  binary.LittleEndian.Uint32(b[off+20:]),
		})
	}
	rva2off := func(r uint32) (int, bool) {
		for _, s := range secs {
			span := s.vs
			if s.rawSize > span {
				span = s.rawSize
			}
			if r >= s.va && r-s.va < span {
				off := uint64(s.rawOff) + uint64(r-s.va)
				if off < uint64(len(b)) {
					return int(off), true
				}
			}
		}
		return 0, false
	}
	resBase, ok := rva2off(resRVA)
	if !ok {
		return nil
	}
	var out []map[string]string
	var walk func(dirOff, level int)
	walk = func(dirOff, level int) {
		if dirOff < 0 || dirOff+16 > len(b) {
			return
		}
		n := int(binary.LittleEndian.Uint16(b[dirOff+12:])) + int(binary.LittleEndian.Uint16(b[dirOff+14:]))
		for i := 0; i < n; i++ {
			eoff := dirOff + 16 + i*8
			if eoff+8 > len(b) {
				return
			}
			nameField := binary.LittleEndian.Uint32(b[eoff:])
			offField := binary.LittleEndian.Uint32(b[eoff+4:])
			if level == 0 && (nameField&0x80000000 != 0 || nameField != 16) {
				continue
			}
			if offField&0x80000000 != 0 {
				walk(resBase+int(offField&0x7fffffff), level+1)
				continue
			}
			if level < 2 {
				continue
			}
			de := resBase + int(offField)
			if de < 0 || de+16 > len(b) {
				continue
			}
			dataRVA := binary.LittleEndian.Uint32(b[de:])
			dataSize := binary.LittleEndian.Uint32(b[de+4:])
			doff, ok := rva2off(dataRVA)
			if !ok || dataSize == 0 || dataSize > 1<<20 {
				continue
			}
			end := doff + int(dataSize)
			if end > len(b) {
				end = len(b)
			}
			if m := parseVSVersionInfo(b[doff:end]); len(m) > 0 {
				out = append(out, m)
			}
		}
	}
	walk(resBase, 0)
	return out
}

func readUTF16Z(b []byte, off int) (string, int, bool) {
	if off < 0 || off >= len(b) {
		return "", off, false
	}
	var units []uint16
	p := off
	for p+1 < len(b) {
		u := binary.LittleEndian.Uint16(b[p:])
		p += 2
		if u == 0 {
			return string(utf16.Decode(units)), p, true
		}
		units = append(units, u)
		if len(units) > 4096 {
			return "", p, false
		}
	}
	return "", p, false
}

func align4(n int) int { return (n + 3) &^ 3 }

func parseVSVersionInfo(data []byte) map[string]string {
	out := map[string]string{}
	if len(data) < 6 {
		return out
	}
	rootLen := int(binary.LittleEndian.Uint16(data[0:]))
	if rootLen <= 0 || rootLen > len(data) {
		rootLen = len(data)
	}
	key, p, ok := readUTF16Z(data, 6)
	if !ok || key != "VS_VERSION_INFO" {
		return out
	}
	p = align4(p)
	valLen := int(binary.LittleEndian.Uint16(data[2:]))
	p = align4(p + valLen)
	walkVKBlocks(data, p, rootLen, out, 1)
	return out
}

func walkVKBlocks(data []byte, start, end int, out map[string]string, depth int) {
	for p := align4(start); p+6 <= end; {
		p = align4(p)
		if p+6 > end {
			break
		}
		wlen := int(binary.LittleEndian.Uint16(data[p:]))
		if wlen < 6 {
			break
		}
		blockEnd := p + wlen
		if blockEnd > end {
			blockEnd = end
		}
		key, q, ok := readUTF16Z(data, p+6)
		if !ok {
			p = blockEnd
			continue
		}
		q = align4(q)
		wValLen := int(binary.LittleEndian.Uint16(data[p+2:]))
		wType := binary.LittleEndian.Uint16(data[p+4:])
		valBytes := wValLen
		if wType == 1 {
			valBytes *= 2
		}
		switch {
		case key == "StringFileInfo":
			walkVKBlocks(data, align4(q+valBytes), blockEnd, out, 2)
		case key == "VarFileInfo":
			// translation table only
		case depth == 2:
			walkVKBlocks(data, align4(q+valBytes), blockEnd, out, 3)
		case depth == 3:
			if wValLen > 0 && wType == 1 && q+valBytes <= len(data) {
				s := strings.TrimRight(decodeUTF16(data[q:q+valBytes]), "\x00")
				if s != "" && out[key] == "" {
					out[key] = s
				}
			}
		}
		p = blockEnd
	}
}

func decodeUTF16(b []byte) string {
	units := make([]uint16, 0, len(b)/2)
	for i := 0; i+1 < len(b); i += 2 {
		units = append(units, binary.LittleEndian.Uint16(b[i:]))
	}
	return string(utf16.Decode(units))
}
