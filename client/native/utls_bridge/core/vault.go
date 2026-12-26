package core

import (
	"bytes"
	"context"
	"database/sql"
	"errors"
	"os"
	"path/filepath"
	"time"

	sqlite "github.com/mattn/go-sqlite3"
	"golang.org/x/crypto/argon2"
)

var ErrPIN = errors.New("invalid PIN")

const reserve = 4096
const wrapSize = 16 + 24 + 32 + 16

// A Vault is confined to the serialized native command dispatcher. One writer per directory.
type Vault struct {
	file       *os.File
	key        []byte
	arena      int64
	Decoy      bool
	generation uint64
	db         *sql.DB
	refilled   bool
}

func (v *Vault) Close() {
	clear(v.key)
	if v.db != nil {
		v.db.Close()
		v.db = nil
	}
	if v.file != nil {
		v.file.Close()
		v.file = nil
	}
}

func pinKey(pin, salt []byte) []byte { return argon2.IDKey(pin, salt, 3, 64*1024, 4, 32) }
func wrap(pin, key []byte, n byte) []byte {
	salt := random(16)
	k := pinKey(pin, salt)
	defer clear(k)
	return join(salt, encrypt(k, key, []byte{n}))
}
func Create(dir string, mib int, pins [][]byte) ([]byte, error) {
	return Enroll(dir, mib, pins, false)
}
func Enroll(dir string, mib int, pins [][]byte, notes bool) ([]byte, error) {
	if (mib != 64 && mib != 128) || len(pins) != 3 {
		return nil, ErrInvalid
	}
	for n, p := range pins {
		if len(p) < 6 || len(p) > 128 {
			return nil, ErrInvalid
		}
		for _, q := range pins[:n] {
			if bytes.Equal(p, q) {
				return nil, ErrInvalid
			}
		}
	}
	f, e := os.OpenFile(filepath.Join(dir, "vault.bin"), os.O_CREATE|os.O_EXCL|os.O_RDWR, 0600)
	if e != nil {
		return nil, e
	}
	defer f.Close()
	for range mib {
		if _, e = f.Write(random(1 << 20)); e != nil {
			return nil, e
		}
	}
	real, other := random(32), random(32)
	defer clear(real)
	defer clear(other)
	for j, key := range [][]byte{real, other, other} {
		if _, e = f.WriteAt(wrap(pins[j], key, byte(j)), int64(j*wrapSize)); e != nil {
			return nil, e
		}
	}
	for j, k := range [][]byte{real, other} {
		v := &Vault{file: f, key: k, arena: int64(mib << 19), Decoy: j == 1}
		if e = v.restore(nil); e != nil {
			return nil, e
		}
		e = v.Update(func(tx *sql.Tx) error {
			_, err := tx.Exec(schema)
			if err != nil {
				return err
			}
			if v.Decoy {
				_, err = tx.Exec("INSERT INTO notes(body) VALUES ('Shopping list'), ('Remember to water the plants')")
				if err == nil && notes {
					err = save(tx, "next-note", time.Now().Add(7*24*time.Hour).Unix())
				}
			}
			return err
		})
		if v.db != nil {
			v.db.Close()
		}
		if e != nil {
			return nil, e
		}
	}
	return fingerprint(f)
}
func fingerprint(f *os.File) ([]byte, error) {
	b := make([]byte, wrapSize*2)
	_, e := f.ReadAt(b, wrapSize)
	return digest(b), e
}
func checked(dir string, id []byte) (*os.File, int64, error) {
	path := filepath.Join(dir, "vault.bin")
	st, e := os.Lstat(path)
	if e != nil || !st.Mode().IsRegular() || (st.Size() != 64<<20 && st.Size() != 128<<20) {
		return nil, 0, ErrInvalid
	}
	f, e := os.OpenFile(path, os.O_RDWR, 0)
	if e != nil {
		return nil, 0, e
	}
	current, e := fingerprint(f)
	if e != nil || !bytes.Equal(current, id) {
		f.Close()
		return nil, 0, ErrInvalid
	}
	return f, st.Size() / 2, nil
}
func ErasePrimary(dir string, id []byte) error {
	f, _, e := checked(dir, id)
	if e != nil {
		return e
	}
	defer f.Close()
	return erase(f)
}
func erase(f *os.File) error {
	if _, e := f.WriteAt(random(wrapSize), 0); e != nil {
		return e
	}
	return f.Sync()
}

