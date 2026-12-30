package bridge

import (
	"bytes"
	"context"
	"crypto/sha256"
	"encoding/json"
	"io"
	"os"
	"os/exec"
	"path/filepath"
	"strconv"
	"strings"
	"sync"
	"testing"

	"qenc.local/public/internal/threshold"
)

func createSet(t *testing.T, root string) (string, []string) {
	t.Helper()
	dir, err := NewTask().GenerateKeys(root)
	if err != nil {
		t.Fatal(err)
	}
	keys, err := filepath.Glob(filepath.Join(dir, "*.qkey"))
	if err != nil || len(keys) != 3 {
		t.Fatal("key generation incomplete", err)
	}
	return filepath.Join(dir, "public.qpub"), keys
}

func writeData(t *testing.T, path string, b []byte) {
	t.Helper()
	if err := os.WriteFile(path, b, 0600); err != nil {
		t.Fatal(err)
	}
}

func equalFile(t *testing.T, path string, want []byte) {
	t.Helper()
	b, err := os.ReadFile(path)
	if err != nil || !bytes.Equal(b, want) {
		t.Fatal("file content mismatch", err)
	}
}

func TestBridgeKeyPairsAndAuthenticatedFailures(t *testing.T) {
	root := t.TempDir()
	pub, keys := createSet(t, root)
	_, foreign := createSet(t, root)
	plaintext := bytes.Repeat([]byte("binary\x00\xff\x80"), 10000)
	source := filepath.Join(root, "源 data")
	cipher := filepath.Join(root, "cipher.qage")
	writeData(t, source, plaintext)
	if err := NewTask().EncryptFile(source, cipher, pub); err != nil {
		t.Fatal(err)
	}
	for n, pair := range [][3]int{{0, 1, -1}, {0, 2, -1}, {1, 2, -1}, {0, 1, 2}} {
		third := ""
		if pair[2] >= 0 {
			third = keys[pair[2]]
		}
		out := filepath.Join(root, string(rune('a'+n)))
		if err := NewTask().DecryptFile(cipher, out, keys[pair[0]], keys[pair[1]], third); err != nil {
			t.Fatal("valid pair failed", err)
		}
		equalFile(t, out, plaintext)
	}
	for n, pair := range [][2]string{{keys[0], keys[0]}, {keys[0], foreign[0]}, {foreign[0], foreign[1]}} {
		out := filepath.Join(root, string(rune('x'+n)))
		err := NewTask().DecryptFile(cipher, out, pair[0], pair[1], "")
		if err == nil || err.Error() != "DECRYPTION_FAILED" {
			t.Fatal("bad key accepted or error disclosed details", err)
		}
		if _, err = os.Stat(out); !os.IsNotExist(err) {
			t.Fatal("failure left plaintext")
		}
	}
	b, err := os.ReadFile(cipher)
	if err != nil {
		t.Fatal(err)
	}
	for name, mutation := range map[string]func([]byte) []byte{
		"tamper":   func(b []byte) []byte { b[len(b)-1] ^= 0x40; return b },
		"truncate": func(b []byte) []byte { return b[:len(b)-1] },
	} {
		t.Run(name, func(t *testing.T) {
			bad, out := filepath.Join(root, name+".qage"), filepath.Join(root, name)
			writeData(t, bad, mutation(bytes.Clone(b)))
			if err := NewTask().DecryptFile(bad, out, keys[0], keys[1], ""); err == nil {
				t.Fatal("corruption accepted")
			}
			if _, err := os.Stat(out); !os.IsNotExist(err) {
				t.Fatal("corruption left plaintext")
			}
		})
	}
	existing := filepath.Join(root, "existing")
	writeData(t, existing, []byte("preserve"))
	if err := NewTask().DecryptFile(cipher, existing, keys[0], keys[1], ""); err == nil || err.Error() != "DESTINATION_EXISTS" {
		t.Fatal("overwrite not rejected", err)
	}
	equalFile(t, existing, []byte("preserve"))
	equalFile(t, source, plaintext)
}

func cancelAfterProgress(task *Task) {
	task.hook = func(done, total int64) {
		if done > 0 {
			task.Cancel()
		}
	}
}

