# .http File Format

`.http` files use the JetBrains HTTP Client / REST Client style: one or
more requests, separated by `###`.

## Requests

```http
###
# @name Get
GET http://localhost:8080/get?greeting=hello HTTP/1.1
Accept: application/json

###
# @name Post
POST http://localhost:8080/post HTTP/1.1
Content-Type: application/json

{
  "name": "John",
  "greeting": "Hello"
}
```

A block is, in order:

1. Optional leading lines: blank lines, comments, [metadata](#metadata), and
   [local variable declarations](#variables).
2. Exactly one request line: `METHOD URL` or `METHOD URL PROTO`. `PROTO`
   defaults to `HTTP/1.1` if omitted. The URL **must be absolute**
   (`scheme://host[:port]/path`). No scheme is guessed and no `Host`
   header is spliced in, so write the whole URL. A long URL can be
   [split across several lines](#multiline-urls).
3. Zero or more header lines: `Name: Value`. A `Host` header is an
   error: the host is always the URL's, so write the real one there.
4. An optional blank line, then everything else in the block is the request
   body verbatim (leading/trailing blank lines trimmed; blank lines and
   indentation *within* the body are preserved).

`###` at the very start of the file is optional — content before the first
`###` (or the whole file, if there's no `###` at all) is the
[prelude](#prelude-global-vs-local), not a request.

Any line starting with `###`, anywhere in the file, starts a new block —
including one that appears inside a request body (e.g. a markdown `###
Heading` in a text body). This matches JetBrains HTTP Client's own
behavior; there's no way to escape a literal `###` inside a body. If a
body needs one, put it in a file loaded some other way rather than inline.

Trailing text on the separator line itself is shorthand for that block's
`@name`: `### GetUsers` is equivalent to a bare `###` followed by
`# @name GetUsers`. An explicit `# @name` line later in the same block is
fine as long as it matches; if it names something *different*, that's an
error (`metadata:name`) rather than one silently overwriting the other.

### Multiline URLs

A long URL can be broken up after the request line: every following line
that is **indented** and starts with `/` (a path segment), `?` (the query
string) or `&` (another query parameter) is appended to the URL, with its
surrounding whitespace removed. `PROTO` can go on the first line or after
the last continuation line:

```http
### Search
GET http://localhost:8080
    /anything
    /search
    ?q={{query}}
    &page=2
    &sort=desc HTTP/1.1
Accept: application/json
```

is sent as `GET http://localhost:8080/anything/search?q=...&page=2&sort=desc`.
Continuation lines must come right after the request line, before any
header; the indentation plus the leading `/`, `?` or `&` is what tells them
apart from a header or the body. This only applies to the URL — a body is
always sent exactly as written.

## Metadata

`# @key value` comment lines attach metadata to a request:

| Key | Required | Scope | Meaning |
|---|---|---|---|
| `name` | **Yes** | request only | The request's identifier. `:HttpSend` uses it to send the request under the cursor. Every request must have a non-empty `@name`, supplied either as `# @name Value` or as trailing text on the block's `###` separator line (see [above](#requests)); it's an error at file-prelude scope (there's no such thing as a "global name"). |
| `lang` | No | request only | Names the scripting language for pre-/post-request scripts. `lua` is the only supported value (and the default if omitted); anything else is a warning and falls back to Lua. |
| `proxy` | No | request or global | An absolute proxy URL (`scheme://host[:port]`, scheme `http`, `https`, `socks5` or `socks5h`) to send this request through. See [below](#proxy). |
| `clientCertificate` | No | request only | A PEM client certificate to present to the server (mutual TLS). See [below](#tls-certificates). |
| `clientCertificateKey` | No | request only | The PEM private key for `clientCertificate`, if it's in a separate file. |
| `caCertificate` | No | request only | A PEM CA certificate to trust, in addition to the system's, when verifying the server. |
| `repeat` | No | request only | Send the request several times: `# @repeat 3`, or once per value with `# @repeat name = a, b, c`. See [below](#repeat). |
| `repeat-delay` | No | request only | How long to wait between two `@repeat` iterations, e.g. `500ms` or `2s`. |
| `download` | No | request only | Save the response body to `.httpfly/downloads/` instead of showing it. `# @download` names the file after the URL's last path segment; `# @download name.ext` sets the name. See the [README](../README.md#downloading-files). |

Any other `@key` is accepted and ignored (`validate` reports it as a
warning).

### `proxy`

```http
# @proxy http://localhost:3128

###
# @name Get
GET http://localhost:8080/get HTTP/1.1

###
# @name GetViaOtherProxy
# @proxy http://localhost:9999
GET http://localhost:8080/get HTTP/1.1
```

Declared in the [prelude](#prelude-global-vs-local), `@proxy` becomes the
default for every request in the file. Declared inside a block, it
overrides that default for just that one request. The value must resolve
(after variable interpolation) to an absolute URL — `localhost:3128` is
rejected as ambiguous; write `http://localhost:3128`. Supported schemes
are `http`, `https`, `socks5` and `socks5h` (SOCKS5 with DNS resolved by
the proxy); anything else (e.g. `socks://`, `socks4://`) is a validation
error.

There's currently no way to opt a single request *out* of a global proxy
back to a direct connection — `# @proxy` with no value is a validation
error, not "no proxy." If you need that, don't declare `@proxy` globally;
add it to each request that needs it instead.

### TLS certificates

```http
###
# @name GetWithClientCert
# @clientCertificate certs/client.pem
# @clientCertificateKey certs/client.key
# @caCertificate certs/ca.pem
GET https://internal.example.com/api HTTP/1.1
```

The equivalent of curl's `--cert`, `--key` and `--cacert`. The names of the
first two follow JetBrains HTTP Client's `SSLConfiguration`, but here
they're per-request metadata rather than environment-file settings;
`caCertificate` has no JetBrains equivalent.

- `@clientCertificate` is presented when the server asks for a client
  certificate. If the file contains the private key too, leave out
  `@clientCertificateKey`; `@clientCertificateKey` on its own is an error.
- `@caCertificate` is trusted *on top of* the system's root CAs, for a
  server whose certificate is signed by a private CA.
- All three must be PEM files. Passphrase-protected keys and P12/DER files
  aren't supported.
- Paths can use `{{variables}}` (e.g. a `certDir` from the
  [environment](environments.md)). A relative path resolves from the
  directory holding `http-client.env.json` (see
  [Environments](environments.md#where-its-found)), not necessarily the
  `.http` file's own directory.
- A file that can't be read is a warning in `validate` and an error when
  the request is sent.

See [`examples/9_tls_certificates.http`](examples/9_tls_certificates.http)
for more combinations (it uses placeholder paths, so it isn't runnable as-is).

### `repeat`

```http
###
# @name GetUser
# @repeat user_id = 101, 102, 103
GET http://localhost:8080/get?id={{user_id}} HTTP/1.1

###
# @name Ping
# @repeat 5
# @repeat-delay 500ms
GET http://localhost:8080/get?attempt={{repeat_index}} HTTP/1.1
```

One send of a request with `@repeat` sends it once per iteration, in
order, and shows each iteration as its own result, titled with its name
and iteration (`GetUser [2/3] user_id=102`). This works the same with
`:HttpSend`, `:HttpSendAll` and `httpfly run`.

- `# @repeat name = a, b, c` runs one iteration per value, with
  `{{name}}` set to that value. Values are split on `,` and trimmed.
  There's no quoting, so a value can't contain a comma. Values are
  literal: a `{{variable}}` in one isn't filled in.
- `# @repeat N` runs `N` identical iterations (at least 1).
- Every iteration also has `{{repeat_index}}` (starting at 1) and
  `{{repeat_count}}`.
- An iteration's variables take precedence over every other variable,
  including the request's own local `@key = value`. `validate` warns when
  a local variable has the same name, since it would never be used.
- Each iteration runs the request's pre- and post-request scripts, which
  see the iteration as [`client.iteration`](scripting.md#object-model).
  A `client.global` value set in one iteration is used by the next.
- A failed iteration doesn't stop the rest.
- `# @repeat-delay D` waits `D` (a duration such as `500ms` or `2s`)
  between two iterations, not before the first. Without `@repeat` it's
  ignored, with a warning.
- One `@repeat` per request, with one variable. `@download` can't be
  combined with it, since every iteration would overwrite the same file.

See [`examples/12_repeat.http`](examples/12_repeat.http).

## Variables

`{{name}}` anywhere in the URL, a header value, or the body is replaced
with a variable's value before the request is sent. `@key = value` lines
(not to be confused with `# @key value` metadata, which is `#`-prefixed)
declare variables:

```http
@host = http://localhost:8080
@greeting = hello

###
# @name Get
GET {{host}}/get?greeting={{greeting}} HTTP/1.1
```

A variable name starts with a letter or `_`, followed by letters, digits,
`_`, `-` or `.` — `api_key`, `api-key` and `api.key` are all valid (and
distinct). The same rule applies to names from environment files and
scripts; a name that doesn't follow it can't be referenced as `{{name}}`.

### Prelude: global vs. local

An `@key = value` line before the first `###` declares a **global**
variable — the default for every request in the file. The same kind of
line *inside* a request block declares a variable **local** to that block
only, overriding the global value just for that one request (it never
leaks into other blocks):

```http
@env = prod

###
# @name UsesGlobal
GET http://localhost:8080/get?env={{env}} HTTP/1.1   # -> env=prod

###
# @name UsesLocal
@env = dev
GET http://localhost:8080/get?env={{env}} HTTP/1.1   # -> env=dev
```

Precedence, highest to lowest: **[`@repeat`](#repeat) iteration variable >
local variable > persisted `client.global` (scripting) > selected
environment > global (prelude) variable**.
See [Environments](environments.md) and [Scripting](scripting.md) for the
middle two tiers.

A request that still has an undefined `{{placeholder}}` when it's about
to be sent isn't sent, and shows an error instead. A script in an earlier
request may still define it, so this is only checked at send time.

### Variables referencing variables

A variable's value can itself contain `{{placeholders}}`, expanded
against the same set of variables (from any tier — a prelude variable can
build on an environment one and vice versa):

```http
@scheme = http
@host = {{scheme}}://localhost:8080
@api = {{host}}/api

###
# @name Users
GET {{api}}/users HTTP/1.1    # -> http://localhost:8080/api/users
```

An undefined variable inside a value is reported the same way as one in
the request itself. A reference cycle (`@a = {{b}}` with `@b = {{a}}`) is
an `ERROR`, since no later script could ever resolve it.

### Dynamic variables

A few `{{$name}}` variables are built in and generated fresh for every
occurrence, at the moment the request is sent (two `{{$uuid}}` in one
request are two different UUIDs). The names match JetBrains HTTP Client's:

| Variable | Value |
|---|---|
| `{{$uuid}}` | A random version-4 UUID, e.g. `3f2a9c1e-8b4d-4e6f-9a1b-2c3d4e5f6a7b` |
| `{{$timestamp}}` | Current Unix time in seconds, e.g. `1758196800` |
| `{{$isoTimestamp}}` | Current UTC time in RFC 3339 form, e.g. `2026-09-18T12:00:00Z` |
| `{{$randomInt}}` | A random integer from 0 to 1000 |

```http
###
# @name Create
POST http://localhost:8080/post HTTP/1.1
X-Request-Id: {{$uuid}}
Content-Type: application/json

{"created_at": "{{$isoTimestamp}}", "nonce": {{$randomInt}}}
```

Any other `{{$name}}` is reported as an undefined variable, the same as an
unknown plain `{{name}}` — never sent as literal text. A declared
`@key = value` can't start with `$`, so nothing can shadow a built-in.

### URL encoding

A variable substituted into a query parameter's *value* is percent-encoded
automatically, so a value containing a space or `&` doesn't corrupt the
request:

```http
@greeting = Hello again

GET http://localhost:8080/get?greeting={{greeting}} HTTP/1.1
# sent as: ?greeting=Hello+again
```

Anywhere else in the URL — the host/scheme prefix, or a path segment — a
variable is substituted raw, so `{{host}}` holding a full
`http://localhost:8080` prefix works as expected instead of having its `/`
and `:` mangled into `%2F`/`%3A`.

## Basic authentication

Write `Basic` credentials in plain text and httpfly base64-encodes them
when the request is sent, after `{{variables}}` are filled in:

```http
@username = demo
@password = s3cret

### BasicAuth
GET http://localhost:8080/basic-auth/{{username}}/{{password}} HTTP/1.1
Authorization: Basic {{username}}:{{password}}
# sent as: Authorization: Basic ZGVtbzpzM2NyZXQ=
```

What follows `Basic` decides what's sent:

| Written as | Sent |
|---|---|
| `Basic user:pass` | `user:pass` base64-encoded |
| `Basic user pass` (JetBrains' form) | joined as `user:pass`, then encoded |
| `Basic ZGVtbzpzM2NyZXQ=` (one word, no colon) | as written: it's already encoded |

It doesn't matter whether the text comes from the file, from variables
(`Basic {{username}}:{{password}}`, `Basic {{credentials}}` holding
`user:pass`, or `{{credentials}}` holding the encoded string) or from a
pre-request script's `client.global:set`. A colon is never part of a
base64 string, so already-encoded credentials can't be mistaken for plain
ones. The password may contain colons and spaces in either form; the
username can't contain a space, since `user pass` reads as the second
form. The same applies to `Proxy-Authorization`. The header and the
`Basic` scheme are matched case-insensitively, and text is encoded as
UTF-8.

The result pane, history and `:HttpExport` show the encoded value, since
that's what was sent. A credential whose variable is undefined is left
unencoded, so the error points at the `{{name}}` still in it. See
[`examples/11_basic_auth.http`](examples/11_basic_auth.http).

## File uploads

A body line reading `< path/to/file` is replaced with that file's raw
bytes (JetBrains HTTP Client's own convention) — no pre-request script
needed to read a file in by hand:

```http
### RawUpload
PUT http://localhost:8080/put HTTP/1.1
Content-Type: image/png

< ./photo.png
```

The same line shape works inside one part of a multipart body:

```http
### MultipartUpload
POST http://localhost:8080/post HTTP/1.1
Content-Type: multipart/form-data; boundary=WebAppBoundary

--WebAppBoundary
Content-Disposition: form-data; name="avatar"; filename="photo.png"
Content-Type: image/png

< ./photo.png
--WebAppBoundary--
```

### Multipart line endings

A body whose `Content-Type` is any `multipart/*` type is sent with CRLF
(`\r\n`) line endings regardless of how the `.http` file is saved, as
RFC 2046 requires between parts and part headers — lenient servers
accept bare LF and strict ones reject it, so it's normalized the same way
JetBrains HTTP Client and `curl -F` do. Bytes spliced in from a `< path`
reference are never touched. Every other body is sent byte-for-byte as
written.

A relative path resolves from the directory holding `http-client.env.json`
(see [Environments](environments.md#where-its-found)), not necessarily the
`.http` file's own directory.
The path can itself use `{{var}}` interpolation (e.g. `< ./{{env}}/cert.pem`).

The file is read once, right before the request is sent. If it can't be
read then, the request isn't sent and shows an error. A pre-request script
may create the file first.

## Comments

Any `#`-prefixed line that isn't `# @key value` metadata is a plain
comment and is ignored — before the request line, and also among the
headers, so a header can be disabled and re-enabled in place:

```http
###
# @name WithoutAuth
GET http://localhost:8080/get HTTP/1.1
# Authorization: Bearer {{token}}
Accept: application/json
```

Two things are *not* comments:

- Inside the body (everything after the blank line that ends the headers),
  a `#` line is body content and is sent as-is.
- `# @key value` metadata placed among the headers is an `ERROR` — metadata
  belongs before the request line. Silently ignoring a misplaced
  `# @name` would leave the request without a name.

## Validation

A file with any `ERROR` isn't sent at all, and the error is shown in the
result pane. `WARN` issues don't block sending. To list every issue in a
file, run `bin/httpfly validate file.http` (see [Backend](backend.md#validate)).

| Severity | Examples |
|---|---|
| `ERROR` (blocks the request / fails validation) | Missing or empty `@name`; the same `@name` used by more than one request in the file; a separator-line name that conflicts with an explicit `# @name` in the same block; request line that isn't `METHOD URL [PROTO]`; relative URL; malformed header line (no `:`); a `Host` header (the host always comes from the URL); `@proxy` that isn't absolute or has an unsupported scheme; `@name`/`@lang`/certificate metadata declared in the prelude; `@clientCertificateKey` without `@clientCertificate`; `# @key` metadata placed among the headers instead of before the request line; a malformed or unterminated script block; a script with invalid Lua syntax; a variable reference cycle (`@a = {{b}}`, `@b = {{a}}`). |
| `WARN` (still usable, just worth knowing) | Unknown `@key`; non-standard HTTP method; unrecognized `PROTO` string; `@lang` set to something other than `lua`; undefined `{{variable}}`; a `< path/to/file` body reference or certificate file that couldn't be read. |

[`examples/invalid.http`](examples/invalid.http) demonstrates each of
these, one issue per block.

## Scripting

A request can carry a `< {% ... %}` (pre-request) and/or `> {% ... %}`
(post-request) Lua script — for capturing an auth token from a response,
reading a local file, or running a command. See [Scripting](scripting.md)
for the full reference.
