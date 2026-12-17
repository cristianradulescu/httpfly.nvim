# Changelog

All notable changes to this project are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added

- `# @repeat`: send one request several times in one send, as
  `# @repeat N` or once per value with `# @repeat name = a, b, c`. Each
  iteration is its own result, titled with its iteration
  (`GetUser [2/3] user_id=102`), and has `{{repeat_index}}` and
  `{{repeat_count}}`; scripts see it as `client.iteration`.
  `# @repeat-delay 500ms` waits between iterations. `convert to-curl`
  prints one command per iteration, and `-json` results carry an
  `iteration` field.
- A `repeat` snippet.

## [0.5.1] - 2026-12-16

### Added

- `:help httpfly`: a vimdoc covering installation, options, commands,
  keys, the result pane, the `.http` format, environments and scripting.

### Changed

- The Markdown docs and examples moved from `docs/` to `doc/`, next to
  the vimdoc. A `doc/` directory left over from an older checkout with no
  help file in it made lazy.nvim's update fail with
  `E151: No match: .../doc/**/*.txt`; it now holds `httpfly.txt`.

## [0.5.0] - 2026-12-16

### Added

- The result's first line ends with when the send ran, in ATOM format
  (`2026-12-16T18:51:27+02:00`), in both layouts and in history (older
  history files get it from their file name).
- `g?` shows a floating legend of the keys: in a `.http` buffer its
  `<leader>h*` keymaps (with their commands), in the result pane or an
  opened history file the result's keys. The winbar of both points at
  it. Set `help_keymap` to another key, or `false` to turn it off.
- An `outline` result pane layout, now the default. It opens with a line
  naming the environment and counting the outcomes, then a summary
  table, one row per request with status, method, path, time, size and
  name, where `<CR>` jumps to that request. Each request shows its status
  with the reason phrase (`422 Unprocessable Entity`) and its body;
  headers, the trace and the command are in folds that show what's in
  them while closed, toggled with `<CR>` or `za`. It applies to opened
  history files too. Set `layout = "unicode"` to keep the previous
  layout, with every section expanded.
- `]r` and `[r` in a result jump to the next/previous request, in either
  layout; set `request_next_keymap`/`request_prev_keymap` to other keys
  or `false`. `<CR>` (`jump_keymap`) does the outline layout's jumps and
  fold toggling.
- `[h` and `]h` in the result pane step back and forth through earlier
  results saved in `.httpfly/history/`, rendered in place; in an opened
  history file they open the previous/next one. The message line shows
  the position and time. Set `history_prev_keymap`/`history_next_keymap`
  to other keys, or `false` to turn them off.
- `:HttpHistory` (`<leader>hh`) opens the result pane on the newest saved
  result without sending a request, to browse history from there with
  `[h`/`]h`.
- `:HttpExport` (`<leader>hm`) exports the result on screen as Markdown
  (the current result pane or history file, else what the result pane
  shows -- an earlier one after `[h` -- else the last send's), e.g.
  to paste into a Jira comment: per request the method and URL, status,
  request headers and body, response headers and body (JSON
  pretty-printed). It's copied to the clipboard (`+` register, or the
  unnamed register without a clipboard) and opened in a scratch buffer to
  review or edit before posting -- it includes request headers such as
  `Authorization` as sent.
