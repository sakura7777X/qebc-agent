package appcli

import (
	"context"
	"encoding/json"
	"errors"
	"flag"
	"fmt"
	"io"
	"path/filepath"
	"qenc.local/public/internal/configstore"
	"qenc.local/public/internal/securefs"
	"qenc.local/public/internal/threshold"
)

var Version = "1.1.0"

type Result struct {
	OK          bool   `json:"ok"`
	Code        string `json:"code"`
	Output      string `json:"output"`
	Fingerprint string `json:"keyset_fingerprint"`
	Message     string `json:"message,omitempty"`
}

func Run(ctx context.Context, args []string, out, errout io.Writer) int {
	jsonMode := false
	for _, a := range args {
		if a == "--json" || a == "--json=true" {
			jsonMode = true
		}
	}
	finish := func(r Result, exit int) int {
		if jsonMode {
			_ = json.NewEncoder(out).Encode(r)
		} else if r.OK {
			fmt.Fprintln(out, r.Message)
			if r.Output != "" {
				fmt.Fprintln(out, r.Output)
			}
			if r.Fingerprint != "" {
				fmt.Fprintln(out, "Public key fingerprint:", r.Fingerprint)
			}
		} else {
			fmt.Fprintln(errout, r.Message)
		}
		return exit
	}
	bad := func() int {
		return finish(Result{Code: "INVALID_ARGUMENTS", Message: "Invalid arguments. Use qenc-encrypt --help."}, 2)
	}
	if len(args) == 0 {
		return bad()
	}
	if args[0] == "--version" {
		fmt.Fprintln(out, "qenc-encrypt", Version)
		return 0
	}
	if args[0] == "--help" || args[0] == "help" {
		fmt.Fprintln(out, "qenc-encrypt init --public-key FILE [--replace] [--config-dir DIR] [--json]\nqenc-encrypt encrypt --input FILE [--output FILE] [--public-key FILE] [--config-dir DIR] [--json]\nqenc-encrypt status [--config-dir DIR] [--json]")
		return 0
	}
	command := args[0]
	if command != "init" && command != "encrypt" && command != "status" {
		return bad()
	}
	fs := flag.NewFlagSet(command, flag.ContinueOnError)
	fs.SetOutput(io.Discard)
	config := fs.String("config-dir", "", "configuration directory")
	j := fs.Bool("json", jsonMode, "JSON result")
	var public, input, output string
	var replace bool
	if command != "status" {
		fs.StringVar(&public, "public-key", "", "public key bundle")
	}
	if command == "init" {
		fs.BoolVar(&replace, "replace", false, "replace public key explicitly")
	}
	if command == "encrypt" {
		fs.StringVar(&input, "input", "", "input file")
		fs.StringVar(&output, "output", "", "output file")
	}
	if fs.Parse(args[1:]) != nil || fs.NArg() != 0 {
		return bad()
	}
	jsonMode = *j
	if (command == "init" && public == "") || (command == "encrypt" && input == "") {
		return bad()
	}
	var e error
	if *config == "" {
		*config, e = configstore.DefaultDir()
	}
	if e != nil {
		return finish(Result{Code: "CONFIG_ERROR", Message: configstore.ErrConfig.Error()}, 3)
	}
	var p *threshold.PublicSet
	if public != "" {
		p, e = configstore.Import(ctx, *config, public, replace)
	} else {
		p, e = configstore.Load(ctx, *config)
	}
	if e != nil {
		if errors.Is(e, context.Canceled) {
			return finish(Result{Code: "CANCELED", Message: "Operation canceled."}, 130)
		}
		return finish(Result{Code: "CONFIG_ERROR", Message: e.Error()}, 3)
	}
	if command != "encrypt" {
		return finish(Result{OK: true, Code: "OK", Output: filepath.Join(*config, "public.qpub"), Fingerprint: p.Fingerprint(), Message: "Public key ready."}, 0)
	}
	if output == "" {
		output = input + ".qage"
	}
	e = threshold.EncryptFile(ctx, input, output, p, nil)
	if e != nil {
		code, exit, message := "IO_ERROR", 5, "File operation failed."
		if errors.Is(e, securefs.ErrExists) {
			code, exit, message = "DESTINATION_EXISTS", 4, e.Error()
		}
		if errors.Is(e, context.Canceled) {
			code, exit, message = "CANCELED", 130, "Operation canceled."
		}
		return finish(Result{Code: code, Message: message}, exit)
	}
	absolute, e := filepath.Abs(output)
	if e != nil {
		absolute = output
	}
	return finish(Result{OK: true, Code: "OK", Output: absolute, Fingerprint: p.Fingerprint(), Message: "Encryption completed."}, 0)
}
