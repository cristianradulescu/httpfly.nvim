package parser

import (
	"strings"
	"testing"
	"time"
)

func analyzeOne(t *testing.T, src string) BlockResult {
	t.Helper()
	res, err := Analyze(strings.NewReader(src))
	if err != nil {
		t.Fatal(err)
	}
	if len(res.Blocks) != 1 {
		t.Fatalf("got %d blocks, want 1", len(res.Blocks))
	}
	return res.Blocks[0]
}

func hasIssue(b BlockResult, sev Severity, substr string) bool {
	for _, i := range b.Issues {
		if i.Severity == sev && strings.Contains(i.Message, substr) {
			return true
		}
	}
	return false
}

func TestRepeatList(t *testing.T) {
	b := analyzeOne(t, "###\n# @name R\n# @repeat user_id = 101, 102 , 103\nGET http://x/?id={{user_id}}&i={{repeat_index}}\n")
	if len(b.Issues) != 0 {
		t.Fatalf("issues: %v", b.Issues)
	}
	r := b.Request.Repeat
	if r == nil || r.Var != "user_id" || r.Count != 3 || strings.Join(r.Values, "|") != "101|102|103" {
		t.Fatalf("Repeat = %+v", r)
	}
	if b.Request.URL != "http://x/?id=101&i=1" {
		t.Errorf("parse-time URL = %q, want the first iteration's", b.Request.URL)
	}
}

func TestRepeatCountAndDelay(t *testing.T) {
	b := analyzeOne(t, "###\n# @name R\n# @repeat 4\n# @repeat-delay 250ms\nGET http://x/\n")
	if len(b.Issues) != 0 {
		t.Fatalf("issues: %v", b.Issues)
	}
	r := b.Request.Repeat
	if r == nil || r.Var != "" || r.Count != 4 || r.Delay != 250*time.Millisecond {
		t.Fatalf("Repeat = %+v", r)
	}
}

func TestRepeatErrors(t *testing.T) {
	cases := map[string]string{
		"# @repeat":                         "requires a value",
		"# @repeat 0":                       "at least 1",
		"# @repeat -2":                      "at least 1",
		"# @repeat abc":                     "invalid @repeat",
		"# @repeat id = 1, , 3":             "empty value",
		"# @repeat id =":                    "empty value",
		"# @repeat repeat_index = 1, 2":     "built in",
		"# @repeat 2\n# @repeat 3":          "only one @repeat",
		"# @repeat 2\n# @repeat-delay soon": "invalid @repeat-delay",
		"# @repeat 2\n# @repeat-delay -1s":  "zero or positive",
		"# @repeat 2\n# @download":          "can't be combined",
	}
	for meta, want := range cases {
		b := analyzeOne(t, "###\n# @name R\n"+meta+"\nGET http://x/\n")
		if !hasIssue(b, SeverityError, want) {
			t.Errorf("%q: issues %v, want an error containing %q", meta, b.Issues, want)
		}
	}
}

func TestRepeatWarnings(t *testing.T) {
	b := analyzeOne(t, "###\n# @name R\n# @repeat-delay 1s\nGET http://x/\n")
	if !hasIssue(b, SeverityWarning, "without @repeat") {
		t.Errorf("issues %v, want a warning for @repeat-delay alone", b.Issues)
	}
	b = analyzeOne(t, "###\n# @name R\n# @repeat id = 1, 2\n@id = 9\nGET http://x/?id={{id}}\n")
	if !hasIssue(b, SeverityWarning, "overridden by @repeat") {
		t.Errorf("issues %v, want a warning for the clashing local variable", b.Issues)
	}
	if b.Request.URL != "http://x/?id=1" {
		t.Errorf("URL = %q, want the iteration value to win", b.Request.URL)
	}
}

func TestRepeatIsLocalOnly(t *testing.T) {
	res, err := Analyze(strings.NewReader("# @repeat 3\n# @repeat-delay 1s\n###\n# @name R\nGET http://x/\n"))
	if err != nil {
		t.Fatal(err)
	}
	var n int
	for _, i := range res.GlobalIssues {
		if i.Severity == SeverityError && strings.Contains(i.Message, "per-request only") {
			n++
		}
	}
	if n != 2 {
		t.Errorf("global issues %v, want both keys rejected as global", res.GlobalIssues)
	}
}
