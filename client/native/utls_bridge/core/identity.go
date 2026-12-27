// Package core runs in the native client. Long-lived private keys never cross the C ABI.
package core

import (
	"bytes"
	"crypto/ed25519"
	"crypto/hkdf"
	"crypto/mlkem"
	"crypto/rand"
	"crypto/sha256"
	"encoding/binary"
	"errors"
	"fmt"
	"math/big"
	"slices"

	pb "github.com/teri-farti/noct-Messenger/server/pkg/proto"
	"golang.org/x/crypto/chacha20poly1305"
	"golang.org/x/crypto/curve25519"
)

var ErrInvalid = errors.New("invalid or unauthenticated input")
var be = binary.BigEndian

func random(n int) []byte     { b := make([]byte, n); rand.Read(b); return b }
func join(b ...[]byte) []byte { return bytes.Join(b, nil) }
func u32(n uint32) []byte     { return be.AppendUint32(nil, n) }
func digest(b ...[]byte) []byte {
	// Snapshot bodies already occupy one contiguous buffer.
	if len(b) == 1 {
		a := sha256.Sum256(b[0])
		return a[:]
	}
	a := sha256.Sum256(join(b...))
	return a[:]
}
func derive(input, salt []byte, label string, n int) []byte {
	// All lengths and labels are protocol constants below HKDF's output bound.
	k, _ := hkdf.Key(sha256.New, input, salt, "Noct/"+label+"/v1", n)
	return k
}
func dh(key, peer []byte) ([]byte, error) { return curve25519.X25519(key, peer) }
func public(key []byte) []byte            { p, _ := dh(key, curve25519.Basepoint); return p }
func encrypt(key, data, ad []byte) []byte {
	a, _ := chacha20poly1305.NewX(key)
	nonce := random(a.NonceSize())
	return a.Seal(nonce, nonce, data, ad)
}
func decrypt(key, data, ad []byte) ([]byte, error) {
	a, e := chacha20poly1305.NewX(key)
	if e != nil || len(data) < 40 {
		return nil, ErrInvalid
	}
	return a.Open(nil, data[:24], data[24:], ad)
}

type Identity struct {
	Ed, IK, SPK, Last []byte
	DH, PQ            map[uint32][]byte
	Next              uint32
}

func NewIdentity() *Identity {
	seed := random(ed25519.SeedSize)
	defer clear(seed)
	i := &Identity{Ed: ed25519.NewKeyFromSeed(seed), IK: random(32), SPK: random(32), Last: random(mlkem.SeedSize), Next: 3, DH: map[uint32][]byte{}, PQ: map[uint32][]byte{}}
	i.Refill()
	return i
}
func (i *Identity) wipe() {
	clear(i.Ed)
	clear(i.IK)
	clear(i.SPK)
	clear(i.Last)
	for _, k := range i.DH {
		clear(k)
	}
	for _, k := range i.PQ {
		clear(k)
	}
}
func (i *Identity) Pair() []byte { return join(i.Ed[32:], public(i.IK)) }
func (i *Identity) Refill() {
	if len(i.DH) < 20 {
		for len(i.DH) < 100 && i.Next != 0 {
			i.DH[i.Next] = random(32)
			i.Next++
		}
	}
	if len(i.PQ) < 20 {
		for len(i.PQ) < 100 && i.Next != 0 {
			i.PQ[i.Next] = random(mlkem.SeedSize)
			i.Next++
		}
	}
}

func kemPub(seed []byte) []byte {
	k, _ := mlkem.NewDecapsulationKey768(seed)
	return k.EncapsulationKey().Bytes()
}
func (i *Identity) Bundle(d, p uint32) *pb.PreKeyBundle {
	x := public(i.IK)
	sign := func(t byte, id uint32, key []byte) []byte {
		return ed25519.Sign(i.Ed, join([]byte("noct1"), []byte{t}, x, u32(id), key))
	}
	b := &pb.PreKeyBundle{IdentityEd25519: i.Ed[32:], IdentityX25519: x, SignedPrekeyId: 1, SignedPrekeyX25519: public(i.SPK), PqLastResortId: 2, PqLastResortKem768Pub: kemPub(i.Last)}
	b.SignedPrekeySig = sign(1, 1, b.SignedPrekeyX25519)
	b.PqLastResortSig = sign(2, 2, b.PqLastResortKem768Pub)
	if k := i.DH[d]; k != nil {
		b.OneTimePrekeyId = d
		b.OneTimePrekeyX25519 = public(k)
		b.OneTimePrekeySig = sign(4, d, b.OneTimePrekeyX25519)
	}
	if k := i.PQ[p]; k != nil {
		b.PqOneTimeId = p
		b.PqOneTimeKem768Pub = kemPub(k)
		b.PqOneTimeSig = sign(3, p, b.PqOneTimeKem768Pub)
	}
	return b
}

func SafetyNumber(a, b []byte) (string, error) {
	if len(a) != 64 || len(b) != 64 || bytes.Equal(a, b) {
		return "", ErrInvalid
	}
	if bytes.Compare(a, b) > 0 {
		a, b = b, a
	}
	h := digest([]byte("Noct/Safety/v1"), a, b)
	symbols := []rune("🐱🐶🐭🐹🐰🦊🐻🐼🐸🐵🐧🐦🦁🐮🐷🐨")
	s := fmt.Sprintf("%060d ", new(big.Int).SetBytes(h[:24]))
	for _, v := range h[24:28] {
		s += string(symbols[v&15])
	}
	return s, nil
}

func ids(pool map[uint32][]byte) []uint32 {
	var out []uint32
	for k := range pool {
		out = append(out, k)
	}
	slices.Sort(out)
	return out
}
