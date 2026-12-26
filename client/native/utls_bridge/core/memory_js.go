package core

// The web worker owns one temporary SQLite database, with no filesystem
// bindings or native vault operations. Reuse the same transactional methods.
import (
	"context"
	"database/sql"
	"database/sql/driver"
	"io"
	"syscall/js"
)

type memoryDriver struct{}
type memoryDB struct{ db js.Value }
type result struct {
	statement js.Value
	columns   []string
}

func init() { sql.Register("noct-memory", memoryDriver{}) }
func BrowserSession() (*Vault, error) {
	db, e := sql.Open("noct-memory", "")
	if e != nil {
		return nil, e
	}
	db.SetMaxOpenConns(1)
	if _, e = db.Exec(schema); e != nil {
		db.Close()
		return nil, e
	}
	return &Vault{db: db, generation: 1}, nil
}
func (v *Vault) restore([]byte) error { return ErrInvalid }
func (v *Vault) flush() error {
	if v.file != nil {
		return ErrInvalid
	}
	return nil
}
func (memoryDriver) Open(string) (driver.Conn, error) {
	return &memoryDB{js.Global().Get("SQL").Get("Database").New()}, nil
}
func (c *memoryDB) Close() error                        { c.db.Call("close"); return nil }
func (c *memoryDB) Prepare(string) (driver.Stmt, error) { return nil, ErrInvalid }
func (c *memoryDB) Begin() (driver.Tx, error) {
	_, e := c.ExecContext(context.Background(), "BEGIN", nil)
	return c, e
}
func (c *memoryDB) Commit() error {
	_, e := c.ExecContext(context.Background(), "COMMIT", nil)
	return e
}
func (c *memoryDB) Rollback() error {
	_, e := c.ExecContext(context.Background(), "ROLLBACK", nil)
	return e
}
func guard(e *error) {
	if recover() != nil {
		*e = ErrInvalid
	}
}
func params(args []driver.NamedValue) []any {
	list := make([]any, len(args))
	for i, a := range args {
		switch b := a.Value.(type) {
		case []byte:
			u := js.Global().Get("Uint8Array").New(len(b))
			js.CopyBytesToJS(u, b)
			list[i] = u
		case bool:
			if b {
				list[i] = 1
			} else {
				list[i] = 0
			}
		case int64:
			list[i] = float64(b)
		default:
			list[i] = b
		}
	}
	return list
}
func (c *memoryDB) ExecContext(_ context.Context, q string, args []driver.NamedValue) (res driver.Result, e error) {
	defer guard(&e)
	if len(args) == 0 {
		c.db.Call("run", q)
	} else {
		c.db.Call("run", q, params(args))
	}
	return driver.RowsAffected(c.db.Call("getRowsModified").Int()), nil
}
func (c *memoryDB) QueryContext(_ context.Context, q string, args []driver.NamedValue) (rows driver.Rows, e error) {
	defer guard(&e)
	stmt := c.db.Call("prepare", q, params(args))
	names := stmt.Call("getColumnNames")
	r := &result{statement: stmt}
	for i := 0; i < names.Length(); i++ {
		r.columns = append(r.columns, names.Index(i).String())
	}
	return r, nil
}
func (r *result) Columns() []string { return r.columns }
func (r *result) Close() error      { r.statement.Call("free"); return nil }
func (r *result) Next(dst []driver.Value) (e error) {
	defer guard(&e)
	if !r.statement.Call("step").Bool() {
		return io.EOF
	}
	vs := r.statement.Call("get")
	for i := range dst {
		v := vs.Index(i)
		switch v.Type() {
		case js.TypeString:
			dst[i] = v.String()
		case js.TypeNumber:
			dst[i] = int64(v.Float())
		case js.TypeNull:
			dst[i] = nil
		case js.TypeObject:
			b := make([]byte, v.Length())
			js.CopyBytesToGo(b, v)
			dst[i] = b
		default:
			return ErrInvalid
		}
	}
	return nil
}
