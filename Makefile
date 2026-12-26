SHELL := sh
FLUTTER := flutter
ifeq ($(OS),Windows_NT)
FLUTTER := flutter.bat
endif
PROTOC ?= protoc
SCHEMAS := proto/bridge.proto proto/media_call.proto proto/envelope.proto
DEVICE ?= web-server

.PHONY: proto build-utls server-run client-run lint test-all clean deps
proto:
	mkdir -p server/pkg/proto client/lib/generated
	$(PROTOC) -Iproto --go_out=paths=source_relative:server/pkg/proto --dart_out=client/lib/generated $(SCHEMAS)

build-utls:
	sh scripts/build-utls.sh

server-run:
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
	cd client && dart format --output=none --set-exit-if-changed lib/main.dart test
	cd client && $(FLUTTER) analyze --no-pub

test-all: proto deps
	go -C server test ./...
	go -C client/native/utls_bridge test ./...
	cd client && $(FLUTTER) test --no-pub

clean:
	rm -rf build client/lib/generated client/build client/.dart_tool
	rm -f server/pkg/proto/*.pb.go
