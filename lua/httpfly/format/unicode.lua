local shared = require("httpfly.format.shared")

local M = {}

local RULE_HEAVY = "━"
local RULE_LIGHT = "─"

local status_badge = shared.status_glyph
local outcome_group = shared.outcome_group
local format_command = shared.format_command

local function pad(text, width)
  return text .. string.rep(" ", width - vim.fn.strdisplaywidth(text))
end

-- appends a possibly multi-line value (shared.split_lines) to `out`, one
-- buffer line per line: the first prefixed with `first_prefix`, the rest
-- with `rest_prefix` (defaults to `first_prefix`), all highlighted with
-- `group`
local function append_lines(out, highlights, value, group, first_prefix, rest_prefix)
  for i, line in ipairs(shared.split_lines(value)) do
    table.insert(out, (i == 1 and first_prefix or rest_prefix or first_prefix) .. line)
    highlights[#highlights + 1] = { #out, 0, -1, group }
  end
end

-- records a highlight span for the line just appended to `out`; col
-- offsets are byte offsets (Lua's # on a string is a byte count, which is
-- exactly what nvim_buf_add_highlight expects, so this works correctly
-- even with the multi-byte UTF-8 box-drawing/emoji characters used here)
local function hl(highlights, out, col_start, col_end, group)
  highlights[#highlights + 1] = { #out, col_start, col_end, group }
end

local function hl_line(highlights, out, group)
  hl(highlights, out, 0, -1, group)
end

-- appends a box-drawing table of headers to `out`, recording any truncated
-- cell's full value into `truncations` keyed by the resulting line number
local function append_headers_table(out, truncations, highlights, headers)
  if not headers or next(headers) == nil then
    table.insert(out, "(none)")
    return
  end

  local keys = {}
  for k in pairs(headers) do
    table.insert(keys, k)
  end
  table.sort(keys)

  local col1_header, col2_header = "Header", "Value"
  local rows = {} -- { key, display, full_or_nil }
  local col1_w = vim.fn.strdisplaywidth(col1_header)
  local col2_w = vim.fn.strdisplaywidth(col2_header)
  for _, k in ipairs(keys) do
    local display, full = shared.truncate(shared.header_value(headers[k]))
    local key = shared.one_line(k)
    rows[#rows + 1] = { key, display, full }
    col1_w = math.max(col1_w, vim.fn.strdisplaywidth(key))
    col2_w = math.max(col2_w, vim.fn.strdisplaywidth(display))
  end

  local top = "┌" .. string.rep("─", col1_w + 2) .. "┬" .. string.rep("─", col2_w + 2) .. "┐"
  local mid = "├" .. string.rep("─", col1_w + 2) .. "┼" .. string.rep("─", col2_w + 2) .. "┤"
  local bot = "└" .. string.rep("─", col1_w + 2) .. "┴" .. string.rep("─", col2_w + 2) .. "┘"

  table.insert(out, top)
  hl_line(highlights, out, "Comment")
  table.insert(out, "│ " .. pad(col1_header, col1_w) .. " │ " .. pad(col2_header, col2_w) .. " │")
  hl_line(highlights, out, "Title")
  table.insert(out, mid)
  hl_line(highlights, out, "Comment")
  for _, row in ipairs(rows) do
    local key_prefix = "│ "
    local key_str = pad(row[1], col1_w)
    table.insert(out, key_prefix .. key_str .. " │ " .. pad(row[2], col2_w) .. " │")
    hl(highlights, out, #key_prefix, #key_prefix + #key_str, "Identifier")
    if row[3] then
      truncations[#out] = row[3]
    end
  end
  table.insert(out, bot)
  hl_line(highlights, out, "Comment")
end

-- a body "block" delimited by light horizontal rules
local function body_block(out, highlights, body, headers)
  if not body or body == "" then
    table.insert(out, "(empty body)")
    return
  end
  if shared.is_binary(body) then
    table.insert(out, string.format("(binary content, %d bytes -- not shown)", #body))
    return
  end

  local lines, json_tokens = shared.body_text(body, headers)
  local width = 0
  for _, l in ipairs(lines) do
    width = math.max(width, vim.fn.strdisplaywidth(l))
  end
  local rule = string.rep(RULE_LIGHT, math.max(width, 1))

  table.insert(out, rule)
  hl_line(highlights, out, "Comment")
  local body_line_offset = #out
  vim.list_extend(out, lines)
  for _, t in ipairs(json_tokens or {}) do
    local group = shared.JSON_TOKEN_GROUP[t.type]
    if group then
      highlights[#highlights + 1] = { body_line_offset + t.line + 1, t.col_start, t.col_end, group }
    end
  end
  table.insert(out, rule)
  hl_line(highlights, out, "Comment")
end

function M.render(decoded, cmd_str, time)
  local out = {}
  local truncations = {}
  local highlights = {}
  local anchors = {} -- each request's title line, for ]r/[r

  if cmd_str then
    table.insert(out, "Command")
    hl_line(highlights, out, "Statement")
    body_block(out, highlights, format_command(cmd_str), nil)
    table.insert(out, "")
  end

  local total, failed, script_errors = #decoded, 0, 0
  for _, req in ipairs(decoded) do
    if req.error then
      failed = failed + 1
    end
    if req.script_error then
      script_errors = script_errors + 1
    end
  end
  local summary_group = "DiagnosticOk"
  if failed > 0 or script_errors > 0 then
    summary_group = failed > 0 and "DiagnosticError" or "DiagnosticWarn"
  end
  local prefix = "httpfly results"
  local env_name = shared.command_env(cmd_str)
  local env_part = env_name and env_name ~= "" and " · " .. shared.one_line(env_name) or ""
  local stamp = shared.format_time(time)
  local time_part = stamp and " · " .. stamp or ""
  table.insert(
    out,
    prefix
      .. env_part
      .. string.format(
        " — %d/%d sent, %d failed to send, %d script error(s)",
        total - failed,
        total,
        failed,
        script_errors
      )
      .. time_part
  )
  -- the environment name stands out like it does in the outline layout;
  -- the rest of the line takes the overall outcome's color
  hl(highlights, out, 0, #prefix, summary_group)
  if env_part ~= "" then
    hl(highlights, out, #prefix + #" · ", #prefix + #env_part, "Keyword")
  end
  local time_col = #out[#out] - #time_part
  hl(highlights, out, #prefix + #env_part, time_col, summary_group)
  if time_part ~= "" then
    hl(highlights, out, time_col, -1, "Comment")
  end
  table.insert(out, "")

  for _, req in ipairs(decoded) do
    local rreq = req.request or {}
    local resp = req.response
    local title = shared.one_line(req.name or "")
    local heavy_rule = string.rep(RULE_HEAVY, math.max(vim.fn.strdisplaywidth(title) + 2, 20))

    table.insert(out, heavy_rule)
    hl_line(highlights, out, "Comment")
    table.insert(out, " " .. title)
    hl_line(highlights, out, "Title")
    anchors[#anchors + 1] = #out
    table.insert(out, heavy_rule)
    hl_line(highlights, out, "Comment")
    table.insert(out, "")

    if req.error then
      table.insert(out, "▸ Error")
      hl_line(highlights, out, "Title")
      table.insert(out, "")
      append_lines(out, highlights, req.error, "DiagnosticError", "  ")
      table.insert(out, "")
    end

    if resp then
      local og = outcome_group(resp.status_code)
      local badge = status_badge(resp.status_code)
      local method = shared.one_line(rreq.method or "?")
      local url = shared.one_line(rreq.url or "?")
      local status_text = tostring(resp.status_code or "?")
      local prefix = string.format("%s %s %s → ", badge, method, url)
      table.insert(out, string.format("%s%s (%dms)", prefix, status_text, req.duration_ms or 0))
      hl(highlights, out, 0, #badge, og)
      hl(highlights, out, #badge + 1, #badge + 1 + #method, "Keyword")
      hl(highlights, out, #prefix, #prefix + #status_text, og)
      table.insert(out, "")

      table.insert(out, "▸ Request")
      hl_line(highlights, out, "Title")
      table.insert(out, "")
      table.insert(out, "Headers")
      hl_line(highlights, out, "Statement")
      append_headers_table(out, truncations, highlights, rreq.headers)
      table.insert(out, "")
      if rreq.body and rreq.body ~= "" then
        table.insert(out, "Body")
        hl_line(highlights, out, "Statement")
        body_block(out, highlights, rreq.body, rreq.headers)
        table.insert(out, "")
      end

      table.insert(out, "▸ Response")
      hl_line(highlights, out, "Title")
      table.insert(out, "")
      table.insert(out, "Headers")
      hl_line(highlights, out, "Statement")
      append_headers_table(out, truncations, highlights, resp.headers)
      table.insert(out, "")
      if resp.download_path then
        table.insert(out, "Downloaded to")
        hl_line(highlights, out, "Statement")
        append_lines(out, highlights, resp.download_path, "DiagnosticOk", "  ")
        table.insert(out, "")
      else
        table.insert(out, "Body")
        hl_line(highlights, out, "Statement")
        body_block(out, highlights, resp.body, resp.headers)
        table.insert(out, "")
      end

      if req.script_error then
        -- a gopher-lua error carries a multi-line stack traceback
        append_lines(out, highlights, req.script_error, "DiagnosticWarn", "  ⚠ script error: ", "    ")
        table.insert(out, "")
      end
    end

    if type(req.trace) == "table" and #req.trace > 0 then
      table.insert(out, "▸ Trace")
      hl_line(highlights, out, "Title")
      table.insert(out, "")
      for _, line in ipairs(req.trace) do
        append_lines(out, highlights, line, "Comment", "  ")
      end
      table.insert(out, "")
    end
  end

  return out, truncations, highlights, { anchors = anchors }
end

return M
