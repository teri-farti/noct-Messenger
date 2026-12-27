package core

import (
	"bytes"
	"math/rand/v2"
	"testing"
	"time"
)

// Each run uses fresh session state and exercises both sides of a DH turn.
func TestSessionDelivery(t *testing.T) {
	a, b := NewIdentity(), NewIdentity()
	defer a.wipe()
	defer b.wipe()
	now := time.Now()
	rng := rand.New(rand.NewPCG(45, 76))
	for run := range 2 {
		alice, h, e := initial(a, b.Bundle(0, 0), b.Pair())
		if e != nil {
			t.Fatal(e)
		}
		bob, e := respond(b, h, a.Pair())
		if e != nil {
			t.Fatal(e)
		}
		send := func(s *Session, body []byte) []byte {
			t.Helper()
			packet, err := s.Encrypt(body)
			if err != nil {
				t.Fatal(err)
			}
			return packet
		}
		receive := func(s *Session, packet, body []byte) {
			t.Helper()
			got, err := s.Decrypt(packet, now)
			if err != nil || !bytes.Equal(got, body) {
				t.Fatalf("session %d: delivery failed: %v", run, err)
			}
		}
		packets := make([][]byte, 1000)
		for j := range packets {
			packets[j] = send(alice, u32(uint32(j)))
		}
		// Hold 100 messages while the first reply crosses the outbound batch.
		receive(bob, packets[100], u32(100))
		reply := send(bob, []byte("reply"))
		receive(alice, reply, []byte("reply"))
		for block := range 5 {
			for _, offset := range rng.Perm(200) {
				j := block*200 + offset
				if j == 100 {
					continue
				}
				receive(bob, packets[j], u32(uint32(j)))
				if j%37 == 0 {
					if _, err := bob.Decrypt(packets[j], now); err == nil {
						t.Fatal("duplicate delivered")
					}
				}
			}
		}
		receive(bob, send(alice, []byte("next")), []byte("next"))
		if len(bob.Skipped) != 0 {
			t.Fatal("missing deliveries")
		}
		alice.wipe()
		bob.wipe()
	}
}
