package appcli

import (
	"context"
	"encoding/json"
	"errors"
	"flag"
	"fmt"
	"io"
	"os"
	"path/filepath"
	"runtime"
	"strings"

	"filippo.io/age"
	"qenc.local/public/internal/securefs"
	"qenc.local/public/internal/threshold"
)

const maxBatchFiles = 10000

type keyPaths []string

func (k *keyPaths) String() string { return "private key paths" }
func (k *keyPaths) Set(s string) error {
	if len(*k) >= 3 {
		return errors.New("at most 3 key files")
	}
	*k = append(*k, s)
	return nil
}

type inputPaths []string

func (p *inputPaths) String() string { return "ciphertext paths" }
func (p *inputPaths) Set(s string) error {
	if s == "" || len(*p) >= maxBatchFiles {
		return errors.New("invalid input list")
	}
	*p = append(*p, s)
	return nil
}

type decryptJob struct{ input, output string }

type FileResult struct {
	Input   string `json:"input"`
	Output  string `json:"output"`
	OK      bool   `json:"ok"`
	Code    string `json:"code"`
	Message string `json:"message"`
}

type BatchResult struct {
	OK        bool         `json:"ok"`
	Code      string       `json:"code"`
	Total     int          `json:"total"`
	Succeeded int          `json:"succeeded"`
	Failed    int          `json:"failed"`
	Skipped   int          `json:"skipped"`
	Results   []FileResult `json:"results"`
}

func decryptError(e error) (Result, int) {
	r, exit := Result{Code: "IO_ERROR", Message: "File operation failed."}, 5
	switch {
	case errors.Is(e, context.Canceled):
		r.Code, r.Message, exit = "CANCELED", "Operation canceled.", 130
	case errors.Is(e, securefs.ErrExists):
		r.Code, r.Message, exit = "DESTINATION_EXISTS", securefs.ErrExists.Error(), 4
	case errors.Is(e, threshold.ErrDecrypt):
		r.Code, r.Message, exit = "DECRYPTION_FAILED", "Decryption failed.", 6
	case errors.Is(e, threshold.ErrFormat):
		r.Code, r.Message, exit = "INVALID_ENCRYPTED_FILE", "Invalid encrypted file.", 6
	}
	return r, exit
}

func pathKey(p string) string {
	if runtime.GOOS == "windows" {
		return strings.ToLower(p)
	}
	return p
}

// Plan all paths before writing, so duplicate inputs and output collisions never
// depend on processing order. Directory scans do not follow symlinks.
func planDecrypt(ctx context.Context, inputs []string, inputDir, output, outputDir string, recursive bool) ([]decryptJob, error) {
	if inputDir != "" {
		root, e := filepath.Abs(inputDir)
		if e != nil {
			return nil, e
		}
		st, e := os.Lstat(root)
		if e != nil {
			return nil, e
		}
		if !st.IsDir() || st.Mode()&os.ModeSymlink != 0 {
			return nil, securefs.ErrPermissions
		}
		inputDir = root
		e = filepath.WalkDir(root, func(path string, d os.DirEntry, walkErr error) error {
			if e := ctx.Err(); e != nil {
				return e
			}
			if walkErr != nil {
				return walkErr
			}
			if d.IsDir() {
				if path != root && !recursive {
					return filepath.SkipDir
				}
				return nil
			}
			if d.Type()&os.ModeSymlink != 0 || !strings.HasSuffix(d.Name(), ".qage") {
				return nil
			}
			st, e := d.Info()
			if e != nil {
				return e
			}
			if !st.Mode().IsRegular() {
				return nil
			}
			if len(inputs) >= maxBatchFiles {
				return errDecryptArguments
			}
			inputs = append(inputs, path)
			return nil
		})
		if e != nil {
			return nil, e
		}
	}
	if len(inputs) == 0 {
		return nil, errDecryptArguments
	}
	seenInputs, seenOutputs := make(map[string]bool), make(map[string]bool)
	jobs := make([]decryptJob, 0, len(inputs))
	for _, input := range inputs {
		if e := ctx.Err(); e != nil {
			return nil, e
		}
		src, e := filepath.Abs(input)
		if e != nil {
			return nil, e
		}
		dst := output
		if dst == "" {
			parent := filepath.Dir(src)
			if outputDir != "" {
				parent = outputDir
				if inputDir != "" {
					rel, e := filepath.Rel(inputDir, src)
					if e != nil || !filepath.IsLocal(rel) {
						return nil, errDecryptArguments
					}
					parent = filepath.Join(parent, filepath.Dir(rel))
				}
			}
			dst = filepath.Join(parent, threshold.DecryptedName(src))
		}
		dst, e = filepath.Abs(dst)
		if e != nil {
			return nil, e
		}
		if seenInputs[pathKey(src)] || seenOutputs[pathKey(dst)] || pathKey(src) == pathKey(dst) {
			return nil, errDecryptArguments
		}
		seenInputs[pathKey(src)], seenOutputs[pathKey(dst)] = true, true
		jobs = append(jobs, decryptJob{src, dst})
	}
	for _, job := range jobs {
		if seenInputs[pathKey(job.output)] {
			return nil, errDecryptArguments
		}
	}
	return jobs, nil
}

