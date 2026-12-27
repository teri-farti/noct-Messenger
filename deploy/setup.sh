#!/usr/bin/env bash
project=noct
source "$(dirname "$0")/common.sh"
python3 provision.py server "${1:-}" "${NOCT_PUBLIC_IP:-94.249.171.83}"
dc=(docker compose --env-file /etc/noct/.env -f docker-compose.yml)
"${dc[@]}" config -q
"${dc[@]}" up -d --build
source /etc/noct/.env
pid=$(docker inspect -f '{{.State.Pid}}' "$("${dc[@]}" ps -q noct-server)")
nsenter -t "$pid" -n curl --retry 10 --retry-connrefused -fsS -w 'healthz %{http_code}\n' http://127.0.0.1:8080/healthz
host=${NOCT_DOMAIN:-$NOCT_PUBLIC_IP}
opts=()
if [[ -z $NOCT_DOMAIN ]]; then opts=(-k); fi
curl "${opts[@]}" --retry 5 --retry-all-errors --resolve "$host:443:127.0.0.1" -fsS "https://$host/" | grep -q 'Slow Light'
python3 turn.py check
python3 provision.py show
