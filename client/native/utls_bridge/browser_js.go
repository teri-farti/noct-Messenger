package main

import (
	"encoding/json"
	"github.com/teri-farti/noct-Messenger/client/native/utls_bridge/core"
	"syscall/js"
)

func main() {
	v, e := core.BrowserSession()
	if e != nil {
		panic("No in-memory database")
	}
	js.Global().Set("invokeNoct", js.FuncOf(func(_ js.Value, args []js.Value) any {
		var r request
		if len(args) != 1 || len(args[0].String()) > 1<<20 || json.Unmarshal([]byte(args[0].String()), &r) != nil {
			return nil
		}
		var result any
		var err error
		switch r.Op {
		case "work":
			result, err = solve(&r)
		case "stagePin", "commitPin", "primary", "tick", "setActivity", "activity":
			return nil
		default:
			result, err = mounted(v, &r)
		}
		if err != nil {
			return nil
		}
		out, e := json.Marshal(result)
		if e != nil {
			return nil
		}
		return string(out)
	}))
	select {}
}