func TestBridgeCancellationAndPublication(t *testing.T) {
	root := t.TempDir()
	pub, keys := createSet(t, root)
	plain := filepath.Join(root, "plain")
	data := bytes.Repeat([]byte("0123456789abcdef"), 1<<17)
	writeData(t, plain, data)
	cipher := filepath.Join(root, "data.qage")
	task := NewTask()
	cancelAfterProgress(task)
	if err := task.EncryptFile(plain, cipher, pub); err == nil || err.Error() != "CANCELED" {
		t.Fatal("expected cancellation", err)
	}
	if _, err := os.Stat(cipher); !os.IsNotExist(err) {
		t.Fatal("canceled encryption published output")
	}
	if err := task.EncryptFile(plain, cipher, pub); err == nil || err.Error() != "CANCELED" {
		t.Fatal("canceled task reused", err)
	}
	if err := NewTask().EncryptFile(plain, cipher, pub); err != nil {
		t.Fatal(err)
	}
	private := filepath.Join(root, "private")
	if err := NewTask().DecryptFile(cipher, private, keys[0], keys[1], ""); err != nil {
		t.Fatal(err)
	}
	target := filepath.Join(root, "export")
	task = NewTask()
	cancelAfterProgress(task)
	if err := task.PublishFile(private, target); err == nil || err.Error() != "CANCELED" {
		t.Fatal("expected cancellation during export", err)
	}
	if _, err := os.Stat(target); !os.IsNotExist(err) {
		t.Fatal("canceled export published output")
	}
	if err := NewTask().PublishFile(private, target); err != nil {
		t.Fatal(err)
	}
	equalFile(t, target, data)
	if err := NewTask().PublishFile(private, target); err == nil || err.Error() != "DESTINATION_EXISTS" {
		t.Fatal("export overwrote existing file", err)
	}
	equalFile(t, target, data)
	entries, err := os.ReadDir(root)
	if err != nil {
		t.Fatal(err)
	}
	for _, e := range entries {
		if strings.HasPrefix(e.Name(), ".qenc-tmp-") {
			t.Fatal("temporary output left behind")
		}
	}
	if err := publicError(diskFull); err == nil || err.Error() != "NO_SPACE" {
		t.Fatal("disk-full classification", err)
	}
}

type blockedProgress struct {
	once    sync.Once
	started chan struct{}
	release chan struct{}
}

func (p *blockedProgress) OnProgress(done, total int64) {
	if done > 0 {
		p.once.Do(func() { close(p.started); <-p.release })
	}
}

func TestBridgeRejectsConcurrentUse(t *testing.T) {
	root := t.TempDir()
	pub, _ := createSet(t, root)
	source := filepath.Join(root, "source")
	writeData(t, source, bytes.Repeat([]byte("a"), 1<<20))
	output := filepath.Join(root, "data.qage")
	task := NewTask()
	progress := &blockedProgress{started: make(chan struct{}), release: make(chan struct{})}
	done := make(chan error, 1)
	task.hook = progress.OnProgress
	go func() { done <- task.EncryptFile(source, output, pub) }()
	<-progress.started
	if err := task.PublishFile(source, filepath.Join(root, "unwanted")); err == nil || err.Error() != "BUSY" {
		t.Fatal("concurrent operation was accepted", err)
	}
	task.Cancel()
	close(progress.release)
	if err := <-done; err == nil || err.Error() != "CANCELED" {
		t.Fatal("operation did not cancel", err)
	}
	if _, err := os.Stat(output); !os.IsNotExist(err) {
		t.Fatal("canceled operation left output")
	}
}

