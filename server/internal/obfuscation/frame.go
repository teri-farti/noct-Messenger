package obfuscation

import (
	"crypto/rand"
	"encoding/binary"
	"errors"
)

var ErrFrame = errors.New("invalid frame")

func Frame(kind byte, data []byte, fixed bool) ([]byte, error) {
	return FrameInto(nil, kind, data, fixed)
}

// FrameInto accepts a caller-owned buffer. Payloads may already be encoded at offset 6.
func FrameInto(dst []byte, kind byte, data []byte, fixed bool) ([]byte, error) {
	if kind > 6 || (kind == 0) != (len(data) == 0) || len(data) > 4090 {
		return nil, ErrFrame
	}
	size := 4096
	if !fixed {
		for _, n := range []int{256, 512, 1024, 4096} {
			if len(data)+6 <= n {
				size = n
				break
			}
		}
	}
	if cap(dst) < size {
		dst = make([]byte, size)
	}
	b := dst[:size]
	copy(b, []byte{'N', 'C', 1, kind})
	binary.BigEndian.PutUint16(b[4:], uint16(len(data)))
	copy(b[6:], data)
	rand.Read(b[6+len(data):])
	return b, nil
}
func Parse(b []byte, fixed bool) (byte, []byte, error) {
	if len(b) != 4096 && (fixed || len(b) != 256 && len(b) != 512 && len(b) != 1024) {
		return 0, nil, ErrFrame
	}
	k, n := b[3], int(binary.BigEndian.Uint16(b[4:]))
	if b[0] != 'N' || b[1] != 'C' || b[2] != 1 || k > 6 || (k == 0) != (n == 0) || n > len(b)-6 {
		return 0, nil, ErrFrame
	}
	return k, b[6 : 6+n], nil
}
