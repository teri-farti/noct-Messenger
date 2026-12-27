package transport

import (
	"bytes"
	"testing"

	"github.com/teri-farti/noct-Messenger/server/internal/obfuscation"
	pb "github.com/teri-farti/noct-Messenger/server/pkg/proto"
	"google.golang.org/protobuf/proto"
)

// Compare the allocation cost of the same serialized envelope before socket I/O.
func BenchmarkEncodeEnvelope(b *testing.B) {
	p := &pb.SealedEnvelope{RecipientToken: make([]byte, 32), DeliveryId: make([]byte, 16),
		SealedBody: make([]byte, 400), ExpiresUnixMs: 1800000000000,
	}
	b.Run("separate", func(b *testing.B) {
		b.ReportAllocs()
		for b.Loop() {
			data, err := proto.Marshal(p)
			if err != nil {
				b.Fatal(err)
			}
			if _, err := obfuscation.Frame(1, data, true); err != nil {
				b.Fatal(err)
			}
		}
	})
	b.Run("pooled", func(b *testing.B) {
		b.ReportAllocs()
		for b.Loop() {
			buf := frames.Get().(*[4096]byte)
			data, err := (proto.MarshalOptions{}).MarshalAppend(buf[6:6], p)
			if err != nil {
				b.Fatal(err)
			}
			_, err = obfuscation.FrameInto(buf[:], 1, data, true)
			putFrame(buf)
			if err != nil {
				b.Fatal(err)
			}
		}
	})
}

// Vary application data while keeping records within the wire contract.
func FuzzRecordRoundTrip(f *testing.F) {
	f.Add([]byte("binary payload"), uint32(12), true)
	f.Add([]byte{}, uint32(0), false)
	f.Fuzz(func(t *testing.T, payload []byte, index uint32, fixed bool) {
		if len(payload) > 3900 {
			return
		}
		original := &pb.MediaChunkUpload{MediaId: make([]byte, 16), Index: index % 65536, Total: 65536, Ciphertext: payload}
		data, err := proto.Marshal(original)
		if err != nil {
			t.Fatal(err)
		}
		frame, err := obfuscation.Frame(3, data, fixed)
		if err != nil {
			t.Fatal(err)
		}
		kind, raw, err := obfuscation.Parse(frame, fixed)
		if err != nil || kind != 3 || !bytes.Equal(raw, data) {
			t.Fatal("record changed")
		}
		var decoded pb.MediaChunkUpload
		if proto.Unmarshal(raw, &decoded) != nil || !proto.Equal(original, &decoded) {
			t.Fatal("payload changed")
		}
	})
}

func FuzzHandshakeEncoding(f *testing.F) {
	f.Add([]byte("fixture"), uint32(1))
	f.Fuzz(func(t *testing.T, body []byte, index uint32) {
		if len(body) > 2048 {
			return
		}
		h := &pb.PqxdhInitHeader{PqKem768Ciphertext: body, PqPrekeyId: index, PqOneTime: index%2 == 1}
		data, err := proto.Marshal(h)
		if err != nil {
			t.Fatal(err)
		}
		var out pb.PqxdhInitHeader
		if proto.Unmarshal(data, &out) != nil || !proto.Equal(h, &out) {
			t.Fatal("header changed")
		}
	})
}
