.PHONY: test-load
test-load: proto
	go -C server test -tags=noctload -run '^TestLocalLoad$$' -count=1 -timeout=3m -v ./internal/transport
