package tuikit

type CursorMemory struct {
	byName map[string]cursorMark
}

type cursorMark struct {
	value string
	index int
	seen  bool
}

func NewCursorMemory() *CursorMemory {
	return &CursorMemory{byName: map[string]cursorMark{}}
}

func (c *CursorMemory) Remember(name string, p Picker) {
	if c == nil {
		return
	}
	if c.byName == nil {
		c.byName = map[string]cursorMark{}
	}
	c.byName[name] = cursorMark{value: p.SelectedValue(), index: p.Index(), seen: true}
}

func (c *CursorMemory) RememberIfAbsent(name string, p Picker) {
	if c == nil {
		return
	}
	if c.byName == nil {
		c.byName = map[string]cursorMark{}
	}
	if m, ok := c.byName[name]; ok && m.seen {
		return
	}
	c.Remember(name, p)
}

func (c *CursorMemory) Restore(name string, p Picker) Picker {
	if c == nil {
		return p
	}
	m, ok := c.byName[name]
	if !ok || !m.seen {
		return p
	}
	if v := m.value; v != "" {
		if idx := indexOfValue(p, v); idx >= 0 {
			return p.SelectIndex(idx)
		}
	}
	if m.index > 0 {
		return p.SelectIndex(m.index)
	}
	return p
}

func (c *CursorMemory) Forget(name string) {
	if c == nil || c.byName == nil {
		return
	}
	delete(c.byName, name)
}

func indexOfValue(p Picker, value string) int {
	if !p.ready {
		return -1
	}
	items := p.list.Items()
	for i, it := range items {
		pi, ok := it.(PickerItem)
		if !ok {
			continue
		}
		if pi.Value == value {
			return i
		}
	}
	return -1
}