- Script snippets, offered automatically in blink.cmp when it's installed
  (`snippets = false` turns that off): `post200`, a post-request script
  that decodes the JSON body on a 200 and raises a script error
  otherwise, and `preset`, a pre-request script that sets a
  `client.global` variable. They're in `snippets/http.json` (VS Code
  format) for other snippet engines. See
  [Scripting](doc/scripting.md#snippets).
- Basic authentication from plain-text credentials: an `Authorization`
  (or `Proxy-Authorization`) header written as
  `Basic {{username}}:{{password}}` or JetBrains' `Basic {{username}}
  {{password}}` is base64-encoded when the request is sent. A single word
  after `Basic` is taken as already encoded and sent unchanged. The result
  pane shows the encoded value as sent. See
  [.http File Format](doc/http-file-format.md#basic-authentication) and
  `doc/examples/11_basic_auth.http`.

### Changed

- The unicode layout's summary line names the environment the send
  used (`httpfly results · dev — ...`), like the outline layout.
- The result pane's command block puts each flag of the `httpfly run`
  command on its own line, with `\` continuations, so it no longer runs
  off the side of the split and still pastes into a shell as is. With
  several invocations (a send-all with `# @download`), each is its own
  block.
- History files are now `.httpfly` files holding the result as JSON (the
  command, the backend's `-json` results and stderr) instead of `.txt`
  copies of the rendered text, and opening one in Neovim renders it like
  the result pane, with its highlighting and `K` preview. The result pane
  and opened history files have filetype `httpfly` (was `text`). Older
  `.txt` history files still open as plain text, and `history_limit`
  prunes them along with the new ones.

## [0.4.0] - 2026-11-13

### Added

- `:HttpCancel` (`<leader>hx`) stops a send that's still running,
  including the rest of a `:HttpSendAll` that sends requests one by one.
  While a send is running, another `:HttpSend`/`:HttpSendAll` is refused
  with a warning instead of starting a second one alongside it.
- `:HttpEnv <Tab>` completes environment names from both env files.
- `history_limit` option (e.g. `history_limit = 100`) to keep only the
  newest files in `.httpfly/history/`. By default every file is kept.
- `convert from-curl` understands bash `$'...'` quoting, which Chrome's
  "Copy as cURL" uses for a body with quotes or newlines, and short flags
  written together or with their value attached (`-sSL`, `-XPOST`,
  `-H'Accept: */*'`, `-uuser:pw`).
- Clearer send errors: a request that fails to send now says which phase
  it failed in and which proxy it went through, e.g. `EOF (while waiting
  for the response, via proxy http://localhost:3128)`.
- `-v` now also prints a timestamped connection trace per request
  (redirect hops, proxy, DNS, connect, TLS handshake, request sent,
  response, error). The new `verbose = true` plugin option passes `-v`
  and shows the trace in the result pane.
- Scripting docs: recipes for debug printing (fields, sorted headers,
  indented JSON), branching on the status code, checking a response,
  refusing to send without a valid or unexpired token, reading a header
  in any case, handling a body that isn't JSON, saving a response only
  when it succeeded, logging every response to a file, taking a CSRF
  token (and session cookie) from an HTML page, and fetching a paged API
  one page per send. Also what happens when a script fails, and the
  gotchas of the `json` module, `ioutil.write_file` and header name case.
  They run against httpbin in the new
  `doc/examples/10_script_recipes.http`.

- Multiline URLs: indented lines starting with `/`, `?` or `&` right after
  the request line are appended to its URL, JetBrains HTTP Client style,
  so a long URL can be split one path segment or query parameter per line.
- TLS certificates per request: `# @clientCertificate`,
  `# @clientCertificateKey` and `# @caCertificate` (PEM paths) are the
  equivalents of curl's `--cert`, `--key` and `--cacert`, for mutual TLS
  and servers with a private CA. `convert from-curl`/`to-curl` map them
  to and from those curl flags.

### Changed

- A `Host` header is now a validation error. It was silently dropped
  (the host always comes from the URL) while being shown as sent; put
  the real host in the URL instead.
- `>{%` without a space now opens a post-request script, like `<{%`
  already did for pre-request scripts. It used to be sent as part of the
  body.
- History files are created readable only by you (`0600`), in a `0700`
  directory if the plugin creates it.
- The cursor stays in the `.http` file after a send, also on the first
  one, which opens the result split.
- Header values in the result pane are truncated at
  `max_header_value_len` characters rather than bytes, and a multi-line
  value is shown on one line with `↵` (`K` shows it in full).
- `@proxy` with an unsupported scheme (anything but `http`, `https`,
  `socks5`, `socks5h`) is now a validation error, instead of failing at
  send time with a cryptic error such as `unexpected EOF`.

- The httpfly backend is now part of this repo (`backend/`) and is built
  when the plugin is installed: add `build = "make build"` to your
  lazy.nvim spec, or run `make build` in the plugin directory. Requires
  Go 1.26+ and `make`. A separately installed `httpfly` is no longer used.
- `client.global:get(name)` returns `nil` for a variable that was never
  set, instead of `""`, so `client.global:get("token") or "default"`
  works.
- `multipart/*` request bodies are sent with CRLF line endings, as the
  multipart format requires, however the `.http` file is saved.
- A script's `print(...)` output is shown in its own `stderr` section of
  the result pane, even when the send succeeds.
- A post-request script error is labelled `script error:`.
- `http-client.private.env.json` works without `http-client.env.json`:
  the plugin finds the nearest directory with either file, and selecting
  an environment no longer fails when only the private file exists.

### Added

- `:checkhealth httpfly`: whether the backend is built, its version, and
  whether Go is available to build it.
- `timeout` option (e.g. `timeout = "2m"`) for requests or downloads
  that need longer than the default 30s.
- Dynamic variables: `{{$uuid}}`, `{{$timestamp}}`, `{{$isoTimestamp}}`
  and `{{$randomInt}}`.
- Variables can reference other variables
  (`@host = {{scheme}}://localhost:8080`).
- `#` comment lines among a request's headers, to disable a header in
  place.
- Documentation for the `.http` format, environments, scripting and the
  backend in `doc/`, with runnable examples in `doc/examples/`.

### Fixed

- The result pane no longer gets stuck on "Running: ..." when a script
  error (which carries a multi-line stack traceback) or another
  multi-line value is shown; `:HttpEnvVars` no longer fails on a
  variable with a newline in its value.
- A `{{variable}}`'s value is never taken for a `< path` file reference.
  A value containing a `< /some/file` line, such as a token taken from a
  response, used to splice that file into the request body.
- A number or boolean in `http-client.env.json` (`"port": 8080`) no
  longer makes the whole file fail to load; it's used exactly as
  written, and `:HttpEnvVars` shows it the same way. `null`, an object or
  an array is an error naming the file, environment and variable.
- `:HttpEnv` and `:HttpEnvVars` name the env file and the JSON error
  when the file isn't valid JSON, instead of reporting no environments.
- A body with a JSON content type that isn't actually JSON is shown as
  it is, instead of being reflowed into nonsense.
- Truncated header values are no longer cut in the middle of a
  multi-byte character.
- `.httpfly/state.json` is replaced atomically, so reading it while a
  script is saving a variable never sees a half-written file.
- A `-download` file that can't be written (e.g. a missing directory) is
  now that request's error, in `-json` output too, instead of ending the
  run with no output after the request was already sent.
- Two requests with the same `@name` in one file are now an error;
  previously `:HttpSend` could silently send the wrong one.
- Bodies with CRLF line endings no longer show a trailing `^M` on every
  line in the result pane.
- Variable names may contain `-` and `.` (`{{api-key}}`, `{{api.host}}`),
  as in JetBrains HTTP Client, in env files, `@key = value` lines and
  `client.global`. Previously such a placeholder was sent as literal text
  without being reported as undefined.
- `{% ... %}` scripts are highlighted as Lua with the tree-sitter `http`
  parser. They were highlighted as JavaScript, and a pre-request script
  right after `# @name` wasn't highlighted at all.

### Removed

- The `cmd` option. The bundled backend is always used; remove `cmd`
  from your `setup({})` if you set it.
- The markdown output style and the `output_style` option. Results and
  history files are always plain text (`.txt`). Remove `output_style`
  from your `setup({})`.
- `:HttpEnvVars` is plain text too, in the same style as the result pane.

## [0.3.0] - 2026-10-15

### Added

- `:HttpSend`/`:HttpSendAll` now check that the configured `cmd` (default
  `httpfly`) is actually executable before shelling out to it, and show a
  `vim.notify` error pointing at httpfly's install docs (or `setup({ cmd =
  ... })`) instead of silently failing with a raw "command not found" in the
  result buffer.
- A request's `@name` can now be resolved from trailing text on its own
  `###` separator line (`### GetUsers`), matching httpfly v0.3.0's new
  shorthand for `# @name GetUsers` — `:HttpSend` on such a block no longer
  reports "no request (@name) found under cursor". An explicit `# @name`
  line later in the same block still takes precedence.
