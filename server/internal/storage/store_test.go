package storage

import (
	"crypto/ed25519"
	"crypto/mlkem"
	"crypto/rand"
	"sync"
	"testing"
	"time"

	"github.com/teri-farti/noct-Messenger/server/internal/auth"
	"github.com/teri-farti/noct-Messenger/server/internal/media"
	pb "github.com/teri-farti/noct-Messenger/server/pkg/proto"
	bolt "go.etcd.io/bbolt"
)

func open(t *testing.T) *Store {
	t.Helper()
	s, e := Open(t.TempDir() + "/store")
	if e != nil {
		t.Fatal(e)
	}
	t.Cleanup(func() { s.DB.Close() })
	return s
}
func TestTakeAtomic(t *testing.T) {
	s := open(t)
	pub, sk, _ := ed25519.GenerateKey(rand.Reader)
	a, _ := mlkem.GenerateKey768()
	b, _ := mlkem.GenerateKey768()
	x := make([]byte, 32)
	rand.Read(x)
	p := &pb.PreKeyBundle{IdentityEd25519: pub, IdentityX25519: x, SignedPrekeyX25519: x, SignedPrekeyId: 1, PqLastResortKem768Pub: a.EncapsulationKey().Bytes(), PqLastResortId: 2, PqOneTimeKem768Pub: b.EncapsulationKey().Bytes(), PqOneTimeId: 3, OneTimePrekeyX25519: x, OneTimePrekeyId: 4}
	sign := func(id byte, k []byte) []byte {
		v := append([]byte("noct1"), id)
		v = append(v, x...)
		return ed25519.Sign(sk, append(be.AppendUint32(v, uint32(id)), k...))
	}
	p.SignedPrekeySig = sign(1, x)
	p.PqLastResortSig = sign(2, p.PqLastResortKem768Pub)
	p.PqOneTimeSig = sign(3, p.PqOneTimeKem768Pub)
	p.OneTimePrekeySig = sign(4, x)
	owner := auth.Address(append(pub, x...))
	if e := s.Publish(owner, p); e != nil {
		t.Fatal(e)
	}
	var wg sync.WaitGroup
	got := make(chan uint32, 16)
	for range 16 {
		wg.Add(1)
		go func() {
			defer wg.Done()
			r, e := s.Take(owner)
			if e != nil || auth.ValidateBundle(r) != nil || (r.PqOneTimeId == 0) != (r.OneTimePrekeyId == 0) {
				t.Error("invalid atomic result")
				return
			}
			got <- r.PqOneTimeId
		}()
	}
	wg.Wait()
	close(got)
	var total uint32
	for n := range got {
		total += n
	}
	if total != 3 {
		t.Fatal(total)
	}
	if e := s.Publish(owner, p); e != nil {
		t.Fatal(e)
	}
	r, e := s.Take(owner)
	if e != nil || r.PqOneTimeId != 0 || r.OneTimePrekeyId != 0 {
		t.Fatal("prekey reissued")
	}
}
func TestQueueMedia(t *testing.T) {
	s := open(t)
	now := time.Now()
	later := now.Add(8 * 24 * time.Hour)
	p := &pb.SealedEnvelope{RecipientToken: make([]byte, 32), DeliveryId: make([]byte, 16), SealedBody: make([]byte, 300), ExpiresUnixMs: uint64(now.Add(time.Hour).UnixMilli())}
	check := func(e error) {
		t.Helper()
		if e != nil {
			t.Fatal(e)
		}
	}
	pending := func(n int) {
		rows, _, e := s.Pending(p.RecipientToken, nil, now)
		check(e)
		if len(rows) != n {
			t.Fatal("queue")
		}
	}
	check(s.Put(p, now))
	check(s.Put(p, now))
	pending(1)
	check(s.Ack(p.RecipientToken, p.DeliveryId))
	pending(0)
	check(s.Put(p, now))
	check(s.Purge(later))
	pending(0)
	q, e := media.New(s.DB, 400)
	check(e)
	m := &pb.MediaChunkUpload{MediaId: p.DeliveryId, Total: 2, Ciphertext: make([]byte, 64)}
	put := func(want uint32) {
		n, e := q.Upload(p.RecipientToken, m, now)
		check(e)
		if n != want {
			t.Fatal(n)
		}
	}
	put(1)
	put(1)
	m.Index++
	put(2)
	_, e = q.Get(m.MediaId, 1, now)
	check(e)
	m.Index = 0
	m.MediaId[0] = 1
	if _, e = q.Upload(p.RecipientToken, m, now); e == nil {
		t.Fatal("quota exceeded")
	}
	check(q.Complete(make([]byte, 16)))
	put(1)
	check(q.Purge(later))
	put(1)
}