var errDecryptArguments = errors.New("Invalid arguments, empty input selection, or conflicting output paths. Use --help.")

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
		fmt.Fprintln(out, "qenc-decrypt-cli --input FILE [--input FILE ...] --key PRIVATE1.qkey --key PRIVATE2.qkey [--key PRIVATE3.qkey] [--output-dir DIR] [--json]\nqenc-decrypt-cli --input-dir DIR [--recursive] --key PRIVATE1.qkey --key PRIVATE2.qkey [--key PRIVATE3.qkey] [--output-dir DIR] [--json]\nSingle file: --output FILE instead of --output-dir DIR. Existing outputs are never overwritten.\nBatch: sequential processing, continue on errors, exit 7 if any file fails, exit 130 on cancellation.")
		return 0
	}
	if len(args) == 1 && args[0] == "--version" {
		fmt.Fprintln(out, "qenc-decrypt-cli", Version)
		return 0
	}
	fs := flag.NewFlagSet("qenc-decrypt-cli", flag.ContinueOnError)
	fs.SetOutput(io.Discard)
	var inputs inputPaths
	var paths keyPaths
	fs.Var(&inputs, "input", "ciphertext file; repeat for a batch")
	fs.Var(&paths, "key", "private key file; repeat two or three times")
	inputDir := fs.String("input-dir", "", "scan regular .qage files in this directory")
	recursive := fs.Bool("recursive", false, "include subdirectories; preserve their structure")
	output := fs.String("output", "", "single output file")
	outputDir := fs.String("output-dir", "", "output directory, created if needed")
	j := fs.Bool("json", jsonMode, "JSON result")
	if fs.Parse(args) != nil || fs.NArg() != 0 || len(paths) < 2 ||
		(len(inputs) == 0 && *inputDir == "") || (len(inputs) != 0 && *inputDir != "") ||
		(*recursive && *inputDir == "") || (*output != "" && (len(inputs) != 1 || *inputDir != "" || *outputDir != "")) {
		return finish(Result{Code: "INVALID_ARGUMENTS", Message: errDecryptArguments.Error()}, 2)
	}
	jsonMode = *j
	jobs, e := planDecrypt(ctx, inputs, *inputDir, *output, *outputDir, *recursive)
	if errors.Is(e, errDecryptArguments) {
		return finish(Result{Code: "INVALID_ARGUMENTS", Message: errDecryptArguments.Error()}, 2)
	}
	if e != nil {
		r, exit := decryptError(e)
		return finish(r, exit)
	}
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
	if _, e = threshold.NewIdentity(keys); e != nil {
		r, exit := decryptError(threshold.ErrDecrypt)
		return finish(r, exit)
	}
	run := func(job decryptJob) (Result, int) {
		if e := ctx.Err(); e != nil {
			return decryptError(e)
		}
		if *outputDir != "" {
			if e := securefs.MakeDirectories(filepath.Dir(job.output)); e != nil {
				return decryptError(e)
			}
		}
		if e := threshold.DecryptFile(ctx, job.input, job.output, keys, nil); e != nil {
			return decryptError(e)
		}
		return Result{OK: true, Code: "OK", Output: job.output, Message: "Decryption completed."}, 0
	}
	// Preserve the existing single-file JSON and exit-code contract.
	if len(inputs) == 1 && *inputDir == "" {
		r, exit := run(jobs[0])
		return finish(r, exit)
	}
	batch := BatchResult{OK: true, Code: "OK", Total: len(jobs), Results: make([]FileResult, 0, len(jobs))}
	exit := 0
	for _, job := range jobs {
		if ctx.Err() != nil {
			exit = 130
			break
		}
		r, code := run(job)
		batch.Results = append(batch.Results, FileResult{Input: job.input, Output: job.output, OK: r.OK, Code: r.Code, Message: r.Message})
		if r.OK {
			batch.Succeeded++
		} else {
			batch.Failed++
			exit = 7
		}
		if !jsonMode {
			if r.OK {
				fmt.Fprintln(out, "完成", job.output)
			} else {
				fmt.Fprintln(errout, job.input+": "+r.Message)
			}
		}
		if code == 130 {
			exit = 130
			break
		}
	}
	batch.Skipped = batch.Total - len(batch.Results)
	if exit != 0 {
		batch.OK, batch.Code = false, "BATCH_FAILED"
		if exit == 130 {
			batch.Code = "CANCELED"
		}
	}
	if jsonMode {
		_ = json.NewEncoder(out).Encode(batch)
	} else {
		fmt.Fprintf(out, "Total: %d; succeeded: %d; failed: %d; skipped: %d\n", batch.Total, batch.Succeeded, batch.Failed, batch.Skipped)
	}
	return exit
}
