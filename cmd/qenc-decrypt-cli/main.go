package main

import (
	"context"
	"os"
	"os/signal"
	"qenc.local/public/internal/appcli"
	"syscall"
)

func main() {
	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	code := appcli.RunDecrypt(ctx, os.Args[1:], os.Stdout, os.Stderr)
	stop()
	os.Exit(code)
}
