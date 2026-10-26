//go:build linux

package appcli

import (
	"bytes"
	"context"
	"encoding/json"
	"os"
	"path/filepath"
	"qenc.local/public/internal/threshold"
	"testing"
)

func runJSON(t *testing.T, args []string, expected int) Result {
	t.Helper()
	var out, errout bytes.Buffer
	code := Run(context.Background(), args, &out, &errout)
	if code != expected {
		t.Fatalf("exit=%d expected=%d output=%s stderr=%s", code, expected, out.String(), errout.String())
	}
	var r Result
	d := json.NewDecoder(&out)
	if e := d.Decode(&r); e != nil {
		t.Fatal(e)
	}
	if errout.Len() != 0 {
		t.Fatal("JSON mode wrote stderr")
	}
	return r
}
func TestAgentWorkflow(t *testing.T) {
	root := t.TempDir()
	keys, e := threshold.GenerateFiles(context.Background(), root)
	if e != nil {
		t.Fatal(e)
	}
	public := filepath.Join(keys, "public.qpub")
	config := filepath.Join(root, "configuration")
	input := filepath.Join(root, "中文 backup.bin")
	plain := []byte("cloud agent plaintext\x00\xff")
	_ = os.WriteFile(input, plain, 0600)
	init := runJSON(t, []string{"init", "--public-key", public, "--config-dir", config, "--json"}, 0)
	if !init.OK || len(init.Fingerprint) != 64 {
		t.Fatal("init result")
	}
	status := runJSON(t, []string{"status", "--config-dir", config, "--json"}, 0)
	if status.Fingerprint != init.Fingerprint {
		t.Fatal("cached fingerprint differs")
	}
	encrypted := runJSON(t, []string{"encrypt", "--input", input, "--config-dir", config, "--json"}, 0)
	if encrypted.Output != input+".qage" || encrypted.Fingerprint != init.Fingerprint {
		t.Fatal("encrypt result")
	}
	runJSON(t, []string{"encrypt", "--input", input, "--config-dir", config, "--json"}, 4)
	private, _ := filepath.Glob(filepath.Join(keys, "*.qkey"))
	var out, errout bytes.Buffer
	restored := filepath.Join(root, "恢复.bin")
	if code := RunDecrypt(context.Background(), []string{"--input", encrypted.Output, "--output", restored, "--key", private[0], "--key", private[1], "--json"}, &out, &errout); code != 0 {
		t.Fatalf("decrypt exit %d: %s", code, out.String())
	}
	got, e := os.ReadFile(restored)
	if e != nil || !bytes.Equal(got, plain) {
		t.Fatal("CLI restore mismatch")
	}
}
func TestAutomaticPublicImport(t *testing.T) {
	root := t.TempDir()
	keys, e := threshold.GenerateFiles(context.Background(), root)
	if e != nil {
		t.Fatal(e)
	}
	input := filepath.Join(root, "input")
	_ = os.WriteFile(input, nil, 0600)
	config := filepath.Join(root, "saved")
	r := runJSON(t, []string{"encrypt", "--input", input, "--public-key", filepath.Join(keys, "public.qpub"), "--config-dir", config, "--json"}, 0)
	r2 := runJSON(t, []string{"status", "--config-dir", config, "--json"}, 0)
	if r.Fingerprint != r2.Fingerprint {
		t.Fatal("not saved")
	}
}
func TestCLIErrorContracts(t *testing.T) {
	for n, args := range [][]string{{"bad", "--json"}, {"init", "--json"}, {"encrypt", "--json"}, {"status", "--unexpected", "--json"}, {"encrypt", "--input", "x", "--replace", "--json"}} {
		t.Run(string(rune('A'+n)), func(t *testing.T) {
			r := runJSON(t, args, 2)
			if r.OK || r.Code != "INVALID_ARGUMENTS" {
				t.Fatal("bad contract")
			}
		})
	}
	runJSON(t, []string{"status", "--config-dir", filepath.Join(t.TempDir(), "absent"), "--json"}, 3)
}
func TestDecryptCLIErrorContracts(t *testing.T) {
	root := t.TempDir()
	keys, e := threshold.GenerateFiles(context.Background(), root)
	if e != nil {
		t.Fatal(e)
	}
	private, _ := filepath.Glob(filepath.Join(keys, "*.qkey"))
	source := filepath.Join(root, "bad.qage")
	_ = os.WriteFile(source, []byte("garbage"), 0600)
	cases := []struct {
		name string
		args []string
		code int
	}{{"missing", []string{"--json"}, 2}, {"invalid_format", []string{"--input", source, "--key", private[0], "--key", private[1], "--json"}, 6}, {"duplicate", []string{"--input", source, "--key", private[0], "--key", private[0], "--json"}, 6}}
	for _, c := range cases {
		t.Run(c.name, func(t *testing.T) {
			var out, errout bytes.Buffer
			if code := RunDecrypt(context.Background(), c.args, &out, &errout); code != c.code {
				t.Fatal(code, out.String())
			}
			var r Result
			if json.Unmarshal(out.Bytes(), &r) != nil || r.OK {
				t.Fatal("result contract")
			}
		})
	}
}
