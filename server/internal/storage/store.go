package storage

import (
	"bytes"
	"encoding/binary"
	"errors"
	"sync"
	"time"

	bolt "go.etcd.io/bbolt"
	"google.golang.org/protobuf/proto"

	"github.com/teri-farti/noct-Messenger/server/internal/auth"
	pb "github.com/teri-farti/noct-Messenger/server/pkg/proto"
)

var ErrInvalid = errors.New("invalid request")
var ErrMissing = errors.New("not found")
var be = binary.BigEndian
var keys = []byte("keys")
var queue = []byte("queue")
var due = []byte("due")
var totals = []byte("limits")

type Store struct {
	DB      *bolt.DB
	queueMu sync.Mutex
	waiting *queueBatch
}

type queueBatch struct {
	writes []func(*bolt.Tx) error
	done   chan struct{}
	err    error
}

// Keep collecting requests while a previous writer is syncing to disk. A
// fixed timer alone can leave a backlog of small, separately synced batches.
// Each caller waits for the commit, including the caller that runs the batch.
func (s *Store) writeQueue(fn func(*bolt.Tx) error) error {
	s.queueMu.Lock()
	b := s.waiting
	leader := b == nil
	if leader {
		b = &queueBatch{done: make(chan struct{})}
		s.waiting = b
	}
	b.writes = append(b.writes, fn)
	if len(b.writes) == 512 {
		s.waiting = nil
	}
	s.queueMu.Unlock()
	if !leader {
		<-b.done
		return b.err
	}

	time.Sleep(8 * time.Millisecond)
	detach := func() {
		s.queueMu.Lock()
		if s.waiting == b {
			s.waiting = nil
		}
		s.queueMu.Unlock()
	}
	// Release waiters even if a callback panics and its writer unwinds.
	b.err = bolt.ErrTxClosed
	defer func() {
		if b.err != nil {
			// Update may fail to acquire a transaction, e.g. after Close.
			detach()
		}
		close(b.done)
	}()
	b.err = s.DB.Update(func(tx *bolt.Tx) error {
		detach()
		for _, write := range b.writes {
			if err := write(tx); err != nil {
				return err
			}
		}
		return nil
	})
	return b.err
}

func Open(path string) (*Store, error) {
	db, e := bolt.Open(path, 0600, &bolt.Options{Timeout: time.Second})
	if e != nil {
		return nil, e
	}
	e = db.Update(func(tx *bolt.Tx) error {
		for _, name := range [][]byte{keys, queue, due, totals} {
			if _, e := tx.CreateBucketIfNotExists(name); e != nil {
				return e
			}
		}
		return nil
	})
	if e != nil {
		db.Close()
		return nil, e
	}
	return &Store{DB: db}, nil
}

// Publish accepts monotonically increasing IDs. Watermarks survive consumption
// so resending the same pool on reconnect never reissues a one-time key.
func (s *Store) Publish(owner []byte, b *pb.PreKeyBundle) error {
	if auth.ValidateBundle(b) != nil || !bytes.Equal(owner, auth.Address(bytes.Join([][]byte{b.IdentityEd25519, b.IdentityX25519}, nil))) {
		return ErrInvalid
	}
	pub := proto.Clone(b).(*pb.PreKeyBundle)
	pub.OneTimePrekeyId = 0
	pub.OneTimePrekeyX25519 = nil
	pub.OneTimePrekeySig = nil
	pub.PqOneTimeId = 0
	pub.PqOneTimeKem768Pub = nil
	pub.PqOneTimeSig = nil
	base, e := proto.Marshal(pub)
	if e != nil {
		return e
	}
	return s.DB.Update(func(tx *bolt.Tx) error {
		account, e := tx.Bucket(keys).CreateBucketIfNotExists(owner)
		if e != nil {
			return e
		}
		if e = account.Put([]byte("base"), base); e != nil {
			return e
		}
		for _, p := range []struct {
			kind     byte
			id       uint32
			key, sig []byte
		}{{'d', b.OneTimePrekeyId, b.OneTimePrekeyX25519, b.OneTimePrekeySig}, {'p', b.PqOneTimeId, b.PqOneTimeKem768Pub, b.PqOneTimeSig}} {
			if p.id == 0 {
				continue
			}
			marker := []byte{p.kind}
			if last := account.Get(marker); last != nil && be.Uint32(last) >= p.id {
				continue
			}
			if account.Stats().KeyN >= 203 {
				return ErrInvalid
			}
			if e = account.Put(marker, be.AppendUint32(nil, p.id)); e != nil {
				return e
			}
			if e = account.Put(be.AppendUint32(marker, p.id), append(bytes.Clone(p.key), p.sig...)); e != nil {
				return e
			}
		}
		return nil
	})
}
func (s *Store) Take(owner []byte) (*pb.PreKeyBundle, error) {
	b := new(pb.PreKeyBundle)
	e := s.DB.Update(func(tx *bolt.Tx) error {
		a := tx.Bucket(keys).Bucket(owner)
		if a == nil {
			return ErrMissing
		}
		if e := proto.Unmarshal(a.Get([]byte("base")), b); e != nil {
			return e
		}
		for _, kind := range []byte{'d', 'p'} {
			c := a.Cursor()
			k, v := c.Seek([]byte{kind, 0})
			if len(k) != 5 || k[0] != kind {
				continue
			}
			if len(v) < 64 {
				return ErrInvalid
			}
			id, key, sig := be.Uint32(k[1:]), bytes.Clone(v[:len(v)-64]), bytes.Clone(v[len(v)-64:])
			if kind == 'd' {
				b.OneTimePrekeyId = id
				b.OneTimePrekeyX25519 = key
				b.OneTimePrekeySig = sig
			} else {
				b.PqOneTimeId = id
				b.PqOneTimeKem768Pub = key
				b.PqOneTimeSig = sig
			}
			if e := c.Delete(); e != nil {
				return e
			}
		}
		return nil
	})
	return b, e
}
func number(b *bolt.Bucket, k []byte) uint64 {
	if v := b.Get(k); len(v) == 8 {
		return be.Uint64(v)
	}
	return 0
}
func set(b *bolt.Bucket, k []byte, n uint64) error { return b.Put(k, be.AppendUint64(nil, n)) }