func TestConcurrentQueueBatch(t *testing.T) {
	s := open(t)
	now := time.Now()
	owner := make([]byte, 32)
	var wg sync.WaitGroup
	const count = 24
	for i := range count {
		wg.Go(func() {
			id := make([]byte, 16)
			id[0] = byte(i)
			message := &pb.SealedEnvelope{RecipientToken: owner, DeliveryId: id, SealedBody: make([]byte, 400), ExpiresUnixMs: uint64(now.Add(time.Hour).UnixMilli())}
			if err := s.Put(message, now); err != nil {
				t.Error(err)
			}
		})
	}
	wg.Wait()
	rows, _, err := s.Pending(owner, nil, now)
	if err != nil || len(rows) != count {
		t.Fatalf("queued %d: %v", len(rows), err)
	}
	for i := range count {
		wg.Go(func() {
			id := make([]byte, 16)
			id[0] = byte(i)
			if err := s.Ack(owner, id); err != nil {
				t.Error(err)
			}
		})
	}
	wg.Wait()
	rows, _, err = s.Pending(owner, nil, now)
	if err != nil || len(rows) != 0 {
		t.Fatalf("remaining %d: %v", len(rows), err)
	}
}

func TestQueueWaitsForWriter(t *testing.T) {
	s := open(t)
	now := time.Now()
	owner := make([]byte, 32)
	put := func(id, body byte) error {
		p := &pb.SealedEnvelope{RecipientToken: owner, DeliveryId: make([]byte, 16),
			SealedBody: make([]byte, 400), ExpiresUnixMs: uint64(now.Add(time.Hour).UnixMilli()),
		}
		p.DeliveryId[0], p.SealedBody[0] = id, body
		return s.Put(p, now)
	}
	if err := put(0, 0); err != nil {
		t.Fatal(err)
	}
	writer, err := s.DB.Begin(true)
	if err != nil {
		t.Fatal(err)
	}
	defer writer.Rollback()
	first, conflict := make(chan error, 1), make(chan error, 1)
	go func() { first <- put(1, 0) }()
	waitFor := func(n int) {
		t.Helper()
		until := time.Now().Add(5 * time.Second)
		for time.Now().Before(until) {
			s.queueMu.Lock()
			ready := s.waiting != nil && len(s.waiting.writes) == n
			s.queueMu.Unlock()
			if ready {
				return
			}
			time.Sleep(time.Millisecond)
		}
		t.Fatalf("expected %d operations waiting on the same writer", n)
	}
	waitFor(1)
	time.Sleep(40 * time.Millisecond)
	go func() { conflict <- put(0, 1) }()
	waitFor(2)
	select {
	case <-first:
		t.Fatal("returned before commit")
	default:
	}
	if err := writer.Rollback(); err != nil {
		t.Fatal(err)
	}
	if err := <-first; err != nil {
		t.Fatal(err)
	}
	if err := <-conflict; err != ErrInvalid {
		t.Fatalf("conflicting payload: %v", err)
	}
	rows, _, err := s.Pending(owner, nil, now)
	if err != nil || len(rows) != 2 {
		t.Fatalf("queued %d: %v", len(rows), err)
	}
}

func TestQueueWriteFailure(t *testing.T) {
	s := open(t)
	if err := s.DB.Close(); err != nil {
		t.Fatal(err)
	}
	if err := s.Ack(make([]byte, 32), make([]byte, 16)); err != bolt.ErrDatabaseNotOpen {
		t.Fatalf("closed database: %v", err)
	}
	if s.waiting != nil {
		t.Fatal("failed transaction retained a pending batch")
	}
}
