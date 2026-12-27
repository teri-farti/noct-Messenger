package obfuscation

import (
	"bytes"
	"testing"
)

func TestFrames(t *testing.T) {
	for _, size := range []int{256, 512, 1024, 4096} {
		p := make([]byte, size-6)
		b, e := Frame(1, p, false)
		if e != nil || len(b) != size {
			t.Fatal(e)
		}
		k, out, e := Parse(b, false)
		if e != nil || !bytes.Equal(out, p) || k != 1 {
			t.Fatal("round trip")
		}
		b[4] = 255
		if _, _, e = Parse(b, false); e == nil {
			t.Fatal("oversized payload")
		}
	}
	if _, e := Frame(6, make([]byte, 4091), true); e == nil {
		t.Fatal("limit")
	}
}

func TestFrameReuse(t *testing.T) {
	var buf [4096]byte
	for _, size := range []int{4090, 1, 400, 0} {
		body := bytes.Repeat([]byte{22}, size)
		copy(buf[6:], body)
		k := byte(2)
		if size == 0 {
			k = 0
		}
		record, err := FrameInto(buf[:], k, buf[6:6+size], true)
		if err != nil || &record[0] != &buf[0] {
			t.Fatal("buffer not reused")
		}
		kind, got, err := Parse(record, true)
		if err != nil || kind != k || !bytes.Equal(got, body) {
			t.Fatal("reused payload changed")
		}
	}
}
