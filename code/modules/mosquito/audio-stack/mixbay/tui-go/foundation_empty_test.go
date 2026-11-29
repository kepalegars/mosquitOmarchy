package main

import "testing"

// An empty, finished scan must say why the list is empty; a bare heading
// followed by Refresh looks like a broken page.
func TestFoundationEmptyStateExplainsWhy(t *testing.T) {
	m := model{}
	items := m.foundationItems()
	found := false
	for _, it := range items {
		if it.Display == "  no interfaces connected" && it.Disabled && it.Value == "" {
			found = true
		}
	}
	if !found {
		t.Fatalf("missing greyed empty-state row: %+v", items)
	}
	m.foundationLoading = true
	for _, it := range m.foundationItems() {
		if it.Display == "  no interfaces connected" {
			t.Fatal("empty-state row shown while still loading")
		}
	}
}
