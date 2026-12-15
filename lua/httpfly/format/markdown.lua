local json = require("httpfly.json")
local shared = require("httpfly.format.shared")

local M = {}

-- a code fence longer than any backtick run in `text`, so a body that
-- itself contains ``` can't close the block early
local function fence_for(text)
  local longest = 0
  for run in text:gmatch("`+") do
    longest = math.max(longest, #run)
  end
  return string.rep("`", math.max(3, longest + 1))
end

local function code_block(out, text, lang)
  local fence = fence_for(text)
  table.insert(out, fence .. (lang or ""))
  vim.list_extend(out, vim.split(text, "\n", { plain = true }))
  table.insert(out, fence)
  table.insert(out, "")
end

-- `Name: value` lines, sorted, one per value (a header can repeat, e.g.
-- Set-Cookie) -- a code block rather than a Markdown table: it survives
-- any value (pipes, backticks, line breaks) and pastes cleanly into
-- trackers whose Markdown support skips tables
local function headers_text(headers)
  if type(headers) ~= "table" or next(headers) == nil then
    return nil
  end
  local keys = vim.tbl_keys(headers)
  table.sort(keys)
  local lines = {}
  for _, k in ipairs(keys) do
    local values = type(headers[k]) == "table" and headers[k] or { headers[k] }
    for _, v in ipairs(values) do
      table.insert(lines, shared.one_line(k) .. ": " .. shared.one_line(v))
    end
  end
  return table.concat(lines, "\n")
end

-- the body as it should read in a comment: JSON pretty-printed (only when
-- it really is JSON, same rule as the result pane), CRLF normalized, and a
-- placeholder for binary content; returns text plus the fence language
local function body_text(body, headers)
  if shared.is_binary(body) then
    return string.format("(binary content, %d bytes -- not shown)", #body), nil
  end
  local lang = shared.body_lang(headers)
  local text = body:gsub("\r\n", "\n"):gsub("\n+$", "")
  if lang == "json" and pcall(vim.json.decode, body) then
    local ok, pretty = pcall(json.pretty, body)
    if ok and pretty and pretty ~= "" then
      text = pretty
    end
  end
  return text, lang ~= "text" and lang or nil
end

local function section(out, title, headers, body, download_path)
  table.insert(out, "#### " .. title)
  table.insert(out, "")
  table.insert(out, "**Headers**")
  table.insert(out, "")
  local h = headers_text(headers)
  if h then
    code_block(out, h, "http")
  else
    vim.list_extend(out, { "_(none)_", "" })
  end
  if download_path then
    vim.list_extend(out, { "**Body**", "" })
    vim.list_extend(out, { "_Downloaded to_ `" .. shared.one_line(download_path) .. "`", "" })
  elseif body and body ~= "" then
    vim.list_extend(out, { "**Body**", "" })
    local text, lang = body_text(body, headers)
    code_block(out, text, lang)
  end
end

-- renders a decoded `httpfly run -json` array as Markdown lines, for
-- pasting into a ticket comment: per request, method + URL, request
-- headers/body, status, response headers/body
function M.render(decoded)
  local out = {}
  for i, req in ipairs(decoded) do
    if i > 1 then
      vim.list_extend(out, { "---", "" })
    end
    local rreq = req.request or {}
    local resp = req.response

    table.insert(out, "### " .. shared.one_line(req.name or "(unnamed)"))
    table.insert(out, "")
    table.insert(out, string.format("`%s %s`", shared.one_line(rreq.method or "?"), shared.one_line(rreq.url or "?")))
    table.insert(out, "")
    if resp then
      table.insert(
        out,
        string.format("**Status:** `%s` (%d ms)", tostring(resp.status_code or "?"), req.duration_ms or 0)
      )
      table.insert(out, "")
    end

    section(out, "Request", rreq.headers, rreq.body)

    if req.error then
      vim.list_extend(out, { "#### Error", "" })
      code_block(out, table.concat(shared.split_lines(req.error), "\n"))
    end

    if resp then
      section(out, "Response", resp.headers, resp.body, resp.download_path)
    end

    if req.script_error then
      vim.list_extend(out, { "**Script error**", "" })
      code_block(out, table.concat(shared.split_lines(req.script_error), "\n"))
    end
  end
  while out[#out] == "" do
    table.remove(out)
  end
  return out
end

return M
