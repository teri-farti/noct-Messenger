FROM golang:1.27-trixie AS build
WORKDIR /src
COPY server/go.mod server/go.sum ./
RUN go mod download
RUN apt-get update && apt-get install -y --no-install-recommends protobuf-compiler && go install google.golang.org/protobuf/cmd/protoc-gen-go@v1.36.10
COPY proto /proto
COPY server/ .
RUN mkdir -p pkg/proto && protoc -I/proto --go_out=paths=source_relative:pkg/proto /proto/*.proto
ENV CGO_ENABLED=0
RUN go build -trimpath -ldflags="-s -w" -o /noct-server ./cmd/server && go build -trimpath -ldflags="-s -w" -o /noct-bridge ./cmd/bridge

FROM gcr.io/distroless/static:nonroot AS bridge
COPY --from=build /noct-bridge /
ENTRYPOINT ["/noct-bridge"]

FROM gcr.io/distroless/static:nonroot AS server
COPY --from=build /noct-server /
ENTRYPOINT ["/noct-server"]
