package media

import (
	"errors"
	"path/filepath"
	"sync"
	"sync/atomic"
	"testing"
	"time"

	pb "github.com/teri-farti/noct-Messenger/server/pkg/proto"
	bolt "go.etcd.io/bbolt"
)

func TestQuotaBoundary(t *testing.T) {
	db, err := bolt.Open(filepath.Join(t.TempDir(), "media.db"), 0600, nil)
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	if _, err = New(db, DefaultQuota+1); !errors.Is(err, ErrMedia) {
		t.Fatal("over-limit configuration accepted")
	}
	q, err := New(db, 0)
	if err != nil || q.Limit != 4_000_000_000 {
		t.Fatal("quota default")
	}
	// Simulate an almost full store without allocating four GB on the host.
	const cost = 128 + 64 + 16
	if err = db.Update(func(tx *bolt.Tx) error { return tx.Bucket(bucket).Put(usage, be.AppendUint64(nil, DefaultQuota-cost)) }); err != nil {
		t.Fatal(err)
	}
	now := time.Now()
	var accepted atomic.Int32
	var wg sync.WaitGroup
	for j := range 16 {
		wg.Go(func() {
			id := make([]byte, 16)
			id[0] = byte(j)
			m := &pb.MediaChunkUpload{MediaId: id, Total: 1, Ciphertext: make([]byte, 16)}
			if _, err := q.Upload(make([]byte, 32), m, now); err == nil {
				accepted.Add(1)
			} else if !errors.Is(err, ErrMedia) {
				t.Error(err)
			}
		})
	}
	wg.Wait()
	if accepted.Load() != 1 {
		t.Fatal("quota boundary not atomic")
	}
	verify := func(want uint64) {
		t.Helper()
		if err := db.View(func(tx *bolt.Tx) error {
			if got := used(tx.Bucket(bucket)); got != want {
				t.Errorf("used %d want %d", got, want)
			}
			return nil
		}); err != nil {
			t.Fatal(err)
		}
	}
	verify(DefaultQuota)
	if err = q.Purge(now.Add(49 * time.Hour)); err != nil {
		t.Fatal(err)
	}
	verify(DefaultQuota - cost)
}

func TestCompletePersistsRemoval(t *testing.T) {
	path := filepath.Join(t.TempDir(), "media.db")
	id, owner := make([]byte, 16), make([]byte, 32)
	now := time.Now()
	const chunks = 3
	if !t.Run("upload and confirm", func(t *testing.T) {
		db, err := bolt.Open(path, 0600, nil)
		if err != nil {
			t.Fatal(err)
		}
		defer func() {
			if err := db.Close(); err != nil {
				t.Error(err)
			}
		}()
		q, err := New(db, 0)
		if err != nil {
			t.Fatal(err)
		}
		for i := uint32(0); i < chunks; i++ {
			m := &pb.MediaChunkUpload{MediaId: id, Index: i, Total: chunks, Ciphertext: make([]byte, 256)}
			if next, err := q.Upload(owner, m, now); err != nil || next != i+1 {
				t.Fatalf("upload %d returned %d, %v", i, next, err)
			}
			if i == 0 && !errors.Is(q.Complete(id), ErrMedia) {
				t.Fatal("incomplete upload accepted")
			}
		}
		if _, err := q.Get(id, chunks-1, now); err != nil {
			t.Fatal(err)
		}
		if err := q.Complete(id); err != nil {
			t.Fatal(err)
		}
	}) {
		return
	}

	// Reopen without initializing the quota or running the expiry sweep.
	db, err := bolt.Open(path, 0600, &bolt.Options{ReadOnly: true})
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	if err := db.View(func(tx *bolt.Tx) error {
		data := tx.Bucket(bucket)
		if data.Get(id) != nil || used(data) != 0 {
			t.Error("metadata or quota charge survived confirmation")
		}
		for i := uint32(0); i < chunks; i++ {
			if data.Get(key(id, i)) != nil {
				t.Errorf("chunk %d survived confirmation", i)
			}
		}
		if k, _ := tx.Bucket(expiry).Cursor().First(); k != nil {
			t.Error("expiry entry survived confirmation")
		}
		return nil
	}); err != nil {
		t.Fatal(err)
	}
}
