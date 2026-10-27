package appcli

import (
	"context"
	"os"
	"path/filepath"
	"testing"
)

func TestDirectoryBatchSkipsLinksAndSpecialFiles(t *testing.T) {
	root := t.TempDir()
	input, output := filepath.Join(root, "input"), filepath.Join(root, "output")
	fixtureCopy(t, filepath.Join(input, "ok.qage"))
	outside := filepath.Join(root, "outside")
	fixtureCopy(t, filepath.Join(outside, "outside.qage"))
	for link, target := range map[string]string{"file.qage": filepath.Join(outside, "outside.qage"), "linked-dir": outside} {
		if e := os.Symlink(target, filepath.Join(input, link)); e != nil {
			t.Fatal(e)
		}
	}
	args := append(fixtureKeyArgs("A", "B"), "--input-dir", input, "--recursive", "--output-dir", output)
	var r BatchResult
	decryptJSON(t, context.Background(), args, 0, &r)
	if r.Total != 1 || r.Succeeded != 1 {
		t.Fatal("followed symlink")
	}
	st, e := os.Stat(output)
	if e != nil || st.Mode().Perm() != 0700 {
		t.Fatal("unsafe output directory permissions", e)
	}
	st, e = os.Stat(filepath.Join(output, "ok"))
	if e != nil || st.Mode().Perm() != 0600 {
		t.Fatal("unsafe plaintext permissions", e)
	}
	link := filepath.Join(root, "output-link")
	if e = os.Symlink(outside, link); e != nil {
		t.Fatal(e)
	}
	var failed BatchResult
	args = append(fixtureKeyArgs("A", "B"), "--input-dir", input, "--output-dir", link)
	decryptJSON(t, context.Background(), args, 7, &failed)
	if failed.Failed != 1 || failed.Results[0].Code != "IO_ERROR" {
		t.Fatal("output symlink accepted")
	}
	if _, e = os.Lstat(filepath.Join(outside, "ok")); !os.IsNotExist(e) {
		t.Fatal("wrote through output symlink")
	}
}