var global = []byte("global")

func (s *Store) Put(env *pb.SealedEnvelope, now time.Time) error {
	if len(env.GetDeliveryId()) != 16 || len(env.GetRecipientToken()) != 32 || len(env.SealedBody) < 32+40+128+84 || env.ExpiresUnixMs <= uint64(now.UnixMilli()) || env.ExpiresUnixMs > uint64(now.Add(7*24*time.Hour).UnixMilli()) {
		return ErrInvalid
	}
	data, e := proto.Marshal(env)
	if e != nil || len(data) > 4090 {
		return ErrInvalid
	}
	// Validation failures are local to the caller. Check before mutating
	// anything so an invalid item cannot roll back unrelated valid writes.
	var rejected error
	e = s.writeQueue(func(tx *bolt.Tx) error {
		q, lim := tx.Bucket(queue), tx.Bucket(totals)
		owner := env.RecipientToken
		k := append(bytes.Clone(owner), env.DeliveryId...)
		if old := q.Get(k); old != nil {
			if !bytes.Equal(old[8:], data) {
				rejected = ErrInvalid
			}
			return nil
		}
		n, total := number(lim, owner), number(lim, global)
		if n >= 2048 || total >= 500000 {
			rejected = ErrInvalid
			return nil
		}
		if e := set(lim, owner, n+1); e != nil {
			return e
		}
		if e := set(lim, global, total+1); e != nil {
			return e
		}
		expiry := be.AppendUint64(nil, env.ExpiresUnixMs)
		if e := q.Put(k, append(expiry, data...)); e != nil {
			return e
		}
		return tx.Bucket(due).Put(append(bytes.Clone(expiry), k...), nil)
	})
	if e != nil {
		return e
	}
	return rejected
}
func drop(tx *bolt.Tx, k []byte) error {
	q, lim := tx.Bucket(queue), tx.Bucket(totals)
	old := q.Get(k)
	if old == nil {
		return nil
	}
	if e := tx.Bucket(due).Delete(append(bytes.Clone(old[:8]), k...)); e != nil {
		return e
	}
	if e := q.Delete(k); e != nil {
		return e
	}
	if e := set(lim, global, number(lim, global)-1); e != nil {
		return e
	}
	if n := number(lim, k[:32]); n > 1 {
		return set(lim, k[:32], n-1)
	}
	return lim.Delete(k[:32])
}
func (s *Store) Ack(owner, id []byte) error {
	if len(owner) != 32 || len(id) != 16 {
		return ErrInvalid
	}
	return s.writeQueue(func(tx *bolt.Tx) error { return drop(tx, append(bytes.Clone(owner), id...)) })
}
func (s *Store) Purge(now time.Time) error {
	return s.DB.Update(func(tx *bolt.Tx) error {
		for range 1024 {
			k, _ := tx.Bucket(due).Cursor().First()
			if k == nil || be.Uint64(k) > uint64(now.UnixMilli()) {
				break
			}
			if e := drop(tx, bytes.Clone(k[8:])); e != nil {
				return e
			}
		}
		return nil
	})
}
func (s *Store) Pending(owner, after []byte, now time.Time) ([][]byte, []byte, error) {
	if len(owner) != 32 {
		return nil, nil, ErrInvalid
	}
	var out [][]byte
	var last []byte
	e := s.DB.View(func(tx *bolt.Tx) error {
		c := tx.Bucket(queue).Cursor()
		start := owner
		if len(after) > 0 {
			start = append(bytes.Clone(after), 0)
		}
		for k, v := c.Seek(start); k != nil && bytes.HasPrefix(k, owner); k, v = c.Next() {
			if be.Uint64(v) > uint64(now.UnixMilli()) {
				out = append(out, bytes.Clone(v[8:]))
			}
			if len(out) == 32 {
				last = bytes.Clone(k)
				break
			}
		}
		return nil
	})
	return out, last, e
}
