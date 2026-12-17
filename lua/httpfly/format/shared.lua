local config = require("httpfly.config")
local json = require("httpfly.json")

local M = {}

-- httpfly's "-json" output is a top-level array, so the payload starts at
-- "[", not "{" -- defensive against any stray non-JSON text before it.
-- httpfly itself keeps its stdout clean in -json mode: a script's
-- print(...) and flag-parsing errors both go to stderr, which runner.lua
-- shows separately.
function M.extract_json(text)
  local start = text:find("[", 1, true)
  if not start then
    return text
  end
  return text:sub(start)
end

-- splits a value that may span several lines (a script error's
-- traceback, a multi-line variable value, ...) into lines that are safe
-- for nvim_buf_set_lines, which rejects an item containing "\n" outright.
-- Trailing newlines don't add empty lines, and tabs become two spaces so a
-- Lua traceback's indentation survives in the buffer.
function M.split_lines(value)
  local text = tostring(value):gsub("\r\n", "\n"):gsub("\n+$", ""):gsub("\t", "  ")
  return vim.split(text, "\n", { plain = true })
end

-- squeezes a value onto one line, for places that can only hold one (a
-- table cell, a title): line breaks become a visible "↵", tabs and stray
-- "\r" a space
function M.one_line(value)
  local text = tostring(value):gsub("\r?\n", "↵"):gsub("[\r\t]", " ")
  return text
end

-- a result's title: its name, plus which "# @repeat" iteration it is, if
-- any ("GetUser [2/3] user_id=102"), on one line
function M.request_title(req, fallback)
  local title = req.name
  if title == nil or title == "" then
    title = fallback or ""
  end
  local it = req.iteration
  if type(it) == "table" then
    title = string.format("%s [%s/%s]", title, tostring(it.index or "?"), tostring(it.count or "?"))
    if type(it.vars) == "table" then
      local keys = vim.tbl_keys(it.vars)
      table.sort(keys)
      for _, k in ipairs(keys) do
        title = title .. " " .. k .. "=" .. tostring(it.vars[k])
      end
    end
  end
  return M.one_line(title)
end

-- truncates long values (a JWT in an Authorization header would otherwise
-- stretch the headers table far past the window width) to
-- max_header_value_len characters, cutting on a character boundary so a
-- multi-byte UTF-8 character is never split, and squeezes a multi-line one
-- onto a single line; returns display text plus the full original text if
-- either happened, nil otherwise
function M.truncate(value)
  value = tostring(value)
  local display = M.one_line(value)
  local max_len = config.options.max_header_value_len
  if vim.fn.strchars(display) > max_len then
    display = vim.fn.strcharpart(display, 0, max_len) .. "…"
  end
  if display == value then
    return value, nil
  end
  return display, value
end

-- classifies an HTTP status code the same way across renderers; each
-- renderer maps the category to its own symbol/highlight group
function M.status_category(code)
  if not code then
    return "warn"
  elseif code >= 200 and code < 300 then
    return "ok"
  elseif code >= 400 then
    return "error"
  else
    return "warn"
  end
end

local STATUS_BADGE = { ok = "✅", warn = "⚠️", error = "❌" }

-- symbol for a status code's outcome, identical across renderers
function M.status_badge(code)
  return STATUS_BADGE[M.status_category(code)]
end

-- a NUL byte is a rock-solid signal that content isn't real text (valid
-- JSON/XML/HTML/plain text never contains one) -- used to avoid dumping
-- genuinely binary response bodies into the result buffer. Needed because
-- a Lua string containing a NUL byte, once it reaches something like
-- vim.fn.writefile()'s line-list argument, gets silently promoted to a
-- Blob by Neovim's own Lua<->VimL bridge (VimL strings are NUL-terminated,
-- unlike Lua's byte-counted strings) -- which that function then rejects
-- outright ("Expected a Number or a String, Blob found"), crashing
-- history.save() for any request whose body happens to contain one.
function M.is_binary(text)
  return text:find("\0", 1, true) ~= nil
end

-- httpfly's headers are always "name -> array of values" (a header can
-- legitimately repeat, e.g. Set-Cookie), never a bare string -- joins them
-- for display/matching purposes
function M.header_value(v)
  if type(v) == "table" then
    return table.concat(v, ", ")
  end
  return tostring(v)
end

