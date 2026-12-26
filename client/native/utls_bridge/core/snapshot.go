//go:build !js

package core

import (
	"context"
	"database/sql"
	"errors"
	sqlite "github.com/mattn/go-sqlite3"
)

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
		var migrated int
		e = db.QueryRow("SELECT count(*) FROM sqlite_master WHERE name='timeline'").Scan(&migrated)
		if e == nil {
			_, e = db.Exec(historySchema)
		}
		if e == nil && migrated == 0 {
			_, e = db.Exec(`INSERT OR IGNORE INTO timeline(peer,id,sent)
 SELECT peer,id,0 FROM inbox WHERE data IS NOT NULL UNION ALL SELECT peer,id,1 FROM sent WHERE data IS NOT NULL`)
		}
	}
	return e
}
