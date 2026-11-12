// Package curl converts a bash-style "curl ..." command (e.g. a browser's
// "Copy as cURL" output) into an httpfly request. Windows cmd.exe and
// PowerShell's own "Copy as cURL" variants (different quoting/continuation
// rules) aren't supported -- only bash-style.
package curl

import (
	"fmt"
	"strings"
)

// Tokenize splits a bash-style command line into argv-style tokens,
// honoring single quotes (fully literal until the matching quote --
// nothing inside is interpreted, including embedded double quotes,
// "=", ";", "$", etc.), double quotes (backslash escapes "\", "$", "`",
// """, and a line-continuation newline), bash's ANSI-C quoting ($'...',
// see ansiCQuoted -- Chrome's "Copy as cURL" uses it for a body with
// quotes or newlines in it), unquoted backslash-escaping of the next
// character, and "\" followed by a newline outside quotes as a line
// continuation. Adjacent quoted/unquoted spans with no whitespace between
// them join into a single token, matching shell semantics.
func Tokenize(s string) ([]string, error) {
	var tokens []string
	var cur strings.Builder
	inToken := false

	flush := func() {
		if inToken {
			tokens = append(tokens, cur.String())
			cur.Reset()
			inToken = false
		}
	}

	i, n := 0, len(s)
	for i < n {
		c := s[i]
		switch {
		case c == '\\' && i+1 < n && s[i+1] == '\n':
			i += 2 // unquoted line continuation: drop both characters
		case c == '\\' && i+2 < n && s[i+1] == '\r' && s[i+2] == '\n':
			i += 3
		case c == '$' && i+1 < n && s[i+1] == '\'':
			inToken = true
			next, err := ansiCQuoted(s, i+2, &cur)
			if err != nil {
				return nil, fmt.Errorf("%w starting at byte %d", err, i)
			}
			i = next
		case c == '\'':
			inToken = true
			j := i + 1
			for j < n && s[j] != '\'' {
				j++
			}
			if j >= n {
				return nil, fmt.Errorf("unterminated single-quoted string starting at byte %d", i)
			}
			cur.WriteString(s[i+1 : j])
			i = j + 1
		case c == '"':
			inToken = true
			j := i + 1
			for j < n && s[j] != '"' {
				if s[j] == '\\' && j+1 < n && strings.ContainsRune(`\$`+"`"+`"`+"\n", rune(s[j+1])) {
					if s[j+1] != '\n' {
						cur.WriteByte(s[j+1])
					}
					j += 2
					continue
				}
				cur.WriteByte(s[j])
				j++
			}
			if j >= n {
				return nil, fmt.Errorf("unterminated double-quoted string starting at byte %d", i)
			}
			i = j + 1
		case c == ' ' || c == '\t' || c == '\n' || c == '\r':
			flush()
			i++
		case c == '\\' && i+1 < n:
			inToken = true
			cur.WriteByte(s[i+1])
			i += 2
		default:
			inToken = true
			cur.WriteByte(c)
			i++
		}
	}
	flush()
	return tokens, nil
}

// ansiCEscapes are the single-character escapes of bash's $'...' quoting.
var ansiCEscapes = map[byte]byte{
	'\\': '\\', '\'': '\'', '"': '"', '?': '?',
	'n': '\n', 'r': '\r', 't': '\t', 'a': '\a', 'b': '\b', 'f': '\f', 'v': '\v',
	'e': 0x1b, 'E': 0x1b,
}

// ansiCQuoted decodes the body of a bash $'...' string starting at s[i]
// (just past the opening "$'") into cur, returning the index just past the
// closing quote. Besides the escapes in ansiCEscapes it handles \xHH (1-2
// hex digits), \uHHHH (1-4) and \UHHHHHHHH (1-8), written out as UTF-8, and
// octal \NNN (1-3 digits). As in bash, a backslash before anything else is
// kept literally, along with that character.
func ansiCQuoted(s string, i int, cur *strings.Builder) (int, error) {
	n := len(s)
	for i < n {
		c := s[i]
		if c == '\'' {
			return i + 1, nil
		}
		if c != '\\' || i+1 >= n {
			cur.WriteByte(c)
			i++
			continue
		}
		e := s[i+1]
		i += 2
		if b, ok := ansiCEscapes[e]; ok {
			cur.WriteByte(b)
			continue
		}
		switch {
		case e == 'x' || e == 'u' || e == 'U':
			maxDigits := 2
			switch e {
			case 'u':
				maxDigits = 4
			case 'U':
				maxDigits = 8
			}
			v, digits := parseDigits(s[i:], 16, maxDigits)
			if digits == 0 {
				cur.WriteByte('\\')
				cur.WriteByte(e)
				continue
			}
			i += digits
			if e == 'x' {
				cur.WriteByte(byte(v))
			} else {
				cur.WriteRune(rune(v)) // an invalid code point becomes U+FFFD
			}
		case e >= '0' && e <= '7':
			v, digits := parseDigits(s[i-1:], 8, 3)
			i += digits - 1
			cur.WriteByte(byte(v))
		default:
			cur.WriteByte('\\')
			cur.WriteByte(e)
		}
	}
	return i, fmt.Errorf("unterminated $'...' string")
}

// parseDigits parses up to maxDigits leading digits of s in base (8 or 16),
// returning their value and how many there were.
func parseDigits(s string, base, maxDigits int) (value uint64, digits int) {
	for digits < maxDigits && digits < len(s) {
		d := strings.IndexByte("0123456789abcdef", toLowerASCII(s[digits]))
		if d < 0 || d >= base {
			break
		}
		value = value*uint64(base) + uint64(d)
		digits++
	}
	return value, digits
}

func toLowerASCII(c byte) byte {
	if c >= 'A' && c <= 'Z' {
		return c + ('a' - 'A')
	}
	return c
}
