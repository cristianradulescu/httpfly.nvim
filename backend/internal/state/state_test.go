package state

import (
	"fmt"
	"os"
	"path/filepath"
	"reflect"
	"strings"
	"testing"
)

func TestLoadMissingFileReturnsEmptyMap(t *testing.T) {
	dir := t.TempDir()
	vars, err := Load(dir, "")
	if err != nil {
		t.Fatalf("Load: %v", err)
	}
	if len(vars) != 0 {
		t.Errorf("vars = %+v, want empty", vars)
	}
}

func TestSaveThenLoadRoundTrips(t *testing.T) {
	dir := t.TempDir()
	want := map[string]string{"auth_token": "abc123"}

	if err := Save(dir, "", want); err != nil {
		t.Fatalf("Save: %v", err)
	}
	got, err := Load(dir, "")
	if err != nil {
		t.Fatalf("Load: %v", err)
	}
	if !reflect.DeepEqual(got, want) {
		t.Errorf("got %+v, want %+v", got, want)
	}
}

func TestSaveCreatesStateDir(t *testing.T) {
	dir := t.TempDir()
	if err := Save(dir, "", map[string]string{"x": "1"}); err != nil {
		t.Fatalf("Save: %v", err)
	}
	if _, err := os.Stat(filepath.Join(dir, Dir, FileName)); err != nil {
		t.Errorf("state file not created: %v", err)
	}
}

func TestSaveWritesAtomicallyWithPrivatePermissions(t *testing.T) {
	dir := t.TempDir()
	path := filepath.Join(dir, Dir, FileName)
	if err := Save(dir, "", map[string]string{"x": "1"}); err != nil {
		t.Fatalf("Save: %v", err)
	}
	// Replace the file with one that has looser permissions: Save must
	// still leave a 0600 file behind, since it writes a new one and
	// renames it into place rather than rewriting this one in place.
	if err := os.Chmod(path, 0o644); err != nil {
		t.Fatal(err)
	}
	before, err := os.Stat(path)
	if err != nil {
		t.Fatal(err)
	}
	if err := Save(dir, "dev", map[string]string{"y": "2"}); err != nil {
		t.Fatalf("Save: %v", err)
	}

	after, err := os.Stat(path)
	if err != nil {
		t.Fatal(err)
	}
	if perm := after.Mode().Perm(); perm != 0o600 {
		t.Errorf("state file mode = %o, want 600", perm)
	}
	if os.SameFile(before, after) {
		t.Error("state file was rewritten in place, want a new file renamed over it")
	}
	entries, err := os.ReadDir(filepath.Join(dir, Dir))
	if err != nil {
		t.Fatal(err)
	}
	if len(entries) != 1 || entries[0].Name() != FileName {
		var names []string
		for _, e := range entries {
			names = append(names, e.Name())
		}
		t.Errorf("state dir = %v, want only %s (no temporary file left behind)", names, FileName)
	}
	if got, err := Load(dir, ""); err != nil || got["x"] != "1" {
		t.Errorf("Load(\"\") = %+v, %v, want the earlier bucket kept", got, err)
	}
}

func TestSaveConcurrentReadersNeverSeePartialFile(t *testing.T) {
	dir := t.TempDir()
	big := make(map[string]string)
	for i := range 2000 {
		big[fmt.Sprintf("key%04d", i)] = strings.Repeat("v", 64)
	}
	if err := Save(dir, "", big); err != nil {
		t.Fatalf("Save: %v", err)
	}

	done := make(chan struct{})
	errs := make(chan error, 1)
	go func() {
		defer close(errs)
		for {
			select {
			case <-done:
				return
			default:
			}
			if _, err := Load(dir, ""); err != nil {
				errs <- err
				return
			}
		}
	}()
	for i := range 50 {
		big["counter"] = fmt.Sprint(i)
		if err := Save(dir, "", big); err != nil {
			t.Fatalf("Save: %v", err)
		}
	}
	close(done)
	if err := <-errs; err != nil {
		t.Errorf("a concurrent Load failed (saw a partial file?): %v", err)
	}
}

func TestSaveFailureLeavesExistingFileAlone(t *testing.T) {
	dir := t.TempDir()
	if err := Save(dir, "", map[string]string{"x": "1"}); err != nil {
		t.Fatalf("Save: %v", err)
	}
	stateDir := filepath.Join(dir, Dir)
	// No write permission on the directory: the temporary file can't be
	// created, so Save fails before touching the existing state file.
	if err := os.Chmod(stateDir, 0o500); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = os.Chmod(stateDir, 0o700) })
	if os.Geteuid() == 0 {
		t.Skip("running as root: directory permissions aren't enforced")
	}

	if err := Save(dir, "", map[string]string{"x": "2"}); err == nil {
		t.Fatal("Save into a read-only directory succeeded, want an error")
	}
	if got, err := Load(dir, ""); err != nil || got["x"] != "1" {
		t.Errorf("Load = %+v, %v, want the previous state intact", got, err)
	}
}

func TestEnvironmentsAreIsolated(t *testing.T) {
	dir := t.TempDir()
	if err := Save(dir, "dev", map[string]string{"token": "dev-token"}); err != nil {
		t.Fatalf("Save dev: %v", err)
	}
	if err := Save(dir, "prod", map[string]string{"token": "prod-token"}); err != nil {
		t.Fatalf("Save prod: %v", err)
	}

	dev, err := Load(dir, "dev")
	if err != nil {
		t.Fatalf("Load dev: %v", err)
	}
	if want := "dev-token"; dev["token"] != want {
		t.Errorf("dev token = %q, want %q", dev["token"], want)
	}

	prod, err := Load(dir, "prod")
	if err != nil {
		t.Fatalf("Load prod: %v", err)
	}
	if want := "prod-token"; prod["token"] != want {
		t.Errorf("prod token = %q, want %q", prod["token"], want)
	}
}

func TestSaveDoesNotClobberOtherEnvironments(t *testing.T) {
	dir := t.TempDir()
	if err := Save(dir, "dev", map[string]string{"a": "1"}); err != nil {
		t.Fatalf("Save dev: %v", err)
	}
	if err := Save(dir, "prod", map[string]string{"b": "2"}); err != nil {
		t.Fatalf("Save prod: %v", err)
	}

	dev, err := Load(dir, "dev")
	if err != nil {
		t.Fatalf("Load dev: %v", err)
	}
	if want := map[string]string{"a": "1"}; !reflect.DeepEqual(dev, want) {
		t.Errorf("dev = %+v, want %+v (unaffected by saving prod)", dev, want)
	}
}

func TestNoEnvBucketIsIsolatedFromNamedEnvironments(t *testing.T) {
	dir := t.TempDir()
	if err := Save(dir, "", map[string]string{"a": "no-env"}); err != nil {
		t.Fatalf("Save: %v", err)
	}
	if err := Save(dir, "dev", map[string]string{"a": "dev"}); err != nil {
		t.Fatalf("Save dev: %v", err)
	}

	noEnv, err := Load(dir, "")
	if err != nil {
		t.Fatalf("Load: %v", err)
	}
	if want := "no-env"; noEnv["a"] != want {
		t.Errorf("a = %q, want %q", noEnv["a"], want)
	}
}
