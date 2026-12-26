package auth

import (
	"crypto/ed25519"
	"crypto/sha256"
	"encoding/binary"
	pb "github.com/teri-farti/noct-Messenger/server/pkg/proto"
	"math/bits"
	"sync"
	"time"
)

func Address(pair []byte) []byte {
	h := sha256.Sum256(append([]byte("Noct/Address/v1"), pair...))
	return h[:]
}

func Verify(nonce []byte, c *pb.RelayControl, difficulty int) bool {
	if len(nonce) != 32 || len(c.GetId()) != 64 || c.Op != pb.RelayControl_LOGIN || difficulty < 1 || difficulty > 28 {
		return false
	}
	// Bind both public keys and the proof to this single-use challenge.
	h := sha256.New()
	h.Write(nonce)
	h.Write(c.Id)
	h.Write(binary.BigEndian.AppendUint64(nil, c.Counter))
	if bits.LeadingZeros32(binary.BigEndian.Uint32(h.Sum(nil))) < difficulty {
		return false
	}
	msg := append([]byte("Noct/Auth/v1"), nonce...)
	return ed25519.Verify(c.Id[:32], append(msg, c.Id...), c.Proof)
}

type Bucket struct {
	mu                    sync.Mutex
	last                  time.Time
	stock, rate, capacity float64
}

func NewBucket(rate, burst int) *Bucket {
	return &Bucket{last: time.Now(), stock: float64(burst), rate: float64(rate), capacity: float64(burst)}
}
func (b *Bucket) Allow() bool {
	b.mu.Lock()
	defer b.mu.Unlock()
	now := time.Now()
	b.stock = min(b.capacity, b.stock+now.Sub(b.last).Seconds()*b.rate)
	b.last = now
	if b.stock < 1 {
		return false
	}
	b.stock--
	return true
}