- New `private_env_file` option (default `http-client.private.env.json`),
  matching httpfly v0.3.0's optional environment-file overlay for values
  you don't want committed (credentials, personal tokens, a local-only
  environment). `:HttpEnv`'s picker lists environments defined in either
  file, and `:HttpEnvVars` shows the full precedence chain (public
  `$shared` < public `<env>` < private `$shared` < private `<env>` <
  persisted session state).

### Changed

- **Breaking:** `env_file` now defaults to `http-client.env.json` (was
  `httpfly.env.json`), matching httpfly v0.3.0's env-file rename. The
  file's shape also changed to match, and this plugin's own parsing now
  assumes the new shape unconditionally (regardless of `env_file`'s
  value): environment names are top-level keys directly instead of
  nested under an `"environments"` key, and the shared-defaults bucket is
  now `"$shared"` (was `"shared"`). Rename and reshape any existing env
  file to match; this plugin now requires httpfly v0.3.0+.

### Removed

- `doc/examples/` (the runnable `.http` example files and their
  `httpfly.env.json`) and the `Makefile`'s `httpbin-*` targets that
  supported them — the examples now live in httpfly's own repo. `README.md`
  points there instead.

### Changed

- `httpfly.env.json` no longer has to sit directly alongside the `.http`
  files that use it. The plugin now searches upward from a `.http` file's
  own directory to find it (`vim.fs.find(..., upward = true)`) and launches
  httpfly with that directory as `cwd`, so one env file at a project's root
  can serve `.http` files nested arbitrarily far below it (e.g.
  `v1/request.http`, `v2/request.http`). `.httpfly/state.json` and
  `.httpfly/history/` follow the same resolved directory, so persisted
  session state and history are shared by every `.http` file under it.
  Falls back to the `.http` file's own directory when no env file is found
  anywhere upward, matching the previous behavior.

