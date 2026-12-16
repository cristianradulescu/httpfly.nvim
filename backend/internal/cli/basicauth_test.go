package cli

import (
	"io"
	"net/http"
	"net/http/httptest"
	"testing"
)

// The server must see credentials it can decode, whichever way the
// .http file spells them.
func TestRunSendsBasicAuthEncoded(t *testing.T) {
	var gotUser, gotPass string
	var gotOK bool
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		gotUser, gotPass, gotOK = r.BasicAuth()
	}))
	defer srv.Close()

	for _, header := range []string{
		"Authorization: Basic {{username}}:{{password}}",
		"Authorization: Basic {{username}} {{password}}",
		"Authorization: Basic dXNlcjpwYTpzcw==",
	} {
		t.Run(header, func(t *testing.T) {
			gotUser, gotPass, gotOK = "", "", false
			path := writeHTTPFile(t, "@username = user\n@password = pa:ss\n###\n# @name Get\nGET "+srv.URL+" HTTP/1.1\n"+header+"\n")
			if err := runCommand([]string{path}, io.Discard, io.Discard); err != nil {
				t.Fatalf("runCommand: %v", err)
			}
			if !gotOK || gotUser != "user" || gotPass != "pa:ss" {
				t.Errorf("server got BasicAuth() = (%q, %q, %v), want (\"user\", \"pa:ss\", true)", gotUser, gotPass, gotOK)
			}
		})
	}
}
