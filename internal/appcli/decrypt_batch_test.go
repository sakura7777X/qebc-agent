package appcli

import (
	"bytes"
	"context"
	"encoding/json"
	"io"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func fixturePath(name string) string { return filepath.Join("..", "threshold", "testdata", name) }

func fixtureCopy(t *testing.T, path string) {
	t.Helper()
	b, e := os.ReadFile(fixturePath("reference.qage"))
	if e != nil {
		t.Fatal(e)
	}
	if e = os.MkdirAll(filepath.Dir(path), 0700); e != nil {
		t.Fatal(e)
	}
	if e = os.WriteFile(path, b, 0600); e != nil {
		t.Fatal(e)
	}
}

func decryptJSON(t *testing.T, ctx context.Context, args []string, exit int, result any) {
	t.Helper()
	var out, errout bytes.Buffer
	args = append(args, "--json")
	if got := RunDecrypt(ctx, args, &out, &errout); got != exit {
		t.Fatalf("exit=%d want=%d stdout=%s stderr=%s", got, exit, &out, &errout)
	}
	if errout.Len() != 0 {
		t.Fatal("JSON mode wrote stderr")
	}
	d := json.NewDecoder(&out)
	if e := d.Decode(result); e != nil {
		t.Fatal(e)
	}
	var extra any
	if e := d.Decode(&extra); e != io.EOF {
		t.Fatal("expected exactly one JSON result")
	}
}

func fixtureKeyArgs(names ...string) []string {
	var args []string
	for _, name := range names {
		args = append(args, "--key", fixturePath(name+".txt"))
	}
	return args
}

func assertFixturePlain(t *testing.T, path string) {
	t.Helper()
	want, e := os.ReadFile(fixturePath("plaintext.bin"))
	if e != nil {
		t.Fatal(e)
	}
	got, e := os.ReadFile(path)
	if e != nil || !bytes.Equal(got, want) {
		t.Fatal("restored data differs", e)
	}
}

func TestBatchAllKeyCombinations(t *testing.T) {
	for _, names := range [][]string{{"A", "B"}, {"A", "C"}, {"B", "C"}, {"C", "A", "B"}} {
		t.Run(strings.Join(names, ""), func(t *testing.T) {
			root := t.TempDir()
			one, two := filepath.Join(root, "一号 backup.qage"), filepath.Join(root, "二号.qage")
			fixtureCopy(t, one)
			fixtureCopy(t, two)
			output := filepath.Join(root, "恢复 目录")
			args := append(fixtureKeyArgs(names...), "--input", one, "--input", two, "--output-dir", output)
			var r BatchResult
			decryptJSON(t, context.Background(), args, 0, &r)
			if !r.OK || r.Code != "OK" || r.Total != 2 || r.Succeeded != 2 || r.Failed != 0 || r.Skipped != 0 || len(r.Results) != 2 {
				t.Fatalf("bad summary: %+v", r)
			}
			for _, file := range r.Results {
				if !file.OK || file.Code != "OK" || !filepath.IsAbs(file.Output) {
					t.Fatal("bad file result")
				}
				assertFixturePlain(t, file.Output)
			}
		})
	}
}

func TestBatchContinuesAfterFailures(t *testing.T) {
	root := t.TempDir()
	output := filepath.Join(root, "output")
	if e := os.Mkdir(output, 0700); e != nil {
		t.Fatal(e)
	}
	args := fixtureKeyArgs("A", "B")
	names := []string{"first", "damaged", "missing", "exists", "last"}
	for _, name := range names {
		path := filepath.Join(root, name+".qage")
		args = append(args, "--input", path)
		if name != "missing" {
			fixtureCopy(t, path)
		}
		if name == "damaged" {
			b, e := os.ReadFile(path)
			if e != nil {
				t.Fatal(e)
			}
			b[len(b)-1] ^= 1
			if e = os.WriteFile(path, b, 0600); e != nil {
				t.Fatal(e)
			}
		}
	}
	if e := os.WriteFile(filepath.Join(output, "exists"), []byte("keep this"), 0600); e != nil {
		t.Fatal(e)
	}
	args = append(args, "--output-dir", output)
	var r BatchResult
	decryptJSON(t, context.Background(), args, 7, &r)
	if r.OK || r.Code != "BATCH_FAILED" || r.Total != 5 || r.Succeeded != 2 || r.Failed != 3 || r.Skipped != 0 {
		t.Fatalf("bad summary: %+v", r)
	}
	want := []string{"OK", "DECRYPTION_FAILED", "IO_ERROR", "DESTINATION_EXISTS", "OK"}
	for n, file := range r.Results {
		if file.Code != want[n] {
			t.Fatal("wrong failure classification", file.Code)
		}
	}
	assertFixturePlain(t, filepath.Join(output, "first"))
	assertFixturePlain(t, filepath.Join(output, "last"))
	b, e := os.ReadFile(filepath.Join(output, "exists"))
	if e != nil || string(b) != "keep this" {
		t.Fatal("existing destination was modified")
	}
	entries, e := os.ReadDir(output)
	if e != nil || len(entries) != 3 {
		t.Fatal("failed decrypt left output or temporary files", e)
	}
	original, _ := os.ReadFile(fixturePath("reference.qage"))
	for _, name := range []string{"first", "exists", "last"} {
		got, e := os.ReadFile(filepath.Join(root, name+".qage"))
		if e != nil || !bytes.Equal(original, got) {
			t.Fatal("source changed")
		}
	}
}

func TestDirectoryBatchPreservesTree(t *testing.T) {
	root := t.TempDir()
	input := filepath.Join(root, "backups")
	for _, rel := range []string{"top.qage", "2026-09/same.qage", "2026-10/same.qage"} {
		fixtureCopy(t, filepath.Join(input, filepath.FromSlash(rel)))
	}
	if e := os.WriteFile(filepath.Join(input, "ignore.txt"), []byte("not ciphertext"), 0600); e != nil {
		t.Fatal(e)
	}
	for _, recursive := range []bool{false, true} {
		t.Run(map[bool]string{false: "top_only", true: "recursive"}[recursive], func(t *testing.T) {
			output := filepath.Join(root, map[bool]string{false: "out-top", true: "out-tree"}[recursive])
			args := append(fixtureKeyArgs("A", "B"), "--input-dir", input, "--output-dir", output)
			want := 1
			if recursive {
				args = append(args, "--recursive")
				want = 3
			}
			var r BatchResult
			decryptJSON(t, context.Background(), args, 0, &r)
			if !r.OK || r.Total != want || r.Succeeded != want {
				t.Fatalf("bad summary: %+v", r)
			}
			assertFixturePlain(t, filepath.Join(output, "top"))
			if recursive {
				assertFixturePlain(t, filepath.Join(output, "2026-09", "same"))
				assertFixturePlain(t, filepath.Join(output, "2026-10", "same"))
			}
		})
	}
}

func TestBatchRejectsAmbiguousPathsAndArguments(t *testing.T) {
	root := t.TempDir()
	one, two := filepath.Join(root, "one", "same.qage"), filepath.Join(root, "two", "same.qage")
	fixtureCopy(t, one)
	fixtureCopy(t, two)
	output := filepath.Join(root, "no-output")
	cases := [][]string{
		{"--input", one, "--input", one},
		{"--input", one, "--input", two, "--output-dir", output},
		{"--input", one, "--input", two, "--output", filepath.Join(output, "single")},
		{"--input", one, "--recursive"},
		{"--input", one, "--input-dir", root},
		{"--input", one, "--output", one},
		{"--input", one, "--output", "x", "--output-dir", output},
		{"--input-dir", t.TempDir()},
	}
	for n, flags := range cases {
		t.Run(string(rune('A'+n)), func(t *testing.T) {
			var r Result
			decryptJSON(t, context.Background(), append(fixtureKeyArgs("A", "B"), flags...), 2, &r)
			if r.OK || r.Code != "INVALID_ARGUMENTS" {
				t.Fatal("bad argument result")
			}
		})
	}
	if _, e := os.Lstat(output); !os.IsNotExist(e) {
		t.Fatal("argument failure created output directory")
	}
}

func TestBatchDuplicateKeysFailBeforeOutput(t *testing.T) {
	root := t.TempDir()
	one, two := filepath.Join(root, "one.qage"), filepath.Join(root, "two.qage")
	fixtureCopy(t, one)
	fixtureCopy(t, two)
	output := filepath.Join(root, "absent")
	var r Result
	args := append(fixtureKeyArgs("A", "A"), "--input", one, "--input", two, "--output-dir", output)
	decryptJSON(t, context.Background(), args, 6, &r)
	if r.OK || r.Code != "DECRYPTION_FAILED" {
		t.Fatal("duplicate keys accepted")
	}
	if _, e := os.Lstat(output); !os.IsNotExist(e) {
		t.Fatal("invalid keys created output")
	}
}

type cancelWriter struct {
	io.Writer
	cancel context.CancelFunc
}

func (w cancelWriter) Write(b []byte) (int, error) {
	n, e := w.Writer.Write(b)
	w.cancel()
	return n, e
}

func TestBatchCancellationKeepsCompletedFile(t *testing.T) {
	root := t.TempDir()
	one, two := filepath.Join(root, "one.qage"), filepath.Join(root, "two.qage")
	fixtureCopy(t, one)
	fixtureCopy(t, two)
	output := filepath.Join(root, "output")
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	var out, errout bytes.Buffer
	args := append(fixtureKeyArgs("A", "B"), "--input", one, "--input", two, "--output-dir", output)
	code := RunDecrypt(ctx, args, cancelWriter{&out, cancel}, &errout)
	if code != 130 || !strings.Contains(out.String(), "succeeded: 1; failed: 0; skipped: 1") {
		t.Fatal("cancellation did not stop the batch", code, &out, &errout)
	}
	assertFixturePlain(t, filepath.Join(output, "one"))
	entries, e := os.ReadDir(output)
	if e != nil || len(entries) != 1 {
		t.Fatal("cancellation left additional output", e)
	}
}

func TestSingleDecryptCompatibility(t *testing.T) {
	root := t.TempDir()
	cipher := filepath.Join(root, "renamed.enc")
	fixtureCopy(t, cipher)
	var r Result
	args := append(fixtureKeyArgs("B", "C"), "--input", cipher)
	decryptJSON(t, context.Background(), args, 0, &r)
	if !r.OK || r.Output != cipher+".decrypted" {
		t.Fatal("single-file naming changed")
	}
	assertFixturePlain(t, r.Output)
}
