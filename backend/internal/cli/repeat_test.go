package cli

import (
	"bytes"
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync"
	"testing"
	"time"
)

// echoServer replies with each request's query string and records them.
func echoServer(t *testing.T) (*httptest.Server, func() []string) {
	t.Helper()
	var mu sync.Mutex
	var got []string
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		mu.Lock()
		got = append(got, r.URL.RawQuery)
		mu.Unlock()
		if r.URL.Query().Get("id") == "fail" {
			w.WriteHeader(http.StatusInternalServerError)
		}
		w.Write([]byte(r.URL.RawQuery))
	}))
	t.Cleanup(srv.Close)
	return srv, func() []string {
		mu.Lock()
		defer mu.Unlock()
		return append([]string(nil), got...)
	}
}

func runJSON(t *testing.T, args ...string) ([]map[string]any, error) {
	t.Helper()
	var stdout bytes.Buffer
	err := runCommand(append([]string{"-json"}, args...), &stdout, io.Discard)
	var out []map[string]any
	if jerr := json.Unmarshal(stdout.Bytes(), &out); jerr != nil {
		t.Fatalf("stdout isn't a JSON array: %v\n%s", jerr, stdout.String())
	}
	return out, err
}

func TestRunRepeatList(t *testing.T) {
	t.Chdir(t.TempDir())
	srv, got := echoServer(t)
	path := writeHTTPFile(t, "@user_id = prelude\n###\n# @name GetUser\n# @repeat user_id = 101, 102 ,103\n@user_id = local\nGET "+srv.URL+"/?id={{user_id}}&i={{repeat_index}}&n={{repeat_count}}\n")

	out, err := runJSON(t, path)
	if err != nil {
		t.Fatalf("run: %v", err)
	}
	want := []string{"id=101&i=1&n=3", "id=102&i=2&n=3", "id=103&i=3&n=3"}
	if g := got(); strings.Join(g, " ") != strings.Join(want, " ") {
		t.Fatalf("sent %v, want %v", g, want)
	}
	if len(out) != 3 {
		t.Fatalf("got %d results, want 3", len(out))
	}
	it := out[1]["iteration"].(map[string]any)
	if it["index"] != 2.0 || it["count"] != 3.0 || it["vars"].(map[string]any)["user_id"] != "102" {
		t.Errorf("iteration = %v", it)
	}
	if out[1]["name"] != "GetUser" {
		t.Errorf("name = %v", out[1]["name"])
	}
}

func TestRunRepeatCountHasNoVars(t *testing.T) {
	t.Chdir(t.TempDir())
	srv, got := echoServer(t)
	path := writeHTTPFile(t, "###\n# @name Ping\n# @repeat 2\nGET "+srv.URL+"/?i={{repeat_index}}\n")

	out, err := runJSON(t, path)
	if err != nil {
		t.Fatalf("run: %v", err)
	}
	if g := got(); len(g) != 2 || g[0] != "i=1" || g[1] != "i=2" {
		t.Fatalf("sent %v", g)
	}
	if _, ok := out[0]["iteration"].(map[string]any)["vars"]; ok {
		t.Errorf("a count's iteration has vars: %v", out[0]["iteration"])
	}
}

func TestRunWithoutRepeatHasNoIteration(t *testing.T) {
	t.Chdir(t.TempDir())
	srv, _ := echoServer(t)
	path := writeHTTPFile(t, "###\n# @name Once\nGET "+srv.URL+"/\n")
	out, err := runJSON(t, path)
	if err != nil {
		t.Fatalf("run: %v", err)
	}
	if _, ok := out[0]["iteration"]; ok {
		t.Errorf("iteration present without @repeat: %v", out[0])
	}
}

func TestRunRepeatScriptsSeeIterationAndShareGlobals(t *testing.T) {
	t.Chdir(t.TempDir())
	srv, got := echoServer(t)
	path := writeHTTPFile(t, `###
# @name Chain
# @repeat id = a, b, c
< {%
  local prev = client.global:get("seen") or ""
  client.global:set("seen", prev .. client.iteration.vars.id .. client.iteration.index .. "of" .. client.iteration.count .. "-")
%}
GET `+srv.URL+`/?seen={{seen}}
`)
	if _, err := runJSON(t, path); err != nil {
		t.Fatalf("run: %v", err)
	}
	g := got()
	if len(g) != 3 || g[2] != "seen=a1of3-b2of3-c3of3-" {
		t.Errorf("sent %v", g)
	}
}

func TestRunRepeatContinuesAfterFailure(t *testing.T) {
	t.Chdir(t.TempDir())
	srv, got := echoServer(t)
	path := writeHTTPFile(t, "###\n# @name Mixed\n# @repeat id = 1, fail, 3\nGET "+srv.URL+"/?id={{id}}\n\n> {%\nif response.status ~= 200 then error(\"bad\") end\n%}\n")

	var stdout bytes.Buffer
	err := runCommand([]string{path}, &stdout, io.Discard)
	if err == nil || !strings.Contains(err.Error(), "1 of 3") {
		t.Errorf("err = %v, want \"1 of 3 request(s) failed\"", err)
	}
	if len(got()) != 3 {
		t.Errorf("sent %v, want all 3", got())
	}
	if !strings.Contains(stdout.String(), "=== Mixed [2/3] id=fail ===") {
		t.Errorf("plain output lacks the iteration label:\n%s", stdout.String())
	}
}

func TestRunRepeatDelay(t *testing.T) {
	t.Chdir(t.TempDir())
	srv, _ := echoServer(t)
	path := writeHTTPFile(t, "###\n# @name Slow\n# @repeat 3\n# @repeat-delay 100ms\nGET "+srv.URL+"/\n")
	start := time.Now()
	if _, err := runJSON(t, path); err != nil {
		t.Fatalf("run: %v", err)
	}
	if d := time.Since(start); d < 200*time.Millisecond {
		t.Errorf("3 iterations with a 100ms delay took %s, want >= 200ms (between iterations only)", d)
	}
}

func TestRunRepeatRefusesDownloadFlag(t *testing.T) {
	t.Chdir(t.TempDir())
	path := writeHTTPFile(t, "###\n# @name R\n# @repeat 2\nGET http://127.0.0.1:1/\n")
	err := runCommand([]string{"-download", "out.bin", path}, io.Discard, io.Discard)
	if err == nil || !strings.Contains(err.Error(), "@repeat") {
		t.Errorf("err = %v, want a refusal naming @repeat", err)
	}
}

func TestConvertToCurlRepeatEmitsOnePerIteration(t *testing.T) {
	t.Chdir(t.TempDir())
	path := writeHTTPFile(t, "###\n# @name R\n# @repeat id = 7, 8\nGET http://example.com/?id={{id}}\n")
	var stdout bytes.Buffer
	if err := convertCommand([]string{"to-curl", path}, nil, &stdout, io.Discard); err != nil {
		t.Fatalf("convert: %v", err)
	}
	out := stdout.String()
	for _, want := range []string{"# R [1/2] id=7", "id=7", "# R [2/2] id=8", "id=8"} {
		if !strings.Contains(out, want) {
			t.Errorf("output lacks %q:\n%s", want, out)
		}
	}
}
