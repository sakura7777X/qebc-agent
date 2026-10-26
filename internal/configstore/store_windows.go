//go:build windows

package configstore

import (
	"context"
	"errors"
	"qenc.local/public/internal/threshold"
)

var ErrConfig = errors.New("The configuration CLI is supported on Linux.")
var ErrDifferent = ErrConfig

func DefaultDir() (string, error)                                { return "", ErrConfig }
func Load(context.Context, string) (*threshold.PublicSet, error) { return nil, ErrConfig }
func Import(context.Context, string, string, bool) (*threshold.PublicSet, error) {
	return nil, ErrConfig
}
