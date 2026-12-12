package main

import (
	"strings"
	"testing"
)

func suiteItems() []Item {
	var items []Item
	add := func(v, g string) {
		items = append(items, Item{
			Display: v, Value: "vst:vst3:/x/" + v, Kind: "plugin",
			Parent: "vendor:iZotope", Group: g,
		})
	}
	for _, n := range []string{"Neutron 5 Sculptor", "Neutron 5 Gate"} {
		add(n, "Neutron 5")
	}
	for _, n := range []string{"RX 11 Connect", "RX 11 De-click"} {
		add(n, "RX 11")
	}
	items = append(items, Item{Display: "iZotope", Value: "vendor:iZotope", Kind: "folder"})
	items = append(items, Item{Display: "FabFilter", Value: "vendor:FabFilter", Kind: "folder"})
	return items
}

func TestSuiteIsOneFolderWithLinesInside(t *testing.T) {
	tree := uninstallTree(suiteItems())

	var vendors []string
	for _, n := range tree {
		if n.Folder {
			vendors = append(vendors, n.Display)
		}
	}
	if len(vendors) != 2 {
		t.Fatalf("the tree has %d folders (%v), want iZotope and FabFilter", len(vendors), vendors)
	}

	iso := tree[0]
	if iso.Display != "iZotope" {
		t.Fatalf("the first folder is %q, want iZotope", iso.Display)
	}
	if len(iso.Subgroups) != 2 {
		t.Fatalf("iZotope has %d subgroups (%d), want 2", len(iso.Subgroups), len(iso.Subgroups))
	}
	if iso.Subgroups[0].Display != "Neutron 5" || len(iso.Subgroups[0].Plugins) != 2 {
		t.Errorf("first subgroup is %q with %d plugins, want Neutron 5 with 2",
			iso.Subgroups[0].Display, len(iso.Subgroups[0].Plugins))
	}
	if iso.Subgroups[1].Display != "RX 11" || len(iso.Subgroups[1].Plugins) != 2 {
		t.Errorf("second subgroup is %q with %d plugins, want RX 11 with 2",
			iso.Subgroups[1].Display, len(iso.Subgroups[1].Plugins))
	}
}

func TestSuiteLinesOnlyShowWhenTheVendorIsOpen(t *testing.T) {
	tree := uninstallTree(suiteItems())
	checked := map[string]bool{}

	rows := treeItemsToPicker(tree, checked, map[string]bool{})
	for _, r := range rows {
		if strings.Contains(r.Display, "Neutron 5") {
			t.Fatalf("a product line was visible with the vendor closed: %q", r.Display)
		}
	}

	open := map[string]bool{"vendor:iZotope": true}
	rows = treeItemsToPicker(tree, checked, open)
	var sawNeutron, sawNeutronPlugin bool
	for _, r := range rows {
		if strings.HasSuffix(strings.TrimSpace(r.Display), "Neutron 5") {
			sawNeutron = true
		}
		if strings.Contains(r.Display, "Neutron 5 Sculptor") {
			sawNeutronPlugin = true
		}
	}
	if !sawNeutron {
		t.Error("opening iZotope did not show its product lines")
	}
	if sawNeutronPlugin {
		t.Error("the product line's plugins were visible without opening the line")
	}

	open["vendor:iZotope\x00Neutron 5"] = true
	rows = treeItemsToPicker(tree, checked, open)
	var sawPlugin bool
	for _, r := range rows {
		if strings.Contains(r.Display, "Neutron 5 Sculptor") {
			sawPlugin = true
		}
	}
	if !sawPlugin {
		t.Error("opening the product line did not show its plugins")
	}
}

func TestSuiteLineIsASelectableFolder(t *testing.T) {
	items := suiteItems()
	line := "vendor:iZotope\x00RX 11"
	if isFolderRow(items, line) {
		t.Fatal("a suite line is not a backend folder row")
	}
	if !isSelectableFolder(items, line) {
		t.Fatal("Tab on a suite line was not recognised as a folder toggle")
	}
}

func TestTabOnASuiteLineSelectsItsPlugins(t *testing.T) {
	items := suiteItems()
	checked := map[string]bool{}
	line := "vendor:iZotope\x00RX 11"

	toggleFolderPlugins(items, line, checked)

	for _, it := range items {
		want := it.Group == "RX 11"
		if got := checked[it.Value]; got != want {
			t.Errorf("%s: checked=%v, want %v", it.Display, got, want)
		}
	}
}

func TestSuiteFolderCountIncludesItsLines(t *testing.T) {
	tree := uninstallTree(suiteItems())
	checked := map[string]bool{"vst:vst3:/x/Neutron 5 Gate": true}

	rows := treeItemsToPicker(tree, checked, map[string]bool{})
	for _, r := range rows {
		if r.Value == "vendor:iZotope" {
			if !strings.Contains(r.Suffix, "1/4") {
				t.Errorf("iZotope count is %q, want 1/4", r.Suffix)
			}
			return
		}
	}
	t.Fatal("the iZotope row is missing")
}

func TestSuiteGroupingSurvivesThePluginItemConversion(t *testing.T) {
	src := []PluginItem{
		{Display: "Neutron 5 Sculptor", Value: "vst:vst3:/x/Neutron 5 Sculptor",
			Kind: "plugin", Parent: "vendor:iZotope", Group: "Neutron 5", Formats: "vst3"},
		{Display: "RX 11 Connect", Value: "vst:vst3:/x/RX 11 Connect",
			Kind: "plugin", Parent: "vendor:iZotope", Group: "RX 11", Formats: "vst3"},
		{Display: "iZotope", Value: "vendor:iZotope", Kind: "folder"},
	}

	converted := pluginItemsAsItems(src)
	tree := uninstallTree(converted)
	if len(tree) != 1 {
		t.Fatalf("tree has %d nodes, want 1", len(tree))
	}
	if got := len(tree[0].Subgroups); got != 2 {
		t.Fatalf("iZotope has %d subgroups through PluginItem, want 2: %+v", got, tree[0].Subgroups)
	}
}
