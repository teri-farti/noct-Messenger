package mux

import (
	"bytes"
	"crypto/ecdh"
	"crypto/tls"
	"encoding/binary"
	"errors"
	"os"
	"sync/atomic"
	"time"
)

type keyPair struct {
	key      tls.EncryptedClientHelloKey
	list     []byte
	previous *tls.EncryptedClientHelloKey
	until    time.Time
}
type ECH struct{ current atomic.Pointer[keyPair] }

// Reload accepts one raw X25519 ECHConfig, never a partial file pair.
// On error both the published list and the serving key stay unchanged.
func (e *ECH) Reload(confFile, keyFile string) error {
	raw, err := os.ReadFile(confFile)
	if err != nil {
		return err
	}
	priv, err := os.ReadFile(keyFile)
	if err != nil {
		return err
	}
	key, err := ecdh.X25519().NewPrivateKey(priv)
	be := binary.BigEndian
	if err != nil || len(raw) < 51 || len(raw) > 3500 || be.Uint16(raw) != 0xfe0d || int(be.Uint16(raw[2:])) != len(raw)-4 || be.Uint16(raw[5:]) != 32 || be.Uint16(raw[7:]) != 32 || !bytes.Equal(key.PublicKey().Bytes(), raw[9:41]) {
		return errors.New("invalid ECH key pair")
	}
	suites := int(be.Uint16(raw[41:]))
	if suites < 4 || suites%4 != 0 || len(raw) < 47+suites {
		return errors.New("invalid ECH suites")
	}
	supported := false
	for i := 43; i < 43+suites; i += 4 {
		if be.Uint16(raw[i:]) == 1 && be.Uint16(raw[i+2:]) >= 1 && be.Uint16(raw[i+2:]) <= 3 {
			supported = true
		}
	}
	if !supported {
		return errors.New("unsupported ECH suites")
	}
	off := 45 + suites + int(raw[44+suites])
	if off >= len(raw)-1 || raw[44+suites] == 0 || int(be.Uint16(raw[off:])) != len(raw)-off-2 {
		return errors.New("invalid ECH name or extensions")
	}
	list := append(be.AppendUint16(nil, uint16(len(raw))), raw...)
	next := &keyPair{key: tls.EncryptedClientHelloKey{Config: raw, PrivateKey: priv, SendAsRetry: true}, list: list}
	if old := e.current.Load(); old != nil {
		if bytes.Equal(old.list, list) {
			if old.previous == nil || time.Now().Before(old.until) {
				return nil
			}
		} else {
			if old.key.Config[4] == raw[4] {
				return errors.New("ECH rotation requires a fresh config ID")
			}
			before := old.key
			before.SendAsRetry = false
			next.previous = &before
			next.until = time.Now().Add(24 * time.Hour)
		}
	}
	e.current.Store(next)
	return nil
}
func (e *ECH) Keys(*tls.ClientHelloInfo) ([]tls.EncryptedClientHelloKey, error) {
	if k := e.current.Load(); k != nil {
		if k.previous != nil && time.Now().Before(k.until) {
			return []tls.EncryptedClientHelloKey{k.key, *k.previous}, nil
		}
		return []tls.EncryptedClientHelloKey{k.key}, nil
	}
	return []tls.EncryptedClientHelloKey{}, nil
}
func (e *ECH) List() []byte {
	if k := e.current.Load(); k != nil {
		return bytes.Clone(k.list)
	}
	return nil
}
