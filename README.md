# httpfly.nvim

Send requests from JetBrains-style `.http` files in Neovim and view the
responses in a colored result pane.

![httpfly.nvim showing a request file next to the rendered response](screenshot.png)

- `###`-separated requests with `{{variables}}`, dynamic values
  (`{{$uuid}}`, `{{$timestamp}}`, ...), proxies and file uploads
- Environments from `http-client.env.json`, with an optional
  uncommitted `http-client.private.env.json`
- Lua pre-/post-request scripts, with variables that persist across sends
  (e.g. a login token)
- Headers as tables, and JSON bodies pretty-printed and highlighted
- Response bodies saved to disk with `# @download`
- One request sent once per value, or N times, with `# @repeat`
- A saved copy of every result

Requests are sent by httpfly, a small Go program in [`backend/`](backend/)
that is compiled when the plugin is installed.

## Requirements

- Neovim 0.10+
- Go 1.26+ and `make`, to build the backend

## Installation

With [lazy.nvim](https://github.com/folke/lazy.nvim):

```lua
{
  "cristianradulescu/httpfly.nvim",
  ft = "http",
  build = "make build",
  opts = {},
}
```

`make build` compiles the backend into the plugin's own `bin/httpfly`,
and lazy.nvim reruns it on every update. With other plugin managers, run
`make build` in the plugin directory after installing or updating.
`:checkhealth httpfly` shows whether the backend is built.

## Configuration

All options are optional. These are the defaults:

```lua
require("httpfly").setup({
  env_file = "http-client.env.json",                 -- environment file name
  private_env_file = "http-client.private.env.json", -- private overlay, next to env_file
  keymaps = true,                                    -- set the <leader>h* keymaps below
  max_header_value_len = 100,                        -- truncate longer header values in tables
  layout = "outline",                                -- result pane layout: "outline" or "unicode" (see below)
  preview_keymap = "K",                              -- show a truncated value in full
  help_keymap = "g?",                                -- show a legend of the keys (.http buffer and result)
  jump_keymap = "<CR>",                              -- in a result: jump to a summary row's request / toggle a section
  request_next_keymap = "]r",                        -- in a result: jump to the next request
  request_prev_keymap = "[r",                        -- in a result: jump to the previous request
  history_prev_keymap = "[h",                        -- in a result: show the previous (older) saved result
  history_next_keymap = "]h",                        -- in a result: show the next (newer) saved result
  timeout = nil,                                     -- per-request timeout, e.g. "2m"; nil = 30s
  verbose = false,                                   -- show a connection trace per request (DNS, proxy, TLS, redirects)
  history_limit = nil,                               -- keep only the newest N files in .httpfly/history/; nil = keep all
  snippets = true,                                   -- offer the script snippets in blink.cmp, if installed
})
```

## Usage

In a `.http` file:

| Command             | Keymap       | Does                                              |
|---------------------|--------------|---------------------------------------------------|
| `:HttpSend`         | `<leader>hs` | Send the request under the cursor                 |
| `:HttpSendAll`      | `<leader>ha` | Send every request in the file                    |
| `:HttpCancel`       | `<leader>hx` | Stop the send that's still running                |
| `:HttpExport`       | `<leader>hm` | Copy the shown result as Markdown (e.g. for Jira) |
| `:HttpHistory`      | `<leader>hh` | Show the newest saved result, without sending     |
| `:HttpEnv`          | `<leader>he` | Pick the environment                              |
| `:HttpEnv dev`      |              | Select an environment directly (Tab completes)    |
| `:HttpEnvVars`      | `<leader>hv` | Show the resolved variables                       |
| `:HttpSessionClear` | `<leader>hc` | Delete variables persisted by scripts             |
|                     | `g?`         | Show a legend of these keys                       |

A request looks like this (every request needs a name):

```http
@host = http://localhost:8080

### GetUser
GET {{host}}/users/1 HTTP/1.1
Accept: application/json

### CreateUser
POST {{host}}/users HTTP/1.1
Content-Type: application/json

{"name": "Ada"}
```

The result opens in a vertical split; the cursor stays in the `.http`
file. Put the cursor on a truncated header value and press `K` to see all
of it. `[h` and `]h` step back and forth through earlier results saved
in history; `:HttpHistory` opens the pane on the newest one without
sending anything. `]r` and `[r` jump between requests. `g?` in the result shows its keys. The winbar shows the selected environment. One send runs at a
time: while one is still running, another is refused until it finishes
or `:HttpCancel` stops it.

### Result pane layouts

The `layout` option picks how the result pane looks:

- `"outline"` (the default) starts with a line naming the environment
  and counting the outcomes, then a summary table, one row per request (status,
  method, path, time, size, name), and `<CR>` on a row jumps to that
  request. Each request shows its status and body; headers, the trace
  and the command are folded into one line each, listing what's inside.
  Everything is still in the buffer: `<CR>` or `za` on a section heading
  opens or closes it, `zR` opens them all.
- `"unicode"` shows every section expanded: the command, then per
  request its request and response headers in box-drawn tables and its
  bodies.

The layout also applies to saved results opened from history.

### Downloading files

Add `# @download` to a request to save its response body, byte for byte,
under `.httpfly/downloads/` instead of showing it. The file is named after
the URL's last path segment; use `# @download name.ext` to choose the
name. The result pane shows the saved path.

```http
### GetLogo
# @download logo.png
GET https://example.com/logo.png HTTP/1.1
```

### The `.httpfly/` directory

A `.httpfly/` directory is created next to `http-client.env.json` (or
next to the `.http` file if there's no environment file). It holds:

- `state.json`: variables persisted by scripts, which may be secrets
- `history/`: one `.httpfly` file per send, readable only by you
  (results can hold tokens). Opening one in Neovim shows it exactly like
  the result pane, highlighting, `K` and `[h`/`]h` included; on disk it's JSON (the
  command, the backend's `-json` results and stderr). Set `history_limit`
  to keep only the newest ones.
- `downloads/`: `# @download` files

Add it to your `.gitignore`:

```
.httpfly/
```

## Documentation

`:help httpfly` covers the essentials inside Neovim. The full reference:

- [.http file format](doc/http-file-format.md): requests, metadata,
  variables, file uploads
- [Environments](doc/environments.md): `http-client.env.json`, private
  overrides, and how the file is found
- [Scripting](doc/scripting.md): Lua pre-/post-request scripts,
  persisted variables, and [snippets](doc/scripting.md#snippets) for
  blink.cmp
- [Examples](doc/examples/): runnable `.http` files. Run
  `make httpbin-up` first for a local test server (needs Docker).
- [Backend](doc/backend.md): how the plugin runs httpfly, its command
  line and its JSON output

## Development

The Lua plugin is at the repo root (`lua/`, `plugin/`, `ftdetect/`,
`ftplugin/`) and the Go backend is in `backend/`. The `Makefile` covers
both:

```sh
make build        # compile the backend into bin/httpfly
make check        # gofmt check, go vet, go test, stylua --check
make httpbin-up   # local httpbin on :8080 for doc/examples
make httpbin-down
```
