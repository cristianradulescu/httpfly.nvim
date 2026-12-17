# Scripting

A request can carry a Lua script that runs just before it's sent
(**pre-request**) and/or just after its response arrives
(**post-request**) — for capturing a token from a login response, reading
a local file into a variable, or shelling out to compute something.

## Syntax

```http
###
# @name Login
GET http://localhost:8080/uuid HTTP/1.1

> {%
  local json = require("json")
  local data = json.decode(response.body)
  client.global:set("auth_token", data.uuid)
%}
```

- `< {% ... %}` — a **pre-request** script, placed before the request line.
- `> {% ... %}` — a **post-request** script, placed after the headers/body.
- The opening line is `< {%` or `> {%` (the space is optional: `<{%` and
  `>{%` work too); the block ends at a line that's exactly `%}`. Everything in between is passed to Lua as-is
  (indentation preserved).
- `# @lang lua` is implied and doesn't need to be written; any other value
  is a warning and falls back to Lua, since it's the only language
  currently supported.

A Lua syntax error is reported before anything in the file is sent.

With the tree-sitter `http` parser installed (nvim-treesitter's
`:TSInstall http`), scripts are highlighted as Lua. httpfly replaces the
parser's `injections` query on load: the stock one highlights scripts as
JavaScript. A `queries/http/injections.scm` of your own is overridden
too; call `vim.treesitter.query.set("http", "injections", ...)` after
httpfly loads to replace it again.

## Snippets

`snippets/http.json` in the plugin directory holds VS Code-style snippets
for the two most common scripts, plus one for `# @repeat`:

