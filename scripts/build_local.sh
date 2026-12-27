#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
python3 scripts/build_client.py prepare
case $(uname -s) in
  Darwin) python3 scripts/build_client.py macos ;;
  Linux) python3 scripts/build_client.py linux ;;
  *) python3 scripts/build_client.py windows ;;
esac
python3 scripts/build_client.py android
