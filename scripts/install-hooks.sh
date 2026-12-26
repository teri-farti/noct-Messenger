#!/bin/sh
set -eu
cd "$(git rev-parse --show-toplevel)"
chmod +x scripts/hooks/pre-commit
git config --local core.hooksPath scripts/hooks
