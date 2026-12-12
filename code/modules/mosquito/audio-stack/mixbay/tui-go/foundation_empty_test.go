package main

import "testing"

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
