#!/usr/bin/env bash
set -euo pipefail
target=${1:-root@94.249.171.83}
key=$HOME/.ssh/noct_ed25519
mkdir -p "$HOME/.ssh"
[[ -f $key ]] || ssh-keygen -t ed25519 -a 100 -f "$key"
ssh-copy-id -i "$key.pub" "$target"
ssh -o PasswordAuthentication=no -o IdentitiesOnly=yes -i "$key" "$target" 'id -u'
echo "Keep a second session open, change root password with passwd, then disable password login after verifying key access."
