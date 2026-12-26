package core

import (
	"bytes"
	"crypto/hmac"
	"crypto/sha256"
	"encoding/hex"
	"maps"
	"math"
	"time"
)

const MaxSkipped = 512
const SkipTTL = 7 * 24 * time.Hour

type SkippedKey struct {
	Key   []byte
	Until int64
}
type Session struct {
	Root, Local, Remote, Send, Receive, AD []byte
	NS, NR, PN                             uint32
	Skipped                                map[string]SkippedKey
}

func (s *Session) wipe() {
	if s == nil {
		return
	}
	clear(s.Root)
	clear(s.Local)
	clear(s.Send)
	clear(s.Receive)
	for _, k := range s.Skipped {
		clear(k.Key)
	}
}

func (s *Session) step() ([]byte, error) {
	shared, e := dh(s.Local, s.Remote)
	if e != nil {
		return nil, ErrInvalid
	}
	defer clear(shared)
	keys := derive(shared, s.Root, "Ratchet", 64)
	s.Root = keys[:32:32]
	return keys[32:], nil
}
func advance(chain *[]byte) []byte {
	mac := hmac.New(sha256.New, *chain)
	mac.Write([]byte{1})
	key := mac.Sum(nil)
	mac.Reset()
	mac.Write([]byte{2})
	*chain = mac.Sum(nil)
	return key
}
func (s *Session) Encrypt(body []byte) ([]byte, error) {
	if len(s.Send) != 32 || s.NS == math.MaxUint32 {
		return nil, ErrInvalid
	}
	header := join(public(s.Local), u32(s.PN), u32(s.NS))
	k := advance(&s.Send)
	defer clear(k)
	s.NS++
	return join(header, encrypt(k, body, join(s.AD, header))), nil
}

func skippedID(remote []byte, n uint32) string { return hex.EncodeToString(join(remote, u32(n))) }
func (s *Session) skip(to uint32, now time.Time) error {
	if to < s.NR || to-s.NR > uint32(MaxSkipped-len(s.Skipped)) || (to > s.NR && s.Receive == nil) {
		return ErrInvalid
	}
	for ; s.NR < to; s.NR++ {
		s.Skipped[skippedID(s.Remote, s.NR)] = SkippedKey{advance(&s.Receive), now.Add(SkipTTL).Unix()}
	}
	return nil
}

// Decrypt stages all changes until authentication succeeds, including skipped-key removal.
func (s *Session) Decrypt(packet []byte, now time.Time) ([]byte, error) {
	if len(packet) < 80 {
		return nil, ErrInvalid
	}
	next := *s
	next.Skipped = maps.Clone(s.Skipped)
	for id, k := range next.Skipped {
		if k.Until <= now.Unix() {
			delete(next.Skipped, id)
		}
	}
	body, e := next.open(packet, now)
	if e == nil {
		for id, k := range s.Skipped {
			if _, ok := next.Skipped[id]; !ok {
				clear(k.Key)
			}
		}
		*s = next
	}
	return body, e
}
func (s *Session) open(packet []byte, now time.Time) ([]byte, error) {
	remote, pn, n := packet[:32], be.Uint32(packet[32:]), be.Uint32(packet[36:])
	if n == math.MaxUint32 {
		return nil, ErrInvalid
	}
	ad := join(s.AD, packet[:40])
	id := skippedID(remote, n)
	if old, ok := s.Skipped[id]; ok {
		delete(s.Skipped, id)
		return decrypt(old.Key, packet[40:], ad)
	}
	if !bytes.Equal(remote, s.Remote) {
		if e := s.skip(pn, now); e != nil {
			return nil, e
		}
		s.PN, s.NS, s.NR = s.NS, 0, 0
		s.Remote = bytes.Clone(remote)
		var e error
		s.Receive, e = s.step()
		if e != nil {
			return nil, e
		}
		s.Local = random(32)
		s.Send, e = s.step()
		if e != nil {
			return nil, e
		}
	}
	if e := s.skip(n, now); e != nil || s.Receive == nil {
		return nil, ErrInvalid
	}
	k := advance(&s.Receive)
	defer clear(k)
	s.NR++
	return decrypt(k, packet[40:], ad)
}
