package core

import (
	"bytes"
	"crypto/ed25519"
	"database/sql"
	"encoding/hex"
	"encoding/json"
	"errors"
	"time"

	pb "github.com/teri-farti/noct-Messenger/server/pkg/proto"
	"google.golang.org/protobuf/proto"
)

type conversation struct {
	Ratchet *Session
	Initial []byte
	Pending bool
}

func load(q interface{ QueryRow(string, ...any) *sql.Row }, key string, dst any) error {
	var b []byte
	if e := q.QueryRow("SELECT v FROM state WHERE k=?", key).Scan(&b); e != nil {
		return e
	}
	defer clear(b)
	return json.Unmarshal(b, dst)
}
func save(tx *sql.Tx, key string, value any) error {
	b, e := json.Marshal(value)
	if e != nil {
		return e
	}
	defer clear(b)
	_, e = tx.Exec("INSERT OR REPLACE INTO state VALUES(?,?)", key, b)
	return e
}
func (v *Vault) identity() (*Identity, error) {
	if v.db == nil {
		return nil, ErrInvalid
	}
	var i Identity
	e := load(v.db, "keys", &i)
	if errors.Is(e, sql.ErrNoRows) {
		fresh := NewIdentity()
		return fresh, v.Update(func(tx *sql.Tx) error { return save(tx, "keys", fresh) })
	}
	return &i, e
}
func (v *Vault) Pair() ([]byte, error) {
	i, e := v.identity()
	if e != nil {
		return nil, e
	}
	return i.Pair(), nil
}
func (v *Vault) Sign(domain string, b []byte) ([]byte, error) {
	if domain != "Auth" && domain != "Invite" || domain == "Auth" && len(b) != 32 {
		return nil, ErrInvalid
	}
	i, e := v.identity()
	if e != nil {
		return nil, e
	}
	if domain == "Auth" {
		b = join(b, i.Pair())
	}
	return ed25519.Sign(i.Ed, join([]byte("Noct/"+domain+"/v1"), b)), nil
}
func (v *Vault) Bundles() ([][]byte, error) {
	i, e := v.identity()
	if e != nil {
		return nil, e
	}
	d, p := ids(i.DH), ids(i.PQ)
	out := make([][]byte, max(len(d), len(p), 1))
	for j := range out {
		var a, b uint32
		if j < len(d) {
			a = d[j]
		}
		if j < len(p) {
			b = p[j]
		}
		out[j], e = proto.Marshal(i.Bundle(a, b))
		if e != nil {
			return nil, e
		}
	}
	return out, nil
}
func thread(peer []byte) string { return "session/" + hex.EncodeToString(peer) }

func (v *Vault) Send(peer, bundle, data []byte, expires int64) ([]byte, error) {
	var p pb.DecryptedPayload
	now := time.Now()
	if len(peer) != 64 || len(data) > 3900 || proto.Unmarshal(data, &p) != nil || len(p.MessageId) != 16 || p.Content == nil || expires <= now.UnixMilli() || expires > now.Add(7*24*time.Hour).UnixMilli() {
		return nil, ErrInvalid
	}
	i, e := v.identity()
	if e != nil {
		return nil, e
	}
	var out []byte
	e = v.Update(func(tx *sql.Tx) error {
		var c conversation
		e := load(tx, thread(peer), &c)
		if errors.Is(e, sql.ErrNoRows) {
			var b pb.PreKeyBundle
			if proto.Unmarshal(bundle, &b) != nil {
				return ErrInvalid
			}
			s, h, e := initial(i, &b, peer)
			if e != nil {
				return e
			}
			c.Ratchet = s
			c.Pending = true
			c.Initial, e = proto.Marshal(h)
			if e != nil {
				return e
			}
		} else if e != nil {
			return e
		}
		var header []byte
		if c.Pending {
			header = c.Initial
		}
		packet, e := c.Ratchet.Encrypt(data)
		if e != nil {
			return e
		}
		env, e := i.seal(peer, p.MessageId, join(u32(uint32(len(header))), header, packet), uint64(expires))
		if e != nil {
			return e
		}
		out, e = proto.Marshal(env)
		if e != nil || len(out) > 4090 {
			return ErrInvalid
		}
		if _, e = tx.Exec("INSERT INTO pending_outbox VALUES(?,?,?)", p.MessageId, out, expires); e != nil {
			return e
		}
		return save(tx, thread(peer), &c)
	})
	if e != nil {
		return nil, e
	}
	return out, nil
}

