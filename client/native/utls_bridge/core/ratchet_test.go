package core

import (
	"bytes"
	"testing"
	"time"
)

func TestRatchetBoundaries(t *testing.T) {
	a, b := NewIdentity(), NewIdentity()
	alice, h, e := initial(a, b.Bundle(0, 0), b.Pair())
	if e != nil {
		t.Fatal(e)
	}
	bob, e := respond(b, h, a.Pair())
	if e != nil {
		t.Fatal(e)
	}
	now := time.Now()
	m0, _ := alice.Encrypt([]byte("zero"))
	m1, _ := alice.Encrypt([]byte("one"))
	m2, _ := alice.Encrypt([]byte("two"))
	forged := bytes.Clone(m2)
	be.PutUint32(forged[36:], MaxSkipped+1)
	if _, e = bob.Decrypt(forged, now); e == nil {
		t.Fatal("gap")
	}
	if _, e = bob.Decrypt(m2, now); e != nil {
		t.Fatal(e)
	}
	forged = bytes.Clone(m1)
	forged[44] ^= 1
	if _, e = bob.Decrypt(forged, now); e == nil {
		t.Fatal("tamper")
	}
	if _, e = bob.Decrypt(m1, now); e != nil {
		t.Fatal(e)
	}
	if _, e = bob.Decrypt(m1, now); e == nil {
		t.Fatal("replay")
	}
	if _, e = bob.Decrypt(m0, now.Add(SkipTTL)); e == nil {
		t.Fatal("expired")
	}
	for j := range 10 {
		alice, bob = bob, alice
		msg, e := alice.Encrypt([]byte{byte(j)})
		if e != nil {
			t.Fatal(e)
		}
		out, e := bob.Decrypt(msg, now)
		if e != nil || !bytes.Equal(out, []byte{byte(j)}) {
			t.Fatal(e)
		}
	}
}
func TestRefill(t *testing.T) {
	i := NewIdentity()
	for _, id := range ids(i.DH)[:81] {
		delete(i.DH, id)
	}
	for _, id := range ids(i.PQ)[:81] {
		delete(i.PQ, id)
	}
	i.Refill()
	if len(i.DH) != 100 || len(i.PQ) != 100 || i.DH[3] != nil {
		t.Fatal("reused key")
	}
}
