package main

import "mosquitomarchy.local/mosquitomixbay-tui/drivers"

var presetBlockSets = map[string][]string{
	"evo8":        {"tabBar", "controlsGrid", "mixerGrid", "levelsColumns", "statusBar", "help"},
	"evo4":        {"tabBar", "controlsGrid", "mixerGrid", "levelsColumns", "statusBar", "help"},
	"ugm192":      {"tabBar", "controlsSingle", "levelsColumns", "statusBar", "help"},
	"single-pair": {"tabBar", "controlsSingle", "statusBar", "help"},
	"move":        {"tabBar", "levelsColumns", "statusBar", "help"},
	"auto":        {"controlsGrid", "statusBar", "help"},
}

func presetBlocks(preset string) []string {
	if b, ok := presetBlockSets[preset]; ok {
		return b
	}
	return presetBlockSets["auto"]
}

func (m model) hasBlock(b string) bool {
	blocks := m.blocks
	if len(blocks) == 0 {
		blocks = presetBlocks(m.preset)
	}
	for _, v := range blocks {
		if v == b {
			return true
		}
	}
	return false
}

func (m model) controlModel() string {
	switch m.preset {
	case "evo8", "evo4":
		return modelGrid
	case "ugm192":
		return modelSingle
	case "move":
		return modelLevels
	}
	switch m.deviceID {
	case drivers.DevEVO8, drivers.DevEVO4:
		return modelGrid
	case drivers.DevUGM192:
		return modelSingle
	case drivers.DevMove:
		return modelLevels
	}
	if m.status.Spec.Backend == drivers.BackendEvoRaw {
		return modelGrid
	}
	if len(m.blocks) == 0 {
		return ""
	}
	caps := m.status.Spec.Caps
	switch {
	case m.hasBlock("controlsGrid"):
		if hasControls(m.status) {
			return modelGrid
		}
	case m.hasBlock("mixerGrid") && caps.Mixer:
		return modelGrid
	case m.hasBlock("controlsSingle"):
		if caps.Volume || caps.Mute {
			return modelSingle
		}
	case m.hasBlock("levelsColumns"):
		return modelLevels
	}
	return ""
}

const (
	modelGrid   = "grid"
	modelSingle = "single"
	modelLevels = "levels"
)

type uiPage struct {
	block string
	label string
	win   int
}

func (m model) pages() []uiPage {
	model := m.controlModel()
	var out []uiPage
	for _, p := range []uiPage{
		{"controlsGrid", " Controls ", evoWinControls},
		{"controlsSingle", " Controls ", evoWinControls},
		{"mixerGrid", " Mixer ", evoWinMixer},
		{"levelsColumns", " Levels ", evoWinLevels},
	} {
		if !m.hasBlock(p.block) {
			continue
		}
		switch p.block {
		case "controlsGrid", "mixerGrid":
			if model != modelGrid {
				continue
			}
		case "controlsSingle":
			if model == modelGrid {
				continue
			}
		}
		if p.block == "mixerGrid" && !m.status.Spec.Caps.Mixer {
			continue
		}
		out = append(out, p)
	}
	return out
}

func (m model) currentPage() (uiPage, bool) {
	pages := m.pages()
	if len(pages) == 0 {
		return uiPage{}, false
	}
	for _, p := range pages {
		if p.win == m.evo.window {
			return p, true
		}
	}
	if m.top() == scrMixer {
		for _, p := range pages {
			if p.block == "mixerGrid" {
				return p, true
			}
		}
	}
	return pages[0], true
}

func (m *model) cyclePage() {
	pages := m.pages()
	if len(pages) < 2 {
		return
	}
	cur, found := 0, false
	for i, p := range pages {
		if p.win == m.evo.window {
			cur, found = i, true
			break
		}
	}
	next := pages[0]
	if found {
		next = pages[(cur+1)%len(pages)]
	}
	m.showPage(next)
}

func (m *model) showPage(next uiPage) {
	wasMixer := m.top() == scrMixer
	switch {
	case next.block == "mixerGrid" && !wasMixer:
		m.push(scrMixer)
	case next.win == evoWinControls && wasMixer:
		m.pop()
	}
	m.evo.setWindow(next.win)
	m.numBuf = ""
}
