#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
export GOTOOLCHAIN=local GOTELEMETRY=off GOPROXY=off GOSUMDB=off
files=$(gofmt -l cmd internal)
if [ -n "$files" ]; then printf '%s\n' "$files"; exit 1; fi
go vet -mod=vendor ./...
go test -mod=vendor ./...
GOOS=windows GOARCH=amd64 CGO_ENABLED=0 go vet -mod=vendor ./...
# Optional: go test -race ./... (requires a host C compiler).
# Optional: QENC_LARGE_TEST=1 go test ./internal/threshold -run TestLargeStreaming -v.
