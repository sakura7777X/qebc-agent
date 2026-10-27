#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
export GOTOOLCHAIN=local GOTELEMETRY=off GOPROXY=off GOSUMDB=off
export GOAMD64=v1 CGO_ENABLED=0
mkdir -p dist/linux-x86_64 dist/windows-x64
# Generate resources with the HOST Go tool, before cross-compiling.
go tool rsrc -manifest scripts/windows.manifest -arch amd64 -o cmd/qenc-keygen/rsrc_windows_amd64.syso
go tool rsrc -manifest scripts/windows.manifest -arch amd64 -o cmd/qenc-decrypt/rsrc_windows_amd64.syso
go tool rsrc -manifest scripts/windows.manifest -arch amd64 -o cmd/qenc-decrypt-cli/rsrc_windows_amd64.syso
GOOS=linux GOARCH=amd64 go build -buildvcs=false -mod=vendor -trimpath -ldflags='-s -w' -o dist/linux-x86_64/qenc-encrypt ./cmd/qenc-encrypt
GOOS=linux GOARCH=amd64 go build -buildvcs=false -mod=vendor -trimpath -ldflags='-s -w' -o dist/linux-x86_64/qenc-decrypt-cli ./cmd/qenc-decrypt-cli
GOOS=windows GOARCH=amd64 go build -buildvcs=false -mod=vendor -trimpath -ldflags='-s -w -H=windowsgui' -o dist/windows-x64/qenc-keygen.exe ./cmd/qenc-keygen
GOOS=windows GOARCH=amd64 go build -buildvcs=false -mod=vendor -trimpath -ldflags='-s -w -H=windowsgui' -o dist/windows-x64/qenc-decrypt.exe ./cmd/qenc-decrypt
GOOS=windows GOARCH=amd64 go build -buildvcs=false -mod=vendor -trimpath -ldflags='-s -w' -o dist/windows-x64/qenc-decrypt-cli.exe ./cmd/qenc-decrypt-cli
