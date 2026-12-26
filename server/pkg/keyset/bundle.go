package keyset

import (
	"crypto/ed25519"
	"crypto/mlkem"
	"encoding/binary"
	"errors"

	pb "github.com/teri-farti/noct-Messenger/server/pkg/proto"
	"golang.org/x/crypto/curve25519"
)

// ValidateBundle checks encoding and signatures. Identity trust is a caller decision.
func ValidateBundle(b *pb.PreKeyBundle) error {
	invalid := errors.New("invalid prekey bundle")
	if b == nil || len(b.IdentityEd25519) != ed25519.PublicKeySize || len(b.IdentityX25519) != curve25519.PointSize {
		return invalid
	}
	check := func(kind byte, id uint32, key, sig []byte) bool {
		if id == 0 {
			return false
		}
		if kind == 2 || kind == 3 {
			if _, err := mlkem.NewEncapsulationKey768(key); err != nil {
				return false
			}
		} else if len(key) != curve25519.PointSize {
			return false
		}
		data := append([]byte("noct1"), kind)
		data = append(data, b.IdentityX25519...)
		data = binary.BigEndian.AppendUint32(data, id)
		return ed25519.Verify(b.IdentityEd25519, append(data, key...), sig)
	}
	if !check(1, b.SignedPrekeyId, b.SignedPrekeyX25519, b.SignedPrekeySig) || !check(2, b.PqLastResortId, b.PqLastResortKem768Pub, b.PqLastResortSig) {
		return invalid
	}
	if b.PqOneTimeId != 0 || len(b.PqOneTimeKem768Pub)+len(b.PqOneTimeSig) > 0 {
		if !check(3, b.PqOneTimeId, b.PqOneTimeKem768Pub, b.PqOneTimeSig) {
			return invalid
		}
	}
	if b.OneTimePrekeyId != 0 || len(b.OneTimePrekeyX25519)+len(b.OneTimePrekeySig) > 0 {
		if !check(4, b.OneTimePrekeyId, b.OneTimePrekeyX25519, b.OneTimePrekeySig) {
			return invalid
		}
	}
	return nil
}
