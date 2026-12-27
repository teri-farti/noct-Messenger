#!/usr/bin/env bash
project=noct-bridge
source "$(dirname "$0")/common.sh"
python3 provision.py bridge "${1:?bridge DNS name}" "${2:?path to client.noct}"
dc=(docker compose --env-file /etc/noct/bridge.env -f bridge-compose.yml)
"${dc[@]}" config -q
"${dc[@]}" up -d --build
python3 provision.py invite "$1" "$2"
