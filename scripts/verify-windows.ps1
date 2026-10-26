$ErrorActionPreference = 'Stop'
Set-Location (Join-Path $PSScriptRoot '..')
$env:GOTOOLCHAIN='local'; $env:GOTELEMETRY='off'; $env:GOPROXY='off'; $env:GOSUMDB='off'
go vet -mod=vendor ./...
if ($LASTEXITCODE -ne 0) { throw 'go vet failed' }
go test -mod=vendor -count=1 ./...
if ($LASTEXITCODE -ne 0) { throw 'Windows tests failed; keep the error output for review' }
