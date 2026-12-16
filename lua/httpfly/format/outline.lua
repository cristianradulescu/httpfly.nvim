-- the "outline" layout: a one-line-per-request summary on top, then each
-- request with its body open and its headers, trace and the command in
-- folds. Everything is in the buffer (zR opens it all); the folds only
-- decide what's collapsed at first. Besides lines/truncations/highlights
-- it returns the fold ranges and jump targets for view.lua to apply.
local shared = require("httpfly.format.shared")

local M = {}

-- a request's title line is padded with a rule to at least this many
-- columns, so the titles line up; the renderer doesn't know the window
-- width
local TITLE_WIDTH = 80
-- a summary row's path is cut at this many characters (K shows the URL)
local MAX_PATH = 48
-- a folded headers section lists its names up to this many characters
local MAX_NAMES = 60

local function dw(text)
  return vim.fn.strdisplaywidth(text)
end

local function pad(text, width)
  return text .. string.rep(" ", width - dw(text))
end

local function lpad(text, width)
  return string.rep(" ", width - dw(text)) .. text
end

local function cut(text, max)
  if vim.fn.strchars(text) <= max then
    return text
  end
  return vim.fn.strcharpart(text, 0, max - 1) .. "…"
end

-- collects lines plus their highlights ({ line, col_start, col_end, group },
-- byte columns), truncations ({ [line] = full value }) and folds
local Builder = {}
Builder.__index = Builder

local function builder()
  return setmetatable({ out = {}, highlights = {}, truncations = {}, folds = {} }, Builder)
end

