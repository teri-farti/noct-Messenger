package mux

import (
	"bytes"
	"crypto/ecdh"
	"crypto/tls"
	"encoding/binary"
	"errors"
	"os"
	"sync/atomic"
)

type keyPair struct {
	key  tls.EncryptedClientHelloKey
	list []byte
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
	off := 45 + suites + int(raw[44+suites])
	if off >= len(raw)-1 || raw[44+suites] == 0 || int(be.Uint16(raw[off:])) != len(raw)-off-2 {
		return errors.New("invalid ECH name or extensions")
	}
	list := append(be.AppendUint16(nil, uint16(len(raw))), raw...)
	e.current.Store(&keyPair{tls.EncryptedClientHelloKey{Config: raw, PrivateKey: priv, SendAsRetry: true}, list})
	return nil
}
func (e *ECH) Keys(*tls.ClientHelloInfo) ([]tls.EncryptedClientHelloKey, error) {
	if k := e.current.Load(); k != nil {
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
