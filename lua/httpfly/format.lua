local unicode = require("httpfly.format.unicode")
local shared = require("httpfly.format.shared")

local M = {}

-- renders an already-decoded array of jsonResult objects -- used by
-- runner.lua when it has to stitch together several separate `httpfly run`
-- invocations (one per request, for "@download") into one combined view
function M.render_decoded(decoded, cmd_str)
  if type(decoded) ~= "table" then
    return nil
  end
  return unicode.render(decoded, cmd_str)
end

-- also returns the decoded array (4th value), which runner.lua keeps for
-- :HttpExport
function M.render(raw_stdout, cmd_str)
  local ok, decoded = pcall(vim.json.decode, shared.extract_json(raw_stdout))
  if not ok or type(decoded) ~= "table" then
    return nil
  end
  local lines, truncations, highlights = M.render_decoded(decoded, cmd_str)
  return lines, truncations, highlights, decoded
end

-- renders a decoded array as Markdown lines (see format/markdown.lua)
function M.render_markdown(decoded)
  return require("httpfly.format.markdown").render(decoded)
end

return M