func Unlock(dir string, id, pin []byte) (*Vault, error) {
	f, size, e := checked(dir, id)
	if e != nil {
		return nil, e
	}
	v := &Vault{file: f, arena: size}
	success := false
	defer func() {
		if !success {
			v.Close()
		}
	}()
	var match int
	for n := range 3 {
		b := make([]byte, wrapSize)
		if _, e = f.ReadAt(b, int64(n*wrapSize)); e != nil {
			return nil, e
		}
		k := pinKey(pin, b[:16])
		key, err := decrypt(k, b[16:], []byte{byte(n)})
		clear(k)
		if err == nil {
			match = n
			v.key = key
		}
	}
	if v.key == nil {
		return nil, ErrPIN
	}
	v.Decoy = match != 0
	if match == 2 {
		if e = erase(f); e != nil {
			return nil, e
		}
	}
	var latest []byte
	defer func() { clear(latest) }()
	for bank := range 2 {
		data, version, err := v.readBank(bank)
		if err != nil {
			return nil, err
		}
		if version > v.generation {
			clear(latest)
			latest = data
			v.generation = version
		} else {
			clear(data)
		}
	}
	if latest == nil {
		return nil, ErrInvalid
	}
	if e = v.restore(latest); e != nil {
		return nil, e
	}
	success = true
	return v, nil
}

func (v *Vault) bank(n int) (int64, int64, []byte) {
	size := (v.arena - reserve) / 2
	off := reserve + size*int64(n)
	if v.Decoy {
		off += v.arena
	}
	return off, size, be.AppendUint64(nil, uint64(off))
}

// Each commit first syncs a fresh ciphertext in the inactive bank. The final
// authenticated descriptor commits its length, generation and ciphertext hash.
const descriptor = 40 + 8 + 4 + 32

func (v *Vault) readBank(n int) ([]byte, uint64, error) {
	off, size, ad := v.bank(n)
	header := make([]byte, descriptor)
	if _, e := v.file.ReadAt(header, off); e != nil {
		return nil, 0, e
	}
	meta, e := decrypt(v.key, header, ad)
	if e != nil {
		return nil, 0, nil
	}
	length := int64(be.Uint32(meta[8:]))
	if length < 40 || length > size-descriptor {
		return nil, 0, ErrInvalid
	}
	body := make([]byte, length)
	if _, e = v.file.ReadAt(body, off+descriptor); e != nil {
		return nil, 0, e
	}
	if !bytes.Equal(digest(body), meta[12:]) {
		return nil, 0, nil
	}
	raw, e := decrypt(v.key, body, join(ad, meta[:8]))
	return raw, be.Uint64(meta), e
}
func (v *Vault) flush() error {
	var raw []byte
	e := useConn(v.db, func(c *sqlite.SQLiteConn) error { var err error; raw, err = c.Serialize(""); return err })
	if e != nil {
		return e
	}
	defer clear(raw)
	v.generation++
	off, size, ad := v.bank(int(v.generation % 2))
	if int64(len(raw)+40+descriptor) > size {
		return errors.New("profile full")
	}
	gen := be.AppendUint64(nil, v.generation)
	body := encrypt(v.key, raw, join(ad, gen))
	if _, e = v.file.WriteAt(body, off+descriptor); e != nil {
		return e
	}
	if e = v.file.Sync(); e != nil {
		return e
	}
	h := encrypt(v.key, join(gen, u32(uint32(len(body))), digest(body)), ad)
	if _, e = v.file.WriteAt(h, off); e != nil {
		return e
	}
	return v.file.Sync()
}

const schema = `
CREATE TABLE state(k TEXT PRIMARY KEY, v BLOB NOT NULL);
CREATE TABLE notes(id INTEGER PRIMARY KEY,body TEXT NOT NULL);
CREATE TABLE pending_outbox(id BLOB PRIMARY KEY, data BLOB NOT NULL, expires INTEGER NOT NULL);
CREATE TABLE inbox(id BLOB PRIMARY KEY,peer BLOB NOT NULL, data BLOB,expires INTEGER NOT NULL);
` + historySchema
const historySchema = `
CREATE TABLE IF NOT EXISTS scheduled(id INTEGER PRIMARY KEY);
CREATE TABLE IF NOT EXISTS sent(id BLOB PRIMARY KEY,peer BLOB NOT NULL, data BLOB,expires INTEGER NOT NULL);
CREATE TABLE IF NOT EXISTS recalled(peer BLOB NOT NULL,id BLOB NOT NULL,expires INTEGER NOT NULL,PRIMARY KEY(peer,id));
CREATE INDEX IF NOT EXISTS received_peer ON inbox(peer,expires);
CREATE INDEX IF NOT EXISTS sent_peer ON sent(peer,expires);
`

