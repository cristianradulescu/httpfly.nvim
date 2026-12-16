-- paints rendered results into a buffer: shared by the live result pane
-- (runner.lua) and opened history files (history.lua), so both look and
-- behave the same
local config = require("httpfly.config")
local preview = require("httpfly.preview")

local M = {}

-- the filetype of a buffer showing a rendered result
M.filetype = "httpfly"

local ns = vim.api.nvim_create_namespace("httpfly_result")

-- buf -> the decoded -json results array it shows, for :HttpExport
local shown = {}

-- replaces buf's lines (kept non-modifiable) and its highlights
-- ({ line (1-based), col_start, col_end, group } entries), and registers
-- the truncation map for `K`. `filetype` defaults to M.filetype.
function M.paint(buf, lines, truncations, highlights, filetype)
  shown[buf] = nil
  preview.set(buf, truncations or {})
  vim.bo[buf].modifiable = true
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].modifiable = false
  vim.bo[buf].filetype = filetype or M.filetype
  vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
  for _, h in ipairs(highlights or {}) do
    vim.api.nvim_buf_add_highlight(buf, ns, h[4], h[1] - 1, h[2], h[3])
  end
end

-- records the results array buf now shows (call after paint(), which
-- forgets it), so :HttpExport exports what's on screen
function M.set_results(buf, results)
  shown[buf] = results
end

-- the results array buf shows, or nil (nothing rendered from results:
-- the raw fallback, a cancelled send, a file that isn't a record)
function M.results(buf)
  return shown[buf]
end

-- binds `K` (the preview_keymap option): the full value under the cursor
function M.bind_preview(buf)
  vim.keymap.set("n", config.options.preview_keymap, function()
    preview.show(buf)
  end, { buffer = buf, desc = "httpfly: show full value under cursor" })
end

return M
