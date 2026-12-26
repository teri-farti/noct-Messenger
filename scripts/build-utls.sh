#!/bin/sh
set -eu
cd "$(dirname "$0")/../client/native/utls_bridge"
mode=${MODE:-c-shared}
case "$mode:$(go env GOOS)" in
  c-archive:*) ext=a ;;
  c-shared:windows) ext=dll ;;
  c-shared:darwin) ext=dylib ;;
  c-shared:*) ext=so ;;
  *) exit 2 ;;
esac
mkdir -p ../../../build
CGO_ENABLED=1 go build -buildmode="$mode" -o "../../../build/libnoct.$ext" .