| Prefix | Expands to |
|---|---|
| `post200` | A post-request script that decodes the JSON body when the status is 200 (with a placeholder line that stores a field with `client.global:set`), and raises a script error for any other status or a body that isn't JSON. |
| `preset` | A pre-request script that sets a `client.global` variable, for a `{{name}}` placeholder in the request. |
| `repeat` | A `# @repeat name = a, b, c` line, for sending the request once per value (see [`@repeat`](http-file-format.md#repeat)). |

With [blink.cmp](https://github.com/saghen/blink.cmp) installed, httpfly
registers them as a snippet source of its own (`httpfly` in the menu) for
`http` buffers: no blink configuration needed. It does so the first time
you enter insert mode in an `.http` file, so it works whether blink is
loaded at startup or lazily. Set `snippets = false` in `setup()` to turn
it off.

Any other snippet engine that reads VS Code-format files (LuaSnip's
`from_vscode` loader with `paths`, for example) can load the same file.

## Object model

| Global | Available in | Meaning |
|---|---|---|
| `client.global:get(name)` / `client.global:set(name, value)` | pre- and post-request | Persisted variables — see [Persistence](#persistence) below. `get` returns `nil` for a variable that was never set (so `client.global:get("token") or "default"` works as expected); a value is always a string, and `set` takes a string (a number is converted to one). |
| `client.iteration` | pre- and post-request | For a request with [`# @repeat`](http-file-format.md#repeat), the current iteration: `index` (starting at 1), `count`, and `vars` (`{name = value}` for `# @repeat name = ...`, empty for a count). `nil` for a request without `@repeat`. Changing it has no effect. |
| `response.status` | post-request only | The HTTP status code, as a number, e.g. `200`. |
| `response.headers` | post-request only | A table of header name → list of values (a header can repeat, e.g. `Set-Cookie`), so `response.headers["Content-Type"][1]` is the first value. |
| `response.body` | post-request only | The raw response body as a string. Parse it with `json.decode(response.body)` (see below) if it's JSON. |

A few things worth knowing:

- **The post-request script runs after every response**, a 404 or a 500
  included. Checking the status is up to the script (see
  [Recipes](#recipes)). It doesn't run when the request couldn't be sent
  at all (connection refused, timeout), since there's no response.
- **Header names arrive in canonical form**, whatever case the server used:
  each dash-separated part capitalized and the rest lowercase, so `X-Request-ID` is
  `response.headers["X-Request-Id"]` and `WWW-Authenticate` is
  `response.headers["Www-Authenticate"]`. Looking one up under another
  spelling gives `nil`. [Read a header in any case](#read-a-header-in-any-case)
  has a helper for that.
- **Scripts only see `client.global`**: not the environment's variables,
  not `@key = value` lines, and not the request itself (there's no
  `request` object). A request's `{{placeholders}}` are filled in after
  its pre-request script has run, so a script passes a value to a request
  by setting a `client.global` variable the request uses.
- **There's no way to delete a variable** from a script. Set it to `""`
  instead (and treat `""` as "not set", as
  [the guard below](#refuse-to-send-without-a-valid-token) does), or run
  `:HttpSessionClear` to drop them all.
- The language is **Lua 5.1** ([gopher-lua](https://github.com/yuin/gopher-lua))
  with its standard library: `string`, `table`, `math`, `io`, and `os`
  (`os.time()`, `os.date()`, `os.getenv()`, ...).

## File reads and running commands

Four modules from [gopher-lua-libs](https://github.com/vadv/gopher-lua-libs)
are preloaded — `require` them like any Lua module:

```lua
local json = require("json")
local ioutil = require("ioutil")
local filepath = require("filepath")
local cmd = require("cmd")

local content = ioutil.read_file("/path/to/file")
local result, err = cmd.exec("date +%s")   -- {status, stdout, stderr}
local data, err = json.decode(response.body)
local encoded = json.encode({name = "Ada"})
```

`cmd.exec(command, timeout)` runs `command` with `sh -c`. It returns `nil`
and the reason if the command can't start or runs past `timeout` seconds
(10 if left out), and a result with a non-zero `status` if the command
fails. Neither raises an error, so check both;
[`examples/6_shell_auth.http`](examples/6_shell_auth.http) does.

`ioutil.write_file(path, data)` doesn't raise an error either: it returns
an error message if it fails, and `nil` if it worked. None of the modules
creates a directory, so a script that writes into one that may not exist
yet runs `cmd.exec("mkdir -p " .. dir)` first.

See [`examples/6_shell_auth.http`](examples/6_shell_auth.http) for
`cmd.exec` (shelling out to a script for a token) and
[`examples/7_save_response.http`](examples/7_save_response.http) for
`ioutil.write_file` (saving a response body yourself). Relative paths
resolve from the directory holding `http-client.env.json` (see
[Environments](environments.md#where-its-found)).

Scripts run with full trust, with the same access to the filesystem and
commands as Neovim itself. There is no sandbox. You're running
your own `.http` files; treat a script in one the same way you'd treat a
shell script you wrote yourself. See each module's own documentation for
its full API (`cmd.exec`, `ioutil.read_file`/`write_file`/`copy`,
`filepath.*`, `json.decode`/`encode`).

### JSON

- `json.decode(s)` returns `nil` and an error message for text that isn't
  JSON (an HTML error page, an empty body) instead of raising an error,
  so `local data, err = json.decode(response.body)` lets a script handle
  it. [Handle a body that isn't JSON](#handle-a-body-that-isnt-json) shows
  how.
- A JSON `null` becomes `nil`. In an object the key is simply absent; in
  an array the element is dropped and the ones after it move down
  (`[1, null, 3]` decodes to `{1, 3}`).
- Numbers become Lua numbers, which are doubles: an integer above 2^53
  (some IDs are) loses its last digits. Read one straight from the raw
  body instead, e.g.
  `local id = response.body:match('"id"%s*:%s*(%d+)')`.
- `json.encode` writes an empty table as `[]` and escapes `<`, `>` and
  `&` (as `<`, `>`, `&`).

## Debug output

`print(...)` output appears in a separate `stderr` section of the result
pane, below the requests. A `:HttpSendAll` collects the output of every
script into that one section, so prefixing each line with the request's
name tells you which one it came from:

```lua
local json = require("json")
print("[GetUser] status:", response.status)
print("[GetUser] content type:", response.headers["Content-Type"][1])

local data = json.decode(response.body)
print("[GetUser] name:", data.name)
for i, role in ipairs(data.roles) do
  print(("  role %d: %s"):format(i, role))
end
```

`print` shows a table as `table: 0x...`. Encode it to see what's inside:
`json.encode` gives one line, and an encoder with an indent gives an
indented one (it writes to stderr too):

```lua
print("[GetUser] address:", json.encode(data.address))

local encoder = json.new_encoder(io.stderr)
encoder:set_indent("", "  ")
encoder:encode(data)
```

To list every header, sort the names first, since `pairs()` visits them in
no fixed order:

```lua
local names = {}
for name in pairs(response.headers) do
  table.insert(names, name)
end
table.sort(names)
for _, name in ipairs(names) do
  print(("%-30s %s"):format(name, table.concat(response.headers[name], ", ")))
end
```

The `DebugPrint` request in
[`examples/10_script_recipes.http`](examples/10_script_recipes.http)
runs all of these against httpbin.

## When a script fails

A script fails when it raises an error: a bug in it, or your own
`error(...)`/`assert(...)` call. What happens depends on which script it
is:

- **Pre-request**: the request isn't sent. The result pane shows an
  `▸ Error` section with the message in place of a response, and the
  summary line at the top counts it as "failed to send".
- **Post-request**: the response is still shown, followed by a
  `⚠ script error:` line with the message, and the summary counts it as a
  script error.

Either way, the rest of a `:HttpSendAll` still goes ahead. Calling
`error()` yourself is how a script checks a response (see
[Recipes](#recipes)) or refuses to send a request.

The message starts with the script's line number (`<string>:3:`, counting
from the first line after `{%`) and ends with a Lua stack traceback.
`error("message", 0)` leaves the line number out, for a message you
wrote yourself.

## Persistence

`client.global:set(...)` writes to `.httpfly/state.json` **immediately**,
not at the end of the send. Every request resolves its `{{var}}`
placeholders right before it's sent, using whatever `client.global` holds
at that moment. So a value set by one request's post-request script is
picked up by:

- a later request in the same `:HttpSendAll`, and
- any request in a later `:HttpSend`.

That's how the login → token → authenticated-request pattern works,
whether you send the whole file at once or log in once and then send the
authenticated request as often as you need.

The state file sits next to `http-client.env.json` (see
[Environments](environments.md#where-its-found)), so every `.http` file
under that directory shares it. Values are kept separately per
environment: `dev` and `prod` never share values, and "no environment"
has its own set. `:HttpEnvVars` shows the persisted values and
`:HttpSessionClear` deletes the file, e.g. once a token has expired. Add
`.httpfly/` to your `.gitignore`, because the file is likely to hold real
secrets.

### If a variable is still undefined right before sending

A request that still has an undefined `{{var}}` right before sending
isn't sent. The result pane shows an error for it instead, so a literal
`{{name}}` never goes out on the wire.

## Precedence

Persisted `client.global` variables sit between the environment and a
request's own local variables:

**[`@repeat`](http-file-format.md#repeat) iteration variable > local variable > persisted `client.global` > selected environment > file's global (prelude)**

See [.http File Format](http-file-format.md#variables) and
[Environments](environments.md#precedence) for the other tiers.

## Recipes

Each of these has a runnable counterpart, adapted to httpbin's endpoints,
in [`examples/10_script_recipes.http`](examples/10_script_recipes.http)
(run `make httpbin-up` first).

### Branch on the status code

```lua
local status = response.status
if status >= 200 and status < 300 then
  local data = require("json").decode(response.body)
  client.global:set("user_id", data.id)
elseif status == 401 or status == 403 then
  client.global:set("auth_token", "")  -- forget the rejected token
  print("[GetUser] not authorized: send Login again")
elseif status == 404 then
  print("[GetUser] no such user")
else
  error(("unexpected status %d"):format(status), 0)
end
```

Statuses you expect are handled quietly. Anything else is flagged with a
script error. For a request whose only acceptable answer is a 200, one
line is enough:

```lua
assert(response.status == 200, "expected 200, got " .. response.status)
```

### Check a response

`assert` stops at the first failed check. To see every failure at once,
collect them and fail at the end:

```lua
local failures = {}
local function check(ok, message)
  if not ok then
    table.insert(failures, message)
  end
end

local data = require("json").decode(response.body) or {}
check(response.status == 200, "status is " .. response.status)
check(type(data.id) == "number", "id is " .. tostring(data.id))
check(data.email ~= nil, "no email")

if #failures > 0 then
  error(#failures .. " check(s) failed:\n  " .. table.concat(failures, "\n  "), 0)
end
```

The response stays visible in the result pane, with the list of failed
checks below it.

### Refuse to send without a valid token

A pre-request script that raises an error stops its request from being
sent, so it can make sure the token it needs exists — and hasn't expired —
before it goes out with an empty or stale one. The login script stores
when the token runs out:

```lua
-- Login's post-request script
local data = require("json").decode(response.body)
client.global:set("auth_token", data.access_token)
client.global:set("auth_token_expires_at", os.time() + data.expires_in)
```

and the request that needs it checks first:

```lua
-- pre-request script of a request that uses {{auth_token}}
local token = client.global:get("auth_token")
if token == nil or token == "" then
  error("no token yet: send Login first", 0)
end
local expires_at = tonumber(client.global:get("auth_token_expires_at") or "")
if expires_at and os.time() >= expires_at then
  error("token expired: send Login again", 0)
end
```

### Read a header in any case

Header names arrive in [canonical form](#object-model), so a lookup has to
use that exact spelling. This helper finds one in any case and returns its
values, or an empty list if it's absent:

```lua
local function header(name)
  name = name:lower()
  for key, values in pairs(response.headers) do
    if key:lower() == name then
      return values
    end
  end
  return {}
end

local request_id = header("X-Request-ID")[1]
if request_id then
  client.global:set("last_request_id", request_id)
end

-- a header sent more than once is one entry with several values
for _, cookie in ipairs(header("Set-Cookie")) do
  print("cookie:", cookie:match("^([^=]+)=([^;]*)"))
end
```

### Handle a body that isn't JSON

An API that answers JSON can still send something else: an HTML error page
from a proxy in front of it, or an empty `204`. `json.decode` returns
`nil` and the reason instead of raising an error:

```lua
local data, err = require("json").decode(response.body)
if not data then
  print("[GetUser] not JSON (" .. err .. "), body starts with:")
  print("  " .. response.body:sub(1, 60):gsub("%s+", " "))
  return
end
client.global:set("user_id", data.id)
```

`return` ends a script early, like a function.

### Save the body only when the request succeeded

```lua
if response.status ~= 200 then
  return
end
local order = require("json").decode(response.body)

-- The file is named after a value from the response: keep only characters
-- that are safe in a file name, so it can't point outside the folder.
local name = tostring(order.id):gsub("[^%w%._%-]", "_")
local dir = ".httpfly/saved"
require("cmd").exec("mkdir -p " .. dir)
local err = require("ioutil").write_file(dir .. "/order-" .. name .. ".json", response.body)
if err then
  error("could not save the order: " .. err, 0)
end
```

Relative paths resolve from the directory holding `http-client.env.json`,
so `.httpfly/saved/` sits next to the state file, in the directory you've
already kept out of git (see [Persistence](#persistence)). To save a
response as-is, every time, `# @download` needs no script (see
[`examples/4_download.http`](examples/4_download.http)).

### Keep a log of responses

A post-request script can append a line per send to a file:

```lua
require("cmd").exec("mkdir -p .httpfly")
local log = assert(io.open(".httpfly/responses.log", "a"))
log:write(("%s  %-12s %d  %6d bytes\n"):format(
  os.date("%Y-%m-%d %H:%M:%S"), "GetUser", response.status, #response.body))
log:close()
```

A script doesn't know its request's name or URL, so it writes them into
the line itself. `tail -f .httpfly/responses.log` in a terminal shows each
send as it happens. For the complete output of every send, the plugin
already keeps one file per send in `.httpfly/history/`.

### Take a CSRF token from an HTML page

A form-based login usually needs a token from the login page first. Lua
patterns are enough to find it. This finds the `<input>` with a given
name, whichever order its attributes are in:

```lua
local function input_value(html, wanted)
  for tag in html:gmatch("<input[^>]*>") do
    if tag:match('name="([^"]*)"') == wanted then
      return tag:match('value="([^"]*)"')
    end
  end
end

local token = input_value(response.body, "csrf_token")
if not token then
  error("no csrf_token field in the page", 0)
end
client.global:set("csrf_token", token)
```

A page that has the token in a `<meta name="csrf-token" content="...">`
tag needs one line instead:
`response.body:match('<meta name="csrf%-token" content="([^"]*)"')` (`-`
is special in a Lua pattern, so it's written `%-`).

httpfly doesn't keep cookies from one request to the next. If the server
ties the token to a session cookie, which is usual, take that from the
same response too:

```lua
for _, cookie in ipairs(response.headers["Set-Cookie"] or {}) do
  local session = cookie:match("^session=([^;]*)")
  if session then
    client.global:set("session_cookie", session)
  end
end
```

and send both back with the form:

```http
###
# @name SubmitLogin
POST http://localhost:8080/login HTTP/1.1
Content-Type: application/x-www-form-urlencoded
Cookie: session={{session_cookie}}
X-CSRF-Token: {{csrf_token}}

csrf_token={{csrf_token}}&user=ada
```

### Fetch the next page

Scripts can't send requests themselves, so a paged API takes one send per
page: the post-request script stores where the next page starts, and the
next send of the same request picks it up.

```lua
-- pre-request: start from the first page the first time
if client.global:get("cursor") == nil then
  client.global:set("cursor", "")
end
```

```http
GET http://localhost:8080/items?cursor={{cursor}} HTTP/1.1
```

```lua
-- post-request
local data = require("json").decode(response.body)
print(("[ListItems] %d items"):format(#data.items))
if data.next_cursor then
  client.global:set("cursor", data.next_cursor)
else
  client.global:set("cursor", "")  -- the next send starts over
  print("[ListItems] that was the last page")
end
```

The pre-request script is there because a `{{cursor}}` that was never set
would stop the request from being sent. For an API that numbers its pages
instead, store `page + 1`. The example file does that.

## Examples

- [`examples/3_scripting.http`](examples/3_scripting.http): a working
  login → token → authenticated-request chain. `:HttpSendAll` sends both
  requests. You can also `:HttpSend` on `Login` once and then send
  `AuthenticatedRequest` on its own as many times as you like.
- [`examples/6_shell_auth.http`](examples/6_shell_auth.http): a
  pre-request script that gets its token from a shell script, and checks
  that it ran.
- [`examples/7_save_response.http`](examples/7_save_response.http): saving
  a response body from a post-request script.
- [`examples/10_script_recipes.http`](examples/10_script_recipes.http):
  the [Recipes](#recipes) and [Debug output](#debug-output) above.
- [`examples/12_repeat.http`](examples/12_repeat.http): `# @repeat`,
  including a script that reads `client.iteration`.

They all run against the local httpbin container (`make httpbin-up`).
