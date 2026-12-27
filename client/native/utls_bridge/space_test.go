//go:build linux || darwin || windows

package main

import (
	"path/filepath"
	"testing"
)

func TestAvailableSpace(t *testing.T) {
	dir := t.TempDir()
	if free, err := availableSpace(dir); err != nil || free == 0 {
		t.Fatal(free, err)
	}
	if _, err := availableSpace(filepath.Join(dir, "missing")); err == nil {
		t.Fatal("missing directory accepted")
	}
}
