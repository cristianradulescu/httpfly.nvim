package parser

import (
	"encoding/base64"
	"testing"

	"github.com/cristianradulescu/httpfly.nvim/backend/internal/httpfile"
)

func b64(s string) string { return base64.StdEncoding.EncodeToString([]byte(s)) }

func TestEncodeBasicAuth(t *testing.T) {
	tests := []struct {
		name, in, want string
	}{
		{"colon form", "Basic user:pass", "Basic " + b64("user:pass")},
		{"two-word form", "Basic user pass", "Basic " + b64("user:pass")},
		{"two-word form, extra whitespace", "Basic   user \t pass  ", "Basic " + b64("user:pass")},
		{"two-word form keeps the password's own spaces", "Basic user pa ss", "Basic " + b64("user:pa ss")},
		{"colon form keeps the password's spaces", "Basic user:pa ss", "Basic " + b64("user:pa ss")},
		{"password with colons", "Basic user:pa:ss", "Basic " + b64("user:pa:ss")},
		{"two-word form, password with a colon", "Basic user pa:ss", "Basic " + b64("user:pa:ss")},
		{"two-word form, password with a colon and a space", "Basic user p:a ss", "Basic " + b64("user:p:a ss")},
		{"empty password", "Basic user:", "Basic " + b64("user:")},
		{"non-ASCII encoded as UTF-8", "Basic jürgen:pässwörd", "Basic " + b64("jürgen:pässwörd")},
		{"scheme is case-insensitive and kept as written", "basic user:pass", "basic " + b64("user:pass")},
		{"already encoded", "Basic dXNlcjpwYXNz", "Basic dXNlcjpwYXNz"},
		{"already encoded with padding", "Basic dXNlcjpw==", "Basic dXNlcjpw=="},
		{"bearer untouched", "Bearer user:pass", "Bearer user:pass"},
		{"scheme only", "Basic", "Basic"},
		{"scheme and spaces only", "Basic   ", "Basic   "},
		{"scheme prefix of a longer word", "Basically user:pass", "Basically user:pass"},
		{"empty", "", ""},
	}
	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			if got := encodeBasicAuth(tt.in); got != tt.want {
				t.Errorf("encodeBasicAuth(%q) = %q, want %q", tt.in, got, tt.want)
			}
		})
	}
}

func TestResolveEncodesBasicAuth(t *testing.T) {
	vars := map[string]string{
		"username": "user",
		"password": "pass",
		"creds":    "user:pass",
		"encoded":  b64("user:pass"),
	}
	want := "Basic " + b64("user:pass")
	tests := []struct {
		name   string
		header httpfile.Header
		want   string
	}{
		{"colon form from variables", httpfile.Header{Name: "Authorization", Value: "Basic {{username}}:{{password}}"}, want},
		{"two-word form from variables", httpfile.Header{Name: "Authorization", Value: "Basic {{username}} {{password}}"}, want},
		{"one variable holding user:pass", httpfile.Header{Name: "Authorization", Value: "Basic {{creds}}"}, want},
		{"one variable holding encoded credentials", httpfile.Header{Name: "Authorization", Value: "Basic {{encoded}}"}, want},
		{"literal encoded credentials", httpfile.Header{Name: "Authorization", Value: want}, want},
		{"header name is case-insensitive", httpfile.Header{Name: "authorization", Value: "Basic {{creds}}"}, want},
		{"Proxy-Authorization", httpfile.Header{Name: "Proxy-Authorization", Value: "Basic {{creds}}"}, want},
		{"other headers untouched", httpfile.Header{Name: "X-Credentials", Value: "Basic {{creds}}"}, "Basic user:pass"},
		{"undefined variable left visible", httpfile.Header{Name: "Authorization", Value: "Basic {{username}}:{{missing}}"}, "Basic user:{{missing}}"},
	}
	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			req := httpfile.Request{RawURL: "http://localhost:8080/get", RawHeaders: []httpfile.Header{tt.header}}
			resolved, _ := Resolve(req, vars)
			if got := resolved.Headers[0].Value; got != tt.want {
				t.Errorf("header value = %q, want %q", got, tt.want)
			}
			if resolved.RawHeaders[0].Value != tt.header.Value {
				t.Errorf("RawHeaders changed to %q, want the template %q kept", resolved.RawHeaders[0].Value, tt.header.Value)
			}
		})
	}
}
