.PHONY: test-chaos test-netem
test-chaos: proto
	go -C server test -tags=noctload -run '^TestChatAndTURN$$' -count=1 -v ./internal/transport
	@if command -v docker >/dev/null 2>&1 && docker info >/dev/null 2>&1; then $(MAKE) test-netem; else echo "SKIP Docker netem unavailable (make test-netem requires a Linux Docker daemon)"; fi

test-netem: proto
	docker build -f tests/network_chaos/Dockerfile -t noct-netem-test .
	docker run --rm --network none --cap-add NET_ADMIN noct-netem-test