function M.body_lang(headers)
  local ct = headers and (headers["content-type"] or headers["Content-Type"])
  if not ct then
    return "text"
  end
  ct = M.header_value(ct)
  if ct:find("json") then
    return "json"
  elseif ct:find("xml") then
    return "xml"
  elseif ct:find("html") then
    return "html"
  end
  return "text"
end

-- highlight group per json.pretty() token type, for a JSON body
M.JSON_TOKEN_GROUP = {
  key = "@lsp.type.property",
  string = "String",
  number = "Number",
  boolean = "Boolean",
  ["null"] = "Constant",
}

-- the result pane's own status symbols, deliberately not status_badge's
-- full-color emoji: "✅"/"❌" are emoji glyphs whose color usually comes
-- from the terminal's emoji font, not from our DiagnosticOk/Error
-- highlight, so they can end up low-contrast or barely visible depending
-- on terminal/theme. These are plain Unicode dingbats instead, which
-- render as regular glyphs tinted by our own highlight.
local STATUS_GLYPH = { ok = "✔", warn = "⚠", error = "✘" }
local OUTCOME_GROUP = { ok = "DiagnosticOk", warn = "DiagnosticWarn", error = "DiagnosticError" }

function M.status_glyph(code)
  return STATUS_GLYPH[M.status_category(code)]
end

-- highlight group for a status code's outcome; used for both the glyph
-- and the status text so they read as one colored unit
function M.outcome_group(code)
  return OUTCOME_GROUP[M.status_category(code)]
end

local REASON = {
  [100] = "Continue",
  [101] = "Switching Protocols",
  [200] = "OK",
  [201] = "Created",
  [202] = "Accepted",
  [203] = "Non-Authoritative Information",
  [204] = "No Content",
  [205] = "Reset Content",
  [206] = "Partial Content",
  [301] = "Moved Permanently",
  [302] = "Found",
  [303] = "See Other",
  [304] = "Not Modified",
  [307] = "Temporary Redirect",
  [308] = "Permanent Redirect",
  [400] = "Bad Request",
  [401] = "Unauthorized",
  [402] = "Payment Required",
  [403] = "Forbidden",
  [404] = "Not Found",
  [405] = "Method Not Allowed",
  [406] = "Not Acceptable",
  [408] = "Request Timeout",
  [409] = "Conflict",
  [410] = "Gone",
  [411] = "Length Required",
  [412] = "Precondition Failed",
  [413] = "Content Too Large",
  [414] = "URI Too Long",
  [415] = "Unsupported Media Type",
  [416] = "Range Not Satisfiable",
  [417] = "Expectation Failed",
  [418] = "I'm a teapot",
  [422] = "Unprocessable Entity",
  [425] = "Too Early",
  [426] = "Upgrade Required",
  [428] = "Precondition Required",
  [429] = "Too Many Requests",
  [431] = "Request Header Fields Too Large",
  [451] = "Unavailable For Legal Reasons",
  [500] = "Internal Server Error",
  [501] = "Not Implemented",
  [502] = "Bad Gateway",
  [503] = "Service Unavailable",
  [504] = "Gateway Timeout",
  [505] = "HTTP Version Not Supported",
}

-- the standard reason phrase for a status code ("OK", "Not Found"), or
-- nil for one without a well-known phrase
function M.reason_phrase(code)
  return REASON[code]
end

-- a byte count for humans: "98 B", "1.2 KB", "3.4 MB"
function M.human_size(n)
  if n < 1024 then
    return string.format("%d B", n)
  elseif n < 1024 * 1024 then
    return string.format("%.1f KB", n / 1024)
  end
  return string.format("%.1f MB", n / (1024 * 1024))
end

