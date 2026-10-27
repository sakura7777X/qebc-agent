$ErrorActionPreference = 'Stop'
Set-Location (Join-Path $PSScriptRoot '..')
$env:GOTOOLCHAIN='local'; $env:GOTELEMETRY='off'; $env:GOPROXY='off'; $env:GOSUMDB='off'
$env:GOAMD64='v1'; $env:CGO_ENABLED='0'
New-Item -ItemType Directory -Force dist/linux-x86_64,dist/windows-x64 | Out-Null
function CheckExit { if ($LASTEXITCODE -ne 0) { throw "Build failed: $LASTEXITCODE" } }
go tool rsrc -manifest scripts/windows.manifest -arch amd64 -o cmd/qenc-keygen/rsrc_windows_amd64.syso; CheckExit
go tool rsrc -manifest scripts/windows.manifest -arch amd64 -o cmd/qenc-decrypt/rsrc_windows_amd64.syso; CheckExit
go tool rsrc -manifest scripts/windows.manifest -arch amd64 -o cmd/qenc-decrypt-cli/rsrc_windows_amd64.syso; CheckExit
$env:GOOS='linux'; $env:GOARCH='amd64'
go build -buildvcs=false -mod=vendor -trimpath '-ldflags=-s -w' -o dist/linux-x86_64/qenc-encrypt ./cmd/qenc-encrypt; CheckExit
go build -buildvcs=false -mod=vendor -trimpath '-ldflags=-s -w' -o dist/linux-x86_64/qenc-decrypt-cli ./cmd/qenc-decrypt-cli; CheckExit
$env:GOOS='windows'
go build -buildvcs=false -mod=vendor -trimpath '-ldflags=-s -w -H=windowsgui' -o dist/windows-x64/qenc-keygen.exe ./cmd/qenc-keygen; CheckExit
go build -buildvcs=false -mod=vendor -trimpath '-ldflags=-s -w -H=windowsgui' -o dist/windows-x64/qenc-decrypt.exe ./cmd/qenc-decrypt; CheckExit
go build -buildvcs=false -mod=vendor -trimpath '-ldflags=-s -w' -o dist/windows-x64/qenc-decrypt-cli.exe ./cmd/qenc-decrypt-cli; CheckExit
