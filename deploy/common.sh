#!/usr/bin/env bash
set -euo pipefail
umask 077
cd "$(dirname "$0")"
source /etc/os-release
[[ $EUID == 0 && $ID == debian && $VERSION_ID == 13 ]] || { echo "Requires Debian 13 root"; exit 1; }
ss -tulpn
ps aux | awk '{print $1,$2,$3,$4,$11}'
df -h /
free -h
if ss -Hltn 'sport = :80' | grep -q .; then echo "80 occupied, keeping current service"; fi
if ss -Hltn 'sport = :443' | grep -q .; then
  echo "443 occupied"
  docker ps --filter "label=com.docker.compose.project=$project" --filter publish=443 -q | grep -q . || exit 1
fi
export DEBIAN_FRONTEND=noninteractive
packages=(python3-cryptography python3-protobuf protobuf-compiler qrencode ufw curl)
if ! command -v docker >/dev/null; then packages+=(docker.io); fi
if ! docker compose version >/dev/null 2>&1; then packages+=(docker-compose); fi
apt-get update -qq
apt-get install -y --no-install-recommends "${packages[@]}"
systemctl enable --now docker
ufw allow 22/tcp
if [[ -n ${SSH_CONNECTION:-} ]]; then ufw allow "${SSH_CONNECTION##* }/tcp"; fi
ufw allow 80/tcp
ufw allow 443/tcp
ufw deny 3478
ufw deny 5349
ufw --force enable
install -d -m700 /etc/noct
install -d -o 65532 -g 65532 -m700 "/var/lib/$project"
protoc -I../proto --python_out=/etc/noct ../proto/bridge.proto
export PYTHONPATH=/etc/noct