-- splits a shell command line (as runner.lua's shell_quote() writes it)
-- into its words, each kept as written: quotes and backslash escapes are
-- respected but not removed
local function shell_words(line)
  local words, cur, quoted, i = {}, "", false, 1
  while i <= #line do
    local c = line:sub(i, i)
    if quoted then
      cur = cur .. c
      quoted = c ~= "'"
    elseif c == "'" then
      cur, quoted = cur .. c, true
    elseif c == "\\" then
      cur, i = cur .. line:sub(i, i + 1), i + 1
    elseif c == " " then
      if cur ~= "" then
        words[#words + 1], cur = cur, ""
      end
    else
      cur = cur .. c
    end
    i = i + 1
  end
  if cur ~= "" then
    words[#words + 1] = cur
  end
  return words
end

-- a word as shell_words() returns it, with its quotes and escapes
-- removed: what the shell would pass to the program
local function unquote(word)
  local out, quoted, i = "", false, 1
  while i <= #word do
    local c = word:sub(i, i)
    if quoted then
      if c == "'" then
        quoted = false
      else
        out = out .. c
      end
    elseif c == "'" then
      quoted = true
    elseif c == "\\" then
      out, i = out .. word:sub(i + 1, i + 1), i + 1
    else
      out = out .. c
    end
    i = i + 1
  end
  return out
end

-- the environment a command ran with: the value of its first "-env" flag
-- (all invocations of one send use the same), or nil if it has none
function M.command_env(cmd)
  for _, invocation in ipairs(vim.split(cmd or "", "\n", { plain = true })) do
    local words = shell_words(invocation)
    for i = 1, #words - 1 do
      if words[i] == "-env" then
        return unquote(words[i + 1])
      end
    end
  end
  return nil
end

-- httpfly run's flags that take no value
local BOOL_FLAGS = { ["-json"] = true, ["-v"] = true }

-- one shell command as lines joined by "\" continuations: the program and
-- its subcommand, then each flag (with its value) and argument on its
-- own indented line
local function split_invocation(line)
  local words = shell_words(line)
  if #words <= 2 then
    return { line }
  end
  local lines = { words[1] .. " " .. words[2] }
  local i = 3
  while i <= #words do
    local w = words[i]
    if w:sub(1, 1) == "-" and not BOOL_FLAGS[w] and i < #words and words[i + 1]:sub(1, 1) ~= "-" then
      w, i = w .. " " .. words[i + 1], i + 1
    end
    lines[#lines + 1] = "  " .. w
    i = i + 1
  end
  for j = 1, #lines - 1 do
    lines[j] = lines[j] .. " \\"
  end
  return lines
end

-- reformats the command (one httpfly invocation per line, several for a
-- "@download" send-all) into a readable script with "\" line
-- continuations, one flag per line, the invocations separated by a blank
-- line -- on one line it's long enough to force horizontal scrolling in
-- the result split. An older record's "cd dir && httpfly ..." is split
-- at the "&&" too.
function M.format_command(cmd)
  local out = {}
  for n, invocation in ipairs(vim.split(cmd, "\n", { plain = true })) do
    if n > 1 then
      out[#out + 1] = ""
    end
    local parts = vim.split(invocation, " && ", { plain = true })
    for k, part in ipairs(parts) do
      local lines = split_invocation(part)
      if k < #parts then
        lines[#lines] = lines[#lines] .. " && \\"
      end
      vim.list_extend(out, lines)
    end
  end
  return table.concat(out, "\n")
end

-- a non-empty, non-binary body as display lines, plus json.pretty()'s
-- tokens (0-based line, byte cols) when it was pretty-printed as JSON
function M.body_text(body, headers)
  local lang = M.body_lang(headers)
  -- httpfly sends multipart bodies with CRLF line endings (and the -json
  -- request.body reflects that); drop the \r so lines don't render as ^M
  local text = body:gsub("\r\n", "\n")
  local json_tokens
  -- json.pretty is a bracket scanner that never fails, so it would reflow
  -- a non-JSON body that merely claims to be JSON ("Not found: {nope}")
  -- into garbage -- only actual JSON is pretty-printed, anything else is
  -- shown as it is
  if lang == "json" and pcall(vim.json.decode, body) then
    json_tokens = {}
    local ok, pretty = pcall(json.pretty, body, json_tokens)
    if ok and pretty and pretty ~= "" then
      text = pretty
    else
      json_tokens = nil
    end
  end
  return vim.split(text, "\n"), json_tokens
end

-- a send's time (epoch seconds) as the result's first line shows it: ATOM
-- (RFC 3339) in local time, "2026-12-16T18:51:27+02:00"; nil without one
function M.format_time(time)
  if type(time) ~= "number" then
    return nil
  end
  local offset = os.date("%z", time):gsub("^([+-]%d%d)(%d%d)$", "%1:%2")
  return os.date("%Y-%m-%dT%H:%M:%S", time) .. offset
end

return M
