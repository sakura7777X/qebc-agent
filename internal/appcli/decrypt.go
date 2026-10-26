package appcli

import (
	"context"
	"encoding/json"
	"errors"
	"flag"
	"fmt"
	"io"
	"path/filepath"

	"filippo.io/age"
	"qenc.local/public/internal/securefs"
	"qenc.local/public/internal/threshold"
)

type keyPaths []string

func (k *keyPaths) String() string { return "private key paths" }
func (k *keyPaths) Set(s string) error {
	if len(*k) >= 3 {
		return errors.New("at most 3 key files")
	}
	*k = append(*k, s)
	return nil
}
func RunDecrypt(ctx context.Context, args []string, out, errout io.Writer) int {
	jsonMode := false
	for _, a := range args {
		if a == "--json" || a == "--json=true" {
			jsonMode = true
		}
	}
	finish := func(r Result, code int) int {
		if jsonMode {
			_ = json.NewEncoder(out).Encode(r)
		} else if r.OK {
			fmt.Fprintln(out, "完成\n"+r.Output)
		} else {
			fmt.Fprintln(errout, r.Message)
		}
		return code
	}
	if len(args) == 1 && (args[0] == "--help" || args[0] == "help") {
		fmt.Fprintln(out, "qenc-decrypt-cli --input FILE --key PRIVATE1.qkey --key PRIVATE2.qkey [--key PRIVATE3.qkey] [--output FILE] [--json]")
		return 0
	}
	if len(args) == 1 && args[0] == "--version" {
		fmt.Fprintln(out, "qenc-decrypt-cli", Version)
		return 0
	}
	fs := flag.NewFlagSet("qenc-decrypt-cli", flag.ContinueOnError)
	fs.SetOutput(io.Discard)
	input := fs.String("input", "", "ciphertext file")
	output := fs.String("output", "", "output file")
	j := fs.Bool("json", jsonMode, "JSON result")
	var paths keyPaths
	fs.Var(&paths, "key", "private key file; repeat two or three times")
	if fs.Parse(args) != nil || fs.NArg() != 0 || *input == "" || len(paths) < 2 {
		return finish(Result{Code: "INVALID_ARGUMENTS", Message: "Select a ciphertext and 2 or 3 private key files. Use --help."}, 2)
	}
	jsonMode = *j
	keys := make([]*age.HybridIdentity, 0, len(paths))
	for _, path := range paths {
		b, e := securefs.ReadFile(path, threshold.MaxPrivate)
		if e != nil {
			return finish(Result{Code: "IO_ERROR", Message: "Private key file could not be read."}, 5)
		}
		k, e := threshold.ParsePrivate(b)
		clear(b)
		if e != nil {
			return finish(Result{Code: "INVALID_KEY", Message: "Invalid key file."}, 3)
		}
		keys = append(keys, k)
	}
	if *output == "" {
		*output = filepath.Join(filepath.Dir(*input), threshold.DecryptedName(*input))
	}
	e := threshold.DecryptFile(ctx, *input, *output, keys, nil)
	if e != nil {
		code, exit, msg := "IO_ERROR", 5, "File operation failed."
		switch {
		case errors.Is(e, context.Canceled):
			code, exit, msg = "CANCELED", 130, "Operation canceled."
		case errors.Is(e, securefs.ErrExists):
			code, exit, msg = "DESTINATION_EXISTS", 4, e.Error()
		case errors.Is(e, threshold.ErrDecrypt):
			code, exit, msg = "DECRYPTION_FAILED", 6, "Decryption failed."
		case errors.Is(e, threshold.ErrFormat):
			code, exit, msg = "INVALID_ENCRYPTED_FILE", 6, "Invalid encrypted file."
		}
		return finish(Result{Code: code, Message: msg}, exit)
	}
	absolute, e := filepath.Abs(*output)
	if e != nil {
		absolute = *output
	}
	return finish(Result{OK: true, Code: "OK", Output: absolute}, 0)
}
