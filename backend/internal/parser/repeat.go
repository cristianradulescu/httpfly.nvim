package parser

import (
	"fmt"
	"regexp"
	"strconv"
	"strings"
	"time"

	"github.com/cristianradulescu/httpfly.nvim/backend/internal/httpfile"
)

// repeatListPattern is "# @repeat name = v1, v2, ...". The name syntax is
// variablePattern's, so it can be referenced as "{{name}}".
var repeatListPattern = regexp.MustCompile(`^([A-Za-z_][A-Za-z0-9_.-]*)\s*=\s*(.*)$`)

// parseRepeat parses a "# @repeat" value: a count ("5") or a list of
// values for one variable ("user_id = 101, 102, 103", split on "," and
// trimmed -- there's no quoting, so a value can't contain a comma). It
// returns nil and an error issue for anything else.
func parseRepeat(value string) (*httpfile.Repeat, []Issue) {
	fail := func(format string, args ...any) (*httpfile.Repeat, []Issue) {
		return nil, []Issue{{Element: "metadata:repeat", Severity: SeverityError, Message: fmt.Sprintf(format, args...)}}
	}
	value = strings.TrimSpace(value)
	if value == "" {
		return fail("@repeat requires a value: a count (\"@repeat 3\") or a list (\"@repeat name = a, b, c\")")
	}
	if n, err := strconv.Atoi(value); err == nil {
		if n < 1 {
			return fail("@repeat count must be at least 1, got %d", n)
		}
		return &httpfile.Repeat{Count: n}, nil
	}
	m := repeatListPattern.FindStringSubmatch(value)
	if m == nil {
		return fail("invalid @repeat %q: expected a count (\"@repeat 3\") or a list (\"@repeat name = a, b, c\")", value)
	}
	name := m[1]
	if name == httpfile.RepeatIndexVar || name == httpfile.RepeatCountVar {
		return fail("@repeat can't set %q: it's built in to every iteration", name)
	}
	var values []string
	for _, v := range strings.Split(m[2], ",") {
		v = strings.TrimSpace(v)
		if v == "" {
			return fail("@repeat %s: empty value in list %q", name, strings.TrimSpace(m[2]))
		}
		values = append(values, v)
	}
	return &httpfile.Repeat{Var: name, Values: values, Count: len(values)}, nil
}

// parseRepeatDelay parses a "# @repeat-delay" value: a Go duration
// ("500ms", "2s"), zero or positive.
func parseRepeatDelay(value string) (time.Duration, []Issue) {
	d, err := time.ParseDuration(strings.TrimSpace(value))
	switch {
	case err != nil:
		return 0, []Issue{{Element: "metadata:repeat-delay", Severity: SeverityError, Message: fmt.Sprintf("invalid @repeat-delay %q: expected a duration such as 500ms or 2s", value)}}
	case d < 0:
		return 0, []Issue{{Element: "metadata:repeat-delay", Severity: SeverityError, Message: fmt.Sprintf("@repeat-delay must be zero or positive, got %s", d)}}
	}
	return d, nil
}

// applyRepeat sets req.Repeat from a block's "@repeat"/"@repeat-delay"
// metadata (already validated, value by value, by validateMetadata) and
// returns the issues only visible with the whole block at hand.
func applyRepeat(req *httpfile.Request, localMetadata, localVars map[string]string) []Issue {
	var issues []Issue
	if value, ok := localMetadata["repeat"]; ok {
		req.Repeat, _ = parseRepeat(value)
	}
	delay, hasDelay := localMetadata["repeat-delay"]
	if req.Repeat == nil {
		if _, ok := localMetadata["repeat"]; !ok && hasDelay {
			issues = append(issues, Issue{
				Element:  "metadata:repeat-delay",
				Severity: SeverityWarning,
				Message:  "@repeat-delay without @repeat is ignored",
			})
		}
		return issues
	}
	if hasDelay {
		req.Repeat.Delay, _ = parseRepeatDelay(delay)
	}
	if _, ok := localMetadata["download"]; ok {
		// The plugin's "@download" saves to one file, which every
		// iteration would overwrite.
		issues = append(issues, Issue{
			Element:  "metadata:repeat",
			Severity: SeverityError,
			Message:  "@download can't be combined with @repeat",
		})
	}
	for name := range req.Repeat.IterationVars(1) {
		if _, ok := localVars[name]; ok {
			issues = append(issues, Issue{
				Element:  "metadata:repeat",
				Severity: SeverityWarning,
				Message:  fmt.Sprintf("local variable %q is overridden by @repeat", name),
			})
		}
	}
	return issues
}
