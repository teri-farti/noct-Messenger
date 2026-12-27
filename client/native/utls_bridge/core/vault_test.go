package core

import (
	"bytes"
	"database/sql"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"syscall"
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

func TestIncompleteEnrollment(t *testing.T) {
	dir := t.TempDir()
	path := filepath.Join(dir, "vault.bin")
	for _, mib := range []int64{64, 128} {
		_, err := createVaultFile(dir, func(f *os.File) ([]byte, error) {
			if _, err := f.WriteAt([]byte{1}, mib<<12); err != nil {
				return nil, err
			}
			return nil, syscall.ENOSPC
		})
		if !errors.Is(err, syscall.ENOSPC) {
			t.Fatal(err)
		}
		if _, err = os.Stat(path); !os.IsNotExist(err) {
			t.Fatal("partial file left behind")
		}
	}
	if err := os.WriteFile(path, []byte("existing"), 0600); err != nil {
		t.Fatal(err)
	}
	if _, err := createVaultFile(dir, nil); !os.IsExist(err) {
		t.Fatal("opened existing vault")
	}
	if b, err := os.ReadFile(path); err != nil || string(b) != "existing" {
		t.Fatal("existing data changed")
	}
}

func TestBatchAckDurability(t *testing.T) {
	dir := t.TempDir()
	pins := [][]byte{random(16), random(16), random(16)}
	id, err := Create(dir, 64, pins)
	if err != nil {
		t.Fatal(err)
	}
	v, err := Unlock(dir, id, pins[0])
	if err != nil {
		t.Fatal(err)
	}
	defer v.Close()
	keys := [][]byte{random(16), random(16), random(16), random(16)}
	err = v.Update(func(tx *sql.Tx) error {
		for _, k := range keys {
			if _, err := tx.Exec("INSERT INTO pending_outbox VALUES(?,?,?)", k, k, time.Now().Add(time.Hour).UnixMilli()); err != nil {
				return err
			}
		}
		return nil
	})
	if err != nil {
		t.Fatal(err)
	}
	before := v.generation
	if err = v.AckMany([][]byte{keys[0], nil}); err == nil {
		t.Fatal("invalid batch accepted")
	}
	if rows, err := v.Pending(); err != nil || len(rows) != 4 {
		t.Fatal("partial commit")
	}
	if err = v.AckMany(keys); err != nil || v.generation != before+1 {
		t.Fatal("expected one snapshot", err)
	}
	v.Close()
	v, err = Unlock(dir, id, pins[0])
	if err != nil {
		t.Fatal(err)
	}
	defer v.Close()
	if rows, err := v.Pending(); err != nil || len(rows) != 0 {
		t.Fatal("acks lost after reopen")
	}
	if files, err := os.ReadDir(dir); err != nil || len(files) != 1 || files[0].Name() != "vault.bin" {
		t.Fatal("unexpected sidecar")
	}
}

func BenchmarkUnlockAndReadProfile(b *testing.B) {
	for _, size := range []int{64, 128} {
		b.Run(fmt.Sprintf("%dMiB", size), func(b *testing.B) {
			pins := [][]byte{random(16), random(16), random(16)}
			dir := b.TempDir()
			id, err := EnrollPrepared(dir, size, pins, false, nil, []byte("{}"))
			if err != nil {
				b.Fatal(err)
			}
			b.ReportAllocs()
			for b.Loop() {
				v, err := Unlock(dir, id, pins[0])
				if err != nil {
					b.Fatal(err)
				}
				_, err = v.Profile()
				v.Close()
				if err != nil {
					b.Fatal(err)
				}
			}
		})
	}
}
