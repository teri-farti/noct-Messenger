FROM golang:1.27-trixie AS build
WORKDIR /src
COPY server/ .
RUN CGO_ENABLED=0 go test -tags=noctload -c -o /suite ./internal/transport

FROM debian:trixie-slim
RUN apt-get update && apt-get install -y --no-install-recommends iproute2 iptables && rm -rf /var/lib/apt/lists/*
COPY --from=build /suite /suite
# All rules are local to the disconnected container network namespace.
# Test client sockets bind 127.0.0.2. The TURN backend stays on 127.0.0.1.
ENV NOCT_NETEM=1
CMD ["sh", "-ec", "iptables -A OUTPUT -s 127.0.0.2 -p tcp --dport 443 -j ACCEPT && iptables -A OUTPUT -s 127.0.0.2 -j REJECT && /suite -test.run '^TestChatAndTURN$' -test.v && tc qdisc add dev lo root handle 1: prio && tc qdisc add dev lo parent 1:3 handle 30: netem delay 600ms loss 20% && tc filter add dev lo protocol ip parent 1: prio 1 u32 match ip src 127.0.0.2/32 flowid 1:3 && /suite -test.run '^TestChatAndTURN$' -test.v"]
