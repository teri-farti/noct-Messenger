#!/usr/bin/env bash
# Run after make build-utls and flutter pub get. Never echo the capability.
set -eu
cd "$(dirname "$0")/.."
case "$(go env GOOS)" in
  windows) ext=dll ;;
  darwin) ext=dylib ;;
  *) ext=so ;;
esac
export NOCT_LIBRARY="${NOCT_LIBRARY:-$PWD/build/libnoct.$ext}"
if [ -z "${NOCT_LIVE_CONFIG:-}" ]; then
  NOCT_LIVE_CONFIG="$(cat "${1:?provide the private client.noct path}")"
  export NOCT_LIVE_CONFIG
fi
umask 077
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
export NOCT_LIVE_DIR="$work"
cd client
flutter test --no-pub --concurrency=2 -r expanded test/live/alice.dart test/live/bob.dart
