SHELL := sh
FLUTTER := flutter
ifeq ($(OS),Windows_NT)
FLUTTER := flutter.bat
endif
PROTOC ?= protoc
SCHEMAS := proto/bridge.proto proto/media_call.proto proto/envelope.proto
DEVICE ?= web-server
TEST_CONCURRENCY ?= 2
HOST_OS := $(shell go env GOOS)
LIB_EXT := so
EXE :=
ifeq ($(HOST_OS),windows)
LIB_EXT := dll
EXE := .exe
else ifeq ($(HOST_OS),darwin)
LIB_EXT := dylib
endif
export NOCT_LIBRARY := $(abspath build/libnoct.$(LIB_EXT))
export NOCT_SERVER := $(abspath build/noct$(EXE))

.PHONY: proto build-utls server-run client-run lint test-all clean deps
proto:
	mkdir -p server/pkg/proto client/lib/generated
	$(PROTOC) -Iproto --go_out=paths=source_relative:server/pkg/proto --dart_out=client/lib/generated $(SCHEMAS)

build-utls: proto
	sh scripts/build-utls.sh

server-run: proto
	go -C server run ./cmd/server

deps:
	cd client && $(FLUTTER) pub get

client-run: proto deps
	cd client && $(FLUTTER) run -d $(DEVICE)

lint: proto deps
	test -z "$$(gofmt -l server/cmd server/internal client/native)"
	clang-format --style=Google --dry-run -Werror $(SCHEMAS)
	go -C server vet ./...
	go -C client/native/utls_bridge vet ./...
	cd client && dart format --output=none --set-exit-if-changed lib/core lib/features lib/main.dart lib/providers.dart test ../tests/crypto ../tests/e2e ../tests/network_chaos
	cd client && $(FLUTTER) analyze --no-pub

include tests/load/suite.mk
include tests/network_chaos/suite.mk
.PHONY: test-fuzz
FUZZ_TIME ?= 2s
test-fuzz: proto
	go -C server test -run '^$$' -parallel=2 -fuzz '^FuzzRoutingProfiles$$' -fuzztime=$(FUZZ_TIME) ./internal/mux
	go -C server test -run '^$$' -parallel=2 -fuzz '^FuzzRecordRoundTrip$$' -fuzztime=$(FUZZ_TIME) ./internal/transport
	go -C server test -run '^$$' -parallel=2 -fuzz '^FuzzHandshakeEncoding$$' -fuzztime=$(FUZZ_TIME) ./internal/transport

test-all: build-utls deps
	go -C server build -o ../build/noct$(EXE) ./cmd/server
	go -C server test -race ./...
	go -C client/native/utls_bridge test -race ./...
	cd client && $(FLUTTER) test --no-pub --concurrency=$(TEST_CONCURRENCY) -r expanded
	$(MAKE) -o proto test-fuzz
	$(MAKE) -o proto test-chaos
	$(MAKE) -o proto test-load

clean:
	rm -rf build client/lib/generated client/build client/.dart_tool
	rm -f server/pkg/proto/*.pb.go
