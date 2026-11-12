// Package env loads named variable sets from an http-client.env.json file
// (plus an optional http-client.private.env.json overlay), so the same
// .http file can target different backends (dev, staging, prod, ...)
// without editing it -- select one with "-env <name>".
package env

import (
	"bytes"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"sort"
	"strconv"
	"strings"
)

// FileName is the environment file httpfly looks for, alongside the
// .http file being run.
const FileName = "http-client.env.json"

// PrivateFileName is an optional sibling of FileName, in the same
// directory, meant for values that shouldn't be committed (credentials,
// tokens, ...). Its values override FileName's on a per-key basis for any
// environment they both define, and it may also define environments
// FileName doesn't have at all (e.g. a local-only environment with a
// personal API key). Either file may be missing, as long as one exists.
const PrivateFileName = "http-client.private.env.json"

// "$shared" is applied to every environment as a default, overridden by
// that environment's own values on a name conflict. It's dollar-prefixed
// so it can't collide with a real environment someone names "shared".
const sharedKey = "$shared"

// Load reads FileName and PrivateFileName from dir (each optional, but at
// least one must exist) and returns the merged variables for the environment
// named name. Precedence, lowest to highest: FileName's "$shared" <
// FileName's own environment entry < PrivateFileName's "$shared" <
// PrivateFileName's own environment entry -- so a private-file value
// always wins over a public-file one, and each file's own environment
// entry still wins over that file's shared defaults.
func Load(dir, name string) (map[string]string, error) {
	publicEnvs, err := loadFile(filepath.Join(dir, FileName))
	publicMissing := os.IsNotExist(err)
	if err != nil && !publicMissing {
		return nil, err
	}

	privateEnvs, err := loadFile(filepath.Join(dir, PrivateFileName))
	privateMissing := os.IsNotExist(err)
	if err != nil && !privateMissing {
		return nil, err
	}

	if publicMissing && privateMissing {
		return nil, fmt.Errorf("environment %q requested, but neither %s nor %s exists in %s", name, FileName, PrivateFileName, dir)
	}

	publicShared := publicEnvs[sharedKey]
	delete(publicEnvs, sharedKey)
	privateShared := privateEnvs[sharedKey]
	delete(privateEnvs, sharedKey)

	publicVars, hasPublic := publicEnvs[name]
	privateVars, hasPrivate := privateEnvs[name]
	if !hasPublic && !hasPrivate {
		names := make(map[string]bool, len(publicEnvs)+len(privateEnvs))
		for n := range publicEnvs {
			names[n] = true
		}
		for n := range privateEnvs {
			names[n] = true
		}
		available := make([]string, 0, len(names))
		for n := range names {
			available = append(available, n)
		}
		sort.Strings(available)
		return nil, fmt.Errorf("%s: no environment named %q (available: %s)", dir, name, strings.Join(available, ", "))
	}

	merged := make(map[string]string, len(publicShared)+len(publicVars)+len(privateShared)+len(privateVars))
	for _, layer := range []map[string]string{publicShared, publicVars, privateShared, privateVars} {
		for k, v := range layer {
			merged[k] = v
		}
	}
	return merged, nil
}

// loadFile reads and unmarshals one environment file's top-level
// environment map. A missing file returns a nil map and the *os.PathError
// from os.ReadFile (os.IsNotExist(err) is true) so the caller can tell a
// missing file apart from an unreadable or invalid one.
//
// A variable's value may be a JSON string, number or boolean ("port":
// 8080 is as common as "port": "8080"); see variableValue. Every
// environment in the file is checked, not just the one asked for, so a
// bad value is reported the same way whichever environment is selected.
func loadFile(path string) (map[string]map[string]string, error) {
	data, err := os.ReadFile(path)
	if err != nil {
		return nil, err
	}

	var raw map[string]map[string]json.RawMessage
	if err := json.Unmarshal(data, &raw); err != nil {
		return nil, fmt.Errorf("%s: %w", path, err)
	}
	envs := make(map[string]map[string]string, len(raw))
	for name, rawVars := range raw {
		if rawVars == nil {
			envs[name] = nil
			continue
		}
		vars := make(map[string]string, len(rawVars))
		for key, value := range rawVars {
			s, err := variableValue(value)
			if err != nil {
				return nil, fmt.Errorf("%s: environment %q, variable %q: %w", path, name, key, err)
			}
			vars[key] = s
		}
		envs[name] = vars
	}
	return envs, nil
}

// variableValue turns one variable's JSON value into the string it's
// interpolated as: a string as-is, a number exactly as written in the file
// (8080 is "8080", 1.50 stays "1.50", never re-formatted through a float),
// a boolean as "true"/"false". null, an object or an array has no obvious
// string form, so it's an error rather than a guess.
func variableValue(raw json.RawMessage) (string, error) {
	dec := json.NewDecoder(bytes.NewReader(raw))
	dec.UseNumber()
	var v any
	if err := dec.Decode(&v); err != nil {
		return "", err
	}
	switch v := v.(type) {
	case string:
		return v, nil
	case json.Number:
		return v.String(), nil
	case bool:
		return strconv.FormatBool(v), nil
	case nil:
		return "", errors.New("null is not a valid value (use a string, number or boolean)")
	case map[string]any:
		return "", errors.New("an object is not a valid value (use a string, number or boolean)")
	case []any:
		return "", errors.New("an array is not a valid value (use a string, number or boolean)")
	default:
		return "", fmt.Errorf("unsupported value %s", raw)
	}
}
