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
