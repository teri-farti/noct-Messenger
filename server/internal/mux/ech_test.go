package mux

import (
	"bytes"
	"crypto/ecdh"
	"crypto/rand"
	"encoding/binary"
	"os"
	"testing"
)

func TestReload(t *testing.T) {
	dir := t.TempDir()
	configFile, keyFile := dir+"/config", dir+"/key"
	e := new(ECH)
	create := func(id byte) ([]byte, []byte) {
		key, err := ecdh.X25519().GenerateKey(rand.Reader)
		if err != nil {
			t.Fatal(err)
		}
		name := "public.example.org"
		contents := append([]byte{id, 0, 32, 0, 32}, key.PublicKey().Bytes()...)
		contents = append(contents, 0, 4, 0, 1, 0, 1, 0, byte(len(name)))
		contents = append(append(contents, name...), 0, 0)
		return append(binary.BigEndian.AppendUint16([]byte{0xfe, 0x0d}, uint16(len(contents))), contents...), key.Bytes()
	}
	write := func(path string, data []byte) {
		if err := os.WriteFile(path, data, 0600); err != nil {
			t.Fatal(err)
		}
	}
	conf, key := create(1)
	write(configFile, conf)
	write(keyFile, key)
	if err := e.Reload(configFile, keyFile); err != nil {
		t.Fatal(err)
	}
	first := e.List()
	conf, key = create(2)
	write(configFile, conf)
	if e.Reload(configFile, keyFile) == nil || !bytes.Equal(first, e.List()) {
		t.Fatal("mixed pair replaced active key")
	}
	write(keyFile, key)
	if err := e.Reload(configFile, keyFile); err != nil {
		t.Fatal(err)
	}
	keys, err := e.Keys(nil)
	if err != nil || len(keys) != 2 || !keys[0].SendAsRetry || keys[1].SendAsRetry || !bytes.Equal(e.List()[2:], conf) || !bytes.Equal(keys[1].Config, first[2:]) {
		t.Fatal("rotation lost grace key")
	}
}
