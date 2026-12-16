package tuikit

import (
	"fmt"
	"sort"
	"strings"
)

type (
	TreeFolder struct {
		ID     string
		Label  string
		Total  int
		Marked int
		Accent bool
	}

	TreeItem struct {
		ID       string
		Label    string
		Checked  bool
		Info     string
		Search   string
		Disabled bool
		Dim      bool
		Badge    string
	}
)

const (
	TreeFolderPrefix = "cat:"
	TreeItemPrefix   = "item:"
)

func TreeValue(prefix, id string) string { return prefix + id }

func isAssetGateNote(info string) bool {
	idx := strings.LastIndex(info, " — ")
	if idx < 0 {
		return false
	}
	note := info[idx+len(" — "):]
	return strings.HasPrefix(note, "needs ") && strings.Contains(note, "in code/modules/Apps/")
}

func TreeSplit(v string) (prefix, id string, ok bool) {
	switch {
	case strings.HasPrefix(v, TreeFolderPrefix):
		return TreeFolderPrefix, strings.TrimPrefix(v, TreeFolderPrefix), true
	case strings.HasPrefix(v, TreeItemPrefix):
		return TreeItemPrefix, strings.TrimPrefix(v, TreeItemPrefix), true
	}
	return "", "", false
}

func TreeParentOf(items []PickerItem, value string) (folder string, ok bool) {
	prefix, id, isTree := TreeSplit(value)
	if !isTree {
		return "", false
	}
	if prefix == TreeFolderPrefix {
		return id, true
	}
	target := -1
	for i, it := range items {
		if it.Value == value {
			target = i
			break
		}
	}
	if target < 0 {
		return "", false
	}
	owner := ""
	for _, it := range items[:target] {
		if p, pid, ok2 := TreeSplit(it.Value); ok2 && p == TreeFolderPrefix {
			owner = pid
		}
	}
	if owner == "" {
		return "", false
	}
	return owner, true
}

func TreeFoldIntent(items []PickerItem, value string) (folder string, focusOnly bool, ok bool) {
	target := -1
	for i, it := range items {
		if it.Value == value {
			target = i
			break
		}
	}
	if target < 0 || items[target].Value == "back" {
		return "", false, false
	}
	if items[target].Folder {
		return value, false, true
	}
	prefix, id, isTree := TreeSplit(value)
	if isTree && prefix == TreeItemPrefix {
		ownerID := id
		if i := strings.IndexByte(id, ':'); i >= 0 {
			ownerID = id[:i]
		}
		owner := TreeValue(TreeFolderPrefix, ownerID)
		for _, it := range items {
			if it.Value == owner && it.Folder {
				return owner, true, true
			}
		}
	}
	if owner := items[target].Parent; owner != "" {
		for _, it := range items {
			if it.Value == owner && it.Folder {
				return owner, true, true
			}
		}
	}
	for i := target - 1; i >= 0; i-- {
		if items[i].Folder {
			return items[i].Value, true, true
		}
	}
	return "", false, false
}

func TreeParentCategory(items []PickerItem, value string) (string, bool) {
	target := -1
	for i, it := range items {
		if it.Value == value {
			target = i
			break
		}
	}
	if target < 0 {
		return "", false
	}
	for i := target - 1; i >= 0; i-- {
		if items[i].Folder {
			return items[i].Value, true
		}
	}
	return "", false
}

type TreeBlock struct {
	Label string
	Rows  []PickerItem
	Data  any // host payload (item or child folder), used after sorting
}

func MergeTreeBlocks(blocks []TreeBlock) []TreeBlock {
	out := append([]TreeBlock(nil), blocks...)
	sort.SliceStable(out, func(i, j int) bool {
		return strings.ToLower(out[i].Label) < strings.ToLower(out[j].Label)
	})
	return out
}

func ParentFolderOf(items []PickerItem, folderPrefix, value string) (folder string, ok bool) {
	byValue := func(v string) (string, bool) {
		if strings.HasPrefix(v, folderPrefix) {
			return strings.TrimPrefix(v, folderPrefix), true
		}
		return "", false
	}
	if id, isFolder := byValue(value); isFolder {
		return id, true
	}
	target := -1
	for i, it := range items {
		if it.Value == value {
			target = i
			break
		}
	}
	if target < 0 {
		return "", false
	}
	owner := ""
	for _, it := range items[:target] {
		if id, isFolder := byValue(it.Value); isFolder {
			owner = id
		}
	}
	if owner == "" {
		return "", false
	}
	return owner, true
}

type TreeFoldMsg struct {
	Folder string
	Open   bool
	Cursor string
}

const MarkBadge = "■"

func WithCategoryMark(items []PickerItem, marked func(folderValue string) int) []PickerItem {
	if marked == nil {
		return items
	}
	for i := range items {
		if !items[i].Folder || items[i].Flat {
			continue
		}
		if marked(items[i].Value) > 0 {
			items[i].TrailingBadge = MarkBadge
		}
	}
	return items
}

func ParentFolderFlag(items []PickerItem, value string) (folder string, ok bool) {
	target := -1
	for i, it := range items {
		if it.Value == value {
			target = i
			break
		}
	}
	if target < 0 {
		return "", false
	}
	if items[target].Folder {
		return items[target].Value, true
	}
	owner := ""
	for _, it := range items[:target] {
		if it.Folder {
			owner = it.Value
		}
	}
	if owner == "" {
		return "", false
	}
	return owner, true
}

func BuildFolderTree(folders []TreeFolder, items map[string][]TreeItem, open map[string]bool, blinkOn bool) []PickerItem {
	out := make([]PickerItem, 0, len(folders)+len(items)+1)
	for _, f := range folders {
		children := items[f.ID]
		fold := FoldCollapsed
		expanded := open[f.ID]
		if expanded {
			fold = FoldExpanded
		}
		folder := PickerItem{
			Display: f.Label,
			Value:   TreeValue(TreeFolderPrefix, f.ID),
			Accent:  f.Accent && blinkOn,
			Fold:    fold,
			Folder:  true,
		}
		if f.Total > 0 {
			folder.Suffix = fmt.Sprintf("  (%d/%d)", f.Marked, f.Total)
		}
		out = append(out, folder)
		if !expanded {
			continue
		}
		last := len(children) - 1
		for i, it := range children {
			mark := "○"
			if it.Checked {
				mark = "●"
			}
			branch := "├─ "
			if i == last {
				branch = "└─ "
			}
			row := PickerItem{
				Display: "    " + branch + mark + " " + it.Label,
				Value:   TreeValue(TreeItemPrefix, it.ID),
				Badge:   it.Badge,
				Search:  it.Search,
			}
			if it.Dim {
				row.Dim = true
				row.DimPrefix = len([]rune("    " + branch))
			}
			if it.Disabled {
				row.Disabled = true
				if !isAssetGateNote(it.Info) {
					row.Sub = it.Info
				}
			}
			out = append(out, row)
		}
	}
	return out
}
