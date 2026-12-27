package auth

import (
	"crypto/ed25519"
	"crypto/mlkem"
	"crypto/rand"
	"encoding/binary"
	"testing"

	pb "github.com/teri-farti/noct-Messenger/server/pkg/proto"
)

func TestBundle(t *testing.T) {
	pub, priv, err := ed25519.GenerateKey(rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	kem, err := mlkem.GenerateKey768()
	if err != nil {
		t.Fatal(err)
	}
	b := &pb.PreKeyBundle{IdentityEd25519: pub, IdentityX25519: randBytes(), SignedPrekeyX25519: randBytes(), SignedPrekeyId: 1, PqLastResortId: 2, PqLastResortKem768Pub: kem.EncapsulationKey().Bytes()}
	sign := func(kind byte, id uint32, key []byte) []byte {
		input := append([]byte{'n', 'o', 'c', 't', '1', kind}, b.IdentityX25519...)
		input = binary.BigEndian.AppendUint32(input, id)
		return ed25519.Sign(priv, append(input, key...))
	}
	b.SignedPrekeySig = sign(1, 1, b.SignedPrekeyX25519)
	b.PqLastResortSig = sign(2, 2, b.PqLastResortKem768Pub)
	if err := ValidateBundle(b); err != nil {
		t.Fatal(err)
	}
	for _, sig := range [][]byte{b.SignedPrekeySig, b.PqLastResortSig} {
		sig[0] ^= 1
		if ValidateBundle(b) == nil {
			t.Fatal("changed prekey signature accepted")
		}
		sig[0] ^= 1
	}
	b.PqOneTimeId = 3
	if ValidateBundle(b) == nil {
		t.Fatal("incomplete tuple accepted")
	}
	b.PqOneTimeId = 0
	b.SignedPrekeyId++
	if ValidateBundle(b) == nil {
		t.Fatal("altered identifier accepted")
	}
}

func randBytes() []byte {
	out := make([]byte, 32)
	rand.Read(out)
	return out
}
