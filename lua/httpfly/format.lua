local config = require("httpfly.config")
local shared = require("httpfly.format.shared")

local M = {}

-- the renderer per `layout` option value
M.layouts = {
  unicode = "httpfly.format.unicode",
  outline = "httpfly.format.outline",
}

-- renders an already-decoded array into (lines, truncations, highlights,
-- meta) with the renderer the `layout` option picks (an unknown one falls
-- back to "outline", the default, which :checkhealth reports). `meta` is what
-- view.paint() needs beyond the lines: { anchors, jumps?, folds? }.
-- Used directly by runner.lua when it has to stitch together several
-- separate `httpfly run` invocations (one per request, for "@download")
-- into one combined view. `time` (epoch seconds, optional) is when the
-- send ran, shown on the first line.
function M.render_decoded(decoded, cmd_str, time)
  if type(decoded) ~= "table" then
    return nil
  end
  local module = M.layouts[config.options.layout] or M.layouts.outline
  return require(module).render(decoded, cmd_str, time)
end

-- decodes httpfly's -json stdout into the results array, or nil if it
-- isn't one
function M.decode(raw_stdout)
  local ok, decoded = pcall(vim.json.decode, shared.extract_json(raw_stdout))
  if not ok or type(decoded) ~= "table" then
    return nil
  end
  return decoded
end

-- also returns the decoded array (4th value), which runner.lua keeps for
-- :HttpExport
function M.render(raw_stdout, cmd_str)
  local decoded = M.decode(raw_stdout)
  if not decoded then
    return nil
  end
  local lines, truncations, highlights = M.render_decoded(decoded, cmd_str)
  return lines, truncations, highlights, decoded
end

-- appends httpfly's stderr to already-rendered `lines`, if there is any.
-- A script's print(...) writes to stderr (never stdout, which stays pure
-- JSON), so this is where a script's debugging output shows up -- it must
-- be shown even on a successful (exit 0) run
function M.append_stderr(lines, highlights, stderr)
  if not lines or type(stderr) ~= "string" or stderr == "" then
    return
  end
  local chunk = vim.split(stderr:gsub("\n+$", ""), "\n")
  table.insert(lines, "stderr")
  if highlights then
    -- same look as the renderer's own section titles ("Command", "Body", ...)
    table.insert(highlights, { #lines, 0, -1, "Statement" })
  end
  vim.list_extend(lines, chunk)
  table.insert(lines, "")
end

-- renders a result record -- { command, results, stderr, time? }, what a
-- send produced and what history.lua stores -- into the result-pane view:
-- (lines, truncations, highlights, meta), or nil if `results` isn't an
-- array
function M.render_record(record)
  local lines, truncations, highlights, meta = M.render_decoded(record.results, record.command, record.time)
  M.append_stderr(lines, highlights, record.stderr)
  return lines, truncations, highlights, meta
end

-- renders a decoded array as Markdown lines (see format/markdown.lua)
function M.render_markdown(decoded)
  return require("httpfly.format.markdown").render(decoded)
end

return M
