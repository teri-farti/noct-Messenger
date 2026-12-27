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
		if err := v.Update(func(tx *sql.Tx) error { return save(tx, "keys", fresh) }); err != nil {
			fresh.wipe()
			return nil, err
		}
		return fresh, nil
	}
	if e != nil {
		i.wipe()
		return nil, e
	}
	return &i, e
}
func (v *Vault) Pair() ([]byte, error) {
	i, e := v.identity()
	if e != nil {
		return nil, e
	}
	defer i.wipe()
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
	defer i.wipe()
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
	defer i.wipe()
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
	defer i.wipe()
	var out []byte
	e = v.Update(func(tx *sql.Tx) error {
		var c conversation
		defer func() { c.Ratchet.wipe() }()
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
		if d := p.GetDestruct(); d != nil {
			if len(d.MessageId) != 16 {
				return ErrInvalid
			}
			if _, e = tx.Exec("UPDATE sent SET data=NULL WHERE id=? AND peer=?", d.MessageId, peer); e != nil {
				return e
			}
		}
		if _, e = tx.Exec("INSERT INTO sent VALUES(?,?,?,?)", p.MessageId, peer, data, expires); e != nil {
			return e
		}
		if e = indexPayload(tx, &p, peer, true); e != nil {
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
	defer i.wipe()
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
		defer func() { c.Ratchet.wipe() }()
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
			clear(i.DH[h.OneTimePrekeyId])
			delete(i.DH, h.OneTimePrekeyId)
			if h.PqOneTime {
				clear(i.PQ[h.PqPrekeyId])
				delete(i.PQ, h.PqPrekeyId)
			}
			before := i.Next
			i.Refill()
			v.refilled = v.refilled || i.Next != before
			if e = save(tx, "keys", i); e != nil {
				return e
			}
		}
		c.Pending = false
		if e = save(tx, thread(peer), &c); e != nil {
			return e
		}
		if d := p.GetDestruct(); d != nil {
			if len(d.MessageId) != 16 {
				return ErrInvalid
			}
			// A recall can arrive before its target. Keep the tombstone for
			// the maximum transport lifetime, scoped to this verified peer.
			if _, e = tx.Exec("INSERT OR REPLACE INTO recalled VALUES(?,?,?)", peer, d.MessageId, now.Add(7*24*time.Hour).UnixMilli()); e != nil {
				return e
			}
			if _, e = tx.Exec("UPDATE inbox SET data=NULL WHERE id=? AND peer=?", d.MessageId, peer); e != nil {
				return e
			}
		}
		var removed bool
		if e = tx.QueryRow("SELECT EXISTS(SELECT 1 FROM recalled WHERE peer=? AND id=?)", peer, p.MessageId).Scan(&removed); e != nil {
			return e
		}
		if removed {
			clear(plain)
			plain = nil
		}
		_, e = tx.Exec("INSERT INTO inbox VALUES(?,?,?,?)", p.MessageId, peer, plain, env.ExpiresUnixMs)
		if e == nil && plain != nil {
			return indexPayload(tx, &p, peer, false)
		}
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
	return v.AckMany([][]byte{id})
}

// A batch is committed as a single authenticated snapshot.
func (v *Vault) AckMany(ids [][]byte) error {
	if len(ids) == 0 || len(ids) > 128 {
		return ErrInvalid
	}
	for _, id := range ids {
		if len(id) != 16 {
			return ErrInvalid
		}
	}
	return v.Update(func(tx *sql.Tx) error {
		for _, id := range ids {
			if _, err := tx.Exec("DELETE FROM pending_outbox WHERE id=?", id); err != nil {
				return err
			}
		}
		return nil
	})
}

func (v *Vault) Refilled() bool { return v.refilled }
func (v *Vault) Published()     { v.refilled = false }

// Sender returns a signature-verified pair for contact lookup only. Receive
// still requires a trusted identity and authenticates the ratcheted payload.
func (v *Vault) Sender(data []byte) ([]byte, error) {
	var env pb.SealedEnvelope
	if len(data) > 4090 || proto.Unmarshal(data, &env) != nil {
		return nil, ErrInvalid
	}
	i, e := v.identity()
	if e != nil {
		return nil, e
	}
	defer i.wipe()
	peer, _, e := i.unseal(&env, time.Now())
	return peer, e
}
func (v *Vault) History(peer []byte, outgoing bool) ([][]byte, error) {
	if v.db == nil || len(peer) != 64 {
		return nil, ErrInvalid
	}
	q := "SELECT data FROM inbox WHERE peer=? AND expires>? AND data IS NOT NULL ORDER BY rowid DESC LIMIT 100"
	if outgoing {
		q = "SELECT data FROM sent WHERE peer=? AND expires>? AND data IS NOT NULL ORDER BY rowid DESC LIMIT 100"
	}
	rows, e := v.db.Query(q, peer, time.Now().UnixMilli())
	if e != nil {
		return nil, e
	}
	defer rows.Close()
	out := make([][]byte, 0)
	for rows.Next() {
		var raw []byte
		if e = rows.Scan(&raw); e != nil {
			return nil, e
		}
		out = append(out, raw)
	}
	return out, rows.Err()
}
func (v *Vault) Notes() ([]string, error) {
	if v.db == nil {
		return nil, ErrInvalid
	}
	rows, e := v.db.Query("SELECT body FROM notes ORDER BY id DESC LIMIT 40")
	if e != nil {
		return nil, e
	}
	defer rows.Close()
	out := make([]string, 0)
	for rows.Next() {
		var s string
		if e = rows.Scan(&s); e != nil {
			return nil, e
		}
		out = append(out, s)
	}
	return out, rows.Err()
}
func (v *Vault) AddNote(text []byte) error {
	if len(text) == 0 || len(text) > 4096 {
		return ErrInvalid
	}
	return v.Update(func(tx *sql.Tx) error {
		_, e := tx.Exec("INSERT INTO notes(body) VALUES(?)", string(text))
		return e
	})
}
func (v *Vault) HasSession(peer []byte) (bool, error) {
	if v.db == nil || len(peer) != 64 {
		return false, ErrInvalid
	}
	var exists bool
	e := v.db.QueryRow("SELECT EXISTS(SELECT 1 FROM state WHERE k=?)", thread(peer)).Scan(&exists)
	return exists, e
}
