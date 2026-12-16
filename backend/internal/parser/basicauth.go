package parser

import (
	"encoding/base64"
	"strings"
	"unicode"
)

// isBasicAuthHeader reports whether name is a header whose "Basic"
// credentials encodeBasicAuth applies to.
func isBasicAuthHeader(name string) bool {
	return strings.EqualFold(name, "Authorization") || strings.EqualFold(name, "Proxy-Authorization")
}

// encodeBasicAuth base64-encodes plain-text Basic credentials in an
// (already interpolated) Authorization/Proxy-Authorization value, so a
// request can say "Basic {{username}}:{{password}}" and send what the
// server expects. The credentials after the "Basic" scheme (matched
// case-insensitively) are:
//
//   - "user pass" -- JetBrains HTTP Client's form, recognized by a first
//     word with no colon in it: split on the first run of whitespace,
//     joined with ":" and encoded. The password may contain spaces and
//     colons.
//   - "user:pass" -- encoded as-is. The password may contain spaces and
//     colons (RFC 7617 splits on the first colon); the username can't
//     contain a space, which would read as the form above.
//   - a single word with no colon -- already encoded (a colon is never
//     part of a base64 string), returned unchanged.
//
// Any other value (another scheme, "Basic" with nothing after it) is
// returned unchanged. Credentials are encoded as their UTF-8 bytes
// (RFC 7617's charset="UTF-8").
func encodeBasicAuth(value string) string {
	scheme, creds, found := cutSpace(strings.TrimSpace(value))
	if !found || !strings.EqualFold(scheme, "Basic") || creds == "" {
		return value
	}
	user, pass, twoWords := cutSpace(creds)
	switch {
	case twoWords && !strings.Contains(user, ":"):
		creds = user + ":" + pass
	case !strings.Contains(creds, ":"):
		return value
	}
	return scheme + " " + base64.StdEncoding.EncodeToString([]byte(creds))
}

// cutSpace splits s around its first run of whitespace, trimming any
// whitespace off the end of after; found is false if s has none.
func cutSpace(s string) (before, after string, found bool) {
	i := strings.IndexFunc(s, unicode.IsSpace)
	if i < 0 {
		return s, "", false
	}
	return s[:i], strings.TrimSpace(s[i:]), true
}
