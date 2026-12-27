package media

import (
	"bytes"
	"encoding/binary"
	"errors"
	"time"

	pb "github.com/teri-farti/noct-Messenger/server/pkg/proto"
	bolt "go.etcd.io/bbolt"
)

const DefaultQuota = 4_000_000_000

var ErrMedia = errors.New("media request rejected")
var bucket = []byte("media")
var expiry = []byte("expiry")
var usage = []byte("bytes")
var be = binary.BigEndian

// Each record is keyed by a random 128-bit capability. The value of the
// 16-byte key stores expiry, total chunks, next index, charged bytes and owner.
// Chunks have a 4-byte index suffix. Quota and data commit together.
type Quota struct {
	DB    *bolt.DB
	Limit uint64
}

func New(db *bolt.DB, limit uint64) (*Quota, error) {
	if limit > DefaultQuota {
		return nil, ErrMedia
	}
	if limit == 0 {
		limit = DefaultQuota
	}
	e := db.Update(func(tx *bolt.Tx) error {
		if _, e := tx.CreateBucketIfNotExists(expiry); e != nil {
			return e
		}
		_, e := tx.CreateBucketIfNotExists(bucket)
		return e
	})
	return &Quota{db, limit}, e
}
func key(id []byte, n uint32) []byte { return be.AppendUint32(bytes.Clone(id), n) }
func used(b *bolt.Bucket) uint64 {
	if v := b.Get(usage); len(v) == 8 {
		return be.Uint64(v)
	}
	return 0
}
func (q *Quota) Upload(owner []byte, p *pb.MediaChunkUpload, now time.Time) (uint32, error) {
	if len(owner) != 32 || len(p.GetMediaId()) != 16 || len(p.Ciphertext) < 16 || len(p.Ciphertext) > 3900 || p.Index >= p.Total || p.Total > 65536 {
		return 0, ErrMedia
	}
	id := p.MediaId
	var next uint32
	e := q.DB.Update(func(tx *bolt.Tx) error {
		b := tx.Bucket(bucket)
		m := bytes.Clone(b.Get(id))
		if m == nil {
			if p.Index != 0 {
				return ErrMedia
			}
			m = make([]byte, 56)
			be.PutUint64(m, uint64(now.Add(48*time.Hour).Unix()))
			be.PutUint32(m[8:], p.Total)
			copy(m[24:], owner)
			if e := tx.Bucket(expiry).Put(append(bytes.Clone(m[:8]), id...), nil); e != nil {
				return e
			}
		}
		if !bytes.Equal(m[24:], owner) || be.Uint32(m[8:]) != p.Total || be.Uint64(m) <= uint64(now.Unix()) {
			return ErrMedia
		}
		next = be.Uint32(m[12:])
		if p.Index < next && bytes.Equal(b.Get(key(id, p.Index)), p.Ciphertext) {
			return nil
		}
		if p.Index != next {
			return ErrMedia
		}
		cost := uint64(len(p.Ciphertext)) + 64
		if p.Index == 0 {
			cost += 128
		}
		total := used(b)
		if cost > q.Limit || total > q.Limit-cost {
			return ErrMedia
		}
		next++
		be.PutUint32(m[12:], next)
		be.PutUint64(m[16:], be.Uint64(m[16:])+cost)
		if e := b.Put(usage, be.AppendUint64(nil, total+cost)); e != nil {
			return e
		}
		if e := b.Put(id, m); e != nil {
			return e
		}
		return b.Put(key(id, p.Index), p.Ciphertext)
	})
	return next, e
}
func (q *Quota) Get(id []byte, index uint32, now time.Time) (*pb.MediaChunkUpload, error) {
	if len(id) != 16 {
		return nil, ErrMedia
	}
	chunk := &pb.MediaChunkUpload{MediaId: id, Index: index}
	e := q.DB.View(func(tx *bolt.Tx) error {
		b := tx.Bucket(bucket)
		m := b.Get(id)
		if m == nil || be.Uint64(m) <= uint64(now.Unix()) || be.Uint32(m[12:]) != be.Uint32(m[8:]) || index >= be.Uint32(m[8:]) {
			return ErrMedia
		}
		chunk.Total = be.Uint32(m[8:])
		chunk.Ciphertext = bytes.Clone(b.Get(key(id, index)))
		if chunk.Ciphertext == nil {
			return ErrMedia
		}
		return nil
	})
	return chunk, e
}
func remove(tx *bolt.Tx, id []byte, complete bool) error {
	b := tx.Bucket(bucket)
	m := b.Get(id)
	if m == nil {
		return nil
	}
	if complete && be.Uint32(m[12:]) != be.Uint32(m[8:]) {
		return ErrMedia
	}
	if e := tx.Bucket(expiry).Delete(append(bytes.Clone(m[:8]), id...)); e != nil {
		return e
	}
	if e := b.Put(usage, be.AppendUint64(nil, used(b)-be.Uint64(m[16:]))); e != nil {
		return e
	}
	for n := range be.Uint32(m[12:]) {
		if e := b.Delete(key(id, n)); e != nil {
			return e
		}
	}
	return b.Delete(id)
}
func (q *Quota) Complete(id []byte) error {
	if len(id) != 16 {
		return ErrMedia
	}
	return q.DB.Update(func(tx *bolt.Tx) error { return remove(tx, id, true) })
}
func (q *Quota) Purge(now time.Time) error {
	return q.DB.Update(func(tx *bolt.Tx) error {
		for range 64 {
			k, _ := tx.Bucket(expiry).Cursor().First()
			if k == nil || be.Uint64(k) > uint64(now.Unix()) {
				break
			}
			if e := remove(tx, bytes.Clone(k[8:]), false); e != nil {
				return e
			}
		}
		return nil
	})
}