func TestBridgeLargeStreaming(t *testing.T) {
	if os.Getenv("QENC_LARGE_TEST") != "1" {
		t.Skip("set QENC_LARGE_TEST=1 for the 100 MiB bridge streaming test")
	}
	root := t.TempDir()
	pub, keys := createSet(t, root)
	source := filepath.Join(root, "large")
	f, err := os.OpenFile(source, os.O_CREATE|os.O_EXCL|os.O_WRONLY, 0600)
	if err != nil {
		t.Fatal(err)
	}
	block := bytes.Repeat([]byte{0, 1, 0x80, 0xff}, 256*1024)
	h := sha256.New()
	for range 100 {
		if _, err = f.Write(block); err != nil {
			t.Fatal(err)
		}
		_, _ = h.Write(block)
	}
	if err = f.Close(); err != nil {
		t.Fatal(err)
	}
	cipher, output := filepath.Join(root, "large.qage"), filepath.Join(root, "restored")
	if err = NewTask().EncryptFile(source, cipher, pub); err != nil {
		t.Fatal(err)
	}
	if err = NewTask().DecryptFile(cipher, output, keys[1], keys[2], ""); err != nil {
		t.Fatal(err)
	}
	f, err = os.Open(output)
	if err != nil {
		t.Fatal(err)
	}
	defer f.Close()
	actual := sha256.New()
	if _, err = io.Copy(actual, f); err != nil || !bytes.Equal(actual.Sum(nil), h.Sum(nil)) {
		t.Fatal("large restore differs", err)
	}
}

// Run against an isolated, capacity-limited filesystem. Only the newly-created
// subdirectory is touched; normal test runs do not require such a mount.
func TestActualDiskFullCleanup(t *testing.T) {
	parent := os.Getenv("QENC_FULL_DISK_DIR")
	if parent == "" {
		t.Skip("set QENC_FULL_DISK_DIR to an isolated filesystem smaller than 2 MiB")
	}
	limited, err := os.MkdirTemp(parent, "qenc-full-")
	if err != nil {
		t.Fatal(err)
	}
	defer os.RemoveAll(limited)
	root := t.TempDir()
	pub, keys := createSet(t, root)
	source := filepath.Join(root, "source")
	data := bytes.Repeat([]byte{0x5a, 0, 0xff, 0x80}, 512*1024)
	writeData(t, source, data)
	for _, operation := range []struct {
		name string
		run  func(target string) error
	}{
		{"encrypt", func(target string) error { return NewTask().EncryptFile(source, target, pub) }},
		{"publish", func(target string) error { return NewTask().PublishFile(source, target) }},
	} {
		t.Run(operation.name, func(t *testing.T) {
			target := filepath.Join(limited, operation.name)
			err := operation.run(target)
			if err == nil || err.Error() != "NO_SPACE" {
				t.Fatal("expected NO_SPACE", err)
			}
			entries, e := os.ReadDir(limited)
			if e != nil || len(entries) != 0 {
				t.Fatal("failed operation left output", e)
			}
		})
	}
	cipher := filepath.Join(root, "cipher.qage")
	if err = NewTask().EncryptFile(source, cipher, pub); err != nil {
		t.Fatal(err)
	}
	target := filepath.Join(limited, "decrypt")
	if err = NewTask().DecryptFile(cipher, target, keys[0], keys[1], ""); err == nil || err.Error() != "NO_SPACE" {
		t.Fatal("expected decrypt NO_SPACE", err)
	}
	if entries, e := os.ReadDir(limited); e != nil || len(entries) != 0 {
		t.Fatal("failed decrypt left plaintext", e)
	}
	equalFile(t, source, data)
}

