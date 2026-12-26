package core

import (
	"bytes"
	"crypto/ed25519"
	pb "github.com/teri-farti/noct-Messenger/server/pkg/proto"
	"time"
)

func address(pair []byte) []byte { return digest([]byte("Noct/Address/v1"), pair) }
func envelopeAD(env *pb.SealedEnvelope, ep []byte) []byte {
	return join([]byte("Noct/Envelope/v1"), env.RecipientToken, env.DeliveryId, be.AppendUint64(nil, env.ExpiresUnixMs), ep)
}

func (i *Identity) seal(peer, id, inner []byte, expiry uint64) (*pb.SealedEnvelope, error) {
	if len(peer) != 64 || len(id) != 16 {
		return nil, ErrInvalid
	}
	eph := random(32)
	defer clear(eph)
	ep := public(eph)
	shared, e := dh(eph, peer[32:])
	if e != nil {
		return nil, e
	}
	defer clear(shared)
	env := &pb.SealedEnvelope{RecipientToken: address(peer), DeliveryId: id, ExpiresUnixMs: expiry}
	ad := envelopeAD(env, ep)
	key := derive(shared, digest(ad), "Sealed", 32)
	defer clear(key)
	message := join(i.Pair(), inner)
	sig := ed25519.Sign(i.Ed, join(ad, message))
	env.SealedBody = join(ep, encrypt(key, join(sig, message), ad))
	return env, nil
}

func (i *Identity) unseal(env *pb.SealedEnvelope, now time.Time) ([]byte, []byte, error) {
	if env.ExpiresUnixMs <= uint64(now.UnixMilli()) || env.ExpiresUnixMs > uint64(now.Add(7*24*time.Hour+5*time.Minute).UnixMilli()) || len(env.DeliveryId) != 16 || !bytes.Equal(env.RecipientToken, address(i.Pair())) || len(env.SealedBody) < 32+40+128+4+80 {
		return nil, nil, ErrInvalid
	}
	ep := env.SealedBody[:32]
	shared, e := dh(i.IK, ep)
	if e != nil {
		return nil, nil, e
	}
	defer clear(shared)
	ad := envelopeAD(env, ep)
	key := derive(shared, digest(ad), "Sealed", 32)
	defer clear(key)
	body, e := decrypt(key, env.SealedBody[32:], ad)
	if e != nil || !ed25519.Verify(body[64:96], join(ad, body[64:]), body[:64]) {
		return nil, nil, ErrInvalid
	}
	return body[64:128], body[128:], nil
}