## [0.2.0] - 2026-08-24

### Added

- `# @download` / `# @download some-name.ext` annotation to save a
  request's response body to disk, byte-perfect, restoring the old
  httpyac-backed plugin's design on top of httpfly's new `-download` flag.
  Detected automatically by both `:HttpSend` and `:HttpSendAll` — no
  separate command. Saved under `.httpfly/downloads/`, filename from the
  annotation's value or guessed from the URL when bare (httpfly needs the
  destination path before sending, so — unlike a browser — there's no way
  to name the file from the response's `Content-Disposition`).

### Changed

- Switched the backend from [httpyac](https://httpyac.github.io/) to
  httpfly, a purpose-built
  CLI for this plugin. `cmd` now defaults to `httpfly`; `env_file` now
  defaults to `httpfly.env.json`.
- Environment files: a single `httpfly.env.json` (`{"shared": {...},
  "environments": {...}}`) replaces `http-client.env.json` plus its
  `.private.` counterpart. httpfly resolves it (and `.httpfly/state.json`)
  relative to its own process cwd only, with no upward directory search —
  the file must sit directly alongside the `.http` files that use it.
- Pre-/post-request scripts (`< {% ... %}` / `> {% ... %}`) are now Lua,
  not JavaScript — the only language httpfly currently supports.
- `:HttpSend` (send the request under the cursor) now resolves the
  enclosing request's `# @name` and calls `httpfly run -name X`, replacing
  the previous line-based `httpyac send --line N`.
- Cross-invocation variable persistence (`client.global:set(...)` surviving
  across separate `:HttpSend` calls) is now native to httpfly
  (`.httpfly/state.json`) — no bundled plugin hook required.

### Removed

- `@download` support for saving binary responses to disk — httpfly has no
  plugin/hook mechanism to build this on, unlike httpyac. May return if/when
  httpfly grows native download support.
- The "Test Results" rendered section — httpfly has no `client.test(...)`-
  style assertion API, so there's nothing to render there. Post-request
  script errors are still surfaced, now as their own flagged line.

## [0.1.0] - 2026-08-23

Initial release.

### Added

- `:HttpSend` / `:HttpSendAll` to send the request under the cursor, or every
  request in the file, via `httpyac send --json --no-color`.
- `:HttpEnv` to discover and pick the httpyac environment
  (`http-client.env.json`, including its `.private.` counterpart) for the
  current buffer, shown live in the winbar.
- `:HttpEnvVars` to preview the merged variables (shared/env/session layers)
  that a real send would see, highlighting session-added and
  session-overridden values.
- `:HttpSessionClear` to clear cross-invocation session state.
- Markdown and unicode (box-drawing) output styles, with JSON body
  pretty-printing and syntax highlighting.
- Floating-window preview (`K`) for values truncated in header tables, with a
  second `K` to focus into the popup for copying text.
- Per-request history saved under `.httpfly/history/`.
- Cross-invocation variable persistence (e.g. MFA tokens set by one request's
  script, reused by a later request sent separately) via an httpyac plugin
  hook, with zero changes required to existing `.http` files.
- `@download` support for saving binary responses to disk, with
  browser-style filename resolution and path-traversal protection.
- Autosave of the buffer before sending, so httpyac never sends a stale
  on-disk version of an unsaved edit.

[0.1.0]: https://github.com/cristianradulescu/httpfly.nvim/releases/tag/v0.1.0
