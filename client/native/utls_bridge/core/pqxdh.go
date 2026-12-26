package core

import (
	"bytes"
	"crypto/mlkem"

	"github.com/teri-farti/noct-Messenger/server/pkg/keyset"
	pb "github.com/teri-farti/noct-Messenger/server/pkg/proto"
)

func initial(i *Identity, b *pb.PreKeyBundle, peer []byte) (*Session, *pb.PqxdhInitHeader, error) {
	if keyset.ValidateBundle(b) != nil || !bytes.Equal(peer, join(b.IdentityEd25519, b.IdentityX25519)) {
		return nil, nil, ErrInvalid
	}
	ek := random(32)
	defer clear(ek)
	id, p := b.PqLastResortId, b.PqLastResortKem768Pub
	once := b.PqOneTimeId != 0
	if once {
		id, p = b.PqOneTimeId, b.PqOneTimeKem768Pub
	}
	kem, e := mlkem.NewEncapsulationKey768(p)
	if e != nil {
		return nil, nil, e
	}
	ss, ct := kem.Encapsulate()
	defer clear(ss)
	h := &pb.PqxdhInitHeader{IdentityEd25519: i.Ed[32:], IdentityX25519: public(i.IK), EphemeralX25519: public(ek), SignedPrekeyId: b.SignedPrekeyId, OneTimePrekeyId: b.OneTimePrekeyId, PqPrekeyId: id, PqOneTime: once, PqKem768Ciphertext: ct}
	s, e := combine(h, peer, ss, i.IK, b.SignedPrekeyX25519, ek, b.IdentityX25519, ek, b.SignedPrekeyX25519, ek, b.OneTimePrekeyX25519)
	if e != nil {
		return nil, nil, e
	}
	s.Local = random(32)
	s.Remote = b.SignedPrekeyX25519
	s.Send, e = s.step()
	return s, h, e
}

func respond(i *Identity, h *pb.PqxdhInitHeader, peer []byte) (*Session, error) {
	if len(h.IdentityEd25519) != 32 || len(h.IdentityX25519) != 32 || !bytes.Equal(peer, join(h.IdentityEd25519, h.IdentityX25519)) || h.SignedPrekeyId != 1 || len(h.EphemeralX25519) != 32 {
		return nil, ErrInvalid
	}
	seed := i.Last
	if h.PqOneTime {
		seed = i.PQ[h.PqPrekeyId]
	} else if h.PqPrekeyId != 2 {
		return nil, ErrInvalid
	}
	k, e := mlkem.NewDecapsulationKey768(seed)
	if e != nil {
		return nil, ErrInvalid
	}
	ss, e := k.Decapsulate(h.PqKem768Ciphertext)
	if e != nil {
		return nil, ErrInvalid
	}
	defer clear(ss)
	s, e := combine(h, i.Pair(), ss, i.SPK, h.IdentityX25519, i.IK, h.EphemeralX25519, i.SPK, h.EphemeralX25519, i.DH[h.OneTimePrekeyId], h.EphemeralX25519)
	if e != nil {
		return nil, e
	}
	s.Local = bytes.Clone(i.SPK)
	return s, nil
}

func combine(h *pb.PqxdhInitHeader, b, ss []byte, pairs ...[]byte) (*Session, error) {
	ikm := make([]byte, 32, 192)
	for j := range ikm {
		ikm[j] = 255
	}
	defer clear(ikm[:cap(ikm)])
	if h.OneTimePrekeyId == 0 {
		pairs = pairs[:6]
	}
	for j := 0; j < len(pairs); j += 2 {
		d, e := dh(pairs[j], pairs[j+1])
		if e != nil {
			return nil, ErrInvalid
		}
		ikm = append(ikm, d...)
		clear(d)
	}
	ikm = append(ikm, ss...)
	t := byte(2)
	if h.PqOneTime {
		t = 3
	}
	ad := join(h.IdentityEd25519, h.IdentityX25519, b, h.EphemeralX25519, u32(h.SignedPrekeyId), u32(h.OneTimePrekeyId), u32(h.PqPrekeyId), []byte{t}, h.PqKem768Ciphertext)
	return &Session{Root: derive(ikm, make([]byte, 32), "PQXDH", 32), AD: ad, Skipped: map[string]SkippedKey{}}, nil
}
