package cli

import (
	"bytes"
	"encoding/json"
	"errors"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestRunDownloadSavesBodyToFile(t *testing.T) {
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Write([]byte{0xFF, 0xD8, 0xFF, 0x00, 0x01, 0x02}) // arbitrary "binary" bytes
	}))
	defer srv.Close()

	dir := t.TempDir()
	out := filepath.Join(dir, "photo.jpg")
	path := writeHTTPFile(t, "###\n# @name Get\nGET "+srv.URL+" HTTP/1.1\n")

	var stdout bytes.Buffer
	if err := runCommand([]string{"-download", out, path}, &stdout, io.Discard); err != nil {
		t.Fatalf("runCommand: %v", err)
	}

	got, err := os.ReadFile(out)
	if err != nil {
		t.Fatalf("reading downloaded file: %v", err)
	}
	want := []byte{0xFF, 0xD8, 0xFF, 0x00, 0x01, 0x02}
	if !bytes.Equal(got, want) {
		t.Errorf("downloaded file content = %v, want %v", got, want)
	}

	stdoutStr := stdout.String()
	if !strings.Contains(stdoutStr, "[saved 6 bytes to "+out+"]") {
		t.Errorf("stdout = %q, want a \"[saved 6 bytes to ...]\" confirmation", stdoutStr)
	}
	if strings.Contains(stdoutStr, "\xFF\xD8") {
		t.Errorf("stdout = %q, raw body bytes leaked into terminal output", stdoutStr)
	}
}

func TestRunDownloadJSONModeEmptiesBodyAndAddsDownloadPath(t *testing.T) {
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Write([]byte("hello"))
	}))
	defer srv.Close()

	dir := t.TempDir()
	out := filepath.Join(dir, "body.bin")
	path := writeHTTPFile(t, "###\n# @name Get\nGET "+srv.URL+" HTTP/1.1\n")

	var stdout bytes.Buffer
	if err := runCommand([]string{"-download", out, "-json", path}, &stdout, io.Discard); err != nil {
		t.Fatalf("runCommand: %v", err)
	}

	jsonOut := stdout.String()
	if strings.Contains(jsonOut, `"body": "hello"`) {
		t.Errorf("JSON output = %s, want body emptied when downloading", jsonOut)
	}
	if !strings.Contains(jsonOut, `"download_path": "`+out+`"`) {
		t.Errorf("JSON output = %s, want a download_path field with %q", jsonOut, out)
	}
}

func TestRunDownloadRequiresSingleRequest(t *testing.T) {
	path := writeHTTPFile(t, "###\n# @name A\nGET http://localhost:8080/a HTTP/1.1\n\n###\n# @name B\nGET http://localhost:8080/b HTTP/1.1\n")
	dir := t.TempDir()

	var stdout bytes.Buffer
	err := runCommand([]string{"-download", filepath.Join(dir, "out.bin"), path}, &stdout, io.Discard)
	if err == nil {
		t.Fatal("expected an error when -download is used with more than one selected request")
	}
}

func TestRunDownloadAndSilentAreMutuallyExclusive(t *testing.T) {
	path := writeHTTPFile(t, "###\n# @name Get\nGET http://localhost:8080/get HTTP/1.1\n")
	dir := t.TempDir()

	var stdout bytes.Buffer
	err := runCommand([]string{"-download", filepath.Join(dir, "out.bin"), "-s", path}, &stdout, io.Discard)
	if err == nil {
		t.Fatal("expected an error when -download and -silent are combined")
	}
}

func TestRunDownloadFailsClearlyWhenParentDirMissing(t *testing.T) {
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Write([]byte("data"))
	}))
	defer srv.Close()

	path := writeHTTPFile(t, "###\n# @name Get\nGET "+srv.URL+" HTTP/1.1\n")
	missingDir := filepath.Join(t.TempDir(), "does-not-exist", "out.bin")

	var stdout bytes.Buffer
	err := runCommand([]string{"-download", missingDir, path}, &stdout, io.Discard)
	if err == nil {
		t.Fatal("expected an error when the download path's parent directory doesn't exist")
	}
}

func TestRunDownloadWriteFailureIsTheRequestsError(t *testing.T) {
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Write([]byte("data"))
	}))
	defer srv.Close()

	path := writeHTTPFile(t, "###\n# @name Get\nGET "+srv.URL+" HTTP/1.1\n")
	target := filepath.Join(t.TempDir(), "does-not-exist", "out.bin")

	// -json: still a complete JSON array, with the failure as the
	// request's own "error", and a failing exit status.
	var stdout bytes.Buffer
	err := runCommand([]string{"-download", target, "-json", path}, &stdout, io.Discard)
	if !errors.Is(err, ErrSilent) {
		t.Fatalf("runCommand err = %v, want ErrSilent (a failed request in -json mode)", err)
	}
	var results []jsonResult
	if err := json.Unmarshal(stdout.Bytes(), &results); err != nil {
		t.Fatalf("stdout isn't a JSON array (%v): %q", err, stdout.String())
	}
	if len(results) != 1 {
		t.Fatalf("got %d results, want 1: %+v", len(results), results)
	}
	if got := results[0].Error; !strings.Contains(got, "-download") || !strings.Contains(got, "200 OK") || !strings.Contains(got, target) {
		t.Errorf("error = %q, want it to name -download, the response status and the target path", got)
	}
	if results[0].Response != nil {
		t.Errorf("response = %+v, want none alongside an error", results[0].Response)
	}

	// Plain output: the same error under the request, and the usual
	// "N of M request(s) failed" summary.
	stdout.Reset()
	err = runCommand([]string{"-download", target, path}, &stdout, io.Discard)
	if err == nil || !strings.Contains(err.Error(), "1 of 1 request(s) failed") {
		t.Errorf("runCommand err = %v, want the failure summary", err)
	}
	if got := stdout.String(); !strings.Contains(got, "=== Get ===") || !strings.Contains(got, "error: -download: could not save the response body") {
		t.Errorf("stdout = %q, want the request printed with its -download error", got)
	}
}

func TestRunDownloadOverwritesExistingFile(t *testing.T) {
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Write([]byte("new-content"))
	}))
	defer srv.Close()

	dir := t.TempDir()
	out := filepath.Join(dir, "out.bin")
	if err := os.WriteFile(out, []byte("old-content-that-is-longer"), 0o644); err != nil {
		t.Fatal(err)
	}
	path := writeHTTPFile(t, "###\n# @name Get\nGET "+srv.URL+" HTTP/1.1\n")

	var stdout bytes.Buffer
	if err := runCommand([]string{"-download", out, path}, &stdout, io.Discard); err != nil {
		t.Fatalf("runCommand: %v", err)
	}

	got, err := os.ReadFile(out)
	if err != nil {
		t.Fatal(err)
	}
	if string(got) != "new-content" {
		t.Errorf("file content = %q, want it fully overwritten to %q", got, "new-content")
	}
}

func TestRunDownloadNotWrittenOnTransportFailure(t *testing.T) {
	dir := t.TempDir()
	out := filepath.Join(dir, "out.bin")
	path := writeHTTPFile(t, "###\n# @name Fails\nGET http://127.0.0.1:1/get HTTP/1.1\n")

	var stdout bytes.Buffer
	err := runCommand([]string{"-download", out, path}, &stdout, io.Discard)
	if err == nil {
		t.Fatal("expected an error since the request itself failed to send")
	}
	if _, statErr := os.Stat(out); statErr == nil {
		t.Error("download file was created despite the request failing to send")
	}
}