-- appends one line made of { text, group_or_nil } segments; returns its
-- line number
function Builder:segs(parts)
  local text, spans = "", {}
  for _, p in ipairs(parts) do
    local start = #text
    text = text .. p[1]
    if p[2] then
      spans[#spans + 1] = { start, #text, p[2] }
    end
  end
  table.insert(self.out, text)
  for _, s in ipairs(spans) do
    self.highlights[#self.highlights + 1] = { #self.out, s[1], s[2], s[3] }
  end
  return #self.out
end

function Builder:line(text, group)
  return self:segs({ { text, group } })
end

-- a possibly multi-line value, one buffer line per line: the first after
-- `label` (highlighted with `label_group`), the rest indented by `indent`
function Builder:value(label, label_group, value, group, indent)
  for i, l in ipairs(shared.split_lines(value)) do
    if i == 1 then
      self:segs({ { label, label_group }, { l, group } })
    else
      self:line(indent .. l, group)
    end
  end
end

-- a foldable section: a heading line, then whatever `fill` appends. With
-- nothing appended there's no fold. `detail` follows the title on the
-- heading line, `folded_detail` (default: `detail`) in the closed fold's
-- text (view.foldtext()).
function Builder:section(title, detail, folded_detail, open, fill)
  local start = self:segs({ { "▾ " .. title, "Statement" }, { detail ~= "" and "  " .. detail or "", "Comment" } })
  fill()
  if #self.out > start then
    self.folds[#self.folds + 1] = {
      start = start,
      stop = #self.out,
      open = open,
      title = title,
      detail = folded_detail or detail,
    }
  end
end

local function content_type(headers)
  local ct = headers and (headers["content-type"] or headers["Content-Type"])
  if not ct then
    return nil
  end
  return vim.trim(vim.split(shared.header_value(ct), ";", { plain = true })[1])
end

local function sorted_keys(t)
  local keys = {}
  for k in pairs(t or {}) do
    keys[#keys + 1] = k
  end
  table.sort(keys)
  return keys
end

local function headers_section(b, title, headers)
  local keys = sorted_keys(headers)
  if #keys == 0 then
    b:line("  " .. title .. " (none)", "Comment")
    return
  end
  local names = {}
  local key_w = 0
  for i, k in ipairs(keys) do
    names[i] = shared.one_line(k)
    key_w = math.max(key_w, dw(names[i]))
  end
  local count = "(" .. #keys .. ")"
  b:section(title, count, count .. "  " .. cut(table.concat(names, " · "), MAX_NAMES), false, function()
    for i, k in ipairs(keys) do
      local display, full = shared.truncate(shared.header_value(headers[k]))
      local line = b:segs({ { "  " }, { pad(names[i], key_w), "Identifier" }, { "  " .. display } })
      if full then
        b.truncations[line] = full
      end
    end
  end)
end

local function body_section(b, title, body, headers)
  local ct = content_type(headers)
  local detail = (ct and ct .. " · " or "") .. shared.human_size(#body)
  b:section(title, detail, nil, true, function()
    if shared.is_binary(body) then
      b:line("  (binary content -- not shown)", "Comment")
      return
    end
    local lines, tokens = shared.body_text(body, headers)
    local offset = #b.out
    for _, l in ipairs(lines) do
      table.insert(b.out, "  " .. l)
    end
    for _, t in ipairs(tokens or {}) do
      local group = shared.JSON_TOKEN_GROUP[t.type]
      if group then
        b.highlights[#b.highlights + 1] = { offset + t.line + 1, t.col_start + 2, t.col_end + 2, group }
      end
    end
  end)
end

-- the "✔ 200 OK · 142ms" part of a request's title, as segments
local function outcome_segs(req)
  local ms = string.format(" · %dms", req.duration_ms or 0)
  if req.error or not req.response then
    return { { "✘ not sent", "DiagnosticError" }, { ms, "Comment" } }
  end
  local code = req.response.status_code
  local status = tostring(code or "?")
  local reason = shared.reason_phrase(code)
  if reason then
    status = status .. " " .. reason
  end
  return { { shared.status_glyph(code) .. " " .. status, shared.outcome_group(code) }, { ms, "Comment" } }
end

local function url_path(url)
  local path = url:gsub("^%a[%w+.-]*://[^/?#]*", "")
  return path ~= "" and path or "/"
end

local function summary(b, decoded, env_name, time)
  local counts = { ok = 0, failed = 0, other = 0, script = 0 }
  local total_ms = 0
  for _, req in ipairs(decoded) do
    total_ms = total_ms + (req.duration_ms or 0)
    if req.error or not req.response then
      counts.failed = counts.failed + 1
    else
      local cat = shared.status_category(req.response.status_code)
      if cat == "ok" then
        counts.ok = counts.ok + 1
      elseif cat == "error" then
        counts.failed = counts.failed + 1
      else
        counts.other = counts.other + 1
      end
    end
    if req.script_error then
      counts.script = counts.script + 1
    end
  end

  local head = {
    { "httpfly", "Title" },
  }
  if env_name and env_name ~= "" then
    head[#head + 1] = { " · " }
    head[#head + 1] = { shared.one_line(env_name), "Keyword" }
  end
  head[#head + 1] = { string.format(" · %d request%s", #decoded, #decoded == 1 and "" or "s") }
  local function count(n, text, group)
    if n > 0 then
      head[#head + 1] = { "  " .. text:format(n), group }
    end
  end
  count(counts.ok, "✔ %d ok", "DiagnosticOk")
  count(counts.failed, "✘ %d failed", "DiagnosticError")
  count(counts.other, "⚠ %d other", "DiagnosticWarn")
  count(counts.script, "⚠ %d script error(s)", "DiagnosticWarn")
  head[#head + 1] = { string.format("  · %dms", total_ms), "Comment" }
  local stamp = shared.format_time(time)
  if stamp then
    head[#head + 1] = { " · " .. stamp, "Comment" }
  end
  b:segs(head)
  b:line("")

  -- one row per request: status, method, path, duration, size, name
  local rows = {}
  local w = { 0, 0, 0, 0, 0 }
  for i, req in ipairs(decoded) do
    local rreq, resp = req.request or {}, req.response
    local url = shared.one_line(rreq.url or "?")
    local row = {
      status = (req.error or not resp) and "✘ ERR"
        or shared.status_glyph(resp.status_code) .. " " .. tostring(resp.status_code or "?"),
      group = (req.error or not resp) and "DiagnosticError" or shared.outcome_group(resp.status_code),
      method = shared.one_line(rreq.method or "?"),
      path = cut(url_path(url), MAX_PATH),
      url = url,
      ms = string.format("%dms", req.duration_ms or 0),
      size = "",
      name = shared.one_line(req.name or ""),
      script = req.script_error ~= nil,
    }
    if resp then
      row.size = resp.download_path and "file" or shared.human_size(#(resp.body or ""))
    end
    rows[i] = row
    w[1] = math.max(w[1], dw(row.status))
    w[2] = math.max(w[2], dw(row.method))
    w[3] = math.max(w[3], dw(row.path))
    w[4] = math.max(w[4], dw(row.ms))
    w[5] = math.max(w[5], dw(row.size))
  end

  local row_lines = {}
  for i, row in ipairs(rows) do
    local parts = {
      { "  " },
      { pad(row.status, w[1]), row.group },
      { "  " },
      { pad(row.method, w[2]), "Keyword" },
      { "  " .. pad(row.path, w[3]) .. "  " },
      { lpad(row.ms, w[4]) .. "  " .. lpad(row.size, w[5]), "Comment" },
      { "  " },
      { row.name, "Identifier" },
    }
    if row.script then
      parts[#parts + 1] = { "  ⚠ script error", "DiagnosticWarn" }
    end
    row_lines[i] = b:segs(parts)
    if row.path ~= url_path(row.url) then
      b.truncations[row_lines[i]] = row.url
    end
  end
  return row_lines
end

local function request_block(b, req)
  local rreq, resp = req.request or {}, req.response
  local title = shared.one_line(req.name or "")
  local outcome = outcome_segs(req)
  local used = dw("━━ " .. title .. "  ") + dw(outcome[1][1] .. outcome[2][1])
  local anchor = b:segs({
    { "━━ ", "Comment" },
    { title, "Title" },
    { " " .. string.rep("━", math.max(3, TITLE_WIDTH - used)) .. " ", "Comment" },
    outcome[1],
    outcome[2],
  })

  local method = shared.one_line(rreq.method or "?")
  local line = { { method, "Keyword" }, { " " .. shared.one_line(rreq.url or "?") } }
  if rreq.proto and rreq.proto ~= "" then
    line[#line + 1] = { " " .. rreq.proto, "Comment" }
  end
  b:segs(line)
  if req.final_url and req.final_url ~= rreq.url then
    b:segs({ { "↪ ", "Comment" }, { shared.one_line(req.final_url), "Comment" } })
  end
  b:line("")

  if req.error then
    b:value("✘ Error  ", "DiagnosticError", req.error, "DiagnosticError", "  ")
    b:line("")
  end
  if req.script_error then
    -- a gopher-lua error carries a multi-line stack traceback
    b:value("⚠ Script error  ", "DiagnosticWarn", req.script_error, nil, "  ")
    b:line("")
  end

  if resp then
    if resp.download_path then
      b:value("↓ Downloaded to  ", "DiagnosticOk", resp.download_path, nil, "  ")
    elseif resp.body and resp.body ~= "" then
      body_section(b, "Body", resp.body, resp.headers)
    else
      b:line("  Body (empty)", "Comment")
    end
    headers_section(b, "Response headers", resp.headers)
  end
  if rreq.body and rreq.body ~= "" then
    body_section(b, "Request body", rreq.body, rreq.headers)
  end
  headers_section(b, "Request headers", rreq.headers)

  if type(req.trace) == "table" and #req.trace > 0 then
    b:section("Trace", "(" .. #req.trace .. ")", nil, false, function()
      for _, l in ipairs(req.trace) do
        for _, part in ipairs(shared.split_lines(l)) do
          b:line("  " .. part, "Comment")
        end
      end
    end)
  end
  b:line("")
  return anchor
end

function M.render(decoded, cmd_str, time)
  local b = builder()
  local row_lines = summary(b, decoded, shared.command_env(cmd_str), time)
  b:line("")

  local anchors, jumps = {}, {}
  for i, req in ipairs(decoded) do
    anchors[i] = request_block(b, req)
    jumps[row_lines[i]] = anchors[i]
  end

  if cmd_str then
    -- several invocations (run_many) come one per line; the fold shows
    -- the httpfly part of the first, without its "cd ... &&"
    local cmds = vim.split(cmd_str, "\n", { plain = true })
    local parts = vim.split(cmds[1], " && ", { plain = true })
    local detail = parts[#parts]
    if #cmds > 1 then
      detail = string.format("%s  (+%d more)", detail, #cmds - 1)
    end
    b:section("Command", "", detail, false, function()
      for _, l in ipairs(vim.split(shared.format_command(cmd_str), "\n", { plain = true })) do
        b:line("  " .. l)
      end
    end)
    b:line("")
  end

  return b.out, b.truncations, b.highlights, { anchors = anchors, jumps = jumps, folds = b.folds }
end

return M