func TestBridgePublishedFixture(t *testing.T) {
	fixture := filepath.Join("..", "threshold", "testdata")
	want, err := os.ReadFile(filepath.Join(fixture, "plaintext.bin"))
	if err != nil {
		t.Fatal(err)
	}
	root := t.TempDir()
	for _, pair := range [][2]string{{"A", "B"}, {"A", "C"}, {"B", "C"}} {
		out := filepath.Join(root, pair[0]+pair[1])
		if err := NewTask().DecryptFile(filepath.Join(fixture, "reference.qage"), out, filepath.Join(fixture, pair[0]+".txt"), filepath.Join(fixture, pair[1]+".txt"), ""); err != nil {
			t.Fatal(err)
		}
		equalFile(t, out, want)
	}
	ids, err := PublicKeyIDs(filepath.Join(fixture, "public.qpub"))
	if err != nil || len(ids) != 3 {
		t.Fatal("public key IDs", err)
	}
	named, cipherIDs, err := CipherKeyIDs(filepath.Join(fixture, "reference.qage"))
	if err != nil || strings.Join(ids, " ") != strings.Join(cipherIDs, " ") {
		t.Fatal("ciphertext names other keys", err)
	}
	for _, name := range []string{"A.txt", "B.txt", "C.txt"} {
		id, err := PrivateKeyID(filepath.Join(fixture, name))
		if err != nil || !strings.Contains(strings.Join(ids, " "), id) {
			t.Fatal("private key ID", err)
		}
	}
	for _, name := range []string{"public.qpub", "plaintext.bin", "A.txt"} {
		if _, _, err := CipherKeyIDs(filepath.Join(fixture, name)); err == nil {
			t.Fatal("not a ciphertext, but accepted: " + name)
		}
	}
	got, err := PublicFingerprint(filepath.Join(fixture, "public.qpub"))
	if err != nil {
		t.Fatal(err)
	}
	expected, _ := os.ReadFile(filepath.Join(fixture, "fingerprint.txt"))
	if got != strings.TrimSuffix(string(expected), "\n") || got != named {
		t.Fatal("fingerprint differs")
	}
}

// The released Linux CLIs act as a separate implementation entry point.
// This is host interoperability, not an Apple-device execution claim.
func TestBridgeAgainstReleasedLinuxCLIs(t *testing.T) {
	bin := os.Getenv("QENC_REFERENCE_CLI_DIR")
	if bin == "" {
		t.Skip("set QENC_REFERENCE_CLI_DIR to the existing Linux release")
	}
	root := t.TempDir()
	pub, keys := createSet(t, root)
	fixture := filepath.Join("..", "threshold", "testdata")
	for _, size := range []int{0, 1, 65536, 65537, 4<<20 + 1} {
		t.Run(strconv.Itoa(size), func(t *testing.T) {
			work := t.TempDir()
			plain := bytes.Repeat([]byte{0, 1, 0x80, 0xff}, (size+3)/4)[:size]
			source := filepath.Join(work, "input")
			writeData(t, source, plain)
			linuxCipher := filepath.Join(work, "linux.qage")
			cmd := exec.CommandContext(context.Background(), filepath.Join(bin, "qenc-encrypt"), "encrypt", "--input", source, "--output", linuxCipher, "--public-key", pub, "--config-dir", filepath.Join(work, "config"), "--json")
			out, err := cmd.Output()
			if err != nil {
				t.Fatal("reference encryption failed", err)
			}
			var r struct {
				OK bool `json:"ok"`
			}
			if json.Unmarshal(out, &r) != nil || !r.OK {
				t.Fatal("reference encryption result invalid")
			}
			for n, pair := range [][2]int{{0, 1}, {0, 2}, {1, 2}} {
				target := filepath.Join(work, string(rune('a'+n)))
				if err := NewTask().DecryptFile(linuxCipher, target, keys[pair[0]], keys[pair[1]], ""); err != nil {
					t.Fatal("bridge failed to decrypt reference", err)
				}
				equalFile(t, target, plain)
			}
			bridgeCipher := filepath.Join(work, "bridge.qage")
			if err := NewTask().EncryptFile(source, bridgeCipher, pub); err != nil {
				t.Fatal(err)
			}
			for n, pair := range [][2]int{{0, 1}, {0, 2}, {1, 2}} {
				target := filepath.Join(work, string(rune('x'+n)))
				cmd := exec.Command(filepath.Join(bin, "qenc-decrypt-cli"), "--input", bridgeCipher, "--key", keys[pair[0]], "--key", keys[pair[1]], "--output", target, "--json")
				if out, err = cmd.CombinedOutput(); err != nil {
					t.Fatalf("reference decrypt failed: %v %s", err, out)
				}
				equalFile(t, target, plain)
			}
		})
	}
	if _, err := threshold.ParsePublic(mustRead(t, filepath.Join(fixture, "public.qpub"))); err != nil {
		t.Fatal(err)
	}
}

func mustRead(t *testing.T, path string) []byte {
	t.Helper()
	b, err := os.ReadFile(path)
	if err != nil {
		t.Fatal(err)
	}
	return b
}
