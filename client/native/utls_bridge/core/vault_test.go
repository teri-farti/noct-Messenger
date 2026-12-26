package core

import (
	"bytes"
	"os"
	"path/filepath"
	"testing"
	"time"
)

func TestInterruptedCommit(t *testing.T) {
	dir := t.TempDir()
	pins := [][]byte{random(16), random(16), random(16)}
	id, e := Enroll(dir, 128, pins, true)
	if e != nil {
		t.Fatal(e)
	}
	path := filepath.Join(dir, "vault.bin")
	st, e := os.Stat(path)
	if e != nil || st.Size() != 128<<20 {
		t.Fatal("size")
	}
	v, e := Unlock(dir, id, pins[1])
	if e != nil {
		t.Fatal(e)
	}
	if d, err := v.Tick(time.Now()); err != nil || d <= 0 {
		t.Fatal("missing scheduled activity")
	}
	if _, err := v.Tick(time.Now().Add(8 * 24 * time.Hour)); err != nil {
		t.Fatal(err)
	}
	if notes, err := v.Notes(); err != nil || len(notes) != 3 {
		t.Fatal("scheduled note missing")
	}
	off, _, _ := v.bank(int(v.generation % 2))
	// Simulate a torn latest ciphertext while leaving its descriptor intact.
	if _, e = v.file.WriteAt(random(128), off+descriptor); e != nil {
		t.Fatal(e)
	}
	if e = v.file.Sync(); e != nil {
		t.Fatal(e)
	}
	v.Close()
	v, e = Unlock(dir, id, pins[1])
	if e != nil {
		t.Fatal(e)
	}
	notes, e := v.Notes()
	if e != nil || len(notes) != 2 {
		t.Fatal("did not recover prior generation")
	}
	if d, err := v.Tick(time.Now()); err != nil || d <= 0 {
		t.Fatal("schedule lost after reopening")
	}
	v.Close()
	f, e := os.Open(path)
	if e != nil {
		t.Fatal(e)
	}
	block := make([]byte, 4096)
	for offset := int64(0); offset < st.Size(); offset += 1 << 20 {
		if _, e = f.ReadAt(block, offset); e != nil || bytes.Contains(block, []byte("SQLite format")) || bytes.Contains(block, make([]byte, 32)) {
			t.Fatal("unexpected file content")
		}
	}
	f.Close()
	if e = ErasePrimary(dir, random(32)); e == nil {
		t.Fatal("accepted foreign vault enrollment")
	}
	v, e = Unlock(dir, id, pins[0])
	if e != nil {
		t.Fatal(e)
	}
	defer v.Close()
	if v.Decoy {
		t.Fatal("wrong slot")
	}
}