func useConn(db *sql.DB, fn func(*sqlite.SQLiteConn) error) error {
	c, e := db.Conn(context.Background())
	if e != nil {
		return e
	}
	defer c.Close()
	return c.Raw(func(raw any) error { return fn(raw.(*sqlite.SQLiteConn)) })
}
func (v *Vault) restore(raw []byte) error {
	db, e := sql.Open("sqlite3", ":memory:")
	if e != nil {
		return e
	}
	db.SetMaxOpenConns(1)
	v.db = db
	if raw != nil {
		// sqlite3_deserialize in this driver has a fixed buffer. Copy to a
		// growable in-memory DB using SQLite's backup API before making writes.
		src, e := sql.Open("sqlite3", ":memory:")
		if e != nil {
			return e
		}
		defer src.Close()
		e = useConn(src, func(from *sqlite.SQLiteConn) error {
			if e := from.Deserialize(raw, ""); e != nil {
				return e
			}
			return useConn(db, func(to *sqlite.SQLiteConn) error {
				b, e := to.Backup("main", from, "main")
				if e != nil {
					return e
				}
				done, e := b.Step(-1)
				end := b.Finish()
				if e != nil {
					return e
				}
				if !done {
					return ErrInvalid
				}
				return end
			})
		})
		if e != nil {
			return e
		}
	}
	_, e = db.Exec("PRAGMA journal_mode=MEMORY; PRAGMA temp_store=MEMORY; PRAGMA mmap_size=0; PRAGMA secure_delete=ON; PRAGMA trusted_schema=OFF;")
	if e == nil && raw != nil {
		_, e = db.Exec(historySchema)
	}
	return e
}
func (v *Vault) Update(fn func(*sql.Tx) error) error {
	if v.db == nil {
		return ErrInvalid
	}
	tx, e := v.db.Begin()
	if e != nil {
		return e
	}
	defer tx.Rollback()
	if v.generation != 0 {
		now := time.Now().UnixMilli()
		for _, q := range []string{"DELETE FROM inbox WHERE expires<=?", "DELETE FROM sent WHERE expires<=?", "DELETE FROM pending_outbox WHERE expires<=?", "DELETE FROM recalled WHERE expires<=?"} {
			if _, e = tx.Exec(q, now); e != nil {
				return e
			}
		}
	}
	if e = fn(tx); e != nil {
		return e
	}
	if e = tx.Commit(); e != nil {
		return e
	}
	if e = v.flush(); e != nil {
		v.Close()
	}
	return e
}
func (v *Vault) Note(now time.Time) error {
	if !v.Decoy {
		return ErrInvalid
	}
	return v.Update(func(tx *sql.Tx) error {
		_, e := tx.Exec("INSERT INTO notes(body) VALUES (?)", "Week of "+now.Format("02 Jan 2006")+" — groceries, laundry, plants")
		if e == nil {
			_, e = tx.Exec(`INSERT INTO scheduled VALUES(last_insert_rowid());
				DELETE FROM notes WHERE id IN (SELECT id FROM scheduled ORDER BY id DESC LIMIT -1 OFFSET 32);
				DELETE FROM scheduled WHERE id NOT IN (SELECT id FROM notes);`)
		}
		if e != nil {
			return e
		}
		return save(tx, "next-note", now.Add(7*24*time.Hour).Unix())
	})
}

// Tick never retains a PIN. On the first authorized session after a missed
// interval, generate one note and start a fresh interval.
func (v *Vault) Tick(now time.Time) (int64, error) {
	if v.db == nil || !v.Decoy {
		return 0, ErrInvalid
	}
	var due int64
	if e := load(v.db, "next-note", &due); errors.Is(e, sql.ErrNoRows) {
		return 0, nil
	} else if e != nil {
		return 0, e
	}
	if due <= now.Unix() {
		if e := v.Note(now); e != nil {
			return 0, e
		}
		return int64(7 * 24 * time.Hour / time.Second), nil
	}
	return due - now.Unix(), nil
}