// Receive binds sender to a caller-confirmed identity pair. A replay of an
// already committed delivery is acknowledged without returning plaintext twice.
func (v *Vault) Receive(trusted, data []byte, now time.Time) ([]byte, error) {
	var env pb.SealedEnvelope
	if len(data) > 4090 || proto.Unmarshal(data, &env) != nil {
		return nil, ErrInvalid
	}
	i, e := v.identity()
	if e != nil {
		return nil, e
	}
	peer, body, e := i.unseal(&env, now)
	if e != nil || !bytes.Equal(peer, trusted) {
		return nil, ErrInvalid
	}
	n := int(be.Uint32(body))
	if n < 0 || n > len(body)-4-80 {
		return nil, ErrInvalid
	}
	raw := body[4 : 4+n]
	var plain []byte
	e = v.Update(func(tx *sql.Tx) error {
		var seen bool
		if e := tx.QueryRow("SELECT EXISTS(SELECT 1 FROM inbox WHERE id=? AND peer=?)", env.DeliveryId, peer).Scan(&seen); e != nil || seen {
			return e
		}
		var c conversation
		e := load(tx, thread(peer), &c)
		var h pb.PqxdhInitHeader
		fresh := errors.Is(e, sql.ErrNoRows)
		if fresh {
			if n == 0 || proto.Unmarshal(raw, &h) != nil {
				return ErrInvalid
			}
			c.Initial = raw
			c.Ratchet, e = respond(i, &h, peer)
		} else if n != 0 && !bytes.Equal(raw, c.Initial) {
			return ErrInvalid
		}
		if e != nil {
			return e
		}
		plain, e = c.Ratchet.Decrypt(body[4+n:], now)
		if e != nil {
			return e
		}
		var p pb.DecryptedPayload
		if proto.Unmarshal(plain, &p) != nil || !bytes.Equal(p.MessageId, env.DeliveryId) || p.Content == nil {
			return ErrInvalid
		}
		if fresh {
			delete(i.DH, h.OneTimePrekeyId)
			if h.PqOneTime {
				delete(i.PQ, h.PqPrekeyId)
			}
			i.Refill()
			if e = save(tx, "keys", i); e != nil {
				return e
			}
		}
		c.Pending = false
		if e = save(tx, thread(peer), &c); e != nil {
			return e
		}
		if d := p.GetDestruct(); d != nil {
			if _, e = tx.Exec("UPDATE inbox SET data=NULL WHERE id=? AND peer=?", d.MessageId, peer); e != nil {
				return e
			}
		}
		_, e = tx.Exec("INSERT INTO inbox VALUES(?,?,?,?)", p.MessageId, peer, plain, env.ExpiresUnixMs)
		return e
	})
	if e != nil {
		return nil, e
	}
	return plain, nil
}
func (v *Vault) Pending() ([][]byte, error) {
	if v.db == nil {
		return nil, ErrInvalid
	}
	rows, e := v.db.Query("SELECT data FROM pending_outbox WHERE expires>? ORDER BY rowid LIMIT 128", time.Now().UnixMilli())
	if e != nil {
		return nil, e
	}
	defer rows.Close()
	list := make([][]byte, 0)
	for rows.Next() {
		var b []byte
		if e = rows.Scan(&b); e != nil {
			return nil, e
		}
		list = append(list, b)
	}
	return list, rows.Err()
}
func (v *Vault) Ack(id []byte) error {
	return v.Update(func(tx *sql.Tx) error {
		now := time.Now().UnixMilli()
		if _, e := tx.Exec("DELETE FROM pending_outbox WHERE id=? OR expires<=?", id, now); e != nil {
			return e
		}
		_, e := tx.Exec("DELETE FROM inbox WHERE expires<=?", now)
		return e
	})
}
